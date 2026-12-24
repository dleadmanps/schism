extends Node3D
## Base for everything that has hit points: units, buildings, barricades, the warplane.

const FxP = preload("res://scripts/core/fxp.gd")
const Cover = preload("res://scripts/units/cover.gd")
## How hard a killing hit throws the body (blasts set 2.5 themselves in Game.explode).
const HIT_FORCE := {"rifle": 0.4, "mg": 1.0, "laser": 1.0, "missile": 2.5, "mortar": 2.5}

var game: Node
var map: Node3D
var id := ""
var d := {}
var faction := ""
var eid := 0
var hp := 1.0
var max_hp := 1.0
var armour := 0.0
var gpos := Vector2.ZERO
var cell := Vector2i.ZERO
var sight := 0.0
var alive := true
var is_building := false
var is_barricade := false
# building-kind flags live on the base so pickers/filters can test any entity (units are always false)
var is_hq := false
var is_post := false
var is_tunnel := false
var is_sensor := false
var is_crystal := false
var is_air := false
var passive := false                  # an empty gun, a silent turret: nobody shoots at it without an order
var is_gun := false                   # manual gun (scripts/core/guns.gd)
var living := false
var kind := ""
var weapon: Variant = null
var cd := 0.0
var selected := false
var facing := Vector2(1, 0)
var bar_h := 2.4
var body_h := 1.0                     # where shots aim, above the origin; units take it from their model
var model: Node3D = null
var seen_by := {}
var last_hit_dir := Vector3.RIGHT
var last_hit_force := 0.4             # 0.4 small arms, 1.0 lasers and MG, 2.5 blasts
var altitude := 0.0
var last_combat := -100.0
var fire_anim_t := 0.0
var duck_t := 0.0                     # head down behind cover: harder to hit, does not shoot
var _auto_target: Variant = null
var _acq_t := 0.0
var _cur_anim := ""

func setup(g: Node, uid: String, f: String, at: Vector2) -> void:
	game = g
	map = g.map
	id = uid
	d = Data.def(uid)
	faction = f
	max_hp = float(d.get("hp", 10))
	hp = max_hp
	armour = float(d.get("armour", 0))
	sight = float(d.get("sight", 0))
	living = bool(d.get("living", false))
	kind = str(d.get("kind", "building"))
	weapon = d.get("weapon", null)
	altitude = float(d.get("altitude", 0))
	gpos = at
	_acq_t = randf() * 0.35
	sync_pos()

func sync_pos() -> void:
	cell = map.cell_of(gpos)
	position = map.g2s(gpos) + Vector3(0.0, altitude, 0.0)

func ground_level() -> int:
	return map.lvl(cell)

func muzzle_pos() -> Vector3:
	if model != null and model.has_method("muzzle"):
		return model.call("muzzle")
	return position + Vector3(0.0, 3.0 if is_building else (1.4 if altitude <= 0.0 else -0.2), 0.0)

func body_pos() -> Vector3:
	return position + Vector3(0.0, 0.0 if altitude > 0.0 else (2.0 if is_building else body_h), 0.0)

func face_model() -> void:
	if model != null and not is_building and facing != Vector2.ZERO:
		model.rotation.y = atan2(facing.x, facing.y)

func ok(t: Variant) -> bool:
	return t != null and is_instance_valid(t) and t.alive

# ------------------------------------------------------------------ modifiers (overridden by units)
func acc_mult() -> float:
	return 1.0

func cd_mult() -> float:
	return 1.0

func dmg_taken_mult() -> float:
	return 1.0

# ------------------------------------------------------------------ combat
func effective_range(t: Node) -> float:
	var r := float(weapon["range"])
	if not is_air and not t.is_air:
		var dl: int = ground_level() - t.ground_level()
		if dl > 0:
			r += dl * float(Data.rules["height"]["downhill_range_per_level"])
	return r

func can_target(t: Node) -> bool:
	var below: bool = get("underground") == true
	if weapon == null or not t.alive or t.faction == faction or t.underground != below:
		return false
	if t.is_air and float(weapon.get("vs_air", 0)) <= 0.0:
		return false
	return game.visible_to(faction, t, below)

