extends VBoxContainer
## Render workspace panel: embeds the existing media export sheet and adds a
## GLB scene export tab. The panel never opens a modal; the host workspace
## header carries the title and the current output badge.

signal export_requested(options: Dictionary)
signal close_requested
signal tab_changed(tab: String)

const MediaExportSheetScript = preload("res://src/ui/media_export_sheet.gd")
const CompositorPanelScript = preload("res://src/ui/compositor_panel.gd")
const TAB_RENDER := "render"
const TAB_EXPORT := "3d"
const TAB_COMPOSITOR := "comp"
const SELECT_REASON := "Select one object to export."

var _doc = null
var _view = null
var _tab := TAB_RENDER
var _built := false
var _bound := false
var _scene_authored := false
var _tabs: HBoxContainer
var _render_tab: Button
var _export_tab: Button
var _comp_tab: Button
var _render_page: ScrollContainer
var _render_box: VBoxContainer
var _export_page: ScrollContainer
var _comp_page: MarginContainer
var _comp_panel: Control
var _scene_export_title: Label
var _media_sheet: Control
var _scope_label: Label
var _animations_toggle: Button
var _selection_toggle: Button
var _export_button: Button
var _status_label: Label
var _result_label: Label
var _format := "glb"
var _format_glb_btn: Button
var _format_gltf_btn: Button
var _format_tscn_btn: Button
var _exported_with_selection := false
var _result_text := ""
var _opt_section: VBoxContainer
var _opt_preset_btns: Dictionary = {}
var _opt_shadows_btn: Button
var _opt_gi_btn: Button
var _opt_reuse_btn: Button


func _ready() -> void:
	_ensure_built()
	_bind()


func _ensure_built() -> void:
	if _built:
		return
	_built = true
	if get_node_or_null("%Tabs") != null:
		_scene_authored = true
		_bind()
		return
	add_theme_constant_override("separation", 0)
	_tabs = HBoxContainer.new()
	_tabs.name = "Tabs"
	_tabs.unique_name_in_owner = true
	_tabs.add_theme_constant_override("separation", 2)
	_tabs.custom_minimum_size.y = 44
	add_child(_tabs)
	_render_tab = Kit.text_toggle("Render")
	_render_tab.name = "RenderTab"
	_render_tab.unique_name_in_owner = true
	_render_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_render_tab.button_pressed = true
	_tabs.add_child(_render_tab)
	_export_tab = Kit.text_toggle("3D export")
	_export_tab.name = "ExportTab"
	_export_tab.unique_name_in_owner = true
	_export_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tabs.add_child(_export_tab)

	_render_page = _make_page()
	_render_page.name = "RenderPage"
	_render_page.unique_name_in_owner = true
	var render_margin := _make_margin()
	_render_page.add_child(render_margin)
	_render_box = VBoxContainer.new()
	_render_box.name = "RenderBox"
	_render_box.unique_name_in_owner = true
	_render_box.add_theme_constant_override("separation", 8)
	render_margin.add_child(_render_box)
	add_child(_render_page)

	_export_page = _make_page()
	_export_page.name = "ExportPage"
	_export_page.unique_name_in_owner = true
	_export_page.visible = false
	var export_margin := _make_margin()
	_export_page.add_child(export_margin)
	var export_box := VBoxContainer.new()
	export_box.add_theme_constant_override("separation", 10)
	export_margin.add_child(export_box)
	_scene_export_title = Kit.section_label("Scene export")
	_scene_export_title.name = "SceneExportTitle"
	_scene_export_title.unique_name_in_owner = true
	export_box.add_child(_scene_export_title)
	_scope_label = Kit.label("Whole scene", Kit.TYPE_BODY, Kit.TEXT_MUTED)
	_scope_label.name = "ScopeLabel"
	_scope_label.unique_name_in_owner = true
	_scope_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	export_box.add_child(_scope_label)
	_animations_toggle = Kit.text_toggle("Animations")
	_animations_toggle.name = "AnimationsToggle"
	_animations_toggle.unique_name_in_owner = true
	_animations_toggle.button_pressed = true
	_animations_toggle.tooltip_text = "Export the active clip as a real glTF animation."
	export_box.add_child(_animations_toggle)
	_selection_toggle = Kit.text_toggle("Selection only")
	_selection_toggle.name = "SelectionToggle"
	_selection_toggle.unique_name_in_owner = true
	_selection_toggle.tooltip_text = SELECT_REASON
	export_box.add_child(_selection_toggle)
	_export_button = Kit.text_button("Export GLB", "download", true, true)
	_export_button.name = "ExportButton"
	_export_button.unique_name_in_owner = true
	export_box.add_child(_export_button)
	_status_label = Kit.label("", Kit.TYPE_CAPTION, Kit.TEXT_MUTED)
	_status_label.name = "StatusLabel"
	_status_label.unique_name_in_owner = true
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	export_box.add_child(_status_label)
	_result_label = Kit.label("", Kit.TYPE_CAPTION, Kit.TEXT)
	_result_label.name = "ResultLabel"
	_result_label.unique_name_in_owner = true
	_result_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_result_label.visible = false
	export_box.add_child(_result_label)
	add_child(_export_page)


