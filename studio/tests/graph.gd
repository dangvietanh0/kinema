extends Control
## W3 graph suite: cubic math, format-5 curve metadata, the segment graph,
## the Animate layout and the W3 gate cases.
##
## One assertion per line, real document state only. The suite ends with
## `SUITE RESULT: PASS` and quits 0; any failure prints `GRAPH FAIL` and quits 1.

const DocumentScript = preload("res://src/core/document.gd")
const SpeedCurveScript = preload("res://src/core/speed_curve.gd")
const TimelineScript = preload("res://src/ui/timeline.gd")

var _failures: Array[String] = []
var _checks := 0


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("GRAPH OK: " + message)
	else:
		_failures.append(message)
		printerr("GRAPH FAIL: " + message)


func _ready() -> void:
	await get_tree().process_frame
	await _test_cubic_math()
	await _test_cubic_bake()
	await _test_bake_limits()
	await _test_cubic_bake_edges()
	await _test_v3_round_trip()
	await _test_segment_selection()
	await _test_ease_tab()
	await _test_preset_rail()
	await _test_value_tab()
	await _test_press_relative_value_drag()
	await _test_endpoint_rebake_and_invalidation()
	await _test_endpoint_shrink()
	await _test_speed_tab()
	await _test_family_presets_and_clear()
	await _test_all_presets()
	await _test_clip_isolation()
	await _test_timeline_transport_and_headers()
	await _test_animate_sizes()
	await _test_compact_curve_actions()
	await _test_graph_workspace()
	await _test_graph_state_preservation()
	await _test_graph_strip_and_helpers()
	await _test_graph_panels()
	await _test_timeline_graph_assignment()
	await _test_graph_drop_targets()
	await _test_graph_picker_docked()
	await _test_graph_picker_restores_overlay()
	await _test_graph_narrow_overlay()
	await _test_loop_motion_graph()
	_finish()


func _finish() -> void:
	# The suite deliberately expands the Graph strip and switches tabs; restore
	# the shared defaults so a later suite boots the same compact layout.
	Prefs.clear_value("ui.graph_strip_expanded")
	Prefs.clear_value("editor.graph_tab")
	Prefs.clear_value("ui.graph.canvas_height")
	if _failures.is_empty():
		print("SUITE RESULT: PASS (%d checks)" % _checks)
		get_tree().quit(0)
	else:
		printerr("SUITE RESULT: FAIL (%d failures of %d checks)" % [_failures.size(), _checks])
		get_tree().quit(1)


func _new_doc(title := "Graph Test") -> Node3D:
	var doc = DocumentScript.new()
	add_child(doc)
	doc.new_project(title, "blank")
	return doc


func _cube(doc) -> String:
	var id: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_fps(30)
	doc.set_duration(12.0)
	doc.set_selection(id)
	return id


func _two_keys(doc, id: String, t0 := 0.0, t1 := 1.0) -> void:
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": t0, "value": Vector3.ZERO},
		{"index": -1, "time": t1, "value": Vector3(10, 0, 0)},
	], "Seed keys")


# -------------------------------------------------------------------------
# Task 15 — cubic math and format 5
# -------------------------------------------------------------------------

func _test_cubic_math() -> void:
	print("GRAPH STEP: cubic math")
	_check(absf(SpeedCurveScript.cubic_ease(0.0, 0.42, 0.0, 0.58, 1.0)) < 0.000001,
		"cubic_ease(0) is 0")
	_check(absf(SpeedCurveScript.cubic_ease(1.0, 0.42, 0.0, 0.58, 1.0) - 1.0) < 0.000001,
		"cubic_ease(1) is 1")
	_check(absf(SpeedCurveScript.cubic_ease(0.5, 1.0 / 3.0, 1.0 / 3.0, 2.0 / 3.0, 2.0 / 3.0) - 0.5) < 0.001,
		"linear handles produce the identity curve")
	var last := -1.0
	var monotonic := true
	for i in range(101):
		var v: float = SpeedCurveScript.cubic_ease(float(i) / 100.0, 0.2, 0.8, 0.8, 0.2)
		if v < last - 0.000001:
			monotonic = false
		last = v
	_check(monotonic, "x handles clamped to [0,1] keep the curve monotonic in t")
	_check(is_finite(SpeedCurveScript.cubic_ease(0.5, -5.0, -3.0, 5.0, 4.0)),
		"out-of-range handles still return a finite value")
	_test_curve_precision()


## 0.4.2: the solver, slopes, endpoints and rotation interpolation are exact.
func _test_curve_precision() -> void:
	# The solved parameter reproduces x to 1e-10 for hard handles, including
	# handles on the time axis where x'(0) = 0 and plain Newton stalls.
	var worst := 0.0
	for handles in [[0.42, 0.58], [0.0, 1.0], [1.0, 0.0], [0.0, 0.0], [1.0, 1.0], [0.9, 0.1]]:
		for i in range(1, 200):
			var x := float(i) / 200.0
			var s: float = SpeedCurveScript.cubic_solve_x(x, handles[0], handles[1])
			var xs: float = SpeedCurveScript._cubic_bezier(s, handles[0], handles[1])
			worst = maxf(worst, absf(xs - x))
	_check(worst < 1e-10, "cubic_solve_x inverts x(s) to 1e-10 (worst " + str(worst) + ")")
	# CSS ease (0.25, 0.1, 0.25, 1) at x = 0.5 is 0.8024033877399112.
	_check(absf(SpeedCurveScript.cubic_ease(0.5, 0.25, 0.1, 0.25, 1.0) - 0.8024033877399112) < 1e-9,
		"cubic_ease matches the reference CSS ease value")
	# The analytic slope agrees with a central difference.
	var slope_ok := true
	for t in [0.1, 0.3, 0.5, 0.7, 0.9]:
		var h := 1e-5
		var numeric := (SpeedCurveScript.cubic_ease(t + h, 0.42, 0.0, 0.58, 1.0) - SpeedCurveScript.cubic_ease(t - h, 0.42, 0.0, 0.58, 1.0)) / (2.0 * h)
		if absf(numeric - SpeedCurveScript.cubic_ease_slope(t, 0.42, 0.0, 0.58, 1.0)) > 1e-4:
			slope_ok = false
	_check(slope_ok, "cubic_ease_slope is the analytic derivative of the eased curve")
	_check(absf(SpeedCurveScript.cubic_ease_slope(0.5, 1.0 / 3.0, 1.0 / 3.0, 2.0 / 3.0, 2.0 / 3.0) - 1.0) < 1e-9,
		"linear handles have slope 1 everywhere")
	var pts: PackedVector2Array = SpeedCurveScript.cubic_points(0.0, 1.5, 1.0, -0.5, 32)
	_check(pts.size() == 32 and pts[0] == Vector2.ZERO and pts[31] == Vector2.ONE,
		"the drawn Bézier runs from (0,0) to (1,1) by curve parameter")
	# Damped presets land exactly on 1: no jump on the last frame.
	var continuous := true
	for id in ["elastic_out", "elastic_in", "elastic_in_out", "spring", "expo_in", "expo_out", "expo_in_out"]:
		var near_end: float = SpeedCurveScript.evaluate(id, 0.9999)
		var near_start: float = SpeedCurveScript.evaluate(id, 0.0001)
		if absf(near_end - 1.0) > 0.002 or absf(near_start) > 0.002:
			continuous = false
			print("GRAPH NOTE: %s ends at %.5f / %.5f" % [id, near_start, near_end])
	_check(continuous, "elastic, spring and expo presets are continuous at both ends")
	var spring_custom: float = SpeedCurveScript.evaluate("spring", 0.9999, {"damping": 2.0, "frequency": 3.3, "velocity": 1.0})
	_check(absf(spring_custom - 1.0) < 0.005, "a lightly damped custom spring still settles on 1 (%.5f)" % spring_custom)
	# Eased rotation: shortest arc, exact endpoints, overshoot continues the arc.
	var q0 := Quaternion.IDENTITY
	var q1 := Quaternion(Vector3.UP, deg_to_rad(90.0))
	_check(SpeedCurveScript.eased_rotation(q0, q1, 1.0).is_equal_approx(q1), "eased rotation reaches the end key")
	var over: Quaternion = SpeedCurveScript.eased_rotation(q0, q1, 1.2)
	_check(absf(rad_to_deg(over.get_angle()) - 108.0) < 0.01, "rotation overshoot continues past the end key (108°)")
	var flipped: Quaternion = SpeedCurveScript.eased_rotation(q0, -q1, 0.5)
	_check(absf(rad_to_deg(flipped.get_angle()) - 45.0) < 0.01, "a sign-flipped key still takes the short way")
	var tiny := Quaternion(Vector3.RIGHT, 1e-5)
	var tiny_mid: Quaternion = SpeedCurveScript.eased_rotation(q0, tiny, 0.5)
	# Quaternion is single precision: read the half angle from the vector part.
	var tiny_angle := 2.0 * Vector3(tiny_mid.x, tiny_mid.y, tiny_mid.z).length()
	_check(absf(tiny_angle - 5e-6) < 1e-8, "tiny rotations interpolate instead of snapping")


func _test_cubic_bake() -> void:
	print("GRAPH STEP: cubic bake")
	var doc := _new_doc()
	var id := _cube(doc)
	_two_keys(doc, id, 0.0, 1.0)
	var undo_before: int = (doc._undo_stack as Array).size()
	var result: Dictionary = doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	_check(bool(result.get("ok", false)), "a 1 s segment at 30 fps bakes")
	var keys: Array = doc.get_channel_keys(id, "position")
	_check(keys.size() == 2, "a 1 s, 30 fps cubic segment keeps only its 2 endpoint keys")
	_check((doc._undo_stack as Array).size() == undo_before + 1,
		"one cubic curve apply is one undo entry")
	var v0: Vector3 = keys[0]["value"]
	var v1: Vector3 = keys[1]["value"]
	var value_ok := true
	for i in range(1, 10):
		var t := float(i) * 0.1
		var sampled: Vector3 = doc.sample_channel(id, "position", t)
		var expected: Vector3 = doc._curve_value("position", v0, v1,
			SpeedCurveScript.cubic_ease(t, 0.2, 0.8, 0.8, 0.2))
		if sampled.distance_to(expected) > 0.002:
			value_ok = false
	_check(value_ok, "sampled values match _curve_value(cubic_ease)")
	_check(absf(float(keys[0]["time"])) < 0.0001 and absf(float(keys[1]["time"]) - 1.0) < 0.0001,
		"endpoint keys are preserved")
	_check(doc.curve_segments().size() == 1, "the apply writes one curve record")
	var record: Dictionary = doc.curve_segments()[0]
	_check(str(record.get("family", "")) == "cubic", "the record family is cubic")
	_check(int(record.get("samples", -1)) == 0, "the record stores 0 interior samples")
	_check(str(record.get("preset", "")) == "custom", "a manual curve is a Custom preset")

	var span: Dictionary = doc.segment_span_at(id, "position", 0.5)
	_check(str(span.get("kind", "")) == "record", "an interior time resolves to the recorded segment")
	_check(absf(float(span.get("start", -1.0))) < 0.0001 and absf(float(span.get("end", -1.0)) - 1.0) < 0.0001,
		"the recorded segment keeps its authored span")

	doc.undo()
	_check(doc.get_channel_keys(id, "position").size() == 2, "undo restores the two endpoint keys")
	_check(doc.curve_segments().is_empty(), "undo removes the record")
	doc.redo()
	_check(doc.get_channel_keys(id, "position").size() == 2, "redo preserves the two endpoint keys")
	_check(doc.curve_segments().size() == 1, "redo restores the record")
	doc.queue_free()