func has_shot(t: Node) -> bool:
	if t.underground != (get("underground") == true):
		return false        # one of them has gone into a tunnel: his cell is one of the other level
	var dist := gpos.distance_to(t.gpos)
	if dist > effective_range(t) or dist < float(weapon.get("min_range", 0)):
		return false
	if weapon.has("dir") and absf(weapon["dir"].angle_to(t.gpos - gpos)) > deg_to_rad(float(weapon["arc"])):
		return false        # a mounted gun only turns so far
	if not is_air and not t.is_air and not bool(weapon.get("indirect", false)):
		if not map.los(cell, t.cell, maxi(ground_level(), t.ground_level())):
			return false
		if t.underground and game.tunnels.lane_blocked(self, t):
			return false
	return true

func hit_chance(t: Node) -> float:
	if t.is_building:
		return 1.0
	var acc := float(weapon["accuracy"]) * acc_mult()
	var h: Dictionary = Data.rules["height"]
	if t.is_air:
		acc *= float(weapon.get("vs_air", 0))
	else:
		if not is_air:
			var dl: int = ground_level() - t.ground_level()
			if dl > 0:
				acc *= 1.0 + dl * float(h["downhill_accuracy_per_level"])
			elif dl < 0:
				acc *= maxf(0.2, 1.0 + (-dl) * float(h["uphill_accuracy_per_level"]))
		acc *= Cover.hit_mult(map, gpos, t)
		if t.duck_t > 0.0:
			acc *= float(Data.brain["duck_hit_mult"])
	return clampf(acc, 0.03, 0.97)

## Whether this entity starts shooting at `t` by itself. Armed buildings always do; units ask their stance.
func may_engage(_t: Node) -> bool:
	return true

## Someone shot at this entity, hit or missed, or cursed it.
func provoke(_attacker: Variant) -> void:
	pass

func acquire(use_sight: bool) -> Variant:
	if weapon == null:
		return null
	var near: Array = []
	var indirect := bool(weapon.get("indirect", false))
	var all: Array = game.targets_for(faction)
	for i in all.size():
		var t: Node = all[i]
		if t.is_barricade or t.is_tunnel or t.passive or not may_engage(t) or not can_target(t):
			continue
		var dist := gpos.distance_to(t.gpos)
		var r := effective_range(t)
		if use_sight and not indirect:
			r = maxf(r, sight + 1.0)
		if dist > r or dist < float(weapon.get("min_range", 0)):
			continue
		near.append([dist + (4.0 if t.is_building else 0.0) - (1.5 if t.weapon != null else 0.0), i])
	if near.is_empty():
		return null
	near.sort()
	if use_sight:
		return all[near[0][1]]
	# of the nearest few he can hit: the one he hits best, that few comrades are already shooting at
	var aim: Dictionary = Data.brain["aim"]
	var best: Variant = null
	var bs := 1e9
	var looked := 0
	for e in near:
		var t2: Node = all[e[1]]
		if not has_shot(t2):
			continue
		var s: float = e[0] - float(aim["hit"]) * hit_chance(t2) + float(aim["shared"]) * aimed_at(t2)
		if t2.hp < t2.max_hp * 0.35:
			s -= float(aim["weak"])
		if t2 == _auto_target:
			s -= float(aim["keep"])
		if s < bs:
			bs = s
			best = t2
		looked += 1
		if looked >= 4:
			break
	return best

## Share of its comrades already shooting at `t`.
func aimed_at(_t: Node) -> float:
	return 0.0

func auto_fire(dt: float) -> void:
	if weapon == null:
		return
	_acq_t -= dt
	if not ok(_auto_target) or _acq_t <= 0.0:
		if _acq_t <= 0.0:
			_acq_t = 0.35
			_auto_target = acquire(false)
	if cd <= 0.0 and ok(_auto_target) and can_target(_auto_target) and has_shot(_auto_target):
		fire_at(_auto_target)

