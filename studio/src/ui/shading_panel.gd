extends VBoxContainer
## Material Editor coordinator: owns the material library, material editor,
## selection, target picking and assignment path.
##
## The authored scene (`shading_panel.tscn`) supplies the Body, LibraryPanel,
## EditorPanel and AssignBar; direct instantiation (`Script.new()`) builds the
## exact same node shape in `_ensure_built()` so standalone tests keep working.

signal changed
signal delete_requested(material_id: String)
signal color_requested(property: String, current: Color, material_id: String)
signal target_picked(object_id: String, part_path: String, surface: int)
signal library_expanded_changed(expanded: bool)
signal import_material_requested
signal export_material_requested(material_id: String)

const MaterialSheetScript = preload("res://src/ui/material_sheet.gd")
const MaterialEditorSheetScript = preload("res://src/ui/material_editor_sheet.gd")
const MenuPanelScript = preload("res://src/ui/components/menu_panel.gd")

const ASSIGN_REASON := "Select an object to assign this material."
const ASSIGN_MATERIAL_REASON := "Select a material to assign."
const PREF_LIBRARY_EXPANDED := "ui.material_library_expanded"
const HEADER_HEIGHT := 44.0
const ASSIGN_BAR_HEIGHT := 56.0
const PART_SEP := "\u001f"

var _doc = null
var _built := false
var _bound := false
var _body: HBoxContainer
var _library_panel: PanelContainer
var _library_header: HBoxContainer
var _library_title: Label
var _library_chevron: Button
var _library_scroll: ScrollContainer
var _editor_panel: PanelContainer
var _editor_title: Label
var _editor_scroll: ScrollContainer
var _assign_bar: PanelContainer
var _target_label: Label
var _pick_button: Button
var _assign_button: Button
var _target_menu: Control
var _library: Control
var _editor: Control
var _target: Dictionary = {}
var _library_expanded := true
var _in_overlay := false


func _ready() -> void:
	_ensure_built()
	_bind()
	_apply_library_expanded(bool(Prefs.get_value(PREF_LIBRARY_EXPANDED, true)))
	_sync_assign_bar()


func _ensure_built() -> void:
	if _built:
		return
	_built = true
	if get_node_or_null("Body") != null:
		return
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 1)

	_body = HBoxContainer.new()
	_body.name = "Body"
	_body.unique_name_in_owner = true
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 1)
	add_child(_body)

	_library_panel = PanelContainer.new()
	_library_panel.name = "LibraryPanel"
	_library_panel.unique_name_in_owner = true
	_library_panel.custom_minimum_size = Vector2(300.0, 0.0)
	_library_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_child(_library_panel)

	var lib_col := VBoxContainer.new()
	lib_col.name = "Column"
	lib_col.add_theme_constant_override("separation", 0)
	_library_panel.add_child(lib_col)

	_library_header = HBoxContainer.new()
	_library_header.name = "Header"
	_library_header.custom_minimum_size.y = HEADER_HEIGHT
	_library_header.add_theme_constant_override("separation", 6)
	lib_col.add_child(_library_header)

	_library_title = Kit.section_label("Materials")
	_library_title.name = "Title"
	_library_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_library_header.add_child(_library_title)

	var spacer := Control.new()
	spacer.name = "Spacer"
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_library_header.add_child(spacer)

	_library_chevron = Button.new()
	_library_chevron.name = "Chevron"
	_library_header.add_child(_library_chevron)

	_library_scroll = Kit.make_scroll("vertical")
	_library_scroll.name = "LibraryScroll"
	_library_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_library_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lib_col.add_child(_library_scroll)

	_editor_panel = PanelContainer.new()
	_editor_panel.name = "EditorPanel"
	_editor_panel.unique_name_in_owner = true
	_editor_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_editor_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_child(_editor_panel)

	var ed_col := VBoxContainer.new()
	ed_col.name = "Column"
	ed_col.add_theme_constant_override("separation", 0)
	_editor_panel.add_child(ed_col)

	var ed_header := HBoxContainer.new()
	ed_header.name = "EditorHeader"
	ed_header.custom_minimum_size.y = HEADER_HEIGHT
	ed_header.add_theme_constant_override("separation", 6)
	ed_col.add_child(ed_header)

	_editor_title = Kit.section_label("Material")
	_editor_title.name = "EditorTitle"
	_editor_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	ed_header.add_child(_editor_title)

	_editor_scroll = Kit.make_scroll("vertical")
	_editor_scroll.name = "EditorScroll"
	_editor_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_editor_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	ed_col.add_child(_editor_scroll)

	_assign_bar = PanelContainer.new()
	_assign_bar.name = "AssignBar"
	_assign_bar.unique_name_in_owner = true
	_assign_bar.custom_minimum_size = Vector2(0.0, ASSIGN_BAR_HEIGHT)
	_assign_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_assign_bar)

	var row := HBoxContainer.new()
	row.name = "Row"
	row.add_theme_constant_override("separation", 8)
	_assign_bar.add_child(row)

	_target_label = Kit.label("Target: None", Kit.TYPE_BODY, Kit.TEXT_DIM)
	_target_label.name = "TargetLabel"
	_target_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_target_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_target_label.clip_text = true
	_target_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(_target_label)

	_pick_button = Kit.text_button("Pick", "", false, true)
	_pick_button.name = "PickButton"
	_pick_button.custom_minimum_size = Vector2(72.0, 44.0)
	_pick_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_pick_button.tooltip_text = "Choose target object or part"
	row.add_child(_pick_button)

	_assign_button = Kit.text_button("Assign", "", true, false)
	_assign_button.name = "AssignButton"
	_assign_button.custom_minimum_size = Vector2(96.0, 44.0)
	_assign_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_assign_button.tooltip_text = ASSIGN_REASON
	row.add_child(_assign_button)


