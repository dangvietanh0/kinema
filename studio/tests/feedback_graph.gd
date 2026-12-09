extends Control
## Task 14 feedback suite: the resizable Graph Editor canvas, view gestures,
## first-class handles/keys and the Edit/Update/Save As saved-graph flow.
##
## One assertion per line, real document state only. The suite ends with
## `SUITE RESULT: PASS` and quits 0; any failure prints `GRAPH EDITOR FAIL` and
## quits 1.

const DocumentScript = preload("res://src/core/document.gd")
const TimelineScript = preload("res://src/ui/timeline.gd")

const BAKED_SAVE_REASON := "Baked segments carry keys. Convert to cubic before saving."
const EMPTY_NAME_REASON := "Enter a graph name."
const LONG_NAME_REASON := "Graph names are limited to 48 characters."
const NO_OBJECT_REASON := "Select an object first."
const NO_SEGMENTS_REASON := "The channel has no segments."
const STALE_REASON := "The edited segment is no longer selected."

var _failures: Array[String] = []
var _checks := 0


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("GRAPH EDITOR OK: " + message)
	else:
		_failures.append(message)
		printerr("GRAPH EDITOR FAIL: " + message)


func _ready() -> void:
	await get_tree().process_frame
	# The editor restores the last Graph tab from Preferences. This suite
	# exercises the Ease splitter and its preset rail, so pin both shared UI
	# preferences to their defaults instead of inheriting a previous run.
	Prefs.clear_value("editor.graph_tab")
	Prefs.clear_value("ui.graph.canvas_height")
	Prefs.clear_value("ui.graph_strip_expanded")
	await _test_splitter_and_persistence()
	await _test_narrow_canvas_fit()
	await _test_zoom_pan_and_reset()
	await _test_handles_and_keys()
	await _test_preset_rail()
	await _test_edit_disabled_targets()
	await _test_edit_update_save_as()
	await _test_generated_family_refusal()
	await _test_document_replace_api()
	await _test_save_reload()
	_finish()


func _finish() -> void:
	Prefs.clear_value("editor.graph_tab")
	Prefs.clear_value("ui.graph.canvas_height")
	Prefs.clear_value("ui.graph_strip_expanded")
	if _failures.is_empty():
		print("SUITE RESULT: PASS (%d checks)" % _checks)
		get_tree().quit(0)
	else:
		printerr("SUITE RESULT: FAIL (%d failures of %d checks)" % [_failures.size(), _checks])
		get_tree().quit(1)


func _frames(count: int) -> void:
	for _i in range(count):
		await get_tree().process_frame


func _new_doc(title := "Graph Editor") -> Node:
	var doc = DocumentScript.new()
	add_child(doc)
	doc.new_project(title, "blank")
	doc.set_fps(30)
	doc.set_duration(12.0)
	return doc


func _seed_cubic(doc, title := "box") -> String:
	var id: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_selection(id)
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
	], "Seed keys")
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	doc.seek(0.5)
	return id


func _boot_main(width: int, height: int):
	get_window().size = Vector2i(width, height)
	await get_tree().process_frame
	var main = load("res://src/app/main.tscn").instantiate()
	add_child(main)
	await _frames(2)
	main._on_new_project_requested("Graph Editor Feedback", "blank")
	await _frames(2)
	return main


func _host_graph(width: float, height: float, tab := "ease"):
	var doc := _new_doc()
	var id := _seed_cubic(doc)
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
	graph.set_selection(doc.segment_span_at(id, "position", 0.5))
	graph.set_tab(tab)
	return {"doc": doc, "timeline": timeline, "graph": graph, "id": id}


func _mouse_button(position: Vector2, pressed: bool, double_click := false) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.double_click = double_click
	event.position = position
	return event


func _touch(position: Vector2, pressed: bool, index := 0, double_tap := false) -> InputEventScreenTouch:
	var event := InputEventScreenTouch.new()
	event.index = index
	event.position = position
	event.pressed = pressed
	event.double_tap = double_tap
	return event


func _touch_drag(position: Vector2, relative: Vector2, index := 0) -> InputEventScreenDrag:
	var event := InputEventScreenDrag.new()
	event.index = index
	event.position = position
	event.relative = relative
	return event


# -------------------------------------------------------------------------
# Splitter, floors and persistence
# -------------------------------------------------------------------------

