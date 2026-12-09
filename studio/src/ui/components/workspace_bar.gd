extends PanelContainer
## The one top bar for every layout.
##
## One 44 dp row: Back, the three permanent workspaces as one segmented switch,
## a 1 px divider, the current workspace's scrolling tool strip, and the project
## cluster. Undo and Redo leave the bar below 600 dp and stay reachable in the
## project menu. The switch swaps to the compact labels below 600 dp so all three
## workspaces stay readable. The tool strip scrolls sideways instead of folding
## into an overflow menu, so every workspace action stays one tap away.
##
## While looking through a camera the tabs and tools give way to
## `Camera: <name>` and an Exit control replaces the edit actions. The bar only
## reports intent; the editor owns every action and every workspace switch.

signal action_requested(action: String)
signal workspace_tab_requested(id: String)
signal camera_exit_requested

const HEIGHT_TOUCH := 44
const HEIGHT_DESKTOP := 44
const TAB_HEIGHT_TOUCH := 44
const TAB_HEIGHT_DESKTOP := 28
const NARROW_BAR := 600.0
const SCROLL_DRAG_THRESHOLD := 8.0
const ARROW_SIDE := 44.0
const WORKSPACES := ["scene", "graph", "material"]
const TAB_LABELS := {"scene": "Scene", "graph": "Graph", "material": "Material"}
const COMPACT_LABELS := {"scene": "Scene", "graph": "Graph", "material": "Mat"}

const ACTION_ICONS := {
	"back": "chevron-left",
	"undo": "undo-2",
	"redo": "redo-2",
	"save": "save",
	"menu": "menu",
	"exit_camera": "x",
}
const SCENE_FULL_BREAK := 640.0

var _layout_mode := "studio"
var _workspace := "scene"
var _project_title := "Untitled"
var _dirty := false
var _camera_mode := ""
var _available_width := -1.0
var _compact_labels := false
var _scene_toggles_visible := false
var _compact_drawer_override := -1  # -1 auto, 0 full, 1 compact

var _row: HBoxContainer
var _switch_host: HBoxContainer
var _divider: ColorRect
var _tool_frame: Control
var _tool_host: ScrollContainer
var _tool_touch: Control
var _scroll_left: Button
var _scroll_right: Button
var _scene_toggles: HBoxContainer
var _scene_buttons: Dictionary = {}
var _scene_active: Dictionary = {}
var _touch_mode := false
var _touch_active := false
var _touch_index := -1
var _touch_total := Vector2.ZERO
var _touch_dragging := false
var _pointer_override := false
var _emulated_click := false
var _segments: BSSegmented
var _back_button: Button
var _dirty_dot: ColorRect
var _undo_button: Button
var _redo_button: Button
var _save_button: Button
var _menu_button: Button
var _camera_chip: Button
var _camera_exit_button: Button
var _action_buttons: Dictionary = {}


func _ready() -> void:
	add_theme_constant_override("separation", 0)
	_ensure_built()
	_bind()
	_apply_mode()
	_apply_workspace_state()
	_apply_camera_mode()


## The row can grow, shrink or receive a different action set at any time. One
## cheap visibility pass keeps the edge arrows honest without a signal graph.
func _process(_delta: float) -> void:
	_refresh_tool_scroll()


