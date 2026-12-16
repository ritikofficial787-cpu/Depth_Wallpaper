import 'dart:io';

import 'package:flutter/material.dart';

import '../services/remote_asset_cache.dart';

/// Displays an image fetched via [RemoteAssetCache] with smooth loading state,
/// persistent disk caching, bounded decode width, and clean offline fallback.
class CachedAssetImage extends StatefulWidget {
  const CachedAssetImage({
    super.key,
    required this.assetPath,
    required this.assetCache,
    this.fit = BoxFit.cover,
    this.cacheWidth,
    this.filterQuality = FilterQuality.medium,
  });

  final String assetPath;
  final RemoteAssetCache assetCache;
  final BoxFit fit;
  final int? cacheWidth;
  final FilterQuality filterQuality;

  @override
  State<CachedAssetImage> createState() => _CachedAssetImageState();
}

class _CachedAssetImageState extends State<CachedAssetImage> {
  File? _file;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _file = widget.assetCache.peekCachedFileSync(widget.assetPath);
    if (_file == null) {
      _resolve();
    }
  }

  @override
  void didUpdateWidget(covariant CachedAssetImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.assetPath != widget.assetPath ||
        oldWidget.assetCache != widget.assetCache) {
      _file = widget.assetCache.peekCachedFileSync(widget.assetPath);
      _failed = false;
      if (_file == null) {
        _resolve();
      }
    }
  }

  Future<void> _resolve() async {
    final targetPath = widget.assetPath;
    if (targetPath.isEmpty) {
      if (mounted) setState(() => _failed = true);
      return;
    }

    final existing = await widget.assetCache.findCachedFile(targetPath);
    if (existing != null) {
      if (mounted && widget.assetPath == targetPath) {
        setState(() {
          _file = existing;
          _failed = false;
        });
      }
      return;
    }

    try {
      final downloaded = await widget.assetCache.ensureCachedFile(
        targetPath,
        isStillNeeded: () => mounted && widget.assetPath == targetPath,
      );
      if (mounted && widget.assetPath == targetPath) {
        setState(() {
          _file = downloaded;
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted && widget.assetPath == targetPath) {
        setState(() => _failed = true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    if (file != null) {
      return Image.file(
        file,
        fit: widget.fit,
        cacheWidth: widget.cacheWidth,
        filterQuality: widget.filterQuality,
        errorBuilder: (_, _, _) => _buildFallback(),
      );
    }

    if (_failed) {
      return _buildFallback();
    }

    return Container(
      color: const Color(0xFF13161E),
      child: const Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(
            strokeWidth: 1.6,
            color: Colors.white24,
          ),
        ),
      ),
    );
  }

  Widget _buildFallback() {
    return ColoredBox(
      color: const Color(0xFF141720),
      child: Center(
        child: IconButton(
          onPressed: () {
            setState(() => _failed = false);
            _resolve();
          },
          tooltip: 'Retry image',
          icon: const Icon(
            Icons.cloud_off_rounded,
            color: Colors.white30,
            size: 22,
          ),
        ),
      ),
    );
  }
}
