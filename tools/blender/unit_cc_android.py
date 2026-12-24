# cc_android: Concord line android (original design), hard-surface, with a laser rifle.
#   blender -b --python tools/blender/unit_cc_android.py -- [--preview] [--nobake]
# Output: assets/units/cc_android.glb
import sys, os, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bpy
from mathutils import Vector, Matrix
import unit_lib as L
from unit_lib import MB, lin, mulc, rot_to
from unit_anim import Hum

K = 1.13  # 1.9 m tall
WHITE, GREY, DARK, BLACK = "#c4c8cc", "#8d9399", "#2b2e33", "#16181b"
ORANGE, CYAN, STEEL = "#d2621a", "#39d9ff", "#7d8288"

# MPFB game_engine joints (left side), so unit_anim's humanoid code drives this rig unchanged
J = {
    "Root": ((0, 0, 0), (0, 0.03, 0)),
    "pelvis": ((0, -0.013, 0.874), (0, 0.025, 0.953)),
    "spine_01": ((0, 0.025, 0.953), (0, 0.01, 1.02)),
    "spine_02": ((0, 0.01, 1.02), (0, 0.008, 1.095)),
    "spine_03": ((0, 0.008, 1.095), (0, 0.019, 1.239)),
    "clavicle_l": ((0.023, -0.022, 1.342), (0.185, -0.019, 1.33)),
    "upperarm_l": ((0.185, -0.019, 1.33), (0.345, -0.02, 1.14)),
    "lowerarm_l": ((0.345, -0.02, 1.14), (0.465, -0.183, 1.016)),
    "hand_l": ((0.465, -0.183, 1.016), (0.476, -0.209, 1.0)),
    "middle_01_l": ((0.509, -0.26, 0.964), (0.516, -0.28, 0.938)),
    "thumb_01_l": ((0.466, -0.227, 1.008), (0.445, -0.248, 0.999)),
    "neck_01": ((0, -0.005, 1.414), (0, -0.03, 1.49)),
    "head": ((0, -0.03, 1.49), (0, -0.03, 1.65)),
    "thigh_l": ((0.105, -0.005, 0.866), (0.143, -0.037, 0.474)),
    "calf_l": ((0.143, -0.037, 0.474), (0.175, -0.022, 0.069)),
    "foot_l": ((0.175, -0.022, 0.069), (0.18, -0.139, 0.009)),
    "ball_l": ((0.18, -0.139, 0.009), (0.178, -0.205, 0.012)),
}
PARENT = {"pelvis": "Root", "spine_01": "pelvis", "spine_02": "spine_01", "spine_03": "spine_02", "clavicle": "spine_03", "upperarm": "clavicle",
          "lowerarm": "upperarm", "hand": "lowerarm", "middle_01": "hand", "thumb_01": "hand", "neck_01": "spine_03", "head": "neck_01",
          "thigh": "pelvis", "calf": "thigh", "foot": "calf", "ball": "foot"}


def P(n):
    """Rest head of bone n (either side), scaled."""
    if n.endswith("_r"):
        h = J[n[:-2] + "_l"][0]
        return Vector((-h[0], h[1], h[2])) * K
    return Vector(J[n][0]) * K


def T(n):
    if n.endswith("_r"):
        h = J[n[:-2] + "_l"][1]
        return Vector((-h[0], h[1], h[2])) * K
    return Vector(J[n][1]) * K


def bones():
    out = [("Root", None, (0, 0, 0), (0, 0.03, 0))]
    order = ["pelvis", "spine_01", "spine_02", "spine_03", "neck_01", "head"]
    for n in order:
        out.append((n, PARENT[n], tuple(P(n)), tuple(T(n))))
    for s in ("_l", "_r"):
        for n in ("clavicle", "upperarm", "lowerarm", "hand", "middle_01", "thumb_01", "thigh", "calf", "foot", "ball"):
            par = PARENT[n]
            par = par if par in ("pelvis", "spine_03") else par + s
            out.append((n + s, par, tuple(P(n + s)), tuple(T(n + s))))
    g = Vector((-0.5, -0.2, 1.0))
    out.append(("prop_r", "Root", tuple(g), tuple(g + Vector((0, -0.2, 0)))))
    out.append(("prop_l", "Root", (0.6, -0.2, 1.0), (0.6, -0.2, 1.2)))
    out.append(("muzzle", "prop_r", tuple(g + Vector((0, -0.78 * K, 0.075 * K))), tuple(g + Vector((0, -0.86 * K, 0.075 * K)))))
    return out