func _test_bake_limits() -> void:
	print("GRAPH STEP: bake limits")
	var doc := _new_doc()
	var id := _cube(doc)
	doc.set_fps(30)
	_two_keys(doc, id, 0.0, 0.05)  # 1.5 frames
	var short: Dictionary = doc.bake_cubic_segment(id, "position", 0.0, 0.05, 0.2, 0.8, 0.8, 0.2)
	_check(not bool(short.get("ok", true)), "a sub-3-frame segment refuses the bake")
	_check(str(short.get("reason", "")) == "Segment too short to bake (3 frames minimum)",
		"the short-segment reason is exact")
	_check(doc.curve_segments().is_empty(), "a refused bake writes no metadata")

	var doc2 := _new_doc("Long Graph")
	var id2 := _cube(doc2)
	doc2.set_duration(12.0)
	_two_keys(doc2, id2, 0.0, 10.0)
	doc2.bake_cubic_segment(id2, "position", 0.0, 10.0, 0.2, 0.8, 0.8, 0.2)
	_check(doc2.get_channel_keys(id2, "position").size() == 2,
		"a 10 s segment at 30 fps keeps only 2 endpoint keys")
	doc.queue_free()
	doc2.queue_free()


func _test_cubic_bake_edges() -> void:
	print("GRAPH STEP: cubic bake edges")
	var ctx = await _host_graph(600, 324)
	var doc = ctx["doc"]
	var graph = ctx["graph"]
	var timeline = ctx["timeline"]
	var id: String = ctx["id"]
	# A third key leaves a plain interval after the record so navigation has
	# somewhere real to land.
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 2.0, "value": Vector3(0, 5, 0)},
	], "Third key")
	var undo_before: int = (doc._undo_stack as Array).size()
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	_check((doc._undo_stack as Array).size() == undo_before + 1,
		"the edges curve apply is exactly one undo entry")
	var keys: Array = doc.get_channel_keys(id, "position")
	_check(keys.size() == 3, "the edges curve apply keeps 2 segment keys plus the key after")
	var interior := 0
	for i in range(1, keys.size() - 1):
		var t := float(keys[i]["time"])
		if t > 0.001 and t < 0.999:
			interior += 1
	_check(interior == 0, "the edges curve apply leaves 0 interior keys inside 0-1 s")
	_check(absf(float(keys[keys.size() - 1]["time"]) - 2.0) < 0.0001,
		"the key at 2 s survives the apply untouched")

	# Sample and seek the live document at five times across the segment.
	var v0: Vector3 = keys[0]["value"]
	var v1: Vector3 = doc.sample_channel(id, "position", 1.0)
	var samples_ok := true
	for sample_time in [0.0, 0.2, 0.5, 0.8, 1.0]:
		doc.seek(float(sample_time))
		var played: Vector3 = doc.sample_channel(id, "position", float(sample_time))
		var node_pos: Vector3 = (doc.nodes[id] as Node3D).position
		var expected: Vector3 = doc._curve_value("position", v0, v1,
			SpeedCurveScript.cubic_ease(float(sample_time), 0.2, 0.8, 0.8, 0.2))
		if played.distance_to(expected) > 0.002 or node_pos.distance_to(expected) > 0.002:
			samples_ok = false
	_check(samples_ok, "playback and sampling match the cubic at five sample times")

	# A tap inside the bake selects the whole record; prev/next treat it as
	# one interval instead of 29 separate interior keys.
	graph.clear_selection()
	graph.set_tab("ease")
	var tap := Vector2(graph.time_to_point(0.5).x, graph.plot_rect().get_center().y)
	graph._press(tap)
	var tapped: Dictionary = graph.selection()
	_check(str(tapped.get("kind", "")) == "record",
		"a graph tap inside the bake selects the record")
	_check(absf(float(tapped.get("start", -1.0))) < 0.0001
		and absf(float(tapped.get("end", -1.0)) - 1.0) < 0.0001,
		"the tapped record keeps its authored 0-1 s span")
	_check(str(timeline.selected_span().get("kind", "")) == "record",
		"the tapped record is shared with the timeline")
	timeline.next_segment_button().pressed.emit()
	await get_tree().process_frame
	var next_span: Dictionary = timeline.selected_span()
	_check(str(next_span.get("kind", "")) == "plain"
		and absf(float(next_span.get("start", -1.0)) - 1.0) < 0.0001,
		"next segment skips the record's interior keys")
	timeline.prev_segment_button().pressed.emit()
	await get_tree().process_frame
	_check(str(timeline.selected_span().get("kind", "")) == "record",
		"prev segment returns to the record")
	ctx["timeline"].queue_free()
	doc.queue_free()


func _test_v3_round_trip() -> void:
	print("GRAPH STEP: format 5 and v3 round trip")
	var doc := _new_doc()
	var id := _cube(doc)
	_two_keys(doc, id, 0.0, 1.0)
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.42, 0.0, 0.58, 1.0)
	var saved: Dictionary = doc.to_data()
	_check(int(saved.get("format", 0)) == 5, "saving writes format 5")
	var clips: Array = saved.get("clips", [])
	_check(clips.size() == 1 and (clips[0] as Dictionary).get("curve_segments", []).size() == 1,
		"the clip carries one curve_segments record")
	var copy = DocumentScript.new()
	add_child(copy)
	copy.load_project(saved)
	_check(copy.curve_segments().size() == 1, "loading format 5 keeps the record")
	var loaded: Dictionary = copy.curve_segments()[0]
	_check(absf(float(loaded.get("x1", 0.0)) - 0.42) < 0.000001
		and absf(float(loaded.get("x2", 0.0)) - 0.58) < 0.000001,
		"the cubic handles survive the round-trip")
	var span: Dictionary = copy.segment_span_at(id, "position", 0.5)
	_check(str(span.get("kind", "")) == "record", "the record is selectable by its span after reload")

	# The reloaded record is a live curve, not frozen metadata: its handles
	# still resolve and a drag rewrites it in one transaction.
	var timeline = TimelineScript.new()
	add_child(timeline)
	timeline.setup(copy)
	timeline.set_available_width(600)
	timeline.size = Vector2(600, 324)
	await get_tree().process_frame
	timeline.set_mode("graph")
	await get_tree().process_frame
	var graph = timeline.segment_graph()
	graph.set_context(id, "position")
	graph.set_tab("ease")
	graph.set_selection(copy.segment_span_at(id, "position", 0.5))
	_check(graph.handle_positions().size() == 2,
		"the reloaded record exposes two draggable handles")
	var undo_before: int = (copy._undo_stack as Array).size()
	var op: Vector2 = graph.plot_rect().position
	var plot_size: Vector2 = graph.plot_rect().size
	graph.handle_drag(op + plot_size * Vector2(0.3, 0.8), op + plot_size * Vector2(0.7, 0.2))
	_check((copy._undo_stack as Array).size() == undo_before + 1,
		"a reloaded handle drag is one undo entry")
	_check(absf(float(copy.curve_segments()[0].get("x1", 0.0)) - 0.42) > 0.001,
		"a reloaded handle drag rewrites the cubic record")
	timeline.queue_free()

	var v3: Dictionary = saved.duplicate(true)
	v3["format"] = 3
	((v3["clips"] as Array)[0] as Dictionary).erase("curve_segments")
	var old = DocumentScript.new()
	add_child(old)
	old.load_project(v3)
	_check(old.curve_segments().is_empty(), "a format-3 file loads with no curve metadata")
	_check(int(old.to_data().get("format", 0)) == 5, "a loaded v3 project saves as format 5")
	doc.queue_free()
	copy.queue_free()
	old.queue_free()


# -------------------------------------------------------------------------
# Task 16 — the segment graph
# -------------------------------------------------------------------------

func _host_graph(width: float, height: float):
	var doc := _new_doc()
	var id := _cube(doc)
	_two_keys(doc, id, 0.0, 1.0)
	var timeline = TimelineScript.new()
	add_child(timeline)
	timeline.setup(doc)
	timeline.set_available_width(width)
	timeline.size = Vector2(width, height)
	await get_tree().process_frame
	timeline.set_mode("graph")
	await get_tree().process_frame
	var graph = timeline.segment_graph()
	graph.set_context(id, "position")
	return {"doc": doc, "timeline": timeline, "graph": graph, "id": id}


func _test_segment_selection() -> void:
	print("GRAPH STEP: segment selection")
	var ctx = await _host_graph(600, 324)
	var doc = ctx["doc"]
	var graph = ctx["graph"]
	var id: String = ctx["id"]
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 2.0, "value": Vector3(0, 5, 0)},
	], "Third key")
	var span: Dictionary = doc.segment_span_at(id, "position", 1.5)
	_check(str(span.get("kind", "")) == "plain", "between two keys is a plain segment")
	graph.set_selection(span)
	_check(graph.selection() == span, "the graph keeps the selected span")
	_check(graph.plot_rect().size.y >= 120.0, "the plot respects the 120 dp floor")
	_check(graph.key_points().size() == 3, "the graph draws every key")
	_check(graph.handle_hit_radius() == 22.0 and graph.key_hit_radius() == 22.0,
		"handles and keys keep 22 dp hit radii")
	var first: Dictionary = doc.segment_span_at(id, "position", 0.5)
	var next: Dictionary = doc.next_segment_span(id, "position", float(first["start"]), 1)
	_check(absf(float(next.get("start", -1.0)) - 1.0) < 0.0001,
		"next segment moves to the following interval")
	var prev: Dictionary = doc.next_segment_span(id, "position", float(first["start"]), -1)
	_check(prev.is_empty(), "previous at the first segment returns empty, not a wrap")
	var beyond: Dictionary = doc.next_segment_span(id, "position", float(span["start"]), 1)
	_check(beyond.is_empty(), "next after the last interval returns empty, not a wrap")

	# Tapping the middle plain segment selects it through the real graph path,
	# and the shared timeline receives the same span.
	graph.clear_selection()
	graph.set_tab("ease")
	var tap := Vector2(graph.time_to_point(1.5).x, graph.plot_rect().get_center().y)
	graph._press(tap)
	graph._release(tap)
	var tapped: Dictionary = graph.selection()
	_check(str(tapped.get("kind", "")) == "plain"
		and absf(float(tapped.get("start", -1.0)) - 1.0) < 0.0001
		and absf(float(tapped.get("end", -1.0)) - 2.0) < 0.0001,
		"tapping the middle plain segment selects its real 1-2 s span")
	_check(str(ctx["timeline"].selected_span().get("kind", "")) == "plain"
		and absf(float(ctx["timeline"].selected_span().get("start", -1.0)) - 1.0) < 0.0001,
		"the tapped segment is shared with the timeline")

	# The graph zooms to the selected span with 24 dp padding.
	var point: Vector2 = graph.time_to_point(float(tapped["start"]))
	_check(absf(point.x - (graph.plot_rect().position.x + 24.0)) < 1.0,
		"the selected start sits 24 dp from the plot edge")
	ctx["timeline"].queue_free()
	doc.queue_free()


func _test_ease_tab() -> void:
	print("GRAPH STEP: ease tab")
	var ctx = await _host_graph(600, 324)
	var doc = ctx["doc"]
	var graph = ctx["graph"]
	var id: String = ctx["id"]
	# The real tab buttons switch the Three views without losing context.
	for tab_id in ["value", "speed", "ease"]:
		graph.tab_button(tab_id).pressed.emit()
		_check(graph.tab() == tab_id, "the %s tab button switches tabs" % tab_id)
	var span: Dictionary = doc.segment_span_at(id, "position", 0.5)
	graph.set_selection(span)
	_check(graph.tab() == "ease", "the Ease tab can be selected")
	_check(graph.handle_positions().size() == 2, "a linear segment shows two cubic handles")
	_check(not graph.engine_ease_visible(), "a transition-1.0 segment has no engine ease badge")
	var undo_before: int = (doc._undo_stack as Array).size()
	graph.handle_drag(
		graph.plot_rect().position + graph.plot_rect().size * Vector2(0.3, 0.8),
		graph.plot_rect().position + graph.plot_rect().size * Vector2(0.7, 0.2))
	_check(doc.curve_segments().size() == 1, "a handle drag writes a curve record")
	_check((doc._undo_stack as Array).size() == undo_before + 1,
		"a handle drag is exactly one undo entry")
	var record: Dictionary = doc.curve_segments()[0]
	_check(str(record.get("family", "")) == "cubic", "the dragged segment is cubic")
	_check(graph.convert_button() == null or not graph.convert_button().visible,
		"a cubic record does not offer Convert to cubic")
	_check(graph.clear_button() != null and graph.clear_button().visible,
		"a cubic record offers Clear curve")

	# A legacy engine transition exposes the scalar field, never fake handles.
	doc.undo()
	var keys: Array = doc.get_channel_keys(id, "position")
	doc.set_key_transition(id, "position", 0, 0.5)
	graph.set_selection(doc.segment_span_at(id, "position", 0.5))
	graph.refresh()
	_check(graph.engine_ease_visible(), "a transition-0.5 segment shows Engine ease")
	_check(graph.handle_positions().is_empty(), "engine ease shows no cubic handles")
	_check(graph.bake_ease_button() != null and graph.bake_ease_button().visible,
		"engine ease offers Bake ease")
	var engine_undo: int = (doc._undo_stack as Array).size()
	graph.bake_ease_button().pressed.emit()
	await get_tree().process_frame
	_check(doc.curve_segments().size() == 1, "Bake ease writes a baked record")
	_check(str(doc.curve_segments()[0].get("family", "")) == "baked", "the baked family is recorded")
	_check(doc.get_channel_keys(id, "position").size() > 2,
		"Bake ease writes real interior keys")
	_check((doc._undo_stack as Array).size() == engine_undo + 1,
		"Bake ease is one undo entry")
	_check(graph.convert_button().visible, "a baked preset offers Convert to cubic")
	var convert_undo: int = (doc._undo_stack as Array).size()
	graph.convert_button().pressed.emit()
	await get_tree().process_frame
	_check(str(doc.curve_segments()[0].get("family", "")) == "cubic",
		"Convert to cubic writes linear handles")
	_check((doc._undo_stack as Array).size() == convert_undo + 1,
		"Convert to cubic is one undo entry")
	ctx["timeline"].queue_free()
	doc.queue_free()


