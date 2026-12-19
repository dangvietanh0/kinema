extends Control
## Editor workspace.
##
## One stage-first shell for every workspace: a top bar, the current
## workspace's context row, the stage, and the transport (or the Animate pane).
## The scene tree, inspector, rig and shading surfaces share one workspace
## panel, reserved on wide windows and floating on narrow ones.
##
## The document owns all scene and animation state. This script only presents
## it and routes user intent; every mutation goes through Document so undo,
## autosave and serialization stay in one place.

signal exit_requested
## Emitted when the workbench arrangement changes, including when Main
## resolves a different mode for the same preference.
signal layout_mode_changed(mode: String)
signal workspace_changed(id: String)

const DocumentScript = preload("res://src/core/document.gd")
const RenderExport = preload("res://src/core/render_export.gd")
const EditorViewScript = preload("res://src/viewport/editor_view.gd")
const OutlinerPanelScene = preload("res://src/ui/scenes/outliner_panel.tscn")
const InspectorPanelScene = preload("res://src/ui/scenes/inspector_panel.tscn")
const SavedGraphsPanelScene = preload("res://src/ui/scenes/saved_graphs_panel.tscn")
const RigPanelScene = preload("res://src/ui/scenes/rig_panel.tscn")
const RenderPanelScene = preload("res://src/ui/scenes/render_panel.tscn")
const MenuPanelScene = preload("res://src/ui/scenes/menu_panel.tscn")
const TimelineHeaderScene = preload("res://src/ui/scenes/timeline_header.tscn")
const TimelineScript = preload("res://src/ui/timeline.gd")
const TrackingWorkspaceScript = preload("res://src/ui/tracking/tracking_workspace.gd")
const StorageAccess = preload("res://src/core/storage_access.gd")
const OverlayScript = preload("res://src/ui/overlay.gd")
const WorkspaceBarScript = preload("res://src/ui/components/workspace_bar.gd")
const ContextBarScript = preload("res://src/ui/components/context_bar.gd")
const MenuPanelScript = preload("res://src/ui/components/menu_panel.gd")
const StageHostScript = preload("res://src/ui/components/stage_host.gd")
const WorkspacePanelScript = preload("res://src/ui/components/workspace_panel.gd")
const PerfOverlayScript = preload("res://src/ui/components/perf_overlay.gd")
const SettingsPanelScript = preload("res://src/ui/settings_panel.gd")
const InterfaceSheetScript = preload("res://src/ui/interface_sheet.gd")
const LayoutMathScript = preload("res://src/app/layout_math.gd")
const NumberFieldScript = preload("res://src/ui/num_field.gd")
const PoseLibrary = preload("res://src/core/pose_library.gd")
const ScrubBarScript = preload("res://src/ui/scrub_bar.gd")
const RigPanelScript = preload("res://src/ui/rig_panel.gd")
const RigOverlayScript = preload("res://src/ui/rig_overlay.gd")
const Features = preload("res://src/core/features.gd")
const ImportJobScript = preload("res://src/core/import_job.gd")
const VideoReferenceOverlayScript = preload("res://src/ui/video_reference_overlay.gd")
const MediaExportSheetScript = preload("res://src/ui/media_export_sheet.gd")
const MediaImportSheetScript = preload("res://src/ui/media_import_sheet.gd")
const RenderPanelScript = preload("res://src/ui/render_panel.gd")
const ShadingPanelScript = preload("res://src/ui/shading_panel.gd")
const ModelingPanelScript = preload("res://src/ui/modeling_panel.gd")
const MaterialExchangeScript = preload("res://src/core/material_exchange.gd")
const GlbExportScript = preload("res://src/core/glb_export.gd")
const AudioSheetScript = preload("res://src/ui/audio_sheet.gd")
const VideoReferencePanelScript = preload("res://src/ui/video_reference_panel.gd")
const SequenceRendererScript = preload("res://src/core/sequence_renderer.gd")
const CameraExportScript = preload("res://src/core/camera_export.gd")
const AndroidVideo = preload("res://src/core/android_video.gd")
const GifEncoder = preload("res://src/core/gif_encoder.gd")

## The Forward+ risk confirmation is owned here so every surface uses the same
## copy. `Enable risk` is a primary action, not a destructive one.
const RISK_CONFIRM_TITLE := "Enable high-end Forward+ effects?"
const RISK_CONFIRM_BODY := "Prodot Studio will run the real Forward+ feature set. Some Android GPUs crash or overheat with these effects. If the next launch fails to reach the editor, Prodot Studio returns to the mobile-safe profile automatically."
const RISK_CONFIRM_ACTIONS := [
	{"text": "Cancel", "compact": true},
	{"text": "Enable risk", "primary": true, "destructive": false},
]
const RISK_ENABLED_TOAST := "High-end Forward+ effects enabled"
const RISK_RESTORED_TOAST := "Mobile-safe graphics restored"

const AUTOSAVE_SECONDS := 30.0
const SHORT_MAX_HEIGHT := 520.0
## The Scene right column docks at this width; below it the scene tree and the
## inspector share the floating overlay host.
const RIGHT_COLUMN_MIN_WIDTH := 1024.0

## Material swatches are a graphite ramp. The hex field still accepts any
## colour, but the default palette never pulls the workbench off-message.
const COLOR_PALETTE := [
	"#F2F2F2", "#E0E0E0", "#C8C8C8", "#B0B0B0", "#989898", "#808080",
	"#686868", "#505050", "#3A3A3A", "#2A2A2A", "#1B1B1B", "#101010",
	"#D8D8D8", "#BDBDBD", "#A0A0A0", "#7A7A7A", "#4A4A4A", "#202020",
]

## The three workspaces are the shell's top-level mental model. They are
## independent from the layout preset: a phone can show any workspace in
## Compact or Studio, and the choice survives project open. The legacy ids
## (`shading`, `animate`, `rig`, `render`) keep working forever and map onto
## these three.
const CANONICAL_WORKSPACES := ["scene", "graph", "material"]
const WORKSPACES := CANONICAL_WORKSPACES
const LEGACY_WORKSPACES := {
	"shading": "material",
	"animate": "scene",
	"rig": "scene",
	"render": "scene",
}
const WORKSPACE_LABELS := {
	"scene": "Scene", "graph": "Graph", "material": "Material",
}

## Task 14's graph-specific edit reasons (no Task 11 resolver equivalent).
const GRAPH_EDIT_STALE := "The edited segment is no longer selected."
const GRAPH_EDIT_BAKED := "Baked segments carry keys. Convert to cubic before saving."

var doc: DocumentScript = null

var _project_meta: Dictionary = {}
var _layout: VBoxContainer
var _workspace_bar: PanelContainer
var _context_bar: PanelContainer
var _transport_bar: PanelContainer
var _workspace_host: Control
var _scene_workspace: Control
var _graph_workspace: Control
var _graph_edit_id := ""
var _graph_edit_name := ""
var _graph_edit_target: Dictionary = {}
var _material_workspace: Control
var _floating_layer: Control
var _menus: Control
var _rig_float: PanelContainer
var _render_float: PanelContainer
## Motion tracking (beta) workspace, created on first open.
var _tracking_workspace: Control = null
## Work to redo once the user comes back from the All files access settings
## page with the permission on (an import of a /sdcard/... path).
var _pending_storage_retry: Callable = Callable()
var _storage_request_open := false
var _timeline_panel: PanelContainer
var _timeline_expanded := false
var _instrumentation: PanelContainer
var _instrumentation_label: Label
var _instrumentation_visible := false
var _project_menu: Control
var _view_menu: Control
var _rig_axis_menu: Control
var _light_menu: Control
var _physics_menu: Control
var _camera_menu: Control

var _main: HBoxContainer
var _stage_host: Control
var _workspace_panel: Control
var _workspace_panel_open := false
var _graph_picker: Control = null
var _graph_picker_open := false
var _graph_picker_target: Dictionary = {}
var _graph_picker_previous_content: Control = null
var _graph_picker_previous_mode := 0
var _graph_picker_previous_title := ""
var _graph_picker_previous_badge := ""
var _viewport_host: Control
var _view: Control
var _perf_overlay: PanelContainer
var _rig_overlay: Control
var _rig_mode := false
## The import currently running behind the progress sheet, if any.
var _import_job = null
## Tests run imports inline; the app runs them on a worker thread.
var import_threaded := true
var _video_overlay: Control
var _timeline: VBoxContainer
var _duration_confirm_pending := -1.0
var _outliner_panel: PanelContainer
var _inspector_panel: PanelContainer
var _outliner: VBoxContainer
var _inspector: VBoxContainer
var _rig_frame: PanelContainer
var _rig_panel: VBoxContainer
var _shading_panel: VBoxContainer
var _render_panel: VBoxContainer
var _modeling_panel: Control
var _studio_mode := "animate"  # "animate" | "model"
var _tool_rail: Control
var _contextual_strip: Control
var _tool_context_key := "__init__"
var _drawer_pinned := false
var _drawer_tab := "outliner"
var _overlay: Control
var _autosave: Timer

var _tool := "select"
var _short := false
var _fit_percent := 100.0
var _fit_user_scale_enabled := true
var _fit_clamped := false
var layout_info: Dictionary = {}
var _layout_preset := "studio"
var _workspace := "scene"
var _context_workspace := ""
var _closing := false
var _last_save_auto := false

## Two-clock rule bookkeeping: while a sequence runs, the last clip-local
## playhead seen on `.playback_changed` is kept here so the clip transport can
## return to it when the sequence stops.
var _sequence_was_playing := false
var _clip_time_before_sequence := 0.0
var _restoring_clip := false

var _media_busy := false
var _media_cancel := false
var _media_export: Control
var _pending_glb_options: Dictionary = {}

var _color_sheet_active := false
var _color_id := ""
var _color_target: Dictionary = {}
var _color_property := ""
var _color_value := Color(0.6, 0.6, 0.6)
var _color_commit := Callable()
var _color_preview: PanelContainer
var _color_preview_label: Label
var _color_hex: LineEdit
var _color_rgb: Array = []
var _color_updating := false

var _time_frame_field: LineEdit
var _time_seconds_field: LineEdit
var _time_error: Label

var _settings_duration_field
var _settings_fps_field
var _settings_linear: Button
var _settings_cubic: Button
var _settings_interp := "linear"

var _pending_still: Image = null
var _pending_zip := ""
var _last_render_path := ""
var _render_resolution := 1920
var _render_msaa := Viewport.MSAA_4X
var _sequence_resolution := 1080
var _sequence_msaa := Viewport.MSAA_2X
var _render_busy := false
var _render_progress: ProgressBar
var _render_status: Label
var _render_sequence_button: Button
var _render_still_button: Button
var _render_save_button: Button
var _preset_buttons: Array[Button] = []
var _renderer_pending := ""
var _settings_panel: Control = null
var _interface_sheet: Control = null
## The material library and editor sheets, kept for smoke/test inspection.
var _material_sheet: Control = null
var _material_editor_sheet: Control = null
## Real-time render preview. The viewport plays the document at full quality
## with editing chrome removed; this flag owns the editor-side lifecycle.
var _render_mode := false
var _render_hud: PanelContainer = null
var _render_play_button: Button = null
var _render_time_label: Label = null
var _render_saved_time := 0.0
var _render_was_playing := false
var _render_ui_state: Dictionary = {}
## Look-through is the document camera's view. The view owns the camera and
## chrome; the editor owns header visibility and Android back precedence.
var _look_through := false
var _look_camera_id := ""
var _look_perf_was_visible := false

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	clip_contents = true
	theme = Kit.theme
	_bind_shell()
	_host_context_bar()
	var touch := DisplayServer.is_touchscreen_available()
	if _context_bar != null:
		_context_bar.set_touch_mode(touch)
	if _workspace_bar != null:
		_workspace_bar.set_touch_mode(touch)
	if _rig_float != null and _rig_float.has_method("set_touch_mode"):
		_rig_float.set_touch_mode(touch)
	if _render_float != null and _render_float.has_method("set_touch_mode"):
		_render_float.set_touch_mode(touch)
	_build_body()
	_build_transport_bar()
	_build_instrumentation()
	_build_workspace_panel()
	_build_render_hud()
	_apply_collapsed_sections()
	_apply_hidden_sections()

	_overlay.modal_closed.connect(_on_modal_closed)
	_overlay.modal_opened.connect(_on_modal_opened)
	_overlay.set_toast_anchor(_viewport_host)

	# The shell menus are persistent nodes so their rows and scrim do not have
	# to be rebuilt on every open. They paint above the workbench and below the
	# modal overlay (z 100).
	_project_menu = MenuPanelScene.instantiate()
	_project_menu.name = "ProjectMenu"
	_project_menu.row_selected.connect(_on_project_menu_row)
	_menus.add_child(_project_menu)

	_view_menu = MenuPanelScene.instantiate()
	_view_menu.name = "ViewMenu"
	_view_menu.row_selected.connect(_on_view_menu_row)
	_menus.add_child(_view_menu)
	_rig_axis_menu = MenuPanelScene.instantiate()
	_rig_axis_menu.name = "RigAxisMenu"
	_rig_axis_menu.row_selected.connect(_on_rig_axis_menu_row)
	_menus.add_child(_rig_axis_menu)
	_light_menu = MenuPanelScene.instantiate()
	_light_menu.name = "LightMenu"
	_light_menu.row_selected.connect(_on_light_menu_row)
	_menus.add_child(_light_menu)
	_physics_menu = MenuPanelScene.instantiate()
	_physics_menu.name = "PhysicsMenu"
	_physics_menu.row_selected.connect(_on_physics_menu_row)
	_menus.add_child(_physics_menu)
	_camera_menu = MenuPanelScene.instantiate()
	_camera_menu.name = "CameraMenu"
	_camera_menu.row_selected.connect(_on_camera_menu_row)
	_menus.add_child(_camera_menu)

	if _floating_layer != null and not _floating_layer.resized.is_connected(_sync_float_safe_rects):
		_floating_layer.resized.connect(_sync_float_safe_rects)
	if _scene_workspace != null and _scene_workspace.body() != null \
			and not _scene_workspace.body().resized.is_connected(_sync_float_safe_rects):
		_scene_workspace.body().resized.connect(_sync_float_safe_rects)

	_autosave = Timer.new()
	_autosave.wait_time = _autosave_seconds()
	_autosave.autostart = _autosave.wait_time > 0.0
	_autosave.timeout.connect(_on_autosave)
	add_child(_autosave)

	Perf.sample_updated.connect(_on_perf_sample)
	workspace_changed.connect(_on_workspace_changed)
	_apply_editor_preferences()
	_apply_perf_preferences()

	resized.connect(_on_resized)
	call_deferred("_apply_shell")
	call_deferred("_report_render_crash")


## One notice per launch when the previous launch stopped mid-render.
func _report_render_crash() -> void:
	if Gfx == null or Gfx.last_render_crash == "" or _overlay == null or not _overlay.has_method("toast"):
		return
	var text := "The last %s stopped unexpectedly." % Gfx.last_render_crash
	if Gfx.risk_last_error != "" and not Gfx.risk_enabled:
		text += " High-end effects were turned off."
	_overlay.toast(text, "triangle-alert", Kit.WARNING)
	Gfx.last_render_crash = ""

# -------------------------------------------------------------------------
# Construction
# -------------------------------------------------------------------------

## Resolves the static chrome authored in `editor.tscn` and connects its
## intent signals. Nothing here creates a second bar or a second switch.
func _bind_shell() -> void:
	_layout = get_node_or_null("%Layout") as VBoxContainer
	_workspace_bar = get_node_or_null("%WorkspaceBar") as PanelContainer
	_context_bar = get_node_or_null("%ContextBar") as PanelContainer
	_workspace_host = get_node_or_null("%WorkspaceHost") as Control
	_scene_workspace = get_node_or_null("%SceneWorkspace") as Control
	_graph_workspace = get_node_or_null("%GraphWorkspace") as Control
	_material_workspace = get_node_or_null("%MaterialWorkspace") as Control
	_instrumentation = get_node_or_null("%Instrumentation") as PanelContainer
	_instrumentation_label = get_node_or_null("%InstrumentationLabel") as Label
	_floating_layer = get_node_or_null("%FloatingLayer") as Control
	_rig_float = get_node_or_null("%RigFloat") as PanelContainer
	_render_float = get_node_or_null("%RenderFloat") as PanelContainer
	_overlay = get_node_or_null("%Overlay") as Control
	_menus = get_node_or_null("%Menus") as Control
	if _overlay != null and _overlay.has_signal("modal_closed") \
			and not _overlay.is_connected("modal_closed", _on_overlay_modal_closed):
		_overlay.modal_closed.connect(_on_overlay_modal_closed)
	if _workspace_bar != null:
		_workspace_bar.action_requested.connect(_on_chrome_action)
		_workspace_bar.workspace_tab_requested.connect(_on_workspace_tab_requested)
		_workspace_bar.camera_exit_requested.connect(_exit_look_through)
	if _context_bar != null:
		_context_bar.action_requested.connect(_on_context_action)
	if _scene_workspace != null \
			and _scene_workspace.has_signal("panel_hidden_changed") \
			and not _scene_workspace.is_connected(
				"panel_hidden_changed", _on_scene_panel_hidden_changed):
		_scene_workspace.connect(
			"panel_hidden_changed", _on_scene_panel_hidden_changed)
	if _scene_workspace != null \
			and _scene_workspace.has_signal("narrow_action_requested") \
			and not _scene_workspace.is_connected("narrow_action_requested", _on_chrome_action):
		_scene_workspace.connect("narrow_action_requested", _on_chrome_action)
	if _scene_workspace != null and _scene_workspace.has_method("tool_rail"):
		_tool_rail = _scene_workspace.call("tool_rail")
		_contextual_strip = _scene_workspace.call("contextual_strip")
		if _tool_rail != null:
			_tool_rail.set_actions([
				{"id": "select", "label": "Select", "icon": "tool-select", "toggle": true},
				{"id": "move", "label": "Move", "icon": "tool-move", "toggle": true},
				{"id": "rotate", "label": "Rotate", "icon": "tool-rotate", "toggle": true},
				{"id": "scale", "label": "Scale", "icon": "tool-scale", "toggle": true},
				{"id": "snap", "label": "Snap keys", "icon": "magnet", "toggle": true},
			])
			if _tool_rail.has_signal("action_requested") and not _tool_rail.is_connected("action_requested", _on_context_action):
				_tool_rail.connect("action_requested", _on_context_action)
		if _contextual_strip != null and _contextual_strip.has_signal("action_requested") \
				and not _contextual_strip.is_connected("action_requested", _on_context_action):
			_contextual_strip.connect("action_requested", _on_context_action)
	if _rig_float != null:
		_rig_float.closed.connect(_on_rig_float_closed)
	if _render_float != null:
		_render_float.closed.connect(_on_render_float_closed)
	if _graph_workspace != null:
		if _graph_workspace.has_signal("context_requested") \
				and not _graph_workspace.is_connected(
					"context_requested", _on_graph_context_requested):
			_graph_workspace.connect("context_requested", _on_graph_context_requested)
		if _graph_workspace.has_signal("panel_state_changed") \
				and not _graph_workspace.is_connected("panel_state_changed", _on_material_panel_state_changed):
			_graph_workspace.connect("panel_state_changed", _on_material_panel_state_changed)
		var library: Control = _graph_workspace.call("saved_graphs_panel")
		if library != null:
			if library.has_signal("rename_requested") \
					and not library.is_connected(
						"rename_requested", _on_graph_rename_requested):
				library.connect("rename_requested", _on_graph_rename_requested)
			if library.has_signal("delete_requested") \
					and not library.is_connected(
						"delete_requested", _on_graph_delete_requested):
				library.connect("delete_requested", _on_graph_delete_requested)
			if library.has_signal("graph_selected") \
					and not library.is_connected(
						"graph_selected", _on_library_graph_selected):
				library.connect("graph_selected", _on_library_graph_selected)
			if library.has_signal("update_requested") \
					and not library.is_connected(
						"update_requested", _on_library_update_requested):
				library.connect("update_requested", _on_library_update_requested)
			if library.has_signal("save_as_requested") \
					and not library.is_connected(
						"save_as_requested", _on_library_save_as_requested):
				library.connect("save_as_requested", _on_library_save_as_requested)
	if _material_workspace != null \
			and _material_workspace.has_signal("panel_state_changed") \
			and not _material_workspace.is_connected(
				"panel_state_changed", _on_material_panel_state_changed):
		_material_workspace.connect(
			"panel_state_changed", _on_material_panel_state_changed)

func _host_context_bar() -> void:
	# The authored ContextBar stays in editor.tscn so it remains editable. The
	# shell moves that one instance into the scrolling strip after ready; the
	# parent check keeps a repeated _ready pass idempotent.
	if _context_bar == null or _workspace_bar == null:
		return
	var host: ScrollContainer = _workspace_bar.tool_host()
	if host == null or _context_bar.get_parent() == host:
		return
	var parent := _context_bar.get_parent()
	if parent != null:
		parent.remove_child(_context_bar)
	host.add_child(_context_bar)
	_context_bar.layout_mode = 2
	_context_bar.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_context_bar.size_flags_vertical = Control.SIZE_FILL


func _build_transport_bar() -> void:
	# The shared transport is authored inside the Scene bottom band. The editor
	# only binds its intent; the row is the band's collapsed header.
	_transport_bar = _scene_workspace.transport_bar() if _scene_workspace != null else null
	if _transport_bar == null:
		return
	_transport_bar.play_requested.connect(_on_transport_play)
	_transport_bar.skip_start_requested.connect(_on_transport_skip)
	_transport_bar.time_requested.connect(_open_time_entry_sheet)
	_transport_bar.add_key_requested.connect(_on_transport_add_key)
	_transport_bar.animate_requested.connect(_on_transport_animate)
	_transport_bar.assign_graph_requested.connect(_on_transport_assign_graph)

func _build_instrumentation() -> void:
	if _instrumentation == null:
		return
	var style := Kit.flat_style(Kit.SURFACE_2, 0, Color(0, 0, 0, 0), 0)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 2
	style.content_margin_bottom = 2
	_instrumentation.add_theme_stylebox_override("panel", style)
	if _instrumentation_label == null:
		_instrumentation_label = Kit.mono_label("", 11, Kit.TEXT_MUTED)
		_instrumentation_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_instrumentation.add_child(_instrumentation_label)
	_update_instrumentation()

func _build_body() -> void:
	_stage_host = StageHostScript.new()
	_stage_host.name = "StageHost"
	_stage_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stage_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_stage_host.custom_minimum_size.y = 120
	_stage_host.clip_contents = true
	_scene_workspace.mount_stage(_stage_host)

	_view = EditorViewScript.new()
	_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stage_host.setup(_view)
	# Existing overlay code and tests keep their viewport hook; it is the one
	# real viewport host, now owned by StageHost.
	_viewport_host = _stage_host.view_host()
	_view.set_tool(_tool)
	_view.grid_changed.connect(_on_view_grid_changed)
	_view.look_through_exited.connect(_on_view_look_through_exited)
	_view.set_joystick_enabled(bool(Prefs.get_value("editor.joystick", false)), false)
	_view.joystick_toggled.connect(_on_view_joystick_toggled)

	# The overlay is a sibling of the view so it floats above the 3D surface
	# without becoming part of the viewport's own HUD layout.
	_perf_overlay = PerfOverlayScript.new()
	_viewport_host.add_child(_perf_overlay)

	# Rig mode lives on its own overlay: it draws bones over the image and
	# takes the pointer only while rig mode is engaged.
	_rig_overlay = RigOverlayScript.new()
	_viewport_host.add_child(_rig_overlay)
	_rig_overlay.mode_changed.connect(_on_overlay_mode_changed)

	# The rotoscope layer sits on the preview surface itself: above the 3D
	# texture (which renders behind its parent) and below the HUD layer, so
	# buttons stay on top of the reference image.
	_video_overlay = VideoReferenceOverlayScript.new()
	_view.add_child(_video_overlay)
	_video_overlay.setup(doc, _view)
	if _view._hud_root != null:
		_view.move_child(_video_overlay, _view._hud_root.get_index())

	_build_timeline()
	_build_panel_content()

func _build_timeline() -> void:
	_timeline = TimelineScript.new()
	_timeline.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var authored_header := TimelineHeaderScene.instantiate()
	authored_header.name = "TimelineHeader"
	_timeline.add_child(authored_header)
	_timeline.notice.connect(_on_timeline_notice)
	_timeline.duration_confirmation_requested.connect(_on_timeline_duration_confirmation)
	_timeline.time_entry_requested.connect(_open_time_entry_sheet)
	_timeline.key_info_requested.connect(_open_key_info_sheet)
	_timeline.mode_changed.connect(_on_timeline_mode_changed)
	# The Scene band is permanent, so fold is a shell state: the transport's
	# chevron collapses the whole band. In Graph the same chevron expands or
	# collapses the bottom strip.
	_timeline.close_requested.connect(_on_timeline_close_requested)
	_timeline.segment_selected.connect(_on_timeline_segment_selected)
	_timeline.channel_selected.connect(_on_timeline_channel_selected)
	if _timeline.has_signal("selection_changed") \
			and not _timeline.is_connected("selection_changed",
				_on_timeline_selection_changed):
		_timeline.selection_changed.connect(_on_timeline_selection_changed)
	if _timeline.has_signal("skip_requested") \
			and not _timeline.is_connected("skip_requested",
				_on_timeline_skip_requested):
		_timeline.skip_requested.connect(_on_timeline_skip_requested)
	if _timeline.has_signal("assign_graph_requested") \
			and not _timeline.is_connected("assign_graph_requested",
				_on_timeline_assign_graph_requested):
		_timeline.assign_graph_requested.connect(_on_timeline_assign_graph_requested)
	if _timeline.has_signal("duration_changed") \
			and not _timeline.is_connected("duration_changed",
				_on_timeline_duration_changed):
		_timeline.duration_changed.connect(_on_timeline_duration_changed)
	if _timeline.has_signal("fps_changed") \
			and not _timeline.is_connected("fps_changed",
				_on_timeline_fps_changed):
		_timeline.fps_changed.connect(_on_timeline_fps_changed)
	if _timeline.has_signal("graph_dropped") \
			and not _timeline.is_connected("graph_dropped",
				_on_timeline_graph_dropped):
		_timeline.graph_dropped.connect(_on_timeline_graph_dropped)
	_scene_workspace.mount_timeline(_timeline)
	# One resolver for the whole shell: selection, playhead, nearest, reason.
	# Installing it after the mount means the standalone Timeline fallback is
	# only for callers that never mount it in this editor.
	_timeline.set_assign_state_resolver(Callable(self, "resolve_assign_target"))
	if _graph_workspace != null and _graph_workspace.has_method("bind_timeline"):
		_graph_workspace.call("bind_timeline", _timeline)
	_timeline_panel = _scene_workspace.timeline_band()
	_timeline_expanded = false
	# Scene is a dope sheet. The switch stays available to other workspaces and
	# tests, but the Scene pane never offers it.
	_timeline.set_dope_only(true)
	_timeline.set_mode("dope")
	# Ease/Value/Speed is graph state, unrelated to the Dope/Graph pane tabs.
	var graph: Control = _timeline.segment_graph()
	if graph != null:
		graph.connect("tab_changed", _on_graph_tab_changed)
		graph.call("set_tab", str(Prefs.get_value("editor.graph_tab", "ease")))

## The panel host owns the existing content. The outliner, inspector and rig
## panel keep their signals and state; only their mount point moves.
func _build_panel_content() -> void:
	_outliner_panel = _scene_workspace.outliner_panel()
	_inspector_panel = _scene_workspace.inspector_panel()

	# The wrappers are authored in the Scene workspace. The captured panels are
	# instances, so the scene-tree and property controls keep their full state.
	_outliner = OutlinerPanelScene.instantiate()
	_outliner.name = "Outliner"
	_outliner.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_outliner.add_requested.connect(_open_add_sheet)
	_outliner.collapse_toggled.connect(func(collapsed: bool) -> void:
		_set_section_collapsed("outliner", collapsed)
	)
	if _outliner_panel != null:
		_outliner_panel.add_child(_outliner)

	_inspector = InspectorPanelScene.instantiate()
	_inspector.name = "Inspector"
	_inspector.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_inspector.add_requested.connect(_open_add_sheet)
	_inspector.color_requested.connect(_open_color_sheet)
	_inspector.choose_material_requested.connect(_edit_material_in_shading)
	_inspector.edit_material_requested.connect(_edit_material_in_shading)
	_inspector.look_through_requested.connect(_enter_camera_view)
	_inspector.collapse_toggled.connect(func(collapsed: bool) -> void:
		_set_section_collapsed("inspector", collapsed)
	)
	if _inspector_panel != null:
		_inspector_panel.add_child(_inspector)
	_scene_workspace.register_panels(_outliner, _inspector)
	if not _scene_workspace.timeline_collapse_requested.is_connected(
			_on_timeline_collapse_requested):
		_scene_workspace.timeline_collapse_requested.connect(
			_on_timeline_collapse_requested)

	_rig_frame = PanelContainer.new()
	_rig_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_rig_frame.add_theme_stylebox_override("panel", Kit.flat_style(Kit.SURFACE, 0, Color(0, 0, 0, 0), 0))

	_rig_panel = RigPanelScene.instantiate()
	_rig_panel.rig_mode_changed.connect(_on_rig_mode_changed)
	_rig_panel.import_model_requested.connect(_pick_model)
	_rig_frame.add_child(_rig_panel)
	if doc != null:
		_rig_panel.setup(doc)
	if _rig_float != null:
		_rig_float.set_content(_rig_panel)

	# The Material workspace mounts the authored ShadingPanel coordinator. The
	# document arrives with _adopt_document(); setup() runs there so both
	# children build against the live MaterialSystem.
	_shading_panel = _material_workspace.shading_panel() as VBoxContainer \
		if (_material_workspace != null and _material_workspace.has_method("shading_panel")) \
		else null
	if _shading_panel == null:
		_shading_panel = ShadingPanelScript.new()
		_shading_panel.name = "ShadingPanel"
		if _material_workspace != null:
			_material_workspace.mount_content(_shading_panel)
	if not _shading_panel.changed.is_connected(_on_shading_panel_changed):
		_shading_panel.changed.connect(_on_shading_panel_changed)
	if not _shading_panel.delete_requested.is_connected(_confirm_delete_material):
		_shading_panel.delete_requested.connect(_confirm_delete_material)
	if not _shading_panel.color_requested.is_connected(_on_material_color_requested):
		_shading_panel.color_requested.connect(_on_material_color_requested)
	if _shading_panel.has_signal("target_picked") \
			and not _shading_panel.is_connected("target_picked", _on_shading_target_picked):
		_shading_panel.connect("target_picked", _on_shading_target_picked)
	if _shading_panel.has_signal("library_expanded_changed") \
			and not _shading_panel.is_connected("library_expanded_changed", _on_material_library_expanded_changed):
		_shading_panel.connect("library_expanded_changed", _on_material_library_expanded_changed)
	if _shading_panel.has_signal("import_material_requested") \
			and not _shading_panel.is_connected("import_material_requested", _pick_import_material):
		_shading_panel.connect("import_material_requested", _pick_import_material)
	if _shading_panel.has_signal("export_material_requested") \
			and not _shading_panel.is_connected("export_material_requested", _pick_export_material):
		_shading_panel.connect("export_material_requested", _pick_export_material)

	_render_panel = RenderPanelScene.instantiate()
	_render_panel.setup(doc, _view)
	_render_panel.export_requested.connect(_export_glb)
	_render_panel.tab_changed.connect(func(_tab: String) -> void:
		if _workspace == "scene" and _render_float != null and _render_float.visible:
			_render_float.set_badge(_render_panel.current_output())
	)
	_media_export = _render_panel.media_sheet()
	_media_export.export_requested.connect(_run_media_export)
	_media_export.cancel_requested.connect(func() -> void: _media_cancel = true)
	if _render_float != null:
		_render_float.set_content(_render_panel)
		if _render_float.has_method("add_header_action"):
			var preview_btn: Button = _render_float.call(
				"add_header_action", "render_preview", "clapperboard",
				"Live viewport render preview", true)
			if preview_btn != null and not preview_btn.pressed.is_connected(_on_render_preview_header_pressed):
				preview_btn.pressed.connect(_on_render_preview_header_pressed)

func _build_workspace_panel() -> void:
	# The overlay host is authored in the Scene workspace; the editor only
	# binds its intent and gives it the content the user opens.
	_workspace_panel = _scene_workspace.workspace_panel()
	if _workspace_panel == null:
		return
	_workspace_panel.setup("Panel", 0.0)
	_workspace_panel.closed.connect(_on_workspace_panel_closed)
	if _workspace_panel.has_signal("tab_requested") and not _workspace_panel.is_connected("tab_requested", _on_drawer_tab_requested):
		_workspace_panel.connect("tab_requested", _on_drawer_tab_requested)
	if _workspace_panel.has_signal("pin_toggled") and not _workspace_panel.is_connected("pin_toggled", set_drawer_pinned):
		_workspace_panel.connect("pin_toggled", set_drawer_pinned)

func _build_render_hud() -> void:
	_render_hud = PanelContainer.new()
	_render_hud.name = "RenderTransport"
	_render_hud.visible = false
	_render_hud.z_index = 50
	_render_hud.anchor_left = 0.5
	_render_hud.anchor_right = 0.5
	_render_hud.anchor_top = 1.0
	_render_hud.anchor_bottom = 1.0
	_render_hud.offset_bottom = -24.0
	_render_hud.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_render_hud.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var style := Kit.flat_style(Kit.SURFACE, Kit.R_FLOAT, Color(0, 0, 0, 0), 0)
	style.content_margin_left = 10
	style.content_margin_right = 10
	style.content_margin_top = 6
	style.content_margin_bottom = 6
	_render_hud.add_theme_stylebox_override("panel", style)
	add_child(_render_hud)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	_render_hud.add_child(row)

	var live := Kit.section_label("Render")
	live.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(live)
	var spacer_l := Control.new()
	spacer_l.custom_minimum_size.x = 8
	row.add_child(spacer_l)

	_render_time_label = Kit.mono_label("00:00:00", 13, Kit.TEXT)
	_render_time_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_render_time_label.custom_minimum_size.x = 88
	row.add_child(_render_time_label)

	_render_play_button = Kit.icon_button("pause", "Pause the render preview", 44, 20)
	_render_play_button.add_theme_color_override("icon_normal_color", Kit.TIME_BRIGHT)
	_render_play_button.add_theme_color_override("icon_pressed_color", Kit.FOCUS_BRIGHT)
	_render_play_button.pressed.connect(_toggle_render_playback)
	row.add_child(_render_play_button)

	var restart: Button = Kit.icon_button("restart", "Restart from the first frame", 44, 20)
	restart.pressed.connect(_restart_render_playback)
	row.add_child(restart)

	var spacer_r := Control.new()
	spacer_r.custom_minimum_size.x = 8
	row.add_child(spacer_r)

	var exit: Button = Kit.icon_button("x", "Exit render preview", 44, 20)
	exit.pressed.connect(_exit_render_mode)
	row.add_child(exit)


