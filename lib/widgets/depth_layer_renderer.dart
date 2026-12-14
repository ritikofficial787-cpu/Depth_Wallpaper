import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/wallpaper_model.dart';
import '../services/sensor_service.dart';
import '../utils/image_utils.dart';

/// High-FPS multi-layer 3D parallax painter using continuous GLSL depth warping
/// (when available) + perspective-tilted foreground rendering.
class DepthLayerRenderer extends StatefulWidget {
  const DepthLayerRenderer({
    super.key,
    required this.bundle,
    required this.profile,
    required this.tiltListenable,
    this.shaderProgram,
    this.depthScale = 1.0,
    this.enableContinuousWarp = true,
    this.showDepthMapOverlay = false,
  });

  final DecodedParallaxBundle bundle;
  final DepthProfile profile;
  final ValueListenable<TiltState> tiltListenable;
  final ui.FragmentProgram? shaderProgram;
  final double depthScale;
  final bool enableContinuousWarp;
  final bool showDepthMapOverlay;

  @override
  State<DepthLayerRenderer> createState() => _DepthLayerRendererState();
}

class _DepthLayerRendererState extends State<DepthLayerRenderer> {
  ui.FragmentShader? _bgShader;
  ui.FragmentShader? _midShader;

  @override
  void initState() {
    super.initState();
    _initShaders();
  }

