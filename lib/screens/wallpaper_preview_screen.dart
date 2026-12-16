import 'dart:ui';

import 'package:flutter/material.dart';

import '../models/wallpaper_model.dart';
import '../services/depth_service.dart';
import '../services/sensor_service.dart';
import '../services/wallpaper_repository.dart';
import '../services/wallpaper_service.dart';
import '../widgets/live_video_view.dart';
import '../widgets/parallax_view.dart';

enum _ActiveControlPanel { none, depth, sensitivity }

/// Full-screen interactive 3D parallax wallpaper preview with real-time depth,
/// sensitivity, position reset, and one-click Live/Static wallpaper installation.
class WallpaperPreviewScreen extends StatefulWidget {
  const WallpaperPreviewScreen({
    super.key,
    required this.wallpaper,
    required this.repository,
    required this.depthService,
    required this.sensorService,
    required this.wallpaperService,
    required this.initialSettings,
  });

  final WallpaperItem wallpaper;
  final WallpaperRepository repository;
  final DepthService depthService;
  final SensorService sensorService;
  final WallpaperService wallpaperService;
  final AppParallaxSettings initialSettings;

  @override
  State<WallpaperPreviewScreen> createState() => _WallpaperPreviewScreenState();
}

class _WallpaperPreviewScreenState extends State<WallpaperPreviewScreen> {
  late double _depthScale;
  late double _sensitivity;
  bool _showControls = true;
  bool _showDepthMap = false;
  bool _installing = false;
  _ActiveControlPanel _activePanel = _ActiveControlPanel.none;

  @override
  void initState() {
    super.initState();
    _depthScale = widget.initialSettings.defaultDepthScale;
    _sensitivity = widget.initialSettings.defaultSensitivity;
    _loadOverrides();
    widget.sensorService.resetPosition();
    widget.sensorService.ensureHealthy();
  }

  Future<void> _loadOverrides() async {
    final savedDepth =
        await widget.repository.loadWallpaperDepthOverride(widget.wallpaper.id);
    final savedSens = await widget.repository
        .loadWallpaperSensitivityOverride(widget.wallpaper.id);
    if (!mounted) return;
    setState(() {
      if (savedDepth != null) _depthScale = savedDepth;
      if (savedSens != null) _sensitivity = savedSens;
    });
    widget.sensorService.sensitivity = _sensitivity;
  }

  Future<void> _persistOverrides() async {
    await widget.repository.saveWallpaperOverrides(
      widget.wallpaper.id,
      depthScale: _depthScale,
      sensitivity: _sensitivity,
    );
    await widget.wallpaperService.updateLiveSettings(
      depthScale: _depthScale,
      sensitivity: _sensitivity,
    );
  }

  void _resetPosition() {
    widget.sensorService.resetPosition();
    _showFeedback('Tilt center recalibrated');
  }

