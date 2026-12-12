extends PanelContainer
## One floating workspace widget: a 44 dp header, an optional badge, a corner
## resize grip and a body that hosts an existing panel instance.
##
## The widget owns chrome, drag/resize, clamping and geometry persistence. The
## editor decides which panel is mounted, when the float opens, and how floats
## exclude each other.

signal geometry_changed(rect: Rect2)
signal expanded_changed(expanded: bool)
signal closed

const HEADER_H := 44.0
const MARGIN := 16.0
const DEFAULT_SIZE := Vector2(360.0, 420.0)
const MIN_SIZE := Vector2(320.0, 280.0)
const MAX_WIDTH := 560.0
const MAX_HEIGHT := 560.0
const MAX_HEIGHT_FRACTION := 0.70
const SHEET_BREAK := 600.0
const GRIP_SIZE_TOUCH := 44.0
const GRIP_SIZE_DESKTOP := 20.0
const DOUBLE_TAP_MSEC := 380

var _open := false
var _expanded := true
var _touch_mode := true
var _title := ""
var _badge := ""
var _content: Control = null
var _saved_rect := Rect2()
var _has_saved_rect := false
var _has_saved_pos := false
var _safe_rect := Rect2()

var _column: VBoxContainer
var _header: HBoxContainer
var _title_label: Label
var _badge_label: Label
var _chevron: Button
var _close: Button
var _header_actions: Dictionary = {}
var _body: Container
var _content_clip: Control
var _grip_overlay: Control
var _resize_grip: Control

var _header_dragging := false
var _drag_touch_index := -1
var _drag_pointer_start := Vector2.ZERO
var _drag_origin_start := Vector2.ZERO
var _last_header_tap_msec := -100000
var _last_header_tap_pos := Vector2(-100000.0, -100000.0)

var _resizing := false
var _resize_touch_index := -1
var _resize_pointer_start := Vector2.ZERO
var _resize_rect_start := Rect2()


func _ready() -> void:
	visible = false
	z_index = 20
	_apply_style()
	_ensure_built()
	_bind()
	_expanded = bool(Prefs.get_value(_expanded_key(), true))
	_apply_expanded_state()
	var parent := get_parent() as Control
	if parent != null and not parent.resized.is_connected(_on_parent_resized):
		parent.resized.connect(_on_parent_resized)


## Overridden by the concrete Rig and Render scenes.
func _float_id() -> String:
	return "float"


func _float_title() -> String:
	return ""


func _expanded_key() -> String:
	return "ui.%s.expanded" % _float_id()


func _rect_key() -> String:
	return "ui.%s.rect" % _float_id()


func _apply_style() -> void:
	var style := Kit.flat_style(Kit.SURFACE_2, Kit.R_FLOAT, Kit.BORDER, 1)
	style.content_margin_left = 0
	style.content_margin_right = 0
	style.content_margin_top = 0
	style.content_margin_bottom = 0
	add_theme_stylebox_override("panel", style)