# -------------------------------------------------------------------------
# Documents
# -------------------------------------------------------------------------

## Applies a resolved layout result from Main: the workbench arrangement and
## the interface fit. Main owns the resolution; the editor only presents it.
func apply_layout(layout: Dictionary) -> void:
	layout_info = layout
	# Main already knows the mode it resolved, so this path never notifies it.
	_apply_layout_mode(str(layout.get("mode", "studio")), false)
	apply_fit_info(
		float(layout.get("fit_percent", 100.0)),
		bool(layout.get("user_scale_enabled", true)),
		bool(layout.get("clamped", false))
	)


func layout_mode() -> String:
	return _layout_preset


func workspace() -> String:
	return _workspace


## Switches the workspace and, unless asked otherwise, remembers it for the
## next project open. An unknown id falls back to Scene rather than leaving the
## shell on a surface that does not exist. The legacy ids (`shading`,
## `animate`, `rig`, `render`) are accepted forever and carry their old
## behaviour: `animate` expands the Scene timeline, `rig`/`render` open the
## matching float over Scene.
func set_workspace(id: String, persist := true) -> void:
	var next := id if id in CANONICAL_WORKSPACES else str(LEGACY_WORKSPACES.get(id, "scene"))
	if persist:
		Prefs.set_value("ui.workspace", next)
		Prefs.set_value("editor.workspace", next)
	var leaving_scene := _workspace == "scene" and next != "scene"
	var changed := next != _workspace
	if leaving_scene:
		close_graph_picker()
		_workspace_panel_open = false
		_hide_workspace_panel()
		close_rig_float()
		close_render_float()
	_workspace = next
	if changed and next == "scene" and _timeline != null:
		# Scene is a dope sheet; entering it never inherits the Graph pane mode.
		_timeline.set_dope_only(true)
		_timeline.set_mode("dope")
	if _workspace_bar != null:
		_workspace_bar.set_workspace(next)
	if changed:
		workspace_changed.emit(next)
	if id == "animate":
		_set_timeline_expanded(true)
	elif id == "rig":
		open_rig_float()
	elif id == "render":
		open_render_float()
	_update_header()
	call_deferred("_apply_shell")


func _on_workspace_tab_requested(id: String) -> void:
	set_workspace(id)


func _on_workspace_changed(_id: String) -> void:
	_update_header()
	_update_rig_badge()
	if _workspace == "material":
		_sync_shading_target()
	_sync_graph_edit_state()


## The context row follows the visible surface, not only the workspace. An open
## Rig or Render float takes the row while it is live over Scene.
func _context_key() -> String:
	if _workspace != "scene":
		return _workspace
	if _rig_float != null and _rig_float.is_open():
		return "rig"
	if _render_float != null and _render_float.is_open():
		return "render"
	if _studio_mode == "model":
		return "model"
	return "scene"


func tool_rail() -> Control:
	return _tool_rail


func contextual_strip() -> Control:
	return _contextual_strip


func drawer_pinned() -> bool:
	return _drawer_pinned


func set_drawer_pinned(pinned: bool) -> void:
	var next := pinned and size.x >= RIGHT_COLUMN_MIN_WIDTH
	if _drawer_pinned == next:
		return
	_drawer_pinned = next
	if _drawer_pinned:
		_workspace_panel_open = false
		_hide_workspace_panel()
		_workspace_panel.set_content(null)
		if _scene_workspace != null:
			_scene_workspace.set_panel_hidden("outliner", false, false)
			_scene_workspace.set_panel_hidden("inspector", false, false)
	else:
		if _scene_workspace != null:
			_scene_workspace.set_panel_hidden("outliner", true, false)
			_scene_workspace.set_panel_hidden("inspector", true, false)
	_apply_shell()


func _on_drawer_tab_requested(tab_id: String) -> void:
	if tab_id != "outliner" and tab_id != "inspector":
		return
	_drawer_tab = tab_id
	_scene_workspace.toggle_panel(tab_id)
	# toggle_panel closes if already showing; if switching tabs we always want it open
	var target: PanelContainer = _outliner_panel if tab_id == "outliner" else _inspector_panel
	if _workspace_panel != null and _workspace_panel.content() != target:
		_scene_workspace.toggle_panel(tab_id)
	_workspace_panel_open = _workspace_panel != null and _workspace_panel.mode() == WorkspacePanelScript.Mode.OVERLAY
	_apply_shell()


func set_studio_mode(mode: String) -> void:
	var next := "model" if mode == "model" else "animate"
	if _studio_mode == next:
		return
	_studio_mode = next
	if next == "model":
		if doc != null and doc.is_playing:
			doc.pause()
		if _rig_float != null:
			_rig_float.close()
		if _render_float != null:
			_render_float.close()
		_ensure_modeling_panel()
		# Keep the viewport clear on entering Model mode: ContextualStrip exposes
		# Vert/Edge/Face and Extrude/Inset/Bevel/Subdiv directly; the Tools
		# drawer opens on demand when the user wants numeric fields/Mirror/Smooth.
		if not _drawer_pinned and _workspace_panel != null:
			_workspace_panel_open = false
			_hide_workspace_panel()
	else:
		if _workspace_panel != null and _workspace_panel.content() == _modeling_panel:
			_workspace_panel_open = false
			_hide_workspace_panel()
			_workspace_panel.set_content(null)
	if _view != null and _view.has_method("set_modeling_mode"):
		_view.call("set_modeling_mode", next == "model")
	_context_workspace = ""
	_tool_context_key = "__init__"
	_apply_shell()


func studio_mode() -> String:
	return _studio_mode


func modeling_panel() -> Control:
	_ensure_modeling_panel()
	return _modeling_panel


func _ensure_modeling_panel() -> void:
	if _modeling_panel != null and is_instance_valid(_modeling_panel):
		return
	_modeling_panel = ModelingPanelScript.new()
	_modeling_panel.name = "ModelingPanel"
	_modeling_panel.call("setup", doc, _view)
	_modeling_panel.connect("exit_modeling_requested", func() -> void:
		set_studio_mode("animate")
	)


func _set_timeline_expanded(expanded: bool) -> void:
	_timeline_expanded = expanded
	if _scene_workspace != null:
		_scene_workspace.set_timeline_expanded(expanded)
	if _timeline_panel != null:
		_timeline_panel.visible = _workspace == "scene"
	_context_workspace = ""
	call_deferred("_apply_shell")


func _float_safe_rect() -> Rect2:
	var layer_size := _floating_layer.size if _floating_layer != null else size
	if layer_size.x <= 0.0 or layer_size.y <= 0.0:
		layer_size = size
	var top := 0.0
	if _workspace_bar != null and _workspace_bar.visible:
		top = maxf(44.0, _workspace_bar.size.y) + float(Kit.GUTTER)
	var bottom := layer_size.y
	if _scene_workspace != null and _scene_workspace.timeline_band() != null \
			and _scene_workspace.timeline_band().visible:
		var band_h := maxf(44.0, _scene_workspace.timeline_band().custom_minimum_size.y)
		if _scene_workspace.timeline_band().size.y > 0.0:
			band_h = _scene_workspace.timeline_band().size.y
		bottom = maxf(top + 44.0, layer_size.y - band_h - float(Kit.GUTTER))
	return Rect2(0.0, top, layer_size.x, maxf(44.0, bottom - top))


func _sync_float_safe_rects() -> void:
	var safe := _float_safe_rect()
	if _rig_float != null and _rig_float.has_method("set_safe_rect"):
		_rig_float.set_safe_rect(safe)
	if _render_float != null and _render_float.has_method("set_safe_rect"):
		_render_float.set_safe_rect(safe)


## Motion tracking (beta): the full-screen tracking workspace. It sits
## above the workbench and below the overlay, so sheets, prompts and toasts
## still show over it.
func open_tracking_workspace() -> bool:
	if doc == null:
		return false
	if not Features.motion_tracking_enabled():
		if _overlay != null:
			_overlay.toast(Features.MOTION_TRACKING_OFF_MESSAGE, "sparkles", Kit.WARNING)
		return false
	_close_menus()
	if _tracking_workspace == null:
		_tracking_workspace = TrackingWorkspaceScript.new()
		add_child(_tracking_workspace)
		_tracking_workspace.add_to_group("runtime_only")
		_tracking_workspace.closed.connect(_on_tracking_workspace_closed)
	if _overlay != null and _overlay.get_parent() == self:
		move_child(_tracking_workspace, _overlay.get_index())
	_tracking_workspace.setup(self, doc)
	_tracking_workspace.open()
	# The workbench is fully covered: stop drawing the 3D viewport behind it.
	if _view != null and _view.has_method("set_external_pause"):
		_view.set_external_pause(true)
	Diag.note("ui", "tracking workspace opened")
	return true


func _on_tracking_workspace_closed() -> void:
	if _view != null and _view.has_method("set_external_pause"):
		_view.set_external_pause(false)


func close_tracking_workspace() -> void:
	if _tracking_workspace != null and _tracking_workspace.is_open():
		_tracking_workspace.close()


func tracking_workspace() -> Control:
	return _tracking_workspace


func open_rig_float() -> void:
	if _rig_float == null:
		return
	_close_menus()
	close_render_float()
	if _rig_panel != null:
		_rig_float.set_content(_rig_panel)
	_sync_float_safe_rects()
	_update_rig_badge()
	_rig_float.open()
	_context_workspace = ""
	_sync_context_actions(true)


func close_rig_float() -> void:
	if _rig_float != null and _rig_float.is_open():
		_rig_float.close()


func open_render_float() -> void:
	if _render_float == null:
		return
	_close_menus()
	close_rig_float()
	if _render_panel != null:
		_render_float.set_content(_render_panel)
		_render_float.set_badge(_render_panel.current_output())
	_sync_float_safe_rects()
	_render_float.open()
	_context_workspace = ""
	_sync_context_actions(true)


func close_render_float() -> void:
	if _render_float != null and _render_float.is_open():
		_render_float.close()


func _has_open_menu() -> bool:
	if _menus == null:
		return false
	for child in _menus.get_children():
		if child.has_method("is_open") and bool(child.call("is_open")):
			return true
	return false


## Floats use a higher z-index than menus, so a menu left open would paint
## beneath the float. Every float-open path closes the menu layer first.
func _close_menus() -> void:
	if _menus == null:
		return
	for child in _menus.get_children():
		if child.has_method("close"):
			child.close()


func _on_rig_float_closed() -> void:
	_context_workspace = ""
	call_deferred("_apply_shell")


func _on_render_float_closed() -> void:
	_context_workspace = ""
	call_deferred("_apply_shell")


# -------------------------------------------------------------------------
# Context row
# -------------------------------------------------------------------------

func _act(id: String, label: String, icon: String, priority: int,
		text := false, toggle := false, width := 0.0, group := "",
		trailing_icon := "") -> Dictionary:
	return {
		"id": id,
		"label": label,
		"icon": icon,
		"priority": priority,
		"text": text,
		"toggle": toggle,
		"menu": [],
		"disabled_reason": "",
		"width": width,
		"group": group,
		"trailing_icon": trailing_icon,
	}


func _context_actions(id: String) -> Array:
	match id:
		"scene", "model", "rig", "render":
			# Scene/Model/Rig/Render use the compact WorkspaceBar toggles + left
			# ToolRail + horizontal ContextualStrip instead of a 21-item top scroll.
			return []
		"graph":
			return [
				_act("channel", "Channel", "", 100, true, false, 0.0, "", "chevron-down"),
				_act("component", "Component", "", 95, true, false, 0.0, "", "chevron-down"),
				_act("ease", "Ease", "", 90, true, false, 60.0, "graph_tab"),
				_act("value", "Value", "", 85, true, false, 60.0, "graph_tab"),
				_act("speed", "Speed", "", 80, true, false, 60.0, "graph_tab"),
				_act("add_key", "Add key", "diamond-plus", 75),
				_act("save_graph", "Save graph", "sparkles", 70),
				_act("fit", "Fit", "focus", 65),
				_act("tracks", "Tracks", "layers", 60, false, true),
				_act("graphs", "Graphs", "chart-spline", 55, false, true),
			]
		"material":
			return [
				_act("assign", "Assign", "check", 100, true),
				_act("material_new", "New", "plus", 90),
				_act("panel", "Materials panel", "palette", 70, false, true),
			]
		"animate":
			return [
				_act("select", "Select", "tool-select", 100, false, true),
				_act("move", "Move", "tool-move", 95, false, true),
				_act("rotate", "Rotate", "tool-rotate", 90, false, true),
				_act("scale", "Scale", "tool-scale", 85, false, true),
				_act("dope", "Dope", "", 80, true, false, 60.0, "timeline_mode"),
				_act("graph", "Graph", "", 75, true, false, 60.0, "timeline_mode"),
				_act("fit", "Fit", "focus", 70),
				_act("stage_toggle", "Timeline", "panel-bottom", 65, true, true),
			]
	return []


func _resolve_tool_context() -> String:
	if _workspace != "scene" or _look_through or _render_mode:
		return ""
	if _studio_mode == "model":
		return "model"
	if _rig_float != null and _rig_float.is_open():
		return "rig"
	if doc != null:
		var sel_ids: Array = doc.get_selected_ids()
		if sel_ids.size() > 1:
			return "multi"
		if doc.selected_id != "":
			var obj: Dictionary = doc.get_selected_object()
			var kind := str(obj.get("kind", ""))
			if kind == "group":
				return "group"
			if kind == "camera":
				return "camera"
			if kind == "light":
				return "light"
			var pcfg: Variant = obj.get("physics", {})
			var phys_on := pcfg is Dictionary and bool((pcfg as Dictionary).get("enabled", false))
			if kind in ["particle", "cloth", "force_field"] or phys_on:
				return "physics"
			return "object"
	if _timeline_expanded:
		return "timeline"
	return ""


func _contextual_actions_for(ctx: String) -> Array:
	var out: Array = []
	match ctx:
		"model":
			out = [
				_act("model_obj", "Obj", "", 100, true, true, 54.0, "model_sel"),
				_act("model_vert", "Vert", "", 98, true, true, 54.0, "model_sel"),
				_act("model_edge", "Edge", "", 96, true, true, 54.0, "model_sel"),
				_act("model_face", "Face", "", 94, true, true, 54.0, "model_sel"),
				_act("model_extrude", "Extrude", "", 90, true, false, 68.0),
				_act("model_inset", "Inset", "", 88, true, false, 56.0),
				_act("model_bevel", "Bevel", "", 86, true, false, 56.0),
				_act("model_subdivide", "Subdiv", "", 84, true, false, 62.0),
				_act("modeling_panel", "Tools", "sliders-horizontal", 80, false, true),
				_act("animate_mode", "Done", "check", 75, true, false, 64.0),
			]
		"rig":
			out = [
				_act("pose", "Pose", "", 100, true, true, 58.0, "rig_mode"),
				_act("edit", "Edit", "", 96, true, true, 54.0, "rig_mode"),
				_act("rig_rotate", "Rotate", "tool-rotate", 92, false, true),
				_act("rig_move", "Move", "tool-move", 90, false, true),
				_act("rig_axis", "Free", "", 86, true, false, 56.0),
				_act("rig_add", "Bone", "plus", 82, true, false, 70.0),
				_act("rig_reset", "Reset", "rotate-ccw", 78),
				_act("rig_done", "Done", "check", 74, true, false, 64.0),
			]
		"multi":
			out = [
				_act("group", "Group", "layers", 100, true, false, 76.0),
				_act("duplicate", "Duplicate", "copy", 90),
				_act("delete", "Delete", "trash-2", 80),
				_act("frame", "Frame", "focus", 70),
			]
		"group":
			out = [
				_act("ungroup", "Ungroup", "package-open", 100, true, false, 88.0),
				_act("duplicate", "Duplicate", "copy", 90),
				_act("delete", "Delete", "trash-2", 80),
				_act("frame", "Frame", "focus", 70),
			]
		"camera":
			out = [
				_act("camera_view", "Look", "camera", 100, true, false, 72.0),
				_act("duplicate", "Duplicate", "copy", 90),
				_act("delete", "Delete", "trash-2", 80),
				_act("frame", "Frame", "focus", 70),
			]
		"light":
			out = [
				_act("light_props", "Light", "lightbulb", 100, true, false, 74.0),
				_act("duplicate", "Duplicate", "copy", 90),
				_act("delete", "Delete", "trash-2", 80),
				_act("frame", "Frame", "focus", 70),
			]
		"physics":
			out = [
				_act("physics_sim", "Sim", "play", 100, true, true, 66.0),
				_act("physics_reset", "Reset", "restart", 92),
				_act("physics_bake", "Bake", "sparkles", 88, true, false, 68.0),
				_act("physics_menu", "Physics", "gauge", 84),
				_act("delete", "Delete", "trash-2", 78),
			]
		"object":
			out = [
				_act("model_mode", "Model", "box", 100, true, false, 74.0),
				_act("rig_open", "Rig", "bone", 94),
				_act("duplicate", "Duplicate", "copy", 90),
				_act("delete", "Delete", "trash-2", 80),
				_act("frame", "Frame", "focus", 70),
			]
	if _timeline_expanded and ctx != "model" and ctx != "rig":
		out.append(_act("clip", "Clip", "film", 62, true, false, 72.0))
		out.append(_act("loop", "Loop", "repeat", 60, false, true))
		out.append(_act("fit", "Fit", "maximize", 58))
		out.append(_act("fps", "30 fps", "", 56, true, false, 64.0))
		out.append(_act("duration", "5 s", "", 54, true, false, 76.0))
	for entry in out:
		if str(entry.get("id", "")) == "delete":
			entry["danger"] = true
	return out


func _sync_context_actions(force := false) -> void:
	if _context_bar == null:
		return
	var key := _context_key()
	if force or _context_workspace != key:
		_context_bar.set_actions(_context_actions(key))
		_context_workspace = key
	_sync_context_state()


## Reads the document and the shell back into the row. It never changes either;
## hidden controls keep their real disabled state for the overflow popup.
func _sync_context_state() -> void:
	_sync_contextual_tools()
	if _context_bar == null:
		return
	for tool in ["select", "move", "rotate", "scale"]:
		_context_bar.set_action_active(tool, _tool == tool)
	var graph_tab := ""
	var graph_panel: Control = _timeline.segment_graph() if _timeline != null else null
	if graph_panel != null and graph_panel.has_method("tab"):
		graph_tab = str(graph_panel.call("tab"))
	if _timeline != null:
		_context_bar.set_action_active("dope", _timeline.mode() == "dope")
	_context_bar.set_action_active("ease", graph_tab == "ease")
	_context_bar.set_action_active("value", graph_tab == "value")
	_context_bar.set_action_active("speed", graph_tab == "speed")
	if _view != null:
		_context_bar.set_action_active("grid", _view.grid_enabled())
	_context_bar.set_action_active("render_preview", _render_mode)
	if _render_float != null and _render_float.has_method("set_header_action_active"):
		_render_float.call("set_header_action_active", "render_preview", _render_mode)
	var panel_mode: int = _workspace_panel.mode() if _workspace_panel != null \
		else WorkspacePanelScript.Mode.HIDDEN
	var panel_overlay: bool = panel_mode == WorkspacePanelScript.Mode.OVERLAY
	var docked: bool = _scene_workspace != null \
		and _scene_workspace.right_column_docked()
	var outliner_visible: bool = _workspace == "scene" and (
		(docked and not _scene_workspace.panel_hidden("outliner"))
		or (not docked and panel_overlay
			and _workspace_panel.content() == _outliner_panel))
	var inspector_visible: bool = _workspace == "scene" and (
		(docked and not _scene_workspace.panel_hidden("inspector"))
		or (not docked and panel_overlay
			and _workspace_panel.content() == _inspector_panel))
	if _workspace_bar != null and _workspace_bar.has_method("set_scene_action_active"):
		_workspace_bar.call("set_scene_action_active", "scene_tree", outliner_visible)
		_workspace_bar.call("set_scene_action_active", "inspector", inspector_visible)
		_workspace_bar.call("set_scene_action_active", "render", _render_float != null and _render_float.is_open())
		_workspace_bar.call("set_scene_action_active", "panel", outliner_visible or inspector_visible)
	if _scene_workspace != null and _scene_workspace.has_method("set_narrow_panel_active"):
		_scene_workspace.call("set_narrow_panel_active", outliner_visible or inspector_visible)
	_context_bar.set_action_active("scene_tree", outliner_visible)
	_context_bar.set_action_active("inspector", inspector_visible)
	_context_bar.set_action_active("model_mode", _studio_mode == "model")
	if _workspace == "graph" and _graph_workspace != null:
		var tracks_on := false
		var graphs_on := false
		var gov: Control = _graph_workspace.call("workspace_overlay") if _graph_workspace.has_method("workspace_overlay") else null
		var gov_open := gov != null and int(gov.call("mode")) == WorkspacePanelScript.Mode.OVERLAY
		var tp: Control = _graph_workspace.call("tracks_panel") if _graph_workspace.has_method("tracks_panel") else null
		var lp: Control = _graph_workspace.call("saved_graphs_panel") if _graph_workspace.has_method("saved_graphs_panel") else null
		if gov_open and gov != null:
			tracks_on = gov.call("content") == tp
			graphs_on = gov.call("content") == lp
		else:
			tracks_on = tp != null and tp.visible
			graphs_on = lp != null and lp.visible
		_context_bar.set_action_active("tracks", tracks_on)
		_context_bar.set_action_active("graphs", graphs_on)
	match _context_key():
		"material":
			var lib_open := false
			if _material_workspace != null \
					and _material_workspace.has_method("workspace_overlay"):
				var mat_overlay: Control = _material_workspace.call("workspace_overlay")
				if mat_overlay != null and mat_overlay.call("mode") == WorkspacePanelScript.Mode.OVERLAY:
					lib_open = true
			if not lib_open and size.x >= 1024.0 and _shading_panel != null \
					and _shading_panel.has_method("library_expanded"):
				lib_open = bool(_shading_panel.call("library_expanded"))
			_context_bar.set_action_enabled("panel", true)
			_context_bar.set_action_active("panel", lib_open)
		"rig":
			_context_bar.set_action_enabled("panel", false, "The panel is already open.")
			_context_bar.set_action_active("panel", true)
		"render":
			_context_bar.set_action_enabled("panel", false, "The panel is already open.")
			_context_bar.set_action_active("panel", true)

	var selected := doc.selected_id if doc != null else ""
	_context_bar.set_action_enabled("add_key", selected != "",
		"Select an object to add a key.")
	if _workspace == "graph":
		var save_reason := _graph_save_reason()
		_context_bar.set_action_enabled("save_graph", save_reason == "", save_reason)
		_context_bar.set_action_enabled("channel", selected != "",
			"Select an object to edit its channel.")
		_context_bar.set_action_enabled("component", selected != "",
			"Select an object to pick a component.")
		_context_bar.set_action_enabled("fit", doc != null,
			"Open a project to fit the graph.")
	var assign_reason := "Select an object to assign this material."
	var assign_ready := false
	if doc != null and selected != "" and doc.material_system != null:
		assign_reason = "Select a material to assign."
		assign_ready = _shading_panel != null and \
			_shading_panel.selected_material_id() != ""
	_context_bar.set_action_enabled("assign", assign_ready, assign_reason)
	for tool_id in ["select", "move", "rotate", "scale"]:
		_context_bar.set_action_enabled(tool_id, selected != "",
			"Select an object to transform.")


func _sync_contextual_tools(force := false) -> void:
	var ctx := _resolve_tool_context()
	var selected := doc.selected_id if doc != null else ""
	var has_sel := selected != "" or (doc != null and doc.get_selected_ids().size() > 0)
	if _tool_rail != null:
		for tid in ["select", "move", "rotate", "scale"]:
			_tool_rail.call("set_action_active", tid, _tool == tid)
			_tool_rail.call("set_action_enabled", tid, has_sel, "Select an object to transform.")
		if _timeline != null:
			_tool_rail.call("set_action_active", "snap", _timeline.snap_enabled())
	if _contextual_strip == null:
		return
	var ctx_key := "%s|%s" % [ctx, "1" if _timeline_expanded else "0"]
	if force or _tool_context_key != ctx_key:
		_tool_context_key = ctx_key
		_contextual_strip.call("set_actions", _contextual_actions_for(ctx))
	var label_map := {
		"model": "Model",
		"rig": "Rig",
		"multi": "Multi",
		"group": "Group",
		"camera": "Cam",
		"light": "Light",
		"physics": "Sim",
		"object": "",
		"timeline": "Time",
	}
	_contextual_strip.call("set_context_label", str(label_map.get(ctx, "")))
	if ctx == "model":
		var msel := str(_view.get("modeling_select_mode")) if _view != null else "object"
		_contextual_strip.call("set_action_active", "model_obj", msel == "object")
		_contextual_strip.call("set_action_active", "model_vert", msel == "vertex")
		_contextual_strip.call("set_action_active", "model_edge", msel == "edge")
		_contextual_strip.call("set_action_active", "model_face", msel == "face")
		_contextual_strip.call("set_action_active", "modeling_panel",
			_modeling_panel != null and _modeling_panel.is_visible_in_tree())
	elif ctx == "rig":
		var rig_id := ""
		var imported := false
		var has_skeleton := false
		var mode := "pose"
		var transform_mode := "rotate"
		var axis := "free"
		if doc != null and doc.rig_system != null:
			rig_id = doc.rig_system.active_rig_id()
			if rig_id != "":
				imported = bool(doc.rig_system.get_rig(rig_id).get("imported", false))
				has_skeleton = doc.rig_system.skeleton_for_object(rig_id) != null
		if _rig_overlay != null:
			mode = _rig_overlay.mode()
			transform_mode = _rig_overlay.transform_mode()
			axis = _rig_overlay.axis_mode()
		_contextual_strip.call("set_action_active", "pose", mode == "pose")
		_contextual_strip.call("set_action_active", "edit", mode == "edit")
		_contextual_strip.call("set_action_active", "rig_rotate", transform_mode == "rotate")
		_contextual_strip.call("set_action_active", "rig_move", transform_mode == "move")
		var locked: bool = doc != null and doc.rig_system != null and doc.rig_system.authoring_locked()
		var edit_enabled := rig_id != "" and not imported and has_skeleton and not locked
		var edit_reason := "Imported skeleton: rest editing is locked." if imported else "There is no rig in this project."
		if locked:
			edit_reason = Features.RIG_LOCK_MESSAGE
		_contextual_strip.call("set_action_enabled", "edit", edit_enabled, edit_reason)
		for rid in ["rig_rotate", "rig_move", "rig_axis", "rig_add", "rig_reset", "rig_done"]:
			_contextual_strip.call("set_action_enabled", rid, rig_id != "", "There is no rig in this project.")
		if locked:
			_contextual_strip.call("set_action_enabled", "rig_add", false, Features.RIG_LOCK_MESSAGE)
		elif imported:
			_contextual_strip.call("set_action_enabled", "rig_add", false,
				"Imported rig: bone structure is locked. Pose and IK remain editable.")
		var axis_btn: Button = _contextual_strip.call("action_button", "rig_axis")
		if axis_btn != null:
			axis_btn.text = "Free" if axis == "free" else axis.to_upper()
	elif ctx == "physics":
		var sim_active: bool = doc != null and doc.physics_system != null and doc.physics_system.is_simulating()
		_contextual_strip.call("set_action_active", "physics_sim", sim_active)
		var sim_btn: Button = _contextual_strip.call("action_button", "physics_sim")
		if sim_btn != null:
			Kit.set_icon(sim_btn, "stop" if sim_active else "play")
			sim_btn.text = "Stop" if sim_active else "Sim"
	elif ctx == "camera":
		_contextual_strip.call("set_action_active", "camera_view", _look_through)
	if _timeline_expanded and _timeline != null:
		_contextual_strip.call("set_action_active", "loop", _timeline.loop_enabled())
		var fps_btn: Button = _contextual_strip.call("action_button", "fps")
		if fps_btn != null:
			fps_btn.text = _timeline.fps_text()
		var dur_btn: Button = _contextual_strip.call("action_button", "duration")
		if dur_btn != null:
			dur_btn.text = _timeline.duration_text()
	if _scene_workspace != null and _scene_workspace.has_method("_layout_stage_hud"):
		_scene_workspace.call("_layout_stage_hud")


func _action_anchor(id: String) -> Control:
	if _contextual_strip != null and _contextual_strip.visible:
		var cbtn: Button = _contextual_strip.call("action_button", id)
		if cbtn != null:
			return cbtn
	if _context_bar != null and _context_bar.visible:
		var btn: Button = _context_bar.action_button(id)
		if btn != null:
			return btn
	if _workspace_bar != null:
		var sbtn: Button = _workspace_bar.call("scene_button", id)
		if sbtn != null and sbtn.is_visible_in_tree():
			return sbtn
		return _workspace_bar.action_button("menu")
	return null


func _on_context_action(id: String) -> void:
	match id:
		"select", "move", "rotate", "scale":
			_select_tool(id)
		"add":
			_open_add_sheet()
		"camera_view":
			if doc != null and doc.selected_id != "":
				var sel_obj := doc.get_selected_object()
				if str(sel_obj.get("kind", "")) == "camera":
					if _look_through:
						_exit_look_through()
					else:
						_enter_camera_view(doc.selected_id)
					_sync_context_state()
					return
			_open_camera_menu()
		"scene_tree":
			_toggle_scene_panel("scene")
		"inspector":
			_toggle_scene_panel("inspector")
		"light_props":
			if _scene_workspace != null and _scene_workspace.right_column_docked():
				_scene_workspace.set_panel_hidden("inspector", false)
				if _inspector != null and _inspector.collapsed:
					_set_section_collapsed("inspector", false)
			elif _workspace_panel != null and not (_workspace_panel_is_open() and _workspace_panel.content() == _inspector_panel):
				_toggle_scene_panel("inspector")
		"frame":
			_focus_selection()
		"duplicate":
			if doc != null:
				doc.duplicate_selected()
		"delete":
			if doc != null:
				doc.delete_selected()
		"group":
			if doc != null and doc.get_selected_ids().size() >= 2:
				doc.group_objects(doc.get_selected_ids())
		"ungroup":
			if doc != null and doc.selected_id != "":
				doc.ungroup_object(doc.selected_id)
		"rig_open":
			open_rig_float()
		"physics_sim":
			_on_physics_menu_row("run")
		"physics_reset":
			_on_physics_menu_row("reset")
		"physics_bake":
			_on_physics_menu_row("bake")
		"physics_menu":
			_open_physics_menu(_action_anchor("physics_menu"))
		"model_mode":
			if doc != null and doc.selected_id != "":
				var sel_obj := doc.get_selected_object()
				if str(sel_obj.get("kind", "")) == "mesh":
					doc.convert_to_editable_mesh(doc.selected_id)
			set_studio_mode("model" if _studio_mode != "model" else "animate")
		"animate_mode":
			set_studio_mode("animate")
		"model_obj":
			if _modeling_panel != null:
				_modeling_panel.call("set_select_mode", "object")
		"model_vert":
			if _modeling_panel != null:
				_modeling_panel.call("set_select_mode", "vertex")
		"model_edge":
			if _modeling_panel != null:
				_modeling_panel.call("set_select_mode", "edge")
		"model_face":
			if _modeling_panel != null:
				_modeling_panel.call("set_select_mode", "face")
		"model_extrude":
			_ensure_modeling_panel()
			_modeling_panel.call("apply_extrude", 0.25)
		"model_inset":
			_ensure_modeling_panel()
			_modeling_panel.call("apply_inset", 0.20)
		"model_bevel":
			_ensure_modeling_panel()
			_modeling_panel.call("apply_bevel", 0.12)
		"model_subdivide":
			_ensure_modeling_panel()
			_modeling_panel.call("apply_subdivide")
		"modeling_panel":
			_toggle_modeling_overlay()
		"render_preview":
			set_render_preview(not _render_mode)
		"grid":
			if _view != null:
				_view.toggle_grid()
		"view":
			_open_view_menu(_action_anchor("view"))
		"tracks":
			if _graph_workspace != null and _graph_workspace.has_method("toggle_tracks_panel"):
				_graph_workspace.call("toggle_tracks_panel")
		"graphs":
			if _graph_workspace != null and _graph_workspace.has_method("toggle_graphs_panel"):
				_graph_workspace.call("toggle_graphs_panel")
		"panel":
			match _context_key():
				"material":
					if _material_workspace != null \
							and _material_workspace.has_method("toggle_library_panel"):
						_material_workspace.call("toggle_library_panel")
				"rig":
					open_rig_float()
				"render":
					open_render_float()
		"assign":
			_on_shading_assign()
		"material_new":
			_on_shading_new_material()
		"light_add":
			_open_light_menu(_action_anchor("light_add"))
		"physics":
			_open_physics_menu(_action_anchor("physics"))
		"pose", "edit", "rig_rotate", "rig_move", "rig_axis", "rig_add", "rig_reset", "rig_done":
			_on_rig_context_action(id)
		"preview":
			_enter_render_mode()
		"render":
			_start_render_output()
		"still":
			_start_render_still()
		"loop":
			if _timeline != null:
				_timeline.toggle_loop()
		"snap":
			if _timeline != null:
				_timeline.toggle_snap()
		"clip":
			if _timeline != null:
				_timeline.open_clip_menu(_action_anchor("clip"))
		"fps":
			if _timeline != null:
				_timeline.open_fps_menu(_action_anchor("fps"))
		"duration":
			if _timeline != null:
				if not _timeline_expanded:
					_set_timeline_expanded(true)
				_timeline.open_duration_row()
		"dope":
			_timeline.set_mode("dope")
		"graph":
			set_workspace("graph")
		"channel":
			if _timeline != null:
				_timeline.open_channel_menu(_action_anchor("channel"))
		"component":
			_open_graph_component_menu(_action_anchor("component"))
		"ease", "value", "speed":
			if _timeline != null and _timeline.segment_graph() != null:
				_timeline.segment_graph().set_tab(id)
		"add_key":
			_on_transport_add_key()
		"save_graph":
			_open_save_graph_sheet()
		"fit":
			_fit_animate_pane()
		"stage_toggle":
			_set_timeline_expanded(not _timeline_expanded)
	_sync_context_state()


