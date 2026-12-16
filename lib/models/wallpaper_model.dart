import 'dart:ui';

/// Individual per-wallpaper depth profile tailored to the visual composition.
class DepthProfile {
  const DepthProfile({
    required this.fgMultiplier,
    required this.midMultiplier,
    required this.bgMultiplier,
    required this.depthIntensity,
    required this.depthGamma,
    required this.softBlend,
    required this.fgCoverage,
    required this.midCoverage,
    required this.notes,
  });

  factory DepthProfile.fromJson(Map<String, dynamic> json) {
    return DepthProfile(
      fgMultiplier: (json['fg_multiplier'] as num?)?.toDouble() ?? 3.5,
      midMultiplier: (json['mid_multiplier'] as num?)?.toDouble() ?? 2.2,
      bgMultiplier: (json['bg_multiplier'] as num?)?.toDouble() ?? 0.8,
      depthIntensity: (json['depth_intensity'] as num?)?.toDouble() ?? 0.96,
      depthGamma: (json['depth_gamma'] as num?)?.toDouble() ?? 1.0,
      softBlend: (json['soft_blend'] as bool?) ?? false,
      fgCoverage: (json['fg_coverage'] as num?)?.toDouble() ?? 0.25,
      midCoverage: (json['mid_coverage'] as num?)?.toDouble() ?? 0.25,
      notes: (json['notes'] as String?) ?? '',
    );
  }

  final double fgMultiplier;
  final double midMultiplier;
  final double bgMultiplier;
  final double depthIntensity;
  final double depthGamma;
  final bool softBlend;
  final double fgCoverage;
  final double midCoverage;
  final String notes;
}

/// Asset paths for separated and inpainted depth layers.
class WallpaperLayers {
  const WallpaperLayers({
    required this.background,
    required this.midground,
    required this.foreground,
  });

  factory WallpaperLayers.fromJson(Map<String, dynamic> json) {
    return WallpaperLayers(
      background: json['background'] as String? ?? '',
      midground: json['midground'] as String? ?? '',
      foreground: json['foreground'] as String? ?? '',
    );
  }

  final String background;
  final String midground;
  final String foreground;

  bool get isValid =>
      background.isNotEmpty && midground.isNotEmpty && foreground.isNotEmpty;
}

/// Complete wallpaper entry loaded from `assets/manifest.json`.
class WallpaperItem {
  const WallpaperItem({
    required this.id,
    required this.title,
    required this.category,
    required this.composition,
    required this.originalFilename,
    required this.originalAsset,
    this.enhancedAsset = '',
    this.wallpaperType = 'parallax',
    this.liveVideo = '',
    this.videoFps = 30.0,
    this.videoDurationSec = 0.0,
    required this.width,
    required this.height,
    required this.aspectRatio,
    required this.fileSizeBytes,
    required this.hasTransparency,
    required this.layerWidth,
    required this.layerHeight,
    required this.depthMap,
    required this.thumbnail,
    required this.layers,
    required this.depthProfile,
    required this.depthModel,
    required this.processingStatus,
  });

  factory WallpaperItem.fromJson(Map<String, dynamic> json) {
    final width = (json['width'] as num?)?.toInt() ?? 1080;
    final height = (json['height'] as num?)?.toInt() ?? 1920;
    return WallpaperItem(
      id: json['id'] as String,
      title: (json['title'] as String?) ?? (json['id'] as String),
      category: (json['category'] as String?) ?? 'Artwork',
      composition: (json['composition'] as String?) ?? 'general',
      originalFilename: (json['original_filename'] as String?) ?? '',
      originalAsset: (json['original_asset'] as String?) ?? '',
      enhancedAsset: (json['enhanced_asset'] as String?) ?? '',
      wallpaperType: (json['wallpaper_type'] as String?) ?? 'parallax',
      liveVideo: (json['live_video'] as String?) ?? '',
      videoFps: (json['video_fps'] as num?)?.toDouble() ?? 30.0,
      videoDurationSec: (json['video_duration_sec'] as num?)?.toDouble() ?? 0.0,
      width: width,
      height: height,
      aspectRatio:
          (json['aspect_ratio'] as num?)?.toDouble() ??
          (width / (height > 0 ? height : 1)),
      fileSizeBytes: (json['file_size_bytes'] as num?)?.toInt() ?? 0,
      hasTransparency: (json['has_transparency'] as bool?) ?? false,
      layerWidth: (json['layer_width'] as num?)?.toInt() ?? width,
      layerHeight: (json['layer_height'] as num?)?.toInt() ?? height,
      depthMap: (json['depth_map'] as String?) ?? '',
      thumbnail: (json['thumbnail'] as String?) ?? '',
      layers: WallpaperLayers.fromJson(
        (json['layers'] as Map<String, dynamic>?) ?? const {},
      ),
      depthProfile: DepthProfile.fromJson(
        (json['depth_profile'] as Map<String, dynamic>?) ?? const {},
      ),
      depthModel: (json['depth_model'] as String?) ?? 'Unknown',
      processingStatus: (json['processing_status'] as String?) ?? 'unknown',
    );
  }

