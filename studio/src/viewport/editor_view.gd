extends Control
## The 3D preview, editor camera and touch transform gizmo.
##
## A SubViewport renders the document world. The surrounding Control draws the
## selection box, the axis gizmo, the orientation compass and transient
## transform readouts. One finger orbits, two fingers pan and pinch, tapping
## selects, dragging an axis manipulates the selected object.

const HUD_BG := Color(0.063, 0.063, 0.063, 0.90)
const DRAFT_SCALE := 0.72
const DRAFT_CAP := 1400
const DRAFT_IDLE_DELAY := 0.45
## Mesh LOD aggressiveness (screen-space error in pixels) in the editing
## preview and while a gesture runs. Real-Time Render and exports keep the
## Gfx value. Imports get automatic LODs, so a dense model drops to a coarser
## level as soon as the extra triangles stop being visible.
const PREVIEW_LOD_THRESHOLD := 4.0
const DRAFT_LOD_THRESHOLD := 8.0
## The passive readout samples at 4 Hz, never once per frame.
const FPS_SAMPLE_INTERVAL := 0.25

## Projected camera/light chrome. Clean borderless white 1.0 dp lines matching
## standard 3D viewports without dark casing/underlays or overlapping cages.
const MARKER_OVERLAY_WIDTH := 1.0
const MARKER_OVERLAY_PICK := 12.0
const HELPER_WHITE_SELECTED := Color(1.0, 1.0, 1.0, 0.92)
const HELPER_WHITE_IDLE := Color(1.0, 1.0, 1.0, 0.28)
const LIGHT_HELPER_TYPES := ["directional", "omni", "spot", "area"]
## A camera's display frustum is legible, not the document's 500 m far plane.
## Since 0.4.2 every helper is a fixed object in the world, like the scene's
## own geometry: the camera frustum, sun ring and arrow and area arrow have a
## fixed size in metres, so zooming, the field of view and the projection
## change them exactly as they change the objects around them, and nothing
## grows relative to the scene when the view zooms out (0.4.0 kept them at a
## fixed pixel size). Their 3D direction and the camera's real FOV and aspect
## are kept. Range helpers (omni sphere, spot cone, area panel) are drawn at
## their real world size. The sizes match the 0.4.0 look at the default view.
const FRUSTUM_DEPTH_M := 0.9
## Camera helper proportions in camera-local space.
const CAMERA_LENS_DEPTH := 0.24
const CAMERA_NEAR_RATIO := 0.18
## Sun helper geometry.
const SUN_RING_M := 0.15
const SUN_RING_SEGMENTS := 32
const SUN_ARROW_M := 1.0
const AREA_ARROW_M := 0.75
const ARROW_HEAD_M := 0.14
## Omni range sphere: single billboard silhouette ring + optional ground circle.
const OMNI_RING_SEGMENTS := 48
const LOCATOR_EDGE_MARGIN := 28.0
const AABB_CORNER_NEIGHBORS := [
	[1, 2, 4], [0, 3, 5], [3, 0, 6], [2, 1, 7],
	[5, 6, 0], [4, 7, 1], [7, 4, 2], [6, 5, 3],
]

## The viewport header owns the visible camera/grid controls; the view reports
## its state so the two never disagree.
signal view_changed(label: String)
signal grid_changed(enabled: bool)
## Emitted when look-through ends from any path, including the Exit control
## that lives inside the view. The editor restores its own header from this.
signal look_through_exited
## The on-screen navigation joystick was switched from the view's own toggle.
signal joystick_toggled(enabled: bool)
signal modeling_selection_changed(mode: String, indices: Array)

const DocumentScript = preload("res://src/core/document.gd")
const CameraDofScript = preload("res://src/core/camera_dof.gd")
const EditableMeshScript = preload("res://src/core/editable_mesh.gd")
const TransformGizmo3DScript = preload("res://src/viewport/transform_gizmo_3d.gd")
const NavGizmoScript = preload("res://src/ui/components/nav_gizmo.gd")
const NavJoystickScript = preload("res://src/ui/components/nav_joystick.gd")

## On-screen navigation. Move speed is metres per second at full deflection
## (the editor view scales it with the orbit distance so it feels the same at
## any zoom); look speed is radians per second at full deflection; drag-look
## is radians per dp at a 60 degree FOV.
const JOYSTICK_PREF := "editor.joystick"
const JOYSTICK_MOVE_SPEED := 2.4
const JOYSTICK_LOOK_SPEED := 1.8
const JOYSTICK_RISE_SPEED := 1.6
const LOOK_DRAG_RAD_PER_PX := 0.0045
const LOOK_PITCH_LIMIT := 1.45
var doc: DocumentScript = null
var tool := "select"

var target := Vector3(0.0, 0.8, 0.0)
var yaw := deg_to_rad(38.0)
var pitch := deg_to_rad(18.0)
var distance := 7.4

var _viewport: SubViewport
var _surface: TextureRect
var _camera: Camera3D
var _env_node: WorldEnvironment
var _reflection_probe: ReflectionProbe
var _voxel_gi: VoxelGI
var _grid_root: Node3D
var _grid_mesh: MeshInstance3D
## The transform gizmo is one real 3D node in the stage, not a document child.
var _gizmo: Node3D
## While a capture probe renders, editing chrome must stay out of the shared
## world. _draw_gizmo() runs every frame and would otherwise re-show it.
var _gizmo_suppressed := false
## Captures can overlap: a quick still can start while a sequence frame or a
## media export is between its probe awaits. Each holder takes one level and
## the chrome returns only when the last one releases.
var _gizmo_suppression := 0
var _nav_gizmo: Control
var _top_right_hud: HBoxContainer
var _hud_right_inset := 0.0
var _nav_yaw := INF
var _nav_pitch := INF
var _nav_density := -1.0
var _fps_label: Label
var _fps_wanted := true
var _fps_last_sample_msec := 0
## The viewport header owns the visible grid and frame controls. These two
## references keep the frozen shell test (and any older call site) able to
## inspect the real buttons without a second, invisible copy in the HUD.
var _grid_button: Button = null
var _focus_button: Button = null
var _hud_root: Control
var _preset := "Persp"
var _grid_on := true
## Real-time render preview. The editor chrome disappears, the document plays
## at full quality, and only the render transport stays on screen.
var render_mode := false
var _render_grid_was_on := true
var _render_draft_was_on := true
var _render_hud_was_on := true
var _render_markers_were_hidden := true

## Look-through is the document camera's real view. The editor camera is the
## only camera that moves; the document camera node stays inactive.
var look_through := false
var _look_camera_id := ""
var _look_dof_signature: Array = []
var _dof_quality := -1
var _look_saved: Dictionary = {}
var _exit_camera_button: Button = null
var _joystick_enabled := false
var _joystick_root: Control = null
var _move_stick: Control = null
var _look_stick: Control = null
var _rise_up: Control = null
var _rise_down: Control = null
var _joystick_toggle: Button = null
## Open undo transaction while the joystick or drag-look flies a document
## camera in look-through; closed when every control is released.
var _pilot_edit_open := false
var _look_drag_index := -1
var _look_drag_mouse := false
var _joystick_was_active := false
## The editor's own FOV. Look-through copies the document camera's FOV and
## exit restores this value through the one orbit-camera path.
var _editor_fov := 46.0

var _touches: Dictionary = {}
var _mode := "idle"  # idle | orbit | gizmo | multi | pan
var _gesture_start := Vector2.ZERO
var _tap_candidate := false
var _gizmo_axis := ""
## The handle under the real pointer, if any. Touch has no hover; a mouse
## highlights the axis it is about to grab.
var _hover_axis := ""
var _gizmo_start_pos := Vector3.ZERO
var _gizmo_start_rot := Quaternion.IDENTITY
var _gizmo_start_scale := Vector3.ONE
var _gizmo_multi_start: Dictionary = {}
var _gizmo_multi_pivot := Vector3.ZERO
var _multi_select_mode := false
var modeling_mode := false
var modeling_select_mode := "object"
var modeling_selected_indices: Array[int] = []
var _modeling_drag_mesh_start: Dictionary = {}
var _modeling_drag_pivot := Vector3.ZERO
var _modeling_drag_dirty := false
var _gizmo_start_screen := Vector2.ZERO
var _gizmo_screen_dir := Vector2.RIGHT
var _gizmo_rotate_tangent := Vector2.RIGHT
var _gizmo_world_len := 1.0
var _gizmo_drag := Vector2.ZERO
var _gizmo_handles: Array = []
var _probe_refresh_pending := false
## Workbench preferences that affect direct manipulation. Defaults match the
## historical behaviour; Settings writes the real values.
var gizmo_scale := 1.0
var translate_snap := 0.25
var rotate_snap := 15.0
var scale_snap := 0.25
var _hud_text := ""
var _multi_mid := Vector2.ZERO
var _multi_dist := 1.0
var _pan_last := Vector2.ZERO
var _camera_ready := false
var _interactive := false
var _preview_scale := 1.0
var _preview_cap := 1920
var _dirty_visual := true
var _redraw_needed := true
var _gizmo_dirty := true
var _last_cam_target := Vector3(INF, INF, INF)
var _last_cam_yaw := INF
var _last_cam_pitch := INF
var _last_cam_distance := INF
var _last_cam_fov := -1.0
var _loaded_sky_path := ""
var _loaded_sky_texture: Texture2D = null
var _loaded_sky_srgb := false
var _draft_enabled := true
var _draft_active := false
var _draft_idle := 0.0
var _playback_active := false
var _draft_chip: Control
var _render_chip: Control
var _preview_headlight: DirectionalLight3D = null
var _capture_probe_depth := 0
var _reuse_probe: SubViewport = null
var _reuse_probe_cam: Camera3D = null
var _reuse_probe_grid_was_on := true
var _reuse_probe_markers_were_hidden := false
var _reuse_probe_draft_was_active := false
## Cloud motion follows the document clock through the sky's `cloud_time`
## uniform (never the TIME built-in, see studio_sky.gdshader). -1 forces the
## next sync to write the value.
var _sky_cloud_time := -1.0
const SKY_CLOUD_TIME_STEP := 1.0 / 30.0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_CLICK
	clip_contents = true
	_draft_enabled = Gfx.draft_editing if Gfx != null else true
	_build_viewport()
	_build_hud()
	resized.connect(_on_resized)
	call_deferred("_on_resized")
	set_process(true)
	if Perf != null:
		Perf.watch(self)

func _build_viewport() -> void:
	_viewport = SubViewport.new()
	_viewport.name = "PreviewViewport"
	_viewport.gui_disable_input = true
	_viewport.handle_input_locally = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_viewport.use_occlusion_culling = Gfx.uses_occlusion_culling_for(OS.get_name(), Gfx.risk_enabled) if Gfx != null else false
	# Start without MSAA: _sync_viewport_shading() applies the real mode, and a
	# raw 2x request is unsupported on Mali (see Gfx.msaa_mode_for()).
	_viewport.msaa_3d = Viewport.MSAA_DISABLED
	_viewport.size = Vector2i(1280, 800)
	_viewport.add_to_group("kinema_viewport")
	add_child(_viewport)

	_surface = TextureRect.new()
	_surface.name = "PreviewSurface"
	_surface.texture = _viewport.get_texture()
	_surface.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_surface.stretch_mode = TextureRect.STRETCH_SCALE
	_surface.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_surface.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_surface.show_behind_parent = true
	_surface.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_surface)

	var env_node := WorldEnvironment.new()
	env_node.name = "StudioEnvironment"
	var env := Environment.new()
	Gfx.default_environment(env)
	env_node.environment = env
	env_node.add_to_group("kinema_environment")
	_viewport.add_child(env_node)
	_env_node = env_node

	_camera = Camera3D.new()
	_camera.name = "EditorCamera"
	_camera.fov = 46.0
	_editor_fov = _camera.fov
	_camera.near = 0.04
	_camera.far = 400.0
	_camera.current = true
	_viewport.add_child(_camera)

	# The camera headlight is an editing aid, never part of the scene. In
	# Preview it lights everything (scene lights are culled there); in live
	# render it only lights editor-only geometry (markers, Gfx.EDITOR_LAYER),
	# so a dark scene stays dark while its markers stay readable. It never
	# reaches the sky, the fog or GI.
	_preview_headlight = DirectionalLight3D.new()
	_preview_headlight.name = "PreviewHeadlight"
	_preview_headlight.shadow_enabled = false
	_preview_headlight.light_energy = 0.85
	_preview_headlight.light_color = Color(0.97, 0.98, 1.0)
	_preview_headlight.rotation_degrees = Vector3(-24.0, 22.0, 0.0)
	_preview_headlight.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	_preview_headlight.light_volumetric_fog_energy = 0.0
	_preview_headlight.light_bake_mode = Light3D.BAKE_DISABLED
	_camera.add_child(_preview_headlight)

	_build_stage()

	# The gizmo is parented once to the stage SubViewport. It is not part of
	# the document, so selecting, deleting or reloading objects never orphans
	# it and its geometry is never serialised.
	_gizmo = TransformGizmo3DScript.new()
	_gizmo.name = "TransformGizmo3D"
	_gizmo.set_visible_gizmo(false)
	_viewport.add_child(_gizmo)

	_sync_viewport_shading()
	if not Gfx.changed.is_connected(_on_graphics_changed):
		Gfx.changed.connect(_on_graphics_changed)

func preview_lighting_active() -> bool:
	return not render_mode and _capture_probe_depth <= 0

func _sync_preview_lights(full_render: bool) -> void:
	if doc == null:
		return
	for raw_node in doc.nodes.values():
		var node := raw_node as Node3D
		if node == null or not is_instance_valid(node):
			continue
		for child in node.find_children("*", "Light3D", true, false):
			if not (child is Light3D):
				continue
			var light := child as Light3D
			if full_render:
				if light.has_meta("_prodot_preview_mask"):
					light.light_cull_mask = int(light.get_meta("_prodot_preview_mask"))
					light.remove_meta("_prodot_preview_mask")
				if light.has_meta("_prodot_preview_shadow"):
					light.shadow_enabled = bool(light.get_meta("_prodot_preview_shadow"))
					light.remove_meta("_prodot_preview_shadow")
			else:
				if not light.has_meta("_prodot_preview_mask"):
					light.set_meta("_prodot_preview_mask", light.light_cull_mask)
				if not light.has_meta("_prodot_preview_shadow"):
					light.set_meta("_prodot_preview_shadow", light.shadow_enabled)
				light.light_cull_mask = 0
				light.shadow_enabled = false
	if full_render:
		_restore_doc_light_shadows()

func _sync_viewport_shading() -> void:
	var full_render := render_mode or _capture_probe_depth > 0
	if _preview_headlight != null:
		# Captures and exports hide every marker, so the chrome light goes too.
		_preview_headlight.visible = _capture_probe_depth <= 0
		_preview_headlight.light_energy = 0.90
		_preview_headlight.light_cull_mask = Gfx.EDITOR_LAYER if full_render else 0xFFFFF
		# The editing preview is matte: no specular highlight from the
		# headlight and (below) no environment reflections, so a glossy
		# material reads as its colour and shape, not as a shiny render.
		_preview_headlight.light_specular = 0.5 if full_render else 0.0
	_sync_preview_lights(full_render)
	if _render_chip != null:
		_render_chip.visible = render_mode and not look_through and _capture_probe_depth <= 0
	if full_render:
		if _draft_active:
			_draft_active = false
			_refresh_draft_chip()
		Gfx.apply_globals()
		if doc != null and doc.has_method("refresh_light_shadows"):
			doc.refresh_light_shadows()
		if _viewport != null:
			Gfx.apply_viewport(_viewport)
		if _env_node != null and _env_node.environment != null:
			Gfx.apply_environment(_env_node.environment)
			apply_document_sky()
			apply_world_lighting(true)
		refresh_reflection_probe()
		_sync_voxel_gi()
		return
	# Lightweight Preview (Workbench): no scene shadows, no scene lights, and
	# no heavy GI / screen-space post-processing effects. The positional shadow
	# atlas keeps its Real-Time Render size: preview lights are culled and cast
	# no shadows, so the atlas is simply unused, and toggling Real-Time Render
	# or starting a capture never frees and reallocates Vulkan shadow textures
	# and framebuffers mid-session on mobile GPUs.
	# The global soft-shadow filter quality is deliberately left alone here: it
	# is a scene-shader specialization constant, so flipping it on every
	# preview/render/capture switch invalidated every 3D pipeline and forced a
	# full recompile burst on the GPU driver. Preview draws no shadows anyway
	# (scene lights are culled and the shadow atlas is released below).
	if _viewport != null:
		_viewport.msaa_3d = Viewport.MSAA_DISABLED
		_viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
		_viewport.use_taa = false
		if _viewport.positional_shadow_atlas_size <= 0 and Gfx != null:
			_viewport.positional_shadow_atlas_size = Gfx.shadow_atlas_for(int(Gfx.safe_forward_plus_profile()["shadow_quality"]))
		_viewport.use_debanding = false
		_viewport.use_occlusion_culling = Gfx.uses_occlusion_culling_for(OS.get_name(), Gfx.risk_enabled) if Gfx != null else false
		_viewport.mesh_lod_threshold = DRAFT_LOD_THRESHOLD if _draft_active else PREVIEW_LOD_THRESHOLD
	if _env_node != null and _env_node.environment != null:
		var env := _env_node.environment
		env.ssao_enabled = false
		env.ssil_enabled = false
		env.ssr_enabled = false
		env.sdfgi_enabled = false
		env.glow_enabled = false
		env.volumetric_fog_enabled = false
		env.fog_enabled = false
		apply_document_sky()
		apply_world_lighting(false)
	if _reflection_probe != null:
		_reflection_probe.visible = false
	if _voxel_gi != null:
		_voxel_gi.visible = false

func _on_graphics_changed() -> void:
	_sync_viewport_shading()
	_repaint()

## The world's light. "none" (dark, the default for new projects) is a black
## background with no ambient and no reflected light: only placed lights
## illuminate the render. A sky or HDRI is the single source of ambient and
## reflected light at Godot's standard strength (contribution and energy 1),
## so what is seen behind the scene is what lights it. Preview keeps a flat
## workbench ambient for editing whatever the world is; it is not a render.
func apply_world_lighting(full_render: bool) -> void:
	if _env_node == null or _env_node.environment == null:
		return
	var env := _env_node.environment
	var dark := world_is_dark()
	env.background_mode = Environment.BG_COLOR if dark else Environment.BG_SKY
	env.background_color = Color(0.0, 0.0, 0.0)
	# Depth fog takes the background colour (aerial perspective); in a dark
	# world its own light colour must be black too, or it would glow.
	env.fog_light_color = Color(0.0, 0.0, 0.0) if dark else Color(0.518, 0.553, 0.608)
	if not full_render:
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = Color(0.84, 0.87, 0.92)
		env.ambient_light_energy = 0.62
		# Matte workbench: no sky/radiance reflections in the preview (they
		# were the faint gloss on every material, and the radiance lookup is
		# per-pixel work the preview does not need).
		env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
		return
	if dark:
		env.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
		env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	else:
		env.ambient_light_source = Environment.AMBIENT_SOURCE_BG
		env.ambient_light_sky_contribution = 1.0
		env.ambient_light_energy = 1.0
		env.reflected_light_source = Environment.REFLECTION_SOURCE_BG

func world_is_dark() -> bool:
	return doc != null and str(doc.sky_mode) == "none"

## Re-capture the studio reflection probe. The probe box is fitted to the
## scene each time (objects plus a margin) so everything in the scene is
## inside it and reflects in everything else; editor-only geometry is outside
## its cull mask, so markers and the gizmo are never captured.
func refresh_reflection_probe() -> void:
	if _reflection_probe == null or Gfx == null:
		return
	var want := Gfx.uses_reflection_probe_for(OS.get_name(), Gfx.risk_enabled) \
		and (render_mode or _capture_probe_depth > 0)
	_reflection_probe.visible = want
	if not want:
		return
	_fit_reflection_probe()
	_reflection_probe.update_mode = ReflectionProbe.UPDATE_ONCE

