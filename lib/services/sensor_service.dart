import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Smoothed 2D tilt coordinates normalized in [-1.0, 1.0].
class TiltState {
  const TiltState(this.x, this.y);

  final double x;
  final double y;

  static const zero = TiltState(0.0, 0.0);
}

/// Manages Android hardware orientation + gyroscope sensor stream with:
/// - ref-counted preview client leases (prevents sibling widgets cancelling active streams)
/// - frame-deduplicated critically damped spring physics
/// - automatic sensor health monitoring and rate-limited recovery
/// - clean pause/resume lifecycle handling across app minimize and lock/unlock
class SensorService {
  static const EventChannel _channel = EventChannel('com.example.wallpaper2/sensors');
  static const MethodChannel _controlChannel =
      MethodChannel('com.example.wallpaper2/wallpaper');

  StreamSubscription<dynamic>? _subscription;
  Timer? _watchdogTimer;
  final _listeners = <void Function(TiltState)>{};

  // Reference-counted active UI clients (`ParallaxView` instances)
  int _clientLeases = 0;
  bool _appPaused = false;
  bool _disposed = false;

  // Sensor availability & health tracking
  bool? _sensorsAvailable;
  bool _loggedFirstSample = false;
  bool _loggedSignificantMotion = false;
  int _consecutiveInvalidSamples = 0;
  int _recoveryAttempts = 0;
  DateTime _streamStartedAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastRecoveryAt = DateTime.fromMillisecondsSinceEpoch(0);

  // Deduplicate simultaneous Ticker calls inside the same vsync frame
  Duration? _lastFrameElapsed;

  // Relative 3D projection inputs received from native sensor fusion
  double _sensorX = 0.0;
  double _sensorY = 0.0;

  // Manual touch-drag offset for testing parallax without tilting device
  double _pointerOffsetX = 0.0;
  double _pointerOffsetY = 0.0;

  // Fast critically damped spring state
  double _posX = 0.0;
  double _posY = 0.0;
  double _velX = 0.0;
  double _velY = 0.0;

  // Subtle ambient hover phase only when sensor is absent or completely stationary
  double _idlePhase = 0.0;
  bool _hasSensorSample = false;
  DateTime _lastSensorTime = DateTime.fromMillisecondsSinceEpoch(0);

  double sensitivity = 1.0;
  bool enableIdleMotion = true;

  TiltState get currentTilt => TiltState(_posX, _posY);
  bool get hasActiveStream => _subscription != null;
  int get activeClientCount => _clientLeases;
  int get recoveryAttempts => _recoveryAttempts;

  /// Acquires a ref-counted lease for an active preview widget.
  void acquireClient({String caller = 'ParallaxView'}) {
    if (_disposed) return;
    _clientLeases++;
    debugPrint(
      'DEPTH_PARALLAX Client acquired ($caller): leases=$_clientLeases appPaused=$_appPaused',
    );
    if (!_appPaused) {
      start();
    }
  }

  /// Releases a ref-counted lease when a preview widget unmounts.
  void releaseClient({String caller = 'ParallaxView'}) {
    if (_clientLeases > 0) {
      _clientLeases--;
    }
    debugPrint(
      'DEPTH_PARALLAX Client released ($caller): leases=$_clientLeases',
    );
    if (_clientLeases == 0 && _listeners.isEmpty) {
      pause();
    }
  }

  /// Called centrally when app enters background/locked state.
  void onAppPaused() {
    if (_disposed || _appPaused) return;
    _appPaused = true;
    debugPrint('DEPTH_PARALLAX App paused -> suspending preview sensor stream');
    pause();
  }

  /// Called centrally when app returns to foreground/unlocked state.
  void onAppResumed() {
    if (_disposed) return;
    final wasPaused = _appPaused;
    _appPaused = false;
    _lastFrameElapsed = null;
    if (_clientLeases > 0 || _listeners.isNotEmpty) {
      debugPrint(
        'DEPTH_PARALLAX App resumed (wasPaused=$wasPaused) -> restoring preview sensors',
      );
      start(forceRestart: true);
    }
  }

