extends Node
## Scripted mechanics probe (tools/godot.sh -- --probe): forces the rarer mechanics and prints PASS/FAIL.

var game: Node
var fails := 0

func run(sec: float) -> void:
	var n := int(sec / 0.05)
	for i in n:
		game.sim_step(0.05)

func check(name_: String, okv: bool, extra: String = "") -> void:
	if not okv:
		fails += 1
	print("%s  %s  %s" % ["PASS" if okv else "FAIL", name_, extra])

func _ready() -> void:
	await get_tree().process_frame
	var map: Node3D = game.map
	var ub: RefCounted = game.fac("unbound")
	var cc: RefCounted = game.fac("concord")
	ub.supply = 5000
	cc.supply = 5000
	var hq: Vector2 = ub.hq.gpos
	ub.explored.fill(1)
	ub.hq.weapon = null
	# --- superweapons are locked at the start
	cc.vis.fill(1)
	var o1: String = game.cast_orbital("concord", Vector2(30, 30))
	var n1: String = game.cast_napalm("unbound", Vector2(30, 30))
	check("superweapons refused at the start", o1 != "" and n1 != "" and cc.unlock_left("orbital") > 400.0 and ub.wait_text("napalm").contains("unlocks in 8:00"), "%s | %s" % [o1, ub.wait_text("napalm")])
	# --- post chain and cut-off
	var a_c: Vector2i = map.nearest_passable("foot", Vector2i(18, 50))
	check("post placed in range", game.place("unbound", "ub_post", Vector2i(14, 49) + Vector2i(1, 1)) == "")
	check("post refused out of range", game.place("unbound", "ub_post", Vector2i(40, 40)) != "")
	run(12)
	var p1: Node = ub.posts()[0]
	var far: Vector2i = Vector2i(24, 41)
	check("second post chained", game.place("unbound", "ub_post", far) == "", game.can_place("unbound", "ub_post", far))
	run(12)
	check("two posts working", ub.posts(true).size() == 2)
	var r1: Node = game.spawn_unit("ub_rifleman", "unbound", Vector2(far) + Vector2(1, 1))
	run(1)
	check("aura stacks on unit near post", r1.aura_stacks >= 1, str(r1.aura_stacks))
	p1.take_damage(99999, null, {})
	check("far post cut off when the link dies", ub.posts(true).size() == 0 and ub.posts().size() == 1)
	# --- tunnel reconnects it
	var d1: Node = game.spawn_unit("ub_rifleman", "unbound", hq + Vector2(2, -2))
	var d2: Node = game.spawn_unit("ub_rifleman", "unbound", hq + Vector2(2, -1))
	var sensor: Node = game.spawn_building("cc_seismic_sensor", "concord", Vector2i(17, 47), true)
	sensor.d = sensor.d.duplicate()
	sensor.d["detect_radius"] = 5.0
	var exit_c: Vector2i = far + Vector2i(-2, 2)
	var err: String = game.tunnels.start_dig("unbound", [d1, d2], exit_c)
	check("tunnel dig accepted", err == "", err)
	run(80)
	check("tunnel finished", game.stats.get("tunnel_done", 0) == 1, "%d points" % game.tunnels.bores.size())
	check("sensor pinged the dig", game.stats.get("sensor_ping", 0) >= 1)
	var n_in := 0
	var n_all := 0
	var right := true
	for b in game.tunnels.bores:
		for i in b["pts"].size():
			var near_: bool = b["pts"][i].distance_to(sensor.gpos) <= 5.0
			n_all += 1
			n_in += int(near_)
			right = right and (b["found"]["concord"][i] != 0) == near_ and (near_ or not game.tunnels.level.knows("concord", b["pts"][i]) or b["pts"][i].distance_to(sensor.gpos) < 5.1)
	check("the sensor shows only the tunnel in its range", right and n_in > 2 and n_in < n_all, "%d of %d points" % [n_in, n_all])
	check("post reconnected through the tunnel", ub.posts(true).size() == 1)
	check("sensor cost escalates", cc.sensor_cost() > float(Data.buildings["cc_seismic_sensor"]["cost"]), str(cc.sensor_cost()))
	# --- travel
	var ents: Array = game.tunnels.entrances.duplicate()
	check("two entrances", ents.size() == 2)
	if ents.size() == 2:
		var near: Node = ents[0] if ents[0].gpos.distance_to(hq) < ents[1].gpos.distance_to(hq) else ents[1]
		var other: Node = ents[1] if near == ents[0] else ents[0]
		var t1: Node = game.spawn_unit("ub_rifleman", "unbound", near.gpos + Vector2(1, 1))
		t1.order_tunnel(near, other)
		run(4)
		check("unit hidden underground", t1.underground and not game.visible_to("concord", t1))
		run(40)
		check("unit emerged at the far exit", not t1.underground and t1.gpos.distance_to(other.gpos) < 2.0, str(t1.gpos))
		# enemy uses a discovered entrance
		var sen: Node = game.spawn_unit("cc_sentinel", "concord", near.gpos + Vector2(5, 2))
		sen.weapon = null
		var kz: Node = game.spawn_unit("cc_kamikaze", "concord", other.gpos)
		kz.order_tunnel(other, near)
		check("air units cannot enter tunnels", kz.state_name != "tunnel")
		kz.fuel = 0.01
		var cmd: Node = game.spawn_unit("cc_commander", "concord", other.gpos + Vector2(1, 0))
		other.seen_by["concord"] = true
		cmd.order_tunnel(other, near)
		run(45)
		check("enemy ran the tunnel the other way", game.stats.get("tunnel_enemy_use", 0) >= 1 and cmd.gpos.distance_to(near.gpos) < 2.5, str(cmd.gpos))
		# curse on the commander, nothing on a machine
		var hx: Node = game.spawn_unit("ub_hexer", "unbound", near.gpos + Vector2(4, 0))
		cmd.weapon = null
		run(1)
		check("curse refuses machines", hx.cast_curse(sen) != "")
		var hp0: float = cmd.hp
		hx.ability_cd["curse"] = 0.0
		var ce: String = hx.cast_curse(cmd) if cmd.curse_t <= 0.0 else ""
		run(6)
		check("curse hurts the commander through armour", not cmd.alive or cmd.hp < hp0 - 30.0, ce)
		if is_instance_valid(cmd) and cmd.alive:
			cmd.take_damage(9999, null, {})
		check("machines near the dead commander are disrupted", sen.disrupt_t > 0.0 and sen.acc_mult() < 0.75, str(sen.acc_mult()))
		# cave-in
		var t2: Node = game.spawn_unit("ub_rifleman", "unbound", near.gpos + Vector2(1, 1))
		t2.order_tunnel(near, other)
		run(8)
		var mid: Vector2 = t2.gpos
		cc.cds["orbital"] = 0.0
		cc.vis[map.idx(map.cell_of(mid))] = 1
		var oe: String = game.cast_orbital("concord", mid)
		for i in 60:
			game.sim_step(0.05)
		check("orbital strike caves the tunnel in and kills the unit inside", oe == "" and game.stats.get("cave_in", 0) >= 1 and not is_instance_valid(t2) or (is_instance_valid(t2) and not t2.alive), oe)
	_tunnel_fight()
	# --- height and cover
	var hi := Vector2i(-1, -1)
	var lo := Vector2i(-1, -1)
	for y in range(20, 60):
		for x in range(2, 30):
			var c := Vector2i(x, y)
			if map.lvl(c) == 2 and map.passable("foot", c) and hi.x < 0:
				for dd in [Vector2i(3, 0), Vector2i(0, 3), Vector2i(-3, 0), Vector2i(0, -3), Vector2i(4, 0), Vector2i(0, 4)]:
					var c2: Vector2i = c + dd
					if map.in_bounds(c2) and map.lvl(c2) == 0 and map.passable("foot", c2) and map.terr(c2) != "forest" and map.feature[map.idx(c2)] == 0 and map.cover_near(Vector2(c2), 0.9).is_empty():
						hi = c
						lo = c2
	if hi.x >= 0:
		var up: Node = game.spawn_unit("ub_rifleman", "unbound", Vector2(hi))
		var dn: Node = game.spawn_unit("cc_commander", "concord", Vector2(lo))
		run(0.6)
		var down_acc: float = up.hit_chance(dn)
		var up_acc: float = dn.hit_chance(up)
		check("downhill bonus / uphill penalty", down_acc > float(up.weapon["accuracy"]) and up_acc < float(dn.weapon["accuracy"]), "down %.2f up %.2f" % [down_acc, up_acc])
		check("high ground adds range", up.effective_range(dn) > float(up.weapon["range"]))
		map.set_feature(dn.cell, map.F_TRENCH)
		check("trench cover", up.hit_chance(dn) < down_acc * 0.6, "%.2f" % up.hit_chance(dn))
		up.take_damage(9999, null, {})
		dn.take_damage(9999, null, {})
	else:
		check("found a slope for the height test", false)
	# --- drone fuel
	var dr: Node = game.spawn_unit("cc_recon_drone", "concord", Vector2(30, 50))
	dr.fuel = 4.0
	run(6)
	check("drone out of fuel crashes", game.stats.get("crash", 0) >= 1)
	var dr2: Node = game.spawn_unit("cc_recon_drone", "concord", cc.hq.gpos + Vector2(12, 6))
	dr2.fuel = 14.0
	run(22)
	check("low drone flies home and refuels", is_instance_valid(dr2) and dr2.alive and dr2.fuel > 30.0, str(dr2.fuel if is_instance_valid(dr2) else -1.0))
	# --- patrol boat stays on water
	var wc: Vector2i = map.nearest_water(Vector2i(30, 30), 10)
	var boat: Node = game.spawn_unit("ub_patrol_boat", "unbound", Vector2(wc))
	boat.order_move(Vector2(map.nearest_water(Vector2i(40, 40), 10)))
	var on_water := true
	for i in 200:
		game.sim_step(0.05)
		var t: String = map.terr(boat.cell)
		if t != "water" and t != "ford" and t != "bridge":
			on_water = false
	check("patrol boat moves along the river only", on_water and boat.gpos.distance_to(Vector2(wc)) > 4.0, str(boat.gpos))
	# --- jeep: road vs off-road
	var jeep: Node = game.spawn_unit("ub_technical", "unbound", Vector2(map.main_road[6]))
	var road_sp: float = jeep.speed_now()
	jeep.gpos = Vector2(map.nearest_passable("wheeled", Vector2i(26, 52)))
	jeep.sync_pos()
	check("jeep much slower off-road", map.terr(jeep.cell) == "road" or jeep.speed_now() < road_sp * 0.5, "%.1f vs %.1f on %s" % [jeep.speed_now(), road_sp, map.terr(jeep.cell)])
	# --- crystal shaman
	var sh: Node = game.spawn_unit("ub_shaman", "unbound", hq + Vector2(-3, -3))
	var hurt: Node = game.spawn_unit("ub_rifleman", "unbound", hq + Vector2(-4, -4))
	hurt.hp = 10.0
	ub.hq.d = ub.hq.d.duplicate()
	check("plant order accepted", sh.order_plant(hq + Vector2(-4, -3)) == "")
	run(2.5)
	check("shaman is channelling", sh.plant_t > 0.0)
	sh.take_damage(20, null, {})
	check("heavy hit interrupts the channel", sh.state_name != "plant" and sh.ability_cd["plant"] <= 0.0)
	sh.hp = sh.max_hp
	sh.order_plant(hq + Vector2(-4, -3))
	run(7)
	var c1: Variant = sh.crystal
	check("crystal planted, cooldown started", c1 != null and sh.ability_cd["plant"] > 30.0)
	check("second plant refused during cooldown", sh.order_plant(hq + Vector2(-6, -3)) != "")
	run(3)
	check("crystal heals the living nearby", hurt.heal_src == c1)
	sh.ability_cd["plant"] = 0.0
	sh.order_plant(hq + Vector2(-7, -4))
	run(9)
	check("new crystal shatters the old one", sh.crystal != c1 and (not is_instance_valid(c1) or not c1.alive) and game.stats.get("crystal_shattered", 0) >= 1)
	# --- kamikaze
	var n_out := 0
	for i in 50:
		var vic: Node = game.spawn_unit("ub_rifleman", "unbound", Vector2(40, 50))
		vic.weapon = null
		var km: Node = game.spawn_unit("cc_kamikaze", "concord", Vector2(43, 50))
		km.order_attack(vic)
		run(1.5)
		if is_instance_valid(vic) and vic.alive:
			vic.take_damage(9999, null, {})
	n_out = int(game.stats.get("kamikaze_hit", 0)) + int(game.stats.get("kamikaze_partial", 0)) + int(game.stats.get("kamikaze_miss", 0))
	check("kamikaze outcomes are mixed", n_out >= 25 and game.stats.get("kamikaze_hit", 0) > game.stats.get("kamikaze_miss", 0) and game.stats.get("kamikaze_miss", 0) > 0,
		"hit %d partial %d miss %d" % [game.stats.get("kamikaze_hit", 0), game.stats.get("kamikaze_partial", 0), game.stats.get("kamikaze_miss", 0)])
	var own: Node = game.spawn_unit("cc_android", "concord", Vector2(40, 52))
	var km2: Node = game.spawn_unit("cc_kamikaze", "concord", Vector2(40.5, 52))
	var hp_own: float = own.hp
	km2.take_damage(999, null, {})
	check("shot-down kamikaze bursts and hurts its own side", game.stats.get("kamikaze_premature", 0) >= 1 and own.hp < hp_own, "%.0f -> %.0f" % [hp_own, own.hp])
	# --- napalm + barricade
	ub.cds["napalm"] = 0.0
	check("napalm run accepted", game.cast_napalm("unbound", Vector2(30, 45)) == "")
	run(12)
	check("napalm released or plane shot down", game.stats.get("napalm", 0) + game.stats.get("plane_down", 0) >= 1)
	check("barricade blocks the cell", game.place("unbound", "ub_barricade", ub.hq.cell + Vector2i(3, 3)) == "" and not map.passable("foot", ub.hq.cell + Vector2i(3, 3)))
	# --- squads
	var sq: RefCounted = game.spawn_squad("ub_rifleman", "unbound", hq + Vector2(-3, 4))
	check("rifle squad has its full size", sq.size() == int(Data.units["ub_rifleman"]["squad_size"]) and sq.size() == 6, str(sq.size()))
	var shs: RefCounted = game.spawn_squad("ub_shaman", "unbound", hq + Vector2(3, 5))
	var esc := 0
	for m in shs.alive():
		if m.id == "ub_rifleman":
			esc += 1
	check("shaman comes with two rifle escorts", shs.size() == 3 and esc == 2 and shs.specialist() != null and shs.specialist().id == "ub_shaman")
	var sw: RefCounted = game.spawn_squad("cc_kamikaze", "concord", Vector2(50, 12))
	check("kamikaze swarm is five drones", sw.size() == 5)
	var dst: Vector2 = hq + Vector2(-6, 7)
	sq.order_move(dst)
	run(9)
	var close := 99.0
	var farthest := 0.0
	var ms: Array = sq.alive()
	for i in ms.size():
		farthest = maxf(farthest, ms[i].gpos.distance_to(sq.centre()))
		for j in range(i + 1, ms.size()):
			close = minf(close, ms[i].gpos.distance_to(ms[j].gpos))
	check("squad moves in formation: no overlap, inside the leash", close > 0.25 and farthest < float(Data.rules["squad"]["leash"]) and sq.centre().distance_to(dst) < 2.5, "closest %.2f farthest %.2f centre %s" % [close, farthest, str(sq.centre())])
	var before: int = int(ub.stats["squads_lost"])
	ms[0].take_damage(9999, null, {})
	ms[1].take_damage(9999, null, {})
	check("members die one by one, the squad shrinks", sq.size() == 4 and ub.squads.has(sq) and sq.missing().size() == 2)
	ub.supply = 500.0
	sq.order_move(hq + Vector2(30, -30))
	run(14)
	check("no reinforcement away from HQ and posts", sq.reinforce() != "" and sq.size() == 4, str(sq.centre()))
	sq.order_move(hq + Vector2(0, 3))
	run(22)
	var sup: float = ub.supply
	var re: String = sq.reinforce()
	check("reinforced at the HQ for the per-man cost", re == "" and sq.size() == 5 and absf((sup - ub.supply) - sq.man_cost("ub_rifleman")) < 0.6 * 3.0, "%s size %d paid %.1f" % [re, sq.size(), sup - ub.supply])
	for m in sq.alive():
		m.take_damage(9999, null, {})
	check("squad removed when the last member dies", not ub.squads.has(sq) and int(ub.stats["squads_lost"]) == before + 1)
	# --- right-click attack through the controller
	var ctl: Node = game.controller
	var pf0: String = game.player_faction
	game.player_faction = "unbound"
	var asq: RefCounted = game.spawn_squad("ub_rifleman", "unbound", hq + Vector2(-2, 6))
	var foes: RefCounted = game.spawn_squad("cc_android", "concord", hq + Vector2(7, 9))
	for m in foes.alive():
		m.weapon = null
		m.max_hp = 400.0
		m.hp = 400.0
	run(0.6)
	ctl._select([asq.alive()[0]], false)
	check("clicking one member selects the whole squad", ctl.sel_units().size() == 6 and ctl.sel_squads().size() == 1)
	var foe0: Node = foes.alive()[0]
	ctl.center_on(foe0.gpos)
	var px: float = ctl.get_viewport().get_visible_rect().size.y / ctl.cam.size
	var click: Vector2 = ctl.to_screen(foe0.body_pos()) + Vector2(1.6 * px, 0.8 * px)
	var picked: Variant = ctl.foe_at(click)
	ctl._right_click(click)
	var attackers := 0
	for m in asq.alive():
		if m.state_name == "attack" and m.target != null and m.target.squad == foes:
			attackers += 1
	check("right-click near an enemy orders the squad to attack it", picked != null and picked.squad == foes and attackers == 6 and asq.focus == foes, "picked %s attackers %d" % [str(picked != null), attackers])
	var hp_f: float = 0.0
	for m in foes.alive():
		hp_f += m.hp
	run(6)
	var hp_f2: float = 0.0
	for m in foes.alive():
		hp_f2 += m.hp
	check("attackers close in and hit the target squad", hp_f2 < hp_f, "%.0f -> %.0f" % [hp_f, hp_f2])
	foe0.take_damage(9999, null, {})
	run(2)
	var still := 0
	for m in asq.alive():
		if m.state_name == "attack" and is_instance_valid(m.target) and m.target.get("squad") == foes:
			still += 1
	check("squad keeps engaging the rest of the target squad", still >= 4 and asq.focus == foes, str(still))
	for m in foes.alive():
		m.take_damage(9999, null, {})
	for m in asq.alive():
		m.take_damage(9999, null, {})
	ctl._select([], false)
	game.player_faction = pf0
	# --- chase leash: the target runs, the squad gives up and goes back
	var csq: RefCounted = game.spawn_squad("ub_rifleman", "unbound", hq + Vector2(-2, 6))
	var run_sq: RefCounted = game.spawn_squad("cc_android", "concord", hq + Vector2(4, 8))
	for m in run_sq.alive():
		m.weapon = null
		m.max_hp = 4000.0
		m.hp = 4000.0
	run(0.6)
	csq.order_attack(run_sq.alive()[0])
	var home_g: Vector2 = csq.origin
	run(1)
	var chasing: bool = csq.focus == run_sq
	for m in run_sq.alive():
		m.gpos = csq.focus_g + Vector2(20, 0)
		m.sync_pos()
	run(6)
	check("target out of the chase leash: squad breaks off", chasing and csq.focus == null and game.stats.get("break_off", 0) >= 1)
	run(12)
	check("squad returns to where it stood", csq.centre().distance_to(home_g) < 3.0, "%.1f" % csq.centre().distance_to(home_g))
	for m in csq.alive() + run_sq.alive():
		m.take_damage(99999, null, {})
	_stance(hq)
	_swarm(hq)
	_hold(hq)
	_sides(hq)
	_rhythm(hq)
	_deaths()
	_cover()
	_merge()
	# --- separation and footprints
	var pa: Node = game.spawn_unit("ub_rifleman", "unbound", hq + Vector2(5, 6))
	var pb: Node = game.spawn_unit("ub_rifleman", "unbound", hq + Vector2(5, 6))
	run(1.5)
	check("overlapping units push apart", pa.gpos.distance_to(pb.gpos) >= 0.36, "%.2f" % pa.gpos.distance_to(pb.gpos))
	check("buildings block their cells", not map.passable("foot", ub.hq.cell) and not map.passable("foot", ub.hq.cell + Vector2i(1, 1)))
	var walker: Node = game.spawn_unit("ub_rifleman", "unbound", hq + Vector2(-3, 0))
	walker.order_move(hq + Vector2(3, 0))
	var inside := false
	for i in 40:
		run(0.25)
		if map.solid.has(walker.cell):
			inside = true
	check("units walk around a building", not inside and walker.gpos.distance_to(hq + Vector2(3, 0)) < 1.5, str(walker.gpos))
	for f in ["concord", "unbound"]:
		game.fac(f).supply = 5000.0
		for ab in game.fac(f).cds:
			game.fac(f).cds[ab] = maxf(0.0, float(Data.abilities[ab]["unlock_time"]) - game.time)
	run(maxf(1.0, 482.0 - game.time))
	cc.vis.fill(1)
	check("superweapons allowed after the unlock", game.cast_orbital("concord", Vector2(30, 30)) == "" and game.cast_napalm("unbound", Vector2(30, 30)) == "")
	check("and rare afterwards", cc.cds["orbital"] >= 200.0 and ub.cds["napalm"] >= 200.0 and cc.unlock_left("orbital") == 0.0 and cc.wait_text("orbital").contains("ready in"), cc.wait_text("orbital"))
	print("==== PROBE %s (%d failed)" % ["OK" if fails == 0 else "FAILED", fails])
	get_tree().quit()

