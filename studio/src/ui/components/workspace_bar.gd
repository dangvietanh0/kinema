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
const HEIGHT_DESKTOP := 32
const TAB_HEIGHT_TOUCH := 44
const TAB_HEIGHT_DESKTOP := 28
const NARROW_BAR := 600.0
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

var _layout_mode := "studio"
var _workspace := "scene"
var _project_title := "Untitled"
var _dirty := false
var _camera_mode := ""
var _available_width := -1.0
var _compact_labels := false

var _row: HBoxContainer
var _switch_host: HBoxContainer
var _divider: ColorRect
var _tool_host: ScrollContainer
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

	_tool_host = get_node_or_null("%ToolHost") as ScrollContainer
	if _tool_host == null:
		_tool_host = ScrollContainer.new()
		_tool_host.name = "ToolHost"
		_tool_host.unique_name_in_owner = true
		_tool_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_tool_host.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		_tool_host.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_row.add_child(_tool_host)

	if _back_button == null:
		_back_button = _make_action_button("back", "Back")
		_row.add_child(_back_button)
		_row.move_child(_back_button, 0)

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


func _ensure_action_button(action_id: String, tooltip: String) -> Button:
	var existing := _action_buttons.get(action_id) as Button
	if existing != null:
		return existing
	var button := _make_action_button(action_id, tooltip)
	_row.add_child(button)
	return button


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
	var tab_height := tab_height()
	if _segments != null:
		_segments.custom_minimum_size.y = tab_height
		_segments.row_height = tab_height
		if desktop:
			Kit.exempt_from_hit_floor(_segments)
	if _tool_host != null:
		_tool_host.custom_minimum_size.y = height
	_camera_chip.custom_minimum_size = Vector2(0, tab_height)
	if desktop:
		Kit.exempt_from_hit_floor(_camera_chip)
	_refresh_visibility()


func _apply_camera_mode() -> void:
	var active := _camera_mode != ""
	_switch_host.visible = not active
	_back_button.visible = not active
	if _divider != null:
		_divider.visible = not active
	if _tool_host != null:
		_tool_host.visible = not active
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


func divider() -> Control:
	return _divider


## The real width the selector uses. The switch never expands to fill the row,
## so its minimum is the width a tap target needs.
func workspace_switch_width() -> float:
	if _segments == null:
		return 0.0
	return _segments.get_combined_minimum_size().x
