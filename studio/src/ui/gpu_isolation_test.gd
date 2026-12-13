extends CanvasLayer
## Minimal Forward+ test scene for the GPU hang investigation (0.2.7).
##
## Renders a fixed scene (floor, box, sphere, sun and spot light with shadows,
## orbiting camera) in its own SubViewport every frame for a fixed time, while
## the editor's own viewport is paused. If this scene hangs the GPU, the cause
## is in the Forward+ core with the current isolation switches; if it never
## hangs while the app's live render does, the cause is in the app's scene or
## render flow. Effects and the spot shadow can be flipped while it runs.

signal finished(reason: String)

const DEFAULT_SECONDS := 60.0

var duration := DEFAULT_SECONDS
var editor_view: Node = null
var with_effects := true
var spot_shadow := true

var _viewport: SubViewport = null
var _camera: Camera3D = null
var _spot: SpotLight3D = null
var _env: Environment = null
var _status: Label = null
var _effects_button: Button = null
var _shadow_button: Button = null
var _elapsed := 0.0
var _frames := 0
var _angle := 0.0
var _done := false
var _previous_session := ""


func _ready() -> void:
	layer = 120
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root)
	var backdrop := ColorRect.new()
	backdrop.color = Color.BLACK
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(backdrop)

	var column := VBoxContainer.new()
	column.set_anchors_preset(Control.PRESET_FULL_RECT)
	column.add_theme_constant_override("separation", 6)
	root.add_child(column)

	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	column.add_child(bar)
	_status = _make_label("")
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bar.add_child(_status)
	_effects_button = _make_button("")
	_effects_button.pressed.connect(func() -> void: set_effects(not with_effects))
	bar.add_child(_effects_button)
	_shadow_button = _make_button("")
	_shadow_button.pressed.connect(func() -> void: set_spot_shadow(not spot_shadow))
	bar.add_child(_shadow_button)
	var stop := _make_button("Stop")
	stop.pressed.connect(func() -> void: stop_test("stopped"))
	bar.add_child(stop)

	var container := SubViewportContainer.new()
	container.stretch = true
	container.size_flags_vertical = Control.SIZE_EXPAND_FILL
	container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(container)
	_viewport = SubViewport.new()
	_viewport.own_world_3d = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	container.add_child(_viewport)
	_build_scene()
	if _gfx() != null:
		_gfx().apply_viewport(_viewport)

	if editor_view != null and editor_view.has_method("set_external_pause"):
		editor_view.set_external_pause(true)
	if _gfx() != null:
		_previous_session = str(_gfx().render_session)
		_gfx().set_render_session("isolation test")
	_diag_event("isolation test start (%s, effects=%s, spot_shadow=%s, %.0f s)" % [_isolation_text(), str(with_effects), str(spot_shadow), duration])
	_sync_buttons()
	_update_status()


func _build_scene() -> void:
	var world := Node3D.new()
	_viewport.add_child(world)

	var environment := WorldEnvironment.new()
	_env = Environment.new()
	world.add_child(environment)
	environment.environment = _env
	_apply_environment()

	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(12, 12)
	floor_mesh.mesh = plane
	var floor_material := StandardMaterial3D.new()
	floor_material.albedo_color = Color(0.55, 0.56, 0.58)
	floor_material.roughness = 0.35
	floor_material.metallic = 0.1
	floor_mesh.material_override = floor_material
	world.add_child(floor_mesh)

	var box := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = Vector3(1.2, 1.2, 1.2)
	box.mesh = box_mesh
	box.position = Vector3(-1.1, 0.6, 0.0)
	var box_material := StandardMaterial3D.new()
	box_material.albedo_color = Color(0.75, 0.32, 0.22)
	box.material_override = box_material
	world.add_child(box)

	var sphere := MeshInstance3D.new()
	var sphere_mesh := SphereMesh.new()
	sphere_mesh.radius = 0.7
	sphere_mesh.height = 1.4
	sphere.mesh = sphere_mesh
	sphere.position = Vector3(1.2, 0.7, 0.4)
	var sphere_material := StandardMaterial3D.new()
	sphere_material.albedo_color = Color(0.85, 0.86, 0.9)
	sphere_material.metallic = 0.8
	sphere_material.roughness = 0.2
	sphere.material_override = sphere_material
	world.add_child(sphere)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -35, 0)
	sun.light_energy = 0.8
	sun.shadow_enabled = true
	world.add_child(sun)

	_spot = SpotLight3D.new()
	_spot.position = Vector3(0.0, 4.0, 2.5)
	_spot.rotation_degrees = Vector3(-60, 0, 0)
	_spot.spot_range = 10.0
	_spot.spot_angle = 40.0
	_spot.light_energy = 3.0
	_spot.light_color = Color(1.0, 0.92, 0.8)
	_spot.shadow_enabled = spot_shadow
	world.add_child(_spot)

	_camera = Camera3D.new()
	_camera.current = true
	world.add_child(_camera)
	_place_camera()


