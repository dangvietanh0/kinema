extends CanvasLayer
## Forward+ test scene for the GPU hang investigation (0.2.7, matrix 0.2.8).
##
## Renders in its own SubViewport for a fixed time while the editor's own
## viewport is paused. The built-in scene with simple lights and continuous
## rendering never hung on the Pixel 9 while the app's live render did, so the
## bar walks from that stable case towards the app, one switch at a time:
##
## - Lights: Simple (one hard spot, hard sun), Soft (the lights from the
##   device reports: two shadowed spots and a sun, all with soft PCSS shadows),
##   Project (copies of the document's own lights).
## - Scene: Built-in (floor, box, sphere) or Project (the document's world,
##   with its meshes, materials, environment and lights, seen by this camera).
## - Refresh: Always (every frame) or Live (like live render: draw for 1.5 s,
##   then stop for 3 s, and repeat; the app hung 1-2 s after a frame was done).
## - Shadows: As is, Hard (light size 0: no PCSS soft shadows) or Off.
## - Local lights: All, One (only the first omni/spot) or None.
## - Geometry: Shown or Hidden (meshes and other geometry).
##   These three work on the built-in lights or, with Scene: Project, on the
##   document's own nodes; the document's values come back when the test
##   stops or the scene changes (they are node values, never saved).
## - Effects (built-in scene).
## Every change and every Live cycle is logged as a gpu event, so a report
## names the last state reached before a hang.

signal finished(reason: String)

const DEFAULT_SECONDS := 60.0
const LIGHT_MODES := ["simple", "soft", "project"]
const SCENE_MODES := ["builtin", "project"]
const REFRESH_MODES := ["always", "live"]
const SHADOW_MODES := ["as_is", "hard", "off"]
const LOCAL_MODES := ["all", "one", "none"]

var duration := DEFAULT_SECONDS
var editor_view: Node = null
var with_effects := true
var spot_shadow := true
var shadows_mode := "as_is"
var local_mode := "all"
var geometry_shown := true
var lights_mode := "simple"
var scene_mode := "builtin"
var refresh_mode := "always"
## Live rhythm: the app's pipeline settle window, then a pause longer than
## the 1-2 s after which live render hung.
var live_render_seconds := 1.5
var live_idle_seconds := 3.0

var _viewport: SubViewport = null
var _camera: Camera3D = null
var _spot: SpotLight3D = null
var _env: Environment = null
var _builtin: Node3D = null
var _own_world: World3D = null
var _lights_root: Node3D = null
var _status: Label = null
var _effects_button: Button = null
var _shadow_button: Button = null
var _local_button: Button = null
var _geometry_button: Button = null
## Original values of every node an override touched: instance id ->
## {node, visible, shadow, size}.
var _saved := {}
var _lights_button: Button = null
var _scene_button: Button = null
var _refresh_button: Button = null
var _elapsed := 0.0
var _frames := 0
var _angle := 0.0
var _done := false
var _previous_session := ""
var _phase := "render"
var _phase_time := 0.0
var _cycles := 0
var _switched_render_mode := false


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

	_status = _make_label("")
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_status)
	var bar := HFlowContainer.new()
	bar.add_theme_constant_override("h_separation", 8)
	bar.add_theme_constant_override("v_separation", 6)
	column.add_child(bar)
	_lights_button = _make_button("")
	_lights_button.pressed.connect(func() -> void: set_lights(_next(LIGHT_MODES, lights_mode)))
	bar.add_child(_lights_button)
	_scene_button = _make_button("")
	_scene_button.pressed.connect(func() -> void: set_scene_mode(_next(SCENE_MODES, scene_mode)))
	bar.add_child(_scene_button)
	_refresh_button = _make_button("")
	_refresh_button.pressed.connect(func() -> void: set_refresh(_next(REFRESH_MODES, refresh_mode)))
	bar.add_child(_refresh_button)
	_effects_button = _make_button("")
	_effects_button.pressed.connect(func() -> void: set_effects(not with_effects))
	bar.add_child(_effects_button)
	_shadow_button = _make_button("")
	_shadow_button.pressed.connect(func() -> void: set_shadows(_next(SHADOW_MODES, shadows_mode)))
	bar.add_child(_shadow_button)
	_local_button = _make_button("")
	_local_button.pressed.connect(func() -> void: set_local_lights(_next(LOCAL_MODES, local_mode)))
	bar.add_child(_local_button)
	_geometry_button = _make_button("")
	_geometry_button.pressed.connect(func() -> void: set_geometry(not geometry_shown))
	bar.add_child(_geometry_button)
	var stop := _make_button("Stop")
	stop.pressed.connect(func() -> void: stop_test("stopped"))
	bar.add_child(stop)

	var container := SubViewportContainer.new()
	container.stretch = true
	container.size_flags_vertical = Control.SIZE_EXPAND_FILL
	container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(container)
	_viewport = SubViewport.new()
	# An explicit world instead of own_world_3d: switching between two worlds
	# is clean, toggling own_world_3d is not.
	_own_world = World3D.new()
	_viewport.world_3d = _own_world
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	container.add_child(_viewport)
	_camera = Camera3D.new()
	_camera.current = true
	_viewport.add_child(_camera)
	_build_scene()
	_place_camera()
	if _gfx() != null:
		_gfx().apply_viewport(_viewport)

	if editor_view != null and editor_view.has_method("set_external_pause"):
		editor_view.set_external_pause(true)
	if _gfx() != null:
		_previous_session = str(_gfx().render_session)
		_gfx().set_render_session("isolation test")
	_diag_event("isolation test start (%s, %s, %.0f s)" % [_isolation_text(), _matrix_text(), duration])
	_sync_buttons()
	_update_status()


