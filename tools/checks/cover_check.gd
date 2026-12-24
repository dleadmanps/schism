extends Node
## Cover props: same list for the same seed, and a trunk only protects from its far side.
## Run: tools/godot.sh res://tools/checks/cover_check.tscn
const GameMap = preload("res://scripts/map/game_map.gd")
const Cover = preload("res://scripts/units/cover.gd")

func _ready() -> void:
	var a: Node3D = GameMap.new()
	var b: Node3D = GameMap.new()
	a.generate(20261222)
	b.generate(20261222)
	var n := {}
	for p in a.props:
		n[p["kind"]] = int(n.get(p["kind"], 0)) + 1
	print("PASS" if a.props == b.props else "FAIL", "  same props twice  ", n)
	for p in a.props:
		var g: Vector2 = p["pos"]
		if p["kind"] != "tree" or a.terr(a.cell_of(g)) != "grass" or a.cover_near(g, 1.5).size() > 1:
			continue
		var s := g + Vector2(-0.45, 0)
		var m := [Cover.mult_at(a, g + Vector2(6, 0), s), Cover.mult_at(a, s + Vector2(0, 6), s), Cover.mult_at(a, s - Vector2(6, 0), s)]
		a.clear_trees(g, 0.5)
		m.append(Cover.mult_at(a, g + Vector2(6, 0), s))
		print("PASS" if m[0] < 1.0 and m[1] == 1.0 and m[2] == 1.0 and m[3] == 1.0 else "FAIL", "  tree: behind, flanked, wrong side, felled  ", m)
		break
	a.free()
	b.free()
	get_tree().quit()
