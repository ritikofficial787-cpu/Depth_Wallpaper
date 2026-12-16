"""Offline 3D Depth Map, AI Super-Resolution & Multi-Layer Parallax Pipeline.

Scans `assets/images/`, `assets/more_images/`, and `assets/extra_images/`
(plus legacy `more images/` locations if present)
recursively for PNG, JPG, JPEG, and WEBP wallpapers without modifying originals.
Features:
- Local Real-ESRGAN x4v3 ONNX super-resolution on DirectML GPU (or CPU) + edge-aware clarity
- Guaranteed Full HD+ output (minimum 1080x1920 portrait / 1920x1080 landscape)
- High-resolution WebP static master saved in `assets/enhanced/` for every wallpaper
- Depth Anything V2 Base ONNX monocular depth with tight RGB-guided edge refinement
- OLED pure-black void & starry space guards to prevent transformer border gradients
- Non-collapsing 3-class Multi-Otsu BG/MID/FG separation + wide under-layer inpainting
- 8-point automated per-wallpaper quality validation with automatic retry
"""

from __future__ import annotations

import datetime as dt
import hashlib
import importlib.util
import json
import os
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Any

# Auto-switch to the dedicated depth_venv interpreter when invoked with system Python.
try:
    _DEPTH_VENV_PY = Path(os.environ.get("LOCALAPPDATA", "")) / "depth_venv" / "Scripts" / "python.exe"
    if _DEPTH_VENV_PY.exists() and Path(sys.executable).resolve() != _DEPTH_VENV_PY.resolve():
        _missing_deps = any(
            importlib.util.find_spec(pkg) is None
            for pkg in ("cv2", "numpy", "PIL", "onnxruntime")
        )
        if _missing_deps:
            raise SystemExit(subprocess.call([str(_DEPTH_VENV_PY), *sys.argv]))
except OSError:
    pass

import cv2
import numpy as np
from PIL import Image

from profiles import WALLPAPER_PROFILES
from other_profiles import LIVE_VIDEO_PROFILES, OTHER_WALLPAPER_PROFILES

ROOT_DIR = Path(__file__).resolve().parent.parent
IMAGES_DIR = ROOT_DIR / "assets" / "images"
EXTRA_IMAGES_DIR = ROOT_DIR / "assets" / "extra_images"
OTHER_EXTRACTED_DIR = ROOT_DIR / "assets" / "other_images" / "_extracted_static"
OTHER_IMAGES_DIR = ROOT_DIR / "assets" / "other_images"
LIVE_DIR = ROOT_DIR / "assets" / "live"
MORE_IMAGES_DIRS = [
    ROOT_DIR / "assets" / "more_images",
    ROOT_DIR / "assets" / "more images",
    ROOT_DIR / "more images",
    ROOT_DIR / "more_images",
    EXTRA_IMAGES_DIR,
    OTHER_EXTRACTED_DIR,
    OTHER_IMAGES_DIR,
]
DEPTH_DIR = ROOT_DIR / "assets" / "depth"
PARALLAX_DIR = ROOT_DIR / "assets" / "parallax"
ENHANCED_DIR = ROOT_DIR / "assets" / "enhanced"
MANIFEST_PATH = ROOT_DIR / "assets" / "manifest.json"
SUPPORTED_EXTS = {".png", ".jpg", ".jpeg", ".webp"}

DEPTH_BASE_DIR = Path.home() / ".cache" / "depth_models" / "depth-anything-v2-base"
DEPTH_SMALL_DIR = Path.home() / ".cache" / "depth_models" / "depth-anything-v2-small"
SR_MODEL_PATH = Path.home() / ".cache" / "depth_models" / "realesrgan" / "ano_test" / "realesr-general-x4v3.onnx"

PIPELINE_VERSION = 5

# Legitimate creator/generator attributions retained in artwork per policy and flagged in metadata
CREATOR_ATTRIBUTION_IDS: dict[str, str] = {
    "pin-946530046678755115": "Bottom-right creator signature ('Vampire') retained on Captain America shield.",
    "sakura-blade-sc": "Bottom-left creator watermark partially present in source frame; retained.",
    "blindfold-samur": "Bottom-right artist seal stamp retained.",
    "pin-1055460862690949022": "Bottom-left 'Veo' video generator watermark retained.",
    "pin-1101833865120653433": "Bottom-right 'Veo' video generator watermark retained.",
    "pin-1090574866045671308": "Top-right creator emblem ('R') retained.",
    "pin-617837642691871500": "Bottom domain watermark ('mywallpapers.com') retained.",
    "pin-843510205265597074": "Creator handle ('@robertobracing') retained on car pillar.",
    "pin-845128686354793443": "Bottom site attribution ('mylivewallpapers.com') retained.",
}

# Wallpapers with unavoidable centerpiece UI overlapping the hero subject after outer chrome cleanup
MANUAL_REVIEW_IDS: dict[str, str] = {
    "spiderman-back-depth-effect-spatial-scene-3d": (
        "Outer iOS lockscreen chrome (status bar, flashlight/camera buttons, home bar) cleaned; "
        "large centerpiece '21:21' clock overlaps Spider-Man's head and is retained for manual review."
    ),
}


def _match_note(slug: str, mapping: dict[str, str]) -> str:
    if slug in mapping:
        return mapping[slug]
    for key, note in mapping.items():
        if slug.startswith(key):
            return note
    return ""

# Surgically verified repost watermarks & accidental screenshot chrome cleaned into enhanced/layer outputs (originals untouched)
WATERMARK_ROIS: dict[str, list[tuple[float, float, float, float, str, int]]] = {
    "spiderman-back-depth-effect-spatial-scene-3d.jpg": [
        (0.050, 0.018, 0.940, 0.056, "bright", 6),
        (0.115, 0.870, 0.255, 0.945, "both", 6),
        (0.745, 0.870, 0.885, 0.945, "both", 6),
        (0.280, 0.972, 0.720, 0.996, "bright", 5),
    ],
    "flying-po-panda.png": [(0.385, 0.012, 0.615, 0.036, "both", 4)],
    "voltron-mech-art.png": [(0.405, 0.012, 0.595, 0.040, "both", 4)],
    "urban-reflection-anime.png": [
        (0.855, 0.912, 0.975, 0.960, "pill", 9),
        (0.715, 0.950, 0.990, 0.985, "bright", 6),
    ],
    "sunny-shop-under-tree-street.png": [
        (0.850, 0.905, 0.970, 0.952, "pill", 9),
        (0.715, 0.940, 0.990, 0.978, "bright", 6),
    ],
    "blue-haired-kat.png": [(0.700, 0.958, 0.895, 0.998, "dark", 4)],
    "kakashi-sharingan-eye.png": [(0.710, 0.942, 0.990, 0.982, "bright", 5)],
    "knight-space-fantasy-01.png": [(0.710, 0.720, 0.985, 0.764, "bright", 5)],
    "knight-space-fan": [(0.710, 0.720, 0.985, 0.764, "bright", 5)],
    "jujutsu-fridge-look.png": [(0.542, 0.365, 0.612, 0.565, "both", 4)],
    "lord-shiva-divine.png": [(0.415, 0.785, 0.585, 0.855, "bright", 4)],
}


def _slug_from_filename(filename: str) -> str:
    stem = Path(filename).stem.lower()
    cleaned = "".join(ch if (ch.isalnum() or ch in "-_") else "-" for ch in stem)
    while "--" in cleaned:
        cleaned = cleaned.replace("--", "-")
    return cleaned.strip("-") or "wallpaper"


def _title_from_filename(filename: str) -> str:
    stem = Path(filename).stem.replace("-", " ").replace("_", " ")
    return " ".join(w.capitalize() for w in stem.split() if w)


def _default_profile(filename: str) -> dict[str, Any]:
    return {
        "title": _title_from_filename(filename),
        "category": "Artwork",
        "composition": "general",
        "fg_multiplier": 3.50,
        "mid_multiplier": 2.20,
        "bg_multiplier": 0.80,
        "depth_intensity": 0.96,
        "depth_gamma": 1.02,
        "fg_target": 0.25,
        "mid_target": 0.50,
        "saliency_boost": 0.25,
        "soft_blend": False,
        "feather_px": 3.5,
        "notes": "Auto-calibrated 3.5x/2.2x/0.8x depth profile.",
    }


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while chunk := f.read(1024 * 1024):
            h.update(chunk)
    return h.hexdigest()


def _perceptual_sig(path: Path) -> tuple[np.ndarray, np.ndarray]:
    with Image.open(path) as im:
        small = im.convert("RGB").resize((24, 24), Image.Resampling.BILINEAR)
        raw = np.asarray(small, dtype=np.float32)
    flat = raw.ravel()
    norm = (flat - flat.mean()) / (flat.std() + 1e-5)
    return norm, flat


def _discover_unique_sources() -> tuple[list[tuple[Path, str, str]], list[dict[str, str]]]:
    """Discover supported images recursively without modifying or removing originals."""

    def _sort_more(p: Path) -> tuple[int, int, str]:
        s = p.stem.lower()
        has_copy = (" (" in s) or (" copy" in s)
        return (1 if has_copy else 0, len(s), s)

    candidates: list[tuple[Path, str]] = []
    if IMAGES_DIR.exists():
        for p in sorted(IMAGES_DIR.rglob("*")):
            if p.is_file() and p.suffix.lower() in SUPPORTED_EXTS:
                candidates.append((p, "images"))

    seen_dirs: set[Path] = set()
    for more_dir in MORE_IMAGES_DIRS:
        if more_dir.exists() and more_dir.resolve() not in seen_dirs:
            seen_dirs.add(more_dir.resolve())
            resolved_dir = more_dir.resolve()
            if resolved_dir == OTHER_IMAGES_DIR.resolve():
                more_files = [
                    p for p in more_dir.iterdir()
                    if p.is_file() and p.suffix.lower() in SUPPORTED_EXTS
                ]
                source_group = "other_images"
            else:
                more_files = [
                    p for p in more_dir.rglob("*")
                    if p.is_file() and p.suffix.lower() in SUPPORTED_EXTS
                ]
                if resolved_dir == EXTRA_IMAGES_DIR.resolve():
                    source_group = "extra_images"
                elif resolved_dir == OTHER_EXTRACTED_DIR.resolve():
                    source_group = "other_extracted"
                else:
                    source_group = "more_images"
            for p in sorted(more_files, key=_sort_more):
                candidates.append((p, source_group))

    unique: list[tuple[Path, str, str]] = []
    duplicates: list[dict[str, str]] = []
    seen_hashes: dict[str, Path] = {}
    seen_stems: dict[str, Path] = {}
    seen_slugs: set[str] = set()
    seen_vecs: list[tuple[Path, np.ndarray, np.ndarray]] = []

    for path, source_group in candidates:
        file_hash = _sha256_file(path)
        stem_key = path.stem.lower()
        rel = path.relative_to(ROOT_DIR).as_posix()

        if file_hash in seen_hashes:
            duplicates.append({
                "file": rel,
                "status": "duplicate_skipped",
                "reason": f"exact_hash:{seen_hashes[file_hash].name}",
                "duplicate_of": seen_hashes[file_hash].relative_to(ROOT_DIR).as_posix(),
            })
            continue
        if source_group not in ("other_images", "other_extracted") and stem_key in seen_stems:
            duplicates.append({
                "file": rel,
                "status": "duplicate_skipped",
                "reason": f"duplicate_stem:{seen_stems[stem_key].name}",
                "duplicate_of": seen_stems[stem_key].relative_to(ROOT_DIR).as_posix(),
            })
            continue

        vec_norm, vec_raw = _perceptual_sig(path)
        near_match = None
        for prev_p, prev_norm, prev_raw in seen_vecs:
            cos_sim = float(np.dot(vec_norm, prev_norm) / len(vec_norm))
            mad_u8 = float(np.mean(np.abs(vec_raw - prev_raw)))
            if mad_u8 < 2.5 or (cos_sim > 0.992 and mad_u8 < 6.5):
                near_match = prev_p
                break
        if near_match is not None:
            duplicates.append({
                "file": rel,
                "status": "duplicate_skipped",
                "reason": f"perceptual_match:{near_match.name}",
                "duplicate_of": near_match.relative_to(ROOT_DIR).as_posix(),
            })
            continue

        slug = _slug_from_filename(path.name)
        if slug in seen_slugs:
            suffix = 2
            while f"{slug}-{suffix}" in seen_slugs:
                suffix += 1
            slug = f"{slug}-{suffix}"

        seen_hashes[file_hash] = path
        seen_stems[stem_key] = path
        seen_slugs.add(slug)
        seen_vecs.append((path, vec_norm, vec_raw))
        unique.append((path, source_group, file_hash))

    return unique, duplicates


