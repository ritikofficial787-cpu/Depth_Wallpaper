<div align="center">
  <img src="docs/media/hero_banner.svg" alt="DEPTH - 3D Gyroscope Parallax Wallpapers" width="100%"/>
</div>

<p align="center">
  <img src="https://img.shields.io/badge/Android-Download%20APK%20v1.1.0-475569?style=for-the-badge&logo=android&logoColor=white" alt="Android APK"/>
  <img src="https://img.shields.io/badge/Catalog-406%20Wallpapers-64748B?style=for-the-badge" alt="406 Wallpapers"/>
  <img src="https://img.shields.io/badge/Live%20Video-88%20Looping%20MP4-334155?style=for-the-badge" alt="88 Live MP4 Wallpapers"/>
  <img src="https://img.shields.io/badge/Engine-Flutter%20GLSL%20%2B%20Kotlin%20GLES-1E293B?style=for-the-badge" alt="Engine"/>
  <img src="https://img.shields.io/badge/APK%20Size-48.4%20MB%20Slim-0F172A?style=for-the-badge" alt="48.4 MB Slim APK"/>
</p>

<div align="center">
  <a href="https://github.com/ritikofficial787-cpu/Depth_Wallpaper/releases/download/v1.1.0/app-release.apk">
    <img src="docs/media/download_android.svg" alt="Download DEPTH v1.1.0 APK for Android (406 3D & Live Wallpapers)"/>
  </a>
  <br/>
  <sub>Direct Android APK Download (<a href="https://github.com/ritikofficial787-cpu/Depth_Wallpaper/releases/download/v1.1.0/app-release.apk">app-release.apk</a>, 48.4 MB)  |  318 Full HD+ 3D Parallax + 88 Looping Live MP4s  |  Online CDN with Persistent Disk Cache</sub>
</div>

<br/>

**DEPTH** is an Android Flutter 3D parallax and live wallpaper application featuring **406 curated unique wallpapers** (**318 Full HD+ 3D depth parallax scenes** and **88 looping live MP4 wallpapers**) streamed on demand over GitHub Raw CDN with LIFO viewport-priority queueing and persistent on-device disk caching, keeping the installable APK at **48.4 MB** (`50,704,103` bytes). Powered by local AI depth estimation, 7-level pull-push harmonic texture synthesis, custom GLSL depth warping, and a native Kotlin OpenGL ES 2.0 + hardware `MediaPlayer` `WallpaperService`, both 3D parallax and looping live video wallpapers continue running on your Android Home Screen even when the app is closed.

<div align="center">
  <img src="docs/media/depth_divider.svg" alt="" width="100%"/>
</div>

## Live 3D Parallax Demo

Tilting the device drives smooth spring-damped gyroscope and accelerometer physics across independent `Background`, `Midground`, and `Foreground` planes combined with per-pixel shader depth displacement.

<div align="center">
  <img src="docs/media/parallax_showcase.gif" alt="DEPTH 3D Parallax Showcase Demo" width="100%"/>
  <br/>
  <sub>Full-resolution 60fps MP4 demo: <a href="docs/media/parallax_showcase.mp4">Download or Watch parallax_showcase.mp4</a></sub>
</div>

### Native Live Video Wallpapers Demo

Dedicated `Live` category featuring **88 looping H.264 MP4 wallpapers** extracted cleanly with preserved frame rates and aspect ratios, played through Flutter `TextureRegistry` in-app and native Android `WallpaperService` + hardware `MediaPlayer` on the Home Screen.

<div align="center">
  <img src="docs/media/live_wallpaper_demo.gif" alt="DEPTH 88 Native Live MP4 Wallpapers Demo" width="100%"/>
  <br/>
  <sub>Full-resolution MP4 demo: <a href="docs/media/live_wallpaper_demo.mp4">Download or Watch live_wallpaper_demo.mp4</a></sub>
</div>

### Multi-Category Gallery Motion

<div align="center">
  <img src="docs/media/gallery_motion.gif" alt="DEPTH 406 Wallpaper Gallery Motion Mosaic" width="100%"/>
  <br/>
  <sub>Full-resolution 60fps MP4 demo: <a href="docs/media/gallery_motion.mp4">Download or Watch gallery_motion.mp4</a></sub>
</div>

<div align="center">
  <img src="docs/media/depth_divider.svg" alt="" width="100%"/>
</div>

## Layer Separation & Zero-Clone Pipeline