func _test_splitter_and_persistence() -> void:
	print("GRAPH EDITOR STEP: splitter")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	var id: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_fps(30)
	doc.set_selection(id)
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
	], "Seed splitter keys")
	editor.set_workspace("graph")
	await _frames(2)
	var graph = editor._graph_workspace
	if not graph.has_method("splitter") or not graph.has_method("set_canvas_height"):
		_check(false, "the Graph workspace exposes the splitter height API")
		main.queue_free()
		return
	var constants: Dictionary = graph.get_script().get_script_constant_map()
	_check(is_equal_approx(float(constants.get("CANVAS_MIN", 0.0)), 160.0),
		"the canvas floor is 160 dp")
	_check(is_equal_approx(float(constants.get("STRIP_MIN", 0.0)), 44.0),
		"the strip floor is 44 dp")
	var splitter = graph.call("splitter") as Control
	_check(splitter != null, "the graph has a real height splitter")
	_check(splitter != null and splitter.mouse_filter == Control.MOUSE_FILTER_STOP,
		"the splitter owns the pointer instead of letting it through")
	_check(splitter != null \
			and splitter.mouse_default_cursor_shape == Control.CURSOR_VSIZE,
		"the splitter advertises the resize cursor")
	_check(splitter != null and is_equal_approx(splitter.size.y, 44.0),
		"the splitter hit line is 44 dp")
	var line: Control = splitter.find_child("SplitterLine", true, false) as Control \
		if splitter != null else null
	_check(line != null and is_equal_approx(line.size.y, 1.0),
		"the visible splitter line is 1 px")
	_check(line != null and line.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"the visible line never steals the splitter hit")
	var strip: Control = graph.get_node("Layout/StripMount") as Control
	_check(strip != null, "the splitter sits between the canvas and strip")

	var history_before: int = (doc._undo_stack as Array).size()
	graph.call("set_canvas_height", 100.0)
	await _frames(2)
	_check(is_equal_approx(float(graph.call("canvas_height")), 160.0),
		"a height below the canvas floor clamps at 160 dp")
	_check(is_equal_approx(float(Prefs.get_value("ui.graph.canvas_height", 0.0)), 160.0),
		"the clamped canvas height persists")
	_check((doc._undo_stack as Array).size() == history_before,
		"changing the canvas height never writes document history")

	graph.call("set_canvas_height", 200.0)
	await _frames(2)
	_check(is_equal_approx(float(graph.call("canvas_height")), 200.0),
		"the canvas height is settable")
	_check(is_equal_approx(float(Prefs.get_value("ui.graph.canvas_height", 0.0)), 200.0),
		"the set canvas height persists")

	graph.call("set_canvas_height", 9999.0)
	await _frames(2)
	var tall: float = float(graph.call("canvas_height"))
	_check(tall < 9999.0 and tall >= 160.0,
		"a height beyond the window clamps to the real workspace")
	_check(strip.size.y >= 43.5,
		"the strip never falls below its 44 dp floor")
	_check((doc._undo_stack as Array).size() == history_before,
		"a clamped resize still writes no document history")

	# A real drag: clamp at the canvas floor, then at the strip floor, and
	# persist only the released height.
	graph.call("set_canvas_height", 200.0)
	await _frames(2)
	var before_drag: int = (doc._undo_stack as Array).size()
	splitter.call("_gui_input", _mouse_button(Vector2(20, 22), true))
	splitter.call("_gui_input", _mouse_button(Vector2(20, -2000), false))
	await _frames(2)
	_check(is_equal_approx(float(graph.call("canvas_height")), 160.0),
		"dragging the splitter up clamps at 160 dp")
	_check(is_equal_approx(float(Prefs.get_value("ui.graph.canvas_height", 0.0)), 160.0),
		"releasing the splitter persists the clamped height")
	_check((doc._undo_stack as Array).size() == before_drag,
		"a splitter drag writes no document history")
	splitter.call("_gui_input", _mouse_button(Vector2(20, 22), true))
	splitter.call("_gui_input", _mouse_button(Vector2(20, 4000), false))
	await _frames(2)
	var low: float = float(graph.call("canvas_height"))
	_check(is_equal_approx(strip.size.y, 44.0),
		"dragging the splitter down keeps the strip exactly at its 44 dp floor")
	var layout_node: Control = graph.get_node("Layout") as Control
	var gaps := 0.0
	if layout_node != null:
		var visible_children := 0
		for child in layout_node.get_children():
			if child is Control and (child as Control).visible:
				visible_children += 1
		gaps = float(layout_node.get_theme_constant("separation")) \
			* float(maxi(0, visible_children - 1))
	var bottom_canvas: float = layout_node.size.y - splitter.size.y - strip.size.y - gaps
	_check(is_equal_approx(low, bottom_canvas),
		"dragging down clamps the canvas at body height minus the 44 dp strip")
	_check(is_equal_approx(float(Prefs.get_value("ui.graph.canvas_height", 0.0)), low),
		"the strip-floor release persists its clamped canvas height")

	# A real pointer drag through the viewport, not a direct virtual call: the
	# control must receive the press, report motion and resize on release.
	graph.call("set_canvas_height", 200.0)
	await _frames(2)
	var drag_moved := [false]
	splitter.connect("drag_moved", func(_y: float) -> void: drag_moved[0] = true)
	var viewport := get_viewport()
	var center: Vector2 = splitter.get_global_rect().get_center()
	var real_start: float = float(graph.call("canvas_height"))
	viewport.push_input(_mouse_button(center, true))
	var real_motion := InputEventMouseMotion.new()
	real_motion.position = center + Vector2(0, 40)
	real_motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	viewport.push_input(real_motion)
	viewport.push_input(_mouse_button(center + Vector2(0, 40), false))
	await _frames(2)
	_check(drag_moved[0], "a real pointer drag emits drag_moved")
	_check(absf(float(graph.call("canvas_height")) - (real_start + 40.0)) < 2.0,
		"a real pointer drag resizes the canvas by the pointer delta")

	# A double-tap returns to the automatic fill and forgets the explicit key.
	splitter.call("_gui_input", _mouse_button(Vector2(20, 22), true, true))
	await _frames(2)
	_check(is_equal_approx(float(Prefs.get_value("ui.graph.canvas_height", 0.0)), 0.0),
		"double-tapping the splitter clears the stored height")
	_check(not bool(Prefs.has_explicit("ui.graph.canvas_height")),
		"double-tapping the splitter removes the explicit preference")
	_check(float(graph.call("canvas_height")) > 160.0,
		"double-tapping restores the automatic canvas fill")

	graph.call("set_canvas_height", 160.0)
	await _frames(2)
	main.queue_free()
	await _frames(2)
	var restored = await _boot_main(915, 412)
	var restored_editor = restored._editor
	restored_editor.set_workspace("graph")
	await _frames(2)
	var restored_graph = restored_editor._graph_workspace
	_check(is_equal_approx(float(restored_graph.call("canvas_height")), 160.0),
		"a fresh Graph workspace restores the persisted height")
	# Leave the shared preference at its automatic default so later suites see
	# the real 915x412 layout instead of this test's clamped resize.
	var restored_splitter = restored_graph.call("splitter") as Control
	if restored_splitter != null:
		restored_splitter.call("_gui_input", _mouse_button(Vector2(20, 22), true, true))
		await _frames(2)
	restored.queue_free()
	await _frames(2)


# -------------------------------------------------------------------------
# Narrow-window canvas fit
# -------------------------------------------------------------------------

func _test_narrow_canvas_fit() -> void:
	print("GRAPH EDITOR STEP: narrow canvas fit")
	var main = await _boot_main(600, 960)
	var editor = main._editor
	var doc = editor.doc
	var id: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_fps(30)
	doc.set_selection(id)
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
	], "Seed narrow keys")
	editor.set_workspace("graph")
	await _frames(2)
	var graph = editor._graph_workspace
	# The 44 dp narrow bar only appears below 600 dp. Force that branch at the
	# same 600x960 window so the clamp is measured with the bar in the layout.
	graph.call("_apply_responsive", 599.0)
	await _frames(2)
	# Measure the siblings *before* the clamp runs: the strip's own minimum is
	# what the clamp must leave room for, and it changes with the narrow layout.
	var layout: Control = graph.get_node("Layout") as Control
	var strip: Control = graph.get_node("Layout/StripMount") as Control
	var narrow: Control = graph.get_node_or_null("Layout/NarrowBar") as Control
	var splitter_node: Control = graph.call("splitter") as Control
	var layout_h: float = layout.size.y
	var bar_h: float = narrow.size.y
	var splitter_h: float = splitter_node.size.y
	var strip_h: float = strip.get_combined_minimum_size().y
	graph.call("set_canvas_height", 9999.0)
	await _frames(2)
	var narrow_canvas: float = float(graph.call("canvas_height"))
	var stored: float = float(Prefs.get_value("ui.graph.canvas_height", 0.0))
	_check(stored <= layout_h - splitter_h - strip_h + 0.5,
		"the stored canvas height leaves room for the splitter and strip without a redundant NarrowBar")
	_check(is_equal_approx(stored, narrow_canvas),
		"the clamped canvas height is the height the canvas actually gets")
	_check(narrow != null and not narrow.visible,
		"the redundant narrow bar stays hidden while Graph toggles live in ContextBar")
	_check(strip != null and strip.size.y >= 43.5,
		"the strip keeps its 44 dp floor at 600x960")
	var layout_rect: Rect2 = layout.get_global_rect()
	var strip_rect: Rect2 = strip.get_global_rect() if strip != null else Rect2()
	_check(strip_rect.position.y >= layout_rect.position.y - 0.5 \
			and strip_rect.end.y <= layout_rect.end.y + 0.5,
		"the strip sits inside the Layout at 600x960")
	_check(float(graph.call("canvas_height")) >= 160.0,
		"the canvas keeps its 160 dp floor at 600x960")
	main.queue_free()
	await _frames(1)


