#!/usr/bin/env python3
"""Generate the MJR CloudFlow app icon (no binary assets in the repo).

Draws the same concept as the AI logo: a deep-navy rounded square, a
Google-Drive-style triangle in green / yellow / blue, and a bold white
upload arrow through the centre. Run in CI before the Xcode build so the
AppIcon.appiconset PNGs exist at compile time; the PNGs themselves are
git-ignored on purpose (the snapshot push path cannot carry binaries).
"""
import os
from PIL import Image, ImageDraw

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(BASE, "Sources", "Assets.xcassets", "AppIcon.appiconset")

NAVY = (11, 23, 71, 255)
GREEN = (52, 168, 83, 255)
YELLOW = (251, 188, 4, 255)
BLUE = (66, 133, 244, 255)
WHITE = (255, 255, 255, 255)


def draw_icon(size: int) -> Image.Image:
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    s = size / 1024.0

    def p(x, y):
        return (x * s, y * s)

    d.rounded_rectangle([0, 0, size - 1, size - 1], radius=224 * s, fill=NAVY)
    # Triangle ring: outer triangle minus inner triangle, three strips.
    a, b, c = p(512, 218), p(842, 800), p(182, 800)
    a2, b2, c2 = p(512, 380), p(700, 700), p(324, 700)
    d.polygon([a, a2, c2, c], fill=YELLOW)
    d.polygon([a, b, b2, a2], fill=GREEN)
    d.polygon([b, c, c2, b2], fill=BLUE)
    # White upload arrow.
    arrow = [p(512, 296), p(648, 470), p(560, 470), p(560, 700),
             p(464, 700), p(464, 470), p(376, 470)]
    d.polygon(arrow, fill=WHITE)
    return img


def main() -> None:
    os.makedirs(OUT, exist_ok=True)
    master = draw_icon(1024)
    for px, name in [(1024, "icon-1024.png"), (180, "icon-180.png"),
                     (167, "icon-167.png"), (152, "icon-152.png"),
                     (120, "icon-120.png"), (87, "icon-87.png"),
                     (80, "icon-80.png"), (60, "icon-60.png"),
                     (58, "icon-58.png"), (40, "icon-40.png")]:
        icon = master.resize((px, px), Image.LANCZOS)
        icon.convert("RGB").save(os.path.join(OUT, name), "PNG")
        print(name, px)
    print("icon done:", OUT)


if __name__ == "__main__":
    main()
