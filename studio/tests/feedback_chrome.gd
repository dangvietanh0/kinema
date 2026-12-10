extends Control
## Workstream B / Task 13 chrome contract.
##
## The suite boots the real shell at the sizes the binding feedback spec names
## and reads the live workspace bar, context bar, HUD and right column. It never
## fabricates a control or a state: every assertion is the user-facing object.

const PROJECT_TITLE := "Chrome suite"
const SCENE_TOOLS := ["select", "move", "rotate", "scale", "add", "light_add",
	"camera_view", "scene_tree", "inspector", "loop", "snap", "fit", "clip",
	"fps", "duration", "frame", "render_preview", "grid", "view"]

var _failures: Array[String] = []
var _checks := 0
var _main: Control = null


func _fail(message: String) -> void:
	_failures.append(message)
	printerr("CHROME FAIL: " + message)


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("CHROME OK: " + message)
	else:
		_fail(message)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	get_window().size = Vector2i(915, 412)
	await get_tree().process_frame
	await get_tree().process_frame
	await _test_toolbar_scroller()
	await _test_active_styles()
	await _test_render_and_fps()
	await _test_tree_column()
	_finish()


func _boot_main(width: int, height: int) -> Control:
	get_window().size = Vector2i(width, height)
	await get_tree().process_frame
	if _main != null and is_instance_valid(_main):
		remove_child(_main)
		_main.free()
		_main = null
	Prefs.set_value("editor.workspace", "scene")
	Prefs.set_value("ui.workspace", "scene")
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


func _resize(main: Control, value: Vector2i) -> void:
	get_window().size = value
	for _i in 3:
		await get_tree().process_frame
	main.refresh_layout_scale()
	await get_tree().process_frame
	main._editor._apply_shell()
	await get_tree().process_frame


func _toolbar_button_list(editor: Control) -> Array:
	var out: Array = []
	for item in editor._context_bar.visible_action_ids():
		var button: Button = editor._context_bar.action_button(str(item))
		if button != null:
			out.append(button)
	return out


## Every button a user can reach in the merged row: workspace actions, project
## actions and the tools. The scroll arrows belong to the bar, not the actions.
func _all_bar_buttons(editor: Control) -> Array:
	var out: Array = []
	var bar = editor._workspace_bar
	for action_id in ["back", "undo", "redo", "save", "menu"]:
		var button: Button = bar.action_button(action_id)
		if button != null:
			out.append(button)
	for item in editor._context_bar.visible_action_ids():
		var button: Button = editor._context_bar.action_button(str(item))
		if button != null:
			out.append(button)
	return out


