extends Control
## The Graph workspace's height splitter: a 44 dp hit row with a 1 px visible
## rule. Authored in `graph_workspace.tscn`; the workspace binds these signals
## so the canvas height stays a real, persisted setting. The rule itself is an
## ignored child so the whole row owns the drag.

signal drag_started(y: float)
signal drag_moved(y: float)
signal drag_finished(y: float)
signal drag_reset

var _pressed := false


## A stable basis: the pointer's viewport y, independent of this control moving
## under it while the canvas height changes mid-drag.
func _pointer_y(local_y: float) -> float:
	return get_global_rect().position.y + local_y


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.button_index != MOUSE_BUTTON_LEFT:
			return
		if mouse.pressed:
			if mouse.double_click:
				drag_reset.emit()
			else:
				_pressed = true
				drag_started.emit(_pointer_y(mouse.position.y))
		elif _pressed:
			_pressed = false
			drag_finished.emit(_pointer_y(mouse.position.y))
		accept_event()
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			if touch.double_tap:
				drag_reset.emit()
			else:
				_pressed = true
				drag_started.emit(_pointer_y(touch.position.y))
		elif _pressed:
			_pressed = false
			drag_finished.emit(_pointer_y(touch.position.y))
		accept_event()
	elif event is InputEventMouseMotion and _pressed:
		drag_moved.emit(_pointer_y((event as InputEventMouseMotion).position.y))
		accept_event()
	elif event is InputEventScreenDrag and _pressed:
		drag_moved.emit(_pointer_y((event as InputEventScreenDrag).position.y))
		accept_event()
