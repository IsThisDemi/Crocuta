#!/usr/bin/env python3
"""Generates the app icon for iOS and macOS.

The mark is a C made of spots, like a halftone print: Crocuta is
the genus of the spotted hyena, and the spots are enough to say so without
drawing the animal. Three rings of spots along the same radii, large
on the back of the C and ever smaller toward the tips.

It's drawn here, in code, and not imported from an image: so it's
exact at every size and is tweaked by changing a number.

The two platforms want different things from the same drawing, and it's a
difference that gets forgotten:

  - iOS wants a full square to the edge and applies its own mask.
  - macOS wants the squircle already cut out, inside a transparent margin.
  - Windows a .ico with several sizes, with the same shape as the Mac.

  - Android wants two things: the legacy PNGs (mipmap-*/ic_launcher) and
    the adaptive icon, background and spots on two separate layers: the launcher
    crops it to a circle, teardrop or square and moves it with the finger. The
    spots sit in the central 72dp of the layer's 108, which is the part
    that no mask cuts; and there's the monochrome layer, for Android 13's
    themed icons.

  - iOS 26 and macOS 26 want an Icon Composer document (.icon): the
    layered drawing, to which the system adds Liquid Glass — reflections,
    refraction, the dark, tinted and clear variants. The PNGs stay
    for earlier systems.

    python3 tool/make_icons.py
"""

import json
import math
import os
import shutil

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

SS = 4  # supersampling, reduced at the end for clean edges

# Background: the dark tawny brown of the hyena's coat, lighter at the top,
# like the light coming from above on system icons; at the bottom it drops
# almost to black, like the app. The spots ivory and not white: pure
# white on that background vibrates, ivory settles.
TOP = (96, 50, 20)
BOTTOM = (28, 14, 8)
SPOT = (244, 232, 210)

# Radii of the three rings, as fractions of the side.
RINGS = (0.335, 0.255, 0.175)
# How many spots per ring, all on the same radii: it's the alignment
# that makes the halftone read instead of a cloud of dots.
RAYS = 13
# Half-opening of the C, toward the right.
GAP = math.radians(58)
# The C weighs all on the left: the geometric center would look off-center,
# so the drawing is shifted right to the optical center.
SHIFT = 0.055
# Radius of the spots: on the back and at the tips, as fractions of the side. The
# smaller ones don't go below a size that is still visible at 29px.
SPOT_MAX = 0.038
SPOT_MIN = 0.013


def spots(n=1.0):
    """The C's spots, as (x, y, radius), on a side [n] long."""
    out = []
    cx, cy = n * (0.5 + SHIFT), n * 0.5
    for ring, r in enumerate(RINGS):
        radius = r * n
        # The inner rings have smaller spots: the halftone
        # lightens toward the inside of the C.
        weight = 1 - ring / len(RINGS) * 0.55
        for k in range(RAYS):
            a = GAP + (2 * math.pi - 2 * GAP) * k / (RAYS - 1)
            # 1 on the back of the C, 0 at the tips.
            back = math.cos((a - math.pi) / (math.pi - GAP) * math.pi / 2)
            s = (SPOT_MIN + (SPOT_MAX - SPOT_MIN) * back**1.1 * weight) * n
            out.append((cx + radius * math.cos(a), cy - radius * math.sin(a), s))
    return out


def _lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def build(size):
    """The drawing as a full square, to the edge."""
    n = size * SS
    img = Image.new("RGB", (n, n))
    d = ImageDraw.Draw(img)
    for y in range(n):
        d.line([(0, y), (n, y)], fill=_lerp(TOP, BOTTOM, y / n))

    for x, y, s in spots(n):
        d.ellipse([x - s, y - s, x + s, y + s], fill=SPOT)

    return img.resize((size, size), Image.LANCZOS).convert("RGBA")