func _ensure_built() -> void:
	_column = get_node_or_null("%Column") as VBoxContainer
	if _column == null:
		_column = VBoxContainer.new()
		_column.name = "Column"
		_column.unique_name_in_owner = true
		_column.add_theme_constant_override("separation", 0)
		add_child(_column)

	_header = get_node_or_null("%Header") as HBoxContainer
	if _header == null:
		_header = HBoxContainer.new()
		_header.name = "Header"
		_header.unique_name_in_owner = true
		_header.custom_minimum_size.y = HEADER_H
		_header.add_theme_constant_override("separation", 4)
		_column.add_child(_header)

	_title_label = get_node_or_null("%Title") as Label
	if _title_label == null:
		_title_label = Kit.label("", 13, Kit.TEXT, 600)
		_title_label.name = "Title"
		_title_label.unique_name_in_owner = true
		_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_title_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_header.add_child(_title_label)

	_badge_label = get_node_or_null("%Badge") as Label
	if _badge_label == null:
		_badge_label = Kit.label("", 11, Kit.TEXT_MUTED)
		_badge_label.name = "Badge"
		_badge_label.unique_name_in_owner = true
		_badge_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_header.add_child(_badge_label)

	_chevron = get_node_or_null("%Chevron") as Button
	if _chevron == null:
		_chevron = Kit.icon_button("chevron-up", "Collapse the panel", 44, 18)
		_chevron.name = "Chevron"
		_chevron.unique_name_in_owner = true
		_header.add_child(_chevron)

	_close = get_node_or_null("%Close") as Button
	if _close == null:
		_close = Kit.icon_button("x", "Close the panel", 44, 18)
		_close.name = "Close"
		_close.unique_name_in_owner = true
		_header.add_child(_close)

	_body = get_node_or_null("%Body") as Container
	if _body == null:
		_body = VBoxContainer.new()
		_body.name = "Body"
		_body.unique_name_in_owner = true
		_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_column.add_child(_body)

	_resize_grip = get_node_or_null("%ResizeGrip") as Control
	if _resize_grip == null:
		_grip_overlay = Control.new()
		_grip_overlay.name = "GripOverlay"
		_grip_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_grip_overlay)
		_resize_grip = Control.new()
		_resize_grip.name = "ResizeGrip"
		_resize_grip.unique_name_in_owner = true
		_resize_grip.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
		_resize_grip.grow_vertical = Control.GROW_DIRECTION_BEGIN
		_grip_overlay.add_child(_resize_grip)
	else:
		_grip_overlay = _resize_grip.get_parent() as Control


func _bind() -> void:
	_title = _float_title()
	if _title_label != null:
		_title_label.text = _title
		_title_label.add_theme_font_override("font", Kit.font_for(600))
		_title_label.add_theme_font_size_override("font_size", 13)
		_title_label.add_theme_color_override("font_color", Kit.TEXT)
		_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _badge_label != null:
		_badge_label.visible = _badge != ""
		_badge_label.text = _badge
		_badge_label.add_theme_font_override("font", Kit.font_regular)
		_badge_label.add_theme_font_size_override("font_size", 11)
		_badge_label.add_theme_color_override("font_color", Kit.TEXT_MUTED)
		_badge_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _header != null:
		_header.custom_minimum_size.y = HEADER_H
		_header.mouse_filter = Control.MOUSE_FILTER_STOP
		if not _header.gui_input.is_connected(_on_header_input):
			_header.gui_input.connect(_on_header_input)
	if _chevron != null:
		Kit.style_icon_button(_chevron, "chevron-up" if _expanded else "chevron-down", 44, 18)
		if not _chevron.pressed.is_connected(_toggle_expanded):
			_chevron.pressed.connect(_toggle_expanded)
	if _close != null:
		Kit.style_icon_button(_close, "x", 44, 18)
		_close.tooltip_text = "Close the panel"
		if not _close.pressed.is_connected(_on_close_pressed):
			_close.pressed.connect(_on_close_pressed)
	if _resize_grip != null:
		_resize_grip.mouse_filter = Control.MOUSE_FILTER_STOP
		_resize_grip.mouse_default_cursor_shape = Control.CURSOR_BDIAGSIZE
		_resize_grip.tooltip_text = "Resize panel"
		if not _resize_grip.draw.is_connected(_draw_resize_grip):
			_resize_grip.draw.connect(_draw_resize_grip)
		if not _resize_grip.gui_input.is_connected(_on_resize_grip_input):
			_resize_grip.gui_input.connect(_on_resize_grip_input)
		_apply_grip_size()
	_load_saved_rect()


func _on_close_pressed() -> void:
	close()


func header() -> HBoxContainer:
	return _header


func add_header_action(id: String, icon_name: String, tooltip: String, toggle := false) -> Button:
	if _header == null:
		return null
	if _header_actions.has(id):
		var existing: Button = _header_actions[id] as Button
		if existing != null and is_instance_valid(existing):
			return existing
	var button := Kit.icon_button(icon_name, tooltip, 44, 18)
	button.name = "Action_" + id
	button.toggle_mode = toggle
	button.focus_mode = Control.FOCUS_NONE
	_header.add_child(button)
	if _chevron != null and _chevron.get_parent() == _header:
		_header.move_child(button, _chevron.get_index())
	_header_actions[id] = button
	return button