## Death hookup: force by cause, blast direction, and the body really changing hands (real Art and Fx).
func _deaths() -> void:
	const FxP = preload("res://scripts/core/fxp.gd")
	var at := Vector2(44, 52)
	var shooter: Node = game.spawn_unit("ub_rifleman", "unbound", at + Vector2(2, 0))
	var bot: Node = game.spawn_unit("cc_android", "concord", at)
	var forces := []
	for wid in ["ub_rifleman", "ub_technical", "cc_sentinel", "cc_strike_drone"]:
		shooter.weapon = Data.units[wid]["weapon"].duplicate()
		shooter.weapon["accuracy"] = 50.0
		shooter.weapon["indirect"] = true     # skip line of sight: only the hit matters here
		game.fac("unbound").vis.fill(1)
		for i in 40:
			shooter.cd = 0.0
			bot.hp = 5000.0
			bot.last_hit_force = -1.0
			shooter.fire_at(bot)
			if bot.last_hit_force > 0.0:
				break
		forces.append(bot.last_hit_force)
	check("death force by weapon: rifle, MG, laser, missile", forces == [0.4, 1.0, 1.0, 2.5], str(forces))
	check("shot pushes away from the shooter", bot.last_hit_dir.x < -0.8, str(bot.last_hit_dir))
	game.explode(at + Vector2(0, 0.8), 2.0, 10.0, "", {"friendly": true, "size": 0.0})
	check("blast pushes away from its centre", bot.last_hit_force == 2.5 and bot.last_hit_dir.z < -0.8, str(bot.last_hit_dir))
	check("curse and fire make the body slump", bot.death_push("curse")[1] == 0.4 and bot.death_push("burned")[1] == 0.4)
	var was: bool = FxP.enabled
	FxP.enabled = true
	var handed := 0
	for uid in ["cc_android", "ub_rifleman", "ub_shaman", "ub_hexer", "ub_mortar", "cc_commander"]:
		var v: Node = game.spawn_unit(uid, Data.units[uid]["faction"], at + Vector2(0, 3))
		var m: Variant = FxP.art("unit", [uid, 0])
		if not (m is Node3D):
			continue
		v.model = m
		v.add_child(m)
		v.last_hit_dir = Vector3.RIGHT
		v.last_hit_force = 2.5
		v.take_damage(99999, null, {})
		if is_instance_valid(m) and m.is_inside_tree() and m.get_parent() == game.fx_layer:
			handed += 1
	check("all six humanoids hand their body to Fx.gore_death", handed == 6, str(handed))
	FxP.enabled = was
	for u in [shooter, bot]:
		u.hp = 1.0
		u.take_damage(9999, null, {})

