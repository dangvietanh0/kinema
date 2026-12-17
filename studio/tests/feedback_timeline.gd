extends Control
## Task 12 (Workstream A) feedback suite.
##
## Proves the Scene timeline is one always-docked band, the transport owns the
## exact ordered tools, the compact metrics and scrollbar are real, duration is
## one transaction, and the timeline mode tabs use the active fill/underline.
## The suite boots the real shell for the dock/transport paths and a standalone
## Timeline for the geometry and duration transactions.

const DocumentScript = preload("res://src/core/document.gd")
const TimelineScript = preload("res://src/ui/timeline.gd")
const TRANSPORT_IDS := [
	"collapse", "play", "skip", "time", "channel", "add_key",
	"delete_key", "prev_segment", "next_segment", "assign",
]

var _failures: Array[String] = []
var _checks := 0
var _tmp_dir := ""


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("FEEDBACK OK: " + message)
	else:
		_failures.append(message)
		printerr("FEEDBACK FAIL: " + message)


func _requires(obj: Object, method: String, message: String) -> bool:
	var ok := obj != null and obj.has_method(method)
	_check(ok, message)
	return ok


func _ready() -> void:
	Prefs.set_value("ui.timeline.channel", "position")
	Prefs.clear_value("ui.timeline.band_height")
	_tmp_dir = ProjectSettings.globalize_path("user://feedback_timeline_tests")
	_rmrf(_tmp_dir)
	DirAccess.make_dir_recursive_absolute(_tmp_dir)
	await get_tree().process_frame
	await _test_docked_band_and_sizes()
	await _test_transport()
	await _test_transport_scroller()
	await _test_metrics_and_top_strip()
	await _test_tabs()
	await _test_scrollbar()
	await _test_duration_transaction()
	await _test_editor_duration_cancel()
	_finish()


func _finish() -> void:
	_rmrf(_tmp_dir)
	# The suite deliberately stores an oversized band to prove the live clamp;
	# restore the shared default so later suites do not inherit it.
	Prefs.clear_value("ui.timeline.band_height")
	if _failures.is_empty():
		print("SUITE RESULT: PASS (%d checks)" % _checks)
	else:
		printerr("SUITE RESULT: FAIL (%d failures of %d checks)" %
			[_failures.size(), _checks])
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


func _new_doc(title := "Feedback timeline") -> Node3D:
	var doc = DocumentScript.new()
	add_child(doc)
	doc.new_project(title, "blank")
	doc.project_dir = _tmp_dir
	return doc


func _boot_main(width: int, height: int) -> Array:
	get_window().size = Vector2i(width, height)
	await get_tree().process_frame
	var packed: PackedScene = load("res://src/app/main.tscn")
	var main: Control = packed.instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	main._on_new_project_requested("Feedback timeline", "blank")
	for _i in 4:
		await get_tree().process_frame
	main.refresh_layout_scale()
	await get_tree().process_frame
	return [main, main._editor]


func _resize(main: Control, editor: Control, value: Vector2i) -> void:
	get_window().size = value
	for _i in 2:
		await get_tree().process_frame
	main.refresh_layout_scale()
	await get_tree().process_frame
	editor._apply_shell()
	for _i in 2:
		await get_tree().process_frame


func _scene_object(doc: Node3D, channel := "position") -> String:
	var id: String = doc.selected_id
	if id == "":
		id = doc.add_primitive("cube")
		doc.set_selection(id)
	doc.apply_key_edits(id, channel, [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(1, 0, 0)},
		{"index": -1, "time": 2.0, "value": Vector3(2, 0, 0)},
	], "Seed feedback timeline keys")
	return id


func _transport_button(timeline: Control, id: String) -> Button:
	if timeline == null:
		return null
	var row: Node = null
	if timeline.has_method("transport_row"):
		row = timeline.call("transport_row")
	elif timeline.has_method("transport_panel"):
		var panel: Control = timeline.call("transport_panel")
		if panel != null and panel.get_child_count() > 0:
			row = panel.get_child(0)
	if row == null:
		return null
	for child in row.get_children():
		var button := child as Button
		if button != null and (str(button.get_meta("transport_id", "")) == id
				or str(button.get_meta("action_id", "")) == id):
			return button
	return null


func _has_visible_identity_row(timeline: Control) -> bool:
	for label in timeline.find_children("*", "Label", true, false):
		if not label.is_visible_in_tree():
			continue
		if str(label.text).contains(" · "):
			return true
	return false


# -------------------------------------------------------------------------
# Dock, band drag and the size matrix
# -------------------------------------------------------------------------

