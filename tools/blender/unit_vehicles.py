# Unbound vehicles: ub_technical (battered jeep with a pintle M60), ub_patrol_boat (river gunboat),
# ub_warplane (original single-prop attack plane; origin = airframe centre).
#   blender -b --python tools/blender/unit_vehicles.py -- [technical boat plane] [--preview] [--nobake]
import sys, os, math, random
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bpy, bmesh
from mathutils import Vector, Matrix, Quaternion
import unit_lib as L
from unit_lib import MB, lin, mulc, rx, ry, rz, ramp, lerp, smooth
from unit_human import Body
from unit_anim import Hum
import unit_ub_infantry as U

TAU = math.tau
OD, OD2, RUSTC, DARK, BLACK, STEEL = "#4f5536", "#5e6241", "#7a4426", "#2a2b28", "#141414", "#6f7276"
WOODC, CANVAS, SKINC = "#6a4a2c", "#8a8160", "#8a5a3c"
RAGS = ["#b5a88a", "#8a4a2c", "#3f4a66", "#a8823c", "#6e6a62", "#7d8668", "#6a2e2a"]


def loft(m, sections, cap0=True, cap1=True, **kw):
    """Skin a list of same-length point rings with shared vertices."""
    rings = [[m.bm.verts.new(Vector(p)) for p in s] for s in sections]
    n = len(rings[0])
    for a in range(len(rings) - 1):
        A, B = rings[a], rings[a + 1]
        for i in range(n):
            j = (i + 1) % n
            m.bm.faces.new([A[i], A[j], B[j], B[i]])
    if cap0:
        m.bm.faces.new(list(reversed(rings[0])))
    if cap1:
        m.bm.faces.new(rings[-1])
    fs = m._tag([v for r in rings for v in r], **kw)
    bmesh.ops.recalc_face_normals(m.bm, faces=[f for f in fs if f.is_valid])
    return fs


CREW = {
    "driver": dict(skin="skin_a", age=0.5, muscle=0.6, weight=0.42, height=0.5, head="helmet", top=("torn", "indigo"), over="none", pants=("long", "khaki"),
                   feet="sandals", extras=("bandolier:brown", "armwrap"), paint="none", hair="#2a1e14"),
    "gunner": dict(skin="skin_c", age=0.45, muscle=0.65, weight=0.4, height=0.5, head="straw", top=("short", "maroon/check"), over="vest", pants=("long", "sage"),
                   feet="sandals", extras=("rope", "armwrap", "necklace2"), paint="mud", hair="#15110e"),
    "helmsman": dict(skin="skin_b", age=0.6, muscle=0.6, weight=0.45, height=0.5, head="boonie:khaki", top=("short", "linen"), over="none", pants=("ragged", "indigo"),
                     feet="bare", extras=("rope", "sash:rust"), paint="none", hair="#0e0c0a", beard=True),
    "bowman": dict(skin="skin_d", age=0.5, muscle=0.7, weight=0.4, height=0.5, head="bandana:red", top=("torn", "ochre"), over="vest", pants=("long", "wool"),
                   feet="bare", extras=("belt", "armwrap", "necklace3"), paint="stripes", hair="#3a2a1c", beard=True),
    "lookout": dict(skin="skin_c", age=0.7, muscle=0.5, weight=0.35, height=0.45, head="straw", top=("long", "rust"), over="shawl:sheet/floral:sage", pants=("short", "brown"),
                    feet="bare", extras=("necklace3", "legwrap"), paint="none", hair="#8a8478", beard=True),
}


def crew(who, bone, hip, feet, hands, seed, lean=0.0, look=0.0, facing=0.0, grip=1.0):
    """A dressed human (same generator as the infantry) frozen in a pose. hip: pelvis position; feet: ankle points l, r;
    hands: (palm point, finger direction, palm normal) l, r. All in vehicle space; facing turns the man about his hip."""
    v = CREW[who]
    b = Body(macro=dict(gender=1.0, age=v["age"], muscle=v["muscle"], weight=v["weight"], height=v["height"], race=U.RACE[v["skin"]]),
             skin=v["skin"], tris=3200, seed=seed)
    U.dress(b, v)
    hum = Hum(b.rig, weapon=None)
    p = L.Pose(b.rig)
    p.move("pelvis", Vector(hip) - b.rig.head["pelvis"])
    p.rot("pelvis", rx(lean * 0.3))
    hum.spine(p, pitch=lean)
    hum.head(p, pitch=-lean * 0.6 + 4, yaw=look)
    for s, sg in (("l", 1), ("r", -1)):
        i = 0 if s == "l" else 1
        p.ik("thigh_" + s, "calf_" + s, "foot_" + s, Vector(feet[i]), Vector((0.25 * sg, -1, 0.4)), end_q=rz(8 * sg))
        pos, f, n = hands[i]
        hum.hand(p, s, Vector(pos), f, n, pole=Vector((0.6 * sg, 0.35, -0.8)))
        hum.grip(p, s, grip)
    X = Matrix.Translation(Vector(hip)) @ Matrix.Rotation(facing, 4, 'Z') @ Matrix.Translation(-Vector(hip))
    return b.frozen("crew_" + who, bone, p, X)


