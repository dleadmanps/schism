# Shared helpers for every Schism unit build script (tools/blender/unit_*.py).
# Blender 5.x, headless:  blender -b --python tools/blender/unit_<x>.py
#
# Conventions
#   - Blender space: +Z up, model FRONT = -Y, character's LEFT = +X. glTF export turns that into
#     Godot +Y up, front = +Z (what the game expects).
#   - Every unit is ONE armature. Meshes are skinned to it and split into objects named
#     core, head, arm_l, arm_r, leg_l, leg_r (limbs detach for gore) plus prop_<name>.
#   - Colour comes from the corner colour attribute "Col" (linear); materials are referenced by NAME
#     only. The glb carries no images: scripts/art/art.gd binds the shared materials by name.
import bpy, bmesh, math, os, random
from mathutils import Vector, Matrix, Quaternion, noise

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "assets", "units")
TEX = os.path.join(OUT, "tex")
PREVIEW = os.path.join(ROOT, "tools", "blender", "unit_preview")

_stage = {}
REGIONS = ["core", "head", "arm_l", "arm_r", "leg_l", "leg_r"]
REG = {n: i + 1 for i, n in enumerate(REGIONS)}  # face attribute "reg": 0 = decide by weights


def reg_code(name):
    """Region code for a named part (props and extra parts become their own objects)."""
    if name not in REG:
        REGIONS.append(name)
        REG[name] = len(REGIONS)
    return REG[name]


def lin(c):
    """sRGB hex string or 0..1 tuple -> linear RGBA tuple."""
    if isinstance(c, str):
        c = c.lstrip("#")
        c = tuple(int(c[i:i + 2], 16) / 255.0 for i in (0, 2, 4))
    f = lambda v: v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4
    return (f(c[0]), f(c[1]), f(c[2]), 1.0)


def mulc(c, k):
    return (c[0] * k, c[1] * k, c[2] * k, 1.0)


def mixc(a, b, t):
    return tuple(a[i] * (1 - t) + b[i] * t for i in range(3)) + (1.0,)


def jitter(c, rng, amt=0.08):
    k = 1.0 + rng.uniform(-amt, amt)
    return (min(1, c[0] * k * (1 + rng.uniform(-amt, amt) * .4)), min(1, c[1] * k), min(1, c[2] * k * (1 + rng.uniform(-amt, amt) * .4)), 1.0)


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.fps = 30
    sc.unit_settings.system = 'METRIC'
    _stage.clear()
    del REGIONS[6:]
    for k in [k for k in REG if k not in REGIONS]:
        del REG[k]
    return sc


def activate(obj):
    for o in bpy.context.scene.objects:
        if o is not None:
            o.select_set(False)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj


# ----------------------------------------------------------------------------------------------
# Source materials. These are the detail pass: procedural folds, weave, wear, grime and chips that
# bake_unit() bakes (with AO) into one albedo / normal / ORM set per unit. Emissive and see-through
# kinds (KEEP) are not baked; they stay as tiny constant-colour materials named <kind>_<hex>.
# ----------------------------------------------------------------------------------------------
OPTS = {"mud": 1.0}     # 0 for aircraft: no mud creeping up from z = 0
KEEP = ("crystal", "glow", "blur")
KEEP_SPEC = {"crystal": (0.12, 2.2, 1.0), "glow": (0.3, 6.0, 1.0), "blur": (0.5, 0.0, 0.2)}  # rough, emission, alpha
ROUGH = {"skin": 0.6, "cloth": 0.92, "straw": 0.86, "leather": 0.52, "metal": 0.42, "paint": 0.56, "panel": 0.33,
         "wood": 0.6, "hair": 0.68, "matte": 0.82, "rubber": 0.74, "lens": 0.1, "gore": 0.25, "plastic": 0.45}


def to_hex(c):
    f = lambda v: 12.92 * v if v <= 0.0031308 else 1.055 * (max(v, 0.0) ** (1 / 2.4)) - 0.055
    return "%02x%02x%02x" % tuple(int(max(0, min(255, round(f(c[i]) * 255)))) for i in range(3))


def is_keep(name):
    return name.split("_")[0] in KEEP


