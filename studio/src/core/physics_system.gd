extends RefCounted
## Deep 3D Physics Simulation Subsystem for Kinema Studio.
##
## Supports per-object RigidBody3D (dynamic), StaticBody3D (static), and
## AnimatableBody3D (kinematic), auto-fitted or custom CollisionShape3D
## (box, sphere, capsule, cylinder, convex, trimesh), PhysicsMaterial
## (friction, bounce), damping, gravity scale, axis locks, CCD, collision
## layers/masks, 3D Joints (pin, hinge, slider, spring), Force Fields (wind,
## vortex, attractor, repulsor, turbulence), Live Simulation with Reset, and
## Baking physics motion to timeline keyframes in a single undo entry.

const BODY_TYPES := ["dynamic", "static", "kinematic"]
const SHAPE_TYPES := ["auto", "box", "sphere", "capsule", "cylinder", "convex", "trimesh"]
const JOINT_TYPES := ["pin", "hinge", "slider", "spring"]
const FORCE_FIELD_TYPES := ["wind", "vortex", "attractor", "repulsor", "turbulence"]

## Emitted after an asynchronous bake finishes (success or early refusal).
signal bake_finished(result: Dictionary)

var _document = null
var _world := {
	"gravity": Vector3(0.0, -9.8, 0.0),
	"time_scale": 1.0,
	"substeps": 2,
	"ground_plane": true,
	"ground_friction": 0.6,
	"ground_bounce": 0.15,
}
var _joints: Array[Dictionary] = []
var _next_joint_id := 1

var _simulating := false
var _sim_time := 0.0
var _sim_root: Node3D = null
var _bodies: Dictionary = {}       # object_id -> PhysicsBody3D
var _body_types: Dictionary = {}   # object_id -> String ("dynamic"|"static"|"kinematic")
var _joint_nodes: Array[Joint3D] = []
var _pre_sim_transforms: Dictionary = {} # object_id -> {position, rotation, scale}
var _ground_body: StaticBody3D = null


func setup(document) -> void:
	_document = document


func reset() -> void:
	stop_simulation(false)
	_world = {
		"gravity": Vector3(0.0, -9.8, 0.0),
		"time_scale": 1.0,
		"substeps": 2,
		"ground_plane": true,
		"ground_friction": 0.6,
		"ground_bounce": 0.15,
	}
	_joints.clear()
	_next_joint_id = 1
	_pre_sim_transforms.clear()


# -------------------------------------------------------------------------
# Defaults & Normalization
# -------------------------------------------------------------------------

static func default_physics() -> Dictionary:
	return {
		"enabled": false,
		"body_type": "dynamic",
		"shape": "auto",
		"shape_size": Vector3.ZERO,
		"mass": 1.0,
		"friction": 0.5,
		"bounce": 0.15,
		"linear_damp": 0.05,
		"angular_damp": 0.05,
		"gravity_scale": 1.0,
		"initial_velocity": Vector3.ZERO,
		"initial_angular_velocity": Vector3.ZERO,
		"lock_linear": [false, false, false],
		"lock_angular": [false, false, false],
		"collision_layer": 1,
		"collision_mask": 1,
		"ccd": false,
	}


static func normalize_physics(raw: Variant) -> Dictionary:
	var out := default_physics()
	if not (raw is Dictionary):
		return out
	var d := raw as Dictionary
	out["enabled"] = bool(d.get("enabled", false))
	var bt := str(d.get("body_type", "dynamic"))
	out["body_type"] = bt if bt in BODY_TYPES else "dynamic"
	var sh := str(d.get("shape", "auto"))
	out["shape"] = sh if sh in SHAPE_TYPES else "auto"
	out["shape_size"] = _as_vec3(d.get("shape_size", Vector3.ZERO))
	out["mass"] = clampf(float(d.get("mass", 1.0)), 0.01, 10000.0)
	out["friction"] = clampf(float(d.get("friction", 0.5)), 0.0, 1.0)
	out["bounce"] = clampf(float(d.get("bounce", 0.15)), 0.0, 1.0)
	out["linear_damp"] = clampf(float(d.get("linear_damp", 0.05)), 0.0, 10.0)
	out["angular_damp"] = clampf(float(d.get("angular_damp", 0.05)), 0.0, 10.0)
	out["gravity_scale"] = clampf(float(d.get("gravity_scale", 1.0)), -4.0, 4.0)
	out["initial_velocity"] = _as_vec3(d.get("initial_velocity", Vector3.ZERO))
	out["initial_angular_velocity"] = _as_vec3(d.get("initial_angular_velocity", Vector3.ZERO))
	out["lock_linear"] = _bool_triple(d.get("lock_linear", [false, false, false]))
	out["lock_angular"] = _bool_triple(d.get("lock_angular", [false, false, false]))
	out["collision_layer"] = clampi(int(d.get("collision_layer", 1)), 0, 255)
	out["collision_mask"] = clampi(int(d.get("collision_mask", 1)), 0, 255)
	out["ccd"] = bool(d.get("ccd", false))
	return out


