extends Node
## Object visuals suite (Wave-2 G5 / W7).
##
## Proves camera, light and empty objects are real 3D bodies with direction,
## range and look-through chrome. Runs headless; the xvfb capture half prints a
## clear skip when no display is available.

const DocumentScript = preload("res://src/core/document.gd")
const EditorScene = preload("res://src/app/editor.tscn")
const EditorViewScript = preload("res://src/viewport/editor_view.gd")

const STAGE_SIZE := Vector2i(915, 412)
const CAPTURE_DIR := "/tmp/opencode/wave2-object-visuals-captures"
const EPS := 0.01
const SHORT_EPS := 0.001

var _failures: Array[String] = []
var _oks := 0
var _doc = null
var _editor = null
var _view = null
var _root: Control = null
var _cam_id := ""
var _light_id := ""
var _omni_id := ""
var _empty_id := ""


func _check(condition: bool, message: String) -> void:
	if condition:
		_oks += 1
		print("OBJECT VISUALS OK: " + message)
	else:
		_failures.append(message)
		printerr("OBJECT VISUALS FAIL: " + message)


func _has(node: Object, method_name: String) -> bool:
	return node != null and node.has_method(method_name)


func _near(a: float, b: float, epsilon: float = EPS) -> bool:
	return absf(a - b) <= epsilon


func _v_near(a: Vector3, b: Vector3, epsilon: float = EPS) -> bool:
	return a.distance_to(b) <= epsilon


func _ready() -> void:
	await _setup()
	if _doc == null or _view == null:
		_check(false, "the object visuals stage is built")
		_finish()
		return
	await _test_editing_markers()
	await _test_material_visuals()
	await _test_marker_bodies()
	await _test_frustum()
	await _test_directional_light()
	await _test_editor_chrome_and_world()
	await _test_omni_light()
	await _test_spot_area_and_text_objects()
	await _test_picking()
	await _test_inspector_action()
	await _test_look_through()
	await _test_joystick()
	await _test_capture()
	await _test_refresh_policy()
	await _test_isolation_scene()
	_finish()


func _finish() -> void:
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("OBJECT VISUALS RESULT: %s (%d OK, %d FAIL)" % [status, _oks, _failures.size()])
	if not _failures.is_empty():
		for failure in _failures:
			printerr("  - " + failure)
	get_tree().quit(0 if _failures.is_empty() else 1)


# -------------------------------------------------------------------------
# Forward+ isolation (0.2.7)
# -------------------------------------------------------------------------

func _test_refresh_policy() -> void:
	print("OBJECT VISUALS STEP: live render refresh policy")
	var previous: String = Gfx.iso_refresh
	_view.set_render_mode(false)
	await get_tree().process_frame

	Gfx.iso_refresh = "once"
	_check(_view.live_refresh_policy() == "once", "the editor reads the refresh policy from Gfx")
	_view._pipeline_settling = false
	_view.set_render_mode(true)
	_check(not _view._pipeline_settling, "refresh=once: entering live render does not start a settle window")
	_view._pipeline_seen = -1
	_view._watch_pipeline_compiles(0.016)
	_check(not _view._pipeline_settling, "refresh=once: new pipeline compilations do not restart the settle")
	_check(_view._viewport.render_target_update_mode != SubViewport.UPDATE_ALWAYS,
		"refresh=once: live render is not redrawn every frame")
	_view.set_render_mode(false)

	Gfx.iso_refresh = "continuous"
	_view.set_render_mode(true)
	_check(_view._viewport.render_target_update_mode == SubViewport.UPDATE_ALWAYS,
		"refresh=continuous: live render redraws every frame")
	_view._viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_view._watch_pipeline_compiles(0.016)
	_check(_view._viewport.render_target_update_mode == SubViewport.UPDATE_ALWAYS,
		"refresh=continuous: the per-frame watcher puts back continuous redraw")
	Gfx.iso_refresh = "settle"
	_view._watch_pipeline_compiles(0.016)
	_check(_view._viewport.render_target_update_mode != SubViewport.UPDATE_ALWAYS,
		"leaving refresh=continuous hands the viewport back to on-demand redraw")
	_view.set_render_mode(false)

	_view._pipeline_settling = false
	_view.set_render_mode(true)
	_check(_view._pipeline_settling, "refresh=settle (default): entering live render starts the settle window")
	_view.set_render_mode(false)
	Gfx.iso_refresh = previous
	await get_tree().process_frame


func _test_isolation_scene() -> void:
	print("OBJECT VISUALS STEP: Forward+ isolation test scene")
	var script = load("res://src/ui/gpu_isolation_test.gd")
	var test: CanvasLayer = script.new()
	test.duration = 3.0
	test.editor_view = _view
	var results := []
	test.finished.connect(func(reason: String) -> void: results.append(reason))
	get_tree().root.add_child(test)
	await get_tree().process_frame
	_check(_view.external_pause, "the editor view is paused while the test scene owns the GPU")
	_check(_view._viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED,
		"the editor's own viewport stops rendering during the test")
	_view._repaint()
	_check(_view._viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED,
		"an editor repaint does not wake the paused viewport")
	_check(Gfx.render_session == "isolation test", "the test scene is recorded as the GPU work in progress")
	_check(test._viewport != null and test._viewport.render_target_update_mode == SubViewport.UPDATE_ALWAYS,
		"the test scene renders every frame")
	_check(test._spot != null and test._spot.shadow_enabled, "the test scene has a shadowed spot light")
	test.set_spot_shadow(false)
	_check(not test._spot.shadow_enabled, "the spot shadow can be turned off while the test runs")
	test.set_effects(false)
	_check(not test._env.ssao_enabled and not test._env.sdfgi_enabled and not test._env.ssr_enabled,
		"effects off leaves a plain Forward+ environment")
	test.set_effects(true)
	test.set_spot_shadow(true)

	test.set_lights("soft")
	var soft_spots := 0
	var soft_suns := 0
	for light in test._lights_root.get_children():
		if light is SpotLight3D and is_equal_approx((light as Light3D).get_param(Light3D.PARAM_SIZE), 0.14) and (light as Light3D).shadow_enabled:
			soft_spots += 1
		elif light is DirectionalLight3D and is_equal_approx((light as Light3D).get_param(Light3D.PARAM_SIZE), 0.5):
			soft_suns += 1
	_check(soft_spots == 2 and soft_suns == 1, "Soft lights match the device report: two soft shadowed spots and a soft sun")
	test.set_lights("project")
	var doc_lights := 0
	for id in _doc.nodes.keys():
		var node = _doc.nodes[id]
		if node != null and node.get_node_or_null("Light") is Light3D:
			doc_lights += 1
	_check(doc_lights > 0 and test._lights_root.get_child_count() == doc_lights,
		"Project lights copies every document light (%d of %d)" % [test._lights_root.get_child_count(), doc_lights])
	var copy_ok := true
	for light in test._lights_root.get_children():
		if not (light is Light3D) or light.get_parent() != test._lights_root:
			copy_ok = false
	_check(copy_ok, "the copies live in the test scene, the document keeps its own lights")
	test.set_lights("simple")
	await get_tree().process_frame

	var was_render: bool = _view.render_mode
	_view.set_render_mode(false)
	var doc_light_nodes: Array = []
	for id in _doc.nodes.keys():
		var node = _doc.nodes[id]
		if node != null and node.get_node_or_null("Light") is Light3D:
			doc_light_nodes.append(node.get_node("Light"))
	var before := []
	for light in doc_light_nodes:
		before.append([light.visible, light.shadow_enabled, light.get_param(Light3D.PARAM_SIZE)])
	test.set_scene_mode("project")
	_check(_view._viewport.find_world_3d() != null and test._viewport.find_world_3d() == _view._viewport.find_world_3d(), "Scene: Project draws the document's own world")
	_check(test._builtin.get_parent() == null, "the built-in scene leaves the shared world")
	_check(_view.render_mode, "Scene: Project shows the document as live render does")
	_check(_view._viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED,
		"the editor viewport stays paused while the test draws the document")
	_check(Gfx.render_session == "isolation test", "the GPU work marker still names the test")
	_check(test._lights_button.disabled and test._effects_button.disabled, "scene-only buttons are disabled for the project scene")
	var sized := false
	for light in doc_light_nodes:
		if light.get_param(Light3D.PARAM_SIZE) > 0.0:
			sized = true
	test.set_shadows("hard")
	var all_hard := true
	for light in doc_light_nodes:
		if light.get_param(Light3D.PARAM_SIZE) != 0.0:
			all_hard = false
	_check(sized and all_hard, "Shadows: Hard sets the document lights' size to 0 (no soft shadows)")
	test.set_shadows("off")
	var all_off := true
	for light in doc_light_nodes:
		if light.shadow_enabled:
			all_off = false
	_check(all_off, "Shadows: Off turns every document light's shadow off")
	test.set_local_lights("one")
	var local_shown := 0
	var local_total := 0
	for light in doc_light_nodes:
		if light is SpotLight3D or light is OmniLight3D:
			local_total += 1
			if light.visible:
				local_shown += 1
	_check(local_total >= 1 and local_shown == 1, "Local lights: One keeps one omni/spot light (%d of %d)" % [local_shown, local_total])
	test.set_local_lights("none")
	local_shown = 0
	for light in doc_light_nodes:
		if (light is SpotLight3D or light is OmniLight3D) and light.visible:
			local_shown += 1
	_check(local_shown == 0, "Local lights: None hides every omni/spot light")
	test.set_geometry(false)
	var geometry: Array = test._override_geometry()
	var any_shown := false
	for g in geometry:
		if g.visible:
			any_shown = true
	_check(geometry.size() > 0 and not any_shown, "Geometry: Hidden hides the document's geometry (%d nodes)" % geometry.size())
	await get_tree().process_frame
	test.set_shadows("as_is")
	test.set_local_lights("all")
	test.set_geometry(true)
	var geometry_back := true
	for g in geometry:
		if not g.visible and not test._saved.is_empty():
			geometry_back = false
	_check(geometry_back, "Geometry: Shown brings the document's geometry back")
	test.set_scene_mode("builtin")
	_check(test._viewport.find_world_3d() != _view._viewport.find_world_3d() and test._builtin.get_parent() == test._viewport,
		"Scene: Built-in gets its own world back")
	_check(not _view.render_mode, "the editor returns to the render mode it had")
	var after := []
	for light in doc_light_nodes:
		after.append([light.visible, light.shadow_enabled, light.get_param(Light3D.PARAM_SIZE)])
	_check(after == before, "leaving the project scene restores every document light value")
	test.set_shadows("hard")
	var builtin_hard := true
	for light in test._lights_root.get_children():
		if light.get_param(Light3D.PARAM_SIZE) != 0.0:
			builtin_hard = false
	_check(builtin_hard, "Shadows: Hard also acts on the built-in lights")
	test.set_shadows("as_is")

	test.live_render_seconds = 0.05
	test.live_idle_seconds = 0.05
	test.set_refresh("live")
	_check(test._viewport.render_target_update_mode == SubViewport.UPDATE_ALWAYS and test.live_cycles() == 1,
		"Refresh: Live starts with a render phase")
	var saw_idle := false
	for _i in 60:
		await get_tree().process_frame
		if test._viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED:
			saw_idle = true
		if saw_idle and test.live_cycles() >= 2:
			break
	_check(saw_idle and test.live_cycles() >= 2, "Refresh: Live stops drawing after the render phase and starts again (%d cycles)" % test.live_cycles())
	test.set_refresh("always")
	_check(test._viewport.render_target_update_mode == SubViewport.UPDATE_ALWAYS, "Refresh: Always draws every frame again")
	var waited := 0
	while results.is_empty() and waited < 240:
		await get_tree().process_frame
		waited += 1
	_check(results == ["completed"], "the test scene stops by itself after its duration (%s)" % str(results))
	_check(not is_instance_valid(test) or test.is_queued_for_deletion(), "the test scene frees itself")
	await get_tree().process_frame
	_check(not _view.external_pause, "the editor view resumes after the test")
	_check(_view._viewport.render_target_update_mode != SubViewport.UPDATE_DISABLED,
		"the editor's viewport renders again after the test")
	_check(Gfx.render_session != "isolation test", "the GPU work marker is cleared after the test")


