#!/usr/bin/env python3
"""Generate exact 4-blade geometric shutter Piks iOS AppIcon (1024x1024) matching Android."""
import json
import pathlib
from PIL import Image, ImageDraw

ROOT = pathlib.Path(__file__).resolve().parent.parent
ASSETS_DIR = ROOT / "Piks" / "Resources" / "Assets.xcassets"
ICON_DIR = ASSETS_DIR / "AppIcon.appiconset"


def draw_rounded_blade(
    draw: ImageDraw.ImageDraw,
    x0: float,
    y0: float,
    x1: float,
    y1: float,
    radii: tuple[float, float, float, float],
    color: tuple[int, int, int, int],
) -> None:
    """Draw a rectangle with independent corner radii (tl, tr, br, bl)."""
    tl, tr, br, bl = radii
    # Draw base boxes + corner circles for crisp 4x supersampled rendering
    draw.rectangle([x0 + max(tl, bl), y0, x1 - max(tr, br), y1], fill=color)
    draw.rectangle([x0, y0 + max(tl, tr), x1, y1 - max(bl, br)], fill=color)
    # Fill inner gaps between different corner radii
    draw.rectangle([x0 + tl, y0, x0 + max(tl, bl), y0 + max(tl, tr)], fill=color)
    draw.rectangle([x1 - max(tr, br), y0, x1 - tr, y0 + max(tl, tr)], fill=color)
    draw.rectangle([x0 + bl, y1 - max(bl, br), x0 + max(tl, bl), y1], fill=color)
    draw.rectangle([x1 - max(tr, br), y1 - max(bl, br), x1 - br, y1], fill=color)

    if tl > 0:
        draw.pieslice([x0, y0, x0 + 2 * tl, y0 + 2 * tl], 180, 270, fill=color)
    if tr > 0:
        draw.pieslice([x1 - 2 * tr, y0, x1, y0 + 2 * tr], 270, 360, fill=color)
    if br > 0:
        draw.pieslice([x1 - 2 * br, y1 - 2 * br, x1, y1], 0, 90, fill=color)
    if bl > 0:
        draw.pieslice([x0, y1 - 2 * bl, x0 + 2 * bl, y1], 90, 180, fill=color)


def generate_icon(size: int = 1024) -> Image.Image:
    # 4x supersampling for razor-sharp antialiasing
    ss = 4
    dim = size * ss
    img = Image.new("RGBA", (dim, dim), (255, 255, 255, 255))
    draw = ImageDraw.Draw(img)

    # Coordinate transform matching Android's 512x512 viewport scaled neatly into iOS icon canvas
    # Safe margin ~14% per side -> scale = 0.72 of 1024
    scale = (dim / 512.0) * 0.78
    offset = (dim - 512.0 * scale) / 2.0

    def tx(v: float) -> float:
        return offset + v * scale

    def tr(v: float) -> float:
        return v * scale

    # Exact Android ic_launcher_foreground.xml blade coordinates & colors
    # Top blade: Material Coral Red #EA4335 (outer TL=36, others=16)
    draw_rounded_blade(
        draw, tx(40), tx(40), tx(316), tx(176),
        (tr(36), tr(16), tr(16), tr(16)),
        (0xEA, 0x43, 0x35, 255),
    )
    # Right blade: Material Amber #FBBC04 (outer TR=36, others=16)
    draw_rounded_blade(
        draw, tx(336), tx(40), tx(472), tx(316),
        (tr(16), tr(36), tr(16), tr(16)),
        (0xFB, 0xBC, 0x04, 255),
    )
    # Bottom blade: Material Emerald Green #34A853 (outer BR=36, others=16)
    draw_rounded_blade(
        draw, tx(196), tx(336), tx(472), tx(472),
        (tr(16), tr(16), tr(36), tr(16)),
        (0x34, 0xA8, 0x53, 255),
    )
    # Left blade: Signature Piks Material Blue #448AFF (outer BL=36, others=16)
    draw_rounded_blade(
        draw, tx(40), tx(196), tx(176), tx(472),
        (tr(16), tr(16), tr(16), tr(36)),
        (0x44, 0x8A, 0xFF, 255),
    )

    return img.resize((size, size), Image.Resampling.LANCZOS).convert("RGB")


def main() -> None:
    ICON_DIR.mkdir(parents=True, exist_ok=True)
    icon = generate_icon(1024)
    icon.save(ICON_DIR / "AppIcon.png", format="PNG")

    (ASSETS_DIR / "Contents.json").write_text(
        json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n",
        encoding="utf-8",
    )
    (ICON_DIR / "Contents.json").write_text(
        json.dumps(
            {
                "images": [
                    {
                        "filename": "AppIcon.png",
                        "idiom": "universal",
                        "platform": "ios",
                        "size": "1024x1024",
                    }
                ],
                "info": {"author": "xcode", "version": 1},
            },
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )
    print(f"Generated {ICON_DIR / 'AppIcon.png'}")


if __name__ == "__main__":
    main()
