extends Control
## The Scene workspace: the one stage surface, the docked right column and the
## Timeline band.
##
## The editor owns the stage, the Timeline, the outliner/inspector instances and
## the workspace panel. This scene owns the mounts and the responsive routing:
## the stage and column share the body above one always-docked Timeline band,
## and the narrow overlay host floats above everything. There is no drawer and
## no scrim: the band is either a 44 dp shell or a resizable docked surface.

## Kept for compatibility with older shell wiring; the scrim emitter is gone.
signal timeline_collapse_requested
## Emitted when a Scene panel is fully hidden or restored. The editor mirrors
## the state into the top tool strip and the persisted preference.
signal panel_hidden_changed(id: String, hidden: bool)

const RIGHT_COLUMN_WIDTH := 300.0
const BAND_MIN := 120.0
const BAND_FRACTION := 0.35
const BAND_COLLAPSED := 44.0
const BAND_HANDLE_H := 44.0
const STAGE_FLOOR_H := 160.0
const BAND_HEIGHT_KEY := "ui.timeline.band_height"
const OVERLAY_MARGIN := 16.0
const OVERLAY_MAX := 320.0
const WorkspacePanelScript = preload("res://src/ui/components/workspace_panel.gd")

var _body: HBoxContainer
var _stage_mount: Control
var _right_column: VBoxContainer
var _outliner_panel: PanelContainer
var _inspector_panel: PanelContainer
var _band_drag_handle: Control
var _band_desired := BAND_MIN
var _band_dragging := false
var _band_drag_origin_y := 0.0
var _band_drag_origin_height := BAND_MIN
var _timeline_panel: PanelContainer
var _timeline_mount: Control
var _transport_bar: PanelContainer
var _overlay_host: Control
var _workspace_panel: Control
var _timeline: Control
var _timeline_expanded := false
var _right_column_docked := false
var _outliner_hidden := false
var _inspector_hidden := false


func _ready() -> void:
	_band_desired = float(Prefs.get_value(BAND_HEIGHT_KEY, BAND_MIN))
	_bind()
	_style_chrome()
	_apply_geometry()
	if not resized.is_connected(_apply_geometry):
		resized.connect(_apply_geometry)
	set_timeline_expanded(false)
	set_right_column_docked(false)


func _bind() -> void:
	_body = get_node_or_null("%Body") as HBoxContainer
	_stage_mount = get_node_or_null("%StageMount") as Control
	_right_column = get_node_or_null("%RightColumn") as VBoxContainer
	_outliner_panel = get_node_or_null("%OutlinerPanel") as PanelContainer
	_inspector_panel = get_node_or_null("%InspectorPanel") as PanelContainer
	_timeline_panel = get_node_or_null("%BottomBand") as PanelContainer
	_timeline_mount = get_node_or_null("%TimelineMount") as Control
	_transport_bar = get_node_or_null("%TransportMount") as PanelContainer
	_overlay_host = get_node_or_null("%OverlayHost") as Control
	_workspace_panel = get_node_or_null("%WorkspaceOverlay") as Control
	if _band_drag_handle == null:
		_band_drag_handle = Control.new()
		_band_drag_handle.name = "BandDragHandle"
		_band_drag_handle.unique_name_in_owner = true
		_band_drag_handle.mouse_filter = Control.MOUSE_FILTER_STOP
		_band_drag_handle.custom_minimum_size = Vector2(0, BAND_HANDLE_H)
		_band_drag_handle.visible = false
		add_child(_band_drag_handle)
		_band_drag_handle.gui_input.connect(_on_band_drag_input)
	if _timeline_mount != null:
		_timeline_mount.clip_contents = true


func _style_chrome() -> void:
	if _timeline_panel != null:
		_timeline_panel.add_theme_stylebox_override(
			"panel", Kit.flat_style(Kit.SURFACE, 0, Color(0, 0, 0, 0), 0))
	for panel in [_outliner_panel, _inspector_panel]:
		if panel == null:
			continue
		panel.add_theme_stylebox_override(
			"panel", Kit.flat_style(Kit.SURFACE, 0, Color(0, 0, 0, 0), 0))


# -------------------------------------------------------------------------
# Public mounts
# -------------------------------------------------------------------------

func body() -> Control:
	return _body


func stage_mount() -> Control:
	return _stage_mount


func right_column() -> VBoxContainer:
	return _right_column


func right_column_docked() -> bool:
	return _right_column_docked


func timeline_mount() -> Control:
	return _timeline_mount


func timeline_band() -> PanelContainer:
	return _timeline_panel


func transport_bar() -> PanelContainer:
	return _transport_bar


func overlay_host() -> Control:
	return _overlay_host


func workspace_panel() -> Control:
	return _workspace_panel


func outliner_panel() -> PanelContainer:
	return _outliner_panel


func inspector_panel() -> PanelContainer:
	return _inspector_panel


## The one Timeline instance. Returns null until the editor mounts it.
func timeline() -> Control:
	return _timeline


