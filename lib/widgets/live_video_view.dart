import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/wallpaper_model.dart';
import '../services/remote_asset_cache.dart';
import 'cached_asset_image.dart';

/// Hardware-accelerated looping MP4 Live Wallpaper viewport backed by Android
/// `SurfaceTexture` + `MediaPlayer`, falling back cleanly to the thumbnail in tests.
class LiveVideoView extends StatefulWidget {
  const LiveVideoView({
    super.key,
    required this.wallpaper,
    required this.assetCache,
    this.onTap,
  });

  final WallpaperItem wallpaper;
  final RemoteAssetCache assetCache;
  final VoidCallback? onTap;

  @override
  State<LiveVideoView> createState() => _LiveVideoViewState();
}

class _LiveVideoViewState extends State<LiveVideoView> {
  static const MethodChannel _channel = MethodChannel(
    'com.example.wallpaper2/wallpaper',
  );

  int? _textureId;
  int _videoWidth = 720;
  int _videoHeight = 1280;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initVideo();
  }

  @override
  void didUpdateWidget(covariant LiveVideoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.wallpaper.id != widget.wallpaper.id ||
        oldWidget.wallpaper.liveVideo != widget.wallpaper.liveVideo) {
      _disposeVideo();
      _initVideo();
    }
  }

  Future<void> _initVideo() async {
    final requestedId = widget.wallpaper.id;
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final file = await widget.assetCache.ensureCachedFile(
        widget.wallpaper.liveVideo,
      );
      if (!mounted || widget.wallpaper.id != requestedId) return;

      final res = await _channel.invokeMapMethod<String, dynamic>(
        'createVideoPlayer',
        {'path': file.path},
      );
      if (!mounted || widget.wallpaper.id != requestedId) {
        final tid = (res?['textureId'] as num?)?.toInt();
        if (tid != null) {
          unawaited(_channel.invokeMethod<void>('disposeVideoPlayer', {'textureId': tid}));
        }
        return;
      }

      setState(() {
        _textureId = (res?['textureId'] as num?)?.toInt();
        _videoWidth = (res?['width'] as num?)?.toInt() ?? widget.wallpaper.width;
        _videoHeight = (res?['height'] as num?)?.toInt() ?? widget.wallpaper.height;
        _loading = false;
      });
    } on NetworkUnavailableException catch (e) {
      if (!mounted || widget.wallpaper.id != requestedId) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } on MissingPluginException {
      if (!mounted || widget.wallpaper.id != requestedId) return;
      setState(() {
        _loading = false;
      });
    } catch (e) {
      if (!mounted || widget.wallpaper.id != requestedId) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  void _disposeVideo() {
    final tid = _textureId;
    _textureId = null;
    if (tid != null) {
      unawaited(
        _channel
            .invokeMethod<void>('disposeVideoPlayer', {'textureId': tid})
            .catchError((Object _) {}),
      );
    }
  }

  @override
  void dispose() {
    _disposeVideo();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textureId = _textureId;
    Widget content;

    if (textureId != null) {
      content = SizedBox.expand(
        child: ClipRect(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: _videoWidth > 0 ? _videoWidth.toDouble() : 720,
              height: _videoHeight > 0 ? _videoHeight.toDouble() : 1280,
              child: Texture(textureId: textureId),
            ),
          ),
        ),
      );
    } else {
      content = Stack(
        fit: StackFit.expand,
        children: [
          CachedAssetImage(
            assetPath: widget.wallpaper.displayThumbnail,
            assetCache: widget.assetCache,
            fit: BoxFit.cover,
          ),
          if (_loading)
            const Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: Colors.white70,
                ),
              ),
            )
          else if (_error != null)
            Center(
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 24),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                ),
              ),
            ),
        ],
      );
    }

    if (widget.onTap == null) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: content,
    );
  }
}
