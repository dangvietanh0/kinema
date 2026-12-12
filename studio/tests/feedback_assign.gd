extends Control
## Task 11 suite: assign saved graphs to the resolved Scene timeline target.
##
## The resolver order is binding: live selected span, then the segment under
## the playhead, then the nearest record segment (interval distance, earlier
## start wins ties), then an exact reason. The picker captures that target when
## it opens, lists every saved graph, and applies through the one Document path
## so one apply is exactly one undo.
##
## One assertion per line, real document state only. The suite ends with
## `SUITE RESULT: PASS` and quits 0; any failure prints `ASSIGN FAIL` and exits 1.

const DocumentScript = preload("res://src/core/document.gd")
const SavedGraphsPanelScene = preload("res://src/ui/scenes/saved_graphs_panel.tscn")

const NO_GRAPHS_REASON := "No saved graphs. Save one in the Graph Editor."
const NO_OBJECT_REASON := "Select an object first."
const NO_SEGMENTS_REASON := "The channel has no segments."
const PICKER_EMPTY_SUB := "Save a curve in the Graph Editor, then assign it here."

var _failures: Array[String] = []
var _checks := 0


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("ASSIGN OK: " + message)
	else:
		_failures.append(message)
		printerr("ASSIGN FAIL: " + message)


func _ready() -> void:
	await get_tree().process_frame
	await _test_resolver_order_and_reasons()
	await _test_playhead_assignment_and_one_undo()
	await _test_picker_empty_and_card_state()
	await _test_picker_close_paths()
	await _test_failed_apply()
	await _test_cross_object_channel_apply()
	await _test_save_reload()
	_finish()


func _finish() -> void:
	if _failures.is_empty():
		print("SUITE RESULT: PASS (%d checks)" % _checks)
		get_tree().quit(0)
	else:
		printerr("SUITE RESULT: FAIL (%d failures of %d checks)"
			% [_failures.size(), _checks])
		get_tree().quit(1)


# -------------------------------------------------------------------------
# Fixtures
# -------------------------------------------------------------------------

func _boot_main(width: int, height: int) -> Control:
	get_window().size = Vector2i(width, height)
	await get_tree().process_frame
	var packed: PackedScene = load("res://src/app/main.tscn")
	var main: Control = packed.instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	main._on_new_project_requested("Assign Suite", "blank")
	for _i in 4:
		await get_tree().process_frame
	main._editor._overlay.clear_toast()
	return main


func _enter_scene(editor) -> void:
	editor.set_workspace("scene")
	editor._set_timeline_expanded(true)
	for _i in 3:
		await get_tree().process_frame


## One object with two real record segments (0→1 and 2→3) and the saved graph
## captured before the target is re-baked to a visibly different cubic.
func _seed(editor, with_graph := true, second_graph := false) -> Dictionary:
	var doc = editor.doc
	var obj: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_fps(30)
	doc.set_duration(12.0)
	doc.set_selection(obj)
	doc.apply_key_edits(obj, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
		{"index": -1, "time": 2.0, "value": Vector3(20, 0, 0)},
		{"index": -1, "time": 3.0, "value": Vector3(30, 0, 0)},
	], "Seed assign keys")
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	doc.bake_cubic_segment(obj, "position", 2.0, 3.0, 0.8, 0.2, 0.2, 0.8)
	var saved: Dictionary = {}
	var second: Dictionary = {}
	if with_graph:
		saved = doc.save_curve_graph("Assign target", obj, "position", 0.0, 1.0)
		if second_graph:
			second = doc.save_curve_graph("Assign second", obj, "position", 2.0, 3.0)
	# A different prior shape at the playhead target so one undo is visible.
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.42, 0.0, 0.58, 1.0)
	return {
		"doc": doc,
		"object": obj,
		"saved_id": str(saved.get("id", "")),
		"second_id": str(second.get("id", "")),
	}


func _resolve(editor) -> Dictionary:
	if not editor.has_method("resolve_assign_target"):
		return {}
	var value: Variant = editor.call("resolve_assign_target")
	return value if value is Dictionary else {}


func _history(doc) -> int:
	if not doc.has_method("history_size"):
		return -1
	return int(doc.call("history_size"))


func _picker_target(editor) -> Dictionary:
	var value: Variant = editor.get("_graph_picker_target")
	return value if value is Dictionary else {}


func _open_picker(editor) -> bool:
	var value: Variant = editor.open_graph_picker()
	return value is bool and bool(value)