## The authored scene supplies the row, the switch host, the divider and the
## scrolling tool host. A direct `Script.new()` builds the same structure so the
## contract never depends on which path mounted the bar.
func _ensure_built() -> void:
	_row = get_node_or_null("%Row") as HBoxContainer
	if _row == null:
		_row = HBoxContainer.new()
		_row.name = "Row"
		_row.unique_name_in_owner = true
		_row.add_theme_constant_override("separation", 4)
		add_child(_row)

	_switch_host = get_node_or_null("%SwitchHost") as HBoxContainer
	if _switch_host == null:
		_switch_host = HBoxContainer.new()
		_switch_host.name = "SwitchHost"
		_switch_host.unique_name_in_owner = true
		_switch_host.add_theme_constant_override("separation", 0)
		_switch_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_row.add_child(_switch_host)

	_divider = get_node_or_null("%Divider") as ColorRect
	if _divider == null:
		_divider = ColorRect.new()
		_divider.name = "Divider"
		_divider.unique_name_in_owner = true
		_divider.custom_minimum_size = Vector2(1, 0)
		_divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_row.add_child(_divider)
	_divider.color = Kit.BORDER

	# The strip is a frame, not the scroller itself: the capture layer and the
	# two edge arrows must sit over the same viewport without taking width from
	# the tools. The authored scene supplies this shape; a direct Script.new()
	# builds the same one.
	_tool_frame = get_node_or_null("%ToolFrame") as Control
	if _tool_frame == null:
		_tool_frame = Control.new()
		_tool_frame.name = "ToolFrame"
		_tool_frame.unique_name_in_owner = true
		_row.add_child(_tool_frame)
		if _divider != null:
			_row.move_child(_tool_frame, _divider.get_index() + 1)
	_tool_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tool_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	_tool_host = get_node_or_null("%ToolHost") as ScrollContainer
	if _tool_host == null:
		_tool_host = Kit.make_scroll("horizontal")
		_tool_host.name = "ToolHost"
		_tool_host.unique_name_in_owner = true
	if _tool_host.get_parent() != _tool_frame:
		if _tool_host.get_parent() != null:
			_tool_host.get_parent().remove_child(_tool_host)
		_tool_frame.add_child(_tool_host)
	Kit.configure_scroll(_tool_host, "horizontal")
	_tool_host.scroll_deadzone = int(SCROLL_DRAG_THRESHOLD)
	_tool_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tool_host.size_flags_vertical = Control.SIZE_FILL
	_tool_host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_tool_touch = get_node_or_null("%ToolTouch") as Control
	if _tool_touch == null:
		_tool_touch = Control.new()
		_tool_touch.name = "ToolTouch"
		_tool_touch.unique_name_in_owner = true
		_tool_frame.add_child(_tool_touch)
	_tool_touch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tool_touch.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not _tool_touch.gui_input.is_connected(tool_touch_input):
		_tool_touch.gui_input.connect(tool_touch_input)

	_scroll_left = _tool_frame.get_node_or_null("ScrollLeft") as Button
	if _scroll_left == null:
		_scroll_left = _make_scroll_arrow("ScrollLeft", "chevron-left",
			"Scroll tools left", -1)
		_tool_frame.add_child(_scroll_left)
	_scroll_right = _tool_frame.get_node_or_null("ScrollRight") as Button
	if _scroll_right == null:
		_scroll_right = _make_scroll_arrow("ScrollRight", "chevron-right",
			"Scroll tools right", 1)
		_tool_frame.add_child(_scroll_right)

	if _back_button == null:
		_back_button = _make_action_button("back", "Back")
		_row.add_child(_back_button)
		_row.move_child(_back_button, 0)

	if _scene_toggles == null:
		_scene_toggles = HBoxContainer.new()
		_scene_toggles.name = "SceneToggles"
		_scene_toggles.unique_name_in_owner = true
		_scene_toggles.add_theme_constant_override("separation", 2)
		_scene_toggles.visible = false
		_row.add_child(_scene_toggles)
	_ensure_scene_button("add", "plus", "Add object", false)
	_ensure_scene_button("scene_tree", "layers", "Scene tree", true)
	_ensure_scene_button("inspector", "sliders-horizontal", "Properties", true)
	_ensure_scene_button("render", "clapperboard", "Render & Export", true)
	_ensure_scene_button("panel", "layers", "Scene panel", true)

	_undo_button = _ensure_action_button("undo", "Undo")
	_redo_button = _ensure_action_button("redo", "Redo")
	_save_button = _ensure_action_button("save", "Save project")
	_menu_button = _ensure_action_button("menu", "Project menu")

	if _dirty_dot == null:
		_dirty_dot = ColorRect.new()
		_dirty_dot.name = "DirtyDot"
		_dirty_dot.color = Kit.TEXT
		_dirty_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_dirty_dot.visible = false
		_dirty_dot.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		_dirty_dot.offset_left = -8
		_dirty_dot.offset_top = 3
		_dirty_dot.offset_right = -2
		_dirty_dot.offset_bottom = 9
		_save_button.add_child(_dirty_dot)

	if _camera_chip == null:
		_camera_chip = Button.new()
		_camera_chip.name = "CameraChip"
		_camera_chip.unique_name_in_owner = true
		_camera_chip.focus_mode = Control.FOCUS_NONE
		_camera_chip.disabled = true
		_camera_chip.visible = false
		_camera_chip.add_theme_font_override("font", Kit.font_medium)
		_camera_chip.add_theme_font_size_override("font_size", 11)
		_row.add_child(_camera_chip)

	if _camera_exit_button == null:
		_camera_exit_button = _make_action_button("exit_camera", "Exit camera view")
		_camera_exit_button.pressed.connect(func() -> void: camera_exit_requested.emit())
		_row.add_child(_camera_exit_button)