# -------------------------------------------------------------------------
# Setup
# -------------------------------------------------------------------------

func _setup() -> void:
	get_window().size = STAGE_SIZE
	await get_tree().process_frame
	await get_tree().process_frame
	_root = Control.new()
	_root.name = "ObjectVisualsStage"
	_root.size = Vector2(STAGE_SIZE)
	add_child(_root)
	_editor = EditorScene.instantiate()
	_editor.name = "Editor"
	_editor.size = Vector2(STAGE_SIZE)
	_root.add_child(_editor)
	await get_tree().process_frame
	await get_tree().process_frame
	_doc = DocumentScript.new()
	_doc.new_project("Object Visuals", "blank")
	_editor._adopt_document(_doc)
	for _i in 4:
		await get_tree().process_frame
	_view = _editor._view
	if _view == null:
		return
	_view._frame_all(false)
	# 0.4.0: the blank template is dark, so add the sun it used to carry.
	_light_id = _doc.add_light("directional", Vector3(0.0, 5.0, 0.0))
	_doc.set_object_transform(_light_id, Vector3(0.0, 5.0, 0.0),
		Quaternion.from_euler(Vector3(deg_to_rad(-38.0), deg_to_rad(-28.0), 0.0)), Vector3.ONE, false)
	_omni_id = _doc.add_light("omni", Vector3(2.0, 2.2, 1.0))
	_empty_id = _doc.add_empty(Vector3(-1.2, 0.8, 1.4))
	for obj in _doc.objects:
		var kind := str(obj.get("kind", ""))
		if kind == "camera" and _cam_id == "":
			_cam_id = str(obj.get("id", ""))
		elif kind == "light" and str(obj.get("light_type", "")) == "directional" and _light_id == "":
			_light_id = str(obj.get("id", ""))
	_doc.set_light_property(_omni_id, "light_range", 3.5)
	_doc.set_selection(_cam_id)
	# Pull the orbit camera back so the blank template's document camera, the
	# lights and the empty all sit in front of the editor camera. The default
	# 3.2 m frame puts the camera body behind the near plane.
	_view.target = Vector3(0.0, 1.0, 0.0)
	_view.distance = 10.0
	if _has(_view, "_apply_orbit_camera"):
		_view._apply_orbit_camera()
	for _i in 4:
		await get_tree().process_frame
	_doc.update_marker_scales(_view._camera)
	_check(_cam_id != "" and _light_id != "" and _omni_id != "" and _empty_id != "", "the stage has a camera, a directional light, an omni and an empty")


func _refresh() -> void:
	for _i in 2:
		await get_tree().process_frame
	if _doc != null and _view != null:
		_doc.update_marker_scales(_view._camera)
		if _has(_view, "_apply_orbit_camera") and not _view.is_look_through():
			_view._apply_orbit_camera()


func _marker_of(id: String) -> Node:
	var node: Node3D = _doc.nodes.get(id)
	if node == null:
		return null
	return node.get_node_or_null("Marker")


func _is_mesh(marker: Node) -> bool:
	return marker != null and marker is MeshInstance3D


# -------------------------------------------------------------------------
# 1. Editing view shows markers; render mode still hides them
# -------------------------------------------------------------------------

func _test_material_visuals() -> void:
	print("OBJECT VISUALS STEP: material visuals")
	var project_dir := ProjectSettings.globalize_path("user://object_visuals_project")
	var textures_dir := project_dir.path_join("textures")
	DirAccess.make_dir_recursive_absolute(textures_dir)
	var albedo := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	albedo.fill(Color(0.2, 0.55, 0.8, 1.0))
	albedo.save_png(textures_dir.path_join("albedo.png"))
	var normal := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	normal.fill(Color(0.5, 0.5, 1.0, 1.0))
	normal.save_png(textures_dir.path_join("normal.png"))
	_doc.project_dir = project_dir

	var cube_id: String = _doc.add_primitive("box")
	await get_tree().process_frame
	var cube_root: Node3D = _doc.nodes.get(cube_id)
	var cube_mesh: MeshInstance3D = cube_root.get_node("Mesh")
	var legacy: Material = cube_mesh.get_active_material(0)
	var material_id: String = _doc.material_system.create_material("Visual Material", "matte")
	_doc.material_system.update_material(material_id, {
		"albedo_texture": "textures/albedo.png",
		"normal_texture": "textures/normal.png",
		"normal_scale": 0.8,
		"shading": "pbr",
	})
	_doc.material_system.assign_material(cube_id, material_id)
	await get_tree().process_frame
	var assigned: Material = cube_mesh.get_active_material(0)
	_check(assigned != null and legacy != null and assigned != legacy,
		"a material-assigned primitive uses the library resource")
	var standard := assigned as StandardMaterial3D
	_check(standard != null and standard.albedo_texture != null,
		"the assigned resource carries its albedo texture")
	_check(standard != null and standard.normal_enabled and standard.normal_texture != null,
		"the assigned resource enables its normal map")
	_doc.material_system.update_material(material_id, {"shading": "unlit"})
	await get_tree().process_frame
	var unlit := cube_mesh.get_active_material(0) as StandardMaterial3D
	_check(unlit != null and unlit.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED,
		"an unlit material resolves to the unshaded shading mode")

	_doc.delete_object(cube_id)
	_doc.set_selection(_cam_id)
	await _refresh()


