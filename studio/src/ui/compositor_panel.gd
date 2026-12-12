extends VBoxContainer
## Video & Image Compositing stack editor panel.

const DocumentScript = preload("res://src/core/document.gd")
const VideoCompositorScript = preload("res://src/core/video_compositor.gd")
const NumberFieldScript = preload("res://src/ui/num_field.gd")

var doc: DocumentScript = null
var _selected_layer := ""
var _layers_box: VBoxContainer
var _props_box: VBoxContainer
var _opacity_field
var _blend_opt: OptionButton
var _visible_btn: Button
var _source_label: Label
var _source_edit: LineEdit
var _video_opt: OptionButton
var _start_field
var _speed_field
var _offset_x_field
var _offset_y_field
var _scale_x_field
var _scale_y_field
var _chroma_btn: Button
var _chroma_color_edit: LineEdit
var _chroma_sim_field
var _bright_field
var _contrast_field
var _sat_field
var _built := false


func _ready() -> void:
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 6)
	_ensure_built()
	_refresh()


func setup(document: Node3D) -> void:
	doc = document as DocumentScript
	_ensure_built()
	if doc != null and not doc.scene_changed.is_connected(_refresh):
		doc.scene_changed.connect(_refresh)
	_refresh()


func _ensure_built() -> void:
	if _built:
		return
	_built = true
	var scroll := Kit.make_scroll("vertical")
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(scroll)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	scroll.add_child(box)

	box.add_child(Kit.section_label("Video Compositing"))

	var add_row := HBoxContainer.new()
	add_row.add_theme_constant_override("separation", 4)
	box.add_child(add_row)
	for pair in [["3D", "scene_3d"], ["Video", "video"], ["Image", "image"], ["Solid", "solid"]]:
		var btn := Kit.text_button("+ " + str(pair[0]), "", false, true)
		btn.custom_minimum_size.y = 44.0
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.pressed.connect(_on_add_layer.bind(str(pair[1])))
		add_row.add_child(btn)

	_layers_box = VBoxContainer.new()
	_layers_box.add_theme_constant_override("separation", 4)
	box.add_child(_layers_box)

	box.add_child(Kit.vsep())
	_props_box = VBoxContainer.new()
	_props_box.add_theme_constant_override("separation", 6)
	box.add_child(_props_box)

	_opacity_field = NumberFieldScript.new()
	_opacity_field.axis = "A"
	_opacity_field.min_value = 0.0
	_opacity_field.max_value = 1.0
	_opacity_field.step = 0.05
	_opacity_field.custom_minimum_size.y = 44.0
	_opacity_field.tooltip_text = "Layer Opacity"
	_opacity_field.text_committed.connect(func(v: float) -> void: _patch_selected({"opacity": v}))
	_props_box.add_child(_opacity_field)

	_visible_btn = Kit.text_toggle("Layer visible")
	_visible_btn.custom_minimum_size.y = 44.0
	_visible_btn.toggled.connect(func(on: bool) -> void: _patch_selected({"visible": on}))
	_props_box.add_child(_visible_btn)

	var source_row := HBoxContainer.new()
	source_row.add_theme_constant_override("separation", 6)
	_props_box.add_child(source_row)
	_source_label = Kit.label("Source", 11, Kit.TEXT_MUTED)
	_source_label.custom_minimum_size.x = 56.0
	_source_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	source_row.add_child(_source_label)
	_source_edit = Kit.line_edit("media id or image path")
	_source_edit.custom_minimum_size = Vector2(0, 44)
	_source_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_source_edit.text_submitted.connect(func(t: String) -> void: _patch_selected({"source": t}))
	source_row.add_child(_source_edit)
	_video_opt = OptionButton.new()
	_video_opt.custom_minimum_size = Vector2(96, 44)
	_video_opt.tooltip_text = "Imported video reference"
	_video_opt.item_selected.connect(func(idx: int) -> void:
		if idx >= 0 and idx < _video_opt.item_count:
			_patch_selected({"source": str(_video_opt.get_item_metadata(idx))})
	)
	source_row.add_child(_video_opt)

	var timing_row := HBoxContainer.new()
	timing_row.add_theme_constant_override("separation", 4)
	_props_box.add_child(timing_row)
	_start_field = _plain_field(timing_row, "In", 0.0, 3600.0, 0.1, "Start time (s)", "start_time")
	_speed_field = _plain_field(timing_row, "Sp", 0.05, 8.0, 0.05, "Playback speed", "speed")

	var offset_row := HBoxContainer.new()
	offset_row.add_theme_constant_override("separation", 4)
	_props_box.add_child(offset_row)
	_offset_x_field = _pair_field(offset_row, "Ox", -2.0, 2.0, 0.01, "Offset X", "offset", 0)
	_offset_y_field = _pair_field(offset_row, "Oy", -2.0, 2.0, 0.01, "Offset Y", "offset", 1)
	_scale_x_field = _pair_field(offset_row, "Sx", 0.05, 8.0, 0.01, "Scale X", "scale", 0)
	_scale_y_field = _pair_field(offset_row, "Sy", 0.05, 8.0, 0.01, "Scale Y", "scale", 1)

	_blend_opt = OptionButton.new()
	_blend_opt.custom_minimum_size.y = 44.0
	for bm in VideoCompositorScript.BLEND_MODES:
		_blend_opt.add_item("Blend: " + bm.capitalize())
	_blend_opt.item_selected.connect(func(idx: int) -> void:
		if idx >= 0 and idx < VideoCompositorScript.BLEND_MODES.size():
			_patch_selected({"blend_mode": VideoCompositorScript.BLEND_MODES[idx]})
	)
	_props_box.add_child(_blend_opt)

	_chroma_btn = Kit.text_toggle("Chroma Key")
	_chroma_btn.custom_minimum_size.y = 44.0
	_chroma_btn.toggled.connect(func(on: bool) -> void: _patch_selected({"chroma_enabled": on}))
	_props_box.add_child(_chroma_btn)

	var chroma_row := HBoxContainer.new()
	chroma_row.add_theme_constant_override("separation", 4)
	_props_box.add_child(chroma_row)
	_chroma_color_edit = Kit.line_edit("#00FF00")
	_chroma_color_edit.custom_minimum_size = Vector2(96, 44)
	_chroma_color_edit.text_submitted.connect(func(t: String) -> void: _patch_selected({"chroma_color": t}))
	chroma_row.add_child(_chroma_color_edit)
	_chroma_sim_field = NumberFieldScript.new()
	_chroma_sim_field.axis = "S"
	_chroma_sim_field.min_value = 0.01
	_chroma_sim_field.max_value = 1.0
	_chroma_sim_field.step = 0.02
	_chroma_sim_field.custom_minimum_size.y = 44.0
	_chroma_sim_field.tooltip_text = "Chroma Similarity"
	_chroma_sim_field.text_committed.connect(func(v: float) -> void: _patch_selected({"chroma_similarity": v}))
	chroma_row.add_child(_chroma_sim_field)

	var grade_row := HBoxContainer.new()
	grade_row.add_theme_constant_override("separation", 4)
	_props_box.add_child(grade_row)
	_bright_field = _grade_field(grade_row, "B", -1.0, 1.0, 0.05, "brightness")
	_contrast_field = _grade_field(grade_row, "C", 0.1, 3.0, 0.05, "contrast")
	_sat_field = _grade_field(grade_row, "Sat", 0.0, 3.0, 0.05, "saturation")