func _bind() -> void:
	if _segments == null:
		_segments = BSSegmented.new()
		_switch_host.add_child(_segments)
	_segments.name = "Workspaces"
	_segments.unique_name_in_owner = true
	_segments.items = PackedStringArray(_labels())
	_segments.current = workspace_index(_workspace)
	_segments.custom_minimum_size.y = tab_height()
	_segments.row_height = tab_height()
	# The merged bar reads the same active language as the tool strip: a filled
	# surface with a bright underline, never the Basalt accent's dark glyphs.
	_segments.selected_fill = Kit.SURFACE_ACTIVE
	_segments.selected_text = Kit.TEXT
	_segments.selected_underline = Kit.FOCUS_BRIGHT
	_segments.hover_enabled = not _touch_mode
	_segments.focus_mode = Control.FOCUS_NONE
	if not _segments.selected.is_connected(_on_segment_selected):
		_segments.selected.connect(_on_segment_selected)


func _labels() -> Array:
	var source: Dictionary = COMPACT_LABELS if _compact_labels else TAB_LABELS
	var out: Array = []
	for id in WORKSPACES:
		out.append(str(source.get(id, id)))
	return out


func _on_segment_selected(index: int) -> void:
	if index < 0 or index >= WORKSPACES.size():
		return
	workspace_tab_requested.emit(WORKSPACES[index])


func _make_action_button(action_id: String, tooltip: String) -> Button:
	var button: Button = Kit.icon_button(str(ACTION_ICONS.get(action_id, "")), tooltip)
	button.set_meta("action_id", action_id)
	button.set_meta("action_icon", str(ACTION_ICONS.get(action_id, "")))
	button.pressed.connect(func() -> void: action_requested.emit(action_id))
	_action_buttons[action_id] = button
	return button


func _make_scroll_arrow(node_name: String, icon_name: String,
		tooltip: String, direction: int) -> Button:
	var button := Kit.icon_button(icon_name, tooltip, 44, 18)
	button.name = node_name
	button.unique_name_in_owner = true
	button.focus_mode = Control.FOCUS_NONE
	button.set_meta("action_icon", icon_name)
	button.visible = false
	button.pressed.connect(func() -> void: _page_tools(direction))
	return button


func _ensure_action_button(action_id: String, tooltip: String) -> Button:
	var existing := _action_buttons.get(action_id) as Button
	if existing != null:
		return existing
	var button := _make_action_button(action_id, tooltip)
	_row.add_child(button)
	return button


func _ensure_scene_button(id: String, icon_name: String, tooltip: String, toggle := false) -> Button:
	var existing := _scene_buttons.get(id) as Button
	if existing != null:
		return existing
	var button: Button = Kit.icon_button(icon_name, tooltip)
	button.name = "SceneBtn_" + id
	button.toggle_mode = toggle
	button.focus_mode = Control.FOCUS_NONE
	button.set_meta("action_id", id)
	button.set_meta("action_icon", icon_name)
	button.set_meta("label", tooltip)
	button.pressed.connect(func() -> void: action_requested.emit(id))
	_scene_toggles.add_child(button)
	_scene_buttons[id] = button
	return button


