extends Control
## Motion tracking (beta): the clip view, Blender's Movie Clip Editor canvas.
##
## Shows the current clip frame with every visible track: pattern area
## (the tracked quad), search area and path for selected tracks, and the
## solved bundle reprojected into the frame (green within 3 px of the marker,
## red beyond). Touch: tap selects a marker (or, in Add mode, places a new
## one), dragging a marker moves and keys it, dragging empty space pans,
## two fingers pinch-zoom. Mouse: the same with the left button, wheel zoom,
## middle or right drag pans.

signal view_changed

const TrackingSystem = preload("res://src/core/tracking/tracking_system.gd")

const COLOR_TRACK := Color(0.42, 0.74, 1.0)
const COLOR_SELECTED := Color(1.0, 0.82, 0.28)
const COLOR_ACTIVE := Color(1.0, 0.95, 0.7)
const COLOR_DISABLED := Color(0.95, 0.35, 0.32)
const COLOR_LOCKED := Color(0.62, 0.62, 0.62)
const COLOR_PATH_BEFORE := Color(1.0, 0.36, 0.3, 0.85)
const COLOR_PATH_AFTER := Color(0.36, 0.62, 1.0, 0.85)
const COLOR_BUNDLE_GOOD := Color(0.35, 0.95, 0.45)
const COLOR_BUNDLE_BAD := Color(1.0, 0.3, 0.3)
const PATH_FRAMES := 20
const PICK_RADIUS := 28.0
const TAP_SLOP := 10.0
const MIN_ZOOM := 0.25
const MAX_ZOOM := 24.0

var tracking = null
## In Add mode a tap on empty clip places a new track.
var add_mode := false
## A tap on a marker adds it to the selection instead of replacing it.
var extend_select := false
## While a job runs, the view shows but does not edit.
var locked := false
var show_search := true
var show_path := true
var show_bundles := true
var zoom := 1.0
var pan := Vector2.ZERO

var _info: Dictionary = {}
var _texture: ImageTexture = null
var _texture_key := ""
var _touches: Dictionary = {}
var _press_pos := Vector2.ZERO
var _pressing := false
var _moved := false
var _drag_id := ""
var _drag_offset := Vector2.ZERO
var _drag_started := false
var _pan_drag := false
var _pinch_distance := 0.0
var _pinch_center := Vector2.ZERO


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	resized.connect(queue_redraw)


func bind(system) -> void:
	tracking = system
	refresh(true)


## Re-reads the clip and frame. `reload_info` also re-reads the clip manifest
## (clip changed or imported).
func refresh(reload_info: bool = false) -> void:
	if tracking == null:
		_info = {}
		_texture = null
		queue_redraw()
		return
	if reload_info or _info.is_empty() or str(_info.get("id", "")) != tracking.clip_id:
		_info = tracking.clip_info()
	var key := "%s:%d" % [tracking.clip_id, tracking.current_frame]
	if key != _texture_key:
		_texture_key = key
		_texture = null
		if bool(_info.get("ok", false)):
			var image: Image = tracking.frame_image(tracking.current_frame)
			if image != null:
				_texture = ImageTexture.create_from_image(image)
	queue_redraw()


func info() -> Dictionary:
	return _info


func clip_ok() -> bool:
	return bool(_info.get("ok", false))


func clip_size() -> Vector2:
	return Vector2(float(_info.get("width", 0)), float(_info.get("height", 0)))


func reset_view() -> void:
	zoom = 1.0
	pan = Vector2.ZERO
	queue_redraw()
	view_changed.emit()


## Screen rectangle the clip frame occupies.
func image_rect() -> Rect2:
	var cs := clip_size()
	if cs.x <= 0.0 or cs.y <= 0.0 or size.x <= 0.0 or size.y <= 0.0:
		return Rect2(Vector2.ZERO, size)
	var fit := minf(size.x / cs.x, size.y / cs.y)
	var dim := cs * fit * zoom
	return Rect2((size - dim) * 0.5 + pan, dim)


func to_norm(p: Vector2) -> Vector2:
	var r := image_rect()
	return (p - r.position) / Vector2(maxf(r.size.x, 1e-6), maxf(r.size.y, 1e-6))


func to_screen(n: Vector2) -> Vector2:
	var r := image_rect()
	return r.position + n * r.size


## Zooms by `factor` keeping the clip point under `at` fixed.
func zoom_at(at: Vector2, factor: float) -> void:
	var n := to_norm(at)
	zoom = clampf(zoom * factor, MIN_ZOOM, MAX_ZOOM)
	pan += at - to_screen(n)
	queue_redraw()
	view_changed.emit()


