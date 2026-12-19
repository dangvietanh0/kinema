extends PanelContainer
## Motion tracking (beta): the full-screen tracking workspace.
##
## Blender's Movie Clip Editor workflow on one screen:
##   Clip -> markers (tap in Add mode, or Detect) -> Track (backward/forward,
##   one frame or the whole sequence) -> Clean up -> Solve camera motion ->
##   Orientation (floor, wall, origin, axes, scale) -> Set up tracking scene.
## The clip view fills the screen; the Track / Solve / Scene panel sits on
## the right on wide screens and below on phones. Tracking, detection and
## solving run off the main thread with a progress row and Cancel; every
## change is one undo step in the project history.

signal closed

const ClipViewScript = preload("res://src/ui/tracking/clip_view.gd")
const NumFieldScript = preload("res://src/ui/num_field.gd")
const RegionTracker = preload("res://src/core/tracking/region_tracker.gd")
const TrackingSystem = preload("res://src/core/tracking/tracking_system.gd")
const StorageAccess = preload("res://src/core/storage_access.gd")
const PathBrowserScript = preload("res://src/ui/components/path_browser.gd")
const IMAGE_EXTS := ["png", "jpg", "jpeg", "webp"]

const WIDE_MIN := 820.0
const SIDE_WIDTH := 340.0
const MAX_LIST_ROWS := 300
const MOTION_MODELS := [
	["Loc", "loc"],
	["LocScale", "loc_scale"],
	["LocRot", "loc_rot"],
	["LocRotScale", "loc_rot_scale"],
	["Affine", "affine"],
	["Perspective", "perspective"],
]

var editor: Node = null
var doc = null
var view: Control = null

var _tab := "track"
var _wide := true
var _dirty := true
var _last_clip := "~"
var _job = null
var _job_kind := ""
var _playing := false
var _play_accum := 0.0
var _last_message := ""

var _root: VBoxContainer
var _body: BoxContainer
var _view_host: Control
var _empty: VBoxContainer
var _side_panel: PanelContainer
var _side_scroll: ScrollContainer
var _side: VBoxContainer
var _tabs: HBoxContainer
var _clip_button: Button
var _undo_button: Button
var _redo_button: Button
var _frame_label: Label
var _scrub: HSlider
var _status: Label
var _progress_row: HBoxContainer
var _progress_bar: ProgressBar
var _progress_label: Label
var _cancel_button: Button
var _transport: HFlowContainer
var _play_button: Button
var _add_toggle: Button
var _multi_toggle: Button
var _job_buttons: Array[Button] = []
var _scale_distance := 1.0


func _ready() -> void:
	name = "TrackingWorkspace"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_theme_stylebox_override("panel", Kit.flat_style(Kit.BG, 0, Color(0, 0, 0, 0), 0))
	_build()
	resized.connect(_on_resized)


func setup(editor_ref: Node, document) -> void:
	editor = editor_ref
	_bind_document(document)


func _bind_document(document) -> void:
	if doc == document:
		return
	if doc != null and is_instance_valid(doc) and doc.tracking_changed.is_connected(_on_tracking_changed):
		doc.tracking_changed.disconnect(_on_tracking_changed)
	if doc != null and is_instance_valid(doc) and doc.has_signal("history_changed") \
			and doc.history_changed.is_connected(_sync_history):
		doc.history_changed.disconnect(_sync_history)
	if doc != null and is_instance_valid(doc) and doc.has_signal("media_changed") \
			and doc.media_changed.is_connected(_on_media_changed):
		doc.media_changed.disconnect(_on_media_changed)
	doc = document
	if doc != null:
		doc.tracking_changed.connect(_on_tracking_changed)
		if doc.has_signal("media_changed"):
			doc.media_changed.connect(_on_media_changed)
		if doc.has_signal("history_changed"):
			doc.history_changed.connect(_sync_history)
	if view != null:
		view.bind(tracking())
	_last_clip = "~"
	_dirty = true


func tracking():
	return doc.tracking_system if doc != null and is_instance_valid(doc) else null


func is_open() -> bool:
	return visible


func open() -> void:
	if editor != null and editor.get("doc") != null:
		_bind_document(editor.get("doc"))
	visible = true
	_auto_pick_clip()
	view.refresh(true)
	_on_resized()
	_dirty = true
	_refresh_now()


func close() -> void:
	if not visible:
		return
	_playing = false
	if _job != null and _job_kind == "track":
		_job.cancel()
	visible = false
	closed.emit()


## Back closes the workspace (a running track job is cancelled; a solve or
## detection finishes and is applied in the background).
func handle_back() -> bool:
	close()
	return true


func busy() -> bool:
	return _job != null


func message() -> String:
	return _last_message


# -------------------------------------------------------------------------
# Layout
# -------------------------------------------------------------------------

func _build() -> void:
	_root = VBoxContainer.new()
	_root.name = "Root"
	_root.add_theme_constant_override("separation", 0)
	add_child(_root)

	_root.add_child(_build_top_bar())
	_progress_row = _build_progress_row()
	_root.add_child(_progress_row)

	_body = HBoxContainer.new()
	_body.name = "Body"
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 0)
	_root.add_child(_body)

	_view_host = Control.new()
	_view_host.name = "ViewHost"
	_view_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_view_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_view_host.clip_contents = true
	_body.add_child(_view_host)
	view = ClipViewScript.new()
	view.name = "ClipView"
	view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_view_host.add_child(view)
	_empty = _build_empty_state()
	_view_host.add_child(_empty)

	_side_panel = PanelContainer.new()
	_side_panel.name = "Side"
	_side_panel.add_theme_stylebox_override("panel", Kit.flat_style(Kit.SURFACE, 0, Color(0, 0, 0, 0), 0))
	_body.add_child(_side_panel)
	var side_box := VBoxContainer.new()
	side_box.add_theme_constant_override("separation", 0)
	_side_panel.add_child(side_box)
	_tabs = HBoxContainer.new()
	_tabs.name = "Tabs"
	_tabs.add_theme_constant_override("separation", 2)
	var tab_margin := MarginContainer.new()
	Kit.set_margins(tab_margin, 8, 6, 8, 6)
	tab_margin.add_child(_tabs)
	side_box.add_child(tab_margin)
	var group := ButtonGroup.new()
	for entry in [["Track", "track", "target"], ["Solve", "solve", "camera"], ["Scene", "scene", "axis-3d"]]:
		var b := Kit.text_toggle(entry[0], entry[2])
		b.name = "Tab_" + str(entry[1])
		b.button_group = group
		b.button_pressed = entry[1] == _tab
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var key: String = entry[1]
		b.pressed.connect(func() -> void: set_tab(key))
		_tabs.add_child(b)
	side_box.add_child(Kit.hsep())
	_side_scroll = Kit.make_scroll("vertical")
	_side_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side_box.add_child(_side_scroll)
	_side = VBoxContainer.new()
	_side.name = "SideContent"
	_side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_side.add_theme_constant_override("separation", 8)
	var side_margin := MarginContainer.new()
	side_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Kit.set_margins(side_margin, 12, 10, 12, 16)
	side_margin.add_child(_side)
	_side_scroll.add_child(side_margin)

	_root.add_child(Kit.hsep())
	_root.add_child(_build_bottom_bar())


