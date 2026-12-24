"""Buildings and structures as .glb into assets/env/struct/.
Run: tools/blender/world_blender.sh tools/blender/world_structures.py
Blender axes: +X east, -Y south (Godot +Z), Z up. The game camera sees the south (-Y) and east (+X) faces,
so doors, windows and detail go there. Each file holds child objects: "main" (always shown), "extra" (roof,
props: hidden when destroyed), "wreck" (shown when destroyed), "glow" (emissive parts).
Material slots are names only; scripts/world/structures.gd assigns the PBR materials."""
import bpy, bmesh, math, random, os
from mathutils import Vector, Matrix

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'assets', 'env', 'struct')
os.makedirs(OUT, exist_ok=True)
TILE = {'planks': 2.0, 'planks_dark': 2.0, 'rust': 2.2, 'roof': 2.4, 'panel': 2.5, 'concrete': 3.0, 'brick': 2.0,
        'sandbag': 0.7, 'canvas': 1.2, 'rock': 2.0, 'bark': 1.6, 'dirt': 2.5, 'solar': 1.6, 'crystal': 1.0,
        'dmetal': 1.8, 'dplate': 2.2, 'slag': 2.4, 'bconc': 3.0, 'cable': 0.5, 'hot': 1.0, 'banner': 1.0,
        'glow': 1.0, 'dark': 1.0, 'char': 2.0, 'steel': 1.5}
R = random.Random(11)
R2 = random.Random(5)     # separate stream: brightness only, does not disturb the layouts

class Part:
    grime = True
    def __init__(self, name):
        self.name = name; self.bm = bmesh.new(); self.mats = []
        self.pv = self.bm.faces.layers.float.new('pv')      # per-piece brightness: no two boards alike
    def mi(self, m):
        if m not in self.mats: self.mats.append(m)
        return self.mats.index(m)
    def _add(self, geom_verts, mat, M, smooth=False):
        bmesh.ops.transform(self.bm, matrix=M, verts=geom_verts)
        idx = self.mi(mat); shade = R2.uniform(0.66, 1.0)
        fs = set()
        for v in geom_verts:
            for f in v.link_faces: fs.add(f)
        for f in fs:
            f.material_index = idx; f.smooth = smooth; f[self.pv] = shade
    def box(self, c, size, mat, rz=0.0, rx=0.0, ry=0.0):
        r = bmesh.ops.create_cube(self.bm, size=1.0)
        M = Matrix.Translation(c) @ Matrix.Rotation(rz, 4, 'Z') @ Matrix.Rotation(ry, 4, 'Y') @ Matrix.Rotation(rx, 4, 'X') @ Matrix.Diagonal((*size, 1))
        self._add(r['verts'], mat, M)
    def cyl(self, a, b, r0, mat, r1=None, seg=8, smooth=True):
        a = Vector(a); b = Vector(b); d = b - a
        r = bmesh.ops.create_cone(self.bm, cap_ends=True, segments=seg, radius1=r0, radius2=r0 if r1 is None else r1, depth=d.length)
        M = Matrix.Translation((a + b) / 2) @ d.to_track_quat('Z', 'Y').to_matrix().to_4x4()
        self._add(r['verts'], mat, M, smooth)
    def bag(self, c, rz=0.0, s=1.0, mat='sandbag'):
        r = bmesh.ops.create_uvsphere(self.bm, u_segments=8, v_segments=5, radius=0.5)
        for v in r['verts']:
            n = v.co.normalized()
            v.co = Vector([math.copysign(abs(k) ** 0.55, k) * 0.5 for k in n])     # rounded box: a stuffed bag
        j = R.uniform(0.9, 1.1)
        M = Matrix.Translation(c) @ Matrix.Rotation(rz + R.uniform(-.12, .12), 4, 'Z') @ Matrix.Diagonal((0.62 * s * j, 0.34 * s, 0.2 * s, 1))
        self._add(r['verts'], mat, M, True)
    def blob(self, c, size, mat, seed=0, sub=2):
        r = bmesh.ops.create_icosphere(self.bm, subdivisions=sub, radius=1.0)
        rr = random.Random(seed)
        for v in r['verts']:
            v.co *= 1.0 + rr.uniform(-0.22, 0.22)
            v.co.z = max(v.co.z, -0.3)
        M = Matrix.Translation(c) @ Matrix.Rotation(rr.uniform(0, 6.28), 4, 'Z') @ Matrix.Diagonal((*size, 1))
        self._add(r['verts'], mat, M, True)
    def quad(self, pts, mat):
        vs = [self.bm.verts.new(p) for p in pts]
        f = self.bm.faces.new(vs); f.material_index = self.mi(mat)
        f2 = self.bm.faces.new(list(reversed([self.bm.verts.new(p) for p in pts]))); f2.material_index = self.mi(mat)
    def prism(self, base, top, r, mat, seg=6):
        """pointed crystal: hex prism from base to top with a tip"""
        base = Vector(base); top = Vector(top); d = top - base
        self.cyl(base, base + d * 0.78, r, mat, r * 0.85, seg, False)
        self.cyl(base + d * 0.78, top, r * 0.85, mat, 0.01, seg, False)
    def sandbag_wall(self, a, b, rows=3, s=1.0):
        a = Vector(a); b = Vector(b); d = b - a; L = d.length; ang = math.atan2(d.y, d.x)
        step = 0.6 * s
        for r in range(rows):
            n = max(1, int(L / step))
            off = 0.5 if r % 2 else 0.0
            for i in range(n - (1 if r % 2 else 0)):
                p = a + d * ((i + 0.5 + off) / n)
                self.bag((p.x, p.y, a.z + 0.1 * s + r * 0.19 * s), ang, s)
    def finish(self, parent=None):
        bm = self.bm
        bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
        bm.normal_update()
        uv = bm.loops.layers.uv.new('UVMap')
        col = bm.loops.layers.color.new('Col'); pv = bm.faces.layers.float.get('pv')
        for f in bm.faces:
            v = f[pv] or 0.85
            for l in f.loops:       # grime and damp near the ground, streaks of dirt
                c = l.vert.co; k = min(1.0, max(0.0, c.z / 0.9))
                n = 0.5 + 0.5 * math.sin(c.x * 5.1 + c.y * 3.7 + c.z * 0.6)
                b = v * (0.58 + 0.42 * k) * (0.9 + 0.1 * n) if self.grime else v
                l[col] = (b, b * (0.93 + 0.07 * k), b * (0.84 + 0.16 * k), 1.0)
        for f in bm.faces:
            t = TILE.get(self.mats[f.material_index], 2.0)
            n = f.normal
            for l in f.loops:
                c = l.vert.co
                if abs(n.z) > 0.7: l[uv].uv = (c.x / t, c.y / t)
                elif abs(n.x) > abs(n.y): l[uv].uv = (c.y / t, c.z / t)
                else: l[uv].uv = (c.x / t, c.z / t)
        me = bpy.data.meshes.new(self.name); bm.to_mesh(me); bm.free()
        for m in self.mats:
            me.materials.append(bpy.data.materials.get(m) or bpy.data.materials.new(m))
        ob = bpy.data.objects.new(self.name, me)
        bpy.context.scene.collection.objects.link(ob)
        if parent: ob.parent = parent
        return ob

def export(name, parts):
    root = bpy.data.objects.new(name, None)
    bpy.context.scene.collection.objects.link(root)
    obs = [p.finish(root) for p in parts if len(p.bm.faces) > 0]
    bpy.ops.object.select_all(action='DESELECT')
    for o in obs + [root]: o.select_set(True)
    bpy.context.view_layer.objects.active = root
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, name + '.glb'), use_selection=True, export_format='GLB',
                              export_yup=True, export_apply=True, export_tangents=True, export_vertex_color='ACTIVE')
    print('exported', name, sum(len(o.data.polygons) for o in obs), 'faces')
    for o in obs + [root]: bpy.data.objects.remove(o)

def parts():
    return Part('main'), Part('extra'), Part('wreck'), Part('glow')

def crate(p, c, s=0.8, rz=0.0, mat='planks'):
    p.box(c, (s, s, s * 0.8), mat, rz)
    for dz in (-0.3, 0.3):
        p.box((c[0], c[1], c[2] + dz * s), (s * 1.04, s * 1.04, 0.06), 'planks_dark', rz)

def drum(p, c, mat='rust'):
    p.cyl((c[0], c[1], c[2]), (c[0], c[1], c[2] + 0.9), 0.3, mat, seg=12)

