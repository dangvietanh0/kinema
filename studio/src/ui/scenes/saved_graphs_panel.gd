extends PanelContainer
## The Graph Editor's saved-graph library: one card per real saved curve graph
## with its name, a mini curve drawn from the record, a transparent select
## target and a 44 dp overflow menu for Rename/Delete.
##
## The panel reads `doc.animation_system.graphs()` and refreshes on
## `graph_library_changed`/`scene_changed`. Rename and Delete are requests: the
## editor owns the name sheet and the undoable Document call.

signal graph_selected(id: String)
signal rename_requested(id: String)
signal delete_requested(id: String)
signal update_requested
signal save_as_requested

const DocumentScript = preload("res://src/core/document.gd")
const SpeedCurveScript = preload("res://src/core/speed_curve.gd")
const MenuPanelScript = preload("res://src/ui/components/menu_panel.gd")

const ROW_HEIGHT := 44.0
const EMPTY_TITLE := "No saved graphs"
const EMPTY_SUB_LIBRARY := "Save a cubic or preset segment to reuse its shape."
const EMPTY_SUB_PICKER := "Save a curve in the Graph Editor, then assign it here."

var doc: DocumentScript = null

var _column: VBoxContainer
var _header: HBoxContainer
var _title: Label
var _chevron: Button
var _body: Control
var _list: VBoxContainer
var _empty: Control
var _empty_title: Label
var _empty_sub: Label
var _menu: Control
var _menu_graph_id := ""
var _cards: Dictionary = {}
var _bound := false
var _expanded := true
var _selected_id := ""
var _drop_available := false
var _drop_reason := ""
var _picker_mode := false
var _apply_enabled := false
var _apply_reason := ""
var _editing_id := ""
var _editing_name := ""
var _edit_available := true
var _edit_reason := ""
var _edit_bar: HBoxContainer
var _update_button: Button
var _save_as_button: Button


## The mini graph plots the record's real easing shape. Cubic handles use
## `cubic_ease`; preset families use their SpeedCurve id.
class MiniCurve extends Control:
	const SpeedCurveScript = preload("res://src/core/speed_curve.gd")

	var record: Dictionary = {}

	func _draw() -> void:
		var rect := Rect2(0, 1, size.x, maxf(1.0, size.y - 2.0))
		draw_rect(rect, Kit.SURFACE, true)
		draw_line(Vector2(rect.position.x, rect.end.y),
			Vector2(rect.end.x, rect.end.y), Kit.BORDER, 1.0)
		if record.is_empty():
			return
		var family := str(record.get("family", ""))
		var points := PackedVector2Array()
		var values: Array[float] = []
		var samples := 40
		var x1 := float(record.get("x1", 1.0 / 3.0))
		var y1 := float(record.get("y1", 1.0 / 3.0))
		var x2 := float(record.get("x2", 2.0 / 3.0))
		var y2 := float(record.get("y2", 2.0 / 3.0))
		var preset := str(record.get("preset", ""))
		var params: Variant = record.get("params", {})
		var lo := 0.0
		var hi := 1.0
		for i in range(samples + 1):
			var t := float(i) / float(samples)
			var value := 0.0
			if family == "cubic":
				value = SpeedCurveScript.cubic_ease(t, x1, y1, x2, y2)
			else:
				value = SpeedCurveScript.evaluate(preset, t, params)
			values.append(value)
			lo = minf(lo, value)
			hi = maxf(hi, value)
		var vspan := maxf(0.001, hi - lo)
		for i in range(samples + 1):
			var t := float(i) / float(samples)
			var norm := clampf((values[i] - lo) / vspan, 0.0, 1.0)
			points.append(Vector2(
				rect.position.x + t * rect.size.x,
				rect.end.y - norm * rect.size.y))
		if points.size() > 1:
			draw_polyline(points, Kit.FOCUS_BRIGHT, 1.5, true)


