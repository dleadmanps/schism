extends Node3D
## Player input: fixed orthographic iso camera (pan, coarse zoom steps, no rotation), ray picking,
## box select, orders, placement and ability targeting. All drawing is done by scripts/ui/overlay.gd.

const FxP = preload("res://scripts/core/fxp.gd")

var game: Node
var map: Node3D
var cam: Camera3D
var target := Vector3.ZERO           # ground point the camera looks at
var selection: Array = []
var mode := ""
var hint := ""
var dragging := false
var drag_from := Vector2.ZERO
var mouse := Vector2.ZERO
var _zoom_i := 1
var _sizes: Array = [22, 34, 52, 80, 130]
var _scale_i := 0
var _offset := Vector3.ZERO
var hover_gun: Variant = null        # free manual gun under the cursor that a selected squad can man
var hover_cover := {}                # what a right-click here sends the squads into, see cover_plan()
var hover_foe: Variant = null        # enemy under the cursor while own units are selected
const DOUBLE_MS := 400
var hover_join: Variant = null       # friendly squad under the cursor that the selection can combine with
var _rclick := {}                    # last right-click on a friendly squad: {sq, ms}
var _marks: Array = []               # [entity, ms, outline level] targets of fresh orders
var move_mark := {}                  # last move order: {g, attack, ms}, drawn by the overlay for a second
var _lit: Array = []                 # units with a changed outline right now
var render_scale := 1.0
var fake_mouse: Variant = null        # scripted runs (tools/checks/ui_check.gd) put the cursor here

func _ready() -> void:
	map = game.map
	var rd: Dictionary = Data.rules["render"]
	_sizes = rd["zoom_sizes"]
	_zoom_i = int(rd["zoom_default"])
	render_scale = get_viewport().scaling_3d_scale
	get_window().size_changed.connect(apply_render_scale)
	cam = Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.near = 1.0
	cam.far = 900.0
	add_child(cam)
	var pitch := deg_to_rad(float(rd["camera_pitch"]))
	var yaw := deg_to_rad(float(rd["camera_yaw"]))
	# camera sits at target + offset: +X runs to the lower right of the screen, +Z to the lower left
	_offset = Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * 400.0
	cam.make_current()
	var f: String = game.view_faction if game.view_faction != "" else "unbound"
	center_on(Vector2(map.hq_cells[f]))
	if game.view_faction == "" and not game.smoke:
		center_on(Vector2(32, 32))
		_zoom_i = _sizes.size() - 1
	_apply_cam()

func _apply_cam() -> void:
	cam.size = float(_sizes[_zoom_i])
	cam.position = target + _offset
	cam.look_at(target, Vector3.UP)
	apply_render_scale()
	# the World autoload tunes near/far, shadow range and the terrain LOD focus for this view
	if map.world != null and map.world.has_method("setup_camera"):
		map.world.call("setup_camera", cam, target, cam.size)
		var dist := cam.position.distance_to(target)
		cam.position = target + _offset.normalized() * dist
		cam.look_at(target, Vector3.UP)

## The 3D view is drawn at 1080 lines or more: smaller windows are supersampled, so that a soldier keeps his pixels.
## F3 scales it down. This is the only place that decides it; World applies World.render_scale with the camera.
func apply_render_scale() -> void:
	var w := get_window()
	var lines: int = w.content_scale_size.y if w.content_scale_mode == Window.CONTENT_SCALE_MODE_VIEWPORT else w.size.y
	var s := render_scale
	if not game.args.has("scale"):
		s = clampf(clampf(1080.0 / maxf(1.0, lines), 1.0, 2.0) * render_scale, 0.25, 2.0)
	if map.world != null:
		map.world.set("render_scale", s)
	get_viewport().scaling_3d_scale = s

## True while the underground is on screen; `ground` is the level clicks and the camera work on.
func below() -> bool:
	return game.xray != null and game.xray.active

var ground: Node3D:
	get:
		return game.tunnels.level if below() else map

func target_g() -> Vector2:
	return map.p2g(target)

func center_on(g: Vector2) -> void:
	g = Vector2(clampf(g.x, 0, map.SIZE - 1), clampf(g.y, 0, map.SIZE - 1))
	target = ground.g2s(g)
	if cam != null:
		_apply_cam()

func ground_at(screen: Vector2) -> Vector2:
	return ground.pick_ray(cam.project_ray_origin(screen), cam.project_ray_normal(screen))

func to_screen(p: Vector3) -> Vector2:
	return cam.unproject_position(p)

func pf() -> String:
	return game.player_faction

func forget(e: Node) -> void:
	selection.erase(e)

func say(t: String) -> void:
	if t != "":
		game.hud.push_message(t, true)

func set_mode(m: String) -> void:
	if below() and ["post", "barricade", "economy", "sensor", "orbital", "napalm", "rally", "send", "plant", "curse", "convert", "grenade"].has(m):
		game.xray.toggle()     # these are done on the surface
	mode = m
	line_from = null
	var hints := {
		"post": "Place command post: left-click (must reach the network). Right-click cancels.",
		"barricade": "Barricade: click for one, hold and drag for a line. Everyone on foot climbs over it, vehicles go round. Shift keeps placing. Right-click cancels.",
		"dig": "Foxholes: click for one, hold and drag for a line. Press again: dig in where you stand. Right-click cancels.",
		"economy": "Place it on your own land near an HQ or a working post: left-click. Right-click cancels.",
		"sensor": "Place seismic sensor: left-click in sight. Right-click cancels.",
		"orbital": "Orbital strike: left-click a target you can see.",
		"napalm": "Napalm run: left-click the centre of the run (the plane flies in from your HQ).",
		"curse": "Curse: left-click a living enemy.",
		"grenade": "Grenade: left-click the spot. Too far away, he walks up first. Right-click cancels.",
		"attack_move": "Attack-move: left-click a destination.",
		"plant": "Plant crystal: left-click a spot near your troops (4 s channel, heals the living within 3 tiles).",
		"tunnel": "Dig tunnel: left-click where the exit should open (or on an existing tunnel for a new exit).",
		"widen": "Widen the tunnel: left-click a place in it. Right-click cancels.",
		"convert": "Convert land: left-click foreign land next to your own.",
		"rally": "Rally point: left-click where new squads should gather.",
		"send": "Send out: left-click another entrance, or the ground they should walk to.",
	}
	hint = hints.get(m, "") if not (m == "tunnel" and below()) else "Dig on: left-click into the earth. On the floor of a tunnel: open an exit to the surface there."

