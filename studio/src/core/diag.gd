extends Node
## Crash-safe diagnostics.
##
## Every launch gets its own folder under user://diagnostics/sessions/. Each
## engine print, warning and error (from any thread) is appended to app.log
## and flushed at once, so the last lines before a native abort or a GPU
## device-lost are already on disk when the process dies. Next to the log the
## session keeps:
##
##   session.json  what ran: app/engine version, device, renderer, profile
##   state.json    heartbeat every 2 s: context (screen, GPU work, project),
##                 frame timings, memory, last events. Written atomically.
##   exit.json     written only on a clean exit. Its absence on the next
##                 launch means the process died (crash, hang, OS kill).
##   postmortem/   Android only, added by the next launch: exit reasons,
##                 decoded tombstone, logcat of the dead process.
##
## A watchdog thread logs a STALL when the main loop stops advancing (a GPU
## hang blocks the render thread, which on Android is the main loop), so a
## hang leaves a line with the context it started in.
##
## Diagnostics never throws: every failure is swallowed so logging can never
## become the reason the app breaks.

const SCHEMA := 1
const APP_VERSION := "0.3.0"
const ROOT := "user://diagnostics"
const SESSION_ROOT := "user://diagnostics/sessions"
const REPORT_ROOT := "user://diagnostics/reports"
const KEEP_SESSIONS := 12
const LOG_SOFT_CAP := 6 * 1024 * 1024
const LOG_HARD_CAP := 12 * 1024 * 1024
const RING_SIZE := 800
const EVENT_TRAIL := 40
const PROBLEM_TRAIL := 40
const HEARTBEAT_SEC := 2.0
const DEVICE_STATE_SEC := 10.0
const SAME_KEY_LIMIT := 200
const EVENT_PREFIX := "Prodot event | "
const JAVA_CLASS := "studio.prodot.media.ProdotDiagnostics"
const LEVEL_RANK := {"D": 0, "I": 1, "N": 2, "W": 3, "S": 4, "E": 5, "F": 6}
const LEVEL_NAMES := {
	"D": "debug", "I": "info", "N": "event", "W": "warning",
	"S": "stall", "E": "error", "F": "fatal",
}

## Milliseconds without a main-loop tick before the watchdog logs a stall.
var stall_msec := 4000
## Threshold until the first frames are out. Engine boot (pipeline
## compilation) routinely blocks the first frame for 10-20 s on Mali; only a
## boot that never finishes is worth a STALL line.
var startup_stall_msec := 60000
## Session folder of this launch ("" when diagnostics could not start).
var session_id := ""
var session_path := ""
## The launch before this one, as read at startup (see _read_previous()).
var previous: Dictionary = {}
## Exit reasons read from Android for the previous launch ([] elsewhere).
var previous_exit: Dictionary = {}
var started_unix := 0.0
var enabled := false

var _log: SessionLog = null
var _capture: Capture = null
var _context: Dictionary = {}
var _events: Array[String] = []
var _ctx_mutex := Mutex.new()
var _heartbeat_left := 0.5
var _device_state_left := 0.0
var _device_state: Dictionary = {}
var _clean_marked := false
var _app_state := "foreground"
var _java: Object = null
var _java_checked := false
var _postmortem_pending := ""
var _postmortem_wait := 0.0

# Watchdog state, shared with the watchdog thread under _wd_mutex.
var _wd_mutex := Mutex.new()
var _wd_thread: Thread = null
var _wd_stop := false
var _wd_tick := 0
var _wd_paused := false
var _wd_stalled := false
var _wd_stall_start := 0
var _wd_long_reported := false
var _wd_armed := false
var _frames := 0


# -------------------------------------------------------------------------
# Session log: the one place that writes app.log. Thread-safe.
# -------------------------------------------------------------------------

