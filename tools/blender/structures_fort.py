"""Half-wall barricades (assets/env/struct/barr*.glb), owner: structures. Same conventions as world_structures.py.
Run: tools/blender/world_blender.sh tools/blender/structures_fort.py -- [barr | hold | low | all]
Men are drawn 1.28 x life size: standing eyes at 2.1 m, muzzle 1.6 m, kneeling muzzle 1.1 m. So nothing here is higher than WALL."""
import bpy, bmesh, math, random, os, sys
from mathutils import Vector, Matrix, noise
from mathutils.bvhtree import BVHTree
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import world_structures as W

WALL = 1.05
W.TILE.update(oldconc=3.0, moss=2.5)
R = random.Random(23)

class Part(W.Part):
    """adds stuffed bags with dents, bevelled boxes, extruded profiles and baked occlusion between the pieces"""
    ao = True
    def bag(self, c, rz=0.0, s=1.25, mat='sandbag', tilt=0.0, seg=(12, 7)):
        r = bmesh.ops.create_uvsphere(self.bm, u_segments=seg[0], v_segments=seg[1], radius=0.5)
        off = Vector((R.uniform(-50, 50), R.uniform(-50, 50), 0)); sag = R.uniform(0.0, 0.10)
        for v in r['verts']:
            n = v.co.normalized()
            p = Vector([math.copysign(abs(k) ** 0.6, k) * 0.5 for k in n])
            e = max(0.0, abs(p.x) - 0.36) / 0.14                         # sewn ends: flat and a little wider
            p.z *= 1.0 - 0.45 * e; p.y *= 1.0 + 0.10 * e
            p.z += -sag * (0.25 - p.x * p.x) * (1 if p.z > 0 else 0.3)   # the filling settles in the middle
            p *= 1.0 + 0.16 * noise.noise(p * 3.1 + off)
            v.co = p
        j = R.uniform(0.92, 1.08)
        M = Matrix.Translation(c) @ Matrix.Rotation(rz + R.uniform(-.09, .09), 4, 'Z') @ Matrix.Rotation(tilt + R.uniform(-.05, .05), 4, 'X') \
            @ Matrix.Rotation(R.uniform(-.05, .05), 4, 'Y') @ Matrix.Diagonal((0.64 * s * j, 0.38 * s, 0.225 * s, 1))
        self._add(r['verts'], mat, M, True)
    def rbox(self, c, size, mat, rz=0.0, rx=0.0, ry=0.0, bev=0.02):
        r = bmesh.ops.create_cube(self.bm, size=1.0)
        for v in r['verts']: v.co = Vector((v.co.x * size[0], v.co.y * size[1], v.co.z * size[2]))
        es = list({e for v in r['verts'] for e in v.link_edges})
        g = bmesh.ops.bevel(self.bm, geom=es, offset=min(bev, min(size) * 0.3), segments=1, affect='EDGES')
        vs = list({v for f in g['faces'] for v in f.verts})
        M = Matrix.Translation(c) @ Matrix.Rotation(rz, 4, 'Z') @ Matrix.Rotation(ry, 4, 'Y') @ Matrix.Rotation(rx, 4, 'X')
        self._add(vs, mat, M)
    def profile(self, pts, x0, x1, mat, M=None, bev=0.02):
        """closed (y, z) outline drawn out along X"""
        a = [self.bm.verts.new((x0, y, z)) for y, z in pts]; b = [self.bm.verts.new((x1, y, z)) for y, z in pts]
        n = len(pts); fs = [self.bm.faces.new(a), self.bm.faces.new(list(reversed(b)))]
        for i in range(n): fs.append(self.bm.faces.new((a[(i + 1) % n], a[i], b[i], b[(i + 1) % n])))
        bmesh.ops.recalc_face_normals(self.bm, faces=fs)
        es = list({e for f in fs for e in f.edges})
        g = bmesh.ops.bevel(self.bm, geom=es, offset=bev, segments=1, affect='EDGES')
        self._add(list({v for f in g['faces'] for v in f.verts}), mat, M or Matrix.Identity(4))
    def log(self, a, b, r, mat='bark', seg=9):
        """a trunk: slightly bent and uneven, sawn pale ends"""
        a = Vector(a); b = Vector(b); d = b - a; L = d.length; n = max(2, int(L / 0.45)); q = d.to_track_quat('Z', 'Y').to_matrix().to_4x4()
        off = R.uniform(0, 99); rings = []
        for i in range(n + 1):
            t = i / n; bend = Vector((noise.noise((t * 1.4, off, 0)), noise.noise((t * 1.4, off, 7)), 0)) * 0.06 * L * 0.4
            rings.append([self.bm.verts.new(bend + Vector((math.cos(k * math.tau / seg), math.sin(k * math.tau / seg), 0)) * r * (1 + 0.16 * noise.noise((k * 0.9, t * 3, off))) + Vector((0, 0, (t - 0.5) * L))) for k in range(seg)])
        for i in range(n):
            for k in range(seg): self.bm.faces.new((rings[i][k], rings[i][(k + 1) % seg], rings[i + 1][(k + 1) % seg], rings[i + 1][k]))
        M = Matrix.Translation((a + b) / 2) @ q
        self._add([v for g in rings for v in g], mat, M, True)
        for g, flip in ((rings[0], True), (rings[-1], False)):
            vs = [self.bm.verts.new(v.co) for v in g]
            f = self.bm.faces.new(list(reversed(vs)) if flip else vs); f.material_index = self.mi('planks'); f[self.pv] = 0.8

def shade(objs, rays=20, reach=0.7, only=None):
    """occlusion between all visible parts and the ground, multiplied into the vertex colours"""
    vs, fs = [], []
    for o in objs:
        k = len(vs); vs += [v.co.copy() for v in o.data.vertices]; fs += [tuple(k + i for i in p.vertices) for p in o.data.polygons]
    k = len(vs); vs += [Vector(p) for p in ((-40, -40, 0), (40, -40, 0), (40, 40, 0), (-40, 40, 0))]; fs.append((k, k + 1, k + 2, k + 3))
    tree = BVHTree.FromPolygons(vs, fs); rr = random.Random(1); dirs = []
    while len(dirs) < rays:
        d = Vector((rr.uniform(-1, 1), rr.uniform(-1, 1), rr.uniform(-1, 1)))
        if 0.1 < d.length < 1: dirs.append(d.normalized())
    for o in only or objs:
        me = o.data; me.calc_loop_triangles(); col = me.color_attributes[0]; done = {}; bag = [q.name == 'sandbag' for q in me.materials]
        for p in me.polygons:
            for li in p.loop_indices:
                v = me.loops[li].vertex_index; n = me.corner_normals[li].vector
                key = (v, round(n.x, 1), round(n.y, 1), round(n.z, 1))
                if key not in done:
                    q = me.vertices[v].co + n * 0.015; s = 0.0; wsum = 0.0
                    for d in dirs:
                        w = d.dot(n)
                        if w < 0: d = -d; w = -w
                        h = tree.ray_cast(q, d, reach); wsum += w
                        if h[0] is not None: s += w * (1.0 - h[3] / reach)
                    done[key] = max(0.22, 1.0 - 1.15 * s / wsum)
                c = col.data[li].color; a = done[key]
                if bag[p.material_index]:                                  # damp and dust in the cloth, some bags greener or redder
                    w = me.vertices[v].co; t = noise.noise(w * 2.3); a *= 1.0 - 0.28 * max(0.0, noise.noise(w * 5.0)); c = (c[0] * (1 + .10 * t), c[1], c[2] * (1 - .12 * t))
                col.data[li].color = (c[0] * a, c[1] * a, c[2] * a, 1.0)

