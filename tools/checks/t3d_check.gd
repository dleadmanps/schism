extends SceneTree
func _init():
	print("T3D=", ClassDB.class_exists("Terrain3D"), " LIMBO=", ClassDB.class_exists("BTPlayer"))
	quit()
