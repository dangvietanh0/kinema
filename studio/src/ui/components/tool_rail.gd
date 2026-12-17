extends Control
## Floating left core tool rail for the 3D viewport.
##
## Keeps core transform tools (Select, Move, Rotate, Scale, Snap) pinned in
## consistent left-edge slots while allowing collapse to a single corner icon.
## Empty space outside the floating capsule passes pointer events straight to
## the 3D stage.

signal action_requested(id: String)
signal collapsed_changed(collapsed: bool)

const BUTTON_SIDE := 44.0
const PAD := 4.0
const GAP := 4.0
const RAIL_BG := Color(0.047, 0.047, 0.047, 0.92)

var _actions: Array = []
var _buttons: Dictionary = {}
var _active: Dictionary = {}
var _collapsed := false
var _touch_mode := true
var _max_height := 600.0

var _panel: PanelContainer
var _outer_box: VBoxContainer
var _scroll: ScrollContainer
var _list: VBoxContainer
var _collapse_button: Button
var _built := false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	_ensure_built()
	_apply_layout()


func _ensure_built() -> void:
	if _built:
		return
	_built = true

	_panel = PanelContainer.new()
	_panel.name = "RailPanel"
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var style := Kit.flat_style(RAIL_BG, Kit.R_FLOAT, Kit.BORDER_SOFT, 1)
	style.content_margin_left = PAD
	style.content_margin_right = PAD
	style.content_margin_top = PAD
	style.content_margin_bottom = PAD
	_panel.add_theme_stylebox_override("panel", style)
	add_child(_panel)

	_outer_box = VBoxContainer.new()
	_outer_box.add_theme_constant_override("separation", int(GAP))
	_outer_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_outer_box)

	_scroll = Kit.make_scroll("vertical")
	_scroll.name = "RailScroll"
	_scroll.scroll_deadzone = 8
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_outer_box.add_child(_scroll)
	Kit.configure_scroll(_scroll, "vertical")

	_list = VBoxContainer.new()
	_list.name = "Actions"
	_list.add_theme_constant_override("separation", int(GAP))
	_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rail_body: Node = Kit.scroll_body(_scroll)
	if rail_body != null:
		rail_body.add_child(_list)
	else:
		_scroll.add_child(_list)

	_collapse_button = Kit.icon_button("panel-left", "Hide tools", int(BUTTON_SIDE), 18)
	_collapse_button.name = "CollapseRail"
	_collapse_button.focus_mode = Control.FOCUS_NONE
	_collapse_button.set_meta("action_id", "tool_rail_toggle")
	_collapse_button.set_meta("action_icon", "panel-left")
	_collapse_button.pressed.connect(func() -> void:
		set_collapsed(not _collapsed)
	)
	_outer_box.add_child(_collapse_button)


func set_actions(actions: Array) -> void:
	_ensure_built()
	_actions.clear()
	for action in actions:
		if action is Dictionary:
			_actions.append((action as Dictionary).duplicate(true))
	_rebuild()


func _rebuild() -> void:
	for child in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	_buttons.clear()

	for action in _actions:
		var id := str(action.get("id", ""))
		if id == "":
			continue
		var label := str(action.get("label", id))
		var icon_name := str(action.get("icon", ""))
		var toggle := bool(action.get("toggle", false))
		var btn := Kit.icon_button(icon_name, label, int(BUTTON_SIDE), 18)
		btn.name = "Tool_" + id
		btn.toggle_mode = toggle
		btn.focus_mode = Control.FOCUS_NONE
		btn.set_meta("action_id", id)
		btn.set_meta("action_icon", icon_name)
		btn.set_meta("label", label)
		btn.set_meta("danger", bool(action.get("danger", false)))
		btn.pressed.connect(func() -> void: action_requested.emit(id))
		_list.add_child(btn)
		_buttons[id] = btn
		_refresh_button_style(id)
	_apply_layout()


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
	if id == "tool_rail_toggle":
		return _collapse_button
	return _buttons.get(id, null) as Button