func _test_preset_rail() -> void:
	print("GRAPH STEP: preset rail")
	var ctx = await _host_graph(600, 324)
	var graph = ctx["graph"]
	var doc = ctx["doc"]
	var id: String = ctx["id"]
	graph.set_selection(doc.segment_span_at(id, "position", 0.5))
	_check(graph.preset_ids() == PackedStringArray([
		"linear", "ease_in", "ease_out", "ease_in_out", "slow_in_fast_out",
		"back_out", "bounce", "elastic", "spring",
	]), "the rail lists the six cubic presets and three families")
	for preset in ["linear", "ease_in", "ease_out", "ease_in_out", "slow_in_fast_out", "back_out"]:
		_check(graph.preset_chip(preset) != null, "%s has a real chip" % preset)
		_check(graph.preset_chip(preset).custom_minimum_size.x >= 43.5
			and graph.preset_chip(preset).custom_minimum_size.y >= 43.5,
			"%s chip keeps a 44 dp target" % preset)
	graph.preset_chip("ease_in_out").pressed.emit()
	await get_tree().process_frame
	var record: Dictionary = doc.curve_segments()[0]
	_check(absf(float(record.get("x1", 0.0)) - 0.42) < 0.001, "Ease in-out applies x1 0.42")
	_check(str(record.get("preset", "")) == "ease_in_out", "the preset id is recorded")
	doc.undo()
	_check(doc.curve_segments().is_empty(), "undo removes the preset record")
	_check(doc.get_channel_keys(id, "position").size() == 2,
		"undo restores the preset's original keys")
	ctx["timeline"].queue_free()
	doc.queue_free()


# -------------------------------------------------------------------------
# Task 17 — transport, pane header, graph header and dope selection
# -------------------------------------------------------------------------

func _test_timeline_transport_and_headers() -> void:
	print("GRAPH STEP: timeline transport and headers")
	var ctx = await _host_graph(915, 500)
	var timeline = ctx["timeline"]
	var doc = ctx["doc"]
	var id: String = ctx["id"]
	_check(timeline.transport_panel().size.y >= 43.5, "the timeline transport is 44 dp")
	_check(timeline.pane_header().size.y >= 43.5, "the pane header is 44 dp")
	_check(timeline.graph_header().size.y >= 43.5, "the graph header is 44 dp")
	_check(timeline.play_button() != null, "the transport owns play/pause")
	_check(timeline.skip_button() != null, "the transport owns skip to start")
	_check(timeline.time_button() != null, "the transport owns the timecode")
	_check(timeline.add_key_button() != null, "the transport owns add key")
	_check(timeline.assign_button() != null, "the transport owns Assign graph")
	_check(timeline.toggle_button() != null, "the transport owns the fold action")
	_check(timeline.delete_key_button() != null,
		"the transport owns delete key")
	for removed in ["fps_button", "snap_button", "fit_button",
			"duration_chip"]:
		_check(not timeline.has_method(removed),
			"the transport no longer owns %s" % removed)
	_check(timeline.clip_selector().custom_minimum_size.x >= 96.0
		and timeline.clip_selector().custom_minimum_size.x <= 160.0,
		"the clip selector is 96–160 dp")
	_check(timeline.dope_tab().custom_minimum_size.x >= 60.0
		and timeline.graph_tab_button().custom_minimum_size.x >= 60.0,
		"Dope and Graph are 60 dp tabs")
	_check(timeline.dope_tab().custom_minimum_size.y >= 43.5
		and timeline.graph_tab_button().custom_minimum_size.y >= 43.5,
		"Dope and Graph are 44 dp tall")
	_check(timeline.prev_segment_button().custom_minimum_size.x >= 44.0
		and timeline.next_segment_button().custom_minimum_size.x >= 44.0,
		"prev/next segment are 44 dp")
	var graph = timeline.segment_graph()
	for tab_id in ["ease", "value", "speed"]:
		var tab_button: Button = graph.tab_button(tab_id)
		_check(tab_button != null and tab_button.custom_minimum_size.x >= 43.5
			and tab_button.custom_minimum_size.y >= 43.5,
			"the %s tab keeps a 44 dp touch target" % tab_id)

	# The timeline asks the editor for the same real time entry sheet; the
	# editor connection is asserted in the booted shell test in Task 18.
	var time_requests: Array[String] = []
	timeline.time_entry_requested.connect(func() -> void: time_requests.append("time"))
	timeline.time_button().pressed.emit()
	_check(time_requests == ["time"],
		"the Animate timecode requests the real time entry sheet")

	# Graph mode uses the segment graph; Dope mode shows the dope sheet.
	timeline.set_mode("graph")
	_check(timeline.segment_graph().visible, "Graph shows the segment graph")
	_check(not timeline.dope_sheet_visible(), "Graph hides the dope sheet")
	timeline.set_mode("dope")
	_check(timeline.dope_sheet_visible(), "Dope shows the dope sheet")
	_check(not timeline.segment_graph().visible, "Dope hides the segment graph")

	# Dope tap selects the recorded span.
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 2.0, "value": Vector3(20, 0, 0)},
	], "Third key")
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	timeline.set_mode("dope")
	timeline.set_channel("position")
	_check(timeline.select_span_at_time(0.5), "a dope tap at an interior key selects its record")
	_check(str(timeline.selected_span().get("kind", "")) == "record",
		"the selected recorded segment is shared with the dope sheet")
	timeline.set_mode("graph")

	timeline.next_segment_button().pressed.emit()
	await get_tree().process_frame
	_check(str(timeline.selected_span().get("kind", "")) == "plain",
		"next segment skips the baked interior keys and lands on the next plain interval")
	timeline.prev_segment_button().pressed.emit()
	await get_tree().process_frame
	_check(str(timeline.selected_span().get("kind", "")) == "record",
		"prev segment returns to the recorded span")
	ctx["timeline"].queue_free()
	doc.queue_free()


# -------------------------------------------------------------------------
# Task 18 — Animate layout, stage preview and persisted state
# -------------------------------------------------------------------------

func _boot_main(width: int, height: int):
	get_window().size = Vector2i(width, height)
	await get_tree().process_frame
	var packed: PackedScene = load("res://src/app/main.tscn")
	var main: Control = packed.instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	main._on_new_project_requested("Animate Layout", "blank")
	await get_tree().process_frame
	await get_tree().process_frame
	return main


func _animate_at(width: int, height: int) -> Dictionary:
	var main = await _boot_main(width, height)
	var editor = main._editor
	editor.set_workspace("animate")
	await get_tree().process_frame
	await get_tree().process_frame
	return {
		"main": main,
		"editor": editor,
		"stage": editor._stage_host.size.y,
		"pane": editor._timeline_panel.size.y,
		"timeline": editor._timeline.size.y,
	}


func _menu_index(menu: PopupMenu, text_value: String) -> int:
	for i in range(menu.item_count):
		if menu.get_item_text(i) == text_value:
			return i
	return -1


func _test_compact_curve_actions() -> void:
	print("GRAPH STEP: compact curve actions")
	# A standalone non-strip Timeline at 800x280 gives the graph body 192 dp,
	# under the 208 dp rail budget. That is the compact case the More menu owns.
	var ctx: Dictionary = await _host_graph(800, 280)
	var doc = ctx["doc"]
	var id: String = ctx["id"]
	var timeline = ctx["timeline"]
	var graph = ctx["graph"]
	_check(not graph.rail_visible(), "800x280: the compact graph hides the rail")
	timeline.select_span_at_time(0.5)
	graph.set_tab("ease")
	doc.set_key_transition(id, "position", 0, 0.5)
	graph.refresh()
	await get_tree().process_frame

	timeline._open_more_menu()
	var menu: PopupMenu = timeline._more_menu
	var bake_index := _menu_index(menu, "Bake ease")
	_check(bake_index >= 0, "800x280: More exposes Bake ease")
	_check(bake_index >= 0 and not menu.is_item_disabled(bake_index),
		"800x280: Bake ease is enabled for an engine transition")
	if bake_index >= 0:
		timeline._on_more_menu_id(menu.get_item_id(bake_index))
		await get_tree().process_frame
	_check(not doc.curve_segments().is_empty()
		and str(doc.curve_segments()[0].get("family", "")) == "baked",
		"800x280: More actually bakes the engine ease")

	timeline._open_more_menu()
	var convert_index := _menu_index(menu, "Convert to cubic")
	_check(convert_index >= 0, "800x280: More exposes Convert to cubic")
	_check(convert_index >= 0 and not menu.is_item_disabled(convert_index),
		"800x280: Convert to cubic is enabled for a baked record")
	if convert_index >= 0:
		timeline._on_more_menu_id(menu.get_item_id(convert_index))
		await get_tree().process_frame
	_check(not doc.curve_segments().is_empty()
		and str(doc.curve_segments()[0].get("family", "")) == "cubic",
		"800x280: More actually converts the record")

	timeline._open_more_menu()
	var clear_index := _menu_index(menu, "Clear curve")
	_check(clear_index >= 0, "800x280: More exposes Clear curve")
	_check(clear_index >= 0 and not menu.is_item_disabled(clear_index),
		"800x280: Clear curve is enabled for a record")
	if clear_index >= 0:
		timeline._on_more_menu_id(menu.get_item_id(clear_index))
		await get_tree().process_frame
	_check(doc.curve_segments().is_empty(), "800x280: More actually clears the curve")

	graph.set_tab("speed")
	timeline._open_more_menu()
	var edit_index := _menu_index(menu, "Edit ease")
	_check(edit_index >= 0, "800x280: More exposes Edit ease")
	_check(edit_index >= 0 and not menu.is_item_disabled(edit_index),
		"800x280: Edit ease is enabled outside the Ease tab")
	if edit_index >= 0:
		timeline._on_more_menu_id(menu.get_item_id(edit_index))
		await get_tree().process_frame
	_check(graph.tab() == "ease", "800x280: More actually opens the Ease tab")
	timeline.queue_free()
	doc.queue_free()
	await get_tree().process_frame


