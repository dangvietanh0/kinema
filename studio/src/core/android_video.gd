extends RefCounted
## Android MP4 backend facade.
##
## Real MP4 export exists only in the Android Java MediaCodec backend. On
## Linux/headless this facade reports `available = false` with a concrete
## reason and never touches `JavaClassWrapper`. GDScript only builds manifests
## and polls the Java thread; it never pretends to encode video itself.

const ENCODER_CLASS := "studio.prodot.media.ProdotVideoEncoder"
const FRAMES_CLASS := "studio.prodot.media.ProdotVideoFrames"
const STORAGE_CLASS := "studio.prodot.media.ProdotStorage"
const REASON := "MP4 encoding uses the Android MediaCodec backend. Build the Android APK to export MP4."
const FRAMES_REASON := "Video frame extraction uses the Android MediaCodec backend. Build the Android APK to import MP4/MOV references."
const DEFAULT_PATTERN := "frame_%04d.png"
const ENCODE_TIMEOUT_BASE := 120.0
const ENCODE_TIMEOUT_PER_FRAME := 0.5
const ENCODE_TIMEOUT_FLOOR := 300.0

## `OS.get_name()` reports "Android" with a capital A. Every Android gate goes
## through these two helpers so no caller can compare against a lowercase
## spelling the engine never returns.
static func is_android(platform: String = OS.get_name()) -> bool:
	return platform == "Android"


static func video_reference_supported(platform: String = OS.get_name()) -> bool:
	return is_android(platform)


var _encoder = null
var _frames = null
var _storage = null
var _checked := false
var _available := false
var _reason := REASON


func available() -> bool:
	if _checked:
		return _available
	_checked = true
	_available = false
	_reason = REASON
	if not is_android():
		return false
	# Inside the Godot Android Editor, custom APK Java sources (studio.prodot.media.*)
	# are not bundled in classes.dex; avoid triggering a C++ JavaClassWrapper error.
	if OS.has_feature("editor"):
		_reason = REASON
		return false
	if not Engine.has_singleton("JavaClassWrapper"):
		_reason = "The Android Java bridge is not available in this runtime."
		return false
	var wrapper = Engine.get_singleton("JavaClassWrapper")
	if wrapper == null:
		_reason = "The Android Java bridge is not available in this runtime."
		return false
	var wrapped = wrapper.wrap(ENCODER_CLASS)
	if wrapped == null:
		_reason = "The Android MediaCodec backend is not staged in this build."
		return false
	_encoder = wrapped
	_available = true
	_reason = ""
	return true


func reason() -> String:
	if not _checked:
		available()
	return _reason


func frames_available() -> bool:
	if not is_android() or OS.has_feature("editor"):
		return false
	if _frames == null:
		if not Engine.has_singleton("JavaClassWrapper"):
			return false
		var wrapper = Engine.get_singleton("JavaClassWrapper")
		if wrapper == null:
			return false
		_frames = wrapper.wrap(FRAMES_CLASS)
	return _frames != null


func storage_available() -> bool:
	if not is_android() or OS.has_feature("editor"):
		return false
	if _storage == null:
		if not Engine.has_singleton("JavaClassWrapper"):
			return false
		var wrapper = Engine.get_singleton("JavaClassWrapper")
		if wrapper == null:
			return false
		_storage = wrapper.wrap(STORAGE_CLASS)
	return _storage != null


## Java opens files with java.io.File, which knows nothing about Godot's
## user:// and res:// prefixes: every path handed to the bridge goes through
## this. Absolute paths and content:// URIs pass through unchanged.
static func native_path(path: String) -> String:
	if path.begins_with("user://") or path.begins_with("res://"):
		return ProjectSettings.globalize_path(path)
	return path


func publish_media(source_path: String, display_name: String, mime_type: String, relative_subdir: String = "Prodot Studio/rendered") -> Dictionary:
	if not storage_available():
		return {"ok": false, "published": false, "error": "Shared Android storage bridge is unavailable."}
	var raw = _storage.publishMedia(native_path(source_path), relative_subdir, mime_type, display_name)
	var parsed: Variant = JSON.parse_string(str(raw))
	if parsed is Dictionary:
		return parsed as Dictionary
	return {"ok": false, "published": false, "error": "Unreadable storage bridge result."}


## Shared-storage access state from ProdotStorage.storageStatus():
## {ok, sdk, allFiles, read, write, root}. {} when the bridge is missing.
func storage_status() -> Dictionary:
	if not storage_available():
		return {}
	var parsed: Variant = JSON.parse_string(str(_storage.storageStatus()))
	return parsed as Dictionary if parsed is Dictionary else {}


