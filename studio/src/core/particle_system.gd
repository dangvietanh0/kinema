extends RefCounted
## Deep Deterministic 3D Particle System for Prodot Studio.
##
## Evaluates emitters deterministically at any timeline timestamp `t` using a
## fixed 60 Hz step with periodic snapshot caching, and renders through real
## MultiMeshInstance3D nodes. Because evaluation is deterministic and seeded,
## timeline scrubbing (seek), real-time playback, and SequenceRenderer PNG/MP4
## frame captures all produce exact, reproducible particles.

const PRESET_IDS := ["fire", "smoke", "sparks", "rain", "snow", "dust", "explosion", "fountain"]
const EMITTER_SHAPES := ["point", "sphere", "box", "cone", "ring"]
const MESH_SHAPES := ["quad", "sphere", "box", "crystal", "spark"]
const SIZE_CURVES := ["linear", "ease_out", "bell"]
const BLEND_MODES := ["mix", "add"]
const SIM_DT := 1.0 / 60.0
const SNAPSHOT_STEP := 0.5

var _document = null
var _emitters: Dictionary = {}   # object_id -> {node: MultiMeshInstance3D, sim: Dictionary}
var _last_eval_time := -1.0


func setup(document) -> void:
	_document = document


func reset() -> void:
	for id in _emitters.keys():
		var entry: Dictionary = _emitters[id]
		var mm: Node = entry.get("node")
		if mm != null and is_instance_valid(mm):
			if mm.get_parent() != null:
				mm.get_parent().remove_child(mm)
			mm.queue_free()
	_emitters.clear()
	_last_eval_time = -1.0


# -------------------------------------------------------------------------
# Defaults, Presets & Normalization
# -------------------------------------------------------------------------

