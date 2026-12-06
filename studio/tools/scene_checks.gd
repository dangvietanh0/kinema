extends RefCounted
## Structural checks for authored scene files.
##
## The checks are deliberately about facts a scene file can prove: it loads,
## every saved node is owned and editable, `%Name` references resolve, no
## runtime-only node was captured, sibling names are unique, interactive
## targets keep the touch floor, and the scene carries the manifest the shell
## expects. Behavior stays in the scripts; this file never needs a document.

const MANIFESTS := {
	"res://src/app/editor.tscn": {
		"root_type": "Control",
		"required": {
			"Layout": "VBoxContainer",
			"WorkspaceBar": "PanelContainer",
			"ContextBar": "PanelContainer",
			"WorkspaceHost": "Control",
			"SceneWorkspace": "Control",
			"GraphWorkspace": "Control",
			"MaterialWorkspace": "Control",
			"Instrumentation": "PanelContainer",
			"FloatingLayer": "Control",
			"RigFloat": "PanelContainer",
			"RenderFloat": "PanelContainer",
			"Overlay": "Control",
			"Menus": "Control",
		},
	},
	"res://src/app/scene_workspace.tscn": {
		"root_type": "Control",
		"required": {
			"Body": "HBoxContainer",
			"StageMount": "Control",
			"RightColumn": "VBoxContainer",
			"OutlinerPanel": "PanelContainer",
			"InspectorPanel": "PanelContainer",
			"BottomBand": "PanelContainer",
			"TimelineMount": "Control",
			"TransportMount": "PanelContainer",
			"OverlayHost": "Control",
			"WorkspaceOverlay": "Control",
		},
		## The column can fully release: both panels hidden means 0 dp.
		"required_methods": [
			"set_panel_hidden", "panel_hidden", "right_column_visible",
		],
	},
	"res://src/ui/scenes/workspace_panel.tscn": {
		"root_type": "Control",
		"required": {
			"Scrim": "ColorRect",
			"Panel": "PanelContainer",
			"Column": "VBoxContainer",
			"HeaderMargin": "MarginContainer",
			"Header": "HBoxContainer",
			"Title": "Label",
			"Badge": "Label",
			"Close": "Button",
			"ContentHost": "VBoxContainer",
		},
	},
	"res://src/ui/scenes/transport_bar.tscn": {
		"root_type": "PanelContainer",
		"required": {
			"Row": "HBoxContainer",
			"Play": "Button",
			"Skip": "Button",
			"Time": "Button",
			"Assign": "Button",
			"AddKey": "Button",
			"Animate": "Button",
		},
	},
	"res://src/app/graph_workspace.tscn": {
		"root_type": "Control",
		"required": {
			"Layout": "VBoxContainer",
			"NarrowBar": "HBoxContainer",
			"TracksPanel": "PanelContainer",
			"CanvasMount": "Control",
			"LibraryPanel": "PanelContainer",
			"StripMount": "VBoxContainer",
			"TimelineMount": "VBoxContainer",
			"WorkspaceOverlay": "Control",
		},
	},
	"res://src/ui/scenes/graph_tracks_panel.tscn": {
		"root_type": "PanelContainer",
		"required": {
			"Column": "VBoxContainer",
			"Header": "HBoxContainer",
			"Title": "Label",
			"Chevron": "Button",
			"Body": "ScrollContainer",
			"Rows": "VBoxContainer",
			"Empty": "Label",
		},
	},
	"res://src/ui/scenes/saved_graphs_panel.tscn": {
		"root_type": "PanelContainer",
		"required": {
			"Column": "VBoxContainer",
			"Header": "HBoxContainer",
			"Title": "Label",
			"Chevron": "Button",
			"Body": "ScrollContainer",
			"List": "VBoxContainer",
			"Empty": "VBoxContainer",
			"EmptyTitle": "Label",
		},
	},
	"res://src/app/material_workspace.tscn": {
		"root_type": "Control",
		"required": {
			"Layout": "VBoxContainer",
			"NarrowBar": "HBoxContainer",
			"MaterialsButton": "Button",
			"ShadingPanel": "VBoxContainer",
			"WorkspaceOverlay": "Control",
		},
		"required_methods": [
			"shading_panel", "set_target", "assign_bar",
		],
	},
	"res://src/app/rig_float.tscn": {
		"root_type": "PanelContainer",
		"required": {
			"Column": "VBoxContainer",
			"Header": "HBoxContainer",
			"Title": "Label",
			"Badge": "Label",
			"Chevron": "Button",
			"Close": "Button",
			"Body": "VBoxContainer",
			"ResizeGrip": "Control",
		},
	},
	"res://src/app/render_float.tscn": {
		"root_type": "PanelContainer",
		"required": {
			"Column": "VBoxContainer",
			"Header": "HBoxContainer",
			"Title": "Label",
			"Badge": "Label",
			"Chevron": "Button",
			"Close": "Button",
			"Body": "VBoxContainer",
			"ResizeGrip": "Control",
		},
	},
	"res://src/ui/scenes/rig_panel.tscn": {
		"root_type": "VBoxContainer",
		"required": {
			"RigModeLabel": "Label",
			"RigModeHint": "Label",
			"RigScroll": "ScrollContainer",
			"Content": "VBoxContainer",
			"RigEmptyState": "VBoxContainer",
			"AddRigButton": "Button",
			"ImportModelButton": "Button",
			"Sections": "VBoxContainer",
			"RigPicker": "OptionButton",
			"BoneInspector": "VBoxContainer",
			"SkinSection": "VBoxContainer",
			"BoneKeysSection": "VBoxContainer",
		},
	},
	"res://src/ui/scenes/render_panel.tscn": {
		"root_type": "VBoxContainer",
		"required": {
			"Tabs": "HBoxContainer",
			"RenderTab": "Button",
			"ExportTab": "Button",
			"RenderPage": "ScrollContainer",
			"RenderBox": "VBoxContainer",
			"ExportPage": "ScrollContainer",
			"ScopeLabel": "Label",
			"AnimationsToggle": "Button",
			"SelectionToggle": "Button",
			"ExportButton": "Button",
		},
	},
	"res://src/ui/scenes/menu_panel.tscn": {
		"root_type": "Control",
		"required": {
			"Scrim": "ColorRect",
			"Panel": "PanelContainer",
			"Column": "VBoxContainer",
			"Header": "MarginContainer",
			"Eyebrow": "Label",
			"Subtitle": "Label",
			"Scroll": "ScrollContainer",
			"RowsBox": "VBoxContainer",
			"EmptyMargin": "MarginContainer",
			"EmptyLabel": "Label",
		},
	},
	"res://src/ui/scenes/timeline_header.tscn": {
		"root_type": "VBoxContainer",
		"required": {
			"PaneHeader": "PanelContainer",
			"ClipSelector": "Button",
			"DopeTab": "Button",
			"GraphTab": "Button",
			"PrevSegment": "Button",
			"NextSegment": "Button",
			"SegmentLabel": "Label",
			"GraphHeader": "PanelContainer",
			"GraphHeaderWide": "HBoxContainer",
			"GraphHeaderNarrow": "VBoxContainer",
			"MergedHeader": "PanelContainer",
			"MergedRow": "HBoxContainer",
			"MoreButton": "Button",
		},
	},
	"res://src/ui/scenes/workspace_bar.tscn": {
		"root_type": "PanelContainer",
		"required": {
			"Row": "HBoxContainer",
			"SwitchHost": "HBoxContainer",
			"Divider": "ColorRect",
			"ToolHost": "ScrollContainer",
		},
	},
	"res://src/ui/scenes/context_bar.tscn": {
		"root_type": "PanelContainer",
		"required": {
			"Row": "HBoxContainer",
			"More": "Button",
		},
	},
	"res://src/ui/scenes/overlay.tscn": {
		"root_type": "Control",
		"required": {},
	},
	"res://src/ui/scenes/outliner_panel.tscn": {
		"root_type": "VBoxContainer",
		"required": {
			"Header": "HBoxContainer",
			"SearchRow": "MarginContainer",
			"TreeScroll": "ScrollContainer",
			"BottomGuard": "Control",
		},
	},
	"res://src/ui/scenes/inspector_panel.tscn": {
		"root_type": "VBoxContainer",
		"required": {
			"Header": "HBoxContainer",
			"Sections": "VBoxContainer",
			"Footer": "MarginContainer",
		},
	},
	"res://src/ui/scenes/settings_panel.tscn": {
		"root_type": "VBoxContainer",
		"required": {"Body": "VBoxContainer"},
	},
	"res://src/ui/scenes/interface_sheet.tscn": {
		"root_type": "VBoxContainer",
		"required": {"Body": "VBoxContainer"},
	},
	"res://src/ui/scenes/shading_panel.tscn": {
		"root_type": "VBoxContainer",
		"required": {
			"Body": "HBoxContainer",
			"LibraryPanel": "PanelContainer",
			"EditorPanel": "PanelContainer",
			"AssignBar": "PanelContainer",
		},
	},
	"res://src/ui/scenes/material_library_panel.tscn": {
		"root_type": "PanelContainer",
		"required": {
			"Column": "VBoxContainer",
			"Header": "HBoxContainer",
			"Title": "Label",
			"Chevron": "Button",
			"LibraryScroll": "ScrollContainer",
		},
	},
	"res://src/ui/scenes/material_editor_panel.tscn": {
		"root_type": "PanelContainer",
		"required": {
			"Column": "VBoxContainer",
			"EditorHeader": "HBoxContainer",
			"EditorTitle": "Label",
			"EditorScroll": "ScrollContainer",
		},
	},
	"res://src/ui/scenes/material_assign_bar.tscn": {
		"root_type": "PanelContainer",
		"required": {
			"Row": "HBoxContainer",
			"TargetLabel": "Label",
			"PickButton": "Button",
			"AssignButton": "Button",
		},
	},
}

