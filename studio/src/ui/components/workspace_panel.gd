extends Control
## One reusable panel host for Scene overlays and the Shading/Rig/Render
## workspace panels.
##
## The host never owns document state: the editor reparents the existing
## outliner, inspector or rig frame into `_content_host` and swaps them without
## rebuilding them. Reserved mode takes layout width through the editor's
## spacer; overlay mode floats over the stage with a scrim.

signal closed
signal tab_requested(id: String)
signal pin_toggled(pinned: bool)

enum Mode { HIDDEN, RESERVED, OVERLAY }

const HEADER_H := 44.0
const MIN_WIDTH := 280.0
const MAX_WIDTH := 360.0
const OVERLAY_MAX := 400.0

var _mode: Mode = Mode.HIDDEN
var _requested_width := 300.0
var _top_inset := 44.0
var _title := ""
var _badge := ""
var _scrim_enabled := true
var _pinned := false

var _scrim: ColorRect
var _panel: PanelContainer
var _header: HBoxContainer
var _title_label: Label
var _badge_label: Label
var _tabs_row: HBoxContainer
var _tab_buttons: Dictionary = {}
var _pin_button: Button
var _close: Button
var _content_host: VBoxContainer
var _content: Control = null


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	z_index = 12
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ensure_built()
	_bind()
	set_mode(Mode.HIDDEN)
	if not resized.is_connected(_apply_geometry):
		resized.connect(_apply_geometry)


## The authored scene supplies the surface, header and content host. A direct
## `Script.new()` builds the same structure so the contract never depends on
## which path mounted the panel.
func _ensure_built() -> void:
	if get_node_or_null("%Panel") != null:
		return
	_scrim = ColorRect.new()
	_scrim.name = "Scrim"
	_scrim.unique_name_in_owner = true
	_scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_scrim.mouse_filter = Control.MOUSE_FILTER_STOP
	_scrim.visible = false
	add_child(_scrim)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.unique_name_in_owner = true
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_panel)

	var column := VBoxContainer.new()
	column.name = "Column"
	column.unique_name_in_owner = true
	column.add_theme_constant_override("separation", 0)
	_panel.add_child(column)

	var head_margin := MarginContainer.new()
	head_margin.name = "HeaderMargin"
	head_margin.unique_name_in_owner = true
	head_margin.add_theme_constant_override("margin_left", 12)
	head_margin.add_theme_constant_override("margin_right", 4)
	head_margin.add_theme_constant_override("margin_top", 0)
	head_margin.add_theme_constant_override("margin_bottom", 0)
	column.add_child(head_margin)

	_header = HBoxContainer.new()
	_header.name = "Header"
	_header.unique_name_in_owner = true
	_header.custom_minimum_size.y = HEADER_H
	_header.add_theme_constant_override("separation", 6)
	head_margin.add_child(_header)

	_title_label = Label.new()
	_title_label.name = "Title"
	_title_label.unique_name_in_owner = true
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title_label.clip_text = true
	_header.add_child(_title_label)

	_badge_label = Label.new()
	_badge_label.name = "Badge"
	_badge_label.unique_name_in_owner = true
	_badge_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_badge_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_badge_label.clip_text = true
	_badge_label.visible = false
	_header.add_child(_badge_label)

	_close = Button.new()
	_close.name = "Close"
	_close.unique_name_in_owner = true
	_close.visible = false
	_header.add_child(_close)

	_content_host = VBoxContainer.new()
	_content_host.name = "ContentHost"
	_content_host.unique_name_in_owner = true
	_content_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content_host.add_theme_constant_override("separation", 0)
	column.add_child(_content_host)


