extends RefCounted
## The tunnels of a match: who digs what, who is below, how one gets from level to level, what each side knows.
## The space itself (walls, paths, sight) is scripts/underground/level.gd; the picture is scripts/underground/view.gd.
## Rules and reasons: docs/TUNNELS.md.

const FxP = preload("res://scripts/core/fxp.gd")
const Level = preload("res://scripts/underground/level.gd")
const HALF := 0.62                     # half width of a corridor, map cells
const MOUTH := 1.15                    # radius of the chamber under an entrance
const ROOM := 1.5                      # radius of a widened place
const SIGHT := 9.0                     # how far lamps let a man see along a tunnel, map cells
const SPACING := 0.5                   # distance of the points along a corridor's middle line

var game: Node
var map: Node3D
var level: Node3D
var entrances: Array = []
var bores: Array = []        # what was dug: {faction, pts, r, dir: PackedVector2Array, live: PackedByteArray, found: {faction: PackedByteArray}}
var jobs: Array = []         # digs under way, see start_dig
var inside: Array = []       # everybody below, diggers too
var rubble: Array = []       # cave-ins: {g, r}
var pending_exits: Array = []
var closings: Array = []     # {ent, t}: entrances being sealed by their owner
var version := 0
var seen := {"unbound": {}, "concord": {}}      # faction -> enemies below that one of its own below sees
var _look_t := 0.0
var _slow_t := 0.0
var _push := 0.0
var _fight_said := -100.0

func _init(g: Node) -> void:
	game = g
	map = g.map
	level = Level.new()
	level.name = "Underground"
	level.setup(Data.factions.keys())
	level.speed = float(rules()["travel_speed_mult"])
	g.add_child(level)

func rules() -> Dictionary:
	return Data.rules["tunnel"]

func line(a: Vector2i, b: Vector2i) -> Array:
	var out: Array = []
	var d := b - a
	var n := maxi(absi(d.x), absi(d.y))
	if n == 0:
		return [a]
	for i in n + 1:
		out.append(Vector2i(roundi(a.x + d.x * float(i) / n), roundi(a.y + d.y * float(i) / n)))
	return out

func own_entrance_near(faction: String, g: Vector2, r: float) -> Variant:
	var best: Variant = null
	var bd := r
	for e in entrances:
		if e.alive and e.faction == faction and e.gpos.distance_to(g) <= bd:
			bd = e.gpos.distance_to(g)
			best = e
	return best

## Every entrance has a chamber under it, whoever put it there.
func add_entrance(e: Node) -> void:
	entrances.append(e)
	_chamber(e.faction, e.gpos, MOUTH)

## A finished corridor at once, for checks and scripted scenes.
func bore_now(f: String, a: Vector2, b: Vector2) -> void:
	var way := _way(a, b)
	var rec := _new_bore(f, HALF)
	_add_point(rec, way[0])
	for i in range(1, way.size()):
		level.carve(way[i - 1], way[i], HALF, f)
		_add_point(rec, way[i])

# ------------------------------------------------------------------ planning a dig
## Everything `start_dig` checks, without doing it: {err, bad_spot, kind, from, to, start, cells, cost, start_ent, diggers}.
## `below`: the player points at a place in the underground. Then the dig is a corridor that ends there ("on"), or a
## wider place when `room` is set; from the surface it ends in an exit ("exit"). `err` is "" when the dig can
## start; `bad_spot` means another end could work.
func preview_dig(faction: String, units: Array, to_cell: Vector2i, below: bool = false, room: bool = false) -> Dictionary:
	var out := {"err": "", "bad_spot": false, "kind": "room" if room else ("on" if below else "exit"), "from": to_cell, "to": to_cell,
		"start": Vector2(to_cell), "cells": [], "cost": 0.0, "start_ent": null, "diggers": []}
	var up: Array = []
	var down: Array = []
	for u in units:
		if u.alive and u.d.get("can_dig", false):
			(down if u.underground else up).append(u)
	if up.is_empty() and down.is_empty():
		out["err"] = "Only Unbound infantry can dig tunnels"
		return out
	var from_below := down.size() >= up.size()
	var lead: Node = (down if from_below else up)[0]
	out["diggers"] = down if from_below else up
	var goal := Vector2(to_cell)
	var start_ent: Variant = null
	var home := 0
	if from_below:
		home = level.space(lead.gpos)
	else:
		start_ent = own_entrance_near(faction, lead.gpos, 3.0 if not below else 1e9)
		if start_ent != null:
			home = level.space(start_ent.gpos)
		elif below:
			out["err"] = "No tunnel entrance yet: dig one from the surface first"
			return out
	out["start_ent"] = start_ent
	out["from"] = start_ent.cell if start_ent != null else lead.cell
	if from_below:
		out["from"] = map.cell_of(lead.gpos)
	var start: Vector2 = Vector2(out["from"]) if start_ent != null or not from_below else lead.gpos
	if home != 0:
		start = _nearest_point(home, faction, goal, start)
	out["start"] = start
	if out["kind"] == "exit":
		out["cost"] = float(Data.buildings["ub_tunnel_entrance"]["cost"]) * (1 if start_ent != null or from_below else 2)
	if not map.in_bounds(to_cell) or (out["kind"] == "exit" and not map.buildable(to_cell)):
		return _bad_spot(out, "Cannot open a tunnel exit there")
	if start_ent == null and not from_below and not map.buildable(out["from"]):
		out["err"] = "Cannot start a tunnel on this ground"
		return out
	if out["kind"] == "exit":
		for end in ([to_cell] if start_ent != null or from_below else [out["from"], to_cell]):
			var land: String = game.can_build_field(faction, end)
			if land != "":
				return _bad_spot(out, land)
	if room:
		var fl: Vector2i = level.nearest_passable("", level.cell_of(goal), 4)
		if home == 0 or fl.x < 0 or level.space(level.g_of(fl)) != home:
			return _bad_spot(out, "Click a place in this tunnel")
		goal = level.g_of(fl)
		out["start"] = goal
		out["cells"] = [to_cell, to_cell, to_cell, to_cell, to_cell]
		return out
	var cells := line(map.cell_of(start), to_cell)
	if cells.size() < (4 if out["kind"] == "exit" else 3):
		return _bad_spot(out, "Too short for a tunnel" if home == 0 or out["kind"] == "exit" else "Already dug")
	if cells.size() > int(rules()["max_length"]):
		return _bad_spot(out, "Too far: tunnels reach %d tiles" % int(rules()["max_length"]))
	for c in cells:
		if rules()["blocked_terrain"].has(map.terr(c)):
			return _bad_spot(out, "Cannot tunnel through the mountain")
	out["cells"] = cells
	if game.fac(faction).supply < out["cost"]:
		out["err"] = "Not enough supply (%d)" % int(out["cost"])
	return out