func sel_units() -> Array:
	var out: Array = []
	for e in selection:
		if is_instance_valid(e) and e.alive and not e.is_building and e.faction == pf():
			out.append(e)
	return out

func sel_building() -> Variant:
	if selection.size() == 1 and is_instance_valid(selection[0]) and selection[0].is_building and selection[0].faction == pf():
		return selection[0]
	return null

## The selected HQ or post: what is bought is trained there. Null when none is selected.
func trainer() -> Variant:
	var b: Variant = sel_building()
	return b if b != null and b.alive and (b.is_hq or b.is_post) else null

## Selects the next one of HQ and posts, and brings it into view when it is off the screen.
func _next_base() -> void:
	var fs: RefCounted = game.fac(pf())
	var all: Array = fs.buildings.filter(func(b: Node) -> bool: return b.alive and (b.is_hq or b.is_post))
	if all.is_empty():
		return
	var b: Node = all[(all.find(trainer()) + 1) % all.size()]
	if below():
		game.xray.toggle()
	_select([b], false)
	var s := get_viewport().get_visible_rect().size
	if not Rect2(60, 60, s.x - 120, s.y - 200).has_point(to_screen(b.body_pos())):
		center_on(b.gpos)

## Selects the next squad that has nothing to do and goes there, below ground too.
func _next_idle() -> void:
	var sq: Variant = game.hud.idle.next()
	if sq == null:
		say("Every squad is busy")
		return
	set_mode("")
	if sq.below() != below():
		game.xray.toggle()
	_select(sq.alive(), false)
	center_on(sq.centre() if not sq.below() else sq.alive()[0].gpos)

func _select(list: Array, add: bool) -> void:
	if not add:
		for e in selection:
			if is_instance_valid(e):
				e.selected = false
		selection.clear()
	# squads are selected whole
	var full: Array = []
	for e in list:
		if e.get("squad") != null:
			for m in e.squad.alive():
				if not full.has(m):
					full.append(m)
		elif not full.has(e):
			full.append(e)
	for e in full:
		if not selection.has(e):
			selection.append(e)
			e.selected = true

## The squads with a selected member, and selected units that belong to no squad.
func sel_squads() -> Array:
	var out: Array = []
	for u in sel_units():
		if u.squad != null and not out.has(u.squad):
			out.append(u.squad)
	return out

func _loose() -> Array:
	var out: Array = []
	for u in sel_units():
		if u.squad == null:
			out.append(u)
	return out

## Selected workers (Settler, Developer): they convert land.
func sel_workers() -> Array:
	return sel_units().filter(func(u: Node) -> bool: return u.get("worker") != null)

func _mark_ground(g: Vector2, attack: bool) -> void:
	move_mark = {"g": g, "attack": attack, "ms": Time.get_ticks_msec()}

## Sends the selected workers to convert the land at `g`. Returns the squads that took the order; the others move
## there like anybody else.
func _order_convert(g: Vector2, loud: bool = false) -> Array:
	var took: Array = []
	var c: Vector2i = map.cell_of(g)
	if game.territory == null:
		return took
	for u in sel_workers():
		var err: String = game.territory.order_convert(u, c)
		if err == "":
			took.append(u.squad)
		elif loud or game.owner_at(c) != pf():
			say(err)
	return took

func _order_move(g: Vector2, attack_move: bool, skip: Array = []) -> void:
	var sqs := sel_squads().filter(func(s: RefCounted) -> bool: return not skip.has(s))
	var loose := _loose()
	if sqs.is_empty() and loose.is_empty():
		return
	if below():
		_order_below(g, attack_move, sqs, loose)
		return
	_mark_ground(g, attack_move)
	var spots: Array = game.squad_spots(g, sqs)
	for i in sqs.size():
		sqs[i].order_move(spots[i], attack_move)
	var single: Array = game.formation(g, loose.size(), [], 1.0)
	for i in loose.size():
		loose[i].order_move(single[i], attack_move)

# ------------------------------------------------------------------ cover and guns
## The selected squad that would man this gun: the closest one that may, or null.
func gunners_for(gun: Node) -> Variant:
	var best: Variant = null
	for s in sel_squads():
		if s.has_method("why_no_gun") and not s.below() and s.get("gun") != gun and s.why_no_gun(gun) == "" and (best == null or s.centre().distance_to(gun.gpos) < best.centre().distance_to(gun.gpos)):
			best = s
	return best

func gun_at(screen: Vector2) -> Variant:
	if below():
		return null
	return pick_entity(screen, func(x: Node) -> bool: return x.get("is_gun") == true and gunners_for(x) != null)

var _cover := {}               # the last answer, for as long as the cursor rests

## The structure at this screen point that the selected squads would take cover at: {g, squads: [[squad, point, places]]}, or {}.
## An own barricade counts wherever the cursor is on its body; the ground behind it does not.
func cover_plan(screen: Vector2) -> Dictionary:
	if below():
		return {}
	var sqs := sel_squads().filter(func(s: RefCounted) -> bool: return s.has_method("cover_plan") and not s.below())
	if sqs.is_empty():
		return {}
	var g := ground_at(screen)
	var w: Variant = pick_entity(screen, func(x: Node) -> bool: return x.is_barricade and (x.faction == pf() or x.faction == ""))
	if w != null:
		g = w.gpos
	var key := [Vector2i(g * 5.0), sqs, Time.get_ticks_msec() / 400]
	if _cover.get("key") == key:
		return _cover["plan"]
	_cover = {"key": key, "plan": {}}
	if sqs.all(func(s: RefCounted) -> bool: return s.cover_plan(g).is_empty()):
		return {}
	var out: Array = []
	var at: Array = game.squad_spots(g, sqs)
	for i in sqs.size():
		out.append([sqs[i], at[i], sqs[i].cover_plan(g) if sqs.size() == 1 else sqs[i].cover_places(at[i])])
	_cover["plan"] = {"g": g, "squads": out}
	return _cover["plan"]