func _bind() -> void:
	# Override only the refs the authored tree actually supplies, so the direct
	# `Script.new()` path keeps the nodes `_ensure_built()` created.
	var scrim := get_node_or_null("%Scrim") as ColorRect
	if scrim != null:
		_scrim = scrim
	var panel := get_node_or_null("%Panel") as PanelContainer
	if panel != null:
		_panel = panel
	var header := get_node_or_null("%Header") as HBoxContainer
	if header != null:
		_header = header
	var title := get_node_or_null("%Title") as Label
	if title != null:
		_title_label = title
	var badge := get_node_or_null("%Badge") as Label
	if badge != null:
		_badge_label = badge
	var close_button := get_node_or_null("%Close") as Button
	if close_button != null:
		_close = close_button
	var content_host := get_node_or_null("%ContentHost") as VBoxContainer
	if content_host != null:
		_content_host = content_host
	if _scrim != null:
		_scrim.color = Kit.SCRIM
		_scrim.mouse_filter = Control.MOUSE_FILTER_STOP
		_scrim.visible = false
		if not _scrim.gui_input.is_connected(_on_scrim_input):
			_scrim.gui_input.connect(_on_scrim_input)
	if _panel != null:
		var style := Kit.flat_style(Kit.SURFACE, 0, Kit.BORDER_SOFT, 0)
		style.border_width_left = 1
		style.content_margin_left = 0
		style.content_margin_right = 0
		style.content_margin_top = 0
		style.content_margin_bottom = 0
		_panel.add_theme_stylebox_override("panel", style)
	if _title_label != null:
		_title_label.text = _title
		_title_label.add_theme_color_override("font_color", Kit.TEXT)
		_title_label.add_theme_font_override("font", Kit.font_for(600))
		_title_label.add_theme_font_size_override("font_size", 13)
		_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_title_label.clip_text = true
	if _badge_label != null:
		_badge_label.add_theme_color_override("font_color", Kit.TEXT_MUTED)
		_badge_label.add_theme_font_override("font", Kit.font_for(400))
		_badge_label.add_theme_font_size_override("font_size", 11)
		_badge_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_badge_label.text = _badge
		_badge_label.visible = _badge != ""
	if _close != null:
		Kit.style_icon_button(_close, "x", 44, 20)
		_close.tooltip_text = "Close the panel"
		_close.visible = false
		if not _close.pressed.is_connected(_on_close_pressed):
			_close.pressed.connect(_on_close_pressed)
	if _header != null:
		if _tabs_row == null:
			_tabs_row = HBoxContainer.new()
			_tabs_row.name = "HeaderTabs"
			_tabs_row.add_theme_constant_override("separation", 2)
			_tabs_row.visible = false
			_header.add_child(_tabs_row)
			if _badge_label != null and _badge_label.get_parent() == _header:
				_header.move_child(_tabs_row, _badge_label.get_index())
		if _pin_button == null:
			_pin_button = Kit.icon_button("panel-right", "Pin panel beside viewport", 44, 18)
			_pin_button.name = "Pin"
			_pin_button.toggle_mode = true
			_pin_button.focus_mode = Control.FOCUS_NONE
			_pin_button.visible = false
			_pin_button.toggled.connect(func(on: bool) -> void:
				_pinned = on
				_refresh_pin_style()
				pin_toggled.emit(on)
			)
			_header.add_child(_pin_button)
			if _close != null and _close.get_parent() == _header:
				_header.move_child(_pin_button, _close.get_index())
	_apply_geometry()


func set_scrim_enabled(enabled: bool) -> void:
	_scrim_enabled = enabled
	if _scrim != null:
		_scrim.visible = _mode == Mode.OVERLAY and _scrim_enabled


func set_pin_visible(is_visible: bool, pinned := false) -> void:
	_pinned = pinned
	if _pin_button != null:
		_pin_button.visible = is_visible
		_pin_button.set_pressed_no_signal(pinned)
		_refresh_pin_style()


func pin_button() -> Button:
	return _pin_button


func _refresh_pin_style() -> void:
	if _pin_button == null:
		return
	_pin_button.remove_theme_stylebox_override("normal")
	_pin_button.remove_theme_stylebox_override("pressed")
	if _pinned:
		var style := Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_CONTROL, Color(0, 0, 0, 0), 0)
		style.border_width_bottom = 2
		style.border_color = Kit.FOCUS_BRIGHT
		_pin_button.add_theme_stylebox_override("normal", style)
		_pin_button.add_theme_stylebox_override("pressed", style.duplicate())