# -------------------------------------------------------------------------
# Zoom, pan and reset
# -------------------------------------------------------------------------

func _test_zoom_pan_and_reset() -> void:
	print("GRAPH EDITOR STEP: zoom and pan")
	var ctx = await _host_graph(600, 400)
	var doc = ctx["doc"]
	var graph = ctx["graph"]
	var timeline = ctx["timeline"]
	for method in ["zoom_view", "pan_view", "reset_view", "view_scale",
			"view_start", "reset_button"]:
		if not graph.has_method(method):
			_check(false, "the SegmentGraph exposes " + method)
			timeline.queue_free()
			doc.queue_free()
			return

	var plot: Rect2 = graph.plot_rect()
	var focus: Vector2 = plot.get_center()
	var base_start: float = float(graph.call("view_start"))
	var base_scale: float = float(graph.call("view_scale"))
	var anchor_time: float = graph.point_to_time(focus)
	var undo_before: int = (doc._undo_stack as Array).size()
	var playhead_before: float = doc.current_time
	_check(is_equal_approx(base_scale, 1.0),
		"the graph starts at the reset view scale")
	_check(is_equal_approx(base_start, graph._window().x),
		"the reset view starts at the selected-span window")

	graph.call("zoom_view", 2.0, focus)
	var zoomed_time: float = graph.point_to_time(focus)
	var pixel_time: float = (graph._window().y - graph._window().x) / maxf(1.0, plot.size.x)
	_check(is_equal_approx(float(graph.call("view_scale")), 2.0),
		"zoom_view(2.0) doubles the view scale")
	_check(absf(zoomed_time - anchor_time) <= pixel_time + 0.000001,
		"the time under the zoom focus stays within one pixel")
	_check((doc._undo_stack as Array).size() == undo_before,
		"zooming writes no document history")
	_check(is_equal_approx(doc.current_time, playhead_before),
		"zooming does not move the playhead")

	graph.call("zoom_view", 1000.0, focus)
	_check(is_equal_approx(float(graph.call("view_scale")), 8.0),
		"the view scale clamps at 8.0")
	graph.call("zoom_view", 0.00001, focus)
	_check(is_equal_approx(float(graph.call("view_scale")), 0.25),
		"the view scale clamps at 0.25")

	graph.call("reset_view")
	_check(is_equal_approx(float(graph.call("view_scale")), 1.0),
		"reset_view restores the view scale")
	_check(absf(float(graph.call("view_start")) - base_start) < 0.000001,
		"reset_view restores the selected-span start")
	_check(absf(graph.point_to_time(focus) - anchor_time) <= 0.000001,
		"reset_view restores the time under the focus")
	_check((doc._undo_stack as Array).size() == undo_before,
		"reset_view writes no document history")

	# pan_view is the same view-only transform the touch path uses.
	var pan_start: float = float(graph.call("view_start"))
	var pan_span: float = graph._window().y - graph._window().x
	# Pan toward the interior: the reset window already sits at the clip start,
	# so a leftward pan would legitimately clamp instead of convert pixels.
	graph.call("pan_view", Vector2(-60.0, 0.0))
	_check(absf(float(graph.call("view_start")) - pan_start) > 0.000001,
		"panning shifts the visible time window")
	var expected_pan := pan_start + 60.0 / maxf(1.0, plot.size.x) * pan_span
	_check(absf(float(graph.call("view_start")) - expected_pan) <= 0.01,
		"a pan converts pixels to the real time delta")
	_check((doc._undo_stack as Array).size() == undo_before,
		"panning writes no document history")
	_check(is_equal_approx(doc.current_time, playhead_before),
		"panning does not move the playhead")

	# The view window never escapes the real clip range; a small margin of the
	# visible span is allowed so the endpoints stay reachable by touch.
	graph.call("reset_view")
	graph.call("zoom_view", 4.0, focus)
	var clip_span: float = graph._window().y - graph._window().x
	graph.call("pan_view", Vector2(100000.0, 0.0))
	var clip_left: float = graph._window().x
	_check(clip_left >= -0.05 * clip_span - 0.000001,
		"panning left clamps the window at the clip start")
	graph.call("pan_view", Vector2(-100000.0, 0.0))
	var clip_right: float = graph._window().y
	_check(clip_right <= doc.duration + 0.05 * clip_span + 0.000001,
		"panning right clamps the window at the clip end")
	_check((doc._undo_stack as Array).size() == undo_before,
		"clamped panning writes no document history")
	_check(is_equal_approx(doc.current_time, playhead_before),
		"clamped panning does not move the playhead")

	graph.call("reset_view")
	var magnify := InputEventMagnifyGesture.new()
	magnify.factor = 2.0
	magnify.position = focus
	graph.call("_gui_input", magnify)
	_check(is_equal_approx(float(graph.call("view_scale")), 2.0),
		"a pinch gesture follows the same zoom path")
	_check((doc._undo_stack as Array).size() == undo_before,
		"a pinch gesture writes no document history")
	_check(is_equal_approx(doc.current_time, playhead_before),
		"a pinch gesture does not move the playhead")

	# A two-finger distance change (a real pinch) zooms around the midpoint,
	# not only the desktop magnify event.
	# Seed a second segment [1.0, 3.0] and zoom out so finger 1 lands outside the
	# selected [0.0, 1.0] span over the second segment — exercising the re-target guard.
	doc.apply_key_edits(ctx["id"], "position", [
		{"index": -1, "time": 3.0, "value": Vector3(20, 0, 0)},
	], "Seed second segment")
	graph.set_selection(doc.segment_span_at(ctx["id"], "position", 0.5))
	graph.call("reset_view")
	graph.call("zoom_view", 0.25, plot.get_center())
	var pinch_undo_before: int = (doc._undo_stack as Array).size()
	var pinch_scale_before: float = float(graph.call("view_scale"))
	var pinch_span_before: Dictionary = (graph.get("_span") as Dictionary).duplicate(true)
	var pinch_mid := Vector2(graph.time_to_point(2.0).x, plot.get_center().y)
	var pinch_a := pinch_mid + Vector2(-40, 0)
	var pinch_b := pinch_mid + Vector2(40, 0)
	_check(graph.point_to_time(pinch_a) > 1.0 and graph.point_to_time(pinch_a) < 3.0,
		"the pinch finger starts inside the second segment outside the selected span")
	graph.call("_gui_input", _touch(pinch_a, true, 0))
	graph.call("_gui_input", _touch(pinch_b, true, 1))
	graph.call("_gui_input", _touch_drag(pinch_a - Vector2(20, 0), Vector2(-20, 0), 0))
	graph.call("_gui_input", _touch_drag(pinch_b + Vector2(20, 0), Vector2(20, 0), 1))
	_check(float(graph.call("view_scale")) > pinch_scale_before,
		"a two-finger pinch distance change zooms the graphic view")
	_check(graph.get("_span") == pinch_span_before,
		"a two-finger pinch never re-targets the edited span")
	_check((doc._undo_stack as Array).size() == pinch_undo_before,
		"a two-finger pinch writes no document history")
	_check(is_equal_approx(doc.current_time, playhead_before),
		"a two-finger pinch does not move the playhead")
	graph.call("_gui_input", _touch(pinch_a - Vector2(20, 0), false, 0))
	graph.call("_gui_input", _touch(pinch_b + Vector2(20, 0), false, 1))
	doc.undo()
	graph.set_selection(doc.segment_span_at(ctx["id"], "position", 0.5))

	graph.call("reset_view")
	var pan_before: float = float(graph.call("view_start"))
	var p0 := plot.position + Vector2(plot.size.x * 0.35, plot.size.y * 0.5)
	var p1 := plot.position + Vector2(plot.size.x * 0.65, plot.size.y * 0.5)
	graph.call("_gui_input", _touch(p0, true, 0))
	graph.call("_gui_input", _touch(p1, true, 1))
	graph.call("_gui_input", _touch_drag(p0 + Vector2(30, 0), Vector2(30, 0), 0))
	graph.call("_gui_input", _touch_drag(p1 + Vector2(30, 0), Vector2(30, 0), 1))
	_check(absf(float(graph.call("view_start")) - pan_before) > 0.000001,
		"a two-finger drag pans the graph")
	_check((doc._undo_stack as Array).size() == undo_before,
		"a two-finger drag writes no document history")
	_check(is_equal_approx(doc.current_time, playhead_before),
		"a two-finger drag does not move the playhead")
	graph.call("_gui_input", _touch(p0 + Vector2(30, 0), false, 0))
	graph.call("_gui_input", _touch(p1 + Vector2(30, 0), false, 1))

	graph.call("zoom_view", 2.0, focus)
	var reset_button: Button = graph.call("reset_button") as Button
	_check(reset_button != null and reset_button.visible,
		"the graph draws a visible reset control")
	_check(reset_button != null and reset_button.custom_minimum_size.y >= 43.5,
		"the reset control keeps a 44 dp target")
	if reset_button != null:
		reset_button.pressed.emit()
	_check(is_equal_approx(float(graph.call("view_scale")), 1.0),
		"the visible reset control calls reset_view")
	timeline.queue_free()
	doc.queue_free()
	await _frames(1)


