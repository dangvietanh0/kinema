extends Node
## Environment suite (wave-2 W6).
##
## Checks the procedural studio sky, the lifted environment defaults, the
## shadow readability contract and the single sky-sun rule. Under a real
## display it also renders a SubViewport with the studio environment and
## asserts that the sun core is brighter than its halo and the halo is
## brighter than the surrounding sky. Headless runs print an explicit skip
## for the capture step and still assert every logic contract.

const DocumentScript = preload("res://src/core/document.gd")

const CAPTURE_DIR := "/tmp/opencode/wave2-environment-captures"
const CAPTURE_PATH := CAPTURE_DIR + "/blank-sky.png"
const CAPTURE_SIZE := Vector2i(915, 412)

var _ok := 0
var _failures: Array[String] = []


func _check(condition: bool, message: String) -> void:
	if condition:
		_ok += 1
		print("ENVIRONMENT OK: " + message)
	else:
		_failures.append(message)
		printerr("ENVIRONMENT FAIL: " + message)


func _ready() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	_test_shader_builtins()
	_test_environment_defaults()
	await _test_blank_fill_light()
	await _test_sky_sun_mode()
	await _test_shadow_opacity()
	await _test_mobile_shadow_caps()
	_test_sky_hdri_and_refraction()
	await _test_visual_capture()
	_finish()


func _finish() -> void:
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("ENVIRONMENT RESULT: %s (%d OK, %d FAIL)" % [status, _ok, _failures.size()])
	if not _failures.is_empty():
		for failure in _failures:
			printerr("  - " + failure)
	get_tree().quit(0 if _failures.is_empty() else 1)


# -------------------------------------------------------------------------
# 1. Shader built-ins
# -------------------------------------------------------------------------

func _test_shader_builtins() -> void:
	var source := FileAccess.get_file_as_string("res://src/viewport/studio_sky.gdshader")
	_check(source != "", "the studio sky shader is readable")
	for builtin in [
		"LIGHT0_ENABLED", "LIGHT0_DIRECTION", "LIGHT0_COLOR",
		"LIGHT0_ENERGY", "LIGHT0_SIZE",
	]:
		_check(source.contains(builtin), "the sky shader uses %s" % builtin)
	_check(source.contains("halo"), "the sky shader has an explicit halo term")
	_check(source.contains("max(LIGHT0_SIZE, 0.030)"),
		"the sun disc radius clamps LIGHT0_SIZE to 0.030 rad")
	_check(source.contains("dot(EYEDIR, LIGHT0_DIRECTION)"),
		"the sun position comes from the real light direction")
	_check(not source.contains("sun_position") and not source.contains("SUN_POSITION"),
		"the sky shader has no hard-coded sun position")
	_check(not source.contains("fake_sun") and not source.contains("fixed_sun"),
		"the sky shader has no second, decorative sun source")
	# Regression guard for the Forward+ GPU fault on Mali: reading TIME or
	# POSITION makes Godot run the sky in REALTIME mode (compute octmap filter
	# every frame). Strip comments before scanning so the warning text in the
	# shader header does not count.
	var code_lines := PackedStringArray()
	for line in source.split("\n"):
		var cut := line.find("//")
		code_lines.append(line.substr(0, cut) if cut >= 0 else line)
	var code := "\n".join(code_lines)
	var builtin_use := RegEx.new()
	builtin_use.compile("\\b(TIME|POSITION)\\b")
	_check(builtin_use.search(code) == null,
		"the sky shader never reads TIME or POSITION (no REALTIME sky on Forward+)")
	_check(code.contains("uniform float cloud_time"),
		"cloud motion is driven by the cloud_time uniform")
	var env := Environment.new()
	Gfx.default_environment(env)
	_check(env.sky != null and env.sky.process_mode == Sky.PROCESS_MODE_INCREMENTAL,
		"the studio sky uses an explicit incremental process mode, never automatic/realtime")


# -------------------------------------------------------------------------
# 2. Environment defaults
# -------------------------------------------------------------------------

