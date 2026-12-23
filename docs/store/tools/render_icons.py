#!/usr/bin/env python3
"""Render every app icon and store graphic from the brand mark.

Source: docs/store/graphics/dewee-mark.svg, the unchanged logo of dewee-desktop-app
(packages/ui/src/assets/logo.svg). The mark is never redrawn: only its size, the background and,
for the tinted and monochrome icons, its colour change.

Needs headless Chrome or Chromium (set CHROME to its path) and Pillow with WebP.
Run from anywhere: python3 docs/store/tools/render_icons.py
"""
import json
import math
import os
import pathlib
import re
import shutil
import subprocess
import tempfile

from PIL import Image

ROOT = pathlib.Path(__file__).resolve().parents[3]
MARK = ROOT / "docs/store/graphics/dewee-mark.svg"
GRAPHICS = ROOT / "docs/store/graphics"
CATALOG = ROOT / "ios/Dewee/Resources/Assets.xcassets"
RES = ROOT / "android/app/src/main/res"
TOKENS = json.loads((ROOT / "shared/tokens/dewee-tokens.json").read_text())["color"]

# Background of the desktop and web app icons (apple-touch-icon.png, icon-maskable-512.png).
ICON_BACKGROUND = "#F7F6FC"
# The mark's body in its 240 x 200 view box: centre and width.
MARK_CENTER = (115.054, 96.644)
MARK_WIDTH = 197.606
# Share of the canvas the mark fills, measured on the official icons.
APP_ICON_SHARE = 0.645  # apple-touch-icon.png
ADAPTIVE_SHARE = 0.533  # icon-maskable-512.png; inside Android's 66 of 108 dp safe circle

BODY = ("M118 14 C 160 12 196 44 210 92 C 222 134 206 170 162 176 C 124 181 76 182 44 168 "
        "C 14 155 10 118 24 84 C 40 44 76 16 118 14 Z")
FACE = [((70, 98), (84, 110), (98, 98)), ((136, 98), (150, 110), (164, 98)), ((102, 124), (117, 140), (132, 124))]
FACE_STROKE = 5.5


def chrome() -> str:
    for name in (os.environ.get("CHROME"), "google-chrome", "chromium", "chromium-browser"):
        if name and shutil.which(name):
            return name
    raise SystemExit("Chrome or Chromium not found; set CHROME to its path")


def render(width: int, height: int, body: str) -> Image.Image:
    with tempfile.TemporaryDirectory() as tmp:
        page, shot = pathlib.Path(tmp, "page.html"), pathlib.Path(tmp, "shot.png")
        page.write_text(
            "<!doctype html><style>html,body{margin:0;background:transparent;overflow:hidden}"
            f"svg{{display:block}}</style>{body}", encoding="utf-8")
        subprocess.run(
            [chrome(), "--headless", "--no-sandbox", "--disable-gpu", "--hide-scrollbars",
             "--force-device-scale-factor=1", "--force-color-profile=srgb",
             "--default-background-color=00000000", f"--window-size={width},{height}",
             f"--screenshot={shot}", page.as_uri()],
            check=True, stderr=subprocess.DEVNULL, timeout=120)
        with Image.open(shot) as image:
            assert image.size == (width, height), image.size
            return image.convert("RGBA")


def mark_group(center: tuple, width: float, filter_id: str = "") -> str:
    svg = MARK.read_text(encoding="utf-8")
    inner = svg[svg.index(">") + 1:svg.rindex("</svg>")]
    scale = width / MARK_WIDTH
    attribute = f' filter="url(#{filter_id})"' if filter_id else ""
    return (f'<g{attribute}><g transform="translate({center[0]} {center[1]}) scale({scale}) '
            f'translate({-MARK_CENTER[0]} {-MARK_CENTER[1]})">{inner}</g></g>')


def square(size: int, share: float, background: str = "", filter_def: str = "") -> Image.Image:
    group = mark_group((size / 2, size / 2), size * share, "f" if filter_def else "")
    return render(size, size, f'<svg xmlns="http://www.w3.org/2000/svg" width="{size}" height="{size}">'
                              f"<defs>{filter_def}</defs>{background}{group}</svg>")


def fill(color: str) -> str:
    return f'<rect width="100%" height="100%" fill="{color}"/>'