def gunner(who, piv, hip_y, floor, seed):
    """Stands behind the pintle gun: right hand on the pistol grip, left on the stock."""
    hip = (0.0, hip_y, floor + 0.86)
    return crew(who, "turret", hip, [(0.15, hip_y - 0.14, floor + 0.085), (-0.15, hip_y + 0.12, floor + 0.085)],
                [((0.05, piv.y + 0.36, piv.z + 0.09), (-0.5, -0.8, -0.1), (0, 0, -1)), ((-0.03, piv.y + 0.22, piv.z - 0.01), (0, -0.55, -0.83), (1, 0, 0))],
                seed, lean=12.0)


def m60(m, piv, bone_t, bone_g):
    """Pintle-mounted M60 pointing -Y at piv (the pintle head). Returns muzzle and grip points."""
    m.set(bone=bone_t, mat="metal", color=DARK)
    m.cyl(0.035, 0.07, at=piv + Vector((0, 0, -0.035)), segs=8, color=STEEL)
    m.set(bone=bone_g)
    g = piv + Vector((0, 0, 0.06))
    m.box((0.06, 0.52, 0.085), at=g + Vector((0, 0.03, 0)), color=BLACK, mat="metal", bevel=0.01)
    m.tube(g + Vector((0, -0.23, 0.01)), g + Vector((0, -0.86, 0.01)), 0.016, segs=8, color=BLACK)
    m.tube(g + Vector((0, -0.23, -0.02)), g + Vector((0, -0.58, -0.02)), 0.03, segs=8, color="#2c2a26", mat="plastic")   # handguard
    m.tube(g + Vector((0, -0.86, 0.01)), g + Vector((0, -0.93, 0.01)), 0.022, segs=6, color=BLACK)                     # flash hider
    m.extrude_profile([(0.29, 0.03), (0.29, -0.035), (0.56, -0.065), (0.58, -0.06), (0.58, 0.035)], 0.045, at=g, color="#2c2a26", mat="plastic")  # stock
    m.box((0.035, 0.05, 0.10), at=g + Vector((0, 0.20, -0.08)), rot=Matrix.Rotation(math.radians(15), 4, 'X'), color=BLACK, mat="plastic", bevel=0.008)
    m.box((0.14, 0.16, 0.13), at=g + Vector((0.10, -0.02, -0.06)), color=OD, mat="paint", bevel=0.01)                  # ammo can
    for i in range(6):
        m.tube(g + Vector((0.035 + i * 0.012, -0.02, 0.03 - i * 0.006)), g + Vector((0.035 + i * 0.012, -0.075, 0.03 - i * 0.006)), 0.006, segs=4, color="#a58a3c")
    m.tube(g + Vector((0, -0.6, -0.01)), g + Vector((0.0, -0.6, 0.05)), 0.005, segs=4, color=BLACK)                    # front sight
    return g + Vector((0, -0.93, 0.01)), g + Vector((0, 0.20, -0.05))


# ------------------------------------------------------------------------------------------------
WHEELS = {"wheel_fl": Vector((0.72, -1.12, 0.36)), "wheel_fr": Vector((-0.72, -1.12, 0.36)),
          "wheel_rl": Vector((0.72, 1.05, 0.36)), "wheel_rr": Vector((-0.72, 1.05, 0.36))}
T_PIV = Vector((0, 0.55, 1.72))


def technical_bones():
    out = [("Root", None, (0, 0, 0), (0, 0.1, 0)), ("body", "Root", (0, 0, 0.6), (0, -0.3, 0.6))]
    for n, p in WHEELS.items():
        out.append((n, "body", tuple(p), (p.x + 0.1, p.y, p.z)))
    out += [("turret", "body", tuple(T_PIV - Vector((0, 0, 0.5))), tuple(T_PIV)),
            ("gun", "turret", tuple(T_PIV), tuple(T_PIV + Vector((0, -0.3, 0)))),
            ("muzzle", "gun", (0, T_PIV.y - 0.93, T_PIV.z + 0.07), (0, T_PIV.y - 1.03, T_PIV.z + 0.07))]
    return out