class SessionLog extends RefCounted:
	var mutex := Mutex.new()
	var file: FileAccess = null
	var path := ""
	var bytes := 0
	var main_thread := 0
	var start_ticks := 0
	var ring: Array = []
	var seq := 0
	var counts := {"D": 0, "I": 0, "N": 0, "W": 0, "S": 0, "E": 0, "F": 0}
	var dropped := 0
	var suppressed := 0
	var problems: Array[String] = []
	var _errors: Array = []
	var _warnings: Array = []
	var _busy := false
	var _key_counts := {}
	var _last_key := ""
	var _repeat := 0
	var _last_line := ""

	func open(log_path: String) -> bool:
		path = log_path
		file = FileAccess.open(path, FileAccess.WRITE)
		main_thread = OS.get_main_thread_id()
		start_ticks = Time.get_ticks_msec()
		return file != null

	func close() -> void:
		mutex.lock()
		_flush_repeat()
		if file != null:
			file.flush()
			file.close()
		file = null
		mutex.unlock()

	func is_open() -> bool:
		return file != null

	func last_line() -> String:
		mutex.lock()
		var line := _last_line
		mutex.unlock()
		return line

	## Write one entry. Re-entrant calls from the same thread (an error raised
	## while writing) are dropped instead of recursing.
	func write(level: String, category: String, text: String) -> void:
		mutex.lock()
		if _busy:
			mutex.unlock()
			return
		_busy = true
		_write_locked(level, category, text)
		_busy = false
		mutex.unlock()

	## Snapshot of the in-memory ring: [{seq, level, line}], oldest first.
	func snapshot(min_level: String = "D", limit: int = RING_SIZE, after_seq: int = -1) -> Array:
		var rank := int(LEVEL_RANK.get(min_level, 0))
		var out: Array = []
		mutex.lock()
		for entry in ring:
			if int(entry["seq"]) <= after_seq:
				continue
			if int(LEVEL_RANK.get(str(entry["level"]), 0)) >= rank:
				out.append(entry.duplicate())
		mutex.unlock()
		if out.size() > limit:
			out = out.slice(out.size() - limit)
		return out

	func stats() -> Dictionary:
		mutex.lock()
		var out := {
			"counts": counts.duplicate(),
			"bytes": bytes,
			"dropped": dropped,
			"suppressed": suppressed,
			"problems": problems.duplicate(),
		}
		mutex.unlock()
		return out

	func _write_locked(level: String, category: String, text: String) -> void:
		var body := text.strip_edges(false, true)
		if body == "":
			return
		var key := level + "|" + category + "|" + body
		if key == _last_key:
			_repeat += 1
			if _repeat == 10 or _repeat == 100 or _repeat % 1000 == 0:
				_emit(level, category, "(previous line repeated %d times so far)" % _repeat)
			return
		_flush_repeat()
		_last_key = key
		if level == "W" or level == "E":
			var short_key := key.substr(0, 200)
			var n := int(_key_counts.get(short_key, 0)) + 1
			_key_counts[short_key] = n
			if n > SAME_KEY_LIMIT:
				suppressed += 1
				if n == SAME_KEY_LIMIT + 1:
					_emit("W", "diag", "the message below was logged %d times; further copies are counted, not written:\n%s" % [SAME_KEY_LIMIT, body.substr(0, 300)])
				return
		if bytes > LOG_HARD_CAP and level != "F":
			dropped += 1
			return
		if bytes > LOG_SOFT_CAP and int(LEVEL_RANK.get(level, 0)) < int(LEVEL_RANK["W"]):
			dropped += 1
			return
		_emit(level, category, body)

	func _flush_repeat() -> void:
		if _repeat > 0:
			var parts := _last_key.split("|", true, 2)
			var lvl := parts[0] if parts.size() > 0 else "I"
			var cat := parts[1] if parts.size() > 1 else "diag"
			var n := _repeat
			_repeat = 0
			if n != 10 and n != 100 and n % 1000 != 0:
				_emit(lvl, cat, "(previous line repeated %d times)" % n)

	func _emit(level: String, category: String, body: String) -> void:
		var tid := OS.get_thread_caller_id()
		var thread := "main" if tid == main_thread else "t%d" % (tid % 100000)
		var line := "%s %s %-5s %s %-8s| %s" % [
			_clock(), _uptime(), "[" + thread + "]", level, category,
			body.replace("\n", "\n                                         "),
		]
		if file != null:
			file.store_string(line + "\n")
			file.flush()
		bytes += line.length() + 1
		counts[level] = int(counts.get(level, 0)) + 1
		seq += 1
		ring.append({"seq": seq, "level": level, "line": line})
		if ring.size() > RING_SIZE:
			ring.remove_at(0)
		# Errors and warnings keep separate trails so a warning flood cannot
		# push the error that matters out of the report.
		if level == "W":
			_warnings.append([seq, line.substr(0, 600)])
			if _warnings.size() > PROBLEM_TRAIL / 2:
				_warnings.remove_at(0)
			_rebuild_problems()
		elif int(LEVEL_RANK.get(level, 0)) > int(LEVEL_RANK["W"]):
			_errors.append([seq, line.substr(0, 600)])
			if _errors.size() > PROBLEM_TRAIL:
				_errors.remove_at(0)
			_rebuild_problems()
		_last_line = line.substr(0, 400)

	func _rebuild_problems() -> void:
		var merged: Array = _errors + _warnings
		merged.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) < int(b[0]))
		problems.clear()
		for entry in merged:
			problems.append(str(entry[1]))

	func _clock() -> String:
		var utc := Time.get_unix_time_from_system()
		var bias := int(Time.get_time_zone_from_system().get("bias", 0))
		var local := utc + bias * 60.0
		var ms := int(fmod(local, 1.0) * 1000.0)
		return "%s.%03d" % [Time.get_time_string_from_unix_time(int(local)), ms]

	func _uptime() -> String:
		var t := Time.get_ticks_msec() - start_ticks
		return "+%d.%03d" % [t / 1000, t % 1000]


# -------------------------------------------------------------------------
# Engine logger: mirrors every print, printerr, warning and error.
# -------------------------------------------------------------------------

class Capture extends Logger:
	var sink: SessionLog = null

	func _log_message(message: String, error: bool) -> void:
		if sink == null:
			return
		if message.begins_with(EVENT_PREFIX):
			var rest := message.substr(EVENT_PREFIX.length())
			var cut := rest.find(" | ")
			if cut > 0:
				sink.write("N", rest.substr(0, cut), rest.substr(cut + 3))
			else:
				sink.write("N", "event", rest)
			return
		sink.write("E" if error else "I", "stderr" if error else "stdout", message)

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, script_backtraces: Array[ScriptBacktrace]) -> void:
		if sink == null:
			return
		var kinds := ["error", "warning", "script", "shader"]
		var kind: String = kinds[error_type] if error_type >= 0 and error_type < kinds.size() else "error"
		var level := "W" if error_type == Logger.ERROR_TYPE_WARNING else "E"
		var text := rationale if rationale != "" else code
		text += "\n  at %s (%s:%d)" % [function, file, line]
		if rationale != "" and code != "":
			text += "\n  condition: " + code
		for bt in script_backtraces:
			if bt != null and not bt.is_empty():
				text += "\n" + bt.format(2, 4).strip_edges(false, true)
		sink.write(level, kind, text)


# -------------------------------------------------------------------------
# Lifecycle
# -------------------------------------------------------------------------

## Started from _init: the engine loads every autoload script (and what they
## preload) before any autoload enters the tree, so _enter_tree would miss
## errors raised while those scripts compile.
func _init() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_start()


