extends Control
## The Graph Editor workspace: the Tracks column, the full-height SegmentGraph
## canvas, the Saved Graphs library and the bottom dope strip.
##
## The workspace owns only mounts, stored context and its responsive routing.
## The editor owns the one Timeline and one SegmentGraph; the panels read the
## document through their own guarded signals.

signal context_requested(object_id: String, channel: String)
signal panel_state_changed

const CANVAS_MIN := 160.0
const STRIP_MIN := 44.0
const SPLITTER_H := 44.0

const HeightSplitterScript = preload("res://src/app/height_splitter.gd")
const TracksPanelScene = preload("res://src/ui/scenes/graph_tracks_panel.tscn")
const SavedGraphsPanelScene = preload("res://src/ui/scenes/saved_graphs_panel.tscn")
const WorkspacePanelScene = preload("res://src/ui/scenes/workspace_panel.tscn")
const WorkspacePanelScript = preload("res://src/ui/components/workspace_panel.gd")

const NARROW_BREAK := 600.0
const MEDIUM_BREAK := 768.0
const WIDE_BREAK := 1024.0
const DOCK_BREAK := 1024.0
const OVERLAY_MARGIN := 16.0

var _layout: VBoxContainer
var _narrow_bar: HBoxContainer
var _tracks_button: Button
var _graphs_button: Button
var _body: HBoxContainer
var _tracks_panel: Control
var _canvas_mount: Control
var _library_panel: Control
var _splitter: Control
var _strip_mount: VBoxContainer
var _timeline_mount: Control
var _overlay: Control

var _bound := false
var _tracks_open := true
var _graphs_open := true
var _timeline: Control
var _context_object := ""
var _context_channel := ""
var _context_span: Dictionary = {}
var _explicit_height := 0.0
var _drag_active := false
var _drag_start_y := 0.0
var _drag_start_height := 0.0




func _ready() -> void:
	_ensure_built()
	_bind()
	_restore_canvas_height()
	resized.connect(_on_workspace_resized)
	_apply_responsive(size.x)


## The authored scene supplies the tree. A direct `Script.new()` builds the same
## shape so the contract never depends on how the workspace was mounted.
func _ensure_built() -> void:
	if get_node_or_null("Layout") != null:
		_layout = get_node_or_null("%Layout") as VBoxContainer
		_splitter = _ensure_splitter_node()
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

	_splitter = _ensure_splitter_node()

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


## The authored `Splitter` node is the real 44 dp control. A workspace mounted
## without its `.tscn` still gets the same node so the contract is identical;
## the shipped editor always uses the scene-authored one.
func _ensure_splitter_node() -> Control:
	if _layout == null:
		return null
	var splitter := _layout.get_node_or_null("Splitter") as Control
	if splitter == null:
		splitter = Control.new()
		splitter.name = "Splitter"
		splitter.set_script(HeightSplitterScript)
		var line := ColorRect.new()
		line.name = "SplitterLine"
		line.color = Kit.BORDER
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
		line.offset_bottom = 1.0
		splitter.add_child(line)
		_layout.add_child(splitter)
	elif splitter.get_script() != HeightSplitterScript:
		splitter.set_script(HeightSplitterScript)
	splitter.unique_name_in_owner = true
	splitter.custom_minimum_size = Vector2(0, SPLITTER_H)
	splitter.mouse_filter = Control.MOUSE_FILTER_STOP
	splitter.mouse_default_cursor_shape = Control.CURSOR_VSIZE
	splitter.focus_mode = Control.FOCUS_NONE
	splitter.tooltip_text = "Drag to resize the graph. Double-tap for the automatic height."
	return splitter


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
	var authored_splitter := get_node_or_null("%Splitter") as Control
	if authored_splitter != null:
		_splitter = authored_splitter
	if _splitter == null and _layout != null:
		_splitter = _layout.get_node_or_null("Splitter") as Control
	if _splitter == null:
		_splitter = _ensure_splitter_node()
	_strip_mount = get_node_or_null("%StripMount") as VBoxContainer
	_timeline_mount = get_node_or_null("%TimelineMount") as Control
	_overlay = get_node_or_null("%WorkspaceOverlay") as Control
	if _splitter != null:
		if _splitter.has_signal("drag_started") \
				and not _splitter.is_connected("drag_started", _on_splitter_drag_started):
			_splitter.connect("drag_started", _on_splitter_drag_started)
		if _splitter.has_signal("drag_moved") \
				and not _splitter.is_connected("drag_moved", _on_splitter_drag_moved):
			_splitter.connect("drag_moved", _on_splitter_drag_moved)
		if _splitter.has_signal("drag_finished") \
				and not _splitter.is_connected("drag_finished", _on_splitter_drag_finished):
			_splitter.connect("drag_finished", _on_splitter_drag_finished)
		if _splitter.has_signal("drag_reset") \
				and not _splitter.is_connected("drag_reset", _reset_canvas_height):
			_splitter.connect("drag_reset", _reset_canvas_height)
	if _tracks_button != null and not _tracks_button.pressed.is_connected(toggle_tracks_panel):
		_tracks_button.pressed.connect(toggle_tracks_panel)
	if _graphs_button != null and not _graphs_button.pressed.is_connected(toggle_graphs_panel):
		_graphs_button.pressed.connect(toggle_graphs_panel)
	if _overlay != null and _overlay.has_signal("closed") and not _overlay.is_connected("closed", _on_overlay_closed):
		_overlay.connect("closed", _on_overlay_closed)
	if _tracks_panel != null and _tracks_panel.has_signal("context_requested") \
			and not _tracks_panel.is_connected("context_requested", _on_context_requested):
		_tracks_panel.connect("context_requested", _on_context_requested)


