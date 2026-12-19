extends Node
## Depth of field suite (0.4.2).
##
## Proves the thin-lens numbers against textbook values, that camera DOF
## settings survive save/load and clamp, that look-through shows the camera's
## DOF and drops it on exit, that a focus object drives the focus distance,
## and that renders get attributes sized for the export height.

const DocumentScript = preload("res://src/core/document.gd")
const EditorScene = preload("res://src/app/editor.tscn")
const CameraDof = preload("res://src/core/camera_dof.gd")
const SequenceRendererScript = preload("res://src/core/sequence_renderer.gd")

const STAGE_SIZE := Vector2i(915, 412)

var _failures: Array[String] = []
var _oks := 0
var _doc = null
var _editor = null
var _view = null


func _check(condition: bool, message: String) -> void:
	if condition:
		_oks += 1
		print("DOF OK: " + message)
	else:
		_failures.append(message)
		printerr("DOF FAIL: " + message)


func _near(a: float, b: float, eps: float) -> bool:
	return absf(a - b) <= eps


func _ready() -> void:
	_test_lens_math()
	await _setup()
	if _view == null:
		_check(false, "the DOF stage is built")
		_finish()
		return
	_test_document_fields()
	await _test_inspector()
	await _test_look_through()
	_test_render_attributes()
	_finish()


func _finish() -> void:
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("DOF RESULT: %s (%d OK, %d FAIL)" % [status, _oks, _failures.size()])
	for failure in _failures:
		printerr("  - " + failure)
	get_tree().quit(0 if _failures.is_empty() else 1)


func _setup() -> void:
	get_window().size = STAGE_SIZE
	await get_tree().process_frame
	_editor = EditorScene.instantiate()
	_editor.size = Vector2(STAGE_SIZE)
	add_child(_editor)
	await get_tree().process_frame
	await get_tree().process_frame
	_doc = DocumentScript.new()
	_doc.new_project("DOF", "blank")
	_editor._adopt_document(_doc)
	for _i in 4:
		await get_tree().process_frame
	_view = _editor._view


## A 50 mm lens needs a vertical FOV of 2·atan(12/50) on a 24 mm-tall frame.
func _fov_for(focal_mm: float) -> float:
	return rad_to_deg(2.0 * atan(12.0 / focal_mm))


func _test_lens_math() -> void:
	var fov50 := _fov_for(50.0)
	_check(_near(CameraDof.focal_length_mm(fov50), 50.0, 0.001), "FOV maps back to a 50 mm focal length")
	_check(_near(CameraDof.focal_length_mm(45.0), 28.97, 0.02), "the 45° default is a 29 mm lens")
	# Textbook: 50 mm, f/2.8, c = 0.03 mm → H = 29.81 m; focus 3 m → 2.73–3.33 m.
	var lim := CameraDof.focus_limits(3.0, 2.8, fov50)
	_check(_near(float(lim["hyperfocal"]), 29.81, 0.01), "hyperfocal distance of 50 mm f/2.8 is 29.81 m (%.3f)" % float(lim["hyperfocal"]))
	_check(_near(float(lim["near"]), 2.729, 0.002), "near limit at 3 m is 2.73 m (%.4f)" % float(lim["near"]))
	_check(_near(float(lim["far"]), 3.330, 0.002), "far limit at 3 m is 3.33 m (%.4f)" % float(lim["far"]))
	var beyond := CameraDof.focus_limits(40.0, 2.8, fov50)
	_check(float(beyond["far"]) == INF, "focusing past the hyperfocal distance keeps infinity sharp")
	var at_h := CameraDof.focus_limits(float(lim["hyperfocal"]), 2.8, fov50)
	_check(_near(float(at_h["near"]), float(lim["hyperfocal"]) * 0.5, 0.05), "at the hyperfocal distance the near limit is H/2")
	# A wider aperture and a longer lens both give shallower depth of field.
	var wide := CameraDof.focus_limits(3.0, 1.4, fov50)
	var tele := CameraDof.focus_limits(3.0, 2.8, _fov_for(85.0))
	var span := float(lim["far"]) - float(lim["near"])
	_check(float(wide["far"]) - float(wide["near"]) < span, "f/1.4 is shallower than f/2.8")
	_check(float(tele["far"]) - float(tele["near"]) < span, "85 mm is shallower than 50 mm")
	# Blur circle: zero at the focus plane, equal to c at both limits.
	_check(_near(CameraDof.blur_mm(3.0, 3.0, 2.8, fov50), 0.0, 1e-6), "the focus plane is perfectly sharp")
	_check(_near(CameraDof.blur_mm(float(lim["near"]), 3.0, 2.8, fov50), CameraDof.COC_MM, 1e-4), "blur at the near limit equals the circle of confusion")
	_check(_near(CameraDof.blur_mm(float(lim["far"]), 3.0, 2.8, fov50), CameraDof.COC_MM, 1e-4), "blur at the far limit equals the circle of confusion")
	# Practical mapping: radius is a fraction of the frame, so it scales with height.
	var p720 := CameraDof.practical_params(3.0, 2.8, fov50, 720.0)
	var p1440 := CameraDof.practical_params(3.0, 2.8, fov50, 1440.0)
	_check(_near(float(p1440["radius_px"]), 2.0 * float(p720["radius_px"]), 0.001), "the bokeh radius scales with the frame height")
	var b_inf := 2500.0 / (2.8 * (3000.0 - 50.0))
	_check(_near(float(p720["radius_px"]), 0.5 * b_inf / 24.0 * 720.0, 0.001), "the bokeh radius is half the blur at infinity in frame pixels")
	_check(_near(float(p720["amount"]), float(p720["radius_px"]) / 64.0, 1e-6), "Godot's blur amount is the radius over 64 px")
	_check(bool(p720["far_enabled"]) and _near(float(p720["far_distance"]), float(lim["far"]), 1e-4), "far blur starts at the far limit")
	_check(_near(float(p720["far_distance"]) + float(p720["far_transition"]), 12.0, 1e-3), "far blur is full at four times the focus distance")
	_check(bool(p720["near_enabled"]) and _near(float(p720["near_distance"]) - float(p720["near_transition"]), 1.5, 1e-3), "near blur is full at half the focus distance")
	var huge := CameraDof.practical_params(0.3, 0.95, _fov_for(200.0), 4320.0)
	_check(float(huge["amount"]) <= CameraDof.MAX_BLUR_AMOUNT, "the blur amount is capped for performance")


