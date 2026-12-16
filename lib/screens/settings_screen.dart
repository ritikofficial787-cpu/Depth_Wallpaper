import 'package:flutter/material.dart';

import '../models/wallpaper_model.dart';
import '../services/sensor_service.dart';
import '../services/wallpaper_repository.dart';
import '../services/wallpaper_service.dart';

/// App preferences and offline 3D depth pipeline diagnostics.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.manifest,
    required this.settings,
    required this.isLiveWallpaperActive,
    required this.repository,
    required this.wallpaperService,
    required this.sensorService,
  });

  final WallpaperManifestSummary manifest;
  final AppParallaxSettings settings;
  final bool isLiveWallpaperActive;
  final WallpaperRepository repository;
  final WallpaperService wallpaperService;
  final SensorService sensorService;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late AppParallaxSettings _current;

  @override
  void initState() {
    super.initState();
    _current = widget.settings;
  }

  Future<void> _save(AppParallaxSettings next) async {
    setState(() => _current = next);
    widget.sensorService.sensitivity = next.defaultSensitivity;
    widget.sensorService.enableIdleMotion = next.enableIdleMotion;
    await widget.repository.saveSettings(next);
    await widget.wallpaperService.updateLiveSettings(
      depthScale: next.defaultDepthScale,
      sensitivity: next.defaultSensitivity,
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.manifest;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF07080B),
        surfaceTintColor: Colors.transparent,
        title: const Text(
          'Settings',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.of(context).pop(_current),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          // Live Wallpaper Status card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF11141B),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: widget.isLiveWallpaperActive
                    ? const Color(0xFF7CE7FF).withValues(alpha: 0.45)
                    : Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  widget.isLiveWallpaperActive
                      ? Icons.check_circle_rounded
                      : Icons.wallpaper_rounded,
                  color: widget.isLiveWallpaperActive
                      ? const Color(0xFF7CE7FF)
                      : Colors.white54,
                  size: 26,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.isLiveWallpaperActive
                            ? 'DEPTH Live Wallpaper Active'
                            : 'Live Wallpaper Not Active',
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.isLiveWallpaperActive
                            ? 'Rendering 3D layers on your Android launcher.'
                            : 'Open any wallpaper and tap Set Wallpaper to enable.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white.withValues(alpha: 0.56),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),
          const _SectionHeader('DEFAULT 3D PARALLAX'),
          const SizedBox(height: 10),

          _SliderSettingCard(
            title: 'Default Depth Intensity',
            subtitle: 'Controls layer separation & 3D relief depth',
            value: _current.defaultDepthScale,
            min: 0.2,
            max: 2.0,
            onChanged: (v) => _save(_current.copyWith(defaultDepthScale: v)),
          ),
          const SizedBox(height: 12),
          _SliderSettingCard(
            title: 'Default Tilt Sensitivity',
            subtitle: 'Controls responsiveness to gyroscope rotation',
            value: _current.defaultSensitivity,
            min: 0.2,
            max: 2.5,
            onChanged: (v) => _save(_current.copyWith(defaultSensitivity: v)),
          ),
          const SizedBox(height: 12),

          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF11141B),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Column(
              children: [
                SwitchListTile.adaptive(
                  value: _current.enableContinuousWarp,
                  activeThumbColor: const Color(0xFF7CE7FF),
                  activeTrackColor:
                      const Color(0xFF7CE7FF).withValues(alpha: 0.35),
                  title: const Text(
                    'Surface Depth Warp Shader',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    'Applies continuous GLSL depth-map relief inside background & midground planes',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.white.withValues(alpha: 0.55),
                    ),
                  ),
                  onChanged: (v) =>
                      _save(_current.copyWith(enableContinuousWarp: v)),
                ),
                Divider(height: 1, color: Colors.white.withValues(alpha: 0.06)),
                SwitchListTile.adaptive(
                  value: _current.enableIdleMotion,
                  activeThumbColor: const Color(0xFF7CE7FF),
                  activeTrackColor:
                      const Color(0xFF7CE7FF).withValues(alpha: 0.35),
                  title: const Text(
                    'Subtle Ambient Drift',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    'Gentle organic breathing motion when device rests flat',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: Colors.white.withValues(alpha: 0.55),
                    ),
                  ),
                  onChanged: (v) =>
                      _save(_current.copyWith(enableIdleMotion: v)),
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),
          const _SectionHeader('DEPTH & LIVE INVENTORY'),
          const SizedBox(height: 10),

          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF11141B),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Column(
              children: [
                _StatRow('Total Catalog Wallpapers', '${m.totalImages}'),
                _StatRow('3D Parallax Wallpapers', '${m.parallaxCount}'),
                _StatRow('Live Video Wallpapers', '${m.liveVideoCount}'),
                _StatRow('AI Depth Estimation', '${m.aiDepthCount}'),
                _StatRow('Simulated Fallback', '${m.fallbackCount}'),
                _StatRow('Depth Model', m.depthModel),
                const _StatRow('Asset Loading', 'Online CDN + Disk Cache'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.3,
        color: Colors.white.withValues(alpha: 0.45),
      ),
    );
  }
}

class _SliderSettingCard extends StatelessWidget {
  const _SliderSettingCard({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      decoration: BoxDecoration(
        color: const Color(0xFF11141B),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
              Text(
                '${value.toStringAsFixed(2)}×',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF7CE7FF),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 11.5,
              color: Colors.white.withValues(alpha: 0.54),
            ),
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
            ),
          ),
        ],
      ),
    );
  }
}

class _StatRow extends StatelessWidget {
  const _StatRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              color: Colors.white.withValues(alpha: 0.62),
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}