func _build_top_bar() -> Control:
	var bar_panel := PanelContainer.new()
	bar_panel.name = "TopBar"
	bar_panel.add_theme_stylebox_override("panel", Kit.style_with_margins(Kit.SURFACE, 0, Color(0, 0, 0, 0), 0, Vector4(6, 4, 8, 4)))
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 6)
	bar_panel.add_child(bar)
	var back := Kit.text_button("Done", "chevron-left", false, true)
	back.name = "Close"
	back.pressed.connect(close)
	bar.add_child(back)
	var title := VBoxContainer.new()
	title.add_theme_constant_override("separation", 0)
	title.add_child(Kit.label("Motion tracking", Kit.TYPE_EMPHASIS, Kit.TEXT, 600))
	title.add_child(Kit.label("Beta", Kit.TYPE_CAPTION, Kit.WARNING))
	bar.add_child(title)
	_clip_button = Kit.text_button("Choose clip", "film", false, true)
	_clip_button.name = "Clip"
	_clip_button.clip_text = true
	_clip_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_clip_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_clip_button.pressed.connect(open_clip_sheet)
	bar.add_child(_clip_button)
	_undo_button = Kit.icon_button("undo-2", "Undo")
	_undo_button.pressed.connect(func() -> void:
		if editor != null and editor.has_method("_undo"):
			editor.call("_undo")
		elif doc != null and doc.can_undo():
			doc.undo()
	)
	bar.add_child(_undo_button)
	_redo_button = Kit.icon_button("redo-2", "Redo")
	_redo_button.pressed.connect(func() -> void:
		if editor != null and editor.has_method("_redo"):
			editor.call("_redo")
		elif doc != null and doc.can_redo():
			doc.redo()
	)
	bar.add_child(_redo_button)
	var fit := Kit.icon_button("maximize", "Fit the frame")
	fit.pressed.connect(func() -> void: view.reset_view())
	bar.add_child(fit)
	return bar_panel


func _build_progress_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "Progress"
	row.visible = false
	row.add_theme_constant_override("separation", 8)
	var margin := Kit.gap(8, 0)
	row.add_child(margin)
	_progress_label = Kit.label("", Kit.TYPE_CAPTION, Kit.TEXT_MUTED)
	_progress_label.custom_minimum_size.x = 160
	_progress_label.clip_text = true
	row.add_child(_progress_label)
	_progress_bar = ProgressBar.new()
	_progress_bar.min_value = 0.0
	_progress_bar.max_value = 1.0
	_progress_bar.step = 0.001
	_progress_bar.show_percentage = false
	_progress_bar.custom_minimum_size = Vector2(0, 8)
	_progress_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_progress_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_progress_bar)
	_cancel_button = Kit.text_button("Cancel", "x", false, true)
	_cancel_button.pressed.connect(cancel_job)
	row.add_child(_cancel_button)
	return row


func _build_empty_state() -> VBoxContainer:
	var box := VBoxContainer.new()
	box.name = "Empty"
	box.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 10)
	var icon := Kit.icon("film", Kit.TEXT_DIM, 36)
	icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(icon)
	var text := Kit.label("Choose a clip to track: an imported video reference (MP4 or MOV, extracted to frames) or an image sequence.", Kit.TYPE_BODY, Kit.TEXT_MUTED)
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.custom_minimum_size.x = 300
	box.add_child(text)
	var choose := Kit.text_button("Choose clip", "film", true, false)
	choose.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	choose.pressed.connect(open_clip_sheet)
	box.add_child(choose)
	return box


func _build_bottom_bar() -> Control:
	var panel := PanelContainer.new()
	panel.name = "BottomBar"
	panel.add_theme_stylebox_override("panel", Kit.style_with_margins(Kit.SURFACE, 0, Color(0, 0, 0, 0), 0, Vector4(8, 4, 8, 6)))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	panel.add_child(box)
	var scrub_row := HBoxContainer.new()
	scrub_row.add_theme_constant_override("separation", 6)
	box.add_child(scrub_row)
	var prev := Kit.icon_button("chevron-left", "Previous frame")
	prev.pressed.connect(func() -> void: step_frame(-1))
	scrub_row.add_child(prev)
	_scrub = HSlider.new()
	_scrub.name = "Scrub"
	_scrub.min_value = 0
	_scrub.max_value = 0
	_scrub.step = 1
	_scrub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scrub.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_scrub.custom_minimum_size.y = 32
	_scrub.value_changed.connect(func(v: float) -> void:
		var ts = tracking()
		if ts != null and int(v) != ts.current_frame:
			set_frame(int(v))
	)
	scrub_row.add_child(_scrub)
	var next := Kit.icon_button("chevron-right", "Next frame")
	next.pressed.connect(func() -> void: step_frame(1))
	scrub_row.add_child(next)
	_frame_label = Kit.mono_label("0 / 0", Kit.TYPE_CAPTION, Kit.TEXT_MUTED)
	_frame_label.custom_minimum_size.x = 86
	_frame_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	scrub_row.add_child(_frame_label)

	_transport = HFlowContainer.new()
	_transport.name = "Transport"
	_transport.add_theme_constant_override("h_separation", 4)
	_transport.add_theme_constant_override("v_separation", 2)
	box.add_child(_transport)
	_play_button = Kit.icon_button("play", "Play the clip")
	_play_button.pressed.connect(toggle_play)
	_transport.add_child(_play_button)
	_transport.add_child(Kit.gap(8, 0))
	for entry in [
		["rewind", "Track backward to the start (Blender: Shift+Ctrl+T)", -1, true],
		["skip-back", "Track one frame backward (Alt+Left)", -1, false],
		["skip-forward", "Track one frame forward (Alt+Right)", 1, false],
		["fast-forward", "Track forward to the end (Ctrl+T)", 1, true],
	]:
		var b := Kit.icon_button(entry[0], entry[1])
		b.name = "Track_%s" % entry[0]
		var dir: int = entry[2]
		var seq: bool = entry[3]
		b.pressed.connect(func() -> void: track_selected(dir, seq))
		_transport.add_child(b)
		_job_buttons.append(b)
	_transport.add_child(Kit.gap(8, 0))
	_add_toggle = Kit.text_toggle("Add", "plus")
	_add_toggle.name = "AddMode"
	_add_toggle.tooltip_text = "Tap the clip to place a marker"
	_add_toggle.toggled.connect(func(on: bool) -> void: view.add_mode = on)
	_transport.add_child(_add_toggle)
	_multi_toggle = Kit.text_toggle("Multi", "lasso-select")
	_multi_toggle.name = "MultiSelect"
	_multi_toggle.tooltip_text = "Taps add markers to the selection"
	_multi_toggle.toggled.connect(func(on: bool) -> void: view.extend_select = on)
	_transport.add_child(_multi_toggle)
	_status = Kit.label("", Kit.TYPE_CAPTION, Kit.TEXT_MUTED)
	_status.name = "Status"
	_status.clip_text = true
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_status)
	return panel


