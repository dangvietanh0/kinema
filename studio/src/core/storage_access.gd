extends RefCounted
## Shared storage: ordinary paths such as /sdcard/DCIM/Camera/clip.mp4.
##
## On Android 11 and newer an app sees other apps' files in shared storage
## only through MediaStore, and only the media types it holds a permission
## for. Godot opens /storage/emulated/0/... through MediaStore, so without a
## grant a typed path to a camera video reads as "not found". With "All
## files access" (MANAGE_EXTERNAL_STORAGE) Godot treats every path like app
## storage, so imports read and exports write those paths directly. Android
## 10 and older use the legacy READ/WRITE_EXTERNAL_STORAGE grants.
##
## The system picker (Browse) needs no permission: it hands over content://
## URIs, which the importers already copy.

const AndroidVideoScript = preload("res://src/core/android_video.gd")

const ALL_FILES := "android.permission.MANAGE_EXTERNAL_STORAGE"
const LEGACY_READ := "android.permission.READ_EXTERNAL_STORAGE"
const LEGACY_WRITE := "android.permission.WRITE_EXTERNAL_STORAGE"
const SHARED_ROOT := "/storage/emulated/0"
## Spellings of the primary shared storage people type or copy from file
## managers.
const ROOT_ALIASES := ["/sdcard", "/mnt/sdcard", "/storage/self/primary", "/mnt/user/0/primary", "/storage/sdcard0", "/mnt/sdcard0"]
const ACCESS_TITLE := "Allow access to all files"
const ACCESS_MESSAGE := "To open and save ordinary paths such as /sdcard/DCIM/Camera, Prodot Studio needs All files access. Android opens its settings: turn on Prodot Studio there, then come back. Browse works without it."

## Tests: -1 uses the real state, 0 / 1 force it.
static var test_granted := -1
## Tests: treat the platform as Android.
static var test_android := false
static var _status_cache: Dictionary = {}
static var _status_stamp := -100000


static func is_android() -> bool:
	return test_android or AndroidVideoScript.is_android()


## Cleans a typed or pasted path: quotes, file:// URLs, backslashes, doubled
## slashes, a trailing slash and the /sdcard family of aliases.
static func normalize(raw: String) -> String:
	var p := raw.strip_edges()
	while p.length() >= 2 and ((p.begins_with("\"") and p.ends_with("\"")) or (p.begins_with("'") and p.ends_with("'"))):
		p = p.substr(1, p.length() - 2).strip_edges()
	if p.begins_with("file://"):
		p = p.substr(7).uri_decode()
	if p.contains("://"):
		return p
	if not p.begins_with("/"):
		return p
	while p.contains("//"):
		p = p.replace("//", "/")
	for alias in ROOT_ALIASES:
		if p == alias or p.begins_with(alias + "/"):
			p = SHARED_ROOT + p.substr((alias as String).length())
			break
	if p.length() > 1 and p.ends_with("/"):
		p = p.substr(0, p.length() - 1)
	return p


## A path in shared storage (internal shared storage or an SD card).
static func is_shared_path(path: String) -> bool:
	var p := normalize(path)
	return p.begins_with("/storage/") and not p.begins_with("/storage/emulated/0/Android/data/")


## {ok, sdk, allFiles, read, write, root}. Off Android everything is allowed.
static func status(refresh: bool = false) -> Dictionary:
	if test_granted >= 0:
		return {"ok": true, "sdk": 34, "allFiles": test_granted == 1, "read": test_granted == 1, "write": test_granted == 1, "root": SHARED_ROOT}
	if not is_android():
		return {"ok": true, "sdk": 0, "allFiles": true, "read": true, "write": true, "root": ""}
	var now := Time.get_ticks_msec()
	if not refresh and not _status_cache.is_empty() and now - _status_stamp < 1000:
		return _status_cache
	var out: Dictionary = {}
	var backend = AndroidVideoScript.new()
	out = backend.storage_status()
	if out.is_empty():
		var granted := OS.get_granted_permissions()
		var all := granted.has(ALL_FILES)
		out = {"ok": true, "sdk": 30, "allFiles": all, "read": all or granted.has(LEGACY_READ), "write": all or granted.has(LEGACY_WRITE), "root": SHARED_ROOT}
	_status_cache = out
	_status_stamp = now
	return out


static func has_all_files(refresh: bool = false) -> bool:
	return bool(status(refresh).get("allFiles", false))


## True when `path` is in shared storage and the app cannot open it yet.
static func needs_access(path: String) -> bool:
	return is_android() and is_shared_path(path) and not has_all_files()


## Asks for access: the All files access settings page on Android 11+, the
## legacy runtime dialog before. The answer is not reported back for the
## settings page; check has_all_files(true) when the app resumes.
static func request_access() -> void:
	_status_stamp = -100000
	if not is_android() or test_granted >= 0:
		return
	var sdk := int(status(true).get("sdk", 30))
	if sdk >= 30:
		OS.request_permission(ALL_FILES)
	else:
		OS.request_permission(LEGACY_READ)
		OS.request_permission(LEGACY_WRITE)


static func access_error(path: String) -> String:
	return "%s cannot be opened yet: allow All files access, or use Browse to pick the file." % normalize(path)


## Lists a folder: sub-folders (by name) and files with one of `exts`
## (newest first). {ok, path, parent, dirs, files: [{name, path, size,
## modified}], error, needs_access}.
static func list_dir(path: String, exts: Array, limit: int = 300) -> Dictionary:
	var p := normalize(path)
	var out := {"ok": false, "path": p, "parent": "", "dirs": [], "files": [], "error": "", "needs_access": false}
	if p == "":
		out["error"] = "Type a folder path."
		return out
	if p != "/":
		out["parent"] = p.get_base_dir()
	if needs_access(p):
		out["needs_access"] = true
		out["error"] = access_error(p)
		return out
	var dir := DirAccess.open(p)
	if dir == null:
		out["error"] = "%s is not a folder that can be read." % p
		out["needs_access"] = is_android() and is_shared_path(p)
		return out
	dir.include_hidden = false
	var wanted: Array = []
	for e in exts:
		wanted.append(str(e).to_lower())
	var dirs: Array = []
	for d in dir.get_directories():
		if not str(d).begins_with("."):
			dirs.append(str(d))
	dirs.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	var files: Array = []
	for f in dir.get_files():
		var name := str(f)
		if name.begins_with("."):
			continue
		if not wanted.is_empty() and not name.get_extension().to_lower() in wanted:
			continue
		var full := p.path_join(name)
		files.append({"name": name, "path": full, "size": _size_of(full), "modified": FileAccess.get_modified_time(full)})
	files.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["modified"]) != int(b["modified"]):
			return int(a["modified"]) > int(b["modified"])
		return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	if files.size() > limit:
		files.resize(limit)
	out["dirs"] = dirs
	out["files"] = files
	out["ok"] = true
	return out


static func is_dir(path: String) -> bool:
	var p := normalize(path)
	return p.begins_with("/") and DirAccess.dir_exists_absolute(p)


static func _size_of(path: String) -> int:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return -1
	var n := f.get_length()
	f.close()
	return n


static func human_size(bytes: int) -> String:
	if bytes < 0:
		return ""
	if bytes < 1024:
		return "%d B" % bytes
	if bytes < 1024 * 1024:
		return "%.0f KB" % (bytes / 1024.0)
	if bytes < 1024 * 1024 * 1024:
		return "%.1f MB" % (bytes / 1048576.0)
	return "%.2f GB" % (bytes / 1073741824.0)
