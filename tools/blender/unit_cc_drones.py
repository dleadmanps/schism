# Concord aircraft: cc_kamikaze (FPV quad with a strapped warhead), cc_recon_drone (sensor quad),
# cc_strike_drone (fixed-wing pusher with missiles). Model origin = airframe centre.
#   blender -b --python tools/blender/unit_cc_drones.py -- [kamikaze recon strike] [--preview] [--nobake]
import sys, os, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bpy
from mathutils import Vector, Matrix, Quaternion
import unit_lib as L
from unit_lib import MB, lin, rot_to, rx, ry, rz, ramp

TAU = math.tau
WHITE, GREY, DARK, BLACK = "#c4c8cc", "#8d9399", "#2b2e33", "#141516"
ORANGE, CYAN, STEEL, RED = "#d2621a", "#39d9ff", "#7d8288", "#ff3b28"


def quad_rig(name, motors, extra=()):
    bones = [("Root", None, (0, 0, 0), (0, 0.05, 0)), ("body", "Root", (0, 0, 0), (0, -0.1, 0))]
    for i, mpos in enumerate(motors):
        bones.append(("rotor_%d" % (i + 1), "body", tuple(mpos), (mpos[0], mpos[1], mpos[2] + 0.05)))
    bones += list(extra)
    return L.make_armature(name, bones)


def prop(m, i, c, radius, blades=2, color=BLACK, chord=0.085):
    b = "rotor_%d" % (i + 1)
    m.cyl(radius * 0.11, radius * 0.10, at=c, segs=8, color=STEEL, mat="metal", bone=b)
    for k in range(blades):
        a = TAU * k / blades + i * 0.7
        d = Vector((math.cos(a), math.sin(a), 0))
        rot = Matrix.Rotation(a, 4, 'Z') @ Matrix.Rotation(math.radians(14), 4, 'X')
        m.box((radius * 0.92, radius * chord * 2, radius * 0.02), at=c + d * radius * 0.5, rot=rot, color=color, mat="plastic", bone=b, taper=None)
    # motion blur disc (rides with the body, not the rotor)
    m.cyl(radius, 0.002, at=c + Vector((0, 0, radius * 0.02)), segs=18, color="#9aa0a6", mat="blur", bone="body")