# -------------------------------------------------------------------------
# Handles and keys
# -------------------------------------------------------------------------

func _test_handles_and_keys() -> void:
	print("GRAPH EDITOR STEP: handles and keys")
	var ctx = await _host_graph(600, 400, "value")
	var doc = ctx["doc"]
	var graph = ctx["graph"]
	var timeline = ctx["timeline"]
	var id: String = ctx["id"]
	for method in ["handle_points", "handle_drag", "handle_hit_radius", "key_points"]:
		if not graph.has_method(method):
			_check(false, "the SegmentGraph exposes " + method)
			timeline.queue_free()
			doc.queue_free()
			return
	# The Value drag edits one real vector component, exactly like the UI's
	# component switch. The handle path is component-independent.
	graph.set_component("x")
	var handle_points: Dictionary = graph.call("handle_points")
	_check(handle_points.size() == 2 and handle_points.has("out") and handle_points.has("in"),
		"a cubic record exposes both real handle points on the Value tab")
	_check(is_equal_approx(float(graph.call("handle_hit_radius")), 22.0),
		"handles keep a 22 dp hit radius")
	# 0.1.5 touch behavior: one finger on a knob previews it under the finger.
	var touch_start: Vector2 = handle_points["out"]
	var touch_undo: int = (doc._undo_stack as Array).size()
	graph.call("_gui_input", _touch(touch_start, true, 0))
	graph.call("_gui_input", _touch_drag(touch_start + Vector2(0, -20),
		Vector2(0, -20), 0))
	var touch_preview: Dictionary = graph.call("handle_points")
	_check(touch_preview.get("out", Vector2.ZERO).distance_to(touch_start) > 1.0,
		"a single-finger drag previews the handle under the finger")
	_check((doc._undo_stack as Array).size() == touch_undo,
		"the single-finger handle preview writes no history")
	graph.call("_gui_input", _touch(touch_start, false, 0))
	_check((doc._undo_stack as Array).size() == touch_undo,
		"a drag released back at its origin writes nothing")
	_check(graph.key_points().size() == 2,
		"the Value tab keeps only the 2 authored endpoint keys")
	# Handles are a property of the cubic record, not of the active tab. Ease,
	# Value and Speed all draw the same two authored points.
	for tab_id in ["ease", "speed", "value"]:
		graph.set_tab(str(tab_id))
		var tab_points: Dictionary = graph.call("handle_points")
		_check(tab_points.size() == 2 \
				and tab_points.has("out") and tab_points.has("in"),
			"the cubic handles are drawn on the %s tab" % str(tab_id))
	graph.set_tab("value")

	var undo_before: int = (doc._undo_stack as Array).size()
	var out_point: Vector2 = handle_points["out"]
	var in_point: Vector2 = handle_points["in"]
	graph.call("_gui_input", _mouse_button(out_point, true))
	graph.call("_gui_input", _mouse_button(out_point + Vector2(0, -24), false))
	_check((doc._undo_stack as Array).size() == undo_before + 1,
		"one handle release commits exactly one undo entry")
	var record: Dictionary = doc.curve_segments()[0]
	_check(str(record.get("preset", "")) == "custom",
		"a handle drag writes the custom cubic record")

	# A handle press previews without history until the release.
	undo_before = (doc._undo_stack as Array).size()
	var current: Dictionary = graph.call("handle_points")
	var current_out: Vector2 = current["out"]
	graph.call("_gui_input", _mouse_button(current_out, true))
	graph.call("_gui_input", InputEventMouseMotion.new())
	var motion := InputEventMouseMotion.new()
	motion.position = current_out + Vector2(0, -18)
	graph.call("_gui_input", motion)
	_check((doc._undo_stack as Array).size() == undo_before,
		"a handle motion previews without writing history")
	var preview: Dictionary = graph.call("handle_points")
	_check(preview["out"] != current_out,
		"the handle preview moves the visible point")
	graph.call("_gui_input", _mouse_button(current_out + Vector2(0, -18), false))
	_check((doc._undo_stack as Array).size() == undo_before + 1,
		"the handle preview commits once on release")

	# A no-move press/release is not an edit.
	undo_before = (doc._undo_stack as Array).size()
	current = graph.call("handle_points")
	graph.call("_gui_input", _mouse_button(current["out"], true))
	graph.call("_gui_input", _mouse_button(current["out"], false))
	_check((doc._undo_stack as Array).size() == undo_before,
		"a no-move handle release writes nothing")

	var handle_span: Dictionary = doc.segment_span_at(id, "position", 0.5)
	undo_before = (doc._undo_stack as Array).size()
	var direct: bool = bool(graph.call("handle_drag",
		handle_points["out"], handle_points["in"]))
	_check(direct, "handle_drag accepts two real handle points")
	_check((doc._undo_stack as Array).size() == undo_before + 1,
		"the public handle_drag path is one undo entry")
	doc.undo()
	doc.redo()
	graph.set_selection(handle_span)

	# A value-tab tap selects an endpoint key; a drag retimes and changes its value.
	var keys: Array = doc.get_channel_keys(id, "position")
	var end_idx := keys.size() - 1
	var key_point: Vector2 = graph.time_to_point(float(keys[end_idx]["time"]))
	graph.call("_press", key_point)
	graph.call("_release", key_point)
	var info: Dictionary = graph.selected_key_info()
	_check(int(info.get("index", -1)) == end_idx,
		"tapping a real key selects it")
	var key_value_before: float = float((keys[end_idx]["value"] as Vector3).x)
	undo_before = (doc._undo_stack as Array).size()
	var drag_target := key_point + Vector2(24, -30)
	graph.call("_press", key_point)
	graph.call("_release", drag_target)
	var edited: Array = doc.get_channel_keys(id, "position")
	_check(absf(float(edited[end_idx]["time"]) - float(keys[end_idx]["time"])) > 0.0001,
		"a key drag retimes horizontally")
	_check(float((edited[end_idx]["value"] as Vector3).x) > key_value_before,
		"a key drag changes the value vertically")
	_check((doc._undo_stack as Array).size() == undo_before + 1,
		"one key drag release is one undo entry")
	timeline.queue_free()
	doc.queue_free()
	await _frames(1)