## Into cover with every squad that can; returns those that got an order.
func _order_cover(plan: Dictionary, skip: Array) -> Array:
	var went: Array = []
	for e in plan.get("squads", []):
		if not skip.has(e[0]) and not e[2].is_empty() and e[0].order_cover(e[1]):
			went.append(e[0])
	return went

## Everybody to a point in the underground, from wherever he is.
func _order_below(g: Vector2, attack_move: bool, sqs: Array, loose: Array) -> void:
	var lv: Node3D = game.tunnels.level
	var to: Vector2i = lv.nearest_passable("", lv.cell_of(g), 9)
	if to.x < 0 or not lv.knows(pf(), lv.g_of(to)):
		say("Solid earth: dig there with T")
		return
	if not (sqs.any(func(s: RefCounted) -> bool: return s.alive().any(func(u: Node) -> bool: return u.d.get("tunnel", false))) or loose.any(func(u: Node) -> bool: return u.d.get("tunnel", false))):
		say("These units cannot use tunnels")
		return
	g = lv.g_of(to)
	_mark_ground(g, attack_move)
	var at: Array = lv.places(g, sqs.size() + loose.size(), 1.3)
	for i in sqs.size():
		sqs[i].order_move(at[i], attack_move, [], true)
	for i in loose.size():
		loose[i].order_move(at[sqs.size() + i], attack_move, null, true)

## Entity under a screen point. `generous` widens the catch radius around units (enemy picking): any
## member of a squad within about 2.5 m / 28 px of the cursor counts.
func pick_entity(screen: Vector2, pred: Callable, generous: bool = false) -> Variant:
	var best: Variant = null
	var bd := 1e9
	var px_per_m: float = get_viewport().get_visible_rect().size.y / cam.size
	for e in game.entities:
		if not e.alive or not e.visible or not pred.call(e):
			continue
		var big: bool = e.is_building and (e.is_hq or e.is_post or e.d.get("economy", false))
		var dd: float = (to_screen(e.body_pos()) - screen).length()
		var reach: float = maxf(9.0, (5.0 if big else 1.3) * px_per_m)
		if generous and not big:
			reach = maxf(28.0, 2.5 * px_per_m)
		elif e.is_tunnel:
			reach = maxf(16.0, 2.2 * px_per_m)
		if generous and e.is_building:
			dd += 6.0      # a soldier next to a building wins the click
		if dd < reach and dd < bd:
			bd = dd
			best = e
	return best

## Own building under a screen point: anywhere on its body, not only near its middle.
func _own_building_at(w: Vector2) -> Variant:
	if below():
		var ent: Variant = _entrance_at(w)
		return ent if ent != null and ent.faction == pf() else null
	var best: Variant = null
	var bd := 1e9
	var px: float = get_viewport().get_visible_rect().size.y / cam.size
	for e in game.fac(pf()).buildings:
		if not e.alive or not e.visible or e.is_barricade:
			continue
		var wide := 5.0 if e.is_hq or e.d.get("economy", false) else (4.0 if e.is_post else 2.0)
		var top: Vector3 = e.position + Vector3(0, e.bar_h * 0.7, 0)
		var dd: float = w.distance_to(Geometry2D.get_closest_point_to_segment(w, to_screen(e.position), to_screen(top)))
		if dd < maxf(14.0, wide * px) and dd < bd:
			bd = dd
			best = e
	return best

## What a left-click selects. A man wins over the building behind him only when the cursor is right on him, and a
## second click there takes the other one.
func own_at(w: Vector2) -> Variant:
	var f := pf()
	var u: Variant = pick_entity(w, func(x: Node) -> bool: return x.faction == f and not x.is_building)
	var b: Variant = _own_building_at(w)
	if u == null or b == null:
		return u if u != null else b
	var px: float = get_viewport().get_visible_rect().size.y / cam.size
	var on_him: bool = to_screen(u.body_pos()).distance_to(w) < maxf(7.0, 0.8 * px)
	return b if u.selected or (not on_him and not b.selected) else u

## The enemy a right-click at this screen point would attack (visible enemies only).
func foe_at(screen: Vector2) -> Variant:
	var f := pf()
	return pick_entity(screen, func(x: Node) -> bool: return x.faction != f and (x.faction != "" or x.is_barricade), true)

## The outline of an attack target stays bright for a moment after the order.
func mark_target(e: Node, level: int = 2) -> void:
	_marks.append([e, Time.get_ticks_msec(), level])

## What a right-click at this screen point is meant for: a free gun, an enemy, cover. At most one of them is set.
func _look_at(w: Vector2) -> void:
	hover_cover = {}
	hover_foe = foe_at(w)
	hover_gun = gun_at(w)
	if hover_gun != null and (hover_foe == null or hover_foe == hover_gun):
		hover_foe = null
		return
	hover_gun = null
	if hover_foe == null or (hover_foe.is_barricade and hover_foe.faction == ""):
		if _entrance_at(w) == null:
			hover_cover = cover_plan(w)
		if not hover_cover.is_empty():
			hover_foe = null

func _light_up() -> void:
	var want := {}
	var now := Time.get_ticks_msec()
	_marks = _marks.filter(func(m: Array) -> bool: return now - int(m[1]) < 900 and is_instance_valid(m[0]) and m[0].alive)
	var heads: Array = []
	if hover_join != null and hover_join.size() > 0:
		heads.append([hover_join.alive()[0], 3])
	if hover_foe != null:
		heads.append([hover_foe, 2])
	if hover_gun != null:
		heads.append([hover_gun, 3])
	if trainer() != null:
		heads.append([trainer(), 3])
	for m in _marks:
		heads.append([m[0], m[2]])
	for h in heads:
		var e: Node = h[0]
		for m in (e.squad.alive() if e.get("squad") != null else [e]):
			want[m] = h[1]
	for e in _lit:
		if is_instance_valid(e) and e.alive and not want.has(e):
			e.set_outline(1 if not e.is_building and e.faction != game.view_faction else 0)
	for e in want:
		e.set_outline(want[e])
	_lit = want.keys()

