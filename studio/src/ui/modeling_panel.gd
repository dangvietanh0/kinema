extends VBoxContainer
## Dedicated Modeling UI panel, hosted only while Modeling Mode is active
## (separate from the Animate/Timeline UI).

signal exit_modeling_requested

const DocumentScript = preload("res://src/core/document.gd")
const EditableMeshScript = preload("res://src/core/editable_mesh.gd")
const NumberFieldScript = preload("res://src/ui/num_field.gd")

var doc: DocumentScript = null
var _view: Control = null

var _scroll: ScrollContainer
var _content: VBoxContainer
var _status_label: Label
var _mode_buttons: Dictionary = {}
var _extrude_field
var _inset_field
var _bevel_field
var _smooth_btn: Button
var _built := false


func _ready() -> void:
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 0)
	_ensure_built()
	_refresh()


func setup(document: Node3D, view: Control = null) -> void:
	doc = document as DocumentScript
	_view = view
	if doc != null:
		if not doc.selection_changed.is_connected(_on_refresh):
			doc.selection_changed.connect(_on_refresh)
		if not doc.object_changed.is_connected(_on_refresh):
			doc.object_changed.connect(_on_refresh)
		if not doc.scene_changed.is_connected(_refresh_no_arg):
			doc.scene_changed.connect(_refresh_no_arg)
	if _view != null and _view.has_signal("modeling_selection_changed"):
		if not _view.is_connected("modeling_selection_changed", _on_elem_selection):
			_view.connect("modeling_selection_changed", _on_elem_selection)
	_refresh()


func _ensure_built() -> void:
	if _built:
		return
	_built = true

	var header := HBoxContainer.new()
	header.custom_minimum_size.y = 44.0
	header.add_theme_constant_override("separation", 6)
	var hm := MarginContainer.new()
	hm.add_theme_constant_override("margin_left", 12)
	hm.add_theme_constant_override("margin_right", 8)
	hm.add_child(header)
	add_child(hm)

	var title := Kit.section_label("Modeling")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	var back_btn := Kit.text_button("Animate", "film", false, true)
	back_btn.custom_minimum_size = Vector2(88, 36)
	back_btn.tooltip_text = "Switch back to Animate UI (with Timeline)"
	back_btn.pressed.connect(func() -> void: exit_modeling_requested.emit())
	header.add_child(back_btn)

	add_child(Kit.vsep())

	_scroll = Kit.make_scroll("vertical")
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_scroll)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 12)
	_scroll.add_child(margin)

	_content = VBoxContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 8)
	margin.add_child(_content)

	_status_label = Kit.label("Select a mesh to model.", Kit.TYPE_CAPTION, Kit.TEXT_MUTED)
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_content.add_child(_status_label)

	# Create / Convert
	_content.add_child(Kit.section_label("Mesh Source"))
	var create_row := HBoxContainer.new()
	create_row.add_theme_constant_override("separation", 4)
	_content.add_child(create_row)
	for prim in ["box", "sphere", "cylinder"]:
		var b := Kit.text_button(prim.capitalize(), "box", false, true)
		b.custom_minimum_size.y = 44.0
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(_add_mesh.bind(prim))
		create_row.add_child(b)

	var convert_btn := Kit.text_button("Convert Selection to Editable Mesh", "sparkles", true, true)
	convert_btn.name = "ConvertToMesh"
	convert_btn.custom_minimum_size.y = 44.0
	convert_btn.pressed.connect(_on_convert_pressed)
	_content.add_child(convert_btn)

	# Selection Mode
	_content.add_child(Kit.vsep())
	_content.add_child(Kit.section_label("Select Mode"))
	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 4)
	_content.add_child(mode_row)
	for mode in EditableMeshScript.SELECT_MODES:
		var mb := Kit.text_toggle(mode.capitalize())
		mb.custom_minimum_size.y = 44.0
		mb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mb.pressed.connect(func() -> void: set_select_mode(mode))
		mode_row.add_child(mb)
		_mode_buttons[mode] = mb

	var sel_row := HBoxContainer.new()
	sel_row.add_theme_constant_override("separation", 4)
	_content.add_child(sel_row)
	var sel_all := Kit.text_button("Select All", "", false, true)
	sel_all.custom_minimum_size.y = 44.0
	sel_all.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sel_all.pressed.connect(select_all_elements)
	sel_row.add_child(sel_all)
	var sel_none := Kit.text_button("Clear", "", false, true)
	sel_none.custom_minimum_size.y = 44.0
	sel_none.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sel_none.pressed.connect(clear_element_selection)
	sel_row.add_child(sel_none)

	# Modeling Operations
	_content.add_child(Kit.vsep())
	_content.add_child(Kit.section_label("Operations"))

	_extrude_field = _op_row("Extrude", "E", 0.25, -5.0, 5.0, 0.05, func() -> void:
		apply_extrude(float(_extrude_field.value))
	)
	_inset_field = _op_row("Inset", "I", 0.20, 0.02, 0.9, 0.02, func() -> void:
		apply_inset(float(_inset_field.value))
	)
	_bevel_field = _op_row("Bevel", "B", 0.12, 0.01, 1.0, 0.02, func() -> void:
		apply_bevel(float(_bevel_field.value))
	)

	var ops_grid := GridContainer.new()
	ops_grid.columns = 2
	ops_grid.add_theme_constant_override("h_separation", 4)
	ops_grid.add_theme_constant_override("v_separation", 4)
	_content.add_child(ops_grid)

	_add_op_btn(ops_grid, "Subdivide", apply_subdivide)
	_add_op_btn(ops_grid, "Delete Faces", apply_delete_faces)
	_add_op_btn(ops_grid, "Merge Verts", apply_merge)
	_add_op_btn(ops_grid, "Flip Normals", apply_flip_normals)
	_add_op_btn(ops_grid, "Mirror X", func() -> void: apply_mirror("x"))
	_add_op_btn(ops_grid, "Mirror Y", func() -> void: apply_mirror("y"))

	_smooth_btn = Kit.text_toggle("Smooth Shading")
	_smooth_btn.custom_minimum_size.y = 44.0
	_smooth_btn.pressed.connect(toggle_smooth_shading)
	_content.add_child(_smooth_btn)