def write_json(path: pathlib.Path, value: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")


def color_set(name: str, light: str, dark: str) -> None:
    def entry(value: str) -> dict:
        parts = {c: f"0x{value[i:i + 2]}" for c, i in (("red", 1), ("green", 3), ("blue", 5))}
        return {"color-space": "srgb", "components": {"alpha": "1.000", **parts}}

    write_json(CATALOG / f"{name}.colorset/Contents.json", {
        "colors": [
            {"color": entry(light), "idiom": "universal"},
            {"appearances": [{"appearance": "luminosity", "value": "dark"}], "color": entry(dark),
             "idiom": "universal"},
        ],
        "info": {"author": "xcode", "version": 1},
    })


def ios() -> None:
    icons = CATALOG / "AppIcon.appiconset"
    icons.mkdir(parents=True, exist_ok=True)
    square(1024, APP_ICON_SHARE, fill(ICON_BACKGROUND)).convert("RGB").save(icons / "AppIcon.png", optimize=True)
    # Transparent, so the system's own dark background shows through.
    square(1024, APP_ICON_SHARE).save(icons / "AppIcon-Dark.png", optimize=True)
    # Grayscale on a dark ground: the system maps brightness to the person's tint. The curve keeps the
    # blue half of the mark visible and its highlight dimmer than the face, which stays white.
    curve = "".join(f'<feFunc{c} type="table" tableValues="0.32 0.35 0.38 0.42 0.46 0.51 0.56 0.61 0.66 0.74 1"/>'
                    for c in "RGB")
    tint = ('<filter id="f" color-interpolation-filters="sRGB">'
            f'<feColorMatrix values="{"0.2 0.6 0.2 0 0 " * 3}0 0 0 1 0"/>'
            f"<feComponentTransfer>{curve}</feComponentTransfer></filter>"
            '<linearGradient id="ground" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#313131"/>'
            '<stop offset="1" stop-color="#141414"/></linearGradient>')
    square(1024, APP_ICON_SHARE, fill("url(#ground)"), tint).convert("L").convert("RGB").save(icons / "AppIcon-Tinted.png", optimize=True)

    def image(filename: str, appearance: str = "") -> dict:
        value = {"filename": filename, "idiom": "universal", "platform": "ios", "size": "1024x1024"}
        return {"appearances": [{"appearance": "luminosity", "value": appearance}], **value} if appearance else value

    write_json(icons / "Contents.json", {
        "images": [image("AppIcon.png"), image("AppIcon-Dark.png", "dark"), image("AppIcon-Tinted.png", "tinted")],
        "info": {"author": "xcode", "version": 1},
    })
    write_json(CATALOG / "Contents.json", {"info": {"author": "xcode", "version": 1}})
    color_set("AccentColor", TOKENS["light"]["accent"]["$value"], TOKENS["dark"]["accent"]["$value"])
    color_set("LaunchBackground", TOKENS["light"]["paper"]["$value"], TOKENS["dark"]["paper"]["$value"])


def face_outline(curve: tuple) -> str:
    """The outline of one round-capped face stroke, so the monochrome icon can cut it out."""
    (x0, y0), (x1, y1), (x2, y2) = curve
    radius, left, right = FACE_STROKE / 2, [], []
    for step in range(13):
        t = step / 12
        x = (1 - t) ** 2 * x0 + 2 * (1 - t) * t * x1 + t * t * x2
        y = (1 - t) ** 2 * y0 + 2 * (1 - t) * t * y1 + t * t * y2
        dx, dy = (1 - t) * (x1 - x0) + t * (x2 - x1), (1 - t) * (y1 - y0) + t * (y2 - y1)
        length = math.hypot(dx, dy)
        nx, ny = -dy / length * radius, dx / length * radius
        left.append(f"{x + nx:.2f},{y + ny:.2f}")
        right.append(f"{x - nx:.2f},{y - ny:.2f}")
    right.reverse()
    cap = f"A{radius},{radius} 0 0,0 "
    return f"M{left[0]}L{' '.join(left[1:])}{cap}{right[0]}L{' '.join(right[1:])}{cap}{left[0]}Z"


def android() -> None:
    background = fill(ICON_BACKGROUND)
    for density, scale in (("mdpi", 1), ("hdpi", 1.5), ("xhdpi", 2), ("xxhdpi", 3), ("xxxhdpi", 4)):
        folder = RES / f"mipmap-{density}"
        folder.mkdir(parents=True, exist_ok=True)
        square(int(108 * scale), ADAPTIVE_SHARE).save(
            folder / "ic_launcher_foreground.webp", lossless=True, quality=100, method=6)
        size = int(48 * scale)
        # Legacy launchers draw the bitmap as is, so it carries its own shape.
        for name, corner in (("ic_launcher", 0.22), ("ic_launcher_round", 0.5)):
            large = size * 4
            shape = f'<rect width="{large}" height="{large}" rx="{large * corner}" fill="{ICON_BACKGROUND}"/>'
            square(large, 0.72, shape).resize((size, size), Image.LANCZOS).save(
                folder / f"{name}.webp", lossless=True, quality=100, method=6)

    scale = 108 * ADAPTIVE_SHARE / MARK_WIDTH
    body = re.sub(r"\s+", " ", BODY)
    (RES / "drawable/ic_launcher_monochrome.xml").write_text(f"""<?xml version="1.0" encoding="utf-8"?>
<!-- The brand mark in one colour for themed icons; the face is cut out. Made by docs/store/tools/render_icons.py. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <group
        android:scaleX="{scale:.5f}"
        android:scaleY="{scale:.5f}"
        android:translateX="{54 - MARK_CENTER[0] * scale:.4f}"
        android:translateY="{54 - MARK_CENTER[1] * scale:.4f}">
        <path
            android:fillColor="#FF000000"
            android:fillType="evenOdd"
            android:pathData="{body}{''.join(face_outline(c) for c in FACE)}" />
    </group>
</vector>
""", encoding="utf-8")

    square(512, APP_ICON_SHARE, background).save(GRAPHICS / "play-icon-512.png", optimize=True)
    # Text-free, so one feature graphic serves every language.
    light = TOKENS["light"]
    feature = (
        '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="500"><defs>'
        f'<linearGradient id="ground" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="{light["surface"]["$value"]}"/>'
        f'<stop offset="1" stop-color="{light["accentSoft"]["$value"]}"/></linearGradient></defs>{fill("url(#ground)")}'
        f'{mark_group((512, 250), 330)}</svg>')
    render(1024, 500, feature).convert("RGB").save(GRAPHICS / "play-feature-1024x500.png", optimize=True)


if __name__ == "__main__":
    ios()
    android()
    print("Rendered the iOS catalog, the Android launcher icons and the Play graphics.")