const SCENE_DIRS := ["res://src/app", "res://src/ui/scenes"]
const TOUCH_FLOOR := 43.5
const LAYOUT_SIZE := Vector2(915.0, 412.0)

## Names a script may look up with get_node_or_null. They are listed in the
## manifest under "optional" so a missing node is a deliberate contract, not a
## silently weakened check.
const UNIQUE_NAME_PATTERN := "%([A-Z][A-Za-z0-9_]*)"

static var _regex: RegEx = null


## Every check that can run without waiting for the render loop.
static func check_all() -> Array[String]:
	var errors: Array[String] = []
	var seen := {}
	for path in _scene_files():
		seen[path] = true
		errors.append_array(check_scene(path))
	for path in MANIFESTS.keys():
		if not seen.has(path):
			errors.append("%s: missing scene (manifest requires it)" % path)
	return errors


## The interactive-target rule needs real layout. Run this after check_all()
## inside a tree; it waits two frames for containers to sort at 915 x 412.
static func check_all_layout() -> Array[String]:
	var errors: Array[String] = []
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return errors
	for path in MANIFESTS.keys():
		if not ResourceLoader.exists(path):
			continue
		var packed := load(path) as PackedScene
		if packed == null:
			continue
		var scene := packed.instantiate()
		if scene == null:
			continue
		var host := Control.new()
		host.name = "SceneCheckHost"
		host.size = LAYOUT_SIZE
		tree.root.add_child(host)
		if scene is Control:
			(scene as Control).set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		host.add_child(scene)
		await tree.process_frame
		await tree.process_frame
		_check_layout_sizes(scene, path, errors)
		tree.root.remove_child(host)
		host.free()
	return errors


