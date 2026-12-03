"""Draws the Split Bill launcher icon: a white receipt slip with a
perforated bottom edge on emerald, in the app's receipt look.

Writes assets/icon/icon.png (full icon) and assets/icon/foreground.png
(adaptive-icon foreground, slip only, inside the safe zone). Then run
`dart run flutter_launcher_icons` to make the Android sizes.

    python tool/make_icon.py
"""

from pathlib import Path

from PIL import Image, ImageDraw

SIZE = 1024
SS = 4  # supersampling for smooth edges

EMERALD = (11, 122, 83, 255)
SLIP = (255, 253, 248, 255)
INK = (27, 26, 23, 255)
DOTS = (181, 175, 162, 255)
MINT = (11, 122, 83, 255)

OUT = Path(__file__).resolve().parent.parent / "assets" / "icon"


def slip(scale: float) -> Image.Image:
    """The slip on a transparent square, its width [scale] of the icon."""
    s = SIZE * SS
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    w = int(s * scale)
    h = int(w * 1.12)
    x0 = (s - w) // 2
    y0 = (s - h) // 2
    x1, y1 = x0 + w, y0 + h

    # Body with rounded top corners.
    r = int(w * 0.06)
    d.rounded_rectangle([x0, y0, x1, y1], radius=r, fill=SLIP)
    # Perforated bottom edge: bite half circles out of the bottom.
    teeth = 12
    tw = w / teeth
    tr = tw * 0.34
    d.rectangle([x0, y1 - r, x1, y1], fill=SLIP)  # square off the bottom
    for i in range(teeth):
        cx = x0 + tw * (i + 0.5)
        d.ellipse([cx - tr, y1 - tr, cx + tr, y1 + tr], fill=(0, 0, 0, 0))

    pad = w * 0.14
    lx0, lx1 = x0 + pad, x1 - pad
    bar = w * 0.055

    def row(y: float, name: float, amount: float) -> None:
        d.rounded_rectangle(
            [lx0, y, lx0 + (lx1 - lx0) * name, y + bar], radius=bar / 2, fill=INK
        )
        ax0 = lx1 - (lx1 - lx0) * amount
        d.rounded_rectangle([ax0, y, lx1, y + bar], radius=bar / 2, fill=INK)
        # Dotted leader between them.
        dx = lx0 + (lx1 - lx0) * name + bar * 1.2
        while dx < ax0 - bar * 1.2:
            dr = bar * 0.22
            d.ellipse(
                [dx - dr, y + bar / 2 - dr, dx + dr, y + bar / 2 + dr], fill=DOTS
            )
            dx += bar * 0.9

    top = y0 + h * 0.17
    gap = h * 0.15
    row(top, 0.34, 0.22)
    row(top + gap, 0.44, 0.18)
    row(top + gap * 2, 0.28, 0.22)

    # Dashed rule.
    ry = top + gap * 3
    dash = bar * 1.1
    x = lx0
    while x < lx1:
        d.rectangle([x, ry, min(x + dash, lx1), ry + bar * 0.3], fill=DOTS)
        x += dash * 1.8

    # Total in emerald.
    ty = ry + gap * 0.55
    d.rounded_rectangle(
        [lx1 - (lx1 - lx0) * 0.46, ty, lx1, ty + bar * 1.5],
        radius=bar * 0.75,
        fill=MINT,
    )
    return img


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    s = SIZE * SS

    # Adaptive foreground: keep the slip inside the 66% safe zone.
    fg = slip(0.44)
    fg.resize((SIZE, SIZE), Image.LANCZOS).save(OUT / "foreground.png")

    # Full icon for older Android and the web: emerald square, bigger slip.
    full = Image.new("RGBA", (s, s), EMERALD)
    full.alpha_composite(slip(0.52))
    full.resize((SIZE, SIZE), Image.LANCZOS).save(OUT / "icon.png")
    print("wrote", OUT / "icon.png", "and", OUT / "foreground.png")


if __name__ == "__main__":
    main()
