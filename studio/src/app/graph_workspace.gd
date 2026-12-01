extends Control
## The Graph Editor workspace: the Tracks column, the full-height SegmentGraph
## canvas, the Saved Graphs library and the bottom dope strip.
##
## The workspace owns only mounts, stored context and its responsive routing.
## The editor owns the one Timeline and one SegmentGraph; the panels read the
## document through their own guarded signals.

signal context_requested(object_id: String, channel: String)

const TracksPanelScene = preload("res://src/ui/scenes/graph_tracks_panel.tscn")
const SavedGraphsPanelScene = preload("res://src/ui/scenes/saved_graphs_panel.tscn")
const WorkspacePanelScene = preload("res://src/ui/scenes/workspace_panel.tscn")
const WorkspacePanelScript = preload("res://src/ui/components/workspace_panel.gd")

const NARROW_BREAK := 600.0
const MEDIUM_BREAK := 768.0
const WIDE_BREAK := 1024.0
const OVERLAY_MARGIN := 16.0

var _layout: VBoxContainer
var _narrow_bar: HBoxContainer
var _tracks_button: Button
var _graphs_button: Button
var _body: HBoxContainer
var _tracks_panel: Control
var _canvas_mount: Control
var _library_panel: Control
var _strip_mount: VBoxContainer
var _timeline_mount: Control
var _overlay: Control

var _bound := false
var _timeline: Control
var _context_object := ""
var _context_channel := ""
var _context_span: Dictionary = {}


func _ready() -> void:
	_ensure_built()
	_bind()
	_apply_responsive(size.x)


## The authored scene supplies the tree. A direct `Script.new()` builds the same
## shape so the contract never depends on how the workspace was mounted.
func _ensure_built() -> void:
	if get_node_or_null("Layout") != null:
		return
	_layout = VBoxContainer.new()
	_layout.name = "Layout"
	_layout.unique_name_in_owner = true
	_layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_layout.add_theme_constant_override("separation", 1)
	add_child(_layout)

	_narrow_bar = HBoxContainer.new()
	_narrow_bar.name = "NarrowBar"
	_narrow_bar.unique_name_in_owner = true
	_narrow_bar.visible = false
	_narrow_bar.custom_minimum_size.y = 44.0
	_narrow_bar.add_theme_constant_override("separation", 4)
	_layout.add_child(_narrow_bar)

	_tracks_button = Kit.text_button("Tracks", "layers", false, true)
	_tracks_button.name = "TracksButton"
	_tracks_button.unique_name_in_owner = true
	_tracks_button.custom_minimum_size.y = 44.0
	_narrow_bar.add_child(_tracks_button)

	_graphs_button = Kit.text_button("Graphs", "chart-spline", false, true)
	_graphs_button.name = "GraphsButton"
	_graphs_button.unique_name_in_owner = true
	_graphs_button.custom_minimum_size.y = 44.0
	_narrow_bar.add_child(_graphs_button)

	_body = HBoxContainer.new()
	_body.name = "Body"
	_body.unique_name_in_owner = true
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 1)
	_layout.add_child(_body)

	_tracks_panel = TracksPanelScene.instantiate()
	_tracks_panel.name = "TracksPanel"
	_tracks_panel.unique_name_in_owner = true
	_body.add_child(_tracks_panel)

	_canvas_mount = Control.new()
	_canvas_mount.name = "CanvasMount"
	_canvas_mount.unique_name_in_owner = true
	_canvas_mount.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas_mount.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_child(_canvas_mount)

	_library_panel = SavedGraphsPanelScene.instantiate()
	_library_panel.name = "LibraryPanel"
	_library_panel.unique_name_in_owner = true
	_body.add_child(_library_panel)

	_strip_mount = VBoxContainer.new()
	_strip_mount.name = "StripMount"
	_strip_mount.unique_name_in_owner = true
	_strip_mount.add_theme_constant_override("separation", 0)
	_layout.add_child(_strip_mount)

	_timeline_mount = VBoxContainer.new()
	_timeline_mount.name = "TimelineMount"
	_timeline_mount.unique_name_in_owner = true
	_strip_mount.add_child(_timeline_mount)

	_overlay = WorkspacePanelScene.instantiate()
	_overlay.name = "WorkspaceOverlay"
	_overlay.unique_name_in_owner = true
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_overlay)


func _bind() -> void:
	if _bound:
		return
	_bound = true
	_layout = get_node_or_null("%Layout") as VBoxContainer
	_narrow_bar = get_node_or_null("%NarrowBar") as HBoxContainer
	_tracks_button = get_node_or_null("%TracksButton") as Button
	_graphs_button = get_node_or_null("%GraphsButton") as Button
	_body = get_node_or_null("%Body") as HBoxContainer
	_tracks_panel = get_node_or_null("%TracksPanel") as Control
	_canvas_mount = get_node_or_null("%CanvasMount") as Control
	_library_panel = get_node_or_null("%LibraryPanel") as Control
	_strip_mount = get_node_or_null("%StripMount") as VBoxContainer
	_timeline_mount = get_node_or_null("%TimelineMount") as Control
	_overlay = get_node_or_null("%WorkspaceOverlay") as Control
	if _tracks_button != null and not _tracks_button.pressed.is_connected(_open_tracks):
		_tracks_button.pressed.connect(_open_tracks)
	if _graphs_button != null and not _graphs_button.pressed.is_connected(_open_graphs):
		_graphs_button.pressed.connect(_open_graphs)
	if _tracks_panel != null and _tracks_panel.has_signal("context_requested") \
			and not _tracks_panel.is_connected("context_requested", _on_context_requested):
		_tracks_panel.connect("context_requested", _on_context_requested)


