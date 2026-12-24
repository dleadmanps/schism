extends Node
## Staged fights over a barricade line (owner: structures): riflemen at the line against androids in the open, then the reverse, and both without a line.
## Numbers (headless):  tools/godot.sh res://tools/checks/barricade_fight.tscn -- --faction=unbound --noai
## Pictures:  timeout 250 godot --path . res://tools/checks/barricade_fight.tscn -- --faction=unbound --noai --pics
## Pictures go to shots/barr_<case>_<n>.png. Prints for every case: who can see and shoot whom, chance to hit each way, men left after 25 s.
const Cover = preload("res://scripts/units/cover.gd")
const ZOOM := {"close": 0, "mid": 2}
var game: Node
var map: Node3D
var pics := false
var bad := 0
var site_cost := 0.0

func _ready() -> void:
	pics = OS.get_cmdline_user_args().has("--pics")
	game = load("res://scenes/main.tscn").instantiate()
	add_child(game)
	_run()

func _frames(n: int) -> void:
	for i in n: await get_tree().process_frame

func _sim(seconds: float) -> void:
	for i in int(seconds / 0.05):
		game.sim_step(0.05)
		if pics and i % 2 == 0: await get_tree().process_frame

func check(name: String, ok: bool, info := "") -> void:
	if not ok: bad += 1
	print(("PASS  " if ok else "FAIL  ") + name + ("" if info == "" else "   [%s]" % info))

## Level, open ground without cover: line along (1, 1)... both sides stand on the axis (1, -1).
func _site() -> Vector2i:
	var best := Vector2i(32, 32)
	var bs := 1e9
	for y in range(9, map.SIZE - 9):
		for x in range(9, map.SIZE - 9):
			var c := Vector2i(x, y)
			var s: float = map.cover_near(Vector2(c), 7.0).size() * 1.0
			# must be free and bare itself: field walls, logs or a building would be measured instead of the barricade
			for dy in range(-4, 5):
				for dx in range(-1, 2):
					var n := c + Vector2i(dx, dy)
					if not map.passable("foot", n): s += 5000.0
				for x2 in [-1.6, -1.1, -0.6, 0.6]:
					var g := Vector2(c) + Vector2(x2, dy)
					if Cover.mult_at(map, g + Vector2(6, 0), g) != 1.0 or Cover.mult_at(map, g - Vector2(6, 0), g) != 1.0: s += 500.0
			for dy in range(-6, 7):
				for dx in range(-6, 7):
					var q := c + Vector2i(dx, dy)
					if not map.passable("foot", q) or map.terr(q) != "grass" or map.lvl(q) != map.lvl(c) or map.feature[map.idx(q)] != 0: s += 3.0
					if absi(dx) < 2 and map.in_bounds(q) and map.feature[map.idx(q)] != 0: s += 200.0
			for f in map.hq_cells:
				if Vector2(c).distance_to(Vector2(map.hq_cells[f])) < 15.0: s += 100.0
			if s < bs:
				bs = s; best = c
	site_cost = bs
	return best

func _clear() -> void:
	for e in game.entities.duplicate():
		if is_instance_valid(e) and e.alive and e.is_barricade: e.take_damage(1e6, null)
		elif is_instance_valid(e) and e.alive and e.get("squad") != null:
			game.fac(e.faction).units.erase(e)
			game.fac(e.faction).squads.erase(e.squad)
			game.remove_silent(e)
	map.broken.clear()

func _snap(name: String, at: Vector2, z: int) -> void:
	game.controller._zoom(z - game.controller._zoom_i)
	game.controller.center_on(at)
	await _frames(8)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(ProjectSettings.globalize_path("res://shots/barr_%s.png" % name))