func set_scene_toggles_visible(enabled: bool) -> void:
	_scene_toggles_visible = enabled
	_refresh_visibility()
	_refresh_tool_scroll()


func set_compact_drawer_mode(narrow: bool) -> void:
	_compact_drawer_override = 1 if narrow else 0
	_refresh_visibility()


func scene_button(id: String) -> Button:
	return _scene_buttons.get(id, null) as Button


func set_scene_action_active(id: String, active: bool) -> void:
	_scene_active[id] = active
	var button := scene_button(id)
	if button == null:
		return
	if button.toggle_mode:
		button.set_pressed_no_signal(active)
	_refresh_scene_button_style(id)


func _refresh_scene_button_style(id: String) -> void:
	var button := scene_button(id)
	if button == null:
		return
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		button.remove_theme_stylebox_override(state)
	for key in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color"]:
		button.remove_theme_color_override(key)
	button.focus_mode = Control.FOCUS_NONE
	if bool(_scene_active.get(id, false)):
		var active_style := Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_CONTROL, Color(0, 0, 0, 0), 0)
		active_style.border_color = Kit.FOCUS_BRIGHT
		active_style.border_width_bottom = 2
		for state in ["normal", "hover", "pressed", "hover_pressed"]:
			button.add_theme_stylebox_override(state, active_style.duplicate())
		for key in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color"]:
			button.add_theme_color_override(key, Kit.FOCUS_BRIGHT)
	elif _touch_mode:
		var normal := button.get_theme_stylebox("normal")
		if normal != null:
			button.add_theme_stylebox_override("hover", normal.duplicate())
		var pressed := button.get_theme_stylebox("pressed")
		if pressed != null:
			button.add_theme_stylebox_override("hover_pressed", pressed.duplicate())


func set_layout_mode(mode: String) -> void:
	_layout_mode = mode if mode in ["compact", "studio", "desktop"] else "studio"
	_apply_mode()


## Compatibility spelling for the pre-WorkspaceBar shell paths.
func set_mode(mode: String) -> void:
	set_layout_mode(mode)


func set_workspace(id: String) -> void:
	_workspace = id if id in WORKSPACES else "scene"
	_apply_workspace_state()


func set_project(title: String, dirty: bool) -> void:
	_project_title = title if title != "" else "Untitled"
	_dirty = dirty
	_apply_dirty_state()
	_switch_host.tooltip_text = _project_title


func set_history(can_undo: bool, can_redo: bool) -> void:
	_undo_button.disabled = not can_undo
	_redo_button.disabled = not can_redo


## An empty name restores the normal edit bar. A non-empty name is the
## look-through chip: no tabs, no edit actions, one Exit control.
func set_camera_mode(camera_name: String) -> void:
	_camera_mode = camera_name
	_apply_camera_mode()


func set_available_width(value: float) -> void:
	_available_width = value
	var compact := value > 0.0 and value < NARROW_BAR
	if compact != _compact_labels:
		_compact_labels = compact
		if _segments != null:
			_segments.items = PackedStringArray(_labels())
			_segments.current = workspace_index(_workspace)
	_refresh_visibility()


## The look-through chip. It is hidden outside camera mode so it never takes
## bar width from the three workspaces.
func workspace_chip() -> Button:
	return _camera_chip


func segments() -> BSSegmented:
	return _segments


func workspace_index(id: String) -> int:
	return WORKSPACES.find(id)


func workspace_label(id: String) -> String:
	return str((COMPACT_LABELS if _compact_labels else TAB_LABELS).get(id, ""))


func action_button(action_id: String) -> Button:
	return _action_buttons.get(action_id, null)


