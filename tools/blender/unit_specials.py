# Special infantry built on the MPFB body: cc_commander (clean armour, tablet), ub_hexer (curse staff),
# ub_mortar (one-man light mortar team).
#   blender -b --python tools/blender/unit_specials.py -- [commander hexer mortar] [--preview] [--nobake]
import sys, os, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bpy
from mathutils import Vector, Matrix, Quaternion
import unit_lib as L
from unit_lib import MB, lin, mulc, REG, rx, ry, rz, ramp, lerp
from unit_human import Body
from unit_anim import Hum, kick, TAU
from unit_cc_android import seg_box
import unit_ub_infantry as U

WHITE, GREY, DARK, BLACK = "#c4c8cc", "#8d9399", "#2b2e33", "#16181b"
ORANGE, CYAN = "#d2621a", "#39d9ff"


# ------------------------------------------------------------------------------------------------
def commander_armour(b):
    """Clean Concord officer: dark undersuit, white composite plates, open-face helmet, boots."""
    k, r, rng = b.k, b.rig.head, b.rng
    Z = b.Z
    b.pants(lin("#4a5058"), style="long", patches=0)
    b.shirt(lin("#525962"), sleeves="long", hem=0.88, patches=0)
    b.boots("#24262a")
    b.vest(color="#b9bdc2")
    b.belt("#1c1e21")
    m = MB("armour").set(mat="panel", reg=REG["core"], color=WHITE)
    # chest and back plates
    fy = b.front_y(Z(1.25)) - 0.045
    by = b.back_y(Z(1.25)) + 0.045
    m.box((0.27 * k, 0.03, 0.20 * k), at=(0, fy, Z(1.27)), color=WHITE, bone="spine_03", bevel=0.012, taper=(1.15, 1))
    m.box((0.075 * k, 0.012, 0.025 * k), at=(0.07 * k, fy - 0.016, Z(1.31)), color=ORANGE, mat="paint", bone="spine_03")
    m.box((0.018 * k, 0.012, 0.018 * k), at=(-0.09 * k, fy - 0.016, Z(1.32)), color=CYAN, mat="glow", bone="spine_03")
    m.box((0.24 * k, 0.045, 0.24 * k), at=(0, by + 0.01, Z(1.25)), color=DARK, mat="paint", bone="spine_03", bevel=0.012)   # radio pack
    m.tube((0.09 * k, by + 0.02, Z(1.36)), (0.11 * k, by + 0.04, Z(1.78)), 0.004, segs=4, color=BLACK, mat="rubber", bone="spine_03")
    m.box((0.02 * k, 0.012, 0.012 * k), at=(-0.06 * k, by + 0.036, Z(1.33)), color=CYAN, mat="glow", bone="spine_03")
    for s, sg in (("l", 1), ("r", -1)):
        sh, el, wr = r["upperarm_" + s], r["lowerarm_" + s], r["hand_" + s]
        rg = REG["arm_" + s]
        m.sphere(0.075 * k, at=sh + Vector((0.012 * sg, 0, 0.022 * k)), scale=(1.0, 1.1, 0.75), segs=10, rings=6, color=WHITE, bone="upperarm_" + s, reg=rg)
        m.box((0.02 * k, 0.09 * k, 0.01 * k), at=sh + Vector((0.05 * k * sg, 0, 0.065 * k)), color=ORANGE if s == "l" else GREY, mat="paint", bone="upperarm_" + s, reg=rg)
        seg_box(m, el, wr, 0.075 * k, 0.085 * k, 0.12, 0.82, color=WHITE, bevel=0.012, taper=(0.75, 0.75), bone="lowerarm_" + s, reg=rg)
        hp, kn, an, bl = r["thigh_" + s], r["calf_" + s], r["foot_" + s], r["ball_" + s]
        rg = REG["leg_" + s]
        seg_box(m, hp, kn, 0.10 * k, 0.05 * k, 0.30, 0.80, shift=(0.03 * sg * k, -0.065 * k, 0), color=WHITE, bevel=0.012, taper=(0.8, 1), bone="thigh_" + s, reg=rg)
        m.box((0.085 * k, 0.04 * k, 0.09 * k), at=kn + Vector((0, -0.062 * k, 0.0)), color=WHITE, bevel=0.014, bone="calf_" + s, reg=rg)
        seg_box(m, kn, an, 0.09 * k, 0.05 * k, 0.16, 0.80, shift=(0, -0.048 * k, 0), color=WHITE, bevel=0.012, taper=(0.75, 1), bone="calf_" + s, reg=rg)
    b.pieces.append(m.finish())
    # holster and thigh pouch
    m = MB("kit").set(mat="leather", reg=REG["leg_r"], bone="thigh_r", color=BLACK)
    hp = r["thigh_r"]
    m.box((0.035 * k, 0.09 * k, 0.16 * k), at=hp + Vector((-0.075 * k, -0.01, -0.13 * k)), bevel=0.008)
    m.box((0.03 * k, 0.03 * k, 0.09 * k), at=hp + Vector((-0.08 * k, 0.0, -0.035 * k)), color=DARK, mat="paint", bevel=0.006)   # pistol grip
    b.pieces.append(m.finish())
    b.hair("#2a2420")
    b.helmet(color="#c1c5c9", band=False)
    hc = b.head_c
    m = MB("headset").set(mat="paint", reg=REG["head"], bone="head", color=DARK)
    for sg in (1, -1):
        m.cyl(0.03 * k, 0.02 * k, at=(hc.x + (b.head_hw + 0.012) * sg, hc.y + 0.01, b.eye_z - 0.01), axis=(1, 0, 0), segs=8)
    a = Vector((hc.x + b.head_hw + 0.012, hc.y + 0.0, b.eye_z - 0.02))
    mic = Vector((hc.x + 0.03, hc.y - b.head_hd - 0.012, b.mouth_z))
    m.tube(a, mic, 0.004, segs=4, color=BLACK, mat="rubber")
    m.sphere(0.008, at=mic, segs=5, rings=3, color=BLACK, mat="rubber")
    m.box((b.head_hw * 1.5, 0.012, 0.035 * k), at=(hc.x, hc.y - b.head_hd - 0.016, b.eye_z + 0.07 * k), rot=Matrix.Rotation(math.radians(-20), 4, 'X'), color=ORANGE, mat="lens")  # raised visor
    b.pieces.append(m.finish())