  final String id;
  final String title;
  final String category;
  final String composition;
  final String originalFilename;
  final String originalAsset;
  final String enhancedAsset;
  final String wallpaperType;
  final String liveVideo;
  final double videoFps;
  final double videoDurationSec;
  final int width;
  final int height;
  final double aspectRatio;
  final int fileSizeBytes;
  final bool hasTransparency;
  final int layerWidth;
  final int layerHeight;
  final String depthMap;
  final String thumbnail;
  final WallpaperLayers layers;
  final DepthProfile depthProfile;
  final String depthModel;
  final String processingStatus;

  bool get isLiveVideo => wallpaperType == 'live_video' && liveVideo.isNotEmpty;
  bool get isAiDepth => processingStatus == 'success_ai_depth';
  bool get isProcessed =>
      isLiveVideo ||
      processingStatus == 'success_ai_depth' ||
      processingStatus == 'fallback_simulated';

  String get displayThumbnail =>
      thumbnail.isNotEmpty ? thumbnail : originalAsset;

  String get bestStaticAsset =>
      enhancedAsset.isNotEmpty ? enhancedAsset : originalAsset;

  String get resolutionLabel => '$layerWidth × $layerHeight';

  /// Matches user search queries against title, category, composition, and filename.
  bool matchesQuery(String normalizedQuery) {
    if (normalizedQuery.isEmpty) return true;
    return title.toLowerCase().contains(normalizedQuery) ||
        category.toLowerCase().contains(normalizedQuery) ||
        composition.toLowerCase().contains(normalizedQuery) ||
        originalFilename.toLowerCase().contains(normalizedQuery) ||
        originalAsset.toLowerCase().contains(normalizedQuery) ||
        id.toLowerCase().contains(normalizedQuery);
  }
}

/// Summary stats extracted from `assets/manifest.json`.
class WallpaperManifestSummary {
  const WallpaperManifestSummary({
    required this.totalImages,
    required this.processedCount,
    required this.aiDepthCount,
    required this.fallbackCount,
    required this.failedCount,
    required this.depthModel,
    required this.wallpapers,
    this.parallaxCount = 0,
    this.liveVideoCount = 0,
    this.loadedFromCache = false,
    this.offlineRefreshFailed = false,
  });

  final int totalImages;
  final int processedCount;
  final int aiDepthCount;
  final int fallbackCount;
  final int failedCount;
  final String depthModel;
  final List<WallpaperItem> wallpapers;
  final int parallaxCount;
  final int liveVideoCount;
  final bool loadedFromCache;
  final bool offlineRefreshFailed;
}

/// Decoded GPU images for a single wallpaper's 3D parallax session.
class DecodedParallaxBundle {
  const DecodedParallaxBundle({
    required this.wallpaperId,
    required this.background,
    required this.midground,
    required this.foreground,
    required this.depthMap,
    required this.isFallbackOriginal,
  });

  final String wallpaperId;
  final Image background;
  final Image? midground;
  final Image? foreground;
  final Image? depthMap;
  final bool isFallbackOriginal;

  void dispose() {
    background.dispose();
    midground?.dispose();
    foreground?.dispose();
    depthMap?.dispose();
  }
}

/// Global user preferences persisted locally via SharedPreferences.
class AppParallaxSettings {
  const AppParallaxSettings({
    this.defaultDepthScale = 1.0,
    this.defaultSensitivity = 1.0,
    this.enableIdleMotion = true,
    this.enableContinuousWarp = true,
    this.activeWallpaperId,
    this.dailyWallpaperId,
    this.dailySelectionDate,
    this.recentDailyWallpaperIds = const [],
    this.favoriteWallpaperIds = const [],
  });

  final double defaultDepthScale;
  final double defaultSensitivity;
  final bool enableIdleMotion;
  final bool enableContinuousWarp;
  final String? activeWallpaperId;
  final String? dailyWallpaperId;
  final String? dailySelectionDate;
  final List<String> recentDailyWallpaperIds;
  final List<String> favoriteWallpaperIds;

  AppParallaxSettings copyWith({
    double? defaultDepthScale,
    double? defaultSensitivity,
    bool? enableIdleMotion,
    bool? enableContinuousWarp,
    String? activeWallpaperId,
    String? dailyWallpaperId,
    String? dailySelectionDate,
    List<String>? recentDailyWallpaperIds,
    List<String>? favoriteWallpaperIds,
  }) {
    return AppParallaxSettings(
      defaultDepthScale: defaultDepthScale ?? this.defaultDepthScale,
      defaultSensitivity: defaultSensitivity ?? this.defaultSensitivity,
      enableIdleMotion: enableIdleMotion ?? this.enableIdleMotion,
      enableContinuousWarp: enableContinuousWarp ?? this.enableContinuousWarp,
      activeWallpaperId: activeWallpaperId ?? this.activeWallpaperId,
      dailyWallpaperId: dailyWallpaperId ?? this.dailyWallpaperId,
      dailySelectionDate: dailySelectionDate ?? this.dailySelectionDate,
      recentDailyWallpaperIds:
          recentDailyWallpaperIds ?? this.recentDailyWallpaperIds,
      favoriteWallpaperIds:
          favoriteWallpaperIds ?? this.favoriteWallpaperIds,
    );
  }
}
