"""Crop and frame the TaskFlow screenshots used by the user manual."""

from pathlib import Path

from PIL import Image, ImageOps

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "docs" / "screenshots-manual"
DST = SRC / "processed"
DST.mkdir(parents=True, exist_ok=True)

# left, top, right, bottom in the 1260 x 2800 screenshots.
SPECS = {
    "01_home.png": (0, 140, 1260, 2576),
    "02_profile.png": (0, 140, 1260, 2576),
    "03_notif_off.png": (0, 140, 1260, 2200),
    "08_sys_granted.png": (0, 140, 1260, 1550),
    "10_notif_sources.png": (0, 140, 1260, 2400),
    "13_inbox_one.png": (0, 140, 1260, 1900),
    "15_convert_sheet.png": (0, 240, 1260, 2800),
    "16_ai_models_empty.png": (0, 140, 1260, 850),
    "23_model_loaded.png": (0, 140, 1260, 860),
    "24_assistant.png": (0, 140, 1260, 2576),
    "26_quick_add_recognized.png": (0, 240, 1260, 1820),
    "36_list_scrolled.png": (0, 140, 1260, 2600),
    "33_calendar_day13.png": (0, 140, 1260, 2600),
    "39_ai_takeover.png": (0, 1760, 1260, 2800),
}

BORDER = "#D1D5DB"
PAD = 14
MAX_WIDTH = 1000

for name, box in SPECS.items():
    source = SRC / name
    if not source.exists():
        raise SystemExit(f"missing screenshot: {source}")
    image = Image.open(source).convert("RGB")
    image = image.crop(box)
    image = ImageOps.expand(image, border=2, fill=BORDER)
    image = ImageOps.expand(image, border=PAD, fill="white")
    if image.width > MAX_WIDTH:
        height = round(image.height * MAX_WIDTH / image.width)
        image = image.resize((MAX_WIDTH, height), Image.LANCZOS)
    target = DST / name
    image.save(target, optimize=True)
    print(f"{target.name}: {image.width}x{image.height}")

print(f"saved to {DST}")
