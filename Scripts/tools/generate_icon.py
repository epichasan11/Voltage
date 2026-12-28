#!/usr/bin/env python3
"""Generate the Voltage app icon set (deterministic, procedural).

Usage: python3 Scripts/tools/generate_icon.py [output-dir]
Requires Pillow (only needed when regenerating assets, not for CI builds).
"""
import json
import math
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ACCENT = (215, 255, 63)
SIZES = [20, 29, 40, 58, 60, 76, 80, 87, 120, 152, 167, 180, 1024]

BOLT = [
    (0.575, 0.075),
    (0.225, 0.555),
    (0.450, 0.555),
    (0.375, 0.925),
    (0.785, 0.395),
    (0.550, 0.395),
    (0.660, 0.075),
]


def vertical_gradient(size, top, bottom):
    img = Image.new("RGB", (1, size))
    px = img.load()
    for y in range(size):
        t = y / max(1, size - 1)
        # smoothstep for a softer transition
        t = t * t * (3.0 - 2.0 * t)
        px[0, y] = tuple(round(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
    return img.resize((size, size), Image.Resampling.BICUBIC)


def radial_glow(size, center, radius, color, strength):
    small = 256
    img = Image.new("RGBA", (small, small), (0, 0, 0, 0))
    px = img.load()
    cx, cy = center
    for y in range(small):
        for x in range(small):
            dx = (x + 0.5) / small - cx
            dy = (y + 0.5) / small - cy
            d = math.sqrt(dx * dx + dy * dy) / radius
            if d >= 1.0:
                continue
            falloff = (1.0 - d) ** 2.2
            alpha = max(0, min(255, round(255 * strength * falloff)))
            px[x, y] = (color[0], color[1], color[2], alpha)
    return img.resize((size, size), Image.Resampling.BICUBIC)


def bolt_mask(size):
    scale = 4
    big = size * scale
    mask = Image.new("L", (big, big), 0)
    draw = ImageDraw.Draw(mask)
    points = [(round(x * big), round(y * big)) for x, y in BOLT]
    draw.polygon(points, fill=255)
    return mask.resize((size, size), Image.Resampling.LANCZOS)


def make_master():
    size = 2048
    base = vertical_gradient(size, (21, 27, 35), (5, 7, 10)).convert("RGBA")

    # Soft accent halo behind the bolt.
    halo = radial_glow(size, (0.50, 0.48), 0.56, ACCENT, 0.30)
    base = Image.alpha_composite(base, halo)

    # Subtle technical ring behind the bolt.
    ring = Image.new("RGBA", (size * 2, size * 2), (0, 0, 0, 0))
    ring_draw = ImageDraw.Draw(ring)
    margin = round(0.14 * size * 2)
    ring_draw.ellipse((margin, margin, size * 2 - margin, size * 2 - margin), outline=(255, 255, 255, 16), width=10)
    inner = round(0.23 * size * 2)
    ring_draw.ellipse((inner, inner, size * 2 - inner, size * 2 - inner), outline=(ACCENT[0], ACCENT[1], ACCENT[2], 18), width=6)
    ring = ring.resize((size, size), Image.Resampling.LANCZOS)
    base = Image.alpha_composite(base, ring)

    mask = bolt_mask(size)

    # Neon glow: blurred and slightly expanded copy of the bolt.
    glow_mask = mask.filter(ImageFilter.GaussianBlur(radius=size * 0.035))
    glow_mask = glow_mask.point(lambda value: min(255, round(value * 1.25)))
    glow = Image.new("RGBA", (size, size), ACCENT + (0,))
    glow.putalpha(glow_mask.point(lambda value: round(value * 0.62)))
    base = Image.alpha_composite(base, glow)

    # Bolt body with a lime vertical gradient.
    body_gradient = vertical_gradient(size, (238, 255, 140), (150, 214, 28)).convert("RGBA")
    body = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    body.paste(body_gradient, (0, 0), mask)
    base = Image.alpha_composite(base, body)

    # Crisp highlight on the edges and a soft dark edge for depth.
    edge_mask = mask.filter(ImageFilter.GaussianBlur(radius=1.5))
    edge = ImageChops.subtract(mask, edge_mask)
    edge_layer = Image.new("RGBA", (size, size), (60, 96, 8, 0))
    edge_layer.putalpha(edge.point(lambda value: round(value * 0.55)))
    base = Image.alpha_composite(base, edge_layer)

    # Slight vignette to keep the corners deep and the bolt prominent at 60 px.
    small = 128
    vsmall = Image.new("L", (small, small))
    vspx = vsmall.load()
    for y in range(small):
        for x in range(small):
            dx = (x + 0.5) / small - 0.5
            dy = (y + 0.5) / small - 0.5
            d = math.sqrt(dx * dx + dy * dy) / 0.72
            vspx[x, y] = max(0, min(255, round(150 * max(0.0, d - 0.45) ** 1.6)))
    vignette = vsmall.resize((size, size), Image.Resampling.BICUBIC)
    dark = Image.new("RGBA", (size, size), (0, 0, 0, 255))
    dark.putalpha(vignette)
    base = Image.alpha_composite(base, dark)
    return base.convert("RGB")


CONTENTS_IMAGES = [
    ("iphone", "2x", "20x20", 40),
    ("iphone", "3x", "20x20", 60),
    ("iphone", "2x", "29x29", 58),
    ("iphone", "3x", "29x29", 87),
    ("iphone", "2x", "40x40", 80),
    ("iphone", "3x", "40x40", 120),
    ("iphone", "2x", "60x60", 120),
    ("iphone", "3x", "60x60", 180),
    ("ipad", "1x", "20x20", 20),
    ("ipad", "2x", "20x20", 40),
    ("ipad", "1x", "29x29", 29),
    ("ipad", "2x", "29x29", 58),
    ("ipad", "1x", "40x40", 40),
    ("ipad", "2x", "40x40", 80),
    ("ipad", "1x", "76x76", 76),
    ("ipad", "2x", "76x76", 152),
    ("ipad", "2x", "83.5x83.5", 167),
    ("ios-marketing", "1x", "1024x1024", 1024),
]


def main():
    root = Path(__file__).resolve().parents[2]
    out_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "Resources" / "AppIcon.appiconset"
    out_dir.mkdir(parents=True, exist_ok=True)
    master = make_master().resize((1024, 1024), Image.Resampling.LANCZOS)
    for size in SIZES:
        img = master if size == 1024 else master.resize((size, size), Image.Resampling.LANCZOS)
        # A 64-colour palette keeps the asset set small while staying visually smooth.
        palette = img.quantize(colors=64, method=Image.Quantize.MEDIANCUT,
                               dither=Image.Dither.FLOYDSTEINBERG)
        palette.save(out_dir / f"icon-{size}.png", format="PNG", optimize=True)
    contents = {
        "images": [
            {
                "filename": f"icon-{pixels}.png",
                "idiom": idiom,
                "scale": scale,
                "size": points,
            }
            for idiom, scale, points, pixels in CONTENTS_IMAGES
        ],
        "info": {"author": "voltage", "version": 1},
    }
    (out_dir / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n", encoding="utf-8")
    print(f"Generated {len(SIZES)} icon sizes in {out_dir}")


if __name__ == "__main__":
    main()