static func default_particle(preset_id: String = "fire") -> Dictionary:
	var base := {
		"preset": preset_id if preset_id in PRESET_IDS else "custom",
		"enabled": true,
		"emitter_shape": "cone",
		"shape_radius": 0.25,
		"shape_extents": Vector3(0.5, 0.2, 0.5),
		"world_space": true,
		"rate": 36.0,
		"burst_count": 0,
		"burst_interval": 1.0,
		"max_particles": 400,
		"start_time": 0.0,
		"duration": 8.0,
		"loop": true,
		"seed": 1337,
		"lifetime_min": 0.7,
		"lifetime_max": 1.3,
		"initial_speed_min": 1.6,
		"initial_speed_max": 2.8,
		"spread_deg": 24.0,
		"direction": Vector3.UP,
		"gravity": Vector3(0.0, 1.2, 0.0),
		"drag": 0.4,
		"turbulence_strength": 1.2,
		"turbulence_scale": 1.6,
		"orbit_velocity": 0.0,
		"use_force_fields": true,
		"collide_ground": false,
		"collide_scene": false,
		"bounce": 0.45,
		"friction": 0.2,
		"die_on_collide": false,
		"mesh_shape": "quad",
		"size_start": 0.24,
		"size_end": 0.04,
		"size_curve": "bell",
		"color_start": "#FFD966FF",
		"color_mid": "#FF6A1AFF",
		"color_end": "#38181000",
		"emission_energy": 2.2,
		"unshaded": true,
		"blend_mode": "add",
		"spin_speed_min": -1.5,
		"spin_speed_max": 1.5,
	}
	match preset_id:
		"smoke":
			base["emitter_shape"] = "sphere"
			base["shape_radius"] = 0.22
			base["rate"] = 24.0
			base["lifetime_min"] = 1.6
			base["lifetime_max"] = 2.6
			base["initial_speed_min"] = 0.6
			base["initial_speed_max"] = 1.1
			base["spread_deg"] = 22.0
			base["gravity"] = Vector3(0.0, 0.85, 0.0)
			base["drag"] = 0.6
			base["turbulence_strength"] = 0.9
			base["size_start"] = 0.18
			base["size_end"] = 0.72
			base["size_curve"] = "ease_out"
			base["color_start"] = "#B8B8B899"
			base["color_mid"] = "#78787866"
			base["color_end"] = "#40404000"
			base["emission_energy"] = 0.0
			base["unshaded"] = false
			base["blend_mode"] = "mix"
		"sparks":
			base["emitter_shape"] = "point"
			base["rate"] = 50.0
			base["lifetime_min"] = 0.5
			base["lifetime_max"] = 1.1
			base["initial_speed_min"] = 4.0
			base["initial_speed_max"] = 7.5
			base["spread_deg"] = 42.0
			base["gravity"] = Vector3(0.0, -9.8, 0.0)
			base["drag"] = 0.25
			base["turbulence_strength"] = 0.4
			base["collide_ground"] = true
			base["collide_scene"] = true
			base["bounce"] = 0.55
			base["mesh_shape"] = "spark"
			base["size_start"] = 0.09
			base["size_end"] = 0.02
			base["size_curve"] = "linear"
			base["color_start"] = "#FFF6B8FF"
			base["color_mid"] = "#FFA834FF"
			base["color_end"] = "#FF450000"
			base["emission_energy"] = 3.5
			base["unshaded"] = true
			base["blend_mode"] = "add"
		"rain":
			base["emitter_shape"] = "box"
			base["shape_extents"] = Vector3(6.0, 0.1, 6.0)
			base["rate"] = 180.0
			base["max_particles"] = 800
			base["lifetime_min"] = 1.1
			base["lifetime_max"] = 1.4
			base["initial_speed_min"] = 9.0
			base["initial_speed_max"] = 12.0
			base["spread_deg"] = 4.0
			base["direction"] = Vector3.DOWN
			base["gravity"] = Vector3(0.0, -9.8, 0.0)
			base["drag"] = 0.05
			base["turbulence_strength"] = 0.15
			base["collide_ground"] = true
			base["die_on_collide"] = true
			base["mesh_shape"] = "spark"
			base["size_start"] = 0.06
			base["size_end"] = 0.05
			base["size_curve"] = "linear"
			base["color_start"] = "#BFD8FFAA"
			base["color_mid"] = "#9CC2FF88"
			base["color_end"] = "#88B4FF00"
			base["emission_energy"] = 0.2
			base["blend_mode"] = "mix"
		"snow":
			base["emitter_shape"] = "box"
			base["shape_extents"] = Vector3(6.0, 0.2, 6.0)
			base["rate"] = 80.0
			base["max_particles"] = 600
			base["lifetime_min"] = 2.8
			base["lifetime_max"] = 4.2
			base["initial_speed_min"] = 0.8
			base["initial_speed_max"] = 1.4
			base["spread_deg"] = 15.0
			base["direction"] = Vector3.DOWN
			base["gravity"] = Vector3(0.0, -0.6, 0.0)
			base["drag"] = 0.9
			base["turbulence_strength"] = 1.1
			base["turbulence_scale"] = 0.8
			base["collide_ground"] = true
			base["bounce"] = 0.05
			base["mesh_shape"] = "sphere"
			base["size_start"] = 0.06
			base["size_end"] = 0.04
			base["color_start"] = "#FFFFFFEE"
			base["color_mid"] = "#E8F0FFDD"
			base["color_end"] = "#DCE8FF00"
			base["emission_energy"] = 0.3
			base["unshaded"] = true
			base["blend_mode"] = "mix"
		"dust":
			base["emitter_shape"] = "box"
			base["shape_extents"] = Vector3(3.0, 1.5, 3.0)
			base["rate"] = 25.0
			base["lifetime_min"] = 2.5
			base["lifetime_max"] = 4.5
			base["initial_speed_min"] = 0.1
			base["initial_speed_max"] = 0.35
			base["spread_deg"] = 180.0
			base["gravity"] = Vector3(0.0, 0.05, 0.0)
			base["drag"] = 0.5
			base["turbulence_strength"] = 0.65
			base["size_start"] = 0.04
			base["size_end"] = 0.02
			base["size_curve"] = "bell"
			base["color_start"] = "#FFE6B000"
			base["color_mid"] = "#FFE6B0AA"
			base["color_end"] = "#FFE6B000"
			base["emission_energy"] = 1.4
			base["blend_mode"] = "add"
		"explosion":
			base["emitter_shape"] = "sphere"
			base["shape_radius"] = 0.15
			base["rate"] = 0.0
			base["burst_count"] = 160
			base["burst_interval"] = 2.0
			base["loop"] = false
			base["lifetime_min"] = 0.45
			base["lifetime_max"] = 1.05
			base["initial_speed_min"] = 3.5
			base["initial_speed_max"] = 9.0
			base["spread_deg"] = 180.0
			base["gravity"] = Vector3(0.0, -4.5, 0.0)
			base["drag"] = 1.8
			base["turbulence_strength"] = 1.5
			base["collide_ground"] = true
			base["bounce"] = 0.3
			base["mesh_shape"] = "sphere"
			base["size_start"] = 0.32
			base["size_end"] = 0.04
			base["size_curve"] = "ease_out"
			base["color_start"] = "#FFFFFFEE"
			base["color_mid"] = "#FF7822DD"
			base["color_end"] = "#2A181200"
			base["emission_energy"] = 4.0
			base["blend_mode"] = "add"
		"fountain":
			base["emitter_shape"] = "ring"
			base["shape_radius"] = 0.15
			base["rate"] = 90.0
			base["lifetime_min"] = 1.2
			base["lifetime_max"] = 1.7
			base["initial_speed_min"] = 4.5
			base["initial_speed_max"] = 6.0
			base["spread_deg"] = 16.0
			base["gravity"] = Vector3(0.0, -9.8, 0.0)
			base["drag"] = 0.1
			base["turbulence_strength"] = 0.15
			base["collide_ground"] = true
			base["collide_scene"] = true
			base["bounce"] = 0.4
			base["mesh_shape"] = "sphere"
			base["size_start"] = 0.09
			base["size_end"] = 0.04
			base["color_start"] = "#D6EEFFEE"
			base["color_mid"] = "#6BB8FFBB"
			base["color_end"] = "#4A90E200"
			base["emission_energy"] = 0.6
			base["unshaded"] = false
			base["blend_mode"] = "mix"
	return base


