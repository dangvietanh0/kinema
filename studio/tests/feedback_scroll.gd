extends Control
## Task 16 gate: every scroll surface uses the one Kit helper.
##
## The suite boots the real shell, opens every live scroll surface (home, Scene,
## Graph, Material, both floats, Settings, Interface, the project menu and the
## saved-graph picker), then checks four things:
##   * every live ScrollContainer is configured by Kit with an 8/44 metric;
##   * a touch drag scrolls it, locks its axis, and never fires the child;
##   * a tap under the deadzone still reaches the child;
##   * every overflowing surface can reach its last row with 8 dp clearance.
##
## It also guards the implementation statically: only kit.gd may construct a
## ScrollContainer or a ScrollBar, and no panel may grow a private drag scroll.

const PROJECT_TITLE := "Scroll Audit"
const DEADZONE := 8.0
const TRACK := 8.0
const HIT := 44.0

var _failures: Array[String] = []
var _seen: Dictionary = {}
var _main: Control
var _editor: Control
var _doc: Node


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failures.append(message)
		printerr("SCROLL FAIL: " + message)


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	# Landscape is the Android priority shape; it keeps the Scene, Graph and
	# Material work surfaces visible enough to exercise their real scrolls.
	get_window().size = Vector2i(915, 412)
	await get_tree().process_frame
	await get_tree().process_frame
	var packed: PackedScene = load("res://src/app/main.tscn")
	_main = packed.instantiate()
	add_child(_main)
	await get_tree().process_frame
	await get_tree().process_frame

	# Home is the first real surface and stays alive behind the editor.
	_check(_main._home != null, "the browser boots")
	await _audit_visible("home", _main._home)
	await _check_surface(_main._home._scroll, "home project list")

	_main._on_new_project_requested(PROJECT_TITLE, "study")
	for _i in 4:
		await get_tree().process_frame
	_editor = _main._editor
	_check(_editor != null, "the editor opens for the scroll audit")
	if _editor == null:
		_finish()
		return
	_editor._overlay.clear_toast()
	_doc = _editor.doc
	_check(_doc != null, "the editor owns a document")
	if _doc == null:
		_finish()
		return

	# Enough real rows that every list has a tested overflow state. Sixteen
	# objects is also the smoke fixture, so the two suites agree on density.
	var ids: Array[String] = []
	for i in 16:
		ids.append(_doc.add_primitive("plane",
			Vector3(float(i) * 0.6 - 4.0, -6.0, 0.0)))
	var subject: String = ids[0] if not ids.is_empty() else ""
	if subject != "":
		_doc.set_selection(subject)
		# A real cubic segment gives the saved-graph library and the picker a
		# live card to lay out.
		_doc.apply_key_edits(subject, "position", [
			{"index": -1, "time": 0.0, "value": Vector3.ZERO},
			{"index": -1, "time": 1.0, "value": Vector3(2.0, 0.0, 0.0)},
		], "Seed scroll keys")
		_doc.bake_cubic_segment(subject, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
		for i in 10:
			_doc.save_curve_graph("Scroll graph %d" % i, subject, "position", 0.0, 1.0)

	# Scene: outliner, inspector, media lanes and the merged tool strip.
	_editor.set_layout_mode("studio")
	_editor.set_workspace("scene")
	_editor._set_timeline_expanded(true)
	_editor._toggle_scene_panel("scene")
	await _frames(3)
	await _audit_visible("scene", _editor)
	await _check_surface(_editor._outliner._scroll, "scene outliner")
	await _check_surface(_editor._inspector._scroll, "scene inspector")
	await _check_surface(_editor._workspace_bar.tool_host(), "workspace toolbar")
	await _check_independent_panels()
	await _check_direction_lock(_editor._outliner._scroll)
	# The one-slot overlay shows the inspector next; the helper must drag its
	# own scroll once the panel is visible, not just retain its offset.
	_editor._toggle_scene_panel("inspector")
	await _frames(2)
	await _audit_vertical("scene inspector", _editor._inspector._scroll)
	_editor._toggle_scene_panel("scene")
	await _frames(2)
	await _check_timeline_metrics()

	# Graph: the Tracks column and the saved-graph library.
	_editor.set_workspace("graph")
	await _frames(3)
	await _audit_visible("graph", _editor)
	var graph_workspace = _editor._graph_workspace
	_check(graph_workspace != null, "the Graph workspace is mounted")
	if graph_workspace != null:
		await _check_surface(graph_workspace.tracks_panel().get_node("%Body"),
			"graph tracks")
		await _check_surface(graph_workspace.saved_graphs_panel().get_node("%Body"),
			"saved-graph library")
	# The picker is a second live instance of the same authored panel.
	if subject != "":
		var span: Dictionary = _doc.segment_span_at(subject, "position", 0.5)
		_editor.select_graph_context(subject, "position", span)
		await _frames(2)
		_editor.open_graph_picker()
		_check(bool(_editor._graph_picker_open), "the saved-graph picker opens for the seeded segment")
		await _frames(2)
		await _audit_visible("graph picker", _editor._workspace_panel)
		_editor.close_graph_picker()
		await _frames(2)

	# Material: the library and editor scrolls.
	_editor.set_workspace("material")
	await _frames(3)
	var shading = _editor._shading_panel
	if shading != null:
		for i in 8:
			shading.new_material()
		await _frames(2)
	await _audit_visible("material", _editor)
	if shading != null:
		await _check_surface(shading._library_scroll, "material library")
		await _check_surface(shading._editor_scroll, "material editor")

	# Both floats: their bodies host panels that own the vertical scroll.
	_editor.set_workspace("scene")
	_editor.open_rig_float()
	await _frames(3)
	await _audit_visible("rig float", _editor._rig_float)
	await _check_surface(_editor._rig_panel._scroll, "Rig panel")
	_editor.open_render_float()
	await _frames(3)
	await _audit_visible("render float", _editor._render_float)
	await _check_surface(_editor._render_panel._render_page, "Render page")
	_editor._render_panel.set_active_tab("3d")
	await _frames(2)
	await _audit_visible("render export float", _editor._render_float)
	await _check_surface(_editor._render_panel._export_page, "3D export page")
	_editor.close_render_float()

	# Settings and Interface are modal bodies in the one overlay scroll.
	_editor._open_settings("general")
	await _frames(3)
	_check(_editor._overlay.has_modal(), "Settings opens as a modal")
	await _audit_visible("settings", _editor._overlay)
	await _check_surface(_editor._overlay._body_scroll, "Settings body")
	_editor._overlay.close_modal()
	await _frames(2)
	_editor._open_interface_sheet()
	await _frames(3)
	_check(_editor._overlay.has_modal(), "Interface opens as a modal")
	await _audit_visible("interface", _editor._overlay)
	await _check_surface(_editor._overlay._body_scroll, "Interface body")
	_editor._overlay.close_modal()
	await _frames(2)

	# The project menu keeps its header fixed and scrolls its rows.
	_editor.set_workspace("scene")
	_editor._open_project_menu(_editor._workspace_bar.action_button("menu"))
	await _frames(2)
	_check(_editor._project_menu.is_open(), "the project menu opens")
	await _audit_visible("project menu", _editor._project_menu)
	await _check_surface(_editor._project_menu._scroll, "project menu rows")
	_editor._project_menu.close()
	await _frames(1)

	# A final whole-tree scan catches anything a surface built lazily.
	await _audit_visible("final tree", _main)
	_check_no_nested_same_axis()
	_check_static_sources()

	# A small fixture proves tap-vs-drag independently of any panel's buttons.
	await _check_tap_and_drag()
	await _check_scroll_hide_and_orthogonal()
	_finish()


func _finish() -> void:
	if _failures.is_empty():
		print("SCROLL OK: every live scroll uses the Kit helper")
	else:
		print("SCROLL RESULT: %d failures" % _failures.size())
	get_tree().quit(1 if not _failures.is_empty() else 0)


func _frames(count: int) -> void:
	for _i in count:
		await get_tree().process_frame


func _find_scrolls(root: Node, out: Array[ScrollContainer] = []) -> Array[ScrollContainer]:
	if root is ScrollContainer:
		out.append(root)
	for child in root.get_children():
		_find_scrolls(child, out)
	return out


func _audit_visible(label: String, root: Node) -> void:
	for scroll in _find_scrolls(root):
		_seen[str(scroll.get_instance_id())] = scroll
		_check(Kit.is_scroll_configured(scroll),
			"[%s] every live ScrollContainer uses the Kit helper: %s" % [label, scroll.get_path()])
		if not Kit.is_scroll_configured(scroll):
			continue
		var metrics: Dictionary = Kit.scroll_metrics(scroll)
		_check(float(metrics.get("track", 0.0)) >= TRACK,
			"[%s] the scroll track is at least 8 dp: %s" % [label, scroll.get_path()])
		_check(float(metrics.get("hit", 0.0)) >= HIT,
			"[%s] the scroll grab is at least 44 dp: %s" % [label, scroll.get_path()])
		_check(scroll.mouse_filter == Control.MOUSE_FILTER_STOP,
			"[%s] the scroll viewport owns its drag: %s" % [label, scroll.get_path()])
		_check(scroll.follow_focus,
			"[%s] focus follows into the scroll: %s" % [label, scroll.get_path()])
		var axis := str(scroll.get_meta("kinema_scroll_axis", ""))
		if axis == "vertical":
			await _audit_vertical(label, scroll)
		elif axis == "horizontal":
			await _audit_horizontal(label, scroll)
		else:
			_check(false, "[%s] a configured scroll states its axis: %s" % [label, scroll.get_path()])


func _visible(scroll: ScrollContainer) -> bool:
	if not scroll.is_inside_tree() or not scroll.is_visible_in_tree():
		return false
	return scroll.size.x > 1.0 and scroll.size.y > 1.0 \
		and scroll.get_global_rect().intersects(get_viewport().get_visible_rect())


func _audit_vertical(label: String, scroll: ScrollContainer) -> void:
	if not _visible(scroll):
		return
	_check(not scroll.get_h_scroll_bar().visible,
		"[%s] a vertical panel has no horizontal overflow: %s" % [label, scroll.get_path()])
	var bar := scroll.get_v_scroll_bar()
	var max_offset := maxf(0.0, bar.max_value - bar.page)
	if max_offset <= 1.0:
		return
	_check(bar.visible, "[%s] an overflowing vertical scroll shows its bar: %s" % [label, scroll.get_path()])
	scroll.scroll_vertical = 0
	await get_tree().process_frame
	await _drag(scroll, Vector2(0.0, -120.0))
	_check(scroll.scroll_vertical > 0,
		"[%s] a touch drag scrolls the panel: %s" % [label, scroll.get_path()])
	scroll.scroll_vertical = int(round(max_offset))
	await _frames(2)
	var end := _content_end(scroll, true)
	var edge := scroll.get_global_rect().end.y
	_check(end <= edge - DEADZONE + 0.75,
		"[%s] the last row keeps 8 dp above the bottom edge: %s (%.1f vs %.1f)" % [
			label, scroll.get_path(), end, edge])
	scroll.scroll_vertical = 0
	await get_tree().process_frame


func _audit_horizontal(label: String, scroll: ScrollContainer) -> void:
	if not _visible(scroll):
		return
	_check(not scroll.get_v_scroll_bar().visible,
		"[%s] a horizontal strip has no vertical overflow: %s" % [label, scroll.get_path()])
	var bar := scroll.get_h_scroll_bar()
	var max_offset := maxf(0.0, bar.max_value - bar.page)
	if max_offset <= 1.0:
		return
	_check(bar.visible, "[%s] an overflowing horizontal scroll shows its bar: %s" % [label, scroll.get_path()])
	scroll.scroll_horizontal = 0
	await get_tree().process_frame
	await _drag(scroll, Vector2(-120.0, 0.0))
	_check(scroll.scroll_horizontal > 0,
		"[%s] a touch drag scrolls the strip: %s" % [label, scroll.get_path()])
	scroll.scroll_horizontal = int(round(max_offset))
	await _frames(2)
	var end := _content_end(scroll, false)
	var edge := scroll.get_global_rect().end.x
	_check(end <= edge + 0.75,
		"[%s] the last action is inside the strip: %s (%.1f vs %.1f)" % [
			label, scroll.get_path(), end, edge])
	scroll.scroll_horizontal = 0
	await get_tree().process_frame


func _content_end(scroll: ScrollContainer, vertical: bool) -> float:
	var body := scroll.get_node_or_null("KinemaScrollBody")
	var root: Node = body if body != null else scroll
	var best := -INF
	for child in root.get_children():
		if child is Control and child.is_visible_in_tree():
			var rect := (child as Control).get_global_rect()
			best = maxf(best, rect.end.y if vertical else rect.end.x)
	if best == -INF:
		best = scroll.get_global_rect().end.y if vertical else scroll.get_global_rect().end.x
	return best


func _check_surface(scroll: ScrollContainer, label: String) -> void:
	_check(scroll != null and Kit.is_scroll_configured(scroll),
		"%s is a configured Kit scroll" % label)
	if scroll != null:
		_check(scroll.get_node_or_null("KinemaScrollDrive") != null,
			"%s installs the shared drag driver" % label)


func _press(position: Vector2) -> void:
	var touch := InputEventScreenTouch.new()
	touch.index = 0
	touch.position = position
	touch.pressed = true
	get_viewport().push_input(touch)


func _release(position: Vector2) -> void:
	var touch := InputEventScreenTouch.new()
	touch.index = 0
	touch.position = position
	touch.pressed = false
	get_viewport().push_input(touch)


func _drag(scroll: ScrollContainer, delta: Vector2, start := Vector2.INF) -> void:
	var rect := scroll.get_global_rect()
	var from := start
	if from == Vector2.INF:
		from = rect.position + Vector2(minf(24.0, rect.size.x * 0.35),
			minf(24.0, rect.size.y * 0.35))
	_press(from)
	await get_tree().process_frame
	var steps := 8
	for i in range(1, steps + 1):
		var point := from + delta * (float(i) / float(steps))
		var drag := InputEventScreenDrag.new()
		drag.index = 0
		drag.position = point
		drag.relative = delta / float(steps)
		get_viewport().push_input(drag)
		await get_tree().process_frame
	_release(from + delta)
	await _frames(2)


func _tap(position: Vector2) -> void:
	_press(position)
	await get_tree().process_frame
	_release(position)
	await _frames(2)


func _check_direction_lock(scroll: ScrollContainer) -> void:
	scroll.scroll_vertical = 0
	await get_tree().process_frame
	var before := scroll.scroll_vertical
	await _drag(scroll, Vector2(-160.0, 0.0))
	_check(scroll.scroll_vertical == before,
		"a horizontal gesture does not move a vertical-only panel")
	await _drag(scroll, Vector2(0.0, -160.0))
	_check(scroll.scroll_vertical > before,
		"the vertical gesture locks after the deadzone and scrolls")
	scroll.scroll_vertical = 0
	await get_tree().process_frame


func _check_independent_panels() -> void:
	var outliner = _editor._outliner
	var inspector = _editor._inspector
	outliner._scroll.scroll_vertical = 120
	inspector._scroll.scroll_vertical = 90
	await _frames(2)
	var outliner_pos: int = outliner._scroll.scroll_vertical
	var inspector_pos: int = inspector._scroll.scroll_vertical
	_editor._toggle_scene_panel("inspector")
	await _frames(2)
	_check(outliner._scroll.scroll_vertical == outliner_pos,
		"opening the inspector does not reset the outliner position")
	_check(inspector._scroll.scroll_vertical == inspector_pos,
		"the inspector keeps its own independent position")
	_editor._toggle_scene_panel("scene")
	await _frames(2)


func _check_timeline_metrics() -> void:
	_check(Kit.scroll_track_width() == TRACK,
		"the one helper reports an 8 dp track")
	_check(Kit.scroll_hit_width() == HIT,
		"the one helper reports a 44 dp grab")
	var timeline = _editor._timeline
	_check(timeline != null, "the Timeline is live")
	if timeline == null:
		return
	_check(absf(float(timeline.SCROLLBAR_TRACK_H) - TRACK) <= 0.01,
		"the Timeline uses the shared 8 dp track")
	_check(absf(float(timeline.SCROLLBAR_HIT) - HIT) <= 0.01,
		"the Timeline keeps its 44 dp grab")
	_check(timeline.scrollbar_hit_rect().size.y >= HIT - 0.01,
		"the Timeline hit band is a real 44 dp rect")


func _check_no_nested_same_axis() -> void:
	for raw in _seen.values():
		if not is_instance_valid(raw):
			continue
		var outer: ScrollContainer = raw
		if outer == null \
				or not Kit.is_scroll_configured(outer) or not _visible(outer):
			continue
		var axis := str(outer.get_meta("kinema_scroll_axis", ""))
		for inner in _find_scrolls(outer):
			if inner == outer or not Kit.is_scroll_configured(inner) or not _visible(inner):
				continue
			if str(inner.get_meta("kinema_scroll_axis", "")) == axis:
				_check(false, "no nested same-axis scrolling: %s inside %s" % [
					inner.get_path(), outer.get_path()])


func _check_tap_and_drag() -> void:
	var fixture: ScrollContainer = Kit.make_scroll("vertical")
	fixture.name = "ScrollFixture"
	fixture.position = Vector2(0, 0)
	fixture.size = Vector2(200, 120)
	fixture.z_index = 200
	add_child(fixture)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 0)
	fixture.add_child(column)
	var first: Button
	for i in 12:
		var button := Button.new()
		button.text = "Row %d" % i
		button.custom_minimum_size = Vector2(200, 44)
		column.add_child(button)
		if first == null:
			first = button
	await _frames(2)
	_check(first != null, "the tap fixture has a child button")
	if first == null:
		return
	var fired := [0]
	first.pressed.connect(func() -> void: fired[0] += 1)
	var point := first.get_global_rect().get_center()
	await _tap(point)
	_check(fired[0] == 1, "a tap under the deadzone reaches the child button")
	# A 4 dp wobble is still a tap.
	_press(point)
	await get_tree().process_frame
	var wobble := InputEventScreenDrag.new()
	wobble.index = 0
	wobble.position = point + Vector2(0.0, -4.0)
	wobble.relative = Vector2(0.0, -4.0)
	get_viewport().push_input(wobble)
	await get_tree().process_frame
	_release(point + Vector2(0.0, -4.0))
	await _frames(2)
	_check(fired[0] == 2, "a drag under 8 dp still counts as a tap")
	var before: int = fixture.scroll_vertical
	await _drag(fixture, Vector2(0.0, -100.0), point)
	_check(fixture.scroll_vertical > before,
		"a drag over the deadzone scrolls the fixture")
	_check(fired[0] == 2, "a drag over the deadzone never fires the child button")
	fixture.queue_free()
	await get_tree().process_frame