func _test_environment_defaults() -> void:
	var env := Environment.new()
	Gfx.default_environment(env)
	# 0.4.0: Godot's standard environment. The world (sky, HDRI or dark) is
	# the only ambient and reflection source, at full strength.
	_check(env.ambient_light_source == Environment.AMBIENT_SOURCE_BG
			and is_equal_approx(env.ambient_light_energy, 1.0)
			and is_equal_approx(env.ambient_light_sky_contribution, 1.0),
		"ambient light comes from the background at Godot's standard strength (%.2f)" % env.ambient_light_energy)
	_check(env.reflected_light_source == Environment.REFLECTION_SOURCE_BG,
		"reflected light comes from the background")
	_check(is_equal_approx(env.background_energy_multiplier, 1.0),
		"background energy is Godot's 1.0 (%.2f)" % env.background_energy_multiplier)
	_check(env.ssao_enabled, "SSAO stays enabled")
	_check(is_equal_approx(env.ssao_intensity, 2.0) and is_equal_approx(env.ssao_light_affect, 0.0),
		"SSAO uses Godot's defaults and never darkens direct light")
	_check(env.glow_enabled, "glow stays enabled")
	_check(env.glow_blend_mode == Environment.GLOW_BLEND_MODE_SCREEN
			and is_equal_approx(env.glow_hdr_threshold, 1.0) and is_zero_approx(env.glow_bloom),
		"glow only blooms HDR highlights (screen blend, threshold 1.0, no bloom)")
	_check(not env.adjustment_enabled, "no colour grading is stacked on the tonemapper")
	_check(env.sky != null and env.sky.radiance_size == Sky.RADIANCE_SIZE_256,
		"the sky radiance map is 256 px")
	_check(is_equal_approx(env.ssr_fade_in, 0.15) and is_equal_approx(env.ssr_fade_out, 2.0)
			and is_equal_approx(env.ssr_depth_tolerance, 0.5),
		"SSR uses Godot's fade and depth tolerance")
	_check(is_equal_approx(env.volumetric_fog_anisotropy, clampf(Gfx.volumetric_fog_anisotropy, -0.9, 0.9))
			and env.volumetric_fog_albedo.is_equal_approx(Color(1, 1, 1)),
		"volumetric fog uses white albedo and the stored anisotropy")
	_check(is_equal_approx(Gfx.volumetric_fog_anisotropy, 0.2) or Gfx.preset == "custom",
		"the default fog anisotropy is Godot's 0.2")
	_check(env.background_mode == Environment.BG_SKY, "the background is the studio sky")
	_check(env.sky != null and env.sky.sky_material is ShaderMaterial,
		"the sky is driven by the procedural studio shader")

	var sun_source := FileAccess.get_file_as_string("res://src/core/document.gd")
	_check(sun_source.contains("light_shadow_opacity") and sun_source.contains("light_attenuation"),
		"lights expose real shadow opacity and quadratic attenuation")


# -------------------------------------------------------------------------
# 3. Blank template fill light
# -------------------------------------------------------------------------

func _new_doc(title: String, template: String = "blank") -> Node3D:
	var doc: Node3D = DocumentScript.new()
	add_child(doc)
	await get_tree().process_frame
	doc.new_project(title, template)
	await get_tree().process_frame
	return doc


func _test_blank_fill_light() -> void:
	# 0.4.0: a blank project is dark. No lights, and a world with no ambient
	# or sky light, so the render is black until the user places a light.
	var doc := await _new_doc("Environment blank", "blank")
	var lights := 0
	var cameras := 0
	var meshes := 0
	for obj in doc.objects:
		match str(obj.get("kind", "")):
			"light": lights += 1
			"camera": cameras += 1
			"mesh": meshes += 1
	_check(lights == 0, "the blank template has no lights")
	_check(cameras == 1, "the blank template keeps its main camera")
	_check(doc.objects.size() >= 2, "the blank template keeps the camera and the cube")
	_check(str(doc.sky_mode) == "none", "the blank template's world is dark (sky_mode none)")
	var data: Dictionary = doc.to_data() if doc.has_method("to_data") else {}
	if not data.is_empty():
		data.erase("sky")
		data.erase("sky_mode")
		var old := await _new_doc("Environment legacy", "blank")
		old._apply_data(data)
		_check(str(old.sky_mode) == "studio", "a project saved before 0.4.0 keeps the studio sky")
		old.queue_free()
	doc.set_sky_mode("studio")
	_check(str(doc.sky_mode) == "studio", "the world can be switched to the studio sky")
	doc.set_sky_mode("hdri")
	_check(str(doc.sky_mode) == "studio", "HDRI cannot be chosen before an HDRI is imported")
	doc.set_sky_mode("none")
	_check(str(doc.sky_mode) == "none", "the world can be switched back to dark")
	await get_tree().process_frame
	doc.queue_free()
	await get_tree().process_frame