## The inspector, the Shading context row and the Shading workspace all lead
## here. The material library and editor are embedded children of the panel;
## nothing opens a material modal.
func _edit_material_in_shading(target: Dictionary) -> void:
	if doc == null or _shading_panel == null:
		return
	var object_id := str(target.get("object_id", ""))
	var part_path := str(target.get("part_path", ""))
	var surface := int(target.get("surface", -1))
	set_workspace("material")
	_shading_panel.set_target(object_id, part_path, surface)
	var material_id := ""
	if doc.material_system != null:
		material_id = doc.material_system.resolve_assignment(object_id, part_path, surface)
	if material_id != "":
		_shading_panel.select_material(material_id)
	_apply_shell()


func _on_shading_assign() -> void:
	if doc == null or _shading_panel == null:
		return
	set_workspace("material")
	_shading_panel.assign_selected()
	_apply_shell()


func _on_shading_new_material() -> void:
	if doc == null or _shading_panel == null:
		return
	set_workspace("material")
	_shading_panel.new_material()
	_apply_shell()


## Keeps the embedded panel pointed at the current selection. A part selection
## targets that part's surface; otherwise the whole object is the target.
func _sync_shading_target() -> void:
	if _shading_panel == null or doc == null:
		return
	var object_id := doc.selected_id
	var part_path := ""
	var surface := -1
	if doc.selected_part_object_id != "":
		object_id = doc.selected_part_object_id
		part_path = doc.selected_part_path
	if doc.get("selected_surface") != null:
		surface = int(doc.selected_surface)
	_shading_panel.set_target(object_id, part_path, surface)
	if _workspace == "material" and _workspace_panel != null:
		_workspace_panel.set_badge(_shading_badge_text())


func _shading_badge_text() -> String:
	if doc == null or doc.selected_id == "":
		return ""
	var obj: Dictionary = doc.get_object(doc.selected_id)
	return str(obj.get("name", "")) if not obj.is_empty() else ""


func _open_light_menu(anchor: Control) -> void:
	if _light_menu == null or doc == null:
		return
	_light_menu.set_layout_mode(layout_mode())
	_light_menu.set_empty_text("")
	_light_menu.open_menu(
		anchor,
		"Light",
		"Add a light",
		layout_mode() != "desktop"
	)
	_light_menu.add_row(
		"directional", "Key light", "sun", "Directional light",
		false, true, "", 44.0
	)
	_light_menu.add_row(
		"omni", "Omni light", "circle-dot", "Omni light",
		false, true, "", 44.0
	)
	_light_menu.add_row(
		"spot", "Spot light", "cone", "Focused cone light",
		false, true, "", 44.0
	)
	_light_menu.add_row(
		"area", "Area light", "lightbulb", "Soft studio panel light",
		false, true, "", 44.0
	)


func _on_light_menu_row(id: String) -> void:
	if not (id in ["directional", "omni", "spot", "area"]):
		return
	_on_add_light(id)
	_sync_context_state()


func _on_outliner_multi_select(enabled: bool) -> void:
	if _view != null and _view.has_method("set_multi_select_mode"):
		_view.call("set_multi_select_mode", enabled)


func _on_physics_bake_finished(result: Dictionary) -> void:
	if not bool(result.get("ok", false)):
		_overlay.toast(str(result.get("reason", "Physics bake failed.")),
			"triangle-alert", Kit.DANGER)
		return
	_overlay.toast("Baked %d keys on %d bodies" % [
		int(result.get("keys", 0)), int(result.get("baked_objects", 0))
	], "check", Kit.SUCCESS)
	_sync_context_state()


func _open_physics_menu(anchor: Control) -> void:
	if _physics_menu == null or doc == null:
		return
	var simulating: bool = doc.physics_system != null \
		and doc.physics_system.is_simulating()
	var has_dynamic := false
	if doc.physics_system != null:
		for obj in doc.objects:
			var cfg: Dictionary = doc.physics_system.normalize_physics(obj.get("physics", {}))
			if bool(cfg.get("enabled", false)) \
					and str(cfg.get("body_type", "dynamic")) == "dynamic":
				has_dynamic = true
				break
	_physics_menu.set_layout_mode(layout_mode())
	_physics_menu.set_empty_text("")
	_physics_menu.open_menu(anchor, "Physics", "Simulation controls",
		layout_mode() != "desktop")
	_physics_menu.add_row("run", "Stop simulation" if simulating else "Simulate",
		"stop" if simulating else "play",
		"Advance real physics bodies on the live clock.", simulating, true, "", 44.0)
	_physics_menu.add_row("reset", "Reset simulation", "restart",
		"Return every body to its authored transform.", false, true, "", 44.0)
	_physics_menu.add_row("bake", "Bake to keyframes", "sparkles",
		"Sample the simulation into one keyframe track per body.",
		false, has_dynamic,
		"Enable dynamic physics on at least one object first.", 44.0)


func _on_physics_menu_row(id: String) -> void:
	if doc == null or doc.physics_system == null:
		return
	match id:
		"run":
			if doc.physics_system.is_simulating():
				doc.physics_system.stop_simulation(true)
			elif not doc.physics_system.start_simulation():
				_overlay.toast("Physics needs a document inside the scene tree.",
					"triangle-alert", Kit.DANGER)
		"reset":
			doc.physics_system.reset_simulation()
		"bake":
			doc.physics_system.bake_to_keyframes(0.0, doc.duration)
			_overlay.toast("Baking physics…", "sparkles", Kit.TEXT_MUTED)
	_sync_context_state()


## A light is a real document object: one undo entry from Document.add_light,
## selected immediately and framed so it never lands out of view.
func _on_add_light(kind: String) -> void:
	if doc == null:
		return
	var at := Vector3(0, 5, 0) if kind == "directional" \
		else _spawn_point() + Vector3(1.4, 2.4, 1.2)
	doc.add_light(kind, at)
	_focus_selection()


func _open_view_menu(anchor: Control) -> void:
	if _view_menu == null or _view == null:
		return
	_view_menu.set_layout_mode(layout_mode())
	_view_menu.set_empty_text("")
	_view_menu.open_menu(anchor, "View", "Camera preset", layout_mode() != "desktop")
	var presets := [
		["Persp", "orbit"],
		["Front", "scan"],
		["Right", "rotate-3d"],
		["Top", "panel-top"],
	]
	for pair in presets:
		_view_menu.add_row(
			str(pair[0]), str(pair[0]), str(pair[1]), "",
			_view.view_preset() == str(pair[0]), true, "", 44.0
		)


func _on_view_menu_row(id: String) -> void:
	if _view != null:
		_view.set_view_preset(id)
	_sync_context_state()


func _open_rig_axis_menu(anchor: Control) -> void:
	if _rig_axis_menu == null or _rig_overlay == null:
		return
	_rig_axis_menu.set_layout_mode(layout_mode())
	_rig_axis_menu.set_empty_text("")
	_rig_axis_menu.open_menu(anchor, "Axis", "Rotation axis", layout_mode() != "desktop")
	for axis in ["free", "x", "y", "z"]:
		var label: String = "Free" if axis == "free" else axis.to_upper()
		_rig_axis_menu.add_row(
			axis, label, "", "",
			_rig_overlay.axis_mode() == axis, true, "", 44.0
		)


func _on_rig_axis_menu_row(id: String) -> void:
	if _rig_overlay != null:
		_rig_overlay.set_axis_mode(id)
	_sync_context_state()


func _on_rig_context_action(id: String) -> void:
	match id:
		"pose", "edit":
			_rig_mode = true
			if doc != null and doc.rig_system != null and _rig_overlay != null:
				var rig_id: String = doc.rig_system.active_rig_id()
				if rig_id != "":
					_rig_overlay.set_rig(rig_id)
				_rig_overlay.set_mode(id)
				if _rig_panel != null:
					_rig_panel.set_mode(_rig_overlay.mode())
			_sync_rig_overlay()
		"rig_rotate":
			if _rig_overlay != null:
				_rig_overlay.set_transform_mode("rotate")
		"rig_move":
			if _rig_overlay != null:
				_rig_overlay.set_transform_mode("move")
		"rig_axis":
			_open_rig_axis_menu(_action_anchor("rig_axis"))
		"rig_add":
			_on_rig_add_bone()
		"rig_reset":
			_confirm_reset_pose()
		"rig_done":
			_on_rig_done()
			close_rig_float()
			set_workspace("scene")


## Reset is a document change, so it asks first. With nothing posed it does
## nothing at all instead of showing a confirmation with no effect.
func _confirm_reset_pose() -> void:
	if doc == null or doc.rig_system == null or _overlay == null:
		return
	var rig_id: String = doc.rig_system.active_rig_id()
	if rig_id == "":
		return
	var rig: Dictionary = doc.rig_system.get_rig(rig_id)
	if not _rig_has_rest_offset(rig):
		return
	_overlay.confirm(
		"Reset pose?",
		"Every posed bone returns to the rig's rest pose. Undo keeps the previous pose.",
		"Reset pose",
		func() -> void:
			doc.rig_system.reset_all_poses(rig_id)
			if _rig_overlay != null:
				_rig_overlay.set_rig(rig_id)
			if _rig_panel != null:
				_rig_panel.refresh()
			_sync_rig_overlay()
	)


func _rig_has_rest_offset(rig: Dictionary) -> bool:
	if rig.is_empty():
		return false
	var pose: Dictionary = rig.get("pose", {})
	var posed: Dictionary = pose.get("bones", {}) if pose.has("bones") else pose
	if posed.is_empty():
		return false
	var rest: Dictionary = {}
	for bone in rig.get("bones", []):
		rest[str(bone.get("name", ""))] = bone
	for bone_name in posed.keys():
		if not rest.has(bone_name):
			continue
		var entry: Dictionary = posed[bone_name]
		var rest_bone: Dictionary = rest[bone_name]
		if entry.has("p"):
			if PoseLibrary.array_to_vec3(entry["p"]).distance_to(
					rest_bone.get("p", Vector3.ZERO)) > 0.0001:
				return true
		if entry.has("r"):
			var posed_rotation: Quaternion = PoseLibrary.array_to_quat(entry["r"])
			var rest_rotation: Quaternion = rest_bone.get("r", Quaternion.IDENTITY)
			if absf(posed_rotation.angle_to(rest_rotation)) > 0.0001:
				return true
		if entry.has("s"):
			if PoseLibrary.array_to_vec3(entry["s"]).distance_to(
					rest_bone.get("s", Vector3.ONE)) > 0.0001:
				return true
	return false


func _fit_animate_pane() -> void:
	if doc == null or _timeline == null:
		return
	_timeline.fit_time_view()


func _visible_shell_action_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	for bar in [_workspace_bar, _context_bar, _transport_bar, _tool_rail, _contextual_strip]:
		if bar == null or not bar.visible:
			continue
		if bar.has_method("visible_action_ids"):
			for id in bar.call("visible_action_ids"):
				ids.append(id)
	return ids


func _shell_action_icon(id: String) -> String:
	for bar in [_workspace_bar, _context_bar, _transport_bar, _tool_rail, _contextual_strip]:
		if bar == null:
			continue
		var button: Button = bar.call("action_button", id) if bar.has_method("action_button") else null
		if button == null and bar == _workspace_bar and bar.has_method("scene_button"):
			button = bar.call("scene_button", id)
		if button != null:
			return str(button.get_meta("action_icon", ""))
	return ""


## The camera menu is the Scene/Render look-through entry point. It lists the
## document cameras, the Add camera row and, only while active, Exit.
func _open_camera_menu() -> void:
	if doc == null or _camera_menu == null:
		return
	_camera_menu.set_layout_mode(layout_mode())
	_camera_menu.set_empty_text("")
	var anchor: Control = _action_anchor("camera_view")
	_camera_menu.open_menu(anchor, "CAMERA", "", layout_mode() != "desktop")
	var cameras: Array = []
	for obj in doc.objects:
		if str(obj.get("kind", "")) == "camera":
			cameras.append(obj)
	cameras.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("name", "")) < str(b.get("name", ""))
	)
	for obj in cameras:
		var camera_id := str(obj.get("id", ""))
		var visible := bool(obj.get("visible", true))
		_camera_menu.add_row(
			camera_id, str(obj.get("name", camera_id)), "camera", "",
			camera_id == _look_camera_id, visible,
			"" if visible else "Camera is hidden.", 44.0
		)
	_camera_menu.set_empty_text(
		"No scene cameras. Add one to look through it." if cameras.is_empty() else "")
	_camera_menu.add_separator()
	_camera_menu.add_action(
		"add_camera", "Add camera…", "plus", not _look_through,
		"Exit camera view to add a camera.")
	if _look_through:
		_camera_menu.add_action("exit_camera", "Exit camera view", "x")


func _on_camera_menu_row(id: String) -> void:
	if id == "add_camera":
		# The camera lives in the Add sheet with every other scene element.
		_open_add_sheet()
	elif id == "exit_camera":
		_exit_look_through()
	else:
		_enter_camera_view(id)


# -------------------------------------------------------------------------
# Stage transport and time entry
# -------------------------------------------------------------------------

func _on_transport_play() -> void:
	if doc != null:
		doc.toggle_play()
	_sync_transport_state()


func _on_transport_skip() -> void:
	if doc == null:
		return
	doc.pause()
	doc.seek(0.0)
	_sync_transport_state()


func _on_transport_add_key() -> void:
	if doc == null or doc.selected_id == "":
		return
	doc.insert_transform_keys()
	_sync_transport_state()


func _on_transport_animate() -> void:
	_set_timeline_expanded(not _timeline_expanded)


func _on_transport_assign_graph() -> void:
	open_graph_picker()


## The Timeline's own transport row asks for the same shell operations while the
## Scene band is expanded.
func _on_timeline_skip_requested() -> void:
	_on_transport_skip()


func _on_timeline_assign_graph_requested() -> void:
	_on_transport_assign_graph()


func _on_timeline_duration_changed(_value: float) -> void:
	_sync_context_state()


func _on_timeline_fps_changed(_fps: int) -> void:
	_sync_context_state()
	_sync_transport_state()


func _sync_transport_state() -> void:
	if _transport_bar == null:
		return
	if doc == null:
		_transport_bar.set_playing(false)
		_transport_bar.set_timecode("00:00:00")
		_transport_bar.set_add_key_enabled(false, "Select an object to add a key.")
		_sync_assign_state()
		return
	_transport_bar.set_playing(doc.is_playing)
	_transport_bar.set_timecode(doc.format_timecode(doc.current_time))
	_transport_bar.set_add_key_enabled(
		doc.selected_id != "", "Select an object to add a key.")
	_sync_assign_state()


## The one Scene assignment target, in binding order: a live selected span, the
## segment under the playhead, the nearest real record (interval distance,
## earlier start wins ties), then an exact reason. Read-only: it never selects,
## seeks, bakes or writes history. The library guard is first so the returned
## dictionary is self-contained.
func resolve_assign_target() -> Dictionary:
	var empty := {
		"ok": false,
		"object": "",
		"channel": "",
		"start": 0.0,
		"end": 0.0,
		"source": "",
		"reason": "",
	}
	if doc == null or doc.animation_system == null:
		empty["reason"] = "No saved graphs. Save one in the Graph Editor."
		return empty
	if doc.animation_system.graphs().is_empty():
		empty["reason"] = "No saved graphs. Save one in the Graph Editor."
		return empty
	if doc.selected_id == "":
		empty["reason"] = "Select an object first."
		return empty
	var channel := str(_timeline.channel()) if _timeline != null else ""
	empty["object"] = doc.selected_id
	empty["channel"] = channel

	# 1. The live selected span, only while its object/channel still resolve to
	# the same real interval in the document.
	if _timeline != null:
		var selection: Dictionary = _timeline.selected_span()
		if _selection_still_resolves(selection):
			return _assign_target_from_span(_live_span_for(selection), "selection")

	# 2. The segment under the playhead.
	var playhead: Dictionary = doc.segment_span_at(doc.selected_id, channel, doc.current_time)
	if not playhead.is_empty():
		return _assign_target_from_span(playhead, "playhead")

	# 3. The nearest real record segment by interval distance.
	var nearest := _nearest_assign_segment(doc.selected_id, channel, doc.current_time)
	if not nearest.is_empty():
		return _assign_target_from_span(nearest, "nearest")

	empty["reason"] = "The channel has no segments."
	return empty


func _selection_still_resolves(selection: Dictionary) -> bool:
	if selection.is_empty() or doc == null:
		return false
	var object_id := str(selection.get("object", ""))
	if object_id == "":
		object_id = doc.selected_id
	if object_id != doc.selected_id:
		return false
	var channel := str(selection.get("channel", ""))
	if channel == "" and _timeline != null:
		channel = str(_timeline.channel())
	if not channel in doc.CHANNELS:
		return false
	var start := float(selection.get("start", 0.0))
	var live := doc.segment_span_at(object_id, channel, start + 0.000001)
	return not live.is_empty() \
		and absf(float(live.get("start", 0.0)) - start) <= 0.001 \
		and absf(float(live.get("end", 0.0)) - float(selection.get("end", 0.0))) <= 0.001


func _live_span_for(selection: Dictionary) -> Dictionary:
	var start := float(selection.get("start", 0.0))
	var channel := str(selection.get("channel", ""))
	if channel == "" and _timeline != null:
		channel = str(_timeline.channel())
	return doc.segment_span_at(doc.selected_id, channel, start + 0.000001)


func _nearest_assign_segment(object_id: String, channel: String, time: float) -> Dictionary:
	var best: Dictionary = {}
	var best_distance := INF
	var best_start := INF
	var best_is_record := false
	var candidates: Array = []
	for raw in doc.segments_for(object_id, channel):
		if raw is Dictionary:
			var record: Dictionary = raw
			candidates.append({
				"object": object_id,
				"channel": channel,
				"start": float(record.get("start", 0.0)),
				"end": float(record.get("end", 0.0)),
				"kind": "record",
				"record": record.duplicate(true),
			})
	var keys: Array = doc.get_channel_keys(object_id, channel)
	for i in range(keys.size() - 1):
		var k0 := float(keys[i]["time"])
		var k1 := float(keys[i + 1]["time"])
		if k1 <= k0 + 0.000001:
			continue
		var mid := (k0 + k1) * 0.5
		if not doc.curve_segment_at(object_id, channel, mid).is_empty():
			continue
		candidates.append({
			"object": object_id,
			"channel": channel,
			"start": k0,
			"end": k1,
			"kind": "plain",
		})
	for candidate in candidates:
		var start := float(candidate.get("start", 0.0))
		var end := float(candidate.get("end", 0.0))
		var is_record := str(candidate.get("kind", "")) == "record"
		var distance := 0.0
		if time < start:
			distance = start - time
		elif time > end:
			distance = time - end
		var take := best.is_empty() or distance < best_distance - 0.000001
		if not take and absf(distance - best_distance) <= 0.000001:
			if is_record != best_is_record:
				take = is_record
			elif start < best_start - 0.000001:
				take = true
		if take:
			best = candidate
			best_distance = distance
			best_start = start
			best_is_record = is_record
	return best


func _assign_target_from_span(span: Dictionary, source: String) -> Dictionary:
	var target := span.duplicate(true)
	target["ok"] = true
	target["source"] = source
	target["reason"] = ""
	return target


## One resolve, one shell update. The Timeline re-runs its installed resolver,
## so a selection-only boolean can never overwrite the playhead/nearest target.
func _sync_assign_state() -> void:
	var target := resolve_assign_target()
	if _transport_bar != null:
		_transport_bar.set_assign_enabled(bool(target.get("ok", false)),
			str(target.get("reason", "")))
	if _timeline != null:
		_timeline.refresh_assign_state()


## Real frame/time entry. The frame field wins when both are filled; the time
## field is converted to frames when the frame field is empty. Invalid input
## stays in the sheet with an inline message and never seeks.
func _open_time_entry_sheet() -> void:
	if doc == null or _overlay == null:
		return
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.custom_minimum_size.y = 44.0
	body.add_child(row)

	var frame_box := VBoxContainer.new()
	frame_box.add_theme_constant_override("separation", 2)
	frame_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	frame_box.add_child(Kit.mono_label("FRAME", 10, Kit.TEXT_DIM))
	_time_frame_field = Kit.line_edit("Frame")
	_time_frame_field.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	_time_frame_field.custom_minimum_size.y = 44.0
	frame_box.add_child(_time_frame_field)
	row.add_child(frame_box)

	var seconds_box := VBoxContainer.new()
	seconds_box.add_theme_constant_override("separation", 2)
	seconds_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seconds_box.add_child(Kit.mono_label("SECONDS", 10, Kit.TEXT_DIM))
	_time_seconds_field = Kit.line_edit("Seconds")
	_time_seconds_field.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	_time_seconds_field.custom_minimum_size.y = 44.0
	seconds_box.add_child(_time_seconds_field)
	row.add_child(seconds_box)

	_time_error = Kit.label("", 11, Kit.DANGER)
	_time_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_time_error.visible = false
	body.add_child(_time_error)

	_time_frame_field.text_submitted.connect(func(_text: String) -> void:
		_apply_time_entry()
	)
	_time_seconds_field.text_submitted.connect(func(_text: String) -> void:
		_apply_time_entry()
	)

	_overlay.show_sheet(
		"Go to time",
		"Enter a frame or a time in seconds.",
		body,
		[
			{"text": "Cancel", "compact": true},
			{"text": "Go", "primary": true, "callback": _apply_time_entry},
		],
		{"on_close": _return_focus_to_timeline}
	)
	_time_frame_field.grab_focus()


## Numeric key sheet for the selected graph key. Position/scale are edited as
## real component values; quaternions stay with the rig gizmo because a
## component-wise quaternion edit is not the rotation the user sees.
func _open_key_info_sheet(index: int) -> void:
	if doc == null or _overlay == null or _timeline == null:
		return
	var graph: Control = _timeline.segment_graph()
	var object_id: String = doc.selected_id
	var channel := "position"
	if graph != null:
		if str(graph.call("context_object")) != "":
			object_id = str(graph.call("context_object"))
		if str(graph.call("context_channel")) != "":
			channel = str(graph.call("context_channel"))
	var keys: Array = doc.get_channel_keys(object_id, channel)
	if index < 0 or index >= keys.size():
		_timeline.notice.emit("Select a key first.")
		return
	var key: Dictionary = keys[index]
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	if channel == "rotation":
		var warning := Kit.label(
			"Rotation values are quaternion components; edit them with the rig gizmo.",
			Kit.TYPE_BODY, Kit.TEXT_DIM)
		warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.add_child(warning)
		_overlay.show_sheet("Key", "Rotation keys are edited with the rig gizmo.",
			body, [{"text": "Close", "compact": true}])
		return

	var time_box := VBoxContainer.new()
	time_box.add_theme_constant_override("separation", 2)
	time_box.add_child(Kit.mono_label("TIME (S)", 10, Kit.TEXT_DIM))
	var time_field = Kit.line_edit("Seconds")
	time_field.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	time_field.custom_minimum_size.y = 44.0
	time_field.text = "%.3f" % float(key["time"])
	time_box.add_child(time_field)
	body.add_child(time_box)

	var value_row := HBoxContainer.new()
	value_row.add_theme_constant_override("separation", 8)
	value_row.custom_minimum_size.y = 44.0
	body.add_child(value_row)
	var value: Vector3 = key["value"] if key["value"] is Vector3 else Vector3.ZERO
	var components := [value.x, value.y, value.z]
	var fields: Array = []
	for axis in range(3):
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 2)
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(Kit.mono_label(["X", "Y", "Z"][axis], 10, Kit.TEXT_DIM))
		var field = Kit.line_edit(["X", "Y", "Z"][axis])
		field.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
		field.custom_minimum_size.y = 44.0
		field.text = "%.3f" % float(components[axis])
		box.add_child(field)
		value_row.add_child(box)
		fields.append(field)

	var error := Kit.label("", 11, Kit.DANGER)
	error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error.visible = false
	body.add_child(error)

	var apply := func() -> void:
		if not is_instance_valid(time_field):
			return
		var seconds_text: String = str(time_field.text).strip_edges()
		if seconds_text == "" or not seconds_text.is_valid_float():
			error.text = "Enter a time in seconds."
			error.visible = true
			return
		var parts: Array = []
		for field in fields:
			var axis_text: String = field.text.strip_edges()
			if axis_text == "" or not axis_text.is_valid_float():
				error.text = "Enter X, Y and Z values."
				error.visible = true
				return
			parts.append(axis_text.to_float())
		var new_value := Vector3(float(parts[0]), float(parts[1]), float(parts[2]))
		var result: Dictionary = doc.move_key(object_id, channel, index,
			seconds_text.to_float(), new_value)
		if not bool(result.get("ok", false)):
			error.text = str(result.get("error", "Curve data no longer matches these keys."))
			error.visible = true
			return
		_overlay.close_modal()

	_overlay.show_sheet("Key", "Move the selected key in time or edit its value.",
		body,
		[
			{"text": "Cancel", "compact": true},
			{"text": "Apply", "primary": true, "callback": apply},
		],
		{"on_close": _return_focus_to_timeline})
	time_field.grab_focus()


## The Animate timecode opens the same sheet as the shared transport; closing
## it returns focus to the timeline so keyboard shortcuts stay in the pane.
func _return_focus_to_timeline() -> void:
	if _workspace != "animate" or _timeline == null or not _timeline.visible:
		return
	if _timeline.time_button() != null and _timeline.time_button().visible:
		_timeline.time_button().grab_focus()


func _apply_time_entry() -> void:
	if doc == null or _overlay == null:
		return
	if _time_frame_field == null or not is_instance_valid(_time_frame_field):
		return
	var frame_text := _time_frame_field.text.strip_edges()
	var seconds_text := _time_seconds_field.text.strip_edges() if _time_seconds_field != null else ""
	var frame := -1.0
	if frame_text != "":
		if frame_text.is_valid_float():
			frame = frame_text.to_float()
	elif seconds_text != "":
		if seconds_text.is_valid_float():
			frame = seconds_text.to_float() * float(doc.fps)
	if frame < 0.0:
		if _time_error != null:
			_time_error.text = "Enter a frame or a time in seconds."
			_time_error.visible = true
		return
	var last_frame := maxf(roundf(doc.duration * float(doc.fps)), 0.0)
	frame = clampf(roundf(frame), 0.0, last_frame)
	doc.pause()
	doc.seek(frame / float(doc.fps))
	_overlay.close_modal()
	_sync_transport_state()





## User intent. Persists the preference and, when the shell is hosted by Main,
## asks it to re-resolve; without a host the mode is resolved here so pure
## scenes and tests behave identically.
func set_layout_mode(mode: String) -> void:
	var next := mode if mode in ["auto", "compact", "studio", "desktop"] else "auto"
	Prefs.set_value("display.layout", next)
	if _layout_hosted():
		# Main re-resolves and calls apply_layout, which applies the mode and
		# emits layout_mode_changed if the arrangement actually changed.
		var host := get_parent()
		while host != null and not host.has_method("refresh_layout_scale"):
			host = host.get_parent()
		if host != null:
			host.call("refresh_layout_scale")
		return
	_apply_layout_mode(_resolve_local(next), true)


func apply_fit_info(fit_percent: float, user_scale_enabled: bool, clamped: bool) -> void:
	_fit_percent = clampf(fit_percent, 1.0, 100.0)
	_fit_user_scale_enabled = user_scale_enabled
	_fit_clamped = clamped
	if _settings_panel != null and is_instance_valid(_settings_panel) and _settings_panel.has_method("refresh_fit"):
		_settings_panel.call("refresh_fit")
	if _interface_sheet != null and is_instance_valid(_interface_sheet) and _interface_sheet.has_method("refresh_fit"):
		_interface_sheet.call("refresh_fit", _fit_percent, _fit_clamped)


func fit_percent() -> float:
	return _fit_percent


func fit_user_scale_enabled() -> bool:
	return _fit_user_scale_enabled


func fit_clamped() -> bool:
	return _fit_clamped


func _apply_layout_mode(mode: String, notify: bool) -> void:
	var next := mode if mode in ["compact", "studio", "desktop"] else "studio"
	var changed := next != _layout_preset
	_layout_preset = next
	_apply_shell()
	if changed and notify:
		layout_mode_changed.emit(next)


func _layout_hosted() -> bool:
	var node := get_parent()
	while node != null:
		if node.has_method("refresh_layout_scale"):
			return true
		node = node.get_parent()
	return false


func _resolve_local(preference: String) -> String:
	var physical := Vector2i(1280, 800)
	var window := get_window()
	if window != null:
		physical = Vector2i(window.size)
	if physical.x <= 0 or physical.y <= 0:
		physical = Vector2i(get_viewport_rect().size)
	if DisplayServer.get_name() == "headless" or physical.x <= 0 or physical.y <= 0:
		physical = Vector2i(get_viewport_rect().size)
	if physical.x <= 0 or physical.y <= 0:
		physical = Vector2i(1280, 800)
	var dpi := float(DisplayServer.screen_get_dpi())
	if dpi <= 0.0:
		dpi = 160.0
	var user_scale := float(Prefs.get_value("display.user_scale", 1.0))
	var fit_desktop := layout_mode() != "compact"
	var result: Dictionary = LayoutMathScript.resolve(physical, dpi, OS.get_name(), user_scale, preference, fit_desktop)
	return str(result.get("mode", "studio"))

func open_new(meta: Dictionary, template: String) -> void:
	_project_meta = meta.duplicate(true)
	var document := DocumentScript.new()
	document.new_project(str(meta.get("title", "Untitled")), template)
	document.project_id = str(meta.get("id", ""))
	document.project_dir = str(meta.get("path", ""))
	_adopt_document(document)
	_save_project(false)
	_overlay.toast("Project created", "check", Kit.SUCCESS)

func open_loaded(meta: Dictionary, data: Dictionary) -> void:
	## Load first: a refused project must leave the previous editor untouched.
	var document := DocumentScript.new()
	document.project_id = str(meta.get("id", ""))
	document.project_dir = str(meta.get("path", ""))
	if not document.load_project(data, document.project_dir):
		push_warning(document.last_load_error)
		# The fresh document was never adopted, so free it instead of leaking it.
		document.free()
		return
	_project_meta = meta.duplicate(true)
	_adopt_document(document)
	_last_save_auto = false
	_update_header()

func _adopt_document(document: Node3D) -> void:
	close_tracking_workspace()
	if doc != null and is_instance_valid(doc) and doc != document \
			and doc.rig_adopted.is_connected(_on_rig_adopted):
		doc.rig_adopted.disconnect(_on_rig_adopted)
	doc = document
	_rig_mode = false
	_graph_edit_id = ""
	_graph_edit_name = ""
	_graph_edit_target = {}
	if not Gfx.changed.is_connected(_on_graphics_changed):
		Gfx.changed.connect(_on_graphics_changed)
	doc.apply_graphics()
	if _view != null:
		_view.set_document(doc)
		_view.set_tool(_tool)
	_outliner.setup(doc)
	if not _outliner.multi_select_toggled.is_connected(_on_outliner_multi_select):
		_outliner.multi_select_toggled.connect(_on_outliner_multi_select)
	if doc.physics_system != null \
			and not doc.physics_system.bake_finished.is_connected(_on_physics_bake_finished):
		doc.physics_system.bake_finished.connect(_on_physics_bake_finished)
	_inspector.setup(doc)
	_timeline.setup(doc)
	if _graph_workspace != null and _graph_workspace.has_method("setup"):
		_graph_workspace.call("setup", doc)
		if _graph_workspace.has_method("clear_context"):
			_graph_workspace.call("clear_context")
	_rig_panel.setup(doc)
	if _modeling_panel != null:
		_modeling_panel.call("setup", doc, _view)
	_shading_panel.setup(doc)
	# Existing tests inspect the embedded children through these aliases; they
	# are the only material library and editor instances.
	_material_sheet = _shading_panel.material_sheet()
	_material_editor_sheet = _shading_panel.material_editor()
	_sync_shading_target()
	_render_panel.setup(doc, _view)
	if _video_overlay != null:
		_video_overlay.setup(doc, _view)
	if _rig_overlay != null:
		_rig_overlay.setup(doc, _view, doc.rig_system)
	doc.scene_changed.connect(_on_document_scene_changed)
	if not doc.object_changed.is_connected(_on_document_object_changed):
		doc.object_changed.connect(_on_document_object_changed)
	if not doc.rigs_changed.is_connected(_on_document_rigs_changed):
		doc.rigs_changed.connect(_on_document_rigs_changed)
	if not doc.rig_selection_changed.is_connected(_on_document_rig_selection_changed):
		doc.rig_selection_changed.connect(_on_document_rig_selection_changed)
	if not doc.rig_adopted.is_connected(_on_rig_adopted):
		doc.rig_adopted.connect(_on_rig_adopted)
	doc.selection_changed.connect(_on_document_selection_changed)
	if doc.has_signal("multi_selection_changed") and not doc.multi_selection_changed.is_connected(_on_document_multi_selection_changed):
		doc.multi_selection_changed.connect(_on_document_multi_selection_changed)
	doc.dirty_changed.connect(_on_document_dirty_changed)
	doc.history_changed.connect(_on_document_history_changed)
	if not doc.graph_library_changed.is_connected(_sync_assign_state):
		doc.graph_library_changed.connect(_sync_assign_state)
	if not doc.graph_library_changed.is_connected(_on_graph_library_changed):
		doc.graph_library_changed.connect(_on_graph_library_changed)
	if not doc.keyframes_changed.is_connected(_on_document_keyframes_changed):
		doc.keyframes_changed.connect(_on_document_keyframes_changed)
	if not doc.playback_changed.is_connected(_on_document_playback_changed):
		doc.playback_changed.connect(_on_document_playback_changed)
	doc.seek(doc.current_time, true)
	# A load restores the playhead with a silent seek, so no playback event can
	# carry it into the sequence snapshot. Adopt it explicitly.
	_clip_time_before_sequence = float(doc.current_time)
	_sequence_was_playing = false
	if _rig_overlay != null:
		_rig_overlay.set_rig("")
		_sync_rig_overlay()
	if _video_overlay != null:
		_video_overlay.refresh()
	_sync_sequence_transport()
	_update_header()
	_update_history_buttons()
	_select_tool(_tool)
	var saved_workspace := ""
	if Prefs.has_explicit("ui.workspace"):
		saved_workspace = str(Prefs.get_value("ui.workspace", ""))
	if saved_workspace == "" or not saved_workspace in CANONICAL_WORKSPACES:
		var legacy := str(Prefs.get_value("editor.workspace", "scene"))
		saved_workspace = legacy if legacy in CANONICAL_WORKSPACES \
			else str(LEGACY_WORKSPACES.get(legacy, "scene"))
		Prefs.set_value("ui.workspace", saved_workspace)
	_workspace = saved_workspace
	_workspace_panel_open = false
	_set_timeline_expanded(false)
	_sync_graph_edit_state()
	# Both calls end with a deferred reframe; arrange the shell once the new
	# document's deferred work has run so the first frame is already correct.
	call_deferred("_apply_shell")

