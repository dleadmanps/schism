extends Control
## 2D overlay drawn over the 3D view: health/fuel/build bars, selection rings, drag box, placement and
## ability previews, known tunnel lines and seismic pings. World points go through Camera3D.unproject.

const IconBar = preload("res://scripts/ui/icon_bar.gd")
const CIRCLE_EASE := 5.0       # per second: how fast the squad circle settles after a change
var game: Node
var circles := {}              # selected squad -> where its circle is drawn, see _circle_at()
var _dt := 0.0

func _process(dt: float) -> void:
	_dt = dt
	if game != null and game.started:
		queue_redraw()

func _sp(p: Vector3) -> Vector2:
	return game.controller.cam.unproject_position(p)

func _ring(g: Vector2, r: float, col: Color, width: float = 1.0) -> void:
	var map: Node3D = game.controller.ground
	var pts := PackedVector2Array()
	var n := 16 if r < 1.0 else 48
	# large rings glide over trenches, craters and rocks: heights are averaged along the ring
	var at: Array[Vector3] = []
	for i in n:
		var a := TAU * i / float(n)
		at.append(map.g2s(g + Vector2(cos(a), sin(a)) * r))
	var k := 0 if r < 1.0 else 6
	for i in n + 1:
		var p := at[i % n]
		if k > 0:
			var y := 0.0
			var ws := 0.0
			for j in range(-k, k + 1):
				var w := k + 1.0 - absi(j)
				y += at[(i + j + n) % n].y * w
				ws += w
			p.y = y / ws
		pts.append(_sp(p + Vector3(0, 0.15, 0)))
	draw_polyline(pts, col, width, true)

## A ring on the plane that fits the ground along it best: always a clean ellipse, tilted with the slope.
func _flat_ring(g: Vector2, r: float, col: Color, width: float) -> void:
	var map: Node3D = game.controller.ground
	var n := 24
	var mean := 0.0
	var tilt := Vector2.ZERO
	var mid: float = map.height(g)
	for i in n:
		var v := Vector2.from_angle(TAU * i / n)
		var y := clampf(map.height(g + v * r), mid - 2.5, mid + 2.5)      # a rock face beside it does not tip it over
		mean += y / n
		tilt += v * (y * 2.0 / n)
	var pts := PackedVector2Array()
	for i in 49:
		var v := Vector2.from_angle(TAU * i / 48.0)
		var p: Vector3 = map.g2s(g + v * r)
		p.y = mean + tilt.dot(v) + 0.15
		pts.append(_sp(p))
	draw_polyline(pts, col, width, true)

var _tops := {}                # building id -> height (m) of its real model

## Screen point just above the roof of a building.
func _roof(b: Node) -> Vector2:
	if not _tops.has(b.id) or b.build_left > 0.0:
		var h: float = b.bar_h
		if b.model != null:
			h = 1.0
			for mi in b.model.find_children("*", "MeshInstance3D", true, false):
				if mi.mesh != null and mi.is_visible_in_tree():
					var box: AABB = mi.global_transform * mi.get_aabb()
					h = maxf(h, box.end.y - b.global_position.y)
		_tops[b.id] = minf(h, 16.0)
	return _sp(b.position + Vector3(0, _tops[b.id], 0))

## Small sign over an own building that is training: who, how far, how many wait behind. Red edge: cut off, nothing moves.
func _training(b: Node, at: Vector2) -> void:
	var q: Dictionary = b.queue[0]
	var part: float = 1.0 - float(q["t"]) / maxf(0.01, float(Data.units[q["id"]]["build_time"]))
	var r := Rect2(at - Vector2(11, 11), Vector2(22, 22))
	draw_rect(r, Color(0.06, 0.09, 0.07, 0.88))
	var pt: Variant = game.hud.portraits.get_tex(str(q["id"])) if game.hud.portraits != null else null
	if pt != null:
		draw_texture_rect(pt, r.grow(-1.0), false)
	draw_rect(Rect2(r.position.x, r.end.y - 3.0, r.size.x, 3.0), Color(0, 0, 0, 0.8))
	draw_rect(Rect2(r.position.x, r.end.y - 3.0, r.size.x * clampf(part, 0, 1), 3.0), Color(0.4, 1.0, 0.5))
	draw_rect(r, Color(0.4, 1.0, 0.5, 0.8) if b.active else Color(1.0, 0.3, 0.2), false, 1.0)
	if b.queue.size() > 1:
		var font := get_theme_default_font()
		var t := "+%d" % (b.queue.size() - 1)
		draw_string_outline(font, Vector2(r.end.x + 2, r.end.y - 6), t, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, 3, Color.BLACK)
		draw_string(font, Vector2(r.end.x + 2, r.end.y - 6), t, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 0.9, 0.4))

