extends Control
## Wave 3 timeline suite: curve families, atomic key edits, the channel signal
## and the Animate workspace pane. The suite proves maths and document state; it
## never fabricates a rendered pixel.

const DocumentScript = preload("res://src/core/document.gd")
const SpeedCurveScript = preload("res://src/core/speed_curve.gd")
const TimelineScript = preload("res://src/ui/timeline.gd")

var _failures: Array[String] = []
var _checks := 0
var _tmp_dir := ""


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(message)
		printerr("TIMELINE FAIL: " + message)
	else:
		print("TIMELINE OK: " + message)


func _ready() -> void:
	Prefs.set_value("ui.timeline.channel", "position")
	_tmp_dir = ProjectSettings.globalize_path("user://timeline_workspace_tests")
	_rmrf(_tmp_dir)
	DirAccess.make_dir_recursive_absolute(_tmp_dir)
	await get_tree().process_frame
	await _test_speed_curves()
	await _test_apply_key_edits()
	await _test_bake_curve_segment()
	await _test_timeline_channel_signal()
	await _test_timeline_strip_mode()
	await _test_timeline_workspace()
	_finish()


func _finish() -> void:
	_rmrf(_tmp_dir)
	# Leave the shared Graph strip at its collapsed default after the expansion
	# assertions; the next process should not inherit a 132 dp strip.
	Prefs.clear_value("ui.graph_strip_expanded")
	if _failures.is_empty():
		print("SUITE RESULT: PASS (%d checks)" % _checks)
	else:
		printerr("SUITE RESULT: FAIL (%d failures of %d checks)" % [_failures.size(), _checks])
	get_tree().quit(0 if _failures.is_empty() else 1)


func _rmrf(path: String) -> void:
	if path == "" or not DirAccess.dir_exists_absolute(path):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for name in dir.get_files():
		dir.remove(name)
	for name in dir.get_directories():
		_rmrf(path.path_join(name))
	DirAccess.remove_absolute(path)


func _new_doc() -> Node3D:
	var doc = DocumentScript.new()
	add_child(doc)
	doc.new_project("Timeline Test", "blank")
	doc.project_dir = _tmp_dir
	return doc


func _keys(doc: Node3D, channel: String) -> Array:
	return doc.get_channel_keys(doc.selected_id, channel)


func _approx(a: float, b: float, epsilon: float = 0.0001) -> bool:
	return absf(a - b) <= epsilon


func _vec_close(a: Vector3, b: Vector3, epsilon: float = 0.0001) -> bool:
	return a.distance_to(b) <= epsilon


# -------------------------------------------------------------------------
# Task 10 — curve math and atomic key edits
# -------------------------------------------------------------------------

func _test_speed_curves() -> void:
	var expected := [
		"bounce_out", "bounce_in", "bounce_in_out",
		"elastic_out", "elastic_in", "elastic_in_out",
		"back_out", "back_in", "back_in_out", "spring",
		"sine_in", "sine_out", "sine_in_out",
		"expo_in", "expo_out", "expo_in_out",
	]
	var ids := SpeedCurveScript.family_ids()
	_check(ids.size() == 16, "SpeedCurve exposes exactly 16 families")
	for id in expected:
		_check(ids.has(id), "SpeedCurve contains the %s family" % id)
	for id in ids:
		_check(_approx(SpeedCurveScript.evaluate(id, 0.0), 0.0),
			"%s starts at 0" % id)
		_check(_approx(SpeedCurveScript.evaluate(id, 1.0), 1.0),
			"%s ends at 1" % id)
		var finite := true
		var low := 0.0
		var high := 0.0
		for step in range(21):
			var t := float(step) * 0.05
			var value: float = SpeedCurveScript.evaluate(id, t)
			if is_nan(value) or is_inf(value):
				finite = false
			low = minf(low, value)
			high = maxf(high, value)
		_check(finite, "%s stays finite across the curve" % id)
		if id.begins_with("bounce"):
			_check(low >= -0.001 and high <= 1.001,
				"%s stays inside the standard bounce bounds" % id)
		if id == "elastic_out" or id == "back_out":
			_check(high > 1.001 or low < -0.001,
				"%s produces real overshoot" % id)
	_check(SpeedCurveScript.family_label("bounce_out") == "Bounce",
		"family_label names the Bounce family")
	_check(SpeedCurveScript.family_label("sine_in_out") == "Sine",
		"family_label names the Sine family")
	_check(SpeedCurveScript.family_label("expo_out") == "Expo",
		"family_label names the Expo family")
	_check(_approx(SpeedCurveScript.evaluate("nope", 0.5), 0.0),
		"an unknown family evaluates to 0")