## One card: name, mini curve, select target and overflow button. It carries
## only presentation and its real graph id; the panel owns the menu and the
## editor owns the document calls.
class GraphCard extends PanelContainer:
	signal selected(id: String)
	signal overflow_requested(id: String, anchor: Control)

	const SpeedCurveScript = preload("res://src/core/speed_curve.gd")

	var _id := ""
	var _record: Dictionary = {}
	var _name_label: Label
	var _select: Button
	var _overflow: Button
	var _mini: Control
	var _built := false
	var _drag_available := false
	var _picker_mode := false

	func _ready() -> void:
		_ensure_built()
		_refresh()

	func _ensure_built() -> void:
		if _built:
			return
		_built = true
		add_theme_stylebox_override("panel", Kit.panel_style(Kit.SURFACE_2))
		var margin := MarginContainer.new()
		margin.add_theme_constant_override("margin_left", 10)
		margin.add_theme_constant_override("margin_right", 6)
		margin.add_theme_constant_override("margin_top", 4)
		margin.add_theme_constant_override("margin_bottom", 8)
		add_child(margin)

		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", 2)
		margin.add_child(column)

		var header := HBoxContainer.new()
		header.add_theme_constant_override("separation", 4)
		column.add_child(header)

		_name_label = Kit.label("", Kit.TYPE_BODY, Kit.TEXT, 500)
		_name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_name_label.clip_text = true
		header.add_child(_name_label)

		_overflow = Kit.icon_button("ellipsis-vertical", "Graph actions", 44, 18)
		_overflow.name = "Overflow"
		_overflow.pressed.connect(func() -> void:
			overflow_requested.emit(_id, _overflow)
		)
		header.add_child(_overflow)

		_mini = MiniCurve.new()
		_mini.custom_minimum_size = Vector2(0, 36)
		_mini.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_mini.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_child(_mini)

		_select = Kit.text_button("Edit", "", false, true)
		_select.name = "Select"
		_select.custom_minimum_size.y = ROW_HEIGHT
		_select.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_select.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_select.pressed.connect(func() -> void: selected.emit(_id))
		column.add_child(_select)

	func setup(record: Dictionary) -> void:
		_record = record.duplicate(true)
		_id = str(record.get("id", ""))
		_ensure_built()
		_refresh()

	func _refresh() -> void:
		if not _built:
			return
		_name_label.text = str(_record.get("name", "Curve"))
		_name_label.tooltip_text = _name_label.text
		_select.text = "Apply" if _picker_mode else "Edit"
		if not _select.disabled:
			_select.tooltip_text = ("Apply " if _picker_mode else "Edit ") \
				+ _name_label.text
		if _mini != null:
			_mini.set("record", _record)
			_mini.queue_redraw()

	func graph_id() -> String:
		return _id

	func drag_payload() -> Dictionary:
		return {"type": "kinema_curve_graph", "id": _id}

	## The panel owns the timeline's availability. Muting this one flag removes
	## the drag source without disabling the card's Select target or its menu.
	func set_drag_available(available: bool) -> void:
		_drag_available = available

	func set_picker_mode(enabled: bool) -> void:
		_picker_mode = enabled
		if _overflow != null:
			# Rename/Delete mutate the library; the assign picker is read-only.
			_overflow.visible = not enabled
		if _select != null:
			_select.text = "Apply" if enabled else "Edit"
			if not _select.disabled:
				_select.tooltip_text = ("Apply " if enabled else "Edit ") \
					+ _name_label.text

	func _get_drag_data(_at_position: Vector2) -> Variant:
		if not _drag_available or _picker_mode or _id == "":
			return null
		var viewport := get_viewport()
		if viewport != null and viewport.gui_is_dragging():
			set_drag_preview(_make_drag_preview())
		return drag_payload()

	func _make_drag_preview() -> Control:
		var preview := PanelContainer.new()
		preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
		preview.custom_minimum_size = Vector2(180, 72)
		preview.add_theme_stylebox_override("panel", Kit.panel_style(Kit.SURFACE_2))
		var margin := MarginContainer.new()
		margin.add_theme_constant_override("margin_left", 8)
		margin.add_theme_constant_override("margin_right", 8)
		margin.add_theme_constant_override("margin_top", 4)
		margin.add_theme_constant_override("margin_bottom", 4)
		preview.add_child(margin)
		var column := VBoxContainer.new()
		column.add_theme_constant_override("separation", 2)
		margin.add_child(column)
		var label := Kit.label(str(_record.get("name", "Curve")),
			Kit.TYPE_CAPTION, Kit.TEXT, 500)
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		column.add_child(label)
		var mini := MiniCurve.new()
		mini.custom_minimum_size = Vector2(0, 36)
		mini.mouse_filter = Control.MOUSE_FILTER_IGNORE
		mini.record = _record
		column.add_child(mini)
		return preview

	func set_apply_enabled(enabled: bool, reason := "") -> void:
		_select.disabled = not enabled
		_select.tooltip_text = reason if (not enabled and reason != "") \
			else ("Apply " if _picker_mode else "Edit ") + _name_label.text


	## The library Edit target follows the resolver's real reason. Both the
	## disabled state and the tooltip come from the editor, never from a guess.
	func set_edit_enabled(enabled: bool, reason := "") -> void:
		_select.disabled = not enabled
		if not enabled and reason != "":
			_select.tooltip_text = reason
		else:
			_select.tooltip_text = ("Apply " if _picker_mode else "Edit ") + _name_label.text


	func edit_button() -> Button:
		return _select

	func set_selected(value: bool) -> void:
		add_theme_stylebox_override("panel",
			Kit.panel_style(Kit.SURFACE_ACTIVE if value else Kit.SURFACE_2))
		_select.add_theme_color_override("font_color",
			Kit.TEXT if value else Kit.TEXT_MUTED)

	## The existing transparent select target is the apply target in picker
	## mode. It keeps its 44 dp height and its stable node identity.
	func apply_button() -> Button:
		return _select

	func select_button() -> Button:
		return _select

	func overflow_button() -> Button:
		return _overflow