  /// Verifies stream is active & healthy when switching wallpapers or opening preview.
  void ensureHealthy() {
    if (_disposed || _appPaused) return;
    if (_clientLeases <= 0 && _listeners.isEmpty) return;

    final now = DateTime.now();
    final stale = _hasSensorSample &&
        now.difference(_lastSensorTime).inMilliseconds > 3000;
    if (_subscription == null || stale) {
      debugPrint(
        'DEPTH_PARALLAX ensureHealthy restarting stream (sub=${_subscription != null}, stale=$stale)',
      );
      start(forceRestart: true);
    }
  }

  void addListener(void Function(TiltState) listener) {
    final wasEmpty = _listeners.isEmpty;
    _listeners.add(listener);
    if (wasEmpty && !_appPaused) {
      start();
    }
  }

  void removeListener(void Function(TiltState) listener) {
    _listeners.remove(listener);
    if (_listeners.isEmpty && _clientLeases == 0) {
      pause();
    }
  }

  void start({bool forceRestart = false}) {
    if (_disposed || _appPaused) return;
    if (_subscription != null && !forceRestart) return;

    if (forceRestart && _subscription != null) {
      unawaited(_subscription?.cancel().catchError((Object _) {}));
      _subscription = null;
    }

    _streamStartedAt = DateTime.now();
    _loggedFirstSample = false;
    _consecutiveInvalidSamples = 0;

    unawaited(_querySensorAvailability());

    try {
      _subscription = _channel.receiveBroadcastStream().listen(
        _onSensorEvent,
        onError: (Object err) {
          debugPrint('DEPTH_PARALLAX Sensor stream error: $err');
          _subscription = null;
          _scheduleRecovery('stream_error');
        },
        onDone: () {
          debugPrint('DEPTH_PARALLAX Sensor stream closed unexpectedly');
          _subscription = null;
          if (!_appPaused && (_clientLeases > 0 || _listeners.isNotEmpty)) {
            _scheduleRecovery('stream_closed');
          }
        },
        cancelOnError: false,
      );
      _ensureWatchdog();
      debugPrint('DEPTH_PARALLAX Preview sensor listener registered');
    } on MissingPluginException {
      _sensorsAvailable = false;
    } catch (e) {
      debugPrint('DEPTH_PARALLAX Preview sensor start exception: $e');
    }
  }

  Future<void> _querySensorAvailability() async {
    try {
      final info = await _controlChannel
          .invokeMapMethod<String, dynamic>('getSensorAvailability');
      if (info == null) return;
      final hasRot = (info['hasRotation'] as bool?) ?? false;
      final hasGyro = (info['hasGyro'] as bool?) ?? false;
      final hasAccel = (info['hasAccel'] as bool?) ?? false;
      _sensorsAvailable = hasRot || hasGyro || hasAccel;
      debugPrint(
        'DEPTH_PARALLAX Sensor availability: rot=$hasRot gyro=$hasGyro accel=$hasAccel',
      );
    } on MissingPluginException {
      _sensorsAvailable = false;
    } catch (_) {
      // Non-fatal in non-Android test targets
    }
  }

  void pause() {
    _watchdogTimer?.cancel();
    _watchdogTimer = null;
    final sub = _subscription;
    _subscription = null;
    if (sub != null) {
      unawaited(sub.cancel().catchError((Object _) {}));
      debugPrint('DEPTH_PARALLAX Preview sensor listener paused');
    }
  }