static func physics_to_json(raw: Variant) -> Dictionary:
	var cfg := normalize_physics(raw)
	cfg["shape_size"] = _vec3_to_json(cfg["shape_size"])
	cfg["initial_velocity"] = _vec3_to_json(cfg["initial_velocity"])
	cfg["initial_angular_velocity"] = _vec3_to_json(cfg["initial_angular_velocity"])
	return cfg


static func default_force_field() -> Dictionary:
	return {
		"field_type": "wind",
		"strength": 6.0,
		"radius": 6.0,
		"falloff": 1.0,
		"turbulence": 0.4,
		"enabled": true,
	}


static func normalize_force_field(raw: Variant) -> Dictionary:
	var out := default_force_field()
	if not (raw is Dictionary):
		return out
	var d := raw as Dictionary
	var ft := str(d.get("field_type", "wind"))
	out["field_type"] = ft if ft in FORCE_FIELD_TYPES else "wind"
	out["strength"] = clampf(float(d.get("strength", 6.0)), -100.0, 100.0)
	out["radius"] = clampf(float(d.get("radius", 6.0)), 0.0, 100.0)
	out["falloff"] = clampf(float(d.get("falloff", 1.0)), 0.0, 4.0)
	out["turbulence"] = clampf(float(d.get("turbulence", 0.4)), 0.0, 10.0)
	out["enabled"] = bool(d.get("enabled", true))
	return out


func world_settings() -> Dictionary:
	return _world.duplicate(true)


func set_world_settings(patch: Dictionary) -> void:
	if patch.has("gravity"):
		_world["gravity"] = _as_vec3(patch["gravity"])
	if patch.has("time_scale"):
		_world["time_scale"] = clampf(float(patch["time_scale"]), 0.1, 4.0)
	if patch.has("substeps"):
		_world["substeps"] = clampi(int(patch["substeps"]), 1, 8)
	if patch.has("ground_plane"):
		_world["ground_plane"] = bool(patch["ground_plane"])
	if patch.has("ground_friction"):
		_world["ground_friction"] = clampf(float(patch["ground_friction"]), 0.0, 1.0)
	if patch.has("ground_bounce"):
		_world["ground_bounce"] = clampf(float(patch["ground_bounce"]), 0.0, 1.0)


# -------------------------------------------------------------------------
# Joints
# -------------------------------------------------------------------------

func joints() -> Array:
	return _joints.duplicate(true)


func get_joint(id: String) -> Dictionary:
	for j in _joints:
		if str(j.get("id", "")) == id:
			return j.duplicate(true)
	return {}


func add_joint(joint_type: String, body_a: String, body_b: String = "", name := "") -> String:
	var clean_type := joint_type if joint_type in JOINT_TYPES else "pin"
	var id := "joint_%d" % _next_joint_id
	_next_joint_id += 1
	var anchor := Vector3.ZERO
	if _document != null and _document.nodes.has(body_a):
		var na: Node3D = _document.nodes[body_a]
		if _document.nodes.has(body_b):
			var nb: Node3D = _document.nodes[body_b]
			anchor = (na.global_position + nb.global_position) * 0.5
		else:
			anchor = na.global_position
	var record := {
		"id": id,
		"name": name if name != "" else ("%s Joint" % clean_type.capitalize()),
		"type": clean_type,
		"body_a": body_a,
		"body_b": body_b,
		"anchor": anchor,
		"axis": Vector3.UP,
		"use_limits": false,
		"limit_min": -45.0,
		"limit_max": 45.0,
		"motor_enabled": false,
		"motor_velocity": 2.0,
		"motor_impulse": 10.0,
		"stiffness": 24.0,
		"damping": 2.0,
		"enabled": true,
	}
	_joints.append(record)
	return id


