import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wallpaper2/main.dart';
import 'package:wallpaper2/models/wallpaper_model.dart';
import 'package:wallpaper2/services/depth_service.dart';
import 'package:wallpaper2/services/daily_wallpaper_selector.dart';
import 'package:wallpaper2/services/remote_asset_cache.dart';
import 'package:wallpaper2/services/sensor_service.dart';
import 'package:wallpaper2/services/wallpaper_repository.dart';
import 'package:wallpaper2/services/wallpaper_service.dart';
import 'package:wallpaper2/utils/image_utils.dart';

class _FakeWallpaperRepository extends WallpaperRepository {
  _FakeWallpaperRepository(
    this._items, {
    super.assetCache,
  });
  final List<WallpaperItem> _items;
  AppParallaxSettings _settings = const AppParallaxSettings();
  bool throwOffline = false;
  bool loadedFromCache = false;
  bool offlineRefreshFailed = false;
  int loadCount = 0;

  @override
  Future<WallpaperManifestSummary> loadManifest({
    bool forceRefresh = false,
  }) async {
    loadCount++;
    if (throwOffline) {
      throw const NetworkUnavailableException(
        'Internet connection required to load wallpapers.',
      );
    }
    return WallpaperManifestSummary(
      totalImages: _items.length,
      processedCount: _items.length,
      parallaxCount: _items.where((w) => !w.isLiveVideo).length,
      liveVideoCount: _items.where((w) => w.isLiveVideo).length,
      aiDepthCount: _items.where((w) => !w.isLiveVideo).length,
      fallbackCount: 0,
      failedCount: 0,
      depthModel: 'Depth-Anything-V2-Base',
      wallpapers: _items,
      loadedFromCache: loadedFromCache,
      offlineRefreshFailed: offlineRefreshFailed,
    );
  }

  @override
  Future<AppParallaxSettings> loadSettings() async => _settings;

  @override
  Future<void> saveSettings(AppParallaxSettings settings) async {
    _settings = settings;
  }

  @override
  Future<void> saveWallpaperOverrides(
    String id, {
    required double depthScale,
    required double sensitivity,
  }) async {}

  @override
  Future<double?> loadWallpaperDepthOverride(String id) async => null;

  @override
  Future<double?> loadWallpaperSensitivityOverride(String id) async => null;
}

class _FakeDepthService extends DepthService {
  _FakeDepthService(this._bgImage, {super.assetCache});
  final ui.Image _bgImage;

  @override
  Future<ui.FragmentProgram?> getDepthShaderProgram() async => null;

  @override
  Future<DecodedParallaxBundle> loadWallpaperLayers(WallpaperItem item) async {
    return DecodedParallaxBundle(
      wallpaperId: item.id,
      background: _bgImage,
      midground: null,
      foreground: null,
      depthMap: null,
      isFallbackOriginal: false,
    );
  }
}

class _FakeWallpaperService extends WallpaperService {
  int liveApplyCount = 0;
  int staticApplyCount = 0;

  @override
  Future<bool> isLiveWallpaperActive() async => false;

  @override
  Future<WallpaperActionResult> applyLiveWallpaper(
    WallpaperItem item, {
    required double depthScale,
    required double sensitivity,
  }) async {
    liveApplyCount++;
    return const WallpaperActionResult(
      status: WallpaperActionResultStatus.openedLiveChooser,
      message: 'Live wallpaper setup opened.',
    );
  }

  @override
  Future<WallpaperActionResult> applyStaticWallpaper(
    WallpaperItem item, {
    required StaticWallpaperTarget target,
  }) async {
    staticApplyCount++;
    return const WallpaperActionResult(
      status: WallpaperActionResultStatus.appliedStatic,
      message: 'Static wallpaper applied.',
    );
  }

  @override
  Future<void> updateLiveSettings({
    required double depthScale,
    required double sensitivity,
  }) async {}
}

