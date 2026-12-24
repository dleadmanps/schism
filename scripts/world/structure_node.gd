extends Node3D
## A building / structure instance returned by World.building(id).
## Parts: "main" (always), "extra" (roof, props), "glow" (emissive), "wreck" (destroyed remains).
var id := ""
var state := "idle"
var _glow_mats: Array = []
var parts: Array = []        # MeshInstance3D parts: main, extra, glow, wreck
var _t := 0.0

# a building in the game: how badly it is hit shows on it (soot, smoke, sparks), see _show_damage()
const FallScript := preload("res://scripts/world/barricade_fall.gd")
const LAYER := 1 << 12          # render layer 13: base buildings, so that soot lands on them and not on the men or the ground
const HIT := 0.6                # share of hit points below which the first soot shows
const BAD := 0.3                # ... and the building looks about to go
const RIGHT := Vector3(0.7071, 0, -0.7071)          # the fixed camera's axes
const UP := Vector3(-0.4082, 0.8165, -0.4082)
const BACK := Vector3(0.5774, 0.5774, 0.5774)
static var _soot_tex: Texture2D
var _ent: Node = null           # the entity it belongs to
var _game: Node = null
var _cell := Vector2i.ZERO
var _box := AABB()              # of "main"
var _step := 0                  # 0 fine, 1 hit, 2 about to go
var _look_t := 0.0
var _puff_t := 0.0
var _spark_t := 0.0
var _soot: Array = []

## Name of the part that is the building itself.
func _body() -> String:
	return "main"

# ---- growth and tiers
const GrowthScript := preload("res://scripts/world/growth.gd")
var _growth: Node3D = null
var _tier_two := false
var _joins := [0, 0, 0]         # mask, broken, rim of the last set_links()

## Small pieces and changed ground round a post (steps 0 to 4), a farm or a datacenter (0 to 2).
func set_growth(step: int) -> void:
	var w := get_node_or_null("/root/World")
	if w == null or w.structures == null or not is_inside_tree() or not GrowthScript.CAMP.has(id): return
	if _growth == null:
		if step <= 0: return
		_growth = GrowthScript.new()
		add_child(_growth)
		_growth.setup(w, id)
	_growth.set_step(clampi(step, 0, 4 if id.ends_with("post") else 2))
	_growth.set_lit(state == "idle")

## 2: a barricade becomes a heavy wall, on the same ground and with the same joins.
func set_tier(n: int) -> void:
	if not id.begins_with("barr") or _tier_two == (n > 1): return
	_tier_two = n > 1
	for k in _segs: _segs[k].queue_free()
	_segs.clear()
	set_links(_joins[0], _joins[1], _joins[2])

func _ready() -> void:
	var e := get_parent()
	var w := get_node_or_null("/root/World")
	if e == null or not "max_hp" in e or w == null or w.structures == null:
		return
	_game = e.game
	_cell = e.cell
	for c in parts:
		if str(c.name) == _body(): _box = c.transform * c.get_aabb()
	var reach := 0.8 if id.begins_with("barr") else maxf(_box.size.x, _box.size.z) * 0.5
	w.structures.clear_fallen(global_position, reach * 0.8)
	if id.begins_with("barr") or id == "stronghold" or id == "ub_crystal":
		return
	_ent = e
	if reach > 4.0: position.y += _lift(w, reach)
	for c in parts: c.layers |= LAYER
	set_process(true)

## Wide buildings stand on ground that is not quite level: up by as much as the higher parts of it need, or yards and ponds lie under the grass.
func _lift(w: Node, reach: float) -> float:
	var hs: Array = []
	for i in 7:
		for k in 7:
			hs.append(w.ground_at(global_position + Vector3(i - 3, 0, k - 3) * reach / 3.0) - global_position.y)
	hs.sort()
	return clampf(hs[40], 0.0, 0.35)

