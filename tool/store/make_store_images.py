"""Play Store graphics: icon, feature graphic and captioned phone screenshots.

Run from the repository root (after tool/icon has rendered the sphere):
    python3 tool/store/make_store_images.py
"""
import os
from PIL import Image, ImageDraw, ImageFilter, ImageFont

OUT = 'store/images'
FONT = 'assets/fonts/Inter-Bold.ttf'
FONT_MED = 'assets/fonts/Inter-Medium.ttf'
os.makedirs(f'{OUT}/phone', exist_ok=True)


def gradient(w, h, top, bottom):
    g = Image.new('RGB', (1, 256))
    for y in range(256):
        f = y / 255
        g.putpixel((0, y), tuple(round(a + (b - a) * f) for a, b in zip(top, bottom)))
    return g.resize((w, h), Image.BICUBIC)


def glow(img, cx, cy, r, color, alpha):
    layer = Image.new('RGBA', img.size, (0, 0, 0, 0))
    ImageDraw.Draw(layer).ellipse((cx - r, cy - r, cx + r, cy + r), fill=color + (alpha,))
    layer = layer.filter(ImageFilter.GaussianBlur(r * 0.5))
    out = img.convert('RGBA')
    out.alpha_composite(layer)
    return out


BLUE = (47, 140, 255)
VIOLET = (155, 123, 255)
light = Image.open('tool/icon/out/sphere_light.png').convert('RGBA')

# 512 × 512 icon, the same as the launcher icon.
Image.open('tool/icon/out/icon_light.png').convert('RGB').resize((512, 512), Image.LANCZOS).save(f'{OUT}/icon.png')

# 1024 × 500 feature graphic.
fg = gradient(1024, 500, (255, 255, 255), (226, 233, 244))
fg = glow(fg, 250, 250, 210, BLUE, 40)
fg = glow(fg, 200, 230, 140, VIOLET, 30)
s = light.resize((380, 380), Image.LANCZOS)
fg.alpha_composite(s, (60, 60))
d = ImageDraw.Draw(fg)
d.text((500, 150), 'Echo', font=ImageFont.truetype(FONT, 112), fill=(17, 20, 28))
d.text((504, 290), 'Private AI that runs', font=ImageFont.truetype(FONT_MED, 40), fill=(70, 78, 96))
d.text((504, 340), 'on your phone. Offline.', font=ImageFont.truetype(FONT_MED, 40), fill=(70, 78, 96))
fg.convert('RGB').save(f'{OUT}/feature_graphic.png')

# Phone screenshots, 1080 × 1920: a caption above the app screen.
shots = [
    ('04_chat_empty', 'Your AI. On your phone.', False),
    ('05_conversation', 'Ask anything', False),
    ('10_conversation_dark', 'Works offline, even in airplane mode', True),
    ('21_calculator', 'Maths checked step by step', False),
    ('17_recording', 'Talk instead of typing', False),
    ('19_learned', 'Learns how you like your answers', False),
    ('16_temporary_chat', 'Temporary chats leave no trace', False),
    ('08_models', 'Pick the model that fits your phone', False),
]
W, H = 1080, 1920
for i, (name, caption, dark) in enumerate(shots, 1):
    if dark:
        bg = gradient(W, H, (22, 26, 35), (5, 7, 10))
        ink = (245, 247, 250)
    else:
        bg = gradient(W, H, (255, 255, 255), (226, 233, 244))
        ink = (17, 20, 28)
    bg = glow(bg, W // 2, 1150, 420, BLUE, 45 if dark else 30)
    d = ImageDraw.Draw(bg)
    font = ImageFont.truetype(FONT, 64)
    # Wrap the caption over at most two lines.
    words, lines, line = caption.split(), [], ''
    for w in words:
        t = (line + ' ' + w).strip()
        if d.textlength(t, font=font) > W - 160 and line:
            lines.append(line)
            line = w
        else:
            line = t
    lines.append(line)
    y = 120 if len(lines) == 2 else 160
    for ln in lines:
        d.text(((W - d.textlength(ln, font=font)) / 2, y), ln, font=font, fill=ink)
        y += 80
    # The screen, rounded like a phone, with a soft shadow.
    screen = Image.open(f'screenshots/goldens/{name}.png').convert('RGB')
    sh = 1500
    sw = round(screen.width * sh / screen.height)
    screen = screen.resize((sw, sh), Image.LANCZOS)
    mask = Image.new('L', (sw * 2, sh * 2), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, sw * 2 - 1, sh * 2 - 1), radius=110, fill=255)
    mask = mask.resize((sw, sh), Image.LANCZOS)
    x0, y0 = (W - sw) // 2, 340
    shadow = Image.new('RGBA', bg.size, (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle((x0, y0 + 20, x0 + sw, y0 + sh + 20), radius=55, fill=(0, 0, 0, 90 if dark else 45))
    bg.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(30)))
    frame = Image.new('RGBA', (sw + 16, sh + 16), (0, 0, 0, 0))
    ImageDraw.Draw(frame).rounded_rectangle((0, 0, sw + 15, sh + 15), radius=63,
                                            fill=(60, 66, 80, 255) if dark else (255, 255, 255, 255))
    bg.alpha_composite(frame, (x0 - 8, y0 - 8))
    bg.paste(screen, (x0, y0), mask)
    bg.convert('RGB').save(f'{OUT}/phone/{i:02d}_{name}.png')
print('done')