func _on_resized() -> void:
	if _body == null:
		return
	var wide := size.x >= WIDE_MIN or size.x <= 0.0
	var body_wide: bool = _body is HBoxContainer
	if body_wide == wide:
		_wide = wide
		_apply_side_size()
		return
	_wide = wide
	var old := _body
	var replacement: BoxContainer = HBoxContainer.new() if wide else VBoxContainer.new()
	replacement.name = "Body"
	replacement.size_flags_vertical = Control.SIZE_EXPAND_FILL
	replacement.add_theme_constant_override("separation", 0)
	var index := old.get_index()
	for child in old.get_children():
		old.remove_child(child)
		replacement.add_child(child)
	_root.remove_child(old)
	old.queue_free()
	_root.add_child(replacement)
	_root.move_child(replacement, index)
	_body = replacement
	_apply_side_size()


func _apply_side_size() -> void:
	if _wide:
		_side_panel.custom_minimum_size = Vector2(SIDE_WIDTH, 0)
		_side_panel.size_flags_vertical = Control.SIZE_FILL
		_side_panel.size_flags_horizontal = Control.SIZE_FILL
	else:
		_side_panel.custom_minimum_size = Vector2(0, maxf(220.0, size.y * 0.42))
		_side_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_side_panel.size_flags_vertical = Control.SIZE_FILL


# -------------------------------------------------------------------------
# Refresh
# -------------------------------------------------------------------------

func _on_tracking_changed() -> void:
	_dirty = true
	if view != null and visible:
		var ts = tracking()
		view.refresh(ts != null and ts.clip_id != _last_clip)


## A clip imported while the workspace is open (Import video from the clip
## sheet) becomes the tracking clip when none is set yet.
func _on_media_changed() -> void:
	var ts = tracking()
	if ts == null or not visible or ts.clip_id != "":
		return
	var candidates: Array = ts.clip_candidates()
	if not candidates.is_empty():
		ts.set_clip.call_deferred(str(candidates[candidates.size() - 1].get("id", "")))


func _process(delta: float) -> void:
	if _job != null:
		_poll_job()
	if not visible:
		return
	if _playing:
		_advance_play(delta)
	if _dirty and not _side_has_focus():
		_refresh_now()


func _side_has_focus() -> bool:
	var owner := get_viewport().gui_get_focus_owner() if get_viewport() != null else null
	return owner != null and _side.is_ancestor_of(owner)


func _refresh_now() -> void:
	_dirty = false
	var ts = tracking()
	if ts == null:
		return
	var clip_changed: bool = ts.clip_id != _last_clip
	_last_clip = ts.clip_id
	view.refresh(clip_changed)
	var ok: bool = view.clip_ok()
	_empty.visible = not ok
	var info: Dictionary = view.info()
	if ok:
		_clip_button.text = "%s · %d frames · %d×%d" % [str(info.get("name", "")), int(info.get("frames", 0)), int(info.get("width", 0)), int(info.get("height", 0))]
		_scrub.max_value = maxi(0, int(info.get("frames", 1)) - 1)
	else:
		_clip_button.text = "Choose clip" if ts.clip_id == "" else str(info.get("error", "Choose clip"))
		_scrub.max_value = 0
	_sync_frame()
	_sync_history()
	_rebuild_side()


func _sync_frame() -> void:
	var ts = tracking()
	if ts == null:
		return
	_scrub.set_value_no_signal(ts.current_frame)
	_frame_label.text = "%d / %d" % [ts.current_frame, int(_scrub.max_value)]
	_status.text = _status_text()
	_status.add_theme_color_override("font_color", Kit.TEXT_MUTED)


func _status_text() -> String:
	var ts = tracking()
	if ts == null or not view.clip_ok():
		return ""
	var parts: Array[String] = []
	parts.append("%d tracks · %d selected" % [ts.tracks.size(), ts.selected.size()])
	if ts.active != "":
		var m: Dictionary = ts.marker_for_display(ts.active, ts.current_frame)
		if m.is_empty():
			parts.append("active: no marker")
		elif bool(m["disabled"]):
			parts.append("active: disabled here")
		elif not bool(m.get("exact", false)):
			parts.append("active: estimated")
		elif bool(m["keyed"]):
			parts.append("active: keyed")
		else:
			parts.append("active: tracked")
	if ts.has_solve():
		var fe: float = ts.frame_error(ts.current_frame)
		parts.append("frame error %.2f px" % fe if fe >= 0.0 else "frame not solved")
	if _last_message != "":
		parts.append(_last_message)
	return " · ".join(parts)


func _sync_history() -> void:
	if doc == null or _undo_button == null:
		return
	_undo_button.disabled = not doc.can_undo()
	_redo_button.disabled = not doc.can_redo()


func set_tab(tab: String) -> void:
	_tab = tab
	for child in _tabs.get_children():
		(child as Button).set_pressed_no_signal(child.name == "Tab_" + tab)
	_side_scroll.scroll_vertical = 0
	_rebuild_side()


func _rebuild_side() -> void:
	var keep := _side_scroll.scroll_vertical
	for child in _side.get_children():
		_side.remove_child(child)
		child.queue_free()
	var ts = tracking()
	if ts == null:
		return
	match _tab:
		"solve": _build_solve(ts)
		"scene": _build_scene(ts)
		_: _build_track(ts)
	var busy_now := _job != null
	for b in _job_buttons:
		b.disabled = busy_now or not view.clip_ok()
	view.locked = busy_now
	_restore_scroll.call_deferred(keep)


func _restore_scroll(value: int) -> void:
	if _side_scroll != null:
		_side_scroll.scroll_vertical = value


# -------------------------------------------------------------------------
# Frame and playback
# -------------------------------------------------------------------------

