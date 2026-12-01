extends Node
## Feedback workstream E / Task 15: Blender-style camera and light helpers.
##
## Proves the viewport helpers are projected 3D geometry: a camera body with a
## complete frustum, near rectangle, local axis and target cross; a sun disk
## with spokes, shaft, arrowhead and dashed ground line; and an omni range
## sphere from three orthogonal great circles. The suite also pins the common
## visual contract (dark underlay, 1.2 dp bright line, selected/unselected
## colours), the render/look-through hiding rule, the overlay hit path and the
## two supported light types.

const DocumentScript = preload("res://src/core/document.gd")
const EditorScene = preload("res://src/app/editor.tscn")
const EditorViewScript = preload("res://src/viewport/editor_view.gd")

const STAGE_SIZE := Vector2i(915, 412)
const EPS := 0.01
const SHORT_EPS := 0.001
const POINT_EPS := 1.5

var _failures: Array[String] = []
var _oks := 0
var _doc = null
var _editor = null
var _view = null
var _root: Control = null
var _cam_id := ""
var _light_id := ""
var _omni_id := ""


func _check(condition: bool, message: String) -> void:
	if condition:
		_oks += 1
		print("FEEDBACK GIZMOS OK: " + message)
	else:
		_failures.append(message)
		printerr("FEEDBACK GIZMOS FAIL: " + message)


func _has(node: Object, method_name: String) -> bool:
	return node != null and node.has_method(method_name)


func _near(a: float, b: float, epsilon: float = EPS) -> bool:
	return absf(a - b) <= epsilon


func _v_near(a: Vector3, b: Vector3, epsilon: float = EPS) -> bool:
	return a.distance_to(b) <= epsilon


func _ready() -> void:
	await _setup()
	if _doc == null or _view == null or _cam_id == "" or _light_id == "" or _omni_id == "":
		_check(false, "the feedback gizmo stage is built")
		_finish()
		return
	await _test_camera_helper()
	await _test_directional_helper()
	await _test_omni_helper()
	await _test_origin_pick_depth()
	await _test_common_contract()
	await _test_visibility()
	await _test_light_sheet()
	_finish()


func _finish() -> void:
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("FEEDBACK GIZMOS RESULT: %s (%d OK, %d FAIL)" % [status, _oks, _failures.size()])
	if not _failures.is_empty():
		for failure in _failures:
			printerr("  - " + failure)
	get_tree().quit(0 if _failures.is_empty() else 1)


# -------------------------------------------------------------------------
# Setup
# -------------------------------------------------------------------------

func _setup() -> void:
	get_window().size = STAGE_SIZE
	await get_tree().process_frame
	await get_tree().process_frame
	_root = Control.new()
	_root.name = "FeedbackGizmosStage"
	_root.size = Vector2(STAGE_SIZE)
	add_child(_root)
	_editor = EditorScene.instantiate()
	_editor.name = "Editor"
	_editor.size = Vector2(STAGE_SIZE)
	_root.add_child(_editor)
	await get_tree().process_frame
	await get_tree().process_frame
	_doc = DocumentScript.new()
	_doc.new_project("Feedback Gizmos", "blank")
	_editor._adopt_document(_doc)
	for _i in 4:
		await get_tree().process_frame
	_view = _editor._view
	if _view == null:
		return
	_view._frame_all(false)
	_view.target = Vector3(0.0, 1.2, 0.0)
	_view.distance = 10.0
	_view._apply_orbit_camera()
	_cam_id = _doc.add_camera(Vector3(-2.4, 2.0, 2.6))
	_light_id = _doc.add_light("directional", Vector3(0.0, 4.0, 1.0))
	_omni_id = _doc.add_light("omni", Vector3(2.0, 2.2, 1.0))
	_doc.set_light_property(_omni_id, "light_range", 3.5)
	# Face the document camera at the stage centre so its whole frustum is in
	# front of the editor camera.
	var cam_node: Node3D = _doc.nodes.get(_cam_id)
	if cam_node != null:
		var direction := (Vector3(0.0, 0.6, 0.0) - cam_node.global_position).normalized()
		var rotation := Basis.looking_at(direction, Vector3.UP).get_rotation_quaternion()
		_doc.set_object_transform(_cam_id, cam_node.position, rotation, Vector3.ONE, false)
	for _i in 4:
		await get_tree().process_frame
	_doc.update_marker_scales(_view._camera)
	_check(_cam_id != "" and _light_id != "" and _omni_id != "",
		"the stage has a camera, a directional light and an omni light")