func _start() -> void:
	started_unix = Time.get_unix_time_from_system()
	DirAccess.make_dir_recursive_absolute(SESSION_ROOT)
	previous = _read_previous()
	session_id = "%s-p%d" % [_stamp_for_name(), OS.get_process_id()]
	session_path = SESSION_ROOT.path_join(session_id)
	if DirAccess.make_dir_recursive_absolute(session_path) != OK:
		session_id = ""
		session_path = ""
		return
	_log = SessionLog.new()
	if not _log.open(session_path.path_join("app.log")):
		_log = null
		return
	_capture = Capture.new()
	_capture.sink = _log
	OS.add_logger(_capture)
	enabled = true
	_ctx_mutex.lock()
	_context = {"app": "foreground", "screen": "starting"}
	_ctx_mutex.unlock()
	_write_session_json({})
	_log.write("N", "diag", "session %s started · Prodot Studio %s · %s · pid %d" % [session_id, APP_VERSION, _engine_version(), OS.get_process_id()])
	if not previous.is_empty():
		_log.write("W" if bool(previous.get("unclean", false)) else "N", "diag", "previous session %s: %s" % [str(previous.get("id", "")), previous_summary()])
	_rotate()
	_wd_tick = Time.get_ticks_msec()
	_wd_thread = Thread.new()
	if _wd_thread.start(_watchdog_loop, Thread.PRIORITY_LOW) != OK:
		_wd_thread = null
	call_deferred("_after_autoloads")


func _after_autoloads() -> void:
	var prefs := get_node_or_null("/root/Prefs")
	if prefs != null and prefs.has_signal("changed") and not prefs.is_connected("changed", _on_pref_changed):
		prefs.connect("changed", _on_pref_changed)
	var extra := {}
	var gfx := get_node_or_null("/root/Gfx")
	if gfx != null and gfx.has_method("describe_profile"):
		extra["profile"] = str(gfx.describe_profile("startup"))
		extra["renderer_choice"] = str(gfx.get("renderer_choice"))
		extra["actual_method"] = str(gfx.call("actual_method")) if gfx.has_method("actual_method") else ""
		extra["last_render_crash"] = str(gfx.get("last_render_crash"))
	if android_available():
		var info := _java_json("deviceInfo", [])
		if not info.is_empty():
			extra["android"] = info
	_write_session_json(extra)
	_collect_previous_postmortem()
	write_heartbeat()


func _process(delta: float) -> void:
	if not enabled:
		return
	var now := Time.get_ticks_msec()
	_frames += 1
	if _frames == 1:
		_log.write("I", "startup", "first frame after %.1f s" % (now / 1000.0))
	_wd_mutex.lock()
	_wd_tick = now
	if _frames >= 3:
		_wd_armed = true
	var was_stalled := _wd_stalled
	var stall_start := _wd_stall_start
	_wd_stalled = false
	_wd_long_reported = false
	_wd_mutex.unlock()
	if was_stalled:
		_log.write("W", "watchdog", "main loop resumed after %.1f s" % ((now - stall_start) / 1000.0))
	elif delta > 1.5 and _app_state == "foreground":
		_log.write("W", "hitch", "frame took %.2f s" % delta)
	_heartbeat_left -= delta
	if _heartbeat_left <= 0.0:
		_heartbeat_left = HEARTBEAT_SEC
		_device_state_left -= HEARTBEAT_SEC
		if _device_state_left <= 0.0 and android_available():
			_device_state_left = DEVICE_STATE_SEC
			_device_state = _java_json("quickState", [])
		write_heartbeat()
	if _postmortem_pending != "":
		_postmortem_wait += delta
		if FileAccess.file_exists(_postmortem_pending.path_join("done")) or _postmortem_wait > 20.0:
			_log.write("N", "diag", "post-mortem of the previous session saved in %s" % _postmortem_pending)
			_postmortem_pending = ""


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED:
			_set_app_state("background")
		NOTIFICATION_APPLICATION_RESUMED:
			_set_app_state("foreground")
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			note("app", "focus out")
		NOTIFICATION_APPLICATION_FOCUS_IN:
			note("app", "focus in")
		NOTIFICATION_WM_CLOSE_REQUEST:
			note("app", "close requested")
		NOTIFICATION_OS_MEMORY_WARNING:
			if _log != null:
				_log.write("W", "app", "OS memory warning")
			write_heartbeat()
		NOTIFICATION_CRASH:
			if _log != null:
				_log.write("F", "crash", "engine crash handler fired")
			write_heartbeat()


func _exit_tree() -> void:
	_shutdown("exit")


func _shutdown(reason: String) -> void:
	if not enabled:
		return
	mark_clean_exit(reason)
	_wd_mutex.lock()
	_wd_stop = true
	_wd_mutex.unlock()
	if _wd_thread != null and _wd_thread.is_started():
		_wd_thread.wait_to_finish()
	_wd_thread = null
	enabled = false
	if _capture != null:
		OS.remove_logger(_capture)
		_capture.sink = null
	_capture = null
	if _log != null:
		_log.close()


## Record that this launch is ending on purpose. Call it right before
## get_tree().quit() as well: on Android the process can be killed before
## the tree is torn down, and without exit.json the next launch would report
## a crash.
func mark_clean_exit(reason: String = "quit") -> void:
	if not enabled or _clean_marked:
		return
	_clean_marked = true
	note("app", "clean exit (%s)" % reason)
	write_heartbeat()
	_write_json_atomic(session_path.path_join("exit.json"), {
		"schema": SCHEMA,
		"clean": true,
		"reason": reason,
		"at": _iso_now(),
		"uptime_sec": Time.get_ticks_msec() / 1000.0,
		"counts": _log.stats()["counts"] if _log != null else {},
	})


func _set_app_state(state: String) -> void:
	_app_state = state
	_wd_mutex.lock()
	_wd_paused = state != "foreground"
	_wd_tick = Time.get_ticks_msec()
	_wd_mutex.unlock()
	set_context("app", state)
	note("app", "moved to " + state)
	write_heartbeat()


# -------------------------------------------------------------------------
# Public API
# -------------------------------------------------------------------------

## Breadcrumb of something the user or the app did. Goes to app.log, the
## event trail in state.json, and (through print) to logcat/stdout.
func event(category: String, message: String, data: Dictionary = {}) -> void:
	var text := message
	if not data.is_empty():
		text += " " + JSON.stringify(data)
	_push_event(category, text)
	print(EVENT_PREFIX + category + " | " + text)


## Like event(), but only written to the diagnostics log (no stdout).
func note(category: String, message: String) -> void:
	_push_event(category, message)
	if _log != null:
		_log.write("N", category, message)