## Registers a file written straight into shared storage with the media
## scanner (Gallery, Files).
func scan_file(path: String, mime_type: String) -> bool:
	if not storage_available():
		return false
	var done: Variant = _storage.scanFile(native_path(path), mime_type)
	return done is bool and done


## Android 9 and older write shared files directly and need the runtime
## WRITE_EXTERNAL_STORAGE grant; MediaStore (Android 10+) never does.
func needs_legacy_write_permission() -> bool:
	if not storage_available():
		return false
	var needed: Variant = _storage.needsLegacyWritePermission()
	return needed is bool and needed


## The encoder can take raw RGBA frames while the renderer is still running.
## Older Java backends lack the key and keep the PNG-then-encode path.
func supports_streaming() -> bool:
	if not available():
		return false
	return bool(capabilities().get("streaming_raw", false))


func capabilities() -> Dictionary:
	if not available():
		return {
			"supported": false,
			"reason": reason(),
			"avc": [],
			"aac": [],
			"max_width": 0,
			"max_height": 0,
			"supports_4k": false,
			"supports_1440p": false,
			"supports_high_profile": false,
			"supports_vbr": false,
		}
	var raw = _encoder.capabilities()
	var parsed: Variant = JSON.parse_string(str(raw))
	var result: Dictionary = parsed if parsed is Dictionary else {}
	if not result.has("supported"):
		result["supported"] = true
	if not result.has("reason"):
		result["reason"] = ""
	# The Java backend reports all four booleans from the real MediaCodecInfo
	# data. Derive them from the raw advertised limits when an older backend
	# only returns max sizes and profile arrays, never inventing support.
	var max_width := int(result.get("max_width", 0))
	var max_height := int(result.get("max_height", 0))
	var profiles: Array = result.get("profiles", []) if result.get("profiles", []) is Array else []
	result["supports_4k"] = bool(result.get("supports_4k", max_width >= 3840 and max_height >= 2160))
	result["supports_1440p"] = bool(result.get("supports_1440p", max_width >= 2560 and max_height >= 1440))
	result["supports_high_profile"] = bool(result.get("supports_high_profile", profiles.has(8)))
	result["supports_vbr"] = bool(result.get("supports_vbr", result.get("vbr", false)))
	return result


func encode(manifest: Dictionary, output_path: String) -> Dictionary:
	if not available():
		return {"ok": false, "error": reason()}
	# Java ignores a second encode while one is running. Without this check the
	# caller would poll the previous run's status and report its result (or a
	# stale error) for the new export.
	# (JavaClass methods are not visible to has_method(), so call it directly.)
	var running: Variant = _encoder.isRunning()
	if running is bool and running:
		return {"ok": false, "error": "A previous MP4 encode is still finishing. Wait a moment and export again."}
	var json := JSON.stringify(manifest)
	_encoder.encode(json, native_path(output_path))
	return {"ok": true, "error": ""}


func poll() -> Dictionary:
	if not available():
		return {"state": "unavailable", "progress": 0.0, "done": false, "error": reason()}
	var done := bool(_encoder.done())
	var progress := int(_encoder.progress())
	var error := str(_encoder.error())
	return {
		"state": "done" if done and error == "" else ("error" if error != "" else "encoding"),
		"progress": clampf(float(progress) / 100.0, 0.0, 1.0),
		"percent": progress,
		"done": done,
		"error": error,
	}


func cancel() -> void:
	if available() and _encoder != null:
		_encoder.cancel()


## Bounded poll budget for one encode: 120 s of fixed overhead plus half a
## second per rendered frame, never below 300 s. A wedged native encoder must
## fail the export instead of leaving the sheet busy forever.
static func encode_timeout_seconds(frame_count: int) -> float:
	return maxf(ENCODE_TIMEOUT_FLOOR, ENCODE_TIMEOUT_BASE + ENCODE_TIMEOUT_PER_FRAME * float(maxi(0, frame_count)))


func probe(path: String) -> Dictionary:
	if not available():
		return {"ok": false, "error": reason()}
	var raw = _encoder.probe(native_path(path))
	var parsed: Variant = JSON.parse_string(str(raw))
	if not parsed is Dictionary:
		return {"ok": false, "error": "The Android backend returned an unreadable probe result."}
	var result: Dictionary = parsed
	result["ok"] = not result.has("error") or str(result.get("error", "")) == ""
	return result