def build_technical(m):
    rng = random.Random(5)
    m.set(bone="body", reg="core", mat="paint", color=OD)
    # chassis and tub (open jeep): floor, sides, hood, grille, fenders
    m.box((1.22, 3.20, 0.10), at=(0, 0.0, 0.52), color=DARK, bevel=0.02)
    m.box((1.46, 1.75, 0.50), at=(0, 0.75, 0.83), color=OD, bevel=0.05)                     # rear tub
    m.box((1.30, 1.60, 0.40), at=(0, 0.75, 0.93), color="#3a3d2a", bevel=0.02)                # tub interior (dark inset top)
    m.box((1.10, 1.05, 0.42), at=(0, -1.02, 0.86), color=OD2, bevel=0.06, taper=(0.9, 1.0))  # hood
    m.box((1.02, 0.06, 0.40), at=(0, -1.56, 0.84), color=DARK, bevel=0.01)                    # grille
    for i in range(7):
        m.box((0.05, 0.03, 0.30), at=(-0.36 + i * 0.12, -1.595, 0.84), color=OD)
    for sg in (1, -1):
        m.cyl(0.085, 0.05, at=(0.40 * sg, -1.60, 0.90), axis=(0, 1, 0), segs=10, color="#d8d2b0", mat="lens")   # headlights
        m.box((0.30, 0.85, 0.07), at=(0.74 * sg, -1.12, 0.80), color=OD, bevel=0.025)                         # front fender
        m.box((0.30, 0.10, 0.25), at=(0.74 * sg, -1.50, 0.70), color=OD, bevel=0.02)
        m.box((0.10, 0.70, 0.07), at=(0.76 * sg, -0.20, 0.55), color=DARK)                                    # step
        m.box((0.02, 0.5, 0.28), at=(0.735 * sg, 0.9, 0.86), color=RUSTC, mat="metal")                        # rust panel
    m.box((1.50, 0.10, 0.16), at=(0, -1.68, 0.56), color=DARK, mat="metal", bevel=0.02)       # bumper
    m.box((1.40, 0.08, 0.14), at=(0, 1.66, 0.60), color=DARK, mat="metal", bevel=0.02)
    # windscreen frame folded flat on the hood
    m.box((1.20, 0.50, 0.035), at=(0, -0.90, 1.10), color=OD, bevel=0.01)
    m.box((1.08, 0.40, 0.04), at=(0, -0.90, 1.10), color="#33404a", mat="lens")
    # seats, steering wheel, dash
    for sg in (1, -1):
        m.box((0.46, 0.46, 0.12), at=(0.34 * sg, -0.10, 0.98), color=CANVAS, mat="cloth", bevel=0.03)
        m.box((0.46, 0.10, 0.46), at=(0.34 * sg, 0.14, 1.22), color=CANVAS, mat="cloth", bevel=0.03)
    m.box((1.30, 0.10, 0.24), at=(0, -0.48, 1.02), color=OD, bevel=0.02)
    m.tube((0.34, -0.46, 1.08), (0.34, -0.30, 1.24), 0.015, segs=5, color=BLACK, mat="metal")
    m.lathe([(0.16, -0.012), (0.185, -0.012), (0.185, 0.012), (0.16, 0.012)], at=(0.34, -0.29, 1.25), axis=(0, 0.7, 0.7), segs=12, color=BLACK, mat="plastic")
    # stowage: jerry cans, spare wheel, crates, bedroll, rope, tarp
    for i in range(2):
        m.box((0.16, 0.34, 0.46), at=(0.60 - i * 0.2, 1.50, 1.20), color=["#4a5034", "#7a4426"][i], bevel=0.03)
    m.cyl(0.36, 0.20, at=(-0.35, 1.78, 0.98), axis=(0, 1, 0), segs=12, color=BLACK, mat="rubber")
    m.cyl(0.18, 0.21, at=(-0.35, 1.78, 0.98), axis=(0, 1, 0), segs=8, color=OD)
    m.box((0.50, 0.40, 0.30), at=(-0.36, 1.20, 1.20), color=WOODC, mat="wood", bevel=0.015)
    m.tube((-0.66, 0.2, 1.13), (0.66, 0.2, 1.13), 0.09, segs=8, color=rng.choice(RAGS), mat="cloth")
    m.box((0.5, 0.55, 0.10), at=(0.36, 1.05, 1.16), color=CANVAS, mat="cloth", bevel=0.04)
    m.box((0.9, 0.9, 0.03), at=(0, -1.0, 1.085), rot=Matrix.Rotation(0.08, 4, 'Z'), color=CANVAS, mat="cloth")          # hood tarp
    # roll bar and pintle post
    for sg in (1, -1):
        m.tube((0.66 * sg, 0.32, 1.05), (0.60 * sg, 0.32, 1.60), 0.03, segs=6, color=DARK, mat="metal")
    m.tube((0.60, 0.32, 1.60), (-0.60, 0.32, 1.60), 0.03, segs=6, color=DARK, mat="metal")
    m.tube((0, 0.55, 0.95), (0, 0.55, 1.68), 0.04, segs=8, color=DARK, mat="metal")
    for dx, dy in ((0.3, 0.2), (-0.3, 0.2), (0, -0.3)):
        m.tube((dx, 0.55 + dy, 0.95), (0, 0.55, 1.35), 0.018, segs=5, color=DARK, mat="metal")
    # axles and wheels
    for y in (-1.12, 1.05):
        m.tube((0.7, y, 0.36), (-0.7, y, 0.36), 0.05, segs=6, color=BLACK, mat="metal")
    for n, p in WHEELS.items():
        sg = 1 if p.x > 0 else -1
        m.set(bone=n, mat="rubber", color=BLACK)
        m.lathe([(0.20, -0.11), (0.33, -0.12), (0.36, -0.08), (0.36, 0.08), (0.33, 0.12), (0.20, 0.11)], at=p, axis=(1, 0, 0), segs=14, color="#1a1a19")
        for k in range(14):
            a = TAU * k / 14
            m.box((0.20, 0.05, 0.03), at=p + Vector((0, math.cos(a) * 0.36, math.sin(a) * 0.36)), rot=Matrix.Rotation(a + math.pi / 2, 4, 'X'), color="#101010")
        m.cyl(0.20, 0.16, at=p + Vector((0.02 * sg, 0, 0)), axis=(1, 0, 0), segs=10, color=OD, mat="paint")
        m.cyl(0.07, 0.20, at=p + Vector((0.02 * sg, 0, 0)), axis=(1, 0, 0), segs=6, color=RUSTC, mat="metal")
    # driver (fixed) and gunner (turns with the gun)
    muz, grip = m60(m, T_PIV, "turret", "gun")
    m.box((0.5, 0.5, 0.06), at=(0, 1.05, 0.98), color=WOODC, mat="wood", bone="body")   # gunner's plank