func _bind() -> void:
	if _bound:
		return
	_bound = true
	if _scene_authored:
		_tabs = get_node_or_null("%Tabs") as HBoxContainer
		_render_tab = get_node_or_null("%RenderTab") as Button
		_export_tab = get_node_or_null("%ExportTab") as Button
		_render_page = get_node_or_null("%RenderPage") as ScrollContainer
		_render_box = get_node_or_null("%RenderBox") as VBoxContainer
		_export_page = get_node_or_null("%ExportPage") as ScrollContainer
		_scene_export_title = get_node_or_null("%SceneExportTitle") as Label
		_scope_label = get_node_or_null("%ScopeLabel") as Label
		_animations_toggle = get_node_or_null("%AnimationsToggle") as Button
		_selection_toggle = get_node_or_null("%SelectionToggle") as Button
		_export_button = get_node_or_null("%ExportButton") as Button
		_status_label = get_node_or_null("%StatusLabel") as Label
		_result_label = get_node_or_null("%ResultLabel") as Label
		if _render_page != null:
			Kit.configure_scroll(_render_page, "vertical")
		if _export_page != null:
			Kit.configure_scroll(_export_page, "vertical")
		_apply_authored_styles()

	var group := ButtonGroup.new()
	group.allow_unpress = false
	if _render_tab != null:
		_render_tab.button_group = group
		if not _render_tab.toggled.is_connected(_on_render_tab_toggled):
			_render_tab.toggled.connect(_on_render_tab_toggled)
	if _export_tab != null:
		_export_tab.button_group = group
		if not _export_tab.toggled.is_connected(_on_export_tab_toggled):
			_export_tab.toggled.connect(_on_export_tab_toggled)
	if _selection_toggle != null and not _selection_toggle.toggled.is_connected(_on_selection_toggled):
		_selection_toggle.toggled.connect(_on_selection_toggled)
	if _export_button != null and not _export_button.pressed.is_connected(_on_export_pressed):
		_export_button.pressed.connect(_on_export_pressed)

	if _media_sheet == null and _render_box != null:
		_media_sheet = MediaExportSheetScript.new()
		_media_sheet.name = "MediaExportSheet"
		_render_box.add_child(_media_sheet)
	if _doc != null and _media_sheet != null:
		_media_sheet.setup(_doc, _view)
		refresh()
	_ensure_format_row()
	_ensure_compositor_tab()
	_ensure_render_optimization_section()