func extract_frames(video_path: String, out_dir: String, fps: int, max_width: int) -> Dictionary:
	if not frames_available():
		return {"ok": false, "error": FRAMES_REASON}
	var raw = _frames.extract(native_path(video_path), native_path(out_dir), maxi(1, fps), maxi(1, max_width))
	var parsed: Variant = JSON.parse_string(str(raw))
	if not parsed is Dictionary:
		return {"ok": false, "error": "The Android frame backend returned an unreadable result."}
	var started: Dictionary = parsed
	if not bool(started.get("started", false)):
		return started
	while not bool(_frames.done()):
		await Engine.get_main_loop().process_frame
	var finished: Variant = JSON.parse_string(str(_frames.result()))
	if not finished is Dictionary:
		return {"ok": false, "error": "The Android frame backend returned an unreadable result."}
	return finished


func cancel_frames() -> void:
	if frames_available() and _frames != null:
		_frames.cancel()


## Build the manifest the Java encoder reads. Frame count is the range times
## fps, matching the PNGs SequenceRenderer writes.
func build_manifest(options: Dictionary) -> Dictionary:
	var fps := maxi(1, int(options.get("fps", 24)))
	var start := float(options.get("start", 0.0))
	var end := float(options.get("end", start + 1.0))
	var count := int(options.get("frame_count", 0))
	if count <= 0:
		count = maxi(1, int(round(maxf(1.0 / float(fps), end - start) * float(fps))))
	var audio_out: Array = []
	var project_dir := str(options.get("project_dir", ""))
	if project_dir.begins_with("user://") or project_dir.begins_with("res://"):
		project_dir = ProjectSettings.globalize_path(project_dir)
	for raw in options.get("audio", []):
		if not raw is Dictionary:
			continue
		var track: Dictionary = raw
		var path := str(track.get("path", track.get("file", "")))
		if path == "":
			continue
		if path.begins_with("user://") or path.begins_with("res://"):
			path = ProjectSettings.globalize_path(path)
		elif project_dir != "" and not path.is_absolute_path():
			path = project_dir.path_join(path)
		audio_out.append({
			"path": path,
			"start": float(track.get("start", 0.0)),
			"trimStart": float(track.get("trimStart", track.get("trim_start", 0.0))),
			"trimEnd": float(track.get("trimEnd", track.get("trim_end", 0.0))),
			"volume": clampf(float(track.get("volume", 1.0)), 0.0, 1.0),
			"fadeIn": float(track.get("fadeIn", track.get("fade_in", 0.0))),
			"fadeOut": float(track.get("fadeOut", track.get("fade_out", 0.0))),
		})
	var raw_frame_dir := str(options.get("frame_dir", options.get("frameDir", "")))
	if raw_frame_dir.begins_with("user://") or raw_frame_dir.begins_with("res://"):
		raw_frame_dir = ProjectSettings.globalize_path(raw_frame_dir)
	var even_width := maxi(2, int(options.get("width", 1920)) & ~1)
	var even_height := maxi(2, int(options.get("height", 1080)) & ~1)
	return {
		"width": even_width,
		"height": even_height,
		"fps": fps,
		"start": start,
		"bitrate": maxi(1, int(options.get("bitrate", 12000000))),
		"audioBitrate": maxi(8000, int(options.get("audio_bitrate", options.get("audioBitrate", 192000)))),
		"frameDir": raw_frame_dir,
		"framePattern": str(options.get("frame_pattern", options.get("framePattern", DEFAULT_PATTERN))),
		"frameFormat": str(options.get("frame_format", options.get("frameFormat", "png"))),
		"streaming": bool(options.get("streaming", false)),
		"frameCount": count,
		"audio": audio_out,
	}


func manifest_json(options: Dictionary) -> String:
	return JSON.stringify(build_manifest(options))


## Verify a finished MP4: file exists, probe succeeds, duration is within one
## frame and the expected tracks are present. The UI calls this before it ever
## shows a success result.
func verify(path: String, expected_audio: bool, fps: int, expected_duration: float) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "error": "The MP4 file was not written."}
	var info := probe(path)
	if not bool(info.get("ok", false)):
		return {"ok": false, "error": str(info.get("error", "Probe failed."))}
	var duration := float(info.get("duration", 0.0))
	var tolerance := 1.5 / float(maxi(1, fps))
	if absf(duration - expected_duration) > tolerance:
		return {"ok": false, "error": "Probe duration %.3f s does not match the requested %.3f s." % [duration, expected_duration]}
	if not bool(info.get("video", false)):
		return {"ok": false, "error": "The MP4 has no video track."}
	if expected_audio and not bool(info.get("audio", false)):
		return {"ok": false, "error": "The MP4 has no audio track."}
	return {"ok": true, "probe": info, "error": ""}