  void _showFeedback(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            message,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF1A1E27),
          duration: const Duration(seconds: 3),
        ),
      );
  }

  Future<void> _openStaticWallpaperSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF10131A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                const Text(
                  'Set a Static Wallpaper',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Choose where to apply the high-resolution still image.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Colors.white.withValues(alpha: 0.56),
                  ),
                ),
                const SizedBox(height: 18),

                Row(
                  children: [
                    Expanded(
                      child: _StaticTargetButton(
                        icon: Icons.home_outlined,
                        label: 'Home Screen',
                        onTap: () {
                          Navigator.pop(sheetCtx);
                          _installStatic(StaticWallpaperTarget.home);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _StaticTargetButton(
                        icon: Icons.lock_outline_rounded,
                        label: 'Lock Screen',
                        onTap: () {
                          Navigator.pop(sheetCtx);
                          _installStatic(StaticWallpaperTarget.lock);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _StaticTargetButton(
                        icon: Icons.smartphone_rounded,
                        label: 'Both',
                        onTap: () {
                          Navigator.pop(sheetCtx);
                          _installStatic(StaticWallpaperTarget.both);
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _installLiveWallpaper() async {
    setState(() => _installing = true);
    await _persistOverrides();
    final currentSettings = await widget.repository.loadSettings();
    final updated = currentSettings.copyWith(
      activeWallpaperId: widget.wallpaper.id,
    );
    await widget.repository.saveSettings(updated);

    final result = await widget.wallpaperService.applyLiveWallpaper(
      widget.wallpaper,
      depthScale: _depthScale,
      sensitivity: _sensitivity,
    );
    if (!mounted) return;
    setState(() => _installing = false);
    _showFeedback(result.message);
  }

  Future<void> _installStatic(StaticWallpaperTarget target) async {
    setState(() => _installing = true);
    final result = await widget.wallpaperService.applyStaticWallpaper(
      widget.wallpaper,
      target: target,
    );
    if (!mounted) return;
    setState(() => _installing = false);
    _showFeedback(result.message);
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Interactive full-screen 3D parallax or Live Video viewport
          Hero(
            tag: 'wallpaper_${widget.wallpaper.id}',
            child: widget.wallpaper.isLiveVideo
                ? LiveVideoView(
                    wallpaper: widget.wallpaper,
                    assetCache: widget.repository.assetCache,
                    onTap: () => setState(() => _showControls = !_showControls),
                  )
                : ParallaxView(
                    wallpaper: widget.wallpaper,
                    depthService: widget.depthService,
                    sensorService: widget.sensorService,
                    depthScale: _depthScale,
                    sensitivity: _sensitivity,
                    enableContinuousWarp:
                        widget.initialSettings.enableContinuousWarp,
                    showDepthMapOverlay: _showDepthMap,
                    onTap: () => setState(() => _showControls = !_showControls),
                  ),
          ),

          // Top minimal bar
          AnimatedPositioned(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            top: _showControls ? topPad + 10 : -110,
            left: 16,
            right: 16,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: _showControls ? 1.0 : 0.0,
              child: Row(
                children: [
                  _GlassIconButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: 'Back',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 9),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.12),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                widget.wallpaper.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white,
                                ),
                              ),
                              Text(
                                widget.wallpaper.isLiveVideo
                                    ? 'Live Video Loop • ${widget.wallpaper.videoFps.toStringAsFixed(0)} FPS (${widget.wallpaper.videoDurationSec.toStringAsFixed(1)}s)'
                                    : (_showDepthMap
                                        ? 'AI Depth Map • Bright = Near'
                                        : '${widget.wallpaper.category} • FG ${widget.wallpaper.depthProfile.fgMultiplier.toStringAsFixed(2)}× / MID ${widget.wallpaper.depthProfile.midMultiplier.toStringAsFixed(2)}× / BG ${widget.wallpaper.depthProfile.bgMultiplier.toStringAsFixed(2)}×'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: Colors.white.withValues(alpha: 0.64),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (!widget.wallpaper.isLiveVideo) ...[
                    const SizedBox(width: 10),
                    _GlassIconButton(
                      icon: _showDepthMap
                          ? Icons.layers_rounded
                          : Icons.gradient_rounded,
                      tooltip: _showDepthMap
                          ? 'Show 3D Wallpaper'
                          : 'Inspect Depth Map',
                      isHighlighted: _showDepthMap,
                      onTap: () => setState(() => _showDepthMap = !_showDepthMap),
                    ),
                  ],
                ],
              ),
            ),
          ),

          // Bottom interactive slider + 4-button dock
          AnimatedPositioned(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            left: 16,
            right: 16,
            bottom: _showControls ? bottomPad + 16 : -260,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: _showControls ? 1.0 : 0.0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_activePanel != _ActiveControlPanel.none)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _SliderOverlayCard(
                        label: _activePanel == _ActiveControlPanel.depth
                            ? '3D Depth Intensity'
                            : 'Tilt Sensitivity',
                        value: _activePanel == _ActiveControlPanel.depth
                            ? _depthScale
                            : _sensitivity,
                        min: _activePanel == _ActiveControlPanel.depth ? 0.0 : 0.2,
                        max: _activePanel == _ActiveControlPanel.depth ? 2.0 : 2.5,
                        onChanged: (val) {
                          setState(() {
                            if (_activePanel == _ActiveControlPanel.depth) {
                              _depthScale = val;
                            } else {
                              _sensitivity = val;
                              widget.sensorService.sensitivity = val;
                            }
                          });
                        },
                        onChangeEnd: (_) => _persistOverrides(),
                        onClose: () =>
                            setState(() => _activePanel = _ActiveControlPanel.none),
                      ),
                    ),

                  ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0C0E14).withValues(alpha: 0.78),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.13),
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Primary One-Click Set Wallpaper CTA
                            SizedBox(
                              width: double.infinity,
                              height: 48,
                              child: ElevatedButton.icon(
                                onPressed: _installing ? null : _installLiveWallpaper,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: const Color(0xFF07080B),
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                ),
                                icon: _installing
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Color(0xFF07080B),
                                        ),
                                      )
                                    : const Icon(Icons.wallpaper_rounded, size: 19),
                                label: Text(
                                  _installing ? 'Applying...' : 'SET WALLPAPER',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.0,
                                  ),
                                ),
                              ),
                            ),
                            if (!widget.wallpaper.isLiveVideo) ...[
                              TextButton.icon(
                                onPressed: _installing
                                    ? null
                                    : _openStaticWallpaperSheet,
                                icon: const Icon(Icons.image_outlined, size: 16),
                                label: const Text('Apply a static wallpaper instead'),
                                style: TextButton.styleFrom(
                                  foregroundColor:
                                      Colors.white.withValues(alpha: 0.7),
                                  textStyle: const TextStyle(fontSize: 12),
                                ),
                              ),

                              // Secondary 3 controls: Adjust Depth, Adjust Sensitivity, Reset Position
                              Row(
                                children: [
                                  Expanded(
                                    child: _ControlDockButton(
                                      icon: Icons.layers_outlined,
                                      label: 'Depth ${_depthScale.toStringAsFixed(1)}×',
                                      active: _activePanel ==
                                          _ActiveControlPanel.depth,
                                      onTap: () => setState(() {
                                        _activePanel =
                                            _activePanel ==
                                                    _ActiveControlPanel.depth
                                                ? _ActiveControlPanel.none
                                                : _ActiveControlPanel.depth;
                                      }),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _ControlDockButton(
                                      icon: Icons.screen_rotation_alt_rounded,
                                      label: 'Tilt ${_sensitivity.toStringAsFixed(1)}×',
                                      active: _activePanel ==
                                          _ActiveControlPanel.sensitivity,
                                      onTap: () => setState(() {
                                        _activePanel =
                                            _activePanel ==
                                                    _ActiveControlPanel
                                                        .sensitivity
                                                ? _ActiveControlPanel.none
                                                : _ActiveControlPanel
                                                    .sensitivity;
                                      }),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _ControlDockButton(
                                      icon: Icons.center_focus_strong_outlined,
                                      label: 'Reset',
                                      active: false,
                                      onTap: _resetPosition,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GlassIconButton extends StatelessWidget {
  const _GlassIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.isHighlighted = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool isHighlighted;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: ClipOval(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isHighlighted
                    ? const Color(0xFF7CE7FF).withValues(alpha: 0.25)
                    : Colors.black.withValues(alpha: 0.45),
                border: Border.all(
                  color: isHighlighted
                      ? const Color(0xFF7CE7FF).withValues(alpha: 0.65)
                      : Colors.white.withValues(alpha: 0.14),
                ),
              ),
              child: Icon(
                icon,
                size: 20,
                color: isHighlighted ? const Color(0xFF7CE7FF) : Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ControlDockButton extends StatelessWidget {
  const _ControlDockButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: active
              ? Colors.white.withValues(alpha: 0.16)
              : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: active
                ? const Color(0xFF7CE7FF).withValues(alpha: 0.55)
                : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: active ? const Color(0xFF7CE7FF) : Colors.white70,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: active ? Colors.white : Colors.white.withValues(alpha: 0.85),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SliderOverlayCard extends StatelessWidget {
  const _SliderOverlayCard({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.onChangeEnd,
    required this.onClose,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 10, 8),
          decoration: BoxDecoration(
            color: const Color(0xFF0C0E14).withValues(alpha: 0.82),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${value.toStringAsFixed(2)}×',
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF7CE7FF),
                    ),
                  ),
                  IconButton(
                    onPressed: onClose,
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded,
                        size: 16, color: Colors.white54),
                  ),
                ],
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: const Color(0xFF7CE7FF),
                  inactiveTrackColor: Colors.white.withValues(alpha: 0.14),
                  thumbColor: Colors.white,
                  trackHeight: 3,
                ),
                child: Slider(
                  value: value.clamp(min, max),
                  min: min,
                  max: max,
                  onChanged: onChanged,
                  onChangeEnd: onChangeEnd,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StaticTargetButton extends StatelessWidget {
  const _StaticTargetButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF171B24),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: Colors.white.withValues(alpha: 0.87)),
            const SizedBox(height: 6),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
