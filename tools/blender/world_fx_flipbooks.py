"""Mantaflow fire/smoke simulations rendered from the fixed isometric game camera into sprite-sheet flipbooks.
Run: tools/blender/world_blender.sh tools/blender/world_fx_flipbooks.py -- [explosion|dirt|puff|fire|all] [res]
Output: assets/fx/flip/<name>.png (8x8 or 8x4 frames, straight alpha). Lit by the game sun, so the sheets sit
correctly in the scene when billboarded toward the fixed camera."""
import bpy, sys, os, math, random
import numpy as np
from mathutils import Vector

argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
WHICH = argv[0] if argv else 'all'
RES = int(argv[1]) if len(argv) > 1 else 112
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..')
OUT = os.path.join(ROOT, 'assets', 'fx', 'flip')
TMP = os.environ.get('FX_TMP', '/tmp/schism_fx')
os.makedirs(OUT, exist_ok=True); os.makedirs(TMP, exist_ok=True)
PITCH = math.radians(35.264)
FLAME_GAIN = 2.6
K = 0.2   # Mantaflow moves in grid-relative units: simulate a scaled-down scene so motion is energetic

def setup(name, frames, px, view, ground_frac):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.frame_start = 1; sc.frame_end = frames
    sc.render.engine = 'CYCLES'
    try:
        prefs = bpy.context.preferences.addons['cycles'].preferences
        for t in ('OPTIX', 'CUDA'):
            try:
                prefs.compute_device_type = t
                prefs.get_devices()
                for d in prefs.devices: d.use = True
                sc.cycles.device = 'GPU'
                break
            except Exception:
                pass
    except Exception as e:
        print('gpu setup failed', e)
    sc.cycles.samples = 40
    sc.cycles.use_denoising = False
    sc.cycles.volume_step_rate = 1.0
    sc.cycles.volume_bounces = 1
    sc.cycles.max_bounces = 3
    sc.render.film_transparent = True
    sc.render.resolution_x = px; sc.render.resolution_y = px
    sc.render.image_settings.file_format = 'PNG'
    sc.render.image_settings.color_mode = 'RGBA'
    sc.view_settings.view_transform = 'Standard'
    # camera: Godot camera sits at +X,+Z looking down 35.264 deg; Godot (x,y,z) = Blender (x,z,-y)
    cam_d = bpy.data.cameras.new('cam'); cam_d.type = 'ORTHO'; cam_d.ortho_scale = view * K
    cam = bpy.data.objects.new('cam', cam_d); sc.collection.objects.link(cam); sc.camera = cam
    fwd = Vector((-math.cos(PITCH) * math.sqrt(0.5), math.cos(PITCH) * math.sqrt(0.5), -math.sin(PITCH)))
    up_s = Vector((-math.sin(PITCH) * math.sqrt(0.5), math.sin(PITCH) * math.sqrt(0.5), math.cos(PITCH)))
    # put the ground origin at ground_frac from the bottom of the frame
    target = up_s * (view * K * (0.5 - ground_frac))
    cam.location = target - fwd * 60.0
    cam.rotation_euler = fwd.to_track_quat('-Z', 'Y').to_euler()
    cam_d.clip_end = 200
    sun_d = bpy.data.lights.new('sun', 'SUN'); sun_d.energy = 5.0; sun_d.angle = math.radians(2)
    sun_d.color = (1.0, 0.93, 0.8)
    sun = bpy.data.objects.new('sun', sun_d); sc.collection.objects.link(sun)
    ldir = Vector((1.0, 0.38, -0.62)).normalized()
    sun.rotation_euler = ldir.to_track_quat('-Z', 'Y').to_euler()
    w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
    bg = next(n for n in w.node_tree.nodes if n.type == 'BACKGROUND')
    bg.inputs[0].default_value = (0.55, 0.65, 0.9, 1); bg.inputs[1].default_value = 1.1
    return sc

