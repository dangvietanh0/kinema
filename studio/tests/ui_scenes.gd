extends Control
## Gate test for the authored UI scenes: structure, ownership and touch sizes.

const SceneChecks = preload("res://tools/scene_checks.gd")


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var errors: Array[String] = SceneChecks.check_all()
	errors.append_array(await SceneChecks.check_all_layout())
	errors.append_array(await _check_graph_scene_contract())
	errors.append_array(await _check_transport_assign_contract())
	errors.append_array(await _check_task18_scenes_contract())
	errors.append_array(await _check_tool_rail_and_contextual_strip())
	errors.append_array(await _check_viewport_first_shell_components())
	errors.append_array(_check_hit_floor_exemption())
	for error in errors:
		printerr("UI SCENE FAIL: " + error)
	if errors.is_empty():
		print("UI SCENE OK: all scenes valid")
	else:
		print("UI SCENE RESULT: %d failures" % errors.size())
	get_tree().quit(1 if not errors.is_empty() else 0)


## The Graph workspace is scene-authored: the mounts and both side panels must be
## real nodes, not runtime-only fabrications.
func _check_graph_scene_contract() -> Array[String]:
	var errors: Array[String] = []
	var packed: PackedScene = load("res://src/app/graph_workspace.tscn")
	if packed == null:
		errors.append("graph workspace: the scene must load")
		return errors
	var graph: Control = packed.instantiate()
	add_child(graph)
	await get_tree().process_frame
	for getter in ["canvas_mount", "timeline_mount", "tracks_panel",
			"saved_graphs_panel", "narrow_bar", "workspace_overlay"]:
		if not graph.has_method(getter):
			errors.append("graph workspace: missing %s()" % getter)
		elif graph.call(getter) == null:
			errors.append("graph workspace: %s() must return a node" % getter)
	var canvas: Control = graph.get_node_or_null("Layout/Body/CanvasMount") as Control
	if canvas == null:
		errors.append("graph workspace: Body/CanvasMount must be a Control")
	var strip: Control = graph.get_node_or_null("Layout/StripMount") as Control
	if strip == null:
		errors.append("graph workspace: Layout/StripMount must be a VBoxContainer")
	var tracks: Control = graph.get_node_or_null("Layout/Body/TracksPanel") as Control
	if tracks == null or not tracks.scene_file_path.ends_with("graph_tracks_panel.tscn"):
		errors.append("graph workspace: TracksPanel must be the authored panel scene")
	var library: Control = graph.get_node_or_null("Layout/Body/LibraryPanel") as Control
	if library == null or not library.scene_file_path.ends_with("saved_graphs_panel.tscn"):
		errors.append("graph workspace: LibraryPanel must be the authored panel scene")
	graph.queue_free()
	await get_tree().process_frame
	return errors


## The authored Scene transport carries the real Assign graph control.
func _check_transport_assign_contract() -> Array[String]:
	var errors: Array[String] = []
	var packed: PackedScene = load("res://src/ui/scenes/transport_bar.tscn")
	if packed == null:
		errors.append("transport bar: the scene must load")
		return errors
	var bar: Control = packed.instantiate()
	add_child(bar)
	await get_tree().process_frame
	var assign := bar.get_node_or_null("Row/Assign") as Button
	if assign == null:
		errors.append("transport bar: Row/Assign must be a Button")
	else:
		if assign.custom_minimum_size.y < 44.0:
			errors.append("transport bar: Assign graph keeps a 44 dp target")
		if assign.tooltip_text == "":
			errors.append("transport bar: Assign graph needs an accessible name")
		if not bar.has_method("assign_button") or bar.call("assign_button") != assign:
			errors.append("transport bar: assign_button() must expose the authored node")
	var animate := bar.get_node_or_null("Row/Animate") as Button
	if animate == null:
		errors.append("transport bar: Row/Animate must be a Button")
	else:
		if animate.custom_minimum_size.x > 44.0:
			errors.append("transport bar: Animate is a 44 dp icon action")
		if not animate.text.is_empty():
			errors.append("transport bar: Animate carries no Timeline text")
		if animate.tooltip_text != "Expand the Scene timeline":
			errors.append("transport bar: Animate states the expand action")
		if animate.get_theme_icon("icon") == null:
			errors.append("transport bar: Animate renders its chevron icon")
	bar.queue_free()
	await get_tree().process_frame
	return errors