def tablet_prop(b):
    o = b.rig.head["prop_l"]
    k = b.k
    m = MB("prop_tablet").set(mat="plastic", bone="prop_l", color=BLACK, reg="prop_tablet")
    c = Vector((o.x, o.y, o.z))
    m.box((0.25 * k, 0.17 * k, 0.014), at=c, bevel=0.004, color=DARK)
    m.box((0.225 * k, 0.145 * k, 0.003), at=c + Vector((0, 0, -0.008)), color="#2c9fd0", mat="glow")
    m.box((0.08 * k, 0.05 * k, 0.003), at=c + Vector((-0.05 * k, -0.03 * k, -0.0095)), color="#ffb45a", mat="glow")
    m.box((0.26 * k, 0.03 * k, 0.02), at=c + Vector((0, 0.085 * k, 0)), color="#3d4046", mat="rubber", bevel=0.004)
    b.props.append(m.finish())
    b.pp.update(tab=c)
    b._set_muzzle((0.0, -0.35 * k, 1.35 * k))


# ------------------------------------------------------------------------------------------------
HEXER = dict(skin="skin_d", age=0.75, muscle=0.45, weight=0.28, height=0.55, head="shemagh:black", top=("long", "black"), over="cape:maroon:black",
             pants=("ragged", "black"), feet="bare", extras=("necklace5", "rope", "sash:maroon", "satchel", "legwrap"), paint="skull", rifle=None,
             hair="#15110e", long_tunic=True)
MORTAR = dict(skin="skin_b", age=0.45, muscle=0.75, weight=0.5, height=0.55, head="boonie:khaki", top=("torn", "sage"), over="none",
              pants=("long", "brown/stripe"), feet="sandals", extras=("bandolier:brown", "rope", "pouches", "necklace3", "bedroll:wool", "armwrap"),
              paint="mud", rifle=None, hair="#0e0c0a", beard=True)


