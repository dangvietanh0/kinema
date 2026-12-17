extends VBoxContainer
## Interactive Blender-style Shader Node Editor.
##
## Renders draggable node cards, typed socket ports, and cubic Bezier noodles
## over a pannable/zoomable grid canvas. Edits emit `graph_changed(graph)`
## so `MaterialSystem` updates the live viewport shader or PBR material
## immediately while staying inside undo transactions.

signal graph_changed(graph: Dictionary)
signal color_pick_requested(node_id: String, param_key: String, current: Color)
signal texture_pick_requested(node_id: String, slot_key: String)

const PORT_TYPES := {
	"shader": Color(0.32, 0.85, 0.45),
	"color": Color(0.94, 0.78, 0.25),
	"float": Color(0.75, 0.78, 0.84),
	"vec3": Color(0.45, 0.58, 0.96),
}

const NODE_META := {
	"material_output": {
		"title": "Material Output",
		"header": Color(0.46, 0.16, 0.18),
		"inputs": [["Surface", "shader"]],
		"outputs": [],
		"width": 176.0,
	},
	"principled_bsdf": {
		"title": "Principled BSDF",
		"header": Color(0.16, 0.36, 0.24),
		"inputs": [
			["Base Color", "color"],
			["Metallic", "float"],
			["Roughness", "float"],
			["Specular", "float"],
			["Alpha", "float"],
			["Clearcoat", "float"],
			["Emission", "color"],
			["Emission Strength", "float"],
			["Normal", "vec3"],
			["AO", "float"],
		],
		"outputs": [["BSDF", "shader"]],
		"width": 236.0,
	},
	"image_texture": {
		"title": "Image Texture",
		"header": Color(0.46, 0.30, 0.12),
		"inputs": [["Vector", "vec3"]],
		"outputs": [["Color", "color"], ["Alpha", "float"], ["R", "float"], ["G", "float"], ["B", "float"]],
		"width": 196.0,
	},
	"noise_texture": {
		"title": "Noise Texture",
		"header": Color(0.46, 0.30, 0.12),
		"inputs": [["Vector", "vec3"], ["Scale", "float"]],
		"outputs": [["Fac", "float"], ["Color", "color"]],
		"width": 192.0,
	},
	"checker_texture": {
		"title": "Checker Texture",
		"header": Color(0.46, 0.30, 0.12),
		"inputs": [["Vector", "vec3"], ["Color1", "color"], ["Color2", "color"], ["Scale", "float"]],
		"outputs": [["Color", "color"], ["Fac", "float"]],
		"width": 196.0,
	},
	"voronoi_texture": {
		"title": "Voronoi Texture",
		"header": Color(0.46, 0.30, 0.12),
		"inputs": [["Vector", "vec3"], ["Scale", "float"]],
		"outputs": [["Distance", "float"], ["Color", "color"]],
		"width": 192.0,
	},
	"fresnel": {
		"title": "Fresnel",
		"header": Color(0.32, 0.22, 0.44),
		"inputs": [],
		"outputs": [["Fac", "float"]],
		"width": 168.0,
	},
	"color_ramp": {
		"title": "Color Ramp",
		"header": Color(0.42, 0.34, 0.14),
		"inputs": [["Fac", "float"]],
		"outputs": [["Color", "color"]],
		"width": 196.0,
	},
	"mix_color": {
		"title": "Mix Color",
		"header": Color(0.42, 0.34, 0.14),
		"inputs": [["Fac", "float"], ["A", "color"], ["B", "color"]],
		"outputs": [["Result", "color"]],
		"width": 188.0,
	},
	"math": {
		"title": "Math",
		"header": Color(0.24, 0.34, 0.46),
		"inputs": [["Value A", "float"], ["Value B", "float"]],
		"outputs": [["Value", "float"]],
		"width": 178.0,
	},
	"value": {
		"title": "Value",
		"header": Color(0.32, 0.22, 0.44),
		"inputs": [],
		"outputs": [["Value", "float"]],
		"width": 156.0,
	},
	"rgb": {
		"title": "RGB Color",
		"header": Color(0.42, 0.34, 0.14),
		"inputs": [],
		"outputs": [["Color", "color"]],
		"width": 162.0,
	},
	"uv_mapping": {
		"title": "Texture Coordinate",
		"header": Color(0.22, 0.28, 0.48),
		"inputs": [],
		"outputs": [["Vector", "vec3"]],
		"width": 196.0,
	},
	"normal_map": {
		"title": "Normal Map",
		"header": Color(0.22, 0.28, 0.48),
		"inputs": [["Color", "color"]],
		"outputs": [["Normal", "vec3"]],
		"width": 176.0,
	},
}

const ADD_MENU_ITEMS := [
	["Noise Texture", "noise_texture"],
	["Checker Texture", "checker_texture"],
	["Voronoi Texture", "voronoi_texture"],
	["Image Texture", "image_texture"],
	["Color Ramp", "color_ramp"],
	["Mix Color", "mix_color"],
	["RGB Color", "rgb"],
	["Fresnel", "fresnel"],
	["Math", "math"],
	["Value", "value"],
	["Texture Coordinate", "uv_mapping"],
	["Normal Map", "normal_map"],
]

var _graph: Dictionary = {"nodes": [], "links": []}
var _pan := Vector2(18.0, 24.0)
var _zoom := 0.92
var _toolbar: HBoxContainer
var _add_button: MenuButton
var _mode_badge: Label
var _canvas: Control
var _node_layer: Control
var _wire_overlay: Control
var _cards: Dictionary = {}
var _input_ports: Dictionary = {}
var _output_ports: Dictionary = {}
var _port_meta: Dictionary = {} # "in|node:port" or "out|node:port" -> {"node", "port", "type", "is_input"}

var _dragging_node := ""
var _drag_node_start_pos := Vector2.ZERO
var _drag_pointer_start := Vector2.ZERO
var _panning := false
var _pan_start := Vector2.ZERO
var _wiring_from: Dictionary = {} # {"node": id, "port": name, "type": type, "dir": "out"|"in"}
var _wiring_start_pos := Vector2.ZERO
var _wiring_pointer_down := false
var _wiring_dragged := false
var _snap_target: Dictionary = {}
var _pointer_pos := Vector2.ZERO
var _next_node_seq := 100


