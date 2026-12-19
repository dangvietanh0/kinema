extends Control
## Motion tracking (beta) UI: the Beta features setting, the Project menu
## entry, the tracking workspace (clip import, add / drag / detect markers,
## tracking jobs, solve, orientation tabs, undo, compact layout, Back).

const MainScene = preload("res://src/app/main.tscn")
const Features = preload("res://src/core/features.gd")

var _failures: Array[String] = []
var _oks := 0
var _root := ""
var _saved_pref: Variant = false


func _check(condition: bool, message: String) -> void:
	if condition:
		_oks += 1
		print("TRACKING UI OK: " + message)
	else:
		_failures.append(message)
		printerr("TRACKING UI FAIL: " + message)


func _ready() -> void:
	_root = ProjectSettings.globalize_path("user://tracking_ui_tests")
	_saved_pref = Prefs.get_value(Features.PREF_MOTION_TRACKING, false)
	Prefs.set_value(Features.PREF_MOTION_TRACKING, false)
	var main: Control = MainScene.instantiate()
	add_child(main)
	await _frames(2)
	main._on_new_project_requested("Tracking UI", "study")
	await _frames(3)
	var editor = main._editor
	_check(editor != null, "editor opened")
	if editor != null:
		await _run(editor)
	Prefs.set_value(Features.PREF_MOTION_TRACKING, _saved_pref)
	_remove_tree(_root)
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("TRACKING UI %s (%d OK, %d FAIL)" % [status, _oks, _failures.size()])
	for failure in _failures:
		printerr("  - " + failure)
	get_tree().quit(0 if _failures.is_empty() else 1)


func _frames(n: int) -> void:
	for _i in range(n):
		await get_tree().process_frame