func _grade_field(parent: Control, axis: String, mn: float, mx: float, st: float, prop: String):
	var f = NumberFieldScript.new()
	f.axis = axis
	f.min_value = mn
	f.max_value = mx
	f.step = st
	f.custom_minimum_size.y = 44.0
	f.text_committed.connect(func(v: float) -> void: _patch_selected({prop: v}))
	parent.add_child(f)
	return f


func _on_add_layer(lt: String) -> void:
	if doc == null or doc.compositor == null:
		return
	doc.begin_edit("Add compositor layer")
	var src := ""
	if lt == "video" and doc.media_system != null:
		var refs: Array = doc.media_system.video_references()
		if not refs.is_empty():
			src = str((refs[0] as Dictionary).get("id", ""))
	_selected_layer = doc.compositor.add_layer(lt, "", src)
	doc.end_edit()
	_refresh()


func _patch_selected(patch: Dictionary) -> void:
	if doc == null or doc.compositor == null or _selected_layer == "":
		return
	doc.begin_edit("Edit compositor layer")
	doc.compositor.update_layer(_selected_layer, patch)
	doc.end_edit()
	_refresh()


func _plain_field(parent: Control, axis: String, mn: float, mx: float, st: float,
		tip: String, prop: String):
	var f = NumberFieldScript.new()
	f.axis = axis
	f.min_value = mn
	f.max_value = mx
	f.step = st
	f.custom_minimum_size.y = 44.0
	f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	f.tooltip_text = tip
	f.text_committed.connect(func(v: float) -> void: _patch_selected({prop: v}))
	parent.add_child(f)
	return f