static func normalize_particle(raw: Variant) -> Dictionary:
	var preset := "fire"
	if raw is Dictionary:
		preset = str((raw as Dictionary).get("preset", "fire"))
	var out := default_particle(preset if preset in PRESET_IDS else "fire")
	if not (raw is Dictionary):
		return out
	var d := raw as Dictionary
	out["preset"] = str(d.get("preset", out["preset"]))
	out["enabled"] = bool(d.get("enabled", out["enabled"]))
	var es := str(d.get("emitter_shape", out["emitter_shape"]))
	out["emitter_shape"] = es if es in EMITTER_SHAPES else "cone"
	out["shape_radius"] = clampf(float(d.get("shape_radius", out["shape_radius"])), 0.0, 50.0)
	out["shape_extents"] = _as_vec3(d.get("shape_extents", out["shape_extents"]))
	out["world_space"] = bool(d.get("world_space", out["world_space"]))
	out["rate"] = clampf(float(d.get("rate", out["rate"])), 0.0, 1000.0)
	out["burst_count"] = clampi(int(d.get("burst_count", out["burst_count"])), 0, 2000)
	out["burst_interval"] = clampf(float(d.get("burst_interval", out["burst_interval"])), 0.05, 60.0)
	out["max_particles"] = clampi(int(d.get("max_particles", out["max_particles"])), 1, 2000)
	out["start_time"] = clampf(float(d.get("start_time", out["start_time"])), 0.0, 3600.0)
	out["duration"] = clampf(float(d.get("duration", out["duration"])), 0.05, 3600.0)
	out["loop"] = bool(d.get("loop", out["loop"]))
	out["seed"] = int(d.get("seed", out["seed"]))
	out["lifetime_min"] = clampf(float(d.get("lifetime_min", out["lifetime_min"])), 0.05, 60.0)
	out["lifetime_max"] = clampf(float(d.get("lifetime_max", out["lifetime_max"])), float(out["lifetime_min"]), 60.0)
	out["initial_speed_min"] = clampf(float(d.get("initial_speed_min", out["initial_speed_min"])), 0.0, 200.0)
	out["initial_speed_max"] = clampf(float(d.get("initial_speed_max", out["initial_speed_max"])), float(out["initial_speed_min"]), 200.0)
	out["spread_deg"] = clampf(float(d.get("spread_deg", out["spread_deg"])), 0.0, 180.0)
	out["direction"] = _as_vec3(d.get("direction", out["direction"]))
	if (out["direction"] as Vector3).length_squared() < 0.0001:
		out["direction"] = Vector3.UP
	out["gravity"] = _as_vec3(d.get("gravity", out["gravity"]))
	out["drag"] = clampf(float(d.get("drag", out["drag"])), 0.0, 20.0)
	out["turbulence_strength"] = clampf(float(d.get("turbulence_strength", out["turbulence_strength"])), 0.0, 50.0)
	out["turbulence_scale"] = clampf(float(d.get("turbulence_scale", out["turbulence_scale"])), 0.05, 20.0)
	out["orbit_velocity"] = clampf(float(d.get("orbit_velocity", out["orbit_velocity"])), -50.0, 50.0)
	out["use_force_fields"] = bool(d.get("use_force_fields", out["use_force_fields"]))
	out["collide_ground"] = bool(d.get("collide_ground", out["collide_ground"]))
	out["collide_scene"] = bool(d.get("collide_scene", out["collide_scene"]))
	out["bounce"] = clampf(float(d.get("bounce", out["bounce"])), 0.0, 1.0)
	out["friction"] = clampf(float(d.get("friction", out["friction"])), 0.0, 1.0)
	out["die_on_collide"] = bool(d.get("die_on_collide", out["die_on_collide"]))
	var ms := str(d.get("mesh_shape", out["mesh_shape"]))
	out["mesh_shape"] = ms if ms in MESH_SHAPES else "quad"
	out["size_start"] = clampf(float(d.get("size_start", out["size_start"])), 0.005, 20.0)
	out["size_end"] = clampf(float(d.get("size_end", out["size_end"])), 0.0, 20.0)
	var sc := str(d.get("size_curve", out["size_curve"]))
	out["size_curve"] = sc if sc in SIZE_CURVES else "bell"
	out["color_start"] = str(d.get("color_start", out["color_start"]))
	out["color_mid"] = str(d.get("color_mid", out["color_mid"]))
	out["color_end"] = str(d.get("color_end", out["color_end"]))
	out["emission_energy"] = clampf(float(d.get("emission_energy", out["emission_energy"])), 0.0, 16.0)
	out["unshaded"] = bool(d.get("unshaded", out["unshaded"]))
	var bm := str(d.get("blend_mode", out["blend_mode"]))
	out["blend_mode"] = bm if bm in BLEND_MODES else "mix"
	out["spin_speed_min"] = clampf(float(d.get("spin_speed_min", out["spin_speed_min"])), -30.0, 30.0)
	out["spin_speed_max"] = clampf(float(d.get("spin_speed_max", out["spin_speed_max"])), float(out["spin_speed_min"]), 30.0)
	return out


