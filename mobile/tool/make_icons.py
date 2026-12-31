"""Draws the NAFAR mark (gold ring and N on emerald) in every size Android and iPhone need.

Run from mobile/:  python tool/make_icons.py      (needs Pillow and numpy)
Change the drawing here, never the generated PNG files.
"""
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
FONT = str(ROOT / "assets/fonts/Cormorant-Bold.ttf")
EMERALD, EMERALD_LIGHT = (7, 59, 50), (13, 84, 71)
GOLD, GOLD_LIGHT = (201, 164, 92), (240, 218, 168)
S = 2048  # drawing size, reduced afterwards for clean edges


def mark_mask(ring: float) -> Image.Image:
    """Ring and letter as a mask; `ring` is the outer diameter as a share of the canvas."""
    m = Image.new("L", (S, S), 0)
    d = ImageDraw.Draw(m)
    r = S * ring / 2
    d.ellipse((S / 2 - r, S / 2 - r, S / 2 + r, S / 2 + r), outline=255, width=round(r * 0.062))
    font = ImageFont.truetype(FONT, round(r * 1.32))
    stroke = round(r * 0.018)  # a little weight, so that the thin strokes survive at 20 px
    x0, y0, x1, y1 = d.textbbox((0, 0), "N", font=font, stroke_width=stroke)
    d.text((S / 2 - (x0 + x1) / 2, S / 2 - (y0 + y1) / 2), "N", font=font, fill=255, stroke_width=stroke, stroke_fill=255)
    return m


def blend(a, b, t):
    t = t[..., None]
    return Image.fromarray((np.array(a) * (1 - t) + np.array(b) * t).round().astype("uint8"), "RGB")


YY, XX = np.mgrid[0:S, 0:S] / S
GOLD_FILL = blend(GOLD_LIGHT, GOLD, np.clip((XX + YY) / 1.5 - 0.15, 0, 1))
BACK = blend(EMERALD_LIGHT, EMERALD, np.clip(np.hypot(XX - 0.5, YY - 0.36) / 0.62, 0, 1))


def transparent(ring: float) -> Image.Image:
    im = GOLD_FILL.convert("RGBA")
    im.putalpha(mark_mask(ring))
    return im


def full(ring: float) -> Image.Image:
    im = BACK.copy()
    im.paste(GOLD_FILL, (0, 0), mark_mask(ring))
    return im


def save(im: Image.Image, path: Path, px: int) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    im.resize((px, px), Image.LANCZOS).save(path, optimize=True)


def main() -> None:
    icon = full(0.72)
    res = ROOT / "android/app/src/main/res"
    # Adaptive layers are 108 dp of which only the middle 66 dp is always visible.
    front, splash = transparent(0.53), transparent(0.98)
    mono = Image.new("RGBA", (S, S), (255, 255, 255, 0))
    mono.putalpha(mark_mask(0.53))
    round_mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(round_mask).rounded_rectangle((S * 0.04, S * 0.04, S * 0.96, S * 0.96), S * 0.2, fill=255)
    legacy = icon.convert("RGBA")
    legacy.putalpha(round_mask)
    for name, k in {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}.items():
        save(legacy, res / f"mipmap-{name}/ic_launcher.png", round(48 * k))
        save(BACK, res / f"mipmap-{name}/ic_launcher_background.png", round(108 * k))
        save(front, res / f"mipmap-{name}/ic_launcher_foreground.png", round(108 * k))
        save(mono, res / f"mipmap-{name}/ic_launcher_monochrome.png", round(108 * k))
        save(splash, res / f"drawable-{name}/launch_mark.png", round(132 * k))
        # Android 12+ : a 288 dp picture of which the middle circle of 192 dp is shown.
        save(transparent(0.46), res / f"drawable-{name}/splash_icon.png", round(288 * k))
    assets = ROOT / "ios/Runner/Assets.xcassets"
    for e in json.loads((assets / "AppIcon.appiconset/Contents.json").read_text())["images"]:
        px = round(float(e["size"].split("x")[0]) * int(e["scale"][0]))
        save(icon, assets / "AppIcon.appiconset" / e["filename"], px)  # opaque: Apple refuses transparency
    for k, suffix in ((1, ""), (2, "@2x"), (3, "@3x")):
        save(splash, assets / f"LaunchImage.imageset/LaunchImage{suffix}.png", 132 * k)
    save(icon, ROOT / "store/icon-1024.png", 1024)
    save(icon, ROOT / "store/icon-512.png", 512)


if __name__ == "__main__":
    main()