func visible_action_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	for action_id in _action_buttons.keys():
		var button: Button = _action_buttons[action_id]
		if button != null and button.visible:
			ids.append(str(action_id))
	return ids


func _apply_workspace_state() -> void:
	if _segments != null:
		var index := workspace_index(_workspace)
		if index >= 0:
			_segments.current = index


func _apply_mode() -> void:
	var desktop := _layout_mode == "desktop"
	var height := float(HEIGHT_DESKTOP if desktop else HEIGHT_TOUCH)
	custom_minimum_size.y = height
	var style := Kit.flat_style(Kit.SURFACE_2, 0, Color(0, 0, 0, 0), 0)
	style.content_margin_left = 2
	style.content_margin_right = 2
	style.content_margin_top = 0
	style.content_margin_bottom = 0
	add_theme_stylebox_override("panel", style)
	var button_size := Vector2(28, 28) if desktop else Vector2(44, 44)
	for action_id in _action_buttons.keys():
		var button: Button = _action_buttons[action_id]
		if button == null:
			continue
		button.custom_minimum_size = button_size
		button.add_theme_constant_override("icon_max_width", 18)
		if desktop:
			Kit.exempt_from_hit_floor(button)
	for sid in _scene_buttons.keys():
		var sbtn: Button = _scene_buttons[sid]
		if sbtn == null:
			continue
		sbtn.custom_minimum_size = button_size
		sbtn.add_theme_constant_override("icon_max_width", 18)
		if desktop:
			Kit.exempt_from_hit_floor(sbtn)
		_refresh_scene_button_style(str(sid))
	var tab_height := tab_height()
	if _segments != null:
		_segments.custom_minimum_size.y = tab_height
		_segments.row_height = tab_height
		if desktop:
			Kit.exempt_from_hit_floor(_segments)
	if _tool_frame != null:
		_tool_frame.custom_minimum_size.y = height
	if _tool_host != null:
		_tool_host.custom_minimum_size.y = height
	var arrow_side := ARROW_SIDE
	for arrow in [_scroll_left, _scroll_right]:
		if arrow == null:
			continue
		# Layout mode is width-based, so a 1280x800 dp tablet resolves to
		# desktop while staying touch-first. The row is a 44 dp band in every
		# mode and the arrows fill it, so the 44 dp target is fully reachable.
		arrow.custom_minimum_size = Vector2(arrow_side, arrow_side)
	_place_arrows(arrow_side, height)
	_camera_chip.custom_minimum_size = Vector2(0, tab_height)
	if desktop:
		Kit.exempt_from_hit_floor(_camera_chip)
	_apply_touch_button_styles()
	_refresh_visibility()
	_refresh_tool_scroll()


func _apply_camera_mode() -> void:
	var active := _camera_mode != ""
	_switch_host.visible = not active
	_back_button.visible = not active
	if _divider != null:
		_divider.visible = not active
	if _tool_frame != null:
		_tool_frame.visible = not active
	if active:
		_camera_chip.text = "Camera: " + _camera_mode
		_camera_chip.visible = true
		_camera_chip.tooltip_text = "Looking through %s" % _camera_mode
	else:
		_camera_chip.text = ""
		_camera_chip.visible = false
	_apply_dirty_state()
	_refresh_visibility()


func _apply_dirty_state() -> void:
	_dirty_dot.visible = _dirty and _camera_mode == ""


