extends Control
## Diagnostics suite: the crash-safe session log, engine logger capture
## (prints, errors, warnings, other threads), events and context, heartbeat,
## stall watchdog, previous-session classification, rotation, the report ZIP
## and the Settings page.
##
## Fake sessions are written under user://diagnostics/sessions with ids that
## sort before any real one and are removed before the suite ends.

const SettingsPanelScript = preload("res://src/ui/settings_panel.gd")
const DiagUi = preload("res://src/ui/diag_ui.gd")
const FAKE_PREFIX := "00000000-0000"

var _failures: Array[String] = []
var _oks := 0
var _thread_done := false


func _check(condition: bool, message: String) -> void:
	if condition:
		_oks += 1
		print("DIAG OK: " + message)
	else:
		_failures.append(message)
		printerr("DIAG FAIL: " + message)


func _ready() -> void:
	await get_tree().process_frame
	_test_session_files()
	_test_capture()
	await _test_thread_capture()
	_test_events_and_context()
	_test_repeat_and_flood()
	await _test_watchdog()
	_test_classification()
	_test_previous_summary_and_notice()
	_test_rotation()
	_test_export()
	_test_settings_page()
	_cleanup_fakes()
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("DIAG %s (%d OK, %d FAIL)" % [status, _oks, _failures.size()])
	for failure in _failures:
		printerr("  - " + failure)
	get_tree().quit(0 if _failures.is_empty() else 1)


func _lines_containing(text: String, min_level: String = "D") -> Array:
	var out: Array = []
	for entry in Diag.recent_lines(min_level):
		if str(entry.get("line", "")).contains(text):
			out.append(entry)
	return out


func _test_session_files() -> void:
	print("DIAG STEP: session files")
	_check(Diag.enabled, "diagnostics recording is on")
	_check(Diag.session_id.ends_with("-p%d" % OS.get_process_id()), "the session id names this process")
	_check(FileAccess.file_exists(Diag.log_path()), "app.log exists")
	var session: Variant = JSON.parse_string(FileAccess.get_file_as_string(Diag.session_path.path_join("session.json")))
	_check(session is Dictionary, "session.json parses")
	if session is Dictionary:
		_check(str(session.get("app_version", "")) == Diag.APP_VERSION, "session.json records the app version")
		_check(int(session.get("pid", 0)) == OS.get_process_id(), "session.json records the pid")
		_check(str(session.get("engine", "")).begins_with("4."), "session.json records the engine version")
		_check(str(session.get("profile", "")).contains("Prodot"), "session.json records the graphics profile once autoloads are ready")
	_check(not FileAccess.file_exists(Diag.session_path.path_join("exit.json")), "a running session has no exit.json")
	_check(Diag.APP_VERSION == SettingsPanelScript.APP_VERSION, "Diag and Settings agree on the app version")
	var project_log: bool = bool(ProjectSettings.get_setting("debug/file_logging/enable_file_logging", false))
	_check(project_log, "engine file logging is on as a second channel")
	_check(bool(ProjectSettings.get_setting("debug/settings/gdscript/always_track_call_stacks", false)), "script call stacks are tracked in release builds")


func _test_capture() -> void:
	print("DIAG STEP: logger capture")
	print("diag-probe stdout line")
	printerr("diag-probe stderr line")
	push_warning("diag-probe warning")
	push_error("diag-probe error")
	var out := _lines_containing("diag-probe stdout line")
	_check(out.size() == 1 and str(out[0]["level"]) == "I", "print() is captured as info")
	var err := _lines_containing("diag-probe stderr line")
	_check(err.size() == 1 and str(err[0]["level"]) == "E", "printerr() is captured as an error")
	var warn := _lines_containing("diag-probe warning")
	_check(warn.size() == 1 and str(warn[0]["level"]) == "W", "push_warning() is captured as a warning")
	var error := _lines_containing("diag-probe error")
	_check(error.size() == 1 and str(error[0]["level"]) == "E", "push_error() is captured as an error")
	if error.size() == 1:
		_check(str(error[0]["line"]).contains("tests/diagnostics.gd"), "errors carry the script backtrace")
	var on_disk := FileAccess.get_file_as_string(Diag.log_path())
	_check(on_disk.contains("diag-probe error") and on_disk.contains("diag-probe stdout line"), "captured lines are already flushed to app.log")
	var problems: Array = Diag.stats()["problems"]
	_check(problems.any(func(p): return str(p).contains("diag-probe error")), "errors enter the problem trail")


