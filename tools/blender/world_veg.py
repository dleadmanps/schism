"""Generates trees, bushes, rocks, stumps and logs as .glb into assets/env/veg/.
Run: tools/blender/world_blender.sh tools/blender/world_veg.py
Geometry only (UVs, authored normals, material slots "bark"/"leaf"/"rock"); Godot assigns the PBR shaders."""
import bpy, bmesh, math, random, os
from mathutils import Vector, Matrix, noise

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'assets', 'env', 'veg')
os.makedirs(OUT, exist_ok=True)

def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)

def mat(name):
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    return m

class Builder:
    def __init__(self, seed):
        self.rng = random.Random(seed)
        self.bm = bmesh.new()
        self.uv = self.bm.loops.layers.uv.new('UVMap')
        self.leaf_faces = []      # (face, centre)
        self.tips = []            # (pos, dir, level)

    def tube(self, pts, radii, sides, v0=0.0):
        """pts: list of Vector, radii per point. Returns v coordinate at the end."""
        rings = []
        prev_n = None
        vcoord = [v0]
        for i, p in enumerate(pts):
            if i == 0: d = pts[1] - pts[0]
            elif i == len(pts) - 1: d = pts[i] - pts[i - 1]
            else: d = pts[i + 1] - pts[i - 1]
            d.normalize()
            ref = Vector((0, 0, 1)) if abs(d.z) < 0.9 else Vector((1, 0, 0))
            n = d.cross(ref).normalized() if prev_n is None else (prev_n - d * prev_n.dot(d)).normalized()
            prev_n = n
            b = d.cross(n)
            ring = [self.bm.verts.new(p + (n * math.cos(a) + b * math.sin(a)) * radii[i])
                    for a in [2 * math.pi * k / sides for k in range(sides)]]
            rings.append(ring)
            if i > 0:
                vcoord.append(vcoord[-1] + (pts[i] - pts[i - 1]).length / 1.6)
        for i in range(len(rings) - 1):
            for k in range(sides):
                a, b2 = rings[i][k], rings[i][(k + 1) % sides]
                c, d2 = rings[i + 1][(k + 1) % sides], rings[i + 1][k]
                f = self.bm.faces.new((a, b2, c, d2))
                f.material_index = 0
                f.smooth = True
                us = [k / sides, (k + 1) / sides, (k + 1) / sides, k / sides]
                vs_ = [vcoord[i], vcoord[i], vcoord[i + 1], vcoord[i + 1]]
                for l, u, v in zip(f.loops, us, vs_):
                    l[self.uv].uv = (u * 2.0, v)
        # cap the tip
        tip = self.bm.verts.new(pts[-1] + (pts[-1] - pts[-2]).normalized() * radii[-1])
        for k in range(sides):
            f = self.bm.faces.new((rings[-1][k], rings[-1][(k + 1) % sides], tip))
            f.smooth = True
            for l in f.loops: l[self.uv].uv = (0.5, vcoord[-1])
        return vcoord[-1]

    def branch(self, start, direction, length, radius, level, max_level, p):
        rng = self.rng
        n = max(3, int(length / p['seg']))
        pts = [start.copy()]
        d = direction.normalized()
        radii = [radius]
        for i in range(n):
            t = (i + 1) / n
            wob = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1))) * p['wobble']
            lift = Vector((0, 0, 1)) * (p['lift'] if level > 0 else 0.0)
            droop = Vector((0, 0, -1)) * p.get('droop', 0.0) * t * (1 if level >= 2 else 0)
            d = (d + wob + lift * 0.12 + droop * 0.2).normalized()
            pts.append(pts[-1] + d * (length / n))
            radii.append(max(0.012, radius * (1.0 - t * (0.72 if level > 0 else p['taper']))))
        sides = [8, 6, 4, 3, 3][min(level, 4)]
        if level == 0:
            # root flare
            radii[0] *= 1.55; radii[1] = radii[1] * 1.12
            pts[0].z -= 0.35
        self.tube(pts, radii, sides)
        if level >= max_level - 1:
            for i in range(max(1, n // 2), n + 1):
                self.tips.append((pts[i].copy(), (pts[i] - pts[i - 1]).normalized(), level))
        if level >= max_level:
            return
        kids = rng.randint(*p['kids'][min(level, len(p['kids']) - 1)])
        t0 = p['first'][min(level, len(p['first']) - 1)]
        for k in range(kids):
            t = t0 + (1.0 - t0) * ((k + rng.uniform(0.1, 0.9)) / kids)
            idx = min(n - 1, int(t * n))
            pos = pts[idx].lerp(pts[idx + 1], t * n - idx) if idx + 1 <= n else pts[idx]
            pd = (pts[idx + 1] - pts[idx]).normalized()
            ang = rng.uniform(*p['angle'])
            az = (k * 2.399963 + rng.uniform(-0.5, 0.5)) if level == 0 else rng.uniform(0, math.tau)
            ref = Vector((0, 0, 1)) if abs(pd.z) < 0.9 else Vector((1, 0, 0))
            s1 = pd.cross(ref).normalized(); s2 = pd.cross(s1)
            side = s1 * math.cos(az) + s2 * math.sin(az)
            cd = (pd * math.cos(ang) + side * math.sin(ang)).normalized()
            cl = length * rng.uniform(*p['len']) * (1.0 - 0.35 * t if level == 0 else 1.0)
            cr = radii[idx] * rng.uniform(0.45, 0.62)
            self.branch(pos, cd, cl, cr, level + 1, max_level, p)
        if level == 0 and p.get('leader', True):
            # continue the leader as a top branch
            self.branch(pts[-1], d, length * 0.35, radii[-1], level + 1, max_level, p)

    def leaves(self, per_tip, size, centre, up_bias=0.35):
        rng = self.rng
        for (pos, d, lvl) in self.tips:
            for _ in range(per_tip):
                s = rng.uniform(*size)
                # card frame: 'up' of the spray follows the twig, normal random but biased up/out
                out = (pos - centre)
                out = out.normalized() if out.length > 0.01 else Vector((0, 0, 1))
                nrm = (Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.3, 1))) + out * 0.8 + Vector((0, 0, up_bias))).normalized()
                u = (d + Vector((rng.uniform(-.6, .6), rng.uniform(-.6, .6), rng.uniform(-.5, .5)))).normalized()
                u = (u - nrm * u.dot(nrm)).normalized()
                r = u.cross(nrm)
                base = pos + Vector((rng.uniform(-.25, .25), rng.uniform(-.25, .25), rng.uniform(-.25, .25))) * s
                vs_ = [self.bm.verts.new(base - r * s * 0.5), self.bm.verts.new(base + r * s * 0.5),
                       self.bm.verts.new(base + r * s * 0.5 + u * s), self.bm.verts.new(base - r * s * 0.5 + u * s)]
                # slight bend so cards never vanish edge-on
                mid = (rng.uniform(-0.12, 0.12)) * s
                vs_[2].co += nrm * mid; vs_[3].co -= nrm * mid
                f = self.bm.faces.new(vs_)
                f.material_index = 1
                f.smooth = True
                cell = rng.randrange(4)
                ox, oy = (cell % 2) * 0.5, (cell // 2) * 0.5
                for l, (uu, vv) in zip(f.loops, [(0, 0), (1, 0), (1, 1), (0, 1)]):
                    l[self.uv].uv = (ox + uu * 0.5, oy + vv * 0.5)
                self.leaf_faces.append((f, base + u * s * 0.5))

    def finish(self, name, centre=None, mats=('bark', 'leaf')):
        me = bpy.data.meshes.new(name)
        self.bm.normal_update()
        # authored normals for leaves: puffy canopy shading
        self.bm.to_mesh(me)
        ob = bpy.data.objects.new(name, me)
        bpy.context.scene.collection.objects.link(ob)
        for m in mats: me.materials.append(mat(m))
        if centre is not None and self.leaf_faces:
            normals = [None] * len(me.loops)
            me.calc_loop_triangles() if hasattr(me, 'calc_loop_triangles') else None
            cn = me.corner_normals
            for poly in me.polygons:
                if poly.material_index == 1:
                    c = Vector(poly.center)
                    o = (c - centre); o.z *= 0.8
                    nn = (o.normalized() * 0.75 + Vector((0, 0, 0.55))).normalized()
                    for li in poly.loop_indices: normals[li] = nn
                else:
                    for li in poly.loop_indices: normals[li] = Vector(cn[li].vector)
            me.normals_split_custom_set(normals)
            # canopy depth as vertex colour (dark inside, bright at the surface) for baked-in occlusion
            rad = max(0.5, max((Vector(pl.center) - centre).length for pl in me.polygons if pl.material_index == 1))
            ca = me.color_attributes.new('Col', 'BYTE_COLOR', 'CORNER')
            for poly in me.polygons:
                v = 1.0
                if poly.material_index == 1:
                    o = Vector(poly.center) - centre
                    v = min(1.0, max(0.0, (o.length / rad) * 0.8 + max(0.0, o.z / rad) * 0.5))
                for li in poly.loop_indices: ca.data[li].color = (v, v, v, 1.0)
            me.color_attributes.render_color_index = 0; me.color_attributes.active_color_index = 0
        self.bm.free()
        return ob

TREE = dict(seg=0.9, wobble=0.10, lift=0.6, taper=0.6, kids=[(6, 8), (3, 5), (2, 4)], first=[0.38, 0.25, 0.2],
            angle=(0.7, 1.15), len=(0.42, 0.6))

def tree(name, seed, height, spread=1.0, leafy=True, p=None, per_tip=2, size=(0.9, 1.5), levels=3):
    pr = dict(TREE); pr.update(p or {})
    b = Builder(seed)
    b.branch(Vector((0, 0, 0)), Vector((b.rng.uniform(-.05, .05), b.rng.uniform(-.05, .05), 1)), height * 0.62,
             height * 0.034 * spread, 0, levels, pr)
    centre = Vector((0, 0, height * 0.62))
    if leafy:
        b.leaves(per_tip, size, centre)
    return b.finish(name, centre if leafy else None)

def bush(name, seed, height, per_tip=2):
    b = Builder(seed)
    pr = dict(TREE); pr.update(seg=0.3, wobble=0.18, lift=0.5, kids=[(3, 5), (2, 3)], first=[0.3, 0.3], angle=(0.5, 1.0), len=(0.5, 0.7), leader=False)
    for i in range(b.rng.randint(5, 7)):
        az = i * 2.4 + b.rng.uniform(-.4, .4); tilt = b.rng.uniform(0.25, 0.8)
        d = Vector((math.cos(az) * math.sin(tilt), math.sin(az) * math.sin(tilt), math.cos(tilt)))
        b.branch(Vector((math.cos(az) * 0.12, math.sin(az) * 0.12, 0)), d, height * b.rng.uniform(0.7, 1.0), 0.035, 1, 2, pr)
    centre = Vector((0, 0, height * 0.45))
    b.leaves(per_tip, (0.5, 0.85), centre, up_bias=0.6)
    return b.finish(name, centre)

def rock(name, seed, size, flat=0.6):
    rng = random.Random(seed)
    bm = bmesh.new()
    bmesh.ops.create_icosphere(bm, subdivisions=3, radius=1.0)
    off = Vector((rng.uniform(0, 50), rng.uniform(0, 50), rng.uniform(0, 50)))
    for v in bm.verts:
        n = v.co.normalized()
        d = 1.0 + 0.38 * noise.noise(n * 1.3 + off) + 0.14 * noise.noise(n * 3.7 + off)
        # facet: clamp against a few random planes
        v.co = n * d
    for _ in range(6):
        pn = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.2, 1))).normalized()
        dd = rng.uniform(0.62, 0.9)
        for v in bm.verts:
            k = v.co.dot(pn)
            if k > dd: v.co -= pn * (k - dd) * 0.9
    for v in bm.verts:
        v.co = Vector((v.co.x * size[0], v.co.y * size[1], max(-0.25, v.co.z) * size[2] * flat))
    uv = bm.loops.layers.uv.new('UVMap')
    for f in bm.faces:
        f.smooth = True
        n = f.normal
        for l in f.loops:
            c = l.vert.co
            if abs(n.z) > 0.6: l[uv].uv = (c.x * 0.5, c.y * 0.5)
            elif abs(n.x) > abs(n.y): l[uv].uv = (c.y * 0.5, c.z * 0.5)
            else: l[uv].uv = (c.x * 0.5, c.z * 0.5)
    me = bpy.data.meshes.new(name); bm.to_mesh(me); bm.free()
    ob = bpy.data.objects.new(name, me); bpy.context.scene.collection.objects.link(ob)
    me.materials.append(mat('rock'))
    return ob