func _ready() -> void:
	add_theme_constant_override("separation", 6)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_build_ui()


func set_graph(graph: Dictionary) -> void:
	_graph = graph.duplicate(true)
	if not _graph.has("nodes") or not (_graph["nodes"] is Array):
		_graph["nodes"] = []
	if not _graph.has("links") or not (_graph["links"] is Array):
		_graph["links"] = []
	_ensure_ui()
	_rebuild_cards()
	_sync_badge()
	_queue_canvas_redraw()


func graph() -> Dictionary:
	return _graph.duplicate(true)


func set_node_param(node_id: String, key: String, value: Variant) -> void:
	for n_var in _graph.get("nodes", []):
		if n_var is Dictionary and str((n_var as Dictionary).get("id", "")) == node_id:
			var n := n_var as Dictionary
			var p: Dictionary = n.get("params", {})
			p[key] = value
			n["params"] = p
			_rebuild_cards()
			_sync_badge()
			graph_changed.emit(graph())
			return


func _ensure_ui() -> void:
	if _canvas == null:
		_build_ui()


func _build_ui() -> void:
	if _canvas != null:
		return
	_toolbar = HBoxContainer.new()
	_toolbar.add_theme_constant_override("separation", 6)
	add_child(_toolbar)

	_add_button = MenuButton.new()
	_add_button.text = "+ Add Node"
	_add_button.icon = Kit.icon_texture("plus")
	_add_button.flat = false
	_add_button.custom_minimum_size = Vector2(108.0, 44.0)
	_add_button.focus_mode = Control.FOCUS_NONE
	_add_button.add_theme_font_override("font", Kit.font_medium)
	_add_button.add_theme_font_size_override("font_size", Kit.TYPE_BODY)
	_add_button.add_theme_stylebox_override("normal", Kit.flat_style(Kit.SURFACE_2, Kit.R_CONTROL, Kit.CONTROL_BORDER, 1))
	_add_button.add_theme_stylebox_override("hover", Kit.flat_style(Kit.SURFACE_HOVER, Kit.R_CONTROL, Kit.TEXT_MUTED, 1))
	var popup := _add_button.get_popup()
	popup.clear()
	for i in range(ADD_MENU_ITEMS.size()):
		popup.add_item(str(ADD_MENU_ITEMS[i][0]), i)
	popup.id_pressed.connect(_on_add_node_menu)
	_toolbar.add_child(_add_button)

	var arrange_btn := Kit.text_button("Arrange", "grid-3x3", false, true)
	arrange_btn.custom_minimum_size = Vector2(82.0, 44.0)
	arrange_btn.pressed.connect(arrange_nodes)
	_toolbar.add_child(arrange_btn)

	var fit_btn := Kit.text_button("Fit", "maximize", false, true)
	fit_btn.custom_minimum_size = Vector2(64.0, 44.0)
	fit_btn.pressed.connect(fit_view)
	_toolbar.add_child(fit_btn)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toolbar.add_child(spacer)

	_mode_badge = Kit.mono_label("PBR", 9, Kit.TEXT_MUTED)
	_mode_badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_toolbar.add_child(_mode_badge)

	_canvas = Control.new()
	_canvas.name = "ShaderNodeCanvas"
	_canvas.clip_contents = true
	_canvas.custom_minimum_size = Vector2(320.0, 420.0)
	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_canvas.draw.connect(_draw_canvas)
	_canvas.gui_input.connect(_on_canvas_input)
	_canvas.resized.connect(_layout_cards)
	add_child(_canvas)

	_node_layer = Control.new()
	_node_layer.name = "NodeLayer"
	_node_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_node_layer.mouse_filter = Control.MOUSE_FILTER_PASS
	_canvas.add_child(_node_layer)

	_wire_overlay = Control.new()
	_wire_overlay.name = "WireOverlay"
	_wire_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_wire_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wire_overlay.draw.connect(_draw_wire_overlay)
	_canvas.add_child(_wire_overlay)


func _on_add_node_menu(index: int) -> void:
	if index < 0 or index >= ADD_MENU_ITEMS.size():
		return
	var node_type := str(ADD_MENU_ITEMS[index][1])
	add_node(node_type)


func add_node(node_type: String, canvas_pos: Vector2 = Vector2(-1, -1)) -> String:
	var meta: Dictionary = NODE_META.get(node_type, {})
	if meta.is_empty():
		return ""
	var nodes: Array = _graph.get("nodes", [])
	_next_node_seq += 1
	var nid := "%s_%d" % [node_type.substr(0, 4), _next_node_seq]
	var used_ids: Dictionary = {}
	for existing in nodes:
		used_ids[str((existing as Dictionary).get("id", ""))] = true
	while used_ids.has(nid):
		_next_node_seq += 1
		nid = "%s_%d" % [node_type.substr(0, 4), _next_node_seq]

	var pos := canvas_pos
	if pos.x < 0.0:
		var view_center := (_canvas.size * 0.42 - _pan) / maxf(0.25, _zoom) if _canvas != null else Vector2(220, 140)
		var jitter := float(nodes.size() % 5) * 24.0
		pos = Vector2(clampf(view_center.x + jitter, 16.0, 1200.0), clampf(view_center.y + jitter, 16.0, 800.0))

	var params := _default_params_for(node_type)
	nodes.append({
		"id": nid,
		"type": node_type,
		"title": str(meta.get("title", node_type)),
		"pos": [pos.x, pos.y],
		"params": params,
	})
	_graph["nodes"] = nodes
	_rebuild_cards()
	_sync_badge()
	graph_changed.emit(graph())
	return nid


