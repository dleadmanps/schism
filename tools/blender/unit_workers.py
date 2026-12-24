# Territory workers, unarmed: ub_worker (Settler: hoe, basket of saplings, seed and crystal sacks) and
# cc_worker (Developer: hi-vis suit, terraforming backpack, ground emitter on a pole).
#   blender -b --python tools/blender/unit_workers.py -- [s0 s1 s2 dev] [--preview] [--nobake]
import sys, os, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bpy
from mathutils import Vector, Matrix
import unit_lib as L
from unit_lib import MB, lin, mulc, jitter, REG, rx, ry, rz, ramp, lerp
from unit_human import Body
from unit_anim import Hum, TAU, vmix
import unit_ub_infantry as U

SETTLERS = [
    dict(gender=1.0, skin="skin_d", age=0.65, muscle=0.5, weight=0.45, height=0.48, head="straw", top=("long", "linen"), over="none", pants=("ragged", "brown"),
         feet="bare", extras=("rope", "sash:rust", "necklace1"), paint="none", hair="#8a8478", beard=True),
    dict(gender=0.0, skin="skin_c", age=0.45, muscle=0.5, weight=0.45, height=0.5, head="wrap:ochre", top=("short", "cream/floral"), over="shawl:teal:cream", pants=("long", "maroon/check"),
         feet="sandals", extras=("rope", "armwrap", "necklace1"), paint="none", hair="#15110e"),
    dict(gender=1.0, skin="skin_b", age=0.4, muscle=0.6, weight=0.4, height=0.55, head="straw", top=("none", "mustard"), over="none", pants=("short", "sheet/stripe"),
         feet="sandals", extras=("rope", "legwrap", "necklace1"), paint="none", hair="#0e0c0a"),
]
ORANGE, YELLOW, WHITE, GREY, DARK, BLACK, CYAN = "#d0641c", "#d8a828", "#c4c8cc", "#8d9399", "#2b2e33", "#16181b", "#39d9ff"
LEAF = ["#4f7a2c", "#6a8f34", "#3f6a2a", "#86a044"]


def settler_kit(b, seed):
    k, rng, Z = b.k, b.rng, b.Z
    # tall wicker basket on the back, full of saplings: the silhouette from above
    y = b.back_y(Z(1.2)) + 0.19 * k
    base = Vector((0, y, Z(0.98)))
    m = MB("basket").set(mat="straw", bone="spine_03", reg=REG["core"], color="#8f6c3a")
    m.lathe([(0.0, 0.0), (0.125 * k, 0.0), (0.155 * k, 0.16 * k), (0.185 * k, 0.40 * k), (0.20 * k, 0.41 * k), (0.17 * k, 0.40 * k), (0.15 * k, 0.33 * k), (0.0, 0.33 * k)], at=base, segs=12)
    for h in (0.05, 0.2, 0.38):
        r = (0.135 + 0.13 * h) * k
        m.lathe([(r, -0.01), (r + 0.012, 0.0), (r, 0.012)], at=base + Vector((0, 0, h * k)), segs=12, color="#6a4c26")
    m.cyl(0.15 * k, 0.02, at=base + Vector((0, 0, 0.34 * k)), segs=10, color="#3a2a1c", mat="matte")
    for sg in (1, -1):
        sh = Vector((0.10 * sg * k, b.back_y(Z(1.36), 0.10 * sg * k), Z(1.38)))
        m.tube((0.12 * sg * k, y - 0.13 * k, Z(1.05)), sh + Vector((0, 0.03, 0.0)), 0.012, segs=5, color="#3a2a1c", mat="leather")
    for i in range(7):
        a = i * 2.4 + seed
        root = base + Vector((0.09 * k * math.cos(a), 0.09 * k * math.sin(a), 0.33 * k))
        ln = rng.uniform(0.34, 0.60) * k
        top = root + Vector((0.13 * math.cos(a) * k, 0.13 * math.sin(a) * k + 0.03, ln))
        m.tube(root, top, 0.008 * k, r2=0.004 * k, segs=4, color="#5a4326", mat="wood")
        for j in range(8):
            t = 0.35 + 0.65 * j / 7
            c = root.lerp(top, t)
            aa = a + j * 2.1
            d = Vector((math.cos(aa), math.sin(aa), 0.35))
            s = d.cross(Vector((0, 0, 1))).normalized() * rng.uniform(0.028, 0.042) * k
            e = c + d * rng.uniform(0.09, 0.14) * k
            m.poly([c, c.lerp(e, 0.5) + s, e, c.lerp(e, 0.5) - s], color=jitter(lin(rng.choice(LEAF)), rng, 0.2), mat="matte")
    b.pieces.append(m.finish())
    # seed sack on one hip, crystal sack on the other
    m = MB("sacks").set(mat="cloth", bone="pelvis", reg=REG["core"])
    for sg, col in ((1, "#b5a88a"), (-1, "#7a6a4c")):
        z = Z(0.86)
        x = b.side_x(Z(0.92), sg) + 0.075 * sg * k
        m.sphere(0.12 * k, at=(x, 0.0, z), scale=(0.72, 1.0, 1.05), segs=10, rings=7, color=col)
        m.lathe([(0.055 * k, 0.0), (0.045 * k, 0.03 * k), (0.075 * k, 0.065 * k), (0.03 * k, 0.05 * k)], at=(x, 0.0, z + 0.095 * k), segs=8, color=col)
        m.tube((x, 0.0, z + 0.12 * k), (-0.10 * sg * k, b.back_y(Z(1.3)) + 0.03, Z(1.36)), 0.009, segs=4, color="#3a2a1c", mat="leather", bone="spine_01")
        if sg < 0:
            for i in range(4):
                a = i * 1.7
                m.lathe([(0.0, 0.06 * k), (0.014 * k, 0.03 * k), (0.012 * k, -0.02 * k), (0.0, -0.03 * k)], at=(x + 0.03 * k * math.cos(a), 0.03 * k * math.sin(a), z + 0.17 * k), segs=5,
                        color=["#6ad6c8", "#7fe0a0", "#b98cf0", "#6ad6c8"][i], mat="crystal")
    b.pieces.append(m.finish())


