extends CanvasLayer
## Heads-up display: faction menu, resources, messages, selection panel, command bar, minimap, end screen.

const FxP = preload("res://scripts/core/fxp.gd")

var game: Node
var root: Control
var top: Label
var feed: Label
var sel: Label
var hint: Label
var bar: HBoxContainer
var grid: Control
var actions: Control
var idle: Control              # squads with nothing to do
var portraits: Node
var mini: Control
var help: Label
var menu: Control
var end_panel: Control
var level := ""                # the computer's level chosen in the menu
var _msgs: Array = []
var _t := 0.0

const HELP := """CONTROLS
Left-click or drag: select    Shift: add    Right-click: move, attack, enter a tunnel, set the rally point    Double right-click an own squad: combine
WASD, arrows, screen edges: pan    Mouse wheel: zoom    H: select HQ (again: go there)    . : next of HQ and posts    , : next idle squad
1-8: train at the selected HQ or post    B: command post    0: farm / datacenter    V: barricade (hold and drag: a line; men climb over it, vehicles cannot)
F attack-move    9 grenade    X stop    R refuel    Q reinforce    J combine squads    L convert land (worker)    Y rally point
P hold fire    for swarms: dive freely, or only on orders
In range, squads shoot and use their abilities by themselves. Workers stay where they are until you move them.
Strongholds: stand at one unopposed to claim it. It gives supply and shoots at enemies.
Unbound:  Z plant crystal    C curse    E elixir    G dig foxholes (hold and drag: a line)    N napalm run
Concord:  M seismic sensor (shows tunnels inside its circle)    O orbital strike
Tunnels:  T dig to where you click    I enter    U leave    Y send out elsewhere    K twice: close an entrance
Tab: see the tunnels. Select and order men there as above ground; T digs on, G widens.
Space: pause    + / -: speed    F1: help    F2: test mode    F3: render scale    F11: fullscreen    F5: restart after the match"""

func _ready() -> void:
	layer = 10
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var th := Theme.new()
	th.default_font_size = 10
	th.set_stylebox("panel", "TooltipPanel", _box(5))
	root.theme = th
	add_child(root)
	root.resized.connect(_layout)

## Dark ground for text that lies over other text or icons.
## One line on what a building puts up around itself: the step and the time to the next.
func _growth(a: Dictionary) -> String:
	if a.is_empty():
		return ""
	if int(a["step"]) >= int(a["steps"]):
		return "\nFortified %d/%d" % [a["step"], a["steps"]]
	var s := "\nFortified %d/%d   Next: %s" % [a["step"], a["steps"], str(a["next"]).to_lower()]
	if str(a["why"]) != "":
		return s + ", waits (%s)" % a["why"]
	return s + " in %d:%02d" % [int(ceil(a["left"])) / 60, int(ceil(a["left"])) % 60]

func _box(margin: float) -> StyleBoxFlat:
	var b := StyleBoxFlat.new()
	b.bg_color = Color(0.05, 0.07, 0.06, 0.95)
	b.set_content_margin_all(margin)
	return b

## Everything is placed in units of 1/540 of the window height and hangs on the nearest window edge, so the HUD keeps
## its size and stays sharp in a window of any shape.
func _layout() -> void:
	if top == null:
		return
	var w := root.size.x
	var h := root.size.y
	sel.position = Vector2(6, h - 290)
	# right of the build buttons, whatever the length of the text
	hint.position = Vector2(6 + 36 * 8 + 10, h - 40)
	hint.size = Vector2(w - hint.position.x - 10, 34)
	help.position = Vector2(w * 0.5 - 330, h * 0.5 - 140)
	mini.position = Vector2(w - 136, 4)
	if grid != null:
		grid.position = Vector2(6, h - 6 - 36 * 3)
		actions.position = Vector2(6, h - 6 - 36 * 2 - 8 - 46)
		idle.position = Vector2(6 + 36 * 7, h - 6 - 36)

## A 960 x 540 page in the middle of `on`.
func _page(on: Control) -> Control:
	var p := Control.new()
	p.set_anchors_preset(Control.PRESET_CENTER)
	p.offset_left = -480
	p.offset_right = 480
	p.offset_top = -270
	p.offset_bottom = 270
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	on.add_child(p)
	return p

func _label(pos: Vector2, size: Vector2) -> Label:
	var l := Label.new()
	l.position = pos
	l.size = size
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 3)
	root.add_child(l)
	return l

