"""Automatic turrets, manned guns, base walls and what grows round buildings (assets/env/struct/ub_turret, cc_turret, ub_gun, cc_gun, wall_*, camp_*), owner: structures.
Run: tools/blender/world_blender.sh tools/blender/structures_base.py -- [turret | gun | wall | camp | all]
Same conventions as structures_fort.py. Barrels along -Y (Godot +Z). Walls end at TOP so that they hide nobody from the fixed camera."""
import bpy, bmesh, math, random, os, sys
from mathutils import Vector, Matrix, noise
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import world_structures as W
import structures_fort as F
from structures_fort import Part, bags
R = F.R
TOP = 1.08          # solid part of a wall: men shoot over it like over a barricade. Single bags and blocks stand up to 1.3

def P(name, loc=None, ao=True):
    p = Part(name); p.ao = ao; p.loc = loc or (0, 0, 0); return p

def merge(ps, **to):
    """fewer materials, fewer draws: merge(parts, planks='bark')"""
    for p in ps:
        for a, b in to.items():
            if a in p.mats:
                i = p.mats.index(a); j = p.mi(b)
                for f in p.bm.faces:
                    if f.material_index == i: f.material_index = j
        used = sorted({f.material_index for f in p.bm.faces}); new = [p.mats[i] for i in used]
        for f in p.bm.faces: f.material_index = used.index(f.material_index)
        p.mats = new

def export(name, ps):
    """like structures_fort.export, but parts keep their own origin (p.loc); each group (name before _) is shaded by itself"""
    root = bpy.data.objects.new(name, None); bpy.context.scene.collection.objects.link(root); obs = []
    for p in ps:
        if len(p.bm.faces): obs.append((p, p.finish(root)))
    for p, o in obs:
        if p.ao and 'glow' not in p.name: F.shade([o])
    for p, o in obs: o.location = p.loc
    bpy.context.view_layer.update(); bpy.ops.object.select_all(action='DESELECT')
    for o in [o for _, o in obs] + [root]: o.select_set(True)
    bpy.context.view_layer.objects.active = root
    bpy.ops.export_scene.gltf(filepath=os.path.join(W.OUT, name + '.glb'), use_selection=True, export_format='GLB', export_yup=True, export_apply=True, export_tangents=True, export_vertex_color='ACTIVE')
    for p, o in obs:
        print('exported', name, p.name, sum(len(q.vertices) - 2 for q in o.data.polygons), 'triangles', len(o.data.materials), 'materials, top %.2f' % (max(v.co.z for v in o.data.vertices) + p.loc[2]))
    for o in [o for _, o in obs] + [root]: bpy.data.objects.remove(o)

def bag_ring(p, r, z, n, a0=0.0, a1=math.tau, s=1.2, seg=(8, 6)):
    for i in range(n):
        a = a0 + (a1 - a0) * (i + .5) / n; p.bag((r * math.cos(a), r * math.sin(a), z), a + math.pi / 2, s, seg=seg)

def charm(p, g, x, y, z0, z1, gem=0.10):
    """a crooked stake with cloth strips and a crystal tied to it"""
    top = Vector((x + R.uniform(-.08, .08), y, z1)); p.log((x, y, z0), top, 0.045, seg=6)
    g.prism(top + Vector((0, 0, -.12)), top + Vector((.03, -.03, .42)), gem, 'crystal', 6)
    g.prism(top + Vector((.05, 0, -.08)), top + Vector((.22, -.06, .20)), gem * .6, 'crystal', 5)
    p.cyl(top + Vector((0, 0, -.18)), top + Vector((0, 0, -.06)), 0.09, 'canvas', seg=7)
    for k in range(2):
        a = top + Vector((0, 0, -.2 - k * .22)); q = R.uniform(-.1, .1)
        p.quad([a, a + Vector((.34, -.08 + q, -.05)), a + Vector((.32, -.09 + q, -.18)), a + Vector((0, 0, -.14))], 'banner' if k == 0 else 'canvas')

# ------------------------------------------------------------------ Unbound guns
def mg(h, twin, grips, k=1.0):
    """old machine gun, origin on the pivot. grips: handles for a man; without them it is one that turns by itself"""
    old = set(h.bm.verts)
    for s in ((-1, 1) if twin else (0,)):
        x = s * 0.17
        h.rbox((x, 0.10, .26), (.19, .95, .25), 'steel', bev=.02); h.cyl((x, -.32, .28), (x, -1.75, .28), .045, 'steel', seg=8)
        h.cyl((x, -.32, .28), (x, -1.15, .28), .088, 'rust', seg=9); h.cyl((x, -1.70, .28), (x, -1.90, .28), .06, 'steel', .085, 8)
        for i in range(4): h.cyl((x, -.42 - i * .2, .28), (x, -.46 - i * .2, .28), .10, 'steel', seg=8)
        h.rbox((x + (.30 if s >= 0 else -.30), .05, .20), (.24, .40, .32), 'bark', bev=.015)
    if grips:
        h.rbox((0, .60, .20), (.40, .06, .07), 'steel', bev=.01)
        for s in (-1, 1): h.rbox((s * .17, .72, .20), (.05, .24, .06), 'bark', bev=.01); h.rbox((s * .17, .82, .16), (.055, .06, .16), 'bark', bev=.01)
    for v in h.bm.verts:
        if v not in old: v.co *= k

def gem(p, g, at, h, r):
    """crystal cluster tied on with cloth"""
    at = Vector(at); g.prism(at, at + Vector((.02, -.02, h)), r, 'crystal', 6)
    for a in (0.4, 2.5, 4.4): g.prism(at, at + Vector((math.cos(a) * h * .38, math.sin(a) * h * .38, h * .55)), r * .55, 'crystal', 5)
    p.cyl(at + Vector((0, 0, -.05)), at + Vector((0, 0, .06)), r * 1.35, 'canvas', seg=8)

