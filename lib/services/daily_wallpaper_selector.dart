import '../models/wallpaper_model.dart';

/// Chooses a stable daily wallpaper while avoiding recently shown items.
class DailyWallpaperSelector {
  const DailyWallpaperSelector();

  String dateKey(DateTime date) {
    final local = date.toLocal();
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '${local.year}-$month-$day';
  }

  String? selectWallpaperId({
    required List<WallpaperItem> wallpapers,
    required DateTime date,
    required List<String> recentWallpaperIds,
    String? savedWallpaperId,
    String? savedDateKey,
  }) {
    final ids = wallpapers.map((wallpaper) => wallpaper.id).toSet().toList()
      ..sort();
    if (ids.isEmpty) return null;

    final key = dateKey(date);
    if (savedDateKey == key && ids.contains(savedWallpaperId)) {
      return savedWallpaperId;
    }

    final recentlySeen = recentWallpaperIds.toSet();
    final unseenIds = ids.where((id) => !recentlySeen.contains(id)).toList();
    if (unseenIds.isEmpty && ids.length > 1 && recentWallpaperIds.isNotEmpty) {
      final mostRecentId = recentWallpaperIds.last;
      final fallbackIds = ids.where((id) => id != mostRecentId).toList();
      fallbackIds.sort((left, right) {
        final recency = recentWallpaperIds
            .lastIndexOf(left)
            .compareTo(recentWallpaperIds.lastIndexOf(right));
        if (recency != 0) return recency;
        return _compareForDate(left, right, key);
      });
      return fallbackIds.first;
    }

    final candidates = unseenIds.isEmpty ? ids : unseenIds;
    candidates.sort((left, right) => _compareForDate(left, right, key));
    return candidates.first;
  }

  int _compareForDate(String left, String right, String dateKey) {
    final score = _stableHash(
      '$dateKey|$left',
    ).compareTo(_stableHash('$dateKey|$right'));
    return score == 0 ? left.compareTo(right) : score;
  }

  int _stableHash(String value) {
    var hash = 0x811c9dc5;
    for (final codeUnit in value.codeUnits) {
      hash = ((hash ^ codeUnit) * 0x01000193) & 0xffffffff;
    }
    return hash;
  }
}
