extends SceneTree
func _init():
	print("LIMBO BT=", ClassDB.class_exists("BTPlayer"), " HSM=", ClassDB.class_exists("LimboHSM"))
	quit()