func _refresh() -> void:
	for _i in 2:
		await get_tree().process_frame
	if _doc != null and _view != null:
		_doc.update_marker_scales(_view._camera)
		if _has(_view, "_apply_orbit_camera") and not _view.is_look_through():
			_view._apply_orbit_camera()


func _all_points(segments: Array) -> Array[Vector2]:
	var points: Array[Vector2] = []
	for poly in segments:
		var line: PackedVector2Array = poly
		for point in line:
			points.append(point)
	return points


func _all_finite(segments: Array) -> bool:
	for point in _all_points(segments):
		if not point.is_finite():
			return false
	return true


func _point_on_segments(point: Vector2, segments: Array, max_distance: float) -> bool:
	for poly in segments:
		var line: PackedVector2Array = poly
		for index in range(line.size() - 1):
			var closest := Geometry2D.get_closest_point_to_segment(point, line[index], line[index + 1])
			if point.distance_to(closest) <= max_distance:
				return true
	return false


func _has_segment(segments: Array, a: Vector2, b: Vector2, epsilon: float) -> bool:
	for poly in segments:
		var line: PackedVector2Array = poly
		if line.size() != 2:
			continue
		if line[0].distance_to(a) <= epsilon and line[1].distance_to(b) <= epsilon:
			return true
		if line[0].distance_to(b) <= epsilon and line[1].distance_to(a) <= epsilon:
			return true
	return false


func _closed_rings(segments: Array) -> Array:
	var rings: Array = []
	for poly in segments:
		var line: PackedVector2Array = poly
		if line.size() < 4:
			continue
		if line[0].distance_to(line[line.size() - 1]) <= 0.05:
			rings.append(line)
	return rings


func _centroid(points: PackedVector2Array) -> Vector2:
	if points.is_empty():
		return Vector2.ZERO
	var sum := Vector2.ZERO
	for point in points:
		sum += point
	return sum / float(points.size())


func _screen(world: Vector3) -> Vector2:
	return _view.world_to_screen(world)


## Read a script constant by name so the RED run reports a failed assertion
## instead of a parse error when a Task 15 constant does not exist yet.
func _view_constant(name: String, fallback: Variant = null) -> Variant:
	if _view == null:
		return fallback
	var script: Script = _view.get_script()
	var constants: Dictionary = script.get_script_constant_map()
	return constants.get(name, fallback)


func _corners_present(corners: Array, xform: Transform3D, segments: Array) -> bool:
	for corner in corners:
		var point: Vector2 = _screen(xform * (corner as Vector3))
		if not _point_on_segments(point, segments, POINT_EPS):
			return false
	return true


# -------------------------------------------------------------------------
# 1. Camera helper
# -------------------------------------------------------------------------