func _test_docked_band_and_sizes() -> void:
	print("FEEDBACK STEP: docked band and sizes")
	var boot: Array = await _boot_main(915, 412)
	var main: Control = boot[0]
	var editor: Control = boot[1]
	_check(editor != null, "the shell boots for the feedback timeline suite")
	if editor == null:
		main.queue_free()
		return
	editor._overlay.clear_toast()
	editor.set_workspace("scene")
	editor._set_timeline_expanded(true)
	await get_tree().process_frame
	await get_tree().process_frame
	var scene = editor._scene_workspace
	_check(not scene.has_node("%DrawerScrim"),
		"the Scene drawer scrim node is gone")
	_check(not scene.has_method("drawer_open"),
		"the Scene drawer API is gone")
	_check(scene.has_method("timeline_docked") and scene.timeline_docked(),
		"the Scene timeline reports always docked")
	if scene.has_method("band_height"):
		var band: float = scene.band_height()
		_check(band >= 119.5 and band <= 120.5,
			"the expanded band defaults to 120 dp (got %.1f)" % band)
	else:
		_check(false, "SceneWorkspace exposes band_height()")
	_check(editor._transport_bar.visible == false,
		"the shell transport yields the row while expanded")
	var stage_rect: Rect2 = scene.stage_mount().get_global_rect()
	var band_rect: Rect2 = scene.timeline_band().get_global_rect()
	_check(stage_rect.end.y <= band_rect.position.y + 0.5,
		"the docked band sits below the stage instead of covering it")
	var stage_point := stage_rect.get_center()
	_check(not band_rect.has_point(stage_point),
		"a stage press above the band is outside the band")
	var band_point := band_rect.position + Vector2(20.0, 20.0)
	_check(not stage_rect.has_point(band_point),
		"a band press does not land on the stage viewport")

	# The drag handle clamps at both ends and persists. The pref is read by a
	# fresh Scene workspace and clamped to the same 120-35% window.
	var persisted := false
	if scene.has_method("band_drag_handle") and scene.has_method("set_band_height"):
		var handle: Control = scene.band_drag_handle()
		_check(handle != null and handle.visible,
			"the expanded band owns a visible 44 dp drag handle")
		if handle != null:
			_check(handle.custom_minimum_size.y >= 43.5,
				"the band drag handle is a 44 dp target")
			var press := InputEventMouseButton.new()
			press.button_index = MOUSE_BUTTON_LEFT
			press.pressed = true
			press.position = Vector2(20.0, 22.0)
			handle.gui_input.emit(press)
			var up := InputEventMouseMotion.new()
			up.position = Vector2(20.0, -800.0)
			handle.gui_input.emit(up)
			var release := InputEventMouseButton.new()
			release.button_index = MOUSE_BUTTON_LEFT
			release.pressed = false
			release.position = up.position
			handle.gui_input.emit(release)
			await get_tree().process_frame
			var ceiling: float = scene.size.y * 0.35
			_check(scene.band_height() <= ceiling + 1.0 and scene.band_height() >= 119.5,
				"dragging past the top clamps to the 35%% ceiling (%.1f <= %.1f)" %
				[scene.band_height(), ceiling])
			_check(scene.stage_mount().size.y >= 160.0 - 0.5,
				"the stage keeps its 160 dp height floor when clamped")
			persisted = is_equal_approx(
				float(Prefs.get_value("ui.timeline.band_height", -1.0)),
				scene.band_height())

			press = InputEventMouseButton.new()
			press.button_index = MOUSE_BUTTON_LEFT
			press.pressed = true
			press.position = Vector2(20.0, 22.0)
			handle.gui_input.emit(press)
			var down := InputEventMouseMotion.new()
			down.position = Vector2(20.0, 900.0)
			handle.gui_input.emit(down)
			release = InputEventMouseButton.new()
			release.button_index = MOUSE_BUTTON_LEFT
			release.pressed = false
			release.position = down.position
			handle.gui_input.emit(release)
			await get_tree().process_frame
			_check(absf(scene.band_height() - 120.0) <= 0.5,
				"dragging past the bottom clamps to 120 dp")
	else:
		_check(false, "the Scene band exposes its drag handle")
	_check(persisted, "the released band drag persists ui.timeline.band_height")

	# A fresh workspace restores the stored height, then clamps an oversized
	# stored value instead of trusting it.
	Prefs.set_value("ui.timeline.band_height", 180.0)
	await _resize(main, editor, Vector2i(915, 700))
	var fresh = load("res://src/app/scene_workspace.tscn").instantiate()
	add_child(fresh)
	await get_tree().process_frame
	fresh.set_timeline_expanded(true)
	await get_tree().process_frame
	if fresh.has_method("band_height"):
		_check(absf(fresh.band_height() - 180.0) <= 0.5,
			"a fresh Scene workspace restores the persisted 180 dp band")
	fresh.queue_free()
	await get_tree().process_frame

	Prefs.set_value("ui.timeline.band_height", 1000.0)
	fresh = load("res://src/app/scene_workspace.tscn").instantiate()
	add_child(fresh)
	await get_tree().process_frame
	fresh.set_timeline_expanded(true)
	await get_tree().process_frame
	if fresh.has_method("band_height"):
		_check(fresh.band_height() <= fresh.size.y * 0.35 + 1.0,
			"an oversized stored band clamps to 35%% of the body")
	fresh.queue_free()
	await get_tree().process_frame

	# Collapse is a 44 dp shell; its first child is the expand chevron and the
	# expanded transport's first child is the collapse chevron.
	editor._set_timeline_expanded(false)
	await get_tree().process_frame
	_check(scene.timeline_band().size.y <= 44.5,
		"the collapsed Scene band is a 44 dp shell")
	var shell_row: Node = editor._transport_bar.get_node_or_null("%Row")
	_check(shell_row != null and shell_row.get_child_count() > 0
		and editor._transport_bar.has_method("expand_button")
		and shell_row.get_child(0) == editor._transport_bar.expand_button(),
		"the collapsed shell's first child is the expand button")
	if editor._transport_bar.has_method("expand_button"):
		editor._transport_bar.expand_button().pressed.emit()
		await get_tree().process_frame
		_check(editor._timeline_expanded,
			"pressing the shell expand button docks the timeline")
	var timeline = editor._timeline
	if timeline.has_method("transport_row") and timeline.has_method("toggle_button"):
		var row: Node = timeline.transport_row()
		_check(row != null and row.get_child_count() > 0
			and row.get_child(0) == timeline.toggle_button(),
			"the expanded transport's first control is the collapse chevron")
		timeline.toggle_button().pressed.emit()
		await get_tree().process_frame
		_check(not editor._timeline_expanded,
			"the collapse chevron folds the whole band")
	else:
		_check(false, "the expanded transport exposes its row and chevron")

	# The same docked contract holds at the three feedback sizes.
	for size in [Vector2i(600, 960), Vector2i(360, 640), Vector2i(1280, 800)]:
		await _resize(main, editor, size)
		editor.set_workspace("scene")
		editor._set_timeline_expanded(true)
		await get_tree().process_frame
		await get_tree().process_frame
		var label := "%dx%d" % [size.x, size.y]
		_check(not scene.has_node("%DrawerScrim"),
			label + ": no drawer scrim exists")
		var band: float = scene.band_height() if scene.has_method("band_height") \
			else scene.timeline_band().size.y
		_check(band >= 119.5 and band <= scene.size.y * 0.35 + 1.0,
			label + ": the band stays inside the 120 dp-35%% range")
		_check(scene.stage_mount().size.y >= 160.0 - 0.5,
			label + ": the docked stage keeps its 160 dp floor")
		_check(not editor._stage_host.is_ancestor_of(scene.timeline_band()),
			label + ": the band is never a child of the stage host")
		if size.x >= 1024:
			_check(scene.stage_mount().size.x >= 480.0 - 0.5,
				label + ": the docked stage keeps its 480 dp width")

	main.queue_free()
	await get_tree().process_frame
	get_window().size = Vector2i(412, 915)
	await get_tree().process_frame


# -------------------------------------------------------------------------
# Transport order, P/R/S, delete and segment navigation
# -------------------------------------------------------------------------

