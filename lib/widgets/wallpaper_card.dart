import 'package:flutter/material.dart';

import '../models/wallpaper_model.dart';
import '../services/remote_asset_cache.dart';
import 'cached_asset_image.dart';

/// Premium minimal gallery card showing wallpaper thumbnail, subtle 3D/LIVE badge,
/// and clean dark typography.
class WallpaperCard extends StatelessWidget {
  const WallpaperCard({
    super.key,
    required this.wallpaper,
    required this.onTap,
    this.assetCache,
    this.isActiveLive = false,
  });

  final WallpaperItem wallpaper;
  final VoidCallback onTap;
  final RemoteAssetCache? assetCache;
  final bool isActiveLive;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF111319),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isActiveLive
                ? const Color(0xFF7CE7FF).withValues(alpha: 0.65)
                : Colors.white.withValues(alpha: 0.08),
            width: isActiveLive ? 1.3 : 1.0,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: AspectRatio(
          aspectRatio: 0.58,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Hero(
                tag: 'wallpaper_${wallpaper.id}',
                child: CachedAssetImage(
                  assetPath: wallpaper.displayThumbnail,
                  assetCache: assetCache ?? RemoteAssetCache(),
                  fit: BoxFit.cover,
                  cacheWidth: 580,
                  filterQuality: FilterQuality.medium,
                ),
              ),
              // Subtle bottom legibility gradient
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.45, 1.0],
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.82),
                      ],
                    ),
                  ),
                ),
              ),
              // Top-right compact depth badge
              if (wallpaper.isProcessed)
                Positioned(
                  top: 10,
                  right: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.52),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.16),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          wallpaper.isLiveVideo
                              ? Icons.play_circle_outline_rounded
                              : Icons.layers_rounded,
                          size: 10,
                          color: wallpaper.isLiveVideo || wallpaper.isAiDepth
                              ? const Color(0xFF7CE7FF)
                              : Colors.amberAccent,
                        ),
                        const SizedBox(width: 3),
                        Text(
                          wallpaper.isLiveVideo
                              ? 'LIVE'
                              : (isActiveLive ? 'LIVE' : '3D'),
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            color: wallpaper.isLiveVideo || isActiveLive
                                ? const Color(0xFF7CE7FF)
                                : Colors.white.withValues(alpha: 0.9),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              // Bottom title and category
              Positioned(
                left: 12,
                right: 12,
                bottom: 11,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      wallpaper.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      wallpaper.category,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.56),
                        fontSize: 11,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