def build_kamikaze(m):
    m.set(bone="body", reg="core", mat="plastic", color=BLACK)
    R = 0.27
    motors = []
    for sx, sy, ang in ((1, -1, 52), (-1, -1, 52), (-1, 1, 48), (1, 1, 48)):
        a = math.radians(ang)
        motors.append(Vector((sx * math.sin(a) * R, sy * math.cos(a) * R, 0.012)))
    # carbon frame: two plates on standoffs, four arms
    m.box((0.12, 0.25, 0.005), at=(0, 0, 0.0), color=BLACK, bevel=0.002)
    m.box((0.10, 0.20, 0.005), at=(0, 0, 0.034), color=BLACK, bevel=0.002)
    for sx in (1, -1):
        for sy in (-0.09, 0.0, 0.09):
            m.tube((sx * 0.04, sy, 0.0), (sx * 0.04, sy, 0.034), 0.004, segs=5, color=ORANGE, mat="metal")
    for mp in motors:
        d = Vector((mp.x, mp.y, 0))
        ln = d.length
        ang = math.atan2(d.y, d.x)
        m.box((ln, 0.028, 0.008), at=(mp.x / 2, mp.y / 2, 0.0), rot=Matrix.Rotation(ang, 4, 'Z'), color=BLACK, bevel=0.002)
        m.cyl(0.022, 0.026, at=mp + Vector((0, 0, 0.012)), segs=10, color=DARK, mat="metal")
        m.cyl(0.023, 0.006, at=mp + Vector((0, 0, 0.004)), segs=10, color=CYAN, mat="paint")
        m.tube(mp + Vector((0, 0, -0.004)), mp + Vector((0, 0, -0.05)), 0.006, segs=5, color=DARK)   # landing leg
    # flight stack, battery, camera, antennas
    m.box((0.04, 0.04, 0.02), at=(0, 0.02, 0.015), color="#1f4d2a", mat="plastic")
    m.box((0.05, 0.15, 0.04), at=(0, 0.01, 0.058), color=DARK, mat="plastic", bevel=0.006)                    # battery
    m.box((0.052, 0.04, 0.042), at=(0, 0.0, 0.058), color=ORANGE, mat="paint")
    for y in (-0.045, 0.06):
        m.box((0.058, 0.018, 0.052), at=(0, y, 0.05), color="#3a3a36", mat="cloth")                          # straps
    cam_rot = Matrix.Rotation(math.radians(-25), 4, 'X')
    m.box((0.032, 0.03, 0.032), at=(0, -0.125, 0.03), rot=cam_rot, color=DARK, mat="plastic", bevel=0.004)
    m.cyl(0.011, 0.012, at=(0, -0.145, 0.037), axis=(0, 1, -0.45), segs=8, color="#101820", mat="lens")
    for sx in (1, -1):
        m.box((0.004, 0.035, 0.045), at=(sx * 0.02, -0.122, 0.03), color=BLACK)                              # camera cage
        m.tube((sx * 0.03, 0.12, 0.034), (sx * 0.075, 0.20, 0.11), 0.0025, segs=4, color=BLACK, mat="rubber")  # antennas
        m.cyl(0.006, 0.02, at=(sx * 0.075, 0.20, 0.115), segs=5, color=BLACK, mat="rubber")
    m.tube((0, 0.11, 0.034), (0, 0.13, 0.10), 0.003, segs=4, color=BLACK, mat="rubber")
    m.cyl(0.016, 0.014, at=(0, 0.13, 0.105), segs=8, color=WHITE, mat="plastic")                             # video antenna
    m.box((0.01, 0.006, 0.006), at=(0, 0.125, 0.02), color=RED, mat="glow")                                  # tail LED
    # warhead slung underneath, nose forward, with stand-off fuse wires
    wz = -0.055
    m.tube((0, 0.10, wz), (0, -0.10, wz), 0.042, segs=12, color="#5f6648", mat="paint")
    m.lathe([(0.042, 0.0), (0.046, 0.01), (0.046, 0.03), (0.034, 0.09), (0.012, 0.15), (0.0, 0.16)], at=(0, -0.10, wz), axis=(0, -1, 0), segs=12, color="#5f6648", mat="paint")
    m.tube((0, 0.10, wz), (0, 0.16, wz), 0.02, segs=8, color=DARK, mat="metal")
    m.tube((0, -0.05, wz), (0, -0.065, wz), 0.0435, segs=12, color="#c9b23a", mat="paint")                   # hazard band
    for y in (-0.02, 0.07):
        m.lathe([(0.044, -0.008), (0.047, -0.008), (0.047, 0.008), (0.044, 0.008)], at=(0, y, wz), axis=(0, 1, 0), segs=12, color="#d8d8d0", mat="plastic")  # zip ties
        for sx in (1, -1):
            m.box((0.004, 0.012, 0.06), at=(sx * 0.044, y, wz + 0.03), color="#d8d8d0", mat="plastic")
    for sx in (1, -1):
        m.tube((sx * 0.02, -0.20, wz), (sx * 0.035, -0.33, wz + 0.01), 0.002, segs=4, color="#b87333", mat="metal")
    for i, mp in enumerate(motors):
        prop(m, i, mp + Vector((0, 0, 0.03)), 0.125)
    return motors


