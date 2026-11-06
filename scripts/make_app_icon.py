#!/usr/bin/env python3
"""Draws the Smart Teleprompter app icon and writes the full iOS AppIcon set.

The mark is prompt lines on a dark blue gradient: read lines dim,
the current line amber, and a red record dot. It has no text.

Run from the repo root:  python3 scripts/make_app_icon.py
"""
import json
import os
import sys

from PIL import Image, ImageDraw

MASTER = 1024
SS = 4  # supersample factor for smooth edges
OUT = os.path.join("SmartTeleprompter", "Assets.xcassets", "AppIcon.appiconset")


def lerp(a, b, t):
    return tuple(round(x + (y - x) * t) for x, y in zip(a, b))


def draw_master():
    n = MASTER * SS
    img = Image.new("RGB", (n, n))
    top, bottom = (31, 48, 86), (8, 12, 26)
    px = ImageDraw.Draw(img)
    for y in range(n):
        px.line([(0, y), (n, y)], fill=lerp(top, bottom, y / (n - 1)))

    d = ImageDraw.Draw(img, "RGBA")
    s = lambda v: round(v * SS)  # noqa: E731

    # Prompt lines: read (dim), current (amber), upcoming (light).
    left, bar = 268, 58
    rows = [
        (318, 380, (120, 136, 170, 150)),
        (418, 300, (120, 136, 170, 150)),
        (518, 488, (255, 181, 71, 255)),
        (618, 420, (235, 240, 250, 225)),
        (718, 260, (235, 240, 250, 150)),
    ]
    for y, width, color in rows:
        d.rounded_rectangle([s(left), s(y), s(left + width), s(y + bar)], radius=s(bar / 2), fill=color)

    # Record dot.
    r, cx, cy = 34, 772, 272
    d.ellipse([s(cx - r), s(cy - r), s(cx + r), s(cy + r)], fill=(255, 59, 48, 255))

    return img.resize((MASTER, MASTER), Image.LANCZOS)


# (idiom, size in points, scale) — the full set Xcode accepts for an iPhone + iPad app.
SLOTS = [
    ("iphone", 20, 2), ("iphone", 20, 3),
    ("iphone", 29, 2), ("iphone", 29, 3),
    ("iphone", 40, 2), ("iphone", 40, 3),
    ("iphone", 60, 2), ("iphone", 60, 3),
    ("ipad", 20, 1), ("ipad", 20, 2),
    ("ipad", 29, 1), ("ipad", 29, 2),
    ("ipad", 40, 1), ("ipad", 40, 2),
    ("ipad", 76, 1), ("ipad", 76, 2),
    ("ipad", 83.5, 2),
    ("ios-marketing", 1024, 1),
]


def fmt(points):
    return f"{points:g}"


def main():
    os.makedirs(OUT, exist_ok=True)
    master = draw_master()
    images, written = [], {}
    for idiom, points, scale in SLOTS:
        pixels = round(points * scale)
        name = f"AppIcon-{pixels}.png"
        if name not in written:
            icon = master if pixels == MASTER else master.resize((pixels, pixels), Image.LANCZOS)
            icon.convert("RGB").save(os.path.join(OUT, name), optimize=True)
            written[name] = pixels
        images.append({
            "filename": name,
            "idiom": idiom,
            "scale": f"{scale}x",
            "size": f"{fmt(points)}x{fmt(points)}",
        })
    contents = {"images": images, "info": {"author": "xcode", "version": 1}}
    with open(os.path.join(OUT, "Contents.json"), "w") as f:
        json.dump(contents, f, indent=2)
        f.write("\n")
    root = os.path.dirname(os.path.dirname(OUT))
    with open(os.path.join(root, "Contents.json"), "w") as f:
        json.dump({"info": {"author": "xcode", "version": 1}}, f, indent=2)
        f.write("\n")
    print(f"wrote {len(written)} PNGs and {len(images)} slots to {OUT}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
