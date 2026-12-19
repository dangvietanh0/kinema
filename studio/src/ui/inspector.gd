extends VBoxContainer
## Object properties for the selected scene object.
##
## Fields are created once per selection and then refreshed from the document.
## Dragging a field or slider opens a single history entry, while typed values
## commit as one discrete edit.

signal add_requested
signal color_requested(property: String)
## Material targeting: the payload is {object_id, part_path, surface}.
signal choose_material_requested(target: Dictionary)
signal edit_material_requested(target: Dictionary)
signal collapse_toggled(collapsed: bool)
## The Camera section asks the editor to enter look-through for this object.
signal look_through_requested(camera_id: String)

const NumberFieldScript = preload("res://src/ui/num_field.gd")
const ScrubBarScript = preload("res://src/ui/scrub_bar.gd")
const PhysicsSystemScript = preload("res://src/core/physics_system.gd")
const ParticleSystemScript = preload("res://src/core/particle_system.gd")
const ClothSystemScript = preload("res://src/core/cloth_system.gd")
const EditableMeshScript = preload("res://src/core/editable_mesh.gd")

const DocumentScript = preload("res://src/core/document.gd")
const CameraDofScript = preload("res://src/core/camera_dof.gd")
var doc: DocumentScript = null

var _scroll: ScrollContainer
var _content: VBoxContainer
var _footer: MarginContainer
var _footer_rule: ColorRect
var _actions_row: HBoxContainer
var _badge: Label
var _name_edit: LineEdit
var _header_margin: MarginContainer
var _rule: ColorRect
var _collapse_button: Button
var _scene_authored := false
var _bound := false
var _built_for := ""
var _updating := false
var _fields: Dictionary = {"position": [], "rotation": [], "scale": []}
var _scrubs: Dictionary = {}
var _scrub_values: Dictionary = {}
var _color_button: Button
var _dof_hint: Label
var _key_buttons: Dictionary = {}
var _swatch_value := Color(0.6, 0.6, 0.6)
var _field_drag := false
## Material section state. Surface -1 is the part-level slot ("All").
var _object_material_label: Label
var _object_edit: Button
var _part_material_label: Label
var _part_choose: Button
var _part_edit: Button
var _surface_chips: Array[Button] = []
var _active_surface := -1
var _legacy_visible := false
## The header stays; the fields fold away so the scene list can use the dock.
var collapsed := false
## Section build counter for diagnostics and the smoke suite.
var section_build_count := 0

func _ready() -> void:
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 0)
	_ensure_built()
	_bind()
	_refresh()

func setup(document: Node3D) -> void:
	doc = document
	if not doc.selection_changed.is_connected(_on_selection_changed):
		doc.selection_changed.connect(_on_selection_changed)
	if doc.has_signal("multi_selection_changed") and not doc.multi_selection_changed.is_connected(_on_multi_selection_changed):
		doc.multi_selection_changed.connect(_on_multi_selection_changed)
	if not doc.object_changed.is_connected(_on_object_changed):
		doc.object_changed.connect(_on_object_changed)
	# Value-only refreshes: a transform edit never rebuilds the sections.
	if not doc.transform_changed.is_connected(_on_transform_changed):
		doc.transform_changed.connect(_on_transform_changed)
	if not doc.keyframes_changed.is_connected(_on_keyframes_changed):
		doc.keyframes_changed.connect(_on_keyframes_changed)
	if not doc.scene_changed.is_connected(_on_scene_changed):
		doc.scene_changed.connect(_on_scene_changed)
	if not doc.part_selection_changed.is_connected(_on_part_selection_changed):
		doc.part_selection_changed.connect(_on_part_selection_changed)
	if doc.material_system != null \
			and not doc.material_system.materials_changed.is_connected(_on_materials_changed):
		doc.material_system.materials_changed.connect(_on_materials_changed)
	_refresh()

## Bind the authored scene when it is present, otherwise build the same chrome
## once for direct Script.new() tests.
func _ensure_built() -> void:
	if _content != null:
		return
	if has_node("SectionsScroll"):
		_scene_authored = true
		return
	_build_shell()


func _bind() -> void:
	if _bound:
		return
	_bound = true
	if _scene_authored:
		_header_margin = get_node("%HeaderMargin")
		_badge = get_node("%Badge")
		_collapse_button = get_node("%CollapseButton")
		_rule = get_node("%Rule")
		_scroll = get_node("%SectionsScroll")
		_content = get_node("%Sections")
		_footer_rule = get_node("%FooterRule")
		_footer = get_node("%Footer")
		_actions_row = get_node("%ActionsRow")
		Kit.configure_scroll(_scroll, "vertical")
	if not _collapse_button.pressed.is_connected(_on_collapse_pressed):
		_collapse_button.pressed.connect(_on_collapse_pressed)


func _refresh() -> void:
	_rebuild()


func _on_collapse_pressed() -> void:
	set_collapsed(not collapsed, true)


func _build_shell() -> void:
	var header_margin := MarginContainer.new()
	header_margin.name = "HeaderMargin"
	header_margin.unique_name_in_owner = true
	_header_margin = header_margin
	header_margin.add_theme_constant_override("margin_left", 12)
	header_margin.add_theme_constant_override("margin_right", 12)
	header_margin.add_theme_constant_override("margin_top", 10)
	header_margin.add_theme_constant_override("margin_bottom", 6)
	add_child(header_margin)
	var header := HBoxContainer.new()
	header.name = "Header"
	header.add_theme_constant_override("separation", 6)
	header_margin.add_child(header)
	var title := Kit.section_label("Properties")
	title.name = "Title"
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(title)
	var spacer := Control.new()
	spacer.name = "Spacer"
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)
	_badge = Kit.mono_label("", 9, Kit.TEXT_DIM)
	_badge.name = "Badge"
	_badge.unique_name_in_owner = true
	_badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(_badge)
	_collapse_button = Kit.icon_button("chevron-up", "Collapse object properties", 44, 18)
	_collapse_button.name = "CollapseButton"
	_collapse_button.unique_name_in_owner = true
	header.add_child(_collapse_button)

	var rule := Kit.vsep()
	rule.name = "Rule"
	rule.unique_name_in_owner = true
	_rule = rule
	add_child(rule)

	_scroll = Kit.make_scroll("vertical")
	_scroll.name = "SectionsScroll"
	_scroll.unique_name_in_owner = true
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_scroll)

	var margin := MarginContainer.new()
	margin.name = "SectionsMargin"
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_left", 12)
	margin.add_theme_constant_override("margin_right", 12)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 16)
	_scroll.add_child(margin)

	_content = VBoxContainer.new()
	_content.name = "Sections"
	_content.unique_name_in_owner = true
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_theme_constant_override("separation", 10)
	margin.add_child(_content)

	# Destructive actions stay on screen. Inside the scroll body they could end
	# a few pixels below the viewport on a 900 dp desktop and look clipped.
	_footer_rule = Kit.vsep()
	_footer_rule.name = "FooterRule"
	_footer_rule.unique_name_in_owner = true
	_footer_rule.visible = false
	add_child(_footer_rule)
	_footer = MarginContainer.new()
	_footer.name = "Footer"
	_footer.unique_name_in_owner = true
	_footer.visible = false
	_footer.add_theme_constant_override("margin_left", 12)
	_footer.add_theme_constant_override("margin_right", 12)
	_footer.add_theme_constant_override("margin_top", 8)
	_footer.add_theme_constant_override("margin_bottom", 10)
	add_child(_footer)
	_actions_row = HBoxContainer.new()
	_actions_row.name = "ActionsRow"
	_actions_row.unique_name_in_owner = true
	_actions_row.add_theme_constant_override("separation", 6)
	_footer.add_child(_actions_row)

func set_collapsed(value: bool, emit_signal: bool = false) -> void:
	collapsed = value
	if _rule != null:
		_rule.visible = not value
	if _scroll != null:
		_scroll.visible = not value
	_sync_footer_visibility()
	if _header_margin != null:
		_header_margin.add_theme_constant_override("margin_top", 0 if value else 10)
		_header_margin.add_theme_constant_override("margin_bottom", 0 if value else 6)
	if _collapse_button != null:
		Kit.set_icon(_collapse_button, "chevron-down" if value else "chevron-up")
		_collapse_button.tooltip_text = "Expand object properties" if value else "Collapse object properties"
	if emit_signal:
		collapse_toggled.emit(collapsed)


func _sync_footer_visibility() -> void:
	if _footer == null or _actions_row == null:
		return
	var present := not collapsed and _actions_row.get_child_count() > 0
	_footer.visible = present
	if _footer_rule != null:
		_footer_rule.visible = present


func _on_selection_changed(_id: String) -> void:
	_active_surface = -1
	_rebuild()


func _on_part_selection_changed(_object_id: String, _part_path: String) -> void:
	_active_surface = -1
	_rebuild()