func _test_thread_capture() -> void:
	print("DIAG STEP: other threads")
	var thread := Thread.new()
	thread.start(func() -> void:
		print("diag-probe from worker thread")
		push_error("diag-probe worker error")
	)
	thread.wait_to_finish()
	await get_tree().process_frame
	var lines := _lines_containing("diag-probe from worker thread")
	_check(lines.size() == 1, "a worker thread print is captured")
	if lines.size() == 1:
		_check(not str(lines[0]["line"]).contains("[main]"), "worker lines are tagged with their thread")
	_check(_lines_containing("diag-probe worker error").size() == 1, "a worker thread error is captured")


func _test_events_and_context() -> void:
	print("DIAG STEP: events and context")
	Diag.event("probe", "diag-event one", {"n": 3})
	var lines := _lines_containing("diag-event one")
	_check(lines.size() == 1 and str(lines[0]["level"]) == "N", "events are logged once, at event level")
	if lines.size() == 1:
		_check(str(lines[0]["line"]).contains("probe") and str(lines[0]["line"]).contains("{\"n\":3}"), "events carry category and data")
	_check(Diag.recent_events().any(func(e): return str(e).contains("diag-event one")), "events enter the trail")
	Diag.set_context("gpu_work", "live render")
	Diag.write_heartbeat()
	var state: Variant = JSON.parse_string(FileAccess.get_file_as_string(Diag.session_path.path_join("state.json")))
	_check(state is Dictionary and str(state.get("context", {}).get("gpu_work", "")) == "live render", "the heartbeat carries the context")
	_check(state is Dictionary and (state.get("events", []) as Array).any(func(e): return str(e).contains("diag-event one")), "the heartbeat carries the event trail")
	_check(state is Dictionary and state.has("memory") and state.has("fps"), "the heartbeat carries memory and frame data")
	_check(not FileAccess.file_exists(Diag.session_path.path_join("state.json.tmp")), "the heartbeat write is atomic (no tmp left)")
	Diag.set_context("gpu_work", "")
	_check(not Diag.get_context_snapshot().has("gpu_work"), "an empty value clears a context key")
	# The real hooks: Gfx render sessions and document edits.
	var before := Gfx.render_session
	Gfx.set_render_session("export")
	_check(str(Diag.get_context_snapshot().get("gpu_work", "")) == "export", "Gfx render sessions set the gpu_work context")
	Gfx.set_render_session(before)


func _test_repeat_and_flood() -> void:
	print("DIAG STEP: repeats and floods")
	for i in range(25):
		print("diag-repeat line")
	print("diag-after repeat")
	_check(_lines_containing("diag-repeat line").size() == 1, "identical consecutive lines are written once")
	_check(_lines_containing("repeated 10 times so far").size() >= 1, "a running repeat count is written")
	_check(_lines_containing("repeated 24 times").size() == 1, "the final repeat count is written when the line changes")
	var before := int(Diag.stats()["suppressed"])
	for i in range(Diag.SAME_KEY_LIMIT + 10):
		push_warning("diag-flood A")
		push_warning("diag-flood B")
	var after := int(Diag.stats()["suppressed"])
	_check(after - before >= 18, "a warning repeated past the limit is counted, not written")
	_check(_lines_containing("further copies are counted").size() >= 2, "the suppression is announced once per message")