func _show_damage(dt: float) -> void:
	_look_t -= dt
	if _look_t <= 0.0:
		_look_t = 0.3
		var part: float = _ent.hp / maxf(1.0, _ent.max_hp) if is_instance_valid(_ent) else 1.0
		var now := 2 if part < BAD else (1 if part < HIT else 0)
		if state == "build" or state == "construct": now = 0
		if now != _step:
			_step = now
			_set_soot([0, 1, 4][now])
	if _step == 0 or not is_visible_in_tree(): return
	var fx := get_node_or_null("/root/Fx")
	if fx == null: return
	_puff_t -= dt
	if _puff_t <= 0.0 and id != "cc_seismic_sensor":
		_puff_t = randf_range(2.4, 3.2) if _step == 1 else randf_range(0.9, 1.3)
		fx.smoke(_spot(0 if _step == 1 else randi() % 2, 0.3), 0.3)
	_spark_t -= dt
	if _spark_t <= 0.0 and id.begins_with("cc"):
		_spark_t = randf_range(2.0, 4.0) if _step == 1 else randf_range(0.5, 1.6)
		fx.impact(_spot(randi() % 4, 0.9), "metal")

## Place of soot mark i on the picture of the building; toward: 0 its middle, 1 its near side.
func _spot(i: int, toward: float) -> Vector3:
	var half := _box.size * 0.5
	var wide := (half.x + half.z) * 0.7071
	var tall := (half.x + half.z) * 0.4082 + half.y * 0.8165
	var at: Vector2 = [Vector2(0.28, 0.30), Vector2(-0.38, 0.12), Vector2(0.42, -0.30), Vector2(-0.12, -0.42)][i]
	return global_transform * _box.get_center() + RIGHT * at.x * wide + UP * at.y * tall + BACK * toward * minf(half.x, half.z)

func _set_soot(n: int) -> void:
	while _soot.size() > n:
		_soot.pop_back().queue_free()
	if _soot_tex == null:
		var nz := FastNoiseLite.new()
		nz.frequency = 0.05
		var im := Image.create(96, 96, true, Image.FORMAT_RGBA8)
		for y in 96:
			for x in 96:
				var d := Vector2(x - 47.5, y - 47.5).length() / 48.0 + nz.get_noise_2d(x, y) * 0.55
				im.set_pixel(x, y, Color(1, 1, 1, smoothstep(0.85, 0.2, d)))
		im.generate_mipmaps()
		_soot_tex = ImageTexture.create_from_image(im)
	while _soot.size() < n:
		var i := _soot.size()
		var d := Decal.new()
		var m := clampf((_box.size.x + _box.size.y + _box.size.z) * [0.27, 0.30, 0.22, 0.24][i], 0.5, 5.0)
		d.texture_albedo = _soot_tex
		d.modulate = Color(0.022, 0.019, 0.017, 0.93)
		d.size = Vector3(m, _box.size.length() + 4.0, m)
		d.cull_mask = LAYER
		d.normal_fade = 0.0
		d.upper_fade = 0.0001
		d.lower_fade = 0.0001
		d.distance_fade_enabled = false
		add_child(d)
		d.global_transform = Transform3D(Basis(RIGHT, BACK, RIGHT.cross(BACK)) * Basis(Vector3.UP, i * 1.9), _spot(i, 0.0))
		_soot.append(d)

## Destroyed: the ruin stays until something else is built there, and stays out of sight until somebody of the viewer's side sees it.
func _become_ruin() -> void:
	var w := get_node_or_null("/root/World")
	if w == null or w.structures == null: return
	_step = 0
	_set_soot(0)
	w.structures.keep_fallen(self, global_position, maxf(_box.size.x, _box.size.z) * 0.4)
	if not visible: w.structures.show_when_seen(self, _game, _cell)
	_level_ground.call_deferred(w)

## The blast that comes with the end digs a crater; under a ruin it would leave the floor hanging in the air. The burnt ground stays.
func _level_ground(w: Node) -> void:
	for e in w._edits:
		if e.get("carve", false) and Vector2(e.pos.x - global_position.x, e.pos.z - global_position.z).length() < 0.6: e.depth = 0.0

