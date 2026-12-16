import 'dart:convert';

import 'package:flutter/services.dart';

import '../models/wallpaper_model.dart';
import 'remote_asset_cache.dart';

/// Loads processed wallpaper metadata from the remote CDN manifest (cached on disk)
/// and persists lightweight local preferences via Android SharedPreferences (no database).
class WallpaperRepository {
  WallpaperRepository({RemoteAssetCache? assetCache})
    : _assetCache = assetCache ?? RemoteAssetCache();

  static const MethodChannel _prefsChannel = MethodChannel(
    'com.example.wallpaper2/wallpaper',
  );

  final RemoteAssetCache _assetCache;
  RemoteAssetCache get assetCache => _assetCache;

  WallpaperManifestSummary? _cachedManifest;
  AppParallaxSettings _memorySettings = const AppParallaxSettings();
  final Map<String, ({double depthScale, double sensitivity})>
  _memoryOverrides = {};

  /// Loads and caches the manifest remotely when online, or from persistent disk
  /// cache when offline. Throws [NetworkUnavailableException] when offline without cache.
  Future<WallpaperManifestSummary> loadManifest({
    bool forceRefresh = false,
  }) async {
    if (_cachedManifest != null && !forceRefresh) {
      return _cachedManifest!;
    }

    final res = await _assetCache.loadManifestString(
      forceRefresh: forceRefresh,
    );
    final raw = res.content;
    final loadedFromCache = res.fromCache;
    final offlineRefreshFailed = res.offlineRefreshFailed;

    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final rawList = (decoded['wallpapers'] as List<dynamic>?) ?? const [];

    final items = rawList
        .whereType<Map<String, dynamic>>()
        .map(WallpaperItem.fromJson)
        .toList();

    final summary = WallpaperManifestSummary(
      totalImages: (decoded['total_images'] as num?)?.toInt() ?? items.length,
      processedCount:
          (decoded['processed_count'] as num?)?.toInt() ?? items.length,
      aiDepthCount: (decoded['ai_depth_count'] as num?)?.toInt() ?? 0,
      fallbackCount: (decoded['fallback_count'] as num?)?.toInt() ?? 0,
      failedCount: (decoded['failed_count'] as num?)?.toInt() ?? 0,
      depthModel:
          (decoded['depth_model'] as String?) ?? 'Depth-Anything-V2-Base',
      wallpapers: items,
      parallaxCount:
          (decoded['parallax_count'] as num?)?.toInt() ??
          items.where((w) => !w.isLiveVideo).length,
      liveVideoCount:
          (decoded['live_video_count'] as num?)?.toInt() ??
          items.where((w) => w.isLiveVideo).length,
      loadedFromCache: loadedFromCache,
      offlineRefreshFailed: offlineRefreshFailed,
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
          favoriteWallpaperIds:
              (res['favoriteWallpaperIds'] as List<dynamic>?)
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
        'favoriteWallpaperIds': settings.favoriteWallpaperIds,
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
