extends RefCounted
## One import running off the main thread.
##
## The work callable receives this job and calls `report(stage, fraction,
## ceiling)` as it goes; the UI polls `snapshot()` once per frame. Between two
## reports the displayed fraction creeps toward `ceiling`, so a long single
## step (a 50 MB glTF parse has no inner progress) still visibly advances
## instead of freezing at one value.
##
## The work must not touch the scene tree: it reads and writes files and may
## build detached nodes, which the main thread adds afterwards.

var _thread: Thread
var _mutex := Mutex.new()
var _stage := ""
var _fraction := 0.0
var _ceiling := 0.0
var _creep_seconds := 2.0
var _stamp_ms := 0
var _done := false
var _cancelled := false
var _result: Dictionary = {}
var _threaded := true


## Starts `work.call(job) -> Dictionary` on a worker thread. With `threaded`
## false (tests, or a platform without threads) it runs inline.
func start(work: Callable, threaded: bool = true) -> void:
	_stamp_ms = Time.get_ticks_msec()
	_threaded = threaded and OS.get_processor_count() > 0
	if not _threaded:
		_run(work)
		return
	_thread = Thread.new()
	var err := _thread.start(_run.bind(work), Thread.PRIORITY_NORMAL)
	if err != OK:
		_thread = null
		_threaded = false
		_run(work)


func _run(work: Callable) -> void:
	var out: Variant = work.call(self)
	_mutex.lock()
	_result = out if out is Dictionary else {"ok": false, "error": "The import stopped unexpectedly."}
	_done = true
	_fraction = 1.0
	_ceiling = 1.0
	_mutex.unlock()


## Thread-safe progress report. `ceiling` is where the bar may creep to while
## this stage runs; `creep_seconds` is roughly how long the stage is expected
## to take.
func report(stage: String, fraction: float, ceiling: float = -1.0, creep_seconds: float = 2.0) -> void:
	_mutex.lock()
	_stage = stage
	_fraction = clampf(maxf(fraction, _fraction), 0.0, 1.0)
	_ceiling = clampf(maxf(ceiling, _fraction), 0.0, 1.0)
	_creep_seconds = maxf(creep_seconds, 0.1)
	_stamp_ms = Time.get_ticks_msec()
	_mutex.unlock()


func cancel() -> void:
	_mutex.lock()
	_cancelled = true
	_mutex.unlock()


func is_cancelled() -> bool:
	_mutex.lock()
	var value := _cancelled
	_mutex.unlock()
	return value


func is_done() -> bool:
	_mutex.lock()
	var value := _done
	_mutex.unlock()
	return value


## What the progress bar shows now: the reported fraction plus an eased creep
## toward the stage ceiling (1 - e^-t/τ never reaches it, so the bar never
## claims a step finished before it has).
func snapshot() -> Dictionary:
	_mutex.lock()
	var shown := _fraction
	if not _done and _ceiling > _fraction:
		var t := float(Time.get_ticks_msec() - _stamp_ms) / 1000.0
		shown = _fraction + (_ceiling - _fraction) * (1.0 - exp(-t / _creep_seconds))
	var snap := {"stage": _stage, "fraction": shown, "done": _done, "cancelled": _cancelled}
	_mutex.unlock()
	return snap


## Joins the worker and returns the work's result dictionary.
func finish() -> Dictionary:
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null
	_mutex.lock()
	var out := _result
	_mutex.unlock()
	return out