WallpaperItem _sampleItem(String id, String title, String category) {
  return WallpaperItem(
    id: id,
    title: title,
    category: category,
    composition: 'landscape',
    originalFilename: '$id.png',
    originalAsset: 'assets/images/$id.png',
    width: 2208,
    height: 3924,
    aspectRatio: 2208 / 3924,
    fileSizeBytes: 5000000,
    hasTransparency: false,
    layerWidth: 1280,
    layerHeight: 2274,
    depthMap: 'assets/depth/${id}_depth.png',
    thumbnail: 'assets/parallax/${id}_thumb.webp',
    layers: WallpaperLayers(
      background: 'assets/parallax/${id}_bg.webp',
      midground: 'assets/parallax/${id}_mid.webp',
      foreground: 'assets/parallax/${id}_fg.webp',
    ),
    depthProfile: const DepthProfile(
      fgMultiplier: 3.06,
      midMultiplier: 2.07,
      bgMultiplier: 0.70,
      depthIntensity: 0.98,
      depthGamma: 1.02,
      softBlend: false,
      fgCoverage: 0.25,
      midCoverage: 0.22,
      notes: 'Test sample profile',
    ),
    depthModel: 'Depth-Anything-V2-Small',
    processingStatus: 'success_ai_depth',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Daily wallpaper selection is date-stable and avoids recent wallpapers',
    () {
      const selector = DailyWallpaperSelector();
      final wallpapers = [
        _sampleItem('c', 'C', 'Artwork'),
        _sampleItem('a', 'A', 'Artwork'),
        _sampleItem('b', 'B', 'Artwork'),
      ];
      final day = DateTime(2026, 12, 13, 23, 59);

      final first = selector.selectWallpaperId(
        wallpapers: wallpapers,
        date: day,
        recentWallpaperIds: const [],
      );
      final reordered = selector.selectWallpaperId(
        wallpapers: wallpapers.reversed.toList(),
        date: DateTime(2026, 12, 13, 1),
        recentWallpaperIds: const [],
      );
      expect(reordered, first);

      final nextDay = selector.selectWallpaperId(
        wallpapers: wallpapers,
        date: DateTime(2026, 12, 14),
        recentWallpaperIds: [first!],
      );
      expect(nextDay, isNot(first));

      final sameDaySaved = selector.selectWallpaperId(
        wallpapers: wallpapers,
        date: day,
        recentWallpaperIds: const ['a', 'b', 'c'],
        savedWallpaperId: first,
        savedDateKey: selector.dateKey(day),
      );
      expect(sameDaySaved, first);
    },
  );

  test(
    'Daily wallpaper selection allows rotation after all items are recent',
    () {
      const selector = DailyWallpaperSelector();
      final wallpapers = [
        _sampleItem('a', 'A', 'Artwork'),
        _sampleItem('b', 'B', 'Artwork'),
      ];
      final first = selector.selectWallpaperId(
        wallpapers: wallpapers,
        date: DateTime(2026, 12, 13),
        recentWallpaperIds: const [],
      )!;
      final second = selector.selectWallpaperId(
        wallpapers: wallpapers,
        date: DateTime(2026, 12, 14),
        recentWallpaperIds: [first],
      )!;
      final third = selector.selectWallpaperId(
        wallpapers: wallpapers,
        date: DateTime(2026, 12, 15),
        recentWallpaperIds: [first, second],
      )!;
      expect(second, isNot(first));
      expect(third, first);
    },
  );

  test('ImageUtils overscan and softClamp bounds', () {
    expect(ImageUtils.softClamp(0.0), closeTo(0.0, 1e-6));
    expect(ImageUtils.softClamp(10.0), lessThanOrEqualTo(1.0));
    expect(ImageUtils.softClamp(-10.0), greaterThanOrEqualTo(-1.0));
    expect(ImageUtils.safeOverscanScale(0.04), greaterThan(1.09));
  });

  test('SensorService spring physics converges and resets cleanly', () {
    final sensor = SensorService();
    sensor.enableIdleMotion = false;
    sensor.setPointerOffset(0.8, -0.5);
    for (var i = 0; i < 40; i++) {
      sensor.step(0.016);
    }
    expect(sensor.currentTilt.x, greaterThan(0.4));
    expect(sensor.currentTilt.y, lessThan(-0.2));

    sensor.resetPosition();
    for (var i = 0; i < 60; i++) {
      sensor.step(0.016);
    }
    expect(sensor.currentTilt.x.abs(), lessThan(0.05));
    expect(sensor.currentTilt.y.abs(), lessThan(0.05));
    sensor.dispose();
  });

  testWidgets('DEPTH gallery renders items and opens 3D preview controls', (
    tester,
  ) async {
    final bgImage = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 16, 16),
        Paint()..color = const Color(0xFF102030),
      );
      final pic = recorder.endRecording();
      final img = await pic.toImage(16, 16);
      pic.dispose();
      return img;
    });
    final items = [
      _sampleItem('samurai-mt-fuji', 'Samurai & Mt. Fuji', 'Landscape'),
      _sampleItem('aang-spirit-dragon', 'Aang & Spirit Dragon', 'Anime'),
    ];
    final repo = _FakeWallpaperRepository(items);
    final depthService = _FakeDepthService(bgImage!);
    final sensorService = SensorService();
    final wallpaperService = _FakeWallpaperService();

    await tester.pumpWidget(
      DepthWallpaperApp(
        repository: repo,
        depthService: depthService,
        sensorService: sensorService,
        wallpaperService: wallpaperService,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('DEPTH'), findsOneWidget);
    expect(find.text('Experience Wallpapers in 3D'), findsOneWidget);
    expect(find.text('All Wallpapers'), findsOneWidget);
    expect(find.text('2 wallpapers'), findsOneWidget);
    expect(find.text('Aang & Spirit Dragon'), findsWidgets);

    await tester.tap(find.text('Preview'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('SET WALLPAPER'), findsOneWidget);
    expect(find.text('Reset'), findsOneWidget);
    expect(find.text('Apply a static wallpaper instead'), findsOneWidget);

    final setWallpaperButton = find.widgetWithText(
      ElevatedButton,
      'SET WALLPAPER',
    );
    final setWallpaper = tester
        .widget<ElevatedButton>(setWallpaperButton)
        .onPressed;
    expect(setWallpaper, isNotNull);
    await tester.ensureVisible(setWallpaperButton);
    await tester.tap(setWallpaperButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();

    expect(wallpaperService.liveApplyCount, 1);
    expect(wallpaperService.staticApplyCount, 0);

    sensorService.dispose();
    depthService.clearCache();
    bgImage.dispose();
  });

  test(
    'SensorService micro-tilt responsiveness across all directions and return to center',
    () {
      final sensor = SensorService();
      sensor.enableIdleMotion = false;

      // Slight ~2.3 deg diagonal micro-tilt should trigger clearly visible (>22%) response rapidly
      for (var i = 0; i < 12; i++) {
        sensor.ingestSample(0.04, -0.04);
        sensor.step(0.016);
      }
      expect(sensor.currentTilt.x, greaterThan(0.22));
      expect(sensor.currentTilt.y, lessThan(-0.22));

      // Opposite diagonal direction
      for (var i = 0; i < 20; i++) {
        sensor.ingestSample(-0.05, 0.05);
        sensor.step(0.016);
      }
      expect(sensor.currentTilt.x, lessThan(-0.25));
      expect(sensor.currentTilt.y, greaterThan(0.25));

      // Returning phone to neutral posture returns cleanly to center
      for (var i = 0; i < 45; i++) {
        sensor.ingestSample(0.0, 0.0);
        sensor.step(0.016);
      }
      expect(sensor.currentTilt.x.abs(), lessThan(0.03));
      expect(sensor.currentTilt.y.abs(), lessThan(0.03));
      sensor.dispose();
    },
  );

  test(
    'SensorService lease ref-counting, frame deduplication, pause/resume, and invalid guards',
    () {
      final sensor = SensorService();
      sensor.enableIdleMotion = false;

      sensor.acquireClient(caller: 'HomeHero');
      sensor.acquireClient(caller: 'PreviewA');
      expect(sensor.activeClientCount, 2);

      // Releasing one client does NOT clear the remaining active client lease
      sensor.releaseClient(caller: 'HomeHero');
      expect(sensor.activeClientCount, 1);

      // Ingest valid micro-tilt, verify duplicate frameTimestamp does not double-step
      sensor.ingestSample(0.06, -0.05);
      const frame1 = Duration(milliseconds: 16);
      final first = sensor.step(0.016, frameElapsed: frame1);
      final dup = sensor.step(0.016, frameElapsed: frame1);
      expect(dup.x, equals(first.x));
      expect(dup.y, equals(first.y));

      // Invalid NaN/extreme values must never poison tilt state
      sensor.ingestSample(double.nan, double.infinity);
      final afterBad = sensor.step(0.016);
      expect(afterBad.x.isFinite, isTrue);
      expect(afterBad.y.isFinite, isTrue);

      // Pausing & resuming keeps sample responsive without manual restart
      sensor.onAppPaused();
      sensor.onAppResumed();
      sensor.ingestSample(0.08, 0.08);
      for (var i = 0; i < 12; i++) {
        sensor.step(0.016);
      }
      expect(sensor.currentTilt.x, greaterThan(0.25));
      expect(sensor.currentTilt.y, greaterThan(0.25));

      sensor.releaseClient(caller: 'PreviewA');
      expect(sensor.activeClientCount, 0);
      sensor.dispose();
    },
  );

  test(
    'Real manifest validates every supported image, live video, and parallax outputs',
    () async {
      final workspaceCache = RemoteAssetCache(
        localWorkspaceFallbackDir: Directory.current,
      );
      final repo = WallpaperRepository(assetCache: workspaceCache);
      final summary = await repo.loadManifest();
      expect(summary.processedCount, summary.wallpapers.length);
      expect(summary.failedCount, 0);

      final supportedExtraImages = <String>{};
      await for (final entity in Directory('assets/extra_images')
          .list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final lower = entity.path.toLowerCase();
        if (!['.png', '.jpg', '.jpeg', '.webp']
            .any((extension) => lower.endsWith(extension))) {
          continue;
        }
        final normalizedPath = entity.path.replaceAll('\\', '/');
        final relativeStart = normalizedPath.indexOf('assets/extra_images/');
        expect(relativeStart, greaterThanOrEqualTo(0));
        supportedExtraImages.add(normalizedPath.substring(relativeStart));
      }

      final manifestJson =
          jsonDecode(await File('assets/manifest.json').readAsString())
              as Map<String, dynamic>;
      final report = (manifestJson['processing_report'] as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .where(
            (entry) =>
                (entry['file'] as String).startsWith('assets/extra_images/'),
          )
          .toList();
      final extraDupFiles = (manifestJson['duplicates_skipped'] as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .map((d) => d['file'] as String)
          .where((f) => f.startsWith('assets/extra_images/'))
          .toSet();
      expect(report.length, supportedExtraImages.length);
      expect(
        report.every(
          (entry) =>
              entry['status'] == 'duplicate_skipped' ||
              (entry['status'] != 'failed' && entry['validation_passed'] == true),
        ),
        isTrue,
      );

      final processedExtraImages = summary.wallpapers
          .where(
            (wallpaper) =>
                wallpaper.originalAsset.startsWith('assets/extra_images/'),
          )
          .toList();
      expect(
        processedExtraImages
            .map((wallpaper) => wallpaper.originalAsset)
            .toSet()
            .union(extraDupFiles),
        supportedExtraImages,
      );

      // Verify all direct local image files in assets/other_images/ are registered
      final localOtherImages = <String>{};
      await for (final entity
          in Directory('assets/other_images').list(recursive: false)) {
        if (entity is! File) continue;
        final lower = entity.path.toLowerCase();
        if (['.png', '.jpg', '.jpeg', '.webp'].any(lower.endsWith)) {
          localOtherImages.add(entity.path.replaceAll('\\', '/'));
        }
      }
      final manifestOrigs =
          summary.wallpapers.map((w) => w.originalAsset).toSet();
      for (final f in localOtherImages) {
        expect(manifestOrigs.contains(f), isTrue, reason: 'Missing $f');
      }

      // Verify all HTML/HTM files in assets/live_wall/ are either integrated as Live or logged as duplicates
      final liveWallFiles = <String>{};
      await for (final entity
          in Directory('assets/live_wall').list(recursive: true)) {
        if (entity is File) {
          liveWallFiles.add(entity.path.replaceAll('\\', '/'));
        }
      }
      final dupFiles = (manifestJson['duplicates_skipped'] as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .map((d) => d['file'] as String)
          .toSet();
      expect(liveWallFiles.length, 84);
      for (final f in liveWallFiles) {
        expect(
          manifestOrigs.contains(f) || dupFiles.contains(f),
          isTrue,
          reason: 'Unaccounted live_wall file: $f',
        );
      }
      expect(
        summary.wallpapers.where((w) => w.isLiveVideo).every((w) => w.category == 'Live'),
        isTrue,
      );

      final ids = <String>{};
      for (final w in summary.wallpapers) {
        expect(ids.add(w.id), isTrue, reason: 'Duplicate id ${w.id}');
        expect(
          w.thumbnail,
          isNotEmpty,
          reason: 'Missing thumbnail for ${w.id}',
        );
        expect(
          File(w.thumbnail).existsSync(),
          isTrue,
          reason: 'Thumbnail file missing on disk: ${w.thumbnail}',
        );

        if (w.isLiveVideo) {
          expect(w.liveVideo, isNotEmpty, reason: w.id);
          expect(
            File(w.liveVideo).existsSync(),
            isTrue,
            reason: 'Live MP4 missing on disk: ${w.liveVideo}',
          );
          continue;
        }

        expect(w.enhancedAsset, isNotEmpty, reason: w.id);
        expect(
          File(w.enhancedAsset).existsSync(),
          isTrue,
          reason: 'Missing static master for ${w.id}',
        );
        expect(w.layers.isValid, isTrue, reason: 'Invalid layers for ${w.id}');
        expect(
          File(w.layers.background).existsSync() &&
              File(w.layers.midground).existsSync() &&
              File(w.layers.foreground).existsSync(),
          isTrue,
          reason: 'Missing layer files on disk for ${w.id}',
        );
        expect(w.depthMap, isNotEmpty, reason: 'Missing depth map for ${w.id}');
        expect(
          File(w.depthMap).existsSync(),
          isTrue,
          reason: 'Missing depth map file for ${w.id}',
        );
        final portrait = w.height >= w.width;
        expect(
          w.layerWidth,
          greaterThanOrEqualTo(portrait ? 1080 : 1920),
          reason: 'Sub-FHD width for ${w.id}',
        );
        expect(
          w.layerHeight,
          greaterThanOrEqualTo(portrait ? 1920 : 1080),
          reason: 'Sub-FHD height for ${w.id}',
        );
        expect(
          w.depthProfile.fgCoverage,
          greaterThanOrEqualTo(0.006),
          reason: 'Empty FG for ${w.id}',
        );
        expect(
          w.depthProfile.midCoverage,
          greaterThanOrEqualTo(0.001),
          reason: 'Empty MID for ${w.id}',
        );
        expect(
          w.depthProfile.fgMultiplier,
          greaterThanOrEqualTo(3.20),
          reason: w.id,
        );
        expect(
          w.depthProfile.midMultiplier,
          greaterThanOrEqualTo(2.00),
          reason: w.id,
        );
        expect(
          w.depthProfile.bgMultiplier,
          greaterThanOrEqualTo(0.68),
          reason: w.id,
        );
      }
      workspaceCache.dispose();
    },
  );

  testWidgets('Offline state shows retry UI and recovers when connection returns', (
    tester,
  ) async {
    final bgRecorder = ui.PictureRecorder();
    final bgCanvas = Canvas(bgRecorder);
    bgCanvas.drawRect(
      const Rect.fromLTWH(0, 0, 8, 8),
      Paint()..color = const Color(0xFF102030),
    );
    final pic = bgRecorder.endRecording();
    final bgImage = await tester.runAsync(() => pic.toImage(8, 8));
    pic.dispose();

    final repo = _FakeWallpaperRepository([
      _sampleItem('samurai-mt-fuji', 'Samurai & Mt. Fuji', 'Landscape'),
    ]);
    repo.throwOffline = true;
    final depthService = _FakeDepthService(bgImage!);
    final sensorService = SensorService();
    final wallpaperService = _FakeWallpaperService();

    await tester.pumpWidget(
      DepthWallpaperApp(
        repository: repo,
        depthService: depthService,
        sensorService: sensorService,
        wallpaperService: wallpaperService,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.text('Internet connection required to load wallpapers.'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);

    repo.throwOffline = false;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('All Wallpapers'), findsOneWidget);
    expect(find.text('Samurai & Mt. Fuji'), findsWidgets);

    sensorService.dispose();
    depthService.clearCache();
    bgImage.dispose();
  });

  testWidgets('Live video wallpaper shows LIVE badge and preserves video preview mode', (
    tester,
  ) async {
    final bgRecorder = ui.PictureRecorder();
    final bgCanvas = Canvas(bgRecorder);
    bgCanvas.drawRect(
      const Rect.fromLTWH(0, 0, 8, 8),
      Paint()..color = const Color(0xFF102030),
    );
    final pic = bgRecorder.endRecording();
    final bgImage = await tester.runAsync(() => pic.toImage(8, 8));
    pic.dispose();

    const liveItem = WallpaperItem(
      id: 'loki-live',
      title: 'Loki Timeline Live',
      category: 'Live',
      composition: 'live_video',
      originalFilename: 'loki.mp4',
      originalAsset: 'assets/other_images/617837642706497125.html',
      wallpaperType: 'live_video',
      liveVideo: 'assets/live/loki.mp4',
      videoFps: 60.0,
      videoDurationSec: 20.0,
      width: 720,
      height: 1344,
      aspectRatio: 720 / 1344,
      fileSizeBytes: 6000000,
      hasTransparency: false,
      layerWidth: 720,
      layerHeight: 1344,
      depthMap: '',
      thumbnail: 'assets/live/loki_thumb.webp',
      layers: WallpaperLayers(
        background: 'assets/live/loki_thumb.webp',
        midground: '',
        foreground: '',
      ),
      depthProfile: DepthProfile(
        fgMultiplier: 3.5,
        midMultiplier: 2.2,
        bgMultiplier: 0.8,
        depthIntensity: 0.96,
        depthGamma: 1.0,
        softBlend: false,
        fgCoverage: 0.25,
        midCoverage: 0.25,
        notes: 'Live video',
      ),
      depthModel: 'Native-Live-Video',
      processingStatus: 'live_video_preserved',
    );

    final tempCacheDir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('depth_live_test_'),
    );
    final cache = RemoteAssetCache(
      cacheDirectory: tempCacheDir,
      connectivityProbe: () async => true,
      fetcher: (_) async => Uint8List.fromList([0, 0, 0, 24, 102, 116, 121, 112]),
    );
    final repo = _FakeWallpaperRepository([liveItem], assetCache: cache);
    final depthService = _FakeDepthService(bgImage!, assetCache: cache);
    final sensorService = SensorService();
    final wallpaperService = _FakeWallpaperService();

    await tester.pumpWidget(
      DepthWallpaperApp(
        assetCache: cache,
        repository: repo,
        depthService: depthService,
        sensorService: sensorService,
        wallpaperService: wallpaperService,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('LIVE'), findsWidgets);
    await tester.tap(find.text('Preview'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.textContaining('Live Video Loop'), findsOneWidget);
    expect(find.text('SET WALLPAPER'), findsOneWidget);
    expect(find.text('Apply a static wallpaper instead'), findsNothing);

    await tester.runAsync(() => tempCacheDir!.delete(recursive: true));
    sensorService.dispose();
    depthService.clearCache();
    cache.dispose();
    bgImage.dispose();
  });

  testWidgets('Gallery shows category counts, Live category tab, and search across imported folders', (
    tester,
  ) async {
    final bgRecorder = ui.PictureRecorder();
    final bgCanvas = Canvas(bgRecorder);
    bgCanvas.drawRect(
      const Rect.fromLTWH(0, 0, 8, 8),
      Paint()..color = const Color(0xFF102030),
    );
    final pic = bgRecorder.endRecording();
    final bgImage = await tester.runAsync(() => pic.toImage(8, 8));
    pic.dispose();

    const liveItem = WallpaperItem(
      id: 'loki-live',
      title: 'Loki Timeline Live',
      category: 'Live',
      composition: 'live_video',
      originalFilename: 'loki-sacrifice-live-wallpaper-617837642706497125.mp4',
      originalAsset: 'assets/other_images/617837642706497125.html',
      wallpaperType: 'live_video',
      liveVideo: 'assets/live/loki-sacrifice-live-wallpaper-617837642706497125.mp4',
      videoFps: 60.0,
      videoDurationSec: 20.0,
      width: 720,
      height: 1344,
      aspectRatio: 720 / 1344,
      fileSizeBytes: 6000000,
      hasTransparency: false,
      layerWidth: 720,
      layerHeight: 1344,
      depthMap: '',
      thumbnail: 'assets/live/loki_thumb.webp',
      layers: WallpaperLayers(
        background: 'assets/live/loki_thumb.webp',
        midground: '',
        foreground: '',
      ),
      depthProfile: DepthProfile(
        fgMultiplier: 3.5,
        midMultiplier: 2.2,
        bgMultiplier: 0.8,
        depthIntensity: 0.96,
        depthGamma: 1.0,
        softBlend: false,
        fgCoverage: 0.25,
        midCoverage: 0.25,
        notes: 'Live video',
      ),
      depthModel: 'Native-Live-Video',
      processingStatus: 'live_video_preserved',
    );
    const otherImg = WallpaperItem(
      id: '28730',
      title: 'Okarun Demon Mask',
      category: 'Anime',
      composition: 'anime',
      originalFilename: '28730.jpg',
      originalAsset: 'assets/other_images/28730.jpg',
      width: 1080,
      height: 1920,
      aspectRatio: 0.5625,
      fileSizeBytes: 500000,
      hasTransparency: false,
      layerWidth: 1080,
      layerHeight: 1920,
      depthMap: 'assets/depth/28730_depth.png',
      thumbnail: 'assets/parallax/28730_thumb.webp',
      layers: WallpaperLayers(
        background: 'assets/parallax/28730_bg.webp',
        midground: 'assets/parallax/28730_mid.webp',
        foreground: 'assets/parallax/28730_fg.webp',
      ),
      depthProfile: DepthProfile(
        fgMultiplier: 3.62,
        midMultiplier: 2.28,
        bgMultiplier: 0.8,
        depthIntensity: 0.52,
        depthGamma: 1.02,
        softBlend: false,
        fgCoverage: 0.25,
        midCoverage: 0.25,
        notes: 'Okarun',
      ),
      depthModel: 'Depth-Anything-V2-Base',
      processingStatus: 'success_ai_depth',
    );
    const moreImg = WallpaperItem(
      id: 'vishnu-sheshnag',
      title: 'Vishnu on Sheshnag',
      category: 'Mythology',
      composition: 'portrait',
      originalFilename: 'vishnu-sheshnag.png',
      originalAsset: 'assets/more_images/vishnu-sheshnag.png',
      width: 1080,
      height: 1920,
      aspectRatio: 0.5625,
      fileSizeBytes: 900000,
      hasTransparency: false,
      layerWidth: 1080,
      layerHeight: 1920,
      depthMap: 'assets/depth/vishnu-sheshnag_depth.png',
      thumbnail: 'assets/parallax/vishnu-sheshnag_thumb.webp',
      layers: WallpaperLayers(
        background: 'assets/parallax/vishnu-sheshnag_bg.webp',
        midground: 'assets/parallax/vishnu-sheshnag_mid.webp',
        foreground: 'assets/parallax/vishnu-sheshnag_fg.webp',
      ),
      depthProfile: DepthProfile(
        fgMultiplier: 3.6,
        midMultiplier: 2.25,
        bgMultiplier: 0.8,
        depthIntensity: 0.52,
        depthGamma: 1.0,
        softBlend: false,
        fgCoverage: 0.25,
        midCoverage: 0.25,
        notes: 'Vishnu',
      ),
      depthModel: 'Depth-Anything-V2-Base',
      processingStatus: 'success_ai_depth',
    );

    final tempCacheDir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('depth_gallery_search_test_'),
    );
    final cache = RemoteAssetCache(
      cacheDirectory: tempCacheDir,
      connectivityProbe: () async => false,
    );
    final repo = _FakeWallpaperRepository(
      [otherImg, moreImg, liveItem],
      assetCache: cache,
    );
    final depthService = _FakeDepthService(bgImage!, assetCache: cache);
    final sensorService = SensorService();
    final wallpaperService = _FakeWallpaperService();

    await tester.pumpWidget(
      DepthWallpaperApp(
        assetCache: cache,
        repository: repo,
        depthService: depthService,
        sensorService: sensorService,
        wallpaperService: wallpaperService,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('All · 3'), findsOneWidget);
    expect(find.text('Live · 1'), findsOneWidget);
    expect(find.text('Anime · 1'), findsOneWidget);
    expect(find.text('Mythology · 1'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('category_chip_Live')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('1 wallpaper'), findsOneWidget);
    expect(find.text('Loki Timeline Live'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('category_chip_All')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('3 wallpapers'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('gallery_search_field')),
      '28730',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Search Results'), findsOneWidget);
    expect(find.text('1 wallpaper'), findsOneWidget);
    expect(find.text('Okarun Demon Mask'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('gallery_search_clear')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('3 wallpapers'), findsOneWidget);

    await tester.runAsync(() => tempCacheDir!.delete(recursive: true));
    sensorService.dispose();
    depthService.clearCache();
    cache.dispose();
    bgImage.dispose();
  });

  test('RemoteAssetCache serves cached manifest offline and throws when empty offline', () async {
    final tempDir = await Directory.systemTemp.createTemp('depth_cache_test_');
    var online = false;
    final cache = RemoteAssetCache(
      cacheDirectory: tempDir,
      allowBundledFallback: false,
      connectivityProbe: () async => online,
      fetcher: (_) async => Uint8List.fromList(utf8.encode('{"wallpapers":[]}')),
    );

    await expectLater(
      cache.loadManifestString(),
      throwsA(isA<NetworkUnavailableException>()),
    );

    online = true;
    final fresh = await cache.loadManifestString();
    expect(fresh.fromCache, isFalse);
    expect(fresh.offlineRefreshFailed, isFalse);

    online = false;
    final cachedFallback = await cache.loadManifestString();
    expect(cachedFallback.fromCache, isTrue);
    expect(cachedFallback.offlineRefreshFailed, isTrue);

    cache.dispose();
    await tempDir.delete(recursive: true);
  });

  test('RemoteAssetCache prevents stale remote manifest from downgrading newer bundled 346 catalog', () async {
    final tempDir = await Directory.systemTemp.createTemp('depth_downgrade_guard_');
    // Seed disk cache with an older 263-style 1-item manifest
    final oldCachedFile = File('${tempDir.path}/assets/manifest.json');
    await oldCachedFile.parent.create(recursive: true);
    await oldCachedFile.writeAsString('{"wallpapers":[{"id":"old-1"}]}');

    final cache = RemoteAssetCache(
      cacheDirectory: tempDir,
      connectivityProbe: () async => true,
      // Remote CDN still has only 2 items while bundled unpushed has 3 items
      fetcher: (_) async => Uint8List.fromList(
        utf8.encode('{"wallpapers":[{"id":"r-1"},{"id":"r-2"}]}'),
      ),
      bundledManifestLoader: () async =>
          '{"wallpapers":[{"id":"b-1"},{"id":"b-2"},{"id":"b-3"}]}',
    );

    final res = await cache.loadManifestString(forceRefresh: true);
    final decoded = jsonDecode(res.content) as Map<String, dynamic>;
    expect((decoded['wallpapers'] as List).length, 3);
    // Verify disk cache itself was upgraded cleanly to the 3-item manifest
    final persisted = jsonDecode(await oldCachedFile.readAsString()) as Map<String, dynamic>;
    expect((persisted['wallpapers'] as List).length, 3);

    // Now simulate remote overtaking bundled count (e.g. 4 items after push)
    final cacheAfterPush = RemoteAssetCache(
      cacheDirectory: tempDir,
      connectivityProbe: () async => true,
      fetcher: (_) async => Uint8List.fromList(
        utf8.encode('{"wallpapers":[{"id":"r-1"},{"id":"r-2"},{"id":"r-3"},{"id":"r-4"}]}'),
      ),
      bundledManifestLoader: () async =>
          '{"wallpapers":[{"id":"b-1"},{"id":"b-2"},{"id":"b-3"}]}',
    );
    final resAfterPush = await cacheAfterPush.loadManifestString(forceRefresh: true);
    final decodedPush = jsonDecode(resAfterPush.content) as Map<String, dynamic>;
    expect((decodedPush['wallpapers'] as List).length, 4);

    cache.dispose();
    cacheAfterPush.dispose();
    await tempDir.delete(recursive: true);
  });
}