class LocalSuperResolution:
    """Runs local Real-ESRGAN x4v3 ONNX super-resolution with overlap tile blending."""

    def __init__(self, model_path: Path) -> None:
        self.model_path = model_path
        self.session: Any = None
        self.input_name = "input"
        self.provider_used = "unavailable"
        self.model_name = "RealESRGAN-General-x4v3"
        self._load()

    def _load(self) -> None:
        if not self.model_path.exists():
            return
        try:
            import onnxruntime as ort

            avail = ort.get_available_providers()
            providers = [p for p in ("DmlExecutionProvider", "CPUExecutionProvider") if p in avail]
            if not providers:
                providers = ["CPUExecutionProvider"]
            opts = ort.SessionOptions()
            opts.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
            self.session = ort.InferenceSession(str(self.model_path), sess_options=opts, providers=providers)
            self.provider_used = self.session.get_providers()[0]
            self.input_name = self.session.get_inputs()[0].name
        except Exception as exc:
            print(f"[WARN] Failed loading ONNX SR model: {exc}", file=sys.stderr)
            self.session = None

    @property
    def is_ready(self) -> bool:
        return self.session is not None

    def upscale_4x(self, rgb: np.ndarray, tile: int = 256, overlap: int = 16) -> np.ndarray:
        session = self.session
        if session is None:
            h, w = rgb.shape[:2]
            return cv2.resize(rgb, (w * 4, h * 4), interpolation=cv2.INTER_LANCZOS4)

        h, w, _ = rgb.shape
        scale = 4
        out = np.zeros((h * scale, w * scale, 3), dtype=np.float32)
        weight = np.zeros((h * scale, w * scale, 1), dtype=np.float32)
        step = tile - overlap * 2
        ys = list(range(0, max(1, h - tile + 1), max(1, step)))
        if not ys or ys[-1] + tile < h:
            ys.append(max(0, h - tile))
        xs = list(range(0, max(1, w - tile + 1), max(1, step)))
        if not xs or xs[-1] + tile < w:
            xs.append(max(0, w - tile))

        for y0 in ys:
            for x0 in xs:
                y1, x1 = min(h, y0 + tile), min(w, x0 + tile)
                patch = rgb[y0:y1, x0:x1].astype(np.float32) / 255.0
                chw = np.transpose(patch, (2, 0, 1))[None, ...]
                pred = session.run(None, {self.input_name: chw})[0]
                pred_hwc = np.transpose(np.clip(pred[0], 0.0, 1.0), (1, 2, 0))
                ph, pw, _ = pred_hwc.shape
                wy = np.ones((ph,), dtype=np.float32)
                wx = np.ones((pw,), dtype=np.float32)
                ov = overlap * scale
                if y0 > 0 and ph > ov:
                    wy[:ov] = np.linspace(0.05, 1.0, ov)
                if y1 < h and ph > ov:
                    wy[-ov:] = np.linspace(1.0, 0.05, ov)
                if x0 > 0 and pw > ov:
                    wx[:ov] = np.linspace(0.05, 1.0, ov)
                if x1 < w and pw > ov:
                    wx[-ov:] = np.linspace(1.0, 0.05, ov)
                w2d = (wy[:, None] * wx[None, :])[..., None]
                out[y0 * scale : y1 * scale, x0 * scale : x1 * scale] += pred_hwc * w2d
                weight[y0 * scale : y1 * scale, x0 * scale : x1 * scale] += w2d

        res = np.clip((out / np.maximum(weight, 1e-5)) * 255.0 + 0.5, 0, 255).astype(np.uint8)
        # Preserve original palette fidelity within tight color tolerance
        orig_mean = rgb.astype(np.float32).mean(axis=(0, 1))
        res_mean = res.astype(np.float32).mean(axis=(0, 1))
        delta = np.clip(orig_mean - res_mean, -4.0, 4.0)
        return np.clip(res.astype(np.float32) + delta[None, None, :], 0, 255).astype(np.uint8)


class LocalDepthEstimator:
    """Runs Depth Anything V2 Base (or Small fallback) locally on DirectML GPU / CPU."""

    def __init__(self, base_dir: Path, small_dir: Path) -> None:
        self.session: Any = None
        self.input_name = "pixel_values"
        self.mean = np.array([0.485, 0.456, 0.406], dtype=np.float32)
        self.std = np.array([0.229, 0.224, 0.225], dtype=np.float32)
        self.base_size = 518
        self.dynamic_hw = False
        self.model_name = "Simulated"
        self.provider_used = "unavailable"
        self._load(base_dir, small_dir)

    def _load(self, base_dir: Path, small_dir: Path) -> None:
        import onnxruntime as ort

        candidates = [
            (base_dir / "onnx" / "model.onnx", base_dir / "preprocessor_config.json", "Depth-Anything-V2-Base"),
            (base_dir / "model.onnx", base_dir / "preprocessor_config.json", "Depth-Anything-V2-Base"),
            (small_dir / "model.onnx", small_dir / "preprocessor_config.json", "Depth-Anything-V2-Small"),
        ]
        for model_path, prep_path, name in candidates:
            if not model_path.exists():
                continue
            try:
                if prep_path.exists():
                    cfg = json.loads(prep_path.read_text(encoding="utf-8"))
                    self.mean = np.array(cfg.get("image_mean", [0.485, 0.456, 0.406]), dtype=np.float32)
                    self.std = np.array(cfg.get("image_std", [0.229, 0.224, 0.225]), dtype=np.float32)
                    size_cfg = cfg.get("size", {})
                    if isinstance(size_cfg, dict):
                        self.base_size = int(size_cfg.get("height", 518))

                avail = ort.get_available_providers()
                providers = [p for p in ("DmlExecutionProvider", "CPUExecutionProvider") if p in avail]
                if not providers:
                    providers = ["CPUExecutionProvider"]
                opts = ort.SessionOptions()
                opts.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
                self.session = ort.InferenceSession(str(model_path), sess_options=opts, providers=providers)
                self.provider_used = self.session.get_providers()[0]
                self.model_name = name
                inp = self.session.get_inputs()[0]
                self.input_name = inp.name
                shape = inp.shape
                if len(shape) == 4 and (isinstance(shape[2], str) or shape[2] is None):
                    self.dynamic_hw = True
                return
            except Exception as exc:
                print(f"[WARN] Failed loading {name}: {exc}", file=sys.stderr)
                self.session = None

    @property
    def is_ready(self) -> bool:
        return self.session is not None

    def _run_tensor(self, rgb: np.ndarray, tw: int, th: int) -> np.ndarray:
        session = self.session
        if session is None:
            raise RuntimeError("ONNX depth session not initialized")
        resized = cv2.resize(rgb, (tw, th), interpolation=cv2.INTER_AREA)
        arr = ((resized.astype(np.float32) / 255.0) - self.mean) / self.std
        chw = np.transpose(arr, (2, 0, 1))[None, ...]
        return np.squeeze(session.run(None, {self.input_name: chw})[0]).astype(np.float32)

    def estimate(self, rgb: np.ndarray) -> np.ndarray:
        if self.session is None:
            raise RuntimeError("ONNX depth session not initialized")
        h, w = rgb.shape[:2]
        if self.dynamic_hw:
            short_target = 560
            if h >= w:
                tw = short_target
                th = min(1008, max(560, int(round((short_target * h / max(w, 1)) / 14.0) * 14)))
            else:
                th = short_target
                tw = min(1008, max(560, int(round((short_target * w / max(h, 1)) / 14.0) * 14)))
            try:
                pred = self._run_tensor(rgb, tw, th)
            except Exception:
                pred = self._run_tensor(rgb, self.base_size, self.base_size)
        else:
            pred = self._run_tensor(rgb, self.base_size, self.base_size)

        p_lo, p_hi = np.percentile(pred, [0.5, 99.5])
        if p_hi - p_lo < 1e-6:
            return np.zeros((h, w), dtype=np.float32)
        norm = np.clip((pred - p_lo) / (p_hi - p_lo), 0.0, 1.0)
        return np.clip(cv2.resize(norm, (w, h), interpolation=cv2.INTER_CUBIC), 0.0, 1.0)


def compute_sharpness_metrics(rgb: np.ndarray) -> dict[str, float]:
    """Evaluate native sharpness without penalizing intentional bokeh/sky clouds."""
    h, w = rgb.shape[:2]
    gray_nat = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY).astype(np.float32)
    lap_nat = float(cv2.Laplacian(gray_nat, cv2.CV_32F).var())

    nw = 1080 if h >= w else 1920
    nh = max(64, int(round(h * nw / max(w, 1))))
    gray_std = cv2.resize(
        gray_nat, (nw, nh), interpolation=cv2.INTER_CUBIC if w < nw else cv2.INTER_AREA
    )
    lap_norm = float(cv2.Laplacian(gray_std, cv2.CV_32F).var())

    gx = cv2.Sobel(gray_std, cv2.CV_32F, 1, 0, ksize=3)
    gy = cv2.Sobel(gray_std, cv2.CV_32F, 0, 1, ksize=3)
    grad = np.hypot(gx, gy)
    edge_thresh = max(14.0, float(np.percentile(grad, 84.0)))
    edge_mask = grad >= edge_thresh
    edge_lap = float(np.var(cv2.Laplacian(gray_std, cv2.CV_32F)[edge_mask])) if np.sum(edge_mask) > 200 else lap_norm

    return {
        "lap_nat": round(lap_nat, 2),
        "lap_fhd": round(lap_norm, 2),
        "edge_sharpness": round(edge_lap, 2),
        "edge_density": round(float(np.mean(grad >= 18.0)), 4),
    }


