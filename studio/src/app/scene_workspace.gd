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
signal narrow_action_requested(id: String)

const COLUMN_DEFAULT := 240.0
const COLUMN_MIN := 180.0
const COLUMN_MAX_FRACTION := 0.40
const COLUMN_SPLITTER_WIDTH := 44.0
const COLUMN_RESET_MSEC := 400
const BAND_MIN := 120.0
const BAND_FRACTION := 0.35
const BAND_COLLAPSED := 44.0
const BAND_HANDLE_H := 44.0
const STAGE_FLOOR_H := 160.0
const BAND_HEIGHT_KEY := "ui.timeline.band_height"
const OVERLAY_MARGIN := 16.0
const OVERLAY_MAX := 320.0
const NARROW_BAR := 600.0
const WorkspacePanelScript = preload("res://src/ui/components/workspace_panel.gd")
const ToolRailScript = preload("res://src/ui/components/tool_rail.gd")
const ContextualStripScript = preload("res://src/ui/components/contextual_strip.gd")

var _body: HBoxContainer
var _stage_mount: Control
var _right_column: VBoxContainer
var _column_splitter: Control
var _column_width := COLUMN_DEFAULT
var _column_dragging := false
var _column_drag_start_x := 0.0
var _column_drag_start_width := COLUMN_DEFAULT
var _column_last_press_msec := -100000
var _column_last_press_x := -100000.0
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
var _hud_layer: Control
var _tool_rail: Control
var _contextual_strip: Control
var _narrow_pill: PanelContainer
var _narrow_buttons: Dictionary = {}
var _hud_right_inset := 0.0
var _hud_visible := true
var _timeline: Control
var _timeline_expanded := false
var _right_column_docked := false
var _outliner_hidden := true
var _inspector_hidden := true


func _ready() -> void:
	_band_desired = float(Prefs.get_value(BAND_HEIGHT_KEY, BAND_MIN))
	_bind()
	_style_chrome()
	_restore_column_width()
	_apply_geometry()
	if not resized.is_connected(_apply_geometry):
		resized.connect(_apply_geometry)
	set_timeline_expanded(false)
	set_right_column_docked(false)


func _bind() -> void:
	_body = get_node_or_null("%Body") as HBoxContainer
	_stage_mount = get_node_or_null("%StageMount") as Control
	_right_column = get_node_or_null("%RightColumn") as VBoxContainer
	_column_splitter = get_node_or_null("%ColumnSplitter") as Control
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
	if _column_splitter != null:
		_column_splitter.mouse_filter = Control.MOUSE_FILTER_STOP
		_column_splitter.mouse_default_cursor_shape = Control.CURSOR_HSIZE
		if not _column_splitter.gui_input.is_connected(_on_splitter_input):
			_column_splitter.gui_input.connect(_on_splitter_input)
	_ensure_stage_hud()


func _ensure_stage_hud() -> void:
	if _hud_layer != null:
		return
	_hud_layer = Control.new()
	_hud_layer.name = "StageHud"
	_hud_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_hud_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hud_layer)
	if _overlay_host != null and _overlay_host.get_parent() == self:
		move_child(_hud_layer, _overlay_host.get_index())

	_tool_rail = ToolRailScript.new()
	_tool_rail.name = "ToolRail"
	_tool_rail.collapsed_changed.connect(func(_c: bool) -> void: _layout_stage_hud())
	_hud_layer.add_child(_tool_rail)

	_contextual_strip = ContextualStripScript.new()
	_contextual_strip.name = "ContextualStrip"
	_contextual_strip.visible = false
	_hud_layer.add_child(_contextual_strip)

	_narrow_pill = PanelContainer.new()
	_narrow_pill.name = "NarrowCornerPill"
	var pstyle := Kit.flat_style(Color(0.047, 0.047, 0.047, 0.92), Kit.R_FLOAT, Kit.BORDER_SOFT, 1)
	pstyle.content_margin_left = 4
	pstyle.content_margin_right = 4
	pstyle.content_margin_top = 4
	pstyle.content_margin_bottom = 4
	_narrow_pill.add_theme_stylebox_override("panel", pstyle)
	_narrow_pill.visible = false
	var prow := HBoxContainer.new()
	prow.add_theme_constant_override("separation", 4)
	_narrow_pill.add_child(prow)
	for pair in [["add", "plus", "Add object"], ["panel", "layers", "Scene panel"]]:
		var bid := str(pair[0])
		var btn: Button = Kit.icon_button(str(pair[1]), str(pair[2]), 44, 18)
		btn.name = "Narrow_" + bid
		btn.toggle_mode = bid == "panel"
		btn.focus_mode = Control.FOCUS_NONE
		btn.set_meta("action_id", bid)
		btn.pressed.connect(func() -> void: narrow_action_requested.emit(bid))
		prow.add_child(btn)
		_narrow_buttons[bid] = btn
	_hud_layer.add_child(_narrow_pill)


