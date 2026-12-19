extends Control
## Shared storage: typed Android paths (/sdcard/DCIM/Camera/...), All files
## access, the folder browser, the media import sheet, direct export paths
## and the editor's ask-then-retry flow.

const MainScene = preload("res://src/app/main.tscn")
const StorageAccess = preload("res://src/core/storage_access.gd")
const FileSniff = preload("res://src/core/file_sniff.gd")
const RenderExport = preload("res://src/core/render_export.gd")
const PathBrowserScript = preload("res://src/ui/components/path_browser.gd")
const MediaImportSheetScript = preload("res://src/ui/media_import_sheet.gd")

var _failures: Array[String] = []
var _oks := 0
var _root := ""


func _check(condition: bool, message: String) -> void:
	if condition:
		_oks += 1
		print("STORAGE OK: " + message)
	else:
		_failures.append(message)
		printerr("STORAGE FAIL: " + message)


func _ready() -> void:
	_root = ProjectSettings.globalize_path("user://storage_tests")
	_remove_tree(_root)
	DirAccess.make_dir_recursive_absolute(_root)
	_test_normalize()
	_test_access_rules()
	_test_list_dir()
	await _test_browser()
	await _test_sheet()
	_test_render_paths()
	_test_native_paths()
	await _test_editor_flow()
	StorageAccess.test_android = false
	StorageAccess.test_granted = -1
	_remove_tree(_root)
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("STORAGE %s (%d OK, %d FAIL)" % [status, _oks, _failures.size()])
	for failure in _failures:
		printerr("  - " + failure)
	get_tree().quit(0 if _failures.is_empty() else 1)


func _frames(n: int) -> void:
	for _i in range(n):
		await get_tree().process_frame


func _test_normalize() -> void:
	var cases := {
		"/sdcard/DCIM/Camera/VID_1.mp4": "/storage/emulated/0/DCIM/Camera/VID_1.mp4",
		"  /sdcard/DCIM/  ": "/storage/emulated/0/DCIM",
		"/sdcard": "/storage/emulated/0",
		"/mnt/sdcard/Movies/a.mov": "/storage/emulated/0/Movies/a.mov",
		"/storage/self/primary/DCIM/Camera": "/storage/emulated/0/DCIM/Camera",
		"\"/storage/emulated/0/DCIM/Camera/my clip.mp4\"": "/storage/emulated/0/DCIM/Camera/my clip.mp4",
		"file:///storage/emulated/0/DCIM/Camera/my%20clip.mp4": "/storage/emulated/0/DCIM/Camera/my clip.mp4",
		"/storage/emulated/0//DCIM///Camera/": "/storage/emulated/0/DCIM/Camera",
		"/storage/1234-ABCD/DCIM/x.mp4": "/storage/1234-ABCD/DCIM/x.mp4",
		"content://media/external/video/media/42": "content://media/external/video/media/42",
		"clip.mp4": "clip.mp4",
		"/sdcardX/a.mp4": "/sdcardX/a.mp4",
	}
	for raw in cases.keys():
		_check(StorageAccess.normalize(raw) == cases[raw], "normalize %s -> %s (got %s)" % [raw, cases[raw], StorageAccess.normalize(raw)])
	_check(StorageAccess.is_shared_path("/sdcard/DCIM/Camera/a.mp4"), "/sdcard paths are shared storage")
	_check(StorageAccess.is_shared_path("/storage/1234-ABCD/a.mp4"), "SD card paths are shared storage")
	_check(not StorageAccess.is_shared_path("/storage/emulated/0/Android/data/studio.prodot.app/files/a.mp4"), "the app's own external folder is not shared storage")
	_check(not StorageAccess.is_shared_path("content://x/y"), "content URIs are not shared paths")