func fire_at(t: Node) -> bool:
	if cd > 0.0 or weapon == null or duck_t > 0.0 or not has_shot(t):
		return false
	var w: Dictionary = weapon
	cd = float(w["cooldown"]) * cd_mult()
	var dv: Vector2 = t.gpos - gpos
	if dv.length() > 0.01:
		facing = dv.normalized()
	fire_anim_t = 0.35
	last_combat = game.time
	t.provoke(self)
	var from := muzzle_pos()
	if w.has("mount") and is_instance_valid(w["mount"]):
		w["mount"].aim(facing)
		from = w["mount"].muzzle_pos()
		w["mount"].fire_anim_t = 0.35
	var to: Vector3 = t.body_pos()
	var sdir := (to - from).normalized()
	var wk := str(w["kind"])
	if wk == "melee":                  # spades and knives, below ground only
		if randf() < hit_chance(t):
			FxP.fx("blood_hit" if t.living else "impact", [to, sdir if t.living else "metal"])
			t.last_hit_dir = sdir
			t.last_hit_force = 0.4
			t.take_damage(float(w["damage"]), self, {})
		return true
	if wk == "mortar":
		FxP.fx("muzzle", [from, Vector3.UP, "mortar"])
		var sc := float(w.get("scatter", 1.0))
		var at: Vector2 = t.gpos + Vector2(randf_range(-sc, sc), randf_range(-sc, sc))
		game.schedule(float(w.get("flight", 1.5)), game.explode.bind(at, float(w["splash"]), float(w["damage"]), faction, {"pierce": float(w.get("pierce", 0)), "size": 1.0, "friendly": false}))
		return true
	var hit := randf() < hit_chance(t)
	var miss_to: Vector3 = (map.g2s(t.gpos + Vector2(randf_range(-0.6, 0.6), randf_range(-0.6, 0.6))) if not t.is_air else to + Vector3(randf_range(-2, 2), randf_range(-1, 2), randf_range(-2, 2)))
	var end := to if hit else miss_to
	if wk == "laser":
		FxP.fx("muzzle", [from, sdir, "laser"])
		FxP.fx("laser", [from, end, clampf(float(w["damage"]) / 20.0, 0.3, 2.0)])
	elif wk == "missile":
		FxP.fx("tracer", [from, end])
		FxP.fx("explosion", [end, 0.5])
	else:
		FxP.fx("muzzle", [from, sdir, wk])
		FxP.fx("tracer", [from, end])
	if hit:
		if t.living:
			FxP.fx("blood_hit", [to, sdir])
		elif wk != "missile":
			FxP.fx("impact", [to, "metal"])
		t.last_hit_dir = sdir
		t.last_hit_force = float(w.get("force", HIT_FORCE.get(wk, 1.0)))
		t.take_damage(float(w["damage"]), self, {"pierce": float(w.get("pierce", 0))})
		if wk == "missile" and w.has("splash"):
			game.explode(t.gpos, float(w["splash"]), float(w["damage"]) * 0.5, faction, {"pierce": 0.3, "size": 0.0, "friendly": false, "skip": t})
	elif wk != "laser" and wk != "missile" and not t.is_air:
		FxP.fx("impact", [miss_to, "dirt"])
	return true

func take_damage(amount: float, attacker: Variant, opts: Dictionary = {}) -> void:
	if not alive:
		return
	var a := armour * (1.0 - float(opts.get("pierce", 0.0)))
	if opts.get("ignore_armour", false):
		a = 0.0
	var dmg := maxf(amount - a, amount * float(Data.rules["damage"]["min_fraction"]))
	if not opts.get("ignore_cover", false):
		dmg *= dmg_taken_mult()
	hp -= dmg
	last_combat = game.time
	on_attacked(attacker)
	if hp <= 0.0:
		die(str(opts.get("cause", "killed")))

func on_attacked(_attacker: Variant) -> void:
	pass

## Direction and force handed to Fx.gore_death. A zero direction lets the body slump any way it likes.
func death_push(cause: String) -> Array:
	if cause == "curse" or cause == "burned":
		return [Vector3.ZERO, 0.4]
	return [last_hit_dir, last_hit_force]

## Deaths nobody can see leave no body: under the ground, or out of the viewer's sight in the fog.
func _dies_unseen(cause: String) -> bool:
	if cause == "buried" or cause == "cave_in":
		return true
	if get("underground") == true:
		return false             # it lies in the tunnel, whether somebody looks down there or not
	return not visible and not (game.xray != null and game.xray.active)

