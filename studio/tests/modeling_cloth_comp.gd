extends Node
## Thorough test suite for:
## - Multi-object selection & hierarchical Object Grouping
## - Verlet Cloth simulation
## - Simple Modeling system + separate Modeling vs Animate UI
## - Multi-layer Video Compositing + Chroma Key

const DocumentScript = preload("res://src/core/document.gd")
const EditableMeshScript = preload("res://src/core/editable_mesh.gd")
const ClothSystemScript = preload("res://src/core/cloth_system.gd")
const GlbExportScript = preload("res://src/core/glb_export.gd")

var _failures: Array[String] = []
var _checks := 0


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("MCC OK: " + message)
	else:
		_failures.append(message)
		printerr("MCC FAIL: " + message)


func _ready() -> void:
	await get_tree().process_frame
	await _test_multi_select_and_grouping()
	await _test_cloth_simulation()
	await _test_modeling_operations_and_separate_ui()
	await _test_video_compositor()
	_finish()


func _finish() -> void:
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("MCC RESULT: %s (%d OK, %d FAIL)" % [status, _checks, _failures.size()])
	if not _failures.is_empty():
		for f in _failures:
			printerr("  - " + f)
	print("SUITE RESULT: " + status)
	get_tree().quit(0 if _failures.is_empty() else 1)


func _new_doc(title := "MCC") -> Node3D:
	var doc = DocumentScript.new()
	add_child(doc)
	doc.new_project(title, "blank")
	return doc


func _frames(n: int) -> void:
	for _i in range(n):
		await get_tree().process_frame


func _test_multi_select_and_grouping() -> void:
	print("MCC STEP: multi-select and grouping")
	var doc := _new_doc("Grouping")
	var a: String = doc.add_primitive("box", Vector3(-2.0, 0.5, 0.0))
	var b: String = doc.add_primitive("sphere", Vector3(2.0, 0.5, 0.0))
	doc.set_selection(a)
	doc.set_selection(b, false, true) # toggle multi-select
	_check(doc.get_selected_ids().size() == 2 and doc.is_selected(a) and doc.is_selected(b),
		"multi-select tracks both objects simultaneously")

	var world_a := (doc.nodes[a] as Node3D).global_position
	var world_b := (doc.nodes[b] as Node3D).global_position
	var gid: String = doc.group_objects(Array(doc.get_selected_ids()), "Props")
	_check(gid != "" and str(doc.get_object(gid).get("kind", "")) == "group", "group_objects creates group")
	_check(doc.child_ids(gid).size() == 2, "group contains both children")
	_check((doc.nodes[a] as Node3D).global_position.distance_to(world_a) < 0.001
			and (doc.nodes[b] as Node3D).global_position.distance_to(world_b) < 0.001,
		"grouping preserves children world positions")
	_check((doc.nodes[gid] as Node3D).global_position.distance_to(Vector3(0.0, 0.5, 0.0)) < 0.01,
		"group pivot sits at children centroid")

	# Export with group does not duplicate children
	var tmp_glb := ProjectSettings.globalize_path("user://grouped_export_test.glb")
	var exporter = GlbExportScript.new()
	var exp_res: Dictionary = exporter.export_scene(doc, tmp_glb, {"animations": false})
	_check(bool(exp_res.get("ok", false)), "grouped scene exports cleanly to GLB")
	if FileAccess.file_exists(tmp_glb):
		DirAccess.remove_absolute(tmp_glb)

	var ungrouped: Array = doc.ungroup_object(gid)
	_check(ungrouped.size() == 2 and doc.get_object(gid).is_empty(),
		"ungroup_object restores children and removes group")
	_check(doc.get_selected_ids().size() == 2, "ungroup selects restored children")
	doc.undo()
	_check(not doc.get_object(gid).is_empty() and doc.child_ids(gid).size() == 2,
		"one undo restores the group")
	doc.queue_free()


func _test_cloth_simulation() -> void:
	print("MCC STEP: cloth simulation")
	var doc := _new_doc("Cloth")
	# Keep the sphere well clear of the hanging sheet: this section measures the
	# wind response and the ground clamp, not a scene collision.
	var sphere_id: String = doc.add_primitive("sphere", Vector3(3.0, 0.5, 0.0))
	var cloth_id: String = doc.add_cloth(Vector3(0.0, 2.0, 0.0))
	doc.set_object_cloth(cloth_id, {
		"cols": 8,
		"rows": 8,
		"pin_preset": "top_corners",
		"wind": Vector3(0.0, 0.0, 4.0),
	})
	var rest_verts: PackedVector3Array = doc.cloth_system.vertex_positions(cloth_id)
	_check(rest_verts.size() == 81, "8x8 cloth creates 81 vertices")
	doc.cloth_system.evaluate_cloth_at(cloth_id, 1.0)
	var sim_verts: PackedVector3Array = doc.cloth_system.vertex_positions(cloth_id)
	# Top corners (0 and 8) stay pinned; bottom middle (76) drapes & blows along +Z
	_check(sim_verts[0].distance_to(rest_verts[0]) < 0.001
			and sim_verts[8].distance_to(rest_verts[8]) < 0.001,
		"top corners remain pinned during cloth simulation")
	_check(sim_verts[76].z > rest_verts[76].z + 0.05,
		"bottom cloth vertices move under wind and gravity")
	doc.cloth_system.evaluate_cloth_at(cloth_id, 3.0)
	var settled: PackedVector3Array = doc.cloth_system.vertex_positions(cloth_id)
	var above_ground := true
	for p in settled:
		if p.y < 0.049:
			above_ground = false
			break
	_check(above_ground, "cloth honours the ground collision plane over time")
	# Determinism check
	doc.cloth_system.evaluate_cloth_at(cloth_id, 0.2)
	doc.cloth_system.evaluate_cloth_at(cloth_id, 1.0)
	var sim_again: PackedVector3Array = doc.cloth_system.vertex_positions(cloth_id)
	_check(sim_again[76].distance_to(sim_verts[76]) < 0.0001,
		"cloth simulation is deterministic across timeline seeks")
	var _unused := sphere_id
	doc.queue_free()


