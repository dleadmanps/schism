# Unbound infantry: ub_rifleman variants (randomised guerrilla wardrobe) and ub_shaman.
#   blender -b --python tools/blender/unit_ub_infantry.py -- [v0 v1 ... shaman] [--nobake] [--preview]
# Output: assets/units/ub_rifleman_v<N>.glb, assets/units/ub_shaman.glb
import sys, os, math, random
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bpy
from mathutils import Vector
import unit_lib as L
from unit_lib import lin, mulc
from unit_human import Body
from unit_anim import Hum

C = dict(linen="#b5a88a", sheet="#c9c2ae", olive="#6a6b45", rust="#8a4a2c", indigo="#3f4a66", ochre="#a8823c",
         wool="#6e6a62", brown="#5e4a36", maroon="#6a2e2a", sage="#7d8668", black="#2e2c2a", red="#8c3a2e",
         mustard="#b08e3a", teal="#3e6a66", khaki="#8f8763", cream="#d6cdb2", od="#4d5236")
PATCH = [lin(C[k]) for k in ("linen", "rust", "indigo", "ochre", "wool", "brown", "sage", "khaki")]

RACE = {"skin_a": dict(caucasian=1.0, asian=0.0, african=0.0), "skin_b": dict(caucasian=0.0, asian=0.0, african=1.0),
        "skin_c": dict(caucasian=0.0, asian=1.0, african=0.0), "skin_d": dict(caucasian=1.0, asian=0.0, african=0.0)}