def build_recon(m):
    m.set(bone="body", reg="core", mat="panel", color=WHITE)
    R = 0.46
    motors = [Vector((math.sin(math.radians(a)) * R, -math.cos(math.radians(a)) * R, 0.05)) for a in (45, 135, 225, 315)]
    m.sphere(0.16, at=(0, 0, 0.02), scale=(1.0, 1.35, 0.5), segs=14, rings=8, color=WHITE)                    # fuselage pod
    m.box((0.18, 0.26, 0.05), at=(0, 0.02, 0.085), color=GREY, bevel=0.02)                                   # top hatch
    m.box((0.10, 0.06, 0.012), at=(0, -0.10, 0.10), color=ORANGE, mat="paint")
    m.sphere(0.05, at=(0, 0.14, 0.12), scale=(1, 1, 0.6), segs=8, rings=5, color=DARK, mat="plastic")        # sat dome
    for mp in motors:
        d = Vector((mp.x, mp.y, 0)).normalized()
        m.tube(d * 0.10 + Vector((0, 0, 0.03)), mp + Vector((0, 0, -0.01)), 0.018, r2=0.013, segs=8, color=DARK, mat="plastic")
        m.cyl(0.034, 0.04, at=mp + Vector((0, 0, 0.0)), segs=10, color=GREY)
        m.lathe([(0.19, -0.012), (0.205, -0.012), (0.205, 0.014), (0.19, 0.014)], at=mp + Vector((0, 0, 0.035)), segs=16, color=WHITE)   # prop guard ring
        m.box((0.012, 0.006, 0.006), at=mp + d * 0.205 + Vector((0, 0, 0.035)), color=CYAN if mp.y < 0 else RED, mat="glow")
    # gimbal sensor ball
    m.tube((0, -0.06, -0.05), (0, -0.06, -0.10), 0.02, segs=8, color=DARK, mat="paint")
    m.sphere(0.075, at=(0, -0.06, -0.15), segs=12, rings=8, color=DARK, mat="paint")
    m.cyl(0.035, 0.02, at=(0, -0.125, -0.16), axis=(0, 1, 0.15), segs=10, color="#0c1c2c", mat="lens")
    m.cyl(0.014, 0.02, at=(0.045, -0.115, -0.13), axis=(0, 1, 0.15), segs=8, color="#2c0c0c", mat="lens")
    for sx in (1, -1):
        m.tube((sx * 0.11, -0.12, -0.03), (sx * 0.14, -0.16, -0.21), 0.008, segs=5, color=DARK, mat="plastic")   # skids
        m.tube((sx * 0.11, 0.14, -0.03), (sx * 0.14, 0.18, -0.21), 0.008, segs=5, color=DARK, mat="plastic")
        m.tube((sx * 0.14, -0.22, -0.21), (sx * 0.14, 0.24, -0.21), 0.009, segs=5, color=DARK, mat="plastic")
        m.tube((sx * 0.06, 0.20, 0.06), (sx * 0.10, 0.30, 0.22), 0.004, segs=4, color=BLACK, mat="rubber")
    for i, mp in enumerate(motors):
        prop(m, i, mp + Vector((0, 0, 0.04)), 0.18, blades=3, color=DARK)
    return motors