def rounded(img, radius_ratio=0.2237):
    """macOS wants the squircle already cut out; iOS does it itself."""
    size = img.size[0]
    mask = Image.new("L", (size * SS, size * SS), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        [0, 0, size * SS - 1, size * SS - 1],
        radius=size * SS * radius_ratio,
        fill=255,
    )
    out = img.copy()
    out.putalpha(mask.resize((size, size), Image.LANCZOS))
    return out


def macos_icon(size):
    """macOS's grid: the shape sits within ~82% of the canvas."""
    content = round(size * 0.82)
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    art = rounded(build(content))
    off = (size - content) // 2
    canvas.paste(art, (off, off), art)
    return canvas


# The second layer of spots, under the ivory: larger, shifted
# down right and a warm amber. With the glass on top, each spot becomes
# an ivory lens resting on a colored shadow — the depth that the
# flat drawing didn't have.
UNDER = (232, 146, 84)
UNDER_SCALE = 1.16
UNDER_OFFSET = 0.013  # as a fraction of the side, down and to the right


def _svg(circles, color, scale=1.0, offset=0.0):
    n = 1024
    body = "".join(
        f'<circle cx="{(x + offset) * n:.2f}" cy="{(y + offset) * n:.2f}" '
        f'r="{r * scale * n:.2f}"/>'
        for x, y, r in circles
    )
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{n}" height="{n}" '
        f'viewBox="0 0 {n} {n}"><g fill="rgb{color}">{body}</g></svg>'
    )


def _color(rgb):
    return "srgb:" + ",".join(f"{c / 255:.5f}" for c in rgb) + ",1.00000"


def icon_document(path):
    """The Icon Composer document: background and two layers of spots.

    The glass is added by the system, layer by layer: here we only say what
    sits above what. The spots as SVG, so they stay exact at every size.
    """
    if os.path.exists(path):
        shutil.rmtree(path)
    assets = os.path.join(path, "Assets")
    os.makedirs(assets)
    circles = spots()
    with open(os.path.join(assets, "under.svg"), "w") as f:
        f.write(_svg(circles, UNDER, UNDER_SCALE, UNDER_OFFSET))
    with open(os.path.join(assets, "spots.svg"), "w") as f:
        f.write(_svg(circles, SPOT))
    doc = {
        "fill": {"linear-gradient": [_color(TOP), _color(BOTTOM)]},
        "groups": [
            {
                "name": "Spots",
                "layers": [
                    {"name": "spots", "image-name": "spots.svg", "glass": True},
                ],
                "shadow": {"kind": "layer-color", "opacity": 0.5},
                "translucency": {"enabled": True, "value": 0.25},
                "specular": True,
            },
            {
                "name": "Under",
                "layers": [
                    {"name": "under", "image-name": "under.svg", "glass": True},
                ],
                "shadow": {"kind": "neutral", "opacity": 0.35},
                "translucency": {"enabled": True, "value": 0.45},
            },
        ],
        "supported-platforms": {"squares": "shared"},
    }
    with open(os.path.join(path, "icon.json"), "w") as f:
        json.dump(doc, f, indent=2)


ANDROID_DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}


def android_foreground(size, color):
    """The spots alone, on a transparent background, in the central 72/108."""
    n = size * SS
    img = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    inner = n * 72 / 108
    off = (n - inner) / 2
    for x, y, r in spots(inner):
        d.ellipse([off + x - r, off + y - r, off + x + r, off + y + r], fill=color)
    return img.resize((size, size), Image.LANCZOS)