func warn(category: String, message: String) -> void:
	_push_event(category, "WARNING " + message)
	if _log != null:
		_log.write("W", category, message)


## Long-lived state that every heartbeat, stall line and crash report shows
## ("screen" = editor, "gpu_work" = live render, "project" = ...).
func set_context(key: String, value: Variant) -> void:
	_ctx_mutex.lock()
	if value == null or (value is String and value == ""):
		_context.erase(key)
	else:
		_context[key] = value
	_ctx_mutex.unlock()


func get_context_snapshot() -> Dictionary:
	_ctx_mutex.lock()
	var out := _context.duplicate(true)
	_ctx_mutex.unlock()
	return out


func recent_events() -> Array[String]:
	_ctx_mutex.lock()
	var out := _events.duplicate()
	_ctx_mutex.unlock()
	return out


func log_path() -> String:
	return session_path.path_join("app.log") if session_path != "" else ""


## Entries of the in-memory ring at or above min_level ("D", "I", "N", "W",
## "S", "E", "F"), oldest first.
func recent_lines(min_level: String = "D", limit: int = RING_SIZE) -> Array:
	if _log == null:
		return []
	return _log.snapshot(min_level, limit)


func stats() -> Dictionary:
	if _log == null:
		return {"counts": {}, "bytes": 0, "dropped": 0, "suppressed": 0, "problems": []}
	return _log.stats()


func previous_unclean() -> bool:
	return bool(previous.get("unclean", false))


## Whether the shell should tell the user the previous launch died. A launch
## that died in the background was most likely closed by the OS or the user.
func should_notify_previous() -> bool:
	return previous_unclean() and str(previous.get("outcome", "")) != "background"


func previous_summary() -> String:
	if previous.is_empty():
		return "no earlier session"
	var outcome := str(previous.get("outcome", ""))
	var text := ""
	match outcome:
		"clean":
			text = "ended normally"
		"crash":
			text = "stopped unexpectedly"
		"hang":
			text = "froze (main loop stalled for %.0f s or more) and never recovered" % float(previous.get("stall_sec", 0.0))
		"startup":
			text = "stopped while starting"
		"background":
			text = "was closed while in the background"
		"running":
			text = "is still running in another process"
		_:
			text = outcome
	var ctx: Dictionary = previous.get("context", {})
	var where: PackedStringArray = []
	for key in ["screen", "gpu_work", "project", "action"]:
		if ctx.has(key):
			where.append("%s=%s" % [key, str(ctx[key])])
	if not where.is_empty() and outcome != "clean":
		text += " during " + ", ".join(where)
	var reason := str(previous_exit.get("reason_name", ""))
	if reason != "":
		text += " · Android exit reason " + reason
		if str(previous_exit.get("description", "")) not in ["", "null"]:
			text += " (%s)" % str(previous_exit["description"])
	return text


## Sessions on disk, newest first: id, path, started, outcome, bytes, current.
func list_sessions() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in _session_ids():
		var path := SESSION_ROOT.path_join(id)
		var info := _classify_session(path, id)
		info["current"] = id == session_id
		if id == session_id:
			info["outcome"] = "running"
		out.append(info)
	out.reverse()
	return out


## Delete every session except the running one. Returns the number removed.
func clear_sessions() -> int:
	var removed := 0
	for id in _session_ids():
		if id == session_id:
			continue
		if _remove_tree(SESSION_ROOT.path_join(id)):
			removed += 1
	_remove_tree(REPORT_ROOT)
	note("diag", "cleared %d old sessions" % removed)
	return removed


func write_heartbeat() -> void:
	if not enabled or session_path == "":
		return
	_write_json_atomic(session_path.path_join("state.json"), _state_snapshot(false))


# -------------------------------------------------------------------------
# Watchdog
# -------------------------------------------------------------------------

func _watchdog_loop() -> void:
	while true:
		OS.delay_msec(250)
		_wd_mutex.lock()
		var stop := _wd_stop
		var tick := _wd_tick
		var paused := _wd_paused
		var stalled := _wd_stalled
		var long_done := _wd_long_reported
		var threshold := stall_msec if _wd_armed else maxi(stall_msec, startup_stall_msec)
		_wd_mutex.unlock()
		if stop:
			return
		if paused or tick == 0:
			continue
		var gap := Time.get_ticks_msec() - tick
		if gap >= threshold and not stalled:
			_wd_mutex.lock()
			_wd_stalled = true
			_wd_stall_start = tick
			_wd_mutex.unlock()
			if _log != null:
				_log.write("S", "watchdog", "main loop has not advanced for %.1f s · context %s · last events %s" % [
					gap / 1000.0, JSON.stringify(get_context_snapshot()), JSON.stringify(_last_events(6))])
			_write_json_atomic(session_path.path_join("state.json"), _state_snapshot(true, gap))
		elif stalled and not long_done and gap >= maxi(threshold * 4, 15000):
			_wd_mutex.lock()
			_wd_long_reported = true
			_wd_mutex.unlock()
			if _log != null:
				_log.write("S", "watchdog", "main loop still stalled after %.1f s (GPU hang or deadlock likely)" % (gap / 1000.0))
			_write_json_atomic(session_path.path_join("state.json"), _state_snapshot(true, gap))


## Thread-safe: reads only snapshot copies and engine singletons.
func _state_snapshot(stalled: bool, gap_msec: int = 0) -> Dictionary:
	var state := {
		"schema": SCHEMA,
		"session": session_id,
		"at": _iso_now(),
		"uptime_sec": Time.get_ticks_msec() / 1000.0,
		"app": _app_state,
		"stalled": stalled,
		"context": get_context_snapshot(),
		"events": _last_events(EVENT_TRAIL),
		"memory": _memory_snapshot(),
	}
	if stalled:
		state["stall_sec"] = gap_msec / 1000.0
	if _log != null:
		var s := _log.stats()
		state["counts"] = s["counts"]
		state["problems"] = (s["problems"] as Array).slice(maxi(0, (s["problems"] as Array).size() - 8))
		state["last_line"] = _log.last_line()
	if not stalled:
		state["fps"] = Performance.get_monitor(Performance.TIME_FPS)
		state["process_ms"] = Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
		state["draw_calls"] = Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
		state["nodes"] = Performance.get_monitor(Performance.OBJECT_NODE_COUNT)
		state["video_mem_mb"] = Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0
		state["texture_mem_mb"] = Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0
	if not _device_state.is_empty():
		state["device"] = _device_state
	return state


