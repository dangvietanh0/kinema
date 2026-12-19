extends Control
## W1 shell contract: layout/workspace API, WorkspaceBar, context row, floats,
## the project menu and the transport.
##
## The suite boots the real application shell at the sizes the spec budgets for
## and reads the live controls. It never fabricates a control or a state.

const PROJECT_TITLE := "Shell suite"
const SCENE_TOOLS := ["select", "move", "rotate", "scale", "add", "light_add",
	"camera_view", "scene_tree", "inspector", "loop", "snap", "fit", "clip",
	"fps", "duration", "frame", "render_preview", "grid", "view"]
const SettingsPanelScript = preload("res://src/ui/settings_panel.gd")
const TimelineScript = preload("res://src/ui/timeline.gd")

var _failures: Array[String] = []
var _checks := 0
var _main: Control = null


func _fail(message: String) -> void:
	_failures.append(message)
	printerr("SHELL FAIL: " + message)


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("SHELL OK: " + message)
	else:
		_fail(message)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_window().size = Vector2i(915, 412)
	await get_tree().process_frame
	await get_tree().process_frame
	await _test_legacy_workspace_preference()
	await _test_layout_and_workspace_api()
	await _test_workspace_bar_and_floats()
	await _test_task4_regressions()
	await _test_one_row_chrome()
	await _test_compact_top_bar()
	await _test_context_bar_overflow_and_icons()
	await _test_transport()
	await _test_shell_anatomy_and_panels()
	await _test_rig_workspace_no_timeline()
	await _test_rig_overlay_hidden_outside_workbench()
	await _test_camera_view()
	await _test_workspace_switch_with_open_surfaces()
	await _test_back_precedence()
	await _test_desktop_shell()
	await _test_right_column_hide()
	await _test_version_strings()
	_test_diagnostics_wiring()
	await _test_viewport_first_context_wiring()
	_finish()


func _boot_main(width: int, height: int, reset_workspace := true) -> Control:
	get_window().size = Vector2i(width, height)
	await get_tree().process_frame
	if _main != null and is_instance_valid(_main):
		remove_child(_main)
		_main.free()
		_main = null
	if reset_workspace:
		Prefs.set_value("editor.workspace", "scene")
		Prefs.set_value("ui.workspace", "scene")
	# Each boot owns its arrangement. The layout API test above persists an
	# explicit Studio choice; without this reset every later size would boot
	# Studio and the 360 dp case would be clamped to 480 logical pixels instead
	# of resolving Compact.
	Prefs.set_value("display.layout", "auto")
	var packed: PackedScene = load("res://src/app/main.tscn")
	var main: Control = packed.instantiate()
	add_child(main)
	await get_tree().process_frame
	main._on_new_project_requested(PROJECT_TITLE, "blank")
	for _i in 4:
		await get_tree().process_frame
	main._editor._overlay.clear_toast()
	_main = main
	return main


func _resize_main(main: Control, value: Vector2i) -> void:
	get_window().size = value
	for _i in 3:
		await get_tree().process_frame
	main.refresh_layout_scale()
	await get_tree().process_frame


func _float_inside(editor: Control, float_node: Control) -> bool:
	var area: Rect2 = editor.get_global_rect()
	return area.grow(0.5).encloses(float_node.rect())


## The old `editor.workspace` preference predates the three canonical ids. A
## project opened with `shading` must land on Material, and the new key has to
## carry the canonical id afterwards.
func _test_legacy_workspace_preference() -> void:
	Prefs.clear_value("ui.workspace")
	Prefs.set_value("editor.workspace", "shading")
	var main = await _boot_main(915, 412, false)
	var editor = main._editor
	_check(editor.workspace() == "material", "editor.workspace shading migrates to material")
	_check(Prefs.get_value("ui.workspace", "") == "material",
		"the migration writes the canonical ui.workspace")
	Prefs.set_value("editor.workspace", "scene")
	Prefs.set_value("ui.workspace", "scene")


func _test_layout_and_workspace_api() -> void:
	var main = await _boot_main(915, 412)
	var editor = main._editor
	editor.set_layout_mode("studio")
	await get_tree().process_frame
	_check(editor.layout_mode() == "studio", "set_layout_mode resolves to studio")
	_check(Prefs.get_value("display.layout", "") == "studio",
		"the layout preference keeps the display.layout key")

	editor.set_workspace("graph")
	await get_tree().process_frame
	_check(editor.workspace() == "graph", "set_workspace switches to graph")
	_check(Prefs.get_value("editor.workspace", "") == "graph",
		"the workspace persists under editor.workspace")
	_check(Prefs.get_value("ui.workspace", "") == "graph",
		"the workspace persists under ui.workspace")
	editor.set_workspace("scene", false)
	_check(editor.workspace() == "scene", "set_workspace(..., false) does not persist")
	_check(Prefs.get_value("editor.workspace", "") == "graph",
		"a non-persisted switch leaves the saved workspace alone")
	_check(Prefs.get_value("ui.workspace", "") == "graph",
		"a non-persisted switch leaves ui.workspace alone")

	editor.set_workspace("bogus")
	_check(editor.workspace() == "scene", "an invalid workspace id falls back to scene")


func _test_workspace_bar_and_floats() -> void:
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var bar = editor._workspace_bar
	_check(bar.size.y >= 43.5 and bar.size.y <= 44.5, "touch top bar is 44 dp")
	_check(not bar.visible_action_ids().has("render"), "no render action lives in the top bar")

	var segments: BSSegmented = bar.segments()
	_check(segments != null and segments.visible,
		"the workspace switch is a visible segmented control")
	_check(segments.items.size() == 3, "the switch has exactly three segments")
	var labels := {"scene": "Scene", "graph": "Graph", "material": "Material"}
	for id in ["scene", "graph", "material"]:
		var index: int = bar.workspace_index(id)
		_check(index >= 0, "the %s segment exists" % id)
		if index >= 0:
			_check(bar.workspace_label(id) == labels[id],
				"the %s segment is labelled" % id)
			_check(segments.items[index] == labels[id],
				"the %s segment shows its label" % id)
	_check(bar.workspace_index("shading") == -1,
		"Shading is no longer a workspace segment")
	_check(bar.workspace_index("animate") == -1,
		"Animate is no longer a workspace segment")
	_check(not bar.has_method("more_button"), "the More workspace control is gone")
	_check(not bar.has_signal("more_workspaces_requested"),
		"the More workspace signal is gone")

	editor.set_workspace("graph")
	await get_tree().process_frame
	_check(segments.current == bar.workspace_index("graph"),
		"the segment follows the workspace")
	_check(editor.theme == Kit.theme, "the Editor subtree keeps the Kit theme")
	_check(editor.scene_file_path == "res://src/app/editor.tscn",
		"the editor was instantiated from editor.tscn")

	editor.set_workspace("shading")
	_check(editor.workspace() == "material", "legacy shading maps to material")
	_check(segments.current == bar.workspace_index("material"),
		"the segment follows the legacy shading mapping")
	editor.set_workspace("animate")
	_check(editor.workspace() == "scene", "legacy animate maps to scene")
	_check(editor._timeline_expanded and editor._timeline.visible,
		"legacy animate expands the Scene timeline")
	editor.set_workspace("rig")
	_check(editor.workspace() == "scene" and editor._rig_float.visible,
		"legacy rig maps to the Scene workspace with the Rig float open")
	_check(editor._rig_float.content() == editor._rig_panel,
		"the Rig float hosts the one Rig panel")
	editor.set_workspace("render")
	_check(editor.workspace() == "scene" and editor._render_float.visible,
		"legacy render maps to the Scene workspace with the Render float open")
	_check(editor._render_float.content() == editor._render_panel,
		"the Render float hosts the one Render panel")
	editor.set_workspace("graph")
	await get_tree().process_frame
	_check(not editor._rig_float.visible and not editor._render_float.visible,
		"leaving Scene closes both floats")

	# Float geometry follows the window and never leaves the editor's safe area.
	# The previous block left the Scene timeline expanded; the float contract is
	# about the collapsed short-screen band, so reset it first.
	editor._set_timeline_expanded(false)
	await get_tree().process_frame
	editor.set_workspace("rig")
	await get_tree().process_frame
	editor.set_workspace("scene", false)
	await get_tree().process_frame
	_check(editor._rig_float.visible and _float_inside(editor, editor._rig_float),
		"the Rig float starts inside the 915 dp safe area")
	await _resize_main(main, Vector2i(360, 640))
	_check(Array(segments.items) == ["Scene", "Graph", "Mat"],
		"the 360 dp switch uses the compact labels")
	_check(editor._rig_float.visible and _float_inside(editor, editor._rig_float),
		"the Rig float stays inside the 360 dp safe area")
	_check(editor._stage_host.size.y >= 160.0,
		"the 360 dp stage keeps at least 160 dp with a float open")
	await _resize_main(main, Vector2i(915, 412))
	_check(_float_inside(editor, editor._rig_float),
		"the Rig float survives a resize back inside the safe area")
	_check(editor._stage_host.size.y >= 160.0,
		"the 915 dp stage keeps at least 160 dp with a float open")
	editor.close_rig_float()
	editor.set_workspace("scene")
	await get_tree().process_frame

	# Project menu order and rows at a width that keeps Undo/Redo on the bar.
	bar.action_button("menu").pressed.emit()
	await get_tree().process_frame
	var project = editor._project_menu
	var expected := ["physics", "rig", "render_preview", "grid", "frame", "joystick", "media",
		"settings", "import", "graphics", "interface", "performance",
		"instrumentation", "reset_layout", "shortcuts", "about", "close"]
	_check(project.row_count() == expected.size(), "the project menu has all expected rows")
	for id in expected:
		_check(project.row_button(id) != null, "project menu row %s exists" % id)
	_check(not project.row_button("instrumentation").visible,
		"the instrumentation strip row is hidden in touch layouts")
	_check(project.row_button("settings").custom_minimum_size.y >= 43.5,
		"the project menu keeps 44 dp rows")
	_check(project._panel.size.x <= 320.0, "the project menu keeps a 320 dp cap")
	_check(project.row_button("undo") == null and project.row_button("redo") == null,
		"the wide project menu does not duplicate the bar history")
	project.close()