static func check_scene(path: String) -> Array[String]:
	var errors: Array[String] = []
	if not ResourceLoader.exists(path):
		errors.append("%s: missing scene" % path)
		return errors
	var packed := load(path) as PackedScene
	if packed == null:
		errors.append("%s: does not load as a PackedScene" % path)
		return errors
	var scene := packed.instantiate()
	if scene == null:
		errors.append("%s: does not instantiate" % path)
		return errors
	if not (scene is Node):
		errors.append("%s: root is not a Node" % path)
		return errors

	var root := scene as Node
	var root_owned := path.begins_with("res://src/ui/scenes/")
	_check_owners(root, root, root_owned, errors)
	_check_saved_types(root, errors)
	_check_duplicate_siblings(root, errors)
	_check_unique_references(root, _manifest_for(path), errors)
	var manifest = _manifest_for(path)
	if not manifest.is_empty():
		errors.append_array(check_manifest(root, manifest))
	_check_minimum_sizes(root, errors, path)
	scene.free()
	return errors


## A single control clears the authored touch floor when it is exempt or at
## least TOUCH_FLOOR tall. Exposed so the exemption rules can be fixture-tested
## without adding fake nodes to a captured scene.
static func meets_hit_floor(node: Node) -> bool:
	if node == null or not _is_interactive(node):
		return true
	if _desktop_exempt(node):
		return true
	var control := node as Control
	var height := maxf(control.custom_minimum_size.y, control.get_combined_minimum_size().y)
	height = maxf(height, control.size.y)
	return height >= TOUCH_FLOOR