func _apply_button(card) -> Button:
	if card.has_method("apply_button"):
		return card.call("apply_button") as Button
	return card.select_button() as Button


# -------------------------------------------------------------------------
# Resolver order and exact disabled reasons
# -------------------------------------------------------------------------

func _test_resolver_order_and_reasons() -> void:
	print("ASSIGN STEP: resolver order and reasons")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	await _enter_scene(editor)
	var fixture := _seed(editor, false)
	var obj: String = fixture["object"]
	_check(editor.has_method("resolve_assign_target"),
		"Editor exposes resolve_assign_target()")
	_check(doc.has_method("history_size"),
		"Document exposes the read-only history size")
	_check(editor._timeline.has_method("set_assign_state_resolver")
			and editor._timeline.has_method("refresh_assign_state"),
		"Timeline exposes the assign resolver hook and refresh")

	# The library guard precedes the object guard.
	doc.set_selection("")
	await get_tree().process_frame
	var no_graphs := _resolve(editor)
	_check(not bool(no_graphs.get("ok", true)),
		"no saved graphs resolves no target")
	_check(str(no_graphs.get("reason", "")) == NO_GRAPHS_REASON,
		"the library guard comes before the object guard")
	_check(str(no_graphs.get("source", "")) == "",
		"a refused target carries no source")
	_check(editor._timeline.assign_button().disabled,
		"no saved graphs disables the timeline Assign control")
	_check(editor._timeline.assign_button().tooltip_text == NO_GRAPHS_REASON,
		"the timeline states the exact library reason")
	_check(editor._transport_bar.assign_button().disabled
			and editor._transport_bar.assign_button().tooltip_text
				== NO_GRAPHS_REASON,
		"the shell transport states the same library reason")
	# Pressing Assign must refuse, mount nothing and state the exact reason.
	_check(not _open_picker(editor),
		"the picker refuses to open without a saved graph")
	_check(editor._graph_picker == null and not editor._graph_picker_open,
		"the refused picker mounts no overlay")
	_check(editor._overlay.toast_text() == NO_GRAPHS_REASON,
		"the refusal toasts the exact no-graphs reason")

	doc.save_curve_graph("Assign target", obj, "position", 0.0, 1.0)
	await get_tree().process_frame
	_check(str(_resolve(editor).get("reason", "")) == NO_OBJECT_REASON,
		"a saved graph moves the guard to the selected object")
	_check(editor._timeline.assign_button().disabled
			and editor._timeline.assign_button().tooltip_text == NO_OBJECT_REASON,
		"a library change refreshes the disabled reason")

	doc.set_selection(obj)
	editor._timeline.set_channel("rotation")
	await get_tree().process_frame
	_check(str(_resolve(editor).get("reason", "")) == NO_SEGMENTS_REASON,
		"an object without channel segments states the exact reason")
	_check(editor._timeline.assign_button().disabled,
		"an empty channel keeps Assign disabled")
	editor._timeline.set_channel("position")
	doc.seek(0.5)
	await get_tree().process_frame

	# Resolving repeatedly never selects, seeks, bakes or writes history.
	var history_before := _history(doc)
	var selection_before: String = doc.selected_id
	var time_before: float = doc.current_time
	var span_before: Dictionary = editor._timeline.selected_span().duplicate(true)
	var record_before: Dictionary = doc.curve_segment_at(obj, "position", 0.0).duplicate(true)
	for _i in 3:
		var ignored := _resolve(editor)
	_check(_history(doc) == history_before
			and doc.selected_id == selection_before
			and is_equal_approx(doc.current_time, time_before)
			and editor._timeline.selected_span() == span_before
			and doc.curve_segment_at(obj, "position", 0.0) == record_before,
		"resolve_assign_target is read-only")

	editor._sync_assign_state()
	var playhead := _resolve(editor)
	_check(str(playhead.get("source", "")) == "playhead",
		"the playhead segment is the second fallback")
	_check(is_equal_approx(float(playhead.get("start", -1.0)), 0.0)
			and is_equal_approx(float(playhead.get("end", -1.0)), 1.0),
		"the playhead target carries the real span")
	_check(not editor._timeline.assign_button().disabled,
		"a playhead target enables the timeline Assign control")
	_check(not editor._transport_bar.assign_button().disabled,
		"a playhead target enables the shell Assign control")
	_check(editor._timeline.assign_button().tooltip_text == "Assign graph",
		"an enabled Assign control names the action")

	# A live selected span wins even when the playhead is elsewhere.
	editor.select_graph_context(obj, "position", {"start": 0.0, "end": 1.0})
	doc.seek(2.5)
	await get_tree().process_frame
	var selected := _resolve(editor)
	_check(str(selected.get("source", "")) == "selection",
		"the selected span wins over the playhead")
	_check(is_equal_approx(float(selected.get("start", -1.0)), 0.0),
		"the selected span keeps its real start")
	editor._sync_assign_state()
	_check(not editor._timeline.assign_button().disabled,
		"the selection resolver is not overwritten by a span-only sync")

	# Clearing the selection falls back to the playhead.
	editor._timeline.select_span({})
	doc.seek(2.5)
	await get_tree().process_frame
	var playhead_late := _resolve(editor)
	_check(str(playhead_late.get("source", "")) == "playhead"
			and is_equal_approx(float(playhead_late.get("start", -1.0)), 2.0),
		"clearing the selection falls back to the playhead segment")
	editor._sync_assign_state()
	_check(not editor._timeline.assign_button().disabled,
		"the playhead fallback survives the editor sync pass")

	# Beyond the last key the resolver uses interval distance, never a span.
	doc.seek(5.0)
	await get_tree().process_frame
	_check(doc.segment_span_at(obj, "position", 5.0).is_empty(),
		"no segment contains a playhead beyond the last key")
	var nearest := _resolve(editor)
	_check(str(nearest.get("source", "")) == "nearest",
		"beyond the last key resolves the nearest segment")
	_check(is_equal_approx(float(nearest.get("start", -1.0)), 2.0)
			and is_equal_approx(float(nearest.get("end", -1.0)), 3.0),
		"the nearest target is the real closest segment")

	# Equal interval distance chooses the earlier start. The tie fixture has
	# real records only, so the midpoint cannot be a fabricated plain span.
	var tie_obj: String = doc.add_primitive("box", Vector3(4, 0, 0))
	doc.apply_key_edits(tie_obj, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(1, 0, 0)},
	], "Seed tie keys")
	doc.bake_cubic_segment(tie_obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var base: Dictionary = doc.curve_segment_at(tie_obj, "position", 0.0).duplicate(true)
	var later: Dictionary = base.duplicate(true)
	later["start"] = 2.0
	later["end"] = 3.0
	doc.set_curve_segments([base, later])
	doc.set_selection(tie_obj)
	doc.seek(1.5)
	await get_tree().process_frame
	_check(doc.segment_span_at(tie_obj, "position", 1.5).is_empty(),
		"the tie fixture has no containing segment")
	var tie := _resolve(editor)
	_check(str(tie.get("source", "")) == "nearest"
			and is_equal_approx(float(tie.get("start", -1.0)), 0.0),
		"equal interval distances choose the earlier start")
	doc.seek(4.0)
	await get_tree().process_frame
	var farther := _resolve(editor)
	_check(str(farther.get("source", "")) == "nearest"
			and is_equal_approx(float(farther.get("start", -1.0)), 2.0),
		"the nearest fallback is deterministic past the last key")
	main.queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# Playhead target, picker listing, captured target and one undo
# -------------------------------------------------------------------------

func _test_playhead_assignment_and_one_undo() -> void:
	print("ASSIGN STEP: playhead target and one undo")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	await _enter_scene(editor)
	var fixture := _seed(editor, true, true)
	var obj: String = fixture["object"]
	var saved_id: String = fixture["saved_id"]
	doc.set_selection(obj)
	editor._timeline.set_channel("position")
	doc.seek(0.5)
	await get_tree().process_frame
	editor._sync_assign_state()
	_check(str(_resolve(editor).get("source", "")) == "playhead",
		"the picker target is resolved from the playhead")
	_check(not editor._timeline.assign_button().disabled,
		"a saved library plus a resolved target enables Assign")

	var opened := _open_picker(editor)
	_check(opened, "the picker opens for the playhead target")
	await get_tree().process_frame
	var picker = editor._workspace_panel.content()
	if picker == null or not picker.has_method("card_count"):
		_check(false, "the picker host mounts the saved-graph panel")
		main.queue_free()
		await get_tree().process_frame
		return
	_check(editor._workspace_panel.state_title() == "Assign graph",
		"the picker host shows the Assign graph header")
	_check(editor._workspace_panel.mode()
			== editor._workspace_panel.Mode.OVERLAY,
		"the picker opens in the Scene overlay host")
	_check(picker.card_count() == doc.animation_system.graphs().size(),
		"the picker lists every saved graph")
	_check(picker.card_count() == 2, "both saved graphs are in the picker")
	var card = picker.card(saved_id)
	_check(card != null, "the picker exposes the saved card")
	if card == null:
		main.queue_free()
		await get_tree().process_frame
		return
	_check(card.has_method("apply_button"),
		"GraphCard exposes the existing select target as apply_button()")
	var apply: Button = _apply_button(card)
	_check(apply.text == "Apply", "the picker card action is labelled Apply")
	_check(apply.custom_minimum_size.y >= 44.0,
		"the picker Apply action keeps a 44 dp target")
	_check(not apply.disabled, "a captured target enables the card Apply action")

	var captured := _picker_target(editor)
	_check(str(captured.get("source", "")) == "playhead"
			and is_equal_approx(float(captured.get("start", -1.0)), 0.0)
			and is_equal_approx(float(captured.get("end", -1.0)), 1.0),
		"the picker captures the resolved target when it opens")

	var history_before := _history(doc)
	# Move the playhead after the capture; the apply must stay on the capture.
	doc.seek(2.5)
	await get_tree().process_frame
	_check(not apply.disabled,
		"the captured target keeps the Apply action tappable after a seek")
	# Drive the real tap path: button pressed -> card selected -> picker apply.
	apply.pressed.emit()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(editor._workspace_panel.mode()
			== editor._workspace_panel.Mode.HIDDEN,
		"a successful apply closes the picker")
	_check(_picker_target(editor).is_empty(),
		"a successful apply clears the captured target")
	_check(_history(doc) == history_before + 1,
		"one committed apply writes exactly one history entry")
	var applied: Dictionary = doc.curve_segment_at(obj, "position", 0.0)
	_check(absf(float(applied.get("x1", -1.0)) - 0.2) < 0.000001,
		"the graph was applied to the captured playhead segment")
	var untouched: Dictionary = doc.curve_segment_at(obj, "position", 2.0)
	_check(absf(float(untouched.get("x1", -1.0)) - 0.8) < 0.000001,
		"a moved playhead does not retarget the captured apply")

	doc.undo()
	await get_tree().process_frame
	var restored: Dictionary = doc.curve_segment_at(obj, "position", 0.0)
	_check(_history(doc) == history_before,
		"one undo removes the single apply entry")
	_check(absf(float(restored.get("x1", -1.0)) - 0.42) < 0.000001,
		"one undo restores the source segment")
	_check(editor._timeline.selected_span().is_empty(),
		"the resolver never fabricates a transient selection")
	main.queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# Picker empty state and apply-enabled forwarding
# -------------------------------------------------------------------------

func _test_picker_empty_and_card_state() -> void:
	print("ASSIGN STEP: picker empty state and card state")
	var doc = DocumentScript.new()
	add_child(doc)
	doc.new_project("Picker Empty", "blank")
	var library = SavedGraphsPanelScene.instantiate()
	add_child(library)
	await get_tree().process_frame
	library.setup(doc)
	await get_tree().process_frame
	_check(library.has_method("set_apply_enabled"),
		"SavedGraphsPanel forwards the apply-enabled state")
	_check(library.has_method("set_empty_text")
			and library.has_method("empty_sub_text"),
		"SavedGraphsPanel exposes the empty text contract")
	if library.has_method("set_empty_text"):
		library.set_empty_text("No saved graphs", "Custom empty hint")
		_check(library.empty_text() == "No saved graphs"
				and library.empty_sub_text() == "Custom empty hint",
			"set_empty_text updates the title and sub-label")

	library.set_picker_mode(true)
	_check(library.is_picker_mode(), "the panel enters picker mode")
	_check(library.empty_visible(), "an empty library shows the empty state")
	_check(library.empty_text() == "No saved graphs",
		"the picker empty title is exact")
	if library.has_method("empty_sub_text"):
		_check(library.empty_sub_text() == PICKER_EMPTY_SUB,
			"the picker empty sub-label is exact")
	else:
		_check(false, "the picker empty sub-label is exact")

	var obj: String = doc.add_primitive("box", Vector3.ZERO)
	doc.apply_key_edits(obj, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(5, 0, 0)},
	], "Seed picker keys")
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var saved := doc.save_curve_graph("Picker card", obj, "position", 0.0, 1.0)
	await get_tree().process_frame
	_check(not library.empty_visible(), "a saved graph hides the empty state")
	var card = library.card(str(saved.get("id", "")))
	_check(card != null, "the picker keeps the real card")
	if card != null:
		var apply: Button = _apply_button(card)
		_check(card.has_method("apply_button"),
			"the card exposes the apply action")
		_check(apply.text == "Apply",
			"picker mode relabels the select target Apply")
		_check(apply.custom_minimum_size.y >= 44.0,
			"the relabeled Apply keeps a 44 dp target")
		_check(apply.disabled,
			"a picker card without a captured target starts disabled")
		if library.has_method("set_apply_enabled"):
			library.set_apply_enabled(true, "")
			_check(not apply.disabled,
				"the panel forwards a captured target to every card")
			library.set_apply_enabled(false, NO_OBJECT_REASON)
			_check(apply.disabled and apply.tooltip_text == NO_OBJECT_REASON,
				"the panel forwards the disabled reason to every card")
		else:
			_check(false, "the panel forwards a captured target to every card")
	library.queue_free()
	await get_tree().process_frame
	doc.queue_free()


