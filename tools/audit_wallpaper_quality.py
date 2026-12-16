"""Audit source and processed wallpaper assets without modifying any images."""

from __future__ import annotations

import argparse
import collections
import datetime as dt
import json
from pathlib import Path
from typing import Any

import cv2
import numpy as np
from PIL import Image

from process_wallpapers import (
    DEPTH_BASE_DIR,
    DEPTH_SMALL_DIR,
    MANIFEST_PATH,
    ROOT_DIR,
    SR_MODEL_PATH,
    _discover_unique_sources,
)

REPORT_PATH = ROOT_DIR / "assets" / "wallpaper_quality_report.json"


def _image_info(path: Path) -> dict[str, Any]:
    with Image.open(path) as image:
        image.load()
        width, height = image.size
        info: dict[str, Any] = {
            "width": width,
            "height": height,
            "mode": image.mode,
            "format": image.format,
        }
        if "A" in image.getbands():
            alpha = np.asarray(image.getchannel("A"), dtype=np.uint8)
            info["alpha_coverage"] = round(float(np.mean(alpha > 8)), 5)
        return info


def _inspect_outputs(entry: dict[str, Any]) -> dict[str, Any]:
    outputs: dict[str, Any] = {}
    paths = {
        "enhanced": entry.get("enhanced_asset", ""),
        "depth_map": entry.get("depth_map", ""),
        "thumbnail": entry.get("thumbnail", ""),
        **(entry.get("layers") or {}),
    }

    for kind, relative_path in paths.items():
        path = ROOT_DIR / relative_path if relative_path else None
        if path is None or not path.is_file() or path.stat().st_size == 0:
            outputs[kind] = {"path": relative_path, "status": "missing"}
            continue
        try:
            info = _image_info(path)
            info.update({"path": relative_path, "status": "decoded"})
            if kind == "depth_map":
                depth = cv2.imread(str(path), cv2.IMREAD_GRAYSCALE)
                if depth is None:
                    info["status"] = "decode_failed"
                else:
                    info["min"] = int(depth.min())
                    info["max"] = int(depth.max())
                    info["stddev"] = round(float(depth.std()), 3)
                    info["varies"] = bool(depth.max() > depth.min())
            outputs[kind] = info
        except (OSError, ValueError) as exc:
            outputs[kind] = {
                "path": relative_path,
                "status": "decode_failed",
                "error": str(exc),
            }
    return outputs


def _quality_status(entry: dict[str, Any] | None) -> str:
    if entry is None:
        return "duplicate_source_output_reused"
    return str(entry.get("quality_status", "not_reported"))


def _resolution_target(width: int, height: int) -> tuple[str, bool]:
    if height >= width:
        return "1080x1920", width >= 1080 and height >= 1920
    return "1920x1080", width >= 1920 and height >= 1080