func reflection_probe_box_for(bounds: AABB) -> AABB:
	var box := bounds
	if box.size.length() < 0.001:
		box = AABB(Vector3(-4.0, 0.0, -4.0), Vector3(8.0, 4.0, 8.0))
	# The stage floor (y = 0) is always inside, plus head room above.
	var low := minf(box.position.y, 0.0) - 1.0
	var high := maxf(box.end.y, 1.0) + 3.0
	var margin := 4.0
	var min_xz := Vector2(box.position.x, box.position.z) - Vector2(margin, margin)
	var max_xz := Vector2(box.end.x, box.end.z) + Vector2(margin, margin)
	var size := Vector3(max_xz.x - min_xz.x, high - low, max_xz.y - min_xz.y)
	size = size.clamp(Vector3(12.0, 8.0, 12.0), Vector3(400.0, 200.0, 400.0))
	var center := Vector3((min_xz.x + max_xz.x) * 0.5, (low + high) * 0.5, (min_xz.y + max_xz.y) * 0.5)
	return AABB(center - size * 0.5, size)

func _fit_reflection_probe() -> void:
	if _reflection_probe == null:
		return
	var bounds: AABB = doc.get_scene_bounds() if doc != null and doc.has_method("get_scene_bounds") else AABB()
	var box := reflection_probe_box_for(bounds)
	_reflection_probe.position = box.get_center()
	_reflection_probe.size = box.size
	_reflection_probe.origin_offset = reflection_probe_origin_for(bounds, box) - box.get_center()

## Where the studio probe captures from, in world space. One probe serves
## every object, so it must sit in open space: captured from the middle of
## the objects (0.4.0) it stood inside a lone object, or beside every one of
## them, and each object then reflected itself. From above the tallest
## object, sideways and upward reflections see the horizon and the sky, the
## floor still sees the objects from above, and screen-space reflections add
## the objects' real mutual reflections where they are on screen. Large sets
## (a room, a landscape) capture at eye height instead.
func reflection_probe_origin_for(bounds: AABB, box: AABB) -> Vector3:
	var origin := Vector3(0.0, 1.0, 0.0)
	if bounds.size.length() >= 0.001:
		var center := bounds.get_center()
		var top := bounds.end.y
		# High enough that the objects below fill only a narrow cone of the
		# capture (about 15 degrees for a 0.5 m wide object), which only the
		# undersides of objects look into.
		origin = Vector3(center.x, top + clampf(bounds.size.y * 0.5, 2.0, 2.8), center.z)
		if top > 5.0:
			origin.y = 1.7
	var half := box.size * 0.5 - Vector3(0.05, 0.05, 0.05)
	var c := box.get_center()
	return origin.clamp(c - half, c + half)

func voxel_subdiv_for(platform: String = OS.get_name()) -> VoxelGI.Subdiv:
	if platform == "Android" or platform == "iOS":
		return VoxelGI.SUBDIV_64
	return VoxelGI.SUBDIV_128


func _sync_voxel_gi() -> void:
	var wants_voxel := Gfx.uses_voxel_gi_for(OS.get_name(), Gfx.renderer_name(), Gfx.gi_mode, Gfx.risk_enabled, Gfx.gi_enabled)
	if not wants_voxel:
		if _voxel_gi != null:
			_voxel_gi.visible = false
		return
	if _voxel_gi == null and _viewport != null:
		_voxel_gi = VoxelGI.new()
		_voxel_gi.name = "StudioVoxelGI"
		_voxel_gi.size = Vector3(44.0, 24.0, 44.0)
		_voxel_gi.position = Vector3(0.0, 6.0, 0.0)
		_viewport.add_child(_voxel_gi)
	if _voxel_gi == null:
		return
	_voxel_gi.subdiv = voxel_subdiv_for(OS.get_name())
	_voxel_gi.visible = true
	if _voxel_gi.data != null:
		_voxel_gi.data.energy = clampf(Gfx.gi_energy, 0.0, 3.0)
		_voxel_gi.data.propagation = clampf(Gfx.gi_bounce, 0.0, 1.5)
		_voxel_gi.data.use_two_bounces = OS.get_name() != "Android" and OS.get_name() != "iOS"

func bake_voxel_gi() -> void:
	if DisplayServer.get_name() == "headless":
		return
	if not Gfx.uses_voxel_gi_for(OS.get_name(), Gfx.renderer_name(), Gfx.gi_mode, Gfx.risk_enabled, Gfx.gi_enabled):
		return
	_sync_voxel_gi()
	if _voxel_gi == null or not _voxel_gi.visible or doc == null:
		return
	_voxel_gi.bake(doc, false)
	if _voxel_gi.data != null:
		_voxel_gi.data.energy = clampf(Gfx.gi_energy, 0.0, 3.0)
		_voxel_gi.data.propagation = clampf(Gfx.gi_bounce, 0.0, 1.5)
		_voxel_gi.data.use_two_bounces = OS.get_name() != "Android" and OS.get_name() != "iOS"
	_repaint()

func _on_sky_changed() -> void:
	apply_document_sky()
	apply_world_lighting(render_mode or _capture_probe_depth > 0)
	refresh_reflection_probe()
	if Gfx.uses_voxel_gi_for(OS.get_name(), Gfx.renderer_name(), Gfx.gi_mode, Gfx.risk_enabled, Gfx.gi_enabled):
		call_deferred("bake_voxel_gi")
	_repaint()

func apply_document_sky() -> void:
	if _env_node == null or _env_node.environment == null:
		return
	var sky := _env_node.environment.sky
	if sky == null or not (sky.sky_material is ShaderMaterial):
		return
	var mat := sky.sky_material as ShaderMaterial
	if doc == null or str(doc.sky_mode) != "hdri" or str(doc.sky_hdri_path) == "" or str(doc.project_dir) == "":
		mat.set_shader_parameter("use_hdri", false)
		return
	var abs_path := str(doc.project_dir).path_join(str(doc.sky_hdri_path))
	if abs_path != _loaded_sky_path or _loaded_sky_texture == null:
		_loaded_sky_path = abs_path
		_loaded_sky_texture = null
		if FileAccess.file_exists(abs_path):
			var img := Image.load_from_file(abs_path)
			if img != null and not img.is_empty():
				img.generate_mipmaps()
				_loaded_sky_texture = ImageTexture.create_from_image(img)
				var ext := abs_path.get_extension().to_lower()
				_loaded_sky_srgb = ext != "hdr" and ext != "exr"
	if _loaded_sky_texture == null:
		mat.set_shader_parameter("use_hdri", false)
		return
	mat.set_shader_parameter("use_hdri", true)
	mat.set_shader_parameter("hdri_texture", _loaded_sky_texture)
	mat.set_shader_parameter("hdri_is_srgb", _loaded_sky_srgb)
	mat.set_shader_parameter("hdri_exposure", clampf(float(doc.sky_hdri_exposure), 0.05, 8.0))
	mat.set_shader_parameter("hdri_rotation", deg_to_rad(float(doc.sky_hdri_rotation)))

## Drive the cloud layer from the document clock. Writing a sky uniform marks
## the radiance map dirty, so the value is only written when clouds are on and
## the clock has moved by at least one step (or `force` for an exact capture).
func _sync_sky_clock(force: bool = false) -> void:
	if _env_node == null or _env_node.environment == null:
		return
	var sky := _env_node.environment.sky
	if sky == null or not (sky.sky_material is ShaderMaterial):
		return
	if Gfx == null or not Gfx.clouds_enabled:
		return
	var t := 0.0
	if doc != null:
		t = float(doc.sequence_time()) if doc.has_method("sequence_time") else float(doc.current_time)
	if not force and _sky_cloud_time >= 0.0 and absf(t - _sky_cloud_time) < SKY_CLOUD_TIME_STEP:
		return
	if is_equal_approx(t, _sky_cloud_time):
		return
	_sky_cloud_time = t
	(sky.sky_material as ShaderMaterial).set_shader_parameter("cloud_time", t)

func _build_stage() -> void:
	_grid_root = Node3D.new()
	_grid_root.name = "StudioStage"
	_viewport.add_child(_grid_root)

	# One studio reflection probe, standard Godot settings for an open scene:
	# no box projection (that is for rooms), the world's ambient, captured
	# once per change. It is always created and shown only in live render and
	# captures, so turning the option on later needs no rebuild.
	_reflection_probe = ReflectionProbe.new()
	_reflection_probe.name = "StudioReflectionProbe"
	_reflection_probe.box_projection = false
	_reflection_probe.interior = false
	_reflection_probe.ambient_mode = ReflectionProbe.AMBIENT_ENVIRONMENT
	_reflection_probe.update_mode = ReflectionProbe.UPDATE_ONCE
	_reflection_probe.cull_mask = Gfx.SCENE_LAYERS if Gfx != null else 0xFFFFF
	# Shadows in the capture keep shadowed sides dark in reflections; phones
	# skip them to keep the six-face capture cheap.
	_reflection_probe.enable_shadows = OS.get_name() != "Android" and OS.get_name() != "iOS"
	_reflection_probe.intensity = 1.0
	_reflection_probe.visible = false
	_viewport.add_child(_reflection_probe)

	_sync_voxel_gi()

	# A single large floor with a procedural, distance-faded grid. Drawing the
	# grid as a line mesh produced heavy moire and temporal smearing in
	# Forward+, and it z-fought the floor at grazing angles.
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	var plane := PlaneMesh.new()
	plane.size = Vector2(400.0, 400.0)
	ground.mesh = plane
	ground.position.y = -0.012
	var ground_mat := ShaderMaterial.new()
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform vec4 base_color : source_color = vec4(0.026, 0.026, 0.028, 1.0);
uniform vec4 minor_color : source_color = vec4(0.068, 0.068, 0.072, 1.0);
uniform vec4 major_color : source_color = vec4(0.125, 0.125, 0.130, 1.0);
uniform vec4 axis_x_color : source_color = vec4(0.190, 0.190, 0.190, 1.0);
uniform vec4 axis_z_color : source_color = vec4(0.155, 0.155, 0.155, 1.0);
uniform float cell_size = 0.5;
uniform float major_every = 4.0;
uniform float grid_strength : hint_range(0.0, 1.0) = 1.0;
uniform float fade_start = 7.0;
uniform float fade_end = 26.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

float grid_mask(vec2 coord) {
	vec2 grid = abs(fract(coord - 0.5) - 0.5) / max(fwidth(coord), vec2(0.00001));
	return 1.0 - min(min(grid.x, grid.y), 1.0);
}

