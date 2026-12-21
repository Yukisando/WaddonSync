#!/usr/bin/env python3
# Builds assets/app_icon.png (the window, taskbar and installer icon) from the
# surfing penguin in assets/icon.png: a zoom on his head and W medal on an ice badge.
# Usage: python tools/make_app_icon.py assets/icon.png assets/app_icon.png preview.png
import sys
from PIL import Image, ImageDraw
src, out, prev = sys.argv[1], sys.argv[2], sys.argv[3]
im = Image.open(src).convert('RGBA')
box = (186, 12, 386, 212)            # head, smile, W medal
c = im.crop(box)
# Flatten the soft AI edges into a few solid pixel-art tones.
rgb = c.convert('RGB').quantize(colors=32, method=Image.Quantize.FASTOCTREE).convert('RGBA')
rgb.putalpha(c.getchannel('A').point(lambda a: 255 if a > 110 else 0))
N = 1024
art = rgb.resize((int(N*1.04), int(N*1.04)), Image.NEAREST)
bg = Image.new('RGBA', (N, N), (0, 0, 0, 0))
badge = Image.new('RGBA', (N, N), (0, 0, 0, 0))
d = ImageDraw.Draw(badge)
r = int(N*0.22)
d.rounded_rectangle((0, 0, N-1, N-1), r, fill=(0x3F, 0xD3, 0xDE, 255))
d.rounded_rectangle((0, int(N*0.70), N-1, N-1), r, fill=(0x2B, 0xB6, 0xC0, 255))
d.rectangle((0, int(N*0.70), N-1, int(N*0.80)), fill=(0x2B, 0xB6, 0xC0, 255))
mask = Image.new('L', (N, N), 0)
ImageDraw.Draw(mask).rounded_rectangle((0, 0, N-1, N-1), r, fill=255)
layer = Image.new('RGBA', (N, N), (0, 0, 0, 0))
layer.alpha_composite(art, ((N-art.width)//2, N-art.height+int(N*0.06)))
badge.alpha_composite(layer)
badge.putalpha(Image.composite(badge.getchannel('A'), Image.new('L',(N,N),0), mask))
final = badge.resize((512, 512), Image.LANCZOS)
final.save(out)
sheet = Image.new('RGBA', (512+16+64+16+32+16+16+40, 520), (14, 26, 40, 255))
x = 8
for s in (512, 64, 32, 16):
    sheet.alpha_composite(final.resize((s, s), Image.LANCZOS), (x, 8)); x += s + 16
sheet.save(prev)
