#!/usr/bin/env python3
"""Pack ambientCG 2K sets into Terrain3D layout (albedo+height, normal+roughness) and copy model textures.
Usage: world_pack_textures.py <download_dir>   (download_dir/<AssetId>/<AssetId>_2K-JPG_*.jpg)"""
import sys, os
from PIL import Image, ImageEnhance
src = sys.argv[1]
root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..')
# name -> (asset, brightness, saturation)
TERRAIN = [
    ('grass',   'Grass004', 1.05, 0.62),
    ('meadow',  'Ground037', 0.95, 0.6),
    ('mud',     'Ground106', 0.85, 0.6),
    ('forest',  'ScatteredLeaves009', 0.72, 0.5),
    ('road',    'Ground071', 1.0, 0.6),
    ('rock',    'Rock030', 1.1, 1.0),
    ('rubble',  'Ground108', 1.0, 1.0),
    ('gravel',  'Gravel022', 0.9, 0.7),
    ('straw',   'Grass004', 1.15, 0.5, 32),   # sun-dried grass: hue pushed to straw
]
MODEL = [d for d in sorted(os.listdir(src)) if os.path.isdir(os.path.join(src, d))] if '--models' in sys.argv else []
if '--models-only' in sys.argv:
    MODEL = [d for d in sorted(os.listdir(src)) if os.path.isdir(os.path.join(src, d))]; TERRAIN = []
import glob
def p(asset, kind):
    g = glob.glob(os.path.join(src, asset, f'{asset}_*K-JPG_{kind}.jpg'))
    return g[0] if g else os.path.join(src, asset, 'missing')
S = 2048
for name, asset, br, sat, *hue in TERRAIN:
    col = Image.open(p(asset, 'Color')).convert('RGB').resize((S, S), Image.LANCZOS)
    col = ImageEnhance.Color(ImageEnhance.Brightness(col).enhance(br)).enhance(sat)
    if hue:
        hh, ss, vv = col.convert('HSV').split()
        hh = hh.point(lambda v: int(hue[0] + (v - 64) * 0.25))
        col = Image.merge('HSV', (hh, ss, vv)).convert('RGB')
    hp = p(asset, 'Displacement')
    h = Image.open(hp).convert('L').resize((S, S)) if os.path.exists(hp) else Image.new('L', (S, S), 128)
    col.putalpha(h)
    col.save(os.path.join(root, 'assets/terrain/tex', f'{name}_alb_h.png'))
    nrm = Image.open(p(asset, 'NormalGL')).convert('RGB').resize((S, S), Image.LANCZOS)
    r = Image.open(p(asset, 'Roughness')).convert('L').resize((S, S))
    nrm.putalpha(r)
    nrm.save(os.path.join(root, 'assets/terrain/tex', f'{name}_nrm_r.png'))
    print('terrain', name, asset)
for asset in MODEL:
    for kind, suf in (('Color', 'col'), ('NormalGL', 'nrm'), ('Roughness', 'rgh'), ('AmbientOcclusion', 'ao'), ('Displacement', 'hgt'), ('Metalness', 'mtl'), ('Opacity', 'opa')):
        f = p(asset, kind)
        if not os.path.exists(f):
            continue
        im = Image.open(f)
        if kind == 'Color' and os.path.exists(p(asset, 'Opacity')):
            im = im.convert('RGB'); im.putalpha(Image.open(p(asset, 'Opacity')).convert('L'))
            im.save(os.path.join(root, 'assets/env/tex', f'{asset}_{suf}.png'))
        elif kind != 'Opacity':
            im.convert('RGB' if kind in ('Color', 'NormalGL') else 'L').save(os.path.join(root, 'assets/env/tex', f'{asset}_{suf}.jpg'), quality=92)
    print('model', asset)