## A blank document plus a "Key Light" sun, as the old blank template had.
func _new_lit_doc(title: String) -> Node3D:
	var doc := await _new_doc(title, "blank")
	var key_id: String = doc.add_light("directional", Vector3(0.0, 5.0, 0.0))
	doc.rename_object(key_id, "Key Light")
	await get_tree().process_frame
	return doc


# -------------------------------------------------------------------------
# 4/5. Sky sun and shadow opacity
# -------------------------------------------------------------------------

func _directional_lights(doc: Node3D) -> Array:
	var lights: Array = []
	for obj in doc.objects:
		if str(obj.get("kind", "")) != "light":
			continue
		if str(obj.get("light_type", "")) != "directional":
			continue
		var node: Node3D = doc.nodes.get(str(obj.get("id", "")))
		if node == null:
			continue
		var light := node.get_node_or_null("Light") as DirectionalLight3D
		if light != null:
			lights.append({"id": str(obj.get("id", "")), "obj": obj, "light": light})
	return lights


func _sky_suns(doc: Node3D) -> Array:
	var suns: Array = []
	for item in _directional_lights(doc):
		var light: DirectionalLight3D = item["light"]
		if light.sky_mode == DirectionalLight3D.SKY_MODE_LIGHT_AND_SKY:
			suns.append(item)
	return suns


func _test_sky_sun_mode() -> void:
	var doc := await _new_lit_doc("Environment sky")
	var key_id := ""
	for obj in doc.objects:
		if str(obj.get("name", "")) == "Key Light":
			key_id = str(obj.get("id", ""))
	_check(key_id != "", "the blank template has a key light id")
	var suns := _sky_suns(doc)
	_check(suns.size() == 1, "exactly one directional light is the sky sun")
	if suns.size() == 1:
		_check(str(suns[0]["id"]) == key_id, "the key light is the sky sun")
		_check(str(suns[0]["obj"].get("light_type", "")) == "directional",
			"the sky sun is a directional light")

	var second_id: String = doc.add_light("directional")
	await get_tree().process_frame
	_check(second_id != "", "a second directional light can be added")
	_check(_sky_suns(doc).size() == 1, "adding a directional light never creates a second sun")
	if _sky_suns(doc).size() == 1:
		_check(str(_sky_suns(doc)[0]["id"]) == key_id,
			"the first directional light in document order stays the sun")

	doc.set_object_visible(key_id, false)
	await get_tree().process_frame
	var promoted := _sky_suns(doc)
	_check(promoted.size() == 1, "hiding the sun promotes the next visible directional light")
	if promoted.size() == 1:
		_check(str(promoted[0]["id"]) == second_id, "the promoted light is the next directional light")

	doc.set_object_visible(second_id, false)
	await get_tree().process_frame
	_check(_sky_suns(doc).is_empty(), "with no visible directional light the sky sun disappears")
	for item in _directional_lights(doc):
		var light: DirectionalLight3D = item["light"]
		_check(light.sky_mode == DirectionalLight3D.SKY_MODE_LIGHT_ONLY,
			"every non-sun directional light uses SKY_MODE_LIGHT_ONLY")

	# Zero energy is not a sun either: restoring the key energy promotes it back.
	doc.set_object_visible(key_id, true)
	doc.set_object_visible(second_id, true)
	doc.set_light_property(key_id, "light_energy", 0.0)
	await get_tree().process_frame
	_check(_sky_suns(doc).size() == 1 and str(_sky_suns(doc)[0]["id"]) == second_id,
		"a zero-energy directional light does not own the sky")
	doc.set_light_property(key_id, "light_energy", 1.35)
	await get_tree().process_frame
	_check(_sky_suns(doc).size() == 1 and str(_sky_suns(doc)[0]["id"]) == key_id,
		"restoring the key energy restores the first sun")
	doc.queue_free()
	await get_tree().process_frame