def ub_turret():
    """turns by itself: a gun on a stump with a crystal on its back, closed ring of stones and bags, nowhere for a man to stand"""
    R.seed(301)
    m = P('a1_main'); g = P('a1_glow')
    m.blob((0, 0, .02), (1.35, 1.35, .16), 'dirt', 401, 2)
    bag_ring(m, .95, .13, 9); bag_ring(m, .88, .34, 8, .3, .3 + math.tau)
    m.log((0, 0, 0), (0, 0, 1.05), .25, seg=9)
    for i in range(3): a = i * 2.09 + .5; m.log((.72 * math.cos(a), .72 * math.sin(a), .1), (.16 * math.cos(a), .16 * math.sin(a), .98), .07, seg=6)
    m.cyl((0, 0, .80), (0, 0, .92), .29, 'canvas', seg=9); charm(m, g, -1.05, .95, 0, 1.55, .08)
    h = P('head1', (0, 0, 1.18)); hg = P('head1_glow', (0, 0, 1.18)); h.cyl((0, 0, -.18), (0, 0, .14), .11, 'steel', .08, 8); mg(h, False, False); gem(h, hg, (0, .42, .42), .52, .12)
    for s in (-1, 1): h.rbox((s * .33, -.28, .34), (.36, .04, .52), 'rust', s * .24, .14, bev=.01)

    m2 = P('a2_main'); g2 = P('a2_glow')                           # better: a log crib filled with earth, bags on top, twin gun, more crystals
    m2.blob((0, 0, .02), (1.85, 1.85, .16), 'dirt', 402, 2)
    for r in range(4):
        z = .16 + r * .25; q = 1.22 - r * .02
        for s in (-1, 1):
            if r % 2 == 0: m2.log((-q - .22, s * q, z), (q + .22, s * q, z), .14, seg=6)
            else: m2.log((s * q, -q - .22, z), (s * q, q + .22, z), .14, seg=6)
    for s in (-1, 1): m2.rbox((0, s * 1.16, .50), (2.25, .05, .85), 'bark'); m2.rbox((s * 1.16, 0, .50), (.05, 2.25, .85), 'bark')
    m2.box((0, 0, .95), (2.35, 2.35, .10), 'dirt')
    for i in range(16):
        t = (i % 4 + .5) / 4 * 2.3 - 1.15; sd = i // 4; m2.bag(((t, -1.12), (1.12, t), (t, 1.12), (-1.12, t))[sd] + (1.10,), (0, math.pi / 2)[sd % 2], 1.2, seg=(8, 6))
        if sd < 2 and i % 4 < 3: m2.bag(((t + .28, -1.10), (1.10, t + .28))[sd] + (1.31,), (0, math.pi / 2)[sd], 1.2, seg=(8, 6))
    m2.rbox((-.30, -1.42, .52), (1.15, .05, .85), 'rust', 0, .07, bev=.01); m2.rbox((1.42, .35, .50), (.05, 1.0, .80), 'rust', 0, 0, -.07, bev=.01)
    m2.log((0, 0, .9), (0, 0, 1.55), .24, seg=9); m2.cyl((0, 0, 1.30), (0, 0, 1.42), .28, 'canvas', seg=9)
    charm(m2, g2, -1.45, 1.40, 0, 2.3, .13); charm(m2, g2, 1.50, 1.48, 0, 1.9, .10); charm(m2, g2, -1.50, -1.45, 0, 1.5, .09)
    h2 = P('head2', (0, 0, 1.68)); hg2 = P('head2_glow', (0, 0, 1.68)); h2.cyl((0, 0, -.18), (0, 0, .16), .14, 'steel', .10, 8); mg(h2, True, False, 1.12); gem(h2, hg2, (0, .48, .46), .80, .17)
    for s in (-1, 1): h2.rbox((s * .50, -.34, .44), (.62, .04, .85), 'rust', s * .24, .14, bev=.01)

    w = P('wreck'); w.blob((0, 0, .0), (1.5, 1.5, .16), 'dirt', 403, 2)
    for i in range(12): a = R.uniform(0, 6.28); q = R.uniform(.5, 1.7); w.bag((q * math.cos(a), q * math.sin(a), .12), R.uniform(0, 3), 1.15, seg=(8, 6))
    for (a, b) in (((-1.4, .4, .15), (.5, 1.0, .3)), ((.2, .2, .1), (.5, .3, .8))): w.log(a, b, .13, 'planks_dark', 6)
    w.rbox((-.3, -.2, .34), (.24, 1.0, .24), 'steel', .9, .25); w.cyl((.1, -.55, .40), (1.05, -1.2, .16), .05, 'steel', seg=7); w.rbox((-.9, -.8, .22), (.8, .04, .7), 'rust', .4, 1.2)
    merge([m, h, m2, h2, w], planks='bark', planks_dark='bark', roof='rust'); export('ub_turret', [m, g, h, hg, m2, g2, h2, hg2, w])

