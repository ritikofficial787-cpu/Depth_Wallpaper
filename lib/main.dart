import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'screens/home_screen.dart';
import 'services/depth_service.dart';
import 'services/remote_asset_cache.dart';
import 'services/sensor_service.dart';
import 'services/wallpaper_repository.dart';
import 'services/wallpaper_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  runApp(const DepthWallpaperApp());
}

class DepthWallpaperApp extends StatefulWidget {
  const DepthWallpaperApp({
    super.key,
    this.assetCache,
    this.repository,
    this.depthService,
    this.sensorService,
    this.wallpaperService,
  });

  final RemoteAssetCache? assetCache;
  final WallpaperRepository? repository;
  final DepthService? depthService;
  final SensorService? sensorService;
  final WallpaperService? wallpaperService;

  @override
  State<DepthWallpaperApp> createState() => _DepthWallpaperAppState();
}

class _DepthWallpaperAppState extends State<DepthWallpaperApp>
    with WidgetsBindingObserver {
  late final RemoteAssetCache _assetCache;
  late final WallpaperRepository _repository;
  late final DepthService _depthService;
  late final SensorService _sensorService;
  late final WallpaperService _wallpaperService;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _assetCache =
        widget.assetCache ??
        widget.repository?.assetCache ??
        widget.depthService?.assetCache ??
        RemoteAssetCache();
    _repository = widget.repository ?? WallpaperRepository(assetCache: _assetCache);
    _depthService = widget.depthService ?? DepthService(assetCache: _assetCache);
    _sensorService = widget.sensorService ?? SensorService();
    _wallpaperService =
        widget.wallpaperService ?? WallpaperService(assetCache: _assetCache);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _sensorService.onAppPaused();
    } else if (state == AppLifecycleState.resumed) {
      _sensorService.onAppResumed();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (widget.sensorService == null) {
      _sensorService.dispose();
    }
    if (widget.depthService == null) {
      _depthService.clearCache();
    }
    if (widget.assetCache == null) {
      _assetCache.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'DEPTH',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF07080B),
        colorScheme: const ColorScheme.dark(
          surface: Color(0xFF101218),
          primary: Color(0xFF7CE7FF),
          onPrimary: Color(0xFF07080B),
          onSurface: Colors.white,
        ),
        snackBarTheme: const SnackBarThemeData(
          backgroundColor: Color(0xFF1A1E27),
          contentTextStyle: TextStyle(color: Colors.white, fontSize: 13),
        ),
        useMaterial3: true,
      ),
      home: HomeScreen(
        repository: _repository,
        depthService: _depthService,
        sensorService: _sensorService,
        wallpaperService: _wallpaperService,
      ),
    );
  }
}