func _test_camera_helper() -> void:
	print("FEEDBACK GIZMOS STEP: camera helper")
	if not _has(_view, "camera_helper_segments") or not _has(_view, "camera_near_depth"):
		_check(false, "EditorView exposes camera_helper_segments() and camera_near_depth()")
		return
	_doc.set_selection(_cam_id)
	await _refresh()
	var segments: Array = _view.camera_helper_segments(_cam_id)
	_check(segments.size() >= 13,
		"the camera helper has a body, frustum, near rectangle, axis and target cross")
	var obj: Dictionary = _doc.get_object(_cam_id)
	var node: Node3D = _doc.nodes.get(_cam_id)
	if node == null:
		_check(false, "the camera node exists")
		return
	var xform := node.global_transform
	var fov := clampf(float(obj.get("camera_fov", 45.0)), 12.0, 100.0)
	var aspect: float = _view.stage_aspect()
	var far_depth: float = _view.camera_display_depth(_cam_id)
	var near_depth: float = _view.camera_near_depth(_cam_id)
	_check(near_depth > 0.02 and near_depth < far_depth,
		"the near-plane depth sits between the lens and the far display depth")
	# At the closest orbit zoom the near plane must stay in front of the fixed
	# 0.24 m lens offset, or the lens-to-near edges fold backwards.
	var saved_distance: float = _view.distance
	_view.distance = 0.9
	_view._apply_orbit_camera()
	await _refresh()
	var close_near: float = _view.camera_near_depth(_cam_id)
	var close_far: float = _view.camera_display_depth(_cam_id)
	_check(close_near > 0.24,
		"the near plane stays in front of the lens at the closest zoom")
	_check(close_near < close_far,
		"the near plane stays behind the far display plane at the closest zoom")
	_view.distance = saved_distance
	_view._apply_orbit_camera()
	await _refresh()
	var near_corners: Array = _view.frustum_corners(fov, aspect, near_depth)
	var far_corners: Array = _view.frustum_corners(fov, aspect, far_depth)
	_check(_corners_present(near_corners, xform, segments),
		"the near-plane rectangle is projected from the real FOV and stage aspect")
	_check(_corners_present(far_corners, xform, segments),
		"the far-plane rectangle is projected from the real FOV and stage aspect")
	var rings := _closed_rings(segments)
	_check(rings.size() >= 3,
		"the camera helper draws a body plate, a near rectangle and a far rectangle")
	var lens_screen := _screen(xform * Vector3(0.0, 0.0, -0.24))
	var target_world := xform * Vector3(0.0, 0.0, -far_depth)
	var target_screen := _screen(target_world)
	_check(_has_segment(segments, lens_screen, target_screen, POINT_EPS),
		"the local -Z axis runs from the lens to the far-plane centre")
	var cross_arms := 0
	for poly in segments:
		var line: PackedVector2Array = poly
		if line.size() != 2 or line[0].distance_to(line[1]) <= 2.0:
			continue
		# Perspective projection preserves the line, but not its midpoint, so
		# prove the cross by the forward point lying on two short arms rather
		# than by an invalid screen-space midpoint.
		var closest := Geometry2D.get_closest_point_to_segment(target_screen, line[0], line[1])
		if target_screen.distance_to(closest) > POINT_EPS:
			continue
		if line[0].distance_to(target_screen) < 60.0 and line[1].distance_to(target_screen) < 60.0:
			cross_arms += 1
	_check(cross_arms >= 2,
		"the target cross sits at the forward point on the camera's local -Z")
	var flat := false
	for poly in segments:
		var line: PackedVector2Array = poly
		var distinct := false
		for index in range(1, line.size()):
			if line[0].distance_to(line[index]) > 0.5:
				distinct = true
				break
		if not distinct:
			flat = true
	_check(not flat, "every camera segment is projected 3D geometry, not a flat screen doodle")
	_check(_all_finite(segments), "every camera helper point is finite")

	# A side-on camera still projects finite points; the helper is not a screen
	# glyph that falls apart when the object rotates.
	var saved_rotation := node.quaternion
	var grazing := Basis.looking_at(Vector3.RIGHT, Vector3.UP).get_rotation_quaternion()
	_doc.set_object_transform(_cam_id, node.position, grazing, Vector3.ONE, false)
	await _refresh()
	var grazing_segments: Array = _view.camera_helper_segments(_cam_id)
	_check(grazing_segments.size() >= 13 and _all_finite(grazing_segments),
		"the camera helper stays finite and complete at a grazing angle")
	_doc.set_object_transform(_cam_id, node.position, saved_rotation, Vector3.ONE, false)
	await _refresh()

	_check(_view.helper_color(_cam_id) == Kit.FOCUS_BRIGHT,
		"the selected helper uses the bright focus color")
	_check(_view.helper_color(_light_id) == Kit.TIME,
		"an unselected helper uses the time color")