func _build_scene() -> void:
	_builtin = Node3D.new()
	_builtin.name = "BuiltinScene"
	_viewport.add_child(_builtin)

	var environment := WorldEnvironment.new()
	_env = Environment.new()
	_builtin.add_child(environment)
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
	_builtin.add_child(floor_mesh)

	var box := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = Vector3(1.2, 1.2, 1.2)
	box.mesh = box_mesh
	box.position = Vector3(-1.1, 0.6, 0.0)
	var box_material := StandardMaterial3D.new()
	box_material.albedo_color = Color(0.75, 0.32, 0.22)
	box.material_override = box_material
	_builtin.add_child(box)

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
	_builtin.add_child(sphere)

	_lights_root = Node3D.new()
	_lights_root.name = "Lights"
	_builtin.add_child(_lights_root)
	_build_lights()


## Rebuild the light set for lights_mode inside the built-in scene.
func _build_lights() -> void:
	_restore_overrides()
	for child in _lights_root.get_children():
		_lights_root.remove_child(child)
		child.queue_free()
	_spot = null
	match lights_mode:
		"soft":
			# The lights of the device reports (Prodot lights [3] lines).
			var sun := DirectionalLight3D.new()
			sun.rotation_degrees = Vector3(-50, -35, 0)
			sun.light_energy = 1.35
			sun.shadow_enabled = true
			sun.set_param(Light3D.PARAM_SIZE, 0.55)
			_lights_root.add_child(sun)
			for i in 2:
				var spot := SpotLight3D.new()
				spot.position = Vector3(-1.5 + 3.0 * i, 4.0, 2.5)
				spot.rotation_degrees = Vector3(-60, -10 + 20 * i, 0)
				spot.spot_range = 12.0
				spot.spot_angle = 38.0
				spot.spot_angle_attenuation = 1.2
				spot.spot_attenuation = 2.0
				spot.light_energy = 3.09
				spot.light_bake_mode = Light3D.BAKE_DISABLED
				spot.set_param(Light3D.PARAM_SIZE, 0.14)
				spot.shadow_enabled = true
				_lights_root.add_child(spot)
				if _spot == null:
					_spot = spot
		"project":
			for light in _project_lights():
				var copy := light.duplicate() as Light3D
				copy.top_level = true
				_lights_root.add_child(copy)
				copy.global_transform = light.global_transform
				copy.visible = light.is_visible_in_tree()
				if copy is SpotLight3D or copy is OmniLight3D:
					copy.shadow_enabled = light.shadow_enabled
				if copy is SpotLight3D and _spot == null:
					_spot = copy
		_:
			var sun := DirectionalLight3D.new()
			sun.rotation_degrees = Vector3(-50, -35, 0)
			sun.light_energy = 0.8
			sun.shadow_enabled = true
			_lights_root.add_child(sun)
			_spot = SpotLight3D.new()
			_spot.position = Vector3(0.0, 4.0, 2.5)
			_spot.rotation_degrees = Vector3(-60, 0, 0)
			_spot.spot_range = 10.0
			_spot.spot_angle = 40.0
			_spot.light_energy = 3.0
			_spot.light_color = Color(1.0, 0.92, 0.8)
			_spot.shadow_enabled = true
			_lights_root.add_child(_spot)
	if lights_mode == "soft":
		# Shadow bias, blur, cascades and sizes exactly as the app sets them.
		var doc: Variant = editor_view.get("doc") if editor_view != null else null
		if doc != null and doc is Object and (doc as Object).has_method("_configure_shadows"):
			for light in _lights_root.get_children():
				doc._configure_shadows(light, {"light_shadow": true, "light_type": "spot" if light is SpotLight3D else "sun"})
			for light in _lights_root.get_children():
				if light is SpotLight3D:
					(light as Light3D).set_param(Light3D.PARAM_SIZE, 0.14)
	_apply_overrides()