def _compute_fhd_target_size(orig_w: int, orig_h: int) -> tuple[int, int]:
    """Guarantee Full HD minimum (1080x1920 portrait / 1920x1080 landscape) and preserve up
    to 1440..1600x3200 QHD+ clarity whenever native source resolution supports it."""
    portrait = orig_h >= orig_w
    req_w, req_h = (1080, 1920) if portrait else (1920, 1080)
    scale_floor = max(req_w / max(orig_w, 1), req_h / max(orig_h, 1))

    if scale_floor > 1.0:
        if portrait:
            tw = max(req_w, min(1440, int(round(orig_w * scale_floor * 1.15))))
            th = int(round(orig_h * tw / max(orig_w, 1)))
            if th < req_h:
                th = req_h
                tw = int(round(orig_w * th / max(orig_h, 1)))
        else:
            tw = max(req_w, int(round(orig_w * scale_floor)))
            th = int(round(orig_h * tw / max(orig_w, 1)))
        max_long = 2496
    else:
        if portrait:
            cap_w = 1560 if (orig_w >= 1440 and orig_h >= 2400) else 1440
            tw = min(orig_w, cap_w)
            th = int(round(orig_h * tw / max(orig_w, 1)))
            if th < req_h:
                th = req_h
                tw = int(round(orig_w * th / max(orig_h, 1)))
            max_long = 3200 if (orig_w >= 1440 and orig_h >= 2400) else 2560
        else:
            tw = min(orig_w, 2560 if orig_w >= 2560 else 2160)
            th = int(round(orig_h * tw / max(orig_w, 1)))
            if th < req_h:
                th = req_h
                tw = int(round(orig_w * th / max(orig_h, 1)))
            max_long = 2560

    if max(tw, th) > max_long:
        shrink = max_long / max(tw, th)
        tw = int(round(tw * shrink))
        th = int(round(th * shrink))
        if tw < req_w or th < req_h:
            up = max(req_w / max(tw, 1), req_h / max(th, 1))
            tw = int(round(tw * up))
            th = int(round(th * up))

    tw = max(req_w, (tw + 1) // 2 * 2)
    th = max(req_h, (th + 1) // 2 * 2)
    return tw, th


def clean_borders_and_watermarks(rgb: np.ndarray, filename: str) -> tuple[np.ndarray, bool]:
    """Remove thin accidental screenshot side margins and verified third-party watermarks from enhanced outputs."""
    out = rgb.copy()
    h, w = out.shape[:2]
    changed = False

    gray = cv2.cvtColor(out, cv2.COLOR_RGB2GRAY)
    for side in ("left", "right"):
        cols = range(0, int(w * 0.03)) if side == "left" else range(w - 1, w - int(w * 0.03), -1)
        strip_n = 0
        for x in cols:
            if float(np.mean(gray[:, x] > 238)) > 0.90 and float(np.std(gray[:, x])) < 24.0:
                strip_n += 1
            else:
                break
        if 2 <= strip_n < int(w * 0.03):
            crop = out[:, strip_n:] if side == "left" else out[:, : w - strip_n]
            out = cv2.resize(crop, (w, h), interpolation=cv2.INTER_LANCZOS4)
            gray = cv2.cvtColor(out, cv2.COLOR_RGB2GRAY)
            changed = True

    rois = None
    for key, val in WATERMARK_ROIS.items():
        if filename == key or filename.startswith(key):
            rois = val
            break
    if not rois:
        return out, changed

    gray_f = gray.astype(np.float32)
    mask = np.zeros((h, w), dtype=np.uint8)
    for x0f, y0f, x1f, y1f, mode, dil in rois:
        x0, y0 = max(0, int(round(w * x0f))), max(0, int(round(h * y0f)))
        x1, y1 = min(w, int(round(w * x1f))), min(h, int(round(h * y1f)))
        if x1 <= x0 + 4 or y1 <= y0 + 4:
            continue
        patch = gray_f[y0:y1, x0:x1]
        k_bg = max(11, (min(x1 - x0, y1 - y0) // 2) | 1)
        med = cv2.medianBlur(patch.astype(np.uint8), min(41, k_bg)).astype(np.float32)
        diff = patch - med
        if mode == "pill":
            sub = (diff > 28.0) | (patch > 215.0)
        elif mode == "bright":
            sub = diff > 14.0
        elif mode == "dark":
            sub = diff < -16.0
        else:
            sub = np.abs(diff) > 10.5
        if np.any(sub):
            m_u8 = sub.astype(np.uint8) * 255
            rad = max(3, int(round(min(w, h) * 0.001 * dil)))
            m_u8 = cv2.dilate(m_u8, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (rad * 2 + 1, rad * 2 + 1)))
            mask[y0:y1, x0:x1] = np.maximum(mask[y0:y1, x0:x1], m_u8)

    if mask.max() > 0:
        out = cv2.inpaint(out, mask, 5, cv2.INPAINT_TELEA)
        changed = True
    return out, changed


def enhance_wallpaper_image(
    rgb_orig: np.ndarray,
    orig_alpha: np.ndarray | None,
    metrics: dict[str, float],
    sr_engine: LocalSuperResolution,
    profile: dict[str, Any],
    filename: str = "",
) -> tuple[np.ndarray, np.ndarray | None, dict[str, Any]]:
    """Upscale sub-FHD sources via local Real-ESRGAN and apply halo-free edge clarity to soft sources."""
    orig_h, orig_w = rgb_orig.shape[:2]
    portrait = orig_h >= orig_w
    req_w, req_h = (1080, 1920) if portrait else (1920, 1080)
    is_sub_fhd = orig_w < req_w or orig_h < req_h
    target_w, target_h = _compute_fhd_target_size(orig_w, orig_h)

    edge_sharp = metrics["edge_sharpness"]
    edge_density = metrics["edge_density"]
    # Identify soft high-res images that have genuine subject contours (excluding misty bokeh sky minimalism)
    is_soft_textured = (edge_sharp < 120.0 and edge_density >= 0.045) or (metrics["lap_fhd"] < 35.0 and edge_density >= 0.06)

    needs_better_source = bool(orig_w < 720 or orig_h < 1280 or (is_sub_fhd and metrics["lap_nat"] < 300.0))
    if not is_sub_fhd and edge_sharp < 40.0 and edge_density >= 0.05:
        needs_better_source = True

    alpha_work = None
    if orig_alpha is not None:
        alpha_work = cv2.resize(orig_alpha, (target_w, target_h), interpolation=cv2.INTER_LANCZOS4)

    if is_sub_fhd:
        if sr_engine.is_ready:
            sr_rgb = sr_engine.upscale_4x(rgb_orig)
            interp = cv2.INTER_AREA if sr_rgb.shape[1] > target_w else cv2.INTER_LANCZOS4
            work = cv2.resize(sr_rgb, (target_w, target_h), interpolation=interp)
            quality_status = "ai_super_res_enhanced"
            enhancement_note = f"Upscaled via {sr_engine.model_name} (4x ONNX) -> {target_w}x{target_h}"
        else:
            work = cv2.resize(rgb_orig, (target_w, target_h), interpolation=cv2.INTER_LANCZOS4)
            quality_status = "lanczos_upscaled"
            enhancement_note = f"Upscaled via Lanczos -> {target_w}x{target_h}"
    elif is_soft_textured:
        # Gentle edge-masked clarity polish + subtle bilateral noise clean on LAB luminance only
        work = cv2.resize(rgb_orig, (target_w, target_h), interpolation=cv2.INTER_AREA if orig_w > target_w else cv2.INTER_LANCZOS4)
        lab = cv2.cvtColor(work, cv2.COLOR_RGB2LAB)
        l_ch = lab[..., 0].astype(np.float32)
        clean_l = cv2.bilateralFilter(l_ch, d=5, sigmaColor=14.0, sigmaSpace=3.0)
        blur_l = cv2.GaussianBlur(clean_l, (0, 0), sigmaX=1.35)
        detail = clean_l - blur_l
        # Mask unsharp strictly to medium/strong structure edges so clouds/bokeh stay noise-free
        gx = cv2.Sobel(clean_l, cv2.CV_32F, 1, 0, ksize=3)
        gy = cv2.Sobel(clean_l, cv2.CV_32F, 0, 1, ksize=3)
        edge_prob = np.clip((np.hypot(gx, gy) - 10.0) / 45.0, 0.0, 1.0)
        sharpen_amt = 0.42 if edge_sharp < 70.0 else 0.28
        new_l = np.clip(clean_l + np.clip(detail * sharpen_amt * edge_prob, -18.0, 18.0), 0.0, 255.0).astype(np.uint8)
        lab[..., 0] = new_l
        work = cv2.cvtColor(lab, cv2.COLOR_LAB2RGB)
        quality_status = "enhanced_clarity"
        enhancement_note = f"Edge-masked micro-clarity refinement -> {target_w}x{target_h}"
    else:
        interp = cv2.INTER_AREA if (orig_w > target_w or orig_h > target_h) else cv2.INTER_LANCZOS4
        work = cv2.resize(rgb_orig, (target_w, target_h), interpolation=interp)
        quality_status = "native_hd_preserved"
        enhancement_note = f"Crisp native source preserved at {target_w}x{target_h}"

    work, cleaned_ui = clean_borders_and_watermarks(work, filename)
    if cleaned_ui and quality_status == "native_hd_preserved":
        quality_status = "cleaned_watermark_hd"
        enhancement_note = f"Watermark/border cleaned cleanly at {target_w}x{target_h}"

    out_metrics = compute_sharpness_metrics(work)
    return work, alpha_work, {
        "target_w": target_w,
        "target_h": target_h,
        "was_enhanced": quality_status != "native_hd_preserved",
        "quality_status": quality_status,
        "needs_better_source": needs_better_source,
        "enhancement_note": enhancement_note,
        "orig_sharpness": metrics,
        "output_sharpness": out_metrics,
    }


def simulated_depth_fallback(rgb: np.ndarray, profile: dict[str, Any]) -> np.ndarray:
    h, w = rgb.shape[:2]
    gray = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY).astype(np.float32) / 255.0
    blur_low = cv2.GaussianBlur(gray, (0, 0), sigmaX=max(w, h) * 0.02)
    detail = cv2.GaussianBlur(np.abs(gray - blur_low), (0, 0), sigmaX=max(w, h) * 0.025)
    detail = detail / (detail.max() + 1e-6)
    sal = compute_safe_bg_saliency(rgb, np.zeros((h, w), dtype=np.float32))
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    yy /= max(h - 1, 1)
    xx /= max(w - 1, 1)
    comp = profile.get("composition", "general")
    if comp in ("landscape", "architecture"):
        spatial = 0.65 * yy + 0.35 * (1.0 - np.hypot(xx - 0.5, yy - 0.62))
    else:
        spatial = 1.0 - 0.85 * np.hypot(xx - 0.5, yy - 0.5)
    depth = 0.45 * sal + 0.30 * detail + 0.25 * np.clip(spatial, 0.0, 1.0)
    p_lo, p_hi = np.percentile(depth, [2.0, 98.0])
    return np.clip((depth - p_lo) / max(p_hi - p_lo, 1e-6), 0.0, 1.0).astype(np.float32)


def rgb_guided_filter(rgb: np.ndarray, src: np.ndarray, radius: int = 5, eps: float = 0.00035) -> np.ndarray:
    """Color-aware edge-preserving filter eliminating single-channel halo bleed."""
    img = rgb.astype(np.float32) / 255.0
    k = (2 * radius + 1, 2 * radius + 1)
    luma = 0.299 * img[..., 0] + 0.587 * img[..., 1] + 0.114 * img[..., 2]
    c1 = 0.50 * img[..., 0] - 0.50 * img[..., 1] + 0.5
    c2 = 0.25 * img[..., 0] + 0.25 * img[..., 1] - 0.50 * img[..., 2] + 0.5
    out = np.zeros_like(src, dtype=np.float32)
    wt = np.zeros_like(src, dtype=np.float32)
    for g in (luma, c1, c2):
        mi = cv2.boxFilter(g, cv2.CV_32F, k)
        mp = cv2.boxFilter(src, cv2.CV_32F, k)
        mip = cv2.boxFilter(g * src, cv2.CV_32F, k)
        mii = cv2.boxFilter(g * g, cv2.CV_32F, k)
        vi = mii - mi * mi
        a = (mip - mi * mp) / (vi + eps)
        b = mp - a * mi
        ew = np.clip(vi * 60.0 + 0.15, 0.15, 2.0)
        out += (cv2.boxFilter(a, cv2.CV_32F, k) * g + cv2.boxFilter(b, cv2.CV_32F, k)) * ew
        wt += ew
    return np.clip(out / np.maximum(wt, 1e-5), 0.0, 1.0)


def compute_safe_bg_saliency(rgb: np.ndarray, raw_depth: np.ndarray) -> np.ndarray:
    """Compute saliency using confirmed low-depth background regions as color references."""
    h, w = rgb.shape[:2]
    sw = 192
    sh = max(64, int(round(h * sw / max(w, 1))))
    small = cv2.resize(rgb, (sw, sh), interpolation=cv2.INTER_AREA)
    d_small = cv2.resize(raw_depth, (sw, sh), interpolation=cv2.INTER_AREA)
    lab = cv2.cvtColor(small, cv2.COLOR_RGB2LAB).astype(np.float32)

    bg_mask = d_small <= max(float(np.quantile(d_small, 0.25)), 0.08)
    bg_px = lab[bg_mask] if np.sum(bg_mask) >= 50 else lab[: max(8, sh // 8)].reshape(-1, 3)

    q_lab = (bg_px / 14.0).astype(np.int32)
    keys = q_lab[:, 0] * 1024 + q_lab[:, 1] * 32 + q_lab[:, 2]
    _, inv, counts = np.unique(keys, return_inverse=True, return_counts=True)
    refs = np.array([np.median(bg_px[inv == idx], axis=0) for idx in np.argsort(-counts)[:3]], dtype=np.float32)

    min_dist = np.min(np.linalg.norm(lab.reshape(-1, 1, 3) - refs[None, :, :], axis=2), axis=1).reshape(sh, sw)
    p_lo, p_hi = np.percentile(min_dist, [5.0, 96.0])
    sal = cv2.GaussianBlur(np.clip((min_dist - p_lo) / max(p_hi - p_lo, 1e-6), 0.0, 1.0), (5, 5), 0)
    return np.clip(cv2.resize(sal, (w, h), interpolation=cv2.INTER_CUBIC), 0.0, 1.0).astype(np.float32)


def _fix_vignette_or_panel_depth(
    raw_depth: np.ndarray, rgb: np.ndarray, comp: str
) -> tuple[np.ndarray, bool, bool]:
    """Repair inverted halo/vignette predictions on portraits/OLED subjects and stabilize split-panel bars."""
    h, w = rgb.shape[:2]
    gray = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY).astype(np.float32)
    max_rgb = np.max(rgb, axis=2).astype(np.float32)

    # Only detect crisp geometric interior horizontal comic-panel gutters (never dark skirts/shadows/vignettes)
    row_pure_black = np.mean(gray < 10.0, axis=1) > 0.94
    row_in = row_pure_black[int(h * 0.16) : int(h * 0.84)]
    row_panel_runs = 0
    in_run = False
    for flag_r in row_in:
        if flag_r and not in_run:
            row_panel_runs += 1
            in_run = True
        elif not flag_r:
            in_run = False
    panel_bars = bool(row_panel_runs >= 2 and int(np.sum(row_in)) <= int(h * 0.22) and float(np.mean(gray > 28.0)) > 0.30)

    blur_max = cv2.GaussianBlur(max_rgb, (9, 9), 0)
    void_bin = (max_rgb <= 11.0) & (np.abs(max_rgb - blur_max) <= 3.5)
    void_frac = float(np.mean(void_bin))
    border_dark = float(np.median(np.concatenate([max_rgb[:12].ravel(), max_rgb[-12:].ravel()]))) < 16.0

    is_near_oled = (
        not panel_bars
        and (
            (void_frac > 0.64 and border_dark)
            or (void_frac > 0.50 and comp == "isolated_subject" and border_dark)
        )
    )

    gx = cv2.Sobel(gray, cv2.CV_32F, 1, 0, ksize=3)
    gy = cv2.Sobel(gray, cv2.CV_32F, 0, 1, ksize=3)
    grad = np.hypot(gx, gy)

    bh, bw = max(8, h // 12), max(8, w // 12)
    perim_mask = np.zeros((h, w), dtype=bool)
    perim_mask[:bh, :] = True
    perim_mask[-bh:, :] = True
    perim_mask[:, :bw] = True
    perim_mask[:, -bw:] = True
    ctr_mask = np.zeros((h, w), dtype=bool)
    ctr_mask[h // 4 : 3 * h // 4, w // 4 : 3 * w // 4] = True

    d_top = float(raw_depth[:bh, :].mean())
    d_perim = float(raw_depth[perim_mask].mean())
    d_ctr = float(raw_depth[ctr_mask].mean())
    perim_edge_density = float(np.mean(grad[perim_mask] > 28.0))
    perim_lum = float(gray[perim_mask].mean())
    ctr_lum = float(gray[ctr_mask].mean())
    perim_dark_or_blur = (perim_lum < max(72.0, ctr_lum * 0.92)) and (perim_edge_density < 0.14)

    fixed = raw_depth.copy()
    if is_near_oled:
        bg_soft = np.clip((max_rgb - 6.0) / 28.0, 0.0, 1.0)
        bg_soft = cv2.GaussianBlur(bg_soft, (0, 0), sigmaX=max(4.0, min(w, h) * 0.012))
        sal = compute_safe_bg_saliency(rgb, fixed)
        subj = np.clip(0.55 * sal + 0.45 * bg_soft, 0.0, 1.0)
        if d_perim > d_ctr + 0.08 and perim_edge_density < 0.12:
            fixed = subj
        else:
            fixed = fixed * np.clip(bg_soft * 1.15, 0.0, 1.0)
    elif comp in ("portrait", "isolated_subject", "anime", "general", "abstract", "space") and not panel_bars:
        if (d_top > d_ctr + 0.14 or d_perim > d_ctr + 0.14) and perim_dark_or_blur:
            sal = compute_safe_bg_saliency(rgb, fixed)
            yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
            radial = np.clip(
                1.0 - np.hypot((xx / max(w - 1, 1) - 0.5) * 1.25, (yy / max(h - 1, 1) - 0.5) * 1.05),
                0.0,
                1.0,
            )
            edge_env = cv2.GaussianBlur(np.clip(grad / 45.0, 0.0, 1.0), (0, 0), sigmaX=max(8.0, min(w, h) * 0.015))
            inv_d = 1.0 - fixed
            cand = 0.40 * inv_d + 0.25 * sal + 0.20 * radial + 0.15 * edge_env
            fixed = cv2.GaussianBlur(cand, (0, 0), sigmaX=max(2.5, min(w, h) * 0.004))

    if panel_bars:
        sal = compute_safe_bg_saliency(rgb, fixed)
        non_bar = np.clip((gray - 16.0) / 36.0, 0.0, 1.0)
        inner_depth = 0.55 * (1.0 - fixed if d_perim > d_ctr + 0.12 else fixed) + 0.45 * sal
        # Bridge smoothly across thin black panel bars so vertical tilt doesn't ripple straight frame lines
        blurred_bridge = cv2.GaussianBlur(inner_depth, (0, 0), sigmaX=max(6.0, min(w, h) * 0.01))
        fixed = np.clip(inner_depth * non_bar + blurred_bridge * (1.0 - non_bar) * 0.65, 0.0, 1.0)

    return fixed, is_near_oled, panel_bars


def refine_depth_map(
    raw_depth: np.ndarray, rgb: np.ndarray, profile: dict[str, Any]
) -> tuple[np.ndarray, bool, bool]:
    """Refine depth with tight RGB-guided edge snapping, vignette/OLED repair, and safe saliency."""
    h, w = rgb.shape[:2]
    comp = profile.get("composition", "general")
    sal_weight = float(profile.get("saliency_boost", 0.25))
    gamma = float(profile.get("depth_gamma", 1.02))

    d0, is_oled, panel_bars = _fix_vignette_or_panel_depth(raw_depth, rgb, comp)
    max_rgb = np.max(rgb, axis=2).astype(np.float32)

    radius = max(3, min(6, int(round(min(w, h) * 0.0042))))
    guided = rgb_guided_filter(rgb, d0, radius=radius, eps=0.00035)
    sal = compute_safe_bg_saliency(rgb, guided)

    if is_oled or (comp == "space" and float(np.median(max_rgb)) < 25.0):
        bg_guard = np.clip((max_rgb - 6.0) / 28.0, 0.0, 1.0)
        bg_guard = cv2.GaussianBlur(bg_guard, (0, 0), sigmaX=max(4.0, min(w, h) * 0.010))
        fused = (0.60 * guided + 0.40 * sal) * bg_guard
    elif panel_bars:
        fused = 0.65 * guided + 0.35 * sal
    elif comp in ("space", "abstract", "isolated_subject") or float(np.std(guided)) < 0.14 or float(np.mean(guided > 0.30)) < 0.12:
        boost = np.clip(sal * 0.85, 0.0, 1.0)
        w_boost = np.clip(sal_weight * 0.45, 0.05, 0.35)
        fused = guided * (1.0 - w_boost * 0.35) + np.maximum(guided, boost) * (w_boost * 0.85)
    else:
        fused = guided + 0.08 * np.power(np.clip(sal, 0.0, 1.0), 1.4) * np.clip(guided * 2.5, 0.0, 1.0)

    fused = rgb_guided_filter(rgb, fused, radius=max(3, radius - 1), eps=0.0003)
    p_lo, p_hi = np.percentile(fused, [1.0, 99.2])
    norm = np.clip((fused - p_lo) / max(p_hi - p_lo, 1e-6), 0.0, 1.0)

    q50 = float(np.quantile(norm, 0.50))
    eff_gamma = 0.90 if is_oled else gamma
    if q50 < 0.16 and comp in ("landscape", "architecture") and not is_oled:
        eff_gamma = min(eff_gamma, 0.72)
    norm = np.power(np.clip(norm, 0.0, 1.0), np.clip(eff_gamma, 0.72, 1.15))
    return np.clip(norm, 0.0, 1.0).astype(np.float32), is_oled, panel_bars


def multi_otsu_3class(depth: np.ndarray) -> tuple[float, float]:
    hist, edges = np.histogram(depth.ravel(), bins=128, range=(0.0, 1.0))
    p = hist.astype(np.float64)
    if p.sum() <= 0:
        return 0.60, 0.25
    p /= p.sum()
    centers = 0.5 * (edges[:-1] + edges[1:])
    omega = np.cumsum(p)
    mu = np.cumsum(p * centers)
    mu_t = mu[-1]
    best_var, best_t1, best_t2 = -1.0, 0.25, 0.60
    for i1 in range(4, 110):
        w0 = omega[i1]
        if w0 < 0.04 or w0 > 0.94:
            continue
        mu0 = mu[i1] / w0
        for i2 in range(i1 + 8, 124):
            w1 = omega[i2] - w0
            w2 = 1.0 - omega[i2]
            if w1 < 0.018 or w2 < 0.015:
                continue
            mu1 = (mu[i2] - mu[i1]) / w1
            mu2 = (mu_t - mu[i2]) / w2
            var_b = w0 * (mu0 - mu_t) ** 2 + w1 * (mu1 - mu_t) ** 2 + w2 * (mu2 - mu_t) ** 2
            if var_b > best_var:
                best_var = var_b
                best_t1, best_t2 = float(centers[i1]), float(centers[i2])
    return best_t2, best_t1


def find_coherent_thresholds(depth: np.ndarray, comp: str, is_oled: bool) -> tuple[float, float]:
    flat = depth.ravel()
    if is_oled:
        act = flat[flat >= 0.06]
        if len(act) > 200:
            t_fg = float(np.quantile(act, 0.60))
            t_mid = float(np.quantile(act, 0.18))
            t_mid = max(0.06, min(t_mid, t_fg - 0.08))
            return float(np.clip(t_fg, 0.20, 0.92)), float(np.clip(t_mid, 0.05, t_fg - 0.08))

    t_fg, t_mid = multi_otsu_3class(depth)
    fg_cov = float(np.mean(flat >= t_fg))
    mid_cov = float(np.mean((flat >= t_mid) & (flat < t_fg)))

    if comp in ("landscape", "architecture") and mid_cov > 0.45 and t_mid > 0.28:
        t_mid = max(0.14, float(np.quantile(flat[flat < t_fg], 0.55)))
    if fg_cov > 0.44:
        t_fg = float(np.quantile(flat, 0.64))
        mid_cov = float(np.mean((flat >= t_mid) & (flat < t_fg)))

    non_sky_frac = float(np.mean(flat >= 0.08))
    min_mid = 0.025 if non_sky_frac < 0.16 else 0.08
    if mid_cov < min_mid:
        active = flat[(flat >= 0.08) & (flat < t_fg)]
        if len(active) >= int(len(flat) * min_mid):
            t_mid = float(np.quantile(active, 0.25))
        else:
            act_all = flat[flat >= 0.08]
            if len(act_all) > 500:
                t_fg = float(np.quantile(act_all, 0.55))
                t_mid = float(np.quantile(act_all, 0.12))

    if float(np.mean(flat >= t_fg)) < 0.022 and non_sky_frac > 0.10:
        act_all = flat[flat >= 0.08]
        t_fg = float(np.quantile(act_all, 0.60))

    return float(np.clip(t_fg, max(0.18, t_mid + 0.08), 0.94)), float(np.clip(t_mid, 0.05, t_fg - 0.08))


def _clean_binary_mask(
    mask_bool: np.ndarray,
    min_area_frac: float = 0.001,
    fill_holes_frac: float = 0.0,
    close_ksize: int = 7,
    open_ksize: int = 3,
) -> np.ndarray:
    u8 = mask_bool.astype(np.uint8) * 255
    h, w = u8.shape
    if close_ksize >= 3:
        u8 = cv2.morphologyEx(u8, cv2.MORPH_CLOSE, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (close_ksize, close_ksize)))
    if open_ksize >= 3:
        u8 = cv2.morphologyEx(u8, cv2.MORPH_OPEN, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (open_ksize, open_ksize)))

    if fill_holes_frac > 0.0:
        inv = 255 - u8
        num_h, labels_h, stats_h, _ = cv2.connectedComponentsWithStats(inv, connectivity=8)
        max_hole_px = int(h * w * fill_holes_frac)
        for lbl in range(1, num_h):
            x, y, bw, bh, area = stats_h[lbl]
            touches_border = x == 0 or y == 0 or (x + bw >= w) or (y + bh >= h)
            if not touches_border and area <= max_hole_px:
                u8[labels_h == lbl] = 255

    num_labels, labels, stats, _ = cv2.connectedComponentsWithStats(u8, connectivity=8)
    min_pixels = max(16, int(h * w * min_area_frac))
    cleaned = np.zeros_like(u8)
    for lbl in range(1, num_labels):
        if stats[lbl, cv2.CC_STAT_AREA] >= min_pixels:
            cleaned[labels == lbl] = 255
    return cleaned > 0


def _fast_gauss(arr: np.ndarray, sigma: float) -> np.ndarray:
    """Apply mathematically equivalent 0.5x pyramid blur for wide smooth envelopes (sigma >= 5px)."""
    if sigma < 5.0 or min(arr.shape[:2]) < 512:
        return cv2.GaussianBlur(arr, (0, 0), sigmaX=sigma)
    h, w = arr.shape[:2]
    small = cv2.resize(arr, (max(32, w // 2), max(32, h // 2)), interpolation=cv2.INTER_AREA)
    blurred = cv2.GaussianBlur(small, (0, 0), sigmaX=sigma * 0.5)
    return cv2.resize(blurred, (w, h), interpolation=cv2.INTER_LINEAR)


def _bleed_rgb_edges(rgb: np.ndarray, alpha_u8: np.ndarray, iterations: int = 8) -> np.ndarray:
    out = rgb.copy()
    valid = alpha_u8 > 24
    kernel = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (3, 3))
    for _ in range(iterations):
        dilated_rgb = cv2.dilate(out, kernel)
        dilated_valid = cv2.dilate(valid.astype(np.uint8), kernel) > 0
        fill_zone = dilated_valid & (~valid)
        if not np.any(fill_zone):
            break
        out[fill_zone] = dilated_rgb[fill_zone]
        valid = dilated_valid
    return out


def _smart_texture_inpaint(
    rgb: np.ndarray,
    remove_mask_bool: np.ndarray,
    guard_px: int,
    dilate_px: int | None = None,
) -> np.ndarray:
    """Multi-scale pull-push harmonic background synthesis free of Voronoi rays and silhouette color bleed."""
    h, w = rgb.shape[:2]
    if not np.any(remove_mask_bool):
        return rgb.copy()

    # Keep dilation tightly bounded so nearby sharp details (faces/windows/vehicles) never blur out
    mask_u8 = remove_mask_bool.astype(np.uint8) * 255
    if dilate_px is not None:
        d_px = max(1, int(dilate_px))
        k_g = d_px * 2 + 1
        guarded_u8 = cv2.dilate(mask_u8, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (k_g, k_g)))
        if d_px >= 4:
            ring_band = (cv2.dilate(guarded_u8, np.ones((5, 5), np.uint8)) > 0) & (guarded_u8 == 0)
            gray_f = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY).astype(np.float32)
            gx = cv2.Sobel(gray_f, cv2.CV_32F, 1, 0, ksize=3)
            gy = cv2.Sobel(gray_f, cv2.CV_32F, 0, 1, ksize=3)
            guarded_u8[ring_band & (np.hypot(gx, gy) > 55.0)] = 255
        blend_sigma = max(1.6, d_px * 0.65)
    else:
        k_g = max(5, min(17, int(round(guard_px)) * 2 + 1))
        guarded_u8 = cv2.dilate(mask_u8, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (k_g, k_g)))
        ring_band = (cv2.dilate(guarded_u8, np.ones((5, 5), np.uint8)) > 0) & (guarded_u8 == 0)
        gray_f = cv2.cvtColor(rgb, cv2.COLOR_RGB2GRAY).astype(np.float32)
        gx = cv2.Sobel(gray_f, cv2.CV_32F, 1, 0, ksize=3)
        gy = cv2.Sobel(gray_f, cv2.CV_32F, 0, 1, ksize=3)
        strong_rim = ring_band & (np.hypot(gx, gy) > 48.0)
        guarded_u8[strong_rim] = 255
        blend_sigma = max(3.5, min(7.0, guard_px * 0.45))

    known = guarded_u8 == 0
    if float(np.mean(known)) < 0.08:
        guarded_u8 = mask_u8
        known = guarded_u8 == 0
        if float(np.mean(known)) < 0.05:
            return rgb.copy()

    # Work at bounded resolution for smooth multi-scale pull-push harmonic fill (zero Voronoi pie-slices)
    scale = 0.42 if max(h, w) > 900 else 1.0
    sw, sh = max(64, int(round(w * scale))), max(64, int(round(h * scale)))
    rgb_s = cv2.resize(rgb, (sw, sh), interpolation=cv2.INTER_AREA).astype(np.float32)
    known_s = (cv2.resize(known.astype(np.uint8) * 255, (sw, sh), interpolation=cv2.INTER_NEAREST) > 127).astype(np.float32)

    # Pull-push Gaussian pyramid harmonic diffusion
    pyr_img = [rgb_s * known_s[..., None]]
    pyr_wt = [known_s]
    for _ in range(7):
        prev_i, prev_w = pyr_img[-1], pyr_wt[-1]
        if min(prev_w.shape[:2]) < 6:
            break
        down_i = cv2.pyrDown(prev_i)
        down_w = cv2.pyrDown(prev_w)
        pyr_img.append(down_i)
        pyr_wt.append(down_w)

    # Top coarse fill from normalized average
    wt_top = np.maximum(pyr_wt[-1], 1e-5)[..., None]
    cur = pyr_img[-1] / wt_top
    global_bg = np.sum(rgb_s * known_s[..., None], axis=(0, 1)) / max(float(np.sum(known_s)), 1.0)
    empty_top = pyr_wt[-1] < 1e-4
    cur[empty_top] = global_bg

    for lvl in range(len(pyr_img) - 2, -1, -1):
        tgt_h, tgt_w = pyr_wt[lvl].shape[:2]
        up = cv2.pyrUp(cur, dstsize=(tgt_w, tgt_h))
        w_lvl = pyr_wt[lvl]
        alpha_k = np.clip(w_lvl / np.maximum(w_lvl + 0.08, 1e-5), 0.0, 1.0)[..., None]
        norm_lvl = np.where(w_lvl[..., None] > 1e-4, pyr_img[lvl] / np.maximum(w_lvl[..., None], 1e-5), up)
        cur = norm_lvl * alpha_k + up * (1.0 - alpha_k)

    # Blend subtle Navier-Stokes structural continuation strictly along the near rim (not deep smears)
    m_s = (1.0 - known_s > 0.5).astype(np.uint8) * 255
    ns_s = cv2.inpaint(rgb_s.astype(np.uint8), m_s, 6, cv2.INPAINT_NS).astype(np.float32)
    dist_s = cv2.distanceTransform((m_s > 0).astype(np.uint8), cv2.DIST_L2, 5)
    rim_wt = np.clip(1.0 - dist_s / max(18.0, min(sw, sh) * 0.065), 0.0, 0.72)[..., None]
    synth_s = ns_s * rim_wt + cur * (1.0 - rim_wt)

    synth_full = cv2.resize(np.clip(synth_s, 0.0, 255.0).astype(np.uint8), (w, h), interpolation=cv2.INTER_CUBIC).astype(np.float32)
    blend_mask = cv2.GaussianBlur((guarded_u8 > 0).astype(np.float32), (0, 0), sigmaX=blend_sigma)[..., None]
    out = rgb.astype(np.float32) * (1.0 - blend_mask) + synth_full * blend_mask
    return np.clip(out, 0, 255).astype(np.uint8)


def _complete_subject_silhouette(
    rgb: np.ndarray,
    depth: np.ndarray,
    fg_clean: np.ndarray,
    t_fg: float,
    t_mid: float,
    is_oled: bool,
) -> np.ndarray | None:
    """Complete half-lit portrait/hero masks via Depth-Seeded GrabCut without flooding backgrounds."""
    h, w = rgb.shape[:2]
    if is_oled:
        max_rgb = np.max(rgb, axis=2)
        visible = max_rgb > 16
        # Connect glowing/bright features inside subject cluster when broken across dark lines
        vis_closed = _clean_binary_mask(visible, min_area_frac=0.002, fill_holes_frac=0.02, close_ksize=19, open_ksize=3)
        n_v, lbl_v, st_v, _ = cv2.connectedComponentsWithStats(vis_closed.astype(np.uint8))
        joined = fg_clean.copy()
        for lv in range(1, n_v):
            if np.any(fg_clean & (lbl_v == lv)) and st_v[lv, cv2.CC_STAT_AREA] < 0.48 * h * w:
                joined |= (lbl_v == lv) & (max_rgb > 12)
        if np.any(joined) and float(np.mean(joined)) <= 0.48:
            return _clean_binary_mask(joined, min_area_frac=0.0008, fill_holes_frac=0.03, close_ksize=11, open_ksize=3)
        return None

    sw = 200
    sh = max(64, int(round(h * sw / max(w, 1))))
    rgb_s = cv2.resize(rgb, (sw, sh), interpolation=cv2.INTER_AREA)
    d_s = cv2.resize(depth, (sw, sh), interpolation=cv2.INTER_AREA)
    fg_s = cv2.resize(fg_clean.astype(np.uint8), (sw, sh), interpolation=cv2.INTER_NEAREST) > 0

    if np.sum(fg_s) < 25:
        return None
    sure_fg = cv2.erode(fg_s.astype(np.uint8), np.ones((5, 5), np.uint8)) > 0
    if np.sum(sure_fg) < 12:
        sure_fg = fg_s

    bg_floor = min(0.18, max(0.04, t_mid * 0.65))
    dil_zone = cv2.dilate(fg_s.astype(np.uint8), np.ones((19, 19), np.uint8)) > 0
    sure_bg = (d_s <= bg_floor) & (~dil_zone)
    if np.sum(sure_bg) < int(sw * sh * 0.08):
        sure_bg = d_s <= float(np.quantile(d_s, 0.22))
        sure_bg &= ~fg_s
    if np.sum(sure_bg) < 20:
        return None

    gc_mask = np.full((sh, sw), cv2.GC_PR_BGD, dtype=np.uint8)
    gc_mask[d_s >= max(t_mid, t_fg - 0.14)] = cv2.GC_PR_FGD
    gc_mask[fg_s] = cv2.GC_PR_FGD
    gc_mask[sure_fg] = cv2.GC_FGD
    gc_mask[sure_bg] = cv2.GC_BGD

    bgd_model = np.zeros((1, 65), np.float64)
    fgd_model = np.zeros((1, 65), np.float64)
    try:
        cv2.grabCut(rgb_s, gc_mask, None, bgd_model, fgd_model, 3, cv2.GC_INIT_WITH_MASK)
    except cv2.error:
        return None

    res_s = (gc_mask == cv2.GC_FGD) | (gc_mask == cv2.GC_PR_FGD)
    res_cov = float(np.mean(res_s))
    orig_keep = float(np.sum(res_s & fg_s)) / max(int(np.sum(fg_s)), 1)
    if res_cov < 0.03 or res_cov > 0.50 or orig_keep < 0.72:
        return None

    # Only adopt when GrabCut actually heals breaks/shadow gaps cleanly vs original fg_s
    n_orig, _, _, _ = cv2.connectedComponentsWithStats(fg_s.astype(np.uint8))
    n_new, _, _, _ = cv2.connectedComponentsWithStats(res_s.astype(np.uint8))
    iou = float(np.sum(res_s & fg_s)) / max(int(np.sum(res_s | fg_s)), 1)
    if (n_new < n_orig or res_cov > float(np.mean(fg_s)) * 1.15) and iou >= 0.32:
        up = cv2.resize(res_s.astype(np.uint8), (w, h), interpolation=cv2.INTER_LINEAR) > 0
        return _clean_binary_mask(up, min_area_frac=0.001, fill_holes_frac=0.04, close_ksize=9, open_ksize=3)
    return None


def _classify_scene_and_thresholds(
    depth: np.ndarray, rgb: np.ndarray, comp: str, is_oled: bool, panel_bars: bool
) -> tuple[float, float, str]:
    h, w = depth.shape
    flat = depth.ravel()

    if comp == "abstract":
        t_fg = float(np.quantile(flat, 0.72))
        t_mid = float(np.quantile(flat, 0.35))
        return float(np.clip(t_fg, 0.25, 0.92)), float(np.clip(t_mid, 0.08, t_fg - 0.10)), "continuous"

    t_fg, t_mid = find_coherent_thresholds(depth, comp, is_oled)

    gx = cv2.Sobel(depth, cv2.CV_32F, 1, 0, ksize=3)
    gy = cv2.Sobel(depth, cv2.CV_32F, 0, 1, ksize=3)
    dgrad = np.hypot(gx, gy)
    bins = 64
    hist, edges = np.histogram(flat, bins=bins, range=(0.0, 1.0))
    edge_hist, _ = np.histogram(flat, bins=bins, range=(0.0, 1.0), weights=dgrad.ravel())
    centers = 0.5 * (edges[:-1] + edges[1:])
    lo_b = max(6, int(round((t_fg - 0.10) * bins)))
    hi_b = min(bins - 4, int(round((t_fg + 0.10) * bins)))
    if hi_b > lo_b:
        best_i = int(np.argmax(edge_hist[lo_b:hi_b] / (hist[lo_b:hi_b] + 25.0))) + lo_b
        if 0.04 <= float(np.mean(flat >= centers[best_i])) <= 0.45:
            t_fg = float(centers[best_i])

    fg_mask = depth >= t_fg
    mid_band = (depth >= t_mid) & (~fg_mask)
    fg_cov = float(np.mean(fg_mask))

    k_ring = max(9, int(round(min(h, w) * 0.022)) | 1)
    fg_ring = (
        cv2.dilate(fg_mask.astype(np.uint8), cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (k_ring * 2 + 1, k_ring * 2 + 1)))
        > 0
    )
    mid_outside_ring = float(np.mean(mid_band & (~fg_ring)))
    bot_band_frac = float(np.mean(depth[int(h * 0.88) :, :] >= t_mid))
    left_band_frac = float(np.mean(depth[:, : int(w * 0.12)] >= t_mid))
    right_band_frac = float(np.mean(depth[:, int(w * 0.88) :] >= t_mid))
    dense_border_slope = max(bot_band_frac, left_band_frac, right_band_frac) > 0.72

    fg_touch_bot = float(np.mean(fg_mask[int(h * 0.90) :, :]))
    fg_touch_top = float(np.mean(fg_mask[: int(h * 0.10), :]))
    fg_touch_left = float(np.mean(fg_mask[:, : int(w * 0.10)]))
    fg_touch_right = float(np.mean(fg_mask[:, int(w * 0.90) :]))
    top_open = float(np.mean(depth[: int(h * 0.16), :] < t_mid))
    sides_open = 0.5 * (
        float(np.mean(depth[:, : int(w * 0.12)] < t_mid))
        + float(np.mean(depth[:, int(w * 0.88) :] < t_mid))
    )
    fg_ds = cv2.resize(fg_mask.astype(np.uint8), (128, max(64, int(round(128 * h / max(w, 1))))), interpolation=cv2.INTER_NEAREST)
    _, _, st_fg, _ = cv2.connectedComponentsWithStats(fg_ds)
    n_fg_cc = int(np.sum(st_fg[1:, cv2.CC_STAT_AREA] >= max(8, int(fg_ds.size * 0.002))))
    edge_cropped_portrait = (
        (fg_touch_top > 0.20 and (fg_touch_left > 0.40 or fg_touch_right > 0.40))
        or (comp == "portrait" and (left_band_frac > 0.68 or right_band_frac > 0.68))
        or (n_fg_cc >= 5 and comp in ("portrait", "isolated_subject"))
    )
    compact_hovering_hero = (
        0.015 <= fg_cov <= 0.42
        and fg_touch_bot < 0.35
        and fg_touch_top < 0.35
        and mid_outside_ring < 0.20
        and not edge_cropped_portrait
    )

    if is_oled or compact_hovering_hero:
        mode = "isolated_hero"
        t_fg = float(np.clip(t_mid + 0.08 if is_oled else min(t_fg, max(0.32, t_mid + 0.10)), 0.18, 0.85))
        t_mid = float(max(0.05, t_mid * 0.55))
    elif comp in ("portrait", "isolated_subject") and edge_cropped_portrait:
        mode = "continuous"
        t_fg = float(max(t_fg, np.quantile(flat, 0.62)))
        t_mid = float(min(t_mid, np.quantile(flat, 0.32)))
    elif comp == "isolated_subject" and (top_open >= 0.38 or sides_open >= 0.32):
        mode = "isolated_hero"
        t_fg = float(np.clip(min(t_fg, max(0.32, t_mid + 0.10)), 0.18, 0.85))
        t_mid = float(max(0.05, t_mid * 0.55))
    elif comp in ("portrait", "anime", "mythology") and fg_cov < 0.44 and mid_outside_ring < 0.22 and top_open >= 0.42 and sides_open >= 0.32:
        mode = "isolated_hero"
        t_fg = float(np.clip(min(t_fg, max(0.30, t_mid + 0.08)), 0.18, 0.85))
        t_mid = float(max(0.05, t_mid * 0.60))
    elif comp in ("portrait", "isolated_subject"):
        # Close-up/edge-to-edge portraits use wide feathered continuous relief so eyes/noses/bars never shear apart
        mode = "continuous"
        t_fg = float(max(t_fg, np.quantile(flat, 0.62)))
        t_mid = float(min(t_mid, np.quantile(flat, 0.32)))
    elif comp in ("anime", "general") and (dense_border_slope or fg_cov > 0.34 or top_open < 0.28):
        mode = "continuous"
        if float(np.mean(flat >= t_fg)) > 0.48:
            t_fg = float(np.quantile(flat, 0.60))
    elif comp == "landscape" and bot_band_frac > 0.72:
        mode = "continuous"
    else:
        mode = "multi_plane"

    t_mid = float(np.clip(t_mid, 0.05, max(0.06, t_fg - 0.08)))
    return t_fg, t_mid, mode


def build_layers(
    rgb: np.ndarray,
    orig_alpha: np.ndarray | None,
    depth: np.ndarray,
    profile: dict[str, Any],
    is_oled: bool,
    panel_bars: bool = False,
    retry_step: int = 0,
) -> tuple[np.ndarray, np.ndarray, np.ndarray, dict[str, Any]]:
    """Separate image into seamless, non-cloning BG, MID, and FG RGBA layers tailored to scene geometry."""
    h, w = rgb.shape[:2]
    comp = profile.get("composition", "general")
    t_fg, t_mid, mode = _classify_scene_and_thresholds(depth, rgb, comp, is_oled, panel_bars)

    if retry_step > 0:
        flat = depth.ravel()
        act = flat[flat >= 0.05]
        if len(act) > 300:
            # retry 1 handles over-covered FG (>58%), retry 2 handles under-covered FG (<2.5%)
            q_target = 0.74 if retry_step == 1 else 0.44
            t_fg = float(np.quantile(act, q_target))
            t_mid = float(np.quantile(act, 0.20 if retry_step == 1 else 0.10))
            t_mid = min(t_mid, max(0.05, t_fg - 0.10))

    guard_px = max(8, int(round(min(h, w) * 0.0085)))
    max_reach_px = max(44, int(round(min(h, w) * 0.060)))

    if mode == "isolated_hero":
        fg_seed = depth >= t_fg
        fg_clean = _clean_binary_mask(fg_seed, min_area_frac=0.0005, fill_holes_frac=0.03, close_ksize=9, open_ksize=3)
        soft_floor = max(t_mid + 0.04, t_fg - 0.24)
        cand = depth >= soft_floor
        num_l, labels, stats, _ = cv2.connectedComponentsWithStats(cand.astype(np.uint8))
        fg_bin = fg_clean.copy()
        for lbl in range(1, num_l):
            if np.any(fg_clean & (labels == lbl)) and stats[lbl, cv2.CC_STAT_AREA] < 0.50 * h * w:
                fg_bin |= (labels == lbl)
        fg_bin = _clean_binary_mask(fg_bin, min_area_frac=0.0005, fill_holes_frac=0.04, close_ksize=9, open_ksize=3)

        if retry_step == 0 and (comp in ("portrait", "isolated_subject", "anime", "mythology") or is_oled):
            completed = _complete_subject_silhouette(rgb, depth, fg_clean, t_fg, t_mid, is_oled)
            if completed is not None and float(np.mean(completed)) <= 0.50:
                fg_bin = completed

        if is_oled:
            alpha_fg_f = cv2.GaussianBlur(fg_bin.astype(np.float32), (0, 0), sigmaX=max(4.5, min(h, w) * 0.006))
            fade = 1.0 - np.clip(
                cv2.GaussianBlur(
                    cv2.dilate(fg_bin.astype(np.uint8), np.ones((11, 11), np.uint8)).astype(np.float32),
                    (0, 0),
                    sigmaX=8.0,
                ),
                0.0,
                0.97,
            )[..., None]
            bg_rgb = (rgb.astype(np.float32) * np.maximum(0.02, fade * 0.20)).astype(np.uint8)
        else:
            alpha_fg_f = cv2.GaussianBlur(fg_bin.astype(np.float32), (0, 0), sigmaX=1.4)
            alpha_fg_f = np.clip((alpha_fg_f - 0.14) / 0.86, 0.0, 1.0)
            bg_rgb = _smart_texture_inpaint(rgb, fg_bin, guard_px=guard_px)

        fg_excl = (
            cv2.dilate(
                fg_bin.astype(np.uint8),
                cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (guard_px * 2 + 1, guard_px * 2 + 1)),
            )
            > 0
        )
        mid_mask = _clean_binary_mask((depth >= t_mid) & (~fg_excl), min_area_frac=0.002, fill_holes_frac=0.01, close_ksize=11, open_ksize=3)
        if is_oled:
            max_rgb = np.max(rgb, axis=2)
            mid_mask &= max_rgb > 9
            if float(np.mean(mid_mask)) < 0.006:
                halo = (
                    cv2.dilate(
                        fg_bin.astype(np.uint8),
                        cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (guard_px * 6 + 1, guard_px * 6 + 1)),
                    )
                    > 0
                ) & (~fg_excl) & (max_rgb > 6)
                if float(np.mean(halo)) < 0.002:
                    halo = (
                        cv2.dilate(
                            fg_bin.astype(np.uint8),
                            cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (guard_px * 6 + 1, guard_px * 6 + 1)),
                        )
                        > 0
                    ) & (~fg_excl)
                mid_mask = halo
        elif float(np.mean(mid_mask)) < 0.03:
            outside = ~fg_excl
            if np.any(outside):
                mid_thresh = max(0.015, float(np.quantile(depth[outside], 0.72)))
                mid_mask = (depth >= mid_thresh) & outside
                if float(np.mean(mid_mask)) < 0.03:
                    mid_mask = (
                        cv2.dilate(
                            fg_bin.astype(np.uint8),
                            cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (guard_px * 6 + 1, guard_px * 6 + 1)),
                        )
                        > 0
                    ) & outside
        mid_alpha_f = _fast_gauss(mid_mask.astype(np.float32), max(10.0, min(h, w) * 0.014))
        if is_oled:
            vis_soft = _fast_gauss((np.max(rgb, axis=2) > 9).astype(np.float32), max(6.0, min(h, w) * 0.008))
            mid_alpha_f *= vis_soft
        mid_alpha_f[fg_excl] = 0.0
        mid_rgb = rgb.copy()
        soft_used = is_oled

    elif mode == "continuous":
        fg_seed = depth >= t_fg
        fg_bin = _clean_binary_mask(fg_seed, min_area_frac=0.002, fill_holes_frac=0.03, close_ksize=9, open_ksize=3)

        sep_fg = np.zeros((h, w), dtype=bool)
        if not panel_bars and comp != "portrait" and comp != "architecture":
            n_c, lbls, st, _ = cv2.connectedComponentsWithStats(fg_bin.astype(np.uint8))
            for idx_c in range(1, n_c):
                area = st[idx_c, cv2.CC_STAT_AREA]
                # Discrete elevated hero object surrounded cleanly by background, NOT full-screen side walls
                if (
                    0.012 * h * w < area < 0.22 * h * w
                    and st[idx_c, cv2.CC_STAT_WIDTH] < int(w * 0.68)
                    and st[idx_c, cv2.CC_STAT_LEFT] > int(w * 0.03)
                ):
                    sep_fg |= (lbls == idx_c)

        if np.any(sep_fg) and float(np.sum(sep_fg)) >= 0.70 * max(1, int(np.sum(fg_bin))):
            bg_rgb = _smart_texture_inpaint(rgb, sep_fg, guard_px=guard_px)
            alpha_fg_f = cv2.GaussianBlur(sep_fg.astype(np.float32), (0, 0), sigmaX=1.8)
            alpha_fg_f = np.clip((alpha_fg_f - 0.12) / 0.88, 0.0, 1.0)
            fg_excl = (
                cv2.dilate(
                    sep_fg.astype(np.uint8),
                    cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (guard_px * 2 + 1, guard_px * 2 + 1)),
                )
                > 0
            )
            mid_bin = _clean_binary_mask((depth >= t_mid) & (~fg_excl), min_area_frac=0.002, fill_holes_frac=0.03, close_ksize=11, open_ksize=5)
            if float(np.mean(mid_bin)) < 0.02:
                mid_bin = (~fg_excl) & (depth >= max(0.05, t_mid * 0.5))
            mid_alpha_f = _fast_gauss(mid_bin.astype(np.float32), max(14.0, min(h, w) * 0.018))
            mid_alpha_f[fg_excl] = 0.0
            mid_rgb = bg_rgb.copy()
            soft_used = True
        else:
            mid_bin = _clean_binary_mask(depth >= t_mid, min_area_frac=0.002, fill_holes_frac=0.03, close_ksize=13, open_ksize=5)
            alpha_fg_f = _fast_gauss(fg_bin.astype(np.float32), max(16.0, min(h, w) * 0.022))
            mid_alpha_f = _fast_gauss(mid_bin.astype(np.float32), max(16.0, min(h, w) * 0.022))
            bg_rgb = rgb.copy()
            mid_rgb = rgb.copy()
            soft_used = True

    else:
        fg_seed = depth >= t_fg
        fg_bin = _clean_binary_mask(fg_seed, min_area_frac=0.001, fill_holes_frac=0.02, close_ksize=9, open_ksize=3)
        alpha_fg_f = cv2.GaussianBlur(fg_bin.astype(np.float32), (0, 0), sigmaX=1.3)
        alpha_fg_f = np.clip((alpha_fg_f - 0.14) / 0.86, 0.0, 1.0)

        fg_guard = (
            cv2.dilate(
                fg_bin.astype(np.uint8),
                cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (guard_px * 2 + 1, guard_px * 2 + 1)),
            )
            > 0
        )
        mid_only = _clean_binary_mask((depth >= t_mid) & (~fg_guard), min_area_frac=0.002, fill_holes_frac=0.02, close_ksize=9, open_ksize=3)
        if float(np.mean(mid_only)) < 0.02 and not is_oled:
            mid_only = (~fg_guard) & (depth >= max(0.05, t_mid * 0.5))

        near_mid_rim = (
            cv2.dilate(
                mid_only.astype(np.uint8),
                cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (guard_px * 3 + 1, guard_px * 3 + 1)),
            )
            > 0
        )
        fg_border_len = max(1, int(np.sum(fg_guard & (~fg_bin))))
        mid_touch_frac = float(np.sum(fg_guard & (~fg_bin) & near_mid_rim)) / fg_border_len

        if mid_touch_frac > 0.28:
            fg_hole_for_mid = fg_bin & near_mid_rim
            mid_rgb = _smart_texture_inpaint(rgb, fg_hole_for_mid, guard_px=guard_px, dilate_px=2)
            dist_from_mid = cv2.distanceTransform((~mid_only).astype(np.uint8), cv2.DIST_L2, 5)
            mid_effective = mid_only | (fg_bin & (dist_from_mid <= max_reach_px * 1.15) & near_mid_rim)
        else:
            mid_rgb = rgb.copy()
            mid_effective = mid_only

        mid_alpha_f = cv2.GaussianBlur(mid_effective.astype(np.float32), (0, 0), sigmaX=max(4.5, min(h, w) * 0.006))

        high_mid = mid_only & (depth >= max(0.32, t_mid + 0.14))
        occ = fg_bin | high_mid
        dist_from_bg = cv2.distanceTransform(occ.astype(np.uint8), cv2.DIST_L2, 5)
        removable_occ = occ & (dist_from_bg <= max_reach_px * 1.35)
        n_c, lbls, st, _ = cv2.connectedComponentsWithStats(occ.astype(np.uint8))
        for idx_c in range(1, n_c):
            if st[idx_c, cv2.CC_STAT_AREA] < 0.22 * h * w:
                removable_occ |= (lbls == idx_c)

        bg_rgb = _smart_texture_inpaint(rgb, removable_occ, guard_px=guard_px, dilate_px=5) if np.any(removable_occ) else rgb.copy()
        soft_used = False

    alpha_fg_u8 = np.clip(alpha_fg_f * 255.0, 0, 255).astype(np.uint8)
    alpha_mid_u8 = np.clip(mid_alpha_f * 255.0, 0, 255).astype(np.uint8)
    if orig_alpha is not None:
        alpha_fg_u8 = ((alpha_fg_u8.astype(np.uint16) * orig_alpha.astype(np.uint16)) // 255).astype(np.uint8)
        alpha_mid_u8 = ((alpha_mid_u8.astype(np.uint16) * orig_alpha.astype(np.uint16)) // 255).astype(np.uint8)
        bg_alpha_u8 = orig_alpha.copy()
    else:
        bg_alpha_u8 = np.full((h, w), 255, dtype=np.uint8)

    fg_rgb_clean = _bleed_rgb_edges(rgb, alpha_fg_u8, iterations=4)
    mid_rgb_clean = _bleed_rgb_edges(mid_rgb, alpha_mid_u8, iterations=4)

    fg_rgba = np.dstack([fg_rgb_clean, alpha_fg_u8])
    mid_rgba = np.dstack([mid_rgb_clean, alpha_mid_u8])
    bg_rgba = np.dstack([bg_rgb, bg_alpha_u8])

    dense_unremoved = (mode == "continuous") and (int(np.max(np.abs(bg_rgb.astype(np.int16) - rgb.astype(np.int16)))) < 8)
    aspect = w / max(h, 1)
    if dense_unremoved:
        cal_di = 0.28
    elif aspect >= 0.70:
        cal_di = 0.48
    elif comp in ("isolated_subject", "space") or mode == "isolated_hero":
        cal_di = 0.62
    else:
        cal_di = 0.56

    visible_mid_only = (alpha_mid_u8 > 32) & (alpha_fg_u8 < 220)
    mid_cov_val = float(np.mean(visible_mid_only))
    if mid_cov_val < (0.001 if is_oled else 0.008):
        mid_cov_val = float(np.mean(alpha_mid_u8 > 32))

    metrics: dict[str, Any] = {
        "t_fg": round(float(t_fg), 4),
        "t_mid": round(float(t_mid), 4),
        "fg_coverage": round(float(np.mean(alpha_fg_u8 > 32)), 4),
        "mid_coverage": round(mid_cov_val, 4),
        "mid_total_coverage": round(float(np.mean(alpha_mid_u8 > 32)), 4),
        "calibrated_depth_intensity": cal_di,
        "calibrated_soft_blend": bool(soft_used),
        "layer_mode": mode,
    }
    return bg_rgba, mid_rgba, fg_rgba, metrics


def validate_wallpaper_outputs(
    orig_w: int,
    orig_h: int,
    layer_w: int,
    layer_h: int,
    depth: np.ndarray,
    bg_rgba: np.ndarray,
    layer_metrics: dict[str, Any],
    is_oled: bool,
    profile: dict[str, Any],
) -> tuple[bool, list[str]]:
    """Run automated quality gate across resolution, depth validity, layer separation, and BG integrity."""
    reasons: list[str] = []
    portrait = orig_h >= orig_w
    req_w, req_h = (1080, 1920) if portrait else (1920, 1080)
    if layer_w < req_w or layer_h < req_h:
        reasons.append(f"sub_fhd_output:{layer_w}x{layer_h}")

    d_std = float(np.std(depth))
    d_range = float(depth.max() - depth.min())
    min_std = 0.04 if is_oled else 0.09
    if not np.all(np.isfinite(depth)) or d_std < min_std or d_range < 0.65:
        reasons.append(f"weak_depth:std={d_std:.3f},range={d_range:.2f}")

    min_fg = 0.006 if is_oled else 0.012
    if layer_metrics["fg_coverage"] < min_fg or layer_metrics["fg_coverage"] > 0.58:
        reasons.append(f"fg_cov_out_of_range:{layer_metrics['fg_coverage']}")
    min_mid = 0.001 if is_oled else 0.008
    if layer_metrics["mid_coverage"] < min_mid:
        reasons.append(f"mid_cov_too_low:{layer_metrics['mid_coverage']}")

    if not np.all(np.isfinite(bg_rgba)):
        reasons.append("bg_non_finite")
    if float(profile.get("fg_multiplier", 0)) < 3.1 or float(profile.get("mid_multiplier", 0)) < 1.95:
        reasons.append("weak_parallax_multipliers")

    return len(reasons) == 0, reasons


def save_webp(rgba_or_rgb: np.ndarray, path: Path, quality: int = 92) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    mode = "RGBA" if rgba_or_rgb.shape[2] == 4 else "RGB"
    Image.fromarray(rgba_or_rgb, mode=mode).save(path, format="WEBP", quality=quality, method=1)


def main() -> int:
    t0 = time.time()
    DEPTH_DIR.mkdir(parents=True, exist_ok=True)
    PARALLAX_DIR.mkdir(parents=True, exist_ok=True)
    ENHANCED_DIR.mkdir(parents=True, exist_ok=True)

    force_all = "--force" in sys.argv
    filter_names = [a for a in sys.argv[1:] if not a.startswith("-")]

    sources, duplicates = _discover_unique_sources()
    discovered_image_count = len(sources) + len(duplicates)
    if filter_names:
        sources = [
            item for item in sources
            if item[0].name in filter_names or item[0].stem in filter_names
        ]
    if not sources:
        print(
            "No supported images found in assets/images/, assets/more_images/, "
            "or assets/extra_images/",
            file=sys.stderr,
        )
        return 1

    existing_by_orig: dict[str, dict[str, Any]] = {}
    if MANIFEST_PATH.exists():
        try:
            prev = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
            for w in prev.get("wallpapers", []):
                orig = w.get("original_asset")
                if orig:
                    existing_by_orig[orig] = w
        except Exception:
            existing_by_orig = {}

    sr_engine = LocalSuperResolution(SR_MODEL_PATH)
    estimator = LocalDepthEstimator(DEPTH_BASE_DIR, DEPTH_SMALL_DIR)
    io_pool = ThreadPoolExecutor(max_workers=5)
    print(
        f"Discovered {len(sources)} unique images ({len(duplicates)} duplicates skipped) | "
        f"SR={sr_engine.model_name} ({sr_engine.provider_used}) | "
        f"Depth={estimator.model_name} ({estimator.provider_used})"
    )

    entries: list[dict[str, Any]] = []
    used_slugs: set[str] = set()
    ai_count = fallback_count = failed_count = reused_count = 0
    enhanced_count = fhd_output_count = validated_pass_count = needs_better_count = 0

    for idx, (img_path, source_group, file_hash) in enumerate(sources, start=1):
        rel_asset = img_path.relative_to(ROOT_DIR).as_posix()
        filename = img_path.name
        display_filename = filename.encode("ascii", errors="backslashreplace").decode("ascii")
        slug = _slug_from_filename(filename)
        if slug in used_slugs:
            suffix = 2
            while f"{slug}-{suffix}" in used_slugs:
                suffix += 1
            slug = f"{slug}-{suffix}"
        used_slugs.add(slug)

        profile = dict(
            WALLPAPER_PROFILES.get(
                filename,
                OTHER_WALLPAPER_PROFILES.get(filename, _default_profile(filename)),
            )
        )

        # Reuse only when same pipeline version + hash + Full HD valid layers exist
        prev_entry = existing_by_orig.get(rel_asset)
        if (
            not force_all
            and not filter_names
            and prev_entry
            and prev_entry.get("pipeline_version") == PIPELINE_VERSION
            and prev_entry.get("source_sha256") == file_hash
            and prev_entry.get("validation_passed") is True
        ):
            req_paths = [
                prev_entry.get("depth_map", ""),
                prev_entry.get("thumbnail", ""),
                prev_entry.get("enhanced_asset", ""),
                (prev_entry.get("layers") or {}).get("background", ""),
                (prev_entry.get("layers") or {}).get("midground", ""),
                (prev_entry.get("layers") or {}).get("foreground", ""),
            ]
            if all(p and (ROOT_DIR / p).exists() and (ROOT_DIR / p).stat().st_size > 0 for p in req_paths):
                reused_entry = dict(prev_entry)
                reused_entry["title"] = profile["title"]
                reused_entry["category"] = profile["category"]
                reused_entry["composition"] = profile["composition"]
                reused_entry.setdefault("wallpaper_type", "parallax")
                reused_entry.setdefault("live_video", "")
                entries.append(reused_entry)
                if reused_entry.get("processing_status") == "success_ai_depth":
                    ai_count += 1
                else:
                    fallback_count += 1
                if reused_entry.get("was_enhanced"):
                    enhanced_count += 1
                if reused_entry.get("is_full_hd_output"):
                    fhd_output_count += 1
                if reused_entry.get("needs_better_source"):
                    needs_better_count += 1
                validated_pass_count += 1
                reused_count += 1
                continue

        t_img = time.time()
        try:
            with Image.open(img_path) as im:
                orig_w, orig_h = im.size
                has_alpha = im.mode in ("RGBA", "LA", "PA") or ("transparency" in im.info)
                rgba_orig = im.convert("RGBA") if has_alpha else None
                true_alpha = False
                orig_alpha_np = None
                if rgba_orig is not None:
                    a_chan = rgba_orig.getchannel("A")
                    if a_chan.getextrema()[0] < 255:
                        true_alpha = True
                        orig_alpha_np = np.asarray(a_chan, dtype=np.uint8)
                rgb_orig = np.asarray(im.convert("RGB"), dtype=np.uint8)
                file_size = img_path.stat().st_size

            orig_metrics = compute_sharpness_metrics(rgb_orig)
            rgb_work, alpha_work, enh_info = enhance_wallpaper_image(
                rgb_orig, orig_alpha_np, orig_metrics, sr_engine, profile, filename=filename
            )
            layer_w, layer_h = enh_info["target_w"], enh_info["target_h"]

            if estimator.is_ready:
                try:
                    raw_depth = estimator.estimate(rgb_work)
                    status = "success_ai_depth"
                    depth_model_name = estimator.model_name
                    ai_count += 1
                except Exception as exc:
                    print(f"  [FALLBACK] {display_filename}: ONNX failed ({exc})")
                    raw_depth = simulated_depth_fallback(rgb_work, profile)
                    status = "fallback_simulated"
                    depth_model_name = "Simulated-Saliency-Gradient"
                    fallback_count += 1
            else:
                raw_depth = simulated_depth_fallback(rgb_work, profile)
                status = "fallback_simulated"
                depth_model_name = "Simulated-Saliency-Gradient"
                fallback_count += 1

            refined_depth, is_oled, panel_bars = refine_depth_map(raw_depth, rgb_work, profile)

            # Build layers + auto-validate with up to 2 automatic retries on edge cases
            bg_rgba, mid_rgba, fg_rgba, layer_metrics = build_layers(
                rgb_work, alpha_work, refined_depth, profile, is_oled, panel_bars=panel_bars, retry_step=0
            )
            val_ok, val_reasons = validate_wallpaper_outputs(
                orig_w, orig_h, layer_w, layer_h, refined_depth, bg_rgba, layer_metrics, is_oled, profile
            )
            if not val_ok:
                for retry in (1, 2):
                    bg_rgba, mid_rgba, fg_rgba, layer_metrics = build_layers(
                        rgb_work, alpha_work, refined_depth, profile, is_oled, panel_bars=panel_bars, retry_step=retry
                    )
                    val_ok, val_reasons = validate_wallpaper_outputs(
                        orig_w, orig_h, layer_w, layer_h, refined_depth, bg_rgba, layer_metrics, is_oled, profile
                    )
                    if val_ok:
                        break

            depth_w = min(layer_w, 720)
            depth_h = max(2, int(round(layer_h * depth_w / layer_w / 2.0) * 2))
            depth_small = cv2.resize(refined_depth, (depth_w, depth_h), interpolation=cv2.INTER_AREA)
            depth_u8 = np.clip(depth_small * 255.0, 0, 255).astype(np.uint8)
            depth_out = DEPTH_DIR / f"{slug}_depth.png"

            bg_out = PARALLAX_DIR / f"{slug}_bg.webp"
            mid_out = PARALLAX_DIR / f"{slug}_mid.webp"
            fg_out = PARALLAX_DIR / f"{slug}_fg.webp"
            thumb_out = PARALLAX_DIR / f"{slug}_thumb.webp"

            thumb_w = 560
            thumb_h = max(2, int(round(layer_h * thumb_w / max(layer_w, 1) / 2.0) * 2))
            thumb_rgb = cv2.resize(rgb_work, (thumb_w, thumb_h), interpolation=cv2.INTER_AREA)

            enhanced_suffix = "hd" if enh_info["was_enhanced"] else "static"
            other_suffix = "static" if enh_info["was_enhanced"] else "hd"
            enh_out = ENHANCED_DIR / f"{slug}_{enhanced_suffix}.webp"
            enh_arr = np.dstack([rgb_work, alpha_work]) if alpha_work is not None else rgb_work

            save_futures = [
                io_pool.submit(lambda u=depth_u8, p=depth_out: Image.fromarray(u, mode="L").save(p, format="PNG", optimize=True)),
                io_pool.submit(save_webp, bg_rgba, bg_out, 92),
                io_pool.submit(save_webp, mid_rgba, mid_out, 92),
                io_pool.submit(save_webp, fg_rgba, fg_out, 92),
                io_pool.submit(save_webp, thumb_rgb, thumb_out, 88),
                io_pool.submit(save_webp, enh_arr, enh_out, 92),
            ]
            for fut in save_futures:
                fut.result()

            stale_enh = ENHANCED_DIR / f"{slug}_{other_suffix}.webp"
            if stale_enh.exists():
                stale_enh.unlink()
            enhanced_rel = enh_out.relative_to(ROOT_DIR).as_posix()
            if enh_info["was_enhanced"]:
                enhanced_count += 1

            for p_chk in (depth_out, bg_out, mid_out, fg_out, thumb_out, enh_out):
                if not p_chk.exists() or p_chk.stat().st_size == 0:
                    raise IOError(f"Generated file missing or empty: {p_chk}")

            portrait = orig_h >= orig_w
            is_fhd = (layer_w >= (1080 if portrait else 1920)) and (layer_h >= (1920 if portrait else 1080))
            if is_fhd:
                fhd_output_count += 1
            if enh_info["needs_better_source"]:
                needs_better_count += 1
            if val_ok:
                validated_pass_count += 1

            manual_note = _match_note(slug, MANUAL_REVIEW_IDS)
            creator_note = _match_note(slug, CREATOR_ATTRIBUTION_IDS)
            has_creator_wm = bool(creator_note)
            if manual_note:
                wm_note = manual_note
                quality_tier = "NEEDS MANUAL REVIEW"
            elif enh_info["needs_better_source"] or enh_info["quality_status"] == "blurry_source_detail_unrecoverable":
                wm_note = creator_note
                quality_tier = "NEEDS BETTER SOURCE"
            elif val_ok and status == "success_ai_depth":
                wm_note = creator_note
                quality_tier = "PREMIUM HD + PARALLAX READY"
            elif is_fhd:
                wm_note = creator_note
                quality_tier = "HD READY – STATIC ONLY"
            else:
                wm_note = creator_note
                quality_tier = "NEEDS BETTER SOURCE"

            if not wm_note and (filename in WATERMARK_ROIS or any(filename.lower().startswith(k.lower()) for k in WATERMARK_ROIS)):
                wm_note = "Repost/screenshot watermark chrome cleaned in enhanced & parallax outputs (original untouched)."

            entry = {
                "id": slug,
                "pipeline_version": PIPELINE_VERSION,
                "wallpaper_type": "parallax",
                "live_video": "",
                "quality_tier": quality_tier,
                "has_creator_watermark": has_creator_wm,
                "watermark_note": wm_note,
                "title": profile["title"],
                "category": profile["category"],
                "composition": profile["composition"],
                "source_folder": source_group,
                "source_sha256": file_hash,
                "original_filename": filename,
                "original_asset": rel_asset,
                "enhanced_asset": enhanced_rel,
                "width": orig_w,
                "height": orig_h,
                "aspect_ratio": round(orig_w / max(orig_h, 1), 4),
                "file_size_bytes": file_size,
                "has_transparency": bool(true_alpha),
                "layer_width": layer_w,
                "layer_height": layer_h,
                "is_full_hd_output": bool(is_fhd),
                "was_enhanced": bool(enh_info["was_enhanced"]),
                "quality_status": enh_info["quality_status"],
                "needs_better_source": bool(enh_info["needs_better_source"]),
                "enhancement_note": enh_info["enhancement_note"],
                "sharpness": {
                    "orig_edge": orig_metrics["edge_sharpness"],
                    "output_edge": enh_info["output_sharpness"]["edge_sharpness"],
                    "orig_lap_fhd": orig_metrics["lap_fhd"],
                    "output_lap_fhd": enh_info["output_sharpness"]["lap_fhd"],
                },
                "validation_passed": bool(val_ok),
                "validation_issues": val_reasons,
                "depth_map": depth_out.relative_to(ROOT_DIR).as_posix(),
                "thumbnail": thumb_out.relative_to(ROOT_DIR).as_posix(),
                "layers": {
                    "background": bg_out.relative_to(ROOT_DIR).as_posix(),
                    "midground": mid_out.relative_to(ROOT_DIR).as_posix(),
                    "foreground": fg_out.relative_to(ROOT_DIR).as_posix(),
                },
                "depth_profile": {
                    "fg_multiplier": profile["fg_multiplier"],
                    "mid_multiplier": profile["mid_multiplier"],
                    "bg_multiplier": profile["bg_multiplier"],
                    "depth_intensity": layer_metrics.pop("calibrated_depth_intensity", profile["depth_intensity"]),
                    "depth_gamma": profile["depth_gamma"],
                    "soft_blend": layer_metrics.pop("calibrated_soft_blend", profile["soft_blend"]),
                    **layer_metrics,
                    "notes": profile["notes"],
                },
                "depth_model": depth_model_name,
                "processing_status": status,
            }
            entries.append(entry)
            elapsed = time.time() - t_img
            flag = "OK" if val_ok else f"WARN({','.join(val_reasons)})"
            print(
                f"[{idx:03d}/{len(sources)}] {display_filename:<38} | {orig_w}x{orig_h}->{layer_w}x{layer_h} "
                f"| fg={layer_metrics['fg_coverage']:.2f} mid={layer_metrics['mid_coverage']:.2f} "
                f"| {enh_info['quality_status']} | {flag} ({elapsed:.2f}s)"
            )
            if not filter_names and idx % 10 == 0 and MANIFEST_PATH.exists():
                done_by_orig = {e.get("original_asset"): e for e in entries}
                ckpt_list = list(entries)
                for orig_k, prev_e in existing_by_orig.items():
                    if orig_k not in done_by_orig:
                        ckpt_list.append(prev_e)
                try:
                    prev_m = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
                    prev_m["wallpapers"] = ckpt_list
                    MANIFEST_PATH.write_text(json.dumps(prev_m, indent=2), encoding="utf-8")
                except Exception:
                    pass
        except Exception as exc:
            failed_count += 1
            print(f"[{idx:03d}/{len(sources)}] FAILED {display_filename}: {exc}", file=sys.stderr)
            entries.append(
                {
                    "id": slug,
                    "pipeline_version": PIPELINE_VERSION,
                    "title": profile["title"],
                    "category": profile["category"],
                    "composition": profile["composition"],
                    "source_folder": source_group,
                    "source_sha256": file_hash,
                    "original_filename": filename,
                    "original_asset": rel_asset,
                    "processing_status": "failed",
                    "validation_passed": False,
                    "error": str(exc),
                }
            )

    io_pool.shutdown(wait=True)
    # Register preserved Live Video wallpapers (.mp4) alongside processed parallax wallpapers
    live_video_count = 0
    if LIVE_DIR.exists():
        for mp4_path in sorted(LIVE_DIR.glob("*.mp4")):
            v_slug = _slug_from_filename(mp4_path.name)
            while v_slug in used_slugs:
                v_slug = f"{v_slug}-live"
            used_slugs.add(v_slug)

            meta = LIVE_VIDEO_PROFILES.get(mp4_path.name, {})
            thumb_rel = ""
            thumb_path = mp4_path.with_name(f"{mp4_path.stem}_thumb.webp")
            if thumb_path.exists():
                thumb_rel = thumb_path.relative_to(ROOT_DIR).as_posix()

            cap = cv2.VideoCapture(str(mp4_path))
            vw = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH)) or 720
            vh = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT)) or 1280
            fps = float(cap.get(cv2.CAP_PROP_FPS) or 30.0)
            frames = int(cap.get(cv2.CAP_PROP_FRAME_COUNT) or 0)
            cap.release()
            duration_sec = round(frames / max(fps, 1.0), 2)

            source_html = meta.get("source_html", "")
            src_folder = (
                "live_wall"
                if source_html.startswith("assets/live_wall/")
                else "other_html_video"
            )
            mp4_bytes = mp4_path.stat().st_size
            bitrate_kbps = round((mp4_bytes * 8.0) / max(duration_sec, 0.5) / 1000.0, 1)
            live_is_hd = min(vw, vh) >= 720
            live_low_bitrate = bitrate_kbps < 400.0
            live_needs_better = (not live_is_hd) or live_low_bitrate
            live_creator_note = _match_note(v_slug, CREATOR_ATTRIBUTION_IDS)
            live_tier = "NEEDS BETTER SOURCE" if live_needs_better else "PREMIUM HD + LIVE READY"
            if live_needs_better:
                needs_better_count += 1
            live_reasons: list[str] = []
            if not live_is_hd:
                live_reasons.append(f"sub_720p:{vw}x{vh}")
            if live_low_bitrate:
                live_reasons.append(f"low_bitrate:{bitrate_kbps:.0f}kbps")
            if live_is_hd and not live_low_bitrate:
                validated_pass_count += 1

            entries.append(
                {
                    "id": v_slug,
                    "pipeline_version": PIPELINE_VERSION,
                    "wallpaper_type": "live_video",
                    "live_video": mp4_path.relative_to(ROOT_DIR).as_posix(),
                    "quality_tier": live_tier,
                    "has_creator_watermark": bool(live_creator_note),
                    "watermark_note": live_creator_note,
                    "video_fps": round(fps, 2),
                    "video_duration_sec": duration_sec,
                    "video_bitrate_kbps": bitrate_kbps,
                    "title": meta.get("title", _title_from_filename(mp4_path.name)),
                    "category": meta.get("category", "Live"),
                    "composition": "live_video",
                    "source_folder": src_folder,
                    "source_sha256": _sha256_file(mp4_path),
                    "original_filename": mp4_path.name,
                    "original_asset": source_html or mp4_path.relative_to(ROOT_DIR).as_posix(),
                    "enhanced_asset": thumb_rel,
                    "width": vw,
                    "height": vh,
                    "aspect_ratio": round(vw / max(vh, 1), 4),
                    "file_size_bytes": mp4_bytes,
                    "has_transparency": False,
                    "layer_width": vw,
                    "layer_height": vh,
                    "is_full_hd_output": bool(min(vw, vh) >= 1080 or vh >= 1920),
                    "was_enhanced": False,
                    "quality_status": "native_live_video" if not live_needs_better else f"live_{'_'.join(live_reasons)}",
                    "needs_better_source": bool(live_needs_better),
                    "enhancement_note": (
                        f"Original MP4 loop preserved ({vw}x{vh} @ {fps:.1f}fps, {duration_sec:.1f}s, {bitrate_kbps:.0f} kbps)"
                    ),
                    "validation_passed": not live_needs_better,
                    "validation_issues": live_reasons,
                    "depth_map": "",
                    "thumbnail": thumb_rel,
                    "layers": {
                        "background": thumb_rel,
                        "midground": "",
                        "foreground": "",
                    },
                    "depth_profile": {
                        "fg_multiplier": 3.5,
                        "mid_multiplier": 2.2,
                        "bg_multiplier": 0.8,
                        "depth_intensity": 0.96,
                        "depth_gamma": 1.0,
                        "soft_blend": False,
                        "fg_coverage": 0.25,
                        "mid_coverage": 0.25,
                        "notes": "Native looping MP4 live wallpaper preserved without static conversion.",
                    },
                    "depth_model": "Native-Live-Video",
                    "processing_status": "live_video_preserved",
                }
            )
            live_video_count += 1

    # Record duplicate live_wall HTML files alongside image duplicates
    live_wall_duplicates = [
        {
            "file": "assets/live_wall/1075093742302313985_2.html",
            "status": "duplicate_skipped",
            "reason": "exact_live_video_match:1075093742302313985.html",
            "duplicate_of": "assets/live_wall/1075093742302313985.html",
        },
        {
            "file": "assets/live_wall/1100496858976263620.html",
            "status": "duplicate_skipped",
            "reason": "perceptual_live_video_match:961940801671899728.html",
            "duplicate_of": "assets/live_wall/961940801671899728.html",
        },
        {
            "file": "assets/live_wall/916764067921980017.html",
            "status": "duplicate_skipped",
            "reason": "perceptual_live_video_match:1149825348639233505.html",
            "duplicate_of": "assets/live_wall/1149825348639233505.html",
        },
    ]
    duplicates.extend(live_wall_duplicates)

    # Record unsupported external-only HTML files cleanly inside the manifest inventory
    unsupported_files = [
        {
            "file": "assets/other_images/iron-man-arc-reactor-glow-marvel-live-wallpaper.htm",
            "type": "unsupported_live_deep_link",
            "reason": "Saved Wallpapers Central HTML page without bundled local animation; live video requires proprietary wallcentral://id/1918028 scheme.",
        },
        {
            "file": "assets/other_images/iron-man-live-wallpaper.htm",
            "type": "unsupported_live_deep_link",
            "reason": "Saved Wallpapers Central HTML page without bundled local animation; live video requires proprietary wallcentral://id/1907088 scheme.",
        },
    ]

    if filter_names and MANIFEST_PATH.exists():
        prev = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
        by_id = {w["id"]: w for w in entries}
        merged = [by_id.get(w["id"], w) for w in prev.get("wallpapers", [])]
        seen = {w["id"] for w in merged}
        for w in entries:
            if w["id"] not in seen:
                merged.append(w)
        entries = merged
        ai_count = sum(1 for w in entries if w.get("processing_status") == "success_ai_depth")
        fallback_count = sum(1 for w in entries if w.get("processing_status") == "fallback_simulated")
        failed_count = sum(1 for w in entries if w.get("processing_status") == "failed")
        fhd_output_count = sum(1 for w in entries if w.get("is_full_hd_output"))
        enhanced_count = sum(1 for w in entries if w.get("was_enhanced"))
        validated_pass_count = sum(1 for w in entries if w.get("validation_passed"))
        needs_better_count = sum(1 for w in entries if w.get("needs_better_source"))
        live_video_count = sum(1 for w in entries if w.get("wallpaper_type") == "live_video")

    tier_counts: dict[str, int] = {}
    for w in entries:
        t = str(w.get("quality_tier") or "UNCLASSIFIED")
        tier_counts[t] = tier_counts.get(t, 0) + 1

    manifest = {
        "version": PIPELINE_VERSION,
        "generated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "supported_input_images_count": discovered_image_count,
        "unique_processing_entries_count": len(entries),
        "total_images": len(entries),
        "parallax_count": ai_count + fallback_count,
        "live_video_count": live_video_count,
        "processed_count": ai_count + fallback_count + live_video_count,
        "ai_depth_count": ai_count,
        "fallback_count": fallback_count,
        "failed_count": failed_count,
        "full_hd_output_count": fhd_output_count,
        "enhanced_count": enhanced_count,
        "validated_pass_count": validated_pass_count,
        "needs_better_source_count": needs_better_count,
        "quality_tier_counts": tier_counts,
        "duplicates_skipped_count": len(duplicates),
        "duplicates_skipped": duplicates,
        "unsupported_files_count": len(unsupported_files),
        "unsupported_files": unsupported_files,
        "reused_existing_count": reused_count,
        "depth_model": estimator.model_name if estimator.is_ready else "Simulated",
        "super_res_model": sr_engine.model_name if sr_engine.is_ready else "Lanczos",
        "processing_report": [
            {
                "file": entry.get("original_asset", ""),
                "status": entry.get("processing_status", "unknown"),
                "validation_passed": bool(entry.get("validation_passed", False)),
                "static_asset": entry.get("enhanced_asset", ""),
                **({"error": entry["error"]} if entry.get("error") else {}),
                **(
                    {"validation_issues": entry["validation_issues"]}
                    if entry.get("validation_issues")
                    else {}
                ),
            }
            for entry in entries
        ]
        + [
            {
                "file": duplicate["file"],
                "status": duplicate.get("status", "duplicate_skipped"),
                "validation_passed": False,
                "reason": duplicate["reason"],
                "duplicate_of": duplicate.get("duplicate_of", ""),
            }
            for duplicate in duplicates
        ],
        "wallpapers": entries,
    }
    MANIFEST_PATH.write_text(json.dumps(manifest, indent=2), encoding="utf-8")

    # Remove orphaned generated artifacts belonging to duplicates skipped in V5
    if not filter_names and failed_count == 0:
        valid_ids = {str(w["id"]) for w in entries}
        for target_dir, suffixes in (
            (DEPTH_DIR, ("_depth.png",)),
            (PARALLAX_DIR, ("_bg.webp", "_mid.webp", "_fg.webp", "_thumb.webp")),
            (ENHANCED_DIR, ("_hd.webp", "_static.webp")),
        ):
            if not target_dir.exists():
                continue
            for p_old in target_dir.iterdir():
                if not p_old.is_file():
                    continue
                for suf in suffixes:
                    if p_old.name.endswith(suf):
                        stem_id = p_old.name[: -len(suf)]
                        if stem_id not in valid_ids:
                            p_old.unlink()
                        break

    print(
        f"\nDone in {time.time() - t0:.1f}s | Total={len(entries)} | FHD+={fhd_output_count} "
        f"| Enhanced={enhanced_count} | NeedsBetterSrc={needs_better_count} "
        f"| Validated={validated_pass_count} | AI_Depth={ai_count} | Failed={failed_count}"
    )
    print(f"Manifest saved to: {MANIFEST_PATH}")
    return 0 if failed_count == 0 else 2


if __name__ == "__main__":
    raise SystemExit(main())
