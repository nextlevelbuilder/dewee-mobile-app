#!/usr/bin/env python3
"""Check the store listing, graphics and iOS privacy manifest in this repository.

Limits are the stores' published ones (sources in docs/store/README.md). Needs only Python 3.
Run from anywhere: python3 docs/store/tools/check_store_files.py
"""
import json
import pathlib
import plistlib
import re
import struct
import sys
import unicodedata

ROOT = pathlib.Path(__file__).resolve().parents[3]
STORE = ROOT / "docs/store"
# file -> (limit, unit, minimum)
LIMITS = {
    "app-store": {
        "name.txt": (30, "characters", 2),
        "subtitle.txt": (30, "characters", 1),
        "promotional_text.txt": (170, "characters", 1),
        "description.txt": (4000, "characters", 1),
        "keywords.txt": (100, "bytes", 1),
    },
    "google-play": {
        "title.txt": (30, "characters", 1),
        "short_description.txt": (80, "characters", 1),
        "full_description.txt": (4000, "characters", 1),
    },
}
LOCALES = ("en-US", "vi")
# Features the app does not have, and wording the stores refuse in metadata.
CLAIMS = re.compile(
    r"\b(push|notif\w*|voice|calls?|rooms?|offline|free|best|top|new|sale|coming soon|"
    r"thông báo|giọng nói|cuộc gọi|phòng|ngoại tuyến|miễn phí|tốt nhất|hàng đầu|sắp ra mắt)\b|#1", re.I)
CREDENTIALS = re.compile(r"[\w.+-]+@[\w-]+\.\w+|password\s*[:=]|mật khẩu\s*[:=]", re.I)
# Apple's required-reason API categories and the Swift symbols that reach them.
REQUIRED_REASON = {
    "NSPrivacyAccessedAPICategoryUserDefaults": r"\bUserDefaults\b|@AppStorage\b|@SceneStorage\b",
    "NSPrivacyAccessedAPICategoryFileTimestamp":
        r"\b(creationDate|modificationDate|contentModificationDateKey|creationDateKey|fileModificationDate|"
        r"getattrlist\w*|f?stat|fstatat|lstat|attributesOfItem)\b",
    "NSPrivacyAccessedAPICategorySystemBootTime": r"\b(systemUptime|mach_absolute_time)\b",
    "NSPrivacyAccessedAPICategoryDiskSpace":
        r"\b(volumeAvailableCapacity\w*|volumeTotalCapacity\w*|systemFreeSize|systemSize|f?statv?fs)\b",
    "NSPrivacyAccessedAPICategoryActiveKeyboards": r"\bactiveInputModes\b",
}
# Play: 4 to 8 for each device, so that the listing may be recommended and appear for tablets.
PLAY_SHOTS = {"phone": (1080, 1920), "tablet-7": (1440, 2560), "tablet-10": (2560, 1440)}
problems: list = []
rows: list = []


def check(condition: bool, message: str) -> None:
    if not condition:
        problems.append(message)


def read(path: pathlib.Path) -> str:
    if not path.is_file():
        problems.append(f"{path.relative_to(ROOT)}: missing")
        return ""
    return path.read_text(encoding="utf-8").rstrip("\n")


def size_of(text: str, unit: str) -> int:
    return len(text.encode("utf-8")) if unit == "bytes" else len(text)