func _test_transport() -> void:
	print("FEEDBACK STEP: transport")
	var boot: Array = await _boot_main(915, 412)
	var main: Control = boot[0]
	var editor: Control = boot[1]
	if editor == null:
		main.queue_free()
		return
	editor._overlay.clear_toast()
	var doc = editor.doc
	var id := _scene_object(doc)
	doc.set_selection(id)
	editor.set_workspace("scene")
	editor._set_timeline_expanded(true)
	await get_tree().process_frame
	await get_tree().process_frame
	var timeline = editor._timeline
	var expected := PackedStringArray(TRANSPORT_IDS)
	if _requires(timeline, "transport_action_ids",
			"the transport exposes its ordered action ids"):
		_check(timeline.transport_action_ids() == expected,
			"the transport has the exact ordered tools")
	if _requires(timeline, "transport_row", "the transport exposes its row"):
		var row: Node = timeline.transport_row()
		var ordered: Array[String] = []
		for child in row.get_children():
			var button := child as Button
			if button != null:
				var transport_id := str(button.get_meta("transport_id", ""))
				if transport_id != "":
					ordered.append(transport_id)
		_check(PackedStringArray(ordered) == expected,
			"the real row order matches transport_action_ids()")
		for child in row.get_children():
			var button := child as Button
			if button != null and button.visible:
				_check(button.custom_minimum_size.y >= 43.5,
					"transport control %s keeps a 44 dp target" % button.name)

	if _requires(timeline, "channel_option",
			"the transport exposes a real P/R/S option box"):
		var option: OptionButton = timeline.channel_option()
		_check(option is OptionButton, "the channel control is an OptionButton")
		if option != null:
			var labels: Array[String] = []
			for i in range(option.item_count):
				labels.append(option.get_item_text(i))
			_check(labels == ["Position", "Rotation", "Scale"],
				"the option box lists Position, Rotation and Scale")
			_check(option.custom_minimum_size.x >= 95.5
				and option.custom_minimum_size.x <= 112.5,
				"the option box is 96-112 dp wide")
			_check(option.custom_minimum_size.y >= 43.5,
				"the option box is 44 dp tall")
			var object_before: String = doc.selected_id
			option.select(1)
			option.item_selected.emit(1)
			await get_tree().process_frame
			_check(timeline.channel() == "rotation"
				and timeline.visible_channel() == "rotation",
				"choosing Rotation changes the visible and edited channel")
			_check(doc.selected_id == object_before,
				"choosing a channel never changes the object selection")
			_check(Prefs.get_value("ui.timeline.channel") == "rotation",
				"the channel choice persists")
			option.select(2)
			option.item_selected.emit(2)
			await get_tree().process_frame
			_check(timeline.channel() == "scale"
				and timeline.visible_channel() == "scale",
				"choosing Scale follows the same real channel path")
			option.select(0)
			option.item_selected.emit(0)
			await get_tree().process_frame

	if _requires(timeline, "delete_key_button",
			"the transport exposes the delete-key control"):
		var delete_button: Button = timeline.delete_key_button()
		timeline.set_channel("position")
		timeline._apply_span_selection({})
		editor._sync_context_state()
		_check(delete_button != null and delete_button.disabled,
			"delete starts disabled")
		_check(delete_button != null
			and delete_button.tooltip_text == "Select a key to delete.",
			"delete states the exact no-key reason")
		timeline.select_span_at_time(1.0)
		await get_tree().process_frame
		_check(timeline.can_delete_key() and not delete_button.disabled,
			"delete enables after a real key is selected")
		var keys_before: int = doc.get_channel_keys(id, "position").size()
		var history_before: int = doc._undo_stack.size()
		delete_button.pressed.emit()
		await get_tree().process_frame
		_check(doc.get_channel_keys(id, "position").size() == keys_before - 1,
			"delete removes exactly one key")
		_check(doc._undo_stack.size() == history_before + 1,
			"delete records exactly one undo entry")
		doc.undo()
		await get_tree().process_frame
		_check(doc.get_channel_keys(id, "position").size() == keys_before,
			"one undo restores the deleted key")

	# Prev/next are the transport's real segment navigation with real reasons.
	timeline.set_channel("position")
	timeline.set_visible_channel("position")
	timeline.select_span_at_time(0.5)
	await get_tree().process_frame
	var prev_button: Button = _transport_button(timeline, "prev_segment")
	var next_button: Button = _transport_button(timeline, "next_segment")
	_check(prev_button != null and next_button != null,
		"the transport owns previous and next segment")
	if prev_button != null and next_button != null:
		_check(prev_button.disabled
			and prev_button.tooltip_text == "No previous segment.",
			"previous is disabled at the first segment with its real reason")
		_check(not next_button.disabled,
			"next enables on an adjacent segment")
		next_button.pressed.emit()
		await get_tree().process_frame
		_check(absf(float(timeline.selected_span().get("start", -1.0)) - 1.0) <= 0.001,
			"next selects the adjacent span")
		prev_button.pressed.emit()
		await get_tree().process_frame
		_check(absf(float(timeline.selected_span().get("start", -1.0))) <= 0.001,
			"previous returns to the first span")
		timeline.select_span_at_time(1.5)
		await get_tree().process_frame
		_check(next_button.disabled
			and next_button.tooltip_text == "No next segment.",
			"next is disabled at the last segment with its real reason")

	main.queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# Transport row scrolling: all ten actions at every width
# -------------------------------------------------------------------------