func show_menu() -> void:
	menu = ColorRect.new()
	menu.color = Color(0.05, 0.06, 0.08)
	menu.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(menu)
	var page := _page(menu)
	var title := Label.new()
	title.text = "S C H I S M"
	title.add_theme_font_size_override("font_size", 32)
	title.position = Vector2(0, 22)
	title.size = Vector2(960, 50)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	page.add_child(title)
	var sub := Label.new()
	sub.text = "Two sides with different strengths. Destroy the enemy HQ; find and break their command posts on the way."
	sub.position = Vector2(0, 70)
	sub.size = Vector2(960, 20)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	page.add_child(sub)
	var x := 150.0
	for f in Data.factions:
		var fd: Dictionary = Data.factions[f]
		var b := Button.new()
		b.text = "Play %s" % fd["name"]
		b.position = Vector2(x, 104)
		b.size = Vector2(300, 44)
		b.add_theme_font_size_override("font_size", 16)
		b.add_theme_color_override("font_color", Color(str(fd["color"])).lightened(0.3))
		b.pressed.connect(_pick.bind(f))
		page.add_child(b)
		var bl := Label.new()
		bl.text = str(fd["blurb"])
		bl.position = Vector2(x, 151)
		bl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		page.add_child(bl)
		bl.set_deferred("size", Vector2(300, 34))
		x += 360.0
	_levels(page)
	var h := Label.new()
	h.text = HELP
	h.position = Vector2(150, 272)
	h.size = Vector2(660, 220)
	page.add_child(h)

## The computer's level, as buttons of which one stays down. What each means comes from data/difficulty.json.
func _levels(page: Control) -> void:
	if Data.get("difficulty") == null:
		return      # not in this version
	var cf := ConfigFile.new()
	cf.load(_settings())
	level = str(cf.get_value("match", "difficulty", Data.difficulty["default"]))
	if not Data.difficulty["levels"].has(level):
		level = str(Data.difficulty["default"])
	var one := ButtonGroup.new()
	var down := _box(4)
	down.bg_color = Color(0.2, 0.22, 0.16)
	down.border_color = Color(1, 0.9, 0.3)
	down.set_border_width_all(2)
	var x := 150.0
	for id in Data.difficulty["order"]:
		var ld: Dictionary = Data.difficulty["levels"][id]
		var b := Button.new()
		b.text = str(ld["name"])
		b.toggle_mode = true
		b.button_group = one
		b.button_pressed = id == level
		b.position = Vector2(x, 194)
		b.size = Vector2(210, 28)
		b.add_theme_font_size_override("font_size", 13)
		for st in ["pressed", "hover_pressed"]:
			b.add_theme_stylebox_override(st, down)
		b.pressed.connect(_set_level.bind(str(id)))
		page.add_child(b)
		var l := Label.new()
		l.text = "Enemy earns %s, %s" % ["as much as you" if float(ld["income"]) == 1.0 else "%d %%" % roundi(float(ld["income"]) * 100.0),
			"no attack on your base before %s" % game.clock(float(ld["quiet"])) if float(ld["quiet"]) > 0.0 else "attacks at any time"]
		l.position = Vector2(x, 224)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		page.add_child(l)
		l.set_deferred("size", Vector2(210, 34))      # only now does it know that it wraps
		x += 225.0

func _set_level(id: String) -> void:
	level = id
	var cf := ConfigFile.new()
	cf.load(_settings())
	cf.set_value("match", "difficulty", id)
	cf.save(_settings())

## Scripted runs keep their own file: they must not change what the player chose.
func _settings() -> String:
	return "user://settings.cfg" if game.args.is_empty() else "user://settings_check.cfg"

func _pick(f: String) -> void:
	menu.queue_free()
	menu = null
	if level != "":
		game.difficulty = level
	game.start_match(f)

func start() -> void:
	top = _label(Vector2(6, 2), Vector2(700, 16))
	feed = _label(Vector2(6, 22), Vector2(420, 110))
	sel = _label(Vector2(6, 250), Vector2(300, 116))
	sel.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	hint = _label(Vector2(310, 480), Vector2(430, 16))
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_color_override("font_color", Color(1, 0.95, 0.5))
	help = _label(Vector2(200, 150), Vector2(560, 200))
	help.text = HELP
	help.add_theme_stylebox_override("normal", _box(10))
	help.z_index = 5
	help.visible = false
	var ov := Control.new()
	ov.set_script(load("res://scripts/ui/overlay.gd"))
	ov.set("game", game)
	ov.set_anchors_preset(Control.PRESET_FULL_RECT)
	ov.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(ov)
	root.move_child(ov, 0)
	mini = Control.new()
	mini.set_script(load("res://scripts/ui/minimap.gd"))
	mini.set("game", game)
	mini.position = Vector2(960 - 136, 4)
	mini.size = Vector2(132, 68)
	root.add_child(mini)
	portraits = Node.new()
	portraits.set_script(load("res://scripts/ui/portraits.gd"))
	add_child(portraits)
	game.message.connect(func(t: String, _g: Vector2, alert: bool) -> void: push_message(t, alert))
	game.ended.connect(_on_end)
	if game.player_faction != "":
		grid = Control.new()
		grid.set_script(load("res://scripts/ui/build_grid.gd"))
		grid.position = Vector2(6, 540 - 6 - 36 * 3)
		grid.size = Vector2(36 * 8, 36 * 3)
		root.add_child(grid)
		grid.call("setup", game, portraits)
		actions = Control.new()
		actions.set_script(load("res://scripts/ui/action_bar.gd"))
		actions.position = Vector2(6, 540 - 6 - 36 * 2 - 8 - 46)
		actions.size = Vector2(46 * 12, 46)
		root.add_child(actions)
		actions.call("setup", game, portraits)
		idle = Control.new()
		idle.set_script(load("res://scripts/ui/idle_button.gd"))
		idle.size = Vector2(36, 36)
		root.add_child(idle)
		idle.call("setup", game, portraits)
		if game.visuals:
			portraits.call("build", grid.call("jobs", actions.get("items")))
	_layout()

