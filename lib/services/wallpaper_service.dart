import 'package:flutter/services.dart';

import '../models/wallpaper_model.dart';
import 'remote_asset_cache.dart';

enum StaticWallpaperTarget {
  home,
  lock,
  both,
}

enum WallpaperActionResultStatus {
  openedLiveChooser,
  appliedStatic,
  unsupported,
  error,
}

class WallpaperActionResult {
  const WallpaperActionResult({
    required this.status,
    required this.message,
  });

  final WallpaperActionResultStatus status;
  final String message;
}

/// Bridges Flutter UI to Kotlin Android `WallpaperService` and `WallpaperManager`.
class WallpaperService {
  WallpaperService({RemoteAssetCache? assetCache})
    : _assetCache = assetCache ?? RemoteAssetCache();

  static const MethodChannel _channel = MethodChannel('com.example.wallpaper2/wallpaper');
  final RemoteAssetCache _assetCache;

  /// Caches required depth layers or MP4 video on disk, saves selected wallpaper
  /// config in SharedPreferences, and opens the Android Live Wallpaper preview flow.
  Future<WallpaperActionResult> applyLiveWallpaper(
    WallpaperItem item, {
    required double depthScale,
    required double sensitivity,
  }) async {
    try {
      final requiredAssets = item.isLiveVideo
          ? <String>[item.liveVideo, item.displayThumbnail]
          : <String>[
              item.layers.background,
              item.layers.midground,
              item.layers.foreground,
              item.depthMap,
              item.bestStaticAsset,
            ];
      await Future.wait(
        requiredAssets
            .where((p) => p.isNotEmpty)
            .toSet()
            .map(_assetCache.ensureCachedFile),
      );

      final res = await _channel.invokeMapMethod<String, dynamic>(
        'applyLiveWallpaper',
        {
          'id': item.id,
          'title': item.title,
          'bgAsset': item.layers.background,
          'midAsset': item.layers.midground,
          'fgAsset': item.layers.foreground,
          'depthAsset': item.depthMap,
          'originalAsset': item.bestStaticAsset,
          'enhancedAsset': item.enhancedAsset,
          'liveVideoAsset': item.liveVideo,
          'fgMultiplier': item.depthProfile.fgMultiplier,
          'midMultiplier': item.depthProfile.midMultiplier,
          'bgMultiplier': item.depthProfile.bgMultiplier,
          'depthIntensity': item.depthProfile.depthIntensity,
          'depthScale': depthScale,
          'sensitivity': sensitivity,
        },
      );
      final ok = res?['supported'] as bool? ?? true;
      final msg = res?['message'] as String? ??
          'Select Set Wallpaper in the Android preview to activate 3D Live Wallpaper.';
      return WallpaperActionResult(
        status: ok
            ? WallpaperActionResultStatus.openedLiveChooser
            : WallpaperActionResultStatus.unsupported,
        message: msg,
      );
    } on NetworkUnavailableException catch (e) {
      return WallpaperActionResult(
        status: WallpaperActionResultStatus.error,
        message: e.message,
      );
    } on MissingPluginException {
      return const WallpaperActionResult(
        status: WallpaperActionResultStatus.unsupported,
        message: 'Live Wallpaper is only available on Android devices.',
      );
    } on PlatformException catch (e) {
      return WallpaperActionResult(
        status: WallpaperActionResultStatus.error,
        message: e.message ?? 'Could not open Android Live Wallpaper chooser.',
      );
    }
  }

  /// Installs a crisp static wallpaper from the cached high-resolution master.
  Future<WallpaperActionResult> applyStaticWallpaper(
    WallpaperItem item, {
    required StaticWallpaperTarget target,
  }) async {
    try {
      if (item.bestStaticAsset.isNotEmpty) {
        await _assetCache.ensureCachedFile(item.bestStaticAsset);
      }
      final targetStr = switch (target) {
        StaticWallpaperTarget.home => 'home',
        StaticWallpaperTarget.lock => 'lock',
        StaticWallpaperTarget.both => 'both',
      };
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'applyStaticWallpaper',
        {
          'id': item.id,
          'originalAsset': item.bestStaticAsset,
          'enhancedAsset': item.enhancedAsset,
          'target': targetStr,
        },
      );
      final ok = res?['success'] as bool? ?? false;
      final msg = res?['message'] as String? ??
          (ok ? 'Static wallpaper applied.' : 'Failed to apply static wallpaper.');
      return WallpaperActionResult(
        status: ok
            ? WallpaperActionResultStatus.appliedStatic
            : WallpaperActionResultStatus.error,
        message: msg,
      );
    } on NetworkUnavailableException catch (e) {
      return WallpaperActionResult(
        status: WallpaperActionResultStatus.error,
        message: e.message,
      );
    } on MissingPluginException {
      return const WallpaperActionResult(
        status: WallpaperActionResultStatus.unsupported,
        message: 'Wallpaper installation is only supported on Android.',
      );
    } on PlatformException catch (e) {
      return WallpaperActionResult(
        status: WallpaperActionResultStatus.error,
        message: e.message ?? 'Failed to install static wallpaper.',
      );
    }
  }

  /// Updates live wallpaper depth/sensitivity parameters immediately.
  Future<void> updateLiveSettings({
    required double depthScale,
    required double sensitivity,
  }) async {
    try {
      await _channel.invokeMethod<void>('updateLiveSettings', {
        'depthScale': depthScale,
        'sensitivity': sensitivity,
      });
    } catch (_) {
      // Safe no-op if channel unavailable.
    }
  }

  /// Queries whether DEPTH Live Wallpaper is currently set on the system launcher.
  Future<bool> isLiveWallpaperActive() async {
    try {
      final active = await _channel.invokeMethod<bool>('isLiveWallpaperActive');
      return active ?? false;
    } catch (_) {
      return false;
    }
  }
}