func _test_animate_sizes() -> void:
	print("GRAPH STEP: animate layout sizes")
	var ctx: Dictionary = await _animate_at(915, 412)
	var main = ctx["main"]
	var e = ctx["editor"]
	# The expanded band is a docked 120 dp surface, not a drawer over the
	# stage, and no longer stacks the shell transport on top of its own row.
	_check(absf(float(ctx["pane"]) - 120.0) <= 1.0,
		"915x412: the docked band is 120 dp")
	_check(absf(e._scene_workspace.timeline_mount().size.y - 120.0) <= 1.0,
		"915x412: the docked timeline is 120 dp")
	_check(e._scene_workspace.timeline_docked(),
		"915x412: the expanded band is docked below the stage")
	_check(e._stage_host.is_visible_in_tree(),
		"915x412: the stage stays visible above the docked band")
	_check(not e._timeline.pane_header().visible,
		"915x412: the Scene pane header is hidden")
	_check(not e._timeline.graph_header().visible,
		"915x412: the Scene graph header is hidden")
	_check(e._timeline.mode_switch_visible() == false,
		"915x412: Scene hides the Dope/Graph switch")
	_check(e._timeline.visible_channel_count() == 1,
		"915x412: Scene shows exactly one channel row")
	e._timeline.set_mode("graph")
	_check(e._timeline.mode() == "dope",
		"915x412: Scene refuses to leave the dope sheet")
	_check(absf(e._timeline.plot_height() - 48.0) <= 1.0,
		"915x412: Dope fills the body under a 28 dp ruler")
	var toggle: Button = e._timeline.toggle_button()
	_check(toggle != null, "915x412: the Scene chevron stays reachable")
	if toggle != null:
		toggle.pressed.emit()
		await get_tree().process_frame
		_check(not e._timeline_expanded,
			"915x412: the Scene chevron collapses the whole band")
	main.queue_free()
	await get_tree().process_frame

	ctx = await _animate_at(800, 360)
	main = ctx["main"]
	e = ctx["editor"]
	_check(absf(float(ctx["pane"]) - 120.0) <= 1.0,
		"800x360: the docked band is 120 dp")
	_check(absf(e._scene_workspace.timeline_mount().size.y - 120.0) <= 1.0,
		"800x360: the docked timeline is 120 dp")
	_check(e._scene_workspace.timeline_docked(),
		"800x360: the shallow band stays docked")
	_check(absf(e._timeline.plot_height() - 48.0) <= 1.0,
		"800x360: Dope fills the body under a 28 dp ruler")
	main.queue_free()
	await get_tree().process_frame

	ctx = await _animate_at(1280, 800)
	main = ctx["main"]
	e = ctx["editor"]
	# The taller window docks the same 120 dp band under the 44 dp top row
	# (800 - 44 - 1 - 120 - 1 = 634), returning 634 dp to the stage.
	_check(absf(float(ctx["stage"]) - 634.0) <= 1.0,
		"1280x800: the 120 dp docked band returns 634 dp to the stage")
	_check(e._timeline_expanded, "1280x800: the Animate band starts expanded")
	_check(absf(float(ctx["pane"]) - 120.0) <= 1.0,
		"1280x800: the docked band is 120 dp")
	_check(absf(e._scene_workspace.timeline_mount().size.y - 120.0) <= 1.0,
		"1280x800: the docked timeline mount is 120 dp")
	_check(e._scene_workspace.timeline_docked(),
		"1280x800: the tall band docks instead of drawing over the stage")
	_check(absf(e._timeline.plot_height() - 47.0) <= 1.0,
		"1280x800: Dope fills the body under a 28 dp ruler and 1 dp rule")
	_check(e._timeline_panel.get_parent() == e._scene_workspace,
		"the Scene timeline band is anchored to the Scene workspace")
	_check(not e._stage_host.is_ancestor_of(e._timeline_panel)
		and not e._stage_host.is_ancestor_of(e._timeline),
		"the Scene band and Timeline are not children of the stage host")
	var stage_expanded: float = e._stage_host.size.y
	e._set_timeline_expanded(false)
	await get_tree().process_frame
	_check(not e._scene_workspace.timeline_mount().visible
		and e._stage_host.size.y > stage_expanded,
		"collapsing the band returns the height to the stage")
	_check(not e._timeline_expanded, "the band toggle collapses the Scene timeline")
	_check(e._transport_bar.visible,
		"the collapsed band hands the row back to the shell transport")
	e._set_timeline_expanded(true)
	await get_tree().process_frame
	_check(e._timeline_expanded and e._scene_workspace.timeline_mount().visible,
		"toggling again expands the Scene timeline")
	_check(not e._transport_bar.visible,
		"the expanded band hides the shell transport")
	main.queue_free()
	await get_tree().process_frame

	# A fresh boot starts on Scene with the timeline band collapsed.
	var restored = await _boot_main(1280, 800)
	restored._editor.set_workspace("scene")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not restored._editor._timeline_expanded
		and not restored._editor._scene_workspace.timeline_mount().visible
		and restored._editor._timeline_panel.size.y <= 44.5,
		"a fresh boot starts with the Scene timeline collapsed")
	restored.queue_free()


# -------------------------------------------------------------------------
# Task 19 — Value tab and key info
# -------------------------------------------------------------------------

func _test_value_tab() -> void:
	print("GRAPH STEP: value tab")
	var ctx = await _host_graph(600, 324)
	var doc = ctx["doc"]
	var graph = ctx["graph"]
	var timeline = ctx["timeline"]
	var id: String = ctx["id"]
	graph.set_selection(doc.segment_span_at(id, "position", 0.5))
	graph.set_tab("value")
	_check(graph.tab() == "value", "the Value tab can be selected")
	graph.set_component("x")
	_check(graph.component() == "x", "the X component can be selected")
	_check(graph.value_editable(), "a single position component is editable")
	var undo_before: int = (doc._undo_stack as Array).size()
	var keys_before: Array = doc.get_channel_keys(id, "position")
	var target: Vector2 = graph.time_to_point(0.8) + Vector2(0, -30)
	graph.drag_key(1, target)
	var keys_after: Array = doc.get_channel_keys(id, "position")
	_check(absf(float(keys_after[1]["time"]) - 0.8) < 0.05,
		"horizontal drag retimes the key on the frame grid")
	_check((keys_after[1]["value"] as Vector3).x > (keys_before[1]["value"] as Vector3).x,
		"vertical drag raises the X value")
	_check((doc._undo_stack as Array).size() == undo_before + 1,
		"one key drag is one undo entry")

	graph.set_component("all")
	_check(not graph.value_editable(), "All is read-only")
	_check(graph.value_hint() == "Choose X, Y or Z to edit values.",
		"All states the exact read-only hint")

	graph.set_context(id, "rotation")
	graph.set_tab("value")
	_check(not graph.value_editable(), "rotation values are not directly editable")
	_check(graph.value_hint().to_lower().contains("rotation") and graph.value_hint().contains("gizmo"),
		"rotation states the quaternion/gizmo warning")

	# Add key at the playhead samples the real channel value.
	doc.seek(0.25)
	graph.set_context(id, "position")
	graph.set_component("x")
	var count_before: int = doc.get_channel_keys(id, "position").size()
	var sampled_before: Vector3 = doc.sample_channel(id, "position", 0.25)
	_check(graph.add_key_at_playhead(), "Add key inserts at the playhead")
	_check(doc.get_channel_keys(id, "position").size() == count_before + 1,
		"Add key writes a real key")
	var added_index: int = doc.get_key_index_at(id, "position", 0.25)
	_check(added_index >= 0, "the inserted key sits at the playhead")
	var added: Dictionary = doc.get_channel_keys(id, "position")[added_index]
	_check((added["value"] as Vector3).distance_to(sampled_before) < 0.01,
		"Add key samples the real channel value")
	graph.delete_selected_key()
	_check(doc.get_channel_keys(id, "position").size() == count_before,
		"Delete key removes the selected key")
	ctx["timeline"].queue_free()
	doc.queue_free()


func _mouse_button(position: Vector2, pressed: bool) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = position
	return event


func _test_press_relative_value_drag() -> void:
	print("GRAPH STEP: press-relative value drag")
	var ctx = await _host_graph(600, 324)
	var doc = ctx["doc"]
	var graph = ctx["graph"]
	var id: String = ctx["id"]
	graph.clear_selection()
	graph.set_tab("value")
	graph.set_component("x")
	graph.refresh()
	var press: Vector2 = graph.time_to_point(1.0)
	var release: Vector2 = press + Vector2(6, -24)
	# Resolve the expected time against the view that is on screen before the
	# press selects (and zooms to) the 0-1 s segment.
	var expected_time: float = graph.point_to_time(release)
	_check(expected_time > 1.1, "the pre-zoom 6 px drag resolves past 1.1 s")
	graph._gui_input(_mouse_button(press, true))
	graph._gui_input(_mouse_button(release, false))
	var keys: Array = doc.get_channel_keys(id, "position")
	var end_key: int = keys.size() - 1
	_check(absf(float(keys[end_key]["time"]) - expected_time) <= 1.0 / 30.0 + 0.001,
		"a 6 px press-release drag moves the key by the pre-zoom delta")
	_check(float(keys[end_key]["time"]) > 1.0,
		"the release point does not jump to the re-zoomed view")
	var info: Dictionary = graph.selected_key_info()
	_check(int(info.get("index", -1)) == end_key,
		"selection follows the moved key index")
	_check(absf(float(graph.selection().get("end", -1.0)) - float(keys[end_key]["time"])) < 0.001,
		"selection uses the moved key time, not the raw release point")
	ctx["timeline"].queue_free()
	doc.queue_free()


func _test_endpoint_shrink() -> void:
	print("GRAPH STEP: endpoint shrink")
	var ctx = await _host_graph(600, 324)
	var doc = ctx["doc"]
	var graph = ctx["graph"]
	var id: String = ctx["id"]
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	graph.set_selection(doc.segment_span_at(id, "position", 0.5))
	graph.set_tab("value")
	graph.set_component("x")
	var end_key: int = doc.get_channel_keys(id, "position").size() - 1
	graph.drag_key(end_key, graph.time_to_point(0.5))
	var keys: Array = doc.get_channel_keys(id, "position")
	_check(absf(float(keys[keys.size() - 1]["time"]) - 0.5) < 0.001,
		"an endpoint shrinks cleanly")
	_check(keys.size() == 2, "shrinking preserves only the two endpoint keys")
	var record: Dictionary = doc.curve_segments()[0] if not doc.curve_segments().is_empty() else {}
	_check(absf(float(record.get("end", -1.0)) - 0.5) < 0.001,
		"the record span follows the shrunk endpoint")
	ctx["timeline"].queue_free()
	doc.queue_free()

	# Shrinking all the way onto the other endpoint merges the duplicate times
	# (Godot keeps one key per time). The merged key must keep the moved value
	# and be the one the graph selects, not the authored start.
	ctx = await _host_graph(600, 324)
	doc = ctx["doc"]
	graph = ctx["graph"]
	id = ctx["id"]
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	graph.set_selection(doc.segment_span_at(id, "position", 0.5))
	graph.set_tab("value")
	graph.set_component("x")
	var start_value: Vector3 = doc.get_channel_keys(id, "position")[0]["value"]
	end_key = doc.get_channel_keys(id, "position").size() - 1
	graph.drag_key(end_key, graph.time_to_point(0.0) + Vector2(0, -20))
	keys = doc.get_channel_keys(id, "position")
	_check(keys.size() == 1, "a zero-length shrink merges the duplicate times")
	_check(keys.size() == 1 and absf(float(keys[0]["time"])) < 0.000001,
		"the merged key sits at the authored start time")
	_check(doc.curve_segments().is_empty(),
		"a zero-length endpoint move drops the record instead of guessing a span")
	var info: Dictionary = graph.selected_key_info()
	_check(int(info.get("index", -1)) == 0,
		"duplicate-time selection resolves to the merged moved key")
	_check(keys.size() == 1
		and float((keys[0]["value"] as Vector3).x) > float(start_value.x),
		"the merged key keeps the moved value, not the authored start")
	ctx["timeline"].queue_free()
	doc.queue_free()