def create_report(
    *,
    visual_review_status: str,
    flutter_render_status: str,
    native_test_status: str,
) -> dict[str, Any]:
    manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    entries = manifest.get("wallpapers", [])
    entries_by_source = {
        entry.get("original_asset"): entry
        for entry in entries
        if entry.get("original_asset")
    }
    sources, duplicates = _discover_unique_sources()
    unique_by_path = {
        path.relative_to(ROOT_DIR).as_posix(): (path, group, file_hash)
        for path, group, file_hash in sources
    }
    duplicate_by_path = {item["file"]: item for item in duplicates}
    report_rows: list[dict[str, Any]] = []
    missing_manifest_entries: list[str] = []

    for relative_path in sorted(
        set(unique_by_path) | set(duplicate_by_path), key=str.lower
    ):
        unique_source = unique_by_path.get(relative_path)
        duplicate = duplicate_by_path.get(relative_path)
        source_path = (
            unique_source[0] if unique_source else ROOT_DIR / relative_path
        )
        entry = entries_by_source.get(relative_path)
        duplicate_of = duplicate.get("duplicate_of", "") if duplicate else ""
        reused_entry = entries_by_source.get(duplicate_of) if duplicate else None
        visual_entry = entry or reused_entry

        try:
            original_info = _image_info(source_path)
            source_status = "decoded"
        except (OSError, ValueError) as exc:
            original_info = {"error": str(exc)}
            source_status = "decode_failed"

        row: dict[str, Any] = {
            "filename": relative_path,
            "wallpaper_type": (visual_entry or {}).get("wallpaper_type", "parallax"),
            "quality_tier": (
                (visual_entry or {}).get("quality_tier")
                or ("DUPLICATE_SKIPPED" if duplicate else "UNCLASSIFIED")
            ),
            "has_creator_watermark": bool((visual_entry or {}).get("has_creator_watermark", False)),
            "watermark_note": (visual_entry or {}).get("watermark_note", ""),
            "source_folder": (
                unique_source[1] if unique_source else "duplicate_source"
            ),
            "original_resolution": (
                f"{original_info['width']}x{original_info['height']}"
                if "width" in original_info
                else None
            ),
            "original_image": {"status": source_status, **original_info},
            "processing_status": (
                entry.get("processing_status", "not_reported")
                if entry
                else duplicate.get("status", "duplicate_skipped")
            ),
            "quality_status": _quality_status(visual_entry),
            "source_quality_limited": bool(
                (visual_entry or {}).get("needs_better_source", False)
            ),
            "sharpness_metrics": (visual_entry or {}).get("sharpness"),
            "depth_profile": (visual_entry or {}).get("depth_profile"),
            "automated_processing_validation": (
                "passed"
                if entry and entry.get("validation_passed") is True
                else "failed_or_not_run"
                if entry
                else "duplicate_reuses_processed_source"
            ),
            "distortion_validation": (
                "flutter_extreme_pose_movement_and_alpha_sanity_not_visual_certification"
                if flutter_render_status.startswith("passed")
                else "not_verified"
            ),
            "preview_test": flutter_render_status,
            "native_wallpaper_test": native_test_status,
            "visual_review": visual_review_status,
            "final_result": "requires_manual_device_visual_confirmation",
        }

        if unique_source:
            expected_hash = (entry or {}).get("source_sha256")
            row["source_content_hash_matches_manifest"] = (
                unique_source[2] == expected_hash
                if expected_hash
                else None
            )
            row["outputs"] = _inspect_outputs(entry or {})
            enhanced = row["outputs"].get("enhanced", {})
            if enhanced.get("width") and enhanced.get("height"):
                row["enhanced_resolution"] = (
                    f"{enhanced['width']}x{enhanced['height']}"
                )
                target, met = _resolution_target(
                    enhanced["width"], enhanced["height"]
                )
                row["minimum_output_resolution_target"] = target
                row["minimum_output_resolution_target_met"] = met
            else:
                row["enhanced_resolution"] = None
                row["minimum_output_resolution_target"] = None
                row["minimum_output_resolution_target_met"] = False
            if entry is None:
                missing_manifest_entries.append(relative_path)
            layer_integrity = all(
                row["outputs"].get(layer, {}).get("status") == "decoded"
                for layer in ("background", "midground", "foreground")
            )
            depth_info = row["outputs"].get("depth_map", {})
            static_integrity = row["outputs"].get("enhanced", {}).get("status") == "decoded"
            row["asset_integrity_validation"] = (
                "passed"
                if (
                    source_status == "decoded"
                    and static_integrity
                    and layer_integrity
                    and depth_info.get("status") == "decoded"
                    and depth_info.get("varies") is True
                    and row["outputs"].get("thumbnail", {}).get("status") == "decoded"
                )
                else "failed"
            )
            if (
                row["asset_integrity_validation"] == "passed"
                and entry
                and entry.get("validation_passed") is True
                and row["source_content_hash_matches_manifest"] is True
            ):
                row["final_result"] = (
                    "automated_asset_checks_passed_manual_visual_confirmation_required"
                )
            else:
                row["final_result"] = "failed_or_missing_validation"
        else:
            row["duplicate"] = {
                "reason": duplicate.get("reason"),
                "duplicate_of": duplicate_of,
                "shared_output_source": duplicate_of,
            }
            row["outputs"] = {
                "status": "not_generated_duplicate_skipped",
                "reuses_source": duplicate_of,
            }
            row["enhanced_resolution"] = (
                f"{reused_entry.get('layer_width')}x{reused_entry.get('layer_height')}"
                if reused_entry
                else None
            )
            if reused_entry:
                target, met = _resolution_target(
                    int(reused_entry.get("layer_width", 0)),
                    int(reused_entry.get("layer_height", 0)),
                )
                row["minimum_output_resolution_target"] = target
                row["minimum_output_resolution_target_met"] = met
            else:
                row["minimum_output_resolution_target"] = None
                row["minimum_output_resolution_target_met"] = False
        report_rows.append(row)

    # Also audit every live_video manifest entry + live HTML duplicates
    for entry in entries:
        if entry.get("wallpaper_type") != "live_video":
            continue
        live_rel = str(entry.get("live_video") or "")
        thumb_rel = str(entry.get("thumbnail") or "")
        live_path = ROOT_DIR / live_rel if live_rel else None
        thumb_path = ROOT_DIR / thumb_rel if thumb_rel else None
        live_ok = bool(live_path and live_path.is_file() and live_path.stat().st_size > 0)
        try:
            thumb_info = _image_info(thumb_path) if (thumb_path and thumb_path.is_file()) else {"status": "missing"}
            if "width" in thumb_info:
                thumb_info.update({"path": thumb_rel, "status": "decoded"})
        except (OSError, ValueError) as exc:
            thumb_info = {"path": thumb_rel, "status": "decode_failed", "error": str(exc)}
        vw, vh = int(entry.get("width", 0)), int(entry.get("height", 0))
        live_asset_ok = live_ok and thumb_info.get("status") == "decoded"
        report_rows.append(
            {
                "filename": entry.get("original_asset", live_rel),
                "wallpaper_type": "live_video",
                "quality_tier": entry.get("quality_tier", "UNCLASSIFIED"),
                "has_creator_watermark": bool(entry.get("has_creator_watermark", False)),
                "watermark_note": entry.get("watermark_note", ""),
                "source_folder": entry.get("source_folder", "live_wall"),
                "original_resolution": f"{vw}x{vh}" if vw and vh else None,
                "enhanced_resolution": f"{vw}x{vh}" if vw and vh else None,
                "minimum_output_resolution_target": "720x1280",
                "minimum_output_resolution_target_met": min(vw, vh) >= 720,
                "processing_status": entry.get("processing_status", "live_video_preserved"),
                "quality_status": entry.get("quality_status", "native_live_video"),
                "source_quality_limited": bool(entry.get("needs_better_source", False)),
                "automated_processing_validation": (
                    "passed" if entry.get("validation_passed") is True else "failed_or_needs_better_source"
                ),
                "validation_issues": entry.get("validation_issues", []),
                "asset_integrity_validation": "passed" if live_asset_ok else "failed",
                "outputs": {
                    "live_video": {
                        "path": live_rel,
                        "status": "present" if live_ok else "missing",
                        "size_bytes": live_path.stat().st_size if live_ok and live_path else 0,
                        "fps": entry.get("video_fps"),
                        "duration_sec": entry.get("video_duration_sec"),
                        "bitrate_kbps": entry.get("video_bitrate_kbps"),
                    },
                    "thumbnail": thumb_info,
                },
                "final_result": (
                    "live_video_hd_verified"
                    if live_asset_ok and entry.get("validation_passed") is True
                    else "live_video_needs_better_source"
                ),
            }
        )

    for dup in manifest.get("duplicates_skipped", []):
        f_rel = str(dup.get("file", ""))
        if f_rel.startswith("assets/live_wall/") or f_rel not in duplicate_by_path:
            if not any(r.get("filename") == f_rel for r in report_rows):
                report_rows.append(
                    {
                        "filename": f_rel,
                        "wallpaper_type": "live_video_duplicate",
                        "quality_tier": "DUPLICATE_SKIPPED",
                        "has_creator_watermark": False,
                        "watermark_note": "",
                        "source_folder": "duplicate_source",
                        "processing_status": dup.get("status", "duplicate_skipped"),
                        "quality_status": "duplicate_source_output_reused",
                        "source_quality_limited": False,
                        "automated_processing_validation": "duplicate_reuses_processed_source",
                        "duplicate": {
                            "reason": dup.get("reason"),
                            "duplicate_of": dup.get("duplicate_of", ""),
                            "shared_output_source": dup.get("duplicate_of", ""),
                        },
                        "final_result": "duplicate_skipped",
                    }
                )

    processing_counts = collections.Counter(
        row["processing_status"] for row in report_rows
    )
    quality_counts = collections.Counter(row["quality_status"] for row in report_rows)
    tier_counts = collections.Counter(
        entry.get("quality_tier", "UNCLASSIFIED") for entry in entries
    )
    depth_valid_count = sum(
        row.get("outputs", {}).get("depth_map", {}).get("status") == "decoded"
        and row.get("outputs", {}).get("depth_map", {}).get("varies") is True
        for row in report_rows
    )
    generated_layers_count = sum(
        all(
            row.get("outputs", {}).get(layer, {}).get("status") == "decoded"
            for layer in ("background", "midground", "foreground")
        )
        for row in report_rows
        if row["processing_status"] == "success_ai_depth"
        or row["processing_status"] == "fallback_simulated"
    )
    source_hash_matches = sum(
        row.get("source_content_hash_matches_manifest") is True
        for row in report_rows
    )

    base_weights = [
        DEPTH_BASE_DIR / "onnx" / "model.onnx",
        DEPTH_BASE_DIR / "model.onnx",
    ]
    small_weights = DEPTH_SMALL_DIR / "model.onnx"
    base_weights_available = any(path.is_file() for path in base_weights)
    summary = {
        "source_files_scanned": len(report_rows),
        "unique_processed_wallpapers": len(entries),
        "static_parallax_wallpapers": len(sources),
        "live_video_wallpapers": sum(1 for e in entries if e.get("wallpaper_type") == "live_video"),
        "duplicate_sources": len(manifest.get("duplicates_skipped", duplicates)),
        "unsupported_files_count": len(manifest.get("unsupported_files", [])),
        "manifest_entries_missing": missing_manifest_entries,
        "processing_status_counts": dict(processing_counts),
        "quality_status_counts": dict(quality_counts),
        "quality_tier_counts": dict(tier_counts),
        "watermarked_or_ui_items": sum(1 for e in entries if e.get("watermark_note")),
        "source_hash_matches": source_hash_matches,
        "depth_maps_decoded_and_nonconstant": depth_valid_count,
        "wallpapers_with_all_three_decodable_layers": generated_layers_count,
        "minimum_output_resolution_target_met": sum(
            row.get("minimum_output_resolution_target_met") is True
            for row in report_rows
        ),
        "minimum_output_resolution_target_not_met": sum(
            row.get("minimum_output_resolution_target_met") is False
            for row in report_rows
        ),
        "asset_integrity_passed": sum(
            row.get("asset_integrity_validation") == "passed" for row in report_rows
        ),
        "asset_integrity_failed_or_missing": sum(
            row.get("asset_integrity_validation") == "failed" for row in report_rows
        ),
        "source_hash_mismatches": sum(
            row.get("source_content_hash_matches_manifest") is False
            for row in report_rows
        ),
        "manual_visual_validation_required": True,
        "source_quality_limited": sum(
            row["source_quality_limited"] for row in report_rows
        ),
        "depth_model_in_manifest": manifest.get("depth_model"),
        "local_depth_model_weights": {
            "base": base_weights_available,
            "small": small_weights.is_file(),
            "super_resolution": SR_MODEL_PATH.is_file(),
        },
        "model_provenance_note": (
            "Manifest records Depth Anything V2 Base. "
            + (
                "Base weights are present locally, but their exact version/checksum "
                "is not recorded, so prior model provenance cannot be independently "
                "reproduced; existing validated maps were preserved."
                if base_weights_available
                else "Base weights are not present at the configured local model "
                "path, so prior model provenance cannot be independently "
                "reproduced; existing validated maps were preserved."
            )
        ),
        "visual_review_scope": (
            "Contact-sheet overview screening only; not a per-pixel mask or "
            "device-motion review."
        ),
        "flutter_render_test": flutter_render_status,
        "native_wallpaper_test": native_test_status,
        "acceptance_note": (
            "Automated asset and layer checks do not prove accurate object masks, "
            "seamless inpainting, distortion-free motion, or native device behavior."
        ),
    }
    return {
        "report_version": 1,
        "generated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "summary": summary,
        "wallpapers": report_rows,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--visual-review-status",
        default="not_reviewed",
        help="Human review scope recorded for this audit run.",
    )
    parser.add_argument(
        "--flutter-render-status",
        default="not_run",
        help="Result of the all-wallpaper Flutter layer render test.",
    )
    parser.add_argument(
        "--native-test-status",
        default="not_run_device_required",
        help="Native live-wallpaper device test result.",
    )
    args = parser.parse_args()
    report = create_report(
        visual_review_status=args.visual_review_status,
        flutter_render_status=args.flutter_render_status,
        native_test_status=args.native_test_status,
    )
    REPORT_PATH.write_text(json.dumps(report, indent=2), encoding="utf-8")
    print(json.dumps(report["summary"], indent=2))
    print(f"Report saved to: {REPORT_PATH}")
    return 0 if not report["summary"]["manifest_entries_missing"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
