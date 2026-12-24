# cc_sentinel: Concord armoured four-legged walker with a turreted laser (original design).
#   blender -b --python tools/blender/unit_cc_sentinel.py -- [--preview] [--nobake]
import sys, os, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bpy
from mathutils import Vector, Matrix, Quaternion
import unit_lib as L
from unit_lib import MB, rot_to, rx, ry, rz, ramp, lerp, smooth
from unit_cc_android import seg_box

TAU = math.tau
WHITE, GREY, DARK, BLACK = "#c4c8cc", "#8d9399", "#2b2e33", "#16181b"
ORANGE, CYAN, STEEL, RED = "#d2621a", "#39d9ff", "#7d8288", "#ff3b28"

BODY_Z = 1.05
LEGS = []   # (name, hip, knee, foot)
for i, (sx, sy) in enumerate(((1, -1), (-1, -1), (-1, 1), (1, 1))):
    hip = Vector((0.50 * sx, 0.72 * sy, BODY_Z + 0.02))
    knee = Vector((1.02 * sx, 0.98 * sy, BODY_Z + 0.42))
    foot = Vector((1.22 * sx, 1.18 * sy, 0.06))
    LEGS.append(("leg%d" % (i + 1), hip, knee, foot, sx, sy))
TUR = Vector((0, -0.10, BODY_Z + 0.36))
GUN = Vector((0, -0.42, BODY_Z + 0.50))
MUZ = Vector((0, -1.72, BODY_Z + 0.50))


def bones():
    out = [("Root", None, (0, 0, 0), (0, 0.1, 0)), ("body", "Root", (0, 0, BODY_Z), (0, -0.3, BODY_Z)),
           ("turret", "body", tuple(TUR), tuple(TUR + Vector((0, 0, 0.2)))), ("gun", "turret", tuple(GUN), tuple(GUN + Vector((0, -0.3, 0)))),
           ("muzzle", "gun", tuple(MUZ), tuple(MUZ + Vector((0, -0.1, 0))))]
    for n, hip, knee, foot, sx, sy in LEGS:
        out.append((n + "_a", "body", tuple(hip), tuple(knee)))
        out.append((n + "_b", n + "_a", tuple(knee), tuple(foot)))
        out.append((n + "_f", n + "_b", tuple(foot), tuple(foot + Vector((0, 0, -0.06)))))
    return out