func _on_materials_changed() -> void:
	_rebuild()

func _on_scene_changed() -> void:
	if doc == null:
		return
	if doc.selected_id != _built_for or not doc.nodes.has(_built_for):
		_rebuild()
	elif _built_for != "":
		_refresh_values()
		_refresh_keys()

func _on_multi_selection_changed(_ids: PackedStringArray) -> void:
	_rebuild()


func _on_object_changed(id: String) -> void:
	if id != _built_for:
		return
	_refresh_values()
	_refresh_keys()

func _on_transform_changed(id: String) -> void:
	if id != _built_for:
		return
	_refresh_values()

func _on_keyframes_changed(id: String) -> void:
	if _built_for == "":
		return
	if id != "" and id != _built_for:
		return
	_refresh_keys()

func _rebuild_soon() -> void:
	_rebuild.call_deferred()

func _rebuild() -> void:
	if _content == null:
		return
	section_build_count += 1
	if _field_drag:
		_field_drag = false
	for child in _content.get_children():
		_content.remove_child(child)
		child.queue_free()
	if _actions_row != null:
		for child in _actions_row.get_children():
			_actions_row.remove_child(child)
			child.queue_free()
	_sync_footer_visibility()
	_fields = {"position": [], "rotation": [], "scale": []}
	_scrubs.clear()
	_scrub_values.clear()
	_key_buttons.clear()
	_color_button = null
	_dof_hint = null
	_name_edit = null
	_object_material_label = null
	_object_edit = null
	_part_material_label = null
	_part_choose = null
	_part_edit = null
	_surface_chips.clear()
	_legacy_visible = false
	_built_for = ""
	_badge.text = ""
	_scroll.scroll_vertical = 0

	if doc == null or doc.selected_id == "" or not doc.nodes.has(doc.selected_id):
		_build_empty()
		return
	var obj: Dictionary = doc.get_selected_object()
	if obj.is_empty():
		_build_empty()
		return
	_built_for = str(obj.get("id", ""))
	if doc.selected_ids.size() > 1:
		_badge.text = "%d SELECTED" % doc.selected_ids.size()
		_build_multi_section()
	else:
		_badge.text = "EMPTY PART" if _selected_transform_part() != null else _kind_badge(obj)
	_build_identity(obj)
	_build_transform_section()
	_build_specifics(obj)
	_build_actions()
	_mark_dynamic()
	_refresh_values()
	_refresh_keys()


func _build_multi_section() -> void:
	_content.add_child(Kit.section_label("Multi-selection (%d)" % doc.selected_ids.size()))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_content.add_child(row)
	var grp := Kit.text_button("Group Selected", "folder", true, true)
	grp.custom_minimum_size.y = 44.0
	grp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grp.pressed.connect(func() -> void:
		doc.group_objects(Array(doc.get_selected_ids()), "Group")
	)
	row.add_child(grp)
	var del := Kit.text_button("Delete All", "trash-2", false, true)
	del.custom_minimum_size.y = 44.0
	del.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	del.add_theme_color_override("font_color", Kit.DANGER)
	del.pressed.connect(func() -> void: doc.delete_selected())
	row.add_child(del)
	_content.add_child(Kit.vsep())

func _mark_dynamic() -> void:
	for child in _content.get_children():
		child.add_to_group("runtime_only")
	for child in _actions_row.get_children():
		child.add_to_group("runtime_only")

func _build_empty() -> void:
	var wrap := VBoxContainer.new()
	wrap.add_to_group("runtime_only")
	wrap.alignment = BoxContainer.ALIGNMENT_CENTER
	wrap.add_theme_constant_override("separation", 8)
	wrap.custom_minimum_size.y = 180
	_content.add_child(wrap)
	var icon := Kit.icon("mouse-pointer-click", Kit.TEXT_DIM, 26)
	icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	wrap.add_child(icon)
	var title := Kit.label("Nothing selected", 12, Kit.TEXT_MUTED, 500)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	wrap.add_child(title)
	var hint := Kit.label("Tap an object in the viewport or the scene list to edit its transforms.", 10, Kit.TEXT_DIM)
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	wrap.add_child(hint)
	var add := Kit.text_button("Add object", "plus", false, true)
	add.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	add.pressed.connect(func() -> void: add_requested.emit())
	wrap.add_child(add)

func _build_identity(obj: Dictionary) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_content.add_child(row)

	var icon := Kit.icon(_icon_for(obj), Kit.TEXT_MUTED, 16)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(icon)

	_name_edit = Kit.line_edit("Object name", 13)
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.text = str(obj.get("name", "Object"))
	_name_edit.text_submitted.connect(_on_name_submitted)
	_name_edit.focus_exited.connect(_on_name_focus_lost)
	row.add_child(_name_edit)

## An imported empty part owns a real local transform. While such a part is
## selected the inspector edits it instead of the import root; the root stays
## the document's selected object and keeps the object-level sections.
func _selected_transform_part() -> Node3D:
	if doc == null or doc.selected_part_path == "":
		return null
	if not doc.has_method("is_import_part_transformable"):
		return null
	if not doc.is_import_part_transformable(doc.selected_part_object_id, doc.selected_part_path):
		return null
	return doc.get_import_part_node(doc.selected_part_object_id, doc.selected_part_path)


func _build_transform_section() -> void:
	_content.add_child(Kit.vsep())
	var part := _selected_transform_part()
	if part != null:
		_content.add_child(Kit.section_label("Part transform · " + str(part.name)))
	for channel in doc.CHANNELS:
		var section := VBoxContainer.new()
		section.add_theme_constant_override("separation", 4)
		_content.add_child(section)

		var head := HBoxContainer.new()
		head.add_theme_constant_override("separation", 4)
		section.add_child(head)
		var channel_label := Kit.label(str(doc.CHANNEL_LABELS.get(channel, channel)).to_upper(), Kit.TYPE_CAPTION, Kit.TEXT_MUTED, 600)
		channel_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(channel_label)
		var head_spacer := Control.new()
		head_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(head_spacer)
		if part == null:
			var key_button := Kit.icon_button("diamond-plus", "Key " + channel, 22, 11)
			key_button.pressed.connect(_on_key_channel.bind(channel))
			head.add_child(key_button)
			_key_buttons[channel] = key_button

		# One frame around X/Y/Z reads as a vector row. A flow container keeps
		# three fields across on wide columns and wraps them inside the 240 dp
		# default tree column instead of squeezing any field below 44 dp.
		var fields_frame := PanelContainer.new()
		fields_frame.add_theme_stylebox_override("panel", Kit.flat_style(Kit.SURFACE_2, Kit.R_CONTROL, Kit.CONTROL_BORDER, 1))
		section.add_child(fields_frame)
		var fields := HFlowContainer.new()
		fields.add_theme_constant_override("separation", 0)
		fields_frame.add_child(fields)
		for i in range(3):
			var field = NumberFieldScript.new()
			field.axis = ["X", "Y", "Z"][i]
			# The axis tint is reserved for the viewport gizmo/compass; the
			# inspector badge is a label on a field, so it stays achromatic.
			field.axis_color = Kit.TEXT_MUTED
			field.suffix = ""
			if channel == "position":
				field.step = 0.02
				field.min_value = -10000.0
				field.max_value = 10000.0
			elif channel == "rotation":
				field.step = 0.6
				field.min_value = -3600.0
				field.max_value = 3600.0
			else:
				field.step = 0.01
				field.min_value = 0.01
				field.max_value = 1000.0
			field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			# The frame owns the visible outline; the field is a bare segment.
			field.grouped = true
			fields.add_child(field)
			_fields[channel].append(field)
			field.drag_started.connect(_on_field_drag_started.bind(channel))
			field.drag_ended.connect(_on_field_drag_ended)
			field.value_changed.connect(_on_field_value_changed.bind(channel, i))
			field.text_committed.connect(_on_field_text_committed.bind(channel, i))

	if part == null:
		var key_all := Kit.text_button("Key all transforms", "diamond-plus", false, false)
		key_all.alignment = HORIZONTAL_ALIGNMENT_LEFT
		key_all.pressed.connect(_on_key_all)
		_content.add_child(key_all)
		var cur_loop: String = doc.object_anim_loop(_built_for) if doc != null and doc.has_method("object_anim_loop") else "none"
		_add_option_row("Cycle Loop", ["none", "repeat", "ping_pong"], cur_loop, func(val: String) -> void:
			if doc != null and doc.has_method("set_object_anim_loop"):
				doc.set_object_anim_loop(_built_for, val)
		)
	_content.add_child(Kit.vsep())