def domain(sc, size, centre, res, dissolve, name, smoke_col, density, fire=True, vort=0.25):
    bpy.ops.mesh.primitive_cube_add(size=1, location=[c * K for c in centre])
    dom = bpy.context.active_object; dom.scale = [c * K for c in size]; dom.name = 'domain'
    bpy.ops.object.transform_apply(scale=True)
    m = dom.modifiers.new('Fluid', 'FLUID'); m.fluid_type = 'DOMAIN'
    s = m.domain_settings
    s.domain_type = 'GAS'; s.resolution_max = res
    s.use_adaptive_domain = True
    s.vorticity = vort
    s.use_dissolve_smoke = dissolve > 0
    if dissolve > 0:
        s.dissolve_speed = dissolve; s.use_dissolve_smoke_log = False
    s.cache_type = 'ALL'
    s.cache_directory = os.path.join(TMP, 'cache_' + name)
    s.cache_frame_start = 1; s.cache_frame_end = sc.frame_end
    s.use_noise = False
    for attr, v in (('burning_rate', 0.9), ('flame_smoke', 1.4), ('flame_vorticity', 0.6), ('flame_max_temp', 2.2), ('flame_ignition', 1.2)):
        try: setattr(s, attr, v)
        except Exception: pass
    # volume material
    mat = bpy.data.materials.new('vol'); mat.use_nodes = True
    nt = mat.node_tree
    for n in list(nt.nodes): nt.nodes.remove(n)
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    pv = nt.nodes.new('ShaderNodeVolumePrincipled')
    pv.inputs['Color'].default_value = (*smoke_col, 1)
    pv.inputs['Density'].default_value = density / K
    pv.inputs['Blackbody Intensity'].default_value = 0.0
    if fire:
        at = nt.nodes.new('ShaderNodeAttribute'); at.attribute_name = 'flame'
        ramp = nt.nodes.new('ShaderNodeValToRGB')
        e = ramp.color_ramp.elements
        e[0].position = 0.0; e[0].color = (0, 0, 0, 1)
        e[1].position = 1.0; e[1].color = (1.0, 0.80, 0.36, 1)
        a = ramp.color_ramp.elements.new(0.15); a.color = (0.30, 0.02, 0.0, 1)
        b = ramp.color_ramp.elements.new(0.5); b.color = (0.95, 0.24, 0.02, 1)
        mul = nt.nodes.new('ShaderNodeMath'); mul.operation = 'MULTIPLY'; mul.inputs[1].default_value = FLAME_GAIN / K
        nt.links.new(at.outputs['Fac'], ramp.inputs['Fac'])
        nt.links.new(at.outputs['Fac'], mul.inputs[0])
        nt.links.new(ramp.outputs['Color'], pv.inputs['Emission Color'])
        nt.links.new(mul.outputs[0], pv.inputs['Emission Strength'])
    nt.links.new(pv.outputs['Volume'], out.inputs['Volume'])
    dom.data.materials.append(mat)
    return dom, s

def emitter(loc, radius, kind, on, sc, vel_n=0.0, vel=(0, 0, 0), fuel=1.0, temp=1.5, dens=1.0, path=None, sub=0):
    bpy.ops.mesh.primitive_ico_sphere_add(radius=radius * K, subdivisions=2, location=[c * K for c in loc])
    ob = bpy.context.active_object
    m = ob.modifiers.new('Fluid', 'FLUID'); m.fluid_type = 'FLOW'
    f = m.flow_settings
    f.flow_type = kind; f.flow_behavior = 'INFLOW'
    f.fuel_amount = fuel; f.temperature = temp; f.density = dens
    f.subframes = sub
    if vel_n or any(vel):
        f.use_initial_velocity = True; f.velocity_normal = vel_n; f.velocity_coord = vel
    f.use_inflow = False; f.keyframe_insert('use_inflow', frame=max(1, on[0] - 1) if on[0] > 1 else 0)
    f.use_inflow = True; f.keyframe_insert('use_inflow', frame=on[0])
    f.use_inflow = True; f.keyframe_insert('use_inflow', frame=on[1])
    f.use_inflow = False; f.keyframe_insert('use_inflow', frame=on[1] + 1)
    if path:
        for fr, p in path:
            ob.location = [c * K for c in p]; ob.keyframe_insert('location', frame=fr)
    ob.hide_render = True
    return ob