func _memory_snapshot() -> Dictionary:
	var mem := {"static_mb": OS.get_static_memory_usage() / 1048576.0}
	var info := OS.get_memory_info()
	if int(info.get("available", -1)) > 0:
		mem["system_available_mb"] = int(info["available"]) / 1048576.0
	var proc := _proc_status()
	for key in proc:
		mem[key] = proc[key]
	return mem


## VmRSS / VmHWM / Threads of this process from /proc (Linux and Android).
func _proc_status() -> Dictionary:
	var out := {}
	if not FileAccess.file_exists("/proc/self/status"):
		return out
	var f := FileAccess.open("/proc/self/status", FileAccess.READ)
	if f == null:
		return out
	var guard := 0
	while not f.eof_reached() and guard < 80:
		guard += 1
		var line := f.get_line()
		if line.begins_with("VmRSS:"):
			out["rss_mb"] = _kb_field(line) / 1024.0
		elif line.begins_with("VmHWM:"):
			out["rss_peak_mb"] = _kb_field(line) / 1024.0
		elif line.begins_with("Threads:"):
			out["threads"] = int(line.get_slice(":", 1).strip_edges())
	f.close()
	return out


func _kb_field(line: String) -> float:
	return float(line.get_slice(":", 1).strip_edges().get_slice(" ", 0))


# -------------------------------------------------------------------------
# Previous session
# -------------------------------------------------------------------------

func _read_previous() -> Dictionary:
	var ids := _session_ids()
	if ids.is_empty():
		return {}
	var id: String = ids[ids.size() - 1]
	var info := _classify_session(SESSION_ROOT.path_join(id), id)
	info["unclean"] = str(info.get("outcome", "")) in ["crash", "hang", "startup"]
	if info["unclean"]:
		info["log_tail"] = _tail_lines(SESSION_ROOT.path_join(id).path_join("app.log"), 60)
	return info


func _classify_session(path: String, id: String) -> Dictionary:
	var info := {"id": id, "path": path}
	var session := _read_json(path.path_join("session.json"))
	var state := _read_json(path.path_join("state.json"))
	var exit := _read_json(path.path_join("exit.json"))
	info["started"] = str(session.get("started", ""))
	info["version"] = str(session.get("app_version", ""))
	info["pid"] = int(session.get("pid", 0))
	info["context"] = state.get("context", {})
	info["events"] = state.get("events", [])
	info["last_heartbeat"] = str(state.get("at", ""))
	info["uptime_sec"] = float(state.get("uptime_sec", 0.0))
	info["problems"] = state.get("problems", [])
	info["last_line"] = str(state.get("last_line", ""))
	info["bytes"] = _tree_size(path)
	info["has_postmortem"] = DirAccess.dir_exists_absolute(path.path_join("postmortem"))
	if not exit.is_empty():
		info["outcome"] = "clean"
		info["exit_reason"] = str(exit.get("reason", ""))
		info["uptime_sec"] = float(exit.get("uptime_sec", info["uptime_sec"]))
	elif int(info["pid"]) != OS.get_process_id() and _instance_alive(path, int(info["pid"])):
		info["outcome"] = "running"
	elif state.is_empty():
		info["outcome"] = "startup"
	elif bool(state.get("stalled", false)):
		info["outcome"] = "hang"
		info["stall_sec"] = float(state.get("stall_sec", 0.0))
	elif str(state.get("app", "foreground")) != "foreground":
		info["outcome"] = "background"
	else:
		info["outcome"] = "crash"
	return info


## Another instance (a second desktop window, a parallel test run) is alive
## when its heartbeat is still fresh and, where /proc exists, its pid too. On
## Android only one process of the app exists, so the previous launch is
## never still running.
func _instance_alive(path: String, pid: int) -> bool:
	if OS.get_name() == "Android" or pid <= 0:
		return false
	if DirAccess.dir_exists_absolute("/proc/self") and not DirAccess.dir_exists_absolute("/proc/%d" % pid):
		return false
	var state_path := path.path_join("state.json")
	if not FileAccess.file_exists(state_path):
		return false
	return absi(int(Time.get_unix_time_from_system()) - int(FileAccess.get_modified_time(state_path))) <= int(HEARTBEAT_SEC * 3.0)


## On Android, ask the system why the previous process ended and keep its
## logcat and tombstone next to its log.
func _collect_previous_postmortem() -> void:
	if previous.is_empty() or not android_available():
		return
	var dir := str(previous.get("path", "")).path_join("postmortem")
	if DirAccess.dir_exists_absolute(dir):
		previous_exit = _read_json(dir.path_join("exit.json"))
		return
	DirAccess.make_dir_recursive_absolute(dir)
	var abs_dir := ProjectSettings.globalize_path(dir)
	var reasons := _java_json("exitReasons", [abs_dir, 16, int(previous.get("pid", 0))])
	_write_json_atomic(dir.path_join("exit_reasons.json"), reasons)
	var pid := int(previous.get("pid", 0))
	for entry in reasons.get("exits", []):
		if entry is Dictionary and int(entry.get("pid", -1)) == pid:
			previous_exit = entry
			break
	_write_json_atomic(dir.path_join("exit.json"), previous_exit)
	if not previous_exit.is_empty():
		_log.write("W" if previous_unclean() else "N", "diag", "previous session pid %d exit reason: %s" % [pid, JSON.stringify(previous_exit)])
	if previous_unclean() or str(previous_exit.get("reason_name", "")) in ["CRASH", "CRASH_NATIVE", "ANR", "LOW_MEMORY", "SIGNALED"]:
		_java_call("dumpLogcatAsync", [abs_dir.path_join("logcat.txt"), 6 * 1024 * 1024, abs_dir.path_join("done")])
		_postmortem_pending = dir
		_postmortem_wait = 0.0
	else:
		var done := FileAccess.open(dir.path_join("done"), FileAccess.WRITE)
		if done != null:
			done.close()