static func particle_to_json(raw: Variant) -> Dictionary:
	var cfg := normalize_particle(raw)
	cfg["shape_extents"] = _vec3_to_json(cfg["shape_extents"])
	cfg["direction"] = _vec3_to_json(cfg["direction"])
	cfg["gravity"] = _vec3_to_json(cfg["gravity"])
	return cfg


# -------------------------------------------------------------------------
# Scene Node Lifecycle & Evaluation
# -------------------------------------------------------------------------

func build_emitter_node(obj: Dictionary, parent_node: Node3D) -> void:
	var id := str(obj.get("id", ""))
	if id == "" or parent_node == null:
		return
	remove_emitter(id)
	var cfg := normalize_particle(obj.get("particle", {}))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Particles"
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.instance_count = int(cfg["max_particles"])
	mm.visible_instance_count = 0
	mm.mesh = _build_particle_mesh(str(cfg["mesh_shape"]))
	mmi.multimesh = mm
	mmi.material_override = _build_particle_material(cfg)
	parent_node.add_child(mmi)
	_emitters[id] = {
		"node": mmi,
		"config_hash": "",
		"sim": _new_sim_state(),
	}
	sync_emitter(obj, parent_node)
	evaluate_emitter_at(id, _document.current_time if _document != null else 0.0)


func remove_emitter(id: String) -> void:
	if not _emitters.has(id):
		return
	var entry: Dictionary = _emitters[id]
	var mmi: Node = entry.get("node")
	if mmi != null and is_instance_valid(mmi):
		if mmi.get_parent() != null:
			mmi.get_parent().remove_child(mmi)
		mmi.queue_free()
	_emitters.erase(id)


func sync_emitter(obj: Dictionary, parent_node: Node3D) -> void:
	var id := str(obj.get("id", ""))
	if not _emitters.has(id):
		build_emitter_node(obj, parent_node)
		return
	var cfg := normalize_particle(obj.get("particle", {}))
	var hash_str := JSON.stringify(particle_to_json(cfg))
	var entry: Dictionary = _emitters[id]
	var mmi: MultiMeshInstance3D = entry.get("node") as MultiMeshInstance3D
	if mmi == null or not is_instance_valid(mmi):
		build_emitter_node(obj, parent_node)
		return
	if str(entry.get("config_hash", "")) != hash_str:
		entry["config_hash"] = hash_str
		mmi.multimesh.instance_count = int(cfg["max_particles"])
		mmi.multimesh.mesh = _build_particle_mesh(str(cfg["mesh_shape"]))
		mmi.material_override = _build_particle_material(cfg)
		entry["sim"] = _new_sim_state()


func invalidate_cache(id: String = "") -> void:
	if id != "":
		if _emitters.has(id):
			_emitters[id]["sim"] = _new_sim_state()
		return
	for eid in _emitters.keys():
		_emitters[eid]["sim"] = _new_sim_state()


func evaluate_all(time: float) -> void:
	_last_eval_time = time
	if _document == null:
		return
	for obj in _document.objects:
		if not (obj is Dictionary) or str(obj.get("kind", "")) != "particle":
			continue
		var id := str(obj.get("id", ""))
		evaluate_emitter_at(id, time)


