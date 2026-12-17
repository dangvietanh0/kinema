extends PanelContainer
## The shared stage transport: play, skip to start, timecode, add key, Animate.
##
## It reports intent and renders document state; the editor owns the document.
## Animate is text only because it navigates, it does not mutate the clip.

signal play_requested
signal skip_start_requested
signal time_requested
signal add_key_requested
signal animate_requested
signal assign_graph_requested

const HEIGHT_TOUCH := 44
const HEIGHT_DESKTOP := 32
const DEFAULT_KEY_REASON := "Select an object to add a key."
const DEFAULT_ASSIGN_REASON := "Select a segment first"

var _layout_mode := "studio"
var _playing := false
var _floating_pill := false

var _row: HBoxContainer
var _play_button: Button
var _skip_button: Button
var _time_button: Button
var _assign_button: Button
var _add_key_button: Button
var _expand_button: Button


func _ready() -> void:
	add_theme_constant_override("separation", 0)
	_ensure_built()
	_bind()
	_apply_mode()


## The authored scene supplies the row and its five controls. A direct
## `Script.new()` builds the same structure so both mount paths stay valid.
func _ensure_built() -> void:
	_row = get_node_or_null("%Row") as HBoxContainer
	if _row != null:
		return
	_row = HBoxContainer.new()
	_row.name = "Row"
	_row.unique_name_in_owner = true
	_row.add_theme_constant_override("separation", 4)
	add_child(_row)
	_expand_button = _bare_button("Animate")
	_play_button = _bare_button("Play")
	_skip_button = _bare_button("Skip")
	_time_button = _bare_button("Time")
	_assign_button = _bare_button("Assign")
	_add_key_button = _bare_button("AddKey")


func _bare_button(node_name: String) -> Button:
	var button := Button.new()
	button.name = node_name
	button.unique_name_in_owner = true
	button.focus_mode = Control.FOCUS_NONE
	_row.add_child(button)
	return button


func _bind() -> void:
	if _row == null:
		return
	if _play_button == null:
		_play_button = get_node_or_null("%Play") as Button
		_skip_button = get_node_or_null("%Skip") as Button
		_time_button = get_node_or_null("%Time") as Button
		_assign_button = get_node_or_null("%Assign") as Button
		_add_key_button = get_node_or_null("%AddKey") as Button
		_expand_button = get_node_or_null("%Animate") as Button
	if _play_button != null:
		Kit.style_icon_button(_play_button, "play", 44, 20)
		_play_button.tooltip_text = "Play"
		_play_button.set_meta("action_id", "play")
		_play_button.set_meta("action_icon", "play")
		if not _play_button.pressed.is_connected(_on_play_pressed):
			_play_button.pressed.connect(_on_play_pressed)
	if _skip_button != null:
		Kit.style_icon_button(_skip_button, "skip-back", 44, 20)
		_skip_button.tooltip_text = "Skip to start"
		_skip_button.set_meta("action_id", "skip-back")
		_skip_button.set_meta("action_icon", "skip-back")
		if not _skip_button.pressed.is_connected(_on_skip_pressed):
			_skip_button.pressed.connect(_on_skip_pressed)
	if _time_button != null:
		_time_button.text = "00:00:00"
		_time_button.alignment = HORIZONTAL_ALIGNMENT_CENTER
		_time_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_time_button.add_theme_font_override("font", Kit.font_mono)
		_time_button.add_theme_font_size_override("font_size", 12)
		_time_button.theme_type_variation = "SmallButton"
		_time_button.tooltip_text = "Go to time"
		_time_button.set_meta("action_id", "time")
		_time_button.set_meta("action_icon", "")
		if not _time_button.pressed.is_connected(_on_time_pressed):
			_time_button.pressed.connect(_on_time_pressed)
	if _add_key_button != null:
		Kit.style_icon_button(_add_key_button, "diamond-plus", 44, 20)
		_add_key_button.tooltip_text = "Add a key at the playhead"
		_add_key_button.set_meta("action_id", "add_key")
		_add_key_button.set_meta("action_icon", "diamond-plus")
		if not _add_key_button.pressed.is_connected(_on_add_key_pressed):
			_add_key_button.pressed.connect(_on_add_key_pressed)
	if _assign_button != null:
		Kit.style_icon_button(_assign_button, "chart-spline", 44, 20)
		_assign_button.tooltip_text = DEFAULT_ASSIGN_REASON
		_assign_button.disabled = true
		_assign_button.set_meta("action_id", "assign_graph")
		_assign_button.set_meta("action_icon", "chart-spline")
		if not _assign_button.pressed.is_connected(_on_assign_pressed):
			_assign_button.pressed.connect(_on_assign_pressed)
	if _expand_button != null:
		Kit.style_icon_button(_expand_button, "chevron-up", 44, 20)
		_expand_button.text = ""
		_expand_button.theme_type_variation = ""
		_expand_button.tooltip_text = "Expand the Scene timeline"
		_expand_button.set_meta("action_id", "animate")
		_expand_button.set_meta("action_icon", "chevron-up")
		if not _expand_button.pressed.is_connected(_on_animate_pressed):
			_expand_button.pressed.connect(_on_animate_pressed)