func _ensure_compositor_tab() -> void:
	if _tabs == null or _comp_tab != null:
		return
	_comp_tab = Kit.text_toggle("Comp")
	_comp_tab.name = "CompTab"
	_comp_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_comp_tab.tooltip_text = "Video & Image Compositing"
	if _render_tab != null and _render_tab.button_group != null:
		_comp_tab.button_group = _render_tab.button_group
	_comp_tab.toggled.connect(func(on: bool) -> void:
		if on:
			set_active_tab(TAB_COMPOSITOR)
	)
	_tabs.add_child(_comp_tab)

	_comp_page = _make_margin()
	_comp_page.name = "CompPage"
	_comp_page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_comp_page.visible = false
	add_child(_comp_page)

	_comp_panel = CompositorPanelScript.new()
	_comp_panel.name = "CompositorPanel"
	_comp_page.add_child(_comp_panel)
	if _doc != null:
		_comp_panel.call("setup", _doc)


func _ensure_format_row() -> void:
	if _export_button == null or _format_glb_btn != null:
		return
	var parent := _export_button.get_parent()
	if parent == null:
		return
	var row := HBoxContainer.new()
	row.name = "FormatRow"
	row.add_theme_constant_override("separation", 2)
	row.custom_minimum_size.y = 44
	var group := ButtonGroup.new()
	group.allow_unpress = false
	_format_glb_btn = Kit.text_toggle("GLB", "", true)
	_format_glb_btn.custom_minimum_size.x = 44.0
	_format_glb_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_format_glb_btn.button_group = group
	_format_glb_btn.button_pressed = _format == "glb"
	_format_glb_btn.tooltip_text = "Single binary .glb file (recommended for most 3D apps)."
	_format_glb_btn.toggled.connect(func(on: bool) -> void:
		if on:
			set_export_format("glb")
	)
	_format_gltf_btn = Kit.text_toggle("glTF", "", true)
	_format_gltf_btn.custom_minimum_size.x = 44.0
	_format_gltf_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_format_gltf_btn.button_group = group
	_format_gltf_btn.button_pressed = _format == "gltf"
	_format_gltf_btn.tooltip_text = "JSON .gltf + external .bin buffer bundle."
	_format_gltf_btn.toggled.connect(func(on: bool) -> void:
		if on:
			set_export_format("gltf")
	)
	_format_tscn_btn = Kit.text_toggle("TSCN", "", true)
	_format_tscn_btn.custom_minimum_size.x = 44.0
	_format_tscn_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_format_tscn_btn.button_group = group
	_format_tscn_btn.button_pressed = _format == "tscn"
	_format_tscn_btn.tooltip_text = "Godot native .tscn scene (with embedded meshes, materials and animations)."
	_format_tscn_btn.toggled.connect(func(on: bool) -> void:
		if on:
			set_export_format("tscn")
	)
	row.add_child(_format_glb_btn)
	row.add_child(_format_gltf_btn)
	row.add_child(_format_tscn_btn)
	var btn_idx := _export_button.get_index()
	parent.add_child(row)
	parent.move_child(row, btn_idx)
	_sync_format_ui()


