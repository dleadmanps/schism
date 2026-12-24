extends RefCounted
## Per-faction state: supply, logistics network, fog of war, ability cooldowns.

var id := ""
var game: Node
var supply := 0.0
var units: Array = []
var buildings: Array = []
var hq: Variant = null
var vis := PackedByteArray()
var explored := PackedByteArray()
var cds := {}
var ai: Variant = null
var aura_def := {}
var commanders := 0
var sensors_built := 0
var squads: Array = []
var stats := {"units_built": 0, "units_lost": 0, "posts_built": 0, "posts_lost": 0, "kills": 0, "squads_built": 0, "squads_lost": 0, "reinforcements": 0}
var economy_id := ""      # this side's farm or datacenter
var pings: Array = []     # recent seismic pings [{g, t}]

func _init(fid: String, g: Node) -> void:
	id = fid
	game = g
	supply = float(Data.rules["economy"]["start_supply"])
	var n: int = g.map.SIZE * g.map.SIZE
	vis.resize(n)
	explored.resize(n)
	vis.fill(0)
	explored.fill(0)
	for a in Data.factions[fid]["abilities"]:
		cds[a] = float(Data.abilities[a].get("unlock_time", 20.0))
	for bid in Data.buildings:
		if Data.buildings[bid] is Dictionary and Data.buildings[bid].get("economy", false) and Data.buildings[bid]["faction"] == fid:
			economy_id = bid
	aura_def = Data.buildings[Data.factions[fid]["hq"]]["aura"]

## Seconds until a superweapon is available for the first time (0 = unlocked). Its cooldown starts at
## `unlock_time`, so everything that checks `cds` already refuses it until then.
func unlock_left(a: String) -> float:
	if float(cds.get(a, 0.0)) <= 0.0:
		return 0.0
	return maxf(0.0, float(Data.abilities[a].get("unlock_time", 0.0)) - game.time)

## Why the ability must wait, for the player ("" when it does not).
func wait_text(a: String) -> String:
	var left: float = float(cds.get(a, 0.0))
	if left <= 0.0:
		return ""
	var first := unlock_left(a)
	if first > 0.0:
		var sec := int(ceil(first))
		return "%s unlocks in %d:%02d" % [Data.abilities[a]["name"], sec / 60, sec % 60]
	return "%s ready in %ds" % [Data.abilities[a]["name"], int(ceil(left))]

func queued() -> int:
	var n := 0
	for b in buildings:
		n += b.queue.size()
	return n

func queued_men() -> int:
	var n := 0
	for b in buildings:
		for q in b.queue:
			n += int(Data.units[q["id"]].get("squad_size", 1))
	return n

func is_node(b: Node) -> bool:
	return b.alive and b.build_left <= 0.0 and (b.is_hq or b.is_post or b.is_tunnel)

func _linked(a: Node, b: Node) -> bool:
	if a.is_tunnel and b.is_tunnel:
		return game.tunnels.has_edge(a, b)
	var r := float((a if a.is_tunnel else b).d.get("link_range", 5)) if (a.is_tunnel or b.is_tunnel) else maxf(float(a.d.get("link_range", 0)), float(b.d.get("link_range", 0)))
	return a.gpos.distance_to(b.gpos) <= r