func evaluate_emitter_at(id: String, time: float) -> void:
	if _document == null or not _emitters.has(id):
		return
	var obj: Dictionary = _document.get_object(id)
	var parent_node: Node3D = _document.nodes.get(id) as Node3D
	if obj.is_empty() or parent_node == null:
		return
	var entry: Dictionary = _emitters[id]
	var mmi: MultiMeshInstance3D = entry.get("node") as MultiMeshInstance3D
	if mmi == null or not is_instance_valid(mmi) or mmi.multimesh == null:
		return
	var cfg := normalize_particle(obj.get("particle", {}))
	if not bool(cfg["enabled"]) or not bool(obj.get("visible", true)):
		mmi.multimesh.visible_instance_count = 0
		return

	var target_t := maxf(0.0, time - float(cfg["start_time"]))
	if time < float(cfg["start_time"]) - 0.0001:
		mmi.multimesh.visible_instance_count = 0
		return

	var sim: Dictionary = entry["sim"]
	var sim_t := float(sim.get("time", -1.0))
	if sim_t < 0.0 or target_t < sim_t - 0.0001:
		# Restore nearest snapshot <= target_t, or restart from 0.
		_restore_snapshot_or_reset(sim, target_t, int(cfg["seed"]))
		sim_t = float(sim["time"])

	var colliders := _collect_scene_colliders(id) if bool(cfg["collide_scene"]) else []
	var steps_needed := int(floor((target_t - sim_t) / SIM_DT))
	# Safety cap for huge jumps in a single seek; snapshot every 0.5s keeps subsequent seeks fast.
	steps_needed = clampi(steps_needed, 0, 3600)
	for _s in range(steps_needed):
		_step_emitter(sim, cfg, parent_node, colliders)
		var next_t := float(sim["time"])
		var snap_bucket := int(floor(next_t / SNAPSHOT_STEP))
		if snap_bucket > int(sim.get("last_snap_bucket", -1)):
			sim["last_snap_bucket"] = snap_bucket
			_save_snapshot(sim)

	# Sub-step fractional interpolation for silky smooth rendering between 60 Hz ticks.
	var rem := clampf(target_t - float(sim["time"]), 0.0, SIM_DT)
	_upload_multimesh(mmi, sim, cfg, parent_node, rem)


func active_particle_count(id: String) -> int:
	if not _emitters.has(id):
		return 0
	var sim: Dictionary = _emitters[id].get("sim", {})
	return (sim.get("particles", []) as Array).size()


func particle_positions(id: String) -> PackedVector3Array:
	var out := PackedVector3Array()
	if not _emitters.has(id):
		return out
	var sim: Dictionary = _emitters[id].get("sim", {})
	for p in sim.get("particles", []):
		out.append((p as Dictionary)["pos"] as Vector3)
	return out


# -------------------------------------------------------------------------
# Deterministic Integrator
# -------------------------------------------------------------------------

func _new_sim_state(seed_val: int = 1337) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	return {
		"time": 0.0,
		"emit_acc": 0.0,
		"next_burst_t": 0.0,
		"burst_done": false,
		"rng_state": rng.state,
		"particles": [],
		"snapshots": {},
		"last_snap_bucket": -1,
	}


func _restore_snapshot_or_reset(sim: Dictionary, target_t: float, seed_val: int) -> void:
	var snapshots: Dictionary = sim.get("snapshots", {})
	var best_t := -1.0
	for k in snapshots.keys():
		var st := float(k)
		if st <= target_t + 0.0001 and st > best_t:
			best_t = st
	if best_t >= 0.0:
		var snap: Dictionary = snapshots[best_t]
		sim["time"] = float(snap["time"])
		sim["emit_acc"] = float(snap["emit_acc"])
		sim["next_burst_t"] = float(snap["next_burst_t"])
		sim["burst_done"] = bool(snap["burst_done"])
		sim["rng_state"] = int(snap["rng_state"])
		sim["particles"] = (snap["particles"] as Array).duplicate(true)
		sim["last_snap_bucket"] = int(floor(float(snap["time"]) / SNAPSHOT_STEP))
		return
	var fresh := _new_sim_state(seed_val)
	sim["time"] = fresh["time"]
	sim["emit_acc"] = fresh["emit_acc"]
	sim["next_burst_t"] = fresh["next_burst_t"]
	sim["burst_done"] = fresh["burst_done"]
	sim["rng_state"] = fresh["rng_state"]
	sim["particles"] = []
	sim["last_snap_bucket"] = -1


func _save_snapshot(sim: Dictionary) -> void:
	var snapshots: Dictionary = sim["snapshots"]
	if snapshots.size() > 40:
		# Keep memory bounded while keeping early & recent checkpoints.
		var keys := snapshots.keys()
		keys.sort()
		if keys.size() > 1:
			snapshots.erase(keys[1])
	snapshots[float(sim["time"])] = {
		"time": float(sim["time"]),
		"emit_acc": float(sim["emit_acc"]),
		"next_burst_t": float(sim["next_burst_t"]),
		"burst_done": bool(sim["burst_done"]),
		"rng_state": int(sim["rng_state"]),
		"particles": (sim["particles"] as Array).duplicate(true),
	}


