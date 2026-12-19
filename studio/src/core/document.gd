extends Node3D
## Scene + animation document.
##
## The document is also the world root inside the preview SubViewport. Object
## nodes are plain Node3D roots, which keeps the animation tracks stable and
## makes the file format straightforward. Transform animation is stored in a
## single Godot Animation resource and played by an AnimationPlayer.

signal scene_changed
signal selection_changed(id: String)
signal multi_selection_changed(ids: PackedStringArray)
signal object_changed(id: String)
## Emitted when only the transform of an object changed. Listeners that need
## live values (preview, inspector values, gizmo) use this; listeners that
## rebuild structure (outliner rows, panel sections) ignore it.
signal transform_changed(id: String)
## Emitted after any track, key or interpolation edit.
signal keyframes_changed(id: String)
signal playback_changed(time: float, is_playing: bool)
signal history_changed
signal dirty_changed(is_dirty: bool)
signal clips_changed
signal active_clip_changed(id: String)
signal media_changed
signal rigs_changed
signal rig_selection_changed(rig_id: String, bone: String)
signal imported_scene_ready(object_id: String, node: Node)
signal rig_adopted(object_id: String, bone_count: int)
signal object_spawned(object_id: String, node: Node)
## Emitted after the saved curve-graph library changes (save, rename, delete).
signal graph_library_changed
## Emitted when the selected import part changes. An empty id/path pair means
## the part highlight was cleared; the import root stays selected either way.
signal part_selection_changed(object_id: String, part_path: String)
## Emitted when the document's sky HDRI or atmosphere parameters change.
signal sky_changed
signal tracking_changed

const CHANNELS := ["position", "rotation", "scale"]
const CHANNEL_LABELS := {
	"position": "Position",
	"rotation": "Rotation",
	"scale": "Scale",
}
const CHANNEL_ICONS := {
	"position": "tool-move",
	"rotation": "tool-rotate",
	"scale": "tool-scale",
}
const ObjImporter = preload("res://src/core/obj_importer.gd")
const SpeedCurve = preload("res://src/core/speed_curve.gd")
const AnimationSystemScript = preload("res://src/core/animation_system.gd")
const MediaSystemScript = preload("res://src/core/media_system.gd")
const RigSystemScript = preload("res://src/core/rig_system.gd")
const MaterialSystemScript = preload("res://src/core/material_system.gd")
const PhysicsSystemScript = preload("res://src/core/physics_system.gd")
const ParticleSystemScript = preload("res://src/core/particle_system.gd")
const ClothSystemScript = preload("res://src/core/cloth_system.gd")
const EditableMeshScript = preload("res://src/core/editable_mesh.gd")
const CameraDofScript = preload("res://src/core/camera_dof.gd")
const VideoCompositorScript = preload("res://src/core/video_compositor.gd")
const TrackingSystemScript = preload("res://src/core/tracking/tracking_system.gd")
const TRACK_TYPES := {
	"position": Animation.TYPE_POSITION_3D,
	"rotation": Animation.TYPE_ROTATION_3D,
	"scale": Animation.TYPE_SCALE_3D,
}
const ANIMATION_NAME := "Take 01"
## Project format 5 adds the saved curve-graph library at the project root.
## The loader accepts 1–5 and refuses anything newer without touching state.
const FORMAT_VERSION := 5
const NEWER_FORMAT_ERROR := "This project was made with a newer version of Prodot Studio."
const HISTORY_LIMIT := 40

var project_id := ""
var project_dir := ""
var title := "Untitled"
var fps := 24
var duration := 8.0
var loop := true
var interpolation := "linear"
var autokey := false
var snap := true
## The world behind and around the scene. "none" (the default for new
## projects since 0.4.0) is black with no ambient or reflected light, so only
## placed lights illuminate anything. "studio"/"procedural" is the grey studio
## sky, "hdri" an imported panorama; both light and reflect in the scene.
const MARKER_EMISSION := 0.3
## On-screen size of one marker-mesh unit, in UI pixels. Markers keep this
## size at every zoom level, field of view and in orthographic views.
## World scale of camera and light markers. Markers are fixed objects in the
## world (0.4.2): they shrink and grow with the scene when the view zooms,
## instead of keeping a pixel size and covering the scene when zoomed out.
## 0.55 matches the 0.4.0 size at the default view.
const MARKER_WORLD_SCALE := 0.55
const SKY_MODES := ["none", "studio", "procedural", "hdri"]
var sky_mode := "none"
var sky_hdri_path := ""
var sky_hdri_exposure := 1.0
var sky_hdri_rotation := 0.0
var selected_id := ""
var selected_ids: Array[String] = []
## The selected part belongs to the selected import root; the inspector still
## edits the root transform.
var selected_part_object_id := ""
var selected_part_path := ""
var objects: Array[Dictionary] = []

var nodes: Dictionary = {}
var anim_player: AnimationPlayer
var animation: Animation
var current_time := 0.0
var is_playing := false
var markers_hidden := false
var animation_system
var media_system
var rig_system
var material_system
var physics_system
var particle_system
var cloth_system
var compositor
var tracking_system

var _dirty := false
var _edit_snapshot: Dictionary = {}
var _edit_label := ""
var _undo_stack: Array[Dictionary] = []
var _redo_stack: Array[Dictionary] = []
var _loading := false
var _next_id := 1
var _last_emitted_time := -1.0
var _sequence_playing := false
## Monotonic count of entries appended by `_push_history()`. An operation that
## records nothing leaves it unchanged, so a wrapper that must always produce
## one step compares it around the call.
var _history_marks := 0
## Last concrete reason the saved-graph library refused an operation.
var last_error := ""
## Set by `load_project()` when a project is refused before any state change.
var last_load_error := ""

func _init() -> void:
	animation_system = AnimationSystemScript.new()
	animation_system.setup(self)
	media_system = MediaSystemScript.new()
	media_system.setup(self)
	rig_system = RigSystemScript.new()
	rig_system.setup(self)
	material_system = MaterialSystemScript.new()
	material_system.setup(self)
	physics_system = PhysicsSystemScript.new()
	physics_system.setup(self)
	particle_system = ParticleSystemScript.new()
	particle_system.setup(self)
	cloth_system = ClothSystemScript.new()
	cloth_system.setup(self)
	compositor = VideoCompositorScript.new()
	tracking_system = TrackingSystemScript.new()
	tracking_system.setup(self)
	imported_scene_ready.connect(animation_system.on_imported_scene)
	imported_scene_ready.connect(rig_system.adopt_imported_skeleton)
	imported_scene_ready.connect(_on_imported_scene_materials)

func _ready() -> void:
	process_priority = 100
	_ensure_player()
	set_process(true)

func _process(delta: float) -> void:
	if _loading or anim_player == null:
		return
	# Exactly one clock runs at a time. Sequence mode owns the time update and
	# leaves the AnimationPlayer alone; clip mode keeps the player fast path.
	if _sequence_playing:
		animation_system.advance(delta)
		current_time = animation_system.active_local_time()
		if not animation_system.is_sequence_playing():
			_sequence_playing = false
			playback_changed.emit(current_time, false)
		elif absf(current_time - _last_emitted_time) > 0.0005:
			_last_emitted_time = current_time
			playback_changed.emit(current_time, true)
		# Particle and cloth systems follow the sequence clock in clip mode so a
		# frame rendered at sequence time T matches the same seek. The clip-local
		# time would restart the simulation on every clip boundary.
		if particle_system != null:
			particle_system.evaluate_all(animation_system.sequence_time())
		if cloth_system != null:
			cloth_system.evaluate_all(animation_system.sequence_time())
		rig_system.advance(delta)
		media_system.advance(delta)
		return
	if is_playing:
		if anim_player.is_playing():
			current_time = anim_player.current_animation_position
			_apply_curve_overrides(current_time)
			if absf(current_time - _last_emitted_time) > 0.0005:
				_last_emitted_time = current_time
				playback_changed.emit(current_time, true)
		else:
			is_playing = false
			current_time = clampf(anim_player.current_animation_position, 0.0, duration)
			_apply_curve_overrides(current_time)
			playback_changed.emit(current_time, false)
	if physics_system != null and physics_system.is_simulating():
		physics_system.advance(delta)
	if particle_system != null:
		var p_time: float = current_time
		if physics_system != null and physics_system.is_simulating():
			p_time += physics_system.simulation_time()
		particle_system.evaluate_all(p_time)
	if cloth_system != null:
		var c_time: float = current_time
		if physics_system != null and physics_system.is_simulating():
			c_time += physics_system.simulation_time()
		cloth_system.evaluate_all(c_time)
	animation_system.advance(delta)
	rig_system.advance(delta)
	media_system.advance(delta)

func _ensure_player() -> void:
	if anim_player != null and is_instance_valid(anim_player):
		return
	anim_player = AnimationPlayer.new()
	anim_player.name = "AnimationPlayer"
	anim_player.root_node = NodePath("..")
	anim_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE
	add_child(anim_player)
	anim_player.animation_finished.connect(_on_animation_finished)

func _on_animation_finished(_anim_name: StringName) -> void:
	if loop:
		# Looping animations are restarted by the AnimationPlayer itself.
		return
	is_playing = false
	current_time = duration
	_apply_curve_overrides(current_time)
	playback_changed.emit(current_time, false)

# -------------------------------------------------------------------------
# Project lifecycle
# -------------------------------------------------------------------------

func new_project(p_title: String = "Untitled", template: String = "blank") -> void:
	_loading = true
	project_id = ""
	title = p_title
	fps = 24
	duration = 8.0
	loop = true
	interpolation = "linear"
	autokey = false
	snap = true
	sky_mode = "none"
	sky_hdri_path = ""
	sky_hdri_exposure = 1.0
	sky_hdri_rotation = 0.0
	_next_id = 1
	objects.clear()
	selected_id = ""
	selected_ids.clear()
	selected_part_object_id = ""
	selected_part_path = ""
	clear_model_templates()
	if material_system != null:
		material_system.clear_texture_cache()
	_clear_runtime()
	_ensure_player()
	_create_animation()
	animation_system.ensure_default_clip()
	var active: Animation = animation_system.active_animation()
	if active != null:
		animation = active
	_dirty = false
	if template == "study":
		_build_study()
	else:
		_build_blank()
	_loading = false
	_dirty = false
	_undo_stack.clear()
	_redo_stack.clear()
	dirty_changed.emit(false)
	history_changed.emit()
	scene_changed.emit()
	if selected_id != "":
		selection_changed.emit(selected_id)
	seek(0.0, true)

func load_project(data: Dictionary, p_project_dir: String = "") -> bool:
	## The version gate runs before `_loading`, before `_clear_runtime()` and
	## before any assignment, so a refused file leaves the live document alone.
	last_load_error = ""
	var raw_format: Variant = data.get("format", 1)
	var version := int(raw_format) if (raw_format is float or raw_format is int) else 1
	if version > FORMAT_VERSION:
		last_load_error = NEWER_FORMAT_ERROR
		return false
	if project_dir != p_project_dir:
		clear_model_templates()
		if material_system != null:
			material_system.clear_texture_cache()
	project_dir = p_project_dir
	_loading = true
	_clear_runtime()
	_ensure_player()
	_apply_data(data)
	_loading = false
	_dirty = false
	_undo_stack.clear()
	_redo_stack.clear()
	_history_marks = 0
	last_load_error = ""
	dirty_changed.emit(false)
	history_changed.emit()
	scene_changed.emit()
	sky_changed.emit()
	selection_changed.emit(selected_id)
	seek(current_time, true)
	return true

func to_data() -> Dictionary:
	var tracks: Array = []
	if animation != null:
		for ti in range(animation.get_track_count()):
			var track: Dictionary = {
				"path": str(animation.track_get_path(ti)),
				"type": animation.track_get_type(ti),
				"interpolation": animation.track_get_interpolation_type(ti),
				"keys": [],
			}
			for ki in range(animation.track_get_key_count(ti)):
				track["keys"].append({
					"t": float(animation.track_get_key_time(ti, ki)),
					"v": _value_to_json(animation.track_get_key_value(ti, ki)),
					"e": float(animation.track_get_key_transition(ti, ki)),
				})
			tracks.append(track)
	var json_objects: Array = []
	for obj in objects:
		json_objects.append(_object_to_json(obj))
	var anim_data: Dictionary = animation_system.to_data() if animation_system != null else {}
	var rig_data: Dictionary = rig_system.to_data() if rig_system != null else {}
	var media_data: Dictionary = media_system.to_data() if media_system != null else {}
	var material_data: Dictionary = material_system.to_data() if material_system != null else {}
	var physics_data: Dictionary = physics_system.to_data() if physics_system != null else {}
	var compositor_data: Dictionary = compositor.to_data() if compositor != null else {}
	var clips: Array = anim_data.get("clips", [])
	var data := {
		"format": FORMAT_VERSION,
		"title": title,
		"fps": fps,
		"duration": duration,
		"loop": loop,
		"interpolation": interpolation,
		"current_time": current_time,
		"selected_id": selected_id,
		"selected_ids": selected_ids.duplicate(),
		"selected_part_object_id": selected_part_object_id,
		"selected_part_path": selected_part_path,
		"autokey": autokey,
		"snap": snap,
		"sky": {
			"mode": sky_mode,
			"hdri_path": sky_hdri_path,
			"hdri_exposure": sky_hdri_exposure,
			"hdri_rotation": sky_hdri_rotation,
		},
		# Top-level mirrors keep older project readers and the atmosphere suite
		# able to read the active sky without walking the nested block.
		"sky_mode": sky_mode,
		"sky_hdri_path": sky_hdri_path,
		"sky_hdri_exposure": sky_hdri_exposure,
		"sky_hdri_rotation": sky_hdri_rotation,
		"objects": json_objects,
		"clips": clips,
		"layers": anim_data.get("layers", []),
		"graphs": anim_data.get("graphs", []),
		"next_graph_id": int(anim_data.get("next_graph_id", 1)),
		"rigs": rig_data.get("rigs", []),
		"media": media_data.get("media", {}),
		"materials": material_data.get("materials", []),
		"physics_world": physics_data.get("physics_world", {}),
		"physics_joints": physics_data.get("physics_joints", []),
		"compositor": compositor_data,
		"tracking": tracking_system.to_data() if tracking_system != null else {},
	}
	if anim_data.has("active_clip"):
		data["active_clip"] = anim_data["active_clip"]
	if anim_data.has("active_layer"):
		data["active_layer"] = anim_data["active_layer"]
	if clips.is_empty():
		# v1 bridge: single-clip projects keep the legacy mirror readable until
		# WS-A returns real clips. It disappears as soon as a clip exists.
		data["animation"] = {
			"name": ANIMATION_NAME,
			"length": duration,
			"loop": loop,
			"tracks": tracks,
		}
	return data

func _apply_data(data: Dictionary) -> void:
	title = str(data.get("title", "Untitled"))
	fps = int(data.get("fps", 24))
	duration = maxf(0.04, float(data.get("duration", 8.0)))
	loop = bool(data.get("loop", true))
	interpolation = str(data.get("interpolation", "linear"))
	autokey = bool(data.get("autokey", false))
	snap = bool(data.get("snap", true))
	var sky_data: Variant = data.get("sky", {})
	if sky_data is Dictionary:
		var s: Dictionary = sky_data
		sky_mode = str(s.get("mode", data.get("sky_mode", "studio")))
		sky_hdri_path = str(s.get("hdri_path", data.get("sky_hdri_path", "")))
		sky_hdri_exposure = clampf(float(s.get("hdri_exposure",
			data.get("sky_hdri_exposure", 1.0))), 0.05, 8.0)
		sky_hdri_rotation = float(s.get("hdri_rotation",
			data.get("sky_hdri_rotation", 0.0)))
	else:
		sky_mode = str(data.get("sky_mode", "studio"))
		sky_hdri_path = str(data.get("sky_hdri_path", ""))
		sky_hdri_exposure = clampf(float(data.get("sky_hdri_exposure", 1.0)), 0.05, 8.0)
		sky_hdri_rotation = float(data.get("sky_hdri_rotation", 0.0))
	if not sky_mode in SKY_MODES:
		sky_mode = "studio"
	current_time = clampf(float(data.get("current_time", 0.0)), 0.0, duration)
	selected_id = str(data.get("selected_id", ""))
	selected_ids.clear()
	var raw_sel_ids: Variant = data.get("selected_ids", [])
	if raw_sel_ids is Array:
		for raw_sid in raw_sel_ids:
			var sid := str(raw_sid)
			if sid != "" and not selected_ids.has(sid):
				selected_ids.append(sid)
	selected_part_object_id = str(data.get("selected_part_object_id", ""))
	selected_part_path = str(data.get("selected_part_path", ""))
	_next_id = 1
	# Materials must exist before objects spawn so the first frame resolves
	# every assignment instead of flashing legacy colours.
	if material_system != null:
		material_system.load_data(data)

	objects.clear()
	var raw_objects: Array = data.get("objects", [])
	for raw in raw_objects:
		if raw is Dictionary:
			var obj := _normalize_object(raw)
			objects.append(obj)
			_next_id = maxi(_next_id, int(obj["id"]) + 1)

	_create_animation()
	_preparse_imports()
	for obj in objects:
		_spawn_object(obj)
	_apply_object_hierarchy()

	var anim_data: Dictionary = data.get("animation", {})
	if not anim_data.is_empty():
		_load_animation_tracks(anim_data)
	# `data` is the project root, so it already carries the root "graphs" array.
	animation_system.load_data(data, nodes)
	rig_system.load_data(data, nodes)
	media_system.load_data(data, project_dir)
	if physics_system != null:
		physics_system.load_data(data)
	if compositor != null:
		compositor.load_data(data.get("compositor", {}))
	if tracking_system != null:
		var tracking_data: Variant = data.get("tracking", {})
		tracking_system.load_data(tracking_data if tracking_data is Dictionary else {})
	var active: Animation = animation_system.active_animation()
	if active != null:
		animation = active
	_refresh_animation()
	_ensure_valid_selection()
	# A saved part path can outlive the model it pointed at. Drop it silently
	# instead of selecting the import root's stale highlight.
	if selected_part_object_id == "" or selected_part_path == "" \
			or get_import_part_node(selected_part_object_id, selected_part_path) == null:
		selected_part_object_id = ""
		selected_part_path = ""
	_queue_all_object_ui_updates()

func _object_to_json(obj: Dictionary) -> Dictionary:
	var copy := obj.duplicate(true)
	copy["position"] = _value_to_json(obj.get("position", Vector3.ZERO))
	copy["rotation"] = _value_to_json(obj.get("rotation", Quaternion.IDENTITY))
	copy["scale"] = _value_to_json(obj.get("scale", Vector3.ONE))
	if copy.has("physics"):
		copy["physics"] = PhysicsSystemScript.physics_to_json(copy["physics"])
	if str(copy.get("kind", "")) == "particle" and copy.has("particle"):
		copy["particle"] = ParticleSystemScript.particle_to_json(copy["particle"])
	if str(copy.get("kind", "")) == "cloth" and copy.has("cloth"):
		copy["cloth"] = ClothSystemScript.cloth_to_json(copy["cloth"])
	if str(copy.get("kind", "")) == "editable_mesh" and copy.has("editable_mesh"):
		copy["editable_mesh"] = EditableMeshScript.to_json(copy["editable_mesh"])
	if copy.has("part_transforms"):
		copy["part_transforms"] = _part_transforms_to_json(copy["part_transforms"])
	return copy

func _normalize_object(raw: Dictionary) -> Dictionary:
	var kind := str(raw.get("kind", "mesh"))
	var obj := _base_object(str(raw.get("id", str(_next_id * 7))), str(raw.get("name", "Object")), kind)
	obj["parent_id"] = str(raw.get("parent_id", ""))
	var aloop := str(raw.get("anim_loop", "none"))
	obj["anim_loop"] = aloop if aloop in ["none", "repeat", "ping_pong"] else "none"
	obj["primitive"] = str(raw.get("primitive", "box"))
	obj["visible"] = bool(raw.get("visible", true))
	obj["position"] = _json_to_vec3(raw.get("position", [0, 0, 0]))
	obj["rotation"] = _json_to_quat(raw.get("rotation", [0, 0, 0, 1]))
	obj["scale"] = _safe_scale(_json_to_vec3(raw.get("scale", [1, 1, 1])))
	obj["color"] = str(raw.get("color", "#A8A8A8"))
	obj["roughness"] = clampf(float(raw.get("roughness", 0.48)), 0.0, 1.0)
	obj["metallic"] = clampf(float(raw.get("metallic", 0.0)), 0.0, 1.0)
	obj["light_type"] = str(raw.get("light_type", "directional"))
	obj["light_energy"] = float(raw.get("light_energy", 1.2))
	obj["light_color"] = str(raw.get("light_color", "#F0F0F0"))
	obj["light_range"] = float(raw.get("light_range", 8.0))
	obj["light_attenuation"] = clampf(float(raw.get("light_attenuation", 2.0)), 0.25, 4.0)
	obj["light_spot_angle"] = clampf(float(raw.get("light_spot_angle", 38.0)), 5.0, 85.0)
	obj["light_spot_attenuation"] = clampf(float(raw.get("light_spot_attenuation", 1.2)), 0.1, 4.0)
	obj["light_area_width"] = clampf(float(raw.get("light_area_width", 1.8)), 0.2, 8.0)
	obj["light_area_height"] = clampf(float(raw.get("light_area_height", 1.2)), 0.2, 8.0)
	obj["light_shadow"] = bool(raw.get("light_shadow", true))
	obj["light_shadow_opacity"] = clampf(float(raw.get("light_shadow_opacity", 1.0)), 0.0, 1.0)
	obj["light_volumetric"] = clampf(float(raw.get("light_volumetric", 1.0)), 0.0, 16.0)
	obj["text_content"] = str(raw.get("text_content", "Prodot"))
	obj["text_depth"] = clampf(float(raw.get("text_depth", 0.14)), 0.01, 1.5)
	obj["text_size"] = clampf(float(raw.get("text_size", 0.48)), 0.1, 4.0)
	obj["text_align"] = clampi(int(raw.get("text_align", 1)), 0, 2)
	obj["text_billboard"] = clampi(int(raw.get("text_billboard", 0)), 0, 2)
	obj["text_outline"] = clampi(int(raw.get("text_outline", 4)), 0, 24)
	obj["camera_fov"] = float(raw.get("camera_fov", 45.0))
	CameraDofScript.normalize(raw, obj)
	obj["model"] = str(raw.get("model", ""))
	obj["part_visibility"] = _normalize_part_visibility(raw.get("part_visibility", {}))
	obj["part_transforms"] = _normalize_part_transforms(raw.get("part_transforms", {}))
	obj["material_id"] = str(raw.get("material_id", "")) if raw.get("material_id", "") is String else ""
	obj["part_materials"] = _normalize_assignment_map(raw.get("part_materials", {}))
	obj["part_surface_materials"] = _normalize_assignment_map(raw.get("part_surface_materials", {}))
	if raw.has("physics"):
		obj["physics"] = PhysicsSystemScript.normalize_physics(raw.get("physics", {}))
	if kind == "particle":
		obj["particle"] = ParticleSystemScript.normalize_particle(raw.get("particle", {}))
	if kind == "cloth":
		obj["cloth"] = ClothSystemScript.normalize_cloth(raw.get("cloth", {}))
	if kind == "force_field":
		obj["force_field"] = PhysicsSystemScript.normalize_force_field(raw.get("force_field", {}))
	if kind == "editable_mesh":
		obj["editable_mesh"] = EditableMeshScript.normalize(raw.get("editable_mesh", {}))
	return obj


func _normalize_assignment_map(raw: Variant) -> Dictionary:
	var result := {}
	if not (raw is Dictionary):
		return result
	for key in raw.keys():
		if not (key is String):
			continue
		var value: Variant = raw[key]
		if not (value is String) or str(value) == "":
			continue
		result[str(key)] = str(value)
	return result


func _normalize_part_visibility(raw: Variant) -> Dictionary:
	var result := {}
	if not (raw is Dictionary):
		return result
	for key in raw.keys():
		var value: Variant = raw[key]
		if not (key is String):
			continue
		if not (value is bool):
			continue
		result[key] = value
	return result


## Imported empty parts carry their own local transform overrides. The record
## stays runtime-typed (Vector3/Quaternion) like every other object field;
## `_object_to_json` is the one place that turns it into JSON arrays.
func _normalize_part_transforms(raw: Variant) -> Dictionary:
	var result := {}
	if not (raw is Dictionary):
		return result
	for key in raw.keys():
		if not (key is String):
			continue
		var value: Variant = raw[key]
		if not (value is Dictionary):
			continue
		result[str(key)] = {
			"position": _json_to_vec3(value.get("position", [0, 0, 0])),
			"rotation": _json_to_quat(value.get("rotation", [0, 0, 0, 1])),
			"scale": _json_to_vec3(value.get("scale", [1, 1, 1])),
		}
	return result