## A barricade is shot down: dust and dirt, pieces thrown a little way, a low heap that stays. Called by entity.gd die() before the model goes.
func collapse(push: Vector3) -> void:
	var w := get_node_or_null("/root/World")
	if w == null or w.structures == null or not is_inside_tree():
		return
	var arms: Array = []
	for k in _segs:
		var long: float = {"a": 2.0, "s": 2.0, "d": 2.83, "end": 1.2, "brk": 1.5}.get(str(k).rstrip("0123456789"), 0.0)
		if long > 0.0: arms.append([_segs[k].global_transform, long])
		if str(k)[0] == "s": arms.append([_segs[k].global_transform * Transform3D(Basis.from_scale(Vector3(-1, 1, 1)), Vector3.ZERO), long])
	if arms.is_empty() and not parts.is_empty():
		var xf: Transform3D = parts[0].global_transform
		arms = [[xf, 1.8], [xf * Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO), 1.8]]
	var seen := is_visible_in_tree()
	var n: Node3D = FallScript.new()
	w.structures.add_child(n)
	n.global_position = global_position
	n.setup(w, "ub" if id.ends_with("ub") else "cc", arms, push, seen)
	w.structures.keep_fallen(n, global_position, 0.6)
	if not seen:
		w.structures.show_when_seen(n, _game, _cell)
		return
	var fx := get_node_or_null("/root/Fx")
	if fx == null: return
	fx.dust(global_position)
	for a in arms.slice(0, 2):
		fx.dust(a[0] * Vector3(float(a[1]) * 0.6, 0, 0))
		fx.dust(a[0] * Vector3(float(a[1]) * 0.3, 0, 0), 0.25)

# joined barricades: arms toward the neighbours, ends and a hub, see set_links()
var _segs := {}               # key -> piece
const DIRS := [Vector2(0, -1), Vector2(1, -1), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1), Vector2(-1, 1), Vector2(-1, 0), Vector2(-1, -1)]