func _test_document_fields() -> void:
	var cam_id := ""
	for obj in _doc.objects:
		if str(obj.get("kind", "")) == "camera":
			cam_id = str(obj.get("id", ""))
	if cam_id == "":
		cam_id = _doc.add_camera(Vector3(0, 1, 4))
	var obj: Dictionary = _doc.get_object(cam_id)
	_check(obj.has("dof_enabled") and not bool(obj["dof_enabled"]), "cameras start with DOF off")
	_check(_near(float(obj.get("dof_fstop", 0.0)), 2.8, 1e-6), "the default aperture is f/2.8")
	_doc.set_camera_property(cam_id, "dof_fstop", 100.0)
	_check(_near(float(_doc.get_object(cam_id)["dof_fstop"]), CameraDof.MAX_FSTOP, 1e-6), "the aperture clamps to f/32")
	_doc.set_camera_property(cam_id, "dof_focus_distance", -4.0)
	_check(_near(float(_doc.get_object(cam_id)["dof_focus_distance"]), CameraDof.MIN_FOCUS_M, 1e-6), "the focus distance clamps to 5 cm")
	_doc.set_camera_property(cam_id, "camera_fov", 10.0)
	_check(_near(float(_doc.get_object(cam_id)["camera_fov"]), float(obj.get("camera_fov", 45.0)), 1e-6), "set_camera_property only edits lens fields")
	_doc.set_camera_property(cam_id, "dof_enabled", true)
	_doc.set_camera_property(cam_id, "dof_fstop", 1.8)
	_doc.set_camera_property(cam_id, "dof_focus_distance", 2.5)
	var data: Dictionary = _doc.to_data()
	var copy = DocumentScript.new()
	copy._apply_data(JSON.parse_string(JSON.stringify(data)))
	var back: Dictionary = copy.get_object(cam_id)
	_check(bool(back.get("dof_enabled", false)) and _near(float(back.get("dof_fstop", 0.0)), 1.8, 1e-6)
		and _near(float(back.get("dof_focus_distance", 0.0)), 2.5, 1e-6), "DOF settings survive save and load")
	copy.free()
	_doc.set_camera_property(cam_id, "dof_enabled", false)


func _camera_id() -> String:
	for obj in _doc.objects:
		if str(obj.get("kind", "")) == "camera":
			return str(obj.get("id", ""))
	return ""