func _bad_spot(out: Dictionary, why: String) -> Dictionary:
	out["err"] = why
	out["bad_spot"] = true
	return out

## The dug place in space `home` that is nearest to `goal`; the usual start `from` wins when it is hardly farther.
func _nearest_point(home: int, faction: String, goal: Vector2, from: Vector2) -> Vector2:
	var best := from
	var bd := from.distance_to(goal) - 2.0
	for b in bores:
		if b["faction"] != faction:
			continue
		for i in b["pts"].size():
			if b["live"][i] != 0 and b["pts"][i].distance_to(goal) < bd and level.space(b["pts"][i]) == home:
				bd = b["pts"][i].distance_to(goal)
				best = b["pts"][i]
	return best

const SNAP := 3

## The dig the player means by pointing at `want`: beyond the longest tunnel it is the farthest end that works in
## that direction, on ground that cannot hold an exit the nearest cell within SNAP that can. On an own tunnel it is an
## extra exit (`extra` is true). Same keys as preview_dig.
func aim_dig(faction: String, units: Array, want: Vector2i, below: bool = false) -> Dictionary:
	if bore_at(Vector2(want), faction, 0.8 if below else 1.5) != null:
		var x := preview_exit(faction, want)
		return {"err": x["err"], "extra": true, "from": x["cell"], "to": x["cell"], "cells": [], "cost": float(rules()["exit_cost"])}
	var first := preview_dig(faction, units, want, below)
	first["extra"] = false
	if not first["bad_spot"]:
		return first
	var tries: Array = []
	var ray := line(map.cell_of(first["start"]), want)
	var longest := int(rules()["max_length"])
	if ray.size() > longest or not map.in_bounds(want):
		tries = ray.slice(0, longest)
		tries.reverse()
	else:
		for dy in range(-SNAP, SNAP + 1):
			for dx in range(-SNAP, SNAP + 1):
				if dx != 0 or dy != 0:
					tries.append(want + Vector2i(dx, dy))
		tries.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return (a - want).length_squared() < (b - want).length_squared())
	for c in tries:
		var p := preview_dig(faction, units, c, below)
		if not p["bad_spot"]:
			p["extra"] = false
			return p
	return first

# ------------------------------------------------------------------ digging
## Job: {faction, kind, from, to, cells, progress (0 .. cells.size() - 1), diggers, start_ent, start, head, dir, bore, below, started,
## age, revealed}. `from`: where the men go in, `start`: where the earth begins, `head`: the face now.
func start_dig(faction: String, units: Array, to_cell: Vector2i, below: bool = false, room: bool = false) -> String:
	var plan := preview_dig(faction, units, to_cell, below, room)
	if plan["err"] != "":
		return plan["err"]
	game.fac(faction).supply -= plan["cost"]
	var start: Vector2 = plan["start"]
	var goal := Vector2(to_cell)
	var job := {"faction": faction, "kind": plan["kind"], "from": plan["from"], "to": to_cell, "cells": plan["cells"], "progress": 0.0, "diggers": [],
		"start_ent": plan["start_ent"], "start": start, "head": start, "dir": (goal - start).normalized(), "way": _way(start, goal), "bore": null,
		"below": plan["diggers"][0].underground, "revealed": 0, "started": false, "age": 0.0}
	jobs.append(job)
	var men: Array = plan["diggers"].duplicate()
	men.sort_custom(func(a: Node, b: Node) -> bool: return a.gpos.distance_squared_to(start) < b.gpos.distance_squared_to(start))
	for u in men.slice(0, int(rules()["max_team"])):
		u.order_tunnel_dig(job)
	return ""