func _step_emitter(sim: Dictionary, cfg: Dictionary, parent_node: Node3D, colliders: Array) -> void:
	var rng := RandomNumberGenerator.new()
	rng.state = int(sim.get("rng_state", 0))
	var t := float(sim["time"])
	var world_space := bool(cfg["world_space"])
	var emitter_xf := parent_node.global_transform if world_space else Transform3D.IDENTITY
	var particles: Array = sim["particles"]
	var max_p := int(cfg["max_particles"])
	var dur := float(cfg["duration"])
	var looping := bool(cfg["loop"])
	var active_emission := looping or t <= dur

	# Advance & prune existing particles
	var drag := float(cfg["drag"])
	var grav: Vector3 = cfg["gravity"]
	var turb_s := float(cfg["turbulence_strength"])
	var turb_scale := float(cfg["turbulence_scale"])
	var orbit_vel := float(cfg["orbit_velocity"])
	var use_fields := bool(cfg["use_force_fields"]) and _document != null and _document.physics_system != null
	var collide_g := bool(cfg["collide_ground"])
	var bounce := float(cfg["bounce"])
	var fric := float(cfg["friction"])
	var die_col := bool(cfg["die_on_collide"])
	var emitter_origin := emitter_xf.origin

	for i in range(particles.size() - 1, -1, -1):
		var p: Dictionary = particles[i]
		var age := float(p["age"]) + SIM_DT
		var life := float(p["life"])
		if age >= life:
			particles.remove_at(i)
			continue
		var pos: Vector3 = p["pos"]
		var vel: Vector3 = p["vel"]
		var acc := grav
		if use_fields:
			var world_pos := pos if world_space else (parent_node.global_transform * pos)
			acc += _document.physics_system.sample_force(world_pos, vel, t)
		if turb_s > 0.001:
			var npos := pos * turb_scale + Vector3(t * 1.3, t * 0.9, t * 1.1)
			acc += Vector3(
				sin(npos.x * 2.1 + cos(npos.y * 1.7)),
				cos(npos.y * 2.3 + sin(npos.z * 1.9)),
				sin(npos.z * 1.7 - cos(npos.x * 2.3))
			) * turb_s
		if absf(orbit_vel) > 0.001:
			var rel := pos - emitter_origin
			var horiz := Vector3(rel.x, 0.0, rel.z)
			if horiz.length_squared() > 0.0001:
				var tang := Vector3(-horiz.z, 0.0, horiz.x).normalized()
				vel += tang * (orbit_vel * SIM_DT)
		vel += acc * SIM_DT
		if drag > 0.0:
			vel *= maxf(0.0, 1.0 - drag * SIM_DT)
		pos += vel * SIM_DT

		var collided := false
		if collide_g:
			var ground_y := 0.0 if world_space else -parent_node.global_position.y
			if pos.y < ground_y:
				pos.y = ground_y
				if vel.y < 0.0:
					vel.y = -vel.y * bounce
					vel.x *= (1.0 - fric)
					vel.z *= (1.0 - fric)
					collided = true
		if not collided and not colliders.is_empty():
			var wpos := pos if world_space else (parent_node.global_transform * pos)
			for c in colliders:
				var col := c as Dictionary
				if str(col["kind"]) == "sphere":
					var center: Vector3 = col["center"]
					var rad := float(col["radius"])
					var dvec := wpos - center
					var d := dvec.length()
					if d < rad and d > 0.0001:
						var n := dvec / d
						wpos = center + n * rad
						if vel.dot(n) < 0.0:
							vel = vel.bounce(n) * bounce
							collided = true
				else:
					var box: AABB = col["aabb"]
					if box.has_point(wpos):
						var cpos := box.get_center()
						var half := box.size * 0.5
						var local_p := wpos - cpos
						var dx := half.x - absf(local_p.x)
						var dy := half.y - absf(local_p.y)
						var dz := half.z - absf(local_p.z)
						var n := Vector3.UP
						if dx < dy and dx < dz:
							n = Vector3(signf(local_p.x), 0.0, 0.0)
							wpos.x = cpos.x + n.x * half.x
						elif dy < dz:
							n = Vector3(0.0, signf(local_p.y), 0.0)
							wpos.y = cpos.y + n.y * half.y
						else:
							n = Vector3(0.0, 0.0, signf(local_p.z))
							wpos.z = cpos.z + n.z * half.z
						if vel.dot(n) < 0.0:
							vel = vel.bounce(n) * bounce
							collided = true
			if collided and world_space:
				pos = wpos
		if collided and die_col:
			particles.remove_at(i)
			continue
		p["age"] = age
		p["pos"] = pos
		p["vel"] = vel
		p["angle"] = float(p["angle"]) + float(p["spin"]) * SIM_DT

	# Spawn new particles
	var to_spawn := 0
	if active_emission:
		var burst_count := int(cfg["burst_count"])
		if burst_count > 0:
			var next_bt := float(sim.get("next_burst_t", 0.0))
			var done := bool(sim.get("burst_done", false))
			if t >= next_bt and (looping or not done):
				to_spawn += burst_count
				sim["burst_done"] = true
				sim["next_burst_t"] = next_bt + float(cfg["burst_interval"])
		var rate := float(cfg["rate"])
		if rate > 0.0:
			var acc_spawn := float(sim["emit_acc"]) + rate * SIM_DT
			var whole := int(floor(acc_spawn))
			sim["emit_acc"] = acc_spawn - float(whole)
			to_spawn += whole

	for _k in range(to_spawn):
		if particles.size() >= max_p:
			break
		particles.append(_spawn_one(rng, cfg, emitter_xf))

	sim["time"] = t + SIM_DT
	sim["rng_state"] = rng.state