# -------------------------------------------------------------------------
# 2. Directional helper
# -------------------------------------------------------------------------

func _test_directional_helper() -> void:
	print("FEEDBACK GIZMOS STEP: directional helper")
	if not _has(_view, "directional_helper_segments"):
		_check(false, "EditorView exposes directional_helper_segments()")
		return
	_doc.set_selection(_light_id)
	await _refresh()
	var segments: Array = _view.directional_helper_segments(_light_id)
	_check(segments.size() >= 15,
		"the sun helper has a disk, spokes, a shaft, an arrowhead and dashed segments")
	var node: Node3D = _doc.nodes.get(_light_id)
	if node == null:
		_check(false, "the directional light node exists")
		return
	var origin := node.global_position
	var origin_screen := _screen(origin)
	var rings := _closed_rings(segments)
	_check(rings.size() >= 1, "the sun helper draws a disk ring")
	var ring_radius := 0.0
	var ring_matches := false
	for ring in rings:
		var center := _centroid(ring)
		if center.distance_to(origin_screen) <= 30.0:
			ring_matches = true
			for point in ring:
				ring_radius = maxf(ring_radius, (point as Vector2).distance_to(origin_screen))
	_check(ring_matches, "the sun disk ring surrounds the light origin")
	var spokes := 0
	var arrow_at_end := 0
	var end: Vector3 = _view.arrow_endpoint(_light_id)
	var end_screen := _screen(end)
	for poly in segments:
		var line: PackedVector2Array = poly
		if line.size() != 2:
			continue
		var start_distance := line[0].distance_to(origin_screen)
		var finish_distance := line[1].distance_to(origin_screen)
		if ring_radius > 1.0 \
				and start_distance >= ring_radius * 0.85 and start_distance <= ring_radius * 1.6 \
				and finish_distance >= ring_radius * 0.85 and finish_distance <= ring_radius * 1.6:
			spokes += 1
		if line[0].distance_to(end_screen) <= POINT_EPS and line[1].distance_to(end_screen) > 4.0:
			arrow_at_end += 1
		if line[1].distance_to(end_screen) <= POINT_EPS and line[0].distance_to(end_screen) > 4.0:
			arrow_at_end += 1
	_check(spokes >= 4, "the sun disk has at least four radial spokes")
	_check(_has_segment(segments, origin_screen, end_screen, POINT_EPS),
		"the direction shaft starts at the light origin and ends at the real arrow endpoint")
	_check(arrow_at_end >= 3, "the shaft and two arrowhead strokes reach the arrow endpoint")
	var direction := (-node.global_transform.basis.z).normalized()
	var shaft_direction := (end - origin).normalized()
	_check(shaft_direction.distance_to(direction) <= 0.01,
		"the shaft follows the light's real -Z direction")
	_check(_view.light_ground_ring_visible(_light_id),
		"a downward light reports a real ground hit")
	var down_count := segments.size()
	var dashes := 0
	for poly in segments:
		var line: PackedVector2Array = poly
		if line.size() != 2:
			continue
		# A ground dash is short, away from the disk and not the shaft/arrow.
		if line[0].distance_to(origin_screen) > ring_radius * 2.0 \
				and line[1].distance_to(origin_screen) > ring_radius * 2.0 \
				and line[0].distance_to(line[1]) < 80.0:
			dashes += 1
	_check(dashes >= 4, "the sun helper has a dashed ground line")

	# Point the light away from the ground: no fake hit and no fake dashes.
	var up_rotation := Quaternion(Vector3.RIGHT, deg_to_rad(90.0))
	_doc.set_object_transform(_light_id, origin, up_rotation, Vector3.ONE, false)
	await _refresh()
	var up_segments: Array = _view.directional_helper_segments(_light_id)
	_check(not _view.light_ground_ring_visible(_light_id),
		"an upward light reports no ground hit")
	_check(up_segments.size() <= down_count - 4,
		"an upward light draws no fake dashed ground line")
	_check(_all_finite(up_segments), "the upward sun helper stays finite")
	var up_end: Vector3 = _view.arrow_endpoint(_light_id)
	_check(up_end.is_finite() and (up_end - origin).normalized().distance_to(
		(-_doc.nodes.get(_light_id).global_transform.basis.z).normalized()) <= 0.01,
		"the upward arrow stays finite and follows the real -Z direction")
	# The endpoint clamp is an on-screen bound, not just a world length: at the
	# normal 10 m orbit an upward shaft must not end beyond the stage frame.
	var stage_frame := Rect2(24.0, 24.0, 915.0 - 48.0, 412.0 - 48.0)
	_check(stage_frame.has_point(_screen(up_end)),
		"the arrow endpoint stays inside the viewport at the normal orbit distance")

	# A visible ring/spoke/shaft is a hittable line.
	await _only_visible([_light_id])
	_doc.set_selection("")
	await _refresh()
	if not rings.is_empty():
		var ring: PackedVector2Array = rings[0]
		var midpoint := (ring[0] + ring[1]) * 0.5
		_check(_view.pick_marker_overlay(midpoint) == _light_id,
			"tapping the sun disk ring selects the light")
	# Zoom close so the disk is large enough to have a hit-free interior outside
	# the existing 26 px origin target.
	var saved_target: Vector3 = _view.target
	var saved_distance: float = _view.distance
	_view.target = origin
	_view.distance = 2.0
	_view._apply_orbit_camera()
	await _refresh()
	var close_segments: Array = _view.directional_helper_segments(_light_id)
	var close_origin := _screen(origin)
	var close_rings := _closed_rings(close_segments)
	var close_radius := 0.0
	if not close_rings.is_empty():
		for point in close_rings[0]:
			close_radius = maxf(close_radius, (point as Vector2).distance_to(close_origin))
	var interior := Vector2.INF
	for ratio in [0.55, 0.65, 0.75, 0.85]:
		for step in range(72):
			var angle := TAU * float(step) / 72.0
			var candidate := close_origin + Vector2(cos(angle), sin(angle)) * close_radius * float(ratio)
			if candidate.distance_to(close_origin) <= 30.0:
				continue
			if _view._marker_overlay_distance(_light_id, candidate) > float(_view_constant("MARKER_OVERLAY_PICK", 12.0)):
				interior = candidate
				break
		if interior != Vector2.INF:
			break
	_check(interior != Vector2.INF, "the sun disk has a real interior gap between its lines")
	if interior != Vector2.INF:
		_check(_view.pick_marker_overlay(interior) == "",
			"an empty area inside the sun disk is not picked as a line")
	_view.target = saved_target
	_view.distance = saved_distance
	_view._apply_orbit_camera()
	_doc.set_object_transform(_light_id, origin, Quaternion(Vector3.RIGHT, deg_to_rad(-40.0)) * Quaternion(Vector3.UP, deg_to_rad(-30.0)), Vector3.ONE, false)
	for entry in _doc.objects:
		var entry_id := str(entry.get("id", ""))
		_doc.set_object_visible(entry_id, true)
	await _refresh()