func _test_apply_key_edits() -> void:
	var doc := _new_doc()
	var channel := "position"
	# Insert three keys in one call.
	var insert: Dictionary = doc.apply_key_edits(doc.selected_id, channel, [
		{"index": -1, "time": 0.0, "value": Vector3(0, 0, 0)},
		{"index": -1, "time": 1.0, "value": Vector3(1, 0, 0)},
		{"index": -1, "time": 2.0, "value": Vector3(2, 0, 0)},
	], "Insert keys")
	_check(bool(insert["ok"]), "apply_key_edits inserts keys")
	_check(_keys(doc, channel).size() == 3, "three keys land on the track")
	_check(int(insert["indices"][0]) == 0 and int(insert["indices"][2]) == 2,
		"insert indices point at the sorted keys")

	# Retime one key and change one value in the same call.
	var edited: Dictionary = doc.apply_key_edits(doc.selected_id, channel, [
		{"index": 1, "time": 1.5},
		{"index": 0, "value": Vector3(0, 1, 0)},
	])
	_check(bool(edited["ok"]), "apply_key_edits retimes and edits values")
	var keys := _keys(doc, channel)
	_check(_approx(float(keys[1]["time"]), 1.5), "the retimed key moves to 1.5 s")
	_check(_vec_close(keys[0]["value"], Vector3(0, 1, 0)), "the first value changes")

	# A multi-key move still sorts deterministically.
	var moved: Dictionary = doc.apply_key_edits(doc.selected_id, channel, [
		{"index": 0, "time": 2.5},
		{"index": 1, "time": 0.25},
		{"index": 2, "time": 3.0},
	])
	keys = _keys(doc, channel)
	_check(bool(moved["ok"]), "apply_key_edits applies a multi-key move")
	_check(_approx(float(keys[0]["time"]), 0.25) and _approx(float(keys[1]["time"]), 2.5) and _approx(float(keys[2]["time"]), 3.0),
		"a multi-key move lands sorted by time")
	_check(int(moved["indices"][0]) == 1, "the moved key index points at its new slot")

	# Four edits in one call are one undo entry.
	var before := _keys(doc, channel).duplicate(true)
	var stack_before: int = doc._undo_stack.size()
	var batch: Dictionary = doc.apply_key_edits(doc.selected_id, channel, [
		{"index": 0, "time": 0.4},
		{"index": 1, "time": 2.2},
		{"index": 2, "value": Vector3(4, 0, 0)},
		{"index": -1, "time": 3.5, "value": Vector3(5, 0, 0)},
	], "Four edits")
	_check(bool(batch["ok"]), "a four-edit batch succeeds")
	_check(doc._undo_stack.size() == stack_before + 1, "four edits open exactly one undo entry")
	doc.undo()
	keys = _keys(doc, channel)
	_check(keys.size() == before.size(), "undo restores the original key count")
	var restored := true
	for i in range(mini(keys.size(), before.size())):
		if not _approx(float(keys[i]["time"]), float(before[i]["time"])):
			restored = false
	_check(restored, "undo restores the original key times")

	# Deleting and out-of-range guards.
	var count_before := _keys(doc, channel).size()
	var deleted: Dictionary = doc.apply_key_edits(doc.selected_id, channel, [
		{"index": 1, "delete": true},
	])
	_check(bool(deleted["ok"]) and _keys(doc, channel).size() == count_before - 1,
		"apply_key_edits deletes one key")
	var snapshot := _keys(doc, channel).duplicate(true)
	var refused: Dictionary = doc.apply_key_edits(doc.selected_id, channel, [
		{"index": 99, "time": 1.0},
	])
	_check(not bool(refused["ok"]), "an out-of-range index is refused")
	_check(_keys(doc, channel).size() == snapshot.size(), "a refused batch writes nothing")
	_check(not doc.has_open_edit(), "a refused batch opens no undo entry")

	# Interpolation survives a rebuild.
	doc.interpolation = "cubic"
	var cubic_key: Dictionary = doc.apply_key_edits(doc.selected_id, "scale", [
		{"index": -1, "time": 0.0, "value": Vector3.ONE},
		{"index": -1, "time": 1.0, "value": Vector3(2, 2, 2)},
	])
	var track: int = doc.get_track(doc.selected_id, "scale")
	_check(bool(cubic_key["ok"]) and track >= 0, "a new scale track is created")
	_check(doc.animation.track_get_interpolation_type(track) == Animation.INTERPOLATION_CUBIC,
		"apply_key_edits preserves the track interpolation type")