func push_message(t: String, alert: bool) -> void:
	if t == "" or feed == null:
		return
	# a line of ten barricades is one message, not ten
	if not _msgs.is_empty() and _msgs[-1]["t"] == t:
		_msgs[-1]["n"] += 1
		_msgs[-1]["life"] = 9.0 if alert else 5.0
		return
	_msgs.append({"n": 1, "t": t, "life": 9.0 if alert else 5.0})
	if _msgs.size() > 8:
		_msgs.pop_front()

func toggle_help() -> void:
	if help != null:
		help.text = HELP + ("\nEnemy: %s" % Data.difficulty["levels"][game.difficulty]["name"] if game.player_faction != "" and game.get("difficulty") != null else "")
		help.visible = not help.visible

func _process(delta: float) -> void:
	if game == null or not game.started or top == null:
		return
	for m in _msgs.duplicate():
		m["life"] -= delta
		if m["life"] <= 0.0:
			_msgs.erase(m)
	var s := ""
	for m in _msgs:
		s += str(m["t"]) + ("  x%d" % m["n"] if m["n"] > 1 else "") + "\n"
	feed.text = s
	_t -= delta
	if _t > 0.0:
		return
	_t = 0.15
	var f: String = game.view_faction
	var tm := "%d:%02d" % [int(game.time) / 60, int(game.time) % 60]
	if f == "":
		var line := "AI vs AI   %s   x%.1f" % [tm, game.speed]
		for k in game.factions:
			var fs0: RefCounted = game.factions[k]
			line += "   |   %s: supply %d, units %d, posts %d" % [Data.factions[k]["name"], int(fs0.supply), fs0.units.size(), fs0.posts(true).size()]
		top.text = line
	else:
		var fs: RefCounted = game.factions[f]
		var ab := ""
		for a in fs.cds:
			ab += "   %s: %s" % [Data.abilities[a]["name"], "locked " + game.clock(game.unlock_left(f, a)) if game.unlock_left(f, a) > 0.0 else "READY" if fs.cds[a] <= 0.0 else "%ds" % int(ceil(fs.cds[a]))]
		if f == "concord":
			ab += "   Sensor: %d" % int(fs.sensor_cost())
		top.text = "%s%s   Supply %s (+%.1f/s)   Squads %d  Men %d/%d   Posts %d/%d%s   %s  x%.1f%s" % ["[TEST MODE]   " if game.test_mode else "", Data.factions[f]["name"], "∞" if game.test_mode else str(int(fs.supply)), fs.income(),
			fs.squads.size(), fs.units.size(), int(Data.rules["economy"]["unit_cap"]), fs.posts(true).size(), fs.posts().size(), ab, tm, game.speed, ("  PAUSED" if game.paused else "") + ""]
	hint.text = game.controller.hint if game.controller.mode != "" else ""
	sel.text = _sel_text()

