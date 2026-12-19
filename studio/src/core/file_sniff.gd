extends RefCounted
## File-type detection for imports.
##
## The Android system file picker returns `content://` URIs. Many document
## providers (Downloads, Recent, Drive, Photos) build them from an opaque id
## such as `content://…/document/msf%3A1000012345`, so the URI has no file
## extension at all. Godot's `Image.load_from_file` and every importer that
## dispatches on `get_extension()` then rejected a correct .hdr/.png/.wav as an
## "unsupported format".
##
## This module reads the first bytes of the file and recognises it by its
## signature. Binary signatures are authoritative (a PNG renamed to .jpg still
## loads as PNG); text formats fall back to the URI extension first.
## `localize()` copies a file whose URI cannot be used directly into
## `user://import_cache/<name>.<ext>`, so loaders that need a real path with
## the right extension (Image, AudioStream*, MediaMetadataRetriever) work.

const StorageAccess = preload("res://src/core/storage_access.gd")
const CACHE_DIR := "user://import_cache"
const HEAD_BYTES := 4096
const COPY_CHUNK := 1 << 20

## Extensions that share one loader.
const ALIASES := {"jpeg": "jpg", "m4v": "mp4", "frag": "glsl"}

## Formats whose signature identifies them without doubt.
const BINARY_KINDS := ["hdr", "exr", "png", "jpg", "webp", "wav", "ogg", "ogv", "mp3",
	"mp4", "mov", "glb", "fbx", "blend", "res"]


static func canonical(ext: String) -> String:
	var e := ext.to_lower().trim_prefix(".")
	return str(ALIASES.get(e, e))


static func _find_ascii(bytes: PackedByteArray, ascii: String) -> int:
	var probe := ascii.to_ascii_buffer()
	for i in range(0, bytes.size() - probe.size() + 1):
		if _bytes_equal(bytes, i, ascii):
			return i
	return -1


static func _bytes_equal(bytes: PackedByteArray, offset: int, ascii: String) -> bool:
	var probe := ascii.to_ascii_buffer()
	if bytes.size() < offset + probe.size():
		return false
	for i in probe.size():
		if bytes[offset + i] != probe[i]:
			return false
	return true


## Detect a file kind from its leading bytes. Returns a canonical extension
## (`hdr`, `png`, `jpg`, …) or "" when the bytes are not recognised.
static func sniff(bytes: PackedByteArray) -> String:
	var n := bytes.size()
	if n < 4:
		return ""
	# Images
	if _bytes_equal(bytes, 0, "#?RADIANCE") or _bytes_equal(bytes, 0, "#?RGBE"):
		return "hdr"
	if bytes[0] == 0x76 and bytes[1] == 0x2F and bytes[2] == 0x31 and bytes[3] == 0x01:
		return "exr"
	if bytes[0] == 0x89 and _bytes_equal(bytes, 1, "PNG"):
		return "png"
	if n >= 3 and bytes[0] == 0xFF and bytes[1] == 0xD8 and bytes[2] == 0xFF:
		return "jpg"
	if _bytes_equal(bytes, 0, "RIFF") and _bytes_equal(bytes, 8, "WEBP"):
		return "webp"
	# Audio / video
	if _bytes_equal(bytes, 0, "RIFF") and _bytes_equal(bytes, 8, "WAVE"):
		return "wav"
	if _bytes_equal(bytes, 0, "OggS"):
		# The first Ogg page names the codec ("\x80theora" / "\x01vorbis"); the
		# page header holds NUL bytes, so search the bytes, not a string.
		return "ogv" if _find_ascii(bytes.slice(0, mini(n, 512)), "theora") >= 0 else "ogg"
	if _bytes_equal(bytes, 0, "ID3"):
		return "mp3"
	if n >= 12 and _bytes_equal(bytes, 4, "ftyp"):
		return "mov" if _bytes_equal(bytes, 8, "qt  ") else "mp4"
	if n >= 8 and (_bytes_equal(bytes, 4, "moov") or _bytes_equal(bytes, 4, "mdat") or _bytes_equal(bytes, 4, "wide")):
		return "mov"
	# MPEG audio frame sync (after the ID3 check; JPEG's FF D8 does not match).
	if bytes[0] == 0xFF and (bytes[1] & 0xE0) == 0xE0 and (bytes[1] & 0x06) != 0:
		return "mp3"
	# 3D / engine binaries
	if _bytes_equal(bytes, 0, "glTF"):
		return "glb"
	if _bytes_equal(bytes, 0, "Kaydara FBX Binary"):
		return "fbx"
	if _bytes_equal(bytes, 0, "BLENDER"):
		return "blend"
	if _bytes_equal(bytes, 0, "RSRC") or _bytes_equal(bytes, 0, "RSCC"):
		return "res"
	return _sniff_text(bytes)


static func _sniff_text(bytes: PackedByteArray) -> String:
	var text := bytes.slice(0, mini(bytes.size(), HEAD_BYTES)).get_string_from_utf8()
	var head := text.strip_edges()
	if head == "":
		return ""
	if head.begins_with("[gd_resource"):
		return "tres"
	if head.begins_with("[gd_scene"):
		return "tscn"
	if head.begins_with("; FBX ") or text.contains("FBXHeaderExtension:"):
		return "fbx"
	if text.contains("shader_type "):
		return "gdshader"
	if head.begins_with("<") and text.to_lower().contains("<materialx"):
		return "mtlx"
	if head.begins_with("{"):
		return "gltf" if text.contains("\"asset\"") and text.contains("\"version\"") else "json"
	if text.contains("void mainImage") or text.contains("gl_FragColor") or text.contains("#version "):
		return "glsl"
	if head.begins_with("v ") or head.begins_with("mtllib ") or text.contains("\nv ") or text.contains("\nf "):
		return "obj"
	return ""