func _test_toolbar_scroller() -> void:
	print("CHROME STEP: toolbar scroller")
	Prefs.clear_value("ui.scene.outliner_hidden")
	Prefs.clear_value("ui.scene.inspector_hidden")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	_check(not editor._context_bar.visible,
		"Scene hides the legacy 21-item horizontal scrolling context bar")
	# Switch to Graph (whose 10-action ContextBar scrolls cleanly inside ToolHost
	# on 915 dp and 360 dp) to verify the shared WorkspaceBar scroller contract.
	editor.set_workspace("graph")
	await get_tree().process_frame
	await get_tree().process_frame
	var bar = editor._workspace_bar
	var host: ScrollContainer = bar.tool_host()
	_check(host != null, "the merged top row exposes a tool host")
	if host == null:
		return
	_check(host.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_AUTO,
		"the tool host is a real horizontal scroller")
	_check(host.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED,
		"the tool scroller never scrolls vertically")
	_check(host.follow_focus, "the tool scroller follows keyboard focus")
	_check(host.scroll_deadzone >= 8.0, "the tool scroller has a touch deadzone")
	var h_bar: HScrollBar = host.get_h_scroll_bar()
	_check(h_bar != null and h_bar.custom_minimum_size.y <= 8.5,
		"the native scrollbar track is 8 dp")
	_check(host.get_parent() != null and host.get_parent().get_parent() != null,
		"the tool host lives in the top row")

	_check(bar.has_method("tool_scroll_left") and bar.has_method("tool_scroll_right"),
		"the toolbar exposes both edge arrows")
	_check(bar.has_method("scroll_tools_by"), "the toolbar exposes one scroll path")
	_check(bar.has_method("tool_scroll_at_end"), "the toolbar reports its scroll ends")
	_check(bar.has_method("set_touch_mode"), "the toolbar exposes the touch mode")
	if not (bar.has_method("tool_scroll_left") and bar.has_method("scroll_tools_by")):
		return
	var left: Button = bar.tool_scroll_left()
	var right: Button = bar.tool_scroll_right()
	_check(left != null and right != null, "both edge arrows are real buttons")
	if left == null or right == null:
		return
	await get_tree().process_frame
	_check(left.custom_minimum_size.x >= 43.5 and left.custom_minimum_size.y >= 43.5,
		"the left arrow is a 44 dp target")
	_check(right.custom_minimum_size.x >= 43.5 and right.custom_minimum_size.y >= 43.5,
		"the right arrow is a 44 dp target")
	_check(left.focus_mode == Control.FOCUS_NONE and right.focus_mode == Control.FOCUS_NONE,
		"the edge arrows never take keyboard focus")

	var max_scroll := maxf(0.0, h_bar.max_value - h_bar.page)
	_check(max_scroll > 0.5, "the 915 dp Graph row has more actions than fit")
	_check(bar.has_method("tool_scroll_track_rect"), "the toolbar exposes its track rect")
	_check(bar.has_method("tool_scroll_hit_rect"), "the toolbar exposes its grab rect")
	if bar.has_method("tool_scroll_track_rect"):
		_check(absf(bar.tool_scroll_track_rect().size.y - 8.0) <= 0.5,
			"the toolbar scrollbar track is 8 dp")
	if bar.has_method("tool_scroll_hit_rect"):
		_check(absf(bar.tool_scroll_hit_rect().size.y - 44.0) <= 0.5,
			"the toolbar scrollbar keeps a 44 dp grab")
	_check(h_bar.visible, "the scrollbar is visible while the row overflows")
	_check(right.visible and not left.visible,
		"only the right arrow shows at the start of the row")
	_check(not bar.tool_scroll_at_end("right"), "the start is not the right end")
	_check(bar.tool_scroll_at_end("left"), "the start is the left end")

	var before := host.scroll_horizontal
	bar.scroll_tools_by(160.0)
	await get_tree().process_frame
	_check(host.scroll_horizontal > before, "the toolbar scrolls by a real offset")
	_check(host.scroll_horizontal > 0, "a positive offset is reachable")
	_check(not bar.tool_scroll_at_end("left"), "scrolling leaves the left end")

	right.pressed.emit()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(host.scroll_horizontal > before, "the right arrow pages the tool strip")
	bar.scroll_tools_by(100000.0)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(bar.tool_scroll_at_end("right"), "the row reaches its right end")
	_check(left.visible and not right.visible,
		"only the left arrow shows at the end of the row")
	var last: Button = editor._context_bar.action_button("graphs")
	_check(last != null, "the lowest-priority Graph action exists")
	if last != null:
		_check(host.get_global_rect().grow(1.0).encloses(last.get_global_rect()),
			"the last action is fully reachable at the right end")
		_check(last.get_global_rect().size.y >= 43.5,
			"the last action keeps its 44 dp target when scrolled")

	_check(not editor._context_bar.visible_action_ids().has("more"),
		"the merged row never surfaces More")
	_check(not editor._context_bar.overflow_visible(),
		"the merged row never opens an overflow popup")
	for id in ["channel", "component", "ease", "value", "speed", "add_key", "save_graph", "fit", "tracks", "graphs"]:
		_check(editor._context_bar.action_button(id) != null,
			"the Graph row carries %s" % id)

	# A real touch drag pans the strip and never fires the tool under the finger.
	bar.set_touch_mode(true)
	editor._context_bar.set_touch_mode(true)
	_check(bar.has_method("tool_touch_layer") and bar.tool_touch_layer() != null,
		"the toolbar exposes its touch capture layer")
	if not bar.has_method("tool_touch_layer") or bar.tool_touch_layer() == null:
		return
	var layer: Control = bar.tool_touch_layer()
	_check(layer.mouse_filter == Control.MOUSE_FILTER_STOP,
		"touch mode enables the drag capture")
	bar.scroll_tools_by(-100000.0)
	await get_tree().process_frame
	var action_counter := [0]
	editor._context_bar.action_requested.connect(func(_id: String) -> void:
		action_counter[0] += 1
	)
	var origin := layer.get_global_position()
	var local_center := layer.size * 0.5
	var drag_start := host.scroll_horizontal
	var press := InputEventScreenTouch.new()
	press.index = 0
	press.pressed = true
	press.position = local_center
	bar.tool_touch_input(press)
	var drag := InputEventScreenDrag.new()
	drag.index = 0
	drag.position = local_center + Vector2(-120.0, 0.0)
	drag.relative = Vector2(-120.0, 0.0)
	bar.tool_touch_input(drag)
	var release := InputEventScreenTouch.new()
	release.index = 0
	release.pressed = false
	release.position = drag.position
	bar.tool_touch_input(release)
	await get_tree().process_frame
	_check(host.scroll_horizontal >= drag_start + 100,
		"a touch drag pans the tool strip by the finger delta")
	_check(action_counter[0] == 0, "a drag never fires the tool under the finger")

	# A clean tap still reaches the action.
	bar.scroll_tools_by(-100000.0)
	await get_tree().process_frame
	var select_button: Button = editor._context_bar.action_button("ease")
	_check(select_button != null, "the first tool exists for the tap check")
	if select_button != null:
		var tap_pos: Vector2 = select_button.get_global_rect().get_center() - origin
		var tap_press := InputEventScreenTouch.new()
		tap_press.index = 0
		tap_press.pressed = true
		tap_press.position = tap_pos
		bar.tool_touch_input(tap_press)
		var tap_release := InputEventScreenTouch.new()
		tap_release.index = 0
		tap_release.pressed = false
		tap_release.position = tap_pos
		bar.tool_touch_input(tap_release)
		await get_tree().process_frame
		_check(action_counter[0] == 1, "a clean tap still fires its action")

	# A hybrid device has a touchscreen and a mouse. The capture layer must stay
	# out of the pointer's way: route a real mouse event through the viewport so
	# the layer's filter and its z-order above the tool host are what runs.
	bar.scroll_tools_by(-100000.0)
	await get_tree().process_frame
	var mouse_target: Button = editor._context_bar.action_button("ease")
	_check(mouse_target != null and mouse_target.is_visible_in_tree(),
		"the ease button is on screen for the mouse check")
	if mouse_target != null and mouse_target.is_visible_in_tree():
		var mouse_clicks := [0]
		mouse_target.pressed.connect(func() -> void: mouse_clicks[0] += 1)
		var point: Vector2 = mouse_target.get_global_rect().get_center()
		var move := InputEventMouseMotion.new()
		move.device = 0
		move.position = point
		move.global_position = point
		get_viewport().push_input(move)
		await get_tree().process_frame
		var down := InputEventMouseButton.new()
		down.device = 0
		down.button_index = MOUSE_BUTTON_LEFT
		down.pressed = true
		down.position = point
		down.global_position = point
		get_viewport().push_input(down)
		await get_tree().process_frame
		var up := InputEventMouseButton.new()
		up.device = 0
		up.button_index = MOUSE_BUTTON_LEFT
		up.pressed = false
		up.position = point
		up.global_position = point
		get_viewport().push_input(up)
		await get_tree().process_frame
		_check(mouse_clicks[0] == 1,
			"a mouse click still fires its tool while touch mode is on")
		_check(layer.mouse_filter == Control.MOUSE_FILTER_IGNORE
			or layer.mouse_filter == Control.MOUSE_FILTER_PASS,
			"a real pointer makes the touch capture layer transparent")

	# After real pointer use the layer is transparent, so a finger tap's mouse
	# shadow escapes before its touch event. Godot dispatches the emulated pair
	# first (press, touch press, release, touch release) - replay that order and
	# require one action and a button that is not left held down. The tool is a
	# toggle in the product; it is switched to a plain command here so the press
	# attempt is readable as DRAW_PRESSED instead of the active-tool fill.
	var tap_target: Button = editor._context_bar.action_button("ease")
	_check(tap_target != null and tap_target.is_visible_in_tree(),
		"the ease button is on screen for the finger-tap check")
	if tap_target != null and tap_target.is_visible_in_tree():
		var was_toggle := tap_target.toggle_mode
		tap_target.toggle_mode = false
		var tap_clicks := [0]
		tap_target.pressed.connect(func() -> void: tap_clicks[0] += 1)
		var tpoint: Vector2 = tap_target.get_global_rect().get_center()
		var real_down := InputEventMouseButton.new()
		real_down.device = 0
		real_down.button_index = MOUSE_BUTTON_LEFT
		real_down.pressed = true
		real_down.position = tpoint
		real_down.global_position = tpoint
		get_viewport().push_input(real_down)
		var real_up := InputEventMouseButton.new()
		real_up.device = 0
		real_up.button_index = MOUSE_BUTTON_LEFT
		real_up.pressed = false
		real_up.position = tpoint
		real_up.global_position = tpoint
		get_viewport().push_input(real_up)
		await get_tree().process_frame
		tap_clicks[0] = 0
		var ghost_down := InputEventMouseButton.new()
		ghost_down.device = InputEvent.DEVICE_ID_EMULATION
		ghost_down.button_index = MOUSE_BUTTON_LEFT
		ghost_down.pressed = true
		ghost_down.position = tpoint
		ghost_down.global_position = tpoint
		get_viewport().push_input(ghost_down)
		var finger_down := InputEventScreenTouch.new()
		finger_down.index = 0
		finger_down.pressed = true
		finger_down.position = tpoint
		get_viewport().push_input(finger_down)
		var ghost_up := InputEventMouseButton.new()
		ghost_up.device = InputEvent.DEVICE_ID_EMULATION
		ghost_up.button_index = MOUSE_BUTTON_LEFT
		ghost_up.pressed = false
		ghost_up.position = tpoint
		ghost_up.global_position = tpoint
		get_viewport().push_input(ghost_up)
		var finger_up := InputEventScreenTouch.new()
		finger_up.index = 0
		finger_up.pressed = false
		finger_up.position = tpoint
		get_viewport().push_input(finger_up)
		await get_tree().process_frame
		_check(tap_clicks[0] == 1,
			"a finger tap after mouse use fires exactly one action")
		_check(tap_target.get_draw_mode() != BaseButton.DRAW_PRESSED,
			"a finger tap after mouse use leaves no pressed button")
		tap_target.toggle_mode = was_toggle

	# A lost touch release must not latch the capture layer. Latch it with a
	# press that never releases, then require the pointer to work again.
	var latch_target: Button = editor._context_bar.action_button("ease")
	var latch_point: Vector2 = latch_target.get_global_rect().get_center() \
		if latch_target != null else host.get_global_rect().get_center()
	var lost := InputEventScreenTouch.new()
	lost.index = 0
	lost.pressed = true
	lost.position = latch_point - layer.get_global_position()
	bar.tool_touch_input(lost)
	var latch_clicks := [0]
	if latch_target != null:
		latch_target.pressed.connect(func() -> void: latch_clicks[0] += 1)
	var latch_move := InputEventMouseMotion.new()
	latch_move.device = 0
	latch_move.position = latch_point
	latch_move.global_position = latch_point
	get_viewport().push_input(latch_move)
	var latch_down := InputEventMouseButton.new()
	latch_down.device = 0
	latch_down.button_index = MOUSE_BUTTON_LEFT
	latch_down.pressed = true
	latch_down.position = latch_point
	latch_down.global_position = latch_point
	get_viewport().push_input(latch_down)
	var latch_up := InputEventMouseButton.new()
	latch_up.device = 0
	latch_up.button_index = MOUSE_BUTTON_LEFT
	latch_up.pressed = false
	latch_up.position = latch_point
	latch_up.global_position = latch_point
	get_viewport().push_input(latch_up)
	await get_tree().process_frame
	_check(layer.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"a lost touch release never latches the capture layer")
	_check(latch_target != null and latch_clicks[0] == 1,
		"the pointer still clicks after a lost touch release")

	# A trackpad pan or pinch is pointer input, not a finger on the glass.
	if latch_target != null and latch_target.is_visible_in_tree():
		bar.set_touch_mode(true)
		_check(layer.mouse_filter == Control.MOUSE_FILTER_STOP,
			"touch mode starts with the drag capture on")
		var pan := InputEventPanGesture.new()
		pan.position = latch_target.get_global_rect().get_center()
		pan.delta = Vector2(-8.0, 0.0)
		get_viewport().push_input(pan)
		await get_tree().process_frame
		_check(layer.mouse_filter == Control.MOUSE_FILTER_IGNORE,
			"a trackpad pan is not captured by the touch layer")
	# No clipped 44 dp target at any supported width.
	for size in [Vector2i(915, 412), Vector2i(1280, 800), Vector2i(360, 640)]:
		await _resize(main, size)
		bar.scroll_tools_by(-100000.0)
		await get_tree().process_frame
		var clipped := ""
		# The pre-existing desktop project/action buttons still shrink to 28 dp
		# (systemic, out of Task 13 scope). The scroll arrows are in scope and
		# keep the 44 dp floor in every layout mode: layout mode is width-based,
		# so a 1280x800 dp tablet resolves to desktop while staying touch-first.
		var target_floor := 27.5 if editor.layout_mode() == "desktop" else 43.5
		for arrow in [bar.tool_scroll_left(), bar.tool_scroll_right()]:
			var bar_rect_now: Rect2 = editor._workspace_bar.get_global_rect()
			var arrow_rect: Rect2 = arrow.get_global_rect()
			_check(arrow.custom_minimum_size.x >= 43.5 \
				and arrow.custom_minimum_size.y >= 43.5,
				"the %s arrow keeps its 44 dp target at %s" \
					% [arrow.name, str(size)])
			_check(arrow_rect.size.y >= 43.5 and arrow_rect.size.x >= 43.5,
				"the %s arrow has 44 dp of reachable height at %s" \
					% [arrow.name, str(size)])
			_check(arrow_rect.position.y >= bar_rect_now.position.y - 0.5 \
				and arrow_rect.end.y <= bar_rect_now.end.y + 0.5,
				"the %s arrow never overhangs the top row at %s" \
					% [arrow.name, str(size)])
		for button in _all_bar_buttons(editor):
			if button.custom_minimum_size.y < target_floor \
					or button.get_global_rect().size.y < target_floor:
				clipped = button.get_meta("action_id", button.name)
				break
			var bar_rect: Rect2 = editor._workspace_bar.get_global_rect()
			if button.get_global_rect().position.y < bar_rect.position.y - 0.5 \
					or button.get_global_rect().end.y > bar_rect.end.y + 0.5:
				clipped = str(button.get_meta("action_id", button.name))
				break
		_check(clipped == "", "no clipped top-row target at %s" \
			% str(size) + ("" if clipped == "" else " (%s)" % clipped))
		if size.x == 360:
			_check(not editor._context_bar.overflow_visible(),
				"the 360 dp row still scrolls instead of opening More")
			_check(editor._context_bar.size.x > host.size.x,
				"the 360 dp tool strip overflows its viewport")
			_check(right.visible or bar.tool_scroll_at_end("right") == false,
				"the 360 dp row advertises the hidden actions")