func setup(document: Node3D) -> void:
	if _tracks_panel != null:
		_tracks_panel.call("setup", document)
	if _library_panel != null:
		_library_panel.call("setup", document)
	_push_drop_availability()


## The editor owns the one Timeline. This workspace only mirrors its strip
## availability into the library, guarded so reparenting cannot duplicate it.
func bind_timeline(timeline: Control) -> void:
	if _timeline != null and is_instance_valid(_timeline) \
			and _timeline.has_signal("drop_availability_changed") \
			and _timeline.is_connected("drop_availability_changed",
				_on_drop_availability_changed):
		_timeline.disconnect("drop_availability_changed",
			_on_drop_availability_changed)
	_timeline = timeline
	if _timeline != null and _timeline.has_signal("drop_availability_changed") \
			and not _timeline.is_connected("drop_availability_changed",
				_on_drop_availability_changed):
		_timeline.connect("drop_availability_changed",
			_on_drop_availability_changed)
	_push_drop_availability()


func _push_drop_availability() -> void:
	if _library_panel == null or _timeline == null:
		return
	var available := bool(_timeline.call("has_drop_target"))
	var reason := str(_timeline.call("drop_reason"))
	_library_panel.call("set_drop_available", available, reason)


func _on_drop_availability_changed(available: bool, reason: String) -> void:
	if _library_panel != null:
		_library_panel.call("set_drop_available", available, reason)


func canvas_mount() -> Control:
	return _canvas_mount


func timeline_mount() -> Control:
	return _timeline_mount


func tracks_panel() -> Control:
	return _tracks_panel


func saved_graphs_panel() -> Control:
	return _library_panel


func narrow_bar() -> Control:
	return _narrow_bar


func tracks_button() -> Button:
	return _tracks_button


func graphs_button() -> Button:
	return _graphs_button


func workspace_overlay() -> Control:
	return _overlay


## Stores the active object/channel/span and mirrors it in the Tracks highlight.
## The editor already moved the Timeline; this workspace never touches it.
func set_context(object_id: String, channel: String, span: Dictionary) -> void:
	_context_object = object_id
	_context_channel = channel
	_context_span = span.duplicate(true) if not span.is_empty() else {}
	if _tracks_panel != null:
		_tracks_panel.call("set_selected", object_id, channel)


func context_span() -> Dictionary:
	return _context_span.duplicate(true)


func context_object() -> String:
	return _context_object


func context_channel() -> String:
	return _context_channel


func clear_context() -> void:
	set_context("", "", {})


## Responsive panel widths and the single narrow overlay. Called by the editor
## on every shell pass, so it is idempotent.
func set_available_width(width: float) -> void:
	_apply_responsive(width)


func _apply_responsive(width: float) -> void:
	if _layout == null:
		return
	var narrow := width < NARROW_BREAK
	if _narrow_bar != null:
		_narrow_bar.visible = narrow
	if narrow:
		if _tracks_panel != null:
			_tracks_panel.visible = false
		if _library_panel != null:
			_library_panel.visible = false
		if _overlay != null and _overlay.call("mode") != WorkspacePanelScript.Mode.OVERLAY:
			_overlay.call("set_panel_width", maxf(0.0, width - OVERLAY_MARGIN))
		return

	if _overlay != null and _overlay.call("mode") != WorkspacePanelScript.Mode.HIDDEN:
		_overlay.call("set_content", null)
		_overlay.call("set_mode", WorkspacePanelScript.Mode.HIDDEN)
	_restore_panel(_tracks_panel, 0)
	_restore_panel(_library_panel, 2)
	if _tracks_panel != null:
		_tracks_panel.visible = true
	if _library_panel != null:
		_library_panel.visible = true
	var tracks_w := 220.0
	var library_w := 280.0
	if width < MEDIUM_BREAK:
		tracks_w = 200.0
		library_w = 240.0
	elif width < WIDE_BREAK:
		tracks_w = 220.0
		library_w = 260.0
	_size_panel(_tracks_panel, tracks_w)
	_size_panel(_library_panel, library_w)


func _restore_panel(panel: Control, index: int) -> void:
	if panel == null or _body == null:
		return
	if panel.get_parent() != _body:
		if panel.get_parent() != null:
			panel.get_parent().remove_child(panel)
		_body.add_child(panel)
	if index >= 0 and index < _body.get_child_count():
		_body.move_child(panel, index)


func _size_panel(panel: Control, width: float) -> void:
	if panel == null:
		return
	panel.custom_minimum_size.x = width
	panel.size_flags_horizontal = Control.SIZE_FILL


func _open_tracks() -> void:
	_open_overlay(_tracks_panel, "Tracks")


func _open_graphs() -> void:
	_open_overlay(_library_panel, "Saved graphs")


func _open_overlay(panel: Control, title: String) -> void:
	if panel == null or _overlay == null:
		return
	if _overlay.call("mode") == WorkspacePanelScript.Mode.OVERLAY \
			and _overlay.call("content") == panel:
		close_overlay()
		return
	_overlay.call("set_content", panel)
	_overlay.call("set_title", title)
	_overlay.call("set_badge", "")
	_overlay.call("set_mode", WorkspacePanelScript.Mode.OVERLAY)
	_overlay.call("set_panel_width", maxf(0.0, size.x - OVERLAY_MARGIN))


func close_overlay() -> void:
	if _overlay != null:
		_overlay.call("set_mode", WorkspacePanelScript.Mode.HIDDEN)


func _on_context_requested(object_id: String, channel: String) -> void:
	context_requested.emit(object_id, channel)
