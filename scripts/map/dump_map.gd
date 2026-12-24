extends SceneTree
## tools/godot.sh -s scripts/map/dump_map.gd  ->  writes data/map_skirmish.json (the map description
## the World agent builds from; same content as GameMap.describe()).

var _done := false

func _process(_dt: float) -> bool:
	if _done:
		return true
	_done = true
	var m: Node3D = load("res://scripts/map/game_map.gd").new()
	m.generate(20261222)
	var f := FileAccess.open("res://data/map_skirmish.json", FileAccess.WRITE)
	f.store_string(m.describe_json())
	f.close()
	print("map written: ", m.describe().keys())
	m.free()
	return true