func _style_chrome() -> void:
	if _timeline_panel != null:
		_timeline_panel.add_theme_stylebox_override(
			"panel", Kit.flat_style(Kit.SURFACE, 0, Color(0, 0, 0, 0), 0))
	for panel in [_outliner_panel, _inspector_panel]:
		if panel == null:
			continue
		panel.add_theme_stylebox_override(
			"panel", Kit.flat_style(Kit.SURFACE, 0, Color(0, 0, 0, 0), 0))
	if _column_splitter != null and _column_splitter.get_node_or_null("Line") == null:
		var line := ColorRect.new()
		line.name = "Line"
		line.color = Kit.BORDER
		line.mouse_filter = Control.MOUSE_FILTER_IGNORE
		line.anchor_left = 0.5
		line.anchor_right = 0.5
		line.anchor_top = 0.0
		line.anchor_bottom = 1.0
		line.offset_left = -6.0
		line.offset_right = 6.0
		line.offset_top = 0.0
		line.offset_bottom = 0.0
		_column_splitter.add_child(line)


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


## The live width of the docked Scene column. A hidden column reserves nothing.
func column_width() -> float:
	return _effective_column_width()


func column_splitter() -> Control:
	return _column_splitter


## Explicit sets and drag releases persist. The drag preview goes through
## `_preview_column_width()` so moving the splitter never spams Prefs.
func set_column_width(value: float, persist := true) -> void:
	_column_width = _clamp_column_width(value)
	_apply_right_column()
	if persist:
		Prefs.set_value("ui.scene.column_width", _column_width)


func timeline_mount() -> Control:
	return _timeline_mount


func timeline_band() -> PanelContainer:
	return _timeline_panel


func transport_bar() -> PanelContainer:
	return _transport_bar


func overlay_host() -> Control:
	return _overlay_host


func hud_layer() -> Control:
	return _hud_layer


func tool_rail() -> Control:
	return _tool_rail


func contextual_strip() -> Control:
	return _contextual_strip


func narrow_button(id: String) -> Button:
	return _narrow_buttons.get(id, null) as Button


func set_hud_visible(enabled: bool) -> void:
	_hud_visible = enabled
	if _hud_layer != null:
		_hud_layer.visible = enabled


func set_hud_right_inset(inset: float) -> void:
	_hud_right_inset = maxf(0.0, inset)
	_apply_geometry()