func _test_transport_scroller() -> void:
	print("FEEDBACK STEP: transport row scrolling")
	var doc := _new_doc("Transport scroll")
	var object_id := _scene_object(doc)
	doc.set_selection(object_id)
	var timeline = TimelineScript.new()
	add_child(timeline)
	await get_tree().process_frame
	timeline.setup(doc)
	timeline.set_dope_only(true)
	timeline.size = Vector2(600.0, 120.0)
	await get_tree().process_frame
	var expected := PackedStringArray(TRANSPORT_IDS)
	_check(timeline.transport_action_ids() == expected,
		"the transport keeps its exact ordered action ids")
	_check(timeline.transport_row().get_child_count() == TRANSPORT_IDS.size(),
		"the transport row still has exactly ten direct controls")

	var scroll_methods := ["transport_row_natural_width",
		"transport_viewport_width", "transport_scroll_overflow",
		"transport_viewport", "transport_scroll_track_rect",
		"transport_scroll_grab_rect", "transport_scroll_thumb_rect",
		"set_transport_scroll", "transport_scroll_offset",
		"transport_scroll_max_offset", "transport_scroll_owns_press",
		"_transport_input"]
	var scroller_api := true
	for method_name in scroll_methods:
		scroller_api = _requires(timeline, method_name,
			"the Timeline exposes %s()" % method_name) and scroller_api

	for width in [360, 460, 600, 915, 1280]:
		timeline.set_available_width(float(width))
		timeline.size = Vector2(float(width), 120.0)
		timeline._refresh_layout()
		await get_tree().process_frame
		timeline._refresh_layout()
		await get_tree().process_frame
		var label := "%d dp" % width
		_check(timeline.size.x <= float(width) + 0.5,
			label + ": the timeline does not grow past the window")
		_check(timeline.get_combined_minimum_size().x <= float(width) + 0.5,
			label + ": no transport row pushes the timeline minimum width")

		var missing: Array[String] = []
		for action in TRANSPORT_IDS:
			var control := _transport_button(timeline, action)
			if control == null or not control.visible \
					or not control.is_visible_in_tree():
				missing.append(action)
				continue
			_check(control.size.y >= 43.5,
				"%s: %s keeps a 44 dp target" % [label, action])
		_check(missing.is_empty(),
			"%s: all ten actions are present and visible (%s)" %
			[label, ", ".join(missing)])

		if not scroller_api:
			_check(false, label + ": the transport owns an independent scroller")
			continue

		var natural: float = timeline.transport_row_natural_width()
		var viewport_width: float = timeline.transport_viewport_width()
		var overflow: bool = timeline.transport_scroll_overflow()
		_check(viewport_width > 0.0 and natural > 0.0,
			label + ": the row and its viewport have real widths")
		_check(overflow == (natural > viewport_width + 0.5),
			label + ": overflow is reported exactly when the row is wider")
		_check(overflow == (width <= 460),
			label + ": overflow matches the width matrix")
		_check(timeline.transport_viewport().custom_minimum_size.x <= 0.5,
			label + ": the row cannot push the timeline minimum width")
		_check(timeline.transport_viewport().size.x <= float(width) + 0.5,
			label + ": the transport viewport fits the window")

		var track: Rect2 = timeline.transport_scroll_track_rect()
		if overflow:
			_check(track.size.x > 0.0,
				label + ": overflow paints a real transport track")
			_check(absf(track.size.y - 8.0) <= 0.5,
				label + ": the transport track is 8 dp")
			_check(absf(timeline.transport_scroll_grab_rect().size.y - 44.0) <= 0.5,
				label + ": the row keeps a 44 dp grab band")
			_check(track.position.x >= -0.5
				and track.position.x + track.size.x <= viewport_width + 0.5,
				label + ": the transport track stays inside the viewport")
			var thumb: Rect2 = timeline.transport_scroll_thumb_rect()
			_check(thumb.size.x >= 43.5,
				label + ": the transport thumb keeps a 44 dp grip")
			_check(thumb.position.x >= track.position.x - 0.5
				and thumb.position.x + thumb.size.x <= track.end.x + 0.5,
				label + ": the transport thumb never leaves its track")
		else:
			_check(track.size.x <= 0.001,
				label + ": a fitting row paints no dead track")

		# Offset zero shows the first control whole; max offset shows the last.
		timeline.set_transport_scroll(0.0)
		await get_tree().process_frame
		var first := _transport_button(timeline, TRANSPORT_IDS[0])
		_check(absf(timeline.transport_scroll_offset()) <= 0.001,
			label + ": the row reaches the first control")
		_check(first != null and first.position.x >= -0.5
			and first.position.x + first.size.x <= viewport_width + 0.5,
			label + ": the first control is never clipped at the start")

		var max_offset: float = timeline.transport_scroll_max_offset()
		timeline.set_transport_scroll(max_offset)
		await get_tree().process_frame
		var last := _transport_button(timeline, TRANSPORT_IDS[-1])
		var row_x: float = timeline.transport_row().position.x
		_check(absf(timeline.transport_scroll_offset() - max_offset) <= 0.001,
			label + ": the row reaches the final control")
		_check(last != null and last.position.x + row_x >= -0.5
			and last.position.x + last.size.x + row_x <= viewport_width + 0.5,
			label + ": the final control is never clipped at the end")

		# Every action can be brought fully inside the viewport and remains a
		# real, visible hit target there. No action is ever hidden or removed.
		var viewport_rect: Rect2 = timeline.transport_viewport().get_global_rect()
		var unreachable: Array[String] = []
		var unhittable: Array[String] = []
		for action in TRANSPORT_IDS:
			var control := _transport_button(timeline, action)
			if control == null:
				unreachable.append(action)
				unhittable.append(action)
				continue
			var target := clampf(
				control.position.x + control.size.x * 0.5 - viewport_width * 0.5,
				0.0, max_offset)
			timeline.set_transport_scroll(target)
			await get_tree().process_frame
			if not control.visible or not control.is_visible_in_tree():
				unreachable.append(action)
				continue
			var rect: Rect2 = control.get_global_rect()
			if rect.position.x < viewport_rect.position.x - 0.5 \
					or rect.end.x > viewport_rect.end.x + 0.5 \
					or rect.position.y < viewport_rect.position.y - 0.5 \
					or rect.end.y > viewport_rect.end.y + 0.5:
				unreachable.append(action)
			if control.mouse_filter == Control.MOUSE_FILTER_IGNORE \
					or not viewport_rect.has_point(rect.get_center()):
				unhittable.append(action)
		_check(unreachable.is_empty(),
			label + ": scrolling brings every action inside the viewport (%s)" %
			", ".join(unreachable))
		_check(unhittable.is_empty(),
			label + ": every action is hit-testable in the viewport (%s)" %
			", ".join(unhittable))
		timeline.set_transport_scroll(0.0)
		await get_tree().process_frame

		if width == 360:
			_check(timeline.time_button().size.x <= 70.5,
				"the 360 dp timecode compacts to a narrow cell")

	if not scroller_api:
		timeline.queue_free()
		doc.queue_free()
		await get_tree().process_frame
		return

	# A sub-slop tap stays a real button tap; both drag and wheel pan the row.
	timeline.set_available_width(360.0)
	timeline.size = Vector2(360.0, 120.0)
	timeline._refresh_layout()
	await get_tree().process_frame
	timeline.set_transport_scroll(0.0)
	var body_view: Vector2 = timeline.time_view()
	var body_start: float = timeline.viewport_start()
	var tap_at := Vector2(22.0, 20.0)
	var tap_press := InputEventMouseButton.new()
	tap_press.button_index = MOUSE_BUTTON_LEFT
	tap_press.pressed = true
	tap_press.position = tap_at
	_check(not timeline._transport_input(tap_press),
		"a transport press waits to see whether it is a tap")
	var tap_move := InputEventMouseMotion.new()
	tap_move.position = tap_at + Vector2(3.0, 0.0)
	tap_move.relative = Vector2(3.0, 0.0)
	tap_move.button_mask = MOUSE_BUTTON_MASK_LEFT
	_check(not timeline._transport_input(tap_move),
		"a sub-8 dp move stays a tap")
	var tap_release := InputEventMouseButton.new()
	tap_release.button_index = MOUSE_BUTTON_LEFT
	tap_release.pressed = false
	tap_release.position = tap_move.position
	_check(not timeline._transport_input(tap_release),
		"a sub-8 dp release reaches the real button")
	_check(absf(timeline.transport_scroll_offset()) <= 0.001,
		"a tap never moves the transport row")

	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
	wheel.pressed = true
	wheel.position = Vector2(timeline.transport_viewport_width() * 0.5, 12.0)
	_check(timeline._transport_input(wheel),
		"the mouse wheel over the transport owns its scroll")
	_check(timeline.transport_scroll_offset() > 0.0,
		"the mouse wheel moves the transport offset")
	var wheel_back := InputEventMouseButton.new()
	wheel_back.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel_back.pressed = true
	wheel_back.position = wheel.position
	_check(timeline._transport_input(wheel_back),
		"the reverse wheel also belongs to the transport")
	_check(absf(timeline.transport_scroll_offset()) <= 0.001,
		"the reverse wheel returns the transport offset")

	timeline.set_transport_scroll(0.0)
	var touch_at := Vector2(timeline.transport_viewport_width() * 0.4, 10.0)
	var press := InputEventScreenTouch.new()
	press.index = 0
	press.pressed = true
	press.position = touch_at
	_check(not timeline._transport_input(press),
		"a transport touch waits to see whether it is a tap")
	var drag := InputEventScreenDrag.new()
	drag.index = 0
	drag.position = touch_at - Vector2(140.0, 0.0)
	drag.relative = Vector2(-140.0, 0.0)
	_check(timeline._transport_input(drag),
		"a touch drag on the row pans the transport")
	var release := InputEventScreenTouch.new()
	release.index = 0
	release.pressed = false
	release.position = drag.position
	_check(timeline._transport_input(release),
		"the transport consumes a moved touch release")
	_check(timeline.transport_scroll_offset() > 0.0,
		"the touch drag advances the transport row")
	_check(timeline.time_view().is_equal_approx(body_view)
		and absf(timeline.viewport_start() - body_start) <= 0.001,
		"the transport pan never moves the body viewport")
	_check(not timeline._scroll_dragging,
		"the transport pan never enters the body scrollbar drag state")

	timeline.set_transport_scroll(0.0)
	await get_tree().process_frame
	var track: Rect2 = timeline.transport_scroll_track_rect()
	var thumb: Rect2 = timeline.transport_scroll_thumb_rect()
	var grab := thumb.position + Vector2(thumb.size.x * 0.5, track.size.y * 0.5)
	_check(timeline.transport_scroll_owns_press(grab),
		"the transport thumb owns its grab band")
	var thumb_press := InputEventMouseButton.new()
	thumb_press.button_index = MOUSE_BUTTON_LEFT
	thumb_press.pressed = true
	thumb_press.position = grab
	timeline._transport_input(thumb_press)
	var thumb_drag := InputEventMouseMotion.new()
	thumb_drag.position = grab + Vector2(60.0, 0.0)
	thumb_drag.relative = Vector2(60.0, 0.0)
	thumb_drag.button_mask = MOUSE_BUTTON_MASK_LEFT
	_check(timeline._transport_input(thumb_drag),
		"dragging the transport thumb pans the row")
	var thumb_release := InputEventMouseButton.new()
	thumb_release.button_index = MOUSE_BUTTON_LEFT
	thumb_release.pressed = false
	thumb_release.position = thumb_drag.position
	timeline._transport_input(thumb_release)
	_check(timeline.transport_scroll_offset() > 0.0,
		"the thumb drag advances the transport row")
	_check(timeline.time_view().is_equal_approx(body_view),
		"the transport thumb is independent of the body scrollbar")

	timeline.queue_free()
	doc.queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# Metrics, transport layout and the removed top-strip duplicates