func set_frame(frame: int) -> void:
	var ts = tracking()
	if ts == null:
		return
	ts.set_frame(frame)
	view.refresh()
	_sync_frame()


func step_frame(delta: int) -> void:
	var ts = tracking()
	if ts != null:
		set_frame(ts.current_frame + delta)


func toggle_play() -> void:
	_playing = not _playing and view.clip_ok()
	_play_accum = 0.0
	Kit.set_icon(_play_button, "pause" if _playing else "play")


func _advance_play(delta: float) -> void:
	var ts = tracking()
	if ts == null:
		return
	var fps := maxf(1.0, float(view.info().get("fps", 24.0)))
	_play_accum += delta
	if _play_accum < 1.0 / fps:
		return
	_play_accum = fmod(_play_accum, 1.0 / fps)
	var last := int(_scrub.max_value)
	set_frame(0 if ts.current_frame >= last else ts.current_frame + 1)


# -------------------------------------------------------------------------
# Jobs
# -------------------------------------------------------------------------

func track_selected(direction: int, sequence: bool) -> bool:
	var ts = tracking()
	if ts == null or _job != null:
		return false
	_playing = false
	var job = ts.start_tracking(direction, sequence)
	if job == null:
		_say(ts.last_error, true)
		return false
	_begin_job("track", job, "Tracking")
	return true


func detect_features() -> bool:
	var ts = tracking()
	if ts == null or _job != null:
		return false
	var job = ts.start_detect()
	if job == null:
		_say(ts.last_error, true)
		return false
	_begin_job("detect", job, "Detecting features")
	return true


func solve_camera() -> bool:
	var ts = tracking()
	if ts == null or _job != null:
		return false
	var job = ts.start_solve()
	if job == null:
		_say(ts.last_error, true)
		return false
	_begin_job("solve", job, "Solving camera motion")
	return true


func cancel_job() -> void:
	if _job != null:
		_job.cancel()
		_progress_label.text = "Cancelling…"


func _begin_job(kind: String, job, label: String) -> void:
	_job = job
	_job_kind = kind
	_progress_row.visible = true
	_progress_label.text = label
	_progress_bar.value = 0.0
	_cancel_button.disabled = false
	_rebuild_side()


## Waits for the running job (tests and headless use).
func wait_job() -> void:
	while _job != null:
		_poll_job()
		if _job != null:
			await get_tree().process_frame


func _poll_job() -> void:
	var snap: Dictionary = _job.snapshot()
	_progress_bar.value = float(snap.get("fraction", 0.0))
	var stage := str(snap.get("stage", ""))
	if stage != "" and not bool(snap.get("cancelled", false)):
		_progress_label.text = stage
	if not bool(snap.get("done", false)):
		return
	var result: Dictionary = _job.finish()
	var kind := _job_kind
	_job = null
	_job_kind = ""
	_progress_row.visible = false
	_finish_job(kind, result)
	_dirty = true


func _finish_job(kind: String, result: Dictionary) -> void:
	var ts = tracking()
	if ts == null:
		return
	match kind:
		"track":
			ts.apply_tracking(result)
			var failures: Dictionary = result.get("failures", {})
			var text := ""
			match str(result.get("stop", "")):
				"end": text = "Tracked to the end of the clip (frame %d)." % int(result.get("frame", 0))
				"cancelled": text = "Tracking cancelled at frame %d." % int(result.get("frame", 0))
				"lost": text = "Every track stopped by frame %d." % int(result.get("frame", 0))
				"frame": text = "Frame %d could not be read." % (int(result.get("frame", 0)) + 1)
				_: text = "Tracked to frame %d." % int(result.get("frame", 0))
			if not failures.is_empty():
				var reason := str(failures.get(ts.active, failures.values()[0]))
				text += " %d stopped: %s" % [failures.size(), reason]
			_say(text, false)
		"detect":
			var count: int = ts.apply_detect(result)
			_say("Added %d tracks." % count if count > 0 else "No features found: lower the threshold or the minimum distance.", count == 0)
		"solve":
			if bool(result.get("ok", false)):
				ts.apply_solve(result)
				_say("Solved %d of %d frames, error %.2f px." % [int(result.get("solved_frames", 0)), int(result.get("total_frames", 0)), float(result.get("average_error", 0.0))], false)
				if _tab != "solve":
					set_tab("solve")
			else:
				_say(str(result.get("error", "The camera could not be solved.")), true)


func _say(text: String, problem: bool) -> void:
	_last_message = text
	if _status != null:
		_status.text = _status_text()
		_status.add_theme_color_override("font_color", Kit.WARNING if problem else Kit.TEXT_MUTED)
	if editor != null and editor.get("_overlay") != null and text != "":
		editor.get("_overlay").toast(text, "triangle-alert" if problem else "check", Kit.WARNING if problem else Kit.SUCCESS)


# -------------------------------------------------------------------------
# Clip
# -------------------------------------------------------------------------

func _auto_pick_clip() -> void:
	var ts = tracking()
	if ts == null or ts.clip_id != "":
		return
	var candidates: Array = ts.clip_candidates()
	if candidates.size() == 1:
		ts.set_clip(str(candidates[0].get("id", "")))