func _test_editing_markers() -> void:
	print("OBJECT VISUALS STEP: editing markers")
	_doc.markers_hidden = false
	_view.set_document(_doc)
	await get_tree().process_frame
	# The plan contract is about set_document(), not the document already in
	# use: a fresh view adopting a document that arrives with markers hidden
	# must flip them back to visible.
	var second_doc = DocumentScript.new()
	second_doc.new_project("Marker Contract", "blank")
	second_doc.markers_hidden = true
	var probe_view = EditorViewScript.new()
	probe_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(probe_view)
	await get_tree().process_frame
	probe_view.set_document(second_doc)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(second_doc.markers_hidden == false, "set_document shows a freshly adopted document's 3D markers")
	probe_view.queue_free()
	await get_tree().process_frame
	_check(_doc.markers_hidden == false, "the editing view keeps the document's 3D markers visible")
	for id in [_cam_id, _light_id, _omni_id, _empty_id]:
		var marker := _marker_of(id)
		if marker is MeshInstance3D:
			_doc.update_marker_scales(_view._camera)
			_check(marker.visible, "the 3D marker for %s is visible in the editing view" % id)
	_view.set_render_mode(true)
	await get_tree().process_frame
	_check(_doc.markers_hidden == false, "interactive real-time render keeps document markers visible")
	_check(_view.has_method("preview_lighting_active") and not bool(_view.call("preview_lighting_active")),
		"real-time render disables lightweight preview lighting")
	var dir_light_on := _doc.nodes[_light_id].get_node_or_null("Light") as Light3D
	_check(dir_light_on != null and dir_light_on.visible and dir_light_on.light_cull_mask != 0,
		"real-time render enables document Light3D illumination")
	_view.set_render_mode(false)
	await get_tree().process_frame
	_check(_doc.markers_hidden == false, "leaving real-time render preserves editing marker state")
	_check(_view.has_method("preview_lighting_active") and bool(_view.call("preview_lighting_active")),
		"preview mode enables lightweight preview lighting")
	var dir_light_off := _doc.nodes[_light_id].get_node_or_null("Light") as Light3D
	_check(dir_light_off != null and dir_light_off.light_cull_mask == 0 and not dir_light_off.shadow_enabled,
		"preview mode disables document Light3D illumination and shadows")
	_check(_view._viewport.positional_shadow_atlas_size == Gfx.shadow_atlas_for(int(Gfx.safe_forward_plus_profile()["shadow_quality"])),
		"preview keeps the positional shadow atlas allocated (no realloc churn on render/capture toggles)")
	var penv: Environment = _view._env_node.environment
	_check(not penv.ssao_enabled and not penv.ssil_enabled and not penv.ssr_enabled and not penv.sdfgi_enabled and not penv.glow_enabled and not penv.volumetric_fog_enabled and not penv.fog_enabled,
		"preview mode disables heavy environment post-processing effects")
	# Toggling light_shadow while in Preview must take effect on entering Real-Time Render.
	_doc.set_light_property(_light_id, "light_shadow", false)
	await get_tree().process_frame
	_view.set_render_mode(true)
	await get_tree().process_frame
	_check(not dir_light_on.shadow_enabled,
		"light_shadow=false edited during preview applies when entering real-time render")
	_view.set_render_mode(false)
	_doc.set_light_property(_light_id, "light_shadow", true)
	await get_tree().process_frame

	# Real-Time Render never degrades to Draft during playback/interaction and syncs live shadow range.
	_view.set_render_mode(true)
	_view.set_interactive(true)
	await get_tree().process_frame
	_check(not _view.is_draft_active(),
		"real-time render stays full quality without dropping to Draft during interaction")
	var saved_sd: float = Gfx.shadow_distance
	Gfx.shadow_distance = 25.0
	Gfx.changed.emit()
	await get_tree().process_frame
	_check(dir_light_on is DirectionalLight3D and absf((dir_light_on as DirectionalLight3D).directional_shadow_max_distance - 25.0) < 0.1,
		"changing Gfx.shadow_distance updates existing DirectionalLight3D shadow range live")
	Gfx.shadow_distance = saved_sd
	Gfx.changed.emit()
	_check(_view.has_method("render_chip") and _view.call("render_chip") != null and bool(_view.call("render_chip").visible),
		"real-time render displays a live RENDER indicator chip")
	_view.set_interactive(false)
	_view.set_render_mode(false)
	await get_tree().process_frame

	# Plane double-sided rendering (never invisible from behind).
	var plane_id: String = _doc.add_primitive("plane", Vector3.ZERO)
	var plane_mi := _doc.nodes[plane_id].get_node_or_null("Mesh") as MeshInstance3D
	_check(plane_mi != null and plane_mi.material_override is StandardMaterial3D and (plane_mi.material_override as StandardMaterial3D).cull_mode == BaseMaterial3D.CULL_DISABLED,
		"plane primitive uses CULL_DISABLED so back faces remain visible")
	var plane_mat_id: String = _doc.material_system.create_material("Plane Mat")
	_doc.material_system.assign_material(plane_id, plane_mat_id)
	var plane_override: Material = plane_mi.get_surface_override_material(0)
	_check(plane_override is StandardMaterial3D and (plane_override as StandardMaterial3D).cull_mode == BaseMaterial3D.CULL_DISABLED,
		"assigned material on plane keeps CULL_DISABLED")

	# Thin-scaled cube survives duplicate & reload without turning zero-scale/transparent, and duplicate preserves position.
	var thin_id: String = _doc.add_primitive("box", Vector3(1.5, 0.5, -0.5))
	_doc.set_selection(thin_id)
	var snap_was: bool = _doc.snap
	_doc.snap = true
	_view.set_tool("scale")
	_view._start_gizmo("y", Vector2(200, 200))
	_view._apply_gizmo_drag(Vector2(0, 2000))
	_view._finish_gizmo()
	_doc.snap = snap_was
	var thin_node: Node3D = _doc.nodes[thin_id]
	_check(thin_node.scale.y >= 0.005,
		"snapped gizmo scale clamps above singular zero (scale.y=%.4f >= 0.005)" % thin_node.scale.y)
	_doc.duplicate_selected()
	var dup_id: String = _doc.selected_id
	var dup_node: Node3D = _doc.nodes.get(dup_id)
	_check(dup_id != thin_id and dup_node != null and dup_node.position.is_equal_approx(Vector3(1.5, 0.5, -0.5)),
		"duplicate_selected keeps exact original position")
	var dup_mi := dup_node.get_node_or_null("Mesh") as MeshInstance3D if dup_node != null else null
	_check(dup_node != null and dup_node.visible and dup_node.scale.y >= 0.005 and dup_mi != null and dup_mi.material_override != null,
		"duplicated thin cube stays opaque and non-singular")
	var saved_data: Dictionary = _doc.to_data()
	var reload_doc := DocumentScript.new()
	add_child(reload_doc)
	reload_doc.load_project(saved_data, _doc.project_dir)
	var reloaded_node: Node3D = reload_doc.nodes.get(dup_id)
	var reloaded_mi := reloaded_node.get_node_or_null("Mesh") as MeshInstance3D if reloaded_node != null else null
	_check(reloaded_node != null and reloaded_node.visible and reloaded_node.scale.y >= 0.005 and reloaded_mi != null and reloaded_mi.material_override != null,
		"reloaded thin cube stays opaque and non-singular")
	reload_doc.queue_free()

	# Studio sky shader keeps bounded coordinates for mobile fp16 stability.
	var sky_code := FileAccess.get_file_as_string("res://src/viewport/studio_sky.gdshader")
	_check(sky_code.contains("mod(") and not sky_code.contains("456.21"),
		"studio_sky.gdshader uses bounded mod() noise safe for Mali fp16")

	# Capture probe pauses PreviewViewport so two 3D worlds never fight Mali GPU memory.
	_check(_view.begin_capture_probe(Vector2i(64, 64), 0, false), "capture probe begins cleanly")
	_check(_view._viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED,
		"capture probe disables main PreviewViewport updates while capturing")
	_view.end_capture_probe()
	_check(_view._viewport.render_target_update_mode != SubViewport.UPDATE_DISABLED,
		"end_capture_probe restores PreviewViewport updates")
	_check(_view.has_method("voxel_subdiv_for") and int(_view.call("voxel_subdiv_for", "Android")) == VoxelGI.SUBDIV_64,
		"Android VoxelGI uses SUBDIV_64 to prevent Mali OOM")


# -------------------------------------------------------------------------
# 2. Real 3D bodies
# -------------------------------------------------------------------------

func _test_marker_bodies() -> void:
	print("OBJECT VISUALS STEP: 3D marker bodies")
	for entry in [["camera", _cam_id], ["directional light", _light_id], ["omni", _omni_id], ["empty", _empty_id]]:
		var label: String = entry[0]
		var id: String = entry[1]
		var node: Node3D = _doc.nodes.get(id)
		var marker := _marker_of(id)
		_check(marker != null and marker.get_parent() == node, "the %s marker is attached to its object node" % label)
		_check(_is_mesh(marker), "the %s marker is a real mesh body, not a screen icon" % label)
		if not _is_mesh(marker):
			continue
		var mesh_instance := marker as MeshInstance3D
		_check(mesh_instance.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "the %s marker casts no shadow" % label)
		var mesh: Mesh = mesh_instance.mesh
		_check(mesh != null and mesh.get_surface_count() >= 1, "the %s marker has shaded surfaces" % label)
		_check(mesh_instance.get_aabb().size.length() > 0.08, "the %s marker has real 3D volume" % label)
		var shaded := mesh != null and mesh.get_surface_count() > 0
		if mesh != null:
			for surface in range(mesh.get_surface_count()):
				var material = mesh_instance.get_active_material(surface)
				if material is StandardMaterial3D:
					if (material as StandardMaterial3D).shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
						shaded = false
		_check(shaded, "the %s body is shaded, not an unshaded wireframe" % label)
	var camera_marker := _marker_of(_cam_id)
	var light_marker := _marker_of(_light_id)
	var empty_marker := _marker_of(_empty_id)
	if _is_mesh(camera_marker):
		_check((camera_marker as MeshInstance3D).mesh.get_surface_count() >= 3, "the camera body has a block, a lens barrel and a lens ring")
	if _is_mesh(light_marker):
		_check((light_marker as MeshInstance3D).mesh.get_surface_count() >= 2, "the light body has a solid housing plus a directional nose")
	if _is_mesh(empty_marker):
		_check((empty_marker as MeshInstance3D).mesh.get_surface_count() == 3, "the empty is a three-axis 3D triad")
	if not _has(_view, "flat_locator_needed"):
		_check(false, "EditorView exposes flat_locator_needed(id)")
		return
	_check(_view.flat_locator_needed(_cam_id) == false, "an on-screen camera does not use the flat locator")
	var cam_node: Node3D = _doc.nodes.get(_cam_id)
	var saved_pos := cam_node.position
	var saved_rot := cam_node.quaternion
	var cam := _view._camera as Camera3D
	var behind := cam.global_position + cam.global_transform.basis.z * 4.0
	_doc.set_object_transform(_cam_id, behind, Quaternion.IDENTITY, Vector3.ONE, false)
	_doc.update_marker_scales(cam)
	_check(_view.flat_locator_needed(_cam_id) == true, "a camera behind the editor camera falls back to the flat name tag")
	_doc.set_object_transform(_cam_id, saved_pos, saved_rot, Vector3.ONE, false)
	await _refresh()


# -------------------------------------------------------------------------
# 3. Frustum
# -------------------------------------------------------------------------

func _frustum_bounds(segments: Array) -> Rect2:
	var rect := Rect2()
	var first := true
	for poly in segments:
		for point in poly:
			var p: Vector2 = point
			if first:
				rect = Rect2(p, Vector2.ZERO)
				first = false
			else:
				rect = rect.expand(p)
	return rect