func header_action(id: String) -> Button:
	return _header_actions.get(id, null) as Button


func set_header_action_active(id: String, active: bool) -> void:
	var button := header_action(id)
	if button == null:
		return
	if button.toggle_mode:
		button.set_pressed_no_signal(active)
	button.remove_theme_stylebox_override("normal")
	button.remove_theme_stylebox_override("pressed")
	if active:
		var style := Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_CONTROL, Color(0, 0, 0, 0), 0)
		style.border_width_bottom = 2
		style.border_color = Kit.FOCUS_BRIGHT
		button.add_theme_stylebox_override("normal", style)
		button.add_theme_stylebox_override("pressed", style.duplicate())


func resize_grip() -> Control:
	return _resize_grip


func set_touch_mode(touch: bool) -> void:
	_touch_mode = touch
	_apply_grip_size()


func _apply_grip_size() -> void:
	if _resize_grip == null:
		return
	var grip := GRIP_SIZE_TOUCH if _touch_mode else GRIP_SIZE_DESKTOP
	_resize_grip.custom_minimum_size = Vector2(grip, grip)
	_resize_grip.offset_left = 0.0
	_resize_grip.offset_top = -grip
	_resize_grip.offset_right = grip
	_resize_grip.offset_bottom = 0.0
	_resize_grip.queue_redraw()


func _draw_resize_grip() -> void:
	if _resize_grip == null:
		return
	var s := _resize_grip.size
	if s.x < 8.0 or s.y < 8.0:
		return
	var color := Kit.TEXT_DIM if _resizing else Kit.BORDER
	_resize_grip.draw_line(Vector2(4.0, s.y - 12.0), Vector2(12.0, s.y - 4.0), color, 1.5)
	_resize_grip.draw_line(Vector2(4.0, s.y - 7.0), Vector2(7.0, s.y - 4.0), color, 1.5)


func _load_saved_rect() -> void:
	var raw = Prefs.get_value(_rect_key(), {})
	_has_saved_rect = false
	_has_saved_pos = false
	_saved_rect = Rect2()
	if raw is Dictionary and raw.has("w") and raw.has("h"):
		var w := float(raw.get("w", 0.0))
		var h := float(raw.get("h", 0.0))
		if w > 0.0 and h > 0.0:
			_has_saved_rect = true
			_has_saved_pos = raw.has("x") and raw.has("y")
			_saved_rect = Rect2(
				float(raw.get("x", 0.0)),
				float(raw.get("y", 0.0)),
				w,
				h
			)


func _write_rect() -> void:
	var w := _saved_rect.size.x if _saved_rect.size.x > 0.0 else size.x
	var h := _saved_rect.size.y if _saved_rect.size.y > 0.0 else size.y
	Prefs.set_value(_rect_key(), {
		"x": position.x,
		"y": position.y,
		"w": w,
		"h": h,
	})


func save_geometry() -> void:
	if _open:
		_write_rect()


func open() -> void:
	_open = true
	visible = true
	_load_saved_rect()
	refresh_geometry()
	geometry_changed.emit(rect())


func close() -> void:
	if not _open:
		visible = false
		return
	_open = false
	_header_dragging = false
	_resizing = false
	visible = false
	_write_rect()
	closed.emit()


func is_open() -> bool:
	return _open


func expanded() -> bool:
	return _expanded


func set_expanded(value: bool) -> void:
	if _expanded == value:
		_apply_expanded_state()
		return
	_expanded = value
	_apply_expanded_state()
	Prefs.set_value(_expanded_key(), _expanded)
	refresh_geometry()
	expanded_changed.emit(_expanded)


func _toggle_expanded() -> void:
	set_expanded(not _expanded)


func _apply_expanded_state() -> void:
	if _body != null:
		_body.visible = _expanded
	if _grip_overlay != null:
		_grip_overlay.visible = _expanded
	if _resize_grip != null:
		_resize_grip.visible = _expanded
	if _chevron != null:
		Kit.set_icon(_chevron, "chevron-up" if _expanded else "chevron-down")
		_chevron.tooltip_text = "Collapse the panel" if _expanded else "Expand the panel"


