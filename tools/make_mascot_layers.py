#!/usr/bin/env python3
# Splits assets/icon.png into the mascot's two layers, same 512x512 frame:
# the wave (stays still) and the penguin on his board (moves). The wave is
# continued behind the board, with its own crest outline, so no hole shows
# when he rises. Stacked at rest, the two look like icon.png.
# Usage: uv run --no-project --with pillow,numpy,scipy python tools/make_mascot_layers.py
import os
import numpy as np
from PIL import Image
from scipy import ndimage as nd

ASSETS = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'assets')
im = np.array(Image.open(os.path.join(ASSETS, 'icon.png')).convert('RGBA'))
H, W = im.shape[:2]
r, g, b, a = [im[..., i].astype(int) for i in range(4)]
warm = (a > 200) & (r > 200) & (b < 110)     # board fill
dark = (a > 200) & (r < 60) & (g < 40) & (b < 90)
CELL = 4                                     # about one art pixel

# Per column, the bottom of the board's dark outline.
low = np.full(W, 240)
for x in range(119, W):
    ys = np.flatnonzero(warm[:, x])
    y = ys.max() if len(ys) and x >= 126 else 325
    while y + 1 < H and not dark[y, x] and a[y, x] > 0 and y < 345:
        y += 1
    while y + 1 < H and dark[y + 1, x]:
        y += 1
    low[x] = min(y, 312) if x >= 455 else y  # below the nose, the outline is the wave's

above = (np.arange(H)[:, None] <= low[None, :]) & (a > 0)
lab, n = nd.label(above)
surfer = lab == 1 + np.argmax(nd.sum(above, lab, range(1, n + 1)))
wave = (a > 0) & ~surfer
# Specks of the penguin's soft edge go back to him.
lab, n = nd.label(wave)
size = nd.sum(wave, lab, range(n + 1))
surfer |= wave & (size[lab] < 100)
surfer[225:330, 473:] |= wave[225:330, 473:]  # fringe right of the board's nose
wave &= ~surfer

# Continue the wave behind the board: 5 cells of water, then a 2-cell crest line.
def grow(m, cells):
    k = 2 * cells * CELL + 1
    return nd.binary_dilation(m, np.ones((k, k), bool))
core = nd.binary_erosion(wave, iterations=2) & (a > 240) & ~dark
idx = nd.distance_transform_edt(~core, return_distances=False, return_indices=True)
solid = surfer & (a > 240)
dip = 14                                     # stays covered when he dips this far
hidden = solid & np.roll(solid, dip, axis=0) & (np.arange(H)[:, None] > 225)
col = np.arange(W)[None, :]
water = grow(core, 5) & hidden & (col < 464)  # the right edge lines up with the wave's own
crest = grow(water, 2) & solid & ~water & (col < 472)

back = np.zeros_like(im)
back[wave] = im[wave]
# The old soft edge along the board would show as a seam: paint it as water.
seam = nd.binary_dilation(water, iterations=5) & ~core & ~water & ~dark & (a > 240)
seam |= nd.binary_closing(water | core, iterations=4) & surfer & (a > 240) & ~crest
back[crest] = (13, 0, 45, 255)
back[crest & (col < 140)] = (0, 92, 190, 255)  # foam has a blue outline
back[water | seam] = im[idx[0], idx[1]][water | seam]
front = np.zeros_like(im)
front[surfer] = im[surfer]
Image.fromarray(back).save(os.path.join(ASSETS, 'mascot_wave.png'), optimize=True)
Image.fromarray(front).save(os.path.join(ASSETS, 'mascot_surfer.png'), optimize=True)