def export(name, parts, meta=None):
    root = bpy.data.objects.new(name, None); bpy.context.scene.collection.objects.link(root)
    obs = {p.name: p.finish(root) for p in parts if len(p.bm.faces) > 0}
    whole = [o for n, o in obs.items() if n != 'wreck' and n != 'glow']
    if whole: shade(whole)
    if 'wreck' in obs: shade([obs['wreck']])
    bpy.ops.object.select_all(action='DESELECT')
    for o in list(obs.values()) + [root]: o.select_set(True)
    bpy.context.view_layer.objects.active = root
    bpy.ops.export_scene.gltf(filepath=os.path.join(W.OUT, name + '.glb'), use_selection=True, export_format='GLB', export_yup=True, export_apply=True,
                              export_tangents=True, export_vertex_color='ACTIVE')
    top = max((v.co.z for o in whole for v in o.data.vertices), default=0)
    print('exported', name, sum(len(p.vertices) - 2 for o in obs.values() for p in o.data.polygons), 'triangles, top %.2f m' % top)
    for o in list(obs.values()) + [root]: bpy.data.objects.remove(o)

def parts(): return Part('main'), Part('extra'), Part('wreck'), Part('glow')

# ------------------------------------------------------------------ Unbound: sandbags against logs
def bags(m, x0, x1, y, z, s=1.25, rz=0.0):
    n = max(1, round((x1 - x0) / (0.58 * s)))
    for i in range(n): m.bag((x0 + (x1 - x0) * (i + 0.5) / n, y + R.uniform(-.02, .02), z + R.uniform(-.01, .01)), rz, s)

def ub_run(m, x0, x1, crest=True, back=True):
    """a stretch of the wall between x0 and x1: two bags deep below, one above, logs staked behind"""
    P = 0.235; h = 0.36
    for r in range(4):
        o = (r % 2) * h; z = 0.125 + r * P
        bags(m, x0 - o * 0.5, x1 + o * 0.5 - (0.0 if r % 2 else 0.05), -0.20 + r * 0.035, z)
        if r < 2: bags(m, x0 + o * 0.5, x1 - o * 0.3, -0.62 + r * 0.10, z)
    if crest:
        x = x0 + R.uniform(0.25, 0.5)
        while x < x1 - 0.2:
            m.bag((x, 0.02, 0.96), math.pi / 2 + R.uniform(-.3, .3), 1.05); x += R.uniform(0.75, 1.15)
    if back:
        for z, r, y in ((0.17, 0.17, 0.40), (0.47, 0.15, 0.36), (0.74, 0.13, 0.32)): m.log((x0, y, z), (x1, y + R.uniform(-.02, .02), z + R.uniform(-.02, .02)), r)
        k = max(1, round((x1 - x0) / 1.1))
        for i in range(k):
            x = x0 + (x1 - x0) * (i + 0.5) / k + R.uniform(-.1, .1); m.log((x, 0.66, -0.1), (x + R.uniform(-.04, .04), 0.52, WALL - 0.08 + R.uniform(-.06, .05)), 0.075, seg=7)

def ub_wreck(w, L):
    w.log((0.0, 0.2, 0.14), (L * 0.8, -0.1, 0.16), 0.15, 'char')
    for i in range(5): w.bag((R.uniform(0, L), R.uniform(-0.8, 0.4), 0.1), R.uniform(0, 3))

def cap(m, x, d):
    """finished end: bags stepping down round the log butts; d = +1 or -1 along X"""
    for r, (dx, n) in enumerate(((0.30, 3), (0.18, 3), (0.05, 2))):
        for i in range(n): m.bag((x + d * dx, -0.45 + i * 0.42 + r * 0.06, 0.125 + r * 0.235), math.pi / 2)

def ub_pieces():
    m, e, w, g = parts(); ub_run(m, -1.55, 1.55); cap(m, 1.6, 1); cap(m, -1.6, -1); ub_wreck(w, 1.6); export('barricade_ub', [m, e, w, g])
    for nm, L in (('a', 2.0), ('d', 2.83)):
        m, e, w, g = parts(); ub_run(m, 0.0, L + 0.03); ub_wreck(w, L); export('barr_ub_' + nm, [m, e, w, g])
    m, e, w, g = parts(); ub_run(m, 0.0, 0.95); cap(m, 1.0, 1); export('barr_ub_end', [m, e, w, g])
    m, e, w, g = parts()                                                  # torn end: splintered logs, spilled bags
    ub_run(m, 0.0, 0.5, False, False)
    m.log((0, 0.40, 0.17), (0.8, 0.38, 0.17), 0.16); m.cyl((0.8, 0.38, 0.17), (1.25, 0.3, 0.26), 0.14, 'char', 0.02, 6)
    m.log((0, 0.36, 0.47), (0.35, 0.36, 0.47), 0.14); m.cyl((0.35, 0.36, 0.47), (0.8, 0.44, 0.36), 0.12, 'char', 0.02, 6)
    for i in range(9): m.bag((R.uniform(0.6, 1.75), R.uniform(-0.8, 0.5), 0.11 + (0.2 if i < 3 else 0)), R.uniform(0, 3), tilt=R.uniform(-.3, .3))
    m.log((1.0, 0.6, 0.09), (1.9, -0.2, 0.12), 0.1, 'char')
    export('barr_ub_brk', [m, e, w, g])
    m, e, w, g = parts()                                                  # corner: a ring of bags round two cut posts, no higher than the wall
    for a, z in ((0.4, WALL), (3.5, WALL - 0.1)): m.log((0.17 * math.cos(a), 0.17 * math.sin(a), -0.1), (0.16 * math.cos(a), 0.16 * math.sin(a), z), 0.15)
    for r in range(4):
        n = 8 if r < 2 else 7; q = 0.74 - r * 0.045
        for i in range(n): a = (i + 0.5 * (r % 2)) * math.tau / n; m.bag((q * math.cos(a), q * math.sin(a), 0.125 + r * 0.235), a + math.pi / 2, 1.12)
    export('barr_ub_hub', [m, e, w, g])