def render_sheet(sc, name, frames, cols, px, skip=0, step=1):
    rows = int(math.ceil(frames / cols))
    dom = bpy.data.objects['domain']
    import shutil
    shutil.rmtree(dom.modifiers['Fluid'].domain_settings.cache_directory, ignore_errors=True)
    bpy.context.view_layer.objects.active = dom
    with bpy.context.temp_override(object=dom, active_object=dom, selected_objects=[dom]):
        print('bake', bpy.ops.fluid.bake_all(), flush=True)
    sheet = np.zeros((rows * px, cols * px, 4), dtype=np.float32)
    idx = 0
    last = skip + frames * step
    for fr in range(1, last + 1):
        sc.frame_set(fr)
        if fr <= skip or (fr - skip - 1) % step != 0:
            continue
        path = os.path.join(TMP, '%s_%03d.png' % (name, idx))
        sc.render.filepath = path
        bpy.ops.render.render(write_still=True)
        img = bpy.data.images.load(path)
        a = np.array(img.pixels[:], dtype=np.float32).reshape(px, px, 4)
        bpy.data.images.remove(img)
        r = idx // cols; c = idx % cols
        y0 = (rows - 1 - r) * px             # bpy pixel rows start at the bottom
        sheet[y0:y0 + px, c * px:(c + 1) * px, :] = a
        idx += 1
        print('frame', name, idx, '/', frames, flush=True)
    out = bpy.data.images.new(name, cols * px, rows * px, alpha=True)
    out.pixels = sheet.ravel()
    out.filepath_raw = os.path.join(OUT, name + '.png'); out.file_format = 'PNG'
    out.save()
    print('saved', name)

def streamers(n, seed, sp, el, rad, sc, frames, fuel_every=0, drag=0.9, dens=1.4, base=0.4):
    """Smoking clods thrown on ballistic arcs: the fingers of a shell burst."""
    rng = random.Random(seed)
    for i in range(n):
        az = i * 2.399 + rng.uniform(-0.3, 0.3); e = rng.uniform(*el)
        v0 = Vector((math.cos(az) * math.cos(e), math.sin(az) * math.cos(e), math.sin(e))) * rng.uniform(*sp)
        path = []
        for fr in range(1, frames + 1):
            t = (fr - 1) / 24.0
            p = Vector((0, 0, base)) + v0 * t * (1.0 - drag * t * 0.5) + Vector((0, 0, -4.9 * t * t))
            path.append((fr, (p.x, p.y, max(0.1, p.z))))
        burning = fuel_every and i % fuel_every == 0
        emitter((0, 0, base), rng.uniform(*rad), 'BOTH' if burning else 'SMOKE', (1, rng.randint(int(frames * 0.6), frames)), sc,
                temp=0.6, dens=dens, fuel=0.9, path=path, sub=4)