func _build_specifics(obj: Dictionary) -> void:
	var kind := str(obj.get("kind", "mesh"))
	if kind == "mesh":
		_build_object_material(obj)
		_build_legacy_material(obj)
		_build_part_material(obj)
		_build_physics_section(obj)
	elif kind == "editable_mesh":
		_build_object_material(obj)
		_build_legacy_material(obj)
		_build_physics_section(obj)
	elif kind == "import":
		_build_object_material(obj)
		_build_part_material(obj)
		_build_import(obj)
		_build_physics_section(obj)
	elif kind == "group":
		_build_group_section(obj)
		_build_physics_section(obj)
	elif kind == "particle":
		_build_particle_section(obj)
	elif kind == "cloth":
		_build_cloth_section(obj)
	elif kind == "force_field":
		_build_force_field_section(obj)
	elif kind == "light":
		_build_light(obj)
	elif kind == "camera":
		_build_camera(obj)
	elif kind == "text" or kind == "text3d":
		_build_text(obj)
		if kind == "text3d":
			_build_object_material(obj)
			_build_legacy_material(obj)
	else:
		var hint := Kit.label("An empty transform. Use it as a motion anchor for other objects.", 11, Kit.TEXT_DIM)
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_content.add_child(hint)
		_build_physics_section(obj)
	_content.add_child(Kit.vsep())


func _build_group_section(obj: Dictionary) -> void:
	var gid := str(obj.get("id", ""))
	var children := doc.child_ids(gid) if doc.has_method("child_ids") else []
	_content.add_child(Kit.section_label("Group (%d items)" % children.size()))
	var ungrp := Kit.text_button("Ungroup", "layers", false, true)
	ungrp.custom_minimum_size.y = 44.0
	ungrp.pressed.connect(func() -> void: doc.ungroup_object(gid))
	_content.add_child(ungrp)


func _build_physics_section(obj: Dictionary) -> void:
	var id := str(obj.get("id", ""))
	var cfg := PhysicsSystemScript.normalize_physics(obj.get("physics", {}))
	_content.add_child(Kit.vsep())
	_content.add_child(Kit.section_label("Physics Simulation"))
	var enabled_btn := Kit.text_toggle("Enable Physics")
	enabled_btn.custom_minimum_size.y = 44.0
	enabled_btn.set_pressed_no_signal(bool(cfg["enabled"]))
	enabled_btn.toggled.connect(func(on: bool) -> void:
		doc.set_object_physics(id, {"enabled": on})
		_rebuild()
	)
	_content.add_child(enabled_btn)
	if not bool(cfg["enabled"]):
		return

	_add_option_row("Body Type", PhysicsSystemScript.BODY_TYPES, str(cfg["body_type"]), func(val: String) -> void:
		doc.set_object_physics(id, {"body_type": val})
		_rebuild()
	)
	_add_option_row("Collider", PhysicsSystemScript.SHAPE_TYPES, str(cfg["shape"]), func(val: String) -> void:
		doc.set_object_physics(id, {"shape": val})
	)

	var r1 := _field_pair()
	_add_num_field(r1, "M", float(cfg["mass"]), 0.01, 10000.0, 0.25, "Mass (kg)", func(v: float) -> void:
		doc.set_object_physics(id, {"mass": v})
	)
	_add_num_field(r1, "F", float(cfg["friction"]), 0.0, 1.0, 0.05, "Friction", func(v: float) -> void:
		doc.set_object_physics(id, {"friction": v})
	)
	_add_num_field(r1, "B", float(cfg["bounce"]), 0.0, 1.0, 0.05, "Bounce / Restitution", func(v: float) -> void:
		doc.set_object_physics(id, {"bounce": v})
	)

	var r2 := _field_pair()
	_add_num_field(r2, "LD", float(cfg["linear_damp"]), 0.0, 10.0, 0.05, "Linear Damping", func(v: float) -> void:
		doc.set_object_physics(id, {"linear_damp": v})
	)
	_add_num_field(r2, "AD", float(cfg["angular_damp"]), 0.0, 10.0, 0.05, "Angular Damping", func(v: float) -> void:
		doc.set_object_physics(id, {"angular_damp": v})
	)
	_add_num_field(r2, "G", float(cfg["gravity_scale"]), -4.0, 4.0, 0.1, "Gravity Scale", func(v: float) -> void:
		doc.set_object_physics(id, {"gravity_scale": v})
	)

	var vel: Vector3 = cfg["initial_velocity"]
	var rv := _field_pair()
	_add_num_field(rv, "Vx", vel.x, -200.0, 200.0, 0.25, "Initial Velocity X", func(v: float) -> void:
		var cur: Vector3 = PhysicsSystemScript.normalize_physics(doc.get_object(id).get("physics", {}))["initial_velocity"]
		cur.x = v
		doc.set_object_physics(id, {"initial_velocity": cur})
	)
	_add_num_field(rv, "Vy", vel.y, -200.0, 200.0, 0.25, "Initial Velocity Y", func(v: float) -> void:
		var cur: Vector3 = PhysicsSystemScript.normalize_physics(doc.get_object(id).get("physics", {}))["initial_velocity"]
		cur.y = v
		doc.set_object_physics(id, {"initial_velocity": cur})
	)
	_add_num_field(rv, "Vz", vel.z, -200.0, 200.0, 0.25, "Initial Velocity Z", func(v: float) -> void:
		var cur: Vector3 = PhysicsSystemScript.normalize_physics(doc.get_object(id).get("physics", {}))["initial_velocity"]
		cur.z = v
		doc.set_object_physics(id, {"initial_velocity": cur})
	)

	var ccd_btn := Kit.text_toggle("Continuous Collision (CCD)")
	ccd_btn.custom_minimum_size.y = 44.0
	ccd_btn.set_pressed_no_signal(bool(cfg["ccd"]))
	ccd_btn.toggled.connect(func(on: bool) -> void: doc.set_object_physics(id, {"ccd": on}))
	_content.add_child(ccd_btn)

	if doc.physics_system != null:
		var world_cfg: Dictionary = doc.physics_system.world_settings()
		var grav: Vector3 = world_cfg.get("gravity", Vector3(0.0, -9.8, 0.0))
		var world_row := _field_pair()
		_add_num_field(world_row, "Gy", grav.y, -50.0, 50.0, 0.2, "World Gravity Y", func(v: float) -> void:
			var g: Vector3 = doc.physics_system.world_settings().get("gravity", Vector3.DOWN)
			g.y = v
			doc.set_physics_world({"gravity": g})
		)
		_add_num_field(world_row, "T", float(world_cfg.get("time_scale", 1.0)), 0.1, 4.0, 0.1, "Simulation Time Scale", func(v: float) -> void:
			doc.set_physics_world({"time_scale": v})
		)
		var gp_btn := Kit.text_toggle("Floor Collider (Y = 0)")
		gp_btn.custom_minimum_size.y = 44.0
		gp_btn.set_pressed_no_signal(bool(world_cfg.get("ground_plane", true)))
		gp_btn.toggled.connect(func(on: bool) -> void:
			doc.set_physics_world({"ground_plane": on})
		)
		_content.add_child(gp_btn)
		_build_physics_joints(id)

		var sim_row := HBoxContainer.new()
		sim_row.add_theme_constant_override("separation", 4)
		_content.add_child(sim_row)
		var sim_active: bool = doc.physics_system.is_simulating()
		var sim_btn := Kit.text_toggle("Simulating" if sim_active else "Run Sim", "play" if not sim_active else "pause")
		sim_btn.custom_minimum_size.y = 44.0
		sim_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sim_btn.set_pressed_no_signal(sim_active)
		sim_btn.toggled.connect(func(on: bool) -> void:
			if on:
				doc.physics_system.start_simulation()
			else:
				doc.physics_system.stop_simulation(true)
			_rebuild()
		)
		sim_row.add_child(sim_btn)
		var reset_btn := Kit.text_button("Reset", "rotate-ccw", false, true)
		reset_btn.custom_minimum_size.y = 44.0
		reset_btn.pressed.connect(func() -> void:
			doc.physics_system.reset_simulation()
		)
		sim_row.add_child(reset_btn)

		var bake_btn := Kit.text_button("Bake Physics to Keyframes", "sparkles", true, true)
		bake_btn.custom_minimum_size.y = 44.0
		bake_btn.pressed.connect(func() -> void:
			# The bake is asynchronous (it waits real physics ticks). Disable the
			# button so a second tap cannot start an overlapping bake; the
			# completion signal rebuilds the section when it lands.
			bake_btn.disabled = true
			bake_btn.text = "Baking…"
			doc.physics_system.bake_to_keyframes(0.0, doc.duration)
		)
		if not doc.physics_system.bake_finished.is_connected(_on_physics_bake_finished):
			doc.physics_system.bake_finished.connect(_on_physics_bake_finished)
		_content.add_child(bake_btn)


func _on_physics_bake_finished(_result: Dictionary) -> void:
	# Deferred because a refusal emits synchronously from inside the button's
	# pressed handler.
	_rebuild.call_deferred()