func _test_endpoint_rebake_and_invalidation() -> void:
	print("GRAPH STEP: value endpoint rebake")
	var ctx = await _host_graph(600, 324)
	var doc = ctx["doc"]
	var graph = ctx["graph"]
	var id: String = ctx["id"]
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	graph.set_selection(doc.segment_span_at(id, "position", 0.5))
	graph.set_tab("value")
	graph.set_component("x")
	var undo_before: int = (doc._undo_stack as Array).size()
	var end_key: int = doc.get_channel_keys(id, "position").size() - 1
	graph.drag_key(end_key, graph.time_to_point(1.5))
	_check((doc._undo_stack as Array).size() == undo_before + 1,
		"an endpoint drag and its re-bake are one undo entry")
	var record: Dictionary = doc.curve_segments()[0]
	_check(absf(float(record.get("end", 0.0)) - 1.5) < 0.05,
		"the record span follows the moved endpoint")
	_check(doc.get_channel_keys(id, "position").size() == 2,
		"the moved span preserves only its 2 endpoint keys")

	# Dragging an interior key of an engine-baked record invalidates it.
	doc.bake_engine_ease(id, "position", 0)
	var interior := 5
	var interior_time: float = doc.get_channel_keys(id, "position")[interior]["time"]
	graph.drag_key(interior, graph.time_to_point(interior_time) + Vector2(0, -30))
	_check(doc.curve_segments().is_empty(), "an interior key edit invalidates the baked record")
	_check(doc.get_channel_keys(id, "position").size() > 2,
		"the edited key is kept as a normal key")
	ctx["timeline"].queue_free()
	doc.queue_free()

	# Deleting an interior key of a baked record invalidates the record.
	ctx = await _host_graph(600, 324)
	doc = ctx["doc"]
	graph = ctx["graph"]
	id = ctx["id"]
	doc.bake_engine_ease(id, "position", 0)
	graph.set_selection(doc.segment_span_at(id, "position", 0.5))
	graph.set_tab("value")
	graph.set_component("x")
	var delete_keys: Array = doc.get_channel_keys(id, "position")
	var delete_time := float(delete_keys[5]["time"])
	var delete_point: Vector2 = graph.time_to_point(delete_time)
	var delete_undo: int = (doc._undo_stack as Array).size()
	graph._press(delete_point)
	graph._release(delete_point)
	_check(graph.selected_key_info().size() > 0,
		"a value-tab tap selects the interior key before deletion")
	graph.delete_selected_key()
	_check(doc.curve_segments().is_empty(),
		"deleting an interior key invalidates the record")
	_check(doc.get_channel_keys(id, "position").size() == delete_keys.size() - 1,
		"deleting an interior key keeps every other key")
	_check((doc._undo_stack as Array).size() == delete_undo + 1,
		"delete key inside a record is one undo entry")
	ctx["timeline"].queue_free()
	doc.queue_free()


# -------------------------------------------------------------------------
# Task 20 — Speed tab, family presets and conversion
# -------------------------------------------------------------------------

func _test_speed_tab() -> void:
	print("GRAPH STEP: speed tab")
	var ctx = await _host_graph(600, 324)
	var doc = ctx["doc"]
	var graph = ctx["graph"]
	var id: String = ctx["id"]
	graph.set_selection(doc.segment_span_at(id, "position", 0.5))
	graph.set_tab("speed")
	var summary: Dictionary = graph.speed_summary()
	_check(is_finite(float(summary.get("average", NAN))), "speed average is finite")
	_check(is_finite(float(summary.get("peak", NAN))), "speed peak is finite")
	_check(absf(float(summary.get("average", 0.0)) - 10.0) < 0.5,
		"a 10-unit move over 1 s averages 10 units/s")
	_check(absf(float(summary.get("peak", 0.0)) - 10.0) < 0.5,
		"linear speed peaks at the same 10 units/s")
	_check(graph.handle_positions().size() == 2,
		"Speed still exposes the real authored handles")
	_check(graph.value_editable() == false, "Speed is read-only")
	var before_tab: String = graph.tab()
	graph.edit_ease_button().pressed.emit()
	_check(graph.tab() == "ease" and before_tab == "speed",
		"Edit ease switches to Ease with the same segment")
	_check(graph.selection() == doc.segment_span_at(id, "position", 0.5),
		"the selection survives the tab switch")

	# Rotation speed is angular, not a component delta. Use a second cube in
	# the same document: the graph is bound to `doc` and cannot sample another
	# document's objects.
	var rid: String = _cube(doc)
	doc.apply_key_edits(rid, "rotation", [
		{"index": -1, "time": 0.0, "value": Quaternion.IDENTITY},
		{"index": -1, "time": 1.0, "value": Quaternion(Vector3.UP, PI / 2.0)},
	], "Rotation keys")
	graph.set_context(rid, "rotation")
	graph.set_selection(doc.segment_span_at(rid, "rotation", 0.5))
	graph.set_tab("speed")
	var rsummary: Dictionary = graph.speed_summary()
	_check(absf(float(rsummary.get("average", 0.0)) - PI / 2.0) < 0.15,
		"rotation speed is angular radians per second")
	ctx["timeline"].queue_free()
	doc.queue_free()


func _test_family_presets_and_clear() -> void:
	print("GRAPH STEP: family presets and clear")
	var ctx = await _host_graph(600, 324)
	var doc = ctx["doc"]
	var graph = ctx["graph"]
	var id: String = ctx["id"]
	graph.set_selection(doc.segment_span_at(id, "position", 0.5))
	graph.set_tab("ease")
	var expected_curves := {
		"bounce": "bounce_out",
		"elastic": "elastic_out",
		"spring": "spring",
	}
	for family_id in expected_curves.keys():
		graph.set_selection(doc.segment_span_at(id, "position", 0.5))
		graph.preset_chip(family_id).pressed.emit()
		await get_tree().process_frame
		var family_record: Dictionary = doc.curve_segments()[0]
		_check(str(family_record.get("family", "")) == "preset",
			"%s records the preset family" % family_id)
		_check(str(family_record.get("preset", "")) == str(expected_curves[family_id]),
			"%s records its curve id" % family_id)
		_check(doc.get_channel_keys(id, "position").size() == 2,
			"%s keeps only 2 endpoint keys" % family_id)
	var undo_before: int = (doc._undo_stack as Array).size()
	graph.preset_chip("bounce").pressed.emit()
	await get_tree().process_frame
	_check(doc.curve_segments().size() == 1, "Bounce writes a record")
	_check(str(doc.curve_segments()[0].get("family", "")) == "preset",
		"Bounce records the preset family")
	_check(graph.handle_positions().is_empty(), "a family preset shows no cubic handles")
	_check(graph.baked_label().contains("Bounce"), "a family preset names the active preset")
	var badge: Label = graph.baked_badge() if graph.has_method("baked_badge") else null
	_check(badge != null and badge.visible and badge.text.contains("Bounce"),
		"a family preset renders the active preset label")
	_check(graph.preset_bar_visible(), "a family preset exposes its editable parameter bar")
	_check((doc._undo_stack as Array).size() == undo_before + 1,
		"one family preset is one undo entry")
	_check(graph.convert_button().visible, "a family preset offers Convert to cubic")
	graph.convert_button().pressed.emit()
	await get_tree().process_frame
	_check(str(doc.curve_segments()[0].get("family", "")) == "cubic",
		"Convert to cubic changes the family")
	_check(graph.baked_badge() == null or not graph.baked_badge().visible,
		"the preset label disappears for a cubic record")
	_check(graph.handle_positions().size() == 2,
		"the converted segment exposes linear cubic handles")
	var converted_undo: int = (doc._undo_stack as Array).size()
	var record: Dictionary = doc.curve_segments()[0]
	_check(absf(float(record.get("x1", 0.0)) - 1.0 / 3.0) < 0.001
		and absf(float(record.get("y1", 0.0)) - 1.0 / 3.0) < 0.001,
		"Convert to cubic starts at the linear handles")
	var op: Vector2 = graph.plot_rect().position
	var plot_size: Vector2 = graph.plot_rect().size
	graph.handle_drag(op + plot_size * Vector2(0.3, 0.8),
		op + plot_size * Vector2(0.7, 0.2))
	_check((doc._undo_stack as Array).size() == converted_undo + 1,
		"the first handle drag after conversion is one undo entry")
	_check(str(doc.curve_segments()[0].get("preset", "")) == "custom",
		"dragging after conversion marks the preset Custom")

	var live: Dictionary = doc.curve_segments()[0]
	_check(live.has("restore_transition"),
		"the handle drag keeps the recorded restore transition")
	var start_transition := float(live.get("restore_transition", 1.0))
	var clear_undo: int = (doc._undo_stack as Array).size()
	graph.clear_button().pressed.emit()
	await get_tree().process_frame
	_check(doc.curve_segments().is_empty(), "Clear curve removes the record")
	_check(doc.get_channel_keys(id, "position").size() == 2,
		"Clear curve keeps the two endpoint keys")
	_check(absf(float(doc.get_key_transition(id, "position", 0)) - start_transition) < 0.000001,
		"Clear curve restores the recorded start transition")
	_check((doc._undo_stack as Array).size() == clear_undo + 1,
		"Clear curve is one undo entry")
	doc.undo()
	_check(doc.curve_segments().size() == 1, "undo restores the cleared record")
	var restored: Dictionary = doc.curve_segments()[0]
	_check(str(restored.get("preset", "")) == "custom"
		and absf(float(restored.get("x1", 0.0)) - float(live.get("x1", 0.0))) < 0.000001,
		"undo restores the record's metadata")
	_check(absf(float(restored.get("restore_transition", 0.0)) - start_transition) < 0.000001,
		"undo restores the recorded transition")
	ctx["timeline"].queue_free()
	doc.queue_free()


func _test_all_presets() -> void:
	print("GRAPH STEP: preset handles")
	var expected := {
		"linear": [1.0 / 3.0, 1.0 / 3.0, 2.0 / 3.0, 2.0 / 3.0],
		"ease_in": [0.42, 0.0, 1.0, 1.0],
		"ease_out": [0.0, 0.0, 0.58, 1.0],
		"ease_in_out": [0.42, 0.0, 0.58, 1.0],
		"slow_in_fast_out": [0.7, 0.0, 1.0, 1.0],
		"back_out": [0.34, 1.56, 0.64, 1.0],
	}
	for preset_id in expected.keys():
		var ctx = await _host_graph(600, 324)
		var doc = ctx["doc"]
		var graph = ctx["graph"]
		var id: String = ctx["id"]
		graph.set_selection(doc.segment_span_at(id, "position", 0.5))
		graph.set_tab("ease")
		graph.preset_chip(preset_id).pressed.emit()
		await get_tree().process_frame
		var record: Dictionary = doc.curve_segments()[0]
		var values: Array = expected[preset_id]
		_check(absf(float(record.get("x1", 0.0)) - float(values[0])) < 0.001
			and absf(float(record.get("y1", 0.0)) - float(values[1])) < 0.001
			and absf(float(record.get("x2", 0.0)) - float(values[2])) < 0.001
			and absf(float(record.get("y2", 0.0)) - float(values[3])) < 0.001,
			"%s writes its exact handles" % preset_id)
		ctx["timeline"].queue_free()
		doc.queue_free()


func _test_clip_isolation() -> void:
	print("GRAPH STEP: clip curve isolation")
	var ctx = await _host_graph(600, 324)
	var doc = ctx["doc"]
	var graph = ctx["graph"]
	var id: String = ctx["id"]
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var first_clip: String = doc.active_clip_id()
	_check(doc.curve_segments().size() == 1, "the first clip owns its record")
	var second: String = doc.animation_system.create_clip("Second", 12.0)
	doc.set_active_clip(second)
	_check(doc.curve_segments().is_empty(), "a fresh clip starts with no records")
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 2.0, "value": Vector3(0, 10, 0)},
	], "Second clip keys")
	doc.bake_cubic_segment(id, "position", 0.0, 2.0, 0.42, 0.0, 0.58, 1.0)
	_check(doc.curve_segments().size() == 1, "the second clip writes its own record")
	var second_record: Dictionary = doc.curve_segments()[0]
	_check(absf(float(second_record.get("x1", 0.0)) - 0.42) < 0.000001
		and absf(float(second_record.get("end", 0.0)) - 2.0) < 0.000001,
		"the second clip keeps its own handles and span")
	doc.set_active_clip(first_clip)
	var first_record: Dictionary = doc.curve_segments()[0]
	_check(absf(float(first_record.get("x1", 0.0)) - 0.2) < 0.000001
		and absf(float(first_record.get("end", 0.0)) - 1.0) < 0.000001,
		"switching back restores the first clip's metadata")
	graph.set_context(id, "position")
	graph.set_selection(doc.segment_span_at(id, "position", 0.5))
	var first_span: Dictionary = graph.selection()
	_check(str(first_span.get("kind", "")) == "record"
		and absf(float(first_span.get("end", 0.0)) - 1.0) < 0.0001,
		"the graph follows the first clip's span")
	doc.set_active_clip(second)
	var second_span: Dictionary = doc.segment_span_at(id, "position", 1.0)
	_check(str(second_span.get("kind", "")) == "record"
		and absf(float(second_span.get("end", 0.0)) - 2.0) < 0.0001,
		"the second clip resolves its own 2 s record")
	_check(doc.curve_segments().size() == 1
		and absf(float(doc.curve_segments()[0].get("x2", 0.0)) - 0.58) < 0.000001,
		"the second clip does not inherit the first clip's metadata")
	ctx["timeline"].queue_free()
	doc.queue_free()


