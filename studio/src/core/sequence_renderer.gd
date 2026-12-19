extends RefCounted
## Sequence frame renderer shared by PNG sequence, GIF and MP4 export.
##
## The renderer owns no UI: it seeks the document, waits one frame for the
## mixer/IK/skinning to settle, captures through `EditorView.capture_with_camera`
## at the exact requested size, and writes numbered PNGs. Cancelling removes
## the temporary directory, so a cancelled export never leaves a final output.

const FRAME_PATTERN := "frame_%04d.png"
const RAW_PATTERN := "frame_%04d.rgba"
## Raw frames rendered ahead of the MP4 encoder before the renderer waits.
const RAW_MAX_PENDING := 6
## PNG frames compressing on workers while the next frame renders.
static var WRITE_AHEAD := maxi(2, OS.get_processor_count() - 1)

var _document = null
var _view = null
var _saved_session: Dictionary = {}
## Milliseconds spent capturing, writing and waiting on the consumer in the
## last render, for diagnostics and the export benchmark.
var last_stats: Dictionary = {}


func setup(document, view) -> void:
	_document = document
	_view = view


static func frame_name(index: int) -> String:
	return FRAME_PATTERN % (index + 1)


## Frame count for a render, shared with the MP4 path so the encoder can be
## started before the first frame exists.
static func frame_count_for(options: Dictionary) -> int:
	var fps := maxi(1, int(options.get("fps", 24)))
	var start := float(options.get("start", 0.0))
	var end := float(options.get("end", start + 1.0))
	var frame_count := int(options.get("frame_count", 0))
	if frame_count <= 0:
		frame_count = maxi(1, int(round(maxf(1.0 / fps, end - start) * fps)))
	return frame_count


static func raw_frame_name(index: int) -> String:
	return RAW_PATTERN % (index + 1)


## options: width, height, fps, start, end, frame_count, output_dir,
## camera_id, msaa, transparent_bg, plus:
##   frame_format: "png" (default) numbered PNGs, written on worker threads
##     while the next frame renders; "raw" tightly packed RGBA8 files
##     (frame_0001.rgba) for the MP4 encoder, published by an atomic rename;
##     "memory" keeps the Images and writes nothing (GIF).
##   use_output_dir: write into output_dir as given (it must exist) instead of
##     a fresh unique folder; the MP4 encoder is already watching it.
##   max_pending: with "raw", never run more than this many frames ahead of
##     the consumer, which deletes each frame once encoded.
##   seek: Callable(time) used instead of seek_sequence; restore_transport:
##     false leaves the playhead for the caller to restore.
## progress is called with (done, total); cancel returns true to stop.
func render(options: Dictionary, progress: Callable = Callable(), cancel: Callable = Callable()) -> Dictionary:
	if _document == null or _view == null:
		return {"ok": false, "error": "The sequence renderer needs a document and a viewport.", "frames_dir": "", "frame_count": 0}
	_begin_fast_session()
	var result: Dictionary = await _render(options, progress, cancel)
	_end_fast_session()
	return result