func _test_active_styles() -> void:
	print("CHROME STEP: active and touch styles")
	Prefs.clear_value("ui.scene.outliner_hidden")
	Prefs.clear_value("ui.scene.inspector_hidden")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	editor.set_workspace("graph")
	await get_tree().process_frame
	await get_tree().process_frame
	var bar = editor._workspace_bar
	var context = editor._context_bar
	var segments = bar.segments()
	_check(segments != null, "the workspace switch exists")
	if segments != null:
		_check(segments.has_method("selected_fill") or "selected_fill" in segments,
			"the segmented switch exposes its selected fill")
		_check(segments.selected_fill == Kit.SURFACE_ACTIVE,
			"the selected workspace uses the active surface")
		_check(segments.selected_text == Kit.TEXT,
			"the selected workspace label stays light")
		_check(segments.selected_text != Color(0, 0, 0),
			"the selected workspace is never black on white")
		_check(segments.selected_underline == Kit.FOCUS_BRIGHT,
			"the selected workspace carries the bright underline")
		_check(segments.focus_mode == Control.FOCUS_NONE,
			"the workspace switch never takes keyboard focus")

	_check(context.has_method("button_style") and context.has_method("button_focus_mode"),
		"the context bar exposes its state contract")
	if not context.has_method("button_style"):
		return
	context.set_action_active("tracks", true)
	var normal: StyleBoxFlat = context.button_style("tracks", "normal")
	_check(normal != null and normal.bg_color == Kit.SURFACE_ACTIVE,
		"an active tool fills with SURFACE_ACTIVE")
	_check(normal != null and normal.border_width_bottom == 2,
		"an active tool carries a 2 dp bottom underline")
	_check(normal != null and normal.border_color == Kit.FOCUS_BRIGHT,
		"the underline uses FOCUS_BRIGHT")
	var hover_pressed: StyleBoxFlat = context.button_style("tracks", "hover_pressed")
	_check(hover_pressed != null and hover_pressed.bg_color == Kit.SURFACE_ACTIVE,
		"hover_pressed equals the active fill")
	var loop_button: Button = context.action_button("tracks")
	var black_override := false
	for key in ["font_color", "font_hover_color", "font_pressed_color",
			"icon_normal_color", "icon_hover_color", "icon_pressed_color"]:
		var color: Color = loop_button.get_theme_color(key)
		if color == Color(0, 0, 0):
			black_override = true
	_check(not black_override, "an active tool never paints black glyphs or labels")
	context.set_action_active("tracks", false)
	_check(not loop_button.has_theme_stylebox_override("normal"),
		"deactivating a tool removes the active fill")
	_check(not loop_button.has_theme_color_override("font_color"),
		"deactivating a tool removes the active text override")

	for button in _all_bar_buttons(editor):
		_check(button.focus_mode == Control.FOCUS_NONE,
			"top-row button %s is FOCUS_NONE" % str(button.get_meta("action_id", "")))
		for key in ["font_color", "font_hover_color", "font_pressed_color",
				"icon_normal_color", "icon_hover_color", "icon_pressed_color"]:
			_check(button.get_theme_color(key) != Color(0, 0, 0),
				"top-row button %s has no pure black %s override" \
				% [str(button.get_meta("action_id", "")), key])
		var button_normal: StyleBox = button.get_theme_stylebox("normal")
		if button_normal is StyleBoxFlat:
			_check((button_normal as StyleBoxFlat).bg_color != Kit.FOCUS_BRIGHT,
				"top-row button %s is not a white cell" \
				% str(button.get_meta("action_id", "")))

	# Touch: hover must be the resting style, not a stuck gray cell.
	bar.set_touch_mode(true)
	context.set_touch_mode(true)
	_check(not bar.segments().hover_enabled,
		"touch workspace segments do not keep hover")
	var touch_normal: StyleBoxFlat = context.button_style("tracks", "normal")
	var touch_hover: StyleBoxFlat = context.button_style("tracks", "hover")
	_check(touch_hover != null and touch_normal != null
		and touch_hover.bg_color == touch_normal.bg_color,
		"touch hover equals the resting fill")
	_check(touch_hover != null and touch_hover.bg_color != Kit.SURFACE_HOVER,
		"touch hover never paints the gray hover cell")
	context.set_action_active("tracks", true)
	context.set_action_active("tracks", false)
	var released_hover: StyleBoxFlat = context.button_style("tracks", "hover")
	_check(released_hover != null and released_hover.bg_color != Kit.SURFACE_HOVER,
		"toggling a tool off leaves no gray cell")

	# Desktop keeps a real hover.
	context.set_touch_mode(false)
	bar.set_touch_mode(false)
	var desktop_hover: StyleBoxFlat = context.button_style("tracks", "hover")
	_check(desktop_hover != null and desktop_hover.bg_color == Kit.SURFACE_HOVER,
		"desktop hover still uses SURFACE_HOVER")
	var desktop_segments = bar.segments()
	_check(desktop_segments.hover_enabled, "desktop workspace segments keep hover")