def get_mat(name):
    m = bpy.data.materials.get(name)
    if m:
        return m
    kind = name.split("_")[0]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    m.use_backface_culling = False
    nt = m.node_tree
    N, LK = nt.nodes, nt.links.new
    bsdf = next(n for n in N if n.type == 'BSDF_PRINCIPLED')
    out = next(n for n in N if n.type == 'OUTPUT_MATERIAL')
    if kind in KEEP:
        rough, emit, alpha = KEEP_SPEC[kind]
        col = lin(name.split("_")[1]) if "_" in name else (1, 1, 1, 1)
        bsdf.inputs["Base Color"].default_value = col
        bsdf.inputs["Roughness"].default_value = rough
        if emit > 0:
            bsdf.inputs["Emission Color"].default_value = col
            bsdf.inputs["Emission Strength"].default_value = emit
        if alpha < 1:
            bsdf.inputs["Alpha"].default_value = alpha
            try:
                m.surface_render_method = 'BLENDED'
            except Exception:
                pass
        b = N.new("ShaderNodeTexImage")
        b.name = "BAKE"
        return m
    tc = N.new("ShaderNodeTexCoord")
    attr = N.new("ShaderNodeVertexColor")
    attr.layer_name = "Col"
    col = attr.outputs["Color"]

    def S(node, i=0):
        return node.outputs[i]

    def put(sock, v):
        if hasattr(v, "is_linked") or hasattr(v, "links"):
            LK(v, sock)
        elif isinstance(v, (tuple, list)):
            sock.default_value = (v[0], v[1], v[2], 1.0)
        else:
            sock.default_value = v

    def img(fn, scale=None, noncolor=False):
        n = N.new("ShaderNodeTexImage")
        n.image = bpy.data.images.load(os.path.join(TEX, fn), check_existing=True)
        if noncolor:
            n.image.colorspace_settings.name = 'Non-Color'
        if scale:
            mp = N.new("ShaderNodeMapping")
            mp.inputs["Scale"].default_value = (scale, scale, scale)
            LK(tc.outputs["UV"], mp.inputs["Vector"])
            LK(mp.outputs["Vector"], n.inputs["Vector"])
        return n.outputs["Color"]

    def nz(scale, detail=2.0, stretch=None, rough=0.55):
        n = N.new("ShaderNodeTexNoise")
        n.inputs["Scale"].default_value = scale
        n.inputs["Detail"].default_value = detail
        n.inputs["Roughness"].default_value = rough
        if stretch:
            mp = N.new("ShaderNodeMapping")
            mp.inputs["Scale"].default_value = stretch
            LK(tc.outputs["Object"], mp.inputs["Vector"])
            LK(mp.outputs["Vector"], n.inputs["Vector"])
        else:
            LK(tc.outputs["Object"], n.inputs["Vector"])
        return n.outputs[0]

    def mth(op, a, b=0.0, clamp=False):
        n = N.new("ShaderNodeMath")
        n.operation = op
        n.use_clamp = clamp
        put(n.inputs[0], a)
        put(n.inputs[1], b)
        return n.outputs[0]

    def rmp(v, lo, hi):
        n = N.new("ShaderNodeMapRange")
        n.inputs["From Min"].default_value = lo
        n.inputs["From Max"].default_value = hi
        put(n.inputs["Value"], v)
        return n.outputs[0]

    def mix(fac, a, b, blend='MIX'):
        n = N.new("ShaderNodeMix")
        n.data_type = 'RGBA'
        n.blend_type = blend
        put(n.inputs[0], fac)
        put(n.inputs[6], a)
        put(n.inputs[7], b)
        return n.outputs[2]

    def bump(height, strength, dist, normal=None):
        n = N.new("ShaderNodeBump")
        n.inputs["Strength"].default_value = strength
        n.inputs["Distance"].default_value = dist
        put(n.inputs["Height"], height)
        if normal is not None:
            LK(normal, n.inputs["Normal"])
        return n.outputs[0]

    def nmap(colsock, strength):
        n = N.new("ShaderNodeNormalMap")
        n.inputs["Strength"].default_value = strength
        LK(colsock, n.inputs["Color"])
        return n.outputs[0]

    aon = N.new("ShaderNodeAmbientOcclusion")
    aon.inputs["Distance"].default_value = 0.10
    aon.samples = 8
    ao = aon.outputs["AO"]
    occl = rmp(ao, 0.92, 0.35)          # 1 in crevices
    geo = N.new("ShaderNodeNewGeometry")
    bev = N.new("ShaderNodeBevel")
    bev.samples = 6
    bev.inputs["Radius"].default_value = 0.007
    dp = N.new("ShaderNodeVectorMath")
    dp.operation = 'DOT_PRODUCT'
    LK(bev.outputs[0], dp.inputs[0])
    LK(geo.outputs["Normal"], dp.inputs[1])
    edge = rmp(dp.outputs["Value"], 0.985, 0.90)   # 1 on hard edges
    rough = ROUGH.get(kind, 0.7)
    metal = 0.0
    normal = None

    # large-scale weathering, the part that still reads at 40-80 px: sun-bleached and dusty on top, dark
    # underneath, dried mud creeping up from the ground
    def weather(base, dust=0.3, under=0.45, mud=0.75, top=0.5):
        s1 = N.new("ShaderNodeSeparateXYZ")
        LK(geo.outputs["Normal"], s1.inputs[0])
        s2 = N.new("ShaderNodeSeparateXYZ")
        LK(tc.outputs["Object"], s2.inputs[0])
        base = mix(mth('MULTIPLY', rmp(s1.outputs[2], 0.1, -0.8), under), base, mix(1.0, base, (0.35, 0.33, 0.33), 'MULTIPLY'))
        up_ = mth('MULTIPLY', rmp(s1.outputs[2], 0.15, 0.95), mth('ADD', 0.6, mth('MULTIPLY', nz(6, 3), 0.8)))
        base = mix(mth('MULTIPLY', up_, dust, clamp=True), base, (0.40, 0.35, 0.26))
        if mud * OPTS["mud"] > 0:
            h = mth('ADD', s2.outputs[2], mth('MULTIPLY', mth('SUBTRACT', nz(7, 4.0, rough=0.7), 0.5), 0.55))
            base = mix(mth('MULTIPLY', rmp(h, top, 0.06), mud * OPTS["mud"]), base, mix(nz(24, 3), (0.085, 0.058, 0.036), (0.20, 0.145, 0.09)))
        return base
    if kind == "skin":
        t = img(name + ".jpg")
        base = mix(1.0, t, col, 'MULTIPLY')
        bw = N.new("ShaderNodeRGBToBW")
        LK(t, bw.inputs[0])
        h = mth('ADD', bw.outputs[0], mth('MULTIPLY', nz(260, 2), 0.12))
        normal = bump(h, 0.22, 0.004)
        grime = rmp(nz(11, 4.0, rough=0.7), 0.5, 0.78)
        base = mix(mth('MULTIPLY', grime, 0.32), base, mix(1.0, base, (0.5, 0.4, 0.3), 'MULTIPLY'))
        base = mix(mth('MULTIPLY', occl, 0.45), base, (0.06, 0.035, 0.025))
        rough = mth('ADD', mth('ADD', 0.40, mth('MULTIPLY', nz(28, 3), 0.22)), mth('MULTIPLY', grime, 0.25))
    elif kind.startswith("cloth") or kind == "straw":
        sc = 14.0 if kind != "straw" else 22.0
        tint = col
        if kind == "clothstripe":
            wv = N.new("ShaderNodeTexWave")
            wv.inputs["Scale"].default_value = 19.0
            wv.inputs["Distortion"].default_value = 0.8
            LK(tc.outputs["Object"], wv.inputs["Vector"])
            tint = mix(mth('MULTIPLY', rmp(wv.outputs[0], 0.5, 0.72), 0.75), col, mix(1.0, col, (0.5, 0.52, 0.62), 'MULTIPLY'))
        elif kind == "clothcheck":
            w1 = N.new("ShaderNodeTexWave")
            w1.inputs["Scale"].default_value = 7.0
            LK(tc.outputs["Object"], w1.inputs["Vector"])
            w2 = N.new("ShaderNodeTexWave")
            w2.bands_direction = 'Z'
            w2.inputs["Scale"].default_value = 7.0
            LK(tc.outputs["Object"], w2.inputs["Vector"])
            chk = mth('ADD', mth('MULTIPLY', rmp(w1.outputs[0], 0.5, 0.6), 0.5), mth('MULTIPLY', rmp(w2.outputs[0], 0.5, 0.6), 0.5))
            tint = mix(chk, col, mix(1.0, col, (0.35, 0.3, 0.3), 'MULTIPLY'))
        elif kind == "clothfloral":
            vo = N.new("ShaderNodeTexVoronoi")
            vo.inputs["Scale"].default_value = 22.0
            LK(tc.outputs["Object"], vo.inputs["Vector"])
            dots = rmp(vo.outputs["Distance"], 0.30, 0.22)
            tint = mix(mth('MULTIPLY', dots, 0.8), col, mix(nz(9), (0.75, 0.55, 0.5), (0.8, 0.78, 0.62)))
        crease = N.new("ShaderNodeTexWave")          # slanting pull lines, broken up
        crease.bands_direction = 'DIAGONAL'
        crease.inputs["Scale"].default_value = 3.2
        crease.inputs["Distortion"].default_value = 7.0
        crease.inputs["Detail"].default_value = 2.0
        crease.inputs["Detail Scale"].default_value = 1.6
        LK(tc.outputs["Object"], crease.inputs["Vector"])
        crease_h = mth('MULTIPLY', mth('POWER', crease.outputs[1], 2.0), rmp(nz(4, 2), 0.35, 0.65))
        folds = mth('ADD', mth('ADD', nz(13, 3.0, stretch=(1, 1, 0.45), rough=0.6), mth('MULTIPLY', nz(5, 2.0, stretch=(1, 1, 0.3)), 0.8)), mth('MULTIPLY', nz(55, 2), 0.3))
        stain = rmp(nz(4.5, 4.0, rough=0.7), 0.42, 0.72)
        base = mix(1.0, img("cloth_d.jpg", sc), mix(1.0, tint, (1.35, 1.35, 1.35), 'MULTIPLY'), 'MULTIPLY')
        base = mix(mth('MULTIPLY', stain, 0.38), base, mix(1.0, base, (0.45, 0.38, 0.30), 'MULTIPLY'))
        base = mix(mth('MULTIPLY', rmp(folds, 1.15, 0.75), 0.5), base, mix(1.0, base, (0.3, 0.28, 0.26), 'MULTIPLY'))
        base = mix(mth('MULTIPLY', crease_h, 0.45), base, mix(1.0, base, (1.7, 1.65, 1.55), 'MULTIPLY'))
        folds = mth('ADD', folds, mth('MULTIPLY', crease_h, 0.9))
        base = weather(base, dust=0.22, top=0.62)
        base = mix(mth('MULTIPLY', occl, 0.6), base, (0.035, 0.026, 0.018))
        wn = nmap(img("cloth_n.jpg", sc, True), 1.0 if kind != "straw" else 1.5)
        normal = bump(folds, 0.85, 0.022, wn)
        rough = mth('ADD', ROUGH["cloth" if kind != "straw" else "straw"] - 0.06, mth('MULTIPLY', nz(30), 0.12))
    elif kind == "leather":
        base = mix(1.0, col, mix(nz(70), (0.75, 0.75, 0.75), (1.15, 1.15, 1.15)), 'MULTIPLY')
        base = mix(mth('MULTIPLY', edge, 0.55), base, mix(1.0, col, (2.2, 2.0, 1.7), 'MULTIPLY'))
        base = mix(mth('MULTIPLY', occl, 0.5), base, (0.02, 0.015, 0.01))
        normal = nmap(img("leather_n.jpg", 7.0, True), 1.2)
        rough = mth('ADD', rough, mth('MULTIPLY', edge, 0.2))
    elif kind == "metal":
        base = mix(1.0, img("metal_d.jpg", 2.0), col, 'MULTIPLY')
        wear = mth('MULTIPLY', edge, rmp(nz(70, 3), 0.3, 0.6), clamp=True)
        base = mix(wear, base, (0.42, 0.42, 0.40))
        base = mix(mth('MULTIPLY', occl, 0.5), base, (0.02, 0.017, 0.012))
        rough = mth('ADD', mth('SUBTRACT', rough, mth('MULTIPLY', wear, 0.18)), mth('MULTIPLY', nz(45), 0.18))
        metal = 0.9
        normal = bump(nz(160, 3, stretch=(1, 6, 1)), 0.12, 0.001)
    elif kind in ("paint", "panel", "plastic"):
        var = mix(nz(22, 3), (0.86, 0.86, 0.86), (1.1, 1.1, 1.1))
        base = mix(1.0, col, var, 'MULTIPLY')
        chips = rmp(nz(48, 4, rough=0.7), 0.66, 0.70)
        wear = mth('MAXIMUM', mth('MULTIPLY', edge, rmp(nz(60, 3), 0.25, 0.55)), mth('MULTIPLY', chips, 0.9 if kind == "paint" else 0.35))
        wear = mth('MINIMUM', wear, 1.0)
        if kind == "plastic":
            wear = mth('MULTIPLY', wear, 0.4)
        streak = rmp(nz(9, 3, stretch=(5, 5, 0.6)), 0.52, 0.78)
        grime = mth('ADD', mth('MULTIPLY', occl, 0.75), mth('MULTIPLY', streak, 0.30 if kind == "panel" else 0.2), clamp=True)
        base = mix(grime, base, (0.03, 0.025, 0.018))
        if kind == "paint":
            rust = mth('MULTIPLY', rmp(nz(14, 4), 0.60, 0.68), 0.55)
            base = mix(rust, base, (0.16, 0.06, 0.02))
        if kind == "paint":
            base = weather(base, dust=0.30, under=0.3, mud=0.7, top=0.75)
        base = mix(wear, base, (0.36, 0.35, 0.34) if kind != "plastic" else (0.6, 0.6, 0.6))
        rough = mth('ADD', mth('SUBTRACT', rough, mth('MULTIPLY', wear, 0.12)), mth('MULTIPLY', grime, 0.38), clamp=True)
        metal = mth('ADD', 0.12 if kind != "plastic" else 0.0, mth('MULTIPLY', wear, 0.85 if kind != "plastic" else 0.0), clamp=True)
        h = mth('SUBTRACT', mth('MULTIPLY', nz(190, 2, stretch=(1, 1, 5)), 0.25), wear)
        normal = bump(h, 0.25, 0.0015)
    elif kind == "hair":
        strand = nz(8, 3, stretch=(26, 26, 2.5))
        base = mix(strand, mix(1.0, col, (0.6, 0.6, 0.6), 'MULTIPLY'), mix(1.0, col, (1.5, 1.45, 1.4), 'MULTIPLY'))
        normal = bump(strand, 0.8, 0.004)
    elif kind == "wood":
        grain = nz(6, 4, stretch=(14, 2.5, 14))
        base = mix(grain, mix(1.0, col, (0.65, 0.62, 0.6), 'MULTIPLY'), mix(1.0, col, (1.25, 1.2, 1.15), 'MULTIPLY'))
        base = mix(mth('MULTIPLY', edge, 0.4), base, mix(1.0, col, (1.9, 1.8, 1.6), 'MULTIPLY'))
        base = mix(mth('MULTIPLY', occl, 0.5), base, (0.02, 0.015, 0.01))
        normal = bump(grain, 0.3, 0.002)
        rough = mth('ADD', rough - 0.1, mth('MULTIPLY', grain, 0.25))
    elif kind == "gore":
        base = mix(nz(60, 3), mix(1.0, col, (0.5, 0.5, 0.5), 'MULTIPLY'), col)
        normal = bump(nz(90, 3), 0.7, 0.004)
    else:  # matte, rubber, lens
        base = mix(1.0, col, mix(nz(50), (0.88, 0.88, 0.88), (1.1, 1.1, 1.1)), 'MULTIPLY')
        base = mix(mth('MULTIPLY', occl, 0.45), base, (0.02, 0.017, 0.012))
        if kind == "rubber":
            base = weather(base, dust=0.35, under=0.0, mud=0.55, top=0.9)
        if kind != "lens":
            normal = bump(nz(120, 2), 0.15, 0.001)
    put(bsdf.inputs["Base Color"], base)
    put(bsdf.inputs["Roughness"], rough)
    mm = N.new("ShaderNodeMath")
    mm.name = "MetalMul"
    mm.operation = 'MULTIPLY'
    put(mm.inputs[0], metal)
    mm.inputs[1].default_value = 1.0
    LK(mm.outputs[0], bsdf.inputs["Metallic"])
    if normal is not None:
        LK(normal, bsdf.inputs["Normal"])
    em = N.new("ShaderNodeEmission")
    em.name = "EmitM"
    LK(mm.outputs[0], em.inputs["Color"])
    b = N.new("ShaderNodeTexImage")
    b.name = "BAKE"
    return m