func _sel_text() -> String:
	var c: Node = game.controller
	var list: Array = []
	for e in c.selection:
		if is_instance_valid(e) and e.alive:
			list.append(e)
	if list.is_empty():
		return ""
	var sqs: Array = c.sel_squads()
	if not sqs.is_empty() and (list.size() > 1 or sqs[0].max_size > 1):
		return ""      # the squad cards (overlay.gd) say it all
	if list.size() > 1:
		var counts := {}
		for e in list:
			counts[e.d["name"]] = int(counts.get(e.d["name"], 0)) + 1
		var s := "%d selected\n" % list.size()
		for k in counts:
			s += "  %d x %s\n" % [counts[k], k]
		return s
	var e: Node = list[0]
	var s2 := "%s\nHP %d / %d   Armour %d" % [e.d["name"], int(ceil(e.hp)), int(e.max_hp), int(e.armour)]
	if e.weapon != null:
		var w: Dictionary = e.weapon
		s2 += "\n%s: dmg %d, range %.1f, acc %d%%, every %.1fs" % [str(w["kind"]).capitalize(), int(w["damage"]), float(w["range"]), int(float(w["accuracy"]) * e.acc_mult() * 100.0), float(w["cooldown"]) * e.cd_mult()]
	if e.is_building:
		if e.build_left > 0.0:
			s2 += "\nUnder construction: %ds" % int(ceil(e.build_left))
		elif e.d.has("aura") or float(e.d.get("income", 0)) > 0.0:
			var inc := float(e.d.get("income", 0)) if e.active else 0.0
			s2 += "\n" + ("ONLINE" if e.active else "CUT OFF") + ("   Income +%.1f/s" % inc if inc > 0.0 else "")
			if not e.queue.is_empty():
				s2 += "\nTraining: %s (%d queued)" % [Data.units[e.queue[0]["id"]]["name"], e.queue.size()]
		elif e.is_tunnel:
			s2 += "\nPeople below: %d   (right-click ground or another entrance; U unloads here)" % game.tunnels.waiting_at(e, game.player_faction).size()
		elif e.is_crystal:
			s2 += "\nHeals living allies within %d tiles (+%.1f hp/s)" % [int(e.d["heal_radius"]), float(e.d["heal_per_sec"])]
		elif e.is_sensor:
			s2 += "\nDetects digging and tunnel movement within %d tiles" % int(e.d["detect_radius"])
		if e.build_left <= 0.0 and e.faction == game.player_faction and game.get("forts") != null:
			s2 += _growth(game.forts.info(e))
	else:
		if e.get("max_fuel") != null and e.max_fuel > 0.0:
			s2 += "\nFuel %d%%%s" % [int(e.fuel / e.max_fuel * 100.0), "  (refuelling)" if e.near_refuel else ("  OUT OF FUEL" if e.immobile else "")]
		if e.get("state_name") != null:
			s2 += "\nSpeed %.1f   Sight %d   Height %d   [%s]" % [e.speed_now(), int(e.sight), e.ground_level(), e.state_name]
			var st: Array = []
			if e.aura_stacks > 0:
				st.append("post aura x%d" % e.aura_stacks)
			if e.in_cmd_aura and e.disrupt_t <= 0.0:
				st.append("commander uplink")
			if e.disrupt_t > 0.0:
				st.append("UPLINK LOST %ds" % int(e.disrupt_t))
			if e.elixir_t > 0.0:
				st.append("elixir %ds" % int(e.elixir_t))
			if e.curse_t > 0.0:
				st.append("CURSED")
			if e.heal_src != null and is_instance_valid(e.heal_src):
				st.append("crystal healing")
			if e.plant_t > 0.0:
				st.append("planting %.0fs" % e.plant_t)
			var ft: int = 0 if e.underground else game.map.feature[game.map.idx(e.cell)]      # below, cells lie off the surface map
			if e.kind == "infantry" and ft != 0:
				st.append(["", "in a foxhole", "in a trench", "in a crater"][ft])
			for a in e.ability_cd:
				st.append("%s %s" % [a, "ready" if e.ability_cd[a] <= 0.0 else "%ds" % int(ceil(e.ability_cd[a]))])
			if not st.is_empty():
				s2 += "\n" + ", ".join(st)
	return s2

func _on_end(w: String) -> void:
	end_panel = ColorRect.new()
	end_panel.color = Color(0, 0, 0, 0.6)
	end_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	end_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(end_panel)
	var page := _page(end_panel)
	var l := Label.new()
	var pf: String = game.player_faction
	if pf == "":
		l.text = "%s WINS" % str(Data.factions[w]["name"]).to_upper()
	else:
		l.text = "VICTORY" if w == pf else "DEFEAT"
	l.add_theme_font_size_override("font_size", 40)
	l.add_theme_color_override("font_color", Color(str(Data.factions[w]["color"])).lightened(0.3))
	l.position = Vector2(0, 190)
	l.size = Vector2(960, 60)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	page.add_child(l)
	var l2 := Label.new()
	var fsw: RefCounted = game.factions[w]
	l2.text = "%s HQ destroyed after %d:%02d.   F5: play again" % [Data.factions[Data.other(w)]["name"], int(game.time) / 60, int(game.time) % 60]
	l2.text += "\n%s lost %d units and %d posts." % [Data.factions[w]["name"], fsw.stats["units_lost"], fsw.stats["posts_lost"]]
	l2.position = Vector2(0, 250)
	l2.size = Vector2(960, 40)
	l2.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	page.add_child(l2)