## Regressions for the Task 4 review: a collapsed float must survive a fresh
## shell, docking must not leave the overlay pointing at a hidden right column,
## the authored More host must paint its icon, and opening a float must close an
## open menu so the menu never draws beneath it.
func _test_task4_regressions() -> void:
	Prefs.clear_value("ui.rig_float.expanded")
	Prefs.clear_value("ui.render_float.expanded")
	Prefs.clear_value("ui.scene.outliner_expanded")
	Prefs.clear_value("editor.collapsed_sections")
	var main = await _boot_main(915, 412)
	var editor = main._editor

	# 1. Collapsed state persists through a fresh float instance.
	editor.set_workspace("rig")
	await get_tree().process_frame
	editor._rig_float.set_expanded(false)
	_check(not editor._rig_float.expanded(), "Rig collapses on demand")
	_check(Prefs.get_value("ui.rig_float.expanded", true) == false,
		"the collapsed Rig state is persisted")
	editor.set_workspace("render")
	await get_tree().process_frame
	editor._render_float.set_expanded(false)
	_check(Prefs.get_value("ui.render_float.expanded", true) == false,
		"the collapsed Render state is persisted")

	# 1b. A collapsed Scene panel persists under its canonical key and is
	# restored when the next Scene session builds its authored wrappers.
	editor.set_workspace("scene")
	await get_tree().process_frame
	editor._set_section_collapsed("outliner", true)
	await get_tree().process_frame
	_check(Prefs.get_value("ui.scene.outliner_expanded", true) == false,
		"the collapsed Scene tree persists under ui.scene")

	var fresh = await _boot_main(915, 412)
	var fresh_editor = fresh._editor
	_check(not fresh_editor._rig_float.expanded(),
		"a fresh Rig float restores the collapsed state")
	_check(not fresh_editor._render_float.expanded(),
		"a fresh Render float restores the collapsed state")
	_check(fresh_editor._outliner.collapsed,
		"a fresh Scene restores the collapsed Scene tree")
	_check(fresh_editor._outliner_panel.custom_minimum_size.y >= 43.5,
		"the restored collapsed wrapper keeps its 44 dp header")
	Prefs.clear_value("ui.rig_float.expanded")
	Prefs.clear_value("ui.render_float.expanded")
	Prefs.clear_value("ui.scene.outliner_expanded")
	Prefs.clear_value("editor.collapsed_sections")
	fresh_editor._set_section_collapsed("outliner", false)
	fresh_editor.set_workspace("scene")
	await get_tree().process_frame

	# 2. Docking reparents the wrappers into the right column. Shrinking back
	# must re-host the same instance in the overlay, not leave it hidden.
	fresh_editor._toggle_scene_panel("scene")
	await get_tree().process_frame
	_check(fresh_editor._workspace_panel.content() == fresh_editor._outliner_panel,
		"915 dp opens the Scene tree overlay")
	await _resize_main(fresh, Vector2i(1280, 800))
	fresh_editor.set_drawer_pinned(true)
	await get_tree().process_frame
	_check(fresh_editor._scene_workspace.right_column_docked(),
		"1280 dp docks the Scene right column when pinned")
	await _resize_main(fresh, Vector2i(915, 412))
	_check(not fresh_editor._scene_workspace.right_column_docked(),
		"915 dp releases the right column")
	fresh_editor._toggle_scene_panel("scene")
	await get_tree().process_frame
	_check(fresh_editor._workspace_panel.content() == fresh_editor._outliner_panel,
		"the Scene tree stays the overlay content after undocking")
	_check(fresh_editor._outliner_panel.get_parent() ==
		fresh_editor._workspace_panel._content_host,
		"the Scene tree is re-hosted in the overlay after undocking")
	_check(fresh_editor._outliner_panel.is_visible_in_tree(),
		"the Scene tree paints in the overlay after undocking")
	fresh_editor._toggle_scene_panel("inspector")
	await get_tree().process_frame
	_check(fresh_editor._inspector_panel.get_parent() ==
		fresh_editor._workspace_panel._content_host,
		"the Inspector is re-hosted in the overlay after undocking")

	# 3. The authored context-bar More host carries its icon and 44 dp target.
	fresh_editor.set_workspace("scene")
	await get_tree().process_frame
	var more: Button = fresh_editor._context_bar.action_button("more")
	_check(more != null and more.icon != null,
		"the authored More button paints its icon")
	_check(more != null and more.custom_minimum_size.x >= 43.5,
		"the authored More button keeps the 44 dp target")

	# 4. Opening a float closes an open menu.
	fresh_editor._open_project_menu(fresh_editor._workspace_bar.action_button("menu"))
	await get_tree().process_frame
	_check(fresh_editor._project_menu.is_open(), "the project menu opens")
	fresh_editor.open_render_float()
	await get_tree().process_frame
	_check(not fresh_editor._project_menu.is_open(),
		"opening Render closes the open menu")
	fresh_editor.close_render_float()
	await get_tree().process_frame
	fresh_editor._open_project_menu(fresh_editor._workspace_bar.action_button("menu"))
	await get_tree().process_frame
	_check(fresh_editor._project_menu.is_open(), "the project menu reopens")
	fresh_editor.open_rig_float()
	await get_tree().process_frame
	_check(not fresh_editor._project_menu.is_open(),
		"opening Rig closes the open menu")
	fresh_editor.close_rig_float()
	await get_tree().process_frame


func _test_compact_top_bar() -> void:
	var main = await _boot_main(360, 640)
	var editor = main._editor
	var bar = editor._workspace_bar
	var ids: PackedStringArray = bar.visible_action_ids()
	_check(not ids.has("undo") and not ids.has("redo"),
		"the 360 dp top bar hides Undo and Redo")
	_check(ids.has("back") and ids.has("save") and ids.has("menu"),
		"Back, Save and the project menu stay on the compact bar")
	_check(bar.get_combined_minimum_size().x <= 360.5,
		"the compact top bar fits the 360 dp budget")
	_check(Array(bar.segments().items) == ["Scene", "Graph", "Mat"],
		"the compact switch keeps three readable labels")
	for workspace_id in ["scene", "graph", "material"]:
		editor.set_workspace(workspace_id)
		await get_tree().process_frame
		_check(bar.visible and bar.get_combined_minimum_size().x <= 360.5,
			"the top bar keeps the 360 dp budget in %s" % workspace_id)
	editor.set_workspace("scene")
	await get_tree().process_frame

	bar.action_button("menu").pressed.emit()
	await get_tree().process_frame
	var project = editor._project_menu
	_check(project.row_button("undo") != null and project.row_button("redo") != null,
		"the compact project menu carries Undo and Redo")
	_check(project.row_button("undo").disabled and project.row_button("redo").disabled,
		"both history rows start disabled")
	_check(project.row_button("settings") != null and project.row_button("close") != null,
		"the history rows join the existing project rows")
	_check(project.row_button("settings").custom_minimum_size.y >= 43.5,
		"the compact project menu keeps 44 dp rows")
	_check(project._panel.size.x <= 320.0, "the compact project menu keeps its 320 dp cap")
	project.close()
	await get_tree().process_frame

	var added: String = editor.doc.add_primitive("box")
	await get_tree().process_frame
	bar.action_button("menu").pressed.emit()
	await get_tree().process_frame
	_check(not project.row_button("undo").disabled,
		"Undo enables when history exists")
	_check(project.row_button("redo").disabled,
		"Redo stays disabled at the head of history")
	project.row_button("undo").pressed.emit()
	await get_tree().process_frame
	_check(editor.doc.get_object(added).is_empty(),
		"the project-menu Undo row routes to the document")
	bar.action_button("menu").pressed.emit()
	await get_tree().process_frame
	_check(not project.row_button("redo").disabled,
		"Redo enables after an undo")
	project.row_button("redo").pressed.emit()
	await get_tree().process_frame
	_check(not editor.doc.get_object(added).is_empty(),
		"the project-menu Redo row routes to the document")

	# At exactly 600 dp the bar owns history again and the menu rows go away.
	await _resize_main(main, Vector2i(600, 960))
	editor.set_workspace("scene")
	await get_tree().process_frame
	ids = bar.visible_action_ids()
	_check(ids.has("undo") and ids.has("redo"),
		"600 dp returns Undo and Redo to the bar")
	bar.action_button("menu").pressed.emit()
	await get_tree().process_frame
	_check(project.row_button("undo") == null and project.row_button("redo") == null,
		"the 600 dp project menu drops the duplicate history rows")
	project.close()


