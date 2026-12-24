extends Node3D
## The underground on screen (`game.xray`): cut-away earth with timbered, lamp-lit corridors. Tab switches, and it follows the
## selected men down and up. Everything here is picture only and is built and lit only while the view is open. See docs/TUNNELS.md.

const Level = preload("res://scripts/underground/level.gd")
const H := 3.0                        # height of the walls, metres
const TEX := "res://assets/terrain/tex/"
const N := Level.N
const CHUNK := Level.CHUNK

var game: Node
var active := false
var level: Node3D
var _root: Node3D
var _env: Environment
var _earth: ShaderMaterial
var _chunks := {}                     # Vector2i -> {node, props}
var _flat: MultiMeshInstance3D
var _dress: Node3D                    # frames, boards, lamps, ladders: made again when a tunnel changes
var _spoil: Array = []
var _dress_v := -1
var _plan: ImageTexture
var _plan_t := 0.0
var _marks: ImageTexture
var _marks_key := 0
var _names: Array = []
var _mats := {}
var _meshes := {}
var _fac := "?"                       # the side whose knowledge is shown
var _sel_key := 0
var _was_below := false
var _manual := false
var _button: Button

func _ready() -> void:
	_root = Node3D.new()
	_root.visible = false
	add_child(_root)

func _setup() -> void:
	level = game.tunnels.level
	_env = Environment.new()
	_env.background_mode = Environment.BG_COLOR
	_env.background_color = Color(0.012, 0.009, 0.007)
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_color = Color(0.74, 0.70, 0.72)
	_env.ambient_light_energy = 0.55
	_env.tonemap_mode = Environment.TONE_MAPPER_AGX
	_env.tonemap_exposure = 1.3
	_env.tonemap_white = 5.0
	_env.ssao_enabled = true
	_env.ssao_radius = 1.4
	_env.ssao_intensity = 2.6
	_env.glow_enabled = true
	_env.glow_intensity = 0.7
	_env.glow_hdr_threshold = 1.2
	_env.adjustment_enabled = true
	_env.adjustment_contrast = 1.08
	_take_marks()
	_earth.set_shader_parameter("mud_col", load(TEX + "mud_alb_h.png"))
	_earth.set_shader_parameter("mud_nrm", load(TEX + "mud_nrm_r.png"))
	_earth.set_shader_parameter("rock_col", load(TEX + "rock_alb_h.png"))
	_earth.set_shader_parameter("rock_nrm", load(TEX + "rock_nrm_r.png"))
	_earth.set_shader_parameter("floor_y", Level.FLOOR)
	_plan = ImageTexture.create_from_image(Image.create(64, 64, false, Image.FORMAT_RGBA8))
	_earth.set_shader_parameter("plan", _plan)
	# weak light from the upper left of the screen: it gives every man and beam a shadow on the floor
	var fill := DirectionalLight3D.new()
	fill.light_color = Color(0.80, 0.86, 1.0)
	fill.light_energy = 0.42
	fill.shadow_enabled = true
	fill.shadow_blur = 1.6
	fill.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	fill.look_at_from_position(Vector3(-0.25, 1.0, 0.45), Vector3.ZERO, Vector3.UP)
	fill.name = "Fill"
	_root.add_child(fill)
	_dress = Node3D.new()
	_root.add_child(_dress)
	_make_meshes()
	_flat = MultiMeshInstance3D.new()
	_flat.multimesh = MultiMesh.new()
	_flat.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_flat.multimesh.mesh = _tile()
	_flat.material_override = _earth
	_flat.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_root.add_child(_flat)

## The floor shows the blood layer of the tunnels. Bound at the start of the match, not when the view is first opened: before that,
## marks down there would be plain decals.
func _take_marks() -> void:
	if _earth != null:
		return
	_earth = ShaderMaterial.new()
	_earth.shader = load("res://scripts/underground/earth.gdshader")
	if is_instance_valid(World.stains):
		World.stains.bind(_earth, true)

# ------------------------------------------------------------------ switching
func toggle() -> void:
	_manual = true
	set_active(not active)

func set_active(on: bool) -> void:
	if on == active or game.controller == null:
		return
	var at: Vector2 = game.controller.target_g()
	if on and level == null:
		_setup()
	active = on
	game.world_root.visible = not on
	if game.fog_view != null:
		game.fog_view.visible = (not on) and game.view_faction != ""
	if is_instance_valid(World.sun):
		World.sun.visible = not on
	_root.visible = on
	game.controller.cam.environment = _env if on else null
	game.controller.set_mode("")
	game.controller.center_on(at)
	if on:
		if _fac != game.view_faction:
			_fac = game.view_faction
			for c in _chunks:
				level.dirty[c] = true
			_dress_v = -1
		_plan_t = 0.0
		_update(1 << 20)
	game.refresh_visibility()

## Which entities are drawn while the underground is shown. Entrances appear as ladders.
func shows(e: Node) -> bool:
	return not e.is_building and e.underground and (game.view_faction == "" or game.tunnels.visible_below(game.view_faction, e))

## Is this place lit up in the picture now (for effects)?
func shows_place(g: Vector2) -> bool:
	return active and level.knows(game.view_faction, g)

