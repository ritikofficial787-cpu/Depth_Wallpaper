import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io' show Directory, File, HttpClient, HttpException, HttpHeaders, HttpStatus, InternetAddress, SocketException;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Thrown when remote wallpaper assets or manifest cannot be loaded offline.
class NetworkUnavailableException implements Exception {
  const NetworkUnavailableException([
    this.message = 'Internet connection required to load wallpapers.',
  ]);

  final String message;

  @override
  String toString() => message;
}

class _CancelledAssetRequestException implements Exception {
  const _CancelledAssetRequestException();
}

/// Manages local persistent disk caching and bounded HTTP downloads for
/// wallpapers, depth maps, parallax layers, and live MP4 videos hosted on
/// the repository's public GitHub raw CDN.
class RemoteAssetCache {
  RemoteAssetCache({
    this.baseUrl = defaultBaseUrl,
    MethodChannel? channel,
    Directory? cacheDirectory,
    Directory? localWorkspaceFallbackDir,
    this.allowBundledFallback = true,
    this.bundledManifestLoader,
    this.connectivityProbe,
    this.fetcher,
  }) : _channel = channel ?? _defaultChannel,
       _cacheDir = cacheDirectory,
       _localWorkspaceDir = localWorkspaceFallbackDir;

  static const String defaultBaseUrl =
      'https://raw.githubusercontent.com/ritikofficial787-cpu/Depth_Wallpaper/main/';
  static const int _maxConcurrentDownloads = 8;
  static const MethodChannel _defaultChannel = MethodChannel(
    'com.example.wallpaper2/wallpaper',
  );

  final String baseUrl;
  final MethodChannel _channel;
  Directory? _cacheDir;
  final Directory? _localWorkspaceDir;
  final bool allowBundledFallback;
  final Future<String?> Function()? bundledManifestLoader;
  final Future<bool> Function()? connectivityProbe;
  final Future<Uint8List> Function(Uri uri)? fetcher;

  final Map<String, Future<File?>> _inFlight = {};
  final Map<String, File> _memoryFileCache = {};
  final Map<String, DateTime> _negativeCacheUntil = {};
  final Queue<({Completer<void> completer, bool Function()? isStillNeeded})>
      _waitQueue =
      Queue<({Completer<void> completer, bool Function()? isStillNeeded})>();
  int _activeDownloads = 0;
  HttpClient? _httpClient;
  bool? _cachedOnlineStatus;
  DateTime? _cachedOnlineAt;

