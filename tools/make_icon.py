#!/usr/bin/env python3
"""Draw TF Duo's opaque, 1024 px app icon with Pillow."""

from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageOps


SIZE = 1024
SCALE = 2
CANVAS = (SIZE * SCALE, SIZE * SCALE)
OUTPUT = (
    Path(__file__).resolve().parents[1]
    / "Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
)


def scaled(values):
    return tuple(round(value * SCALE) for value in values)


def background():
    gradient_size = 256
    gradient = Image.new("L", (gradient_size, gradient_size))
    gradient.putdata([
        round(255 * (0.62 * x + 0.38 * y) / (gradient_size - 1))
        for y in range(gradient_size)
        for x in range(gradient_size)
    ])
    gradient = gradient.resize(CANVAS, Image.Resampling.BICUBIC)
    return ImageOps.colorize(gradient, "#161634", "#106761", mid="#20345a").convert("RGBA")


def screen(width, height, rim, top, bottom):
    layer = Image.new("RGBA", scaled((width, height)))
    bounds = (0, 0, width - 1, height - 1)
    ImageDraw.Draw(layer).rounded_rectangle(scaled(bounds), radius=30 * SCALE, fill=rim)

    inset = 10
    glass = ImageOps.colorize(Image.linear_gradient("L"), top, bottom).resize(layer.size)
    mask = Image.new("L", layer.size)
    ImageDraw.Draw(mask).rounded_rectangle(
        scaled((inset, inset, width - 1 - inset, height - 1 - inset)),
        radius=21 * SCALE,
        fill=255,
    )
    layer.paste(glass, (0, 0), mask)
    return layer


def place_panel(panel, left, top, slope):
    # Map the flat design onto one side of the fold by shearing it vertically.
    return panel.transform(
        CANVAS,
        Image.Transform.AFFINE,
        (1, 0, -left * SCALE, -slope, 1, (slope * left - top) * SCALE),
        resample=Image.Resampling.BICUBIC,
    )


def folding_phone():
    left_panel = screen(270, 494, "#afb9fc", "#5d65aa", "#28375e")
    left_draw = ImageDraw.Draw(left_panel)
    left_draw.ellipse(scaled((128, 28, 142, 42)), fill="#2b345d")
    left_draw.rounded_rectangle(scaled((95, 458, 175, 465)), radius=4 * SCALE, fill="#a8b6ee")

    right_panel = screen(280, 494, "#9aefe3", "#247674", "#163b4e")
    right_draw = ImageDraw.Draw(right_panel)
    # Three small nodes connected to a central spark.
    center = (145, 245)
    nodes = [(89, 193), (207, 202), (198, 298)]
    for x, y in nodes:
        right_draw.line([scaled(center), scaled((x, y))], fill="#86d8cf", width=4 * SCALE)
        right_draw.ellipse(scaled((x - 7, y - 7, x + 7, y + 7)), fill="#baf7e9")
    spark = [(145, 199), (158, 233), (191, 245), (158, 257),
             (145, 291), (132, 257), (99, 245), (132, 233)]
    right_draw.polygon([scaled(point) for point in spark], fill="#dcfff3")

    phone = Image.new("RGBA", CANVAS)
    ImageDraw.Draw(phone).rounded_rectangle(
        scaled((478, 222, 545, 721)), radius=30 * SCALE, fill="#445c8b"
    )
    phone.alpha_composite(place_panel(left_panel, 227, 288, -0.23))
    phone.alpha_composite(place_panel(right_panel, 516, 226, 0.23))
    ImageDraw.Draw(phone).line([scaled((506, 253)), scaled((506, 691))], fill="#7189b1", width=5 * SCALE)
    return phone


def main():
    icon = background()
    phone = folding_phone()
    shadow_mask = Image.new("L", CANVAS)
    shadow_mask.paste(phone.getchannel("A"), scaled((0, 20)))
    shadow = Image.new("RGBA", CANVAS, "#101327")
    shadow.putalpha(shadow_mask.filter(ImageFilter.GaussianBlur(25 * SCALE)).point(lambda alpha: alpha * 0.65))
    icon.alpha_composite(shadow)
    icon.alpha_composite(phone)

    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    icon.convert("RGB").resize((SIZE, SIZE), Image.Resampling.LANCZOS).save(OUTPUT, optimize=True)


if __name__ == "__main__":
    main()