func dig_room(faction: String, units: Array, at: Vector2i) -> String:
	return start_dig(faction, units, at, true, true)

## The middle line of a corridor: men dig roughly, not ruler-straight.
func _way(a: Vector2, b: Vector2) -> PackedVector2Array:
	var n := maxi(1, ceili(a.distance_to(b) / SPACING))
	var side := (b - a).normalized().orthogonal()
	var s := a.x * 1.7 + b.y * 2.3
	var out := PackedVector2Array()
	for i in n + 1:
		var t := float(i) / n
		var d := t * a.distance_to(b)
		out.append(a.lerp(b, t) + side * (sin(d * 0.55 + s) * 0.3 + sin(d * 1.31 + s * 2.0) * 0.12) * smoothstep(0.0, 2.0, d) * smoothstep(0.0, 2.0, a.distance_to(b) - d))
	return out

func _new_bore(f: String, r: float) -> Dictionary:
	var b := {"faction": f, "pts": PackedVector2Array(), "r": r, "live": PackedByteArray(), "found": {}}
	for o in Data.factions:
		b["found"][o] = PackedByteArray()
	bores.append(b)
	return b

func _add_point(b: Dictionary, g: Vector2) -> void:
	b["pts"].append(g)
	b["live"].append(1)
	for o in b["found"]:
		b["found"][o].append(1 if o == b["faction"] else 0)
	version += 1

## A round chamber: opened at once under an entrance.
func _chamber(f: String, g: Vector2, r: float) -> void:
	level.carve(g, g, r, f)
	_add_point(_new_bore(f, r), g)

## A digger has reached the place where he goes to work. The first one opens the mouth.
func join_job(u: Node, job: Dictionary) -> void:
	if not jobs.has(job):
		u.dig_job = null
		u.order_stop()
		return
	if not job["below"] and (job["start_ent"] == null or not is_instance_valid(job["start_ent"]) or not job["start_ent"].alive):
		job["start_ent"] = game.spawn_building("ub_tunnel_entrance", job["faction"], job["from"], true)
	if not job["started"]:
		job["started"] = true
		game.event("tunnel_start", "Tunnel dig started (%d tiles)" % (job["cells"].size() - 1) if job["kind"] != "room" else "Widening the tunnel", job["faction"], Vector2(job["from"]), true)
	if not u.underground:
		if not u.ok(job["start_ent"]):      # begun from below, or the mouth is gone: no way down here
			u.dig_job = null
			u.order_stop()
			return
		FxP.fx("dig", [u.position])
		go_down(u, job["start_ent"])
	job["diggers"].append(u)

func leave_job(u: Node) -> void:
	var job: Variant = u.dig_job
	u.dig_job = null
	if job != null:
		job["diggers"].erase(u)

## Where digger u stands now: two at the face, the others go to and fro behind them with the spoil.
func work_place(job: Dictionary, u: Node) -> Vector2:
	var k: int = job["diggers"].find(u)
	var dir: Vector2 = job["dir"]
	var side := dir.orthogonal() * (0.22 if k % 2 == 0 else -0.22)
	var back := -0.35
	if job["kind"] == "room":
		var a: float = k * TAU / 4.0 + job["progress"] * 0.4
		return job["head"] + Vector2.from_angle(a) * maxf(0.3, _room_r(job) - 0.45)
	if k >= 2:
		back = 1.0 + 1.3 * (0.5 + 0.5 * sin(game.time * 0.9 + k * 2.2))
	var p: Vector2 = job["head"] - dir * back + side
	return p if level.passable("", level.cell_of(p)) else level.g_of(level.nearest_passable("", level.cell_of(job["head"] - dir * back), 6))

func _room_r(job: Dictionary) -> float:
	return lerpf(HALF, ROOM, job["progress"] / maxf(1.0, job["cells"].size() - 1.0))

func _tick_job(job: Dictionary, dt: float) -> void:
	job["age"] += dt
	var n := 0
	for u in job["diggers"].duplicate():
		if not is_instance_valid(u) or not u.alive:
			job["diggers"].erase(u)
		elif u.gpos.distance_to(job["head"]) < 2.9 and not u.ok(u._auto_target):
			n += 1
	if job["diggers"].is_empty():
		if job["started"] or job["age"] > 90.0:
			jobs.erase(job)
			version += 1
			game.event("tunnel_abandoned", "Tunnel dig abandoned", job["faction"], job["head"], true)
		return
	if n == 0:
		return
	var sp := float(rules()["dig_speed"]) * pow(float(mini(n, int(rules()["max_team"]))), float(rules()["team_exponent"]))
	var whole: float = job["cells"].size() - 1.0
	var was: float = job["progress"]
	job["progress"] = minf(was + sp * dt, whole)
	if job["kind"] == "room":
		if int(job["progress"] * 3.0) != int(was * 3.0) or job["progress"] >= whole:
			level.carve(job["head"], job["head"], _room_r(job), job["faction"])
			_dust(job)
		if job["progress"] >= whole:
			_add_point(_new_bore(job["faction"], ROOM), job["head"])
			_end_job(job)
			game.event("tunnel_room", "Tunnel widened", job["faction"], job["head"], true)
		return
	var way: PackedVector2Array = job["way"]
	if job["bore"] == null:
		job["bore"] = _new_bore(job["faction"], HALF)
		_add_point(job["bore"], way[0])
	var done: int = job["bore"]["pts"].size() - 1
	var at: float = job["progress"] / whole * (way.size() - 1)
	var i := mini(int(at), way.size() - 2)
	job["dir"] = (way[i + 1] - way[i]).normalized()
	job["head"] = way[i].lerp(way[i + 1], at - i)
	# the face is cut half a step ahead of the points that count as dug
	while done < way.size() - 1 and at >= done + 0.5:
		level.carve(way[done], way[done + 1], HALF, job["faction"])
		done += 1
		_add_point(job["bore"], way[done])
		_dust(job)
	if job["progress"] >= whole:
		_finish(job)