def build_mesh(m):
    Z = BODY_Z
    m.set(bone="body", reg="core", mat="panel", color=WHITE)
    # hull: armoured tub with a sloped glacis, side skirts, engine deck
    m.box((1.10, 1.70, 0.46), at=(0, 0.0, Z + 0.05), color=WHITE, bevel=0.08, taper=(0.82, 0.9))
    m.box((1.00, 0.50, 0.30), at=(0, -0.95, Z + 0.0), rot=Matrix.Rotation(math.radians(-24), 4, 'X'), color=WHITE, bevel=0.06, taper=(0.8, 1))    # glacis
    m.box((0.92, 1.50, 0.16), at=(0, 0.02, Z - 0.22), color=DARK, mat="paint", bevel=0.04)                                                      # belly
    for sx in (1, -1):
        m.box((0.10, 1.10, 0.30), at=(0.58 * sx, 0.0, Z + 0.02), color=GREY, bevel=0.03)                                                        # side armour
        m.box((0.105, 0.30, 0.10), at=(0.585 * sx, -0.25, Z + 0.06), color=ORANGE, mat="paint")
        for k in range(4):
            m.cyl(0.022, 0.03, at=(0.635 * sx, -0.42 + k * 0.28, Z + 0.12), axis=(1, 0, 0), segs=6, color=STEEL, mat="metal")                   # bolts
        m.box((0.14, 0.34, 0.14), at=(0.42 * sx, 0.78, Z + 0.28), color=DARK, mat="paint", bevel=0.03)                                          # exhaust boxes
    m.box((0.70, 0.52, 0.10), at=(0, 0.60, Z + 0.30), color=GREY, bevel=0.025)                                                                  # engine deck
    for k in range(7):
        m.box((0.60, 0.022, 0.035), at=(0, 0.40 + k * 0.065, Z + 0.365), color=DARK, mat="metal")                                              # grille
    m.box((0.26, 0.06, 0.12), at=(0, -1.17, Z + 0.02), color=BLACK, mat="lens", bevel=0.015)                                                    # sensor bar
    m.box((0.22, 0.02, 0.022), at=(0, -1.205, Z + 0.045), color=CYAN, mat="glow")
    for sx in (1, -1):
        m.cyl(0.05, 0.04, at=(0.30 * sx, -1.12, Z - 0.02), axis=(0, 1, 0.2), segs=10, color="#0c1c2c", mat="lens")
        m.box((0.04, 0.02, 0.04), at=(0.43 * sx, -1.08, Z + 0.10), color=RED if sx < 0 else CYAN, mat="glow")
    m.tube((0.42, 0.70, Z + 0.34), (0.50, 0.82, Z + 1.25), 0.008, segs=4, color=BLACK, mat="rubber")
    m.box((0.30, 0.22, 0.16), at=(-0.25, 0.80, Z + 0.10), color="#555c40", mat="cloth", bevel=0.04)                                             # stowage roll
    # turret ring, turret, mantlet
    m.cyl(0.40, 0.08, at=(TUR.x, TUR.y, Z + 0.31), segs=16, color=DARK, mat="paint")
    m.set(bone="turret")
    m.box((0.74, 0.86, 0.28), at=TUR + Vector((0, 0.06, 0.14)), color=WHITE, bevel=0.07, taper=(0.72, 0.8))
    m.box((0.50, 0.30, 0.20), at=TUR + Vector((0, 0.52, 0.13)), color=GREY, bevel=0.04)                                                         # bustle
    m.box((0.30, 0.03, 0.08), at=TUR + Vector((0, 0.675, 0.13)), color=ORANGE, mat="paint")
    m.cyl(0.11, 0.10, at=TUR + Vector((0.20, 0.10, 0.31)), segs=10, color=DARK, mat="paint")                                                    # sensor mast
    m.sphere(0.08, at=TUR + Vector((0.20, 0.10, 0.40)), segs=10, rings=6, color=BLACK, mat="lens")
    m.box((0.16, 0.16, 0.05), at=TUR + Vector((-0.2, 0.18, 0.29)), color=GREY, bevel=0.015)                                                     # hatch
    m.set(bone="gun")
    m.box((0.34, 0.26, 0.26), at=GUN + Vector((0, 0.0, 0.0)), color=GREY, bevel=0.05)                                                           # mantlet
    m.tube(GUN + Vector((0, -0.1, 0)), GUN + Vector((0, -0.62, 0)), 0.085, segs=12, color=DARK, mat="paint")
    m.tube(GUN + Vector((0, -0.62, 0)), MUZ + Vector((0, 0.10, 0)), 0.055, segs=12, color=STEEL, mat="metal")
    for k in range(7):
        y = -0.70 - k * 0.075
        m.tube(GUN + Vector((0, y, 0)), GUN + Vector((0, y - 0.03, 0)), 0.082, segs=12, color=DARK, mat="paint")                               # cooling rings
    m.tube(MUZ + Vector((0, 0.10, 0)), MUZ + Vector((0, 0.0, 0)), 0.075, segs=12, color=BLACK, mat="lens")
    m.tube(MUZ + Vector((0, 0.012, 0)), MUZ + Vector((0, -0.006, 0)), 0.045, segs=10, color=CYAN, mat="glow")
    for sx in (1, -1):
        m.tube(GUN + Vector((0.10 * sx, -0.1, -0.08)), GUN + Vector((0.07 * sx, -0.66, -0.05)), 0.018, segs=6, color=BLACK, mat="rubber")      # power cables
    m.box((0.10, 0.26, 0.10), at=GUN + Vector((0.24, -0.1, 0.04)), color=DARK, mat="paint", bevel=0.02)                                         # coax sensor
    m.cyl(0.03, 0.02, at=GUN + Vector((0.24, -0.24, 0.04)), axis=(0, 1, 0), segs=8, color="#2c0c0c", mat="lens")
    # legs
    for n, hip, knee, foot, sx, sy in LEGS:
        m.set(bone="body", mat="paint")
        m.sphere(0.17, at=hip, segs=10, rings=6, color=DARK)
        m.set(bone=n + "_a", mat="panel")
        m.tube(hip, knee, 0.075, segs=8, color=BLACK, mat="rubber")
        seg_box(m, hip, knee, 0.24, 0.20, 0.18, 0.86, color=WHITE, bevel=0.04, taper=(0.8, 0.8))
        seg_box(m, hip, knee, 0.25, 0.06, 0.40, 0.52, color=ORANGE if sy < 0 else GREY, mat="paint")
        a = hip + Vector((0, 0, -0.10))
        m.tube(a, a.lerp(knee, 0.5), 0.035, segs=6, color=DARK, mat="paint")
        m.tube(a.lerp(knee, 0.45), knee + Vector((0, 0, -0.08)), 0.02, segs=6, color=STEEL, mat="metal")                                        # hydraulic ram
        d = (foot - knee)
        ax = Vector((-sy * 0.0 + (knee - hip).y, -(knee - hip).x, 0)).normalized()
        m.cyl(0.13, 0.26, at=knee, axis=ax, segs=10, color=DARK, mat="paint")
        m.set(bone=n + "_b", mat="panel")
        m.tube(knee, foot, 0.06, segs=8, color=BLACK, mat="rubber")
        seg_box(m, knee, foot, 0.20, 0.26, 0.10, 0.82, color=WHITE, bevel=0.04, taper=(0.5, 0.45))
        seg_box(m, knee, foot, 0.10, 0.30, 0.12, 0.5, shift=(0, 0.03, 0), color=GREY, bevel=0.03, taper=(0.6, 0.6))
        m.tube(knee.lerp(foot, 0.55) + Vector((0, 0, 0.02)), foot + Vector((0, 0, 0.12)), 0.022, segs=6, color=STEEL, mat="metal")
        m.set(bone=n + "_f", mat="paint")
        m.cyl(0.17, 0.07, at=foot + Vector((0, 0, -0.02)), segs=10, color=DARK, r2=0.12)
        m.sphere(0.09, at=foot + Vector((0, 0, 0.05)), segs=8, rings=5, color=DARK)
        for k in range(3):
            a2 = TAU * k / 3 + (0.5 if sx > 0 else 2.6)
            dd = Vector((math.cos(a2), math.sin(a2), 0))
            m.box((0.16, 0.07, 0.05), at=foot + dd * 0.17 + Vector((0, 0, -0.035)), rot=Matrix.Rotation(a2, 4, 'Z'), color=STEEL, mat="metal", bevel=0.012, taper=None)