# -------------------------------------------------------------------------

func _test_metrics_and_top_strip() -> void:
	print("FEEDBACK STEP: metrics and top strip")
	var boot: Array = await _boot_main(915, 412)
	var main: Control = boot[0]
	var editor: Control = boot[1]
	if editor == null:
		main.queue_free()
		return
	editor._overlay.clear_toast()
	var doc = editor.doc
	var id := _scene_object(doc)
	doc.set_selection(id)
	editor.set_workspace("scene")
	editor._set_timeline_expanded(true)
	await get_tree().process_frame
	await get_tree().process_frame
	var timeline = editor._timeline
	var constants: Dictionary = timeline.get_script().get_script_constant_map()
	_check(int(constants.get("TRANSPORT_H", 0)) == 44,
		"TRANSPORT_H is 44 dp")
	_check(int(constants.get("DOPE_RULER_H", 0)) == 28,
		"DOPE_RULER_H is 28 dp")
	_check(int(constants.get("ROW_H", 0)) == 32, "ROW_H is 32 dp")
	_check(int(constants.get("ROW_HIT_H", 0)) == 44, "ROW_HIT_H is 44 dp")
	_check(int(constants.get("SCROLLBAR_TRACK_H", 0)) == 8,
		"SCROLLBAR_TRACK_H is 8 dp")
	_check(int(constants.get("SCROLLBAR_HIT", 0)) == 44,
		"SCROLLBAR_HIT is 44 dp")
	_check(timeline.transport_panel().size.y >= 43.5
		and timeline.transport_panel().size.y <= 44.5,
		"the Scene transport row is 44 dp")
	timeline._geometry(timeline._sheet)
	_check(absf(timeline._ruler_h - 28.0) <= 0.001,
		"the Scene ruler is 28 dp")
	_check(absf(timeline._row_h - 32.0) <= 0.001,
		"the single Scene channel row is 32 dp visual")
	if timeline.has_method("channel_row_draw_rect"):
		_check(absf(timeline.channel_row_draw_rect().size.y - 32.0) <= 0.5,
			"the channel-row draw rect is 32 dp")
	else:
		_check(false, "the Timeline exposes the channel-row draw rect")
	if timeline.has_method("channel_row_hit_rect"):
		_check(absf(timeline.channel_row_hit_rect().size.y - 44.0) <= 0.5,
			"the channel-row hit rect is 44 dp")
	else:
		_check(false, "the Timeline exposes the channel-row hit rect")
	_check(timeline.visible_channel_count() == 1,
		"Scene draws exactly one channel row")
	_check(not _has_visible_identity_row(timeline),
		"no Cube · Position identity row is visible in Scene")
	_check(not timeline.graph_header_visible(),
		"the Scene graph header and identity row are absent")
	_check(timeline._sheet.size.y >= 60.0,
		"the 120 dp band gives transport, ruler and row real height")

	var removed := ["channel", "channel_position", "channel_rotation",
		"channel_scale", "delete_key", "prev_segment", "next_segment"]
	for action_id in removed:
		_check(editor._context_bar.action_button(action_id) == null,
			"the Scene top strip no longer carries %s" % action_id)
	var rail: Control = editor.call("tool_rail")
	var strip: Control = editor.call("contextual_strip")
	for action_id in ["select", "move", "rotate", "scale", "snap"]:
		_check(rail != null and rail.call("action_button", action_id) != null,
			"the Scene ToolRail keeps %s" % action_id)
	for action_id in ["loop", "fit", "clip", "fps", "duration", "frame"]:
		_check(strip != null and strip.call("action_button", action_id) != null,
			"the expanded Scene ContextualStrip keeps %s" % action_id)
	_check(editor._workspace_bar.call("scene_button", "add") != null,
		"the compact top bar keeps add")

	# 360/460/600/915/1280: all ten controls stay visible and reachable. The
	# row pans instead of hiding anything; only the timecode compacts.
	for width in [360, 460, 600, 915, 1280]:
		timeline.set_available_width(float(width))
		timeline.size = Vector2(float(width), 120.0)
		timeline._refresh_layout()
		await get_tree().process_frame
		var row: Node = timeline.transport_row() if timeline.has_method("transport_row") \
			else timeline.transport_panel().get_child(0)
		var missing: Array[String] = []
		for action in TRANSPORT_IDS:
			var control := _transport_button(timeline, action)
			if control == null or not control.visible \
					or not control.is_visible_in_tree():
				missing.append(action)
		_check(missing.is_empty(),
			"%d dp: every transport action is visible (%s)" %
			[width, ", ".join(missing)])
		_check(row.get_child_count() == TRANSPORT_IDS.size(),
			"%d dp: the transport row keeps all ten controls" % width)
		if width == 360:
			_check(timeline.time_button().size.x <= 70.5,
				"the 360 dp timecode compacts to a narrow cell")
	timeline.set_available_width(915.0)
	timeline.size = Vector2(915.0, 120.0)
	timeline._refresh_layout()

	main.queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# Timeline mode tab styling