# -------------------------------------------------------------------------
# Report
# -------------------------------------------------------------------------

## Human-readable summary placed at the top of every exported report.
func report_text() -> String:
	var lines: PackedStringArray = []
	lines.append("Prodot Studio diagnostics report")
	lines.append("Generated %s" % _iso_now())
	lines.append("")
	lines.append("== Build ==")
	lines.append("App %s · engine %s · %s build" % [APP_VERSION, _engine_version(), "debug" if OS.is_debug_build() else "release"])
	lines.append("OS %s %s · model %s · CPU %s x%d" % [OS.get_name(), OS.get_version(), OS.get_model_name(), OS.get_processor_name(), OS.get_processor_count()])
	lines.append("Renderer %s · driver %s · adapter %s (%s) · API %s" % [
		str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "")),
		RenderingServer.get_current_rendering_driver_name(),
		RenderingServer.get_video_adapter_name(),
		RenderingServer.get_video_adapter_vendor(),
		RenderingServer.get_video_adapter_api_version(),
	])
	var gfx := get_node_or_null("/root/Gfx")
	if gfx != null and gfx.has_method("describe_profile"):
		lines.append(str(gfx.describe_profile("report")))
	lines.append("")
	lines.append("== This session %s ==" % session_id)
	var s := stats()
	lines.append("Uptime %.0f s · counts %s · log %d bytes · dropped %d · suppressed %d" % [
		Time.get_ticks_msec() / 1000.0, JSON.stringify(s["counts"]), int(s["bytes"]), int(s["dropped"]), int(s["suppressed"])])
	lines.append("Context %s" % JSON.stringify(get_context_snapshot()))
	lines.append("")
	lines.append("== Sessions (newest first) ==")
	for info in list_sessions():
		var line := "%s  %-10s v%s  up %.0f s" % [str(info["id"]), str(info["outcome"]), str(info.get("version", "")), float(info.get("uptime_sec", 0.0))]
		var ctx: Dictionary = info.get("context", {})
		if str(info["outcome"]) not in ["clean", "running"] and not ctx.is_empty():
			line += "  context " + JSON.stringify(ctx)
		lines.append(line)
		var pm := _read_json(str(info["path"]).path_join("postmortem").path_join("exit.json"))
		if not pm.is_empty():
			lines.append("    Android exit: %s status %s %s" % [str(pm.get("reason_name", "")), str(pm.get("status", "")), str(pm.get("description", ""))])
		if str(info["outcome"]) not in ["clean", "running"]:
			if str(info.get("last_line", "")) != "":
				lines.append("    last line: " + str(info["last_line"]))
			for p in info.get("problems", []):
				lines.append("    problem: " + _flat(str(p)).substr(0, 300))
			for e in (info.get("events", []) as Array).slice(-10):
				lines.append("    event: " + str(e))
	for info in list_sessions():
		if str(info["outcome"]) in ["clean", "running"]:
			continue
		var gpu := gpu_crash_lines(str(info["path"]), int(info.get("pid", 0)))
		if gpu.is_empty():
			continue
		lines.append("")
		lines.append("== GPU / crash details of %s (%s) ==" % [str(info["id"]), str(info["outcome"])])
		lines.append_array(gpu)
	lines.append("")
	lines.append("== Recent warnings and errors (this session) ==")
	for p in s["problems"]:
		lines.append(str(p))
	lines.append("")
	lines.append("== Recent events (this session) ==")
	for e in recent_events():
		lines.append(e)
	return "\n".join(lines) + "\n"


## Build a ZIP with the summary, the newest sessions (logs, state,
## post-mortems), engine logs and app settings. On Android it is also
## copied to Documents/Prodot Studio/diagnostics. Returns {ok, path,
## shared_path, error, files}.
func export_report(session_count: int = 5) -> Dictionary:
	note("diag", "exporting diagnostics report")
	write_heartbeat()
	DirAccess.make_dir_recursive_absolute(REPORT_ROOT)
	var name := "prodot-diagnostics-%s.zip" % _stamp_for_name()
	var path := REPORT_ROOT.path_join(name)
	var live_logcat := ""
	if android_available():
		live_logcat = session_path.path_join("logcat-at-export.txt")
		_java_call("dumpLogcat", [ProjectSettings.globalize_path(live_logcat), 4 * 1024 * 1024])
		var device := _java_json("deviceInfo", [])
		if not device.is_empty():
			_write_json_atomic(session_path.path_join("device.json"), device)
		_write_json_atomic(session_path.path_join("exit_reasons_now.json"), _java_json("exitReasons", ["", 16]))
	var zip := ZIPPacker.new()
	if zip.open(path) != OK:
		return {"ok": false, "path": "", "shared_path": "", "error": "Could not create " + path, "files": 0}
	var count := 0
	count += _zip_bytes(zip, "report.txt", report_text().to_utf8_buffer())
	var ids := _session_ids()
	ids.reverse()
	var taken := 0
	for id in ids:
		if taken >= session_count:
			break
		taken += 1
		var dir := SESSION_ROOT.path_join(id)
		for rel in _files_under(dir):
			count += _zip_file(zip, "sessions/%s/%s" % [id, rel], dir.path_join(rel))
	for log_file in _newest_files("user://logs", 4):
		count += _zip_file(zip, "godot-logs/" + log_file.get_file(), log_file)
	for settings in ["user://graphics.json", "user://settings.json"]:
		if FileAccess.file_exists(settings):
			count += _zip_file(zip, "settings/" + settings.get_file(), settings)
	zip.close()
	var result := {"ok": true, "path": path, "abs_path": ProjectSettings.globalize_path(path), "shared_path": "", "error": "", "files": count}
	if OS.get_name() == "Android" and not OS.has_feature("editor"):
		var published := _publish_android(ProjectSettings.globalize_path(path), name)
		result["shared_path"] = str(published.get("path", published.get("uri", "")))
		if not bool(published.get("ok", false)):
			result["error"] = str(published.get("error", "Could not copy the report to shared storage."))
	note("diag", "report written: %s (%d files)%s" % [str(result["abs_path"]), count, (" · shared " + str(result["shared_path"])) if str(result["shared_path"]) != "" else ""])
	return result