def hexer_extras(b):
    """Skull fetish on the staff side of the belt and antler-like twigs on the hood."""
    k = b.k
    hc = b.head_c
    m = MB("hexer_bits").set(mat="matte", reg=REG["head"], bone="head", color="#d8cfb4")
    for sg in (1, -1):
        base = Vector((hc.x + b.head_hw * 0.7 * sg, hc.y + 0.01, b.head_top - 0.02))
        mid = base + Vector((0.05 * sg, 0.02, 0.10 * k))
        m.tube(base, mid, 0.009 * k, r2=0.006 * k, segs=5)
        m.tube(mid, mid + Vector((0.05 * sg, -0.02, 0.09 * k)), 0.006 * k, r2=0.002, segs=4)
        m.tube(mid, mid + Vector((-0.01 * sg, 0.04, 0.08 * k)), 0.005 * k, r2=0.002, segs=4)
    b.pieces.append(m.finish())
    m = MB("fetish").set(mat="matte", reg=REG["core"], bone="pelvis", color="#d8cfb4")
    z = b.Z(0.90)
    x = b.side_x(z, 1) + 0.035
    m.sphere(0.05 * k, at=(x, -0.02, z), scale=(0.85, 1.05, 1.0), segs=8, rings=5)
    m.box((0.04 * k, 0.04 * k, 0.03 * k), at=(x, -0.045 * k, z - 0.045 * k), bevel=0.006)
    for sg in (1, -1):
        m.sphere(0.012 * k, at=(x + 0.02 * sg * k, -0.062 * k, z + 0.005), segs=5, rings=3, color="#120e0c")
    m.tube((x, 0, z + 0.04), (x - 0.03, 0, b.Z(1.0)), 0.003, segs=4, color="#2a2018", mat="leather")
    b.pieces.append(m.finish())


def mortar_prop(b):
    """60 mm class light mortar on prop_r. Rest pose: tube along -Y from the baseplate."""
    o = b.rig.head["prop_r"]
    c = Vector((o.x, o.y, o.z))
    m = MB("prop_mortar").set(mat="paint", bone="prop_r", color="#4a5034", reg="prop_mortar")
    base = c + Vector((0, 0.45, 0))
    mouth = c + Vector((0, -0.45, 0))
    m.tube(base, mouth, 0.042, segs=10)
    m.tube(mouth + Vector((0, 0.03, 0)), mouth, 0.047, segs=10, color="#33372a")
    m.tube(mouth + Vector((0, 0.002, 0)), mouth + Vector((0, 0.0, 0)), 0.035, segs=8, color="#0a0a0a", mat="matte")
    m.sphere(0.05, at=base, segs=8, rings=5, color="#33372a")
    up_w = Vector((0, -0.906, 0.423))   # world up when the tube stands at 65 degrees, in rest space
    m.cyl(0.17, 0.03, at=base - up_w * 0.045, axis=up_w, segs=12, color="#3c4030", r2=0.15)
    for i in range(4):
        a = i * math.pi / 2 + 0.6
        m.box((0.035, 0.02, 0.05), at=base - up_w * 0.07 + Vector((math.cos(a) * 0.10, 0, 0)) + up_w.cross(Vector((1, 0, 0))) * math.sin(a) * 0.10, color="#2c2f24", mat="metal")
    att = c + Vector((0, -0.10, 0))
    m.tube(att + Vector((0, 0.03, 0)), att + Vector((0, -0.03, 0)), 0.05, segs=10, color="#2c2f24", mat="metal")       # collar
    for sg in (1, -1):
        m.tube(att, att + Vector((0.22 * sg, 0.405, -0.41)), 0.012, segs=6, color="#3a3b3c", mat="metal")
        m.sphere(0.02, at=att + Vector((0.22 * sg, 0.405, -0.41)), segs=5, rings=3, color="#2c2f24", mat="metal")
    m.tube(att + Vector((0.11, 0.2, -0.205)), att + Vector((-0.11, 0.2, -0.205)), 0.006, segs=4, color="#3a3b3c", mat="metal")   # chain
    m.box((0.03, 0.06, 0.05), at=att + Vector((0.065, 0.02, 0.03)), color="#1c1c1c", mat="metal", bevel=0.006)                   # sight
    b.props.append(m.finish())
    b.pp.update(grip=c + Vector((0, 0.05, 0)), fore=c + Vector((0, -0.2, 0)), butt=base, muzzle=mouth, m_base=base, m_mid=c, m_att=att)
    b._set_muzzle(tuple(mouth))