func _test_shadow_opacity() -> void:
	var blank := await _new_lit_doc("Environment shadows")
	var casting := 0
	for obj in blank.objects:
		if str(obj.get("kind", "")) != "light":
			continue
		var node: Node3D = blank.nodes.get(str(obj.get("id", "")))
		var light: Light3D = null
		if node != null:
			light = node.get_node_or_null("Light") as Light3D
		if light == null:
			continue
		if light.shadow_enabled:
			casting += 1
			_check(light.shadow_opacity >= 0.85,
				"light '%s' casts deep shadows (%.2f)" % [str(obj.get("name", "")), light.shadow_opacity])
	_check(casting >= 1, "a new light casts shadows by default")
	for obj in blank.objects:
		if str(obj.get("kind", "")) != "light":
			continue
		var sun_node: Node3D = blank.nodes.get(str(obj.get("id", "")))
		var sun := sun_node.get_node_or_null("Light") as DirectionalLight3D if sun_node != null else null
		if sun != null:
			_check(is_equal_approx(sun.shadow_bias, 0.1) and is_equal_approx(sun.shadow_normal_bias, 2.0),
				"the sun uses Godot's shadow bias 0.1 / normal bias 2.0 (no acne)")
			_check(is_equal_approx(sun.light_volumetric_fog_energy, 1.0),
				"a new light scatters into fog at Godot's energy 1.0")
			_check(sun.light_cull_mask & Gfx.EDITOR_LAYER == 0,
				"scene lights do not light editor-only geometry")
	blank.queue_free()
	await get_tree().process_frame

	var study := await _new_doc("Environment study", "study")
	var study_casting := 0
	for obj in study.objects:
		if str(obj.get("kind", "")) != "light":
			continue
		var node: Node3D = study.nodes.get(str(obj.get("id", "")))
		var light: Light3D = null
		if node != null:
			light = node.get_node_or_null("Light") as Light3D
		if light == null:
			continue
		if light.shadow_enabled:
			study_casting += 1
			_check(light.shadow_opacity >= 0.85,
				"study light '%s' casts deep shadows (%.2f)" % [str(obj.get("name", "")), light.shadow_opacity])
	_check(study_casting >= 1, "the study template keeps a shadow-casting key light")
	study.queue_free()
	await get_tree().process_frame


func _test_mobile_shadow_caps() -> void:
	# The stored preference may stay high; the applied shadow values must be
	# clamped on Android/iOS Forward+. Assert the real DirectionalLight3D state,
	# not just the profile dictionary.
	var saved_distance: float = Gfx.shadow_distance
	var saved_splits: int = Gfx.shadow_splits
	Gfx.shadow_distance = 60.0
	Gfx.shadow_splits = 4
	var doc := await _new_lit_doc("Environment mobile shadows")
	var key_light: DirectionalLight3D = null
	for item in _directional_lights(doc):
		if str(item["obj"].get("name", "")) == "Key Light":
			key_light = item["light"]
	_check(key_light != null, "the blank key light is a real DirectionalLight3D")
	if key_light != null:
		doc.apply_graphics("Android", "forward_plus")
		await get_tree().process_frame
		_check(is_equal_approx(key_light.directional_shadow_max_distance, 40.0),
			"Android Forward+ applies the safe 40 m shadow range (%.1f)" % key_light.directional_shadow_max_distance)
		_check(key_light.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS,
			"Android Forward+ applies the safe two shadow splits")
		doc.apply_graphics("Linux", "forward_plus")
		await get_tree().process_frame
		_check(is_equal_approx(key_light.directional_shadow_max_distance, 60.0),
			"desktop Forward+ keeps the stored 60 m shadow range (%.1f)" % key_light.directional_shadow_max_distance)
		_check(key_light.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS,
			"desktop Forward+ keeps the stored four shadow splits")
	Gfx.shadow_distance = saved_distance
	Gfx.shadow_splits = saved_splits
	doc.queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# 6. Visual capture (display only)
# -------------------------------------------------------------------------