## Posts must chain back to the HQ (by distance, or through a tunnel). Cut-off posts stop working.
func update_network() -> void:
	var nodes: Array = []
	for b in buildings:
		if is_node(b):
			nodes.append(b)
	var reached := {}
	if hq != null and is_instance_valid(hq) and hq.alive:
		var open: Array = [hq]
		reached[hq] = true
		while not open.is_empty():
			var cur: Node = open.pop_back()
			for o in nodes:
				if not reached.has(o) and _linked(cur, o):
					reached[o] = true
					open.append(o)
	for b in nodes:
		var was: bool = b.active
		b.active = reached.has(b)
		if was != b.active:
			b.refresh_state()
			if b.is_post:
				if b.active:
					game.event("post_online", "%s reconnected" % b.d["name"], id, b.gpos, true)
				else:
					game.event("post_cut", "%s cut off from the network" % b.d["name"], id, b.gpos)

	if hq != null and not (is_instance_valid(hq) and hq.alive):
		return      # the match is over
	# farms and datacenters run off the nearest HQ or working post
	for b in buildings:
		if b.d.get("economy", false) and b.alive and b.build_left <= 0.0:
			var on := _powered(b.gpos, float(b.d["power_range"]))
			if on != b.active:
				b.active = on
				b.refresh_state()
				game.event("economy_on" if on else "economy_cut", "%s %s" % [b.d["name"], "works again" if on else "stands idle: no HQ or working post in range"], id, b.gpos, on)

func aura_stacks(g: Vector2) -> int:
	var n := 0
	for b in buildings:
		if b.d.has("aura") and b.working() and b.gpos.distance_to(g) <= float(b.d["aura_radius"]):
			n += 1
	return mini(n, int(Data.rules["aura"]["max_stacks"]))

func near_refuel(g: Vector2) -> bool:
	for b in buildings:
		if b.d.has("refuel_radius") and b.working() and b.gpos.distance_to(g) <= float(b.d["refuel_radius"]):
			return true
	return false

func nearest_refuel(g: Vector2) -> Variant:
	var best: Variant = null
	var bd := 1e9
	for b in buildings:
		if b.d.has("refuel_radius") and b.working():
			var dd: float = b.gpos.distance_to(g)
			if dd < bd:
				bd = dd
				best = b
	return best

## Crystals do not stack with each other: the strongest one in reach applies.
func crystal_at(g: Vector2) -> Variant:
	var best: Variant = null
	var bh := 0.0
	for b in buildings:
		if b.is_crystal and b.alive and b.gpos.distance_to(g) <= float(b.d["heal_radius"]) and float(b.d["heal_per_sec"]) > bh:
			bh = float(b.d["heal_per_sec"])
			best = b
	return best

func in_link_range(c: Vector2i) -> bool:
	for b in buildings:
		if is_node(b) and b.active and b.gpos.distance_to(Vector2(c)) <= float(b.d.get("link_range", 0)):
			return true
	return false

## True where an HQ or working post can run a farm or datacenter.
func _powered(g: Vector2, r: float) -> bool:
	for b in buildings:
		if (b.is_hq or b.is_post) and b.working() and b.gpos.distance_to(g) <= r:
			return true
	return false

func income() -> float:
	var s := 0.0
	for b in buildings:
		if b.working():
			s += float(b.d.get("income", 0))
	return s * float(game.level(id)["income"])      # 1.0 unless a computer faces a human

func posts(only_working: bool = false) -> Array:
	var out: Array = []
	for b in buildings:
		if b.is_post and b.alive and (not only_working or b.working()):
			out.append(b)
	return out

func commander_near(g: Vector2) -> bool:
	var r := float(Data.abilities["commander_aura"]["radius"])
	for u in units:
		if u.d.get("commander", false) and u.alive and not u.underground and u.gpos.distance_to(g) <= r:
			return true
	return false

# ------------------------------------------------------------------ farms and datacenters
func economy(only_working: bool = false) -> Array:
	return buildings.filter(func(b: Node) -> bool: return b.alive and b.d.get("economy", false) and (not only_working or b.working()))

## Price of the next one. Economy buildings cost more for each one standing (a lost one is replaced at its old
## price), sensors for each one ever built.
func build_cost(bid: String) -> float:
	var bd: Dictionary = Data.buildings[bid]
	if bd.get("sensor", false):
		return sensor_cost()
	if bd.get("economy", false):
		return round(float(bd["cost"]) * pow(float(bd["cost_growth"]), economy().size()))
	return float(bd.get("cost", 0))