# -------------------------------------------------------------------------
# Preset rail after apply
# -------------------------------------------------------------------------

func _test_preset_rail() -> void:
	print("GRAPH EDITOR STEP: preset rail")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	var id: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_fps(30)
	doc.set_selection(id)
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
	], "Seed preset keys")
	var library_before: int = doc.animation_system.graphs().size()
	editor.set_workspace("graph")
	await _frames(2)
	var graph = editor._timeline.segment_graph()
	editor.select_graph_context(id, "position", doc.segment_span_at(id, "position", 0.5))
	await _frames(1)
	var rail: ScrollContainer = graph.get("_rail_scroll") as ScrollContainer
	_check(rail != null and rail.visible, "the preset rail is visible at 915x412")
	var rail_constants: Dictionary = graph.get_script().get_script_constant_map()
	_check(is_equal_approx(float(rail_constants.get("RAIL_H", 0.0)), 56.0),
		"the preset rail is 56 dp: 44 dp chips plus the scrollbar")
	_check(graph.preset_chip("spring") != null \
			and graph.preset_chip("spring").size.y >= 43.5,
		"each preset chip keeps a 44 dp target")
	_check(rail != null and rail.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_SHOW_ALWAYS,
		"the preset rail exposes a real horizontal scrollbar")
	_check(_all_chips_enabled(graph), "every preset chip is present and enabled")
	# At 915x412 without side columns, the full-width graph fits all presets cleanly.
	var fits_wide: bool = rail != null and rail.get_h_scroll_bar().max_value <= rail.size.x + 1.0
	_check(rail != null and (fits_wide or rail.get_h_scroll_bar().visible),
		"the rail fits cleanly or draws a scrollbar when overflowing")
	_check(rail != null and rail.size.x >= 800.0,
		"collapsing Graph side columns below 1024 dp gives the canvas >= 800 dp at 915x412")
	if rail != null:
		rail.scroll_horizontal = int(rail.get_h_scroll_bar().max_value)
		await _frames(1)
	var last: Button = graph.preset_chip("spring")
	var reset_button: Button = graph.call("reset_button") as Button
	_check(last != null and last.global_position.x + last.size.x
			<= graph.global_position.x + graph.size.x + 1.0,
		"the last preset is reachable without clipping at 915x412")
	var rail_scrollbar: HScrollBar = rail.get_h_scroll_bar() if rail != null else null
	_check(rail_scrollbar != null and rail_scrollbar.visible,
		"the rail exposes its scrollbar under the chips")
	_check(rail != null and rail.size.y \
			- graph.preset_chip("spring").custom_minimum_size.y >= 11.0,
		"the rail keeps 12 dp for the scrollbar above the 44 dp chips")
	_check(last != null and rail_scrollbar != null \
			and last.get_global_rect().end.y \
				<= rail_scrollbar.get_global_rect().position.y + 0.5,
		"the last preset is never clipped under the scrollbar at 915x412")
	_check(last != null and reset_button != null \
			and last.global_position.x + last.size.x <= reset_button.global_position.x,
		"the reset control never covers the last preset")

	graph.preset_chip("back_out").pressed.emit()
	await _frames(1)
	_check(graph.handle_positions().size() == 2,
		"a cubic preset exposes editable handles immediately")
	_check(not graph.preset_chip("back_out").disabled,
		"a cubic preset chip stays enabled after apply")
	_check(_all_chips_enabled(graph),
		"every chip stays enabled after a cubic preset")

	for preset_id in ["bounce", "elastic", "spring"]:
		var label := str(preset_id).capitalize()
		graph.preset_chip(str(preset_id)).pressed.emit()
		await _frames(1)
		var family: Dictionary = doc.curve_segments()[0]
		_check(str(family.get("family", "")) == "preset",
			"%s stays a real generated preset family" % label)
		_check(graph.handle_positions().is_empty(),
			"%s never fabricates cubic handles" % label)
		_check(not graph.preset_chip(str(preset_id)).disabled,
			"%s stays enabled after apply" % label)
		_check(_all_chips_enabled(graph),
			"every chip stays enabled after %s" % label)
		graph.set_tab("value")
		graph.set_component("x")
		_check(graph.key_points().size() == 2,
			"%s keeps only 2 endpoint keys in Value" % label)
		_check(graph.value_editable(),
			"%s keeps its Value keys editable" % label)
		graph.set_tab("ease")
	_check(doc.animation_system.graphs().size() == library_before,
		"applying presets never creates synthetic graph records")
	main.queue_free()
	await _frames(2)

	# The same rail remains fully reachable in a tall narrow window.
	var tall = await _boot_main(600, 960)
	var tall_editor = tall._editor
	var tall_doc = tall_editor.doc
	var tall_id: String = tall_doc.add_primitive("box", Vector3.ZERO)
	tall_doc.set_fps(30)
	tall_doc.set_selection(tall_id)
	tall_doc.apply_key_edits(tall_id, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
	], "Seed tall preset keys")
	tall_editor.set_workspace("graph")
	await _frames(2)
	var tall_graph = tall_editor._timeline.segment_graph()
	tall_editor.select_graph_context(tall_id, "position",
		tall_doc.segment_span_at(tall_id, "position", 0.5))
	await _frames(1)
	var tall_rail: ScrollContainer = tall_graph.get("_rail_scroll") as ScrollContainer
	_check(tall_rail != null and tall_rail.visible,
		"the preset rail is visible at 600x960")
	_check(_all_chips_enabled(tall_graph),
		"every preset chip is present and enabled at 600x960")
	if tall_rail != null:
		tall_rail.scroll_horizontal = int(tall_rail.get_h_scroll_bar().max_value)
		await _frames(1)
	var tall_last: Button = tall_graph.preset_chip("spring")
	var tall_reset: Button = tall_graph.call("reset_button") as Button
	_check(tall_last != null and tall_last.global_position.x + tall_last.size.x
			<= tall_graph.global_position.x + tall_graph.size.x + 1.0,
		"the last preset is reachable without clipping at 600x960")
	var tall_scrollbar: HScrollBar = \
		tall_rail.get_h_scroll_bar() if tall_rail != null else null
	_check(tall_last != null and tall_scrollbar != null \
			and tall_scrollbar.visible \
			and tall_last.get_global_rect().end.y \
				<= tall_scrollbar.get_global_rect().position.y + 0.5,
		"the last preset stays clear of the scrollbar at 600x960")
	_check(tall_last != null and tall_reset != null \
			and tall_last.global_position.x + tall_last.size.x <= tall_reset.global_position.x,
		"the reset control never covers the last preset at 600x960")
	tall.queue_free()
	await _frames(1)