# -------------------------------------------------------------------------

func _test_tabs() -> void:
	print("FEEDBACK STEP: mode tabs")
	var doc := _new_doc("Tabs")
	var timeline = TimelineScript.new()
	add_child(timeline)
	await get_tree().process_frame
	timeline.setup(doc)
	timeline.set_dope_only(false)
	timeline.set_available_width(600.0)
	timeline.size = Vector2(600.0, 400.0)
	await get_tree().process_frame
	timeline._refresh_layout()
	var tabs := [timeline.dope_tab(), timeline.graph_tab_button(),
		timeline._merged_dope_tab, timeline._merged_graph_tab]
	for tab in tabs:
		var button := tab as Button
		if button == null:
			_check(false, "every Dope/Graph tab exists")
			continue
		var pressed_style := button.get_theme_stylebox("pressed") as StyleBoxFlat
		var hover_pressed := button.get_theme_stylebox("hover_pressed") as StyleBoxFlat
		_check(button.focus_mode == Control.FOCUS_NONE,
			"%s has FOCUS_NONE" % button.text)
		_check(pressed_style != null
			and pressed_style.bg_color.is_equal_approx(Kit.SURFACE_ACTIVE),
			"%s uses the SURFACE_ACTIVE fill" % button.text)
		_check(pressed_style != null and pressed_style.border_width_bottom == 2
			and pressed_style.border_color.is_equal_approx(Kit.FOCUS_BRIGHT),
			"%s draws the 2 dp FOCUS_BRIGHT bottom border" % button.text)
		_check(hover_pressed != null
			and hover_pressed.bg_color.is_equal_approx(Kit.SURFACE_ACTIVE),
			"%s keeps hover_pressed equal to the active fill" % button.text)
		_check(pressed_style != null
			and not pressed_style.bg_color.is_equal_approx(Color.WHITE),
			"%s never paints a white fill" % button.text)
		_check(not button.get_theme_color("font_pressed_color").is_equal_approx(Color.BLACK)
			and not button.get_theme_color("font_color").is_equal_approx(Color.BLACK),
			"%s keeps light glyphs in every state" % button.text)
	timeline.queue_free()
	doc.queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# Horizontal scrollbar, ruler scrub, body pan and two fingers
# -------------------------------------------------------------------------