class MortarHum(Hum):
    BASE = (0.10, -0.50, 0.075)
    AIM = Vector((0, -0.423, 0.906))

    def emplaced(self, p, jolt=0.0):
        pos = Vector(self.S(self.BASE)) + Vector((0, 0, -0.03 * jolt))
        self.prop(p, "prop_r", self.pp["m_base"], pos, rx(-3 * jolt) @ self.AIM, (0, 0.906, 0.423))

    def kneel(self, p, t, duck=0.0):
        br = math.sin(TAU * t * 2)
        self.crouch(p, 0.86 + 0.06 * duck, 20 + 22 * duck)
        self.spine(p, pitch=22 + 20 * duck + br, yaw=-8)
        self.head(p, -12 + 26 * duck, 8 * math.sin(TAU * t) * (1 - duck), 0)

    def idle(self, p, t):
        self.kneel(p, t)
        self.emplaced(p)
        self.hand(p, "l", p.point("prop_r", self.pp["m_att"]) + Vector((0.03, 0, 0.03)), Vector((-0.6, -0.5, 0.5)), Vector((-0.6, 0.2, -0.7)), pole=Vector((0.7, 0.3, -0.5)))
        self.grip(p, "l", 0.8)
        self.reach(p, "r", p.point("spine_01", self.S((-0.22, -0.22, 0.72))))
        self.grip(p, "r", 0.4, 0.2)
        self.park(p, "prop_l")

    def fire(self, p, t):
        """Drop the bomb down the tube, duck and cover, the tube kicks."""
        load = ramp(t, 0.02, 0.22) * (1 - ramp(t, 0.30, 0.40))
        duck = ramp(t, 0.30, 0.42) * (1 - ramp(t, 0.72, 0.92))
        jolt = kick(t, 0.44, 0.03, 0.2)
        self.kneel(p, t, duck)
        self.emplaced(p, jolt)
        mouth = p.point("prop_r", self.pp["muzzle"])
        rest = p.point("spine_01", self.S((-0.22, -0.22, 0.72)))
        ear_r = p.h("head") + p.q("head") @ self.S((-0.10, -0.02, 0.09))
        ear_l = p.h("head") + p.q("head") @ self.S((0.10, -0.02, 0.09))
        tgt = rest.lerp(mouth + Vector((-0.02, 0.02, 0.10)), load).lerp(ear_r, duck)
        self.hand(p, "r", tgt, Vector((0.5, -0.3, 0.8)) if duck < 0.5 else Vector((0.2, 0.2, 0.95)), Vector((1, 0, 0)) if duck > 0.5 else Vector((0.2, -0.3, -0.9)), pole=Vector((-0.8, 0.4, -0.3)))
        self.grip(p, "r", 0.6 * (1 - duck) + 0.1, 0.3)
        hold = p.point("prop_r", self.pp["m_att"]) + Vector((0.03, 0, 0.03))
        self.hand(p, "l", hold.lerp(ear_l, duck), Vector((-0.6, -0.5, 0.5)) if duck < 0.5 else Vector((-0.2, 0.2, 0.95)), Vector((-0.6, 0.2, -0.7)) if duck < 0.5 else Vector((-1, 0, 0)), pole=Vector((0.8, 0.4, -0.3)))
        self.grip(p, "l", 0.8 * (1 - duck) + 0.1)
        self.park(p, "prop_l")

    def shouldered(self, p):
        q = p.q("spine_03")
        pos = p.h("upperarm_r") + q @ self.S((0.02, 0.0, 0.075))
        self.prop(p, "prop_r", self.pp["m_mid"], pos, q @ Vector((0.05, -0.97, 0.22)), q @ Vector((0, 0.2, -1)))
        self.hand(p, "r", p.point("prop_r", self.pp["fore"]) + Vector((0, 0, 0.03)), q @ Vector((0.6, -0.2, 0.75)), q @ Vector((0, 0.2, -1)), pole=Vector((-0.9, 0.2, -0.4)))
        self.grip(p, "r", 0.9)
        self.park(p, "prop_l")

    def move(self, p, t):
        self.weapon = "none"
        Hum.move(self, p, t)
        self.shouldered(p)

    def death(self, p, t):
        Hum.death(self, p, t)
        tip = ramp(t, 0.1, 0.5)
        pos = Vector(self.S(self.BASE))
        self.prop(p, "prop_r", self.pp["m_base"], pos, ry(70 * tip) @ self.AIM, (0, 0.906, 0.423))
        self.arms_free(p, t, 0.1)
        self.park(p, "prop_l")

    def carry(self, p):
        self.shouldered(p)
        self.reach(p, "l", p.point("spine_03", self.S((0.26, -0.12, 0.95))))

    def dig(self, p, t):
        self.weapon = "rifle"
        Hum.dig(self, p, t)
        self.weapon = "none"