func _default_params_for(node_type: String) -> Dictionary:
	match node_type:
		"image_texture":
			return {"slot": "albedo_texture", "path": ""}
		"noise_texture":
			return {"scale": 6.0, "detail": 3, "contrast": 1.0}
		"checker_texture":
			return {"scale": 6.0, "color1": "#E6E9ED", "color2": "#262930"}
		"voronoi_texture":
			return {"scale": 5.0}
		"fresnel":
			return {"power": 3.0}
		"color_ramp":
			return {"color_a": "#141820", "color_b": "#DCE8F2", "pos_a": 0.15, "pos_b": 0.85}
		"mix_color":
			return {"mode": "mix", "fac": 0.5, "color_a": "#808080", "color_b": "#FFFFFF"}
		"math":
			return {"op": "multiply", "a": 0.5, "b": 0.5}
		"value":
			return {"value": 0.5}
		"rgb":
			return {"color": "#B8BCC2"}
		"uv_mapping":
			return {"scale_x": 1.0, "scale_y": 1.0, "offset_x": 0.0, "offset_y": 0.0, "space": "uv"}
		"normal_map":
			return {"strength": 1.0}
	return {}


func arrange_nodes() -> void:
	var nodes: Array = _graph.get("nodes", [])
	var col_map := {
		"uv_mapping": 0, "value": 0, "rgb": 0, "fresnel": 0,
		"image_texture": 1, "noise_texture": 1, "checker_texture": 1, "voronoi_texture": 1,
		"color_ramp": 2, "mix_color": 2, "math": 2, "normal_map": 2,
		"principled_bsdf": 3,
		"material_output": 4,
	}
	var col_y: Dictionary = {}
	for n_var in nodes:
		if not (n_var is Dictionary):
			continue
		var n := n_var as Dictionary
		var col := int(col_map.get(str(n.get("type", "")), 1))
		var y := float(col_y.get(col, 24.0))
		n["pos"] = [20.0 + float(col) * 235.0, y]
		col_y[col] = y + 185.0
	_layout_cards()
	fit_view()
	graph_changed.emit(graph())


func fit_view() -> void:
	var nodes: Array = _graph.get("nodes", [])
	if nodes.is_empty() or _canvas == null or _canvas.size.x < 40.0:
		_pan = Vector2(18.0, 24.0)
		_zoom = 0.92
		_layout_cards()
		_queue_canvas_redraw()
		return
	var min_p := Vector2(INF, INF)
	var max_p := Vector2(-INF, -INF)
	for n_var in nodes:
		if not (n_var is Dictionary):
			continue
		var n := n_var as Dictionary
		var p := _node_pos(n)
		var nid := str(n.get("id", ""))
		var card: Control = _cards.get(nid)
		var sz := card.size if card != null and card.size.x > 10.0 else Vector2(210.0, 180.0)
		min_p = min_p.min(p)
		max_p = max_p.max(p + sz)
	var bounds := max_p - min_p
	var pad := Vector2(36.0, 36.0)
	var scale_x := (_canvas.size.x - pad.x) / maxf(120.0, bounds.x)
	var scale_y := (_canvas.size.y - pad.y) / maxf(120.0, bounds.y)
	_zoom = clampf(minf(scale_x, scale_y), 0.50, 1.15)
	var center_world := (min_p + max_p) * 0.5
	_pan = _canvas.size * 0.5 - center_world * _zoom
	_layout_cards()
	_queue_canvas_redraw()


func _node_pos(n: Dictionary) -> Vector2:
	var raw: Variant = n.get("pos", [20.0, 20.0])
	if raw is Array and (raw as Array).size() >= 2:
		return Vector2(float(raw[0]), float(raw[1]))
	return Vector2(20.0, 20.0)


func _rebuild_cards() -> void:
	if _node_layer == null:
		return
	for child in _node_layer.get_children():
		_node_layer.remove_child(child)
		child.queue_free()
	_cards.clear()
	_input_ports.clear()
	_output_ports.clear()
	_port_meta.clear()

	for n_var in _graph.get("nodes", []):
		if not (n_var is Dictionary):
			continue
		_create_node_card(n_var as Dictionary)
	call_deferred("_layout_cards")
	_queue_canvas_redraw()


func _create_node_card(node_data: Dictionary) -> void:
	var nid := str(node_data.get("id", ""))
	var nt := str(node_data.get("type", ""))
	var meta: Dictionary = NODE_META.get(nt, {})
	if nid == "" or meta.is_empty():
		return

	var card := PanelContainer.new()
	card.name = "Node_" + nid
	card.custom_minimum_size = Vector2(float(meta.get("width", 190.0)), 0.0)
	card.add_theme_stylebox_override("panel", Kit.flat_style(
		Color(0.11, 0.115, 0.125, 0.96), Kit.R_FLOAT, Color(0.24, 0.26, 0.30, 0.9), 1))

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	card.add_child(col)

	# Draggable colored Blender-style header bar
	var header_panel := PanelContainer.new()
	var hdr_col: Color = meta.get("header", Color(0.22, 0.24, 0.28))
	header_panel.add_theme_stylebox_override("panel", Kit.style_with_margins(
		hdr_col, 4, Color(0, 0, 0, 0), 0, Vector4(8, 3, 4, 3)))
	header_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	header_panel.gui_input.connect(_on_node_header_input.bind(nid))
	col.add_child(header_panel)

	var hdr_row := HBoxContainer.new()
	hdr_row.add_theme_constant_override("separation", 4)
	header_panel.add_child(hdr_row)
	var title := Kit.label(str(node_data.get("title", meta.get("title", nt))), 11, Color(0.95, 0.96, 0.98), 600)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hdr_row.add_child(title)

	if nt not in ["material_output", "principled_bsdf"]:
		var del_btn := Kit.text_button("×", "", false, true)
		del_btn.custom_minimum_size = Vector2(24.0, 22.0)
		del_btn.pressed.connect(_delete_node.bind(nid))
		hdr_row.add_child(del_btn)

	# Outputs row(s)
	var outputs: Array = meta.get("outputs", [])
	for o in outputs:
		var pname := str(o[0])
		var ptype := str(o[1])
		_add_port_row(col, nid, pname, ptype, false)

	# Inputs row(s)
	var inputs: Array = meta.get("inputs", [])
	for inp in inputs:
		var pname := str(inp[0])
		var ptype := str(inp[1])
		_add_port_row(col, nid, pname, ptype, true)

	# Inline parameter editors
	_add_inline_controls(col, node_data)

	_node_layer.add_child(card)
	_cards[nid] = card