## The document's Light3D nodes, in document order.
func _project_lights() -> Array[Light3D]:
	var found: Array[Light3D] = []
	var doc: Variant = editor_view.get("doc") if editor_view != null else null
	if doc == null or not (doc is Object) or doc.get("nodes") == null:
		return found
	var nodes: Dictionary = doc.get("nodes")
	for id in nodes.keys():
		var node: Variant = nodes[id]
		if node == null or not is_instance_valid(node) or not (node is Node):
			continue
		var light := (node as Node).get_node_or_null("Light") as Light3D
		if light != null:
			found.append(light)
	return found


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
	if _camera == null:
		return
	if scene_mode == "project" and editor_view != null:
		var focus: Vector3 = editor_view.get("target")
		var radius := float(editor_view.get("distance"))
		var pitch := float(editor_view.get("pitch"))
		var yaw := float(editor_view.get("yaw")) + _angle
		var offset := Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * radius
		_camera.position = focus + offset
		_camera.look_at(focus, Vector3.UP)
		return
	var radius := 6.0
	_camera.position = Vector3(cos(_angle) * radius, 2.6, sin(_angle) * radius)
	_camera.look_at(Vector3(0, 0.6, 0), Vector3.UP)


func _process(delta: float) -> void:
	if _done:
		return
	_elapsed += delta
	_frames += 1
	if refresh_mode == "live":
		_step_live(delta)
	else:
		_angle += delta * 0.6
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


## Live render rhythm: draw every frame for live_render_seconds (the app's
## pipeline settle window), then draw nothing for live_idle_seconds, then move
## the camera as an edit would and start again.
func _step_live(delta: float) -> void:
	_phase_time += delta
	if _phase == "render" and _phase_time >= live_render_seconds:
		_phase = "idle"
		_phase_time = 0.0
		_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		_diag_event("isolation test live cycle %d: idle (frame done)" % _cycles)
	elif _phase == "idle" and _phase_time >= live_idle_seconds:
		_begin_live_render()


func _begin_live_render() -> void:
	_phase = "render"
	_phase_time = 0.0
	_cycles += 1
	_angle += 0.5
	_place_camera()
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_diag_event("isolation test live cycle %d: render" % _cycles)


func set_effects(enabled: bool) -> void:
	with_effects = enabled
	_apply_environment()
	_diag_event("isolation test effects=%s at %.1f s" % [str(enabled), _elapsed])
	_sync_buttons()


## Older single switch: shadows as they are, or off.
func set_spot_shadow(enabled: bool) -> void:
	set_shadows("as_is" if enabled else "off")


func set_shadows(mode: String) -> void:
	if not mode in SHADOW_MODES:
		return
	shadows_mode = mode
	spot_shadow = mode != "off"
	_apply_overrides()
	_diag_event("isolation test shadows=%s at %.1f s" % [mode, _elapsed])
	_sync_buttons()