## Task 18 migrated scenes: rig_panel, render_panel, menu_panel, timeline_header.
func _check_task18_scenes_contract() -> Array[String]:
	var errors: Array[String] = []
	for path in [
		"res://src/ui/scenes/rig_panel.tscn",
		"res://src/ui/scenes/render_panel.tscn",
		"res://src/ui/scenes/menu_panel.tscn",
		"res://src/ui/scenes/timeline_header.tscn",
	]:
		if not ResourceLoader.exists(path):
			errors.append("task 18 scene missing: %s" % path)
			continue
		var packed: PackedScene = load(path)
		if packed == null:
			errors.append("task 18 scene failed to load: %s" % path)
			continue
		var inst := packed.instantiate()
		if inst == null:
			errors.append("task 18 scene failed to instantiate: %s" % path)
			continue
		add_child(inst)
		await get_tree().process_frame
		inst.queue_free()
		await get_tree().process_frame
	return errors


func _check_tool_rail_and_contextual_strip() -> Array[String]:
	var errors: Array[String] = []
	var rail_path := "res://src/ui/components/tool_rail.gd"
	var strip_path := "res://src/ui/components/contextual_strip.gd"
	if not ResourceLoader.exists(rail_path):
		errors.append("tool_rail.gd is missing")
		return errors
	if not ResourceLoader.exists(strip_path):
		errors.append("contextual_strip.gd is missing")
		return errors
	var RailScript = load(rail_path)
	var StripScript = load(strip_path)
	var rail: Control = RailScript.new()
	add_child(rail)
	rail.size = Vector2(56, 300)
	rail.call("set_actions", [
		{"id": "select", "label": "Select", "icon": "tool-select", "toggle": true},
		{"id": "move", "label": "Move", "icon": "tool-move", "toggle": true},
		{"id": "rotate", "label": "Rotate", "icon": "tool-rotate", "toggle": true},
		{"id": "scale", "label": "Scale", "icon": "tool-scale", "toggle": true},
		{"id": "snap", "label": "Snap", "icon": "magnet", "toggle": true},
	])
	await get_tree().process_frame
	if rail.mouse_filter != Control.MOUSE_FILTER_IGNORE:
		errors.append("tool_rail outer host must ignore pointer events so viewport orbit passes through")
	var move_btn: Button = rail.call("action_button", "move")
	if move_btn == null or move_btn.custom_minimum_size.x < 44.0 or move_btn.custom_minimum_size.y < 44.0:
		errors.append("tool_rail buttons must keep a 44 dp target")
	rail.call("set_action_active", "move", true)
	if move_btn == null or not move_btn.button_pressed:
		errors.append("tool_rail active state must sync toggle button")
	rail.call("set_collapsed", true)
	await get_tree().process_frame
	if not bool(rail.call("is_collapsed")):
		errors.append("tool_rail must report collapsed state")
	rail.queue_free()

	var strip: Control = StripScript.new()
	add_child(strip)
	strip.call("set_max_width", 260.0)
	strip.call("set_actions", [
		{"id": "model_obj", "label": "Obj", "icon": "box", "text": true, "toggle": true, "width": 60.0},
		{"id": "model_vert", "label": "Vert", "icon": "", "text": true, "toggle": true, "width": 56.0},
		{"id": "model_edge", "label": "Edge", "icon": "", "text": true, "toggle": true, "width": 56.0},
		{"id": "model_face", "label": "Face", "icon": "", "text": true, "toggle": true, "width": 56.0},
		{"id": "model_extrude", "label": "Extrude", "icon": "", "text": true, "width": 68.0},
		{"id": "model_inset", "label": "Inset", "icon": "", "text": true, "width": 60.0},
	])
	await get_tree().process_frame
	if not strip.visible:
		errors.append("contextual_strip must show when actions are present")
	if strip.size.x > 260.5:
		errors.append("contextual_strip must obey set_max_width() instead of overflowing")
	var face_btn: Button = strip.call("action_button", "model_face")
	if face_btn == null or face_btn.custom_minimum_size.y < 44.0:
		errors.append("contextual_strip buttons must keep a 44 dp height")
	strip.call("set_actions", [])
	await get_tree().process_frame
	if strip.visible:
		errors.append("contextual_strip must hide when actions are empty")
	strip.queue_free()
	await get_tree().process_frame
	return errors