func set_tabs(tabs: Array, active_id := "") -> void:
	if _tabs_row == null:
		return
	for c in _tabs_row.get_children():
		_tabs_row.remove_child(c)
		c.queue_free()
	_tab_buttons.clear()
	_tabs_row.visible = not tabs.is_empty()
	if _title_label != null:
		_title_label.visible = tabs.is_empty()
	for raw in tabs:
		if not (raw is Dictionary):
			continue
		var d := raw as Dictionary
		var tid := str(d.get("id", ""))
		var label := str(d.get("label", tid))
		var btn := Kit.text_toggle(label)
		btn.custom_minimum_size = Vector2(56, 44)
		btn.add_theme_font_size_override("font_size", 12)
		btn.focus_mode = Control.FOCUS_NONE
		var is_active := tid == active_id
		btn.set_pressed_no_signal(is_active)
		if is_active:
			var st := Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_CONTROL, Color(0, 0, 0, 0), 0)
			st.border_width_bottom = 2
			st.border_color = Kit.FOCUS_BRIGHT
			btn.add_theme_stylebox_override("normal", st)
			btn.add_theme_stylebox_override("pressed", st.duplicate())
		btn.pressed.connect(func() -> void: tab_requested.emit(tid))
		_tabs_row.add_child(btn)
		_tab_buttons[tid] = btn


## The panel starts at the top bar's bottom edge and never covers it.
func setup(title: String, top_bar_height := 44.0) -> void:
	_top_inset = maxf(top_bar_height, 0.0)
	set_title(title)
	_apply_geometry()


func set_top_bar_height(value: float) -> void:
	_top_inset = maxf(value, 0.0)
	_apply_geometry()


func set_mode(mode: int) -> void:
	_mode = mode as Mode
	match _mode:
		Mode.HIDDEN:
			_panel.visible = false
			_scrim.visible = false
		Mode.RESERVED:
			_panel.visible = true
			_scrim.visible = false
			_close.visible = false
		Mode.OVERLAY:
			_panel.visible = true
			_scrim.visible = _scrim_enabled
			_close.visible = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_apply_geometry()


## Store the requested width and clamp it for the current mode. Reserved panels
## stay between 280 and 360 dp; overlays never exceed 400 dp.
func set_panel_width(width: float) -> void:
	_requested_width = maxf(width, 0.0)
	_apply_geometry()


func set_title(value: String) -> void:
	_title = value
	if _title_label != null:
		_title_label.text = _title


func set_badge(value: String) -> void:
	_badge = value
	if _badge_label != null:
		_badge_label.text = _badge
		_badge_label.visible = _badge != ""


func set_content(control: Control) -> void:
	if _content_host == null:
		return
	if control == _content:
		if control == null:
			return
		# The wrapper can move to the docked right column while the overlay
		# still points at it. Re-host it instead of showing an empty panel.
		if control.get_parent() != _content_host:
			if control.get_parent() != null:
				control.get_parent().remove_child(control)
			_content_host.add_child(control)
		control.visible = true
		return
	if _content != null and is_instance_valid(_content) and _content.get_parent() == _content_host:
		_content_host.remove_child(_content)
	_content = control
	if control != null:
		if control.get_parent() != null and control.get_parent() != _content_host:
			control.get_parent().remove_child(control)
		if control.get_parent() != _content_host:
			_content_host.add_child(control)
		control.visible = true


func content() -> Control:
	return _content


func mode() -> int:
	return _mode


func panel_rect() -> Rect2:
	if _panel == null:
		return Rect2()
	return _panel.get_global_rect()


func close_button() -> Button:
	return _close


func scrim() -> ColorRect:
	return _scrim


func state_title() -> String:
	return _title


func state_badge() -> String:
	return _badge


func _panel_width() -> float:
	if _mode == Mode.RESERVED:
		return clampf(_requested_width, MIN_WIDTH, MAX_WIDTH)
	if _mode == Mode.OVERLAY:
		return minf(_requested_width, OVERLAY_MAX)
	return _requested_width


func _apply_geometry() -> void:
	if _panel == null:
		return
	var width := _panel_width()
	_panel.anchor_left = 1.0
	_panel.anchor_right = 1.0
	_panel.anchor_top = 0.0
	_panel.anchor_bottom = 1.0
	_panel.offset_left = -width
	_panel.offset_right = 0.0
	_panel.offset_top = _top_inset
	_panel.offset_bottom = 0.0
	_panel.custom_minimum_size.x = width


func _on_close_pressed() -> void:
	set_mode(Mode.HIDDEN)
	closed.emit()


func _on_scrim_input(event: InputEvent) -> void:
	if _mode != Mode.OVERLAY:
		return
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.pressed and mouse.button_index == MOUSE_BUTTON_LEFT:
			_on_close_pressed()
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			_on_close_pressed()
