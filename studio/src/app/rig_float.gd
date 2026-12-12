extends "res://src/app/float_panel.gd"
## The Rig float. The editor mounts the one RigPanel instance and supplies its
## action set while the float is open.


func _float_id() -> String:
	return "rig_float"


func _float_title() -> String:
	return "Rig"