## The lines that explain a GPU or native crash, pulled out of a session's
## app.log (render profile, lights, watchdog, Vulkan device-lost breadcrumbs,
## device fault report) and of its post-mortem logcat (driver fences, fatal
## signal). Empty when the session has none.
const GPU_TIMING_LINES := 24


func gpu_crash_lines(path: String, pid: int = 0, limit: int = 160) -> PackedStringArray:
	var out := PackedStringArray()
	var markers := ["breadcrumb", "Prodot: sent but not reached", "VK_EXT_device_fault", "device was lost",
		"Prodot render [", "Prodot lights [", "| main loop", "first frame after", "Prodot GPU "]
	var log_text := FileAccess.get_file_as_string(path.path_join("app.log")) if FileAccess.file_exists(path.path_join("app.log")) else ""
	var keep_continuation := 0
	var has_crash_marker := false
	var lines := log_text.split("\n", false)
	# Per-pass GPU timing (engine patch 0009) writes a line every few seconds:
	# only the last GPU_TIMING_LINES of them, the ones before the crash, matter.
	var timing_total := 0
	for line in lines:
		if line.contains("Prodot GPU "):
			timing_total += 1
	var timing_seen := 0
	for line in lines:
		if line.contains("Prodot GPU "):
			timing_seen += 1
			if timing_seen <= timing_total - GPU_TIMING_LINES:
				keep_continuation = 0
				continue
		if line.begins_with(" "):
			if keep_continuation > 0:
				keep_continuation -= 1
				out.append("    " + line.strip_edges())
			continue
		keep_continuation = 0
		for marker in markers:
			if line.contains(marker):
				out.append(line.replace("ERROR: ERROR: ", "").replace("ERROR: ", ""))
				if line.contains("VK_EXT_device_fault"):
					keep_continuation = 3
				if line.contains("Last known breadcrumb") or line.contains("VK_EXT_device_fault") or line.contains("device was lost"):
					has_crash_marker = true
				break
	var logcat := path.path_join("postmortem").path_join("logcat.txt")
	if pid > 0 and FileAccess.file_exists(logcat):
		var tag := " %d " % pid
		for line in FileAccess.get_file_as_string(logcat).split("\n", false):
			if line.contains(tag) and (line.contains(" Fence ") or line.contains(" F libc ") or line.to_lower().contains("mali") or line.contains(" F DEBUG ")):
				out.append("logcat: " + line)
				has_crash_marker = true
	for file in _files_under(path.path_join("postmortem")):
		if file.begins_with("tombstone_%d_" % pid) and file.ends_with(".txt"):
			out.append("tombstone: postmortem/" + file)
	if not has_crash_marker:
		return PackedStringArray()
	if out.size() > limit:
		out = out.slice(out.size() - limit)
	return out


func _publish_android(abs_path: String, name: String) -> Dictionary:
	if not Engine.has_singleton("JavaClassWrapper"):
		return {"ok": false, "error": "Java bridge unavailable"}
	var wrapper = Engine.get_singleton("JavaClassWrapper")
	var storage = wrapper.wrap("studio.prodot.media.ProdotStorage") if wrapper != null else null
	if storage == null:
		return {"ok": false, "error": "Storage bridge unavailable"}
	var parsed: Variant = JSON.parse_string(str(storage.publishMedia(abs_path, "Prodot Studio/diagnostics", "application/zip", name)))
	return parsed if parsed is Dictionary else {"ok": false, "error": "Unreadable storage result"}


func _zip_bytes(zip: ZIPPacker, name: String, data: PackedByteArray) -> int:
	if zip.start_file(name) != OK:
		return 0
	zip.write_file(data)
	zip.close_file()
	return 1


func _zip_file(zip: ZIPPacker, name: String, path: String) -> int:
	if not FileAccess.file_exists(path):
		return 0
	return _zip_bytes(zip, name, FileAccess.get_file_as_bytes(path))


# -------------------------------------------------------------------------
# Android bridge
# -------------------------------------------------------------------------

func android_available() -> bool:
	if _java_checked:
		return _java != null
	_java_checked = true
	if OS.get_name() != "Android" or OS.has_feature("editor"):
		return false
	if not Engine.has_singleton("JavaClassWrapper"):
		return false
	var wrapper = Engine.get_singleton("JavaClassWrapper")
	if wrapper == null:
		return false
	_java = wrapper.wrap(JAVA_CLASS)
	return _java != null


func _java_call(method: String, args: Array) -> Variant:
	if not android_available():
		return null
	return _java.callv(method, args)


func _java_json(method: String, args: Array) -> Dictionary:
	var raw: Variant = _java_call(method, args)
	if raw == null:
		return {}
	var parsed: Variant = JSON.parse_string(str(raw))
	return parsed if parsed is Dictionary else {}


# -------------------------------------------------------------------------
# Helpers
# -------------------------------------------------------------------------

func _on_pref_changed(key: String, value: Variant) -> void:
	note("prefs", "%s = %s" % [key, str(value).substr(0, 120)])


func _push_event(category: String, text: String) -> void:
	var line := "%s +%.1fs %s: %s" % [Time.get_time_string_from_system(), Time.get_ticks_msec() / 1000.0, category, text.substr(0, 300)]
	_ctx_mutex.lock()
	_events.append(line)
	if _events.size() > EVENT_TRAIL:
		_events.remove_at(0)
	_ctx_mutex.unlock()


