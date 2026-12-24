"""Economy buildings, 12 x 12 m (3 x 3 cells): ub_farm and cc_datacenter -> assets/env/struct/.
Run: tools/blender/world_blender.sh tools/blender/unit_econ_buildings.py [-- farm | dc]
Uses the part builder, material slots and helpers of world_structures.py (same axes and state parts: main, extra, wreck, glow).
Extra parts, driven by scripts/art/building_motion.gd: spin_z_* / spin_y_* turn about their own origin, blink_* flicker, crops sways."""
import os, sys, math, random
HERE = os.path.dirname(os.path.abspath(__file__))
_src = open(os.path.join(HERE, 'world_structures.py')).read().split('\nimport sys\nWHICH')[0]
exec(compile(_src, os.path.join(HERE, 'world_structures.py'), 'exec'), globals())
R.seed(77)

def named(name, loc=(0, 0, 0)):
    p = Part(name); p.loc = loc; p.grime = False
    return p

def export_all(name, parts_):
    root = bpy.data.objects.new(name, None)
    bpy.context.scene.collection.objects.link(root)
    obs = []
    for p in parts_:
        if len(p.bm.faces) == 0: continue
        o = p.finish(root); o.location = getattr(p, 'loc', (0, 0, 0)); obs.append(o)
    bpy.context.view_layer.update()
    bpy.ops.object.select_all(action='DESELECT')
    for o in obs + [root]: o.select_set(True)
    bpy.context.view_layer.objects.active = root
    bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, name + '.glb'), use_selection=True, export_format='GLB',
                              export_yup=True, export_apply=True, export_tangents=True, export_vertex_color='ACTIVE')
    print('exported', name, sum(len(o.data.polygons) for o in obs), 'faces')
    for o in obs + [root]: bpy.data.objects.remove(o)

def leaf(p, pts, mat, shade):
    f = p.bm.faces.new([p.bm.verts.new(q) for q in pts]); f.material_index = p.mi(mat); f[p.pv] = shade

def leafy(p, x, y, z, s):
    """broad-leaved crop: a rosette of arching leaves"""
    sh = R.uniform(0.6, 1.05); n = 7; a0 = R.uniform(0, 6.28)
    for i in range(n):
        a = a0 + i * math.tau / n + R.uniform(-.2, .2); L = s * R.uniform(0.75, 1.1); h = s * R.uniform(0.7, 1.25)
        d = Vector((math.cos(a), math.sin(a), 0)); q = Vector((-d.y, d.x, 0)) * s * 0.2; o = Vector((x, y, z))
        m_ = o + d * L * 0.5 + Vector((0, 0, h)); t = o + d * L + Vector((0, 0, h * 0.72))
        leaf(p, [o, m_ - q, m_ + q], 'crop', sh * 0.8); leaf(p, [m_ - q, t, m_ + q], 'crop', sh)

def stalk(p, x, y, z, s):
    """ripe grain: a sheaf of thin stalks with heavy heads"""
    sh = R.uniform(0.7, 1.1)
    for i in range(6):
        a = R.uniform(0, 6.28); d = Vector((math.cos(a), math.sin(a), 0)); q = Vector((-d.y, d.x, 0))
        o = Vector((x, y, z)) + d * 0.05; t = o + d * R.uniform(0.08, 0.26) * s + Vector((0, 0, s * R.uniform(0.85, 1.15)))
        leaf(p, [o - q * .022, o + q * .022, t + q * .018, t - q * .018], 'grain', sh * 0.7)
        e_ = t + d * 0.12 * s + Vector((0, 0, 0.16 * s))
        leaf(p, [t, t.lerp(e_, .5) + q * .06 * s, e_, t.lerp(e_, .5) - q * .06 * s], 'grain', sh * 1.15)