func set_narrow_panel_active(active: bool) -> void:
	var btn := narrow_button("panel")
	if btn == null:
		return
	btn.set_pressed_no_signal(active)
	btn.remove_theme_stylebox_override("normal")
	btn.remove_theme_stylebox_override("pressed")
	if active:
		var st := Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_CONTROL, Color(0, 0, 0, 0), 0)
		st.border_width_bottom = 2
		st.border_color = Kit.FOCUS_BRIGHT
		btn.add_theme_stylebox_override("normal", st)
		btn.add_theme_stylebox_override("pressed", st.duplicate())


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
	var floating_pill := (not _timeline_expanded) and size.x >= NARROW_BAR
	if _transport_bar != null and _transport_bar.has_method("set_floating_pill"):
		_transport_bar.call("set_floating_pill", floating_pill)
	_timeline_panel.custom_minimum_size.y = band
	if floating_pill:
		_timeline_panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		_timeline_panel.anchor_left = 0.5
		_timeline_panel.anchor_right = 0.5
		_timeline_panel.anchor_top = 1.0
		_timeline_panel.anchor_bottom = 1.0
		_timeline_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_timeline_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
		var shift_x := -_hud_right_inset * 0.5 if not right_column_visible() else 0.0
		_timeline_panel.offset_left = shift_x
		_timeline_panel.offset_right = shift_x
		_timeline_panel.offset_top = -(band + 8.0)
		_timeline_panel.offset_bottom = -8.0
		_body.offset_top = 0.0
		_body.offset_bottom = 0.0
	else:
		_timeline_panel.add_theme_stylebox_override(
			"panel", Kit.flat_style(Kit.SURFACE, 0, Color(0, 0, 0, 0), 0))
		_timeline_panel.anchor_left = 0.0
		_timeline_panel.anchor_right = 1.0
		_timeline_panel.anchor_top = 1.0
		_timeline_panel.anchor_bottom = 1.0
		_timeline_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_timeline_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
		_timeline_panel.offset_left = 0.0
		_timeline_panel.offset_right = 0.0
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
	_apply_right_column()
	_layout_stage_hud()


func _layout_stage_hud() -> void:
	if _hud_layer == null:
		return
	var narrow := size.x > 0.0 and size.x < NARROW_BAR
	var right_col_w := _effective_column_width() + (COLUMN_SPLITTER_WIDTH if right_column_visible() else 0.0)
	var stage_w := maxf(240.0, size.x - right_col_w)
	var bottom_reserve := 0.0
	if _timeline_panel != null and _timeline_panel.visible:
		if _timeline_expanded or narrow:
			bottom_reserve = BAND_COLLAPSED + float(Kit.GUTTER) if not _timeline_expanded else band_height() + float(Kit.GUTTER)
		else:
			bottom_reserve = BAND_COLLAPSED + 16.0
	var stage_h := maxf(120.0, size.y - bottom_reserve)
	var right_reserve := _hud_right_inset if right_col_w <= 0.0 else 0.0
	if _tool_rail != null:
		_tool_rail.position = Vector2(8.0, 8.0)
		var rail_max_h := maxf(52.0, stage_h - 16.0 - (52.0 if (narrow and _contextual_strip != null and _contextual_strip.visible) else 0.0))
		_tool_rail.call("set_max_height", rail_max_h)
	if _narrow_pill != null:
		_narrow_pill.visible = narrow and _hud_visible
		if _narrow_pill.visible:
			var pw := maxf(100.0, _narrow_pill.get_combined_minimum_size().x)
			var ph := maxf(52.0, _narrow_pill.get_combined_minimum_size().y)
			_narrow_pill.size = Vector2(pw, ph)
			# Sit directly below the 92x92 top-right NavGizmo (y = 8..100) so the two
			# never collide or steal taps at < 600 dp.
			_narrow_pill.position = Vector2(maxf(8.0, stage_w - pw - 10.0 - right_reserve), 108.0)
	if _contextual_strip != null:
		var rail_r := 60.0
		if _tool_rail != null:
			rail_r = (_tool_rail.call("rail_rect") as Rect2).end.x
		if not narrow:
			var left_min := rail_r + 10.0
			var nav_reserve := 102.0 + 10.0 + right_reserve
			var max_w := maxf(120.0, stage_w - left_min - nav_reserve)
			_contextual_strip.call("set_max_width", max_w)
			var sw: float = _contextual_strip.size.x
			var sx := clampf((stage_w - sw) * 0.5, left_min, maxf(left_min, stage_w - nav_reserve - sw))
			_contextual_strip.position = Vector2(sx, 8.0)
		else:
			var max_w := maxf(120.0, stage_w - 16.0)
			_contextual_strip.call("set_max_width", max_w)
			var sw: float = _contextual_strip.size.x
			var sh: float = _contextual_strip.size.y
			var sx := maxf(8.0, (stage_w - sw) * 0.5)
			_contextual_strip.position = Vector2(sx, maxf(8.0, stage_h - sh - 8.0))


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
	_right_column.custom_minimum_size.x = _effective_column_width()
	if _column_splitter != null:
		_column_splitter.custom_minimum_size.x = COLUMN_SPLITTER_WIDTH
		_column_splitter.visible = column_visible
	for id in ["outliner", "inspector"]:
		var wrapper := _wrapper(id)
		if wrapper != null:
			wrapper.visible = not panel_hidden(id)