def listing() -> None:
    for store, files in LIMITS.items():
        for locale in LOCALES:
            folder = STORE / "listing" / store / locale
            for name, (limit, unit, minimum) in files.items():
                text, label = read(folder / name), f"{store}/{locale}/{name}"
                size = size_of(text, unit)
                rows.append(f"{label:48} {size:5} / {limit} {unit}")
                check(minimum <= size <= limit, f"{label}: {size} {unit}, allowed {minimum} to {limit}")
                check(text == unicodedata.normalize("NFC", text), f"{label}: not in composed Unicode form")
                found = CLAIMS.search(text)
                check(not found, f"{label}: claim or wording to avoid: {found.group(0) if found else ''}")
                check(not CREDENTIALS.search(text), f"{label}: looks like an address or a credential")
                if store == "app-store":
                    check(not re.search(r"\b(android|google)\b", text, re.I), f"{label}: names another platform")
            if store == "app-store":
                words = read(folder / "keywords.txt").split(",")
                check(len({w.casefold() for w in words}) == len(words), f"{store}/{locale}: repeated keyword")
                for word in words:
                    check(len(word) > 2 and word == word.strip(), f"{store}/{locale}: keyword '{word}' too short or padded")
                    check("dewee" not in word.casefold(), f"{store}/{locale}: keyword repeats the app name")
    notes = read(STORE / "review-notes.txt")
    size = size_of(notes, "bytes")
    rows.append(f"{'review-notes.txt':48} {size:5} / 4000 bytes")
    check(0 < size <= 4000, f"review-notes.txt: {size} bytes, allowed 4000")
    check(not CREDENTIALS.search(notes), "review-notes.txt: looks like an address or a credential")


def png(path: pathlib.Path, size: tuple, alpha: bool, max_bytes: int = 0) -> None:
    label = path.relative_to(ROOT)
    if not path.is_file():
        problems.append(f"{label}: missing")
        return
    data = path.read_bytes()
    width, height, depth, color = struct.unpack(">IIBB", data[16:26])
    has_alpha = color in (4, 6)
    name = str(label).removeprefix("docs/store/") if STORE in path.parents else path.name
    rows.append(f"{name:48} {width} x {height}, {'alpha' if has_alpha else 'opaque'}, {len(data)} bytes")
    check(data[:8] == b"\x89PNG\r\n\x1a\n" and (width, height) == size and depth == 8, f"{label}: not an 8-bit {size} PNG")
    check(has_alpha == alpha, f"{label}: alpha channel should be {'present' if alpha else 'absent'}")
    check(not max_bytes or len(data) <= max_bytes, f"{label}: larger than {max_bytes} bytes")


def graphics() -> None:
    catalog = ROOT / "ios/Dewee/Resources/Assets.xcassets/AppIcon.appiconset"
    named = {i["filename"] for i in json.loads(read(catalog / "Contents.json") or '{"images": []}')["images"]}
    check(named == {"AppIcon.png", "AppIcon-Dark.png", "AppIcon-Tinted.png"}, f"AppIcon set names {sorted(named)}")
    png(catalog / "AppIcon.png", (1024, 1024), alpha=False)
    png(catalog / "AppIcon-Dark.png", (1024, 1024), alpha=True)
    png(catalog / "AppIcon-Tinted.png", (1024, 1024), alpha=False)
    png(STORE / "graphics/play-icon-512.png", (512, 512), alpha=True, max_bytes=1024 * 1024)
    png(STORE / "graphics/play-feature-1024x500.png", (1024, 500), alpha=False, max_bytes=15 * 1024 * 1024)


def screenshots() -> None:
    root = STORE / "screenshots/play"
    expected = {f"{locale}/{device}" for locale in LOCALES for device in PLAY_SHOTS}
    found = {str(p.parent.relative_to(root)) for p in root.rglob("*") if p.is_file()}
    check(found <= expected, f"screenshots/play: files in unexpected folders {sorted(found - expected)}")
    for device, size in PLAY_SHOTS.items():
        names = {}
        for locale in LOCALES:
            shots = sorted(p for p in (root / locale / device).glob("*") if p.is_file())
            names[locale] = [p.name for p in shots]
            check(4 <= len(shots) <= 8, f"screenshots/play/{locale}/{device}: {len(shots)} files, Play takes 4 to 8")
            for shot in shots:
                png(shot, size, alpha=False, max_bytes=8 * 1024 * 1024)
        check(len({tuple(n) for n in names.values()}) == 1, f"screenshots/play: {device} shots differ between languages")