# ------------------------------------------------------------------ what the selection can do
## Ids of the orders the selection has (scripts/ui/action_bar.gd draws them in its own order).
func actions() -> Array:
	var out: Array = []
	var b: Variant = sel_building()
	if b != null:
		if b.is_tunnel:
			return ["unload", "send", "tunnel", "close"]
		return ["rally"] if b.is_hq or b.is_post else []
	var us := sel_units()
	if us.is_empty():
		return out
	out.append("stop")
	for u in us:
		if (u.weapon != null or u.d.has("kamikaze")) and not out.has("attack_move"):
			out.append("attack_move")
			if u.d.has("kamikaze"):
				out.append("dive")
		if u.weapon != null and not u.d.has("kamikaze") and not out.has("hold_fire"):
			out.append("hold_fire")
		if u.d.has("kamikaze") and not out.has("dive"):
			out.append("dive")
		if u.d.get("can_dig", false) and u.underground and not out.has("widen"):
			out.append("widen")
		if u.d.get("can_dig", false) and not out.has("dig"):
			out.append_array(["dig", "tunnel"])
		if u.d.get("tunnel", false) and not out.has("enter") and (pf() == "unbound" or _known_entrance(u.gpos) != null):
			out.append("enter")
		if u.underground and u.dig_job == null and not out.has("unload"):
			out.append("unload")
		for a in ["plant", "curse", "elixir"]:
			if u.ability_cd.has(a) and not out.has(a):
				out.append(a)
		if u.max_fuel > 0.0 and not out.has("refuel"):
			out.append("refuel")
		if u.get("worker") != null and not out.has("convert"):
			out.append("convert")
	var sqs := sel_squads()
	if grenades() > 0:
		out.append("grenade")
	if sqs.any(func(s: RefCounted) -> bool: return not s.missing().is_empty()):
		out.append("reinforce")
	if not _pairs().is_empty():
		out.append("combine")
	return out

## Grenades left in the selected squads.
func grenades() -> int:
	var n := 0
	for sq in sel_squads():
		if sq.grenade != null:
			n += sq.grenade.left
	return n

## The selected squad whose grenadier is nearest to `g`, or null.
func grenadier_for(g: Vector2) -> Variant:
	var best: Variant = null
	var bd := 1e9
	for sq in sel_squads():
		var u: Variant = sq.grenade.who() if sq.grenade != null else null
		if u != null and not u.underground and u.gpos.distance_to(g) < bd:
			bd = u.gpos.distance_to(g)
			best = sq
	return best

## Why the selection cannot carry out this order now ("" when it can). Changes nothing.
func why_not(id: String) -> String:
	var fs: RefCounted = game.fac(pf())
	var b: Variant = sel_building()
	if b != null:
		if (id == "unload" or id == "send") and b.is_tunnel and game.tunnels.waiting_at(b, pf()).is_empty():
			return "No one is waiting inside this tunnel"
		if id == "close" and game.tunnels.is_closing(b):
			return "Closing"
		return ""
	if not actions().has(id):
		return {"attack_move": "Select armed units first", "hold_fire": "Select armed units first", "dive": "Select a swarm first", "dig": "Select Unbound infantry first", "tunnel": "Select Unbound infantry first",
			"enter": "Select infantry first", "widen": "Send men who can dig into a tunnel first", "unload": "No one selected is in a tunnel", "plant": "Select a Crystal Shaman first",
			"curse": "Select a Hexer first", "elixir": "Select a Hexer first", "grenade": "No grenades left: riflemen and androids carry two", "convert": "Select a worker first",
			"combine": "Select two squads of one type first", "rally": "Select an HQ or a post first",
			"send": "Select a tunnel entrance first", "close": "Select one of your tunnel entrances first"}.get(id, "Select units first")
	if id == "hold_fire" or id == "dive":
		return ""
	if id == "unload" or id == "reinforce" or id == "combine":
		return _why_reinforce() if id == "reinforce" else ""
	var free: Array = sel_units().filter(func(u: Node) -> bool: return u.can_take_orders())
	if free.is_empty():
		return "Digging a tunnel" if sel_units().any(func(u: Node) -> bool: return u.dig_job != null) else "Underground"
	match id:
		"tunnel":
			return "Not enough supply (%d)" % int(tunnel_cost()) if fs.supply < tunnel_cost() else ""
		"enter":
			return "No tunnel entrance yet: dig one first" if _known_entrance(free[0].gpos) == null else ""
		"plant", "curse", "elixir":
			var left := 1e9
			for sq in sel_squads():
				var sp: Variant = sq.ready_specialist(id)
				if sp != null:
					left = minf(left, sp.ability_cd[id])
			return "Ready in %ds" % int(ceil(left)) if left > 0.0 and left < 1e9 else ""
		"refuel":
			return "No HQ or post to refuel at" if fs.nearest_refuel(free[0].gpos) == null else ""
	return ""

func _shooters() -> Array:
	return sel_squads().filter(func(s: RefCounted) -> bool: return s.alive().any(func(u: Node) -> bool: return u.weapon != null and not u.d.has("kamikaze")))

func _swarms() -> Array:
	return sel_squads().filter(func(s: RefCounted) -> bool: return s.alive().any(func(u: Node) -> bool: return u.d.has("kamikaze")))

## True when every armed squad selected holds its fire (swarms have their own button).
func holding() -> bool:
	var a := _shooters()
	return not a.is_empty() and a.all(func(s: RefCounted) -> bool: return s.hold_fire)

## True when every swarm selected dives by itself.
func diving() -> bool:
	var a := _swarms()
	return not a.is_empty() and not a.any(func(s: RefCounted) -> bool: return s.hold_fire)