func _test_access_rules() -> void:
	StorageAccess.test_android = false
	StorageAccess.test_granted = -1
	_check(StorageAccess.has_all_files(), "desktop platforms need no grant")
	_check(not StorageAccess.needs_access("/sdcard/DCIM/Camera/a.mp4"), "desktop never asks for access")
	StorageAccess.test_android = true
	StorageAccess.test_granted = 0
	_check(StorageAccess.needs_access("/sdcard/DCIM/Camera/a.mp4"), "Android without All files access needs it for /sdcard paths")
	_check(not StorageAccess.needs_access(ProjectSettings.globalize_path("user://x.mp4")), "app storage never needs it")
	var sniff := FileSniff.localize("/sdcard/DCIM/Camera/VID_1.mp4", ["mp4"], "video")
	_check(bool(sniff.get("needs_access", false)) and str(sniff.get("error", "")).contains("All files access"), "localize reports missing access instead of an unreadable file")
	var doc_script = load("res://src/core/document.gd")
	var doc = doc_script.new()
	add_child(doc)
	doc.new_project("Storage", "blank")
	doc.project_dir = _root.path_join("project")
	DirAccess.make_dir_recursive_absolute(doc.project_dir)
	var video: Dictionary = await doc.media_system.import_video_reference("/sdcard/DCIM/Camera/VID_1.mp4")
	_check(bool(video.get("needs_access", false)), "video import of a typed DCIM path asks for access, not \"not found\"")
	var audio: Dictionary = doc.media_system.import_audio("/sdcard/Music/song.mp3")
	_check(bool(audio.get("needs_access", false)), "audio import of a typed path asks for access")
	var seq: Dictionary = doc.media_system.import_image_sequence(PackedStringArray(["/sdcard/DCIM/shot/f1.png"]))
	_check(bool(seq.get("needs_access", false)), "image-sequence import of typed paths asks for access")
	StorageAccess.test_granted = 1
	_check(not StorageAccess.needs_access("/sdcard/DCIM/Camera/a.mp4"), "with All files access typed paths open directly")
	var missing: Dictionary = await doc.media_system.import_video_reference("/sdcard/DCIM/Camera/none.mp4")
	_check(not bool(missing.get("needs_access", false)) and str(missing.get("error", "")).contains("not found") and str(missing.get("error", "")).contains("Browse"), "a missing file with access says not found and how to find it")
	# A folder typed as a video path is reported as a folder.
	StorageAccess.test_android = false
	StorageAccess.test_granted = -1
	var folder := _root.path_join("clips")
	DirAccess.make_dir_recursive_absolute(folder)
	var as_folder: Dictionary = await doc.media_system.import_video_reference(folder + "/")
	_check(str(as_folder.get("folder", "")) == folder, "a folder path is recognised as a folder")
	var quoted_missing: Dictionary = await doc.media_system.import_video_reference("\"%s/none.mp4\"" % folder)
	_check(str(quoted_missing.get("error", "")).contains(folder + "/none.mp4") and str(quoted_missing.get("error", "")).contains("Type the folder path"), "quotes are stripped and the folder is suggested")
	doc.queue_free()


func _make_files() -> String:
	var dir := _root.path_join("DCIM/Camera")
	DirAccess.make_dir_recursive_absolute(dir.path_join("Sub"))
	DirAccess.make_dir_recursive_absolute(dir.path_join(".thumbnails"))
	for name in ["VID_1.mp4", "VID_2.MOV", "IMG_1.jpg", "notes.txt", ".hidden.mp4"]:
		var f := FileAccess.open(dir.path_join(name), FileAccess.WRITE)
		f.store_string("x".repeat(10 + name.length()))
		f.close()
	return dir


func _test_list_dir() -> void:
	StorageAccess.test_android = false
	StorageAccess.test_granted = -1
	var dir := _make_files()
	var listing := StorageAccess.list_dir(dir + "/", ["mp4", "mov"])
	_check(bool(listing["ok"]), "a folder lists")
	var names: Array = []
	for f in listing["files"]:
		names.append(str(f["name"]))
	names.sort()
	_check(names == ["VID_1.mp4", "VID_2.MOV"], "only matching files are listed, any letter case, hidden skipped (%s)" % str(names))
	_check(listing["dirs"] == ["Sub"], "sub-folders are listed without hidden ones")
	_check(str(listing["parent"]) == _root.path_join("DCIM"), "the parent folder is known")
	var gone := StorageAccess.list_dir(dir.path_join("nope"), ["mp4"])
	_check(not bool(gone["ok"]) and not bool(gone["needs_access"]), "a missing folder reports an error")
	StorageAccess.test_android = true
	StorageAccess.test_granted = 0
	var locked := StorageAccess.list_dir("/sdcard/DCIM/Camera", ["mp4"])
	_check(not bool(locked["ok"]) and bool(locked["needs_access"]), "a shared folder without access asks for it")
	StorageAccess.test_android = false
	StorageAccess.test_granted = -1


