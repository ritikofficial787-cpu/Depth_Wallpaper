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
import 'package:wallpaper2/services/sensor_service.dart';
import 'package:wallpaper2/services/wallpaper_repository.dart';
import 'package:wallpaper2/services/wallpaper_service.dart';
import 'package:wallpaper2/utils/image_utils.dart';

class _FakeWallpaperRepository extends WallpaperRepository {
  _FakeWallpaperRepository(this._items);
  final List<WallpaperItem> _items;
  AppParallaxSettings _settings = const AppParallaxSettings();

  @override
  Future<WallpaperManifestSummary> loadManifest({
    bool forceRefresh = false,
  }) async {
    return WallpaperManifestSummary(
      totalImages: _items.length,
      processedCount: _items.length,
      aiDepthCount: _items.length,
      fallbackCount: 0,
      failedCount: 0,
      depthModel: 'Depth-Anything-V2-Small',
      wallpapers: _items,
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
  _FakeDepthService(this._bgImage);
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
    'Real manifest validates every supported extra image and all parallax outputs',
    () async {
      final repo = WallpaperRepository();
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
      final assetManifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final bundledAssets = assetManifest.listAssets().toSet();
      final manifestJson =
          jsonDecode(await rootBundle.loadString('assets/manifest.json'))
              as Map<String, dynamic>;
      final report = (manifestJson['processing_report'] as List<dynamic>)
          .whereType<Map<String, dynamic>>()
          .where(
            (entry) =>
                (entry['file'] as String).startsWith('assets/extra_images/'),
          )
          .toList();
      expect(report.length, supportedExtraImages.length);
      expect(
        report.every(
          (entry) =>
              entry['status'] != 'failed' && entry['validation_passed'] == true,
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
            .toSet(),
        supportedExtraImages,
      );
      for (final wallpaper in summary.wallpapers) {
        expect(wallpaper.enhancedAsset, isNotEmpty, reason: wallpaper.id);
        expect(
          bundledAssets.contains(wallpaper.enhancedAsset),
          isTrue,
          reason: 'Missing static master for ${wallpaper.id}',
        );
      }
      final ids = <String>{};
      for (final w in summary.wallpapers) {
        expect(ids.add(w.id), isTrue, reason: 'Duplicate id ${w.id}');
        expect(w.layers.isValid, isTrue, reason: 'Invalid layers for ${w.id}');
        expect(w.depthMap, isNotEmpty, reason: 'Missing depth map for ${w.id}');
        expect(
          w.thumbnail,
          isNotEmpty,
          reason: 'Missing thumbnail for ${w.id}',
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
          greaterThan(0.005),
          reason: 'Empty FG for ${w.id}',
        );
        expect(
          w.depthProfile.midCoverage,
          greaterThan(0.005),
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
    },
  );
}
