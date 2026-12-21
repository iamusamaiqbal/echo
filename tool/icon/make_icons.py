"""Builds every icon, splash and notification image from the sphere renders.

Run from the repository root after `flutter test tool/icon --update-goldens`:
    python3 tool/icon/make_icons.py
"""
import json
import os
from PIL import Image, ImageDraw, ImageFilter

OUT = 'tool/icon/out'
RES = 'android/app/src/main/res'
IOS = 'ios/Runner/Assets.xcassets'
S = 1024

light = Image.open(f'{OUT}/sphere_light.png').convert('RGBA')
dark = Image.open(f'{OUT}/sphere_dark.png').convert('RGBA')
mono = Image.open(f'{OUT}/sphere_mono.png').convert('RGBA')


def gradient(top, bottom, size=S):
    g = Image.new('RGB', (1, 256))
    for y in range(256):
        f = y / 255
        g.putpixel((0, y), tuple(round(a + (b - a) * f) for a, b in zip(top, bottom)))
    return g.resize((size, size), Image.BICUBIC)


def glow(base, color, alpha, radius=0.36):
    """A soft halo of the wave's blue behind the sphere."""
    layer = Image.new('RGBA', base.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    w = base.size[0]
    r = w * radius
    d.ellipse((w / 2 - r, w / 2 - r + w * 0.03, w / 2 + r, w / 2 + r + w * 0.03), fill=color + (alpha,))
    layer = layer.filter(ImageFilter.GaussianBlur(w * 0.09))
    out = base.convert('RGBA')
    out.alpha_composite(layer)
    return out


def place(canvas, art, scale):
    """Puts the art in the middle of canvas at scale × canvas width."""
    w = canvas.size[0]
    d = round(w * scale)
    a = art.resize((d, d), Image.LANCZOS)
    out = canvas.convert('RGBA')
    out.alpha_composite(a, ((w - d) // 2, (w - d) // 2))
    return out


LIGHT_BG = gradient((255, 255, 255), (228, 234, 243))
DARK_BG = gradient((24, 28, 37), (5, 7, 10))
BLUE = (47, 140, 255)

light_tile = place(glow(LIGHT_BG, BLUE, 18), light, 0.66)
dark_tile = place(glow(DARK_BG, BLUE, 50), dark, 0.66)
tinted_tile = place(Image.new('RGB', (S, S), (0, 0, 0)), mono, 0.66)


def save(img, path, size, mode='RGBA'):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.resize((size, size), Image.LANCZOS).convert(mode).save(path, optimize=True)


# Android launcher, adaptive layers, themed icon and splash.
density = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4}
adaptive_bg = glow(LIGHT_BG, BLUE, 18)
empty = Image.new('RGBA', (S, S), (0, 0, 0, 0))
fg = place(empty, light, 0.56)
mono_fg = place(empty, mono, 0.56)
splash_light = place(empty, light, 0.62)
splash_dark = place(empty, dark, 0.62)
for name, k in density.items():
    d = f'{RES}/mipmap-{name}'
    save(light_tile, f'{d}/ic_launcher.png', round(48 * k), 'RGB')
    save(adaptive_bg, f'{d}/ic_launcher_background.png', round(108 * k), 'RGB')
    save(fg, f'{d}/ic_launcher_foreground.png', round(108 * k))
    save(mono_fg, f'{d}/ic_launcher_monochrome.png', round(108 * k))
    save(splash_light, f'{d}/splash_icon.png', round(108 * k))
    save(splash_dark, f'{RES}/mipmap-night-{name}/splash_icon.png', round(108 * k))
save(light_tile, f'{RES}/drawable-nodpi/ic_large_echo.png', 192)

# iOS: one 1024 icon with light, dark and tinted looks (iOS 18 picks).
icon_dir = f'{IOS}/AppIcon.appiconset'
for f in os.listdir(icon_dir):
    if f.endswith('.png'):
        os.remove(f'{icon_dir}/{f}')
save(light_tile, f'{icon_dir}/AppIcon.png', S, 'RGB')
save(dark_tile, f'{icon_dir}/AppIcon-Dark.png', S, 'RGB')
save(tinted_tile, f'{icon_dir}/AppIcon-Tinted.png', S, 'L')


def icon(filename, appearance=None):
    e = {'filename': filename, 'idiom': 'universal', 'platform': 'ios', 'size': '1024x1024'}
    if appearance:
        e['appearances'] = [{'appearance': 'luminosity', 'value': appearance}]
    return e


with open(f'{icon_dir}/Contents.json', 'w') as f:
    json.dump({'images': [icon('AppIcon.png'), icon('AppIcon-Dark.png', 'dark'),
                          icon('AppIcon-Tinted.png', 'tinted')],
               'info': {'author': 'xcode', 'version': 1}}, f, indent=2)

# iOS launch screen: the sphere, light and dark.
launch_dir = f'{IOS}/LaunchImage.imageset'
for f in os.listdir(launch_dir):
    if f.endswith('.png'):
        os.remove(f'{launch_dir}/{f}')
images = []
for scale in (1, 2, 3):
    suffix = '' if scale == 1 else f'@{scale}x'
    for look, art in (('', light), ('Dark', dark)):
        name = f'LaunchImage{look}{suffix}.png'
        save(art, f'{launch_dir}/{name}', 160 * scale)
        e = {'filename': name, 'idiom': 'universal', 'scale': f'{scale}x'}
        if look:
            e['appearances'] = [{'appearance': 'luminosity', 'value': 'dark'}]
        images.append(e)
with open(f'{launch_dir}/Contents.json', 'w') as f:
    json.dump({'images': images, 'info': {'author': 'xcode', 'version': 1}}, f, indent=2)

# Previews.
light_tile.convert('RGB').save(f'{OUT}/icon_light.png')
dark_tile.convert('RGB').save(f'{OUT}/icon_dark.png')
tinted_tile.convert('RGB').save(f'{OUT}/icon_tinted.png')
print('done')