func _build_physics_joints(id: String) -> void:
	if doc == null or doc.physics_system == null:
		return
	var related: Array = []
	for raw in doc.physics_system.joints():
		var j := raw as Dictionary
		if str(j.get("body_a", "")) == id or str(j.get("body_b", "")) == id:
			related.append(j)
	_content.add_child(Kit.section_label("Joints"))
	for raw in related:
		var j := raw as Dictionary
		var jid := str(j.get("id", ""))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		_content.add_child(row)
		var kind_opt := OptionButton.new()
		kind_opt.custom_minimum_size = Vector2(88, 44)
		for i in range(PhysicsSystemScript.JOINT_TYPES.size()):
			kind_opt.add_item(str(PhysicsSystemScript.JOINT_TYPES[i]).capitalize(), i)
		var kind_idx := PhysicsSystemScript.JOINT_TYPES.find(str(j.get("type", "pin")))
		if kind_idx >= 0:
			kind_opt.select(kind_idx)
		kind_opt.item_selected.connect(func(idx: int) -> void:
			if idx >= 0 and idx < PhysicsSystemScript.JOINT_TYPES.size():
				doc.update_physics_joint(jid, {"type": PhysicsSystemScript.JOINT_TYPES[idx]})
		)
		row.add_child(kind_opt)
		var other_id := str(j.get("body_b", "")) if str(j.get("body_a", "")) == id \
			else str(j.get("body_a", ""))
		var other_name := "World"
		if other_id != "" and not doc.get_object(other_id).is_empty():
			other_name = str(doc.get_object(other_id).get("name", other_id))
		var name_label := Kit.label("→ " + other_name, 11, Kit.TEXT_MUTED)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.add_child(name_label)
		var del := Kit.icon_button("trash-2", "Delete joint", 44, 14)
		del.pressed.connect(func() -> void:
			doc.delete_physics_joint(jid)
			_rebuild()
		)
		row.add_child(del)

	# Only physics-enabled objects can be joint partners; the world (no body)
	# remains available for pinning a single body in place.
	var partner_ids: Array[String] = []
	var partner_labels: Array[String] = ["World"]
	for obj in doc.objects:
		var oid := str(obj.get("id", ""))
		if oid == id:
			continue
		var cfg := PhysicsSystemScript.normalize_physics(obj.get("physics", {}))
		if bool(cfg.get("enabled", false)):
			partner_ids.append(oid)
			partner_labels.append(str(obj.get("name", oid)))
	var add_row := HBoxContainer.new()
	add_row.add_theme_constant_override("separation", 4)
	_content.add_child(add_row)
	var new_type := OptionButton.new()
	new_type.custom_minimum_size = Vector2(88, 44)
	for i in range(PhysicsSystemScript.JOINT_TYPES.size()):
		new_type.add_item(str(PhysicsSystemScript.JOINT_TYPES[i]).capitalize(), i)
	add_row.add_child(new_type)
	var partner_opt := OptionButton.new()
	partner_opt.custom_minimum_size.y = 44
	partner_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in range(partner_labels.size()):
		partner_opt.add_item(partner_labels[i], i)
	add_row.add_child(partner_opt)
	var add_btn := Kit.text_button("Add", "plus", false, true)
	add_btn.custom_minimum_size = Vector2(64, 44)
	add_btn.tooltip_text = "Add a joint from this body"
	add_btn.pressed.connect(func() -> void:
		var kind: String = str(PhysicsSystemScript.JOINT_TYPES[
			clampi(new_type.selected, 0, PhysicsSystemScript.JOINT_TYPES.size() - 1)])
		var partner := ""
		if not partner_ids.is_empty() and partner_opt.selected > 0:
			partner = partner_ids[clampi(partner_opt.selected - 1, 0, partner_ids.size() - 1)]
		doc.add_physics_joint(kind, id, partner)
		_rebuild()
	)
	add_row.add_child(add_btn)


func _build_particle_section(obj: Dictionary) -> void:
	var id := str(obj.get("id", ""))
	var cfg := ParticleSystemScript.normalize_particle(obj.get("particle", {}))
	_content.add_child(Kit.section_label("Particle System"))

	_add_option_row("Preset", ParticleSystemScript.PRESET_IDS, str(cfg["preset"]), func(val: String) -> void:
		doc.set_object_particle(id, {"preset": val})
		_rebuild()
	)
	_add_option_row("Shape", ParticleSystemScript.EMITTER_SHAPES, str(cfg["emitter_shape"]), func(val: String) -> void:
		doc.set_object_particle(id, {"emitter_shape": val})
	)
	_add_option_row("Mesh", ParticleSystemScript.MESH_SHAPES, str(cfg["mesh_shape"]), func(val: String) -> void:
		doc.set_object_particle(id, {"mesh_shape": val})
	)
	_add_option_row("Blend", ParticleSystemScript.BLEND_MODES, str(cfg["blend_mode"]), func(val: String) -> void:
		doc.set_object_particle(id, {"blend_mode": val})
	)

	var r1 := _field_pair()
	_add_num_field(r1, "Rate", float(cfg["rate"]), 0.0, 1000.0, 1.0, "Emit Rate /s", func(v: float) -> void:
		doc.set_object_particle(id, {"rate": v})
	)
	_add_num_field(r1, "Max", float(cfg["max_particles"]), 1.0, 2000.0, 10.0, "Max Particles", func(v: float) -> void:
		doc.set_object_particle(id, {"max_particles": int(roundi(v))})
	)
	_add_num_field(r1, "Burst", float(cfg["burst_count"]), 0.0, 2000.0, 5.0, "Burst Count", func(v: float) -> void:
		doc.set_object_particle(id, {"burst_count": int(roundi(v))})
	)

	var r2 := _field_pair()
	_add_num_field(r2, "L-", float(cfg["lifetime_min"]), 0.05, 60.0, 0.05, "Min Lifetime (s)", func(v: float) -> void:
		doc.set_object_particle(id, {"lifetime_min": v})
	)
	_add_num_field(r2, "L+", float(cfg["lifetime_max"]), 0.05, 60.0, 0.05, "Max Lifetime (s)", func(v: float) -> void:
		doc.set_object_particle(id, {"lifetime_max": v})
	)
	_add_num_field(r2, "Rad", float(cfg["shape_radius"]), 0.0, 50.0, 0.05, "Emitter Radius", func(v: float) -> void:
		doc.set_object_particle(id, {"shape_radius": v})
	)

	var r3 := _field_pair()
	_add_num_field(r3, "V-", float(cfg["initial_speed_min"]), 0.0, 200.0, 0.1, "Min Speed", func(v: float) -> void:
		doc.set_object_particle(id, {"initial_speed_min": v})
	)
	_add_num_field(r3, "V+", float(cfg["initial_speed_max"]), 0.0, 200.0, 0.1, "Max Speed", func(v: float) -> void:
		doc.set_object_particle(id, {"initial_speed_max": v})
	)
	_add_num_field(r3, "Spr", float(cfg["spread_deg"]), 0.0, 180.0, 2.0, "Spread (deg)", func(v: float) -> void:
		doc.set_object_particle(id, {"spread_deg": v})
	)

	var grav: Vector3 = cfg["gravity"]
	var r4 := _field_pair()
	_add_num_field(r4, "Gy", grav.y, -50.0, 50.0, 0.2, "Gravity Y", func(v: float) -> void:
		var g: Vector3 = ParticleSystemScript.normalize_particle(doc.get_object(id).get("particle", {}))["gravity"]
		g.y = v
		doc.set_object_particle(id, {"gravity": g})
	)
	_add_num_field(r4, "Drag", float(cfg["drag"]), 0.0, 20.0, 0.05, "Air Drag", func(v: float) -> void:
		doc.set_object_particle(id, {"drag": v})
	)
	_add_num_field(r4, "Turb", float(cfg["turbulence_strength"]), 0.0, 50.0, 0.1, "Turbulence", func(v: float) -> void:
		doc.set_object_particle(id, {"turbulence_strength": v})
	)

	var r5 := _field_pair()
	_add_num_field(r5, "S0", float(cfg["size_start"]), 0.005, 20.0, 0.02, "Start Size", func(v: float) -> void:
		doc.set_object_particle(id, {"size_start": v})
	)
	_add_num_field(r5, "S1", float(cfg["size_end"]), 0.0, 20.0, 0.02, "End Size", func(v: float) -> void:
		doc.set_object_particle(id, {"size_end": v})
	)
	_add_num_field(r5, "Em", float(cfg["emission_energy"]), 0.0, 16.0, 0.1, "Emission Energy", func(v: float) -> void:
		doc.set_object_particle(id, {"emission_energy": v})
	)

	for toggle_pair in [
		["World Space", "world_space"],
		["Collide Ground", "collide_ground"],
		["Collide Scene", "collide_scene"],
		["Use Force Fields", "use_force_fields"],
	]:
		var key := str(toggle_pair[1])
		var tb := Kit.text_toggle(str(toggle_pair[0]))
		tb.custom_minimum_size.y = 44.0
		tb.set_pressed_no_signal(bool(cfg[key]))
		tb.toggled.connect(func(on: bool) -> void: doc.set_object_particle(id, {key: on}))
		_content.add_child(tb)