func _test_watchdog() -> void:
	print("DIAG STEP: watchdog")
	for i in range(4):
		await get_tree().process_frame
	_check(Diag._wd_armed, "the watchdog switches to the short threshold once frames are flowing")
	_check(_lines_containing("first frame after").size() == 1, "the time to the first frame is logged")
	var saved := Diag.stall_msec
	Diag.stall_msec = 500
	await get_tree().process_frame
	OS.delay_msec(1400)
	var stalled := _lines_containing("main loop has not advanced", "S")
	_check(stalled.size() >= 1, "a blocked main loop is logged as a stall")
	if stalled.size() >= 1:
		_check(str(stalled[stalled.size() - 1]["line"]).contains("context"), "the stall line carries the context")
	var state: Variant = JSON.parse_string(FileAccess.get_file_as_string(Diag.session_path.path_join("state.json")))
	_check(state is Dictionary and bool(state.get("stalled", false)), "the watchdog marks state.json as stalled")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(_lines_containing("main loop resumed after").size() >= 1, "recovery is logged with the stall length")
	Diag.stall_msec = saved
	Diag.write_heartbeat()


func _fake_session(id: String, files: Dictionary) -> String:
	var path := Diag.SESSION_ROOT.path_join(id)
	DirAccess.make_dir_recursive_absolute(path)
	for name in files:
		var f := FileAccess.open(path.path_join(name), FileAccess.WRITE)
		f.store_string(JSON.stringify(files[name]) if not files[name] is String else files[name])
		f.close()
	return path