func _spawn_one(rng: RandomNumberGenerator, cfg: Dictionary, xf: Transform3D) -> Dictionary:
	var local_pos := Vector3.ZERO
	var shape := str(cfg["emitter_shape"])
	var r := float(cfg["shape_radius"])
	var ext: Vector3 = cfg["shape_extents"]
	match shape:
		"sphere":
			var dir := Vector3(rng.randfn(), rng.randfn(), rng.randfn())
			if dir.length_squared() < 0.0001:
				dir = Vector3.UP
			local_pos = dir.normalized() * (r * pow(rng.randf(), 1.0 / 3.0))
		"box":
			local_pos = Vector3(
				rng.randf_range(-ext.x, ext.x),
				rng.randf_range(-ext.y, ext.y),
				rng.randf_range(-ext.z, ext.z)
			) * 0.5
		"cone":
			var a := rng.randf() * TAU
			var rad := r * sqrt(rng.randf())
			local_pos = Vector3(cos(a) * rad, 0.0, sin(a) * rad)
		"ring":
			var a := rng.randf() * TAU
			local_pos = Vector3(cos(a) * r, 0.0, sin(a) * r)

	var base_dir := (cfg["direction"] as Vector3).normalized()
	var spread := deg_to_rad(float(cfg["spread_deg"]))
	var emit_dir := _random_cone_dir(rng, base_dir, spread)
	var speed := rng.randf_range(float(cfg["initial_speed_min"]), float(cfg["initial_speed_max"]))
	var world_pos := xf * local_pos
	var world_dir := (xf.basis * emit_dir).normalized()
	var life := rng.randf_range(float(cfg["lifetime_min"]), float(cfg["lifetime_max"]))
	var spin := rng.randf_range(float(cfg["spin_speed_min"]), float(cfg["spin_speed_max"]))
	return {
		"pos": world_pos,
		"vel": world_dir * speed,
		"age": 0.0,
		"life": maxf(0.05, life),
		"angle": rng.randf() * TAU,
		"spin": spin,
		"scale_rand": rng.randf_range(0.82, 1.18),
	}