func _test_browser() -> void:
	var dir := _root.path_join("DCIM/Camera")
	var browser = PathBrowserScript.new()
	add_child(browser)
	browser.setup(["mp4", "mov"])
	browser.open(dir)
	await _frames(1)
	_check(browser.find_child("Entry_VID_1.mp4*", true, false) != null or _has_button_starting(browser, "VID_1.mp4"), "the browser shows the videos")
	_check(_has_button_starting(browser, "Sub"), "the browser shows sub-folders")
	var chosen: Array = []
	browser.file_chosen.connect(func(p: String) -> void: chosen.append(p))
	_button_starting(browser, "VID_1.mp4").pressed.emit()
	_check(chosen == [dir.path_join("VID_1.mp4")], "tapping a file chooses it")
	_button_starting(browser, "Sub").pressed.emit()
	await _frames(1)
	_check(browser.current == dir.path_join("Sub"), "tapping a folder opens it")
	(browser.find_child("Up", true, false) as Button).pressed.emit()
	await _frames(1)
	_check(browser.current == dir, "Up goes back")
	browser.queue_free()
	var seq_browser = PathBrowserScript.new()
	add_child(seq_browser)
	seq_browser.setup(["jpg", "png"], "Use as image sequence")
	seq_browser.open(dir)
	await _frames(1)
	var got: Array = []
	seq_browser.folder_chosen.connect(func(_f: String, files: PackedStringArray) -> void: got.append(files))
	var action: Button = seq_browser.find_child("FolderAction", true, false)
	_check(action != null and action.text.contains("(1)"), "the folder action counts the images")
	if action != null:
		action.pressed.emit()
		_check(got.size() == 1 and (got[0] as PackedStringArray).size() == 1, "the folder action hands over every image")
	StorageAccess.test_android = true
	StorageAccess.test_granted = 0
	var asked: Array = []
	seq_browser.access_requested.connect(func(p: String) -> void: asked.append(p))
	seq_browser.open("/sdcard/DCIM/shot")
	await _frames(1)
	_check(seq_browser.find_child("Place_Camera", true, false) != null, "Android shows quick places (Camera, Movies...)")
	var allow: Button = seq_browser.find_child("AllowAccess", true, false)
	_check(allow != null, "without access the browser offers Allow all files access")
	if allow != null:
		allow.pressed.emit()
		_check(asked == ["/storage/emulated/0/DCIM/shot"], "the request names the folder")
	StorageAccess.test_android = false
	StorageAccess.test_granted = -1
	seq_browser.queue_free()


func _test_sheet() -> void:
	var dir := _root.path_join("DCIM/Camera")
	var sheet = MediaImportSheetScript.new()
	add_child(sheet)
	sheet.setup(null)
	await _frames(1)
	var videos: Array = []
	sheet.video_import_requested.connect(func(uri: String, _o: Dictionary) -> void: videos.append(uri))
	sheet.set_video_path(dir + "/")
	sheet.submit_video()
	await _frames(1)
	_check(videos.is_empty() and sheet.video_browser().current == dir, "Import on a folder opens the folder instead of failing")
	_button_starting(sheet.video_browser(), "VID_2.MOV").pressed.emit()
	_check(sheet._video_path == dir.path_join("VID_2.MOV"), "picking a file fills the path")
	sheet.set_video_path("'%s'" % dir.path_join("VID_1.mp4"))
	sheet.submit_video()
	_check(videos == [dir.path_join("VID_1.mp4")], "a quoted file path is imported clean")
	_check(sheet.find_child("VideoBrowse", true, false) != null and sheet.find_child("AudioBrowse", true, false) != null, "video and audio have a system-picker button")
	var audios: Array = []
	sheet.audio_import_requested.connect(func(uri: String) -> void: audios.append(uri))
	sheet.set_audio_path(dir)
	sheet.submit_audio()
	_check(audios.is_empty() and sheet.audio_browser().current == dir, "a folder typed for audio opens the browser")
	sheet.queue_free()


func _test_render_paths() -> void:
	StorageAccess.test_android = true
	StorageAccess.test_granted = 1
	_check(RenderExport.resolve_writable_path("/sdcard/Movies/shot.mp4", "mp4") == "/storage/emulated/0/Movies/shot.mp4", "with All files access exports go exactly to the typed path")
	_check(RenderExport.resolve_writable_path("/sdcard/Movies/shot", "gif") == "/storage/emulated/0/Movies/shot.gif", "the extension is still enforced")
	StorageAccess.test_granted = 0
	_check(RenderExport.resolve_writable_path("/sdcard/Movies/shot.mp4", "mp4") == "user://renders/shot.mp4", "without it exports are staged and published as before")
	_check(RenderExport.resolve_writable_path("my_clip", "zip") == RenderExport.writable_output_root().path_join("my_clip.zip"), "bare names are unchanged")
	StorageAccess.test_android = false
	StorageAccess.test_granted = -1