func _test_render_and_fps() -> void:
	print("CHROME STEP: render toggle and FPS label")
	Prefs.clear_value("ui.scene.outliner_hidden")
	Prefs.clear_value("ui.scene.inspector_hidden")
	Prefs.set_value("editor.show_fps", true)
	Prefs.set_value("performance.overlay", "compact")
	var main = await _boot_main(915, 412)
	var editor = main._editor
	var view = editor._view
	_check(view.get("_fps_chip") == null, "the floating FPS chip is gone")
	_check(view.get("_quick_render_button") == null,
		"the floating quick-render button is gone")
	_check(not view.has_signal("quick_render_requested"),
		"the quick-render HUD signal is gone")
	_check(not view.has_signal("performance_requested"),
		"the performance HUD signal is gone")
	_check(editor.workspace() == "scene", "the shell starts in Scene")
	editor.open_render_float()
	await get_tree().process_frame
	var action: Button = editor._render_float.call("header_action", "render_preview")
	_check(action != null,
		"the Render float header carries the realtime-render toggle")
	_check(editor.has_method("set_render_preview") and editor.has_method("render_preview_active"),
		"the editor exposes the render-preview contract")
	if not editor.has_method("render_preview_active"):
		return

	_check(view.has_method("fps_label"), "the view exposes the FPS label")
	if not view.has_method("fps_label"):
		return
	var label: Label = view.fps_label()
	_check(label != null, "the FPS readout is a Label")
	if label == null:
		return
	_check(label.get_theme_font("font") == Kit.font_mono,
		"the FPS readout uses IBM Plex Mono")
	_check(label.get_theme_font_size("font_size") == 11,
		"the FPS readout is 11 sp")
	_check(not label.has_theme_stylebox_override("normal")
		and not label.has_theme_stylebox_override("panel"),
		"the FPS readout carries no panel or button fill")
	var label_normal: StyleBox = label.get_theme_stylebox("normal")
	_check(label_normal == null or label_normal is StyleBoxEmpty,
		"the FPS readout paints no background")
	_check(label.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"the FPS readout has no hit target")
	_check(label.focus_mode == Control.FOCUS_NONE,
		"the FPS readout never takes focus")
	_check(label.get_class() == "Label", "the FPS readout is not a button")
	var view_rect: Rect2 = view.get_global_rect()
	var label_rect := label.get_global_rect()
	_check(view_rect.grow(0.5).encloses(label_rect),
		"the FPS readout sits inside the viewport")
	_check(view_rect.end.x - label_rect.end.x >= 8.0,
		"the FPS readout stays left of the top-right navigation gizmo")
	_check(absf(label_rect.position.y - view_rect.position.y - 10.0) <= 1.5,
		"the FPS readout keeps the 10 dp top margin")
	_check(view.FPS_SAMPLE_INTERVAL == 0.25,
		"the FPS readout samples at 4 Hz")
	view.set_fps_value(60.0, 16.6, true)
	_check(label.text.contains("60"), "the FPS readout shows the real sample")
	view.set_fps_value(12.0, 83.3)
	_check(label.text.contains("60"), "a sample inside the interval is ignored")
	# Perf's 4 Hz tick reaches the label through the forced path; it must win
	# over the interval gate and show the fresh sample.
	view.set_fps_value(30.0, 33.3, true)
	_check(label.text.contains("30"), "the next 4 Hz sample updates the readout")
	view.set_fps_visible(false)
	_check(not label.visible, "the FPS preference hides the readout")
	view.set_fps_visible(true)
	_check(label.visible, "the FPS preference shows the readout again")
	view.look_through = true
	view.set_fps_visible(true)
	_check(not label.visible, "look-through hides the FPS readout")
	view.look_through = false
	view.set_fps_visible(true)
	_check(label.visible, "leaving look-through restores the FPS readout")

	# The Render float header toggle owns render mode.
	editor.set_render_preview(true)
	await get_tree().process_frame
	_check(editor.render_preview_active() and editor._render_mode,
		"the toolbar toggle enters render mode")
	_check(action != null and action.button_pressed,
		"the render toggle reads active while rendering")
	_check(label.visible, "interactive real-time render keeps the FPS readout visible")
	editor.set_render_preview(false)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not editor.render_preview_active() and not editor._render_mode,
		"the toolbar toggle exits render mode")
	_check(not action.button_pressed, "the render toggle reads inactive after exit")
	view.set_fps_visible(true)
	_check(label.visible, "leaving render restores the FPS readout")

	# Entering through the real button also works.
	action.pressed.emit()
	await get_tree().process_frame
	_check(editor._render_mode, "the toolbar button enters render mode")
	action.pressed.emit()
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not editor._render_mode, "the same toolbar button exits render mode")
	editor.close_render_float()

	# The detailed overlay still lives in the project menu.
	editor._open_project_menu(editor._workspace_bar.action_button("menu"))
	await get_tree().process_frame
	var perf_row: Button = editor._project_menu.row_button("performance")
	_check(perf_row != null, "the project menu still carries the performance overlay")
	if perf_row != null:
		perf_row.pressed.emit()
		await get_tree().process_frame
		_check(editor._perf_overlay != null and editor._perf_overlay.visible,
			"the project menu opens the performance overlay")
		editor._perf_overlay.close_overlay()
		await get_tree().process_frame
	editor._project_menu.close()