func mount_stage(stage: Control) -> void:
	if stage == null or _stage_mount == null:
		return
	if stage.get_parent() != _stage_mount:
		if stage.get_parent() != null:
			stage.get_parent().remove_child(stage)
		_stage_mount.add_child(stage)
	stage.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stage.size_flags_vertical = Control.SIZE_EXPAND_FILL


func mount_timeline(timeline: Control) -> void:
	if timeline == null or _timeline_mount == null:
		return
	if timeline.get_parent() != _timeline_mount:
		if timeline.get_parent() != null:
			timeline.get_parent().remove_child(timeline)
		_timeline_mount.add_child(timeline)
	timeline.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	timeline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	timeline.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_timeline = timeline
	timeline.visible = _timeline_expanded
	_apply_geometry()


# -------------------------------------------------------------------------
# Timeline band
# -------------------------------------------------------------------------

func set_timeline_expanded(expanded: bool) -> void:
	_timeline_expanded = expanded
	if _timeline != null:
		_timeline.visible = expanded
	if _timeline_mount != null:
		_timeline_mount.visible = expanded
	# The expanded band owns its one transport row inside the Timeline. The
	# collapsed band is the shell transport row itself.
	if _transport_bar != null:
		_transport_bar.visible = not expanded
	_apply_geometry()


func timeline_expanded() -> bool:
	return _timeline_expanded


## The Scene timeline is never an overlay. Kept as the layout contract the
## editor and suites read.
func timeline_docked() -> bool:
	return true


## The live band height: 44 dp collapsed, else the persisted desired height
## clamped to 120 dp and 35% of the Scene surface, with the stage floor applied
## whenever the window can provide it.
func band_height() -> float:
	if not _timeline_expanded:
		return BAND_COLLAPSED
	return _clamp_band(_band_desired)


func band_drag_handle() -> Control:
	return _band_drag_handle


## Sets the desired band height and optionally persists it. Dragging calls this
## with `persist = false` for the preview and once more on release. The desired
## value is kept even while collapsed so expanding restores it.
func set_band_height(value: float, persist := true) -> void:
	_band_desired = maxf(0.0, value)
	_apply_geometry()
	if persist:
		Prefs.set_value(BAND_HEIGHT_KEY, _clamp_band(_band_desired))


func _clamp_band(value: float) -> float:
	var ceiling := maxf(BAND_MIN, size.y * BAND_FRACTION)
	# Docking may shrink the stage to its floor but never below it. When the
	# window cannot provide the floor at all, BAND_MIN still wins.
	var stage_ceiling := size.y - STAGE_FLOOR_H
	if stage_ceiling >= BAND_MIN:
		ceiling = minf(ceiling, stage_ceiling)
	return clampf(value, BAND_MIN, maxf(BAND_MIN, ceiling))


func _transport_height() -> float:
	if _transport_bar == null:
		return 44.0
	return maxf(_transport_bar.custom_minimum_size.y, 32.0)


func _apply_geometry() -> void:
	if _timeline_panel == null or _body == null:
		return
	var band := BAND_COLLAPSED if not _timeline_expanded else band_height()
	_timeline_panel.custom_minimum_size.y = band
	_timeline_panel.offset_top = -band
	_timeline_panel.offset_bottom = 0.0
	_body.offset_top = 0.0
	_body.offset_bottom = -(band + float(Kit.GUTTER))
	if _band_drag_handle != null:
		_band_drag_handle.visible = _timeline_expanded
		_band_drag_handle.anchor_left = 0.0
		_band_drag_handle.anchor_right = 1.0
		_band_drag_handle.anchor_top = 1.0
		_band_drag_handle.anchor_bottom = 1.0
		_band_drag_handle.offset_left = 0.0
		_band_drag_handle.offset_right = 0.0
		_band_drag_handle.offset_top = -band - BAND_HANDLE_H * 0.5
		_band_drag_handle.offset_bottom = -band + BAND_HANDLE_H * 0.5


func _on_band_drag_input(event: InputEvent) -> void:
	if not _timeline_expanded:
		return
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.button_index != MOUSE_BUTTON_LEFT:
			return
		if mouse.pressed:
			if mouse.double_click:
				set_band_height(BAND_MIN)
			else:
				_begin_band_drag(_event_point(mouse.global_position, mouse.position))
		else:
			_finish_band_drag()
		accept_event()
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			if touch.double_tap:
				set_band_height(BAND_MIN)
			else:
				_begin_band_drag(_event_point(touch.position, touch.position))
		else:
			_finish_band_drag()
		accept_event()
	elif event is InputEventMouseMotion and _band_dragging:
		var mouse := event as InputEventMouseMotion
		var point := _event_point(mouse.global_position, mouse.position)
		set_band_height(_band_drag_origin_height - (point.y - _band_drag_origin_y), false)
		accept_event()
	elif event is InputEventScreenDrag and _band_dragging:
		var drag := event as InputEventScreenDrag
		var point := _event_point(drag.position, drag.position)
		set_band_height(_band_drag_origin_height - (point.y - _band_drag_origin_y), false)
		accept_event()