GUN = (0, -.80, 1.22)                                              # pivot of a manned gun; the man stands 1.3 m behind it and swings round with it (up to 60 degrees each way)
def ub_manned():
    """the strong gun: a horseshoe of logs and bags open to the back, boards for the gunner"""
    R.seed(311); m = P('main')
    m.blob((0, -.2, -.02), (1.95, 1.95, .14), 'dirt', 411, 2)
    for r in range(4):                                             # front and flanks, lower in the middle so that the barrel swings freely
        n = 11 if r < 3 else 0; a0, a1 = math.pi * .98, math.pi * 2.02
        for i in range(n): a = a0 + (a1 - a0) * (i + .5 * (r % 2) + .25) / n; m.bag((1.55 * math.cos(a), -.35 + 1.28 * math.sin(a), .13 + r * .215), a + math.pi / 2, 1.25, seg=(7, 5))
        for s in (-1, 1):
            for i in range(2): m.bag((s * (1.58 - r * .02), .05 + i * .62 + .2 * (r % 2), .13 + r * .215), math.pi / 2, 1.25, seg=(7, 5))
    for s in (-1, 1):
        for y in (-.9, .1, 1.15): m.log((s * 1.88, y, -.1), (s * 1.80, y, 1.12), .08, seg=6)
        for z in (.22, .52, .82): m.log((s * 1.80, -1.1, z), (s * 1.80, 1.3, z), .11, seg=6)
    for i in range(6): m.rbox((0, -.32 + i * .30, .10), (2.0 - .1 * (i % 2), .24, .05), 'bark', R.uniform(-.03, .03), bev=.01)
    for a in (-1.57, .52, 2.62): m.cyl((GUN[0], GUN[1], .95), (GUN[0] + .55 * math.cos(a), GUN[1] + .55 * math.sin(a), .08), .045, 'steel', seg=6)     # tripod
    W.crate(m, (-1.15, .75, .33), .48, .2, 'bark'); m.rbox((1.18, .62, .26), (.34, .5, .30), 'rust', .1, bev=.02)
    h = P('head1', GUN); h.cyl((0, 0, -.32), (0, 0, .14), .10, 'steel', .08, 8); mg(h, False, True, 1.18)
    for s in (-1, 1): h.rbox((s * .40, -.36, .22), (.50, .05, .58), 'rust', s * .24, .14, bev=.01)           # low shield: the man's head and shoulders stay in sight
    c = P('cover', GUN)                                            # nobody there: an old tarp over breech and grips
    N = 7; gr = [[c.bm.verts.new(((i / N - .5) * 1.10, -.62 + j / N * 1.72, .50 - .62 * abs(i / N - .5) ** 1.6 * 2.2 - .10 * abs(j / N - .4) + .05 * noise.noise(Vector((i * .8, j * .8, 1))))) for j in range(N + 1)] for i in range(N + 1)]
    for i in range(N):
        for j in range(N): f = c.bm.faces.new((gr[i][j], gr[i + 1][j], gr[i + 1][j + 1], gr[i][j + 1])); f.material_index = c.mi('sandbag'); f.smooth = True; f[c.pv] = .75
    w = P('wreck'); w.blob((0, 0, .0), (1.7, 1.7, .15), 'dirt', 412, 2)
    for i in range(16): a = R.uniform(2.8, 6.6); q = R.uniform(.9, 1.9); w.bag((q * math.cos(a), q * math.sin(a), .12), R.uniform(0, 3), 1.2, seg=(7, 5))
    w.log((-1.7, .2, .15), (-.3, 1.2, .25), .12, 'planks_dark', 6); w.log((1.6, -.8, .12), (1.2, .9, .30), .12, 'planks_dark', 6); w.rbox((.2, -.2, .30), (.24, 1.0, .24), 'steel', .7, .25); w.cyl((-.2, -.7, .34), (-1.0, -1.6, .14), .055, 'steel', seg=7)
    merge([m, h, w], planks='bark', planks_dark='bark', roof='rust'); export('ub_gun', [m, h, c, w])

def cc_manned():
    """heavy laser on a mount behind a low armoured parapet, a lit plate where the gunner stands"""
    R.seed(312); m = P('main'); g = P('glow')
    m.rbox((0, 0, .05), (3.5, 3.5, .14), 'oldconc', bev=.03)
    for i, a in enumerate((-2.62, -1.57, -.52)):
        x, y = 1.42 * math.cos(a), -.25 + 1.25 * math.sin(a); L = 1.55
        m.rbox((x, y, .48), (L, .40, .78), 'oldconc', a + math.pi / 2, bev=.05); m.rbox((x * 1.12, y - .17 * abs(math.sin(a)), .62), (L * .92, .09, .52), 'dplate', a + math.pi / 2, -.10, bev=.02); m.rbox((x, y, .90), (L * .96, .34, .10), 'dplate', a + math.pi / 2, bev=.03)
        g.box((x * 1.165, y - .235 * abs(math.sin(a)), .80), (L * .7, .02, .045), 'glow', a + math.pi / 2)
    for s in (-1, 1): m.rbox((s * 1.50, .62, .42), (.36, 1.30, .68), 'oldconc', bev=.05); m.rbox((s * 1.50, .62, .80), (.40, 1.32, .10), 'dplate', bev=.03)
    m.rbox((0, .30, .14), (1.9, 1.25, .06), 'dmetal', bev=.015); g.box((0, .93, .15), (1.5, .04, .05), 'glow')
    ngon(m, .42, .30, .10, .95, 'dmetal', 10); m.cyl((.3, -.5, .2), (1.2, .5, .3), .05, 'cable', seg=5); m.rbox((1.12, .72, .36), (.36, .6, .45), 'dplate', bev=.04); g.box((.93, .72, .42), (.02, .35, .05), 'glow')
    h = P('head1', GUN); hg = P('head1_glow', GUN); ngon(h, .30, .24, -.28, .08, 'dmetal', 10)
    h.profile([(-.62, .02), (.42, .06), (.46, .32), (.18, .46), (-.44, .46), (-.70, .26)], -.24, .24, 'panel', bev=.035); h.rbox((0, -1.18, .26), (.22, 1.25, .24), 'dmetal', bev=.035)
    for i in range(4): h.rbox((0, -.82 - i * .28, .26), (.32, .08, .34), 'dplate', bev=.02)
    for s in (-1, 1): h.rbox((s * .44, -.42, .20), (.46, .06, .60), 'dplate', s * .26, .14, bev=.02); h.rbox((s * .20, .58, .24), (.05, .30, .06), 'dmetal', bev=.01); h.rbox((s * .20, .72, .20), (.06, .06, .18), 'dmetal', bev=.01); hg.box((s * .115, -1.18, .30), (.02, 1.0, .04), 'glow')
    hg.box((0, -1.82, .26), (.13, .03, .13), 'glow'); hg.box((0, -.10, .468), (.08, .55, .02), 'glow'); hg.box((0, .44, .38), (.28, .02, .10), 'glow', 0, -.5)
    w = P('wreck'); w.rbox((0, 0, .05), (3.5, 3.5, .14), 'oldconc', bev=.03); W.rubble(w, (0, -.5, .1), 1.6, 15, ('oldconc', 'char', 'oldconc'), 19); w.rbox((-.7, -1.2, .35), (1.4, .38, .6), 'oldconc', .5, .3, bev=.05); w.rbox((.6, -.3, .34), (.26, 1.5, .26), 'dmetal', -.9, .2, bev=.03); w.rbox((.2, .7, .16), (.9, .06, .6), 'dplate', .5, 1.4, bev=.02)
    export('cc_gun', [m, g, h, hg, w])

