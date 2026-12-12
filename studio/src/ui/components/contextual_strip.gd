extends PanelContainer
## Floating horizontal contextual tool strip for the 3D viewport.
##
## Displays only the tools relevant to the active editing context (Model, Rig,
## Multi-selection, Group, Camera, Light, Physics, or Object). Stays compact
## horizontally and scrolls smoothly on narrow or short screens.

signal action_requested(id: String)

const BAR_HEIGHT := 44.0
const PAD_X := 4.0
const GAP := 4.0
const DEFAULT_TEXT_W := 76.0
const STRIP_BG := Color(0.047, 0.047, 0.047, 0.92)

var _actions: Array = []
var _buttons: Dictionary = {}
var _active: Dictionary = {}
var _context_text := ""
var _max_width := 640.0
var _touch_mode := true

var _outer: HBoxContainer
var _label_pill: Label
var _scroll: ScrollContainer
var _row: HBoxContainer
var _built := false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	_ensure_built()
	_apply_style()
	_update_size()


func _ensure_built() -> void:
	if _built:
		return
	_built = true

	_outer = HBoxContainer.new()
	_outer.name = "Outer"
	_outer.add_theme_constant_override("separation", int(GAP))
	_outer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_outer)

	_label_pill = Kit.mono_label("", 11, Kit.TEXT_MUTED)
	_label_pill.name = "ContextLabel"
	_label_pill.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label_pill.visible = false
	_outer.add_child(_label_pill)

	_scroll = Kit.make_scroll("horizontal")
	_scroll.name = "StripScroll"
	_scroll.scroll_deadzone = 8
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_FILL
	_outer.add_child(_scroll)
	Kit.configure_scroll(_scroll, "horizontal")

	_row = HBoxContainer.new()
	_row.name = "Row"
	_row.add_theme_constant_override("separation", int(GAP))
	_row.mouse_filter = Control.MOUSE_FILTER_PASS
	var strip_body: Node = Kit.scroll_body(_scroll)
	if strip_body != null:
		strip_body.add_child(_row)
	else:
		_scroll.add_child(_row)


func _apply_style() -> void:
	var style := Kit.flat_style(STRIP_BG, Kit.R_FLOAT, Kit.BORDER_SOFT, 1)
	style.content_margin_left = PAD_X
	style.content_margin_right = PAD_X
	style.content_margin_top = 0
	style.content_margin_bottom = 0
	add_theme_stylebox_override("panel", style)


func set_context_label(text: String) -> void:
	_ensure_built()
	_context_text = text.strip_edges()
	if _label_pill != null:
		_label_pill.text = _context_text
		_label_pill.visible = _context_text != ""
	_update_size()


func set_max_width(width: float) -> void:
	_max_width = maxf(BAR_HEIGHT + PAD_X * 2.0, width)
	_update_size()


func set_touch_mode(enabled: bool) -> void:
	_touch_mode = enabled
	for id in _buttons.keys():
		_refresh_button_style(str(id))


func set_actions(actions: Array) -> void:
	_ensure_built()
	_actions.clear()
	for action in actions:
		if action is Dictionary:
			_actions.append((action as Dictionary).duplicate(true))
	_rebuild()


func _rebuild() -> void:
	for child in _row.get_children():
		_row.remove_child(child)
		child.queue_free()
	_buttons.clear()

	for action in _actions:
		var id := str(action.get("id", ""))
		if id == "":
			continue
		var label := str(action.get("label", id))
		var icon_name := str(action.get("icon", ""))
		var is_text := bool(action.get("text", false))
		var toggle := bool(action.get("toggle", false))
		var width := float(action.get("width", 0.0))
		var btn: Button
		if is_text:
			btn = Kit.text_button(label, icon_name, false, true)
			btn.add_theme_font_size_override("font_size", 12)
			btn.custom_minimum_size = Vector2(width if width > 0.0 else DEFAULT_TEXT_W, BAR_HEIGHT)
		else:
			btn = Kit.icon_button(icon_name, label, int(BAR_HEIGHT), 18)
		btn.name = "Ctx_" + id
		btn.toggle_mode = toggle
		btn.focus_mode = Control.FOCUS_NONE
		btn.set_meta("action_id", id)
		btn.set_meta("action_icon", icon_name)
		btn.set_meta("label", label)
		btn.set_meta("is_text", is_text)
		btn.set_meta("danger", bool(action.get("danger", false)))
		btn.pressed.connect(func() -> void: action_requested.emit(id))
		_row.add_child(btn)
		_buttons[id] = btn
		_refresh_button_style(id)

	visible = not _buttons.is_empty()
	_update_size()