func _test_frustum() -> void:
	print("OBJECT VISUALS STEP: camera frustum")
	if not _has(_view, "frustum_corners") or not _has(_view, "camera_frustum_segments"):
		_check(false, "EditorView exposes frustum_corners() and camera_frustum_segments()")
		return
	var corners: Array = _view.frustum_corners(30.0, 1.5, 2.0)
	_check(corners.size() == 4, "frustum_corners returns the four far-plane corners")
	for c in corners:
		_check(_near((c as Vector3).z, -2.0, SHORT_EPS), "every far-plane corner sits at the display depth")
	var half_h := tan(deg_to_rad(15.0)) * 2.0
	var width := (corners[1] as Vector3).x - (corners[0] as Vector3).x
	var height := (corners[0] as Vector3).y - (corners[2] as Vector3).y
	_check(_near(width, 2.0 * half_h * 1.5, 0.002), "the frustum applies the real stage aspect")
	_check(_near(width / height, 1.5, 0.002), "the far-plane rectangle keeps the stage aspect ratio")
	var wide: Array = _view.frustum_corners(75.0, 1.5, 2.0)
	var wide_width := (wide[1] as Vector3).x - (wide[0] as Vector3).x
	_check(wide_width > width + 0.01, "the far-plane corner spread strictly grows with FOV")

	_check(_near(_view.stage_aspect(), float(_view._viewport.size.x) / maxf(1.0, float(_view._viewport.size.y)), 0.01), "stage_aspect reports the live stage aspect")
	var before: Array = _view.camera_frustum_segments(_cam_id)
	_check(before.size() >= 5, "the camera frustum has four rays plus the far-plane rectangle")
	var before_rect := _frustum_bounds(before)
	_doc.set_camera_fov(_cam_id, 70.0)
	await get_tree().process_frame
	var after_fov: Array = _view.camera_frustum_segments(_cam_id)
	var after_rect := _frustum_bounds(after_fov)
	_check(after_rect.size.x > before_rect.size.x + 1.0, "the frustum overlay updates when the camera FOV changes")
	_doc.set_camera_fov(_cam_id, 45.0)
	var cam_node: Node3D = _doc.nodes.get(_cam_id)
	var saved_pos := cam_node.position
	var saved_rot := cam_node.quaternion
	_doc.set_object_transform(_cam_id, saved_pos + Vector3(1.4, 0.0, 0.0), saved_rot, Vector3.ONE, false)
	await get_tree().process_frame
	var after_move: Array = _view.camera_frustum_segments(_cam_id)
	var moved_rect := _frustum_bounds(after_move)
	_check(moved_rect.position.distance_to(before_rect.position) > 1.0, "the frustum overlay follows the camera when it moves")
	_doc.set_object_transform(_cam_id, saved_pos, saved_rot, Vector3.ONE, false)
	var old_size: Vector2 = _view.size
	_view.size = Vector2(700.0, 412.0)
	_view._on_resized()
	var after_resize: Array = _view.camera_frustum_segments(_cam_id)
	var resized_rect := _frustum_bounds(after_resize)
	_check(resized_rect.size != before_rect.size, "the frustum overlay recomputes when the stage resizes")
	_view.size = old_size
	_view._on_resized()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# 4. Directional light
# -------------------------------------------------------------------------

func _test_editor_chrome_and_world() -> void:
	print("OBJECT VISUALS STEP: editor chrome isolation, probe and dark world")
	# Markers and gizmo parts are editor-only: own layer, no GI, never in probes.
	for id in [_cam_id, _light_id, _omni_id]:
		var node: Node3D = _doc.nodes.get(id)
		var marker := node.get_node_or_null("Marker") as GeometryInstance3D if node != null else null
		_check(marker != null and marker.layers == Gfx.EDITOR_LAYER
				and marker.gi_mode == GeometryInstance3D.GI_MODE_DISABLED,
			"marker %s is on the editor layer with GI disabled" % id)
		var light := node.get_node_or_null("Light") as Light3D if node != null else null
		if light != null:
			var mask: int = int(light.get_meta("_prodot_preview_mask")) if light.has_meta("_prodot_preview_mask") else light.light_cull_mask
			_check(mask & Gfx.EDITOR_LAYER == 0, "scene light %s does not light editor-only geometry" % id)
	var gizmo_ok := true
	var gizmo_parts := 0
	for part in _view._gizmo.find_children("*", "MeshInstance3D", true, false):
		gizmo_parts += 1
		var mi := part as MeshInstance3D
		if mi.layers != Gfx.EDITOR_LAYER or mi.gi_mode != GeometryInstance3D.GI_MODE_DISABLED:
			gizmo_ok = false
	_check(gizmo_parts > 0 and gizmo_ok, "every transform gizmo part is editor-only (layer 20, no GI)")
	var probe: ReflectionProbe = _view._reflection_probe
	_check(probe != null and probe.cull_mask & Gfx.EDITOR_LAYER == 0,
		"the reflection probe never captures editor-only geometry")
	_check(probe != null and not probe.box_projection, "the studio probe uses open-scene settings (no box projection)")
	var bounds := AABB(Vector3(-1, 0, -1), Vector3(2, 2, 2))
	var box: AABB = _view.reflection_probe_box_for(bounds)
	_check(box.encloses(bounds) and box.position.y <= 0.0, "the probe box encloses the scene and the floor")
	var huge: AABB = _view.reflection_probe_box_for(AABB(Vector3(-100, 0, -100), Vector3(200, 10, 200)))
	_check(huge.encloses(AABB(Vector3(-100, 0, -100), Vector3(200, 10, 200))), "a large scene still fits in the probe")
	# 0.4.1: the capture point sits in open space above every object, so no
	# object is inside the capture or beside it (objects reflected themselves).
	var lone := AABB(Vector3(-0.55, 0.0, -0.55), Vector3(1.1, 1.6, 1.1))
	var lone_box: AABB = _view.reflection_probe_box_for(lone)
	var lone_origin: Vector3 = _view.reflection_probe_origin_for(lone, lone_box)
	_check(lone_origin.y >= lone.end.y + 1.9 and lone_box.has_point(lone_origin),
		"the probe captures from above a lone object, inside its box (y=%.2f)" % lone_origin.y)
	_check(rad_to_deg(atan(0.55 / (lone_origin.y - lone.end.y))) <= 16.0,
		"the object below fills only a narrow cone of the capture")
	var set_bounds := AABB(Vector3(-10, 0, -10), Vector3(20, 8, 20))
	var set_origin: Vector3 = _view.reflection_probe_origin_for(set_bounds, _view.reflection_probe_box_for(set_bounds))
	_check(is_equal_approx(set_origin.y, 1.7), "a large set captures at eye height")
	_view._fit_reflection_probe()
	var fitted := probe.global_position + probe.origin_offset
	var scene_bounds: AABB = _doc.get_scene_bounds()
	_check(scene_bounds.size == Vector3.ZERO or fitted.y > scene_bounds.end.y or scene_bounds.end.y > 5.0,
		"the live probe captures from above the scene's objects")

	# 0.4.2: marker meshes are fixed objects in the world: one scale at every
	# zoom, so they shrink with the scene instead of covering it.
	var cam_node: Node3D = _doc.nodes.get(_omni_id)
	var saved_distance: float = _view.distance
	var sizes: Array[float] = []
	var screen_px: Array[float] = []
	for d in [6.0, 18.0]:
		_view.distance = d
		_view._apply_orbit_camera()
		_doc.update_marker_scales(_view._camera, _view.size.y)
		var marker := cam_node.get_node("Marker") as Node3D
		sizes.append(marker.scale.x)
		screen_px.append(marker.scale.x / _view.helper_world_per_pixel(cam_node.global_position))
	_view.distance = saved_distance
	_view._apply_orbit_camera()
	_check(_near(sizes[0], DocumentScript.MARKER_WORLD_SCALE, 0.0001) and _near(sizes[1], DocumentScript.MARKER_WORLD_SCALE, 0.0001),
		"marker meshes keep one world scale at every zoom (%s)" % str(sizes))
	_check(screen_px[1] < screen_px[0] * 0.6,
		"a marker shrinks on screen with the scene when the view zooms out (%s px)" % str(screen_px))
	var ortho := Camera3D.new()
	ortho.projection = Camera3D.PROJECTION_ORTHOGONAL
	ortho.size = 8.0
	_check(_near(DocumentScript.world_per_pixel(ortho, Vector3(0, 0, -50), 400.0), 0.02, 0.0001),
		"orthographic views size helpers from the camera size, not the depth")
	ortho.free()

	# Dark world: no background, ambient or reflected light in live render.
	_doc.set_sky_mode("none")
	_view.set_render_mode(true)
	await get_tree().process_frame
	var env: Environment = _view._env_node.environment
	_check(env.background_mode == Environment.BG_COLOR and env.background_color.is_equal_approx(Color.BLACK)
			and env.ambient_light_source == Environment.AMBIENT_SOURCE_DISABLED
			and env.reflected_light_source == Environment.REFLECTION_SOURCE_DISABLED,
		"a dark world renders black with no ambient or reflected light")
	_check(_view._preview_headlight.light_cull_mask == Gfx.EDITOR_LAYER,
		"in live render the headlight only lights editor markers")
	_doc.set_sky_mode("studio")
	await get_tree().process_frame
	_check(env.background_mode == Environment.BG_SKY and env.ambient_light_source == Environment.AMBIENT_SOURCE_BG,
		"the studio sky lights and reflects through the background")
	_view.set_render_mode(false)
	await get_tree().process_frame
	_check(env.ambient_light_source == Environment.AMBIENT_SOURCE_COLOR and _view._preview_headlight.light_cull_mask == 0xFFFFF,
		"Preview keeps its editing ambient and headlight")
	_doc.set_sky_mode("none")
	await _refresh()


