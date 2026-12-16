import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../models/wallpaper_model.dart';
import '../services/depth_service.dart';
import '../services/sensor_service.dart';
import 'cached_asset_image.dart';
import 'depth_layer_renderer.dart';

/// Self-contained interactive 3D parallax viewport that loads layers with
/// ref-counted GPU caching, maintains reliable 60 FPS sensor updates across
/// wallpaper switches & app resume, and supports optional touch-drag testing.
class ParallaxView extends StatefulWidget {
  const ParallaxView({
    super.key,
    required this.wallpaper,
    required this.depthService,
    required this.sensorService,
    this.depthScale = 1.0,
    this.sensitivity = 1.0,
    this.enableContinuousWarp = true,
    this.showDepthMapOverlay = false,
    this.enableTouchDrag = true,
    this.onTap,
  });

  final WallpaperItem wallpaper;
  final DepthService depthService;
  final SensorService sensorService;
  final double depthScale;
  final double sensitivity;
  final bool enableContinuousWarp;
  final bool showDepthMapOverlay;
  final bool enableTouchDrag;
  final VoidCallback? onTap;

  @override
  State<ParallaxView> createState() => _ParallaxViewState();
}

class _ParallaxViewState extends State<ParallaxView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final ValueNotifier<TiltState> _tiltNotifier = ValueNotifier(TiltState.zero);

  late final Ticker _ticker;
  Duration _lastTick = Duration.zero;
  Offset? _dragStart;

  DecodedParallaxBundle? _bundle;
  ui.FragmentProgram? _shaderProgram;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.sensorService.sensitivity = widget.sensitivity;
    widget.sensorService.acquireClient(caller: 'ParallaxView(${widget.wallpaper.id})');

    _ticker = createTicker(_onTick)..start();
    debugPrint('DEPTH_PARALLAX ParallaxView initialized: ${widget.wallpaper.id}');
    _loadAssets();
  }

  @override
  void didUpdateWidget(covariant ParallaxView oldWidget) {
    super.didUpdateWidget(oldWidget);
    widget.sensorService.sensitivity = widget.sensitivity;
    if (!_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
    }
    if (oldWidget.wallpaper.id != widget.wallpaper.id) {
      debugPrint(
        'DEPTH_PARALLAX Switching preview wallpaper: ${oldWidget.wallpaper.id} -> ${widget.wallpaper.id}',
      );
      widget.sensorService.resetPosition();
      widget.sensorService.ensureHealthy();
      _loadAssets();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Only reset frame delta & ensure Ticker resumes; global pause/resume of the
    // shared SensorService stream is handled centrally in DepthWallpaperApp.
    if (state == AppLifecycleState.resumed) {
      _lastTick = Duration.zero;
      if (!_ticker.isActive) {
        _ticker.start();
      }
      widget.sensorService.ensureHealthy();
    }
  }

  void _onTick(Duration elapsed) {
    if (!mounted) return;
    if (_lastTick == Duration.zero) {
      _lastTick = elapsed;
      return;
    }
    final dt = (elapsed - _lastTick).inMicroseconds / 1000000.0;
    _lastTick = elapsed;
    final clampedDt = dt > 0.0 ? dt : 0.016;
    _tiltNotifier.value =
        widget.sensorService.step(clampedDt, frameElapsed: elapsed);
  }

  Future<void> _loadAssets() async {
    final requestedId = widget.wallpaper.id;
    setState(() {
      _loading = _bundle == null;
      _error = null;
    });

    try {
      final results = await Future.wait([
        widget.depthService.acquireWallpaperLayers(widget.wallpaper),
        widget.depthService.getDepthShaderProgram(),
      ]);
      final nextBundle = results[0] as DecodedParallaxBundle;
      final shader = results[1] as ui.FragmentProgram?;

      if (!mounted || widget.wallpaper.id != requestedId) {
        widget.depthService.releaseWallpaperLayers(nextBundle);
        return;
      }

      final previous = _bundle;
      setState(() {
        _bundle = nextBundle;
        _shaderProgram = shader;
        _loading = false;
      });
      if (previous != null && previous != nextBundle) {
        widget.depthService.releaseWallpaperLayers(previous);
      }

      _lastTick = Duration.zero;
      if (!_ticker.isActive) {
        _ticker.start();
      }
    } catch (e) {
      if (!mounted || widget.wallpaper.id != requestedId) return;
      debugPrint('DEPTH_PARALLAX Failed loading layers for $requestedId: $e');
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _tiltNotifier.dispose();
    final held = _bundle;
    _bundle = null;
    if (held != null) {
      widget.depthService.releaseWallpaperLayers(held);
    }
    widget.sensorService.releaseClient(caller: 'ParallaxView(${widget.wallpaper.id})');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget content;
    if (_bundle != null) {
      content = Stack(
        fit: StackFit.expand,
        children: [
          DepthLayerRenderer(
            bundle: _bundle!,
            profile: widget.wallpaper.depthProfile,
            tiltListenable: _tiltNotifier,
            shaderProgram: _shaderProgram,
            depthScale: widget.depthScale,
            enableContinuousWarp: widget.enableContinuousWarp,
            showDepthMapOverlay: widget.showDepthMapOverlay,
          ),
          if (_loading)
            const Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: Colors.white70,
                ),
              ),
            ),
        ],
      );
    } else if (_error != null) {
      content = CachedAssetImage(
        assetPath: widget.wallpaper.displayThumbnail,
        assetCache: widget.depthService.assetCache,
        fit: BoxFit.cover,
      );
    } else {
      content = Stack(
        fit: StackFit.expand,
        children: [
          CachedAssetImage(
            assetPath: widget.wallpaper.displayThumbnail,
            assetCache: widget.depthService.assetCache,
            fit: BoxFit.cover,
          ),
          const Center(
            child: SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.white70,
              ),
            ),
          ),
        ],
      );
    }

    if (!widget.enableTouchDrag && widget.onTap == null) {
      return content;
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onPanStart: widget.enableTouchDrag
          ? (details) {
              _dragStart = details.localPosition;
            }
          : null,
      onPanUpdate: widget.enableTouchDrag
          ? (details) {
              final start = _dragStart;
              if (start == null) return;
              final size = context.size ?? const Size(360, 720);
              final dx = ((details.localPosition.dx - start.dx) / (size.width * 0.28))
                  .clamp(-1.0, 1.0);
              final dy = ((details.localPosition.dy - start.dy) / (size.height * 0.24))
                  .clamp(-1.0, 1.0);
              widget.sensorService.setPointerOffset(dx, dy);
            }
          : null,
      onPanEnd: widget.enableTouchDrag
          ? (_) {
              _dragStart = null;
              widget.sensorService.releasePointerOffset();
            }
          : null,
      onPanCancel: widget.enableTouchDrag
          ? () {
              _dragStart = null;
              widget.sensorService.releasePointerOffset();
            }
          : null,
      child: content,
    );
  }
}