## Squads arrange themselves in cover around the destination.
func _cover() -> void:
	const Cover = preload("res://scripts/units/cover.gd")
	var map: Node3D = game.map
	var enemy_hq := Vector2(map.hq_cells["concord"])
	# a plain patch: no cover of any kind within reach
	var open_c := Vector2i(-1, -1)
	for y in range(5, 60):
		for x in range(4, 60):
			var c := Vector2i(x, y)
			var fine: bool = open_c.x < 0
			for dy in range(-6, 7):
				for dx in range(-6, 7):
					var n := c + Vector2i(dx, dy)
					var close_: bool = maxi(absi(dx), absi(dy)) <= 4
					if fine and (map.solid.has(n) or map.blocked.has(n) or (close_ and (not map.in_bounds(n) or map.feature[map.idx(n)] != 0 or map.terr(n) == "forest")) or (maxi(absi(dx), absi(dy)) <= 3 and not map.passable("foot", n))):
						fine = false
			if fine:
				open_c = c
	check("found open ground for the cover test", open_c.x >= 0, str(open_c))
	if open_c.x < 0:
		return
	var g := Vector2(open_c)
	# clear the props there, so that the patch is truly bare
	for dy in range(-7, 8):
		for dx in range(-7, 8):
			if map.in_bounds(open_c + Vector2i(dx, dy)) and map.feature[map.idx(open_c + Vector2i(dx, dy))] != 0:
				map.set_feature(open_c + Vector2i(dx, dy), 0)
			map._cover.erase(open_c + Vector2i(dx, dy))
			map.obstacles.erase(open_c + Vector2i(dx, dy))
	# leftovers of the earlier checks must not interfere
	for f in ["concord", "unbound"]:
		game.fac(f).hq.weapon = null
		for u in game.fac(f).units.duplicate():
			if u.alive:
				u.weapon = null
				u.take_damage(99999, null, {})
	var sq: RefCounted = game.spawn_squad("ub_rifleman", "unbound", g + Vector2(-3, 3))
	for m in sq.alive():
		m.weapon = null
	var threat: Vector2 = Cover.threat(game, "unbound", g)
	sq.order_move(g)
	run(12)
	var bare := 0
	for m in sq.alive():
		if Cover.mult_at(map, threat, m.gpos) >= 1.0:
			bare += 1
	check("open ground: the squad keeps its formation", bare == 6 and sq.centre().distance_to(g) < 1.2, "centre off by %.2f" % sq.centre().distance_to(g))
	# mixed cover: a barricade, a foxhole and a tree
	sq.order_move(g + Vector2(-4, 4))
	run(8)
	game.spawn_building("ub_barricade", "", open_c + Vector2i(1, -1), true)
	map.set_feature(open_c + Vector2i(-1, -1), map.F_FOXHOLE)
	var tc := open_c + Vector2i(1, 1)
	map._add_prop("tree", "oak_a", Vector2(tc), 1.0, 0.0)
	sq.order_cover(g)
	run(14)
	var covered := 0
	var wrong := 0
	var close := 99.0
	var ms: Array = sq.alive()
	for i in ms.size():
		if Cover.mult_at(map, threat, ms[i].gpos) < 1.0:
			covered += 1
			if Cover.mult_at(map, g * 2.0 - threat, ms[i].gpos) < 1.0 and map.feature[map.idx(ms[i].cell)] == 0:
				wrong += 1
		for j in range(i + 1, ms.size()):
			close = minf(close, ms[i].gpos.distance_to(ms[j].gpos))
	check("mixed cover, ordered there: members take distinct spots on the protected side", covered >= 4 and wrong == 0 and close > 0.3, "%d covered (4 spots), wrong side %d, closest %.2f" % [covered, wrong, close])
	var out_of := 0
	for m in ms:
		if m.gpos.distance_to(sq.hold_point()) > sq.area() + 0.1:
			out_of += 1
	check("every man is inside the circle, in cover or not", out_of == 0 and sq.hold_point() == g, "%d outside of %.1f" % [out_of, sq.area()])
	# a hole dug right beside one of them is his, a stronger place farther off is not
	var near_man: Node = null
	for m in ms:
		if Cover.mult_at(map, threat, m.gpos) >= 1.0:
			near_man = m
	if near_man != null:
		var hc: Vector2i = map.cell_of(near_man.gpos)
		map.set_feature(hc, map.F_FOXHOLE)
		run(5)
		check("a new hole is taken by the man beside it, with no enemy in sight", near_man.gpos.distance_to(Vector2(hc)) < 0.3, "%.2f" % near_man.gpos.distance_to(Vector2(hc)))
	var r_was: float = sq.area()
	var g_was: Vector2 = sq.hold_point()
	ms[0].take_damage(99999, null, {})
	ms[1].take_damage(99999, null, {})
	run(3)
	check("losses change neither the circle nor its place", sq.area() == r_was and sq.hold_point() == g_was)
	ms = sq.alive()
	var shot_from: Node = game.spawn_unit("cc_android", "concord", g + (enemy_hq - g).normalized() * 5.0)
	shot_from.weapon = shot_from.weapon.duplicate()
	var ch := []
	for m in ms:
		ch.append(shot_from.hit_chance(m))
	var bare_c: float = ch[0] / Cover.hit_mult(map, shot_from.gpos, ms[0])
	check("cover lowers the chance to be hit", ch.min() < bare_c * 0.75, "%.2f to %.2f, without %.2f" % [ch.min(), ch.max(), bare_c])
	var jeep: Node = game.spawn_unit("ub_technical", "unbound", g)
	check("vehicles get no cover", Cover.hit_mult(map, threat, jeep) == 1.0)
	map.clear_trees(Vector2(tc), 0.5)
	for u in ms + [shot_from, jeep]:
		u.take_damage(99999, null, {})