func _bind() -> void:
	if _bound:
		return
	_bound = true
	var body := get_node_or_null("%Body") as HBoxContainer
	if body != null:
		_body = body
	var library_panel := get_node_or_null("%LibraryPanel") as PanelContainer
	if library_panel != null:
		_library_panel = library_panel
	var editor_panel := get_node_or_null("%EditorPanel") as PanelContainer
	if editor_panel != null:
		_editor_panel = editor_panel
	var assign_bar_node := get_node_or_null("%AssignBar") as PanelContainer
	if assign_bar_node != null:
		_assign_bar = assign_bar_node

	if _library_panel != null:
		_library_panel.add_theme_stylebox_override("panel",
			Kit.style_with_margins(Kit.SURFACE, 0, Color(0, 0, 0, 0), 0, Vector4(8, 0, 4, 0)))
		_library_header = _library_panel.find_child("Header", true, false) as HBoxContainer
		_library_title = _library_panel.find_child("Title", true, false) as Label
		_library_chevron = _library_panel.find_child("Chevron", true, false) as Button
		_library_scroll = _library_panel.find_child("LibraryScroll", true, false) as ScrollContainer
		if _library_title != null:
			_library_title.add_theme_font_override("font", Kit.font_mono)
			_library_title.add_theme_font_size_override("font_size", Kit.TYPE_CAPTION)
			_library_title.add_theme_color_override("font_color", Kit.TEXT_DIM)
		if _library_chevron != null:
			Kit.style_icon_button(_library_chevron, "chevron-up", 44, 18)
			if not _library_chevron.pressed.is_connected(_on_library_chevron_pressed):
				_library_chevron.pressed.connect(_on_library_chevron_pressed)
		if _library_header != null and not _library_header.gui_input.is_connected(_on_library_header_input):
			_library_header.gui_input.connect(_on_library_header_input)
		if _library_scroll != null:
			Kit.configure_scroll(_library_scroll, "vertical")

	if _editor_panel != null:
		_editor_panel.add_theme_stylebox_override("panel",
			Kit.style_with_margins(Kit.SURFACE, 0, Color(0, 0, 0, 0), 0, Vector4(8, 0, 4, 0)))
		_editor_title = _editor_panel.find_child("EditorTitle", true, false) as Label
		_editor_scroll = _editor_panel.find_child("EditorScroll", true, false) as ScrollContainer
		if _editor_title != null:
			_editor_title.add_theme_font_override("font", Kit.font_mono)
			_editor_title.add_theme_font_size_override("font_size", Kit.TYPE_CAPTION)
			_editor_title.add_theme_color_override("font_color", Kit.TEXT_DIM)
		if _editor_scroll != null:
			Kit.configure_scroll(_editor_scroll, "vertical")

	if _assign_bar != null:
		_assign_bar.custom_minimum_size.y = ASSIGN_BAR_HEIGHT
		_assign_bar.add_theme_stylebox_override("panel",
			Kit.style_with_margins(Kit.SURFACE_2, 0, Color(0, 0, 0, 0), 0, Vector4(12, 6, 12, 6)))
		_target_label = _assign_bar.find_child("TargetLabel", true, false) as Label
		_pick_button = _assign_bar.find_child("PickButton", true, false) as Button
		_assign_button = _assign_bar.find_child("AssignButton", true, false) as Button
		if _target_label != null:
			_target_label.add_theme_font_override("font", Kit.font_regular)
			_target_label.add_theme_font_size_override("font_size", Kit.TYPE_BODY)
		if _pick_button != null:
			_pick_button.focus_mode = Control.FOCUS_NONE
			_pick_button.custom_minimum_size = Vector2(72.0, 44.0)
			if not _pick_button.pressed.is_connected(open_target_picker):
				_pick_button.pressed.connect(open_target_picker)
		if _assign_button != null:
			_assign_button.focus_mode = Control.FOCUS_NONE
			_assign_button.custom_minimum_size = Vector2(96.0, 44.0)
			if not _assign_button.pressed.is_connected(_on_assign_button_pressed):
				_assign_button.pressed.connect(_on_assign_button_pressed)

	_ensure_target_menu()