func _refresh_visibility() -> void:
	var camera := _camera_mode != ""
	var narrow := _available_width > 0.0 and _available_width < NARROW_BAR
	var full_scene := _available_width <= 0.0 or _available_width >= SCENE_FULL_BREAK
	if _compact_drawer_override == 1:
		full_scene = false
	elif _compact_drawer_override == 0:
		full_scene = true
	if _divider != null:
		_divider.visible = not camera and not _scene_toggles_visible
	if _tool_host != null:
		_tool_host.visible = not camera and not _scene_toggles_visible
	if _tool_touch != null and (_scene_toggles_visible or camera):
		_tool_touch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if _scene_toggles != null:
		_scene_toggles.visible = not camera and _scene_toggles_visible and not narrow
		if _scene_toggles.visible:
			for id in ["add", "scene_tree", "inspector", "render"]:
				var b := scene_button(id)
				if b != null:
					b.visible = true if id == "add" else full_scene
			var pbtn := scene_button("panel")
			if pbtn != null:
				pbtn.visible = not full_scene
	_undo_button.visible = not camera and not narrow
	_redo_button.visible = not camera and not narrow
	_save_button.visible = not camera
	_menu_button.visible = not camera
	_camera_exit_button.visible = camera


func _tab_height() -> float:
	return TAB_HEIGHT_DESKTOP if _layout_mode == "desktop" else TAB_HEIGHT_TOUCH


func tab_height() -> float:
	return _tab_height()


func switch_host() -> HBoxContainer:
	return _switch_host


## The scrolling strip between the divider and the project cluster. The editor
## reparents the one authored ContextBar here after ready.
func tool_host() -> ScrollContainer:
	return _tool_host


func tool_scroll_left() -> Button:
	return _scroll_left


func tool_scroll_right() -> Button:
	return _scroll_right


func tool_touch_layer() -> Control:
	return _tool_touch


## The one scroll path used by the arrows, the touch drag and any test. A
## positive delta moves toward the end of the row.
func scroll_tools_by(delta: float) -> void:
	if _tool_host == null:
		return
	var h_bar := _tool_host.get_h_scroll_bar()
	var max_scroll := 0.0
	if h_bar != null:
		max_scroll = maxf(0.0, h_bar.max_value - h_bar.page)
	var target := clampf(
		float(_tool_host.scroll_horizontal) + delta, 0.0, max_scroll)
	_tool_host.scroll_horizontal = int(roundf(target))
	_refresh_tool_scroll()


func tool_scroll_at_end(side: String) -> bool:
	if _tool_host == null:
		return true
	var h_bar := _tool_host.get_h_scroll_bar()
	var max_scroll := 0.0
	if h_bar != null:
		max_scroll = maxf(0.0, h_bar.max_value - h_bar.page)
	if side == "left":
		return float(_tool_host.scroll_horizontal) <= 0.5
	if side == "right":
		return max_scroll <= 0.5 \
			or float(_tool_host.scroll_horizontal) >= max_scroll - 1.0
	return false


## The visible 8 dp track and the 44 dp grab hit that the touch layer provides.
func tool_scroll_track_rect() -> Rect2:
	if _tool_host == null:
		return Rect2()
	return Rect2(
		_tool_host.get_global_position() + Vector2(
			0.0, _tool_host.size.y - Kit.SCROLL_TRACK),
		Vector2(_tool_host.size.x, Kit.SCROLL_TRACK))


func tool_scroll_hit_rect() -> Rect2:
	if _tool_host == null:
		return Rect2()
	return Rect2(_tool_host.get_global_position(),
		Vector2(_tool_host.size.x, Kit.SCROLL_GRAB))


## Touch devices keep hover equal to rest. Desktop keeps the real hover fill.
func set_touch_mode(enabled: bool) -> void:
	_touch_mode = enabled
	_reset_touch_gesture()
	_emulated_click = false
	_pointer_override = false
	if _tool_touch != null:
		_tool_touch.mouse_filter = Control.MOUSE_FILTER_STOP if enabled \
			else Control.MOUSE_FILTER_IGNORE
	if _segments != null:
		_segments.hover_enabled = not enabled
		_segments.queue_redraw()
	_apply_touch_button_styles()