## Combining squads.
func _merge() -> void:
	var map: Node3D = game.map
	var ub: RefCounted = game.fac("unbound")
	var g := Vector2(map.hq_cells["unbound"]) + Vector2(1, -5)
	var a: RefCounted = game.spawn_squad("ub_rifleman", "unbound", g)
	var b: RefCounted = game.spawn_squad("ub_rifleman", "unbound", g + Vector2(6, 0))
	var sh: RefCounted = game.spawn_squad("ub_shaman", "unbound", g + Vector2(-3, 0))
	var foe: RefCounted = game.spawn_squad("cc_android", "concord", Vector2(50, 12))
	for u in a.alive() + b.alive() + sh.alive() + foe.alive():
		u.weapon = null
	run(1)
	var r0: float = a.area()
	check("combining refuses other types, other sides and itself", a.merge_into(sh) != "" and a.merge_into(foe) != "" and a.merge_into(a) != "")
	a.alive()[2].hp = 17.0
	b.merge_into(a)
	b.order_stop()
	run(1)
	check("a new order cancels the join", b.joining == null and a.size() == 6 and b.size() == 6)
	var ok_: String = b.merge_into(a)
	run(10)
	var hurt := 0
	for u in a.alive():
		if u.hp < 44.0:
			hurt += 1
	check("two squads become one with every man", ok_ == "" and a.size() == 12 and a.max_size == 12 and b.size() == 0 and not ub.squads.has(b) and hurt <= 1, "size %d" % a.size())
	check("combined squad keeps the same circle", is_equal_approx(a.area(), r0), "%.2f, 12 men %.2f" % [r0, a.area()])
	for i in 5:
		var q: RefCounted = game.spawn_squad("ub_rifleman", "unbound", g + Vector2(4 - i * 2, 2))
		for u in q.alive():
			u.weapon = null
		q.merge_into(a)
	run(14)
	check("many squads combine without a limit", a.size() == 42 and a.packs == 7, str(a.size()))
	a.order_move(g + Vector2(4, 1))
	run(16)
	var far := 0.0
	var busy := 0
	var p0 := {}
	for u in a.alive():
		far = maxf(far, u.gpos.distance_to(a.centre()))
		p0[u] = u.gpos
		if u.state_name != "idle":
			busy += 1
	run(4)
	var drift := 0.0
	for u in a.alive():
		drift = maxf(drift, u.gpos.distance_to(p0[u]))
	check("42 men settle: nobody stuck walking, no jostling", busy == 0 and drift < 0.5 and far < a.area() + 1.0, "walking %d, drift %.2f, farthest %.2f" % [busy, drift, far])
	for i in 3:
		a.alive()[0].take_damage(99999, null, {})
	check("losses of a combined squad can be refilled", a.missing().size() == 3 and a.missing()[0] == "ub_rifleman" and is_equal_approx(a.man_cost("ub_rifleman"), float(Data.units["ub_rifleman"]["man_cost"])))
	for u in a.alive():
		u.take_damage(99999, null, {})
	# single men and big squads, with holes to hide in all around
	for at: Vector2i in [Vector2i(-3, 1), Vector2i(-1, -1), Vector2i(1, 2), Vector2i(3, -1), Vector2i(5, 1), Vector2i(7, -1)]:
		if map.passable("foot", map.cell_of(g) + at):
			map.set_feature(map.cell_of(g) + at, map.F_FOXHOLE)
	for k in [["ub_hexer", 1, 1, 4.0], ["ub_hexer", 1, 1, 9.0], ["ub_mortar", 1, 1, 8.0], ["ub_rifleman", 3, 2, 9.0]]:
		var two: Array = []
		for side in 2:
			var first: RefCounted = game.spawn_squad(k[0], "unbound", g + Vector2(side * k[3], 0))
			for i in k[1 + side] - 1:
				var q: RefCounted = game.spawn_squad(k[0], "unbound", g + Vector2(side * k[3], 1))
				q._join(first)
			two.append(first)
		run(4)                      # both have settled in cover
		var men_n: int = two[0].size() + two[1].size()
		two[1].merge_into(two[0])
		run(12)
		check("%s: %d and %d men combine from %d cells, holes around" % [k[0], men_n - two[1].max_size, two[1].max_size, int(k[3])], two[1].size() == 0 and two[0].size() == men_n, "%d + %d" % [two[0].size(), two[1].size()])
		for u in two[0].alive() + two[1].alive():
			u.take_damage(99999, null, {})
	# workers never fight
	var wk: Node = game.spawn_squad("ub_worker", "unbound", g).alive()[0]
	var bad: Node = game.spawn_unit("cc_android", "concord", g + Vector2(1.4, 0))
	bad.weapon = null
	run(1)
	wk.squad.order_attack(bad)
	wk.order_attack(bad)
	wk.take_damage(5, bad, {})
	run(1)
	check("a worker ignores attack orders and never engages", wk.state_name == "idle" and wk.squad.focus == null and wk.gpos.distance_to(g) < 1.5, wk.state_name)
	bad.weapon = Data.units["cc_android"]["weapon"]
	if bad.squad != null:
		bad.squad.set_hold_fire(false)
	else:
		bad.order_move(bad.gpos + Vector2(-2.8, 0), true)
	run(8)
	check("enemies do target a worker", not is_instance_valid(wk) or not wk.alive or wk.hp < wk.max_hp - 5.0)
	bad.take_damage(99999, null, {})
	if is_instance_valid(wk) and wk.alive:
		wk.take_damage(99999, null, {})
	# two shamans in one party
	var s2: RefCounted = game.spawn_squad("ub_shaman", "unbound", g + Vector2(0, 1))
	s2.merge_into(sh)
	run(8)
	var planted := 0
	var e1: String = sh.order_plant(g + Vector2(-3, 1))
	var e2: String = sh.order_plant(g + Vector2(1, 1))
	run(12)
	for u in sh.alive():
		if u.id == "ub_shaman" and u.crystal != null and is_instance_valid(u.crystal) and u.crystal.alive:
			planted += 1
	check("a party with two shamans plants with both", sh.size() == 6 and sh.composition() == {"ub_shaman": 2, "ub_rifleman": 4} and planted == 2, "%s %s planted %d" % [e1, e2, planted])
	for u in sh.alive():
		if u.id == "ub_shaman":
			u.take_damage(99999, null, {})
	check("both lost shamans are asked for first", sh.missing() == ["ub_shaman", "ub_shaman"], str(sh.missing()))
	for u in sh.alive() + foe.alive():
		u.take_damage(99999, null, {})