func _check_scroll_hide_and_orthogonal() -> void:
	# 1. Hiding a scroll mid-touch must release its claim so another scroll works.
	var first := Kit.make_scroll("vertical")
	first.position = Vector2(0, 0)
	first.size = Vector2(180, 140)
	first.z_index = 200
	add_child(first)
	var col1 := VBoxContainer.new()
	first.add_child(col1)
	for i in 8:
		var b := Button.new()
		b.custom_minimum_size = Vector2(160, 44)
		col1.add_child(b)

	var second := Kit.make_scroll("vertical")
	second.position = Vector2(0, 0)
	second.size = Vector2(180, 140)
	second.z_index = 199
	add_child(second)
	var col2 := VBoxContainer.new()
	second.add_child(col2)
	for i in 8:
		var b := Button.new()
		b.custom_minimum_size = Vector2(160, 44)
		col2.add_child(b)
	await _frames(2)

	var pt := first.get_global_rect().get_center()
	_press(pt)
	await get_tree().process_frame
	first.visible = false
	await get_tree().process_frame
	_release(pt)
	await get_tree().process_frame
	await _drag(second, Vector2(0.0, -90.0), pt)
	_check(second.scroll_vertical > 0,
		"hiding an active scroll mid-touch releases its claim for other scrolls")
	first.queue_free()
	second.queue_free()
	await get_tree().process_frame

	# 2. Inner vertical scroll inside an outer horizontal scroll allows horizontal drag.
	var outer := Kit.make_scroll("horizontal")
	outer.position = Vector2(0, 0)
	outer.size = Vector2(200, 160)
	outer.z_index = 200
	add_child(outer)
	var hrow := HBoxContainer.new()
	outer.add_child(hrow)
	var inner := Kit.make_scroll("vertical")
	inner.custom_minimum_size = Vector2(160, 150)
	hrow.add_child(inner)
	var vcol := VBoxContainer.new()
	inner.add_child(vcol)
	for i in 8:
		var vb := Button.new()
		vb.custom_minimum_size = Vector2(140, 44)
		vcol.add_child(vb)
	var extra := Control.new()
	extra.custom_minimum_size = Vector2(220, 150)
	hrow.add_child(extra)
	await _frames(2)
	var ipt := inner.get_global_rect().get_center()
	await _drag(outer, Vector2(-120.0, 0.0), ipt)
	_check(outer.scroll_horizontal > 0,
		"an inner vertical scroll does not block an outer orthogonal horizontal scroll")
	outer.queue_free()
	await get_tree().process_frame