func update_joint(id: String, patch: Dictionary) -> bool:
	for i in range(_joints.size()):
		if str(_joints[i].get("id", "")) != id:
			continue
		var j: Dictionary = _joints[i]
		for key in patch.keys():
			if key == "type":
				var jt := str(patch[key])
				if jt in JOINT_TYPES:
					j["type"] = jt
			elif key in ["anchor", "axis"]:
				j[key] = _as_vec3(patch[key])
			elif key in ["name", "body_a", "body_b"]:
				j[key] = str(patch[key])
			elif key in ["use_limits", "motor_enabled", "enabled"]:
				j[key] = bool(patch[key])
			elif key in ["limit_min", "limit_max", "motor_velocity", "motor_impulse", "stiffness", "damping"]:
				j[key] = float(patch[key])
		_joints[i] = j
		return true
	return false


func delete_joint(id: String) -> bool:
	for i in range(_joints.size() - 1, -1, -1):
		if str(_joints[i].get("id", "")) == id:
			_joints.remove_at(i)
			return true
	return false


# -------------------------------------------------------------------------
# Force Fields (shared with ParticleSystem & ClothSystem)
# -------------------------------------------------------------------------

func sample_force(world_pos: Vector3, velocity: Vector3, time: float) -> Vector3:
	if _document == null:
		return Vector3.ZERO
	var total := Vector3.ZERO
	for obj in _document.objects:
		if not (obj is Dictionary):
			continue
		if str(obj.get("kind", "")) != "force_field":
			continue
		if not bool(obj.get("visible", true)):
			continue
		var id := str(obj.get("id", ""))
		var node: Node3D = _document.nodes.get(id) as Node3D
		if node == null:
			continue
		var cfg := normalize_force_field(obj.get("force_field", {}))
		if not bool(cfg.get("enabled", true)):
			continue
		var strength := float(cfg.get("strength", 6.0))
		var radius := float(cfg.get("radius", 6.0))
		var falloff := float(cfg.get("falloff", 1.0))
		var turb := float(cfg.get("turbulence", 0.4))
		var ftype := str(cfg.get("field_type", "wind"))
		var origin := node.global_position
		var offset := world_pos - origin
		var dist := offset.length()
		var atten := 1.0
		if radius > 0.001:
			if dist > radius and ftype != "wind":
				continue
			if ftype != "wind":
				var norm := clampf(1.0 - dist / radius, 0.0, 1.0)
				atten = pow(norm, falloff)
		var f := Vector3.ZERO
		match ftype:
			"wind":
				var dir := (-node.global_transform.basis.z).normalized()
				f = dir * strength * atten
			"attractor":
				if dist > 0.0001:
					f = (-offset / dist) * strength * atten
			"repulsor":
				if dist > 0.0001:
					f = (offset / dist) * strength * atten
			"vortex":
				var up := node.global_transform.basis.y.normalized()
				var radial := offset - up * offset.dot(up)
				var tangent := up.cross(radial)
				if tangent.length_squared() > 0.00001:
					f = tangent.normalized() * strength * atten - radial.normalized() * (absf(strength) * 0.25 * atten)
			"turbulence":
				f = _pseudo_noise_vec3(world_pos * 0.8 + Vector3(time * 1.7, time * 1.1, time * 0.9)) * strength * atten
		if turb > 0.001 and ftype != "turbulence":
			f += _pseudo_noise_vec3(world_pos * 0.9 + Vector3(time * 2.1, time * 1.3, 0.0)) * turb * atten
		total += f
	# Mild aerodynamic drag helper only from explicit damping, not here.
	var _unused := velocity
	return total


static func _pseudo_noise_vec3(p: Vector3) -> Vector3:
	var nx := sin(p.x * 1.7 + cos(p.y * 2.3 + p.z * 1.1))
	var ny := cos(p.y * 1.9 + sin(p.z * 2.1 - p.x * 1.3))
	var nz := sin(p.z * 2.3 - cos(p.x * 1.5 + p.y * 1.7))
	return Vector3(nx, ny, nz)


# -------------------------------------------------------------------------
# Live Simulation
# -------------------------------------------------------------------------

func is_simulating() -> bool:
	return _simulating


func simulation_time() -> float:
	return _sim_time