func rect() -> Rect2:
	return get_global_rect()


func set_safe_rect(safe: Rect2) -> void:
	_safe_rect = safe
	if _open:
		refresh_geometry()


func set_geometry(value: Rect2, persist := true) -> void:
	_saved_rect = value
	_has_saved_rect = value.size.x > 0.0 and value.size.y > 0.0
	_has_saved_pos = true
	refresh_geometry()
	if persist:
		_write_rect()
	geometry_changed.emit(rect())


func reset_layout() -> void:
	_saved_rect = Rect2()
	_has_saved_rect = false
	_has_saved_pos = false
	Prefs.clear_value(_rect_key())
	Prefs.clear_value(_expanded_key())
	_expanded = true
	_apply_expanded_state()
	if _open:
		refresh_geometry()
		geometry_changed.emit(rect())


func content() -> Control:
	return _content


func set_content(control: Control) -> void:
	if control == _content:
		return
	if _content != null and is_instance_valid(_content):
		var old_parent := _content.get_parent()
		if old_parent == _body or (_content_clip != null and old_parent == _content_clip):
			old_parent.remove_child(_content)
	_content = control
	if _content == null or _body == null:
		return
	if _content_clip == null:
		_content_clip = Control.new()
		_content_clip.name = "ContentClip"
		_content_clip.clip_contents = true
		_content_clip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_content_clip.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_content_clip.mouse_filter = Control.MOUSE_FILTER_PASS
		_body.add_child(_content_clip)
	if _content.get_parent() != null and _content.get_parent() != _content_clip:
		_content.get_parent().remove_child(_content)
	if _content.get_parent() != _content_clip:
		_content_clip.add_child(_content)
	_content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.size_flags_vertical = Control.SIZE_EXPAND_FILL


func set_badge(text: String) -> void:
	_badge = text
	if _badge_label != null:
		_badge_label.text = text
		_badge_label.visible = text != ""


func badge() -> String:
	return _badge


func refresh_geometry() -> void:
	if not _open:
		return
	_apply_geometry()


func _safe_bounds() -> Rect2:
	var parent := get_parent() as Control
	var bounds := parent.size if parent != null else Vector2(915.0, 412.0)
	if bounds.x <= 0.0 or bounds.y <= 0.0:
		bounds = Vector2(915.0, 412.0)
	var full := Rect2(Vector2.ZERO, bounds)
	if _safe_rect.size.x > 1.0 and _safe_rect.size.y > 1.0:
		var clipped := full.intersection(_safe_rect)
		if clipped.size.x >= 120.0 and clipped.size.y >= HEADER_H:
			return clipped
	return full


func _clamp_limits(safe: Rect2) -> Dictionary:
	var margin_x := clampf((safe.size.x - MIN_SIZE.x) * 0.5, 0.0, MARGIN)
	var margin_y := clampf((safe.size.y - MIN_SIZE.y) * 0.5, 0.0, MARGIN)
	if safe.size.x < MIN_SIZE.x:
		margin_x = minf(MARGIN, maxf(0.0, safe.size.x * 0.05))
	if safe.size.y < MIN_SIZE.y:
		margin_y = minf(MARGIN, maxf(0.0, safe.size.y * 0.05))
	var avail_w := maxf(1.0, safe.size.x - margin_x * 2.0)
	var avail_h := maxf(HEADER_H, safe.size.y - margin_y * 2.0)
	var min_w := minf(MIN_SIZE.x, avail_w)
	var max_w := maxf(min_w, minf(MAX_WIDTH, avail_w))
	var min_h := minf(MIN_SIZE.y, avail_h)
	var seventy_h := safe.size.y * MAX_HEIGHT_FRACTION
	var max_h := avail_h if seventy_h < MIN_SIZE.y \
		else maxf(min_h, minf(MAX_HEIGHT, minf(seventy_h, avail_h)))
	return {
		"margin_x": margin_x,
		"margin_y": margin_y,
		"avail_w": avail_w,
		"avail_h": avail_h,
		"min_w": min_w,
		"max_w": max_w,
		"min_h": min_h,
		"max_h": max_h,
	}


