extends Control
## On-screen navigation control for touch devices.
##
## `kind = "stick"` is a thumbstick: `value` is the knob offset in [-1, 1] on
## each axis, with a small dead zone and a smooth response curve, and returns
## to zero on release. `kind = "hold"` is a press-and-hold button whose
## `value.y` is `direction` while held (used for rise/sink).
##
## Each control tracks its own touch index, so the move stick, the look stick
## and a hold button can be used with different fingers at the same time.
## Emulated mouse events are ignored (touch already drives the control); a real
## mouse still works on desktop.

signal value_changed(value: Vector2)

const DEAD_ZONE := 0.14
const BASE_COLOR := Color(0.063, 0.063, 0.063, 0.46)
const RING_COLOR := Color(1.0, 1.0, 1.0, 0.30)
const KNOB_COLOR := Color(1.0, 1.0, 1.0, 0.72)
const KNOB_ACTIVE := Color(1.0, 1.0, 1.0, 0.92)

var kind := "stick"
## Thumbstick travel radius in dp. The control is sized to fit it.
var radius := 54.0
## For `kind = "hold"`: the value reported while pressed (+1 up, -1 down).
var direction := 1.0
## Short glyph name drawn in the middle: "move", "look", "up" or "down".
var glyph := ""

var value := Vector2.ZERO
var _touch_index := -1
var _mouse_held := false


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE


func _ready() -> void:
	_apply_size()


func configure(p_kind: String, p_radius: float, p_glyph: String = "", p_direction: float = 1.0) -> void:
	kind = p_kind
	radius = p_radius
	glyph = p_glyph
	direction = p_direction
	_apply_size()
	queue_redraw()


func _apply_size() -> void:
	var side := radius * 2.0 + 20.0 if kind == "stick" else radius * 2.0
	custom_minimum_size = Vector2(side, side)
	size = custom_minimum_size


func is_held() -> bool:
	return _touch_index != -1 or _mouse_held


func release() -> void:
	var was_active := is_held() or value != Vector2.ZERO
	_touch_index = -1
	_mouse_held = false
	value = Vector2.ZERO
	queue_redraw()
	if was_active:
		value_changed.emit(value)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		release()


## Map a local point to the stick value. Exposed for tests and for callers
## that feed synthetic positions.
func value_for_point(point: Vector2) -> Vector2:
	if kind != "stick":
		return Vector2(0.0, direction)
	var offset := point - size * 0.5
	var travel := maxf(1.0, radius)
	var raw := offset / travel
	var length := raw.length()
	if length <= DEAD_ZONE:
		return Vector2.ZERO
	var clamped := minf(length, 1.0)
	# Re-map past the dead zone and square it so small thumb movements give
	# fine control and the rim still reaches full speed.
	var t := (clamped - DEAD_ZONE) / (1.0 - DEAD_ZONE)
	return raw / length * (t * t * 0.55 + t * 0.45)


func press_at(point: Vector2) -> void:
	value = value_for_point(point)
	queue_redraw()
	value_changed.emit(value)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION:
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed and _touch_index == -1 and not _mouse_held:
			_touch_index = touch.index
			press_at(touch.position)
			accept_event()
		elif not touch.pressed and touch.index == _touch_index:
			release()
			accept_event()
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _touch_index:
			if kind == "stick":
				press_at(drag.position)
			accept_event()
	elif event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index != MOUSE_BUTTON_LEFT:
			return
		if button.pressed and _touch_index == -1:
			_mouse_held = true
			press_at(button.position)
		elif not button.pressed and _mouse_held:
			release()
		accept_event()
	elif event is InputEventMouseMotion and _mouse_held:
		if kind == "stick":
			press_at((event as InputEventMouseMotion).position)
		accept_event()


func _draw() -> void:
	var center := size * 0.5
	var held := is_held()
	if kind == "stick":
		draw_circle(center, radius + 8.0, BASE_COLOR)
		draw_arc(center, radius + 8.0, 0.0, TAU, 48, RING_COLOR, 1.5, true)
		var knob_r := radius * 0.42
		var knob := center + _knob_offset()
		draw_circle(knob, knob_r, KNOB_ACTIVE if held else KNOB_COLOR)
		_draw_glyph(knob, knob_r * 0.55, Color(0.08, 0.08, 0.08, 0.85))
	else:
		draw_circle(center, radius, Color(1, 1, 1, 0.30) if held else BASE_COLOR)
		draw_arc(center, radius, 0.0, TAU, 40, RING_COLOR, 1.5, true)
		_draw_glyph(center, radius * 0.46, KNOB_ACTIVE)


func _knob_offset() -> Vector2:
	if value == Vector2.ZERO:
		return Vector2.ZERO
	# Draw the knob where the finger is (pre-curve), capped at the rim.
	var length := value.length()
	var t := clampf((sqrt(0.2025 + 2.2 * length) - 0.45) / 1.1, 0.0, 1.0)
	var travel := DEAD_ZONE + t * (1.0 - DEAD_ZONE)
	return value / length * travel * radius


func _draw_glyph(center: Vector2, extent: float, color: Color) -> void:
	match glyph:
		"up":
			draw_colored_polygon(PackedVector2Array([
				center + Vector2(0, -extent), center + Vector2(extent, extent * 0.6),
				center + Vector2(-extent, extent * 0.6)]), color)
		"down":
			draw_colored_polygon(PackedVector2Array([
				center + Vector2(0, extent), center + Vector2(extent, -extent * 0.6),
				center + Vector2(-extent, -extent * 0.6)]), color)
		"move":
			for dir in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
				var tip: Vector2 = center + dir * extent
				var side: Vector2 = Vector2(-dir.y, dir.x) * extent * 0.38
				var back: Vector2 = center + dir * extent * 0.5
				draw_colored_polygon(PackedVector2Array([tip, back + side, back - side]), color)
		"look":
			draw_arc(center, extent * 0.8, 0.0, TAU, 24, color, 2.0, true)
			draw_circle(center, extent * 0.3, color)
