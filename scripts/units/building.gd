extends "res://scripts/units/entity.gd"
## HQ, command post, barricade, tunnel entrance, seismic sensor.

var active := true            # connected to the HQ logistics network
var build_left := 0.0
var queue: Array = []         # [{id, t}]
var rally: Variant = null
var underground := false
var curse_t := 0.0
var _scan_t := 0.0
var ping_t := 0.0
var _anim := ""
var _lamp: MeshInstance3D = null
# strongholds (scripts/core/strongholds.gd): they change sides instead of dying
var is_stronghold := false
var claim_by := ""            # side claiming it now ("" = nobody)
var claim_part := 0.0         # 0..1
var contested := false        # both sides are there: the claim stands still
var shown_owner := ""         # whose colours the model wears

# grown defences (scripts/core/fortify.gd)
var is_turret := false        # automatic turret or manual gun
var grown := false            # came by itself: does not count for the spacing of other buildings
var at_home := false          # stood round the HQ from the start
var tier := 1
# a manual gun (scripts/core/guns.gd)
var look := Vector2.RIGHT     # its front
var gun_arc := 0.0            # half angle it covers, radians
var gunner: Variant = null    # the man at it, or on his way
var manned := false           # he is there
var crew: Variant = null      # his squad
var tries := 0
var quiet := 0.0
var _head: Node3D = null

func setup(g: Node, uid: String, f: String, at: Vector2) -> void:
	super.setup(g, uid, f, at)
	is_building = true
	is_hq = bool(d.get("hq", false))
	is_barricade = bool(d.get("barricade", false))
	is_tunnel = bool(d.get("tunnel", false))
	is_sensor = bool(d.get("sensor", false))
	is_crystal = bool(d.get("crystal", false))
	is_post = d.has("aura") and not is_hq
	is_stronghold = bool(d.get("stronghold", false))
	is_turret = bool(d.get("turret", false))
	is_gun = d.has("gun")
	passive = is_gun
	if game.visuals:
		var m: Variant = FxP.world("building", [uid])
		if is_stronghold and m is Node3D and not m.has_method("set_owner_look"):
			m.free()      # no model yet: the plain stand-in
			m = null
		if m is Node3D:
			model = m
			add_child(model)
			if is_stronghold:
				bar_h = 6.0       # between the roof and the top of the flag
		else:
			_fallback_model()
		set_anim("idle")

func set_anim(a: String) -> void:
	if model != null and a != _anim:
		_anim = a
		if model.has_method("set_state"):
			model.call("set_state", a)

## Called when the logistics network changes.
func refresh_state() -> void:
	if build_left > 0.0:
		return
	set_anim("idle" if active else "inactive")
	if _lamp != null:
		_lamp.visible = active

func set_faction(f: String) -> void:
	faction = f
	weapon = d["weapons"].get(f, weapon)      # stays set when neutral, soldiers may still have it in mind; tick() does not fire it
	_auto_target = null

func show_owner(f: String) -> void:
	shown_owner = f
	if model != null and model.has_method("set_owner_look"):
		model.call("set_owner_look", f)
	elif _lamp != null:
		(_lamp.material_override as StandardMaterial3D).albedo_color = Color(0.6, 0.58, 0.5) if f == "" else Color(str(Data.factions[f]["color"]))

## A neutral stronghold is nobody's enemy: stray blasts and fire do nothing to it.
func take_damage(amount: float, attacker: Variant, opts: Dictionary = {}) -> void:
	if not (is_stronghold and faction == ""):
		super.take_damage(amount, attacker, opts)

func working() -> bool:
	return alive and active and build_left <= 0.0

func tick(dt: float) -> void:
	if cd > 0.0:
		cd -= dt
	if build_left > 0.0:
		build_left -= dt
		if build_left <= 0.0:
			game.on_built(self)
			set_anim("idle")
		return
	if fire_anim_t > 0.0:
		fire_anim_t -= dt
	if is_sensor:
		ping_t -= dt
		_scan_t -= dt
		if _scan_t <= 0.0:
			_scan_t = 1.0
			game.tunnels.sensor_scan(self)
		return
	if not active:
		return
	if not queue.is_empty():
		var q: Dictionary = queue[0]
		q["t"] -= dt
		if q["t"] <= 0.0:
			queue.pop_front()
			_spawn(str(q["id"]))
	if weapon != null and faction != "" and not passive:
		var was := cd
		auto_fire(dt)
		if is_turret and cd > was:
			aim(facing)

## The head of a turret or gun turns towards `dir`; the base stays.
func aim(dir: Vector2) -> void:
	if dir == Vector2.ZERO:
		return
	facing = dir.normalized()
	if model != null and model.has_method("aim"):
		model.call("aim", facing)
	elif _head != null:
		_head.rotation.y = atan2(facing.x, facing.y)

## Fully fortified: more hit points, a heavier gun, a better look.
func set_tier(n: int, by: Dictionary) -> void:
	if n <= tier:
		return
	tier = n
	var k := float(by["hp"])
	max_hp *= k
	hp *= k
	if weapon != null:
		weapon = weapon.duplicate()
		weapon["damage"] = float(weapon["damage"]) * float(by["damage"])
	if model != null and model.has_method("set_tier"):
		model.call("set_tier", n)

