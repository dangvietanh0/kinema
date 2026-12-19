extends VBoxContainer
## A small folder browser for typed shared-storage paths.
##
## Shows one folder: Up, its sub-folders and the files with the wanted
## extensions (newest first, with size). Tapping a folder opens it, tapping a
## file emits `file_chosen`. With `folder_action` set, a button emits
## `folder_chosen` with every listed file (an image sequence). When Android
## needs All files access to read the folder, a button emits
## `access_requested` instead.

signal file_chosen(path: String)
signal folder_chosen(path: String, files: PackedStringArray)
signal access_requested(path: String)

const StorageAccess = preload("res://src/core/storage_access.gd")
const MAX_ROWS := 80
## Quick places on the primary shared storage.
const PLACES := [
	["Camera", "/storage/emulated/0/DCIM/Camera"],
	["Movies", "/storage/emulated/0/Movies"],
	["Pictures", "/storage/emulated/0/Pictures"],
	["Download", "/storage/emulated/0/Download"],
	["Music", "/storage/emulated/0/Music"],
]

var exts: Array = []
var folder_action := ""
var current := ""
var places_visible := true
var _listing: Dictionary = {}


func _ready() -> void:
	add_theme_constant_override("separation", 4)


func setup(extensions: Array, folder_action_label: String = "") -> void:
	exts = extensions
	folder_action = folder_action_label


func open(path: String) -> Dictionary:
	current = StorageAccess.normalize(path)
	_listing = StorageAccess.list_dir(current, exts)
	_rebuild()
	return _listing


func listing() -> Dictionary:
	return _listing


func _rebuild() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	if StorageAccess.is_android() and places_visible:
		var places := HFlowContainer.new()
		places.add_theme_constant_override("h_separation", 4)
		places.add_theme_constant_override("v_separation", 4)
		add_child(places)
		for entry in PLACES:
			var target: String = entry[1]
			var b := Kit.text_button(entry[0], "folder", false, true)
			b.name = "Place_" + str(entry[0])
			b.pressed.connect(func() -> void: open(target))
			places.add_child(b)
	if current == "":
		return
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	add_child(head)
	var up := Kit.icon_button("chevron-up", "Parent folder")
	up.name = "Up"
	up.disabled = str(_listing.get("parent", "")) == ""
	up.pressed.connect(func() -> void: open(str(_listing.get("parent", ""))))
	head.add_child(up)
	var where := Kit.mono_label(current, Kit.TYPE_CAPTION, Kit.TEXT_MUTED)
	where.clip_text = true
	where.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(where)
	if not bool(_listing.get("ok", false)):
		var why := Kit.label(str(_listing.get("error", "")), Kit.TYPE_CAPTION, Kit.WARNING)
		why.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		add_child(why)
		if bool(_listing.get("needs_access", false)):
			var allow := Kit.text_button("Allow all files access", "unlock", true, true)
			allow.name = "AllowAccess"
			allow.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			allow.pressed.connect(func() -> void: access_requested.emit(current))
			add_child(allow)
		return
	var files: Array = _listing.get("files", [])
	if folder_action != "" and not files.is_empty():
		var all := PackedStringArray()
		for f in files:
			all.append(str(f["path"]))
		var use := Kit.text_button("%s (%d)" % [folder_action, all.size()], "check", true, true)
		use.name = "FolderAction"
		use.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		var folder := current
		use.pressed.connect(func() -> void: folder_chosen.emit(folder, all))
		add_child(use)
	var rows := 0
	for d in _listing.get("dirs", []):
		if rows >= MAX_ROWS:
			break
		rows += 1
		var target := current.path_join(str(d))
		var b := _row(str(d), "folder", "")
		b.pressed.connect(func() -> void: open(target))
		add_child(b)
	for f in files:
		if rows >= MAX_ROWS:
			break
		rows += 1
		var path := str(f["path"])
		var date := Time.get_datetime_string_from_unix_time(int(f["modified"]), true).substr(0, 16) if int(f["modified"]) > 0 else ""
		var b := _row(str(f["name"]), "film" if str(f["name"]).get_extension().to_lower() in ["mp4", "m4v", "mov", "ogv"] else "image", "%s  %s" % [StorageAccess.human_size(int(f["size"])), date])
		b.pressed.connect(func() -> void: file_chosen.emit(path))
		add_child(b)
	var total := (_listing.get("dirs", []) as Array).size() + files.size()
	if total == 0:
		add_child(Kit.label("No matching files here.", Kit.TYPE_CAPTION, Kit.TEXT_DIM))
	elif total > rows:
		add_child(Kit.label("%d more not shown." % (total - rows), Kit.TYPE_CAPTION, Kit.TEXT_DIM))


func _row(text: String, icon_name: String, detail: String) -> Button:
	var b := Kit.text_button(text if detail == "" else "%s   ·   %s" % [text, detail], icon_name, false, true)
	b.name = "Entry_" + text.validate_node_name()
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return b