static func check_manifest(scene: Node, manifest: Dictionary) -> Array[String]:
	var errors: Array[String] = []
	var want_root := str(manifest.get("root_type", ""))
	if want_root != "" and not scene.is_class(want_root):
		errors.append("%s: root is %s, manifest expects %s"
			% [scene.name, scene.get_class(), want_root])
	var required: Dictionary = manifest.get("required", {})
	for name in required.keys():
		var node := scene.find_child(str(name), true, false)
		if node == null:
			errors.append("%s: manifest node %s is missing" % [scene.name, name])
			continue
		var want_type := str(required[name])
		if want_type != "" and not node.is_class(want_type):
			errors.append("%s: manifest node %s is %s, expected %s"
				% [scene.name, name, node.get_class(), want_type])
	var methods: Array = manifest.get("required_methods", [])
	for method in methods:
		if not scene.has_method(str(method)):
			errors.append("%s: manifest method %s is missing"
				% [scene.name, str(method)])
	return errors


static func _scene_files() -> Array[String]:
	var files: Array[String] = []
	for dir_path in SCENE_DIRS:
		var dir := DirAccess.open(dir_path)
		if dir == null:
			continue
		for file_name in dir.get_files():
			if file_name.ends_with(".tscn"):
				files.append(dir_path.path_join(file_name))
	files.sort()
	return files


static func _manifest_for(path: String) -> Dictionary:
	return MANIFESTS.get(path, {})


static func _check_owners(node: Node, root: Node, root_owned: bool, errors: Array[String]) -> void:
	for child in node.get_children():
		var owner := child.owner
		if owner == null:
			errors.append("%s: node %s has no owner" % [root.name, _node_path(child, root)])
		elif root_owned and owner != root \
				and not (owner.scene_file_path != "" and owner.is_ancestor_of(child)):
			errors.append("%s: node %s is owned by %s, not the scene root"
				% [root.name, _node_path(child, root), owner.name])
		elif not root_owned and owner != root and not owner.is_ancestor_of(child):
			errors.append("%s: node %s has an invalid owner %s"
				% [root.name, _node_path(child, root), owner.name])
		_check_owners(child, root, root_owned, errors)


static func _check_saved_types(root: Node, errors: Array[String]) -> void:
	for node in _saved_nodes(root):
		if node == root:
			continue
		if node.is_in_group("runtime_only"):
			errors.append("%s: saved node %s is runtime_only"
				% [root.name, _node_path(node, root)])
		if node is SubViewport:
			errors.append("%s: saved SubViewport %s" % [root.name, _node_path(node, root)])
		if node is Timer:
			errors.append("%s: saved Timer %s" % [root.name, _node_path(node, root)])
		if node is PopupMenu:
			errors.append("%s: saved PopupMenu %s" % [root.name, _node_path(node, root)])
		if node is Window:
			errors.append("%s: saved Window %s" % [root.name, _node_path(node, root)])