func _all_chips_enabled(graph) -> bool:
	for preset_id in graph.preset_ids():
		var chip: Button = graph.preset_chip(str(preset_id))
		if chip == null or chip.disabled or not chip.visible:
			return false
	return true


# -------------------------------------------------------------------------
# Edit target gating
# -------------------------------------------------------------------------

func _test_edit_disabled_targets() -> void:
	print("GRAPH EDITOR STEP: edit target gating")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	var id: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_fps(30)
	doc.set_selection(id)
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
	], "Seed edit keys")
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var saved: Dictionary = doc.save_curve_graph("Target gate", id, "position", 0.0, 1.0)
	var graph_id := str(saved.get("id", ""))
	editor.set_workspace("graph")
	await _frames(2)
	var graph = editor._graph_workspace
	var library = graph.saved_graphs_panel()
	var card = library.card(graph_id)
	if card == null or not card.has_method("edit_button"):
		_check(false, "a saved card exposes a real edit_button")
		main.queue_free()
		return
	var edit_button: Button = card.call("edit_button")
	_check(edit_button != null and edit_button.text == "Edit",
		"the library card says Edit, not Select")
	_check(card.select_button() == edit_button,
		"the existing card select target is the Edit target")
	_check(not edit_button.disabled,
		"Edit is enabled while a real segment resolves")

	doc.set_selection("")
	await _frames(2)
	_check(edit_button.disabled, "Edit is disabled with no selected object")
	_check(edit_button.tooltip_text == NO_OBJECT_REASON,
		"no object states the exact resolver reason")

	var empty_id: String = doc.add_primitive("sphere", Vector3.ZERO)
	doc.set_selection(empty_id)
	editor._timeline.set_channel("position")
	await _frames(2)
	# Adding an object emits scene_changed, so the library rebuilds its cards.
	# Re-resolve the real card instead of holding the freed instance.
	card = library.card(graph_id)
	edit_button = card.call("edit_button") if card != null else null
	_check(edit_button != null and edit_button.disabled,
		"Edit is disabled for an object with no real segments")
	_check(edit_button != null and edit_button.tooltip_text == NO_SEGMENTS_REASON,
		"an empty channel states the exact resolver reason")
	doc.set_selection(id)
	editor._timeline.set_channel("position")
	doc.seek(0.5)
	await _frames(2)
	_check(not edit_button.disabled,
		"Edit returns when a playhead segment resolves again")
	main.queue_free()
	await _frames(1)


# -------------------------------------------------------------------------
# Edit / Update / Save As
# -------------------------------------------------------------------------