## Synthetic tests set only `position`; real input carries a viewport-global
## point. Prefer the global value, but never let a zero default hide the
## synthetic press.
func _event_point(global_point: Vector2, local_point: Vector2) -> Vector2:
	if global_point == Vector2.ZERO and local_point != Vector2.ZERO:
		return local_point
	return global_point


func _begin_band_drag(point: Vector2) -> void:
	_band_dragging = true
	_band_drag_origin_y = point.y
	_band_drag_origin_height = band_height()


func _finish_band_drag() -> void:
	if not _band_dragging:
		return
	_band_dragging = false
	set_band_height(band_height(), true)


# -------------------------------------------------------------------------
# Right column and narrow overlay
# -------------------------------------------------------------------------

func set_right_column_docked(docked: bool) -> void:
	_right_column_docked = docked
	_apply_right_column()


## Applies the dock and the two full-hide flags in one place. The column is only
## real when it is docked and at least one panel is visible; a hidden panel
## releases its wrapper so the other one owns the height.
func _apply_right_column() -> void:
	if _right_column == null:
		return
	var column_visible := _right_column_docked \
		and not (_outliner_hidden and _inspector_hidden)
	_right_column.visible = column_visible
	_right_column.custom_minimum_size.x = RIGHT_COLUMN_WIDTH if column_visible else 0.0
	for id in ["outliner", "inspector"]:
		var wrapper := _wrapper(id)
		if wrapper != null:
			wrapper.visible = not panel_hidden(id)


func _wrapper(id: String) -> PanelContainer:
	return _outliner_panel if id == "outliner" else _inspector_panel


## Full hide/show for one Scene panel. In the docked column the wrapper leaves
## the layout and releases its width. In the narrow overlay, hiding the panel
## that is currently showing closes the overlay; showing never auto-opens it.
func set_panel_hidden(id: String, hidden: bool, persist := true) -> void:
	if id != "outliner" and id != "inspector":
		return
	if panel_hidden(id) == hidden:
		_apply_right_column()
		return
	if id == "outliner":
		_outliner_hidden = hidden
	else:
		_inspector_hidden = hidden
	if hidden and not _right_column_docked and _workspace_panel != null:
		var target := _wrapper(id)
		if target != null \
				and _workspace_panel.call("mode") == WorkspacePanelScript.Mode.OVERLAY \
				and _workspace_panel.call("content") == target:
			close_panel()
	_apply_right_column()
	if persist:
		Prefs.set_value("ui.scene.%s_hidden" % id, hidden)
		panel_hidden_changed.emit(id, hidden)


func panel_hidden(id: String) -> bool:
	if id == "outliner":
		return _outliner_hidden
	if id == "inspector":
		return _inspector_hidden
	return false


## True only when the column is docked and at least one panel is visible.
func right_column_visible() -> bool:
	return _right_column_docked and not (_outliner_hidden and _inspector_hidden)


## Reserves a collapsed panel's 44 dp header and gives the rest of the column to
## the other panel. The editor owns persistence and the outliner/inspector
## signal wiring; this is the one geometry rule.
func set_panel_collapsed(id: String, collapsed: bool) -> void:
	var panel := _outliner_panel if id == "outliner" else _inspector_panel
	if panel == null:
		return
	panel.custom_minimum_size.y = 44.0 if collapsed else 0.0
	panel.size_flags_vertical = Control.SIZE_SHRINK_BEGIN if collapsed \
		else Control.SIZE_EXPAND_FILL


## The panel action routing. A docked column folds or unfolds its section; a
## narrow window shares one overlay slot and opening either closes the other.
func toggle_panel(id: String) -> void:
	if id != "outliner" and id != "inspector":
		return
	if _right_column_docked:
		var owner := _outliner if id == "outliner" else _inspector
		if owner != null:
			owner.call("set_collapsed", not bool(owner.get("collapsed")), true)
		return
	var target := _outliner_panel if id == "outliner" else _inspector_panel
	if target == null or _workspace_panel == null:
		return
	if _workspace_panel.call("mode") == WorkspacePanelScript.Mode.OVERLAY \
			and _workspace_panel.call("content") == target:
		close_panel()
		return
	_workspace_panel.call("set_content", target)
	_workspace_panel.call("set_title",
		"Scene tree" if id == "outliner" else "Inspector")
	_workspace_panel.call("set_badge", "")
	_workspace_panel.call("set_mode", WorkspacePanelScript.Mode.OVERLAY)
	apply_overlay_width(size.x)


func close_panel() -> void:
	if _workspace_panel != null:
		_workspace_panel.call("set_mode", WorkspacePanelScript.Mode.HIDDEN)


func apply_overlay_width(width: float) -> void:
	if _workspace_panel == null:
		return
	var visible_width := maxf(0.0, width - OVERLAY_MARGIN)
	if width >= 600.0:
		visible_width = minf(visible_width, OVERLAY_MAX)
	_workspace_panel.call("set_panel_width", visible_width)


var _outliner: Control
var _inspector: Control


## The editor registers the live outliner/inspector instances so the docked
## column action can fold them without owning a second wrapper.
func register_panels(outliner: Control, inspector: Control) -> void:
	_outliner = outliner
	_inspector = inspector