<div align="center">
  <img src="docs/media/pipeline_flow.svg" alt="Offline Depth & Layer Pipeline" width="100%"/>
</div>

<br/>

<div align="center">
  <img src="docs/media/depth_anatomy_demo.gif" alt="Layer Separation & Inpainted Background Reconstruction Demo" width="100%"/>
  <br/>
  <sub>Full-resolution 60fps MP4 demo: <a href="docs/media/depth_anatomy_demo.mp4">Download or Watch depth_anatomy_demo.mp4</a></sub>
</div>

### Key Engineering Details

- **Coherent Multi-Mode Segmentation**: Classifies scenes into `isolated_hero`, `continuous`, and `multi_plane` compositions (`107` / `153` / `58`), using Depth-Seeded GrabCut silhouette completion and wide feathered portrait relief so dark portraits, close-ups, and standing heroes never shear across facial features.
- **Harmonic Pull-Push Background Reconstruction**: Replaces Voronoi triangle / streak artifacts with a 7-level pull-push Gaussian pyramid harmonic fill and gradient-bounded dilation (`2px` mid-plane fringe, `5px` background rim), keeping adjacent faces, windows, and vehicles crisp during parallax shift.
- **Vignette & OLED Repair**: Corrects dark-halo perimeter depth inversions and preserves pitch-black OLED voids cleanly without horizontal rectangle artifacts (`Depth-Anything-V2-Base` + RGB-guided edge snapping).
- **Local AI Super-Resolution & Cleanup**: Enhances low-res and noisy inputs locally into `assets/enhanced/` (`104` total: `87` via `RealESRGAN-General-x4v3` 4x ONNX, `11` UI/repost chrome cleanup, `6` clarity enhancement), delivering `>= 1080x1920` (portrait) / `>= 1920x1080` (landscape) across all `318` static wallpapers (`213` up to QHD+ `1560x3200`) with original source files preserved intact.
- **Anti-Overcrop & Live Video Pipeline**: Calibrates `depth_intensity` (`0.28..0.62`) and relative layer multipliers (`fg >= 3.25x`, `mid >= 2.02x`, `bg >= 0.72x`) individually per composition, while extracting and preserving `88` native H.264 `.mp4` live wallpaper loops (`75` `PREMIUM HD + LIVE READY`, `13` flagged `NEEDS BETTER SOURCE`) for Android `WallpaperService`.

<div align="center">
  <img src="docs/media/depth_divider.svg" alt="" width="100%"/>
</div>

## Download & Installation

### Option 1: Direct Android APK Download (Slim 48.4 MB Online Build)

The **48.4 MB** APK (`50,704,103` bytes) streams wallpapers, depth maps, parallax layers, and live MP4 assets on demand from GitHub Raw CDN with LIFO viewport-priority loading and persistent disk cache (`filesDir/depth_assets_cache`) so viewed wallpapers also work offline:

<p>
  <a href="https://github.com/ritikofficial787-cpu/Depth_Wallpaper/releases/download/v1.1.0/app-release.apk">
    <img src="https://img.shields.io/badge/Download%20APK-Android%20v1.1.0%20(48.4%20MB)-475569?style=for-the-badge&logo=android&logoColor=white" alt="Download DEPTH Android APK"/>
  </a>
</p>