def basket(p, c, r=0.3, h=0.4, fill='grain'):
    p.cyl(c, (c[0], c[1], c[2] + h), r * 0.78, 'straw', r, 12); p.cyl((c[0], c[1], c[2] + h - 0.02), (c[0], c[1], c[2] + h + 0.05), r * 1.05, 'planks_dark', r * 1.05, 12)
    p.blob((c[0], c[1], c[2] + h), (r * 0.85, r * 0.85, 0.16), fill, int(c[0] * 97 + c[1] * 31) & 255, 1)

def sack(p, c, rz=0.0, s=1.0):
    p.blob((c[0], c[1], c[2] + 0.3 * s), (0.27 * s, 0.24 * s, 0.4 * s), 'sandbag', int(c[0] * 53 + c[1] * 17) & 255, 2)
    p.cyl((c[0], c[1], c[2] + 0.62 * s), (c[0], c[1], c[2] + 0.8 * s), 0.07 * s, 'sandbag', 0.13 * s, 7)

def ub_farm():
    m, e, w, g = parts(); crops = named('crops')
    # beaten yard round the shed; tilled field on the south side, seen by the camera
    m.box((-0.2, 3.4, 0.03), (11.0, 4.2, 0.1), 'dirt')
    # shed: planks, patched sheet roof, thatched lean-to
    W, D, H = 4.2, 2.8, 2.1; cx, cy = -3.1, 3.7
    m.box((cx, cy, 0.12), (W + 0.2, D + 0.2, 0.2), 'planks_dark')
    n = 13
    for i in range(n):
        x = cx - W / 2 + W * (i + 0.5) / n
        if not 5 <= i <= 7: m.box((x, cy - D / 2, 0.2 + H / 2), (W / n - 0.02, 0.07, H * R.uniform(0.95, 1.0)), 'planks' if i % 3 else 'planks_dark', 0, R.uniform(-.02, .02))
        m.box((x, cy + D / 2, 0.2 + H / 2), (W / n - 0.02, 0.07, H), 'planks')
    for i in range(9):
        y = cy - D / 2 + D * (i + 0.5) / 9
        for sx in (-1, 1): m.box((cx + sx * W / 2, y, 0.2 + H / 2), (0.07, D / 9 - 0.02, H * R.uniform(0.95, 1.0)), 'planks' if i % 4 else 'planks_dark')
    m.box((cx, cy, 0.24), (W - 0.1, D - 0.1, 0.04), 'dark'); m.box((cx, cy + 0.2, 0.2 + H / 2), (W - 0.2, D - 0.8, H - 0.1), 'dark')
    for x in (cx - 0.55, cx + 0.52): m.box((x, cy - D / 2 - 0.05, 0.2 + H / 2), (0.12, 0.12, H), 'bark')
    m.box((cx + W / 2 + 0.05, cy, 1.55), (0.04, 0.8, 0.55), 'dark'); m.box((cx + W / 2 + 0.07, cy, 1.86), (0.08, 1.0, 0.08), 'planks_dark')
    gable_roof(e, (cx, cy, 0.2 + H), W, D, 1.05)
    for sx in (-1, 1):
        for i in range(4): e.box((cx + sx * W / 2, cy, 0.2 + H + 1.05 * i / 4 + 0.13), (0.07, D * (1 - i / 4.0), 0.27), 'planks')
    for i in range(16):       # thatch on the east lean-to
        e.box((cx + W / 2 + 0.78, cy - 1.25 + i * 0.165, 1.95 + R.uniform(-.02, .02)), (1.7, 0.17, 0.12), 'straw', R.uniform(-.04, .04), 0, 0.36)
    for y in (cy - 1.15, cy + 1.15): e.cyl((cx + W / 2 + 1.45, y, 0), (cx + W / 2 + 1.45, y, 1.75), 0.06, 'bark', seg=6)
    e.cyl((cx - 1.2, cy + 0.5, 2.3), (cx - 1.2, cy + 0.5, 3.95), 0.11, 'rust', seg=9); e.cyl((cx - 1.2, cy + 0.5, 4.0), (cx - 1.2, cy + 0.5, 4.12), 0.22, 'rust', 0.03, 9)
    # painted cloth: door curtain, a line of washing-like prayer cloths from the roof to the wind pump
    e.quad([(cx - 0.5, cy - D / 2 - 0.12, 2.25), (cx + 0.1, cy - D / 2 - 0.12, 2.25), (cx + 0.02, cy - D / 2 - 0.2, 0.75), (cx - 0.52, cy - D / 2 - 0.16, 0.8)], 'banner')
    a, b = Vector((cx + 1.4, cy, 3.25)), Vector((1.5, 4.3, 4.6))
    prev = a
    for i in range(1, 12):
        t = i / 11.0; q = a.lerp(b, t) - Vector((0, 0, 0.55 * math.sin(math.pi * t)))
        e.cyl(prev, q, 0.012, 'bark', seg=4)
        if i < 11: e.quad([q - Vector((.14, 0, 0)), q + Vector((.14, 0, 0)), q + Vector((.12, -.05, -.42)), q + Vector((-.12, -.05, -.38))], ('banner', 'canvas', 'teal', 'ochre')[i % 4])
        prev = q
    # wind pump: timber tower, cloth sails (spin_z_0), pump head and trough
    px, py, ph = 1.5, 4.3, 5.4
    for (dx, dy) in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
        m.cyl((px + dx * .75, py + dy * .75, 0), (px + dx * .14, py + dy * .14, ph), 0.07, 'bark', 0.05, 6)
    for z in (1.1, 2.3, 3.5):
        k = 0.75 - 0.61 * z / ph; k2 = 0.75 - 0.61 * (z + 1.1) / ph
        for (x0, y0, x1, y1) in ((-1, -1, 1, -1), (1, -1, 1, 1), (1, 1, -1, 1), (-1, 1, -1, -1)):
            e.cyl((px + x0 * k, py + y0 * k, z), (px + x1 * k, py + y1 * k, z), 0.04, 'bark', seg=5); e.cyl((px + x0 * k, py + y0 * k, z), (px + x1 * k2, py + y1 * k2, z + 1.1), 0.025, 'bark', seg=4)
    e.cyl((px, py + 0.35, ph), (px, py - 0.5, ph), 0.09, 'rust', seg=8); e.box((px, py + 1.0, ph + 0.05), (0.04, 1.2, 0.6), 'canvas'); e.cyl((px, py, 0.3), (px, py, ph), 0.025, 'steel', seg=5)
    sp = named('spin_z_0', (px, py - 0.55, ph))
    sp.cyl((0, 0.08, 0), (0, -0.1, 0), 0.14, 'rust', seg=9)
    for i in range(6):
        a = i * math.tau / 6; d = Vector((math.cos(a), 0, math.sin(a))); t = Vector((-d.z, 0, d.x))
        sp.cyl(d * 0.1, d * 1.65, 0.028, 'bark', seg=5)
        sp.quad([d * 0.45, d * 1.6, d * 1.5 + t * 0.52 + Vector((0, .14, 0)), d * 0.55 + t * 0.24 + Vector((0, .08, 0))], ('canvas', 'ochre', 'canvas', 'banner', 'canvas', 'teal')[i])
    m.box((px, py, 0.3), (0.5, 0.5, 0.6), 'rust'); m.cyl((px + .2, py - .1, 0.5), (px + 0.2, py - 1.1, 0.42), 0.05, 'rust', seg=6)
    # water tank on a stand, north-east
    tx, ty = 4.3, 3.9
    for (dx, dy) in ((-1, -1), (1, -1), (1, 1), (-1, 1)): m.cyl((tx + dx * .8, ty + dy * .8, 0), (tx + dx * .7, ty + dy * .7, 1.75), 0.1, 'bark', seg=7)
    for i in range(7): m.box((tx - 0.84 + i * 0.28, ty, 1.8), (0.25, 2.0, 0.08), 'planks_dark', R.uniform(-.03, .03))
    m.cyl((tx - 0.75, ty - 0.8, 0.2), (tx + 0.75, ty - 0.72, 1.6), 0.04, 'bark', seg=5); m.cyl((tx + 0.8, ty - 0.75, 0.2), (tx + 0.72, ty + 0.75, 1.6), 0.04, 'bark', seg=5)
    e.cyl((tx, ty, 1.85), (tx, ty, 3.35), 0.9, 'rust', seg=18)
    for z in (2.0, 2.6, 3.2): e.cyl((tx, ty, z), (tx, ty, z + 0.07), 0.935, 'steel', seg=18, smooth=False)
    e.cyl((tx, ty, 3.35), (tx, ty, 3.75), 0.98, 'roof', 0.1, 14, False)
    e.quad([(tx - .5, ty - .93, 3.1), (tx + .45, ty - .95, 3.1), (tx + .4, ty - .98, 2.1), (tx - .42, ty - .97, 2.2)], 'teal')      # painted sign cloth
    e.quad([(tx - .15, ty - .99, 2.9), (tx + .15, ty - .99, 2.9), (tx + .06, ty - 1.0, 2.35), (tx - .06, ty - 1.0, 2.35)], 'ochre')
    m.cyl((tx - 0.6, ty - 0.6, 1.8), (tx - 0.6, ty - 1.4, 0.3), 0.05, 'steel', seg=6)
    # field: ridges of soil, green rows west, ripe grain in the middle, a flooded paddy east
    m.box((-0.1, -2.15, 0.0), (11.2, 6.7, 0.12), 'dirt')
    x0, x1 = -5.4, -0.2
    for r in range(6):
        y = -5.0 + r * 1.02
        m.cyl((x0, y, 0.0), (x1, y, 0.0), 0.3, 'dirt', seg=8)
        for i in range(9): leafy(crops, x0 + 0.3 + i * 0.58 + R.uniform(-.06, .06), y + R.uniform(-.05, .05), 0.26, R.uniform(0.42, 0.56))
    for r in range(11):
        y = -5.15 + r * 0.54
        for i in range(5): stalk(crops, 0.35 + i * 0.42 + R.uniform(-.08, .08), y + R.uniform(-.08, .08), 0.05, R.uniform(0.95, 1.2))
    m.box((4.05, -2.2, 0.09), (2.7, 6.1, 0.05), 'water')
    for (c, s_) in (((2.6, -2.2, 0.12), (0.34, 6.6, 0.26)), ((5.5, -2.2, 0.12), (0.34, 6.6, 0.26)), ((4.05, -5.35, 0.12), (3.2, 0.34, 0.26)), ((4.05, 0.95, 0.12), (3.2, 0.34, 0.26)), ((4.05, -2.3, 0.1), (2.7, 0.26, 0.2))): m.box(c, s_, 'dirt')
    for r in range(8):
        for i in range(4):
            y = -4.8 + r * 0.72
            if abs(y + 2.3) > 0.3: leafy(crops, 3.1 + i * 0.62 + R.uniform(-.05, .05), y, 0.08, R.uniform(0.26, 0.36))
    # stores by the shed
    for (x, y, r_) in ((-0.55, 2.2, .1), (-0.05, 2.35, .5), (-0.3, 2.75, .9), (0.15, 2.85, 0)): sack(e, (x, y, 0.08), r_, R.uniform(0.95, 1.15))
    basket(e, (-1.55, 1.85, 0.08), 0.34, 0.42, 'grain'); basket(e, (-1.0, 1.6, 0.08), 0.28, 0.34, 'crop'); basket(e, (-4.9, 1.75, 0.08), 0.34, 0.42, 'crop'); crate(e, (-4.2, 1.8, 0.38), 0.65, 0.2)
    drum(e, (2.75, 3.1, 0.05)); drum(e, (2.95, 3.75, 0.05), 'steel')
    # scarecrow with a captured helmet
    e.cyl((-2.8, -2.5, 0), (-2.78, -2.5, 2.1), 0.05, 'bark', seg=6); e.cyl((-3.55, -2.5, 1.55), (-2.05, -2.5, 1.62), 0.04, 'bark', seg=6)
    e.quad([(-3.4, -2.55, 1.62), (-2.15, -2.55, 1.66), (-2.4, -2.62, 0.75), (-3.2, -2.62, 0.7)], 'ochre'); e.quad([(-3.4, -2.45, 1.62), (-2.15, -2.45, 1.66), (-2.4, -2.4, 0.8), (-3.2, -2.4, 0.75)], 'canvas')
    e.blob((-2.78, -2.5, 1.95), (0.17, 0.17, 0.2), 'straw', 5, 2); e.cyl((-2.78, -2.5, 2.05), (-2.78, -2.5, 2.28), 0.25, 'panel', 0.1, 10)
    # crystals on stones at the field corners, charms on cords
    for (x, y, h) in ((-5.5, 0.95, 1.0), (2.35, 1.35, 1.25), (5.5, -5.45, 0.85)):
        for i in range(5): m.blob((x + math.cos(i * 1.26) * .28, y + math.sin(i * 1.26) * .28, 0.08), (0.2, 0.17, 0.16), 'rock', 20 + i + int(h * 10), 1)
        g.prism((x, y, 0.1), (x + .04, y, 0.1 + h), 0.13, 'crystal'); g.prism((x + .12, y - .08, 0.1), (x + .34, y - .2, 0.1 + h * .6), 0.08, 'crystal'); g.prism((x - .1, y - .05, 0.1), (x - .3, y - .16, 0.1 + h * .5), 0.07, 'crystal')
    # low crooked fence, west and south, open at the east
    for i in range(6):
        x = -5.75 + i * 1.5; m.cyl((x, -5.75, 0), (x + R.uniform(-.06, .06), -5.75, 0.85), 0.05, 'bark', seg=5)
        if i: e.cyl((x - 1.5, -5.75, 0.65 + R.uniform(-.06, .06)), (x, -5.75, 0.65 + R.uniform(-.06, .06)), 0.03, 'bark', seg=5)
    # wreck: burnt shed, stubble, fallen tower and tank
    w.box((-0.1, -2.15, 0.0), (11.2, 6.7, 0.12), 'dirt'); w.box((-0.2, 3.4, 0.03), (11.0, 4.2, 0.1), 'dirt')
    for r in range(6): w.cyl((x0, -5.0 + r * 1.02, -0.05), (x1, -5.0 + r * 1.02, -0.05), 0.28, 'char' if r % 2 else 'dirt', seg=7)
    for i in range(60): w.box((R.uniform(-5.3, 2.3), R.uniform(-5.2, 0.6), 0.25), (0.04, 0.04, R.uniform(0.2, 0.6)), 'char', 0, R.uniform(-.5, .5), R.uniform(-.5, .5))
    for i in range(12): w.box((cx - W / 2 + W * i / 11, cy + D / 2, 0.5), (0.3, 0.09, R.uniform(0.6, 2.0)), 'char', 0, R.uniform(-.12, .12)); w.box((cx - W / 2 + W * i / 11, cy - D / 2, 0.3), (0.3, 0.09, R.uniform(0.3, 1.1)), 'char', 0, R.uniform(-.2, .2))
    for i in range(5): w.box((cx + R.uniform(-1.6, 1.6), cy + R.uniform(-1, 1), 0.45 + i * .07), (R.uniform(1.2, 2.0), R.uniform(0.9, 1.4), 0.04), 'rust', R.uniform(0, 3), R.uniform(-.4, .4), R.uniform(-.3, .3))
    w.cyl((px, py, 0.2), (px + 1.8, py - 4.2, 0.35), 0.08, 'char', seg=6); w.cyl((px + .5, py, 0.2), (px + 2.1, py - 4.0, 0.3), 0.07, 'char', seg=6); w.cyl((tx - .9, ty - .5, 0.75), (tx + .6, ty - .2, 0.7), 0.85, 'rust', seg=16)
    w.box((4.05, -2.2, 0.04), (2.7, 6.1, 0.05), 'dark'); rubble(w, (cx, cy, 0.2), 2.0, 9, ('char', 'char', 'rust'), 21)
    export_all('ub_farm', [m, e, w, g, crops, sp])