## Where new squads of the selected building gather.
func _rally_flag(b: Node) -> void:
	var to := _sp(game.map.g2s(b.rally) + Vector3(0, 0.15, 0))
	var from := _sp(b.position + Vector3(0, 0.15, 0))
	draw_dashed_line(from, to, Color(0.4, 1.0, 0.45, 0.55), 1.0, 5.0)
	draw_line(to, to - Vector2(0, 15), Color(0.95, 0.95, 0.9), 1.5)
	draw_colored_polygon(PackedVector2Array([to - Vector2(0, 15), to - Vector2(-10, 11.5), to - Vector2(0, 8)]), Color(0.4, 1.0, 0.45))

## A stronghold being claimed: a flag and a bar in the colour of the side that stands there.
func _claim(b: Node, at: Vector2) -> void:
	var by: Variant = b.get("claim_by")
	var part: float = float(b.get("claim_part")) if b.get("claim_part") != null else 0.0
	if part <= 0.0 or by == null or str(by) == "":
		return
	var col := Color(str(Data.factions[str(by)]["color"])).lightened(0.25)
	draw_rect(Rect2(at.x - 23, at.y - 1, 46, 7), Color(0, 0, 0, 0.75))
	draw_rect(Rect2(at.x - 22, at.y, 44.0 * clampf(part, 0, 1), 5), col)
	draw_line(at + Vector2(-22, -2), at + Vector2(-22, -14), Color(0.95, 0.95, 0.9), 1.5)
	draw_colored_polygon(PackedVector2Array([at + Vector2(-22, -14), at + Vector2(-13, -11), at + Vector2(-22, -8)]), col)

## Centre of a squad's circle. It follows the men while they travel and rests on the ground they hold (Squad.hold_point)
## once half of them are there; losses do not move it then. Every jump between the two is eased out.
func _circle_at(sq: RefCounted, ms: Array) -> Vector2:
	var st: Dictionary = circles.get(sq, {})
	var first := st.is_empty()
	if first:
		st = {"held": Vector2.ZERO, "anchors": {}, "rest": false, "key": [], "off": Vector2.ZERO, "at": Vector2.ZERO}
		circles[sq] = st
	var up: Array = ms.filter(func(u: Node) -> bool: return not u.underground)
	if up.is_empty():
		up = ms
	# after "stop" or digging every man holds his own spot: then it is their middle, kept until somebody gets a new one
	var known: Dictionary = st["anchors"]
	if up.any(func(u: Node) -> bool: return known.get(u.eid) != u.anchor):
		known.clear()
		var sum := Vector2.ZERO
		var same := true
		for u in up:
			known[u.eid] = u.anchor
			sum += u.anchor
			same = same and u.anchor == up[0].anchor
		st["held"] = sq.hold_point() if same else sum / up.size()
	var held: Vector2 = st["held"]
	var reach: float = sq.area() + (1.5 if st["rest"] else 0.0)
	var there := up.filter(func(u: Node) -> bool: return u.gpos.distance_to(held) <= reach).size()
	st["rest"] = sq.focus == null and there > 0 and there * 2 >= up.size()
	var to: Vector2 = held if st["rest"] else sq.centre()
	var key := [st["rest"], held if st["rest"] else Vector2.ZERO, 0 if st["rest"] else ms.size()]
	if not first and key != st["key"]:
		st["off"] = st["at"] - to
	st["key"] = key
	st["off"] *= exp(-CIRCLE_EASE * _dt)
	st["at"] = to + st["off"]
	return st["at"]

