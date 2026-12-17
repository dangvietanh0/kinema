extends Control
## Screenshot harness for the QA matrix. Not part of the app.
##
## Usage (inside a real window, e.g. under xvfb):
##   godot --path studio --resolution 412x915 res://tests/capture.tscn -- compact 412x915 /tmp/shot.png
##
## The optional user args are: layout mode, the expected viewport size, the
## output path and an action. The harness opens the study template, waits for
## the shell to settle, and writes the framebuffer as a PNG.
##
## Actions: home, home-new, timeline, timeline-folded, drawer-scene,
## drawer-props, add-sheet, settings, performance, renderer, graphics, render,
## quick-render, workspace, draft, graph, scene-rail, scene-expanded,
## hierarchy. The timeline/drawer actions now photograph the Animate pane and
## the scene/inspector workspace overlays; the retired overlay shell is gone.
##
## Two additions in the U1 follow-up stay inside the scene-panel/timeline
## evidence this task owns:
## - `timeline-folded` mirrors `timeline`: the 56 dp folded strip is a binding
##   state of the overlay contract, so it needs its own photograph.
## - `KINEMA_CAPTURE_GEOMETRY=1` prints the stage/overlay/scene rects. The
##   right-edge column and the 42 percent overlay budget are geometry
##   contracts a PNG cannot prove; the diagnostic is opt-in and inert
##   otherwise.
##
## Screenshots are evidence, so the harness must not photograph its own
## history: Home is seeded with representative recent projects, the editor uses
## a real project name, transient toasts are cleared before the shutter, and the
## temporary project is deleted afterwards.