def animate(baker):
    rig = baker.rig

    def legs(p, body_off, feet):
        for (n, hip, knee, foot, sx, sy), ft in zip(LEGS, feet):
            p.ik(n + "_a", n + "_b", n + "_f", foot + Vector(ft), Vector((sx * 0.6, sy * 0.3, 1.0)), end_q=Quaternion())

    def idle(p, t):
        ph = TAU * t
        p.move("body", Vector((0.012 * math.sin(ph), 0, 0.02 * math.sin(ph * 2))))
        p.rot("body", ry(0.8 * math.sin(ph)) @ rx(0.6 * math.sin(ph * 2 + 1)))
        seq = (t * 4) % 4
        tg = [0, 32, 0, -28][int(seq)]
        pv = [-28, 0, 32, 0][int(seq)]
        p.rot("turret", rz(lerp(pv, tg, ramp(seq - int(seq), 0.0, 0.45))))
        p.rot("gun", rx(2 * math.sin(ph)))
        legs(p, None, [(0, 0, 0)] * 4)

    def move(p, t):
        ph = TAU * t
        p.move("body", Vector((0.03 * math.sin(ph), 0, 0.035 * math.cos(ph * 2) - 0.02)))
        p.rot("body", ry(2.2 * math.sin(ph)) @ rx(1.5 * math.cos(ph * 2)) @ rz(1.5 * math.sin(ph)))
        p.rot("turret", rz(-1.5 * math.sin(ph)))
        feet = []
        stride = 0.62
        for i in range(4):
            f = (t + (0.0 if i in (0, 2) else 0.5)) % 1.0
            if f < 0.6:
                u = f / 0.6
                feet.append((0, lerp(-stride / 2, stride / 2, u), 0))
            else:
                u = (f - 0.6) / 0.4
                feet.append((0, lerp(stride / 2, -stride / 2, smooth(u)), 0.26 * math.sin(math.pi * u)))
        legs(p, None, feet)

    def fire(p, t):
        k = (math.exp(-t / 0.10) if t < 0.5 else 0.0) * min(1.0, t / 0.02)
        p.move("body", Vector((0, 0.035 * k, -0.04 - 0.02 * k)))
        p.rot("body", rx(-1.8 * k))
        p.move("gun", Vector((0, 0.10 * k, 0)))
        p.rot("gun", rx(-1.0 * k))
        legs(p, None, [(0.05 * sx, 0.04 * sy, 0) for (_, _, _, _, sx, sy) in LEGS])

    def death(p, t):
        k1 = ramp(t, 0.05, 0.45)
        k2 = ramp(t, 0.35, 0.85)
        b = 0.04 * math.sin(math.pi * ramp(t, 0.8, 1.0))
        p.move("body", Vector((0.10 * k2, -0.15 * k2, -0.30 * k1 - 0.34 * k2 + b)))
        p.rot("body", ry(lerp(0, 14, k2)) @ rx(lerp(0, 9, k2) + 5 * math.sin(math.pi * k1)))
        p.rot("turret", rz(55 * k1))
        p.rot("gun", rx(22 * k2))
        feet = []
        for i, (_, _, _, _, sx, sy) in enumerate(LEGS):
            feet.append((0.28 * sx * k2 + (0.2 * sx if i == 0 else 0) * k1, 0.22 * sy * k2, 0.0))
        legs(p, None, feet)

    baker.bake("idle", idle, 4.0, loop=True, step=2)
    baker.bake("move", move, 1.3, loop=True)
    baker.bake("fire", fire, 1.0, loop=True)
    baker.bake("death", death, 1.6)


def build(bake=True, preview=False, name="cc_sentinel"):
    L.reset()
    arm = L.make_armature(name, bones())
    m = MB(name)
    build_mesh(m)
    objs = L.finalize(arm, [m.finish(sharp_deg=32)], name, tex=2048, bake=bake)
    baker = L.Baker(arm, loc_bones=("Root", "body", "gun"))
    animate(baker)
    L.export_glb(os.path.join(L.OUT, name + ".glb"), objs)
    if preview:
        L.preview_stage()
        shots = [("idle", 0, 0), ("idle", 30, 130), ("move", 8, 250), ("fire", 1, 40), ("death", 47, 20)]
        made = L.lineup(arm, baker, shots, spacing=4.6)
        L.render(os.path.join(L.PREVIEW, name + "_game.png"), res=(1920, 520), ortho=26.0, target=(0, 0, 0.8))
        L.render(os.path.join(L.PREVIEW, name + "_close.png"), res=(1920, 900), ortho=11.0, target=(-4.6, -4.6, 1.0))
        L.clear_lineup(arm, made)


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    build(bake="--nobake" not in args, preview="--preview" in args)