func _apply_geometry() -> void:
	var safe := _safe_bounds()
	var limits := _clamp_limits(safe)
	var margin_x := float(limits["margin_x"])
	var margin_y := float(limits["margin_y"])
	var avail_w := float(limits["avail_w"])
	var min_w := float(limits["min_w"])
	var max_w := float(limits["max_w"])
	var min_h := float(limits["min_h"])
	var max_h := float(limits["max_h"])

	var desired_w := _saved_rect.size.x if (_has_saved_rect and _saved_rect.size.x > 0.0) \
		else (avail_w if safe.size.x < SHEET_BREAK else DEFAULT_SIZE.x)
	var desired_h := _saved_rect.size.y if (_has_saved_rect and _saved_rect.size.y > 0.0) \
		else DEFAULT_SIZE.y
	var expanded_w := clampf(desired_w, min_w, max_w)
	var expanded_h := clampf(desired_h, min_h, max_h)
	var active_h := HEADER_H if not _expanded else expanded_h

	var origin_guess := _saved_rect.position if _has_saved_pos \
		else Vector2(safe.end.x - expanded_w - margin_x, safe.position.y + margin_y)
	var origin := _clamp_origin(origin_guess, Vector2(expanded_w, active_h), safe, margin_x, margin_y)

	custom_minimum_size = Vector2(0.0, HEADER_H)
	position = origin
	size = Vector2(expanded_w, active_h)
	_saved_rect = Rect2(origin, Vector2(expanded_w, expanded_h))


func _clamp_origin(origin: Vector2, box_size: Vector2, safe: Rect2,
		margin_x: float, margin_y: float) -> Vector2:
	var min_x := safe.position.x + margin_x
	var min_y := safe.position.y + margin_y
	var max_x := maxf(min_x, safe.end.x - box_size.x - margin_x)
	var max_y := maxf(min_y, safe.end.y - box_size.y - margin_y)
	return Vector2(
		clampf(origin.x, min_x, max_x),
		clampf(origin.y, min_y, max_y)
	)


func _on_header_input(event: InputEvent) -> void:
	if not _open or Kit.is_emulated_mouse(event):
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		var gpos := _event_global_pos(event, _header)
		if mb.pressed:
			var now := Time.get_ticks_msec()
			if now - _last_header_tap_msec <= DOUBLE_TAP_MSEC \
					and mb.position.distance_to(_last_header_tap_pos) <= 24.0:
				_last_header_tap_msec = -100000
				_header_dragging = false
				_toggle_expanded()
				_header.accept_event()
				return
			_last_header_tap_msec = now
			_last_header_tap_pos = mb.position
			_header_dragging = true
			_drag_touch_index = -1
			_drag_pointer_start = gpos
			_drag_origin_start = position
			_header.accept_event()
		elif _header_dragging and _drag_touch_index < 0:
			_finish_header_drag()
			_header.accept_event()
	elif event is InputEventMouseMotion and _header_dragging and _drag_touch_index < 0:
		_update_header_drag(_event_global_pos(event, _header))
		_header.accept_event()
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		var gpos := _event_global_pos(event, _header)
		if touch.pressed:
			if _header_dragging:
				return
			var now := Time.get_ticks_msec()
			if now - _last_header_tap_msec <= DOUBLE_TAP_MSEC \
					and touch.position.distance_to(_last_header_tap_pos) <= 24.0:
				_last_header_tap_msec = -100000
				_header_dragging = false
				_toggle_expanded()
				_header.accept_event()
				return
			_last_header_tap_msec = now
			_last_header_tap_pos = touch.position
			_header_dragging = true
			_drag_touch_index = int(touch.index)
			_drag_pointer_start = gpos
			_drag_origin_start = position
			_header.accept_event()
		elif _header_dragging and int(touch.index) == _drag_touch_index:
			_finish_header_drag()
			_header.accept_event()
	elif event is InputEventScreenDrag and _header_dragging \
			and int((event as InputEventScreenDrag).index) == _drag_touch_index:
		_update_header_drag(_event_global_pos(event, _header))
		_header.accept_event()