# ------------------------------------------------------------------ Concord: cast barrier with an armoured cap
CAST = [(-0.42, 0.0), (0.42, 0.0), (0.42, 0.12), (0.21, 0.36), (0.16, 0.80), (-0.16, 0.80), (-0.21, 0.36), (-0.42, 0.12)]
CAP = [(-0.235, 0.62), (-0.15, 0.62), (-0.15, 0.80), (0.15, 0.80), (0.15, 0.62), (0.235, 0.62), (0.215, 0.93), (0.12, WALL), (-0.12, WALL), (-0.215, 0.93)]

def cc_run(m, g, x0, x1, marks=True):
    n = max(1, round((x1 - x0) / 1.3)); L = (x1 - x0) / n
    for i in range(n):
        a = x0 + i * L + 0.015; b = a + L - 0.03; c = (a + b) / 2
        m.profile(CAST, a, b, 'oldconc', bev=0.025); m.profile(CAP, a + 0.02, b - 0.02, 'dplate', bev=0.014)
        for s in (-1, 1):
            for x in (a + 0.14, b - 0.14):                                # clamps that hold the cap, with bolt heads
                m.rbox((x, s * 0.245, 0.70), (0.13, 0.05, 0.36), 'dmetal', bev=0.012)
                m.cyl((x, s * 0.262, 0.60), (x, s * 0.29, 0.60), 0.024, 'steel', seg=6); m.cyl((x, s * 0.262, 0.79), (x, s * 0.29, 0.79), 0.024, 'steel', seg=6)
            g.box((c, s * 0.232, 0.80), (b - a - 0.5, 0.012, 0.035), 'glow', 0, s * 0.06)
        m.rbox((c, 0, WALL - 0.004), ((b - a) * 0.42, 0.13, 0.03), 'dmetal', bev=0.01)
        if marks: m.rbox((c, 0.36, 0.13), (0.34, 0.24, 0.05), 'dark', 0, 0.35)      # fork pockets
        m.rbox((b + 0.015, 0, 0.40), (0.10, 0.36, 0.30), 'steel', bev=0.02)         # coupling

def cc_wreck(w, L):
    w.rbox((L * 0.35, 0.1, 0.22), (1.1, 0.5, 0.42), 'oldconc', 0.3, 0.4, 0.1, 0.05); w.rbox((L * 0.7, -0.3, 0.08), (0.9, 0.3, 0.06), 'char', -0.4, 0.15)
    W.rubble(w, (L * 0.6, 0, 0), 0.8, 6, ('oldconc', 'char'), 8)

def cc_pieces():
    def foot(m, g, x, d):
        m.profile([(-0.44, 0), (0.44, 0), (0.30, 0.34), (-0.30, 0.34)], x if d > 0 else x - 0.42, x + 0.42 if d > 0 else x, 'oldconc')
        m.rbox((x + d * 0.07, 0, 0.55), (0.16, 0.42, 1.0), 'dplate', bev=0.03); g.box((x + d * 0.155, 0, 0.80), (0.012, 0.26, 0.05), 'glow')
    m, e, w, g = parts(); cc_run(m, g, -1.5, 1.5); foot(m, g, 1.5, 1); foot(m, g, -1.5, -1); cc_wreck(w, 1.6); export('barricade_cc', [m, e, w, g])
    for nm, L in (('a', 2.0), ('d', 2.83)):
        m, e, w, g = parts(); cc_run(m, g, 0.0, L); cc_wreck(w, L); export('barr_cc_' + nm, [m, e, w, g])
    m, e, w, g = parts(); cc_run(m, g, 0.0, 0.95, False); foot(m, g, 0.95, 1); export('barr_cc_end', [m, e, w, g])
    m, e, w, g = parts()
    cc_run(m, g, 0.0, 0.62, False)
    m.rbox((0.98, 0.05, 0.22), (0.62, 0.5, 0.42), 'oldconc', 0.3, 0.2, 0.4, 0.06); m.rbox((1.0, 0.45, 0.12), (0.9, 0.34, 0.05), 'dplate', 0.5, 0.25, -0.1)
    for i in range(5): m.cyl((0.6, -0.12 + i * 0.06, 0.3 + i * 0.09), (0.85 + i * 0.07, -0.25 + i * 0.11, 0.45 + i * 0.1), 0.014, 'rust', seg=5)
    W.rubble(m, (1.3, 0, 0), 0.7, 9, ('oldconc', 'oldconc', 'char'), 4)
    export('barr_cc_brk', [m, e, w, g])
    m, e, w, g = parts()                                                  # corner: an eight-sided cast block with the same cap line
    M8 = lambda r0, r1, z0, z1, mat: m.cyl((0, 0, z0), (0, 0, z1), r0, mat, r1, 8, False)
    M8(0.62, 0.46, 0, 0.30, 'oldconc'); M8(0.46, 0.40, 0.30, 0.74, 'oldconc'); M8(0.47, 0.44, 0.70, 0.95, 'dplate'); M8(0.44, 0.33, 0.95, WALL, 'dplate')
    m.cyl((0, 0, WALL - 0.01), (0, 0, WALL + 0.02), 0.2, 'dmetal', seg=12)
    for i in range(8): a = i * math.tau / 8; g.box((0.452 * math.cos(a), 0.452 * math.sin(a), 0.83), (0.016, 0.22, 0.035), 'glow', a)
    export('barr_cc_hub', [m, e, w, g])

# ------------------------------------------------------------------ small stronghold, 12 x 12 m (3 x 3 cells)
def slab(p, c, b, t, h, mat, cell=0.45, bev=0.07):
    """battered block: footprint b at the bottom, t at the top, finely divided so that stains and occlusion can be baked"""
    r = bmesh.ops.create_cube(p.bm, size=1.0); vs = r['verts']
    for v in vs:
        k = b if v.co.z < 0 else t; v.co = Vector((v.co.x * k[0], v.co.y * k[1], (v.co.z + 0.5) * h))
    g = bmesh.ops.bevel(p.bm, geom=list({e for v in vs for e in v.link_edges}), offset=bev, segments=1, affect='EDGES')
    vs = list({v for f in g['faces'] for v in f.verts})
    for ax, n in ((0, int(b[0] / cell)), (1, int(b[1] / cell)), (2, int(h / cell))):
        for i in range(1, n):
            q = -0.5 + i / n; co = [0, 0, 0]; no = [0, 0, 0]; no[ax] = 1; co[ax] = q * min(b[ax], t[ax]) if ax < 2 else (q + 0.5) * h
            fs = {f for v in vs if v.is_valid for f in v.link_faces}
            geom = list(fs) + list({e for f in fs for e in f.edges}) + list({v for f in fs for v in f.verts})
            out = bmesh.ops.bisect_plane(p.bm, geom=geom, plane_co=co, plane_no=no)
            vs = [e for e in out['geom'] if isinstance(e, bmesh.types.BMVert)]
    p._add(vs, mat, Matrix.Translation(c))

