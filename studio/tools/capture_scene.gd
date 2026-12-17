extends SceneTree
## One-off provenance converter: capture a panel's static chrome as a scene.
##
## The panel is built through its normal code fallback, laid out at the desktop
## reference size, then every runtime-only node is stripped. Remaining nodes get
## an owner so the resulting .tscn is editable in the Godot editor.
##
## Usage:
##   godot --headless --path studio --script res://tools/capture_scene.gd -- \
##     --target=outliner --out=res://src/ui/scenes/outliner_panel.tscn

const TARGETS := {
	"outliner": {
		"script": "res://src/ui/outliner.gd",
		"name": "OutlinerPanel",
		"setup_doc": true,
		"strip_children": [
			"TreeScroll/ListMargin/List",
		],
	},
	"inspector": {
		"script": "res://src/ui/inspector.gd",
		"name": "InspectorPanel",
		"setup_doc": true,
		"strip_children": [
			"SectionsScroll/SectionsMargin/Sections",
			"Footer/ActionsRow",
		],
	},
	"settings": {
		"script": "res://src/ui/settings_panel.gd",
		"name": "SettingsPanel",
		"setup_doc": false,
		"strip_children": [],
	},
	"interface": {
		"script": "res://src/ui/interface_sheet.gd",
		"name": "InterfaceSheet",
		"setup_doc": false,
		"strip_children": [],
	},
}

const CAPTURE_SIZE := Vector2(1280.0, 800.0)

# Font overrides created by Kit point at runtime FontFile instances. Packing
# those would bake the full face and glyph atlas into the .tscn, so the
# converter swaps them for the committed .fontdata resources.
const FONT_FILES := {
	"IBM Plex Sans": "res://assets/fonts/IBMPlexSans-Regular.fontdata",
	"IBM Plex Sans Medm": "res://assets/fonts/IBMPlexSans-Medium.fontdata",
	"IBM Plex Sans SemiBold": "res://assets/fonts/IBMPlexSans-SemiBold.fontdata",
	"IBM Plex Mono": "res://assets/fonts/IBMPlexMono-Regular.fontdata",
}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var target_id := ""
	var out_path := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--target="):
			target_id = arg.trim_prefix("--target=")
		elif arg.begins_with("--out="):
			out_path = arg.trim_prefix("--out=")
	if not TARGETS.has(target_id):
		printerr("CAPTURE ERROR: --target must be one of %s" % [TARGETS.keys()])
		quit(1)
		return
	if out_path == "" or not out_path.begins_with("res://"):
		printerr("CAPTURE ERROR: --out must be a res:// path")
		quit(1)
		return
	var target: Dictionary = TARGETS[target_id]
	var script_path := str(target["script"])
	var script := load(script_path)
	if script == null:
		printerr("CAPTURE ERROR: cannot load %s" % script_path)
		quit(1)
		return

	var doc_script := load("res://src/core/document.gd")
	if doc_script == null:
		printerr("CAPTURE ERROR: cannot load document script")
		quit(1)
		return
	var doc = doc_script.new()
	root.add_child(doc)
	doc.new_project("Capture", "blank")
	doc.fps = 24
	doc.duration = 8.0
	doc.add_empty()
	doc.material_system.create_material("Capture material")

	var host := Control.new()
	host.name = "CaptureHost"
	host.size = CAPTURE_SIZE
	root.add_child(host)

	var panel: Control = script.new()
	panel.name = str(target["name"])
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	host.add_child(panel)
	await process_frame
	await process_frame
	if bool(target["setup_doc"]) and panel.has_method("setup"):
		panel.setup(doc)
		await process_frame
		await process_frame

	var stripped := 0
	for path in target["strip_children"]:
		var container := panel.get_node_or_null(NodePath(str(path)))
		if container != null:
			for child in container.get_children():
				stripped += _count_nodes(child)
				container.remove_child(child)
				child.free()
	stripped += _strip_runtime(panel)
	_externalize_fonts(panel)

	_assign_owners(panel, panel)
	var packed := PackedScene.new()
	var pack_error := packed.pack(panel)
	if pack_error != OK:
		printerr("CAPTURE ERROR: pack failed (%d)" % pack_error)
		quit(1)
		return
	var save_error := ResourceSaver.save(packed, out_path)
	if save_error != OK:
		printerr("CAPTURE ERROR: save failed (%d) for %s" % [save_error, out_path])
		quit(1)
		return
	var bytes := FileAccess.get_file_as_bytes(out_path).size()
	print("CAPTURE %s nodes=%d stripped=%d bytes=%d"
		% [out_path, _count_nodes(panel), stripped, bytes])
	quit(0)


func _strip_runtime(node: Node) -> int:
	var stripped := 0
	for child in node.get_children():
		if _is_runtime(child):
			stripped += _count_nodes(child)
			node.remove_child(child)
			child.free()
		else:
			stripped += _strip_runtime(child)
	return stripped


func _is_runtime(node: Node) -> bool:
	return node.is_in_group("runtime_only") \
		or node is SubViewport or node is Timer or node is PopupMenu or node is Window \
		or node.has_meta("capture_exclude")


func _externalize_fonts(node: Node) -> void:
	for prop in node.get_property_list():
		var prop_name := str(prop.get("name", ""))
		if not prop_name.begins_with("theme_override_fonts/"):
			continue
		var font: Font = node.get(prop_name) as Font
		if not font is FontFile:
			continue
		var file := font as FontFile
		var mapped := str(FONT_FILES.get(file.font_name, ""))
		if mapped == "":
			printerr("CAPTURE WARNING: no .fontdata mapping for %s" % file.font_name)
			continue
		node.set(prop_name, load(mapped))
	for child in node.get_children():
		_externalize_fonts(child)


func _assign_owners(root: Node, node: Node) -> void:
	for child in node.get_children():
		child.owner = root
		_assign_owners(root, child)


func _count_nodes(node: Node) -> int:
	var count := 1
	for child in node.get_children():
		count += _count_nodes(child)
	return count