## The camera follows the men: when most of the selected ones, seen on screen, go below, the view does; and back up with them.
func _follow() -> void:
	var us: Array = game.controller.sel_units()
	var key := 0
	var low := 0
	var mid := Vector3.ZERO
	for u in us:
		key += u.get_instance_id() % 1000003
		low += int(u.underground)
		mid += u.position / us.size()
	var below := low * 2 > us.size()
	if us.is_empty() or (key != _sel_key and absi(us.size() - _n_sel) != 1):
		_manual = false
	elif below != _was_below and below != active and not _manual:
		var s := get_viewport().get_visible_rect().size
		var g := Vector2(mid.x, mid.z)
		var c: Vector3 = game.controller.target
		if g.distance_to(Vector2(c.x, c.z)) < game.controller.cam.size * 0.9 * maxf(1.0, s.x / s.y):
			set_active(below)
	_sel_key = key
	_n_sel = us.size()
	_was_below = below

var _n_sel := 0

func _process(dt: float) -> void:
	if game.controller == null or game.tunnels == null or not game.started:
		return
	if _earth == null and game.visuals:
		_take_marks()
	if game.player_faction != "":
		_follow()
	_label()
	if not active:
		return
	_plan_t -= dt
	_update(2)
	_spoil_heaps()
	for e in game.entities:
		var v := shows(e)
		if e.visible != v:
			e.visible = v

func _label() -> void:
	if game.hud == null or game.player_faction == "":
		return
	if _button == null:
		_button = Button.new()
		_button.focus_mode = Control.FOCUS_NONE
		_button.add_theme_font_size_override("font_size", 11)
		_button.pressed.connect(toggle)
		_button.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
		_button.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_button.offset_top = 26.0
		game.hud.add_child(_button)
	var n := 0
	for u in game.tunnels.inside:
		n += int(u.alive and u.faction == game.player_faction)
	_button.visible = active or n > 0
	var t := "Underground      back to the surface [Tab]" if active else "%d below      show the underground [Tab]" % n
	if _button.text != t:
		_button.text = t

# ------------------------------------------------------------------ keeping the picture up to date
func _update(most: int) -> void:
	if _plan_t <= 0.0:
		_plan_t = 2.0
		_draw_plan()
	var made := false
	for c in level.dirty.keys():
		if most <= 0:
			break
		level.dirty.erase(c)
		_build_chunk(c)
		made = true
		most -= 1
	if made or _flat.multimesh.instance_count == 0:
		_place_tiles()
	if _dress_v != game.tunnels.version:
		_dress_v = game.tunnels.version
		_furnish()

const PLAN := {"road": Color(0.62, 0.52, 0.38), "bridge": Color(0.70, 0.55, 0.35), "water": Color(0.10, 0.30, 0.50), "river": Color(0.10, 0.30, 0.50), "ford": Color(0.25, 0.40, 0.48),
	"forest": Color(0.10, 0.20, 0.08), "mountain": Color(0.42, 0.42, 0.44), "ruins": Color(0.50, 0.42, 0.36), "town": Color(0.50, 0.42, 0.36)}

## The surface as a map in dim colours: ground, water, roads, woods, buildings the player knows.
func _draw_plan() -> void:
	var map: Node3D = game.map
	var vf: String = game.view_faction
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			var tr: String = map.terr(Vector2i(x, y))
			var c: Color = PLAN.get(tr, Color(0.20, 0.17, 0.12))
			c = c.lightened(0.06 * map.lvl(Vector2i(x, y)))
			if vf != "" and game.factions[vf].explored[map.idx(Vector2i(x, y))] == 0:
				c = c.darkened(0.75)
			img.set_pixel(x, y, c)
	_plan.update(img)
	_draw_marks()

const PX := 16                        # texels of the building plan per map cell

## The buildings above that the player knows, drawn like on a site plan: true size, a sign for each kind, the owner's colour, a name.
func _draw_marks() -> void:
	var vf: String = game.view_faction
	var bs: Array = game.entities.filter(func(e: Node) -> bool: return e.is_building and e.alive and not e.is_tunnel and not e.is_crystal and (vf == "" or e.faction == vf or e.seen_by.get(vf, false) or (e.id == "stronghold" and game.factions[vf].explored[game.map.idx(e.cell)] != 0)))
	var key := hash(bs.map(func(e: Node) -> Array: return [e.eid, e.faction, level.open_at(e.gpos)]))
	if key == _marks_key:
		return
	_marks_key = key
	var img := Image.create(64 * PX, 64 * PX, false, Image.FORMAT_RGBA8)
	for l in _names:
		l.queue_free()
	_names.clear()
	for e in bs:
		var col: Color = Color(str(Data.factions[e.faction]["color"])) if e.faction != "" else Color(0.85, 0.82, 0.74)
		var r := int(e.d.get("footprint", 0))
		var o: Vector2i = (e.cell - Vector2i(r, r)) * PX
		var s := (2 * r + 1) * PX
		if e.is_barricade:
			img.fill_rect(Rect2i(o + Vector2i(3, 3), Vector2i(PX - 6, PX - 6)), Color(col, 0.35))
			continue
		var body := Color(col, 0.30)
		var ink := Color(col, 1.0)
		img.fill_rect(Rect2i(o, Vector2i(s, s)), body)
		if e.d.get("economy", false):
			if e.faction == "unbound":              # a field with its furrows
				_frame_px(img, o, s, 1, ink)
				for k in range(5, s - 4, 6):
					img.fill_rect(Rect2i(o + Vector2i(4, k), Vector2i(s - 8, 2)), ink)
			else:                                   # racks in rows
				_frame_px(img, o, s, 1, ink)
				for y in 3:
					for x in 3:
						img.fill_rect(Rect2i(o + Vector2i(5 + x * 14, 5 + y * 14), Vector2i(10, 7)), ink)
			_name(e, r, col)
			continue
		_frame_px(img, o, s, 2 if r > 0 else 1, ink)
		if e.is_hq:                                 # a house in a yard
			_frame_px(img, o + Vector2i(6, 6), s - 12, 1, ink)
			img.fill_rect(Rect2i(o + Vector2i(s / 2 - 8, s / 2 - 8), Vector2i(16, 16)), ink)
		elif e.id == "stronghold":                  # a fort with four corner towers and its gun
			for q in [Vector2i(-3, -3), Vector2i(s - 9, -3), Vector2i(-3, s - 9), Vector2i(s - 9, s - 9)]:
				img.fill_rect(Rect2i(o + q, Vector2i(12, 12)), ink)
			_frame_px(img, o + Vector2i(s / 2 - 7, s / 2 - 7), 14, 3, ink)
		elif e.is_post:                             # one cell only, so its sign stands on it: a flag, or a mast that sends
			var sign_ := _post_sign(e.faction, col)
			img.blend_rect(sign_, Rect2i(Vector2i.ZERO, sign_.get_size()), o + Vector2i(s, s) / 2 - sign_.get_size() / 2)
		_name(e, r, col)
	img.generate_mipmaps()
	if _marks == null:
		_marks = ImageTexture.create_from_image(img)
		_earth.set_shader_parameter("marks", _marks)
	else:
		_marks.update(img)