const OutputDir := "user://captures"
const CAPTURE_TITLE := "Orbit Study"

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var mode := "auto"
	var expected := Vector2.ZERO
	var out_path := OutputDir + "/capture.png"
	if args.size() >= 1:
		mode = args[0]
	if args.size() >= 2:
		var parts := args[1].split("x")
		if parts.size() == 2:
			expected = Vector2(float(parts[0]), float(parts[1]))
	if args.size() >= 3:
		out_path = args[2]
	var action := args[3] if args.size() >= 4 else ""
	# The harness must not inherit a layout or scale from an earlier capture:
	# the QA matrix is only meaningful when every run starts from the same
	# state and the physical window is exactly the requested size.
	Prefs.set_value("display.user_scale", 1.0)
	Prefs.set_value("display.layout", mode)
	if expected != Vector2.ZERO:
		get_window().size = Vector2i(expected)
	# Let the window reach its requested size before the shell is built.
	for _i in 8:
		await get_tree().process_frame
	# Home reads the store when it is built, so seed the browser before the app
	# shell exists. This list is in memory only and never touches the real
	# recent-projects file.
	if action == "home" or action == "home-new":
		_seed_recents()
	var packed: PackedScene = load("res://src/app/main.tscn")
	var main: Control = packed.instantiate()
	add_child(main)
	for _i in 3:
		await get_tree().process_frame
	var created_id := ""
	if action == "home" or action == "home-new":
		for _i in 15:
			await get_tree().process_frame
	else:
		main._on_new_project_requested(CAPTURE_TITLE, "study")
		for _i in 30:
			await get_tree().process_frame
		if main._editor != null:
			created_id = str(main._editor.doc.project_id)
			main._editor._overlay.clear_toast()
	match action:
		"home-new":
			main._home._open_new_project_sheet()
		"timeline", "timeline-folded":
			main._editor.set_workspace("scene")
			main._editor._set_timeline_expanded(action == "timeline")
		"scene-rail", "scene-expanded":
			main._editor.set_workspace("scene")
			main._editor._toggle_scene_panel("scene")
		"hierarchy":
			await _setup_hierarchy_capture(main)
		"drawer-scene":
			main._editor.set_workspace("scene")
			main._editor._toggle_scene_panel("scene")
		"drawer-props":
			main._editor.set_workspace("scene")
			main._editor._toggle_scene_panel("inspector")
		"add-sheet":
			main._editor._open_add_sheet()
		"settings":
			main._editor._open_settings()
		"performance":
			main._editor._open_performance_overlay()
		"renderer":
			main._editor._open_renderer_sheet()
		"graphics":
			main._editor._open_graphics_settings()
		"render":
			main._editor.set_workspace("scene")
			main._editor.open_render_float()
		"quick-render":
			main._editor._enter_render_mode()
		"workspace":
			main._editor.set_workspace("scene")
		"model-mode":
			main._editor.set_workspace("scene")
			var ed = main._editor
			if ed.doc != null and ed.doc.selected_id != "":
				ed.doc.convert_to_editable_mesh(ed.doc.selected_id)
			ed.set_studio_mode("model")
		"material":
			main._editor.set_workspace("material")
		"draft":
			main._editor._view.set_interactive(true)
		"graph":
			main._editor.set_workspace("graph")
			var timeline = main._editor._timeline
			var graph_doc = main._editor.doc
			var target_channel := "position"
			# The study selects the orbiting torus, whose keys are on rotation;
			# photograph a channel that actually carries keys so the segment
			# highlight and the speed stats are real.
			if graph_doc.get_channel_keys(graph_doc.selected_id, target_channel).size() < 2:
				for channel in ["rotation", "scale"]:
					if graph_doc.get_channel_keys(graph_doc.selected_id, channel).size() >= 2:
						target_channel = channel
						break
			timeline.set_channel(target_channel)
			# The playhead can sit before the first key on a fresh study; fall
			# back to the middle of the range so a segment is always selected.
			var span: Dictionary = graph_doc.segment_span_at(
				graph_doc.selected_id, target_channel, graph_doc.current_time)
			if span.is_empty():
				span = graph_doc.segment_span_at(
					graph_doc.selected_id, target_channel, graph_doc.duration * 0.5)
			main._editor.select_graph_context(graph_doc.selected_id, target_channel, span)
	if action != "":
		for _i in 15:
			await get_tree().process_frame
	# A toast belongs to the action that produced it, not to the screenshot of
	# the next screen. Clear it after the action has settled.
	if main._editor != null:
		main._editor._overlay.clear_toast()
	elif main._home != null and main._home._overlay != null:
		main._home._overlay.clear_toast()
	# Transient chrome (a bottom bar settling after a rotation, a toast fading)
	# needs a few frames to disappear before the shutter.
	for _i in 3:
		await get_tree().process_frame
	# Geometry is not visible in the PNG; when a shot looks off, this makes the
	# measured rects recoverable from the capture log.
	if main._editor != null and OS.get_environment("KINEMA_CAPTURE_GEOMETRY") == "1":
		var ed = main._editor
		var rail: Control = ed.call("tool_rail")
		var strip: Control = ed.call("contextual_strip")
		var nav: Control = ed._view.call("nav_gizmo") if ed._view != null and ed._view.has_method("nav_gizmo") else null
		var stage_rect: Rect2 = ed._stage_host.get_global_rect()
		var win_area: float = maxf(1.0, ed.size.x * ed.size.y)
		var pct: float = 100.0 * (stage_rect.size.x * stage_rect.size.y) / win_area
		print("GEOMETRY win=%s stage=%s pct=%.1f%% topbar=%s rail=%s strip=%s nav=%s transport=%s drawer=%s" % [
			str(ed.size),
			str(stage_rect),
			pct,
			str(ed._workspace_bar.get_global_rect()),
			str(rail.get_global_rect()) if rail != null and rail.visible else "hidden",
			str(strip.get_global_rect()) if strip != null and strip.visible else "hidden",
			str(nav.get_global_rect()) if nav != null and nav.visible else "hidden",
			str(ed._transport_bar.get_global_rect()) if ed._transport_bar.visible else "hidden",
			str(ed._workspace_panel.panel_rect()) if ed._workspace_panel.mode() == ed._workspace_panel.Mode.OVERLAY else "hidden",
		])
	var viewport_size := get_viewport().get_visible_rect().size
	var texture := get_viewport().get_texture()
	var image: Image = null
	if DisplayServer.get_name() != "headless" and texture != null:
		image = texture.get_image()
	if image == null:
		# Headless CI has no framebuffer; the harness still proves the shell
		# boots and settles (and the geometry print above remains available).
		print("CAPTURE SKIP: no framebuffer available size=%s expected=%s action=%s" % [
			str(viewport_size), str(expected), action if action != "" else "none",
		])
		if created_id != "":
			Store.delete_project(created_id)
		get_tree().quit(0)
		return
	var dir := out_path.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var err := image.save_png(out_path)
	print("CAPTURE size=%s expected=%s path=%s err=%d" % [str(viewport_size), str(expected), out_path, err])
	# Do not leave a "Capture" project behind for the next screenshot.
	if created_id != "":
		Store.delete_project(created_id)
	get_tree().quit()

