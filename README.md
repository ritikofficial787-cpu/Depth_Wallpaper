<div align="center">
  <img src="docs/media/hero_banner.svg" alt="DEPTH - 3D Gyroscope Parallax Wallpapers" width="100%"/>
</div>

<p align="center">
  <img src="https://img.shields.io/badge/Android-Download%20APK%20v1.1.0-475569?style=for-the-badge&logo=android&logoColor=white" alt="Android APK"/>
  <img src="https://img.shields.io/badge/Catalog-346%20Wallpapers-64748B?style=for-the-badge" alt="346 Wallpapers"/>
  <img src="https://img.shields.io/badge/Live%20Video-7%20Looping%20MP4-334155?style=for-the-badge" alt="7 Live MP4 Wallpapers"/>
  <img src="https://img.shields.io/badge/Engine-Flutter%20GLSL%20%2B%20Kotlin%20GLES-1E293B?style=for-the-badge" alt="Engine"/>
  <img src="https://img.shields.io/badge/APK%20Size-45.8%20MB%20Slim-0F172A?style=for-the-badge" alt="45.8 MB Slim APK"/>
</p>

<div align="center">
  <a href="https://github.com/ritikofficial787-cpu/Depth_Wallpaper/releases/download/v1.1.0/app-release.apk">
    <img src="docs/media/download_android.svg" alt="Download DEPTH v1.1.0 APK for Android (346 3D & Live Wallpapers)"/>
  </a>
  <br/>
  <sub>Direct Android APK Download (<a href="https://github.com/ritikofficial787-cpu/Depth_Wallpaper/releases/download/v1.1.0/app-release.apk">app-release.apk</a>, 45.8 MB)  |  339 Full HD+ 3D Parallax + 7 Looping Live MP4s  |  Online CDN with Persistent Disk Cache</sub>
</div>

<br/>

**DEPTH** is an Android Flutter 3D parallax and live wallpaper application featuring **346 curated wallpapers** (**339 Full HD+ 3D depth parallax scenes** and **7 looping live MP4 wallpapers**) streamed on demand over GitHub Raw CDN with persistent on-device disk caching, keeping the installable APK at **45.8 MB** (down from 371.9 MB). Powered by local AI depth estimation, multi-layer texture synthesis, custom GLSL depth warping, and a native Kotlin OpenGL ES 2.0 + MediaPlayer `WallpaperService`, both 3D parallax and live video wallpapers continue running on your Android Home Screen even when the app is closed.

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

### Multi-Category Gallery Motion

<div align="center">
  <img src="docs/media/gallery_motion.gif" alt="DEPTH 346 Wallpaper Gallery Motion Mosaic" width="100%"/>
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

- **Coherent Multi-Mode Segmentation**: Classifies scenes into `isolated_hero`, `continuous`, and `multi_plane` compositions so portraits, glowing silhouettes, split-panel anime posters, and continuous landscapes never slice faces or distort panel borders during motion.
- **Guard-Eroded Texture Reconstruction**: Dilates a safety guard outside separated foreground subjects before running harmonic Navier-Stokes / Telea fill paired with clamped micro-grain texture transfer, eliminating double outlines and halo clones behind moving subjects.
- **Vignette & OLED Repair**: Automatically corrects dark-halo perimeter depth inversions on high-contrast cosmic and mythology portraits (`Depth-Anything-V2-Base` + guided RGB edge snapping).
- **Local AI Super-Resolution & Cleanup**: Upscales sub-Full-HD inputs locally via `RealESRGAN-General-x4v3` ONNX to `>= 1080x1920` (portrait) / `>= 1920x1080` (landscape) and cleans accidental side borders and repost watermarks into `assets/enhanced/` while leaving all original files untouched.
- **Anti-Overcrop Calibration**: Individually tuned profiles across all `339` static 3D wallpapers and `7` live MP4 wallpapers (`tools/profiles.py`, `tools/other_profiles.py`) calibrate `depth_intensity` (`0.28..0.62`) while preserving relative layer multipliers (`fg >= 3.25x`, `mid >= 2.02x`, `bg >= 0.72x`), keeping overscan zoom cleanly inside `1.11x..1.20x`.

<div align="center">
  <img src="docs/media/depth_divider.svg" alt="" width="100%"/>
</div>

## Download & Installation

### Option 1: Direct Android APK Download (Slim 45.8 MB Online Build)

The **45.8 MB** APK fetches wallpapers, depth maps, layers, and live MP4 assets on demand from GitHub Raw CDN and persists them into app-private disk cache (`filesDir/depth_assets_cache`) so already-viewed wallpapers also stay available offline:

<p>
  <a href="https://github.com/ritikofficial787-cpu/Depth_Wallpaper/releases/download/v1.1.0/app-release.apk">
    <img src="https://img.shields.io/badge/Download%20APK-Android%20v1.1.0%20(45.8%20MB)-475569?style=for-the-badge&logo=android&logoColor=white" alt="Download DEPTH Android APK"/>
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
| Supported Input Files | 370 | `363` raster images (`images/`, `more_images/`, `extra_images/`, `other_images/`) + `7` looping live MP4s (`live/`) (`2` unsupported `wallcentral://` `.htm` links reported) |
| Unique Gallery Entries | 346 | `339` 3D Parallax + `7` Live Looping MP4 (`24` exact/perceptual duplicates skipped) |
| Full HD+ Parallax Outputs | 339 / 339 | Minimum `1080x1920` portrait / `1920x1080` landscape |
| Local AI Depth Maps | 339 / 339 | `Depth-Anything-V2-Base` ONNX |
| AI Super-Res Enhanced | 105 | Local `RealESRGAN-General-x4v3` 4x upscaling on low-res originals |
| Automated Validation Pass | 339 / 339 | Verified across resolution, depth variance, and 5-angle tilt bounds (+ `7` live MP4s validated) |
| Optimized Release APK Size | 45.8 MB | Reduced 87.7% from 371.9 MB bundled baseline (`48,066,007` bytes vs `389,955,702` bytes) |

<div align="center">
  <img src="docs/media/depth_divider.svg" alt="" width="100%"/>
</div>

## Architecture Overview

```text
lib/
  main.dart                         # App entry & dark theme configuration
  models/wallpaper_model.dart       # Manifest data models & depth profile configuration
  screens/
    home_screen.dart                # Gallery grid, featured banner & daily wallpaper selection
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
  process_wallpapers.py             # Offline Real-ESRGAN SR, Depth Anything V2 & layer synthesis
  profiles.py                       # Curated composition & depth calibration profiles
  other_profiles.py                 # Profiles for extended images & live video wallpapers
```

## Verification Commands

```powershell
flutter analyze lib test/widget_test.dart
flutter test test/widget_test.dart
```

No backend, database, login, analytics SDK, or cloud inference API is used anywhere in the application.