def pole_points(b, ln, grip, fore):
    o = b.rig.head["prop_r"]
    foot = Vector((o.x, o.y, o.z - 0.8 * b.k))
    b.pp.update(foot=foot, grip=foot + Vector((0, 0, grip * b.k)), fore=foot + Vector((0, 0, fore * b.k)))
    b._set_muzzle(tuple(foot))
    return foot, foot + Vector((0, 0, ln * b.k))


def hoe(b):
    k = b.k
    foot, top = pole_points(b, 1.28, 1.10, 0.62)
    m = MB("prop_tool").set(mat="wood", bone="prop_r", color="#7a5a34", reg="prop_tool")
    neck = foot + Vector((0, 0.13 * k, 0.03 * k))
    m.tube(foot + Vector((0, 0.13 * k, 0.0)), top, 0.017 * k, segs=7)
    m.tube(neck - Vector((0, 0, 0.05 * k)), neck + Vector((0, 0, 0.04 * k)), 0.03 * k, segs=7, color="#3a3b3c", mat="metal")
    m.box((0.19 * k, 0.17 * k, 0.012 * k), at=foot + Vector((0, 0.045 * k, 0.015 * k)), rot=Matrix.Rotation(math.radians(14), 4, 'X'), taper=None, color="#55585a", mat="metal")
    b.props.append(m.finish())