## Opposing squads meet inside one tunnel; and the Concord AI goes through an entrance it has found.
func _open_ground(hq: Vector2) -> Vector2:
	var map: Node3D = game.map
	# open, level ground for two squads and a bystander
	var g := Vector2(-1, -1)
	for y in range(14, 50):
		for x in range(14, 46):
			var fine: bool = g.x < 0 and Vector2(x, y).distance_to(hq) > 12.0 and Vector2(x, y).distance_to(Vector2(map.hq_cells["concord"])) > 14.0
			for dx in range(-4, 4):
				for dy in range(-1, 2):
					var c := Vector2i(x + dx, y + dy)
					if fine and (not map.passable("foot", c) or map.lvl(c) != map.lvl(Vector2i(x, y)) or map.terr(c) == "forest"):
						fine = false
			if fine:
				g = Vector2(x, y)
	return g

func _tough(sq: RefCounted, hp: float) -> void:
	for m in sq.alive():
		m.max_hp = hp
		m.hp = hp

func _kill(list: Array) -> void:
	for m in list:
		if is_instance_valid(m) and m.alive:
			m.take_damage(999999, null, {})

## Holding ground and the judgement of single soldiers (scripts/units/brain.gd).
func _hold(hq: Vector2) -> void:
	const Brain = preload("res://scripts/units/brain.gd")
	var map: Node3D = game.map
	var g := _open_ground(hq)
	for defence in [true, false]:
		var men: RefCounted = game.spawn_squad("ub_rifleman", "unbound", g + Vector2(-3, 0))
		if defence:
			men.order_cover(g + Vector2(-3, 0))      # else they would advance against the squad behind (DESIGN 19, --probe=formation)
		else:
			men.order_move(g + Vector2(-3, 0))
		men.set_hold_fire(not defence)
		var front: RefCounted = game.spawn_squad("cc_android", "concord", g + Vector2(2, 0))
		var back: RefCounted = game.spawn_squad("cc_android", "concord", g + Vector2(5.5, 0))
		for sq in [men, front, back]:
			_tough(sq, 9000.0)
		run(3)
		men.alive()[0].provoke(front.alive()[0])
		men.alive()[0].provoke(back.alive()[0])
		run(3)
		var at: Vector2 = men.hold_point()
		_kill(men.alive().slice(0, 3))
		run(3)
		_kill(front.alive())
		var far := 0.0
		for i in 12:
			men.alive()[0].provoke(back.alive()[0])
			run(1)
			for m in men.alive():
				far = maxf(far, m.gpos.distance_to(at))
		var where := "in cover, firing at will" if defence else "holding fire"
		check("losses on both sides pull nobody forward (%s)" % where, men.size() == 3 and men.hold_point() == at and far <= men.area() + 0.2, "farthest %.1f of %.1f" % [far, men.area()])
		_kill(men.alive() + back.alive())
		run(0.3)
	# one foxhole near a squad under fire: one man takes it, and nobody dances about
	var hole: Vector2i = map.cell_of(g + Vector2(-2, 1))
	map.set_feature(hole, map.F_FOXHOLE)
	var sq2: RefCounted = game.spawn_squad("ub_rifleman", "unbound", g + Vector2(-3, 0))
	var foes: RefCounted = game.spawn_squad("cc_android", "concord", g + Vector2(2.5, 0))
	run(0.2)
	sq2.order_cover(g + Vector2(-3, 0))
	foes.order_cover(g + Vector2(2.5, 0))
	var spare: Array = sq2.alive()
	for i in spare.size():
		spare[i].gpos = g + Vector2(-3.4 + 0.45 * (i % 3), -0.6 + 0.5 * (i / 3))
		spare[i].anchor = g + Vector2(-3, 0)
		spare[i].path.clear()
	_tough(sq2, 9000.0)
	_tough(foes, 9000.0)
	foes.set_hold_fire(false)
	var moves := {}
	var was := {}
	var doubled := false
	var t_in := -1.0
	for i in 600:
		run(0.05)
		for m in sq2.alive() + foes.alive():
			if m.shifting and not was.get(m, false):
				moves[m] = int(moves.get(m, 0)) + 1
			was[m] = m.shifting
		var inside := 0
		for m in sq2.alive():
			if m.gpos.distance_to(Vector2(hole)) < 0.4 and not m.shifting:      # passing by does not count
				inside += 1
		if inside > 0 and t_in < 0.0:
			t_in = i * 0.05
		doubled = doubled or inside > 1
	check("in cover, under fire, a man takes the free foxhole", t_in >= 0.0 and t_in < 10.0, "after %.1f s" % t_in)
	check("never two in one place", not doubled)
	var most := 0
	for m in moves:
		most = maxi(most, moves[m])
	check("no dithering in 30 s", most <= 5, "at most %d moves a man, %d in all" % [most, moves.values().reduce(func(a: int, b: int) -> int: return a + b, 0)])
	var one: Node = sq2.alive()[0]
	one.shift_to(one.gpos + Vector2(-1.5, 0))
	var away := g + Vector2(-3, 1)
	var shifted: bool = one.shifting
	sq2.order_move(away)
	check("an order overrides at once", shifted and not one.shifting and one.state_name == "move" and one.anchor == away)
	_kill(sq2.alive() + foes.alive())
	run(0.3)
	# what it costs: 50 soldiers in one fight
	var crowd: Array = []
	for k in 4:
		var a: RefCounted = game.spawn_squad("ub_rifleman", "unbound", g + Vector2(-3, 0.8 * (k - 1.5)))
		crowd.append(a)
	for k in 6:
		var a2: RefCounted = game.spawn_squad("cc_android", "concord", g + Vector2(2.5, 0.8 * (k - 2.5)))
		crowd.append(a2)
	var n := 0
	for a in crowd:
		_tough(a, 9000.0)
		a.set_hold_fire(false)
		a.in_cover = true          # the dearest case: everybody looks for cover
		n += a.size()
	run(1)
	Brain.timing = true
	Brain.usec = 0
	var t0 := Time.get_ticks_usec()
	run(20)
	var total := (Time.get_ticks_usec() - t0) / 400.0
	var cost := Brain.usec / 400.0
	Brain.timing = false
	check("thinking costs under 0.5 ms a step with %d soldiers" % n, cost < 500.0, "%.3f ms of %.2f ms a step" % [cost / 1000.0, total / 1000.0])
	for a in crowd:
		_kill(a.alive())
	run(0.5)

