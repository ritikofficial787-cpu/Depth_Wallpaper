import 'dart:async';

import 'package:flutter/material.dart';

import '../models/wallpaper_model.dart';
import '../services/daily_wallpaper_selector.dart';
import '../services/depth_service.dart';
import '../services/sensor_service.dart';
import '../services/wallpaper_repository.dart';
import '../services/wallpaper_service.dart';
import '../widgets/parallax_view.dart';
import '../widgets/wallpaper_card.dart';
import 'settings_screen.dart';
import 'wallpaper_preview_screen.dart';

/// Main gallery screen for DEPTH — 3D Parallax Wallpapers.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.repository,
    required this.depthService,
    required this.sensorService,
    required this.wallpaperService,
  });

  final WallpaperRepository repository;
  final DepthService depthService;
  final SensorService sensorService;
  final WallpaperService wallpaperService;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  WallpaperManifestSummary? _manifest;
  AppParallaxSettings _settings = const AppParallaxSettings();
  final DailyWallpaperSelector _dailySelector = const DailyWallpaperSelector();
  WallpaperItem? _dailyWallpaper;
  Timer? _dailyRefreshTimer;
  bool _isLiveActive = false;
  String _selectedCategory = 'All';
  bool _loading = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _dailyRefreshTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _refreshDailyWallpaperIfNeeded(),
    );
    _initialize();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshLiveStatus();
      _refreshDailyWallpaperIfNeeded();
    }
  }

  Future<void> _initialize() async {
    try {
      final results = await Future.wait([
        widget.repository.loadManifest(),
        widget.repository.loadSettings(),
        widget.wallpaperService.isLiveWallpaperActive(),
      ]);
      if (!mounted) return;
      final manifest = results[0] as WallpaperManifestSummary;
      final settings = results[1] as AppParallaxSettings;
      final liveActive = results[2] as bool;
      final dailySettings = _settingsForToday(
        manifest.wallpapers,
        settings,
        DateTime.now(),
      );
      if (dailySettings != settings) {
        await widget.repository.saveSettings(dailySettings);
      }
      if (!mounted) return;

      widget.sensorService.sensitivity = dailySettings.defaultSensitivity;
      widget.sensorService.enableIdleMotion = dailySettings.enableIdleMotion;

      setState(() {
        _manifest = manifest;
        _settings = dailySettings;
        _dailyWallpaper = _wallpaperById(
          manifest.wallpapers,
          dailySettings.dailyWallpaperId,
        );
        _isLiveActive = liveActive;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = e.toString();
      });
    }
  }

  Future<void> _refreshLiveStatus() async {
    final active = await widget.wallpaperService.isLiveWallpaperActive();
    final settings = await widget.repository.loadSettings();
    if (!mounted) return;
    setState(() {
      _isLiveActive = active;
      _settings = settings;
    });
  }

  AppParallaxSettings _settingsForToday(
    List<WallpaperItem> wallpapers,
    AppParallaxSettings settings,
    DateTime now,
  ) {
    final dateKey = _dailySelector.dateKey(now);
    final wallpaperId = _dailySelector.selectWallpaperId(
      wallpapers: wallpapers,
      date: now,
      recentWallpaperIds: settings.recentDailyWallpaperIds,
      savedWallpaperId: settings.dailyWallpaperId,
      savedDateKey: settings.dailySelectionDate,
    );
    if (wallpaperId == null ||
        (settings.dailySelectionDate == dateKey &&
            settings.dailyWallpaperId == wallpaperId)) {
      return settings;
    }

    final history = [
      ...settings.recentDailyWallpaperIds.where((id) => id != wallpaperId),
      wallpaperId,
    ];
    return settings.copyWith(
      dailyWallpaperId: wallpaperId,
      dailySelectionDate: dateKey,
      recentDailyWallpaperIds: history.length > 14
          ? history.sublist(history.length - 14)
          : history,
    );
  }

  WallpaperItem? _wallpaperById(List<WallpaperItem> wallpapers, String? id) {
    if (id == null) return null;
    for (final wallpaper in wallpapers) {
      if (wallpaper.id == id) return wallpaper;
    }
    return null;
  }

  Future<void> _refreshDailyWallpaperIfNeeded() async {
    final manifest = _manifest;
    if (!mounted || manifest == null) return;
    final nextSettings = _settingsForToday(
      manifest.wallpapers,
      _settings,
      DateTime.now(),
    );
    if (nextSettings == _settings) return;

    await widget.repository.saveSettings(nextSettings);
    if (!mounted) return;
    setState(() {
      _settings = nextSettings;
      _dailyWallpaper = _wallpaperById(
        manifest.wallpapers,
        nextSettings.dailyWallpaperId,
      );
    });
  }

  List<String> _buildCategories(List<WallpaperItem> wallpapers) {
    final counts = <String, int>{};
    for (final w in wallpapers) {
      counts[w.category] = (counts[w.category] ?? 0) + 1;
    }
    final cats = counts.keys.toList()..sort();
    return ['All', ...cats];
  }

  Future<void> _openPreview(WallpaperItem item) async {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 340),
        reverseTransitionDuration: const Duration(milliseconds: 280),
        pageBuilder: (_, animation, _) => FadeTransition(
          opacity: animation,
          child: WallpaperPreviewScreen(
            wallpaper: item,
            repository: widget.repository,
            depthService: widget.depthService,
            sensorService: widget.sensorService,
            wallpaperService: widget.wallpaperService,
            initialSettings: _settings,
          ),
        ),
      ),
    );
    await _refreshLiveStatus();
  }

  Future<void> _openSettings() async {
    final manifest = _manifest;
    if (manifest == null) return;
    final updated = await Navigator.of(context).push<AppParallaxSettings>(
      MaterialPageRoute(
        builder: (_) => SettingsScreen(
          manifest: manifest,
          settings: _settings,
          isLiveWallpaperActive: _isLiveActive,
          repository: widget.repository,
          wallpaperService: widget.wallpaperService,
          sensorService: widget.sensorService,
        ),
      ),
    );
    if (!mounted) return;
    if (updated != null) {
      setState(() => _settings = updated);
    }
    await _refreshLiveStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dailyRefreshTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Colors.white70,
          ),
        ),
      );
    }

    if (_loadError != null ||
        _manifest == null ||
        _manifest!.wallpapers.isEmpty) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.layers_clear_outlined,
                  size: 40,
                  color: Colors.white54,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Unable to load wallpaper manifest',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Text(
                  _loadError ?? 'No processed wallpapers found.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final manifest = _manifest!;
    final allWallpapers = manifest.wallpapers;
    final featured =
        _dailyWallpaper ??
        widget.repository.selectFeaturedWallpaper(allWallpapers);
    final categories = _buildCategories(allWallpapers);
    final filtered = _selectedCategory == 'All'
        ? allWallpapers
        : allWallpapers
              .where((w) => w.category == _selectedCategory)
              .toList(growable: false);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
          physics: const BouncingScrollPhysics(),
          slivers: [
            // Header
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Text(
                                'DEPTH',
                                style: TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 5.0,
                                  color: Colors.white,
                                ),
                              ),
                              if (_isLiveActive) ...[
                                const SizedBox(width: 10),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(
                                      0xFF7CE7FF,
                                    ).withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: const Color(
                                        0xFF7CE7FF,
                                      ).withValues(alpha: 0.45),
                                    ),
                                  ),
                                  child: const Text(
                                    'LIVE ACTIVE',
                                    style: TextStyle(
                                      color: Color(0xFF7CE7FF),
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0.9,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Experience Wallpapers in 3D',
                            style: TextStyle(
                              fontSize: 13.5,
                              letterSpacing: 0.2,
                              color: Colors.white.withValues(alpha: 0.56),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: _openSettings,
                      tooltip: 'Settings',
                      style: IconButton.styleFrom(
                        backgroundColor: const Color(0xFF13161E),
                        side: BorderSide(
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                      ),
                      icon: const Icon(
                        Icons.tune_rounded,
                        size: 20,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Featured live 3D hero card
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: _FeaturedHeroCard(
                  wallpaper: featured,
                  depthService: widget.depthService,
                  sensorService: widget.sensorService,
                  settings: _settings,
                  onTap: () => _openPreview(featured),
                ),
              ),
            ),

            // Category filter strip
            SliverToBoxAdapter(
              child: SizedBox(
                height: 38,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  scrollDirection: Axis.horizontal,
                  itemCount: categories.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final cat = categories[index];
                    final selected = cat == _selectedCategory;
                    return GestureDetector(
                      onTap: () => setState(() => _selectedCategory = cat),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: selected
                              ? Colors.white
                              : const Color(0xFF12151C),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: selected
                                ? Colors.white
                                : Colors.white.withValues(alpha: 0.08),
                          ),
                        ),
                        child: Text(
                          cat,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: selected
                                ? const Color(0xFF07080B)
                                : Colors.white.withValues(alpha: 0.78),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),

            // Section header with exact wallpaper count
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _selectedCategory == 'All'
                          ? 'All Wallpapers'
                          : _selectedCategory,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                        color: Colors.white,
                      ),
                    ),
                    Text(
                      '${filtered.length} ${filtered.length == 1 ? 'wallpaper' : 'wallpapers'}',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.white.withValues(alpha: 0.48),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // All wallpapers 2-column grid
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                20,
                0,
                20,
                28 + MediaQuery.paddingOf(context).bottom,
              ),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 14,
                  childAspectRatio: 0.58,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final item = filtered[index];
                  return WallpaperCard(
                    wallpaper: item,
                    isActiveLive:
                        _isLiveActive && _settings.activeWallpaperId == item.id,
                    onTap: () => _openPreview(item),
                  );
                }, childCount: filtered.length),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FeaturedHeroCard extends StatelessWidget {
  const _FeaturedHeroCard({
    required this.wallpaper,
    required this.depthService,
    required this.sensorService,
    required this.settings,
    required this.onTap,
  });

  final WallpaperItem wallpaper;
  final DepthService depthService;
  final SensorService sensorService;
  final AppParallaxSettings settings;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 280,
        decoration: BoxDecoration(
          color: const Color(0xFF101218),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ParallaxView(
              wallpaper: wallpaper,
              depthService: depthService,
              sensorService: sensorService,
              depthScale: settings.defaultDepthScale,
              sensitivity: settings.defaultSensitivity,
              enableContinuousWarp: settings.enableContinuousWarp,
              enableTouchDrag: false,
            ),
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.32, 1.0],
                    colors: [
                      Colors.black.withValues(alpha: 0.08),
                      Colors.black.withValues(alpha: 0.86),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 14,
              left: 14,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.view_in_ar_rounded,
                      size: 13,
                      color: Color(0xFF7CE7FF),
                    ),
                    SizedBox(width: 5),
                    Text(
                      'DAILY 3D WALLPAPER',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 18,
              right: 18,
              bottom: 18,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          wallpaper.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.4,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${wallpaper.category} • ${wallpaper.resolutionLabel}',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.white.withValues(alpha: 0.68),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Preview',
                          style: TextStyle(
                            color: Color(0xFF07080B),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        SizedBox(width: 4),
                        Icon(
                          Icons.arrow_forward_rounded,
                          size: 14,
                          color: Color(0xFF07080B),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