func _test_scrollbar() -> void:
	print("FEEDBACK STEP: horizontal scrollbar")
	var doc := _new_doc("Scroll")
	doc.set_duration(30.0)
	var id := _scene_object(doc)
	doc.set_selection(id)
	var timeline = TimelineScript.new()
	add_child(timeline)
	await get_tree().process_frame
	timeline.setup(doc)
	timeline.set_available_width(600.0)
	timeline.size = Vector2(600.0, 400.0)
	await get_tree().process_frame
	timeline._geometry(timeline._sheet)

	timeline.fit_time_view()
	await get_tree().process_frame
	if timeline.has_method("scrollbar_track_rect"):
		_check(timeline.scrollbar_track_rect().size.x <= 0.001,
			"at fit-to-duration no scrollbar is shown")
	else:
		_check(false, "the sheet exposes scrollbar_track_rect()")
	timeline.set_time_view(0.0, 10.0)
	await get_tree().process_frame
	timeline._geometry(timeline._sheet)
	var track: Rect2 = timeline.scrollbar_track_rect()
	var hit: Rect2 = timeline.scrollbar_hit_rect()
	var thumb: Rect2 = timeline.scrollbar_thumb_rect()
	_check(track.size.x > 0.0, "overflow shows a real scrollbar track")
	_check(absf(track.size.y - 8.0) <= 0.5, "the scrollbar track is 8 dp")
	_check(absf(hit.size.y - 44.0) <= 0.5, "the scrollbar hit band is 44 dp")
	_check(thumb.size.x >= 43.5, "the scrollbar thumb is at least 44 dp")
	_check(track.position.x >= -0.5
		and track.position.x + track.size.x <= timeline._sheet.size.x + 0.5,
		"the scrollbar never clips at the sheet edge")
	_check(timeline.scrollbar_owns_press(thumb.get_center()),
		"the thumb owns its press")

	var start_before: float = timeline.viewport_start()
	var grab: Vector2 = thumb.get_center()
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = grab
	timeline._sheet_input(press, timeline._sheet)
	var drag := InputEventMouseMotion.new()
	drag.position = grab + Vector2(track.size.x * 0.35, 0.0)
	timeline._sheet_input(drag, timeline._sheet)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = drag.position
	timeline._sheet_input(release, timeline._sheet)
	_check(timeline.viewport_start() > start_before,
		"dragging the thumb changes viewport_start()")

	# Ruler drag scrubs and never pans.
	timeline.set_time_view(0.0, 10.0)
	var view_before: float = timeline.viewport_start()
	var time_before: float = doc.current_time
	var ruler_press := InputEventMouseButton.new()
	ruler_press.button_index = MOUSE_BUTTON_LEFT
	ruler_press.pressed = true
	ruler_press.position = Vector2(timeline._grid_left + 60.0, 5.0)
	timeline._sheet_input(ruler_press, timeline._sheet)
	var ruler_drag := InputEventMouseMotion.new()
	ruler_drag.position = Vector2(timeline._grid_left + 140.0, 5.0)
	timeline._sheet_input(ruler_drag, timeline._sheet)
	var ruler_release := InputEventMouseButton.new()
	ruler_release.button_index = MOUSE_BUTTON_LEFT
	ruler_release.pressed = false
	ruler_release.position = ruler_drag.position
	timeline._sheet_input(ruler_release, timeline._sheet)
	_check(not is_equal_approx(doc.current_time, time_before),
		"dragging the ruler changes the playhead")
	_check(is_equal_approx(timeline.viewport_start(), view_before),
		"dragging the ruler never pans viewport_start()")

	# A one-finger blank-body drag pans without moving the playhead.
	timeline.set_time_view(0.0, 10.0)
	view_before = timeline.viewport_start()
	time_before = doc.current_time
	var body_y: float = timeline._sheet.size.y * 0.45
	var body_press := InputEventMouseButton.new()
	body_press.button_index = MOUSE_BUTTON_LEFT
	body_press.pressed = true
	body_press.position = Vector2(timeline._grid_left + 200.0, body_y)
	timeline._sheet_input(body_press, timeline._sheet)
	var body_drag := InputEventMouseMotion.new()
	body_drag.position = body_press.position - Vector2(90.0, 0.0)
	timeline._sheet_input(body_drag, timeline._sheet)
	var body_release := InputEventMouseButton.new()
	body_release.button_index = MOUSE_BUTTON_LEFT
	body_release.pressed = false
	body_release.position = body_drag.position
	timeline._sheet_input(body_release, timeline._sheet)
	_check(timeline.viewport_start() > view_before,
		"dragging blank timeline body pans the window")
	_check(is_equal_approx(doc.current_time, time_before),
		"a body pan never moves the playhead")

	# Two-finger horizontal drag pans and leaves the playhead alone.
	timeline.set_time_view(0.0, 10.0)
	await get_tree().process_frame
	var gesture_view: float = timeline.viewport_start()
	var gesture_time: float = doc.current_time
	var touch_a := InputEventScreenTouch.new()
	touch_a.index = 0
	touch_a.pressed = true
	touch_a.position = Vector2(300.0, 5.0)
	timeline._sheet_input(touch_a, timeline._sheet)
	var touch_b := InputEventScreenTouch.new()
	touch_b.index = 1
	touch_b.pressed = true
	touch_b.position = Vector2(400.0, 5.0)
	timeline._sheet_input(touch_b, timeline._sheet)
	var pan_a := InputEventScreenDrag.new()
	pan_a.index = 0
	pan_a.position = Vector2(260.0, 5.0)
	timeline._sheet_input(pan_a, timeline._sheet)
	var pan_b := InputEventScreenDrag.new()
	pan_b.index = 1
	pan_b.position = Vector2(360.0, 5.0)
	timeline._sheet_input(pan_b, timeline._sheet)
	var lift_a := InputEventScreenTouch.new()
	lift_a.index = 0
	lift_a.pressed = false
	lift_a.position = pan_a.position
	timeline._sheet_input(lift_a, timeline._sheet)
	var lift_b := InputEventScreenTouch.new()
	lift_b.index = 1
	lift_b.pressed = false
	lift_b.position = pan_b.position
	timeline._sheet_input(lift_b, timeline._sheet)
	_check(timeline.viewport_start() > gesture_view,
		"a two-finger horizontal drag pans the window")
	_check(is_equal_approx(doc.current_time, gesture_time),
		"a two-finger pan never moves the playhead")
	_check(timeline.scrollbar_track_rect().size.x > 0.0,
		"the scrollbar stays visible through the touch gesture")

	# 360 dp still gives the thumb its full target and stays inside the sheet.
	timeline.set_available_width(360.0)
	timeline.size = Vector2(360.0, 400.0)
	await get_tree().process_frame
	timeline._geometry(timeline._sheet)
	timeline.set_time_view(0.0, 10.0)
	var narrow_track: Rect2 = timeline.scrollbar_track_rect()
	var narrow_thumb: Rect2 = timeline.scrollbar_thumb_rect()
	_check(narrow_thumb.size.x >= 43.5,
		"the 360 dp thumb keeps its 44 dp minimum")
	_check(narrow_track.position.x >= 0.0
		and narrow_track.position.x + narrow_track.size.x <= timeline._sheet.size.x + 0.5,
		"the 360 dp scrollbar never clips")
	timeline.queue_free()
	doc.queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# Duration: scrub preview, one commit, confirmation, cancel and no-op
# -------------------------------------------------------------------------