func _test_bake_curve_segment() -> void:
	var doc := _new_doc()
	doc.fps = 24
	var channel := "position"
	doc.apply_key_edits(doc.selected_id, channel, [
		{"index": -1, "time": 0.0, "value": Vector3(0, 0, 0)},
		{"index": -1, "time": 2.0, "value": Vector3(10, 0, 0)},
	])
	var original := _keys(doc, channel).duplicate(true)
	var stack_before: int = doc._undo_stack.size()
	var bake: Dictionary = doc.bake_curve_segment(doc.selected_id, channel, 0, "bounce_out")
	_check(bool(bake["ok"]), "bake_curve_segment applies a preset segment")
	_check(int(bake["inserted"]) == 0,
		"applying a curve preset inserts 0 interior keys")
	var baked := _keys(doc, channel)
	_check(baked.size() == original.size(),
		"applying a curve preset keeps only the 2 endpoint keys")
	_check(_vec_close(baked[0]["value"], Vector3(0, 0, 0)) and _vec_close(baked[1]["value"], Vector3(10, 0, 0)),
		"the segment endpoints keep their values")
	var mid_sample: Vector3 = doc.sample_channel(doc.selected_id, channel, 0.5)
	_check(mid_sample.x > 0.1 and mid_sample.x < 10.0,
		"sample_channel evaluates the bounce curve between the 2 endpoints")
	_check(doc._undo_stack.size() == stack_before + 1, "the apply is exactly one undo entry")
	doc.undo()
	_check(_keys(doc, channel).size() == original.size(), "undo restores the original key count")
	_check(_vec_close(_keys(doc, channel)[1]["value"], Vector3(10, 0, 0)),
		"undo restores the original endpoint value")

	# Rotation curves produce real normalized quaternions when sampled.
	var rot_doc := _new_doc()
	rot_doc.fps = 24
	rot_doc.apply_key_edits(rot_doc.selected_id, "rotation", [
		{"index": -1, "time": 0.0, "value": Quaternion.IDENTITY},
		{"index": -1, "time": 1.0, "value": Quaternion(Vector3.UP, deg_to_rad(90.0))},
	])
	var rot_bake: Dictionary = rot_doc.bake_curve_segment(rot_doc.selected_id, "rotation", 0, "elastic_out")
	_check(bool(rot_bake["ok"]), "a rotation segment accepts a preset curve")
	_check(_keys(rot_doc, "rotation").size() == 2, "a rotation curve keeps 2 endpoint keys")
	var q_sample: Quaternion = rot_doc.sample_channel(rot_doc.selected_id, "rotation", 0.35)
	_check(_approx(q_sample.length(), 1.0, 0.001), "rotation curve sampling keeps quaternions normalized")

	# A segment shorter than three frames is refused: there is no honest
	# interior sample to bake and writing one would fake a curve.
	var short_doc := _new_doc()
	short_doc.fps = 24
	short_doc.apply_key_edits(short_doc.selected_id, "scale", [
		{"index": -1, "time": 0.0, "value": Vector3.ONE},
		{"index": -1, "time": 0.05, "value": Vector3(2, 2, 2)},
	])
	var short_bake: Dictionary = short_doc.bake_curve_segment(short_doc.selected_id, "scale", 0, "sine_out")
	_check(not bool(short_bake["ok"]), "a sub-three-frame segment refuses to bake")
	_check(int(short_bake["inserted"]) == 0 and _keys(short_doc, "scale").size() == 2,
		"a refused short bake writes no keys")
	_check(str(short_bake["message"]) == "Segment too short to bake (3 frames minimum)",
		"the short-segment message is exact")
	_check(short_doc.curve_segments().is_empty(), "a refused short bake writes no metadata")


# -------------------------------------------------------------------------
# Task 12 — the channel signal
# -------------------------------------------------------------------------

func _test_timeline_channel_signal() -> void:
	var doc := _new_doc()
	var timeline = TimelineScript.new()
	add_child(timeline)
	await get_tree().process_frame
	timeline.setup(doc)
	timeline.set_available_width(600.0)
	timeline.size = Vector2(600.0, 260.0)
	await get_tree().process_frame

	var emitted: Array = []
	var on_channel: Callable = func(channel: String) -> void:
		emitted.append(channel)
	timeline.channel_selected.connect(on_channel)

	timeline.set_channel("scale")
	_check(timeline.channel() == "scale",
		"Timeline.channel reports the active channel")
	_check(emitted.size() == 1 and str(emitted[0]) == "scale",
		"Timeline.set_channel emits channel_selected")

	# A tap anywhere on the 44 dp channel row switches the channel too.
	timeline._geometry(timeline._sheet)
	var row_y: float = timeline._ruler_h + timeline._row_h * 1.5
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = Vector2(20.0, row_y)
	timeline._sheet_input(press, timeline._sheet)
	_check(emitted.size() == 2 and str(emitted[1]) == "rotation",
		"a dope channel-row tap emits channel_selected")

	var press_grid := InputEventMouseButton.new()
	press_grid.button_index = MOUSE_BUTTON_LEFT
	press_grid.pressed = true
	press_grid.position = Vector2(timeline._label_width + 30.0, timeline._ruler_h + timeline._row_h * 2.5)
	timeline._sheet_input(press_grid, timeline._sheet)
	_check(emitted.size() == 3 and str(emitted[2]) == "scale",
		"the full row, not just the label column, selects the channel")

	timeline.channel_selected.disconnect(on_channel)
	timeline.queue_free()
	doc.queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# -------------------------------------------------------------------------