func _on_document_scene_changed() -> void:
	_update_header()
	_sync_transport_state()
	_guard_camera_view()
	_sync_graph_edit_state()
	_sync_context_state()
	if _render_panel != null:
		_render_panel.refresh()


func _on_document_object_changed(id: String) -> void:
	if doc == null:
		return
	if id == "" or id == doc.selected_id or doc.get_selected_ids().has(id):
		_sync_context_state()


## A deleted or hidden camera must never leave the editor stuck in a view whose
## source object is gone. The exit restores the saved editing layout first, then
## the toast explains the jump.
func _guard_camera_view() -> void:
	if not _look_through or _look_camera_id == "":
		return
	if _camera_target_valid(_look_camera_id):
		return
	_exit_look_through()
	if _overlay != null:
		_overlay.toast("Camera removed — returned to the editor view.", "camera", Kit.WARNING)

func _on_document_rigs_changed() -> void:
	if doc != null and _rig_overlay != null and _rig_mode:
		_rig_overlay.set_rig(doc.rig_system.active_rig_id())
	_sync_rig_overlay()
	_update_rig_badge()


func _on_document_rig_selection_changed(_rig_id: String, _bone: String) -> void:
	_sync_context_state()
	_update_rig_badge()


## The Rig workspace panel's state badge names the active rig, or says there
## is none. Every other workspace keeps an empty badge.
func _update_rig_badge() -> void:
	if _rig_float == null:
		return
	if _workspace != "scene" or not _rig_float.is_open():
		return
	var badge := "No rig"
	if doc != null and doc.rig_system != null:
		var rig_id: String = doc.rig_system.active_rig_id()
		if rig_id != "":
			var rig: Dictionary = doc.rig_system.get_rig(rig_id)
			if not rig.is_empty():
				badge = str(rig.get("name", "Rig"))
	_rig_float.set_badge(badge)

func _on_rig_mode_changed(_enabled: bool) -> void:
	_sync_rig_overlay()

func _on_overlay_mode_changed(mode: String) -> void:
	if _rig_panel != null:
		_rig_panel.set_mode(mode)

func _on_toolbar_mode_changed(mode: String) -> void:
	if _rig_overlay != null:
		_rig_overlay.set_mode(mode)

func _on_rig_add_bone() -> void:
	if doc == null or doc.rig_system == null:
		return
	var rig_id: String = doc.rig_system.active_rig_id()
	if rig_id == "":
		return
	var rig: Dictionary = doc.rig_system.get_rig(rig_id)
	if rig.is_empty() or doc.rig_system.structure_locked(rig_id):
		return
	var created: String = doc.rig_system.extrude_bone(rig_id, str(rig.get("active_bone", "")))
	if created == "":
		return
	if _rig_mode and _rig_overlay != null:
		_rig_overlay.set_rig(rig_id)
	if _rig_panel != null:
		# The new bone is active in rig_system; refresh re-renders the tree row
		# and inspector so the selection is visible, not just stored.
		_rig_panel.refresh()
	_sync_rig_overlay()

func _on_rig_done() -> void:
	# Done leaves the rig in the document. It only clears the workbench state:
	# the overlay stops drawing and the workbench returns to Scene.
	_rig_mode = false
	if _rig_overlay != null:
		_rig_overlay.set_rig("")
		_rig_overlay.set_enabled(false)
	_sync_rig_overlay()

func _sync_rig_overlay() -> void:
	var active := ""
	var imported := false
	if doc != null:
		active = doc.rig_system.active_rig_id()
		if active != "":
			imported = bool(doc.rig_system.get_rig(active).get("imported", false))
	# Look-through is the document camera's clean view: the rig workbench layer
	# is suppressed until the view exits.
	var engaged := _rig_mode and active != "" and not _render_mode and not _look_through
	if _rig_overlay != null:
		if engaged:
			if str(_rig_overlay._rig_id) != active:
				_rig_overlay.set_rig(active)
		elif not _rig_mode:
			_rig_overlay.set_rig("")
		if (imported or (doc != null and doc.rig_system.authoring_locked())) and _rig_overlay.mode() == "edit":
			_rig_overlay.set_mode("pose")
		_rig_overlay.set_enabled(engaged and bool(Prefs.get_value("rig.show_overlay", true)))
	if _rig_panel != null and _rig_overlay != null:
		_rig_panel.set_mode(_rig_overlay.mode())

func _on_graphics_changed() -> void:
	if doc != null:
		doc.apply_graphics()
	_sync_preset_buttons()

func _on_document_multi_selection_changed(_ids: Array) -> void:
	_sync_context_state()


func _on_document_selection_changed(id: String) -> void:
	if doc != null and doc.rig_system != null and id != "":
		if doc.rig_system.get_rig(id).is_empty() and doc.nodes.has(id):
			var sel_obj: Dictionary = doc.get_object(id)
			if str(sel_obj.get("kind", "")) == "import":
				doc.rig_system.adopt_imported_skeleton(id, doc.nodes[id])
		if not doc.rig_system.get_rig(id).is_empty() and doc.rig_system.active_rig_id() != id:
			doc.rig_system.set_active_rig(id)
			if _rig_panel != null:
				_rig_panel.refresh()
			_sync_rig_overlay()
	_update_history_buttons()
	_sync_transport_state()
	if _workspace == "graph" and doc != null and _timeline != null:
		select_graph_context(doc.selected_id, str(_timeline.channel()), {})
	_sync_context_state()
	_sync_shading_target()
	_sync_graph_edit_state()
	if _render_panel != null:
		_render_panel.refresh()

func _on_document_dirty_changed(_is_dirty: bool) -> void:
	_update_header()
	_update_history_buttons()

func _on_document_history_changed() -> void:
	_update_history_buttons()
	_sync_graph_edit_state()

# -------------------------------------------------------------------------
# Header and status
# -------------------------------------------------------------------------

func _update_header() -> void:
	if _workspace_bar == null:
		return
	_workspace_bar.set_workspace(_workspace)
	if doc == null:
		_workspace_bar.set_project("Untitled", false)
		return
	_workspace_bar.set_project(doc.title, doc.is_dirty())

func _update_history_buttons() -> void:
	if _workspace_bar == null:
		return
	var has_undo := doc != null and doc.can_undo()
	var has_redo := doc != null and doc.can_redo()
	_workspace_bar.set_history(has_undo, has_redo)

## Reports the renderer the engine is actually running. Godot selects a
## renderer when the process starts; the chips request one for the next launch
## and the actual value below is always read back from RenderingServer.
func _open_renderer_sheet() -> void:
	var current := Gfx.renderer_name()
	var requested := Gfx.project_renderer_request()
	_renderer_pending = current
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 10)
	var headline := Kit.label(Gfx.display_name(), 13, Kit.TEXT, 500)
	body.add_child(headline)

	var strip := _segment_strip(body)
	var group := ButtonGroup.new()
	group.allow_unpress = false
	var blocked_reasons: Array[String] = []
	var entry_notes: Array[String] = []
	for entry in Gfx.renderer_entries(OS.get_name()):
		var data: Dictionary = entry
		if not bool(data["supported"]):
			blocked_reasons.append(str(data["reason"]))
			continue
		var note := str(data.get("note", ""))
		if note != "":
			entry_notes.append(note)
		var value := str(data["value"])
		var button := Kit.text_toggle(str(data["label"]), "", true)
		_style_segment(button)
		button.button_group = group
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.button_pressed = value == current
		button.toggled.connect(func(on: bool) -> void:
			if on:
				_renderer_pending = value
		)
		strip.add_child(button)

	var rows := [
		["Renderer in use", Gfx.renderer_label(current)],
		["Project request", Gfx.renderer_label(requested)],
		["Driver", RenderingServer.get_current_rendering_driver_name()],
		["Adapter", RenderingServer.get_video_adapter_name()],
	]
	for row in rows:
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 8)
		var key := Kit.label(str(row[0]), 12, Kit.TEXT_MUTED)
		key.custom_minimum_size.x = 132
		line.add_child(key)
		var value_label := Kit.mono_label(str(row[1]), 12, Kit.TEXT)
		value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		line.add_child(value_label)
		body.add_child(line)

	for note in entry_notes:
		var note_label := Kit.label(note, 11, Kit.TEXT_MUTED)
		note_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.add_child(note_label)
	if Gfx.last_renderer_error != "":
		var error_label := Kit.label(Gfx.last_renderer_error, 11, Kit.WARNING)
		error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.add_child(error_label)

	var note := Kit.label(
		"Godot chooses the renderer before the first frame. Restart applies the selected backend with a real engine flag and never launches a backend this platform cannot use; the row above keeps reporting the renderer that is actually in use.",
		11, Kit.TEXT_DIM
	)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(note)
	for reason in blocked_reasons:
		var reason_label := Kit.label(reason, 11, Kit.TEXT_DIM)
		reason_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.add_child(reason_label)
	_overlay.show_sheet("Renderer", "Graphics backend reported by the engine", body, [
		{"text": "Close", "compact": true},
		{"text": "Restart", "primary": true, "callback": _restart_with_renderer},
	], {"width": 720.0})

func _restart_with_renderer() -> void:
	var value := _renderer_pending
	if value == "" or value == Gfx.renderer_name():
		_overlay.toast("That renderer is already running", "info", Kit.TEXT_MUTED)
		return
	# The gate lives in Gfx: it refuses a backend the platform cannot serve and
	# only ever hands back engine restart arguments it built itself.
	var result: Dictionary = Gfx.prepare_renderer_switch(value)
	if bool(result.get("blocked", false)):
		_overlay.toast(str(result.get("reason", "")), "triangle-alert", Kit.WARNING)
		return
	var args: PackedStringArray = result.get("args", PackedStringArray())
	if not bool(result.get("restart_required", false)):
		_overlay.toast("%s is already running" % Gfx.renderer_label(value), "info", Kit.TEXT_MUTED)
		return
	if args.is_empty() or DisplayServer.get_name() == "headless":
		_overlay.toast("The renderer request was stored and will apply on the next launch", "restart", Kit.WARNING)
		return
	if doc != null and doc.is_dirty():
		_save_project(false, true)
	OS.set_restart_on_exit(true, args)
	get_tree().quit()


func _open_shortcuts_sheet() -> void:
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 6)
	for pair in [
		["Space", "Play or pause"],
		["F", "Frame the selection"],
		["1 / 2 / 3 / 4", "Select, move, rotate, scale"],
		["Delete", "Remove the selected object"],
		["Ctrl+Z / Ctrl+Y", "Undo and redo"],
		["Ctrl+S", "Save the project"],
	]:
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 12)
		var key := Kit.mono_label(str(pair[0]), 12, Kit.TEXT)
		key.custom_minimum_size.x = 128
		line.add_child(key)
		var action := Kit.label(str(pair[1]), 12, Kit.TEXT_MUTED)
		action.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(action)
		body.add_child(line)
	_overlay.show_sheet("Keyboard shortcuts", "Physical keyboards and the desktop shell", body, [
		{"text": "Close", "primary": true},
	])


func _open_performance_overlay() -> void:
	_toggle_performance_overlay()

func _toggle_performance_overlay() -> void:
	if _perf_overlay == null:
		return
	if _perf_overlay.visible:
		_perf_overlay.close_overlay()
		return
	_sync_perf_overlay()
	_perf_overlay.open()

func _sync_perf_overlay() -> void:
	if _perf_overlay == null or _view == null:
		return
	var objects := 0 if doc == null else doc.objects.size()
	_perf_overlay.set_sample(Perf.sample(), objects, _total_keys(), _view.preview_size())

func _apply_perf_preferences() -> void:
	if Perf == null:
		return
	Perf.set_adaptive_quality(bool(Prefs.get_value("performance.adaptive_quality", true)))
	Perf.set_target_fps(int(Prefs.get_value("performance.target_fps", 60)))
	Perf.min_preview_scale = clampf(float(Prefs.get_value("performance.min_preview_scale", 0.6)), 0.25, 1.0)
	Perf.set_preview_update(str(Prefs.get_value("performance.preview_update", "on_demand")))
	Perf.set_preview_cap(int(Prefs.get_value("performance.preview_cap", 1920)))
	Engine.max_fps = clampi(int(Prefs.get_value("performance.max_fps", 60)), 0, 240)
	var vsync := bool(Prefs.get_value("performance.vsync", true))
	DisplayServer.window_set_vsync_mode(
		DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED
	)
	var overlay_mode := str(Prefs.get_value("performance.overlay", "compact"))
	var show_fps := bool(Prefs.get_value("editor.show_fps", true))
	if _view != null:
		_view.set_fps_visible(show_fps and overlay_mode != "off")
	if _perf_overlay != null:
		_perf_overlay.set_frame_graph(bool(Prefs.get_value("performance.frame_graph", false)))
		if overlay_mode == "full":
			_sync_perf_overlay()
			_perf_overlay.open()
		else:
			_perf_overlay.close_overlay()

func _on_perf_sample(sample: Dictionary) -> void:
	if _view != null:
		# Perf already emits at 4 Hz; forcing keeps the passive label in step
		# with the timer that produced the sample.
		_view.set_fps_value(
			float(sample.get("fps", -1.0)),
			float(sample.get("frame_ms", -1.0)), true)
	if _perf_overlay != null and _perf_overlay.visible:
		var objects := 0 if doc == null else doc.objects.size()
		var preview: Vector2i = _view.preview_size() if _view != null else Vector2i.ZERO
		_perf_overlay.set_sample(sample, objects, _total_keys(), preview)
	_update_instrumentation(sample)


func _on_timeline_notice(text_value: String) -> void:
	if _overlay != null:
		_overlay.toast(text_value, "diamond", Kit.ACCENT)


## The pane header tabs and the context pair are the same segmented state.
## `Timeline.set_mode` is idempotent, so this cannot recurse.
func _on_timeline_mode_changed(mode: String) -> void:
	if _context_bar == null:
		return
	_context_bar.set_action_active("dope", mode == "dope")
	_context_bar.set_action_active("graph", mode == "graph")


## The Scene drawer asks to collapse; only the editor owns the expanded flag.
func _on_timeline_collapse_requested() -> void:
	_set_timeline_expanded(false)

# -------------------------------------------------------------------------
# Saving and leaving
# -------------------------------------------------------------------------

func _save_project(notify: bool, automatic: bool = false) -> bool:
	if doc == null:
		return false
	var ok := Store.save_project(doc)
	_last_save_auto = automatic
	if ok:
		if notify:
			_overlay.toast("Project saved", "check", Kit.SUCCESS)
	else:
		_overlay.toast("Could not save this project", "triangle-alert", Kit.DANGER)
	_update_header()
	return ok

func _on_autosave() -> void:
	if doc == null or not doc.is_dirty() or _overlay.has_modal():
		return
	_save_project(false, true)

func save_now() -> bool:
	return _save_project(false)