func _op_row(label: String, axis: String, def_val: float, min_v: float, max_v: float, step_v: float, on_apply: Callable):
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	_content.add_child(row)
	var field = NumberFieldScript.new()
	field.axis = axis
	field.min_value = min_v
	field.max_value = max_v
	field.step = step_v
	field.value = def_val
	field.custom_minimum_size = Vector2(96, 44)
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(field)
	var btn := Kit.text_button(label, "", false, true)
	btn.custom_minimum_size = Vector2(92, 44)
	btn.pressed.connect(on_apply)
	row.add_child(btn)
	return field


func _add_op_btn(parent: Control, label: String, cb: Callable) -> Button:
	var b := Kit.text_button(label, "", false, true)
	b.custom_minimum_size.y = 44.0
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _add_mesh(prim: String) -> void:
	if doc == null:
		return
	doc.add_editable_mesh(prim, Vector3(0.0, 0.5, 0.0))


func _on_convert_pressed() -> void:
	if doc == null or doc.selected_id == "":
		return
	doc.convert_to_editable_mesh(doc.selected_id)


func set_select_mode(mode: String) -> void:
	if _view != null and _view.has_method("set_modeling_select_mode"):
		_view.call("set_modeling_select_mode", mode)
	_refresh()


func select_all_elements() -> void:
	if doc == null or _view == null:
		return
	var obj := doc.get_selected_object()
	if str(obj.get("kind", "")) != "editable_mesh":
		return
	var data := EditableMeshScript.normalize(obj.get("editable_mesh", {}))
	var mode := str(_view.get("modeling_select_mode"))
	var indices: Array = []
	match mode:
		"vertex":
			for i in range((data["vertices"] as Array).size()):
				indices.append(i)
		"edge":
			for i in range(EditableMeshScript.edges(data).size()):
				indices.append(i)
		"face":
			for i in range((data["faces"] as Array).size()):
				indices.append(i)
	_view.call("set_modeling_selection", indices)


func clear_element_selection() -> void:
	if _view != null and _view.has_method("set_modeling_selection"):
		_view.call("set_modeling_selection", [])


func _target_mesh() -> Dictionary:
	if doc == null or doc.selected_id == "":
		return {}
	var obj := doc.get_selected_object()
	if str(obj.get("kind", "")) != "editable_mesh":
		return {}
	return EditableMeshScript.normalize(obj.get("editable_mesh", {}))


func _target_faces(data: Dictionary) -> Array:
	if data.is_empty():
		return []
	var faces: Array = data["faces"]
	if _view != null and str(_view.get("modeling_select_mode")) == "face":
		var sel: Array = _view.get("modeling_selected_indices")
		if not sel.is_empty():
			return sel.duplicate()
	var all: Array = []
	for i in range(faces.size()):
		all.append(i)
	return all