func _bar(at: Vector2, w: float, fr: float, col: Color) -> void:
	draw_rect(Rect2(at.x - w / 2 - 1, at.y - 1, w + 2, 4), Color(0, 0, 0, 0.7))
	draw_rect(Rect2(at.x - w / 2, at.y, w * clampf(fr, 0, 1), 2), col)

func _draw() -> void:
	if game == null or not game.started or game.controller == null:
		return
	var c: Node = game.controller
	var map: Node3D = game.map
	var vf: String = game.view_faction
	var xr: bool = game.xray != null and game.xray.active
	var vr := Rect2(Vector2(-40, -40), size + Vector2(80, 80))
	for e in game.entities:
		if not e.visible or not e.alive:
			continue
		var top := _sp(e.position + Vector3(0, e.bar_h, 0))
		if not vr.has_point(top):
			continue
		# circles are only ever drawn for the player's own units and buildings
		if e.selected and e.faction == c.pf() and (e.is_building or e.get("squad") == null):
			if e.is_building:
				_flat_ring(e.gpos, 2.6 if e.is_hq or e.d.get("economy", false) or e.get("is_stronghold") == true else (1.9 if e.is_post else 0.7), Color(0.4, 1.0, 0.4, 0.95), 2.0)
				if e == c.trainer() and e.rally != null:
					_rally_flag(e)
			else:
				_ring(e.gpos, 0.28, Color(0.4, 1.0, 0.4, 0.95), 1.5)
		var w := 36.0 if (e.is_building and e.is_hq) else (22.0 if e.is_building else 16.0)
		var y := 0.0
		var foe: bool = vf != "" and e.faction != vf and e.faction != ""
		# full health shows no bar, for either side, selected or not (user, 2026-12-22)
		if e.hp < e.max_hp:
			var fr: float = e.hp / e.max_hp
			_bar(top, w, fr, Color(0.95, 0.12 + 0.1 * fr, 0.1) if foe else Color(0.25 + 0.5 * (1.0 - fr), 0.9 - 0.25 * (1.0 - fr), 0.2))
			y += 4.0
		if e.is_building:
			if e.build_left > 0.0:
				_bar(top + Vector2(0, y), w, 1.0 - e.build_left / maxf(0.01, float(e.d.get("build_time", 1))), Color(1, 1, 0.4))
			elif not e.queue.is_empty() and vf == e.faction and vf != "":
				_training(e, _roof(e) - Vector2(0, 14))
			elif not e.queue.is_empty() and vf == "":
				var q: Dictionary = e.queue[0]
				_bar(top + Vector2(0, y), w, 1.0 - float(q["t"]) / maxf(0.01, float(Data.units[q["id"]]["build_time"])), Color(0.4, 0.9, 1.0))
			if e.get("is_stronghold") == true:
				_claim(e, _roof(e) - Vector2(0, 10))
		elif e.get("max_fuel") != null and e.max_fuel > 0.0 and (e.selected or e.fuel < e.max_fuel * 0.35):
			var ff: float = e.fuel / e.max_fuel
			_bar(top + Vector2(0, y), w, ff, Color(0.3, 0.7, 1.0) if ff > 0.3 else Color(1, 0.8, 0.1))
		if not e.is_building and e.get("plant_t") != null and e.plant_t > 0.0:
			_bar(top + Vector2(0, y + 4), w, 1.0 - e.plant_t / float(Data.abilities["plant"]["channel"]), Color(0.4, 1.0, 0.9))
	_squads(c)
	_cover_and_guns(c)
	_move_mark(c)
	# tunnels the viewer knows about (surface view only; the x-ray view shows them in 3D)
	if not xr and game.tunnels != null:
		for b in game.tunnels.bores:
			_bore(b, vf, Color(0.95, 0.8, 0.4, 0.5) if vf == "" or b["faction"] == vf else Color(1, 0.3, 0.3, 0.7))
		for j in game.tunnels.jobs:
			if not j["started"]:
				continue
			if vf == "" or j["faction"] == vf:
				_dash(j["cells"], j["cells"].size(), Color(0.95, 0.8, 0.4, 0.18))
				# the face of the dig: how far it has come (owner only)
				var head := _sp(map.g2s(j["head"]))
				draw_circle(head, 3.0, Color(0.95, 0.8, 0.4))
				_bar(head - Vector2(0, 12), 30.0, j["progress"] / maxf(1.0, j["cells"].size() - 1.0), Color(0.95, 0.8, 0.4))
	if xr:
		for j in game.tunnels.jobs:
			if j["started"] and (vf == "" or j["faction"] == vf):
				_bar(_sp(game.tunnels.level.g2s(j["head"]) + Vector3(0, 3.4, 0)), 30.0, j["progress"] / maxf(1.0, j["cells"].size() - 1.0), Color(0.95, 0.8, 0.4))
				if j["kind"] != "room":      # what is still to be dug
					var way: PackedVector2Array = j["way"]
					for i in range(maxi(0, int(j["progress"] / maxf(1.0, j["cells"].size() - 1.0) * way.size()) + 1), way.size() - 1, 2):
						draw_line(_sp(game.tunnels.level.g2s(way[i])), _sp(game.tunnels.level.g2s(way[i + 1])), Color(0.95, 0.8, 0.4, 0.45), 2.0)
	if vf != "" and game.factions.has(vf):
		for p in game.factions[vf].pings:
			var age: float = game.time - p["t"]
			if age < 8.0:
				_ping(p["g"], age)
	if c.dragging:
		var rect := Rect2(c.drag_from, c.mouse - c.drag_from).abs()
		draw_rect(rect, Color(0.4, 1, 0.4, 0.12))
		draw_rect(rect, Color(0.4, 1, 0.4, 0.9), false, 1.0)
	if c.mode == "" or c.pf() == "":
		return
	var f: String = c.pf()
	var g: Vector2 = c.ground_at(c.mouse)
	var cc: Vector2i = game.map.cell_of(g)
	var cg := Vector2(cc)
	match c.mode:
		"barricade", "dig":
			_line_plan(c, f)
		"post", "sensor":
			var bid := str(Data.factions[f]["post"]) if c.mode == "post" else "cc_seismic_sensor"
			var okc: bool = game.can_place(f, bid, cc) == ""
			var col := Color(0.4, 1, 0.4, 0.9) if okc else Color(1, 0.3, 0.3, 0.9)
			if c.mode == "post":
				for b in game.fac(f).buildings:
					if game.fac(f).is_node(b) and b.active:
						_ring(b.gpos, float(b.d.get("link_range", 0)), Color(1, 1, 1, 0.25))
				_ring(cg, float(Data.buildings[bid]["aura_radius"]), col, 2.0)
				_ring(cg, float(Data.buildings[bid]["link_range"]), Color(col.r, col.g, col.b, 0.35))
			elif c.mode == "sensor":
				_ring(cg, float(Data.buildings[bid]["detect_radius"]), col, 2.0)
			_ring(cg, 0.5, col, 2.0)
		"economy":
			var eid: String = game.fac(f).economy_id
			var no: String = game.can_place(f, eid, cc)
			var ec := Color(0.4, 1, 0.4) if no == "" else Color(1, 0.3, 0.3)
			for b in game.fac(f).buildings:
				if (b.is_hq or b.is_post) and b.working():
					_ring(b.gpos, float(Data.buildings[eid]["power_range"]), Color(1, 1, 1, 0.3))
			for q in game.footprint_cells(eid, cc):
				var quad := PackedVector2Array()
				for k in [Vector2(-0.47, -0.47), Vector2(0.47, -0.47), Vector2(0.47, 0.47), Vector2(-0.47, 0.47)]:
					quad.append(_sp(map.g2s(Vector2(q) + k)))
				draw_colored_polygon(quad, Color(ec, 0.4))
			_cursor_text(c.mouse, no if no != "" else "+%.1f supply per second" % float(Data.buildings[eid]["income"]), ec)
		"orbital":
			var okv: bool = game.fac(f).sees_cell(cc)
			_ring(g, float(Data.abilities["orbital"]["radius"]), Color(0.4, 0.9, 1, 0.9) if okv else Color(1, 0.3, 0.3, 0.9), 2.0)
		"napalm":
			var ad: Dictionary = Data.abilities["napalm"]
			var dir: Vector2 = (g - game.fac(f).hq.gpos).normalized()
			var half := float(ad["line_length"]) * 0.5
			draw_line(_sp(map.g2s(g - dir * half)), _sp(map.g2s(g + dir * half)), Color(1, 0.6, 0.2, 0.9), 2.0)
			_ring(g - dir * half, float(ad["radius"]), Color(1, 0.6, 0.2, 0.5))
			_ring(g + dir * half, float(ad["radius"]), Color(1, 0.6, 0.2, 0.5))
		"curse":
			for u in c.sel_units():
				if u.ability_cd.has("curse"):
					_ring(u.gpos, float(Data.abilities["curse"]["range"]), Color(0.75, 0.35, 1, 0.5))
		"grenade":
			var gr: Dictionary = Data.abilities["grenade"]
			var gs: Variant = c.grenadier_for(g)
			if gs != null:
				var man: Node = gs.grenade.who()
				var near: bool = man.gpos.distance_to(g) <= float(gr["range"]) and gs.grenade.arc_free(map, man.gpos, g)
				var own: bool = game.fac(f).units.any(func(u: Node) -> bool: return not u.is_air and not u.underground and u.gpos.distance_to(g) <= float(gr["radius"]))
				_ring(man.gpos, float(gr["range"]), Color(1, 0.85, 0.4, 0.5))
				_ring(g, float(gr["radius"]), Color(1, 0.3, 0.25, 0.95) if own else Color(1, 0.75, 0.3, 0.95), 2.0)
				if own or not near:
					_cursor_text(c.mouse, "Own men in the blast" if own else "He walks up first", Color(1, 0.4, 0.3) if own else Color(1, 0.8, 0.4))
		"plant":
			_ring(cg, float(Data.buildings["ub_crystal"]["heal_radius"]), Color(0.4, 1.0, 0.9, 0.9), 2.0)
		"attack_move":
			_ring(g, 0.5, Color(1, 0.4, 0.3, 0.9), 2.0)
		"tunnel":
			_tunnel_aim(c.tunnel_aim(), cc, c.mouse)
		"rally", "send", "convert", "widen":
			_ring(g, 0.4, Color(0.4, 1.0, 0.45, 0.9), 2.0)