func _test_edit_update_save_as() -> void:
	print("GRAPH EDITOR STEP: edit update save as")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	var id: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_fps(30)
	doc.set_selection(id)
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
	], "Seed edit keys")
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var saved: Dictionary = doc.save_curve_graph("Edit me", id, "position", 0.0, 1.0)
	var graph_id := str(saved.get("id", ""))
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.42, 0.0, 0.58, 1.0)
	doc.seek(0.5)
	editor.set_workspace("graph")
	await _frames(2)
	var graph = editor._graph_workspace
	var library = graph.saved_graphs_panel()
	var card = library.card(graph_id)
	if not editor.has_method("edit_saved_graph") \
			or not editor.has_method("update_saved_graph") \
			or not editor.has_method("save_saved_graph_as") \
			or not library.has_method("update_button"):
		_check(false, "the editor exposes the Edit/Update/Save As API")
		main.queue_free()
		return

	var undo_before: int = (doc._undo_stack as Array).size()
	# Start in Scene, exactly like a user who came from the Assign picker.
	editor.set_workspace("scene")
	await _frames(2)
	var scene_card = library.card(graph_id)
	if scene_card == null:
		_check(false, "the saved card survives leaving the Graph workspace")
		main.queue_free()
		return
	scene_card.call("edit_button").pressed.emit()
	await _frames(2)
	_check(editor.workspace() == "graph",
		"Edit from Scene lands in the Graph workspace")
	var selected: Dictionary = editor._timeline.selected_span()
	_check(str(selected.get("object", "")) == id
			and str(selected.get("channel", "")) == "position"
			and absf(float(selected.get("start", -1.0))) < 0.001
			and absf(float(selected.get("end", -1.0)) - 1.0) < 0.001,
		"Edit selects the resolved segment in the Graph Editor")
	var edited: Dictionary = doc.curve_segment_at(id, "position", 0.5)
	_check(absf(float(edited.get("x1", -1.0)) - 0.2) < 0.000001,
		"Edit bakes the saved shape, not a fabricated curve")
	_check((doc._undo_stack as Array).size() == undo_before + 1,
		"Edit is exactly one undo entry")
	_check(editor.editing_graph_id() == graph_id,
		"Edit records the graph id being edited")
	_check(library.editing_graph_id() == graph_id,
		"the panel marks the real card as editing")
	_check(library.title_text() == "Editing Edit me",
		"the panel header shows the editing name")
	_check(library.edit_bar_visible(), "the Update/Save As bar appears while editing")
	var update_button: Button = library.update_button()
	var save_as_button: Button = library.save_as_button()
	_check(update_button != null and update_button.text == "Update" \
			and update_button.custom_minimum_size.y >= 43.5,
		"Update is a real 44 dp action")
	_check(save_as_button != null and save_as_button.text == "Save As" \
			and save_as_button.custom_minimum_size.y >= 43.5,
		"Save As is a real 44 dp action")
	_check(not update_button.disabled, "Update is enabled on the edited span")
	doc.undo()
	_check(absf(float(doc.curve_segment_at(id, "position", 0.5).get("x1", -1.0)) - 0.42) < 0.000001,
		"one undo reverses the Edit apply")
	doc.redo()
	await _frames(1)

	# Update replaces the same record's shape and keeps id/name.
	var new_shape = doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.7, 0.1, 0.9, 0.6)
	_check(bool(new_shape.get("ok", false)), "the fixture re-bakes the edited segment")
	undo_before = (doc._undo_stack as Array).size()
	var updated: Dictionary = editor.update_saved_graph()
	await _frames(2)
	_check(bool(updated.get("ok", false)), "Update accepts the edited cubic segment")
	_check(editor.editing_graph_id() == graph_id, "Update keeps the record id")
	var live: Dictionary = doc.animation_system.graph(graph_id)
	_check(str(live.get("id", "")) == graph_id, "the library keeps the same id")
	_check(str(live.get("name", "")) == "Edit me", "Update preserves the name")
	_check(absf(float(live.get("x1", -1.0)) - 0.7) < 0.000001,
		"Update copies the edited cubic shape into the record")
	_check((doc._undo_stack as Array).size() == undo_before + 1,
		"Update is exactly one undo entry")
	_check(library.card(graph_id) != null,
		"the card survives the library refresh")
	doc.undo()
	_check(absf(float(doc.animation_system.graph(graph_id).get("x1", -1.0)) - 0.2) < 0.000001,
		"undo restores the previous saved shape")
	doc.redo()
	await _frames(1)

	# Moving the selection away disables Update with the exact stale reason.
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 2.0, "value": Vector3(0, 5, 0)},
		{"index": -1, "time": 3.0, "value": Vector3(0, 0, 5)},
	], "Second segment")
	doc.bake_cubic_segment(id, "position", 2.0, 3.0, 0.3, 0.2, 0.7, 0.9)
	editor.select_graph_context(id, "position", doc.segment_span_at(id, "position", 2.5))
	await _frames(2)
	_check(update_button.disabled, "Update disables when the selection moves")
	_check(update_button.tooltip_text == STALE_REASON,
		"the stale span states the exact reason")
	undo_before = (doc._undo_stack as Array).size()
	var stale: Dictionary = editor.update_saved_graph()
	_check(not bool(stale.get("ok", false)) and str(stale.get("reason", "")) == STALE_REASON,
		"a stale Update is refused with the exact reason")
	_check((doc._undo_stack as Array).size() == undo_before,
		"a stale Update writes nothing")

	# Save As keeps the source and creates exactly one new record.
	editor.select_graph_context(id, "position", doc.segment_span_at(id, "position", 0.5))
	await _frames(2)
	_check(not update_button.disabled, "returning to the edited span re-enables Update")
	var library_before: int = doc.animation_system.graphs().size()
	undo_before = (doc._undo_stack as Array).size()
	var copy: Dictionary = editor.save_saved_graph_as("Copy")
	await _frames(2)
	_check(bool(copy.get("ok", false)), "Save As creates a new saved graph")
	var copy_id := str(copy.get("id", ""))
	_check(copy_id != "" and copy_id != graph_id, "Save As creates a fresh id")
	_check(doc.animation_system.graphs().size() == library_before + 1,
		"Save As adds exactly one library record")
	_check(doc.animation_system.graph(graph_id).get("name", "") == "Edit me",
		"Save As leaves the original record intact")
	_check(str(doc.animation_system.graph(copy_id).get("name", "")) == "Copy",
		"Save As stores the requested name")
	_check((doc._undo_stack as Array).size() == undo_before + 1,
		"Save As is exactly one undo entry")
	_check(editor.editing_graph_id() == copy_id,
		"Save As selects the new card as the editing record")
	_check(library.selected_graph_id() == copy_id,
		"the panel selects the new card")
	doc.undo()
	_check(doc.animation_system.graph(copy_id).is_empty(),
		"one undo removes the Save As record")

	# Existing name validation stays the Document's own contract.
	editor.save_saved_graph_as("")
	_check(editor.doc.last_error == EMPTY_NAME_REASON,
		"an empty Save As name uses the exact Document reason")
	editor.save_saved_graph_as("x".repeat(49))
	_check(editor.doc.last_error == LONG_NAME_REASON,
		"a long Save As name uses the exact Document reason")
	main.queue_free()
	await _frames(1)


# -------------------------------------------------------------------------
# Generated family refusal
# -------------------------------------------------------------------------