func _update_header_drag(pointer_global: Vector2) -> void:
	var safe := _safe_bounds()
	var limits := _clamp_limits(safe)
	var delta := pointer_global - _drag_pointer_start
	var next := _clamp_origin(
		_drag_origin_start + delta, size, safe,
		float(limits["margin_x"]), float(limits["margin_y"]))
	position = next
	_saved_rect.position = next
	_has_saved_pos = true


func _finish_header_drag() -> void:
	_header_dragging = false
	_drag_touch_index = -1
	_has_saved_pos = true
	_write_rect()
	geometry_changed.emit(rect())


func _on_resize_grip_input(event: InputEvent) -> void:
	if not _open or not _expanded or Kit.is_emulated_mouse(event):
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		var gpos := _event_global_pos(event, _resize_grip)
		if mb.pressed:
			_resizing = true
			_resize_touch_index = -1
			_resize_pointer_start = gpos
			_resize_rect_start = Rect2(position, size)
			_resize_grip.queue_redraw()
			_resize_grip.accept_event()
		elif _resizing and _resize_touch_index < 0:
			_finish_resize_drag()
			_resize_grip.accept_event()
	elif event is InputEventMouseMotion and _resizing and _resize_touch_index < 0:
		_update_resize_drag(_event_global_pos(event, _resize_grip))
		_resize_grip.accept_event()
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		var gpos := _event_global_pos(event, _resize_grip)
		if touch.pressed:
			if _resizing:
				return
			_resizing = true
			_resize_touch_index = int(touch.index)
			_resize_pointer_start = gpos
			_resize_rect_start = Rect2(position, size)
			_resize_grip.queue_redraw()
			_resize_grip.accept_event()
		elif _resizing and int(touch.index) == _resize_touch_index:
			_finish_resize_drag()
			_resize_grip.accept_event()
	elif event is InputEventScreenDrag and _resizing \
			and int((event as InputEventScreenDrag).index) == _resize_touch_index:
		_update_resize_drag(_event_global_pos(event, _resize_grip))
		_resize_grip.accept_event()


func _update_resize_drag(pointer_global: Vector2) -> void:
	var safe := _safe_bounds()
	var limits := _clamp_limits(safe)
	var margin_x := float(limits["margin_x"])
	var margin_y := float(limits["margin_y"])
	var min_w := float(limits["min_w"])
	var max_w := float(limits["max_w"])
	var min_h := float(limits["min_h"])
	var max_h := float(limits["max_h"])

	var delta := pointer_global - _resize_pointer_start
	var right_edge := _resize_rect_start.position.x + _resize_rect_start.size.x
	var top_edge := _resize_rect_start.position.y
	var desired_w := _resize_rect_start.size.x - delta.x
	var desired_h := _resize_rect_start.size.y + delta.y

	var clamped_w := clampf(desired_w, min_w, max_w)
	var clamped_h := clampf(desired_h, min_h, max_h)

	var new_x := right_edge - clamped_w
	var safe_min_x := safe.position.x + margin_x
	if new_x < safe_min_x:
		new_x = safe_min_x
		clamped_w = clampf(right_edge - new_x, min_w, max_w)
		new_x = right_edge - clamped_w

	var safe_max_y := safe.end.y - margin_y
	if top_edge + clamped_h > safe_max_y:
		clamped_h = clampf(safe_max_y - top_edge, min_h, max_h)

	position = Vector2(new_x, top_edge)
	size = Vector2(clamped_w, clamped_h)
	_saved_rect = Rect2(position, size)
	_has_saved_rect = true
	_has_saved_pos = true


func _finish_resize_drag() -> void:
	_resizing = false
	_resize_touch_index = -1
	_resize_grip.queue_redraw()
	_write_rect()
	geometry_changed.emit(rect())


func _event_global_pos(event: InputEvent, source: Control) -> Vector2:
	var local := Vector2.ZERO
	if event is InputEventMouse:
		local = (event as InputEventMouse).position
	elif event is InputEventScreenTouch:
		local = (event as InputEventScreenTouch).position
	elif event is InputEventScreenDrag:
		local = (event as InputEventScreenDrag).position
	if source != null:
		return source.get_global_transform() * local
	return local


func _on_parent_resized() -> void:
	refresh_geometry()