func _build_cloth_section(obj: Dictionary) -> void:
	var id := str(obj.get("id", ""))
	var cfg := ClothSystemScript.normalize_cloth(obj.get("cloth", {}))
	_content.add_child(Kit.section_label("Cloth Simulation"))
	_add_option_row("Pin", ClothSystemScript.PIN_PRESETS, str(cfg["pin_preset"]), func(val: String) -> void:
		doc.set_object_cloth(id, {"pin_preset": val})
	)
	var r1 := _field_pair()
	_add_num_field(r1, "C", float(cfg["cols"]), 4.0, 32.0, 1.0, "Columns", func(v: float) -> void:
		doc.set_object_cloth(id, {"cols": int(roundi(v))})
	)
	_add_num_field(r1, "R", float(cfg["rows"]), 4.0, 32.0, 1.0, "Rows", func(v: float) -> void:
		doc.set_object_cloth(id, {"rows": int(roundi(v))})
	)
	_add_num_field(r1, "St", float(cfg["stiffness"]), 0.05, 1.0, 0.02, "Structural Stiffness", func(v: float) -> void:
		doc.set_object_cloth(id, {"stiffness": v})
	)
	_add_num_field(r1, "Bd", float(cfg["bend_stiffness"]), 0.0, 1.0, 0.02, "Bend Stiffness", func(v: float) -> void:
		doc.set_object_cloth(id, {"bend_stiffness": v})
	)
	var r2 := _field_pair()
	_add_num_field(r2, "W", float(cfg["width"]), 0.2, 20.0, 0.1, "Width", func(v: float) -> void:
		doc.set_object_cloth(id, {"width": v})
	)
	_add_num_field(r2, "H", float(cfg["height"]), 0.2, 20.0, 0.1, "Height", func(v: float) -> void:
		doc.set_object_cloth(id, {"height": v})
	)
	_add_num_field(r2, "D", float(cfg["damping"]), 0.0, 0.5, 0.005, "Damping", func(v: float) -> void:
		doc.set_object_cloth(id, {"damping": v})
	)
	var gravity: Vector3 = cfg["gravity"]
	var rg := _field_pair()
	_add_num_field(rg, "Gy", gravity.y, -50.0, 50.0, 0.2, "Gravity Y", func(v: float) -> void:
		var g: Vector3 = ClothSystemScript.normalize_cloth(doc.get_object(id).get("cloth", {}))["gravity"]
		g.y = v
		doc.set_object_cloth(id, {"gravity": g})
	)
	_add_num_field(rg, "Sub", float(cfg["substeps"]), 1.0, 12.0, 1.0, "Solver Substeps", func(v: float) -> void:
		doc.set_object_cloth(id, {"substeps": int(roundi(v))})
	)
	_add_num_field(rg, "Rgh", float(cfg["roughness"]), 0.0, 1.0, 0.05, "Roughness", func(v: float) -> void:
		doc.set_object_cloth(id, {"roughness": v})
	)
	var wind: Vector3 = cfg["wind"]
	var rw := _field_pair()
	_add_num_field(rw, "Wx", wind.x, -30.0, 30.0, 0.1, "Wind X", func(v: float) -> void:
		var w: Vector3 = ClothSystemScript.normalize_cloth(doc.get_object(id).get("cloth", {}))["wind"]
		w.x = v
		doc.set_object_cloth(id, {"wind": w})
	)
	_add_num_field(rw, "Wz", wind.z, -30.0, 30.0, 0.1, "Wind Z", func(v: float) -> void:
		var w: Vector3 = ClothSystemScript.normalize_cloth(doc.get_object(id).get("cloth", {}))["wind"]
		w.z = v
		doc.set_object_cloth(id, {"wind": w})
	)
	_add_num_field(rw, "Tb", float(cfg["wind_turbulence"]), 0.0, 10.0, 0.1, "Turbulence", func(v: float) -> void:
		doc.set_object_cloth(id, {"wind_turbulence": v})
	)
	for toggle_pair in [
		["Collide Ground", "collide_ground"],
		["Collide Scene", "collide_scene"],
		["Use Force Fields", "use_force_fields"],
	]:
		var key := str(toggle_pair[1])
		var tb := Kit.text_toggle(str(toggle_pair[0]))
		tb.custom_minimum_size.y = 44.0
		tb.set_pressed_no_signal(bool(cfg[key]))
		tb.toggled.connect(func(on: bool) -> void: doc.set_object_cloth(id, {key: on}))
		_content.add_child(tb)
	var color_row := HBoxContainer.new()
	color_row.add_theme_constant_override("separation", 6)
	_content.add_child(color_row)
	var color_label := Kit.label("Color", 11, Kit.TEXT_MUTED)
	color_label.custom_minimum_size.x = 68.0
	color_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	color_row.add_child(color_label)
	var color_edit := Kit.line_edit("#C8D0DC")
	color_edit.text = str(cfg["color"])
	color_edit.custom_minimum_size = Vector2(0, 44)
	color_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	color_edit.text_submitted.connect(func(t: String) -> void:
		doc.set_object_cloth(id, {"color": t})
	)
	color_row.add_child(color_edit)


func _build_force_field_section(obj: Dictionary) -> void:
	var id := str(obj.get("id", ""))
	var cfg := PhysicsSystemScript.normalize_force_field(obj.get("force_field", {}))
	_content.add_child(Kit.section_label("Force Field"))
	_add_option_row("Field", PhysicsSystemScript.FORCE_FIELD_TYPES, str(cfg["field_type"]), func(val: String) -> void:
		doc.set_object_force_field(id, {"field_type": val})
	)
	var r := _field_pair()
	_add_num_field(r, "F", float(cfg["strength"]), -100.0, 100.0, 0.5, "Strength", func(v: float) -> void:
		doc.set_object_force_field(id, {"strength": v})
	)
	_add_num_field(r, "R", float(cfg["radius"]), 0.0, 100.0, 0.5, "Radius", func(v: float) -> void:
		doc.set_object_force_field(id, {"radius": v})
	)
	_add_num_field(r, "T", float(cfg["turbulence"]), 0.0, 10.0, 0.1, "Turbulence", func(v: float) -> void:
		doc.set_object_force_field(id, {"turbulence": v})
	)


func _add_option_row(label_text: String, choices: Array, current: String, on_pick: Callable) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_content.add_child(row)
	var lbl := Kit.label(label_text, 11, Kit.TEXT_MUTED)
	lbl.custom_minimum_size.x = 68.0
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(lbl)
	var opt := OptionButton.new()
	opt.custom_minimum_size.y = 44.0
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in range(choices.size()):
		opt.add_item(str(choices[i]).replace("_", " ").capitalize(), i)
	var sel := choices.find(current)
	if sel >= 0:
		opt.select(sel)
	opt.item_selected.connect(func(idx: int) -> void:
		if idx >= 0 and idx < choices.size():
			on_pick.call(str(choices[idx]))
	)
	row.add_child(opt)


func _field_pair() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	_content.add_child(row)
	return row


func _add_num_field(parent: Control, axis: String, val: float, mn: float, mx: float, st: float, tip: String, on_commit: Callable) -> void:
	var f = NumberFieldScript.new()
	f.axis = axis
	f.min_value = mn
	f.max_value = mx
	f.step = st
	f.value = val
	f.custom_minimum_size = Vector2(64, 44)
	f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	f.tooltip_text = tip
	f.text_committed.connect(on_commit)
	parent.add_child(f)

func _build_object_material(obj: Dictionary) -> void:
	_content.add_child(Kit.section_label("Object material"))
	var id := str(obj.get("material_id", ""))
	var record: Dictionary = doc.material_system.get_material(id) if doc.material_system != null and id != "" else {}
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_content.add_child(row)
	var swatch := PanelContainer.new()
	swatch.custom_minimum_size = Vector2(22, 22)
	swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var color := Color.from_string(str(record.get("albedo_color", "#3A3A3A")), Kit.SURFACE_3) if not record.is_empty() else Color(0, 0, 0, 0)
	swatch.add_theme_stylebox_override("panel", Kit.flat_style(color, Kit.R_CONTROL, Kit.CONTROL_BORDER, 1))
	row.add_child(swatch)
	_object_material_label = Kit.label(str(record.get("name", "")) if not record.is_empty() else "Legacy colour",
		12, Kit.TEXT_MUTED)
	_object_material_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_object_material_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_object_material_label)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	_content.add_child(actions)
	# One handoff, never a modal: the Shading workspace owns choosing,
	# creating and editing library materials.
	_object_edit = Kit.text_button(
		"Edit in Shading" if not record.is_empty() else "Choose in Shading", "", false, false)
	_object_edit.custom_minimum_size = Vector2(96.0, 44.0)
	_object_edit.tooltip_text = "Open this material in the Shading workspace." if not record.is_empty() \
		else "Choose or create a material in the Shading workspace."
	_object_edit.pressed.connect(func() -> void: _request_material(true, "", -1))
	actions.add_child(_object_edit)
	if not record.is_empty():
		var object_clear := Kit.icon_button("x", "Clear object material", 44, 14)
		object_clear.pressed.connect(func() -> void: _clear_material("", -1))
		actions.add_child(object_clear)