BX, BY, BW, BD, BH = -0.7, 0.7, 6.6, 5.6, 2.3        # bunker: centre, width, depth, height of the walls
RZ = BH + 0.5                                        # top of the roof
GUN = (BX + 0.7, BY - 0.6, RZ + 0.42)                # pivot of the gun
MAST = (-4.7, 4.5)
SE, EE = BY - BD / 2, BX + BW / 2                    # south and east wall

def ring(run, sides='SE'):
    """calls run(x0, x1, matrix) for the stretches of the outer half wall; local -Y looks outward"""
    for x0, x1, M in ((-5.2, -2.6, Matrix.Translation((0, -4.9, 0))), (0.2, 4.4, Matrix.Translation((0, -4.9, 0))),
                      (-4.4, -0.8, Matrix.Translation((5.0, 0, 0)) @ Matrix.Rotation(math.pi / 2, 4, 'Z')), (1.6, 4.8, Matrix.Translation((5.0, 0, 0)) @ Matrix.Rotation(math.pi / 2, 4, 'Z'))): run(x0, x1, M)

def moved(part, M, f):
    """runs f(part) and moves everything it adds by M"""
    old = set(part.bm.verts); f(part)
    bmesh.ops.transform(part.bm, matrix=M, verts=[v for v in part.bm.verts if v not in old])

def on_walls(n_s, n_e):
    """(x, y, turn, width) of the wall panels: south, then east"""
    return [(BX - BW / 2 + BW * (i + .5) / n_s, SE, 0.0, BW / n_s) for i in range(n_s)] + [(EE, BY - BD / 2 + BD * (i + .5) / n_e, math.pi / 2, BD / n_e) for i in range(n_e)]

def out(x, y, rz, d): return (x + math.sin(rz) * d, y - math.cos(rz) * d)