## A hybrid device reports a touchscreen and still has a mouse. The layer must
## only ever swallow what came from a finger: an emulated mouse event (Godot's
## `DEVICE_ID_EMULATION`) is the shadow of a touch and stays behind the layer,
## while a real pointer makes the layer transparent for its event so clicks,
## drags, hover, the wheel and trackpad gestures reach the tool host underneath.
##
## Godot dispatches the emulated pair *before* the touch it belongs to, so after
## real pointer use a finger tap can land its emulated press on a tool button
## before the layer is consulted. That press is balanced by letting its release
## through and skipping the synthesised tap: the button is never left pressed and
## the action still fires exactly once.
func _input(event: InputEvent) -> void:
	if not _touch_mode or _tool_touch == null:
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.canceled:
			_end_touch_session()
		elif touch.pressed:
			# A fresh contact owns the cycle; any stale emulated click is moot.
			_emulated_click = false
		_set_tool_touch_filter(Control.MOUSE_FILTER_STOP)
		return
	if event is InputEventScreenDrag:
		_set_tool_touch_filter(Control.MOUSE_FILTER_STOP)
		return
	if event is InputEventPanGesture or event is InputEventMagnifyGesture:
		_reset_touch_gesture()
		_emulated_click = false
		_pointer_override = true
		_set_tool_touch_filter(Control.MOUSE_FILTER_IGNORE)
		return
	if event is InputEventMouseButton or event is InputEventMouseMotion:
		if event.device == InputEvent.DEVICE_ID_EMULATION:
			if _pointer_override and _touch_active and not _emulated_click \
					and event is InputEventMouseButton \
					and not (event as InputEventMouseButton).pressed:
				# The press escaped before the layer could take it. Let the
				# release land so the button never stays pressed.
				_emulated_click = true
				_set_tool_touch_filter(Control.MOUSE_FILTER_IGNORE)
			return
		_reset_touch_gesture()
		_emulated_click = false
		_pointer_override = true
		_set_tool_touch_filter(Control.MOUSE_FILTER_IGNORE)


## A real pointer or a cancel invalidates any half-finished finger gesture, so a
## lost touch release can never latch the capture layer back over the mouse.
func _reset_touch_gesture() -> void:
	_touch_active = false
	_touch_dragging = false
	_touch_total = Vector2.ZERO
	_touch_index = -1


func _end_touch_session() -> void:
	_reset_touch_gesture()
	_emulated_click = false
	_pointer_override = false
	_set_tool_touch_filter(Control.MOUSE_FILTER_STOP)


func _set_tool_touch_filter(filter: Control.MouseFilter) -> void:
	if _tool_touch != null and _tool_touch.mouse_filter != filter:
		_tool_touch.mouse_filter = filter


func divider() -> Control:
	return _divider


## The real width the selector uses. The switch never expands to fill the row,
## so its minimum is the width a tap target needs.
func workspace_switch_width() -> float:
	if _segments == null:
		return 0.0
	return _segments.get_combined_minimum_size().x


# -------------------------------------------------------------------------
# Tool-strip scrolling
# -------------------------------------------------------------------------

func _page_tools(direction: int) -> void:
	if _tool_host == null:
		return
	var page := maxf(160.0, _tool_host.size.x - Kit.SCROLL_GRAB)
	scroll_tools_by(float(direction) * page)


func _refresh_tool_scroll() -> void:
	if _tool_host == null or _scroll_left == null or _scroll_right == null:
		return
	if _scene_toggles_visible or _camera_mode != "":
		if _scroll_left.visible:
			_scroll_left.visible = false
		if _scroll_right.visible:
			_scroll_right.visible = false
		return
	var h_bar := _tool_host.get_h_scroll_bar()
	if h_bar == null:
		return
	var max_scroll := maxf(0.0, h_bar.max_value - h_bar.page)
	var overflow := max_scroll > 0.5
	var position := float(_tool_host.scroll_horizontal)
	var show_left := overflow and position > 0.5
	var show_right := overflow and position < max_scroll - 1.0
	if _scroll_left.visible != show_left:
		_scroll_left.visible = show_left
	if _scroll_right.visible != show_right:
		_scroll_right.visible = show_right


