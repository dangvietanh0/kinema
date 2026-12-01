extends Control
## The Scene workspace: the one stage surface, the docked right column and the
## Timeline band.
##
## The editor owns the stage, the Timeline, the outliner/inspector instances and
## the workspace panel. This scene owns the mounts and the responsive routing:
## the stage and column share the body, the Timeline band anchors to the bottom
## (docked on tall windows, a drawer over the stage on short ones) and the
## narrow overlay host floats above everything.

## Emitted when the drawer scrim asks to close the Timeline band. The editor
## owns the expansion flag, so it performs the collapse.
signal timeline_collapse_requested
## Emitted when a Scene panel is fully hidden or restored. The editor mirrors
## the state into the top tool strip and the persisted preference.
signal panel_hidden_changed(id: String, hidden: bool)

const RIGHT_COLUMN_WIDTH := 300.0
const SHORT_MAX_HEIGHT := 520.0
const BAND_MIN := 120.0
const BAND_MAX := 180.0
const BAND_FRACTION := 0.30
const OVERLAY_MARGIN := 16.0
const OVERLAY_MAX := 320.0
const WorkspacePanelScript = preload("res://src/ui/components/workspace_panel.gd")

var _body: HBoxContainer
var _stage_mount: Control
var _right_column: VBoxContainer
var _outliner_panel: PanelContainer
var _inspector_panel: PanelContainer
var _drawer_scrim: ColorRect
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
	_drawer_scrim = get_node_or_null("%DrawerScrim") as ColorRect
	_timeline_panel = get_node_or_null("%BottomBand") as PanelContainer
	_timeline_mount = get_node_or_null("%TimelineMount") as Control
	_transport_bar = get_node_or_null("%TransportMount") as PanelContainer
	_overlay_host = get_node_or_null("%OverlayHost") as Control
	_workspace_panel = get_node_or_null("%WorkspaceOverlay") as Control
	if _drawer_scrim != null:
		_drawer_scrim.color = Kit.SCRIM
		_drawer_scrim.mouse_filter = Control.MOUSE_FILTER_STOP
		if not _drawer_scrim.gui_input.is_connected(_on_scrim_input):
			_drawer_scrim.gui_input.connect(_on_scrim_input)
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


## The band is the bottom drawer while the window is short. The editor reads it
## for Back precedence and the tests use it as the layout contract.
func drawer_open() -> bool:
	return _timeline_expanded and _is_short()


func _is_short() -> bool:
	return size.y < SHORT_MAX_HEIGHT


func _transport_height() -> float:
	if _transport_bar == null:
		return 44.0
	return maxf(_transport_bar.custom_minimum_size.y, 32.0)


func _band_height() -> float:
	var bar := _transport_height()
	if not _timeline_expanded:
		return bar
	# One shallow band at every height: the short-window drawer and the tall
	# dock share the same 30% clamp and never add the transport row on top.
	return clampf(size.y * BAND_FRACTION, BAND_MIN, BAND_MAX)


func _apply_geometry() -> void:
	if _timeline_panel == null or _body == null:
		return
	var band := _band_height()
	_timeline_panel.custom_minimum_size.y = band
	_timeline_panel.offset_top = -band
	_timeline_panel.offset_bottom = 0.0
	var drawer := _timeline_expanded and _is_short()
	_body.offset_top = 0.0
	_body.offset_bottom = 0.0 if drawer else -(band + float(Kit.GUTTER))
	if _drawer_scrim != null:
		_drawer_scrim.visible = drawer
		_drawer_scrim.offset_top = 0.0
		_drawer_scrim.offset_bottom = 0.0


func _on_scrim_input(event: InputEvent) -> void:
	if not (_timeline_expanded and _is_short()):
		return
	var pressed := false
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		pressed = mouse.pressed and mouse.button_index == MOUSE_BUTTON_LEFT
	elif event is InputEventScreenTouch:
		pressed = (event as InputEventScreenTouch).pressed
	if pressed:
		timeline_collapse_requested.emit()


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