def log_(name, seed, length, radius, stump=False):
    b = Builder(seed)
    if stump:
        pts = [Vector((0, 0, -0.3)), Vector((0, 0, 0.1)), Vector((0.02, 0, length * 0.6)), Vector((0.03, 0.02, length))]
        b.tube(pts, [radius * 1.6, radius * 1.15, radius, radius * 0.95], 10)
    else:
        pts = [Vector((-length / 2 + length * i / 5, b.rng.uniform(-.05, .05), radius * 0.85)) for i in range(6)]
        b.tube(pts, [radius * (1.0 - 0.05 * i) for i in range(6)], 10)
        # two broken branch stubs
        for t in (1, 3):
            b.tube([pts[t], pts[t] + Vector((0.1, 0.35, 0.3)), pts[t] + Vector((0.15, 0.6, 0.6))], [radius * 0.35, radius * 0.25, radius * 0.15], 5)
    return b.finish(name)

def export(ob, name):
    bpy.ops.object.select_all(action='DESELECT')
    ob.select_set(True); bpy.context.view_layer.objects.active = ob
    path = os.path.join(OUT, name + '.glb')
    kw = dict(filepath=path, use_selection=True, export_format='GLB', export_yup=True,
              export_apply=True, export_normals=True, export_tangents=True, export_materials='EXPORT')
    try:
        bpy.ops.export_scene.gltf(export_vertex_color='ACTIVE', export_all_vertex_colors=False, **kw)
    except TypeError:
        bpy.ops.export_scene.gltf(**kw)
    print('exported', name, len(ob.data.polygons), 'faces')
    bpy.data.objects.remove(ob)

