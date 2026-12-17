extends Node
## Thorough test suite for:
## - Godot native .tscn import & export (including baked curve animation on export)
## - Runtime FBX import via Godot 4.7 ufbx (FBXDocument / FBXState)
## - Using saved motion graphs on plain 2-keyframe timeline segments (keeping 2 keys)
## - Editing parametric preset motion graphs (Bounce, Elastic, Spring, Back)

const DocumentScript = preload("res://src/core/document.gd")
const GlbExportScript = preload("res://src/core/glb_export.gd")
const SpeedCurveScript = preload("res://src/core/speed_curve.gd")
const RenderPanelScript = preload("res://src/ui/render_panel.gd")

var _failures: Array[String] = []
var _checks := 0
var _tmp_dir := ""


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("SCENE_FORMATS OK: " + message)
	else:
		_failures.append(message)
		printerr("SCENE_FORMATS FAIL: " + message)


func _ready() -> void:
	await get_tree().process_frame
	_ensure_tmp_dir()
	await _test_tscn_export_and_import()
	await _test_tscn_script_stripping_and_non_3d_rejection()
	await _test_fbx_ufbx_runtime_import()
	await _test_timeline_saved_graph_two_keyframes()
	await _test_editable_preset_motion_graphs()
	_finish()


func _finish() -> void:
	_cleanup_tmp_dir()
	Prefs.clear_value("curve_presets.bounce", false)
	Prefs.clear_value("curve_presets.spring", false)
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("SCENE_FORMATS RESULT: %s (%d OK, %d FAIL)" % [status, _checks, _failures.size()])
	if not _failures.is_empty():
		for f in _failures:
			printerr("  - " + f)
	print("SUITE RESULT: " + status)
	get_tree().quit(0 if _failures.is_empty() else 1)


func _ensure_tmp_dir() -> void:
	if _tmp_dir == "":
		_tmp_dir = ProjectSettings.globalize_path("user://scene_formats_tests")
	if not DirAccess.dir_exists_absolute(_tmp_dir):
		DirAccess.make_dir_recursive_absolute(_tmp_dir)


func _cleanup_tmp_dir() -> void:
	if _tmp_dir == "":
		return
	_rmrf(_tmp_dir)


func _rmrf(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var item := dir.get_next()
	while item != "":
		if item != "." and item != "..":
			var full := path.path_join(item)
			if dir.current_is_dir():
				_rmrf(full)
			else:
				dir.remove(item)
		item = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)