  @override
  void didUpdateWidget(covariant DepthLayerRenderer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.shaderProgram != widget.shaderProgram) {
      _disposeShaders();
      _initShaders();
    }
  }

  void _initShaders() {
    final program = widget.shaderProgram;
    if (program == null) return;
    _bgShader = program.fragmentShader();
    _midShader = program.fragmentShader();
  }

  void _disposeShaders() {
    _bgShader?.dispose();
    _midShader?.dispose();
    _bgShader = null;
    _midShader = null;
  }

  @override
  void dispose() {
    _disposeShaders();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        isComplex: true,
        willChange: true,
        painter: _DepthLayerPainter(
          bundle: widget.bundle,
          profile: widget.profile,
          tiltListenable: widget.tiltListenable,
          bgShader: _bgShader,
          midShader: _midShader,
          depthScale: widget.depthScale,
          enableContinuousWarp: widget.enableContinuousWarp,
          showDepthMapOverlay: widget.showDepthMapOverlay,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _DepthLayerPainter extends CustomPainter {
  _DepthLayerPainter({
    required this.bundle,
    required this.profile,
    required this.tiltListenable,
    required this.bgShader,
    required this.midShader,
    required this.depthScale,
    required this.enableContinuousWarp,
    required this.showDepthMapOverlay,
  }) : super(repaint: tiltListenable);

  final DecodedParallaxBundle bundle;
  final DepthProfile profile;
  final ValueListenable<TiltState> tiltListenable;
  final ui.FragmentShader? bgShader;
  final ui.FragmentShader? midShader;
  final double depthScale;
  final bool enableContinuousWarp;
  final bool showDepthMapOverlay;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    if (showDepthMapOverlay && bundle.depthMap != null) {
      _paintCoverImage(
        canvas,
        size,
        bundle.depthMap!,
        shiftUv: Offset.zero,
        scale: 1.0,
      );
      return;
    }

    final tilt = tiltListenable.value;
    final clampedDepth = depthScale.clamp(0.0, 2.0);
    final screenAspect = (size.width / math.max(size.height, 1.0)).clamp(0.35, 1.8);
    // Keep vertical shift isotropically balanced on tall portrait screens while
    // respecting layer overlap margins.
    final yAspectScale = (screenAspect * 1.25).clamp(0.46, 1.0);

    // Tuned base unit for 3.5x foreground / 2.2x midground / 0.8x background multipliers
    final baseUnit = 0.025 * profile.depthIntensity * clampedDepth;

    final bgShiftX = (baseUnit * profile.bgMultiplier).clamp(0.0, 0.040);
    final midShiftX = (baseUnit * profile.midMultiplier).clamp(0.0, 0.082);
    final fgShiftX = (baseUnit * profile.fgMultiplier).clamp(0.0, 0.125);

    final bgShift = Offset(bgShiftX, bgShiftX * yAspectScale);
    final midShift = Offset(midShiftX, midShiftX * yAspectScale);
    final fgShift = Offset(fgShiftX, fgShiftX * yAspectScale);

    final depthImg = bundle.depthMap;
    final canWarp = enableContinuousWarp && depthImg != null && !bundle.isFallbackOriginal;

    // 1. Background layer (0.8x base + continuous 3D relief warp)
    if (canWarp && bgShader != null) {
      final warpX = (0.025 * profile.depthIntensity * clampedDepth).clamp(0.0, 0.042);
      final warp = Offset(warpX, warpX * yAspectScale);
      final scale = ImageUtils.safeOverscanScale(
        math.max(bgShift.dx + warp.dx, bgShift.dy + warp.dy),
      );
      _paintShaderLayer(
        canvas,
        size,
        shader: bgShader!,
        image: bundle.background,
        depth: depthImg,
        tilt: tilt,
        layerShift: bgShift,
        depthWarp: warp,
        scale: scale,
      );
    } else {
      final fbX = bundle.isFallbackOriginal
          ? (baseUnit * 1.4).clamp(0.0, 0.06)
          : bgShift.dx;
      final fb = Offset(fbX, fbX * yAspectScale);
      _paintCoverImage(
        canvas,
        size,
        bundle.background,
        shiftUv: Offset(tilt.x * fb.dx, tilt.y * fb.dy),
        scale: ImageUtils.safeOverscanScale(math.max(fb.dx, fb.dy)),
      );
    }

    // 2. Midground layer (2.2x base + depth relief + subtle perspective)
    final midImg = bundle.midground;
    if (midImg != null) {
      if (canWarp && midShader != null) {
        final warpX = (0.014 * profile.depthIntensity * clampedDepth).clamp(0.0, 0.026);
        final warp = Offset(warpX, warpX * yAspectScale);
        final scale = ImageUtils.safeOverscanScale(
          math.max(midShift.dx + warp.dx, midShift.dy + warp.dy),
        );
        _paintShaderLayer(
          canvas,
          size,
          shader: midShader!,
          image: midImg,
          depth: depthImg,
          tilt: tilt,
          layerShift: midShift,
          depthWarp: warp,
          scale: scale,
        );
      } else {
        _paintCoverImage(
          canvas,
          size,
          midImg,
          shiftUv: Offset(tilt.x * midShift.dx, tilt.y * midShift.dy),
          scale: ImageUtils.safeOverscanScale(math.max(midShift.dx, midShift.dy)),
        );
      }
    }

    // 3. Foreground layer (3.5x base + 3D perspective rotation)
    final fgImg = bundle.foreground;
    if (fgImg != null) {
      final scale = ImageUtils.safeOverscanScale(
        math.max(fgShift.dx, fgShift.dy) + 0.016,
      );
      canvas.save();
      final cx = size.width * 0.5;
      final cy = size.height * 0.5;
      final perspective = Matrix4.identity()
        ..translateByDouble(cx, cy, 0.0, 1.0)
        ..setEntry(3, 2, 0.0009)
        ..rotateY(-tilt.x * 0.056 * clampedDepth)
        ..rotateX(tilt.y * 0.056 * clampedDepth)
        ..translateByDouble(-cx, -cy, 0.0, 1.0);
      canvas.transform(perspective.storage);

      _paintCoverImage(
        canvas,
        size,
        fgImg,
        shiftUv: Offset(tilt.x * fgShift.dx, tilt.y * fgShift.dy),
        scale: scale,
        quality: FilterQuality.high,
      );
      canvas.restore();
    }
  }

  void _paintShaderLayer(
    Canvas canvas,
    Size size, {
    required ui.FragmentShader shader,
    required ui.Image image,
    required ui.Image depth,
    required TiltState tilt,
    required Offset layerShift,
    required Offset depthWarp,
    required double scale,
  }) {
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, image.width.toDouble())
      ..setFloat(3, image.height.toDouble())
      ..setFloat(4, tilt.x)
      ..setFloat(5, tilt.y)
      ..setFloat(6, layerShift.dx)
      ..setFloat(7, layerShift.dy)
      ..setFloat(8, depthWarp.dx)
      ..setFloat(9, depthWarp.dy)
      ..setFloat(10, scale)
      ..setImageSampler(0, image)
      ..setImageSampler(1, depth);

    canvas.drawRect(
      Offset.zero & size,
      Paint()..shader = shader,
    );
  }

  void _paintCoverImage(
    Canvas canvas,
    Size size,
    ui.Image image, {
    required Offset shiftUv,
    required double scale,
    FilterQuality quality = FilterQuality.medium,
  }) {
    final imgW = image.width.toDouble();
    final imgH = image.height.toDouble();
    final screenAspect = size.width / size.height;
    final imgAspect = imgW / imgH;

    double drawW;
    double drawH;
    if (screenAspect > imgAspect) {
      drawW = size.width * scale;
      drawH = drawW / imgAspect;
    } else {
      drawH = size.height * scale;
      drawW = drawH * imgAspect;
    }

    final dx = (size.width - drawW) * 0.5 + shiftUv.dx * size.width;
    final dy = (size.height - drawH) * 0.5 + shiftUv.dy * size.height;

    final src = Rect.fromLTWH(0, 0, imgW, imgH);
    final dst = Rect.fromLTWH(dx, dy, drawW, drawH);

    canvas.drawImageRect(
      image,
      src,
      dst,
      Paint()..filterQuality = quality,
    );
  }

  @override
  bool shouldRepaint(covariant _DepthLayerPainter oldDelegate) {
    return oldDelegate.bundle != bundle ||
        oldDelegate.profile != profile ||
        oldDelegate.bgShader != bgShader ||
        oldDelegate.midShader != midShader ||
        oldDelegate.depthScale != depthScale ||
        oldDelegate.enableContinuousWarp != enableContinuousWarp ||
        oldDelegate.showDepthMapOverlay != showDepthMapOverlay;
  }
}