func _stance(hq: Vector2) -> void:
	var map: Node3D = game.map
	var g := _open_ground(hq)
	check("stance: found open ground", g.x >= 0, str(g))
	var men: RefCounted = game.spawn_squad("ub_rifleman", "unbound", g + Vector2(-2, 0))
	var men2: RefCounted = game.spawn_squad("ub_rifleman", "unbound", g + Vector2(-3.5, 0))
	var bots: RefCounted = game.spawn_squad("cc_android", "concord", g + Vector2(2, 0))
	check("new squads fire at will", not men.hold_fire and not bots.hold_fire)
	for sq in [men, men2, bots]:
		sq.set_hold_fire(true)
	var all: Array = men.alive() + men2.alive() + bots.alive()
	for m in all:
		m.max_hp = 9000.0
		m.hp = 9000.0
	run(5)
	var quiet := true
	for m in all:
		quiet = quiet and m.hp >= m.max_hp and m.state_name != "attack"
	check("holding fire: no shot with enemies in range", quiet and game.visible_to("unbound", bots.alive()[0]))
	bots.alive()[0].provoke(men.alive()[0])
	run(2)
	check("one shot provokes that squad", bots.provoked() and men.alive().any(func(m: Node) -> bool: return m.hp < m.max_hp))
	check("and nobody else", not men2.provoked() and men2.alive().all(func(m: Node) -> bool: return m.hp >= m.max_hp and m.last_combat < 0.0), "")
	for sq in [men, bots]:
		sq.foes.clear()
		for m in sq.alive():
			m.cd = 60.0
	run(8)
	check("it calms down", not bots.provoked() and bots.alive().all(func(m: Node) -> bool: return m.state_name != "attack"))
	for m in all:
		m.cd = 0.0
		m.hp = m.max_hp
	# a plain move past the enemy, then an attack-move
	men2.order_move(g + Vector2(-2, 1))
	run(3)
	check("holding fire: a plain move does not start a fight", bots.alive().all(func(m: Node) -> bool: return m.hp >= m.max_hp))
	men2.order_move(g + Vector2(1, 1), true)
	run(2)
	check("an attack-move fights", bots.alive().any(func(m: Node) -> bool: return m.hp < m.max_hp))
	for m in men2.alive():
		m.take_damage(99999, null, {})
	bots.foes.clear()
	men.foes.clear()
	bots.order_stop()
	run(8)
	for m in bots.alive():
		m.hp = m.max_hp
	men.set_hold_fire(false)
	run(2)
	check("fire at will: engages by itself", bots.alive().any(func(m: Node) -> bool: return m.hp < m.max_hp))
	var place: Vector2 = men.centre()
	for m in bots.alive():
		m.gpos = g + Vector2(30, 0) if g.x < 32 else g - Vector2(30, 0)
		m.sync_pos()
	run(10)
	check("and stays near its place", men.centre().distance_to(place) < 2.5, "%.1f" % men.centre().distance_to(place))
	# on a plain move they shoot without stopping
	for m in bots.alive():
		m.gpos = men.centre() + Vector2(randf(), 4.0 + randf())
		m.sync_pos()
		m.hp = m.max_hp
	bots.set_hold_fire(true)
	var was_at := {}
	for m in men.alive():
		was_at[m] = m.gpos
	men.order_move(men.centre() + Vector2(4, 0))
	run(2.5)
	var walked := 0.0
	for m in men.alive():
		walked += m.gpos.distance_to(was_at[m]) / men.size()
	check("a plain move shoots on the way without stopping", bots.alive().any(func(m: Node) -> bool: return m.hp < m.max_hp) and walked > 2.0, "%.1f cells" % walked)
	run(3)
	# swarms told to hold wait for orders; the HQ defends itself
	var kam: RefCounted = game.spawn_squad("cc_kamikaze", "concord", men.centre() + Vector2(3, 0))
	kam.set_hold_fire(true)
	men.set_hold_fire(true)
	men.foes.clear()
	run(4)
	check("kamikazes told to hold never launch by themselves", kam.size() == kam.max_size and kam.alive().all(func(m: Node) -> bool: return m.state_name != "attack"))
	for m in men.alive():
		m.hp = float(m.d["hp"])          # worth a drone again
	kam.set_hold_fire(false)
	run(4)
	check("set free they do", kam.size() < kam.max_size, "%d left, %d men, hp %.0f" % [kam.size(), men.size(), men.alive()[0].hp if men.size() > 0 else 0.0])
	var hqb: Node = game.fac("concord").hq
	var near: Node = game.spawn_unit("ub_rifleman", "unbound", Vector2(map.nearest_passable("foot", map.cell_of(hqb.gpos + Vector2(4, 0)))))
	near.max_hp = 9000.0
	near.hp = 9000.0
	run(6)
	check("the HQ still defends itself", near.hp < near.max_hp)
	for m in men.alive() + bots.alive() + kam.alive() + [near]:
		if is_instance_valid(m) and m.alive:
			m.take_damage(99999, null, {})
	run(0.5)