# -------------------------------------------------------------------------
# 3. Omni helper
# -------------------------------------------------------------------------

func _test_omni_helper() -> void:
	print("FEEDBACK GIZMOS STEP: omni helper")
	if not _has(_view, "omni_helper_segments"):
		_check(false, "EditorView exposes omni_helper_segments()")
		return
	_doc.set_selection(_omni_id)
	await _refresh()
	var segments: Array = _view.omni_helper_segments(_omni_id)
	var rings := _closed_rings(segments)
	_check(rings.size() >= 3,
		"the omni helper draws three orthogonal great circles")
	var obj: Dictionary = _doc.get_object(_omni_id)
	var node: Node3D = _doc.nodes.get(_omni_id)
	if node == null:
		_check(false, "the omni node exists")
		return
	var center := node.global_position
	var radius: float = _view.footprint_radius(obj)
	_check(_near(radius, float(obj.get("light_range", 0.0)), SHORT_EPS),
		"the range sphere uses the real light_range")
	var samples: Array[Vector3] = []
	for angle in [0.0, PI * 0.5, PI, PI * 1.5]:
		samples.append(center + Vector3(cos(angle) * radius, sin(angle) * radius, 0.0))
		samples.append(center + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius))
		samples.append(center + Vector3(0.0, cos(angle) * radius, sin(angle) * radius))
	var samples_ok := true
	for world in samples:
		if not _point_on_segments(_screen(world), segments, POINT_EPS):
			samples_ok = false
	_check(samples_ok, "all three great circles sit exactly on the real range sphere")
	var center_screen := _screen(center)
	var dots := 0
	for poly in segments:
		var line: PackedVector2Array = poly
		if line.size() != 2:
			continue
		if line[0].distance_to(center_screen) <= 16.0 \
				and line[1].distance_to(center_screen) <= 16.0 \
				and line[0].distance_to(line[1]) > 0.5:
			dots += 1
	_check(dots >= 3, "the sphere centre has a 3-axis centre dot")
	var spokes_ok := true
	for axis in [Vector3.RIGHT, Vector3.UP, Vector3.BACK]:
		if not _has_segment(segments, center_screen, _screen(center + axis * radius), POINT_EPS):
			spokes_ok = false
	_check(spokes_ok, "three radius spokes reach the real sphere surface")

	# The sphere genuinely crosses y = 0 here, so the ground ellipse is the real
	# intersection radius rather than the old arbitrary footprint ring.
	var ground_radius := sqrt(maxf(0.0, radius * radius - center.y * center.y))
	var ground: Array = _view.footprint_segments(_omni_id)
	_check(_view.footprint_visible(_omni_id), "an intersecting omni exposes its ground ellipse")
	_check(ground.size() == 1, "the ground aid is one real intersection circle")
	if not ground.is_empty():
		var ground_center := Vector3(center.x, 0.02, center.z)
		var ground_ok := true
		for angle in [0.0, PI * 0.5, PI, PI * 1.5]:
			var point := ground_center + Vector3(cos(angle) * ground_radius, 0.0, sin(angle) * ground_radius)
			if not _point_on_segments(_screen(point), ground, POINT_EPS):
				ground_ok = false
		_check(ground_ok, "the ground ellipse uses the analytic sphere/plane intersection radius")

	# Below the ground plane the sphere is still drawn; a fully buried sphere
	# has no ground intersection and therefore no fake ground ring.
	var saved_position := node.position
	_doc.set_object_transform(_omni_id, Vector3(saved_position.x, -(radius + 2.0), saved_position.z), node.quaternion, node.scale, false)
	await _refresh()
	var buried: Array = _view.omni_helper_segments(_omni_id)
	_check(_closed_rings(buried).size() >= 3,
		"the omni range sphere is still drawn below the ground plane")
	_check(not _view.footprint_visible(_omni_id), "a fully buried sphere reports no ground intersection")
	_check(_view.footprint_segments(_omni_id).is_empty(),
		"a fully buried sphere draws no fake ground ring")
	_check(_all_finite(buried), "the buried omni helper stays finite")
	_doc.set_object_transform(_omni_id, saved_position, node.quaternion, node.scale, false)
	await _refresh()
	_check(_view.marker_helper_segments(_omni_id).size() == _view.omni_helper_segments(_omni_id).size(),
		"the marker dispatch uses the omni helper geometry")

	# Zoom the editor camera inside the real range sphere. The great circles
	# must draw their visible arcs; one behind-camera sample may not erase a
	# whole ring.
	var saved_target: Vector3 = _view.target
	var saved_distance: float = _view.distance
	_view.target = center
	_view.distance = 1.5
	_view._apply_orbit_camera()
	await _refresh()
	var inside: Array = _view.omni_helper_segments(_omni_id)
	var arcs := 0
	for poly in inside:
		if (poly as PackedVector2Array).size() >= 3:
			arcs += 1
	_check(arcs >= 3,
		"the omni great circles still draw visible arcs with the camera inside the range sphere")
	var front_sample := Vector3.INF
	for index in range(48):
		var angle := TAU * float(index) / 48.0
		var world := center + Vector3(cos(angle) * radius, sin(angle) * radius, 0.0)
		if not _view._camera.is_position_behind(world):
			front_sample = world
			break
	_check(front_sample != Vector3.INF
			and _point_on_segments(_screen(front_sample), inside, POINT_EPS),
		"a visible point on the range sphere is still drawn from inside the sphere")
	_check(_all_finite(inside), "the omni helper stays finite with the camera inside the range sphere")
	_view.target = saved_target
	_view.distance = saved_distance
	_view._apply_orbit_camera()
	await _refresh()