# head: helmet | helmet_leaf | wrap | turban | bandana | shemagh | straw | hair | bald
# over: poncho | cape | shawl | vest | none      top: long | torn | short | none | bare
# colour specs are "name" or "name/pattern" with pattern stripe | check | floral (faded printed sheets)
VARIANTS = [
    dict(skin="skin_a", age=0.55, muscle=0.65, weight=0.40, height=0.55, head="helmet", top=("torn", "sheet/stripe"), over="vest", pants=("ragged", "brown"),
         feet="sandals", extras=("necklace3", "rope", "pouches", "armwrap", "bandolier:brown", "shawl2:wool:rust"), paint="band", rifle="m16", hair="#2a1e14"),
    dict(skin="skin_c", age=0.45, muscle=0.5, weight=0.30, height=0.42, head="wrap:rust", top=("long", "linen"), over="poncho:wool:cream", pants=("long", "brown"),
         feet="bare", extras=("necklace2", "rope"), paint="mud", rifle="ak", hair="#15110e"),
    dict(skin="skin_b", age=0.4, muscle=0.7, weight=0.42, height=0.62, head="straw", top=("short", "sage/check"), over="none", pants=("short", "khaki"),
         feet="sandals", extras=("bandolier:maroon", "bedroll:wool", "legwrap", "necklace2", "belt", "pouches"), paint="none", rifle="ak", hair="#0e0c0a"),
    dict(skin="skin_d", age=0.8, muscle=0.5, weight=0.35, height=0.5, head="hair", top=("bare", ""), over="cape:red:ochre", pants=("ragged", "wool"),
         feet="bare", extras=("necklace5", "rope", "armwrap", "satchel"), paint="ash", rifle="m16", hair="#8a8478", beard=True),
    dict(skin="skin_a", age=0.5, muscle=0.6, weight=0.5, height=0.5, head="shemagh:sheet/check", top=("long", "brown"), over="vest", pants=("long", "indigo/stripe"),
         feet="sandals", extras=("rope", "pouches", "satchel", "necklace2", "sash:ochre"), paint="none", rifle="ak", hair="#3a2a1c"),
    dict(skin="skin_c", age=0.35, muscle=0.55, weight=0.33, height=0.38, head="helmet_leaf", top=("short", "cream/floral"), over="shawl:sheet/floral:indigo", pants=("ragged", "black"),
         feet="bare", extras=("necklace3", "rope", "legwrap", "bandolier:brown"), paint="stripes", rifle="m16", hair="#15110e"),
    dict(skin="skin_b", age=0.5, muscle=0.75, weight=0.45, height=0.7, head="turban:indigo", top=("none", "cream"), over="none", pants=("long", "rust/stripe"),
         feet="sandals", extras=("sash:ochre", "satchel", "necklace5", "belt", "armwrap", "bedroll:sheet/check"), paint="half", rifle="m16", hair="#0e0c0a"),
    dict(skin="skin_a", age=0.42, muscle=0.6, weight=0.38, height=0.6, head="bandana:red", top=("torn", "sheet"), over="cape:sheet/floral:sage", pants=("long", "indigo"),
         feet="sandals", extras=("belt", "pouches", "necklace3", "bandolier:brown"), paint="mud", rifle="ak", hair="#5a3a1e", beard=True),
    dict(skin="skin_d", age=0.7, muscle=0.45, weight=0.3, height=0.45, head="boonie:khaki", top=("long", "maroon"), over="poncho:sheet/stripe:rust", pants=("short", "brown"),
         feet="bare", extras=("legwrap", "necklace3", "rope"), paint="none", rifle="m16", hair="#a09a8c", beard=True),
    dict(skin="skin_c", age=0.5, muscle=0.6, weight=0.4, height=0.5, head="bald", top=("short", "mustard"), over="vest", pants=("long", "wool/check"),
         feet="sandals", extras=("bedroll:red", "rope", "necklace5", "armwrap", "sash:teal"), paint="skull", rifle="ak", hair="#15110e"),
    dict(skin="skin_b", age=0.3, muscle=0.5, weight=0.25, height=0.35, head="wrap:sheet/floral", top=("torn", "teal"), over="shawl:wool:mustard", pants=("ragged", "linen"),
         feet="bare", extras=("necklace3", "rope", "armwrap", "bandolier:brown", "satchel"), paint="ash", rifle="ak", hair="#0e0c0a"),
    dict(skin="skin_a", age=0.65, muscle=0.8, weight=0.62, height=0.72, head="hair", top=("none", "wool"), over="poncho:brown:sheet", pants=("long", "khaki/check"),
         feet="sandals", extras=("necklace2", "belt", "legwrap"), paint="stripes", rifle="m16", hair="#6a4a2a", beard=True),
    dict(skin="skin_d", age=0.6, muscle=0.55, weight=0.36, height=0.58, head="helmet", top=("long", "cream/stripe"), over="cape:wool:indigo", pants=("short", "maroon"),
         feet="sandals", extras=("necklace3", "rope", "legwrap", "pouches", "sash:rust"), paint="mud", rifle="ak", hair="#8a8478"),
    dict(skin="skin_c", age=0.4, muscle=0.65, weight=0.48, height=0.47, head="boonie:olive", top=("bare", ""), over="none", pants=("long", "sheet/stripe"),
         feet="bare", extras=("necklace5", "bandolier:maroon", "bedroll:mustard", "rope", "armwrap", "satchel"), paint="half", rifle="m16", hair="#15110e"),
]

SHAMAN = dict(skin="skin_d", age=0.85, muscle=0.4, weight=0.3, height=0.48, head="turban:cream", top=("long", "cream"), over="cape:sheet:teal", pants=("long", "linen"),
              feet="bare", extras=("necklace5", "sash:teal", "rope", "satchel", "armwrap"), paint="ash", rifle=None, hair="#b8b2a4", beard=True, long_tunic=True)


def col(spec):
    name = spec.split("/")[0]
    return lin(C[name]) if name in C else lin(name)


def cmat(spec):
    return "cloth" + spec.split("/")[1] if "/" in spec else "cloth"