def android_icons():
    res = os.path.join(ROOT, "android/app/src/main/res")
    for name, k in ANDROID_DENSITIES.items():
        folder = os.path.join(res, f"mipmap-{name}")
        os.makedirs(folder, exist_ok=True)
        # The legacy PNGs, for launchers without adaptive icons: the
        # same rounded shape as the Mac.
        macos_icon(round(48 * k)).save(os.path.join(folder, "ic_launcher.png"))
        android_foreground(round(108 * k), SPOT + (255,)).save(
            os.path.join(folder, "ic_launcher_foreground.png")
        )
        android_foreground(round(108 * k), (255, 255, 255, 255)).save(
            os.path.join(folder, "ic_launcher_monochrome.png")
        )
        print("android", name)

    hexc = lambda c: "#FF%02X%02X%02X" % c
    drawable = os.path.join(res, "drawable")
    os.makedirs(drawable, exist_ok=True)
    with open(os.path.join(drawable, "ic_launcher_background.xml"), "w") as f:
        f.write(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            "<!-- The icon's background: the same gradient as tools/make_icons.py. -->\n"
            '<shape xmlns:android="http://schemas.android.com/apk/res/android">\n'
            f'    <gradient android:angle="270" android:startColor="{hexc(TOP)}"\n'
            f'        android:endColor="{hexc(BOTTOM)}" />\n'
            "</shape>\n"
        )
    anydpi = os.path.join(res, "mipmap-anydpi-v26")
    os.makedirs(anydpi, exist_ok=True)
    with open(os.path.join(anydpi, "ic_launcher.xml"), "w") as f:
        f.write(
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
            '    <background android:drawable="@drawable/ic_launcher_background" />\n'
            '    <foreground android:drawable="@mipmap/ic_launcher_foreground" />\n'
            '    <monochrome android:drawable="@mipmap/ic_launcher_monochrome" />\n'
            "</adaptive-icon>\n"
        )
    print("android adaptive")


def linux_icon():
    """Linux: a PNG for the window and for the .desktop file, with the
    rounded shape of Windows (here too no system mask)."""
    folder = os.path.join(ROOT, "linux/runner/resources")
    os.makedirs(folder, exist_ok=True)
    macos_icon(512).save(os.path.join(folder, "crocuta.png"))
    print("linux crocuta.png")


def main():
    master = build(1024)
    os.makedirs(os.path.join(ROOT, "assets/icon"), exist_ok=True)
    master.convert("RGB").save(os.path.join(ROOT, "assets/icon/crocuta.png"))

    ios_dir = os.path.join(ROOT, "ios/Runner/Assets.xcassets/AppIcon.appiconset")
    for name in sorted(os.listdir(ios_dir)):
        if not name.endswith(".png"):
            continue
        path = os.path.join(ios_dir, name)
        with Image.open(path) as existing:
            w = existing.size[0]
        # Opaque and full to the edge: the system applies the mask.
        master.resize((w, w), Image.LANCZOS).convert("RGB").save(path)
        print("ios ", name, w)

    mac_dir = os.path.join(ROOT, "macos/Runner/Assets.xcassets/AppIcon.appiconset")
    for name in sorted(os.listdir(mac_dir)):
        if not name.endswith(".png"):
            continue
        path = os.path.join(mac_dir, name)
        with Image.open(path) as existing:
            w = existing.size[0]
        # Drawn at every size, not reduced from the large one: at 16px the
        # spots stay round instead of smudging together.
        macos_icon(w).save(path)
        print("macos", name, w)

    # Windows: an .ico containing all the sizes that File Explorer and the
    # taskbar ask for. Same rounded shape as the Mac:
    # Windows doesn't apply masks, and a full square would stand out among the
    # system icons.
    ico = os.path.join(ROOT, "windows/runner/resources/app_icon.ico")
    big = macos_icon(256)
    big.save(ico, sizes=[(s, s) for s in (16, 24, 32, 48, 64, 128, 256)])
    print("windows app_icon.ico")

    linux_icon()

    android_icons()

    # The layered document, for iOS 26 and macOS 26: one per project, with
    # the same name as the PNG set, so Xcode treats them as the same
    # icon — the glass where there is, the PNGs where there isn't.
    doc = os.path.join(ROOT, "assets/icon/Crocuta.icon")
    icon_document(doc)
    for target in ("ios/Runner/AppIcon.icon", "macos/Runner/AppIcon.icon"):
        dest = os.path.join(ROOT, target)
        if os.path.exists(dest):
            shutil.rmtree(dest)
        shutil.copytree(doc, dest)
        print("icon ", target)


if __name__ == "__main__":
    main()