def seg_box(m, a, b, w, d, t0=0.0, t1=1.0, shift=(0, 0, 0), taper=None, **kw):
    """Box along the segment a->b (its length axis), width w across, depth d front-back."""
    a, b = Vector(a), Vector(b)
    p0, p1 = a.lerp(b, t0), a.lerp(b, t1)
    ln = (p1 - p0).length
    z = (p1 - p0).normalized()
    x = Vector((0, -1, 0)).cross(z)
    if x.length < 1e-4:
        x = Vector((1, 0, 0))
    x.normalize()
    y = z.cross(x)
    rot = Matrix((x, y, z)).transposed().to_4x4()
    c = (p0 + p1) / 2 + rot.to_3x3() @ Vector(shift)
    return m.box((w, d, ln), at=c, rot=rot, taper=taper, **kw)


def build_android(m):
    k = K
    # ---- pelvis and waist ----
    m.set(bone="pelvis", reg="core", mat="panel")
    pc = P("pelvis") + Vector((0, 0.01, -0.02 * k))
    m.box((0.26 * k, 0.17 * k, 0.13 * k), at=pc, color=DARK, mat="paint", bevel=0.02)
    m.box((0.14 * k, 0.05 * k, 0.15 * k), at=pc + Vector((0, -0.085 * k, -0.02 * k)), color=WHITE, bevel=0.015, taper=(0.6, 1))
    m.box((0.28 * k, 0.12 * k, 0.05 * k), at=pc + Vector((0, 0.0, 0.07 * k)), color=GREY, bevel=0.012)
    for sg in (1, -1):
        m.box((0.05 * k, 0.15 * k, 0.12 * k), at=pc + Vector((0.14 * k * sg, 0.0, 0.0)), color=WHITE, bevel=0.015)
        m.box((0.03 * k, 0.07 * k, 0.09 * k), at=pc + Vector((0.165 * k * sg, 0.05 * k, -0.01 * k)), color=DARK, mat="paint", bevel=0.008)  # hip pouch / cell
    # exposed spine actuators
    s1, s3 = P("spine_01"), P("spine_03")
    m.tube(s1 + Vector((0, 0.02, -0.03)), s3, 0.055 * k, segs=10, color=BLACK, mat="rubber", bone="spine_01")
    for i in range(5):
        c = s1.lerp(s3, 0.1 + i * 0.2)
        m.tube(c - Vector((0, 0, 0.008)), c + Vector((0, 0, 0.008)), 0.064 * k, segs=10, color=DARK, mat="rubber", bone="spine_01" if i < 3 else "spine_02")
    for sg in (1, -1):
        a = s1 + Vector((0.085 * k * sg, -0.02, -0.02))
        b = s3 + Vector((0.10 * k * sg, -0.03, 0.0))
        m.tube(a, a.lerp(b, 0.55), 0.016 * k, segs=6, color=DARK, mat="paint", bone="spine_01")
        m.tube(a.lerp(b, 0.5), b, 0.009 * k, segs=6, color=STEEL, mat="metal", bone="spine_02")
        a = s1 + Vector((0.06 * k * sg, 0.07 * k, -0.02))
        b = s3 + Vector((0.07 * k * sg, 0.09 * k, 0.0))
        m.tube(a, b, 0.012 * k, segs=6, color=BLACK, mat="rubber", bone="spine_02")
    # ---- chest ----
    m.set(bone="spine_03", reg="core", mat="panel")
    cc = P("spine_03") + Vector((0, 0.0, 0.15 * k))
    m.box((0.40 * k, 0.25 * k, 0.30 * k), at=cc, color=WHITE, bevel=0.035, taper=(1.12, 1.0))
    m.box((0.30 * k, 0.06 * k, 0.20 * k), at=cc + Vector((0, -0.13 * k, 0.03 * k)), color=WHITE, bevel=0.02, taper=(1.15, 1))          # chest plate
    m.box((0.31 * k, 0.03 * k, 0.045 * k), at=cc + Vector((0, -0.135 * k, -0.10 * k)), color=DARK, mat="paint", bevel=0.008)        # intake slot
    m.box((0.085 * k, 0.012 * k, 0.03 * k), at=cc + Vector((0.09 * k, -0.163 * k, 0.07 * k)), color=ORANGE, mat="paint")            # unit marking
    m.box((0.02 * k, 0.012 * k, 0.02 * k), at=cc + Vector((-0.11 * k, -0.163 * k, 0.08 * k)), color=CYAN, mat="glow")
    m.box((0.36 * k, 0.03 * k, 0.03 * k), at=cc + Vector((0, 0.0, 0.16 * k)), color=GREY, bevel=0.008)                              # collar
    # power pack
    bp = cc + Vector((0, 0.165 * k, 0.0))
    m.box((0.28 * k, 0.10 * k, 0.30 * k), at=bp, color=DARK, mat="paint", bevel=0.02)
    for sg in (1, -1):
        m.tube(bp + Vector((0.08 * k * sg, 0.05 * k, -0.13 * k)), bp + Vector((0.08 * k * sg, 0.05 * k, 0.12 * k)), 0.045 * k, segs=10, color=GREY)
        m.tube(bp + Vector((0.08 * k * sg, 0.05 * k, 0.12 * k)), bp + Vector((0.08 * k * sg, 0.05 * k, 0.15 * k)), 0.03 * k, segs=8, color=ORANGE, mat="paint")
    for i in range(5):
        m.box((0.05 * k, 0.045 * k, 0.012 * k), at=bp + Vector((0, 0.065 * k, -0.10 * k + i * 0.05 * k)), color=STEEL, mat="metal")   # heat sink fins
    m.box((0.03 * k, 0.012 * k, 0.012 * k), at=bp + Vector((0, 0.052 * k, 0.14 * k)), color=CYAN, mat="glow")
    # ---- neck and head ----
    m.set(bone="neck_01", reg="head", mat="rubber")
    m.tube(P("neck_01") + Vector((0, 0, -0.03)), P("head") + Vector((0, 0.01, 0.02)), 0.042 * k, segs=8, color=BLACK)
    for sg in (1, -1):
        m.tube(P("neck_01") + Vector((0.035 * k * sg, 0.035 * k, -0.02)), P("head") + Vector((0.04 * k * sg, 0.04 * k, 0.04)), 0.01 * k, segs=5, color=DARK)
    m.set(bone="head", reg="head", mat="panel")
    hc = P("head") + Vector((0, -0.01 * k, 0.085 * k))
    m.box((0.16 * k, 0.21 * k, 0.15 * k), at=hc, color=WHITE, bevel=0.03, taper=(0.82, 0.9))
    m.box((0.165 * k, 0.10 * k, 0.07 * k), at=hc + Vector((0, 0.06 * k, 0.045 * k)), color=GREY, bevel=0.015)                      # rear cowl
    m.box((0.13 * k, 0.03 * k, 0.085 * k), at=hc + Vector((0, -0.105 * k, -0.005 * k)), color=BLACK, mat="lens", bevel=0.008)     # face plate
    m.box((0.115 * k, 0.012 * k, 0.014 * k), at=hc + Vector((0, -0.123 * k, 0.012 * k)), color=CYAN, mat="glow")                  # visor slit
    m.cyl(0.016 * k, 0.012 * k, at=hc + Vector((0.035 * k, -0.123 * k, -0.025 * k)), axis=(0, 1, 0), segs=8, color=BLACK, mat="lens")
    m.box((0.02 * k, 0.012 * k, 0.012 * k), at=hc + Vector((-0.03 * k, -0.123 * k, -0.027 * k)), color="#ff3b28", mat="glow")
    for sg in (1, -1):
        m.cyl(0.04 * k, 0.03 * k, at=hc + Vector((0.085 * k * sg, 0.01 * k, -0.01 * k)), axis=(1, 0, 0), segs=10, color=DARK, mat="paint")
    m.tube(hc + Vector((0.075 * k, 0.05 * k, 0.05 * k)), hc + Vector((0.085 * k, 0.07 * k, 0.24 * k)), 0.005 * k, segs=4, color=BLACK, mat="rubber")
    m.box((0.05 * k, 0.07 * k, 0.02 * k), at=hc + Vector((0, 0.0, 0.08 * k)), color=DARK, mat="paint", bevel=0.006)                # top sensor ridge
    # ---- arms ----
    for s, sg in (("l", 1), ("r", -1)):
        sh, el, wr = P("upperarm_" + s), P("lowerarm_" + s), P("hand_" + s)
        rg = "arm_" + s
        m.set(bone="clavicle_" + s, reg="core", mat="paint")
        m.sphere(0.062 * k, at=sh, segs=10, rings=6, color=DARK)
        m.set(bone="upperarm_" + s, reg=rg, mat="panel")
        # pauldron
        m.sphere(0.092 * k, at=sh + Vector((0.02 * k * sg, 0, 0.03 * k)), scale=(1.0, 1.05, 0.8), segs=10, rings=6, color=WHITE)
        m.box((0.03 * k, 0.12 * k, 0.012 * k), at=sh + Vector((0.07 * k * sg, 0, 0.085 * k)), color=ORANGE if s == "l" else GREY, mat="paint")
        m.tube(sh, el, 0.036 * k, segs=8, color=BLACK, mat="rubber")
        seg_box(m, sh, el, 0.095 * k, 0.10 * k, 0.28, 0.82, shift=(0, 0, 0), color=WHITE, bevel=0.018, taper=(0.85, 0.85))
        m.cyl(0.046 * k, 0.085 * k, at=el, axis=(0.4 * sg, 0.9, 0.1), segs=10, color=DARK, mat="paint")
        m.set(bone="lowerarm_" + s, reg=rg, mat="panel")
        m.tube(el, wr, 0.03 * k, segs=8, color=BLACK, mat="rubber")
        seg_box(m, el, wr, 0.085 * k, 0.095 * k, 0.15, 0.85, color=WHITE, bevel=0.016, taper=(0.72, 0.72))
        seg_box(m, el, wr, 0.09 * k, 0.03 * k, 0.55, 0.66, shift=(0, 0.04 * k, 0), color=DARK, mat="paint")
        m.tube(el.lerp(wr, 0.86), el.lerp(wr, 0.97), 0.036 * k, segs=8, color=GREY)
        m.set(bone="hand_" + s, reg=rg, mat="paint")
        mid, th = P("middle_01_" + s), P("thumb_01_" + s)
        f = (mid - wr).normalized()
        seg_box(m, wr, mid, 0.075 * k, 0.03 * k, 0.1, 1.0, color=DARK, bevel=0.008)
        seg_box(m, mid, mid + f * 0.085 * k, 0.07 * k, 0.026 * k, 0.0, 1.0, color=BLACK, mat="rubber", bevel=0.008)
        m.tube(th, th + (th - wr).normalized() * 0.05 * k + f * 0.03 * k, 0.012 * k, segs=5, color=BLACK, mat="rubber")
    # ---- legs ----
    for s, sg in (("l", 1), ("r", -1)):
        hp, kn, an, bl = P("thigh_" + s), P("calf_" + s), P("foot_" + s), P("ball_" + s)
        rg = "leg_" + s
        m.set(bone="pelvis", reg="core", mat="paint")
        m.sphere(0.07 * k, at=hp, segs=10, rings=6, color=DARK)
        m.set(bone="thigh_" + s, reg=rg, mat="panel")
        m.tube(hp, kn, 0.05 * k, segs=8, color=BLACK, mat="rubber")
        seg_box(m, hp, kn, 0.125 * k, 0.07 * k, 0.12, 0.86, shift=(0, -0.045 * k, 0), color=WHITE, bevel=0.02, taper=(0.75, 1))     # front plate
        seg_box(m, hp, kn, 0.05 * k, 0.12 * k, 0.15, 0.8, shift=(0.055 * k * sg, 0.005 * k, 0), color=WHITE, bevel=0.015, taper=(1, 0.75))  # outer plate
        seg_box(m, hp, kn, 0.10 * k, 0.05 * k, 0.2, 0.75, shift=(0, 0.045 * k, 0), color=GREY, bevel=0.012)
        m.cyl(0.058 * k, 0.11 * k, at=kn, axis=(1, 0, 0), segs=10, color=DARK, mat="paint")
        m.box((0.09 * k, 0.04 * k, 0.10 * k), at=kn + Vector((0, -0.06 * k, 0.0)), color=WHITE, bevel=0.015)                         # knee cap
        m.set(bone="calf_" + s, reg=rg, mat="panel")
        m.tube(kn, an, 0.04 * k, segs=8, color=BLACK, mat="rubber")
        seg_box(m, kn, an, 0.105 * k, 0.085 * k, 0.14, 0.86, shift=(0, -0.025 * k, 0), color=WHITE, bevel=0.02, taper=(0.68, 0.8))
        seg_box(m, kn, an, 0.085 * k, 0.07 * k, 0.1, 0.6, shift=(0, 0.05 * k, 0), color=GREY, bevel=0.015, taper=(0.6, 0.7))        # calf actuator housing
        m.tube(kn.lerp(an, 0.55) + Vector((0, 0.05 * k, 0)), an + Vector((0, 0.05 * k, 0.02 * k)), 0.011 * k, segs=6, color=STEEL, mat="metal")
        if s == "r":
            seg_box(m, kn, an, 0.108 * k, 0.03 * k, 0.3, 0.37, shift=(0, -0.055 * k, 0), color=ORANGE, mat="paint")
        m.sphere(0.045 * k, at=an, segs=8, rings=5, color=DARK, mat="paint")
        m.set(bone="foot_" + s, reg=rg, mat="paint")
        m.box((0.10 * k, 0.17 * k, 0.07 * k), at=Vector((an.x, an.y - 0.03 * k, 0.037 * k)), color=DARK, bevel=0.015)
        m.box((0.085 * k, 0.07 * k, 0.05 * k), at=Vector((an.x, an.y + 0.065 * k, 0.045 * k)), color=GREY, mat="panel", bevel=0.012)   # heel
        m.box((0.105 * k, 0.10 * k, 0.03 * k), at=Vector((an.x, an.y - 0.06 * k, 0.085 * k)), color=WHITE, mat="panel", bevel=0.01)    # instep plate
        m.set(bone="ball_" + s)
        m.box((0.105 * k, 0.095 * k, 0.055 * k), at=Vector((bl.x, bl.y - 0.035 * k, 0.03 * k)), color=DARK, bevel=0.015)
        m.box((0.11 * k, 0.06 * k, 0.03 * k), at=Vector((bl.x, bl.y - 0.04 * k, 0.06 * k)), color=WHITE, mat="panel", bevel=0.01)
    # ---- severed-joint stubs (torn cabling) ----
    for rg, bn, nx, par, rad in (("arm_l", "upperarm_l", "lowerarm_l", "spine_03", 0.04), ("arm_r", "upperarm_r", "lowerarm_r", "spine_03", 0.04),
                                 ("leg_l", "thigh_l", "calf_l", "pelvis", 0.055), ("leg_r", "thigh_r", "calf_r", "pelvis", 0.055), ("head", "neck_01", "head", "spine_03", 0.035)):
        p = P(bn)
        d = (P(nx) - p).normalized()
        for bone, reg, sgn in ((par, "core", 1), (bn, rg, -1)):
            m.cyl(rad * k, 0.02 * k, at=p + d * 0.01 * sgn, axis=d, segs=8, color=BLACK, mat="rubber", bone=bone, reg=reg)
            for i in range(3):
                o = Vector((math.cos(i * 2.1), math.sin(i * 2.1), 0)) * rad * 0.5 * k
                o = rot_to(d).to_3x3() @ o
                m.tube(p + o, p + o + d * sgn * 0.035 * k, 0.006 * k, segs=4, color=["#b0642a", "#2a6ab0", "#b0a02a"][i], mat="matte", bone=bone, reg=reg)