def _gltf_ao_group():
    g = bpy.data.node_groups.get("glTF Material Output")
    if g is None:
        g = bpy.data.node_groups.new("glTF Material Output", "ShaderNodeTree")
        g.interface.new_socket("Occlusion", in_out='INPUT', socket_type='NodeSocketFloat')
        g.nodes.new("NodeGroupInput")
    return g


def final_material(name, alb, nrm, orm):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    m.use_backface_culling = False
    nt = m.node_tree
    N, LK = nt.nodes, nt.links.new
    bsdf = next(n for n in N if n.type == 'BSDF_PRINCIPLED')
    a = N.new("ShaderNodeTexImage")
    a.image = alb
    LK(a.outputs["Color"], bsdf.inputs["Base Color"])
    n = N.new("ShaderNodeTexImage")
    n.image = nrm
    nm = N.new("ShaderNodeNormalMap")
    LK(n.outputs["Color"], nm.inputs["Color"])
    LK(nm.outputs["Normal"], bsdf.inputs["Normal"])
    o = N.new("ShaderNodeTexImage")
    o.image = orm
    sep = N.new("ShaderNodeSeparateColor")
    LK(o.outputs["Color"], sep.inputs["Color"])
    LK(sep.outputs[1], bsdf.inputs["Roughness"])
    LK(sep.outputs[2], bsdf.inputs["Metallic"])
    g = N.new("ShaderNodeGroup")
    g.node_tree = _gltf_ao_group()
    LK(sep.outputs[0], g.inputs["Occlusion"])
    return m