func start_simulation() -> bool:
	if _document == null or not _document.is_inside_tree():
		return false
	if _simulating:
		return true
	# Live physics is its own clock. Pause the timeline so the animation player
	# cannot keep rewriting the bodies' source transforms while they are being
	# simulated (and so particles/cloth follow one clock, not two).
	if bool(_document.get("is_playing")):
		_document.pause()
	_capture_initial_transforms()
	_build_sim_world()
	_sim_time = 0.0
	_simulating = true
	return true


func stop_simulation(restore_initial := true) -> void:
	_simulating = false
	_sim_time = 0.0
	_destroy_sim_world()
	if restore_initial:
		_restore_initial_transforms()


func reset_simulation() -> void:
	var was_sim := _simulating
	stop_simulation(true)
	if was_sim:
		start_simulation()


func advance(delta: float) -> void:
	if not _simulating or _document == null:
		return
	var dt := maxf(0.0, delta) * float(_world.get("time_scale", 1.0))
	_sim_time += dt
	# Sync kinematic bodies from their animated/live Document nodes.
	for id in _bodies.keys():
		var btype := str(_body_types.get(id, "dynamic"))
		var body: PhysicsBody3D = _bodies[id]
		var node: Node3D = _document.nodes.get(id) as Node3D
		if body == null or not is_instance_valid(body) or node == null or not is_instance_valid(node):
			continue
		if btype == "kinematic":
			body.global_transform = node.global_transform
		elif btype == "dynamic" and body is RigidBody3D:
			var rb := body as RigidBody3D
			var f := sample_force(rb.global_position, rb.linear_velocity, _sim_time)
			if f.length_squared() > 0.000001:
				rb.apply_central_force(f)
			# Mirror simulated world transform back to visual Document node.
			node.global_position = rb.global_position
			node.global_basis = rb.global_basis.orthonormalized()


func _capture_initial_transforms() -> void:
	_pre_sim_transforms.clear()
	if _document == null:
		return
	for obj in _document.objects:
		var id := str(obj.get("id", ""))
		var node: Node3D = _document.nodes.get(id) as Node3D
		if node != null:
			_pre_sim_transforms[id] = {
				"position": node.position,
				"rotation": node.quaternion,
				"scale": node.scale,
			}


func _restore_initial_transforms() -> void:
	if _document == null or _pre_sim_transforms.is_empty():
		return
	for id in _pre_sim_transforms.keys():
		var saved: Dictionary = _pre_sim_transforms[id]
		_document._apply_pose_to_node(
			str(id),
			saved["position"],
			saved["rotation"],
			saved["scale"]
		)
	_pre_sim_transforms.clear()
	if _document.has_signal("scene_changed"):
		_document.scene_changed.emit()