def dress(b, v):
    rng = b.rng
    over = v["over"].split(":")
    clear = 0.006
    # skin first (paint), then layers from the inside out
    b.face_paint(v["paint"], dirt=0.75)
    pstyle, pcol = v["pants"]
    b.pants(L.jitter(col(pcol), rng), style=pstyle, patches=rng.randint(2, 4), patch_cols=PATCH, mat=cmat(pcol))
    sleeves, tcol = v["top"]
    if sleeves != "bare":
        b.shirt(L.jitter(col(tcol), rng), sleeves=sleeves, hem=0.80 if v.get("long_tunic") else rng.uniform(0.84, 0.9), patches=rng.randint(1, 3),
                patch_cols=PATCH, open_neck=rng.uniform(0.0, 0.03), mat=cmat(tcol))
        clear = 0.024
    ex = v["extras"]
    if "legwrap" in ex:
        b.wraps("leg", L.jitter(col(rng.choice(["linen", "wool", "khaki"])), rng))
    if "armwrap" in ex and sleeves in ("bare", "none", "short", "torn"):
        b.wraps("arm", L.jitter(col(rng.choice(["linen", "sheet", "rust"])), rng))
    if "belt" in ex:
        b.belt()
    if "rope" in ex:
        b.belt("#8a7a55", rope=True)
    if over[0] == "vest":
        b.vest()
        clear = 0.045
    for e in ex:
        if e.startswith("sash"):
            b.sash(L.jitter(col(e.split(":")[1]), rng), offset=clear + 0.012, flip=True)
        if e.startswith("bandolier"):
            b.sash(L.jitter(col(e.split(":")[1]), rng), offset=clear + 0.010, width=0.055, mat="leather", ammo=True)
    if "pouches" in ex:
        b.pouches(n=rng.randint(2, 4))
    if "satchel" in ex:
        b.satchel(side=rng.choice([1, -1]))
    if over[0] == "poncho":
        b.poncho(L.jitter(col(over[1]), rng), stripe=col(over[2]), length=rng.uniform(0.55, 0.68), patches=3, patch_cols=PATCH, mat=cmat(over[1]))
        clear = 0.05
    elif over[0] == "cape":
        b.cape(L.jitter(col(over[1]), rng), stripe=col(over[2]), length=rng.uniform(0.8, 1.0), patches=3, patch_cols=PATCH, mat=cmat(over[1]))
    elif over[0] == "shawl":
        b.shawl(L.jitter(col(over[1]), rng), stripe=col(over[2]), mat=cmat(over[1]))
        clear = 0.05
    for e in ex:
        if e.startswith("shawl2"):
            s = e.split(":")
            b.shawl(L.jitter(col(s[1]), rng), stripe=col(s[2]), length=0.26, mat=cmat(s[1]))
            clear = 0.06
        if e.startswith("bedroll"):
            b.bedroll(L.jitter(col(e.split(":")[1]), rng))
    for e in ex:
        if e.startswith("necklace"):
            n = int(e[8:] or 1)
            b.necklace(crystal=rng.choice(["#6ad6c8", "#b98cf0", "#f0c060", "#7fe0a0"]), clear=clear, n=min(n, 3), bone_charms=max(1, n - 1), feathers=max(1, n - 2))
    if v["feet"] == "sandals":
        b.sandals()
    head = v["head"].split(":")
    h = head[0]
    if h == "helmet":
        b.helmet(band=True, net=rng.random() < 0.5)
    elif h == "helmet_leaf":
        b.helmet(band=True, foliage=16)
    elif h in ("wrap", "turban", "bandana"):
        if h == "bandana":
            b.hair(v["hair"], beard=v.get("beard", False))
        b.headwrap(L.jitter(col(head[1]), rng), style=h, mat=cmat(head[1]))
        if h != "bandana" and v.get("beard"):
            b.hair(v["hair"], beard=True)
    elif h == "shemagh":
        b.headwrap(L.jitter(col(head[1]), rng), style="shemagh", mat=cmat(head[1]))
    elif h == "straw":
        b.hair(v["hair"], beard=v.get("beard", False))
        b.straw_hat(brim=rng.uniform(0.15, 0.20))
    elif h == "boonie":
        b.hair(v["hair"], beard=v.get("beard", False))
        b.straw_hat(color=C[head[1]], brim=rng.uniform(0.09, 0.12), mat="cloth")
    elif h == "hair":
        b.hair(v["hair"], beard=v.get("beard", False), long=True)
    elif h == "bald" and v.get("beard"):
        b.hair(v["hair"], beard=True)