func set_action_active(id: String, active: bool) -> void:
	_active[id] = active
	var btn := _buttons.get(id, null) as Button
	if btn == null:
		return
	if btn.toggle_mode:
		btn.set_pressed_no_signal(active)
	_refresh_button_style(id)


func set_action_enabled(id: String, enabled: bool, reason := "") -> void:
	var btn := _buttons.get(id, null) as Button
	if btn == null:
		return
	btn.disabled = not enabled
	btn.tooltip_text = reason if (not enabled and reason != "") else str(btn.get_meta("label", id))


func action_button(id: String) -> Button:
	return _buttons.get(id, null) as Button


func visible_action_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	if not visible:
		return ids
	for action in _actions:
		var id := str(action.get("id", ""))
		if id != "":
			ids.append(id)
	return ids


func _update_size() -> void:
	if _row == null or _scroll == null:
		return
	var row_w := 0.0
	var count := 0
	for child in _row.get_children():
		if child is Control and (child as Control).visible:
			if count > 0:
				row_w += GAP
			var c := child as Control
			row_w += maxf(c.custom_minimum_size.x, c.get_combined_minimum_size().x)
			count += 1
	var label_w := 0.0
	if _label_pill != null and _label_pill.visible:
		label_w = _label_pill.get_combined_minimum_size().x + GAP * 2.0
	var natural_w := PAD_X * 2.0 + label_w + row_w
	var final_w := minf(natural_w, _max_width)
	var scroll_w := maxf(0.0, final_w - PAD_X * 2.0 - label_w)
	_scroll.custom_minimum_size = Vector2(scroll_w, BAR_HEIGHT)
	custom_minimum_size = Vector2(final_w, BAR_HEIGHT)
	size = Vector2(final_w, BAR_HEIGHT)


func _refresh_button_style(id: String) -> void:
	var btn := _buttons.get(id, null) as Button
	if btn == null:
		return
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		btn.remove_theme_stylebox_override(state)
	for key in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color",
			"icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color"]:
		btn.remove_theme_color_override(key)
	btn.focus_mode = Control.FOCUS_NONE
	if bool(btn.get_meta("danger", false)):
		btn.add_theme_color_override("icon_normal_color", Kit.DANGER)
		btn.add_theme_color_override("icon_hover_color", Kit.DANGER)
		btn.add_theme_color_override("font_color", Kit.DANGER)
	if bool(_active.get(id, false)):
		var style := Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_CONTROL, Color(0, 0, 0, 0), 0)
		style.border_width_bottom = 2
		style.border_color = Kit.FOCUS_BRIGHT
		for state in ["normal", "hover", "pressed", "hover_pressed"]:
			btn.add_theme_stylebox_override(state, style.duplicate())
		for key in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color",
				"icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color"]:
			btn.add_theme_color_override(key, Kit.FOCUS_BRIGHT)
	elif _touch_mode:
		var normal := btn.get_theme_stylebox("normal")
		if normal != null:
			btn.add_theme_stylebox_override("hover", normal.duplicate())
		var pressed := btn.get_theme_stylebox("pressed")
		if pressed != null:
			btn.add_theme_stylebox_override("hover_pressed", pressed.duplicate())