func set_local_lights(mode: String) -> void:
	if not mode in LOCAL_MODES:
		return
	local_mode = mode
	_apply_overrides()
	_diag_event("isolation test local_lights=%s at %.1f s" % [mode, _elapsed])
	_sync_buttons()


func set_geometry(shown: bool) -> void:
	geometry_shown = shown
	_apply_overrides()
	_diag_event("isolation test geometry=%s at %.1f s" % ["shown" if shown else "hidden", _elapsed])
	_sync_buttons()


## Lights the overrides act on: the built-in set, or the document's lights.
func _override_lights() -> Array[Light3D]:
	if scene_mode == "project":
		return _project_lights()
	var found: Array[Light3D] = []
	if _lights_root != null:
		for child in _lights_root.get_children():
			if child is Light3D and not child.is_queued_for_deletion():
				found.append(child)
	return found


func _override_geometry() -> Array[GeometryInstance3D]:
	var found: Array[GeometryInstance3D] = []
	if scene_mode == "project":
		var doc: Variant = editor_view.get("doc") if editor_view != null else null
		if doc == null or not (doc is Object) or doc.get("nodes") == null:
			return found
		var nodes: Dictionary = doc.get("nodes")
		for id in nodes.keys():
			var node: Variant = nodes[id]
			if node == null or not is_instance_valid(node) or not (node is Node):
				continue
			if node is GeometryInstance3D:
				found.append(node)
			for child in (node as Node).find_children("*", "GeometryInstance3D", true, false):
				found.append(child)
	elif _builtin != null:
		for child in _builtin.get_children():
			if child is GeometryInstance3D:
				found.append(child)
	return found


func _remember(node: Node3D) -> Dictionary:
	var id := node.get_instance_id()
	if not _saved.has(id):
		var entry := {"node": node, "visible": node.visible}
		if node is Light3D:
			entry["shadow"] = (node as Light3D).shadow_enabled
			entry["size"] = (node as Light3D).get_param(Light3D.PARAM_SIZE)
		_saved[id] = entry
	return _saved[id]


func _apply_overrides() -> void:
	var local_index := 0
	for light in _override_lights():
		var base := _remember(light)
		light.shadow_enabled = bool(base["shadow"]) and shadows_mode != "off"
		light.set_param(Light3D.PARAM_SIZE, 0.0 if shadows_mode == "hard" else float(base["size"]))
		var shown := bool(base["visible"])
		if light is SpotLight3D or light is OmniLight3D:
			if local_mode == "none" or (local_mode == "one" and local_index > 0):
				shown = false
			local_index += 1
		light.visible = shown
	for geometry in _override_geometry():
		var base := _remember(geometry)
		geometry.visible = bool(base["visible"]) and geometry_shown


## Put back every value an override changed (document nodes included).
func _restore_overrides() -> void:
	for id in _saved.keys():
		var entry: Dictionary = _saved[id]
		var node: Variant = entry["node"]
		if node == null or not is_instance_valid(node):
			continue
		(node as Node3D).visible = bool(entry["visible"])
		if node is Light3D:
			(node as Light3D).shadow_enabled = bool(entry["shadow"])
			(node as Light3D).set_param(Light3D.PARAM_SIZE, float(entry["size"]))
	_saved.clear()


func set_lights(mode: String) -> void:
	if not mode in LIGHT_MODES:
		return
	lights_mode = mode
	if _lights_root != null:
		_build_lights()
	_diag_event("isolation test lights=%s at %.1f s (%d lights)" % [mode, _elapsed, _lights_root.get_child_count() if _lights_root != null else 0])
	_sync_buttons()