func _ensure_target_menu() -> Control:
	if _target_menu != null and is_instance_valid(_target_menu):
		return _target_menu
	var menu := MenuPanelScript.new()
	menu.name = "TargetPickerMenu"
	if not menu.row_selected.is_connected(_on_target_menu_row):
		menu.row_selected.connect(_on_target_menu_row)
	add_child(menu)
	_target_menu = menu
	return _target_menu


func setup(doc) -> void:
	_ensure_built()
	_bind()
	_doc = doc
	if _doc != null:
		if _doc.has_signal("scene_changed") \
				and not _doc.scene_changed.is_connected(_on_document_changed):
			_doc.scene_changed.connect(_on_document_changed)
		if _doc.has_signal("object_changed") \
				and not _doc.object_changed.is_connected(_on_document_object_changed):
			_doc.object_changed.connect(_on_document_object_changed)
	if _library == null:
		_library = MaterialSheetScript.new()
		_library.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_library.setup(doc, _target)
		_library.changed.connect(_on_library_changed)
		_library.assigned.connect(_on_library_assigned)
		_library.delete_requested.connect(_on_child_delete_requested)
		if _library.has_signal("import_material_requested"):
			_library.connect("import_material_requested", func() -> void: import_material_requested.emit())
		if _library.has_signal("export_material_requested"):
			_library.connect("export_material_requested", func(mid: String) -> void: export_material_requested.emit(mid))
		if _library_scroll != null:
			_library_scroll.add_child(_library)
	else:
		_library.setup(doc, _target)
	if _editor == null:
		_editor = MaterialEditorSheetScript.new()
		_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_editor.setup(doc)
		_editor.delete_requested.connect(_on_child_delete_requested)
		_editor.color_requested.connect(_on_editor_color_requested)
		_editor.changed.connect(_on_editor_changed)
		if _editor_scroll != null:
			_editor_scroll.add_child(_editor)
	else:
		_editor.setup(doc)
	refresh()


func set_target(object_id: String, part_path := "", surface := -1) -> void:
	_target = {"object_id": object_id, "part_path": part_path, "surface": surface}
	_ensure_built()
	_bind()
	if _library != null:
		_library.set_target(_target)
	if _editor != null:
		_editor.set_target(_target)
	if _library != null and _editor != null:
		var assigned := _assigned_material()
		if assigned != "":
			select_material(assigned)
		else:
			_editor.open("")
			if object_id != "":
				_library.refresh()
	_sync_assign_bar()


func target() -> Dictionary:
	return _target.duplicate(true)


func select_material(material_id: String) -> void:
	if _library == null or _editor == null:
		return
	_library.select(material_id)
	_editor.set_target(_target)
	_editor.open(material_id)
	_sync_assign_bar()


func material_sheet() -> Control:
	_ensure_built()
	_bind()
	return _library


func material_editor() -> Control:
	_ensure_built()
	_bind()
	return _editor