def explosion():
    """17 m wide view: broad low fireball, burning streamers, then a black column that keeps billowing."""
    global K
    K = 0.3
    px = 320; frames = 64
    sc = setup('explosion', 72, px, 17.0, 0.17)
    dom, s = domain(sc, (15, 15, 13.5), (0, 0, 6.6), RES, 150, 'explosion', (0.10, 0.09, 0.08), 7.0, vort=0.55)
    s.burning_rate = 0.55; s.flame_smoke = 1.6; s.flame_vorticity = 0.9
    emitter((0, 0, 0.8), 1.7, 'BOTH', (1, 6), sc, vel_n=10.0, vel=(0, 0, 4.0), fuel=2.4, temp=2.2, dens=1.0)
    rng = random.Random(5)
    for i in range(6):
        a = i * math.tau / 6 + rng.uniform(-.35, .35)
        o = (math.cos(a) * 1.5, math.sin(a) * 1.5, rng.uniform(0.4, 0.9))
        emitter(o, rng.uniform(0.6, 0.95), 'BOTH', (1 + i % 3, 7 + i % 4), sc, vel_n=7.0,
                vel=(math.cos(a) * rng.uniform(4, 6), math.sin(a) * rng.uniform(4, 6), rng.uniform(2.0, 6.0)), fuel=2.0, temp=1.8, dens=1.0)
    emitter((0, 0, 0.5), 1.3, 'BOTH', (8, 26), sc, vel_n=1.5, vel=(0, 0, 3.0), fuel=0.9, temp=1.6, dens=1.2)   # keeps burning at the base
    emitter((0, 0, 0.3), 1.9, 'SMOKE', (4, 34), sc, vel_n=2.0, vel=(0, 0, 1.5), temp=0.8, dens=1.0)
    streamers(12, 3, (12.0, 20.0), (0.45, 1.25), (0.2, 0.34), sc, 20, fuel_every=2)
    render_sheet(sc, 'explosion', frames, 8, px, skip=1)

def dirt():
    """Shell burst in soil: a crown of ballistic dirt fingers falling back. Neutral colour, tinted in game."""
    global K
    K = 0.3
    px = 256; frames = 48
    sc = setup('dirt', frames + 1, px, 12.0, 0.2)
    dom, s = domain(sc, (13, 13, 11.5), (0, 0, 5.6), RES, 60, 'dirt', (0.66, 0.58, 0.48), 9.0, fire=False, vort=0.3)
    s.alpha = 0.2; s.beta = 0.0
    streamers(30, 9, (9.0, 21.0), (0.6, 1.45), (0.17, 0.34), sc, 26, drag=0.7, dens=1.6)
    emitter((0, 0, 0.3), 1.2, 'SMOKE', (1, 5), sc, vel_n=6.0, vel=(0, 0, 5.0), temp=0.0, dens=1.2)
    render_sheet(sc, 'dirt', frames, 8, px, skip=1)

def puff():
    global K
    K = 0.42
    px = 256; frames = 64
    sc = setup('puff', 72, px, 8.4, 0.16)
    dom, s = domain(sc, (8.4, 8.4, 9.0), (0, 0, 4.35), max(80, RES - 32), 420, 'puff', (0.62, 0.62, 0.62), 8.0, fire=False, vort=0.8)
    rng = random.Random(8)
    for i in range(8):
        a = i * 0.9
        emitter((math.cos(a) * 0.6, math.sin(a) * 0.6, 0.5 + rng.uniform(0, 0.7)), rng.uniform(0.45, 0.8), 'SMOKE', (1 + i % 3, 6 + i % 5), sc,
                vel_n=2.6, vel=(math.cos(a) * 1.3, math.sin(a) * 1.3, rng.uniform(0.6, 1.9)), temp=0.35, dens=1.1)
    render_sheet(sc, 'puff', frames, 8, px, skip=7)

def fire():
    global K
    K = 0.5
    px = 256; frames = 32
    sc = setup('fire', 80, px, 4.2, 0.1)
    dom, s = domain(sc, (4.5, 4.5, 6.0), (0, 0, 2.9), max(64, RES - 32), 9, 'fire', (0.05, 0.05, 0.05), 5.0, vort=0.5)
    emitter((0, 0, 0.25), 0.6, 'BOTH', (1, 80), sc, fuel=1.2, temp=1.6, vel=(0, 0, 0.6), dens=0.5)
    emitter((0.35, 0.2, 0.2), 0.32, 'BOTH', (1, 80), sc, fuel=1.0, temp=1.4, dens=0.4)
    render_sheet(sc, 'fire', frames, 8, px, skip=26, step=1)

if WHICH in ('explosion', 'all'): explosion()
if WHICH in ('dirt', 'all'): dirt()
if WHICH in ('puff', 'all'): puff()
if WHICH in ('fire', 'all'): fire()