## Why an economy building cannot stand here ("" when it can). Land ownership is checked by Territory.
func economy_problem(bid: String, c: Vector2i) -> String:
	var bd: Dictionary = Data.buildings[bid]
	var map: Node3D = game.map
	if not _powered(Vector2(c), float(bd["power_range"])):
		return "Must be within %d cells of your HQ or a working post" % int(bd["power_range"])
	var r := int(bd["footprint"])
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var q := c + Vector2i(dx, dy)
			if (not map.buildable(q) and not game.forts.gives_way(id, q)) or map.feature[map.idx(q)] == map.F_TRENCH or map.feature[map.idx(q)] == map.F_FOXHOLE:
				return "Needs %d x %d cells of clear ground" % [r * 2 + 1, r * 2 + 1]
			if map.terr(q) == "road":
				return "Keep the road clear"
			if map.lvl(q) != map.lvl(c):
				return "Needs level ground"
			if explored[map.idx(q)] == 0:
				return "Unexplored ground"
	for e in game.entities:
		if e.is_building and e.alive and not e.grown:
			# one free cell between the walls, more between two of a kind
			var gap: int = r + int(e.d.get("footprint", 0)) + 1
			if maxi(absi(e.cell.x - c.x), absi(e.cell.y - c.y)) <= gap or (e.d.get("economy", false) and e.gpos.distance_to(Vector2(c)) < float(bd["min_spacing"])):
				return "Too close to another structure"
	return "" if _way_round(c, r) else "This would block the way"

## Can one still walk from any side of the footprint to any other, close by?
func _way_round(c: Vector2i, r: int) -> bool:
	var map: Node3D = game.map
	var ring: Array[Vector2i] = []
	for dy in range(-r - 1, r + 2):
		for dx in range(-r - 1, r + 2):
			var q := c + Vector2i(dx, dy)
			if maxi(absi(dx), absi(dy)) == r + 1 and map.passable("foot", q):
				ring.append(q)
	if ring.is_empty():
		return false
	var seen := {ring[0]: true}
	var open: Array[Vector2i] = [ring[0]]
	while not open.is_empty():
		var cur: Vector2i = open.pop_back()
		for o in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = cur + o
			var far := maxi(absi(n.x - c.x), absi(n.y - c.y))
			if far > r and far <= r + 4 and not seen.has(n) and map.passable("foot", n):
				seen[n] = true
				open.append(n)
	return ring.all(func(q: Vector2i) -> bool: return seen.has(q))

## Own men standing on a new building site walk off it.
func on_placed(b: Node) -> void:
	if not b.d.has("footprint"):
		return
	var r := int(b.d["footprint"])
	for u in units:
		if not u.is_air and not u.underground and maxi(absi(u.cell.x - b.cell.x), absi(u.cell.y - b.cell.y)) <= r and u.state_name == "idle":
			var out: Vector2i = game.map.nearest_passable(u.move_cls, u.cell)
			if out.x >= 0:
				u.order_move(Vector2(out))

func sensor_cost() -> float:
	var sd: Dictionary = Data.buildings["cc_seismic_sensor"]
	return round(float(sd["cost"]) * pow(float(sd["cost_growth"]), sensors_built))

func update_fog() -> void:
	vis.fill(0)
	var map: Node3D = game.map
	for u in units:
		if u.underground or not u.alive:
			continue
		var cells: PackedInt32Array = map.vis_cells(u.cell, u.sight, u.is_air)
		for i in cells:
			vis[i] = 1
	for b in buildings:
		if b.sight <= 0.0 or not b.alive:
			continue
		var cells2: PackedInt32Array = map.vis_cells(b.cell, b.sight, false)
		for i in cells2:
			vis[i] = 1
	for i in vis.size():
		if vis[i] != 0:
			explored[i] = 1

func sees_cell(c: Vector2i) -> bool:
	return vis[c.y * 64 + c.x] != 0