def stronghold():
    R.seed(41); P = Part
    m = P('main')
    # core: battered walls on a footing, thick roof slab with a drip edge, firing slits with hoods, gun ring
    slab(m, (BX, BY, -0.3), (BW + 1.3, BD + 1.3), (BW + 1.0, BD + 1.0), 0.45, 'oldconc')
    slab(m, (BX, BY, 0.1), (BW + 0.5, BD + 0.5), (BW, BD), BH - 0.1, 'oldconc')
    slab(m, (BX, BY, BH), (BW + 0.7, BD + 0.7), (BW + 0.35, BD + 0.35), 0.5, 'oldconc', bev=0.12)
    m.cyl((GUN[0], GUN[1], RZ - 0.02), (GUN[0], GUN[1], RZ + 0.30), 1.55, 'oldconc', 1.42, 20, False)
    m.cyl((GUN[0], GUN[1], RZ + 0.30), (GUN[0], GUN[1], RZ + 0.42), 0.62, 'dmetal', seg=16)
    for i in range(12): a = i * math.tau / 12; m.cyl((GUN[0] + .52 * math.cos(a), GUN[1] + .52 * math.sin(a), RZ + .42), (GUN[0] + .52 * math.cos(a), GUN[1] + .52 * math.sin(a), RZ + .46), 0.035, 'steel', seg=6)
    for (x, y, rz, w) in ((BX + 1.6, SE, 0, 1.9), (EE, BY - 1.3, math.pi / 2, 1.7), (EE, BY + 1.4, math.pi / 2, 1.3)):
        ox, oy = out(x, y, rz, 0.10); m.rbox((ox, oy, 1.52), (w, 0.20, 0.30), 'dark', rz, bev=0.01)
        ox, oy = out(x, y, rz, 0.24); m.rbox((ox, oy, 1.80), (w + 0.5, 0.50, 0.20), 'oldconc', rz, 0.10, bev=0.04); m.rbox((ox, oy, 1.24), (w + 0.3, 0.44, 0.20), 'oldconc', rz, -0.18, bev=0.04)
    # steel door behind a blast wall
    dx = BX - 1.7; m.rbox((dx, SE - 0.14, 1.02), (1.35, 0.20, 1.95), 'oldconc', bev=0.03); m.rbox((dx, SE - 0.25, 0.98), (0.98, 0.10, 1.70), 'rust', bev=0.02)
    for z in (0.5, 1.4): m.cyl((dx - 0.42, SE - 0.33, z), (dx + 0.42, SE - 0.33, z), 0.035, 'dmetal', seg=6)
    slab(m, (dx - 0.2, SE - 1.75, 0), (2.3, 0.50), (2.2, 0.38), 1.25, 'oldconc', bev=0.05)
    # roof: hatch, vents, old seams; mast foot
    m.rbox((BX - 2.2, BY - 1.5, RZ + 0.10), (1.0, 1.0, 0.18), 'rust', 0.04, bev=0.03); m.cyl((BX - 2.2, BY - 1.66, RZ + .24), (BX - 2.2, BY - 1.34, RZ + .24), 0.03, 'steel', seg=5)
    for (x, y) in ((BX - 2.5, BY + 1.6), (BX + 2.4, BY + 2.0)): m.cyl((x, y, RZ - .05), (x, y, RZ + 0.5), 0.13, 'rust', seg=9); m.cyl((x, y, RZ + 0.5), (x, y, RZ + 0.62), 0.26, 'rust', 0.10, 9)
    slab(m, (MAST[0], MAST[1], -0.2), (1.5, 1.5), (1.3, 1.3), 0.55, 'oldconc', bev=0.05)
    for (x, y, a) in ((-5.0, -5.4, 0.4), (5.3, -5.2, 1.1)):                     # tank traps at two corners
        for k in range(3): d = Vector((math.cos(a + k * 2.09) * 0.55, math.sin(a + k * 2.09) * 0.55, 0.55)); m.rbox((x, y, 0.5), (0.13, 0.13, 1.7), 'rust', a + k * 2.09, 0.0, 0.85, bev=0.015)

    def mast(p, h, mat, bend=0.0):
        def at(z, k): t = z / h; q = 0.34 * (1 - 0.55 * t); return Vector((MAST[0] + (q if k in (1, 2) else -q) + bend * t * t, MAST[1] + (q if k > 1 else -q), 0.3 + z - abs(bend) * 0.2 * t * t))
        n = int(h / 0.75)
        for i in range(n):
            z0, z1 = h * i / n, h * (i + 1) / n
            for k in range(4):
                p.cyl(at(z0, k), at(z1, k), 0.045, mat, seg=5); p.cyl(at(z0, k), at(z1, (k + 1) % 4), 0.022, mat, seg=4); p.cyl(at(z1, k), at(z1, (k + 1) % 4), 0.022, mat, seg=4)
        return at(h, 0) + Vector((0.12, 0.12, 0))

    # ---- nobody's: slumped wall, snapped mast, silt and leaves, nothing lit
    nt = P('nt_main')
    def old_bags(x0, x1, M):
        def f(p):
            bags(p, x0, x1, -0.2, 0.10, 1.2)
            x = x0 + 0.4
            while x < x1 - 0.3:
                if R.random() < 0.6: p.bag((x, -0.15, 0.31), R.uniform(-.3, .3), 1.2)
                if R.random() < 0.45: p.bag((x + 0.2, -0.75 + R.uniform(-.2, .2), 0.09), R.uniform(0, 3), 1.2)
                x += 0.75
        moved(nt, M, f)
    ring(old_bags)
    tip = mast(nt, 3.6, 'rust', 0.25); nt.cyl(tip, tip + Vector((1.9, -1.0, -2.6)), 0.05, 'rust', seg=5); nt.cyl(tip + Vector((.3, 0, 0)), tip + Vector((2.2, -.8, -2.7)), 0.05, 'rust', seg=5)
    for i in range(6): t = i / 6; nt.cyl(tip + Vector((1.9 * t, -1.0 * t, -2.6 * t)), tip + Vector((.3 + 1.9 * (t + .1), -.8 * (t + .1), -2.7 * (t + .1))), 0.02, 'rust', seg=4)
    for (x, y, a, b_, z) in ((-2.0, 1.7, .9, .7, .04), (2.3, -.9, .55, .7, .035), (-1.0, -1.9, .7, .5, .035), (2.0, 1.8, .8, .6, .04), (-2.4, -.2, .4, .5, .03)): nt.blob((BX + x, BY + y, RZ - 0.02), (a, b_, z), 'moss', int(a * 91), 3)
    nt.rbox((BX + 3.9, SE - 0.6, 0.35), (1.7, 0.05, 1.1), 'roof', 0.5, 1.1, bev=0.01); nt.rbox((-0.2, SE - 0.9, 0.12), (1.5, 0.05, 0.9), 'rust', 0.3, 1.45, bev=0.01)
    W.drum(nt, (3.9, -3.6, 0)); nt.cyl((2.4, -3.9, 0.3), (3.1, -4.3, 0.3), 0.3, 'rust', seg=12)

    # ---- the Unbound's: full sandbag wall, timber, tin, camouflage, flag, lamps
    ub, uf, ug = P('ub_main'), P('ub_flag'), P('ub_glow'); uf.ao = False
    ring(lambda x0, x1, M: moved(ub, M, lambda p: ub_run(p, x0, x1)))
    for i, (x, y, rz, w) in enumerate(on_walls(6, 5)):                          # timber facing with gaps, a few sheets of tin
        if i in (0, 1): continue
        ox, oy = out(x, y, rz, 0.26)
        if i in (3, 4, 7, 9, 10): zs = (0.42, 0.70, 0.98, 2.12)
        else: zs = (0.42, 0.70, 0.98, 1.26, 1.54, 1.82, 2.10)
        if i in (5, 8): ub.rbox((ox, oy, 1.3), (w * 0.98, 0.05, 1.75), 'roof', rz, 0.05, bev=0.01)
        else:
            for z in zs: ub.rbox((ox, oy, z), (w * R.uniform(.96, 1.08), 0.07, 0.25), 'planks' if R.random() < .5 else 'planks_dark', rz, 0.05, R.uniform(-.02, .02), bev=0.012)
        ox, oy = out(x, y, rz, 0.36); c, s_ = math.cos(rz), math.sin(rz); ub.log((ox + c * w / 2, oy + s_ * w / 2, 0), (ox + c * w / 2, oy + s_ * w / 2, 2.55), 0.10, seg=7)
    x0, x1, y0, y1 = BX - BW / 2 + .1, BX + BW / 2 - .1, SE + .1, BY + BD / 2 - .1
    for r in range(2):                                                          # parapet on the roof edge
        z = RZ + 0.12 + r * 0.235
        bags(ub, x0, x1 - r * .3, y0, z)
        n = 8
        for i in range(n):
            ub.bag((x1, y0 + 0.4 + (y1 - y0 - .4) * (i + .5) / n, z), math.pi / 2)
            if r == 0: ub.bag((x0, y0 + 0.4 + (y1 - y0 - .4) * (i + .5) / n, z), math.pi / 2)
    for i in range(16 if True else 0): a = i * math.tau / 16; ub.bag((GUN[0] + 1.75 * math.cos(a), GUN[1] + 1.75 * math.sin(a), RZ + 0.12), a + math.pi / 2); ub.bag((GUN[0] + 1.70 * math.cos(a + .2), GUN[1] + 1.70 * math.sin(a + .2), RZ + 0.35), a + .2 + math.pi / 2)
    # camouflage net over the west of the roof, on poles
    px = [(BX - 3.1, BY - 2.2, 1.55), (BX - 1.35, BY - 2.3, 1.75), (BX - 1.35, BY + 2.4, 1.9), (BX - 3.1, BY + 2.4, 1.6)]
    for (x, y, h) in px: ub.log((x, y, RZ), (x, y, RZ + h), 0.05, seg=6)
    N = 8; grid = [[None] * (N + 1) for _ in range(N + 1)]
    for i in range(N + 1):
        for j in range(N + 1):
            u, v = i / N, j / N; q = (Vector(px[0]) * (1 - u) + Vector(px[1]) * u) * (1 - v) + (Vector(px[3]) * (1 - u) + Vector(px[2]) * u) * v
            q.x += (u - .5) * 0.5; q.y += (v - .5) * 0.5; q.z += RZ - 0.45 * math.sin(u * math.pi) * math.sin(v * math.pi) + 0.08 * noise.noise(q * 2.0); grid[i][j] = ub.bm.verts.new(q)
    for i in range(N):
        for j in range(N):
            if noise.noise(Vector((i * .9, j * .9, 4))) < 0.42: f = ub.bm.faces.new((grid[i][j], grid[i + 1][j], grid[i + 1][j + 1], grid[i][j + 1])); f.material_index = ub.mi('canvas'); f.smooth = True; f[ub.pv] = R.uniform(.5, 1.0)
    W.crate(ub, (3.6, -3.2, 0.34), 0.85, 0.2); W.crate(ub, (3.7, -2.1, 0.3), 0.7, -0.3); W.crate(ub, (3.6, -3.1, 1.0), 0.6, 0.5); W.drum(ub, (3.8, 2.6, 0)); W.drum(ub, (3.5, 3.3, 0), 'steel')
    # tall pole with a big flag, stayed by ropes
    fx_, fy = MAST; H = 9.4
    ub.log((fx_, fy, 0.2), (fx_, fy, H), 0.12, seg=8); ub.log((fx_ - 0.9, fy, 4.6), (fx_ + 0.9, fy, 4.6), 0.06, seg=6)
    for (x, y) in ((-5.7, 2.6), (-2.6, 5.7), (-5.8, 5.8)): ub.cyl((fx_, fy, 6.2), (x, y, 0.0), 0.02, 'cable', seg=4)
    NX, NY = 14, 6; g = [[uf.bm.verts.new((fx_ + 0.12 + 3.3 * i / NX, fy, H - 0.25 - 2.1 * j / NY)) for j in range(NY + 1)] for i in range(NX + 1)]
    for i in range(NX):
        for j in range(NY): f = uf.bm.faces.new((g[i][j], g[i][j + 1], g[i + 1][j + 1], g[i + 1][j])); f.material_index = uf.mi('flag'); f.smooth = True; f[uf.pv] = 1.0
    for (x, y, z) in ((dx + 0.95, SE - 0.55, 2.0), (EE + 0.6, BY + 0.05, 2.05), (GUN[0] - 1.9, GUN[1] - 1.7, RZ + 1.3), (4.9, -4.8, 1.75)):
        ub.log((x, y + (0.0 if z < 3 else 0), RZ if z > RZ else (0 if x > 4 else z)), (x, y, z + 0.1), 0.045, seg=6); ug.cyl((x, y, z - 0.12), (x, y, z + 0.12), 0.11, 'lamp', seg=9); ub.cyl((x, y, z + .12), (x, y, z + .2), 0.16, 'rust', 0.05, 9)

    # ---- the Concord's: dark plates over the concrete, cast barriers, sensor mast, cold strips
    cc, cg, cs = P('cc_main'), P('cc_glow'), P('cc_spin')
    def barrier(x0, x1, M):
        old = set(cc.bm.verts), set(cg.bm.verts); cc_run(cc, cg, x0, x1)
        for p, o in ((cc, old[0]), (cg, old[1])): bmesh.ops.transform(p.bm, matrix=M, verts=[v for v in p.bm.verts if v not in o])
    ring(barrier)
    for i, (x, y, rz, w) in enumerate(on_walls(6, 5)):
        ox, oy = out(x, y, rz, 0.30); c, s_ = math.cos(rz), math.sin(rz)
        slit = i in (3, 4, 7, 9, 10)
        if i not in (1,):
            if slit: cc.rbox((ox, oy, 0.68), (w - .05, 0.12, 0.95), 'dplate', rz, 0.05, bev=0.03); cc.rbox((ox, oy, 2.10), (w - .05, 0.12, 0.36), 'dplate', rz, 0.05, bev=0.03)
            else: cc.rbox((ox, oy, 1.24), (w - .05, 0.12, 2.05), 'dplate', rz, 0.05, bev=0.03)
        ex, ey = out(x + c * w / 2, y + s_ * w / 2, rz, 0.36); cc.rbox((ex, ey, 1.25), (0.16, 0.16, 2.3), 'dmetal', rz, 0.05, bev=0.03)
        if i % 2 == 0: ex, ey = out(x + c * w / 2, y + s_ * w / 2, rz, 0.46); cg.box((ex, ey, 1.35), (0.05, 0.03, 1.5), 'glow', rz, 0.05)
    fx0, fx1, fy0, fy1 = BX - BW / 2 - .30, BX + BW / 2 + .30, SE - .30, BY + BD / 2 + .30       # plated roof with an upstand; light runs right round it
    for i in range(4):
        for j in range(3): cc.rbox((fx0 + (fx1 - fx0) * (i + .5) / 4, fy0 + (fy1 - fy0) * (j + .5) / 3, RZ + 0.05), ((fx1 - fx0) / 4 - .05, (fy1 - fy0) / 3 - .05, 0.12), 'dplate' if (i + j) % 3 else 'dmetal', bev=0.02)
    for (a, b_) in (((fx0, fy0), (fx1, fy0)), ((fx1, fy0), (fx1, fy1)), ((fx1, fy1), (fx0, fy1)), ((fx0, fy1), (fx0, fy0))):
        cx, cy = (a[0] + b_[0]) / 2, (a[1] + b_[1]) / 2; L = abs(a[0] - b_[0]) + abs(a[1] - b_[1]); hor = a[1] == b_[1]
        cc.rbox((cx, cy, RZ + 0.10), (L + .2 if hor else .22, .22 if hor else L + .2, 0.42), 'dplate', bev=0.04); cg.box((cx, cy, RZ + 0.325), (L - .3 if hor else .07, .07 if hor else L - .3, 0.03), 'glow')
    cc.cyl((GUN[0], GUN[1], RZ), (GUN[0], GUN[1], RZ + .36), 1.75, 'dplate', 1.55, 12, False)
    for i in range(6): a = i * math.tau / 6 + .26; cg.box((GUN[0] + 1.69 * math.cos(a), GUN[1] + 1.69 * math.sin(a), RZ + .24), (0.03, 0.6, 0.05), 'glow', a)
    cc.rbox((BX - 2.2, BY + 1.3, RZ + .45), (1.3, 1.6, 0.75), 'dmetal', bev=0.05); cc.cyl((BX - 2.2, BY + 1.3, RZ + .82), (BX - 2.2, BY + 1.3, RZ + .90), 0.45, 'dark', seg=16); cc.rbox((BX - 2.3, BY - 1.6, RZ + .35), (1.0, 1.0, 0.5), 'dplate', bev=0.05)
    mx, my = MAST; H2 = 7.6
    cc.rbox((mx, my, 0.75), (0.95, 0.95, 1.3), 'dplate', bev=0.06); cc.cyl((mx, my, 1.4), (mx, my, H2), 0.20, 'dmetal', 0.11, 8, False)
    for z in (3.0, 4.6): cg.cyl((mx, my, z), (mx, my, z + 0.10), 0.225 - (z - 3) * .02, 'glow', seg=10)
    cc.cyl((mx, my, H2), (mx, my, H2 + .15), 0.62, 'dplate', 0.7, 14); r = bmesh.ops.create_uvsphere(cc.bm, u_segments=18, v_segments=10, radius=0.62); cc._add(r['verts'], 'panel', Matrix.Translation((mx, my, H2 + .45)), True)
    cg.cyl((mx, my, H2 + .13), (mx, my, H2 + .20), 0.72, 'glow', seg=18)
    cs.loc = (mx, my, 5.7)                                                       # turning radar bar
    cs.rbox((0, 0.26, 0), (1.9, 0.10, 0.42), 'dplate', bev=0.03); cs.rbox((0, 0, 0), (0.5, 0.5, 0.3), 'dmetal', bev=0.04)
    for q in (cc,): q.cyl((mx + .3, my - .4, 0.2), (BX - BW / 2, BY + 1.0, 0.1), 0.07, 'cable', seg=6); q.cyl((mx + .4, my - .3, 0.2), (BX - BW / 2, BY + 1.4, 0.1), 0.05, 'cable', seg=6)

    # ---- the gun: four pieces round one pivot, barrels along -Y
    gun = P('gun'); gun.loc = GUN
    gun.cyl((0, 0, 0), (0, 0, 0.42), 0.34, 'dmetal', 0.22, 12)
    for s in (-1, 1): gun.rbox((s * 0.24, 0, 0.66), (0.09, 0.42, 0.62), 'dmetal', bev=0.02)
    n = P('nt_gun'); n.loc = GUN                                                 # rusted barrel, dropped, half under a rotten cover
    n.rbox((0, 0.1, 0.80), (0.34, 1.2, 0.34), 'rust', 0, 0.12, bev=0.03); n.cyl((0, -0.45, 0.74), (0, -2.0, 0.42), 0.075, 'rust', seg=8); n.cyl((0, -1.9, 0.44), (0, -2.1, 0.40), 0.11, 'rust', seg=8)
    for q in (-1, 1): n.rbox((q * 0.45, -0.25, 0.80), (0.5, 0.05, 0.85), 'rust', q * 0.3, 0.2, q * 0.15, bev=0.012)
    u = P('ub_gun'); u.loc = GUN                                                 # twin heavy machine gun behind a tin shield
    for s in (-1, 1):
        u.rbox((s * 0.17, 0.15, 0.95), (0.20, 1.15, 0.26), 'steel', bev=0.02); u.cyl((s * 0.17, -0.4, 0.97), (s * 0.17, -2.0, 0.97), 0.048, 'steel', seg=8); u.cyl((s * 0.17, -0.4, 0.97), (s * 0.17, -1.2, 0.97), 0.08, 'dmetal', seg=8); u.cyl((s * 0.17, -1.95, 0.97), (s * 0.17, -2.15, 0.97), 0.075, 'steel', 0.09, 8)
        u.rbox((s * 0.62, -0.30, 1.02), (0.72, 0.05, 1.10), 'roof', s * 0.22, 0.12, bev=0.012); u.rbox((s * 0.52, 0.25, 0.86), (0.30, 0.50, 0.40), 'planks', bev=0.015)
    u.rbox((0, 0.85, 0.80), (0.5, 0.35, 0.08), 'planks_dark', bev=0.01)
    k = P('cc_gun'); k.loc = GUN; kg = P('cc_gunglow'); kg.loc = GUN             # closed turret, twin beam barrels
    k.profile([(-0.95, 0.42), (0.85, 0.42), (0.95, 0.85), (0.55, 1.28), (-0.35, 1.28), (-1.05, 0.80)], -0.62, 0.62, 'panel', bev=0.05)
    for s in (-1, 1): k.rbox((s * 0.70, -0.05, 0.86), (0.20, 1.2, 0.55), 'dmetal', bev=0.04); k.rbox((s * 0.30, -1.55, 0.86), (0.17, 1.3, 0.20), 'dmetal', bev=0.03); kg.box((s * 0.30, -1.55, 0.97), (0.05, 1.1, 0.03), 'glow'); kg.box((s * 0.30, -2.21, 0.86), (0.10, 0.02, 0.10), 'glow')
    kg.box((0, -0.98, 0.93), (0.5, 0.03, 0.06), 'glow', 0, -0.6); kg.box((0, 0.1, 1.29), (0.08, 0.7, 0.02), 'glow')

    for q in (k, kg): bmesh.ops.transform(q.bm, matrix=Matrix.Diagonal((1.3, 1.2, 1.25, 1)), verts=list(q.bm.verts))

    # ---- shot down: chunks out of the roof and walls, bare rods, soot
    d_ = P('dmg'); rr = random.Random(9)
    for (x, y, z, s) in ((BX + 2.4, SE + .3, RZ, 1.0), (EE - .3, BY + 1.9, RZ, .9), (BX - 2.7, SE + .5, RZ, .8)):
        for i in range(6): d_.rbox((x + rr.uniform(-.8, .8) * s, y + rr.uniform(-.8, .8) * s, z + rr.uniform(-.02, .22)), (rr.uniform(.3, .9) * s, rr.uniform(.3, .7) * s, rr.uniform(.15, .4)), 'char' if i % 3 == 0 else 'oldconc', rr.uniform(0, 3), rr.uniform(-.5, .5), rr.uniform(-.5, .5), 0.04)
        for i in range(7): a = rr.uniform(0, 6.28); d_.cyl((x, y, z), (x + math.cos(a) * .9 * s, y + math.sin(a) * .9 * s, z + rr.uniform(.2, .9)), 0.02, 'rust', seg=4)
        d_.blob((x, y, z), (1.3 * s, 1.1 * s, 0.03), 'char', int(x * 10), 3)
    W.rubble(d_, (BX + 2.4, SE - 1.2, 0), 1.6, 16, ('oldconc', 'oldconc', 'char'), 14); W.rubble(d_, (EE + 1.0, BY + 1.7, 0), 1.3, 13, ('oldconc', 'char', 'oldconc'), 15); W.rubble(d_, (dx, -4.9, 0), 1.0, 8, ('char', 'oldconc'), 16)
    for i in range(5): d_.log((rr.uniform(-4, 4), -4.4 + rr.uniform(-.8, .8), 0.12), (rr.uniform(-4, 4), -4.2 + rr.uniform(-.8, .8), 0.2), 0.09, 'char', 7)

    allp = [m, nt, ub, uf, ug, cc, cg, cs, gun, n, u, k, kg, d_]
    root = bpy.data.objects.new('stronghold', None); bpy.context.scene.collection.objects.link(root)
    obs = {}
    for p in allp: o = p.finish(root); obs[p.name] = o
    core = obs['main']; stain(core)
    fixed = {k_: o for k_, o in obs.items() if k_ not in ('gun', 'nt_gun', 'ub_gun', 'cc_gun', 'cc_gunglow', 'cc_spin', 'ub_glow', 'cc_glow', 'ub_flag')}
    for k_ in ('nt_main', 'ub_main', 'cc_main', 'dmg'): shade([core, fixed[k_]], only=[fixed[k_]])
    shade([core])
    for k_ in ('gun', 'nt_gun', 'ub_gun', 'cc_gun', 'cc_spin'): shade([obs[k_]])
    for p in allp: obs[p.name].location = getattr(p, 'loc', (0, 0, 0))
    bpy.context.view_layer.update(); bpy.ops.object.select_all(action='DESELECT')
    for o in list(obs.values()) + [root]: o.select_set(True)
    bpy.context.view_layer.objects.active = root
    bpy.ops.export_scene.gltf(filepath=os.path.join(W.OUT, 'stronghold.glb'), use_selection=True, export_format='GLB', export_yup=True, export_apply=True, export_tangents=True, export_vertex_color='ACTIVE')
    for k_, o in obs.items(): print('  ', k_, sum(len(q.vertices) - 2 for q in o.data.polygons), 'triangles')
    print('exported stronghold')