func _test_directional_light() -> void:
	print("OBJECT VISUALS STEP: directional light")
	if not _has(_view, "light_ground_hit") or not _has(_view, "light_arrow_segments") or not _has(_view, "arrow_endpoint"):
		_check(false, "EditorView exposes light_ground_hit(), arrow_endpoint() and light_arrow_segments()")
		return
	var down_hit: Dictionary = _view.light_ground_hit(Vector3(1.0, 4.0, 2.0), Vector3(0.0, -1.0, 0.0))
	_check(bool(down_hit.get("visible", false)), "a downward light reports a ground hit")
	_check(_v_near(down_hit.get("point", Vector3.ZERO), Vector3(1.0, 0.0, 2.0), SHORT_EPS), "the ground hit equals the analytic intersection")
	var up_hit: Dictionary = _view.light_ground_hit(Vector3(1.0, 4.0, 2.0), Vector3(0.0, 1.0, 0.0))
	_check(not bool(up_hit.get("visible", true)), "an upward light reports no ground hit")
	var flat_hit: Dictionary = _view.light_ground_hit(Vector3(1.0, 4.0, 2.0), Vector3(1.0, 0.0, 0.0))
	_check(not bool(flat_hit.get("visible", true)), "a horizontal light reports no ground hit")

	# Point the document light straight down so the analytic endpoint is known.
	var down_rot := Quaternion(Vector3.RIGHT, deg_to_rad(-90.0))
	_doc.set_object_transform(_light_id, Vector3(0.0, 4.0, 2.0), down_rot, Vector3.ONE, false)
	await _refresh()
	var node: Node3D = _doc.nodes.get(_light_id)
	var direction := (-node.global_transform.basis.z).normalized()
	_check(_near(direction.y, -1.0, SHORT_EPS), "the light's real direction is -basis.z")
	var hit: Dictionary = _view.light_ground_hit(node.global_position, direction)
	_check(bool(hit.get("visible", false)), "the document directional light hits the ground")
	_check(_v_near(hit.get("point", Vector3.ZERO), Vector3(0.0, 0.0, 2.0), SHORT_EPS), "the document light endpoint is the analytic ground point")
	# 0.4.2: the sun arrow is a fixed SUN_ARROW_M along the real direction; it
	# does not end on the ground point (a sun has no position).
	var end: Vector3 = _view.arrow_endpoint(_light_id)
	_check((end - node.global_position).normalized().distance_to(direction) < 0.001,
		"the arrow follows the light's real direction")
	var arrow_m: float = (end - node.global_position).length()
	_check(_near(arrow_m, _view.SUN_ARROW_M, 0.001), "the arrow is a fixed %.2f m in the world (%.3f)" % [_view.SUN_ARROW_M, arrow_m])
	var segments: Array = _view.light_arrow_segments(_light_id)
	_check(segments.size() >= 4, "the sun helper includes a disk ring, a shaft and a two-stroke arrowhead")
	var origin_screen: Vector2 = _view.world_to_screen(node.global_position)
	var end_screen: Vector2 = _view.world_to_screen(end)
	var shaft := _find_segment(segments, origin_screen, end_screen, 1.5)
	_check(not shaft.is_empty(), "the directional shaft joins the light body to the arrow end")
	if not shaft.is_empty():
		_check(shaft[1].distance_to(end_screen) < 1.5, "the projected arrow endpoint matches the helper")
		_check(shaft[0].distance_to(origin_screen) < 1.5, "the arrow starts at the light body")
	# An upward light draws no fake ground ring.
	var up_rot := Quaternion(Vector3.RIGHT, deg_to_rad(90.0))
	_doc.set_object_transform(_light_id, Vector3(0.0, 4.0, 2.0), up_rot, Vector3.ONE, false)
	await _refresh()
	_check(not bool(_view.light_ground_hit(node.global_position, (-node.global_transform.basis.z).normalized()).get("visible", true)), "the document upward light has no ground hit")
	if _has(_view, "light_ground_ring_visible"):
		_check(not _view.light_ground_ring_visible(_light_id), "the ground ring is hidden when the light points up")
	_doc.set_object_transform(_light_id, Vector3(0.0, 4.0, 2.0), down_rot, Vector3.ONE, false)
	await _refresh()


# -------------------------------------------------------------------------
# 5. Omni footprint
# -------------------------------------------------------------------------

func _test_omni_light() -> void:
	print("OBJECT VISUALS STEP: omni footprint")
	if not _has(_view, "footprint_radius") or not _has(_view, "footprint_segments") or not _has(_view, "footprint_visible"):
		_check(false, "EditorView exposes footprint_radius(), footprint_segments() and footprint_visible()")
		return
	var obj: Dictionary = _doc.get_object(_omni_id)
	_check(_near(_view.footprint_radius(obj), float(obj.get("light_range", 0.0)), SHORT_EPS), "footprint_radius equals the object's real light_range")
	var segments: Array = _view.footprint_segments(_omni_id)
	_check(segments.size() == 1, "the omni ground aid is the single real sphere/plane intersection circle")
	if segments.size() == 1:
		for i in range(segments.size()):
			var ring: PackedVector2Array = segments[i]
			_check(ring.size() >= 24, "the omni ground circle %d is a real projected circle" % (i + 1))
	_check(_view.footprint_visible(_omni_id), "the ground circle is drawn for an omni whose range sphere crosses the floor")
	_check(_view.light_arrow_segments(_omni_id).is_empty(), "an omni gets no directional arrow")
	var node: Node3D = _doc.nodes.get(_omni_id)
	var saved := node.position
	var radius: float = _view.footprint_radius(_doc.get_object(_omni_id))
	_doc.set_object_transform(_omni_id, Vector3(saved.x, -1.0, saved.z), node.quaternion, node.scale, false)
	await _refresh()
	_check(_view.footprint_visible(_omni_id), "a sphere crossing below the floor keeps its real intersection")
	_check(_view.footprint_segments(_omni_id).size() == 1, "the crossing sphere's ground aid is one analytic circle")
	_doc.set_object_transform(_omni_id, Vector3(saved.x, -(radius + 2.0), saved.z), node.quaternion, node.scale, false)
	await _refresh()
	_check(not _view.footprint_visible(_omni_id), "the footprint hides when the range sphere is fully below the ground plane")
	_check(_view.footprint_segments(_omni_id).is_empty(), "no footprint geometry is drawn for a fully buried sphere")
	_doc.set_object_transform(_omni_id, saved, node.quaternion, node.scale, false)


func _test_spot_area_and_text_objects() -> void:
	print("OBJECT VISUALS STEP: spot, area lights, text & 3D text")
	var spot_id: String = _doc.add_light("spot", Vector3(1.0, 3.0, 1.0))
	var spot_node: Node3D = _doc.nodes.get(spot_id)
	_check(spot_node != null and spot_node.get_node_or_null("Light") is SpotLight3D, "spot light spawns SpotLight3D")
	_check(not _view.spot_helper_segments(spot_id).is_empty(), "spot light generates cone helper segments")

	var area_id: String = _doc.add_light("area", Vector3(-1.0, 3.0, 1.0))
	var area_node: Node3D = _doc.nodes.get(area_id)
	_check(area_node != null and area_node.get_node_or_null("Light") is SpotLight3D, "area softbox spawns soft wide SpotLight3D")
	_check(not _view.area_helper_segments(area_id).is_empty(), "area light generates panel helper segments")

	var t3d_id: String = _doc.add_text(true, Vector3(0.0, 1.0, 0.0))
	var t3d_node: Node3D = _doc.nodes.get(t3d_id)
	var t3d_mi := t3d_node.get_node_or_null("Mesh") as MeshInstance3D if t3d_node != null else null
	_check(t3d_mi != null and t3d_mi.mesh is TextMesh, "3D Text spawns MeshInstance3D with TextMesh")
	_doc.set_text_property(t3d_id, "text_content", "Hello 3D")
	_doc.set_text_property(t3d_id, "text_depth", 0.25)
	_check(t3d_mi != null and (t3d_mi.mesh as TextMesh).text == "Hello 3D" and _near((t3d_mi.mesh as TextMesh).depth, 0.25), "3D Text updates content and depth")

	var txt_id: String = _doc.add_text(false, Vector3(0.0, 2.0, 0.0))
	var txt_node: Node3D = _doc.nodes.get(txt_id)
	var txt_lbl := txt_node.get_node_or_null("Label") as Label3D if txt_node != null else null
	_check(txt_lbl != null, "Text spawns Label3D")
	_doc.set_text_property(txt_id, "text_content", "Caption")
	_doc.set_text_property(txt_id, "text_billboard", 1)
	_check(txt_lbl != null and txt_lbl.text == "Caption" and txt_lbl.billboard == BaseMaterial3D.BILLBOARD_ENABLED, "Text updates content and billboard")

	for tmp_id in [spot_id, area_id, t3d_id, txt_id]:
		_doc.delete_object(tmp_id)
	await _refresh()
	await _refresh()


# -------------------------------------------------------------------------
# 6. Overlay picking
# -------------------------------------------------------------------------

func _midpoint(poly: PackedVector2Array) -> Vector2:
	if poly.size() < 2:
		return Vector2.INF
	return (poly[0] + poly[poly.size() - 1]) * 0.5


## Find the exact two-point helper segment between two projected endpoints.
func _find_segment(segments: Array, a: Vector2, b: Vector2, epsilon: float) -> PackedVector2Array:
	for poly in segments:
		var line: PackedVector2Array = poly
		if line.size() != 2:
			continue
		if line[0].distance_to(a) <= epsilon and line[1].distance_to(b) <= epsilon:
			return line
		if line[0].distance_to(b) <= epsilon and line[1].distance_to(a) <= epsilon:
			return line
	return PackedVector2Array()