def developer_kit(b):
    k, Z, r = b.k, b.Z, b.rig.head
    b.pants(lin(ORANGE), style="long", patches=0)
    b.shirt(lin(ORANGE), sleeves="long", hem=0.84, patches=0, offset=0.026)
    b.boots("#2c2e31", top=0.30)
    b.belt("#24262a")
    # reflective bands on legs, arms and chest; dark gloves
    silver = lin("#d8dadc")
    for s in "lr":
        b.shell("rb_" + s, lambda fi, c, s=s: b.fw[fi].get("calf_" + s, 0) + b.fw[fi].get("thigh_" + s, 0) > 0.5, [((0, 0, Z(0.37)), (0, 0, -1)), ((0, 0, Z(0.43)), (0, 0, 1))],
                offset=0.030, smooth_it=2, namp=0.002, color=silver, mat="plastic", cover=False, reg=REG["leg_" + s])
        p0, p1 = b.arm_plane(s, 0.62), b.arm_plane(s, 0.82)
        b.shell("ab_" + s, lambda fi, c, s=s: b.fw[fi].get("upperarm_" + s, 0) > 0.5, [(p0[0], -Vector(p0[1]), p0[2]), p1], offset=0.036, smooth_it=2, namp=0.002,
                color=silver, mat="plastic", cover=False, reg=REG["arm_" + s])
        b.shell("glove_" + s, lambda fi, c, s=s: sum(w for n, w in b.fw[fi].items() if n.endswith("_" + s) and n.split("_")[0] in ("hand", "index", "middle", "ring", "pinky", "thumb")) > 0.5,
                offset=0.006, smooth_it=0, namp=0.0, color=lin("#33363a"), mat="leather", reg=REG["arm_" + s])
    b.band("rb_chest", Z(1.10), Z(1.16), silver, offset=0.036, mat="plastic", bones=("spine_01", "spine_02", "spine_03"))
    # terraforming backpack: a frame with two fat tanks standing above the shoulders and a glowing core
    by = b.back_y(Z(1.25)) + 0.03
    m = MB("pack").set(mat="panel", bone="spine_03", reg=REG["core"], color=GREY)
    m.box((0.44 * k, 0.22 * k, 0.56 * k), at=(0, by + 0.12 * k, Z(1.20)), color=YELLOW, mat="paint", bevel=0.03)
    m.box((0.46 * k, 0.16 * k, 0.05 * k), at=(0, by + 0.12 * k, Z(0.96)), color=DARK, mat="paint", bevel=0.012)
    m.box((0.46 * k, 0.24 * k, 0.05 * k), at=(0, by + 0.12 * k, Z(1.30)), color=DARK, mat="paint", bevel=0.01)
    for sg in (1, -1):
        c = Vector((0.145 * sg * k, by + 0.24 * k, 0))
        m.lathe([(0.0, Z(0.94)), (0.07 * k, Z(0.95)), (0.105 * k, Z(1.0)), (0.105 * k, Z(1.52)), (0.07 * k, Z(1.58)), (0.0, Z(1.60))], at=c, segs=14, color=WHITE)
        for h in (1.08, 1.44):
            m.lathe([(0.104 * k, -0.02 * k), (0.114 * k, -0.015 * k), (0.114 * k, 0.015 * k), (0.104 * k, 0.02 * k)], at=c + Vector((0, 0, Z(h))), segs=14, color=DARK, mat="paint")
        m.lathe([(0.075 * k, -0.012 * k), (0.092 * k, 0.0), (0.075 * k, 0.016 * k), (0.06 * k, 0.0)], at=c + Vector((0, 0, Z(1.575))), segs=14, color=CYAN, mat="glow")
        m.cyl(0.03 * k, 0.05 * k, at=c + Vector((0, 0, Z(1.615))), segs=8, color=DARK, mat="metal")
        m.box((0.05 * k, 0.03 * k, 0.40 * k), at=(0.11 * sg * k, b.front_y(Z(1.28), 0.11 * sg * k) - 0.035, Z(1.25)), color=DARK, mat="cloth")     # harness
    m.tube((0, by + 0.24 * k, Z(1.02)), (0, by + 0.24 * k, Z(1.44)), 0.045 * k, segs=10, color=CYAN, mat="glow")
    m.tube((-0.19 * k, by + 0.05, Z(1.42)), (-0.20 * k, by + 0.07, Z(1.86)), 0.005, segs=4, color=BLACK, mat="rubber")
    # hose round the right hip
    pts = [(-0.10, by + 0.18 * k, 0.95), (-0.24, by + 0.10 * k, 0.90), (-0.27, 0.02, 0.93), (-0.22, -0.13, 1.00)]
    for a, c in zip(pts, pts[1:]):
        m.tube((a[0] * k, a[1], Z(a[2])), (c[0] * k, c[1], Z(c[2])), 0.024 * k, segs=7, color=BLACK, mat="rubber", bone="spine_01")
    b.pieces.append(m.finish())
    # rounded sealed helmet with a wide dark visor
    hc = b.head_c
    m = MB("dome").set(mat="panel", bone="head", reg=REG["head"], color=YELLOW)
    cz = (b.head_top + b.chin_z) / 2 + 0.012 * k
    m.sphere(1.0, at=(hc.x, hc.y, cz), scale=(b.head_hw + 0.045 * k, b.head_hd + 0.035 * k, (b.head_top - b.chin_z) / 2 + 0.04 * k), segs=16, rings=10, color=YELLOW, mat="paint")
    m.sphere(1.0, at=(hc.x, hc.y - 0.030 * k, cz - 0.004 * k), scale=(b.head_hw + 0.030 * k, b.head_hd + 0.022 * k, (b.head_top - b.chin_z) * 0.33), segs=14, rings=8, color="#141c22", mat="lens")
    m.lathe([(0.085 * k, -0.03 * k), (0.115 * k, -0.02 * k), (0.115 * k, 0.02 * k), (0.085 * k, 0.03 * k)], at=(0, b.neck.y - 0.01, b.neck.z + 0.03 * k), segs=14, color=GREY)
    m.box((0.05 * k, 0.05 * k, 0.03 * k), at=(hc.x, hc.y - 0.05 * k, b.head_top + 0.05 * k), color=WHITE, mat="paint", bevel=0.008)
    m.box((0.035 * k, 0.01 * k, 0.018 * k), at=(hc.x, hc.y - 0.078 * k, b.head_top + 0.05 * k), color=CYAN, mat="glow")
    b.pieces.append(m.finish())
    b.covered.update(i for i in range(len(b.fw)) if b.w(i, "head") > 0.6)