## Imports the U2 fixture into the open project, expands the root and its Body
## part, and selects Head so the shot shows the runtime part tree, the bright
## part row and the quiet import root.
func _setup_hierarchy_capture(main: Control) -> void:
	var fixture := "user://hierarchy_capture_%d.glb" % Time.get_ticks_msec()
	var exported: bool = await _export_hierarchy_fixture(fixture)
	if not exported:
		push_warning("Kinema capture: the hierarchy fixture could not be written.")
		return
	var editor: Control = main._editor
	var doc = editor.doc
	var imported: Dictionary = Store.import_model(fixture, str(doc.project_dir), "Rig")
	if not bool(imported.get("ok", false)):
		push_warning("Kinema capture: the hierarchy fixture could not be imported.")
		return
	var id: String = doc.add_imported(str(imported.get("rel_path", "")), "Rig")
	if id == "":
		return
	editor.set_workspace("scene")
	if editor._workspace_panel.mode() == editor._workspace_panel.Mode.HIDDEN \
			or editor._workspace_panel.content() != editor._outliner_panel:
		editor._toggle_scene_panel("scene")
	var outliner = editor._outliner
	outliner._expanded[id] = true
	outliner._expanded[outliner._part_key(id, "Model/Body")] = true
	outliner._rebuild()
	doc.set_selected_part(id, "Model/Body/Head")
	await get_tree().process_frame
	var head_row = outliner._part_rows.get(outliner._part_key(id, "Model/Body/Head"))
	if head_row != null:
		outliner._scroll.ensure_control_visible(head_row)
	# Put the import root at the top of the list; Body and the selected Head
	# then sit on whole rows instead of being clipped by the panel edge.
	var root_row = outliner._rows.get(id)
	if root_row != null:
		outliner._scroll.scroll_vertical = maxi(0, int(root_row.position.y) - 6)
	await get_tree().process_frame
	await get_tree().process_frame


func _export_hierarchy_fixture(path: String) -> bool:
	var root := Node3D.new()
	root.name = "StudioModel"
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = BoxMesh.new()
	body.position = Vector3(0.5, 1.0, 0.0)
	root.add_child(body)
	var head := MeshInstance3D.new()
	head.name = "Head"
	var head_mesh := BoxMesh.new()
	head_mesh.size = Vector3(0.4, 0.4, 0.4)
	head.mesh = head_mesh
	head.position = Vector3(0.0, 0.8, 0.0)
	body.add_child(head)
	var empty := Node3D.new()
	empty.name = "Empty"
	empty.position = Vector3(1.5, 0.0, 0.0)
	root.add_child(empty)
	var child_mesh := MeshInstance3D.new()
	child_mesh.name = "ChildMesh"
	var child_box := BoxMesh.new()
	child_box.size = Vector3(0.3, 0.3, 0.3)
	child_mesh.mesh = child_box
	empty.add_child(child_mesh)
	var light := OmniLight3D.new()
	light.name = "KeyLight"
	light.position = Vector3(0.0, 2.0, 0.5)
	root.add_child(light)
	var camera := Camera3D.new()
	camera.name = "Cam"
	camera.position = Vector3(2.0, 1.5, 3.0)
	root.add_child(camera)
	add_child(root)
	await get_tree().process_frame
	var gltf := GLTFDocument.new()
	var state := GLTFState.new()
	var err := gltf.append_from_scene(root, state)
	if err == OK:
		err = gltf.write_to_filesystem(state, path)
	root.queue_free()
	await get_tree().process_frame
	return err == OK


## A realistic project browser. The names, object counts, durations and ages
## are deliberately varied so the list is exercised at its real density.
func _seed_recents() -> void:
	var now := Time.get_unix_time_from_system()
	Store._recents = [
		_recent("orbit-study", "Orbit Study", 9, 6.0, now - 8.0 * 60.0),
		_recent("form-studies", "Form Studies", 6, 4.0, now - 3.0 * 3600.0),
		_recent("lighting-tests", "Lighting Tests", 12, 10.0, now - 2.0 * 86400.0),
		_recent("title-sequence", "Title Sequence", 4, 8.5, now - 5.0 * 86400.0),
		_recent("turntable", "Turntable", 1, 2.0, now - 12.0 * 86400.0),
	]

func _recent(id: String, title: String, objects: int, duration: float, modified: float) -> Dictionary:
	return {
		"id": id,
		"title": title,
		"path": "user://projects/" + id,
		"objects": objects,
		"duration": duration,
		"fps": 24,
		"modified": modified,
	}