func request_close() -> void:
	if _closing:
		return
	if _render_mode:
		_exit_render_mode()
		return
	if _overlay != null and _overlay.has_modal():
		_overlay.close_modal()
		return
	if doc == null or not doc.is_dirty():
		_leave(false)
		return

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	var message := Kit.label("This project has unsaved changes. Save them before returning to the project browser?", 12, Kit.TEXT_MUTED)
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(message)
	var note := Kit.label("Autosave runs every %d seconds while the editor is open." % int(AUTOSAVE_SECONDS), 9, Kit.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(note)
	_overlay.show_modal("Leave project?", "Unsaved work", body, [
		{"text": "Cancel", "compact": true},
		{
			"text": "Discard",
			"destructive": true,
			"callback": func() -> void: _leave(false)
		},
		{
			"text": "Save and leave",
			"primary": true,
			"callback": _save_and_leave,
		},
	])

func _save_and_leave() -> void:
	if _save_project(false):
		_leave(false)

func _leave(save_first: bool = false) -> void:
	if _closing:
		return
	if _render_busy:
		if _overlay != null:
			_overlay.toast("Wait for the render to finish", "film", Kit.WARNING)
		return
	if save_first and doc != null and doc.is_dirty():
		if not _save_project(false):
			return
	if _rig_float != null and _rig_float.has_method("save_geometry"):
		_rig_float.save_geometry()
	if _render_float != null and _render_float.has_method("save_geometry"):
		_render_float.save_geometry()
	_closing = true
	exit_requested.emit()

func handle_back() -> bool:
	if _look_through:
		_exit_look_through()
		return true
	if _render_mode:
		_exit_render_mode()
		return true
	if _overlay != null and _overlay.has_modal():
		_overlay.close_modal()
		return true
	if _has_open_menu():
		_close_menus()
		return true
	if _tracking_workspace != null and _tracking_workspace.is_open():
		_tracking_workspace.handle_back()
		return true
	if _graph_picker_open:
		_close_workspace_panel()
		return true
	if _graph_workspace != null:
		var graph_overlay: Control = _graph_workspace.call("workspace_overlay")
		if graph_overlay != null \
				and graph_overlay.call("mode") == WorkspacePanelScript.Mode.OVERLAY:
			_graph_workspace.call("close_overlay")
			return true
	if _material_workspace != null and _material_workspace.has_method("workspace_overlay"):
		var mat_overlay: Control = _material_workspace.call("workspace_overlay")
		if mat_overlay != null \
				and mat_overlay.call("mode") == WorkspacePanelScript.Mode.OVERLAY:
			_material_workspace.call("close_overlay")
			return true
	if _workspace_panel != null and _workspace_panel.mode() == WorkspacePanelScript.Mode.OVERLAY:
		_close_workspace_panel()
		return true
	if _rig_float != null and _rig_float.is_open():
		close_rig_float()
		return true
	if _render_float != null and _render_float.is_open():
		close_render_float()
		return true
	if _workspace != "scene":
		set_workspace("scene")
		return true
	request_close()
	return true

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED:
		if doc != null and doc.is_dirty():
			_save_project(false, true)
	elif what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		if _storage_request_open:
			_on_storage_access_return.call_deferred()


## Asks for All files access (Android 11+) so ordinary paths such as
## /sdcard/DCIM/Camera can be read and written. `retry` runs when the user
## comes back with the permission on.
func request_storage_access(retry: Callable = Callable()) -> void:
	if StorageAccess.has_all_files(true):
		if retry.is_valid():
			retry.call()
		return
	if _overlay == null:
		return
	_overlay.confirm(StorageAccess.ACCESS_TITLE, StorageAccess.ACCESS_MESSAGE, "Open settings", func() -> void:
		_pending_storage_retry = retry
		_storage_request_open = true
		Diag.note("storage", "all files access requested")
		StorageAccess.request_access()
	, false)


func _on_storage_access_return() -> void:
	if not _storage_request_open:
		return
	var granted := StorageAccess.has_all_files(true)
	if not granted and StorageAccess.is_android() and int(StorageAccess.status().get("sdk", 30)) < 30:
		# The legacy dialog answers after focus returns; wait for it.
		await get_tree().create_timer(0.6).timeout
		granted = StorageAccess.has_all_files(true)
	_storage_request_open = false
	var retry := _pending_storage_retry
	_pending_storage_retry = Callable()
	Diag.note("storage", "all files access %s" % ("granted" if granted else "still off"))
	if _settings_panel != null and is_instance_valid(_settings_panel) and _settings_panel.has_method("_rebuild"):
		_settings_panel.call("_rebuild")
	if granted:
		if _overlay != null:
			_overlay.toast("All files access is on", "check", Kit.SUCCESS)
		if retry.is_valid():
			retry.call()
	elif _overlay != null:
		_overlay.toast("All files access is still off. Use Browse to pick files instead.", "triangle-alert", Kit.WARNING)

# -------------------------------------------------------------------------
# Responsive shell
# -------------------------------------------------------------------------

func _on_graph_tab_changed(tab: String) -> void:
	Prefs.set_value("editor.graph_tab", tab)


## The transport chevron folds the Scene sheet and expands the Graph strip. The
## editor owns the difference because the same Timeline moves between mounts.
func _on_timeline_close_requested() -> void:
	if _workspace == "graph":
		_timeline.set_strip_expanded(not _timeline.strip_expanded())
	elif _workspace == "scene":
		# The Scene chevron folds the whole band, not just the sheet. The shell
		# transport row takes over again as the collapsed band.
		_set_timeline_expanded(false)
	else:
		_timeline.set_sheet_visible(not _timeline.sheet_visible())


func _on_timeline_segment_selected(span: Dictionary) -> void:
	if _graph_workspace == null:
		return
	var object_id := doc.selected_id if doc != null else ""
	var channel := str(_timeline.channel()) if _timeline != null else ""
	if not span.is_empty():
		object_id = str(span.get("object", object_id))
		channel = str(span.get("channel", channel))
	_graph_workspace.call("set_context", object_id, channel, span)
	_sync_context_state()
	_sync_assign_state()
	_sync_graph_edit_state()


## Fires after every selection mutation in the Timeline, including the taps
## that settle the selected key index after `segment_selected` has been sent.
## Reading `can_delete_key()` here is what keeps the Delete action honest.
func _on_timeline_selection_changed() -> void:
	_sync_context_state()
	_sync_assign_state()
	_sync_graph_edit_state()


func _on_timeline_graph_dropped(id: String, span: Dictionary) -> void:
	_apply_saved_graph(id, span)


## The Scene transport asks; the editor owns the overlay and the document call.
## The picker captures exactly one resolved target when it opens. It refuses
## without a saved library or a real target, states the exact reason, and never
## fabricates a span from the selection alone.
func open_graph_picker() -> bool:
	if _graph_picker_open:
		return false
	if _workspace_panel == null or doc == null or _timeline == null:
		return false
	var target := resolve_assign_target()
	var library_empty: bool = doc.animation_system == null \
		or doc.animation_system.graphs().is_empty()
	if library_empty or not bool(target.get("ok", false)):
		var reason := str(target.get("reason", ""))
		if reason == "":
			reason = "No saved graphs. Save one in the Graph Editor."
		if _overlay != null:
			_overlay.toast(reason, "triangle-alert", Kit.WARNING)
		return false
	_graph_picker_target = target.duplicate(true)
	_graph_picker_previous_content = _workspace_panel.content()
	_graph_picker_previous_mode = _workspace_panel.mode()
	_graph_picker_previous_title = _workspace_panel.state_title()
	_graph_picker_previous_badge = _workspace_panel.state_badge()
	var picker: Control = SavedGraphsPanelScene.instantiate()
	picker.name = "GraphPicker"
	_workspace_panel.set_content(picker)
	picker.call("setup", doc)
	picker.call("set_picker_mode", true)
	picker.call("set_apply_enabled", true, "")
	_graph_picker = picker
	_graph_picker_open = true
	if picker.has_signal("graph_selected") \
			and not picker.is_connected("graph_selected", _on_graph_picker_selected):
		picker.connect("graph_selected", _on_graph_picker_selected)
	_workspace_panel.set_title("Assign graph")
	_workspace_panel.set_badge("")
	_workspace_panel.set_mode(WorkspacePanelScript.Mode.OVERLAY)
	_scene_workspace.apply_overlay_width(size.x)
	_sync_context_state()
	return true


## One cleanup for every close path: header, scrim, Back and a successful
## apply. The transient picker signal is disconnected exactly once and the host
## returns to whatever it was showing before.
func close_graph_picker() -> void:
	var picker := _graph_picker
	_graph_picker = null
	_graph_picker_target.clear()
	if not _graph_picker_open and picker == null:
		_sync_assign_state()
		return
	_graph_picker_open = false
	if picker != null and is_instance_valid(picker):
		if picker.has_signal("graph_selected") \
				and picker.is_connected("graph_selected", _on_graph_picker_selected):
			picker.disconnect("graph_selected", _on_graph_picker_selected)
		if _workspace_panel != null and _workspace_panel.content() == picker:
			_workspace_panel.set_content(_graph_picker_previous_content)
		picker.queue_free()
	if _workspace_panel != null:
		_workspace_panel.set_title(_graph_picker_previous_title)
		_workspace_panel.set_badge(_graph_picker_previous_badge)
		_workspace_panel.set_mode(_graph_picker_previous_mode)
		_workspace_panel_open = _workspace_panel_is_open()
	_graph_picker_previous_content = null
	_graph_picker_previous_mode = WorkspacePanelScript.Mode.HIDDEN
	_graph_picker_previous_title = ""
	_graph_picker_previous_badge = ""
	_sync_assign_state()


func _on_graph_picker_selected(id: String) -> void:
	# The target is the one captured at open; a moved playhead or a settled
	# selection after that must not retarget the apply.
	if _graph_picker_target.is_empty():
		return
	_apply_saved_graph(id, _graph_picker_target.duplicate(true))


## The one assignment path. Document.apply_curve_graph owns the transaction, so
## there is no second wrapper, history snapshot or duplicate undo entry.
func _apply_saved_graph(id: String, span := {}) -> Dictionary:
	if doc == null:
		return {"ok": false, "id": id,
			"reason": "The animation system is not available."}
	var target: Dictionary = span.duplicate(true) if span is Dictionary else {}
	if target.is_empty() and _timeline != null:
		target = _timeline.selected_span()
	if target.is_empty():
		return {"ok": false, "id": id, "reason": "Select a segment first"}
	var object_id := str(target.get("object", doc.selected_id))
	var channel := str(target.get("channel",
		_timeline.channel() if _timeline != null else ""))
	var start := float(target.get("start", 0.0))
	var end := float(target.get("end", 0.0))
	var result: Dictionary = doc.apply_curve_graph(
		id, object_id, channel, start, end)
	if not bool(result.get("ok", false)):
		if _overlay != null:
			_overlay.toast(str(result.get("reason", "The saved graph could not be applied.")),
				"triangle-alert", Kit.WARNING)
		return result
	if _graph_picker_open:
		close_graph_picker()
	return result


# -------------------------------------------------------------------------
# Saved-graph editing: resolve, Edit, Update, Save As
# -------------------------------------------------------------------------

func _graph_library() -> Control:
	if _graph_workspace == null or not _graph_workspace.has_method("saved_graphs_panel"):
		return null
	return _graph_workspace.call("saved_graphs_panel") as Control


func editing_graph_id() -> String:
	return _graph_edit_id


func _graph_target_snapshot(target: Dictionary) -> Dictionary:
	return {
		"object": str(target.get("object", "")),
		"channel": str(target.get("channel", "")),
		"start": float(target.get("start", 0.0)),
		"end": float(target.get("end", 0.0)),
	}


func _graph_target_matches(target: Dictionary) -> bool:
	if _graph_edit_target.is_empty() or not bool(target.get("ok", false)):
		return false
	return str(target.get("object", "")) == str(_graph_edit_target.get("object", "")) \
		and str(target.get("channel", "")) == str(_graph_edit_target.get("channel", "")) \
		and absf(float(target.get("start", 0.0))
			- float(_graph_edit_target.get("start", 0.0))) <= 0.001 \
		and absf(float(target.get("end", 0.0))
			- float(_graph_edit_target.get("end", 0.0))) <= 0.001


func _graph_target_record(target: Dictionary) -> Dictionary:
	if doc == null or not bool(target.get("ok", false)):
		return {}
	var start := float(target.get("start", 0.0))
	var end := float(target.get("end", 0.0))
	var live: Dictionary = doc.segment_span_at(str(target.get("object", "")),
		str(target.get("channel", "")), (start + end) * 0.5)
	if live.is_empty() or str(live.get("kind", "")) != "record":
		return {}
	if absf(float(live.get("start", 0.0)) - start) > 0.001 \
			or absf(float(live.get("end", 0.0)) - end) > 0.001:
		return {}
	var record: Variant = live.get("record", {})
	return (record as Dictionary).duplicate(true) if record is Dictionary else {}


func _graph_edit_failure(reason: String) -> Dictionary:
	if doc != null:
		doc.last_error = reason
	return {"ok": false, "id": _graph_edit_id, "reason": reason}


## Apply the saved graph to the resolved real segment and remember the exact
## object/channel/span so Update and Save As can prove they still point there.
func edit_saved_graph(id: String) -> Dictionary:
	if doc == null or doc.animation_system == null:
		return _graph_edit_failure("The animation system is not available.")
	var saved: Dictionary = doc.animation_system.graph(id)
	if saved.is_empty():
		return _graph_edit_failure("The saved graph no longer exists.")
	var target := resolve_assign_target()
	if not bool(target.get("ok", false)):
		var reason := str(target.get("reason", ""))
		if _overlay != null and reason != "":
			_overlay.toast(reason, "triangle-alert", Kit.WARNING)
		return _graph_edit_failure(reason)
	var result: Dictionary = _apply_saved_graph(id, target)
	if not bool(result.get("ok", false)):
		return result
	_graph_edit_id = id
	_graph_edit_name = str(saved.get("name", "Curve"))
	_graph_edit_target = _graph_target_snapshot(target)
	# Land the user in the editor that owns the graph and select the span the
	# Edit resolved, not only the workspace's remembered context.
	set_workspace("graph")
	var span: Dictionary = doc.segment_span_at(str(target.get("object", "")),
		str(target.get("channel", "")),
		(float(target.get("start", 0.0)) + float(target.get("end", 0.0))) * 0.5)
	select_graph_context(str(target.get("object", "")),
		str(target.get("channel", "")), span)
	_sync_graph_edit_state()
	if _overlay != null:
		_overlay.toast("Editing " + _graph_edit_name, "pencil", Kit.SUCCESS)
	return result


## One Document transaction, same id and name. The live record must still be
## the edited span and still be cubic: a generated family never becomes a fake
## cubic copy.
func update_saved_graph() -> Dictionary:
	if doc == null or doc.animation_system == null:
		return _graph_edit_failure("The animation system is not available.")
	if _graph_edit_id == "":
		return _graph_edit_failure("Select a saved graph to edit.")
	if doc.animation_system.graph(_graph_edit_id).is_empty():
		return _graph_edit_failure("The saved graph no longer exists.")
	var target := resolve_assign_target()
	if not bool(target.get("ok", false)):
		return _graph_edit_failure(str(target.get("reason", "")))
	if not _graph_target_matches(target):
		return _graph_edit_failure(GRAPH_EDIT_STALE)
	var record := _graph_target_record(target)
	if record.is_empty():
		return _graph_edit_failure("Only cubic or preset segments can be saved as graphs.")
	if str(record.get("family", "")) == "baked":
		return _graph_edit_failure(GRAPH_EDIT_BAKED)
	var result: Dictionary = doc.update_curve_graph(_graph_edit_id,
		str(target.get("object", "")), str(target.get("channel", "")),
		float(target.get("start", 0.0)), float(target.get("end", 0.0)))
	if not bool(result.get("ok", false)):
		_sync_graph_edit_state()
		if _overlay != null:
			_overlay.toast(str(result.get("reason", "The graph could not be updated.")),
				"triangle-alert", Kit.WARNING)
		return result
	var live: Dictionary = doc.animation_system.graph(_graph_edit_id)
	_graph_edit_name = str(live.get("name", _graph_edit_name))
	_sync_graph_edit_state()
	if _overlay != null:
		_overlay.toast("Graph updated", "check", Kit.SUCCESS)
	return result


## A new record from the same resolved segment. The original is untouched and
## the new card becomes the editing target so a second Update edits the copy.
func save_saved_graph_as(graph_name: String) -> Dictionary:
	if doc == null or doc.animation_system == null:
		return _graph_edit_failure("The animation system is not available.")
	var target := resolve_assign_target()
	if not bool(target.get("ok", false)):
		return _graph_edit_failure(str(target.get("reason", "")))
	if not _graph_edit_target.is_empty() and not _graph_target_matches(target):
		return _graph_edit_failure(GRAPH_EDIT_STALE)
	var record := _graph_target_record(target)
	if record.is_empty():
		return _graph_edit_failure("Only cubic or preset segments can be saved as graphs.")
	if str(record.get("family", "")) == "baked":
		return _graph_edit_failure(GRAPH_EDIT_BAKED)
	var result: Dictionary = doc.save_curve_graph(graph_name,
		str(target.get("object", "")), str(target.get("channel", "")),
		float(target.get("start", 0.0)), float(target.get("end", 0.0)))
	if not bool(result.get("ok", false)):
		_sync_graph_edit_state()
		if _overlay != null:
			_overlay.toast(str(result.get("reason", "The graph could not be saved.")),
				"triangle-alert", Kit.WARNING)
		return result
	var graph_id := str(result.get("id", ""))
	var stored: Dictionary = result.get("graph", {})
	_graph_edit_id = graph_id
	_graph_edit_name = str(stored.get("name", graph_name.strip_edges()))
	_graph_edit_target = _graph_target_snapshot(target)
	_sync_graph_edit_state()
	if _overlay != null:
		_overlay.toast("Graph saved as " + _graph_edit_name, "check", Kit.SUCCESS)
	return result


## The library's cards and its Update/Save As bar read one resolver pass. The
## card gate follows the target; the bar additionally requires the captured
## span and a cubic record.
func _sync_graph_edit_state() -> void:
	var library := _graph_library()
	if library == null or doc == null:
		return
	var target := resolve_assign_target()
	var target_ok := bool(target.get("ok", false))
	var target_reason := str(target.get("reason", ""))
	if library.has_method("set_edit_available"):
		library.call("set_edit_available", target_ok, target_reason)
	if _graph_edit_id == "":
		if library.has_method("clear_editing"):
			library.call("clear_editing")
		return
	var stored: Dictionary = doc.animation_system.graph(_graph_edit_id) \
		if doc.animation_system != null else {}
	if stored.is_empty():
		_graph_edit_id = ""
		_graph_edit_name = ""
		_graph_edit_target = {}
		if library.has_method("clear_editing"):
			library.call("clear_editing")
		return
	if _graph_edit_name == "":
		_graph_edit_name = str(stored.get("name", "Curve"))
	if library.has_method("set_editing"):
		library.call("set_editing", _graph_edit_id, _graph_edit_name)
	var update_ok := false
	var update_reason := target_reason
	if not target_ok:
		update_reason = target_reason
	elif not _graph_target_matches(target):
		update_reason = GRAPH_EDIT_STALE
	else:
		var record := _graph_target_record(target)
		if record.is_empty():
			update_reason = "Only cubic or preset segments can be saved as graphs."
		elif str(record.get("family", "")) == "baked":
			update_reason = GRAPH_EDIT_BAKED
		else:
			update_ok = true
	if library.has_method("set_update_enabled"):
		library.call("set_update_enabled", update_ok, update_reason)


func _on_graph_library_changed() -> void:
	_sync_graph_edit_state()


func _on_document_keyframes_changed(_id: String) -> void:
	_sync_graph_edit_state()


func _on_library_graph_selected(id: String) -> void:
	edit_saved_graph(id)


func _on_library_update_requested() -> void:
	update_saved_graph()


func _on_library_save_as_requested() -> void:
	if doc == null or _overlay == null or _graph_edit_id == "":
		return
	var target := resolve_assign_target()
	if not bool(target.get("ok", false)) or not _graph_target_matches(target):
		if _overlay != null:
			_overlay.toast(GRAPH_EDIT_STALE, "triangle-alert", Kit.WARNING)
		return
	_overlay.prompt("Save graph as", "Create a new saved graph from this segment.",
		(_graph_edit_name + " copy") if _graph_edit_name != "" else "Curve",
		"Graph name", _on_graph_save_as_submitted, "Save As")


func _on_graph_save_as_submitted(name: String) -> void:
	save_saved_graph_as(name)


func _on_timeline_channel_selected(channel: String) -> void:
	if _graph_workspace == null or doc == null:
		return
	_graph_workspace.call("set_context", doc.selected_id, channel, {})
	_sync_context_state()
	_sync_assign_state()
	_sync_graph_edit_state()


func _on_graph_context_requested(object_id: String, channel: String) -> void:
	select_graph_context(object_id, channel, {})


## The one graph selection entry point. The Timeline is moved first, then the
## workspace stores the same span so the row and the canvas cannot disagree.
func select_graph_context(object_id: String, channel: String, span := {}) -> void:
	if doc == null:
		return
	if doc.selected_id != object_id and doc.has_method("set_selection"):
		doc.set_selection(object_id)
	if _timeline != null:
		if channel != "":
			_timeline.set_channel(channel)
		_timeline.select_span(span)
	if _graph_workspace != null:
		var graph_channel := channel
		if graph_channel == "" and _timeline != null:
			graph_channel = str(_timeline.channel())
		_graph_workspace.call("set_context", object_id, graph_channel, span)
	_sync_context_state()
	_sync_assign_state()
	_sync_graph_edit_state()


## Empty when the current Graph span can be saved; otherwise the library's own
## refusal string so the row and Document.save_curve_graph stay one contract.
func _graph_save_reason() -> String:
	if doc == null or _graph_workspace == null:
		return "Only cubic or preset segments can be saved as graphs."
	var span: Dictionary = _graph_workspace.call("context_span")
	if span.is_empty() or str(span.get("kind", "")) != "record":
		return "Only cubic or preset segments can be saved as graphs."
	var record = span.get("record", {})
	if record is Dictionary and str((record as Dictionary).get("family", "")) == "baked":
		return "Baked segments carry keys. Convert to cubic before saving."
	return ""


func _save_graph_with_name(name: String) -> Dictionary:
	if doc == null or _graph_workspace == null:
		return {"ok": false, "reason": "The animation system is not available."}
	var span: Dictionary = _graph_workspace.call("context_span")
	var object_id := str(span.get("object", doc.selected_id))
	var channel := str(span.get("channel", _timeline.channel() if _timeline != null else ""))
	var start := float(span.get("start", 0.0))
	var end := float(span.get("end", 0.0))
	return doc.save_curve_graph(name, object_id, channel, start, end)


func _rename_graph_with_name(id: String, name: String) -> Dictionary:
	if doc == null:
		return {"ok": false, "reason": "The animation system is not available."}
	return doc.rename_curve_graph(id, name)


func _open_save_graph_sheet() -> void:
	if doc == null or _overlay == null:
		return
	var reason := _graph_save_reason()
	if reason != "":
		_overlay.toast(reason, "triangle-alert", Kit.WARNING)
		return
	_overlay.prompt("Save graph", "Reuse this curve shape on any channel.",
		"Curve", "Graph name", _on_graph_save_submitted, "Save")


func _on_graph_save_submitted(name: String) -> void:
	var result := _save_graph_with_name(name)
	if _overlay != null:
		if bool(result.get("ok", false)):
			_overlay.toast("Graph saved", "check", Kit.SUCCESS)
		else:
			_overlay.toast(str(result.get("reason", "Graph could not be saved.")),
				"triangle-alert", Kit.WARNING)


func _on_graph_rename_requested(id: String) -> void:
	if doc == null or _overlay == null:
		return
	var record: Dictionary = doc.animation_system.graph(id) \
		if doc.animation_system != null else {}
	_overlay.prompt("Rename graph", "The curve shape stays unchanged.",
		str(record.get("name", "Curve")), "Graph name",
		func(name: String) -> void: _on_graph_rename_submitted(id, name), "Rename")


func _on_graph_rename_submitted(id: String, name: String) -> void:
	var result := _rename_graph_with_name(id, name)
	if _overlay != null:
		if bool(result.get("ok", false)):
			_overlay.toast("Graph renamed", "check", Kit.SUCCESS)
		else:
			_overlay.toast(str(result.get("reason", "Graph could not be renamed.")),
				"triangle-alert", Kit.WARNING)


func _on_graph_delete_requested(id: String) -> void:
	if doc == null:
		return
	var result: Dictionary = doc.delete_curve_graph(id)
	if _overlay != null:
		if bool(result.get("ok", false)):
			_overlay.toast("Graph deleted", "trash-2", Kit.SUCCESS)
		else:
			_overlay.toast(str(result.get("reason", "Graph could not be deleted.")),
				"triangle-alert", Kit.WARNING)


func _open_graph_component_menu(anchor: Button) -> void:
	if anchor == null or _timeline == null:
		return
	var graph: Control = _timeline.segment_graph()
	if graph == null:
		return
	var components := ["all", "x", "y", "z"]
	var labels := ["All", "X", "Y", "Z"]
	var active := str(graph.call("component")) if graph.has_method("component") else "all"
	var menu := PopupMenu.new()
	for i in range(components.size()):
		menu.add_check_item(labels[i], i)
		menu.set_item_checked(i, components[i] == active)
	menu.id_pressed.connect(func(index: int) -> void:
		if index >= 0 and index < components.size():
			graph.call("set_component", components[index])
			_sync_context_state()
		menu.queue_free()
	)
	menu.popup_hide.connect(menu.queue_free)
	# The channel menu uses the same transient-anchor pattern: parenting to the
	# button puts the popup under it instead of at the editor origin.
	anchor.add_child(menu)
	menu.popup_on_parent(Rect2(0.0, anchor.size.y, 1.0, 1.0))


func _on_resized() -> void:
	_apply_shell()


## Moves the one Timeline and the one SegmentGraph between their workspace
## mounts. Parent checks keep the pass idempotent; Material leaves both alive
## under the previous mount and only hides them.
func _apply_workspace_mounts(scene: bool) -> void:
	if _timeline == null:
		return
	var graph := _graph_workspace
	if scene:
		_timeline.attach_segment_graph()
		_timeline.set_strip_mode(false)
		_timeline.set_dope_only(true)
		_scene_workspace.mount_timeline(_timeline)
		_timeline.visible = _timeline_expanded
		if graph != null and graph.has_method("bind_timeline"):
			graph.call("bind_timeline", _timeline)
		if graph != null and graph.has_method("close_overlay"):
			graph.call("close_overlay")
		if _material_workspace != null and _material_workspace.has_method("close_overlay"):
			_material_workspace.call("close_overlay")
		return
	if _workspace == "graph" and graph != null:
		if _material_workspace != null and _material_workspace.has_method("close_overlay"):
			_material_workspace.call("close_overlay")
		_timeline.set_dope_only(false)
		var segment = _timeline.detach_segment_graph() as Control
		var canvas: Control = graph.call("canvas_mount")
		if segment != null and canvas != null:
			if segment.get_parent() != canvas:
				if segment.get_parent() != null:
					segment.get_parent().remove_child(segment)
				canvas.add_child(segment)
			segment.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			segment.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			segment.size_flags_vertical = Control.SIZE_EXPAND_FILL
			segment.visible = true
		var mount: Control = graph.call("timeline_mount")
		if mount != null and _timeline.get_parent() != mount:
			if _timeline.get_parent() != null:
				_timeline.get_parent().remove_child(_timeline)
			mount.add_child(_timeline)
		_timeline.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_timeline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_timeline.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_timeline.visible = true
		_timeline.set_strip_mode(true)
		var want_expanded := bool(Prefs.get_value("ui.graph_strip_expanded", false))
		if _timeline.strip_expanded() != want_expanded:
			_timeline.set_strip_expanded(want_expanded)
		if graph.has_method("bind_timeline"):
			graph.call("bind_timeline", _timeline)
		graph.call("set_available_width", size.x)
		return
	_timeline.visible = false
	var detached = _timeline.segment_graph() as Control
	if detached != null:
		detached.visible = false
	if graph != null and graph.has_method("close_overlay"):
		graph.call("close_overlay")
	if _workspace == "material" and _material_workspace != null \
			and _material_workspace.has_method("set_available_width"):
		_material_workspace.call("set_available_width", size.x)


## Arranges the shell for the current workbench mode. Idempotent: it is safe to
## call on every resize, mode change and preference change.
func _apply_shell() -> void:
	if _workspace_panel == null or not is_inside_tree():
		return
	# Render mode owns the whole frame. A resize or preference change must not
	# re-show the workbench chrome over the live image; exiting render mode
	# reapplies the shell in one pass.
	if _render_mode:
		return
	_short = size.y < SHORT_MAX_HEIGHT
	var scene := _workspace == "scene"
	_layout.add_theme_constant_override("separation", int(Kit.GUTTER))
	_stage_host.visible = scene
	if _viewport_host != null:
		_viewport_host.visible = scene
	_stage_host.custom_minimum_size.y = 96.0 if _short else 120.0
	_stage_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_timeline.set_short_layout(_short)
	_workspace_bar.set_layout_mode(layout_mode())
	_workspace_bar.set_available_width(size.x)
	_workspace_bar.set_workspace(_workspace)
	if _workspace_bar.has_method("set_scene_toggles_visible"):
		_workspace_bar.call("set_scene_toggles_visible", scene and not _look_through)
	if _workspace_bar.has_method("set_compact_drawer_mode"):
		_workspace_bar.call("set_compact_drawer_mode", size.x < 640.0)
	_context_bar.set_layout_mode(layout_mode())
	# The merged strip scrolls; its own More overflow would hide tools behind a
	# second menu. An unbounded budget keeps every action in the scroll row.
	_context_bar.set_available_width(-1.0)
	_transport_bar.set_layout_mode(layout_mode())
	if _tool_rail != null and _tool_rail.has_method("set_touch_mode"):
		_tool_rail.call("set_touch_mode", layout_mode() != "desktop" or DisplayServer.is_touchscreen_available())
	if _contextual_strip != null and _contextual_strip.has_method("set_touch_mode"):
		_contextual_strip.call("set_touch_mode", layout_mode() != "desktop" or DisplayServer.is_touchscreen_available())
	_instrumentation.visible = _instrumentation_visible and layout_mode() == "desktop"
	if _overlay != null:
		_overlay.set_layout_mode(layout_mode())
	_timeline.set_chrome_mode(layout_mode())
	var float_touch := DisplayServer.is_touchscreen_available() or layout_mode() != "desktop"
	if _rig_float != null and _rig_float.has_method("set_touch_mode"):
		_rig_float.set_touch_mode(float_touch)
	if _render_float != null and _render_float.has_method("set_touch_mode"):
		_render_float.set_touch_mode(float_touch)
	_timeline.set_dope_only(scene)
	# SceneWorkspace already starts below the top bar; the overlay never
	# insets itself a second time.
	_workspace_panel.set_top_bar_height(0.0)

	_scene_workspace.visible = scene
	_graph_workspace.visible = _workspace == "graph"
	_material_workspace.visible = _workspace == "material"
	var modeling := scene and _studio_mode == "model"
	if _timeline_panel != null:
		_timeline_panel.visible = scene and not modeling
	_apply_workspace_mounts(scene)
	if scene:
		_scene_workspace.set_timeline_expanded(_timeline_expanded and not modeling)

	var docked := scene and _drawer_pinned and size.x >= RIGHT_COLUMN_MIN_WIDTH
	if not docked and _drawer_pinned:
		_drawer_pinned = false
	if docked and not _graph_picker_open:
		_workspace_panel_open = false
		_hide_workspace_panel()
		# The wrappers move into the right column below. Drop the overlay's
		# reference so a later undock re-hosts the instance instead of showing
		# an empty panel that still points at the hidden column.
		_workspace_panel.set_content(null)
	_dock_scene_panels(docked)

	# Camera look-through is the clean document view: the top bar keeps only
	# Back, the camera chip and Exit, while every editing row and the workspace
	# panel yield their height to the stage. The branch survives every resize
	# and preference change because it is derived from the live flags.
	if _look_through:
		_workspace_bar.set_camera_mode(_camera_name(_look_camera_id))
		_context_bar.visible = false
		_transport_bar.visible = false
		if _scene_workspace != null and _scene_workspace.has_method("set_hud_visible"):
			_scene_workspace.call("set_hud_visible", false)
		if _view != null and _view.has_method("set_hud_right_inset"):
			_view.call("set_hud_right_inset", 0.0)
		if _timeline_panel != null:
			_timeline_panel.visible = false
		_workspace_panel.set_mode(WorkspacePanelScript.Mode.HIDDEN)
		_rig_float.visible = false
		_render_float.visible = false
		_stage_host.visible = true
		if _viewport_host != null:
			_viewport_host.visible = true
		_stage_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_timeline.set_available_width(size.x)
		_refresh_chrome_values()
		return

	_workspace_bar.set_camera_mode("")
	_context_bar.visible = not scene
	if _scene_workspace != null and _scene_workspace.has_method("set_hud_visible"):
		_scene_workspace.call("set_hud_visible", scene)
	# The expanded Scene band owns its one transport row inside the Timeline.
	_transport_bar.visible = scene and not _timeline_expanded and not modeling
	if modeling:
		_timeline.visible = false
	_update_workspace_panel()
	_sync_context_actions()
	_sync_transport_state()
	# The Scene right column takes real width from the stage; floats sit above
	# the stage and never reserve layout width.
	_sync_float_safe_rects()
	if _rig_float != null:
		_rig_float.visible = _rig_float.is_open() and scene
	if _render_float != null:
		_render_float.visible = _render_float.is_open() and scene
	_timeline.set_available_width(maxf(
		size.x - (_scene_workspace.column_width()
			if docked and _scene_workspace.right_column_visible() else 0.0), 320.0))
	_refresh_chrome_values()


## Docks the scene tree and inspector wrappers in the Scene right column at
## wide sizes. Below the break they keep their wrapping but the column yields
## to the overlay host.
func _dock_scene_panels(docked: bool) -> void:
	_scene_workspace.set_right_column_docked(docked)
	var column: VBoxContainer = _scene_workspace.right_column()
	if column == null or not docked:
		if _modeling_panel != null and is_instance_valid(_modeling_panel):
			_modeling_panel.visible = (_studio_mode == "model" and _workspace_panel != null and _workspace_panel.content() == _modeling_panel)
		return
	var modeling := _studio_mode == "model"
	if modeling:
		_ensure_modeling_panel()
		if _modeling_panel.get_parent() != column:
			if _modeling_panel.get_parent() != null:
				_modeling_panel.get_parent().remove_child(_modeling_panel)
			column.add_child(_modeling_panel)
		_modeling_panel.visible = true
	elif _modeling_panel != null and is_instance_valid(_modeling_panel):
		_modeling_panel.visible = false
	for id in ["outliner", "inspector"]:
		var panel: PanelContainer = _outliner_panel if id == "outliner" \
			else _inspector_panel
		if panel == null:
			continue
		if panel.get_parent() != column:
			if panel.get_parent() != null:
				panel.get_parent().remove_child(panel)
			column.add_child(panel)
		panel.visible = (not modeling) and (not _scene_workspace.panel_hidden(id))


func _toggle_modeling_overlay() -> void:
	if _workspace != "scene" or _workspace_panel == null:
		return
	_ensure_modeling_panel()
	if _scene_workspace.right_column_docked():
		# The docked column always owns the Modeling panel while this mode is
		# active; there is nothing to toggle without hiding the mode itself.
		return
	if _workspace_panel_is_open() and _workspace_panel.content() == _modeling_panel:
		_workspace_panel_open = false
		_hide_workspace_panel()
	else:
		_workspace_panel.set_content(_modeling_panel)
		_workspace_panel.set_title("Modeling")
		_workspace_panel.set_badge("")
		_modeling_panel.visible = true
		_workspace_panel_open = true
	_apply_shell()


## One overlay host for the Scene tree and Inspector below 1024 dp. Shading is
## mounted in the Material workspace; Rig and Render are floats.
func _update_workspace_panel() -> void:
	var mode := WorkspacePanelScript.Mode.HIDDEN
	var right_inset := 0.0
	if _workspace == "scene" \
			and (_workspace_panel_open or _graph_picker_open) \
			and _workspace_panel.content() != null:
		mode = WorkspacePanelScript.Mode.OVERLAY
		_scene_workspace.apply_overlay_width(size.x)
		if _workspace_panel.has_method("set_scrim_enabled"):
			_workspace_panel.call("set_scrim_enabled", size.x < 600.0 or _graph_picker_open)
		var content: Control = _workspace_panel.content()
		var is_scene_drawer: bool = (content == _outliner_panel or content == _inspector_panel) and not _graph_picker_open
		if _workspace_panel.has_method("set_tabs"):
			if is_scene_drawer:
				_drawer_tab = "outliner" if content == _outliner_panel else "inspector"
				_workspace_panel.call("set_tabs", [
					{"id": "outliner", "label": "Tree"},
					{"id": "inspector", "label": "Props"},
				], _drawer_tab)
			else:
				_workspace_panel.call("set_tabs", [], "")
		if _workspace_panel.has_method("set_pin_visible"):
			_workspace_panel.call("set_pin_visible",
				size.x >= RIGHT_COLUMN_MIN_WIDTH and not _graph_picker_open, _drawer_pinned)
		right_inset = minf(maxf(0.0, size.x - 16.0), 320.0)
	else:
		if _workspace_panel.has_method("set_tabs"):
			_workspace_panel.call("set_tabs", [], "")
		if _workspace_panel.has_method("set_pin_visible"):
			_workspace_panel.call("set_pin_visible", false, false)
	_workspace_panel.set_mode(mode)
	if _view != null and _view.has_method("set_hud_right_inset"):
		_view.call("set_hud_right_inset", right_inset)
	if _scene_workspace != null and _scene_workspace.has_method("set_hud_right_inset"):
		_scene_workspace.call("set_hud_right_inset", right_inset)
	_update_rig_badge()


## Scene tree and Inspector share the one overlay slot. Opening either closes
## the other; tapping the action that is already showing closes the panel. The
## Scene workspace owns the docked fold and the overlay slot; the editor only
## mirrors the open flag for context state, Back precedence and render chrome.
func _toggle_scene_panel(kind := "scene") -> void:
	if _workspace != "scene" or _workspace_panel == null:
		return
	var id := "outliner" if kind == "scene" or kind == "outliner" else "inspector"
	_drawer_tab = id
	if _scene_workspace.right_column_docked():
		# Docked panels hide completely and release their width.
		_scene_workspace.set_panel_hidden(id,
			not _scene_workspace.panel_hidden(id))
		if _scene_workspace.panel_hidden("outliner") and _scene_workspace.panel_hidden("inspector"):
			_drawer_pinned = false
	else:
		# The floating drawer keeps the one-slot toggle behaviour.
		_scene_workspace.toggle_panel(id)
		var target: PanelContainer = _outliner_panel if id == "outliner" \
			else _inspector_panel
		var showing: bool = _workspace_panel_is_open() \
			and _workspace_panel.content() == target
		_scene_workspace.set_panel_hidden(id, not showing, false)
	_workspace_panel_open = _workspace_panel.mode() == \
		WorkspacePanelScript.Mode.OVERLAY
	_apply_shell()


func _on_scene_panel_hidden_changed(_id: String, _hidden: bool) -> void:
	# Docked hides are immediate; the narrow overlay flag follows the slot.
	if not _scene_workspace.right_column_docked():
		_workspace_panel_open = _workspace_panel_is_open()
	_sync_context_state()
	if is_inside_tree():
		_apply_shell()


func _hide_workspace_panel() -> void:
	if _workspace_panel != null:
		_workspace_panel.set_mode(WorkspacePanelScript.Mode.HIDDEN)


func _workspace_panel_is_open() -> bool:
	return _workspace_panel != null \
		and _workspace_panel.mode() == WorkspacePanelScript.Mode.OVERLAY \
		and _workspace_panel.content() != null


func _close_workspace_panel() -> void:
	var had_picker := _graph_picker_open
	close_graph_picker()
	if not had_picker:
		_workspace_panel_open = false
		_hide_workspace_panel()
	_apply_shell()


func _on_workspace_panel_closed() -> void:
	var had_picker := _graph_picker_open
	close_graph_picker()
	if not had_picker:
		_workspace_panel_open = false
	_apply_shell()


func _refresh_chrome_values() -> void:
	if doc != null:
		_update_header()
	_update_history_buttons()
	_update_instrumentation()


## The desktop-only instrumentation strip. It shares the Performance sample but
## has its own session flag; nothing is written to preferences.
func _update_instrumentation(sample: Dictionary = {}) -> void:
	if _instrumentation == null or _instrumentation_label == null:
		return
	if not _instrumentation.visible:
		return
	if sample.is_empty():
		sample = Perf.sample()
	var fps := int(round(float(sample.get("fps", 0.0))))
	var frame_ms := float(sample.get("frame_ms", 0.0))
	_instrumentation_label.text = "%d FPS  ·  %.1f ms  ·  %s" % [
		fps, frame_ms, Gfx.renderer_name(),
	]


func _toggle_instrumentation() -> void:
	_instrumentation_visible = not _instrumentation_visible
	_apply_shell()
	if _instrumentation_visible:
		_update_instrumentation()


## The stage host's height drives any stage-relative layout. During the first
## shell pass the container has not been laid out yet, so keep a real floor.
func _stage_height() -> float:
	if _stage_host == null:
		return 120.0
	return maxf(_stage_host.stage_rect().size.y, 120.0)


func _apply_collapsed_sections() -> void:
	var raw = Prefs.get_value("editor.collapsed_sections", [])
	var sections: Array = []
	if raw is Array:
		sections.assign(raw)
	for section in ["outliner", "inspector"]:
		var expanded := not sections.has(section)
		var key := "ui.scene.%s_expanded" % section
		if Prefs.has_explicit(key):
			expanded = bool(Prefs.get_value(key, true))
		_set_section_collapsed(section, not expanded, false)


## Restores the Scene panels the user fully hid. These are separate from the
## per-section collapse: a hidden panel leaves the column entirely.
func _apply_hidden_sections() -> void:
	if _scene_workspace == null or not _scene_workspace.has_method("set_panel_hidden"):
		return
	for section in ["outliner", "inspector"]:
		var hidden := true if not _drawer_pinned else bool(Prefs.get_value("ui.scene.%s_hidden" % section, false))
		_scene_workspace.set_panel_hidden(section, hidden, false)


func _set_section_collapsed(section: String, collapsed: bool, persist: bool = true) -> void:
	var panel: Control = _outliner if section == "outliner" else _inspector
	if panel == null:
		return
	panel.set_collapsed(collapsed)
	if _scene_workspace != null:
		_scene_workspace.set_panel_collapsed(section, collapsed)
	if persist:
		var raw = Prefs.get_value("editor.collapsed_sections", [])
		var sections: Array = []
		if raw is Array:
			sections.assign(raw)
		var found := sections.has(section)
		if collapsed and not found:
			sections.append(section)
		elif not collapsed and found:
			sections.erase(section)
		Prefs.set_value("editor.collapsed_sections", sections)
		Prefs.set_value("ui.scene.%s_expanded" % section, not collapsed)
	if is_inside_tree() and _workspace_panel != null:
		_apply_shell()


## Puts the clip clock back where the sequence took over. Runs on the actual
## sequence stop (lane pause, Space, natural end or stop_sequence), never while
## it still runs.
func _restore_clip_after_sequence() -> void:
	if doc == null or not _sequence_was_playing or doc.is_sequence_playing() or _restoring_clip:
		return
	_sequence_was_playing = false
	_restoring_clip = true
	# Not silent: the dope sheet and clip lane must show the restored playhead.
	doc.seek(_clip_time_before_sequence)
	_clip_time_before_sequence = float(doc.current_time)
	_restoring_clip = false

func _on_chrome_action(action: String) -> void:
	match action:
		"back":
			handle_back()
		"undo":
			_undo()
		"redo":
			_redo()
		"save":
			_save_project(true)
		"menu":
			_open_project_menu(_workspace_bar.action_button("menu"))
		"add":
			_open_add_sheet()
		"scene_tree":
			_toggle_scene_panel("scene")
		"inspector":
			_toggle_scene_panel("inspector")
		"panel":
			_toggle_scene_panel(_drawer_tab)
		"render":
			if _render_float != null and _render_float.is_open():
				close_render_float()
			else:
				open_render_float()
			_sync_context_state()


## A shrink that would delete keys asks first. The timeline has already left
## the document untouched; confirming applies the exact requested length.
func _on_timeline_duration_confirmation(value: float, message: String) -> void:
	var target := clampf(value, 0.25, 3600.0)
	_duration_confirm_pending = target
	_overlay.confirm("Shorten the clip?", message, "Shorten", func() -> void:
		# The apply path owns the transaction; clearing the marker first keeps
		# the modal_closed handler from cancelling it on the way out.
		_duration_confirm_pending = -1.0
		if _timeline != null:
			_timeline.apply_duration(target)
	)


## Every close that was not the confirm callback restores the untouched field.
func _on_overlay_modal_closed() -> void:
	if _duration_confirm_pending < 0.0:
		return
	_duration_confirm_pending = -1.0
	if _timeline != null:
		_timeline.cancel_duration()


# -------------------------------------------------------------------------
# Tools, editing and shortcuts
# -------------------------------------------------------------------------

func _select_tool(tool_id: String) -> void:
	_tool = tool_id
	if _view != null:
		_view.set_tool(_tool)
	_sync_context_state()

func _focus_selection() -> void:
	if _view != null:
		_view.focus_selection()

func _on_view_grid_changed(enabled: bool) -> void:
	if _context_bar != null:
		_sync_context_state()

func _undo() -> void:
	if doc == null or not doc.can_undo():
		return
	doc.undo()
	_update_header()
	_update_history_buttons()

func _redo() -> void:
	if doc == null or not doc.can_redo():
		return
	doc.redo()
	_update_header()
	_update_history_buttons()

func _unhandled_key_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	if _overlay != null and _overlay.has_modal():
		return
	if key.ctrl_pressed or key.meta_pressed:
		match key.keycode:
			KEY_Z:
				if key.shift_pressed:
					_redo()
				else:
					_undo()
				get_viewport().set_input_as_handled()
			KEY_Y:
				_redo()
				get_viewport().set_input_as_handled()
			KEY_S:
				_save_project(true)
				get_viewport().set_input_as_handled()
		return
	match key.keycode:
		KEY_SPACE:
			if doc != null:
				if doc.is_sequence_playing():
					doc.pause_sequence()
				else:
					doc.toggle_play()
			get_viewport().set_input_as_handled()
		KEY_F:
			_focus_selection()
			get_viewport().set_input_as_handled()
		KEY_DELETE:
			if doc != null and doc.selected_id != "":
				doc.delete_selected()
			get_viewport().set_input_as_handled()
		KEY_1:
			_select_tool("select")
		KEY_2:
			_select_tool("move")
		KEY_3:
			_select_tool("rotate")
		KEY_4:
			_select_tool("scale")
		KEY_ESCAPE:
			if _workspace_panel != null and \
					_workspace_panel.mode() == WorkspacePanelScript.Mode.OVERLAY:
				_close_workspace_panel()
				get_viewport().set_input_as_handled()
			elif _workspace != "scene":
				set_workspace("scene")
				get_viewport().set_input_as_handled()

# -------------------------------------------------------------------------
# Add object sheet
# -------------------------------------------------------------------------

func _open_add_sheet() -> void:
	if doc == null:
		return
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 6)

	body.add_child(Kit.section_label("Geometry"))
	var geometry := GridContainer.new()
	geometry.columns = 2
	geometry.add_theme_constant_override("h_separation", 5)
	geometry.add_theme_constant_override("v_separation", 5)
	body.add_child(geometry)
	geometry.add_child(_sheet_button("Cube", "box", _add_primitive.bind("box")))
	geometry.add_child(_sheet_button("Sphere", "circle", _add_primitive.bind("sphere")))
	geometry.add_child(_sheet_button("Cylinder", "cylinder", _add_primitive.bind("cylinder")))
	geometry.add_child(_sheet_button("Cone", "cone", _add_primitive.bind("cone")))
	geometry.add_child(_sheet_button("Torus", "torus", _add_primitive.bind("torus")))
	geometry.add_child(_sheet_button("Plane", "square", _add_primitive.bind("plane")))
	geometry.add_child(_sheet_button("3D Text", "type", _add_text.bind(true)))
	geometry.add_child(_sheet_button("Text", "type", _add_text.bind(false)))

	body.add_child(Kit.vsep())
	body.add_child(Kit.section_label("Scene"))
	var scene_grid := GridContainer.new()
	scene_grid.columns = 2
	scene_grid.add_theme_constant_override("h_separation", 5)
	scene_grid.add_theme_constant_override("v_separation", 5)
	body.add_child(scene_grid)
	scene_grid.add_child(_sheet_button("Empty", "circle-dot-dashed", _add_empty))
	scene_grid.add_child(_sheet_button("Camera", "camera", _add_camera))
	scene_grid.add_child(_sheet_button("Key light", "sun", _add_directional_light))
	scene_grid.add_child(_sheet_button("Omni light", "circle-dot", _add_omni_light))
	scene_grid.add_child(_sheet_button("Spot light", "cone", _add_spot_light))
	scene_grid.add_child(_sheet_button("Area light", "lightbulb", _add_area_light))
	if Features.rig_authoring:
		scene_grid.add_child(_sheet_button("Rig", "bone", _add_rig))
	scene_grid.add_child(_sheet_button("Group", "folder", _add_group))
	scene_grid.add_child(_sheet_button("Editable Mesh", "box", _add_editable_mesh))
	scene_grid.add_child(_sheet_button("Particle System", "sparkles", _add_particle))
	scene_grid.add_child(_sheet_button("Cloth", "layers", _add_cloth))
	scene_grid.add_child(_sheet_button("Force Field", "gauge", _add_force_field))

	body.add_child(Kit.vsep())
	body.add_child(Kit.section_label("Assets"))
	var asset_grid := GridContainer.new()
	asset_grid.columns = 2
	asset_grid.add_theme_constant_override("h_separation", 5)
	asset_grid.add_theme_constant_override("v_separation", 5)
	body.add_child(asset_grid)
	asset_grid.add_child(_sheet_button("Import 3D model", "upload", _pick_model))
	asset_grid.add_child(_sheet_button("Sky HDRI", "sun", _pick_sky_hdri))
	asset_grid.add_child(_sheet_button("Audio", "audio-wave", _add_audio_entry))
	asset_grid.add_child(_sheet_button("Video reference", "video", _add_video_reference_entry))

	_overlay.show_sheet("Add object", "Scene elements are independent and can be keyed immediately. Primitives are placed on the ground at the center of the current view.", body, [
		{"text": "Close", "compact": true},
	], {"max_height": 640.0})

func _sheet_button(text_value: String, icon_name: String, action: Callable) -> Button:
	var button := Kit.text_button(text_value, icon_name, false, true)
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.custom_minimum_size = Vector2(44, Kit.FIELD)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(func() -> void:
		_overlay.close_modal()
		action.call()
	)
	return button

func _spawn_point() -> Vector3:
	var center := Vector3(0, 0, 0)
	if _view != null:
		center = _view.target
	return Vector3(snappedf(center.x, 0.25), 0.0, snappedf(center.z, 0.25))

func _add_primitive(kind: String) -> void:
	if doc == null:
		return
	var at := _spawn_point()
	at.y = 0.01 if kind == "plane" else 0.5
	doc.add_primitive(kind, at)
	_overlay.toast("%s added" % kind.capitalize(), "check", Kit.SUCCESS)

func _add_empty() -> void:
	if doc == null:
		return
	doc.add_empty(_spawn_point())
	_overlay.toast("Empty added", "check", Kit.SUCCESS)


func _add_group() -> void:
	if doc == null:
		return
	doc.add_group("Group", _spawn_point())
	_overlay.toast("Group added", "folder", Kit.SUCCESS)


func _add_editable_mesh() -> void:
	if doc == null:
		return
	var at := _spawn_point()
	at.y = 0.5
	doc.add_editable_mesh("box", at)
	_overlay.toast("Editable mesh added", "box", Kit.SUCCESS)


func _add_particle() -> void:
	if doc == null:
		return
	var at := _spawn_point()
	at.y = 0.2
	doc.add_particle("fire", at)
	_overlay.toast("Particle system added", "sparkles", Kit.SUCCESS)


func _add_cloth() -> void:
	if doc == null:
		return
	var at := _spawn_point()
	at.y = 2.0
	doc.add_cloth(at)
	_overlay.toast("Cloth added", "layers", Kit.SUCCESS)


func _add_force_field() -> void:
	if doc == null:
		return
	var at := _spawn_point()
	at.y = 1.0
	doc.add_force_field("wind", at)
	_overlay.toast("Force field added", "gauge", Kit.SUCCESS)

func _add_camera() -> void:
	if doc == null:
		return
	var at := _spawn_point() + Vector3(2.2, 2.0, 2.8)
	doc.add_camera(at)
	_overlay.toast("Camera added", "camera", Kit.SUCCESS)

func _add_directional_light() -> void:
	if doc == null:
		return
	doc.add_light("directional", Vector3(0, 5, 0))
	_overlay.toast("Key light added", "sun", Kit.SUCCESS)

func _add_omni_light() -> void:
	if doc == null:
		return
	doc.add_light("omni", _spawn_point() + Vector3(1.4, 2.4, 1.2))
	_overlay.toast("Omni light added", "circle-dot", Kit.SUCCESS)

func _add_spot_light() -> void:
	if doc == null:
		return
	doc.add_light("spot", _spawn_point() + Vector3(1.6, 3.0, 1.8))
	_overlay.toast("Spot light added", "cone", Kit.SUCCESS)