func _add_port_row(parent: VBoxContainer, nid: String, pname: String, ptype: String, is_input: bool) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.custom_minimum_size.y = 28.0
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.gui_input.connect(_on_port_row_input.bind(row, nid, pname, ptype, is_input))
	parent.add_child(row)

	var dot_col: Color = PORT_TYPES.get(ptype, Color.WHITE)
	var socket_dot := Panel.new()
	socket_dot.custom_minimum_size = Vector2(20.0, 20.0)
	socket_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	socket_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	socket_dot.tooltip_text = "%s (%s)" % [pname, ptype]
	socket_dot.add_theme_stylebox_override("panel", Kit.flat_style(dot_col, 10, Color(0.06, 0.06, 0.08), 2))

	var lbl := Kit.label(pname, 10, Kit.TEXT)
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var full_key := "%s:%s" % [nid, pname]
	var meta_key := "%s|%s" % ["in" if is_input else "out", full_key]
	_port_meta[meta_key] = {"node": nid, "port": pname, "type": ptype, "is_input": is_input}
	if is_input:
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		row.add_child(socket_dot)
		row.add_child(lbl)
		_input_ports[full_key] = socket_dot
	else:
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(lbl)
		row.add_child(socket_dot)
		_output_ports[full_key] = socket_dot


func _add_inline_controls(parent: VBoxContainer, node_data: Dictionary) -> void:
	var nid := str(node_data.get("id", ""))
	var nt := str(node_data.get("type", ""))
	var p: Dictionary = node_data.get("params", {})
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 6)
	margin.add_theme_constant_override("margin_right", 6)
	margin.add_theme_constant_override("margin_bottom", 6)
	margin.add_child(box)
	parent.add_child(margin)

	match nt:
		"principled_bsdf":
			_inline_color(box, nid, "albedo_color", "Base", str(p.get("albedo_color", "#B8BCC2")))
			_inline_slider(box, nid, "metallic", "Metallic", float(p.get("metallic", 0.0)), 0.0, 1.0)
			_inline_slider(box, nid, "roughness", "Roughness", float(p.get("roughness", 0.42)), 0.0, 1.0)
			_inline_slider(box, nid, "alpha", "Alpha", float(p.get("alpha", 1.0)), 0.0, 1.0)
			_inline_slider(box, nid, "clearcoat", "Clearcoat", float(p.get("clearcoat", 0.0)), 0.0, 1.0)
			_inline_color(box, nid, "emission_color", "Emission", str(p.get("emission_color", "#000000")))
			_inline_slider(box, nid, "emission_energy", "Emit Power", float(p.get("emission_energy", 0.0)), 0.0, 10.0)
			_inline_toggle(box, nid, "refraction_enabled", "Refraction", bool(p.get("refraction_enabled", false)))
		"image_texture":
			_inline_choice(box, nid, "slot", "Map", [
				"albedo_texture", "normal_texture", "orm_texture",
				"roughness_texture", "metallic_texture", "ao_texture", "emission_texture",
			], str(p.get("slot", "albedo_texture")))
			var path := str(p.get("path", ""))
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 4)
			box.add_child(row)
			var pick := Kit.text_button(path.get_file() if path != "" else "Choose image…", "image", false, true)
			pick.custom_minimum_size = Vector2(0.0, 28.0)
			pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			pick.clip_text = true
			pick.pressed.connect(func() -> void:
				texture_pick_requested.emit(nid, str(p.get("slot", "albedo_texture")))
			)
			row.add_child(pick)
			if path != "":
				var clr := Kit.text_button("×", "", false, true)
				clr.custom_minimum_size = Vector2(26.0, 28.0)
				clr.pressed.connect(func() -> void: set_node_param(nid, "path", ""))
				row.add_child(clr)
		"noise_texture":
			_inline_slider(box, nid, "scale", "Scale", float(p.get("scale", 6.0)), 0.2, 40.0)
			_inline_slider(box, nid, "detail", "Detail", float(p.get("detail", 3)), 1.0, 6.0)
			_inline_slider(box, nid, "contrast", "Contrast", float(p.get("contrast", 1.0)), 0.2, 4.0)
		"checker_texture":
			_inline_slider(box, nid, "scale", "Scale", float(p.get("scale", 6.0)), 1.0, 32.0)
			_inline_color(box, nid, "color1", "Color 1", str(p.get("color1", "#E6E9ED")))
			_inline_color(box, nid, "color2", "Color 2", str(p.get("color2", "#262930")))
		"voronoi_texture":
			_inline_slider(box, nid, "scale", "Scale", float(p.get("scale", 5.0)), 0.5, 32.0)
		"fresnel":
			_inline_slider(box, nid, "power", "Power", float(p.get("power", 3.0)), 0.2, 12.0)
		"color_ramp":
			_inline_color(box, nid, "color_a", "Stop 0", str(p.get("color_a", "#141820")))
			_inline_color(box, nid, "color_b", "Stop 1", str(p.get("color_b", "#DCE8F2")))
			_inline_slider(box, nid, "pos_a", "Low", float(p.get("pos_a", 0.15)), 0.0, 0.95)
			_inline_slider(box, nid, "pos_b", "High", float(p.get("pos_b", 0.85)), 0.05, 1.0)
		"mix_color":
			_inline_choice(box, nid, "mode", "Blend", ["mix", "multiply", "add"], str(p.get("mode", "mix")))
			_inline_slider(box, nid, "fac", "Fac", float(p.get("fac", 0.5)), 0.0, 1.0)
			_inline_color(box, nid, "color_a", "A", str(p.get("color_a", "#808080")))
			_inline_color(box, nid, "color_b", "B", str(p.get("color_b", "#FFFFFF")))
		"math":
			_inline_choice(box, nid, "op", "Op", ["multiply", "add", "subtract", "divide", "power", "invert"], str(p.get("op", "multiply")))
			_inline_slider(box, nid, "a", "A", float(p.get("a", 0.5)), 0.0, 4.0)
			_inline_slider(box, nid, "b", "B", float(p.get("b", 0.5)), 0.0, 4.0)
		"value":
			_inline_slider(box, nid, "value", "Value", float(p.get("value", 0.5)), 0.0, 4.0)
		"rgb":
			_inline_color(box, nid, "color", "Color", str(p.get("color", "#B8BCC2")))
		"uv_mapping":
			_inline_choice(box, nid, "space", "Space", ["uv", "object"], str(p.get("space", "uv")))
			_inline_slider(box, nid, "scale_x", "Scale X", float(p.get("scale_x", 1.0)), 0.1, 12.0)
			_inline_slider(box, nid, "scale_y", "Scale Y", float(p.get("scale_y", 1.0)), 0.1, 12.0)
		"normal_map":
			_inline_slider(box, nid, "strength", "Strength", float(p.get("strength", 1.0)), 0.0, 3.0)