func _build_legacy_material(obj: Dictionary) -> void:
	# Legacy primitive controls only stand in when no library material reaches
	# the object root. Assigning a material replaces the legacy look.
	var resolved := ""
	if doc.material_system != null:
		resolved = doc.material_system.resolve_assignment(str(obj.get("id", "")), "", -1)
	if resolved != "":
		return
	_legacy_visible = true
	_content.add_child(Kit.section_label("Legacy look"))
	_build_color_row("Base color", "color", str(obj.get("color", "#AAB2BF")))
	_add_scrub("Roughness", "roughness", 0.0, 1.0)
	_add_scrub("Metallic", "metallic", 0.0, 1.0)

func _build_part_material(obj: Dictionary) -> void:
	var object_id := str(obj.get("id", ""))
	if doc.selected_part_object_id != object_id or doc.selected_part_path == "":
		return
	var part_path := doc.selected_part_path
	var part_name := part_path.get_file()
	_content.add_child(Kit.vsep())
	_content.add_child(Kit.section_label("Part material"))
	var root: Node3D = doc.nodes.get(object_id)
	var node: Node3D = root.get_node_or_null(NodePath(part_path)) if root != null else null
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null \
			and doc.material_system != null and doc.material_system.can_assign_part(object_id, part_path):
		var mesh_instance := node as MeshInstance3D
		_part_material_label = Kit.label("Part · " + part_name, 12, Kit.TEXT_MUTED)
		_content.add_child(_part_material_label)
		var actions := HBoxContainer.new()
		actions.add_theme_constant_override("separation", 6)
		_content.add_child(actions)
		_part_choose = Kit.text_button("Choose", "", false, false)
		_part_choose.custom_minimum_size = Vector2(96.0, 44.0)
		_part_choose.pressed.connect(func() -> void: _request_material(false, part_path, _active_surface))
		actions.add_child(_part_choose)
		_part_edit = Kit.text_button("Edit", "", false, false)
		_part_edit.custom_minimum_size = Vector2(96.0, 44.0)
		var current: String = doc.material_system.resolve_assignment(object_id, part_path, _active_surface) \
			if doc.material_system != null else ""
		_part_edit.disabled = current == ""
		_part_edit.pressed.connect(func() -> void: _request_material(true, part_path, _active_surface))
		actions.add_child(_part_edit)
		if current != "":
			var part_clear := Kit.icon_button("x", "Clear part material", 44, 14)
			part_clear.pressed.connect(func() -> void: _clear_material(part_path, _active_surface))
			actions.add_child(part_clear)
		if mesh_instance.mesh.get_surface_count() > 1:
			var chips := HBoxContainer.new()
			chips.add_theme_constant_override("separation", 6)
			_content.add_child(chips)
			_add_surface_chip(chips, "All", -1)
			for surface in range(mesh_instance.mesh.get_surface_count()):
				_add_surface_chip(chips, str(surface), surface)
	else:
		_part_material_label = Kit.label(
			"Part · %s · No mesh. Materials apply at the object level." % part_name,
			11, Kit.TEXT_DIM)
		_part_material_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_content.add_child(_part_material_label)

func _add_surface_chip(parent: HBoxContainer, text_value: String, surface: int) -> void:
	var chip := Kit.text_button(text_value, "", false, true)
	chip.custom_minimum_size = Vector2(44.0, 44.0)
	chip.toggle_mode = true
	chip.button_pressed = surface == _active_surface
	chip.pressed.connect(func() -> void:
		_active_surface = surface
		_rebuild()
	)
	parent.add_child(chip)
	_surface_chips.append(chip)

func _request_material(edit: bool, part_path: String, surface: int) -> void:
	var target := {
		"object_id": _built_for,
		"part_path": part_path,
		"surface": surface,
	}
	if edit:
		edit_material_requested.emit(target)
	else:
		choose_material_requested.emit(target)


func _clear_material(part_path: String, surface: int) -> void:
	if doc == null or doc.material_system == null:
		return
	doc.begin_edit("Clear material")
	doc.material_system.clear_material(_built_for, part_path, surface)
	doc.end_edit()
	_rebuild()

func part_material_text() -> String:
	return _part_material_label.text if _part_material_label != null else ""


func object_material_text() -> String:
	return _object_material_label.text if _object_material_label != null else ""


## The single 44 dp Shading handoff for the selected object's material.
func edit_material_button() -> Button:
	return _object_edit


func surface_chips() -> Array[Button]:
	return _surface_chips.duplicate()


func active_surface() -> int:
	return _active_surface


func legacy_visible() -> bool:
	return _legacy_visible

func _build_light(obj: Dictionary) -> void:
	_content.add_child(Kit.section_label("Light"))
	var type_row := HBoxContainer.new()
	type_row.add_theme_constant_override("separation", 6)
	_content.add_child(type_row)
	var type_label := Kit.label("Type", 11, Kit.TEXT_MUTED)
	type_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	type_row.add_child(type_label)
	var lt := str(obj.get("light_type", "directional"))
	var type_opt := OptionButton.new()
	type_opt.focus_mode = Control.FOCUS_NONE
	type_opt.custom_minimum_size = Vector2(120.0, 34.0)
	var types := [["directional", "Directional"], ["omni", "Omni"], ["spot", "Spot"], ["area", "Area Softbox"]]
	var sel_idx := 0
	for i in range(types.size()):
		type_opt.add_item(str(types[i][1]), i)
		type_opt.set_item_metadata(i, str(types[i][0]))
		if str(types[i][0]) == lt:
			sel_idx = i
	type_opt.select(sel_idx)
	type_opt.item_selected.connect(func(idx: int) -> void:
		if doc == null or _built_for == "":
			return
		var chosen := str(type_opt.get_item_metadata(idx))
		doc.begin_edit("Change light type")
		doc.set_light_property(_built_for, "light_type", chosen)
		doc.end_edit()
		_rebuild()
	)
	type_row.add_child(type_opt)
	_build_color_row("Light color", "light_color", str(obj.get("light_color", "#E8E8E8")))
	_add_scrub("Energy", "light_energy", 0.0, 12.0)
	_add_scrub("Shadow opacity", "light_shadow_opacity", 0.0, 1.0)
	_add_scrub("Volumetric light", "light_volumetric", 0.0, 8.0)
	if lt == "omni" or lt == "spot" or lt == "area":
		_add_scrub("Range", "light_range", 0.5, 40.0)
		_add_scrub("Falloff", "light_attenuation", 0.25, 4.0)
	if lt == "spot":
		_add_scrub("Spot angle", "light_spot_angle", 5.0, 85.0)
		_add_scrub("Spot softness", "light_spot_attenuation", 0.1, 4.0)
	elif lt == "area":
		_add_scrub("Panel width", "light_area_width", 0.2, 8.0)
		_add_scrub("Panel height", "light_area_height", 0.2, 8.0)