func _effective_column_width() -> float:
	if not _right_column_docked \
			or (_outliner_hidden and _inspector_hidden):
		return 0.0
	return _clamp_column_width(_column_width)


## 180 dp is the floor at every size. The ceiling follows the real body, not a
## window constant, so a splitter drag and a later resize agree.
func _clamp_column_width(value: float) -> float:
	var max_width := maxf(COLUMN_MIN, value)
	if _body != null and _body.size.x > 1.0:
		max_width = maxf(COLUMN_MIN, _body.size.x * COLUMN_MAX_FRACTION)
	return clampf(value, COLUMN_MIN, max_width)


func _restore_column_width() -> void:
	_column_width = maxf(COLUMN_MIN,
		float(Prefs.get_value("ui.scene.column_width", COLUMN_DEFAULT)))


func _preview_column_width(value: float) -> void:
	_column_width = _clamp_column_width(value)
	_apply_right_column()


func _on_splitter_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse := event as InputEventMouseButton
		if mouse.button_index != MOUSE_BUTTON_LEFT:
			return
		if mouse.pressed:
			_begin_column_drag(mouse.global_position.x)
		else:
			_end_column_drag()
	elif event is InputEventMouseMotion and _column_dragging:
		_drag_column_to((event as InputEventMouseMotion).global_position.x)
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		var touch_base := 0.0
		if _column_splitter != null:
			touch_base = _column_splitter.get_global_position().x
		if touch.pressed:
			_begin_column_drag(touch_base + touch.position.x)
		else:
			_end_column_drag()
	elif event is InputEventScreenDrag and _column_dragging:
		var drag := event as InputEventScreenDrag
		var drag_base := 0.0
		if _column_splitter != null:
			drag_base = _column_splitter.get_global_position().x
		_drag_column_to(drag_base + drag.position.x)


func _begin_column_drag(global_x: float) -> void:
	var now := Time.get_ticks_msec()
	if now - _column_last_press_msec <= COLUMN_RESET_MSEC \
			and absf(global_x - _column_last_press_x) <= COLUMN_SPLITTER_WIDTH:
		_column_last_press_msec = -100000
		_column_dragging = false
		set_column_width(COLUMN_DEFAULT)
		return
	_column_last_press_msec = now
	_column_last_press_x = global_x
	_column_dragging = true
	_column_drag_start_x = global_x
	_column_drag_start_width = _effective_column_width()
	if _column_drag_start_width <= 0.0:
		_column_drag_start_width = _column_width


func _drag_column_to(global_x: float) -> void:
	if not _column_dragging:
		return
	var delta := global_x - _column_drag_start_x
	_preview_column_width(_column_drag_start_width - delta)


func _end_column_drag() -> void:
	if not _column_dragging:
		return
	_column_dragging = false
	Prefs.set_value("ui.scene.column_width", _column_width)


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
