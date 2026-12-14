# DEPTH — Offline 3D Depth & Parallax Asset Pipeline

All depth estimation and multi-layer separation runs **100% locally offline** on your machine without sending any images to external servers or cloud APIs.

## One-Time Local Setup

1. Create a Python 3.12 virtual environment and install dependencies from `tools/requirements.txt`:
   ```powershell
   uv venv "$env:LOCALAPPDATA\depth_venv" --python 3.12
   uv pip install --python "$env:LOCALAPPDATA\depth_venv\Scripts\python.exe" -r tools/requirements.txt
   ```
2. Download the open-source `Depth Anything V2 Small` ONNX weights once into `%USERPROFILE%\.cache\depth_models\depth-anything-v2-small\`:
   - `preprocessor_config.json`
   - `model.onnx`

## Processing Wallpapers

Run:
```powershell
& "$env:LOCALAPPDATA\depth_venv\Scripts\python.exe" tools/process_wallpapers.py
```

- Recursively discovers supported images (`.png`, `.jpg`, `.jpeg`, `.webp`) across `assets/images/`, `assets/more_images/`, and `assets/extra_images/` without modifying or replacing originals. Every supported image under `assets/extra_images/` receives its own processing entry, including files that are duplicates of other images.
- Automatically skips exact and perceptual duplicates across folders and reuses previously processed entries when unchanged (pass `--force` to regenerate all).
- Generates edge-refined grayscale depth maps in `assets/depth/`.
- Separates and inpaints Foreground, Midground, Background layers and gallery thumbnails into `assets/parallax/`.
- Saves a high-resolution WebP static master for every wallpaper in `assets/enhanced/`; originals remain in the source folders and are not bundled in the Android app.
- Emits `assets/manifest.json` consumed dynamically by both Flutter and the native Android Kotlin Live Wallpaper engine. Its `processing_report` lists each discovered file with a processing status, validation result, and any failure or duplicate reason.
- If the local ONNX model is absent, automatically uses a deterministic saliency + focus gradient simulated depth fallback marked `fallback_simulated` in the manifest.

## Auditing Existing Outputs

Run the read-only asset audit with:

```powershell
& "$env:LOCALAPPDATA\depth_venv\Scripts\python.exe" tools/audit_wallpaper_quality.py
```

It scans the same supported image folders, checks source hashes and output
decodability, records image/depth/layer metrics, and writes
`assets/wallpaper_quality_report.json`. Automated checks do not certify accurate
object masks, seamless inpainting, distortion-free movement, or native device
behavior; record those as unverified unless they were actually tested.