func _test_visual_capture() -> void:
	if DisplayServer.get_name() == "headless":
		print("ENVIRONMENT SKIP: visual capture requires a display; rerun under xvfb to assert the sky.")
		return
	var viewport := SubViewport.new()
	viewport.size = CAPTURE_SIZE
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.own_world_3d = true
	viewport.msaa_3d = Viewport.MSAA_DISABLED
	add_child(viewport)
	var world := WorldEnvironment.new()
	var env := Environment.new()
	Gfx.default_environment(env)
	world.environment = env
	viewport.add_child(world)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	sun.light_energy = 1.35
	sun.light_color = Color(1, 1, 1)
	sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_AND_SKY
	viewport.add_child(sun)
	var camera := Camera3D.new()
	camera.fov = 60.0
	camera.near = 0.05
	camera.far = 100.0
	viewport.add_child(camera)
	var sun_dir := sun.global_transform.basis.z.normalized()
	camera.look_at(camera.global_position + sun_dir, Vector3.FORWARD)
	camera.current = true
	for _i in 10:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image: Image = viewport.get_texture().get_image()
	_check(image != null and not image.is_empty(), "the studio sky renders to an image")
	if image == null or image.is_empty():
		viewport.queue_free()
		return
	DirAccess.make_dir_recursive_absolute(CAPTURE_DIR)
	var err := image.save_png(CAPTURE_PATH)
	_check(err == OK, "the studio sky capture is written to %s" % CAPTURE_PATH)

	var height := float(image.get_height())
	var focal := (height * 0.5) / tan(deg_to_rad(camera.fov * 0.5))
	var center := Vector2i(image.get_width() / 2, image.get_height() / 2)
	var halo_angle := 0.09
	var sky_angle := 0.42
	var halo := Vector2i(center.x + int(round(tan(halo_angle) * focal)), center.y)
	var sky_point := Vector2i(center.x + int(round(tan(sky_angle) * focal)), center.y)
	var core_luma := _luminance(image, center)
	var halo_luma := _luminance(image, halo)
	var sky_luma := _luminance(image, sky_point)
	print("ENVIRONMENT CAPTURE: core=%.4f halo=%.4f sky=%.4f" % [core_luma, halo_luma, sky_luma])
	_check(core_luma > halo_luma, "the sun core is brighter than its halo")
	_check(halo_luma > sky_luma, "the halo is visibly brighter than the surrounding sky")
	_check(sky_luma > 0.02, "the sky is not near-black (%.4f)" % sky_luma)

	# The disc must move with the real light. Rotate the sun 90 degrees and
	# confirm the old core is no longer the brightest point.
	sun.rotation_degrees = Vector3(0.0, 90.0, 0.0)
	for _i in 6:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var moved: Image = viewport.get_texture().get_image()
	if moved != null and not moved.is_empty():
		var moved_old_core := _luminance(moved, center)
		_check(moved_old_core < core_luma * 0.75,
			"rotating the key light moves the visible sun disc")
	viewport.queue_free()
	await get_tree().process_frame


func _luminance(image: Image, at: Vector2i) -> float:
	var x := clampi(at.x, 0, image.get_width() - 1)
	var y := clampi(at.y, 0, image.get_height() - 1)
	var color := image.get_pixel(x, y)
	return 0.2126 * _linear_channel(color.r) \
		+ 0.7152 * _linear_channel(color.g) \
		+ 0.0722 * _linear_channel(color.b)


func _linear_channel(value: float) -> float:
	if value <= 0.04045:
		return value / 12.92
	return pow((value + 0.055) / 1.055, 2.4)


func _test_sky_hdri_and_refraction() -> void:
	var doc: Node = DocumentScript.new()
	add_child(doc)
	doc.new_project("Atmosphere Test")
	var light_id: String = doc.add_light("directional", Vector3(0.0, 5.0, 0.0))
	doc.set_light_property(light_id, "light_volumetric", 3.2)
	var light_obj: Dictionary = doc.get_object(light_id)
	_check(is_equal_approx(float(light_obj.get("light_volumetric", 0.0)), 3.2),
		"directional light persists light_volumetric energy")
	var wrapper: Node3D = doc.nodes.get(light_id) as Node3D
	var light_node: DirectionalLight3D = wrapper.get_node_or_null("Light") as DirectionalLight3D
	_check(light_node != null and is_equal_approx(light_node.light_volumetric_fog_energy, 3.2),
		"light_volumetric drives DirectionalLight3D.light_volumetric_fog_energy")

	doc.set_sky_hdri("sky/studio.hdr", 1.8, 45.0)
	_check(doc.sky_mode == "hdri" and doc.sky_hdri_path == "sky/studio.hdr",
		"set_sky_hdri switches sky_mode to hdri and stores project path")
	var saved: Dictionary = doc.to_data()
	_check(str(saved.get("sky_mode", "")) == "hdri" and str(saved.get("sky_hdri_path", "")) == "sky/studio.hdr",
		"to_data() serializes sky HDRI fields")
	doc.clear_sky_hdri()
	_check(doc.sky_mode == "procedural" and doc.sky_hdri_path == "",
		"clear_sky_hdri restores procedural sky mode")

	var mat_id: String = doc.material_system.create_material("Glass Probe", "glass")
	var mat: StandardMaterial3D = doc.material_system.build_material(doc.material_system.get_material(mat_id))
	_check(mat.refraction_enabled and mat.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA,
		"glass material preset enables screen-space refraction and alpha transparency")
	doc.queue_free()