func _test_generated_family_refusal() -> void:
	print("GRAPH EDITOR STEP: generated family refusal")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	var id: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_fps(30)
	doc.set_selection(id)
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
	], "Seed generated keys")
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var saved: Dictionary = doc.save_curve_graph("Cubic start", id, "position", 0.0, 1.0)
	var graph_id := str(saved.get("id", ""))
	doc.seek(0.5)
	editor.set_workspace("graph")
	await _frames(2)
	var graph = editor._timeline.segment_graph()
	var library = editor._graph_workspace.saved_graphs_panel()
	if not editor.has_method("edit_saved_graph") \
			or not editor.has_method("update_saved_graph") \
			or not editor.has_method("save_saved_graph_as"):
		_check(false, "the editor exposes the generated-family edit path")
		main.queue_free()
		return
	editor.edit_saved_graph(graph_id)
	await _frames(1)
	# Re-apply the same target as Bounce and customize its parameters.
	doc.bake_curve_family_segment(id, "position", 0.0, 1.0, "bounce_out", {"bounces": 6.0, "bounciness": 0.6})
	await _frames(1)
	var family: Dictionary = doc.curve_segments()[0]
	_check(str(family.get("family", "")) == "preset",
		"the fixture is a real editable preset family")
	_check(graph.preset_bar_visible(), "the preset parameter bar is visible for Bounce")
	var updated: Dictionary = editor.update_saved_graph()
	_check(bool(updated.get("ok", false)),
		"Update saves an edited preset graph with its parameters")
	var copied: Dictionary = editor.save_saved_graph_as("Bounce custom")
	_check(bool(copied.get("ok", false)),
		"Save As creates a copy of an edited preset graph")
	var copied_record: Dictionary = doc.animation_system.graph(str(copied.get("id", "")))
	_check(str(copied_record.get("family", "")) == "preset"
			and absf(float((copied_record.get("params", {}) as Dictionary).get("bounces", 0.0)) - 6.0) < 0.01,
		"the saved preset copy preserves its customized parameters")

	# Engine-baked records (not parametric presets) still refuse Update/Save As.
	doc.bake_engine_ease(id, "position", 0)
	await _frames(1)
	var library_before: int = doc.animation_system.graphs().size()
	var record_before: Dictionary = doc.animation_system.graph(graph_id)
	var undo_before: int = (doc._undo_stack as Array).size()
	var baked_upd: Dictionary = editor.update_saved_graph()
	_check(not bool(baked_upd.get("ok", false)) and str(baked_upd.get("reason", "")) == BAKED_SAVE_REASON,
		"Update refuses an engine-baked segment with the baked-save reason")
	var baked_copy: Dictionary = editor.save_saved_graph_as("Generated copy")
	_check(not bool(baked_copy.get("ok", false)) and str(baked_copy.get("reason", "")) == BAKED_SAVE_REASON,
		"Save As refuses an engine-baked segment with the baked-save reason")
	_check(doc.animation_system.graphs().size() == library_before,
		"a baked refusal creates no record")
	_check(doc.animation_system.graph(graph_id) == record_before,
		"a baked refusal changes no saved record")
	_check((doc._undo_stack as Array).size() == undo_before,
		"a baked refusal writes no history")
	graph.set_tab("value")
	graph.set_component("x")
	_check(graph.key_points().size() > 2,
		"the refused engine-baked segment still shows its baked keys")
	_check(graph.value_editable(),
		"the refused engine-baked segment still allows Value key editing")
	# Editing an interior key invalidates the engine-baked record rather than
	# silently rebuilding over the user's change.
	var keys: Array = doc.get_channel_keys(id, "position")
	var interior_point: Vector2 = graph.time_to_point(float(keys[5]["time"]))
	graph.call("_press", interior_point)
	graph.call("_release", interior_point + Vector2(0, -30))
	_check(doc.curve_segments().is_empty(),
		"an engine-baked key edit invalidates instead of silently rebaking")
	main.queue_free()
	await _frames(1)


# -------------------------------------------------------------------------
# Document / AnimationSystem replace API
# -------------------------------------------------------------------------

func _test_document_replace_api() -> void:
	print("GRAPH EDITOR STEP: replace API")
	var doc := _new_doc("Replace API")
	var id := _seed_cubic(doc)
	var saved: Dictionary = doc.save_curve_graph("Replace me", id, "position", 0.0, 1.0)
	var graph_id := str(saved.get("id", ""))
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.7, 0.1, 0.9, 0.6)
	if not doc.has_method("update_curve_graph") \
			or not doc.animation_system.has_method("replace_graph"):
		_check(false, "Document and AnimationSystem expose the replace API")
		doc.queue_free()
		return
	var depth: int = (doc._undo_stack as Array).size()
	var updated: Dictionary = doc.update_curve_graph(graph_id, id, "position", 0.0, 1.0)
	_check(bool(updated.get("ok", false)), "update_curve_graph replaces the target span shape")
	var live: Dictionary = doc.animation_system.graph(graph_id)
	_check(str(live.get("id", "")) == graph_id and str(live.get("name", "")) == "Replace me",
		"the replace API preserves the id and name")
	_check(absf(float(live.get("x1", -1.0)) - 0.7) < 0.000001
			and str(live.get("family", "")) == "cubic",
		"the replace API copies the real family and handles")
	_check((doc._undo_stack as Array).size() == depth + 1,
		"update_curve_graph is one undo entry")
	doc.undo()
	_check(absf(float(doc.animation_system.graph(graph_id).get("x1", -1.0)) - 0.2) < 0.000001,
		"one undo restores the record shape")
	doc.redo()

	var baked_id: String = doc.add_primitive("sphere", Vector3.ZERO)
	doc.apply_key_edits(baked_id, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(4, 0, 0)},
	], "Seed baked keys")
	doc.bake_engine_ease(baked_id, "position", 0)
	depth = (doc._undo_stack as Array).size()
	var library_before: int = doc.animation_system.graphs().size()
	var refused: Dictionary = doc.update_curve_graph(graph_id, baked_id, "position", 0.0, 1.0)
	_check(not bool(refused.get("ok", false)) and str(refused.get("reason", "")) == BAKED_SAVE_REASON,
		"the replace API refuses a baked target with the exact reason")
	_check((doc._undo_stack as Array).size() == depth,
		"a refused replace writes no history")
	_check(doc.animation_system.graphs().size() == library_before,
		"a refused replace leaves the library unchanged")
	doc.queue_free()
	await _frames(1)


# -------------------------------------------------------------------------
# Save / reload
# -------------------------------------------------------------------------

func _test_save_reload() -> void:
	print("GRAPH EDITOR STEP: save reload")
	var doc := _new_doc("Graph round trip")
	var id := _seed_cubic(doc)
	var saved: Dictionary = doc.save_curve_graph("Round trip", id, "position", 0.0, 1.0)
	var graph_id := str(saved.get("id", ""))
	doc.bake_cubic_segment(id, "position", 0.0, 1.0, 0.65, 0.05, 0.85, 0.5)
	if not doc.has_method("update_curve_graph"):
		_check(false, "the round-trip fixture has the replace API")
		doc.queue_free()
		return
	doc.update_curve_graph(graph_id, id, "position", 0.0, 1.0)
	Prefs.set_value("ui.graph.canvas_height", 180.0)
	var data: Dictionary = doc.to_data()
	var loaded = DocumentScript.new()
	add_child(loaded)
	_check(loaded.load_project(data), "the updated library reloads")
	var live: Dictionary = loaded.animation_system.graph(graph_id)
	_check(str(live.get("id", "")) == graph_id and str(live.get("name", "")) == "Round trip",
		"reload keeps the updated record id and name")
	_check(absf(float(live.get("x1", -1.0)) - 0.65) < 0.000001,
		"reload keeps the updated curve shape")
	_check(is_equal_approx(float(Prefs.get_value("ui.graph.canvas_height", 0.0)), 180.0),
		"the canvas height preference survives the project save")
	loaded.queue_free()
	doc.queue_free()
	await _frames(1)