func _render(options: Dictionary, progress: Callable, cancel: Callable) -> Dictionary:
	var original_time := float(_document.sequence_time()) if _document.has_method("sequence_time") else 0.0
	var was_playing := bool(_document.is_sequence_playing()) if _document.has_method("is_sequence_playing") else false
	if was_playing and _document.has_method("pause_sequence"):
		_document.pause_sequence()
	var width := maxi(2, int(options.get("width", 1280)))
	var height := maxi(2, int(options.get("height", 720)))
	var fps := maxi(1, int(options.get("fps", 24)))
	var start := float(options.get("start", 0.0))
	var frame_count := frame_count_for(options)
	var frame_format := str(options.get("frame_format", "png"))
	if not frame_format in ["png", "raw", "memory"]:
		frame_format = "png"
	var max_pending := maxi(1, int(options.get("max_pending", RAW_MAX_PENDING)))
	# A caller that renders document time rather than sequence time (the
	# Render panel) seeks the document itself and restores it afterwards.
	var seek_override: Callable = options.get("seek", Callable())
	var restore := bool(options.get("restore_transport", true))
	var output_dir := str(options.get("output_dir", ""))
	if frame_format == "memory":
		output_dir = ""
	elif bool(options.get("use_output_dir", false)) and output_dir != "":
		pass
	elif output_dir == "":
		output_dir = _unique_dir("user://renders/tmp_" + Time.get_datetime_string_from_system().replace(":", "").replace("-", "").replace("T", "_"))
	else:
		output_dir = _unique_dir(output_dir)
	if output_dir != "" and not DirAccess.dir_exists_absolute(output_dir) and DirAccess.make_dir_recursive_absolute(output_dir) != OK:
		_restore_transport(was_playing, original_time)
		return {"ok": false, "error": "Could not create the render folder: %s" % output_dir, "frames_dir": output_dir, "frame_count": 0}
	var camera_id := str(options.get("camera_id", ""))
	var msaa := int(options.get("msaa", 2))
	var comp_active: bool = _document.get("compositor") != null and _document.compositor != null and _document.compositor.is_active()
	var transparent_bg := bool(options.get("transparent_bg", false))
	if comp_active:
		var layers: Array = _document.compositor.layers()
		if not layers.is_empty() and str((layers[0] as Dictionary).get("type", "")) != "scene_3d":
			transparent_bg = true
	var size := Vector2i(width, height)
	var reuse_probe: bool = bool(Prefs.get_value("render.reuse_probe", true)) \
		and _view.has_method("begin_capture_probe") \
		and _view.has_method("capture_probe_frame") \
		and _view.has_method("end_capture_probe")
	if reuse_probe:
		reuse_probe = bool(_view.begin_capture_probe(size, msaa, transparent_bg))
	var writer := _FrameWriter.new()
	var images: Array = []
	var stats := {"capture_ms": 0, "write_ms": 0, "wait_ms": 0}
	var failure := {}
	for index in range(frame_count):
		if cancel.is_valid() and bool(cancel.call()):
			failure = {"ok": false, "cancelled": true, "error": "Render cancelled.", "frames_dir": "", "frame_count": 0}
			break
		var time := start + float(index) / float(fps)
		if seek_override.is_valid():
			seek_override.call(time)
		elif _document.has_method("seek_sequence"):
			_document.seek_sequence(time, true)
		if _document.is_inside_tree():
			await _document.get_tree().process_frame
		if _document.rig_system != null and _document.rig_system.has_method("solve_ik"):
			_document.rig_system.solve_ik("")
		var camera := _camera_for(camera_id, height)
		var image: Image = null
		var captured_at := Time.get_ticks_msec()
		# Depth of field is passed only when the camera has it, so capture
		# implementations without the parameter keep working.
		var dof: Variant = camera["attributes"]
		if reuse_probe:
			if dof == null:
				image = await _view.capture_probe_frame(camera["transform"], camera["fov"])
			else:
				image = await _view.capture_probe_frame(camera["transform"], camera["fov"], dof)
		elif dof == null:
			image = await _view.capture_with_camera(size, msaa, camera["transform"], camera["fov"], transparent_bg)
		else:
			image = await _view.capture_with_camera(size, msaa, camera["transform"], camera["fov"], transparent_bg, dof)
		stats["capture_ms"] = int(stats["capture_ms"]) + Time.get_ticks_msec() - captured_at
		if image == null or image.is_empty():
			failure = {"ok": false, "error": "Capture failed at frame %d (%dx%d)." % [index + 1, width, height], "frames_dir": output_dir, "frame_count": index}
			break
		if image.get_width() != width or image.get_height() != height:
			image.resize(width, height, Image.INTERPOLATE_LANCZOS)
		if comp_active:
			image = _document.compositor.composite_frame(image, time, _document.media_system, width, height, _document.project_dir)
		var write_at := Time.get_ticks_msec()
		match frame_format:
			"memory":
				images.append(image)
			"raw":
				# Back-pressure: the encoder deletes each frame once it has it,
				# so a frame still on disk `max_pending` places back means the
				# encoder is behind. Wait for it instead of filling the disk.
				var waited_at := Time.get_ticks_msec()
				var behind := output_dir.path_join(raw_frame_name(index - max_pending))
				while index >= max_pending and FileAccess.file_exists(behind):
					if cancel.is_valid() and bool(cancel.call()):
						break
					await _document.get_tree().process_frame
				stats["wait_ms"] = int(stats["wait_ms"]) + Time.get_ticks_msec() - waited_at
				var raw_error := write_raw_frame(image, output_dir.path_join(raw_frame_name(index)))
				if raw_error != OK:
					failure = {"ok": false, "error": "Could not write frame %d (error %d)." % [index + 1, raw_error], "frames_dir": output_dir, "frame_count": index}
			_:
				writer.queue_png(image, output_dir.path_join(frame_name(index)))
				var png_error := writer.drain(WRITE_AHEAD)
				if png_error != "":
					failure = {"ok": false, "error": png_error, "frames_dir": output_dir, "frame_count": index}
		stats["write_ms"] = int(stats["write_ms"]) + Time.get_ticks_msec() - write_at
		if not failure.is_empty():
			break
		if progress.is_valid():
			progress.call(index + 1, frame_count)
	var tail_error := writer.drain(0)
	if failure.is_empty() and tail_error != "":
		failure = {"ok": false, "error": tail_error, "frames_dir": output_dir, "frame_count": frame_count}
	if reuse_probe:
		_view.end_capture_probe()
	if restore:
		_restore_transport(was_playing, original_time)
	last_stats = stats
	if not failure.is_empty():
		if bool(failure.get("cancelled", false)) and output_dir != "" and not bool(options.get("use_output_dir", false)):
			_remove_tree(output_dir)
		return failure
	return {
		"ok": true,
		"cancelled": false,
		"frames_dir": output_dir,
		"frame_count": frame_count,
		"width": width,
		"height": height,
		"fps": fps,
		"images": images,
		"frame_format": frame_format,
		"error": "",
	}


