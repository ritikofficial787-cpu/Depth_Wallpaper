"""Synchronize `pubspec.yaml` asset entries between online-only release mode and
local-unpushed testing mode (before new wallpapers are pushed to GitHub CDN)."""

from __future__ import annotations

import argparse
import json
import subprocess
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parent.parent
MANIFEST_PATH = ROOT_DIR / "assets" / "manifest.json"
PUBSPEC_PATH = ROOT_DIR / "pubspec.yaml"

START_MARKER = "  # BEGIN DEPTH GENERATED ASSETS"
END_MARKER = "  # END DEPTH GENERATED ASSETS"


def _remote_tracked_assets() -> set[str]:
    try:
        out = subprocess.check_output(
            ["git", "ls-tree", "-r", "--name-only", "origin/main"],
            cwd=ROOT_DIR,
            text=True,
        )
        return set(out.splitlines())
    except Exception:
        return set()


def collect_unpushed_assets() -> list[str]:
    manifest = json.loads(MANIFEST_PATH.read_text(encoding="utf-8"))
    remote_tracked = _remote_tracked_assets()
    assets: set[str] = {"assets/manifest.json"}
    for entry in manifest.get("wallpapers", []):
        orig = str(entry.get("original_asset", ""))
        live_vid = str(entry.get("live_video", "") or "")
        is_unpushed_group = (
            orig.startswith("assets/other_images/")
            or orig.startswith("assets/extra_images/")
            or orig.startswith("assets/live_wall/")
            or live_vid.startswith("assets/live/")
        )
        for key in ("enhanced_asset", "thumbnail", "depth_map", "live_video"):
            val = str(entry.get(key, "") or "").strip()
            if val and (val not in remote_tracked or is_unpushed_group):
                assets.add(val)
        layers = entry.get("layers") or {}
        for lkey in ("background", "midground", "foreground"):
            val = str(layers.get(lkey, "") or "").strip()
            if val and (val not in remote_tracked or is_unpushed_group):
                assets.add(val)
    return [p for p in sorted(assets) if (ROOT_DIR / p).is_file()]


def update_pubspec(mode: str) -> int:
    text = PUBSPEC_PATH.read_text(encoding="utf-8")
    anchor = "  shaders:\n    - shaders/depth_warp.frag\n"
    if anchor not in text:
        anchor = "  shaders:\r\n    - shaders/depth_warp.frag\r\n"
    nl = "\r\n" if "\r\n" in text else "\n"

    if START_MARKER in text and END_MARKER in text:
        pre, rest = text.split(START_MARKER, 1)
        _, post = rest.split(END_MARKER, 1)
        cleaned = pre.rstrip("\r\n") + nl + post.lstrip("\r\n")
    else:
        cleaned = text

    if mode == "online":
        PUBSPEC_PATH.write_text(cleaned, encoding="utf-8", newline="")
        return 0

    asset_list = collect_unpushed_assets()
    block_lines = [
        "",
        START_MARKER,
        "  # Unpushed local manifest + 83 new other_images/live assets for immediate device testing.",
        "  assets:",
        *[f"    - {p}" for p in asset_list],
        END_MARKER,
        "",
    ]
    block = nl.join(block_lines)
    updated = cleaned.replace(anchor, anchor.rstrip("\r\n") + nl + block, 1)
    PUBSPEC_PATH.write_text(updated, encoding="utf-8", newline="")
    return len(asset_list)


def main() -> None:
    parser = argparse.ArgumentParser(description="Sync DEPTH pubspec assets mode")
    parser.add_argument(
        "--mode",
        choices=("unpushed", "online"),
        default="unpushed",
        help="Bundle manifest + unpushed assets for device testing, or online-only for slim release.",
    )
    args = parser.parse_args()
    count = update_pubspec(args.mode)
    print(f"pubspec.yaml synced mode={args.mode} bundled_assets={count}")


if __name__ == "__main__":
    main()