def bake_unit(ob, name, size=1024, ao_samples=20, ao_in_albedo=0.4):
    """Unwrap the joined unit mesh into one atlas and bake albedo, normal and ORM from the source
    materials. Replaces every baked material slot with one final PBR material."""
    import numpy as np
    sc = bpy.context.scene
    me = ob.data
    activate(ob)
    src_name = (me.uv_layers.get("UVMap") or me.uv_layers[0]).name
    me.uv_layers[src_name].active_render = True
    me.uv_layers.new(name="atlas")
    me.uv_layers.active = me.uv_layers["atlas"]
    me.uv_layers[src_name].active_render = True
    keep_idx = {i for i, m in enumerate(me.materials) if is_keep(m.name)}
    for p in me.polygons:
        p.hide = p.material_index in keep_idx
        p.select = not p.hide
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.uv.smart_project(angle_limit=math.radians(66), island_margin=0.003, area_weight=0.0, correct_aspect=True)
    try:
        bpy.ops.uv.pack_islands(margin=0.004, rotate=True)
    except Exception as e:
        print("pack_islands:", e)
    bpy.ops.mesh.reveal()
    bpy.ops.object.mode_set(mode='OBJECT')
    sc.render.engine = 'CYCLES'
    sc.cycles.device = 'CPU'
    sc.cycles.use_denoising = False
    if sc.world is None:
        sc.world = bpy.data.worlds.new("w")
    sc.world.light_settings.distance = 0.22
    bk = sc.render.bake
    bk.use_selected_to_active = False
    bk.margin = max(4, size // 170)
    bk.use_clear = True
    bk.target = 'IMAGE_TEXTURES'
    dummy = bpy.data.images.new("bake_dummy", 8, 8)
    mats = [m for m in me.materials]

    def target(img):
        for i, m in enumerate(mats):
            n = m.node_tree.nodes["BAKE"]
            n.image = dummy if i in keep_idx else img
            m.node_tree.nodes.active = n
            n.select = True

    def new_img(tag, noncolor):
        im = bpy.data.images.new("%s_%s" % (name, tag), size, size, alpha=False)
        if noncolor:
            im.colorspace_settings.name = 'Non-Color'
        return im

    def px(im):
        a = np.empty(size * size * 4, np.float32)
        im.pixels.foreach_get(a)
        return a.reshape(size, size, 4)

    out = {}
    # AO
    sc.cycles.samples = ao_samples
    im = new_img("ao", True)
    target(im)
    bpy.ops.object.bake(type='AO')
    out["ao"] = px(im)
    # albedo (metallic off, or metals bake black)
    sc.cycles.samples = 6
    for i, m in enumerate(mats):
        if i not in keep_idx:
            m.node_tree.nodes["MetalMul"].inputs[1].default_value = 0.0
    im_a = new_img("alb", False)
    target(im_a)
    bk.use_pass_direct = False
    bk.use_pass_indirect = False
    bk.use_pass_color = True
    bpy.ops.object.bake(type='DIFFUSE', pass_filter={'COLOR'})
    out["alb"] = px(im_a)
    for i, m in enumerate(mats):
        if i not in keep_idx:
            m.node_tree.nodes["MetalMul"].inputs[1].default_value = 1.0
    # normal
    sc.cycles.samples = 4
    im_n = new_img("nrm", True)
    target(im_n)
    bpy.ops.object.bake(type='NORMAL', normal_space='TANGENT')
    # roughness
    im = new_img("rgh", True)
    target(im)
    bpy.ops.object.bake(type='ROUGHNESS')
    out["rgh"] = px(im)
    # metallic through emission
    restore = []
    for i, m in enumerate(mats):
        if i in keep_idx:
            continue
        nt = m.node_tree
        o = next(n for n in nt.nodes if n.type == 'OUTPUT_MATERIAL')
        old = o.inputs["Surface"].links[0].from_socket
        nt.links.new(nt.nodes["EmitM"].outputs[0], o.inputs["Surface"])
        restore.append((nt, o, old))
    im = new_img("mtl", True)
    target(im)
    bpy.ops.object.bake(type='EMIT')
    out["mtl"] = px(im)
    for nt, o, old in restore:
        nt.links.new(old, o.inputs["Surface"])
    # compose
    d = os.path.join(PREVIEW, "bake")
    os.makedirs(d, exist_ok=True)
    ao = out["ao"][:, :, 0:1]
    alb = out["alb"].copy()
    alb[:, :, :3] *= (1 - ao_in_albedo) + ao_in_albedo * np.clip(ao * 1.15, 0, 1)
    im_a.pixels.foreach_set(alb.ravel())
    orm = np.ones((size, size, 4), np.float32)
    orm[:, :, 0] = out["ao"][:, :, 0]
    orm[:, :, 1] = out["rgh"][:, :, 0]
    orm[:, :, 2] = out["mtl"][:, :, 0]
    im_o = new_img("orm", True)
    im_o.pixels.foreach_set(orm.ravel())
    for im, tag, fmt in ((im_a, "alb", 'JPEG'), (im_n, "nrm", 'PNG'), (im_o, "orm", 'JPEG')):
        im.filepath_raw = os.path.join(d, "%s_%s.%s" % (name, tag, "jpg" if fmt == 'JPEG' else "png"))
        im.file_format = fmt
        sc.render.image_settings.quality = 92
        im.save()
    fm = final_material("m_" + name, im_a, im_n, im_o)
    # rebuild slots: final material first, then the kept ones
    new_mats = [fm] + [m for i, m in enumerate(mats) if i in keep_idx]
    remap = {}
    for i, m in enumerate(mats):
        remap[i] = new_mats.index(m) if i in keep_idx else 0
    idx = [remap[p.material_index] for p in me.polygons]
    me.materials.clear()
    for m in new_mats:
        me.materials.append(m)
    for p, i in zip(me.polygons, idx):
        p.material_index = i
        p.hide = False
    me.uv_layers.remove(me.uv_layers[src_name])
    me.uv_layers["atlas"].name = "UVMap"
    me.uv_layers["UVMap"].active_render = True
    me.uv_layers.active = me.uv_layers["UVMap"]
    assert len(me.uv_layers) == 1, [u.name for u in me.uv_layers]
    for nm in ("Col",):
        ca = me.color_attributes.get(nm)
        if ca:
            me.color_attributes.remove(ca)
    print("BAKED", name, size)
    return fm


# ----------------------------------------------------------------------------------------------
# Mesh builder for hard parts: primitives with colour, material, bone and region
# ----------------------------------------------------------------------------------------------
def rot_to(direction, up=(0, 0, 1)):
    """Matrix whose +Z axis points along `direction`."""
    return Vector(direction).normalized().to_track_quat('Z', 'Y').to_matrix().to_4x4()


class MB:
    def __init__(self, name):
        self.name = name
        self.bm = bmesh.new()
        self.col = self.bm.loops.layers.float_color.new("Col")
        self.reg = self.bm.faces.layers.int.new("reg")
        self.dw = self.bm.verts.layers.deform.verify()
        self.uv = self.bm.loops.layers.uv.new("UVMap")
        self.mats = []
        self.groups = []
        self.cur = dict(color=(1, 1, 1, 1), mat="paint", bone="Root", reg=0)

    def set(self, **kw):
        for k, v in kw.items():
            if k == "color" and isinstance(v, str):
                v = lin(v)
            if k == "reg" and isinstance(v, str):
                v = reg_code(v)
            self.cur[k] = v
        return self

    def _mi(self, name):
        if name not in self.mats:
            self.mats.append(name)
        return self.mats.index(name)

    def _gi(self, name):
        if name not in self.groups:
            self.groups.append(name)
        return self.groups.index(name)

    def _tag(self, verts, color=None, mat=None, bone=None, reg=None, bevel=0.0, smooth=True):
        color = lin(color) if isinstance(color, str) else (color or self.cur["color"])
        mat = mat or self.cur["mat"]
        if mat in KEEP:
            mat = "%s_%s" % (mat, to_hex(color))
        if isinstance(reg, str):
            reg = reg_code(reg)
        mi = self._mi(mat)
        gi = self._gi(bone or self.cur["bone"])
        rg = self.cur["reg"] if reg is None else reg
        verts = [v for v in verts if v.is_valid]
        faces = set()
        for v in verts:
            v[self.dw][gi] = 1.0
            faces.update(v.link_faces)
        if bevel > 0:
            edges = set()
            for f in faces:
                edges.update(f.edges)
            edges = [e for e in edges if len(e.link_faces) == 2 and e.calc_face_angle(0) > 0.6]
            if edges:
                r = bmesh.ops.bevel(self.bm, geom=edges, offset=bevel, segments=1, affect='EDGES', clamp_overlap=True)
                vs = {v for v in verts if v.is_valid} | set(r["verts"])
                for f in r["faces"]:
                    vs.update(f.verts)
                faces = set()
                for v in vs:
                    v[self.dw][gi] = 1.0
                    faces.update(v.link_faces)
        for f in faces:
            f.material_index = mi
            f[self.reg] = rg
            f.smooth = smooth
            for l in f.loops:
                l[self.col] = color
        return faces

    def box(self, size, at=(0, 0, 0), rot=None, taper=None, **kw):
        m = Matrix.Translation(at) @ (rot or Matrix.Identity(4)) @ Matrix.Diagonal((size[0], size[1], size[2], 1))
        r = bmesh.ops.create_cube(self.bm, size=1.0, matrix=Matrix.Identity(4))
        vs = r["verts"]
        if taper:  # (sx, sy) scale of the +Z end
            for v in vs:
                if v.co.z > 0:
                    v.co.x *= taper[0]
                    v.co.y *= taper[1]
        for v in vs:
            v.co = m @ v.co
        return self._tag(vs, **kw)

    def cyl(self, r1, depth, at=(0, 0, 0), axis=(0, 0, 1), r2=None, segs=10, cap=True, **kw):
        """Cylinder/cone centred at `at`, along `axis`. r1 = radius at -axis end, r2 at +axis end."""
        m = Matrix.Translation(at) @ rot_to(axis)
        r = bmesh.ops.create_cone(self.bm, cap_ends=cap, cap_tris=False, segments=segs, radius1=r1,
                                  radius2=r1 if r2 is None else r2, depth=depth, matrix=m)
        return self._tag(r["verts"], **kw)

    def tube(self, a, b, r, r2=None, segs=8, **kw):
        a, b = Vector(a), Vector(b)
        return self.cyl(r, (b - a).length, at=(a + b) / 2, axis=b - a, r2=r2, segs=segs, **kw)

    def sphere(self, r, at=(0, 0, 0), scale=(1, 1, 1), rot=None, segs=10, rings=6, **kw):
        m = Matrix.Translation(at) @ (rot or Matrix.Identity(4)) @ Matrix.Diagonal((scale[0], scale[1], scale[2], 1))
        rr = bmesh.ops.create_uvsphere(self.bm, u_segments=segs, v_segments=rings, radius=r, matrix=m)
        return self._tag(rr["verts"], **kw)

    def poly(self, pts, **kw):
        """Single n-gon (double sided in the material)."""
        vs = [self.bm.verts.new(p) for p in pts]
        self.bm.faces.new(vs)
        return self._tag(vs, **kw)

    def extrude_profile(self, pts2d, width, at=(0, 0, 0), rot=None, **kw):
        """Extrude a closed 2D outline (y, z) along X by `width` (centred). Good for gun bodies."""
        m = Matrix.Translation(at) @ (rot or Matrix.Identity(4))
        a = [self.bm.verts.new(m @ Vector((-width / 2, p[0], p[1]))) for p in pts2d]
        b = [self.bm.verts.new(m @ Vector((width / 2, p[0], p[1]))) for p in pts2d]
        n = len(pts2d)
        try:
            self.bm.faces.new(a)
            self.bm.faces.new(list(reversed(b)))
        except ValueError:
            pass
        for i in range(n):
            j = (i + 1) % n
            self.bm.faces.new([a[j], a[i], b[i], b[j]])
        fs = self._tag(a + b, **kw)
        bmesh.ops.recalc_face_normals(self.bm, faces=list(fs))
        return fs

    def lathe(self, profile, at=(0, 0, 0), axis=(0, 0, 1), segs=12, scale=(1, 1, 1), **kw):
        """Revolve (radius, height) pairs around `axis`."""
        m = Matrix.Translation(at) @ rot_to(axis) @ Matrix.Diagonal((scale[0], scale[1], scale[2], 1))
        rings = []
        for r, h in profile:
            if r <= 1e-5:
                rings.append([self.bm.verts.new(m @ Vector((0, 0, h)))])
            else:
                rings.append([self.bm.verts.new(m @ Vector((r * math.cos(2 * math.pi * i / segs), r * math.sin(2 * math.pi * i / segs), h))) for i in range(segs)])
        for k in range(len(rings) - 1):
            A, B = rings[k], rings[k + 1]
            for i in range(segs):
                j = (i + 1) % segs
                if len(A) == 1 and len(B) == 1:
                    continue
                if len(A) == 1:
                    self.bm.faces.new([A[0], B[i], B[j]])
                elif len(B) == 1:
                    self.bm.faces.new([A[i], A[j], B[0]])
                else:
                    self.bm.faces.new([A[i], A[j], B[j], B[i]])
        vs = [v for ring in rings for v in ring]
        fs = self._tag(vs, **kw)
        bmesh.ops.recalc_face_normals(self.bm, faces=list(fs))
        return fs

    def finish(self, sharp_deg=38.0, uv_scale=1.0):
        box_uv(self.bm, self.uv, uv_scale)
        me = bpy.data.meshes.new(self.name)
        self.bm.to_mesh(me)
        self.bm.free()
        ob = bpy.data.objects.new(self.name, me)
        bpy.context.scene.collection.objects.link(ob)
        for g in self.groups:
            ob.vertex_groups.new(name=g)
        for mname in self.mats:
            me.materials.append(get_mat(mname))
        try:
            me.set_sharp_from_angle(angle=math.radians(sharp_deg))
        except Exception:
            pass
        return ob


def box_uv(bm, uv, scale=1.0, faces=None):
    for f in (faces or bm.faces):
        n = f.normal
        ax = max(range(3), key=lambda i: abs(n[i]))
        for l in f.loops:
            c = l.vert.co
            if ax == 0:
                l[uv].uv = (c.y * scale, c.z * scale)
            elif ax == 1:
                l[uv].uv = (c.x * scale, c.z * scale)
            else:
                l[uv].uv = (c.x * scale, c.y * scale)


def new_object(name, bm, groups, mats):
    """bmesh -> linked object with vertex groups (order = deform layer indices) and materials."""
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    for g in groups:
        ob.vertex_groups.new(name=g)
    for m in mats:
        me.materials.append(get_mat(m))
    return ob


def join(objs, name):
    objs = [o for o in objs if o is not None]
    activate(objs[0])
    for o in objs:
        o.select_set(True)
    if len(objs) > 1:
        bpy.ops.object.join()
    ob = bpy.context.view_layer.objects.active
    ob.name = name
    ob.data.name = name
    return ob


# ----------------------------------------------------------------------------------------------
# Armature building (robots, vehicles) and rig data
# ----------------------------------------------------------------------------------------------
def make_armature(name, bones):
    """bones: list of (name, parent or None, head, tail). Returns the armature object."""
    ad = bpy.data.armatures.new(name)
    ob = bpy.data.objects.new(name, ad)
    bpy.context.scene.collection.objects.link(ob)
    activate(ob)
    bpy.ops.object.mode_set(mode='EDIT')
    for n, p, h, t in bones:
        b = ad.edit_bones.new(n)
        b.head = h
        b.tail = t
        if p:
            b.parent = ad.edit_bones[p]
    bpy.ops.object.mode_set(mode='OBJECT')
    return ob


def add_bones(arm, bones):
    activate(arm)
    bpy.ops.object.mode_set(mode='EDIT')
    for n, p, h, t in bones:
        b = arm.data.edit_bones.new(n)
        b.head = h
        b.tail = t
        if p:
            b.parent = arm.data.edit_bones[p]
    bpy.ops.object.mode_set(mode='OBJECT')


def skin_to(ob, arm):
    ob.parent = arm
    ob.matrix_parent_inverse = Matrix.Identity(4)
    for m in list(ob.modifiers):
        if m.type in ('ARMATURE', 'MASK'):
            ob.modifiers.remove(m)
    mod = ob.modifiers.new("Armature", 'ARMATURE')
    mod.object = arm


LIMB_BONES = {
    "head": ("neck_01", "head"),
    "arm_l": ("upperarm_l", "lowerarm_l", "hand_l", "index_", "middle_", "ring_", "pinky_", "thumb_"),
    "arm_r": ("upperarm_r", "lowerarm_r", "hand_r"),
    "leg_l": ("thigh_l", "calf_l", "foot_l", "ball_l"),
    "leg_r": ("thigh_r", "calf_r", "foot_r", "ball_r"),
}


def bone_region(name):
    if name in ("neck_01", "head"):
        return "head"
    side = name[-2:]
    base = name[:-2]
    if side in ("_l", "_r"):
        if base in ("upperarm", "lowerarm", "hand") or base[:-3] in ("index", "middle", "ring", "pinky", "thumb"):
            return "arm" + side
        if base in ("thigh", "calf", "foot", "ball"):
            return "leg" + side
    return "core"


def split_regions(ob, arm, prefix=""):
    """Split a joined, skinned mesh into core/head/arm/leg objects by face attribute 'reg' or weights."""
    me = ob.data
    gname = [g.name for g in ob.vertex_groups]
    greg = [REG[bone_region(n)] for n in gname]
    vreg = []
    for v in me.vertices:
        acc = [0.0] * 7
        for g in v.groups:
            acc[greg[g.group]] += g.weight
        vreg.append(acc)
    attr = me.attributes.get("reg")
    freg = []
    for p in me.polygons:
        r = attr.data[p.index].value if attr else 0
        if r <= 0:
            acc = [0.0] * 7
            for vi in p.vertices:
                for k in range(1, 7):
                    acc[k] += vreg[vi][k]
            r = max(range(1, 7), key=lambda k: acc[k])
        freg.append(r)
    out = {}
    for rname in list(REGIONS):
        ri = REG[rname]
        if not any(r == ri for r in freg):
            continue
        dup = ob.copy()
        dup.data = me.copy()
        bpy.context.scene.collection.objects.link(dup)
        bm = bmesh.new()
        bm.from_mesh(dup.data)
        bm.faces.ensure_lookup_table()
        bmesh.ops.delete(bm, geom=[f for f in bm.faces if freg[f.index] != ri], context='FACES')
        bm.to_mesh(dup.data)
        bm.free()
        dup.name = prefix + rname
        dup.data.name = prefix + rname
        # drop unused material slots
        used = sorted({p.material_index for p in dup.data.polygons})
        if used and len(used) < len(dup.data.materials):
            mats = [dup.data.materials[i] for i in used]
            remap = {u: i for i, u in enumerate(used)}
            idx = [remap[p.material_index] for p in dup.data.polygons]
            dup.data.materials.clear()          # resets every face to slot 0, so assign afterwards
            for m in mats:
                dup.data.materials.append(m)
            for p, i in zip(dup.data.polygons, idx):
                p.material_index = i
        skin_to(dup, arm)
        out[rname] = dup
    bpy.data.objects.remove(ob, do_unlink=True)
    return out


def tri_count(objs):
    n = 0
    for o in objs:
        n += sum(len(p.vertices) - 2 for p in o.data.polygons)
    return n


# ----------------------------------------------------------------------------------------------
# Posing: a small FK/IK solver in armature space, baked to keyframes
# ----------------------------------------------------------------------------------------------
def rx(d):
    return Quaternion((1, 0, 0), math.radians(d))


def ry(d):
    return Quaternion((0, 1, 0), math.radians(d))


def rz(d):
    return Quaternion((0, 0, 1), math.radians(d))


def lerp(a, b, t):
    return a + (b - a) * t


def smooth(t):
    t = max(0.0, min(1.0, t))
    return t * t * (3 - 2 * t)


def ramp(t, a, b):
    """0 before a, 1 after b, smooth in between."""
    if b <= a:
        return 1.0 if t >= b else 0.0
    return smooth((t - a) / (b - a))


class Rig:
    def __init__(self, arm):
        self.arm = arm
        self.order = [b.name for b in arm.data.bones]  # parents first
        self.parent = {b.name: (b.parent.name if b.parent else None) for b in arm.data.bones}
        self.rest = {b.name: b.matrix_local.copy() for b in arm.data.bones}
        self.head = {b.name: b.head_local.copy() for b in arm.data.bones}
        self.tail = {b.name: b.tail_local.copy() for b in arm.data.bones}
        self.children = {n: [] for n in self.order}
        for n, p in self.parent.items():
            if p:
                self.children[p].append(n)

    def has(self, n):
        return n in self.rest

    def length(self, a, b):
        return (self.head[b] - self.head[a]).length


class Pose:
    """Set local deltas D (rotations about ARMATURE axes, applied in the parent's posed frame),
    absolute rotations Qabs and absolute head positions, then read the result."""

    def __init__(self, rig):
        self.rig = rig
        self.D = {}
        self.Qabs = {}
        self.P = {}
        self.off = {}
        self._q = {}
        self._h = {}

    def _dirty(self):
        self._q = {}
        self._h = {}

    def rot(self, bone, q):
        if self.rig.has(bone):
            self.D[bone] = q
            self._dirty()

    def absrot(self, bone, q):
        if self.rig.has(bone):
            self.Qabs[bone] = q
            self._dirty()

    def move(self, bone, offset):
        """Offset the bone head from where its parent would put it (armature axes)."""
        if self.rig.has(bone):
            self.off[bone] = Vector(offset)
            self._dirty()

    def place(self, bone, pos, q=None):
        if self.rig.has(bone):
            self.P[bone] = Vector(pos)
            if q is not None:
                self.Qabs[bone] = q
            self._dirty()

    def q(self, bone):
        if bone is None:
            return Quaternion()
        if bone not in self._q:
            if bone in self.Qabs:
                self._q[bone] = self.Qabs[bone].copy()
            else:
                self._q[bone] = self.q(self.rig.parent[bone]) @ self.D.get(bone, Quaternion())
        return self._q[bone]

    def h(self, bone):
        if bone not in self._h:
            if bone in self.P:
                self._h[bone] = self.P[bone].copy()
            else:
                p = self.rig.parent[bone]
                if p is None:
                    self._h[bone] = self.rig.head[bone] + self.off.get(bone, Vector())
                else:
                    self._h[bone] = self.h(p) + self.q(p) @ (self.rig.head[bone] - self.rig.head[p]) + self.off.get(bone, Vector())
        return self._h[bone]

    def point(self, bone, rest_point):
        """Where a rest-space point rigidly attached to `bone` ends up."""
        return self.h(bone) + self.q(bone) @ (Vector(rest_point) - self.rig.head[bone])

    def ik(self, upper, lower, end, target, pole, end_q=None, stretch=0.999):
        rig = self.rig
        if not rig.has(upper):
            return
        target = Vector(target)
        p0 = self.h(upper)
        l1 = rig.length(upper, lower)
        l2 = rig.length(lower, end)
        v = target - p0
        d = v.length
        dmax = (l1 + l2) * stretch
        dmin = abs(l1 - l2) + 1e-4
        if d > dmax:
            target = p0 + v * (dmax / d)
            d = dmax
        if d < dmin:
            d = dmin
            target = p0 + (v.normalized() if v.length > 1e-6 else Vector((0, 0, -1))) * d
        n = (target - p0).normalized()
        a = (l1 * l1 - l2 * l2 + d * d) / (2 * d)
        hh = math.sqrt(max(l1 * l1 - a * a, 0.0))
        pole = Vector(pole)
        u = pole - n * pole.dot(n)
        if u.length < 1e-5:
            u = Vector((0, -1, 0)) - n * Vector((0, -1, 0)).dot(n)
        u.normalize()
        p1 = p0 + n * a + u * hh
        qp = self.q(rig.parent[upper])
        d1 = (rig.head[lower] - rig.head[upper]).normalized()
        qu = (qp @ d1).rotation_difference(p1 - p0) @ qp
        d2 = (rig.head[end] - rig.head[lower]).normalized()
        ql = (qu @ d2).rotation_difference(target - p1) @ qu
        self.Qabs[upper] = qu
        self.Qabs[lower] = ql
        if end_q is not None:
            self.Qabs[end] = end_q
        self._dirty()

    def matrices(self):
        out = {}
        for b in self.rig.order:
            m = self.q(b).to_matrix() @ self.rig.rest[b].to_3x3()
            m = m.to_4x4()
            m.translation = self.h(b)
            out[b] = m
        return out


class Baker:
    """Bakes pose functions into actions, one NLA track per action (exported as glTF animations)."""

    def __init__(self, arm, loc_bones=("Root", "pelvis", "prop_r", "prop_l")):
        self.arm = arm
        self.rig = Rig(arm)
        self.loc_bones = set(loc_bones)
        self.actions = []
        for pb in arm.pose.bones:
            pb.rotation_mode = 'QUATERNION'
        if not arm.animation_data:
            arm.animation_data_create()

    def bake(self, name, fn, seconds, fps=30, loop=False, step=1):
        arm, rig = self.arm, self.rig
        n = max(1, int(round(seconds * fps)))
        act = bpy.data.actions.new(name)
        arm.animation_data.action = act
        last = {}
        frames = list(range(0, n, step)) + [n]
        for f in frames:
            t = f / n
            if loop and f == n:
                t = 0.0
            pose = Pose(rig)
            fn(pose, t)
            M = pose.matrices()
            for b in rig.order:
                pb = arm.pose.bones[b]
                p = rig.parent[b]
                if p:
                    base = M[p] @ rig.rest[p].inverted() @ rig.rest[b]
                else:
                    base = rig.rest[b]
                basis = base.inverted() @ M[b]
                q = basis.to_quaternion()
                if b in last and last[b].dot(q) < 0:
                    q.negate()
                last[b] = q
                pb.rotation_quaternion = q
                pb.keyframe_insert("rotation_quaternion", frame=f)
                if b in self.loc_bones:
                    pb.location = basis.translation
                    pb.keyframe_insert("location", frame=f)
        tr = arm.animation_data.nla_tracks.new()
        tr.name = name
        st = tr.strips.new(name, 0, act)
        st.name = name
        tr.mute = True
        arm.animation_data.action = None
        self.actions.append((name, act, n))
        return act

    def show(self, name, frame):
        """Put the armature in a given action frame (for preview renders)."""
        arm = self.arm
        for nm, act, n in self.actions:
            if nm == name:
                arm.animation_data.action = act
                try:
                    if act.slots:
                        arm.animation_data.action_slot = act.slots[0]
                except Exception:
                    pass
                bpy.context.scene.frame_set(int(round(frame * n)) if isinstance(frame, float) else frame)
                return
        raise KeyError(name)


# ----------------------------------------------------------------------------------------------
# Export and preview
# ----------------------------------------------------------------------------------------------
def export_glb(path, objs):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    for o in bpy.context.scene.objects:
        if o is not None:
            o.select_set(False)
    for o in objs:
        o.hide_set(False)
        o.select_set(True)
    arm = next(o for o in objs if o.type == 'ARMATURE')
    bpy.context.view_layer.objects.active = arm
    arm.animation_data.action = None
    for tr in arm.animation_data.nla_tracks:
        tr.mute = False
    for pb in arm.pose.bones:
        pb.location = (0, 0, 0)
        pb.rotation_quaternion = (1, 0, 0, 0)
    bpy.context.scene.frame_set(0)
    kw = dict(filepath=path, export_format='GLB', use_selection=True, export_yup=True, export_apply=False,
              export_skins=True, export_animations=True, export_animation_mode='NLA_TRACKS',
              export_force_sampling=True, export_optimize_animation_size=True,
              export_optimize_animation_keep_anim_armature=True, export_anim_single_armature=True,
              export_def_bones=False, export_image_format='AUTO', export_jpeg_quality=90, export_materials='EXPORT',
              export_vertex_color='NONE', export_all_vertex_colors=False,
              export_active_vertex_color_when_no_material=False, export_normals=True, export_texcoords=True,
              export_morph=False, export_cameras=False, export_lights=False, export_extras=False,
              export_reset_pose_bones=True, export_frame_range=False)
    props = bpy.ops.export_scene.gltf.get_rna_type().properties.keys()
    kw = {k: v for k, v in kw.items() if k in props}
    bpy.ops.export_scene.gltf(**kw)
    for tr in arm.animation_data.nla_tracks:
        tr.mute = True
    print("EXPORTED", path, "tris", tri_count([o for o in objs if o.type == 'MESH']), "KB", os.path.getsize(path) // 1024)


def preview_stage(ground="#6b6a4f"):
    """Ground plane, sun and the game's fixed camera (ortho, true isometric: pitch 35.264, yaw 45)."""
    if _stage:
        return _stage
    sc = bpy.context.scene
    try:
        sc.render.engine = 'BLENDER_EEVEE'
    except TypeError:
        sc.render.engine = 'BLENDER_EEVEE_NEXT'
    try:
        sc.eevee.taa_render_samples = 24
        sc.eevee.use_shadows = True
        sc.eevee.use_gtao = True
    except Exception:
        pass
    sc.view_settings.view_transform = 'Standard'
    w = bpy.data.worlds.new("w")
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs[0].default_value = (0.55, 0.65, 0.8, 1)
    w.node_tree.nodes["Background"].inputs[1].default_value = 0.55
    sc.world = w
    me = bpy.data.meshes.new("ground")
    bm = bmesh.new()
    bmesh.ops.create_grid(bm, x_segments=1, y_segments=1, size=40)
    cl = bm.loops.layers.float_color.new("Col")
    for f in bm.faces:
        for l in f.loops:
            l[cl] = lin(ground)
    bm.to_mesh(me)
    bm.free()
    g = bpy.data.objects.new("ground", me)
    gm = bpy.data.materials.new("ground_prev")
    gm.use_nodes = True
    gb = next(n for n in gm.node_tree.nodes if n.type == 'BSDF_PRINCIPLED')
    gb.inputs["Base Color"].default_value = lin(ground)
    gb.inputs["Roughness"].default_value = 0.9
    me.materials.append(gm)
    sc.collection.objects.link(g)
    sd = bpy.data.lights.new("sun", 'SUN')
    sd.energy = 4.0
    sd.angle = math.radians(1.5)
    sun = bpy.data.objects.new("sun", sd)
    # low sun from the upper left of the screen: long shadows to the lower right
    sun.rotation_euler = (math.radians(62), 0, math.radians(-110))
    sc.collection.objects.link(sun)
    cd = bpy.data.cameras.new("cam")
    cd.type = 'ORTHO'
    cam = bpy.data.objects.new("cam", cd)
    sc.collection.objects.link(cam)
    sc.camera = cam
    _stage.update(ground=g, sun=sun, cam=cam)
    return _stage


def aim_camera(target, ortho, pitch=35.264, yaw=45.0, dist=30.0):
    cam = _stage["cam"]
    cam.data.ortho_scale = ortho
    cam.data.clip_end = 200
    p, y = math.radians(pitch), math.radians(yaw)
    # Godot camera sits at target + (d, h, d) (x, y-up, z). Blender: x = x, y = -z.
    d = Vector((math.sin(y) * math.cos(p), -math.cos(y) * math.cos(p), math.sin(p)))
    cam.location = Vector(target) + d * dist
    cam.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()


def render(path, res=(960, 540), ortho=6.0, target=(0, 0, 0.9), pitch=35.264):
    preview_stage()
    sc = bpy.context.scene
    aim_camera(target, ortho, pitch=pitch)
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.resolution_percentage = 100
    sc.render.filepath = path
    sc.render.image_settings.file_format = 'PNG'
    os.makedirs(os.path.dirname(path), exist_ok=True)
    bpy.ops.render.render(write_still=True)
    print("RENDER", path)


def lineup(arm, baker, shots, spacing=1.6):
    """Duplicate the posed model along X, one per (action, frame, yaw_deg). Returns the dupes."""
    made = []
    kids = [c for c in arm.children if c.type == 'MESH']
    dg = bpy.context.evaluated_depsgraph_get()
    n = len(shots)
    for i, (act, fr, yaw) in enumerate(shots):
        baker.show(act, fr)
        bpy.context.view_layer.update()
        dg = bpy.context.evaluated_depsgraph_get()
        for k in kids:
            if k.hide_render:
                continue
            ev = k.evaluated_get(dg)
            me = bpy.data.meshes.new_from_object(ev, preserve_all_data_layers=True, depsgraph=dg)
            o = bpy.data.objects.new("lu_%d_%s" % (i, k.name), me)
            bpy.context.scene.collection.objects.link(o)
            # lay the row out along the screen's horizontal (x - y diagonal in Blender for yaw 45)
            s = (i - (n - 1) / 2) * spacing
            o.matrix_world = Matrix.Translation((s * 0.7071, s * 0.7071, 0)) @ Matrix.Rotation(math.radians(yaw), 4, 'Z')
            made.append(o)
    for k in kids:
        k.hide_render = True
        k["_lu_hidden"] = 1
    return made


def clear_lineup(arm, made):
    for o in made:
        bpy.data.objects.remove(o, do_unlink=True)
    for c in arm.children:
        if c.get("_lu_hidden"):
            c.hide_render = False
            del c["_lu_hidden"]


def finalize(arm, pieces, name, tex=1024, bake=True):
    """Join all mesh pieces, bake the PBR atlas, split into region objects and skin them."""
    pieces = [p for p in pieces if p is not None]
    for p in pieces:
        for m in list(p.modifiers):
            p.modifiers.remove(m)
        ca = p.data.color_attributes.get("Col")
        if ca:
            p.data.color_attributes.active_color = ca
        if "reg" not in p.data.attributes:
            p.data.attributes.new("reg", 'INT', 'FACE')
    ob = join(pieces, name)
    if bake:
        bake_unit(ob, name, tex)
    parts = split_regions(ob, arm)
    arm.name = name
    return [arm] + list(parts.values())
