"""Generate the original DEPTH master and Android adaptive icon artwork."""

from __future__ import annotations

from pathlib import Path

import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "assets" / "app_icon"
SIZE = 1024
SCALE = 2
WORK = SIZE * SCALE


def _hex(value: str) -> tuple[int, int, int]:
    value = value.lstrip("#")
    return tuple(int(value[index : index + 2], 16) for index in (0, 2, 4))


def _gradient(
    size: tuple[int, int], stops: tuple[tuple[float, str], ...]
) -> Image.Image:
    width, height = size
    x = np.linspace(0.0, 1.0, width, dtype=np.float32)[None, :]
    y = np.linspace(0.0, 1.0, height, dtype=np.float32)[:, None]
    position = np.clip(x * 0.72 + y * 0.28, 0.0, 1.0)
    colors = np.empty((height, width, 3), dtype=np.uint8)
    stop_positions = np.array([point for point, _ in stops], dtype=np.float32)
    for channel in range(3):
        stop_values = np.array(
            [_hex(color)[channel] for _, color in stops], dtype=np.float32
        )
        colors[:, :, channel] = np.interp(
            position, stop_positions, stop_values
        ).astype(np.uint8)
    return Image.fromarray(colors, "RGB")


def _glow(
    image: Image.Image,
    center: tuple[float, float],
    color: str,
    radius: float,
    strength: float,
) -> Image.Image:
    pixels = np.asarray(image, dtype=np.float32).copy()
    height, width = pixels.shape[:2]
    y, x = np.ogrid[:height, :width]
    cx, cy = center[0] * width, center[1] * height
    distance = ((x - cx) ** 2 + (y - cy) ** 2) / (2 * radius**2)
    alpha = (np.exp(-distance) * strength).astype(np.float32)[:, :, None]
    tint = np.array(_hex(color), dtype=np.float32)
    pixels = pixels * (1.0 - alpha) + tint * alpha
    return Image.fromarray(np.clip(pixels, 0, 255).astype(np.uint8), "RGB")


def _background() -> Image.Image:
    image = _gradient(
        (WORK, WORK),
        (
            (0.0, "#050817"),
            (0.52, "#091127"),
            (1.0, "#11102B"),
        ),
    )
    image = _glow(image, (0.31, 0.27), "#075B9E", WORK * 0.28, 0.48)
    image = _glow(image, (0.76, 0.72), "#4A237D", WORK * 0.31, 0.4)
    image = _glow(image, (0.52, 0.49), "#101E4A", WORK * 0.3, 0.23)
    return image.convert("RGBA")


def _cubic(
    start: tuple[float, float],
    control1: tuple[float, float],
    control2: tuple[float, float],
    end: tuple[float, float],
    steps: int = 36,
) -> list[tuple[float, float]]:
    points = []
    for index in range(steps + 1):
        t = index / steps
        u = 1.0 - t
        x = (
            u**3 * start[0]
            + 3 * u**2 * t * control1[0]
            + 3 * u * t**2 * control2[0]
            + t**3 * end[0]
        )
        y = (
            u**3 * start[1]
            + 3 * u**2 * t * control1[1]
            + 3 * u * t**2 * control2[1]
            + t**3 * end[1]
        )
        points.append((x, y))
    return points


OUTER = (
    [(270, 264), (454, 264)]
    + _cubic((454, 264), (634, 264), (754, 370), (754, 512))[1:]
    + _cubic((754, 512), (754, 654), (634, 760), (454, 760))[1:]
    + [(270, 760)]
)
INNER = (
    [(402, 394), (456, 394)]
    + _cubic((456, 394), (568, 394), (630, 443), (630, 512))[1:]
    + _cubic((630, 512), (630, 581), (568, 630), (456, 630))[1:]
    + [(402, 630)]
)


def _transform(
    points: list[tuple[float, float]],
    scale: float,
    offset: tuple[float, float],
) -> list[tuple[int, int]]:
    return [
        (
            round(((x - SIZE / 2) * scale + SIZE / 2 + offset[0]) * SCALE),
            round(((y - SIZE / 2) * scale + SIZE / 2 + offset[1]) * SCALE),
        )
        for x, y in points
    ]