func _part_transforms_to_json(raw: Variant) -> Dictionary:
	var result := {}
	if not (raw is Dictionary):
		return result
	for key in raw.keys():
		var value: Variant = raw[key]
		if not (value is Dictionary):
			continue
		result[str(key)] = {
			"position": _value_to_json(value.get("position", Vector3.ZERO)),
			"rotation": _value_to_json(value.get("rotation", Quaternion.IDENTITY)),
			"scale": _value_to_json(value.get("scale", Vector3.ONE)),
		}
	return result


func _base_object(id: String, p_name: String, kind: String) -> Dictionary:
	return {
		"id": id,
		"name": p_name,
		"kind": kind,
		"parent_id": "",
		"anim_loop": "none",
		"primitive": "box",
		"visible": true,
		"position": Vector3.ZERO,
		"rotation": Quaternion.IDENTITY,
		"scale": Vector3.ONE,
		"color": "#A8A8A8",
		"roughness": 0.48,
		"metallic": 0.0,
		"light_type": "directional",
		"light_energy": 1.2,
		"light_color": "#F0F0F0",
		"light_range": 8.0,
		"light_attenuation": 2.0,
		"light_spot_angle": 38.0,
		"light_spot_attenuation": 1.2,
		"light_area_width": 1.8,
		"light_area_height": 1.2,
		"light_shadow": true,
		"light_shadow_opacity": 1.0,
		"light_volumetric": 1.0,
		"text_content": "Prodot",
		"text_depth": 0.14,
		"text_size": 0.48,
		"text_align": 1,
		"text_billboard": 0,
		"text_outline": 4,
		"camera_fov": 45.0,
		"dof_enabled": false,
		"dof_focus_distance": 3.0,
		"dof_fstop": 2.8,
		"dof_focus_target": "",
		"model": "",
		"part_visibility": {},
		"part_transforms": {},
		"material_id": "",
		"part_materials": {},
		"part_surface_materials": {},
		"physics": PhysicsSystemScript.default_physics(),
	}

func _build_blank() -> void:
	# A blank project is dark: no lights and a black world (sky_mode "none"),
	# so the render shows nothing until the user places a light, exactly like
	# an empty Godot scene with no WorldEnvironment light. Preview mode keeps
	# its editing headlight, which is not part of the scene or the render.
	_add_camera_data("Main Camera", Vector3(4.0, 3.15, 5.2), Vector3(0.0, 0.65, 0.0), false)
	var cube := _add_primitive_data("Cube", "box", Vector3(0.0, 0.5, 0.0), false)
	selected_id = str(cube["id"])
	selected_ids = [selected_id]
	_add_default_keys_for_cube(str(cube["id"]))
	_sync_sun_sky_mode()

func _build_study() -> void:
	_add_camera_data("Main Camera", Vector3(5.2, 3.5, 6.4), Vector3(0.0, 0.8, 0.0), false)
	# Three-point studio lighting with neutral white lights: a key with real
	# soft shadows, a fill to keep the shadow side readable, and a rim for
	# separation. The starter scene is a graphite sculpture, not a colour demo.
	var key := _add_light_data("Key Light", "directional", Vector3(0.0, 5.0, 0.0), Vector3(-42, -34, 0), false)
	key["light_energy"] = 1.8
	key["light_color"] = "#F2F2F2"
	_spawn_refresh(str(key["id"]))
	var fill := _add_light_data("Fill Light", "omni", Vector3(3.1, 2.1, 2.7), Vector3.ZERO, false)
	fill["light_energy"] = 0.5
	fill["light_color"] = "#D0D0D0"
	fill["light_range"] = 9.0
	fill["light_shadow"] = false
	_spawn_refresh(str(fill["id"]))
	var rim := _add_light_data("Rim Light", "omni", Vector3(-2.4, 2.7, -2.2), Vector3.ZERO, false)
	rim["light_energy"] = 1.2
	rim["light_color"] = "#E6E6E6"
	rim["light_shadow"] = false
	_spawn_refresh(str(rim["id"]))
	var sphere := _add_primitive_data("Form", "sphere", Vector3(0.0, 1.0, 0.0), false)
	sphere["color"] = "#B8B8B8"
	sphere["roughness"] = 0.38
	_spawn_refresh(str(sphere["id"]))
	var ring := _add_primitive_data("Orbit", "torus", Vector3(0.0, 1.15, 0.0), false)
	ring["color"] = "#D8D8D8"
	ring["rotation"] = Quaternion(Vector3.RIGHT, deg_to_rad(62.0))
	ring["scale"] = Vector3(1.5, 1.5, 1.5)
	_spawn_refresh(str(ring["id"]))
	var base := _add_primitive_data("Base", "cylinder", Vector3(0.0, 0.14, 0.0), false)
	base["color"] = "#2E2E2E"
	base["scale"] = Vector3(2.05, 0.28, 2.05)
	base["roughness"] = 0.68
	_spawn_refresh(str(base["id"]))
	selected_id = str(ring["id"])
	selected_ids = [selected_id]
	_animate_study(str(ring["id"]), str(sphere["id"]))

func _animate_study(ring_id: String, sphere_id: String) -> void:
	# A restrained six second loop that immediately demonstrates the animation
	# pipeline without turning the starter scene into a game demo.
	duration = 6.0
	animation.length = duration
	var st := _ensure_track(ring_id, "rotation")
	animation.rotation_track_insert_key(st, 0.0, Quaternion(Vector3.RIGHT, deg_to_rad(62.0)))
	animation.rotation_track_insert_key(st, 3.0, Quaternion(Vector3.RIGHT, deg_to_rad(62.0)) * Quaternion(Vector3.UP, deg_to_rad(180.0)))
	animation.rotation_track_insert_key(st, 6.0, Quaternion(Vector3.RIGHT, deg_to_rad(62.0)) * Quaternion(Vector3.UP, deg_to_rad(360.0)))
	var pt := _ensure_track(sphere_id, "position")
	animation.position_track_insert_key(pt, 0.0, Vector3(0, 1.0, 0))
	animation.position_track_insert_key(pt, 1.5, Vector3(0, 1.22, 0))
	animation.position_track_insert_key(pt, 3.0, Vector3(0, 1.0, 0))
	animation.position_track_insert_key(pt, 4.5, Vector3(0, 1.22, 0))
	animation.position_track_insert_key(pt, 6.0, Vector3(0, 1.0, 0))
	# Cubic interpolation gives the bob a natural pause at each extreme. The
	# speed graph plots this track straight from the animation resource, so
	# the starter scene and the graph agree by construction.
	animation.track_set_interpolation_type(pt, Animation.INTERPOLATION_CUBIC)
	animation.loop_mode = Animation.LOOP_LINEAR
	_refresh_animation()

func _add_default_keys_for_cube(id: String) -> void:
	# No keys by default. The cube stays a clean, editable base pose.
	pass

func _queue_all_object_ui_updates() -> void:
	for obj in objects:
		object_changed.emit(str(obj["id"]))

func _ensure_valid_selection() -> void:
	var valid_ids: Array[String] = []
	for sid in selected_ids:
		if sid != "" and nodes.has(sid) and not valid_ids.has(sid):
			valid_ids.append(sid)
	selected_ids = valid_ids
	if selected_id != "" and not nodes.has(selected_id):
		selected_id = ""
	if selected_id == "" and not selected_ids.is_empty():
		selected_id = selected_ids[selected_ids.size() - 1]
	if selected_id == "" and not objects.is_empty():
		for obj in objects:
			if str(obj.get("kind", "")) != "camera":
				selected_id = str(obj["id"])
				break
		if selected_id == "":
			selected_id = str(objects[0]["id"])
	if selected_id != "" and not selected_ids.has(selected_id):
		selected_ids = [selected_id]


func _apply_object_hierarchy() -> void:
	for obj in objects:
		var id := str(obj.get("id", ""))
		var pid := str(obj.get("parent_id", ""))
		var node: Node3D = nodes.get(id) as Node3D
		if node == null:
			continue
		var target_parent: Node = self
		if pid != "" and pid != id and nodes.has(pid) and not _would_cycle_parent(id, pid):
			target_parent = nodes[pid] as Node3D
		else:
			obj["parent_id"] = ""
		if node.get_parent() != target_parent:
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			target_parent.add_child(node)
			node.position = _as_vec3(obj.get("position", Vector3.ZERO))
			node.quaternion = _as_quat(obj.get("rotation", Quaternion.IDENTITY))
			node.scale = _as_vec3(obj.get("scale", Vector3.ONE))


func _would_cycle_parent(child_id: String, candidate_parent_id: String) -> bool:
	var cur := candidate_parent_id
	var guard := 0
	while cur != "" and guard < 64:
		if cur == child_id:
			return true
		var obj := get_object(cur)
		if obj.is_empty():
			break
		cur = str(obj.get("parent_id", ""))
		guard += 1
	return false

# -------------------------------------------------------------------------
# Runtime scene construction
# -------------------------------------------------------------------------

func _clear_runtime() -> void:
	# Subsystems are RefCounted owners of data, not scene children. Reset them
	# before the runtime nodes disappear; never free them here.
	if animation_system != null:
		animation_system.reset()
	if media_system != null:
		media_system.reset()
	if rig_system != null:
		rig_system.reset()
	if material_system != null:
		material_system.reset()
	if physics_system != null:
		physics_system.reset()
	if particle_system != null:
		particle_system.reset()
	if cloth_system != null:
		cloth_system.reset()
	if compositor != null:
		compositor.reset()
	if tracking_system != null:
		tracking_system.reset()
	for child in get_children():
		remove_child(child)
		child.queue_free()
	nodes.clear()
	anim_player = null
	animation = null

func _create_animation() -> void:
	_ensure_player()
	if anim_player.has_animation_library(""):
		anim_player.remove_animation_library("")
	animation = Animation.new()
	animation.length = duration
	animation.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
	var library := AnimationLibrary.new()
	library.add_animation(ANIMATION_NAME, animation)
	anim_player.add_animation_library("", library)
	anim_player.play(ANIMATION_NAME)
	anim_player.pause()
	anim_player.seek(0.0, true)

func _spawn_object(obj: Dictionary) -> void:
	var id := str(obj["id"])
	var node := Node3D.new()
	node.name = "Object_" + id
	node.position = _as_vec3(obj.get("position", Vector3.ZERO))
	node.quaternion = _as_quat(obj.get("rotation", Quaternion.IDENTITY))
	node.scale = _safe_scale(_as_vec3(obj.get("scale", Vector3.ONE)))
	node.visible = bool(obj.get("visible", true))
	node.set_meta("kinema_id", id)
	add_child(node)
	nodes[id] = node
	var kind := str(obj.get("kind", "mesh"))
	match kind:
		"mesh":
			_build_mesh_visual(node, obj)
		"editable_mesh":
			_build_editable_mesh_visual(node, obj)
		"group":
			_add_marker(node, _make_empty_marker())
		"particle":
			if particle_system != null:
				particle_system.build_emitter_node(obj, node)
			_add_marker(node, _make_empty_marker())
		"cloth":
			if cloth_system != null:
				cloth_system.build_cloth_node(obj, node)
		"force_field":
			_add_marker(node, _make_empty_marker())
		"camera":
			_build_camera_visual(node, obj)
		"light":
			_build_light_visual(node, obj)
		"text":
			_build_text_visual(node, obj)
		"text3d":
			_build_text3d_visual(node, obj)
		"empty":
			_build_empty_visual(node, obj)
		"import":
			_build_import_visual(node, obj)
		_:
			_build_mesh_visual(node, obj)
	if kind == "import":
		# Reapply the saved overrides after the model loads, on fresh imports and
		# on project load / undo alike.
		_apply_import_part_visibility(node, obj)
		_apply_import_part_transforms(node, obj)
	if kind == "light":
		_sync_sun_sky_mode()
	if rig_system != null:
		rig_system.on_object_spawned(obj, node)
	if material_system != null:
		material_system.apply_object(id)
	object_spawned.emit(id, node)

func _spawn_refresh(id: String) -> void:
	var obj := get_object(id)
	if obj.is_empty():
		return
	var node: Node3D = nodes.get(id)
	if node == null:
		return
	node.position = _as_vec3(obj.get("position", Vector3.ZERO))
	node.quaternion = _as_quat(obj.get("rotation", Quaternion.IDENTITY))
	node.scale = _safe_scale(_as_vec3(obj.get("scale", Vector3.ONE)))
	_apply_visual_properties(node, obj)

func _build_mesh_visual(node: Node3D, obj: Dictionary) -> void:
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "Mesh"
	var prim := str(obj.get("primitive", "box"))
	mesh_instance.mesh = _make_primitive(prim)
	var material := StandardMaterial3D.new()
	material.albedo_color = _hex_color(str(obj.get("color", "#AAB2BF")))
	material.roughness = clampf(float(obj.get("roughness", 0.48)), 0.0, 1.0)
	material.metallic = clampf(float(obj.get("metallic", 0.0)), 0.0, 1.0)
	material.metallic_specular = 0.5
	material.rim_enabled = false
	if prim == "plane":
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh_instance.material_override = material
	node.add_child(mesh_instance)


func _build_editable_mesh_visual(node: Node3D, obj: Dictionary) -> void:
	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = "Mesh"
	mesh_instance.mesh = EditableMeshScript.to_array_mesh(obj.get("editable_mesh", {}))
	var material := StandardMaterial3D.new()
	material.albedo_color = _hex_color(str(obj.get("color", "#AAB2BF")))
	material.roughness = clampf(float(obj.get("roughness", 0.48)), 0.0, 1.0)
	material.metallic = clampf(float(obj.get("metallic", 0.0)), 0.0, 1.0)
	material.metallic_specular = 0.5
	material.rim_enabled = false
	mesh_instance.material_override = material
	node.add_child(mesh_instance)

func _build_camera_visual(node: Node3D, obj: Dictionary) -> void:
	var camera := Camera3D.new()
	camera.name = "Camera"
	camera.fov = clampf(float(obj.get("camera_fov", 45.0)), 1.0, 170.0)
	camera.near = 0.05
	camera.far = 500.0
	node.add_child(camera)
	_add_marker(node, _make_camera_marker())

func _build_light_visual(node: Node3D, obj: Dictionary) -> void:
	var light_type := str(obj.get("light_type", "directional"))
	var light: Light3D
	if light_type == "omni":
		var omni := OmniLight3D.new()
		omni.omni_range = float(obj.get("light_range", 8.0))
		omni.omni_attenuation = clampf(float(obj.get("light_attenuation", 2.0)), 0.25, 4.0)
		omni.omni_shadow_mode = OmniLight3D.SHADOW_CUBE
		omni.light_size = 0.12
		light = omni
	elif light_type == "spot":
		var spot := SpotLight3D.new()
		spot.spot_range = float(obj.get("light_range", 10.0))
		spot.spot_attenuation = clampf(float(obj.get("light_attenuation", 2.0)), 0.25, 4.0)
		spot.spot_angle = clampf(float(obj.get("light_spot_angle", 38.0)), 5.0, 85.0)
		spot.spot_angle_attenuation = clampf(float(obj.get("light_spot_attenuation", 1.2)), 0.1, 4.0)
		spot.light_size = 0.14
		light = spot
	elif light_type == "area":
		var area := SpotLight3D.new()
		var w := clampf(float(obj.get("light_area_width", 1.8)), 0.2, 8.0)
		var h := clampf(float(obj.get("light_area_height", 1.2)), 0.2, 8.0)
		area.spot_range = float(obj.get("light_range", 12.0))
		area.spot_attenuation = clampf(float(obj.get("light_attenuation", 1.6)), 0.25, 4.0)
		area.spot_angle = 82.0
		area.spot_angle_attenuation = 1.75
		area.light_size = clampf((w + h) * 0.32, 0.25, 2.5)
		light = area
	else:
		var directional := DirectionalLight3D.new()
		light = directional
	light.name = "Light"
	light.light_energy = float(obj.get("light_energy", 1.2))
	light.light_color = _hex_color(str(obj.get("light_color", "#F0F0F0")))
	light.light_volumetric_fog_energy = clampf(float(obj.get("light_volumetric", 1.0)), 0.0, 16.0)
	# Godot's per-type specular defaults: 1.0 for the sun, 0.5 for local lights.
	light.light_specular = 1.0 if light is DirectionalLight3D else 0.5
	# Scene lights never light editor-only geometry (markers, gizmo). A light's
	# own marker sits inside it and would otherwise flare to white.
	light.light_cull_mask = Gfx.SCENE_LAYERS
	_configure_shadows(light, obj)
	node.add_child(light)
	_add_marker(node, _make_light_marker(light_type))


func _build_text_visual(node: Node3D, obj: Dictionary) -> void:
	var lbl := Label3D.new()
	lbl.name = "Label"
	_sync_label3d(lbl, obj)
	node.add_child(lbl)


func _build_text3d_visual(node: Node3D, obj: Dictionary) -> void:
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	var tm := TextMesh.new()
	mi.mesh = tm
	var material := StandardMaterial3D.new()
	material.albedo_color = _hex_color(str(obj.get("color", "#D6DCE4")))
	material.roughness = clampf(float(obj.get("roughness", 0.35)), 0.0, 1.0)
	material.metallic = clampf(float(obj.get("metallic", 0.1)), 0.0, 1.0)
	material.metallic_specular = 0.55
	material.rim_enabled = false
	mi.material_override = material
	_sync_textmesh(tm, obj)
	node.add_child(mi)


func _sync_label3d(lbl: Label3D, obj: Dictionary) -> void:
	lbl.text = str(obj.get("text_content", "Prodot"))
	lbl.font = Kit.font_medium if Kit != null and Kit.font_medium != null else ThemeDB.fallback_font
	lbl.font_size = 72
	lbl.pixel_size = 0.006 * (clampf(float(obj.get("text_size", 0.48)), 0.1, 4.0) / 0.48)
	lbl.modulate = _hex_color(str(obj.get("color", "#F2F4F8")))
	lbl.outline_size = clampi(int(obj.get("text_outline", 4)), 0, 24)
	lbl.outline_modulate = Color(0.02, 0.02, 0.03, 0.85)
	lbl.horizontal_alignment = clampi(int(obj.get("text_align", 1)), 0, 2) as HorizontalAlignment
	match clampi(int(obj.get("text_billboard", 0)), 0, 2):
		1: lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		2: lbl.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
		_: lbl.billboard = BaseMaterial3D.BILLBOARD_DISABLED


func _sync_textmesh(tm: TextMesh, obj: Dictionary) -> void:
	tm.text = str(obj.get("text_content", "Prodot"))
	tm.font = Kit.font_semibold if Kit != null and Kit.font_semibold != null else ThemeDB.fallback_font
	tm.font_size = 96
	tm.pixel_size = 0.005 * (clampf(float(obj.get("text_size", 0.48)), 0.1, 4.0) / 0.48)
	tm.depth = clampf(float(obj.get("text_depth", 0.14)), 0.01, 1.5)
	tm.curve_step = 0.5
	tm.horizontal_alignment = clampi(int(obj.get("text_align", 1)), 0, 2) as HorizontalAlignment

func _build_empty_visual(node: Node3D, _obj: Dictionary) -> void:
	# An empty is a real axis triad at the object origin, not a flat dashed
	# icon. It lives under the object node so moving or keying the object moves
	# the triad with it.
	_add_marker(node, _make_empty_marker())

func refresh_light_shadows() -> void:
	for obj in objects:
		if str(obj.get("kind", "")) != "light":
			continue
		var id := str(obj.get("id", ""))
		var node: Node3D = nodes.get(id) as Node3D
		if node == null or not is_instance_valid(node):
			continue
		var light := node.get_node_or_null("Light") as Light3D
		if light != null:
			_configure_shadows(light, obj)


func _configure_shadows(light: Light3D, obj: Dictionary = {}, profile: Dictionary = {}) -> void:
	## Shadow quality is driven by the graphics preferences. Directional lights
	## get cascaded splits, a filtered soft edge and a physical angular size so
	## the PCSS path produces real penumbrae instead of a hard cutout. The
	## document's `light_shadow` flag is honoured here so a fill light can stay
	## honest about not casting. `profile` is the effective, platform-clamped
	## profile; when omitted it is resolved for the running backend.
	if light == null:
		return
	var effective: Dictionary = profile if not profile.is_empty() else Gfx.safe_forward_plus_profile()
	light.shadow_enabled = bool(obj.get("light_shadow", true))
	light.shadow_opacity = clampf(float(obj.get("light_shadow_opacity", 1.0)), 0.0, 1.0)
	# Bias values are Godot's per-type defaults. The old sun bias (0.012 and
	# normal bias 0.42) was a fraction of Godot's and drew shadow acne, fine
	# diagonal stripes, over every lit surface.
	light.shadow_bias = 0.1
	light.shadow_normal_bias = 1.0
	light.shadow_blur = 1.0
	if light is DirectionalLight3D:
		var sun := light as DirectionalLight3D
		sun.shadow_normal_bias = 2.0
		# The real sun's angular diameter, so PCSS gives natural penumbrae.
		sun.light_angular_distance = 0.5
		sun.directional_shadow_max_distance = float(effective.get("shadow_distance", Gfx.shadow_distance))
		sun.directional_shadow_blend_splits = true
		sun.directional_shadow_fade_start = 0.8
		sun.directional_shadow_pancake_size = 20.0
		match int(effective.get("shadow_splits", Gfx.shadow_splits)):
			1:
				sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
			3, 4:
				sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
			_:
				sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	elif light is OmniLight3D:
		var omni := light as OmniLight3D
		omni.shadow_bias = 0.1
		omni.shadow_normal_bias = 1.0
	elif light is SpotLight3D:
		var spot := light as SpotLight3D
		spot.shadow_bias = 0.03
		spot.shadow_normal_bias = 1.0
		# See Gfx.spot_lights_feed_gi: BAKE_DISABLED keeps the light out of
		# SDFGI and VoxelGI light injection on phones, where those passes hung
		# Mali GPUs.
		var feeds_gi := bool(effective.get("spot_gi", Gfx.spot_lights_feed_gi()))
		spot.light_bake_mode = Light3D.BAKE_DYNAMIC if feeds_gi else Light3D.BAKE_DISABLED

## One device-log line per scene light (type, shadow, GI bake mode, range,
## angle, size), written when live render starts so a crash log shows the
## exact lights the GPU was drawing.
func describe_lights() -> String:
	var parts := PackedStringArray()
	for id in nodes.keys():
		var node: Node3D = nodes[id]
		if node == null:
			continue
		var light := node.get_node_or_null("Light") as Light3D
		if light == null:
			continue
		var kind := "sun" if light is DirectionalLight3D else ("omni" if light is OmniLight3D else "spot")
		var line := "%s(shadow=%s bake=%d energy=%.2f size=%.2f visible=%s" % [kind, str(light.shadow_enabled), int(light.light_bake_mode), light.light_energy, light.light_size, str(light.is_visible_in_tree())]
		if light is SpotLight3D:
			var spot := light as SpotLight3D
			line += " range=%.2f angle=%.1f angle_att=%.2f att=%.2f" % [spot.spot_range, spot.spot_angle, spot.spot_angle_attenuation, spot.spot_attenuation]
		elif light is OmniLight3D:
			line += " range=%.2f" % (light as OmniLight3D).omni_range
		parts.append(line + ")")
	return "Prodot lights [%d]: %s" % [parts.size(), ", ".join(parts)]

func apply_graphics(platform: String = "", actual_method: String = "") -> void:
	var profile: Dictionary = Gfx.safe_forward_plus_profile()
	if platform != "":
		profile = Gfx.safe_forward_plus_profile(platform, actual_method)
		profile["spot_gi"] = Gfx.spot_lights_feed_gi(platform, actual_method)
	for id in nodes.keys():
		var node: Node3D = nodes[id]
		if node == null:
			continue
		var light := node.get_node_or_null("Light") as Light3D
		if light != null:
			_configure_shadows(light, get_object(str(id)), profile)
	_sync_sun_sky_mode()

## Exactly one visible directional light feeds the procedural sky. The first
## in document order with positive energy owns SKY_MODE_LIGHT_AND_SKY; every
## other directional light is scene-only, so no second disc can appear and the
## disc disappears when no directional light contributes.
func _sync_sun_sky_mode() -> void:
	var assigned := false
	for obj in objects:
		if str(obj.get("kind", "")) != "light":
			continue
		if str(obj.get("light_type", "")) != "directional":
			continue
		var node: Node3D = nodes.get(str(obj.get("id", "")))
		if node == null:
			continue
		var light := node.get_node_or_null("Light") as DirectionalLight3D
		if light == null:
			continue
		var visible := bool(obj.get("visible", true))
		var energy := float(obj.get("light_energy", 1.2))
		if not assigned and visible and energy > 0.0:
			light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_AND_SKY
			assigned = true
		else:
			light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY

## A project with several imported models parses them in parallel on the
## worker pool before spawning; each spawn then claims its parsed scene.
func _preparse_imports() -> void:
	if project_dir == "" or not is_instance_valid(Store):
		return
	var paths := PackedStringArray()
	for obj in objects:
		if str(obj.get("kind", "")) != "import":
			continue
		var rel := str(obj.get("model", ""))
		if rel != "" and _model_template(project_dir.path_join(rel)) == null:
			paths.append(project_dir.path_join(rel))
	if paths.size() >= 2:
		Store.preparse_models(paths)


func _build_import_visual(node: Node3D, obj: Dictionary) -> void:
	var rel := str(obj.get("model", ""))
	var path := project_dir.path_join(rel) if rel != "" else ""
	var generated: Node = null
	# Undo, redo and every other rebuild reuse the pristine copy kept from
	# the first build: re-reading a large model (textures, LODs) on each undo
	# froze the app for seconds on a phone.
	var template := _model_template(path)
	if template != null:
		generated = template.duplicate()
		_sanitize_imported_cameras(generated)
		generated.name = "Model"
		node.add_child(generated)
		return
	# The import (or the parallel pre-parse) already parsed this file once;
	# claim that scene instead of parsing it again.
	if path != "" and is_instance_valid(Store):
		generated = Store.take_parsed(path)
	var claimed := generated != null
	if generated == null and path != "" and FileAccess.file_exists(path):
		var ext := path.get_extension().to_lower()
		if ext == "obj":
			generated = ObjImporter.new().build(path)
		elif ext == "fbx":
			generated = _load_fbx_scene(path)
		elif ext == "tscn" or ext == "scn":
			generated = _load_packed_scene(path)
		else:
			var gltf := GLTFDocument.new()
			var state := GLTFState.new()
			var err := gltf.append_from_file(path, state)
			if err == OK:
				generated = gltf.generate_scene(state)
	if generated == null:
		var board := MeshInstance3D.new()
		board.name = "MissingModel"
		var mesh := BoxMesh.new()
		mesh.size = Vector3(0.6, 0.6, 0.6)
		board.mesh = mesh
		var material := StandardMaterial3D.new()
		material.albedo_color = Color(0.22, 0.22, 0.22)
		board.material_override = material
		node.add_child(board)
		push_warning("Prodot Studio: could not load imported model '%s'." % rel)
		return
	if not claimed and not (path.get_extension().to_lower() in ["tscn", "scn"]):
		Store.add_mesh_lods(generated)
	_store_model_template(path, generated)
	_sanitize_imported_cameras(generated)
	generated.name = "Model"
	node.add_child(generated)


## Pristine parsed models, one per file, kept outside the tree for the whole
## session of a project. A duplicate shares the meshes, skins and textures
## (nothing edits those in place: materials, part transforms and poses are
## all set on the duplicated nodes), so a rebuild costs a node copy instead
## of a parse. A file changed on disk (same name re-imported) is re-parsed.
var _model_templates: Dictionary = {}


func _model_template(path: String) -> Node:
	if path == "" or not _model_templates.has(path):
		return null
	var entry: Dictionary = _model_templates[path]
	var node: Node = entry.get("node")
	if node == null or not is_instance_valid(node) \
			or int(entry.get("mtime", -1)) != int(FileAccess.get_modified_time(path)):
		_drop_model_template(path)
		return null
	return node


func _store_model_template(path: String, generated: Node) -> void:
	if path == "" or generated == null:
		return
	_drop_model_template(path)
	_model_templates[path] = {
		"node": generated.duplicate(),
		"mtime": int(FileAccess.get_modified_time(path)),
	}


func _drop_model_template(path: String) -> void:
	if not _model_templates.has(path):
		return
	var node: Node = (_model_templates[path] as Dictionary).get("node")
	_model_templates.erase(path)
	if node != null and is_instance_valid(node):
		node.free()


func clear_model_templates() -> void:
	for path in _model_templates.keys():
		_drop_model_template(str(path))


func has_model_template(path: String) -> bool:
	return _model_template(path) != null


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		clear_model_templates()


func _load_fbx_scene(path: String) -> Node:
	if not ClassDB.class_exists(&"FBXDocument") or not ClassDB.class_exists(&"FBXState"):
		return null
	var fbx: Variant = ClassDB.instantiate(&"FBXDocument")
	var state: Variant = ClassDB.instantiate(&"FBXState")
	if fbx == null or state == null:
		return null
	var err: int = fbx.append_from_file(path, state)
	if err != OK:
		return null
	return fbx.generate_scene(state)


func _load_packed_scene(path: String) -> Node3D:
	var res: Resource = ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
	if not (res is PackedScene):
		return null
	var instance: Node = (res as PackedScene).instantiate()
	if instance == null:
		return null
	if instance is Node3D:
		return instance as Node3D
	var wrapper := Node3D.new()
	wrapper.add_child(instance)
	return wrapper


func _sanitize_imported_cameras(root: Node) -> void:
	if root is Camera3D:
		(root as Camera3D).current = false
	for child in root.get_children():
		_sanitize_imported_cameras(child)

func _add_marker(node: Node3D, parts: Array) -> MeshInstance3D:
	# A marker is one shaded MeshInstance3D named "Marker" so it keeps the
	# document's existing bounds contract (marker geometry never inflates the
	# object AABB) while still reading as a solid camera, light or empty.
	var mesh := ArrayMesh.new()
	var colors: Array = []
	for part in parts:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		st.append_from(part["mesh"] as Mesh, 0, part["transform"] as Transform3D)
		st.generate_normals()
		st.set_material(_marker_material(part["color"] as Color))
		st.commit(mesh)
		colors.append(part["color"])
	var marker := MeshInstance3D.new()
	marker.name = "Marker"
	marker.add_to_group("kinema_editor_only")
	marker.mesh = mesh
	_mark_editor_only(marker)
	for surface in range(mesh.get_surface_count()):
		var material := _marker_material(colors[surface] as Color)
		marker.set_surface_override_material(surface, material)
	marker.set_meta("kinema_marker_colors", colors)
	node.add_child(marker)
	return marker

func _marker_part(mesh: Mesh, transform: Transform3D, color: Color) -> Dictionary:
	return {"mesh": mesh, "transform": transform, "color": color}

## Editor-only geometry lives on Gfx.EDITOR_LAYER, is invisible to SDFGI and
## VoxelGI, casts no shadow and is skipped by reflection probes, so markers
## and the gizmo can never tint the lighting or reflections of the scene.
static func _mark_editor_only(instance: GeometryInstance3D) -> void:
	instance.layers = Gfx.EDITOR_LAYER
	instance.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.ignore_occlusion_culling = true

## Marker surfaces draw in the transparent pass (alpha mode, opaque colour,
## depth written) so screen-space reflections, which read the opaque pass,
## never mirror a marker. A little emission keeps them readable in a dark
## world; the editor's chrome light (EditorView) gives them their shading.
func _marker_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS
	material.albedo_color = color
	material.roughness = 0.52
	material.metallic = 0.06
	material.metallic_specular = 0.45
	material.rim_enabled = false
	material.disable_fog = true
	material.disable_receive_shadows = true
	material.emission_enabled = true
	material.emission = color * MARKER_EMISSION
	return material

func _make_camera_marker() -> Array:
	# Local -Z is the view direction. The body block sits behind the lens
	# barrel and the brighter ring closes the barrel, so the silhouette reads
	# as a camera from any orbit angle instead of a generic cube.
	var body := Color(0.48, 0.50, 0.53)
	var body_dark := Color(0.34, 0.36, 0.39)
	var lens := Color(0.66, 0.68, 0.71)
	var glass := Color(0.12, 0.14, 0.17)
	var block := BoxMesh.new()
	block.size = Vector3(0.52, 0.38, 0.40)
	var hump := BoxMesh.new()
	hump.size = Vector3(0.24, 0.11, 0.20)
	var barrel := CylinderMesh.new()
	barrel.top_radius = 0.15
	barrel.bottom_radius = 0.17
	barrel.height = 0.26
	barrel.radial_segments = 28
	var ring := TorusMesh.new()
	ring.inner_radius = 0.145
	ring.outer_radius = 0.21
	ring.rings = 32
	ring.ring_segments = 12
	var glass_mesh := CylinderMesh.new()
	glass_mesh.top_radius = 0.12
	glass_mesh.bottom_radius = 0.12
	glass_mesh.height = 0.02
	glass_mesh.radial_segments = 24
	var along_z := Basis(Vector3.RIGHT, PI * 0.5)
	return [
		_marker_part(block, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.16)), body),
		_marker_part(hump, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.24, 0.13)), body_dark),
		_marker_part(barrel, Transform3D(along_z, Vector3(0.0, 0.0, -0.06)), body_dark),
		_marker_part(ring, Transform3D(along_z, Vector3(0.0, 0.0, -0.215)), lens),
		_marker_part(glass_mesh, Transform3D(along_z, Vector3(0.0, 0.0, -0.225)), glass),
	]

func _make_light_marker(light_type_or_omni: Variant) -> Array:
	var light_type := ("omni" if bool(light_type_or_omni) else "directional") if light_type_or_omni is bool else str(light_type_or_omni)
	var housing := Color(0.46, 0.48, 0.51)
	var nose := Color(0.34, 0.36, 0.39)
	var bulb := Color(0.74, 0.74, 0.70)
	if light_type == "omni":
		var globe := SphereMesh.new()
		globe.radius = 0.20
		globe.height = 0.42
		globe.radial_segments = 28
		globe.rings = 14
		var neck := CylinderMesh.new()
		neck.top_radius = 0.09
		neck.bottom_radius = 0.10
		neck.height = 0.15
		neck.radial_segments = 20
		var base := CylinderMesh.new()
		base.top_radius = 0.13
		base.bottom_radius = 0.14
		base.height = 0.06
		base.radial_segments = 20
		return [
			_marker_part(globe, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.05, 0.0)), bulb),
			_marker_part(neck, Transform3D(Basis.IDENTITY, Vector3(0.0, -0.20, 0.0)), housing),
			_marker_part(base, Transform3D(Basis.IDENTITY, Vector3(0.0, -0.30, 0.0)), nose),
		]
	if light_type == "spot":
		var back := CylinderMesh.new()
		back.top_radius = 0.14
		back.bottom_radius = 0.14
		back.height = 0.22
		back.radial_segments = 24
		var hood := CylinderMesh.new()
		hood.top_radius = 0.14
		hood.bottom_radius = 0.24
		hood.height = 0.24
		hood.radial_segments = 24
		var lens := CylinderMesh.new()
		lens.top_radius = 0.20
		lens.bottom_radius = 0.20
		lens.height = 0.03
		lens.radial_segments = 24
		var forward := Basis(Vector3.RIGHT, -PI * 0.5)
		return [
			_marker_part(back, Transform3D(forward, Vector3(0.0, 0.0, 0.12)), housing),
			_marker_part(hood, Transform3D(forward, Vector3(0.0, 0.0, -0.10)), nose),
			_marker_part(lens, Transform3D(forward, Vector3(0.0, 0.0, -0.22)), bulb),
		]
	if light_type == "area":
		var panel := BoxMesh.new()
		panel.size = Vector3(0.56, 0.38, 0.08)
		var diffuser := BoxMesh.new()
		diffuser.size = Vector3(0.50, 0.32, 0.03)
		return [
			_marker_part(panel, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.04)), housing),
			_marker_part(diffuser, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, -0.015)), bulb),
		]
	var box := BoxMesh.new()
	box.size = Vector3(0.36, 0.24, 0.34)
	var collar := CylinderMesh.new()
	collar.top_radius = 0.17
	collar.bottom_radius = 0.19
	collar.height = 0.10
	collar.radial_segments = 24
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.16
	cone.height = 0.30
	cone.radial_segments = 24
	var forward := Basis(Vector3.RIGHT, -PI * 0.5)
	return [
		_marker_part(box, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.06)), housing),
		_marker_part(collar, Transform3D(forward, Vector3(0.0, 0.0, -0.03)), nose),
		_marker_part(cone, Transform3D(forward, Vector3(0.0, 0.0, -0.22)), nose),
	]

func _make_empty_marker() -> Array:
	# A three-axis triad, one surface per axis so the body can brighten with
	# the selection while keeping the X/Y/Z colour reading.
	var x_axis := BoxMesh.new()
	x_axis.size = Vector3(0.36, 0.03, 0.03)
	var y_axis := BoxMesh.new()
	y_axis.size = Vector3(0.03, 0.36, 0.03)
	var z_axis := BoxMesh.new()
	z_axis.size = Vector3(0.03, 0.03, 0.36)
	return [
		_marker_part(x_axis, Transform3D(Basis.IDENTITY, Vector3(0.18, 0.0, 0.0)), Color(0.86, 0.38, 0.36)),
		_marker_part(y_axis, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.18, 0.0)), Color(0.42, 0.84, 0.52)),
		_marker_part(z_axis, Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.18)), Color(0.40, 0.64, 0.94)),
	]

func _make_primitive(kind: String) -> Mesh:
	match kind:
		"sphere":
			var sphere := SphereMesh.new()
			sphere.radius = 0.5
			sphere.height = 1.0
			sphere.radial_segments = 48
			sphere.rings = 24
			return sphere
		"cylinder":
			var cylinder := CylinderMesh.new()
			cylinder.top_radius = 0.5
			cylinder.bottom_radius = 0.5
			cylinder.height = 1.0
			cylinder.radial_segments = 48
			return cylinder
		"cone":
			var cone := CylinderMesh.new()
			cone.top_radius = 0.0
			cone.bottom_radius = 0.5
			cone.height = 1.0
			cone.radial_segments = 48
			return cone
		"torus":
			var torus := TorusMesh.new()
			torus.inner_radius = 0.34
			torus.outer_radius = 0.5
			torus.rings = 48
			torus.ring_segments = 20
			return torus
		"plane":
			var plane := PlaneMesh.new()
			plane.size = Vector2(2.0, 2.0)
			return plane
		_:
			var box := BoxMesh.new()
			box.size = Vector3.ONE
			return box

func _apply_visual_properties(node: Node3D, obj: Dictionary) -> void:
	node.visible = bool(obj.get("visible", true))
	var kind := str(obj.get("kind", "mesh"))
	if kind == "mesh" or kind == "text3d" or kind == "editable_mesh":
		var mi := node.get_node_or_null("Mesh") as MeshInstance3D
		if mi != null and mi.mesh is TextMesh:
			_sync_textmesh(mi.mesh as TextMesh, obj)
		elif kind == "editable_mesh" and mi != null:
			mi.mesh = EditableMeshScript.to_array_mesh(obj.get("editable_mesh", {}))
		if mi != null and mi.material_override is StandardMaterial3D:
			var mat := mi.material_override as StandardMaterial3D
			mat.albedo_color = _hex_color(str(obj.get("color", "#AAB2BF")))
			mat.roughness = clampf(float(obj.get("roughness", 0.48)), 0.0, 1.0)
			mat.metallic = clampf(float(obj.get("metallic", 0.0)), 0.0, 1.0)
			mat.metallic_specular = 0.5
	elif kind == "particle" and particle_system != null:
		particle_system.sync_emitter(obj, node)
	elif kind == "cloth" and cloth_system != null:
		cloth_system.sync_cloth(obj, node)
	elif kind == "text":
		var lbl := node.get_node_or_null("Label") as Label3D
		if lbl != null:
			_sync_label3d(lbl, obj)
	elif kind == "light":
		var light := node.get_node_or_null("Light") as Light3D
		if light != null:
			light.light_energy = float(obj.get("light_energy", 1.2))
			light.light_color = _hex_color(str(obj.get("light_color", "#F0F0F0")))
			light.light_volumetric_fog_energy = clampf(float(obj.get("light_volumetric", 1.0)), 0.0, 16.0)
			if light is OmniLight3D:
				var omni := light as OmniLight3D
				omni.omni_range = float(obj.get("light_range", 8.0))
				omni.omni_attenuation = clampf(float(obj.get("light_attenuation", 2.0)), 0.25, 4.0)
			elif light is SpotLight3D:
				var spot := light as SpotLight3D
				var is_area := str(obj.get("light_type", "")) == "area"
				spot.spot_range = float(obj.get("light_range", 12.0 if is_area else 10.0))
				spot.spot_attenuation = clampf(float(obj.get("light_attenuation", 1.6 if is_area else 2.0)), 0.25, 4.0)
				if is_area:
					var w := clampf(float(obj.get("light_area_width", 1.8)), 0.2, 8.0)
					var h := clampf(float(obj.get("light_area_height", 1.2)), 0.2, 8.0)
					spot.spot_angle = 82.0
					spot.spot_angle_attenuation = 1.75
					spot.light_size = clampf((w + h) * 0.32, 0.25, 2.5)
				else:
					spot.spot_angle = clampf(float(obj.get("light_spot_angle", 38.0)), 5.0, 85.0)
					spot.spot_angle_attenuation = clampf(float(obj.get("light_spot_attenuation", 1.2)), 0.1, 4.0)
			_configure_shadows(light, obj)
	elif kind == "camera":
		var camera := node.get_node_or_null("Camera") as Camera3D
		if camera != null:
			camera.fov = clampf(float(obj.get("camera_fov", 45.0)), 1.0, 170.0)
	if kind == "light":
		_sync_sun_sky_mode()
	if rig_system != null:
		rig_system.on_object_properties(obj, node)

# -------------------------------------------------------------------------
# Objects
# -------------------------------------------------------------------------

func _new_id() -> String:
	var id := str(_next_id)
	_next_id += 1
	return id

func _unique_name(base: String) -> String:
	var candidate := base
	var n := 2
	while _has_name(candidate):
		candidate = "%s %d" % [base, n]
		n += 1
	return candidate

func _has_name(p_name: String) -> bool:
	for obj in objects:
		if str(obj.get("name", "")) == p_name:
			return true
	return false

func _new_object_data(kind: String, p_name: String, at: Vector3) -> Dictionary:
	var id := _new_id()
	var obj := _base_object(id, _unique_name(p_name), kind)
	obj["position"] = at
	return obj

func add_primitive(primitive: String, at: Vector3 = Vector3.ZERO) -> String:
	begin_edit("Add " + primitive.capitalize())
	var obj := _add_primitive_data(_default_name_for(primitive), primitive, at, false)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	set_selection(str(obj["id"]))
	return str(obj["id"])

func _add_primitive_data(p_name: String, primitive: String, at: Vector3, notify: bool = true) -> Dictionary:
	var obj := _new_object_data("mesh", p_name, at)
	obj["primitive"] = primitive
	obj["scale"] = _default_scale_for(primitive)
	obj["color"] = _default_color_for(primitive)
	objects.append(obj)
	_spawn_object(obj)
	if notify:
		scene_changed.emit()
	return obj

func _default_name_for(primitive: String) -> String:
	match primitive:
		"sphere": return "Sphere"
		"cylinder": return "Cylinder"
		"cone": return "Cone"
		"torus": return "Torus"
		"plane": return "Plane"
		_: return "Cube"

func _default_scale_for(primitive: String) -> Vector3:
	if primitive == "plane":
		return Vector3.ONE
	return Vector3.ONE

func _default_color_for(primitive: String) -> String:
	match primitive:
		"sphere": return "#B0B0B0"
		"torus": return "#C8C8C8"
		"plane": return "#3A3A3A"
		_: return "#A8A8A8"

func add_empty(at: Vector3 = Vector3.ZERO) -> String:
	begin_edit("Add Empty")
	var obj := _new_object_data("empty", "Empty", at)
	objects.append(obj)
	_spawn_object(obj)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	set_selection(str(obj["id"]))
	return str(obj["id"])


func add_group(p_name: String = "Group", at: Vector3 = Vector3.ZERO) -> String:
	begin_edit("Add Group")
	var obj := _new_object_data("group", p_name, at)
	objects.append(obj)
	_spawn_object(obj)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	set_selection(str(obj["id"]))
	return str(obj["id"])


func add_particle(preset_id: String = "fire", at: Vector3 = Vector3.ZERO) -> String:
	var label := preset_id.capitalize() + " Particles"
	begin_edit("Add Particle System")
	var obj := _new_object_data("particle", label, at)
	obj["particle"] = ParticleSystemScript.default_particle(preset_id)
	objects.append(obj)
	_spawn_object(obj)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	set_selection(str(obj["id"]))
	return str(obj["id"])


func add_cloth(at: Vector3 = Vector3(0.0, 2.0, 0.0)) -> String:
	begin_edit("Add Cloth")
	var obj := _new_object_data("cloth", "Cloth", at)
	obj["cloth"] = ClothSystemScript.default_cloth()
	objects.append(obj)
	_spawn_object(obj)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	set_selection(str(obj["id"]))
	return str(obj["id"])


func add_force_field(field_type: String = "wind", at: Vector3 = Vector3(0.0, 1.0, 0.0)) -> String:
	begin_edit("Add Force Field")
	var obj := _new_object_data("force_field", field_type.capitalize() + " Field", at)
	var cfg := PhysicsSystemScript.default_force_field()
	cfg["field_type"] = field_type if field_type in PhysicsSystemScript.FORCE_FIELD_TYPES else "wind"
	obj["force_field"] = cfg
	objects.append(obj)
	_spawn_object(obj)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	set_selection(str(obj["id"]))
	return str(obj["id"])


func add_editable_mesh(primitive: String = "box", at: Vector3 = Vector3.ZERO) -> String:
	begin_edit("Add Editable " + primitive.capitalize())
	var obj := _new_object_data("editable_mesh", _default_name_for(primitive), at)
	obj["primitive"] = primitive
	obj["editable_mesh"] = EditableMeshScript.from_primitive(primitive)
	objects.append(obj)
	_spawn_object(obj)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	set_selection(str(obj["id"]))
	return str(obj["id"])


func convert_to_editable_mesh(id: String) -> bool:
	var obj := get_object(id)
	if obj.is_empty():
		return false
	var kind := str(obj.get("kind", ""))
	if kind == "editable_mesh":
		return true
	if kind != "mesh":
		return false
	begin_edit("Convert to Editable Mesh")
	var prim := str(obj.get("primitive", "box"))
	obj["kind"] = "editable_mesh"
	obj["editable_mesh"] = EditableMeshScript.from_primitive(prim)
	var node: Node3D = nodes.get(id) as Node3D
	if node != null:
		var mi := node.get_node_or_null("Mesh") as MeshInstance3D
		if mi != null:
			mi.mesh = EditableMeshScript.to_array_mesh(obj["editable_mesh"])
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	object_changed.emit(id)
	scene_changed.emit()
	return true


func set_editable_mesh_data(id: String, mesh_data: Dictionary, label: String = "Edit mesh") -> bool:
	var obj := get_object(id)
	if obj.is_empty() or str(obj.get("kind", "")) != "editable_mesh":
		return false
	begin_edit(label)
	obj["editable_mesh"] = EditableMeshScript.normalize(mesh_data)
	var node: Node3D = nodes.get(id) as Node3D
	if node != null:
		var mi := node.get_node_or_null("Mesh") as MeshInstance3D
		if mi != null:
			mi.mesh = EditableMeshScript.to_array_mesh(obj["editable_mesh"])
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	object_changed.emit(id)
	scene_changed.emit()
	return true


func set_object_physics(id: String, patch: Dictionary) -> void:
	var obj := get_object(id)
	if obj.is_empty():
		return
	begin_edit("Edit Physics")
	var cfg := PhysicsSystemScript.normalize_physics(obj.get("physics", {}))
	for k in patch.keys():
		cfg[k] = patch[k]
	obj["physics"] = PhysicsSystemScript.normalize_physics(cfg)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	object_changed.emit(id)


func set_object_particle(id: String, patch: Dictionary) -> void:
	var obj := get_object(id)
	if obj.is_empty() or str(obj.get("kind", "")) != "particle":
		return
	begin_edit("Edit Particles")
	var current: Dictionary = ParticleSystemScript.normalize_particle(obj.get("particle", {}))
	if patch.has("preset") and str(patch["preset"]) != str(current.get("preset", "")) and patch.size() == 1:
		current = ParticleSystemScript.default_particle(str(patch["preset"]))
	else:
		for k in patch.keys():
			current[k] = patch[k]
	obj["particle"] = ParticleSystemScript.normalize_particle(current)
	var node: Node3D = nodes.get(id) as Node3D
	if node != null and particle_system != null:
		particle_system.sync_emitter(obj, node)
		particle_system.evaluate_emitter_at(id, current_time)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	object_changed.emit(id)