## A line of barricades or foxholes before it is built: one slab per cell, joined to its neighbours and to the pieces
## already there. Green: will be built, red: cannot, grey-yellow: beyond the supply.
func _line_plan(c: Node, f: String) -> void:
	var map: Node3D = game.map
	var p: Dictionary = c.line_plan()
	var cols := [Color(0.35, 1.0, 0.45), Color(1.0, 0.3, 0.25), Color(0.85, 0.75, 0.35)]
	var hole: bool = c.mode == "dig"
	var up := Vector3(0, 0.2, 0)
	var prev := Vector2i(-1, -1)
	for e in p["cells"]:
		var q: Vector2i = e["cell"]
		if not map.in_bounds(q):
			continue
		var col: Color = cols[e["state"]]
		var at := _sp(map.g2s(Vector2(q)) + up)
		if e["state"] != 1:
			for d in map.DIRS8:
				var n: Vector2i = q + d
				if map.in_bounds(n) and ((hole and map.is_dug(n)) or (not hole and map.blocked.has(n) and map.blocked[n].faction == f)):
					draw_line(at, _sp(map.g2s(Vector2(n)) + up), Color(col, 0.7), 5.0, true)
		if prev.x >= 0:
			draw_line(_sp(map.g2s(Vector2(prev)) + up), at, Color(col, 0.7), 5.0, true)
		prev = q
		var quad := PackedVector2Array()
		for k in [Vector2(-0.34, -0.34), Vector2(0.34, -0.34), Vector2(0.34, 0.34), Vector2(-0.34, 0.34)]:
			quad.append(_sp(map.g2s(Vector2(q) + k) + up))
		draw_colored_polygon(quad, Color(col, 0.45))
		quad.append(quad[0])
		draw_polyline(quad, col, 1.5, true)
	var text := ""
	if p["cells"].size() == 1 and p["cells"][0]["why"] != "":
		text = p["cells"][0]["why"]
	elif hole:
		text = "%d foxhole%s" % [p["count"], "" if p["count"] == 1 else "s"]
	else:
		text = "%d x   %d supply" % [p["count"], int(p["cost"])]
		if p["poor"] > 0:
			text += "   (%d more: not enough supply)" % p["poor"]
	_cursor_text(c.mouse, text, cols[0] if p["count"] > 0 else cols[1])

