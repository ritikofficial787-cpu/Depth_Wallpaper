<div align="center">
  <img src="docs/media/hero_banner.svg" alt="DEPTH - 3D Gyroscope Parallax Wallpapers" width="100%"/>
</div>

<p align="center">
  <img src="https://img.shields.io/badge/Wallpapers-263%20Curated-38BDF8?style=for-the-badge" alt="263 Wallpapers"/>
  <img src="https://img.shields.io/badge/Resolution-Full%20HD%2B%204x%20SR-6366F1?style=for-the-badge" alt="Full HD+"/>
  <img src="https://img.shields.io/badge/Engine-Flutter%20GLSL%20%2B%20Kotlin%20GLES-0EA5E9?style=for-the-badge" alt="Engine"/>
  <img src="https://img.shields.io/badge/Architecture-100%25%20Offline-1E293B?style=for-the-badge" alt="100% Offline"/>
</p>

**DEPTH** is an offline Android Flutter 3D parallax wallpaper application powered by local depth estimation, multi-layer texture synthesis, custom GLSL depth warping, and a native Kotlin OpenGL ES 2.0 `WallpaperService` so parallax depth remains active directly on the Android Home Screen even when the app is closed.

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
  <img src="docs/media/gallery_motion.gif" alt="DEPTH 263 Wallpaper Gallery Motion Mosaic" width="100%"/>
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
- **Anti-Overcrop Calibration**: Individually tuned profiles across all `263` wallpapers (`tools/profiles.py`) calibrate `depth_intensity` (`0.28..0.62`) while preserving relative layer multipliers (`fg >= 3.25x`, `mid >= 2.02x`, `bg >= 0.72x`), keeping overscan zoom cleanly inside `1.11x..1.20x`.

<div align="center">
  <img src="docs/media/depth_divider.svg" alt="" width="100%"/>
</div>

## Download & Installation

### Option 1: Install Android APK

Download the latest APK directly from the [Releases](https://github.com/ritikofficial787-cpu/Depth_Wallpaper/releases) page of this repository (or build from source below) and install it on Android.

### Option 2: Clone Full Source & Build

Standard Git is used without Git LFS quotas, so anyone can clone the complete repository cleanly:

```bash
git clone https://github.com/ritikofficial787-cpu/Depth_Wallpaper.git
cd Depth_Wallpaper
flutter pub get
flutter build apk --release
```

### Regenerate Depth Assets Locally (Optional)

Original wallpapers in `assets/images/`, `assets/more_images/`, and `assets/extra_images/` are preserved unmodified. Setup instructions for offline ONNX models are documented in [`tools/README.md`](tools/README.md):

```powershell
python tools/process_wallpapers.py --force
```

<div align="center">
  <img src="docs/media/depth_divider.svg" alt="" width="100%"/>
</div>

## Catalog & Validation Metrics

| Metric | Value | Notes |
| --- | --- | --- |
| Total Source Files Scanned | 286 | Across `assets/images/`, `assets/more_images/`, `assets/extra_images/` |
| Unique Gallery Entries | 263 | 23 exact/perceptual duplicates skipped automatically |
| Full HD+ Outputs | 263 / 263 | Minimum `1080x1920` portrait / `1920x1080` landscape |
| Local AI Depth Maps | 263 / 263 | `Depth-Anything-V2-Base` ONNX |
| AI Super-Res Enhanced | 45 | Local `RealESRGAN-General-x4v3` 4x upscaling on low-res originals |
| Automated Validation Pass | 263 / 263 | Verified across resolution, depth variance, and 5-angle tilt bounds |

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
    parallax_view.dart              # Lifecycle-managed gyroscope preview widget
    depth_layer_renderer.dart       # Multi-layer + GLSL fragment warp composer
  services/
    wallpaper_repository.dart       # Offline asset manifest & preferences loader
    sensor_service.dart             # Spring-damped gyroscope/accelerometer lease controller
    depth_service.dart              # Fragment shader loader & layer image cache
    wallpaper_service.dart          # Platform channel bridge for static & live wallpaper flow

shaders/
  depth_warp.frag                   # Per-pixel depth displacement fragment shader

android/app/src/main/kotlin/com/example/wallpaper2/
  MainActivity.kt                   # Native MethodChannel & live wallpaper picker integration
  DepthLiveWallpaperService.kt      # Independent Android WallpaperService & GL engine lifecycle
  ParallaxGlRenderer.kt             # Native OpenGL ES 2.0 multi-layer + depth warp renderer
  SensorTiltController.kt           # Native rotation-vector / gravity sensor fusion
  DepthWallpaperConfig.kt           # Persistent config & bitmap storage for home-screen rendering

tools/
  process_wallpapers.py             # Offline Real-ESRGAN SR, Depth Anything V2 & layer synthesis
  profiles.py                       # 252 curated composition & depth calibration profiles
```

## Verification Commands

```powershell
flutter analyze lib test/widget_test.dart
flutter test test/widget_test.dart
```

No backend, database, login, analytics SDK, or cloud inference API is used anywhere in the application.