# ------------------------------------------------------------------ Concord turret: automatic laser
def ngon(p, r0, r1, z0, z1, mat, n=8):
    p.cyl((0, 0, z0), (0, 0, z1), r0, mat, r1, n, False)

def sentry(h, g, twin):
    ngon(h, .46, .40, -.16, .06, 'dmetal', 12)
    if twin:
        h.profile([(-.72, .04), (.78, .04), (.90, .40), (.52, .80), (-.30, .80), (-.86, .38)], -.52, .52, 'panel', bev=.04)
        for s in (-1, 1):
            h.rbox((s * .62, .02, .40), (.20, 1.15, .50), 'dplate', bev=.04); h.rbox((s * .62, -1.15, .42), (.17, 1.25, .19), 'dmetal', bev=.03)
            for k in range(3): h.rbox((s * .62, -.80 - k * .30, .42), (.25, .07, .27), 'dplate', bev=.02)
            g.box((s * .62, -1.15, .525), (.05, 1.05, .03), 'glow'); g.box((s * .62, -1.79, .42), (.11, .03, .11), 'glow')
        h.rbox((0, .55, .98), (.10, .55, .42), 'dplate', bev=.02); g.box((0, -.60, .62), (.42, .16, .05), 'glow', 0, .70); g.box((0, .10, .812), (.09, .72, .02), 'glow')
    else:
        h.profile([(-.55, .04), (.55, .04), (.64, .32), (.36, .60), (-.22, .60), (-.64, .30)], -.34, .34, 'panel', bev=.035)
        h.rbox((0, -.98, .30), (.16, 1.05, .18), 'dmetal', bev=.03); h.rbox((0, -.72, .30), (.24, .10, .26), 'dplate', bev=.02); h.rbox((0, -1.10, .30), (.24, .10, .26), 'dplate', bev=.02)
        for s in (-1, 1): h.rbox((s * .42, .10, .32), (.14, .72, .34), 'dplate', bev=.03)
        g.box((0, -.98, .40), (.045, .85, .025), 'glow'); g.box((0, -1.52, .30), (.10, .03, .10), 'glow'); g.box((0, -.44, .47), (.30, .10, .04), 'glow', 0, .70)

def cc_turret():
    R.seed(302)
    m = P('a1_main'); g = P('a1_glow')
    ngon(m, 1.55, 1.48, -.15, .16, 'oldconc'); ngon(m, 1.22, 1.02, .16, .62, 'oldconc'); ngon(m, .86, .86, .66, .80, 'dplate', 12); ngon(m, .60, .46, .80, 1.10, 'dmetal', 12); ngon(g, .80, .80, .60, .67, 'glow', 12)
    for i in range(8):
        a = (i + .5) * math.tau / 8
        if i % 2 == 0: m.rbox((1.12 * math.cos(a), 1.12 * math.sin(a), .40), (.16, .52, .56), 'dplate', a, 0, -.36, bev=.025)
        else: g.box((1.145 * math.cos(a), 1.145 * math.sin(a), .36), (.03, .40, .05), 'glow', a, 0, -.36)
    m.rbox((1.35, 1.15, .42), (.55, .45, .68), 'dmetal', .2, bev=.04); m.cyl((1.15, .95, .3), (.6, .5, .55), .05, 'cable', seg=6)
    h = P('head1', (0, 0, 1.26)); hg = P('head1_glow', (0, 0, 1.26)); sentry(h, hg, False)

    m2 = P('a2_main'); g2 = P('a2_glow')
    ngon(m2, 1.80, 1.72, -.15, .20, 'oldconc'); ngon(m2, 1.42, 1.14, .20, 1.05, 'oldconc'); ngon(m2, 1.00, 1.00, 1.12, 1.30, 'dplate', 12); ngon(m2, .68, .54, 1.30, 1.72, 'dmetal', 12); ngon(g2, .94, .94, 1.04, 1.13, 'glow', 12)
    for i in range(4):
        a = i * math.tau / 4 + math.pi / 4; c, s = math.cos(a), math.sin(a)
        m2.rbox((1.42 * c, 1.42 * s, .55), (.62, .42, 1.15), 'dplate', a, 0, -.30, bev=.05); m2.rbox((1.66 * c, 1.66 * s, .16), (.55, .60, .30), 'dmetal', a, bev=.04); g2.box((1.56 * c, 1.56 * s, .72), (.03, .10, .62), 'glow', a, 0, -.30)
        b = i * math.tau / 4; c, s = math.cos(b), math.sin(b); m2.rbox((1.31 * c, 1.31 * s, .60), (.09, .72, .56), 'dplate', b, 0, -.30, bev=.025)
    m2.rbox((-1.55, 1.55, .48), (.75, .60, .85), 'dmetal', .78, bev=.05); g2.box((-1.33, 1.33, .80), (.03, .3, .06), 'glow', -.78)
    m2.cyl((1.62, 1.62, 0), (1.62, 1.62, 2.7), .035, 'dmetal', seg=6); g2.box((1.62, 1.62, 2.74), (.10, .10, .14), 'glow')
    h2 = P('head2', (0, 0, 1.88)); hg2 = P('head2_glow', (0, 0, 1.88)); sentry(h2, hg2, True)

    w = P('wreck'); ngon(w, 1.55, 1.48, -.15, .14, 'oldconc'); ngon(w, 1.18, .95, .14, .42, 'char'); W.rubble(w, (0, 0, .2), 1.6, 14, ('oldconc', 'char', 'oldconc'), 9)
    w.rbox((.55, -.65, .50), (.70, 1.0, .50), 'dplate', .8, .5, .3, bev=.04); w.rbox((1.1, -1.35, .25), (.16, 1.1, .18), 'dmetal', .8, .25, bev=.03); w.rbox((-.6, .4, .55), (.8, .06, .6), 'char', .5, .9)
    for i in range(6): a = R.uniform(0, 6.28); w.cyl((.4 * math.cos(a), .4 * math.sin(a), .35), (.9 * math.cos(a), .9 * math.sin(a), .95), .02, 'rust', seg=4)
    export('cc_turret', [m, g, h, hg, m2, g2, h2, hg2, w])