func _dust(job: Dictionary) -> void:
	if game.visuals and game.xray != null and game.xray.active and game.xray.shows_place(job["head"]):
		FxP.fx("dig", [level.g2s(job["head"]) + Vector3(0, 0.4, 0)])

func _end_job(job: Dictionary) -> void:
	jobs.erase(job)
	version += 1
	for u in job["diggers"]:
		if is_instance_valid(u) and u.alive:
			u.dig_job = null
			u.anchor = u.gpos
			u._go("idle")

func _finish(job: Dictionary) -> void:
	_end_job(job)
	if job["kind"] == "on":
		level.carve(job["head"], job["head"], HALF + 0.25, job["faction"])
		game.event("tunnel_dug", "The new tunnel is dug", job["faction"], job["head"], true)
		return
	var exit: Node = game.spawn_building("ub_tunnel_entrance", job["faction"], job["to"], true)
	var st: Variant = job["start_ent"]
	if st == null or not is_instance_valid(st) or not st.alive:
		st = _next_open(exit)
	FxP.fx("tunnel_emerge", [exit.position])
	exit.set_anim("open")
	game.event("tunnel_done", "Tunnel complete: exit opened", job["faction"], exit.gpos, true)
	if not job["below"]:
		for u in job["diggers"]:
			if is_instance_valid(u) and u.alive:
				go_up(u, exit)
				u.anchor = u.gpos
		_follow(job, st, exit)
	if job["revealed"] > 0:
		detect_entrance(exit)
	game.fac(job["faction"]).update_network()
	if game.fac(job["faction"]).ai != null:
		game.fac(job["faction"]).ai.on_tunnel_done(st, exit)

## Only a few men dig; the rest of a player's squad comes through the finished tunnel after them. (The AI gives its
## own orders in on_tunnel_done.)
func _follow(job: Dictionary, st: Variant, exit: Node) -> void:
	if game.fac(job["faction"]).ai != null or st == null or not is_instance_valid(st) or not st.alive:
		return
	var squads: Array = []
	for u in job["diggers"]:
		if is_instance_valid(u) and u.alive and u.squad != null and not squads.has(u.squad):
			squads.append(u.squad)
	for sq in squads:
		for m in sq.alive():
			if not job["diggers"].has(m) and (m.state_name == "idle" or m.state_name == "move"):
				m.order_tunnel(st, exit)

# ------------------------------------------------------------------ extra exits
## The point of an own tunnel within `reach` of g, not right beside an entrance: {bore, i}, or null.
func bore_at(g: Vector2, faction: String, reach: float) -> Variant:
	var best: Variant = null
	var bd := reach
	for b in bores:
		if b["faction"] != faction:
			continue
		for i in b["pts"].size():
			var dd: float = b["pts"][i].distance_to(g) - maxf(0.0, b["r"] - HALF)
			if b["live"][i] != 0 and dd <= bd:
				bd = dd
				best = {"bore": b, "i": i}
	if best == null:
		return null
	var p: Vector2 = best["bore"]["pts"][best["i"]]
	for e in entrances:
		if e.alive and e.gpos.distance_to(p) < 1.9:
			return null
	return best

## What `open_exit` checks: {err, cell}.
func preview_exit(faction: String, c: Vector2i) -> Dictionary:
	var hit: Variant = bore_at(Vector2(c), faction, 1.5)
	if hit == null:
		return {"err": "No tunnel beneath", "cell": c}
	var ec: Vector2i = map.cell_of(hit["bore"]["pts"][hit["i"]])
	var err: String = "Cannot open an exit on this ground" if not map.buildable(ec) else game.can_build_field(faction, ec)
	if err == "" and game.fac(faction).supply < float(rules()["exit_cost"]):
		err = "Not enough supply"
	return {"err": err, "cell": ec}

func open_exit(faction: String, c: Vector2i) -> String:
	var plan := preview_exit(faction, c)
	if plan["err"] != "":
		return plan["err"]
	game.fac(faction).supply -= float(rules()["exit_cost"])
	pending_exits.append({"cell": plan["cell"], "t": float(rules()["exit_time"]), "faction": faction})
	FxP.fx("dig", [map.g2s(Vector2(plan["cell"]))])
	return ""

func _open_exit_now(pe: Dictionary) -> void:
	var c: Vector2i = pe["cell"]
	if not map.buildable(c) or level.space(Vector2(c)) == 0:
		return
	var ent: Node = game.spawn_building("ub_tunnel_entrance", pe["faction"], c, true)
	FxP.fx("tunnel_emerge", [ent.position])
	game.event("tunnel_exit", "New tunnel exit opened", pe["faction"], ent.gpos, true)
	game.fac(pe["faction"]).update_network()