## Centres the view on the active marker (Blender's View > Lock to Selection
## in its simplest form).
func center_on(n: Vector2) -> void:
	pan += size * 0.5 - to_screen(n)
	queue_redraw()
	view_changed.emit()


# -------------------------------------------------------------------------
# Drawing
# -------------------------------------------------------------------------

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.02, 0.02))
	if tracking == null or not clip_ok():
		return
	var r := image_rect()
	if _texture != null:
		draw_texture_rect(_texture, r, false)
	else:
		draw_rect(r, Color(0.08, 0.08, 0.08))
	draw_rect(r, Color(1, 1, 1, 0.18), false, 1.0)
	var frame: int = tracking.current_frame
	var cs := clip_size()
	var font := get_theme_default_font()
	for t in tracking.tracks:
		if bool(t.get("hidden", false)):
			continue
		var id := str(t["id"])
		var m: Dictionary = tracking.marker_for_display(id, frame)
		if m.is_empty():
			continue
		var selected: bool = tracking.selected.has(id)
		var is_active: bool = tracking.active == id
		var exact := bool(m.get("exact", false))
		var disabled := bool(m["disabled"])
		var color := COLOR_TRACK
		if bool(t.get("locked", false)):
			color = COLOR_LOCKED
		if selected:
			color = COLOR_ACTIVE if is_active else COLOR_SELECTED
		if disabled:
			color = COLOR_DISABLED
		if not exact:
			color.a *= 0.45
		var pos: Vector2 = m["position"]
		var corners: PackedFloat64Array = m["corners"]
		if selected and show_path:
			_draw_path(t["markers"] as PackedFloat64Array, frame)
		var quad := PackedVector2Array()
		for c in range(4):
			quad.append(to_screen(pos + Vector2(corners[c * 2], corners[c * 2 + 1])))
		quad.append(quad[0])
		if disabled:
			_draw_dashed(quad, color)
		else:
			draw_polyline(quad, color, 2.0 if selected else 1.25, true)
		var centre := to_screen(pos)
		draw_line(centre - Vector2(6, 0), centre + Vector2(6, 0), color, 1.5)
		draw_line(centre - Vector2(0, 6), centre + Vector2(0, 6), color, 1.5)
		if selected and show_search and cs.x > 0.0:
			var half := float(t["settings"].get("search_size", 71)) * 0.5
			var hn := Vector2(half / cs.x, half / cs.y)
			var a := to_screen(pos - hn)
			var b := to_screen(pos + hn)
			draw_rect(Rect2(a, b - a), Color(color, color.a * 0.55), false, 1.0)
		if show_bundles and tracking.has_solve():
			var rp: Variant = tracking.reprojected(id, frame)
			if rp != null:
				var rs := to_screen(rp as Vector2)
				var err_px := ((rp as Vector2) - pos) * cs
				var good := err_px.length() <= 3.0
				var bc := COLOR_BUNDLE_GOOD if good else COLOR_BUNDLE_BAD
				draw_line(centre, rs, Color(bc, 0.7), 1.0)
				draw_circle(rs, 3.0, bc)
		if is_active and font != null:
			draw_string(font, quad[1] + Vector2(4, -4), str(t["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, color)


func _draw_path(markers: PackedFloat64Array, frame: int) -> void:
	var stride: int = TrackingSystem.MARKER_STRIDE
	var before := PackedVector2Array()
	var after := PackedVector2Array()
	var count := markers.size() / stride
	for k in range(count):
		var f := int(markers[k * stride])
		if f < frame - PATH_FRAMES or f > frame + PATH_FRAMES:
			continue
		if (int(markers[k * stride + 3]) & TrackingSystem.FLAG_DISABLED) != 0:
			continue
		var p := to_screen(Vector2(markers[k * stride + 1], markers[k * stride + 2]))
		if f <= frame:
			before.append(p)
		if f >= frame:
			after.append(p)
	if before.size() >= 2:
		draw_polyline(before, COLOR_PATH_BEFORE, 1.5, true)
	if after.size() >= 2:
		draw_polyline(after, COLOR_PATH_AFTER, 1.5, true)


func _draw_dashed(points: PackedVector2Array, color: Color) -> void:
	for i in range(points.size() - 1):
		draw_dashed_line(points[i], points[i + 1], color, 1.25, 4.0)


# -------------------------------------------------------------------------
# Input
# -------------------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if tracking == null or not clip_ok():
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			_touches[touch.index] = touch.position
			if _touches.size() == 1:
				_press(touch.position)
			elif _touches.size() == 2:
				_cancel_press()
				_begin_pinch()
		else:
			_touches.erase(touch.index)
			if _touches.is_empty():
				_release(touch.position)
			elif _touches.size() == 1:
				_pinch_distance = 0.0
		accept_event()
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		_touches[drag.index] = drag.position
		if _touches.size() >= 2:
			_update_pinch()
		else:
			_motion(drag.position, drag.relative)
		accept_event()
	elif event is InputEventMouseButton:
		if Kit.is_emulated_mouse(event):
			return
		var mb := event as InputEventMouseButton
		match mb.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				if mb.pressed:
					zoom_at(mb.position, 1.15)
			MOUSE_BUTTON_WHEEL_DOWN:
				if mb.pressed:
					zoom_at(mb.position, 1.0 / 1.15)
			MOUSE_BUTTON_LEFT:
				extend_select = extend_select or mb.shift_pressed
				if mb.pressed:
					_press(mb.position)
				else:
					_release(mb.position)
			MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT:
				_pan_drag = mb.pressed
		accept_event()
	elif event is InputEventMouseMotion:
		if Kit.is_emulated_mouse(event):
			return
		var mm := event as InputEventMouseMotion
		if _pan_drag:
			pan += mm.relative
			queue_redraw()
			view_changed.emit()
		elif _pressing:
			_motion(mm.position, mm.relative)
		accept_event()


func _press(pos: Vector2) -> void:
	_pressing = true
	_moved = false
	_press_pos = pos
	_drag_started = false
	_drag_id = ""
	if locked:
		return
	var id := _pick(pos)
	if id != "" and not bool(tracking.track(id).get("locked", false)):
		var m: Dictionary = tracking.marker_for_display(id, tracking.current_frame)
		if not m.is_empty():
			_drag_id = id
			_drag_offset = to_screen(m["position"]) - pos


func _motion(pos: Vector2, relative: Vector2) -> void:
	if not _pressing:
		return
	if not _moved and pos.distance_to(_press_pos) < TAP_SLOP:
		return
	_moved = true
	if _drag_id != "" and not locked:
		var n := to_norm(pos + _drag_offset)
		if not _drag_started:
			if not tracking.selected.has(_drag_id):
				tracking.select([_drag_id])
			tracking.move_marker(_drag_id, tracking.current_frame, n, true, false)
			_drag_started = true
		else:
			tracking.move_marker(_drag_id, tracking.current_frame, n, false, false)
		queue_redraw()
	else:
		pan += relative
		queue_redraw()
		view_changed.emit()


func _release(pos: Vector2) -> void:
	if not _pressing:
		return
	_pressing = false
	if _drag_started:
		_drag_started = false
		tracking.end_marker_drag()
		return
	if not _moved:
		tap(pos)


func _cancel_press() -> void:
	if _drag_started:
		tracking.end_marker_drag()
	_pressing = false
	_drag_started = false
	_drag_id = ""


## A tap at screen position `pos`: select, toggle, add or deselect.
func tap(pos: Vector2) -> void:
	if locked:
		return
	var id := _pick(pos)
	if id != "":
		if extend_select:
			tracking.toggle_select(id)
		else:
			tracking.select([id])
		return
	var n := to_norm(pos)
	if add_mode and n.x >= 0.0 and n.y >= 0.0 and n.x <= 1.0 and n.y <= 1.0:
		tracking.add_track_at(n)
	elif not extend_select:
		tracking.select([])


func _pick(pos: Vector2) -> String:
	var r := image_rect()
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		return ""
	var radius := Vector2(PICK_RADIUS / r.size.x, PICK_RADIUS / r.size.y)
	return tracking.pick(to_norm(pos), tracking.current_frame, radius)


func _begin_pinch() -> void:
	var pts: Array = _touches.values()
	_pinch_distance = (pts[0] as Vector2).distance_to(pts[1])
	_pinch_center = ((pts[0] as Vector2) + (pts[1] as Vector2)) * 0.5


func _update_pinch() -> void:
	var pts: Array = _touches.values()
	if pts.size() < 2:
		return
	var a: Vector2 = pts[0]
	var b: Vector2 = pts[1]
	var distance := a.distance_to(b)
	var center := (a + b) * 0.5
	if _pinch_distance <= 1.0:
		_pinch_distance = distance
		_pinch_center = center
		return
	pan += center - _pinch_center
	zoom_at(center, distance / _pinch_distance)
	_pinch_distance = distance
	_pinch_center = center