func _why_reinforce() -> String:
	var why := ""
	for sq in sel_squads():
		var miss: Array = sq.missing()
		if miss.is_empty():
			continue
		if sq.reinforce_point() == null:
			why = "Bring the squad to an HQ or a working post"
		elif game.fac(pf()).supply < sq.man_cost(miss[0]):
			why = "Not enough supply (%d per man)" % int(sq.man_cost(miss[0]))
		else:
			return ""
	return why

## Selected squads that can combine: [[squad, the squad it joins]].
func _pairs() -> Array:
	var first := {}
	var out: Array = []
	for sq in sel_squads():
		if first.has(sq.uid):
			out.append([sq, first[sq.uid]])
		else:
			first[sq.uid] = sq
	return out

# ------------------------------------------------------------------ tunnels
## The nearest entrance the player may use: an own one, or an enemy one he has found.
func _known_entrance(g: Vector2) -> Variant:
	var best: Variant = null
	var bd := 1e9
	for e in game.tunnels.entrances:
		if e.alive and not game.tunnels.is_closing(e) and (e.faction == pf() or e.seen_by.get(pf(), false)) and e.gpos.distance_to(g) < bd:
			bd = e.gpos.distance_to(g)
			best = e
	return best

func tunnel_cost() -> float:
	for u in sel_units():
		if u.d.get("can_dig", false) and below():
			return 0.0
		if u.d.get("can_dig", false):
			if u.underground:
				return float(Data.buildings["ub_tunnel_entrance"]["cost"])
			var near: bool = game.tunnels.own_entrance_near(pf(), u.gpos, 3.0) != null
			return float(Data.buildings["ub_tunnel_entrance"]["cost"]) * (1 if near else 2)
	return float(Data.rules["tunnel"]["exit_cost"])

## Placement that can be drawn as a line: barricades and foxholes.
const LINES := ["barricade", "dig"]
var line_from: Variant = null        # start cell while the button is held
var _plan := {}
var _plan_key := []

## The line (or single piece) under the cursor: Works.plan, made again only when something changes.
func line_plan() -> Dictionary:
	var g := ground_at(mouse)
	var c: Vector2i = map.cell_of(g)
	var key := [mode, line_from, c, int(game.fac(pf()).supply / 5.0), map.blocked.size(), game.works.orders.size(), (g * 4.0).round() if line_from == null else Vector2.ZERO, int(game.time)]
	if key != _plan_key:
		_plan_key = key
		var a: Vector2i = line_from if line_from != null else game.works.snap(pf(), mode, g)
		_plan = game.works.plan(pf(), mode, a, c if line_from != null and c != _line_press else a)
	return _plan

var _line_press := Vector2i(-1, -1)  # the cell under the cursor when the button went down (the start may have snapped)

func _line_down() -> void:
	line_from = game.works.snap(pf(), mode, ground_at(mouse))
	_line_press = map.cell_of(ground_at(mouse))

func _line_up() -> void:
	_plan_key = []
	var p := line_plan()
	var a: Vector2i = p["cells"][0]["cell"]
	var b: Vector2i = p["cells"][-1]["cell"]
	line_from = null
	var n := 0
	if mode == "barricade":
		n = game.works.build(pf(), a, b)
	else:
		n = game.works.dig(sel_units(), p["cells"].filter(func(e: Dictionary) -> bool: return e["state"] == 0).map(func(e: Dictionary) -> Vector2i: return e["cell"]))
	_plan_key = []
	if n == 0:
		say(p["cells"][0]["why"])
	elif p["poor"] > 0:
		say("Supply for %d of %d" % [n, n + int(p["poor"])])
	if n > 0 and not Input.is_key_pressed(KEY_SHIFT):
		set_mode("")

var _aim := {}
var _aim_key := []

## The dig under the cursor (Tunnels.aim_dig), worked out again only when something it depends on changes.
func tunnel_aim() -> Dictionary:
	var us := sel_units()
	var at: Vector2i = map.cell_of(ground_at(mouse))
	var key := [below(), at, us.size(), us[0].cell if not us.is_empty() else at, game.tunnels.version, game.tunnels.entrances.size(), int(game.fac(pf()).supply / 5.0)]
	if key != _aim_key:
		_aim_key = key
		_aim = game.tunnels.aim_dig(pf(), us, at, below())
	return _aim

## Each squad goes in together at the entrance nearest to it. It comes out at `to`, or at the far end when `to` is null
## or is that same entrance; with a single entrance it waits inside.
func _enter_tunnel(to: Variant) -> void:
	game.works.release(sel_units())
	var n := 0
	for grp in sel_squads().map(func(s: RefCounted) -> Array: return s.alive()) + [_loose()]:
		var us: Array = grp.filter(func(u: Node) -> bool: return u.d.get("tunnel", false) and u.can_take_orders())
		if us.is_empty():
			continue
		if us[0].squad != null:
			us[0].squad.joining = null
		var down: Array = us.filter(func(u: Node) -> bool: return u.underground)
		if not down.is_empty():       # who is below already comes out there
			for u in down:
				var up: Variant = to if to != null else game.tunnels.far_end(_known_entrance(u.gpos))
				if up != null:
					u.order_leave(up)
			n += down.size()
			us = us.filter(func(u: Node) -> bool: return not u.underground)
			if us.is_empty():
				continue
		var a: Variant = game.tunnels.nearest_entrance(us[0].gpos, to) if to != null else _known_entrance(us[0].gpos)
		if a == null:
			continue
		var out: Variant = to if to != null and to != a else game.tunnels.far_end(a)
		if below():
			out = null                # pointed at from below: down there, and stay
		for u in us:
			u.order_tunnel(a, out)
		n += us.size()
		_mark_ground((out if out != null else a).gpos, false)
	say("%d on the way through the tunnel" % n if n > 0 else "These units cannot use tunnels")

## People waiting in the tunnel of entrance `b` come out there, at `ent`, or at `b` and walk on to `then`.
func _send_out(b: Node, ent: Variant, then: Variant) -> void:
	var waiting: Array = game.tunnels.waiting_at(b, pf())
	if waiting.is_empty():
		say("No one is waiting inside this tunnel")
	for u in waiting:
		if ent != null and ent != b and game.tunnels.component(b).has(ent):
			u.order_leave(ent)
		else:
			u.order_leave(b, then)