func apply_extrude(distance: float = 0.25) -> bool:
	var data := _target_mesh()
	if data.is_empty():
		return false
	var next := EditableMeshScript.extrude_faces(data, _target_faces(data), distance)
	return doc.set_editable_mesh_data(doc.selected_id, next, "Extrude faces")


func apply_inset(amount: float = 0.2) -> bool:
	var data := _target_mesh()
	if data.is_empty():
		return false
	var next := EditableMeshScript.inset_faces(data, _target_faces(data), amount)
	return doc.set_editable_mesh_data(doc.selected_id, next, "Inset faces")


func apply_bevel(offset: float = 0.12) -> bool:
	var data := _target_mesh()
	if data.is_empty():
		return false
	var next := EditableMeshScript.bevel_faces(data, _target_faces(data), offset)
	return doc.set_editable_mesh_data(doc.selected_id, next, "Bevel faces")


func apply_subdivide() -> bool:
	var data := _target_mesh()
	if data.is_empty():
		return false
	var faces := _target_faces(data)
	var next := EditableMeshScript.subdivide(data, faces)
	if _view != null and _view.has_method("set_modeling_selection"):
		_view.call("set_modeling_selection", [])
	return doc.set_editable_mesh_data(doc.selected_id, next, "Subdivide mesh")


func apply_delete_faces() -> bool:
	var data := _target_mesh()
	if data.is_empty():
		return false
	var sel: Array = _view.get("modeling_selected_indices") if _view != null and str(_view.get("modeling_select_mode")) == "face" else []
	if sel.is_empty():
		return false
	var next := EditableMeshScript.delete_faces(data, sel)
	if _view != null and _view.has_method("set_modeling_selection"):
		_view.call("set_modeling_selection", [])
	return doc.set_editable_mesh_data(doc.selected_id, next, "Delete faces")


func apply_merge() -> bool:
	var data := _target_mesh()
	if data.is_empty():
		return false
	var next := EditableMeshScript.merge_by_distance(data, 0.02)
	return doc.set_editable_mesh_data(doc.selected_id, next, "Merge vertices")


func apply_flip_normals() -> bool:
	var data := _target_mesh()
	if data.is_empty():
		return false
	var next := EditableMeshScript.flip_normals(data, _target_faces(data))
	return doc.set_editable_mesh_data(doc.selected_id, next, "Flip normals")


func apply_mirror(axis: String) -> bool:
	var data := _target_mesh()
	if data.is_empty():
		return false
	var next := EditableMeshScript.mirror(data, axis)
	return doc.set_editable_mesh_data(doc.selected_id, next, "Mirror " + axis.to_upper())


func toggle_smooth_shading() -> bool:
	var data := _target_mesh()
	if data.is_empty():
		return false
	data["smooth"] = not bool(data.get("smooth", false))
	return doc.set_editable_mesh_data(doc.selected_id, data, "Toggle smooth shading")


func _on_refresh(_id: String = "") -> void:
	_refresh()


func _refresh_no_arg() -> void:
	_refresh()


func _on_elem_selection(_mode: String, _indices: Array) -> void:
	_refresh()


func _refresh() -> void:
	if _status_label == null:
		return
	var active_mode := str(_view.get("modeling_select_mode")) if _view != null else "object"
	for m in _mode_buttons.keys():
		var b: Button = _mode_buttons[m]
		if b != null:
			b.set_pressed_no_signal(str(m) == active_mode)
	if doc == null or doc.selected_id == "":
		_status_label.text = "No object selected. Add or select a mesh."
		return
	var obj := doc.get_selected_object()
	var kind := str(obj.get("kind", ""))
	if kind == "editable_mesh":
		var data := EditableMeshScript.normalize(obj.get("editable_mesh", {}))
		var vcount := (data["vertices"] as Array).size()
		var fcount := (data["faces"] as Array).size()
		var sel_count := (_view.get("modeling_selected_indices") as Array).size() if _view != null else 0
		_status_label.text = "%s · %d verts · %d faces (%d selected)" % [str(obj.get("name", "Mesh")), vcount, fcount, sel_count]
		if _smooth_btn != null:
			_smooth_btn.set_pressed_no_signal(bool(data.get("smooth", false)))
	elif kind == "mesh":
		_status_label.text = "%s (Primitive) — tap Convert Selection to Editable Mesh to edit vertices/faces." % str(obj.get("name", "Mesh"))
	else:
		_status_label.text = "%s (%s) — select a mesh to edit geometry." % [str(obj.get("name", "Object")), kind]