# ------------------------------------------------------------------ base walls. +X along the line, front = -Y
def ub_wall(m, x0, x1, scrap=True):
    """earth between two log faces, bags along the top; stakes and old sheets in front"""
    L = x1 - x0
    m.profile([(-1.02, -.05), (.62, -.05), (.44, .82), (-.42, .82)], x0, x1, 'dirt', bev=.03)
    for (z, y, r) in ((.17, -.86, .16), (.46, -.74, .15), (.72, -.62, .13)): m.log((x0 - .03, y, z), (x1 + .03, y + R.uniform(-.02, .02), z), r, seg=6)
    for (z, y, r) in ((.20, .58, .15), (.50, .52, .14), (.76, .46, .11)): m.log((x0 - .03, y, z), (x1 + .03, y, z), r, seg=6)
    n = max(1, round(L / .72))
    for i in range(n):
        x = x0 + L * (i + .5) / n
        m.bag((x, -.22, .93), 0, 1.25, seg=(8, 5)); m.bag((x + .16, .16, .92), 0, 1.2, seg=(8, 5))
        if i % 3 == 0: m.bag((x + .3, -.06, TOP + .08), R.uniform(-.2, .2), 1.2, seg=(8, 5))
    k = max(1, round(L / 1.35))
    for i in range(k): x = x0 + L * (i + .5) / k; m.log((x, -1.08, -.1), (x + R.uniform(-.05, .05), -.62, TOP + .12), .085, seg=6)
    if scrap:
        x = x0 + L * R.uniform(.35, .65); m.rbox((x, -.93, .54), (min(1.05, L * .6), .04, .80), 'roof', 0, -.33, R.uniform(-.06, .06), bev=.01)
        if L > 3: m.rbox((x0 + .7, -.95, .46), (.85, .04, .68), 'roof', 0, -.33, .08, bev=.01)

def ub_walls():
    R.seed(303)
    for nm, a, b in (('a', 0, 2.0), ('d', 0, 2.83), ('s', -2.0, 2.0)): m = P('main'); ub_wall(m, a, b); export('wall_ub_' + nm, [m])
    def end(m, x, d):
        """closed end: earth held by upright logs, higher than the wall by a hand"""
        for i in range(6): y = -.95 + i * .31; m.log((x + d * .10, y, -.1), (x + d * .06, y * .82, TOP + R.uniform(.05, .30)), .15, seg=7)
        for i in range(3): m.bag((x + d * .42, -.6 + i * .5, .12), math.pi / 2, 1.2, seg=(8, 5))
    m = P('main'); ub_wall(m, 0, .95, False); end(m, .95, 1); merge([m], planks='bark', planks_dark='bark', canvas='sandbag', roof='rust'); export('wall_ub_end', [m])
    m = P('main'); g = P('glow'); ub_wall(m, -1.5, 1.5); end(m, 1.5, 1); end(m, -1.5, -1); charm(m, g, 1.55, .75, 0, 1.9); merge([m], planks='bark', planks_dark='bark', canvas='sandbag', roof='rust'); export('wall_ub', [m, g])
    m = P('main'); ub_wall(m, 0, .55, False)
    for i in range(8): m.bag((R.uniform(.6, 1.6), R.uniform(-.8, .6), .11 + (.2 if i < 2 else 0)), R.uniform(0, 3), 1.2, tilt=R.uniform(-.3, .3), seg=(8, 5))
    m.blob((.9, -.1, -.02), (.75, .8, .26), 'dirt', 420, 2); m.log((.5, -.7, .3), (1.7, -.3, .14), .14, seg=7); m.log((.5, .5, .4), (1.5, .8, .12), .13, seg=7); merge([m], planks='bark', planks_dark='bark', canvas='sandbag', roof='rust'); export('wall_ub_brk', [m])
    m = P('main'); g = P('glow')                                   # corner: a round bastion of upright logs, earth inside, a charm on its inner side
    n = 15
    for i in range(n): a = i * math.tau / n; m.log((1.08 * math.cos(a), 1.08 * math.sin(a), -.1), (.96 * math.cos(a), .96 * math.sin(a), TOP + R.uniform(-.02, .20)), .19, seg=6)
    m.cyl((0, 0, .6), (0, 0, TOP - .18), .92, 'dirt', .9, 14); bag_ring(m, .70, TOP - .08, 9, s=1.15, seg=(8, 5)); charm(m, g, 0, 0, .8, 1.95, .11); merge([m], planks='bark', planks_dark='bark', canvas='sandbag', roof='rust'); export('wall_ub_hub', [m, g])