func _test_one_row_chrome() -> void:
	print("SHELL STEP: one-row chrome")
	Prefs.clear_value("ui.scene.outliner_hidden")
	Prefs.clear_value("ui.scene.inspector_hidden")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var row = editor._workspace_bar
	_check(row.size.y <= 44.5, "the top bar is one 44 dp row")
	_check(row.size.y >= 43.5, "the merged top bar keeps the touch height")
	_check(row.has_method("tool_host"), "the top bar exposes its tool strip host")
	if not row.has_method("tool_host"):
		return
	var host: ScrollContainer = row.tool_host()
	_check(host != null, "the tool strip host exists")
	_check(editor._context_bar.get_parent() == host,
		"the context bar lives inside the top bar")
	_check(not editor._context_bar.visible,
		"Scene hides the legacy 21-item scrolling ContextBar")
	_check(row.has_method("divider"), "the top bar exposes its divider")
	var divider: Control = row.divider() if row.has_method("divider") else null
	_check(divider != null and not divider.visible,
		"Scene omits the unused ContextBar divider")
	_check(row.has_method("workspace_switch_width"),
		"the top bar exposes its switch width")
	if row.has_method("workspace_switch_width"):
		_check(row.workspace_switch_width() <= 260.0,
			"the workspace selector stays narrow")
	var rail: Control = editor.call("tool_rail")
	_check(rail != null and rail.visible, "Scene mounts the left floating ToolRail")
	for tid in ["select", "move", "rotate", "scale", "snap"]:
		var btn: Button = rail.call("action_button", tid)
		_check(btn != null and btn.tooltip_text != "",
			"ToolRail tool %s keeps an accessible name" % tid)
	_check(row.call("scene_button", "add") != null and row.call("scene_button", "add").text.is_empty(),
		"the top-bar Add button is icon-only")
	_check(row.call("scene_button", "add").tooltip_text != "",
		"the icon-only Add button keeps an accessible name")

	# Removing the second 44 dp band gives the body that height back. The
	# pre-merge shell left 322 dp at 915x412; one row must leave at least 366.
	print("SHELL INFO: 915x412 workspace body height ", editor._workspace_host.size.y,
		" (pre-merge baseline 322.0)")
	var expected_body: float = editor.size.y - row.size.y - float(Kit.GUTTER)
	_check(absf(editor._workspace_host.size.y - expected_body) <= 1.0,
		"the body starts directly below the single top row")
	_check(editor._workspace_host.size.y >= 366.0,
		"the merged top row returns one 44 dp band to the viewport")

	# On a 360 dp phone the top bar stays compact with zero overflow while Graph
	# still scrolls its ContextBar without collapsing into More.
	await _resize_main(main, Vector2i(360, 640))
	_check(Array(row.segments().items) == ["Scene", "Graph", "Mat"],
		"the 360 dp switch is Scene/Graph/Mat")
	_check(row.get_combined_minimum_size().x <= 360.5,
		"the 360 dp Scene top bar never overflows")
	_check(editor._scene_workspace.call("narrow_button", "add").is_visible_in_tree(),
		"the 360 dp stage corner pill shows Add")
	_check(editor._scene_workspace.call("narrow_button", "panel").is_visible_in_tree(),
		"the 360 dp stage corner pill shows Panel")
	editor.set_workspace("graph")
	await get_tree().process_frame
	_check(host != null and editor._context_bar.size.x > host.size.x,
		"the 360 dp Graph tool strip scrolls horizontally")
	_check(host != null and host.get_h_scroll_bar().max_value > host.size.x,
		"the 360 dp Graph tool strip has a positive scroll width")
	_check(not editor._context_bar.overflow_visible(),
		"the Graph strip scrolls instead of collapsing into More")
	_check(not editor._context_bar.visible_action_ids().has("more"),
		"the merged strip never surfaces the More action")
	editor.set_workspace("scene")
	await get_tree().process_frame
	Prefs.clear_value("ui.scene.outliner_hidden")
	Prefs.clear_value("ui.scene.inspector_hidden")


## The Scene right column is real estate: hiding both panels releases the 240 dp
## dock and the stage takes it back.
func _test_right_column_hide() -> void:
	print("SHELL STEP: right column hide")
	Prefs.clear_value("ui.scene.outliner_hidden")
	Prefs.clear_value("ui.scene.inspector_hidden")
	var main = await _boot_main(1280, 800)
	var editor = main._editor
	editor.set_workspace("scene")
	await get_tree().process_frame
	await get_tree().process_frame
	var scene = editor._scene_workspace
	_check(scene.has_method("set_panel_hidden") and scene.has_method("panel_hidden")
		and scene.has_method("right_column_visible"),
		"the Scene workspace exposes the full-hide contract")
	if not scene.has_method("set_panel_hidden"):
		return
	_check(not scene.right_column_visible(), "the docked column starts hidden on boot")
	editor.set_drawer_pinned(true)
	await get_tree().process_frame
	_check(scene.right_column_visible(), "pinning enables the docked column")
	var before: float = editor._stage_host.size.x
	_check(before >= 480.0, "the docked stage starts with its real width")
	scene.set_panel_hidden("outliner", true)
	await get_tree().process_frame
	_check(scene.panel_hidden("outliner"), "hiding the outliner records the state")
	_check(scene.right_column_visible(), "one visible panel keeps the dock")
	_check(absf(editor._stage_host.size.x - before) <= 1.0,
		"one hidden panel does not widen the stage")
	scene.set_panel_hidden("inspector", true)
	await get_tree().process_frame
	_check(not scene.right_column_visible(),
		"hiding both Scene panels releases the dock")
	_check(editor._stage_host.size.x > before,
		"the viewport reclaims the dock width")
	_check(not editor._workspace_bar.call("scene_button", "scene_tree").button_pressed,
		"the top bar reflects the hidden outliner")
	_check(not editor._workspace_bar.call("scene_button", "inspector").button_pressed,
		"the top bar reflects the hidden inspector")
	_check(Prefs.get_value("ui.scene.outliner_hidden", false) == true
		and Prefs.get_value("ui.scene.inspector_hidden", false) == true,
		"the hidden panels persist their state")
	scene.set_panel_hidden("outliner", false)
	await get_tree().process_frame
	_check(scene.right_column_visible(), "restoring one panel returns the dock")
	_check(absf(editor._stage_host.size.x - before) <= 1.0,
		"the restored dock takes the width back")
	scene.set_panel_hidden("inspector", false)
	await get_tree().process_frame
	_check(editor._workspace_bar.call("scene_button", "scene_tree").button_pressed,
		"the restored outliner reads as active in the top bar")
	editor.set_drawer_pinned(false)
	Prefs.clear_value("ui.scene.outliner_hidden")
	Prefs.clear_value("ui.scene.inspector_hidden")


func _is_filled(button: Button) -> bool:
	if button == null:
		return false
	var style := button.get_theme_stylebox("normal")
	return style is StyleBoxFlat and \
		(style as StyleBoxFlat).bg_color.is_equal_approx(Kit.SURFACE_ACTIVE)