func _inline_slider(parent: VBoxContainer, nid: String, key: String, label_text: String, val: float, mn: float, mx: float) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	parent.add_child(row)
	var lbl := Kit.label(label_text, 9, Kit.TEXT_MUTED)
	lbl.custom_minimum_size.x = 58.0
	row.add_child(lbl)
	var slider := HSlider.new()
	slider.min_value = mn
	slider.max_value = mx
	slider.step = 0.01 if mx <= 2.0 else 0.05
	slider.value = val
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size = Vector2(68.0, 22.0)
	slider.focus_mode = Control.FOCUS_NONE
	var num := Kit.mono_label("%.2f" % val, 9, Kit.TEXT)
	num.custom_minimum_size.x = 34.0
	num.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	slider.value_changed.connect(func(v: float) -> void:
		num.text = "%.2f" % v
		_write_param_live(nid, key, v)
	)
	slider.drag_ended.connect(func(_changed: bool) -> void:
		graph_changed.emit(graph())
	)
	row.add_child(slider)
	row.add_child(num)


func _inline_color(parent: VBoxContainer, nid: String, key: String, label_text: String, hex: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	parent.add_child(row)
	var lbl := Kit.label(label_text, 9, Kit.TEXT_MUTED)
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(lbl)
	var picker := ColorPickerButton.new()
	picker.focus_mode = Control.FOCUS_NONE
	picker.custom_minimum_size = Vector2(44.0, 22.0)
	picker.edit_alpha = false
	picker.color = Color.from_string(hex, Color(0.72, 0.74, 0.76))
	picker.color_changed.connect(func(c: Color) -> void:
		_write_param_live(nid, key, "#" + c.to_html(false).to_upper())
		graph_changed.emit(graph())
	)
	row.add_child(picker)


func _inline_toggle(parent: VBoxContainer, nid: String, key: String, label_text: String, state: bool) -> void:
	var btn := Kit.text_toggle(label_text, "", false)
	btn.button_pressed = state
	btn.custom_minimum_size.y = 26.0
	btn.toggled.connect(func(on: bool) -> void:
		_write_param_live(nid, key, on)
		graph_changed.emit(graph())
	)
	parent.add_child(btn)


func _inline_choice(parent: VBoxContainer, nid: String, key: String, label_text: String, choices: Array, cur: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	parent.add_child(row)
	var lbl := Kit.label(label_text, 9, Kit.TEXT_MUTED)
	lbl.custom_minimum_size.x = 40.0
	row.add_child(lbl)
	var opt := OptionButton.new()
	opt.focus_mode = Control.FOCUS_NONE
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opt.custom_minimum_size.y = 26.0
	opt.add_theme_font_size_override("font_size", 10)
	var sel := 0
	for i in range(choices.size()):
		var c := str(choices[i])
		opt.add_item(c.replace("_texture", "").capitalize(), i)
		opt.set_item_metadata(i, c)
		if c == cur:
			sel = i
	opt.select(sel)
	opt.item_selected.connect(func(idx: int) -> void:
		var chosen := str(opt.get_item_metadata(idx))
		set_node_param(nid, key, chosen)
	)
	row.add_child(opt)


func _write_param_live(nid: String, key: String, value: Variant) -> void:
	for n_var in _graph.get("nodes", []):
		if n_var is Dictionary and str((n_var as Dictionary).get("id", "")) == nid:
			var n := n_var as Dictionary
			var p: Dictionary = n.get("params", {})
			p[key] = value
			n["params"] = p
			return


func _delete_node(nid: String) -> void:
	var nodes: Array = _graph.get("nodes", [])
	for i in range(nodes.size() - 1, -1, -1):
		if str((nodes[i] as Dictionary).get("id", "")) == nid:
			nodes.remove_at(i)
	var links: Array = _graph.get("links", [])
	for i in range(links.size() - 1, -1, -1):
		var l: Dictionary = links[i]
		if str(l.get("from", "")) == nid or str(l.get("to", "")) == nid:
			links.remove_at(i)
	_graph["nodes"] = nodes
	_graph["links"] = links
	_rebuild_cards()
	_sync_badge()
	graph_changed.emit(graph())


func _on_port_row_input(event: InputEvent, row: Control, nid: String, pname: String, ptype: String, is_input: bool) -> void:
	if Kit.is_emulated_mouse(event) or _canvas == null:
		return
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		var canvas_pt := _canvas.get_global_transform().affine_inverse() * (row.get_global_transform() * st.position)
		if st.pressed:
			_begin_port_pointer(nid, pname, ptype, is_input, canvas_pt)
		else:
			_end_port_pointer(nid, pname, ptype, is_input, canvas_pt)
		row.accept_event()
		return
	if event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		var canvas_pt := _canvas.get_global_transform().affine_inverse() * (row.get_global_transform() * sd.position)
		_update_wiring_pointer(canvas_pt)
		row.accept_event()
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			var canvas_pt := _canvas.get_global_transform().affine_inverse() * (row.get_global_transform() * mb.position)
			if mb.pressed:
				_begin_port_pointer(nid, pname, ptype, is_input, canvas_pt)
			else:
				_end_port_pointer(nid, pname, ptype, is_input, canvas_pt)
			row.accept_event()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			_cancel_wiring()
			row.accept_event()
		return
	if event is InputEventMouseMotion and _wiring_pointer_down:
		var mm := event as InputEventMouseMotion
		var canvas_pt := _canvas.get_global_transform().affine_inverse() * (row.get_global_transform() * mm.position)
		_update_wiring_pointer(canvas_pt)
		row.accept_event()


func _begin_port_pointer(nid: String, pname: String, ptype: String, is_input: bool, canvas_pt: Vector2) -> void:
	_pointer_pos = canvas_pt
	if not _wiring_from.is_empty():
		# Second tap completes tap-to-wire cleanly!
		var from_dir := str(_wiring_from.get("dir", "out"))
		if (from_dir == "out" and is_input) or (from_dir == "in" and not is_input):
			_complete_wiring_to(nid, pname)
			_wiring_pointer_down = false
			_wiring_dragged = false
			return
		# Tapping another same-direction port restarts wiring from it cleanly.
	_wiring_pointer_down = true
	_wiring_dragged = false
	_wiring_start_pos = canvas_pt
	_snap_target = {}
	if is_input:
		var links: Array = _graph.get("links", [])
		for i in range(links.size() - 1, -1, -1):
			var l: Dictionary = links[i]
			if str(l.get("to", "")) == nid and str(l.get("to_port", "")) == pname:
				links.remove_at(i)
				_graph["links"] = links
				_wiring_from = {"node": str(l.get("from", "")), "port": str(l.get("from_port", "")), "type": ptype, "dir": "out"}
				_snap_target = _find_snap_port(canvas_pt)
				_sync_badge()
				_queue_canvas_redraw()
				graph_changed.emit(graph())
				return
		_wiring_from = {"node": nid, "port": pname, "type": ptype, "dir": "in"}
	else:
		_wiring_from = {"node": nid, "port": pname, "type": ptype, "dir": "out"}
	_queue_canvas_redraw()


func _update_wiring_pointer(canvas_pt: Vector2) -> void:
	_pointer_pos = canvas_pt
	if _wiring_pointer_down and canvas_pt.distance_to(_wiring_start_pos) > 8.0:
		_wiring_dragged = true
	if not _wiring_from.is_empty():
		_snap_target = _find_snap_port(canvas_pt)
		_queue_canvas_redraw()


func _end_port_pointer(nid: String, pname: String, _ptype: String, is_input: bool, canvas_pt: Vector2) -> void:
	if not _wiring_pointer_down:
		return
	_wiring_pointer_down = false
	_pointer_pos = canvas_pt
	var dragged := _wiring_dragged or canvas_pt.distance_to(_wiring_start_pos) > 8.0
	_wiring_dragged = false
	if dragged:
		var target := _find_snap_port(canvas_pt)
		if not target.is_empty():
			_complete_wiring_to(str(target["node"]), str(target["port"]))
		else:
			_cancel_wiring()
		return
	# Short tap: keep _wiring_from active so user can tap the destination port row,
	# UNLESS user released directly over an opposite port via another pointer path.
	if not _wiring_from.is_empty():
		var from_dir := str(_wiring_from.get("dir", "out"))
		var same_port := str(_wiring_from.get("node", "")) == nid and str(_wiring_from.get("port", "")) == pname
		if not same_port and ((from_dir == "out" and is_input) or (from_dir == "in" and not is_input)):
			_complete_wiring_to(nid, pname)
	_queue_canvas_redraw()


func _cancel_wiring() -> void:
	_wiring_from = {}
	_snap_target = {}
	_wiring_pointer_down = false
	_wiring_dragged = false
	_queue_canvas_redraw()


func _find_snap_port(canvas_pt: Vector2) -> Dictionary:
	if _wiring_from.is_empty():
		return {}
	var from_dir := str(_wiring_from.get("dir", "out"))
	var from_nid := str(_wiring_from.get("node", ""))
	var want_input := from_dir == "out"
	var snap_radius := 38.0 * clampf(_zoom, 0.65, 1.35)
	var best_dist := snap_radius
	var best: Dictionary = {}
	for m_var in _port_meta.values():
		var m := m_var as Dictionary
		if bool(m.get("is_input", false)) != want_input:
			continue
		var nid := str(m.get("node", ""))
		if nid == "" or nid == from_nid:
			continue
		var pname := str(m.get("port", ""))
		var center := _port_center("%s:%s" % [nid, pname], want_input)
		if center == Vector2.INF:
			continue
		var d := canvas_pt.distance_to(center)
		if d <= best_dist:
			best_dist = d
			best = m
	return best


func _complete_wiring_to(dst_nid: String, dst_pname: String) -> void:
	if _wiring_from.is_empty():
		return
	var from_dir := str(_wiring_from.get("dir", "out"))
	var other_nid := str(_wiring_from.get("node", ""))
	var other_port := str(_wiring_from.get("port", ""))
	_wiring_from = {}
	_snap_target = {}
	if other_nid == "" or dst_nid == "" or other_nid == dst_nid:
		_queue_canvas_redraw()
		return
	var src_node := other_nid if from_dir == "out" else dst_nid
	var src_port := other_port if from_dir == "out" else dst_pname
	var dst_node := dst_nid if from_dir == "out" else other_nid
	var dst_port := dst_pname if from_dir == "out" else other_port

	# One link per input socket: replace any existing connection on dst_node:dst_port.
	var links: Array = _graph.get("links", [])
	for i in range(links.size() - 1, -1, -1):
		var l: Dictionary = links[i]
		if str(l.get("to", "")) == dst_node and str(l.get("to_port", "")) == dst_port:
			links.remove_at(i)
	links.append({"from": src_node, "from_port": src_port, "to": dst_node, "to_port": dst_port})
	_graph["links"] = links
	_sync_badge()
	_queue_canvas_redraw()
	graph_changed.emit(graph())


func _on_port_pressed(nid: String, pname: String, ptype: String, is_input: bool) -> void:
	_begin_port_pointer(nid, pname, ptype, is_input, _port_center("%s:%s" % [nid, pname], is_input))
	_wiring_pointer_down = false


func _layout_cards() -> void:
	if _node_layer == null:
		return
	for n_var in _graph.get("nodes", []):
		if not (n_var is Dictionary):
			continue
		var n := n_var as Dictionary
		var nid := str(n.get("id", ""))
		var card: Control = _cards.get(nid)
		if card == null:
			continue
		var p := _node_pos(n)
		card.scale = Vector2(_zoom, _zoom)
		card.position = p * _zoom + _pan
	_queue_canvas_redraw()


func _queue_canvas_redraw() -> void:
	if _canvas != null:
		_canvas.queue_redraw()
	if _wire_overlay != null:
		_wire_overlay.queue_redraw()


func _on_node_header_input(event: InputEvent, nid: String) -> void:
	if Kit.is_emulated_mouse(event):
		return
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			_dragging_node = nid
			_drag_pointer_start = _canvas.get_local_mouse_position()
			for n_var in _graph.get("nodes", []):
				if str((n_var as Dictionary).get("id", "")) == nid:
					_drag_node_start_pos = _node_pos(n_var as Dictionary)
					break
			var card: Control = _cards.get(nid)
			if card != null:
				card.move_to_front()
		elif _dragging_node == nid:
			_dragging_node = ""
			graph_changed.emit(graph())
		return
	if event is InputEventScreenDrag and _dragging_node == nid:
		var delta := (_canvas.get_local_mouse_position() - _drag_pointer_start) / maxf(0.25, _zoom)
		var next_pos := _drag_node_start_pos + delta
		for n_var in _graph.get("nodes", []):
			if str((n_var as Dictionary).get("id", "")) == nid:
				(n_var as Dictionary)["pos"] = [next_pos.x, next_pos.y]
				break
		_layout_cards()
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_dragging_node = nid
				_drag_pointer_start = _canvas.get_local_mouse_position()
				for n_var in _graph.get("nodes", []):
					if str((n_var as Dictionary).get("id", "")) == nid:
						_drag_node_start_pos = _node_pos(n_var as Dictionary)
						break
				var card: Control = _cards.get(nid)
				if card != null:
					card.move_to_front()
			else:
				if _dragging_node == nid:
					_dragging_node = ""
					graph_changed.emit(graph())
	elif event is InputEventMouseMotion and _dragging_node == nid:
		var delta := (_canvas.get_local_mouse_position() - _drag_pointer_start) / maxf(0.25, _zoom)
		var next_pos := _drag_node_start_pos + delta
		for n_var in _graph.get("nodes", []):
			if str((n_var as Dictionary).get("id", "")) == nid:
				(n_var as Dictionary)["pos"] = [next_pos.x, next_pos.y]
				break
		_layout_cards()


func _on_canvas_input(event: InputEvent) -> void:
	if Kit.is_emulated_mouse(event):
		return
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		_pointer_pos = st.position
		if not st.pressed and _wiring_pointer_down:
			var tgt := _find_snap_port(st.position)
			_wiring_pointer_down = false
			_wiring_dragged = false
			if not tgt.is_empty():
				_complete_wiring_to(str(tgt["node"]), str(tgt["port"]))
			else:
				_cancel_wiring()
			return
		if st.pressed and not _wiring_from.is_empty():
			var tgt := _find_snap_port(st.position)
			if not tgt.is_empty():
				_complete_wiring_to(str(tgt["node"]), str(tgt["port"]))
			else:
				_cancel_wiring()
			return
	if event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		_pointer_pos = sd.position
		if _dragging_node != "":
			var delta := (_pointer_pos - _drag_pointer_start) / maxf(0.25, _zoom)
			var next_pos := _drag_node_start_pos + delta
			for n_var in _graph.get("nodes", []):
				if str((n_var as Dictionary).get("id", "")) == _dragging_node:
					(n_var as Dictionary)["pos"] = [next_pos.x, next_pos.y]
					break
			_layout_cards()
		elif not _wiring_from.is_empty():
			_update_wiring_pointer(_pointer_pos)
		else:
			_pan += sd.relative
			_layout_cards()
		return
	if event is InputEventMouseMotion:
		_pointer_pos = (event as InputEventMouseMotion).position
		if _dragging_node != "":
			var delta := (_pointer_pos - _drag_pointer_start) / maxf(0.25, _zoom)
			var next_pos := _drag_node_start_pos + delta
			for n_var in _graph.get("nodes", []):
				if str((n_var as Dictionary).get("id", "")) == _dragging_node:
					(n_var as Dictionary)["pos"] = [next_pos.x, next_pos.y]
					break
			_layout_cards()
		elif _panning:
			_pan += (event as InputEventMouseMotion).relative
			_layout_cards()
		elif not _wiring_from.is_empty():
			_update_wiring_pointer(_pointer_pos)
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		_pointer_pos = mb.position
		if mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and mb.pressed:
			var factor := 1.1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 0.909
			var old_zoom := _zoom
			_zoom = clampf(_zoom * factor, 0.45, 1.5)
			var pivot := mb.position
			_pan = pivot - (pivot - _pan) * (_zoom / old_zoom)
			_layout_cards()
			_canvas.accept_event()
		elif mb.button_index in [MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_LEFT]:
			if mb.pressed:
				if not _wiring_from.is_empty() and mb.button_index == MOUSE_BUTTON_RIGHT:
					_cancel_wiring()
					return
				if mb.button_index == MOUSE_BUTTON_LEFT and not _wiring_from.is_empty():
					var tgt := _find_snap_port(mb.position)
					if not tgt.is_empty():
						_complete_wiring_to(str(tgt["node"]), str(tgt["port"]))
					else:
						_cancel_wiring()
					return
				if mb.button_index == MOUSE_BUTTON_LEFT and _wiring_from.is_empty():
					if _try_disconnect_wire_at(mb.position):
						return
				_panning = true
				_pan_start = mb.position
			else:
				_panning = false
				if _wiring_pointer_down:
					var tgt := _find_snap_port(mb.position)
					_wiring_pointer_down = false
					_wiring_dragged = false
					if not tgt.is_empty():
						_complete_wiring_to(str(tgt["node"]), str(tgt["port"]))
					else:
						_cancel_wiring()
				if _dragging_node != "":
					_dragging_node = ""
					graph_changed.emit(graph())


func _try_disconnect_wire_at(pos: Vector2) -> bool:
	var links: Array = _graph.get("links", [])
	for i in range(links.size() - 1, -1, -1):
		var l: Dictionary = links[i]
		var a := _port_center("%s:%s" % [str(l.get("from", "")), str(l.get("from_port", ""))], false)
		var b := _port_center("%s:%s" % [str(l.get("to", "")), str(l.get("to_port", ""))], true)
		if a == Vector2.INF or b == Vector2.INF:
			continue
		if _point_near_bezier(pos, a, b, 16.0):
			links.remove_at(i)
			_graph["links"] = links
			_sync_badge()
			_queue_canvas_redraw()
			graph_changed.emit(graph())
			return true
	return false


func _point_near_bezier(p: Vector2, a: Vector2, b: Vector2, radius: float) -> bool:
	var span := maxf(40.0, absf(b.x - a.x) * 0.5)
	var c1 := a + Vector2(span, 0.0)
	var c2 := b - Vector2(span, 0.0)
	var prev := a
	for s in range(1, 17):
		var t := float(s) / 16.0
		var u := 1.0 - t
		var pt := a * (u * u * u) + c1 * (3.0 * u * u * t) + c2 * (3.0 * u * t * t) + b * (t * t * t)
		var closest := Geometry2D.get_closest_point_to_segment(p, prev, pt)
		if p.distance_to(closest) <= radius:
			return true
		prev = pt
	return false


func _port_center(key: String, is_input: bool) -> Vector2:
	var dict := _input_ports if is_input else _output_ports
	var btn: Control = dict.get(key)
	if btn == null or not is_instance_valid(btn) or _canvas == null:
		return Vector2.INF
	var rect := btn.get_global_rect()
	var xform := _canvas.get_global_transform().affine_inverse()
	return xform * rect.get_center()


func _draw_canvas() -> void:
	if _canvas == null:
		return
	var r := Rect2(Vector2.ZERO, _canvas.size)
	_canvas.draw_rect(r, Color(0.068, 0.072, 0.080))
	# Blender-style subtle grid
	var step := maxf(16.0, 32.0 * _zoom)
	var ox := fmod(_pan.x, step)
	var oy := fmod(_pan.y, step)
	var minor := Color(1.0, 1.0, 1.0, 0.045)
	var x := ox
	while x < r.size.x:
		_canvas.draw_line(Vector2(x, 0.0), Vector2(x, r.size.y), minor, 1.0)
		x += step
	var y := oy
	while y < r.size.y:
		_canvas.draw_line(Vector2(0.0, y), Vector2(r.size.x, y), minor, 1.0)
		y += step

	# Draw links
	for l_var in _graph.get("links", []):
		if not (l_var is Dictionary):
			continue
		var l := l_var as Dictionary
		var a := _port_center("%s:%s" % [str(l.get("from", "")), str(l.get("from_port", ""))], false)
		var b := _port_center("%s:%s" % [str(l.get("to", "")), str(l.get("to_port", ""))], true)
		if a == Vector2.INF or b == Vector2.INF:
			continue
		var col := _port_color(str(l.get("from", "")), str(l.get("from_port", "")), false)
		_draw_noodle(a, b, col)

	if _wiring_from.is_empty():
		return


func _draw_wire_overlay() -> void:
	if _wire_overlay == null or _wiring_from.is_empty():
		return
	var is_in := str(_wiring_from.get("dir", "out")) == "in"
	var start := _port_center("%s:%s" % [str(_wiring_from.get("node", "")), str(_wiring_from.get("port", ""))], is_in)
	if start == Vector2.INF:
		return
	var col: Color = PORT_TYPES.get(str(_wiring_from.get("type", "float")), Color.WHITE)
	var end_pt := _pointer_pos
	if not _snap_target.is_empty():
		var tgt_in := bool(_snap_target.get("is_input", false))
		var snap_pt := _port_center("%s:%s" % [str(_snap_target.get("node", "")), str(_snap_target.get("port", ""))], tgt_in)
		if snap_pt != Vector2.INF:
			end_pt = snap_pt
			var tgt_col: Color = PORT_TYPES.get(str(_snap_target.get("type", "float")), Color.WHITE)
			_wire_overlay.draw_arc(snap_pt, 14.0, 0.0, TAU, 24, tgt_col, 2.5, true)
			_wire_overlay.draw_circle(snap_pt, 6.0, Color.WHITE)
	_wire_overlay.draw_arc(start, 11.0, 0.0, TAU, 20, col, 2.0, true)
	if is_in:
		_draw_noodle_on(_wire_overlay, end_pt, start, col)
	else:
		_draw_noodle_on(_wire_overlay, start, end_pt, col)


func _draw_noodle(a: Vector2, b: Vector2, color: Color) -> void:
	_draw_noodle_on(_canvas, a, b, color)


func _draw_noodle_on(surface: Control, a: Vector2, b: Vector2, color: Color) -> void:
	if surface == null:
		return
	var span := maxf(40.0, absf(b.x - a.x) * 0.5)
	var c1 := a + Vector2(span, 0.0)
	var c2 := b - Vector2(span, 0.0)
	var pts := PackedVector2Array()
	for i in range(25):
		var t := float(i) / 24.0
		var u := 1.0 - t
		pts.append(a * (u * u * u) + c1 * (3.0 * u * u * t) + c2 * (3.0 * u * t * t) + b * (t * t * t))
	surface.draw_polyline(pts, Color(0.02, 0.02, 0.03, 0.55), 4.4, true)
	surface.draw_polyline(pts, color, 2.4, true)


func _port_color(nid: String, pname: String, is_input: bool) -> Color:
	for n_var in _graph.get("nodes", []):
		if n_var is Dictionary and str((n_var as Dictionary).get("id", "")) == nid:
			var meta: Dictionary = NODE_META.get(str((n_var as Dictionary).get("type", "")), {})
			var list: Array = meta.get("inputs" if is_input else "outputs", [])
			for item in list:
				if str(item[0]) == pname:
					return PORT_TYPES.get(str(item[1]), Color.WHITE)
	return Color.WHITE


func _sync_badge() -> void:
	if _mode_badge == null:
		return
	var procedural := false
	for n_var in _graph.get("nodes", []):
		if n_var is Dictionary and str((n_var as Dictionary).get("type", "")) in [
			"noise_texture", "checker_texture", "voronoi_texture", "fresnel", "color_ramp", "mix_color", "math"
		]:
			procedural = true
			break
	_mode_badge.text = "NODE SHADER (GLSL)" if procedural else "PBR STANDARD"