func _test_inspector() -> void:
	var cam_id := _camera_id()
	_doc.set_selection(cam_id)
	for _i in 3:
		await get_tree().process_frame
	var inspector: Node = _editor._inspector
	var toggle := inspector.find_child("DofToggle", true, false) as CheckButton
	_check(toggle != null and not toggle.button_pressed, "the camera inspector shows a depth of field switch")
	if toggle == null:
		return
	toggle.button_pressed = true
	for _i in 3:
		await get_tree().process_frame
	_check(bool(_doc.get_object(cam_id).get("dof_enabled", false)), "the switch turns DOF on for the camera")
	var hint := inspector.find_child("DofHint", true, false) as Label
	_check(hint != null and hint.text.contains("mm lens"), "the inspector summarises the lens and sharp range")
	_check(inspector.find_child("DofFocusTarget", true, false) != null, "the inspector offers a focus object")


func _test_look_through() -> void:
	var cam_id := _camera_id()
	var node: Node3D = _doc.nodes.get(cam_id)
	_doc.set_object_transform(cam_id, Vector3(0, 1, 6), Quaternion.IDENTITY, Vector3.ONE, false)
	_doc.set_camera_property(cam_id, "dof_enabled", true)
	_doc.set_camera_property(cam_id, "dof_focus_distance", 4.0)
	_doc.set_camera_property(cam_id, "dof_fstop", 2.0)
	_check(_view.enter_look_through(cam_id), "look-through enters the DOF camera")
	await get_tree().process_frame
	var attrs := _view._camera.attributes as CameraAttributesPractical
	_check(attrs != null and attrs.dof_blur_far_enabled, "look-through shows the camera's depth of field")
	if attrs != null:
		var expect := CameraDof.practical_params(4.0, 2.0, float(_doc.get_object(cam_id)["camera_fov"]), float(_view._viewport.size.y))
		_check(_near(attrs.dof_blur_far_distance, float(expect["far_distance"]), 1e-3), "the far blur matches the lens model for the viewport")
		_check(_near(attrs.dof_blur_amount, float(expect["amount"]), 1e-4), "the blur amount is sized for the viewport height")
	# A lens change in the inspector reaches the open view on the next frame.
	_doc.set_camera_property(cam_id, "dof_focus_distance", 8.0)
	await get_tree().process_frame
	var refocused := _view._camera.attributes as CameraAttributesPractical
	_check(refocused != null and refocused != attrs and refocused.dof_blur_far_distance > 8.0, "refocusing updates the look-through view")
	# Focus on an object 5 m in front of the camera.
	var box_id: String = _doc.add_primitive("box", Vector3(0.4, 1.0, 1.0))
	_doc.set_camera_property(cam_id, "dof_focus_target", box_id)
	await get_tree().process_frame
	var focus := CameraDof.focus_distance(_doc.get_object(cam_id), node.global_transform, _doc)
	_check(_near(focus, 5.0, 0.01), "a focus object sets the focus distance along the view axis (%.3f)" % focus)
	var tracked := _view._camera.attributes as CameraAttributesPractical
	var lim5 := CameraDof.focus_limits(5.0, 2.0, float(_doc.get_object(cam_id)["camera_fov"]))
	_check(tracked != null and _near(tracked.dof_blur_near_distance, float(lim5["near"]), 0.01), "look-through follows the focus object")
	# An animated camera is followed in look-through.
	_doc.set_object_transform(cam_id, Vector3(0, 1, 7), Quaternion.IDENTITY, Vector3.ONE, false)
	await get_tree().process_frame
	_check(_view._camera.global_position.is_equal_approx(Vector3(0, 1, 7)), "look-through follows the camera when it moves")
	_view.exit_look_through()
	_check(_view._camera.attributes == null, "the editor preview has no DOF after leaving the camera")
	_doc.set_camera_property(cam_id, "dof_focus_target", "")


func _test_render_attributes() -> void:
	var cam_id := _camera_id()
	var renderer = SequenceRendererScript.new()
	renderer.setup(_doc, _view)
	var cam: Dictionary = renderer._camera_for(cam_id, 1080)
	var attrs := cam.get("attributes") as CameraAttributesPractical
	_check(attrs != null and attrs.dof_blur_far_enabled, "a render through the DOF camera carries its depth of field")
	if attrs != null:
		var expect := CameraDof.practical_params(8.0, 2.0, float(cam["fov"]), 1080.0)
		_check(_near(attrs.dof_blur_amount, float(expect["amount"]), 1e-4), "render blur is sized for the export height")
	_doc.set_camera_property(cam_id, "dof_enabled", false)
	var off: Dictionary = renderer._camera_for(cam_id, 1080)
	_check(off.get("attributes") == null, "a camera with DOF off renders without blur")
	var editor_cam: Dictionary = renderer._camera_for("", 1080)
	_check(editor_cam.get("attributes") == null, "the editor camera renders without DOF")