var _close_ask := {}                 # first click on "close": {ent, ms}
const CONFIRM_MS := 3000

func confirming_close() -> bool:
	return not _close_ask.is_empty() and Time.get_ticks_msec() - int(_close_ask["ms"]) < CONFIRM_MS and is_same(_close_ask["ent"], sel_building())

func _close_entrance() -> void:
	var b: Variant = sel_building()
	if confirming_close():
		_close_ask = {}
		say(game.tunnels.close_entrance(pf(), b))
	else:
		_close_ask = {"ent": b, "ms": Time.get_ticks_msec()}
		say("Close this entrance for good? Press again to confirm")

func _entrance_at(w: Vector2) -> Variant:
	if below():       # its ladder
		var best: Variant = null
		var bd := maxf(0.6, 20.0 * cam.size / get_viewport().get_visible_rect().size.y / map.CELL)
		for e in game.tunnels.entrances:
			var l: Array = game.xray.ladder(e.gpos)
			var at: Vector2 = l[0]
			if e.alive and (e.faction == pf() or e.seen_by.get(pf(), false)):
				var foot := to_screen(ground.g2s(at))
				var dd: float = w.distance_to(Geometry2D.get_closest_point_to_segment(w, foot, to_screen(ground.g2s(at) + Vector3(l[1].x * 0.5, 5.0, l[1].y * 0.5)))) * cam.size / get_viewport().get_visible_rect().size.y / map.CELL
				if dd < bd:
					bd = dd
					best = e
		return best
	return pick_entity(w, func(x: Node) -> bool: return x.is_tunnel and (x.faction == pf() or x.seen_by.get(pf(), false)))

# ------------------------------------------------------------------ combining squads
## Own squad under a screen point, picked as generously as an enemy.
func friend_at(screen: Vector2) -> Variant:
	var f := pf()
	var u: Variant = pick_entity(screen, func(x: Node) -> bool: return x.faction == f and x.get("squad") != null, true)
	return u.squad if u != null else null

## Selected squads of the same type as `into`, without `into` itself.
func _joiners(into: RefCounted) -> Array:
	return sel_squads().filter(func(s: RefCounted) -> bool: return s != into and s.uid == into.uid)

func _join(into: RefCounted) -> void:
	var js := _joiners(into)
	if js.is_empty():
		if sel_squads() != [into]:
			say("Only squads of the same type can combine")
		return
	var ok := 0
	var why := ""
	for sq in js:
		var err: String = sq.merge_into(into)
		if err == "":
			ok += 1
		else:
			why = err
	if ok > 0:
		move_mark = {}
		mark_target(into.alive()[0], 4)
	else:
		say(why)

## A squad is always selected whole: men who joined it (combined or reinforced) are added.
func _complete_selection() -> void:
	for sq in sel_squads():
		for m in sq.alive():
			if not m.selected:
				m.selected = true
				selection.append(m)

# ------------------------------------------------------------------ camera
func _process(delta: float) -> void:
	mouse = fake_mouse if fake_mouse != null else get_viewport().get_mouse_position()
	if line_from != null and fake_mouse == null and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_line_up()        # released over a button or outside the window
	if ["attack_move", "curse", "plant", "grenade", "tunnel", "convert", "rally", "send", "dig", "widen"].has(mode) and not actions().has(mode):
		set_mode("")      # whoever was to do it is gone or no longer selected
	hover_foe = null
	hover_gun = null
	hover_cover = {}
	if game.started and pf() != "" and mode == "" and not dragging and not sel_units().is_empty() and (fake_mouse != null or get_viewport().gui_get_hovered_control() == null):
		_look_at(mouse)
	hover_join = null
	if game.started and pf() != "":
		_complete_selection()
		if hover_foe == null and mode == "" and not dragging and not selection.is_empty():
			var fr: Variant = friend_at(mouse)
			if fr != null and _joiners(fr).any(func(s: RefCounted) -> bool: return s.alive().any(func(u: Node) -> bool: return u.can_take_orders())):
				hover_join = fr
	_light_up()
	var v := Vector2.ZERO
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		v.y -= 1
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		v.y += 1
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		v.x -= 1
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		v.x += 1
	if v == Vector2.ZERO and line_from == null and fake_mouse == null and DisplayServer.window_is_focused() and not game.shots:
		var s := get_viewport().get_visible_rect().size
		if mouse.x >= 0 and mouse.y >= 0 and mouse.x <= s.x and mouse.y <= s.y:
			if mouse.x < 3:
				v.x -= 1
			elif mouse.x > s.x - 3:
				v.x += 1
			if mouse.y < 3:
				v.y -= 1
			elif mouse.y > s.y - 3:
				v.y += 1
	if v != Vector2.ZERO:
		var right := cam.global_transform.basis.x
		var fwd := -cam.global_transform.basis.z
		right.y = 0.0
		fwd.y = 0.0
		var mv := (right.normalized() * v.x - fwd.normalized() * v.y).normalized() * cam.size * 0.9 * delta
		var g: Vector2 = map.p2g(target + mv)
		center_on(g)

# ------------------------------------------------------------------ input
func _unhandled_input(ev: InputEvent) -> void:
	if not game.started:
		return
	if ev is InputEventMouseButton:
		var mb: InputEventMouseButton = ev
		if mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom(-1, mb.position)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom(1, mb.position)
		elif pf() == "" or game.over:
			return
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if LINES.has(mode):
					mouse = mb.position
					_line_down()
				elif mode != "":
					_mode_click(mb.position)
				else:
					dragging = true
					drag_from = mb.position
			elif line_from != null:
				mouse = mb.position
				_line_up()
			elif dragging:
				dragging = false
				_finish_select(mb.position, mb.shift_pressed)
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			if mode != "":
				set_mode("")
			else:
				_right_click(mb.position)
	elif ev is InputEventKey and ev.pressed and not ev.echo and not (ev.alt_pressed or ev.ctrl_pressed or ev.meta_pressed):
		_key(ev.keycode)