## What a swarm of five does to a rifle squad, in the open and in foxholes: men lost, over several runs.
## Which side of a barricade a squad stands on, for both factions and both directions: with no enemy known the side it was sent to, wherever the
## enemy's HQ lies; with an enemy in sight the side away from him, and nobody crosses the line in the fight.
func _sides(hq: Vector2) -> void:
	var map: Node3D = game.map
	var g := _open_ground(hq)
	var o: Vector2i = map.cell_of(g)
	for f in ["unbound", "concord"]:
		var uid := "ub_rifleman" if f == "unbound" else "cc_android"
		var line: Array = []
		for i in range(-4, 5):
			if map.passable("foot", o + Vector2i(0, i)):
				line.append(game.spawn_building(game.works.barricade_of(f), f, o + Vector2i(0, i), true))
		map.relink_all()
		for dir in [-1.0, 1.0]:
			var sq: RefCounted = game.spawn_squad(uid, f, Vector2(o) + Vector2(dir * 2.5, 0))
			sq.mind.clear()
			sq.order_cover(Vector2(o) + Vector2(dir, 0))
			run(8)
			var wrong: int = sq.alive().filter(func(m: Node) -> bool: return (m.gpos.x - o.x) * dir < 0.0).size()
			var low: int = sq.alive().filter(func(m: Node) -> bool: return m.post_low).size()
			check("%s sent to the %s of a barricade stand there" % [f, "west" if dir < 0 else "east"], wrong == 0 and low >= 3, "%d on the other side, %d in cover" % [wrong, low])
			var foe: String = Data.other(f)
			var them: RefCounted = game.spawn_squad("ub_rifleman" if foe == "unbound" else "cc_android", foe, Vector2(o) - Vector2(dir * 4.0, 0))
			for m in sq.alive() + them.alive():
				m.max_hp = 9000.0
				m.hp = 9000.0
			var crossed := 0
			for i in 30:
				run(0.5)
				crossed = maxi(crossed, sq.alive().filter(func(m: Node) -> bool: return (m.gpos.x - o.x) * dir < 0.0).size())
			check("%s: nobody crosses the line in a fight" % f, crossed == 0, "%d did" % crossed)
			for m in sq.alive() + them.alive():
				m.take_damage(99999, null, {})
			run(0.5)
		for b in line:
			if b.alive:
				b.take_damage(99999, null, {})
		run(0.5)
	map.relink_all()