func _apply_environment() -> void:
	if _env == null:
		return
	if with_effects and _gfx() != null:
		_gfx().default_environment(_env)
		_gfx().apply_environment(_env)
	else:
		# Plain Forward+: sky ambient only, no SSAO/SSIL/SSR/glow/fog/GI.
		var sky_material := ProceduralSkyMaterial.new()
		var sky := Sky.new()
		sky.sky_material = sky_material
		_env.background_mode = Environment.BG_SKY
		_env.sky = sky
		_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		_env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
		_env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
		_env.ssao_enabled = false
		_env.ssil_enabled = false
		_env.ssr_enabled = false
		_env.glow_enabled = false
		_env.fog_enabled = false
		_env.volumetric_fog_enabled = false
		_env.sdfgi_enabled = false


func _place_camera() -> void:
	var radius := 6.0
	_camera.position = Vector3(cos(_angle) * radius, 2.6, sin(_angle) * radius)
	_camera.look_at(Vector3(0, 0.6, 0), Vector3.UP)


func _process(delta: float) -> void:
	if _done:
		return
	_elapsed += delta
	_frames += 1
	_angle += delta * 0.6
	if _camera != null:
		_place_camera()
	if _frames == 3 and _gfx() != null:
		# Logged once the container has given the viewport its real size.
		print(_gfx().describe_profile("isolation test", _viewport))
	if _frames % 10 == 0:
		_update_status()
	if _frames % 600 == 0:
		_diag_event("isolation test running: %.0f s, %d frames" % [_elapsed, _frames])
	if _elapsed >= duration:
		stop_test("completed")


func set_effects(enabled: bool) -> void:
	with_effects = enabled
	_apply_environment()
	_diag_event("isolation test effects=%s at %.1f s" % [str(enabled), _elapsed])
	_sync_buttons()


func set_spot_shadow(enabled: bool) -> void:
	spot_shadow = enabled
	if _spot != null:
		_spot.shadow_enabled = enabled
	_diag_event("isolation test spot_shadow=%s at %.1f s" % [str(enabled), _elapsed])
	_sync_buttons()


func stop_test(reason: String) -> void:
	if _done:
		return
	_done = true
	if _viewport != null:
		_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_diag_event("isolation test %s after %.1f s, %d frames" % [reason, _elapsed, _frames])
	if _gfx() != null:
		_gfx().set_render_session(_previous_session)
	if editor_view != null and is_instance_valid(editor_view) and editor_view.has_method("set_external_pause"):
		editor_view.set_external_pause(false)
	finished.emit(reason)
	queue_free()


func frames_rendered() -> int:
	return _frames


func _exit_tree() -> void:
	# Freed without stop_test() (scene change, quit): still hand the GPU back.
	if not _done:
		_done = true
		if _gfx() != null:
			_gfx().set_render_session(_previous_session)
		if editor_view != null and is_instance_valid(editor_view) and editor_view.has_method("set_external_pause"):
			editor_view.set_external_pause(false)


func _update_status() -> void:
	if _status == null:
		return
	_status.text = "Forward+ test · %.0f s left · %d frames · %s" % [maxf(0.0, duration - _elapsed), _frames, _isolation_text()]


func _sync_buttons() -> void:
	if _effects_button != null:
		_effects_button.text = "Effects: %s" % ("on" if with_effects else "off")
	if _shadow_button != null:
		_shadow_button.text = "Spot shadow: %s" % ("on" if spot_shadow else "off")


func _isolation_text() -> String:
	var gfx := _gfx()
	if gfx != null and gfx.has_method("isolation_summary"):
		return gfx.isolation_summary()
	return "isolation n/a"


func _make_label(text_value: String) -> Label:
	var kit := _kit()
	if kit != null:
		return kit.label(text_value, kit.TYPE_BODY, kit.TEXT)
	var plain := Label.new()
	plain.text = text_value
	return plain


func _make_button(text_value: String) -> Button:
	var kit := _kit()
	if kit != null:
		return kit.text_button(text_value, "", false, true)
	var plain := Button.new()
	plain.text = text_value
	return plain


func _diag_event(message: String) -> void:
	var diag := get_node_or_null("/root/Diag")
	if diag != null:
		diag.event("gpu", message)
	print("Prodot " + message)


func _gfx() -> Node:
	return get_node_or_null("/root/Gfx")


func _kit() -> Node:
	return get_node_or_null("/root/Kit")