func _test_context_bar_overflow_and_icons() -> void:
	var main = await _boot_main(360, 640)
	var editor = main._editor
	var bar = editor._context_bar
	var rail: Control = editor.call("tool_rail")
	var strip: Control = editor.call("contextual_strip")
	_check(bar.size.y >= 43.5 and bar.size.y <= 44.5, "touch context row is 44 dp")

	editor.set_workspace("scene")
	await get_tree().process_frame
	var transforms := ["select", "move", "rotate", "scale"]
	for id in transforms + ["snap"]:
		var button: Button = rail.call("action_button", id)
		_check(button != null and rail.call("visible_action_ids").has(id),
			"scene 360 dp keeps %s on the left ToolRail" % id)
		if button != null:
			_check(button.custom_minimum_size.x >= 43.5 and button.custom_minimum_size.y >= 43.5,
				"ToolRail %s keeps the 44 dp target" % id)
			_check(button.get_theme_constant("icon_max_width") == 18,
				"ToolRail %s uses an 18 px glyph" % id)
			if id in transforms:
				_check(button.get_meta("action_icon", "") == "tool-" + id,
					"ToolRail %s uses the tool icon" % id)
			_check(button.toggle_mode, "ToolRail %s is a toggle" % id)

	editor.set_workspace("rig")
	await get_tree().process_frame
	for id in ["pose", "edit", "rig_rotate", "rig_move"]:
		_check(strip.call("visible_action_ids").has(id), "rig 360 dp keeps %s in ContextualStrip" % id)
	editor.close_rig_float()
	await get_tree().process_frame

	editor.set_workspace("render")
	await get_tree().process_frame
	_check(editor._render_float.visible, "render opens the Render float")
	_check(editor._render_float.call("header_action", "render_preview") != null,
		"render float header exposes live render preview")
	editor.close_render_float()
	await get_tree().process_frame

	# Material has no viewport, so it omits viewport-only tools and leads with Assign.
	editor.set_workspace("material")
	await get_tree().process_frame
	var order: PackedStringArray = bar.visible_action_ids()
	_check(order.size() > 0 and order[0] == "assign",
		"Material puts Assign first")
	for viewport_tool in ["select", "move", "rotate", "scale", "light_add", "frame", "grid", "view", "camera_view"]:
		_check(not order.has(viewport_tool),
			"Material omits viewport-only tool %s" % viewport_tool)

	# The current tool survives a workspace switch and shows the active fill.
	editor.set_workspace("scene")
	await get_tree().process_frame
	rail.call("action_button", "move").pressed.emit()
	await get_tree().process_frame
	_check(editor._tool == "move", "Move becomes the current tool")
	_check(_is_filled(rail.call("action_button", "move")), "the active tool uses the fill")
	editor.set_workspace("material")
	await get_tree().process_frame
	_check(editor._tool == "move", "the current tool survives switching to Material")
	editor.set_workspace("scene")
	await get_tree().process_frame
	_check(rail.call("action_button", "move").button_pressed,
		"returning to Scene restores the active tool without a reset")

	# No editable selection disables the four tools with a real reason.
	editor.doc.set_selection("")
	await get_tree().process_frame
	for id in transforms:
		var button: Button = rail.call("action_button", id)
		_check(button.disabled, "%s disables with no selection" % id)
		_check(button.tooltip_text == "Select an object to transform.",
			"%s states the real disabled reason" % id)
	var added: String = editor.doc.add_primitive("box")
	await get_tree().process_frame
	_check(added != "", "a real object exists for the enabled-tool check")
	for id in transforms:
		_check(not rail.call("action_button", id).disabled,
			"%s enables with an editable selection" % id)

	# Material keeps only Assign in the 96 x 44 text form; New and Materials panel
	# are 44 x 44 icon actions.
	editor.set_workspace("material")
	await get_tree().process_frame
	var assign_action: Button = bar.action_button("assign")
	_check(assign_action != null and assign_action.get_meta("is_text", false),
		"Material Assign keeps the text form")
	_check(assign_action != null and assign_action.custom_minimum_size.x >= 96.0,
		"Material Assign keeps the 96 dp width")
	var new_action: Button = bar.action_button("material_new")
	_check(new_action != null and not new_action.get_meta("is_text", true),
		"Material New is an icon action")
	_check(new_action != null and new_action.custom_minimum_size.x <= 44.5,
		"Material New is a 44 dp icon action")
	_check(new_action != null and new_action.get_meta("action_icon", "") == "plus",
		"Material New uses the plus glyph")
	_check(new_action != null and new_action.icon != null,
		"Material New renders the plus glyph")
	_check(new_action != null and new_action.get_theme_constant("icon_max_width") == 18,
		"Material New keeps the 18 px glyph")

	# Assign is enabled only when an object and a material are both selected.
	var sheet = editor._shading_panel.material_sheet()
	sheet.open()
	editor.set_workspace("scene")
	await get_tree().process_frame
	editor.set_workspace("material")
	await get_tree().process_frame
	_check(bar.action_button("assign").disabled,
		"Material Assign disables with no material selected")
	_check(bar.action_button("assign").tooltip_text == "Select a material to assign.",
		"Material Assign states the exact material reason")
	var material_id := ""
	if editor.doc.material_system.material_ids().is_empty():
		material_id = editor._shading_panel.new_material()
	else:
		material_id = str(editor.doc.material_system.material_ids()[0])
	sheet.select_material(material_id)
	await get_tree().process_frame
	_check(not bar.action_button("assign").disabled,
		"Material Assign enables once a material is selected")
	var assign_target: String = editor.doc.selected_id
	bar.action_button("assign").pressed.emit()
	await get_tree().process_frame
	_check(editor.doc.material_system.resolve_assignment(assign_target, "", -1) == material_id,
		"Assign writes the selected material to the selected object")

	# Light menu still creates and selects a real omni light and closes cleanly.
	editor.set_workspace("scene")
	await get_tree().process_frame
	editor._open_light_menu(editor._workspace_bar.action_button("menu"))
	await get_tree().process_frame
	_check(editor._light_menu.is_open(), "Scene light menu opens cleanly")
	var omni_row: Button = editor._light_menu.row_button("omni")
	_check(omni_row != null, "the light menu offers the omni row")
	if omni_row != null:
		omni_row.pressed.emit()
		await get_tree().process_frame
	_check(not editor._light_menu.is_open(), "choosing a light closes the menu")
	var light_object: Dictionary = editor.doc.get_object(editor.doc.selected_id)
	_check(str(light_object.get("kind", "")) == "light" and
		str(light_object.get("light_type", "")) == "omni",
		"choosing Omni selects a real omni light")
	_check(strip.call("visible_action_ids").has("light_props"),
		"selecting a light switches ContextualStrip to light actions")
	await get_tree().process_frame
	var add_btn: Button = editor._workspace_bar.call("scene_button", "add")
	_check(add_btn != null and add_btn.text.is_empty(),
		"Scene Add is an icon action like the rest")
	_check(add_btn != null and add_btn.tooltip_text != "",
		"Scene Add keeps an accessible name")

	# Rig keeps its Pose/Edit and Rotate/Move pair in ContextualStrip.
	editor.set_workspace("rig")
	await get_tree().process_frame
	_check(strip.call("action_button", "rig_rotate") != null and strip.call("action_button", "rig_move") != null,
		"Rig keeps Rotate and Move")
	_check(strip.call("action_button", "pose") != null and strip.call("action_button", "edit") != null,
		"Rig keeps Pose and Edit")
	_check(strip.call("action_button", "scale") == null and strip.call("action_button", "select") == null,
		"Rig ContextualStrip has no duplicate generic transform group")

	# Icon deviations outside the shell action row: Media is video reference,
	# and every key action uses diamond-plus.
	_check(SettingsPanelScript.ICONS["media"] == "video",
		"Media settings uses the video reference icon")
	_check(FileAccess.file_exists("res://assets/icons/video.svg"),
		"the video reference icon exists")
	var key_pose: Button = editor._rig_panel.find_child("KeyPoseButton", true, false)
	_check(key_pose != null and key_pose.icon == Kit.icon_texture("diamond-plus"),
		"Key pose uses diamond-plus like every key action")

	editor.close_rig_float()
	editor.close_render_float()
	editor.set_workspace("scene")
	await get_tree().process_frame

	# Icon contract: no two visible action ids share an icon in one workspace,
	# and every referenced icon file exists.
	for workspace_id in editor.WORKSPACES:
		editor.set_workspace(workspace_id)
		await get_tree().process_frame
		var icons := {}
		for id in editor._visible_shell_action_ids():
			var icon_name: String = editor._shell_action_icon(id)
			if icon_name == "":
				# Text-only actions (Pose, Edit, Dope, Graph) carry no glyph.
				continue
			_check(FileAccess.file_exists("res://assets/icons/%s.svg" % icon_name),
				"%s/%s icon file exists" % [workspace_id, icon_name])
			_check(not icons.has(icon_name),
				"%s: %s and %s do not share the %s icon" %
				[workspace_id, icons.get(icon_name, ""), id, icon_name])
			icons[icon_name] = id


func _test_transport() -> void:
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var bar = editor._transport_bar
	_check(bar.size.y >= 43.5 and bar.size.y <= 44.5, "touch transport is 44 dp")
	var animate_button: Button = bar.animate_button()
	_check(animate_button != null and animate_button.custom_minimum_size.x <= 44.5,
		"the Animate control is a compact 44 dp action")
	_check(animate_button != null and animate_button.text.is_empty(),
		"the Animate control carries no Timeline text")
	_check(animate_button != null and animate_button.tooltip_text ==
			"Expand the Scene timeline",
		"the Animate control states the exact expand action")
	_check(animate_button != null and
			animate_button.get_theme_icon("icon") != null,
		"the Animate control renders its chevron icon")
	var assign_button: Button = bar.assign_button()
	_check(assign_button != null and assign_button.custom_minimum_size.y >= 43.5,
		"the Scene transport owns a 44 dp Assign graph control")
	_check(assign_button != null and assign_button.get_parent() == bar.play_button().get_parent(),
		"Assign graph sits in the transport row")
	bar.set_assign_enabled(false, "Select a segment first")
	_check(assign_button != null and assign_button.disabled
			and assign_button.tooltip_text == "Select a segment first",
		"the assign control states the exact no-segment reason")
	bar.set_assign_enabled(true)
	_check(assign_button != null and not assign_button.disabled,
		"the assign control enables for a real target")

	var doc = editor.doc
	_check(not doc.is_playing, "playback starts paused")
	bar.play_button().pressed.emit()
	await get_tree().process_frame
	_check(doc.is_playing, "play drives document playback")
	bar.play_button().pressed.emit()
	await get_tree().process_frame
	_check(not doc.is_playing, "the same control pauses")

	doc.seek(1.0)
	bar.skip_start_requested.emit()
	await get_tree().process_frame
	_check(absf(doc.current_time) < 0.001, "skip to start returns to 0")

	# Add key inserts a real transform key set at the playhead.
	doc.seek(0.5)
	var before: int = doc.get_channel_keys(doc.selected_id, "position").size()
	bar.add_key_button().pressed.emit()
	await get_tree().process_frame
	_check(doc.get_channel_keys(doc.selected_id, "position").size() == before + 1,
		"add key inserts a real position key")

	doc.set_selection("")
	editor._sync_transport_state()
	_check(bar.add_key_button().disabled, "add key disables with no selection")
	_check(bar.add_key_button().tooltip_text == "Select an object to add a key.",
		"the disabled key control states the real reason")

	bar.animate_button().pressed.emit()
	await get_tree().process_frame
	_check(editor.workspace() == "scene", "the timeline action stays in the Scene workspace")
	_check(editor._timeline_expanded and editor._timeline_panel.visible,
		"the timeline action expands the Scene timeline")
	_check(not bar.visible,
		"the expanded Scene gives the band to its own transport row")
	var timeline_transport: Control = editor._timeline.transport_panel()
	_check(timeline_transport != null and timeline_transport.is_visible_in_tree(),
		"the expanded Scene keeps exactly one transport row")

	# Time entry sheet: tap the timeline timecode, enter a frame, seek.
	var time_button: Button = editor._timeline.time_button()
	_check(time_button != null, "the Scene transport owns the timecode")
	time_button.pressed.emit()
	await get_tree().process_frame
	_check(editor._overlay.has_modal(), "tapping the timecode opens the entry sheet")
	editor._time_frame_field.text = "12"
	editor._time_frame_field.text_submitted.emit("12")
	editor._apply_time_entry()
	await get_tree().process_frame
	_check(absf(doc.current_time - 12.0 / float(doc.fps)) < 0.01,
		"the frame field seeks to frame 12")