func _ensure_render_optimization_section() -> void:
	if _render_box == null or _opt_section != null:
		return
	var sec := VBoxContainer.new()
	sec.name = "RenderOptimizationSection"
	sec.add_theme_constant_override("separation", 6)
	_render_box.add_child(Kit.vsep())
	_render_box.add_child(sec)
	_opt_section = sec
	sec.add_child(Kit.section_label("Render Optimization"))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	sec.add_child(row)
	var group := ButtonGroup.new()
	group.allow_unpress = false
	var current_preset := str(Prefs.get_value("render.opt_preset", "balanced"))
	for pair in [["fast", "Fast"], ["balanced", "Balanced"], ["full", "Full"]]:
		var pid := str(pair[0])
		var btn := Kit.text_toggle(str(pair[1]), "", true)
		btn.custom_minimum_size = Vector2(44.0, 44.0)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.button_group = group
		btn.button_pressed = pid == current_preset
		btn.toggled.connect(func(on: bool) -> void:
			if on:
				Prefs.set_value("render.opt_preset", pid)
				_sync_render_opt_ui()
		)
		row.add_child(btn)
		_opt_preset_btns[pid] = btn

	var toggles := HBoxContainer.new()
	toggles.add_theme_constant_override("separation", 4)
	sec.add_child(toggles)
	_opt_shadows_btn = Kit.text_toggle("Shadows", "", true)
	_opt_shadows_btn.custom_minimum_size = Vector2(44.0, 44.0)
	_opt_shadows_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_opt_shadows_btn.toggled.connect(func(on: bool) -> void:
		Prefs.set_value("render.opt_shadows", on)
	)
	toggles.add_child(_opt_shadows_btn)

	_opt_gi_btn = Kit.text_toggle("GI", "", true)
	_opt_gi_btn.custom_minimum_size = Vector2(44.0, 44.0)
	_opt_gi_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_opt_gi_btn.toggled.connect(func(on: bool) -> void:
		Prefs.set_value("render.opt_gi", on)
	)
	toggles.add_child(_opt_gi_btn)

	_opt_reuse_btn = Kit.text_toggle("Reuse Viewport", "", true)
	_opt_reuse_btn.custom_minimum_size = Vector2(44.0, 44.0)
	_opt_reuse_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_opt_reuse_btn.tooltip_text = "Reuse one SubViewport across sequence frames to save Vulkan memory."
	_opt_reuse_btn.toggled.connect(func(on: bool) -> void:
		Prefs.set_value("render.reuse_probe", on)
	)
	sec.add_child(_opt_reuse_btn)
	_sync_render_opt_ui()


func _sync_render_opt_ui() -> void:
	var preset := str(Prefs.get_value("render.opt_preset", "balanced"))
	for pid in _opt_preset_btns.keys():
		(_opt_preset_btns[pid] as Button).set_pressed_no_signal(str(pid) == preset)
	if _opt_shadows_btn != null:
		_opt_shadows_btn.set_pressed_no_signal(bool(Prefs.get_value("render.opt_shadows", true)))
		_opt_shadows_btn.disabled = preset != "balanced"
	if _opt_gi_btn != null:
		_opt_gi_btn.set_pressed_no_signal(bool(Prefs.get_value("render.opt_gi", false)))
		_opt_gi_btn.disabled = preset != "balanced"
	if _opt_reuse_btn != null:
		_opt_reuse_btn.set_pressed_no_signal(bool(Prefs.get_value("render.reuse_probe", true)))


func set_export_format(fmt: String) -> void:
	var clean := fmt.to_lower()
	if clean not in ["glb", "gltf", "tscn"]:
		return
	_format = clean
	_sync_format_ui()
	if _tab == TAB_EXPORT:
		tab_changed.emit(_tab)


func export_format() -> String:
	return _format


func _sync_format_ui() -> void:
	if _format_glb_btn != null:
		_format_glb_btn.set_pressed_no_signal(_format == "glb")
	if _format_gltf_btn != null:
		_format_gltf_btn.set_pressed_no_signal(_format == "gltf")
	if _format_tscn_btn != null:
		_format_tscn_btn.set_pressed_no_signal(_format == "tscn")
	if _export_button != null:
		if _format == "gltf":
			_export_button.text = "Export glTF"
		elif _format == "tscn":
			_export_button.text = "Export TSCN"
		else:
			_export_button.text = "Export GLB"