func _add_area_light() -> void:
	if doc == null:
		return
	doc.add_light("area", _spawn_point() + Vector3(-1.8, 2.6, 2.2))
	_overlay.toast("Area light added", "lightbulb", Kit.SUCCESS)

func _add_text(is_3d: bool) -> void:
	if doc == null:
		return
	var at := _spawn_point() + Vector3(0.0, 0.8, 0.0)
	doc.add_text(is_3d, at)
	_overlay.toast("3D Text added" if is_3d else "Text added", "type", Kit.SUCCESS)

func _add_rig() -> void:
	if doc == null:
		return
	if not Features.rig_authoring:
		_overlay.toast(Features.RIG_LOCK_MESSAGE, "lock", Kit.WARNING)
		return
	doc.rig_system.create_rig("Rig", _spawn_point())
	_overlay.toast("Rig added", "check", Kit.SUCCESS)
	_focus_selection()

func _add_audio_entry() -> void:
	_open_media_import_sheet()

func _add_video_reference_entry() -> void:
	_open_media_import_sheet()

func _open_media_import_sheet(folder: String = "") -> void:
	if doc == null:
		return
	var sheet := MediaImportSheetScript.new()
	sheet.setup(doc)
	if folder != "":
		sheet.open_video_folder(folder)
	sheet.audio_import_requested.connect(_on_media_import_audio)
	sheet.video_import_requested.connect(_on_media_import_video)
	sheet.storage_access_requested.connect(func(path: String) -> void:
		request_storage_access(func() -> void: _open_media_import_sheet(path))
	)
	_overlay.show_sheet("Add media", "Audio and video references are copied into the project folder.", sheet, [
		{"text": "Close", "compact": true},
	])

func _on_media_import_audio(uri: String) -> void:
	if doc == null:
		return
	if StorageAccess.needs_access(uri):
		request_storage_access(func() -> void: _on_media_import_audio(uri))
		return
	var media = doc.media_system
	var result: Dictionary = await _with_main_thread_progress("Importing audio", _short_name(uri),
		"Copying and decoding audio", 3.0, func() -> Dictionary: return media.import_audio(uri))
	if bool(result.get("needs_access", false)):
		request_storage_access(func() -> void: _on_media_import_audio(uri))
		return
	if not bool(result.get("ok", false)):
		_overlay.toast(str(result.get("error", "The audio could not be imported")), "triangle-alert", Kit.DANGER)
		return
	var track_id: String = media.add_audio_track(str(result.get("rel_path", "")), 0.0)
	if track_id == "":
		_overlay.toast("The audio track could not be added", "triangle-alert", Kit.DANGER)
		return
	_overlay.toast("Audio track added", "check", Kit.SUCCESS)

func _on_media_import_video(uri: String, options: Dictionary) -> void:
	if doc == null:
		return
	if StorageAccess.needs_access(uri):
		request_storage_access(func() -> void: _on_media_import_video(uri, options))
		return
	var proxy: Dictionary = {
		"fps": int(Prefs.get_value("media.proxy_fps", 12)),
		"max_width": int(Prefs.get_value("media.proxy_max_width", 1280)),
	}
	for key in options:
		proxy[key] = options[key]
	# Sheet options already carry the proxy the user confirmed; the Prefs
	# values above only seed the defaults for a plain import.
	var media = doc.media_system
	var result: Dictionary = await _with_main_thread_progress("Importing video reference", _short_name(uri),
		"Extracting proxy frames", 12.0, func() -> Dictionary: return await media.import_video_reference(uri, proxy))
	if bool(result.get("needs_access", false)):
		request_storage_access(func() -> void: _on_media_import_video(uri, options))
		return
	if not bool(result.get("ok", false)):
		_overlay.toast(str(result.get("error", "The video reference could not be imported")), "triangle-alert", Kit.DANGER)
		return
	var note := str(result.get("note", ""))
	if note != "":
		_overlay.toast(note, "info", Kit.TIME)
	else:
		_overlay.toast("Video reference added", "check", Kit.SUCCESS)

# -------------------------------------------------------------------------
# Import and still rendering
# -------------------------------------------------------------------------

func _pick_model() -> void:
	if doc == null:
		return
	if doc.project_dir == "":
		_save_project(false)
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		var filters: PackedStringArray = model_picker_filters()
		var err := DisplayServer.file_dialog_show(
			"Import 3D model", "", "", false,
			DisplayServer.FILE_DIALOG_MODE_OPEN_FILE, filters, _on_model_selected
		)
		if err != OK:
			_overlay.toast("The file picker could not be opened", "triangle-alert", Kit.DANGER)
	else:
		_overlay.toast("This platform has no native file picker", "triangle-alert", Kit.DANGER)


static func model_picker_filters() -> PackedStringArray:
	return PackedStringArray([
		"*.glb, *.gltf, *.fbx, *.tscn, *.scn, *.obj;3D models & scenes;model/gltf-binary,model/gltf+json,application/octet-stream,text/plain",
	])


static func fbx_conversion_copy() -> Dictionary:
	return {
		"title": "FBX needs a conversion",
		"body": "Godot's FBX importer only exists in the editor, so it cannot run on Android. Convert the model to glTF 2.0 first.",
		"steps": [
			"Open the model in Blender.",
			"File → Export → glTF 2.0.",
			"Choose glTF Binary (.glb).",
			"Import the .glb in Prodot Studio.",
		],
		"actions": [
			{"text": "Choose another file", "primary": true},
			{"text": "Cancel", "primary": false},
		],
	}


static func rig_adopted_toast(bone_count: int) -> String:
	return "Skeleton detected · %d bones · Pose mode is ready." % bone_count


func _show_fbx_conversion_sheet() -> void:
	var copy: Dictionary = fbx_conversion_copy()
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 10)
	var paragraph := Kit.label(str(copy.get("body", "")), Kit.TYPE_BODY, Kit.TEXT)
	paragraph.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(paragraph)
	var steps := VBoxContainer.new()
	steps.add_theme_constant_override("separation", 6)
	var index := 1
	for step in copy.get("steps", []):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		var number := Kit.mono_label("%d" % index, Kit.TYPE_CAPTION, Kit.TEXT_MUTED)
		number.custom_minimum_size.x = 18
		row.add_child(number)
		var text := Kit.label(str(step), Kit.TYPE_BODY, Kit.TEXT)
		text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(text)
		steps.add_child(row)
		index += 1
	body.add_child(steps)
	var actions: Array = []
	for raw in copy.get("actions", []):
		if not raw is Dictionary:
			continue
		var action: Dictionary = (raw as Dictionary).duplicate(true)
		if bool(action.get("primary", false)):
			action["callback"] = _pick_model
		actions.append(action)
	_overlay.show_sheet(str(copy.get("title", "")), "", body, actions)


func _on_rig_adopted(_object_id: String, bone_count: int) -> void:
	if _overlay == null:
		return
	_overlay.toast(rig_adopted_toast(bone_count), "user-round", Kit.SUCCESS)


## Runs `work.call(job) -> Dictionary` on a worker thread behind a progress
## sheet and returns its result. Only one import runs at a time; a second
## request while one is running returns a refusal instead of queueing.
func run_import_job(title: String, subtitle: String, work: Callable, cancellable: bool = true) -> Dictionary:
	if _import_job != null:
		return {"ok": false, "busy": true, "error": "Another import is still running."}
	var job = ImportJobScript.new()
	_import_job = job
	if _overlay != null:
		_overlay.show_progress(title, subtitle, (func() -> void: job.cancel()) if cancellable else Callable())
	job.start(work, import_threaded)
	while not job.is_done():
		var snap: Dictionary = job.snapshot()
		if _overlay != null:
			_overlay.set_progress(float(snap.get("fraction", 0.0)), str(snap.get("stage", "")))
		await get_tree().process_frame
	var result: Dictionary = job.finish()
	if _overlay != null:
		_overlay.set_progress(1.0, "Done")
		_overlay.close_progress()
	_import_job = null
	if job.is_cancelled() and bool(result.get("ok", false)):
		# The work finished after Cancel: undo what it wrote.
		_discard_import_result(result)
		return {"ok": false, "cancelled": true, "error": "Import cancelled."}
	return result


## Progress sheet for work that must stay on the main thread (the Android
## MediaCodec bridge, the audio library). The sheet is drawn before the work
## starts and the bar creeps toward 95 % while it runs.
func _with_main_thread_progress(title: String, subtitle: String, stage: String,
		expected_seconds: float, work: Callable) -> Dictionary:
	if _import_job != null:
		return {"ok": false, "busy": true, "error": "Another import is still running."}
	var job = ImportJobScript.new()
	_import_job = job
	job.report(stage, 0.03, 0.95, expected_seconds)
	if _overlay != null:
		_overlay.show_progress(title, subtitle)
		_overlay.set_progress(0.03, stage)
	var state := {"done": false}
	_animate_progress(job, state)
	# Two frames so the sheet is on screen before blocking work starts.
	await get_tree().process_frame
	await get_tree().process_frame
	var result: Variant = await work.call()
	state["done"] = true
	if _overlay != null:
		_overlay.close_progress()
	_import_job = null
	return result if result is Dictionary else {"ok": false, "error": "The import stopped unexpectedly."}


func _animate_progress(job, state: Dictionary) -> void:
	while not bool(state.get("done", false)) and is_inside_tree():
		var snap: Dictionary = job.snapshot()
		if _overlay != null:
			_overlay.set_progress(float(snap.get("fraction", 0.0)), str(snap.get("stage", "")))
		await get_tree().process_frame


func import_running() -> bool:
	return _import_job != null


func _discard_import_result(result: Dictionary) -> void:
	var rel := str(result.get("rel_path", ""))
	if rel == "" or doc == null or doc.project_dir == "":
		return
	var abs_path: String = doc.project_dir.path_join(rel)
	var parsed: Node = Store.take_parsed(abs_path)
	if parsed != null:
		parsed.free()
	# Folder-based imports (OBJ, glTF, tscn) own their folder under models/.
	var parts := rel.split("/")
	if parts.size() >= 3:
		var folder: String = doc.project_dir.path_join(parts[0]).path_join(parts[1])
		Store._remove_dir_recursive(folder)
	elif FileAccess.file_exists(abs_path):
		DirAccess.remove_absolute(abs_path)


func _on_model_selected(status: bool, paths: PackedStringArray, _filter_index: int) -> void:
	if not status or paths.is_empty() or doc == null:
		return
	var uri := paths[0]
	var project_dir: String = doc.project_dir
	var result: Dictionary = await run_import_job("Importing model", _short_name(uri),
		func(job) -> Dictionary: return Store.import_model(uri, project_dir, "Model", job))
	if bool(result.get("cancelled", false)):
		_overlay.toast("Import cancelled", "x", Kit.WARNING)
		return
	if not bool(result.get("ok", false)):
		_overlay.toast(str(result.get("error", "The model could not be imported")), "triangle-alert", Kit.DANGER)
		return
	var at := _spawn_point()
	at.y = 0.0
	var imported_id: String = doc.add_imported(
		str(result.get("rel_path", "")), str(result.get("name", "Model")), at)
	_save_project(false)
	var warning := str(result.get("warning", ""))
	if warning != "":
		_overlay.toast(warning, "triangle-alert", Kit.WARNING)
	else:
		# Name the hierarchy the import just made discoverable: OBJ stays one
		# mesh row, while glTF/GLB reports the real part count.
		var parts: Array = doc.import_parts(imported_id)
		var detail := "single mesh" if parts.is_empty() else "%d hierarchy nodes" % parts.size()
		_overlay.toast("Imported " + str(result.get("name", "model")) + " · " + detail,
			"package-open", Kit.SUCCESS)
	_focus_selection()

func _short_name(uri: String) -> String:
	var name := uri.uri_decode().get_file()
	if name.length() > 48:
		name = name.substr(0, 45) + "…"
	return name


func _open_import_sheet() -> void:
	# The import options live in the file picker flow until the dedicated
	# import panel lands. Keeping one entry point means Settings never calls a
	# missing method.
	_pick_model()


func _pick_sky_hdri() -> void:
	if doc == null:
		return
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		var filters := PackedStringArray(["*.hdr, *.exr, *.png, *.jpg, *.jpeg, *.webp;Sky HDRI & Panoramas"])
		var err := DisplayServer.file_dialog_show(
			"Import Sky HDRI", "", "", false,
			DisplayServer.FILE_DIALOG_MODE_OPEN_FILE,
			filters, _on_sky_hdri_selected
		)
		if err != OK:
			_overlay.toast("The file picker could not be opened", "triangle-alert", Kit.DANGER)
	else:
		_overlay.toast("This platform has no native file picker", "triangle-alert", Kit.WARNING)


func _on_sky_hdri_selected(status: bool, paths: PackedStringArray, _filter_index: int) -> void:
	if not status or paths.is_empty():
		return
	import_sky_hdri_file(str(paths[0]), true)


## `threaded` runs the copy and decode behind the progress sheet (the picker
## path); the synchronous form stays for scripted callers.
func import_sky_hdri_file(uri: String, threaded: bool = false) -> bool:
	if doc == null:
		return false
	if doc.project_dir == "":
		_save_project(false)
	var project_dir: String = doc.project_dir
	var result: Dictionary
	if threaded:
		result = await run_import_job("Importing sky HDRI", _short_name(uri),
			func(job) -> Dictionary: return Store.import_sky_hdri(uri, project_dir, "Sky", job))
		if bool(result.get("cancelled", false)):
			return false
	else:
		result = Store.import_sky_hdri(uri, project_dir, "Sky")
	if not bool(result.get("ok", false)):
		if _overlay != null:
			_overlay.toast(str(result.get("error", "The sky HDRI could not be imported")), "triangle-alert", Kit.DANGER)
		return false
	doc.set_sky_hdri(str(result.get("rel_path", "")))
	_save_project(false)
	if _overlay != null:
		_overlay.toast("Sky HDRI imported: %s" % str(result.get("name", "sky")), "sun", Kit.SUCCESS)
	if _settings_panel != null and is_instance_valid(_settings_panel) and _settings_panel.has_method("_rebuild"):
		_settings_panel.call("_rebuild")
	return true


## Every capture entry point shares this guard. A still or sequence must not
## start while another render or a media export owns the probe renderer:
## overlapping captures would interleave their chrome suppression and their
## progress state.
func _capture_blocked() -> bool:
	return _render_busy or _media_busy

func _quick_still() -> void:
	if doc == null or _view == null or _capture_blocked():
		return
	doc.pause()
	_set_render_busy(true)
	_set_render_progress(0.0, "Capturing still…")
	var image: Image = await _view.capture_still(_render_resolution, _render_msaa)
	_set_render_busy(false)
	if image == null:
		_set_render_progress(0.0, "The still could not be captured.")
		_overlay.toast("The still could not be captured", "triangle-alert", Kit.DANGER)
		return
	if doc.compositor != null and doc.compositor.is_active():
		image = doc.compositor.composite_frame(image, doc.current_time, doc.media_system, image.get_width(), image.get_height(), doc.project_dir)
	_save_still_internal(image)
	_set_render_progress(1.0, "Still captured at %d px." % _render_resolution)

# -------------------------------------------------------------------------
# Render workspace: GLB scene export
# -------------------------------------------------------------------------

func _start_render_output() -> void:
	if doc == null or _media_export == null:
		return
	_media_export.start_export()


func _start_render_still() -> void:
	if doc == null or _media_export == null:
		return
	_media_export.set_format("png")
	_media_export.start_export()


func _export_glb(options: Dictionary) -> void:
	if doc == null or _render_panel == null:
		return
	var fmt := str(options.get("format", "glb")).to_lower()
	if fmt not in ["glb", "gltf", "tscn"]:
		fmt = "glb"
	var desktop := OS.get_name() in ["Windows", "macOS", "Linux", "FreeBSD"] \
		and DisplayServer.get_name() != "headless"
	if desktop and DisplayServer.has_method("file_dialog_show"):
		_pending_glb_options = options.duplicate(true)
		_pending_glb_options["format"] = fmt
		var ext := fmt
		var title := "Export GLB"
		if fmt == "gltf":
			title = "Export glTF"
		elif fmt == "tscn":
			title = "Export Godot Scene (.tscn)"
		var suggested := "Prodot_%s.%s" % [_glb_project_slug(), ext]
		DisplayServer.file_dialog_show(
			title, "", suggested, false,
			DisplayServer.FILE_DIALOG_MODE_SAVE_FILE,
			PackedStringArray(["*.%s" % ext]), _on_glb_path_selected)
		return
	_export_glb_to(_default_glb_path(fmt), options)


func _on_glb_path_selected(status: bool, paths: PackedStringArray, _filter_index: int) -> void:
	if not status or paths.is_empty():
		return
	var path := str(paths[0])
	var fmt := str(_pending_glb_options.get("format", "glb")).to_lower()
	if fmt not in ["glb", "gltf", "tscn"]:
		fmt = "glb"
	if path.get_extension().to_lower() not in ["glb", "gltf", "tscn"]:
		path += "." + fmt
	_export_glb_to(path, _pending_glb_options)


func _export_glb_to(path: String, options: Dictionary) -> void:
	if doc == null or _render_panel == null:
		return
	var resolved := ProjectSettings.globalize_path(path)
	var dir := resolved.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var ext := resolved.get_extension().to_lower()
	var label := "GLB"
	if ext == "gltf":
		label = "glTF"
	elif ext == "tscn":
		label = "TSCN"
	_render_panel.set_export_status("Exporting…")
	var exporter = GlbExportScript.new()
	var result: Dictionary = exporter.export_scene(doc, resolved, options)
	if bool(result.get("ok", false)):
		var pub_res: Dictionary = RenderExport.publish_file(resolved, ext, true)
		if bool(pub_res.get("published", false)):
			result["path"] = str(pub_res.get("path", resolved))
		_render_panel.set_export_result(result)
		if _overlay != null:
			_overlay.toast("%s exported" % label, "check", Kit.SUCCESS)
	else:
		var reason := str(result.get("error", "The %s export failed." % label))
		_render_panel.set_export_status(reason)
		if _overlay != null:
			_overlay.toast(reason, "triangle-alert", Kit.DANGER)


func _default_glb_path(fmt: String = "glb") -> String:
	var ext := fmt.to_lower()
	if ext not in ["glb", "gltf", "tscn"]:
		ext = "glb"
	var now := Time.get_datetime_dict_from_system()
	var stamp := "%04d%02d%02d_%02d%02d%02d" % [
		int(now.get("year", 0)), int(now.get("month", 1)), int(now.get("day", 1)),
		int(now.get("hour", 0)), int(now.get("minute", 0)), int(now.get("second", 0)),
	]
	return "user://exports/Prodot_%s_%s.%s" % [_glb_project_slug(), stamp, ext]


func _glb_project_slug() -> String:
	var title: String = doc.title if doc != null else ""
	var slug := title.strip_edges().to_snake_case()
	return slug if slug != "" else "project"

# -------------------------------------------------------------------------
# Media export sheet (PNG sequence / GIF / MP4 / camera). The quick still and
# quick PNG sequence actions above keep their own one-tap paths.
# -------------------------------------------------------------------------

func _run_media_export(options: Dictionary) -> void:
	RenderExport.prepare_shared_output()
	if doc == null or _view == null or _media_export == null:
		return
	if _capture_blocked():
		_export_failed("Another export or render is already in progress.")
		return
	_media_busy = true
	_media_cancel = false
	var export_started := Time.get_ticks_msec()
	Diag.event("export", "start", {"format": str(options.get("format", "")), "width": options.get("width", 0), "height": options.get("height", 0), "fps": options.get("fps", 0)})
	Diag.set_context("action", "export " + str(options.get("format", "")))
	match str(options.get("format", "png")):
		"png", "png_sequence":
			await _export_png_sequence(options)
		"gif":
			await _export_gif(options)
		"mp4":
			await _export_mp4(options)
		"camera":
			await _export_camera(options)
		_:
			_export_failed("Unsupported export format: %s" % str(options.get("format", "")))
	_media_busy = false
	Diag.set_context("action", "")
	Diag.event("export", "finished in %.1f s%s" % [(Time.get_ticks_msec() - export_started) / 1000.0, " (cancelled)" if _media_cancel else ""])

func _export_failed(message: String) -> void:
	var reason := message.strip_edges()
	if reason == "":
		reason = "Export failed due to an unexpected error."
	Diag.warn("export", "failed: " + reason)
	if _media_export != null:
		_media_export.set_progress("error")
		# Errors are a status, not a result row: a result renders as
		# "path · size · duration · tracks", which is meaningless here.
		_media_export.clear_result()
		_media_export.set_status(reason)
	if _overlay != null:
		_overlay.toast(reason, "triangle-alert", Kit.DANGER)

func _export_progress(kind: String) -> Callable:
	return func(done: int, total: int) -> void:
		if _media_export != null:
			_media_export.set_progress(kind, done, total)

func _export_cancelled() -> Callable:
	return func() -> bool:
		return _media_cancel

## A fresh folder the streaming MP4 encoder watches for raw frames.
func _mp4_stream_dir() -> String:
	var base := "user://renders/mp4_" + Time.get_datetime_string_from_system().replace(":", "").replace("-", "").replace("T", "_")
	var path := base
	var serial := 2
	while DirAccess.dir_exists_absolute(path):
		path = "%s_%d" % [base, serial]
		serial += 1
	return path

func _export_png_sequence(options: Dictionary) -> void:
	var renderer := SequenceRendererScript.new()
	renderer.setup(doc, _view)
	var result: Dictionary = await renderer.render(options, _export_progress("frames"), _export_cancelled())
	var frames_dir := str(result.get("frames_dir", ""))
	if not bool(result.get("ok", false)):
		# A capture failure stops mid-render and returns the partial directory.
		if frames_dir != "":
			_clean_dir(frames_dir)
		var seq_err := str(result.get("error", "")).strip_edges()
		_export_failed(seq_err if seq_err != "" else "The PNG sequence could not be rendered.")
		return
	if _media_cancel:
		if frames_dir != "":
			_clean_dir(frames_dir)
		_export_failed("Export cancelled.")
		return
	var raw_output := str(options.get("output_path", ""))
	var output := RenderExport.sequence_dir() + ".zip" if raw_output.strip_edges() == "" else RenderExport.resolve_writable_path(raw_output, "zip", "prodot_export")
	var zip_res: Dictionary = RenderExport.zip_directory_ex(frames_dir, output)
	if not bool(zip_res.get("ok", false)):
		_clean_dir(frames_dir)
		var zip_err := str(zip_res.get("error", "")).strip_edges()
		_export_failed(zip_err if zip_err != "" else "The ZIP archive could not be written.")
		return
	_clean_dir(frames_dir)
	var pub_res: Dictionary = RenderExport.publish_file(output, "zip", true)
	var reported_output := str(pub_res.get("path", output))
	var duration: float = float(options.get("end", doc.sequence_duration())) - float(options.get("start", 0.0))
	if _media_export != null:
		_media_export.set_progress("done")
		_media_export.set_result(reported_output, _file_size(output) if FileAccess.file_exists(output) else 0, duration, "%d PNG frames" % int(result.get("frame_count", 0)))
	_overlay.toast("PNG sequence exported", "check", Kit.SUCCESS)

func _export_gif(options: Dictionary) -> void:
	var fps := maxi(1, int(options.get("fps", 24)))
	if not GifEncoder.can_encode(fps):
		_export_failed(GifEncoder.unsupported_reason(fps))
		return
	var width := int(options.get("width", GifEncoder.widths()[0]))
	var height := GifEncoder.height_for_width(width)
	var renderer := SequenceRendererScript.new()
	renderer.setup(doc, _view)
	var frame_options: Dictionary = {
		"width": width,
		"height": height,
		"fps": fps,
		"start": float(options.get("start", 0.0)),
		"end": float(options.get("end", doc.sequence_duration())),
	}
	# GIF frames stay in memory: writing PNGs only to decode them again was
	# most of the old GIF export time.
	frame_options["frame_format"] = "memory"
	var result: Dictionary = await renderer.render(frame_options, _export_progress("frames"), _export_cancelled())
	if not bool(result.get("ok", false)):
		_export_failed(str(result.get("error", "The GIF frames could not be rendered.")))
		return
	var frames: Array = result.get("images", [])
	if _media_cancel:
		_export_failed("Export cancelled.")
		return
	if frames.is_empty():
		_export_failed("The GIF could not be encoded because no frames were captured.")
		return
	var bytes := GifEncoder.encode(frames, fps, true)
	if bytes.is_empty():
		_export_failed("The GIF encoder returned no data.")
		return
	var raw_gif_out := str(options.get("output_path", ""))
	var output := "user://export.gif" if raw_gif_out.strip_edges() == "" else RenderExport.resolve_writable_path(raw_gif_out, "gif", "prodot_export")
	if not _write_gif_file(output, bytes):
		_export_failed("The GIF file could not be written.")
		return
	var gif_size := _file_size(output)
	var pub_res: Dictionary = RenderExport.publish_file(output, "gif", true)
	var reported_output := str(pub_res.get("path", output))
	var duration: float = float(frame_options["end"]) - float(frame_options["start"])
	if _media_export != null:
		_media_export.set_progress("done")
		_media_export.set_result(reported_output, gif_size, duration, "%d GIF frames" % frames.size())
	_overlay.toast("GIF exported", "check", Kit.SUCCESS)

## Pure builders for the MP4 path, so the options the renderer and the Java
## manifest receive can be inspected without running the Android encoder.
## `msaa` uses the Godot viewport index: 2× = 1, 4× = 2. The sheet always
## sends it; the default keeps older callers on the previous 4× behaviour.
static func mp4_frame_options(options: Dictionary, fallback_end: float) -> Dictionary:
	# H.264 4:2:0 needs even sizes; render them so raw frames match exactly.
	return {
		"width": maxi(2, int(options.get("width", 1280)) & ~1),
		"height": maxi(2, int(options.get("height", 720)) & ~1),
		"fps": int(options.get("fps", 24)),
		"start": float(options.get("start", 0.0)),
		"end": float(options.get("end", fallback_end)),
		"msaa": int(options.get("msaa", 2)),
	}


static func mp4_manifest_options(options: Dictionary) -> Dictionary:
	return {
		"width": int(options.get("width", 1920)),
		"height": int(options.get("height", 1080)),
		"fps": int(options.get("fps", 24)),
		"start": float(options.get("start", 0.0)),
		"end": float(options.get("end", 0.0)),
		"bitrate": int(options.get("bitrate", 12000000)),
		"audio_bitrate": int(options.get("audio_bitrate", 192000)),
	}


func _export_mp4(options: Dictionary) -> void:
	var backend = AndroidVideo.new()
	if not bool(backend.available()):
		# Never fake MP4: report the exact backend reason on this platform.
		_export_failed(AndroidVideo.REASON)
		return
	var renderer := SequenceRendererScript.new()
	renderer.setup(doc, _view)
	var frame_options: Dictionary = mp4_frame_options(options, doc.sequence_duration())
	var audio: Array = []
	if bool(options.get("include_audio", true)):
		for track in doc.media_system.audio_tracks():
			if not bool(track.get("muted", false)):
				audio.append(track)
	var manifest_input: Dictionary = mp4_manifest_options(options)
	manifest_input["width"] = int(frame_options["width"])
	manifest_input["height"] = int(frame_options["height"])
	manifest_input["project_dir"] = ProjectSettings.globalize_path(doc.project_dir) if doc.project_dir != "" else ""
	manifest_input["audio"] = audio
	var raw_mp4_out := str(options.get("output_path", ""))
	var output := "user://export.mp4" if raw_mp4_out.strip_edges() == "" else RenderExport.resolve_writable_path(raw_mp4_out, "mp4", "prodot_export")
	var resolved_output := ProjectSettings.globalize_path(output)
	if not _ensure_output_dir(resolved_output):
		_export_failed("The MP4 output folder could not be created: %s" % resolved_output.get_base_dir())
		return
	var result: Dictionary = {}
	var frames_dir := ""
	if backend.supports_streaming():
		# Streamed: the encoder starts first and converts each raw frame while
		# the next one renders, deleting it once encoded. Rendering and
		# encoding overlap, nothing is PNG-compressed or decoded, and the disk
		# never holds more than a few frames.
		frames_dir = _mp4_stream_dir()
		if DirAccess.make_dir_recursive_absolute(frames_dir) != OK:
			_export_failed("Could not create the render folder: %s" % frames_dir)
			return
		manifest_input["frame_count"] = SequenceRendererScript.frame_count_for(frame_options)
		manifest_input["frame_dir"] = ProjectSettings.globalize_path(frames_dir)
		manifest_input["frame_pattern"] = SequenceRendererScript.RAW_PATTERN
		manifest_input["frame_format"] = "rgba"
		manifest_input["streaming"] = true
		var stream_started: Dictionary = backend.encode(backend.build_manifest(manifest_input), resolved_output)
		if not bool(stream_started.get("ok", false)):
			_clean_dir(frames_dir)
			var stream_err := str(stream_started.get("error", "")).strip_edges()
			_export_failed(stream_err if stream_err != "" else AndroidVideo.REASON)
			return
		frame_options["frame_format"] = "raw"
		frame_options["output_dir"] = frames_dir
		frame_options["use_output_dir"] = true
		var encoder_error := {"text": ""}
		var stop_render := func() -> bool:
			if _media_cancel:
				return true
			var state: Dictionary = backend.poll()
			if str(state.get("error", "")) != "":
				encoder_error["text"] = str(state["error"])
				return true
			return false
		var stream_progress := func(done: int, total: int) -> void:
			if _media_export != null:
				_media_export.set_progress("frames", done, total)
		result = await renderer.render(frame_options, stream_progress, stop_render)
		if not bool(result.get("ok", false)):
			backend.cancel()
			_clean_dir(frames_dir)
			var stream_frame_err := str(encoder_error["text"]).strip_edges()
			if stream_frame_err == "":
				stream_frame_err = "Export cancelled." if _media_cancel else str(result.get("error", "")).strip_edges()
			_export_failed(stream_frame_err if stream_frame_err != "" else "The MP4 frames could not be rendered.")
			return
	else:
		result = await renderer.render(frame_options, _export_progress("frames"), _export_cancelled())
		frames_dir = str(result.get("frames_dir", ""))
		if not bool(result.get("ok", false)):
			if frames_dir != "":
				_clean_dir(frames_dir)
			var mp4_frame_err := str(result.get("error", "")).strip_edges()
			_export_failed(mp4_frame_err if mp4_frame_err != "" else "The MP4 frames could not be rendered.")
			return
		manifest_input["frame_count"] = int(result.get("frame_count", 0))
		manifest_input["frame_dir"] = ProjectSettings.globalize_path(frames_dir)
		var started: Dictionary = backend.encode(backend.build_manifest(manifest_input), resolved_output)
		if not bool(started.get("ok", false)):
			_clean_dir(frames_dir)
			var start_err := str(started.get("error", "")).strip_edges()
			_export_failed(start_err if start_err != "" else AndroidVideo.REASON)
			return
	var timeout_seconds := AndroidVideo.encode_timeout_seconds(int(result.get("frame_count", 0)))
	var deadline_msec := Time.get_ticks_msec() + int(ceil(timeout_seconds * 1000.0))
	while true:
		var poll: Dictionary = backend.poll()
		if _media_export != null:
			_media_export.set_progress("encoding", int(round(float(poll.get("progress", 0.0)) * 100.0)), 100)
		if bool(poll.get("done", false)) and str(poll.get("state", "")) == "done":
			break
		if bool(poll.get("done", false)) or str(poll.get("error", "")) != "":
			backend.cancel()
			_clean_dir(frames_dir)
			var poll_err := str(poll.get("error", "")).strip_edges()
			_export_failed(poll_err if poll_err != "" else "The MP4 encoder stopped without a status message.")
			return
		if _media_cancel:
			backend.cancel()
			_clean_dir(frames_dir)
			_export_failed("Export cancelled.")
			return
		# A wedged native encoder must end the export, not leave the sheet busy.
		if Time.get_ticks_msec() >= deadline_msec:
			backend.cancel()
			_clean_dir(frames_dir)
			_export_failed("The MP4 encoder did not finish within %d s, so the export was cancelled." % int(round(timeout_seconds)))
			return
		await get_tree().create_timer(0.05).timeout
	_clean_dir(frames_dir)
	var verified: Dictionary = backend.verify(resolved_output, not audio.is_empty(), int(frame_options["fps"]), float(frame_options["end"]) - float(frame_options["start"]))
	if not bool(verified.get("ok", false)):
		var ver_err := str(verified.get("error", "")).strip_edges()
		_export_failed(ver_err if ver_err != "" else "The MP4 file could not be verified.")
		return
	var mp4_size := _file_size(resolved_output)
	var pub_res: Dictionary = RenderExport.publish_file(resolved_output, "mp4", true)
	var reported_output := str(pub_res.get("path", resolved_output))
	var duration: float = float(frame_options["end"]) - float(frame_options["start"])
	if _media_export != null:
		_media_export.set_progress("done")
		_media_export.set_result(reported_output, mp4_size, duration, "%d audio tracks" % audio.size() if not audio.is_empty() else "no audio")
	_overlay.toast("MP4 exported", "check", Kit.SUCCESS)

func _export_camera(options: Dictionary) -> void:
	var exporter := CameraExportScript.new()
	exporter.setup(doc)
	var fps := maxi(1, int(options.get("fps", 24)))
	var duration: float = float(options.get("end", doc.sequence_duration())) - float(options.get("start", 0.0))
	var raw_cam_out := str(options.get("output_path", ""))
	var output := "user://camera_track.json" if raw_cam_out.strip_edges() == "" else RenderExport.resolve_writable_path(raw_cam_out, "json", "camera_track")
	var result: Dictionary = await exporter.export(
		output,
		str(options.get("camera_id", "")),
		fps,
		duration)
	if not bool(result.get("ok", false)):
		var cam_err := str(result.get("error", "")).strip_edges()
		_export_failed(cam_err if cam_err != "" else "The camera export failed.")
		return
	var cam_size := _file_size(output)
	var pub_res: Dictionary = RenderExport.publish_file(output, "json", true)
	var reported_output := str(pub_res.get("path", output))
	if _media_export != null:
		_media_export.set_progress("done")
		_media_export.set_result(reported_output, cam_size, duration, "camera track")
	_overlay.toast("Camera track exported", "check", Kit.SUCCESS)

func _write_gif_file(path: String, bytes: PackedByteArray) -> bool:
	if not _ensure_output_dir(path):
		return false
	var writer := FileAccess.open(path, FileAccess.WRITE)
	if writer == null:
		return false
	writer.store_buffer(bytes)
	writer.close()
	return true