# Task 13 (W1) — the Animate workspace owns the real Timeline pane
# -------------------------------------------------------------------------

func _test_timeline_workspace() -> void:
	# The strip test above leaves the visible-channel pref on scale; isolate this
	# workspace scenario so the default-channel contract is real.
	Prefs.set_value("ui.timeline.channel", "position")
	var original_window := get_window().size
	var packed: PackedScene = load("res://src/app/main.tscn")
	var main: Control = packed.instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	get_window().size = Vector2i(915, 412)
	for _i in 3:
		await get_tree().process_frame
	main.refresh_layout_scale()
	await get_tree().process_frame
	Prefs.set_value("editor.workspace", "scene")
	main._on_new_project_requested("Timeline workspace suite", "study")
	for _i in 5:
		await get_tree().process_frame
	var editor = main._editor
	_check(editor != null, "the editor opens for the Scene timeline suite")
	if editor == null:
		main.queue_free()
		get_window().size = original_window
		await get_tree().process_frame
		return
	editor._overlay.clear_toast()

	var doc = editor.doc
	var object_id: String = doc.selected_id
	if object_id == "":
		object_id = doc.add_primitive("cube")
	doc.set_selection(object_id)
	_check(object_id != "", "the Scene timeline suite has a selected object")
	doc.apply_key_edits(object_id, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(1, 0, 0)},
		{"index": -1, "time": 2.0, "value": Vector3(2, 0, 0)},
	], "Seed shallow timeline keys")

	editor.set_workspace("scene")
	editor._set_timeline_expanded(true)
	await get_tree().process_frame
	await get_tree().process_frame
	var timeline = editor._timeline
	var expected_band := clampf(editor._scene_workspace.size.y * 0.30, 120.0, 180.0)
	_check(absf(editor._scene_workspace.timeline_mount().size.y
		- expected_band) <= 1.0,
		"the expanded Scene band is the shallow 30% clamp")
	_check(timeline.visible_channel_count() == 1,
		"Scene shows exactly one channel row")
	_check(timeline.visible_channel() == "position",
		"Position is the default visible channel")
	_check(not timeline.graph_header_visible(),
		"the Cube · Position / Ease/Value/Speed/Key header is gone in Scene")
	_check(absf(timeline.size.y - expected_band) <= 1.0,
		"the expanded timeline stays shallow")
	_check(not editor._transport_bar.visible,
		"the shell transport bar hides while the timeline is expanded")
	_check(timeline.transport_row_visible(),
		"the timeline's own transport row is the only transport")
	_check(timeline.skip_button() != null and timeline.assign_button() != null,
		"the one transport keeps skip and Assign graph")
	var transport_actions: Array[String] = []
	for node in timeline.transport_panel().find_children(
			"*", "BaseButton", true, false):
		transport_actions.append(str(node.get_meta("action_id", "")))
	_check(not ("fps" in transport_actions)
		and not ("trash-2" in transport_actions),
		"FPS and delete moved out of the timeline transport")
	_check(not ("repeat" in transport_actions)
		and not ("magnet" in transport_actions),
		"loop and snap moved to the top strip")
	var visible_transport_buttons := 0
	for node in timeline.transport_panel().find_children(
			"*", "BaseButton", true, false):
		var button := node as BaseButton
		if button == null or not button.is_visible_in_tree():
			continue
		visible_transport_buttons += 1
		_check(button.custom_minimum_size.x >= 43.5
			and button.custom_minimum_size.y >= 43.5,
			"the one Scene transport keeps a 44 dp target: %s" % str(button.name))
	_check(visible_transport_buttons >= 5,
		"the one Scene transport exposes its core controls")

	# The shallow band is a dope-only surface: no pane header, graph header,
	# segment label or Dope/Graph tabs may appear at any width.
	_check(not timeline.pane_header().visible, "the Scene pane header is hidden")
	_check(not timeline.graph_header().visible, "the Scene graph header is hidden")
	_check(not timeline._segment_label.visible,
		"the Scene segment label is hidden")
	_check(not timeline._dope_tab.visible and not timeline._graph_tab.visible,
		"the Scene Dope/Graph tabs are hidden")
	var header_text_visible := false
	for label in timeline.find_children("*", "Label", true, false):
		var text := str(label.text)
		if not label.is_visible_in_tree():
			continue
		if text.contains(" · ") or text.contains("Ease") \
				or text.contains("Value") or text.contains("Speed"):
			header_text_visible = true
	_check(not header_text_visible,
		"no Cube · Position or Ease/Value/Speed label is visible in Scene")
	timeline.set_available_width(360.0)
	timeline.size = Vector2(360.0, expected_band)
	timeline._refresh_layout()
	_check(not timeline.pane_header().visible
		and not timeline.graph_header().visible
		and not timeline._segment_label.visible,
		"the headers stay hidden at a 360 dp Scene width")
	timeline.set_available_width(915.0)
	timeline.size = Vector2(915.0, expected_band)
	timeline._refresh_layout()

	# The single row fills the real sheet body: no 20 dp floor, 34 dp cap or
	# 60 dp minimum.
	timeline._geometry(timeline._sheet)
	_check(timeline._ruler_h <= 32.0, "the dope-only ruler stays at most 32 dp")
	var row_span: Dictionary = timeline.span_at_row(Vector2(
		timeline._grid_left + 20.0, timeline._ruler_h + timeline._row_h * 0.5))
	_check(not row_span.is_empty()
		and str(row_span.get("channel", "")) == timeline.visible_channel(),
		"span_at_row resolves only the visible channel row")
	var outside_span: Dictionary = timeline.span_at_row(Vector2(
		timeline._grid_left + 20.0, timeline._ruler_h + timeline._row_h * 1.5))
	_check(outside_span.is_empty(),
		"there is no second channel row in Scene")
	var key_hits_on_visible := true
	for hit in timeline._key_hits:
		if str(hit.get("channel", "")) != timeline.visible_channel():
			key_hits_on_visible = false
	_check(key_hits_on_visible, "key hit rects use the visible channel")

	# Channel choice now lives in the transport's P/R/S option box, not as
	# three duplicated buttons in the Scene top strip.
	_check(editor._context_bar.action_button("channel_position") == null
		and editor._context_bar.action_button("channel_rotation") == null
		and editor._context_bar.action_button("channel_scale") == null,
		"the Scene top strip no longer duplicates channel choice")
	var channel_option: OptionButton = timeline.channel_option()
	_check(channel_option != null and channel_option is OptionButton,
		"the transport exposes the channel switcher")
	channel_option.select(1)
	channel_option.item_selected.emit(1)
	await get_tree().process_frame
	_check(timeline.visible_channel() == "rotation",
		"the channel switches quickly")
	_check(Prefs.get_value("ui.timeline.channel") == "rotation",
		"the channel choice persists")
	channel_option.select(0)
	channel_option.item_selected.emit(0)
	await get_tree().process_frame
	_check(timeline.visible_channel() == "position",
		"the channel switcher restores the previous channel")
	timeline.set_dope_only(true)
	_check(timeline._sheet.custom_minimum_size.y == 0.0,
		"dope-only zeroes the sheet minimum")
	timeline.set_strip_mode(true)
	timeline.set_strip_mode(false)
	_check(timeline._sheet.custom_minimum_size.y == 0.0,
		"leaving strip mode while dope-only keeps the sheet minimum at zero")
	timeline.set_dope_only(false)
	_check(absf(timeline._sheet.custom_minimum_size.y - 96.0) <= 0.01,
		"leaving dope-only restores the 96 dp sheet minimum")
	timeline.set_dope_only(true)
	timeline.set_mode("graph")
	_check(timeline.mode() == "dope" and not timeline.graph_header_visible(),
		"dope-only Scene refuses graph mode and keeps its header hidden")

	# The Scene top strip keeps the document-level controls and drops the six
	# actions the timeline transport now owns.
	var rail: Control = editor.call("tool_rail")
	var strip: Control = editor.call("contextual_strip")
	var strip_ids := ["loop", "fit", "clip", "fps", "duration"]
	for id in strip_ids:
		var action: Button = strip.call("action_button", id) if strip != null else null
		_check(action != null, "the expanded Scene ContextualStrip exposes %s" % id)
		if id == "loop" or id == "fit":
			_check(action != null and action.text.is_empty(),
				"%s is icon-only" % id)
	var snap_btn: Button = rail.call("action_button", "snap") if rail != null else null
	_check(snap_btn != null and snap_btn.text.is_empty(), "ToolRail exposes icon-only snap")
	var transport_only := ["channel_position", "channel_rotation", "channel_scale",
		"delete_key", "prev_segment", "next_segment"]
	for id in transport_only:
		_check(editor._context_bar.action_button(id) == null
				and (strip == null or strip.call("action_button", id) == null),
			"the Scene tool strip leaves %s to the timeline transport" % id)
	timeline.set_visible_channel("position")
	timeline.set_time_view(0.0, 0.25)
	strip.call("action_button", "fit").pressed.emit()
	_check(absf(timeline.viewport_end() - doc.duration) < 0.01,
		"the contextual fit restores the whole clip view")

	timeline.select_span_at_time(0.5)
	await get_tree().process_frame
	var next_action: Button = timeline.next_segment_button()
	var prev_action: Button = timeline.prev_segment_button()
	_check(next_action != null and not next_action.disabled,
		"the transport next segment enables on a real span")
	next_action.pressed.emit()
	await get_tree().process_frame
	_check(absf(float(timeline.selected_span().get("start", -1.0)) - 1.0) <= 0.001,
		"the transport next segment steps to the next interval")
	prev_action.pressed.emit()
	await get_tree().process_frame
	_check(absf(float(timeline.selected_span().get("start", -1.0))) <= 0.001,
		"the transport previous segment steps back")

	var clip_action: Button = strip.call("action_button", "clip")
	clip_action.pressed.emit()
	await get_tree().process_frame
	var clip_menu: PopupMenu = _popup_child(clip_action)
	_check(clip_menu != null and clip_menu.item_count > 0,
		"the contextual clip action opens the clip/layer menu")
	if clip_menu != null:
		clip_menu.queue_free()

	var fps_action: Button = strip.call("action_button", "fps")
	fps_action.pressed.emit()
	await get_tree().process_frame
	var fps_menu: PopupMenu = _popup_child(fps_action)
	_check(fps_menu != null and fps_menu.item_count == 4,
		"the contextual FPS action opens the rate menu")
	if fps_menu != null:
		fps_menu.id_pressed.emit(30)
		await get_tree().process_frame
	_check(doc.fps == 30 and timeline.fps_text() == "30 fps",
		"the contextual FPS action updates the real document rate")
	_check(fps_action.text == "30 fps",
		"the FPS action shows the live rate text")

	var loop_action: Button = strip.call("action_button", "loop")
	var snap_action: Button = rail.call("action_button", "snap")
	var loop_before: bool = doc.loop
	var snap_before: bool = doc.snap
	loop_action.pressed.emit()
	await get_tree().process_frame
	_check(doc.loop != loop_before and loop_action.button_pressed == doc.loop,
		"the top-strip loop toggles and marks the document state")
	snap_action.pressed.emit()
	await get_tree().process_frame
	_check(doc.snap != snap_before and snap_action.button_pressed == doc.snap,
		"the top-strip snap toggles and marks the document state")
	loop_action.pressed.emit()
	snap_action.pressed.emit()
	await get_tree().process_frame
	_check(doc.loop == loop_before and doc.snap == snap_before,
		"the loop and snap toggles restore the document")

	timeline.select_span_at_time(0.5)
	await get_tree().process_frame
	var delete_action: Button = timeline.delete_key_button()
	_check(timeline.can_delete_key() and not delete_action.disabled,
		"delete enables only for a selected key")
	var keys_before: int = doc.get_channel_keys(object_id, "position").size()
	delete_action.pressed.emit()
	await get_tree().process_frame
	_check(doc.get_channel_keys(object_id, "position").size() == keys_before - 1,
		"the transport delete removes the selected key")
	_check(not timeline.can_delete_key(),
		"delete disables again after the key is gone")

	# Delete must follow the sheet's real selection, not the span event that is
	# emitted before a key tap overrides the index (or an empty tap clears it).
	doc.apply_key_edits(object_id, "rotation", [
		{"index": -1, "time": 0.5, "value": Quaternion.IDENTITY},
	], "Seed one rotation key")
	timeline.set_visible_channel("rotation")
	await get_tree().process_frame
	await get_tree().process_frame
	timeline._geometry(timeline._sheet)
	var rotation_hit: Dictionary = {}
	for hit in timeline._key_hits:
		if str(hit.get("channel", "")) == "rotation":
			rotation_hit = hit
			break
	_check(not rotation_hit.is_empty(), "the one rotation key has a real hit rect")
	if not rotation_hit.is_empty():
		var rotation_delete: Button = timeline.delete_key_button()
		_check(rotation_delete != null and rotation_delete.disabled,
			"delete starts disabled before the lone-key tap")
		timeline._press_sheet(rotation_hit["pos"] as Vector2, timeline._sheet)
		timeline._release_sheet(Vector2.ZERO)
		await get_tree().process_frame
		_check(timeline.can_delete_key() and not rotation_delete.disabled,
			"tapping a lone key enables delete without a manual sync")
		var empty_pos := Vector2(
			timeline._time_to_x(2.0, timeline._sheet),
			timeline._ruler_h + timeline._row_h * 0.5)
		timeline._press_sheet(empty_pos, timeline._sheet)
		await get_tree().process_frame
		_check(not timeline.can_delete_key() and rotation_delete.disabled,
			"tapping empty dope area disables delete without a manual sync")
	timeline.set_visible_channel("position")
	await get_tree().process_frame

	# Duration expands a collapsed band before it opens its real row.
	editor._set_timeline_expanded(false)
	await get_tree().process_frame
	editor._on_context_action("duration")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(editor._timeline_expanded, "the duration action expands the band")
	_check(timeline.duration_row_visible(), "the duration action opens its row")
	_check(timeline.duration_text().contains("s"),
		"the duration action names the clip length in seconds")
	_check(strip.call("action_button", "duration").text
		== timeline.duration_text(),
		"the duration action shows the live clip text")
	timeline.close_duration_row()
	await get_tree().process_frame

	editor._set_timeline_expanded(false)
	await get_tree().process_frame
	_check(editor._transport_bar.visible
		and editor._transport_bar.size.y <= 44.5,
		"collapsing returns the one 44 dp shell transport row")
	_check(not timeline.visible, "the Timeline node is hidden when collapsed")
	_check(not timeline.transport_row_visible(),
		"the hidden Scene Timeline contributes no transport row")

	# The pref restores on a fresh boot and rejects an invalid value.
	Prefs.set_value("ui.timeline.channel", "rotation")
	var fresh_doc := _new_doc()
	var fresh_timeline = TimelineScript.new()
	add_child(fresh_timeline)
	await get_tree().process_frame
	fresh_timeline.setup(fresh_doc)
	await get_tree().process_frame
	_check(fresh_timeline.visible_channel() == "rotation",
		"the visible channel restores from the pref on a fresh Timeline")
	fresh_timeline.queue_free()
	fresh_doc.queue_free()
	await get_tree().process_frame
	Prefs.set_value("ui.timeline.channel", "nope")
	_check(Prefs.get_value("ui.timeline.channel") == "position",
		"an invalid visible channel coerces to position")
	Prefs.set_value("ui.timeline.channel", "position")

	# Clean up.
	if doc.is_playing:
		doc.pause()
	var project_id: String = doc.project_id
	editor._leave(false)
	await get_tree().process_frame
	await get_tree().process_frame
	if project_id != "":
		Store.delete_project(project_id)
	main.queue_free()
	await get_tree().process_frame
	get_window().size = original_window
	for _i in 3:
		await get_tree().process_frame