const SIGN := 5 * PX
var _signs := {}

## The sign of a post, drawn so that it stands upright for the camera (which looks along the diagonal of the map). Made once.
func _post_sign(f: String, col: Color) -> Image:
	if _signs.has(f):
		return _signs[f]
	var img := Image.create(SIGN, SIGN, false, Image.FORMAT_RGBA8)
	var ink := col.lightened(0.3)
	for y in SIGN:
		for x in SIGN:
			var g := (Vector2(x, y) + Vector2(0.5, 0.5)) / PX - Vector2(2.5, 2.5)
			var p := Vector2(g.x - g.y, (g.x + g.y) * 0.577) * 0.7071      # right and down on the screen, in cells
			var d := _seg(p, Vector2.ZERO, Vector2(0, -1.4)) - 0.055
			if f == "unbound":
				var q := (p - Vector2(0.46, -1.13)).abs() - Vector2(0.44, 0.27)
				var cloth := maxf(maxf(q.x, q.y), 0.36 - absf(p.y + 1.13) * 1.2 - (0.9 - p.x))      # a notch at the loose end
				d = minf(d, cloth)
			else:
				d = minf(d, minf(_seg(p, Vector2(0, -0.75), Vector2(-0.32, 0.0)), _seg(p, Vector2(0, -0.75), Vector2(0.32, 0.0))) - 0.045)
				var t := p - Vector2(0, -1.4)
				d = minf(d, t.length() - 0.13)
				if absf(t.y) < absf(t.x):
					d = minf(d, minf(absf(t.length() - 0.42), absf(t.length() - 0.74)) - 0.055)
			var a := clampf(0.5 - d * PX, 0.0, 1.0)
			if a > 0.0:
				img.set_pixel(x, y, Color(ink, a))
	_signs[f] = img
	return img

func _seg(p: Vector2, a: Vector2, b: Vector2) -> float:
	return p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b))

func _frame_px(img: Image, o: Vector2i, s: int, w: int, c: Color) -> void:
	for q in [Rect2i(o, Vector2i(s, w)), Rect2i(o + Vector2i(0, s - w), Vector2i(s, w)), Rect2i(o, Vector2i(w, s)), Rect2i(o + Vector2i(s - w, 0), Vector2i(w, s))]:
		img.fill_rect(q, c)

## Its name below the plan, only over solid earth: never across a corridor.
func _name(e: Node, r: int, col: Color) -> void:
	var g: Vector2 = e.gpos + Vector2(r + 0.9, r + 0.9)
	if level.open_at(g) or level.open_at(g + Vector2(0.8, -0.8)) or level.open_at(g - Vector2(0.8, -0.8)):
		return
	var l := Label3D.new()
	l.text = e.d["name"]
	l.font_size = 40
	l.pixel_size = 0.028
	l.outline_size = 0
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.shaded = false
	l.modulate = Color(col.lerp(Color(0.8, 0.75, 0.65), 0.4), 0.30)
	l.position = level.g2s(g) + Vector3.ONE * (H + 1.6)      # the plan lies where the camera shows the surface, see earth.gdshader
	_root.add_child(l)
	_names.append(l)