func _test_shell_anatomy_and_panels() -> void:
	var main = await _boot_main(915, 412)
	var editor = main._editor

	editor.set_workspace("scene")
	await get_tree().process_frame
	_check(editor._workspace_bar.size.y >= 43.5, "scene: 44 dp top bar")
	_check(editor._context_bar.size.y >= 43.5, "scene: 44 dp context row")
	_check(editor._transport_bar.visible, "scene: transport visible")
	_check(editor._stage_host.size.x >= 480.0, "scene: stage keeps the centre")
	_check(editor._workspace_panel.mode() == editor._workspace_panel.Mode.HIDDEN,
		"scene: no reserved panel")
	_check(not editor._timeline.get_parent() == editor._stage_host,
		"scene: the timeline is not a stage child")
	_check(editor._scene_workspace != null, "scene: the Scene workspace is mounted")
	_check(editor._timeline_panel.get_parent() == editor._scene_workspace,
		"scene: the timeline band is mounted in the Scene workspace")
	_check(editor._timeline.get_parent() ==
		editor._scene_workspace.timeline_mount(),
		"scene: the Timeline lives in the timeline mount")
	_check(editor._scene_workspace.timeline() == editor._timeline,
		"scene: the Scene workspace exposes the one Timeline")
	_check(not editor._timeline_expanded and not editor._timeline.visible,
		"scene: the timeline starts collapsed at 915x412")
	_check(editor._timeline_panel.visible and
		editor._timeline_panel.size.y >= 43.5 and
		editor._timeline_panel.size.y <= 44.5,
		"scene: the collapsed band keeps its 44 dp transport row")
	_check(not editor._scene_workspace.timeline_mount().visible,
		"scene: the collapsed band hides the sheet body")

	# Scene tree/inspector overlays close each other and never resize the stage.
	var stage_width: float = editor._stage_host.size.x
	editor._toggle_scene_panel("scene")
	await get_tree().process_frame
	_check(editor._workspace_panel.mode() == editor._workspace_panel.Mode.OVERLAY,
		"scene tree opens as an overlay")
	_check(editor._workspace_panel.content() == editor._outliner_panel,
		"the overlay hosts the one outliner wrapper")
	_check(absf(editor._stage_host.size.x - stage_width) < 0.5,
		"opening an overlay does not resize the stage")
	editor._toggle_scene_panel("inspector")
	await get_tree().process_frame
	_check(editor._workspace_panel.content() == editor._inspector_panel,
		"opening the inspector closes the scene tree")
	editor._toggle_scene_panel("inspector")
	await get_tree().process_frame
	_check(editor._workspace_panel.mode() == editor._workspace_panel.Mode.HIDDEN,
		"tapping the same action closes the panel")

	# At 1024 dp and above the wrappers start unpinned (0 dp), and dock when pinned.
	await _resize_main(main, Vector2i(1280, 800))
	editor.set_workspace("scene")
	await get_tree().process_frame
	_check(not editor._scene_workspace.right_column().visible,
		"1280 dp starts unpinned for maximum viewport")
	editor.set_drawer_pinned(true)
	await get_tree().process_frame
	_check(editor._scene_workspace.right_column().visible,
		"1280 dp shows the Scene right column when pinned")
	_check(absf(editor._scene_workspace.right_column().size.x - 240.0) <= 1.0,
		"the docked right column reserves 240 dp")
	_check(editor._outliner_panel.get_parent() == editor._scene_workspace.right_column(),
		"the outliner wrapper docks in the right column")
	_check(editor._inspector_panel.get_parent() == editor._scene_workspace.right_column(),
		"the inspector wrapper docks in the right column")
	_check(editor._stage_host.size.x >= 480.0,
		"the docked column leaves the stage at least 480 dp")
	_check(editor._workspace_panel.mode() == editor._workspace_panel.Mode.HIDDEN,
		"the overlay host stays hidden while the right column is docked")
	editor.set_drawer_pinned(false)
	await _resize_main(main, Vector2i(915, 412))
	_check(not editor._scene_workspace.right_column().visible,
		"below 1024 dp the right column yields to the overlay")

	# Floating drawer on 600 dp keeps orbit pass-through (no scrim); <600 dp uses scrim.
	await _resize_main(main, Vector2i(600, 960))
	editor._toggle_scene_panel("scene")
	await get_tree().process_frame
	_check(editor._workspace_panel.mode() == editor._workspace_panel.Mode.OVERLAY,
		"600 dp turns the scene panel into an overlay")
	_check(not editor._workspace_panel.scrim().visible,
		"600 dp drawer omits the scrim so viewport orbit keeps working")
	_check(editor._workspace_panel.panel_rect().size.x <= 400.0,
		"the overlay respects the 400 dp cap")
	_check(editor._workspace_panel.close_button().visible and
		editor._workspace_panel.close_button().size.x >= 43.5,
		"the overlay close button is a 44 dp target")
	editor._workspace_panel.close_button().pressed.emit()
	await get_tree().process_frame
	_check(editor._workspace_panel.mode() == editor._workspace_panel.Mode.HIDDEN,
		"the close button closes the overlay")
	await _resize_main(main, Vector2i(412, 915))
	editor._toggle_scene_panel("scene")
	await get_tree().process_frame
	_check(editor._workspace_panel.scrim().visible, "narrow <600 dp overlay shows a scrim")
	editor._workspace_panel.close_button().pressed.emit()
	await get_tree().process_frame

	# Material mounts the one Shading panel.
	await _resize_main(main, Vector2i(915, 412))
	editor.set_workspace("material")
	await get_tree().process_frame
	_check(editor.workspace() == "material", "material: the Material workspace is active")
	_check(editor._shading_panel.get_parent() != null and
		editor._material_workspace.is_ancestor_of(editor._shading_panel),
		"material: the embedded Shading panel is mounted in Material")
	_check(not editor._scene_workspace.visible,
		"material: the Scene workspace yields the frame")

	# Rig and Render are floats, not reserved panel modes.
	editor.set_workspace("rig")
	await get_tree().process_frame
	_check(editor.workspace() == "scene" and editor._rig_float.visible,
		"rig: the Rig float owns the panel")
	_check(editor._rig_float.content() == editor._rig_panel,
		"rig: the float hosts the one Rig panel")
	_check(not editor._render_float.visible, "rig: the Render float stays closed")
	editor.set_workspace("render")
	await get_tree().process_frame
	_check(editor._render_float.visible and editor._render_float.content() == editor._render_panel,
		"render: the Render float hosts the one Render panel")
	_check(not editor._rig_float.visible, "render: opening Render closes Rig")
	editor.close_render_float()
	await get_tree().process_frame

	# Legacy animate is the Scene timeline band, expanded for this session.
	editor.set_workspace("animate")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(editor.workspace() == "scene", "timeline: legacy Animate is the Scene workspace")
	_check(editor._timeline_expanded, "timeline: the band is expanded")
	_check(editor._timeline_panel.visible, "timeline: the band is visible")
	_check(editor._timeline_panel.get_parent() == editor._scene_workspace,
		"timeline: the band is in the Scene workspace")
	_check(editor._scene_workspace.timeline_mount().get_index() >= 0
		and editor._scene_workspace.is_ancestor_of(editor._timeline),
		"timeline: the band sits at the bottom of the Scene surface")
	_check(editor._scene_workspace.timeline() == editor._timeline,
		"timeline: the mounted Timeline is the existing component")
	_check(editor._stage_host.is_visible_in_tree() and
		editor._timeline_panel.get_global_rect().end.y <= editor.size.y + 0.5,
		"timeline: the band stays inside the Scene surface")
	_check(not editor._transport_bar.visible,
		"timeline: the expanded band does not stack a second transport row")
	_check(editor._timeline.transport_panel().is_visible_in_tree(),
		"timeline: the expanded band keeps its one transport row")
	var dead_more := false
	for node in editor._timeline.find_children("*", "BaseButton", true, false):
		var button := node as Button
		if button != null and button.text == "More" and \
				button.tooltip_text == "Show the full timeline":
			dead_more = true
	_check(not dead_more, "timeline: no dead More control remains")
	_check(not editor._timeline.has_signal("more_requested"),
		"timeline: no dead More signal remains")

	# Other workspaces hide the Scene band with the Scene workspace.
	editor.set_workspace("graph")
	await get_tree().process_frame
	_check(not editor._timeline_panel.visible, "graph: the Scene timeline band is hidden")
	_check(not editor._stage_host.is_ancestor_of(editor._timeline),
		"graph: no timeline node lives inside the stage host")
	editor.set_workspace("material")
	await get_tree().process_frame
	_check(not editor._timeline_panel.visible, "material: the Scene timeline band is hidden")


func _test_rig_workspace_no_timeline() -> void:
	print("SHELL STEP: rig workspace composition")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	editor.set_workspace("rig")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not editor._stage_host.get_children().any(
		func(child: Node) -> bool: return child is TimelineScript),
		"the timeline is not a child of the stage host")
	_check(editor.workspace() == "scene" and editor._rig_float.visible,
		"legacy Rig opens the float in Scene")
	_check(not editor._timeline.visible, "the Scene timeline stays collapsed in Rig")
	_check(editor._stage_host.size.y >= 270.0,
		"the Rig stage keeps at least 270 dp at 915x412")
	_check(editor._rig_float.badge() == "No rig",
		"the Rig float shows the real state badge")


func _test_rig_overlay_hidden_outside_workbench() -> void:
	print("SHELL STEP: rig overlay visibility")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	doc.rig_system.create_rig("Rig", Vector3.ZERO)
	editor.set_workspace("rig")
	editor._on_rig_context_action("pose")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(editor._rig_overlay.is_enabled(), "Rig mode enables the overlay")
	var cam_id: String = doc.add_camera(Vector3(2, 2, 3))
	editor._enter_camera_view(cam_id)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(editor.is_look_through(), "the smoke test enters look-through")
	_check(not editor._rig_overlay.visible
		and not editor._rig_overlay.is_visible_in_tree(),
		"look-through hides the rig overlay and its last frame")
	_check(not editor._rig_float.visible, "look-through hides the Rig float")
	_check(editor._rig_float.content() == editor._rig_panel,
		"look-through keeps the Rig float content")
	editor._exit_look_through()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(editor._rig_overlay.is_enabled() and editor._rig_overlay.visible,
		"leaving look-through restores the rig overlay")
	_check(editor._rig_float.visible, "leaving look-through restores the Rig float")