# -------------------------------------------------------------------------
# 4. Origin pick depth
# -------------------------------------------------------------------------

func _test_origin_pick_depth() -> void:
	print("FEEDBACK GIZMOS STEP: origin pick depth")
	if not _has(_view, "_marker_origin_hit"):
		_check(false, "EditorView exposes _marker_origin_hit()")
		return
	var light_node: Node3D = _doc.nodes.get(_light_id)
	if light_node == null:
		_check(false, "the directional light node exists for the origin pick test")
		return
	var origin := light_node.global_position
	var origin_screen := _screen(origin)
	var camera: Camera3D = _view._camera
	var toward_light := (origin - camera.global_position).normalized()
	var cube_at := camera.global_position + toward_light * 4.0
	var cube_id: String = _doc.add_primitive("box", cube_at)
	_doc.set_object_transform(cube_id, cube_at, Quaternion.IDENTITY, Vector3(2.0, 2.0, 2.0), false)
	await _refresh()
	_check(_doc.get_object_aabb(cube_id).size.length() > 0.002,
		"the occlusion test mesh has real bounds")
	_view._pick(origin_screen)
	_check(_doc.selected_id == cube_id,
		"a nearer mesh beats an origin marker inside the 26 px target")
	_doc.delete_object(cube_id)
	await _refresh()

	# A marker hidden by update_marker_scales() is not an origin target.
	var omni_node: Node3D = _doc.nodes.get(_omni_id)
	var marker := omni_node.get_node_or_null("Marker") as Node3D
	if marker != null:
		marker.visible = true
		var origin_point := _screen(omni_node.global_position)
		_check(_view._marker_origin_hit(origin_point) == _omni_id,
			"a visible marker origin is pickable")
		# Probe inside the 26 px target but away from every projected helper
		# line, so only the marker origin can claim the tap.
		var probe := Vector2.INF
		for ring_index in range(6):
			for step in range(24):
				var angle := TAU * float(step) / 24.0
				var candidate := origin_point + Vector2(cos(angle), sin(angle)) * (14.0 + float(ring_index) * 2.0)
				if candidate.distance_to(origin_point) < 26.0 \
						and _view._marker_overlay_distance(_omni_id, candidate) > 12.0:
					probe = candidate
					break
			if probe != Vector2.INF:
				break
		_check(probe != Vector2.INF, "the origin target has space away from helper lines")
		if probe != Vector2.INF:
			_check(_view._marker_origin_hit(probe) == _omni_id,
				"a visible marker origin wins inside its 26 px target")
			# Isolate the omni so a neighbouring helper line cannot stand in
			# for the hidden marker's origin target.
			await _only_visible([_omni_id])
			marker.visible = false
			_check(_view._marker_origin_hit(probe) == "",
				"a hidden marker origin is not pickable")
			_view._pick(probe)
			_check(_doc.selected_id != _omni_id,
				"a hidden marker is not selected by normal picking")
			_check(_view.pick_marker_overlay(probe) != _omni_id,
				"a hidden marker is not selected by overlay picking")
			marker.visible = true
		for entry in _doc.objects:
			_doc.set_object_visible(str(entry.get("id", "")), true)
	else:
		_check(false, "the omni marker body exists")
	await _refresh()