def build_strike(m):
    """Fixed-wing UCAV, about 3.6 m span: bulbous sensor nose, long straight wing, V tail, pusher prop."""
    m.set(bone="body", reg="core", mat="panel", color=GREY)
    # fuselage along Y (nose = -Y)
    prof = [(0.0, -1.55), (0.10, -1.45), (0.19, -1.15), (0.21, -0.7), (0.17, -0.2), (0.15, 0.6), (0.13, 1.05), (0.09, 1.25), (0.0, 1.28)]
    m.lathe([(r, -y) for r, y in prof], at=(0, 0, 0), axis=(0, -1, 0), segs=14, color=GREY, scale=(1.0, 1.0, 1.0))
    m.sphere(0.2, at=(0, -1.0, 0.07), scale=(0.85, 2.0, 0.7), segs=12, rings=7, color=WHITE)                  # satcom hump
    m.sphere(0.09, at=(0, -1.15, -0.2), segs=10, rings=6, color=DARK, mat="paint")                           # sensor turret
    m.cyl(0.04, 0.02, at=(0, -1.225, -0.22), axis=(0, 1, 0.2), segs=8, color="#0c1c2c", mat="lens")
    # wing
    for sx in (1, -1):
        pts = [(0.0, -0.22), (0.0, 0.20), (1.8, 0.10), (1.8, -0.10)]
        top = [Vector((sx * x, y, 0.03 + 0.05 * x / 1.8)) for x, y in pts]
        bot = [Vector((sx * x, y, -0.005 + 0.05 * x / 1.8)) for x, y in pts]
        m.poly(top if sx > 0 else list(reversed(top)), color=GREY)
        m.poly(list(reversed(bot)) if sx > 0 else bot, color=WHITE)
        m.poly([top[0], bot[0], bot[3], top[3]], color=GREY)
        m.poly([top[1], top[2], bot[2], bot[1]], color=GREY)
        m.box((0.04, 0.22, 0.06), at=(sx * 1.8, 0.0, 0.09), color=ORANGE if sx > 0 else GREY, mat="paint", bevel=0.01)   # wingtip
        m.box((0.012, 0.012, 0.012), at=(sx * 1.82, -0.06, 0.09), color=CYAN if sx > 0 else RED, mat="glow")
        # V tail
        a = Vector((sx * 0.08, 1.0, 0.08))
        b = Vector((sx * 0.62, 1.25, 0.60))
        m.poly([a + Vector((0, -0.2, 0)), a + Vector((0, 0.16, 0)), b + Vector((0, 0.08, 0)), b + Vector((0, -0.1, 0))], color=GREY)
        # pylons and missiles
        for px in (0.7, 1.15):
            m.box((0.03, 0.22, 0.07), at=(sx * px, 0.0, -0.035 + 0.05 * px / 1.8), color=DARK, mat="paint")
            mz = -0.11 + 0.05 * px / 1.8
            m.tube((sx * px, 0.28, mz), (sx * px, -0.30, mz), 0.035, segs=8, color=WHITE)
            m.lathe([(0.035, 0), (0.025, 0.08), (0.0, 0.13)], at=(sx * px, -0.30, mz), axis=(0, -1, 0), segs=8, color=DARK, mat="paint")
            for fa in range(4):
                d = Vector((math.cos(fa * TAU / 4 + 0.78), 0, math.sin(fa * TAU / 4 + 0.78)))
                c = Vector((sx * px, 0.24, mz))
                m.poly([c + d * 0.035 + Vector((0, -0.07, 0)), c + d * 0.035 + Vector((0, 0.04, 0)), c + d * 0.09 + Vector((0, 0.04, 0)), c + d * 0.09 + Vector((0, -0.02, 0))], color=ORANGE, mat="paint")
    # landing gear stubs, intake, exhaust
    m.box((0.14, 0.3, 0.08), at=(0, 0.3, 0.17), color=DARK, mat="paint", bevel=0.02)
    m.cyl(0.06, 0.1, at=(0, 1.2, 0.0), axis=(0, 1, 0), segs=10, color=DARK, mat="metal")
    hub = Vector((0, 1.31, 0.0))
    b = "rotor_1"
    m.lathe([(0.05, 0.0), (0.035, 0.05), (0.0, 0.08)], at=hub, axis=(0, 1, 0), segs=8, color=DARK, mat="paint", bone=b)
    for k in range(3):
        a = TAU * k / 3
        d = Vector((math.cos(a), 0, math.sin(a)))
        rot = Matrix.Rotation(-a, 4, 'Y') @ Matrix.Rotation(math.radians(25), 4, 'X')
        m.box((0.42, 0.012, 0.07), at=hub + d * 0.24 + Vector((0, 0.02, 0)), rot=rot, color=BLACK, mat="plastic", bone=b)
    m.cyl(0.45, 0.002, at=hub + Vector((0, 0.03, 0)), axis=(0, 1, 0), segs=18, color="#9aa0a6", mat="blur", bone="body")
    return [hub]


