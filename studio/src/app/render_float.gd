extends "res://src/app/float_panel.gd"
## The Render float. The editor mounts the one RenderPanel instance and
## supplies its action set while the float is open.


func _float_id() -> String:
	return "render_float"


func _float_title() -> String:
	return "Render"