func _pair_field(parent: Control, axis: String, mn: float, mx: float, st: float,
		tip: String, prop: String, index: int):
	var f = NumberFieldScript.new()
	f.axis = axis
	f.min_value = mn
	f.max_value = mx
	f.step = st
	f.custom_minimum_size.y = 44.0
	f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	f.tooltip_text = tip
	f.text_committed.connect(func(v: float) -> void:
		if doc == null or doc.compositor == null or _selected_layer == "":
			return
		var layer: Dictionary = doc.compositor.get_layer(_selected_layer)
		var fallback := [0.0, 0.0] if prop == "offset" else [1.0, 1.0]
		var raw: Variant = layer.get(prop, fallback)
		var arr: Array = (raw as Array).duplicate() if raw is Array else fallback.duplicate()
		while arr.size() < 2:
			arr.append(fallback[arr.size()])
		arr[index] = v
		_patch_selected({prop: arr})
	)
	parent.add_child(f)
	return f


func _refresh() -> void:
	if _layers_box == null:
		return
	for c in _layers_box.get_children():
		_layers_box.remove_child(c)
		c.queue_free()
	if doc == null or doc.compositor == null:
		_props_box.visible = false
		return
	var layers: Array = doc.compositor.layers()
	if _selected_layer == "" and not layers.is_empty():
		_selected_layer = str((layers[0] as Dictionary).get("id", ""))
	var selected_data: Dictionary = {}
	for raw in layers:
		var layer := raw as Dictionary
		var lid := str(layer.get("id", ""))
		if lid == _selected_layer:
			selected_data = layer
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var btn := Kit.text_button(str(layer.get("name", lid)), "", false, true)
		btn.custom_minimum_size.y = 44.0
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if lid == _selected_layer:
			btn.add_theme_stylebox_override("normal", Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_CONTROL))
		btn.pressed.connect(func() -> void:
			_selected_layer = lid
			_refresh()
		)
		row.add_child(btn)
		var up := Kit.icon_button("chevron-up", "Move up in stack", 36, 14)
		up.pressed.connect(func() -> void:
			doc.compositor.move_layer(lid, 1)
			_refresh()
		)
		row.add_child(up)
		var down := Kit.icon_button("chevron-down", "Move down in stack", 36, 14)
		down.pressed.connect(func() -> void:
			doc.compositor.move_layer(lid, -1)
			_refresh()
		)
		row.add_child(down)
		var del := Kit.icon_button("trash-2", "Remove layer", 36, 14)
		del.pressed.connect(func() -> void:
			doc.compositor.delete_layer(lid)
			if _selected_layer == lid:
				_selected_layer = ""
			_refresh()
		)
		row.add_child(del)
		_layers_box.add_child(row)

	_props_box.visible = not selected_data.is_empty()
	if not selected_data.is_empty():
		_opacity_field.set_value_silent(float(selected_data.get("opacity", 1.0)))
		_visible_btn.set_pressed_no_signal(bool(selected_data.get("visible", true)))
		var layer_type := str(selected_data.get("type", "solid"))
		_source_label.text = "Path" if layer_type == "image" \
			else ("Video" if layer_type == "video" else "Source")
		_source_edit.editable = layer_type == "video" or layer_type == "image"
		_source_edit.text = str(selected_data.get("source", ""))
		_video_opt.visible = layer_type == "video"
		if layer_type == "video":
			_video_opt.clear()
			var refs: Array = doc.media_system.video_references() \
				if doc.media_system != null else []
			var selected_index := -1
			for i in range(refs.size()):
				var ref := refs[i] as Dictionary
				var ref_id := str(ref.get("id", ""))
				_video_opt.add_item(str(ref.get("name", ref_id)))
				_video_opt.set_item_metadata(i, ref_id)
				if ref_id == str(selected_data.get("source", "")):
					selected_index = i
			if selected_index >= 0:
				_video_opt.select(selected_index)
		_start_field.set_value_silent(float(selected_data.get("start_time", 0.0)))
		_speed_field.set_value_silent(float(selected_data.get("speed", 1.0)))
		var offset: Array = selected_data.get("offset", [0.0, 0.0])
		var scale: Array = selected_data.get("scale", [1.0, 1.0])
		_offset_x_field.set_value_silent(float(offset[0]))
		_offset_y_field.set_value_silent(float(offset[1]))
		_scale_x_field.set_value_silent(float(scale[0]))
		_scale_y_field.set_value_silent(float(scale[1]))
		var bm_idx := VideoCompositorScript.BLEND_MODES.find(str(selected_data.get("blend_mode", "normal")))
		if bm_idx >= 0:
			_blend_opt.select(bm_idx)
		_chroma_btn.set_pressed_no_signal(bool(selected_data.get("chroma_enabled", false)))
		_chroma_color_edit.text = str(selected_data.get("chroma_color", "#00FF00"))
		_chroma_sim_field.set_value_silent(float(selected_data.get("chroma_similarity", 0.25)))
		_bright_field.set_value_silent(float(selected_data.get("brightness", 0.0)))
		_contrast_field.set_value_silent(float(selected_data.get("contrast", 1.0)))
		_sat_field.set_value_silent(float(selected_data.get("saturation", 1.0)))