func die(cause: String) -> void:
	if not alive:
		return
	alive = false
	var unseen := _dies_unseen(cause)
	game.on_death(self, cause)
	var p := position
	if (kind in ["plane", "drone", "vehicle", "boat"] or not (living or d.get("humanoid", false) or is_building)) and cause != "buried" and cause != "cave_in":
		_leave_wreck(unseen)
	if kind == "plane":
		FxP.fx("plane_crash", [p])
	elif kind == "drone":
		FxP.fx("drone_crash", [p])
	elif living or d.get("humanoid", false):
		if unseen:
			if cause != "buried" and cause != "cave_in":
				_leave_wreck(true)
			queue_free()
			return
		# the body is handed to Fx (ragdoll, limb detachment, persistent corpse); a placeholder shape that
		# can neither go limp nor play a clip would stand there forever, so it is dropped instead
		var body: Variant = null
		if model != null and (model.has_method("ragdoll") or model.has_method("play")) and FxP.enabled and FxP.fx_node() != null and FxP.fx_node().has_method("gore_death"):
			body = model
			var xf := model.global_transform
			remove_child(model)
			game.fx_layer.add_child(model)
			model.global_transform = xf
			model = null
		var push := death_push(cause)
		FxP.fx("gore_death", [p, push[0], body, push[1]])
	elif is_barricade and model != null and model.has_method("collapse"):
		model.call("collapse", last_hit_dir)      # sandbags and concrete do not burn: dust, pieces, a low heap (structure_node.gd)
	elif is_building:
		FxP.fx("explosion", [p, 0.3 if is_barricade else (0.9 if d.has("turret") else 2.0)])
	else:
		FxP.fx("explosion", [p, 1.0])
	queue_free()

## The model stays on the map for the rest of the match: wrecks, and men who fell unseen (hidden until their cell is seen).
func _leave_wreck(unseen: bool) -> void:
	if model == null or not model.has_method("corpse_pieces") or not FxP.enabled or FxP.fx_node() == null or not FxP.fx_node().has_method("leave_body"):
		return
	var m: Node3D = model
	var xf := m.global_transform
	remove_child(m)
	game.fx_layer.add_child(m)
	model = null
	var boat := kind == "boat"
	var man: bool = (living and kind != "plane") or d.get("humanoid", false)
	if altitude > 0.0:                 # it lies where it came down, a little askew
		xf.origin.y = map.height(gpos) + (0.7 if kind == "plane" else 0.12)
		xf.basis = xf.basis * Basis.from_euler(Vector3(0.12, 0.0, randf_range(-0.22, 0.22)))
	elif boat:                         # half sunk
		xf.origin.y -= 0.55
		xf.basis = xf.basis * Basis.from_euler(Vector3(-0.1, 0.0, 0.3))
	m.global_transform = xf
	FxP.fx("leave_body", [m, unseen, not man, boat])

func tick(_dt: float) -> void:
	pass

# ------------------------------------------------------------------ visuals
func play_anim(action: String) -> void:
	if model == null or action == _cur_anim:
		return
	_cur_anim = action
	if model.has_method("play"):
		model.call("play", action)

func fcolor() -> Color:
	if faction == "":
		return Color(0.6, 0.58, 0.5)
	return Color(str(Data.factions[faction]["color"]))

## Fallback visuals: plain boxes/capsules in the faction colour.
func add_shape(mesh: Mesh, at: Vector3, col: Color, parent: Node3D = null) -> MeshInstance3D:
	if model == null:
		model = Node3D.new()
		add_child(model)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.roughness = 0.8
	mi.material_override = mat
	mi.position = at
	(parent if parent != null else model).add_child(mi)
	return mi

func box(size: Vector3, at: Vector3, col: Color) -> MeshInstance3D:
	var b := BoxMesh.new()
	b.size = size
	return add_shape(b, at, col)

## Outline on the model, a material overlay shared by all units, drawn as a thin shell of constant pixel
## width. Red for a spotted enemy: 1 faint, 2 bright (hovered or just ordered attacked). Green for a friendly
## squad the selection can combine with: 3 faint (hovered), 4 bright (just ordered). 0 = none.
## It belongs to the model, so it is hidden with it under the fog.
static var _outline_mats: Array = []
var outline := 0

func set_outline(level: int) -> void:
	if level == outline or model == null:
		return
	outline = level
	if _outline_mats.is_empty():
		for look in [[Color(1.0, 0.1, 0.06, 0.4), 1.1], [Color(1.0, 0.16, 0.08, 1.0), 2.6], [Color(0.25, 1.0, 0.35, 0.55), 1.4], [Color(0.3, 1.0, 0.4, 1.0), 2.6]]:
			var m := ShaderMaterial.new()
			m.shader = load("res://scripts/ui/outline.gdshader")
			m.set_shader_parameter("tint", look[0])
			m.set_shader_parameter("px", look[1])
			_outline_mats.append(m)
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		mi.material_overlay = null if level == 0 else _outline_mats[level - 1]

## Height (m) used by the HUD for the health bar.
func bar_height() -> float:
	return bar_h
