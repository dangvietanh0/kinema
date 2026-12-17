extends Node
## Thorough test suite for Physics Simulation & Particle System.

const DocumentScript = preload("res://src/core/document.gd")
const PhysicsSystemScript = preload("res://src/core/physics_system.gd")
const ParticleSystemScript = preload("res://src/core/particle_system.gd")

var _failures: Array[String] = []
var _checks := 0


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("PP OK: " + message)
	else:
		_failures.append(message)
		printerr("PP FAIL: " + message)


func _ready() -> void:
	await get_tree().process_frame
	await _test_physics_config_joints_and_force_fields()
	await _test_physics_live_sim_and_bake()
	await _test_particle_presets_determinism_and_fields()
	await _test_particle_collisions_and_roundtrip()
	_finish()


func _finish() -> void:
	var status := "PASS" if _failures.is_empty() else "FAIL"
	print("PP RESULT: %s (%d OK, %d FAIL)" % [status, _checks, _failures.size()])
	if not _failures.is_empty():
		for f in _failures:
			printerr("  - " + f)
	print("SUITE RESULT: " + status)
	get_tree().quit(0 if _failures.is_empty() else 1)


func _new_doc(title := "Physics Particles") -> Node3D:
	var doc = DocumentScript.new()
	add_child(doc)
	doc.new_project(title, "blank")
	return doc


func _test_physics_config_joints_and_force_fields() -> void:
	print("PP STEP: physics config, joints and force fields")
	var doc := _new_doc("Physics Config")
	var box_id: String = doc.add_primitive("box", Vector3(0.0, 3.0, 0.0))
	var sph_id: String = doc.add_primitive("sphere", Vector3(1.5, 3.0, 0.0))
	doc.set_object_physics(box_id, {
		"enabled": true,
		"body_type": "dynamic",
		"shape": "box",
		"mass": 2.5,
		"friction": 0.8,
		"bounce": 0.5,
		"ccd": true,
		"lock_angular": [true, false, true],
	})
	doc.set_object_physics(sph_id, {
		"enabled": true,
		"body_type": "static",
		"shape": "sphere",
	})
	var pcfg := PhysicsSystemScript.normalize_physics(doc.get_object(box_id).get("physics", {}))
	_check(bool(pcfg["enabled"]) and str(pcfg["body_type"]) == "dynamic", "physics enabled and body_type stored")
	_check(is_equal_approx(float(pcfg["mass"]), 2.5) and bool(pcfg["ccd"]), "mass and CCD stored")
	_check((pcfg["lock_angular"] as Array) == [true, false, true], "angular axis locks stored")

	# Joints CRUD
	var jid: String = doc.physics_system.add_joint("hinge", box_id, sph_id, "Door Hinge")
	_check(jid != "" and doc.physics_system.joints().size() == 1, "hinge joint added")
	_check(doc.physics_system.update_joint(jid, {"motor_enabled": true, "motor_velocity": 4.0}), "hinge joint updated")
	_check(bool(doc.physics_system.get_joint(jid).get("motor_enabled", false)), "hinge motor enabled persisted")
	var spring_id: String = doc.physics_system.add_joint("spring", box_id, "", "Spring Anchor")
	_check(doc.physics_system.joints().size() == 2 and spring_id != "", "spring joint added")

	# Force Fields
	var wind_id: String = doc.add_force_field("wind", Vector3(0.0, 1.0, 0.0))
	doc.set_object_force_field(wind_id, {"strength": 10.0, "turbulence": 0.0})
	var f_wind: Vector3 = doc.physics_system.sample_force(Vector3(0.0, 1.0, -1.0), Vector3.ZERO, 0.0)
	_check(f_wind.z < -5.0, "wind force field pushes along -Z")

	var attr_id: String = doc.add_force_field("attractor", Vector3(5.0, 0.0, 0.0))
	doc.set_object_force_field(attr_id, {"strength": 12.0, "radius": 10.0, "turbulence": 0.0})
	var f_attr: Vector3 = doc.physics_system.sample_force(Vector3(2.0, 0.0, 0.0), Vector3.ZERO, 0.0)
	_check(f_attr.x > 0.5, "attractor pulls toward origin along +X")

	# Serialization round-trip
	var data: Dictionary = doc.to_data()
	var loaded = DocumentScript.new()
	add_child(loaded)
	_check(loaded.load_project(data), "physics project reloads")
	_check(loaded.physics_system.joints().size() == 2, "joints survive save/load round-trip")
	var lcfg := PhysicsSystemScript.normalize_physics(loaded.get_object(box_id).get("physics", {}))
	_check(bool(lcfg["enabled"]) and is_equal_approx(float(lcfg["mass"]), 2.5), "object physics survives round-trip")
	loaded.queue_free()
	doc.queue_free()


