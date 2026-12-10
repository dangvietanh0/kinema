extends RefCounted
## Render output helpers.
##
## Still captures are plain PNG files. Frame sequences are captured as numbered
## PNGs and packaged with Godot's own ZIPPacker, so the archive is a real ZIP
## that any editor or video tool can open. There is no video encoder here;
## MP4 export would require a native encoder and is deliberately not faked.

const FRAME_PREFIX := "frame_"
const FRAME_SUFFIX := ".png"
const ANDROID_OUTPUT_SUBDIR := "Prodot Studio/rendered"
const AndroidVideoScript = preload("res://src/core/android_video.gd")


static func default_output_root(platform: String = OS.get_name()) -> String:
	if AndroidVideoScript.is_android(platform):
		var docs := OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
		if docs != "":
			return docs.path_join(ANDROID_OUTPUT_SUBDIR)
		return OS.get_user_data_dir().path_join("rendered")
	return "user://renders"


static func writable_output_root(platform: String = OS.get_name()) -> String:
	# Android 10+ Scoped Storage uses staging inside user://renders before
	# publishing via ProdotStorage.publish_media into public MediaStore folders.
	if AndroidVideoScript.is_android(platform):
		return "user://renders"
	return "user://renders"


static func mime_for_path(path: String, kind: String = "") -> String:
	var ext := path.get_extension().to_lower()
	match ext:
		"png": return "image/png"
		"gif": return "image/gif"
		"mp4", "m4v": return "video/mp4"
		"zip": return "application/zip"
		"glb": return "model/gltf-binary"
		"gltf": return "model/gltf+json"
		"json": return "application/json"
	if kind == "image":
		return "image/png"
	if kind == "video":
		return "video/mp4"
	return "application/octet-stream"


static func publish_file(local_path: String, kind: String = "", remove_staged_on_android: bool = false) -> Dictionary:
	var abs_path := ProjectSettings.globalize_path(local_path)
	if not AndroidVideoScript.is_android():
		return {"ok": true, "published": false, "path": local_path, "public_path": ""}
	var backend = AndroidVideoScript.new()
	var mime := mime_for_path(abs_path, kind)
	var display_name := abs_path.get_file()
	var res: Dictionary = backend.publish_media(abs_path, display_name, mime, ANDROID_OUTPUT_SUBDIR)
	if bool(res.get("ok", false)) and bool(res.get("published", false)):
		if remove_staged_on_android and abs_path.begins_with(ProjectSettings.globalize_path("user://")):
			DirAccess.remove_absolute(abs_path)
		var pub_path := str(res.get("publicPath", abs_path))
		return {
			"ok": true,
			"published": true,
			"path": pub_path,
			"public_path": pub_path,
			"uri": str(res.get("uri", "")),
		}
	return {"ok": true, "published": false, "path": local_path, "public_path": ""}

## Zero-padded frame name, e.g. frame_0007.png.
static func frame_name(index: int) -> String:
	return "%s%04d%s" % [FRAME_PREFIX, index, FRAME_SUFFIX]

## Directory for a new sequence render, e.g. user://renders/sequence_2026-10-23_142233.
static func sequence_dir(root: String = "user://renders") -> String:
	var stamp := Time.get_datetime_string_from_system().replace(":", "").replace("T", "_").replace("-", "")
	var base := root.path_join("sequence_" + stamp)
	var path := base
	var serial := 2
	while DirAccess.dir_exists_absolute(path) or FileAccess.file_exists(path):
		path = "%s_%d" % [base, serial]
		serial += 1
	return path

## A collision-free PNG path for a single still.
static func still_path(root: String = "user://renders", label: String = "still") -> String:
	return _unique_path(root, label, ".png")

## A collision-free ZIP path for a frame sequence.
static func archive_path(root: String = "user://renders", label: String = "sequence") -> String:
	return _unique_path(root, label, ".zip")

static func _unique_path(root: String, label: String, extension: String) -> String:
	var stamp := Time.get_datetime_string_from_system().replace(":", "").replace("T", "_").replace("-", "")
	var base := root.path_join("%s_%s" % [label, stamp])
	var path := base + extension
	var serial := 2
	while FileAccess.file_exists(path):
		path = "%s_%d%s" % [base, serial, extension]
		serial += 1
	return path

## Package every regular file in a directory into a ZIP archive.
##
## Files are written in name order so frame sequences stay ordered. Returns
## false when the source cannot be read, contains no files, or the archive
## cannot be written.
static func zip_directory(source_dir: String, zip_path: String) -> bool:
	var dir := DirAccess.open(source_dir)
	if dir == null:
		return false
	var names := PackedStringArray()
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if not dir.current_is_dir() and not entry.begins_with("."):
			names.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	if names.is_empty():
		return false
	names.sort()

	var parent := zip_path.get_base_dir()
	if parent != "" and not DirAccess.dir_exists_absolute(parent):
		if DirAccess.make_dir_recursive_absolute(parent) != OK:
			return false

	var packer := ZIPPacker.new()
	if packer.open(zip_path) != OK:
		return false
	var ok := true
	for name in names:
		var bytes := FileAccess.get_file_as_bytes(source_dir.path_join(name))
		if bytes.is_empty():
			ok = false
			break
		if packer.start_file(name) != OK:
			ok = false
			break
		if packer.write_file(bytes) != OK:
			ok = false
			break
		if packer.close_file() != OK:
			ok = false
			break
	packer.close()
	if not ok:
		DirAccess.remove_absolute(zip_path)
	return ok