func _ready() -> void:
	_ensure_built()
	_bind()
	_apply_expanded(bool(Prefs.get_value("ui.graph_library_expanded", true)))


func _ensure_built() -> void:
	if get_node_or_null("Column") != null:
		_column = get_node_or_null("%Column") as VBoxContainer
		_ensure_edit_bar()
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

	_title = Kit.section_label("Saved graphs")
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

	_ensure_edit_bar()

	_body = Kit.make_scroll("vertical")
	_body.name = "Body"
	_body.unique_name_in_owner = true
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_column.add_child(_body)

	_list = VBoxContainer.new()
	_list.name = "List"
	_list.unique_name_in_owner = true
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 6)
	_body.add_child(_list)

	_empty = VBoxContainer.new()
	_empty.name = "Empty"
	_empty.unique_name_in_owner = true
	_empty.visible = false
	_empty.add_theme_constant_override("separation", 4)
	_body.add_child(_empty)
	_empty_title = Kit.label(EMPTY_TITLE, Kit.TYPE_BODY, Kit.TEXT_MUTED, 500)
	_empty_title.name = "EmptyTitle"
	_empty_title.unique_name_in_owner = true
	_empty.add_child(_empty_title)
	_empty_sub = Kit.label(EMPTY_SUB_LIBRARY, Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	_empty_sub.name = "EmptySub"
	_empty_sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_empty.add_child(_empty_sub)


## The editing actions are authored in `saved_graphs_panel.tscn`. A panel built
## by `Script.new()` without that scene still gets the same Update/Save As
## contract here; the shipped editor always uses the authored bar.
func _ensure_edit_bar() -> void:
	if _edit_bar == null:
		_edit_bar = get_node_or_null("%EditBar") as HBoxContainer
	if _edit_bar == null and _column != null:
		_edit_bar = _column.find_child("EditBar", false, false) as HBoxContainer
	if _edit_bar != null and is_instance_valid(_edit_bar):
		return
	if _column == null:
		_column = get_node_or_null("%Column") as VBoxContainer
	if _column == null:
		return
	_edit_bar = HBoxContainer.new()
	_edit_bar.name = "EditBar"
	_edit_bar.unique_name_in_owner = true
	_edit_bar.visible = false
	_edit_bar.custom_minimum_size.y = ROW_HEIGHT
	_edit_bar.add_theme_constant_override("separation", 4)
	_column.add_child(_edit_bar)
	if _column.get_child_count() > 1:
		_column.move_child(_edit_bar, 1)
	_update_button = Kit.text_button("Update", "check", false, false)
	_update_button.name = "Update"
	_update_button.unique_name_in_owner = true
	_update_button.custom_minimum_size = Vector2(0, ROW_HEIGHT)
	_update_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_update_button.pressed.connect(_on_update_pressed)
	_edit_bar.add_child(_update_button)
	_save_as_button = Kit.text_button("Save As", "copy", false, false)
	_save_as_button.name = "SaveAs"
	_save_as_button.unique_name_in_owner = true
	_save_as_button.custom_minimum_size = Vector2(0, ROW_HEIGHT)
	_save_as_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_save_as_button.pressed.connect(_on_save_as_pressed)
	_edit_bar.add_child(_save_as_button)


func _on_update_pressed() -> void:
	update_requested.emit()


func _on_save_as_pressed() -> void:
	save_as_requested.emit()


func _bind() -> void:
	if _bound:
		return
	_bound = true
	_column = get_node_or_null("%Column") as VBoxContainer
	_header = get_node_or_null("%Header") as HBoxContainer
	_title = get_node_or_null("%Title") as Label
	_chevron = get_node_or_null("%Chevron") as Button
	_body = get_node_or_null("%Body") as Control
	_list = get_node_or_null("%List") as VBoxContainer
	_empty = get_node_or_null("%Empty") as Control
	_empty_title = get_node_or_null("%EmptyTitle") as Label
	_empty_sub = null
	if _empty != null:
		_empty_sub = _empty.get_node_or_null("EmptySub") as Label
	if _body != null:
		Kit.configure_scroll(_body, "vertical")
	_ensure_edit_bar()
	var edit_bar_node := get_node_or_null("%EditBar") as HBoxContainer
	if edit_bar_node != null:
		_edit_bar = edit_bar_node
	var update_node := get_node_or_null("%Update") as Button
	if update_node != null:
		_update_button = update_node
	var save_as_node := get_node_or_null("%SaveAs") as Button
	if save_as_node != null:
		_save_as_button = save_as_node
	for pair in [[_update_button, "check"], [_save_as_button, "copy"]]:
		var button: Button = pair[0]
		if button != null and button.icon == null:
			button.icon = Kit.icon_texture(str(pair[1]))
			button.add_theme_constant_override("icon_max_width", 15)
	if _update_button != null \
			and not _update_button.pressed.is_connected(_on_update_pressed):
		_update_button.pressed.connect(_on_update_pressed)
	if _save_as_button != null \
			and not _save_as_button.pressed.is_connected(_on_save_as_pressed):
		_save_as_button.pressed.connect(_on_save_as_pressed)
	if _chevron != null:
		Kit.style_icon_button(_chevron, "chevron-up", 44, 18)
		if not _chevron.pressed.is_connected(_on_chevron_pressed):
			_chevron.pressed.connect(_on_chevron_pressed)
	if _header != null and not _header.gui_input.is_connected(_on_header_input):
		_header.gui_input.connect(_on_header_input)
	_ensure_menu()
	_apply_expanded(_expanded)


func setup(document: Node3D) -> void:
	doc = document
	if doc != null:
		if not doc.graph_library_changed.is_connected(_refresh):
			doc.graph_library_changed.connect(_refresh)
		if not doc.scene_changed.is_connected(_refresh):
			doc.scene_changed.connect(_refresh)
	_refresh()


func _ensure_menu() -> Control:
	if _menu != null:
		return _menu
	var menu = MenuPanelScript.new()
	menu.name = "OverflowMenu"
	menu.row_selected.connect(_on_menu_row)
	add_child(menu)
	_menu = menu
	return _menu


func _refresh() -> void:
	if _list == null:
		return
	for raw in _cards.values():
		var card: Node = raw
		if is_instance_valid(card):
			_list.remove_child(card)
			card.queue_free()
	_cards.clear()
	if doc != null and doc.animation_system != null:
		for record in doc.animation_system.graphs():
			if not record is Dictionary:
				continue
			var data: Dictionary = record
			var graph_id := str(data.get("id", ""))
			if graph_id == "":
				continue
			var card := GraphCard.new()
			card.setup(data)
			card.selected.connect(_on_card_selected)
			card.overflow_requested.connect(_on_card_overflow)
			_list.add_child(card)
			_apply_card_state(card)
			_cards[graph_id] = card
	if _empty != null:
		_empty.visible = _cards.is_empty()
	_sync_selection()
	_sync_editing_chrome()


func _sync_editing_chrome() -> void:
	if _editing_id != "" and doc != null and doc.animation_system != null \
			and doc.animation_system.graph(_editing_id).is_empty():
		_editing_id = ""
		_editing_name = ""
	var editing := _editing_id != "" and not _picker_mode
	if _title != null:
		_title.text = "Editing " + _editing_name if editing else "SAVED GRAPHS"
	if _edit_bar != null:
		_edit_bar.visible = editing and _expanded


func set_editing(graph_id: String, name: String) -> void:
	_editing_id = graph_id
	_editing_name = name
	_selected_id = graph_id
	_sync_selection()
	_sync_editing_chrome()


func clear_editing() -> void:
	_editing_id = ""
	_editing_name = ""
	_sync_editing_chrome()


func editing_graph_id() -> String:
	return _editing_id


func title_text() -> String:
	return _title.text if _title != null else ""


func edit_bar_visible() -> bool:
	return _edit_bar != null and _edit_bar.visible


func update_button() -> Button:
	return _update_button


func save_as_button() -> Button:
	return _save_as_button


## Update and Save As share the resolver's real reason. A generated family is
## refused before the Document is touched.
func set_update_enabled(enabled: bool, reason := "") -> void:
	if _update_button != null:
		_update_button.disabled = not enabled
		_update_button.tooltip_text = reason if (not enabled and reason != "") else "Update the edited graph"
	if _save_as_button != null:
		_save_as_button.disabled = not enabled
		_save_as_button.tooltip_text = reason if (not enabled and reason != "") else "Save As a new graph"


## Every library card shares the same resolver target, so one call keeps the
## whole list honest when the object, channel or playhead changes.
func set_edit_available(enabled: bool, reason := "") -> void:
	_edit_available = enabled
	_edit_reason = reason
	for raw in _cards.values():
		var card = raw
		if card != null and is_instance_valid(card):
			card.call("set_edit_enabled", enabled, reason)


func card_count() -> int:
	return _cards.size()


func card(graph_id: String) -> Control:
	return _cards.get(graph_id, null)


## Drag is the only thing timeline availability mutes. Select and the
## Rename/Delete overflow stay live so the library is usable with no span.
func set_drop_available(available: bool, reason: String) -> void:
	if _drop_available == available and _drop_reason == reason:
		return
	_drop_available = available
	_drop_reason = reason
	for raw in _cards.values():
		var card = raw
		if card != null and is_instance_valid(card):
			_apply_card_state(card)


func drop_available() -> bool:
	return _drop_available


## The picker is a read-only assign view: no panel header, no drag, no
## Rename/Delete. It lists every real card and starts them disabled until the
## editor forwards the captured target. The empty state names the real path.
func set_picker_mode(enabled: bool) -> void:
	_picker_mode = enabled
	if enabled:
		_apply_enabled = false
		_apply_reason = ""
	if _header != null:
		_header.visible = not enabled
	if _body != null:
		_body.visible = true if enabled else _expanded
	set_empty_text(EMPTY_TITLE, EMPTY_SUB_PICKER if enabled else EMPTY_SUB_LIBRARY)
	for raw in _cards.values():
		var card = raw
		if card != null and is_instance_valid(card):
			_apply_card_state(card)
	_sync_editing_chrome()


func is_picker_mode() -> bool:
	return _picker_mode


## The editor forwards one captured-target decision to every real card. The
## library view stays selectable and never reads this picker-only state.
func set_apply_enabled(enabled: bool, reason := "") -> void:
	_apply_enabled = enabled
	_apply_reason = reason
	for raw in _cards.values():
		var card = raw
		if card != null and is_instance_valid(card):
			card.call("set_apply_enabled", enabled, reason)


func _apply_card_state(card: Control) -> void:
	card.call("set_picker_mode", _picker_mode)
	card.call("set_drag_available", _drop_available and not _picker_mode)
	if _picker_mode:
		card.call("set_apply_enabled", _apply_enabled, _apply_reason)
	else:
		card.call("set_edit_enabled", _edit_available, _edit_reason)


func menu() -> Control:
	return _ensure_menu()


func empty_visible() -> bool:
	return _empty != null and _empty.visible


func empty_text() -> String:
	return _empty_title.text if _empty_title != null else ""


func empty_sub_text() -> String:
	return _empty_sub.text if _empty_sub != null else ""


func set_empty_text(title: String, sub: String) -> void:
	if _empty_title != null:
		_empty_title.text = title
	if _empty_sub != null:
		_empty_sub.text = sub


func expanded() -> bool:
	return _expanded


func set_expanded(value: bool) -> void:
	_apply_expanded(value)
	Prefs.set_value("ui.graph_library_expanded", value)


func set_selected(graph_id: String) -> void:
	_selected_id = graph_id
	_sync_selection()


func selected_graph_id() -> String:
	return _selected_id


func _apply_expanded(value: bool) -> void:
	_expanded = value
	if _body != null:
		_body.visible = true if _picker_mode else value
	if _chevron != null:
		_chevron.icon = Kit.icon_texture("chevron-up" if value else "chevron-down")
		_chevron.tooltip_text = "Collapse saved graphs" if value else "Expand saved graphs"
	_sync_editing_chrome()


func _sync_selection() -> void:
	for raw in _cards.values():
		var card = raw
		if card != null and is_instance_valid(card):
			card.set_selected(card.graph_id() == _selected_id)


func _on_card_selected(graph_id: String) -> void:
	_selected_id = graph_id
	_sync_selection()
	graph_selected.emit(graph_id)


func _on_card_overflow(graph_id: String, anchor: Control) -> void:
	_menu_graph_id = graph_id
	var menu := _ensure_menu()
	menu.open_menu(anchor, "Graph", "Saved curve", false)
	menu.add_row("rename", "Rename", "pencil", "Rename this graph", false)
	var delete_row: Button = menu.add_row("delete", "Delete", "trash-2",
		"Delete this graph", false)
	# MenuPanel paints its label through a child Label, so the danger tone has
	# to reach that label, not the row's Button font overrides.
	for node in delete_row.find_children("*", "Label", true, false):
		(node as Label).add_theme_color_override("font_color", Kit.DANGER)


func _on_menu_row(id: String) -> void:
	var graph_id := _menu_graph_id
	if graph_id == "":
		return
	if id == "rename":
		rename_requested.emit(graph_id)
	elif id == "delete":
		delete_requested.emit(graph_id)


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
