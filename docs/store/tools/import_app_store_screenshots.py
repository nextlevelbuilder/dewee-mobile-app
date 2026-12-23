#!/usr/bin/env python3
"""Copy the App Store screenshots that CI took into the repository, as RGB PNG without alpha.

Needs Pillow. Pixels are never scaled or changed.
Run from anywhere: python3 docs/store/tools/import_app_store_screenshots.py <unpacked ios-screens artifact>
"""
import pathlib
import sys

from PIL import Image

TARGET = pathlib.Path(__file__).resolve().parents[1] / "screenshots/app-store"
LOCALES = {"en": "en-US", "vi": "vi"}

source = pathlib.Path(sys.argv[1])
for device in ("iphone-6.9", "ipad-13"):
    for language, locale in LOCALES.items():
        shots = sorted((source / f"store-{device}-{language}").glob("*.png"))
        if not shots:
            sys.exit(f"no pictures in {source / f'store-{device}-{language}'}")
        folder = TARGET / locale / device
        folder.mkdir(parents=True, exist_ok=True)
        for old in folder.glob("*.png"):
            old.unlink()
        for shot in shots:
            image = Image.open(shot)
            if image.mode == "RGBA" and image.getextrema()[3] != (255, 255):
                sys.exit(f"{shot}: has transparent pixels")
            image.convert("RGB").save(folder / shot.name, optimize=True)
            print(folder.relative_to(TARGET) / shot.name, image.size)