func _popup_child(anchor: Control) -> PopupMenu:
	if anchor == null:
		return null
	for child in anchor.get_children():
		if child is PopupMenu:
			return child
	return null


# -------------------------------------------------------------------------
# Task 7 — the Graph strip and the reparenting hooks
# -------------------------------------------------------------------------

func _test_timeline_strip_mode() -> void:
	var doc := _new_doc()
	doc.set_fps(30)
	doc.set_duration(4.0)
	doc.apply_key_edits(doc.selected_id, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(1, 0, 0)},
		{"index": -1, "time": 2.0, "value": Vector3(2, 0, 0)},
	], "Seed strip keys")
	doc.apply_key_edits(doc.selected_id, "scale", [
		{"index": -1, "time": 0.0, "value": Vector3.ONE},
		{"index": -1, "time": 1.0, "value": Vector3(2, 2, 2)},
	], "Seed strip scale keys")

	Prefs.set_value("ui.graph_strip_expanded", false)
	var timeline = TimelineScript.new()
	add_child(timeline)
	await get_tree().process_frame
	timeline.setup(doc)
	timeline.size = Vector2(600.0, 240.0)
	timeline.set_available_width(600.0)
	await get_tree().process_frame

	# The strip API is the Task 7 seam. Calling a missing method would abort
	# this function and let the suite report a false PASS, so assert it first.
	var strip_api := ["set_strip_mode", "strip_mode", "detach_segment_graph",
		"attach_segment_graph", "strip_expanded", "set_strip_expanded",
		"span_at_row", "select_span"]
	for method in strip_api:
		_check(timeline.has_method(method), "Timeline exposes %s()" % method)
	if not timeline.has_method("set_strip_mode"):
		timeline.queue_free()
		doc.queue_free()
		await get_tree().process_frame
		return

	_check(not timeline.strip_mode(), "a fresh timeline is not a strip")
	_check(not timeline.strip_expanded(), "a fresh strip starts collapsed")
	_check(timeline.visible_channel_count() == 3,
		"a standalone non-strip Timeline keeps all three channel rows")

	# Strip mode is a presentation override: it never rewrites the pane mode.
	timeline.set_mode("graph")
	_check(timeline.mode() == "graph" and not timeline.dope_sheet_visible(),
		"the fixture shows the graph body")
	timeline.set_strip_mode(true)
	await get_tree().process_frame
	_check(timeline.mode() == "graph", "the strip mode never rewrites _mode")
	_check(not timeline.mode_switch_visible(), "the strip hides the Dope/Graph switch")
	_check(timeline.dope_sheet_visible() and not timeline.segment_graph().visible,
		"the strip forces the dope body")
	_check(absf(timeline.custom_minimum_size.y - 44.0) <= 0.1,
		"the collapsed strip reserves 44 dp")
	_check(timeline.visible_channel_count() == 1,
		"the Graph strip shows exactly one channel row")
	_check(timeline.transport_row_visible(),
		"the collapsed Graph strip keeps its own 44 dp transport row")
	timeline.set_strip_expanded(true)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(timeline.strip_expanded(), "the strip can expand")
	_check(Prefs.get_value("ui.graph_strip_expanded", false),
		"the strip expansion persists")
	_check(absf(timeline.custom_minimum_size.y - 132.0) <= 0.1,
		"the expanded strip reserves 132 dp")
	_check(timeline.custom_minimum_size.y >= 131.5,
		"the expanded strip keeps a real body row")
	timeline.set_strip_expanded(false)
	await get_tree().process_frame
	_check(not Prefs.get_value("ui.graph_strip_expanded", true),
		"collapsing the strip persists too")

	# Strip geometry drops the ruler and fills the one visible row without the
	# old touch floor or 3-row division.
	timeline.set_strip_expanded(true)
	await get_tree().process_frame
	timeline._sheet.size = Vector2(600.0, 44.0)
	timeline._geometry(timeline._sheet)
	_check(absf(timeline._ruler_h) <= 0.001, "the strip geometry has no ruler")
	_check(absf(timeline._row_h - 38.0) <= 0.5,
		"the one strip row fills the 44 dp body minus its 6 dp gutter")
	timeline.set_visible_channel("scale")
	_check(timeline.visible_channel() == "scale"
		and timeline.channel() == "scale",
		"the strip visible channel drives the active channel")
	timeline.select_span_at_time(0.5)
	await get_tree().process_frame
	timeline._geometry(timeline._sheet)
	var row_span: Dictionary = timeline.span_at_row(
		Vector2(timeline._grid_left + 20.0, timeline._row_h * 0.5))
	_check(not row_span.is_empty(), "a strip row hit resolves the real segment")
	_check(str(row_span.get("channel", "")) == "scale",
		"the strip row hit maps to the visible scale channel")
	_check(absf(float(row_span.get("start", -1.0))) <= 0.001
		and absf(float(row_span.get("end", -1.0)) - 1.0) <= 0.001,
		"the strip row hit carries the real segment bounds")
	var outside: Dictionary = timeline.span_at_row(
		Vector2(timeline._grid_left + 20.0, timeline._row_h * 1.5))
	_check(outside.is_empty(), "a position outside the one row resolves nothing")
	var label_hit: Dictionary = timeline.span_at_row(Vector2(4.0, timeline._row_h * 0.5))
	_check(label_hit.is_empty(), "the label column is not a graph row hit")

	# Leaving strip mode restores the real pane body and all three rows, while
	# the visible channel and its scale segment mapping survive.
	timeline.set_strip_mode(false)
	await get_tree().process_frame
	timeline.size = Vector2(600.0, 240.0)
	timeline._sheet.size = Vector2(600.0, 240.0)
	await get_tree().process_frame
	timeline._geometry(timeline._sheet)
	_check(not timeline.strip_mode(), "strip mode turns off")
	_check(timeline.mode() == "graph" and timeline.segment_graph().visible,
		"leaving the strip restores the graph body")
	_check(absf(timeline._ruler_h - TimelineScript.DOPE_RULER_H) <= 0.001,
		"the normal geometry restores the dope ruler")
	_check(timeline.visible_channel_count() == 3,
		"leaving the strip restores the standalone three rows")
	_check(timeline.visible_channel() == "scale" and timeline.channel() == "scale",
		"leaving the strip keeps the chosen visible channel")
	var scale_row: Dictionary = timeline.span_at_row(Vector2(
		timeline._grid_left + 20.0,
		timeline._ruler_h + timeline._row_h * 2.5))
	_check(not scale_row.is_empty()
		and str(scale_row.get("channel", "")) == "scale",
		"the third standalone row still maps to the scale segment")

	# Detach never frees or touches visibility; attach governs it again.
	timeline.set_mode("graph")
	timeline._sync_body_visibility()
	var graph = timeline.segment_graph()
	var graph_id: int = graph.get_instance_id()
	var detached: Control = timeline.detach_segment_graph()
	_check(detached != null and detached.get_instance_id() == graph_id,
		"detach returns the same SegmentGraph")
	_check(graph.get_parent() == null, "detach unparents without freeing")
	graph.visible = false
	timeline._sync_body_visibility()
	_check(not graph.visible, "a detached SegmentGraph is never re-shown")
	timeline.attach_segment_graph()
	_check(graph.get_parent() == timeline, "attach restores the same parent")
	_check(timeline.get_children()[timeline.get_child_count() - 1] == graph,
		"attach re-adds the graph last")
	timeline._sync_body_visibility()
	_check(graph.visible, "attach lets the Timeline govern visibility again")
	timeline.detach_segment_graph()
	_check(is_instance_valid(graph) and graph.get_instance_id() == graph_id,
		"the detached graph stays alive")
	timeline.attach_segment_graph()

	timeline.queue_free()
	doc.queue_free()
	await get_tree().process_frame