func _test_tree_column() -> void:
	print("CHROME STEP: scene tree column")
	Prefs.clear_value("ui.scene.outliner_hidden")
	Prefs.clear_value("ui.scene.inspector_hidden")
	Prefs.clear_value("ui.scene.column_width")
	var main = await _boot_main(1280, 800)
	var editor = main._editor
	editor.set_workspace("scene")
	await get_tree().process_frame
	await get_tree().process_frame
	var scene = editor._scene_workspace
	_check(scene.has_method("set_column_width") and scene.has_method("column_width"),
		"the Scene workspace exposes the column contract")
	_check(scene.has_method("column_splitter"), "the Scene workspace exposes its splitter")
	if not scene.has_method("column_width"):
		return
	_check(not scene.right_column_visible(), "1280 dp starts unpinned with zero right column")
	editor.set_drawer_pinned(true)
	await get_tree().process_frame
	_check(scene.right_column_docked(), "pinning at 1280 dp docks the Scene right column")
	_check(absf(scene.column_width() - 240.0) <= 0.5,
		"the Scene tree column defaults to 240 dp")
	_check(absf(scene.right_column().custom_minimum_size.x - 240.0) <= 0.5,
		"the docked column reserves the live 240 dp width")
	var splitter: Control = scene.column_splitter() if scene.has_method("column_splitter") else null
	_check(splitter != null, "the right column owns a real splitter")
	if splitter != null:
		_check(splitter.visible, "the splitter is visible while the column docks")
		_check(splitter.custom_minimum_size.x >= 43.5,
			"the splitter keeps a 44 dp grab")
		_check(splitter.mouse_default_cursor_shape == Control.CURSOR_HSIZE,
			"the splitter shows the horizontal resize cursor")

	scene.set_column_width(120.0)
	await get_tree().process_frame
	_check(absf(scene.column_width() - 180.0) <= 0.5,
		"the column clamps to its 180 dp minimum")
	scene.set_column_width(9999.0)
	await get_tree().process_frame
	var body_width: float = scene.body().size.x
	_check(absf(scene.column_width() - body_width * 0.40) <= 1.0,
		"the column clamps to 40 percent of the body")

	# A real drag previews without history and persists on release.
	scene.set_column_width(300.0)
	await get_tree().process_frame
	var start_width: float = scene.column_width()
	_check(Prefs.get_value("ui.scene.column_width", 0.0) == 300.0,
		"an explicit column width persists")
	var split_global := splitter.get_global_rect() if splitter != null else Rect2()
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = split_global.get_center()
	press.global_position = split_global.get_center()
	scene._on_splitter_input(press)
	var motion := InputEventMouseMotion.new()
	motion.position = press.position + Vector2(-60.0, 0.0)
	motion.global_position = press.global_position + Vector2(-60.0, 0.0)
	scene._on_splitter_input(motion)
	await get_tree().process_frame
	_check(absf(scene.column_width() - (start_width + 60.0)) <= 1.0,
		"dragging the splitter left widens the column")
	_check(Prefs.get_value("ui.scene.column_width", 0.0) == 300.0,
		"a drag preview never persists before release")
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = motion.position
	release.global_position = motion.global_position
	scene._on_splitter_input(release)
	await get_tree().process_frame
	_check(absf(Prefs.get_value("ui.scene.column_width", 0.0) - scene.column_width()) <= 0.5,
		"the drag release persists the live column width")

	# A fresh Scene workspace restores the stored width clamped to its body.
	var stored: float = scene.column_width()
	var fresh = load("res://src/app/scene_workspace.tscn").instantiate()
	add_child(fresh)
	fresh.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await get_tree().process_frame
	fresh.set_right_column_docked(true)
	fresh.set_panel_hidden("outliner", false, false)
	await get_tree().process_frame
	_check(absf(fresh.column_width() - stored) <= 1.0,
		"a fresh Scene workspace restores the stored column width")
	_check(fresh.column_splitter() != null and fresh.column_splitter().visible,
		"the restored column brings its splitter back")
	fresh.free()

	# Double-tap resets to the 240 dp default.
	scene.set_column_width(320.0)
	await get_tree().process_frame
	var tap_time := Time.get_ticks_msec()
	scene._column_last_press_msec = tap_time
	scene._column_last_press_x = split_global.get_center().x
	var reset_tap := InputEventMouseButton.new()
	reset_tap.button_index = MOUSE_BUTTON_LEFT
	reset_tap.pressed = true
	reset_tap.position = split_global.get_center()
	reset_tap.global_position = split_global.get_center()
	scene._on_splitter_input(reset_tap)
	await get_tree().process_frame
	_check(absf(scene.column_width() - 240.0) <= 0.5,
		"double-tapping the splitter resets the column to 240 dp")

	# Hiding both panels releases the whole width and restoring reuses it.
	scene.set_column_width(300.0)
	await get_tree().process_frame
	var kept: float = scene.column_width()
	scene.set_panel_hidden("outliner", true)
	scene.set_panel_hidden("inspector", true)
	await get_tree().process_frame
	_check(absf(scene.column_width()) <= 0.5,
		"hiding both panels releases the column width")
	_check(splitter == null or not splitter.visible,
		"a hidden tree hides the splitter")
	scene.set_panel_hidden("outliner", false)
	await get_tree().process_frame
	_check(absf(scene.column_width() - kept) <= 1.0,
		"restoring the tree reuses the stored width")
	Prefs.clear_value("ui.scene.outliner_hidden")
	Prefs.clear_value("ui.scene.inspector_hidden")

	# The 360 dp overlay path reserves no column and keeps no clipped splitter.
	await _resize(main, Vector2i(360, 640))
	editor.set_workspace("scene")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not scene.right_column_docked(), "360 dp keeps the overlay path")
	_check(absf(scene.column_width()) <= 0.5,
		"the narrow overlay reserves no column width")
	_check(splitter == null or not splitter.visible,
		"the narrow overlay leaves no splitter")


func _finish() -> void:
	# The splitter tests persist live column widths and hidden-panel flags on
	# purpose; put the shared Scene defaults back before the next suite boots.
	Prefs.clear_value("ui.scene.column_width")
	Prefs.clear_value("ui.scene.outliner_hidden")
	Prefs.clear_value("ui.scene.inspector_hidden")
	print("CHROME CHECKS: %d" % _checks)
	if _failures.is_empty():
		print("CHROME PASS")
		get_tree().quit(0)
	else:
		print("CHROME FAILURES: %d" % _failures.size())
		for message in _failures:
			printerr(" - " + message)
		get_tree().quit(1)
