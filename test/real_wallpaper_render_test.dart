import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wallpaper2/services/depth_service.dart';
import 'package:wallpaper2/services/remote_asset_cache.dart';
import 'package:wallpaper2/services/sensor_service.dart';
import 'package:wallpaper2/services/wallpaper_repository.dart';
import 'package:wallpaper2/widgets/depth_layer_renderer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('All real wallpaper layers move at maximum tilt without gaps', (
    tester,
  ) async {
    final oldSize = tester.view.physicalSize;
    final oldDpr = tester.view.devicePixelRatio;
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.physicalSize = oldSize;
      tester.view.devicePixelRatio = oldDpr;
    });

    final cache = RemoteAssetCache(localWorkspaceFallbackDir: Directory.current);
    final summary = await tester.runAsync(
      () => WallpaperRepository(assetCache: cache).loadManifest(),
    );
    expect(summary, isNotNull);
    final service = DepthService(assetCache: cache);
    final tilt = ValueNotifier(TiltState.zero);

    for (final item in summary!.wallpapers) {
      if (item.isLiveVideo) {
        expect(File(item.liveVideo).existsSync(), isTrue, reason: item.id);
        continue;
      }
      final bundle = await tester.runAsync(
        () => service.loadWallpaperLayers(item),
      );
      expect(bundle, isNotNull);
      final layers = bundle!;
      final id = item.id;
      Uint8List? previousPixels;

      for (final position in const [
        TiltState(1, 0),
        TiltState(-1, 0),
        TiltState(0, 1),
        TiltState(0, -1),
        TiltState(1, 1),
        TiltState(-1, -1),
      ]) {
        tilt.value = position;
        await tester.pumpWidget(
          MaterialApp(
            home: RepaintBoundary(
              key: const ValueKey('wallpaper-frame'),
              child: SizedBox(
                width: 360,
                height: 800,
                child: DepthLayerRenderer(
                  bundle: layers,
                  profile: item.depthProfile,
                  tiltListenable: tilt,
                  enableContinuousWarp: false,
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('wallpaper-frame')),
        );
        final data = await tester.runAsync(() async {
          final rendered = await boundary.toImage();
          try {
            return await rendered.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
          } finally {
            rendered.dispose();
          }
        });
        expect(data, isNotNull, reason: '$id at $position');
        final pixels = Uint8List.view(
          data!.buffer,
          data.offsetInBytes,
          data.lengthInBytes,
        );
        final colors = <int>{};
        var alphaGaps = 0;
        for (var i = 0; i < pixels.length; i += 4) {
          if (pixels[i + 3] != 255) {
            alphaGaps++;
          }
          if (i % 256 == 0) {
            colors.add(
              (pixels[i] << 16) | (pixels[i + 1] << 8) | pixels[i + 2],
            );
          }
        }
        expect(alphaGaps, 0, reason: '$id at $position has alpha gaps');
        expect(
          colors.length,
          greaterThan(1),
          reason: '$id at $position is blank',
        );
        if (previousPixels != null) {
          var changedSamples = 0;
          for (var i = 0; i < pixels.length; i += 64) {
            if (pixels[i] != previousPixels[i] ||
                pixels[i + 1] != previousPixels[i + 1] ||
                pixels[i + 2] != previousPixels[i + 2]) {
              changedSamples++;
            }
          }
          expect(
            changedSamples,
            greaterThan(0),
            reason: '$id did not move from the previous tilt pose',
          );
        }
        previousPixels = Uint8List.fromList(pixels);
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      service.clearCache();
    }

    tilt.dispose();
  });
}