def cc_wall(m, g, x0, x1):
    L = x1 - x0; n = max(1, round(L / 2.0)); W_ = L / n
    base = [(-.80, 0), (.62, 0), (.62, .20), (.40, .38), (.30, .78), (-.36, .78), (-.52, .38), (-.80, .20)]
    for i in range(n):
        a = x0 + i * W_ + .02; b = a + W_ - .04; c = (a + b) / 2
        m.profile(base, a, b, 'oldconc', bev=.03)
        m.profile([(-.50, .70), (.40, .70), (.40, .92), (.22, TOP), (-.28, TOP), (-.50, .92)], a + .02, b - .02, 'dplate', bev=.025)
        for x in ((a + W_ * .27, b - W_ * .27) if W_ > 1.5 else (c,)): m.rbox((x, -.560, .50), (min(.80, W_ * .40), .07, .46), 'dplate', 0, -.20, bev=.02)       # armour on the outer face
        for x in (a + .07, b - .07): m.rbox((x, -.47, .56), (.13, .26, .74), 'dmetal', 0, -.12, bev=.02); m.rbox((x, .37, .55), (.13, .14, .70), 'dmetal', 0, .10, bev=.02)
        g.box((c, -.512, .815), (W_ - .34, .02, .045), 'glow'); g.box((c, .412, .815), (W_ - .34, .02, .045), 'glow')
        m.rbox((c, -.10, TOP + .09), (W_ * .34, .26, .26), 'dplate', bev=.04)

def cc_walls():
    R.seed(304)
    for nm, a, b in (('a', 0, 2.0), ('d', 0, 2.83), ('s', -2.0, 2.0)): m = P('main'); g = P('glow'); cc_wall(m, g, a, b); export('wall_cc_' + nm, [m, g])
    def end(m, g, x, d):
        m.rbox((x + d * .16, -.08, .62), (.42, 1.30, 1.28), 'dplate', bev=.06); m.rbox((x + d * .16, -.08, .14), (.62, 1.62, .30), 'oldconc', bev=.04); m.rbox((x + d * .16, -.08, 1.28), (.30, .95, .10), 'dmetal', bev=.03)
        g.box((x + d * .377, -.08, .66), (.02, .10, .85), 'glow'); g.box((x + d * .16, -.735, .66), (.10, .02, .85), 'glow')
    m = P('main'); g = P('glow'); cc_wall(m, g, 0, .95); end(m, g, .95, 1); export('wall_cc_end', [m, g])
    m = P('main'); g = P('glow'); cc_wall(m, g, -1.5, 1.5); end(m, g, 1.5, 1); end(m, g, -1.5, -1); export('wall_cc', [m, g])
    m = P('main'); g = P('glow'); cc_wall(m, g, 0, .6); W.rubble(m, (1.1, 0, 0), .75, 11, ('oldconc', 'oldconc', 'dmetal'), 17); m.rbox((1.15, -.45, .22), (.95, .07, .6), 'dplate', .5, 1.1, bev=.02)
    for i in range(5): m.cyl((.58, -.25 + i * .12, .5 + i * .08), (.95 + i * .05, -.4 + i * .2, .65 + i * .08), .016, 'rust', seg=4)
    export('wall_cc_brk', [m, g])
    m = P('main'); g = P('glow')
    ngon(m, 1.22, 1.16, -.05, .24, 'oldconc'); ngon(m, .98, .84, .24, .80, 'oldconc'); ngon(m, .96, .96, .87, 1.08, 'dplate'); ngon(m, .92, .70, 1.08, 1.20, 'dplate'); ngon(g, .90, .90, .79, .88, 'glow'); ngon(m, .30, .24, 1.20, 1.48, 'dmetal', 10); ngon(g, .20, .20, 1.48, 1.58, 'glow', 10)
    for i in range(8): a = i * math.tau / 8 + math.pi / 8; m.rbox((.99 * math.cos(a), .99 * math.sin(a), .48), (.14, .16, .70), 'dmetal', a, 0, -.16, bev=.02)
    export('wall_cc_hub', [m, g])

