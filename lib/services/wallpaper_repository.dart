import 'dart:convert';

import 'package:flutter/services.dart';

import '../models/wallpaper_model.dart';

/// Loads processed wallpaper metadata from `assets/manifest.json` and persists
/// lightweight local user preferences via Android SharedPreferences channel (no database).
class WallpaperRepository {
  static const _manifestAssetPath = 'assets/manifest.json';
  static const MethodChannel _prefsChannel = MethodChannel(
    'com.example.wallpaper2/wallpaper',
  );

  WallpaperManifestSummary? _cachedManifest;
  AppParallaxSettings _memorySettings = const AppParallaxSettings();
  final Map<String, ({double depthScale, double sensitivity})>
  _memoryOverrides = {};

  /// Loads and caches the manifest, discovering any unmanifested PNGs as fallback.
  Future<WallpaperManifestSummary> loadManifest({
    bool forceRefresh = false,
  }) async {
    if (_cachedManifest != null && !forceRefresh) {
      return _cachedManifest!;
    }

    final raw = await rootBundle.loadString(_manifestAssetPath);
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final rawList = (decoded['wallpapers'] as List<dynamic>?) ?? const [];

    final items = rawList
        .whereType<Map<String, dynamic>>()
        .map(WallpaperItem.fromJson)
        .toList();

    // Safety net: verify no supported image in assets/images/ or assets/more_images/
    // is missing from the gallery (ignoring known duplicates already represented).
    try {
      final assetManifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final knownOriginals = items.map((e) => e.originalAsset).toSet();
      final knownFilenames = items
          .map((e) => e.originalFilename.toLowerCase())
          .toSet();
      final knownStems = items
          .map(
            (e) => e.originalFilename
                .replaceFirst(RegExp(r'\.[^.]+$'), '')
                .toLowerCase(),
          )
          .toSet();
      const supportedExts = ['.png', '.jpg', '.jpeg', '.webp'];
      final allAssets = assetManifest.listAssets();
      for (final assetPath in allAssets) {
        final inSourceDir =
            assetPath.startsWith('assets/images/') ||
            assetPath.startsWith('assets/more_images/') ||
            assetPath.startsWith('assets/extra_images/');
        final lower = assetPath.toLowerCase();
        final isSupported = supportedExts.any(lower.endsWith);
        if (inSourceDir && isSupported && !knownOriginals.contains(assetPath)) {
          final filename = assetPath.split('/').last;
          final stem = filename.replaceFirst(RegExp(r'\.[^.]+$'), '');
          final cleanStem = stem
              .replaceAll(RegExp(r'\s*\(\d+\)$'), '')
              .replaceAll(RegExp(r'\s+copy$', caseSensitive: false), '')
              .toLowerCase();
          if (knownFilenames.contains(filename.toLowerCase()) ||
              knownStems.contains(cleanStem)) {
            continue;
          }
          final slug = stem.toLowerCase().replaceAll(' ', '-');
          final title = slug
              .split('-')
              .where((w) => w.isNotEmpty)
              .map((w) => '${w[0].toUpperCase()}${w.substring(1)}')
              .join(' ');
          items.add(
            WallpaperItem(
              id: slug,
              title: title,
              category: 'Artwork',
              composition: 'general',
              originalFilename: filename,
              originalAsset: assetPath,
              width: 1080,
              height: 1920,
              aspectRatio: 1080 / 1920,
              fileSizeBytes: 0,
              hasTransparency: false,
              layerWidth: 1080,
              layerHeight: 1920,
              depthMap: '',
              thumbnail: assetPath,
              layers: WallpaperLayers(
                background: assetPath,
                midground: '',
                foreground: '',
              ),
              depthProfile: const DepthProfile(
                fgMultiplier: 3.5,
                midMultiplier: 2.2,
                bgMultiplier: 0.8,
                depthIntensity: 0.96,
                depthGamma: 1.0,
                softBlend: false,
                fgCoverage: 0.0,
                midCoverage: 0.0,
                notes: 'Direct original asset fallback.',
              ),
              depthModel: 'Unprocessed-Fallback',
              processingStatus: 'fallback_simulated',
            ),
          );
          knownOriginals.add(assetPath);
          knownStems.add(cleanStem);
        }
      }
    } catch (_) {
      // AssetManifest lookup is defensive only; manifest.json remains primary source.
    }

    final summary = WallpaperManifestSummary(
      totalImages: (decoded['total_images'] as num?)?.toInt() ?? items.length,
      processedCount:
          (decoded['processed_count'] as num?)?.toInt() ?? items.length,
      aiDepthCount: (decoded['ai_depth_count'] as num?)?.toInt() ?? 0,
      fallbackCount: (decoded['fallback_count'] as num?)?.toInt() ?? 0,
      failedCount: (decoded['failed_count'] as num?)?.toInt() ?? 0,
      depthModel:
          (decoded['depth_model'] as String?) ?? 'Depth-Anything-V2-Small',
      wallpapers: items,
    );
    _cachedManifest = summary;
    return summary;
  }