# ------------------------------------------------------------------ closing
const CLOSE_TIME := 3.0

## The owner seals an entrance for good. "" or the reason it cannot be done now.
func close_entrance(faction: String, ent: Node) -> String:
	if not ent.is_tunnel or ent.faction != faction or not ent.alive:
		return "Not your entrance"
	if is_closing(ent):
		return "Already being closed"
	for job in jobs:
		if job["start_ent"] == ent or (job["start_ent"] == null and not job["below"] and job["from"] == ent.cell):
			return "A tunnel is being dug from here"
	closings.append({"ent": ent, "t": CLOSE_TIME})
	game.event("tunnel_closing", "Closing the tunnel entrance", faction, ent.gpos, true)
	return ""

## Tunnels, digs and entrances this side knows about ("" = all).
func known(f: String) -> Array:
	return (bores.filter(func(b: Dictionary) -> bool: return f == "" or b["found"][f].has(1))
		+ jobs.filter(func(j: Dictionary) -> bool: return f == "" or j["faction"] == f or j["revealed"] > 0)
		+ entrances.filter(func(e: Node) -> bool: return f == "" or e.faction == f or e.seen_by.get(f, false)))

func is_closing(ent: Node) -> bool:
	return closings.any(func(cl: Dictionary) -> bool: return cl["ent"] == ent)

## People on their way out here still get out. When it is the only way out, everybody of the owner leaves first.
func _tick_closing(cl: Dictionary) -> void:
	var ent: Variant = cl["ent"]
	if not is_instance_valid(ent) or not ent.alive:
		closings.erase(cl)
		return
	var last: bool = _next_open(ent) == null
	var here: int = level.space(ent.gpos)
	var busy := false
	for u in inside:
		if not u.alive:
			continue
		if not u.route.is_empty() and u.route[0] == ent:
			busy = true
		elif last and u.faction == ent.faction and level.space(u.gpos) == here:
			u.order_leave(ent)
			busy = true
	if not busy and cl["t"] <= 0.0:
		closings.erase(cl)
		ent.die("closed")

func _next_open(ent: Node) -> Variant:
	var best: Variant = null
	var bd := 1e9
	for e in component(ent):
		if e != ent and not is_closing(e) and e.gpos.distance_to(ent.gpos) < bd:
			bd = e.gpos.distance_to(ent.gpos)
			best = e
	return best

# ------------------------------------------------------------------ which entrances belong together
func has_edge(a: Node, b: Node) -> bool:
	return a != b and level.space(a.gpos) == level.space(b.gpos)

## All entrances one can walk to below from `ent`, itself included.
func component(ent: Node) -> Array:
	var s: int = level.space(ent.gpos)
	return entrances.filter(func(e: Node) -> bool: return e == ent or (e.alive and level.space(e.gpos) == s))

func nearest_entrance(g: Vector2, in_component_of: Node) -> Variant:
	var best: Variant = null
	var bd := 1e9
	for e in component(in_component_of):
		var dd: float = e.gpos.distance_to(g)
		if dd < bd:
			bd = dd
			best = e
	return best

## The entrance at the far end of the network from `a`, or null when `a` is alone.
func far_end(a: Node) -> Variant:
	var best: Variant = null
	var bd := 0.0
	for e in component(a):
		if e == a or is_closing(e):
			continue
		var l := 0.0
		var p: Vector2 = a.gpos
		for q in level.find_path("", level.cell_of(a.gpos), level.cell_of(e.gpos)):
			l += p.distance_to(q)
			p = q
		if l > bd:
			bd = l
			best = e
	return best

func usable(e: Node, f: String) -> bool:
	return e.alive and not is_closing(e) and (e.faction == f or e.seen_by.get(f, false))

# ------------------------------------------------------------------ from level to level
## Entrances a unit has to pass to get to `g` on the level `below`: [] when there is no way (or none is needed).
func route_to(u: Node, g: Vector2, below: bool) -> Array:
	var f: String = u.faction
	var here: int = level.space(u.gpos) if u.underground else 0
	var there: int = level.space(g) if below else 0
	if below and u.underground and here == there:
		return []
	var a: Variant = null
	var b: Variant = null
	var slow: float = 1.0 / level.speed
	if u.underground:
		a = _best_mouth(f, here, func(e: Node) -> float: return e.gpos.distance_to(u.gpos) * slow + e.gpos.distance_to(g))
		if a == null:
			return []
	if below:
		var from: Vector2 = a.gpos if a != null else u.gpos
		b = _best_mouth(f, there, func(e: Node) -> float: return e.gpos.distance_to(from) + e.gpos.distance_to(g) * slow)
		if b == null:
			return []
	return [a, b].filter(func(e: Variant) -> bool: return e != null)

func _best_mouth(f: String, s: int, cost: Callable) -> Variant:
	var best: Variant = null
	var bd := 1e9
	for e in entrances:
		if usable(e, f) and s != 0 and level.space(e.gpos) == s:
			var c: float = cost.call(e)
			if c < bd:
				bd = c
				best = e
	return best