func _build_sim_world() -> void:
	_destroy_sim_world()
	if _document == null:
		return
	_sim_root = Node3D.new()
	_sim_root.name = "_PhysicsSimWorld"
	_sim_root.add_to_group("kinema_editor_only")
	_document.add_child(_sim_root)

	if bool(_world.get("ground_plane", true)):
		_ground_body = StaticBody3D.new()
		_ground_body.name = "SimGround"
		var mat := PhysicsMaterial.new()
		mat.friction = float(_world.get("ground_friction", 0.6))
		mat.bounce = float(_world.get("ground_bounce", 0.15))
		_ground_body.physics_material_override = mat
		var col := CollisionShape3D.new()
		var plane := WorldBoundaryShape3D.new()
		plane.plane = Plane(Vector3.UP, 0.0)
		col.shape = plane
		_ground_body.add_child(col)
		_sim_root.add_child(_ground_body)

	var grav: Vector3 = _world.get("gravity", Vector3(0.0, -9.8, 0.0))
	var grav_dir := grav.normalized() if grav.length_squared() > 0.0001 else Vector3.DOWN
	var grav_mag := grav.length()
	if _document.is_inside_tree():
		var space_rid: RID = _document.get_world_3d().space
		if space_rid.is_valid():
			PhysicsServer3D.area_set_param(space_rid, PhysicsServer3D.AREA_PARAM_GRAVITY_VECTOR, grav_dir)
			PhysicsServer3D.area_set_param(space_rid, PhysicsServer3D.AREA_PARAM_GRAVITY, grav_mag)

	for obj in _document.objects:
		if not (obj is Dictionary):
			continue
		var cfg := normalize_physics(obj.get("physics", {}))
		if not bool(cfg.get("enabled", false)):
			continue
		var id := str(obj.get("id", ""))
		var node: Node3D = _document.nodes.get(id) as Node3D
		if node == null or not bool(obj.get("visible", true)):
			continue
		var btype := str(cfg.get("body_type", "dynamic"))
		var body: PhysicsBody3D = null
		var pmat := PhysicsMaterial.new()
		pmat.friction = float(cfg["friction"])
		pmat.bounce = float(cfg["bounce"])

		if btype == "static":
			var sb := StaticBody3D.new()
			sb.physics_material_override = pmat
			body = sb
		elif btype == "kinematic":
			var ab := AnimatableBody3D.new()
			ab.sync_to_physics = false
			ab.physics_material_override = pmat
			body = ab
		else:
			var rb := RigidBody3D.new()
			rb.mass = float(cfg["mass"])
			rb.physics_material_override = pmat
			rb.linear_damp = float(cfg["linear_damp"])
			rb.angular_damp = float(cfg["angular_damp"])
			rb.gravity_scale = float(cfg["gravity_scale"])
			rb.linear_velocity = _as_vec3(cfg["initial_velocity"])
			rb.angular_velocity = _as_vec3(cfg["initial_angular_velocity"])
			rb.continuous_cd = bool(cfg["ccd"])
			var lock_lin: Array = cfg["lock_linear"]
			var lock_ang: Array = cfg["lock_angular"]
			rb.axis_lock_linear_x = bool(lock_lin[0])
			rb.axis_lock_linear_y = bool(lock_lin[1])
			rb.axis_lock_linear_z = bool(lock_lin[2])
			rb.axis_lock_angular_x = bool(lock_ang[0])
			rb.axis_lock_angular_y = bool(lock_ang[1])
			rb.axis_lock_angular_z = bool(lock_ang[2])
			body = rb

		body.name = "SimBody_" + id
		body.collision_layer = int(cfg["collision_layer"])
		body.collision_mask = int(cfg["collision_mask"])
		var col := CollisionShape3D.new()
		col.shape = _build_collision_shape(obj, node, cfg, btype)
		body.add_child(col)
		_sim_root.add_child(body)
		body.global_position = node.global_position
		body.global_basis = node.global_basis.orthonormalized()
		_bodies[id] = body
		_body_types[id] = btype

	# Build Joints
	for raw_joint in _joints:
		if not (raw_joint is Dictionary) or not bool(raw_joint.get("enabled", true)):
			continue
		var body_a: PhysicsBody3D = _bodies.get(str(raw_joint.get("body_a", "")))
		var body_b: PhysicsBody3D = _bodies.get(str(raw_joint.get("body_b", "")))
		if body_a == null:
			continue
		var joint := _create_joint_node(raw_joint, body_a, body_b)
		if joint != null:
			_sim_root.add_child(joint)
			joint.global_position = _as_vec3(raw_joint.get("anchor", body_a.global_position))
			joint.node_a = joint.get_path_to(body_a)
			if body_b != null:
				joint.node_b = joint.get_path_to(body_b)
			_joint_nodes.append(joint)


func _destroy_sim_world() -> void:
	_bodies.clear()
	_body_types.clear()
	_joint_nodes.clear()
	_ground_body = null
	if _sim_root != null and is_instance_valid(_sim_root):
		if _sim_root.get_parent() != null:
			_sim_root.get_parent().remove_child(_sim_root)
		_sim_root.queue_free()
	_sim_root = null