func _test_physics_live_sim_and_bake() -> void:
	print("PP STEP: physics live sim, reset and bake")
	var doc := _new_doc("Physics Sim")
	doc.set_fps(24)
	doc.set_duration(2.0)
	var ball_id: String = doc.add_primitive("sphere", Vector3(0.0, 3.0, 0.0))
	doc.set_object_physics(ball_id, {
		"enabled": true,
		"body_type": "dynamic",
		"shape": "sphere",
		"bounce": 0.6,
	})
	_check(doc.physics_system.start_simulation(), "live physics simulation starts")
	_check(doc.physics_system.is_simulating(), "is_simulating reports true")
	for _i in range(15):
		doc.physics_system.advance(1.0 / 60.0)
		await get_tree().physics_frame
	var fallen_y: float = (doc.nodes[ball_id] as Node3D).position.y
	_check(fallen_y < 2.98, "dynamic sphere falls under gravity during live simulation")
	doc.physics_system.stop_simulation(true)
	_check(not doc.physics_system.is_simulating(), "simulation stops cleanly")
	_check(absf((doc.nodes[ball_id] as Node3D).position.y - 3.0) < 0.001,
		"stopping simulation restores pre-sim initial transform")

	# Bake physics to keyframes
	var undo_before: int = doc.history_size()
	var bake_res: Dictionary = await doc.physics_system.bake_to_keyframes(0.0, 0.6, 24)
	_check(bool(bake_res.get("ok", false)), "physics bake to keyframes succeeds")
	_check(doc.history_size() == undo_before + 1, "physics bake is 1 undo entry")
	var keys: Array = doc.get_channel_keys(ball_id, "position")
	_check(keys.size() >= 10, "physics bake writes frame keyframes")
	var last_val: Vector3 = keys[keys.size() - 1]["value"]
	_check(last_val.y < 2.95, "baked physics keyframes capture downward fall")
	doc.undo()
	_check(doc.get_channel_keys(ball_id, "position").is_empty(), "undo removes baked physics keyframes")
	doc.queue_free()


func _test_particle_presets_determinism_and_fields() -> void:
	print("PP STEP: particle presets, determinism and force fields")
	var doc := _new_doc("Particles")
	for preset_id in ParticleSystemScript.PRESET_IDS:
		var pid: String = doc.add_particle(preset_id, Vector3.ZERO)
		var mmi := doc.nodes[pid].get_node_or_null("Particles") as MultiMeshInstance3D
		_check(mmi != null and mmi.multimesh != null, "preset %s creates MultiMeshInstance3D" % preset_id)
		doc.particle_system.evaluate_emitter_at(pid, 1.0)
		_check(doc.particle_system.active_particle_count(pid) > 0,
			"preset %s emits active particles by t=1.0s" % preset_id)
		doc.delete_object(pid)

	# Determinism across forward & backward timeline scrubs
	var fire_id: String = doc.add_particle("sparks", Vector3(0.0, 1.0, 0.0))
	doc.set_object_particle(fire_id, {"rate": 60.0, "seed": 4242})
	doc.particle_system.evaluate_emitter_at(fire_id, 1.25)
	var snap_a: PackedVector3Array = doc.particle_system.particle_positions(fire_id)
	doc.particle_system.evaluate_emitter_at(fire_id, 0.15)
	doc.particle_system.evaluate_emitter_at(fire_id, 1.25)
	var snap_b: PackedVector3Array = doc.particle_system.particle_positions(fire_id)
	_check(snap_a.size() > 10 and snap_a.size() == snap_b.size(),
		"scrubbing backward and forward yields identical particle count")
	var exact := true
	for i in range(snap_a.size()):
		if snap_a[i].distance_to(snap_b[i]) > 0.0001:
			exact = false
			break
	_check(exact, "particle simulation is 100% deterministic across timeline seeks")

	# Force field coupling
	var wind_id: String = doc.add_force_field("wind", Vector3.ZERO)
	doc.set_object_force_field(wind_id, {"strength": 25.0, "turbulence": 0.0})
	doc.particle_system.invalidate_cache(fire_id)
	doc.particle_system.evaluate_emitter_at(fire_id, 1.0)
	var pushed: PackedVector3Array = doc.particle_system.particle_positions(fire_id)
	var avg_z := 0.0
	for p in pushed:
		avg_z += p.z
	avg_z /= float(maxi(1, pushed.size()))
	_check(avg_z < -0.2, "wind force field deflects particles along -Z")
	doc.queue_free()


func _test_particle_collisions_and_roundtrip() -> void:
	print("PP STEP: particle collisions and roundtrip")
	var doc := _new_doc("Particle Collisions")
	var rain_id: String = doc.add_particle("sparks", Vector3(0.0, 0.5, 0.0))
	doc.set_object_particle(rain_id, {
		"direction": Vector3.DOWN,
		"spread_deg": 5.0,
		"initial_speed_min": 5.0,
		"initial_speed_max": 5.0,
		"collide_ground": true,
		"bounce": 0.5,
		"die_on_collide": false,
		"rate": 40.0,
	})
	doc.particle_system.evaluate_emitter_at(rain_id, 1.5)
	var pts: PackedVector3Array = doc.particle_system.particle_positions(rain_id)
	var above_ground := not pts.is_empty()
	for p in pts:
		if p.y < -0.001:
			above_ground = false
			break
	_check(above_ground, "ground collision keeps all bouncing particles at or above y=0")

	var data: Dictionary = doc.to_data()
	var loaded = DocumentScript.new()
	add_child(loaded)
	_check(loaded.load_project(data), "particle project reloads")
	var lcfg := ParticleSystemScript.normalize_particle(loaded.get_object(rain_id).get("particle", {}))
	_check(bool(lcfg["collide_ground"]) and is_equal_approx(float(lcfg["bounce"]), 0.5),
		"particle collision settings survive save/load round-trip")
	loaded.queue_free()
	doc.queue_free()