func _on_play_pressed() -> void:
	play_requested.emit()


func _on_skip_pressed() -> void:
	skip_start_requested.emit()


func _on_time_pressed() -> void:
	time_requested.emit()


func _on_add_key_pressed() -> void:
	add_key_requested.emit()


func _on_assign_pressed() -> void:
	assign_graph_requested.emit()


func _on_animate_pressed() -> void:
	animate_requested.emit()


func set_layout_mode(mode: String) -> void:
	_layout_mode = mode if mode in ["compact", "studio", "desktop"] else "studio"
	_apply_mode()


func set_floating_pill(floating: bool) -> void:
	if _floating_pill == floating:
		return
	_floating_pill = floating
	_apply_mode()


func is_floating_pill() -> bool:
	return _floating_pill


func set_playing(playing: bool) -> void:
	_playing = playing
	if _play_button == null:
		return
	_play_button.icon = Kit.icon_texture("pause" if playing else "play")
	_play_button.set_meta("action_icon", "pause" if playing else "play")
	_play_button.tooltip_text = "Pause" if playing else "Play"
	_play_button.set_meta("action_id", "pause" if playing else "play")


func set_timecode(text: String) -> void:
	if _time_button != null:
		_time_button.text = text


func set_add_key_enabled(enabled: bool, reason := "") -> void:
	if _add_key_button == null:
		return
	_add_key_button.disabled = not enabled
	_add_key_button.tooltip_text = (reason if reason != "" else DEFAULT_KEY_REASON) \
		if not enabled else "Add a key at the playhead"


func play_button() -> Button:
	return _play_button


func assign_button() -> Button:
	return _assign_button


func set_assign_enabled(enabled: bool, reason := "") -> void:
	if _assign_button == null:
		return
	_assign_button.disabled = not enabled
	_assign_button.tooltip_text = (reason if reason != "" else DEFAULT_ASSIGN_REASON) \
		if not enabled else "Assign a saved graph"


func add_key_button() -> Button:
	return _add_key_button


func expand_button() -> Button:
	return _expand_button


## Compatibility alias: layout.gd and shell.gd still read this name.
func animate_button() -> Button:
	return _expand_button


func time_button() -> Button:
	return _time_button


func action_button(id: String) -> Button:
	if _row == null:
		return null
	for child in _row.get_children():
		if child is Button and str(child.get_meta("action_id", "")) == id:
			return child
	return null


func visible_action_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	if _row == null:
		return ids
	for child in _row.get_children():
		if child is Button and child.visible:
			var id := str(child.get_meta("action_id", ""))
			if id != "":
				ids.append(id)
	return ids


func _apply_mode() -> void:
	var desktop := _layout_mode == "desktop"
	var height := float(HEIGHT_DESKTOP if desktop else HEIGHT_TOUCH)
	var icon_side := 28.0 if desktop else 44.0
	custom_minimum_size.y = height
	var style: StyleBoxFlat
	if _floating_pill:
		style = Kit.flat_style(Color(0.047, 0.047, 0.047, 0.94), Kit.R_FLOAT, Kit.BORDER_SOFT, 1)
		style.content_margin_left = 6
		style.content_margin_right = 6
	else:
		style = Kit.flat_style(Kit.SURFACE_2, 0, Color(0, 0, 0, 0), 0)
		style.content_margin_left = 4
		style.content_margin_right = 4
	style.content_margin_top = 0
	style.content_margin_bottom = 0
	add_theme_stylebox_override("panel", style)
	for button in [_play_button, _skip_button, _assign_button, _add_key_button]:
		if button == null:
			continue
		button.custom_minimum_size = Vector2(icon_side, icon_side)
		button.add_theme_constant_override("icon_max_width", 18 if desktop else 20)
		if desktop:
			Kit.exempt_from_hit_floor(button)
	if _add_key_button != null:
		# On the phone row Assign graph takes Add Keys' slot; the Timeline's
		# own transport keeps Add Keys reachable once the sheet is expanded.
		_add_key_button.visible = _layout_mode != "compact"
	if _time_button != null:
		_time_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER if _floating_pill else Control.SIZE_EXPAND_FILL
		_time_button.custom_minimum_size = Vector2(84.0 if _floating_pill else 96.0, height)
		_time_button.add_theme_font_size_override("font_size", 11 if desktop else 12)
		if desktop:
			Kit.exempt_from_hit_floor(_time_button)
	if _expand_button != null:
		_expand_button.custom_minimum_size = Vector2(icon_side, height)
		if desktop:
			Kit.exempt_from_hit_floor(_expand_button)