# -------------------------------------------------------------------------
# Every close path restores the previous Scene overlay
# -------------------------------------------------------------------------

func _test_picker_close_paths() -> void:
	print("ASSIGN STEP: picker close paths")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	await _enter_scene(editor)
	var fixture := _seed(editor, true)
	var obj: String = fixture["object"]
	doc.set_selection(obj)
	doc.seek(0.5)
	await get_tree().process_frame
	editor._toggle_scene_panel("scene")
	await get_tree().process_frame
	var host = editor._workspace_panel
	_check(host.mode() == host.Mode.OVERLAY and host.content() != null,
		"the Scene tree overlay opens before the picker")
	var tree_content: Control = host.content()
	var history_before := _history(doc)

	_check(_open_picker(editor), "the picker opens over the Scene overlay")
	await get_tree().process_frame
	if host.content() == null or host.content() == tree_content:
		_check(false, "the picker takes over the Scene overlay host")
		main.queue_free()
		await get_tree().process_frame
		return
	_check(host.content() != tree_content,
		"the picker takes over the Scene overlay host")
	host.close_button().pressed.emit()
	await get_tree().process_frame
	_check(host.mode() == host.Mode.OVERLAY and host.content() == tree_content,
		"the picker header restores the previous Scene overlay")
	_check(_history(doc) == history_before,
		"the picker header closes without mutation")
	_check(_picker_target(editor).is_empty(),
		"the header close clears the captured target")

	_check(_open_picker(editor), "the picker reopens for the scrim case")
	await get_tree().process_frame
	var scrim_click := InputEventMouseButton.new()
	scrim_click.button_index = MOUSE_BUTTON_LEFT
	scrim_click.pressed = true
	host.call("_on_scrim_input", scrim_click)
	await get_tree().process_frame
	_check(host.mode() == host.Mode.OVERLAY and host.content() == tree_content,
		"the picker scrim restores the previous Scene overlay")
	_check(_history(doc) == history_before,
		"the picker scrim closes without mutation")

	_check(_open_picker(editor), "the picker reopens for the Back case")
	await get_tree().process_frame
	var handled: bool = editor.handle_back()
	await get_tree().process_frame
	_check(handled and host.mode() == host.Mode.OVERLAY
			and host.content() == tree_content
			and editor.workspace() == "scene",
		"Android Back closes the picker first and restores the overlay")
	_check(_history(doc) == history_before,
		"Back closes the picker without mutation")
	main.queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# A refused apply keeps the picker open and writes nothing
