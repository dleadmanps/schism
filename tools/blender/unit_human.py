# MPFB2 (MakeHuman) humans for Schism: body, rig, a procedural wardrobe and hand props.
# Garments are shells grown from the body mesh (so they inherit its skin weights), drapes built
# around the shoulders, and hard parts from unit_lib.MB.
import bpy, bmesh, math, random
from mathutils import Vector, Matrix, Quaternion, noise, geometry
from mathutils.bvhtree import BVHTree
from mathutils.interpolate import poly_3d_calc
import unit_lib as L
from unit_lib import MB, lin, mulc, mixc, jitter, REG

DEFAULT_HIP = 0.874


class Body:
    def __init__(self, macro=None, skin="skin_a", tris=6500, seed=0):
        from bl_ext.user_default.mpfb.services.humanservice import HumanService
        from bl_ext.user_default.mpfb.services.targetservice import TargetService
        self.rng = random.Random(seed)
        md = TargetService.get_default_macro_info_dict()
        for k, v in (macro or {}).items():
            md[k] = v
        ob = HumanService.create_human(mask_helpers=True, detailed_helpers=True, extra_vertex_groups=True,
                                       feet_on_ground=True, scale=0.1, macro_detail_dict=md)
        HumanService.add_builtin_rig(ob, "game_engine", import_weights=True)
        arm = ob.parent
        self.ob, self.arm = ob, arm
        me = ob.data
        L.activate(ob)
        if me.shape_keys:
            bpy.ops.object.shape_key_remove(all=True, apply_mix=True)
        me = ob.data
        # eye helper positions before the helpers go
        self.eye = {}
        for s in "lr":
            gi = ob.vertex_groups["helper-%s-eye" % s].index
            pts = [v.co.copy() for v in me.vertices if any(g.group == gi for g in v.groups)]
            c = sum(pts, Vector()) / len(pts)
            self.eye[s] = (c, max((p - c).length for p in pts))
        for m in list(ob.modifiers):
            if m.type == 'MASK':
                ob.modifiers.remove(m)
        bones = {b.name for b in arm.data.bones}
        gi_body = ob.vertex_groups["body"].index
        bm = bmesh.new()
        bm.from_mesh(me)
        dl = bm.verts.layers.deform.verify()
        bmesh.ops.delete(bm, geom=[v for v in bm.verts if gi_body not in v[dl]], context='VERTS')
        bm.to_mesh(me)
        bm.free()
        for g in list(ob.vertex_groups):
            if g.name not in bones:
                ob.vertex_groups.remove(g)
        cur = sum(len(p.vertices) - 2 for p in me.polygons)
        if cur > tris:
            mod = ob.modifiers.new("dec", 'DECIMATE')
            mod.ratio = tris / cur
            L.activate(ob)
            bpy.ops.object.modifier_apply(modifier=mod.name)
        me = ob.data
        zmin = min(v.co.z for v in me.vertices)
        for v in me.vertices:
            v.co.z -= zmin
        me.materials.clear()
        me.materials.append(L.get_mat(skin))
        self.skin = skin
        if "Col" not in me.color_attributes:
            me.color_attributes.new("Col", 'FLOAT_COLOR', 'CORNER')
        for d in me.color_attributes["Col"].data:
            d.color = (1, 1, 1, 1)
        me.color_attributes.active_color = me.color_attributes["Col"]
        if "reg" not in me.attributes:
            me.attributes.new("reg", 'INT', 'FACE')
        for p in me.polygons:
            p.use_smooth = True
        L.add_bones(arm, [("prop_r", "Root", (-0.5, -0.2, 1.0), (-0.5, -0.4, 1.0)),
                          ("prop_l", "Root", (0.6, -0.2, 1.0), (0.6, -0.2, 1.2)),
                          ("muzzle", "prop_r", (-0.5, -0.92, 1.06), (-0.5, -1.0, 1.06))])
        self.rig = L.Rig(arm)
        self.k = self.rig.head["pelvis"].z / DEFAULT_HIP
        self.groups = [g.name for g in ob.vertex_groups]
        self.gi = {n: i for i, n in enumerate(self.groups)}
        self.refresh()
        self.covered = set()
        self.pieces = []
        self.props = []
        self.pp = {}
        # landmarks
        hv = [v.co for v in me.vertices if self.vw[v.index].get("head", 0) > 0.6]
        self.head_top = max(c.z for c in hv)
        self.head_c = Vector(((max(c.x for c in hv) + min(c.x for c in hv)) / 2, (max(c.y for c in hv) + min(c.y for c in hv)) / 2, 0))
        self.head_hw = (max(c.x for c in hv) - min(c.x for c in hv)) / 2
        self.head_hd = (max(c.y for c in hv) - min(c.y for c in hv)) / 2
        self.eye_z = (self.eye["l"][0].z + self.eye["r"][0].z) / 2 - zmin
        self.eye_y = self.eye["l"][0].y
        u = self.head_top - self.eye_z
        self.fu = u
        self.chin_z = self.eye_z - 1.32 * u
        self.mouth_z = self.eye_z - 0.80 * u
        self.brow_z = self.eye_z + 0.22 * u
        self.neck = self.rig.head["neck_01"].copy()
        self._eyes(zmin)

    def Z(self, v):
        return v * self.k

    def refresh(self):
        """(Re)build the source bmesh, per-vertex / per-face bone weights and BVH trees."""
        me = self.ob.data
        self.bm = bmesh.new()
        self.bm.from_mesh(me)
        self.bm.verts.ensure_lookup_table()
        self.bm.faces.ensure_lookup_table()
        self.bm.normal_update()
        self.vw = []
        for v in me.vertices:
            self.vw.append({self.groups[g.group]: g.weight for g in v.groups if g.weight > 0.001})
        self.fw = []
        for f in self.bm.faces:
            acc = {}
            n = len(f.verts)
            for v in f.verts:
                for b, w in self.vw[v.index].items():
                    acc[b] = acc.get(b, 0.0) + w / n
            self.fw.append(acc)
        self.bvh = BVHTree.FromBMesh(self.bm)
        tb = self.bm.copy()
        tb.faces.ensure_lookup_table()
        bmesh.ops.delete(tb, geom=[f for f in tb.faces if self.fw[f.index].get("head", 0) + self.fw[f.index].get("neck_01", 0) > 0.5], context='FACES')
        self.torso_bvh = BVHTree.FromBMesh(tb)
        self._tb = tb

    def w(self, fi, *names):
        """Summed weight of face fi over bones; names without side suffix match both sides."""
        acc = self.fw[fi]
        s = 0.0
        for n in names:
            if n in acc:
                s += acc[n]
            else:
                s += acc.get(n + "_l", 0.0) + acc.get(n + "_r", 0.0)
        return s

    def _eyes(self, zmin):
        m = MB("eyes")
        for s in "lr":
            c, r = self.eye[s]
            c = c - Vector((0, 0, zmin))
            m.sphere(r * 0.98, at=c, segs=8, rings=5, color="#e8e2d8", mat="lens", bone="head", reg=REG["head"])
            m.sphere(r * 0.45, at=c + Vector((0, -r * 0.72, 0)), scale=(1, 0.5, 1), segs=6, rings=4, color="#1a1410", mat="lens", bone="head", reg=REG["head"])
        self.pieces.append(m.finish())

    # ------------------------------------------------------------------------------------------
    # Shell garments
    # ------------------------------------------------------------------------------------------
    def shell(self, name, pred, planes=(), offset=0.012, flare=None, smooth_it=2, namp=0.004, nfreq=14.0,
              color=(0.5, 0.5, 0.5, 1), mat="cloth", reg=0, ragged=(), cover=True, color_fn=None, holes=0.0,
              cut=None, renormal=False):
        """Grow a garment from the body faces where pred(face_index, centroid) is true.
        planes: (co, normal[, filter(co)]) — geometry on the normal side is cut away.
        ragged: (co, normal, amount) hems to fray. cut(centroid) -> True removes faces after the planes."""
        rng = self.rng
        src = self.bm
        g = src.copy()
        g.faces.ensure_lookup_table()
        keep = [pred(f.index, f.calc_center_median()) for f in g.faces]
        if cover:
            margin = 0.012
            for f in src.faces:
                if not keep[f.index]:
                    continue
                ok = True
                for v in f.verts:
                    for pl in planes:
                        if len(pl) > 2 and pl[2] is not None and not pl[2](v.co):
                            continue
                        if (v.co - Vector(pl[0])).dot(Vector(pl[1]).normalized()) > -margin:
                            ok = False
                            break
                    if not ok:
                        break
                if ok and cut is not None and cut(f.calc_center_median()):
                    ok = False
                if ok:
                    self.covered.add(f.index)
        bmesh.ops.delete(g, geom=[f for f in g.faces if not keep[f.index]], context='FACES')
        for pl in planes:
            co, no = Vector(pl[0]), Vector(pl[1]).normalized()
            flt = pl[2] if len(pl) > 2 else None
            if flt is None:
                geom = g.verts[:] + g.edges[:] + g.faces[:]
            else:
                vs = {v for v in g.verts if flt(v.co)}
                geom = list(vs) + [e for e in g.edges if e.verts[0] in vs and e.verts[1] in vs] + [f for f in g.faces if all(v in vs for v in f.verts)]
            if geom:
                bmesh.ops.bisect_plane(g, geom=geom, dist=0.0005, plane_co=co, plane_no=no, clear_outer=True, clear_inner=False)
        if cut is not None:
            bmesh.ops.delete(g, geom=[f for f in g.faces if cut(f.calc_center_median())], context='FACES')
        if holes > 0:
            bmesh.ops.delete(g, geom=[f for f in g.faces if rng.random() < holes], context='FACES')
        loose = [v for v in g.verts if not v.link_faces]
        if loose:
            bmesh.ops.delete(g, geom=loose, context='VERTS')
        if not g.faces:
            g.free()
            return None
        g.normal_update()
        nrm = {v: v.normal.copy() for v in g.verts}
        for _ in range(smooth_it):
            bmesh.ops.smooth_vert(g, verts=[v for v in g.verts if not v.is_boundary], factor=0.5, use_axis_x=True, use_axis_y=True, use_axis_z=True)
        if renormal:
            g.normal_update()
            nrm = {v: v.normal.copy() for v in g.verts}
        seed = Vector((rng.uniform(0, 50), rng.uniform(0, 50), rng.uniform(0, 50)))
        for v in g.verts:
            o = offset + (flare(v.co) if flare else 0.0)
            if namp:
                o += namp * noise.noise(v.co * nfreq + seed)
                o += namp * 0.5 * noise.noise(v.co * nfreq * 2.7 + seed)
            v.co += nrm[v] * max(o, 0.002)
        for rg in ragged:
            co, no, amt = Vector(rg[0]), Vector(rg[1]).normalized(), rg[2]
            for v in g.verts:
                if v.is_boundary and abs((v.co - co).dot(no)) < 0.03:
                    v.co += no * rng.uniform(-amt, amt * 0.35) + nrm[v] * rng.uniform(0, amt * 0.3)
        # sewn patches get true straight edges: cut the shell along each patch outline
        for px, pz, pr, side, _ in getattr(color_fn, "patches", ()):
            for pc, pn in (((px - pr, 0, 0), (1, 0, 0)), ((px + pr, 0, 0), (1, 0, 0)), ((0, 0, pz - pr * 0.8), (0, 0, 1)), ((0, 0, pz + pr * 0.8), (0, 0, 1))):
                fs = [f for f in g.faces if f.normal.y * side > 0.1 and any(abs(v.co.x - px) < pr * 1.4 and abs(v.co.z - pz) < pr * 1.2 for v in f.verts)]
                if fs:
                    es = {e for f in fs for e in f.edges}
                    bmesh.ops.bisect_plane(g, geom=list({v for f in fs for v in f.verts}) + list(es) + fs, dist=0.002, plane_co=pc, plane_no=pn)
            g.normal_update()
        col = g.loops.layers.float_color.get("Col") or g.loops.layers.float_color.new("Col")
        rl = g.faces.layers.int.get("reg") or g.faces.layers.int.new("reg")
        uv = g.loops.layers.uv.verify()
        for f in g.faces:
            f.material_index = 0
            f[rl] = reg
            f.smooth = True
            c = f.calc_center_median()
            if hasattr(color_fn, "patches"):
                pc = color_fn.patch(c, f.normal)
                for l in f.loops:
                    l[col] = pc or color_fn(l.vert.co)
                continue
            fc = color_fn(c) if color_fn else color
            for l in f.loops:
                l[col] = fc
        L.box_uv(g, uv, 1.0)
        ob = L.new_object(name, g, self.groups, [mat])
        g.free()
        self.pieces.append(ob)
        return ob

    def dirt_fn(self, base, z0, z1, rng, patches=0, patch_cols=None, dark=0.55, stripes=None):
        """Colour function: base colour, darker (mud) toward z0, blotchy, with sewn patches."""
        seed = Vector((rng.uniform(0, 90), rng.uniform(0, 90), rng.uniform(0, 90)))
        pcs = []
        for _ in range(patches):
            pcs.append((rng.uniform(-0.17, 0.17), rng.uniform(z0 + 0.05, z1 - 0.05), rng.uniform(0.04, 0.075), rng.choice((1, -1)),
                        jitter(rng.choice(patch_cols or [base]), rng, 0.15)))

        def fn(c):
            t = 0.0 if z1 <= z0 else max(0.0, min(1.0, (c.z - z0) / (z1 - z0)))
            col = base
            if stripes:
                col = stripes(c, base)
            n = noise.noise(c * 7.0 + seed)
            col = mulc(col, 0.9 + 0.16 * n)
            mud = (1 - t) ** 2.2
            col = mixc(col, mulc(lin("#5a4a36"), 0.8), mud * dark)
            return col

        def patch(c, n):
            for px, pz, pr, side, pcol in pcs:
                if abs(c.x - px) < pr and abs(c.z - pz) < pr * 0.8 and n.y * side > 0.1:
                    return pcol
            return None
        fn.patches = pcs
        fn.patch = patch
        return fn

    # ------------------------------------------------------------------------------------------
    # Wardrobe
    # ------------------------------------------------------------------------------------------
    def pants(self, color, style="long", patches=2, patch_cols=None, mat="cloth"):
        Z, rng = self.Z, self.rng
        cuff = {"long": 0.115, "ragged": 0.27, "short": 0.40}[style]
        waist = Z(0.985)
        cl, cr = Z(cuff + rng.uniform(-0.02, 0.05)), Z(cuff + rng.uniform(-0.02, 0.05))
        hip = Z(0.86)

        def pred(fi, c):
            return c.z < waist + 0.03 and self.w(fi, "thigh", "calf", "foot", "pelvis", "spine_01") > 0.5

        def flare(co):
            if co.z > hip:
                return 0.004
            return 0.006 + 0.016 * min(1.0, (hip - co.z) / (hip - Z(0.3)))
        planes = [((0, 0, waist), (0, 0, 1)),
                  ((0, 0, cl), (0.1, 0, -1), lambda co: co.x > 0),
                  ((0, 0, cr), (-0.1, 0, -1), lambda co: co.x < 0)]
        rag = 0.035 if style != "long" else 0.012
        return self.shell("pants", pred, planes, offset=0.011, flare=flare, smooth_it=3, namp=0.010, nfreq=8, mat=mat,
                          ragged=[((0, 0, cl), (0, 0, -1), rag), ((0, 0, cr), (0, 0, -1), rag)],
                          color_fn=self.dirt_fn(color, min(cl, cr), waist, rng, patches, patch_cols, dark=0.6))

    def arm_plane(self, s, frac, lower=False):
        r = self.rig.head
        a, b = (r["lowerarm_" + s], r["hand_" + s]) if lower else (r["upperarm_" + s], r["lowerarm_" + s])
        co = a.lerp(b, frac)
        sg = 1 if s == "l" else -1
        return (co, (b - a).normalized(), (lambda p: p.x > 0.06) if sg > 0 else (lambda p: p.x < -0.06))

    def shirt(self, color, sleeves="long", hem=0.86, patches=2, patch_cols=None, open_neck=0.0, offset=0.017, name="shirt",
              stripes=None, mat="cloth"):
        Z, rng = self.Z, self.rng
        hemz = Z(hem)
        arms = ("upperarm", "lowerarm") if sleeves in ("long", "torn") else ("upperarm",)

        def pred(fi, c):
            if c.z < hemz - 0.03:
                return False
            if self.w(fi, "neck_01", "head") > 0.45:
                return False
            return self.w(fi, "spine_01", "spine_02", "spine_03", "clavicle", "pelvis", "thigh", *arms) > 0.5
        planes = [((0, 0, hemz), (0, 0, -1)),
                  ((0, self.neck.y, self.neck.z + Z(0.035 - open_neck)), (0, -0.45 - open_neck * 4, 1))]
        ragged = [((0, 0, hemz), (0, 0, -1), 0.03)]
        for s in "lr":
            if sleeves == "long":
                pl = self.arm_plane(s, 0.88, lower=True)
            elif sleeves == "torn":
                pl = self.arm_plane(s, rng.uniform(0.15, 0.6), lower=True)
            elif sleeves == "short":
                pl = self.arm_plane(s, rng.uniform(0.45, 0.7))
            else:
                pl = self.arm_plane(s, 0.02)
            planes.append(pl)
            ragged.append((pl[0], pl[1], 0.03 if sleeves != "long" else 0.012))

        def flare(co):
            f = 0.0
            if co.z < Z(1.05):
                f += 0.012 * min(1.0, (Z(1.05) - co.z) / 0.15)
            if abs(co.x) > Z(0.2):
                f += 0.008
            return f
        return self.shell(name, pred, planes, offset=offset, flare=flare, smooth_it=4, namp=0.011, nfreq=7.5, mat=mat,
                          ragged=ragged, color_fn=self.dirt_fn(color, hemz - 0.05, Z(1.45), rng, patches, patch_cols, dark=0.35, stripes=stripes))

    def vest(self, color="#5d6340"):
        Z, rng = self.Z, self.rng
        col = jitter(lin(color), rng, 0.1)
        r = self.rig.head

        def pred(fi, c):
            if self.w(fi, "neck_01", "head") > 0.3 or self.w(fi, "upperarm", "lowerarm") > 0.42:
                return False
            return c.z > Z(0.95) and self.w(fi, "spine_01", "spine_02", "spine_03", "clavicle", "pelvis") > 0.5
        planes = [((0, 0, Z(0.99)), (0, 0, -1)),
                  ((0, self.neck.y, self.neck.z + Z(0.03)), (0, -0.5, 1))]
        for s, sg in (("l", 1), ("r", -1)):
            sh = r["upperarm_" + s]
            planes.append(((sh.x - 0.012 * sg, sh.y, sh.z), (sg, 0, -0.38), (lambda p: p.x > 0.05) if sg > 0 else (lambda p: p.x < -0.05)))
        seed = Vector((rng.uniform(0, 9), 0, 0))

        def cfn(c):
            n = noise.noise(c * 9 + seed)
            k = 0.86 + 0.2 * n
            # quilted ballistic panels: darker horizontal seams
            if abs(((c.z / self.k) * 9.0) % 1.0 - 0.5) > 0.44:
                k *= 0.72
            return mulc(col, k)
        ob = self.shell("vest", pred, planes, offset=0.030, smooth_it=7, namp=0.002, nfreq=6, color_fn=cfn, reg=REG["core"])
        # collar, front flap and pockets
        m = MB("vest_bits").set(mat="cloth", reg=REG["core"])
        fy = self.front_y(Z(1.18)) - 0.036
        m.box((0.035 * self.k, 0.012, 0.36 * self.k), at=(0.0, fy - 0.004, Z(1.19)), color=mulc(col, 0.8), bone="spine_02", bevel=0.004)
        for sg in (1, -1):
            py = self.front_y(Z(1.08), 0.09 * sg * self.k) - 0.040
            m.box((0.085 * self.k, 0.03, 0.09 * self.k), at=(0.095 * sg * self.k, py, Z(1.07)), color=mulc(col, 0.9), bone="spine_01", bevel=0.008)
            m.box((0.09 * self.k, 0.034, 0.03 * self.k), at=(0.095 * sg * self.k, py - 0.002, Z(1.105)), color=mulc(col, 0.75), bone="spine_01", bevel=0.005)
        self.pieces.append(m.finish())
        return ob

    def front_y(self, z, x=0.0):
        hit = self.torso_bvh.ray_cast(Vector((x, -1.0, z)), Vector((0, 1, 0)))
        return hit[0].y if hit[0] is not None else -0.12

    def back_y(self, z, x=0.0):
        hit = self.torso_bvh.ray_cast(Vector((x, 1.0, z)), Vector((0, -1, 0)))
        return hit[0].y if hit[0] is not None else 0.12

    def side_x(self, z, sg, y=0.0):
        hit = self.torso_bvh.ray_cast(Vector((sg * 1.0, y, z)), Vector((-sg, 0, 0)))
        return hit[0].x if hit[0] is not None else 0.15 * sg

    def band(self, name, z0, z1, color, offset=0.024, mat="leather", bones=("spine_01", "pelvis", "spine_02"), namp=0.001):
        def pred(fi, c):
            return z0 - 0.04 < c.z < z1 + 0.04 and self.w(fi, *bones) > 0.5
        return self.shell(name, pred, [((0, 0, z0), (0, 0, -1)), ((0, 0, z1), (0, 0, 1))], offset=offset, smooth_it=3,
                          namp=namp, color=color, mat=mat, cover=False, reg=REG["core"])

    def belt(self, color="#3a2a1c", rope=False):
        Z = self.Z
        col = lin(color)
        self.band("belt", Z(0.945), Z(0.985) if not rope else Z(0.97), col, offset=0.027, mat="cloth" if rope else "leather", namp=0.003 if rope else 0.001)

    def sash(self, color, width=0.07, offset=0.026, flip=False, mat="cloth", ammo=False):
        """Diagonal band across the torso, shoulder to opposite hip."""
        Z = self.Z
        sg = -1 if flip else 1
        a = Vector((-0.13 * sg * self.k, 0, Z(1.41)))
        b = Vector((0.17 * sg * self.k, 0, Z(0.97)))
        d = (b - a).normalized()
        n = d.cross(Vector((0, 1, 0))).normalized()
        mid = (a + b) / 2

        def pred(fi, c):
            if self.w(fi, "upperarm", "lowerarm", "neck_01", "head") > 0.4:
                return False
            return abs((c - mid).dot(n)) < width and Z(0.9) < c.z and self.w(fi, "spine_01", "spine_02", "spine_03", "clavicle", "pelvis") > 0.5
        col = lin(color) if isinstance(color, str) else color
        if ammo:
            m = MB("ammo").set(mat="metal", bone="spine_02", reg=REG["core"], color="#a58a3c")
            for i in range(9):
                tt = 0.18 + 0.075 * i
                p = a.lerp(b, tt)
                if p.z < Z(1.0):
                    break
                y = self.front_y(p.z, p.x) - offset - 0.008
                c = Vector((p.x, y, p.z))
                m.tube(c - n.cross(Vector((0, 1, 0))) * 0.0 + d.cross(Vector((0, 1, 0))) * 0.0 + n * -0.026, c + n * 0.026, 0.0065, segs=5,
                       bone="spine_03" if p.z > Z(1.2) else "spine_02")
            self.pieces.append(m.finish())
        return self.shell("sash", pred, [(mid + n * width / 2, n), (mid - n * width / 2, -n), ((0, 0, Z(0.95)), (0, 0, -1))],
                          offset=offset, smooth_it=3, namp=0.004, nfreq=20, color_fn=self.dirt_fn(col, 0.9, 1.5, self.rng, dark=0.2),
                          mat=mat, cover=False, reg=REG["core"])

    def wraps(self, part, color):
        Z, rng = self.Z, self.rng
        col = lin(color) if isinstance(color, str) else color
        if part == "leg":
            z0, z1 = Z(0.115), Z(0.40)

            def pred(fi, c):
                return z0 - 0.04 < c.z < z1 + 0.04 and self.w(fi, "calf", "foot", "thigh") > 0.5

            def cfn(c):
                return mulc(col, (0.78 if ((c.z / self.k) * 22 + c.x * 6) % 1.0 < 0.25 else 1.0) * (0.75 + 0.25 * (c.z - z0) / (z1 - z0)))
            return self.shell("legwrap", pred, [((0, 0, z0), (0, 0, -1)), ((0, 0, z1), (0, 0, 1))], offset=0.021, smooth_it=2, namp=0.004, nfreq=40, color_fn=cfn, cover=False)
        obs = []
        for s in "lr":
            p0 = self.arm_plane(s, 0.2, lower=True)
            p1 = self.arm_plane(s, 0.92, lower=True)

            def pred(fi, c, s=s):
                return self.fw[fi].get("lowerarm_" + s, 0) + self.fw[fi].get("hand_" + s, 0) > 0.5

            def cfn(c):
                return mulc(col, 0.8 if (c.z / self.k * 30 + c.y * 10) % 1.0 < 0.3 else 1.0)
            obs.append(self.shell("armwrap_" + s, pred, [(p0[0], -Vector(p0[1]), p0[2]), p1], offset=0.006, smooth_it=1, namp=0.003, nfreq=40, color_fn=cfn, cover=False))
        return obs

    def sole(self, m, s, grow, thick, color, mat="leather"):
        """Sole cut to the outline of the foot."""
        pts = [Vector((v.co.x, v.co.y)) for v in self.ob.data.vertices
               if v.co.z < 0.05 * self.k and self.vw[v.index].get("foot_" + s, 0) + self.vw[v.index].get("ball_" + s, 0) > 0.5]
        hull = [pts[i] for i in geometry.convex_hull_2d(pts)]
        c = sum(hull, Vector((0, 0))) / len(hull)
        hull = [p + (p - c).normalized() * grow for p in hull]
        rings = [[m.bm.verts.new((p.x, p.y, z)) for p in hull] for z in (-0.002, thick)]
        n = len(hull)
        for i in range(n):
            j = (i + 1) % n
            m.bm.faces.new([rings[0][i], rings[0][j], rings[1][j], rings[1][i]])
        m.bm.faces.new(rings[1])
        m.bm.faces.new(list(reversed(rings[0])))
        fs = m._tag(rings[0] + rings[1], color=color, mat=mat, bone="foot_" + s, reg=REG["leg_" + s], smooth=False)
        bmesh.ops.recalc_face_normals(m.bm, faces=[f for f in fs if f.is_valid])

    def boots(self, color="#1b1a19", top=0.27):
        """Laced boots grown from the foot, toes smoothed away, with a lugged rubber sole and a cuff."""
        Z, col = self.Z, lin(color)
        m = MB("soles")
        for s in "lr":
            def pred(fi, c, s=s):
                w = self.fw[fi]
                return w.get("foot_" + s, 0) + w.get("ball_" + s, 0) + w.get("calf_" + s, 0) > 0.5 and c.z < Z(top) + 0.03

            def flare(co):
                return 0.006 * min(1.0, max(0.0, co.z / Z(top)))
            self.shell("boot_" + s, pred, [((0, 0, Z(top)), (0, 0, 1))], offset=0.013, flare=flare, smooth_it=10, namp=0.003, nfreq=22,
                       color_fn=lambda c: mulc(col, 1.35 if (c.z / self.k * 26) % 1.0 < 0.3 and c.z > Z(0.09) else 1.0), mat="leather", renormal=True, reg=REG["leg_" + s])
            self.sole(m, s, 0.014, 0.024, lin("#121212"), mat="rubber")
            # rounded toe cap over the toes
            tv = [v.co for v in self.ob.data.vertices if self.vw[v.index].get("ball_" + s, 0) > 0.5]
            if tv:
                x0, x1, y0, y1, z1 = min(c.x for c in tv), max(c.x for c in tv), min(c.y for c in tv), max(c.y for c in tv), max(c.z for c in tv)
                m.sphere(1.0, at=((x0 + x1) / 2, (y0 + y1) / 2 + 0.012, 0.012), scale=((x1 - x0) / 2 + 0.013, (y1 - y0) / 2 + 0.028, z1 + 0.010), segs=12, rings=8,
                         color=col, mat="leather", bone="ball_" + s, reg=REG["leg_" + s])
        self.pieces.append(m.finish())

    def sandals(self, color="#3b2c1e"):
        col = lin(color)
        m = MB("sandals").set(mat="leather")
        r = self.rig.head
        for s, sg in (("l", 1), ("r", -1)):
            fv = [v.co for v in self.ob.data.vertices if self.vw[v.index].get("foot_" + s, 0) + self.vw[v.index].get("ball_" + s, 0) > 0.6]
            x0, x1 = min(c.x for c in fv), max(c.x for c in fv)
            y0, y1 = min(c.y for c in fv), max(c.y for c in fv)
            self.sole(m, s, 0.007, 0.016, mulc(col, 0.8))

            def pred(fi, c, s=s):
                return self.fw[fi].get("foot_" + s, 0) + self.fw[fi].get("ball_" + s, 0) > 0.5
            ym = y0 + (y1 - y0) * 0.38
            self.shell("strap_" + s, pred, [((0, ym - 0.016, 0), (0, -1, 0)), ((0, ym + 0.016, 0), (0, 1, 0))], offset=0.005, smooth_it=0, namp=0, color=col, mat="leather", cover=False)
            ya = y0 + (y1 - y0) * 0.86
            self.shell("heel_" + s, pred, [((0, ya - 0.05, 0.0), (0, -1, 0.5)), ((0, 0, 0.012), (0, 0, -1))], offset=0.005, smooth_it=0, namp=0, color=col, mat="leather", cover=False)
        self.pieces.append(m.finish())

    def headwrap(self, color, style="wrap", stripes=None, mat="cloth"):
        Z, rng = self.Z, self.rng
        col = lin(color) if isinstance(color, str) else color
        hc = self.head_c
        u = self.fu
        if style in ("wrap", "turban", "bandana"):
            tilt = {"wrap": -0.45, "turban": -0.3, "bandana": 0.15}[style]
            off = {"wrap": 0.013, "turban": 0.03, "bandana": 0.008}[style]
            co = Vector((0, hc.y - self.head_hd * 0.6, self.brow_z + (0.25 * u if style == "bandana" else 0.05 * u)))

            def pred(fi, c):
                return self.w(fi, "head", "neck_01") > 0.5 and c.z > self.eye_z - 1.2 * u
            seed = Vector((rng.uniform(0, 9), rng.uniform(0, 9), 0))

            def cfn(c):
                k = 0.85 + 0.2 * noise.noise(c * 30 + seed)
                # wound cloth bands
                if ((c.z + c.y * 0.5 + c.x * 0.3) * (55 if style != "turban" else 38)) % 1.0 < 0.22:
                    k *= 0.72
                cc = stripes(c, col) if stripes else col
                return mulc(cc, k)
            ob = self.shell("headwrap", pred, [(co, (0, tilt, -1))], offset=off, smooth_it=2, namp=0.008 if style == "turban" else 0.004,
                            nfreq=28, color_fn=cfn, reg=REG["head"], ragged=[(co, (0, tilt, -1), 0.008)], mat=mat)
            if style != "turban" and rng.random() < 0.8:
                # knot and tails at the back
                m = MB("wrap_tail").set(mat="cloth", bone="head", reg=REG["head"], color=mulc(col, 0.85))
                by = hc.y + self.head_hd + 0.012
                bz = self.eye_z - 0.1 * u
                m.sphere(0.022 * self.k, at=(0.01, by, bz), scale=(1.2, 0.8, 0.9), segs=6, rings=4)
                for i, dx in enumerate((-0.025, 0.03)):
                    ln = rng.uniform(0.10, 0.22) * self.k
                    m.poly([(dx - 0.02, by, bz), (dx + 0.02, by + 0.005, bz), (dx + 0.035 + dx * 0.5, by + 0.03, bz - ln), (dx - 0.01 + dx * 0.5, by + 0.035, bz - ln * 0.9)], bone="neck_01")
                self.pieces.append(m.finish())
            return ob
        # shemagh: head, neck and lower face covered, eyes open
        def pred(fi, c):
            return self.w(fi, "head", "neck_01") > 0.5 or (c.z > self.neck.z - 0.02 and self.w(fi, "spine_03", "clavicle") > 0.5)

        def cut(c):
            front = c.y < hc.y - self.head_hd * 0.25
            return front and (self.eye_z - 0.33 * u) < c.z < (self.brow_z + 0.02 * u) and abs(c.x) < self.head_hw * 0.8
        seed = Vector((rng.uniform(0, 9), rng.uniform(0, 9), 0))

        def cfn(c):
            k = 0.85 + 0.22 * noise.noise(c * 26 + seed)
            cc = stripes(c, col) if stripes else col
            return mulc(cc, k)
        return self.shell("shemagh", pred, [((0, 0, self.neck.z - 0.035), (0, 0.25, -1))], offset=0.016, smooth_it=3, namp=0.007, nfreq=22,
                          color_fn=cfn, cut=cut, reg=REG["head"], ragged=[((0, 0, self.neck.z - 0.035), (0, 0.25, -1), 0.02)], mat=mat)

    def hair(self, color="#2a1e14", beard=False, long=False):
        rng = self.rng
        col = lin(color)
        hc, u = self.head_c, self.fu

        def pred(fi, c):
            if self.fw[fi].get("head", 0) < 0.5:
                return False
            back = (c.y - hc.y) / self.head_hd
            line = self.brow_z + 0.42 * u - max(0.0, back + 0.1) * (2.0 if long else 1.3) * u
            return c.z > line
        seed = Vector((rng.uniform(0, 9), 0, 0))
        self.shell("hair", pred, offset=0.009 if not long else 0.013, smooth_it=1, namp=0.006, nfreq=45, mat="hair", reg=REG["head"],
                   color_fn=lambda c: mulc(col, 0.75 + 0.5 * abs(noise.noise(c * 60 + seed))))
        if beard:
            def bpred(fi, c):
                if self.fw[fi].get("head", 0) < 0.4:
                    return False
                side = abs(c.x) / self.head_hw
                return c.z < self.mouth_z + 0.12 * u + side * 0.45 * u and c.z > self.chin_z - 0.25 * u and c.y < hc.y + 0.1 * self.head_hd

            def bcut(c):
                return abs(c.x) < 0.022 * self.k and abs(c.z - self.mouth_z) < 0.05 * u and c.y < hc.y - 0.5 * self.head_hd
            self.shell("beard", bpred, offset=0.012, smooth_it=1, namp=0.01, nfreq=50, mat="hair", reg=REG["head"], cut=bcut,
                       color_fn=lambda c: mulc(col, 0.7 + 0.5 * abs(noise.noise(c * 70 + seed))))

    def helmet(self, color="#474c30", band=True, foliage=0, net=False):
        rng = self.rng
        col = jitter(lin(color), rng, 0.1)
        hc, k = self.head_c, self.k
        rx_, ry_ = self.head_hw + 0.032 * k, self.head_hd + 0.030 * k
        top = self.head_top + 0.022 * k
        hz = 0.118 * k
        cz = top - hz
        m = MB("helmet").set(mat="paint", bone="head", reg=REG["head"])
        prof = [(0.0, hz), (0.35, hz * 0.94), (0.66, hz * 0.76), (0.88, hz * 0.45), (0.985, hz * 0.12), (1.0, -hz * 0.10), (1.045, -hz * 0.22), (1.0, -hz * 0.2), (0.93, -hz * 0.05)]
        segs = 14
        rings = []
        seed = Vector((rng.uniform(0, 9), 0, 0))
        for r, h in prof:
            if r == 0:
                rings.append([m.bm.verts.new((hc.x, hc.y, cz + h))])
            else:
                rings.append([m.bm.verts.new((hc.x + rx_ * r * math.cos(math.tau * i / segs), hc.y + 0.004 + ry_ * r * math.sin(math.tau * i / segs), cz + h)) for i in range(segs)])
        for a in range(len(rings) - 1):
            A, B = rings[a], rings[a + 1]
            for i in range(segs):
                j = (i + 1) % segs
                if len(A) == 1:
                    m.bm.faces.new([A[0], B[i], B[j]])
                else:
                    m.bm.faces.new([A[i], A[j], B[j], B[i]])
        fs = m._tag([v for r in rings for v in r], color=col)
        bmesh.ops.recalc_face_normals(m.bm, faces=list(fs))
        for f in fs:  # chipped paint and dust
            c = f.calc_center_median()
            n = noise.noise(c * 40 + seed)
            cc = mulc(col, 0.85 + 0.3 * n)
            if n > 0.42:
                cc = lin("#6d6a5c")
            if net and (int(c.x * 90) + int(c.y * 90) + int(c.z * 90)) % 2 == 0:
                cc = mulc(cc, 0.7)
            for l in f.loops:
                l[m.col] = cc
        if band:
            bz = cz - hz * 0.02
            m.lathe([(1.0, -0.012), (1.012, -0.012), (1.012, 0.012), (1.0, 0.012)], at=(hc.x, hc.y + 0.004, bz), segs=segs, color="#23241c", mat="rubber", scale=(rx_ * 1.0, ry_ * 1.0, 1))
        # chin straps hanging loose
        for sg in (1, -1):
            x = hc.x + sg * rx_ * 0.93
            m.poly([(x, hc.y - 0.01, cz - hz * 0.2), (x, hc.y + 0.012, cz - hz * 0.2), (x + sg * 0.012, hc.y + 0.02, cz - hz * 0.2 - 0.09 * k), (x + sg * 0.012, hc.y, cz - hz * 0.2 - 0.1 * k)], color="#3a3526", mat="cloth")
        for i in range(foliage):
            a = rng.uniform(0, math.tau)
            base = Vector((hc.x + rx_ * 0.95 * math.cos(a), hc.y + ry_ * 0.95 * math.sin(a), cz + rng.uniform(-0.01, 0.02)))
            out = Vector((math.cos(a), math.sin(a), 0))
            ln = rng.uniform(0.07, 0.11) * k
            up = Vector((0, 0, 1)) * rng.uniform(0.25, 0.8)
            tip = base + (out + up).normalized() * ln
            side = out.cross(Vector((0, 0, 1))) * rng.uniform(0.022, 0.034) * k
            g = jitter(lin(rng.choice(["#5d7030", "#6f7f38", "#7a7440", "#4e6230"])), rng, 0.15)
            mid = base.lerp(tip, 0.45) + Vector((0, 0, 0.012 * k))
            m.poly([base, mid + side, tip, mid - side], color=g, mat="matte")          # a leaf, not a spike
            m.poly([base, mid + side * 0.8 + out * 0.02, tip - side - Vector((0, 0, 0.03 * k)), mid - side * 0.2], color=mulc(g, 0.8), mat="matte")
        self.pieces.append(m.finish())

    def straw_hat(self, color="#b79a5c", brim=0.25, mat="straw"):
        rng = self.rng
        col = jitter(lin(color), rng, 0.08)
        hc, k = self.head_c, self.k
        base = self.brow_z + 0.035 * k
        m = MB("hat").set(mat=mat, bone="head", reg=REG["head"])
        segs = 16
        cr = max(self.head_hw, self.head_hd) + 0.012 * k
        prof = [(0.0, self.head_top - base + 0.03 * k), (cr * 0.55, self.head_top - base + 0.026 * k), (cr * 0.95, self.head_top - base - 0.01 * k), (cr, 0.0),
                (cr + brim * 0.5 * k, -0.02 * k), (cr + brim * k, -0.055 * k)]
        rings = []
        seed = rng.uniform(0, 9)
        for ri, (r, h) in enumerate(prof):
            if r == 0:
                rings.append([m.bm.verts.new((hc.x, hc.y + 0.01, base + h))])
            else:
                ring = []
                for i in range(segs):
                    a = math.tau * i / segs
                    rr = r
                    hh = h
                    if ri >= 4:
                        rr *= 1 + 0.10 * noise.noise(Vector((math.cos(a) * 2, math.sin(a) * 2, seed + ri)))
                        hh += 0.035 * k * noise.noise(Vector((math.cos(a) * 1.5, math.sin(a) * 1.5, seed)))
                    ring.append(m.bm.verts.new((hc.x + rr * math.cos(a), hc.y + 0.01 + rr * 1.06 * math.sin(a), base + hh)))
                rings.append(ring)
        for a in range(len(rings) - 1):
            A, B = rings[a], rings[a + 1]
            for i in range(segs):
                j = (i + 1) % segs
                if len(A) == 1:
                    m.bm.faces.new([A[0], B[i], B[j]])
                else:
                    m.bm.faces.new([A[i], A[j], B[j], B[i]])
        fs = m._tag([v for r in rings for v in r], color=col)
        bmesh.ops.recalc_face_normals(m.bm, faces=list(fs))
        for f in fs:
            c = f.calc_center_median()
            d = math.hypot(c.x - hc.x, c.y - hc.y)
            kk = 0.82 + 0.25 * noise.noise(c * 25) + (0.12 if int(d * 70) % 2 == 0 else 0.0)
            for l in f.loops:
                l[m.col] = mulc(col, kk)
        m.lathe([(1.0, 0.0), (1.02, 0.0), (1.02, 0.03 * k), (1.0, 0.03 * k)], at=(hc.x, hc.y + 0.01, base + 0.004), segs=segs,
                color=rng.choice(["#5a2f25", "#2e3a48", "#3a3a2a"]), mat="cloth", scale=(cr * 0.99, cr * 1.05, 1))
        self.pieces.append(m.finish())

    def transfer_weights(self, g, dl, limit_arm=0.6, free_fn=None):
        """Skin a free-standing bmesh from the nearest body surface (no head, legs folded into pelvis)."""
        tb = self._tb
        tb.faces.ensure_lookup_table()
        tdl = tb.verts.layers.deform.active
        remap = {}
        for n, i in self.gi.items():
            reg = L.bone_region(n)
            if reg.startswith("leg"):
                remap[i] = [(self.gi["pelvis"], 1.0)]
            elif reg.startswith("arm"):
                s = n[-2:]
                remap[i] = [(self.gi["upperarm" + s], limit_arm), (self.gi["spine_03"], 1 - limit_arm)]
            elif reg == "head":
                remap[i] = [(self.gi["spine_03"], 1.0)]
            else:
                remap[i] = [(i, 1.0)]
        sp = self.gi["spine_02"]
        for v in g.verts:
            loc, nrm, idx, dist = self.torso_bvh.find_nearest(v.co)
            f = tb.faces[idx]
            ws = poly_3d_calc([fv.co for fv in f.verts], loc)
            acc = {}
            for fv, bw in zip(f.verts, ws):
                for gi, w in fv[tdl].items():
                    for tgt, k in remap[gi]:
                        acc[tgt] = acc.get(tgt, 0.0) + w * bw * k
            fr = free_fn(v.co, dist) if free_fn else 0.0
            if fr > 0:
                for gi in list(acc):
                    acc[gi] *= (1 - fr)
                acc[sp] = acc.get(sp, 0.0) + fr
            tot = sum(acc.values()) or 1.0
            v[dl].clear()
            for gi, w in acc.items():
                if w / tot > 0.01:
                    v[dl][gi] = w / tot

    def drape(self, name, length, a0=0.0, a1=360.0, nseg=44, nring=13, pad=0.02, ripple=0.032, folds=9,
              color_fn=None, neck_r=0.075, square=0.0, ragged=0.03, holes=0.0, flare=0.14, mat="cloth", arm_follow=0.55):
        """Cloth laid over the shoulders and hanging: poncho (full circle), cape (back arc), shawl (short).
        Angles in degrees, 0 = front, 90 = the character's left. length in metres from the neck."""
        rng = self.rng
        k = self.k
        closed = abs((a1 - a0) - 360.0) < 1e-3
        n_ang = nseg if closed else nseg + 1
        nc = Vector((0, self.neck.y + 0.012, self.neck.z + 0.012 * k))
        ztop = self.head_top + 0.3
        ph = rng.uniform(0, math.tau)
        grid = []
        for i in range(n_ang):
            th = math.radians(a0 + (a1 - a0) * i / nseg)
            d = Vector((math.sin(th), -math.cos(th), 0))
            Lth = length * k
            if square > 0:
                Lth *= 1 + square * (1 / max(abs(math.cos(th + math.pi / 4)), abs(math.sin(th + math.pi / 4))) - 1)
            Lth *= 1 + 0.06 * math.sin(th * 3 + ph)
            # path over the body top
            pts = [nc + d * (neck_r * k)]
            r = neck_r * k
            prev_z = pts[0].z
            edge = False
            while not edge and r < 0.75:
                r += 0.02
                q = nc + d * r
                hit = self.torso_bvh.ray_cast(Vector((q.x, q.y, ztop)), Vector((0, 0, -1)))
                if hit[0] is None or hit[0].z < prev_z - 0.10:
                    edge = True
                    break
                z = min(hit[0].z + pad, prev_z)
                pts.append(Vector((q.x, q.y, z)))
                prev_z = z
            # hang from the edge
            last = pts[-1]
            drop = 0.0
            while drop < Lth:
                drop += 0.03
                rr = flare * drop + ripple * math.sin(folds * th + ph) * min(1.0, drop / 0.18) + 0.01
                pts.append(Vector((last.x, last.y, last.z - drop)) + d * rr)
            # resample by arc length
            acc = [0.0]
            for a, b in zip(pts, pts[1:]):
                acc.append(acc[-1] + (b - a).length)
            Lth = min(Lth, acc[-1])
            row = []
            for j in range(nring):
                s = Lth * j / (nring - 1)
                kk = 0
                while kk < len(acc) - 2 and acc[kk + 1] < s:
                    kk += 1
                t = (s - acc[kk]) / max(acc[kk + 1] - acc[kk], 1e-6)
                p = pts[kk].lerp(pts[kk + 1], min(1.0, t))
                row.append((p, j / (nring - 1), th))
            grid.append(row)
        g = bmesh.new()
        dl = g.verts.layers.deform.verify()
        col = g.loops.layers.float_color.new("Col")
        rl = g.faces.layers.int.new("reg")
        uv = g.loops.layers.uv.new("UVMap")
        V = [[g.verts.new(p) for p, _, _ in row] for row in grid]
        info = {}
        for i, row in enumerate(grid):
            for j, (p, s, th) in enumerate(row):
                info[V[i][j]] = (s, th)
        na = len(V)
        for i in range(na if closed else na - 1):
            i2 = (i + 1) % na
            for j in range(nring - 1):
                if holes > 0 and j > 2 and rng.random() < holes:
                    continue
                g.faces.new([V[i][j], V[i2][j], V[i2][j + 1], V[i][j + 1]])
        bmesh.ops.recalc_face_normals(g, faces=g.faces[:])
        for _ in range(3):
            bmesh.ops.smooth_vert(g, verts=[v for v in g.verts if info[v][0] > 0.01], factor=0.5, use_axis_x=True, use_axis_y=True, use_axis_z=True)
        for v in g.verts:
            s, th = info[v]
            if s > 0.98 and ragged:
                v.co.z += rng.uniform(-ragged, ragged * 0.6)
            for _ in range(2):
                loc, nrm, idx, dist = self.torso_bvh.find_nearest(v.co)
                inside = (v.co - loc).dot(nrm) < 0
                if inside or dist < pad * 0.8:
                    v.co = loc + nrm * pad * 0.85
        loose = [v for v in g.verts if not v.link_faces]
        if loose:
            bmesh.ops.delete(g, geom=loose, context='VERTS')
        hang0 = self.Z(1.05)

        def free(co, dist):
            return max(0.0, min(0.75, (dist - 0.05) / 0.12)) * (0.5 + 0.5 * min(1.0, max(0.0, (hang0 - co.z) / 0.2 + 0.5)))
        self.transfer_weights(g, dl, limit_arm=arm_follow, free_fn=free)
        for f in g.faces:
            f.smooth = True
            f[rl] = REG["core"]
            s = sum(info[v][0] for v in f.verts) / len(f.verts)
            th = info[f.verts[0]][1]
            c = f.calc_center_median()
            cc = color_fn(c, s, th) if color_fn else (0.5, 0.5, 0.5, 1)
            for l in f.loops:
                l[col] = cc
                ss, tt = info[l.vert]
                l[uv].uv = (tt * 0.45, ss * length)
        ob = L.new_object(name, g, self.groups, [mat])
        g.free()
        self.pieces.append(ob)
        return ob

    def blanket_fn(self, base, stripe=None, bands=(0.55, 0.62, 0.8, 0.86), dark=0.45, patches=0, patch_cols=None):
        rng = self.rng
        seed = Vector((rng.uniform(0, 90), rng.uniform(0, 90), rng.uniform(0, 90)))
        pcs = [(rng.uniform(0.25, 0.9), rng.uniform(0, math.tau), rng.uniform(0.05, 0.1), jitter(rng.choice(patch_cols or [base]), rng, 0.15)) for _ in range(patches)]

        def fn(c, s, th):
            col = base
            if stripe is not None:
                for a, b in zip(bands[0::2], bands[1::2]):
                    if a < s < b:
                        col = stripe
            col = mulc(col, 0.88 + 0.2 * noise.noise(c * 8 + seed))
            col = mixc(col, mulc(lin("#5a4a36"), 0.8), (s ** 3) * dark)
            for ps, pth, pr, pcol in pcs:
                dth = abs((th - pth + math.pi) % math.tau - math.pi)
                if abs(s - ps) < pr and dth < pr * 2.2:
                    col = pcol
            return col
        return fn

    def poncho(self, color, stripe=None, length=0.62, patches=2, patch_cols=None, holes=0.0, mat="cloth"):
        return self.drape("poncho", length, square=0.55, mat=mat, color_fn=self.blanket_fn(color, stripe, patches=patches, patch_cols=patch_cols), holes=holes)

    def cape(self, color, stripe=None, length=0.95, patches=1, patch_cols=None, mat="cloth"):
        return self.drape("cape", length, a0=70, a1=290, nseg=26, nring=15, ripple=0.04, folds=8, flare=0.08, mat=mat,
                          color_fn=self.blanket_fn(color, stripe, bands=(0.3, 0.36, 0.7, 0.78), patches=patches, patch_cols=patch_cols), ragged=0.05, arm_follow=0.3)

    def shawl(self, color, stripe=None, length=0.30, mat="cloth"):
        return self.drape("shawl", length, nring=8, ripple=0.016, folds=11, flare=0.25, mat=mat,
                          color_fn=self.blanket_fn(color, stripe, bands=(0.6, 0.8), dark=0.2), ragged=0.025)

    def bedroll(self, color, strap="#3a2a1c"):
        """Rolled blanket tied across the upper back: reads strongly from above."""
        rng = self.rng
        k = self.k
        col = lin(color) if isinstance(color, str) else color
        z = self.Z(1.30)
        y = self.back_y(z) + 0.075 * k
        m = MB("bedroll").set(mat="cloth", bone="spine_03", reg=REG["core"])
        a = Vector((-0.21 * k, y, z + 0.035 * k))
        b = Vector((0.21 * k, y + 0.01, z - 0.035 * k))
        fs = m.tube(a, b, 0.062 * k, segs=10, color=col)
        seed = rng.uniform(0, 9)
        for f in fs:
            c = f.calc_center_median()
            ang = math.atan2(c.z - z, c.y - y)
            kk = 0.8 + 0.25 * noise.noise(Vector((c.x * 20, ang * 2, seed)))
            if int((ang + 3.2) * 2.2) % 2 == 0:
                kk *= 0.85
            for l in f.loops:
                l[m.col] = mulc(col, kk)
        for t in (0.22, 0.78):
            c = a.lerp(b, t)
            m.tube(c - (b - a).normalized() * 0.012, c + (b - a).normalized() * 0.012, 0.066 * k, segs=10, color=strap, mat="leather")
        self.pieces.append(m.finish())

    def satchel(self, color="#6b5a3c", side=1):
        k = self.k
        col = jitter(lin(color), self.rng, 0.1)
        z = self.Z(0.90)
        x = self.side_x(z, side) + side * 0.05 * k
        m = MB("satchel").set(mat="cloth", bone="pelvis", reg=REG["core"])
        m.box((0.085 * k, 0.20 * k, 0.17 * k), at=(x, 0.03, z), color=col, bevel=0.02)
        m.box((0.09 * k, 0.21 * k, 0.07 * k), at=(x + side * 0.002, 0.03, z + 0.06 * k), color=mulc(col, 0.8), bevel=0.012)
        self.pieces.append(m.finish())

    def pouches(self, color="#4a4a30", n=3):
        k = self.k
        rng = self.rng
        col = lin(color)
        z = self.Z(0.93)
        m = MB("pouches").set(mat="cloth", bone="pelvis", reg=REG["core"])
        spots = [(-0.10, -1), (0.10, -1), (0.0, 1), (-0.10, 1), (0.11, 1)]
        rng.shuffle(spots)
        for x, fb in spots[:n]:
            y = (self.front_y(z, x * k) - 0.034) if fb < 0 else (self.back_y(z, x * k) + 0.034)
            m.box((0.075 * k, 0.045 * k, 0.095 * k), at=(x * k, y, z - 0.02 * k), color=jitter(col, rng, 0.15), bevel=0.012)
        # canteen at the back hip
        y = self.back_y(z, -0.02) + 0.05
        m.cyl(0.055 * k, 0.045 * k, at=(0.03 * k, y, z - 0.03 * k), axis=(0, 1, 0), segs=10, color="#55583a", mat="paint")
        self.pieces.append(m.finish())

    def necklace(self, crystal="#6ad6c8", clear=0.02, n=1, bone_charms=0, feathers=0):
        """Cord with a crystal pendant (and charms) on the chest."""
        rng = self.rng
        k = self.k
        m = MB("necklace").set(mat="leather", bone="spine_03", reg=REG["core"])
        for i in range(n):
            zc = self.Z(1.27 - 0.05 * i)
            x0 = rng.uniform(-0.02, 0.02) * k
            py = self.front_y(zc, x0) - clear - 0.008
            tip = Vector((x0, py, zc))
            for sg in (1, -1):
                a = Vector((sg * 0.065 * k, self.neck.y - 0.01, self.neck.z + 0.01 * k))
                mid = Vector((sg * 0.05 * k, self.front_y(self.Z(1.36), sg * 0.05 * k) - clear - 0.004, self.Z(1.36)))
                m.tube(a, mid, 0.0035, segs=4, color="#2a2018")
                m.tube(mid, tip + Vector((0, 0, 0.03 * k)), 0.0035, segs=4, color="#2a2018")
            cc = lin(crystal if i == 0 else rng.choice(["#b98cf0", "#f0c060", "#7fe0a0", "#e87a7a"]))
            h = rng.uniform(0.05, 0.075) * k
            m.lathe([(0.0, 0.03 * k), (0.016 * k, 0.012 * k), (0.018 * k, -h * 0.5), (0.0, -h)], at=tip, segs=6, color=cc, mat="crystal")
        zc = self.Z(1.24)
        for i in range(bone_charms):
            x = rng.uniform(-0.07, 0.07) * k
            py = self.front_y(zc, x) - clear - 0.006
            a = Vector((x, py, zc + rng.uniform(0.0, 0.05)))
            b = a + Vector((rng.uniform(-0.01, 0.01), -0.004, -rng.uniform(0.04, 0.06) * k))
            m.tube(a, b, 0.006 * k, r2=0.004 * k, segs=5, color="#d8cfb4", mat="matte")
        for i in range(feathers):
            x = rng.uniform(-0.08, 0.08) * k
            py = self.front_y(zc, x) - clear - 0.008
            a = Vector((x, py, zc + 0.02))
            ln = rng.uniform(0.08, 0.12) * k
            m.poly([a + Vector((-0.012, 0, 0)), a + Vector((0.012, 0, 0)), a + Vector((0.006, -0.004, -ln)), a + Vector((-0.004, -0.004, -ln))],
                   color=rng.choice(["#d9d2c0", "#2a2622", "#8a4a2a", "#c8a24a"]), mat="matte")
        self.pieces.append(m.finish())

    def face_paint(self, style, dirt=0.3):
        """Mud / ash on the skin via vertex colour. Call before finish()."""
        rng = self.rng
        me = self.ob.data
        cols = me.color_attributes["Col"].data
        ash = lin("#c9c4b8")
        mud = lin("#6b5238")
        char = lin("#3a3632")
        u, hc = self.fu, self.head_c
        seed = Vector((rng.uniform(0, 9), rng.uniform(0, 9), 0))
        for p in me.polygons:
            c = p.center
            w = self.fw[p.index] if p.index < len(self.fw) else {}
            col = None
            headw = w.get("head", 0)
            if headw > 0.5 and c.y < hc.y + 0.2 * self.head_hd:
                e = (c.z - self.eye_z) / u
                if style == "band" and -0.22 < e < 0.3:
                    col = mulc(char, 1.0)
                elif style == "ash" and e > -1.2:
                    col = mulc(ash, 1.15 + 0.3 * noise.noise(c * 60 + seed))
                elif style == "mud" and (e < -0.3 or noise.noise(c * 40 + seed) > 0.1):
                    col = mulc(mud, 1.3)
                elif style == "stripes" and int((c.x / self.head_hw) * 3.2 + 10) % 2 == 0 and e < 0.6:
                    col = ash
                elif style == "half" and c.x > 0.004:
                    col = mulc(ash, 1.1)
                elif style == "skull":
                    col = mulc(ash, 1.2) if not (-0.25 < e < 0.25 and abs(abs(c.x) - 0.03 * self.k) < 0.02 * self.k) else mulc(char, 0.8)
            if col is None:
                # grime on hands, forearms, feet and shins
                g = w.get("hand_l", 0) + w.get("hand_r", 0) + 0.5 * (w.get("lowerarm_l", 0) + w.get("lowerarm_r", 0))
                g += w.get("foot_l", 0) + w.get("foot_r", 0) + w.get("ball_l", 0) + w.get("ball_r", 0) + 0.6 * (w.get("calf_l", 0) + w.get("calf_r", 0))
                g = min(1.0, g) * dirt * (0.7 + 0.6 * abs(noise.noise(c * 30 + seed)))
                col = mixc((1, 1, 1, 1), mulc(mud, 1.6), g)
            for li in p.loop_indices:
                cols[li].color = col

    # ------------------------------------------------------------------------------------------
    # Hand props
    # ------------------------------------------------------------------------------------------
    def rifle(self, kind="m16"):
        k = 1.0
        o = self.rig.head["prop_r"]   # grip
        m = MB("prop_rifle").set(mat="metal", bone="prop_r", color="#1b1c1e", reg="prop_rifle")
        P = lambda x, y, z: (o.x + x, o.y + y, o.z + z)
        if kind == "m16":
            black = "#1a1b1d"
            m.box((0.045, 0.21, 0.065), at=P(0, -0.035, 0.075), color="#202124", bevel=0.006)          # receiver
            m.extrude_profile([(0.02, 0.0), (-0.02, 0.01), (-0.035, 0.045), (0.015, 0.045), (0.045, -0.07), (0.01, -0.085)], 0.032, at=P(0, 0, 0), color=black, mat="rubber")  # pistol grip
            m.extrude_profile([(0.07, 0.105), (0.07, 0.05), (0.30, 0.005), (0.325, 0.005), (0.325, 0.085), (0.30, 0.10)], 0.04, at=P(0, 0, 0), color=black, mat="rubber")  # stock
            m.extrude_profile([(-0.14, 0.105), (-0.14, 0.045), (-0.42, 0.052), (-0.42, 0.098)], 0.052, at=P(0, 0, 0), color="#232426", mat="rubber")  # handguard
            m.tube(P(0, -0.42, 0.078), P(0, -0.70, 0.078), 0.009, segs=6, color="#28292c")              # barrel
            m.tube(P(0, -0.70, 0.078), P(0, -0.745, 0.078), 0.012, segs=6, color="#18191b")             # flash hider
            m.extrude_profile([(-0.52, 0.085), (-0.545, 0.085), (-0.535, 0.145), (-0.525, 0.145)], 0.012, at=P(0, 0, 0), color=black)  # front sight
            m.extrude_profile([(0.06, 0.105), (0.05, 0.145), (-0.09, 0.145), (-0.11, 0.105), (-0.08, 0.105), (-0.075, 0.13), (0.035, 0.13), (0.04, 0.105)], 0.018, at=P(0, 0, 0), color=black)  # carry handle
            m.extrude_profile([(-0.06, 0.045), (-0.105, 0.045), (-0.115, -0.085), (-0.07, -0.09)], 0.024, at=P(0, 0, 0), color="#2a2b2e")  # magazine
            pts = dict(grip=P(0, 0, 0.0), fore=P(0, -0.30, 0.05), butt=P(0, 0.325, 0.05), muzzle=P(0, -0.745, 0.078))
        else:  # AK pattern with wooden furniture
            wood = jitter(lin(self.rng.choice(["#6a3f22", "#7a4a26", "#5a3520"])), self.rng, 0.1)
            m.box((0.04, 0.24, 0.06), at=P(0, -0.05, 0.07), color="#1c1d1f", bevel=0.005)
            m.extrude_profile([(0.02, 0.0), (-0.02, 0.01), (-0.03, 0.045), (0.015, 0.045), (0.05, -0.065), (0.015, -0.08)], 0.03, at=P(0, 0, 0), color=wood, mat="wood")
            m.extrude_profile([(0.07, 0.10), (0.07, 0.05), (0.29, -0.01), (0.31, -0.01), (0.31, 0.075), (0.29, 0.085)], 0.038, at=P(0, 0, 0), color=wood, mat="wood")
            m.extrude_profile([(-0.17, 0.10), (-0.17, 0.045), (-0.36, 0.05), (-0.36, 0.09)], 0.046, at=P(0, 0, 0), color=wood, mat="wood")
            m.tube(P(0, -0.36, 0.07), P(0, -0.60, 0.07), 0.009, segs=6, color="#222325")
            m.tube(P(0, -0.20, 0.098), P(0, -0.47, 0.098), 0.008, segs=6, color="#222325")               # gas tube
            m.extrude_profile([(-0.47, 0.08), (-0.49, 0.08), (-0.485, 0.135), (-0.475, 0.135)], 0.012, at=P(0, 0, 0), color="#1a1b1d")
            # curved magazine
            prof = [(-0.06, 0.045), (-0.11, 0.045), (-0.135, -0.03), (-0.175, -0.11), (-0.13, -0.125), (-0.095, -0.05)]
            m.extrude_profile(prof, 0.026, at=P(0, 0, 0), color="#2b2c2f")
            pts = dict(grip=P(0, 0, 0.0), fore=P(0, -0.27, 0.05), butt=P(0, 0.31, 0.04), muzzle=P(0, -0.60, 0.07))
        ob = m.finish()
        self.props.append(ob)
        self.pp.update({n: Vector(p) for n, p in pts.items()})
        self._set_muzzle(pts["muzzle"])
        return ob

    def _set_muzzle(self, pt):
        arm = self.arm
        L.activate(arm)
        bpy.ops.object.mode_set(mode='EDIT')
        b = arm.data.edit_bones["muzzle"]
        b.head = pt
        b.tail = (pt[0], pt[1] - 0.08, pt[2])
        bpy.ops.object.mode_set(mode='OBJECT')
        self.rig = L.Rig(arm)

    def shovel(self):
        o = self.rig.head["prop_l"]
        m = MB("prop_shovel").set(mat="wood", bone="prop_l", color="#6a4a2c", reg="prop_shovel")
        top = Vector((o.x, o.y, o.z + 0.50))
        tip = Vector((o.x, o.y, o.z - 0.20))
        m.tube((o.x, o.y, o.z - 0.02), top, 0.016, segs=6)
        m.box((0.10, 0.03, 0.03), at=top, color="#5a3d24", bevel=0.008)
        m.extrude_profile([(-0.004, 0.0), (0.004, 0.0), (0.008, -0.17), (0.0, -0.20), (-0.008, -0.17)], 0.13, at=(o.x, o.y, o.z), color="#3a3b3c", mat="metal")
        self.props.append(m.finish())
        self.pp.update(sh_tip=tip, sh_mid=Vector((o.x, o.y, o.z + 0.16)), sh_top=top)

    def staff(self, crystal="#7fe8d8"):
        rng = self.rng
        o = self.rig.head["prop_r"]
        k = self.k
        m = MB("prop_staff").set(mat="wood", bone="prop_r", color="#5b4028", reg="prop_staff")
        foot = Vector((o.x, o.y, o.z - 1.10 * k))
        ln = 1.78 * k
        prev = foot.copy()
        n = 7
        for i in range(1, n + 1):
            p = foot + Vector((0.012 * math.sin(i * 1.7), 0.012 * math.cos(i * 2.3), ln * i / n))
            m.tube(prev, p, 0.019 * k - 0.0012 * i, r2=0.019 * k - 0.0012 * (i + 1), segs=6, color=mulc(lin("#5b4028"), 0.85 + 0.1 * (i % 2)))
            prev = p
        top = prev
        # forked head holding a crystal
        for sg in (1, -1):
            m.tube(top, top + Vector((0.05 * sg, 0, 0.10 * k)), 0.012 * k, r2=0.007 * k, segs=5)
        cc = lin(crystal)
        m.lathe([(0.0, 0.11 * k), (0.03 * k, 0.05 * k), (0.035 * k, -0.02 * k), (0.0, -0.06 * k)], at=top + Vector((0, 0, 0.09 * k)), segs=6, color=cc, mat="crystal")
        m.tube(top + Vector((0, 0, -0.03)), top + Vector((0, 0, 0.02)), 0.024 * k, segs=6, color="#c9b98a", mat="cloth")
        for i in range(4):  # feathers and bone charms on cords
            a = rng.uniform(0, math.tau)
            d = Vector((math.cos(a), math.sin(a), 0))
            base = top + Vector((0, 0, -0.01)) + d * 0.02
            ln2 = rng.uniform(0.12, 0.22) * k
            end = base + d * 0.03 + Vector((0, 0, -ln2))
            side = d.cross(Vector((0, 0, 1))) * 0.016
            if i % 2 == 0:
                m.poly([base, end - side, end + Vector((0, 0, -0.07 * k)), end + side], color=rng.choice(["#e0d8c4", "#2a2622", "#8a3a22", "#c8a24a"]), mat="matte")
            else:
                m.tube(base, end, 0.003, segs=4, color="#2a2018", mat="leather")
                m.tube(end, end + Vector((0, 0, -0.05 * k)), 0.007 * k, r2=0.004 * k, segs=5, color="#d8cfb4", mat="matte")
        self.props.append(m.finish())
        self.pp.update(foot=foot, grip=foot + Vector((0, 0, 1.18 * k)), staff_top=top + Vector((0, 0, 0.12 * k)))
        self._set_muzzle(tuple(top + Vector((0, 0, 0.12 * k))))

    def crystal_prop(self, color="#7fe8d8"):
        o = self.rig.head["prop_l"]
        k = self.k
        m = MB("prop_crystal").set(mat="crystal", bone="prop_l", color=color, reg="prop_crystal")
        c = Vector((o.x, o.y, o.z))
        m.lathe([(0.0, 0.16 * k), (0.045 * k, 0.07 * k), (0.05 * k, -0.06 * k), (0.0, -0.18 * k)], at=c, segs=6)
        m.lathe([(0.0, 0.10 * k), (0.022 * k, 0.04 * k), (0.022 * k, -0.02 * k), (0.0, -0.05 * k)], at=c + Vector((0.04 * k, 0.01, 0.02)), axis=(0.5, 0.1, 1), segs=5, color=mulc(lin(color), 0.8))
        self.props.append(m.finish())
        self.pp.update(cry=c)

    # ------------------------------------------------------------------------------------------
    def stumps(self):
        r = self.rig.head
        k = self.k
        m = MB("stumps").set(mat="gore")
        red, dark, bone = lin("#7a0c0a"), lin("#3a0504"), lin("#d9cdb4")
        if getattr(self, "mechanical", False):          # an android inside: dark socket, steel core
            m.set(mat="metal")
            red, bone = lin("#1c1e21"), lin("#8d9399")
        specs = [("arm_l", "upperarm_l", "lowerarm_l", "spine_03", 0.043), ("arm_r", "upperarm_r", "lowerarm_r", "spine_03", 0.043),
                 ("leg_l", "thigh_l", "calf_l", "pelvis", 0.072), ("leg_r", "thigh_r", "calf_r", "pelvis", 0.072),
                 ("head", "neck_01", "head", "spine_03", 0.046)]
        for reg, bone_n, nxt, parent, rad in specs:
            p = r[bone_n]
            d = (r[nxt] - p).normalized()
            rad *= k
            for which, bn, rg, sgn in (("body", parent, "core", 1), ("limb", bone_n, reg, -1)):
                c = p + d * (0.012 * k * sgn)
                m.lathe([(rad, 0.0), (rad * 0.7, 0.012 * k), (rad * 0.3, 0.018 * k), (0.0, 0.018 * k)], at=c, axis=d * sgn, segs=8, color=red, bone=bn, reg=REG[rg])
                m.cyl(rad * 0.26, 0.03 * k, at=c + d * sgn * 0.02 * k, axis=d * sgn, segs=6, color=bone, mat="matte", bone=bn, reg=REG[rg])
        self.pieces.append(m.finish())

    def strip_covered(self):
        me = self.ob.data
        if self.covered:
            bm = bmesh.new()
            bm.from_mesh(me)
            bm.faces.ensure_lookup_table()
            bmesh.ops.delete(bm, geom=[bm.faces[i] for i in self.covered if i < len(bm.faces)], context='FACES')
            loose = [v for v in bm.verts if not v.link_faces]
            if loose:
                bmesh.ops.delete(bm, geom=loose, context='VERTS')
            bm.to_mesh(me)
            bm.free()

    def frozen(self, name, bone, pose, xform=None):
        """The dressed human as one static mesh in a given Pose, rigid on `bone`: vehicle crews."""
        self.strip_covered()
        for p in [self.ob] + self.pieces:
            for md in list(p.modifiers):
                p.modifiers.remove(md)
            p.parent = None
            if "reg" not in p.data.attributes:
                p.data.attributes.new("reg", 'INT', 'FACE')
        ob = L.join([self.ob] + self.pieces, name)
        ob.matrix_world = Matrix.Identity(4)
        rest = self.rig.rest
        posed = pose.matrices()
        M = {b: posed[b] @ rest[b].inverted() for b in rest}
        names = [g.name for g in ob.vertex_groups]
        X = xform or Matrix.Identity(4)
        for v in ob.data.vertices:
            acc, tot = Vector(), 0.0
            for g in v.groups:
                m = M.get(names[g.group])
                if m is not None and g.weight > 0:
                    acc += (m @ v.co) * g.weight
                    tot += g.weight
            v.co = X @ (acc / tot if tot > 0 else v.co)
        ob.vertex_groups.clear()
        ob.vertex_groups.new(name=bone).add(range(len(ob.data.vertices)), 1.0, 'REPLACE')
        for d in ob.data.attributes["reg"].data:
            d.value = REG["core"]
        bpy.data.objects.remove(self.arm, do_unlink=True)
        return ob

    def finish(self, name="unit", tex=1024, bake=True):
        """Remove covered skin, join everything, split into detachable regions, skin to the rig."""
        self.strip_covered()
        self.stumps()
        objs = L.finalize(self.arm, [self.ob] + self.pieces + self.props, name, tex=tex, bake=bake)
        self.parts = {o.name: o for o in objs if o.type == 'MESH'}
        return objs