func _check_static_sources() -> void:
	var files := _source_files("res://src")
	var new_scroll_errors := 0
	var bar_errors := 0
	var private_drag_errors := 0
	for path in files:
		if not path.ends_with(".gd"):
			continue
		var text := FileAccess.get_file_as_string(path)
		if path.ends_with("/kit.gd"):
			continue
		if text.contains("ScrollContainer.new()"):
			_check(false, "only kit.gd constructs a ScrollContainer: " + path)
			new_scroll_errors += 1
		if text.contains("ScrollBar.new()"):
			_check(false, "only kit.gd constructs a ScrollBar: " + path)
			bar_errors += 1
		if text.contains("InputEventScreenDrag") \
				and (text.contains("scroll_vertical =") or text.contains("scroll_horizontal =")):
			var allowed := path.ends_with("/timeline.gd") or path.ends_with("/workspace_bar.gd")
			if not allowed:
				_check(false, "no private drag scroller outside the helper: " + path)
				private_drag_errors += 1
	_check(new_scroll_errors == 0, "the source scan found no raw ScrollContainer.new()")
	_check(bar_errors == 0, "the source scan found no raw ScrollBar.new()")
	_check(private_drag_errors == 0, "the source scan found no private drag scroller")
	print("SCROLL STATIC: %d source files scanned" % files.size())


func _source_files(dir_path: String) -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return out
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name.begins_with("."):
			name = dir.get_next()
			continue
		var path := dir_path.path_join(name)
		if dir.current_is_dir():
			out.append_array(_source_files(path))
		else:
			out.append(path)
		name = dir.get_next()
	dir.list_dir_end()
	return out