## One raw frame: width × height × 4 bytes of RGBA8, no header (the encoder
## knows the size from its manifest). Written to a temporary name and renamed,
## so a reader never sees a half-written frame.
static func write_raw_frame(image: Image, path: String) -> Error:
	var frame := image
	if frame.get_format() != Image.FORMAT_RGBA8:
		frame = image.duplicate() as Image
		frame.convert(Image.FORMAT_RGBA8)
	var part := path + ".part"
	var file := FileAccess.open(part, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_buffer(frame.get_data())
	file.close()
	return DirAccess.rename_absolute(part, path)


## Exports run uncapped: the editor's frame cap and V-Sync would otherwise
## pace every captured frame (each costs a few engine frames) to the display
## refresh, whatever the GPU could do.
func _begin_fast_session() -> void:
	_saved_session = {
		"max_fps": Engine.max_fps,
		"vsync": DisplayServer.window_get_vsync_mode(),
		"low_processor": OS.low_processor_usage_mode,
	}
	Engine.max_fps = 0
	OS.low_processor_usage_mode = false
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)


func _end_fast_session() -> void:
	if _saved_session.is_empty():
		return
	Engine.max_fps = int(_saved_session["max_fps"])
	OS.low_processor_usage_mode = bool(_saved_session["low_processor"])
	if DisplayServer.get_name() != "headless":
		var mode: DisplayServer.VSyncMode = _saved_session["vsync"]
		DisplayServer.window_set_vsync_mode(mode)
	_saved_session = {}


## PNG encoding is the slowest part of a PNG export and does not need the main
## thread: each frame is compressed on a worker while the next one renders.
## At most `ahead` frames are in flight, which bounds memory.
class _FrameWriter:
	var _tasks: Array = []
	var _errors: Array = []
	var _lock := Mutex.new()

	func queue_png(image: Image, path: String) -> void:
		var task := WorkerThreadPool.add_task(_save.bind(image, path), true, "Save PNG frame")
		_tasks.append(task)

	func _save(image: Image, path: String) -> void:
		var error := image.save_png(path)
		if error != OK:
			_lock.lock()
			_errors.append("Could not write %s (error %d)." % [path.get_file(), error])
			_lock.unlock()

	## Wait until no more than `ahead` saves are pending; returns the first
	## error seen, or "".
	func drain(ahead: int) -> String:
		while _tasks.size() > ahead:
			WorkerThreadPool.wait_for_task_completion(int(_tasks.pop_front()))
		_lock.lock()
		var first: String = str(_errors[0]) if not _errors.is_empty() else ""
		_lock.unlock()
		return first


func _restore_transport(was_playing: bool, original_time: float) -> void:
	if _document == null:
		return
	if _document.has_method("seek_sequence"):
		_document.seek_sequence(original_time, true)
	if was_playing and _document.has_method("play_sequence"):
		_document.play_sequence()


## The render camera for one frame: its transform, field of view and depth
## of field sized for `frame_height`. With no camera chosen the editor view
## renders, and it keeps the DOF of the document camera it looks through.
func _camera_for(camera_id: String, frame_height: int = 720) -> Dictionary:
	if camera_id != "" and _document != null:
		var node: Node3D = _document.nodes.get(camera_id)
		if node != null:
			var fov := 45.0
			var camera_node: Camera3D = node.get_node_or_null("Camera") as Camera3D
			if camera_node != null:
				fov = camera_node.fov
			else:
				var obj: Dictionary = _document.get_object(camera_id)
				fov = float(obj.get("camera_fov", 45.0))
			return {"transform": node.global_transform, "fov": fov,
				"attributes": _dof_for(camera_id, node.global_transform, fov, frame_height)}
	if _view != null:
		var editor_camera = _view.get("_camera")
		if editor_camera is Camera3D and is_instance_valid(editor_camera):
			var look_id := ""
			if _view.has_method("look_through_camera_id") and bool(_view.get("look_through")):
				look_id = str(_view.look_through_camera_id())
			return {"transform": editor_camera.global_transform, "fov": editor_camera.fov,
				"attributes": _dof_for(look_id, editor_camera.global_transform, editor_camera.fov, frame_height)}
	return {"transform": Transform3D.IDENTITY, "fov": 45.0, "attributes": null}


func _dof_for(camera_id: String, xform: Transform3D, fov: float, frame_height: int) -> CameraAttributes:
	if camera_id == "" or _view == null or not _view.has_method("dof_attributes_for"):
		return null
	return _view.dof_attributes_for(camera_id, xform, fov, frame_height)


func _unique_dir(base: String) -> String:
	var path := base
	var serial := 2
	while DirAccess.dir_exists_absolute(path) or FileAccess.file_exists(path):
		path = "%s_%d" % [base, serial]
		serial += 1
	return path


func _remove_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if dir.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