func _tile() -> ArrayMesh:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	var s := float(CHUNK)
	a[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(0, H, 0), Vector3(s, H, 0), Vector3(s, H, s), Vector3(0, H, s)])
	a[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	a[Mesh.ARRAY_COLOR] = PackedColorArray([Color(1, 0, 1), Color(1, 0, 1), Color(1, 0, 1), Color(1, 0, 1)])
	a[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	return m

## Plain earth wherever nothing is dug, and beyond the edge of the map.
func _place_tiles() -> void:
	var at: Array = []
	for y in range(-7, Level.CHUNKS + 7):
		for x in range(-7, Level.CHUNKS + 7):
			if not _chunks.has(Vector2i(x, y)):
				at.append(Vector3(x * CHUNK, Level.FLOOR, y * CHUNK))
	_flat.multimesh.instance_count = at.size()
	for i in at.size():
		_flat.multimesh.set_instance_transform(i, Transform3D(Basis.IDENTITY, at[i]))

# ------------------------------------------------------------------ the earth
const M := 5                          # points of margin on the low sides: what lies behind decides how high a wall may stand
const W := CHUNK + M + 2

## Marching squares over the points of the chunk. A wall may hide the floor behind it only up to its foot: near walls are cut down
## and rise again with the distance, far walls stand at full height.
func _build_chunk(c: Vector2i) -> void:
	if _chunks.has(c):
		_chunks[c].queue_free()
		_chunks.erase(c)
	var x0 := c.x * CHUNK - M
	var y0 := c.y * CHUNK - M
	var know: Variant = null if _fac == "" else level.known[_fac]
	var f: PackedFloat32Array = level.field
	var s := PackedFloat32Array()     # distance to the wall in metres, below 0: dug
	s.resize(W * W)
	var any := false
	for y in W:
		for x in W:
			var px := x0 + x
			var py := y0 + y
			var v := 4.0
			if px >= 0 and py >= 0 and px < N and py < N:
				var i := py * N + px
				if know == null or know[i] != 0:
					v = minf(4.0, f[i] * 4.0)
			s[y * W + x] = v
			any = any or v < 0.0
	if not any:
		return
	# height a wall may have at every point, from what lies behind it (up to 4 points towards the back of the picture)
	var cap := PackedFloat32Array()
	cap.resize(W * W)
	for y in range(M - 1, W):
		for x in range(M - 1, W):
			var i := y * W + x
			var h := H
			for k in 4:
				var a := s[i - k * (W + 1)]
				var b := s[i - (k + 1) * (W + 1)]
				h = minf(h, minf(k + 0.2 + 4.0 * maxf(0.0, (a + b) * 0.5 + 0.45), k + 0.7 + 4.0 * maxf(0.0, b + 0.45)))
			cap[i] = h
	var vs := PackedVector3Array()
	var ns := PackedVector3Array()
	var cs := PackedColorArray()
	var ids := PackedInt32Array()
	var walls: Array = []             # [place, direction into the corridor, height]
	for y in range(M, M + CHUNK):
		for x in range(M, M + CHUNK):
			var q := [Vector2i(x, y), Vector2i(x + 1, y), Vector2i(x + 1, y + 1), Vector2i(x, y + 1)]
			var inn: Array = []       # corners of the floor: [x, z, height of the wall there (-1: inside)]
			var out: Array = []
			var cross: Array = []
			for k in 4:
				var a: Vector2i = q[k]
				var b: Vector2i = q[(k + 1) % 4]
				var ia := a.y * W + a.x
				var ib := b.y * W + b.x
				var sa := s[ia]
				var sb := s[ib]
				(inn if sa < 0.0 else out).append([Vector2(a), cap[ia], sa])
				if (sa < 0.0) != (sb < 0.0):
					var t := sa / (sa - sb)
					var p := Vector2(a).lerp(Vector2(b), t)
					var h := lerpf(cap[ia], cap[ib], t)
					# the cap of a dug point counts itself; the wall takes the value of the point in the earth, eased
					h = lerpf(h, cap[ib] if sa < 0.0 else cap[ia], 0.75)
					var e := [p, h, 0.0]
					inn.append(e)
					out.append(e)
					cross.append([e, sa < 0.0])
			if inn.size() >= 3:
				var b0 := vs.size()
				for e in inn:
					vs.append(Vector3(e[0].x - M, 0.0, e[0].y - M))
					ns.append(Vector3.UP)
					cs.append(Color(clampf(0.5 - e[2] * 0.6, 0.0, 1.0), 0, 0))
				for k in range(1, inn.size() - 1):
					ids.append_array([b0, b0 + k, b0 + k + 1])
			if out.size() >= 3 and cross.size() != 4:
				_top(out, s, cap, vs, ns, cs, ids)
			elif cross.size() == 4:
				# two separate corners of earth
				for e in out:
					if e[2] > 0.0:
						var i2 := out.find(e)
						_top([out[i2 - 1], e, out[(i2 + 1) % out.size()]], s, cap, vs, ns, cs, ids)
			for k in cross.size():
				if cross[k][1]:
					var u: Array = cross[k][0]
					var v: Array = cross[(k + 1) % cross.size()][0]
					_wall(u, v, s, c, vs, ns, cs, ids, walls)
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = vs
	a[Mesh.ARRAY_NORMAL] = ns
	a[Mesh.ARRAY_COLOR] = cs
	a[Mesh.ARRAY_INDEX] = ids
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.material_override = _earth
	mi.position = Vector3(c.x * CHUNK, Level.FLOOR, c.y * CHUNK)
	_root.add_child(mi)
	_chunks[c] = mi
	_wall_props(mi, walls, c)

func _slope(s: PackedFloat32Array, p: Vector2) -> Vector2:
	var x := clampi(roundi(p.x), 1, W - 2)
	var y := clampi(roundi(p.y), 1, W - 2)
	var i := y * W + x
	return Vector2(s[i + 1] - s[i - 1], s[i + W] - s[i - W]) * 0.5

func _top(poly: Array, s: PackedFloat32Array, cap: PackedFloat32Array, vs: PackedVector3Array, ns: PackedVector3Array, cs: PackedColorArray, ids: PackedInt32Array) -> void:
	var b0 := vs.size()
	for e in poly:
		var h: float = e[1]
		var g := _slope(cap, e[0])
		# lumpy where it is cut low, flat at full height (the tiles beside it are flat)
		var low := clampf((H - h) / H, 0.0, 1.0)
		vs.append(Vector3(e[0].x - M, h, e[0].y - M))
		ns.append(Vector3(-g.x * minf(1.0, low * 3.0), 1.0, -g.y * minf(1.0, low * 3.0)).normalized())
		cs.append(Color(1, 0, 1.0 - 0.65 * low))
	for k in range(1, poly.size() - 1):
		ids.append_array([b0, b0 + k, b0 + k + 1])

const ROWS := [[0.0, -0.22, 0.45], [0.12, -0.04, 0.6], [0.45, 0.10, 0.9], [0.8, 0.05, 1.0], [1.0, 0.0, 1.0]]      # share of the height, metres into the earth, light

func _wall(u: Array, v: Array, s: PackedFloat32Array, c: Vector2i, vs: PackedVector3Array, ns: PackedVector3Array, cs: PackedColorArray, ids: PackedInt32Array, walls: Array) -> void:
	var b0 := vs.size()
	for e in [u, v]:
		var g := _slope(s, e[0])
		g = g.normalized() if g != Vector2.ZERO else Vector2.RIGHT
		var w: Vector2 = Vector2(c * CHUNK) + e[0]
		for r in ROWS:
			var h: float = e[1] * r[0]
			var rough := 0.0 if r[0] == 0.0 or r[0] == 1.0 else (_noise(w * 0.8 + Vector2(h * 1.7, h)) - 0.5) * 0.5
			var p: Vector2 = e[0] + g * (r[1] * minf(1.0, e[1]) + rough * minf(1.0, e[1] * 0.6))
			vs.append(Vector3(p.x - M, h, p.y - M))
			ns.append(Vector3(-g.x, 0.25 if r[0] < 0.2 else -0.05, -g.y).normalized())
			cs.append(Color(r[2], 1, 0))
	var n := ROWS.size()
	for k in n - 1:
		ids.append_array([b0 + k, b0 + k + 1, b0 + n + k + 1, b0 + k, b0 + n + k + 1, b0 + n + k])
	var mid: Vector2 = (u[0] + v[0]) * 0.5
	var d := -_slope(s, mid).normalized()
	walls.append([Vector3(mid.x - M, 0.0, mid.y - M), Vector3(d.x, 0.0, d.y), (u[1] + v[1]) * 0.5])

func _noise(p: Vector2) -> float:
	var i := p.floor()
	var f := p - i
	f = f * f * (Vector2(3, 3) - 2.0 * f)
	return lerpf(lerpf(_h(i.x, i.y), _h(i.x + 1, i.y), f.x), lerpf(_h(i.x, i.y + 1), _h(i.x + 1, i.y + 1), f.x), f.y)

func _h(x: float, y: float) -> float:
	return fposmod(sin(x * 127.1 + y * 311.7) * 43758.5453, 1.0)

## Stones at the foot of the walls, roots hanging out of the tall ones.
func _wall_props(chunk: MeshInstance3D, walls: Array, c: Vector2i) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = c.x * 971 + c.y * 31 + 5
	var stones: Array = []
	var roots := [[], [], []]
	for w in walls:
		rng.seed = int(absf(w[0].x + c.x * CHUNK) * 37.0) * 7919 + int(absf(w[0].z + c.y * CHUNK) * 41.0)
		for i in rng.randi_range(0, 3):
			var size := rng.randf_range(0.05, 0.17) * (2.0 if rng.randf() < 0.12 else 1.0)
			var at: Vector3 = w[0] + w[1] * rng.randf_range(0.1, 0.75) + Vector3(rng.randf_range(-0.5, 0.5), size * 0.25, rng.randf_range(-0.5, 0.5))
			stones.append(Transform3D(Basis.from_euler(Vector3(rng.randf() * TAU, rng.randf() * TAU, 0)).scaled(Vector3(size, size * 0.8, size * 1.2)), at))
		if w[2] > 2.2 and rng.randf() < 0.34:
			var b := Basis(Vector3.UP, atan2(w[1].x, w[1].z)).scaled(Vector3.ONE * rng.randf_range(0.7, 1.25))
			roots[rng.randi() % 3].append(Transform3D(b, w[0] + Vector3(0, w[2] - 0.12, 0) - w[1] * 0.08))
	_multi(chunk, "stone", stones, "stone")
	for k in 3:
		_multi(chunk, "root%d" % k, roots[k], "root")

func _multi(parent: Node3D, mesh: String, at: Array, mat: String) -> MultiMeshInstance3D:
	if at.is_empty():
		return null
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _meshes[mesh]
	mm.instance_count = at.size()
	for i in at.size():
		mm.set_instance_transform(i, at[i])
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = _mats[mat]
	parent.add_child(mi)
	return mi

# ------------------------------------------------------------------ timber, boards, lamps, ladders
func _knows_point(b: Dictionary, i: int) -> bool:
	return b["live"][i] != 0 and (_fac == "" or b["found"][_fac][i] != 0)

func _furnish() -> void:
	for ch in _dress.get_children():
		ch.queue_free()
	var logs: Array = []
	var boards: Array = []
	var lamps: Array = []
	var irons: Array = []
	var glass: Array = []
	var ladders: Array = []
	for e in game.tunnels.entrances:
		if e.alive and (_fac == "" or e.faction == _fac or e.seen_by.get(_fac, false)):
			ladders.append(ladder(e.gpos))
	var fresh: Array = game.tunnels.jobs.map(func(j: Dictionary) -> Variant: return j["bore"])
	for b in game.tunnels.bores:
		var open: bool = fresh.any(func(q: Variant) -> bool: return q != null and is_same(q, b))
		var pts: PackedVector2Array = b["pts"]
		for i in pts.size():
			if not _knows_point(b, i):
				continue
			var p := pts[i]
			if pts.size() < 2:
				# a chamber: a lamp on a pole
				if b["r"] > 1.3:
					_lamp(p + Vector2(-0.8, 0.45), lamps, irons, glass, logs, true)
				continue
			var d := (pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]).normalized()
			var side := d.orthogonal()
			var f: float = level.field[level.idx(level.cell_of(p))]
			var yaw := atan2(d.x, d.y)
			# trodden boards along the middle, some missing
			for k in (5 if not open or i < pts.size() - 3 else 0):
				var r := _h(i * 3.1 + k, p.x * 7.0)
				if r > 0.86:
					continue
				var q: Vector2 = p + d * (k * 0.1 - 0.2)
				boards.append(Transform3D(Basis(Vector3.UP, yaw + (r - 0.43) * 0.22) * Basis(Vector3.RIGHT, (r - 0.4) * 0.06), level.g2s(q) + Vector3(side.x, 0, side.y) * (r - 0.43) * 0.35 + Vector3(0, 0.05, 0)))
			if f < -0.72 or i == 0 or i == pts.size() - 1:
				continue
			if ladders.any(func(l: Array) -> bool: return l[0].distance_to(p) < b["r"] + 0.25):
				continue                  # no timber or lamp in the ladder's place
			if i % 2 == 0:
				_frame(p, d, side, b["r"], logs)
			if i % 6 == 2:
				_lamp(p - side * (b["r"] - 0.14) * (1.0 if side.x + side.y > 0.0 else -1.0) + d * 0.12, lamps, irons, glass, logs, false)
	for l in ladders:
		_ladder(l, logs)
	_multi(_dress, "log", logs, "bark")
	var floor_boards := _multi(_dress, "board", boards, "board")
	if floor_boards != null and is_instance_valid(World.stains):
		floor_boards.material_overlay = World.stains.overlay_below
	_multi(_dress, "iron", irons, "iron")
	_multi(_dress, "glass", glass, "glass")
	for g in lamps:
		var l := OmniLight3D.new()
		l.position = g
		l.light_color = Color(1.0, 0.63, 0.30)
		l.light_energy = 3.4
		l.omni_range = 11.0
		l.omni_attenuation = 1.15
		l.light_specular = 0.4
		_dress.add_child(l)

## A log from a to b (metres).
func _log(a: Vector3, b: Vector3, r: float, logs: Array) -> void:
	var y := b - a
	var x := y.cross(Vector3(0.31, 0.2, 0.93)).normalized()
	logs.append(Transform3D(Basis(x * r, y, x.cross(y).normalized() * r), (a + b) * 0.5))

## Two posts, a cap and a brace on the tall side. The post on the near side is short, so that nobody is hidden behind it.
func _frame(p: Vector2, d: Vector2, side: Vector2, r: float, logs: Array) -> void:
	var tall := {}
	for sgn in [-1.0, 1.0]:
		var q: Vector2 = p + side * sgn * (r - 0.05)
		var f: float = level.field[level.idx(level.cell_of(q))]
		if f < -0.3:
			return                    # another corridor joins here
		tall[sgn] = side.x * sgn + side.y * sgn < 0.35
	var wob := (_h(p.x * 3.0, p.y * 5.0) - 0.5) * 0.12
	var tops := {}
	for sgn in [-1.0, 1.0]:
		var foot: Vector3 = level.g2s(p + side * sgn * (r - 0.05) + d * wob)
		var h := 2.55 if tall[sgn] else 1.0
		_log(foot, foot + Vector3(wob * 0.6, h, wob), 0.15, logs)
		tops[sgn] = foot + Vector3(wob * 0.6, 2.62, wob)
	if tall[-1.0] and tall[1.0]:
		_log(tops[-1.0].lerp(tops[1.0], -0.06), tops[-1.0].lerp(tops[1.0], 1.06), 0.16, logs)
	else:
		var t: float = -1.0 if tall[-1.0] else 1.0
		var end: Vector3 = tops[t].lerp(tops[-t], 0.30)
		_log(tops[t].lerp(tops[-t], -0.08), end, 0.16, logs)                          # sawn off by the cut
		_log(tops[t] - Vector3(0, 0.85, 0), tops[t].lerp(tops[-t], 0.2), 0.09, logs)

func _lamp(g: Vector2, lamps: Array, irons: Array, glass: Array, logs: Array, pole: bool) -> void:
	var at: Vector3 = level.g2s(g) + Vector3(0, 1.85, 0)
	if pole:
		_log(level.g2s(g) + Vector3(0.12, 0, 0), level.g2s(g) + Vector3(0.12, 2.2, 0), 0.08, logs)
	glass.append(Transform3D(Basis.IDENTITY, at))
	irons.append(Transform3D(Basis.IDENTITY, at + Vector3(0, 0.17, 0)))
	irons.append(Transform3D(Basis.IDENTITY.scaled(Vector3(1, 0.6, 1)), at - Vector3(0, 0.16, 0)))
	lamps.append(at + Vector3(0.25, 0.25, 0.25))

## Where the ladder of an entrance at `g` stands: [foot in map coordinates, direction to the wall it leans on]. It is the nearest
## wall of those at the back of the picture, and the foot is closer to it than a man can walk: nobody passes through it.
func ladder(g: Vector2) -> Array:
	var best := [g + Vector2(-0.62, -0.62), Vector2(-1, -1).normalized()]
	var bd := 1e9
	for k in LADDER_DIRS:
		var d: Vector2 = Vector2(k.x, k.y).normalized()
		var t := 0.0
		while t < 2.6 and level.field[level.idx(level.cell_of(g + d * t))] < -0.12:
			t += 0.05
		if t + k.z < bd and t < 2.6:
			bd = t + k.z
			best = [g + d * t, d]
	return best

const LADDER_DIRS := [Vector3(-1, -1, 0.0), Vector3(-1, -0.4, 0.05), Vector3(-0.4, -1, 0.05), Vector3(-1, 0, 0.15), Vector3(0, -1, 0.15), Vector3(-1, 0.6, 0.5), Vector3(0.6, -1, 0.5)]

func _ladder(l: Array, logs: Array) -> void:
	var foot: Vector3 = level.g2s(l[0])
	var to := Vector3(l[1].x, 0, l[1].y)
	var across := to.cross(Vector3.UP).normalized()
	var up := to * 0.55 + Vector3(0, 5.2, 0)
	for s in [-0.33, 0.33]:
		_log(foot + across * s, foot + across * s + up, 0.055, logs)
	for i in 12:
		var q := foot + up * ((i + 0.6) / 12.5)
		_log(q - across * 0.38, q + across * 0.38, 0.032, logs)
	# daylight falling through the hatch
	var day := SpotLight3D.new()
	day.position = foot + to * 0.2 + Vector3(0, 7.0, 0)
	day.rotation = Vector3(-PI * 0.5, 0, 0)
	day.light_color = Color(0.80, 0.90, 1.0)
	day.light_energy = 9.0
	day.spot_range = 10.0
	day.spot_angle = 17.0
	day.spot_angle_attenuation = 0.8
	_dress.add_child(day)
	var beam := MeshInstance3D.new()
	beam.mesh = _meshes["beam"]
	beam.material_override = _mats["beam"]
	beam.position = foot + Vector3(0, 2.9, 0)
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_dress.add_child(beam)

## Loose earth at every face being dug: it grows with the work and follows the diggers.
func _spoil_heaps() -> void:
	var n := 0
	for j in game.tunnels.jobs:
		if not j["started"] or not level.knows(_fac, j["head"]) or (_fac != "" and j["faction"] != _fac and j["revealed"] == 0):
			continue
		var d: Vector2 = j["dir"]
		var side := d.orthogonal()
		for k in 2:
			if n >= _spoil.size():
				var mi := MeshInstance3D.new()
				mi.mesh = _meshes["heap"]
				mi.material_override = _earth
				_root.add_child(mi)
				_spoil.append(mi)
			var heap: MeshInstance3D = _spoil[n]
			var step := floorf(j["progress"] * 0.5) * 2.0
			var part := fposmod(j["progress"] * 0.5, 1.0)
			var g: Vector2 = j["head"] - d * (0.55 + (j["progress"] - step) + k * 0.7) + side * (0.30 if k == 0 else -0.34)
			heap.visible = j["progress"] > 0.6 + k and level.open_at(g)
			heap.position = level.g2s(g) - Vector3(0, 0.05, 0)
			heap.scale = Vector3.ONE * lerpf(0.9, 1.45, part) * (1.0 if k == 0 else 0.75)
			n += 1
	for i in range(n, _spoil.size()):
		_spoil[i].visible = false

# ------------------------------------------------------------------ meshes and materials
func _std(set_name: String, col: Color, scale_: float, rough: float = 1.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	var dir := "res://assets/env/tex/" + set_name
	m.albedo_texture = load(dir + "_col.jpg")
	m.albedo_color = col
	m.normal_enabled = true
	m.normal_texture = load(dir + "_nrm.jpg")
	m.normal_scale = 1.4
	m.roughness_texture = load(dir + "_rgh.jpg")
	m.roughness = rough
	m.uv1_scale = Vector3(1, 1, 1) * scale_
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return m

func _make_meshes() -> void:
	_mats["bark"] = _std("Bark014", Color(0.95, 0.80, 0.62), 1.0)
	_mats["board"] = _std("Planks037A", Color(0.80, 0.68, 0.55), 1.0)
	_mats["stone"] = _std("Rock030", Color(0.62, 0.54, 0.46), 0.5)
	_mats["root"] = _std("Bark012", Color(0.62, 0.48, 0.36), 1.0)
	var iron := StandardMaterial3D.new()
	iron.albedo_color = Color(0.09, 0.08, 0.075)
	iron.metallic = 0.7
	iron.roughness = 0.5
	_mats["iron"] = iron
	var gl := StandardMaterial3D.new()
	gl.albedo_color = Color(1.0, 0.7, 0.35)
	gl.emission_enabled = true
	gl.emission = Color(1.0, 0.62, 0.25)
	gl.emission_energy_multiplier = 7.0
	_mats["glass"] = gl
	var bm := StandardMaterial3D.new()
	bm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	bm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	bm.vertex_color_use_as_albedo = true
	bm.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mats["beam"] = bm
	var log_ := CylinderMesh.new()
	log_.top_radius = 0.92
	log_.bottom_radius = 1.0
	log_.height = 1.0
	log_.radial_segments = 10
	log_.rings = 1
	_meshes["log"] = log_
	var board := BoxMesh.new()
	board.size = Vector3(1.55, 0.05, 0.30)
	_meshes["board"] = board
	var ir := CylinderMesh.new()
	ir.top_radius = 0.05
	ir.bottom_radius = 0.12
	ir.height = 0.09
	ir.radial_segments = 10
	_meshes["iron"] = ir
	var gs := CylinderMesh.new()
	gs.top_radius = 0.075
	gs.bottom_radius = 0.085
	gs.height = 0.26
	gs.radial_segments = 10
	_meshes["glass"] = gs
	_meshes["stone"] = _lump(6, 8, 0.32, 3.0)
	_meshes["heap"] = _heap()
	for k in 3:
		_meshes["root%d" % k] = _root_mesh(k)
	_meshes["beam"] = _beam_mesh()

func _commit(v: PackedVector3Array, uv: PackedVector2Array, ids: PackedInt32Array, col: Variant = null) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in v.size():
		st.set_uv(uv[i])
		if col != null:
			st.set_color(col[i])
		st.add_vertex(v[i])
	for i in ids:
		st.add_index(i)
	st.generate_normals()
	st.generate_tangents()
	return st.commit()

## A rough stone.
func _lump(rings: int, seg: int, rough: float, freq: float) -> ArrayMesh:
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var ids := PackedInt32Array()
	for r in rings + 1:
		for s in seg + 1:
			var a := PI * r / rings
			var b := TAU * (s % seg) / seg
			var n := Vector3(sin(a) * cos(b), cos(a), sin(a) * sin(b))
			v.append(n * (1.0 - rough + 2.0 * rough * _noise(Vector2(n.x + n.y * 0.7, n.z - n.y * 0.6) * freq + Vector2(9, 4))))
			uv.append(Vector2(float(s) / seg * 2.0, float(r) / rings))
	for r in rings:
		for s in seg:
			var i := r * (seg + 1) + s
			ids.append_array([i, i + seg + 2, i + 1, i, i + seg + 1, i + seg + 2])
	return _commit(v, uv, ids)

func _heap() -> ArrayMesh:
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	var ids := PackedInt32Array()
	var n := 14
	for y in n + 1:
		for x in n + 1:
			var p := Vector2(x, y) / n * 2.0 - Vector2.ONE
			var h := maxf(0.0, 1.0 - p.length() * (0.92 + 0.3 * _noise(p * 2.2 + Vector2(3, 8))))
			v.append(Vector3(p.x * 1.05, h * 0.75 + (_noise(p * 7.0 + Vector2(20, 5)) - 0.5) * 0.12 * minf(1.0, h * 4.0), p.y * 0.85))
			uv.append(p)
			col.append(Color(0.62, 0.35, 0))
	for y in n:
		for x in n:
			var i := y * (n + 1) + x
			ids.append_array([i, i + 1, i + n + 2, i, i + n + 2, i + n + 1])
	return _commit(v, uv, ids, col)

## Thin roots growing out of a wall (towards +Z) and hanging down.
func _root_mesh(k: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 40 + k
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var ids := PackedInt32Array()
	for strand in 5 + k * 2:
		var p := Vector3(rng.randf_range(-0.55, 0.55), rng.randf_range(-0.25, 0.1), -0.05)
		var d := Vector3(rng.randf_range(-0.6, 0.6), -0.3, 0.8).normalized()
		var r0 := rng.randf_range(0.012, 0.045)
		var steps := rng.randi_range(5, 9)
		var b0 := v.size()
		for i in steps + 1:
			var r := r0 * (1.0 - 0.85 * i / steps)
			var x := d.cross(Vector3.UP).normalized()
			var z := d.cross(x).normalized()
			for s in 5:
				var a := TAU * s / 5.0
				v.append(p + (x * cos(a) + z * sin(a)) * r)
				uv.append(Vector2(s / 5.0, i * 0.4))
			p += d * rng.randf_range(0.12, 0.24)
			d = (d + Vector3(rng.randf_range(-0.45, 0.45), -0.55, rng.randf_range(-0.35, 0.12))).normalized()
		for i in steps:
			for s in 5:
				var a := b0 + i * 5 + s
				var b := b0 + i * 5 + (s + 1) % 5
				ids.append_array([a, b + 5, b, a, a + 5, b + 5])
	return _commit(v, uv, ids)

## Shaft of daylight: bright at the top, gone at the floor.
func _beam_mesh() -> ArrayMesh:
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	var ids := PackedInt32Array()
	for i in 25:
		var a := TAU * i / 24.0
		for t in 3:
			var r: float = [0.72, 0.85, 1.25][t]
			v.append(Vector3(cos(a) * r, [2.9, 1.2, -2.9][t], sin(a) * r))
			uv.append(Vector2.ZERO)
			col.append(Color(0.75, 0.88, 1.0, [0.0, 0.07, 0.0][t]))
	for i in 24:
		for t in 2:
			var k := i * 3 + t
			ids.append_array([k, k + 3, k + 4, k, k + 4, k + 1])
	return _commit(v, uv, ids, col)