def rubble(p, c, r, n, mats=('concrete', 'brick', 'char'), seed=1):
    rr = random.Random(seed)
    for i in range(n):
        a = rr.uniform(0, 6.28); d = rr.uniform(0, r)
        s = rr.uniform(0.15, 0.5)
        p.blob((c[0] + math.cos(a) * d, c[1] + math.sin(a) * d, c[2] + s * 0.2), (s, s * rr.uniform(0.6, 1), s * 0.55), rr.choice(mats), seed * 31 + i, 1)

def gable_roof(p, c, w, d, rise, mat='roof', over=0.4, patch=True):
    """ridge along X. w along X, d along Y."""
    x0, x1 = c[0] - w / 2 - over, c[0] + w / 2 + over
    for side in (-1, 1):
        y_e = c[1] + side * (d / 2 + over); z_e = c[2] - over * rise / (d / 2)
        slope = math.atan2(rise, d / 2)
        mid = ((x0 + x1) / 2, c[1] + side * (d / 4 + over / 2), c[2] + rise / 2 - over * rise / d)
        L = math.hypot(d / 2 + over, rise + over * rise / (d / 2))
        p.box(mid, (x1 - x0, L, 0.05), mat, 0, -side * slope)
        if patch:
            for k in range(3):
                px = R.uniform(x0 + 0.8, x1 - 0.8); t = R.uniform(0.2, 0.8)
                py = c[1] + side * (d / 2 + over) * t; pz = c[2] + rise * (1 - t) + 0.035 - over * rise / d * t
                p.box((px, py, pz), (R.uniform(0.8, 1.4), R.uniform(0.7, 1.1), 0.03), 'rust', R.uniform(-.1, .1), -side * slope)
    p.cyl((x0, c[1], c[2] + rise + 0.04), (x1, c[1], c[2] + rise + 0.04), 0.07, 'rust', seg=6)

