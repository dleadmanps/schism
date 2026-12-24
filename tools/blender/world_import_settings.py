#!/usr/bin/env python3
"""Sets Godot import options for world textures: VRAM (BPTC high quality), mipmaps, normal maps flagged.
Run after a first `godot --import` created the .import files, then import again."""
import glob, os, re
root = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..')
n = 0
for f in glob.glob(os.path.join(root, 'assets/terrain/tex/*.import')) + glob.glob(os.path.join(root, 'assets/env/tex/*.import')):
    s = open(f).read(); o = s
    terrain = '/terrain/' in f
    s = re.sub(r'compress/mode=\d', 'compress/mode=2', s)
    s = re.sub(r'compress/high_quality=\w+', 'compress/high_quality=' + ('true' if terrain else 'false'), s)
    s = re.sub(r'mipmaps/generate=\w+', 'mipmaps/generate=true', s)
    if (not terrain) and '_nrm.' in f:
        s = re.sub(r'compress/normal_map=\d', 'compress/normal_map=1', s)
    else:
        s = re.sub(r'compress/normal_map=\d', 'compress/normal_map=2', s)
    s = re.sub(r'detect_3d/compress_to=\d', 'detect_3d/compress_to=0', s)
    if s != o:
        open(f, 'w').write(s); n += 1
print('updated', n)
