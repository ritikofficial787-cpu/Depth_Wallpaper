import 'dart:async';
import 'dart:collection';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/wallpaper_model.dart';
import 'remote_asset_cache.dart';

/// Loads and caches full-resolution parallax layers + depth shader on demand,
/// using reference-counted GPU image ownership so switching wallpapers or
/// evicting older LRU items never disposes `ui.Image` handles still being painted.
class DepthService {
  DepthService({RemoteAssetCache? assetCache})
    : _assetCache = assetCache ?? RemoteAssetCache();

  static const int _maxCachedBundles = 4;
  static const String _shaderAssetPath = 'shaders/depth_warp.frag';

  final RemoteAssetCache _assetCache;
  RemoteAssetCache get assetCache => _assetCache;

  final LinkedHashMap<String, DecodedParallaxBundle> _cache =
      LinkedHashMap<String, DecodedParallaxBundle>();
  final Map<String, Future<DecodedParallaxBundle>> _inFlight = {};
  final Map<String, int> _refCounts = {};
  final Set<DecodedParallaxBundle> _pendingDispose = {};

  ui.FragmentProgram? _shaderProgram;
  bool _shaderAttempted = false;

  Future<ui.FragmentProgram?> getDepthShaderProgram() async {
    if (_shaderAttempted) return _shaderProgram;
    _shaderAttempted = true;
    try {
      _shaderProgram = await ui.FragmentProgram.fromAsset(_shaderAssetPath);
    } catch (e) {
      debugPrint('DEPTH_PARALLAX Depth shader load unavailable: $e');
      _shaderProgram = null;
    }
    return _shaderProgram;
  }

  /// Acquires decoded layers for [item] and increments its reference count.
  /// Callers should call [releaseWallpaperLayers] when done rendering that bundle.
  Future<DecodedParallaxBundle> acquireWallpaperLayers(WallpaperItem item) async {
    final bundle = await loadWallpaperLayers(item);
    retainBundle(bundle);
    return bundle;
  }

  /// Increments the active consumer reference count for [bundle].
  void retainBundle(DecodedParallaxBundle bundle) {
    _pendingDispose.remove(bundle);
    _refCounts[bundle.wallpaperId] = (_refCounts[bundle.wallpaperId] ?? 0) + 1;
  }

  /// Decrements the active consumer reference count for [bundle]. Disposes GPU
  /// textures only once no active widget holds a reference AND it was evicted.
  void releaseWallpaperLayers(DecodedParallaxBundle bundle) {
    final id = bundle.wallpaperId;
    final nextCount = (_refCounts[id] ?? 0) - 1;
    if (nextCount <= 0) {
      _refCounts.remove(id);
      if (_pendingDispose.remove(bundle)) {
        bundle.dispose();
        debugPrint('DEPTH_PARALLAX Disposed evicted bundle: $id');
      }
    } else {
      _refCounts[id] = nextCount;
    }
  }

  /// Loads decoded `ui.Image` layers for [item], evicting oldest entries beyond
  /// [_maxCachedBundles] safely without destroying in-use textures.
  Future<DecodedParallaxBundle> loadWallpaperLayers(WallpaperItem item) {
    final existing = _cache.remove(item.id);
    if (existing != null) {
      _cache[item.id] = existing;
      return Future.value(existing);
    }

    final activeFuture = _inFlight[item.id];
    if (activeFuture != null) return activeFuture;

    final future = _decodeBundle(item).then((bundle) {
      _inFlight.remove(item.id);
      _insertIntoCache(item.id, bundle);
      debugPrint(
        'DEPTH_PARALLAX Depth layers loaded: id=${item.id} '
        '(${bundle.background.width}x${bundle.background.height}, '
        'mid=${bundle.midground != null}, fg=${bundle.foreground != null}, '
        'depth=${bundle.depthMap != null}, fallback=${bundle.isFallbackOriginal})',
      );
      return bundle;
    }, onError: (Object err) {
      _inFlight.remove(item.id);
      throw err;
    });

    _inFlight[item.id] = future;
    return future;
  }

  void _insertIntoCache(String id, DecodedParallaxBundle bundle) {
    final old = _cache.remove(id);
    if (old != null && old != bundle) {
      _scheduleOrDispose(old);
    }
    while (_cache.length >= _maxCachedBundles) {
      final oldestKey = _cache.keys.first;
      final evicted = _cache.remove(oldestKey);
      if (evicted != null) {
        _scheduleOrDispose(evicted);
      }
    }
    _cache[id] = bundle;
  }

  void _scheduleOrDispose(DecodedParallaxBundle bundle) {
    final refs = _refCounts[bundle.wallpaperId] ?? 0;
    if (refs <= 0) {
      bundle.dispose();
    } else {
      _pendingDispose.add(bundle);
    }
  }

  Future<DecodedParallaxBundle> _decodeBundle(WallpaperItem item) async {
    ui.Image? bg;
    ui.Image? mid;
    ui.Image? fg;
    ui.Image? depth;
    var isFallback = false;

    if (item.layers.isValid) {
      try {
        final results = await Future.wait<ui.Image?>([
          _decodeAssetImage(item.layers.background),
          _decodeAssetImage(item.layers.midground),
          _decodeAssetImage(item.layers.foreground),
          item.depthMap.isNotEmpty
              ? _decodeAssetImage(item.depthMap)
              : Future.value(null),
        ]);
        bg = results[0];
        mid = results[1];
        fg = results[2];
        depth = results[3];
      } catch (e) {
        debugPrint('DEPTH_PARALLAX Layer decode error for ${item.id}: $e');
        bg?.dispose();
        mid?.dispose();
        fg?.dispose();
        depth?.dispose();
        bg = null;
        mid = null;
        fg = null;
        depth = null;
      }
    }

    if (bg == null) {
      isFallback = true;
      final staticFallbackPath = item.bestStaticAsset;
      bg = await _decodeAssetImage(
        staticFallbackPath,
        targetWidth: 1440,
      );
      if (bg == null) {
        throw StateError('Unable to decode wallpaper asset: $staticFallbackPath');
      }
    }

    return DecodedParallaxBundle(
      wallpaperId: item.id,
      background: bg,
      midground: mid,
      foreground: fg,
      depthMap: depth,
      isFallbackOriginal: isFallback,
    );
  }

  Future<ui.Image?> _decodeAssetImage(
    String assetPath, {
    int? targetWidth,
  }) async {
    if (assetPath.isEmpty) return null;
    Uint8List bytes;
    try {
      bytes = await _assetCache.loadBytes(assetPath);
    } catch (_) {
      final data = await rootBundle.load(assetPath);
      bytes = data.buffer.asUint8List();
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    int? decodeW;
    int? decodeH;
    if (targetWidth != null && descriptor.width > targetWidth) {
      decodeW = targetWidth;
      decodeH = (descriptor.height * targetWidth / descriptor.width).round();
    }
    final codec = await descriptor.instantiateCodec(
      targetWidth: decodeW,
      targetHeight: decodeH,
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    return frame.image;
  }

  void clearCache() {
    for (final bundle in _cache.values) {
      _scheduleOrDispose(bundle);
    }
    _cache.clear();
    final stillDead = _pendingDispose
        .where((b) => (_refCounts[b.wallpaperId] ?? 0) <= 0)
        .toList();
    for (final b in stillDead) {
      _pendingDispose.remove(b);
      b.dispose();
    }
  }
}