func _only_visible(ids: Array) -> void:
	for entry in _doc.objects:
		var id := str(entry.get("id", ""))
		_doc.set_object_visible(id, ids.has(id))
	for _i in 2:
		await get_tree().process_frame


func _test_picking() -> void:
	print("OBJECT VISUALS STEP: overlay picking")
	if not _has(_view, "pick_marker_overlay"):
		_check(false, "EditorView exposes pick_marker_overlay()")
		return
	await _only_visible([_cam_id])
	var frustum: Array = _view.camera_frustum_segments(_cam_id)
	_check(not frustum.is_empty(), "the camera frustum is available for picking")
	if not frustum.is_empty():
		var point := _midpoint(frustum[0] as PackedVector2Array)
		_check(_view.pick_marker_overlay(point) == _cam_id, "tapping the camera frustum selects the camera")
		_view._pick(point)
		_check(_doc.selected_id == _cam_id, "the normal tap path selects the camera on its frustum")

	await _only_visible([_light_id])
	var arrow: Array = _view.light_arrow_segments(_light_id)
	_check(not arrow.is_empty(), "the directional arrow is available for picking")
	if not arrow.is_empty():
		var point := _midpoint(arrow[0] as PackedVector2Array)
		_check(_view.pick_marker_overlay(point) == _light_id, "tapping the directional arrow selects the light")

	await _only_visible([_omni_id])
	var footprint: Array = _view.footprint_segments(_omni_id)
	_check(not footprint.is_empty(), "the omni footprint is available for picking")
	if not footprint.is_empty():
		var point := _midpoint(footprint[0] as PackedVector2Array)
		_check(_view.pick_marker_overlay(point) == _omni_id, "tapping the omni footprint selects the omni")

	await _only_visible([_empty_id])
	var node: Node3D = _doc.nodes.get(_empty_id)
	var origin_point: Vector2 = _view.world_to_screen(node.global_position)
	_check(_view.pick_marker_overlay(origin_point + Vector2(0.0, 18.0)) == _empty_id, "the existing 26 px origin target still selects the object")

	await _only_visible([_omni_id])
	var hidden_point: Vector2 = _view.world_to_screen(_doc.nodes.get(_omni_id).global_position)
	_doc.set_object_visible(_omni_id, false)
	await get_tree().process_frame
	_check(_view.pick_marker_overlay(hidden_point) == "", "a hidden object is not pickable through its overlay")
	_doc.set_object_visible(_omni_id, true)
	for entry in _doc.objects:
		_doc.set_object_visible(str(entry.get("id", "")), true)
	for _i in 2:
		await get_tree().process_frame


# -------------------------------------------------------------------------
# 7. Inspector action
# -------------------------------------------------------------------------

func _labels_under(root: Node) -> Array[Label]:
	var found: Array[Label] = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		if node is Label:
			found.append(node as Label)
	return found


func _buttons_under(root: Node) -> Array[Button]:
	var found: Array[Button] = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		if node is Button:
			found.append(node as Button)
	return found


func _button_with_text(root: Node, text_value: String) -> Button:
	for button in _buttons_under(root):
		if button.text.strip_edges() == text_value:
			return button
	return null


func _label_text(root: Node) -> String:
	var text_value := ""
	for label in _labels_under(root):
		text_value += label.text + "\n"
	return text_value


func _test_inspector_action() -> void:
	print("OBJECT VISUALS STEP: inspector look through")
	_doc.set_selection(_cam_id)
	await get_tree().process_frame
	await get_tree().process_frame
	# The inspector is a real workspace panel now, so it enters the tree when
	# the user opens it; that is also when it builds its first section set.
	_editor.set_workspace("scene")
	_editor._toggle_scene_panel("inspector")
	for _i in 2:
		await get_tree().process_frame
	var inspector = _editor._inspector
	_check(inspector != null, "the editor inspector is available")
	if inspector == null:
		return
	var text_value := _label_text(inspector)
	_check(not text_value.contains("layout reference"), "the old layout-reference-only hint is gone")
	var action := _button_with_text(inspector, "Look through")
	_check(action != null, "the Camera section exposes a Look through action")
	if action == null:
		return
	_check(action.custom_minimum_size == Vector2(96.0, 44.0), "Look through is a 96x44 primary action")
	_check(_view.is_look_through() == false, "pressing the action is required to enter look-through")
	action.pressed.emit()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(_view.is_look_through(), "pressing Look through enters a real look-through mode")
	_editor._exit_look_through()
	await get_tree().process_frame
	await get_tree().process_frame
	_editor._toggle_scene_panel("inspector")
	await get_tree().process_frame


# -------------------------------------------------------------------------
# 8. Look-through
# -------------------------------------------------------------------------

func _xform_near(a: Transform3D, b: Transform3D) -> bool:
	if a.origin.distance_to(b.origin) > 0.002:
		return false
	return (
		a.basis.x.distance_to(b.basis.x) < 0.002
		and a.basis.y.distance_to(b.basis.y) < 0.002
		and a.basis.z.distance_to(b.basis.z) < 0.002
	)