def ub_hq():
    m, e, w, g = parts()
    W, D, H = 7.0, 4.6, 2.5
    # log foundation + plank walls with visible posts
    for x in (-W / 2, W / 2):
        m.cyl((x, -D / 2 - 0.3, 0.2), (x, D / 2 + 0.3, 0.2), 0.2, 'bark')
    m.box((0, 0, 0.42), (W, D, 0.12), 'planks_dark')
    m.box((0, 0, 0.48 + H / 2), (W, D, H), 'planks')
    for x in (-W / 2, -W / 6, W / 6, W / 2):
        m.box((x, -D / 2 - 0.03, 0.48 + H / 2), (0.16, 0.1, H), 'planks_dark')
    for y in (-D / 2, 0, D / 2):
        m.box((W / 2 + 0.03, y, 0.48 + H / 2), (0.1, 0.16, H), 'planks_dark')
    # door (south), windows with shutters (south + east)
    m.box((-1.2, -D / 2 - 0.04, 1.5), (1.0, 0.08, 2.0), 'dark')
    m.box((-1.85, -D / 2 - 0.35, 1.5), (0.08, 0.7, 2.0), 'planks_dark', 0.3)
    for (cx, cy, sx, sy) in ((1.6, -D / 2 - 0.04, 1.0, 0.08), (W / 2 + 0.04, -0.9, 0.08, 1.0), (W / 2 + 0.04, 1.1, 0.08, 0.8)):
        m.box((cx, cy, 2.0), (sx, sy, 0.8), 'dark')
        m.box((cx, cy, 2.46), (sx * 1.2 + 0.05, sy * 1.2 + 0.05, 0.08), 'planks_dark')
    # porch
    m.box((-1.2, -D / 2 - 0.9, 0.3), (2.4, 1.6, 0.1), 'planks_dark')
    for x in (-2.3, -0.1):
        e.cyl((x, -D / 2 - 1.6, 0.3), (x, -D / 2 - 1.6, 2.7), 0.07, 'bark')
    e.box((-1.2, -D / 2 - 0.95, 2.75), (2.7, 1.9, 0.05), 'rust', 0, 0.18)
    gable_roof(e, (0, 0, 0.48 + H), W, D, 1.3)
    # gable ends
    for x in (-W / 2, W / 2):
        for i in range(5):
            hh = 1.3 * (1 - i / 5.0)
            e.box((x, 0, 0.48 + H + 1.3 * i / 5.0 + 0.13), (0.1, D * (1 - i / 5.0), 0.27), 'planks')
    # radio mast with cloth strips, camo net lean-to on the east side
    e.cyl((W / 2 - 0.5, D / 2 - 0.4, 0), (W / 2 - 0.5, D / 2 - 0.4, 7.5), 0.05, 'steel', seg=6)
    e.cyl((W / 2 - 1.0, D / 2 - 0.4, 6.6), (W / 2, D / 2 - 0.4, 6.6), 0.025, 'steel', seg=5)
    for i, col in enumerate(('canvas', 'canvas')):
        e.quad([(W / 2 - 0.5, D / 2 - 0.4, 5.6 - i * 0.6), (W / 2 + 0.5, D / 2 - 0.2, 5.5 - i * 0.6), (W / 2 + 0.5, D / 2 - 0.2, 5.2 - i * 0.6), (W / 2 - 0.5, D / 2 - 0.4, 5.3 - i * 0.6)], col)
    for (x, y) in ((W / 2 + 2.6, -1.8), (W / 2 + 2.6, 1.4)):
        e.cyl((x, y, 0), (x, y, 1.9), 0.06, 'bark')
    e.quad([(W / 2, -2.2, 2.7), (W / 2 + 2.9, -2.1, 1.9), (W / 2 + 2.9, 1.7, 1.9), (W / 2, 1.8, 2.7)], 'canvas')
    crate(e, (W / 2 + 1.2, -1.2, 0.35), 0.8, 0.2); crate(e, (W / 2 + 1.5, -0.2, 0.3), 0.7, -0.3); crate(e, (W / 2 + 1.25, -1.15, 1.0), 0.55, 0.5)
    drum(e, (W / 2 + 1.0, 1.0, 0)); drum(e, (W / 2 + 1.7, 1.2, 0), 'steel')
    # sandbag emplacement south-east
    e.sandbag_wall((0.6, -D / 2 - 2.4, 0), (3.6, -D / 2 - 2.4, 0), 3)
    e.sandbag_wall((3.8, -D / 2 - 2.3, 0), (4.6, -D / 2 - 0.6, 0), 3)
    # log pile
    for i in range(4):
        e.cyl((-W / 2 - 1.6, -1.5 + 0.0, 0.16 + (i // 3) * 0.3), (-W / 2 - 1.6 + 0.0, 1.5, 0.16 + (i // 3) * 0.3), 0.15, 'bark') if i == 3 else \
            e.cyl((-W / 2 - 1.9 + i * 0.32, -1.5, 0.16), (-W / 2 - 1.9 + i * 0.32, 1.5, 0.16), 0.15, 'bark')
    # wreck: burnt stubs, fallen sheets
    for i in range(14):
        x = -W / 2 + W * i / 13.0
        w.box((x, -D / 2, 0.5 + R.uniform(0.2, 0.9) / 2), (0.5, 0.12, R.uniform(0.4, 1.6)), 'char', R.uniform(-.05, .05), R.uniform(-.15, .15))
        w.box((x, D / 2, 0.5 + R.uniform(0.2, 0.9) / 2), (0.5, 0.12, R.uniform(0.4, 1.9)), 'char', R.uniform(-.05, .05), R.uniform(-.15, .15))
    for i in range(5):
        w.box((R.uniform(-2.5, 2.5), R.uniform(-1.5, 1.5), 0.7 + i * 0.08), (R.uniform(1.5, 2.6), R.uniform(1.0, 1.8), 0.05), 'rust', R.uniform(0, 3), R.uniform(-.4, .4), R.uniform(-.3, .3))
    for i in range(6):
        w.box((R.uniform(-3, 3), R.uniform(-2, 2), 0.7), (0.14, R.uniform(1.5, 3.5), 0.14), 'char', R.uniform(0, 3), R.uniform(-.5, .5))
    w.box((0, 0, 0.42), (W, D, 0.12), 'char')
    rubble(w, (0, 0, 0.5), 3.0, 14, ('char', 'char', 'rust'), 3)
    export('ub_hq', [m, e, w, g])

def ub_post():
    m, e, w, g = parts()
    for (x, y) in ((-1, -1), (1, -1), (-1, 1), (1, 1)):
        m.cyl((x * 1.15, y * 1.15, 0), (x * 1.0, y * 1.0, 3.3), 0.1, 'bark')
    # platform: joists, separate floor boards
    for y in (-1.0, 0.0, 1.0):
        m.box((0, y, 3.2), (2.9, 0.12, 0.14), 'bark')
    for i in range(10):
        m.box((-1.24 + i * 0.275, 0, 3.31), (0.25, R.uniform(2.6, 2.9), 0.05), 'planks_dark', R.uniform(-.02, .02))
    # breastwork of uneven boards with gaps, on all four sides
    for side in range(4):
        for i in range(9):
            t = -1.16 + i * 0.29
            hh = R.uniform(0.75, 1.0)
            c = {0: (t, -1.28), 1: (1.28, t), 2: (t, 1.28), 3: (-1.28, t)}[side]
            sz = (0.25, 0.05, hh) if side in (0, 2) else (0.05, 0.25, hh)
            if R.random() < 0.9:
                m.box((c[0], c[1], 3.3 + hh / 2), sz, 'planks' if R.random() < .6 else 'planks_dark', 0, R.uniform(-.03, .03), R.uniform(-.03, .03))
        for z in (3.5, 4.1):
            c = {0: (0, -1.33), 1: (1.33, 0), 2: (0, 1.33), 3: (-1.33, 0)}[side]
            m.box((c[0], c[1], z), (2.7, 0.05, 0.1) if side in (0, 2) else (0.05, 2.7, 0.1), 'planks_dark')
    for (x, y) in ((-1, -1), (1, -1), (-1, 1), (1, 1)):
        e.cyl((x * 1.2, y * 1.2, 3.2), (x * 1.2, y * 1.2, 5.35 + (0.35 if y > 0 else 0.0)), 0.06, 'bark', seg=6)
    # roof: rafters and overlapping rusty sheets, a tarp thrown over one corner and hanging down
    for x in (-1.2, 0, 1.2):
        e.cyl((x, -1.75, 5.2), (x, 1.75, 5.83), 0.05, 'bark', seg=6)
    for i in range(4):
        for j in range(2):
            e.box((-1.3 + i * 0.86, -0.85 + j * 1.6, 5.42 + j * 0.29 + (i % 2) * 0.03), (0.95, 1.85, 0.03), 'roof' if (i + j) % 3 else 'rust', R.uniform(-.05, .05), 0.18)
    e.quad([(0.3, -1.85, 5.30), (1.85, -1.85, 5.32), (1.85, 0.5, 5.75), (0.5, 0.4, 5.72)], 'canvas')
    e.quad([(1.86, -1.7, 5.3), (1.8, -1.55, 4.2), (1.76, 0.0, 4.35), (1.86, 0.4, 5.7)], 'canvas')
    for k, x in enumerate((-0.9, -0.2, 0.5)):
        e.box((x, -1.0 + 0.5 * k, 5.50 + 0.09 * k), (0.34, 0.22, 0.12), 'rock', x)          # stones holding the sheets
    # braces on both visible sides, girts, lashings
    for (za, zb) in ((0.35, 1.75), (1.75, 3.1)):
        m.cyl((-1.13, -1.2, za), (1.1, -1.16, zb), 0.05, 'bark', seg=6); m.cyl((1.13, -1.2, za), (-1.1, -1.16, zb), 0.05, 'bark', seg=6)
        m.cyl((1.2, -1.13, za), (1.16, 1.1, zb), 0.05, 'bark', seg=6); m.cyl((1.2, 1.13, za), (1.16, -1.1, zb), 0.05, 'bark', seg=6)
        m.cyl((-1.35, -1.14, zb), (1.35, -1.14, zb), 0.055, 'bark', seg=6); m.cyl((1.14, -1.35, zb), (1.14, 1.35, zb), 0.055, 'bark', seg=6)
    for (x, y) in ((-1, -1), (1, -1), (1, 1)):
        for z in (0.35, 1.75, 3.05):
            m.cyl((x * 1.12, y * 1.12, z - 0.08), (x * 1.11, y * 1.11, z + 0.08), 0.14, 'canvas', seg=8)
    # ladder (south)
    for x in (-0.25, 0.25):
        m.cyl((x - 0.6, -2.1, 0), (x - 0.6, -1.35, 3.9), 0.045, 'bark', seg=5)
    for i in range(9):
        z = 0.4 + i * 0.4
        m.cyl((-0.9, -2.1 + 0.75 * z / 3.9, z), (-0.3, -2.1 + 0.75 * z / 3.9, z), 0.032, 'bark', seg=5)
    # banner, lamp, talisman cords, stores under the platform
    e.cyl((-1.2, 1.2, 5.6), (-1.2, 1.2, 7.4), 0.035, 'bark', seg=5)
    e.quad([(-1.2, 1.2, 7.3), (0.0, 1.05, 7.15), (0.1, 1.05, 6.5), (-1.2, 1.2, 6.45)], 'banner')
    g.prism((0.9, -1.36, 4.55), (0.9, -1.36, 4.95), 0.07, 'crystal', 6)
    e.cyl((0.9, -1.36, 4.9), (0.9, -1.5, 5.3), 0.012, 'bark', seg=4)
    crate(e, (0.45, -0.4, 0.35), 0.75, 0.3); crate(e, (-0.4, 0.3, 0.3), 0.65, -0.2); drum(e, (0.6, 0.6, 0), 'rust')
    crate(e, (1.9, 2.0, 0.3), 0.65, 0.5)
    e.sandbag_wall((-1.9, -2.3, 0), (1.9, -2.3, 0), 3)
    e.sandbag_wall((2.2, -2.1, 0), (2.2, 1.6, 0), 3)
    e.sandbag_wall((-1.2, -1.15, 3.35), (1.2, -1.15, 3.35), 1, 0.8)
    for (x, y) in ((-1, -1), (1, -1), (1, 1)):
        w.cyl((x * 1.15, y * 1.15, 0), (x * 1.3, y * 1.0, R.uniform(0.8, 1.7)), 0.1, 'char')
    w.cyl((-1.3, 1.2, 0.15), (1.8, -0.4, 0.3), 0.1, 'char')
    w.box((0.3, 0.2, 0.3), (2.3, 1.6, 0.08), 'char', 0.5, 0.15)
    w.box((-0.5, -0.8, 0.45), (1.6, 1.4, 0.04), 'rust', 1.1, -0.2)
    for i in range(10):
        w.bag((R.uniform(-2.2, 2.2), R.uniform(-2.4, -1.4), 0.1), R.uniform(0, 3))
    export('ub_post', [m, e, w, g])

def module(p, g, c, size, glow_side=True):
    x, y, z = c; sx, sy, sz = size
    p.box((x, y, z + sz / 2), size, 'panel')
    p.box((x, y, z + 0.08), (sx + 0.12, sy + 0.12, 0.16), 'steel')
    p.box((x, y, z + sz + 0.04), (sx + 0.12, sy + 0.12, 0.1), 'steel')
    n = max(1, int(sx / 1.6))
    for i in range(n + 1):
        px = x - sx / 2 + sx * i / n
        p.box((px, y - sy / 2 - 0.02, z + sz / 2), (0.08, 0.06, sz), 'steel')
    if glow_side:
        g.box((x, y - sy / 2 - 0.03, z + sz - 0.35), (sx * 0.8, 0.04, 0.07), 'glow')
        g.box((x + sx / 2 + 0.03, y, z + sz - 0.35), (0.04, sy * 0.8, 0.07), 'glow')

def cc_hq():
    m, e, w, g = parts()
    m.box((0, 0, 0.1), (11.0, 8.0, 0.2), 'concrete')
    module(m, g, (-1.2, 0.6, 0.2), (7.0, 4.4, 3.0))
    module(m, g, (3.6, -1.2, 0.2), (3.2, 3.6, 2.3))
    # door + ramp south, window band east
    m.box((-2.0, -1.63, 1.3), (1.2, 0.06, 2.1), 'dark')
    g.box((-2.0, -1.66, 2.45), (1.2, 0.04, 0.06), 'glow')
    m.box((-2.0, -2.4, 0.25), (1.6, 1.4, 0.1), 'steel', 0, -0.08)
    m.box((5.23, -1.2, 1.5), (0.06, 2.4, 0.6), 'dark')
    m.box((0.6, -1.63, 2.0), (2.2, 0.06, 0.6), 'dark')
    # roof: solar array, vents, dish, mast
    for i in range(4):
        for j in range(2):
            e.box((-3.6 + i * 1.55, 1.6 - j * 1.5, 3.55), (1.4, 1.3, 0.06), 'solar', 0, -0.28)
            e.box((-3.6 + i * 1.55, 1.95 - j * 1.5, 3.4), (0.06, 0.06, 0.3), 'steel')
    e.box((1.3, -0.8, 3.5), (1.0, 0.8, 0.5), 'steel')
    e.cyl((3.6, -1.2, 2.5), (3.6, -1.2, 3.4), 0.08, 'steel', seg=6)
    e.cyl((3.6, -1.35, 3.6), (3.75, -1.9, 4.1), 0.95, 'panel', 0.08, 16)      # dish
    e.cyl((3.75, -1.9, 4.1), (3.9, -2.45, 4.6), 0.02, 'steel', seg=5)
    e.cyl((-4.2, 2.3, 3.3), (-4.2, 2.3, 8.2), 0.06, 'steel', seg=6)
    g.box((-4.2, 2.3, 8.3), (0.16, 0.16, 0.2), 'glow')
    for z in (5.0, 6.5):
        e.cyl((-4.6, 2.3, z), (-3.8, 2.3, z), 0.02, 'steel', seg=5)
    # yard: cable drum, crates, barrier
    e.cyl((4.0, 2.6, 0.75), (4.9, 2.6, 0.75), 0.55, 'planks', seg=14)
    crate(e, (2.6, 2.8, 0.55), 0.8, 0.1, 'panel'); crate(e, (1.6, 2.9, 0.5), 0.7, 0.3, 'panel')
    jersey(e, (4.6, -3.6, 0.2), 0.0); jersey(e, (-4.8, -3.4, 0.2), 0.2)
    # wreck
    w.box((0, 0, 0.1), (11.0, 8.0, 0.2), 'concrete')
    for i in range(9):
        w.box((R.uniform(-4.5, 4.5), R.uniform(-2.5, 2.5), R.uniform(0.5, 1.3)), (R.uniform(1.2, 2.6), 0.08, R.uniform(1.0, 2.4)), 'char' if i % 2 else 'panel', R.uniform(0, 3.1), R.uniform(-.6, .6), R.uniform(-.3, .3))
    for i in range(6):
        w.box((R.uniform(-4, 4), R.uniform(-2, 2), 0.4), (0.12, 0.12, R.uniform(1.0, 2.8)), 'steel', R.uniform(0, 3), R.uniform(-.9, .9), R.uniform(-.5, .5))
    rubble(w, (0, 0, 0.2), 4.5, 22, ('concrete', 'char', 'steel'), 5)
    export('cc_hq', [m, e, w, g])

def jersey(p, c, rz, L=2.0):
    x, y, z = c
    p.box((x, y, z + 0.12), (L, 0.6, 0.24), 'concrete', rz)
    p.box((x, y, z + 0.5), (L, 0.32, 0.6), 'concrete', rz)
    p.box((x, y, z + 0.85), (L, 0.2, 0.14), 'concrete', rz)

def cc_post():
    m, e, w, g = parts()
    m.box((0, 0, 0.08), (4.6, 4.2, 0.16), 'concrete')
    module(m, g, (-0.4, 0.4, 0.16), (3.0, 2.4, 2.4))
    m.box((-0.6, -0.83, 1.2), (0.9, 0.06, 1.9), 'dark')
    e.box((-0.4, 0.4, 2.75), (1.4, 1.3, 0.06), 'solar', 0, -0.28)
    e.cyl((1.7, 1.5, 0.16), (1.7, 1.5, 6.0), 0.06, 'steel', seg=6)
    e.box((1.7, 1.5, 5.4), (0.5, 0.3, 0.4), 'steel')
    # lattice mast, dishes and guy wires
    for (dx, dy) in ((-.22, -.22), (.22, -.22), (0, .26)):
        e.cyl((1.7 + dx, 1.5 + dy, 0.16), (1.7 + dx * .5, 1.5 + dy * .5, 5.2), 0.03, 'steel', seg=5)
    for i in range(9):
        z = 0.5 + i * 0.52; q = 1 if i % 2 else -1
        e.cyl((1.7 - .2 * q, 1.29, z), (1.7 + .2 * q, 1.3, z + 0.5), 0.018, 'steel', seg=4); e.cyl((1.9, 1.3 + .1 * q, z), (1.75, 1.6 - .1 * q, z + 0.5), 0.018, 'steel', seg=4)
    e.cyl((1.75, 1.15, 4.3), (1.85, 0.95, 4.35), 0.42, 'steel', 0.05, 14); e.cyl((2.0, 1.5, 3.6), (2.2, 1.45, 3.62), 0.3, 'steel', 0.04, 12)
    for (x, y) in ((-1.8, 1.9), (2.2, -2.0), (2.3, 2.0)):
        e.cyl((1.7, 1.5, 5.0), (x, y, 0.1), 0.012, 'steel', seg=4)
    # wall: seams, corner posts, louvred vents, conduit, hazard band, canopy over the door
    for x in (-1.9, 1.1):
        for y in (-0.8, 1.6):
            m.box((x, y, 1.36), (0.14, 0.14, 2.5), 'steel')
    for z in (0.95, 1.75):
        m.box((-0.4, -0.815, z), (3.0, 0.02, 0.03), 'dark'); m.box((1.115, 0.4, z), (0.02, 2.4, 0.03), 'dark')
    for i in range(6):
        m.box((0.55, -0.84, 1.0 + i * 0.09), (0.7, 0.06, 0.05), 'steel', 0, 0.5); m.box((1.13, 0.6, 0.6 + i * 0.09), (0.06, 0.8, 0.05), 'steel', 0, 0, 0.5)
    m.cyl((1.16, 1.25, 0.2), (1.16, 1.25, 2.5), 0.04, 'steel', seg=6); m.cyl((1.16, 1.25, 2.3), (1.7, 1.4, 2.3), 0.04, 'steel', seg=6)
    e.box((-0.6, -1.15, 2.25), (1.3, 0.75, 0.05), 'steel', 0, 0.12)
    m.box((-0.6, -1.35, 0.2), (1.1, 1.0, 0.08), 'steel')
    # roof plant and railing, stores in the yard
    e.box((-1.4, 0.9, 2.85), (0.7, 0.7, 0.4), 'steel'); e.cyl((-1.4, 0.9, 3.05), (-1.4, 0.9, 3.09), 0.26, 'dark', seg=12)
    e.box((0.65, 1.1, 2.8), (0.5, 0.5, 0.3), 'panel')
    for (x, y) in ((-1.85, -0.75), (-0.4, -0.75), (1.05, -0.75), (1.05, 0.4), (1.05, 1.55)):
        e.cyl((x, y, 2.6), (x, y, 3.25), 0.02, 'steel', seg=5)
    e.cyl((-1.85, -0.75, 3.25), (1.05, -0.75, 3.25), 0.02, 'steel', seg=5); e.cyl((1.05, -0.75, 3.25), (1.05, 1.55, 3.25), 0.02, 'steel', seg=5)
    crate(e, (1.75, -1.3, 0.5), 0.65, 0.2, 'steel'); crate(e, (1.75, -1.25, 1.05), 0.45, -0.3, 'panel')
    e.cyl((-2.0, -1.5, 0.45), (-1.5, -1.6, 0.45), 0.3, 'planks', seg=12)
    g.box((1.7, 1.5, 6.1), (0.14, 0.14, 0.2), 'glow')
    jersey(e, (0.2, -2.4, 0.0), 0.0); jersey(e, (2.6, -0.6, 0.0), 1.5708)
    w.box((0, 0, 0.08), (4.6, 4.2, 0.16), 'concrete')
    for i in range(5):
        w.box((R.uniform(-1.5, 1.5), R.uniform(-1, 1), R.uniform(0.4, 0.9)), (R.uniform(1.0, 2.0), 0.08, R.uniform(0.8, 1.8)), 'char' if i % 2 else 'panel', R.uniform(0, 3.1), R.uniform(-.6, .6), R.uniform(-.3, .3))
    w.cyl((1.7, 1.5, 0.16), (0.2, -1.6, 0.5), 0.06, 'steel', seg=6)
    rubble(w, (0, 0, 0.2), 1.8, 9, ('concrete', 'char', 'steel'), 6)
    export('cc_post', [m, e, w, g])

def ub_tunnel_entrance():
    m, e, w, g = parts()
    # spoil ring + dark pit, timber frame, open trapdoor, ladder
    for i in range(9):
        a = i * 0.7 + 0.4
        m.blob((math.cos(a) * 1.25, math.sin(a) * 1.25, 0.05), (0.75, 0.6, 0.38), 'dirt', 40 + i, 2)
    m.cyl((0, 0, -0.9), (0, 0, 0.06), 0.85, 'dark', seg=14)
    for (x, y) in ((-0.8, -0.8), (0.8, -0.8), (-0.8, 0.8), (0.8, 0.8)):
        m.cyl((x, y, -0.2), (x, y, 0.5), 0.09, 'bark')
    for (a, b) in (((-0.9, -0.8, 0.5), (0.9, -0.8, 0.5)), ((-0.9, 0.8, 0.5), (0.9, 0.8, 0.5)), ((-0.8, -0.9, 0.42), (-0.8, 0.9, 0.42)), ((0.8, -0.9, 0.42), (0.8, 0.9, 0.42))):
        m.cyl(a, b, 0.08, 'bark')
    e.box((-0.85, 0.0, 1.15), (0.08, 1.6, 1.5), 'planks', 0, 0, -0.35)       # trapdoor propped open
    e.box((-0.95, 0.0, 1.15), (0.06, 1.7, 0.12), 'planks_dark', 0, 0, -0.35)
    for y in (-0.2, 0.2):
        e.cyl((0.45, y, -0.8), (0.6, y, 0.9), 0.03, 'bark', seg=5)
    for i in range(4):
        e.cyl((0.47 + i * 0.035, -0.2, -0.5 + i * 0.35), (0.47 + i * 0.035, 0.2, -0.5 + i * 0.35), 0.022, 'bark', seg=5)
    e.quad([(0.9, -0.9, 0.55), (2.1, -1.4, 0.05), (2.3, 0.3, 0.05), (0.9, 0.9, 0.55)], 'canvas')
    crate(e, (-1.9, -1.2, 0.3), 0.6, 0.4)
    # wreck: collapsed, filled in
    for i in range(11):
        a = i * 0.6
        w.blob((math.cos(a) * 0.8, math.sin(a) * 0.8, 0.0), (0.8, 0.7, 0.3), 'dirt', 60 + i, 2)
    w.blob((0, 0, -0.1), (1.0, 1.0, 0.3), 'dirt', 77, 2)
    for i in range(4):
        w.cyl((R.uniform(-1, 1), R.uniform(-1, 1), 0.1), (R.uniform(-1.5, 1.5), R.uniform(-1.5, 1.5), 0.5), 0.08, 'char')
    export('ub_tunnel_entrance', [m, e, w, g])

def cc_seismic_sensor():
    m, e, w, g = parts()
    for i in range(3):
        a = i * 2.094 + 0.5
        m.cyl((math.cos(a) * 0.55, math.sin(a) * 0.55, 0.0), (0, 0, 0.75), 0.025, 'steel', seg=6)
        m.cyl((math.cos(a) * 0.55, math.sin(a) * 0.55, 0.0), (math.cos(a) * 0.55, math.sin(a) * 0.55, -0.25), 0.03, 'steel', 0.005, 6)
    m.cyl((0, 0, -0.4), (0, 0, 0.75), 0.04, 'steel', seg=8)
    m.cyl((0, 0, 0.72), (0, 0, 0.95), 0.17, 'panel', seg=12)
    g.cyl((0, 0, 0.95), (0, 0, 0.99), 0.12, 'glow', seg=12)
    e.cyl((0, 0, 0.95), (0, 0, 1.6), 0.012, 'steel', seg=5)
    g.box((0, 0, 1.62), (0.05, 0.05, 0.06), 'glow')
    e.cyl((0.12, -0.12, 1.02), (0.22, -0.22, 1.16), 0.14, 'panel', 0.02, 10)
    m.box((0.5, 0.3, 0.1), (0.3, 0.22, 0.2), 'panel', 0.4)
    w.cyl((0, 0, 0.05), (0.7, 0.3, 0.12), 0.04, 'steel', seg=8)
    w.cyl((-0.3, 0.2, 0.03), (0.2, -0.5, 0.05), 0.025, 'steel', seg=6)
    w.cyl((0.6, 0.25, 0.08), (0.75, 0.35, 0.2), 0.17, 'char', seg=12)
    export('cc_seismic_sensor', [m, e, w, g])

def ub_crystal():
    m, e, w, g = parts()
    for i in range(8):
        a = i * 0.8
        m.blob((math.cos(a) * 0.55, math.sin(a) * 0.55, 0.05), (0.36, 0.3, 0.24), 'rock', 90 + i, 2)
    m.blob((0, 0, 0.12), (0.5, 0.5, 0.3), 'rock', 99, 2)
    g.prism((0, 0, 0.2), (0.05, 0.02, 2.0), 0.2, 'crystal')
    for i in range(6):
        a = i * 1.05 + 0.3; l = R.uniform(0.7, 1.3); t = R.uniform(0.25, 0.6)
        g.prism((math.cos(a) * 0.2, math.sin(a) * 0.2, 0.2), (math.cos(a) * (0.2 + l * math.sin(t)), math.sin(a) * (0.2 + l * math.sin(t)), 0.2 + l * math.cos(t)), R.uniform(0.08, 0.13), 'crystal')
    # prayer sticks with cloth strips
    for i in range(3):
        a = i * 2.1 + 1.0
        x, y = math.cos(a) * 1.0, math.sin(a) * 1.0
        e.cyl((x, y, 0), (x * 1.05, y * 1.05, 1.5), 0.02, 'bark', seg=5)
        e.quad([(x * 1.05, y * 1.05, 1.45), (x * 1.05 + 0.3, y * 1.05 - 0.1, 1.3), (x * 1.05 + 0.3, y * 1.05 - 0.1, 1.15), (x * 1.05, y * 1.05, 1.3)], 'canvas')
    # wreck: cairn with stumps of crystal
    for i in range(8):
        a = i * 0.8
        w.blob((math.cos(a) * 0.6, math.sin(a) * 0.6, 0.05), (0.36, 0.3, 0.2), 'rock', 90 + i, 2)
    for i in range(4):
        a = i * 1.6
        w.prism((math.cos(a) * 0.15, math.sin(a) * 0.15, 0.1), (math.cos(a) * 0.25, math.sin(a) * 0.25, 0.45), 0.12, 'char')
    export('ub_crystal', [m, e, w, g])

# barricades (half walls) and the stronghold: tools/blender/structures_fort.py. They used to draw from R here, so a new
# export of 'base' shifts the small random offsets of trench_kit() and props() a little.

def ruin(name, seed, L):
    m, e, w, g = parts()
    rr = random.Random(seed)
    # an L-shaped corner of a brick house: jagged tops, window gaps, floor slab, rubble
    m.box((0, 0, 0.06), (L, L * 0.8, 0.12), 'concrete')
    def wall(ax, fixed, a0, a1, hmax):
        n = int((a1 - a0) / 0.5)
        for i in range(n):
            t = (i + 0.5) / n
            h = hmax * (0.25 + 0.75 * abs(math.sin(t * 3.1 + seed))) * rr.uniform(0.75, 1.0)
            p = a0 + (a1 - a0) * t
            window = 0.35 < (t * 3 % 1.0) < 0.65 and h > 1.9
            segs = [(0.0, min(h, 0.95)), (1.9, h)] if window else [(0.0, h)]
            for (z0, z1) in segs:
                if z1 - z0 < 0.1: continue
                c = (p, fixed, (z0 + z1) / 2 + 0.12) if ax == 'x' else (fixed, p, (z0 + z1) / 2 + 0.12)
                s = (0.5, 0.3, z1 - z0) if ax == 'x' else (0.3, 0.5, z1 - z0)
                m.box(c, s, 'brick')
    wall('x', L * 0.4 - 0.15, -L / 2, L / 2, rr.uniform(2.6, 4.2))        # north wall (faces the camera's south side inside)
    wall('y', -L / 2 + 0.15, -L * 0.4, L * 0.4, rr.uniform(2.2, 3.6))     # west wall
    if seed % 2 == 0:
        wall('x', -L * 0.4 + 0.15, -L / 2, -L / 2 + L * 0.45, 1.4)
    # fallen beams, rubble heaps along the walls
    for i in range(3):
        m.box((rr.uniform(-L / 3, L / 3), rr.uniform(-L / 4, L / 4), 0.3), (0.16, rr.uniform(1.8, 3.2), 0.16), 'char', rr.uniform(0, 3), rr.uniform(-.25, .25))
    rubble(m, (0, L * 0.25, 0.1), L * 0.4, 16, ('brick', 'concrete', 'brick'), seed)
    rubble(m, (-L * 0.3, -L * 0.1, 0.1), L * 0.3, 8, ('brick', 'concrete'), seed + 1)
    export(name, [m, e, w, g])

def bridge():
    m, e, w, g = parts()
    # one 4 m span along X, 4.6 m wide: log beams, plank deck, railings, pile bents into the river
    for y in (-1.9, -0.65, 0.65, 1.9):
        m.cyl((-2.0, y, -0.2), (2.0, y, -0.2), 0.16, 'bark')
    for i in range(13):
        x = -1.95 + i * 0.325
        m.box((x, 0, 0.0), (0.3, 4.7, 0.07), 'planks' if i % 3 else 'planks_dark', R.uniform(-.015, .015))
    for y in (-2.2, 2.2):
        for x in (-1.9, 0.0, 1.9):
            m.cyl((x, y, -0.2), (x, y, 1.05), 0.07, 'bark', seg=6)
        m.cyl((-2.0, y, 1.0), (2.0, y, 1.0), 0.06, 'bark', seg=6)
        m.cyl((-2.0, y, 0.55), (2.0, y, 0.55), 0.045, 'bark', seg=6)
    for y in (-1.8, 1.8):
        m.cyl((0, y, -4.0), (0, y, -0.2), 0.17, 'bark')
    m.cyl((0, -2.1, -1.2), (0, 2.1, -1.2), 0.11, 'bark')
    m.box((0, 0, -2.2), (0.1, 3.9, 0.14), 'planks_dark', 0, 0.55)
    # wreck: broken span
    for y in (-1.8, 1.8):
        w.cyl((0, y, -4.0), (0.1, y, R.uniform(-1.5, -0.6)), 0.17, 'char')
    for i in range(5):
        w.box((R.uniform(-1.8, 1.8), R.uniform(-2, 2), -1.9), (0.3, R.uniform(1.5, 3.0), 0.07), 'char', R.uniform(0, 3), R.uniform(-.4, .4), R.uniform(-.4, .4))
    export('bridge', [m, e, w, g])

def trench_kit():
    # revetment: 2 m of planked trench wall, origin at the wall base, wall faces +Y, boards uneven at the top
    m, e, w, g = parts()
    m.grime = False
    for i in range(6):
        L = R.uniform(1.9, 2.15)
        m.box((R.uniform(-.05, .05), -0.04 + R.uniform(-.015, .015), 0.13 + i * 0.255), (L, 0.055, 0.235), 'planks' if i % 2 else 'planks_dark', 0, R.uniform(-.05, .05), R.uniform(-.02, .02))
    for x in (-0.8, 0.8):
        m.cyl((x, 0.06, -0.1), (x, 0.03, 1.75 + R.uniform(-.1, .1)), 0.085, 'bark', seg=7)
    m.cyl((-1.05, 0.1, 1.42), (1.05, 0.1, 1.42), 0.05, 'bark', seg=6)
    export('trench_revet', [m, e, w, g])
    # parapet: 2 m of big bags, two courses and a few on top
    m, e, w, g = parts()
    for r in range(2):
        for i in range(3 - r % 2):
            m.bag((-0.7 + (i + 0.5 * (r % 2)) * 0.7, R.uniform(-.05, .05), 0.13 + r * 0.24), 0.0, 1.28)
    m.bag((-0.65, 0.42, 0.12), 0.1, 1.25); m.bag((0.1, 0.45, 0.12), -0.15, 1.25)
    export('sandbag_row', [m, e, w, g])
    # duckboard: 2 m, slats across two bearers
    m, e, w, g = parts()
    m.grime = False
    for y in (-0.42, 0.42):
        m.box((0, y, 0.06), (2.02, 0.1, 0.12), 'planks_dark')
    for i in range(8):
        if i != 5:
            m.box((-0.87 + i * 0.25, R.uniform(-.03, .03), 0.145), (0.17, 1.2, 0.045), 'planks', R.uniform(-.06, .06))
    export('duckboard', [m, e, w, g])
    # beam across the trench head (stiffens the walls, reads from above)
    m, e, w, g = parts()
    m.grime = False
    for x in (-0.16, 0.14):
        m.cyl((x, -1.75, 1.56), (x + R.uniform(-.1, .1), 1.75, 1.56), 0.09, 'bark', seg=7)
    export('trench_beam', [m, e, w, g])
    # covered bay: plank and earth roof over 2 m of trench, sandbagged edge
    m, e, w, g = parts()
    m.grime = False
    for i in range(8):
        m.box((-0.95 + i * 0.27, 0, 1.62), (0.25, R.uniform(3.3, 3.7), 0.07), 'planks_dark' if i % 3 else 'planks', R.uniform(-.03, .03))
    for i in range(3):
        m.bag((-0.7 + i * 0.7, -1.45, 1.78), 0.0, 1.2); m.bag((-0.7 + i * 0.7, 1.45, 1.78), 0.0, 1.2)
    m.blob((0.0, 0.1, 1.62), (0.95, 1.15, 0.24), 'dirt', 77, 3)
    export('trench_roof', [m, e, w, g])

def props():
    m, e, w, g = parts()
    m.cyl((0, 0, -0.4), (0, 0, 7.0), 0.11, 'bark', 0.08)
    m.box((0, 0, 6.3), (1.6, 0.1, 0.1), 'planks_dark'); m.box((0, 0, 5.8), (1.2, 0.1, 0.1), 'planks_dark')
    for x in (-0.7, -0.35, 0.35, 0.7):
        m.cyl((x, 0, 6.35), (x, 0, 6.5), 0.03, 'panel', seg=6)
    export('pole', [m, e, w, g])
    m, e, w, g = parts()
    for (rx, ry) in ((0.78, 0), (-0.78, 0.0), (0, 0.78)):
        m.box((0, 0, 0.62), (0.13, 0.13, 2.0), 'rust', 0.6 if ry == 0 else 0, rx, ry)
    export('hedgehog', [m, e, w, g])
    m, e, w, g = parts()
    crate(m, (0, 0, 0.35), 0.8, 0.1); crate(m, (0.75, 0.2, 0.3), 0.65, -0.2); drum(m, (-0.7, 0.4, 0))
    export('supplies', [m, e, w, g])
    m, e, w, g = parts()
    for i in range(4):
        m.cyl((i * 1.5 - 2.25, 0, -0.2), (i * 1.5 - 2.25 + R.uniform(-.05, .05), R.uniform(-.05, .05), 1.15), 0.05, 'bark', seg=6)
    for z in (0.45, 0.9):
        m.box((0, 0, z), (4.7, 0.035, 0.11), 'planks_dark', 0, 0, R.uniform(-.02, .02))
    export('fence', [m, e, w, g])

# ------------------------------------------------------------------ passive structures of the Concord land
def bolts(p, x0, x1, y, z, n, mat='steel'):
    for i in range(n):
        p.box((x0 + (x1 - x0) * i / max(1, n - 1), y, z), (0.07, 0.05, 0.07), mat)

def slag_rock(p, c, size, seed, mat='slag'):
    """sharp basalt-like block: a random convex hull"""
    rr = random.Random(seed)
    vs = [p.bm.verts.new((rr.gauss(0, 1) * .5, rr.gauss(0, 1) * .5, abs(rr.gauss(0, 1)) * .6 - 0.12)) for _ in range(16)]
    r = bmesh.ops.convex_hull(p.bm, input=vs)
    keep = [v for v in vs if v.is_valid and v.link_faces]
    for v in vs:
        if v.is_valid and not v.link_faces: p.bm.verts.remove(v)
    M = Matrix.Translation(c) @ Matrix.Rotation(rr.uniform(0, 6.28), 4, 'Z') @ Matrix.Diagonal((*size, 1))
    p._add(keep, mat, M)

def ct_pylon():
    m, e, w, g = parts()
    m.box((0, 0, 0.12), (1.9, 1.9, 0.3), 'bconc')
    H = 8.0
    def leg(z): return 0.8 * (1 - z / H) + 0.16
    zs = [0.25, 1.7, 3.0, 4.2, 5.3, 6.3, 7.2, 8.0]
    for a, b in zip(zs[:-1], zs[1:]):
        la, lb = leg(a), leg(b)
        cs = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        for i, (x, y) in enumerate(cs):
            m.cyl((x * la, y * la, a), (x * lb, y * lb, b), 0.06, 'dmetal', seg=5)
            x2, y2 = cs[(i + 1) % 4]
            m.cyl((x * la, y * la, a), (x2 * lb, y2 * lb, b), 0.03, 'dmetal', seg=4)
            m.cyl((x * lb, y * lb, b), (x2 * lb, y2 * lb, b), 0.03, 'dmetal', seg=4)
    for z, L in ((5.6, 2.3), (7.0, 1.7)):
        m.box((0, 0, z), (L * 2, 0.14, 0.14), 'dmetal'); m.box((0, 0, z + 0.3), (L * 1.1, 0.08, 0.08), 'dmetal')
        for s_ in (-1, 1):
            m.cyl((s_ * L * .95, 0, z), (s_ * L * .95, 0, z - 0.55), 0.09, 'dplate', seg=8)
            g.box((s_ * L * .95, 0, z - 0.6), (0.1, 0.1, 0.06), 'glow')
    m.box((0.65, -0.95, 0.75), (0.7, 0.4, 1.0), 'dplate'); g.box((0.65, -1.16, 1.05), (0.4, 0.02, 0.05), 'glow')
    g.box((0, 0, 8.1), (0.14, 0.14, 0.16), 'hot')
    export('ct_pylon', [m, e, w, g])

def ct_mast():
    m, e, w, g = parts()
    m.box((0, 0, 0.1), (1.1, 1.1, 0.25), 'bconc'); m.box((0.1, -0.1, 0.65), (0.75, 0.6, 0.95), 'dplate')
    m.cyl((-0.25, 0.25, 0.2), (-0.25, 0.25, 6.6), 0.055, 'dmetal', 0.03, 6)
    for i in range(6):
        m.box((-0.25, 0.25, 3.2 + i * 0.5), (1.1 - i * 0.14, 0.03, 0.03), 'dmetal', 0.78)
    m.cyl((-0.2, 0.1, 2.6), (-0.05, -0.25, 2.75), 0.42, 'dplate', 0.06, 14)
    for a in (0.4, 2.5, 4.6):
        m.cyl((-0.25, 0.25, 5.0), (math.cos(a) * 2.0, math.sin(a) * 2.0, 0.0), 0.012, 'cable', seg=4)
    g.box((0.1, -0.41, 0.95), (0.4, 0.02, 0.05), 'glow'); g.box((-0.25, 0.25, 6.7), (0.09, 0.09, 0.12), 'hot')
    export('ct_mast', [m, e, w, g])

def ct_vent():
    m, e, w, g = parts()
    m.cyl((0, 0, -0.3), (0, 0, 0.35), 1.25, 'bconc', 1.15, 16, False)
    m.cyl((0, 0, 0.3), (0, 0, 1.5), 0.92, 'dplate', 0.8, 16); m.cyl((0, 0, 1.45), (0, 0, 1.62), 0.95, 'dmetal', 0.95, 16, False)
    m.cyl((0, 0, 1.6), (0, 0, 1.64), 0.78, 'dark', 0.78, 16, False)
    for i in range(7):
        m.box((-0.66 + i * 0.22, 0, 1.67), (0.05, 1.5 - abs(i - 3) * 0.22, 0.05), 'dmetal')
    for i in range(8):
        a = i * math.tau / 8; m.box((math.cos(a) * 0.98, math.sin(a) * 0.98, 0.8), (0.14, 0.1, 1.1), 'dmetal', a)
    g.cyl((0, 0, 1.55), (0, 0, 1.655), 0.5, 'hot', 0.5, 12, False)
    m.cyl((1.0, 0.2, 0.3), (2.0, 0.3, 0.25), 0.2, 'dmetal', seg=8); m.cyl((2.0, 0.3, 0.3), (2.0, 0.3, -0.3), 0.2, 'dmetal', seg=8)
    export('ct_vent', [m, e, w, g])

def ct_conduit():
    m, e, w, g = parts()
    for (y, z, r, mt) in ((-0.3, 0.62, 0.24, 'dplate'), (0.25, 0.55, 0.17, 'dmetal'), (0.02, 1.0, 0.13, 'dmetal')):
        m.cyl((-2.6, y, z), (2.6, y, z), r, mt, seg=10)
        for x in (-1.75, 0.0, 1.75):
            m.cyl((x - 0.07, y, z), (x + 0.07, y, z), r * 1.28, 'dmetal', seg=10, smooth=False)
    for x in (-1.9, -0.1, 1.9):
        m.box((x, 0, 0.18), (0.3, 1.25, 0.4), 'bconc'); m.box((x, 0.55, 0.65), (0.1, 0.1, 0.9), 'dmetal'); m.box((x, -0.6, 0.65), (0.1, 0.1, 0.9), 'dmetal'); m.box((x, 0, 1.15), (0.1, 1.3, 0.1), 'dmetal')
    for (x, y, z, r) in ((-2.6, -0.3, 0.62, 0.24), (2.6, -0.3, 0.62, 0.24), (2.6, 0.25, 0.55, 0.17), (-2.6, 0.25, 0.55, 0.17)):
        s_ = 1 if x > 0 else -1
        m.cyl((x, y, z), (x + 0.35 * s_, y, z - 0.25), r, 'dmetal', seg=8); m.cyl((x + 0.35 * s_, y, z - 0.2), (x + 0.4 * s_, y, -0.3), r, 'dmetal', seg=8)
    m.cyl((0.9, -0.3, 0.8), (0.9, -0.3, 1.25), 0.05, 'dmetal', seg=6); m.cyl((0.9, -0.3, 1.24), (0.9, -0.3, 1.28), 0.22, 'rust', seg=12)
    g.box((-0.95, -0.55, 0.66), (0.5, 0.02, 0.05), 'glow')
    export('ct_conduit', [m, e, w, g])

def ct_bunker(name, seed, L, D_, broken):
    """slab bunker: tilted concrete walls, plated roof; the ruin of this land"""
    m, e, w, g = parts(); rr = random.Random(seed); H = 2.1
    m.box((0, 0, 0.02), (L + 0.9, D_ + 0.9, 0.3), 'bconc')
    n = 4
    for i in range(n):
        x = -L / 2 + L * (i + 0.5) / n; h = H * (rr.uniform(0.35, 0.8) if broken and i in (1, 2) else 1.0)
        m.box((x, -D_ / 2, h / 2 + 0.1), (L / n - 0.05, 0.38, h), 'bconc', 0, 0.09)
        h = H * (rr.uniform(0.5, 1.0) if broken else 1.0)
        m.box((x, D_ / 2, h / 2 + 0.1), (L / n - 0.05, 0.38, h), 'bconc', 0, -0.09)
    for i in range(3):
        y = -D_ / 2 + D_ * (i + 0.5) / 3; h = H * (rr.uniform(0.3, 0.7) if broken and i == 0 else 1.0)
        if i != 1: m.box((L / 2, y, h / 2 + 0.1), (0.38, D_ / 3 - 0.05, h), 'bconc', 0, 0, -0.09)
        m.box((-L / 2, y, H / 2 + 0.1), (0.38, D_ / 3 - 0.05, H), 'bconc', 0, 0, 0.09)
    m.box((L / 2 - 0.02, 0, H - 0.1), (0.5, D_ / 3 + 0.3, 0.4), 'dplate')
    if broken:
        m.box((-L * 0.27, 0.1, H + 0.16), (L * 0.42, D_ + 0.4, 0.26), 'bconc', 0, 0.02)
        m.box((L * 0.18, 0.2, 0.95), (L * 0.42, D_ * 0.8, 0.22), 'bconc', 0.1, 0.1, 0.42)
        for i in range(7):
            m.cyl((L * .02 + rr.uniform(-.1, .4), -D_ / 2 + i * D_ / 6, H + .1), (L * .1 + rr.uniform(0, .5), -D_ / 2 + i * D_ / 6 + rr.uniform(-.2, .2), H + rr.uniform(-.3, .3)), 0.02, 'rust', seg=4)
        rubble(m, (L * 0.2, -0.2, 0.25), L * 0.4, 12, ('bconc', 'slag', 'dmetal'), seed)
    else:
        for i in range(3):
            m.box((-L / 3 + i * L / 3, 0, H + 0.17), (L / 3 - 0.06, D_ + 0.5, 0.28), 'dplate' if i == 1 else 'bconc')
        m.box((-L * 0.25, -D_ / 2 - 0.22, 1.35), (L * 0.3, 0.12, 0.22), 'dark'); m.box((L * 0.2, -D_ / 2 - 0.22, 1.35), (L * 0.2, 0.12, 0.22), 'dark')
        m.box((L * 0.28, 0.3, H + 0.55), (0.9, 0.8, 0.5), 'dmetal'); m.cyl((-L * 0.3, 0.5, H + .3), (-L * 0.3, 0.5, H + 1.0), 0.18, 'dmetal', seg=8)
        g.box((0, -D_ / 2 - 0.24, 1.75), (L * 0.55, 0.03, 0.06), 'glow')
    export(name, [m, e, w, g])

def ct_tank():
    m, e, w, g = parts()
    m.box((0, 0, 0.1), (2.7, 2.3, 0.3), 'bconc')
    m.cyl((0, 0, 0.2), (0, 0, 2.6), 0.95, 'dplate', seg=18); m.cyl((0, 0, 2.6), (0, 0, 2.95), 0.95, 'dplate', 0.35, 18)
    for z in (0.7, 1.4, 2.1): m.cyl((0, 0, z), (0, 0, z + 0.09), 1.0, 'dmetal', seg=18, smooth=False)
    m.cyl((0, 0, 2.9), (0, 0, 3.15), 0.16, 'dmetal', seg=8)
    m.cyl((0.95, -0.4, 0.5), (1.3, -0.5, 0.5), 0.12, 'dmetal', seg=8); m.cyl((1.3, -0.5, 0.5), (1.3, -0.5, 2.3), 0.1, 'dmetal', seg=8); m.cyl((1.3, -0.5, 2.3), (0.8, -0.3, 2.45), 0.1, 'dmetal', seg=8)
    for x in (-0.2, 0.2): m.cyl((x, -1.02, 0.2), (x, -1.02, 2.8), 0.03, 'dmetal', seg=5)
    for i in range(7): m.cyl((-0.2, -1.02, 0.45 + i * 0.35), (0.2, -1.02, 0.45 + i * 0.35), 0.022, 'dmetal', seg=4)
    g.box((0.55, -0.82, 1.75), (0.35, 0.04, 0.06), 'glow', 0.6)
    export('ct_tank', [m, e, w, g])

def ct_wreck_a():
    """dead tracked digger, half sunk"""
    m, e, w, g = parts(); m.grime = True
    for y in (-0.95, 0.95):
        m.box((0, y, 0.38), (3.5, 0.5, 0.62), 'dmetal', 0, 0.05)
        for i in range(12): m.box((-1.65 + i * 0.3, y, 0.71), (0.2, 0.54, 0.07), 'rust')
        for i in range(5): m.cyl((-1.3 + i * 0.65, y - 0.3, 0.32), (-1.3 + i * 0.65, y + 0.3, 0.32), 0.26, 'dmetal', seg=10)
    m.box((-0.2, 0, 0.95), (2.5, 1.4, 0.6), 'rust', 0, 0.04, 0.05); m.box((-0.9, 0.1, 1.55), (1.1, 1.2, 0.75), 'dplate', 0, 0.04, 0.08); m.box((-0.4, -0.52, 1.65), (0.8, 0.06, 0.4), 'dark')
    m.box((1.3, 0.1, 1.5), (2.3, 0.28, 0.32), 'rust', 0, 0, -0.5); m.box((2.6, 0.1, 1.35), (1.4, 0.2, 0.24), 'dmetal', 0, 0, 0.85)
    for i in range(6):
        a = i * math.tau / 6; m.box((3.05 + math.cos(a) * 0.45, 0.1, 0.65 + math.sin(a) * 0.45), (0.3, 0.6, 0.16), 'dmetal', 0, 0, -a)
    m.cyl((3.05, -0.2, 0.65), (3.05, 0.4, 0.65), 0.42, 'rust', seg=12)
    rubble(m, (0.3, -1.6, 0.05), 1.1, 6, ('dmetal', 'slag', 'rust'), 12)
    export('ct_wreck_a', [m, e, w, g])

def ct_wreck_b():
    """fallen turbine ring and housing"""
    m, e, w, g = parts()
    N = 14
    for i in range(N):
        a = i * math.tau / N
        if i in (3, 4): continue
        m.box((math.cos(a) * 1.25, 0.25 * math.sin(a * 2) * 0, 0.75 + math.sin(a) * 1.25), (0.2, 0.75, 0.62), 'dplate' if i % 3 else 'rust', 0, 0, -a)
    for i in range(9):
        a = i * math.tau / 9; m.box((math.cos(a) * 0.62, 0, 0.75 + math.sin(a) * 0.62), (0.85, 0.05, 0.2), 'dmetal', 0, 0.5, -a)
    m.cyl((0, -0.4, 0.75), (0, 0.4, 0.75), 0.26, 'dmetal', seg=10)
    m.box((1.9, 0.5, 0.3), (1.2, 0.9, 0.7), 'rust', 0.5, 0.2, 0.1); m.cyl((-1.9, -0.5, 0.2), (-0.9, -0.9, 0.35), 0.2, 'dmetal', seg=8)
    rubble(m, (0.2, -0.8, 0.05), 1.3, 7, ('dmetal', 'slag', 'rust'), 9)
    export('ct_wreck_b', [m, e, w, g])

def slag(name, seed, n, r, hmax):
    m, e, w, g = parts(); rr = random.Random(seed); m.grime = False
    for i in range(n):
        a = i * 2.4; d = r * math.sqrt(i / n) * 0.8; s_ = rr.uniform(0.6, 1.0) * (1.25 - d / r * 0.7)
        slag_rock(m, (math.cos(a) * d, math.sin(a) * d, -0.05), (r * s_, r * s_ * 0.85, hmax * s_), seed * 31 + i)
    export(name, [m, e, w, g])

def ub_popups():
    m, e, w, g = parts()       # totem: carved post, skull, feathers, cloth, stones
    m.cyl((0, 0, -0.3), (0.05, 0, 2.7), 0.15, 'bark', 0.11, 8)
    for z, s_ in ((0.9, 1.0), (1.5, 0.9), (2.1, 0.8)):
        m.box((0.03, -0.05, z), (0.42 * s_, 0.38 * s_, 0.34), 'planks', 0.1); m.box((0.03, -0.25, z + 0.04), (0.3 * s_, 0.06, 0.07), 'dark')
    m.cyl((-0.75, 0, 2.35), (0.8, 0, 2.45), 0.05, 'bark', seg=6)
    for x in (-0.6, -0.3, 0.4, 0.65):
        e.quad([(x - .07, -.03, 2.35), (x + .07, -.03, 2.35), (x + .1, -.08, 1.6 + abs(x) * .4), (x - .05, -.06, 1.65 + abs(x) * .4)], 'banner' if x > 0 else 'canvas')
    for i in range(7):
        a = i * 0.9; m.blob((math.cos(a) * 0.55, math.sin(a) * 0.55, 0.08), (0.2, 0.16, 0.16), 'rock', 60 + i, 1)
    g.prism((0.05, 0, 2.7), (0.08, 0, 3.15), 0.09, 'crystal', 6)
    export('ub_totem', [m, e, w, g])
    m, e, w, g = parts()       # wild crystal cluster in a rocky bed
    rr = random.Random(77)
    for i in range(6):
        a = i * 1.05; m.blob((math.cos(a) * 0.6, math.sin(a) * 0.6, 0.05), (0.38, 0.3, 0.26), 'rock', 80 + i, 2)
    for i in range(8):
        a = i * 2.4; t = 0.15 + 0.09 * i * rr.uniform(.7, 1.2); h = 1.5 - 0.12 * i
        g.prism((math.cos(a) * 0.3 * t, math.sin(a) * 0.3 * t, 0), (math.cos(a) * t, math.sin(a) * t, h), 0.15 - 0.008 * i, 'crystal', 6)
    export('ub_shards', [m, e, w, g])

def concord_land():
    ct_pylon(); ct_mast(); ct_vent(); ct_conduit(); ct_tank(); ct_wreck_a(); ct_wreck_b()
    ct_bunker('ct_bunker_a', 3, 6.4, 4.6, False); ct_bunker('ct_bunker_b', 7, 6.0, 4.8, True)
    slag('slag_a', 1, 5, 0.85, 1.5); slag('slag_b', 2, 4, 0.55, 0.8); slag('slag_c', 3, 7, 1.5, 2.6); slag('slag_d', 4, 3, 0.22, 0.25)
    ub_popups()

import sys
WHICH = sys.argv[sys.argv.index('--') + 1] if '--' in sys.argv else 'all'     # all | base | land
if __name__ == '__main__':           # also imported by structures_fort.py and cut at "WHICH" by unit_econ_buildings.py
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if WHICH in ('all', 'base'):
        ub_hq(); ub_post(); cc_hq(); cc_post(); ub_tunnel_entrance(); cc_seismic_sensor(); ub_crystal()
        ruin('ruin_a', 2, 7.0); ruin('ruin_b', 5, 5.5); ruin('ruin_c', 8, 6.2)
        bridge(); trench_kit(); props()
    if WHICH in ('all', 'land'):
        concord_land()
