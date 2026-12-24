# Procedural animation for every humanoid unit (MPFB game_engine rig and the android's matching rig).
# All motion is authored as IK targets in armature space (front = -Y, left = +X, up = +Z) and baked
# to FK keys by unit_lib.Baker. Lengths are authored for the default 1.66 m MPFB body and scaled by
# the rig's hip height, so the same code drives short humans and the taller android.
import math
from mathutils import Vector, Matrix, Quaternion
from unit_lib import rx, ry, rz, lerp, smooth, ramp, Pose

TAU = math.pi * 2


def aimq(fwd, up=(0, 0, 1)):
    """Rotation taking the rest axes (-Y forward, +Z up) to fwd/up."""
    f = Vector(fwd).normalized()
    yn = -f
    x = yn.cross(Vector(up))
    if x.length < 1e-5:
        x = Vector((1, 0, 0))
    x.normalize()
    z = x.cross(yn)
    return Matrix((x, yn, z)).transposed().to_quaternion()


def vmix(a, b, t):
    return Vector(a).lerp(Vector(b), t)


def kick(t, t0, rise=0.03, fall=0.09):
    d = t - t0
    if d < 0:
        return 0.0
    if d < rise:
        return d / rise
    return math.exp(-(d - rise) / fall)


class Hum:
    def __init__(self, rig, weapon="rifle", robot=False, props=None):
        self.r = rig
        self.weapon = weapon
        self.robot = robot
        self.hip = rig.head["pelvis"].copy()
        self.k = self.hip.z / 0.874
        self.ank = {s: rig.head["foot_" + s].copy() for s in "lr"}
        self.sh = {s: rig.head["upperarm_" + s].copy() for s in "lr"}
        self.frame = {}
        self.palm = {}
        self.curl_axis = {}
        for s in "lr":
            w = rig.head["hand_" + s]
            f = (rig.head["middle_01_" + s] - w)
            fl = f.length
            f.normalize()
            t = (rig.head["thumb_01_" + s] - w).normalized()
            n = f.cross(t) if s == "l" else t.cross(f)
            n.normalize()
            b = f.cross(n)
            self.frame[s] = Matrix((f, n, b)).transposed()
            self.palm[s] = f * (fl * 0.85) + n * (0.022 * self.k)
            self.curl_axis[s] = (f.cross(n).normalized(), t.cross(n).normalized())
        # prop points in rest space (set by the builder): dict name -> Vector
        self.pp = props or {}

    def S(self, v):
        return Vector(v) * self.k

    # ---- body parts -------------------------------------------------------------------------
    def pelvis(self, p, off=(0, 0, 0), q=None):
        p.move("pelvis", self.S(off))
        if q is not None:
            p.rot("pelvis", q)

    def spine(self, p, pitch=0.0, roll=0.0, yaw=0.0):
        q = rz(yaw / 3) @ ry(roll / 3) @ rx(pitch / 3)
        for b in ("spine_01", "spine_02", "spine_03"):
            p.rot(b, q)

    def head(self, p, pitch=0.0, yaw=0.0, roll=0.0):
        p.rot("neck_01", rz(yaw * 0.4) @ ry(roll * 0.4) @ rx(pitch * 0.4))
        p.rot("head", rz(yaw * 0.6) @ ry(roll * 0.6) @ rx(pitch * 0.6))

    def foot(self, p, s, pos, pitch=0.0, yaw=0.0, knee=None, absq=None):
        """pos: ankle target relative to the rest ankle (scaled). pitch>0 = toes down."""
        sgn = 1 if s == "l" else -1
        tgt = self.ank[s] + self.S(pos)
        if knee is None:
            knee = rz(yaw) @ Vector((0.25 * sgn, -1, 0.1))
        q = absq if absq is not None else (rz(yaw) @ rx(pitch))
        p.ik("thigh_" + s, "calf_" + s, "foot_" + s, tgt, knee, end_q=q)

    def hand(self, p, s, pos, f, n, pole=None):
        """Put the palm centre at pos with fingers along f and the palm facing n."""
        f = Vector(f).normalized()
        n = Vector(n)
        n = (n - f * n.dot(f)).normalized()
        b = f.cross(n)
        q = (Matrix((f, n, b)).transposed() @ self.frame[s].inverted()).to_quaternion()
        wrist = Vector(pos) - q @ self.palm[s]
        if pole is None:
            pole = Vector((0.5 if s == "l" else -0.5, 0.3, -0.8))
        p.ik("upperarm_" + s, "lowerarm_" + s, "hand_" + s, wrist, pole, end_q=q)

    def reach(self, p, s, wrist, pole=None, twist=None):
        """Free arm: wrist to a point, hand follows the forearm."""
        if pole is None:
            pole = Vector((0.5 if s == "l" else -0.5, 0.4, -0.7))
        p.Qabs.pop("hand_" + s, None)
        p.ik("upperarm_" + s, "lowerarm_" + s, "hand_" + s, wrist, pole)
        if twist is not None:
            p.rot("hand_" + s, twist)

    def grip(self, p, s, curl=1.0, thumb=0.5):
        a, at = self.curl_axis[s]
        if not self.r.has("index_01_" + s):
            return
        for fn in ("index", "middle", "ring", "pinky"):
            for i, k in ((1, 0.9), (2, 1.2), (3, 0.7)):
                p.rot("%s_%02d_%s" % (fn, i, s), Quaternion(a, curl * k))
        p.rot("thumb_01_" + s, Quaternion(at, thumb * 0.6))
        p.rot("thumb_02_" + s, Quaternion(at, thumb * 0.4))

    def prop(self, p, bone, at_point, pos, fwd, up=(0, 0, 1)):
        """Place a prop bone so that its rest-space point `at_point` lands on pos."""
        q = aimq(fwd, up)
        head = Vector(pos) - q @ (Vector(at_point) - self.r.head[bone])
        p.place(bone, head, q)
        return q

    def park(self, p, bone):
        """Hide an unused prop inside the ground under the unit."""
        if self.r.has(bone):
            p.place(bone, self.r.head[bone] + Vector((0, 0, -3.0)), Quaternion())

    # ---- rifle handling ---------------------------------------------------------------------
    def rifle(self, p, grip_pos, fwd, up=(0, 0, 1), left=True, right=True, lpole=None, rpole=None):
        pp = self.pp
        q = self.prop(p, "prop_r", pp["grip"], grip_pos, fwd, up)
        f = q @ Vector((0, -1, 0))
        u = q @ Vector((0, 0, 1))
        x = q @ Vector((1, 0, 0))
        if right:
            g = p.point("prop_r", pp["grip"])
            self.hand(p, "r", g + x * (-0.012 * self.k), f * 0.55 - u * 0.83, x, pole=rpole or Vector((-0.6, 0.5, -0.6)))
            self.grip(p, "r", 1.0)
        if left:
            g = p.point("prop_r", pp["fore"])
            self.hand(p, "l", g - u * (0.012 * self.k), (-x * 0.9 + f * 0.35), u, pole=lpole or Vector((0.5, 0.1, -0.85)))
            self.grip(p, "l", 0.9)

    def low_ready(self, p, bob=0.0, sway=0.0):
        gp = p.point("spine_02", self.S((-0.15, -0.20, 1.03 + bob)))
        d = p.q("spine_02") @ (rz(sway) @ Vector((0.52, -0.74, -0.42)))
        self.rifle(p, gp, d, up=p.q("spine_02") @ Vector((0.15, 0, 1)))

    def slung(self, p):
        """Rifle across the back, muzzle down-left."""
        gp = p.point("spine_03", self.S((-0.06, 0.17, 1.30)))
        q = p.q("spine_03")
        self.prop(p, "prop_r", self.pp["grip"], gp, q @ Vector((0.45, 0.12, -0.9)), q @ Vector((0, 1, 0.2)))

    # ---- shared stances ---------------------------------------------------------------------
    def stand(self, p, t=0.0, breathe=1.0):
        br = math.sin(TAU * t * 2) * breathe
        self.pelvis(p, (0.022, 0.0, -0.012), rz(-7) @ ry(2.5))
        self.foot(p, "l", (0.0, 0.01, 0), yaw=8)
        self.foot(p, "r", (-0.03, -0.07, 0), yaw=-16)
        self.spine(p, pitch=4 + 0.9 * br, roll=-3, yaw=5)
        return br

    # ---- actions ----------------------------------------------------------------------------
    def idle(self, p, t):
        rb = self.robot
        br = self.stand(p, t, 0.15 if rb else 1.0)
        if rb:
            # stepped sensor sweep
            ph = (t * 4) % 4
            tgt = [0, 28, 0, -24][int(ph)]
            prv = [-24, 0, 28, 0][int(ph)]
            yaw = lerp(prv, tgt, ramp(ph - int(ph), 0.0, 0.25))
            self.head(p, 3, yaw, 0)
        else:
            self.head(p, 5 + br, 22 * math.sin(TAU * t) + 6 * math.sin(TAU * t * 3), 3 * math.sin(TAU * t))
        self.props_idle(p, t, br)

    def props_idle(self, p, t, br):
        if self.weapon == "rifle":
            self.low_ready(p, bob=0.004 * br, sway=2.0 * math.sin(TAU * t))
        elif self.weapon == "staff":
            self.staff_rest(p, t, br)
        elif self.weapon == "tablet":
            self.tablet(p, t)
        else:
            self.arms_free(p, 0.0, 0.02)
        self.park(p, "prop_l") if self.weapon in ("rifle",) else None

    def arms_free(self, p, phase, amp):
        for s, sg in (("l", 1), ("r", -1)):
            sw = math.sin(TAU * phase) * sg * amp
            w = p.point("spine_03", self.S((0.27 * sg, -0.05 + sw, 0.90 + abs(sw) * 0.25)))
            self.reach(p, s, w)
            self.grip(p, s, 0.35, 0.2)

    def staff_rest(self, p, t, br):
        base = self.S((-0.30, -0.22, 0.0))
        top_dir = Vector((0.06 + 0.01 * math.sin(TAU * t), 0.10, 1)).normalized()
        self.staff_place(p, base, top_dir)
        hp = p.point("prop_r", self.pp["grip"])
        self.hand(p, "r", hp, Vector((0.2, -0.5, 0.75)), Vector((1, 0.2, 0)), pole=Vector((-0.7, 0.5, -0.4)))
        self.grip(p, "r", 1.0)
        # left hand rests on the talisman at the chest
        w = p.point("spine_03", self.S((0.05, -0.19, 1.22 + 0.004 * br)))
        self.reach(p, "l", w, pole=Vector((0.8, 0.1, -0.5)))
        self.grip(p, "l", 0.6, 0.4)
        self.park(p, "prop_l")

    def staff_place(self, p, base, top_dir, roll=0.0):
        """Staff modelled along +Z in rest: put its foot at base, pointing along top_dir."""
        top_dir = Vector(top_dir).normalized()
        q = Vector((0, 0, 1)).rotation_difference(top_dir) @ rz(roll)
        head = Vector(base) - q @ (Vector(self.pp["foot"]) - self.r.head["prop_r"])
        p.place("prop_r", head, q)

    def tablet(self, p, t):
        # commander: tablet in the left hand, right hand taps it
        q = p.q("spine_03")
        c = p.point("spine_03", self.S((0.10, -0.33, 1.12)))
        self.prop(p, "prop_l", self.pp["tab"], c, q @ Vector((-0.25, -0.3, 0.92)), q @ Vector((0.1, -0.9, -0.35)))
        x = p.q("prop_l") @ Vector((1, 0, 0))
        self.hand(p, "l", c + q @ Vector((0.085, 0.02, -0.03)) * self.k, q @ Vector((-0.8, -0.5, 0.1)), q @ Vector((0, -0.4, 0.9)), pole=Vector((0.7, 0.3, -0.6)))
        self.grip(p, "l", 0.5)
        tap = 0.5 + 0.5 * math.sin(TAU * t * 6)
        hp = c + q @ Vector((-0.05 + 0.03 * math.sin(TAU * t * 2), -0.02, 0.05 + 0.02 * tap)) * self.k
        self.hand(p, "r", hp, q @ Vector((0.7, -0.6, -0.3)), q @ Vector((0, 0.3, -0.95)), pole=Vector((-0.8, 0.3, -0.5)))
        self.grip(p, "r", 0.3, 0.2)
        self.park(p, "prop_r")

    def move(self, p, t):
        rb = self.robot
        slow = self.weapon in ("staff", "tablet")
        stride = 0.46 if slow else (0.56 if rb else 0.62)
        lift = 0.10 if slow else 0.15
        lean = 5 if slow else (7 if rb else 13)
        bobamp = 0.018 if rb else 0.028
        bob = bobamp * math.cos(TAU * 2 * t + 0.6)
        self.pelvis(p, (0.018 * math.sin(TAU * t), 0, -0.055 + bob),
                    rz(7 * math.cos(TAU * t)) @ ry(-3 * math.sin(TAU * t)) @ rx(lean * 0.4))
        for s, ph in (("l", t), ("r", (t + 0.5) % 1.0)):
            sg = 1 if s == "l" else -1
            if ph < 0.5:  # stance: foot travels back under the body
                u = ph / 0.5
                y = lerp(-stride / 2, stride / 2, u)
                z = 0.03 * ramp(u, 0.75, 1.0)
                pitch = 28 * ramp(u, 0.7, 1.0) - 12 * (1 - ramp(u, 0.0, 0.15))
            else:  # swing
                u = (ph - 0.5) / 0.5
                y = lerp(stride / 2, -stride / 2, smooth(u))
                z = 0.03 * (1 - u) + lift * math.sin(math.pi * u) ** 1.2
                pitch = lerp(28, -12, smooth(u)) + 18 * math.sin(math.pi * u)
            self.foot(p, s, (-0.035 * sg, y, z), pitch=pitch, yaw=5 * sg)
        self.spine(p, pitch=lean, roll=3 * math.sin(TAU * t), yaw=-10 * math.cos(TAU * t))
        self.head(p, -lean * 0.5, 4 * math.cos(TAU * t), 0)
        if self.weapon == "rifle":
            self.low_ready(p, bob=0.012 * math.sin(TAU * 2 * t), sway=4 * math.cos(TAU * t))
            self.park(p, "prop_l")
        elif self.weapon == "staff":
            # staff swings with the right hand, planted as the left foot lands
            ph = t
            sw = math.cos(TAU * ph)
            base = self.S((-0.33, -0.10 - 0.30 * sw, 0.02 + 0.10 * max(0.0, math.sin(TAU * ph))))
            self.staff_place(p, base, Vector((0.05, 0.05 - 0.22 * sw, 1)))
            hp = p.point("prop_r", self.pp["grip"])
            self.hand(p, "r", hp, Vector((0.2, -0.5, 0.75)), Vector((1, 0.2, 0)), pole=Vector((-0.7, 0.5, -0.4)))
            self.grip(p, "r", 1.0)
            w = p.point("spine_03", self.S((0.27, -0.05 + 0.16 * math.cos(TAU * t), 0.92)))
            self.reach(p, "l", w)
            self.grip(p, "l", 0.4, 0.2)
            self.park(p, "prop_l")
        elif self.weapon == "tablet":
            self.tablet(p, t)
        else:
            self.arms_free(p, t + 0.25, 0.16)

    def aim_pose(self, p, rec=0.0, t=0.0):
        """Rifle shouldered, cheek on the stock, support hand under the handguard."""
        rb = self.robot
        yaw = -22 if rb else -38
        self.pelvis(p, (0.0, 0.01 + 0.012 * rec, -0.085), rz(yaw) @ rx(5))
        self.foot(p, "l", (0.03, -0.22, 0), yaw=-5)
        self.foot(p, "r", (-0.07, 0.17, 0), yaw=-50)
        self.spine(p, pitch=14 - 3.0 * rec, roll=0, yaw=-12)
        sh = p.h("upperarm_r")
        d = rx(-2.5 * rec) @ Vector((0.0, -1, -0.02))
        # butt in the shoulder pocket: just inside and below the joint
        butt = sh + self.S((0.045, -0.085 + 0.028 * rec, -0.035 + 0.006 * rec))
        q = aimq(d)
        grip = butt + q @ (Vector(self.pp["grip"]) - Vector(self.pp["butt"]))
        self.rifle(p, grip, d, lpole=Vector((0.25, 0.1, -0.95)), rpole=Vector((-0.9, 0.25, -0.35)))
        # head: turn back to the target and drop the cheek onto the comb of the stock
        comb = butt + q @ (self.S((0, -0.13, 0.085)))
        hp = p.h("head")
        to = comb + self.S((0.035, 0.0, 0.075)) - hp
        self.head(p, 10, -(yaw - 12) - 4, -14 if not rb else -4)
        p.rot("neck_01", p.D["neck_01"] @ rx(max(-10.0, min(25.0, -to.y * 180))) @ ry(max(-20.0, min(20.0, to.x * 160))))
        self.park(p, "prop_l")

    def fire(self, p, t):
        if self.weapon == "rifle":
            if self.robot:
                rec = 0.6 * kick(t, 0.05, 0.02, 0.10)
            else:
                rec = kick(t, 0.04, 0.025, 0.05) + kick(t, 0.14, 0.025, 0.05) + kick(t, 0.24, 0.025, 0.07)
                rec = min(rec, 1.2)
            self.aim_pose(p, rec, t)
        elif self.weapon == "staff":
            self.staff_cast(p, t)
        elif self.weapon == "tablet":
            self.stand(p, t)
            self.head(p, 2, 0, 0)
            self.tablet(p, t)
            # points at the target with the right hand
            self.reach(p, "r", p.h("upperarm_r") + self.S((0.05, -0.52, 0.02 + 0.02 * math.sin(TAU * t * 2))), pole=Vector((-0.6, 0.2, -0.7)))
            self.grip(p, "r", 0.7, 0.1)
        else:
            self.stand(p, t)
            self.arms_free(p, t, 0.03)

    def staff_cast(self, p, t):
        pulse = 0.5 - 0.5 * math.cos(TAU * t)
        self.pelvis(p, (0.0, -0.03 * pulse, -0.06), rz(-14) @ rx(4))
        self.foot(p, "l", (0.02, -0.20, 0), yaw=0)
        self.foot(p, "r", (-0.06, 0.15, 0), yaw=-40)
        self.spine(p, pitch=6 + 8 * pulse, yaw=-6)
        self.head(p, -4, 14, 0)
        hp = p.h("upperarm_r") + self.S((0.10, -0.30 - 0.14 * pulse, 0.02 + 0.10 * pulse))
        d = Vector((0.15, -0.55 - 0.3 * pulse, 0.8)).normalized()
        q = Vector((0, 0, 1)).rotation_difference(d)
        head = hp - q @ (Vector(self.pp["grip"]) - self.r.head["prop_r"])
        p.place("prop_r", head, q)
        self.hand(p, "r", hp, d * 0.6 + Vector((0.3, -0.6, 0)), Vector((1, 0.1, 0.1)), pole=Vector((-0.8, 0.3, -0.5)))
        self.grip(p, "r", 1.0)
        lp = p.h("upperarm_l") + self.S((-0.02, -0.40 - 0.08 * pulse, 0.10 + 0.08 * pulse))
        self.hand(p, "l", lp, Vector((0.0, -0.5, 0.85)), Vector((0, -1, -0.3)), pole=Vector((0.7, 0.2, -0.6)))
        self.grip(p, "l", 0.15 + 0.15 * pulse, 0.0)
        self.park(p, "prop_l")

    def death(self, p, t):
        if self.robot:
            return self.death_forward(p, t)
        hit = kick(t, 0.02, 0.05, 0.12)
        k1 = ramp(t, 0.08, 0.42)      # knees buckle
        k2 = ramp(t, 0.30, 0.78)      # falls on the back
        bounce = 0.03 * math.sin(math.pi * ramp(t, 0.78, 0.95))
        pz = lerp(lerp(-0.012, -0.36, k1), -0.74, k2) + bounce
        py = lerp(0.04 * hit, 0.50, k2)
        lean = lerp(-10 * hit - 12 * k1, -84, k2)
        self.pelvis(p, (0.02, py, pz), rz(lerp(-7, 12, k2)) @ rx(lean * 0.75))
        self.spine(p, pitch=lerp(4, lean * 0.25, max(hit, k2)), roll=6 * k2, yaw=lerp(5, -8, k2))
        self.head(p, lerp(5, -22, max(hit * 0.7, k2)), 28 * k2, 8 * k2)
        # legs: planted, then slide out flat
        for s, sg, y0, x0, yw0 in (("l", 1, 0.01, 0.0, 8), ("r", -1, -0.07, -0.03, -16)):
            yf = py - (0.74 if s == "l" else 0.60)
            xf = 0.07 * sg
            zf = 0.02
            self.foot(p, s, (lerp(x0, xf, k2), lerp(y0, yf, k2), lerp(0, zf, k2)),
                      pitch=lerp(0, -58, k2), yaw=lerp(yw0, 28 * sg, k2),
                      knee=Vector((0.3 * sg, -0.4, 1.0)) if k2 > 0.5 else None)
        # rifle drops
        if self.weapon == "rifle":
            self.low_ready(p)
        else:
            self.arms_free(p, 0.0, 0.02)
        if self.weapon == "rifle":
            g0 = p.h("prop_r").copy()
            q0 = p.q("prop_r").copy()
            d = ramp(t, 0.12, 0.62)
            g1 = self.S((-0.62, 0.05, 0.035))
            q1 = aimq(Vector((-0.45, -0.85, 0.0)), up=Vector((-0.9, 0.3, 0.25)))
            pos = g0.lerp(g1, d) + Vector((0, 0, 0.10 * math.sin(math.pi * d)))
            p.place("prop_r", pos, q0.slerp(q1, d))
        elif self.weapon == "staff":
            d = ramp(t, 0.1, 0.7)
            self.staff_place(p, self.S((-0.30 - 0.1 * d, -0.22, 0.03 * d)), Vector((0.06 - 0.5 * d, 0.1 - 1.0 * d, 1 - 0.97 * d)))
        # arms flail out and end spread on the ground
        a = ramp(t, 0.05, 0.6)
        for s, sg in (("l", 1), ("r", -1)):
            cur = p.h("hand_" + s).copy()
            flung = p.point("spine_03", self.S((0.50 * sg, 0.05 - 0.10 * hit, 1.28 + 0.30 * hit * (1 - k2) + (0.10 if s == "l" else -0.12) * k2)))
            self.reach(p, s, cur.lerp(flung, a), pole=Vector((0.4 * sg, 0.2, -0.3)))
            self.grip(p, s, lerp(1.0, 0.35, a), 0.2)
        self.park(p, "prop_l")

    def death_forward(self, p, t):
        k1 = ramp(t, 0.05, 0.40)   # drops to the knees
        k2 = ramp(t, 0.36, 0.80)   # pitches onto its face
        bounce = 0.025 * math.sin(math.pi * ramp(t, 0.8, 0.96))
        pz = lerp(lerp(-0.012, -0.40, k1), -0.72, k2) + bounce
        py = lerp(lerp(0.0, -0.10, k1), -0.42, k2)
        lean = lerp(lerp(0, 18, k1), 86, k2)
        self.pelvis(p, (0.0, py, pz), rz(lerp(-7, 6, k2)) @ rx(lean * 0.8))
        self.spine(p, pitch=lerp(4, lean * 0.2, k2) + 10 * math.sin(math.pi * k1), yaw=lerp(5, 10, k2))
        self.head(p, lerp(3, 12, k2), -30 * k2, 0)
        for s, sg, y0, x0, yw0 in (("l", 1, 0.01, 0.0, 8), ("r", -1, -0.07, -0.03, -16)):
            yf = py + (0.73 if s == "l" else 0.62)
            self.foot(p, s, (lerp(x0, 0.05 * sg, k2), lerp(y0 + 0.10 * k1, yf, k2), lerp(0.02 * k1, 0.03, k2)),
                      pitch=lerp(40 * k1, 80, k2), yaw=lerp(yw0, 14 * sg, k2),
                      knee=Vector((0.25 * sg, -1.0, -0.2)))
        self.low_ready(p)
        if self.weapon == "rifle":
            g0 = p.h("prop_r").copy()
            q0 = p.q("prop_r").copy()
            d = ramp(t, 0.15, 0.7)
            g1 = self.S((-0.45, -0.75, 0.04))
            q1 = aimq(Vector((0.5, -0.85, 0.0)), up=Vector((0.8, 0.5, 0.3)))
            p.place("prop_r", g0.lerp(g1, d) + Vector((0, 0, 0.08 * math.sin(math.pi * d))), q0.slerp(q1, d))
        a = ramp(t, 0.1, 0.7)
        for s, sg in (("l", 1), ("r", -1)):
            cur = p.h("hand_" + s).copy()
            out = p.point("spine_03", self.S((0.34 * sg, -0.16, 1.02 if s == "l" else 1.52)))
            self.reach(p, s, cur.lerp(out, a), pole=Vector((0.8 * sg, 0.2, 0.3)))
        self.park(p, "prop_l")

    def crouch(self, p, c, lean=18.0):
        """c in 0..1: standing -> deep squat."""
        self.pelvis(p, (0.0, 0.04 * c, -0.012 - 0.40 * c), rz(-7 * (1 - c)) @ rx(lean * c * 0.5))
        self.foot(p, "l", (0.02 * c, 0.01 - 0.10 * c, 0), yaw=8 + 8 * c)
        self.foot(p, "r", (-0.03 - 0.02 * c, -0.07 + 0.16 * c, 0.05 * c), pitch=34 * c, yaw=-16)
        self.spine(p, pitch=4 + lean * c, yaw=5 * (1 - c))
        self.head(p, 5 - 14 * c, 0, 0)

    def dig(self, p, t):
        ph = t
        thrust = ramp(ph, 0.0, 0.22) - ramp(ph, 0.32, 0.55)        # blade into the ground
        toss = ramp(ph, 0.42, 0.62) - ramp(ph, 0.72, 0.98)         # lift and throw left
        self.pelvis(p, (0.0, 0.05, -0.30 - 0.05 * thrust), rz(-10 + 26 * toss) @ rx(12 + 8 * thrust))
        self.foot(p, "l", (0.05, -0.20, 0), yaw=10)
        self.foot(p, "r", (-0.06, 0.20, 0.04), pitch=30, yaw=-30)
        self.spine(p, pitch=30 + 18 * thrust - 12 * toss, yaw=24 * toss, roll=-4 * toss)
        self.head(p, -10, 0, 0)
        self.slung(p)
        tip = vmix(vmix((0.06, -0.50, 0.42), (0.04, -0.60, 0.00), thrust), (0.58, -0.30, 0.62), toss)
        d = vmix(vmix((0.05, -0.55, -0.83), (0.0, -0.42, -0.90), thrust), (0.75, -0.45, 0.15), toss).normalized()
        q = Vector((0, 0, -1)).rotation_difference(d)
        head = self.S(tip) - q @ (Vector(self.pp["sh_tip"]) - self.r.head["prop_l"])
        p.place("prop_l", head, q)
        x = q @ Vector((1, 0, 0))
        self.hand(p, "r", p.point("prop_l", self.pp["sh_top"]), -d * 0.2 + Vector((0.8, -0.5, 0)), Vector((0.3, 0.2, -0.9)), pole=Vector((-0.8, 0.5, -0.2)))
        self.hand(p, "l", p.point("prop_l", self.pp["sh_mid"]), Vector((-0.8, -0.3, -0.3)), Vector((0.1, 0.3, 0.95)), pole=Vector((0.8, 0.3, -0.4)))
        self.grip(p, "r", 1.0)
        self.grip(p, "l", 1.0)

    def enter(self, p, t):
        c = ramp(t, 0.0, 0.35)
        sink = ramp(t, 0.25, 1.0)
        self.crouch(p, c, 30)
        p.move("Root", Vector((0, -0.25 * sink, -2.0 * sink * self.k)))
        self.carry(p)

    def emerge(self, p, t):
        rise = ramp(t, 0.0, 0.6)
        c = 1.0 - ramp(t, 0.5, 1.0)
        self.crouch(p, c, 30)
        p.move("Root", Vector((0, 0.25 * (1 - rise), -2.0 * (1 - rise) * self.k)))
        self.carry(p)

    def carry(self, p):
        if self.weapon == "rifle":
            self.low_ready(p)
            self.park(p, "prop_l")
        elif self.weapon == "staff":
            hp = p.point("spine_03", self.S((-0.28, -0.18, 1.05)))
            d = p.q("spine_03") @ Vector((0.1, -0.35, 0.93))
            q = Vector((0, 0, 1)).rotation_difference(d)
            p.place("prop_r", hp - q @ (Vector(self.pp["grip"]) - self.r.head["prop_r"]), q)
            self.hand(p, "r", hp, Vector((0.2, -0.5, 0.75)), Vector((1, 0.2, 0)), pole=Vector((-0.7, 0.5, -0.4)))
            self.grip(p, "r", 1.0)
            self.reach(p, "l", p.point("spine_03", self.S((0.26, -0.12, 0.95))))
            self.park(p, "prop_l")
        else:
            self.arms_free(p, 0, 0.0)

    def plant(self, p, t):
        """Shaman, about 4 s: kneel, raise the crystal, drive it into the ground, press and chant."""
        kn = ramp(t, 0.0, 0.14)
        up = ramp(t, 0.12, 0.26) - ramp(t, 0.30, 0.36)
        down = ramp(t, 0.30, 0.37)
        chant = ramp(t, 0.40, 0.48) * (1 - ramp(t, 0.92, 1.0))
        sway = math.sin(TAU * t * 5) * chant
        rel = ramp(t, 0.93, 1.0)
        self.pelvis(p, (0.0, 0.06, -0.012 - 0.44 * kn - 0.03 * down), rz(-4) @ rx(6 * kn + 10 * down))
        self.foot(p, "l", (0.05 * kn, -0.22 * kn, 0), yaw=8)
        self.foot(p, "r", (-0.03 - 0.03 * kn, -0.07 + 0.42 * kn, 0.07 * kn), pitch=62 * kn, yaw=-16 + 10 * kn,
                  knee=Vector((-0.2, -1, -0.6 * kn)))
        self.spine(p, pitch=4 + 8 * kn - 22 * up + 38 * down + 5 * sway, roll=4 * sway, yaw=0)
        self.head(p, 5 - 35 * up + 18 * down, 6 * sway, 0)
        # staff planted upright at the right; let go of it
        self.staff_place(p, self.S((-0.42, -0.20, -0.05 * kn)), Vector((-0.04, 0.03, 1)))
        # crystal held in both hands
        hold = p.point("spine_03", self.S((0.0, -0.30, 1.12)))
        high = p.point("spine_03", self.S((0.0, -0.26, 1.72)))
        ground = self.S((0.0, -0.46, 0.20 - 0.015 * sway * sway))
        c = hold.lerp(high, up).lerp(ground, down)
        tip = Vector((0.0, -0.15 * (1 - down), -1)).normalized()
        q = Vector((0, 0, -1)).rotation_difference(tip)
        p.place("prop_l", c - q @ (Vector(self.pp["cry"]) - self.r.head["prop_l"]), q)
        sp = 0.055 * self.k
        lift = rel * 0.25 * self.k
        self.hand(p, "l", c + Vector((sp, 0, 0.04 * self.k + lift)), Vector((-0.2, -0.75, -0.6)), Vector((-1, 0, 0)), pole=Vector((0.8, 0.3, -0.4)))
        self.hand(p, "r", c + Vector((-sp, 0, 0.04 * self.k + lift)), Vector((0.2, -0.75, -0.6)), Vector((1, 0, 0)), pole=Vector((-0.8, 0.3, -0.4)))
        self.grip(p, "l", 0.8)
        self.grip(p, "r", 0.8)

    def curse(self, p, t):
        """Hexer ability: arms thrown up, staff shaken overhead, body arched."""
        a = ramp(t, 0.0, 0.2) * (1 - ramp(t, 0.85, 1.0))
        sh = math.sin(TAU * t * 7) * a
        self.pelvis(p, (0.0, 0.0, -0.05 * a), rz(-7) @ rx(-6 * a))
        self.foot(p, "l", (0.04, -0.04, 0), yaw=14)
        self.foot(p, "r", (-0.07, 0.02, 0), yaw=-22)
        self.spine(p, pitch=4 - 16 * a + 3 * sh, yaw=6 * sh)
        self.head(p, 5 - 28 * a, 8 * sh, 0)
        hp = p.h("upperarm_r").lerp(p.h("upperarm_r") + self.S((-0.12, -0.18, 0.42)), a) + self.S((0.02 * sh, 0, -0.25 * (1 - a)))
        d = Vector((-0.1 + 0.12 * sh, -0.25 * a, 1)).normalized()
        q = Vector((0, 0, 1)).rotation_difference(d)
        p.place("prop_r", hp - q @ (Vector(self.pp["grip"]) - self.r.head["prop_r"]), q)
        self.hand(p, "r", hp, Vector((0.2, -0.5, 0.75)), Vector((1, 0.2, 0)), pole=Vector((-0.9, 0.3, 0.1)))
        self.grip(p, "r", 1.0)
        lp = p.h("upperarm_l") + self.S((0.16, -0.22 * a, lerp(-0.42, 0.40, a) + 0.03 * sh))
        self.hand(p, "l", lp, Vector((0.1, -0.3, 0.95)), Vector((0, -1, 0.2)), pole=Vector((0.9, 0.3, 0.1)))
        self.grip(p, "l", 0.1, 0.0)
        self.park(p, "prop_l")


def bake_humanoid(baker, hum, actions):
    """actions: list of (name, method name, seconds, loop)."""
    for name, meth, secs, loop in actions:
        baker.bake(name, getattr(hum, meth), secs, loop=loop)