func _case(tag: String, o: Vector2i, holder: String, wall: bool, seed_n: int, talk: bool) -> Array:
	seed(seed_n)
	_clear()
	await _frames(2)
	if pics: await get_tree().create_timer(14.0).timeout        # the smoke of the line just removed
	var foe: String = Data.other(holder)
	var unit := {"unbound": "ub_rifleman", "concord": "cc_android"}
	var back := Vector2(-1, 0)            # the holders stand west of a line that runs north-south, the others come from the east
	if wall:
		for i in range(-4, 5):
			game.spawn_building(game.works.barricade_of(holder), holder, o + Vector2i(0, i), true)
	map.relink_all()
	var a: Array = []
	var b: Array = []
	for i in 2:
		a.append(game.spawn_squad(unit[holder], holder, Vector2(o) + back * 3.0 + Vector2(0, i * 4 - 2)))
		b.append(game.spawn_squad(unit[foe], foe, Vector2(o) - back * 11.0 + Vector2(0, i * 4 - 2)))
	for i in 2: a[i].order_cover(Vector2(o) + back * 1.0 + Vector2(0, i * 4 - 2))
	await _sim(8.0)
	if pics and talk: await _snap(tag + "_1_ready", Vector2(o), ZOOM.close)
	for i in 2: b[i].order_move(Vector2(o) - back * 4.5 + Vector2(0, i * 4 - 2), true)
	var hold := {"n": 0, "see": 0, "shot": 0, "hit": 0.0}
	var open := {"n": 0, "see": 0, "shot": 0, "hit": 0.0}
	var shots_taken := 0
	for t in 25:
		await _sim(1.0)
		var men: Array = [[], []]
		for k in 2:
			for sq in [a, b][k]: men[k].append_array(sq.alive())
		if men[0].is_empty() or men[1].is_empty(): break
		for k in 2:
			var st: Dictionary = [hold, open][k]
			for u in men[k]:
				for e in men[1 - k]:
					if u.gpos.distance_to(e.gpos) > u.effective_range(e): continue
					st.n += 1
					st.see += int(game.visible_to(u.faction, e))
					st.shot += int(u.has_shot(e))
					st.hit += u.hit_chance(e)
		if pics and talk and t in [5, 7, 10] and shots_taken < 3:
			shots_taken += 1
			await _snap("%s_%d_fight" % [tag, shots_taken + 1], Vector2(o) - back * 2.0, ZOOM.mid if t != 7 else ZOOM.close)
	var left := [0, 0]
	for k in 2:
		for sq in [a, b][k]: left[k] += sq.alive().size()
	if talk:
		for sq in a:
			for u in sq.alive(): print("   %s at %s, %.2f from the line, hit x%.2f from the east" % [u.id, u.gpos.snappedf(0.01), absf(u.gpos.x - o.x), Cover.mult_at(map, Vector2(o) - back * 5.0, u.gpos)])
	return [left[0], left[1], hold, open]

func _run() -> void:
	await _frames(5)
	if pics:
		var w := get_window()
		w.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
		w.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
		w.content_scale_size = Vector2i(1920, 1080)
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		game.hud.visible = false
		game.controller.fake_mouse = Vector2(960, 540)
		game.controller.apply_render_scale()
	map = game.map
	game.paused = true
	_clear()
	await _frames(2)
	var o := _site()
	print("site ", o, " land ", map.biome[map.idx(o)], " cost ", site_cost)
	# the rule itself, wall at o, fire from the east
	for holder in ["unbound", "concord"]:
		_clear()
		await _frames(2)
		var bare: float = Cover.mult_at(map, Vector2(o) + Vector2(6, 0), Vector2(o) + Vector2(0.6, 0))
		check(holder + ": the ground without a barricade gives no cover", bare == 1.0, "x%.2f" % bare)
		var w: Node = game.spawn_building(game.works.barricade_of(holder), holder, o, true)
		var from := Vector2(o) + Vector2(6, 0)
		var at := func(x: float) -> float: return Cover.mult_at(map, from, Vector2(o) + Vector2(x, 0))
		check(holder + ": right at it on the far side of the fire: about half the hits", at.call(-0.6) <= 0.55, "x%.2f" % at.call(-0.6))
		check(holder + ": a cell or more behind it: nothing", at.call(-1.1) == 1.0 and at.call(-1.6) == 1.0, "x%.2f x%.2f" % [at.call(-1.1), at.call(-1.6)])
		check(holder + ": on the shooter's side: nothing", at.call(0.6) == 1.0, "x%.2f" % at.call(0.6))
		check(holder + ": blocks the way", not map.passable("foot", o))
		check(holder + ": seen and shot over from both sides", map.los(o + Vector2i(-1, 0), o + Vector2i(5, 0), map.lvl(o)) and map.los(o + Vector2i(5, 0), o + Vector2i(-1, 0), map.lvl(o)))
		w.take_damage(9999.0, null)
		await _frames(2)
		check(holder + ": can be shot down, the way is open again", map.passable("foot", o))
		check(holder + ": what is left gives no cover", at.call(-0.6) == bare, "x%.2f" % at.call(-0.6))
	var runs := 1 if pics else 6
	for holder in ["unbound", "concord"]:
		for wall in ([true] if pics else [true, false]):
			var sum := [0, 0]
			var res: Array = []
			for i in runs:
				res = await _case(holder + ("" if wall else "_open"), o, holder, wall, 100 + i, i == 0)
				sum[0] += res[0]; sum[1] += res[1]
			var f := func(d: Dictionary) -> String: return "in range %d, seen %d %%, clear shot %d %%, chance to hit %.2f" % [d.n, 100 * d.see / maxi(1, d.n), 100 * d.shot / maxi(1, d.n), d.hit / maxi(1, d.n)]
			print("%s %s: men left %.1f of the holders, %.1f of the attackers (mean of %d)" % [holder, "AT THE LINE" if wall else "without a line", float(sum[0]) / runs, float(sum[1]) / runs, runs])
			print("   holders shooting:   ", f.call(res[2]))
			print("   attackers shooting: ", f.call(res[3]))
	print("BARRICADE CHECK: %d failed" % bad)
	get_tree().quit()