func _build_text(obj: Dictionary) -> void:
	var is_3d := str(obj.get("kind", "text")) == "text3d"
	_content.add_child(Kit.section_label("3D Text" if is_3d else "Text"))
	var edit := Kit.line_edit("Enter text…")
	edit.text = str(obj.get("text_content", "Prodot"))
	edit.text_changed.connect(func(next_t: String) -> void:
		if not _updating and doc != null and _built_for != "":
			doc.set_text_property(_built_for, "text_content", next_t)
	)
	edit.text_submitted.connect(func(next_t: String) -> void:
		if doc != null and _built_for != "":
			doc.begin_edit("Edit text")
			doc.set_text_property(_built_for, "text_content", next_t)
			doc.end_edit()
	)
	_content.add_child(edit)
	_add_scrub("Size", "text_size", 0.1, 4.0)
	if is_3d:
		_add_scrub("Extrude depth", "text_depth", 0.01, 1.5)
	else:
		_build_color_row("Text color", "color", str(obj.get("color", "#F4F6FA")))
		_add_scrub("Outline", "text_outline", 0.0, 24.0)

	var align_row := HBoxContainer.new()
	align_row.add_theme_constant_override("separation", 4)
	_content.add_child(align_row)
	var cur_align := clampi(int(obj.get("text_align", 1)), 0, 2)
	for pair in [[0, "Left"], [1, "Center"], [2, "Right"]]:
		var btn := Kit.text_button(str(pair[1]), "", false, true)
		btn.toggle_mode = true
		btn.button_pressed = cur_align == int(pair[0])
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0.0, 36.0)
		btn.pressed.connect(func() -> void:
			if doc != null and _built_for != "":
				doc.begin_edit("Text alignment")
				doc.set_text_property(_built_for, "text_align", int(pair[0]))
				doc.end_edit()
				_rebuild()
		)
		align_row.add_child(btn)

	if not is_3d:
		var bb_row := HBoxContainer.new()
		bb_row.add_theme_constant_override("separation", 6)
		_content.add_child(bb_row)
		var bb_lbl := Kit.label("Billboard", 11, Kit.TEXT_MUTED)
		bb_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bb_row.add_child(bb_lbl)
		var bb_opt := OptionButton.new()
		bb_opt.focus_mode = Control.FOCUS_NONE
		bb_opt.custom_minimum_size = Vector2(118.0, 34.0)
		for i_bb in [[0, "Off"], [1, "Face Camera"], [2, "Y-Axis"]]:
			bb_opt.add_item(str(i_bb[1]), int(i_bb[0]))
		bb_opt.select(clampi(int(obj.get("text_billboard", 0)), 0, 2))
		bb_opt.item_selected.connect(func(idx: int) -> void:
			if doc != null and _built_for != "":
				doc.begin_edit("Text billboard")
				doc.set_text_property(_built_for, "text_billboard", idx)
				doc.end_edit()
		)
		bb_row.add_child(bb_opt)

func _build_camera(obj: Dictionary) -> void:
	_content.add_child(Kit.section_label("Camera"))
	_add_scrub("Field of view", "camera_fov", 12.0, 100.0)
	_build_camera_dof(obj)
	# A real view action replaces the old "layout reference only" hint. The
	# viewport header and editor connect this through one signal.
	var look: Button = Kit.text_button("Look through", "camera", true)
	look.custom_minimum_size = Vector2(96.0, 44.0)
	look.tooltip_text = "Look through this camera without making it the scene camera"
	look.pressed.connect(func() -> void: look_through_requested.emit(str(obj.get("id", ""))))
	_content.add_child(look)

func _build_camera_dof(obj: Dictionary) -> void:
	var dof_on := bool(obj.get("dof_enabled", false))
	var toggle := CheckButton.new()
	toggle.name = "DofToggle"
	toggle.text = "Depth of field"
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.custom_minimum_size.y = 44.0
	toggle.button_pressed = dof_on
	toggle.tooltip_text = "Blur what is in front of and behind the focus distance, like a real lens. Seen when looking through this camera and in renders."
	toggle.toggled.connect(func(on: bool) -> void:
		if _updating or doc == null or _built_for == "":
			return
		doc.begin_edit("Depth of field")
		doc.set_camera_property(_built_for, "dof_enabled", on)
		doc.end_edit()
		_rebuild_soon()
	)
	_content.add_child(toggle)
	if not dof_on:
		return
	var id := str(obj.get("id", ""))
	var choices: Array = [""]
	var labels: Array = ["Distance"]
	for other in doc.objects:
		var oid := str(other.get("id", ""))
		if oid == id or oid == "":
			continue
		var okind := str(other.get("kind", ""))
		if okind in ["camera", "light"]:
			continue
		choices.append(oid)
		labels.append(str(other.get("name", oid)))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_content.add_child(row)
	var lbl := Kit.label("Focus on", 11, Kit.TEXT_MUTED)
	lbl.custom_minimum_size.x = 68.0
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(lbl)
	var opt := OptionButton.new()
	opt.name = "DofFocusTarget"
	opt.custom_minimum_size.y = 44.0
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opt.focus_mode = Control.FOCUS_NONE
	for i in range(labels.size()):
		opt.add_item(str(labels[i]), i)
	var sel := choices.find(str(obj.get("dof_focus_target", "")))
	opt.select(maxi(sel, 0))
	opt.item_selected.connect(func(idx: int) -> void:
		if doc == null or _built_for == "" or idx < 0 or idx >= choices.size():
			return
		doc.begin_edit("Focus target")
		doc.set_camera_property(_built_for, "dof_focus_target", str(choices[idx]))
		doc.end_edit()
		_rebuild_soon()
	)
	row.add_child(opt)
	if str(obj.get("dof_focus_target", "")) == "" or sel < 0:
		_add_scrub("Focus distance (m)", "dof_focus_distance", 0.1, 50.0)
	_add_scrub("Aperture (f-stop)", "dof_fstop", 0.95, 22.0)
	_dof_hint = Kit.label("", 10, Kit.TEXT_DIM)
	_dof_hint.name = "DofHint"
	_dof_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_content.add_child(_dof_hint)
	_update_dof_hint()

## Lens summary under the DOF controls: the focal length the field of view
## implies and the near/far limits of acceptable sharpness.
func _update_dof_hint() -> void:
	if _dof_hint == null or not is_instance_valid(_dof_hint) or doc == null or _built_for == "":
		return
	var obj := doc.get_object(_built_for)
	var fov := float(obj.get("camera_fov", 45.0))
	var focal := CameraDofScript.focal_length_mm(fov)
	if str(obj.get("dof_focus_target", "")) != "":
		_dof_hint.text = "%.0f mm lens · focus follows the object" % focal
		return
	var limits := CameraDofScript.focus_limits(float(obj.get("dof_focus_distance", 3.0)),
		float(obj.get("dof_fstop", 2.8)), fov)
	var far_text := "∞" if float(limits["far"]) == INF else "%.2f m" % float(limits["far"])
	_dof_hint.text = "%.0f mm lens · sharp %.2f m – %s" % [focal, float(limits["near"]), far_text]

func _build_import(obj: Dictionary) -> void:
	_content.add_child(Kit.section_label("Model"))
	var rel := str(obj.get("model", ""))
	var exists := rel != "" and doc.project_dir != "" and FileAccess.file_exists(doc.project_dir.path_join(rel))
	var path_label := Kit.mono_label(rel if rel != "" else "No file", 9, Kit.TEXT_MUTED if exists else Kit.DANGER)
	path_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	_content.add_child(path_label)
	if not exists:
		var missing := Kit.label("The model file is missing from this project folder.", 10, Kit.DANGER)
		missing.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_content.add_child(missing)

