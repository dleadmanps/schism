"""Foliage atlases (plain Python + Pillow, no Blender): python3 tools/blender/world_foliage_tex.py
leaf_spray.png: 2x2 dense sprays built from the single sprays in leaf_src.png (leaves about 8 cm in game, so
crowns read as mottled foliage, not as cut-out cards). grass_tuft.png: 2x2 tufts of thin grey blades."""
import math, os, random
from PIL import Image, ImageDraw, ImageFilter
import numpy as np
D = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'assets', 'env', 'tex')

def bleed(im):
    """fill transparent pixels with the surrounding colour so mipmaps do not get pale edges"""
    a = np.asarray(im).astype(np.float32) / 255
    rgb, al = a[..., :3], a[..., 3:]
    mean = (rgb * al).sum((0, 1)) / al.sum()
    blur = Image.fromarray((np.concatenate([rgb * al, al], -1) * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(6))
    b = np.asarray(blur).astype(np.float32) / 255
    near = np.where(b[..., 3:] > 0.02, b[..., :3] / np.maximum(b[..., 3:], 0.02), mean)
    out = np.concatenate([np.where(al > 0.5, rgb, near), al], -1)
    return Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8))

def leaves():
    src = os.path.join(D, 'leaf_src.png')
    if not os.path.exists(src): os.rename(os.path.join(D, 'leaf_spray.png'), src)
    im = Image.open(src).convert('RGBA'); h = im.width // 2
    cells = [im.crop((x * h, y * h, x * h + h, y * h + h)) for y in range(2) for x in range(2)]
    R = random.Random(4); N = 1024
    out = Image.new('RGBA', (N * 2, N * 2))
    for k in range(4):
        c = Image.new('RGBA', (N, N)); dr = ImageDraw.Draw(c)
        spots = []
        for i in range(26):
            t = R.uniform(0.12, 0.9); a = R.uniform(-1.25, 1.25)
            r = N * 0.40 * math.sqrt(R.random()) * (1.15 - abs(t - 0.55))
            p0 = (N / 2, N * (1 - t * 0.55)); p1 = (p0[0] + math.sin(a) * r, p0[1] - math.cos(a) * r * 0.75)
            dr.line([(N / 2, N), p0, p1], fill=(58, 46, 34, 255), width=5); spots.append((p1, a))
        for (x, y), a in spots:
            s = int(h * R.uniform(0.42, 0.60)); q = cells[R.randrange(4)].resize((s, s), Image.LANCZOS)
            if R.random() < .5: q = q.transpose(Image.FLIP_LEFT_RIGHT)
            q = q.rotate(-math.degrees(a) + R.uniform(-30, 30), expand=True, resample=Image.BICUBIC)
            v = R.uniform(0.62, 1.12); arr = np.asarray(q).astype(np.float32); arr[..., :3] *= v
            q = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8))
            c.alpha_composite(q, (int(max(0, min(N - q.width, x - q.width / 2))), int(max(0, min(N - q.height, y - q.height / 2)))))
        out.paste(c, ((k % 2) * N, (k // 2) * N))
    bleed(out).save(os.path.join(D, 'leaf_spray.png'))

def grass():
    R = random.Random(9); S = 4; N = 512
    out = Image.new('RGBA', (N * 2, N * 2))
    for k in range(4):
        c = Image.new('RGBA', (N * 2, N * 2)); dr = ImageDraw.Draw(c); M = N * 2
        for i in range(70):
            x0 = M * (0.5 + R.gauss(0, 0.17)); lean = R.gauss(0, 0.30) + (x0 / M - 0.5) * 0.9
            L = M * R.uniform(0.45, 0.97); w0 = R.uniform(9, 17); g = R.uniform(120, 235)
            pts = []
            for j in range(9):
                t = j / 8; pts.append((x0 + lean * L * t * t * 0.75, M - L * t * (1 - 0.12 * abs(lean) * t), w0 * (1 - t) ** 0.7 + 1.5))
            for j in range(8):
                (xa, ya, wa), (xb, yb, wb) = pts[j], pts[j + 1]
                v = int(g * (0.5 + 0.5 * min(1, (j + 1) / 5)))
                dr.polygon([(xa - wa / 2, ya), (xa + wa / 2, ya), (xb + wb / 2, yb), (xb - wb / 2, yb)], fill=(v, v, int(v * 0.96), 255))
            if R.random() < 0.25:       # seed head
                x, y, _ = pts[-1]; dr.ellipse([x - 9, y - 26, x + 9, y + 34], fill=(int(g), int(g * 0.93), int(g * 0.75), 255))
        out.paste(c.resize((N, N), Image.LANCZOS), ((k % 2) * N, (k // 2) * N))
    bleed(out).save(os.path.join(D, 'grass_tuft.png'))
leaves(); grass()