func _create_joint_node(raw: Dictionary, _body_a: PhysicsBody3D, _body_b: PhysicsBody3D) -> Joint3D:
	var jtype := str(raw.get("type", "pin"))
	var use_limits := bool(raw.get("use_limits", false))
	var lmin := deg_to_rad(float(raw.get("limit_min", -45.0)))
	var lmax := deg_to_rad(float(raw.get("limit_max", 45.0)))
	match jtype:
		"hinge":
			var hj := HingeJoint3D.new()
			hj.set_flag(HingeJoint3D.FLAG_USE_LIMIT, use_limits)
			hj.set_param(HingeJoint3D.PARAM_LIMIT_LOWER, lmin)
			hj.set_param(HingeJoint3D.PARAM_LIMIT_UPPER, lmax)
			hj.set_flag(HingeJoint3D.FLAG_ENABLE_MOTOR, bool(raw.get("motor_enabled", false)))
			hj.set_param(HingeJoint3D.PARAM_MOTOR_TARGET_VELOCITY, float(raw.get("motor_velocity", 2.0)))
			hj.set_param(HingeJoint3D.PARAM_MOTOR_MAX_IMPULSE, float(raw.get("motor_impulse", 10.0)))
			return hj
		"slider":
			var sj := SliderJoint3D.new()
			if use_limits:
				sj.set_param(SliderJoint3D.PARAM_LINEAR_LIMIT_LOWER, float(raw.get("limit_min", -1.0)))
				sj.set_param(SliderJoint3D.PARAM_LINEAR_LIMIT_UPPER, float(raw.get("limit_max", 1.0)))
			return sj
		"spring":
			var gj := Generic6DOFJoint3D.new()
			var stiff := float(raw.get("stiffness", 24.0))
			var damp := float(raw.get("damping", 2.0))
			for axis_flag in [
				Generic6DOFJoint3D.FLAG_ENABLE_LINEAR_SPRING,
				Generic6DOFJoint3D.FLAG_ENABLE_ANGULAR_SPRING,
			]:
				gj.set_flag_x(axis_flag, true)
				gj.set_flag_y(axis_flag, true)
				gj.set_flag_z(axis_flag, true)
			gj.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_SPRING_STIFFNESS, stiff)
			gj.set_param_y(Generic6DOFJoint3D.PARAM_LINEAR_SPRING_STIFFNESS, stiff)
			gj.set_param_z(Generic6DOFJoint3D.PARAM_LINEAR_SPRING_STIFFNESS, stiff)
			gj.set_param_x(Generic6DOFJoint3D.PARAM_LINEAR_SPRING_DAMPING, damp)
			gj.set_param_y(Generic6DOFJoint3D.PARAM_LINEAR_SPRING_DAMPING, damp)
			gj.set_param_z(Generic6DOFJoint3D.PARAM_LINEAR_SPRING_DAMPING, damp)
			return gj
		_:
			return PinJoint3D.new()


func _build_collision_shape(obj: Dictionary, node: Node3D, cfg: Dictionary, body_type: String) -> Shape3D:
	var shape_kind := str(cfg.get("shape", "auto"))
	var custom_size := _as_vec3(cfg.get("shape_size", Vector3.ZERO))
	var scale := node.scale.abs()
	var prim := str(obj.get("primitive", "box"))

	if shape_kind == "auto":
		var kind := str(obj.get("kind", "mesh"))
		if kind == "mesh":
			match prim:
				"sphere":
					shape_kind = "sphere"
				"cylinder":
					shape_kind = "cylinder"
				"cone":
					shape_kind = "convex"
				"plane":
					shape_kind = "box"
				_:
					shape_kind = "box"
		elif kind == "import" or kind == "editable_mesh":
			shape_kind = "convex" if body_type == "dynamic" else "trimesh"
		else:
			shape_kind = "box"

	var ext := custom_size if custom_size.length_squared() > 0.0001 else Vector3(
		maxf(0.05, scale.x),
		maxf(0.05, 0.04 if prim == "plane" else scale.y),
		maxf(0.05, scale.z)
	)
	if custom_size.length_squared() <= 0.0001 and prim == "plane":
		ext = Vector3(2.0 * scale.x, 0.04, 2.0 * scale.z)

	if shape_kind == "convex" or shape_kind == "trimesh":
		var mesh := _first_mesh_in(node)
		if mesh != null:
			if shape_kind == "trimesh" and body_type == "static":
				var tri := mesh.create_trimesh_shape()
				if tri != null:
					return tri
			var conv := mesh.create_convex_shape()
			if conv != null:
				return conv
		shape_kind = "box"

	match shape_kind:
		"sphere":
			var sp := SphereShape3D.new()
			sp.radius = maxf(0.04, maxf(ext.x, maxf(ext.y, ext.z)) * 0.5)
			return sp
		"capsule":
			var cap := CapsuleShape3D.new()
			cap.radius = maxf(0.04, maxf(ext.x, ext.z) * 0.5)
			cap.height = maxf(cap.radius * 2.0 + 0.02, ext.y)
			return cap
		"cylinder":
			var cyl := CylinderShape3D.new()
			cyl.radius = maxf(0.04, maxf(ext.x, ext.z) * 0.5)
			cyl.height = maxf(0.04, ext.y)
			return cyl
		_:
			var bx := BoxShape3D.new()
			bx.size = Vector3(maxf(0.04, ext.x), maxf(0.04, ext.y), maxf(0.04, ext.z))
			return bx