func assign_button() -> Button:
	_ensure_built()
	_bind()
	if _assign_button != null:
		return _assign_button
	if _library == null:
		return null
	var selected := str(_library.selected_id())
	if selected == "":
		return null
	return _library.assign_button(selected)


func pick_button() -> Button:
	_ensure_built()
	_bind()
	return _pick_button


func assign_bar() -> Control:
	_ensure_built()
	_bind()
	return _assign_bar


func target_label() -> Label:
	_ensure_built()
	_bind()
	return _target_label


func target_picker_menu() -> Control:
	_ensure_built()
	_bind()
	return _ensure_target_menu()


func body() -> HBoxContainer:
	_ensure_built()
	_bind()
	return _body


func library_panel() -> PanelContainer:
	_ensure_built()
	_bind()
	return _library_panel


func editor_panel() -> PanelContainer:
	_ensure_built()
	_bind()
	return _editor_panel


func library_expanded() -> bool:
	return _library_expanded


func set_library_expanded(value: bool, persist := true) -> void:
	_apply_library_expanded(value)
	if persist:
		Prefs.set_value(PREF_LIBRARY_EXPANDED, value)
	library_expanded_changed.emit(value)


func apply_library_layout() -> void:
	_in_overlay = false
	if _library_header != null:
		_library_header.visible = true
	_apply_library_expanded(_library_expanded)


func prepare_overlay() -> void:
	_in_overlay = true
	if _library_header != null:
		_library_header.visible = false
	if _library_scroll != null:
		_library_scroll.visible = true
	if _library_panel != null:
		_library_panel.custom_minimum_size = Vector2.ZERO
		_library_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL


func selected_material_id() -> String:
	return "" if _library == null else str(_library.selected_id())


func assign_selected() -> bool:
	if _library == null or _doc == null or _doc.material_system == null:
		_sync_assign_bar()
		return false
	var material_id := str(_library.selected_id())
	var object_id := str(_target.get("object_id", ""))
	if object_id == "" or material_id == "":
		_sync_assign_bar()
		var row_button: Button = _library.assign_button(material_id) if material_id != "" else null
		if row_button != null:
			row_button.disabled = true
			row_button.tooltip_text = ASSIGN_REASON
		return false
	_library.assign_material(material_id)
	var resolved: String = _doc.material_system.resolve_assignment(
		object_id, str(_target.get("part_path", "")), int(_target.get("surface", -1)))
	_sync_assign_bar()
	return resolved == material_id


func refresh() -> void:
	_ensure_built()
	_bind()
	if _library != null:
		_library.set_target(_target)
		_library.refresh()
	if _editor != null:
		_editor.set_target(_target)
		var material_id := str(_library.selected_id()) if _library != null else ""
		_editor.open(material_id)
	_sync_assign_bar()


func new_material() -> String:
	_ensure_built()
	_bind()
	if _library == null:
		return ""
	var material_id: String = _library.new_material()
	if material_id != "":
		select_material(material_id)
	_sync_assign_bar()
	return material_id


func open_target_picker() -> void:
	_ensure_built()
	_bind()
	var menu := _ensure_target_menu()
	if menu == null:
		return
	menu.open_menu(_pick_button, "Target", "Object or part", false)
	var current_obj := str(_target.get("object_id", ""))
	var current_part := str(_target.get("part_path", ""))
	if _doc != null:
		for raw in _doc.objects:
			if not raw is Dictionary:
				continue
			var obj: Dictionary = raw
			var kind := str(obj.get("kind", "mesh"))
			if kind != "mesh" and kind != "import":
				continue
			var object_id := str(obj.get("id", ""))
			if object_id == "":
				continue
			var object_name := str(obj.get("name", object_id))
			var icon := "package-open" if kind == "import" else "box"
			var checked := current_obj == object_id and current_part == ""
			menu.add_row(object_id, object_name, icon, "", checked, true, "", 44.0)
			if kind == "import" and _doc.has_method("import_parts"):
				for part_raw in _doc.import_parts(object_id):
					if not part_raw is Dictionary:
						continue
					var part: Dictionary = part_raw
					var part_path := str(part.get("path", ""))
					if part_path == "":
						continue
					if _doc.material_system == null or not _doc.material_system.can_assign_part(object_id, part_path):
						continue
					var part_name := str(part.get("name", part_path.get_file()))
					var part_checked := current_obj == object_id and current_part == part_path
					menu.add_row(
						object_id + PART_SEP + part_path,
						"  · " + part_name,
						"component",
						object_name,
						part_checked,
						true,
						"",
						44.0
					)
	menu.set_empty_text("No mesh objects in this scene." if menu.row_count() == 0 else "")