# -------------------------------------------------------------------------

func _test_failed_apply() -> void:
	print("ASSIGN STEP: failed apply")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	await _enter_scene(editor)
	var fixture := _seed(editor, true)
	var obj: String = fixture["object"]
	doc.set_selection(obj)
	doc.seek(0.5)
	await get_tree().process_frame
	_check(_open_picker(editor), "the picker opens for the failure case")
	await get_tree().process_frame
	var picker = editor._workspace_panel.content()
	if picker == null or not picker.has_method("card_count"):
		_check(false, "the failure-case picker is mounted")
		main.queue_free()
		await get_tree().process_frame
		return
	var history_before := _history(doc)
	picker.emit_signal("graph_selected", "graph_missing")
	await get_tree().process_frame
	_check(editor._workspace_panel.mode()
			== editor._workspace_panel.Mode.OVERLAY
			and editor._workspace_panel.content() == picker,
		"a failed apply keeps the picker open")
	_check(doc.last_error == "The saved graph no longer exists.",
		"a failed apply records the document reason")
	_check(editor._overlay.toast_text() == doc.last_error,
		"a failed apply shows the document reason")
	_check(_history(doc) == history_before,
		"a failed apply writes no history")
	editor.close_graph_picker()
	await get_tree().process_frame
	main.queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# Saved graphs are object/channel agnostic