func _test_look_through() -> void:
	print("OBJECT VISUALS STEP: look-through")
	if not _has(_editor, "_enter_look_through") or not _has(_editor, "_exit_look_through") or not _has(_view, "enter_look_through") or not _has(_view, "exit_look_through") or not _has(_view, "is_look_through"):
		_check(false, "the editor and view expose the look-through lifecycle")
		return
	var cam_node: Node3D = _doc.nodes.get(_cam_id)
	if cam_node == null:
		_check(false, "the camera object exists for look-through")
		return
	var saved_xform: Transform3D = _view._camera.global_transform
	var saved_fov: float = _view._camera.fov
	var saved_target: Vector3 = _view.target
	var saved_yaw: float = _view.yaw
	var saved_pitch: float = _view.pitch
	var saved_distance: float = _view.distance
	var saved_grid: bool = _view.grid_enabled()
	var saved_markers: bool = _doc.markers_hidden
	var saved_hud: bool = _view._hud_root.visible
	var saved_nav: bool = _view._nav_gizmo.visible

	# Seed the workbench surfaces that must not leak into the clean
	# document-camera view: a real rig engaged from the context row and a
	# rotoscope reference. The shell mounts the Rig panel as reserved content.
	var probe_rig: String = _doc.rig_system.create_rig("Overlay Probe", Vector3(0.0, 0.0, 0.0))
	_check(probe_rig != "", "the look-through fixture has an active rig")
	_doc.media_system.load_data({"media": {"audio": [], "video_refs": [{
		"id": "look_ref",
		"name": "Look reference",
		"dir": "video_refs/look_ref",
		"fps": 2,
		"duration": 8.0,
		"width": 16,
		"height": 16,
	}]}}, "")
	_editor.set_workspace("rig")
	await get_tree().process_frame
	await get_tree().process_frame
	var rig_strip: Control = _editor.call("contextual_strip")
	var pose_button: Button = rig_strip.call("action_button", "pose") if rig_strip != null else null
	var add_bone: Button = rig_strip.call("action_button", "rig_add") if rig_strip != null else null
	_check(pose_button != null and pose_button.is_visible_in_tree(),
		"the Pose control is reachable on the Rig workspace before look-through")
	_check(add_bone != null and add_bone.is_visible_in_tree(),
		"Add bone is reachable on the Rig workspace before look-through")
	if pose_button != null:
		pose_button.pressed.emit()
	for _i in 3:
		await get_tree().process_frame
	var video_overlay = _editor._video_overlay
	var rig_overlay = _editor._rig_overlay
	_check(video_overlay != null and video_overlay.visible, "the rotoscope is visible before look-through")
	_check(rig_overlay != null and rig_overlay.is_enabled(), "the rig overlay is enabled from the Rig context row before look-through")

	var float_content = _editor._rig_float.content()
	var transport_visible: bool = _editor._transport_bar.visible
	var animate_visible: bool = _editor._timeline_expanded
	var sheet_visible: bool = _editor._timeline.sheet_visible()
	_check(float_content == _editor._rig_panel, "the Rig float owns the one Rig panel")
	_check(_editor._rig_float.visible, "the Rig float is open over Scene")
	_check(transport_visible, "the shared transport is visible with the Rig float")
	_check(not animate_visible, "the Scene timeline stays closed with the Rig float")

	_editor._enter_look_through(_cam_id)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(_view.is_look_through(), "the view reports look-through mode")
	_check(_view.look_through_camera_id() == _cam_id, "look-through names the document camera it copied")
	var doc_camera := cam_node.get_node_or_null("Camera") as Camera3D
	_check(doc_camera != null and not doc_camera.current, "the document camera node stays inactive")
	_check(_xform_near(_view._camera.global_transform, cam_node.global_transform), "the editor camera copies the document camera transform")
	_check(doc_camera != null and _near(_view._camera.fov, doc_camera.fov, SHORT_EPS), "the editor camera copies the document camera FOV")
	_check(not _view.grid_enabled(), "the grid hides in look-through")
	_check(_doc.markers_hidden, "3D markers hide in look-through")
	_check(not _view._hud_root.visible, "the editor HUD hides in look-through")
	_check(not _view._nav_gizmo.visible, "the navigation gizmo hides in look-through")
	_check(not _view._gizmo.visible, "the transform gizmo hides in look-through")
	if _has(_view, "editing_chrome_visible"):
		_check(not _view.editing_chrome_visible(), "selection and editing chrome are suppressed in look-through")
	_check(not _editor._context_bar.visible and (rig_strip == null or not rig_strip.is_visible_in_tree()), "the context tools hide in look-through")
	_check(_editor._workspace_bar.workspace_chip().text.begins_with("Camera:"),
		"the top bar chip names the camera in look-through")
	_check(_editor._workspace_bar.action_button("exit_camera").visible,
		"the top bar keeps the Exit camera control")
	_check(_editor._workspace_panel.mode() == _editor._workspace_panel.Mode.HIDDEN,
		"the overlay panel yields the frame in look-through")
	_check(_editor._rig_float.content() == float_content,
		"the Rig float keeps its content while hidden in look-through")
	_check(not _editor._transport_bar.visible, "the transport hides in look-through")
	_check(not _editor._rig_float.visible,
		"the Rig float hides in look-through")
	_check(_editor._timeline_expanded == animate_visible
		and _editor._timeline.sheet_visible() == sheet_visible,
		"the Scene timeline keeps its state in look-through")
	_check(video_overlay != null and not video_overlay.visible, "the rotoscope hides in look-through")
	_check(rig_overlay != null and not rig_overlay.is_enabled(), "the rig overlay disables in look-through")
	_check(rig_strip == null or not rig_strip.is_visible_in_tree() or rig_strip.call("action_button", "pose") == null, "Pose is not reachable on the clean look-through view")
	_check(rig_strip == null or not rig_strip.is_visible_in_tree() or rig_strip.call("action_button", "rig_add") == null, "Add bone is not reachable in look-through")

	# Orbit and pan gestures are ignored, and _process must not overwrite the
	# copied camera with the orbit target.
	var frozen: Transform3D = _view._camera.global_transform
	_view._orbit(Vector2(90.0, 45.0))
	var drag := InputEventScreenDrag.new()
	drag.index = 0
	drag.position = Vector2(300.0, 200.0)
	drag.relative = Vector2(60.0, 20.0)
	_view._gui_input(drag)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(_xform_near(_view._camera.global_transform, frozen), "a simulated orbit drag does not move the look-through camera")

	# Playback and the timeline stay live.
	_doc.seek(0.0, true)
	_doc.play()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(_doc.is_playing, "playback keeps running in look-through")
	_check(_doc.current_time > 0.0, "the timeline clock advances in look-through")
	_doc.pause()

	var exit_button: Button = _view.look_through_exit_button() if _has(_view, "look_through_exit_button") else null
	_check(exit_button != null and exit_button.visible, "the persistent Exit camera control is visible")
	if exit_button != null:
		_check(exit_button.size == Vector2(96.0, 44.0) or exit_button.custom_minimum_size == Vector2(96.0, 44.0), "Exit camera is exactly 96x44")
		_check(_near(exit_button.position.x, 12.0, 0.5) and _near(exit_button.position.y, 12.0, 0.5), "Exit camera sits at the stage's top-left with a 12 dp inset")
		exit_button.pressed.emit()
		await get_tree().process_frame
		await get_tree().process_frame
	_check(not _view.is_look_through(), "pressing Exit camera leaves look-through")
	_check(_xform_near(_view._camera.global_transform, saved_xform), "exiting restores the exact saved editor transform")
	_check(_near(_view._camera.fov, saved_fov, SHORT_EPS), "exiting restores the saved editor FOV")
	_check(_near(_view.target.x, saved_target.x, SHORT_EPS) and _near(_view.yaw, saved_yaw, SHORT_EPS) and _near(_view.pitch, saved_pitch, SHORT_EPS) and _near(_view.distance, saved_distance, SHORT_EPS), "exiting restores the saved orbit state")
	_check(_view.grid_enabled() == saved_grid, "exiting restores the grid state")
	_check(_doc.markers_hidden == saved_markers, "exiting restores the marker state")
	_check(_view._hud_root.visible == saved_hud, "exiting restores the editor HUD")
	_check(_view._nav_gizmo.visible == saved_nav, "exiting restores the navigation gizmo")
	_check(video_overlay != null and video_overlay.visible, "exiting restores the rotoscope")
	_check(rig_overlay != null and rig_overlay.is_enabled(), "exiting restores the rig overlay")
	_check(rig_strip != null and rig_strip.is_visible_in_tree(), "exiting restores the Rig contextual strip")
	_check(_editor._transport_bar.visible == transport_visible, "exiting restores the transport")
	_check(_editor._workspace_panel.mode() == _editor._workspace_panel.Mode.HIDDEN,
		"exiting keeps the overlay host hidden")
	_check(_editor._rig_float.visible and _editor._rig_float.content() == _editor._rig_panel,
		"exiting restores the Rig float and its panel")
	_check(_editor._timeline_expanded == animate_visible
		and _editor._timeline.sheet_visible() == sheet_visible,
		"exiting leaves the Scene timeline state alone")
	_check(not _editor._workspace_bar.workspace_chip().visible,
		"exiting hides the camera chip")
	pose_button = rig_strip.call("action_button", "pose") if rig_strip != null else null
	add_bone = rig_strip.call("action_button", "rig_add") if rig_strip != null else null
	_check(pose_button != null and pose_button.is_visible_in_tree() and add_bone != null and add_bone.is_visible_in_tree(),
		"exiting makes the Rig controls reachable again")
	if exit_button != null:
		_check(not exit_button.visible, "the Exit camera control hides when look-through ends")

	# Android back exits look-through first and never closes the project.
	_editor._enter_look_through(_cam_id)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(_view.is_look_through(), "look-through re-enters for the back test")
	_editor._closing = false
	var handled: bool = _editor.handle_back()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(handled, "handle_back consumes the Android back event")
	_check(not _view.is_look_through(), "Android back exits look-through")
	_check(not _editor._closing, "Android back does not close the editor while look-through is active")
	_check(_editor.doc != null and is_instance_valid(_editor) and _editor.is_inside_tree(), "the editor and project stay open after back")

	# Leave the shared editor in its editing arrangement for the capture step.
	_editor.close_rig_float()
	_editor.close_render_float()
	_editor.set_workspace("scene")
	await get_tree().process_frame
	if probe_rig != "":
		_doc.rig_system.delete_rig(probe_rig)
	_doc.media_system.load_data({"media": {"audio": [], "video_refs": []}}, "")
	for _i in 2:
		await get_tree().process_frame


# -------------------------------------------------------------------------
# 8b. Navigation joystick (viewport and camera view)
# -------------------------------------------------------------------------

func _frames(count: int) -> void:
	for _i in count:
		await get_tree().process_frame