func _test_camera_view() -> void:
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var doc = editor.doc
	editor.set_workspace("scene")
	await get_tree().process_frame

	var cam_a: String = doc.add_camera(Vector3(2, 2, 3))
	var cam_b: String = doc.add_camera(Vector3(-2, 2, 3))
	doc.rename_object(cam_a, "A camera")
	doc.rename_object(cam_b, "B camera")
	await get_tree().process_frame

	editor._open_camera_menu()
	await get_tree().process_frame
	var menu = editor._camera_menu
	_check(menu.is_open(), "the camera control opens the camera menu")
	_check(menu.row_count() >= 2, "the menu lists the scene cameras")
	_check(menu.row_button(cam_a) != null and menu.row_button(cam_b) != null,
		"both cameras are rows")
	var add_camera: Button = menu.row_button("add_camera")
	_check(add_camera != null, "the camera menu has the Add camera row")
	if add_camera != null and add_camera.get_index() > 0:
		var before_add: Node = add_camera.get_parent().get_child(add_camera.get_index() - 1)
		_check(before_add is ColorRect,
			"a separator divides the camera rows from Add camera")

	var exits: Array = []
	editor._view.look_through_exited.connect(func() -> void: exits.append(true))
	menu.row_button(cam_a).pressed.emit()
	await get_tree().process_frame
	_check(editor.is_look_through(), "selecting a camera enters look-through")
	_check(editor._view.look_through_camera_id() == cam_a, "the view holds camera A")
	_check(not editor._context_bar.visible and not editor._transport_bar.visible,
		"look-through hides context and transport")
	_check(editor._workspace_bar.action_button("undo").visible == false,
		"look-through hides undo")
	_check(editor._workspace_bar.workspace_chip().text == "Camera: A camera",
		"the bar names the active camera")

	var saved_before: Dictionary = editor._view._look_saved.duplicate(true)
	editor._enter_camera_view(cam_b)
	await get_tree().process_frame
	_check(editor._view.look_through_camera_id() == cam_b, "switching updates the camera")
	_check(exits.is_empty(), "switching does not emit look_through_exited")
	_check(editor._view._look_saved == saved_before, "switching preserves the saved editor state")
	_check(editor._workspace_bar.workspace_chip().text == "Camera: B camera",
		"the bar follows the camera switch")

	editor._workspace_bar.action_button("exit_camera").pressed.emit()
	await get_tree().process_frame
	_check(not editor.is_look_through(), "the top-bar X exits camera view")
	_check(exits.size() == 1, "exit emits look_through_exited once")
	_check(not editor._workspace_bar.workspace_chip().visible,
		"the camera chip hides outside look-through")

	# Deletion guard.
	editor._enter_camera_view(cam_b)
	doc.set_selection(cam_b)
	doc.delete_selected()
	await get_tree().process_frame
	_check(not editor.is_look_through(), "deleting the active camera exits look-through")
	_check(editor._overlay.toast_text() == "Camera removed — returned to the editor view.",
		"deletion shows the exact toast")

	# Hidden camera row is disabled with the reason.
	var cam_hidden: String = doc.add_camera(Vector3(0, 2, 4))
	doc.set_object_visible(cam_hidden, false)
	editor._open_camera_menu()
	await get_tree().process_frame
	var hidden_row: Button = editor._camera_menu.row_button(cam_hidden)
	_check(hidden_row.disabled, "a hidden camera is disabled")
	_check(hidden_row.tooltip_text == "Camera is hidden.", "the hidden reason is exact")
	editor._camera_menu.close()

	# Empty camera menu stays honest. Delete every camera, including the
	# blank template's Main Camera, so "no scene cameras" is real.
	for obj in doc.objects.duplicate():
		if str(obj.get("kind", "")) == "camera":
			doc.set_selection(str(obj.get("id", "")))
			doc.delete_selected()
	editor.set_workspace("scene")
	editor._open_camera_menu()
	await get_tree().process_frame
	_check(editor._camera_menu.row_count() == 1,
		"an empty camera menu has the Add camera row")
	_check(editor._camera_menu.empty_text() == "No scene cameras. Add one to look through it.",
		"the empty camera message is exact")
	editor._camera_menu.close()


func _test_workspace_switch_with_open_surfaces() -> void:
	var main = await _boot_main(915, 412)
	var editor = main._editor
	editor.set_workspace("rig")
	await get_tree().process_frame
	_check(editor._rig_float.visible and editor._rig_float.content() == editor._rig_panel,
		"the Rig float is live before switching workspace")
	editor.set_workspace("material")
	await get_tree().process_frame
	_check(editor.workspace() == "material" and not editor._rig_float.visible,
		"leaving Scene closes the Rig float")
	editor.set_workspace("scene")
	await get_tree().process_frame
	_check(not editor._rig_float.visible,
		"returning to Scene does not reopen the Rig float")

	# A scene overlay also yields when the workspace changes.
	editor._toggle_scene_panel("scene")
	await get_tree().process_frame
	_check(editor._workspace_panel.mode() == editor._workspace_panel.Mode.OVERLAY,
		"the scene overlay opens in Scene")
	editor.set_workspace("graph")
	await get_tree().process_frame
	_check(editor._workspace_panel.mode() == editor._workspace_panel.Mode.HIDDEN,
		"leaving Scene closes the scene overlay")

	# A modal closes before the workspace changes on Back.
	editor.set_workspace("scene")
	editor._open_add_sheet()
	await get_tree().process_frame
	_check(editor._overlay.has_modal(), "the add sheet is open")
	editor.handle_back()
	await get_tree().process_frame
	_check(not editor._overlay.has_modal() and editor.workspace() == "scene",
		"Back closes the modal before switching workspace")


func _test_back_precedence() -> void:
	var main = await _boot_main(600, 960)
	var editor = main._editor
	editor.set_workspace("scene")
	await get_tree().process_frame
	editor._toggle_scene_panel("scene")
	await get_tree().process_frame
	_check(editor._workspace_panel.mode() == editor._workspace_panel.Mode.OVERLAY,
		"600 dp uses the overlay panel")
	editor.handle_back()
	await get_tree().process_frame
	_check(editor._workspace_panel.mode() == editor._workspace_panel.Mode.HIDDEN and
		editor.workspace() == "scene", "Back closes the panel before the workspace")
	editor.set_workspace("material")
	await get_tree().process_frame
	editor.handle_back()
	await get_tree().process_frame
	_check(editor.workspace() == "scene", "Back returns to Scene from another workspace")


func _test_desktop_shell() -> void:
	var main = await _boot_main(1280, 800)
	var editor = main._editor
	editor.set_layout_mode("desktop")
	await get_tree().process_frame
	_check(editor._workspace_bar.size.y >= 43.5 and editor._workspace_bar.size.y <= 44.5,
		"desktop top bar is 44 dp")
	_check(editor._context_bar.size.y >= 43.5 and editor._context_bar.size.y <= 44.5,
		"desktop merged context strip is 44 dp")
	_check(editor._transport_bar.size.y >= 31.5 and editor._transport_bar.size.y <= 32.5,
		"desktop transport is 32 dp")
	_check(not editor._instrumentation.visible, "desktop strip is off by default")
	_check(absf(editor._workspace_bar.segments().custom_minimum_size.y - 28.0) < 0.5,
		"desktop workspace switch is 28 dp")
	editor._workspace_bar.action_button("menu").pressed.emit()
	await get_tree().process_frame
	_check(editor._project_menu.row_button("instrumentation") != null,
		"desktop exposes the instrumentation row")
	editor._project_menu.close()


## The Android diagnostics bridge is staged with the other Java helpers and
## Diag is the first autoload, so it records while the others load.
func _test_diagnostics_wiring() -> void:
	var java := FileAccess.get_file_as_string("res://android/app/java/studio/prodot/media/ProdotDiagnostics.java")
	_check(java.contains("public static String exitReasons(String saveDir, int maxCount)"), "the diagnostics bridge reads exit reasons")
	_check(java.contains("getTraceInputStream") and java.contains("decodeTombstone"), "the diagnostics bridge saves and decodes tombstones")
	_check(java.contains("public static boolean dumpLogcatAsync(final String outPath, final int maxBytes, final String doneMarker)"), "the diagnostics bridge dumps logcat off the main thread")
	_check(java.contains("public static String deviceInfo()") and java.contains("public static String quickState()"), "the diagnostics bridge reports device state")
	var project := FileAccess.get_file_as_string("res://project.godot")
	var autoload := project.find("[autoload]")
	_check(autoload >= 0 and project.find("Diag=\"*res://src/core/diag.gd\"", autoload) == project.find("\n", autoload + 11) + 1, "Diag is the first autoload")
	_check(project.contains("file_logging/enable_file_logging=true"), "engine file logging is enabled on every platform")
	var main := FileAccess.get_file_as_string("res://src/app/main.gd")
	_check(main.find("Diag.mark_clean_exit(\"quit\")") >= 0 and main.find("Diag.mark_clean_exit(\"quit\")") < main.find("get_tree().quit()", main.find("func _quit_app")), "quitting marks a clean exit before the tree quits")