func _last_events(count: int) -> Array[String]:
	_ctx_mutex.lock()
	var out: Array[String] = _events.slice(maxi(0, _events.size() - count))
	_ctx_mutex.unlock()
	return out


func _write_session_json(extra: Dictionary) -> void:
	var screen := DisplayServer.screen_get_size() if DisplayServer.get_name() != "headless" else Vector2i.ZERO
	var data := {
		"schema": SCHEMA,
		"session": session_id,
		"app_version": APP_VERSION,
		"engine": _engine_version(),
		"build": "debug" if OS.is_debug_build() else "release",
		"started": Time.get_datetime_string_from_unix_time(int(started_unix + int(Time.get_time_zone_from_system().get("bias", 0)) * 60), true),
		"started_unix": started_unix,
		"pid": OS.get_process_id(),
		"os": OS.get_name(),
		"os_version": OS.get_version(),
		"model": OS.get_model_name(),
		"cpu": OS.get_processor_name(),
		"cpu_count": OS.get_processor_count(),
		"locale": OS.get_locale(),
		"display": DisplayServer.get_name(),
		"screen": [screen.x, screen.y],
		"dpi": DisplayServer.screen_get_dpi() if DisplayServer.get_name() != "headless" else 0,
		"rendering_method": str(ProjectSettings.get_setting("rendering/renderer/rendering_method", "")),
		"driver": RenderingServer.get_current_rendering_driver_name(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"adapter_vendor": RenderingServer.get_video_adapter_vendor(),
		"adapter_api": RenderingServer.get_video_adapter_api_version(),
		"memory": OS.get_memory_info(),
		"args": OS.get_cmdline_args(),
		"previous": {"id": previous.get("id", ""), "outcome": previous.get("outcome", "")},
	}
	for key in extra:
		data[key] = extra[key]
	_write_json_atomic(session_path.path_join("session.json"), data)


func _flat(text: String) -> String:
	var parts := text.replace("\n", " ").split(" ", false)
	return " ".join(parts)


func _engine_version() -> String:
	var v := Engine.get_version_info()
	return "%s.%s.%s-%s" % [v.get("major", 0), v.get("minor", 0), v.get("patch", 0), v.get("status", "")]


func _iso_now() -> String:
	var utc := Time.get_unix_time_from_system()
	var bias := int(Time.get_time_zone_from_system().get("bias", 0))
	return "%s%s%02d:%02d" % [
		Time.get_datetime_string_from_unix_time(int(utc + bias * 60), false),
		"+" if bias >= 0 else "-", absi(bias) / 60, absi(bias) % 60,
	]


func _stamp_for_name() -> String:
	var utc := Time.get_unix_time_from_system()
	var bias := int(Time.get_time_zone_from_system().get("bias", 0))
	var d := Time.get_datetime_dict_from_unix_time(int(utc + bias * 60))
	return "%04d%02d%02d-%02d%02d%02d" % [d["year"], d["month"], d["day"], d["hour"], d["minute"], d["second"]]


func _write_json_atomic(path: String, data: Variant) -> void:
	if path == "":
		return
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(data, "\t"))
	f.flush()
	f.close()
	if DirAccess.rename_absolute(tmp, path) != OK:
		DirAccess.remove_absolute(path)
		DirAccess.rename_absolute(tmp, path)


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


func _tail_lines(path: String, count: int) -> PackedStringArray:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return PackedStringArray()
	var length := f.get_length()
	var window := mini(length, 48 * 1024)
	f.seek(length - window)
	var text := f.get_buffer(window).get_string_from_utf8()
	f.close()
	var lines := text.split("\n", false)
	if window < length and lines.size() > 0:
		lines.remove_at(0)
	if lines.size() > count:
		lines = lines.slice(lines.size() - count)
	return lines


func _session_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	var dir := DirAccess.open(SESSION_ROOT)
	if dir == null:
		return ids
	for name in dir.get_directories():
		ids.append(name)
	ids.sort()
	return ids


func _rotate() -> void:
	var ids := _session_ids()
	var extra := ids.size() - KEEP_SESSIONS
	for i in range(maxi(0, extra)):
		if ids[i] != session_id:
			_remove_tree(SESSION_ROOT.path_join(ids[i]))
	for old in _newest_files(REPORT_ROOT, 100).slice(3):
		DirAccess.remove_absolute(old)


func _files_under(root: String, prefix: String = "") -> PackedStringArray:
	var out := PackedStringArray()
	var dir := DirAccess.open(root.path_join(prefix) if prefix != "" else root)
	if dir == null:
		return out
	for file in dir.get_files():
		if file.ends_with(".tmp"):
			continue
		out.append(prefix.path_join(file) if prefix != "" else file)
	for sub in dir.get_directories():
		out.append_array(_files_under(root, prefix.path_join(sub) if prefix != "" else sub))
	return out


func _tree_size(root: String) -> int:
	var total := 0
	for rel in _files_under(root):
		var f := FileAccess.open(root.path_join(rel), FileAccess.READ)
		if f != null:
			total += f.get_length()
			f.close()
	return total


## Files of a folder, newest first by modification time.
func _newest_files(root: String, count: int) -> PackedStringArray:
	var dir := DirAccess.open(root)
	if dir == null:
		return PackedStringArray()
	var entries: Array = []
	for file in dir.get_files():
		var path := root.path_join(file)
		entries.append([FileAccess.get_modified_time(path), path])
	entries.sort_custom(func(a: Array, b: Array) -> bool: return int(a[0]) > int(b[0]))
	var out := PackedStringArray()
	for e in entries.slice(0, count):
		out.append(str(e[1]))
	return out


func _remove_tree(root: String) -> bool:
	if not DirAccess.dir_exists_absolute(root):
		return false
	var dir := DirAccess.open(root)
	if dir == null:
		return false
	for file in dir.get_files():
		DirAccess.remove_absolute(root.path_join(file))
	for sub in dir.get_directories():
		_remove_tree(root.path_join(sub))
	return DirAccess.remove_absolute(root) == OK