func _new_doc(title := "Scene Formats") -> Node3D:
	var doc = DocumentScript.new()
	add_child(doc)
	doc.new_project(title, "blank")
	doc.project_dir = _tmp_dir.path_join("proj_" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(doc.project_dir)
	for obj in doc.objects.duplicate():
		doc.delete_object(str(obj.get("id", "")))
	return doc


func _frames(count: int) -> void:
	for _i in range(count):
		await get_tree().process_frame


func _boot_main(width: int, height: int) -> Control:
	get_window().size = Vector2i(width, height)
	await _frames(1)
	var main: Control = load("res://src/app/main.tscn").instantiate()
	add_child(main)
	await _frames(2)
	main._on_new_project_requested("Scene Formats Main", "blank")
	await _frames(3)
	return main


# -------------------------------------------------------------------------
# 1. Godot native .tscn export + import round-trip
# -------------------------------------------------------------------------

func _test_tscn_export_and_import() -> void:
	print("SCENE_FORMATS STEP: tscn export and import")
	var doc := _new_doc("TSCN Roundtrip")
	doc.set_fps(24)
	doc.set_duration(4.0)
	var cube: String = doc.add_primitive("box", Vector3.ZERO)
	doc.add_camera(Vector3(3, 2, 4))
	doc.add_light("directional", Vector3(0, 4, 0))
	doc.apply_key_edits(cube, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
	], "Seed tscn keys")
	doc.bake_curve_family_segment(cube, "position", 0.0, 1.0, "spring", {"damping": 4.0, "frequency": 6.0})
	_check(doc.get_channel_keys(cube, "position").size() == 2,
		"live document keeps 2 keys before .tscn export")

	var panel = RenderPanelScript.new()
	add_child(panel)
	panel.setup(doc)
	panel.set_active_tab(RenderPanelScript.TAB_EXPORT)
	panel.set_export_format("tscn")
	_check(panel.export_format() == "tscn", "RenderPanel supports tscn export format")
	_check(panel.current_output() == "TSCN", "RenderPanel output badge reads TSCN")
	panel.queue_free()

	var exporter = GlbExportScript.new()
	var tscn_path := _tmp_dir.path_join("exported_scene.tscn")
	var res: Dictionary = exporter.export_scene(doc, tscn_path, {"format": "tscn", "animations": true})
	_check(bool(res.get("ok", false)), ".tscn export succeeds")
	_check(str(res.get("format", "")) == "tscn", ".tscn export reports format tscn")
	_check(FileAccess.file_exists(tscn_path), ".tscn file exists on disk")
	var tscn_text := FileAccess.get_file_as_string(tscn_path)
	_check(tscn_text.lstrip(" \t\r\n").begins_with("[gd_scene"), "exported file starts with [gd_scene")
	_check(int(res.get("animations", 0)) == 1, "exported .tscn includes the clip animation")
	_check(doc.get_channel_keys(cube, "position").size() == 2,
		"exporting never mutates live doc key count")

	var loaded: Resource = ResourceLoader.load(tscn_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
	_check(loaded is PackedScene, "exported .tscn loads back as PackedScene")
	if loaded is PackedScene:
		var inst: Node = (loaded as PackedScene).instantiate()
		_check(inst != null, "exported .tscn instantiates cleanly")
		if inst != null:
			var ap := inst.get_node_or_null("AnimationPlayer") as AnimationPlayer
			_check(ap != null and ap.has_animation("Clip"), "exported .tscn has AnimationPlayer with Clip")
			if ap != null and ap.has_animation("Clip"):
				var exp_anim: Animation = ap.get_animation("Clip")
				var pos_track := exp_anim.find_track(NodePath("Cube:position"), Animation.TYPE_POSITION_3D)
				_check(pos_track >= 0 and exp_anim.track_get_key_count(pos_track) > 2,
					"exported .tscn bakes the spring curve onto its clone animation")
			inst.free()

	var imported_res: Dictionary = Store.import_model(tscn_path, doc.project_dir, "MyTscn")
	_check(bool(imported_res.get("ok", false)), "Store.import_model imports .tscn")
	_check(str(imported_res.get("extension", "")) == "tscn", "imported extension is tscn")
	var imported_id: String = doc.add_imported(
		str(imported_res.get("rel_path", "")), str(imported_res.get("name", "MyTscn")), Vector3.ZERO)
	_check(imported_id != "" and doc.nodes.has(imported_id), "imported .tscn spawns in Document")
	_check(not doc.import_parts(imported_id).is_empty(), "imported .tscn exposes hierarchy parts")
	doc.queue_free()


func _test_tscn_script_stripping_and_non_3d_rejection() -> void:
	print("SCENE_FORMATS STEP: tscn external script stripping and 2d rejection")
	var doc := _new_doc("TSCN Hygiene")
	var scripted_path := _tmp_dir.path_join("external_scripted.tscn")
	var scripted_text := """[gd_scene load_steps=3 format=3]

[ext_resource type="Script" path="res://nonexistent_external_player.gd" id="1_abc"]

[sub_resource type="BoxMesh" id="BoxMesh_1"]

[node name="Root3D" type="Node3D"]
script = ExtResource("1_abc")

[node name="Box" type="MeshInstance3D" parent="."]
mesh = SubResource("BoxMesh_1")
"""
	var f := FileAccess.open(scripted_path, FileAccess.WRITE)
	f.store_string(scripted_text)
	f.close()
	var imp: Dictionary = Store.import_model(scripted_path, doc.project_dir, "ScriptedBox")
	_check(bool(imp.get("ok", false)), ".tscn with missing external script imports safely")
	_check(str(imp.get("warning", "")) != "", ".tscn with stripped script reports a warning")
	var oid: String = doc.add_imported(str(imp.get("rel_path", "")), "ScriptedBox", Vector3.ZERO)
	_check(oid != "" and doc.import_parts(oid).size() >= 1, "stripped .tscn spawns its MeshInstance3D")

	var only_2d_path := _tmp_dir.path_join("only_2d.tscn")
	var f2 := FileAccess.open(only_2d_path, FileAccess.WRITE)
	f2.store_string("[gd_scene format=3]\n\n[node name=\"UI\" type=\"Control\"]\n")
	f2.close()
	var rej: Dictionary = Store.import_model(only_2d_path, doc.project_dir, "Only2D")
	_check(not bool(rej.get("ok", true)), "2D-only .tscn is rejected cleanly")
	doc.queue_free()


# -------------------------------------------------------------------------
# 2. Runtime FBX import via Godot 4.7 ufbx (FBXDocument / FBXState)
# -------------------------------------------------------------------------

func _test_fbx_ufbx_runtime_import() -> void:
	print("SCENE_FORMATS STEP: fbx ufbx runtime import")
	_check(ClassDB.class_exists(&"FBXDocument") and ClassDB.class_exists(&"FBXState"),
		"Godot 4.7 runtime exposes FBXDocument and FBXState (ufbx)")
	var doc := _new_doc("FBX Runtime")
	var ascii_fbx_path := _tmp_dir.path_join("tri.fbx")
	var ascii_fbx := """; FBX 7.4.0 project file
FBXHeaderExtension:  {
	FBXHeaderVersion: 1003
	FBXVersion: 7400
}
GlobalSettings:  {
	Version: 1000
	Properties70:  {
		P: "UpAxis", "int", "Integer", "",1
		P: "UpAxisSign", "int", "Integer", "",1
		P: "FrontAxis", "int", "Integer", "",2
		P: "FrontAxisSign", "int", "Integer", "",1
		P: "CoordAxis", "int", "Integer", "",0
		P: "CoordAxisSign", "int", "Integer", "",1
		P: "UnitScaleFactor", "double", "Number", "",100
	}
}
Definitions:  {
	Version: 100
	Count: 2
	ObjectType: "Model" {
		Count: 1
	}
	ObjectType: "Geometry" {
		Count: 1
	}
}
Objects:  {
	Geometry: 1000, "Geometry::Tri", "Mesh" {
		Vertices: *9 {
			a: 0,0,0,100,0,0,0,100,0
		}
		PolygonVertexIndex: *3 {
			a: 0,1,-3
		}
		GeometryVersion: 124
	}
	Model: 2000, "Model::Triangle", "Mesh" {
		Version: 232
		Properties70:  {
		}
		Shading: T
		Culling: "CullingOff"
	}
}
Connections:  {
	C: "OO",2000,0
	C: "OO",1000,2000
}
"""
	var f := FileAccess.open(ascii_fbx_path, FileAccess.WRITE)
	f.store_string(ascii_fbx)
	f.close()
	var res: Dictionary = Store.import_model(ascii_fbx_path, doc.project_dir, "TriFbx")
	_check(bool(res.get("ok", false)), "Store.import_model imports valid FBX via ufbx")
	_check(str(res.get("extension", "")) == "fbx", "imported FBX keeps extension fbx")
	var obj_id: String = doc.add_imported(str(res.get("rel_path", "")), "TriFbx", Vector3.ZERO)
	_check(obj_id != "" and doc.nodes.has(obj_id), "imported FBX spawns into Document")
	var model_root: Node = doc.nodes[obj_id].get_node_or_null("Model")
	_check(model_root != null, "imported FBX mounts a Model subtree (not MissingModel)")
	_check(not doc.import_parts(obj_id).is_empty(), "imported FBX exposes hierarchy parts")

	var bad_fbx := _tmp_dir.path_join("broken.fbx")
	var fb := FileAccess.open(bad_fbx, FileAccess.WRITE)
	fb.store_string("Kaydara FBX Binary  \n")
	fb.close()
	var bad_res: Dictionary = Store.import_model(bad_fbx, doc.project_dir, "Broken")
	_check(not bool(bad_res.get("ok", true)), "corrupt FBX is rejected gracefully")
	doc.queue_free()


# -------------------------------------------------------------------------
# 3. Using saved motion graphs in timeline & keeping only 2 keyframes
# -------------------------------------------------------------------------

func _test_timeline_saved_graph_two_keyframes() -> void:
	print("SCENE_FORMATS STEP: timeline saved graph and 2 keyframes")
	var main := await _boot_main(1024, 600)
	var editor = main._editor
	var doc = editor.doc
	var obj: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_fps(30)
	doc.set_duration(6.0)
	doc.set_selection(obj)

	# Save a custom Bounce graph from a seed object first.
	var seed_obj: String = doc.add_primitive("sphere", Vector3.ZERO)
	doc.apply_key_edits(seed_obj, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(0, 5, 0)},
	], "Seed graph source")
	doc.bake_curve_family_segment(seed_obj, "position", 0.0, 1.0, "bounce_out", {"bounces": 5.0, "bounciness": 0.6})
	var saved: Dictionary = doc.save_curve_graph("Bouncy 5", seed_obj, "position", 0.0, 1.0)
	_check(bool(saved.get("ok", false)), "custom Bounce preset saves as a reusable graph")
	var graph_id := str(saved.get("id", ""))

	# Now switch back to the primary object with 2 PLAIN keyframes and playhead outside!
	doc.set_selection(obj)
	doc.apply_key_edits(obj, "position", [
		{"index": -1, "time": 1.0, "value": Vector3.ZERO},
		{"index": -1, "time": 3.0, "value": Vector3(10, 0, 0)},
	], "Plain timeline keys")
	doc.seek(0.2)
	await _frames(2)

	var target: Dictionary = editor.resolve_assign_target()
	_check(bool(target.get("ok", false)) and str(target.get("kind", "")) == "plain",
		"Assign target resolves plain 2-keyframe segment even when playhead is outside")
	_check(not editor._timeline.assign_button().disabled,
		"Timeline Assign button is enabled for plain 2-keyframe segment")

	_check(editor.open_graph_picker(), "Assign graph picker opens from timeline")
	await _frames(1)
	var picker = editor._workspace_panel.content()
	var card = picker.card(graph_id)
	_check(card != null, "Saved graph card appears in timeline Assign picker")
	card.apply_button().pressed.emit()
	await _frames(2)

	var keys: Array = doc.get_channel_keys(obj, "position")
	_check(keys.size() == 2, "only 2 keyframes remain after assigning a graph in the timeline")
	var seg: Dictionary = doc.curve_segment_at(obj, "position", 2.0)
	_check(str(seg.get("family", "")) == "preset" and str(seg.get("preset", "")) == "bounce_out",
		"assigned graph attaches preset record to the 2-keyframe segment")
	_check(absf(float((seg.get("params", {}) as Dictionary).get("bounces", 0.0)) - 5.0) < 0.01,
		"assigned graph carries its saved preset parameters")

	# Verify live playback/seek AND sequence evaluation follow the assigned curve.
	doc.seek(1.5)
	var expected_x: float = 10.0 * SpeedCurveScript.evaluate("bounce_out", 0.25, {"bounces": 5.0, "bounciness": 0.6})
	_check(absf((doc.nodes[obj] as Node3D).position.x - expected_x) < 0.01,
		"live viewport node position follows the 2-keyframe assigned curve on seek")
	var eval_seq: Dictionary = doc.animation_system.evaluate(1.5)
	var seq_pos: Vector3 = (eval_seq.get("objects", {}).get(obj, {}) as Dictionary).get("position", Vector3.ZERO)
	_check(absf(seq_pos.x - expected_x) < 0.01,
		"sequence ClipMixer evaluation matches the 2-keyframe assigned curve")

	main.queue_free()
	await _frames(1)