func _test_version_strings() -> void:
	_check(SettingsPanelScript.APP_VERSION == "0.4.2", "settings reports 0.4.2")
	var manifest := FileAccess.get_file_as_string("res://android/app/AndroidManifest.xml")
	_check(manifest.contains('android:versionCode="21"'), "manifest versionCode is 21")
	_check(manifest.contains('android:versionName="0.4.2"'), "manifest versionName is 0.4.2")
	var repo_root := ProjectSettings.globalize_path("res://").simplify_path().get_base_dir()
	var workflow := FileAccess.get_file_as_string(
		repo_root.path_join(".github/workflows/build.yml"))
	_check(workflow.contains("-Pexport_version_code=21"), "CI exports versionCode 21")
	_check(workflow.contains("-Pexport_version_name=0.4.2"), "CI exports versionName 0.4.2")
	_check(workflow.contains("Prodot-Studio-0.4.2-arm64-debug"), "CI artifact uses 0.4.2")
	var patch_step := workflow.find("scripts/apply-godot-patches.sh")
	_check(patch_step > 0 and patch_step < workflow.find("Build debug APK"),
		"CI applies the Prodot engine patches before compiling the Android template")
	var voxel_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0001-voxelgi-uint-buffer-without-linear-sampler.patch"))
	_check(voxel_patch.contains("servers/rendering/renderer_rd/environment/gi.cpp")
			and voxel_patch.contains("+\tbool without_sampler = true;"),
		"the VoxelGI uint-buffer sampler fix ships as an engine patch")
	var ssao_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0002-ssao-interleave-r8-storage-format.patch"))
	_check(ssao_patch.contains("servers/rendering/renderer_rd/shaders/effects/ssao_interleave.glsl")
			and ssao_patch.contains("+layout(r8, set = 0, binding = 0) uniform restrict writeonly image2D dest_image;"),
		"the SSAO interleave storage-format fix ships as an engine patch")
	var robust_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0003-android-vulkan-robust-buffer-access.patch"))
	_check(robust_patch.contains("drivers/vulkan/rendering_device_driver_vulkan.cpp")
			and robust_patch.contains("+#ifdef ANDROID_ENABLED")
			and robust_patch.contains("+\tVK_DEVICEFEATURE_ENABLE_IF(robustBufferAccess);"),
		"Android builds enable Vulkan robustBufferAccess through an engine patch")
	var crumbs_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0004-forward-plus-gpu-breadcrumbs.patch"))
	_check(crumbs_patch.contains("forward_clustered/render_forward_clustered.cpp")
			and crumbs_patch.contains("RDD::BreadcrumbMarker::OPAQUE_PASS"),
		"Forward+ geometry passes carry GPU breadcrumbs through an engine patch")
	var wait_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0005-forward-plus-wait-for-specialized-pipelines.patch"))
	_check(wait_patch.contains("forward_clustered/render_forward_clustered.cpp")
			and wait_patch.contains("GLOBAL_DEF_RST(\"rendering/shading/wait_for_specialized_pipelines\", false)")
			and wait_patch.contains("pipeline_key.ubershader || wait_for_specialized_pipelines"),
		"Forward+ can wait for specialized pipelines instead of keeping an ubershader frame (engine patch)")
	_check(bool(ProjectSettings.get_setting("rendering/shading/wait_for_specialized_pipelines", false)),
		"the project turns on waiting for specialized pipelines")
	var switch_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0006-no-continue-inside-switch-in-compute-shaders.patch"))
	_check(switch_patch.contains("shaders/environment/sdfgi_direct_light.glsl")
			and switch_patch.contains("+\t\tbool skip_light = false;")
			and switch_patch.contains("-\t\tswitch (lights.data[i].type) {")
			and switch_patch.contains("march_steps < 1024u"),
		"the SDFGI light pass no longer continues from inside a switch (engine patch)")
	_check(switch_patch.contains("shaders/particles.glsl")
			and switch_patch.contains("+\t\t\tbool prodot_skip = false;"),
		"the particle attractor and collider loops no longer continue from inside a switch")
	var loops_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0007-cluster-render-and-voxelgi-no-unbounded-loops.patch"))
	_check(loops_patch.contains("shaders/cluster_render.glsl")
			and loops_patch.contains("-\t\twhile (true) {")
			and loops_patch.contains("+\t\taux = atomicOr(cluster_render.data[usage_write_offset], usage_write_bit);"),
		"light clustering no longer spins in an unbounded subgroup loop (engine patch)")
	_check(loops_patch.contains("shaders/environment/voxel_gi.glsl")
			and loops_patch.contains("march_steps < 2048u"),
		"the VoxelGI light march is bounded (engine patch)")
	_check(loops_patch.contains("cluster_builder_rd.cpp")
			and loops_patch.contains("RDD::BreadcrumbMarker::DEBUG_PASS | 0xC1u"),
		"light clustering carries a GPU breadcrumb")
	var diag_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0008-gpu-crash-diagnostics-breadcrumbs.patch"))
	_check(diag_patch.contains("servers/rendering/rendering_device_graph.cpp")
			and diag_patch.contains("+\t\t\t\tdriver->command_insert_breadcrumb(r_command_buffer, compute_list_command->breadcrumb);"),
		"compute lists carry GPU breadcrumbs (engine patch)")
	_check(diag_patch.contains("debug/prodot/accurate_gpu_breadcrumbs")
			and diag_patch.contains("Prodot: sent but not reached #"),
		"accurate breadcrumbs can be turned on at run time and the log names unreached lists")
	var timing_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0009-gpu-pass-timing.patch"))
	_check(timing_patch.contains("servers/rendering/rendering_server_default.cpp")
			and timing_patch.contains("debug/prodot/gpu_pass_timing")
			and timing_patch.contains("Prodot GPU frame ")
			and timing_patch.contains("Prodot GPU 5s: "),
		"per-pass GPU timing can be turned on at run time and is written to the log (engine patch)")
	var asap_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0010-err-print-asap-keep-utf8-alive.patch"))
	_check(asap_patch.contains("core/error/error_macros.cpp")
			and asap_patch.contains("-\tconst char *err_details = p_error.utf8().get_data();")
			and asap_patch.contains("+\tconst CharString err_details_utf8 = p_error.utf8();"),
		"device-lost breadcrumb lines no longer reach the log as freed memory (engine patch)")
	var march_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0011-sdfgi-bounded-reflection-march.patch"))
	_check(march_patch.contains("shaders/environment/gi.glsl")
			and march_patch.contains("-\t\t\twhile (true) {")
			and march_patch.contains("+\t\t\twhile (march_steps < 2048u) {")
			and march_patch.contains("any(isnan(ray_pos))"),
		"the SDFGI reflection march is bounded and stops on a NaN position (engine patch)")
	_check(march_patch.contains("-\tif (normal.length() > 0.5) {")
			and march_patch.contains("+\tif (length(normal) > 0.5) {"),
		"GI skips invalid normals (length(), not the component count)")
	_check(march_patch.contains("shaders/environment/sdfgi_integrate.glsl")
			and march_patch.contains("march_steps < 1024u"),
		"the SDFGI probe ray march is bounded (engine patch)")
	var iso_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0012-forward-plus-isolation-switches.patch"))
	_check(iso_patch.contains("debug/prodot/pipeline_mode") and iso_patch.contains("#ifndef PRODOT_NO_SUBGROUPS")
			and iso_patch.contains("user://prodot_boot.cfg"),
		"the Forward+ isolation switches ship as an engine patch (pipeline mode, subgroup flag)")
	var cluster_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0013-light-cluster-bounds-and-pass-modes.patch"))
	_check(cluster_patch.contains("shaders/cluster_render.glsl") and cluster_patch.contains("shaders/cluster_store.glsl")
			and cluster_patch.contains("shaders/forward_clustered/scene_forward_clustered.glsl"),
		"the light cluster bounds checks cover the cluster pass, the store pass and the scene shader")
	_check(cluster_patch.contains("+\tif (cluster.x >= state.cluster_screen_width || cluster.y >= state.cluster_screen_height")
			and cluster_patch.contains("+\tif (z_write_offset >= uint(cluster_render.data.length())) {")
			and cluster_patch.contains("cluster_buffer.data.length()"),
		"cluster writes and reads are bounded by the grid and the buffer length")
	_check(cluster_patch.contains("\"cluster_pass\"") and cluster_patch.contains("\"no_cluster_guards\"")
			and cluster_patch.contains("framebuffer_create(attachments)"),
		"the light cluster pass mode and the bounds checks are boot switches")
	var cpu_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0014-cpu-light-cluster-build.patch"))
	_check(cpu_patch.contains("servers/rendering/renderer_rd/cluster_builder_rd.cpp")
			and cpu_patch.contains("servers/rendering/renderer_rd/cluster_builder_rd.h"),
		"patch 0014 changes the Forward+ cluster builder")
	_check(cpu_patch.contains("+void ClusterBuilderRD::_prodot_bake_cpu() {")
			and cpu_patch.contains("buffer_update(cluster_buffer, 0, sizeof(uint32_t) * words, data)")
			and cpu_patch.contains("buffer_clear(cluster_buffer, sizeof(uint32_t) * words"),
		"the CPU cluster build uploads the grid and clears sections left from the last frame")
	_check(cpu_patch.contains("prodot_cluster_boot_value(\"cluster_mode\", default_cluster_mode)")
			and cpu_patch.contains("+#ifdef ANDROID_ENABLED\n+\tconst int default_cluster_mode = PRODOT_CLUSTER_CPU;"),
		"cluster_mode is read from the boot file and defaults to the CPU build on Android")
	_check(cpu_patch.contains("+\tif (_prodot_cpu_mode()) {\n+\t\t_prodot_bake_cpu();"),
		"in CPU mode bake_cluster skips the light-volume draw and the store dispatch")
	var patch_names := DirAccess.get_files_at(repo_root.path_join("scripts/godot-patches"))
	_check("0014-cpu-light-cluster-build.patch" in patch_names, "patch 0014 sits in the series CI applies")
	var subgroup_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0015-mali-fragment-subgroups-off.patch"))
	_check("0015-mali-fragment-subgroups-off.patch" in patch_names, "patch 0015 sits in the series CI applies")
	_check(subgroup_patch.contains("prodot_gpu_matches(\"Mali,PowerVR,ImgTec\")")
			and subgroup_patch.contains("config->get_value(\"gpu\", \"fragment_subgroups\", 0)"),
		"patch 0015 turns the scene-shader subgroups off on Mali and PowerVR unless fragment_subgroups says otherwise")
	_check(subgroup_patch.contains("+#ifndef PRODOT_NO_SUBGROUPS\n #extension GL_KHR_shader_subgroup_ballot : enable"),
		"without subgroups the scene shader does not even enable the subgroup extensions")
	_check(not subgroup_patch.contains("prodot_boot_flag(\"no_subgroups\")\n+"),
		"the stale no_subgroups boot key is no longer read")
	var nan_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0016-hdr-nan-inf-guards.patch"))
	_check("0016-hdr-nan-inf-guards.patch" in patch_names, "patch 0016 sits in the series CI applies")
	_check(nan_patch.contains("floatBitsToUint(c) & uvec3(0x7FFFFFFFu)"),
		"patch 0016 finds NaN from the float bits, which fast math cannot fold away")
	for guarded in ["scene_forward_clustered.glsl", "screen_space_reflection.glsl",
			"screen_space_reflection_resolve.glsl", "taa_resolve.glsl", "copy.glsl",
			"tonemap.glsl", "sky.glsl"]:
		_check(nan_patch.contains("+++ b/servers/rendering/renderer_rd/shaders/") and nan_patch.contains("/" + guarded),
			"patch 0016 guards %s" % guarded)
	_check(nan_patch.contains("prodot_finite(textureLod(source_last_frame"),
		"SSR sanitises the previous-frame sample it reflects")
	var sized_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0017-sized-light-specular-energy.patch"))
	_check("0017-sized-light-specular-energy.patch" in patch_names, "patch 0017 sits in the series CI applies")
	_check(sized_patch.contains("+\thalf prodot_light_widen = half(0.5) * sqrt(max(A * (half(2.0) - A), half(0.0)));")
			and sized_patch.contains("+\t\t\thalf alpha_ggx = min(roughness * roughness + prodot_light_widen, half(1.0));"),
		"patch 0017 widens the GGX lobe by the light's angular size")
	_check(sized_patch.contains("-\t\t\thalf cNdotH = clamp(A + dot(N, H), half(0.0), half(1.0));")
			and sized_patch.contains("+\t\t\thalf cNdotH = clamp(dot(N, H), half(0.0), half(1.0));"),
		"patch 0017 no longer flattens N.H over the light disc (the 1e7 highlight)")
	var ssr_patch := FileAccess.get_file_as_string(repo_root.path_join(
		"scripts/godot-patches/0018-ssr-last-frame-before-transparent.patch"))
	_check("0018-ssr-last-frame-before-transparent.patch" in patch_names, "patch 0018 sits in the series CI applies")
	_check(ssr_patch.contains("+\t\t_copy_framebuffer_to_ss_effects(rb, using_ssil, using_ssr);")
			and ssr_patch.contains("+\tif ((using_ssil || using_ssr) && !prodot_ss_copied) {"),
		"patch 0018 copies the SSR source frame before the transparent pass (gizmos stay out of reflections)")
	var project_text := FileAccess.get_file_as_string("res://project.godot")
	_check(not project_text.contains("screen_space_roughness_limiter/enabled.mobile=false"),
		"the roughness limiter stays on (Godot default) on Android")