# -------------------------------------------------------------------------
# Task 7 — the Graph Editor workspace
# -------------------------------------------------------------------------

func _test_graph_workspace() -> void:
	print("GRAPH STEP: graph workspace")
	Prefs.set_value("ui.graph_strip_expanded", false)
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	var id: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_fps(30)
	doc.set_duration(12.0)
	doc.set_selection(id)
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
	], "Seed graph workspace keys")

	editor.set_workspace("graph")
	await get_tree().process_frame
	await get_tree().process_frame
	var graph = editor._graph_workspace
	_check(graph != null, "the Graph workspace is mounted")
	_check(editor._viewport_host == null or not editor._viewport_host.visible,
		"the Graph workspace has no visible viewport")
	_check(graph.canvas_mount().get_child_count() == 1,
		"the SegmentGraph is reparented into the canvas")
	_check(graph.timeline_mount().get_child_count() == 1,
		"the Timeline is reparented into the strip")
	_check(editor._timeline.get_parent() == graph.timeline_mount(),
		"there is one timeline instance")
	_check(editor._timeline.segment_graph().get_parent() == graph.canvas_mount(),
		"there is one SegmentGraph instance")
	_check(editor._timeline.strip_expanded() == false, "the strip starts collapsed")
	_check(editor._timeline.visible_channel_count() == 1,
		"the Graph strip shows exactly one channel row")
	_check(editor._timeline.transport_row_visible(),
		"the collapsed Graph strip keeps its own 44 dp transport")
	_check(editor._timeline.transport_panel().is_visible_in_tree(),
		"the Graph strip transport is live while collapsed")
	_check(graph.tracks_panel().channel_count() == doc.objects.size() * 3,
		"the tracks panel reads the document")
	_check(graph.saved_graphs_panel() != null, "the saved graphs panel is mounted")

	# The Graph workspace entry lives on the top switch, not the Scene tools.
	editor.set_workspace("scene")
	await get_tree().process_frame
	await get_tree().process_frame
	var graph_index: int = editor._workspace_bar.workspace_index("graph")
	_check(graph_index >= 0, "the workspace switch offers Graph")
	_check(editor._context_bar.action_button("graph") == null,
		"the Scene tool strip does not duplicate the Graph workspace")
	editor._workspace_bar.segments().selected.emit(graph_index)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(editor.workspace() == "graph", "Graph opens the Graph Editor")
	_check(editor._timeline.get_parent() == graph.timeline_mount(),
		"Graph mounts the one timeline")
	_check(graph_tracks_panel_scene_ok(), "the Graph Tracks panel scene is authored")
	main.queue_free()
	await get_tree().process_frame


func graph_tracks_panel_scene_ok() -> bool:
	var packed = load("res://src/ui/scenes/graph_tracks_panel.tscn")
	if packed == null:
		return false
	var panel = packed.instantiate()
	var ok: bool = panel is PanelContainer \
		and panel.find_child("Column", true, false) is VBoxContainer \
		and panel.find_child("Header", true, false) is HBoxContainer \
		and panel.find_child("Title", true, false) is Label \
		and panel.find_child("Chevron", true, false) is Button \
		and panel.find_child("Body", true, false) != null \
		and panel.find_child("Rows", true, false) is VBoxContainer
	panel.free()
	return ok


func _test_graph_state_preservation() -> void:
	print("GRAPH STEP: graph workspace state preservation")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	var id: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_fps(30)
	doc.set_duration(12.0)
	doc.set_selection(id)
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
		{"index": -1, "time": 2.0, "value": Vector3(0, 5, 0)},
	], "Seed state keys")
	editor.set_workspace("graph")
	await get_tree().process_frame
	await get_tree().process_frame
	var timeline = editor._timeline
	var segment_graph = timeline.segment_graph()
	timeline.set_channel("position")
	timeline.select_span_at_time(0.5)
	timeline.set_time_view(0.2, 0.8)
	segment_graph.set_tab("value")
	segment_graph.set_component("x")
	await get_tree().process_frame
	var span: Dictionary = timeline.selected_span()
	var view: Vector2 = timeline.time_view()
	var mode: String = timeline.mode()
	var tab: String = segment_graph.tab()
	var component: String = segment_graph.component()
	var timeline_id: int = timeline.get_instance_id()
	var graph_id: int = segment_graph.get_instance_id()
	_check(not span.is_empty(), "a real segment is selected before the walk")
	_check(mode == "dope", "the Graph strip keeps the dope body mode")

	var orders := [
		["scene", "graph", "material"],
		["scene", "material", "graph"],
		["graph", "scene", "material"],
		["graph", "material", "scene"],
		["material", "scene", "graph"],
		["material", "graph", "scene"],
	]
	for order in orders:
		for workspace_id in order:
			editor.set_workspace(str(workspace_id))
			await get_tree().process_frame
			await get_tree().process_frame
			_check(is_instance_valid(timeline) and timeline.get_instance_id() == timeline_id,
				"%s keeps the one Timeline instance" % workspace_id)
			_check(is_instance_valid(segment_graph)
				and segment_graph.get_instance_id() == graph_id,
				"%s keeps the one SegmentGraph instance" % workspace_id)
			_check(timeline.get_parent() != null,
				"%s keeps the timeline mounted exactly once" % workspace_id)
			if str(workspace_id) == "scene":
				_check(timeline.get_parent() == editor._scene_workspace.timeline_mount(),
					"scene mounts the timeline in the Scene band")
			elif str(workspace_id) == "graph":
				_check(timeline.get_parent() == editor._graph_workspace.timeline_mount(),
					"graph mounts the timeline in the strip")
			_check(timeline.selected_span() == span,
				"%s keeps the selected span" % workspace_id)
			var current_view: Vector2 = timeline.time_view()
			_check(absf(current_view.x - view.x) < 0.001
				and absf(current_view.y - view.y) < 0.001,
				"%s keeps the view window" % workspace_id)
			_check(timeline.mode() == mode,
				"%s keeps the pane mode" % workspace_id)
			_check(segment_graph.tab() == tab and segment_graph.component() == component,
				"%s keeps the SegmentGraph tab and component" % workspace_id)
	main.queue_free()
	await get_tree().process_frame


func _test_graph_strip_and_helpers() -> void:
	print("GRAPH STEP: graph strip and save helpers")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	var id: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_fps(30)
	doc.set_duration(12.0)
	doc.set_selection(id)
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
	], "Seed strip keys")
	editor.set_workspace("graph")
	await get_tree().process_frame
	await get_tree().process_frame
	var graph = editor._graph_workspace
	var timeline = editor._timeline

	_check(timeline.strip_mode(), "Graph enables the timeline strip mode")
	timeline.set_strip_expanded(false)
	await get_tree().process_frame
	_check(not timeline.strip_expanded(), "the strip can collapse")
	_check(absf(timeline.timeline_mount_size_y() - 44.0) <= 1.0 if timeline.has_method("timeline_mount_size_y") else graph.timeline_mount().size.y >= 43.5,
		"the collapsed strip is 44 dp")
	_check(absf(timeline.custom_minimum_size.y - 44.0) <= 0.1,
		"the collapsed Timeline reserves 44 dp")
	timeline.set_strip_expanded(true)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(timeline.strip_expanded(), "the strip can expand")
	_check(Prefs.get_value("ui.graph_strip_expanded", false),
		"strip expansion persists")
	_check(absf(timeline.custom_minimum_size.y - 132.0) <= 0.1,
		"the expanded Timeline reserves 132 dp")
	_check(absf(graph.timeline_mount().size.y - 132.0) <= 1.0,
		"the expanded strip mount is 132 dp")
	_check(timeline.dope_sheet_visible(), "the expanded strip shows the dope body")
	timeline._geometry(timeline._sheet)
	_check(absf(timeline._ruler_h) <= 0.001, "the strip collapses the dope ruler")
	timeline.set_channel("position")
	timeline.select_span_at_time(0.5)
	await get_tree().process_frame
	timeline._geometry(timeline._sheet)
	var row_span: Dictionary = timeline.span_at_row(
		Vector2(timeline._grid_left + 20.0, 5.0))
	_check(not row_span.is_empty() and str(row_span.get("channel", "")) == "position",
		"a row hit resolves the real segment")
	var miss_span: Dictionary = timeline.span_at_row(
		Vector2(timeline._grid_left + 20.0, timeline._sheet.size.y + 20.0))
	_check(miss_span.is_empty(), "a hit outside the rows returns empty")

	# A scene round trip keeps the persisted expansion.
	editor.set_workspace("scene")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not timeline.strip_mode(), "Scene leaves the strip mode")
	_check(timeline.get_parent() == editor._scene_workspace.timeline_mount(),
		"Scene reattaches the timeline")
	_check(timeline.segment_graph().get_parent() == timeline,
		"Scene reattaches the SegmentGraph")
	editor.set_workspace("graph")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(timeline.strip_mode() and timeline.strip_expanded(),
		"Graph restores the persisted expansion")

	# A plain span refuses with the library's exact reason.
	var plain_span: Dictionary = doc.segment_span_at(id, "position", 0.5)
	editor.select_graph_context(id, "position", plain_span)
	await get_tree().process_frame
	var plain_result: Dictionary = editor._save_graph_with_name("Plain")
	_check(not bool(plain_result.get("ok", true))
		and str(plain_result.get("reason", ""))
			== "Only cubic or preset segments can be saved as graphs.",
		"a plain span uses the exact library refusal")
	_check(doc.animation_system.graphs().is_empty(), "a refused save writes no graph")

	# A cubic record saves and renames through the Document wrappers.
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var record_span: Dictionary = doc.segment_span_at(id, "position", 0.5)
	editor.select_graph_context(id, "position", record_span)
	await get_tree().process_frame
	var saved: Dictionary = editor._save_graph_with_name("Ease Out")
	_check(bool(saved.get("ok", false)), "a cubic record saves a graph")
	var graphs: Array = doc.animation_system.graphs()
	_check(graphs.size() == 1 and str(graphs[0].get("name", "")) == "Ease Out",
		"the saved graph carries its name")
	var graph_id := str(graphs[0].get("id", "")) if not graphs.is_empty() else ""
	var renamed: Dictionary = editor._rename_graph_with_name(graph_id, "Renamed")
	_check(bool(renamed.get("ok", false))
		and str(doc.animation_system.graph(graph_id).get("name", "")) == "Renamed",
		"rename writes through the Document wrapper")

	# A baked record refuses with the exact baked message.
	doc.apply_key_edits(id, "scale", [
		{"index": -1, "time": 0.0, "value": Vector3.ONE},
		{"index": -1, "time": 1.0, "value": Vector3(2, 2, 2)},
	], "Seed baked scale")
	doc.set_key_transition(id, "scale", 0, 0.5)
	var baked: Dictionary = doc.bake_engine_ease(id, "scale", 0)
	_check(bool(baked.get("ok", false)), "the fixture bakes an engine ease")
	var baked_span: Dictionary = doc.segment_span_at(id, "scale", 0.5)
	editor.select_graph_context(id, "scale", baked_span)
	await get_tree().process_frame
	var baked_result: Dictionary = editor._save_graph_with_name("Baked")
	_check(not bool(baked_result.get("ok", true))
		and str(baked_result.get("reason", ""))
			== "Baked segments carry keys. Convert to cubic before saving.",
		"a baked span uses the exact library refusal")

	# The graph row carries the real actions and the save gating.
	for action_id in ["channel", "component", "ease", "value", "speed",
			"add_key", "save_graph", "fit"]:
		_check(editor._context_bar.action_button(action_id) != null,
			"the Graph row offers %s" % action_id)
	var authored_more: Button = editor._context_bar.action_button("more")
	_check(authored_more != null and authored_more.name == "More",
		"the Graph row keeps the authored More overflow")
	var more_buttons := 0
	for node in editor._context_bar.find_children("*", "Button", true, false):
		if str(node.get_meta("action_id", "")) == "more":
			more_buttons += 1
	_check(more_buttons == 1,
		"the authored More is the only overflow action")
	var save_button: Button = editor._context_bar.action_button("save_graph")
	_check(save_button != null and save_button.disabled,
		"save is disabled for a baked span")
	_check(save_button != null and save_button.tooltip_text
			== "Baked segments carry keys. Convert to cubic before saving.",
		"save states the exact baked reason")
	editor._context_bar.action_button("ease").pressed.emit()
	_check(editor._timeline.segment_graph().tab() == "ease",
		"the Ease action switches the graph tab")
	editor._context_bar.action_button("value").pressed.emit()
	_check(editor._timeline.segment_graph().tab() == "value",
		"the Value action switches the graph tab")

	# The component popup is anchored to its own row button and reflects the
	# real SegmentGraph component, not a hand-maintained duplicate list.
	var component_button: Button = editor._context_bar.action_button("component")
	editor._timeline.segment_graph().set_component("y")
	component_button.pressed.emit()
	await get_tree().process_frame
	var component_menu: PopupMenu = null
	for child in component_button.get_children():
		if child is PopupMenu:
			component_menu = child
	_check(component_menu != null,
		"the Component menu parents to its row button")
	if component_menu != null:
		var checked_text := ""
		var x_index := -1
		for i in range(component_menu.item_count):
			if component_menu.is_item_checked(i):
				checked_text = component_menu.get_item_text(i)
			if component_menu.get_item_text(i) == "X":
				x_index = i
		_check(checked_text == "Y",
			"the Component menu follows the real graph component")
		if x_index >= 0:
			component_menu.id_pressed.emit(x_index)
			_check(editor._timeline.segment_graph().component() == "x",
				"the Component menu writes the real graph component")
	main.queue_free()
	await get_tree().process_frame