func visible_action_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	if _collapsed:
		return ids
	for action in _actions:
		var id := str(action.get("id", ""))
		if id != "":
			ids.append(id)
	return ids


func set_collapsed(collapsed: bool) -> void:
	if _collapsed == collapsed:
		return
	_collapsed = collapsed
	_apply_layout()
	collapsed_changed.emit(_collapsed)


func is_collapsed() -> bool:
	return _collapsed


func set_touch_mode(enabled: bool) -> void:
	_touch_mode = enabled
	for id in _buttons.keys():
		_refresh_button_style(str(id))


func set_max_height(height: float) -> void:
	_max_height = maxf(BUTTON_SIDE + PAD * 2.0, height)
	_apply_layout()


func rail_rect() -> Rect2:
	if _panel == null:
		return Rect2()
	return Rect2(position + _panel.position, _panel.size)


func _apply_layout() -> void:
	if _panel == null or _scroll == null:
		return
	_scroll.visible = not _collapsed
	if _collapse_button != null:
		Kit.set_icon(_collapse_button, "tool-select" if _collapsed else "panel-left")
		_collapse_button.tooltip_text = "Show tools" if _collapsed else "Hide tools"
	var w := BUTTON_SIDE + PAD * 2.0 + (Kit.SCROLL_PAD if Kit.scroll_body(_scroll) != null else 0.0)
	var count := _buttons.size()
	var list_h := float(count) * BUTTON_SIDE + float(maxi(0, count - 1)) * GAP
	var body_pad := Kit.SCROLL_PAD if Kit.scroll_body(_scroll) != null else 0.0
	var need_h := list_h + body_pad
	var collapse_h := BUTTON_SIDE
	var total_h := (collapse_h + PAD * 2.0) if _collapsed else (need_h + GAP + collapse_h + PAD * 2.0)
	var final_h := minf(total_h, _max_height)
	var scroll_h := maxf(0.0, final_h - PAD * 2.0 - collapse_h - (0.0 if _collapsed else GAP))
	var scroll_w := BUTTON_SIDE + (Kit.SCROLL_PAD if Kit.scroll_body(_scroll) != null else 0.0)
	_scroll.custom_minimum_size = Vector2(scroll_w, minf(need_h, scroll_h) if not _collapsed else 0.0)
	_panel.custom_minimum_size = Vector2(w, final_h)
	_panel.size = Vector2(w, final_h)
	custom_minimum_size = Vector2(w, final_h)
	size = Vector2(w, final_h)


func _refresh_button_style(id: String) -> void:
	var btn := _buttons.get(id, null) as Button
	if btn == null:
		return
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		btn.remove_theme_stylebox_override(state)
	for key in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color"]:
		btn.remove_theme_color_override(key)
	btn.focus_mode = Control.FOCUS_NONE
	if bool(btn.get_meta("danger", false)):
		btn.add_theme_color_override("icon_normal_color", Kit.DANGER)
		btn.add_theme_color_override("icon_hover_color", Kit.DANGER)
	if bool(_active.get(id, false)):
		var style := Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_CONTROL, Color(0, 0, 0, 0), 0)
		style.border_width_left = 2
		style.border_color = Kit.FOCUS_BRIGHT
		for state in ["normal", "hover", "pressed", "hover_pressed"]:
			btn.add_theme_stylebox_override(state, style.duplicate())
		for key in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color"]:
			btn.add_theme_color_override(key, Kit.FOCUS_BRIGHT)
	elif _touch_mode:
		var normal := btn.get_theme_stylebox("normal")
		if normal != null:
			btn.add_theme_stylebox_override("hover", normal.duplicate())
		var pressed := btn.get_theme_stylebox("pressed")
		if pressed != null:
			btn.add_theme_stylebox_override("hover_pressed", pressed.duplicate())