# -------------------------------------------------------------------------

func _test_cross_object_channel_apply() -> void:
	print("ASSIGN STEP: cross object and channel apply")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	await _enter_scene(editor)
	var fixture := _seed(editor, true)
	var saved_id: String = fixture["saved_id"]
	var other: String = doc.add_primitive("box", Vector3(6, 0, 0))
	doc.apply_key_edits(other, "rotation", [
		{"index": -1, "time": 0.0, "value": Quaternion.IDENTITY},
		{"index": -1, "time": 1.0, "value": Quaternion(Vector3.UP, PI / 2.0)},
	], "Seed rotation keys")
	doc.bake_cubic_segment(other, "rotation", 0.0, 1.0, 0.9, 0.1, 0.1, 0.9)
	doc.set_selection(other)
	editor._timeline.set_channel("rotation")
	doc.seek(0.5)
	await get_tree().process_frame
	var resolved := _resolve(editor)
	_check(str(resolved.get("source", "")) == "playhead"
			and str(resolved.get("channel", "")) == "rotation",
		"the resolver honors the visible channel")
	_check(_open_picker(editor), "the picker opens for another object/channel")
	await get_tree().process_frame
	var picker = editor._workspace_panel.content()
	if picker == null or not picker.has_method("card_count"):
		_check(false, "the cross-object picker is mounted")
		main.queue_free()
		await get_tree().process_frame
		return
	var history_before := _history(doc)
	var apply_card = picker.card(saved_id)
	_check(apply_card != null, "the cross-object picker exposes the saved card")
	if apply_card == null:
		main.queue_free()
		await get_tree().process_frame
		return
	var apply: Button = _apply_button(apply_card)
	_check(not apply.disabled, "the cross-object Apply action is tappable")
	apply.pressed.emit()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(_history(doc) == history_before + 1,
		"a cross-object apply is one undo entry")
	var applied: Dictionary = doc.curve_segment_at(other, "rotation", 0.0)
	_check(absf(float(applied.get("x1", -1.0)) - 0.2) < 0.000001,
		"a graph saved from another object and channel applies")
	doc.undo()
	await get_tree().process_frame
	var restored: Dictionary = doc.curve_segment_at(other, "rotation", 0.0)
	_check(absf(float(restored.get("x1", -1.0)) - 0.9) < 0.000001,
		"one undo restores the other object's segment")
	main.queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# Save/reload retains the assignment; the live document still undoes once