RIFLE_ACTIONS = [("idle", "idle", 4.0, True, 2), ("move", "move", 0.7, True, 1), ("fire", "fire", 1.0, True, 1), ("death", "death", 1.3, False, 1),
                 ("dig", "dig", 1.3, True, 1), ("enter", "enter", 1.1, False, 1), ("emerge", "emerge", 1.3, False, 1)]
SHAMAN_ACTIONS = [("idle", "idle", 4.0, True, 2), ("move", "move", 1.0, True, 1), ("fire", "fire", 1.2, True, 1), ("death", "death", 1.4, False, 1),
                  ("plant", "plant", 4.0, False, 2), ("dig", "dig", 1.3, True, 1), ("enter", "enter", 1.1, False, 1), ("emerge", "emerge", 1.3, False, 1)]


def build(name, v, seed, bake=True, preview=False, tex=1024):
    L.reset()
    macro = dict(gender=1.0, age=v["age"], muscle=v["muscle"], weight=v["weight"], height=v["height"], race=RACE[v["skin"]])
    b = Body(macro=macro, skin=v["skin"], seed=seed)
    dress(b, v)
    if v["rifle"]:
        b.rifle(v["rifle"])
        weapon = "rifle"
        actions = RIFLE_ACTIONS
    else:
        b.staff()
        b.crystal_prop()
        weapon = "staff"
        actions = SHAMAN_ACTIONS
    b.shovel()
    objs = b.finish(name, tex=tex, bake=bake)
    baker = L.Baker(b.arm)
    hum = Hum(baker.rig, weapon=weapon, props=b.pp)
    for an, meth, secs, loop, step in actions:
        baker.bake(an, getattr(hum, meth), secs, loop=loop, step=step)
    L.export_glb(os.path.join(L.OUT, name + ".glb"), objs)
    if preview:
        L.preview_stage()
        sh = b.parts.get("prop_shovel")
        cr = b.parts.get("prop_crystal")
        shots = [("idle", 0, 0), ("idle", 30, 120), ("idle", 60, 240), ("move", 4, 0), ("move", 12, 90), ("fire", 0, 0), ("fire", 2, 200), ("death", 39, 30)]
        if "--fire" in sys.argv:
            shots = [("fire", 0, 0), ("fire", 0, 60), ("fire", 0, 120), ("fire", 0, 180), ("fire", 0, 240), ("fire", 0, 300), ("fire", 2, 30), ("dig", 8, 0)]
        elif weapon == "staff":
            shots = [("idle", 0, 0), ("idle", 30, 120), ("move", 6, 0), ("move", 20, 240), ("fire", 18, 0), ("plant", 36, 0), ("plant", 80, 60), ("death", 42, 30)]
        made = L.lineup(b.arm, baker, shots, spacing=1.5)
        L.render(os.path.join(L.PREVIEW, name + "_game.png"), res=(1920, 420), ortho=13.5, target=(0, 0, 0.75))
        L.render(os.path.join(L.PREVIEW, name + "_close.png"), res=(1920, 900), ortho=6.6, target=(-2.5, -2.5, 0.85))
        L.clear_lineup(b.arm, made)
    return objs


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    bake = "--nobake" not in args
    preview = "--preview" in args
    names = [a for a in args if not a.startswith("--")] or ["v%d" % i for i in range(len(VARIANTS))] + ["shaman"]
    for n in names:
        if n == "shaman":
            build("ub_shaman", SHAMAN, 777, bake, preview)
        else:
            i = int(n[1:])
            build("ub_rifleman_v%d" % i, VARIANTS[i], 100 + i * 17, bake, preview)