func _test_viewport_first_context_wiring() -> void:
	var main = await _boot_main(1280, 800)
	var editor = main._editor
	_check(editor.has_method("tool_rail") and editor.call("tool_rail") != null,
		"editor exposes tool_rail()")
	_check(editor.has_method("contextual_strip") and editor.call("contextual_strip") != null,
		"editor exposes contextual_strip()")
	_check(not editor._scene_workspace.right_column_visible(),
		"desktop boot reserves zero right column width for maximum viewport")
	var stage_area: float = editor._stage_host.size.x * editor._stage_host.size.y
	var win_area: float = editor.size.x * editor.size.y
	_check(stage_area / maxf(1.0, win_area) >= 0.85,
		"stage owns at least 85%% of viewport area on boot (%.1f%%)" % (100.0 * stage_area / maxf(1.0, win_area)))
	var doc = editor.doc
	var cube_id: String = doc.add_primitive("box", Vector3.ZERO)
	doc.set_selection(cube_id)
	await get_tree().process_frame
	if editor.has_method("contextual_strip"):
		var strip: Control = editor.call("contextual_strip")
		_check(strip.visible and strip.call("visible_action_ids").has("model_mode"),
			"selecting a mesh populates object contextual tools")
	var cam_id: String = doc.add_camera(Vector3(3, 2, 4))
	doc.set_selection(cam_id)
	await get_tree().process_frame
	if editor.has_method("contextual_strip"):
		var strip: Control = editor.call("contextual_strip")
		_check(strip.call("visible_action_ids").has("camera_view"),
			"selecting a camera swaps contextual strip to camera tools")
	editor.set_studio_mode("model")
	await get_tree().process_frame
	if editor.has_method("contextual_strip"):
		var strip: Control = editor.call("contextual_strip")
		_check(strip.call("visible_action_ids").has("model_face") and strip.call("visible_action_ids").has("model_extrude"),
			"model mode swaps contextual strip to mesh sub-tools")
	editor.set_studio_mode("animate")
	await get_tree().process_frame

	# Object physics property change emits object_changed and updates ContextualStrip.
	doc.set_selection(cube_id)
	await get_tree().process_frame
	doc.set_object_physics(cube_id, {"enabled": true, "body_type": "dynamic"})
	await get_tree().process_frame
	if editor.has_method("contextual_strip"):
		var pstrip: Control = editor.call("contextual_strip")
		_check(pstrip.call("visible_action_ids").has("physics_sim"),
			"enabling physics via object_changed swaps ContextualStrip to physics actions")

	# Light_props in pinned mode keeps Inspector visible instead of toggling it off.
	var light_id: String = doc.add_light("omni", Vector3(0, 3, 0))
	doc.set_selection(light_id)
	editor.set_drawer_pinned(true)
	await get_tree().process_frame
	_check(not editor._scene_workspace.panel_hidden("inspector"),
		"pinned Inspector starts visible")
	editor._on_context_action("light_props")
	await get_tree().process_frame
	_check(not editor._scene_workspace.panel_hidden("inspector"),
		"light_props keeps pinned Inspector open instead of hiding it")
	editor.set_drawer_pinned(false)
	await get_tree().process_frame

	# Rig axis menu anchors under ContextualStrip rig_axis button in desktop mode.
	var rig_id: String = doc.rig_system.create_rig("Axis Anchor Rig", Vector3.ZERO)
	if rig_id != "":
		editor.set_layout_mode("desktop")
		editor.open_rig_float()
		await get_tree().process_frame
		var rstrip: Control = editor.call("contextual_strip")
		var axis_btn: Button = rstrip.call("action_button", "rig_axis") if rstrip != null else null
		if axis_btn != null:
			axis_btn.pressed.emit()
			await get_tree().process_frame
			var menu_pos: Vector2 = editor._rig_axis_menu._panel.position
			var anchor_pos: Vector2 = axis_btn.get_global_position()
			_check(absf(menu_pos.x - anchor_pos.x) <= 60.0 and menu_pos.y >= anchor_pos.y,
				"rig_axis menu anchors under ContextualStrip button (menu=%s, btn=%s)" % [str(menu_pos), str(anchor_pos)])
			editor._rig_axis_menu.close()
		editor.close_rig_float()
		doc.rig_system.delete_rig(rig_id)
		editor.set_layout_mode("studio")
		await get_tree().process_frame

	# Task 1: Rebrand & ProjectMenu icon de-duplication checks.
	_check(ProjectSettings.get_setting("application/config/name") == "Prodot Studio",
		"application config/name is Prodot Studio")
	_check(ProjectSettings.get_setting("application/config/custom_user_dir_name") == "ProdotStudio",
		"application custom_user_dir_name is ProdotStudio")
	editor._workspace_bar.action_button("menu").pressed.emit()
	await get_tree().process_frame
	var phys_btn: Button = editor._project_menu.row_button("physics")
	var gfx_btn: Button = editor._project_menu.row_button("graphics")
	var about_btn: Button = editor._project_menu.row_button("about")
	_check(phys_btn != null and gfx_btn != null and phys_btn.icon != gfx_btn.icon,
		"ProjectMenu physics and graphics rows use distinct icons")
	_check(about_btn != null and about_btn.text == "About Prodot Studio",
		"ProjectMenu about row reads About Prodot Studio")
	var credit_git := editor._project_menu.find_child("CreditGitButton", true, false) as Button
	_check(credit_git != null and credit_git.text.contains("https://github.com/dangvietanh0/"),
		"ProjectMenu shows credit git link for dangvietanh0")
	_check(credit_git != null and credit_git.custom_minimum_size.y >= 43.5,
		"ProjectMenu credit git link keeps 44 dp target")
	editor._project_menu.close()
	_check(editor._default_glb_path("glb").contains("Prodot_"),
		"default 3D export filename uses Prodot_ prefix")

	# Task 4: Interactive Real-Time Render preserves chrome, playhead and tools.
	doc.pause()
	doc.seek(1.25)
	editor.set_render_preview(true)
	await get_tree().process_frame
	_check(editor._render_mode and editor._view.render_mode,
		"set_render_preview(true) activates real-time render mode")
	_check(editor._workspace_bar.visible and editor._tool_rail.visible and editor._transport_bar.visible,
		"real-time render keeps topbar, tool rail and transport bar active")
	_check(not doc.is_playing and absf(doc.current_time - 1.25) < 0.01,
		"toggling real-time render preserves playback state and playhead")
	editor.set_render_preview(false)
	await get_tree().process_frame


func _finish() -> void:
	Prefs.clear_value("display.layout")
	if _failures.is_empty():
		print("SUITE RESULT: PASS (%d checks)" % _checks)
		get_tree().quit(0)
	else:
		printerr("SUITE RESULT: FAIL (%d failures)" % _failures.size())
		get_tree().quit(1)