func open_clip_sheet() -> void:
	var ts = tracking()
	var overlay: Control = editor.get("_overlay") if editor != null else null
	if ts == null or overlay == null:
		return
	var body := VBoxContainer.new()
	body.name = "ClipSheet"
	body.add_theme_constant_override("separation", 6)
	var candidates: Array = ts.clip_candidates()
	if candidates.is_empty():
		var none := Kit.label("No clip in this project yet.", Kit.TYPE_BODY, Kit.TEXT_MUTED)
		body.add_child(none)
	for ref in candidates:
		var id := str(ref.get("id", ""))
		var text := "%s · %s" % [str(ref.get("name", id)), "image sequence" if str(ref.get("kind", "")) == "sequence" else "video"]
		var b := Kit.text_button(text, "check" if id == ts.clip_id else "film", false, false)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func() -> void:
			overlay.close_modal()
			ts.set_clip(id)
			view.reset_view()
		)
		body.add_child(b)
	body.add_child(Kit.vsep())
	var seq := Kit.text_button("Import image sequence…", "image", false, false)
	seq.alignment = HORIZONTAL_ALIGNMENT_LEFT
	seq.pressed.connect(func() -> void:
		overlay.close_modal()
		_pick_image_sequence()
	)
	body.add_child(seq)
	var video := Kit.text_button("Import video (MP4, MOV)…", "video", false, false)
	video.alignment = HORIZONTAL_ALIGNMENT_LEFT
	video.pressed.connect(func() -> void:
		overlay.close_modal()
		if editor != null and editor.has_method("_open_media_import_sheet"):
			editor.call("_open_media_import_sheet")
	)
	body.add_child(video)
	body.add_child(Kit.vsep())
	body.add_child(Kit.section_label("Image folder"))
	var folder_row := HBoxContainer.new()
	folder_row.add_theme_constant_override("separation", 6)
	body.add_child(folder_row)
	var folder_field := Kit.line_edit("Folder of frames, e.g. /sdcard/DCIM/shot01")
	folder_field.name = "FolderPath"
	folder_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	folder_row.add_child(folder_field)
	var browser = PathBrowserScript.new()
	browser.name = "FolderBrowser"
	browser.setup(IMAGE_EXTS, "Use as image sequence")
	var open_folder := Kit.text_button("Open", "folder", false, true)
	open_folder.pressed.connect(func() -> void: browser.open(folder_field.text))
	folder_field.text_submitted.connect(func(t: String) -> void: browser.open(t))
	folder_row.add_child(open_folder)
	browser.folder_chosen.connect(func(_folder: String, files: PackedStringArray) -> void:
		overlay.close_modal()
		import_sequence.call_deferred(files)
	)
	browser.file_chosen.connect(func(path: String) -> void:
		# One image picked: use its whole folder.
		browser.open(path.get_base_dir())
	)
	browser.access_requested.connect(func(path: String) -> void:
		overlay.close_modal()
		_request_access(func() -> void: open_clip_sheet())
	)
	body.add_child(browser)
	if StorageAccess.is_android():
		browser.open("")
	var note := Kit.label("Videos are extracted to frames on Android (proxy settings in Media). Image sequences (PNG, JPG, WebP) work everywhere; frames are sorted by name. Track at the clip's full resolution for the best solve: raise the proxy width in Settings > Media before importing.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(note)
	overlay.show_sheet("Tracking clip", "The clip the markers are tracked in.", body, [{"text": "Close", "compact": true}])


func _pick_image_sequence() -> void:
	if doc == null:
		return
	if str(doc.project_dir) == "" and editor != null and editor.has_method("_save_project"):
		editor.call("_save_project", false)
	if not DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		_say("This platform has no native file picker.", true)
		return
	var err := DisplayServer.file_dialog_show("Image sequence", "", "", false,
		DisplayServer.FILE_DIALOG_MODE_OPEN_FILES,
		PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp;Images;image/png,image/jpeg,image/webp"]),
		_on_sequence_selected)
	if err != OK:
		_say("The file picker could not be opened.", true)


func _on_sequence_selected(status: bool, paths: PackedStringArray, _filter: int) -> void:
	if not status or paths.is_empty():
		return
	import_sequence.call_deferred(paths)


## Imports an image sequence as a clip and makes it the tracking clip.
func import_sequence(paths: PackedStringArray) -> Dictionary:
	if doc == null or doc.media_system == null:
		return {"ok": false}
	var media = doc.media_system
	var fps := float(doc.fps) if doc.get("fps") != null else 24.0
	var result: Dictionary
	if editor != null and editor.has_method("_with_main_thread_progress"):
		result = await editor.call("_with_main_thread_progress", "Importing image sequence", "%d images" % paths.size(),
			"Copying frames", maxf(2.0, paths.size() * 0.05), func() -> Dictionary: return media.import_image_sequence(paths, fps))
	else:
		result = media.import_image_sequence(paths, fps)
	if bool(result.get("needs_access", false)):
		_request_access(func() -> void: import_sequence(paths))
		return result
	if not bool(result.get("ok", false)):
		_say(str(result.get("error", "The images could not be imported.")), true)
		return result
	var ts = tracking()
	if ts != null:
		ts.set_clip(str((result.get("ref", {}) as Dictionary).get("id", "")))
		view.reset_view()
	_say("Image sequence imported (%d frames)." % paths.size(), false)
	return result


func _request_access(retry: Callable) -> void:
	if editor != null and editor.has_method("request_storage_access"):
		editor.call("request_storage_access", retry)
	else:
		StorageAccess.request_access()


# -------------------------------------------------------------------------
# Panel builders
# -------------------------------------------------------------------------

func _section(title: String, hint: String = "") -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	_side.add_child(box)
	box.add_child(Kit.section_label(title))
	if hint != "":
		var h := Kit.label(hint, Kit.TYPE_CAPTION, Kit.TEXT_DIM)
		h.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(h)
	return box


func _flow(parent: Control) -> HFlowContainer:
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 4)
	flow.add_theme_constant_override("v_separation", 4)
	parent.add_child(flow)
	return flow


func _button(parent: Control, text: String, icon_name: String, on_press: Callable, primary: bool = false, disabled: bool = false) -> Button:
	var b := Kit.text_button(text, icon_name, primary, true)
	b.name = "Btn_" + text.replace(" ", "_").replace("…", "").replace("/", "_")
	b.disabled = disabled or _job != null
	b.pressed.connect(on_press)
	parent.add_child(b)
	return b