reset()
export(tree('oak_a', 1, 11.0, per_tip=3), 'oak_a')
export(tree('oak_b', 2, 9.0, 1.1, per_tip=3), 'oak_b')
export(tree('oak_c', 3, 13.5, 1.0, per_tip=3, p=dict(first=[0.45, 0.25, 0.2])), 'oak_c')
export(tree('birch_a', 4, 11.0, 0.62, p=dict(angle=(0.45, 0.8), len=(0.3, 0.42), droop=0.8, first=[0.42, 0.2, 0.2], taper=0.75), size=(0.7, 1.1), per_tip=3), 'birch_a')
export(tree('birch_b', 5, 8.5, 0.6, p=dict(angle=(0.45, 0.8), len=(0.3, 0.42), droop=0.8, first=[0.4, 0.2, 0.2], taper=0.75), size=(0.7, 1.1), per_tip=3), 'birch_b')
export(tree('sapling_a', 6, 4.5, 0.7, p=dict(kids=[(4, 6), (2, 3), (2, 2)]), size=(0.6, 0.9), levels=2, per_tip=3), 'sapling_a')
export(tree('dead_a', 7, 9.0, 1.0, leafy=False, p=dict(wobble=0.16)), 'dead_a')
export(tree('dead_b', 8, 6.5, 1.1, leafy=False, p=dict(wobble=0.2, kids=[(3, 5), (2, 3), (1, 2)])), 'dead_b')
export(bush('bush_a', 11, 1.5), 'bush_a')
export(bush('bush_b', 12, 2.2), 'bush_b')
export(bush('bush_c', 13, 1.0, per_tip=3), 'bush_c')
export(rock('rock_a', 21, (0.9, 0.7, 0.8)), 'rock_a')
export(rock('rock_b', 22, (0.5, 0.6, 0.5)), 'rock_b')
export(rock('rock_c', 23, (1.6, 1.2, 1.3), flat=0.7), 'rock_c')
export(rock('rock_d', 24, (0.28, 0.22, 0.25)), 'rock_d')
export(log_('log_a', 31, 4.2, 0.22), 'log_a')
export(log_('stump_a', 32, 0.7, 0.3, stump=True), 'stump_a')