func _apply_authored_styles() -> void:
	for toggle in [_render_tab, _export_tab, _animations_toggle, _selection_toggle]:
		if toggle == null:
			continue
		toggle.focus_mode = Control.FOCUS_NONE
		toggle.add_theme_font_override("font", Kit.font_medium)
		toggle.add_theme_font_size_override("font_size", Kit.TYPE_BODY)
		toggle.add_theme_color_override("font_color", Kit.TEXT_MUTED)
		toggle.add_theme_color_override("font_hover_color", Kit.TEXT)
		toggle.add_theme_color_override("font_pressed_color", Kit.TEXT)
		toggle.add_theme_color_override("font_hover_pressed_color", Kit.TEXT)
		toggle.add_theme_stylebox_override("normal", Kit.style_with_margins(Color(0, 0, 0, 0), Kit.R_CONTROL, Color(0, 0, 0, 0), 0, Vector4(9, 2, 9, 2)))
		toggle.add_theme_stylebox_override("hover", Kit.style_with_margins(Kit.SURFACE_HOVER, Kit.R_CONTROL, Color(0, 0, 0, 0), 0, Vector4(9, 2, 9, 2)))
		toggle.add_theme_stylebox_override("pressed", Kit.style_with_margins(Kit.SURFACE_ACTIVE, Kit.R_CONTROL, Color(0, 0, 0, 0), 0, Vector4(9, 2, 9, 2)))
		toggle.add_theme_stylebox_override("hover_pressed", Kit.style_with_margins(Kit.SURFACE_ACTIVE.lightened(0.04), Kit.R_CONTROL, Color(0, 0, 0, 0), 0, Vector4(9, 2, 9, 2)))
		toggle.add_theme_stylebox_override("focus", Kit.flat_style(Color(0, 0, 0, 0), Kit.R_CONTROL, Color(0, 0, 0, 0), 0))
	if _scene_export_title != null:
		_scene_export_title.add_theme_font_override("font", Kit.font_mono)
		_scene_export_title.add_theme_font_size_override("font_size", Kit.TYPE_CAPTION)
		_scene_export_title.add_theme_color_override("font_color", Kit.TEXT_DIM)
	if _scope_label != null:
		_scope_label.add_theme_font_override("font", Kit.font_regular)
		_scope_label.add_theme_font_size_override("font_size", Kit.TYPE_BODY)
		_scope_label.add_theme_color_override("font_color", Kit.TEXT_MUTED)
	if _status_label != null:
		_status_label.add_theme_font_override("font", Kit.font_regular)
		_status_label.add_theme_font_size_override("font_size", Kit.TYPE_CAPTION)
		_status_label.add_theme_color_override("font_color", Kit.TEXT_MUTED)
	if _result_label != null:
		_result_label.add_theme_font_override("font", Kit.font_regular)
		_result_label.add_theme_font_size_override("font_size", Kit.TYPE_CAPTION)
		_result_label.add_theme_color_override("font_color", Kit.TEXT)
	if _export_button != null:
		_export_button.icon = Kit.icon_texture("download")
		_export_button.add_theme_constant_override("icon_max_width", 15)
		_export_button.add_theme_constant_override("h_separation", 6)


func _on_render_tab_toggled(on: bool) -> void:
	if on:
		set_active_tab(TAB_RENDER)


func _on_export_tab_toggled(on: bool) -> void:
	if on:
		set_active_tab(TAB_EXPORT)


func _on_selection_toggled(_on: bool) -> void:
	_update_scope()


func _make_page() -> ScrollContainer:
	var scroll := Kit.make_scroll("vertical")
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return scroll


func _make_margin() -> MarginContainer:
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	return margin


func setup(doc, view = null) -> void:
	_ensure_built()
	_bind()
	_doc = doc
	_view = view
	if _media_sheet != null:
		_media_sheet.setup(doc, view)
	if _comp_panel != null:
		_comp_panel.call("setup", doc)
	refresh()


func set_active_tab(tab: String) -> void:
	_ensure_built()
	_bind()
	var next := TAB_RENDER
	if tab == TAB_EXPORT:
		next = TAB_EXPORT
	elif tab == TAB_COMPOSITOR:
		next = TAB_COMPOSITOR
	_tab = next
	if _render_tab != null:
		_render_tab.set_pressed_no_signal(next == TAB_RENDER)
	if _export_tab != null:
		_export_tab.set_pressed_no_signal(next == TAB_EXPORT)
	if _comp_tab != null:
		_comp_tab.set_pressed_no_signal(next == TAB_COMPOSITOR)
	if _render_page != null:
		_render_page.visible = next == TAB_RENDER
	if _export_page != null:
		_export_page.visible = next == TAB_EXPORT
	if _comp_page != null:
		_comp_page.visible = next == TAB_COMPOSITOR
	tab_changed.emit(_tab)