func _cursor_text(m: Vector2, text: String, col: Color) -> void:
	var font := get_theme_default_font()
	draw_string_outline(font, m + Vector2(16, 4), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, 4, Color(0, 0, 0, 0.85))
	draw_string(font, m + Vector2(16, 4), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col.lightened(0.3))

## Where the tunnel would run: green with its cost, or red with the reason next to the cursor. The exit can lie
## away from the cursor (snapped to usable ground, or at the longest reach).
func _tunnel_aim(aim: Dictionary, at: Vector2i, m: Vector2) -> void:
	var map: Node3D = game.map
	var ground: Node3D = game.controller.ground
	var okv: bool = aim["err"] == ""
	var col := Color(0.35, 1.0, 0.45) if okv else Color(1.0, 0.32, 0.25)
	var cells: Array = aim["cells"]
	if cells.is_empty() and not aim["extra"]:
		cells = game.tunnels.line(aim["from"], at)
	var pts := PackedVector2Array()
	for cell in cells:
		if map.in_bounds(cell):
			pts.append(_sp(ground.g2s(Vector2(cell)) + Vector3(0, 0.15, 0)))
	if game.controller.below() and pts.size() > 1 and aim.has("start"):
		pts = PackedVector2Array([_sp(ground.g2s(aim["start"])), pts[-1]])
	if pts.size() > 1:
		draw_polyline(pts, Color(0, 0, 0, 0.55), 6.0, true)
		draw_polyline(pts, col, 3.0, true)
	var end: Vector2i = aim["to"] if okv else at
	if map.in_bounds(end):
		_ring(Vector2(end), 0.55, Color(0, 0, 0, 0.55), 5.0)
		_ring(Vector2(end), 0.55, col, 2.5)
	var text: String = aim["err"] if not okv else ("%d supply" % int(aim["cost"]) if aim["cost"] > 0.0 else "Dig on (no supply)")
	_cursor_text(m, text, col)