def emitter(b):
    """Pole with a D-handle and a broad round emitter head held just above the ground, like a mine detector."""
    k = b.k
    foot, top = pole_points(b, 1.10, 1.03, 0.76)
    m = MB("prop_tool").set(mat="panel", bone="prop_r", color=WHITE, reg="prop_tool")
    tilt = Vector((0, -0.42, 0.90)).normalized()      # disc normal: level with the ground when the pole leans back
    c = foot + Vector((0, 0, 0.02))
    m.lathe([(0.0, 0.05 * k), (0.09 * k, 0.05 * k), (0.20 * k, 0.015 * k), (0.215 * k, -0.01 * k), (0.19 * k, -0.03 * k), (0.0, -0.03 * k)], at=c, axis=tilt, segs=18, color=YELLOW, mat="paint")
    m.lathe([(0.13 * k, 0.042 * k), (0.15 * k, 0.052 * k), (0.165 * k, 0.034 * k)], at=c, axis=tilt, segs=18, color=CYAN, mat="glow")
    m.cyl(0.175 * k, 0.012, at=c - tilt * 0.034 * k, axis=tilt, segs=16, color=CYAN, mat="glow")
    m.tube(foot + Vector((0, 0, 0.05)), top, 0.017 * k, segs=8, color=DARK, mat="metal")
    m.tube(foot + Vector((0, 0, 0.10 * k)), foot + Vector((0, 0, 0.30 * k)), 0.036 * k, segs=8, color=GREY)
    m.box((0.07 * k, 0.07 * k, 0.14 * k), at=foot + Vector((0, 0.02 * k, 0.52 * k)), color=ORANGE, mat="paint", bevel=0.01)
    m.tube(b.pp["fore"] - Vector((0, 0, 0.05 * k)), b.pp["fore"] + Vector((0, 0, 0.05 * k)), 0.022 * k, segs=8, color=BLACK, mat="rubber")
    b.props.append(m.finish())


class WorkerHum(Hum):
    """Both hands on a pole tool. pp: foot (working end), fore, grip."""

    def pole(self, p, foot, top_dir, left=True, roll=0.0):
        self.staff_place(p, foot, top_dir, roll)
        d = Vector(top_dir).normalized()
        self.hand(p, "r", p.point("prop_r", self.pp["grip"]), d * 0.2 + Vector((0.8, -0.5, 0)), Vector((0.3, -0.5, -0.8)), pole=Vector((-0.8, 0.5, -0.2)))
        self.grip(p, "r", 1.0)
        if left:
            self.hand(p, "l", p.point("prop_r", self.pp["fore"]), Vector((-0.8, -0.3, -0.3)), Vector((0.1, 0.3, 0.95)), pole=Vector((0.8, 0.3, -0.4)))
            self.grip(p, "l", 1.0)
        self.park(p, "prop_l")

    def rest_tool(self, p, t):
        raise NotImplementedError

    def props_idle(self, p, t, br):
        self.rest_tool(p, t)

    def move(self, p, t):
        self.weapon = "tablet"             # the slower walk, arms set below
        self.tablet = lambda *_: None
        Hum.move(self, p, t)
        del self.tablet
        self.weapon = "none"
        self.carry_tool(p, t)

    def carry(self, p):
        self.carry_tool(p, 0.0)

    def death(self, p, t):
        Hum.death(self, p, t)
        d = ramp(t, 0.1, 0.6)
        self.staff_place(p, self.S((-0.45 * d - 0.1, -0.45, 0.04 + 0.10 * d)), Vector((-0.15 - 0.4 * d, 0.45 + 0.4 * d, 0.9 * (1 - d) + 0.02)))