## `at`: the ground under this screen point stays under it.
func _zoom(d: int, at: Variant = null) -> void:
	var g: Vector2 = ground_at(at) if at != null else Vector2.ZERO
	_zoom_i = clampi(_zoom_i + d, 0, _sizes.size() - 1)
	_apply_cam()
	if at != null:
		for i in 3:       # the view centre rides on the terrain, so the first shift is not exact
			center_on(target_g() + g - ground_at(at))

func _finish_select(w: Vector2, add: bool) -> void:
	var rect := Rect2(drag_from, w - drag_from).abs()
	if rect.size.length() < 6.0:
		var e: Variant = own_at(w)
		_select([e] if e != null else [], add)
		return
	var list: Array = []
	for u in game.fac(pf()).units:
		if u.alive and u.visible and rect.has_point(to_screen(u.body_pos())):
			list.append(u)
	_select(list, add)

func _right_click(w: Vector2) -> void:
	var g: Vector2 = ground_at(w)
	var units := sel_units()
	var b: Variant = sel_building()
	var ent: Variant = _entrance_at(w)
	if b != null:
		if b.is_tunnel:
			_send_out(b, ent, g)
		else:
			b.rally = g
			if game.get("forts") != null and not game.forts.info(b).is_empty():
				game.forts.face(b, g)      # what it builds around itself looks that way
				say("Rally point set, fortified towards it" if b.is_post else "Fortified towards this side")
			else:
				say("Rally point set")
		return
	if units.is_empty():
		return
	game.works.release(units)
	_look_at(w)
	var foe: Variant = hover_foe
	# second right-click on the same friendly squad: combine (the first one gave its usual order)
	# (a tunnel mouth under the cursor wins: people crowd around it)
	var fr: Variant = friend_at(w) if foe == null and ent == null else null
	var now := Time.get_ticks_msec()
	if fr != null and _rclick.get("sq") == fr and now - int(_rclick["ms"]) <= DOUBLE_MS:
		_rclick = {}
		_join(fr)
		return
	_rclick = {"sq": fr, "ms": now} if fr != null else {}
	if ent != null:
		_enter_tunnel(ent)
		return
	var took: Array = []
	if hover_gun != null:
		var crew: RefCounted = gunners_for(hover_gun)
		crew.order_gun(hover_gun)
		mark_target(hover_gun, 3)
		_mark_ground(hover_gun.gpos, false)
		took.append(crew)
		g = hover_gun.gpos
		if sel_squads().size() > 1 or not _loose().is_empty():
			_order_move(g, false, took)
		return
	if foe != null:
		mark_target(foe)
		move_mark = {}
		for sq in sel_squads():
			sq.order_attack(foe)
		for u in _loose():
			u.order_attack(foe)
		return
	took = _order_convert(g) if not below() else []
	if not took.is_empty():
		_mark_ground(g, false)
	if not hover_cover.is_empty():
		g = hover_cover["g"]
		took = took + _order_cover(hover_cover, took)
		_mark_ground(g, false)
	_order_move(g, false, took)

func _mode_click(w: Vector2) -> void:
	var g: Vector2 = ground_at(w)
	var c: Vector2i = map.cell_of(g)
	var f := pf()
	var err := ""
	var keep := false
	if ["attack_move", "curse", "plant", "tunnel", "convert", "widen"].has(mode):
		game.works.release(sel_units())
	match mode:
		"post":
			err = game.place(f, str(Data.factions[f]["post"]), c)
		"economy":
			err = game.place(f, game.fac(f).economy_id, c)
		"sensor":
			err = game.place(f, "cc_seismic_sensor", c)
		"orbital":
			err = game.cast_orbital(f, g)
		"napalm":
			err = game.cast_napalm(f, g)
		"attack_move":
			_order_move(g, true)
		"curse":
			var t: Variant = pick_entity(w, func(x: Node) -> bool: return x.faction != f and not x.is_building)
			if t == null:
				err = "Pick a living enemy"
			else:
				err = _by_squad("curse", func(sq: RefCounted) -> String: return sq.order_curse(t), "Select a Hexer first")
		"grenade":
			var gs: Variant = grenadier_for(g)
			err = gs.grenade.order(g) if gs != null else "The man with the grenades is underground"
			if err == "":
				_mark_ground(g, true)
		"plant":
			err = _by_squad("plant", func(sq: RefCounted) -> String: return sq.order_plant(g), "Select a Crystal Shaman first")
		"tunnel":
			var aim := tunnel_aim()
			err = aim["err"]
			if err == "":
				err = game.tunnels.open_exit(f, aim["to"]) if aim["extra"] else game.tunnels.start_dig(f, sel_units(), aim["to"], below())
			if err == "":
				_mark_ground(Vector2(aim["to"]), false)
		"widen":
			err = game.tunnels.dig_room(f, sel_units(), c)
			if err == "":
				_mark_ground(Vector2(c), false)
		"convert":
			if _order_convert(g, true).is_empty():
				keep = true
			else:
				_mark_ground(g, false)
		"rally":
			var hb: Variant = sel_building()
			if hb != null:
				hb.rally = g
				say("Rally point set")
		"send":
			var tb: Variant = sel_building()
			if tb != null and tb.is_tunnel:
				_send_out(tb, _entrance_at(w), g)
	if err != "":
		say(err)
		keep = true
	if not keep:
		set_mode("")

## One use of an ability per selected squad (the squad picks the specialist). "" when any squad did it.
func _by_squad(ability: String, act: Callable, none: String) -> String:
	var err := none
	var done := false
	for sq in sel_squads():
		if sq.ready_specialist(ability) != null:
			err = act.call(sq)
			done = done or err == ""
	return "" if done else err

func build(uid: String) -> void:
	var b: Variant = trainer()
	if b == null:
		say("Select your HQ or a post first (H, or . for the next one)")
	else:
		say(b.enqueue(uid))