func _on_overlay_closed() -> void:
	panel_state_changed.emit()


func toggle_tracks_panel() -> void:
	if size.x < DOCK_BREAK:
		_open_tracks()
	else:
		_tracks_open = not _tracks_open
		_apply_responsive(size.x)
	panel_state_changed.emit()


func toggle_graphs_panel() -> void:
	if size.x < DOCK_BREAK:
		_open_graphs()
	else:
		_graphs_open = not _graphs_open
		_apply_responsive(size.x)
	panel_state_changed.emit()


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


func splitter() -> Control:
	return _splitter


## The live canvas/body height. The splitter writes this exact height when the
## window has room for both floors.
func canvas_height() -> float:
	return _body.size.y if _body != null else 0.0


## Persist only the released height. Refusals and previews never touch prefs or
## document history.
func set_canvas_height(value: float, persist := true) -> void:
	var height := _clamp_canvas_height(value)
	_explicit_height = height
	_apply_explicit_height(height)
	if persist:
		Prefs.set_value("ui.graph.canvas_height", height)


func _clamp_canvas_height(value: float) -> float:
	if not is_finite(value):
		return CANVAS_MIN
	return clampf(value, CANVAS_MIN, maxf(CANVAS_MIN, _max_canvas_height()))


func _max_canvas_height() -> float:
	if _layout == null or _layout.size.y <= 0.0:
		return CANVAS_MIN
	var separation := maxi(0, _layout.get_theme_constant("separation"))
	var visible_children := 0
	for child in _layout.get_children():
		if child is Control and (child as Control).visible:
			visible_children += 1
	var gaps := separation * maxi(0, visible_children - 1)
	var strip_floor := STRIP_MIN
	if _timeline_mount != null:
		strip_floor = maxf(STRIP_MIN, _timeline_mount.get_combined_minimum_size().y)
	var narrow := 0.0
	if _narrow_bar != null and _narrow_bar.visible:
		narrow = _narrow_bar.get_combined_minimum_size().y
	return _layout.size.y - SPLITTER_H - narrow - strip_floor - float(gaps)


func _apply_explicit_height(height: float) -> void:
	if _body == null or _strip_mount == null:
		return
	_body.custom_minimum_size.y = height
	_body.size_flags_vertical = Control.SIZE_FILL
	_strip_mount.size_flags_vertical = Control.SIZE_EXPAND_FILL


func _apply_auto_height() -> void:
	if _body == null or _strip_mount == null:
		return
	_body.custom_minimum_size.y = 0.0
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_strip_mount.size_flags_vertical = Control.SIZE_FILL


func _restore_canvas_height() -> void:
	var stored := float(Prefs.get_value("ui.graph.canvas_height", 0.0))
	if stored > 0.0:
		_explicit_height = stored
		_apply_explicit_height(_clamp_canvas_height(stored))
	else:
		_explicit_height = 0.0
		_apply_auto_height()


func _reset_canvas_height() -> void:
	_drag_active = false
	_explicit_height = 0.0
	Prefs.clear_value("ui.graph.canvas_height")
	_apply_auto_height()


func _on_workspace_resized() -> void:
	if _explicit_height > 0.0:
		_apply_explicit_height(_clamp_canvas_height(_explicit_height))


func _on_splitter_drag_started(y: float) -> void:
	_drag_active = true
	_drag_start_y = y
	_drag_start_height = canvas_height()


func _on_splitter_drag_moved(y: float) -> void:
	if not _drag_active:
		return
	_apply_explicit_height(_clamp_canvas_height(
		_drag_start_height + (y - _drag_start_y)))


func _on_splitter_drag_finished(y: float) -> void:
	if not _drag_active:
		_drag_start_y = y
		_drag_start_height = canvas_height()
	_drag_active = false
	var height := _clamp_canvas_height(_drag_start_height + (y - _drag_start_y))
	_explicit_height = height
	_apply_explicit_height(height)
	Prefs.set_value("ui.graph.canvas_height", height)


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
	# Graph panel toggles live on ContextBar; hide the legacy 44 dp NarrowBar row
	# so the curve canvas owns that vertical height.
	if _narrow_bar != null:
		_narrow_bar.visible = false
	var narrow := width < DOCK_BREAK
	if narrow:
		var ov_mode: int = _overlay.call("mode") if _overlay != null else WorkspacePanelScript.Mode.HIDDEN
		var ov_content: Control = _overlay.call("content") if _overlay != null else null
		if _tracks_panel != null and not (ov_mode == WorkspacePanelScript.Mode.OVERLAY and ov_content == _tracks_panel):
			_tracks_panel.visible = false
		if _library_panel != null and not (ov_mode == WorkspacePanelScript.Mode.OVERLAY and ov_content == _library_panel):
			_library_panel.visible = false
		if _overlay != null and ov_mode == WorkspacePanelScript.Mode.OVERLAY:
			_overlay.call("set_panel_width", maxf(0.0, width - OVERLAY_MARGIN))
		return

	if _overlay != null and _overlay.call("mode") != WorkspacePanelScript.Mode.HIDDEN:
		_overlay.call("set_content", null)
		_overlay.call("set_mode", WorkspacePanelScript.Mode.HIDDEN)
	_restore_panel(_tracks_panel, 0)
	_restore_panel(_library_panel, 2)
	if _tracks_panel != null:
		_tracks_panel.visible = _tracks_open
	if _library_panel != null:
		_library_panel.visible = _graphs_open
	var tracks_w := 220.0
	var library_w := 280.0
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
