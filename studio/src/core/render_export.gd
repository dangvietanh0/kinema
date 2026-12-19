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
const StorageAccess = preload("res://src/core/storage_access.gd")


static func default_output_root(platform: String = OS.get_name()) -> String:
	if AndroidVideoScript.is_android(platform):
		var docs := OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
		if docs != "":
			return docs.path_join(ANDROID_OUTPUT_SUBDIR)
		# No shared Documents folder (restricted profile / sandbox): keep the
		# same "Prodot Studio/rendered" layout inside app storage so paths shown
		# to the user stay consistent.
		return OS.get_user_data_dir().path_join(ANDROID_OUTPUT_SUBDIR)
	return "user://renders"


static func writable_output_root(platform: String = OS.get_name()) -> String:
	# Android 10+ Scoped Storage uses staging inside user://renders before
	# publishing via ProdotStorage.publish_media into public MediaStore folders.
	if AndroidVideoScript.is_android(platform):
		return "user://renders"
	return "user://renders"


static func resolve_writable_path(raw_path: String, ext: String, default_stem: String = "prodot_export") -> String:
	var clean_ext := ext.trim_prefix(".").to_lower()
	var path := raw_path.strip_edges()
	if path == "":
		return writable_output_root().path_join("%s.%s" % [default_stem, clean_ext])
	# Bare filename or relative path -> route inside writable_output_root().
	if not path.begins_with("user://") and not path.begins_with("res://") and not path.is_absolute_path():
		path = writable_output_root().path_join(path)
	elif StorageAccess.is_android() and not path.begins_with("user://"):
		var shared := StorageAccess.normalize(path)
		if StorageAccess.is_shared_path(shared) and StorageAccess.has_all_files():
			# All files access: write exactly where the user asked
			# (/sdcard/Movies/shot.mp4); publish_file() then only registers
			# it with the media scanner.
			path = shared
			DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		else:
			# Without it, shared paths cannot be opened by FileAccess or
			# ZIPPacker; stage in user://renders and publish through
			# MediaStore to Documents/Prodot Studio/rendered.
			path = writable_output_root().path_join(path.get_file())
	if clean_ext != "" and path.get_extension().to_lower() != clean_ext:
		path = path.get_basename() + "." + clean_ext
	return path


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


const LEGACY_WRITE_PERMISSION := "android.permission.WRITE_EXTERNAL_STORAGE"

## Call when an export starts. On Android 9 and older the shared Documents
## folder needs a runtime grant; asking up front lets the user answer while the
## frames render, so publish_file() can copy the result out at the end.
static func prepare_shared_output() -> void:
	if not AndroidVideoScript.is_android():
		return
	var backend = AndroidVideoScript.new()
	if backend.needs_legacy_write_permission():
		OS.request_permission(LEGACY_WRITE_PERMISSION)


static func publish_file(local_path: String, kind: String = "", remove_staged_on_android: bool = false) -> Dictionary:
	var abs_path := ProjectSettings.globalize_path(local_path)
	if not AndroidVideoScript.is_android():
		return {"ok": true, "published": false, "path": local_path, "public_path": ""}
	var backend = AndroidVideoScript.new()
	var mime := mime_for_path(abs_path, kind)
	if StorageAccess.is_shared_path(abs_path) and FileAccess.file_exists(abs_path):
		# Written straight into shared storage (All files access).
		backend.scan_file(abs_path, mime)
		return {"ok": true, "published": true, "path": abs_path, "public_path": abs_path, "uri": ""}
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
	if bool(res.get("needsPermission", false)):
		# Ask again so the next export can publish; this one stays in app
		# storage and the caller reports that local path.
		OS.request_permission(LEGACY_WRITE_PERMISSION)
	return {"ok": true, "published": false, "path": local_path, "public_path": "", "error": str(res.get("error", ""))}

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
	return bool(zip_directory_ex(source_dir, zip_path).get("ok", false))


static func zip_directory_ex(source_dir: String, zip_path: String) -> Dictionary:
	var abs_source := ProjectSettings.globalize_path(source_dir) if source_dir.begins_with("user://") or source_dir.begins_with("res://") else source_dir
	var dir := DirAccess.open(abs_source)
	if dir == null:
		dir = DirAccess.open(source_dir)
	if dir == null:
		return {"ok": false, "error": "Could not open rendered frames folder: %s" % source_dir}
	var names := PackedStringArray()
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if not dir.current_is_dir() and not entry.begins_with("."):
			names.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	if names.is_empty():
		return {"ok": false, "error": "No PNG frames were found to package."}
	names.sort()

	var resolved_zip := ProjectSettings.globalize_path(zip_path) if zip_path.begins_with("user://") or zip_path.begins_with("res://") else zip_path
	var parent := resolved_zip.get_base_dir()
	if parent != "" and not DirAccess.dir_exists_absolute(parent):
		var mk_err := DirAccess.make_dir_recursive_absolute(parent)
		if mk_err != OK:
			return {"ok": false, "error": "Could not create archive folder %s (error %d)." % [parent, mk_err]}

	var packer := ZIPPacker.new()
	var open_err := packer.open(resolved_zip)
	# PNG frames are already deflate-compressed: storing them is several times
	# faster than compressing them again and the archive is no larger.
	if open_err == OK:
		packer.compression_level = 0
	if open_err != OK:
		return {"ok": false, "error": "Could not open ZIP archive %s (error %d)." % [resolved_zip.get_file(), open_err]}
	var ok := true
	var fail_reason := ""
	for name in names:
		var bytes := FileAccess.get_file_as_bytes(source_dir.path_join(name))
		if bytes.is_empty():
			bytes = FileAccess.get_file_as_bytes(abs_source.path_join(name))
		if bytes.is_empty():
			ok = false
			fail_reason = "Frame file was empty or unreadable: " + name
			break
		if packer.start_file(name) != OK:
			ok = false
			fail_reason = "ZIPPacker start_file failed for " + name
			break
		if packer.write_file(bytes) != OK:
			ok = false
			fail_reason = "ZIPPacker write_file failed for " + name
			break
		if packer.close_file() != OK:
			ok = false
			fail_reason = "ZIPPacker close_file failed for " + name
			break
	packer.close()
	if not ok:
		DirAccess.remove_absolute(resolved_zip)
		return {"ok": false, "error": fail_reason}
	return {"ok": true, "error": "", "path": zip_path}