def cc_datacenter():
    m, e, w, g = parts(); spins = []; blinks = [named('blink_%d' % i) for i in range(3)]
    m.box((0, 0, 0.12), (11.6, 11.2, 0.26), 'bconc')
    for x in (-5.6, 5.6): m.box((x, 0, 0.27), (0.12, 11.0, 0.06), 'dmetal')
    def hall(y, L, D, H, seed):
        """long dark shell: ribbed walls, rack windows with status lights south, louvres east, fans on the roof"""
        x = -0.35; z0 = 0.25; s = y - D / 2; ea = x + L / 2
        m.box((x, y, z0 + H / 2), (L, D, H), 'dmetal'); m.box((x, y, z0 + 0.12), (L + 0.24, D + 0.24, 0.24), 'dplate'); m.box((x, y, z0 + H + 0.03), (L + 0.2, D + 0.2, 0.14), 'dplate')
        n = 6; bay = L / n
        for i in range(n + 1):
            m.box((x - L / 2 + bay * i, s - 0.07, z0 + H / 2), (0.16, 0.2, H), 'dplate'); m.box((x - L / 2 + bay * i, y + D / 2 + 0.07, z0 + H / 2), (0.16, 0.2, H), 'dplate')
        rr = random.Random(seed)
        for i in range(n):
            c = x - L / 2 + bay * (i + 0.5)
            if (i + seed) % 3 == 2:          # louvred intake
                for k in range(9): m.box((c, s - 0.07, z0 + 0.55 + k * 0.2), (bay - 0.35, 0.1, 0.06), 'steel', 0, 0.5)
                m.box((c, s - 0.02, z0 + 1.35), (bay - 0.3, 0.05, 1.9), 'dark')
                continue
            m.box((c, s - 0.03, z0 + 1.35), (bay - 0.3, 0.06, 1.95), 'dark')            # glass in front of the racks
            for k in range(4): m.box((c - bay / 2 + 0.3 + k * (bay - 0.6) / 3, s - 0.07, z0 + 1.35), (0.05, 0.05, 1.95), 'steel')
            for row in range(8):
                for k in range(6):
                    if rr.random() < 0.62:
                        xx = c - bay / 2 + 0.33 + k * (bay - 0.66) / 5
                        blinks[rr.randrange(3)].box((xx, s - 0.075, z0 + 0.55 + row * 0.23), (rr.choice((0.07, 0.07, 0.16)), 0.03, 0.06), 'hot' if rr.random() < 0.08 else 'glow')
        g.box((x, s - 0.09, z0 + H - 0.22), (L - 0.4, 0.05, 0.07), 'glow'); g.box((ea + 0.05, y, z0 + H - 0.22), (0.05, D - 0.4, 0.07), 'glow')
        for k in range(8): m.box((ea + 0.06, y + 0.35, z0 + 0.5 + k * 0.2), (0.1, D - 1.3, 0.06), 'steel', 0, 0, -0.5)
        m.box((ea + 0.02, y + 0.35, z0 + 1.2), (0.05, D - 1.2, 1.75), 'dark')
        m.box((ea + 0.04, s + 0.42, z0 + 1.0), (0.08, 0.6, 1.9), 'dplate'); blinks[1].box((ea + 0.1, s + 0.42, z0 + 2.08), (0.04, 0.3, 0.06), 'glow')
        # roof: shrouded fans over a lit well
        for i in range(4):
            fx = x - L / 2 + L * (i + 0.5) / 4; zt = z0 + H + 0.1; r = 0.92
            e.box((fx, y, zt + 0.16), (2.15, 2.15, 0.34), 'dplate')
            for q in range(16):
                a = q * math.tau / 16; e.box((fx + math.cos(a) * r, y + math.sin(a) * r, zt + 0.42), (0.07, 0.38, 0.34), 'steel', a)
            e.cyl((fx, y, zt + 0.33), (fx, y, zt + 0.345), r - 0.02, 'dark', seg=20); g.cyl((fx, y, zt + 0.345), (fx, y, zt + 0.36), r - 0.1, 'glow', seg=20); e.cyl((fx, y, zt + 0.355), (fx, y, zt + 0.37), r - 0.17, 'dark', seg=20)
            f = named('spin_y_%d' % len(spins), (fx, y, zt + 0.48)); spins.append(f)
            f.cyl((0, 0, -0.08), (0, 0, 0.1), 0.17, 'dmetal', seg=10)
            for q in range(5):
                a = q * math.tau / 5; f.box((math.cos(a) * 0.5, math.sin(a) * 0.5, 0), (0.7, 0.32, 0.03), 'panel', a, 0.38)
            for q in range(2): e.box((fx, y, zt + 0.62), (1.85, 0.05, 0.04), 'steel', q * math.pi / 2 + 0.785)
    hall(3.1, 10.2, 3.6, 3.0, 1)
    hall(-2.3, 10.2, 3.6, 2.6, 3)
    # service alley between the halls: cable trays, coolant pipes crossing over, junction boxes
    for (dy, r, mt) in ((-0.3, 0.17, 'dplate'), (0.12, 0.13, 'dmetal'), (0.45, 0.09, 'cable'), (0.62, 0.09, 'cable')): e.cyl((-5.4, 0.4 + dy, 1.35), (5.5, 0.4 + dy, 1.35), r, mt, seg=9)
    for x in (-4.6, -1.6, 1.4, 4.5): m.box((x, 0.45, 0.75), (0.12, 1.5, 0.1), 'steel'); m.box((x, -0.25, 0.7), (0.1, 0.1, 1.2), 'steel'); m.box((x, 1.1, 0.7), (0.1, 0.1, 1.2), 'steel')
    for x in (-3.0, 2.2):
        for d in (0, 0.42):
            e.cyl((x + d, -0.6, 2.75), (x + d, -0.6, 3.75), 0.13, 'dplate', seg=9); e.cyl((x + d, -0.6, 3.7), (x + d, 1.5, 3.7), 0.13, 'dplate', seg=9); e.cyl((x + d, 1.45, 3.75), (x + d, 1.45, 3.2), 0.13, 'dplate', seg=9)
    # yard in front: transformers, coolant tank, thick cables running to the halls, bollards
    for i, x in enumerate((-4.4, -2.9)):
        m.box((x, -4.95, 0.75), (1.1, 0.85, 1.0), 'dplate')
        for k in range(6): m.box((x - 0.42 + k * 0.17, -5.42, 0.75), (0.05, 0.14, 0.8), 'steel')
        for k in range(3): m.cyl((x - 0.3 + k * 0.3, -4.9, 1.2), (x - 0.3 + k * 0.3, -4.9, 1.62), 0.07, 'concrete', 0.045, 8)
        blinks[i].box((x + 0.3, -5.39, 1.12), (0.16, 0.05, 0.07), 'hot')
        for k in range(3): e.cyl((x - 0.3 + k * 0.3, -4.9, 1.6), (x - 0.3 + k * 0.3, -4.15, 2.35), 0.03, 'cable', seg=5)
    m.cyl((3.0, -5.0, 0.8), (5.0, -5.0, 0.8), 0.52, 'panel', seg=16); m.cyl((3.35, -5.0, 0.8), (3.47, -5.0, 0.8), 0.56, 'steel', seg=16); m.cyl((4.55, -5.0, 0.8), (4.67, -5.0, 0.8), 0.56, 'steel', seg=16); m.box((4.0, -5.0, 0.35), (1.6, 0.6, 0.3), 'bconc')
    m.cyl((4.0, -5.0, 1.3), (4.0, -4.2, 1.6), 0.08, 'steel', seg=7)
    for i in range(4): e.cyl((-1.8 + i * 0.24, -4.2, 0.36), (-1.5 + i * 0.3, -5.6, 0.32), 0.08, 'cable', seg=6)
    m.box((0.9, -4.6, 0.95), (1.3, 0.6, 1.4), 'dplate'); m.box((0.9, -4.92, 1.1), (1.05, 0.05, 0.9), 'dark')
    for k in range(5): blinks[k % 3].box((0.55 + k * 0.17, -4.96, 1.3 - (k % 2) * 0.25), (0.1, 0.03, 0.06), 'glow')
    # steam stacks at the back, a slim mast with a red light
    for x in (-4.2, -3.3): e.cyl((x, 5.2, 0.2), (x, 5.2, 4.1), 0.3, 'dmetal', 0.26, 12); e.cyl((x, 5.2, 4.05), (x, 5.2, 4.2), 0.34, 'dplate', seg=12, smooth=False); e.cyl((x, 5.2, 4.19), (x, 5.2, 4.22), 0.22, 'dark', seg=12)
    e.cyl((5.2, 5.1, 0.2), (5.2, 5.1, 6.4), 0.06, 'dmetal', 0.03, 6); blinks[2].box((5.2, 5.1, 6.5), (0.15, 0.15, 0.18), 'hot')
    # wreck: gutted shells, racks fallen out, twisted fans
    w.box((0, 0, 0.12), (11.6, 11.2, 0.26), 'bconc')
    for y in (3.1, -2.3):
        for i in range(8):
            x = -5.2 + i * 1.35; h = R.uniform(0.5, 2.6)
            w.box((x, y + 1.75, 0.25 + h / 2), (1.3, 0.14, h), 'char' if i % 3 else 'dmetal', R.uniform(-.06, .06), R.uniform(-.14, .14)); h = R.uniform(0.3, 1.5)
            w.box((x, y - 1.75, 0.25 + h / 2), (1.3, 0.14, h), 'char' if i % 2 else 'dplate', R.uniform(-.06, .06), R.uniform(-.2, .2))
        for i in range(7): w.box((R.uniform(-4.4, 4.4), y + R.uniform(-1, 1), 0.7), (0.6, 0.5, R.uniform(0.8, 1.7)), 'char' if i % 2 else 'steel', R.uniform(0, 3), R.uniform(-.8, .8), R.uniform(-.5, .5))
        for i in range(3): w.box((R.uniform(-4, 4), y + R.uniform(-.8, .8), R.uniform(0.8, 1.5)), (2.4, 2.2, 0.1), 'dplate', R.uniform(0, 3), R.uniform(-.5, .5), R.uniform(-.4, .4))
        rubble(w, (0, y, 0.25), 4.0, 16, ('char', 'dmetal', 'bconc'), int(y * 7) & 63)
    for i in range(6): w.cyl((R.uniform(-5, 5), R.uniform(-5, 5), 0.3), (R.uniform(-5, 5), R.uniform(-5, 5), R.uniform(0.3, 0.9)), 0.07, 'cable', seg=5)
    export_all('cc_datacenter', [m, e, w, g] + blinks + spins)

which = sys.argv[sys.argv.index('--') + 1] if '--' in sys.argv else 'all'
bpy.ops.wm.read_factory_settings(use_empty=True)
if which in ('all', 'farm'): ub_farm()
if which in ('all', 'dc'): cc_datacenter()