class HexerHum(Hum):
    def fire(self, p, t):
        return self.staff_cast(p, t)


INF = [("idle", "idle", 4.0, True, 2), ("move", "move", 1.0, True, 1), ("fire", "fire", 1.2, True, 1), ("death", "death", 1.4, False, 1),
       ("dig", "dig", 1.3, True, 1), ("enter", "enter", 1.1, False, 1), ("emerge", "emerge", 1.3, False, 1)]


def build(kind, bake=True, preview=False):
    L.reset()
    if kind == "commander":
        name = "cc_commander"
        b = Body(macro=dict(gender=1.0, age=0.55, muscle=0.6, weight=0.45, height=0.6, race=U.RACE["skin_a"]), skin="skin_a", seed=901)
        commander_armour(b)
        tablet_prop(b)
        hum = None
        cls, weapon = Hum, "tablet"
        actions = [("idle", "idle", 4.0, True, 2), ("move", "move", 1.0, True, 1), ("fire", "fire", 1.2, True, 1), ("death", "death", 1.4, False, 1)]
        shots = [("idle", 0, 0), ("idle", 30, 120), ("idle", 60, 240), ("move", 6, 0), ("move", 18, 90), ("fire", 10, 0), ("fire", 20, 200), ("death", 41, 30)]
    elif kind == "hexer":
        name = "ub_hexer"
        v = HEXER
        b = Body(macro=dict(gender=1.0, age=v["age"], muscle=v["muscle"], weight=v["weight"], height=v["height"], race=U.RACE[v["skin"]]), skin=v["skin"], seed=666)
        U.dress(b, v)
        hexer_extras(b)
        b.staff(crystal="#c04cff")
        b.shovel()
        cls, weapon = HexerHum, "staff"
        actions = INF + [("curse", "curse", 2.0, False, 1)]
        shots = [("idle", 0, 0), ("idle", 30, 120), ("move", 6, 0), ("move", 20, 240), ("fire", 18, 0), ("curse", 24, 0), ("curse", 36, 90), ("death", 41, 30)]
    else:
        name = "ub_mortar"
        v = MORTAR
        b = Body(macro=dict(gender=1.0, age=v["age"], muscle=v["muscle"], weight=v["weight"], height=v["height"], race=U.RACE[v["skin"]]), skin=v["skin"], seed=1234)
        U.dress(b, v)
        mortar_prop(b)
        b.shovel()
        cls, weapon = MortarHum, "none"
        actions = [("idle", "idle", 4.0, True, 2), ("move", "move", 0.9, True, 1), ("fire", "fire", 2.4, True, 1), ("death", "death", 1.4, False, 1),
                   ("dig", "dig", 1.3, True, 1), ("enter", "enter", 1.1, False, 1), ("emerge", "emerge", 1.3, False, 1)]
        shots = [("idle", 0, 0), ("idle", 30, 120), ("move", 6, 0), ("move", 18, 240), ("fire", 14, 0), ("fire", 32, 60), ("fire", 40, 200), ("death", 41, 30)]
    objs = b.finish(name, tex=1024, bake=bake)
    baker = L.Baker(b.arm)
    hum = cls(baker.rig, weapon=weapon, props=b.pp)
    for an, meth, secs, loop, step in actions:
        baker.bake(an, getattr(hum, meth), secs, loop=loop, step=step)
    L.export_glb(os.path.join(L.OUT, name + ".glb"), objs)
    if preview:
        L.preview_stage()
        made = L.lineup(b.arm, baker, shots, spacing=1.5)
        L.render(os.path.join(L.PREVIEW, name + "_game.png"), res=(1920, 420), ortho=13.5, target=(0, 0, 0.75))
        L.render(os.path.join(L.PREVIEW, name + "_close.png"), res=(1920, 900), ortho=6.6, target=(-2.5, -2.5, 0.85))
        L.clear_lineup(b.arm, made)


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    kinds = [a for a in args if not a.startswith("--")] or ["commander", "hexer", "mortar"]
    for kd in kinds:
        build(kd, bake="--nobake" not in args, preview="--preview" in args)