func _first_mesh_in(node: Node) -> Mesh:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		return (node as MeshInstance3D).mesh
	for child in node.get_children():
		var found := _first_mesh_in(child)
		if found != null:
			return found
	return null


# -------------------------------------------------------------------------
# Bake Physics to Keyframes (one undo entry, deterministic timeline playback)
# -------------------------------------------------------------------------

func bake_to_keyframes(start_time: float = 0.0, end_time: float = -1.0, step_fps: int = 0) -> Dictionary:
	if _document == null or not _document.is_inside_tree():
		var refusal := {"ok": false, "reason": "Document must be in scene tree to bake physics.", "baked_objects": 0, "keys": 0}
		bake_finished.emit(refusal)
		return refusal
	var dynamic_ids: Array[String] = []
	for obj in _document.objects:
		var cfg := normalize_physics(obj.get("physics", {}))
		if bool(cfg.get("enabled", false)) and str(cfg.get("body_type", "dynamic")) == "dynamic":
			dynamic_ids.append(str(obj.get("id", "")))
	if dynamic_ids.is_empty():
		var refusal := {"ok": false, "reason": "Enable dynamic physics on at least one object first.", "baked_objects": 0, "keys": 0}
		bake_finished.emit(refusal)
		return refusal

	var fps := maxi(1, step_fps if step_fps > 0 else int(_document.fps))
	var start := clampf(start_time, 0.0, _document.duration)
	var end := clampf(end_time if end_time > start else _document.duration, start + 1.0 / float(fps), _document.duration)
	var frames := maxi(2, int(round((end - start) * float(fps))) + 1)

	stop_simulation(false)
	_document.seek(start, true)
	start_simulation()
	var recorded: Dictionary = {}
	for id in dynamic_ids:
		recorded[id] = []

	var tree: SceneTree = _document.get_tree()
	var dt := 1.0 / float(fps)
	var ordered := dynamic_ids.duplicate()
	ordered.sort_custom(func(a: String, b: String) -> bool:
		return _object_depth(a) < _object_depth(b)
	)
	for fi in range(frames):
		var t := minf(end, start + float(fi) * dt)
		# Drive animated kinematic bodies at time t.
		_document.seek(t, true)
		for id in _bodies.keys():
			if str(_body_types.get(id, "")) == "kinematic":
				var kb: PhysicsBody3D = _bodies[id]
				var kn: Node3D = _document.nodes.get(id) as Node3D
				if kb != null and kn != null:
					kb.global_transform = kn.global_transform
		if fi > 0:
			var sub_ticks := maxi(1, int(round(dt * float(Engine.physics_ticks_per_second))))
			for _st in range(sub_ticks):
				advance(1.0 / float(Engine.physics_ticks_per_second))
				await tree.physics_frame
		# Mirror the bodies parent-first so a child's recorded local transform is
		# relative to the same parent pose its global body had this sample.
		for id in ordered:
			var rb: RigidBody3D = _bodies.get(id) as RigidBody3D
			var node: Node3D = _document.nodes.get(id) as Node3D
			if rb != null and node != null:
				node.global_position = rb.global_position
				node.global_basis = rb.global_basis.orthonormalized()
		for id in dynamic_ids:
			var rnode: Node3D = _document.nodes.get(id) as Node3D
			if rnode != null:
				recorded[id].append({
					"t": t,
					"p": rnode.position,
					"r": rnode.quaternion,
				})

	stop_simulation(true)

	_document.begin_edit("Bake physics")
	var total_keys := 0
	for id in dynamic_ids:
		var samples: Array = recorded[id]
		var pos_edits: Array = []
		var rot_edits: Array = []
		var existing_pos: Array = _document.get_channel_keys(id, "position")
		for ki in range(existing_pos.size()):
			var kt := float(existing_pos[ki]["time"])
			if kt >= start - 0.001 and kt <= end + 0.001:
				pos_edits.append({"index": ki, "delete": true})
		var existing_rot: Array = _document.get_channel_keys(id, "rotation")
		for ki in range(existing_rot.size()):
			var kt := float(existing_rot[ki]["time"])
			if kt >= start - 0.001 and kt <= end + 0.001:
				rot_edits.append({"index": ki, "delete": true})
		for s in samples:
			pos_edits.append({"index": -1, "time": s["t"], "value": s["p"], "transition": 1.0})
			rot_edits.append({"index": -1, "time": s["t"], "value": s["r"], "transition": 1.0})
			total_keys += 1
		# Raw edits share the single transaction opened above; the public
		# wrapper would commit one undo entry per channel.
		_document._apply_key_edits_raw(id, "position", pos_edits, "Bake physics", false)
		_document._apply_key_edits_raw(id, "rotation", rot_edits, "Bake physics", false)
	_document.end_edit()
	_document.seek(start, true)
	bake_finished.emit({"ok": true, "reason": "", "baked_objects": dynamic_ids.size(), "keys": total_keys})
	return {"ok": true, "reason": "", "baked_objects": dynamic_ids.size(), "keys": total_keys}