func _test_graph_panels() -> void:
	print("GRAPH STEP: graph panels")
	var doc := _new_doc()
	var id := _cube(doc)
	_two_keys(doc, id)
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var saved: Dictionary = doc.save_curve_graph("Ease", id, "position", 0.0, 1.0)
	_check(bool(saved.get("ok", false)), "the panel fixture saves a graph")
	var graph_id := str(saved.get("id", ""))

	var tracks_packed = load("res://src/ui/scenes/graph_tracks_panel.tscn")
	_check(tracks_packed != null, "the Graph Tracks panel scene loads")
	if tracks_packed != null:
		var tracks = tracks_packed.instantiate()
		add_child(tracks)
		await get_tree().process_frame
		tracks.setup(doc)
		await get_tree().process_frame
		_check(tracks.channel_count() == doc.objects.size() * 3,
			"the Tracks panel counts every object channel")
		var requested: Array = []
		tracks.context_requested.connect(func(object_id: String, channel: String) -> void:
			requested.append([object_id, channel]))
		var button: Button = tracks.channel_button(id, "rotation")
		_check(button != null and button.custom_minimum_size.y >= 43.5,
			"a channel row keeps a 44 dp target")
		if button != null:
			button.pressed.emit()
		_check(requested.size() == 1 and requested[0] == [id, "rotation"],
			"a channel tap requests that real object channel")
		_check(tracks.expanded(), "the Tracks panel starts expanded")
		tracks.set_expanded(false)
		_check(not tracks.expanded(), "the Tracks panel collapses")
		tracks.set_expanded(true)
		tracks.queue_free()
		await get_tree().process_frame

	var saved_packed = load("res://src/ui/scenes/saved_graphs_panel.tscn")
	_check(saved_packed != null, "the Saved Graphs panel scene loads")
	if saved_packed != null:
		var library = saved_packed.instantiate()
		add_child(library)
		await get_tree().process_frame
		library.setup(doc)
		await get_tree().process_frame
		_check(library.card_count() == 1, "the library draws one card per graph")
		var card = library.card(graph_id)
		_check(card != null and card.graph_id() == graph_id,
			"the card carries its real graph id")
		_check(card != null and card.drag_payload()
				== {"type": "kinema_curve_graph", "id": graph_id},
			"the card exposes the Task 8 drag payload")
		if card != null:
			card.set_apply_enabled(false, "Select a cubic segment first.")
			_check(card.select_button().disabled,
				"an unavailable card disables its select target")
			var renames: Array = []
			var deletes: Array = []
			library.rename_requested.connect(func(graph_id_value: String) -> void:
				renames.append(graph_id_value))
			library.delete_requested.connect(func(graph_id_value: String) -> void:
				deletes.append(graph_id_value))
			card.overflow_button().pressed.emit()
			await get_tree().process_frame
			_check(library.menu().is_open(), "the card overflow opens the real menu")
			library.menu().row_button("rename").pressed.emit()
			await get_tree().process_frame
			_check(renames == [graph_id], "the overflow Rename requests the graph")
			card.overflow_button().pressed.emit()
			await get_tree().process_frame
			library.menu().row_button("delete").pressed.emit()
			await get_tree().process_frame
			_check(deletes == [graph_id], "the overflow Delete requests the graph")
		library.queue_free()
		await get_tree().process_frame

	var empty_doc := _new_doc("Empty Library")
	var empty_packed = load("res://src/ui/scenes/saved_graphs_panel.tscn")
	if empty_packed != null:
		var empty_library = empty_packed.instantiate()
		add_child(empty_library)
		await get_tree().process_frame
		empty_library.setup(empty_doc)
		await get_tree().process_frame
		_check(empty_library.card_count() == 0, "an empty library draws no cards")
		_check(empty_library.empty_visible() and empty_library.empty_text() != "",
			"an empty library shows a real empty state")
		empty_library.queue_free()
		await get_tree().process_frame
	empty_doc.queue_free()
	doc.queue_free()


# -------------------------------------------------------------------------
# Task 8 — assign saved graphs from the Scene timeline
# -------------------------------------------------------------------------

func _seed_assign_fixture(editor) -> Dictionary:
	var doc = editor.doc
	var obj: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_fps(30)
	doc.set_duration(12.0)
	doc.set_selection(obj)
	doc.apply_key_edits(obj, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
	], "Seed assign keys")
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var saved: Dictionary = doc.save_curve_graph("Assign ease", obj, "position", 0.0, 1.0)
	# Re-bake the target so one undo has a visibly different prior cubic shape.
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.42, 0.0, 0.58, 1.0)
	return {
		"doc": doc,
		"object": obj,
		"saved_id": str(saved.get("id", "")),
		"start": 0.0,
		"end": 1.0,
	}


func _test_timeline_graph_assignment() -> void:
	print("GRAPH STEP: timeline graph assignment")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var fixture := _seed_assign_fixture(editor)
	var doc = fixture["doc"]
	var obj: String = fixture["object"]
	var saved_id: String = fixture["saved_id"]
	var start: float = fixture["start"]
	var end: float = fixture["end"]
	editor.set_workspace("scene")
	editor._set_timeline_expanded(true)
	for _i in 3:
		await get_tree().process_frame

	_check(editor._timeline.assign_button() != null,
		"the Scene timeline transport exposes the Assign graph control")
	doc.seek(0.0)
	await get_tree().process_frame
	var resolved: Dictionary = editor.resolve_assign_target()
	_check(str(resolved.get("source", "")) == "playhead"
			and is_equal_approx(float(resolved.get("start", -1.0)), start),
		"the playhead segment resolves the assign target without a selection")
	_check(not editor._timeline.assign_button().disabled,
		"a saved library plus a playhead target enables Assign graph")
	_check(editor._timeline.assign_button().tooltip_text == "Assign graph",
		"the enabled assign control names the action")
	var idle_undo: int = doc.history_size()
	_check(editor.open_graph_picker(),
		"the picker opens from the playhead target without a selected span")
	await get_tree().process_frame
	_check(editor._workspace_panel.mode()
			== editor._workspace_panel.Mode.OVERLAY and
			doc.history_size() == idle_undo,
		"opening the picker alone mutates nothing")
	editor._workspace_panel.close_button().pressed.emit()
	await get_tree().process_frame

	# The resolver states the exact reason for each missing precondition.
	doc.set_selection("")
	await get_tree().process_frame
	editor._sync_assign_state()
	_check(str(editor.resolve_assign_target().get("reason", ""))
			== "Select an object first."
			and editor._timeline.assign_button().disabled
			and editor._timeline.assign_button().tooltip_text
				== "Select an object first.",
		"no selected object states the exact resolver reason")
	doc.set_selection(obj)
	editor._timeline.set_channel("rotation")
	await get_tree().process_frame
	editor._sync_assign_state()
	_check(str(editor.resolve_assign_target().get("reason", ""))
			== "The channel has no segments."
			and editor._timeline.assign_button().disabled
			and editor._timeline.assign_button().tooltip_text
				== "The channel has no segments.",
		"a channel without segments states the exact resolver reason")
	editor._timeline.set_channel("position")
	doc.seek(0.0)
	await get_tree().process_frame

	editor.select_graph_context(obj, "position", {"start": start, "end": end})
	await get_tree().process_frame
	_check(not editor._timeline.assign_button().disabled,
		"a selected segment enables Assign graph")
	editor.open_graph_picker()
	await get_tree().process_frame
	_check(editor._workspace_panel.mode()
			== editor._workspace_panel.Mode.OVERLAY,
		"the saved-graph picker opens in the Scene overlay host")
	var picker := editor._workspace_panel.content() as Control
	_check(picker != null and picker.card(saved_id) != null,
		"the picker lists the real saved graph cards")
	picker.card(saved_id).emit_signal("selected", saved_id)
	await get_tree().process_frame
	var applied: Dictionary = doc.curve_segment_at(obj, "position", start)
	_check(str(applied.get("family", "")) == "cubic"
			and absf(float(applied.get("x1", -1.0)) - 0.2) < 0.000001,
		"the picked graph bakes its cubic shape onto the selected segment")
	_check(editor._workspace_panel.mode()
			== editor._workspace_panel.Mode.HIDDEN, "picking closes the picker")
	doc.undo()
	var restored: Dictionary = doc.curve_segment_at(obj, "position", start)
	_check(str(restored.get("family", "")) == "cubic"
			and absf(float(restored.get("x1", -1.0)) - 0.42) < 0.000001,
		"one undo restores the source cubic segment")

	# Header close and scrim both dismiss without a document mutation.
	editor.open_graph_picker()
	await get_tree().process_frame
	var cancel_undo: int = (doc._undo_stack as Array).size()
	editor._workspace_panel.close_button().pressed.emit()
	await get_tree().process_frame
	_check(editor._workspace_panel.mode()
			== editor._workspace_panel.Mode.HIDDEN and
			(doc._undo_stack as Array).size() == cancel_undo,
		"the picker header closes without mutation")
	editor.open_graph_picker()
	await get_tree().process_frame
	var scrim_click := InputEventMouseButton.new()
	scrim_click.button_index = MOUSE_BUTTON_LEFT
	scrim_click.pressed = true
	editor._workspace_panel.call("_on_scrim_input", scrim_click)
	await get_tree().process_frame
	_check(editor._workspace_panel.mode()
			== editor._workspace_panel.Mode.HIDDEN and
			(doc._undo_stack as Array).size() == cancel_undo,
		"the picker scrim closes without mutation")

	# Back closes the picker before any workspace change.
	editor.open_graph_picker()
	await get_tree().process_frame
	var handled: bool = editor.handle_back()
	await get_tree().process_frame
	_check(handled and editor._workspace_panel.mode()
			== editor._workspace_panel.Mode.HIDDEN
			and editor.workspace() == "scene",
		"Back closes the picker first")

	# The Graph Editor library edits a resolved segment; the playhead is inside
	# the saved cubic, so Edit is live even with no explicit span selected.
	editor.set_workspace("graph")
	for _i in 2:
		await get_tree().process_frame
	editor.select_graph_context(obj, "position", {})
	await get_tree().process_frame
	var library = editor._graph_workspace.saved_graphs_panel()
	var library_card = library.card(saved_id)
	_check(library_card != null, "the Graph library keeps the saved card")
	_check(library_card != null and library_card.edit_button().text == "Edit",
		"a library card exposes the Edit action")
	_check(library_card != null and not library_card.edit_button().disabled,
		"Edit is live when the playhead resolves a real segment")
	_check(library_card != null and library_card.overflow_button().visible,
		"a library card keeps Rename/Delete available")
	var library_undo: int = (doc._undo_stack as Array).size()
	if library_card != null:
		library_card.edit_button().pressed.emit()
	await get_tree().process_frame
	_check((doc._undo_stack as Array).size() == library_undo + 1,
		"a library card Edit applies the graph in one undo")
	_check(editor.editing_graph_id() == saved_id,
		"the library card Edit records the editing graph")
	_check(absf(float(doc.curve_segment_at(obj, "position", start)
			.get("x1", -1.0)) - 0.2) < 0.000001,
		"the library card Edit bakes the saved shape")
	doc.undo()
	await get_tree().process_frame
	_check(absf(float(doc.curve_segment_at(obj, "position", start)
			.get("x1", -1.0)) - 0.42) < 0.000001,
		"one undo restores the library card Edit target")
	main.queue_free()
	await get_tree().process_frame