## Why this building cannot take an order for `uid` now ("" when it can). Changes nothing.
func train_problem(uid: String) -> String:
	var ud: Dictionary = Data.units[uid]
	var fs: RefCounted = game.fac(faction)
	if not working():
		return "This post is cut off from the network" if not active else "Still under construction"
	if queue.size() >= 5:
		return "Queue full"
	if fs.units.size() + fs.queued_men() + int(ud.get("squad_size", 1)) > int(Data.rules["economy"]["unit_cap"]):
		return "Unit cap reached"
	if ud.has("needs_water") and map.nearest_water(cell, int(ud["needs_water"])).x < 0:
		return "Boats need a post near the river"
	if fs.supply < float(ud["cost"]):
		return "Not enough supply"
	return ""

func enqueue(uid: String) -> String:
	var no := train_problem(uid)
	if no != "":
		return no
	var ud: Dictionary = Data.units[uid]
	game.fac(faction).supply -= float(ud["cost"])
	queue.append({"id": uid, "t": float(ud["build_time"])})
	return ""

func _spawn(uid: String) -> void:
	var at: Vector2 = game.exit_spot(self, uid)
	var sq: RefCounted = game.spawn_squad(uid, faction, at)
	game.event("unit", "%s ready" % sq.title(), faction, at, true)
	if rally != null:
		sq.order_move(rally, true)

func die(cause: String) -> void:
	if is_stronghold:
		game.sites.fall(self)
		return
	if alive and is_crystal:
		alive = false
		game.on_death(self, cause)
		FxP.fx("crystal_shatter", [position])
		game.event("crystal_shattered", "Healing crystal shattered", faction, gpos, true)
		queue_free()
		return
	if alive:
		game.add_wreck(self)
	super.die(cause)
	if is_gun:
		game.guns.lost(self)

func _fallback_model() -> void:
	var c := fcolor()
	var dk := c.darkened(0.5)
	if is_hq:
		box(Vector3(9, 4, 9), Vector3(0, 2, 0), dk)
		box(Vector3(6, 2.5, 6), Vector3(0, 5.2, 0), c)
		box(Vector3(0.2, 6, 0.2), Vector3(2, 9, 2), Color.WHITE)
		_lamp = box(Vector3(2.2, 1.2, 0.1), Vector3(3.1, 11.2, 2), c.lightened(0.3))
		bar_h = 13.0
	elif is_post:
		box(Vector3(4.5, 2.6, 4.5), Vector3(0, 1.3, 0), dk)
		box(Vector3(3, 1.4, 3), Vector3(0, 3.3, 0), c)
		box(Vector3(0.15, 4, 0.15), Vector3(1, 5.5, 1), Color.WHITE)
		_lamp = box(Vector3(1.4, 0.8, 0.1), Vector3(1.7, 7.0, 1), c.lightened(0.3))
		bar_h = 8.5
	elif is_stronghold:
		box(Vector3(11, 1.6, 11), Vector3(0, 0.8, 0), Color(0.36, 0.35, 0.33))
		box(Vector3(5, 3.2, 5), Vector3(0, 3.2, 0), Color(0.45, 0.44, 0.41))
		box(Vector3(0.6, 0.6, 3.4), Vector3(0, 5.2, 1.6), Color(0.2, 0.2, 0.2))
		box(Vector3(0.2, 6, 0.2), Vector3(-2, 7.5, -2), Color.WHITE)
		_lamp = box(Vector3(2.6, 1.5, 0.12), Vector3(-0.6, 9.6, -2), c)
		bar_h = 11.0
	elif d.get("economy", false):
		box(Vector3(10, 2.5, 10), Vector3(0, 1.25, 0), dk)
		bar_h = 4.0
	elif is_turret:
		box(Vector3(2.6, 0.9, 2.6), Vector3(0, 0.45, 0), dk)
		_head = Node3D.new()
		_head.position = Vector3(0, 1.3, 0)
		model.add_child(_head)
		add_shape(BoxMesh.new(), Vector3.ZERO, c, _head).scale = Vector3(1.3, 0.8, 1.3)
		add_shape(BoxMesh.new(), Vector3(0, 0.1, 1.3), Color(0.15, 0.15, 0.15), _head).scale = Vector3(0.25, 0.25, 1.8)
		bar_h = 3.0
	elif is_barricade:
		box(Vector3(3.6, 1.1, 1.2), Vector3(0, 0.55, 0), Color(0.62, 0.55, 0.38) if faction != "concord" else Color(0.55, 0.6, 0.66))
		model.rotation.y = PI * 0.25
		bar_h = 2.0
	elif is_tunnel:
		var cy := CylinderMesh.new()
		cy.top_radius = 1.0
		cy.bottom_radius = 1.2
		cy.height = 0.3
		add_shape(cy, Vector3(0, 0.15, 0), Color(0.35, 0.27, 0.16))
		var cy2 := CylinderMesh.new()
		cy2.top_radius = 0.65
		cy2.bottom_radius = 0.65
		cy2.height = 0.32
		add_shape(cy2, Vector3(0, 0.16, 0), Color(0.03, 0.02, 0.02))
		bar_h = 1.6
	elif is_crystal:
		var pr := PrismMesh.new()
		pr.size = Vector3(0.9, 2.2, 0.9)
		var mi := add_shape(pr, Vector3(0, 1.1, 0), Color(0.45, 1.0, 0.9))
		(mi.material_override as StandardMaterial3D).emission_enabled = true
		(mi.material_override as StandardMaterial3D).emission = Color(0.3, 0.9, 0.8)
		bar_h = 3.0
	elif is_sensor:
		box(Vector3(0.2, 2.2, 0.2), Vector3(0, 1.1, 0), Color(0.7, 0.75, 0.8))
		var sp := SphereMesh.new()
		sp.radius = 0.3
		sp.height = 0.6
		add_shape(sp, Vector3(0, 2.4, 0), c)
		bar_h = 3.2