## `FileAccess.open(..., WRITE)` never creates parent directories. Default
## exports point below `user://exports`, so every writer creates its parent
## first instead of failing the first time.
func _ensure_output_dir(path: String) -> bool:
	var directory := path.get_base_dir()
	if directory == "" or directory == ".":
		return true
	return DirAccess.make_dir_recursive_absolute(directory) == OK


func _clean_dir(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		# The timeout and failure paths depend on this cleanup, so a silent
		# no-op would leave a frames directory behind with no diagnostic.
		push_warning("Prodot Studio: could not open %s to clean it; frames may remain." % path)
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		dir.remove(name)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)

func _file_size(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return 0
	var size := int(file.get_length())
	file.close()
	return size

## Camera view is a viewing mode, not a document change. The view copies the
## document camera; the editor owns the session flag, the chip and the chrome.
## Entering another camera while active is a switch, never an exit/re-entry.
func _enter_camera_view(camera_id: String) -> void:
	if _view == null or _render_mode:
		return
	var was_looking := _look_through
	var entered := false
	if was_looking:
		entered = _view.switch_look_through_camera(camera_id)
	else:
		entered = _view.enter_look_through(camera_id)
	if not entered:
		return
	_look_through = true
	_look_camera_id = camera_id
	if not was_looking:
		_look_perf_was_visible = _perf_overlay != null and _perf_overlay.visible
		if _perf_overlay != null:
			_perf_overlay.visible = false
		# The rotoscope and rig handles are workbench layers, not part of the
		# document camera's view. _sync_rig_overlay() gates on _look_through.
		if _video_overlay != null:
			_video_overlay.set_render_mode(true)
		if _rig_overlay != null:
			_rig_overlay.set_enabled(false)
		_sync_rig_overlay()
	_workspace_bar.set_camera_mode(_camera_name(camera_id))
	_apply_shell()


## Compatibility spelling for the pre-camera-view shell paths.
func _enter_look_through(camera_id: String) -> void:
	_enter_camera_view(camera_id)


## The view can leave look-through by itself (the Exit control lives inside
## it), so the editor restores its own chrome from this one handler. Calling
## `_exit_look_through()` therefore just asks the view to exit, and the restore
## happens exactly once from here.
func _on_view_look_through_exited() -> void:
	_look_through = false
	_look_camera_id = ""
	_workspace_bar.set_camera_mode("")
	if _perf_overlay != null:
		_perf_overlay.visible = _look_perf_was_visible
	if _video_overlay != null:
		_video_overlay.set_render_mode(false)
	_sync_rig_overlay()
	_apply_shell()


func _exit_look_through() -> void:
	if _view != null and _view.is_look_through():
		_view.exit_look_through()
		return
	if _look_through:
		_on_view_look_through_exited()


## The live document name for a camera id, or "" when the object is gone.
func _camera_name(camera_id: String) -> String:
	if doc == null or camera_id == "":
		return ""
	var obj := doc.get_object(camera_id)
	if obj.is_empty():
		return ""
	return str(obj.get("name", camera_id))


## A camera is a valid view target only while its object and live node both
## exist as a visible camera.
func _camera_target_valid(camera_id: String) -> bool:
	if doc == null or camera_id == "":
		return false
	var obj := doc.get_object(camera_id)
	if obj.is_empty() or str(obj.get("kind", "")) != "camera":
		return false
	var node: Node3D = doc.nodes.get(camera_id)
	return node != null and node.visible

func is_look_through() -> bool:
	return _look_through

## The Scene toolbar's realtime-render toggle. It is the one user path into
## and out of render mode; the old floating HUD buttons are gone.
func _on_render_preview_header_pressed() -> void:
	set_render_preview(not _render_mode)


func set_render_preview(enabled: bool) -> void:
	if enabled:
		_enter_render_mode()
	else:
		_exit_render_mode()
	if _render_float != null and _render_float.has_method("set_header_action_active"):
		_render_float.call("set_header_action_active", "render_preview", _render_mode)
	_sync_context_state()


func render_preview_active() -> bool:
	return _render_mode


## Quick render is the review loop: the editor becomes a live, full-quality
## playback surface instead of showing a static capture of the current frame.
## Nothing is captured here; the renderer keeps drawing the document in real
## time. Saving a still or a sequence stays in the Render workspace.
func _enter_render_mode() -> void:
	if _render_mode or doc == null or _view == null or _render_busy:
		return
	if _look_through:
		_exit_look_through()
	_render_mode = true
	_view.set_render_mode(true)
	if _render_hud != null:
		_render_hud.visible = false
	_sync_context_state()


func _exit_render_mode() -> void:
	if not _render_mode:
		return
	_render_mode = false
	if _view != null:
		_view.set_render_mode(false)
	if _render_hud != null:
		_render_hud.visible = false
	_sync_context_state()


func _toggle_render_playback() -> void:
	if not _render_mode or doc == null:
		return
	if doc.is_playing:
		doc.pause()
	else:
		doc.play()
	_sync_render_hud()


func _restart_render_playback() -> void:
	if not _render_mode or doc == null:
		return
	doc.seek(0.0, true)
	doc.play()
	_sync_render_hud()


func _sync_render_hud() -> void:
	if doc == null:
		return
	if _render_time_label != null:
		_render_time_label.text = doc.format_timecode(doc.current_time)
	if _render_play_button != null:
		var playing := doc.is_playing
		Kit.set_icon(_render_play_button, "pause" if playing else "play")
		_render_play_button.tooltip_text = "Pause the render preview" if playing else "Resume the render preview"


func _on_document_playback_changed(_time: float, _playing: bool) -> void:
	_sync_transport_state()
	if _render_mode:
		_sync_render_hud()
	_sync_sequence_transport()
	if doc == null or _restoring_clip:
		return
	if doc.is_sequence_playing():
		_sequence_was_playing = true
		return
	if _sequence_was_playing and not _playing:
		# Every stop path (lane pause, Space, natural end, stop_sequence) goes
		# through here, so the clip clock always returns to its saved playhead.
		# Do not snapshot the sequence's local time over the saved clip time.
		_restore_clip_after_sequence()
		return
	# Every other non-sequence event is clip time, including while the clip
	# plays. `play_sequence()` overwrites `current_time` without a preceding
	# clip emit, so this snapshot must already be current when the lane takes
	# over.
	_clip_time_before_sequence = float(doc.current_time)
	if _sequence_was_playing:
		# A clip play superseded the sequence without a stop emit; drop the
		# stale flag so the next clip pause does not rewind the new run.
		_sequence_was_playing = false
	_sync_graph_edit_state()

func _sync_sequence_transport() -> void:
	if doc == null:
		return
	if _timeline != null:
		# The timeline owns its disabled flag and reason; the shell only says
		# whether the clip clock may run.
		_timeline.set_clip_transport_enabled(not doc.is_sequence_playing())


func _capture_render_chrome() -> void:
	_render_ui_state = {
		"top": _workspace_bar != null and _workspace_bar.visible,
		"context": _context_bar != null and _context_bar.visible,
		"transport": _transport_bar != null and _transport_bar.visible,
		"instrumentation": _instrumentation != null and _instrumentation.visible,
		"panel_open": _workspace_panel_open,
		"perf": _perf_overlay != null and _perf_overlay.visible,
	}


func _set_render_chrome_hidden() -> void:
	if _workspace_bar != null:
		_workspace_bar.visible = false
	if _context_bar != null:
		_context_bar.visible = false
	if _transport_bar != null:
		_transport_bar.visible = false
	if _instrumentation != null:
		_instrumentation.visible = false
	if _rig_float != null:
		_rig_float.visible = false
	if _render_float != null:
		_render_float.visible = false
	if _workspace_panel != null:
		_workspace_panel.set_mode(WorkspacePanelScript.Mode.HIDDEN)
	if _scene_workspace != null and _scene_workspace.has_method("set_hud_visible"):
		_scene_workspace.call("set_hud_visible", false)
	_scene_workspace.visible = true
	_graph_workspace.visible = false
	_material_workspace.visible = false
	if _timeline_panel != null:
		_timeline_panel.visible = false
	# Neither overlay may draw over the review image: the rig handles and the
	# rotoscope layer belong to the workbench, not to the render.
	if _video_overlay != null:
		_video_overlay.set_render_mode(true)
	if _rig_overlay != null:
		_rig_overlay.set_enabled(false)


func _restore_render_chrome() -> void:
	if _workspace_bar != null:
		_workspace_bar.visible = bool(_render_ui_state.get("top", true))
	if _context_bar != null:
		_context_bar.visible = bool(_render_ui_state.get("context", true))
	if _transport_bar != null:
		_transport_bar.visible = bool(_render_ui_state.get("transport", true))
	if _instrumentation != null:
		_instrumentation.visible = bool(_render_ui_state.get("instrumentation", false))
	if _perf_overlay != null:
		_perf_overlay.visible = bool(_render_ui_state.get("perf", false))
	_workspace_panel_open = bool(_render_ui_state.get("panel_open", false))
	if _video_overlay != null:
		_video_overlay.set_render_mode(false)
	_render_ui_state.clear()
	_sync_rig_overlay()


func _render_still() -> void:
	RenderExport.prepare_shared_output()
	if doc == null or _view == null or _capture_blocked():
		return
	doc.pause()
	_set_render_busy(true)
	_set_render_progress(0.0, "Capturing still…")
	var image: Image = await _view.capture_still(_render_resolution, _render_msaa)
	_set_render_busy(false)
	if image == null:
		_set_render_progress(0.0, "The still could not be captured.")
		_overlay.toast("The still could not be captured", "triangle-alert", Kit.DANGER)
		return
	_set_render_progress(1.0, "Still captured at %d px." % _render_resolution)
	_pending_still = image
	var filename := _still_filename()
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		var filters := PackedStringArray(["*.png;PNG image;image/png"])
		var err := DisplayServer.file_dialog_show(
			"Export still", "", filename, false,
			DisplayServer.FILE_DIALOG_MODE_SAVE_FILE, filters, _on_still_destination
		)
		if err != OK:
			_save_still_internal()
	else:
		_save_still_internal()

func _on_still_destination(status: bool, paths: PackedStringArray, _filter_index: int) -> void:
	if not status or paths.is_empty():
		_pending_still = null
		return
	var path := paths[0]
	if not path.to_lower().ends_with(".png"):
		path += ".png"
	var image := _pending_still
	_pending_still = null
	if image == null:
		return
	if image.save_png(path) == OK:
		_set_render_progress(1.0, "Still exported.")
		_overlay.toast("Still exported", "image", Kit.SUCCESS)
	else:
		_save_still_internal(image)

func _save_still_internal(image: Image = null) -> String:
	if image == null:
		image = _pending_still
	_pending_still = null
	if image == null:
		return ""
	var dir := RenderExport.writable_output_root()
	DirAccess.make_dir_recursive_absolute(dir)
	var path := RenderExport.still_path(dir, _still_base_name())
	if image.save_png(path) == OK:
		var pub_res: Dictionary = RenderExport.publish_file(path, "png", true)
		_last_render_path = str(pub_res.get("path", path))
		_overlay.toast("Still saved to " + _last_render_path.get_base_dir() if bool(pub_res.get("published", false)) else "Still saved in app storage", "image", Kit.SUCCESS)
		return _last_render_path
	_overlay.toast("The still could not be written", "triangle-alert", Kit.DANGER)
	return ""

func _still_filename() -> String:
	return _still_base_name() + ".png"

func _still_base_name() -> String:
	var base := ""
	for i in range(doc.title.length()):
		var ch := doc.title.substr(i, 1).to_lower()
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9"):
			base += ch
		elif ch == " " or ch == "-" or ch == "_":
			base += "-"
	if base == "":
		base = "prodot"
	if base.length() > 36:
		base = base.substr(0, 36)
	return "%s-%d-%d" % [base, int(Time.get_unix_time_from_system()), Time.get_ticks_msec() % 1000]

func _sequence_frame_count() -> int:
	if doc == null:
		return 0
	return maxi(1, roundi(doc.duration * float(maxi(1, doc.fps))))

func _set_render_busy(busy: bool) -> void:
	_render_busy = busy
	for button in [_render_still_button, _render_save_button, _render_sequence_button]:
		if is_instance_valid(button):
			button.disabled = busy
	if is_instance_valid(_render_progress):
		var parent := _render_progress.get_parent()
		if is_instance_valid(parent):
			parent.visible = busy or (_render_progress.value > 0.0)

func _set_render_progress(value: float, text: String) -> void:
	# The sheet may be closed while an awaited capture is still running, which
	# frees these controls. The render itself should finish quietly, so guard
	# every UI write instead of touching a freed node.
	if not is_instance_valid(_render_progress):
		return
	_render_progress.value = clampf(value, 0.0, 1.0)
	var parent := _render_progress.get_parent()
	if is_instance_valid(parent):
		parent.visible = true
	if is_instance_valid(_render_status):
		_render_status.text = text

func _render_sequence(with_dialog: bool = true) -> void:
	if doc == null or _view == null or _capture_blocked():
		return
	RenderExport.prepare_shared_output()
	doc.pause()
	_set_render_busy(true)
	var saved_time: float = doc.current_time
	var fps := maxi(1, doc.fps)
	var count := _sequence_frame_count()
	var dir := RenderExport.sequence_dir()
	DirAccess.make_dir_recursive_absolute(dir)
	var started := Time.get_ticks_msec()
	# One reusable capture probe, PNGs compressed on worker threads while the
	# next frame renders, and no frame cap: the shared sequence renderer. The
	# frame keeps the preview's framing at the chosen long edge.
	var base := _view.get_viewport_rect().size if _view._viewport == null else Vector2(_view._viewport.size)
	var factor := clampf(float(_sequence_resolution) / maxf(maxf(base.x, base.y), 1.0), 0.1, 8.0)
	var renderer := SequenceRendererScript.new()
	renderer.setup(doc, _view)
	var result: Dictionary = await renderer.render({
		"width": maxi(2, roundi(base.x * factor)),
		"height": maxi(2, roundi(base.y * factor)),
		"fps": fps,
		"start": 0.0,
		"frame_count": count,
		"output_dir": dir,
		"use_output_dir": true,
		"msaa": _sequence_msaa,
		"seek": func(time: float) -> void: doc.seek(time),
		"restore_transport": false,
	}, func(done: int, total: int) -> void:
		_set_render_progress(float(done) / float(total),
			"Frame %d of %d · %d px long edge" % [done, total, _sequence_resolution])
	)
	var failed := not bool(result.get("ok", false))
	doc.seek(saved_time)
	if failed:
		_remove_sequence_frames(dir)
		_set_render_busy(false)
		_set_render_progress(0.0, "The sequence stopped before every frame was written.")
		_overlay.toast("The sequence could not be completed", "triangle-alert", Kit.DANGER)
		return
	_set_render_progress(1.0, "Packaging %d frames…" % count)
	await get_tree().process_frame
	var zip_path := RenderExport.archive_path("user://renders", _still_base_name())
	var packaged := RenderExport.zip_directory(dir, zip_path)
	if packaged:
		_last_render_path = zip_path
	if packaged:
		# The PNG frames are only an intermediate. Removing them keeps app
		# storage predictable while the ZIP remains a lossless archive.
		_remove_sequence_frames(dir)
	_set_render_busy(false)
	if not packaged:
		_set_render_progress(0.0, "The ZIP archive could not be written. Frames remain in app storage.")
		_overlay.toast("The sequence archive could not be written", "triangle-alert", Kit.DANGER)
		return
	var seconds := float(Time.get_ticks_msec() - started) / 1000.0
	_set_render_progress(1.0, "%d frames packaged in %.1f s." % [count, seconds])
	_pending_zip = zip_path
	if with_dialog and DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		var filters := PackedStringArray(["*.zip;ZIP archive;application/zip"])
		var err := DisplayServer.file_dialog_show(
			"Export PNG sequence", "", _still_base_name() + ".zip", false,
			DisplayServer.FILE_DIALOG_MODE_SAVE_FILE, filters, _on_zip_destination
		)
		if err == OK:
			return
	_keep_zip_internal()

func _on_zip_destination(status: bool, paths: PackedStringArray, _filter_index: int) -> void:
	if not status or paths.is_empty():
		_keep_zip_internal()
		return
	var path := paths[0]
	if not path.to_lower().ends_with(".zip"):
		path += ".zip"
	var source := _pending_zip
	if source == "":
		return
	var bytes := FileAccess.get_file_as_bytes(source)
	var file := FileAccess.open(path, FileAccess.WRITE)
	var wrote := false
	if file != null:
		if not bytes.is_empty():
			wrote = file.store_buffer(bytes)
		file.close()
	if wrote:
		_pending_zip = ""
		DirAccess.remove_absolute(source)
		_set_render_progress(1.0, "Sequence exported.")
		_overlay.toast("Sequence exported", "film", Kit.SUCCESS)
	else:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		_keep_zip_internal()

func _remove_sequence_frames(dir: String) -> void:
	var dir_access := DirAccess.open(dir)
	if dir_access == null:
		return
	for name in dir_access.get_files():
		DirAccess.remove_absolute(dir.path_join(name))
	DirAccess.remove_absolute(dir)

func _keep_zip_internal() -> void:
	if _pending_zip == "":
		return
	var path := _pending_zip
	_pending_zip = ""
	var pub_res: Dictionary = RenderExport.publish_file(path, "zip", true)
	var final_path := str(pub_res.get("path", path))
	_last_render_path = final_path
	_set_render_progress(1.0, ("Sequence exported to: " if bool(pub_res.get("published", false)) else "Sequence kept in app storage: ") + final_path)
	_overlay.toast("Sequence saved" if bool(pub_res.get("published", false)) else "Sequence saved in app storage", "film", Kit.SUCCESS)

# -------------------------------------------------------------------------
# Project menu and settings
# -------------------------------------------------------------------------

func _open_project_menu(anchor: Control) -> void:
	if doc == null:
		return
	if _project_menu == null:
		return
	_project_menu.set_layout_mode(layout_mode())
	_project_menu.set_max_width(320.0)
	_project_menu.open_menu(anchor, "Project", doc.title, layout_mode() != "desktop")
	# Below 600 dp the top bar keeps only Back, the tabs, More, Save and this
	# menu. History moves here rather than disappearing; at 600 dp and above
	# the bar owns the same two actions and the menu does not duplicate them.
	if size.x < 600.0:
		_project_menu.add_action("undo", "Undo", "undo-2",
			doc.can_undo(), "Nothing to undo.")
		_project_menu.add_action("redo", "Redo", "redo-2",
			doc.can_redo(), "Nothing to redo.")
		_project_menu.add_separator()
	_project_menu.add_action("physics", "Physics simulation", "orbit")
	_project_menu.add_action("rig", "Rigging & poses", "bone")
	_project_menu.add_action("render_preview",
		"Exit live preview" if _render_mode else "Live render preview", "clapperboard")
	_project_menu.add_action("grid",
		"Hide grid" if (_view != null and _view.grid_enabled()) else "Show grid", "grid-3x3")
	_project_menu.add_action("frame", "Frame selection", "focus")
	_project_menu.add_action("joystick",
		"Hide joystick" if (_view != null and _view.joystick_enabled()) else "Show joystick", "move")
	_project_menu.add_action("media", "Audio & video reference", "film")
	if Features.motion_tracking_enabled():
		_project_menu.add_action("tracking", "Motion tracking (beta)", "target")
	_project_menu.add_separator()
	_project_menu.add_action("settings", "Project settings", "sliders-horizontal")
	_project_menu.add_action("import", "Import 3D model", "upload")
	_project_menu.add_action("graphics", "Graphics and performance", "gauge")
	_project_menu.add_action("interface", "Interface and scale", "monitor")
	_project_menu.add_action("performance", "Performance overlay", "timer")
	var instrumentation: Button = _project_menu.add_action(
		"instrumentation", "Instrumentation strip", "rows-3")
	instrumentation.visible = layout_mode() == "desktop"
	_project_menu.add_action("reset_layout", "Reset layout", "rotate-ccw")
	_project_menu.add_separator()
	_project_menu.add_action("shortcuts", "Gesture guide and shortcuts", "keyboard")
	_project_menu.add_action("about", "About Prodot Studio", "info")
	_project_menu.add_separator()
	_project_menu.add_action("close", "Close project", "x")
	_project_menu.add_credit("dangvietanh0", "https://github.com/dangvietanh0/")


func _on_project_menu_row(id: String) -> void:
	match id:
		"undo":
			_undo()
		"redo":
			_redo()
		"physics":
			_open_physics_menu(_workspace_bar.action_button("menu"))
		"rig":
			open_rig_float()
		"render_preview":
			set_render_preview(not _render_mode)
		"grid":
			if _view != null:
				_view.toggle_grid()
			_sync_context_state()
		"frame":
			_focus_selection()
		"joystick":
			set_joystick_enabled(not (_view != null and _view.joystick_enabled()))
		"media":
			_open_settings("media")
		"tracking":
			open_tracking_workspace()
		"settings":
			_open_settings()
		"import":
			_pick_model()
		"graphics":
			_open_settings("graphics")
		"interface":
			_open_interface_sheet()
		"performance":
			_open_performance_overlay()
		"instrumentation":
			_toggle_instrumentation()
		"reset_layout":
			_reset_layout()
		"shortcuts":
			_open_shortcuts_sheet()
		"about":
			_show_about()
		"close":
			request_close()


## Clears every panel geometry and expanded preference back to its default
## without touching the document or recording undo history.
func _reset_layout() -> void:
	var keys_to_clear := [
		"ui.rig_float.rect",
		"ui.render_float.rect",
		"ui.rig_float.expanded",
		"ui.render_float.expanded",
		"ui.graph_tracks_expanded",
		"ui.graph_library_expanded",
		"ui.graph_strip_expanded",
		"ui.material_library_expanded",
		"ui.graph.canvas_height",
		"ui.timeline.band_height",
		"ui.scene.outliner_expanded",
		"ui.scene.inspector_expanded",
		"ui.scene.outliner_hidden",
		"ui.scene.inspector_hidden",
		"ui.scene.column_width",
		"editor.collapsed_sections",
		"editor.scene_panel_expanded",
	]
	for key in keys_to_clear:
		Prefs.clear_value(key, false)
	Prefs.save_settings()

	if _rig_float != null and _rig_float.has_method("reset_layout"):
		_rig_float.reset_layout()
	if _render_float != null and _render_float.has_method("reset_layout"):
		_render_float.reset_layout()
	_drawer_pinned = false
	_workspace_panel_open = false
	_hide_workspace_panel()
	if _tool_rail != null and _tool_rail.has_method("set_collapsed"):
		_tool_rail.call("set_collapsed", false)
	if _scene_workspace != null:
		if _scene_workspace.has_method("set_column_width"):
			_scene_workspace.set_column_width(240.0, false)
		_scene_workspace._band_desired = 120.0
		_apply_collapsed_sections()
		_apply_hidden_sections()
		if _scene_workspace.has_method("_apply_geometry"):
			_scene_workspace._apply_geometry()
	if _timeline != null and _timeline.has_method("set_strip_expanded"):
		_timeline.set_strip_expanded(false)
	if _graph_workspace != null:
		if _graph_workspace.has_method("_reset_canvas_height"):
			_graph_workspace._reset_canvas_height()
		var tracks: Control = _graph_workspace.call("tracks_panel")
		if tracks != null and tracks.has_method("set_expanded"):
			tracks.call("set_expanded", true)
		var library: Control = _graph_workspace.call("saved_graphs_panel")
		if library != null and library.has_method("set_expanded"):
			library.call("set_expanded", true)
	if _shading_panel != null and _shading_panel.has_method("set_library_expanded"):
		_shading_panel.call("set_library_expanded", true, false)
	_apply_shell()
	if _overlay != null:
		_overlay.toast("Layout reset", "rotate-ccw", Kit.SUCCESS)


## The interface sheet: arrangement, orientation and interface scale.
func _open_interface_sheet() -> void:
	if doc == null:
		return
	var sheet = InterfaceSheetScript.new()
	sheet.setup(self)
	sheet.layout_selected.connect(func(mode: String) -> void:
		set_layout_mode(mode)
		sheet.call_deferred("close")
	)
	sheet.orientation_selected.connect(_on_settings_orientation)
	sheet.ui_scale_changed.connect(func(value: float) -> void:
		Prefs.set_value("display.user_scale", value)
	)
	_interface_sheet = sheet
	sheet.open(
		str(Prefs.get_value("display.layout", "auto")),
		_fit_percent,
		_fit_clamped
	)
	# A landscape phone has width to spare, so the sheet opens wide enough for
	# two columns and the scale slider stays above the fold. Portrait keeps the
	# single 560 dp column.
	var sheet_width := 560.0
	if size.y < 560.0 and size.x >= 780.0:
		sheet_width = clampf(size.x - 120.0, 620.0, 760.0)
	_overlay.show_sheet(
		"Interface",
		"Choose an arrangement. Desktop shrinks to fit instead of falling back.",
		sheet,
		[{"text": "Done", "primary": true}],
		{"width": sheet_width}
	)


func _open_project_settings() -> void:
	if doc == null:
		return
	_settings_interp = doc.interpolation
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 12)

	body.add_child(Kit.section_label("Project name"))
	var name_field := Kit.line_edit("Project name")
	name_field.text = doc.title
	name_field.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_DEFAULT
	body.add_child(name_field)

	body.add_child(Kit.section_label("Timing"))
	_settings_duration_field = _number_row(body, "Duration", "SEC", 0.25, 3600.0, 0.1, doc.duration, 46)
	_settings_fps_field = _number_row(body, "Frame rate", "FPS", 1.0, 120.0, 1.0, float(doc.fps), 40)

	body.add_child(Kit.section_label("Interpolation"))
	var modes := _segment_strip(body)
	var mode_group := ButtonGroup.new()
	mode_group.allow_unpress = false
	_settings_linear = Kit.text_toggle("Linear", "", true)
	_style_segment(_settings_linear)
	_settings_linear.button_group = mode_group
	_settings_linear.custom_minimum_size.x = 82
	_settings_linear.button_pressed = _settings_interp == "linear"
	_settings_linear.toggled.connect(func(on: bool) -> void:
		if on:
			_settings_interp = "linear"
			_sync_interpolation_buttons()
	)
	modes.add_child(_settings_linear)
	_settings_cubic = Kit.text_toggle("Cubic", "", true)
	_style_segment(_settings_cubic)
	_settings_cubic.button_group = mode_group
	_settings_cubic.custom_minimum_size.x = 82
	_settings_cubic.button_pressed = _settings_interp == "cubic"
	_settings_cubic.toggled.connect(func(on: bool) -> void:
		if on:
			_settings_interp = "cubic"
			_sync_interpolation_buttons()
	)
	modes.add_child(_settings_cubic)

	var note := Kit.label("Shortening the take removes keys beyond the new end. Frame rate changes the timecode ruler but not the stored key times.", 9, Kit.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(note)

	body.add_child(Kit.vsep())
	body.add_child(Kit.section_label("World"))
	var world_strip := _segment_strip(body)
	var world_group := ButtonGroup.new()
	world_group.allow_unpress = false
	var world_now := "studio" if doc.sky_mode == "procedural" else str(doc.sky_mode)
	for entry in [["none", "Dark"], ["studio", "Studio sky"], ["hdri", "HDRI"]]:
		var world_mode: String = entry[0]
		var world_btn := Kit.text_toggle(str(entry[1]), "", true)
		_style_segment(world_btn)
		world_btn.button_group = world_group
		world_btn.custom_minimum_size.x = 82
		world_btn.button_pressed = world_now == world_mode
		world_btn.disabled = world_mode == "hdri" and doc.sky_hdri_path == ""
		world_btn.toggled.connect(func(on: bool) -> void:
			if on and doc != null:
				doc.set_sky_mode(world_mode)
				_save_project(false)
		)
		world_strip.add_child(world_btn)
	var world_note := Kit.label("Dark has no ambient or sky light: the render stays black until you place a light. Preview keeps its editing light.", 9, Kit.TEXT_DIM)
	world_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(world_note)
	body.add_child(Kit.section_label("Sky HDRI"))
	var sky_status_text := "Procedural studio sky"
	if doc.sky_mode == "hdri" and doc.sky_hdri_path != "":
		sky_status_text = doc.sky_hdri_path.get_file()
	var sky_status := Kit.mono_label(sky_status_text, 10, Kit.TEXT_MUTED)
	sky_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	body.add_child(sky_status)
	var sky_actions := HBoxContainer.new()
	sky_actions.add_theme_constant_override("separation", 8)
	body.add_child(sky_actions)
	var sky_import_btn := Kit.text_button("Import HDRI", "sun", true, false)
	sky_import_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sky_actions.add_child(sky_import_btn)
	var sky_clear_btn := Kit.text_button("Clear", "x", false, false)
	sky_clear_btn.disabled = doc.sky_mode != "hdri" or doc.sky_hdri_path == ""
	sky_actions.add_child(sky_clear_btn)
	sky_import_btn.pressed.connect(func() -> void:
		if _overlay != null:
			_overlay.close_modal()
		_pick_sky_hdri()
	)
	sky_clear_btn.pressed.connect(func() -> void:
		if doc != null:
			doc.clear_sky_hdri()
			_save_project(false)
			sky_status.text = "Procedural studio sky"
			sky_clear_btn.disabled = true
	)
	var sky_exposure_field = _number_row(body, "Sky exposure", "EV", 0.05, 8.0, 0.05, doc.sky_hdri_exposure, 46)
	var sky_rotation_field = _number_row(body, "Sky rotation", "DEG", -180.0, 180.0, 5.0, doc.sky_hdri_rotation, 46)

	body.add_child(Kit.vsep())
	var stats := Kit.mono_label("%d objects · %d keys" % [doc.objects.size(), _total_keys()], 9, Kit.TEXT_DIM)
	body.add_child(stats)

	var apply := func() -> void:
		var clean := name_field.text.strip_edges()
		if clean == "":
			clean = doc.title
		doc.begin_edit("Project settings")
		doc.set_title(clean)
		doc.set_fps(int(round(_settings_fps_field.value)))
		doc.set_duration(_settings_duration_field.value)
		doc.set_interpolation(_settings_interp)
		doc.set_sky_properties(sky_exposure_field.value, sky_rotation_field.value)
		doc.end_edit()
		_save_project(false)
		_overlay.toast("Project settings updated", "check", Kit.SUCCESS)

	_overlay.show_modal("Project settings", "Stored locally with the project document.", body, [
		{"text": "Cancel", "compact": true},
		{"text": "Apply", "primary": true, "callback": apply},
	])

func _segment_strip(parent: Control) -> HBoxContainer:
	# Segmented controls sit on a quiet track. The selected segment is a
	# lighter fill, so the group reads without a frame around every option.
	var track := PanelContainer.new()
	track.add_theme_stylebox_override("panel", Kit.flat_style(Kit.SURFACE_2, Kit.R_CONTROL, Color(0, 0, 0, 0), 0))
	parent.add_child(track)
	var strip := HBoxContainer.new()
	strip.add_theme_constant_override("separation", 2)
	track.add_child(strip)
	return strip

func _style_segment(button: Button) -> void:
	button.add_theme_stylebox_override("normal", Kit.flat_style(Color(0, 0, 0, 0), Kit.R_CONTROL, Color(0, 0, 0, 0), 0))
	button.add_theme_stylebox_override("hover", Kit.flat_style(Kit.SURFACE_HOVER, Kit.R_CONTROL, Color(0, 0, 0, 0), 0))
	button.add_theme_stylebox_override("pressed", Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_CONTROL, Color(0, 0, 0, 0), 0))
	button.add_theme_stylebox_override("hover_pressed", Kit.flat_style(Kit.SURFACE_ACTIVE.lightened(0.04), Kit.R_CONTROL, Color(0, 0, 0, 0), 0))
	button.add_theme_color_override("font_color", Kit.TEXT_MUTED)
	button.add_theme_color_override("font_hover_color", Kit.TEXT)
	button.add_theme_color_override("font_pressed_color", Kit.TEXT)
	button.add_theme_color_override("font_hover_pressed_color", Kit.TEXT)
	button.add_theme_color_override("icon_normal_color", Kit.TEXT_MUTED)
	button.add_theme_color_override("icon_pressed_color", Kit.TEXT)

func _graphics_choice(parent: Control, title: String, hint: String, options: Array, current_value: Variant, on_change: Callable, disabled: bool = false) -> void:
	var block := VBoxContainer.new()
	block.add_theme_constant_override("separation", 5)
	parent.add_child(block)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	head.add_child(Kit.label(title, 12, Kit.TEXT))
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	if hint != "":
		head.add_child(Kit.label(hint, 11, Kit.TEXT_DIM if disabled else Kit.TEXT_MUTED))
	block.add_child(head)

	var strip := _segment_strip(block)
	var group := ButtonGroup.new()
	group.allow_unpress = false
	for option in options:
		var data: Dictionary = option
		var value: Variant = data.get("value")
		var button := Kit.text_toggle(str(data.get("label", "")), "", true)
		_style_segment(button)
		button.button_group = group
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.button_pressed = value == current_value
		button.disabled = disabled
		button.toggled.connect(func(on: bool) -> void:
			if on:
				on_change.call(value)
				# A single option edit moves the preset to Custom; keep the
				# preset chips honest instead of leaving the old one lit.
				_sync_preset_buttons()
		)
		strip.add_child(button)

func _open_graphics_settings() -> void:
	_open_settings("graphics")


func _open_settings(category: String = "general") -> void:
	if doc == null:
		return
	var panel = SettingsPanelScript.new()
	panel.setup(self)
	panel.renderer_restart_requested.connect(_on_settings_renderer_restart)
	panel.isolation_restart_requested.connect(_on_isolation_restart)
	panel.orientation_requested.connect(_on_settings_orientation)
	panel.risk_change_requested.connect(_on_settings_risk_change)
	panel.open_import_requested.connect(_open_import_sheet)
	_settings_panel = panel
	panel.open(category)
	_show_settings_surface(panel)


func _show_settings_surface(panel: Control) -> void:
	if _overlay == null:
		return
	_overlay.show_sheet(
		"Settings",
		"Device preferences, graphics, performance and output.",
		panel,
		[{"text": "Done", "primary": true}],
		{"width": 860.0}
	)