def laser_rifle(m):
    k = K
    o = Vector((-0.5, -0.2, 1.0))
    Pp = lambda x, y, z: (o.x + x * k, o.y + y * k, o.z + z * k)
    m.set(bone="prop_r", reg="prop_rifle", mat="paint", color=DARK)
    m.box((0.055 * k, 0.46 * k, 0.085 * k), at=Pp(0, -0.06, 0.075), color=DARK, bevel=0.012)                                   # receiver
    m.box((0.06 * k, 0.30 * k, 0.035 * k), at=Pp(0, -0.10, 0.125), color=WHITE, mat="panel", bevel=0.01)                        # top shroud
    m.extrude_profile([(0.02 * k, 0.0), (-0.02 * k, 0.01 * k), (-0.03 * k, 0.04 * k), (0.015 * k, 0.04 * k), (0.045 * k, -0.07 * k), (0.012 * k, -0.085 * k)], 0.034 * k, at=o, color=BLACK, mat="rubber")
    m.extrude_profile([(0.17 * k, 0.115 * k), (0.17 * k, 0.03 * k), (0.31 * k, 0.0), (0.33 * k, 0.0), (0.33 * k, 0.10 * k), (0.30 * k, 0.115 * k)], 0.045 * k, at=o, color=DARK)   # stock
    m.box((0.05 * k, 0.11 * k, 0.07 * k), at=Pp(0, 0.10, 0.005), color=GREY, mat="panel", bevel=0.01)                           # power cell
    m.box((0.052 * k, 0.03 * k, 0.072 * k), at=Pp(0, 0.10, 0.005), color=ORANGE)
    m.box((0.012 * k, 0.05 * k, 0.012 * k), at=Pp(0.03, 0.10, 0.02), color=CYAN, mat="glow")                                    # charge indicator
    m.box((0.04 * k, 0.10 * k, 0.045 * k), at=Pp(0, -0.26, 0.035), color=BLACK, mat="rubber", bevel=0.01)                       # foregrip
    # emitter barrel with cooling rings
    m.tube(Pp(0, -0.29, 0.075), Pp(0, -0.74, 0.075), 0.02 * k, segs=10, color=STEEL, mat="metal")
    for i in range(6):
        y = -0.36 - i * 0.055
        m.tube(Pp(0, y, 0.075), Pp(0, y - 0.018, 0.075), 0.032 * k, segs=10, color=DARK)
    m.tube(Pp(0, -0.74, 0.075), Pp(0, -0.775, 0.075), 0.028 * k, segs=10, color=BLACK, mat="lens")
    m.tube(Pp(0, -0.772, 0.075), Pp(0, -0.782, 0.075), 0.017 * k, segs=8, color=CYAN, mat="glow")
    # optic
    m.box((0.035 * k, 0.12 * k, 0.04 * k), at=Pp(0, -0.05, 0.165), color=BLACK, bevel=0.008)
    m.cyl(0.015 * k, 0.01 * k, at=Pp(0, -0.112, 0.165), axis=(0, 1, 0), segs=8, color="#20405a", mat="lens")
    return dict(grip=Vector(Pp(0, 0, 0)), fore=Vector(Pp(0, -0.27, 0.04)), butt=Vector(Pp(0, 0.33, 0.06)), muzzle=Vector(Pp(0, -0.78, 0.075)))