  /// Picks a high-depth showcase wallpaper as the home hero item.
  WallpaperItem selectFeaturedWallpaper(List<WallpaperItem> wallpapers) {
    const preferredIds = [
      'samurai-mt-fuji',
      'miles-morales-sky',
      'celebi-forest-light',
      'aang-spirit-dragon',
    ];
    for (final id in preferredIds) {
      for (final item in wallpapers) {
        if (item.id == id) return item;
      }
    }
    return wallpapers.first;
  }

  Future<AppParallaxSettings> loadSettings() async {
    try {
      final res = await _prefsChannel.invokeMapMethod<String, dynamic>(
        'loadAppSettings',
      );
      if (res != null) {
        _memorySettings = AppParallaxSettings(
          defaultDepthScale:
              (res['defaultDepthScale'] as num?)?.toDouble() ?? 1.0,
          defaultSensitivity:
              (res['defaultSensitivity'] as num?)?.toDouble() ?? 1.0,
          enableIdleMotion: (res['enableIdleMotion'] as bool?) ?? true,
          enableContinuousWarp: (res['enableContinuousWarp'] as bool?) ?? true,
          activeWallpaperId: res['activeWallpaperId'] as String?,
          dailyWallpaperId: res['dailyWallpaperId'] as String?,
          dailySelectionDate: res['dailySelectionDate'] as String?,
          recentDailyWallpaperIds:
              (res['recentDailyWallpaperIds'] as List<dynamic>?)
                  ?.whereType<String>()
                  .toList(growable: false) ??
              const [],
        );
      }
    } catch (_) {
      // Graceful in-memory fallback in unit tests or non-Android targets.
    }
    return _memorySettings;
  }

  Future<void> saveSettings(AppParallaxSettings settings) async {
    _memorySettings = settings;
    try {
      await _prefsChannel.invokeMethod<void>('saveAppSettings', {
        'defaultDepthScale': settings.defaultDepthScale,
        'defaultSensitivity': settings.defaultSensitivity,
        'enableIdleMotion': settings.enableIdleMotion,
        'enableContinuousWarp': settings.enableContinuousWarp,
        'activeWallpaperId': settings.activeWallpaperId,
        'dailyWallpaperId': settings.dailyWallpaperId,
        'dailySelectionDate': settings.dailySelectionDate,
        'recentDailyWallpaperIds': settings.recentDailyWallpaperIds,
      });
    } catch (_) {
      // Safe no-op in tests.
    }
  }

  Future<double?> loadWallpaperDepthOverride(String id) async {
    try {
      final res = await _prefsChannel.invokeMapMethod<String, dynamic>(
        'loadWallpaperOverrides',
        {'id': id},
      );
      return (res?['depthScale'] as num?)?.toDouble();
    } catch (_) {
      return _memoryOverrides[id]?.depthScale;
    }
  }

  Future<double?> loadWallpaperSensitivityOverride(String id) async {
    try {
      final res = await _prefsChannel.invokeMapMethod<String, dynamic>(
        'loadWallpaperOverrides',
        {'id': id},
      );
      return (res?['sensitivity'] as num?)?.toDouble();
    } catch (_) {
      return _memoryOverrides[id]?.sensitivity;
    }
  }

  Future<void> saveWallpaperOverrides(
    String id, {
    required double depthScale,
    required double sensitivity,
  }) async {
    _memoryOverrides[id] = (depthScale: depthScale, sensitivity: sensitivity);
    try {
      await _prefsChannel.invokeMethod<void>('saveWallpaperOverrides', {
        'id': id,
        'depthScale': depthScale,
        'sensitivity': sensitivity,
      });
    } catch (_) {
      // Safe no-op in tests.
    }
  }
}