func _build_color_row(label_text: String, property: String, hex: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_content.add_child(row)
	var label := Kit.label(label_text, 11, Kit.TEXT_MUTED)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(label)
	var hex_label := Kit.mono_label(hex.to_upper(), 9, Kit.TEXT_DIM)
	hex_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(hex_label)
	_color_button = Button.new()
	_color_button.custom_minimum_size = Vector2(Kit.FIELD, Kit.FIELD)
	_color_button.focus_mode = Control.FOCUS_NONE
	_color_button.tooltip_text = "Choose %s" % label_text.to_lower()
	_color_button.set_meta("property", property)
	_color_button.set_meta("hex_label", hex_label)
	_color_button.pressed.connect(func() -> void: color_requested.emit(property))
	row.add_child(_color_button)
	_set_swatch(str_to_var_hex(hex))

func _add_scrub(label_text: String, property: String, min_value: float, max_value: float) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_content.add_child(row)
	var label := Kit.label(label_text, 11, Kit.TEXT_MUTED)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(label)
	var value_label := Kit.mono_label("0.00", 9, Kit.TEXT_DIM)
	value_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(value_label)

	var bar = ScrubBarScript.new()
	bar.min_value = min_value
	bar.max_value = max_value
	bar.fill_color = Kit.FOCUS
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.value_changed.connect(_on_scrub_changed.bind(property))
	bar.drag_started.connect(_on_scrub_drag_started.bind(property))
	bar.drag_ended.connect(_on_scrub_drag_ended)
	_content.add_child(bar)
	_scrubs[property] = bar
	_scrub_values[property] = value_label

func _build_actions() -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	_actions_row.add_child(row)
	var duplicate := Kit.text_button("Duplicate", "copy", false, true)
	duplicate.alignment = HORIZONTAL_ALIGNMENT_LEFT
	duplicate.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	duplicate.pressed.connect(_on_duplicate)
	row.add_child(duplicate)
	var delete := Kit.text_button("Delete", "trash-2", false, true)
	delete.alignment = HORIZONTAL_ALIGNMENT_LEFT
	delete.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	delete.add_theme_color_override("font_color", Kit.DANGER)
	delete.add_theme_color_override("icon_normal_color", Kit.DANGER)
	delete.pressed.connect(_on_delete)
	row.add_child(delete)
	_sync_footer_visibility()

# -------------------------------------------------------------------------
# Editing
# -------------------------------------------------------------------------

func _on_field_drag_started(channel: String) -> void:
	if doc == null or _built_for == "":
		return
	_field_drag = true
	doc.begin_edit("Transform " + channel)

func _on_field_drag_ended() -> void:
	if doc == null:
		return
	_field_drag = false
	doc.end_edit()

func _on_field_value_changed(value: float, channel: String, axis: int) -> void:
	if _updating or doc == null or _built_for == "":
		return
	_apply_field(channel, axis, value)

func _on_field_text_committed(value: float, channel: String, axis: int) -> void:
	if doc == null or _built_for == "":
		return
	doc.begin_edit("Transform " + channel)
	_apply_field(channel, axis, value)
	doc.end_edit()

func _apply_field(channel: String, axis: int, value: float) -> void:
	var part := _selected_transform_part()
	var node: Node3D = part if part != null else doc.nodes.get(_built_for)
	if node == null:
		return
	var pos := node.position
	var rot := node.quaternion
	var scl := node.scale
	match channel:
		"position":
			pos[axis] = value
		"rotation":
			var euler := rot.get_euler()
			euler[axis] = deg_to_rad(value)
			rot = Quaternion.from_euler(euler)
		"scale":
			scl[axis] = maxf(0.01, value)
	if part != null:
		doc.set_import_part_transform(doc.selected_part_object_id, doc.selected_part_path, pos, rot, scl)
	else:
		doc.set_object_transform(_built_for, pos, rot, scl)
	_refresh_values()

func _refresh_values() -> void:
	if doc == null or _built_for == "" or _updating:
		return
	var part := _selected_transform_part()
	var node: Node3D = part if part != null else doc.nodes.get(_built_for)
	if node == null:
		return
	var obj: Dictionary = doc.get_object(_built_for)
	if obj.is_empty():
		return
	_updating = true
	var pos := node.position
	var rot_deg := node.quaternion.get_euler() * (180.0 / PI)
	var scl := node.scale
	var values := {
		"position": [pos.x, pos.y, pos.z],
		"rotation": [rot_deg.x, rot_deg.y, rot_deg.z],
		"scale": [scl.x, scl.y, scl.z],
	}
	for channel in values:
		var fields: Array = _fields.get(channel, [])
		for i in range(mini(fields.size(), 3)):
			fields[i].set_value(values[channel][i])
	if _name_edit != null and not _name_edit.has_focus():
		_name_edit.text = str(obj.get("name", "Object"))
	var material_props := {
		"roughness": float(obj.get("roughness", 0.48)),
		"metallic": float(obj.get("metallic", 0.0)),
		"light_energy": float(obj.get("light_energy", 1.2)),
		"light_range": float(obj.get("light_range", 8.0)),
		"light_attenuation": float(obj.get("light_attenuation", 2.0)),
		"light_spot_angle": float(obj.get("light_spot_angle", 38.0)),
		"light_spot_attenuation": float(obj.get("light_spot_attenuation", 1.2)),
		"light_area_width": float(obj.get("light_area_width", 1.8)),
		"light_area_height": float(obj.get("light_area_height", 1.2)),
		"light_shadow_opacity": float(obj.get("light_shadow_opacity", 1.0)),
		"light_volumetric": float(obj.get("light_volumetric", 1.5)),
		"text_size": float(obj.get("text_size", 0.48)),
		"text_depth": float(obj.get("text_depth", 0.14)),
		"text_outline": float(obj.get("text_outline", 4)),
		"camera_fov": float(obj.get("camera_fov", 45.0)),
		"dof_focus_distance": float(obj.get("dof_focus_distance", 3.0)),
		"dof_fstop": float(obj.get("dof_fstop", 2.8)),
	}
	for property in _scrubs:
		var bar = _scrubs[property]
		var value := float(material_props.get(property, 0.0))
		bar.set_value(value)
		if _scrub_values.has(property):
			_scrub_values[property].text = _format_scrub(value)
	if _color_button != null:
		var property := str(_color_button.get_meta("property", "color"))
		var hex := str(obj.get(property, "#AAB2BF"))
		_set_swatch(str_to_var_hex(hex))
		var hex_label = _color_button.get_meta("hex_label", null)
		if hex_label != null:
			hex_label.text = hex.to_upper()
	_updating = false

func _format_scrub(value: float) -> String:
	if absf(value) >= 100.0:
		return "%.0f" % value
	return "%.2f" % value

func _set_swatch(color: Color) -> void:
	_swatch_value = color
	if _color_button == null:
		return
	var normal := Kit.flat_style(color, Kit.R_CONTROL, Kit.CONTROL_BORDER, 1)
	var hover := Kit.flat_style(color.lightened(0.08), Kit.R_CONTROL, Kit.TEXT_MUTED, 1)
	var pressed := Kit.flat_style(color.darkened(0.08), Kit.R_CONTROL, Kit.FOCUS, 1)
	_color_button.add_theme_stylebox_override("normal", normal)
	_color_button.add_theme_stylebox_override("hover", hover)
	_color_button.add_theme_stylebox_override("pressed", pressed)
	_color_button.add_theme_stylebox_override("focus", Kit.flat_style(Color(0, 0, 0, 0), Kit.R_CONTROL, Kit.FOCUS, 1))

func str_to_var_hex(hex: String) -> Color:
	return Color.from_string(hex, Color(0.66, 0.66, 0.66))

func _refresh_keys() -> void:
	if doc == null or _built_for == "" or _selected_transform_part() != null:
		return
	for channel in _key_buttons:
		var button: Button = _key_buttons[channel]
		var has_key := doc.get_key_index_at(_built_for, channel, doc.current_time, 0.5 / float(doc.fps)) >= 0
		button.add_theme_color_override("icon_normal_color", Kit.ACCENT if has_key else Kit.TEXT_MUTED)
		button.add_theme_color_override("icon_hover_color", Kit.ACCENT_BRIGHT if has_key else Kit.TEXT)
		button.tooltip_text = ("Replace" if has_key else "Insert") + " " + channel + " key"

func _on_key_channel(channel: String) -> void:
	if doc == null or _built_for == "" or _selected_transform_part() != null:
		return
	doc.insert_channel_key(channel)
	_refresh_keys()

func _on_key_all() -> void:
	if doc == null or _built_for == "" or _selected_transform_part() != null:
		return
	doc.insert_transform_keys()
	_refresh_keys()

func _on_scrub_drag_started(_property: String) -> void:
	if doc == null or _built_for == "":
		return
	doc.begin_edit("Material")

func _on_scrub_changed(value: float, property: String) -> void:
	if _updating or doc == null or _built_for == "":
		return
	if property == "camera_fov":
		doc.set_camera_fov(_built_for, value)
		_update_dof_hint()
	elif property.begins_with("dof_"):
		doc.set_camera_property(_built_for, property, value)
		_update_dof_hint()
	elif property.begins_with("light_"):
		doc.set_light_property(_built_for, property, value)
	elif property.begins_with("text_"):
		doc.set_text_property(_built_for, property, int(round(value)) if property == "text_outline" else value)
	else:
		doc.set_material_property(_built_for, property, value)
	if _scrub_values.has(property):
		_scrub_values[property].text = _format_scrub(value)

func _on_scrub_drag_ended() -> void:
	if doc == null:
		return
	doc.end_edit()

func _on_name_submitted(_text: String) -> void:
	_commit_name()

func _on_name_focus_lost() -> void:
	_commit_name()

func _commit_name() -> void:
	if doc == null or _built_for == "" or _name_edit == null:
		return
	var clean := _name_edit.text.strip_edges()
	var current := str(doc.get_object(_built_for).get("name", ""))
	if clean == "":
		_name_edit.text = current
		return
	if clean == current:
		return
	doc.rename_object(_built_for, clean)

func _on_duplicate() -> void:
	if doc != null:
		doc.duplicate_selected()

func _on_delete() -> void:
	if doc != null:
		doc.delete_selected()

func _kind_badge(obj: Dictionary) -> String:
	match str(obj.get("kind", "mesh")):
		"mesh": return str(obj.get("primitive", "box")).to_upper()
		"text": return "TEXT"
		"text3d": return "3D TEXT"
		"import": return "GLTF"
		"camera": return "CAMERA"
		"light":
			match str(obj.get("light_type", "directional")):
				"omni": return "OMNI"
				"spot": return "SPOT"
				"area": return "AREA"
				_: return "SUN"
	return str(obj.get("kind", "OBJECT")).to_upper()

func _icon_for(obj: Dictionary) -> String:
	match str(obj.get("kind", "mesh")):
		"camera": return "camera"
		"text", "text3d": return "type"
		"light":
			match str(obj.get("light_type", "directional")):
				"omni": return "circle-dot"
				"spot": return "cone"
				"area": return "lightbulb"
				_: return "sun"
		"empty": return "circle-dot-dashed"
		"import": return "package-open"
		_:
			match str(obj.get("primitive", "box")):
				"sphere": return "circle"
				"cylinder": return "cylinder"
				"cone": return "cone"
				"torus": return "torus"
				"plane": return "square"
				_: return "box"