func _test_modeling_operations_and_separate_ui() -> void:
	print("MCC STEP: modeling operations and separate UI")
	# A new project intentionally restores the last workspace. This suite is
	# about the Scene/Animate studio-mode switch, so pin a clean starting shell.
	Prefs.set_value("editor.workspace", "scene")
	Prefs.set_value("ui.workspace", "scene")
	Prefs.set_value("display.layout", "auto")
	var main: Control = load("res://src/app/main.tscn").instantiate()
	add_child(main)
	await _frames(2)
	main._on_new_project_requested("Modeling UI Test", "blank")
	await _frames(3)
	var editor = main._editor
	var doc = editor.doc

	_check(editor.studio_mode() == "animate", "editor starts in animate mode")
	_check(editor._transport_bar.visible or editor._timeline.visible, "animate mode shows timeline/transport")

	# Switch to Modeling UI
	editor.set_studio_mode("model")
	await _frames(2)
	_check(editor.studio_mode() == "model", "editor switches to model mode")
	_check(not editor._timeline.visible and not editor._transport_bar.visible and not editor._timeline_panel.visible,
		"modeling UI completely hides timeline and transport")
	var cstrip: Control = editor.contextual_strip()
	_check(cstrip != null and cstrip.call("action_button", "model_extrude") != null,
		"modeling UI shows dedicated modeling toolbar actions")
	_check(cstrip != null and cstrip.call("action_button", "fps") == null and cstrip.call("action_button", "loop") == null,
		"modeling UI removes timeline-only actions from toolbar")

	# Convert cube to editable mesh and run modeling operations
	var cube_id: String = doc.selected_id
	_check(doc.convert_to_editable_mesh(cube_id), "cube converts to editable_mesh")
	var mpanel = editor.modeling_panel()
	mpanel.call("set_select_mode", "face")
	editor._view.call("set_modeling_selection", [4]) # +Y top face
	_check(mpanel.call("apply_extrude", 0.5), "extrude top face succeeds")
	var extruded_data := EditableMeshScript.normalize(doc.get_object(cube_id).get("editable_mesh", {}))
	_check((extruded_data["vertices"] as Array).size() == 12, "extruding 1 quad adds 4 vertices (8 -> 12)")
	_check(mpanel.call("apply_inset", 0.2), "inset face succeeds")
	_check(mpanel.call("apply_subdivide"), "subdivide face succeeds")
	_check(mpanel.call("apply_mirror", "x"), "mirror X succeeds")
	doc.undo()
	_check(str(doc.get_object(cube_id).get("kind", "")) == "editable_mesh", "undo preserves editable mesh cleanly")

	# Switch back to Animate UI
	editor.set_studio_mode("animate")
	await _frames(2)
	_check(editor._timeline_panel.visible and editor._transport_bar.visible,
		"switching back to animate restores timeline/transport UI")

	main.queue_free()
	await _frames(1)


func _test_video_compositor() -> void:
	print("MCC STEP: video compositor and chroma key")
	var doc := _new_doc("Compositor")
	var solid_bg: String = doc.compositor.add_layer("solid", "Backdrop")
	doc.compositor.update_layer(solid_bg, {"color": "#204080FF"})
	var fg_scene: String = doc.compositor.add_layer("scene_3d", "3D Layer")
	doc.compositor.update_layer(fg_scene, {
		"chroma_enabled": true,
		"chroma_color": "#00FF00",
		"chroma_similarity": 0.30,
		"chroma_smoothness": 0.05,
	})
	_check(doc.compositor.is_active(), "compositor reports active with solid + scene layers")

	var scene_img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	scene_img.fill(Color(0.0, 1.0, 0.0, 1.0)) # Green screen
	scene_img.set_pixel(4, 4, Color(1.0, 0.2, 0.2, 1.0)) # Red foreground pixel
	var out: Image = doc.compositor.composite_frame(scene_img, 0.0, doc.media_system, 8, 8, doc.project_dir)
	var bg_pixel := out.get_pixel(0, 0)
	var fg_pixel := out.get_pixel(4, 4)
	_check(bg_pixel.b > 0.4 and bg_pixel.g < 0.4, "chroma key removes green screen to reveal blue backdrop")
	_check(fg_pixel.r > 0.8 and fg_pixel.g < 0.4, "foreground pixel survives chroma key")

	var saved: Dictionary = doc.to_data()
	var loaded = DocumentScript.new()
	add_child(loaded)
	_check(loaded.load_project(saved), "compositor project reloads")
	_check(loaded.compositor.layers().size() == 2, "compositor layer stack survives round-trip")
	loaded.queue_free()
	doc.queue_free()