  void _ensureWatchdog() {
    _watchdogTimer?.cancel();
    _watchdogTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _checkSensorHealth();
    });
  }

  void _checkSensorHealth() {
    if (_disposed || _appPaused || (_clientLeases <= 0 && _listeners.isEmpty)) {
      _watchdogTimer?.cancel();
      _watchdogTimer = null;
      return;
    }
    if (_sensorsAvailable == false) {
      return;
    }

    final now = DateTime.now();
    if (_subscription == null) {
      _scheduleRecovery('null_subscription');
      return;
    }

    // Native SensorEventListener delivers continuous timestamps even when the phone is still.
    // Zero callbacks for > 3.5s signals HAL suspension or a dead EventChannel.
    if (_hasSensorSample) {
      final silenceMs = now.difference(_lastSensorTime).inMilliseconds;
      if (silenceMs > 3500) {
        _scheduleRecovery('sensor_timeout_${silenceMs}ms');
      }
    } else if (_sensorsAvailable == true) {
      final waitMs = now.difference(_streamStartedAt).inMilliseconds;
      if (waitMs > 3000) {
        _scheduleRecovery('no_initial_sample_${waitMs}ms');
      }
    }
  }

  void _scheduleRecovery(String reason) {
    if (_disposed || _appPaused || (_clientLeases <= 0 && _listeners.isEmpty)) {
      return;
    }
    if (_sensorsAvailable == false) return;

    final now = DateTime.now();
    // Rate-limit recovery attempts: 4s minimum gap, backing off to 30s after 5 attempts
    final cooldownMs = _recoveryAttempts >= 5 ? 30000 : 4000;
    if (now.difference(_lastRecoveryAt).inMilliseconds < cooldownMs) {
      return;
    }
    _lastRecoveryAt = now;
    _recoveryAttempts++;

    debugPrint(
      'DEPTH_PARALLAX Attempting automatic sensor recovery #$_recoveryAttempts (reason=$reason)',
    );

    if (!_sensorX.isFinite) _sensorX = 0.0;
    if (!_sensorY.isFinite) _sensorY = 0.0;
    if (!_posX.isFinite) _posX = 0.0;
    if (!_posY.isFinite) _posY = 0.0;
    if (!_velX.isFinite) _velX = 0.0;
    if (!_velY.isFinite) _velY = 0.0;
    _consecutiveInvalidSamples = 0;

    unawaited(
      _controlChannel
          .invokeMethod<void>('forceRecoverSensors')
          .catchError((Object _) {}),
    );
    start(forceRestart: true);
  }

  void _onSensorEvent(dynamic event) {
    if (event is! List || event.length < 2) {
      _handleInvalidSample();
      return;
    }
    final rawX = event[0];
    final rawY = event[1];
    if (rawX is! num || rawY is! num) {
      _handleInvalidSample();
      return;
    }
    ingestSample(rawX.toDouble(), rawY.toDouble());
  }

  void _handleInvalidSample() {
    _consecutiveInvalidSamples++;
    if (_consecutiveInvalidSamples >= 5) {
      _scheduleRecovery('consecutive_invalid_samples');
    }
  }

  /// Ingests a normalized 3D relative projection sample (exposed for tests).
  @visibleForTesting
  void ingestSample(double sx, double sy) {
    if (!sx.isFinite || !sy.isFinite || sx.abs() > 10.0 || sy.abs() > 10.0) {
      _handleInvalidSample();
      return;
    }
    _consecutiveInvalidSamples = 0;
    _recoveryAttempts = 0;

    if (!_hasSensorSample) {
      _sensorX = sx;
      _sensorY = sy;
      _hasSensorSample = true;
    } else {
      _sensorX += (sx - _sensorX) * 0.74;
      _sensorY += (sy - _sensorY) * 0.74;
    }
    _lastSensorTime = DateTime.now();

    if (!_loggedFirstSample) {
      _loggedFirstSample = true;
      debugPrint(
        'DEPTH_PARALLAX First preview sensor sample: sx=${sx.toStringAsFixed(4)} sy=${sy.toStringAsFixed(4)}',
      );
    }
    if (!_loggedSignificantMotion && (sx.abs() > 0.03 || sy.abs() > 0.03)) {
      _loggedSignificantMotion = true;
      debugPrint(
        'DEPTH_PARALLAX Non-zero tilt detected: sx=${sx.toStringAsFixed(3)} sy=${sy.toStringAsFixed(3)}',
      );
    }
  }

  /// Re-zeros tilt baseline immediately to current posture and springs back to center.
  void resetPosition() {
    _sensorX = 0.0;
    _sensorY = 0.0;
    _pointerOffsetX = 0.0;
    _pointerOffsetY = 0.0;
    _velX *= 0.2;
    _velY *= 0.2;
    _loggedSignificantMotion = false;
    unawaited(
      _controlChannel
          .invokeMethod<void>('resetSensorPosition')
          .catchError((Object _) {}),
    );
    debugPrint('DEPTH_PARALLAX Preview sensor position reset cleanly');
  }

  /// Applies temporary user drag offset in preview; decays smoothly on release.
  void setPointerOffset(double dx, double dy) {
    _pointerOffsetX = dx.clamp(-1.1, 1.1);
    _pointerOffsetY = dy.clamp(-1.1, 1.1);
  }

  void releasePointerOffset() {
    _pointerOffsetX = 0.0;
    _pointerOffsetY = 0.0;
  }

  /// Advances the responsive spring-damper physics by [dtSeconds].
  /// When [frameElapsed] is supplied by widget Tickers, duplicate calls within
  /// the same engine vsync frame reuse the already-integrated [currentTilt].
  TiltState step(double dtSeconds, {Duration? frameElapsed}) {
    if (frameElapsed != null) {
      if (_lastFrameElapsed == frameElapsed) {
        return currentTilt;
      }
      _lastFrameElapsed = frameElapsed;
    }

    final dt = dtSeconds.isFinite ? dtSeconds.clamp(0.001, 0.05) : 0.016;
    // Keep posture active whenever valid samples have been ingested (stationary phones hold position cleanly).
    final sensorActive = _hasSensorSample;

    double targetX = 0.0;
    double targetY = 0.0;

    if (sensorActive) {
      final gain = 5.9 * sensitivity.clamp(0.2, 2.5);
      targetX = _responsiveBoost(_sensorX * gain);
      targetY = _responsiveBoost(_sensorY * gain);
    }

    targetX = _softTanh(targetX + _pointerOffsetX * 1.25);
    targetY = _softTanh(targetY + _pointerOffsetY * 1.25);

    if (enableIdleMotion &&
        _pointerOffsetX.abs() < 0.01 &&
        _pointerOffsetY.abs() < 0.01) {
      _idlePhase += dt * 0.85;
      final idleWeight = sensorActive ? 0.032 : 0.26;
      targetX = _softTanh(targetX + math.sin(_idlePhase) * idleWeight);
      targetY = _softTanh(targetY + math.cos(_idlePhase * 0.73) * idleWeight * 0.75);
    }

    // Fast critically damped spring for immediate yet fluid response
    const stiffness = 235.0;
    const damping = 27.5;
    final ax = (targetX - _posX) * stiffness - _velX * damping;
    final ay = (targetY - _posY) * stiffness - _velY * damping;
    _velX += ax * dt;
    _velY += ay * dt;
    _posX = (_posX + _velX * dt).clamp(-1.05, 1.05);
    _posY = (_posY + _velY * dt).clamp(-1.05, 1.05);

    if (!_posX.isFinite || !_posY.isFinite) {
      _posX = 0.0;
      _posY = 0.0;
      _velX = 0.0;
      _velY = 0.0;
    }

    final state = TiltState(_posX, _posY);
    for (final listener in List<void Function(TiltState)>.from(_listeners)) {
      listener(state);
    }
    return state;
  }

  double _responsiveBoost(double x) {
    if (x == 0.0) return 0.0;
    final mag = x.abs().clamp(0.0, 3.0);
    final curved = math.pow(mag, 0.76).toDouble();
    return _softTanh(x.sign * curved);
  }

  double _softTanh(double x) {
    final e2 = math.exp(2.0 * x.clamp(-4.0, 4.0));
    return (e2 - 1.0) / (e2 + 1.0);
  }

  void dispose() {
    _disposed = true;
    pause();
    _listeners.clear();
  }
}