def technical_crew():
    return [crew("driver", "body", (0.34, -0.04, 1.17), [(0.46, -0.52, 0.70), (0.22, -0.52, 0.70)],
                 [((0.49, -0.32, 1.30), (-0.2, -0.8, 0.5), (-0.7, -0.3, -0.5)), ((0.19, -0.32, 1.30), (0.2, -0.8, 0.5), (0.7, -0.3, -0.5))], 21, lean=5.0, look=8.0),
            gunner("gunner", T_PIV, 1.10, 1.01, 22)]


def technical_anim(baker):
    def wheels(p, t, turns):
        for n in WHEELS:
            p.rot(n, Quaternion((1, 0, 0), -TAU * t * turns))

    def base(p, t, shake, bounce, pitch=0.0, roll=0.0):
        ph = TAU * t
        p.move("body", Vector((0, 0, shake * math.sin(ph * 9) + bounce * math.sin(ph * 2))))
        p.rot("body", rx(pitch + bounce * 40 * math.cos(ph * 2 + 0.7)) @ ry(roll + bounce * 30 * math.sin(ph)))

    def idle(p, t):
        base(p, t, 0.004, 0.0)
        p.rot("turret", rz(25 * math.sin(TAU * t)))
        p.rot("gun", rx(4 * math.sin(TAU * t * 2)))

    def move(p, t):
        base(p, t, 0.004, 0.03, pitch=-1.0)
        wheels(p, t, 2)
        p.rot("turret", rz(8 * math.sin(TAU * t)))

    def fire(p, t):
        k = 0.5 + 0.5 * math.sin(TAU * t * 10)
        base(p, t, 0.006, 0.0, roll=0.4 * math.sin(TAU * t * 10))
        p.move("gun", Vector((0, 0.035 * k, 0)))
        p.rot("gun", rx(-1.5 * k))
        p.rot("turret", rz(3 * math.sin(TAU * t)))

    def death(p, t):
        k = ramp(t, 0.0, 0.5)
        k2 = ramp(t, 0.4, 1.0)
        hop = math.sin(math.pi * ramp(t, 0.0, 0.45)) * 0.5
        p.move("body", Vector((0.3 * k, 0, hop - 0.22 * k2)))
        p.rot("body", ry(lerp(0, 24, k)) @ rx(lerp(0, -9, k2)) @ rz(18 * k))
        p.rot("turret", rz(-70 * k))
        p.rot("gun", rx(-35 * k2))
        for i, n in enumerate(WHEELS):
            p.rot(n, Quaternion((0, 0, 1), math.radians((18 if i % 2 == 0 else -14) * k2)) @ Quaternion((1, 0, 0), -3.0 * k))
        p.move("wheel_fl", Vector((0.25 * k2, -0.2 * k2, -0.05 * k2)))

    baker.bake("idle", idle, 2.0, loop=True)
    baker.bake("move", move, 1.0, loop=True)
    baker.bake("fire", fire, 1.0, loop=True)
    baker.bake("death", death, 1.3)


# ------------------------------------------------------------------------------------------------
B_PIV = Vector((0, -2.35, 1.72))


def boat_bones():
    return [("Root", None, (0, 0, 0), (0, 0.1, 0)), ("body", "Root", (0, 0, 0.3), (0, -0.3, 0.3)),
            ("turret", "body", tuple(B_PIV - Vector((0, 0, 0.5))), tuple(B_PIV)),
            ("gun", "turret", tuple(B_PIV), tuple(B_PIV + Vector((0, -0.3, 0)))),
            ("muzzle", "gun", (0, B_PIV.y - 0.93, B_PIV.z + 0.07), (0, B_PIV.y - 1.03, B_PIV.z + 0.07))]