func set_object_cloth(id: String, patch: Dictionary) -> void:
	var obj := get_object(id)
	if obj.is_empty() or str(obj.get("kind", "")) != "cloth":
		return
	begin_edit("Edit Cloth")
	var current: Dictionary = ClothSystemScript.normalize_cloth(obj.get("cloth", {}))
	for k in patch.keys():
		current[k] = patch[k]
	obj["cloth"] = ClothSystemScript.normalize_cloth(current)
	var node: Node3D = nodes.get(id) as Node3D
	if node != null and cloth_system != null:
		cloth_system.sync_cloth(obj, node)
		cloth_system.evaluate_cloth_at(id, current_time)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	object_changed.emit(id)


func set_object_force_field(id: String, patch: Dictionary) -> void:
	var obj := get_object(id)
	if obj.is_empty() or str(obj.get("kind", "")) != "force_field":
		return
	begin_edit("Edit Force Field")
	var current := PhysicsSystemScript.normalize_force_field(obj.get("force_field", {}))
	for k in patch.keys():
		current[k] = patch[k]
	obj["force_field"] = PhysicsSystemScript.normalize_force_field(current)
	if particle_system != null:
		particle_system.invalidate_cache()
		particle_system.evaluate_all(current_time)
	if cloth_system != null:
		cloth_system.invalidate_cache()
		cloth_system.evaluate_all(current_time)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	object_changed.emit(id)

func add_physics_joint(joint_type: String, body_a: String, body_b: String = "",
		p_name: String = "") -> String:
	if physics_system == null or body_a == "" or not nodes.has(body_a):
		return ""
	begin_edit("Add physics joint")
	var id: String = physics_system.add_joint(joint_type, body_a, body_b, p_name)
	end_edit()
	if id != "":
		_dirty = true
		dirty_changed.emit(true)
		object_changed.emit(body_a)
		object_changed.emit(body_b)
	return id


func update_physics_joint(joint_id: String, patch: Dictionary) -> bool:
	if physics_system == null or joint_id == "":
		return false
	begin_edit("Edit physics joint")
	var ok: bool = physics_system.update_joint(joint_id, patch)
	end_edit()
	if ok:
		_dirty = true
		dirty_changed.emit(true)
	return ok


func delete_physics_joint(joint_id: String) -> bool:
	if physics_system == null or joint_id == "":
		return false
	var record := {}
	for j in physics_system.joints():
		if str((j as Dictionary).get("id", "")) == joint_id:
			record = j
			break
	if record.is_empty():
		return false
	begin_edit("Delete physics joint")
	var ok: bool = physics_system.delete_joint(joint_id)
	end_edit()
	if ok:
		_dirty = true
		dirty_changed.emit(true)
		object_changed.emit(str(record.get("body_a", "")))
		object_changed.emit(str(record.get("body_b", "")))
	return ok


func set_physics_world(patch: Dictionary) -> void:
	if physics_system == null:
		return
	begin_edit("Edit physics world")
	physics_system.set_world_settings(patch)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)


func add_camera(at: Vector3 = Vector3.ZERO) -> String:
	begin_edit("Add Camera")
	var obj := _add_camera_data(_unique_name("Camera"), at, Vector3.ZERO, false)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	set_selection(str(obj["id"]))
	return str(obj["id"])

func _add_camera_data(p_name: String, at: Vector3, look_at_target: Vector3, notify: bool = true) -> Dictionary:
	var obj := _new_object_data("camera", p_name, at)
	if at.distance_to(look_at_target) > 0.001:
		var direction := (look_at_target - at).normalized()
		obj["rotation"] = Basis.looking_at(direction, Vector3.UP).get_rotation_quaternion()
	objects.append(obj)
	_spawn_object(obj)
	if notify:
		scene_changed.emit()
	return obj

func add_light(kind: String = "directional", at: Vector3 = Vector3(0, 4, 0)) -> String:
	begin_edit("Add Light")
	var valid_kind := kind if kind in ["directional", "omni", "spot", "area"] else "directional"
	var light_name := "Key Light"
	match valid_kind:
		"omni": light_name = "Omni Light"
		"spot": light_name = "Spot Light"
		"area": light_name = "Area Light"
	var obj := _new_object_data("light", light_name, at)
	obj["light_type"] = valid_kind
	obj["rotation"] = Quaternion(Vector3.RIGHT, deg_to_rad(-42.0)) * Quaternion(Vector3.UP, deg_to_rad(-28.0))
	obj["light_color"] = "#F0F0F0"
	match valid_kind:
		"omni":
			obj["light_energy"] = 1.0
			obj["light_range"] = 8.0
		"spot":
			obj["light_energy"] = 2.4
			obj["light_range"] = 12.0
			obj["light_spot_angle"] = 38.0
			obj["light_spot_attenuation"] = 1.2
		"area":
			obj["light_energy"] = 1.8
			obj["light_range"] = 12.0
			obj["light_attenuation"] = 1.5
		_:
			obj["light_energy"] = 1.25
	objects.append(obj)
	_spawn_object(obj)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	set_selection(str(obj["id"]))
	return str(obj["id"])


func add_text(is_3d: bool = true, at: Vector3 = Vector3.ZERO) -> String:
	begin_edit("Add 3D Text" if is_3d else "Add Text")
	var kind := "text3d" if is_3d else "text"
	var obj := _new_object_data(kind, "3D Text" if is_3d else "Text", at)
	obj["color"] = "#E2E6EC" if is_3d else "#F4F6FA"
	obj["roughness"] = 0.35
	obj["metallic"] = 0.1
	objects.append(obj)
	_spawn_object(obj)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	set_selection(str(obj["id"]))
	return str(obj["id"])

func _add_light_data(p_name: String, kind: String, at: Vector3, rotation_euler: Vector3, notify: bool = true) -> Dictionary:
	var obj := _new_object_data("light", p_name, at)
	obj["light_type"] = kind
	obj["rotation"] = Quaternion.from_euler(rotation_euler * (PI / 180.0))
	obj["light_energy"] = 1.1 if kind == "omni" else 1.35
	obj["light_color"] = "#E8E8E8" if kind == "omni" else "#F0F0F0"
	if kind == "omni":
		obj["light_range"] = 10.0
	objects.append(obj)
	_spawn_object(obj)
	if notify:
		scene_changed.emit()
	return obj

func _on_imported_scene_materials(object_id: String, node: Node) -> void:
	# Import-only. Load and undo spawn objects without emitting this signal, so
	# adoption can never duplicate the library on a project open.
	if material_system == null or node == null:
		return
	var obj := get_object(object_id)
	var model_name := str(obj.get("name", "Model"))
	material_system.adopt_import(object_id, node, model_name)


func add_imported(model_rel_path: String, p_name: String, at: Vector3 = Vector3.ZERO) -> String:
	begin_edit("Import model")
	var obj := _new_object_data("import", p_name, at)
	obj["model"] = model_rel_path
	objects.append(obj)
	_spawn_object(obj)
	# Import-only signal: load and undo use `object_spawned` and never re-scan
	# the model, so clips cannot be duplicated on every restore.
	var id := str(obj["id"])
	if nodes.has(id):
		imported_scene_ready.emit(id, nodes[id])
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	set_selection(str(obj["id"]))
	return str(obj["id"])

func duplicate_selected() -> void:
	var src := get_object(selected_id)
	if src.is_empty():
		return
	begin_edit("Duplicate")
	var copy := src.duplicate(true)
	copy["id"] = _new_id()
	copy["name"] = _unique_name(str(src.get("name", "Object")) + " Copy")
	copy["position"] = _as_vec3(src.get("position", Vector3.ZERO))
	copy["scale"] = _safe_scale(_as_vec3(src.get("scale", Vector3.ONE)))
	objects.append(copy)
	_spawn_object(copy)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	set_selection(str(copy["id"]))

func delete_object(id: String) -> void:
	if not nodes.has(id):
		return
	var obj := get_object(id)
	begin_edit("Delete " + str(obj.get("name", "object")))
	_delete_object_raw(id)
	_ensure_valid_selection()
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	selection_changed.emit(selected_id)
	multi_selection_changed.emit(PackedStringArray(selected_ids))


func _delete_object_raw(id: String) -> void:
	for cid in child_ids(id):
		_delete_object_raw(cid)
	if not nodes.has(id):
		return
	var obj := get_object(id)
	var node: Node3D = nodes[id]
	var prefix := _track_node_path(id) + ":"
	var short_prefix := str(node.name) + ":"
	if animation != null:
		for i in range(animation.get_track_count() - 1, -1, -1):
			var p := str(animation.track_get_path(i))
			if p.begins_with(prefix) or p.begins_with(short_prefix):
				animation.remove_track(i)
	if particle_system != null:
		particle_system.remove_emitter(id)
	if cloth_system != null:
		cloth_system.remove_cloth(id)
	objects.erase(obj)
	nodes.erase(id)
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.queue_free()
	selected_ids.erase(id)
	if selected_id == id:
		selected_id = ""
	if selected_part_object_id == id:
		selected_part_object_id = ""
		selected_part_path = ""


func delete_selected() -> void:
	var targets := selected_ids.duplicate()
	if targets.is_empty() and selected_id != "":
		targets = [selected_id]
	if targets.is_empty():
		return
	begin_edit("Delete selection" if targets.size() > 1 else "Delete object")
	for tid in targets:
		if nodes.has(str(tid)):
			_delete_object_raw(str(tid))
	_ensure_valid_selection()
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	selection_changed.emit(selected_id)
	multi_selection_changed.emit(PackedStringArray(selected_ids))

func rename_object(id: String, new_name: String) -> void:
	var obj := get_object(id)
	if obj.is_empty():
		return
	var clean := new_name.strip_edges()
	if clean == "":
		return
	begin_edit("Rename object")
	obj["name"] = clean
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	object_changed.emit(id)
	scene_changed.emit()

func set_object_visible(id: String, visible: bool) -> void:
	var obj := get_object(id)
	if obj.is_empty():
		return
	begin_edit("Toggle visibility")
	obj["visible"] = visible
	var node: Node3D = nodes.get(id)
	if node != null:
		node.visible = visible
	if str(obj.get("kind", "")) == "light":
		_sync_sun_sky_mode()
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	object_changed.emit(id)
	scene_changed.emit()

func get_object(id: String) -> Dictionary:
	for obj in objects:
		if str(obj.get("id", "")) == id:
			return obj
	return {}

func get_selected_object() -> Dictionary:
	return get_object(selected_id)

func get_selected_node() -> Node3D:
	return nodes.get(selected_id) as Node3D

func set_selection(id: String, additive: bool = false, toggle: bool = false) -> void:
	if id != "" and not nodes.has(id):
		return
	if selected_part_object_id != "" and selected_part_object_id != id:
		selected_part_object_id = ""
		selected_part_path = ""
		part_selection_changed.emit("", "")
	if toggle and id != "":
		if selected_ids.has(id):
			selected_ids.erase(id)
		else:
			selected_ids.append(id)
		var next_primary := selected_ids[selected_ids.size() - 1] if not selected_ids.is_empty() else ""
		var changed_primary := next_primary != selected_id
		selected_id = next_primary
		if changed_primary:
			selection_changed.emit(selected_id)
		multi_selection_changed.emit(PackedStringArray(selected_ids))
		return
	if additive and id != "":
		if not selected_ids.has(id):
			selected_ids.append(id)
		var changed_primary := selected_id != id
		selected_id = id
		if changed_primary:
			selection_changed.emit(selected_id)
		multi_selection_changed.emit(PackedStringArray(selected_ids))
		return
	var next_list: Array[String] = []
	if id != "":
		next_list.append(id)
	if selected_id == id and selected_ids == next_list:
		return
	selected_id = id
	selected_ids = next_list
	selection_changed.emit(selected_id)
	multi_selection_changed.emit(PackedStringArray(selected_ids))


func set_selected_ids(ids: Array) -> void:
	var valid: Array[String] = []
	for raw in ids:
		var sid := str(raw)
		if sid != "" and nodes.has(sid) and not valid.has(sid):
			valid.append(sid)
	selected_ids = valid
	var next_primary := valid[valid.size() - 1] if not valid.is_empty() else ""
	var changed_primary := next_primary != selected_id
	selected_id = next_primary
	if selected_part_object_id != "" and selected_part_object_id != selected_id:
		selected_part_object_id = ""
		selected_part_path = ""
		part_selection_changed.emit("", "")
	if changed_primary:
		selection_changed.emit(selected_id)
	multi_selection_changed.emit(PackedStringArray(selected_ids))


func get_selected_ids() -> PackedStringArray:
	return PackedStringArray(selected_ids)


func is_selected(id: String) -> bool:
	return id != "" and (selected_id == id or selected_ids.has(id))


func select_all() -> void:
	var all_ids: Array[String] = []
	for obj in objects:
		var oid := str(obj.get("id", ""))
		if oid != "" and nodes.has(oid):
			all_ids.append(oid)
	set_selected_ids(all_ids)


# -------------------------------------------------------------------------
# Hierarchy & Grouping
# -------------------------------------------------------------------------

func child_ids(parent_id: String) -> Array[String]:
	var out: Array[String] = []
	for obj in objects:
		if str(obj.get("parent_id", "")) == parent_id:
			out.append(str(obj.get("id", "")))
	return out


func object_depth(id: String) -> int:
	var depth := 0
	var cur := id
	var guard := 0
	while cur != "" and guard < 32:
		var obj := get_object(cur)
		if obj.is_empty():
			break
		var pid := str(obj.get("parent_id", ""))
		if pid == "":
			break
		depth += 1
		cur = pid
		guard += 1
	return depth


## True when `id` can be made a child of `parent_id` ("" = the scene root):
## both exist, the parent is not the object itself or one of its descendants,
## and the move would change something.
func can_set_parent(id: String, parent_id: String) -> bool:
	var obj := get_object(id)
	if obj.is_empty() or not nodes.has(id):
		return false
	if str(obj.get("parent_id", "")) == parent_id:
		return false
	if parent_id == "":
		return true
	if parent_id == id or not nodes.has(parent_id) or get_object(parent_id).is_empty():
		return false
	return not _would_cycle_parent(id, parent_id)


func set_object_parent(id: String, parent_id: String, keep_world: bool = true) -> bool:
	var obj := get_object(id)
	if obj.is_empty():
		return false
	if parent_id == id:
		return false
	if parent_id != "" and (not nodes.has(parent_id) or _would_cycle_parent(id, parent_id)):
		return false
	var node: Node3D = nodes.get(id) as Node3D
	if node == null:
		return false
	var old_path := _track_node_path(id)
	var world_xf := node.global_transform
	var target_parent: Node = (nodes[parent_id] as Node3D) if parent_id != "" else self
	if node.get_parent() == target_parent:
		return true
	begin_edit("Reparent " + str(obj.get("name", "object")))
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	target_parent.add_child(node)
	obj["parent_id"] = parent_id
	if keep_world:
		node.global_transform = world_xf
	_apply_pose_to_node(id, node.position, node.quaternion, node.scale)
	var new_path := _track_node_path(id)
	_remap_track_paths(old_path, new_path)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	return true


func group_objects(ids: Array, p_name: String = "Group") -> String:
	var clean_ids: Array[String] = []
	for raw in ids:
		var sid := str(raw)
		if sid != "" and nodes.has(sid) and not clean_ids.has(sid):
			clean_ids.append(sid)
	if clean_ids.is_empty():
		return ""
	# Drop descendants whose ancestor is also in clean_ids so we move subtrees cleanly.
	var top_ids: Array[String] = []
	for sid in clean_ids:
		var has_selected_ancestor := false
		var cur := str(get_object(sid).get("parent_id", ""))
		var guard := 0
		while cur != "" and guard < 32:
			if clean_ids.has(cur):
				has_selected_ancestor = true
				break
			cur = str(get_object(cur).get("parent_id", ""))
			guard += 1
		if not has_selected_ancestor:
			top_ids.append(sid)
	if top_ids.is_empty():
		return ""
	var centroid := Vector3.ZERO
	for sid in top_ids:
		centroid += (nodes[sid] as Node3D).global_position
	centroid /= float(top_ids.size())
	var shared_parent := str(get_object(top_ids[0]).get("parent_id", ""))
	for sid in top_ids:
		if str(get_object(sid).get("parent_id", "")) != shared_parent:
			shared_parent = ""
			break

	begin_edit("Group objects")
	var grp := _new_object_data("group", p_name, Vector3.ZERO)
	grp["parent_id"] = shared_parent
	objects.append(grp)
	_spawn_object(grp)
	var gid := str(grp["id"])
	var gnode := nodes[gid] as Node3D
	if shared_parent != "" and nodes.has(shared_parent):
		var sp := nodes[shared_parent] as Node3D
		if gnode.get_parent() != sp:
			gnode.get_parent().remove_child(gnode)
			sp.add_child(gnode)
	gnode.global_position = centroid
	_apply_pose_to_node(gid, gnode.position, gnode.quaternion, gnode.scale)
	for sid in top_ids:
		var cnode := nodes[sid] as Node3D
		var cobj := get_object(sid)
		var old_path := _track_node_path(sid)
		var world_xf := cnode.global_transform
		if cnode.get_parent() != null:
			cnode.get_parent().remove_child(cnode)
		gnode.add_child(cnode)
		cobj["parent_id"] = gid
		cnode.global_transform = world_xf
		_apply_pose_to_node(sid, cnode.position, cnode.quaternion, cnode.scale)
		_remap_track_paths(old_path, _track_node_path(sid))
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	set_selection(gid)
	return gid


func ungroup_object(group_id: String) -> Array[String]:
	var grp := get_object(group_id)
	if grp.is_empty() or str(grp.get("kind", "")) != "group":
		return []
	var children := child_ids(group_id)
	var target_parent_id := str(grp.get("parent_id", ""))
	var target_parent: Node = (nodes[target_parent_id] as Node3D) if target_parent_id != "" and nodes.has(target_parent_id) else self
	begin_edit("Ungroup")
	for cid in children:
		var cnode := nodes.get(cid) as Node3D
		var cobj := get_object(cid)
		if cnode == null or cobj.is_empty():
			continue
		var old_path := _track_node_path(cid)
		var world_xf := cnode.global_transform
		if cnode.get_parent() != null:
			cnode.get_parent().remove_child(cnode)
		target_parent.add_child(cnode)
		cobj["parent_id"] = target_parent_id
		cnode.global_transform = world_xf
		_apply_pose_to_node(cid, cnode.position, cnode.quaternion, cnode.scale)
		_remap_track_paths(old_path, _track_node_path(cid))
	_delete_object_raw(group_id)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	set_selected_ids(children)
	return children


func _remap_track_paths(old_prefix: String, new_prefix: String) -> void:
	if old_prefix == "" or new_prefix == "" or old_prefix == new_prefix or animation_system == null:
		return
	for clip_id in animation_system.clip_ids():
		var anim: Animation = animation_system.animation_for(clip_id)
		if anim == null:
			continue
		for ti in range(anim.get_track_count()):
			var raw := str(anim.track_get_path(ti))
			if raw.begins_with(old_prefix + ":"):
				var sub := raw.substr(old_prefix.length())
				anim.track_set_path(ti, NodePath(new_prefix + sub))
			elif raw.begins_with(old_prefix + "/"):
				var rest := raw.substr(old_prefix.length())
				anim.track_set_path(ti, NodePath(new_prefix + rest))


func apply_multi_transform_delta(ids: Array, world_delta_pos: Vector3, world_delta_rot: Quaternion,
		pivot: Vector3, uniform_scale_vec: Vector3) -> void:
	var has_rot := world_delta_rot.angle_to(Quaternion.IDENTITY) > 0.0001
	var has_scale := not _vec3_close(uniform_scale_vec, Vector3.ONE, 0.0001)
	for raw in ids:
		var id := str(raw)
		var node: Node3D = nodes.get(id) as Node3D
		if node == null:
			continue
		var world_pos := node.global_position
		if has_rot:
			world_pos = pivot + (world_delta_rot * (world_pos - pivot))
			node.global_basis = (Basis(world_delta_rot) * node.global_basis).orthonormalized()
		if has_scale:
			var rel := world_pos - pivot
			world_pos = pivot + Vector3(rel.x * uniform_scale_vec.x, rel.y * uniform_scale_vec.y, rel.z * uniform_scale_vec.z)
			node.scale = node.scale * uniform_scale_vec
		node.global_position = world_pos + world_delta_pos
		set_object_transform(id, node.position, node.quaternion, node.scale, true)

func get_object_transform(id: String) -> Dictionary:
	var node: Node3D = nodes.get(id)
	if node == null:
		return {"position": Vector3.ZERO, "rotation": Quaternion.IDENTITY, "scale": Vector3.ONE}
	return {
		"position": node.position,
		"rotation": node.quaternion,
		"scale": node.scale,
	}

func set_object_transform(id: String, position: Vector3, rotation: Quaternion, p_scale: Vector3, key: bool = true) -> void:
	var node: Node3D = nodes.get(id)
	if node == null:
		return
	var next_rotation := rotation.normalized()
	var changed := PackedStringArray()
	if not _vec3_close(node.position, position, 0.00001):
		changed.append("position")
	if node.quaternion.angle_to(next_rotation) > deg_to_rad(0.01):
		changed.append("rotation")
	if not _vec3_close(node.scale, p_scale, 0.00001):
		changed.append("scale")
	var values := {
		"position": position,
		"rotation": next_rotation,
		"scale": p_scale,
	}
	_apply_pose_to_node(id, position, next_rotation, p_scale)
	var wrote_key := false
	if key and not _loading:
		for channel in changed:
			var existing := _key_index_at(id, channel, current_time)
			if existing >= 0:
				# Editing on a key updates that key even when autokey is off.
				_write_key(id, channel, values[channel], "update_only")
				wrote_key = true
			elif autokey:
				_write_key(id, channel, values[channel], "insert_only")
				wrote_key = true
		# A key write re-seeks the AnimationPlayer, which re-samples every
		# track. Restore the intended pose so unkeyed channels are not lost.
		_apply_pose_to_node(id, position, next_rotation, p_scale)
	if not changed.is_empty():
		_dirty = true
		dirty_changed.emit(true)
		transform_changed.emit(id)
		if wrote_key:
			keyframes_changed.emit(id)

func _safe_scale(v: Vector3) -> Vector3:
	return Vector3(
		0.005 if absf(v.x) < 0.005 else v.x,
		0.005 if absf(v.y) < 0.005 else v.y,
		0.005 if absf(v.z) < 0.005 else v.z
	)


func _apply_pose_to_node(id: String, position: Vector3, rotation: Quaternion, p_scale: Vector3) -> void:
	var node: Node3D = nodes.get(id)
	if node == null:
		return
	var safe_s := _safe_scale(p_scale)
	node.position = position
	node.quaternion = rotation
	node.scale = safe_s
	var obj := get_object(id)
	if not obj.is_empty():
		obj["position"] = node.position
		obj["rotation"] = node.quaternion
		obj["scale"] = node.scale

func _vec3_close(a: Vector3, b: Vector3, epsilon: float) -> bool:
	return absf(a.x - b.x) <= epsilon and absf(a.y - b.y) <= epsilon and absf(a.z - b.z) <= epsilon

func _key_index_at(id: String, channel: String, time: float) -> int:
	return get_key_index_at(id, channel, time, 0.5 / float(maxi(1, fps)))

func _write_key(id: String, channel: String, value: Variant, mode: String) -> int:
	if mode != "update_only" and mode != "insert_only" and mode != "update_or_insert":
		push_error("Unknown key write mode: " + mode)
		return -1
	var existing := _key_index_at(id, channel, current_time)
	if existing >= 0:
		if mode != "insert_only":
			set_key_value(id, channel, existing, value)
		return existing
	if mode == "update_only":
		return -1
	var track := _ensure_track(id, channel)
	if track < 0:
		return -1
	animation.track_set_interpolation_type(track, _interpolation_value())
	return _insert_track_value(track, channel, current_time, value)

func set_transform_uniform(id: String, position: Vector3, rotation: Quaternion, p_scale: Vector3) -> void:
	set_object_transform(id, position, rotation, p_scale, true)

func set_material_color(id: String, color: Color) -> void:
	var obj := get_object(id)
	if obj.is_empty():
		return
	obj["color"] = "#" + color.to_html(false)
	var node: Node3D = nodes.get(id)
	if node != null:
		_apply_visual_properties(node, obj)
	_dirty = true
	dirty_changed.emit(true)
	object_changed.emit(id)

func set_material_property(id: String, property: String, value: float) -> void:
	var obj := get_object(id)
	if obj.is_empty():
		return
	obj[property] = value
	var node: Node3D = nodes.get(id)
	if node != null:
		_apply_visual_properties(node, obj)
	_dirty = true
	dirty_changed.emit(true)
	object_changed.emit(id)