class SettlerHum(WorkerHum):
    def rest_tool(self, p, t):
        # leaning on the upright hoe
        self.pole(p, self.S((-0.10, -0.40, 0.0)), Vector((0.02, 0.12, 1)), left=False)
        self.hand(p, "l", p.point("prop_r", self.pp["grip"]) - self.S((0, 0, 0.11)), Vector((-0.8, -0.4, 0.1)), Vector((-0.2, 0.9, -0.2)), pole=Vector((0.8, 0.3, -0.5)))
        self.grip(p, "l", 1.0)

    def carry_tool(self, p, t):
        # over the right shoulder, blade behind
        q = p.q("spine_03")
        sh = p.h("upperarm_r") + q @ self.S((-0.01, 0.0, 0.085))
        d = (q @ Vector((-0.12, -0.80, -0.55))).normalized()       # blade end -> hand end
        self.staff_place(p, sh - d * (0.70 * self.k), d, roll=math.pi)
        self.hand(p, "r", p.point("prop_r", self.pp["grip"]), Vector((0.5, -0.5, 0.6)), Vector((0.5, 0.4, 0.5)), pole=Vector((-0.8, 0.2, -0.6)))
        self.grip(p, "r", 1.0)
        self.reach(p, "l", p.point("spine_03", self.S((0.27, -0.05 + 0.16 * math.cos(TAU * t), 0.92))))
        self.grip(p, "l", 0.4, 0.2)
        self.park(p, "prop_l")

    def ability(self, p, t):
        """Three strokes of the hoe, then squat, take seed from the sack and press it into the furrow."""
        pl = ramp(t, 0.60, 0.70) * (1 - ramp(t, 0.92, 1.0))
        u = 1.0
        if t < 0.6:
            c = (t / 0.2) % 1.0
            u = 1 - ramp(c, 0.12, 0.52) if c < 0.55 else ramp(c, 0.58, 0.76) ** 2
        up = 1 - u
        self.pelvis(p, (0.0, 0.08 - 0.02 * up, -0.14 + 0.09 * up - 0.24 * pl), rz(-8) @ rx(10 + 6 * u))
        self.foot(p, "l", (0.05, -0.18, 0), yaw=8)
        self.foot(p, "r", (-0.06, 0.18, 0.04), pitch=28, yaw=-28)
        self.spine(p, pitch=lerp(2, 36, u) + 8 * pl, yaw=-10 * pl)
        self.head(p, lerp(4, -4, u), 0, 0)
        d = vmix((-0.10, 0.35, -0.90), (-0.10, 0.62, 0.78), u)
        foot = Vector(vmix((0.02, -0.55, 1.92), (0.02, -0.80, 0.09), u)) + Vector((0, -0.34 * math.sin(math.pi * u), 0))
        d = vmix(d.normalized(), (-0.05, 0.05, 1.0), pl)
        foot = foot.lerp(Vector((-0.40, -0.42, 0.0)), pl)
        self.pole(p, self.S(foot), d)
        if pl > 0:
            fore = p.h("hand_l").copy()
            k = (t - 0.66) / 0.28
            sack = p.point("pelvis", self.S((0.30, -0.12, 0.98)))
            soil = self.S((0.12, -0.58, 0.05 + 0.03 * math.sin(TAU * t * 9)))
            dip = ramp(k, 0.30, 0.55) * (1 - ramp(k, 0.85, 1.0))
            tgt = sack.lerp(soil, dip)
            self.hand(p, "l", fore.lerp(tgt, pl), vmix((-0.8, -0.3, -0.3), (0, -0.5, -0.85), pl), vmix((0.1, 0.3, 0.95), (-0.2, 0.8, -0.4), pl), pole=Vector((0.8, 0.3, 0.0)))
            self.grip(p, "l", lerp(1.0, 0.5, pl))