func nearest_way_out(u: Node) -> Variant:
	return _best_mouth(u.faction, level.space(u.gpos), func(e: Node) -> float: return e.gpos.distance_to(u.gpos)) if u.underground else null

func go_down(u: Node, ent: Node) -> void:
	u.underground = true
	u.map = level
	# no room for a mortar down here, and unarmed men have their spades
	if not u.d.get("worker", false) and (u.weapon == null or u.weapon.has("min_range")):
		u.weapon = {"kind": "melee", "range": 1.1, "pierce": 0.0}.merged(rules()["melee"])
	u.gpos = _free_spot(ent.gpos)
	u.path.clear()
	u.shifting = false
	u.sync_pos()
	if not inside.has(u):
		inside.append(u)
	ent.set_anim("open")
	detect_entrance(ent)
	game.stat("tunnel_trips")
	game.stat("below_" + u.faction)
	game._show(u)
	if u.faction != ent.faction:
		ent.seen_by[u.faction] = true
		game.event("tunnel_enemy_use", "%s enters an enemy tunnel" % u.d["name"], u.faction, ent.gpos)

func _free_spot(g: Vector2) -> Vector2:
	for i in 6:
		var p := g + Vector2.from_angle(randf() * TAU) * randf_range(0.15, 0.75)
		if level.passable("", level.cell_of(p)):
			return p
	return g

func go_up(u: Node, ent: Node) -> void:
	u.underground = false
	u.map = map
	u.weapon = u.d.get("weapon", null)
	inside.erase(u)
	for f in seen:
		seen[f].erase(u)
	u.gpos = ent.gpos
	for i in 6:
		var p: Vector2 = ent.gpos + Vector2(randf_range(-0.8, 0.8), randf_range(-0.8, 0.8))
		if map.passable(u.move_cls, map.cell_of(p)):
			u.gpos = p
			break
	u.path.clear()
	u.shifting = false
	u.sync_pos()
	ent.set_anim("open")
	ent.seen_by[u.faction] = true
	detect_entrance(ent)
	FxP.fx("tunnel_emerge", [u.position])
	game._show(u)

func forget(u: Node) -> void:
	if u.underground:
		game.stat("died_below_" + u.faction)
	inside.erase(u)
	for f in seen:
		seen[f].erase(u)
	if u.get("dig_job") != null:
		leave_job(u)

## People of this side in the tunnel of entrance `ent` who are free to go.
func waiting_at(ent: Node, faction: String) -> Array:
	var s: int = level.space(ent.gpos)
	return inside.filter(func(u: Node) -> bool: return u.alive and u.faction == faction and u.dig_job == null and level.space(u.gpos) == s)

func on_entrance_destroyed(ent: Node, closed: bool = false) -> void:
	entrances.erase(ent)
	version += 1
	if closed:
		game.event("tunnel_closed", "Tunnel entrance closed", ent.faction, ent.gpos, true)
	else:
		game.event("tunnel_collapsed", "Tunnel entrance collapsed", ent.faction, ent.gpos)
	FxP.fx("cave_in", [ent.position])

## Heavy strike on the surface: the tunnel under it fills with rubble; anyone inside near it dies.
func cave_in(g: Vector2, radius: float) -> void:
	var hit: bool = level.fill(g, radius)
	var dead := 0
	for u in inside.duplicate():
		if u.alive and u.gpos.distance_to(g) <= radius + (1.0 if hit else 0.0) and hit:
			u.die("cave_in")
			dead += 1
	if not hit:
		return
	rubble.append({"g": g, "r": radius})
	if game.visuals and is_instance_valid(World.stains):
		World.stains.erase(level.g2s(g), radius * Level.CELL)
	for b in bores:
		for i in b["pts"].size():
			if b["pts"][i].distance_to(g) < radius:
				b["live"][i] = 0
	for job in jobs.duplicate():
		if job["started"] and job["head"].distance_to(g) <= radius + 1.0:
			_end_job(job)
	version += 1
	FxP.fx("cave_in", [map.g2s(g)])
	game.event("cave_in", "Tunnel caved in under the strike (%d killed inside)" % dead, "", g)
	for f in game.factions:
		game.factions[f].update_network()

# ------------------------------------------------------------------ every step
func tick(dt: float) -> void:
	for job in jobs.duplicate():
		_tick_job(job, dt)
	for cl in closings.duplicate():
		cl["t"] -= dt
		_tick_closing(cl)
	for pe in pending_exits.duplicate():
		pe["t"] -= dt
		if pe["t"] <= 0.0:
			pending_exits.erase(pe)
			_open_exit_now(pe)
	if inside.is_empty():
		return
	_push += dt
	if _push >= 0.09:
		_separate(_push)
		_push = 0.0
	_look_t -= dt
	if _look_t <= 0.0:
		_look_t = 0.25
		_look()
	_slow_t -= dt
	if _slow_t <= 0.0:
		_slow_t = 1.0
		_care()