func set_camera_fov(id: String, fov: float) -> void:
	var obj := get_object(id)
	if obj.is_empty():
		return
	obj["camera_fov"] = fov
	var node: Node3D = nodes.get(id)
	if node != null:
		_apply_visual_properties(node, obj)
	_dirty = true
	dirty_changed.emit(true)
	object_changed.emit(id)

## Camera lens settings (depth of field). Values are clamped by the same
## rules as loading, so the inspector cannot store out-of-range numbers.
func set_camera_property(id: String, property: String, value: Variant) -> void:
	var obj := get_object(id)
	if obj.is_empty() or not property.begins_with("dof_"):
		return
	var raw := obj.duplicate()
	raw[property] = value
	CameraDofScript.normalize(raw, obj)
	_dirty = true
	dirty_changed.emit(true)
	object_changed.emit(id)

func set_light_property(id: String, property: String, value: Variant) -> void:
	var obj := get_object(id)
	if obj.is_empty():
		return
	obj[property] = value
	var node: Node3D = nodes.get(id)
	if node != null:
		if property == "light_type":
			var old_light := node.get_node_or_null("Light")
			if old_light != null:
				node.remove_child(old_light)
				old_light.queue_free()
			var old_marker := node.get_node_or_null("Marker")
			if old_marker != null:
				node.remove_child(old_marker)
				old_marker.queue_free()
			_build_light_visual(node, obj)
		else:
			_apply_visual_properties(node, obj)
	_dirty = true
	dirty_changed.emit(true)
	object_changed.emit(id)


func set_text_property(id: String, property: String, value: Variant) -> void:
	var obj := get_object(id)
	if obj.is_empty():
		return
	obj[property] = value
	var node: Node3D = nodes.get(id)
	if node != null:
		_apply_visual_properties(node, obj)
	_dirty = true
	dirty_changed.emit(true)
	object_changed.emit(id)

# -------------------------------------------------------------------------
# Animation and transport
# -------------------------------------------------------------------------

func _track_node_path(id: String) -> String:
	var node: Node3D = nodes.get(id)
	if node == null:
		return ""
	if is_inside_tree() and node.is_inside_tree() and is_ancestor_of(node):
		return str(get_path_to(node))
	if node.get_parent() == self or node.get_parent() == null:
		return str(node.name)
	var parts: Array[String] = []
	var cur: Node = node
	while cur != null and cur != self:
		parts.push_front(str(cur.name))
		cur = cur.get_parent()
	return "/".join(parts)


func get_track(id: String, channel: String) -> int:
	var node: Node3D = nodes.get(id)
	if node == null or animation == null:
		return -1
	var ttype := int(TRACK_TYPES.get(channel, Animation.TYPE_VALUE))
	var idx := animation.find_track(NodePath("%s:%s" % [_track_node_path(id), channel]), ttype)
	if idx < 0 and _track_node_path(id) != str(node.name):
		idx = animation.find_track(NodePath("%s:%s" % [node.name, channel]), ttype)
	return idx

func _ensure_track(id: String, channel: String) -> int:
	var node: Node3D = nodes.get(id)
	if node == null or animation == null:
		return -1
	var path := NodePath("%s:%s" % [_track_node_path(id), channel])
	var ttype := int(TRACK_TYPES.get(channel, Animation.TYPE_VALUE))
	var index := get_track(id, channel)
	if index != -1:
		return index
	index = animation.add_track(ttype)
	animation.track_set_path(index, path)
	animation.track_set_interpolation_type(index, _interpolation_value())
	return index

func _interpolation_value() -> int:
	return Animation.INTERPOLATION_CUBIC if interpolation == "cubic" else Animation.INTERPOLATION_LINEAR

func _channel_value(id: String, channel: String) -> Variant:
	var node: Node3D = nodes.get(id)
	if node == null:
		return null
	match channel:
		"position": return node.position
		"rotation": return node.quaternion
		"scale": return node.scale
	return null

func _insert_track_value(track: int, channel: String, time: float, value: Variant) -> int:
	match channel:
		"position":
			return animation.position_track_insert_key(track, time, value as Vector3)
		"rotation":
			return animation.rotation_track_insert_key(track, time, value as Quaternion)
		"scale":
			return animation.scale_track_insert_key(track, time, value as Vector3)
		_:
			return animation.track_insert_key(track, time, value)

func _key_selected_transform() -> void:
	if selected_id == "":
		return
	begin_edit("Insert keys")
	var values := {}
	for channel in CHANNELS:
		var value: Variant = _channel_value(selected_id, channel)
		if value != null:
			values[channel] = value
	for channel in CHANNELS:
		if values.has(channel):
			_write_key(selected_id, channel, values[channel], "update_or_insert")
	if values.size() == 3:
		_apply_pose_to_node(selected_id, values["position"], values["rotation"], values["scale"])
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	keyframes_changed.emit(selected_id)

func insert_transform_keys() -> void:
	_key_selected_transform()

func insert_channel_key(channel: String) -> void:
	if selected_id == "":
		return
	begin_edit("Insert " + channel + " key")
	var values := {}
	for name in CHANNELS:
		var value: Variant = _channel_value(selected_id, name)
		if value != null:
			values[name] = value
	if values.has(channel):
		_write_key(selected_id, channel, values[channel], "update_or_insert")
	if values.size() == 3:
		_apply_pose_to_node(selected_id, values["position"], values["rotation"], values["scale"])
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	keyframes_changed.emit(selected_id)

func get_channel_keys(id: String, channel: String) -> Array:
	var track := get_track(id, channel)
	if track < 0:
		return []
	var keys: Array = []
	for ki in range(animation.track_get_key_count(track)):
		keys.append({
			"index": ki,
			"time": animation.track_get_key_time(track, ki),
			"value": animation.track_get_key_value(track, ki),
		})
	return keys

func get_key_transition(id: String, channel: String, key_index: int) -> float:
	## Easing for the segment that starts at this key. 1.0 is a linear time
	## warp, below 1.0 eases out, above 1.0 eases in and 0.0 holds the value.
	var track := get_track(id, channel)
	if track < 0 or key_index < 0 or key_index >= animation.track_get_key_count(track):
		return 1.0
	return animation.track_get_key_transition(track, key_index)

func set_key_transition(id: String, channel: String, key_index: int, value: float) -> void:
	var track := get_track(id, channel)
	if track < 0 or key_index < 0 or key_index >= animation.track_get_key_count(track):
		return
	animation.track_set_key_transition(track, key_index, clampf(value, 0.0, 4.0))
	_dirty = true
	dirty_changed.emit(true)
	keyframes_changed.emit(id)
	if anim_player != null:
		anim_player.seek(current_time, true)

func set_channel_transition(id: String, channel: String, value: float) -> void:
	## Godot stores one transition scalar per key, so a channel-wide easing is
	## the same clamped value written to every key in the track.
	var track := get_track(id, channel)
	if track < 0:
		return
	var clamped := clampf(value, 0.0, 4.0)
	for key_index in range(animation.track_get_key_count(track)):
		animation.track_set_key_transition(track, key_index, clamped)
	_dirty = true
	dirty_changed.emit(true)
	keyframes_changed.emit(id)
	if anim_player != null:
		anim_player.seek(current_time, true)

# -------------------------------------------------------------------------
# Curve segments (project format 4)
# -------------------------------------------------------------------------

func curve_segments() -> Array:
	if animation_system == null:
		return []
	return animation_system.curve_segments()


func set_curve_segments(segments: Array) -> void:
	if animation_system == null:
		return
	animation_system.set_curve_segments(segments)
	_dirty = true
	dirty_changed.emit(true)
	keyframes_changed.emit("")


func segments_for(id: String, channel: String) -> Array:
	var out: Array = []
	for raw in curve_segments():
		if not raw is Dictionary:
			continue
		var record: Dictionary = raw
		if str(record.get("object", "")) == id and str(record.get("channel", "")) == channel:
			out.append(record)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("start", 0.0)) < float(b.get("start", 0.0))
	)
	return out


func curve_segment_at(id: String, channel: String, time: float) -> Dictionary:
	for record in segments_for(id, channel):
		var start := float(record.get("start", 0.0))
		var end := float(record.get("end", 0.0))
		if time >= start - 0.000001 and time <= end + 0.000001:
			return record
	return {}


## Consecutive key intervals that no curve record covers. A record owns its
## whole span, so interior baked keys never become their own plain segment.
func _plain_segment_spans(id: String, channel: String) -> Array:
	var out: Array = []
	var keys := get_channel_keys(id, channel)
	if keys.size() < 2:
		return out
	var records := segments_for(id, channel)
	for i in range(keys.size() - 1):
		var start := float(keys[i]["time"])
		var end := float(keys[i + 1]["time"])
		if end <= start + 0.000001:
			continue
		var mid := (start + end) * 0.5
		var covered := false
		for record in records:
			var rstart := float(record.get("start", 0.0))
			var rend := float(record.get("end", 0.0))
			if mid >= rstart - 0.000001 and mid <= rend + 0.000001:
				covered = true
				break
		if not covered:
			out.append({
				"object": id,
				"channel": channel,
				"start": start,
				"end": end,
				"kind": "plain",
			})
	return out


func _merged_segment_spans(id: String, channel: String) -> Array:
	var out: Array = []
	for record in segments_for(id, channel):
		out.append({
			"object": id,
			"channel": channel,
			"start": float(record.get("start", 0.0)),
			"end": float(record.get("end", 0.0)),
			"kind": "record",
			"record": record.duplicate(true),
		})
	out.append_array(_plain_segment_spans(id, channel))
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if is_equal_approx(float(a.get("start", 0.0)), float(b.get("start", 0.0))):
			return str(a.get("kind", "")) == "record"
		return float(a.get("start", 0.0)) < float(b.get("start", 0.0))
	)
	return out


func segment_span_at(id: String, channel: String, time: float) -> Dictionary:
	var record := curve_segment_at(id, channel, time)
	if not record.is_empty():
		return {
			"object": id,
			"channel": channel,
			"start": float(record.get("start", 0.0)),
			"end": float(record.get("end", 0.0)),
			"kind": "record",
			"record": record.duplicate(true),
		}
	for span in _plain_segment_spans(id, channel):
		var start := float(span.get("start", 0.0))
		var end := float(span.get("end", 0.0))
		if time >= start - 0.000001 and time <= end + 0.000001:
			return span
	return {}


func next_segment_span(id: String, channel: String, start: float, direction: int) -> Dictionary:
	## Walk the merged list without wrapping. A record counts once and its
	## interior baked keys are never a candidate.
	var spans := _merged_segment_spans(id, channel)
	if direction >= 0:
		for span in spans:
			if float(span.get("start", 0.0)) > start + 0.000001:
				return span
		return {}
	var previous: Dictionary = {}
	for span in spans:
		if float(span.get("start", 0.0)) < start - 0.000001:
			previous = span
		else:
			break
	return previous


## Replace every record for one object/channel inside the active clip while
## leaving other objects and channels untouched. `set_curve_segments` sanitizes.
func _replace_channel_records(id: String, channel: String, segments_after: Array) -> void:
	var kept: Array = []
	for raw in curve_segments():
		if not raw is Dictionary:
			continue
		var record: Dictionary = raw
		if str(record.get("object", "")) == id and str(record.get("channel", "")) == channel:
			continue
		kept.append(record)
	for raw in segments_after:
		if raw is Dictionary:
			kept.append(raw)
	set_curve_segments(kept)


func _drop_overlapping_records(id: String, channel: String, min_time: float, max_time: float) -> void:
	## A record owns its span including both endpoint keys: touching either end
	## is an edit inside the record's identity, so the closed interval decides.
	var kept: Array = []
	for record in segments_for(id, channel):
		var start := float(record.get("start", 0.0))
		var end := float(record.get("end", 0.0))
		if end < min_time - 0.000001 or start > max_time + 0.000001:
			kept.append(record)
	_replace_channel_records(id, channel, kept)


func apply_key_edits(id: String, channel: String, edits: Array,
		label := "Edit keys", preserve_curves := false,
		curve_segments_after: Variant = null) -> Dictionary:
	## Apply a batch of key edits against the pre-edit track in one undo entry.
	## Each edit refers to an index in the current track or inserts with -1.
	## Indices in the result point at the edited keys after the time sort.
	## Metadata removal shares the same undo snapshot as the keys.
	begin_edit(label)
	var result := _apply_key_edits_raw(id, channel, edits, label, preserve_curves, curve_segments_after)
	end_edit()
	return result


func _apply_key_edits_raw(id: String, channel: String, edits: Array, _label: String,
		preserve_curves: bool, curve_segments_after: Variant = null) -> Dictionary:
	if not (channel in CHANNELS):
		return {"ok": false, "error": "Unknown channel.", "indices": []}
	var track := get_track(id, channel)
	var snapshot: Array = []
	if track >= 0:
		for ki in range(animation.track_get_key_count(track)):
			snapshot.append({
				"time": float(animation.track_get_key_time(track, ki)),
				"value": animation.track_get_key_value(track, ki),
				"transition": float(animation.track_get_key_transition(track, ki)),
			})
	var entries: Array = []
	for si in range(snapshot.size()):
		var raw: Dictionary = snapshot[si]
		entries.append({
			"time": float(raw["time"]),
			"value": raw["value"],
			"transition": float(raw["transition"]),
			"deleted": false,
			"token": si,
		})
	var inserts: Array = []
	var edit_tokens: Array = []
	var touched_times: Array = []
	var next_token := snapshot.size()
	for edit in edits:
		if not (edit is Dictionary):
			return {"ok": false, "error": "Key edits must be dictionaries.", "indices": []}
		var change: Dictionary = edit
		var index := int(change.get("index", -1))
		if index < -1 or index >= entries.size():
			return {"ok": false, "error": "Key index %d is out of range." % index, "indices": []}
		if index < 0:
			var insert_time := float(change.get("time", current_time))
			var insert_value: Variant = change.get("value", null)
			if insert_value == null:
				insert_value = sample_channel(id, channel, insert_time)
			inserts.append({
				"time": insert_time,
				"value": insert_value,
				"transition": float(change.get("transition", 1.0)),
				"deleted": false,
				"token": next_token,
			})
			edit_tokens.append(next_token)
			touched_times.append(insert_time)
			next_token += 1
			continue
		var entry: Dictionary = entries[index]
		touched_times.append(float(entry["time"]))
		if bool(change.get("delete", false)):
			entry["deleted"] = true
			continue
		if change.has("time"):
			entry["time"] = float(change["time"])
			touched_times.append(float(change["time"]))
		if change.has("value"):
			entry["value"] = change["value"]
		if change.has("transition"):
			entry["transition"] = float(change["transition"])
		edit_tokens.append(int(entry["token"]))
	if not preserve_curves and not touched_times.is_empty():
		var min_time: float = touched_times[0]
		var max_time: float = touched_times[0]
		for value in touched_times:
			min_time = minf(min_time, float(value))
			max_time = maxf(max_time, float(value))
		_drop_overlapping_records(id, channel, min_time, max_time)
	var live: Array = []
	for entry in entries:
		if not bool(entry["deleted"]):
			live.append(entry)
	live.append_array(inserts)
	live.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if is_equal_approx(float(a["time"]), float(b["time"])):
			return int(a["token"]) < int(b["token"])
		return float(a["time"]) < float(b["time"])
	)
	var final_indices_by_token := {}
	for fi in range(live.size()):
		final_indices_by_token[int(live[fi]["token"])] = fi
	if track < 0 and not live.is_empty():
		track = _ensure_track(id, channel)
	if track >= 0:
		for ki in range(animation.track_get_key_count(track) - 1, -1, -1):
			animation.track_remove_key(track, ki)
		if live.is_empty():
			animation.remove_track(track)
		else:
			for entry in live:
				var new_index := _insert_track_value(track, channel, float(entry["time"]), entry["value"])
				if new_index >= 0:
					animation.track_set_key_transition(track, new_index, clampf(float(entry["transition"]), 0.0, 4.0))
	if curve_segments_after is Array:
		_replace_channel_records(id, channel, curve_segments_after)
	var result_indices: Array = []
	for token in edit_tokens:
		if final_indices_by_token.has(int(token)):
			result_indices.append(int(final_indices_by_token[int(token)]))
	_dirty = true
	dirty_changed.emit(true)
	keyframes_changed.emit(id)
	scene_changed.emit()
	if anim_player != null:
		anim_player.seek(current_time, true)
	_apply_curve_overrides(current_time)
	if anim_player != null:
		anim_player.seek(current_time, true)
	return {"ok": true, "error": "", "indices": result_indices}


# -------------------------------------------------------------------------
# Saved curve graphs (project format 5)
# -------------------------------------------------------------------------

## Every library mutation is one `begin_edit`/`end_edit` pair, so one Undo
## reverses it. A refusal validates before mutating, so nothing is recorded.
func save_curve_graph(name: String, object_id: String, channel: String,
		start: float, end: float) -> Dictionary:
	if animation_system == null:
		return _refuse_graph_mutation("The animation system is not available.")
	begin_edit("Save curve graph")
	var result: Dictionary = animation_system.save_graph(name, object_id, channel, start, end)
	end_edit()
	return _finish_graph_mutation(result)


func update_curve_graph(graph_id: String, object_id: String, channel: String,
		start: float, end: float) -> Dictionary:
	if animation_system == null:
		return _refuse_graph_mutation("The animation system is not available.")
	begin_edit("Update curve graph")
	var result: Dictionary = animation_system.replace_graph(
		graph_id, object_id, channel, start, end)
	end_edit()
	return _finish_graph_mutation(result)


func rename_curve_graph(id: String, name: String) -> Dictionary:
	if animation_system == null:
		return _refuse_graph_mutation("The animation system is not available.")
	begin_edit("Rename curve graph")
	var result: Dictionary = animation_system.rename_graph(id, name)
	end_edit()
	return _finish_graph_mutation(result)


func delete_curve_graph(id: String) -> Dictionary:
	if animation_system == null:
		return _refuse_graph_mutation("The animation system is not available.")
	begin_edit("Delete curve graph")
	var result: Dictionary = animation_system.delete_graph(id)
	end_edit()
	return _finish_graph_mutation(result)


## Apply delegates to the real bake path, which already owns exactly one
## `begin_edit`/`end_edit` pair. A bake of the identical shape records nothing,
## yet applying a graph is one user action and must undo in one step, so the
## wrapper promotes that successful no-op into one history entry.
func apply_curve_graph(graph_id: String, object_id: String, channel: String,
		start: float, end: float) -> Dictionary:
	if animation_system == null:
		return _refuse_graph_mutation("The animation system is not available.")
	var marks_before := _history_marks
	var result: Dictionary = animation_system.apply_graph(
		graph_id, object_id, channel, start, end)
	if not bool(result.get("ok", false)):
		last_error = str(result.get("reason", ""))
		return result
	last_error = ""
	if _history_marks == marks_before:
		_push_history("Apply curve graph", to_data())
	return result


func _finish_graph_mutation(result: Dictionary) -> Dictionary:
	if bool(result.get("ok", false)):
		last_error = ""
		graph_library_changed.emit()
	else:
		last_error = str(result.get("reason", ""))
	return result


func _refuse_graph_mutation(reason: String) -> Dictionary:
	last_error = reason
	return {"ok": false, "id": "", "reason": reason}


# -------------------------------------------------------------------------
# Cubic, family and engine-ease baking
# -------------------------------------------------------------------------

func _bake_curve_plan(id: String, channel: String, start: float, end: float) -> Dictionary:
	## Read-only validation shared by the raw bake and the public wrappers. The
	## public API may call it before `begin_edit` so a refusal writes nothing.
	var keys := get_channel_keys(id, channel)
	if keys.size() < 2:
		return {"ok": false, "reason": "The channel has no keys."}
	var start_index := -1
	var end_index := -1
	for i in range(keys.size()):
		var time := float(keys[i]["time"])
		# Duplicate times are resolved by position, never by iteration order:
		# the first key owns the start and the last key owns the end.
		if start_index < 0 and absf(time - start) <= 0.001:
			start_index = i
		if absf(time - end) <= 0.001:
			end_index = i
	if start_index < 0 or end_index < 0 or end_index <= start_index:
		return {"ok": false, "reason": "Curve data no longer matches these keys."}
	var start_frame := int(round(start * float(fps)))
	var end_frame := int(round(end * float(fps)))
	var span_frames := end_frame - start_frame
	if span_frames < 3:
		return {"ok": false, "reason": "Segment too short to bake (3 frames minimum)"}
	var n := clampi(span_frames - 1, 1, 48)
	var frames: Array = []
	for i in range(1, n + 1):
		var frame := start_frame + int(round(float(i) * float(span_frames) / float(n + 1)))
		if frames.is_empty() or int(frames[frames.size() - 1]) != frame:
			frames.append(frame)
	return {
		"ok": true,
		"reason": "",
		"keys": keys,
		"start_index": start_index,
		"end_index": end_index,
		"start_frame": start_frame,
		"span_frames": span_frames,
		"frames": frames,
		"v0": keys[start_index]["value"],
		"v1": keys[end_index]["value"],
	}


## The one shared bake body. Runs inside a caller's transaction and never opens
## one of its own, so `move_key` can compose a key move and a re-bake.
## For `cubic` and `preset`, interior keys between endpoints are stripped so only
## the two authored endpoint keyframes remain on the timeline; curves evaluate
## analytically at runtime and bake only on scene export.
## For `baked` (legacy engine-ease), `fractions` carries the sampled values.
func _bake_curve_range_raw(id: String, channel: String, start: float, end: float,
		fractions: Array, family: String, preset: String,
		restore_transition: float, handles: Dictionary, params: Dictionary = {}) -> Dictionary:
	var plan := _bake_curve_plan(id, channel, start, end)
	if not bool(plan.get("ok", false)):
		var reason := str(plan.get("reason", ""))
		return {"ok": false, "inserted": 0, "reason": reason, "message": reason}
	var edits: Array = []
	var keys: Array = plan["keys"]
	var start_index := int(plan["start_index"])
	var end_index := int(plan["end_index"])
	for i in range(start_index + 1, end_index):
		var time := float(keys[i]["time"])
		if time > start + 0.000001 and time < end - 0.000001:
			edits.append({"index": i, "delete": true})
	edits.append({"index": start_index, "transition": 1.0})
	var inserted := 0
	if family == "baked":
		var frames: Array = plan["frames"]
		for j in range(frames.size()):
			var time := float(int(frames[j])) / float(fps)
			if time <= start + 0.000001 or time >= end - 0.000001:
				continue
			var value: Variant
			if j < fractions.size():
				value = fractions[j]
			else:
				var raw_fraction := (time - start) / maxf(0.000001, end - start)
				value = _curve_value(channel, plan["v0"], plan["v1"], raw_fraction)
			edits.append({
				"index": -1,
				"time": time,
				"value": value,
				"transition": 1.0,
			})
			inserted += 1
	var channel_records: Array = []
	for record in segments_for(id, channel):
		var rstart := float(record.get("start", 0.0))
		var rend := float(record.get("end", 0.0))
		if rend <= start + 0.000001 or rstart >= end - 0.000001:
			channel_records.append(record)
	var new_record := {
		"object": id,
		"channel": channel,
		"start": start,
		"end": end,
		"family": family,
	}
	if family == "cubic":
		new_record["x1"] = clampf(float(handles.get("x1", 1.0 / 3.0)), 0.0, 1.0)
		new_record["y1"] = clampf(float(handles.get("y1", 1.0 / 3.0)), -2.0, 3.0)
		new_record["x2"] = clampf(float(handles.get("x2", 2.0 / 3.0)), 0.0, 1.0)
		new_record["y2"] = clampf(float(handles.get("y2", 2.0 / 3.0)), -2.0, 3.0)
	new_record["preset"] = preset
	if family == "preset" and not params.is_empty():
		var clean_params: Dictionary = SpeedCurve.sanitize_params(preset, params)
		if SpeedCurve.has_custom_params(preset, clean_params):
			new_record["params"] = clean_params
	new_record["samples"] = inserted
	new_record["restore_transition"] = clampf(restore_transition, 0.0, 4.0)
	channel_records.append(new_record)
	var result := _apply_key_edits_raw(id, channel, edits, "Bake curve", true, channel_records)
	if not bool(result.get("ok", false)):
		var error := str(result.get("error", ""))
		return {"ok": false, "inserted": 0, "reason": error, "message": error}
	var message := "%s baked · %d keys" % [_bake_label(family, preset), inserted] if family == "baked" \
		else "%s applied" % _bake_label(family, preset)
	return {"ok": true, "inserted": inserted, "reason": "", "message": message}