def build_boat(m):
    """River patrol boat about 8 m long; waterline at z = 0."""
    rng = random.Random(11)
    m.set(bone="body", reg="core", mat="paint", color=OD)
    # hull sections: (y, half beam, keel z, chine z, deck z)
    secs = [(-4.1, 0.02, 0.75, 0.85, 1.15), (-3.4, 0.62, -0.05, 0.42, 1.12), (-2.2, 1.18, -0.38, 0.12, 1.05),
            (0.0, 1.38, -0.50, -0.02, 0.98), (2.6, 1.34, -0.46, 0.0, 0.98), (3.9, 1.22, -0.36, 0.06, 1.0)]
    rings = []
    for y, hb, kz, cz, dz in secs:
        rings.append([(0, y, kz), (hb * 0.85, y, cz), (hb, y, dz), (-hb, y, dz), (-hb * 0.85, y, cz)])
    loft(m, rings, color="#3d4a3a")
    # waterline boot stripe and rubbing strake
    for a in range(len(secs) - 1):
        (y0, h0, _, _, d0), (y1, h1, _, _, d1) = secs[a], secs[a + 1]
        for sg in (1, -1):
            m.tube((h0 * sg, y0, d0 - 0.06), (h1 * sg, y1, d1 - 0.06), 0.045, segs=5, color=BLACK, mat="rubber")
    # deck (slightly inset), gunwales
    m.box((2.30, 6.2, 0.05), at=(0, 0.75, 0.98), color="#565a44", bevel=0.01)
    m.box((1.5, 1.6, 0.05), at=(0, -2.7, 1.06), color="#565a44", taper=None)
    # forward gun tub
    m.lathe([(0.62, 0.0), (0.66, 0.0), (0.66, 0.52), (0.62, 0.52)], at=(B_PIV.x, B_PIV.y, 1.0), segs=14, color=OD2)
    # wheelhouse with canopy
    m.box((1.7, 1.6, 0.95), at=(0, 0.2, 1.48), color=OD2, bevel=0.05)
    m.box((1.5, 0.05, 0.38), at=(0, -0.61, 1.72), color="#25323a", mat="lens")
    for sg in (1, -1):
        m.box((0.05, 0.9, 0.34), at=(0.855 * sg, 0.1, 1.72), color="#25323a", mat="lens")
        m.tube((0.80 * sg, -0.55, 1.95), (0.80 * sg, -0.55, 2.42), 0.025, segs=5, color=DARK, mat="metal")
        m.tube((0.80 * sg, 0.95, 1.95), (0.80 * sg, 0.95, 2.42), 0.025, segs=5, color=DARK, mat="metal")
    m.box((1.95, 1.9, 0.05), at=(0, 0.2, 2.44), color=CANVAS, mat="cloth", bevel=0.02)                       # canvas awning
    m.box((1.2, 0.5, 0.2), at=(0.1, 0.25, 2.52), color=rng.choice(RAGS), mat="cloth", bevel=0.06)             # bundles on the roof
    m.tube((0.6, 0.9, 2.46), (0.7, 1.0, 4.1), 0.012, segs=4, color=BLACK, mat="rubber")                       # whip antenna
    m.tube((-0.5, 0.7, 2.46), (-0.5, 0.7, 3.0), 0.02, segs=5, color=DARK, mat="metal")
    m.box((0.5, 0.02, 0.32), at=(-0.5, 0.96, 2.82), color="#7a2a22", mat="cloth")                             # rag flag
    m.cyl(0.14, 0.14, at=(0.55, -0.5, 2.54), axis=(0, 1, 0), segs=10, color=DARK, mat="metal")                # searchlight
    m.cyl(0.12, 0.02, at=(0.55, -0.58, 2.54), axis=(0, 1, 0), segs=10, color="#e8e2c0", mat="lens")
    # engine cover, exhausts, aft stowage
    m.box((1.5, 1.5, 0.42), at=(0, 2.4, 1.2), color=OD, bevel=0.05)
    for sg in (1, -1):
        m.tube((0.45 * sg, 3.0, 1.25), (0.45 * sg, 3.0, 1.75), 0.06, segs=8, color=RUSTC, mat="metal")
        m.box((0.3, 0.6, 0.3), at=(0.9 * sg, 3.3, 1.15), color=[WOODC, "#4a5034"][sg > 0], mat="wood" if sg < 0 else "paint", bevel=0.02)
    for i in range(3):
        m.cyl(0.24, 0.10, at=(1.42, -0.8 + i * 1.3, 0.7), axis=(1, 0, 0), segs=10, color=BLACK, mat="rubber")  # tyre fenders
        m.cyl(0.24, 0.10, at=(-1.42, -0.8 + i * 1.3, 0.7), axis=(1, 0, 0), segs=10, color=BLACK, mat="rubber")
    for i, (bx, by, bz) in enumerate(((-0.52, -3.12, 1.18), (-0.27, -3.36, 1.19), (0.0, -3.46, 1.20), (0.27, -3.36, 1.19), (0.52, -3.12, 1.18), (-0.14, -3.40, 1.34), (0.15, -3.41, 1.34))):
        m.sphere(0.18, at=(bx, by, bz), scale=(1.15, 0.75, 0.5), rot=Matrix.Rotation(-bx * 1.3, 4, 'Z'), segs=8, rings=5, color="#9a8f6c", mat="cloth")   # sandbags along the bow
    m.tube((-0.6, 2.0, 1.5), (0.6, 2.05, 1.5), 0.1, segs=8, color=rng.choice(RAGS), mat="cloth")
    muz, grip = m60(m, B_PIV, "turret", "gun")
    # second gun aft on a post (fixed)
    m.set(bone="body")
    m.tube((0, 3.7, 1.0), (0, 3.7, 1.7), 0.04, segs=6, color=DARK, mat="metal")