func command(c: String) -> void:
	var f := pf()
	if f == "" or game.over:
		return
	match c:
		"post", "barricade", "economy":
			set_mode(c)
		"hold_fire":
			if not actions().has(c) and actions().has("dive"):
				command("dive")      # one key for both
				return
			var no5 := why_not(c)
			if no5 != "":
				say(no5)
			else:
				var on := not holding()      # a mixed selection: all on
				for sq in _shooters():
					sq.set_hold_fire(on)
				say("Holding fire: they only shoot on orders or when attacked" if on else "Fire at will: they shoot at enemies in range")
		"dive":
			var no6 := why_not(c)
			if no6 != "":
				say(no6)
			else:
				var dive := not diving()
				for sq in _swarms():
					sq.set_hold_fire(not dive)
				say("Dive freely: at enemies in range" if dive else "They dive only on orders")
		"attack_move", "curse", "plant", "grenade", "tunnel", "convert", "rally", "send", "dig", "widen":
			if c == "dig" and actions().has("widen") and below():
				c = "widen"      # one key for both
			if c == "widen" and why_not(c) == "" and not below():
				game.xray.toggle()
			if c == "dig" and mode == "dig":
				set_mode("")
				var holes: int = game.works.dig_in(f, sel_units())
				say("Digging in" if holes > 0 else "Cannot dig on this ground")
				return
			if c == "rally" and not actions().has("rally") and actions().has("send"):
				c = "send"      # one key for both
			var no := why_not(c)
			if no != "":
				say(no)
			else:
				set_mode(c)
		"enter":
			var no2 := why_not(c)
			if no2 != "":
				say(no2)
			else:
				_enter_tunnel(null)
		"close":
			var no4 := why_not(c)
			if no4 != "":
				say(no4)
			else:
				_close_entrance()
		"combine":
			var why2 := why_not(c)
			for pr in _pairs():
				var e3: String = pr[0].merge_into(pr[1])
				if e3 == "":
					mark_target(pr[1].alive()[0], 4)
				else:
					why2 = e3
			say(why2)
		"sensor":
			if f == "concord":
				set_mode(c)
		"orbital":
			if f == "concord":
				var e: String = game.ability_ready(f, "orbital")
				if e != "":
					say(e)
				else:
					set_mode(c)
		"napalm":
			if f == "unbound":
				var e2: String = game.ability_ready(f, "napalm")
				if e2 != "":
					say(e2)
				else:
					set_mode(c)
		"elixir":
			say(_by_squad("elixir", func(sq: RefCounted) -> String: return sq.cast_elixir(), "Select a Hexer first"))
		"stop":
			game.works.release(sel_units())
			for sq in sel_squads():
				sq.order_stop()
			for u in _loose():
				u.order_stop()
		"reinforce":
			var msg := "Select a squad first"
			for sq in sel_squads():
				msg = sq.reinforce()
				if msg == "":
					msg = "%s reinforced (%d/%d)" % [sq.title(), sq.size(), sq.max_size]
			say(msg)
		"refuel":
			game.works.release(sel_units())
			for u in sel_units():
				u.order_refuel()
		"unload":
			var b: Variant = sel_building()
			if b != null and b.is_tunnel:
				_send_out(b, null, null)
			else:
				# selected people under the ground: up at the nearest entrance of their tunnel
				for u in sel_units():
					var near: Variant = game.tunnels.nearest_way_out(u)
					if u.underground and u.dig_job == null and near != null:
						u.order_leave(near)
		"home":
			var hq: Node = game.fac(f).hq
			if below():
				game.xray.toggle()
			if hq == trainer():
				center_on(hq.gpos)
			else:
				_select([hq], false)
		"next_base":
			_next_base()
		"next_idle":
			_next_idle()

func _key(k: int) -> void:
	if k == KEY_SPACE:
		game.paused = not game.paused
		return
	if k == KEY_EQUAL or k == KEY_KP_ADD:
		game.speed = minf(game.speed * 2.0, 8.0)
		return
	if k == KEY_MINUS or k == KEY_KP_SUBTRACT:
		game.speed = maxf(game.speed * 0.5, 0.5)
		return
	if k == KEY_TAB:
		if game.xray != null:
			if game.xray.active or not game.tunnels.known(game.view_faction).is_empty():
				game.xray.toggle()
			else:
				say("No tunnels known yet")
		return
	if k == KEY_F2:
		game.toggle_test_mode()
		say("Test mode on: endless supply, instant building" if game.test_mode else "Test mode off")
		return
	if k == KEY_F3:
		var sc: Array = Data.rules["render"]["scales"]
		_scale_i = (_scale_i + 1) % sc.size()
		render_scale = float(sc[_scale_i])
		apply_render_scale()
		say("Render scale %d%%" % int(float(sc[_scale_i]) * 100.0))
		return
	if k == KEY_F11:
		var w := get_window()
		w.mode = Window.MODE_MAXIMIZED if w.mode == Window.MODE_FULLSCREEN else Window.MODE_FULLSCREEN
		return
	if k == KEY_F1:
		game.hud.toggle_help()
		return
	if k == KEY_F5 and game.over:
		get_tree().reload_current_scene()
		return
	if pf() == "":
		return
	if k == KEY_ESCAPE:
		if mode != "":
			set_mode("")
		else:
			_select([], false)
			return
	var keys := {KEY_B: "post", KEY_0: "economy", KEY_P: "hold_fire", KEY_PERIOD: "next_base", KEY_COMMA: "next_idle", KEY_9: "grenade", KEY_V: "barricade", KEY_M: "sensor", KEY_O: "orbital", KEY_N: "napalm", KEY_C: "curse",
		KEY_E: "elixir", KEY_G: "dig", KEY_T: "tunnel", KEY_F: "attack_move", KEY_X: "stop", KEY_R: "refuel", KEY_U: "unload", KEY_I: "enter", KEY_L: "convert", KEY_J: "combine", KEY_K: "close", KEY_Y: "rally", KEY_H: "home", KEY_Z: "plant", KEY_Q: "reinforce"}
	if keys.has(k):
		command(keys[k])
		return
	if k >= KEY_1 and k <= KEY_9:
		var list: Array = Data.factions[pf()]["units"]
		var i := k - KEY_1
		if i < list.size():
			build(str(list[i]))