func _bake_label(family: String, preset: String) -> String:
	if family == "cubic":
		return "Cubic"
	if family == "baked":
		return "Engine ease"
	var label := SpeedCurve.family_label(preset)
	return ("Preset " + label) if label != "" else ("Preset " + preset)


func _bake_curve_range(id: String, channel: String, start: float, end: float,
		fractions: Array, family: String, preset: String,
		restore_transition: float, handles: Dictionary, params: Dictionary = {}) -> Dictionary:
	var plan := _bake_curve_plan(id, channel, start, end)
	if not bool(plan.get("ok", false)):
		var reason := str(plan.get("reason", ""))
		return {"ok": false, "inserted": 0, "reason": reason, "message": reason}
	begin_edit("Bake curve")
	var result := _bake_curve_range_raw(id, channel, start, end, fractions,
		family, preset, restore_transition, handles, params)
	if not bool(result.get("ok", false)):
		cancel_edit()
	else:
		end_edit()
	return result


func _restore_transition_for(id: String, channel: String, start: float, end: float) -> float:
	for record in segments_for(id, channel):
		var rstart := float(record.get("start", 0.0))
		var rend := float(record.get("end", 0.0))
		if rstart <= start + 0.000001 and rend >= end - 0.000001:
			return clampf(float(record.get("restore_transition", 1.0)), 0.0, 4.0)
	var keys := get_channel_keys(id, channel)
	for i in range(keys.size()):
		if absf(float(keys[i]["time"]) - start) <= 0.001:
			return get_key_transition(id, channel, i)
	return 1.0


func _plan_fractions(plan: Dictionary, start: float, end: float,
		evaluator: Callable) -> Array:
	var out: Array = []
	var frames: Array = plan.get("frames", [])
	for frame in frames:
		var time := float(int(frame)) / float(fps)
		var fraction := (time - start) / maxf(0.000001, end - start)
		out.append(float(evaluator.call(fraction)))
	return out


func bake_cubic_segment(id: String, channel: String, start: float, end: float,
		x1: float, y1: float, x2: float, y2: float, preset := "custom") -> Dictionary:
	var plan := _bake_curve_plan(id, channel, start, end)
	if not bool(plan.get("ok", false)):
		var reason := str(plan.get("reason", ""))
		return {"ok": false, "inserted": 0, "reason": reason, "message": reason}
	var restore := _restore_transition_for(id, channel, start, end)
	var handles := {
		"x1": clampf(x1, 0.0, 1.0),
		"y1": clampf(y1, -2.0, 3.0),
		"x2": clampf(x2, 0.0, 1.0),
		"y2": clampf(y2, -2.0, 3.0),
	}
	return _bake_curve_range(id, channel, start, end, [], "cubic", preset, restore, handles)


func bake_curve_family_segment(id: String, channel: String, start: float, end: float,
		family_id: String, params: Variant = {}) -> Dictionary:
	var plan := _bake_curve_plan(id, channel, start, end)
	if not bool(plan.get("ok", false)):
		var reason := str(plan.get("reason", ""))
		return {"ok": false, "inserted": 0, "reason": reason, "message": reason}
	var restore := _restore_transition_for(id, channel, start, end)
	var clean_params: Dictionary = SpeedCurve.sanitize_params(family_id, params) if params is Dictionary else {}
	return _bake_curve_range(id, channel, start, end, [], "preset", family_id, restore, {}, clean_params)


## Compatibility wrapper used by older timeline code and tests: apply the
## segment that starts at `key_index` through the shared family path.
func bake_curve_segment(id: String, channel: String, key_index: int, curve_id: String, params: Variant = {}) -> Dictionary:
	var keys := get_channel_keys(id, channel)
	if keys.size() < 2 or key_index < 0 or key_index >= keys.size() - 1:
		var reason := "The last key has no following segment." if key_index >= keys.size() - 1 \
			else "The channel has no keys."
		return {"ok": false, "inserted": 0, "reason": reason, "message": reason}
	var start := float(keys[key_index]["time"])
	var end := float(keys[key_index + 1]["time"])
	var result := bake_curve_family_segment(id, channel, start, end, curve_id, params)
	if bool(result.get("ok", false)):
		result["message"] = "%s applied" % SpeedCurve.family_label(curve_id)
	return result


func bake_engine_ease(id: String, channel: String, key_index: int) -> Dictionary:
	var keys := get_channel_keys(id, channel)
	if key_index < 0 or key_index >= keys.size() - 1:
		var reason := "The last key has no following segment." if key_index >= keys.size() - 1 \
			else "The selected key is out of range."
		return {"ok": false, "inserted": 0, "reason": reason, "message": reason}
	var start := float(keys[key_index]["time"])
	var end := float(keys[key_index + 1]["time"])
	var plan := _bake_curve_plan(id, channel, start, end)
	if not bool(plan.get("ok", false)):
		var reason := str(plan.get("reason", ""))
		return {"ok": false, "inserted": 0, "reason": reason, "message": reason}
	var samples: Array = []
	for frame in plan["frames"]:
		var time := float(int(frame)) / float(fps)
		samples.append(sample_channel(id, channel, time))
	var restore := get_key_transition(id, channel, key_index)
	return _bake_curve_range(id, channel, start, end, samples, "baked", "engine", restore, {})


## Move one key and, when it is a recorded segment's endpoint, re-bake that
## record in the same undo entry. `rebake.enabled = false` invalidates instead.
func move_key(id: String, channel: String, key_index: int, new_time: float,
		new_value: Variant, rebake := {}) -> Dictionary:
	if not (channel in CHANNELS):
		return _move_key_result(false, -1, false, false, "Unknown channel.")
	var keys := get_channel_keys(id, channel)
	if key_index < 0 or key_index >= keys.size():
		return _move_key_result(false, -1, false, false, "Key index out of range.")
	var old_time := float(keys[key_index]["time"])
	var record: Dictionary = {}
	var is_start := false
	for candidate in segments_for(id, channel):
		var rstart := float(candidate.get("start", 0.0))
		var rend := float(candidate.get("end", 0.0))
		if absf(rstart - old_time) <= 0.001:
			record = candidate.duplicate(true)
			is_start = true
			break
		if absf(rend - old_time) <= 0.001:
			record = candidate.duplicate(true)
			is_start = false
			break

	# The clamp stops an endpoint crossing an authored neighbour. Baked
	# interiors are machine-generated and must never constrain the drag, or a
	# recorded segment could only shrink by about one frame.
	var lower := 0.0
	var upper: float = duration
	if record.is_empty():
		# A normal key keeps the original immediate-neighbour clamp.
		if key_index > 0:
			lower = float(keys[key_index - 1]["time"])
		if key_index < keys.size() - 1:
			upper = float(keys[key_index + 1]["time"])
	elif is_start:
		lower = _authored_neighbour(id, channel, keys, key_index, -1)
		upper = float(record.get("end", old_time))
	else:
		lower = float(record.get("start", old_time))
		upper = _authored_neighbour(id, channel, keys, key_index, 1)
	var target_time := clampf(new_time, 0.0, duration)
	target_time = clampf(target_time, lower, upper)
	if snap and fps > 0:
		target_time = roundf(target_time * float(fps)) / float(fps)
		target_time = clampf(target_time, lower, upper)
		target_time = clampf(target_time, 0.0, duration)
	var edit: Array = [{"index": key_index, "time": target_time, "value": new_value}]

	var span_start := old_time
	var span_end := old_time
	if not record.is_empty():
		span_start = float(record.get("start", old_time))
		span_end = float(record.get("end", old_time))
		if is_start:
			span_start = target_time
		else:
			span_end = target_time
		if span_start > span_end:
			var swap := span_start
			span_start = span_end
			span_end = swap

	var allow_rebake := true
	if rebake is Dictionary:
		allow_rebake = bool(rebake.get("enabled", true))

	# A sampled engine-ease record has no authored curve to rebuild, and an
	# explicit opt-out does the same: invalidate rather than fake a curve.
	if not record.is_empty() and (str(record.get("family", "")) == "baked" or not allow_rebake):
		var invalidating: Array = edit.duplicate(true)
		_append_shrink_deletes(invalidating, keys, key_index, record, span_start, span_end)
		var plain := apply_key_edits(id, channel, invalidating, "Move key")
		if not bool(plain.get("ok", false)):
			return _move_key_result(false, -1, false, false, str(plain.get("error", "")))
		return _move_key_result(true,
			_key_index_at_value(id, channel, target_time, new_value), true, false)

	if not record.is_empty():
		var family := str(record.get("family", "cubic"))
		var preset := str(record.get("preset", "custom"))
		var handles := {
			"x1": float(record.get("x1", 1.0 / 3.0)),
			"y1": float(record.get("y1", 1.0 / 3.0)),
			"x2": float(record.get("x2", 2.0 / 3.0)),
			"y2": float(record.get("y2", 2.0 / 3.0)),
		}
		var params: Dictionary = record.get("params", {}) if record.get("params", {}) is Dictionary else {}
		var restore := clampf(float(record.get("restore_transition", 1.0)), 0.0, 4.0)
		begin_edit("Move key")
		var rebaking: Array = edit.duplicate(true)
		_append_shrink_deletes(rebaking, keys, key_index, record, span_start, span_end)
		var moved := _apply_key_edits_raw(id, channel, rebaking, "Move key", true)
		if not bool(moved.get("ok", false)):
			cancel_edit()
			return _move_key_result(false, -1, false, false, str(moved.get("error", "")))
		var plan := _bake_curve_plan(id, channel, span_start, span_end)
		var baked := {"ok": false}
		if bool(plan.get("ok", false)):
			baked = _bake_curve_range_raw(id, channel, span_start, span_end,
				[], family, preset, restore, handles if family == "cubic" else {}, params)
		if not bool(baked.get("ok", false)):
			# The new span is too short (or its endpoints vanished): drop the
			# record, keep the moved key, and stay in the same undo entry.
			var kept: Array = []
			for candidate in segments_for(id, channel):
				if absf(float(candidate.get("start", 0.0)) - float(record.get("start", 0.0))) <= 0.001 \
						and absf(float(candidate.get("end", 0.0)) - float(record.get("end", 0.0))) <= 0.001:
					continue
				kept.append(candidate)
			_replace_channel_records(id, channel, kept)
			end_edit()
			return _move_key_result(true,
				_key_index_at_value(id, channel, target_time, new_value), true, false)
		end_edit()
		return _move_key_result(true,
			_key_index_at_value(id, channel, target_time, new_value), false, true)

	var interior_record := false
	for candidate in segments_for(id, channel):
		var rstart := float(candidate.get("start", 0.0))
		var rend := float(candidate.get("end", 0.0))
		if old_time > rstart + 0.001 and old_time < rend - 0.001:
			interior_record = true
			break
	var written := apply_key_edits(id, channel, edit, "Move key")
	if not bool(written.get("ok", false)):
		return _move_key_result(false, -1, false, false, str(written.get("error", "")))
	return _move_key_result(true,
		_key_index_at_value(id, channel, target_time, new_value), interior_record, false)


## Walk past machine-generated baked keys to the next authored key in one
## direction. The clamp may stop on that key but never on a baked interior.
func _authored_neighbour(id: String, channel: String, keys: Array, key_index: int,
		direction: int) -> float:
	var i := key_index + direction
	while i >= 0 and i < keys.size():
		var time := float(keys[i]["time"])
		if not _is_baked_interior_key(id, channel, time):
			return time
		i += direction
	return 0.0 if direction < 0 else duration


func _is_baked_interior_key(id: String, channel: String, time: float) -> bool:
	for record in segments_for(id, channel):
		var start := float(record.get("start", 0.0))
		var end := float(record.get("end", 0.0))
		if time > start + 0.001 and time < end - 0.001:
			return true
	return false


## A shrinking endpoint owns the keys it leaves behind: delete the old baked
## interiors that now sit outside the new record span so the graph cannot draw
## stale samples between the new endpoint and the old one.
func _append_shrink_deletes(edits: Array, keys: Array, key_index: int,
		record: Dictionary, span_start: float, span_end: float) -> void:
	var old_start := float(record.get("start", span_start))
	var old_end := float(record.get("end", span_end))
	for i in range(keys.size()):
		if i == key_index:
			continue
		var time := float(keys[i]["time"])
		if time > old_start + 0.001 and time < old_end - 0.001 \
				and (time < span_start - 0.001 or time > span_end + 0.001):
			edits.append({"index": i, "delete": true})


## Duplicate times are possible when an endpoint lands exactly on a neighbour.
## Prefer the moved value, then the last matching key, so selection is stable.
func _key_index_at_value(id: String, channel: String, time: float, value: Variant) -> int:
	var fallback := -1
	for key in get_channel_keys(id, channel):
		if absf(float(key["time"]) - time) > 0.001:
			continue
		if key["value"] == value:
			return int(key["index"])
		fallback = int(key["index"])
	return fallback if fallback >= 0 else _key_index_at_time(id, channel, time)


func _move_key_result(ok: bool, index: int, invalidated: bool, rebaked: bool,
		error := "") -> Dictionary:
	return {"ok": ok, "index": index, "invalidated": invalidated,
		"rebaked": rebaked, "error": error}


func _key_index_at_time(id: String, channel: String, time: float) -> int:
	var best := -1
	var best_dist := 0.001
	for key in get_channel_keys(id, channel):
		var dist := absf(float(key["time"]) - time)
		if dist <= best_dist:
			best_dist = dist
			best = int(key["index"])
	return best


func clear_curve_segment(id: String, channel: String, start: float, end: float) -> Dictionary:
	var record: Dictionary = {}
	for candidate in segments_for(id, channel):
		if absf(float(candidate.get("start", 0.0)) - start) <= 0.001 \
				and absf(float(candidate.get("end", 0.0)) - end) <= 0.001:
			record = candidate
			break
	var matching_reason := "Curve data no longer matches these keys."
	if record.is_empty():
		return {"ok": false, "reason": matching_reason, "message": matching_reason}
	begin_edit("Clear curve")
	var kept: Array = []
	for candidate in segments_for(id, channel):
		if not (absf(float(candidate.get("start", 0.0)) - start) <= 0.001 \
				and absf(float(candidate.get("end", 0.0)) - end) <= 0.001):
			kept.append(candidate)
	var keys := get_channel_keys(id, channel)
	var start_index := -1
	var end_index := -1
	for i in range(keys.size()):
		if absf(float(keys[i]["time"]) - start) <= 0.001:
			start_index = i
		if absf(float(keys[i]["time"]) - end) <= 0.001:
			end_index = i
	if start_index < 0 or end_index < 0 or end_index <= start_index:
		_replace_channel_records(id, channel, kept)
		end_edit()
		return {"ok": false, "reason": matching_reason, "message": matching_reason}
	var edits: Array = []
	for i in range(start_index + 1, end_index):
		var time := float(keys[i]["time"])
		if time > start + 0.000001 and time < end - 0.000001:
			edits.append({"index": i, "delete": true})
	var restore := clampf(float(record.get("restore_transition", 1.0)), 0.0, 4.0)
	edits.append({"index": start_index, "transition": restore})
	_apply_key_edits_raw(id, channel, edits, "Clear curve", true, kept)
	end_edit()
	return {"ok": true, "reason": "", "message": "Curve cleared."}


func convert_segment_to_cubic(id: String, channel: String, start: float, end: float) -> Dictionary:
	var record: Dictionary = {}
	for candidate in segments_for(id, channel):
		if absf(float(candidate.get("start", 0.0)) - start) <= 0.001 \
				and absf(float(candidate.get("end", 0.0)) - end) <= 0.001:
			record = candidate
			break
	var matching_reason := "Curve data no longer matches these keys."
	if record.is_empty():
		return {"ok": false, "reason": matching_reason, "message": matching_reason}
	begin_edit("Convert to cubic")
	var kept: Array = []
	for candidate in segments_for(id, channel):
		if not (absf(float(candidate.get("start", 0.0)) - start) <= 0.001 \
				and absf(float(candidate.get("end", 0.0)) - end) <= 0.001):
			kept.append(candidate)
	var rstart := float(record.get("start", start))
	var rend := float(record.get("end", end))
	kept.append({
		"object": id,
		"channel": channel,
		"start": rstart,
		"end": rend,
		"family": "cubic",
		"x1": 1.0 / 3.0,
		"y1": 1.0 / 3.0,
		"x2": 2.0 / 3.0,
		"y2": 2.0 / 3.0,
		"preset": "custom",
		"samples": 0,
		"restore_transition": clampf(float(record.get("restore_transition", 1.0)), 0.0, 4.0),
	})
	var edits: Array = []
	var keys := get_channel_keys(id, channel)
	for i in range(keys.size()):
		var kt := float(keys[i]["time"])
		if kt > rstart + 0.000001 and kt < rend - 0.000001:
			edits.append({"index": i, "delete": true})
	if not edits.is_empty():
		_apply_key_edits_raw(id, channel, edits, "Convert to cubic", true, kept)
	else:
		_replace_channel_records(id, channel, kept)
		_apply_curve_overrides(current_time)
	end_edit()
	return {"ok": true, "reason": "", "message": "Converted to cubic."}


func _curve_value(channel: String, v0: Variant, v1: Variant, fraction: float) -> Variant:
	if channel == "rotation":
		return SpeedCurve.eased_rotation(_as_quat(v0), _as_quat(v1), fraction)
	if channel == "position" or channel == "scale":
		var a: Vector3 = _as_vec3(v0)
		var b: Vector3 = _as_vec3(v1)
		return a.lerp(b, fraction)
	if v0 is float or v0 is int:
		return lerpf(float(v0), float(v1), fraction)
	return v0


func object_anim_loop(id: String) -> String:
	var obj := get_object(id)
	var mode := str(obj.get("anim_loop", "none"))
	return mode if mode in ["none", "repeat", "ping_pong"] else "none"


func set_object_anim_loop(id: String, mode: String) -> void:
	var clean := mode if mode in ["none", "repeat", "ping_pong"] else "none"
	var obj := get_object(id)
	if obj.is_empty() or str(obj.get("anim_loop", "none")) == clean:
		return
	begin_edit("Set object loop")
	obj["anim_loop"] = clean
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	object_changed.emit(id)
	_apply_curve_overrides(current_time)


func wrapped_object_time(id: String, channel: String, time: float) -> float:
	var t := clampf(time, 0.0, duration)
	if loop and duration > 0.001 and time > duration:
		t = fposmod(time, duration)
	var mode := object_anim_loop(id)
	if mode == "none" or animation == null:
		return t
	var track := get_track(id, channel)
	if track < 0 or animation.track_get_key_count(track) < 2:
		return t
	var first_t := animation.track_get_key_time(track, 0)
	var last_t := animation.track_get_key_time(track, animation.track_get_key_count(track) - 1)
	var span := last_t - first_t
	if span <= 0.0001 or t <= last_t:
		return t
	if mode == "repeat":
		return first_t + fposmod(t - first_t, span)
	var cycle := fposmod(t - first_t, span * 2.0)
	return first_t + (cycle if cycle <= span else span * 2.0 - cycle)


func sample_channel(id: String, channel: String, time: float) -> Variant:
	## Interpolated value at an arbitrary time. Cubic and preset curve records
	## evaluate analytically between their two endpoint keyframes so the track
	## stays clean (2 keys) while matching playback and export.
	var track := get_track(id, channel)
	if track < 0:
		return null
	var t := wrapped_object_time(id, channel, time)
	var record := curve_segment_at(id, channel, t)
	if not record.is_empty():
		var family := str(record.get("family", ""))
		if family == "cubic" or family == "preset":
			var start := float(record.get("start", 0.0))
			var end := float(record.get("end", 0.0))
			if end > start + 0.000001:
				var v0: Variant = _track_key_value_at(track, start)
				var v1: Variant = _track_key_value_at(track, end)
				if v0 != null and v1 != null:
					return _evaluate_curve_record(record, channel, v0, v1, t)
	match channel:
		"position":
			return animation.position_track_interpolate(track, t)
		"rotation":
			return animation.rotation_track_interpolate(track, t)
		"scale":
			return animation.scale_track_interpolate(track, t)
	return null


func _track_key_value_at(track: int, time: float) -> Variant:
	if animation == null or track < 0:
		return null
	var best_idx := -1
	var best_dist := 0.002
	for ki in range(animation.track_get_key_count(track)):
		var dist := absf(animation.track_get_key_time(track, ki) - time)
		if dist <= best_dist:
			best_dist = dist
			best_idx = ki
	if best_idx >= 0:
		return animation.track_get_key_value(track, best_idx)
	return null


func _evaluate_curve_record(record: Dictionary, channel: String,
		v0: Variant, v1: Variant, time: float) -> Variant:
	var start := float(record.get("start", 0.0))
	var end := float(record.get("end", 0.0))
	var u := clampf((time - start) / maxf(0.000001, end - start), 0.0, 1.0)
	var eased := u
	if str(record.get("family", "")) == "cubic":
		eased = SpeedCurve.cubic_ease(
			u,
			float(record.get("x1", 1.0 / 3.0)),
			float(record.get("y1", 1.0 / 3.0)),
			float(record.get("x2", 2.0 / 3.0)),
			float(record.get("y2", 2.0 / 3.0))
		)
	else:
		eased = SpeedCurve.evaluate(
			str(record.get("preset", "")),
			u,
			record.get("params", {})
		)
	return _curve_value(channel, v0, v1, eased)


func _apply_curve_overrides(time: float) -> void:
	if animation == null or animation_system == null:
		return
	var t := clampf(time, 0.0, duration)
	if loop and duration > 0.001 and time > duration:
		t = fposmod(time, duration)
	var applied_channels := {}
	for obj in objects:
		var obj_id := str(obj.get("id", ""))
		if obj_id == "" or object_anim_loop(obj_id) == "none":
			continue
		var node: Node3D = nodes.get(obj_id) as Node3D
		if node == null or not is_instance_valid(node):
			continue
		for channel in CHANNELS:
			var track := get_track(obj_id, channel)
			if track < 0 or animation.track_get_key_count(track) < 2:
				continue
			var wt := wrapped_object_time(obj_id, channel, t)
			if absf(wt - t) > 0.00001 or not curve_segment_at(obj_id, channel, wt).is_empty():
				var value: Variant = sample_channel(obj_id, channel, t)
				_apply_channel_value(node, channel, value)
				applied_channels[obj_id + ":" + channel] = true
		if rig_system != null:
			var skel: Skeleton3D = rig_system.skeleton_for_object(obj_id)
			if skel != null:
				var b_prefix: String = rig_system._bone_track_prefix(obj_id)
				var aloop := object_anim_loop(obj_id)
				for ti in range(animation.get_track_count()):
					var tp := str(animation.track_get_path(ti))
					if not tp.begins_with(b_prefix):
						continue
					if animation.track_get_key_count(ti) < 2:
						continue
					var first_t := animation.track_get_key_time(ti, 0)
					var last_t := animation.track_get_key_time(ti, animation.track_get_key_count(ti) - 1)
					var span := last_t - first_t
					if span <= 0.0001 or t <= last_t:
						continue
					var wt := t
					if aloop == "repeat":
						wt = first_t + fposmod(t - first_t, span)
					elif aloop == "ping_pong":
						var cyc := fposmod(t - first_t, span * 2.0)
						wt = first_t + (cyc if cyc <= span else span * 2.0 - cyc)
					var bone_name := tp.substr(b_prefix.length())
					var bidx := skel.find_bone(bone_name)
					if bidx < 0:
						continue
					if animation.track_get_type(ti) == Animation.TYPE_ROTATION_3D:
						skel.set_bone_pose_rotation(bidx, animation.rotation_track_interpolate(ti, wt).normalized())
					elif animation.track_get_type(ti) == Animation.TYPE_POSITION_3D:
						skel.set_bone_pose_position(bidx, animation.position_track_interpolate(ti, wt))
					elif animation.track_get_type(ti) == Animation.TYPE_SCALE_3D:
						skel.set_bone_pose_scale(bidx, animation.scale_track_interpolate(ti, wt))
	var segments := curve_segments()
	if segments.is_empty():
		return
	for raw in segments:
		if not (raw is Dictionary):
			continue
		var record := raw as Dictionary
		var family := str(record.get("family", ""))
		if family != "cubic" and family != "preset":
			continue
		var obj_id := str(record.get("object", ""))
		var channel := str(record.get("channel", ""))
		if applied_channels.has(obj_id + ":" + channel):
			continue
		var wt := wrapped_object_time(obj_id, channel, t)
		var start := float(record.get("start", 0.0))
		var end := float(record.get("end", 0.0))
		if wt < start - 0.000001 or wt > end + 0.000001:
			continue
		var node: Node3D = nodes.get(obj_id) as Node3D
		if node == null or not is_instance_valid(node):
			continue
		var track := get_track(obj_id, channel)
		if track < 0:
			continue
		var v0: Variant = _track_key_value_at(track, start)
		var v1: Variant = _track_key_value_at(track, end)
		if v0 == null or v1 == null:
			continue
		var value: Variant = _evaluate_curve_record(record, channel, v0, v1, wt)
		_apply_channel_value(node, channel, value)