func _test_joystick() -> void:
	print("OBJECT VISUALS STEP: joystick")
	if not _has(_view, "set_joystick_enabled") or not _has(_editor, "set_joystick_enabled"):
		_check(false, "the view and shell expose the navigation joystick")
		return
	var prior := bool(Prefs.get_value("editor.joystick", false))
	var controls: Dictionary = _view.joystick_controls()
	var root: Control = controls["root"]
	var move: Control = controls["move"]
	var look: Control = controls["look"]
	var toggle: Button = controls["toggle"]
	_editor.set_joystick_enabled(false)
	await _frames(2)
	_check(not _view.joystick_enabled() and not root.visible, "the joystick is hidden while the preference is off")
	_editor.set_joystick_enabled(true)
	await _frames(2)
	_check(bool(Prefs.get_value("editor.joystick", false)), "turning the joystick on persists the preference")
	_check(root.visible and move.is_visible_in_tree() and look.is_visible_in_tree()
		and controls["up"].is_visible_in_tree() and controls["down"].is_visible_in_tree(),
		"move, look, up and down controls show in the editor view")
	var kids: Array = _view.get_children()
	_check(kids[kids.size() - 1] == _view._hud_root, "the HUD stays the top viewport layer with the joystick")
	var view_rect := Rect2(Vector2.ZERO, _view.size)
	_check(view_rect.encloses(Rect2(move.position, move.size)) and view_rect.encloses(Rect2(look.position, look.size))
		and move.position.x < look.position.x, "the move stick sits bottom-left and the look stick bottom-right")
	_check(not toggle.visible, "the camera-view toggle is hidden in the editor view")

	# Stick response: dead zone, full rim, finer than linear in between.
	var centre: Vector2 = move.size * 0.5
	var radius: float = move.radius
	_check(move.value_for_point(centre) == Vector2.ZERO, "the stick centre is a dead zone")
	var rim: Vector2 = move.value_for_point(centre + Vector2(0.0, -radius * 2.0))
	_check(_near(rim.y, -1.0, 0.001) and _near(rim.x, 0.0, 0.001), "pushing past the rim reads full forward")
	var half: Vector2 = move.value_for_point(centre + Vector2(radius * 0.5, 0.0))
	_check(half.x > 0.0 and half.x < 0.5, "half deflection gives finer than linear control")

	# Editor view: walk on the ground plane, turn in place, rise.
	await _frames(2)
	var yaw0: float = _view.yaw
	var target0: Vector3 = _view.target
	_view.apply_joystick_input(Vector2(0.0, -1.0), Vector2.ZERO, 0.0, 0.5)
	var walked: Vector3 = _view.target - target0
	var forward := Vector3(-sin(yaw0), 0.0, -cos(yaw0))
	_check(walked.length() > 0.05 and walked.normalized().dot(forward) > 0.99 and _near(walked.y, 0.0, 0.0001),
		"the move stick walks the view forward on the ground plane")
	await _frames(2)
	var eye: Vector3 = _view._camera.global_position
	var yaw1: float = _view.yaw
	_view.apply_joystick_input(Vector2.ZERO, Vector2(1.0, 0.0), 0.0, 0.3)
	await _frames(2)
	_check(not _near(_view.yaw, yaw1, 0.01), "the look stick turns the view")
	_check(_v_near(_view._camera.global_position, eye, 0.002), "the look stick turns the view in place")
	var rise_y: float = _view.target.y
	_view.apply_joystick_input(Vector2.ZERO, Vector2.ZERO, 1.0, 0.5)
	_check(_view.target.y > rise_y + 0.05, "the up control raises the view")

	# A held stick drives every frame and keeps the viewport rendering.
	move.press_at(centre + Vector2(0.0, -radius))
	var held_from: Vector3 = _view.target
	await _frames(3)
	_check(_view.is_interactive() and not _view.target.is_equal_approx(held_from),
		"a held stick moves the view each frame and keeps it rendering")
	move.release()
	await _frames(2)
	_check(not _view.is_interactive(), "releasing the stick ends continuous rendering")

	# Camera view: the sticks and drag-look fly the document camera.
	var cam_node: Node3D = _doc.nodes.get(_cam_id)
	var start: Transform3D = cam_node.global_transform
	_editor._enter_look_through(_cam_id)
	await _frames(2)
	_check(_view.is_look_through(), "the joystick test enters the camera view")
	_check(toggle.visible and toggle.button_pressed, "the camera view shows the joystick toggle, switched on")
	_check(root.visible, "the sticks stay usable in the camera view")
	_view.apply_joystick_input(Vector2(0.0, -1.0), Vector2.ZERO, 0.0, 0.5)
	var flown: Vector3 = cam_node.global_transform.origin - start.origin
	var view_dir: Vector3 = -start.basis.orthonormalized().z
	_check(flown.length() > 0.5 and flown.normalized().dot(view_dir) > 0.99,
		"the move stick flies the document camera along its view")
	_check(_xform_near(_view._camera.global_transform, cam_node.global_transform), "the camera view follows the flown camera")
	var right_before: Vector3 = cam_node.global_transform.basis.orthonormalized().x
	var dir_before: Vector3 = -cam_node.global_transform.basis.orthonormalized().z
	var press := InputEventScreenTouch.new()
	press.index = 0
	press.pressed = true
	press.position = Vector2(300.0, 200.0)
	_view._gui_input(press)
	var drag := InputEventScreenDrag.new()
	drag.index = 0
	drag.position = Vector2(380.0, 200.0)
	drag.relative = Vector2(80.0, 0.0)
	_view._gui_input(drag)
	var dir_after: Vector3 = -cam_node.global_transform.basis.orthonormalized().z
	_check(dir_after.angle_to(dir_before) > 0.1 and dir_after.dot(right_before) > 0.0,
		"dragging right in the camera view turns the camera right")
	var start_tilt := absf(start.basis.orthonormalized().x.y)
	_check(start_tilt > 0.01 or absf(cam_node.global_transform.basis.orthonormalized().x.y) < 0.01,
		"drag-look keeps a level camera level (no roll)")
	var release := InputEventScreenTouch.new()
	release.index = 0
	release.pressed = false
	release.position = drag.position
	_view._gui_input(release)
	await _frames(2)
	_check(not _view._pilot_edit_open, "releasing every control closes the camera flight edit")
	_editor._undo()
	await _frames(2)
	# Undo rebuilds the scene nodes from the snapshot; read the live node.
	cam_node = _doc.nodes.get(_cam_id)
	_check(cam_node != null and _xform_near(cam_node.global_transform, start), "one undo restores the camera flown in the camera view")
	if cam_node == null:
		_view.exit_look_through()
		_editor.set_joystick_enabled(prior)
		return

	toggle.button_pressed = false
	await _frames(2)
	_check(not _view.joystick_enabled() and not root.visible, "the camera-view toggle hides the sticks")
	_check(not bool(Prefs.get_value("editor.joystick", true)), "the camera-view toggle saves the choice")
	var still: Transform3D = cam_node.global_transform
	_view._gui_input(press)
	_view._gui_input(drag)
	_view._gui_input(release)
	_check(_xform_near(cam_node.global_transform, still), "with the joystick off a drag in the camera view moves nothing")
	_view.exit_look_through()
	await _frames(2)
	_check(not toggle.visible, "the joystick toggle hides when the camera view ends")
	_editor.set_joystick_enabled(prior)
	await _frames(1)


# -------------------------------------------------------------------------
# 9. xvfb capture
# -------------------------------------------------------------------------

func _display_available() -> bool:
	return DisplayServer.get_name() != "headless"


func _capture_dir() -> String:
	DirAccess.make_dir_recursive_absolute(CAPTURE_DIR)
	return CAPTURE_DIR


func _grab_window(tag: String) -> Image:
	for _i in 3:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image: Image = get_viewport().get_texture().get_image()
	if image != null:
		image.save_png(_capture_dir().path_join(tag))
	return image


func _pixel_at(image: Image, ui_point: Vector2) -> Color:
	if image == null:
		return Color.BLACK
	var rect: Vector2 = get_viewport().get_visible_rect().size
	if rect.x <= 0.0 or rect.y <= 0.0:
		return Color.BLACK
	# `ui_point` is relative to the view control; the captured image is the
	# whole window, so shift by the stage's global origin first.
	var window_point := ui_point
	if _view != null:
		window_point += _view.get_global_rect().position
	var scale := Vector2(image.get_size()) / rect
	var p := Vector2i(window_point * scale)
	if p.x < 0 or p.y < 0 or p.x >= image.get_width() or p.y >= image.get_height():
		return Color.BLACK
	return image.get_pixel(p.x, p.y)


func _luma(color: Color) -> float:
	return color.r * 0.2126 + color.g * 0.7152 + color.b * 0.0722


func _sample_body(image: Image, id: String, label: String) -> void:
	var node: Node3D = _doc.nodes.get(id)
	if node == null:
		_check(false, "the %s is available for the capture sample" % label)
		return
	var center: Vector2 = _view.world_to_screen(node.global_position)
	var background: Vector2 = center + Vector2(70.0, 0.0)
	if background.x > _view.size.x - 8.0:
		background = center - Vector2(70.0, 0.0)
	var body_color := _pixel_at(image, center)
	var background_color := _pixel_at(image, background)
	var difference := absf(_luma(body_color) - _luma(background_color))
	_check(difference > 0.035, "the projected %s body reads against the nearby background (%.3f luma difference)" % [label, difference])


func _test_capture() -> void:
	print("OBJECT VISUALS STEP: captures")
	if not _display_available():
		print("OBJECT VISUALS SKIP: xvfb capture skipped (headless display)")
		return
	_capture_dir()
	_doc.markers_hidden = false
	_view.set_grid_enabled(true)
	_view.set_view_preset("Persp")
	# Frame the whole object set. Scene bounds ignore the marker bodies, so an
	# automatic frame only finds the cube and clips the light at the top.
	_view.target = Vector3(1.0, 2.0, 1.5)
	_view.distance = 16.0
	if _has(_view, "_apply_orbit_camera"):
		_view._apply_orbit_camera()
	if _has(_view, "_repaint"):
		_view._repaint()
	_doc.set_selection(_cam_id)
	for _i in 4:
		await get_tree().process_frame
	var image := await _grab_window("objects.png")
	_check(image != null, "the editing stage capture is written at 915x412")
	if image != null:
		_check(image.get_width() == STAGE_SIZE.x and image.get_height() == STAGE_SIZE.y, "the editing capture is exactly 915x412")
		_sample_body(image, _cam_id, "camera")
		_sample_body(image, _light_id, "directional light")

	# Close-up of the camera body, frustum and the directional arrow.
	_view.target = Vector3(2.0, 1.9, 2.6)
	_view.distance = 7.5
	if _has(_view, "_apply_orbit_camera"):
		_view._apply_orbit_camera()
	if _has(_view, "_repaint"):
		_view._repaint()
	for _i in 4:
		await get_tree().process_frame
	var camera_image := await _grab_window("camera-frustum-915x412.png")
	_check(camera_image != null, "the camera body and frustum capture is written at 915x412")
	if camera_image != null:
		_check(camera_image.get_width() == STAGE_SIZE.x and camera_image.get_height() == STAGE_SIZE.y, "the camera capture is exactly 915x412")

	# The omni footprint is the range cue.
	_view.target = Vector3(2.0, 0.7, 1.0)
	_view.distance = 8.0
	if _has(_view, "_apply_orbit_camera"):
		_view._apply_orbit_camera()
	if _has(_view, "_repaint"):
		_view._repaint()
	for _i in 4:
		await get_tree().process_frame
	var omni_image := await _grab_window("omni-footprint-915x412.png")
	_check(omni_image != null, "the omni footprint capture is written at 915x412")
	if omni_image != null:
		_check(omni_image.get_width() == STAGE_SIZE.x and omni_image.get_height() == STAGE_SIZE.y, "the omni capture is exactly 915x412")

	# The real look-through state, with the persistent Exit control on top.
	# Aim the blank document camera at the cube for the capture: its authored
	# rotation is almost horizontal and would show an empty stage. Restore the
	# authored transform afterwards.
	var cam_node: Node3D = _doc.nodes.get(_cam_id)
	var saved_position := cam_node.position
	var saved_rotation := cam_node.quaternion
	var saved_scale := cam_node.scale
	var aim := Transform3D(Basis.IDENTITY, Vector3(4.0, 3.15, 5.2))
	aim = aim.looking_at(Vector3(0.0, 0.6, 0.0), Vector3.UP)
	_doc.set_object_transform(
		_cam_id, aim.origin, aim.basis.get_rotation_quaternion(), Vector3.ONE, false
	)
	_editor._enter_look_through(_cam_id)
	if _has(_view, "_repaint"):
		_view._repaint()
	for _i in 4:
		await get_tree().process_frame
	var look_image := await _grab_window("look-through-915x412.png")
	_check(look_image != null, "the look-through capture is written at 915x412")
	if look_image != null:
		_check(look_image.get_width() == STAGE_SIZE.x and look_image.get_height() == STAGE_SIZE.y, "the look-through capture is exactly 915x412")
	_editor._exit_look_through()
	_doc.set_object_transform(_cam_id, saved_position, saved_rotation, saved_scale, false)
	await get_tree().process_frame
	await get_tree().process_frame
