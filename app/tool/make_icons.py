"""Draws the VoxBar app icon (white sound bars on the olive accent) and
writes it for every platform: Android (legacy and adaptive), iOS, macOS,
Windows and Linux.

Usage (from app/): python3 tool/make_icons.py
Needs Pillow.
"""

import os

from PIL import Image, ImageDraw

ACCENT = (0x5B, 0x6F, 0x00, 255)
WHITE = (255, 255, 255, 255)
BARS = [0.30, 0.62, 0.92, 0.62, 0.30]  # heights, as part of the glyph box


def glyph(size, box, color=WHITE):
    """The sound bars, centred in a transparent square of [size]; [box] is
    the side of the square they fill."""
    s = 4  # supersampling
    img = Image.new("RGBA", (size * s, size * s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    n = len(BARS)
    bar_w = box * s / (n * 1.45)
    gap = (box * s - n * bar_w) / (n - 1)
    left = (size * s - box * s) / 2
    mid = size * s / 2
    for i, h in enumerate(BARS):
        x = left + i * (bar_w + gap)
        half = box * s * h / 2
        d.rounded_rectangle(
            [x, mid - half, x + bar_w, mid + half], radius=bar_w / 2, fill=color
        )
    return img.resize((size, size), Image.LANCZOS)


def icon(size, rounded=True, background=ACCENT):
    """A full icon: the bars on the accent, as a rounded or full square."""
    s = 4
    img = Image.new("RGBA", (size * s, size * s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    r = size * s * 0.225 if rounded else 0
    d.rounded_rectangle([0, 0, size * s - 1, size * s - 1], radius=r, fill=background)
    img = img.resize((size, size), Image.LANCZOS)
    img.alpha_composite(glyph(size, int(size * 0.56)))
    return img


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

    # Android: a legacy rounded icon and an adaptive one (foreground bars on
    # an accent background; the launcher crops the 108dp square).
    res = os.path.join(root, "android/app/src/main/res")
    for name, px in [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)]:
        icon(px).save(os.path.join(res, f"mipmap-{name}/ic_launcher.png"))
        fg = int(px * 108 / 48)
        glyph(fg, int(fg * 0.40)).save(
            os.path.join(res, f"mipmap-{name}/ic_launcher_foreground.png")
        )
    os.makedirs(os.path.join(res, "mipmap-anydpi-v26"), exist_ok=True)
    with open(os.path.join(res, "mipmap-anydpi-v26/ic_launcher.xml"), "w") as f:
        f.write(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
            '    <background android:drawable="@color/ic_launcher_background"/>\n'
            '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
            '    <monochrome android:drawable="@mipmap/ic_launcher_foreground"/>\n'
            "</adaptive-icon>\n"
        )
    with open(os.path.join(res, "values/ic_launcher_background.xml"), "w") as f:
        f.write(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            "<resources>\n"
            '    <color name="ic_launcher_background">#5B6F00</color>\n'
            "</resources>\n"
        )

    # iOS: square and opaque; the system rounds the corners.
    ios = os.path.join(root, "ios/Runner/Assets.xcassets/AppIcon.appiconset")
    for fname in os.listdir(ios):
        if not fname.endswith(".png"):
            continue
        # Icon-App-83.5x83.5@2x.png -> 83.5 * 2
        dims, scale = fname[len("Icon-App-"):-len(".png")].split("@")
        px = round(float(dims.split("x")[0]) * int(scale[:-1]))
        icon(px, rounded=False).convert("RGB").save(os.path.join(ios, fname))

    # macOS: the rounded square inset in a transparent canvas, as Apple's
    # icons are (824 of 1024).
    mac = os.path.join(root, "macos/Runner/Assets.xcassets/AppIcon.appiconset")
    for px in [16, 32, 64, 128, 256, 512, 1024]:
        inner = round(px * 824 / 1024)
        canvas = Image.new("RGBA", (px, px), (0, 0, 0, 0))
        canvas.alpha_composite(icon(inner), ((px - inner) // 2, (px - inner) // 2))
        canvas.save(os.path.join(mac, f"app_icon_{px}.png"))

    # Windows: one .ico with the usual sizes.
    big = icon(256)
    big.save(
        os.path.join(root, "windows/runner/resources/app_icon.ico"),
        sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)],
    )

    # Linux: the window icon, and the one the .desktop entry installs.
    icon(512).save(os.path.join(root, "linux/packaging/com.voxbar.voxbar.png"))


if __name__ == "__main__":
    main()