const MAX_PIPS := 12

## One ring around each selected squad, and one card per squad with a health pip per member.
func _squads(c: Node) -> void:
	var hidden := 0
	var sqs: Array = c.sel_squads()
	var font := get_theme_default_font()
	var x := 8.0
	var y: float = (game.hud.actions.position.y if game.hud.actions != null else size.y - 120.0) - 30.0
	for old in circles.keys():
		if not sqs.has(old):
			circles.erase(old)
	for sq in sqs:
		var ms: Array = sq.alive()
		# the ground its men may use: one fixed size per squad type, wider only when a combined squad needs the room
		var r: float = sq.area()
		if sq.faction == c.pf() and game.controller.below():
			for u in ms:
				if u.visible:
					_ring(u.gpos, 0.17, Color(0.4, 1.0, 0.4, 0.85), 1.3)
		elif sq.faction == c.pf() and not sq.below():
			_flat_ring(_circle_at(sq, ms), r, Color(0.4, 1.0, 0.4, 0.9), 1.5)
		if x > size.x * 0.6:
			hidden += 1
			continue
		var label := "%s %d/%d" % [sq.title(), ms.size(), sq.max_size]
		var pips := mini(sq.max_size, MAX_PIPS)
		var w := maxf(font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 8).x, pips * 9.0) + 46.0
		draw_rect(Rect2(x, y, w, 26), Color(0.05, 0.07, 0.06, 0.82))
		draw_rect(Rect2(x, y, w, 26), Color(0.4, 1.0, 0.4, 0.6), false, 1.0)
		var pt: Variant = game.hud.portraits.get_tex(sq.uid) if game.hud.portraits != null else null
		if pt != null:
			draw_texture_rect(pt, Rect2(x + 1, y + 1, 24, 24), false)
		draw_string(font, Vector2(x + 30, y + 10), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 8)
		var swarm: bool = Data.units[sq.uid].has("kamikaze")
		if swarm and not sq.hold_fire:
			IconBar.draw_dive(self, Vector2(x + w - 8, y + 7), 13.0)
		elif not swarm and sq.hold_fire:
			IconBar.draw_hold(self, Vector2(x + w - 8, y + 7), 13.0)
		if sq.get("gun") != null:
			IconBar.draw_gun(self, Vector2(x + w - 8, y + 18), 13.0)
		elif sq.get("in_cover") == true:
			IconBar.draw_cover(self, Vector2(x + w - 8, y + 18), 13.0)
		# a pip is one man, or an equal share of the men in a large combined squad
		var share: float = sq.max_size / float(pips)
		for i in pips:
			var pr := Rect2(x + 30 + i * 9.0, y + 14, 7, 8)
			var fr := 0.0
			var esc := true
			for k in range(int(round(i * share)), int(round((i + 1) * share))):
				if k < ms.size():
					fr += ms[k].hp / ms[k].max_hp
					esc = esc and (ms[k].id == sq.escort or sq.escort == "")
			fr /= maxf(1.0, round((i + 1) * share) - round(i * share))
			if fr > 0.0:
				draw_rect(pr, Color(0.15, 0.15, 0.15))
				draw_rect(Rect2(pr.position.x, pr.position.y + 8.0 * (1.0 - fr), 7, 8.0 * fr), Color(1.0 - fr, 0.25 + fr * 0.65, 0.15) if esc else Color(0.4, 0.9, 1.0).lerp(Color(1, 0.3, 0.2), 1.0 - fr))
			else:
				draw_rect(pr, Color(0.3, 0.3, 0.3, 0.7), false, 1.0)
		# a worker at work: share of the ordered land that is done
		if game.territory != null and ms.size() == 1:
			var pg: Dictionary = game.territory.progress(ms[0])
			if not pg.is_empty():
				draw_rect(Rect2(x, y + 24, w * (pg["done"] + pg["cell_progress"]) / maxf(1.0, pg["total"]), 2), Color(1, 0.85, 0.2))
		x += w + 4.0
	if hidden > 0:
		draw_string(font, Vector2(x + 4, y + 16), "+%d" % hidden, HORIZONTAL_ALIGNMENT_LEFT, -1, 10)