func _test_native_paths() -> void:
	# Java opens files with java.io.File: a user:// path made the frame
	# extractor fail with "Could not create the proxy folder: user://...".
	var AndroidVideo = load("res://src/core/android_video.gd")
	var proj := "user://projects/p1/video_refs/vid_3"
	var native: String = AndroidVideo.native_path(proj)
	_check(native == ProjectSettings.globalize_path(proj) and not native.contains("://"),
		"native_path globalizes user:// for the Java bridge")
	_check(AndroidVideo.native_path("/storage/emulated/0/DCIM/Camera/a.mp4") == "/storage/emulated/0/DCIM/Camera/a.mp4",
		"native_path keeps absolute paths")
	_check(AndroidVideo.native_path("content://media/external/video/1") == "content://media/external/video/1",
		"native_path keeps content URIs")
	var source := FileAccess.get_file_as_string("res://src/core/android_video.gd")
	_check(source.contains("_frames.extract(native_path(video_path), native_path(out_dir)"),
		"frame extraction hands Java native video and output paths")
	for call in ["_storage.publishMedia(native_path(", "_storage.scanFile(native_path(", "_encoder.encode(json, native_path(", "_encoder.probe(native_path("]:
		_check(source.contains(call), "Java bridge call uses native_path: %s" % call)


func _test_editor_flow() -> void:
	var main: Control = MainScene.instantiate()
	add_child(main)
	await _frames(2)
	main._on_new_project_requested("Storage UI", "study")
	await _frames(3)
	var editor = main._editor
	_check(editor != null, "editor opened")
	if editor == null:
		return
	StorageAccess.test_android = true
	StorageAccess.test_granted = 1
	var ran: Array = []
	editor.request_storage_access(func() -> void: ran.append("now"))
	_check(ran == ["now"], "with access granted the work runs at once")
	StorageAccess.test_granted = 0
	editor._on_media_import_video("/sdcard/DCIM/Camera/VID_1.mp4", {})
	await _frames(2)
	_check(editor._overlay.has_modal() and _label_texts(editor._overlay).has(StorageAccess.ACCESS_TITLE), "importing a typed DCIM path asks for All files access")
	_check(_button_with_text(editor._overlay, "Open settings") != null, "the dialog opens Android's settings")
	var retried: Array = []
	editor._overlay.close_modal()
	editor.request_storage_access(func() -> void: retried.append(1))
	await _frames(1)
	var open_settings := _button_with_text(editor._overlay, "Open settings")
	if open_settings != null:
		open_settings.pressed.emit()
	await _frames(1)
	_check(editor._storage_request_open, "the app waits for the user to come back")
	StorageAccess.test_granted = 1
	editor._notification(NOTIFICATION_APPLICATION_RESUMED)
	await _frames(3)
	_check(retried == [1], "coming back with access on runs the import again")
	_check(not editor._storage_request_open, "the request is finished")
	StorageAccess.test_granted = 0
	editor._overlay.close_modal()
	editor._open_settings("import")
	await _frames(2)
	var texts := _label_texts(editor._overlay)
	_check(texts.has("All files access") and texts.has("Off"), "Settings > Import shows the All files access state")
	_check(editor._overlay.find_child("AllowAllFiles", true, false) != null, "Settings > Import offers to allow it")
	editor._overlay.close_modal()
	editor._open_media_import_sheet()
	await _frames(2)
	_check(editor._overlay.find_child("VideoBrowser", true, false) != null and editor._overlay.find_child("Place_Camera", true, false) != null, "the media sheet offers Camera, Movies and other places on Android")
	editor._overlay.close_modal()
	StorageAccess.test_android = false
	StorageAccess.test_granted = -1
	await _frames(1)


func _has_button_starting(root: Node, prefix: String) -> bool:
	return _button_starting(root, prefix) != null


func _button_starting(root: Node, prefix: String) -> Button:
	for node in root.find_children("*", "Button", true, false):
		if (node as Button).text.begins_with(prefix):
			return node
	return null


func _button_with_text(root: Node, text: String) -> Button:
	for node in root.find_children("*", "Button", true, false):
		if (node as Button).text == text and (node as Button).is_visible_in_tree():
			return node
	return null


func _label_texts(root: Node) -> Array:
	var out: Array = []
	for node in root.find_children("*", "Label", true, false):
		out.append((node as Label).text)
	return out


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.include_hidden = true
	for sub in dir.get_directories():
		_remove_tree(path.path_join(sub))
	for f in dir.get_files():
		dir.remove(f)
	DirAccess.remove_absolute(path)