def animate(baker, kind):
    rig = baker.rig
    rot_bones = [b for b in rig.order if b.startswith("rotor_")]
    axis = Vector((0, 1, 0)) if kind == "strike" else Vector((0, 0, 1))

    def spin(p, t, frames, per_frame=120.0):
        f = t * frames
        for i, b in enumerate(rot_bones):
            sgn = 1 if i % 2 == 0 else -1
            p.rot(b, Quaternion(axis, math.radians(per_frame * f * sgn + i * 40)))

    def mk(pitch, bob, wob, frames, shake=0.0):
        def fn(p, t):
            ph = TAU * t
            z = bob * math.sin(ph)
            sh = shake * math.sin(ph * 5)
            p.move("body", Vector((bob * 0.4 * math.sin(ph * 2 + 1), 0, z)))
            p.rot("body", rz(wob * 0.6 * math.sin(ph + 2) + sh * 3) @ ry(wob * math.sin(ph * 2) + sh * 6) @ rx(pitch + wob * 0.8 * math.cos(ph)))
            spin(p, t, frames)
        return fn

    def death(p, t):
        fall = t * t
        p.move("body", Vector((0.3 * t, -0.6 * t, -3.3 * fall if kind != "strike" else -1.0 * fall)))
        p.rot("body", rz(300 * t) @ ry(220 * t) @ rx(40 * t) if kind != "strike" else ry(140 * t) @ rx(35 * t))
        spin(p, t, 24, per_frame=60.0 * (1 - t))

    if kind == "strike":
        baker.bake("idle", mk(0, 0.05, 1.5, 60), 2.0, loop=True)
        baker.bake("move", mk(2, 0.04, 2.0, 60), 2.0, loop=True)
        baker.bake("fire", mk(3, 0.03, 1.0, 30, shake=0.25), 1.0, loop=True)
        baker.bake("death", death, 1.2)
    else:
        baker.bake("idle", mk(0, 0.045, 3.0, 60), 2.0, loop=True)
        baker.bake("move", mk(20, 0.03, 2.5, 30), 1.0, loop=True)
        if kind == "kamikaze":
            baker.bake("dive", mk(58, 0.015, 2.0, 15, shake=0.5), 0.5, loop=True)
        else:
            baker.bake("fire", mk(6, 0.03, 2.0, 30, shake=0.3), 1.0, loop=True)
        baker.bake("death", death, 0.8)


def build(kind, bake=True, preview=False):
    L.reset()
    name = {"kamikaze": "cc_kamikaze", "recon": "cc_recon_drone", "strike": "cc_strike_drone"}[kind]
    m = MB(name)
    # build once to learn motor positions, then the rig, then rebuild geometry on real bones
    fn = {"kamikaze": build_kamikaze, "recon": build_recon, "strike": build_strike}[kind]
    motors = fn(m)
    arm = quad_rig(name, [tuple(v) for v in motors], extra=[("muzzle", "body", (0, -0.2 if kind != "strike" else -1.5, -0.05), (0, -0.3 if kind != "strike" else -1.6, -0.05))])
    ob = m.finish(sharp_deg=32)
    objs = L.finalize(arm, [ob], name, tex=1024, bake=bake)
    baker = L.Baker(arm, loc_bones=("Root", "body"))
    animate(baker, kind)
    L.export_glb(os.path.join(L.OUT, name + ".glb"), objs)
    if preview:
        L.preview_stage()
        arm.location.z = 1.2
        acts = [a[0] for a in baker.actions]
        shots = [(a, 3, y) for a, y in zip(acts + acts, (0, 0, 0, 0, 120, 240, 60, 300))][:8]
        sp = 4.2 if kind == "strike" else (1.6 if kind == "recon" else 1.1)
        made = L.lineup(arm, baker, shots, spacing=sp)
        for o in made:
            o.location.z += 1.2
        L.render(os.path.join(L.PREVIEW, name + "_game.png"), res=(1920, 420), ortho=sp * 9, target=(0, 0, 0.8))
        L.render(os.path.join(L.PREVIEW, name + "_close.png"), res=(1920, 900), ortho=sp * 3.2, target=(-sp * 1.9, -sp * 1.9, 1.0))
        L.clear_lineup(arm, made)


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    kinds = [a for a in args if not a.startswith("--")] or ["kamikaze", "recon", "strike"]
    for kd in kinds:
        build(kd, bake="--nobake" not in args, preview="--preview" in args)