## Where the player just sent units: a ring that shrinks onto the point with four arrowheads closing in,
## laid on the terrain, the same size on screen at every zoom. Green = move, yellow = attack-move.
## Runs on real time, so pause and game speed do not matter.
const MARK_TIME := 1.0

func _move_mark(c: Node) -> void:
	if c.move_mark.is_empty():
		return
	var t: float = (Time.get_ticks_msec() - int(c.move_mark["ms"])) / 1000.0 / MARK_TIME
	if t >= 1.0:
		c.move_mark = {}
		return
	var g: Vector2 = c.move_mark["g"]
	var k: float = c.cam.size / (size.y * game.map.CELL)      # cells per pixel
	var close := 1.0 - pow(1.0 - minf(1.0, t * 1.8), 3.0)
	var a := 1.0 - smoothstep(0.55, 1.0, t)
	var col := Color(1.0, 0.85, 0.15, a) if c.move_mark["attack"] else Color(0.3, 1.0, 0.35, a)
	var dark := Color(0, 0, 0, 0.55 * a)
	var r := lerpf(26.0, 9.0, close) * k
	_ring(g, r, dark, 4.5)
	_ring(g, r, col, 2.2)
	for i in 4:
		var d := Vector2.RIGHT.rotated(PI * 0.25 + i * PI * 0.5)
		var n := d.orthogonal()
		var tip := g + d * (r + 3.0 * k)
		var back := tip + d * 11.0 * k
		var pts := PackedVector2Array()
		for q in [tip, back + n * 6.0 * k, back - n * 6.0 * k]:
			pts.append(_sp(c.ground.g2s(q) + Vector3(0, 0.15, 0)))
		draw_colored_polygon(pts, col)
		pts.append(pts[0])
		draw_polyline(pts, dark, 1.0, true)
	draw_circle(_sp(c.ground.g2s(g)), 2.0, col)