# -------------------------------------------------------------------------
# 5. Common visual contract and compatibility
# -------------------------------------------------------------------------

func _test_common_contract() -> void:
	print("FEEDBACK GIZMOS STEP: common helper contract")
	for method in ["marker_helper_segments", "helper_color", "helpers_visible"]:
		if not _has(_view, method):
			_check(false, "EditorView exposes %s()" % method)
			return
	_check(_view_constant("LIGHT_HELPER_TYPES", []) == ["directional", "omni"],
		"the viewport helper list stores exactly directional and omni")
	_check(_near(float(_view_constant("MARKER_OVERLAY_WIDTH", 0.0)), 1.2, SHORT_EPS),
		"the bright helper line is 1.2 dp wide")
	_check(_near(float(_view_constant("MARKER_OVERLAY_UNDERLAY_WIDTH", 0.0)), 3.0, SHORT_EPS),
		"the dark helper underlay is 3 dp wide")
	_doc.set_selection(_cam_id)
	await _refresh()
	_check(_view.camera_frustum_segments(_cam_id).size() == _view.camera_helper_segments(_cam_id).size(),
		"camera_frustum_segments() remains a coherent compatibility wrapper")
	_check(_view.light_arrow_segments(_light_id).size() == _view.directional_helper_segments(_light_id).size(),
		"light_arrow_segments() remains a coherent compatibility wrapper")
	_check(_view._marker_overlay_segments(_cam_id).size() == _view.camera_helper_segments(_cam_id).size(),
		"the overlay pick path uses the camera helper geometry")
	_check(_view._marker_overlay_segments(_omni_id).size() == _view.omni_helper_segments(_omni_id).size(),
		"the overlay pick path uses the omni helper geometry")
	# Unknown light data must not invent a helper. The document's real add path
	# stores only directional and omni; this guards future data without adding
	# spot/area geometry.
	_doc.set_light_property(_omni_id, "light_type", "spot")
	await _refresh()
	_check(_view.marker_helper_segments(_omni_id).is_empty(),
		"an unsupported light type gets no fake helper geometry")
	_doc.set_light_property(_omni_id, "light_type", "omni")
	await _refresh()
	# Hidden nodes are not drawn or picked.
	_doc.set_object_visible(_cam_id, false)
	await _refresh()
	_check(_view.camera_helper_segments(_cam_id).is_empty(),
		"a hidden camera draws no helper")
	_doc.set_object_visible(_cam_id, true)
	await _refresh()