# -------------------------------------------------------------------------

func _test_save_reload() -> void:
	print("ASSIGN STEP: save and reload")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	await _enter_scene(editor)
	var fixture := _seed(editor, true)
	var obj: String = fixture["object"]
	var saved_id: String = fixture["saved_id"]
	doc.set_selection(obj)
	doc.seek(0.5)
	await get_tree().process_frame
	var history_before := _history(doc)
	_check(_open_picker(editor), "the picker opens for the reload case")
	await get_tree().process_frame
	var picker = editor._workspace_panel.content()
	if picker == null or not picker.has_method("card_count"):
		_check(false, "the reload-case picker is mounted")
		main.queue_free()
		await get_tree().process_frame
		return
	var apply_card = picker.card(saved_id)
	_check(apply_card != null, "the reload-case picker exposes the saved card")
	if apply_card == null:
		main.queue_free()
		await get_tree().process_frame
		return
	var apply: Button = _apply_button(apply_card)
	_check(not apply.disabled, "the reload-case Apply action is tappable")
	apply.pressed.emit()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(_history(doc) == history_before + 1,
		"the reload fixture applies in one entry")
	var data: Dictionary = doc.to_data()
	var loaded = DocumentScript.new()
	add_child(loaded)
	_check(loaded.load_project(data.duplicate(true)),
		"a project with an applied graph reloads")
	var reloaded: Dictionary = loaded.curve_segment_at(obj, "position", 0.0)
	_check(absf(float(reloaded.get("x1", -1.0)) - 0.2) < 0.000001,
		"save/reload retains the assigned shape")
	loaded.queue_free()
	doc.undo()
	await get_tree().process_frame
	_check(_history(doc) == history_before,
		"one undo still reverses the assignment")
	main.queue_free()
	await get_tree().process_frame
