#!/usr/bin/env python3
"""Removes fireflies (single bright pixels of Cycles noise) from the flipbook sheets, everything else stays.
Usage: python3 tools/blender/world_fx_despeckle.py [names...]   (default: explosion puff fire); then godot --import"""
import os, sys
import numpy as np
from PIL import Image, ImageFilter
D = os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../assets/fx/flip')
for n in sys.argv[1:] or ['explosion', 'puff', 'fire']:
    p = os.path.join(D, n + '.png'); im = Image.open(p).convert('RGBA')
    a = np.asarray(im).astype(int)
    m = np.asarray(im.filter(ImageFilter.MedianFilter(5))).astype(int)
    la = a[..., :3].max(2); lm = m[..., :3].max(2)
    bad = (la - lm > 10 + lm * 0.18) & (lm < 170)      # clearly brighter than the neighbourhood, not in the white core
    a[bad, :3] = m[bad, :3]
    Image.fromarray(a.astype('uint8'), 'RGBA').save(p, optimize=True)
    print(n, im.size, '%.2f %% of the pixels replaced' % (bad[a[..., 3] > 8].mean() * 100))