const GUN_NEAR := 10.0         # cells: free guns this close to a selected squad that can man them carry a sign

## Under the cursor: the places the men would take in cover, or the arc of a gun they would man. And free guns close by.
func _cover_and_guns(c: Node) -> void:
	var col := Color(0.45, 1.0, 0.55)
	for e in c.hover_cover.get("squads", []):
		for p in e[2]:
			_ring(p["g"], 0.2, Color(0, 0, 0, 0.5), 3.5)
			_ring(p["g"], 0.2, col, 1.8)
	if not c.hover_cover.is_empty():
		_cursor_text(c.mouse, "Take cover", col)
	var gun: Variant = c.hover_gun
	if gun != null:
		_gun_arc(gun)
		_cursor_text(c.mouse, "Man the gun", Color(1.0, 0.85, 0.3))
	if game.get("guns") == null or c.below() or c.mode != "":
		return
	for e in game.guns.list:
		if is_instance_valid(e) and e.alive and e.visible and c.sel_squads().any(func(s: RefCounted) -> bool: return s.get("gun") != e and s.centre().distance_to(e.gpos) < GUN_NEAR and s.why_no_gun(e) == ""):
			var at := _roof(e) - Vector2(0, 12)
			draw_circle(at, 9.0, Color(0.05, 0.07, 0.06, 0.8))
			IconBar.draw_gun(self, at, 13.0)

## What a manual gun covers: its range to both sides of its front.
func _gun_arc(e: Node) -> void:
	var r := float(e.d["gun"]["range"])
	var up := Vector3(0, 0.2, 0)
	var pts := PackedVector2Array([_sp(game.map.g2s(e.gpos) + up)])
	for i in 25:
		pts.append(_sp(game.map.g2s(e.gpos + e.look.rotated(lerpf(-e.gun_arc, e.gun_arc, i / 24.0)) * r) + up))
	pts.append(pts[0])
	draw_polyline(pts, Color(0, 0, 0, 0.5), 3.5, true)
	draw_polyline(pts, Color(1.0, 0.85, 0.3, 0.95), 1.8, true)

## Rough position of a seismic contact: four small ticks pointing inwards, no circle.
func _ping(g: Vector2, age: float) -> void:
	var p := _sp(game.controller.ground.g2s(g))
	var col := Color(1, 0.35, 0.3, 1.0 - age / 8.0)
	var r := 7.0 + 3.0 * absf(sin(age * 3.0))
	for d in [Vector2(1, 0.5), Vector2(-1, 0.5), Vector2(1, -0.5), Vector2(-1, -0.5)]:
		draw_line(p + d * r, p + d * (r + 5.0), col, 2.0)

## A dug tunnel seen from above, as far as `vf` knows it.
func _bore(b: Dictionary, vf: String, col: Color) -> void:
	var pts: PackedVector2Array = b["pts"]
	for i in range(0, pts.size() - 1, 3):
		var k := mini(i + 2, pts.size() - 1)
		if b["live"][i] != 0 and b["live"][k] != 0 and (vf == "" or (b["found"][vf][i] != 0 and b["found"][vf][k] != 0)):
			draw_line(_sp(game.map.g2s(pts[i])), _sp(game.map.g2s(pts[k])), col, 2.0)

func _dash(cells: Array, upto: int, col: Color) -> void:
	var map: Node3D = game.controller.ground
	for i in range(0, mini(upto, cells.size()) - 1):
		if i % 2 == 0:
			draw_line(_sp(map.g2s(Vector2(cells[i]))), _sp(map.g2s(Vector2(cells[i + 1]))), col, 2.0)