func _object_depth(id: String) -> int:
	var depth := 0
	var cur := str(_document.get_object(id).get("parent_id", ""))
	while cur != "" and depth < 64:
		depth += 1
		cur = str(_document.get_object(cur).get("parent_id", ""))
	return depth


# -------------------------------------------------------------------------
# Serialization
# -------------------------------------------------------------------------

func to_data() -> Dictionary:
	var json_joints: Array = []
	for j in _joints:
		var copy := (j as Dictionary).duplicate(true)
		copy["anchor"] = _vec3_to_json(j.get("anchor", Vector3.ZERO))
		copy["axis"] = _vec3_to_json(j.get("axis", Vector3.UP))
		json_joints.append(copy)
	return {
		"physics_world": {
			"gravity": _vec3_to_json(_world.get("gravity", Vector3(0.0, -9.8, 0.0))),
			"time_scale": float(_world.get("time_scale", 1.0)),
			"substeps": int(_world.get("substeps", 2)),
			"ground_plane": bool(_world.get("ground_plane", true)),
			"ground_friction": float(_world.get("ground_friction", 0.6)),
			"ground_bounce": float(_world.get("ground_bounce", 0.15)),
		},
		"physics_joints": json_joints,
	}


func load_data(data: Dictionary) -> void:
	reset()
	var pw: Variant = data.get("physics_world", {})
	if pw is Dictionary:
		set_world_settings(pw as Dictionary)
	var raw_joints: Variant = data.get("physics_joints", [])
	if raw_joints is Array:
		for raw in raw_joints:
			if not (raw is Dictionary):
				continue
			var d := raw as Dictionary
			var id := str(d.get("id", ""))
			if id == "":
				id = "joint_%d" % _next_joint_id
				_next_joint_id += 1
			elif id.begins_with("joint_"):
				var suffix := id.substr(6)
				if suffix.is_valid_int():
					_next_joint_id = maxi(_next_joint_id, int(suffix) + 1)
			var jt := str(d.get("type", "pin"))
			if jt not in JOINT_TYPES:
				jt = "pin"
			_joints.append({
				"id": id,
				"name": str(d.get("name", "Joint")),
				"type": jt,
				"body_a": str(d.get("body_a", "")),
				"body_b": str(d.get("body_b", "")),
				"anchor": _as_vec3(d.get("anchor", Vector3.ZERO)),
				"axis": _as_vec3(d.get("axis", Vector3.UP)),
				"use_limits": bool(d.get("use_limits", false)),
				"limit_min": float(d.get("limit_min", -45.0)),
				"limit_max": float(d.get("limit_max", 45.0)),
				"motor_enabled": bool(d.get("motor_enabled", false)),
				"motor_velocity": float(d.get("motor_velocity", 2.0)),
				"motor_impulse": float(d.get("motor_impulse", 10.0)),
				"stiffness": float(d.get("stiffness", 24.0)),
				"damping": float(d.get("damping", 2.0)),
				"enabled": bool(d.get("enabled", true)),
			})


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


static func _bool_triple(v: Variant) -> Array:
	if v is Array and (v as Array).size() >= 3:
		var a := v as Array
		return [bool(a[0]), bool(a[1]), bool(a[2])]
	return [false, false, false]