func _row(parent: Control, title: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	parent.add_child(row)
	var l := Kit.label(title, Kit.TYPE_BODY, Kit.TEXT_MUTED)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(l)
	return row


func _num(parent: Control, title: String, value: float, min_v: float, max_v: float, step: float, unit: String, on_commit: Callable) -> Control:
	var row := _row(parent, title)
	var field = NumFieldScript.new()
	field.name = "Num_" + title.replace(" ", "_")
	field.axis = unit
	field.min_value = min_v
	field.max_value = max_v
	field.step = step
	field.value = value
	field.custom_minimum_size.x = 132
	field.size_flags_horizontal = Control.SIZE_SHRINK_END
	field.text_committed.connect(func(v: float) -> void: on_commit.call(v))
	# A drag commits once, at the end, and only when the value changed.
	field.drag_ended.connect(func() -> void:
		if not is_equal_approx(float(field.value), value):
			on_commit.call(float(field.value))
	)
	row.add_child(field)
	return field


func _toggle(parent: Control, title: String, value: bool, on_change: Callable, hint: String = "") -> CheckButton:
	var row := _row(parent, title)
	var check := CheckButton.new()
	check.name = "Toggle_" + title.replace(" ", "_")
	check.button_pressed = value
	check.focus_mode = Control.FOCUS_NONE
	check.tooltip_text = hint
	check.custom_minimum_size.y = Kit.FIELD
	check.toggled.connect(func(on: bool) -> void: on_change.call(on))
	row.add_child(check)
	return check


func _choice(parent: Control, title: String, options: Array, current: String, on_change: Callable) -> OptionButton:
	var row := _row(parent, title)
	var opt := OptionButton.new()
	opt.name = "Choice_" + title.replace(" ", "_")
	opt.focus_mode = Control.FOCUS_NONE
	opt.custom_minimum_size = Vector2(150, Kit.FIELD)
	for i in range(options.size()):
		opt.add_item(str(options[i][0]), i)
		if str(options[i][1]) == current:
			opt.select(i)
	opt.item_selected.connect(func(index: int) -> void: on_change.call(str(options[index][1])))
	row.add_child(opt)
	return opt


func _caption(parent: Control, text: String, color: Color = Kit.TEXT_DIM) -> Label:
	var l := Kit.label(text, Kit.TYPE_CAPTION, color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(l)
	return l


# -------------------------------------------------------------------------
# Track tab
# -------------------------------------------------------------------------

func _build_track(ts) -> void:
	var sel: Array = ts.selected.duplicate()
	var markers := _section("Markers", "Add places a marker where you tap. Drag a marker to move and key it. Detect finds corners on this frame.")
	var flow := _flow(markers)
	_button(flow, "Detect", "scan", detect_features, false, not view.clip_ok())
	_button(flow, "Select all", "check", func() -> void: ts.select_all(true))
	_button(flow, "Deselect", "x", func() -> void: ts.select_all(false), false, sel.is_empty())
	_button(flow, "Delete", "trash-2", func() -> void: _confirm_delete(sel), false, sel.is_empty())
	var path := _flow(markers)
	_button(path, "Clear before", "chevron-left", func() -> void: ts.clear_path(sel, ts.current_frame, "before"), false, sel.is_empty())
	_button(path, "Clear after", "chevron-right", func() -> void: ts.clear_path(sel, ts.current_frame, "after"), false, sel.is_empty())
	_button(path, "Clear all", "x", func() -> void: ts.clear_path(sel, ts.current_frame, "all"), false, sel.is_empty())
	var more := _flow(markers)
	_button(more, "Enable/disable here", "eye-closed", _toggle_marker, false, ts.active == "")
	_button(more, "Join", "link", func() -> void: ts.join_tracks(sel), false, sel.size() < 2)
	_button(more, "Rename", "type", _rename_active, false, ts.active == "")
	_button(more, "Hide", "eye-closed", func() -> void: ts.set_track_flag(sel, "hidden", true), false, sel.is_empty())
	_button(more, "Unhide all", "eye", func() -> void: ts.set_track_flag(ts.track_ids(), "hidden", false))
	_button(more, "Lock", "lock", func() -> void: ts.set_track_flag(sel, "locked", true), false, sel.is_empty())
	_button(more, "Unlock", "unlock", func() -> void: ts.set_track_flag(sel, "locked", false), false, sel.is_empty())
	_button(more, "Centre", "focus", func() -> void:
		var m: Dictionary = ts.marker_for_display(ts.active, ts.current_frame)
		if not m.is_empty():
			view.center_on(m["position"])
	, false, ts.active == "")

	var s: Dictionary = ts.track(ts.active).get("settings", ts.settings["track"]) if ts.active != "" else ts.settings["track"]
	var settings := _section("Tracking settings", "Applies to the selected tracks and to new tracks. Affine or Perspective follow zoom, rotation and slanted surfaces best; Loc is fastest.")
	var apply := func(key: String, value: Variant) -> void: ts.set_track_setting(ts.selected.duplicate(), key, value)
	_choice(settings, "Motion model", MOTION_MODELS, str(s["motion_model"]), func(v: String) -> void: apply.call("motion_model", v))
	_choice(settings, "Match", [["Keyframe", "keyframe"], ["Previous frame", "previous"]], str(s["match"]), func(v: String) -> void: apply.call("match", v))
	_num(settings, "Pattern size", float(s["pattern_size"]), 5, 1000, 1, "px", func(v: float) -> void: apply.call("pattern_size", int(v)))
	_num(settings, "Search size", float(s["search_size"]), 7, 2000, 1, "px", func(v: float) -> void: apply.call("search_size", int(v)))
	_num(settings, "Min correlation", float(s["min_correlation"]), -1.0, 1.0, 0.01, "r", func(v: float) -> void: apply.call("min_correlation", v))
	_num(settings, "Margin", float(s["margin"]), 0, 10000, 1, "px", func(v: float) -> void: apply.call("margin", int(v)))
	_num(settings, "Frames limit", float(s["frames_limit"]), 0, 100000, 1, "#", func(v: float) -> void: apply.call("frames_limit", int(v)))
	_num(settings, "Weight", float(s["weight"]), 0.0, 1.0, 0.01, "w", func(v: float) -> void: apply.call("weight", v))
	_toggle(settings, "Prepass", bool(s["prepass"]), func(on: bool) -> void: apply.call("prepass", on), "Coarse brute-force search before refining")
	_toggle(settings, "Normalize", bool(s["normalize"]), func(on: bool) -> void: apply.call("normalize", on), "Ignore lighting changes")
	_toggle(settings, "Validate (stop when unsure)", bool(s["validate"]), func(on: bool) -> void: apply.call("validate", on))
	_caption(settings, "Validate tracks every new marker back to the previous frame and checks each quarter of the pattern, so a marker that slid onto an edge or a look-alike stops instead of drifting.")
	_toggle(settings, "Adaptive keyframe", bool(s["adapt"]), func(on: bool) -> void: apply.call("adapt", on))
	_caption(settings, "Keyframe match only: re-keys the pattern when it slowly changes instead of stopping. Longer tracks, a little drift.")

	var d: Dictionary = ts.settings["detect"]
	var detect := _section("Detect features")
	_num(detect, "Threshold", float(d["threshold"]), 0.0001, 1.0, 0.01, "t", func(v: float) -> void: ts.set_setting("detect", "threshold", v))
	_num(detect, "Min distance", float(d["min_distance"]), 0, 2000, 1, "px", func(v: float) -> void: ts.set_setting("detect", "min_distance", int(v)))
	_num(detect, "Margin", float(d["margin"]), 0, 2000, 1, "px", func(v: float) -> void: ts.set_setting("detect", "margin", int(v)))
	_num(detect, "Max count", float(d["max_count"]), 1, 500, 1, "#", func(v: float) -> void: ts.set_setting("detect", "max_count", int(v)))

	var list := _section("Tracks (%d)" % ts.tracks.size())
	var shown := 0
	for t in ts.tracks:
		if shown >= MAX_LIST_ROWS:
			_caption(list, "%d more tracks not listed." % (ts.tracks.size() - shown))
			break
		shown += 1
		list.add_child(_track_row(ts, t))


func _track_row(ts, t: Dictionary) -> Control:
	var id := str(t["id"])
	var frames: PackedInt32Array = ts.marker_frames(id)
	var info := "%d markers" % frames.size()
	if frames.size() > 0:
		info = "%d–%d" % [frames[0], frames[frames.size() - 1]]
	var err := float(t.get("error", -1.0))
	if err >= 0.0:
		info += " · %.2f px" % err
	var text := "%s   %s" % [str(t["name"]), info]
	var b := Kit.text_button(text, "lock" if bool(t.get("locked", false)) else ("eye-closed" if bool(t.get("hidden", false)) else "target"), false, true)
	b.name = "Row_" + id
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.clip_text = true
	var is_selected: bool = ts.selected.has(id)
	Kit.set_icon_active(b, is_selected, "left")
	b.add_theme_color_override("font_color", Kit.TEXT if is_selected else Kit.TEXT_MUTED)
	if err > 3.0:
		b.add_theme_color_override("font_color", Kit.WARNING)
	b.pressed.connect(func() -> void:
		if view.extend_select:
			ts.toggle_select(id)
		else:
			ts.select([id])
	)
	return b


func _toggle_marker() -> void:
	var ts = tracking()
	if ts == null or ts.active == "":
		return
	var m: Dictionary = ts.marker_for_display(ts.active, ts.current_frame)
	if m.is_empty():
		_say("The active track has no marker here.", true)
		return
	ts.set_marker_disabled(ts.active, ts.current_frame, not bool(m["disabled"]) or not bool(m.get("exact", false)))


func _rename_active() -> void:
	var ts = tracking()
	var overlay: Control = editor.get("_overlay") if editor != null else null
	if ts == null or ts.active == "" or overlay == null:
		return
	var id: String = ts.active
	overlay.prompt("Rename track", "", str(ts.track(id).get("name", "")), "Track name", func(text: String) -> void: ts.rename_track(id, text))


func _confirm_delete(ids: Array) -> void:
	var ts = tracking()
	var overlay: Control = editor.get("_overlay") if editor != null else null
	if ts == null:
		return
	if overlay == null:
		ts.delete_tracks(ids)
		return
	overlay.confirm("Delete tracks", "%d track%s and all their markers are removed. Undo brings them back." % [ids.size(), "" if ids.size() == 1 else "s"],
		"Delete", func() -> void: ts.delete_tracks(ids))


# -------------------------------------------------------------------------
# Solve tab
# -------------------------------------------------------------------------

func _build_solve(ts) -> void:
	var info: Dictionary = view.info()
	var w := float(info.get("width", 0))
	var h := float(info.get("height", 0))
	var cam: Dictionary = ts.camera
	var camera := _section("Camera", "The focal length matters most. Phones: use the 35 mm-equivalent focal length with a 36 mm sensor width. Unknown? Turn on Refine focal length.")
	_num(camera, "Focal length", float(cam["focal_mm"]), 0.1, 5000, 0.1, "mm", func(v: float) -> void: ts.set_camera_value("focal_mm", v))
	_num(camera, "Sensor width", float(cam["sensor_width"]), 0.1, 5000, 0.1, "mm", func(v: float) -> void: ts.set_camera_value("sensor_width", v))
	if w > 0.0:
		_caption(camera, "Focal length in pixels: %.1f" % ts.focal_px(int(w)))
	_num(camera, "Optical centre X", float(cam["cx"]) * maxf(w, 1.0), -w, 2.0 * w, 0.5, "px", func(v: float) -> void: ts.set_camera_value("cx", v / maxf(w, 1.0)))
	_num(camera, "Optical centre Y", float(cam["cy"]) * maxf(h, 1.0), -h, 2.0 * h, 0.5, "px", func(v: float) -> void: ts.set_camera_value("cy", v / maxf(h, 1.0)))
	_num(camera, "Pixel aspect", float(cam["aspect"]), 0.1, 10, 0.01, "a", func(v: float) -> void: ts.set_camera_value("aspect", v))
	_num(camera, "K1", float(cam["k1"]), -10, 10, 0.001, "k1", func(v: float) -> void: ts.set_camera_value("k1", v))
	_num(camera, "K2", float(cam["k2"]), -10, 10, 0.001, "k2", func(v: float) -> void: ts.set_camera_value("k2", v))
	_num(camera, "K3", float(cam["k3"]), -10, 10, 0.001, "k3", func(v: float) -> void: ts.set_camera_value("k3", v))

	var sv: Dictionary = ts.settings["solver"]
	var solver := _section("Solve", "Needs 8 or more tracks spread over the frame, most of them through the keyframes. Tripod: the camera only rotates.")
	_toggle(solver, "Tripod", bool(sv["tripod"]), func(on: bool) -> void: ts.set_setting("solver", "tripod", on))
	_toggle(solver, "Keyframes automatic", bool(sv["auto_keyframes"]), func(on: bool) -> void: ts.set_setting("solver", "auto_keyframes", on))
	if not bool(sv["auto_keyframes"]):
		_num(solver, "Keyframe A", float(sv["keyframe_a"]), 0, 100000, 1, "A", func(v: float) -> void: ts.set_setting("solver", "keyframe_a", int(v)))
		_num(solver, "Keyframe B", float(sv["keyframe_b"]), 0, 100000, 1, "B", func(v: float) -> void: ts.set_setting("solver", "keyframe_b", int(v)))
	var refine: Dictionary = sv.get("refine", {})
	_caption(solver, "Refine (solved together with the camera):", Kit.TEXT_MUTED)
	var rf := _flow(solver)
	for entry in [["Focal length", "focal"], ["Optical centre", "principal"], ["K1", "k1"], ["K2", "k2"], ["K3", "k3"]]:
		var key: String = entry[1]
		var t := Kit.text_toggle(entry[0])
		t.name = "Refine_" + key
		t.button_pressed = bool(refine.get(key, false))
		t.toggled.connect(func(on: bool) -> void: ts.set_setting("solver", "refine/" + key, on))
		rf.add_child(t)
	var actions := _flow(solver)
	_button(actions, "Solve camera motion", "camera", solve_camera, true, not view.clip_ok())
	_button(actions, "Clear solution", "x", func() -> void: ts.clear_solve(), false, not ts.has_solve())

	if ts.has_solve():
		var rec: Dictionary = ts.reconstruction
		var avg := float(rec.get("average_error", 0.0))
		var quality := "excellent" if avg < 0.3 else ("good" if avg < 0.6 else ("usable" if avg < 1.0 else "poor: clean up the worst tracks and solve again"))
		var result := _section("Solution")
		var headline := Kit.label("Solve error %.3f px (%s)" % [avg, quality], Kit.TYPE_EMPHASIS, Kit.SUCCESS if avg < 0.6 else (Kit.TEXT if avg < 1.0 else Kit.WARNING), 600)
		headline.name = "SolveError"
		result.add_child(headline)
		_caption(result, "%d of %d frames solved · keyframes %d and %d%s" % [int(rec.get("solved_frames", 0)), int(rec.get("total_frames", 0)), int(rec.get("keyframe_a", 0)), int(rec.get("keyframe_b", 0)), " · tripod" if bool(rec.get("tripod", false)) else ""], Kit.TEXT_MUTED)
		for line in rec.get("log", []):
			_caption(result, "• " + str(line))
		var worst: Array = []
		for t in ts.tracks:
			if float(t.get("error", -1.0)) >= 0.0:
				worst.append([float(t["error"]), str(t["name"]), str(t["id"])])
		worst.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
		if not worst.is_empty():
			_caption(result, "Highest track errors:", Kit.TEXT_MUTED)
			var wf := _flow(result)
			for i in range(mini(5, worst.size())):
				var entry: Array = worst[i]
				var tid: String = entry[2]
				var b := _button(wf, "%s %.2f" % [entry[1], entry[0]], "target", func() -> void: ts.select([tid]))
				if float(entry[0]) > 1.0:
					b.add_theme_color_override("font_color", Kit.WARNING)

	var c: Dictionary = ts.settings["clean"]
	var clean := _section("Clean up", "Finds tracks shorter than Frames or with a reprojection error above Error (after a solve).")
	_num(clean, "Frames", float(c["frames"]), 0, 100000, 1, "#", func(v: float) -> void: ts.set_setting("clean", "frames", int(v)))
	_num(clean, "Error", float(c["error"]), 0, 1000, 0.1, "px", func(v: float) -> void: ts.set_setting("clean", "error", v))
	_choice(clean, "Action", [["Select", "select"], ["Delete track", "delete_track"], ["Delete segments", "delete_segments"]], str(c["action"]), func(v: String) -> void: ts.set_setting("clean", "action", v))
	_button(_flow(clean), "Clean tracks", "wand-sparkles", func() -> void:
		var bad: Array = ts.clean_tracks(int(c["frames"]), float(c["error"]), str(c["action"]))
		_say("%d track%s matched." % [bad.size(), "" if bad.size() == 1 else "s"], false)
	)


# -------------------------------------------------------------------------
# Scene tab
# -------------------------------------------------------------------------

func _build_scene(ts) -> void:
	var sel: Array = ts.selected.duplicate()
	var solved := 0
	for id in sel:
		if ts.bundle_position(str(id)) != null:
			solved += 1
	var orient := _section("Orientation", "Select solved tracks in the clip view (Multi selects several), then set the floor, origin, axis and scale. %d selected, %d solved." % [sel.size(), solved])
	var no_solve: bool = not ts.has_solve()
	var flow := _flow(orient)
	_button(flow, "Floor", "grid-3x3", func() -> void: _orient(ts.set_floor(sel)), false, no_solve or solved < 3)
	_button(flow, "Wall", "square", func() -> void: _orient(ts.set_wall(sel)), false, no_solve or solved < 3)
	_button(flow, "Origin", "circle-dot", func() -> void: _orient(ts.set_origin(sel)), false, no_solve or solved < 1)
	_button(flow, "X axis", "arrow-up-right", func() -> void: _orient(ts.set_axis(ts.active, "x")), false, no_solve or ts.active == "")
	_button(flow, "Y axis", "arrow-up-right", func() -> void: _orient(ts.set_axis(ts.active, "y")), false, no_solve or ts.active == "")
	_num(orient, "Distance", _scale_distance, 0.0001, 100000, 0.01, "m", func(v: float) -> void: _scale_distance = v)
	var sf := _flow(orient)
	_button(sf, "Set scale", "scale-3d", func() -> void: _orient(ts.set_scale(sel, _scale_distance)), false, no_solve or solved != 2)
	_button(sf, "Reset", "rotate-ccw", func() -> void: ts.reset_orientation(), false, no_solve)
	_caption(orient, "Floor: 3 or more tracks on the ground (the first becomes the origin, the second sets +X). Scale: exactly 2 tracks a known distance apart.")

	var scene := _section("Tracking scene", "Creates or refreshes the Tracked Camera (one key per solved frame, the solved field of view), the bundles as empties in a Tracking group, matches the scene frame rate and length to the clip and shows the clip as the viewport reference.")
	_toggle(scene, "Bundles as empties", bool(ts.settings["scene"].get("bundles", true)), func(on: bool) -> void: ts.set_setting("scene", "bundles", on))
	_button(_flow(scene), "Set up tracking scene", "clapperboard", setup_scene, true, no_solve)


func _orient(ok: bool) -> void:
	var ts = tracking()
	if not ok and ts != null:
		_say(ts.last_error, true)


func setup_scene() -> Dictionary:
	var ts = tracking()
	if ts == null:
		return {"ok": false}
	var made: Dictionary = ts.setup_scene()
	if bool(made.get("ok", false)):
		_say("Tracked camera set up with %d keys and %d bundles." % [int(made.get("keys", 0)), int(made.get("bundles", 0))], false)
	else:
		_say(ts.last_error, true)
	return made


# -------------------------------------------------------------------------
# Keys (desktop): Blender's clip editor shortcuts where they make sense.
# -------------------------------------------------------------------------

func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed:
		return
	var ctrl := key.ctrl_pressed or key.meta_pressed
	# Undo, redo and save go to the editor.
	if ctrl and key.keycode in [KEY_Z, KEY_Y, KEY_S]:
		return
	var handled := true
	match key.keycode:
		KEY_LEFT:
			if key.alt_pressed:
				track_selected(-1, false)
			else:
				step_frame(-1)
		KEY_RIGHT:
			if key.alt_pressed:
				track_selected(1, false)
			else:
				step_frame(1)
		KEY_T:
			if ctrl:
				track_selected(-1 if key.shift_pressed else 1, true)
		KEY_A:
			var ts = tracking()
			if ts != null:
				ts.select_all(not key.alt_pressed)
		KEY_DELETE, KEY_X:
			var ts2 = tracking()
			if ts2 != null and not ts2.selected.is_empty():
				_confirm_delete(ts2.selected.duplicate())
		KEY_SPACE:
			toggle_play()
		KEY_HOME:
			set_frame(0)
		KEY_END:
			set_frame(int(_scrub.max_value))
		KEY_ESCAPE:
			if _job != null:
				cancel_job()
			else:
				close()
		_:
			pass
	if handled:
		get_viewport().set_input_as_handled()