- **Direct APK Link**: [`https://github.com/ritikofficial787-cpu/Depth_Wallpaper/releases/download/v1.1.0/app-release.apk`](https://github.com/ritikofficial787-cpu/Depth_Wallpaper/releases/download/v1.1.0/app-release.apk)
- Tap the Android download button above on your phone to download `app-release.apk`, open it, and confirm installation. When offline without cached assets, DEPTH displays a clean retry prompt (`"Internet connection required to load wallpapers."`).

### Option 2: Clone Full Source & Build

Standard Git is used without Git LFS quotas, so anyone can clone the complete repository cleanly:

```bash
git clone https://github.com/ritikofficial787-cpu/Depth_Wallpaper.git
cd Depth_Wallpaper
flutter pub get
flutter build apk --release
```

### Regenerate Depth Assets Locally (Optional)

Original wallpapers in `assets/images/`, `assets/more_images/`, `assets/extra_images/`, and `assets/other_images/` are preserved unmodified. Setup instructions for offline ONNX models are documented in [`tools/README.md`](tools/README.md):

```powershell
python tools/process_wallpapers.py --force
```

<div align="center">
  <img src="docs/media/depth_divider.svg" alt="" width="100%"/>
</div>

## Catalog & Validation Metrics

| Metric | Value | Notes |
| --- | --- | --- |
| Source Files Accounted | 456 | `454` audited media (`images/`, `more_images/`, `extra_images/`, `other_images/`, `live_wall/`, `live/`) + `2` unsupported `wallcentral://` `.htm` links |
| Unique Gallery Entries | 406 | `318` 3D Parallax + `88` Live Looping MP4 (`48` exact/perceptual/HTML duplicates skipped) |
| Full HD+ Parallax Outputs | 318 / 318 | Minimum `1080x1920` portrait / `1920x1080` landscape (`213` at QHD+ up to `1560x3200`) |
| Local AI Depth Maps | 318 / 318 | `Depth-Anything-V2-Base` ONNX + RGB-guided refinement |
| Enhanced Masters (`assets/enhanced/`) | 104 | `87` Real-ESRGAN `x4v3` 4x SR, `11` UI/repost chrome cleanup, `6` clarity enhancement (`214` native HD+ preserved) |
| Quality Tier Breakdown | 312 Premium | `237` `PREMIUM HD + PARALLAX READY`, `75` `PREMIUM HD + LIVE READY`, `93` `NEEDS BETTER SOURCE`, `1` `NEEDS MANUAL REVIEW` |
| Watermark & UI Attribution Cases | 19 | `9` repost/chrome overlays cleaned, `1` centerpiece lockscreen clock retained for manual review, `9` creator/site attributions retained |
| Asset Integrity Pass | 406 / 406 | Zero missing/broken outputs; `318/318` static + `75/88` HD live pass full validation (`93` flagged `NEEDS BETTER SOURCE`) |
| Optimized Release APK Size | 48.4 MB | Slim online-only release build (`50,704,103` bytes, `--mode online`) |

<div align="center">
  <img src="docs/media/depth_divider.svg" alt="" width="100%"/>
</div>

## Architecture Overview

```text
lib/
  main.dart                         # App entry & dark theme configuration
  models/wallpaper_model.dart       # Manifest data models & depth profile configuration
  screens/
    home_screen.dart                # Searchable gallery grid, category counts, Live tab & daily refresh
    wallpaper_preview_screen.dart   # Full-screen 3D tilt preview, depth/sensitivity tuning
  widgets/
    cached_asset_image.dart         # Persistent disk-cached image widget with loading/error states
    live_video_view.dart            # Hardware SurfaceTexture/MediaPlayer looping MP4 preview
    parallax_view.dart              # Lifecycle-managed gyroscope preview widget
    depth_layer_renderer.dart       # Multi-layer + GLSL fragment warp composer
  services/
    remote_asset_cache.dart         # GitHub Raw CDN downloader & atomic disk cache manager
    wallpaper_repository.dart       # Online manifest & persistent preferences loader
    sensor_service.dart             # Spring-damped gyroscope/accelerometer lease controller
    depth_service.dart              # Fragment shader loader & layer image cache
    wallpaper_service.dart          # Platform channel bridge for static, parallax & video wallpaper flow

shaders/
  depth_warp.frag                   # Per-pixel depth displacement fragment shader

android/app/src/main/kotlin/com/example/wallpaper2/
  MainActivity.kt                   # Native MethodChannel, MediaPlayer surface & live wallpaper picker
  DepthLiveWallpaperService.kt      # Independent Android WallpaperService (GLES 2.0 + MP4 MediaPlayer)
  ParallaxGlRenderer.kt             # Native OpenGL ES 2.0 multi-layer + depth warp renderer
  SensorTiltController.kt           # Native rotation-vector / gravity sensor fusion
  DepthWallpaperConfig.kt           # Persistent config & cached bitmap/video storage for Home Screen

tools/
  process_wallpapers.py             # Offline Real-ESRGAN SR, Depth Anything V2, GrabCut & harmonic layers
  audit_wallpaper_quality.py        # Static + live video quality report & tier verification
  sync_pubspec_assets.py            # Toggle pubspec between slim online-only and unpushed local testing
  profiles.py                       # Curated composition & depth calibration profiles
  other_profiles.py                 # Profiles for extended images & live video wallpapers
```

## Verification Commands

```powershell
flutter analyze lib test
flutter test test/widget_test.dart
flutter test test/real_wallpaper_render_test.dart
```

No backend, database, login, analytics SDK, or cloud inference API is used anywhere in the application.