func active_tab() -> String:
	return _tab


func export_button() -> Button:
	_ensure_built()
	_bind()
	return _export_button


func result_text() -> String:
	return _result_text


func media_sheet() -> Control:
	_ensure_built()
	_bind()
	return _media_sheet


func compositor_panel() -> Control:
	_ensure_built()
	_bind()
	return _comp_panel


func scope_text() -> String:
	var selected := _selected_object()
	if _selection_toggle != null and _selection_toggle.button_pressed \
			and not selected.is_empty():
		return "Selected: " + str(selected.get("name", "Object"))
	return "Whole scene"


func selection_toggle() -> Button:
	_ensure_built()
	_bind()
	return _selection_toggle


func animations_toggle() -> Button:
	_ensure_built()
	_bind()
	return _animations_toggle


func current_output() -> String:
	if _tab == TAB_EXPORT:
		if _format == "gltf":
			return "GLTF"
		if _format == "tscn":
			return "TSCN"
		return "GLB"
	if _media_sheet != null:
		var current: Variant = _media_sheet.get("_format")
		if current != null:
			return str(current).to_upper()
	return "PNG"


func set_export_status(text: String) -> void:
	_ensure_built()
	if _status_label != null:
		_status_label.text = text
	_result_text = ""
	if _result_label != null:
		_result_label.text = ""
		_result_label.visible = false


func set_export_result(result: Dictionary) -> void:
	_ensure_built()
	if not bool(result.get("ok", false)):
		set_export_status(str(result.get("error", "The GLB export failed.")))
		return
	var path := str(result.get("path", ""))
	var animations := int(result.get("animations", 0))
	var animation_text := "%d animation" % animations
	if animations != 1:
		animation_text = "%d animations" % animations
	if animations == 0 and _exported_with_selection:
		animation_text = "No animation on this selection"
	var parts: Array[String] = [
		path.get_file(),
		_format_bytes(int(result.get("bytes", 0))),
		"%d nodes" % int(result.get("nodes", 0)),
		"%d meshes" % int(result.get("meshes", 0)),
		animation_text,
	]
	_result_text = " · ".join(parts) + "\n" + path
	if _status_label != null:
		_status_label.text = "Export complete."
	if _result_label != null:
		_result_label.text = _result_text
		_result_label.visible = true


func refresh() -> void:
	_ensure_built()
	var selected := _selected_object()
	var valid := not selected.is_empty()
	if _selection_toggle != null:
		_selection_toggle.disabled = not valid
		_selection_toggle.tooltip_text = "" if valid else SELECT_REASON
		if not valid:
			_selection_toggle.set_pressed_no_signal(false)
	_update_scope()


func _update_scope() -> void:
	if _scope_label != null:
		_scope_label.text = scope_text()


func _selected_object() -> Dictionary:
	if _doc == null or str(_doc.selected_id) == "":
		return {}
	return _doc.get_object(str(_doc.selected_id))


func _on_export_pressed() -> void:
	_exported_with_selection = _selection_toggle.button_pressed and not _selection_toggle.disabled
	export_requested.emit({
		"animations": _animations_toggle.button_pressed,
		"selection_only": _exported_with_selection,
		"format": _format,
	})


func _format_bytes(value: int) -> String:
	if value >= 1024 * 1024:
		return "%.1f MB" % (float(value) / (1024.0 * 1024.0))
	if value >= 1024:
		return "%.1f KB" % (float(value) / 1024.0)
	return "%d B" % value
