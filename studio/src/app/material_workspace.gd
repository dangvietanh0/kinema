extends Control
## The Material Editor workspace: mounts the authored ShadingPanel coordinator
## and routes the responsive library column across breakpoints (<600 overlay,
## 600-767 240 dp, 768-1023 280 dp, >=1024 300 dp).

signal panel_state_changed

const WorkspacePanelScript = preload("res://src/ui/components/workspace_panel.gd")

const NARROW_BREAK := 600.0
const MEDIUM_BREAK := 768.0
const WIDE_BREAK := 1024.0
const DOCK_BREAK := 1024.0
const OVERLAY_MARGIN := 16.0

var _layout: VBoxContainer
var _narrow_bar: HBoxContainer
var _materials_button: Button
var _shading_panel: VBoxContainer
var _overlay: Control
var _bound := false


func _ready() -> void:
	_bind()
	_apply_responsive(size.x)


func _bind() -> void:
	if _bound:
		return
	_bound = true
	_layout = get_node_or_null("%Layout") as VBoxContainer
	_narrow_bar = get_node_or_null("%NarrowBar") as HBoxContainer
	_materials_button = get_node_or_null("%MaterialsButton") as Button
	_shading_panel = get_node_or_null("%ShadingPanel") as VBoxContainer
	_overlay = get_node_or_null("%WorkspaceOverlay") as Control
	if _materials_button != null:
		if _materials_button.icon == null:
			_materials_button.icon = Kit.icon_texture("palette")
			_materials_button.add_theme_constant_override("icon_max_width", 15)
			_materials_button.add_theme_constant_override("h_separation", 6)
		if not _materials_button.pressed.is_connected(toggle_library_overlay):
			_materials_button.pressed.connect(toggle_library_overlay)
	if _overlay != null and _overlay.has_signal("closed") \
			and not _overlay.is_connected("closed", _on_overlay_closed):
		_overlay.connect("closed", _on_overlay_closed)
	if not resized.is_connected(_on_workspace_resized):
		resized.connect(_on_workspace_resized)


func shading_panel() -> Control:
	_bind()
	return _shading_panel


func set_target(object_id: String, part_path := "", surface := -1) -> void:
	_bind()
	if _shading_panel != null and _shading_panel.has_method("set_target"):
		_shading_panel.set_target(object_id, part_path, surface)


func assign_bar() -> Control:
	_bind()
	if _shading_panel != null and _shading_panel.has_method("assign_bar"):
		return _shading_panel.assign_bar()
	return null


func narrow_bar() -> Control:
	_bind()
	return _narrow_bar


func materials_button() -> Button:
	_bind()
	return _materials_button


func workspace_overlay() -> Control:
	_bind()
	return _overlay


func set_available_width(width: float) -> void:
	_bind()
	_apply_responsive(width)


func toggle_library_panel() -> void:
	_bind()
	if size.x < DOCK_BREAK:
		toggle_library_overlay()
	elif _shading_panel != null and _shading_panel.has_method("set_library_expanded"):
		var expanded := bool(_shading_panel.call("library_expanded"))
		_shading_panel.call("set_library_expanded", not expanded, true)
		panel_state_changed.emit()


func toggle_library_overlay() -> void:
	_bind()
	if _shading_panel == null or _overlay == null:
		return
	var lib_panel: Control = _shading_panel.library_panel() \
		if _shading_panel.has_method("library_panel") else null
	if lib_panel == null:
		return
	if _overlay.call("mode") == WorkspacePanelScript.Mode.OVERLAY \
			and _overlay.call("content") == lib_panel:
		close_overlay()
		return
	_overlay.call("set_content", lib_panel)
	_overlay.call("set_title", "Materials")
	_overlay.call("set_badge", "")
	_overlay.call("set_mode", WorkspacePanelScript.Mode.OVERLAY)
	_overlay.call("set_panel_width", maxf(0.0, size.x - OVERLAY_MARGIN))
	if _shading_panel.has_method("prepare_overlay"):
		_shading_panel.call("prepare_overlay")
	panel_state_changed.emit()


func close_overlay() -> void:
	if _overlay != null:
		var was_open: bool = _overlay.call("mode") != WorkspacePanelScript.Mode.HIDDEN
		_overlay.call("set_mode", WorkspacePanelScript.Mode.HIDDEN)
		if was_open:
			panel_state_changed.emit()


func _on_overlay_closed() -> void:
	panel_state_changed.emit()


func _on_workspace_resized() -> void:
	_apply_responsive(size.x)


func _apply_responsive(width: float) -> void:
	if _layout == null or width <= 0.0:
		return
	var lib_panel: Control = _shading_panel.library_panel() \
		if (_shading_panel != null and _shading_panel.has_method("library_panel")) else null
	# Material toggle lives on ContextBar; hide the legacy 44 dp NarrowBar row.
	if _narrow_bar != null:
		_narrow_bar.visible = false
	var narrow := width < DOCK_BREAK
	if narrow:
		var overlay_showing: bool = _overlay != null \
			and _overlay.call("mode") == WorkspacePanelScript.Mode.OVERLAY \
			and _overlay.call("content") == lib_panel
		if lib_panel != null and not overlay_showing:
			lib_panel.visible = false
		if _overlay != null and _overlay.call("mode") == WorkspacePanelScript.Mode.OVERLAY:
			_overlay.call("set_panel_width", maxf(0.0, width - OVERLAY_MARGIN))
		return

	if _overlay != null and _overlay.call("mode") != WorkspacePanelScript.Mode.HIDDEN:
		_overlay.call("set_content", null)
		_overlay.call("set_mode", WorkspacePanelScript.Mode.HIDDEN)
	_restore_library_panel(lib_panel)
	if lib_panel != null:
		lib_panel.visible = true
		lib_panel.custom_minimum_size.x = 300.0
	if _shading_panel != null and _shading_panel.has_method("apply_library_layout"):
		_shading_panel.call("apply_library_layout")


func _restore_library_panel(lib_panel: Control) -> void:
	if lib_panel == null or _shading_panel == null:
		return
	var body: Control = _shading_panel.body() if _shading_panel.has_method("body") else null
	if body == null:
		return
	if lib_panel.get_parent() != body:
		if lib_panel.get_parent() != null:
			lib_panel.get_parent().remove_child(lib_panel)
		body.add_child(lib_panel)
	if body.get_child_count() > 0:
		body.move_child(lib_panel, 0)


func mount_content(content: Control) -> void:
	if content == null:
		return
	if _shading_panel != null and content != _shading_panel:
		if content.get_parent() != self:
			add_child(content)