  Uri resolveUri(String relativeOrUrl) {
    final trimmed = relativeOrUrl.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return Uri.parse(trimmed);
    }
    final cleanBase = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    final cleanRel = trimmed.startsWith('/') ? trimmed.substring(1) : trimmed;
    final encodedPath = cleanRel
        .split('/')
        .where((s) => s.isNotEmpty)
        .map(Uri.encodeComponent)
        .join('/');
    return Uri.parse('$cleanBase$encodedPath');
  }

  Future<Directory?> getCacheDirectory() async {
    if (_cacheDir != null) {
      if (!await _cacheDir!.exists()) {
        await _cacheDir!.create(recursive: true);
      }
      return _cacheDir;
    }
    try {
      final path = await _channel.invokeMethod<String>('getAssetCacheDir');
      if (path != null && path.isNotEmpty) {
        final dir = Directory(path);
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        _cacheDir = dir;
        return dir;
      }
    } on MissingPluginException {
      // Fall back to system temp cache when running in host tests without Android.
      final tempDir = Directory('${Directory.systemTemp.path}/depth_assets_cache');
      if (!await tempDir.exists()) {
        await tempDir.create(recursive: true);
      }
      _cacheDir = tempDir;
      return tempDir;
    } catch (e) {
      debugPrint('DEPTH_PARALLAX Cache dir resolve error: $e');
    }
    return null;
  }

  Future<bool> hasInternetConnection() async {
    final probe = connectivityProbe;
    if (probe != null) {
      return probe();
    }
    final checkedAt = _cachedOnlineAt;
    if (_cachedOnlineStatus != null &&
        checkedAt != null &&
        DateTime.now().difference(checkedAt) < const Duration(seconds: 3)) {
      return _cachedOnlineStatus!;
    }
    var result = false;
    try {
      final connected = await _channel.invokeMethod<bool>('isNetworkConnected');
      if (connected != null) {
        _cachedOnlineStatus = connected;
        _cachedOnlineAt = DateTime.now();
        return connected;
      }
    } on MissingPluginException {
      return true;
    } catch (_) {
      // Fallback DNS lookup if platform channel check is unavailable.
    }
    try {
      final lookup = await InternetAddress.lookup('raw.githubusercontent.com')
          .timeout(const Duration(seconds: 4));
      result = lookup.isNotEmpty && lookup.first.rawAddress.isNotEmpty;
    } catch (_) {
      result = false;
    }
    _cachedOnlineStatus = result;
    _cachedOnlineAt = DateTime.now();
    return result;
  }

  /// Synchronously returns an already-known cached/workspace file for immediate
  /// first-frame rendering without loading spinner flicker.
  File? peekCachedFileSync(String relativePath) {
    final norm = _normalizeRel(relativePath);
    if (norm.isEmpty) return null;
    final mem = _memoryFileCache[norm];
    if (mem != null && mem.existsSync() && mem.lengthSync() > 0) {
      return mem;
    }
    if (_localWorkspaceDir != null) {
      final localFile = File('${_localWorkspaceDir.path}/$norm');
      if (localFile.existsSync() && localFile.lengthSync() > 0) {
        _memoryFileCache[norm] = localFile;
        return localFile;
      }
    }
    final cacheDir = _cacheDir;
    if (cacheDir != null) {
      final file = File('${cacheDir.path}/$norm');
      if (file.existsSync() && file.lengthSync() > 0) {
        _memoryFileCache[norm] = file;
        return file;
      }
    }
    return null;
  }

  /// Resolves an already-cached local file without triggering network access.
  Future<File?> findCachedFile(String relativePath) async {
    final norm = _normalizeRel(relativePath);
    if (norm.isEmpty) return null;

    final syncHit = peekCachedFileSync(norm);
    if (syncHit != null) return syncHit;

    final cacheDir = await getCacheDirectory();
    if (cacheDir == null) return null;
    final file = File('${cacheDir.path}/$norm');
    if (await file.exists() && await file.length() > 0) {
      _memoryFileCache[norm] = file;
      return file;
    }
    return null;
  }

  /// Returns a valid local file for [relativePath], fetching from remote CDN on demand.
  /// Throws [NetworkUnavailableException] if uncached and internet is unavailable.
  Future<File> ensureCachedFile(
    String relativePath, {
    bool forceRefresh = false,
    bool Function()? isStillNeeded,
  }) async {
    final norm = _normalizeRel(relativePath);
    if (norm.isEmpty) {
      throw ArgumentError.value(relativePath, 'relativePath', 'Empty asset path');
    }

    if (!forceRefresh) {
      final existing = await findCachedFile(norm);
      if (existing != null) return existing;
    }

    final bundled = await _materializeBundledAsset(norm);
    if (bundled != null) return bundled;

    if (isStillNeeded != null && !isStillNeeded()) {
      throw const _CancelledAssetRequestException();
    }

    final existingFuture = _inFlight[norm];
    if (existingFuture != null) {
      final res = await existingFuture;
      if (res != null) return res;
      throw const NetworkUnavailableException();
    }

    final future = _downloadAndCache(
      norm,
      forceRefresh: forceRefresh,
      isStillNeeded: isStillNeeded,
    );
    _inFlight[norm] = future;
    try {
      final file = await future;
      if (file == null) {
        throw const NetworkUnavailableException();
      }
      return file;
    } finally {
      _inFlight.remove(norm);
    }
  }

  /// Reads raw bytes for [relativePath], downloading if needed.
  Future<Uint8List> loadBytes(
    String relativePath, {
    bool forceRefresh = false,
  }) async {
    final file = await ensureCachedFile(
      relativePath,
      forceRefresh: forceRefresh,
    );
    return file.readAsBytes();
  }

  /// Reads UTF-8 text (used for remote manifest), syncing remote CDN updates when
  /// online while protecting against stale remote downgrades when newer unpushed
  /// assets are bundled locally.
  Future<({String content, bool fromCache, bool offlineRefreshFailed})>
      loadManifestString({bool forceRefresh = false}) async {
    const manifestRel = 'assets/manifest.json';
    final cached = await findCachedFile(manifestRel);
    final cachedStr = cached != null ? await cached.readAsString() : null;
    final bundledStr = await _tryLoadBundledString(manifestRel);

    final online = await hasInternetConnection();
    if (!online) {
      if (bundledStr != null && _isManifestNewer(bundledStr, cachedStr)) {
        await _writeStringToCache(manifestRel, bundledStr);
        return (
          content: bundledStr,
          fromCache: true,
          offlineRefreshFailed: true,
        );
      }
      if (cachedStr != null) {
        return (
          content: cachedStr,
          fromCache: true,
          offlineRefreshFailed: true,
        );
      }
      if (bundledStr != null) {
        await _writeStringToCache(manifestRel, bundledStr);
        return (
          content: bundledStr,
          fromCache: true,
          offlineRefreshFailed: true,
        );
      }
      throw const NetworkUnavailableException(
        'Internet connection required to load wallpapers.',
      );
    }

    try {
      final remoteFile = await _downloadAndCache(manifestRel, forceRefresh: true);
      if (remoteFile != null) {
        final remoteStr = await remoteFile.readAsString();
        if (bundledStr != null && _isManifestNewer(bundledStr, remoteStr)) {
          await _writeStringToCache(manifestRel, bundledStr);
          return (
            content: bundledStr,
            fromCache: false,
            offlineRefreshFailed: false,
          );
        }
        return (
          content: remoteStr,
          fromCache: false,
          offlineRefreshFailed: false,
        );
      }
    } catch (_) {
      // Fall back to newest locally available manifest (bundled or disk cache).
    }

    if (bundledStr != null &&
        (_isManifestNewer(bundledStr, cachedStr) ||
            (_manifestVersion(bundledStr) == _manifestVersion(cachedStr) &&
                _manifestCount(bundledStr) == _manifestCount(cachedStr)))) {
      await _writeStringToCache(manifestRel, bundledStr);
      return (
        content: bundledStr,
        fromCache: true,
        offlineRefreshFailed: true,
      );
    }
    if (cachedStr != null) {
      return (
        content: cachedStr,
        fromCache: true,
        offlineRefreshFailed: true,
      );
    }
    throw const NetworkUnavailableException(
      'Internet connection required to load wallpapers.',
    );
  }

  bool _isManifestNewer(String candidateStr, String? baselineStr) {
    if (baselineStr == null || baselineStr.isEmpty) return true;
    final candVer = _manifestVersion(candidateStr);
    final baseVer = _manifestVersion(baselineStr);
    if (candVer != baseVer) return candVer > baseVer;
    return _manifestCount(candidateStr) > _manifestCount(baselineStr);
  }

  int _manifestVersion(String? jsonStr) {
    if (jsonStr == null || jsonStr.isEmpty) return 0;
    try {
      final decoded = jsonDecode(jsonStr);
      if (decoded is Map<String, dynamic>) {
        return (decoded['version'] as num?)?.toInt() ?? 0;
      }
    } catch (_) {
      // Ignore malformed manifest
    }
    return 0;
  }

  Future<String?> _tryLoadBundledString(String norm) async {
    if (!allowBundledFallback) return null;
    if (norm == 'assets/manifest.json' && bundledManifestLoader != null) {
      return bundledManifestLoader!();
    }
    try {
      final s = await rootBundle.loadString(norm);
      return s.isNotEmpty ? s : null;
    } catch (_) {
      return null;
    }
  }

  int _manifestCount(String? jsonStr) {
    if (jsonStr == null || jsonStr.isEmpty) return -1;
    try {
      final decoded = jsonDecode(jsonStr);
      if (decoded is Map<String, dynamic>) {
        final list = decoded['wallpapers'];
        if (list is List) return list.length;
      }
    } catch (_) {
      // Ignore malformed manifest
    }
    return -1;
  }

  Future<File?> _materializeBundledAsset(String norm) async {
    if (!allowBundledFallback) return null;
    try {
      final data = await rootBundle.load(norm);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      if (bytes.isEmpty) return null;
      return _writeBytesToCache(norm, bytes);
    } catch (_) {
      return null;
    }
  }

  Future<File?> _writeStringToCache(String norm, String content) async {
    return _writeBytesToCache(norm, Uint8List.fromList(utf8.encode(content)));
  }

  Future<File?> _writeBytesToCache(String norm, Uint8List bytes) async {
    final cacheDir = await getCacheDirectory();
    if (cacheDir == null) return null;
    final target = File('${cacheDir.path}/$norm');
    if (!await target.parent.exists()) {
      await target.parent.create(recursive: true);
    }
    final tmp = File('${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    if (await target.exists()) {
      await target.delete();
    }
    await tmp.rename(target.path);
    _memoryFileCache[norm] = target;
    return target;
  }

  Future<File?> _downloadAndCache(
    String norm, {
    required bool forceRefresh,
    bool Function()? isStillNeeded,
  }) async {
    if (!forceRefresh) {
      final cached = await findCachedFile(norm);
      if (cached != null) return cached;
    }

    final uri = resolveUri(norm);
    final negUntil = _negativeCacheUntil[uri.toString()];
    if (!forceRefresh &&
        negUntil != null &&
        DateTime.now().isBefore(negUntil)) {
      throw HttpException('Cached HTTP 404 for $norm', uri: uri);
    }

    final connected = await hasInternetConnection();
    if (!connected) {
      throw const NetworkUnavailableException(
        'Internet connection required to load wallpapers.',
      );
    }

    if (await getCacheDirectory() == null) {
      throw StateError('Cache directory unavailable on this platform');
    }

    if (isStillNeeded != null && !isStillNeeded()) {
      throw const _CancelledAssetRequestException();
    }

    await _acquireSlot(isStillNeeded);
    try {
      if (isStillNeeded != null && !isStillNeeded()) {
        throw const _CancelledAssetRequestException();
      }
      final bytes = await _fetchBytesWithRetry(uri);
      if (bytes.isEmpty) {
        throw HttpException('Empty response for $norm', uri: uri);
      }
      _negativeCacheUntil.remove(uri.toString());
      return _writeBytesToCache(norm, bytes);
    } on SocketException {
      throw const NetworkUnavailableException(
        'Internet connection required to load wallpapers.',
      );
    } on TimeoutException {
      throw const NetworkUnavailableException(
        'Connection timed out. Check your internet and retry.',
      );
    } finally {
      _releaseSlot();
    }
  }

  Future<Uint8List> _fetchBytesWithRetry(Uri uri) async {
    final custom = fetcher;
    if (custom != null) {
      return custom(uri);
    }
    _httpClient ??= HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..idleTimeout = const Duration(seconds: 20)
      ..maxConnectionsPerHost = 8;

    Object? lastErr;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final req = await _httpClient!
            .getUrl(uri)
            .timeout(const Duration(seconds: 8));
        req.headers.set(HttpHeaders.userAgentHeader, 'DEPTH-Wallpaper-App/1.0');
        final resp = await req.close().timeout(const Duration(seconds: 18));
        if (resp.statusCode != HttpStatus.ok) {
          await resp.drain<void>();
          if (resp.statusCode == HttpStatus.notFound ||
              resp.statusCode == HttpStatus.gone) {
            _negativeCacheUntil[uri.toString()] = DateTime.now().add(
              const Duration(seconds: 45),
            );
            throw HttpException(
              'HTTP ${resp.statusCode} loading ${uri.path}',
              uri: uri,
            );
          }
          throw HttpException(
            'HTTP ${resp.statusCode} loading ${uri.path}',
            uri: uri,
          );
        }
        final builder = BytesBuilder(copy: false);
        await for (final chunk in resp.timeout(const Duration(seconds: 18))) {
          builder.add(chunk);
        }
        return builder.takeBytes();
      } on HttpException catch (e) {
        lastErr = e;
        if (e.message.startsWith('HTTP 404') ||
            e.message.startsWith('HTTP 410')) {
          rethrow;
        }
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      } catch (e) {
        lastErr = e;
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
      }
    }
    throw lastErr ?? const NetworkUnavailableException();
  }

  Future<void> _acquireSlot(bool Function()? isStillNeeded) async {
    if (_activeDownloads < _maxConcurrentDownloads) {
      _activeDownloads++;
      return;
    }
    final completer = Completer<void>();
    _waitQueue.addLast((completer: completer, isStillNeeded: isStillNeeded));
    await completer.future;
    _activeDownloads++;
  }

  void _releaseSlot() {
    if (_activeDownloads > 0) _activeDownloads--;
    // Prioritize most recently mounted viewport items (LIFO) and drop off-screen items immediately.
    while (_waitQueue.isNotEmpty) {
      final entry = _waitQueue.removeLast();
      if (entry.completer.isCompleted) continue;
      if (entry.isStillNeeded != null && !entry.isStillNeeded!()) {
        entry.completer.completeError(const _CancelledAssetRequestException());
        continue;
      }
      entry.completer.complete();
      return;
    }
  }

  String _normalizeRel(String path) {
    var s = path.replaceAll('\\', '/').trim();
    while (s.startsWith('/')) {
      s = s.substring(1);
    }
    return s;
  }

  void dispose() {
    _httpClient?.close(force: true);
    _httpClient = null;
  }
}