static func _check_duplicate_siblings(root: Node, errors: Array[String]) -> void:
	for node in _saved_nodes(root):
		var names := {}
		for child in node.get_children():
			if child.owner == null:
				continue
			var name := str(child.name)
			if names.has(name):
				errors.append("%s: duplicate sibling name %s under %s"
					% [root.name, name, _node_path(node, root)])
			names[name] = true


static func _check_unique_references(root: Node, manifest: Dictionary, errors: Array[String]) -> void:
	var script: Script = root.get_script() as Script
	if script == null:
		return
	var source := _script_source(script)
	if source == "":
		return
	if _regex == null:
		_regex = RegEx.new()
		_regex.compile(UNIQUE_NAME_PATTERN)
	var unique := {}
	for node in _saved_nodes(root):
		if node.unique_name_in_owner:
			unique[str(node.name)] = true
	var optional = manifest.get("optional", [])
	for found in _regex.search_all(source):
		var name := found.get_string(1)
		if unique.has(name):
			continue
		if _is_optional(optional, name):
			continue
		errors.append("%s: script references %%%s but the scene has no such unique node"
			% [root.name, name])


static func _is_optional(optional: Variant, name: String) -> bool:
	if optional is Array:
		return name in optional
	if optional is Dictionary:
		return optional.has(name)
	return false


static func _check_minimum_sizes(root: Node, errors: Array[String], path: String) -> void:
	# Minimum sizes are available without a frame. check_all_layout() measures
	# the real laid-out size; this pass keeps check_all() honest on its own.
	for node in _saved_nodes(root):
		if not _is_interactive(node):
			continue
		if meets_hit_floor(node):
			continue
		var control := node as Control
		var height := maxf(control.custom_minimum_size.y, control.get_combined_minimum_size().y)
		height = maxf(height, control.size.y)
		errors.append("%s: interactive %s is %.1f dp tall, touch floor is 44 dp"
			% [path, _node_path(control, root), height])


static func _check_layout_sizes(scene: Node, path: String, errors: Array[String]) -> void:
	for node in _saved_nodes(scene):
		if not _is_interactive(node):
			continue
		if _desktop_exempt(node):
			continue
		var control := node as Control
		var height := control.size.y
		if not control.is_visible_in_tree():
			height = maxf(control.custom_minimum_size.y, control.get_combined_minimum_size().y)
		if height < TOUCH_FLOOR:
			errors.append("%s: laid-out interactive %s is %.1f dp tall, touch floor is 44 dp"
				% [path, _node_path(control, scene), height])


static func _saved_nodes(root: Node) -> Array[Node]:
	var nodes: Array[Node] = [root]
	for child in root.get_children():
		_collect_saved(child, nodes)
	return nodes


static func _collect_saved(node: Node, nodes: Array[Node]) -> void:
	if node.owner != null:
		nodes.append(node)
	for child in node.get_children():
		_collect_saved(child, nodes)


static func _is_interactive(node: Node) -> bool:
	return node is BaseButton or node is LineEdit or node is TextEdit \
		or node is Range or node is OptionButton or node is SpinBox \
		or node is TabBar or node is Tree or node is ItemList


static func _desktop_exempt(node: Node) -> bool:
	# The live Kit helper (`Kit.exempt_from_hit_floor`) marks desktop chrome
	# with `qa_hit_exempt`; the brief's authored pair stays supported for
	# scenes that declare desktop-only regions explicitly.
	if node.has_meta("qa_hit_exempt"):
		return true
	if not node.has_meta("desktop_small"):
		return false
	var parent := node.get_parent()
	while parent != null:
		if parent.has_meta("desktop_only"):
			return true
		parent = parent.get_parent()
	return false


static func _script_source(script: Script) -> String:
	if script is GDScript:
		return (script as GDScript).source_code
	var path := script.resource_path
	if path != "" and FileAccess.file_exists(path):
		return FileAccess.get_file_as_string(path)
	return ""


static func _node_path(node: Node, root: Node) -> String:
	var parts: PackedStringArray = []
	var current := node
	while current != null and current != root:
		parts.append(str(current.name))
		current = current.get_parent()
	var out := ""
	for i in range(parts.size() - 1, -1, -1):
		if out != "":
			out += "/"
		out += parts[i]
	return out