func _test_visibility() -> void:
	print("FEEDBACK GIZMOS STEP: helper visibility")
	if not _has(_view, "helpers_visible"):
		_check(false, "EditorView exposes helpers_visible()")
		return
	_check(_view.helpers_visible(), "helpers are visible in normal editing")
	_view.render_mode = true
	_check(not _view.helpers_visible(), "helpers are hidden in render mode")
	_view.render_mode = false
	_view.look_through = true
	_check(not _view.helpers_visible(), "helpers are hidden in look-through")
	_view.look_through = false
	_check(_view.helpers_visible(), "helpers return after render/look-through")


func _test_light_sheet() -> void:
	print("FEEDBACK GIZMOS STEP: light add sheet")
	if _editor == null or not _has(_editor, "_open_light_menu"):
		_check(false, "the editor exposes the light add sheet")
		return
	var anchor := Button.new()
	anchor.text = "anchor"
	anchor.position = Vector2(10.0, 10.0)
	anchor.size = Vector2(44.0, 44.0)
	_root.add_child(anchor)
	_editor._open_light_menu(anchor)
	await get_tree().process_frame
	var menu = _editor._light_menu
	_check(menu != null and menu.row_count() == 2,
		"the light add sheet still has exactly two rows")
	if menu != null:
		_check(menu.row_button("directional") != null, "the light add sheet offers Key light (directional)")
		_check(menu.row_button("omni") != null, "the light add sheet offers Omni light")
		_check(menu.row_button("spot") == null and menu.row_button("area") == null,
			"the light add sheet adds no spot or area row")
		menu.close()
	anchor.queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# Helpers
# -------------------------------------------------------------------------

func _only_visible(ids: Array) -> void:
	for entry in _doc.objects:
		var id := str(entry.get("id", ""))
		_doc.set_object_visible(id, ids.has(id))
	for _i in 2:
		await get_tree().process_frame