# -------------------------------------------------------------------------
# 4. Editing preset motion graphs (Bounce, Spring, Elastic, Back)
# -------------------------------------------------------------------------

func _test_editable_preset_motion_graphs() -> void:
	print("SCENE_FORMATS STEP: editable preset motion graphs")
	var main := await _boot_main(1024, 600)
	var editor = main._editor
	var doc = editor.doc
	var obj: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_fps(30)
	doc.set_selection(obj)
	doc.apply_key_edits(obj, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 2.0, "value": Vector3(10, 0, 0)},
	], "Seed preset edit keys")
	editor.set_workspace("graph")
	await _frames(2)
	var graph = editor._timeline.segment_graph()
	editor.select_graph_context(obj, "position", doc.segment_span_at(obj, "position", 1.0))
	await _frames(1)
	# The editor restores the user's last Graph tab from Preferences. This
	# suite is about the editable Ease preset bar, so pin that tab explicitly.
	graph.set_tab("ease")

	graph.preset_chip("spring").pressed.emit()
	await _frames(1)
	_check(graph.preset_bar_visible(), "Spring preset shows the editable parameter bar")
	var damp_field = graph.preset_param_field("damping")
	var freq_field = graph.preset_param_field("frequency")
	_check(damp_field != null and freq_field != null, "Spring exposes damping and frequency fields")

	# Drag preview does not mutate history; release commits 1 undo.
	var undo_before: int = doc.history_size()
	damp_field.drag_started.emit()
	damp_field.value_changed.emit(2.5)
	_check(doc.history_size() == undo_before, "preset parameter drag preview writes no history")
	damp_field.drag_ended.emit()
	await _frames(1)
	_check(doc.history_size() == undo_before + 1, "preset parameter drag release writes 1 undo")
	var spring_rec: Dictionary = doc.curve_segment_at(obj, "position", 1.0)
	_check(absf(float((spring_rec.get("params", {}) as Dictionary).get("damping", 0.0)) - 2.5) < 0.01,
		"Spring damping update persists in curve segment")
	_check(doc.get_channel_keys(obj, "position").size() == 2,
		"editing preset parameters still keeps only 2 keyframes")

	# Bounce supports direction switching + parameter editing + saving defaults.
	graph.preset_chip("bounce").pressed.emit()
	await _frames(1)
	_check(graph.set_preset_direction("in_out"), "Bounce switches direction to In-Out")
	_check(graph.set_preset_param("bounces", 6.0), "Bounce edits bounce count")
	var bounce_rec: Dictionary = doc.curve_segment_at(obj, "position", 1.0)
	_check(str(bounce_rec.get("preset", "")) == "bounce_in_out", "Bounce direction persisted as bounce_in_out")
	_check(graph.save_preset_default(), "customized Bounce preset can be saved as default")

	# Switching away and re-applying Bounce picks up the customized default.
	graph.preset_chip("linear").pressed.emit()
	await _frames(1)
	graph.preset_chip("bounce").pressed.emit()
	await _frames(1)
	var reapplied: Dictionary = doc.curve_segment_at(obj, "position", 1.0)
	_check(str(reapplied.get("preset", "")) == "bounce_in_out"
			and absf(float((reapplied.get("params", {}) as Dictionary).get("bounces", 0.0)) - 6.0) < 0.01,
		"saved preset default applies on next Bounce click")

	_check(graph.reset_preset_defaults(), "Reset restores Bounce to factory defaults")
	var reset_rec: Dictionary = doc.curve_segment_at(obj, "position", 1.0)
	_check(str(reset_rec.get("preset", "")) == "bounce_out" and not reset_rec.has("params"),
		"factory reset clears custom preset params and restores bounce_out")

	main.queue_free()
	await _frames(1)
