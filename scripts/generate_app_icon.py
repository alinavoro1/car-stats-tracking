"""Genereaza iconita Android a aplicatiei Car Tracker.

Deseneaza o masinuta prietenoasa pe fundal verde si scrie toate
densitatile Android, inclusiv iconita adaptiva. Rulare:

    python scripts/generate_app_icon.py

Necesita Pillow (unealta locala de build, nu o dependinta a aplicatiei).
"""

from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
RES = ROOT / "mobile" / "car_tracker_app" / "android" / "app" / "src" / "main" / "res"

BASE = 1024
BACKGROUND = (47, 107, 63, 255)  # verdele aplicatiei
CREAM = (255, 248, 232, 255)
CREAM_SHADE = (238, 224, 199, 255)
DARK = (26, 51, 35, 255)
WINDOW = (151, 214, 205, 255)
WINDOW_SHINE = (232, 250, 246, 120)
LIGHT = (255, 226, 154, 255)
PINK = (244, 157, 157, 185)
WHITE = (255, 255, 255, 255)

LEGACY_SIZES = {
    "mdpi": 48,
    "hdpi": 72,
    "xhdpi": 96,
    "xxhdpi": 144,
    "xxxhdpi": 192,
}
FOREGROUND_SIZES = {
    "mdpi": 108,
    "hdpi": 162,
    "xhdpi": 216,
    "xxhdpi": 324,
    "xxxhdpi": 432,
}


def _car_layer(scale: float, center: tuple[float, float]) -> Image.Image:
    layer = Image.new("RGBA", (BASE, BASE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer, "RGBA")

    def point(x: float, y: float) -> tuple[float, float]:
        return (
            center[0] + (x - 512) * scale,
            center[1] + (y - 535) * scale,
        )

    def box(x1: float, y1: float, x2: float, y2: float):
        left, top = point(x1, y1)
        right, bottom = point(x2, y2)
        return (left, top, right, bottom)

    def width(value: float) -> int:
        return max(2, int(round(value * scale)))

    def rounded(x1, y1, x2, y2, radius, fill, outline=None, stroke=0):
        draw.rounded_rectangle(
            box(x1, y1, x2, y2),
            radius=max(1, int(round(radius * scale))),
            fill=fill,
            outline=outline,
            width=width(stroke) if outline else 0,
        )

    def ellipse(x1, y1, x2, y2, fill, outline=None, stroke=0):
        draw.ellipse(
            box(x1, y1, x2, y2),
            fill=fill,
            outline=outline,
            width=width(stroke) if outline else 0,
        )

    # Umbra de sub masina.
    ellipse(250, 780, 774, 835, (0, 0, 0, 55))

    # Oglinzi laterale, desenate in spatele caroseriei.
    rounded(128, 470, 228, 552, 30, CREAM, DARK, 16)
    rounded(796, 470, 896, 552, 30, CREAM, DARK, 16)

    # Roti.
    rounded(202, 675, 366, 808, 52, DARK)
    rounded(658, 675, 822, 808, 52, DARK)
    ellipse(258, 722, 322, 786, CREAM_SHADE, DARK, 10)
    ellipse(702, 722, 766, 786, CREAM_SHADE, DARK, 10)

    # Caroseria.
    rounded(200, 260, 824, 742, 168, CREAM, DARK, 22)

    # Parbrizul, impartit in doua.
    rounded(300, 318, 500, 485, 52, WINDOW, DARK, 14)
    rounded(524, 318, 724, 485, 52, WINDOW, DARK, 14)

    # Reflexii pe geamuri.
    draw.polygon(
        [point(320, 340), point(410, 340), point(335, 465), point(300, 465)],
        fill=WINDOW_SHINE,
    )
    draw.polygon(
        [point(544, 340), point(634, 340), point(559, 465), point(524, 465)],
        fill=WINDOW_SHINE,
    )

    # Farurile-ochi.
    ellipse(278, 558, 402, 682, LIGHT, DARK, 16)
    ellipse(622, 558, 746, 682, LIGHT, DARK, 16)
    ellipse(340, 600, 388, 648, DARK)
    ellipse(636, 600, 684, 648, DARK)
    ellipse(330, 570, 352, 592, WHITE)
    ellipse(700, 570, 722, 592, WHITE)

    # Obrajori roz.
    ellipse(258, 610, 340, 676, PINK)
    ellipse(684, 610, 766, 676, PINK)

    # Zambet.
    draw.arc(
        box(420, 585, 604, 700),
        start=20,
        end=160,
        fill=DARK,
        width=width(20),
    )

    # Placute mici de lumina pe capota.
    ellipse(312, 735, 420, 760, (255, 255, 255, 45))
    ellipse(604, 735, 712, 760, (255, 255, 255, 45))

    return layer


def _with_background(*, round_icon: bool, scale: float) -> Image.Image:
    image = Image.new("RGBA", (BASE, BASE), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    draw.rounded_rectangle(
        (0, 0, BASE - 1, BASE - 1),
        radius=232,
        fill=BACKGROUND,
    )

    glow = Image.new("RGBA", (BASE, BASE), (0, 0, 0, 0))
    glow_draw = ImageDraw.Draw(glow, "RGBA")
    glow_draw.ellipse((-240, -420, 760, 520), fill=(255, 255, 255, 35))
    glow = glow.filter(ImageFilter.GaussianBlur(120))
    image = Image.alpha_composite(image, glow)

    if round_icon:
        mask = Image.new("L", (BASE, BASE), 0)
        ImageDraw.Draw(mask).ellipse((0, 0, BASE - 1, BASE - 1), fill=255)
        image.putalpha(mask)

    return Image.alpha_composite(
        image,
        _car_layer(scale=scale, center=(512, 548)),
    )


def _foreground() -> Image.Image:
    return _car_layer(scale=0.78, center=(512, 512))


def _save(image: Image.Image, path: Path, size: int) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    image.resize((size, size), Image.LANCZOS).save(path, "PNG", optimize=True)


def main() -> None:
    legacy = _with_background(round_icon=False, scale=0.90)
    round_icon = _with_background(round_icon=True, scale=0.86)
    foreground = _foreground()

    for density, size in LEGACY_SIZES.items():
        folder = RES / f"mipmap-{density}"
        _save(legacy, folder / "ic_launcher.png", size)
        _save(round_icon, folder / "ic_launcher_round.png", size)

    for density, size in FOREGROUND_SIZES.items():
        _save(
            foreground,
            RES / f"mipmap-{density}" / "ic_launcher_foreground.png",
            size,
        )

    adaptive = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>
"""
    anydpi = RES / "mipmap-anydpi-v26"
    anydpi.mkdir(parents=True, exist_ok=True)
    (anydpi / "ic_launcher.xml").write_text(adaptive, encoding="utf-8")
    (anydpi / "ic_launcher_round.xml").write_text(adaptive, encoding="utf-8")

    values = RES / "values"
    values.mkdir(parents=True, exist_ok=True)
    (values / "ic_launcher_background.xml").write_text(
        """<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">#2F6B3F</color>
</resources>
""",
        encoding="utf-8",
    )

    # Preview pentru inspectie rapida.
    _save(legacy, ROOT / "documentation" / "app-icon-preview.png", 512)
    print("Iconite generate in", RES)


if __name__ == "__main__":
    main()