def boat_crew():
    # helmsman behind the wheelhouse, gunner in the bow tub, lookout sitting on the engine cover facing aft
    return [crew("helmsman", "body", (0.0, 1.36, 1.86), [(0.16, 1.30, 1.09), (-0.16, 1.42, 1.09)],
                 [((0.24, 1.02, 1.99), (0, -1, 0), (0, 0, -1)), ((-0.24, 1.02, 1.99), (0, -1, 0), (0, 0, -1))], 31, lean=8.0, look=-12.0, grip=0.4),
            gunner("bowman", B_PIV, B_PIV.y + 0.50, 1.09, 32),
            crew("lookout", "body", (0.0, 2.95, 1.51), [(0.16, 2.42, 1.10), (-0.18, 2.48, 1.10)],
                 [((0.16, 2.60, 1.62), (0, -0.9, -0.4), (0, -0.2, -1)), ((-0.17, 2.62, 1.62), (0, -0.9, -0.4), (0, -0.2, -1))], 33, lean=14.0, look=25.0, facing=math.pi, grip=0.3)]


def boat_anim(baker):
    def sea(p, t, amp, pitch=0.0, sink=0.0, roll=0.0):
        ph = TAU * t
        p.move("body", Vector((0, 0, amp * 0.06 * math.sin(ph) - sink)))
        p.rot("body", ry(roll + amp * 3.0 * math.sin(ph + 0.8)) @ rx(pitch + amp * 1.6 * math.sin(ph * 2)))

    def idle(p, t):
        sea(p, t, 1.0)
        p.rot("turret", rz(30 * math.sin(TAU * t)))

    def move(p, t):
        sea(p, t, 1.2, pitch=4.0)
        p.rot("turret", rz(10 * math.sin(TAU * t)))

    def fire(p, t):
        k = 0.5 + 0.5 * math.sin(TAU * t * 10)
        sea(p, t, 0.6)
        p.move("gun", Vector((0, 0.035 * k, 0)))
        p.rot("gun", rx(-1.5 * k))

    def death(p, t):
        k = ramp(t, 0.0, 0.6)
        s = ramp(t, 0.25, 1.0)
        sea(p, t, 0.5 * (1 - s), pitch=-14 * s, sink=1.9 * s * s, roll=34 * k)
        p.rot("turret", rz(60 * k))
        p.rot("gun", rx(-30 * k))

    baker.bake("idle", idle, 3.0, loop=True)
    baker.bake("move", move, 1.5, loop=True)
    baker.bake("fire", fire, 1.0, loop=True)
    baker.bake("death", death, 2.4)


# ------------------------------------------------------------------------------------------------
HUB = Vector((0, -3.42, 0.05))


def plane_bones():
    return [("Root", None, (0, 0, 0), (0, 0.1, 0)), ("body", "Root", (0, 0, 0), (0, -0.3, 0)),
            ("rotor_1", "body", tuple(HUB), tuple(HUB + Vector((0, -0.1, 0)))),
            ("muzzle", "body", (0, -2.2, -0.35), (0, -2.3, -0.35))]


def up(m, pts, sign=1, **kw):
    """Flat panel facing up (sign 1) or down (-1) whatever the winding of pts."""
    n = (Vector(pts[1]) - Vector(pts[0])).cross(Vector(pts[2]) - Vector(pts[0]))
    m.poly(pts if n.z * sign > 0 else list(reversed(pts)), **kw)