func _test_duration_transaction() -> void:
	print("FEEDBACK STEP: duration transaction")
	var doc := _new_doc("Duration")
	var id := _scene_object(doc)
	doc.set_selection(id)
	doc.set_duration(8.0)
	var timeline = TimelineScript.new()
	add_child(timeline)
	await get_tree().process_frame
	timeline.setup(doc)
	timeline.set_available_width(600.0)
	timeline.size = Vector2(600.0, 320.0)
	await get_tree().process_frame
	timeline.open_duration_row()
	await get_tree().process_frame
	_check(timeline.duration_row_visible(), "the duration row opens")
	var row: Control = timeline.duration_row() if timeline.has_method("duration_row") \
		else timeline._duration_row
	_check(row != null and row.get_combined_minimum_size().y >= 43.5,
		"the duration row is 44 dp")
	if _requires(timeline, "duration_scrub_control",
			"the duration row exposes a real scrub control"):
		var scrub: Control = timeline.duration_scrub_control()
		_check(scrub is HSlider and scrub.custom_minimum_size.y >= 43.5,
			"the scrub control is a 44 dp slider")
	if _requires(timeline, "begin_duration_scrub",
			"the Timeline exposes begin_duration_scrub()") \
			and _requires(timeline, "update_duration_scrub",
				"the Timeline exposes update_duration_scrub()") \
			and _requires(timeline, "end_duration_scrub",
				"the Timeline exposes end_duration_scrub()") \
			and _requires(timeline, "duration_preview",
				"the Timeline exposes duration_preview()"):
		var history_before: int = doc._undo_stack.size()
		timeline.begin_duration_scrub()
		timeline.update_duration_scrub(10.0)
		timeline.update_duration_scrub(12.0)
		timeline.update_duration_scrub(14.0)
		_check(absf(timeline.duration_preview() - 14.0) <= 0.001,
			"three scrub updates move only the preview")
		_check(absf(doc.duration - 8.0) <= 0.001,
			"scrub preview never writes the document duration")
		_check(doc._undo_stack.size() == history_before,
			"scrub preview writes no history")
		var committed: bool = timeline.end_duration_scrub()
		_check(committed and absf(doc.duration - 14.0) <= 0.001,
			"releasing the scrub commits the final value once")
		_check(doc._undo_stack.size() == history_before + 1,
			"three scrub updates plus one release make exactly one undo entry")
		doc.undo()
		await get_tree().process_frame
		_check(absf(doc.duration - 8.0) <= 0.001,
			"one undo returns the pre-scrub duration")
		timeline._sync_duration_row()

	# A typed commit takes the same path and one entry.
	var typed_before: int = doc._undo_stack.size()
	timeline._duration_field._edit.text = "11"
	timeline._duration_field._on_text_submitted()
	await get_tree().process_frame
	_check(absf(doc.duration - 11.0) <= 0.001,
		"a typed duration commits the value")
	_check(doc._undo_stack.size() == typed_before + 1,
		"a typed duration commit is exactly one undo entry")
	doc.undo()
	await get_tree().process_frame
	timeline._sync_duration_row()

	# A no-change commit records nothing.
	var no_op_before: int = doc._undo_stack.size()
	timeline.request_duration(doc.duration)
	_check(doc._undo_stack.size() == no_op_before,
		"a no-change duration commit records nothing")

	# A shrink over keys asks first, leaves the document alone, restores the
	# field on cancel, and applies duration + key deletion in one undo.
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 6.0, "value": Vector3(6, 0, 0)},
	], "Seed a key beyond the shrink")
	timeline._sync_duration_row()
	var confirmations: Array[float] = []
	var on_confirm: Callable = func(value: float, _message: String) -> void:
		confirmations.append(value)
	timeline.duration_confirmation_requested.connect(on_confirm)
	var shrink_before: float = doc.duration
	var keys_before: int = doc.get_channel_keys(id, "position").size()
	var shrink_history: int = doc._undo_stack.size()
	var asked: bool = timeline.request_duration(5.0)
	_check(not asked and confirmations.size() == 1
		and absf(confirmations[0] - 5.0) <= 0.001,
		"a shrink over keys emits the real confirmation value")
	_check(absf(doc.duration - shrink_before) <= 0.001
		and doc.get_channel_keys(id, "position").size() == keys_before,
		"the unconfirmed shrink leaves duration and keys untouched")
	if timeline.has_method("cancel_duration"):
		timeline.cancel_duration()
		_check(absf(timeline._duration_field.value - shrink_before) <= 0.001,
			"cancel restores the last committed duration in the field")
	else:
		_check(false, "the Timeline exposes cancel_duration()")
	timeline.request_duration(5.0)
	_check(confirmations.size() == 2, "the shrink still asks after a cancel")
	var confirm_history: int = doc._undo_stack.size()
	timeline.apply_duration(5.0)
	await get_tree().process_frame
	_check(absf(doc.duration - 5.0) <= 0.001,
		"confirming applies the requested duration")
	var surviving := true
	for key in doc.get_channel_keys(id, "position"):
		if float(key.get("time", 0.0)) > 5.0 + 0.001:
			surviving = false
	_check(surviving and doc.get_channel_keys(id, "position").size() == keys_before - 1,
		"confirming removes the keys past the new duration")
	_check(doc._undo_stack.size() == confirm_history + 1,
		"duration and key deletion share exactly one undo entry")
	doc.undo()
	await get_tree().process_frame
	_check(absf(doc.duration - shrink_before) <= 0.001
		and doc.get_channel_keys(id, "position").size() == keys_before,
		"one undo restores both the duration and the deleted key")
	timeline.duration_confirmation_requested.disconnect(on_confirm)

	# The field spans 0.25-3600 s.
	_check(timeline._duration_field.min_value <= 0.2501
		and timeline._duration_field.max_value >= 3599.0,
		"the duration field spans 0.25 to 3600 seconds")
	# apply_duration is the confirmed path: it clamps the range without asking
	# again about keys the caller already agreed to drop.
	timeline.apply_duration(0.01)
	await get_tree().process_frame
	_check(absf(doc.duration - 0.25) <= 0.001,
		"the duration range clamps the low end to 0.25 s")
	timeline.request_duration(9999.0)
	await get_tree().process_frame
	_check(absf(doc.duration - 3600.0) <= 0.001,
		"the duration range clamps the high end to 3600 s")
	timeline.close_duration_row()
	timeline.queue_free()
	doc.queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# Editor confirmation: cancel restores, confirm commits
# -------------------------------------------------------------------------

func _test_editor_duration_cancel() -> void:
	print("FEEDBACK STEP: editor duration cancel")
	var boot: Array = await _boot_main(915, 412)
	var main: Control = boot[0]
	var editor: Control = boot[1]
	if editor == null:
		main.queue_free()
		return
	editor._overlay.clear_toast()
	var doc = editor.doc
	var id := _scene_object(doc)
	doc.set_selection(id)
	doc.set_duration(8.0)
	editor.set_workspace("scene")
	editor._set_timeline_expanded(true)
	await get_tree().process_frame
	var timeline = editor._timeline
	timeline.set_channel("position")
	timeline._sync_duration_row()
	timeline.open_duration_row()
	await get_tree().process_frame
	doc.apply_key_edits(id, "position", [
		{"index": -1, "time": 7.0, "value": Vector3(7, 0, 0)},
	], "Seed editor shrink key")
	timeline.request_duration(4.0)
	await get_tree().process_frame
	_check(editor._overlay.has_modal(),
		"the editor opens its confirmation sheet for a destructive shrink")
	_check(absf(doc.duration - 8.0) <= 0.001,
		"the open confirmation leaves the document untouched")
	editor._overlay.close_modal()
	await get_tree().process_frame
	_check(absf(doc.duration - 8.0) <= 0.001,
		"cancelling the confirmation keeps the old duration")
	if timeline.has_method("duration_preview"):
		_check(absf(timeline.duration_preview() - 8.0) <= 0.001,
			"cancelling clears the duration preview")
	_check(absf(timeline._duration_field.value - 8.0) <= 0.001,
		"cancelling restores the duration field")

	var history_before: int = doc._undo_stack.size()
	var keys_before: int = doc.get_channel_keys(id, "position").size()
	timeline.request_duration(4.0)
	await get_tree().process_frame
	_check(editor._overlay.has_modal(), "the second shrink asks again")
	if editor._overlay.has_modal():
		var footer: Node = editor._overlay._footer
		var confirm_button: Button = null
		for child in footer.get_children():
			var button := child as Button
			if button != null and button.text == "Shorten":
				confirm_button = button
				break
		_check(confirm_button != null, "the confirmation exposes the Shorten action")
		if confirm_button != null:
			confirm_button.pressed.emit()
			await get_tree().process_frame
			await get_tree().process_frame
	_check(absf(doc.duration - 4.0) <= 0.001,
		"confirming the sheet applies the duration")
	_check(doc.get_channel_keys(id, "position").size() == keys_before - 1,
		"confirming the sheet deletes the out-of-range key")
	_check(doc._undo_stack.size() == history_before + 1,
		"the confirmed shrink is exactly one undo entry")
	doc.undo()
	await get_tree().process_frame
	_check(absf(doc.duration - 8.0) <= 0.001
		and doc.get_channel_keys(id, "position").size() == keys_before,
		"one undo restores the duration and the key")
	main.queue_free()
	await get_tree().process_frame
