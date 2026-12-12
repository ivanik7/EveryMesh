#!/usr/bin/env python3
"""EveryMesh branding from one picture.

    python3 tools/brand_assets.py [source.png]

With a source picture (the icon on any backdrop) it first cuts the rounded
square out into assets/everymesh-icon.png (1024 px, transparent corners).
From that master it then renders:

  assets/everymesh-logo.png        icon + "EveryMesh" wordmark, for dark backgrounds
  assets/everymesh-logo-light.png  the same for light backgrounds
  app/assets/everymesh-logo.png    copy used by the app screens
  app/assets/icon.png              legacy launcher icon (flutter_launcher_icons)
  app/assets/icon_fg.png           adaptive icon foreground (art, feathered edges)
  app/assets/icon_bg.png           adaptive icon background (gradient)

Then run tools/logo_to_rs.py (OLED splash) and, in app/,
`dart run flutter_launcher_icons`. Needs Pillow and numpy.
Wordmark font: Exo 2 (SIL OFL, tools/fonts/).
"""
import pathlib
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

root = pathlib.Path(__file__).resolve().parent.parent
MASTER = root / 'assets/everymesh-icon.png'
FONT = root / 'tools/fonts/Exo2-Italic.ttf'


def cut_master(src: pathlib.Path) -> Image.Image:
    """Rounded square = bluish pixels (the backdrop is warm/grey)."""
    im = Image.open(src).convert('RGB')
    a = np.asarray(im).astype(int)
    blue = (a[..., 2] - a[..., 0]) > 8
    h, w = blue.shape
    my, mx = h // 2, w // 2
    left, right = np.where(blue[my])[0][[0, -1]]
    top, bottom = np.where(blue[:, mx])[0][[0, -1]]
    # Mask: bluish pixels inside the box, holes filled row by row.
    m = np.zeros_like(blue)
    for y in range(top, bottom + 1):
        xs = np.where(blue[y, left:right + 1])[0]
        if len(xs):
            m[y, left + xs[0]:left + xs[-1] + 1] = True
    mask = Image.fromarray((m * 255).astype(np.uint8)).filter(ImageFilter.MinFilter(5)).filter(ImageFilter.GaussianBlur(1.5))
    box = (left, top, right + 1, bottom + 1)
    out = im.crop(box).convert('RGBA')
    out.putalpha(mask.crop(box))
    out = out.resize((1024, 1024), Image.LANCZOS)
    MASTER.parent.mkdir(parents=True, exist_ok=True)
    out.save(MASTER, optimize=True)
    return out


def font(size: int, weight: str = 'Black Italic') -> ImageFont.FreeTypeFont:
    f = ImageFont.truetype(str(FONT), size)
    f.set_variation_by_name(weight)
    return f


def gradient(size, stops):
    """Horizontal gradient through (pos, rgb) stops."""
    w, h = size
    xs = np.linspace(0, 1, w)
    cols = np.zeros((w, 3))
    for c in range(3):
        cols[:, c] = np.interp(xs, [p for p, _ in stops], [rgb[c] for _, rgb in stops])
    return Image.fromarray(np.tile(cols[None, :, :], (h, 1, 1)).astype(np.uint8), 'RGB')


def logo(icon: Image.Image, light_bg: bool) -> Image.Image:
    W, H = 2048, 682
    canvas = Image.new('RGBA', (W, H), (0, 0, 0, 0))
    s = 560
    canvas.alpha_composite(icon.resize((s, s), Image.LANCZOS), (60, (H - s) // 2))
    x0 = 60 + s + 70
    every, mesh = 'Every', 'Mesh'
    d = ImageDraw.Draw(canvas)
    # Largest size whose wordmark fits the space right of the icon.
    size = 300
    while True:
        f = font(size)
        bb = d.textbbox((0, 0), every + mesh, font=f)
        if x0 + bb[2] <= W - 60 or size <= 40:
            break
        size -= 4
    th = bb[3] - bb[1]
    y = (H - th) // 2 - bb[1]
    d.text((x0, y), every, font=f, fill=(20, 30, 48, 255) if light_bg else (240, 246, 252, 255))
    xm = x0 + d.textlength(every, font=f)
    # "Mesh" in the icon's colours: green -> cyan -> blue.
    mb = [int(v) for v in d.textbbox((xm, y), mesh, font=f)]
    m = Image.new('L', (W, H), 0)
    ImageDraw.Draw(m).text((xm, y), mesh, font=f, fill=255)
    g = gradient((mb[2] - mb[0], H), [(0, (64, 224, 128)), (0.5, (48, 210, 230)), (1, (90, 120, 245))])
    layer = Image.new('RGBA', (W, H), (0, 0, 0, 0))
    layer.paste(g, (mb[0], 0))
    layer.putalpha(m)
    canvas.alpha_composite(layer)
    return canvas


def adaptive(icon: Image.Image):
    """Foreground: the art without its rounded frame, edges feathered so it
    melts into the background; sized so the emblem sits in the 66/108 safe
    zone. Background: vertical gradient of the art's own edge colours."""
    a = np.asarray(icon.convert('RGB')).astype(float)
    top = a[60:90, 300:724].reshape(-1, 3).mean(axis=0)
    bot = a[934:964, 300:724].reshape(-1, 3).mean(axis=0)
    N = 1024
    ys = np.linspace(0, 1, N)[:, None]
    bg = (top[None, :] * (1 - ys) + bot[None, :] * ys)
    bg = np.repeat(bg[:, None, :], N, axis=1).astype(np.uint8)
    Image.fromarray(bg, 'RGB').save(root / 'app/assets/icon_bg.png', optimize=True)

    inset = 40  # drop the bevelled frame
    art = icon.crop((inset, inset, 1024 - inset, 1024 - inset)).convert('RGBA')
    n = art.size[0]
    yy, xx = np.mgrid[0:n, 0:n]
    edge = np.minimum.reduce([xx, yy, n - 1 - xx, n - 1 - yy]) / n
    alpha = np.clip((edge - 0.01) / 0.09, 0, 1) ** 1.5
    art.putalpha(Image.fromarray((alpha * 255).astype(np.uint8)))
    size = int(N * 0.70)
    fg = Image.new('RGBA', (N, N), (0, 0, 0, 0))
    fg.alpha_composite(art.resize((size, size), Image.LANCZOS), ((N - size) // 2, (N - size) // 2))
    fg.save(root / 'app/assets/icon_fg.png', optimize=True)


def main():
    icon = cut_master(pathlib.Path(sys.argv[1])) if len(sys.argv) > 1 else Image.open(MASTER).convert('RGBA')
    dark = logo(icon, light_bg=False)
    dark.save(root / 'assets/everymesh-logo.png', optimize=True)
    dark.save(root / 'app/assets/everymesh-logo.png', optimize=True)
    logo(icon, light_bg=True).save(root / 'assets/everymesh-logo-light.png', optimize=True)
    icon.resize((1024, 1024), Image.LANCZOS).save(root / 'app/assets/icon.png', optimize=True)
    adaptive(icon)
    print('branding written')


if __name__ == '__main__':
    main()