func _check_viewport_first_shell_components() -> Array[String]:
	var errors: Array[String] = []
	var wb_scene: PackedScene = load("res://src/ui/scenes/workspace_bar.tscn")
	var wb: Control = wb_scene.instantiate()
	add_child(wb)
	wb.size = Vector2(915, 44)
	wb.call("set_available_width", 915.0)
	if not wb.has_method("set_scene_toggles_visible"):
		errors.append("workspace_bar: missing set_scene_toggles_visible()")
	else:
		wb.call("set_scene_toggles_visible", true)
	await get_tree().process_frame
	for id in ["add", "scene_tree", "inspector", "render"]:
		if not wb.has_method("scene_button") or wb.call("scene_button", id) == null:
			errors.append("workspace_bar: missing scene_button('%s')" % id)
	wb.call("set_available_width", 360.0)
	await get_tree().process_frame
	if wb.get_combined_minimum_size().x > 360.5:
		errors.append("workspace_bar: overflows 360 dp (min_x=%.1f)" % wb.get_combined_minimum_size().x)
	wb.queue_free()

	var wp_scene: PackedScene = load("res://src/ui/scenes/workspace_panel.tscn")
	var wp: Control = wp_scene.instantiate()
	add_child(wp)
	await get_tree().process_frame
	if not wp.has_method("set_tabs") or not wp.has_method("set_pin_visible") or not wp.has_method("set_scrim_enabled"):
		errors.append("workspace_panel: missing set_tabs / set_pin_visible / set_scrim_enabled")
	else:
		wp.call("set_scrim_enabled", false)
		wp.call("set_mode", 2) # OVERLAY
		var scrim: ColorRect = wp.call("scrim")
		if scrim != null and scrim.visible:
			errors.append("workspace_panel: scrim must stay hidden when scrim_enabled is false")
	wp.queue_free()

	var sw_scene: PackedScene = load("res://src/app/scene_workspace.tscn")
	var sw: Control = sw_scene.instantiate()
	add_child(sw)
	sw.size = Vector2(1280, 756)
	await get_tree().process_frame
	if not bool(sw.call("panel_hidden", "outliner")) or not bool(sw.call("panel_hidden", "inspector")):
		errors.append("scene_workspace: outliner and inspector must default to hidden on boot")
	if not sw.has_method("tool_rail") or sw.call("tool_rail") == null:
		errors.append("scene_workspace: missing tool_rail()")
	if not sw.has_method("contextual_strip") or sw.call("contextual_strip") == null:
		errors.append("scene_workspace: missing contextual_strip()")
	if bool(sw.call("right_column_visible")):
		errors.append("scene_workspace: right column must not reserve width on boot")
	sw.queue_free()
	await get_tree().process_frame
	return errors


## Fixture for the exemption branches: a 32 dp control is below the 44 dp
## touch floor unless it is marked exempt. The live Kit marker (`qa_hit_exempt`)
## and the brief's `desktop_small` + `desktop_only` pair must both pass.
func _check_hit_floor_exemption() -> Array[String]:
	var errors: Array[String] = []
	var marked := _floor_button()
	Kit.exempt_from_hit_floor(marked)
	if not SceneChecks.meets_hit_floor(marked):
		errors.append("fixture: a 32 dp qa_hit_exempt control must pass the touch floor")
	var unmarked := _floor_button()
	if SceneChecks.meets_hit_floor(unmarked):
		errors.append("fixture: an unmarked 32 dp control must fail the touch floor")
	var authored := _floor_button()
	authored.set_meta("desktop_small", true)
	var desktop_only := Control.new()
	desktop_only.set_meta("desktop_only", true)
	desktop_only.add_child(authored)
	if not SceneChecks.meets_hit_floor(authored):
		errors.append("fixture: a 32 dp desktop_small control under desktop_only must pass")
	desktop_only.free()
	unmarked.free()
	marked.free()
	return errors


func _floor_button() -> Button:
	var button := Button.new()
	button.text = "32"
	button.custom_minimum_size = Vector2(100.0, 32.0)
	button.size = Vector2(100.0, 32.0)
	button.add_theme_font_size_override("font_size", 1)
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	return button