## The arrows are 44 dp and the row is a 44 dp band, so centring puts them on
## the row bounds; the arithmetic still centres a shorter row around them.
func _place_arrows(side: float, height: float) -> void:
	if _scroll_left != null:
		_scroll_left.set_anchors_preset(Control.PRESET_TOP_LEFT)
		_scroll_left.offset_left = 0.0
		_scroll_left.offset_right = side
		var y_left := (height - side) * 0.5
		_scroll_left.offset_top = y_left
		_scroll_left.offset_bottom = y_left + side
	if _scroll_right != null:
		_scroll_right.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		_scroll_right.offset_left = -side
		_scroll_right.offset_right = 0.0
		var y_right := (height - side) * 0.5
		_scroll_right.offset_top = y_right
		_scroll_right.offset_bottom = y_right + side


## A touch press on the tool viewport. A horizontal drag over the threshold
## pans the strip; a clean tap is forwarded to the real button under the
## finger. The layer never requires a blank gutter.
func tool_touch_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.canceled:
			_end_touch_session()
			return
		if touch.pressed:
			_touch_active = true
			_touch_index = touch.index
			_touch_total = Vector2.ZERO
			_touch_dragging = false
			return
		if not _touch_active or touch.index != _touch_index:
			return
		var moved := _touch_total.length() > SCROLL_DRAG_THRESHOLD
		if not _touch_dragging and not moved and not _emulated_click:
			_activate_tool_at(touch.position)
		_end_touch_session()
		return
	if event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if not _touch_active or drag.index != _touch_index:
			return
		_touch_total += drag.relative
		if not _touch_dragging \
				and absf(_touch_total.x) > SCROLL_DRAG_THRESHOLD \
				and absf(_touch_total.x) > absf(_touch_total.y):
			_touch_dragging = true
			scroll_tools_by(-_touch_total.x)
		elif _touch_dragging:
			scroll_tools_by(-drag.relative.x)


func _activate_tool_at(local_position: Vector2) -> void:
	if _tool_touch == null or _tool_host == null:
		return
	var button := _button_at_global(
		_tool_touch.get_global_position() + local_position, _tool_host)
	if button == null:
		return
	if button.toggle_mode:
		button.set_pressed_no_signal(not button.button_pressed)
	button.pressed.emit()


func _button_at_global(point: Vector2, root: Node) -> BaseButton:
	for child in root.get_children():
		if child is BaseButton:
			var button := child as BaseButton
			if button.is_visible_in_tree() and not button.disabled \
					and button.get_global_rect().has_point(point):
				return button
		var found := _button_at_global(point, child)
		if found != null:
			return found
	return null


func _apply_touch_button_styles() -> void:
	for id in _action_buttons.keys():
		_apply_touch_button_style(_action_buttons[id] as Button)
	for sid in _scene_buttons.keys():
		_refresh_scene_button_style(str(sid))
	_apply_touch_button_style(_scroll_left)
	_apply_touch_button_style(_scroll_right)


func _apply_touch_button_style(button: Button) -> void:
	if button == null:
		return
	if _touch_mode:
		if not button.has_meta("_ws_touch_styles"):
			button.set_meta("_ws_touch_styles", {
				"hover": button.get_theme_stylebox("hover"),
				"hover_pressed": button.get_theme_stylebox("hover_pressed"),
			})
		var normal := button.get_theme_stylebox("normal")
		if normal != null:
			button.add_theme_stylebox_override("hover", normal.duplicate())
		else:
			button.remove_theme_stylebox_override("hover")
		var pressed := button.get_theme_stylebox("pressed")
		if pressed != null:
			button.add_theme_stylebox_override("hover_pressed", pressed.duplicate())
		else:
			button.remove_theme_stylebox_override("hover_pressed")
	elif button.has_meta("_ws_touch_styles"):
		var saved: Dictionary = button.get_meta("_ws_touch_styles")
		for state in saved.keys():
			var style: StyleBox = saved[state]
			if style != null:
				button.add_theme_stylebox_override(str(state), style)
			else:
				button.remove_theme_stylebox_override(str(state))
		button.remove_meta("_ws_touch_styles")