def stain(o):
    """rain streaks below the roof edge, damp at the foot, blotches"""
    me = o.data; col = me.color_attributes[0]
    for p in me.polygons:
        for li in p.loop_indices:
            c = me.vertices[me.loops[li].vertex_index].co; up = abs(p.normal.z) > 0.7
            s = noise.noise(Vector((c.x * 2.6, c.y * 2.6, 0 if not up else 3)) ) if not up else noise.noise(Vector((c.x * .8, c.y * .8, 9)))
            t = noise.noise(c * 0.9 + Vector((7, 0, 0)))
            k = 0.95 - 0.75 * max(0.0, s + 0.08) - 0.45 * max(0.0, t) - (0.22 * max(0.0, 1 - c.z / 0.7) if not up else 0)
            q = col.data[li].color; col.data[li].color = (q[0] * k, q[1] * k * 0.985, q[2] * k * 0.95, 1)

# ------------------------------------------------------------------ shot down: what stays on the ground (nothing above 0.35 m) and the pieces that fly
def low_pieces():
    """barr_*_low: 2 m of rubble along +X; barr_*_bit1, _bit2: single pieces round the origin, thrown by scripts/world/barricade_fall.gd"""
    R.seed(61)
    def heap(p, mat, n, h, seed):
        for i in range(n):
            p.blob((2.0 * (i + 0.5) / n, R.uniform(-.15, .10), -0.03), (R.uniform(.55, .75), R.uniform(.50, .72), h * R.uniform(.75, 1.1)), mat, seed + i, 2)
    m = Part('main'); heap(m, 'dirt', 3, 0.15, 210)
    for (x, y, z, a, t) in ((0.25, -0.62, 0.09, 0.3, 0.1), (0.75, 0.42, 0.10, 1.2, -0.2), (0.95, -0.22, 0.20, 0.2, 0.25), (1.35, -0.72, 0.09, 2.3, 0.0), (1.6, 0.12, 0.19, 1.0, -0.2), (1.85, -0.4, 0.13, 0.1, 0.3), (0.35, 0.05, 0.19, 1.9, 0.2)): m.bag((x, y, z), a, 1.2, tilt=t, seg=(8, 6))
    m.log((0.05, 0.62, 0.12), (1.25, 0.34, 0.19), 0.14, seg=7); m.log((1.1, 0.74, 0.09), (1.95, 0.52, 0.13), 0.12, seg=7); m.log((0.8, 0.2, 0.12), (1.5, 0.55, 0.30), 0.06, seg=6)
    export('barr_ub_low', [m])
    m = Part('main'); m.ao = False; m.grime = False; m.bag((0, 0, 0), 0, 1.22, seg=(10, 6)); export('barr_ub_bit1', [m])
    m = Part('main'); m.grime = False; m.rbox((0, 0, 0), (0.85, 0.13, 0.05), 'planks', bev=0.01); m.rbox((0.48, 0.03, 0.0), (0.22, 0.05, 0.035), 'planks', 0.1, bev=0.01); m.rbox((-0.47, -0.03, 0.0), (0.18, 0.04, 0.04), 'planks', -0.15, bev=0.01); export('barr_ub_bit2', [m])

    def chunk(p, c, s, mat, seed, turn=(0, 0, 0)):
        """broken concrete: a cut block with flat faces, not a round stone"""
        rr = random.Random(seed); r = bmesh.ops.create_cube(p.bm, size=1.0); vs = r['verts']
        for v in vs: v.co = Vector([k * rr.uniform(.72, 1.15) for k in v.co])
        for _ in range(2):
            n = Vector((rr.uniform(-1, 1), rr.uniform(-1, 1), rr.uniform(-.3, 1))).normalized(); vs = [v for v in vs if v.is_valid]
            fs = list({f for v in vs for f in v.link_faces}); geom = vs + list({e for f in fs for e in f.edges}) + fs
            out = bmesh.ops.bisect_plane(p.bm, geom=geom, plane_co=n * 0.42, plane_no=n, clear_outer=True)
            es = [e for e in out['geom_cut'] if isinstance(e, bmesh.types.BMEdge)]
            if es: bmesh.ops.contextual_create(p.bm, geom=es)
            vs = list({v for f in fs if f.is_valid for v in f.verts} | {v for e in es if e.is_valid for v in e.verts})
        M = Matrix.Translation(c) @ Matrix.Rotation(turn[2], 4, 'Z') @ Matrix.Rotation(turn[1], 4, 'Y') @ Matrix.Rotation(turn[0], 4, 'X') @ Matrix.Diagonal((*s, 1))
        p._add([v for v in vs if v.is_valid], mat, M)
    m = Part('main'); heap(m, 'bconc', 3, 0.11, 230)
    for i in range(15):
        s = R.uniform(.16, .46); chunk(m, (R.uniform(0.0, 2.0), R.uniform(-.75, .7), s * 0.18), (s * 1.3, s, s * .62), 'oldconc', 300 + i, (R.uniform(-.4, .4), R.uniform(-.4, .4), R.uniform(0, 3)))
    chunk(m, (0.55, 0.1, 0.13), (0.95, 0.5, 0.30), 'oldconc', 340, (0.25, 0.08, 0.2)); chunk(m, (1.5, -0.12, 0.12), (0.8, 0.46, 0.28), 'oldconc', 341, (-0.3, 0.1, -0.35))
    m.rbox((1.0, 0.52, 0.12), (1.0, 0.36, 0.05), 'dplate', 0.25, 0.22, bev=0.014); m.rbox((0.45, -0.62, 0.08), (0.7, 0.30, 0.05), 'dplate', -0.5, -0.12, bev=0.014)
    for (x, y, a) in ((0.95, 0.15, 0.4), (1.02, -0.05, -0.5), (1.12, 0.05, 1.4), (0.12, 0.05, 2.7)): m.cyl((x, y, 0.12), (x + .45 * math.cos(a), y + .45 * math.sin(a), 0.30), 0.016, 'rust', seg=5)
    export('barr_cc_low', [m])
    m = Part('main'); m.ao = False; m.grime = False; chunk(m, (0, 0, 0), (0.50, 0.36, 0.28), 'oldconc', 352); export('barr_cc_bit1', [m])
    m = Part('main'); m.grime = False; m.rbox((0, 0, 0), (0.75, 0.32, 0.045), 'dplate', bev=0.014); m.rbox((0.1, 0.14, 0.05), (0.13, 0.05, 0.10), 'dplate', bev=0.01); export('barr_cc_bit2', [m])

if __name__ == '__main__':
    which = sys.argv[sys.argv.index('--') + 1] if '--' in sys.argv else 'all'
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if which in ('all', 'barr'): ub_pieces(); cc_pieces()
    if which in ('all', 'hold'): stronghold()
    if which in ('all', 'low'): low_pieces()