func _on_settings_renderer_restart(preference: String) -> void:
	var result: Dictionary = Gfx.prepare_renderer_switch(preference)
	if bool(result.get("blocked", false)):
		if _overlay != null:
			_overlay.toast(str(result.get("reason", "")), "triangle-alert", Kit.WARNING)
		if _settings_panel != null and is_instance_valid(_settings_panel):
			_settings_panel.call("sync_preset_buttons")
		return
	if not bool(result.get("restart_required", false)):
		if _overlay != null:
			_overlay.toast("%s is already running" % Gfx.renderer_label(preference), "info", Kit.TEXT_MUTED)
		if _settings_panel != null and is_instance_valid(_settings_panel):
			_settings_panel.call("sync_preset_buttons")
		return
	var args: PackedStringArray = result.get("args", PackedStringArray())
	if args.is_empty() or DisplayServer.get_name() == "headless":
		if _overlay != null:
			_overlay.toast("The renderer request was stored and will apply on the next launch", "restart", Kit.WARNING)
		return
	if doc != null and doc.is_dirty():
		_save_project(false, true)
	OS.set_restart_on_exit(true, args)
	get_tree().quit()


## Relaunch on the renderer that is running now so boot-time isolation
## switches (user://prodot_boot.cfg) take effect.
func _on_isolation_restart() -> void:
	var args := Gfx.build_restart_args(Gfx.actual_method())
	if args.is_empty() or DisplayServer.get_name() == "headless":
		if _overlay != null:
			_overlay.toast("The switches are saved and apply on the next launch", "restart", Kit.WARNING)
		return
	Diag.event("gpu", "restart for isolation switches: " + Gfx.isolation_summary())
	if doc != null and doc.is_dirty():
		_save_project(false, true)
	OS.set_restart_on_exit(true, args)
	get_tree().quit()


func _on_settings_orientation(value: String) -> void:
	if value == "auto":
		if DisplayServer.has_feature(DisplayServer.FEATURE_ORIENTATION):
			DisplayServer.screen_set_orientation(DisplayServer.SCREEN_SENSOR)
		return
	var host := get_parent()
	while host != null and not host.has_method("apply_orientation"):
		host = host.get_parent()
	if host == null or not bool(host.call("apply_orientation", value)):
		if _overlay != null:
			_overlay.toast("This device does not allow apps to lock orientation", "triangle-alert", Kit.WARNING)


func _on_settings_risk_change(enabled: bool) -> void:
	if not Gfx.risk_supported():
		return
	if not enabled:
		Gfx.disable_risk()
		if _overlay != null:
			_overlay.toast(RISK_RESTORED_TOAST, "check", Kit.SUCCESS)
		_open_graphics_settings()
		return
	if _overlay == null:
		return
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	var message := Kit.label(RISK_CONFIRM_BODY, Kit.TYPE_BODY, Kit.TEXT_MUTED)
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(message)
	var actions: Array = RISK_CONFIRM_ACTIONS.duplicate(true)
	actions[0]["callback"] = func() -> void: _open_graphics_settings()
	actions[1]["callback"] = _confirm_risk_enable
	_overlay.show_modal(RISK_CONFIRM_TITLE, "", body, actions)


func _confirm_risk_enable() -> void:
	if not Gfx.risk_supported():
		return
	# The probe is persisted inside enable_risk() before the profile applies.
	Gfx.enable_risk()
	await RenderingServer.frame_post_draw
	Gfx.confirm_risk_probe()
	if _overlay != null:
		_overlay.toast(RISK_ENABLED_TOAST, "check", Kit.SUCCESS)
	_open_graphics_settings()


## The on-screen navigation joystick (viewport and camera view). One switch,
## persisted, shared by the project menu, the settings sheet and the toggle
## shown in the camera view.
func set_joystick_enabled(enabled: bool) -> void:
	Prefs.set_value("editor.joystick", enabled)
	if _view != null:
		_view.set_joystick_enabled(enabled, false)


func _on_view_joystick_toggled(enabled: bool) -> void:
	Prefs.set_value("editor.joystick", enabled)


func _on_settings_pref_changed(key: String) -> void:
	match key:
		Features.PREF_MOTION_TRACKING:
			if not Features.motion_tracking_enabled():
				close_tracking_workspace()
		"editor.autosave_seconds":
			var seconds := _autosave_seconds()
			if _autosave != null:
				_autosave.wait_time = maxf(0.05, seconds)
				if seconds > 0.0:
					_autosave.start()
				else:
					_autosave.stop()
		"editor.show_fps", "performance.overlay", "performance.frame_graph", \
		"performance.adaptive_quality", "performance.target_fps", \
		"performance.min_preview_scale", "performance.preview_update", \
		"performance.preview_cap", "performance.max_fps", "performance.vsync":
			_apply_perf_preferences()
		"editor.joystick":
			if _view != null:
				_view.set_joystick_enabled(bool(Prefs.get_value("editor.joystick", false)), false)
		"editor.reduce_motion":
			if _overlay != null and _overlay.has_method("set_reduce_motion"):
				_overlay.set_reduce_motion(bool(Prefs.get_value("editor.reduce_motion", false)))
		"editor.haptics":
			if bool(Prefs.get_value("editor.haptics", false)):
				Input.vibrate_handheld(12)
		"editor.gizmo_size", "editor.translate_snap", "editor.rotate_snap", "editor.scale_snap":
			_apply_transform_preferences()
		"editor.timeline_default":
			if _timeline != null:
				_timeline.set_mode(str(Prefs.get_value("editor.timeline_default", "dope")))
		"rig.show_overlay":
			_sync_rig_overlay()
		"display.keep_screen_on":
			DisplayServer.screen_set_keep_on(bool(Prefs.get_value("display.keep_screen_on", true)))
		"display.fullscreen":
			if OS.get_name() != "Android" and OS.get_name() != "iOS":
				var fullscreen := bool(Prefs.get_value("display.fullscreen", false))
				DisplayServer.window_set_mode(
					DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
				)
		"display.orientation":
			_on_settings_orientation(str(Prefs.get_value("display.orientation", "auto")))
		_:
			if key.ends_with(".reset"):
				_apply_editor_preferences()
				_apply_perf_preferences()
				if key.begins_with("display"):
					DisplayServer.screen_set_keep_on(bool(Prefs.get_value("display.keep_screen_on", true)))
				if _view != null:
					_view.queue_redraw()
	if _view != null:
		_view.request_preview_update()


func _apply_editor_preferences() -> void:
	if _timeline != null:
		_timeline.set_mode(str(Prefs.get_value("editor.timeline_default", "dope")))
	_apply_transform_preferences()
	if _overlay != null and _overlay.has_method("set_reduce_motion"):
		_overlay.set_reduce_motion(bool(Prefs.get_value("editor.reduce_motion", false)))


func _apply_transform_preferences() -> void:
	if _view == null:
		return
	if _view.has_method("set_gizmo_scale"):
		_view.set_gizmo_scale(float(Prefs.get_value("editor.gizmo_size", 1.25)))
	if _view.has_method("set_snap_values"):
		_view.set_snap_values(
			float(Prefs.get_value("editor.translate_snap", 0.25)),
			float(Prefs.get_value("editor.rotate_snap", 15.0)),
			float(Prefs.get_value("editor.scale_snap", 0.25))
		)


func _autosave_seconds() -> float:
	return clampf(float(Prefs.get_value("editor.autosave_seconds", AUTOSAVE_SECONDS)), 0.0, 600.0)


func _graphics_antialiasing(parent: Control, unavailable: String) -> void:
	parent.add_child(Kit.section_label("Anti-aliasing"))
	# See Gfx.msaa_mode_for(): labels name what the backend really allocates
	# (FXAA on phones where a sample count is unsupported or unaffordable).
	_graphics_choice(parent, "Samples", "MSAA", [
		{"label": Gfx.msaa_label(0), "value": 0},
		{"label": Gfx.msaa_label(1), "value": 1},
		{"label": Gfx.msaa_label(2), "value": 2},
		{"label": Gfx.msaa_label(3), "value": 3},
	], Gfx.msaa, func(value: Variant) -> void: Gfx.set_option("msaa", value))
	_graphics_choice(parent, "Temporal", unavailable, [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.taa, func(value: Variant) -> void: Gfx.set_option("taa", value))

func _graphics_lighting(parent: Control, unavailable: String) -> void:
	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Lighting and surfaces"))
	_graphics_choice(parent, "Ambient occlusion", unavailable, [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.ssao, func(value: Variant) -> void: Gfx.set_option("ssao", value))
	_graphics_choice(parent, "AO quality", "", [
		{"label": "Low", "value": 0},
		{"label": "Medium", "value": 1},
		{"label": "High", "value": 2},
		{"label": "Ultra", "value": 3},
	], Gfx.ssao_quality, func(value: Variant) -> void: Gfx.set_option("ssao_quality", value))
	_graphics_choice(parent, "Global illumination", "SDFGI / VoxelGI", [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.gi_enabled, func(value: Variant) -> void: Gfx.set_option("gi_enabled", value))
	_graphics_choice(parent, "GI mode", "", [
		{"label": "Auto", "value": "auto"},
		{"label": "SDFGI", "value": "sdfgi"},
		{"label": "VoxelGI", "value": "voxel"},
	], Gfx.gi_mode, func(value: Variant) -> void: Gfx.set_option("gi_mode", value))
	_graphics_choice(parent, "Indirect lighting", unavailable, [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.ssil, func(value: Variant) -> void: Gfx.set_option("ssil", value))
	_graphics_choice(parent, "Screen-space reflections", unavailable, [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.ssr, func(value: Variant) -> void: Gfx.set_option("ssr", value))
	_graphics_choice(parent, "SSR quality", "", [
		{"label": "Low", "value": 0},
		{"label": "High", "value": 1},
	], Gfx.ssr_quality, func(value: Variant) -> void: Gfx.set_option("ssr_quality", value))
	_graphics_choice(parent, "Reflection probe", "env", [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.reflection_probe, func(value: Variant) -> void: Gfx.set_option("reflection_probe", value))
	_graphics_choice(parent, "Glow", "", [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.glow, func(value: Variant) -> void: Gfx.set_option("glow", value))
	_graphics_choice(parent, "Volumetric fog", unavailable, [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.volumetric_fog, func(value: Variant) -> void: Gfx.set_option("volumetric_fog", value))
	_graphics_choice(parent, "Light shafts", "anisotropy", [
		{"label": "Soft", "value": 0.25},
		{"label": "Crisp", "value": 0.65},
		{"label": "Strong", "value": 0.85},
	], Gfx.volumetric_fog_anisotropy, func(value: Variant) -> void: Gfx.set_option("volumetric_fog_anisotropy", value))
	_graphics_choice(parent, "Depth fog", "", [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.depth_fog, func(value: Variant) -> void: Gfx.set_option("depth_fog", value))
	_graphics_choice(parent, "Volumetric clouds", "sky", [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.clouds_enabled, func(value: Variant) -> void: Gfx.set_option("clouds_enabled", value))

func _graphics_shadows(parent: Control) -> void:
	parent.add_child(Kit.section_label("Shadows"))
	_graphics_choice(parent, "Filter quality", "", [
		{"label": "Low", "value": 0},
		{"label": "Medium", "value": 1},
		{"label": "High", "value": 2},
		{"label": "Ultra", "value": 3},
	], Gfx.shadow_quality, func(value: Variant) -> void: Gfx.set_option("shadow_quality", value))
	_graphics_choice(parent, "Cascades", "sun", [
		{"label": "1", "value": 1},
		{"label": "2", "value": 2},
		{"label": "4", "value": 4},
	], Gfx.shadow_splits, func(value: Variant) -> void: Gfx.set_option("shadow_splits", value))
	_graphics_choice(parent, "Range", "meters", [
		{"label": "25", "value": 25.0},
		{"label": "40", "value": 40.0},
		{"label": "60", "value": 60.0},
		{"label": "100", "value": 100.0},
	], Gfx.shadow_distance, func(value: Variant) -> void: Gfx.set_option("shadow_distance", value))

func _graphics_performance(parent: Control) -> void:
	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Performance"))
	_graphics_choice(parent, "3D resolution", "%", [
		{"label": "60", "value": 0.6},
		{"label": "80", "value": 0.8},
		{"label": "100", "value": 1.0},
	], Gfx.scale_3d, func(value: Variant) -> void: Gfx.set_option("scale_3d", value))
	_graphics_choice(parent, "Draft while editing", "interaction", [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.draft_editing, func(value: Variant) -> void:
		Gfx.set_draft_editing(value)
		if _view != null:
			_view.set_draft_quality(value)
	)
	_graphics_choice(parent, "Frame cap", "fps", [
		{"label": "30", "value": 30},
		{"label": "60", "value": 60},
		{"label": "90", "value": 90},
		{"label": "120", "value": 120},
	], Gfx.max_fps, func(value: Variant) -> void: Gfx.set_option("max_fps", value))

func graphics_preset_row(parent: Control, reopen: bool = true) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	parent.add_child(box)
	var grid := GridContainer.new()
	grid.columns = 4 if size.x >= 700.0 else 2
	grid.add_theme_constant_override("h_separation", 2)
	grid.add_theme_constant_override("v_separation", 2)
	box.add_child(grid)
	_preset_buttons.clear()
	var group := ButtonGroup.new()
	group.allow_unpress = false
	for entry in [
		{"label": "Performance", "value": "performance"},
		{"label": "Balanced", "value": "balanced"},
		{"label": "Quality", "value": "quality"},
	]:
		var data: Dictionary = entry
		var preset_name := str(data.get("value"))
		var button := Kit.text_toggle(str(data.get("label")), "", true)
		_style_segment(button)
		button.button_group = group
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.set_meta("preset", preset_name)
		button.button_pressed = Gfx.preset == preset_name
		button.toggled.connect(func(on: bool) -> void:
			if on:
				Gfx.apply_preset(preset_name)
				_sync_preset_buttons()
				if reopen:
					call_deferred("_open_graphics_settings")
		)
		grid.add_child(button)
		_preset_buttons.append(button)

	# Custom is a state readout, not an action. A single option edit already
	# moves the preset there; tapping it would only pretend to do something.
	var custom := Kit.text_toggle("Custom", "", true)
	_style_segment(custom)
	custom.set_meta("preset", "custom")
	custom.button_pressed = Gfx.preset == "custom"
	custom.disabled = true
	custom.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(custom)
	_preset_buttons.append(custom)

	var reset := Kit.text_button("Reset to Balanced", "rotate-ccw", false, true)
	reset.custom_minimum_size.y = 44.0
	reset.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	reset.pressed.connect(func() -> void:
		Gfx.apply_preset("balanced")
		_sync_preset_buttons()
		if reopen:
			call_deferred("_open_graphics_settings")
	)
	box.add_child(reset)
	_preset_buttons.append(reset)


func _sync_preset_buttons() -> void:
	for button in _preset_buttons:
		if not is_instance_valid(button):
			continue
		var name := str(button.get_meta("preset", ""))
		if name == "":
			continue
		button.set_pressed_no_signal(name == Gfx.preset)
		if name == "custom":
			button.add_theme_color_override(
				"font_disabled_color", Kit.TEXT if name == Gfx.preset else Kit.TEXT_DIM
			)

func _number_row(parent: Control, label_text: String, badge: String, min_value: float, max_value: float, step: float, value: float, badge_width: int) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	parent.add_child(row)
	var label := Kit.label(label_text, 11, Kit.TEXT_MUTED)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(label)
	var field = NumberFieldScript.new()
	field.axis = badge
	field.badge_width = badge_width
	field.axis_color = Kit.TEXT_MUTED
	field.min_value = min_value
	field.max_value = max_value
	field.step = step
	field.custom_minimum_size.x = 134
	field.set_value(value)
	row.add_child(field)
	return field

func _sync_interpolation_buttons() -> void:
	if _settings_linear == null:
		return
	_settings_linear.set_pressed_no_signal(_settings_interp == "linear")
	_settings_cubic.set_pressed_no_signal(_settings_interp == "cubic")

func _total_keys() -> int:
	if doc == null:
		return 0
	var count := 0
	for obj in doc.objects:
		var id := str(obj.get("id", ""))
		for channel in doc.CHANNELS:
			count += doc.get_channel_keys(id, channel).size()
	return count

# -------------------------------------------------------------------------
# Material surfaces
# -------------------------------------------------------------------------

func _on_shading_panel_changed() -> void:
	_on_material_sheet_changed("")


func _on_material_panel_state_changed() -> void:
	_sync_context_state()


func _on_material_library_expanded_changed(_expanded: bool) -> void:
	_sync_context_state()


func _on_shading_target_picked(object_id: String, part_path: String, _surface: int) -> void:
	if doc == null or object_id == "":
		return
	if part_path != "":
		doc.set_selected_part(object_id, part_path)
	else:
		doc.clear_selected_part()
		doc.set_selection(object_id)
	_sync_context_state()


func _on_material_sheet_changed(_material_id: String) -> void:
	if _inspector != null:
		_inspector._rebuild()
	_sync_context_state()


func _on_material_color_requested(property: String, current: Color, material_id: String) -> void:
	var target_material := material_id
	open_color_sheet(
		{"kind": "material", "id": target_material},
		property,
		current,
		func(color: Color) -> void:
			if doc != null and doc.material_system != null:
				doc.material_system.update_material(
					target_material, {property: "#" + color.to_html(false)}
				)
	)


func _confirm_delete_material(material_id: String) -> void:
	if doc == null or doc.material_system == null:
		return
	var record: Dictionary = doc.material_system.get_material(material_id)
	if record.is_empty():
		return
	var label := str(record.get("name", "this material"))
	_overlay.confirm(
		"Delete material?",
		"Delete %s? Objects keep their shapes but lose this material." % label,
		"Delete",
		func() -> void: _delete_material(material_id)
	)


func _delete_material(material_id: String) -> void:
	if doc == null or doc.material_system == null:
		return
	doc.begin_edit("Delete material")
	var ok: bool = doc.material_system.delete_material(material_id)
	doc.end_edit()
	if ok:
		_on_material_sheet_changed(material_id)
		if _shading_panel != null:
			_shading_panel.refresh()
		_overlay.toast("Material deleted", "trash-2", Kit.TEXT_MUTED)


var _pending_export_material_id := ""


func _pick_import_material() -> void:
	if doc == null or doc.material_system == null:
		return
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		var filters := PackedStringArray([
			"*.gdshader, *.gdshaderinc, *.shader, *.tres, *.res, *.glsl, *.frag, *.blend, *.glb, *.gltf, *.mtlx, *.kmat, *.json;Shaders & Materials (Godot, Blender, glTF, MaterialX)",
			"*.gdshader, *.gdshaderinc, *.shader, *.tres, *.res;Godot Shaders & Resources",
			"*.blend;Blender Scene Materials (.blend)",
			"*.glsl, *.frag;GLSL / Shadertoy Fragment Shaders",
			"*.glb, *.gltf, *.mtlx, *.kmat, *.json;Standard PBR Materials (glTF, MaterialX, Prodot Studio)",
		])
		var err := DisplayServer.file_dialog_show(
			"Import Shader or Material", "", "", false,
			DisplayServer.FILE_DIALOG_MODE_OPEN_FILE,
			filters, _on_import_material_selected
		)
		if err != OK:
			_overlay.toast("The file picker could not be opened", "triangle-alert", Kit.DANGER)
	else:
		_overlay.toast("This platform has no native file picker", "triangle-alert", Kit.WARNING)


func _on_import_material_selected(status: bool, paths: PackedStringArray, _filter_index: int) -> void:
	if not status or paths.is_empty():
		return
	import_material_file(str(paths[0]))


func import_material_file(uri: String) -> String:
	if doc == null or doc.material_system == null:
		return ""
	if doc.project_dir == "":
		_save_project(false)
	doc.begin_edit("Import material")
	var res: Dictionary = MaterialExchangeScript.import_material(doc.material_system, uri, doc.project_dir)
	doc.end_edit()
	if not bool(res.get("ok", false)):
		if _overlay != null:
			_overlay.toast(str(res.get("error", "Material import failed")), "triangle-alert", Kit.DANGER)
		return ""
	var mid := str(res.get("material_id", ""))
	if _shading_panel != null:
		_shading_panel.refresh()
		if mid != "":
			_shading_panel.select_material(mid)
	_on_material_sheet_changed(mid)
	if _overlay != null:
		var fmt := str(res.get("format", "")).to_upper()
		var cnt := int(res.get("count", 1))
		var msg := "Imported %d materials (%s): %s" % [cnt, fmt, str(res.get("name", "Material"))] if cnt > 1 else "Imported (%s): %s" % [fmt, str(res.get("name", "Material"))]
		_overlay.toast(msg, "check", Kit.SUCCESS)
	return mid


func _pick_export_material(material_id: String) -> void:
	if doc == null or doc.material_system == null or material_id == "":
		return
	var record: Dictionary = doc.material_system.get_material(material_id)
	if record.is_empty():
		return
	_pending_export_material_id = material_id
	var slug := str(record.get("name", "material")).strip_edges().to_snake_case()
	if slug == "":
		slug = "material"
	var desktop := OS.get_name() in ["Windows", "macOS", "Linux", "FreeBSD"] and DisplayServer.get_name() != "headless"
	if desktop and DisplayServer.has_method("file_dialog_show"):
		var filters := PackedStringArray([
			"*.glb;glTF Binary Material Sphere",
			"*.gltf;glTF JSON Material Sphere",
			"*.mtlx;MaterialX Standard Surface",
			"*.kmat;Prodot Studio Node Graph Material",
			"*.gdshader;Godot 4 Spatial Shader",
		])
		DisplayServer.file_dialog_show(
			"Export Material", "", "%s.glb" % slug, false,
			DisplayServer.FILE_DIALOG_MODE_SAVE_FILE,
			filters, _on_export_material_selected
		)
		return
	export_material_file(material_id, "user://exports/materials/%s.glb" % slug)


func _on_export_material_selected(status: bool, paths: PackedStringArray, filter_index: int) -> void:
	if not status or paths.is_empty() or _pending_export_material_id == "":
		return
	var path := str(paths[0])
	if path.get_extension().to_lower() == "":
		var exts := ["glb", "gltf", "mtlx", "kmat", "gdshader"]
		var idx := clampi(filter_index, 0, exts.size() - 1)
		path += "." + exts[idx]
	export_material_file(_pending_export_material_id, path)


func export_material_file(material_id: String, dest_path: String) -> Dictionary:
	if doc == null or doc.material_system == null:
		return {"ok": false, "error": "No material library"}
	var res: Dictionary = MaterialExchangeScript.export_material(doc.material_system, material_id, dest_path)
	if bool(res.get("ok", false)):
		var pub_res: Dictionary = RenderExport.publish_file(str(res.get("path", dest_path)), str(res.get("format", "")), false)
		if bool(pub_res.get("published", false)):
			res["path"] = str(pub_res.get("path", dest_path))
	if _overlay != null:
		if bool(res.get("ok", false)):
			_overlay.toast("Material exported (%s)" % str(res.get("format", "")).to_upper(), "check", Kit.SUCCESS)
		else:
			_overlay.toast(str(res.get("error", "Material export failed")), "triangle-alert", Kit.DANGER)
	return res


# -------------------------------------------------------------------------
# Color sheet
# -------------------------------------------------------------------------

func _open_color_sheet(property: String) -> void:
	if doc == null or doc.selected_id == "":
		return
	var obj: Dictionary = doc.get_selected_object()
	if obj.is_empty():
		return
	var selected := doc.selected_id
	var current := Color.from_string(str(obj.get(property, "#A8A8A8")), Color(0.6, 0.6, 0.6))
	var commit := func(color: Color) -> void:
		if property == "color":
			doc.set_material_color(selected, color)
		else:
			doc.set_light_property(selected, property, "#" + color.to_html(false))
	open_color_sheet(
		{"kind": "light" if property != "color" else "object", "id": selected},
		property,
		current,
		commit
	)


## One color surface for every target. The target carries the object, light or
## material identity; `on_commit` writes the field and the caller owns the edit
## semantics. The sheet itself owns the undo boundary for the whole change.
func open_color_sheet(target: Dictionary, property: String, current: Color, on_commit: Callable) -> void:
	if doc == null:
		return
	_color_sheet_active = true
	_color_target = target.duplicate(true)
	_color_id = str(_color_target.get("id", ""))
	_color_property = property
	_color_value = current
	_color_commit = on_commit
	doc.begin_edit("Change color")

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 10)

	_color_preview = PanelContainer.new()
	_color_preview.custom_minimum_size.y = 54
	_color_preview.add_theme_stylebox_override("panel", _color_preview_style())
	body.add_child(_color_preview)
	_color_preview_label = Kit.mono_label("#" + _color_value.to_html(false).to_upper(), 11, Kit.TEXT)
	_color_preview_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_color_preview_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_color_preview.add_child(_color_preview_label)

	body.add_child(Kit.section_label("Palette"))
	var grid := GridContainer.new()
	grid.columns = 6
	grid.add_theme_constant_override("h_separation", 5)
	grid.add_theme_constant_override("v_separation", 5)
	body.add_child(grid)
	for hex in COLOR_PALETTE:
		var color := Color.from_string(str(hex), Color.GRAY)
		var swatch := Button.new()
		swatch.focus_mode = Control.FOCUS_NONE
		swatch.custom_minimum_size = Vector2(Kit.FIELD, Kit.FIELD)
		swatch.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		swatch.tooltip_text = str(hex)
		swatch.add_theme_stylebox_override("normal", Kit.flat_style(color, Kit.R_CONTROL, Kit.CONTROL_BORDER, 1))
		swatch.add_theme_stylebox_override("hover", Kit.flat_style(color.lightened(0.09), Kit.R_CONTROL, Kit.TEXT_MUTED, 1))
		swatch.add_theme_stylebox_override("pressed", Kit.flat_style(color.darkened(0.12), Kit.R_CONTROL, Kit.FOCUS, 1))
		swatch.pressed.connect(_set_color_value.bind(color))
		grid.add_child(swatch)

	body.add_child(Kit.section_label("Hex value"))
	_color_hex = Kit.line_edit("#RRGGBB")
	_color_hex.text = "#" + _color_value.to_html(false).to_upper()
	_color_hex.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_DEFAULT
	_color_hex.text_submitted.connect(_on_hex_submitted)
	_color_hex.focus_exited.connect(_on_hex_focus_lost)
	body.add_child(_color_hex)

	body.add_child(Kit.section_label("Channels"))
	for i in range(3):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		body.add_child(row)
		var channel_label := Kit.mono_label(["R", "G", "B"][i], 9, Kit.TEXT_MUTED)
		channel_label.custom_minimum_size.x = 12
		channel_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(channel_label)
		var bar = ScrubBarScript.new()
		bar.min_value = 0.0
		bar.max_value = 1.0
		bar.value = _color_value[i]
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.fill_color = Kit.AXIS_X if i == 0 else (Kit.AXIS_Y if i == 1 else Kit.AXIS_Z)
		bar.value_changed.connect(_on_rgb_changed.bind(i))
		row.add_child(bar)
		_color_rgb.append(bar)

	var note := Kit.label("Colors are written to the object as you edit. Use Undo to revert the whole change.", 9, Kit.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(note)

	var sheet_title := "Color"
	var sheet_subtitle := "Base color"
	match str(_color_target.get("kind", "object")):
		"light":
			sheet_title = "Light color"
			sheet_subtitle = "Light tint"
		"material":
			sheet_title = "Material colour"
			sheet_subtitle = "Base colour"
	_overlay.show_modal(sheet_title, sheet_subtitle, body, [{"text": "Done", "primary": true}])
	_sync_color_controls()

func _color_preview_style() -> StyleBoxFlat:
	var style := Kit.flat_style(_color_value, Kit.R_CONTROL, Kit.CONTROL_BORDER, 1)
	style.content_margin_left = 10
	style.content_margin_right = 10
	return style

func _set_color_value(color: Color) -> void:
	if not _color_sheet_active or doc == null:
		return
	_color_value = Color(clampf(color.r, 0.0, 1.0), clampf(color.g, 0.0, 1.0), clampf(color.b, 0.0, 1.0), 1.0)
	if _color_commit.is_valid():
		_color_commit.call(_color_value)
	_sync_color_controls()

func _sync_color_controls() -> void:
	if _color_preview != null:
		_color_preview.add_theme_stylebox_override("panel", _color_preview_style())
	if _color_preview_label != null:
		var luminance := _color_value.r * 0.299 + _color_value.g * 0.587 + _color_value.b * 0.114
		_color_preview_label.add_theme_color_override("font_color", Color(0.03, 0.03, 0.03) if luminance > 0.58 else Color(0.94, 0.94, 0.94))
		_color_preview_label.text = "#" + _color_value.to_html(false).to_upper()
	_color_updating = true
	for i in range(mini(3, _color_rgb.size())):
		_color_rgb[i].set_value(_color_value[i])
	_color_updating = false
	if _color_hex != null and not _color_hex.has_focus():
		_color_hex.text = "#" + _color_value.to_html(false).to_upper()

func _on_rgb_changed(value: float, index: int) -> void:
	if _color_updating:
		return
	var color := _color_value
	color[index] = clampf(value, 0.0, 1.0)
	_set_color_value(color)

func _on_hex_submitted(text_value: String) -> void:
	var clean := text_value.strip_edges()
	if not clean.begins_with("#"):
		clean = "#" + clean
	if not clean.is_valid_html_color():
		if _color_hex != null:
			_color_hex.text = "#" + _color_value.to_html(false).to_upper()
		return
	_set_color_value(Color.from_string(clean, _color_value))

func _on_hex_focus_lost() -> void:
	if _color_hex != null:
		_on_hex_submitted(_color_hex.text)

func _on_modal_opened() -> void:
	# A modal dims the workbench, so its floating HUD must not peek above the
	# surface. The 3D scene remains visible through the scrim.
	if _view != null:
		_view.set_hud_visible(false)

func _on_modal_closed() -> void:
	if _view != null and not _render_mode and not _look_through:
		_view.set_hud_visible(true)
	if not _color_sheet_active:
		return
	_color_sheet_active = false
	if doc != null and is_instance_valid(doc):
		doc.end_edit()
	_color_commit = Callable()
	_color_target.clear()
	_color_preview = null
	_color_preview_label = null
	_color_hex = null
	_color_rgb.clear()

# -------------------------------------------------------------------------
# Help and about
# -------------------------------------------------------------------------

func _show_help() -> void:
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 9)
	var intro := Kit.label("Direct manipulation first. Every gesture is reversible from the undo buttons in the top bar.", 11, Kit.TEXT_MUTED)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(intro)
	body.add_child(Kit.section_label("Viewport"))
	body.add_child(_help_row("One finger", "Orbit around the scene"))
	body.add_child(_help_row("Two fingers", "Pan and pinch to zoom"))
	body.add_child(_help_row("Tap", "Select an object"))
	body.add_child(_help_row("Drag an axis", "Move, rotate or scale with the active tool"))
	body.add_child(_help_row("Compass chip", "Cycle perspective, front, right and top"))
	body.add_child(Kit.section_label("Animation"))
	body.add_child(_help_row("Timeline ruler", "Scrub the playhead"))
	body.add_child(_help_row("Diamond button", "Key all transforms at the playhead"))
	body.add_child(_help_row("AUTO", "Write a key whenever a transform changes"))
	body.add_child(_help_row("Drag a key", "Retime it, snapped to frames when enabled"))
	body.add_child(_help_row("Speed graph", "Plot engine-sampled speed for the selected channel"))
	body.add_child(_help_row("Ease handles", "Drag a handle or use EASE to change the source key"))
	body.add_child(Kit.section_label("Render and import"))
	body.add_child(_help_row("Render and export", "Still images and PNG frame sequences"))
	body.add_child(_help_row("Still", "Capture now at the selected size and MSAA"))
	body.add_child(_help_row("Import model", "glTF/GLB, FBX (ufbx), Godot Scene (.tscn) and OBJ"))
	body.add_child(_help_row("Android SAF", "An OBJ may not read sibling MTL/texture files"))
	body.add_child(_help_row("MP4", "Not available; sequences are ZIP files of PNG frames"))
	body.add_child(Kit.section_label("Hardware keyboard"))
	body.add_child(_help_row("Space", "Play or pause"))
	body.add_child(_help_row("F", "Frame selection"))
	body.add_child(_help_row("1 – 4", "Select, move, rotate, scale"))
	body.add_child(_help_row("Ctrl + Z / Shift + Z", "Undo / redo"))
	body.add_child(_help_row("Ctrl + S", "Save project"))
	_overlay.show_modal("Gesture guide", "Prodot Studio is built for touch, not for a mouse.", body, [
		{"text": "Close", "primary": true},
	])

func _help_row(key: String, description: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var key_label := Kit.mono_label(key, 9, Kit.FOCUS_BRIGHT)
	key_label.custom_minimum_size.x = 116
	key_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(key_label)
	var text_label := Kit.label(description, 11, Kit.TEXT_MUTED)
	text_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(text_label)
	return row

func _show_about() -> void:
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 10)
	var intro := Kit.label("Prodot Studio is a local-first 3D animation workspace for touch screens. It uses the Godot renderer, animation system and scene runtime as its foundation.", 11, Kit.TEXT_MUTED)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(intro)
	body.add_child(Kit.vsep())
	body.add_child(_info_row("Version", "0.1"))
	body.add_child(_info_row("Engine", _engine_version()))
	body.add_child(_info_row("Renderer", Gfx.display_name()))
	body.add_child(_info_row("Project", doc.title if doc != null else "Untitled"))
	body.add_child(_info_row("Credit", "dangvietanh0"))
	body.add_child(_info_row("Git", "https://github.com/dangvietanh0/"))
	body.add_child(Kit.vsep())
	var note := Kit.label("Projects and imported models stay in on-device app storage. Stills are real PNG captures at the selected size and MSAA. Sequences are real PNG frames packaged as a ZIP; MP4 encoding is not included.", 9, Kit.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(note)
	var limits := Kit.label("Import: glTF/GLB, FBX (ufbx), Godot Scene (.tscn) and OBJ. On Android, SAF may prevent an OBJ from reading sibling MTL/texture files.", 9, Kit.TEXT_DIM)
	limits.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(limits)
	var licenses := Kit.label("Engine: Godot (MIT). Fonts: IBM Plex Sans and IBM Plex Mono (SIL OFL). Icons: Lucide (ISC). Full notices are bundled with this build.", 9, Kit.TEXT_DIM)
	licenses.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(licenses)
	_overlay.show_modal("About Prodot Studio", "A quiet tool for motion.", body, [
		{"text": "Close", "primary": true},
	])

func _info_row(key: String, value: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var label := Kit.label(key, 10, Kit.TEXT_DIM)
	label.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	row.add_child(label)
	var value_label := Kit.mono_label(value, 9, Kit.TEXT_MUTED)
	value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	value_label.custom_minimum_size.x = 80
	row.add_child(value_label)
	return row

func _engine_version() -> String:
	var info := Engine.get_version_info()
	return "%d.%d.%d-%s" % [
		int(info.get("major", 4)),
		int(info.get("minor", 0)),
		int(info.get("patch", 0)),
		str(info.get("status", "stable")),
	]