func _test_graph_drop_targets() -> void:
	print("GRAPH STEP: graph drop targets")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var fixture := _seed_assign_fixture(editor)
	var doc = fixture["doc"]
	var obj: String = fixture["object"]
	var saved_id: String = fixture["saved_id"]
	editor.set_workspace("graph")
	for _i in 2:
		await get_tree().process_frame
	var timeline = editor._timeline
	var library = editor._graph_workspace.saved_graphs_panel()
	timeline.set_channel("position")
	timeline.set_strip_expanded(false)
	await get_tree().process_frame
	_check(not timeline.has_drop_target()
			and timeline.drop_reason()
				== "Expand the timeline and select a clip segment to apply a graph.",
		"a collapsed strip is not a drop target and states the exact reason")

	timeline.set_strip_expanded(true)
	for _i in 2:
		await get_tree().process_frame
	_check(timeline.has_drop_target() and timeline.drop_reason() == "",
		"an expanded strip with a real channel is a drop target")
	var card = library.card(saved_id)
	_check(card != null and card._get_drag_data(Vector2.ZERO)
			== {"type": "kinema_curve_graph", "id": saved_id},
		"the card drag data carries the stable payload")
	timeline._geometry(timeline._sheet)
	var drop_pos := Vector2(timeline._grid_left + 20.0, 5.0)
	var drop_undo: int = (doc._undo_stack as Array).size()
	var dropped: bool = timeline.drop_graph(
		{"type": "kinema_curve_graph", "id": saved_id}, drop_pos)
	await get_tree().process_frame
	_check(dropped and (doc._undo_stack as Array).size() == drop_undo + 1,
		"a real row drop applies the graph through one undo entry")
	var record: Dictionary = doc.curve_segment_at(obj, "position", 0.0)
	_check(absf(float(record.get("x1", -1.0)) - 0.2) < 0.000001,
		"the row drop writes the saved graph shape")
	doc.undo()

	var refuse_undo: int = (doc._undo_stack as Array).size()
	var wrong_type: bool = timeline.drop_graph(
		{"type": "other", "id": saved_id}, drop_pos)
	var outside: bool = timeline.drop_graph(
		{"type": "kinema_curve_graph", "id": saved_id},
		Vector2(timeline._grid_left + 20.0, timeline._sheet.size.y + 20.0))
	_check(not wrong_type and not outside
			and (doc._undo_stack as Array).size() == refuse_undo,
		"invalid payloads and drops outside a row refuse without mutation")
	main.queue_free()
	await get_tree().process_frame


func _test_graph_picker_docked() -> void:
	print("GRAPH STEP: graph picker in the docked layout")
	var main = await _boot_main(1280, 800)
	var editor = main._editor
	var fixture := _seed_assign_fixture(editor)
	editor.set_workspace("scene")
	editor._set_timeline_expanded(true)
	for _i in 3:
		await get_tree().process_frame
	editor.select_graph_context(fixture["object"], "position",
		{"start": 0.0, "end": 1.0})
	await get_tree().process_frame
	editor.open_graph_picker()
	await get_tree().process_frame
	_check(editor._workspace_panel.mode()
			== editor._workspace_panel.Mode.OVERLAY,
		"the picker opens in overlay mode even with the docked column")
	editor._apply_shell()
	await get_tree().process_frame
	_check(editor._workspace_panel.mode()
			== editor._workspace_panel.Mode.OVERLAY,
		"a shell pass does not hide the open picker")
	editor.close_graph_picker()
	await get_tree().process_frame
	_check(editor._workspace_panel.mode()
			== editor._workspace_panel.Mode.HIDDEN,
		"closing the docked picker restores the hidden host")
	main.queue_free()
	await get_tree().process_frame


func _test_graph_picker_restores_overlay() -> void:
	print("GRAPH STEP: picker restores the Scene overlay")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var fixture := _seed_assign_fixture(editor)
	editor.set_workspace("scene")
	editor._set_timeline_expanded(true)
	for _i in 3:
		await get_tree().process_frame
	editor._toggle_scene_panel("scene")
	await get_tree().process_frame
	var host = editor._workspace_panel
	_check(host.mode() == host.Mode.OVERLAY and host.content() != null,
		"the Scene tree overlay opens before the picker")
	var tree_content: Control = host.content()
	editor.select_graph_context(fixture["object"], "position",
		{"start": 0.0, "end": 1.0})
	await get_tree().process_frame
	editor.open_graph_picker()
	await get_tree().process_frame
	_check(host.mode() == host.Mode.OVERLAY and host.content() != tree_content,
		"the picker takes over the Scene overlay host")
	host.close_button().pressed.emit()
	await get_tree().process_frame
	_check(host.mode() == host.Mode.OVERLAY and host.content() == tree_content,
		"the picker header restores the Scene tree overlay")

	# Android Back runs the same restoration path.
	editor.open_graph_picker()
	await get_tree().process_frame
	var handled: bool = editor.handle_back()
	await get_tree().process_frame
	_check(handled and host.mode() == host.Mode.OVERLAY
			and host.content() == tree_content,
		"Back restores the Scene tree overlay")
	main.queue_free()
	await get_tree().process_frame


func _test_graph_narrow_overlay() -> void:
	print("GRAPH STEP: narrow graph overlay")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	editor.set_workspace("graph")
	get_window().size = Vector2i(360, 640)
	main.refresh_layout_scale()
	for _i in 3:
		await get_tree().process_frame
	editor._apply_shell()
	await get_tree().process_frame
	await get_tree().process_frame
	var graph = editor._graph_workspace
	_check(not graph.narrow_bar().visible, "Graph removes the redundant NarrowBar row")
	_check(not graph.tracks_panel().visible and not graph.saved_graphs_panel().visible,
		"360 dp hides both graph columns")
	_check(editor._context_bar.action_button("tracks") != null and editor._context_bar.action_button("graphs") != null,
		"Graph ContextBar exposes Tracks and Graphs toggles")
	editor._context_bar.action_button("tracks").pressed.emit()
	await get_tree().process_frame
	var overlay = graph.workspace_overlay()
	_check(overlay.mode() == overlay.Mode.OVERLAY
		and overlay.content() == graph.tracks_panel(),
		"the Tracks button opens the single overlay")
	editor._context_bar.action_button("graphs").pressed.emit()
	await get_tree().process_frame
	_check(overlay.mode() == overlay.Mode.OVERLAY
		and overlay.content() == graph.saved_graphs_panel(),
		"the Graphs button replaces Tracks with Saved Graphs")
	overlay.close_button().pressed.emit()
	await get_tree().process_frame
	_check(overlay.mode() == overlay.Mode.HIDDEN,
		"closing the graph overlay hides it")
	editor._context_bar.action_button("tracks").pressed.emit()
	await get_tree().process_frame
	var scrim_click := InputEventMouseButton.new()
	scrim_click.button_index = MOUSE_BUTTON_LEFT
	scrim_click.pressed = true
	overlay.call("_on_scrim_input", scrim_click)
	await get_tree().process_frame
	_check(overlay.mode() == overlay.Mode.HIDDEN,
		"the graph scrim closes the narrow overlay")
	editor._context_bar.action_button("tracks").pressed.emit()
	await get_tree().process_frame
	var handled: bool = editor.handle_back()
	await get_tree().process_frame
	_check(handled and overlay.mode() == overlay.Mode.HIDDEN
			and editor.workspace() == "graph",
		"Back closes the graph overlay before leaving the workspace")
	main.queue_free()
	await get_tree().process_frame


func _test_loop_motion_graph() -> void:
	print("GRAPH STEP: loop animation preserves motion graph easing")
	var doc := await _new_doc("Loop Motion Graph")
	var obj: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_selection(obj)
	doc.set_duration(4.0)
	doc.seek(0.0)
	doc.set_object_transform(obj, Vector3.ZERO, Quaternion.IDENTITY, Vector3.ONE, false)
	doc.insert_channel_key("position")
	doc.seek(1.0)
	doc.set_object_transform(obj, Vector3(10.0, 0.0, 0.0), Quaternion.IDENTITY, Vector3.ONE, false)
	doc.insert_channel_key("position")
	# Steep ease-in cubic curve: at u=0.5, x is much smaller than linear 5.0.
	var res: Dictionary = doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.85, 0.0, 1.0, 0.15)
	_check(bool(res.get("ok", false)), "cubic curve segment applies cleanly")
	var base_mid: Vector3 = doc.sample_channel(obj, "position", 0.5)
	_check(base_mid.x < 2.0, "base cubic curve at t=0.5 is curved (x=%.3f < 2.0)" % base_mid.x)

	# 1. Per-object repeat loop must evaluate Motion Graph at t=1.5 (cycle 2 u=0.5) and t=2.5 (cycle 3 u=0.5).
	_check(doc.has_method("set_object_anim_loop"), "Document has set_object_anim_loop")
	if doc.has_method("set_object_anim_loop"):
		doc.call("set_object_anim_loop", obj, "repeat")
		doc.seek(1.5)
		await get_tree().process_frame
		var node: Node3D = doc.nodes.get(obj)
		_check(node != null and absf(node.position.x - base_mid.x) < 0.05,
			"object repeat loop at t=1.5 honors Motion Graph curve (got %.3f, expected %.3f)" % [node.position.x if node else -1.0, base_mid.x])
		doc.seek(2.5)
		await get_tree().process_frame
		_check(node != null and absf(node.position.x - base_mid.x) < 0.05,
			"object repeat loop at t=2.5 honors Motion Graph curve (got %.3f, expected %.3f)" % [node.position.x if node else -1.0, base_mid.x])

	# 2. Live AnimationPlayer playback wrapping past clip end + strip repeat must keep Motion Graph curves.
	var sys = doc.animation_system
	var strip_id: String = str(sys.layers()[0].get("strips", [])[0].get("id", ""))
	sys.update_strip(strip_id, {"repeat": 2.0})
	doc.seek_sequence(1.5)
	await get_tree().process_frame
	var seq_node: Node3D = doc.nodes.get(obj)
	_check(seq_node != null and absf(seq_node.position.x - base_mid.x) < 0.05,
		"repeated NLA strip at t=1.5 honors Motion Graph curve (got %.3f, expected %.3f)" % [seq_node.position.x if seq_node else -1.0, base_mid.x])

	# 3. Live clip playback (`doc.play()`) with `doc.loop = true` evaluates Motion Graph on frame advances.
	doc.set_duration(1.0)
	doc.set_loop(true)
	doc.seek(0.45)
	doc.play()
	await get_tree().process_frame
	await get_tree().process_frame
	var play_expected: Vector3 = doc.sample_channel(obj, "position", doc.current_time)
	var play_node: Node3D = doc.nodes.get(obj)
	_check(play_node != null and absf(play_node.position.x - play_expected.x) < 0.05,
		"live looped play() matches Motion Graph curve at t=%.3f" % doc.current_time)
	doc.pause()
	doc.queue_free()