func _random_cone_dir(rng: RandomNumberGenerator, axis: Vector3, max_angle: float) -> Vector3:
	if max_angle <= 0.0001:
		return axis
	var cos_max := cos(clampf(max_angle, 0.0, PI))
	var z := rng.randf_range(cos_max, 1.0)
	var phi := rng.randf() * TAU
	var sin_t := sqrt(maxf(0.0, 1.0 - z * z))
	var local := Vector3(cos(phi) * sin_t, sin(phi) * sin_t, z)
	var ref := Vector3.UP if absf(axis.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
	var t1 := axis.cross(ref).normalized()
	var t2 := axis.cross(t1).normalized()
	return (t1 * local.x + t2 * local.y + axis * local.z).normalized()


func _upload_multimesh(mmi: MultiMeshInstance3D, sim: Dictionary, cfg: Dictionary,
		parent_node: Node3D, rem_dt: float) -> void:
	var mm := mmi.multimesh
	var particles: Array = sim["particles"]
	var count := mini(particles.size(), mm.instance_count)
	mm.visible_instance_count = count
	if count == 0:
		return
	var world_space := bool(cfg["world_space"])
	var inv_xf := parent_node.global_transform.affine_inverse() if world_space else Transform3D.IDENTITY
	var s0 := float(cfg["size_start"])
	var s1 := float(cfg["size_end"])
	var scurve := str(cfg["size_curve"])
	var c0 := Color.from_string(str(cfg["color_start"]), Color.WHITE)
	var c1 := Color.from_string(str(cfg["color_mid"]), Color.WHITE)
	var c2 := Color.from_string(str(cfg["color_end"]), Color(1, 1, 1, 0))
	var mshape := str(cfg["mesh_shape"])

	for i in range(count):
		var p: Dictionary = particles[i]
		var life := maxf(0.001, float(p["life"]))
		var u := clampf((float(p["age"]) + rem_dt) / life, 0.0, 1.0)
		var size_u := u
		if scurve == "ease_out":
			size_u = 1.0 - (1.0 - u) * (1.0 - u)
		elif scurve == "bell":
			size_u = sin(u * PI)
		var s := lerpf(s0, s1, size_u) if scurve != "bell" else lerpf(s1, s0, size_u)
		s = maxf(0.001, s * float(p.get("scale_rand", 1.0)))

		var wpos: Vector3 = (p["pos"] as Vector3) + (p["vel"] as Vector3) * rem_dt
		var local_pos := (inv_xf * wpos) if world_space else wpos
		var basis := Basis.IDENTITY
		if mshape == "spark":
			var vel: Vector3 = p["vel"]
			if vel.length_squared() > 0.001:
				var dir := (inv_xf.basis * vel).normalized() if world_space else vel.normalized()
				var ref := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
				var rx := ref.cross(dir).normalized()
				var ry := dir.cross(rx).normalized()
				basis = Basis(rx * s, ry * s, dir * maxf(s * 3.0, vel.length() * 0.06))
			else:
				basis = Basis.from_scale(Vector3.ONE * s)
		else:
			basis = Basis(Vector3.FORWARD, float(p["angle"]) + float(p["spin"]) * rem_dt) * Basis.from_scale(Vector3.ONE * s)

		mm.set_instance_transform(i, Transform3D(basis, local_pos))
		var col := c0.lerp(c1, u * 2.0) if u < 0.5 else c1.lerp(c2, (u - 0.5) * 2.0)
		mm.set_instance_color(i, col)


func _collect_scene_colliders(ignore_id: String) -> Array:
	var out: Array = []
	if _document == null:
		return out
	for obj in _document.objects:
		var id := str(obj.get("id", ""))
		if id == ignore_id or not bool(obj.get("visible", true)):
			continue
		var kind := str(obj.get("kind", ""))
		if kind != "mesh" and kind != "editable_mesh":
			continue
		var node: Node3D = _document.nodes.get(id) as Node3D
		if node == null:
			continue
		if str(obj.get("primitive", "")) == "sphere":
			out.append({
				"kind": "sphere",
				"center": node.global_position,
				"radius": maxf(0.1, maxf(node.scale.x, maxf(node.scale.y, node.scale.z)) * 0.5),
			})
		else:
			var aabb: AABB = _document.get_object_aabb(id)
			if aabb.size.length() > 0.01:
				out.append({"kind": "box", "aabb": aabb})
	return out


func _build_particle_mesh(shape: String) -> Mesh:
	match shape:
		"sphere":
			var sp := SphereMesh.new()
			sp.radius = 0.5
			sp.height = 1.0
			sp.radial_segments = 12
			sp.rings = 6
			return sp
		"box":
			var bx := BoxMesh.new()
			bx.size = Vector3.ONE
			return bx
		"crystal":
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.0
			cyl.bottom_radius = 0.5
			cyl.height = 1.0
			cyl.radial_segments = 6
			return cyl
		"spark":
			var spk := BoxMesh.new()
			spk.size = Vector3(0.35, 0.35, 1.0)
			return spk
		_:
			var q := QuadMesh.new()
			q.size = Vector2.ONE
			return q


func _build_particle_material(cfg: Dictionary) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color.WHITE
	if str(cfg.get("mesh_shape", "quad")) == "quad":
		mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		mat.billboard_keep_scale = true
	if str(cfg.get("blend_mode", "mix")) == "add":
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	if bool(cfg.get("unshaded", true)):
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var energy := float(cfg.get("emission_energy", 0.0))
	if energy > 0.001:
		mat.emission_enabled = true
		mat.emission = Color.from_string(str(cfg.get("color_start", "#FFFFFF")), Color.WHITE)
		mat.emission_energy_multiplier = energy
	return mat


static func _as_vec3(v: Variant) -> Vector3:
	if v is Vector3:
		return v as Vector3
	if v is Array and (v as Array).size() >= 3:
		var a := v as Array
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	return Vector3.ZERO


static func _vec3_to_json(v: Variant) -> Array:
	var vec := _as_vec3(v)
	return [vec.x, vec.y, vec.z]