def privacy_manifest() -> None:
    path = ROOT / "ios/Dewee/Resources/PrivacyInfo.xcprivacy"
    manifest = plistlib.loads(path.read_bytes())
    check(manifest["NSPrivacyTracking"] is False and manifest["NSPrivacyTrackingDomains"] == [], "manifest declares tracking")
    for entry in manifest["NSPrivacyCollectedDataTypes"]:
        check(entry["NSPrivacyCollectedDataTypeTracking"] is False, "manifest declares tracking for a data type")
    declared = {e["NSPrivacyAccessedAPIType"] for e in manifest["NSPrivacyAccessedAPITypes"]}
    used = set()
    sources = [p for p in (ROOT / "ios").rglob("*.swift")
               if not any(part.endswith("Tests") or part.startswith(".") for part in p.relative_to(ROOT).parts)]
    for source in sources:
        code = re.sub(r"//[^\n]*", "", source.read_text(encoding="utf-8"))
        for category, pattern in REQUIRED_REASON.items():
            if re.search(pattern, code):
                used.add(category)
    rows.append(f"{'required-reason APIs':48} {len(sources)} Swift files use {', '.join(sorted(used)) or 'none'}")
    for category in sorted(used - declared):
        problems.append(f"PrivacyInfo.xcprivacy: {category} is used in the source but not declared")
    for category in sorted(declared - used):
        problems.append(f"PrivacyInfo.xcprivacy: {category} is declared but not used in the source")


# App Store: 1 to 10 for each device in one of the sizes Apple takes upright; this listing uses 4 to 6.
APP_STORE_SHOTS = {
    "iphone-6.9": ((1320, 2868), (1290, 2796), (1260, 2736)),
    "ipad-13": ((2064, 2752), (2048, 2732)),
}


def png_chunks(data: bytes) -> set:
    names, at = set(), 8
    while at + 8 <= len(data):
        length, name = struct.unpack(">I4s", data[at:at + 8])
        names.add(name.decode("ascii", "replace"))
        at += length + 12
    return names


def app_store_screenshots() -> None:
    root = STORE / "screenshots/app-store"
    expected = {f"{locale}/{device}" for locale in LOCALES for device in APP_STORE_SHOTS}
    found = {str(p.parent.relative_to(root)) for p in root.rglob("*") if p.is_file()}
    check(found <= expected, f"screenshots/app-store: files in unexpected folders {sorted(found - expected)}")
    for device, sizes in APP_STORE_SHOTS.items():
        names, used = {}, set()
        for locale in LOCALES:
            folder = f"screenshots/app-store/{locale}/{device}"
            shots = sorted(p for p in (STORE / folder).glob("*") if p.is_file())
            names[locale] = [p.name for p in shots]
            check(4 <= len(shots) <= 6, f"{folder}: {len(shots)} files, expected 4 to 6")
            for shot in shots:
                label, data = f"{folder}/{shot.name}", shot.read_bytes()
                if data[:8] != b"\x89PNG\r\n\x1a\n" or len(data) < 33:
                    problems.append(f"{label}: not a PNG")
                    continue
                width, height, depth, color = struct.unpack(">IIBB", data[16:26])
                used.add((width, height))
                rows.append(f"{label.removeprefix('screenshots/'):48} {width} x {height}, {len(data)} bytes")
                check((width, height) in sizes, f"{label}: {width} x {height} is not a size Apple takes for {device}")
                check(depth == 8 and color == 2, f"{label}: not 8-bit RGB without alpha")
                check("tRNS" not in png_chunks(data), f"{label}: has a transparent color")
        check(len(used) <= 1, f"screenshots/app-store: {device} shots have different sizes")
        check(len({tuple(n) for n in names.values()}) == 1, f"screenshots/app-store: {device} shots differ between languages")


listing()
graphics()
screenshots()
privacy_manifest()
app_store_screenshots()
print("\n".join(rows))
if problems:
    print("\n" + "\n".join(f"error: {p}" for p in problems), file=sys.stderr)
    sys.exit(1)
print("\nAll store files are within the published limits.")
