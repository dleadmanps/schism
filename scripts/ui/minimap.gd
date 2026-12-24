extends Control
## Iso minimap: terrain, fog, entities. Click to move the camera.

var game: Node
var terr_tex: ImageTexture
var fog_img: Image
var fog_tex: ImageTexture
var _t := 0.0
const XF := Transform2D(Vector2(1, 0.5), Vector2(-1, 0.5), Vector2(66, 2))

var _held := {}                      # stronghold -> its owner as the player last saw it
var _known := PackedByteArray()      # last owner of each cell the player has seen (0 neutral, 1 unbound, 2 concord, 255 unseen)

func _ready() -> void:
	fog_img = Image.create(64, 64, false, Image.FORMAT_RGBA8)
	fog_tex = ImageTexture.create_from_image(fog_img)
	if game.view_faction == "":
		_known = game.map.biome.duplicate()
	else:
		_known.resize(4096)
		_known.fill(255)
	terr_tex = ImageTexture.create_from_image(_terrain())

## Terrain colours washed with the owner's colour. This is the only place that marks ownership; in the 3D view the
## ground itself shows it.
func _terrain() -> Image:
	var map: Node3D = game.map
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	var wash := [Color.WHITE, Color(str(Data.factions["unbound"]["color"])), Color(str(Data.factions["concord"]["color"])).darkened(0.45)]
	for y in 64:
		for x in 64:
			var c := Color(str(Data.terrain["colors"][map.terr(Vector2i(x, y))]))
			c = c.lightened(0.08 * map.lvl(Vector2i(x, y)))
			var o: int = _known[y * 64 + x]
			if o == 1 or o == 2:
				c = c.lerp(wash[o], 0.42)
			img.set_pixel(x, y, c)
	return img

func _process(delta: float) -> void:
	_t -= delta
	if _t <= 0.0:
		_t = 0.5
		var vf: String = game.view_faction
		var owners: PackedByteArray = game.territory.grid if game.territory != null else game.map.biome
		var changed := false
		if vf != "":
			var fs: RefCounted = game.factions[vf]
			for i in 4096:
				if fs.vis[i] != 0 and _known[i] != owners[i]:
					_known[i] = owners[i]
					changed = true
				fog_img.set_pixel(i % 64, i / 64, Color(0, 0, 0, 0.0 if fs.vis[i] != 0 else (0.45 if fs.explored[i] != 0 else 0.92)))
			fog_tex.update(fog_img)
		elif _known != owners:
			_known = owners.duplicate()
			changed = true
		if changed:
			terr_tex.update(_terrain())
		queue_redraw()

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.55))
	draw_set_transform_matrix(XF)
	draw_texture(terr_tex, Vector2.ZERO)
	if game.view_faction != "":
		draw_texture(fog_tex, Vector2.ZERO)
	for e in game.entities:
		var shown: bool = e.visible if not game.controller.below() else (e.visible or e.faction == game.view_faction or (e.is_building and e.seen_by.get(game.view_faction, false)))
		if not shown or e.faction == "" or e.get("is_stronghold") == true:
			continue
		var c := Color(str(Data.factions[e.faction]["color"])).lightened(0.25)
		if e.is_building:
			var s := 4.0 if e.is_hq else (3.0 if e.is_post or e.d.get("economy", false) else 1.5)
			draw_rect(Rect2(e.gpos - Vector2(s, s) * 0.5, Vector2(s, s)), c if e.active else Color(0.5, 0.5, 0.5))
		else:
			draw_rect(Rect2(e.gpos - Vector2(0.75, 0.75), Vector2(1.5, 1.5)), c)
	_tunnels()
	draw_set_transform_matrix(Transform2D.IDENTITY)
	for s in game.strongholds:
		if is_instance_valid(s):
			_stronghold(s)
	if game.controller != null:
		var g: Vector2 = game.controller.target_g()
		draw_arc(XF * g, 5.0, 0, TAU, 12, Color(1, 1, 1, 0.8), 1.0)

## Tunnels the player knows: his own whole, of the enemy's only the cells his sensors have found.
func _tunnels() -> void:
	var vf: String = game.view_faction
	for b in game.tunnels.bores:
		var own: bool = vf == "" or b["faction"] == vf
		for i in b["pts"].size():
			if b["live"][i] != 0 and (own or b["found"][vf][i] != 0):
				draw_rect(Rect2(b["pts"][i] - Vector2(0.4, 0.4), Vector2(0.8, 0.8)), Color(0.98, 0.82, 0.4) if own else Color(1, 0.3, 0.25))

## Strongholds are landmarks: always shown, as a small tower in the colour of the owner the player knows of.
func _stronghold(s: Node) -> void:
	var vf: String = game.view_faction
	if vf == "" or s.faction == vf or _held.get(s, "") == vf or game.factions[vf].vis[game.map.idx(s.cell)] != 0:
		_held[s] = s.faction
	var by: String = _held.get(s, "")
	var col := Color(0.93, 0.9, 0.8) if by == "" else Color(str(Data.factions[by]["color"])).lightened(0.25)
	var p: Vector2 = XF * s.gpos
	var pts := PackedVector2Array()
	for k in [Vector2(-4, 4), Vector2(-4, -4), Vector2(-1.5, -4), Vector2(-1.5, -2), Vector2(1.5, -2), Vector2(1.5, -4), Vector2(4, -4), Vector2(4, 4)]:
		pts.append(p + k)
	draw_colored_polygon(pts, col)
	pts.append(pts[0])
	draw_polyline(pts, Color(0, 0, 0, 0.9), 1.0)

func _gui_input(ev: InputEvent) -> void:
	if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
		var g: Vector2 = XF.affine_inverse() * ev.position
		if g.x >= 0 and g.y >= 0 and g.x < 64 and g.y < 64:
			game.controller.center_on(g)
		accept_event()