func _run(editor) -> void:
	var doc = editor.doc
	# --- Off by default: no menu entry, opening refuses with a hint.
	_check(not Features.motion_tracking_enabled(), "motion tracking is off by default")
	editor._open_project_menu(editor._workspace_bar.action_button("menu"))
	await _frames(1)
	_check(_button_with_text(editor._project_menu, "Motion tracking (beta)") == null, "the Project menu has no tracking entry while the beta is off")
	editor._close_menus()
	_check(not editor.open_tracking_workspace(), "the workspace refuses to open while the beta is off")

	# --- Settings > Beta features.
	editor._open_settings("beta")
	await _frames(2)
	var panel = editor._settings_panel
	_check(panel.categories().has("beta"), "Settings lists Beta features")
	_check(panel.active_category() == "beta", "Settings opens on Beta features")
	var labels := _label_texts(editor._overlay)
	_check(labels.has("Beta features") and labels.has("Motion tracking"), "the Beta page shows the Motion tracking switch")
	panel.set_option(Features.PREF_MOTION_TRACKING, true)
	_check(Features.motion_tracking_enabled(), "the switch turns motion tracking on")
	editor._overlay.close_modal()
	await _frames(1)
	editor._open_project_menu(editor._workspace_bar.action_button("menu"))
	await _frames(1)
	_check(_button_with_text(editor._project_menu, "Motion tracking (beta)") != null, "the Project menu offers Motion tracking (beta)")
	editor._close_menus()

	# --- Open the workspace: empty state without a clip.
	_check(editor.open_tracking_workspace(), "the workspace opens")
	await _frames(2)
	var ws = editor.tracking_workspace()
	_check(ws != null and ws.is_open() and ws.visible, "the workspace is visible")
	if ws == null:
		return
	_check(ws.get_index() < editor._overlay.get_index(), "the workspace sits below the overlay so sheets show above it")
	_check(editor._view.external_pause, "the 3D viewport behind the workspace stops drawing")
	_check(ws._empty.visible, "without a clip the workspace shows the empty state")
	ws.open_clip_sheet()
	await _frames(2)
	_check(editor._overlay.has_modal() and _button_with_text(editor._overlay, "Import image sequence…") != null, "Choose clip offers image-sequence import")
	editor._overlay.close_modal()
	await _frames(1)

	# --- Import an image sequence (exact pixel shifts of one texture).
	var paths := _write_sequence(_root.path_join("src"), 10)
	doc.project_dir = _root.path_join("project")
	DirAccess.make_dir_recursive_absolute(doc.project_dir)
	var imported: Dictionary = await ws.import_sequence(paths)
	await _frames(2)
	var ts = doc.tracking_system
	_check(bool(imported.get("ok", false)), "the workspace imports an image sequence")
	_check(ts.clip_id == str((imported.get("ref", {}) as Dictionary).get("id", "")) and ts.clip_id != "" and ws.view.clip_ok(), "the imported sequence becomes the tracking clip")
	_check(not ws._empty.visible, "the empty state hides once a clip is set")
	_check(int(ws._scrub.max_value) == 9, "the scrubber spans the clip's frames")
	_check(ws._clip_button.text.contains("10 frames"), "the clip button names the clip and its length")

	# --- Add mode: a tap places a marker; a drag moves and keys it.
	ws.size = Vector2(1280, 800)
	await _frames(2)
	ws._add_toggle.button_pressed = true
	_check(ws.view.add_mode, "Add mode follows the toggle")
	var tap_at: Vector2 = ws.view.to_screen(Vector2(0.5, 0.5))
	ws.view.tap(tap_at)
	await _frames(1)
	_check(ts.tracks.size() == 1 and ts.selected.size() == 1, "a tap in Add mode places a selected marker")
	var id: String = ts.active
	var before: Vector2 = ts.marker_at(id, 0)["position"]
	_check(before.distance_to(Vector2(0.5, 0.5)) < 0.01, "the marker lands where the tap was")
	var undo_before: int = doc.history_size() if doc.has_method("history_size") else -1
	ws.view._press(tap_at)
	ws.view._motion(tap_at + Vector2(30, 0), Vector2(30, 0))
	ws.view._motion(tap_at + Vector2(60, 10), Vector2(30, 10))
	ws.view._release(tap_at + Vector2(60, 10))
	await _frames(1)
	var moved: Vector2 = ts.marker_at(id, 0)["position"]
	_check(moved.x > before.x + 0.01, "dragging a marker moves it")
	doc.undo()
	await _frames(2)
	_check((ts.marker_at(id, 0)["position"] as Vector2).distance_to(before) < 1e-6, "one undo restores the whole drag")
	if undo_before >= 0:
		_check(doc.history_size() <= undo_before, "the drag was a single undo step")
	ws._add_toggle.button_pressed = false
	var empty_tap: Vector2 = ws.view.to_screen(Vector2(0.1, 0.1))
	ws.view.tap(empty_tap)
	_check(ts.selected.is_empty() and ts.tracks.size() == 1, "a tap on empty clip outside Add mode deselects")

	# --- Detect features (job) adds selected tracks.
	ws.set_frame(0)
	ts.set_setting("detect", "max_count", 16)
	ts.set_setting("detect", "min_distance", 30)
	_check(ws.detect_features(), "Detect starts a job")
	_check(ws.busy() and ws.view.locked, "the clip view is read-only while a job runs")
	await ws.wait_job()
	await _frames(1)
	_check(ts.tracks.size() >= 9, "Detect adds tracks (%d)" % ts.tracks.size())
	_check(not ws.busy() and not ws.view.locked, "the view unlocks after the job")

	# --- Track forward to the end, then undo.
	ts.select_all(true)
	_check(ws.track_selected(1, true), "Track forward starts a job")
	await ws.wait_job()
	await _frames(1)
	var reached := 0
	for t in ts.tracks:
		var m: Dictionary = ts.marker_at(str(t["id"]), 9)
		if not m.is_empty() and not bool(m["disabled"]):
			reached += 1
	_check(reached >= ts.tracks.size() - 2, "tracks follow the shift to the last frame (%d of %d)" % [reached, ts.tracks.size()])
	_check(ts.current_frame == 9 and int(ws._scrub.value) == 9, "the view follows the tracked frame")
	_check(ws.message().contains("end of the clip"), "the status reports where tracking stopped")
	var any_id := str(ts.tracks[1]["id"])
	var shifted: Dictionary = ts.marker_at(any_id, 9)
	var start: Dictionary = ts.marker_at(any_id, 0)
	if not shifted.is_empty():
		var shift_px: Vector2 = ((shifted["position"] as Vector2) - (start["position"] as Vector2)) * Vector2(240, 180)
		_check(shift_px.distance_to(Vector2(-18, -9)) < 0.5, "the tracked shift matches the clip (%.2f, %.2f)" % [shift_px.x, shift_px.y])
	doc.undo()
	await _frames(2)
	_check(ts.marker_at(any_id, 9).is_empty(), "undo removes the tracked markers")
	doc.redo()
	await _frames(2)
	_check(not ts.marker_at(any_id, 9).is_empty(), "redo brings them back")

	await _shot("TRK_SHOT")
	# --- Cancel a tracking job.
	ws.set_frame(0)
	ts.clear_path(ts.track_ids(), 0, "after")
	ts.select_all(true)
	ws.track_selected(1, true)
	ws.cancel_job()
	await ws.wait_job()
	_check(not ws.busy(), "a cancelled job ends")

	# --- Tabs build; solve (a pure image shift is a panning tripod shot).
	ts.select_all(true)
	ws.track_selected(1, true)
	await ws.wait_job()
	ws.set_tab("solve")
	await _frames(1)
	_check(_button_with_text(ws._side, "Solve camera motion") != null, "the Solve tab offers Solve camera motion")
	ts.set_setting("solver", "tripod", true)
	_check(ws.solve_camera(), "Solve starts a job")
	await ws.wait_job()
	await _frames(2)
	_check(ws.message() != "", "the solve reports a result")
	if ts.has_solve():
		_check(_label_texts(ws._side).any(func(t: String) -> bool: return t.begins_with("Solve error")), "a solved camera shows its error")
	ws.set_tab("scene")
	await _frames(1)
	_check(_button_with_text(ws._side, "Set up tracking scene") != null, "the Scene tab offers Set up tracking scene")
	_check(_button_with_text(ws._side, "Floor") != null, "the Scene tab offers the orientation tools")
	ws.set_tab("track")
	await _frames(1)
	_check(_button_with_text(ws._side, "Detect") != null, "the Track tab offers Detect")
	_check(ws._side.find_child("Toggle_Validate_(stop_when_unsure)", true, false) != null, "the Track tab exposes the validation switch")

	# --- Track settings apply to the selection.
	ts.select([str(ts.tracks[0]["id"])])
	await _frames(1)
	var model_choice: OptionButton = ws._side.find_child("Choice_Motion_model", true, false)
	_check(model_choice != null, "the motion model choice is shown")
	if model_choice != null:
		model_choice.select(4)
		model_choice.item_selected.emit(4)
		await _frames(1)
		_check(str(ts.tracks[0]["settings"]["motion_model"]) == "affine", "the motion model applies to the selected track")

	# --- Compact layout: the panel moves below the clip.
	ws.size = Vector2(412, 860)
	await _frames(2)
	_check(ws._body is VBoxContainer, "a phone-width workspace stacks the panel under the clip")
	await _shot("TRK_SHOT_PHONE")
	ws.size = Vector2(1280, 800)
	await _frames(2)
	_check(ws._body is HBoxContainer, "a wide workspace puts the panel beside the clip")

	# --- Back closes it; turning the beta off closes it too.
	_check(editor.handle_back() and not ws.is_open(), "Back closes the workspace")
	_check(not editor._view.external_pause, "closing the workspace resumes the 3D viewport")
	_check(editor.open_tracking_workspace(), "the workspace reopens")
	await _frames(1)
	_check(ts.tracks.size() > 0 and ws.view.clip_ok(), "reopening keeps the clip and tracks")
	editor._open_settings("beta")
	await _frames(1)
	editor._settings_panel.set_option(Features.PREF_MOTION_TRACKING, false)
	await _frames(1)
	_check(not ws.is_open(), "turning the beta off closes the workspace")
	editor._overlay.close_modal()
	await _frames(1)