## The file name a URI carries, decoded. A SAF document id such as
## `primary%3ADownload%2Fsky.hdr` decodes to `primary:Download/sky.hdr`, whose
## last segment is the real name.
static func uri_file_name(uri: String) -> String:
	var raw := uri.get_file()
	if raw.contains("?"):
		raw = raw.get_slice("?", 0)
	if raw.contains("#"):
		raw = raw.get_slice("#", 0)
	var decoded := raw.uri_decode()
	if decoded.contains("/"):
		decoded = decoded.get_file()
	if decoded.contains(":"):
		decoded = decoded.get_slice(":", decoded.get_slice_count(":") - 1)
	return decoded


## The URI's own extension, canonical, or "" when it has none that looks like
## one (opaque ids such as `msf:1000012345` have none).
static func uri_extension(uri: String) -> String:
	var ext := uri_file_name(uri).get_extension()
	if ext == "" or ext.length() > 8 or not ext.is_valid_identifier():
		return ""
	return canonical(ext)


## The extension to import a file as, chosen from `allowed`. Binary signatures
## win; then the URI's extension; then a text signature. "" = not importable.
static func resolve_extension(uri: String, head: PackedByteArray, allowed: Array) -> String:
	var allowed_canon := []
	for a in allowed:
		allowed_canon.append(canonical(str(a)))
	var sniffed := sniff(head)
	var from_uri := uri_extension(uri)
	if sniffed in BINARY_KINDS and sniffed in allowed_canon:
		return sniffed
	if from_uri in allowed_canon:
		return from_uri
	if sniffed in allowed_canon:
		return sniffed
	return ""


## A readable name for the error message when a file is rejected.
static func describe(uri: String, head: PackedByteArray) -> String:
	var sniffed := sniff(head)
	if sniffed != "":
		return ".%s" % sniffed
	var from_uri := uri_extension(uri)
	return ".%s" % from_uri if from_uri != "" else "an unrecognised file"


static func read_head(uri: String, count: int = HEAD_BYTES) -> PackedByteArray:
	var file := FileAccess.open(uri, FileAccess.READ)
	if file == null:
		return PackedByteArray()
	var bytes := file.get_buffer(count)
	file.close()
	return bytes


## Base name (no extension) to show and store for an imported file. Opaque
## provider ids fall back to `fallback`.
static func display_base_name(uri: String, fallback: String) -> String:
	if uri_extension(uri) == "":
		return fallback
	var base := uri_file_name(uri).get_basename().strip_edges()
	return base if base != "" else fallback


## Make a file usable by path-and-extension based loaders.
## Returns {ok, path, ext, name, temp, error}. `path` is the original URI when
## it is a local file whose extension already matches; otherwise a copy in
## CACHE_DIR (call `release()` when done with it).
static func localize(uri: String, allowed: Array, fallback_name: String = "import") -> Dictionary:
	# Typed paths: /sdcard/..., quotes, file:// URLs.
	uri = StorageAccess.normalize(uri)
	var head := read_head(uri)
	if head.is_empty():
		if StorageAccess.needs_access(uri):
			return {"ok": false, "needs_access": true, "error": StorageAccess.access_error(uri)}
		return {"ok": false, "error": "This file could not be read."}
	var ext := resolve_extension(uri, head, allowed)
	var name := display_base_name(uri, fallback_name)
	if ext == "":
		var supported := []
		for a in allowed:
			supported.append("." + str(a))
		return {"ok": false, "ext": "", "name": name,
			"error": "This file looks like %s. Supported: %s." % [describe(uri, head), ", ".join(supported)]}
	var is_local := not uri.contains("://") or uri.begins_with("user://") or uri.begins_with("res://")
	if is_local and canonical(uri.get_extension()) == ext:
		return {"ok": true, "path": uri, "ext": ext, "name": name, "temp": false, "error": ""}
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	var safe := _safe(name)
	var target := CACHE_DIR.path_join("%s_%d.%s" % [safe, Time.get_ticks_usec(), ext])
	if not copy_file(uri, target):
		if FileAccess.file_exists(target):
			DirAccess.remove_absolute(target)
		return {"ok": false, "ext": ext, "name": name, "error": "This file could not be copied for import."}
	return {"ok": true, "path": ProjectSettings.globalize_path(target), "ext": ext, "name": name, "temp": true, "error": ""}


static func release(info: Dictionary) -> void:
	if bool(info.get("temp", false)):
		var path := str(info.get("path", ""))
		if path != "" and FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


## Streamed copy so a large video does not need to fit in memory.
static func copy_file(source: String, destination: String) -> bool:
	var input := FileAccess.open(source, FileAccess.READ)
	if input == null:
		return false
	var output := FileAccess.open(destination, FileAccess.WRITE)
	if output == null:
		input.close()
		return false
	var copied := 0
	while true:
		var chunk := input.get_buffer(COPY_CHUNK)
		if chunk.is_empty():
			break
		output.store_buffer(chunk)
		copied += chunk.size()
		if chunk.size() < COPY_CHUNK:
			break
	var ok := output.get_error() == OK and copied > 0
	output.close()
	input.close()
	return ok


## Remove stale copies left by an import that was interrupted.
static func clear_cache() -> void:
	var dir := DirAccess.open(CACHE_DIR)
	if dir == null:
		return
	for f in dir.get_files():
		dir.remove(f)


static func _safe(value: String) -> String:
	var out := ""
	for ch in value:
		out += ch if (ch.is_valid_identifier() or ch.is_valid_int() or ch == "-") else "_"
	out = out.strip_edges().left(48)
	return out if out != "" else "import"
