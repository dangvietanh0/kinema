extends PanelContainer
## The Graph Editor's Tracks column: one 44 dp object row per document object
## plus a 44 dp button for each transform channel with its real key count.
##
## The panel never invents document data. It reads `doc.objects` and
## `doc.get_channel_keys()`, rebuilds on the document's own change signals, and
## reports the tapped object/channel so the editor can route the one graph
## selection entry point.

signal context_requested(object_id: String, channel: String)

const DocumentScript = preload("res://src/core/document.gd")

const ROW_HEIGHT := 44.0
const KEY_SEP := "\u001f"

var doc: DocumentScript = null

var _column: VBoxContainer
var _header: HBoxContainer
var _title: Label
var _chevron: Button
var _body: Control
var _rows: VBoxContainer
var _empty: Label
var _bound := false
var _expanded := true
var _buttons: Dictionary = {}
var _selected_object := ""
var _selected_channel := ""
## The real number of channel rows the current document produces.
var _channel_count := 0


func _ready() -> void:
	_ensure_built()
	_bind()
	_apply_expanded(bool(Prefs.get_value("ui.graph_tracks_expanded", true)))


## The authored scene supplies the whole tree. A direct `Script.new()` builds
## the same structure so the contract does not depend on how it was mounted.
func _ensure_built() -> void:
	if get_node_or_null("Column") != null:
		return
	_column = VBoxContainer.new()
	_column.name = "Column"
	_column.unique_name_in_owner = true
	_column.add_theme_constant_override("separation", 0)
	add_child(_column)

	_header = HBoxContainer.new()
	_header.name = "Header"
	_header.unique_name_in_owner = true
	_header.custom_minimum_size.y = ROW_HEIGHT
	_header.add_theme_constant_override("separation", 6)
	_column.add_child(_header)

	_title = Kit.section_label("Tracks")
	_title.name = "Title"
	_title.unique_name_in_owner = true
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_header.add_child(_title)

	var spacer := Control.new()
	spacer.name = "Spacer"
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_header.add_child(spacer)

	_chevron = Button.new()
	_chevron.name = "Chevron"
	_chevron.unique_name_in_owner = true
	_header.add_child(_chevron)

	_body = ScrollContainer.new()
	_body.name = "Body"
	_body.unique_name_in_owner = true
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_column.add_child(_body)

	_rows = VBoxContainer.new()
	_rows.name = "Rows"
	_rows.unique_name_in_owner = true
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rows.add_theme_constant_override("separation", 1)
	_body.add_child(_rows)

	_empty = Kit.label("No animation tracks yet.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	_empty.name = "Empty"
	_empty.unique_name_in_owner = true
	_empty.visible = false
	_empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.add_child(_empty)


func _bind() -> void:
	if _bound:
		return
	_bound = true
	_column = get_node_or_null("%Column") as VBoxContainer
	_header = get_node_or_null("%Header") as HBoxContainer
	_title = get_node_or_null("%Title") as Label
	_chevron = get_node_or_null("%Chevron") as Button
	_body = get_node_or_null("%Body") as Control
	_rows = get_node_or_null("%Rows") as VBoxContainer
	_empty = get_node_or_null("%Empty") as Label
	if _chevron != null:
		Kit.style_icon_button(_chevron, "chevron-up", 44, 18)
		if not _chevron.pressed.is_connected(_on_chevron_pressed):
			_chevron.pressed.connect(_on_chevron_pressed)
	if _header != null and not _header.gui_input.is_connected(_on_header_input):
		_header.gui_input.connect(_on_header_input)
	_apply_expanded(_expanded)


func setup(document: Node3D) -> void:
	doc = document
	if doc != null:
		if not doc.scene_changed.is_connected(_refresh):
			doc.scene_changed.connect(_refresh)
		if not doc.selection_changed.is_connected(_on_selection_changed):
			doc.selection_changed.connect(_on_selection_changed)
		if not doc.keyframes_changed.is_connected(_on_keyframes_changed):
			doc.keyframes_changed.connect(_on_keyframes_changed)
		if not doc.object_changed.is_connected(_on_object_changed):
			doc.object_changed.connect(_on_object_changed)
		if not doc.active_clip_changed.is_connected(_on_clip_changed):
			doc.active_clip_changed.connect(_on_clip_changed)
	_refresh()


func _refresh() -> void:
	if _rows == null:
		return
	for child in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	_buttons.clear()
	var count := 0
	if doc != null:
		for raw in doc.objects:
			if not raw is Dictionary:
				continue
			var obj: Dictionary = raw
			var object_id := str(obj.get("id", ""))
			_rows.add_child(_object_row(str(obj.get("name", object_id))))
			for channel in doc.CHANNELS:
				var key_count: int = doc.get_channel_keys(object_id, str(channel)).size()
				var button := _channel_row(object_id, str(channel), key_count)
				_rows.add_child(button)
				count += 1
	_channel_count = count
	if _empty != null:
		_empty.visible = count == 0
	_sync_selection()
	_apply_expanded(_expanded)


func _object_row(label_text: String) -> Control:
	var row := Label.new()
	row.text = label_text
	row.custom_minimum_size.y = ROW_HEIGHT
	row.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_theme_font_override("font", Kit.font_for(500))
	row.add_theme_font_size_override("font_size", Kit.TYPE_BODY)
	row.add_theme_color_override("font_color", Kit.TEXT)
	row.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.clip_text = true
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return row


func _channel_row(object_id: String, channel: String, key_count: int) -> Button:
	var label := str(doc.CHANNEL_LABELS.get(channel, channel)) if doc != null \
		else channel.capitalize()
	var button := Kit.text_button("%s  ·  %d %s" % [
		label, key_count, "key" if key_count == 1 else "keys"], "", false, true)
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	button.custom_minimum_size.y = ROW_HEIGHT
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.tooltip_text = "%s · %d keys" % [label, key_count]
	button.set_meta("object_id", object_id)
	button.set_meta("channel", channel)
	button.pressed.connect(func() -> void:
		context_requested.emit(object_id, channel)
	)
	_buttons[_key(object_id, channel)] = button
	return button


func _key(object_id: String, channel: String) -> String:
	return object_id + KEY_SEP + channel


func channel_count() -> int:
	return _channel_count


func channel_button(object_id: String, channel: String) -> Button:
	return _buttons.get(_key(object_id, channel), null)


func expanded() -> bool:
	return _expanded


func set_expanded(value: bool) -> void:
	_apply_expanded(value)
	Prefs.set_value("ui.graph_tracks_expanded", value)


func set_selected(object_id: String, channel: String) -> void:
	_selected_object = object_id
	_selected_channel = channel
	_sync_selection()


func selected_channel() -> String:
	return _selected_channel


func _apply_expanded(value: bool) -> void:
	_expanded = value
	if _body != null:
		_body.visible = value
	if _chevron != null:
		_chevron.icon = Kit.icon_texture("chevron-up" if value else "chevron-down")
		_chevron.tooltip_text = "Collapse tracks" if value else "Expand tracks"


func _sync_selection() -> void:
	for key in _buttons.keys():
		var button: Button = _buttons[key]
		if button == null or not is_instance_valid(button):
			continue
		var active := str(button.get_meta("object_id", "")) == _selected_object \
			and str(button.get_meta("channel", "")) == _selected_channel
		if active:
			button.add_theme_stylebox_override(
				"normal", Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_CONTROL))
			button.add_theme_color_override("font_color", Kit.TEXT)
		else:
			button.remove_theme_stylebox_override("normal")
			button.remove_theme_color_override("font_color")


func _on_chevron_pressed() -> void:
	set_expanded(not _expanded)


func _on_header_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.pressed and mouse.button_index == MOUSE_BUTTON_LEFT \
				and mouse.double_click:
			set_expanded(not _expanded)
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed and touch.double_tap:
			set_expanded(not _expanded)


func _on_selection_changed(_id: String) -> void:
	_refresh()


func _on_keyframes_changed(_id: String) -> void:
	_refresh()


func _on_object_changed(_id: String) -> void:
	_refresh()


func _on_clip_changed(_id: String) -> void:
	_refresh()