ACTIONS = [("idle", "idle", 4.0, True, 2), ("move", "move", 0.85, True, 1), ("fire", "fire", 0.8, True, 1), ("death", "death", 1.4, False, 1),
           ("enter", "enter", 1.1, False, 1), ("emerge", "emerge", 1.3, False, 1)]


def build(bake=True, preview=False, name="cc_android", tex=2048):
    L.reset()
    arm = L.make_armature(name, bones())
    m = MB("android")
    build_android(m)
    pp = laser_rifle(m)
    ob = m.finish(sharp_deg=32)
    objs = L.finalize(arm, [ob], name, tex=tex, bake=bake)
    baker = L.Baker(arm)
    hum = Hum(baker.rig, weapon="rifle", robot=True, props=pp)
    for an, meth, secs, loop, step in ACTIONS:
        baker.bake(an, getattr(hum, meth), secs, loop=loop, step=step)
    L.export_glb(os.path.join(L.OUT, name + ".glb"), objs)
    if preview:
        L.preview_stage()
        shots = [("idle", 0, 0), ("idle", 30, 120), ("idle", 60, 240), ("move", 4, 0), ("move", 14, 90), ("fire", 0, 0), ("fire", 2, 200), ("death", 41, 30)]
        made = L.lineup(arm, baker, shots, spacing=1.7)
        L.render(os.path.join(L.PREVIEW, name + "_game.png"), res=(1920, 420), ortho=15.0, target=(0, 0, 0.85))
        L.render(os.path.join(L.PREVIEW, name + "_close.png"), res=(1920, 900), ortho=7.4, target=(-2.8, -2.8, 0.95))
        L.clear_lineup(arm, made)


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    build(bake="--nobake" not in args, preview="--preview" in args)