func _apply_channel_value(node: Node3D, channel: String, value: Variant) -> void:
	match channel:
		"position":
			if value is Vector3:
				node.position = value as Vector3
		"rotation":
			if value is Quaternion:
				node.quaternion = (value as Quaternion).normalized()
		"scale":
			if value is Vector3:
				node.scale = value as Vector3


## Bakes all active cubic/preset curve records onto an external export Animation
## clone without mutating the live document track or keyframe count.
func bake_curves_onto_animation(export_anim: Animation, name_remap: Dictionary = {}) -> void:
	if export_anim == null:
		return
	for raw in curve_segments():
		if not (raw is Dictionary):
			continue
		var record := raw as Dictionary
		var family := str(record.get("family", ""))
		if family != "cubic" and family != "preset":
			continue
		var obj_id := str(record.get("object", ""))
		var channel := str(record.get("channel", ""))
		if obj_id == "" or not (channel in CHANNELS):
			continue
		var live_node: Node3D = nodes.get(obj_id) as Node3D
		if live_node == null:
			continue
		var exported_name := str(name_remap.get(str(live_node.name), str(live_node.name)))
		var track_path := NodePath("%s:%s" % [exported_name, channel])
		var track_type := int(TRACK_TYPES.get(channel, Animation.TYPE_VALUE))
		var ti := export_anim.find_track(track_path, track_type)
		if ti < 0:
			continue
		var start := float(record.get("start", 0.0))
		var end := float(record.get("end", 0.0))
		if end <= start + 0.000001:
			continue
		var v0: Variant = null
		var v1: Variant = null
		for ki in range(export_anim.track_get_key_count(ti)):
			var kt := export_anim.track_get_key_time(ti, ki)
			if v0 == null and absf(kt - start) <= 0.002:
				v0 = export_anim.track_get_key_value(ti, ki)
			if absf(kt - end) <= 0.002:
				v1 = export_anim.track_get_key_value(ti, ki)
		if v0 == null or v1 == null:
			continue
		for ki in range(export_anim.track_get_key_count(ti) - 1, -1, -1):
			var kt := export_anim.track_get_key_time(ti, ki)
			if kt > start + 0.000001 and kt < end - 0.000001:
				export_anim.track_remove_key(ti, ki)
		var sample_fps := maxf(24.0, float(fps))
		var steps := clampi(int(round((end - start) * sample_fps)), 2, 120)
		for step_idx in range(1, steps):
			var sample_time := lerpf(start, end, float(step_idx) / float(steps))
			var sample_value: Variant = _evaluate_curve_record(record, channel, v0, v1, sample_time)
			var inserted_idx := -1
			match channel:
				"position":
					inserted_idx = export_anim.position_track_insert_key(ti, sample_time, _as_vec3(sample_value))
				"rotation":
					inserted_idx = export_anim.rotation_track_insert_key(ti, sample_time, _as_quat(sample_value))
				"scale":
					inserted_idx = export_anim.scale_track_insert_key(ti, sample_time, _as_vec3(sample_value))
			if inserted_idx >= 0:
				export_anim.track_set_key_transition(ti, inserted_idx, 1.0)
	for obj in objects:
		var obj_id := str(obj.get("id", ""))
		if obj_id == "" or object_anim_loop(obj_id) == "none":
			continue
		var live_node: Node3D = nodes.get(obj_id) as Node3D
		if live_node == null:
			continue
		var exported_name := str(name_remap.get(str(live_node.name), str(live_node.name)))
		for channel in CHANNELS:
			var src_track := get_track(obj_id, channel)
			if src_track < 0 or animation.track_get_key_count(src_track) < 2:
				continue
			var first_t := animation.track_get_key_time(src_track, 0)
			var last_t := animation.track_get_key_time(src_track, animation.track_get_key_count(src_track) - 1)
			var span := last_t - first_t
			if span <= 0.0001 or duration <= last_t + 0.001:
				continue
			var track_path := NodePath("%s:%s" % [exported_name, channel])
			var track_type := int(TRACK_TYPES.get(channel, Animation.TYPE_VALUE))
			var ti := export_anim.find_track(track_path, track_type)
			if ti < 0:
				continue
			var aloop := object_anim_loop(obj_id)
			var step_dt := 1.0 / maxf(12.0, float(fps))
			if aloop == "repeat":
				var first_val: Variant = sample_channel(obj_id, channel, first_t)
				var last_val: Variant = sample_channel(obj_id, channel, last_t)
				# The jump from the cycle's last value to the next cycle's first
				# value must be shorter than a frame, otherwise a sample just
				# before the boundary (e.g. t=1.999) lands in a backward lerp.
				var wrap_eps := 0.0005
				var cyc_start := last_t
				while cyc_start < duration - 0.002:
					var cyc_end := minf(duration, cyc_start + span)
					# Jump cleanly at cyc_start from last_val to first_val without backward lerp.
					_insert_export_key(export_anim, ti, channel, maxf(last_t, cyc_start - wrap_eps), last_val)
					_insert_export_key(export_anim, ti, channel, cyc_start, first_val)
					var sub := cyc_start + step_dt
					while sub < cyc_end - 0.003:
						_insert_export_key(export_anim, ti, channel, sub, sample_channel(obj_id, channel, sub))
						sub += step_dt
					var tail_t := cyc_end - wrap_eps if cyc_end < duration - wrap_eps else cyc_end
					_insert_export_key(export_anim, ti, channel, tail_t, sample_channel(obj_id, channel, tail_t))
					cyc_start += span
			else:
				var t := last_t + step_dt
				while t <= duration + 0.0001:
					var sample_t := minf(t, duration)
					_insert_export_key(export_anim, ti, channel, sample_t, sample_channel(obj_id, channel, sample_t))
					t += step_dt


func _insert_export_key(export_anim: Animation, ti: int, channel: String, time: float, val: Variant) -> void:
	var idx := -1
	match channel:
		"position":
			idx = export_anim.position_track_insert_key(ti, time, _as_vec3(val))
		"rotation":
			idx = export_anim.rotation_track_insert_key(ti, time, _as_quat(val))
		"scale":
			idx = export_anim.scale_track_insert_key(ti, time, _as_vec3(val))
	if idx >= 0:
		export_anim.track_set_key_transition(ti, idx, 1.0)

func get_key_index_at(id: String, channel: String, time: float, tolerance: float = 0.04) -> int:
	var track := get_track(id, channel)
	if track < 0:
		return -1
	var best := -1
	var best_dist := tolerance
	for ki in range(animation.track_get_key_count(track)):
		var dist := absf(animation.track_get_key_time(track, ki) - time)
		if dist <= best_dist:
			best_dist = dist
			best = ki
	return best

func delete_key(id: String, channel: String, key_index: int) -> void:
	if key_index < 0:
		return
	begin_edit("Delete key")
	var track := get_track(id, channel)
	if track < 0 or key_index >= animation.track_get_key_count(track):
		end_edit()
		return
	# Deleting any key that belongs to a recorded span removes that record in
	# the same undo entry; the remaining keys stay.
	var key_time := float(animation.track_get_key_time(track, key_index))
	animation.track_remove_key(track, key_index)
	var touches_record := false
	for candidate in segments_for(id, channel):
		if key_time >= float(candidate.get("start", 0.0)) - 0.000001 \
				and key_time <= float(candidate.get("end", 0.0)) + 0.000001:
			touches_record = true
			break
	if touches_record:
		_drop_overlapping_records(id, channel, key_time, key_time)
	if animation.track_get_key_count(track) == 0:
		animation.remove_track(track)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	keyframes_changed.emit(id)
	scene_changed.emit()
	if anim_player != null:
		anim_player.seek(current_time, true)

func set_key_time(id: String, channel: String, key_index: int, new_time: float) -> int:
	var track := get_track(id, channel)
	if track < 0 or key_index < 0 or key_index >= animation.track_get_key_count(track):
		return -1
	var old_time := float(animation.track_get_key_time(track, key_index))
	new_time = clampf(snappedf(new_time, 1.0 / float(fps)) if snap else new_time, 0.0, duration)
	var updated_records: Array = []
	var touched_records := false
	for record in segments_for(id, channel):
		var rstart := float(record.get("start", 0.0))
		var rend := float(record.get("end", 0.0))
		if absf(rstart - old_time) <= 0.001:
			touched_records = true
			var next_start := minf(new_time, rend - 0.002)
			new_time = next_start
			var copy := (record as Dictionary).duplicate(true)
			copy["start"] = next_start
			if float(copy["end"]) > float(copy["start"]) + 0.001:
				updated_records.append(copy)
		elif absf(rend - old_time) <= 0.001:
			touched_records = true
			var next_end := maxf(new_time, rstart + 0.002)
			new_time = next_end
			var copy := (record as Dictionary).duplicate(true)
			copy["end"] = next_end
			if float(copy["end"]) > float(copy["start"]) + 0.001:
				updated_records.append(copy)
		else:
			updated_records.append(record)
	var value = animation.track_get_key_value(track, key_index)
	var transition := animation.track_get_key_transition(track, key_index)
	animation.track_remove_key(track, key_index)
	var new_index := _insert_track_value(track, channel, new_time, value)
	if new_index >= 0:
		animation.track_set_key_transition(track, new_index, transition)
	if touched_records:
		_replace_channel_records(id, channel, updated_records)
	animation.length = duration
	_dirty = true
	dirty_changed.emit(true)
	keyframes_changed.emit(id)
	if anim_player != null:
		anim_player.seek(current_time, true)
	_apply_curve_overrides(current_time)
	return new_index

func set_key_value(id: String, channel: String, key_index: int, value: Variant) -> void:
	var track := get_track(id, channel)
	if track < 0 or key_index < 0 or key_index >= animation.track_get_key_count(track):
		return
	animation.track_set_key_value(track, key_index, value)
	_dirty = true
	dirty_changed.emit(true)
	keyframes_changed.emit(id)
	if anim_player != null:
		anim_player.seek(current_time, true)
	_apply_curve_overrides(current_time)

func _remove_keys_outside_duration() -> void:
	if animation == null:
		return
	for ti in range(animation.get_track_count() - 1, -1, -1):
		for ki in range(animation.track_get_key_count(ti) - 1, -1, -1):
			if animation.track_get_key_time(ti, ki) > duration + 0.0001:
				animation.track_remove_key(ti, ki)

func seek(time: float, silent: bool = false) -> void:
	_ensure_player()
	_stop_sequence_playback()
	current_time = clampf(time, 0.0, duration)
	is_playing = false
	if anim_player != null:
		if anim_player.assigned_animation == "":
			anim_player.play(ANIMATION_NAME)
		anim_player.pause()
		anim_player.seek(current_time, true)
	_apply_curve_overrides(current_time)
	if particle_system != null:
		particle_system.evaluate_all(current_time)
	if cloth_system != null:
		cloth_system.evaluate_all(current_time)
	if not silent:
		playback_changed.emit(current_time, false)

func play() -> void:
	_stop_sequence_playback()
	if anim_player == null or duration <= 0.001:
		return
	if current_time >= duration - 0.0001:
		current_time = 0.0
	if anim_player.assigned_animation != ANIMATION_NAME:
		anim_player.play(ANIMATION_NAME)
	else:
		anim_player.play()
	# Keep the current playhead when resuming, then let the player run.
	anim_player.seek(current_time, true)
	is_playing = true
	_last_emitted_time = current_time
	playback_changed.emit(current_time, true)

func pause() -> void:
	_stop_sequence_playback()
	if anim_player != null:
		current_time = anim_player.current_animation_position
		anim_player.pause()
	is_playing = false
	playback_changed.emit(current_time, false)

func toggle_play() -> void:
	if is_playing:
		pause()
	else:
		play()

func stop() -> void:
	seek(0.0)

# -------------------------------------------------------------------------
# Sequence transport (clip lane). Clip time and sequence time are two clocks;
# only one of them may run at a time.
# -------------------------------------------------------------------------

## Stop the sequence clock (and its audio/video) before the clip transport
## takes over. The playhead itself is left where the sequence was.
func _stop_sequence_playback() -> void:
	_sequence_playing = false
	if animation_system != null:
		animation_system.pause_sequence()
	if media_system != null:
		media_system.pause_sequence()

## Keep `doc.animation` and `doc.duration` tied to the active clip when the
## animation system switches clips during a sequence seek.
func _adopt_active_animation() -> void:
	if animation_system == null:
		return
	var active: Animation = animation_system.active_animation()
	if active == null or active == animation:
		return
	animation = active
	duration = maxf(0.04, animation.length)
	current_time = clampf(current_time, 0.0, duration)
	_refresh_animation()

func sequence_duration() -> float:
	if animation_system == null:
		return duration
	return animation_system.sequence_duration()

func sequence_time() -> float:
	if animation_system == null:
		return current_time
	return animation_system.sequence_time()

func seek_sequence(time: float, silent: bool = false) -> void:
	if animation_system == null:
		return
	is_playing = false
	if anim_player != null:
		anim_player.pause()
	animation_system.seek_sequence(time)
	_adopt_active_animation()
	current_time = animation_system.active_local_time()
	var seq_time: float = animation_system.sequence_time()
	if media_system != null:
		media_system.seek_sequence(seq_time, _sequence_playing)
	# A paused seek must leave particles and cloth exactly where a render of the
	# same frame would put them; both simulate against the sequence clock.
	if particle_system != null:
		particle_system.evaluate_all(seq_time)
	if cloth_system != null:
		cloth_system.evaluate_all(seq_time)
	if not silent:
		playback_changed.emit(current_time, _sequence_playing)

func play_sequence() -> void:
	if animation_system == null or sequence_duration() <= 0.001:
		return
	is_playing = false
	if anim_player != null:
		anim_player.pause()
	_sequence_playing = true
	animation_system.play_sequence()
	if media_system != null:
		media_system.play_sequence(animation_system.sequence_time())
	current_time = animation_system.active_local_time()
	_last_emitted_time = current_time
	playback_changed.emit(current_time, true)

func pause_sequence() -> void:
	if animation_system == null:
		return
	_sequence_playing = false
	animation_system.pause_sequence()
	if media_system != null:
		media_system.pause_sequence()
	current_time = animation_system.active_local_time()
	playback_changed.emit(current_time, false)

func stop_sequence() -> void:
	if animation_system == null:
		return
	_sequence_playing = false
	animation_system.stop_sequence()
	if media_system != null:
		media_system.stop_sequence()
	_adopt_active_animation()
	current_time = animation_system.active_local_time()
	playback_changed.emit(current_time, false)

func is_sequence_playing() -> bool:
	return _sequence_playing

## The clip lane and sheets must call this document method, never the animation
## system directly, so `doc.animation` can never point at a stale clip.
func set_active_clip(id: String) -> void:
	if animation_system == null:
		return
	animation_system.set_active_clip(id)
	var active: Animation = animation_system.active_animation()
	if active != null:
		animation = active
		duration = maxf(0.04, animation.length)
		current_time = clampf(current_time, 0.0, duration)
	_refresh_animation()
	active_clip_changed.emit(id)

func active_clip_id() -> String:
	if animation_system == null:
		return ""
	return animation_system.active_clip_id()

func set_loop(enabled: bool) -> void:
	loop = enabled
	if animation != null:
		animation.loop_mode = Animation.LOOP_LINEAR if enabled else Animation.LOOP_NONE
	_dirty = true
	dirty_changed.emit(true)

func set_fps(value: int) -> void:
	fps = clampi(value, 1, 120)
	_dirty = true
	dirty_changed.emit(true)
	playback_changed.emit(current_time, is_playing)

func set_duration(value: float) -> void:
	duration = clampf(value, 0.25, 3600.0)
	if animation != null:
		animation.length = duration
		_remove_keys_outside_duration()
	current_time = clampf(current_time, 0.0, duration)
	if anim_player != null:
		anim_player.seek(current_time, true)
	_apply_curve_overrides(current_time)
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	playback_changed.emit(current_time, is_playing)

func set_interpolation(mode: String) -> void:
	interpolation = mode if mode in ["linear", "cubic"] else "linear"
	if animation != null:
		for ti in range(animation.get_track_count()):
			animation.track_set_interpolation_type(ti, _interpolation_value())
	_dirty = true
	dirty_changed.emit(true)
	keyframes_changed.emit("")

func frame_to_time(frame: int) -> float:
	return clampf(float(frame) / float(fps), 0.0, duration)

func time_to_frame(time: float) -> int:
	return int(round(time * float(fps)))

func format_timecode(time: float) -> String:
	var total_frames := int(round(time * float(fps)))
	var secs := total_frames / fps
	var frames := total_frames % fps
	return "%02d:%02d:%02d" % [secs / 60, secs % 60, frames]

func nearest_key_time(direction: int) -> float:
	var times: Array = []
	var object_ids: Array = [selected_id] if selected_id != "" else []
	if object_ids.is_empty():
		for obj in objects:
			object_ids.append(str(obj["id"]))
	for id in object_ids:
		for channel in CHANNELS:
			for key in get_channel_keys(str(id), channel):
				var t: float = key["time"]
				if not times.has(t):
					times.append(t)
	times.sort()
	var best := current_time
	if direction > 0:
		best = duration
		for t in times:
			if t > current_time + 0.001:
				best = t
				break
	else:
		best = 0.0
		for i in range(times.size() - 1, -1, -1):
			if times[i] < current_time - 0.001:
				best = times[i]
				break
	return best

func get_animation_time() -> float:
	if anim_player != null and is_playing:
		return anim_player.current_animation_position
	return current_time

# -------------------------------------------------------------------------
# History
# -------------------------------------------------------------------------

func begin_edit(label_text: String) -> void:
	if _loading:
		return
	if _edit_snapshot.is_empty():
		Diag.note("edit", label_text)
		_edit_snapshot = to_data()
		_edit_label = label_text

func end_edit() -> void:
	if _edit_snapshot.is_empty():
		return
	var before := JSON.stringify(_edit_snapshot)
	var after := JSON.stringify(to_data())
	if before != after:
		_push_history(_edit_label, _edit_snapshot)
	_edit_snapshot = {}
	_edit_label = ""


## The one place an undo entry enters the stack, so the dirty/history fan-out
## can never drift from the stack itself.
func _push_history(label_text: String, data: Dictionary) -> void:
	_undo_stack.append({"label": label_text, "data": data})
	if _undo_stack.size() > HISTORY_LIMIT:
		_undo_stack.pop_front()
	_redo_stack.clear()
	_history_marks += 1
	history_changed.emit()
	_dirty = true
	dirty_changed.emit(true)


func cancel_edit() -> void:
	if _edit_snapshot.is_empty():
		return
	var snapshot := _edit_snapshot
	_edit_snapshot = {}
	_edit_label = ""
	_apply_snapshot(snapshot)


## True while a begin_edit()/end_edit() transaction is open. The timeline uses
## this to decide whether a two-finger gesture must cancel an edit it started.
func has_open_edit() -> bool:
	return not _edit_snapshot.is_empty()

func can_undo() -> bool:
	return not _undo_stack.is_empty()

func can_redo() -> bool:
	return not _redo_stack.is_empty()

## Read-only history depth. It never pushes, pops, trims or opens an edit, and
## it exposes no array; suites use it to prove one action is one undo entry.
func history_size() -> int:
	return _undo_stack.size()

func undo_label() -> String:
	return str(_undo_stack.back().get("label", "Action")) if not _undo_stack.is_empty() else ""

func redo_label() -> String:
	return str(_redo_stack.back().get("label", "Action")) if not _redo_stack.is_empty() else ""

func undo() -> void:
	if _undo_stack.is_empty():
		return
	var current := to_data()
	var entry: Dictionary = _undo_stack.pop_back()
	_redo_stack.append({"label": entry["label"], "data": current})
	_apply_snapshot(entry["data"])
	_dirty = true
	dirty_changed.emit(true)
	history_changed.emit()

func redo() -> void:
	if _redo_stack.is_empty():
		return
	var current := to_data()
	var entry: Dictionary = _redo_stack.pop_back()
	_undo_stack.append({"label": entry["label"], "data": current})
	_apply_snapshot(entry["data"])
	_dirty = true
	dirty_changed.emit(true)
	history_changed.emit()

func _apply_snapshot(data: Dictionary) -> void:
	_loading = true
	_clear_runtime()
	_ensure_player()
	_apply_data(data)
	_loading = false
	scene_changed.emit()
	selection_changed.emit(selected_id)
	seek(current_time, true)
	playback_changed.emit(current_time, false)
	tracking_changed.emit()


## Motion tracking (beta): builds or refreshes the tracked camera and its
## bundle empties in one undo step. `spec` comes from
## TrackingSystem.setup_scene(): {camera_id, group_id, fov, keys [[time,
## Vector3, Quaternion]], bundles [[name, Vector3]], fps, duration, clip_id}.
func build_tracking_scene(spec: Dictionary) -> Dictionary:
	begin_edit("Set up tracking scene")
	var clip_fps := maxf(1.0, float(spec.get("fps", fps)))
	fps = clampi(int(round(clip_fps)), 1, 120)
	duration = clampf(float(spec.get("duration", duration)), 0.25, 3600.0)
	if animation != null:
		animation.length = duration
		_remove_keys_outside_duration()
	var keys: Array = spec.get("keys", [])
	var cam_id := str(spec.get("camera_id", ""))
	var cam_obj := get_object(cam_id) if cam_id != "" else {}
	if cam_obj.is_empty() or str(cam_obj.get("kind", "")) != "camera":
		cam_obj = _add_camera_data(_unique_name("Tracked Camera"), Vector3.ZERO, Vector3.ZERO, false)
		cam_id = str(cam_obj["id"])
	cam_obj["camera_fov"] = clampf(float(spec.get("fov", 45.0)), 1.0, 170.0)
	var cam_node: Node3D = nodes.get(cam_id)
	if cam_node != null:
		var cam := cam_node.get_node_or_null("Camera") as Camera3D
		if cam == null:
			for child in cam_node.find_children("*", "Camera3D", true, false):
				cam = child
				break
		if cam != null:
			cam.fov = float(cam_obj["camera_fov"])
	# Replace the camera's transform keys with one key per solved frame.
	if animation != null:
		for channel in ["position", "rotation"]:
			var existing := get_track(cam_id, channel)
			if existing >= 0:
				animation.remove_track(existing)
		if not keys.is_empty():
			var pos_track := _ensure_track(cam_id, "position")
			var rot_track := _ensure_track(cam_id, "rotation")
			animation.track_set_interpolation_type(pos_track, Animation.INTERPOLATION_LINEAR)
			animation.track_set_interpolation_type(rot_track, Animation.INTERPOLATION_LINEAR)
			var previous := Quaternion.IDENTITY
			for i in range(keys.size()):
				var key: Array = keys[i]
				var time := clampf(float(key[0]), 0.0, duration)
				var q: Quaternion = (key[2] as Quaternion).normalized()
				# Keep consecutive quaternions in one hemisphere.
				if i > 0 and previous.dot(q) < 0.0:
					q = -q
				previous = q
				animation.position_track_insert_key(pos_track, time, key[1] as Vector3)
				animation.rotation_track_insert_key(rot_track, time, q)
	if not keys.is_empty():
		var first: Array = keys[0]
		cam_obj["position"] = first[1]
		cam_obj["rotation"] = (first[2] as Quaternion).normalized()
		_apply_pose_to_node(cam_id, first[1], cam_obj["rotation"], Vector3.ONE)
	# Bundles as empties under one group.
	var group_id := str(spec.get("group_id", ""))
	var bundles: Array = spec.get("bundles", [])
	var group_obj := get_object(group_id) if group_id != "" else {}
	if not group_obj.is_empty():
		for child in child_ids(group_id):
			_delete_object_raw(child)
	if bundles.is_empty():
		if not group_obj.is_empty():
			_delete_object_raw(group_id)
		group_id = ""
	else:
		if group_obj.is_empty() or str(group_obj.get("kind", "")) != "group":
			group_obj = _new_object_data("group", "Tracking", Vector3.ZERO)
			objects.append(group_obj)
			_spawn_object(group_obj)
			group_id = str(group_obj["id"])
		for item in bundles:
			var entry: Array = item
			var empty := _new_object_data("empty", str(entry[0]), entry[1] as Vector3)
			empty["parent_id"] = group_id
			empty["scale"] = Vector3(0.15, 0.15, 0.15)
			objects.append(empty)
			_spawn_object(empty)
		_apply_object_hierarchy()
	var clip := str(spec.get("clip_id", ""))
	if clip != "" and media_system != null:
		media_system.update_video_reference(clip, {"start": 0.0, "visible": true})
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	scene_changed.emit()
	keyframes_changed.emit(cam_id)
	seek(current_time, true)
	playback_changed.emit(current_time, is_playing)
	return {"ok": true, "camera_id": cam_id, "group_id": group_id, "keys": keys.size(), "bundles": bundles.size()}