func _test_classification() -> void:
	print("DIAG STEP: previous-session classification")
	var base_session := {"app_version": "0.2.3", "pid": 999999, "started": "2026-12-13 10:00:00"}
	var running := {"app": "foreground", "context": {"screen": "editor", "gpu_work": "live render"}, "at": "x", "uptime_sec": 42.0}
	var cases := {
		FAKE_PREFIX + "01-p1": [{"session.json": base_session, "state.json": running, "exit.json": {"clean": true, "reason": "quit"}}, "clean"],
		FAKE_PREFIX + "02-p1": [{"session.json": base_session, "state.json": running, "app.log": "line one\nline two\n"}, "crash"],
		FAKE_PREFIX + "03-p1": [{"session.json": base_session, "state.json": running.merged({"stalled": true, "stall_sec": 9.5}, true)}, "hang"],
		FAKE_PREFIX + "04-p1": [{"session.json": base_session, "state.json": running.merged({"app": "background"}, true)}, "background"],
		FAKE_PREFIX + "05-p1": [{"session.json": base_session}, "startup"],
	}
	for id in cases:
		var path := _fake_session(id, cases[id][0])
		var info: Dictionary = Diag._classify_session(path, id)
		_check(str(info.get("outcome", "")) == str(cases[id][1]), "%s is classified as %s (got %s)" % [id, cases[id][1], info.get("outcome", "")])
	var crash: Dictionary = Diag._classify_session(Diag.SESSION_ROOT.path_join(FAKE_PREFIX + "02-p1"), FAKE_PREFIX + "02-p1")
	_check(str(crash.get("context", {}).get("gpu_work", "")) == "live render", "a crashed session keeps the context it died in")
	_check(Diag._tail_lines(Diag.SESSION_ROOT.path_join(FAKE_PREFIX + "02-p1").path_join("app.log"), 1) == PackedStringArray(["line two"]), "the log tail is read from the end")
	var gpu_log := "10:02:13.576 +112.208 [main] E error   | Printing last known breadcrumbs in reverse order (last executed first).\n" \
		+ "10:02:13.580 +112.212 [main] E stderr  | ERROR: ERROR: Last known breadcrumb: #42 OPAQUE_PASS|1 @ Render Opaque Pass [SceneForwardClusteredShaderRD:34]\n" \
		+ "10:02:13.607 +112.238 [main] E error   | ** Report from VK_EXT_device_fault **\n" \
		+ "                                         Description: Exception type 0x10001: GPU fault.\n" \
		+ "10:02:13.700 +112.300 [main] I stdout  | unrelated line\n"
	var gpu_path := _fake_session(FAKE_PREFIX + "06-p1", {"session.json": base_session, "state.json": running, "app.log": gpu_log})
	var gpu_lines := Diag.gpu_crash_lines(gpu_path, 999999)
	var gpu_joined := "\n".join(gpu_lines)
	_check(gpu_joined.contains("Last known breadcrumb: #42 OPAQUE_PASS"), "GPU crash lines keep the breadcrumbs")
	_check(gpu_joined.contains("Description: Exception type 0x10001"), "GPU crash lines keep the device fault description")
	_check(not gpu_joined.contains("unrelated line"), "GPU crash lines leave ordinary output out")
	_check(Diag.gpu_crash_lines(Diag.SESSION_ROOT.path_join(FAKE_PREFIX + "02-p1"), 999999).is_empty(), "a crash without GPU markers has no GPU section")
	_check(Diag.report_text().contains("== GPU / crash details of %s (crash) ==" % (FAKE_PREFIX + "06-p1")), "report.txt has a GPU crash section for the crashed session")
	var quiet_log := "10:00:01.000 +1.000 [main] I stdout  | Prodot: accurate GPU breadcrumbs on\n" \
		+ "10:00:02.000 +2.000 [main] I stdout  | Prodot: GPU pass timing on\n" \
		+ "10:00:03.000 +3.000 [main] I stdout  | Prodot GPU frame 2: 9.9 ms; vp0:Render CanvasItems=9.47\n"
	var quiet_path := _fake_session(FAKE_PREFIX + "07-p1", {"session.json": base_session, "state.json": running.merged({"app": "background"}, true), "app.log": quiet_log})
	_check(Diag.gpu_crash_lines(quiet_path, 999999).is_empty(), "GPU diagnostics being on is not a GPU crash")
	var timing_log := ""
	for i in Diag.GPU_TIMING_LINES + 10:
		timing_log += "10:01:%02d.000 +%d.000 [main] I stdout  | Prodot GPU frame %d: 180.0 ms; vp0:Render Opaque Pass=90.00\n" % [i % 60, i, 1000 + i]
	timing_log += gpu_log
	var timing_path := _fake_session(FAKE_PREFIX + "08-p1", {"session.json": base_session, "state.json": running, "app.log": timing_log})
	var timing_joined := "\n".join(Diag.gpu_crash_lines(timing_path, 999999))
	_check(timing_joined.contains("Prodot GPU frame %d:" % (1000 + Diag.GPU_TIMING_LINES + 9)), "GPU crash lines keep the last GPU timing line")
	_check(timing_joined.contains("Prodot GPU frame 1010:") and not timing_joined.contains("Prodot GPU frame 1009:"),
		"GPU crash lines keep only the last %d GPU timing lines" % Diag.GPU_TIMING_LINES)
	_check(timing_joined.contains("Last known breadcrumb: #42"), "GPU timing lines do not push the breadcrumbs out")
	var listed := Diag.list_sessions()
	_check(not listed.is_empty() and bool(listed[0].get("current", false)), "the running session is listed first")
	_check(str(listed[0].get("outcome", "")) == "running", "the running session is reported as running")


func _test_previous_summary_and_notice() -> void:
	print("DIAG STEP: previous summary and crash notice")
	var saved_prev := Diag.previous.duplicate(true)
	var saved_exit := Diag.previous_exit.duplicate(true)
	var crash: Dictionary = Diag._classify_session(Diag.SESSION_ROOT.path_join(FAKE_PREFIX + "02-p1"), FAKE_PREFIX + "02-p1")
	crash["unclean"] = true
	Diag.previous = crash
	Diag.previous_exit = {"reason_name": "CRASH_NATIVE", "description": "crash"}
	_check(Diag.should_notify_previous(), "a foreground crash asks for the notice")
	var summary := Diag.previous_summary()
	_check(summary.contains("stopped unexpectedly") and summary.contains("gpu_work=live render"), "the summary names what was running")
	_check(summary.contains("CRASH_NATIVE"), "the summary names the Android exit reason")
	var body := DiagUi.crash_notice_body(crash)
	_check(body != null and body.get_child_count() >= 2, "the crash notice body builds")
	body.free()
	var background: Dictionary = Diag._classify_session(Diag.SESSION_ROOT.path_join(FAKE_PREFIX + "04-p1"), FAKE_PREFIX + "04-p1")
	background["unclean"] = false
	Diag.previous = background
	Diag.previous_exit = {}
	_check(not Diag.should_notify_previous(), "a launch closed in the background shows no notice")
	Diag.previous = saved_prev
	Diag.previous_exit = saved_exit