## Bodies keep apart and out of the walls.
func _separate(dt: float) -> void:
	var sp: Dictionary = Data.rules["separation"]
	var k := minf(1.0, float(sp["stiffness"]) * dt)
	var cap := float(sp["max_speed"]) * dt
	var n := inside.size()
	var at := PackedVector2Array()
	var push := PackedVector2Array()
	push.resize(n)
	for u in inside:
		at.append(u.gpos)
	for i in n:
		var p := at[i]
		for j in range(i + 1, n):
			var dx := at[j].x - p.x
			if dx > 0.9 or dx < -0.9:
				continue
			var dy := at[j].y - p.y
			if dy > 0.9 or dy < -0.9:
				continue
			var rr: float = inside[i].rad + inside[j].rad
			var dl := sqrt(dx * dx + dy * dy)
			if dl >= rr:
				continue
			var away := Vector2(dx, dy) / dl if dl > 0.001 else Vector2.RIGHT.rotated(j * 2.399)
			push[i] -= away * (rr - dl) * 0.5
			push[j] += away * (rr - dl) * 0.5
	for i in n:
		if push[i] == Vector2.ZERO:
			continue
		var v := (push[i] * k).limit_length(cap)
		var u: Node = inside[i]
		for ng in [u.gpos + v, u.gpos + Vector2(v.x, 0), u.gpos + Vector2(0, v.y)]:
			if level.passable("", level.cell_of(ng)):
				u.gpos = ng
				u.sync_pos()
				break

## Who sees whom, and what they learn of the tunnel by walking through it.
func _look() -> void:
	var sides := {}
	for u in inside:
		if not sides.has(u.faction):
			sides[u.faction] = []
		sides[u.faction].append(u)
		var ahead: Vector2 = u.gpos + u.facing * 1.2
		if not level.knows(u.faction, u.gpos) or (level.open_at(ahead) and not level.knows(u.faction, ahead)):
			level.reveal(u.faction, u.gpos + u.facing * 0.8, 2.6)
			_walked(u.faction, u.gpos + u.facing * 0.8, 2.0)
	for f in seen:
		var was: Dictionary = seen[f]
		if sides.size() < 2 or not sides.has(f):
			if not was.is_empty():
				seen[f] = {}
			continue
		var now := {}
		var r2 := SIGHT * SIGHT
		for t in sides[Data.other(f)]:
			for u in sides[f]:
				if u.gpos.distance_squared_to(t.gpos) <= r2 and level.los(u.cell, t.cell):
					now[t] = true
					break
			if now.has(t) and game.time - t.last_combat < 0.4 and game.time - _fight_said > 12.0:
				_fight_said = game.time
				game.event("tunnel_fight", "Fighting underground", f, t.gpos)
		seen[f] = now

func _walked(f: String, g: Vector2, r: float) -> void:
	for b in bores:
		if b["faction"] != f:
			for i in b["pts"].size():
				if b["found"][f][i] == 0 and b["pts"][i].distance_to(g) <= r:
					b["found"][f][i] = 1
					version += 1

## Once a second: people who were sealed in, pushed off their place or (the computer's) left behind.
func _care() -> void:
	for u in inside.duplicate():
		if not u.alive or u.dig_job != null:
			continue
		if not level.passable("", level.cell_of(u.gpos)):
			u.gpos = level.g_of(level.nearest_passable("", level.cell_of(u.gpos)))
			u.sync_pos()
		if u.state_name == "idle" and not u.shifting and u.gpos.distance_to(u.anchor) > 0.9 and level.space(u.anchor) == level.space(u.gpos) and level.open_at(u.anchor):
			u.shift_to(u.anchor)
		var ai: bool = game.fac(u.faction).ai != null
		var out: Variant = nearest_way_out(u)
		if out != null:
			u.sealed_t = 0.0
			if ai and u.state_name == "idle" and u.idle_time > 4.0:
				u.order_leave(out)
			continue
		if u.sealed_t == 0.0:
			game.event("sealed_in", "%s: sealed in, no way out" % u.d["name"], u.faction, u.gpos, not u.d.get("can_dig", false))
		u.sealed_t += 1.0
		var diggers: Array = inside.filter(func(m: Node) -> bool: return m.alive and m.faction == u.faction and m.d.get("can_dig", false) and level.space(m.gpos) == level.space(u.gpos))
		if diggers.is_empty():
			if u.sealed_t > 45.0:
				game.event("buried", "%s buried alive in a sealed tunnel" % u.d["name"], u.faction, u.gpos)
				u.die("buried")
		elif ai and u.sealed_t > 8.0 and pending_exits.is_empty():
			var c: Vector2i = map.cell_of(u.gpos)
			for q in [c, c + Vector2i(1, 0), c + Vector2i(-1, 0), c + Vector2i(0, 1), c + Vector2i(0, -1)]:
				if map.buildable(q) and level.space(Vector2(q)) == level.space(u.gpos):
					pending_exits.append({"cell": q, "t": 6.0, "faction": u.faction})      # with bare hands, on any land
					break

## A place around `g` for every man of `ms`, in the shape Squad.order_move wants. The nearest man gets the place nearest to g.
func spots(g: Vector2, ms: Array, body: float) -> Array:
	var order := range(ms.size())
	order.sort_custom(func(a: int, b: int) -> bool: return ms[a].gpos.distance_squared_to(g) < ms[b].gpos.distance_squared_to(g))
	var other: Array = inside.filter(func(u: Node) -> bool: return not ms.has(u) and u.state_name == "idle" and u.gpos.distance_to(g) < 5.0).map(func(u: Node) -> Vector2: return u.gpos)
	var at: Array = level.places(g, ms.size(), body * 2.0 + 0.1, other)
	var out: Array = []
	out.resize(ms.size())
	for k in order.size():
		out[order[k]] = {"g": at[k] if k < at.size() else g, "look": null, "low": false}
	return out