## Shots per man in a real fight: a rifle squad fires faster than androids, also when a commander leads them.
func _rhythm(hq: Vector2) -> void:
	var g := _open_ground(hq)
	for uid in ["cc_android", "cc_commander"]:
		var men: RefCounted = game.spawn_squad("ub_rifleman", "unbound", g + Vector2(-2, 0))
		var bots: RefCounted = game.spawn_squad("cc_android", "concord", g + Vector2(2, 0))
		var extra: RefCounted = game.spawn_squad(uid, "concord", g + Vector2(3, 1)) if uid == "cc_commander" else null
		for sq in [men, bots, extra]:
			if sq != null:
				for m in sq.alive():
					m.max_hp = 90000.0
					m.hp = 90000.0
		run(4)
		var n := [0, 0]
		var was := {}
		for i in 400:
			run(0.05)
			for k in 2:
				for m in [men, bots][k].alive():
					if m.cd > float(was.get(m, 0.0)):
						n[k] += 1
					was[m] = m.cd
		var a: float = n[0] / 20.0 / 6.0
		var b: float = n[1] / 20.0 / 4.0
		check("rifles fire faster than blasters" + (" under a commander" if extra != null else ""), a > b * 1.06 and b > 0.5, "%.2f against %.2f shots a second and man" % [a, b])
		for sq in [men, bots, extra]:
			if sq != null:
				for m in sq.alive():
					m.take_damage(99999, null, {})
		run(1)

func _swarm(hq: Vector2) -> void:
	var map: Node3D = game.map
	var g := _open_ground(hq)
	var runs := 24
	var old := {}
	for dy in range(-7, 8):
		for dx in range(-7, 8):
			var q: Vector2i = map.cell_of(g) + Vector2i(dx, dy)
			if map.in_bounds(q) and map.feature[map.idx(q)] != 0:
				old[q] = map.feature[map.idx(q)]
				map.set_feature(q, 0)
	for dug in [false, true]:
		var cells: Array = []
		var lost := 0
		var worst := 0
		var hurt := 0.0
		var inside := 0
		var was: Dictionary = game.stats.duplicate()
		if dug:
			for i in 6:
				var c: Vector2i = map.cell_of(g) + Vector2i(0, i - 3)
				if map.feature[map.idx(c)] == 0:
					cells.append(c)
					map.set_feature(c, map.F_FOXHOLE)
		for k in runs:
			var men: RefCounted = game.spawn_squad("ub_rifleman", "unbound", g)
			men.order_move(g)
			run(4)
			for m in men.alive():
				if load("res://scripts/units/cover.gd").area_mult(map, m.cell) < 1.0:
					inside += 1
			var kam: RefCounted = game.spawn_squad("cc_kamikaze", "concord", g + Vector2(6.5, 0))
			kam.order_attack(men.alive()[0])
			run(9)
			lost += 6 - men.size()
			worst = maxi(worst, 6 - men.size())
			for m in men.alive():
				hurt += (m.max_hp - m.hp) / m.max_hp
			_kill(men.alive() + kam.alive())
			run(0.3)
		for c in cells:
			map.set_feature(c, 0)
		var avg := lost / float(runs)
		var ends := ""
		for o in ["hit", "partial", "miss", "premature"]:
			ends += "%s %.1f  " % [o, (int(game.stats.get("kamikaze_" + o, 0)) - int(was.get("kamikaze_" + o, 0))) / float(runs)]
		print("  swarm of 5, %s: %s  survivors' wounds %.1f men, in area cover %.1f, feature %d" % ["foxholes" if dug else "open", ends, hurt / runs, inside / float(runs), map.feature[map.idx(map.cell_of(g))]])
		if dug:
			check("a swarm does not wipe out riflemen in foxholes", worst <= 5 and avg <= 2.5, "%.1f of 6 lost on average, %d at worst" % [avg, worst])
		else:
			check("a swarm costs a squad in the open about half its men", avg >= 2.0 and avg <= 4.0, "%.1f of 6 lost on average, %d at worst" % [avg, worst])
	for q in old:
		map.set_feature(q, old[q])

func _tunnel_fight() -> void:
	var map: Node3D = game.map
	var tn: RefCounted = game.tunnels
	var c0 := Vector2i(-1, -1)
	for y in range(16, 40):
		for x in range(8, 44):
			var fine: bool = c0.x < 0
			for k in [0, 14]:
				if fine and not map.buildable(Vector2i(x, y + k)):
					fine = false
			if fine:
				c0 = Vector2i(x, y)
	var a: Node = game.spawn_building("ub_tunnel_entrance", "unbound", c0, true)
	var b: Node = game.spawn_building("ub_tunnel_entrance", "unbound", c0 + Vector2i(0, 14), true)
	tn.bore_now("unbound", a.gpos, b.gpos)
	var men: RefCounted = game.spawn_squad("ub_rifleman", "unbound", a.gpos)
	var bots: RefCounted = game.spawn_squad("cc_android", "concord", b.gpos)
	for m in men.alive() + bots.alive():
		m.max_hp = 150.0
		m.hp = 150.0
	men.set_hold_fire(false)
	for m in men.alive():
		tn.go_down(m, a)
		m.order_tunnel(a, b)
	for m in bots.alive():
		tn.go_down(m, b)
		m.order_tunnel(b, a)
	run(9)
	var hurt := 0
	for m in men.alive() + bots.alive():
		if m.hp < m.max_hp:
			hurt += 1
	check("enemies meet in a tunnel and fight", game.stats.get("tunnel_fight", 0) >= 1 and hurt >= 2, "hurt %d" % hurt)
	var passed := false
	for m in men.alive():
		if m.underground and m.gpos.y > b.gpos.y - 3.0:
			passed = true
	check("nobody walks through the enemy", not passed)
	for m in bots.alive():
		m.take_damage(99999, null, {})
	run(16)
	var through := 0
	for m in men.alive():
		if not m.underground and m.gpos.distance_to(b.gpos) < 7.0:
			through += 1
	check("the winners go on to their exit", through == men.size() and through > 0, "%d of %d" % [through, men.size()])
	for m in men.alive():
		m.take_damage(99999, null, {})
	# the exit he was sent to is gone before he is down: he finds another way and does not hang in his route
	var c: Node = game.spawn_building("ub_tunnel_entrance", "unbound", c0 + Vector2i(0, 8), true)
	var lone: Node = game.spawn_unit("ub_rifleman", "unbound", a.gpos + Vector2(0, -4))
	lone.order_tunnel(a, c)
	c.die("closed")
	c.free()
	run(25)
	check("the exit is gone while he walks: he comes out elsewhere", lone.alive and not lone.underground and lone.route.is_empty() and lone.state_name == "idle", "%s, route %d, below %s" % [lone.state_name, lone.route.size(), lone.underground])
	lone.take_damage(99999, null, {})
	# the AI raid
	var ai: Node = game.Opponent.new()
	ai.setup(game, "concord")
	game.add_child(ai)
	var ehq := Vector2(map.hq_cells["unbound"])
	var near: Node = a if a.gpos.distance_to(ehq) < b.gpos.distance_to(ehq) else b
	var far: Node = b if near == a else a
	far.seen_by["concord"] = true
	var party: RefCounted = game.spawn_squad("cc_android", "concord", far.gpos)
	for m in party.alive():
		m.role = "army"
	var kept: bool = ai._raid(far)
	run(40)
	var out := 0
	for m in party.alive():
		if not m.underground and m.gpos.distance_to(near.gpos) < 5.0:
			out += 1
	check("Concord AI sends a squad through a found entrance", kept and game.stats.get("tunnel_raid", 0) == 1 and out >= 3, "%d came out" % out)
	for m in party.alive():
		m.take_damage(99999, null, {})
	ai.queue_free()
	a.take_damage(99999, null, {})
	b.take_damage(99999, null, {})