func _test_rotation() -> void:
	print("DIAG STEP: rotation")
	for i in range(20):
		_fake_session(FAKE_PREFIX + "9%d-p1" % i if i < 10 else FAKE_PREFIX + "%02d-p2" % (i + 10), {"session.json": {"pid": 999999}})
	Diag._rotate()
	var ids := Diag._session_ids()
	_check(ids.size() <= Diag.KEEP_SESSIONS, "rotation keeps at most %d sessions (%d left)" % [Diag.KEEP_SESSIONS, ids.size()])
	_check(Diag.session_id in ids, "rotation never removes the running session")


func _test_export() -> void:
	print("DIAG STEP: report export")
	var result := Diag.export_report(3)
	_check(bool(result.get("ok", false)), "the report is written")
	var path := str(result.get("path", ""))
	_check(FileAccess.file_exists(path), "the report file exists")
	var reader := ZIPReader.new()
	if reader.open(path) != OK:
		_check(false, "the report opens as a ZIP")
		return
	var files := reader.get_files()
	_check("report.txt" in files, "the ZIP has report.txt")
	_check(("sessions/%s/app.log" % Diag.session_id) in files, "the ZIP has this session's log")
	_check(("sessions/%s/session.json" % Diag.session_id) in files and ("sessions/%s/state.json" % Diag.session_id) in files, "the ZIP has session.json and state.json")
	_check(Array(files).any(func(f): return str(f).begins_with("godot-logs/")), "the ZIP has the engine log")
	_check(Array(files).any(func(f): return str(f).begins_with("settings/")), "the ZIP has the app settings")
	var report := reader.read_file("report.txt").get_string_from_utf8()
	_check(report.contains("Prodot Studio diagnostics report") and report.contains(Diag.session_id), "report.txt summarises this session")
	_check(report.contains("diag-probe error"), "report.txt lists recent errors")
	_check(report.contains("== Sessions"), "report.txt lists the session history")
	reader.close()


func _test_settings_page() -> void:
	print("DIAG STEP: settings page")
	var panel = SettingsPanelScript.new()
	_check("diagnostics" in panel.categories(), "Settings has a Diagnostics category")
	var page := VBoxContainer.new()
	add_child(page)
	panel._diagnostics(page)
	var texts: PackedStringArray = []
	_collect_text(page, texts)
	var joined := "\n".join(texts)
	_check(joined.contains(Diag.session_id), "the page names the running session")
	_check(joined.contains("Export report") and joined.contains("Clear history"), "the page offers export and clear")
	_check(joined.contains("GPU crash diagnostics"), "the page carries the GPU diagnostics toggle")
	panel._log_filter = "E"
	panel._refresh_log_view()
	var view: String = panel.log_view_text()
	_check(view.contains("diag-probe error") and not view.contains("diag-probe stdout line"), "the live log filters by level")
	page.queue_free()
	panel.free()


func _collect_text(node: Node, out: PackedStringArray) -> void:
	if node is Label:
		out.append((node as Label).text)
	elif node is Button:
		out.append((node as Button).text)
	for child in node.get_children():
		_collect_text(child, out)


func _cleanup_fakes() -> void:
	for id in Diag._session_ids():
		if id.begins_with(FAKE_PREFIX):
			Diag._remove_tree(Diag.SESSION_ROOT.path_join(id))