def build_plane(m):
    """Original single-engine prop attack plane, patched and hand-painted. Span about 8 m."""
    rng = random.Random(3)
    m.set(bone="body", reg="core", mat="paint", color=OD)
    # fuselage: oval sections nose -> tail
    secs = [(-3.30, 0.42, 0.44, 0.05), (-2.6, 0.52, 0.56, 0.05), (-1.4, 0.50, 0.62, 0.08), (0.2, 0.44, 0.60, 0.10),
            (2.0, 0.28, 0.40, 0.16), (3.6, 0.10, 0.20, 0.24), (4.1, 0.03, 0.10, 0.28)]
    rings = []
    for y, hw, hh, cz in secs:
        rings.append([(hw * math.cos(TAU * i / 10), y, cz + hh * math.sin(TAU * i / 10)) for i in range(10)])
    fs = loft(m, rings, color=OD)
    for f in fs:
        if not f.is_valid:
            continue
        c = f.calc_center_median()
        f_col = lin("#9aa3a0") if c.z < -0.12 else (lin(OD2) if (int(c.y * 1.3) + int(c.x * 3)) % 3 == 0 else None)
        if f_col:
            for lp in f.loops:
                lp[m.col] = f_col
    m.lathe([(0.44, 0.0), (0.46, 0.05), (0.43, 0.14)], at=(0, -3.30, 0.05), axis=(0, -1, 0), segs=12, color="#7a2a22")   # cowl ring
    m.cyl(0.36, 0.04, at=(0, -3.36, 0.05), axis=(0, 1, 0), segs=12, color=BLACK, mat="metal")
    for sg in (1, -1):
        for i in range(4):
            m.tube((0.50 * sg, -2.4 + i * 0.08, -0.12 - i * 0.03), (0.56 * sg, -2.2 + i * 0.08, -0.16 - i * 0.03), 0.03, segs=5, color=RUSTC, mat="metal")   # exhaust stubs
    # canopy
    crings = []
    for y, hw, hh in ((-1.35, 0.05, 0.02), (-1.0, 0.30, 0.28), (-0.3, 0.33, 0.36), (0.5, 0.28, 0.26), (1.3, 0.05, 0.02)):
        crings.append([(hw * math.cos(math.pi * i / 6), y, 0.60 + hh * math.sin(math.pi * i / 6)) for i in range(7)])
    loft(m, crings, color="#22323c", mat="lens")
    for y in (-0.95, -0.3, 0.45):
        m.lathe([(0.34, -0.015), (0.36, -0.015), (0.36, 0.015), (0.34, 0.015)], at=(0, y, 0.60), axis=(0, 1, 0), segs=12, scale=(1, 1, 1.05), color=OD)
    # wings (low, straight, slight dihedral) with roundel-free hand-painted bands
    for sg in (1, -1):
        pts = [(0.35, -1.55), (0.35, 0.25), (4.0, -0.25), (4.0, -1.25)]
        top = [Vector((sg * x, y, -0.12 + 0.10 * x / 4 + 0.10 * (1 - x / 4))) for x, y in pts]
        bot = [Vector((sg * x, y, -0.26 + 0.10 * x / 4 + 0.06 * (1 - x / 4))) for x, y in pts]
        up(m, top, color=OD)
        up(m, bot, -1, color="#9aa3a0")
        m.poly([top[0], top[3], bot[3], bot[0]], color=OD2)
        m.poly([top[1], bot[1], bot[2], top[2]], color=OD)
        m.poly([top[2], bot[2], bot[3], top[3]], color=OD)
        m.box((0.5, 0.82, 0.012), at=(sg * 2.9, -0.72, 0.0), rot=Matrix.Rotation(-0.025 * sg, 4, 'Y'), color="#c8bfa2")     # painted band
        m.box((0.18, 0.80, 0.013), at=(sg * 2.9, -0.72, 0.0), rot=Matrix.Rotation(-0.025 * sg, 4, 'Y'), color="#7a2a22")
        m.box((0.6, 0.5, 0.012), at=(sg * 1.5, -0.2, -0.045), rot=Matrix.Rotation(0.3, 4, 'Z'), color="#6e5a3e")   # riveted patch
        # gun barrels in the wing, pylons with bombs and a rocket pod
        for gx in (1.25, 1.5):
            m.tube((sg * gx, -1.45, -0.14), (sg * gx, -1.95, -0.14), 0.022, segs=5, color=BLACK, mat="metal")
        for i, px in enumerate((1.9, 2.6, 3.3)):
            z = -0.32
            m.box((0.04, 0.4, 0.12), at=(sg * px, -0.7, z + 0.07), color=DARK)
            if i == 1:
                m.tube((sg * px, -1.2, z - 0.1), (sg * px, -0.2, z - 0.1), 0.12, segs=8, color="#8f8763")
                for k in range(5):
                    a = TAU * k / 5
                    m.cyl(0.03, 0.01, at=(sg * px + 0.07 * math.cos(a), -1.205, z - 0.1 + 0.07 * math.sin(a)), axis=(0, 1, 0), segs=5, color=BLACK, mat="matte")
            else:
                m.lathe([(0.0, -0.45), (0.09, -0.3), (0.11, 0.0), (0.08, 0.3), (0.02, 0.45)], at=(sg * px, -0.7, z - 0.09), axis=(0, 1, 0), segs=8, color="#3f4530")
                for k in range(4):
                    a = TAU * k / 4 + 0.78
                    d = Vector((math.cos(a), 0, math.sin(a)))
                    c = Vector((sg * px, -0.32, z - 0.09))
                    m.poly([c + d * 0.03, c + d * 0.03 + Vector((0, 0.14, 0)), c + d * 0.14 + Vector((0, 0.14, 0)), c + d * 0.14 + Vector((0, 0.06, 0))], color="#3f4530")
        # tailplane
        tp = [(0.08, 3.2), (0.08, 4.0), (1.5, 3.95), (1.5, 3.5)]
        up(m, [Vector((sg * x, y, 0.27)) for x, y in tp], color=OD)
        up(m, [Vector((sg * x, y, 0.23)) for x, y in tp], -1, color="#9aa3a0")
        # fixed gear with spats
        m.tube((sg * 1.1, -0.9, -0.2), (sg * 1.1, -0.95, -0.95), 0.04, segs=6, color=DARK, mat="metal")
        m.sphere(0.3, at=(sg * 1.1, -0.9, -1.0), scale=(0.4, 1.3, 0.8), segs=8, rings=5, color=OD)
        m.cyl(0.2, 0.1, at=(sg * 1.1, -0.95, -1.1), axis=(1, 0, 0), segs=10, color=BLACK, mat="rubber")
    # fin and rudder
    m.poly([(0.0, 2.9, 0.4), (0.0, 4.15, 0.3), (0.0, 4.2, 1.35), (0.0, 3.75, 1.4)], color=OD)
    m.poly([(0.0, 3.85, 0.45), (0.0, 4.19, 0.42), (0.0, 4.2, 1.3), (0.0, 3.9, 1.33)], color="#7a2a22")
    m.cyl(0.06, 0.05, at=(0, 4.0, -0.05), axis=(1, 0, 0), segs=8, color=BLACK, mat="rubber")
    m.tube((0, 3.8, 0.1), (0, 4.0, -0.05), 0.02, segs=4, color=DARK, mat="metal")
    m.tube((0, -0.2, 0.95), (0, 3.9, 1.38), 0.004, segs=3, color=BLACK, mat="rubber")                                   # aerial wire
    m.tube((0, -0.2, 0.9), (0, -0.2, 1.1), 0.012, segs=4, color=DARK, mat="metal")
    # propeller
    m.set(bone="rotor_1")
    m.lathe([(0.16, 0.0), (0.12, 0.14), (0.0, 0.24)], at=HUB + Vector((0, 0.06, 0)), axis=(0, -1, 0), segs=10, color="#c8bfa2")
    for k in range(3):
        a = TAU * k / 3
        d = Vector((math.cos(a), 0, math.sin(a)))
        rot = Matrix.Rotation(-a, 4, 'Y') @ Matrix.Rotation(math.radians(28), 4, 'X')
        m.box((1.1, 0.02, 0.17), at=HUB + d * 0.62 + Vector((0, -0.02, 0)), rot=rot, color=BLACK, mat="paint")
        m.box((0.12, 0.022, 0.172), at=HUB + d * 1.1 + Vector((0, -0.02, 0)), rot=rot, color="#c9b23a", mat="paint")
    m.cyl(1.2, 0.002, at=HUB + Vector((0, -0.04, 0)), axis=(0, 1, 0), segs=20, color="#9aa0a6", mat="blur", bone="body")