func set_scene_mode(mode: String) -> void:
	if not mode in SCENE_MODES:
		return
	var editor_viewport: SubViewport = editor_view.get("_viewport") if editor_view != null else null
	var editor_world: World3D = editor_viewport.find_world_3d() if editor_viewport != null else null
	if mode == "project" and editor_world == null:
		_diag_event("isolation test scene=project unavailable (no editor viewport)")
		return
	_restore_overrides()
	scene_mode = mode
	if mode == "project":
		# The document's lights and look exist only in live render.
		if not bool(editor_view.get("render_mode")) and editor_view.has_method("set_render_mode"):
			editor_view.set_render_mode(true)
			_switched_render_mode = true
			if _gfx() != null:
				_gfx().set_render_session("isolation test")
		if _builtin.get_parent() == _viewport:
			_viewport.remove_child(_builtin)
		_viewport.world_3d = editor_world
	else:
		_viewport.world_3d = _own_world
		if _builtin.get_parent() == null:
			_viewport.add_child(_builtin)
		_restore_editor_render_mode()
	_apply_overrides()
	_place_camera()
	_diag_event("isolation test scene=%s at %.1f s" % [mode, _elapsed])
	_sync_buttons()


func set_refresh(mode: String) -> void:
	if not mode in REFRESH_MODES:
		return
	refresh_mode = mode
	if mode == "live":
		_cycles = 0
		_begin_live_render()
	else:
		_phase = "render"
		_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_diag_event("isolation test refresh=%s at %.1f s" % [mode, _elapsed])
	_sync_buttons()


func stop_test(reason: String) -> void:
	if _done:
		return
	_done = true
	if _viewport != null:
		_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_diag_event("isolation test %s after %.1f s, %d frames, %d live cycles (%s)" % [reason, _elapsed, _frames, _cycles, _matrix_text()])
	_release_editor()
	finished.emit(reason)
	queue_free()


func frames_rendered() -> int:
	return _frames


func live_cycles() -> int:
	return _cycles


func _exit_tree() -> void:
	# Freed without stop_test() (scene change, quit): still hand the GPU back.
	if not _done:
		_done = true
		_release_editor()
	if _builtin != null and is_instance_valid(_builtin) and _builtin.get_parent() == null:
		_builtin.free()


func _release_editor() -> void:
	_restore_overrides()
	if _viewport != null and scene_mode == "project":
		_viewport.world_3d = _own_world
	_restore_editor_render_mode()
	if _gfx() != null:
		_gfx().set_render_session(_previous_session)
	if editor_view != null and is_instance_valid(editor_view) and editor_view.has_method("set_external_pause"):
		editor_view.set_external_pause(false)


func _restore_editor_render_mode() -> void:
	if _switched_render_mode and editor_view != null and is_instance_valid(editor_view):
		_switched_render_mode = false
		editor_view.set_render_mode(false)
		if _gfx() != null and not _done:
			_gfx().set_render_session("isolation test")


func _update_status() -> void:
	if _status == null:
		return
	var phase := ""
	if refresh_mode == "live":
		phase = " · cycle %d %s" % [_cycles, _phase]
	_status.text = "Forward+ test · %.0f s left · %d frames%s · %s" % [maxf(0.0, duration - _elapsed), _frames, phase, _isolation_text()]


func _sync_buttons() -> void:
	var builtin := scene_mode == "builtin"
	if _lights_button != null:
		_lights_button.text = "Lights: %s" % lights_mode.capitalize()
		_lights_button.disabled = not builtin
	if _scene_button != null:
		_scene_button.text = "Scene: %s" % ("Built-in" if builtin else "Project")
	if _refresh_button != null:
		_refresh_button.text = "Refresh: %s" % refresh_mode.capitalize()
	if _effects_button != null:
		_effects_button.text = "Effects: %s" % ("on" if with_effects else "off")
		_effects_button.disabled = not builtin
	if _shadow_button != null:
		_shadow_button.text = "Shadows: %s" % {"as_is": "As is", "hard": "Hard", "off": "Off"}[shadows_mode]
	if _local_button != null:
		_local_button.text = "Local lights: %s" % local_mode.capitalize()
	if _geometry_button != null:
		_geometry_button.text = "Geometry: %s" % ("Shown" if geometry_shown else "Hidden")


func _matrix_text() -> String:
	return "lights=%s scene=%s refresh=%s effects=%s shadows=%s local_lights=%s geometry=%s" % [lights_mode, scene_mode, refresh_mode, str(with_effects), shadows_mode, local_mode, "shown" if geometry_shown else "hidden"]


func _next(options: Array, current: String) -> String:
	var index := options.find(current)
	return str(options[(index + 1) % options.size()])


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