# ------------------------------------------------------------------ fighting
func visible_below(f: String, t: Node) -> bool:
	return t.faction == f or seen[f].has(t)

## Somebody of this side has the floor at `g` in sight ("" sees everything). For marks that appear once they are seen.
func sees_floor(f: String, g: Vector2) -> bool:
	if f == "":
		return true
	var c: Vector2i = level.cell_of(g)
	return inside.any(func(u: Node) -> bool: return u.faction == f and u.gpos.distance_squared_to(g) <= SIGHT * SIGHT and level.los(u.cell, c))

## Enemies in the tunnels that side `f` can answer: seen by its own men below, or heard within 5 cells of one of its entrances.
func intruders(f: String) -> Array:
	return inside.filter(func(u: Node) -> bool: return u.alive and u.faction != f and (seen[f].has(u) or own_entrance_near(f, u.gpos, 5.0) != null))

## Two comrades in the line of fire leave no lane for a shot.
func lane_blocked(u: Node, t: Node) -> bool:
	var a: Vector2 = u.gpos
	var d: Vector2 = t.gpos - a
	var l := d.length()
	if l < 0.8:
		return false
	d /= l
	var n := 0
	for m in inside:
		if m == u or m.faction != u.faction:
			continue
		var v: Vector2 = m.gpos - a
		var along := v.dot(d)
		if along > 0.3 and along < l and absf(v.x * d.y - v.y * d.x) < 0.17:
			n += 1
			if n >= int(rules()["fight_front"]):
				return true
	return false

## Somebody he shoots at stands in his way: he stops and fights instead of walking through.
func held_up(u: Node) -> bool:
	var t: Variant = u._auto_target
	if not u.ok(t) or not t.underground or u.path.is_empty() or not seen[u.faction].has(t):
		return false
	return (u.path[0] - u.gpos).dot(t.gpos - u.gpos) > 0.0 and u.has_shot(t)

# ------------------------------------------------------------------ seismic sensors
func detect_entrance(ent: Node) -> void:
	for f in game.factions:
		if f == ent.faction or ent.seen_by.get(f, false):
			continue
		for b in game.factions[f].buildings:
			if b.is_sensor and b.working() and b.gpos.distance_to(ent.gpos) <= float(b.d["detect_radius"]):
				ent.seen_by[f] = true
				game.event("entrance_detected", "Seismic sensor pinpoints a tunnel entrance", f, ent.gpos)
				break

## A sensor that feels digging or steps in space `s` marks what lies of that tunnel inside its own range, never more.
func _find(sensor: Node, s: int) -> void:
	var r := float(sensor.d["detect_radius"])
	var f: String = sensor.faction
	for b in bores:
		var fd: PackedByteArray = b["found"][f]
		var new := false
		for i in b["pts"].size():
			var p: Vector2 = b["pts"][i]
			if fd[i] == 0 and b["live"][i] != 0 and p.distance_to(sensor.gpos) <= r and level.space(p) == s:
				fd[i] = 1
				new = true
				level.reveal(f, p, b["r"] + 0.6, sensor.gpos, r)
		if new:
			b["found"][f] = fd
			version += 1

func sensor_scan(s: Node) -> void:
	var r := float(s.d["detect_radius"])
	var det: Variant = null
	var what := ""
	for job in jobs:
		if not job["started"] or job["faction"] == s.faction or job["head"].distance_to(s.gpos) > r + 1.0:
			continue
		_find(s, level.space(job["head"] - job["dir"] * 0.5))      # also just after it has left the range
		if job["head"].distance_to(s.gpos) <= r:
			job["revealed"] = int(job["progress"]) + 1
			det = job["head"]
			what = "digging"
	var felt := {}
	for u in inside:
		if u.faction != s.faction and u.moving and u.dig_job == null and u.gpos.distance_to(s.gpos) <= r:
			det = u.gpos
			what = "movement"
			felt[level.space(u.gpos)] = true
	for k in felt:
		_find(s, k)
	if det == null:
		return
	var fs: RefCounted = game.fac(s.faction)
	fs.pings.append({"g": det, "t": game.time, "what": what})
	if fs.pings.size() > 12:
		fs.pings.pop_front()
	if s.ping_t <= 0.0:
		s.ping_t = float(s.d["ping_interval"])
		s._anim = ""
		s.set_anim("ping")
		var to: Vector3 = map.g2s(det)
		FxP.fx("seismic_ping", [s.position, to])
		game.event("sensor_ping", "Seismic sensor: %s underground to the %s" % [what, compass(det - s.gpos)], s.faction, det)

func compass(v: Vector2) -> String:
	# grid delta -> direction as seen on screen (+x = lower right, +y = lower left)
	var sv := Vector2(v.x - v.y, v.x + v.y)
	var names := ["east", "south-east", "south", "south-west", "west", "north-west", "north", "north-east"]
	return names[posmod(roundi(sv.angle() / (TAU / 8.0)), 8)]