def plane_anim(baker):
    def fly(p, t, bank=0.0, pitch=0.0, wob=1.0, shake=0.0, frames=60):
        ph = TAU * t
        sh = shake * math.sin(ph * 12)
        p.move("body", Vector((0.06 * wob * math.sin(ph), 0, 0.08 * wob * math.sin(ph * 2) + 0.02 * sh)))
        p.rot("body", ry(bank + 2.5 * wob * math.sin(ph) + sh) @ rx(pitch + 1.2 * wob * math.cos(ph * 2)))
        p.rot("rotor_1", Quaternion((0, 1, 0), math.radians(100.0 * t * frames)))

    def death(p, t):
        k = t * t
        p.move("body", Vector((0.8 * t, -1.5 * t, -4.0 * k)))
        p.rot("body", ry(260 * t) @ rx(-45 * ramp(t, 0, 0.6)))
        p.rot("rotor_1", Quaternion((0, 1, 0), 30.0 * t * (1.2 - t)))

    baker.bake("idle", lambda p, t: fly(p, t, bank=10), 2.0, loop=True)
    baker.bake("move", lambda p, t: fly(p, t), 2.0, loop=True)
    baker.bake("fire", lambda p, t: fly(p, t, pitch=-8, wob=0.5, shake=0.6, frames=30), 1.0, loop=True)
    baker.bake("death", death, 1.5)


# ------------------------------------------------------------------------------------------------
SPEC = {
    "technical": ("ub_technical", technical_bones, build_technical, technical_anim, ("Root", "body", "gun", "wheel_fl"), 5.6, 0.9, technical_crew),
    "boat": ("ub_patrol_boat", boat_bones, build_boat, boat_anim, ("Root", "body", "gun"), 11.5, 1.2, boat_crew),
    "plane": ("ub_warplane", plane_bones, build_plane, plane_anim, ("Root", "body"), 11.5, 0.0, None),
}


def build(kind, bake=True, preview=False):
    L.reset()
    name, bones, mesh, anim, locs, sp, tz, men = SPEC[kind]
    L.OPTS["mud"] = 0.0 if kind == "plane" else 1.0
    people = men() if men else []
    arm = L.make_armature(name, bones())
    m = MB(name)
    mesh(m)
    objs = L.finalize(arm, [m.finish(sharp_deg=35)] + people, name, tex=2048, bake=bake)
    baker = L.Baker(arm, loc_bones=locs)
    anim(baker)
    L.export_glb(os.path.join(L.OUT, name + ".glb"), objs)
    if preview:
        L.preview_stage()
        shots = [("idle", 0, 0), ("move", 8, 120), ("fire", 2, 250), ("death", 30, 40)]
        made = L.lineup(arm, baker, shots, spacing=sp)
        if kind == "plane":
            for o in made:
                o.location.z += 2.0
        L.render(os.path.join(L.PREVIEW, name + "_game.png"), res=(1920, 620), ortho=sp * 5.2, target=(0, 0, tz))
        L.render(os.path.join(L.PREVIEW, name + "_close.png"), res=(1920, 1000), ortho=sp * 2.1, target=(-sp * 0.5 * 0.7071 * 2, -sp * 0.5 * 0.7071 * 2, tz + (2.0 if kind == "plane" else 0)))
        L.clear_lineup(arm, made)


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    kinds = [a for a in args if not a.startswith("--")] or list(SPEC)
    for kd in kinds:
        build(kd, bake="--nobake" not in args, preview="--preview" in args)