## Joins this barricade with its neighbours. Bits 0-7 are the neighbours N, NE, E, SE, S, SW, W, NW (World.DIRS8).
## mask: same side's barricade stands there; broken: one was destroyed there; rim: a foxhole or trench is there.
func set_links(mask: int, broken := 0, rim := 0) -> void:
	var w := get_node_or_null("/root/World")
	if w == null or w.structures == null or not is_inside_tree():
		return
	_joins = [mask, broken, rim]
	var side := "ub" if id.ends_with("ub") else "cc"
	var enemy := Vector2(1, -1) if side == "ub" else Vector2(-1, 1)
	var links: Array = w.link_dirs(mask)
	var want := {}
	for i in links: want["d%d" % i if i % 2 else "a%d" % i] = i
	if links.size() > 0:
		for i in 8:
			if broken & (1 << i) and not mask & (1 << i) and (i % 2 == 0 or broken & (1 << i) == broken): want["brk%d" % i] = i
	if links.size() == 1 and want.size() == 1: want["end%d" % ((links[0] + 4) % 8)] = (links[0] + 4) % 8
	var straight: bool = links.size() == 2 and (links[0] + 4) % 8 == links[1]
	if links.size() > 1 and not straight: want["hub"] = -1
	if _tier_two:
		if links.is_empty(): want["one"] = -1
		elif straight and links[0] % 2 == 0:               # one long piece where the ground allows it: half the draws
			var sd: Vector2 = DIRS[links[0]] * 2.0
			var h0: float = w.ground_at(global_position)
			if absf(w.ground_at(global_position + Vector3(sd.x, 0, sd.y)) + w.ground_at(global_position - Vector3(sd.x, 0, sd.y)) - 2.0 * h0) < 0.16:
				for i in links: want.erase("a%d" % i)
				want["s%d" % links[0]] = links[0]
	for k in _segs.keys():
		if not want.has(k):
			_segs[k].queue_free()
			_segs.erase(k)
	var world_scale := global_basis.get_scale()
	for k in want:
		if _segs.has(k):
			continue
		var n: Node3D = w.structures.make(("wall_%s_%s" % [side, str(k).rstrip("0123456789")]).trim_suffix("_one") if _tier_two else "barr_%s_%s" % [side, str(k).rstrip("0123456789")])
		add_child(n)
		_segs[k] = n
		var b := Basis.IDENTITY
		if want[k] >= 0:
			var d: Vector2 = DIRS[want[k]].normalized()
			var reach: float = 2.0 * DIRS[want[k]].length()
			var rise: float = w.ground_at(global_position + Vector3(d.x, 0, d.y) * reach) - w.ground_at(global_position)
			var flip: bool = Vector2(-d.y, d.x).dot(enemy) < -0.01        # local +Z of the piece is its front
			b = Basis(Vector3.UP, -d.angle()) * Basis(Vector3.BACK, atan2(clampf(rise, -1.2, 1.2), reach)) * Basis.from_scale(Vector3(1, 1, -1 if flip else 1))
		n.global_basis = b.scaled(world_scale)
		n.position = Vector3.ZERO
		if state != "build" and state != "construct" and not dead():
			var full := n.basis
			n.basis = full * Basis.from_scale(Vector3(1, 0.05, 1))
			n.create_tween().tween_property(n, "basis", full, 0.55).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if links.is_empty():
		# alone: across the line to the hole beside it, on the rim; else as placed
		var own := Basis.IDENTITY
		var off := Vector2.ZERO
		for i in [0, 2, 4, 6, 1, 3, 5, 7]:
			var bk: int = i
			if rim & (1 << bk):
				off = DIRS[bk].normalized()
				break
		if off != Vector2.ZERO:
			own = Basis(Vector3.UP, atan2(-off.x, -off.y))       # its front (+Z) looks away from the hole
		elif broken != 0:
			own = Basis(Vector3.UP, 0.0)
		for c in parts: c.transform = Transform3D(own, Vector3(off.x, 0, off.y) * 0.85)
		if _segs.has("one"): _segs["one"].transform = parts[0].transform
	else:
		var yaw: float = -DIRS[links[0]].angle()
		for c in parts: c.transform = Transform3D(Basis(Vector3.UP, yaw), Vector3.ZERO)
	set_state(state)

func dead() -> bool:
	return state == "destroyed" or state == "shatter" or state == "collapsed"

func set_state(s: String) -> void:
	state = s
	var is_dead := dead()
	for k in _segs: _segs[k].set_state(s)
	if _growth != null: _growth.set_lit(s == "idle")
	if not _segs.is_empty():
		for c in parts: c.visible = false
		set_process(false)
		return
	for c in parts:
		match str(c.name):
			"main": c.visible = not is_dead or id.begins_with("ruin")
			"extra": c.visible = not is_dead and s != "construct" and s != "build"
			"glow": c.visible = not is_dead and s != "construct" and s != "build" and s != "inactive"
			"wreck": c.visible = is_dead
	set_process(not is_dead and (_ent != null or not _glow_mats.is_empty()))
	if is_dead and _ent != null:
		_ent = null
		_become_ruin()

func _process(dt: float) -> void:
	_t += dt
	if _ent != null: _show_damage(dt)
	if _glow_mats.is_empty(): return
	var k := 1.0
	if id == "ub_crystal":
		k = (2.2 + 1.2 * sin(_t * 6.0)) if state == "heal" else (1.0 + 0.25 * sin(_t * 1.7))
	elif id == "cc_seismic_sensor":
		k = (3.0 + 2.0 * sin(_t * 20.0)) if state == "ping" else 0.4 + 1.6 * float(fmod(_t, 1.6) < 0.18)
	else:
		k = 1.0 + 0.08 * sin(_t * 3.0)
	if _step == 2 and sin(_t * 23.0) * sin(_t * 7.3) > 0.25: k *= 0.08          # the lights fail
	for m in _glow_mats:
		m[0].emission_energy_multiplier = m[1] * k