func mark_saved() -> void:
	_dirty = false
	dirty_changed.emit(false)

func is_dirty() -> bool:
	return _dirty

func set_title(value: String) -> void:
	var clean := value.strip_edges()
	if clean == "":
		return
	title = clean
	_dirty = true
	dirty_changed.emit(true)

# -------------------------------------------------------------------------
# Animation serialization
# -------------------------------------------------------------------------

func _value_to_json(value: Variant) -> Variant:
	if value is Vector3:
		return [value.x, value.y, value.z]
	if value is Quaternion:
		return [value.x, value.y, value.z, value.w]
	if value is Color:
		return [value.r, value.g, value.b, value.a]
	return value

func _json_to_vec3(value: Variant) -> Vector3:
	if value is Vector3:
		return value
	if value is Array and value.size() >= 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	return Vector3.ZERO

func _json_to_quat(value: Variant) -> Quaternion:
	if value is Quaternion:
		return value
	if value is Array and value.size() >= 4:
		var q := Quaternion(float(value[0]), float(value[1]), float(value[2]), float(value[3]))
		return q.normalized()
	return Quaternion.IDENTITY

func _as_vec3(value: Variant) -> Vector3:
	return value if value is Vector3 else _json_to_vec3(value)

func _as_quat(value: Variant) -> Quaternion:
	return value if value is Quaternion else _json_to_quat(value)

func _hex_color(value: String) -> Color:
	return Color.from_string(value, Color(0.66, 0.66, 0.66))

func _load_animation_tracks(anim_data: Dictionary) -> void:
	animation.length = maxf(0.04, float(anim_data.get("length", duration)))
	animation.loop_mode = Animation.LOOP_LINEAR if bool(anim_data.get("loop", loop)) else Animation.LOOP_NONE
	var raw_tracks: Array = anim_data.get("tracks", [])
	for raw in raw_tracks:
		if not raw is Dictionary:
			continue
		var type := int(raw.get("type", Animation.TYPE_VALUE))
		var track := animation.add_track(type)
		animation.track_set_path(track, NodePath(str(raw.get("path", ""))))
		animation.track_set_interpolation_type(track, int(raw.get("interpolation", _interpolation_value())))
		var keys: Array = raw.get("keys", [])
		for key in keys:
			if not key is Dictionary:
				continue
			var time := float(key.get("t", 0.0))
			var value: Variant = key.get("v", null)
			var key_index := -1
			if type == Animation.TYPE_POSITION_3D:
				key_index = animation.position_track_insert_key(track, time, _json_to_vec3(value))
			elif type == Animation.TYPE_ROTATION_3D:
				key_index = animation.rotation_track_insert_key(track, time, _json_to_quat(value))
			elif type == Animation.TYPE_SCALE_3D:
				key_index = animation.scale_track_insert_key(track, time, _json_to_vec3(value))
			else:
				key_index = animation.track_insert_key(track, time, value)
			if key_index >= 0:
				animation.track_set_key_transition(track, key_index, clampf(float(key.get("e", 1.0)), 0.0, 4.0))

func _refresh_animation() -> void:
	if animation == null or anim_player == null:
		return
	animation.length = duration
	animation.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
	# The player always plays the active clip under ANIMATION_NAME. Re-binding
	# here keeps the fast path valid after the animation system swaps clips.
	var library: AnimationLibrary
	if anim_player.has_animation_library(""):
		library = anim_player.get_animation_library("")
	else:
		library = AnimationLibrary.new()
		anim_player.add_animation_library("", library)
	if library.has_animation(ANIMATION_NAME):
		library.remove_animation(ANIMATION_NAME)
	library.add_animation(ANIMATION_NAME, animation)
	anim_player.play(ANIMATION_NAME)
	anim_player.pause()
	anim_player.seek(current_time, true)
	_apply_curve_overrides(current_time)

# -------------------------------------------------------------------------
# Bone keys (shared contract with the rig workstream)
# -------------------------------------------------------------------------

func _bone_track_path(rig_object_id: String, bone: String) -> NodePath:
	return NodePath(rig_system._bone_track_prefix(rig_object_id) + bone)

func _bone_track_typed(rig_object_id: String, bone: String, type: int, create: bool) -> int:
	if animation == null:
		return -1
	var path := _bone_track_path(rig_object_id, bone)
	for ti in range(animation.get_track_count()):
		if animation.track_get_type(ti) == type \
				and animation.track_get_path(ti) == path:
			return ti
	if not create:
		return -1
	var track := animation.add_track(type)
	animation.track_set_path(track, path)
	animation.track_set_interpolation_type(track, _interpolation_value())
	return track

func _bone_track(rig_object_id: String, bone: String, create: bool) -> int:
	return _bone_track_typed(rig_object_id, bone, Animation.TYPE_ROTATION_3D, create)

func insert_pose_channel(rig_object_id: String, bone: String, channel: String, value: Variant) -> int:
	var type := -1
	match channel:
		"position":
			type = Animation.TYPE_POSITION_3D
		"rotation":
			type = Animation.TYPE_ROTATION_3D
		"scale":
			type = Animation.TYPE_SCALE_3D
		_:
			return -1
	var track := _bone_track_typed(rig_object_id, bone, type, true)
	if track < 0:
		return -1
	var stored: Variant = value
	if channel == "rotation":
		var q: Quaternion = value if value is Quaternion else _json_to_quat(value)
		stored = q.normalized() if (q as Quaternion).length_squared() > 0.000001 else Quaternion.IDENTITY
	else:
		stored = _json_to_vec3(value)
	# An existing key at the same time is updated in place; otherwise the
	# channel gets a new key.
	var index := animation.track_find_key(track, current_time, Animation.FIND_MODE_EXACT)
	if index >= 0:
		animation.track_set_key_value(track, index, stored)
	else:
		match channel:
			"position":
				index = animation.position_track_insert_key(track, current_time, stored)
			"rotation":
				index = animation.rotation_track_insert_key(track, current_time, stored)
			"scale":
				index = animation.scale_track_insert_key(track, current_time, stored)
	if index >= 0:
		_dirty = true
		dirty_changed.emit(true)
		keyframes_changed.emit(rig_object_id)
	return index

func insert_bone_key(rig_object_id: String, bone: String, rotation: Quaternion) -> int:
	return insert_pose_channel(rig_object_id, bone, "rotation", rotation)

func get_bone_keys(rig_object_id: String, bone: String) -> Array:
	var result: Array = []
	var track := _bone_track(rig_object_id, bone, false)
	if track < 0:
		return result
	for ki in range(animation.track_get_key_count(track)):
		result.append({
			"time": float(animation.track_get_key_time(track, ki)),
			"value": animation.track_get_key_value(track, ki),
			"index": ki,
		})
	return result

func delete_bone_key(rig_object_id: String, bone: String, index: int) -> void:
	var track := _bone_track(rig_object_id, bone, false)
	if track < 0 or index < 0 or index >= animation.track_get_key_count(track):
		return
	animation.track_remove_key(track, index)
	_dirty = true
	dirty_changed.emit(true)
	keyframes_changed.emit(rig_object_id)

func sample_bone(rig_object_id: String, bone: String, time: float) -> Quaternion:
	var track := _bone_track(rig_object_id, bone, false)
	if track < 0 or animation.track_get_key_count(track) == 0:
		return Quaternion.IDENTITY
	var value: Quaternion = animation.rotation_track_interpolate(track, time)
	return value.normalized()

func insert_pose_keys(rig_object_id: String, pose: Dictionary) -> void:
	var bones: Dictionary = pose
	if pose.get("bones", null) is Dictionary:
		bones = pose["bones"]
	for bone in bones.keys():
		var value: Variant = bones[bone]
		if value is Dictionary and ((value as Dictionary).has("p") or (value as Dictionary).has("r") or (value as Dictionary).has("s")):
			var channels: Dictionary = value
			if channels.has("p"):
				insert_pose_channel(rig_object_id, str(bone), "position", channels["p"])
			if channels.has("r"):
				insert_pose_channel(rig_object_id, str(bone), "rotation", channels["r"])
			if channels.has("s"):
				insert_pose_channel(rig_object_id, str(bone), "scale", channels["s"])
		elif value is Quaternion or value is Array:
			# Legacy pose: a bare quaternion per bone writes rotation only.
			insert_bone_key(rig_object_id, str(bone), _json_to_quat(value))

func set_autokey(enabled: bool) -> void:
	autokey = enabled
	_dirty = true
	dirty_changed.emit(true)

func set_snap(enabled: bool) -> void:
	snap = enabled
	_dirty = true
	dirty_changed.emit(true)

func set_sky_hdri(rel_path: String, exposure: float = -1.0, rotation_deg: float = INF) -> void:
	begin_edit("Set Sky HDRI")
	sky_mode = "hdri" if rel_path != "" else "studio"
	sky_hdri_path = rel_path
	if exposure >= 0.0:
		sky_hdri_exposure = clampf(exposure, 0.05, 8.0)
	if is_finite(rotation_deg):
		sky_hdri_rotation = rotation_deg
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	sky_changed.emit()
	scene_changed.emit()

func set_sky_mode(mode: String) -> void:
	if not mode in SKY_MODES or mode == sky_mode:
		return
	if mode == "hdri" and sky_hdri_path == "":
		return
	begin_edit("Set World")
	sky_mode = mode
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	sky_changed.emit()
	scene_changed.emit()

func clear_sky_hdri() -> void:
	begin_edit("Clear Sky HDRI")
	sky_mode = "procedural"
	sky_hdri_path = ""
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	sky_changed.emit()
	scene_changed.emit()

func set_sky_properties(exposure: float, rotation_deg: float) -> void:
	begin_edit("Adjust Sky")
	sky_hdri_exposure = clampf(exposure, 0.05, 8.0)
	sky_hdri_rotation = wrapf(rotation_deg, -360.0, 360.0)
	end_edit()
	_dirty = true
	dirty_changed.emit(true)
	sky_changed.emit()

# -------------------------------------------------------------------------
# Render helpers
# -------------------------------------------------------------------------

## World units covered by one UI pixel at `point`, for `view` drawn into a
## stage `ui_height` UI pixels tall. Perspective: 2·depth·tan(fov/2)/height,
## with depth measured along the view axis (not the straight distance, which
## would grow markers toward the screen edges). Orthographic: size/height.
static func world_per_pixel(view: Camera3D, point: Vector3, ui_height: float) -> float:
	if view == null:
		return 0.0
	var height := ui_height
	if height <= 0.0:
		var vp := view.get_viewport()
		height = vp.get_visible_rect().size.y if vp != null else 0.0
	if height <= 0.0:
		return 0.0
	if view.projection == Camera3D.PROJECTION_ORTHOGONAL:
		return view.size / height
	var forward := -view.global_transform.basis.z.normalized()
	var depth := maxf(view.near, (point - view.global_position).dot(forward))
	return 2.0 * depth * tan(deg_to_rad(view.fov) * 0.5) / height

func update_marker_scales(view: Camera3D, _ui_height: float = 0.0) -> void:
	# Camera and light markers are fixed objects in the world: one scale,
	# MARKER_WORLD_SCALE, whatever the zoom, field of view or projection, so
	# they keep their size relative to the scene. Markers behind the editor
	# camera or too close to it are hidden so one cannot clip across the view.
	if view == null:
		return
	var cam_pos := view.global_position
	for id in nodes:
		var node: Node3D = nodes[id]
		if node == null or not is_instance_valid(node):
			continue
		var marker := node.get_node_or_null("Marker") as Node3D
		if marker == null:
			continue
		if markers_hidden:
			if marker.visible:
				marker.visible = false
			continue
		var dist := cam_pos.distance_to(node.global_position)
		# A gizmo is a locator, not a miniature object: keep it large enough to
		# read as a camera or light instead of a speck, and let the selection
		# brighten it so the outliner and the viewport agree.
		var target_scale := Vector3.ONE * MARKER_WORLD_SCALE
		if not marker.scale.is_equal_approx(target_scale):
			marker.scale = target_scale
		var bright := str(id) == selected_id
		if not marker.has_meta("kinema_marker_bright") or bool(marker.get_meta("kinema_marker_bright")) != bright:
			marker.set_meta("kinema_marker_bright", bright)
			_tint_marker(marker, bright)
		var should_show := dist > 0.6 and not view.is_position_behind(node.global_position)
		if marker.visible != should_show:
			marker.visible = should_show

## Brighten every body surface together. The marker is normally one
## MeshInstance3D with one surface per body part, so a single material walk
## keeps the block, barrel and ring in step. A future group-of-meshes marker
## still works because the walk visits every MeshInstance3D underneath.
func _tint_marker(marker: Node3D, bright: bool) -> void:
	var colors: Array = marker.get_meta("kinema_marker_colors", [])
	var color_index := 0
	var stack: Array[Node] = [marker]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		if not node is MeshInstance3D:
			continue
		var mesh_instance := node as MeshInstance3D
		var mesh := mesh_instance.mesh
		if mesh == null:
			continue
		for surface in range(mesh.get_surface_count()):
			var material := mesh_instance.get_surface_override_material(surface)
			if material == null:
				material = mesh_instance.get_active_material(surface)
			if material is StandardMaterial3D:
				var base := Color(0.5, 0.5, 0.5)
				if color_index < colors.size():
					base = colors[color_index] as Color
				var tint := base.lerp(Color(0.94, 0.94, 0.94), 0.38) if bright else base
				(material as StandardMaterial3D).albedo_color = tint
				(material as StandardMaterial3D).emission = tint * MARKER_EMISSION
			color_index += 1

func get_scene_bounds() -> AABB:
	var result := AABB()
	var first := true
	for obj in objects:
		var kind := str(obj.get("kind", ""))
		if kind == "camera" or kind == "light":
			continue
		var box := get_object_aabb(str(obj.get("id", "")))
		if box.size == Vector3.ZERO:
			continue
		if first:
			result = box
			first = false
		else:
			result = result.merge(box)
	return result

func get_object_aabb(id: String) -> AABB:
	var node: Node3D = nodes.get(id)
	if node == null:
		return AABB()
	return _node_world_aabb(node)

# -------------------------------------------------------------------------
# Import hierarchy
# -------------------------------------------------------------------------
#
# Imported glTF/GLB objects keep their generated node tree live. The document
# stores UI overrides (visibility, empty-part transforms and the selected part
# path); the part list itself is derived from the loaded model on every call.

## One entry per listed Node3D descendant of the import's generated model, in
## deterministic tree order. Returns [] for a non-import, a missing object or a
## model that failed to load.
func import_parts(id: String) -> Array:
	var model := _import_model_node(id)
	if model == null:
		return []
	var root: Node3D = nodes.get(id) as Node3D
	if root == null:
		return []
	var obj := get_object(id)
	if not _exposes_import_parts(str(obj.get("model", ""))):
		# Spec §8 keeps Wavefront OBJ a single mesh row. Its runtime parser
		# still builds a wrapper tree, so the format gate lives here rather
		# than in every caller.
		return []
	var parts: Array = []
	var index := {}
	_collect_import_parts(model, "Model", 1, "", root, parts, index)
	return parts


## glTF/GLB, FBX, and Godot native scenes carry a scene hierarchy. OBJ is
## imported as one flat mesh by design.
func _exposes_import_parts(model_rel_path: String) -> bool:
	var extension := model_rel_path.get_extension().to_lower()
	return extension in ["gltf", "glb", "fbx", "tscn", "scn"]


func get_import_part_node(id: String, part_path: String) -> Node3D:
	if part_path == "":
		return null
	var node: Node3D = _resolve_import_part_node(id, part_path)
	if node == null:
		return null
	# Only listed parts are selectable: the Model wrapper and arbitrary children
	# of the model are not part rows.
	for part in import_parts(id):
		if str(part.get("path", "")) == part_path:
			return node
	return null


func set_import_part_visible(id: String, part_path: String, visible: bool) -> void:
	var node := get_import_part_node(id, part_path)
	if node == null:
		return
	var obj := get_object(id)
	if obj.is_empty():
		return
	begin_edit("Toggle part visibility")
	node.visible = visible
	var overrides: Dictionary = obj.get("part_visibility", {})
	var copy := overrides.duplicate()
	copy[part_path] = visible
	obj["part_visibility"] = copy
	end_edit()
	object_changed.emit(id)
	scene_changed.emit()


## Imported empty transform nodes are real transform anchors, like scene
## Empty objects. Mesh, light, camera and skeleton rows stay selection-only so
## a part tap can never silently move the whole import root.
func is_import_part_transformable(id: String, part_path: String) -> bool:
	var node := get_import_part_node(id, part_path)
	return node != null and _import_part_kind(node) == "empty"


## Commit one empty-part transform edit. Joint-proxy imports keep their bone
## pose as the source of truth (the rig frame hook syncs the node every frame),
## while flat imports store a local override on the import object so the edit
## survives save/load and undo snapshots.
func set_import_part_transform(id: String, part_path: String, position: Vector3,
		rotation: Quaternion, p_scale: Vector3) -> bool:
	var node := get_import_part_node(id, part_path)
	if node == null or _import_part_kind(node) != "empty":
		return false
	var next_rotation := rotation.normalized()
	if _vec3_close(node.position, position, 0.00001) \
			and node.quaternion.angle_to(next_rotation) <= deg_to_rad(0.01) \
			and _vec3_close(node.scale, p_scale, 0.00001):
		return true
	if _joint_proxy_bone_for_part(id, part_path) != "":
		# A proxy edit only exists through the bone pose. If the rig cannot
		# apply it, report failure instead of silently dropping the drag.
		if rig_system == null or not rig_system.set_joint_proxy_node_transform(
				id, part_path, position, next_rotation, p_scale):
			return false
	else:
		node.position = position
		node.quaternion = next_rotation
		node.scale = p_scale
		var obj := get_object(id)
		if not obj.is_empty():
			var overrides: Dictionary = obj.get("part_transforms", {})
			var copy: Dictionary = overrides.duplicate(true)
			copy[part_path] = {
				"position": position,
				"rotation": next_rotation,
				"scale": p_scale,
			}
			obj["part_transforms"] = copy
	_dirty = true
	dirty_changed.emit(true)
	transform_changed.emit(id)
	return true


## The joint-proxy bone that drives a part node, or "" when the part is not
## part of an adopted imported rig.
func _joint_proxy_bone_for_part(id: String, part_path: String) -> String:
	if rig_system == null:
		return ""
	var rig: Dictionary = rig_system.get_rig(id)
	if rig.is_empty() or not bool(rig.get("joint_proxy", false)):
		return ""
	var rel := part_path.trim_prefix("Model/")
	var paths: Array = rig.get("joint_node_paths", [])
	var index := paths.find(rel)
	var bones: Array = rig.get("bones", [])
	if index < 0 or index >= bones.size():
		return ""
	return str((bones[index] as Dictionary).get("name", ""))


func get_import_part_aabb(id: String, part_path: String) -> AABB:
	var node := get_import_part_node(id, part_path)
	if node == null:
		return AABB()
	# AABB() is reserved for invalid input. Hidden parts still answer their
	# world bounds here; the stage applies the visibility gate through
	# get_selected_part_aabb().
	return _node_world_aabb(node, true)


func set_selected_part(id: String, part_path: String) -> void:
	if get_import_part_node(id, part_path) == null:
		return
	# Store the part first: set_selection() clears a part that belongs to a
	# different root, but never the part of the root we are selecting.
	selected_part_object_id = id
	selected_part_path = part_path
	set_selection(id)
	part_selection_changed.emit(id, part_path)


func clear_selected_part() -> void:
	if selected_part_object_id == "" and selected_part_path == "":
		return
	selected_part_object_id = ""
	selected_part_path = ""
	part_selection_changed.emit("", "")


func get_selected_part_aabb() -> AABB:
	if selected_part_object_id == "" or selected_part_path == "":
		return AABB()
	# One derived list per query: resolve validity and effective visibility
	# from the same snapshot instead of calling import_parts() twice.
	var entry: Dictionary = {}
	for part in import_parts(selected_part_object_id):
		if str(part.get("path", "")) == selected_part_path:
			entry = part
			break
	if entry.is_empty() or not bool(entry.get("effective_visible", false)):
		return AABB()
	var node := _resolve_import_part_node(selected_part_object_id, selected_part_path)
	if node == null:
		return AABB()
	return _node_world_aabb(node)


func _import_model_node(id: String) -> Node3D:
	var obj := get_object(id)
	if obj.is_empty() or str(obj.get("kind", "")) != "import":
		return null
	var root: Node3D = nodes.get(id) as Node3D
	if root == null:
		return null
	return root.get_node_or_null("Model") as Node3D


func _resolve_import_part_node(id: String, part_path: String) -> Node3D:
	var root: Node3D = nodes.get(id) as Node3D
	if root == null or not part_path.begins_with("Model/"):
		return null
	return root.get_node_or_null(NodePath(part_path)) as Node3D


func _collect_import_parts(container: Node3D, prefix: String, depth: int,
		listed_parent: String, root: Node3D, out: Array, index: Dictionary) -> void:
	for child in container.get_children():
		if not (child is Node3D):
			continue
		var part := child as Node3D
		var path := prefix + "/" + str(part.name)
		# The parent entry is appended before its children recurse, so the
		# whole subtree relation is derived in one pass without a nested scan.
		if listed_parent != "" and index.has(listed_parent):
			out[int(index[listed_parent])]["has_children"] = true
		index[path] = out.size()
		out.append({
			"path": path,
			"name": str(part.name),
			"kind": _import_part_kind(part),
			"depth": depth,
			"parent": listed_parent,
			"has_children": false,
			"visible": part.visible,
			"effective_visible": _visible_through(part, root),
		})
		_collect_import_parts(part, path, depth + 1, path, root, out, index)


func _import_part_kind(node: Node3D) -> String:
	if node is Skeleton3D:
		return "skeleton"
	if node is Light3D:
		return "light"
	if node is Camera3D:
		return "camera"
	if node is MeshInstance3D:
		return "mesh"
	return "empty"


func _visible_through(node: Node3D, root: Node3D) -> bool:
	var current: Node = node
	while current != null:
		if current is Node3D and not (current as Node3D).visible:
			return false
		if current == root:
			break
		current = current.get_parent()
	return true


func _apply_import_part_visibility(node: Node3D, obj: Dictionary) -> void:
	var overrides: Variant = obj.get("part_visibility", {})
	if not (overrides is Dictionary):
		return
	var id := str(obj.get("id", ""))
	for path in overrides.keys():
		var part := _resolve_import_part_node(id, str(path))
		if part == null:
			# The runtime node may not be registered in `nodes` yet during
			# spawn; resolve directly from the fresh import object then.
			part = node.get_node_or_null(NodePath(str(path))) as Node3D
		if part != null:
			part.visible = bool(overrides[path])


func _apply_import_part_transforms(node: Node3D, obj: Dictionary) -> void:
	var overrides: Variant = obj.get("part_transforms", {})
	if not (overrides is Dictionary):
		return
	var id := str(obj.get("id", ""))
	for path in overrides.keys():
		var raw: Variant = overrides[path]
		if not (raw is Dictionary):
			continue
		var part := _resolve_import_part_node(id, str(path))
		if part == null:
			part = node.get_node_or_null(NodePath(str(path))) as Node3D
		if part == null:
			continue
		part.position = _as_vec3(raw.get("position", Vector3.ZERO))
		part.quaternion = _as_quat(raw.get("rotation", Quaternion.IDENTITY))
		part.scale = _as_vec3(raw.get("scale", Vector3.ONE))


func _node_world_aabb(root: Node3D, include_hidden: bool = false) -> AABB:
	var result := AABB()
	var first := true
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		if node is Light3D:
			# Light nodes carry a large editor gizmo AABB that is not visible
			# geometry. Only their small marker mesh below should affect
			# framing, picking and selection outlines.
			continue
		if node is VisualInstance3D:
			var vi := node as VisualInstance3D
			# Hidden marker meshes must not contribute bounds. A camera marker
			# a metre from the editor camera would otherwise project across the
			# whole viewport and swallow taps meant for nearby lights.
			if (not include_hidden and not vi.visible) or vi.name == "Marker":
				continue
			var local := vi.get_aabb()
			var xf := vi.global_transform
			var world := xf * local
			if first:
				result = world
				first = false
			else:
				result = result.merge(world)
	return result