class DeveloperHum(WorkerHum):
    def sweep(self, p, x, y, z, lift=0.0):
        self.pole(p, self.S((x, y, z)), Vector((-0.17 - x * 0.75, 0.46, 0.90 - lift)))

    def rest_tool(self, p, t):
        self.sweep(p, 0.02, -0.60, 0.10)

    def carry_tool(self, p, t):
        self.sweep(p, 0.06 + 0.03 * math.cos(TAU * t), -0.66, 0.30 + 0.02 * math.sin(TAU * 2 * t), 0.15)

    def ability(self, p, t):
        """Sweeps the emitter slowly over the ground, braced against its push."""
        s = math.sin(TAU * t)
        buzz = 0.006 * math.sin(TAU * t * 24)
        self.pelvis(p, (0.03 * s, 0.03, -0.10), rz(6 * s) @ rx(5))
        self.foot(p, "l", (0.06, -0.16, 0), yaw=12)
        self.foot(p, "r", (-0.08, 0.16, 0), yaw=-26)
        self.spine(p, pitch=20, yaw=12 * s, roll=2 * s)
        self.head(p, 8, 8 * s, 0)
        self.sweep(p, 0.02 + 0.36 * s, -0.62 - 0.05 * math.cos(TAU * t * 2), 0.09 + buzz)


COMMON = [("death", "death", 1.4, False, 1), ("enter", "enter", 1.1, False, 1), ("emerge", "emerge", 1.3, False, 1)]


def build(kind, bake=True, preview=False):
    L.reset()
    if kind == "dev":
        name = "cc_worker"
        b = Body(macro=dict(gender=1.0, age=0.5, muscle=0.6, weight=0.6, height=0.52, race=U.RACE["skin_c"]), skin="skin_c", seed=955)
        b.mechanical = True          # an android in work overalls, fully sealed (data: kind robot)
        developer_kit(b)
        emitter(b)
        cls, work = DeveloperHum, 3.0
    else:
        i = int(kind[1:])
        v = SETTLERS[i]
        name = "ub_worker_v%d" % i
        b = Body(macro=dict(gender=v["gender"], age=v["age"], muscle=v["muscle"], weight=v["weight"], height=v["height"], race=U.RACE[v["skin"]]), skin=v["skin"], seed=960 + i)
        U.dress(b, v)
        settler_kit(b, i)
        hoe(b)
        cls, work = SettlerHum, 4.6
    objs = b.finish(name, tex=1024, bake=bake)
    baker = L.Baker(b.arm)
    hum = cls(baker.rig, weapon="none", props=b.pp)
    for an, meth, secs, loop, step in [("idle", "idle", 4.0, True, 2), ("move", "move", 1.0, True, 1), ("ability", "ability", work, True, 1)] + COMMON:
        baker.bake(an, getattr(hum, meth), secs, loop=loop, step=step)
    L.export_glb(os.path.join(L.OUT, name + ".glb"), objs)
    if preview:
        L.preview_stage()
        shots = [("idle", 0, 0), ("idle", 30, 120), ("move", 6, 0), ("move", 20, 200), ("ability", 0.1, 0), ("ability", 0.17, 60), ("ability", 0.8, 0), ("death", 40, 30)]
        made = L.lineup(b.arm, baker, shots, spacing=1.6)
        L.render(os.path.join(L.PREVIEW, name + "_game.png"), res=(1920, 420), ortho=13.5, target=(0, 0, 0.75))
        L.render(os.path.join(L.PREVIEW, name + "_close.png"), res=(1920, 900), ortho=6.6, target=(-2.5, -2.5, 0.85))
        L.render(os.path.join(L.PREVIEW, name + "_work.png"), res=(1920, 900), ortho=6.6, target=(2.0, 2.0, 0.85))
        L.clear_lineup(b.arm, made)


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    for kd in [a for a in args if not a.startswith("--")] or ["s0", "s1", "s2", "dev"]:
        build(kd, bake="--nobake" not in args, preview="--preview" in args)