# ------------------------------------------------------------------ the camp round a post: one mesh per step, all inside 3.4 m, open to the south-east corner where men come and go
def ub_camp():
    R.seed(305); ps = []
    m = P('s1_main'); ps.append(m)                                 # supplies
    W.crate(m, (-2.75, -.9, .30), .72, .1); W.crate(m, (-2.80, -.05, .30), .72, -.15); W.crate(m, (-2.75, -.5, .88), .62, .35); W.drum(m, (-2.7, .85, 0)); W.drum(m, (-3.2, 1.25, 0))
    for i in range(5): m.bag((-2.35 + (i % 3) * .25, 1.9 + (i // 3) * .3, .12 + (i // 3) * .1), .3 * i, 1.1, seg=(8, 5))
    m = P('s2_main'); ps.append(m)                                 # net on poles over a table with shells
    px = [(1.3, 1.9, 2.0), (3.3, 1.9, 1.7), (3.3, 3.5, 1.8), (1.3, 3.5, 2.2)]
    for (x, y, h) in px: m.log((x, y, 0), (x, y, h), .05, seg=5)
    N = 7; gr = [[None] * (N + 1) for _ in range(N + 1)]
    for i in range(N + 1):
        for j in range(N + 1):
            u, v = i / N, j / N; q = (Vector(px[0]) * (1 - u) + Vector(px[1]) * u) * (1 - v) + (Vector(px[3]) * (1 - u) + Vector(px[2]) * u) * v
            q.x += (u - .5) * .5; q.y += (v - .5) * .5; q.z += .06 - .35 * math.sin(u * math.pi) * math.sin(v * math.pi) + .06 * noise.noise(q * 2.0); gr[i][j] = m.bm.verts.new(q)
    for i in range(N):
        for j in range(N):
            if noise.noise(Vector((i * .9, j * .9, 2))) < .38: f = m.bm.faces.new((gr[i][j], gr[i + 1][j], gr[i + 1][j + 1], gr[i][j + 1])); f.material_index = m.mi('canvas'); f.smooth = True; f[m.pv] = R.uniform(.5, 1)
    m.rbox((2.2, 2.5, .62), (1.3, .65, .07), 'planks', .08)
    for x in (1.7, 2.7): m.rbox((x, 2.5, .3), (.07, .5, .6), 'planks_dark')
    for i in range(4): m.cyl((1.85 + i * .2, 2.45, .66), (1.85 + i * .2, 2.45, .95), .055, 'rust', .03, 7)
    m = P('s3_main'); g = P('s3_glow'); ps += [m, g]               # lamps, a charm, a small fire place
    for (x, y) in ((-2.4, -2.55), (2.75, -2.45)):
        m.log((x, y, 0), (x + .06, y, 1.95), .05, seg=6); m.log((x + .05, y, 1.85), (x + .42, y - .1, 1.92), .03, seg=5); g.cyl((x + .40, y - .1, 1.55), (x + .40, y - .1, 1.78), .10, 'lamp', seg=8); m.cyl((x + .40, y - .1, 1.78), (x + .40, y - .1, 1.88), .15, 'rust', .05, 8)
    charm(m, g, -2.9, 2.6, 0, 1.9, .12)
    m = P('s4_main'); ps.append(m)                                 # aerial mast with a banner, more shells
    m.log((3.05, .4, 0), (3.05, .4, 4.6), .07, seg=7)
    for z, w in ((4.4, .9), (3.9, 1.2)): m.cyl((3.05 - w / 2, .4, z), (3.05 + w / 2, .4, z), .02, 'steel', seg=5)
    m.quad([(3.08, .38, 3.6), (3.95, .20, 3.5), (3.90, .20, 2.4), (3.08, .38, 2.5)], 'banner')
    for (x, y) in ((2.2, 1.3), (3.4, -.9)): m.cyl((3.05, .4, 3.4), (x, y, 0), .014, 'cable', seg=4)
    W.crate(m, (3.0, -.45, .26), .60, .2); W.crate(m, (3.02, -.42, .74), .5, -.2)
    merge(ps, planks='bark', planks_dark='bark', cable='bark'); export('camp_ub_post', ps)

def cc_camp():
    R.seed(306); ps = []
    def case(m, g, c, s, rz):
        m.rbox(c, s, 'dplate', rz, bev=.05); m.rbox((c[0], c[1], c[2] + s[2] / 2), (s[0] * .75, s[1] * .75, .05), 'dmetal', rz, bev=.015)
        g.box((c[0] + math.sin(rz) * (s[1] / 2 + .01), c[1] - math.cos(rz) * (s[1] / 2 + .01), c[2] + s[2] * .15), (s[0] * .5, .02, .04), 'glow', rz)
    m = P('s1_main'); g = P('s1_glow'); ps += [m, g]
    case(m, g, (-2.85, -.75, .33), (.85, .70, .62), .06); case(m, g, (-2.85, .15, .33), (.85, .70, .62), -.05); case(m, g, (-2.85, -.35, .92), (.75, .62, .50), .1)
    for i in range(3): m.cyl((-3.1 + i * .32, 1.15, 0), (-3.1 + i * .32, 1.15, .85), .14, 'steel', seg=10); m.cyl((-3.1 + i * .32, 1.15, .85), (-3.1 + i * .32, 1.15, .95), .06, 'dmetal', seg=8)
    m = P('s2_main'); g = P('s2_glow'); ps += [m, g]               # awning of plates over a console
    for (x, y, h) in ((1.4, 2.0, 2.15), (3.3, 2.0, 1.85), (3.3, 3.4, 1.85), (1.4, 3.4, 2.15)): m.rbox((x, y, h / 2), (.09, .09, h), 'dmetal', bev=.015)
    for i in range(3): m.rbox((1.62 + i * .74, 2.7, 2.13 - i * .115), (.70, 1.75, .05), 'dplate', 0, 0, .155, bev=.012)
    m.rbox((2.4, 2.9, .45), (1.2, .5, .9), 'dplate', bev=.04); g.box((2.4, 2.63, .98), (.95, .05, .30), 'glow', 0, .5); g.box((2.35, 1.80, 2.03), (1.9, .03, .04), 'glow', 0, 0, .155)
    m = P('s3_main'); g = P('s3_glow'); ps += [m, g]               # beacons
    for (x, y) in ((-2.45, -2.55), (2.75, -2.45), (-2.8, 2.6)): m.rbox((x, y, .10), (.45, .45, .2), 'oldconc', .3, bev=.03); m.cyl((x, y, .2), (x, y, 1.15), .07, 'dmetal', .05, 8); g.cyl((x, y, 1.15), (x, y, 1.45), .085, 'glow', seg=8); m.cyl((x, y, 1.45), (x, y, 1.52), .11, 'dplate', seg=8)
    m = P('s4_main'); g = P('s4_glow'); ps += [m, g]               # aerial with a dish and a power cell
    m.rbox((3.0, .35, .25), (.7, .7, .5), 'dplate', bev=.05); m.cyl((3.0, .35, .5), (3.0, .35, 4.7), .07, 'dmetal', .035, 8)
    for z in (2.6, 3.4): m.rbox((3.0, .35, z), (.75, .05, .28), 'dplate', .6, bev=.015)
    m.cyl((3.0, .22, 1.9), (3.0, -.05, 2.05), .42, 'panel', .06, 14); g.box((3.0, .35, 4.75), (.10, .10, .16), 'glow'); case(m, g, (3.0, -.6, .35), (.6, .8, .65), 0)
    export('camp_cc_post', ps)

def ub_farm_camp():
    """round a farm (12 x 12 m, the pieces stand 6.4 to 7.4 m from its middle): 1 fences and an earth bank, 2 scarecrow with charms, stores, lamps"""
    R.seed(307); ps = []
    m = P('s1_main'); ps.append(m)
    def fence(x0, y0, x1, y1):
        a, b = Vector((x0, y0, 0)), Vector((x1, y1, 0)); n = max(1, round((b - a).length / 1.5))
        for i in range(n + 1): q = a + (b - a) * i / n; m.log((q.x, q.y, -.1), (q.x + R.uniform(-.05, .05), q.y, R.uniform(.85, 1.05)), .055, seg=5)
        for z in (.38, .74): m.log(tuple(a + Vector((0, 0, z))), tuple(b + Vector((0, 0, z + R.uniform(-.08, .08)))), .04, seg=5)
    fence(-6.7, -5.5, -6.7, -1.2); fence(-6.7, 1.4, -6.7, 6.6); fence(-6.7, 6.7, -1.5, 6.7); fence(1.6, 6.7, 6.4, 6.7); fence(1.8, -6.8, 5.8, -6.8)
    for i in range(5): m.blob((-5.4 + i * .95, -6.9 + R.uniform(-.1, .1), -.05), (.80, .62, .48), 'dirt', 430 + i, 2)
    for i in range(6): m.bag((-5.4 + i * .72, -6.9, .42), R.uniform(-.2, .2), 1.2, seg=(8, 5))
    m = P('s2_main'); g = P('s2_glow'); ps += [m, g]
    m.log((6.8, -2.2, 0), (6.8, -2.2, 2.1), .06, seg=6); m.log((6.8, -3.0, 1.55), (6.8, -1.4, 1.62), .045, seg=5); m.rbox((6.8, -2.2, 1.35), (.22, .62, .75), 'canvas', .1, bev=.05); m.bag((6.8, -2.2, 1.95), 0, .62, seg=(8, 6)); m.cyl((6.8, -2.2, 2.03), (6.8, -2.2, 2.10), .34, 'bark', seg=9); m.cyl((6.8, -2.2, 2.10), (6.8, -2.2, 2.32), .17, 'bark', .10, 8)
    for y in (-2.95, -1.45): g.prism((6.8, y, 1.18), (6.8, y, 1.45), .055, 'crystal', 5); m.cyl((6.8, y, 1.42), (6.8, y, 1.6), .012, 'bark', seg=4)
    charm(m, g, 6.7, 4.6, 0, 1.8, .11); charm(m, g, -6.75, .1, 0, 1.6, .09)
    W.crate(m, (6.75, .5, .28), .66, .15); W.crate(m, (6.8, 1.3, .28), .66, -.1); W.crate(m, (6.75, .9, .80), .55, .3); W.drum(m, (6.9, 2.1, 0))
    m.log((6.6, -6.5, 0), (6.6, -6.5, 1.95), .05, seg=6); g.cyl((6.45, -6.6, 1.55), (6.45, -6.6, 1.78), .10, 'lamp', seg=8); m.cyl((6.45, -6.6, 1.78), (6.45, -6.6, 1.88), .15, 'rust', .05, 8)
    merge(ps, planks='bark', planks_dark='bark'); export('camp_ub_farm', ps)

def cc_data_camp():
    """round a datacenter: 1 cable runs and cooling lines, 2 power cells, beacons, low barriers"""
    R.seed(308); ps = []
    m = P('s1_main'); g = P('s1_glow'); ps += [m, g]
    for k, z in enumerate((.32, .62)):                             # cooling line along the west side, round the corner
        m.cyl((-6.8, -5.6, z), (-6.8, 5.9 , z), .13, 'steel', seg=8); m.cyl((-6.8, 5.9, z), (-5.6, 6.8, z), .13, 'steel', seg=8); m.cyl((-5.6, 6.8, z), (4.8, 6.8, z), .13, 'steel', seg=8)
    for i in range(6): m.rbox((-6.8, -5.4 + i * 2.2, .40), (.42, .14, .82), 'dmetal', bev=.02)
    for i in range(5): m.rbox((-5.0 + i * 2.35, 6.8, .40), (.14, .42, .82), 'dmetal', bev=.02)
    for i in range(4): y = -4.8 + i * 3.0; m.rbox((6.75, y, .10), (.60, 2.8, .18), 'dplate', bev=.03); g.box((6.75, y, .198), (.06, 2.3, .015), 'glow')          # covered cable run
    m = P('s2_main'); g = P('s2_glow'); ps += [m, g]
    for y in (-3.0, -1.7): m.rbox((7.0, y + 3.8, .72), (.75, .95, 1.10), 'dplate', bev=.06); m.rbox((7.0, y + 3.8, 1.32), (.5, .6, .10), 'dmetal', bev=.02); g.box((7.0, y + 3.31, .85), (.45, .02, .07), 'glow'); g.box((7.385, y + 3.8, .85), (.02, .5, .07), 'glow')
    for (x, y) in ((6.8, -6.8), (-6.8, -6.8), (6.8, 6.7)): m.rbox((x, y, .10), (.45, .45, .2), 'dmetal', .3, bev=.03); m.cyl((x, y, .2), (x, y, 1.25), .07, 'dmetal', .05, 8); g.cyl((x, y, 1.25), (x, y, 1.55), .085, 'glow', seg=8); m.cyl((x, y, 1.55), (x, y, 1.62), .11, 'dplate', seg=8)
    for x in (-4.4, -2.2, 2.6): m.profile([(-.32, 0), (.32, 0), (.16, .30), (.12, .80), (-.12, .80), (-.16, .30)], x - .95, x + .95, 'steel', Matrix.Translation((0, -6.9, 0)), bev=.03); g.box((x, -7.055, .66), (1.4, .02, .04), 'glow')
    export('camp_cc_data', ps)

def plate():
    """ground plate of the Concord, 1.3 m: laid out by scripts/world/growth.gd"""
    R.seed(309); m = P('main', ao=False); g = P('glow'); m.grime = False
    m.rbox((0, 0, 0), (1.30, 1.30, .10), 'dplate', bev=.03); m.rbox((-.3, .3, .052), (.35, .35, .012), 'dplate', bev=.004)
    export('ground_plate', [m])

if __name__ == '__main__':
    which = sys.argv[sys.argv.index('--') + 1] if '--' in sys.argv else 'all'
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if which in ('all', 'turret'): ub_turret(); cc_turret()
    if which in ('all', 'wall'): ub_walls(); cc_walls()
    if which in ('all', 'gun'): ub_manned(); cc_manned()
    if which in ('all', 'camp'): ub_camp(); cc_camp(); ub_farm_camp(); cc_data_camp(); plate()