## With TRK_SHOT set (a windowed run), saves a screenshot for review.
func _shot(env: String) -> void:
	var path := OS.get_environment(env)
	if path == "" or DisplayServer.get_name() == "headless":
		return
	await _frames(4)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("TRACKING UI NOTE: screenshot " + path)


func _write_sequence(dir: String, count: int) -> PackedStringArray:
	DirAccess.make_dir_recursive_absolute(dir)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var base := Image.create(320, 240, false, Image.FORMAT_RGB8)
	base.fill(Color(0.5, 0.5, 0.5))
	for _i in range(260):
		var w := rng.randi_range(3, 14)
		var h := rng.randi_range(3, 14)
		var g := rng.randf()
		base.fill_rect(Rect2i(rng.randi_range(0, 310), rng.randi_range(0, 230), w, h), Color(g, g * 0.9, 1.0 - g))
	var paths := PackedStringArray()
	for i in range(count):
		var frame := base.get_region(Rect2i(20 + 2 * i, 20 + i, 240, 180))
		var path := dir.path_join("f_%d.png" % i)
		frame.save_png(path)
		paths.append(path)
	return paths


func _button_with_text(root: Node, text: String) -> Button:
	if root == null:
		return null
	for node in root.find_children("*", "Button", true, false):
		if (node as Button).text == text and (node as Button).is_visible_in_tree():
			return node
	return null


func _label_texts(root: Node) -> Array:
	var out: Array = []
	if root == null:
		return out
	for node in root.find_children("*", "Label", true, false):
		out.append((node as Label).text)
	return out


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for sub in dir.get_directories():
		_remove_tree(path.path_join(sub))
	for f in dir.get_files():
		dir.remove(f)
	DirAccess.remove_absolute(path)