void fragment() {
	float dist = length(world_pos.xz - CAMERA_POSITION_WORLD.xz);
	float fade = (1.0 - smoothstep(fade_start, fade_end, dist)) * grid_strength;
	float minor = grid_mask(world_pos.xz / cell_size);
	float major = grid_mask(world_pos.xz / (cell_size * major_every));
	float axis_x = 1.0 - smoothstep(0.0, fwidth(world_pos.z) * 1.6, abs(world_pos.z));
	float axis_z = 1.0 - smoothstep(0.0, fwidth(world_pos.x) * 1.6, abs(world_pos.x));

	vec3 color = base_color.rgb;
	color = mix(color, minor_color.rgb, minor * 0.55 * fade);
	color = mix(color, major_color.rgb, major * 0.80 * fade);
	color = mix(color, axis_x_color.rgb, axis_x * 0.60 * fade);
	color = mix(color, axis_z_color.rgb, axis_z * 0.60 * fade);
	color *= mix(0.52, 1.0, 1.0 - smoothstep(5.0, 24.0, dist));

	ALBEDO = color;
	ROUGHNESS = 0.72;
	SPECULAR = 0.42;
	METALLIC = 0.0;
}
"""
	ground_mat.shader = shader
	ground.material_override = ground_mat
	ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_grid_root.add_child(ground)
	_grid_mesh = ground

func _set_grid_strength(value: float) -> void:
	if _grid_mesh == null:
		return
	var material := _grid_mesh.material_override as ShaderMaterial
	if material != null:
		material.set_shader_parameter("grid_strength", clampf(value, 0.0, 1.0))

func _build_hud() -> void:
	_hud_root = Control.new()
	_hud_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_hud_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hud_root)

	var top_left := HBoxContainer.new()
	top_left.add_theme_constant_override("separation", 6)
	top_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_left.set_anchors_preset(Control.PRESET_TOP_LEFT)
	top_left.offset_left = 12
	top_left.offset_top = 10
	top_left.grow_vertical = Control.GROW_DIRECTION_END
	_hud_root.add_child(top_left)

	# Camera, grid and frame moved to the viewport header, which occupies
	# layout space instead of floating over the image. The HUD keeps only the
	# transient draft tag and the passive FPS readout; render and the detailed
	# performance overlay live in the toolbar and the project menu.
	# A quiet draft tag explains the softer image during gestures; it never
	# appears on the idle viewport or in a render.
	var draft_panel := PanelContainer.new()
	var draft_style := Kit.flat_style(HUD_BG, Kit.R_FLOAT, Color(0, 0, 0, 0), 0)
	draft_style.content_margin_left = 8
	draft_style.content_margin_right = 8
	draft_style.content_margin_top = 4
	draft_style.content_margin_bottom = 4
	draft_panel.add_theme_stylebox_override("panel", draft_style)
	draft_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	draft_panel.visible = false
	_draft_chip = draft_panel
	_draft_chip.add_child(Kit.mono_label("DRAFT", 11, Kit.TEXT_DIM))
	top_left.add_child(_draft_chip)

	var render_panel := PanelContainer.new()
	var render_style := Kit.flat_style(HUD_BG, Kit.R_FLOAT, Kit.FOCUS_DARK, 1)
	render_style.content_margin_left = 8
	render_style.content_margin_right = 8
	render_style.content_margin_top = 4
	render_style.content_margin_bottom = 4
	render_panel.add_theme_stylebox_override("panel", render_style)
	render_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	render_panel.visible = false
	_render_chip = render_panel
	_render_chip.add_child(Kit.mono_label("RENDER", 11, Kit.FOCUS_BRIGHT))
	top_left.add_child(_render_chip)

	var top_right := HBoxContainer.new()
	top_right.add_theme_constant_override("separation", 0)
	top_right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_right.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	top_right.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	top_right.grow_vertical = Control.GROW_DIRECTION_END
	_hud_root.add_child(top_right)
	_top_right_hud = top_right

	# FPS is passive instrumentation: 11 sp mono, no background, no hit target.
	# It never opens the overlay; that stays in the project menu.
	_fps_label = Label.new()
	_fps_label.name = "FpsLabel"
	_fps_label.text = "—"
	_fps_label.focus_mode = Control.FOCUS_NONE
	_fps_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fps_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_fps_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_fps_label.add_theme_font_override("font", Kit.font_mono)
	_fps_label.add_theme_font_size_override("font_size", 11)
	_fps_label.add_theme_color_override("font_color", Kit.TEXT_MUTED)
	top_right.add_child(_fps_label)

	# Orientation control: a compact 92 dp floating surface in the stage's
	# top-right corner, keeping the bottom corners open for full-bleed 3D.
	_nav_gizmo = NavGizmoScript.new()
	_nav_gizmo.name = "NavGizmo"
	_nav_gizmo.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_hud_root.add_child(_nav_gizmo)
	_apply_hud_insets()
	_nav_gizmo.view_requested.connect(_on_nav_view_requested)
	_build_look_through_control()
	_build_joystick_controls()


func nav_gizmo() -> Control:
	return _nav_gizmo


func set_hud_right_inset(inset: float) -> void:
	var next := maxf(0.0, inset)
	if absf(next - _hud_right_inset) <= 0.5:
		return
	_hud_right_inset = next
	_apply_hud_insets()


func _apply_hud_insets() -> void:
	var nav_size: float = NavGizmoScript.GIZMO_SIZE
	if _nav_gizmo != null:
		_nav_gizmo.offset_left = -(nav_size + 10.0 + _hud_right_inset)
		_nav_gizmo.offset_right = -(10.0 + _hud_right_inset)
		_nav_gizmo.offset_top = 8.0
		_nav_gizmo.offset_bottom = 8.0 + nav_size
	if _top_right_hud != null:
		_top_right_hud.offset_right = -(10.0 + nav_size + 8.0 + _hud_right_inset)
		_top_right_hud.offset_top = 10.0
	_layout_joysticks()

## The Exit control is not part of the HUD: look-through hides the HUD, and
## this button must outlive it. It is a direct child of the view, pinned to the
## stage's top-left with the 12 dp inset.
func _build_look_through_control() -> void:
	_exit_camera_button = Button.new()
	_exit_camera_button.name = "ExitCamera"
	_exit_camera_button.text = "Exit camera"
	_exit_camera_button.focus_mode = Control.FOCUS_NONE
	_exit_camera_button.custom_minimum_size = Vector2(96.0, 44.0)
	_exit_camera_button.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_exit_camera_button.offset_left = 12.0
	_exit_camera_button.offset_top = 12.0
	_exit_camera_button.offset_right = 108.0
	_exit_camera_button.offset_bottom = 56.0
	_exit_camera_button.add_theme_font_size_override("font_size", 12)
	_exit_camera_button.visible = false
	_exit_camera_button.z_index = 24
	_override_hud_button(_exit_camera_button)
	_exit_camera_button.pressed.connect(exit_look_through)
	add_child(_exit_camera_button)
	# Keep the HUD as the last (top) viewport layer for the smoke contract.
	# Look-through hides the HUD, so the Exit control is the only chrome left
	# and still receives its tap.
	if _hud_root != null:
		move_child(_exit_camera_button, _hud_root.get_index())

func _override_hud_button(button: Button) -> void:
	# HUD controls read as floating surfaces, not framed cards. State is
	# carried by fill and glyph luminance; only the field frames in the
	# inspector and the region hairlines keep an outline. A floating control
	# gets the 4 px radius so it reads as detached from the stage.
	button.add_theme_stylebox_override("normal", Kit.flat_style(HUD_BG, Kit.R_FLOAT, Color(0, 0, 0, 0), 0))
	button.add_theme_stylebox_override("hover", Kit.flat_style(Kit.SURFACE_HOVER, Kit.R_FLOAT, Color(0, 0, 0, 0), 0))
	button.add_theme_stylebox_override("pressed", Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_FLOAT, Color(0, 0, 0, 0), 0))
	button.add_theme_stylebox_override("hover_pressed", Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_FLOAT, Color(0, 0, 0, 0), 0))
	button.add_theme_color_override("font_color", Kit.TEXT_MUTED)
	button.add_theme_color_override("font_pressed_color", Kit.FOCUS_BRIGHT)
	button.add_theme_color_override("icon_pressed_color", Kit.FOCUS_BRIGHT)
	button.add_theme_color_override("icon_hover_pressed_color", Kit.FOCUS_BRIGHT)

func set_document(document: Node3D) -> void:
	if doc == document:
		return
	if look_through:
		look_through = false
		_look_camera_id = ""
		_look_saved.clear()
		if _exit_camera_button != null:
			_exit_camera_button.visible = false
	doc = document
	# Editing shows the document's real 3D marker bodies. A still capture and
	# render mode hide them, and both restore this editing value on exit.
	doc.markers_hidden = false
	_viewport.add_child(doc)
	doc.scene_changed.connect(_on_scene_changed)
	doc.selection_changed.connect(_on_selection_changed)
	if doc.has_signal("multi_selection_changed"):
		doc.multi_selection_changed.connect(_on_multi_selection_changed)
	if doc.has_signal("part_selection_changed") \
			and not doc.part_selection_changed.is_connected(_on_part_selection_changed):
		doc.part_selection_changed.connect(_on_part_selection_changed)
	doc.transform_changed.connect(_on_transform_changed)
	doc.keyframes_changed.connect(_on_keyframes_changed)
	doc.object_changed.connect(_on_object_changed)
	doc.playback_changed.connect(_on_playback_changed)
	if doc.has_signal("sky_changed") and not doc.sky_changed.is_connected(_on_sky_changed):
		doc.sky_changed.connect(_on_sky_changed)
	apply_document_sky()
	_sync_viewport_shading()
	_frame_all(false)
	call_deferred("_reframe_after_layout")
	queue_redraw()

## Called by the shell once the viewport header exists. The view does not
## parent these controls; it only keeps the header and the view in step.
func bind_header_controls(grid_button: Button, frame_button: Button) -> void:
	_grid_button = grid_button
	_focus_button = frame_button
	if _grid_button != null:
		_grid_button.set_pressed_no_signal(_grid_on)

func set_tool(new_tool: String) -> void:
	tool = new_tool
	_hover_axis = ""
	_draw_gizmo()
	queue_redraw()


func set_gizmo_scale(value: float) -> void:
	gizmo_scale = clampf(value, 0.5, 2.0)
	_draw_gizmo()
	queue_redraw()


func set_snap_values(translate: float, rotate: float, scale: float) -> void:
	translate_snap = clampf(translate, 0.001, 100.0)
	rotate_snap = clampf(rotate, 0.1, 180.0)
	scale_snap = clampf(scale, 0.001, 10.0)

## Toggle between lightweight Preview (no scene lights, shadows, or heavy
## effects) and interactive Real-Time Render (full lighting and Gfx while
## keeping all tools, orbit, selection, and gizmos usable).
func set_render_mode(enabled: bool) -> void:
	if render_mode == enabled:
		return
	if enabled and look_through:
		exit_look_through()
	render_mode = enabled
	_sync_render_session()
	set_draft_quality(Gfx.draft_editing if Gfx != null else true)
	_sync_viewport_shading()
	_apply_viewport_size()
	if enabled and Gfx != null:
		print(Gfx.describe_profile("live render", _viewport))
		if doc != null:
			print(doc.describe_lights())
	if enabled and live_refresh_policy() == "settle":
		_start_pipeline_settle()
	# While the isolation test owns the GPU the editor viewport stays disabled.
	if _viewport != null and not external_pause:
		if enabled and ((doc != null and doc.is_playing) or live_refresh_policy() == "continuous"):
			_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		elif not _interactive and not _playback_active:
			_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_sync_fps_visibility()
	_draw_gizmo()
	_repaint()
	queue_redraw()

## Persist which GPU work is running so a launch after a GPU fault knows the
## previous one died mid-render (see Gfx.resolve_render_session_boot()).
func _sync_render_session() -> void:
	if Gfx == null:
		return
	if _capture_probe_depth > 0:
		Gfx.set_render_session("export")
	elif render_mode:
		Gfx.set_render_session("live render")
	else:
		Gfx.set_render_session("")

func _notification(what: int) -> void:
	# A backgrounded app can be killed by Android for memory without any GPU
	# fault; only a session that is running in the foreground counts.
	if (what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_EXIT_TREE) and Gfx != null:
		Gfx.set_render_session("")
	elif what == NOTIFICATION_APPLICATION_RESUMED:
		_sync_render_session()

func _on_resized() -> void:
	_apply_viewport_size()
	_draw_gizmo()
	_repaint()

## Device pixels per UI unit. The window is in physical pixels while the
## canvas is in dp, so this ratio is the display density the stage, the nav
## gizmo and every capture must respect.
func _device_pixel_scale() -> float:
	var win := get_window()
	var visible := get_viewport().get_visible_rect().size
	if win != null and visible.x > 1.0 and visible.y > 1.0:
		return clampf(minf(float(win.size.x) / visible.x, float(win.size.y) / visible.y), 1.0, 4.0)
	return 1.0


func _apply_viewport_size() -> void:
	if _viewport == null:
		return
	# Render the preview at device resolution instead of at UI units. Phones
	# scale the canvas by their display density, so the raw control size would
	# produce a soft, upscaled 3D image. The adaptive quality scale and the cap
	# trade sharpness for frame time; both are reported in the performance HUD.
	var pixel_scale := _device_pixel_scale()
	var quality_scale := 1.0 if render_mode else _preview_scale
	var target := Vector2(size.x, size.y) * pixel_scale * quality_scale
	var cap := float(_preview_cap)
	if render_mode and (OS.get_name() == "Android" or OS.get_name() == "iOS") and Gfx != null and not Gfx.risk_enabled:
		cap = minf(cap, 1280.0)
	if _draft_active:
		target *= DRAFT_SCALE
		cap = minf(cap, float(DRAFT_CAP))
	var longest := maxf(target.x, target.y)
	if longest > cap:
		target *= cap / longest
	var w := maxi(2, int(round(target.x)))
	var h := maxi(2, int(round(target.y)))
	if _viewport.size != Vector2i(w, h):
		_viewport.size = Vector2i(w, h)
		if _capture_probe_depth <= 0 and not external_pause and _viewport.render_target_update_mode != SubViewport.UPDATE_ALWAYS:
			_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE

func _process(delta: float) -> void:
	_sync_sky_clock()
	_watch_pipeline_compiles(delta)
	if _draft_enabled:
		if _interactive or _playback_active:
			_draft_idle = 0.0
			_begin_draft()
		else:
			_draft_idle += delta
			if _draft_active and _draft_idle >= DRAFT_IDLE_DELAY:
				_end_draft()
	if _camera == null:
		return
	_step_joystick(delta)
	if look_through:
		# The editor camera is a copy of the document camera. Orbit state must
		# never overwrite it, and no editing chrome is rebuilt here; playback
		# still drives its own updates through playback_changed.
		_follow_look_camera()
		if _redraw_needed:
			_redraw_needed = false
			queue_redraw()
		return
	var camera_moved := (
		not target.is_equal_approx(_last_cam_target)
		or not is_equal_approx(yaw, _last_cam_yaw)
		or not is_equal_approx(pitch, _last_cam_pitch)
		or not is_equal_approx(distance, _last_cam_distance)
		or not is_equal_approx(_editor_fov, _last_cam_fov)
	)
	if camera_moved:
		_last_cam_target = target
		_last_cam_yaw = yaw
		_last_cam_pitch = pitch
		_last_cam_distance = distance
		_last_cam_fov = _editor_fov
		_apply_orbit_camera()
		_sync_nav()
		_gizmo_dirty = true
		_redraw_needed = true
	if doc == null:
		if _gizmo_dirty:
			_gizmo_dirty = false
			_draw_gizmo()
		return
	if camera_moved or _gizmo_dirty or _playback_active or _interactive:
		doc.update_marker_scales(_camera, size.y)
		_draw_gizmo()
		_gizmo_dirty = false
		_dirty_visual = true
	if _redraw_needed:
		_redraw_needed = false
		queue_redraw()

## The only path that derives the editing camera from the orbit target, yaw,
## pitch and distance. `_process()` and look-through exit both call it so exit
## is immediate and the test can assert the exact saved transform.
func _apply_orbit_camera() -> void:
	if _camera == null or look_through:
		return
	var offset := Vector3(
		cos(pitch) * sin(yaw),
		sin(pitch),
		cos(pitch) * cos(yaw)
	) * distance
	_camera.global_position = target + offset
	_camera.look_at(target, Vector3.UP)
	if not is_equal_approx(_camera.fov, _editor_fov):
		_camera.fov = _editor_fov

# -------------------------------------------------------------------------
# Document events and view helpers
# -------------------------------------------------------------------------

func _on_scene_changed() -> void:
	_sync_viewport_shading()
	_gizmo_dirty = true
	_redraw_needed = true
	_draw_gizmo()
	queue_redraw()

func _on_selection_changed(_id: String) -> void:
	_hover_axis = ""
	_gizmo_dirty = true
	_redraw_needed = true
	_draw_gizmo()
	queue_redraw()


## Selecting a part row keeps the import root selected, so the selection signal
## may not fire. Reposition the gizmo from the part signal itself.
func _on_part_selection_changed(_object_id: String, _part_path: String) -> void:
	_hover_axis = ""
	_gizmo_dirty = true
	_redraw_needed = true
	_draw_gizmo()
	queue_redraw()

func _on_object_changed(_id: String) -> void:
	_sync_preview_lights(render_mode or _capture_probe_depth > 0)
	if render_mode:
		refresh_reflection_probe()
	_gizmo_dirty = true
	_repaint()

func _on_transform_changed(_id: String) -> void:
	_gizmo_dirty = true
	_note_edit_burst()
	if render_mode:
		if _interactive:
			_probe_refresh_pending = true
		else:
			refresh_reflection_probe()
	_repaint()

func _on_keyframes_changed(_id: String) -> void:
	_note_edit_burst()
	_repaint()

func _on_playback_changed(_time: float, _playing: bool) -> void:
	_playback_active = _playing
	if _playing:
		_begin_draft()
	else:
		_draft_idle = 0.0
	if _viewport != null:
		_viewport.render_target_update_mode = (
			SubViewport.UPDATE_ALWAYS if (_playing or _interactive) else SubViewport.UPDATE_ONCE
		)
	_repaint()

## Inspector edits and keying can change the scene many times per second while
## a field is dragged. Keep the draft pass alive for the burst, then restore.
func _note_edit_burst() -> void:
	_draft_idle = 0.0
	if _draft_enabled and not render_mode:
		_begin_draft()

## Forward+ draws a material with a generic "ubershader" while its specialized
## pipeline compiles in the background. An on-demand frame (paused live render,
## every exported frame) is rendered once, so it could keep the ubershader
## result for good; on Mali GPUs that result lost the directional light until a
## touch forced more frames. The engine patch 0005 makes draws wait for the
## specialized pipeline; this settle loop is the app-side safety net: after
## live render starts, or whenever new pipelines are requested, keep
## re-rendering until no compilation has been requested for a while.
const PIPELINE_SETTLE_SECONDS := 1.5
const PIPELINE_SETTLE_MAX_SECONDS := 8.0
const PIPELINE_WARM_QUIET_FRAMES := 4
const PIPELINE_WARM_MAX_FRAMES := 90
var _pipeline_seen := -1
var _pipeline_quiet := 0.0
var _pipeline_settle_age := 0.0
var _pipeline_settling := false
## True while the "continuous" isolation refresh policy holds the live render
## viewport at UPDATE_ALWAYS (see _apply_refresh_policy()).
var _iso_forced_always := false
## True while the Forward+ isolation test scene owns the GPU; the editor's
## viewport stays disabled so only the test scene renders.
var external_pause := false
var _reuse_probe_warmed := false


static func pipeline_compilations_total() -> int:
	var total := 0
	for info in [
		RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS,
		RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH,
		RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE,
		RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW,
		RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION,
	]:
		total += int(RenderingServer.get_rendering_info(info))
	return total


func _start_pipeline_settle() -> void:
	_pipeline_settling = true
	_pipeline_quiet = 0.0
	_pipeline_settle_age = 0.0


## Live render refresh policy from the Forward+ isolation switches:
## "settle" re-renders until pipeline compilations are quiet (default),
## "once" draws a single frame per change, "continuous" renders every frame.
func live_refresh_policy() -> String:
	if Gfx == null:
		return "settle"
	var policy := str(Gfx.get("iso_refresh"))
	return policy if policy in ["settle", "once", "continuous"] else "settle"


func _apply_refresh_policy() -> void:
	var want := render_mode and live_refresh_policy() == "continuous"
	if want:
		if _viewport.render_target_update_mode != SubViewport.UPDATE_ALWAYS:
			_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		_iso_forced_always = true
	elif _iso_forced_always:
		_iso_forced_always = false
		if not (_interactive or _playback_active or (doc != null and doc.is_playing)):
			_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


func set_external_pause(paused: bool) -> void:
	if external_pause == paused:
		return
	external_pause = paused
	if _viewport == null:
		return
	if paused:
		_pipeline_settling = false
		_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	else:
		_iso_forced_always = false
		_restore_main_viewport_after_capture()
		_dirty_visual = true
		_redraw_needed = true


func _watch_pipeline_compiles(delta: float) -> void:
	if _viewport == null or _capture_probe_depth > 0 or external_pause:
		return
	_apply_refresh_policy()
	var total := pipeline_compilations_total()
	if total != _pipeline_seen:
		_pipeline_seen = total
		if render_mode and live_refresh_policy() == "settle":
			_start_pipeline_settle()
	elif _pipeline_settling:
		_pipeline_quiet += delta
	if not _pipeline_settling:
		return
	_pipeline_settle_age += delta
	if not render_mode or live_refresh_policy() != "settle" or _pipeline_quiet >= PIPELINE_SETTLE_SECONDS or _pipeline_settle_age >= PIPELINE_SETTLE_MAX_SECONDS:
		_pipeline_settling = false
		return
	if _viewport.render_target_update_mode != SubViewport.UPDATE_ALWAYS:
		_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


## Render a capture probe until pipeline requests stop, so the frame that is
## kept is drawn with specialized pipelines (see _watch_pipeline_compiles).
func _warm_capture_pipelines(probe: SubViewport) -> void:
	var last := pipeline_compilations_total()
	var quiet := 0
	for _i in PIPELINE_WARM_MAX_FRAMES:
		if probe == null or not is_instance_valid(probe):
			return
		probe.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		var total := pipeline_compilations_total()
		if total == last:
			quiet += 1
			if quiet >= PIPELINE_WARM_QUIET_FRAMES:
				return
		else:
			last = total
			quiet = 0


## Ask for exactly one rendered frame. On-demand previews keep the GPU idle
## while nothing moves; gestures switch to continuous rendering instead.
func request_preview_update() -> void:
	if _viewport == null:
		return
	_dirty_visual = true
	if _capture_probe_depth <= 0 and not external_pause and _viewport.render_target_update_mode != SubViewport.UPDATE_ALWAYS:
		_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_redraw_needed = true

func set_interactive(active: bool) -> void:
	if _viewport == null:
		return
	_interactive = active
	if _capture_probe_depth <= 0:
		if active:
			_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		elif _viewport.render_target_update_mode == SubViewport.UPDATE_ALWAYS:
			_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	_dirty_visual = true
	_redraw_needed = true

## Gestures render continuously from the first accepted event until the last
## finger or button is released; a tap that only changes the selection renders
## a single frame.
func _preview_busy_check() -> void:
	var busy := _mode == "gizmo" or _mode == "orbit" or _mode == "multi" or _mode == "pan" \
		or _look_drag_index != -1 or _look_drag_mouse or joystick_active()
	if busy != _interactive:
		set_interactive(busy)

func is_interactive() -> bool:
	return _interactive

func render_chip() -> Control:
	return _render_chip


func fps_label() -> Label:
	return _fps_label


## Called from Perf.sample_updated. The label is a real monitor readout, not a
## decoration: a missing sample shows a dash, and samples inside the 4 Hz window
## are ignored unless the editor's own timer forces the update.
func set_fps_value(fps: float, frame_ms: float, force := false) -> void:
	if _fps_label == null:
		return
	var now := Time.get_ticks_msec()
	var interval_msec := int(round(FPS_SAMPLE_INTERVAL * 1000.0))
	if not force and now - _fps_last_sample_msec < interval_msec:
		return
	_fps_last_sample_msec = now
	if fps > 0.0:
		_fps_label.text = "%d" % int(round(fps))
		if fps >= 55.0:
			_fps_label.add_theme_color_override("font_color", Kit.TEXT)
		elif fps >= 30.0:
			_fps_label.add_theme_color_override("font_color", Kit.TEXT_MUTED)
		else:
			_fps_label.add_theme_color_override("font_color", Kit.DANGER)
	else:
		_fps_label.text = "—"
		_fps_label.add_theme_color_override("font_color", Kit.TEXT_DIM)


## The one visibility switch. Render mode and look-through override the
## preference while they own the frame, then restore it on exit.
func set_fps_visible(on: bool) -> void:
	_fps_wanted = on
	_sync_fps_visibility()


func _sync_fps_visibility() -> void:
	if _fps_label != null:
		_fps_label.visible = _fps_wanted and not look_through

func set_hud_visible(on: bool) -> void:
	if _hud_root != null:
		_hud_root.visible = on

func preview_size() -> Vector2i:
	if _viewport == null:
		return Vector2i.ZERO
	return Vector2i(_viewport.size)

func is_draft_active() -> bool:
	return _draft_active

## Draft mode is the edit-time quality pass: no MSAA, no screen-space
## lighting, no glow, a lower internal resolution and cheap shadow filtering.
## It is only active while the camera, gizmo, playback or an inspector edit is
## moving; the idle scene and every render capture use the full settings.
func set_draft_quality(enabled: bool) -> void:
	_draft_enabled = enabled
	if not enabled:
		_end_draft()
	elif _interactive or _playback_active:
		_begin_draft()

func _begin_draft() -> void:
	if render_mode or _capture_probe_depth > 0 or not _draft_enabled or _draft_active or _viewport == null:
		return
	_draft_active = true
	_apply_draft_state()
	_apply_viewport_size()
	_refresh_draft_chip()
	_repaint()

func _end_draft() -> void:
	if not _draft_active:
		return
	_draft_active = false
	_sync_viewport_shading()
	_apply_viewport_size()
	_refresh_draft_chip()
	_repaint()

func _apply_draft_state() -> void:
	if _viewport != null:
		_viewport.msaa_3d = Viewport.MSAA_DISABLED
		_viewport.scaling_3d_scale = minf(Gfx.scale_3d, 0.75)
		_viewport.mesh_lod_threshold = DRAFT_LOD_THRESHOLD
	if _env_node != null and _env_node.environment != null:
		var env := _env_node.environment
		env.ssao_enabled = false
		env.ssil_enabled = false
		env.ssr_enabled = false
		env.glow_enabled = false
		env.volumetric_fog_enabled = false
	# Draft only runs in Preview, which draws no shadows, so the global soft
	# shadow quality (a scene-shader specialization constant) is left alone to
	# avoid a pipeline recompile burst at the start of every gesture.

func _refresh_draft_chip() -> void:
	if _draft_chip != null:
		_draft_chip.visible = _draft_active

func set_preview_scale(value: float) -> void:
	_preview_scale = clampf(value, 0.25, 1.0)
	_apply_viewport_size()

func set_preview_cap(value: int) -> void:
	_preview_cap = clampi(value, 480, 7680)
	_apply_viewport_size()

func _repaint() -> void:
	_dirty_visual = true
	_gizmo_dirty = true
	_redraw_needed = true
	_draw_gizmo()
	if _capture_probe_depth <= 0 and not external_pause and _viewport != null and _viewport.render_target_update_mode != SubViewport.UPDATE_ALWAYS:
		_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE

## The navigation gizmo's only output is a canonical view request. Keeping the
## route here means the header menu and the stage gizmo share one camera path.
func _on_nav_view_requested(label: String) -> void:
	set_view_preset(label)

## Applies one of the four canonical camera presets. The viewport header
## owns the menu; this method is the single entry point so a future camera
## selector can call the same path.
func set_view_preset(label: String) -> void:
	match label:
		"Front":
			_apply_preset("Front", 0.0, 0.0)
		"Right":
			_apply_preset("Right", PI * 0.5, 0.0)
		"Top":
			_apply_preset("Top", 0.0, 1.45)
		_:
			_apply_preset("Persp", deg_to_rad(38.0), deg_to_rad(18.0))

func _apply_preset(label: String, new_yaw: float, new_pitch: float) -> void:
	_preset = label
	yaw = new_yaw
	pitch = new_pitch
	_set_view_label(label)
	queue_redraw()

func _set_view_label(label: String) -> void:
	view_changed.emit(label)

## The navigation gizmo only re-renders when the orbit actually changes; an
## idle frame leaves its SubViewport untouched.
func _sync_nav() -> void:
	if _nav_gizmo == null:
		return
	var density := _device_pixel_scale()
	if not is_equal_approx(density, _nav_density):
		_nav_density = density
		_nav_gizmo.set_pixel_density(density)
	if is_equal_approx(_nav_yaw, yaw) and is_equal_approx(_nav_pitch, pitch):
		return
	_nav_yaw = yaw
	_nav_pitch = pitch
	_nav_gizmo.set_orientation(yaw, pitch)

func _on_grid_toggled(enabled: bool) -> void:
	_grid_on = enabled
	grid_changed.emit(enabled)
	_set_grid_strength(1.0 if enabled else 0.0)
	_repaint()


## Frames the whole scene. The shell's Frame all action and the empty-state
## button both route here.
func frame_all() -> void:
	_frame_all(true)


func toggle_grid() -> void:
	# The header button is the visible control; this entry point keeps the
	# stage, the header and any shortcut in step through one signal.
	_on_grid_toggled(not _grid_on)

func grid_enabled() -> bool:
	return _grid_on


## The header toggle is the source of intent; writing the requested state
## instead of flipping the current one keeps a queued duplicate toggle honest.
func set_grid_enabled(enabled: bool) -> void:
	if _grid_on == enabled:
		return
	_on_grid_toggled(enabled)

func view_preset() -> String:
	return _preset

func focus_selection() -> void:
	if doc == null:
		return
	var id: String = doc.selected_id
	if id == "":
		_frame_all(true)
		return
	var aabb: AABB = doc.get_object_aabb(id)
	if aabb.size.length() < 0.001:
		var node: Node3D = doc.nodes.get(id)
		if node == null:
			return
		_tween_view(node.global_position + Vector3.UP * 0.2, 3.2)
		return
	var center := aabb.get_center()
	_tween_view(center, _fit_distance(aabb.size.length()))

func _reframe_after_layout() -> void:
	await get_tree().process_frame
	if is_inside_tree() and doc != null:
		_frame_all(false)

func _fit_distance(span: float) -> float:
	# The vertical FOV is fixed, so a portrait viewport needs a longer camera
	# distance to keep the same object inside the narrower horizontal field.
	var aspect := clampf(size.x / maxf(1.0, size.y), 0.4, 2.4)
	var dist := maxf(3.2, span * 1.4)
	if aspect < 1.0:
		dist /= aspect
	return clampf(dist, 2.2, 80.0)

func _frame_all(animate: bool) -> void:
	if doc == null:
		return
	var bounds: AABB = doc.get_scene_bounds()
	var center := Vector3(0.0, 0.8, 0.0)
	var dist := _fit_distance(5.3)
	if bounds.size.length() > 0.001:
		center = bounds.get_center()
		dist = _fit_distance(bounds.size.length())
	if animate:
		_tween_view(center, dist)
	else:
		target = center
		distance = dist

func _tween_view(new_target: Vector3, new_distance: float) -> void:
	if not is_inside_tree():
		target = new_target
		distance = new_distance
		return
	var tween := create_tween()
	tween.set_parallel(true)
	tween.set_trans(Tween.TRANS_CUBIC)
	tween.set_ease(Tween.EASE_OUT)
	tween.tween_property(self, "target", new_target, 0.24)
	tween.tween_property(self, "distance", new_distance, 0.24)

# -------------------------------------------------------------------------
# Input
# -------------------------------------------------------------------------

func _gui_input(event: InputEvent) -> void:
	if look_through:
		# Look-through is a camera view: orbit, pan, gizmo and tap selection
		# are all editing gestures and are ignored. The Exit control is a
		# child button and receives its own press before this handler. With
		# the navigation joystick on, a one-finger drag looks around instead
		# (it turns the document camera in place).
		if _joystick_enabled:
			_handle_look_drag(event)
		return
	if Kit.is_emulated_mouse(event):
		return
	if event is InputEventScreenTouch:
		_handle_touch(event as InputEventScreenTouch)
	elif event is InputEventScreenDrag:
		_handle_screen_drag(event as InputEventScreenDrag)
	elif event is InputEventMouseButton:
		_handle_mouse_button(event as InputEventMouseButton)
	elif event is InputEventMouseMotion:
		_handle_mouse_motion(event as InputEventMouseMotion)

func _handle_touch(event: InputEventScreenTouch) -> void:
	if event.pressed:
		_touches[event.index] = event.position
		if _touches.size() == 1:
			_gesture_start = event.position
			_tap_candidate = true
			var hit := _hit_gizmo(event.position)
			if hit != "":
				_start_gizmo(hit, event.position)
			else:
				_mode = "orbit"
		elif _touches.size() == 2 and _mode != "gizmo":
			_mode = "multi"
			_tap_candidate = false
			_update_multi_anchor()
		accept_event()
		_preview_busy_check()
	else:
		_touches.erase(event.index)
		if _mode == "gizmo":
			_finish_gizmo()
		elif _mode == "orbit" and _tap_candidate:
			if event.position.distance_to(_gesture_start) < 9.0:
				_pick(event.position)
		if _touches.size() == 1:
			_mode = "orbit"
			_tap_candidate = false
		elif _touches.is_empty():
			_mode = "idle"
			_tap_candidate = false
		accept_event()
		_preview_busy_check()

func _handle_screen_drag(event: InputEventScreenDrag) -> void:
	if not _touches.has(event.index):
		return
	_touches[event.index] = event.position
	if event.position.distance_to(_gesture_start) > 9.0:
		_tap_candidate = false
	if _mode == "gizmo":
		_apply_gizmo_drag(event.relative)
	elif _mode == "orbit":
		_orbit(event.relative)
	elif _mode == "multi" and _touches.size() >= 2:
		_update_multi_gesture()
	accept_event()
	_preview_busy_check()

func _handle_mouse_button(event: InputEventMouseButton) -> void:
	if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
		distance = clampf(distance * 0.9, 0.9, 80.0)
		accept_event()
		_preview_busy_check()
		return
	if event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
		distance = clampf(distance * 1.1, 0.9, 80.0)
		accept_event()
		_preview_busy_check()
		return
	if event.button_index != MOUSE_BUTTON_LEFT and event.button_index != MOUSE_BUTTON_RIGHT and event.button_index != MOUSE_BUTTON_MIDDLE:
		return
	if event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_gesture_start = event.position
			_tap_candidate = true
			var hit := _hit_gizmo(event.position)
			if hit != "":
				_start_gizmo(hit, event.position)
			else:
				_mode = "orbit"
		else:
			_mode = "pan"
			_pan_last = event.position
		accept_event()
		_preview_busy_check()
	else:
		if _mode == "gizmo":
			_finish_gizmo()
		elif _mode == "orbit" and _tap_candidate:
			_pick(event.position)
		_mode = "idle"
		_tap_candidate = false
		accept_event()
		_preview_busy_check()

func _handle_mouse_motion(event: InputEventMouseMotion) -> void:
	if _mode == "idle":
		_update_hover(event.position)
		return
	if _mode == "gizmo":
		_apply_gizmo_drag(event.relative)
	elif _mode == "orbit":
		_orbit(event.relative)
	else:
		return
	accept_event()
	_preview_busy_check()

## Highlight the handle the pointer is over. Touch never produces this path,
## so a drag never depends on a hover state.
func _update_hover(point: Vector2) -> void:
	var next := ""
	if not look_through and tool != "select" and doc != null and doc.selected_id != "":
		next = _hit_gizmo(point)
	if next == _hover_axis:
		return
	_hover_axis = next
	_draw_gizmo()

func _orbit(relative: Vector2) -> void:
	if relative.length() < 0.01:
		return
	if absf(relative.x) + absf(relative.y) > 2.0:
		_tap_candidate = false
	yaw -= relative.x * 0.0062
	pitch = clampf(pitch + relative.y * 0.0062, -1.35, 1.45)
	_preset = "Free"
	_set_view_label("Free")
	queue_redraw()

func _update_multi_anchor() -> void:
	var ids := _touches.keys()
	ids.sort()
	if ids.size() < 2:
		return
	var a: Vector2 = _touches[ids[0]]
	var b: Vector2 = _touches[ids[1]]
	_multi_mid = (a + b) * 0.5
	_multi_dist = maxf(1.0, a.distance_to(b))

func _update_multi_gesture() -> void:
	var ids := _touches.keys()
	ids.sort()
	if ids.size() < 2:
		return
	var a: Vector2 = _touches[ids[0]]
	var b: Vector2 = _touches[ids[1]]
	var mid := (a + b) * 0.5
	var dist := maxf(1.0, a.distance_to(b))
	var pan := mid - _multi_mid
	var scale := _multi_dist / dist
	var basis := _camera.global_transform.basis
	target += -basis.x * pan.x * distance * 0.0016 + basis.y * pan.y * distance * 0.0016
	distance = clampf(distance * scale, 0.9, 80.0)
	_multi_mid = mid
	_multi_dist = dist
	_preset = "Free"
	_set_view_label("Free")
	queue_redraw()

# -------------------------------------------------------------------------
# Picking and gizmo
# -------------------------------------------------------------------------

## The explicit 26 px marker-origin target, shared by normal picking and the
## overlay helper path. A visible origin wins over a projected helper line from
## another object crossing the same point.
func _marker_origin_hit(point: Vector2) -> String:
	if doc == null or _camera == null:
		return ""
	var best := ""
	var best_depth := INF
	for obj in doc.objects:
		var kind := str(obj.get("kind", ""))
		if kind != "camera" and kind != "light" and kind != "empty" \
				and kind != "particle" and kind != "force_field" and kind != "group":
			continue
		var id := str(obj.get("id", ""))
		if id == "" or not bool(obj.get("visible", true)):
			continue
		var node: Node3D = doc.nodes.get(id)
		if node == null or not node.visible:
			continue
		# update_marker_scales() hides a locator that is too close to the editor
		# camera; a hidden marker must not keep a live 26 px pick target.
		var marker := node.get_node_or_null("Marker") as Node3D
		if marker != null and not marker.visible:
			continue
		if _camera.is_position_behind(node.global_position):
			continue
		var screen := _to_ui(_camera.unproject_position(node.global_position))
		if screen.distance_to(point) >= 26.0:
			continue
		var depth := _camera.global_position.distance_to(node.global_position)
		if depth < best_depth:
			best_depth = depth
			best = id
	# The origin target beats a helper line crossing it, but not a mesh that is
	# actually nearer to the camera at the same screen point.
	if best != "" and _nearest_mesh_depth(point) < best_depth:
		return ""
	return best

## Nearest visible mesh whose projected AABB contains `point`. This mirrors the
## mesh branch of `_pick()` so an origin target cannot punch through geometry
## that is in front of it.
func _nearest_mesh_depth(point: Vector2) -> float:
	if doc == null or _camera == null:
		return INF
	var best := INF
	for obj in doc.objects:
		var kind := str(obj.get("kind", "mesh"))
		if kind == "camera" or kind == "light" or kind == "empty" \
				or kind == "group" or kind == "particle" or kind == "force_field":
			continue
		var id := str(obj.get("id", ""))
		if id == "" or not bool(obj.get("visible", true)):
			continue
		var node: Node3D = doc.nodes.get(id)
		if node == null or not node.visible:
			continue
		var aabb: AABB = doc.get_object_aabb(id)
		if aabb.size.length() <= 0.002:
			continue
		var rect := _project_aabb_rect(aabb)
		if rect.has_area() and rect.grow(5.0).has_point(point):
			best = minf(best, _camera.global_position.distance_to(aabb.get_center()))
	return best

func set_multi_select_mode(enabled: bool) -> void:
	_multi_select_mode = enabled
	queue_redraw()


func multi_select_mode() -> bool:
	return _multi_select_mode


func set_modeling_mode(enabled: bool) -> void:
	modeling_mode = enabled
	if not enabled:
		modeling_select_mode = "object"
		modeling_selected_indices.clear()
	_draw_gizmo()
	queue_redraw()


func set_modeling_select_mode(mode: String) -> void:
	if mode in EditableMeshScript.SELECT_MODES:
		modeling_select_mode = mode
		modeling_selected_indices.clear()
		modeling_selection_changed.emit(modeling_select_mode, modeling_selected_indices.duplicate())
		_draw_gizmo()
		queue_redraw()


func set_modeling_selection(indices: Array) -> void:
	modeling_selected_indices.clear()
	for raw in indices:
		var idx := int(raw)
		if idx >= 0 and not modeling_selected_indices.has(idx):
			modeling_selected_indices.append(idx)
	modeling_selection_changed.emit(modeling_select_mode, modeling_selected_indices.duplicate())
	_draw_gizmo()
	queue_redraw()


func _on_multi_selection_changed(_ids: PackedStringArray) -> void:
	_gizmo_dirty = true
	_draw_gizmo()
	_repaint()


func _pick(point: Vector2) -> void:
	if doc == null or look_through:
		return
	if modeling_mode and modeling_select_mode != "object":
		var sel_obj := doc.get_selected_object()
		if str(sel_obj.get("kind", "")) == "editable_mesh":
			if _pick_modeling_element(point, sel_obj):
				return
	var toggle_pick := _multi_select_mode or Input.is_key_pressed(KEY_SHIFT) or Input.is_key_pressed(KEY_CTRL)
	# A marker origin is a direct editing target. It beats a helper line that
	# merely crosses it, such as another light's range sphere passing through
	# this light's origin.
	var direct := _marker_origin_hit(point)
	if direct != "":
		doc.set_selection(direct, false, toggle_pick)
		return
	var best_id := ""
	var best_depth := INF
	for obj in doc.objects:
		var id := str(obj.get("id", ""))
		if id == "" or not bool(obj.get("visible", true)):
			continue
		var node: Node3D = doc.nodes.get(id)
		if node == null or not node.visible:
			continue
		var kind := str(obj.get("kind", "mesh"))
		var hit := false
		var depth := INF
		var aabb: AABB = doc.get_object_aabb(id)
		if aabb.size.length() > 0.002:
			var rect := _project_aabb_rect(aabb)
			if rect.has_area() and rect.grow(5.0).has_point(point):
				hit = true
				depth = _camera.global_position.distance_to(aabb.get_center())
		if kind == "camera" or kind == "light" or kind == "empty" or kind == "particle" \
				or kind == "force_field" or kind == "group":
			# The projected frustum/arrow/footprint and the fixed 26 px origin
			# target share one hit test with the drawing helpers, so the two
			# can never drift apart.
			var overlay_distance := _marker_overlay_distance(id, point)
			if overlay_distance <= MARKER_OVERLAY_PICK:
				hit = true
				depth = minf(depth, _camera.global_position.distance_to(node.global_position))
		if hit and depth < best_depth:
			best_depth = depth
			best_id = id
	if toggle_pick and best_id == "":
		return
	doc.set_selection(best_id, false, toggle_pick)


func _pick_modeling_element(point: Vector2, obj: Dictionary) -> bool:
	var id := str(obj.get("id", ""))
	var node: Node3D = doc.nodes.get(id) as Node3D
	if node == null or _camera == null:
		return false
	var data := EditableMeshScript.normalize(obj.get("editable_mesh", {}))
	var verts: Array = data["vertices"]
	var xf := node.global_transform
	var best_idx := -1
	var best_dist := 24.0
	if modeling_select_mode == "vertex":
		for i in range(verts.size()):
			var wp := xf * (verts[i] as Vector3)
			if _camera.is_position_behind(wp):
				continue
			var sp := _to_ui(_camera.unproject_position(wp))
			var d := sp.distance_to(point)
			if d < best_dist:
				best_dist = d
				best_idx = i
	elif modeling_select_mode == "edge":
		var edge_list := EditableMeshScript.edges(data)
		for i in range(edge_list.size()):
			var e: Array = edge_list[i]
			var wp := xf * (((verts[int(e[0])] as Vector3) + (verts[int(e[1])] as Vector3)) * 0.5)
			if _camera.is_position_behind(wp):
				continue
			var sp := _to_ui(_camera.unproject_position(wp))
			var d := sp.distance_to(point)
			if d < best_dist:
				best_dist = d
				best_idx = i
	elif modeling_select_mode == "face":
		var faces: Array = data["faces"]
		for i in range(faces.size()):
			var wp := xf * EditableMeshScript.face_center(data, i)
			if _camera.is_position_behind(wp):
				continue
			var sp := _to_ui(_camera.unproject_position(wp))
			var d := sp.distance_to(point)
			if d < best_dist:
				best_dist = d
				best_idx = i
	if best_idx < 0:
		return false
	var toggle := _multi_select_mode or Input.is_key_pressed(KEY_SHIFT)
	if toggle:
		if modeling_selected_indices.has(best_idx):
			modeling_selected_indices.erase(best_idx)
		else:
			modeling_selected_indices.append(best_idx)
	else:
		modeling_selected_indices = [best_idx]
	modeling_selection_changed.emit(modeling_select_mode, modeling_selected_indices.duplicate())
	_draw_gizmo()
	queue_redraw()
	return true

## Overlay-only picking used by tests and any future hit-test consumer. It
## returns the closest visible camera/light/empty whose projected frustum,
## arrow, footprint or 26 px origin target contains `point`.
func pick_marker_overlay(point: Vector2) -> String:
	if doc == null or _camera == null or render_mode or look_through:
		return ""
	var direct := _marker_origin_hit(point)
	if direct != "":
		return direct
	var best_id := ""
	var best_depth := INF
	for obj in doc.objects:
		var kind := str(obj.get("kind", ""))
		if kind != "camera" and kind != "light" and kind != "empty" \
				and kind != "particle" and kind != "force_field" and kind != "group":
			continue
		var id := str(obj.get("id", ""))
		if id == "" or not bool(obj.get("visible", true)):
			continue
		var node: Node3D = doc.nodes.get(id)
		if node == null or not node.visible:
			continue
		var hit := _marker_overlay_distance(id, point) <= MARKER_OVERLAY_PICK
		if not hit:
			continue
		var depth := _camera.global_position.distance_to(node.global_position)
		if depth < best_depth:
			best_depth = depth
			best_id = id
	return best_id

func _project_aabb_rect(aabb: AABB) -> Rect2:
	var corners := _aabb_corners(aabb)
	var rect := Rect2()
	var first := true
	for c in corners:
		if _camera.is_position_behind(c):
			continue
		var p := _to_ui(_camera.unproject_position(c))
		if first:
			rect = Rect2(p, Vector2.ZERO)
			first = false
		else:
			rect = rect.expand(p)
	return rect

func _aabb_corners(aabb: AABB) -> Array:
	var p := aabb.position
	var s := aabb.size
	return [
		p + Vector3(0, 0, 0), p + Vector3(s.x, 0, 0), p + Vector3(0, s.y, 0), p + Vector3(s.x, s.y, 0),
		p + Vector3(0, 0, s.z), p + Vector3(s.x, 0, s.z), p + Vector3(0, s.y, s.z), p + Vector3(s.x, s.y, s.z),
	]

func _to_ui(viewport_pos: Vector2) -> Vector2:
	if _viewport == null or _viewport.size.x <= 0 or _viewport.size.y <= 0:
		return viewport_pos
	var ratio := Vector2(float(size.x) / float(_viewport.size.x), float(size.y) / float(_viewport.size.y))
	return viewport_pos * ratio

## Hit radius in UI units: always at least the 44 dp floor (22 px per side)
## and scaled with the visual arm, so a large gizmo is not a small target.
func gizmo_hit_radius() -> float:
	if _gizmo_handles.is_empty():
		return 22.0
	var origin := Vector2.INF
	for handle in _gizmo_handles:
		if str(handle.get("axis", "")) == "free":
			origin = handle.get("pos", Vector2.INF)
	if origin == Vector2.INF:
		return 22.0
	var reach := 0.0
	for handle in _gizmo_handles:
		if str(handle.get("axis", "")) != "free":
			reach = maxf(reach, origin.distance_to(handle.get("pos", Vector2.ZERO)))
	# Ring samples sit at 0.74 of the arm, so divide them back to the arm.
	if tool == "rotate":
		reach /= 0.74
	return maxf(26.0, reach * 0.34)


func _hit_gizmo(point: Vector2) -> String:
	if look_through or tool == "select" or doc == null or doc.selected_id == "":
		return ""
	# Rebuild the projected handles from the current camera before testing, so
	# a tap after an orbit or a selection change never uses stale points.
	_draw_gizmo()
	var radius := gizmo_hit_radius()
	var best := ""
	var best_distance := radius
	var origin_pt := Vector2.INF
	for handle in _gizmo_handles:
		var ax := str(handle.get("axis", ""))
		var hpos: Vector2 = handle["pos"]
		if ax == "free":
			origin_pt = hpos
		var distance := point.distance_to(hpos)
		if distance <= best_distance:
			best_distance = distance
			best = ax
	# For move/scale, also test along the visible arrow/cube shaft segments so
	# touching the middle of an axis arm grabs it reliably instead of orbiting.
	if best == "" and tool != "rotate" and origin_pt != Vector2.INF:
		var shaft_radius := minf(radius * 0.65, 22.0)
		var best_shaft := shaft_radius
		for handle in _gizmo_handles:
			var ax := str(handle.get("axis", ""))
			if ax == "free":
				continue
			var tip_pt: Vector2 = handle["pos"]
			var seg_start := origin_pt.lerp(tip_pt, 0.22)
			var closest := Geometry2D.get_closest_point_to_segment(point, seg_start, tip_pt)
			var d := point.distance_to(closest)
			if d <= best_shaft:
				best_shaft = d
				best = ax
	return best

func _selected_import_part() -> Node3D:
	if doc == null or doc.selected_part_path == "":
		return null
	return doc.get_import_part_node(doc.selected_part_object_id, doc.selected_part_path)


## The selected part only when it is an empty transform node. Other part rows
## remain selection-only and must never route a drag into the import root.
func _transformable_import_part() -> Node3D:
	var part := _selected_import_part()
	if part == null:
		return null
	if doc.has_method("is_import_part_transformable") \
			and not doc.is_import_part_transformable(doc.selected_part_object_id, doc.selected_part_path):
		return null
	return part


func _gizmo_target_origin() -> Vector3:
	if doc == null:
		return Vector3.ZERO
	if modeling_mode and modeling_select_mode != "object" and not modeling_selected_indices.is_empty():
		var obj := doc.get_selected_object()
		var node: Node3D = doc.get_selected_node()
		if str(obj.get("kind", "")) == "editable_mesh" and node != null:
			var data := EditableMeshScript.normalize(obj.get("editable_mesh", {}))
			return node.global_transform * EditableMeshScript.selection_centroid(data, modeling_select_mode, modeling_selected_indices)
	if doc.selected_part_path != "":
		var part := _selected_import_part()
		if part != null:
			return part.global_position
	if doc.selected_ids.size() > 1:
		var sum := Vector3.ZERO
		var count := 0
		for sid in doc.selected_ids:
			var n: Node3D = doc.nodes.get(sid) as Node3D
			if n != null and n.visible:
				sum += n.global_position
				count += 1
		if count > 0:
			return sum / float(count)
	var single: Node3D = doc.get_selected_node()
	return single.global_position if single != null else Vector3.ZERO


func _start_gizmo(axis: String, screen_pos: Vector2) -> void:
	if doc == null or doc.selected_id == "":
		return
	var part := _transformable_import_part()
	if doc.selected_part_path != "" and part == null:
		return
	if doc.is_playing:
		doc.pause()
	_mode = "gizmo"
	_gizmo_axis = axis
	_gizmo_start_screen = screen_pos
	_gizmo_drag = Vector2.ZERO
	_gizmo_multi_start.clear()
	_modeling_drag_mesh_start = {}
	_modeling_drag_dirty = false
	var origin := _gizmo_target_origin()
	if modeling_mode and modeling_select_mode != "object" and not modeling_selected_indices.is_empty():
		var obj := doc.get_selected_object()
		if str(obj.get("kind", "")) == "editable_mesh":
			_modeling_drag_mesh_start = EditableMeshScript.normalize(obj.get("editable_mesh", {}))
			_modeling_drag_pivot = origin
			_gizmo_start_pos = origin
	elif part != null:
		_gizmo_start_pos = part.position
		_gizmo_start_rot = part.quaternion
		_gizmo_start_scale = part.scale
	elif doc.selected_ids.size() > 1:
		_gizmo_multi_pivot = origin
		_gizmo_start_pos = origin
		for sid in doc.selected_ids:
			var n: Node3D = doc.nodes.get(sid) as Node3D
			if n != null:
				_gizmo_multi_start[sid] = {
					"global_pos": n.global_position,
					"global_basis": n.global_basis.orthonormalized(),
					"scale": n.scale,
				}
	else:
		_gizmo_start_pos = doc.get_selected_node().position
		_gizmo_start_rot = doc.get_selected_node().quaternion
		_gizmo_start_scale = doc.get_selected_node().scale
	_gizmo_screen_dir = Vector2.RIGHT
	_gizmo_rotate_tangent = Vector2.RIGHT
	if _gizmo_axis != "free" and not _camera.is_position_behind(origin):
		var p0 := _to_ui(_camera.unproject_position(origin))
		# The direction is the projected axis tip, not a fixed screen vector,
		# so the drag follows the real foreshortened arm.
		var end_world := origin + _axis_vector(_gizmo_axis) * maxf(0.35, distance * 0.1)
		if _gizmo != null and _gizmo.visible:
			end_world = _gizmo.axis_tip_world(_gizmo_axis)
		if not _camera.is_position_behind(end_world):
			var p1 := _to_ui(_camera.unproject_position(end_world))
			if p0.distance_to(p1) > 0.5:
				_gizmo_screen_dir = (p1 - p0).normalized()
		var radial := screen_pos - p0
		if radial.length() > 6.0:
			_gizmo_rotate_tangent = Vector2(-radial.y, radial.x).normalized()
		else:
			_gizmo_rotate_tangent = Vector2(-_gizmo_screen_dir.y, _gizmo_screen_dir.x)
	if _modeling_drag_mesh_start.is_empty():
		var label: String = {"move": "Move", "rotate": "Rotate", "scale": "Scale"}.get(tool, "Transform")
		doc.begin_edit(label)
	_hud_text = ""
	queue_redraw()

func _apply_gizmo_drag(relative: Vector2) -> void:
	if doc == null or doc.selected_id == "":
		return
	_gizmo_drag += relative
	var axis_vec := _axis_vector(_gizmo_axis)
	var direction := _gizmo_screen_dir
	if axis_vec == Vector3.ZERO:
		direction = Vector2(1, 0)
	var is_modeling_elem := not _modeling_drag_mesh_start.is_empty()
	var is_multi := not _gizmo_multi_start.is_empty()
	var part := _transformable_import_part()
	if tool == "move":
		var delta: Vector3
		if _gizmo_axis == "free":
			var basis := _camera.global_transform.basis
			var units := distance * 0.0018
			delta = basis.x * _gizmo_drag.x * units - basis.y * _gizmo_drag.y * units
		else:
			var units := 1.0 / maxf(12.0, _pixel_length_for_axis(axis_vec))
			delta = axis_vec * _gizmo_drag.dot(direction) * units
		if is_modeling_elem:
			var node: Node3D = doc.get_selected_node()
			var local_delta := (node.global_transform.basis.inverse() * delta) if node != null else delta
			if doc.snap:
				local_delta = Vector3(snappedf(local_delta.x, translate_snap), snappedf(local_delta.y, translate_snap), snappedf(local_delta.z, translate_snap))
			var next_mesh := EditableMeshScript.translate_selection(_modeling_drag_mesh_start, modeling_select_mode, modeling_selected_indices, local_delta)
			_preview_modeling_mesh(next_mesh)
			_hud_text = "MESH MOVE  %.3f, %.3f, %.3f" % [local_delta.x, local_delta.y, local_delta.z]
		elif part != null:
			# The delta is a world move; the empty stores a parent-local
			# transform, so undo the parent basis before adding it.
			var local_delta := delta
			var parent := part.get_parent() as Node3D
			if parent != null:
				local_delta = parent.global_transform.basis.inverse() * delta
			var next_part_pos := _gizmo_start_pos + local_delta
			# Snap the committed value like a scene object, not the raw delta.
			if doc.snap:
				next_part_pos = Vector3(
					snappedf(next_part_pos.x, translate_snap),
					snappedf(next_part_pos.y, translate_snap),
					snappedf(next_part_pos.z, translate_snap)
				)
			doc.set_import_part_transform(doc.selected_part_object_id, doc.selected_part_path,
				next_part_pos, _gizmo_start_rot, _gizmo_start_scale)
			_hud_text = "MOVE  %s  %.3f, %.3f, %.3f" % [_gizmo_axis.to_upper(), next_part_pos.x, next_part_pos.y, next_part_pos.z]
		elif is_multi:
			if doc.snap:
				delta = Vector3(snappedf(delta.x, translate_snap), snappedf(delta.y, translate_snap), snappedf(delta.z, translate_snap))
			for sid in _gizmo_multi_start.keys():
				var st: Dictionary = _gizmo_multi_start[sid]
				var n: Node3D = doc.nodes.get(sid) as Node3D
				if n != null:
					n.global_position = (st["global_pos"] as Vector3) + delta
					doc.set_object_transform(sid, n.position, n.quaternion, n.scale)
			_hud_text = "MOVE (%d)  %.3f, %.3f, %.3f" % [_gizmo_multi_start.size(), delta.x, delta.y, delta.z]
		else:
			var next := _gizmo_start_pos + delta
			if doc.snap:
				next = Vector3(
					snappedf(next.x, translate_snap),
					snappedf(next.y, translate_snap),
					snappedf(next.z, translate_snap)
				)
			doc.set_object_transform(doc.selected_id, next, _gizmo_start_rot, _gizmo_start_scale)
			_hud_text = "MOVE  %s  %.3f, %.3f, %.3f" % [_gizmo_axis.to_upper(), next.x, next.y, next.z]
	elif tool == "rotate":
		var angle := 0.0
		if _gizmo_axis == "free":
			angle = _gizmo_drag.x * 0.009
			axis_vec = Vector3.UP
		else:
			angle = _gizmo_drag.dot(_gizmo_rotate_tangent) * 0.009
			if doc.snap:
				angle = snappedf(angle, deg_to_rad(rotate_snap))
		if is_modeling_elem:
			var next_mesh := EditableMeshScript.rotate_selection(_modeling_drag_mesh_start, modeling_select_mode, modeling_selected_indices, Quaternion(axis_vec, angle))
			_preview_modeling_mesh(next_mesh)
			_hud_text = "MESH ROTATE  %s  %.1f°" % [_gizmo_axis.to_upper(), angle * 180.0 / PI]
		elif part != null:
			# Convert the world rotation axis into the empty's parent space so
			# the part turns around the axis the visible ring advertises.
			var local_axis := axis_vec
			var parent := part.get_parent() as Node3D
			if parent != null:
				var parent_basis := parent.global_transform.basis.orthonormalized()
				var mapped := parent_basis.inverse() * axis_vec
				if mapped.length_squared() > 0.000001:
					local_axis = mapped.normalized()
			var next_part_rot := Quaternion(local_axis, angle) * _gizmo_start_rot
			doc.set_import_part_transform(doc.selected_part_object_id, doc.selected_part_path,
				_gizmo_start_pos, next_part_rot, _gizmo_start_scale)
			_hud_text = "ROTATE  %s  %.1f°" % [_gizmo_axis.to_upper(), angle * 180.0 / PI]
		elif is_multi:
			var q := Quaternion(axis_vec, angle)
			for sid in _gizmo_multi_start.keys():
				var st: Dictionary = _gizmo_multi_start[sid]
				var n: Node3D = doc.nodes.get(sid) as Node3D
				if n != null:
					n.global_position = _gizmo_multi_pivot + (q * ((st["global_pos"] as Vector3) - _gizmo_multi_pivot))
					n.global_basis = (Basis(q) * (st["global_basis"] as Basis)).orthonormalized()
					doc.set_object_transform(sid, n.position, n.quaternion, st["scale"])
			_hud_text = "ROTATE (%d)  %s  %.1f°" % [_gizmo_multi_start.size(), _gizmo_axis.to_upper(), angle * 180.0 / PI]
		else:
			var next_rot := Quaternion(axis_vec, angle) * _gizmo_start_rot
			doc.set_object_transform(doc.selected_id, _gizmo_start_pos, next_rot, _gizmo_start_scale)
			_hud_text = "ROTATE  %s  %.1f°" % [_gizmo_axis.to_upper(), angle * 180.0 / PI]
	else:
		var factor := 1.0
		if _gizmo_axis == "free":
			factor = maxf(0.01, 1.0 + _gizmo_drag.x * 0.007)
		else:
			factor = maxf(0.01, 1.0 + _gizmo_drag.dot(direction) * 0.007)
		if doc.snap:
			factor = maxf(0.01, snappedf(factor, scale_snap))
		var fvec := Vector3.ONE * factor
		if _gizmo_axis == "x":
			fvec = Vector3(factor, 1.0, 1.0)
		elif _gizmo_axis == "y":
			fvec = Vector3(1.0, factor, 1.0)
		elif _gizmo_axis == "z":
			fvec = Vector3(1.0, 1.0, factor)
		if is_modeling_elem:
			var next_mesh := EditableMeshScript.scale_selection(_modeling_drag_mesh_start, modeling_select_mode, modeling_selected_indices, fvec)
			_preview_modeling_mesh(next_mesh)
			_hud_text = "MESH SCALE  %s  ×%.2f" % [_gizmo_axis.to_upper(), factor]
		elif part != null:
			var next_part_scale := _gizmo_start_scale * fvec
			doc.set_import_part_transform(doc.selected_part_object_id, doc.selected_part_path,
				_gizmo_start_pos, _gizmo_start_rot, next_part_scale)
			_hud_text = "SCALE  %s  ×%.2f" % [_gizmo_axis.to_upper(), factor]
		elif is_multi:
			for sid in _gizmo_multi_start.keys():
				var st: Dictionary = _gizmo_multi_start[sid]
				var n: Node3D = doc.nodes.get(sid) as Node3D
				if n != null:
					var raw_s := (st["scale"] as Vector3) * fvec
					var safe_ms := Vector3(maxf(0.005, raw_s.x), maxf(0.005, raw_s.y), maxf(0.005, raw_s.z))
					var rel := (st["global_pos"] as Vector3) - _gizmo_multi_pivot
					n.global_position = _gizmo_multi_pivot + Vector3(rel.x * fvec.x, rel.y * fvec.y, rel.z * fvec.z)
					doc.set_object_transform(sid, n.position, n.quaternion, safe_ms)
			_hud_text = "SCALE (%d)  %s  ×%.2f" % [_gizmo_multi_start.size(), _gizmo_axis.to_upper(), factor]
		else:
			var raw_scale := _gizmo_start_scale * fvec
			var next_scale := Vector3(maxf(0.005, raw_scale.x), maxf(0.005, raw_scale.y), maxf(0.005, raw_scale.z))
			doc.set_object_transform(doc.selected_id, _gizmo_start_pos, _gizmo_start_rot, next_scale)
			_hud_text = "SCALE  %s  ×%.2f" % [_gizmo_axis.to_upper(), factor]
	queue_redraw()


func _preview_modeling_mesh(mesh_data: Dictionary) -> void:
	_modeling_drag_dirty = true
	var obj := doc.get_selected_object()
	var node: Node3D = doc.get_selected_node()
	if obj.is_empty() or node == null:
		return
	obj["editable_mesh"] = mesh_data
	var mi := node.get_node_or_null("Mesh") as MeshInstance3D
	if mi != null:
		mi.mesh = EditableMeshScript.to_array_mesh(mesh_data)


func _finish_gizmo() -> void:
	if doc != null:
		if not _modeling_drag_mesh_start.is_empty():
			if _modeling_drag_dirty:
				var obj := doc.get_selected_object()
				var final_mesh: Dictionary = obj.get("editable_mesh", {})
				obj["editable_mesh"] = _modeling_drag_mesh_start
				doc.set_editable_mesh_data(doc.selected_id, final_mesh, "Edit mesh")
			_modeling_drag_mesh_start = {}
			_modeling_drag_dirty = false
		else:
			doc.end_edit()
	_gizmo_multi_start.clear()
	_mode = "idle"
	_gizmo_axis = ""
	_hud_text = ""
	if _probe_refresh_pending and render_mode:
		_probe_refresh_pending = false
		refresh_reflection_probe()
	queue_redraw()

func _axis_vector(axis: String) -> Vector3:
	match axis:
		"x": return Vector3.RIGHT
		"y": return Vector3.UP
		"z": return Vector3.BACK
	return Vector3.ZERO

func _pixel_length_for_axis(axis: Vector3) -> float:
	var origin := _gizmo_target_origin()
	if _camera.is_position_behind(origin) or _camera.is_position_behind(origin + axis):
		return 1.0
	var a := _to_ui(_camera.unproject_position(origin))
	var b := _to_ui(_camera.unproject_position(origin + axis))
	return maxf(0.08, a.distance_to(b))

# -------------------------------------------------------------------------
# Drawing
# -------------------------------------------------------------------------

func _draw() -> void:
	if _camera == null or doc == null:
		return
	if not helpers_visible():
		# Render mode is the clean frame. Look-through is the document camera's
		# view; helpers, locators, selection, gizmo, compass and transient HUD
		# text are all editing chrome and must not leak into it.
		return
	_draw_object_markers()
	_draw_object_overlays()
	_draw_selection()
	_draw_modeling_overlay()
	_draw_gizmo()
	_draw_hud()

## Editing uses the document's solid 3D marker bodies. This overlay keeps only
## the name tag for an object the editor camera cannot see: off-screen or
## behind the camera. Drawing and the test share `flat_locator_needed()` so an
## on-screen body never gets a flat icon drawn over it.
func flat_locator_needed(id: String) -> bool:
	if doc == null or _camera == null:
		return false
	var node: Node3D = doc.nodes.get(id)
	if node == null or not node.visible:
		return false
	if _camera.is_position_behind(node.global_position):
		return true
	if not _camera.is_position_behind(node.global_position):
		var p := _to_ui(_camera.unproject_position(node.global_position))
		if p.x < -24.0 or p.y < -24.0 or p.x > size.x + 24.0 or p.y > size.y + 24.0:
			return true
	return false

func _draw_object_markers() -> void:
	if doc == null or _camera == null:
		return
	for obj in doc.objects:
		var kind := str(obj.get("kind", ""))
		if kind != "camera" and kind != "light" and kind != "empty" \
				and kind != "particle" and kind != "force_field" and kind != "group":
			continue
		var id := str(obj.get("id", ""))
		if not flat_locator_needed(id):
			continue
		var node: Node3D = doc.nodes.get(id)
		if node == null:
			continue
		var p := _locator_screen_point(node)
		var icon_name := "camera"
		if kind == "light":
			icon_name = "circle-dot" if str(obj.get("light_type", "")) == "omni" else "sun"
		elif kind == "empty":
			icon_name = "circle-dot-dashed"
		elif kind == "particle":
			icon_name = "sparkles"
		elif kind == "force_field":
			icon_name = "gauge"
		elif kind == "group":
			icon_name = "folder"
		var selected := id == doc.selected_id
		var box := Rect2(p - Vector2(11, 11), Vector2(22, 22))
		var texture := Kit.icon_texture(icon_name)
		draw_texture_rect(texture, box, false, HELPER_WHITE_SELECTED if selected else Color(1.0, 1.0, 1.0, 0.55))
		# The name tag is the locator's whole job now. It reads at the screen
		# edge without pretending to be the object's body.
		var label := str(obj.get("name", ""))
		if label != "":
			var font := Kit.font_mono
			var text_size := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 10)
			var tag := Rect2(p + Vector2(15, -9), text_size + Vector2(8, 16))
			draw_string(font, tag.position + Vector2(4, text_size.y + 1), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, HELPER_WHITE_SELECTED if selected else Color(1.0, 1.0, 1.0, 0.55))
		if selected:
			draw_arc(p, 14.0, 0.0, TAU, 28, HELPER_WHITE_SELECTED, 1.0, true)

## Pin a name tag to the screen edge when the object is behind the editor
## camera. In front, clamp the projected origin so an off-screen object still
## gets a reachable tag.
func _locator_screen_point(node: Node3D) -> Vector2:
	if _camera == null:
		return Vector2.ZERO
	var half := size * 0.5
	if not _camera.is_position_behind(node.global_position):
		var p := _to_ui(_camera.unproject_position(node.global_position))
		return Vector2(
			clampf(p.x, LOCATOR_EDGE_MARGIN, maxf(LOCATOR_EDGE_MARGIN, size.x - LOCATOR_EDGE_MARGIN)),
			clampf(p.y, LOCATOR_EDGE_MARGIN, maxf(LOCATOR_EDGE_MARGIN, size.y - LOCATOR_EDGE_MARGIN))
		)
	var local := _camera.global_transform.affine_inverse() * node.global_position
	var direction := Vector2(local.x, -local.y)
	if direction.length() < 0.001:
		direction = Vector2.RIGHT
	direction = direction.normalized()
	var reach_x := maxf(1.0, half.x - LOCATOR_EDGE_MARGIN)
	var reach_y := maxf(1.0, half.y - LOCATOR_EDGE_MARGIN)
	var t := minf(
		reach_x / maxf(0.001, absf(direction.x)),
		reach_y / maxf(0.001, absf(direction.y))
	)
	return half + direction * t

# -------------------------------------------------------------------------
# Projected overlay geometry
# -------------------------------------------------------------------------

## The real stage aspect (width / height) used by the camera frustum.
func stage_aspect() -> float:
	var base := Vector2.ZERO
	if _viewport != null:
		base = Vector2(_viewport.size)
	if base.x <= 1.0 or base.y <= 1.0:
		base = size
	return clampf(base.x / maxf(1.0, base.y), 0.1, 10.0)

## The four far-plane corners in camera-local space. Godot's Camera3D uses a
## vertical FOV with KEEP_HEIGHT, so half-height = tan(fov/2) * depth and
## half-width = half-height * aspect. The camera looks down local -Z.
func frustum_corners(fov_deg: float, aspect: float, depth: float) -> Array[Vector3]:
	var d := maxf(0.01, depth)
	var half_h := tan(deg_to_rad(clampf(fov_deg, 1.0, 179.0)) * 0.5) * d
	var half_w := half_h * maxf(0.01, aspect)
	var corners: Array[Vector3] = [
		Vector3(-half_w, half_h, -d),
		Vector3(half_w, half_h, -d),
		Vector3(half_w, -half_h, -d),
		Vector3(-half_w, -half_h, -d),
	]
	return corners

## World units per UI pixel at `point` for the editor camera.
func helper_world_per_pixel(point: Vector3) -> float:
	return DocumentScript.world_per_pixel(_camera, point, size.y)

## The frustum's display depth in metres: fixed in the world, whatever the
## zoom, FOV or projection of the editor view.
func camera_display_depth(_id: String = "") -> float:
	return FRUSTUM_DEPTH_M

## The camera marker's lens offset in metres. The marker mesh has the same
## fixed world scale, so the frustum apex stays on its lens.
func camera_lens_depth(_id: String = "") -> float:
	return CAMERA_LENS_DEPTH * DocumentScript.MARKER_WORLD_SCALE

## The near-plane display depth: a fixed fraction of the far display depth,
## always in front of the lens and behind the far plane.
func camera_near_depth(id: String) -> float:
	var far := camera_display_depth(id)
	var lens := camera_lens_depth(id)
	var near := maxf(lens * 1.05, far * CAMERA_NEAR_RATIO)
	near = minf(near, far * 0.45)
	return near

## Standard 3D-app camera frustum: four rays from the lens apex to the far-plane
## rectangle plus a small up-orientation triangle above the top edge. No
## overlapping inner rectangles or redundant body cages.
func camera_helper_segments(id: String) -> Array:
	var segments: Array = []
	if doc == null or _camera == null:
		return segments
	var obj := doc.get_object(id)
	if obj.is_empty() or str(obj.get("kind", "")) != "camera":
		return segments
	var node: Node3D = doc.nodes.get(id)
	if node == null or not node.visible:
		return segments
	var fov := clampf(float(obj.get("camera_fov", 45.0)), 12.0, 100.0)
	var aspect := stage_aspect()
	var far_depth := camera_display_depth(id)
	var xform := node.global_transform
	var far_corners := frustum_corners(fov, aspect, far_depth)
	var lens := xform * Vector3(0.0, 0.0, -camera_lens_depth(id))

	var far_world: Array = []
	for corner in far_corners:
		var world := xform * corner
		far_world.append(world)
		_append_projected(segments, lens, world)
	_append_projected_ring(segments, far_world)

	# Small Blender-style "up" triangle centered above the top edge of the frustum.
	var top_left: Vector3 = far_world[0]
	var top_right: Vector3 = far_world[1]
	var top_span := top_left.distance_to(top_right)
	var tri_half := top_span * 0.16
	var tri_height := top_span * 0.14
	var top_mid := (top_left + top_right) * 0.5
	var right_dir := xform.basis.x.normalized()
	var up_dir := xform.basis.y.normalized()
	var base_a := top_mid - right_dir * tri_half + up_dir * (tri_height * 0.25)
	var base_b := top_mid + right_dir * tri_half + up_dir * (tri_height * 0.25)
	var tri_apex := top_mid + up_dir * (tri_height * 1.15)
	_append_projected(segments, base_a, base_b)
	_append_projected(segments, base_b, tri_apex)
	_append_projected(segments, tri_apex, base_a)
	return segments

## Compatibility wrapper: the complete camera helper is the projected frustum.
func camera_frustum_segments(id: String) -> Array:
	return camera_helper_segments(id)

func _append_projected(out: Array, a: Vector3, b: Vector3) -> void:
	if _camera == null:
		return
	if _camera.is_position_behind(a) or _camera.is_position_behind(b):
		return
	out.append(PackedVector2Array([
		_to_ui(_camera.unproject_position(a)),
		_to_ui(_camera.unproject_position(b)),
	]))

func _append_projected_ring(out: Array, world_points: Array) -> void:
	if _camera == null or world_points.size() < 2:
		return
	# Clip per sample instead of discarding the whole ring: a circle that
	# straddles the editor camera plane still has a visible arc, and the omni
	# range sphere must not vanish when the orbit camera enters it.
	var run := PackedVector2Array()
	var clipped := false
	for point in world_points:
		var world: Vector3 = point
		if _camera.is_position_behind(world):
			clipped = true
			if run.size() >= 2:
				out.append(run)
			run = PackedVector2Array()
			continue
		run.append(_to_ui(_camera.unproject_position(world)))
	if run.size() >= 2:
		# Close the polyline only when every sample was visible, so a clipped
		# arc never draws a false chord across the camera plane.
		if not clipped and run[0].distance_to(run[run.size() - 1]) > 0.001:
			run.append(run[0])
		out.append(run)

## Projected dashes along a real world-space axis. Ground aids use this so the
## gap is a world interval, not a screen-space pattern that changes with zoom.
func _append_projected_dashed(out: Array, origin: Vector3, direction: Vector3,
		extent: float, dash: float, gap: float) -> void:
	if _camera == null or direction.length() < 0.00001:
		return
	var axis := direction.normalized()
	var step := maxf(0.01, dash + gap)
	var count := maxi(1, int(ceil(extent * 2.0 / step)))
	for index in range(count):
		var start := -extent + float(index) * step
		var finish := minf(extent, start + dash)
		if finish <= start:
			continue
		_append_projected(out, origin + axis * start, origin + axis * finish)

## Analytic intersection of a light ray with the ground plane y = 0. No hit is
## reported for an upward or horizontal ray, so the drawing path cannot fake
## a ground ring for a light that never reaches the floor.
func light_ground_hit(origin: Vector3, direction: Vector3) -> Dictionary:
	var dir := direction
	if dir.length() < 0.00001:
		return {"visible": false, "point": origin}
	dir = dir.normalized()
	if dir.y >= -0.0001 or origin.y <= 0.0:
		return {"visible": false, "point": origin}
	var t := -origin.y / dir.y
	if t <= 0.0:
		return {"visible": false, "point": origin}
	return {"visible": true, "point": origin + dir * t}

func _light_direction(node: Node3D) -> Vector3:
	return (-node.global_transform.basis.z).normalized()

func _light_hit(id: String) -> Dictionary:
	if doc == null:
		return {"visible": false, "point": Vector3.ZERO}
	var obj := doc.get_object(id)
	if obj.is_empty() or str(obj.get("kind", "")) != "light" or str(obj.get("light_type", "directional")) == "omni":
		return {"visible": false, "point": Vector3.ZERO}
	var node: Node3D = doc.nodes.get(id)
	if node == null or not node.visible:
		return {"visible": false, "point": Vector3.ZERO}
	return light_ground_hit(node.global_position, _light_direction(node))

## The displayed end of a light's direction arrow: SUN_ARROW_M (area:
## AREA_ARROW_M) metres along the light's real -Z axis. A sun has no position, so the arrow states
## a direction only and never pretends to reach a ground point.
func arrow_endpoint(id: String) -> Vector3:
	if doc == null:
		return Vector3.ZERO
	var obj := doc.get_object(id)
	if obj.is_empty() or str(obj.get("kind", "")) != "light" or str(obj.get("light_type", "directional")) == "omni":
		return Vector3.ZERO
	var node: Node3D = doc.nodes.get(id)
	if node == null:
		return Vector3.ZERO
	var origin := node.global_position
	var length := AREA_ARROW_M if str(obj.get("light_type", "")) == "area" else SUN_ARROW_M
	return origin + _light_direction(node) * length

## Kept for callers: direction helpers no longer draw a ground mark.
func light_ground_ring_visible(_id: String) -> bool:
	return false

## An arrowhead ARROW_HEAD_M long at `end`, pointing from `start`. Its wings
## open sideways to the view so it never collapses to a line.
func _append_arrow_head(out: Array, start: Vector3, end: Vector3) -> void:
	if _camera == null or start.distance_to(end) < 0.00001:
		return
	var shaft := (end - start).normalized()
	var view_dir := (end - _camera.global_position).normalized()
	if _camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
		view_dir = -_camera.global_transform.basis.z.normalized()
	var side := shaft.cross(view_dir)
	if side.length() < 0.001:
		return
	side = side.normalized()
	var back := end - shaft * ARROW_HEAD_M
	var half := ARROW_HEAD_M * 0.5
	_append_projected(out, end, back + side * half)
	_append_projected(out, end, back - side * half)

## Clean 3D-app sun helper: a single compact ring, the direction ray along -Z
## with a compact arrowhead, and a clean ground cross when it reaches y = 0.
func directional_helper_segments(id: String) -> Array:
	var segments: Array = []
	if doc == null or _camera == null:
		return segments
	var obj := doc.get_object(id)
	if obj.is_empty() or str(obj.get("kind", "")) != "light":
		return segments
	var light_type := str(obj.get("light_type", "directional"))
	if light_type != "directional":
		return segments
	var node: Node3D = doc.nodes.get(id)
	if node == null or not node.visible:
		return segments
	var origin := node.global_position
	var basis := node.global_transform.basis
	var right := basis.x.normalized()
	var up := basis.y.normalized()
	# The ring lies in the light's own plane (perpendicular to its direction),
	# so its foreshortening shows the direction too.
	var radius := SUN_RING_M
	var ring: Array = []
	for index in range(SUN_RING_SEGMENTS + 1):
		var angle := TAU * float(index) / float(SUN_RING_SEGMENTS)
		ring.append(origin + right * cos(angle) * radius
			+ up * sin(angle) * radius)
	_append_projected_ring(segments, ring)
	var end := arrow_endpoint(id)
	_append_projected(segments, origin, end)
	_append_arrow_head(segments, origin, end)
	return segments

## Compatibility wrapper: the directional helper replaces the old flat arrow,
## so the hit test and every existing caller use the same visible lines.
func light_arrow_segments(id: String) -> Array:
	return directional_helper_segments(id)

## The footprint radius is the object's real light_range at the ground plane,
## per the W7 contract.
func footprint_radius(obj: Dictionary) -> float:
	return maxf(0.0, float(obj.get("light_range", 8.0)))

## The real sphere/plane intersection radius. A fully buried or fully raised
## sphere has no ground intersection, so no ring is invented; a sphere that
## genuinely crosses y = 0 exposes the analytic radius.
func omni_ground_radius(id: String) -> float:
	if doc == null:
		return -1.0
	var obj := doc.get_object(id)
	if obj.is_empty() or str(obj.get("kind", "")) != "light":
		return -1.0
	if str(obj.get("light_type", "directional")) != "omni":
		return -1.0
	var node: Node3D = doc.nodes.get(id)
	if node == null or not node.visible:
		return -1.0
	var radius := footprint_radius(obj)
	if radius <= 0.001:
		return -1.0
	var height := absf(node.global_position.y)
	if height >= radius - 0.0001:
		return -1.0
	var intersection := sqrt(maxf(0.0, radius * radius - height * height))
	return intersection if intersection > 0.001 else -1.0

func footprint_visible(id: String) -> bool:
	return omni_ground_radius(id) > 0.001

## The ground-intersection subset of the omni helper. It stays a real
## analytic circle and never stands in for the whole range sphere.
func footprint_segments(id: String) -> Array:
	var segments: Array = []
	var radius := omni_ground_radius(id)
	if radius <= 0.001:
		return segments
	var node: Node3D = doc.nodes.get(id)
	if node == null:
		return segments
	var center := Vector3(node.global_position.x, 0.02, node.global_position.z)
	var ring: Array = []
	for index in range(OMNI_RING_SEGMENTS + 1):
		var angle := TAU * float(index) / float(OMNI_RING_SEGMENTS)
		ring.append(Vector3(
			center.x + cos(angle) * radius,
			center.y,
			center.z + sin(angle) * radius
		))
	_append_projected_ring(segments, ring)
	return segments

## Clean 3D-app omni range helper: one camera-facing silhouette circle at the
## real light_range plus the analytic ground-intersection circle when it crosses
## y = 0. Avoids overlapping 3-ring cages and interior spokes.
func omni_helper_segments(id: String) -> Array:
	var segments: Array = []
	if doc == null or _camera == null:
		return segments
	var obj := doc.get_object(id)
	if obj.is_empty() or str(obj.get("kind", "")) != "light":
		return segments
	if str(obj.get("light_type", "directional")) != "omni":
		return segments
	var node: Node3D = doc.nodes.get(id)
	if node == null or not node.visible:
		return segments
	var center := node.global_position
	var radius := footprint_radius(obj)
	if radius <= 0.001:
		return segments
	var cam_basis := _camera.global_transform.basis
	var right := cam_basis.x.normalized()
	var up := cam_basis.y.normalized()
	var ring: Array = []
	for index in range(OMNI_RING_SEGMENTS + 1):
		var angle := TAU * float(index) / float(OMNI_RING_SEGMENTS)
		ring.append(center + right * (cos(angle) * radius) + up * (sin(angle) * radius))
	_append_projected_ring(segments, ring)
	segments.append_array(footprint_segments(id))
	return segments

func spot_helper_segments(id: String) -> Array:
	var segments: Array = []
	if doc == null or _camera == null:
		return segments
	var obj := doc.get_object(id)
	if obj.is_empty() or str(obj.get("kind", "")) != "light" or str(obj.get("light_type", "")) != "spot":
		return segments
	var node: Node3D = doc.nodes.get(id)
	if node == null or not node.visible:
		return segments
	var xf := node.global_transform
	var origin := xf.origin
	var forward := -xf.basis.z.normalized()
	var right := xf.basis.x.normalized()
	var up := xf.basis.y.normalized()
	# The cone is drawn at the light's real range and angle.
	var dist := maxf(0.01, float(obj.get("light_range", 10.0)))
	var angle_rad := deg_to_rad(clampf(float(obj.get("light_spot_angle", 38.0)), 5.0, 85.0))
	var radius := tan(angle_rad) * dist
	var center_end := origin + forward * dist
	var ring: Array = []
	for index in range(33):
		var a := TAU * float(index) / 32.0
		ring.append(center_end + right * (cos(a) * radius) + up * (sin(a) * radius))
	_append_projected_ring(segments, ring)
	for cardinal in [0.0, PI * 0.5, PI, PI * 1.5]:
		var pt := center_end + right * (cos(cardinal) * radius) + up * (sin(cardinal) * radius)
		_append_projected(segments, origin, pt)
	_append_projected(segments, origin, center_end)
	return segments


func area_helper_segments(id: String) -> Array:
	var segments: Array = []
	if doc == null or _camera == null:
		return segments
	var obj := doc.get_object(id)
	if obj.is_empty() or str(obj.get("kind", "")) != "light" or str(obj.get("light_type", "")) != "area":
		return segments
	var node: Node3D = doc.nodes.get(id)
	if node == null or not node.visible:
		return segments
	var xf := node.global_transform
	var origin := xf.origin
	var right := xf.basis.x.normalized() * (clampf(float(obj.get("light_area_width", 1.8)), 0.2, 8.0) * 0.5)
	var up := xf.basis.y.normalized() * (clampf(float(obj.get("light_area_height", 1.2)), 0.2, 8.0) * 0.5)
	var c0 := origin - right + up
	var c1 := origin + right + up
	var c2 := origin + right - up
	var c3 := origin - right - up
	_append_projected_ring(segments, [c0, c1, c2, c3, c0])
	var target_pt := arrow_endpoint(id)
	_append_projected(segments, origin, target_pt)
	_append_arrow_head(segments, origin, target_pt)
	return segments


## One dispatch for drawing and hit testing, so a visible helper line is
## always a hittable line. Unsupported light data receives no fake geometry.
func marker_helper_segments(id: String) -> Array:
	if doc == null:
		return []
	var obj := doc.get_object(id)
	if obj.is_empty():
		return []
	match str(obj.get("kind", "")):
		"camera":
			return camera_helper_segments(id)
		"light":
			var light_type := str(obj.get("light_type", "directional"))
			if light_type == "directional":
				return directional_helper_segments(id)
			if light_type == "omni":
				return omni_helper_segments(id)
			if light_type == "spot":
				return spot_helper_segments(id)
			if light_type == "area":
				return area_helper_segments(id)
		"force_field":
			return force_field_helper_segments(id)
	return []


## A force field's range is the one property that is invisible in the stage
## but decides which particles and cloth vertices it can move. Draw the ground
## circle plus a vertical arc so the radius reads from any orbit angle.
func force_field_helper_segments(id: String) -> Array:
	var segments: Array = []
	if doc == null or _camera == null:
		return segments
	var obj := doc.get_object(id)
	if obj.is_empty() or str(obj.get("kind", "")) != "force_field":
		return segments
	var node: Node3D = doc.nodes.get(id)
	if node == null or not node.visible:
		return segments
	var cfg: Dictionary = doc.physics_system.normalize_force_field(
		obj.get("force_field", {}))
	var radius := float(cfg.get("radius", 0.0))
	if radius <= 0.01:
		return segments
	var origin := node.global_position
	var ground: Array = []
	for index in range(OMNI_RING_SEGMENTS + 1):
		var angle := TAU * float(index) / float(OMNI_RING_SEGMENTS)
		ground.append(origin + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius))
	_append_projected_ring(segments, ground)
	var arc: Array = []
	for index in range(OMNI_RING_SEGMENTS + 1):
		var angle := PI * float(index) / float(OMNI_RING_SEGMENTS)
		arc.append(origin + Vector3(cos(angle) * radius, sin(angle) * radius, 0.0))
	_append_projected_ring(segments, arc)
	return segments

## Selected helpers use crisp white; unselected helpers use subtle translucent white.
func helper_color(id: String) -> Color:
	if doc != null and id != "" and id == doc.selected_id:
		return HELPER_WHITE_SELECTED
	return HELPER_WHITE_IDLE

## Render mode and look-through are clean frames; no editing helper may leak.
func helpers_visible() -> bool:
	return not look_through and _capture_probe_depth <= 0

func _marker_overlay_segments(id: String) -> Array:
	return marker_helper_segments(id)

func _marker_overlay_distance(id: String, point: Vector2) -> float:
	var best := INF
	for poly in _marker_overlay_segments(id):
		var points: PackedVector2Array = poly
		for index in range(points.size() - 1):
			var closest := Geometry2D.get_closest_point_to_segment(point, points[index], points[index + 1])
			best = minf(best, point.distance_to(closest))
	return best

## Draw clean, borderless white projected helpers for cameras, lights and the
## selected force field. Unselected omni lights omit their large range sphere to
## prevent viewport clutter when multiple lights exist.
func _draw_object_overlays() -> void:
	if doc == null or _camera == null or not helpers_visible():
		return
	for obj in doc.objects:
		var kind := str(obj.get("kind", ""))
		if kind != "camera" and kind != "light" and kind != "force_field":
			continue
		var id := str(obj.get("id", ""))
		if id == "" or not bool(obj.get("visible", true)):
			continue
		if kind == "light":
			var light_type := str(obj.get("light_type", "directional"))
			if not LIGHT_HELPER_TYPES.has(light_type):
				continue
			if (light_type == "omni" or light_type == "spot") and id != doc.selected_id:
				continue
		elif kind == "force_field" and id != doc.selected_id:
			continue
		var node: Node3D = doc.nodes.get(id)
		if node == null or not node.visible:
			continue
		var segments := marker_helper_segments(id)
		if segments.is_empty():
			continue
		var color := helper_color(id)
		for poly in segments:
			var points: PackedVector2Array = poly
			if points.size() < 2:
				continue
			draw_polyline(points, color, MARKER_OVERLAY_WIDTH, true)

## The stage feedback for the current selection: an AABB box, a dot for a
## visible object with no drawable geometry, or nothing at all. Drawing and the
## hierarchy suite share this decision so a selectable part never looks
## unselected just because it has no mesh.
func selection_feedback() -> Dictionary:
	if doc == null or doc.selected_id == "":
		return {}
	if doc.selected_part_path != "":
		var part: Node3D = doc.get_import_part_node(doc.selected_part_object_id, doc.selected_part_path)
		# Only an effectively hidden part is quiet; a visible light, camera,
		# skeleton or geometry-less empty gets the dot below.
		if part == null or not part.is_visible_in_tree():
			return {}
		var part_aabb := doc.get_selected_part_aabb()
		if part_aabb.size.length() >= 0.002:
			return {"aabb": part_aabb}
		return {"dot": part.global_position}
	var node: Node3D = doc.nodes.get(doc.selected_id)
	if node == null or not node.visible:
		return {}
	var aabb := doc.get_object_aabb(doc.selected_id)
	if aabb.size.length() >= 0.002:
		return {"aabb": aabb}
	return {"dot": node.global_position}


func _draw_selection() -> void:
	if doc != null and doc.selected_ids.size() > 1:
		for sid in doc.selected_ids:
			var aabb_m: AABB = doc.get_object_aabb(sid)
			if aabb_m.size.length() >= 0.002:
				_draw_aabb_brackets(aabb_m, HELPER_WHITE_SELECTED if sid == doc.selected_id else Color(1.0, 1.0, 1.0, 0.55))
		return
	var feedback := selection_feedback()
	if feedback.is_empty():
		return
	var aabb: AABB = feedback.get("aabb", AABB())
	if aabb.size.length() >= 0.002:
		_draw_aabb_brackets(aabb, HELPER_WHITE_SELECTED)
		return
	var selected_obj: Dictionary = doc.get_selected_object() if doc != null else {}
	var selected_kind := str(selected_obj.get("kind", ""))
	if selected_kind == "camera" or selected_kind == "light":
		return
	var world: Vector3 = feedback.get("dot", Vector3.ZERO)
	if _camera.is_position_behind(world):
		return
	var dot_pt := _to_ui(_camera.unproject_position(world))
	draw_arc(dot_pt, 10.0, 0.0, TAU, 24, HELPER_WHITE_SELECTED, MARKER_OVERLAY_WIDTH, true)


func _draw_aabb_brackets(aabb: AABB, color: Color) -> void:
	var corners := _aabb_corners(aabb)
	var points: Array = []
	for c in corners:
		if _camera.is_position_behind(c):
			points.append(null)
		else:
			points.append(_to_ui(_camera.unproject_position(c)))
	for corner_index in range(8):
		var corner_pt = points[corner_index]
		if corner_pt == null:
			continue
		for neighbor_index in AABB_CORNER_NEIGHBORS[corner_index]:
			var neighbor_pt = points[neighbor_index]
			if neighbor_pt == null:
				continue
			var tick := (corner_pt as Vector2).lerp(neighbor_pt as Vector2, 0.20)
			draw_line(corner_pt, tick, color, MARKER_OVERLAY_WIDTH, true)


func _draw_modeling_overlay() -> void:
	if not modeling_mode or modeling_select_mode == "object" or doc == null or _camera == null:
		return
	var obj := doc.get_selected_object()
	var node: Node3D = doc.get_selected_node()
	if obj.is_empty() or node == null or str(obj.get("kind", "")) != "editable_mesh":
		return
	var data := EditableMeshScript.normalize(obj.get("editable_mesh", {}))
	var verts: Array = data["vertices"]
	var xf := node.global_transform
	if modeling_select_mode == "vertex":
		for i in range(verts.size()):
			var wp := xf * (verts[i] as Vector3)
			if _camera.is_position_behind(wp):
				continue
			var sp := _to_ui(_camera.unproject_position(wp))
			var sel := modeling_selected_indices.has(i)
			draw_circle(sp, 5.0 if sel else 3.0, Kit.FOCUS_BRIGHT if sel else Color(1, 1, 1, 0.45))
	elif modeling_select_mode == "edge":
		var edge_list := EditableMeshScript.edges(data)
		for i in range(edge_list.size()):
			var e: Array = edge_list[i]
			var w0 := xf * (verts[int(e[0])] as Vector3)
			var w1 := xf * (verts[int(e[1])] as Vector3)
			if _camera.is_position_behind(w0) or _camera.is_position_behind(w1):
				continue
			var sel := modeling_selected_indices.has(i)
			draw_line(_to_ui(_camera.unproject_position(w0)), _to_ui(_camera.unproject_position(w1)),
				Kit.FOCUS_BRIGHT if sel else Color(1, 1, 1, 0.35), 2.2 if sel else 1.0, true)
	elif modeling_select_mode == "face":
		var faces: Array = data["faces"]
		for i in range(faces.size()):
			var wc := xf * EditableMeshScript.face_center(data, i)
			if _camera.is_position_behind(wc):
				continue
			var sp := _to_ui(_camera.unproject_position(wc))
			var sel := modeling_selected_indices.has(i)
			draw_circle(sp, 5.5 if sel else 3.2, Kit.FOCUS_BRIGHT if sel else Color(1, 1, 1, 0.45))
			if sel:
				var poly: Array = faces[i]
				var pts := PackedVector2Array()
				for vi in poly:
					var wp := xf * (verts[int(vi)] as Vector3)
					if not _camera.is_position_behind(wp):
						pts.append(_to_ui(_camera.unproject_position(wp)))
				if pts.size() >= 3:
					draw_colored_polygon(pts, Color(1.0, 1.0, 1.0, 0.14))


func _draw_gizmo() -> void:
	_gizmo_handles.clear()
	if _gizmo == null or _camera == null:
		return
	if look_through:
		_gizmo.set_visible_gizmo(false)
		return
	if _gizmo_suppressed:
		_gizmo.set_visible_gizmo(false)
		return
	var on := tool != "select" and doc != null and doc.selected_id != "" and _capture_probe_depth <= 0
	if on and modeling_mode and modeling_select_mode != "object" and modeling_selected_indices.is_empty():
		on = false
	var part := _transformable_import_part()
	if on and doc != null and doc.selected_part_path != "" and part == null:
		# Mesh, light, camera and skeleton rows are selection-only. Falling
		# back to the import root here would move the whole model from a part
		# tap, which is exactly the bug this gate prevents.
		on = false
	var node: Node3D = null
	var origin := Vector3.ZERO
	if on:
		node = part if part != null else doc.get_selected_node()
		origin = _gizmo_target_origin()
		var node_visible := node != null and (node.is_visible_in_tree() if part != null else node.visible)
		if not node_visible or _camera.is_position_behind(origin):
			on = false
	_gizmo.set_visible_gizmo(on)
	if not on:
		_hover_axis = ""
		return
	_gizmo.px_per_dp = float(_viewport.size.y) / maxf(1.0, size.y)
	_gizmo.set_tool(tool)
	_gizmo.set_active_axis(_gizmo_axis)
	_gizmo.set_hover_axis(_hover_axis)
	_gizmo.set_target(origin, _camera, _viewport.size.y, gizmo_scale)
	var p0 := _to_ui(_camera.unproject_position(origin))
	if tool == "rotate":
		# The torus is the surface. Sample its projected ring so a tap on the
		# visible ring returns the axis that owns it.
		for axis_name in ["x", "y", "z"]:
			for index in 32:
				var angle := TAU * float(index) / 32.0
				var point: Vector3 = _gizmo.ring_point_world(axis_name, angle)
				if _camera.is_position_behind(point):
					continue
				_gizmo_handles.append({
					"axis": axis_name,
					"pos": _to_ui(_camera.unproject_position(point)),
				})
	else:
		for axis_name in ["x", "y", "z"]:
			var tip: Vector3 = _gizmo.axis_tip_world(axis_name)
			if _camera.is_position_behind(tip):
				continue
			_gizmo_handles.append({
				"axis": axis_name,
				"pos": _to_ui(_camera.unproject_position(tip)),
			})
	# Centre handle: screen-plane move, uniform scale, or rotation around Y.
	_gizmo_handles.append({"axis": "free", "pos": p0})

func _draw_hud() -> void:
	if _hud_text == "":
		return
	var font := Kit.font_mono
	var text_size := font.get_string_size(_hud_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
	var rect := Rect2(Vector2((size.x - text_size.x) * 0.5 - 10.0, 46.0), text_size + Vector2(20, 12))
	draw_rect(rect, Color(0.063, 0.063, 0.063, 0.92), true)
	draw_rect(rect, Kit.BORDER, false, 1.0)
	draw_string(font, rect.position + Vector2(10, text_size.y + 2), _hud_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Kit.ACCENT_BRIGHT)

# -------------------------------------------------------------------------
# Look-through
# -------------------------------------------------------------------------

func is_look_through() -> bool:
	return look_through

func look_through_camera_id() -> String:
	return _look_camera_id

func look_through_exit_button() -> Button:
	return _exit_camera_button

## Editing chrome is everything the clean document-camera view must not show.
func editing_chrome_visible() -> bool:
	return not render_mode and not look_through


## Point the active look-through session at another document camera. The saved
## editor state, grid, HUD and navigation gizmo belong to the session and are
## deliberately untouched: switching only moves the editor camera.
func switch_look_through_camera(camera_id: String) -> bool:
	if not look_through or doc == null or _camera == null:
		return false
	var obj := doc.get_object(camera_id)
	if not _camera_target_is_live(obj, camera_id):
		return false
	var node: Node3D = doc.nodes.get(camera_id)
	_end_pilot_edit()
	_look_camera_id = camera_id
	_copy_camera_view(obj, node)
	_redraw_needed = true
	_repaint()
	queue_redraw()
	return true


## A document camera is only a valid view target while its object and live node
## still exist as a visible camera.
func _camera_target_is_live(obj: Dictionary, camera_id: String) -> bool:
	if doc == null or obj.is_empty() or str(obj.get("kind", "")) != "camera":
		return false
	var node: Node3D = doc.nodes.get(camera_id)
	return node != null and node.visible


## Copy one document camera's live pose and FOV into the editor camera. The
## document node's own Camera3D is never made current.
func _copy_camera_view(obj: Dictionary, node: Node3D) -> void:
	_camera.global_transform = node.global_transform
	_camera.fov = clampf(float(obj.get("camera_fov", 45.0)), 12.0, 100.0)
	var doc_camera := node.get_node_or_null("Camera") as Camera3D
	if doc_camera != null:
		doc_camera.current = false
	_apply_look_dof(obj)


## Depth of field while looking through a document camera. The blur radius is
## sized for the viewport's render height, so the preview frames the same
## picture an export of any resolution will. A new attributes resource is
## only made when the lens, focus or render height actually changed.
func _apply_look_dof(obj: Dictionary) -> void:
	if _camera == null:
		return
	var height := float(_viewport.size.y) if _viewport != null else float(size.y)
	var focus := CameraDofScript.focus_distance(obj, _camera.global_transform, doc) if bool(obj.get("dof_enabled", false)) else 0.0
	var signature := [bool(obj.get("dof_enabled", false)), snappedf(focus, 0.001),
		float(obj.get("dof_fstop", 2.8)), _camera.fov, height]
	if signature == _look_dof_signature:
		return
	_look_dof_signature = signature
	_camera.attributes = CameraDofScript.attributes_for(obj, _camera.global_transform, _camera.fov, height, doc)
	_redraw_needed = true


## Keep the look-through view on its document camera: an animated or
## re-parented camera, a focus object moving under playback, or an inspector
## change to the lens all update the copy. Cheap when nothing moved.
func _follow_look_camera() -> void:
	if doc == null or _look_camera_id == "" or _pilot_edit_open:
		return
	var obj := doc.get_object(_look_camera_id)
	if not _camera_target_is_live(obj, _look_camera_id):
		return
	var node: Node3D = doc.nodes.get(_look_camera_id)
	var fov := clampf(float(obj.get("camera_fov", 45.0)), 12.0, 100.0)
	if not node.global_transform.is_equal_approx(_camera.global_transform) or not is_equal_approx(fov, _camera.fov):
		_camera.global_transform = node.global_transform
		_camera.fov = fov
		_redraw_needed = true
	_apply_look_dof(obj)
	if _redraw_needed and _viewport != null and _viewport.render_target_update_mode != SubViewport.UPDATE_ALWAYS:
		_repaint()


## Capture-time DOF for a document camera at an explicit frame height (null
## when the camera has DOF off or `camera_id` is not a camera).
func dof_attributes_for(camera_id: String, xform: Transform3D, fov: float, frame_height: int) -> CameraAttributesPractical:
	if doc == null or camera_id == "":
		return null
	var obj := doc.get_object(camera_id)
	if str(obj.get("kind", "")) != "camera":
		return null
	return CameraDofScript.attributes_for(obj, xform, fov, float(frame_height), doc)


## Exports use the best bokeh the renderer offers; the interactive view uses
## a cheaper one so looking through a DOF camera stays smooth on phones.
func _set_dof_quality(export: bool) -> void:
	var quality := RenderingServer.DOF_BLUR_QUALITY_HIGH if export else (
		RenderingServer.DOF_BLUR_QUALITY_LOW if OS.has_feature("mobile") else RenderingServer.DOF_BLUR_QUALITY_MEDIUM)
	if quality == _dof_quality:
		return
	_dof_quality = quality
	RenderingServer.camera_attributes_set_dof_blur_quality(quality, export)
	RenderingServer.camera_attributes_set_dof_blur_bokeh_shape(RenderingServer.DOF_BOKEH_CIRCLE)


## Enter the document camera's real view. The editor camera copies the node's
## transform and FOV; the document camera node itself never becomes current.
## While already looking through, entering another camera is a plain switch:
## the saved editing state belongs to the view session, not to one camera.
func enter_look_through(camera_id: String) -> bool:
	if doc == null or _camera == null:
		return false
	if look_through:
		if _look_camera_id == camera_id:
			return true
		return switch_look_through_camera(camera_id)
	var obj := doc.get_object(camera_id)
	if not _camera_target_is_live(obj, camera_id):
		return false
	var node: Node3D = doc.nodes.get(camera_id)
	_look_saved = {
		"target": target,
		"yaw": yaw,
		"pitch": pitch,
		"distance": distance,
		"fov": _camera.fov,
		"grid": _grid_on,
		"hud": _hud_root != null and _hud_root.visible,
		"nav": _nav_gizmo != null and _nav_gizmo.visible,
		"markers_hidden": doc.markers_hidden,
	}
	look_through = true
	_look_camera_id = camera_id
	_set_dof_quality(false)
	_copy_camera_view(obj, node)
	_sync_fps_visibility()
	_grid_on = false
	grid_changed.emit(false)
	_set_grid_strength(0.0)
	doc.markers_hidden = true
	doc.update_marker_scales(_camera, size.y)
	set_hud_visible(false)
	if _nav_gizmo != null:
		_nav_gizmo.visible = false
	if _gizmo != null:
		_gizmo.set_visible_gizmo(false)
	_gizmo_handles.clear()
	if _exit_camera_button != null:
		_exit_camera_button.visible = true
	_look_drag_index = -1
	_look_drag_mouse = false
	_sync_joystick_visibility()
	_touches.clear()
	_mode = "idle"
	_tap_candidate = false
	_gizmo_axis = ""
	_hover_axis = ""
	_hud_text = ""
	if _viewport != null:
		_viewport.render_target_update_mode = (
			SubViewport.UPDATE_ALWAYS if doc.is_playing else SubViewport.UPDATE_ONCE
		)
	_redraw_needed = true
	queue_redraw()
	return true

## Restore the exact editing state saved on entry. `_apply_orbit_camera()` is
## the same path `_process()` uses, so the restore is immediate and testable.
func exit_look_through() -> void:
	if not look_through:
		return
	_end_pilot_edit()
	_look_drag_index = -1
	_look_drag_mouse = false
	look_through = false
	_sync_joystick_visibility()
	_sync_fps_visibility()
	var saved := _look_saved
	_look_saved = {}
	_look_camera_id = ""
	_camera.attributes = null
	_look_dof_signature = []
	if not saved.is_empty():
		target = saved.get("target", target)
		yaw = float(saved.get("yaw", yaw))
		pitch = float(saved.get("pitch", pitch))
		distance = float(saved.get("distance", distance))
		_editor_fov = float(saved.get("fov", _editor_fov))
	_apply_orbit_camera()
	if doc != null:
		doc.markers_hidden = bool(saved.get("markers_hidden", false))
		doc.update_marker_scales(_camera, size.y)
	_grid_on = bool(saved.get("grid", _grid_on))
	grid_changed.emit(_grid_on)
	_set_grid_strength(1.0 if _grid_on else 0.0)
	set_hud_visible(bool(saved.get("hud", true)))
	if _nav_gizmo != null:
		_nav_gizmo.visible = bool(saved.get("nav", true))
	if _exit_camera_button != null:
		_exit_camera_button.visible = false
	_redraw_needed = true
	_repaint()
	queue_redraw()
	look_through_exited.emit()

# -------------------------------------------------------------------------
# Navigation joystick
# -------------------------------------------------------------------------

## The joystick layer sits under the HUD (the HUD stays the top viewport
## layer) and outside it, because look-through hides the HUD and the sticks
## must stay usable there. It never draws into the SubViewport, so captures
## and renders stay clean.
func _build_joystick_controls() -> void:
	_joystick_root = Control.new()
	_joystick_root.name = "NavJoystick"
	_joystick_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_joystick_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_joystick_root.z_index = 22
	_joystick_root.visible = false
	add_child(_joystick_root)
	_move_stick = NavJoystickScript.new()
	_move_stick.name = "MoveStick"
	_move_stick.configure("stick", 54.0, "move")
	_look_stick = NavJoystickScript.new()
	_look_stick.name = "LookStick"
	_look_stick.configure("stick", 54.0, "look")
	_rise_up = NavJoystickScript.new()
	_rise_up.name = "RiseUp"
	_rise_up.configure("hold", 22.0, "up", 1.0)
	_rise_down = NavJoystickScript.new()
	_rise_down.name = "RiseDown"
	_rise_down.configure("hold", 22.0, "down", -1.0)
	for control in [_move_stick, _look_stick, _rise_up, _rise_down]:
		_joystick_root.add_child(control)
	_layout_joysticks()

	_joystick_toggle = Button.new()
	_joystick_toggle.name = "JoystickToggle"
	_joystick_toggle.text = "Joystick"
	_joystick_toggle.toggle_mode = true
	_joystick_toggle.focus_mode = Control.FOCUS_NONE
	_joystick_toggle.custom_minimum_size = Vector2(96.0, 44.0)
	_joystick_toggle.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_joystick_toggle.offset_left = 116.0
	_joystick_toggle.offset_top = 12.0
	_joystick_toggle.offset_right = 212.0
	_joystick_toggle.offset_bottom = 56.0
	_joystick_toggle.add_theme_font_size_override("font_size", 12)
	_joystick_toggle.visible = false
	_joystick_toggle.z_index = 24
	_override_hud_button(_joystick_toggle)
	_joystick_toggle.toggled.connect(func(on: bool) -> void:
		set_joystick_enabled(on))
	add_child(_joystick_toggle)
	if _hud_root != null:
		move_child(_joystick_root, _hud_root.get_index())
		move_child(_joystick_toggle, _hud_root.get_index())


func _layout_joysticks() -> void:
	if _move_stick == null:
		return
	var margin := 18.0
	var side: float = _move_stick.custom_minimum_size.x
	_pin_bottom(_move_stick, false, margin, margin, side)
	var hold: float = _rise_up.custom_minimum_size.x
	var hold_x := margin + side + 10.0
	_pin_bottom(_rise_up, false, hold_x, margin + side - hold, hold)
	_pin_bottom(_rise_down, false, hold_x, margin, hold)
	_pin_bottom(_look_stick, true, margin + _hud_right_inset, margin, side)


func _pin_bottom(control: Control, right: bool, inset_x: float, inset_bottom: float, side: float) -> void:
	control.anchor_left = 1.0 if right else 0.0
	control.anchor_right = control.anchor_left
	control.anchor_top = 1.0
	control.anchor_bottom = 1.0
	if right:
		control.offset_left = -(inset_x + side)
		control.offset_right = -inset_x
	else:
		control.offset_left = inset_x
		control.offset_right = inset_x + side
	control.offset_top = -(inset_bottom + side)
	control.offset_bottom = -inset_bottom


func joystick_enabled() -> bool:
	return _joystick_enabled


## The controls by role, for the shell and the tests.
func joystick_controls() -> Dictionary:
	return {
		"root": _joystick_root,
		"move": _move_stick,
		"look": _look_stick,
		"up": _rise_up,
		"down": _rise_down,
		"toggle": _joystick_toggle,
	}


## Show or hide the on-screen navigation. `notify` is false when the shell
## restores the saved preference, so restoring never writes it back.
func set_joystick_enabled(enabled: bool, notify: bool = true) -> void:
	var changed := enabled != _joystick_enabled
	_joystick_enabled = enabled
	if not enabled:
		for control in [_move_stick, _look_stick, _rise_up, _rise_down]:
			if control != null:
				control.release()
		_look_drag_index = -1
		_look_drag_mouse = false
		_end_pilot_edit()
	_sync_joystick_visibility()
	if _joystick_toggle != null and _joystick_toggle.button_pressed != enabled:
		_joystick_toggle.set_pressed_no_signal(enabled)
	_preview_busy_check()
	if changed and notify:
		joystick_toggled.emit(enabled)


func _sync_joystick_visibility() -> void:
	if _joystick_root != null:
		_joystick_root.visible = _joystick_enabled
	if _joystick_toggle != null:
		_joystick_toggle.visible = look_through


func _stick_value(control: Control) -> Vector2:
	return control.value if control != null else Vector2.ZERO


func _rise_input() -> float:
	var rise := 0.0
	if _rise_up != null and _rise_up.is_held():
		rise += 1.0
	if _rise_down != null and _rise_down.is_held():
		rise -= 1.0
	return rise


## True while a stick is deflected or a rise button is held.
func joystick_active() -> bool:
	if not _joystick_enabled or _joystick_root == null or not _joystick_root.visible:
		return false
	return _stick_value(_move_stick) != Vector2.ZERO or _stick_value(_look_stick) != Vector2.ZERO \
		or _rise_input() != 0.0


func _step_joystick(delta: float) -> void:
	if not _joystick_enabled:
		return
	var active := joystick_active()
	if active:
		apply_joystick_input(_stick_value(_move_stick), _stick_value(_look_stick), _rise_input(), delta)
	elif _pilot_edit_open and _look_drag_index == -1 and not _look_drag_mouse:
		_end_pilot_edit()
	if active != _joystick_was_active:
		_joystick_was_active = active
		_preview_busy_check()


func _orbit_offset(p_yaw: float, p_pitch: float) -> Vector3:
	return Vector3(cos(p_pitch) * sin(p_yaw), sin(p_pitch), cos(p_pitch) * cos(p_yaw)) * distance


## One navigation step. `move` and `look` are stick values (screen axes, up is
## negative y), `rise` is -1..1. In the editor view the stick walks the orbit
## target on the ground plane and the look stick turns the view in place; in
## look-through it flies the document camera along its own view direction.
func apply_joystick_input(move: Vector2, look: Vector2, rise: float, delta: float) -> void:
	if delta <= 0.0 or _camera == null:
		return
	if look_through:
		var step := JOYSTICK_MOVE_SPEED * delta
		_pilot_apply(Vector3(move.x * step, rise * JOYSTICK_RISE_SPEED * delta, -move.y * step),
			-look.x * JOYSTICK_LOOK_SPEED * delta, -look.y * JOYSTICK_LOOK_SPEED * delta)
		return
	var reach := clampf(distance * 0.3, 0.5, 12.0)
	if look != Vector2.ZERO:
		var eye := target + _orbit_offset(yaw, pitch)
		yaw -= look.x * JOYSTICK_LOOK_SPEED * delta
		pitch = clampf(pitch + look.y * JOYSTICK_LOOK_SPEED * delta, -1.35, 1.45)
		target = eye - _orbit_offset(yaw, pitch)
	var forward := Vector3(-sin(yaw), 0.0, -cos(yaw))
	var right := Vector3(cos(yaw), 0.0, -sin(yaw))
	target += (forward * -move.y + right * move.x) * JOYSTICK_MOVE_SPEED * reach * delta
	target.y += rise * JOYSTICK_RISE_SPEED * reach * delta
	if move != Vector2.ZERO or look != Vector2.ZERO:
		_preset = "Free"
		_set_view_label("Free")
	queue_redraw()


## Fly the looked-through document camera: `local_move` is (right, world up,
## forward) in metres, `d_yaw`/`d_pitch` in radians (positive pitch looks up).
## The first change opens one undo step ("Fly camera") that closes when every
## control is released; roll is kept, pitch is clamped short of vertical.
func _pilot_apply(local_move: Vector3, d_yaw: float, d_pitch: float) -> bool:
	if doc == null or _look_camera_id == "":
		return false
	var obj := doc.get_object(_look_camera_id)
	if not _camera_target_is_live(obj, _look_camera_id):
		return false
	var node: Node3D = doc.nodes.get(_look_camera_id)
	if not _pilot_edit_open:
		if doc.is_playing:
			doc.pause()
		doc.begin_edit("Fly camera")
		_pilot_edit_open = true
	var current := node.global_transform
	var euler := current.basis.orthonormalized().get_euler()
	euler.y += d_yaw
	euler.x = clampf(euler.x + d_pitch, -LOOK_PITCH_LIMIT, LOOK_PITCH_LIMIT)
	var basis := Basis.from_euler(euler)
	var origin := current.origin + basis.x * local_move.x + Vector3.UP * local_move.y - basis.z * local_move.z
	var next := Transform3D(basis, origin)
	var parent := node.get_parent() as Node3D
	if parent != null:
		next = parent.global_transform.affine_inverse() * next
	doc.set_object_transform(_look_camera_id, next.origin,
		next.basis.orthonormalized().get_rotation_quaternion(), node.scale)
	_copy_camera_view(obj, node)
	_repaint()
	return true


## Drag-to-look in look-through: radians per dp scale with the FOV so a
## narrow lens turns as precisely as a wide one.
func look_drag(relative: Vector2) -> bool:
	if not look_through or _camera == null or relative == Vector2.ZERO:
		return false
	var rate := LOOK_DRAG_RAD_PER_PX * clampf(_camera.fov / 60.0, 0.25, 1.6)
	return _pilot_apply(Vector3.ZERO, -relative.x * rate, -relative.y * rate)


func _handle_look_drag(event: InputEvent) -> void:
	if Kit.is_emulated_mouse(event):
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed and _look_drag_index == -1:
			_look_drag_index = touch.index
		elif not touch.pressed and touch.index == _look_drag_index:
			_look_drag_index = -1
			_finish_look_drag()
		accept_event()
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _look_drag_index:
			look_drag(drag.relative)
		accept_event()
	elif event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index != MOUSE_BUTTON_LEFT:
			return
		_look_drag_mouse = button.pressed
		if not button.pressed:
			_finish_look_drag()
		accept_event()
	elif event is InputEventMouseMotion and _look_drag_mouse:
		look_drag((event as InputEventMouseMotion).relative)
		accept_event()
	_preview_busy_check()


func _finish_look_drag() -> void:
	if not joystick_active():
		_end_pilot_edit()


func _end_pilot_edit() -> void:
	if not _pilot_edit_open:
		return
	_pilot_edit_open = false
	if doc != null:
		doc.end_edit()

# -------------------------------------------------------------------------
# Still capture
# -------------------------------------------------------------------------

## Editing chrome never belongs in a capture. A one-shot hide cannot survive
## the per-frame rebuild, so the depth is held for the whole probe render and
## released only after the image has been read. Nested captures take one level
## each; the flag clears when the last holder releases.
func _set_gizmo_suppressed(on: bool) -> void:
	_gizmo_suppression = maxi(0, _gizmo_suppression + (1 if on else -1))
	_gizmo_suppressed = _gizmo_suppression > 0
	if _gizmo != null:
		_gizmo.set_suppressed(_gizmo_suppressed)


func _apply_capture_opt_to_probe(probe: SubViewport, requested_msaa: int) -> Dictionary:
	var opt: Dictionary = Gfx.render_optimization_profile() if Gfx != null else {"shadows": true, "gi": false, "ssao": true, "ssil": false, "ssr": false, "volumetric_fog": false, "msaa_cap": 2, "scale": 1.0}
	var capped_msaa := mini(clampi(requested_msaa, 0, 3), int(opt.get("msaa_cap", 3)))
	if (OS.get_name() == "Android" or OS.get_name() == "iOS") and Gfx != null and not Gfx.risk_enabled:
		capped_msaa = mini(capped_msaa, 1)
	probe.msaa_3d = Gfx.msaa_mode_for(capped_msaa, "capture") if Gfx != null else Viewport.MSAA_DISABLED
	# A requested sample count the backend will not allocate (Forward+ on a
	# phone, or no Gfx) still gets anti-aliased edges through FXAA.
	probe.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if (Gfx != null and Gfx.uses_fxaa_for(capped_msaa, "capture")) else Viewport.SCREEN_SPACE_AA_DISABLED
	probe.use_occlusion_culling = Gfx.uses_occlusion_culling_for(OS.get_name(), Gfx.risk_enabled) if Gfx != null else false
	probe.use_debanding = Gfx.uses_debanding_for(OS.get_name(), Gfx.risk_enabled) if Gfx != null else false
	var scale := clampf(float(opt.get("scale", 1.0)), 0.5, 1.0)
	probe.scaling_3d_scale = scale
	probe.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
	if _env_node != null and _env_node.environment != null:
		var env := _env_node.environment
		env.ssao_enabled = bool(opt.get("ssao", true)) and (Gfx == null or Gfx.renderer_name() == "forward_plus")
		env.ssil_enabled = bool(opt.get("ssil", false)) and Gfx != null and Gfx.is_forward()
		env.ssr_enabled = bool(opt.get("ssr", false)) and Gfx != null and Gfx.is_forward()
		env.volumetric_fog_enabled = bool(opt.get("volumetric_fog", false)) and Gfx != null and Gfx.is_forward()
		if not bool(opt.get("gi", false)):
			env.sdfgi_enabled = false
			if _voxel_gi != null:
				_voxel_gi.visible = false
	if not bool(opt.get("shadows", true)):
		probe.positional_shadow_atlas_size = 0
		if doc != null:
			for raw_node in doc.nodes.values():
				var node := raw_node as Node3D
				if node != null:
					for light in node.find_children("*", "Light3D", true, false):
						if light is Light3D:
							(light as Light3D).shadow_enabled = false
	else:
		probe.positional_shadow_atlas_size = Gfx.shadow_atlas_for(Gfx.shadow_quality) if Gfx != null else 2048
	return opt


func _pause_main_viewport_for_capture() -> void:
	if _viewport != null:
		_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED


func _restore_main_viewport_after_capture() -> void:
	if _viewport == null or _capture_probe_depth > 0:
		return
	if _dof_quality != -1:
		_set_dof_quality(false)
	if _interactive or _playback_active or (render_mode and doc != null and doc.is_playing):
		_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	else:
		_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


func _restore_doc_light_shadows() -> void:
	if doc == null:
		return
	for obj in doc.objects:
		if str(obj.get("kind", "")) != "light":
			continue
		var id := str(obj.get("id", ""))
		var node: Node3D = doc.nodes.get(id)
		if node == null:
			continue
		var light := node.get_node_or_null("Light") as Light3D
		if light != null:
			light.shadow_enabled = bool(obj.get("light_shadow", true))


func begin_capture_probe(probe_size: Vector2i, msaa: int, transparent_bg: bool = false) -> bool:
	if _viewport == null or _camera == null or probe_size.x < 2 or probe_size.y < 2:
		return false
	end_capture_probe()
	_reuse_probe_draft_was_active = _draft_active
	if _draft_active:
		_end_draft()
	_capture_probe_depth += 1
	_sync_render_session()
	_pause_main_viewport_for_capture()
	_sync_viewport_shading()
	_reuse_probe_grid_was_on = _grid_on
	_set_grid_strength(0.0)
	_set_gizmo_suppressed(true)
	_reuse_probe_markers_were_hidden = doc == null or doc.markers_hidden
	if doc != null:
		doc.markers_hidden = true
		doc.update_marker_scales(_camera, size.y)
	var probe := SubViewport.new()
	probe.size = probe_size
	probe.world_3d = _viewport.world_3d
	probe.transparent_bg = transparent_bg
	probe.render_target_update_mode = SubViewport.UPDATE_ONCE
	_apply_capture_opt_to_probe(probe, msaa)
	var shot_camera := Camera3D.new()
	shot_camera.near = _camera.near
	shot_camera.far = _camera.far
	shot_camera.keep_aspect = Camera3D.KEEP_HEIGHT
	probe.add_child(shot_camera)
	shot_camera.current = true
	add_child(probe)
	_reuse_probe = probe
	_reuse_probe_cam = shot_camera
	_reuse_probe_warmed = false
	if Gfx != null:
		print(Gfx.describe_profile("export", probe))
	return true


func capture_probe_frame(xform: Transform3D, fov: float, attributes: CameraAttributes = null) -> Image:
	if _reuse_probe == null or _reuse_probe_cam == null:
		return null
	_reuse_probe_cam.fov = fov
	_reuse_probe_cam.global_transform = xform
	_reuse_probe_cam.attributes = attributes
	if attributes != null:
		_set_dof_quality(true)
	_sync_sky_clock(true)
	if not _reuse_probe_warmed:
		_reuse_probe_warmed = true
		await _warm_capture_pipelines(_reuse_probe)
		if _reuse_probe == null:
			return null
	_reuse_probe.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	if _reuse_probe == null:
		return null
	var tex := _reuse_probe.get_texture()
	var img: Image = tex.get_image() if tex != null else null
	if img == null or img.is_empty():
		_reuse_probe.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		tex = _reuse_probe.get_texture() if _reuse_probe != null else null
		img = tex.get_image() if tex != null else null
	return img


func end_capture_probe() -> void:
	if _reuse_probe == null:
		return
	_reuse_probe.queue_free()
	_reuse_probe = null
	_reuse_probe_cam = null
	_capture_probe_depth = maxi(0, _capture_probe_depth - 1)
	_sync_render_session()
	_restore_doc_light_shadows()
	_sync_viewport_shading()
	_restore_main_viewport_after_capture()
	_set_gizmo_suppressed(false)
	if doc != null:
		doc.markers_hidden = _reuse_probe_markers_were_hidden
		doc.update_marker_scales(_camera, size.y)
	if _grid_mesh != null:
		_set_grid_strength(1.0 if _reuse_probe_grid_was_on else 0.0)
	if _gizmo != null:
		_draw_gizmo()
	if _reuse_probe_draft_was_active and _draft_enabled and (_interactive or _playback_active):
		_begin_draft()
	queue_redraw()


func capture_still(long_edge: int = 1920, msaa: int = Viewport.MSAA_4X) -> Image:
	if _viewport == null or _camera == null:
		return null
	var base := _viewport.size
	if base.x < 2 or base.y < 2:
		return null
	# A capture is never allowed to inherit the draft pass. Restore the full
	# viewport and environment, let one frame settle, then render the probe.
	var was_draft := _draft_active
	if _draft_active:
		_end_draft()
		await RenderingServer.frame_post_draw
	_capture_probe_depth += 1
	_sync_render_session()
	_pause_main_viewport_for_capture()
	_sync_viewport_shading()
	var grid_visible := _grid_on
	_set_grid_strength(0.0)
	# The transform gizmo lives in the stage world, so a world-sharing probe
	# would photograph it. The HUD and navigation gizmo are canvas items of the
	# main viewport, not part of this probe's world, so they cannot enter.
	_set_gizmo_suppressed(true)
	var markers_were_hidden := false
	if doc != null:
		markers_were_hidden = doc.markers_hidden
		doc.markers_hidden = true
		doc.update_marker_scales(_camera, size.y)
	# Render the frame at an explicit long edge while keeping the exact preview
	# framing. The probe shares the editor world, so lights, materials and the
	# environment are identical to what the viewport shows. Downscaling is
	# allowed so a resolution preset is honoured on large desktop viewports.
	var factor := clampf(float(long_edge) / maxf(float(base.x), float(base.y)), 0.1, 8.0)
	var probe := SubViewport.new()
	probe.size = Vector2i(maxi(2, roundi(base.x * factor)), maxi(2, roundi(base.y * factor)))
	probe.world_3d = _viewport.world_3d
	probe.render_target_update_mode = SubViewport.UPDATE_ONCE
	_apply_capture_opt_to_probe(probe, msaa)
	var shot_camera := Camera3D.new()
	shot_camera.fov = _camera.fov
	shot_camera.near = _camera.near
	shot_camera.far = _camera.far
	shot_camera.global_transform = _camera.global_transform
	if look_through and _look_camera_id != "":
		shot_camera.attributes = dof_attributes_for(_look_camera_id, _camera.global_transform, _camera.fov, probe.size.y)
		if shot_camera.attributes != null:
			_set_dof_quality(true)
	shot_camera.current = true
	probe.add_child(shot_camera)
	add_child(probe)
	_sync_sky_clock(true)
	await _warm_capture_pipelines(probe)
	probe.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := probe.get_texture().get_image()
	probe.queue_free()
	_capture_probe_depth = maxi(0, _capture_probe_depth - 1)
	_sync_render_session()
	_restore_doc_light_shadows()
	_sync_viewport_shading()
	_restore_main_viewport_after_capture()
	_set_gizmo_suppressed(false)
	if doc != null:
		doc.markers_hidden = markers_were_hidden
		doc.update_marker_scales(_camera, size.y)
	if _grid_mesh != null:
		_set_grid_strength(1.0 if grid_visible else 0.0)
	_draw_gizmo()
	# Resume the draft pass only if the editor is still moving; an idle
	# capture leaves the viewport at full quality.
	if was_draft and _draft_enabled and (_interactive or _playback_active):
		_begin_draft()
	queue_redraw()
	return image

## Render one frame from an explicit camera at an exact pixel size. Used by the
## sequence renderer, GIF and MP4 exporters; never crops or letterboxes.
func capture_with_camera(size: Vector2i, msaa: int, xform: Transform3D, fov: float, transparent_bg := false, attributes: CameraAttributes = null) -> Image:
	if _viewport == null or _camera == null:
		return null
	if size.x < 2 or size.y < 2:
		return null
	var was_draft := _draft_active
	if _draft_active:
		_end_draft()
		await RenderingServer.frame_post_draw
	_capture_probe_depth += 1
	_sync_render_session()
	_pause_main_viewport_for_capture()
	_sync_viewport_shading()
	var grid_visible := _grid_on
	_set_grid_strength(0.0)
	# The transform gizmo lives in the stage world, so a world-sharing probe
	# would photograph it. The HUD and navigation gizmo are canvas items of the
	# main viewport, not part of this probe's world, so they cannot enter.
	_set_gizmo_suppressed(true)
	var markers_were_hidden := false
	if doc != null:
		markers_were_hidden = doc.markers_hidden
		doc.markers_hidden = true
		doc.update_marker_scales(_camera, size.y)
	var probe := SubViewport.new()
	probe.size = size
	probe.world_3d = _viewport.world_3d
	probe.transparent_bg = transparent_bg
	probe.render_target_update_mode = SubViewport.UPDATE_ONCE
	_apply_capture_opt_to_probe(probe, msaa)
	var shot_camera := Camera3D.new()
	shot_camera.fov = fov
	shot_camera.near = _camera.near
	shot_camera.far = _camera.far
	shot_camera.keep_aspect = Camera3D.KEEP_HEIGHT
	shot_camera.attributes = attributes
	if attributes != null:
		_set_dof_quality(true)
	probe.add_child(shot_camera)
	shot_camera.global_transform = xform
	shot_camera.current = true
	add_child(probe)
	_sync_sky_clock(true)
	await _warm_capture_pipelines(probe)
	probe.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := probe.get_texture().get_image()
	probe.queue_free()
	_capture_probe_depth = maxi(0, _capture_probe_depth - 1)
	_sync_render_session()
	_restore_doc_light_shadows()
	_sync_viewport_shading()
	_restore_main_viewport_after_capture()
	_set_gizmo_suppressed(false)
	if doc != null:
		doc.markers_hidden = markers_were_hidden
		doc.update_marker_scales(_camera, size.y)
	if _grid_mesh != null:
		_set_grid_strength(1.0 if grid_visible else 0.0)
	if _gizmo != null:
		_draw_gizmo()
	if was_draft and _draft_enabled and (_interactive or _playback_active):
		_begin_draft()
	queue_redraw()
	return image

## UI-space projection for the rig overlay. The preview is stretched to fill
## the control, so the viewport point must be mapped through the same ratio.
func world_to_screen(world: Vector3) -> Vector2:
	if _camera == null or _viewport == null:
		return Vector2.ZERO
	return _to_ui(_camera.unproject_position(world))

## UI-space ray for bone picking and IK target drags.
func screen_ray(screen: Vector2) -> Dictionary:
	if _camera == null or _viewport == null:
		return {"origin": Vector3.ZERO, "direction": Vector3.FORWARD}
	var base := _viewport.size
	if base.x <= 0 or base.y <= 0 or size.x <= 0 or size.y <= 0:
		return {
			"origin": _camera.global_position,
			"direction": -_camera.global_transform.basis.z,
		}
	var ratio := Vector2(float(size.x) / float(base.x), float(size.y) / float(base.y))
	var viewport_pos := screen / ratio
	return {
		"origin": _camera.project_ray_origin(viewport_pos),
		"direction": _camera.project_ray_normal(viewport_pos),
	}