def _shape_mask(
    scale: float, offset: tuple[float, float], *, aperture: bool = False
) -> Image.Image:
    mask = Image.new("L", (WORK, WORK), 0)
    draw = ImageDraw.Draw(mask)
    draw.polygon(
        _transform(INNER if aperture else OUTER, scale, offset), fill=255
    )
    if not aperture:
        draw.polygon(_transform(INNER, scale, offset), fill=0)
    return mask


def _clipped_layer(
    mask: Image.Image, stops: tuple[tuple[float, str], ...]
) -> Image.Image:
    layer = _gradient((WORK, WORK), stops).convert("RGBA")
    layer.putalpha(mask)
    return layer


def _outline_layer(
    scale: float, offset: tuple[float, float], color: tuple[int, int, int, int]
) -> Image.Image:
    layer = Image.new("RGBA", (WORK, WORK), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    width = 2 * SCALE
    draw.line(
        _transform(OUTER + [OUTER[0]], scale, offset),
        fill=color,
        width=width,
        joint="curve",
    )
    draw.line(
        _transform(INNER + [INNER[0]], scale, offset),
        fill=color,
        width=max(2, SCALE),
        joint="curve",
    )
    return layer


def _surface_lighting(scale: float) -> Image.Image:
    mask = _shape_mask(scale, (0, 0))
    y = np.linspace(0.0, 1.0, WORK, dtype=np.float32)[:, None]
    highlight_alpha = np.broadcast_to(
        np.exp(-((y - 0.22) / 0.28) ** 2) * 31.0, (WORK, WORK)
    ).astype(np.uint8)
    shade_alpha = np.broadcast_to(
        np.clip((y - 0.58) / 0.35, 0.0, 1.0) * 24.0, (WORK, WORK)
    ).astype(np.uint8)
    highlight = Image.new("RGBA", (WORK, WORK), (206, 244, 255, 0))
    highlight.putalpha(
        ImageChops.multiply(Image.fromarray(highlight_alpha, "L"), mask)
    )
    shade = Image.new("RGBA", (WORK, WORK), (9, 7, 42, 0))
    shade.putalpha(ImageChops.multiply(Image.fromarray(shade_alpha, "L"), mask))
    highlight.alpha_composite(shade)
    return highlight


def _portal_content() -> Image.Image:
    mask = _shape_mask(1.0, (0, 0), aperture=True)
    layer = _gradient(
        (WORK, WORK),
        ((0.0, "#07152E"), (0.52, "#0A1740"), (1.0, "#16133D")),
    ).convert("RGBA")
    layer = _glow(layer.convert("RGB"), (0.5, 0.48), "#117FC1", WORK * 0.12, 0.27).convert(
        "RGBA"
    )
    layer.putalpha(mask)

    planes = Image.new("RGBA", (WORK, WORK), (0, 0, 0, 0))
    draw = ImageDraw.Draw(planes)
    def p(value: float) -> int:
        return round(value * SCALE)

    draw.polygon(
        [(p(451), p(448)), (p(514), p(427)), (p(584), p(461)), (p(520), p(482))],
        fill=(32, 132, 235, 62),
    )
    draw.polygon(
        [(p(454), p(548)), (p(519), p(526)), (p(582), p(553)), (p(518), p(577))],
        fill=(77, 52, 164, 64),
    )
    draw.line(
        [(p(441), p(512)), (p(584), p(512))],
        fill=(89, 205, 255, 112),
        width=2 * SCALE,
    )
    draw.line(
        [(p(477), p(489)), (p(548), p(489))],
        fill=(154, 120, 255, 95),
        width=SCALE,
    )
    planes.putalpha(ImageChops.multiply(planes.getchannel("A"), mask))
    layer.alpha_composite(planes)
    return layer


def _mark(scale: float) -> Image.Image:
    layer = Image.new("RGBA", (WORK, WORK), (0, 0, 0, 0))

    shadow = _shape_mask(scale, (22, 31))
    shadow = shadow.filter(ImageFilter.GaussianBlur(17 * SCALE))
    shadow_layer = Image.new("RGBA", (WORK, WORK), (0, 0, 0, 0))
    shadow_layer.putalpha(shadow.point(lambda value: round(value * 0.46)))
    layer.alpha_composite(shadow_layer)

    portal = _portal_content()
    if scale != 1.0:
        portal = portal.resize((round(WORK * scale), round(WORK * scale)), Image.Resampling.LANCZOS)
        fitted = Image.new("RGBA", (WORK, WORK), (0, 0, 0, 0))
        fitted.alpha_composite(portal, (round((WORK - portal.width) / 2), round((WORK - portal.height) / 2)))
        portal = fitted
    layer.alpha_composite(portal)

    for offset, colors in (
        ((26, 28), ((0.0, "#734DFF"), (0.52, "#3426C9"), (1.0, "#8A48EE"))),
        ((13, 14), ((0.0, "#3CAEFF"), (0.5, "#385FE8"), (1.0, "#7651F4"))),
        ((0, 0), ((0.0, "#5DE7FF"), (0.43, "#3288FF"), (1.0, "#9964FF"))),
    ):
        layer.alpha_composite(
            _clipped_layer(_shape_mask(scale, offset), colors)
        )

    layer.alpha_composite(_surface_lighting(scale))
    layer.alpha_composite(
        _outline_layer(scale, (0, 0), (219, 246, 255, 145))
    )
    layer.alpha_composite(
        _outline_layer(scale, (0, 0), (43, 109, 245, 90))
    )
    return layer


def _master_frame(image: Image.Image) -> Image.Image:
    outer = Image.new("L", (WORK, WORK), 0)
    inner = Image.new("L", (WORK, WORK), 0)
    outer_draw = ImageDraw.Draw(outer)
    inner_draw = ImageDraw.Draw(inner)
    outer_draw.rounded_rectangle(
        (34 * SCALE, 34 * SCALE, 990 * SCALE, 990 * SCALE),
        radius=194 * SCALE,
        fill=255,
    )
    inner_draw.rounded_rectangle(
        (42 * SCALE, 42 * SCALE, 982 * SCALE, 982 * SCALE),
        radius=187 * SCALE,
        fill=255,
    )
    border = ImageChops.subtract(outer, inner)
    glow = border.filter(ImageFilter.GaussianBlur(11 * SCALE))
    glow_layer = Image.new("RGBA", (WORK, WORK), (50, 124, 255, 0))
    glow_layer.putalpha(glow.point(lambda value: round(value * 0.35)))
    image.alpha_composite(glow_layer)

    edge = _gradient(
        (WORK, WORK),
        ((0.0, "#75E9FF"), (0.48, "#398BFF"), (1.0, "#A16CFF")),
    ).convert("RGBA")
    edge.putalpha(border)
    image.alpha_composite(edge)

    detail = Image.new("RGBA", (WORK, WORK), (0, 0, 0, 0))
    draw = ImageDraw.Draw(detail)
    draw.rounded_rectangle(
        (49 * SCALE, 49 * SCALE, 975 * SCALE, 975 * SCALE),
        radius=180 * SCALE,
        outline=(221, 241, 255, 92),
        width=1 * SCALE,
    )
    image.alpha_composite(detail)
    return image


def main() -> None:
    OUTPUT.mkdir(parents=True, exist_ok=True)
    background = _background()
    master = background.copy()
    master = _glow(master.convert("RGB"), (0.51, 0.5), "#145BB1", WORK * 0.2, 0.19).convert(
        "RGBA"
    )
    master.alpha_composite(_mark(1.0))
    master = _master_frame(master)

    foreground = _mark(1.30)
    background.resize((SIZE, SIZE), Image.Resampling.LANCZOS).save(
        OUTPUT / "depth_icon_background.png", optimize=True
    )
    foreground.resize((SIZE, SIZE), Image.Resampling.LANCZOS).save(
        OUTPUT / "depth_icon_foreground.png", optimize=True
    )
    master.resize((SIZE, SIZE), Image.Resampling.LANCZOS).convert("RGB").save(
        OUTPUT / "depth_icon.png", optimize=True
    )
    print(f"Generated master and adaptive artwork in {OUTPUT}")


if __name__ == "__main__":
    main()