func _on_target_menu_row(row_id: String) -> void:
	var parts := row_id.split(PART_SEP, false, 1)
	var object_id := parts[0] if parts.size() > 0 else ""
	var part_path := parts[1] if parts.size() > 1 else ""
	set_target(object_id, part_path, -1)
	target_picked.emit(object_id, part_path, -1)


func _on_assign_button_pressed() -> void:
	if assign_selected():
		changed.emit()


func _apply_library_expanded(value: bool) -> void:
	_library_expanded = value
	if _in_overlay:
		if _library_header != null:
			_library_header.visible = false
		if _library_scroll != null:
			_library_scroll.visible = true
		return
	if _library_header != null:
		_library_header.visible = true
	if _library_scroll != null:
		_library_scroll.visible = value
	if _library_panel != null:
		_library_panel.custom_minimum_size.y = HEADER_HEIGHT if not value else 0.0
		_library_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL if value else Control.SIZE_SHRINK_BEGIN
	if _library_chevron != null:
		_library_chevron.icon = Kit.icon_texture("chevron-up" if value else "chevron-down")
		_library_chevron.tooltip_text = "Collapse materials" if value else "Expand materials"


func _on_library_chevron_pressed() -> void:
	if _in_overlay:
		return
	set_library_expanded(not _library_expanded, true)


func _on_library_header_input(event: InputEvent) -> void:
	if _in_overlay:
		return
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.pressed and mouse.button_index == MOUSE_BUTTON_LEFT and mouse.double_click:
			set_library_expanded(not _library_expanded, true)
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed and touch.double_tap:
			set_library_expanded(not _library_expanded, true)


func _sync_assign_bar() -> void:
	if _assign_bar == null:
		return
	var object_id := str(_target.get("object_id", ""))
	var part_path := str(_target.get("part_path", ""))
	var surface := int(_target.get("surface", -1))
	var valid_target := false
	var target_desc := ""
	if object_id != "" and _doc != null:
		var obj: Dictionary = _doc.get_object(object_id)
		if not obj.is_empty():
			valid_target = true
			target_desc = str(obj.get("name", object_id))
			if part_path != "":
				target_desc += " · " + part_path.get_file()
			if surface >= 0:
				target_desc += " · Surface %d" % surface
	if _target_label != null:
		if valid_target:
			_target_label.text = "Target: " + target_desc
			_target_label.add_theme_color_override("font_color", Kit.TEXT)
		else:
			_target_label.text = "Target: None"
			_target_label.add_theme_color_override("font_color", Kit.TEXT_DIM)
	if _assign_button != null:
		var mat_id := selected_material_id()
		if not valid_target:
			_assign_button.disabled = true
			_assign_button.tooltip_text = ASSIGN_REASON
		elif mat_id == "":
			_assign_button.disabled = true
			_assign_button.tooltip_text = ASSIGN_MATERIAL_REASON
		else:
			_assign_button.disabled = false
			_assign_button.tooltip_text = "Assign material to " + target_desc


func _assigned_material() -> String:
	if _doc == null or _doc.material_system == null:
		return ""
	var object_id := str(_target.get("object_id", ""))
	if object_id == "":
		return ""
	return _doc.material_system.resolve_assignment(
		object_id, str(_target.get("part_path", "")), int(_target.get("surface", -1)))


func _on_document_changed() -> void:
	_sync_assign_bar()


func _on_document_object_changed(_id: String) -> void:
	_sync_assign_bar()


func _on_library_changed(material_id: String) -> void:
	select_material(material_id)
	changed.emit()


func _on_library_assigned(_material_id: String) -> void:
	_sync_assign_bar()
	changed.emit()


func _on_child_delete_requested(material_id: String) -> void:
	delete_requested.emit(material_id)


func _on_editor_color_requested(property: String, current: Color) -> void:
	var id := str(_editor.material_id()) if _editor != null else ""
	color_requested.emit(property, current, id)


func _on_editor_changed(_material_id: String) -> void:
	if _library != null:
		_library.refresh()
	if _editor != null:
		_editor.set_target(_target)
	_sync_assign_bar()
	changed.emit()
