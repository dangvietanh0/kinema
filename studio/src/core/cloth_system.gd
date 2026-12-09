extends RefCounted
## Deterministic Verlet Cloth Simulation Subsystem for Kinema Studio.
##
## Simulates a subdivided cloth grid with structural, shear, and bend springs,
## pin presets, wind and world force-field coupling, and collision against the
## ground and scene objects. Snapshot-cached at fixed 60 Hz steps so timeline
## scrubbing and SequenceRenderer produce identical frames.

const PIN_PRESETS := ["top_edge", "top_corners", "left_edge", "center", "none"]
const SIM_DT := 1.0 / 60.0
const SNAPSHOT_STEP := 0.5

var _document = null
var _clothes: Dictionary = {}   # object_id -> {mesh_inst, config_hash, sim}


func setup(document) -> void:
	_document = document


func reset() -> void:
	for id in _clothes.keys():
		var entry: Dictionary = _clothes[id]
		var mi: Node = entry.get("mesh_inst")
		if mi != null and is_instance_valid(mi):
			if mi.get_parent() != null:
				mi.get_parent().remove_child(mi)
			mi.queue_free()
	_clothes.clear()


static func default_cloth() -> Dictionary:
	return {
		"enabled": true,
		"cols": 12,
		"rows": 12,
		"width": 2.0,
		"height": 2.0,
		"pin_preset": "top_corners",
		"stiffness": 0.92,
		"bend_stiffness": 0.45,
		"damping": 0.025,
		"gravity": Vector3(0.0, -9.8, 0.0),
		"wind": Vector3(0.6, 0.0, 0.35),
		"wind_turbulence": 0.4,
		"substeps": 4,
		"collide_ground": true,
		"collide_scene": true,
		"collision_margin": 0.05,
		"use_force_fields": true,
		"color": "#C8D0DC",
		"roughness": 0.65,
	}


static func normalize_cloth(raw: Variant) -> Dictionary:
	var out := default_cloth()
	if not (raw is Dictionary):
		return out
	var d := raw as Dictionary
	out["enabled"] = bool(d.get("enabled", true))
	out["cols"] = clampi(int(d.get("cols", 12)), 4, 32)
	out["rows"] = clampi(int(d.get("rows", 12)), 4, 32)
	out["width"] = clampf(float(d.get("width", 2.0)), 0.2, 20.0)
	out["height"] = clampf(float(d.get("height", 2.0)), 0.2, 20.0)
	var pin := str(d.get("pin_preset", "top_corners"))
	out["pin_preset"] = pin if pin in PIN_PRESETS else "top_corners"
	out["stiffness"] = clampf(float(d.get("stiffness", 0.92)), 0.05, 1.0)
	out["bend_stiffness"] = clampf(float(d.get("bend_stiffness", 0.45)), 0.0, 1.0)
	out["damping"] = clampf(float(d.get("damping", 0.025)), 0.0, 0.5)
	out["gravity"] = _as_vec3(d.get("gravity", Vector3(0.0, -9.8, 0.0)))
	out["wind"] = _as_vec3(d.get("wind", Vector3(0.6, 0.0, 0.35)))
	out["wind_turbulence"] = clampf(float(d.get("wind_turbulence", 0.4)), 0.0, 10.0)
	out["substeps"] = clampi(int(d.get("substeps", 4)), 1, 12)
	out["collide_ground"] = bool(d.get("collide_ground", true))
	out["collide_scene"] = bool(d.get("collide_scene", true))
	out["collision_margin"] = clampf(float(d.get("collision_margin", 0.05)), 0.01, 0.5)
	out["use_force_fields"] = bool(d.get("use_force_fields", true))
	out["color"] = str(d.get("color", "#C8D0DC"))
	out["roughness"] = clampf(float(d.get("roughness", 0.65)), 0.0, 1.0)
	return out


static func cloth_to_json(raw: Variant) -> Dictionary:
	var cfg := normalize_cloth(raw)
	cfg["gravity"] = _vec3_to_json(cfg["gravity"])
	cfg["wind"] = _vec3_to_json(cfg["wind"])
	return cfg


func build_cloth_node(obj: Dictionary, parent_node: Node3D) -> void:
	var id := str(obj.get("id", ""))
	if id == "" or parent_node == null:
		return
	remove_cloth(id)
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	var cfg := normalize_cloth(obj.get("cloth", {}))
	var mat := StandardMaterial3D.new()
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color.from_string(str(cfg["color"]), Color(0.78, 0.82, 0.86))
	mat.roughness = float(cfg["roughness"])
	mi.material_override = mat
	mi.mesh = ArrayMesh.new()
	parent_node.add_child(mi)
	_clothes[id] = {
		"mesh_inst": mi,
		"config_hash": "",
		"sim": {},
	}
	sync_cloth(obj, parent_node)
	evaluate_cloth_at(id, _document.current_time if _document != null else 0.0)


func remove_cloth(id: String) -> void:
	if not _clothes.has(id):
		return
	var entry: Dictionary = _clothes[id]
	var mi: Node = entry.get("mesh_inst")
	if mi != null and is_instance_valid(mi):
		if mi.get_parent() != null:
			mi.get_parent().remove_child(mi)
		mi.queue_free()
	_clothes.erase(id)


func sync_cloth(obj: Dictionary, parent_node: Node3D) -> void:
	var id := str(obj.get("id", ""))
	if not _clothes.has(id):
		build_cloth_node(obj, parent_node)
		return
	var entry: Dictionary = _clothes[id]
	var mi: MeshInstance3D = entry.get("mesh_inst") as MeshInstance3D
	if mi == null or not is_instance_valid(mi):
		build_cloth_node(obj, parent_node)
		return
	var cfg := normalize_cloth(obj.get("cloth", {}))
	if mi.material_override is StandardMaterial3D:
		var mat := mi.material_override as StandardMaterial3D
		mat.albedo_color = Color.from_string(str(cfg["color"]), Color(0.78, 0.82, 0.86))
		mat.roughness = float(cfg["roughness"])
	var hash_str := JSON.stringify(cloth_to_json(cfg))
	if str(entry.get("config_hash", "")) != hash_str:
		entry["config_hash"] = hash_str
		entry["sim"] = _init_sim(cfg, parent_node.global_transform)
		_rebuild_mesh(mi, entry["sim"], cfg, parent_node.global_transform)


func invalidate_cache(id: String = "") -> void:
	if id != "":
		if _clothes.has(id):
			_clothes[id]["config_hash"] = ""
		return
	for cid in _clothes.keys():
		_clothes[cid]["config_hash"] = ""


func evaluate_all(time: float) -> void:
	if _document == null:
		return
	for obj in _document.objects:
		if not (obj is Dictionary) or str(obj.get("kind", "")) != "cloth":
			continue
		evaluate_cloth_at(str(obj.get("id", "")), time)


func evaluate_cloth_at(id: String, time: float) -> void:
	if _document == null or not _clothes.has(id):
		return
	var obj: Dictionary = _document.get_object(id) as Dictionary
	var parent_node: Node3D = _document.nodes.get(id) as Node3D
	if obj.is_empty() or parent_node == null:
		return
	var entry: Dictionary = _clothes[id]
	var mi: MeshInstance3D = entry.get("mesh_inst") as MeshInstance3D
	if mi == null or not is_instance_valid(mi):
		return
	var cfg := normalize_cloth(obj.get("cloth", {}))
	if not bool(cfg["enabled"]) or not bool(obj.get("visible", true)):
		return
	var sim: Dictionary = entry.get("sim", {})
	if sim.is_empty():
		sim = _init_sim(cfg, parent_node.global_transform)
		entry["sim"] = sim

	var target_t := maxf(0.0, time)
	var sim_t := float(sim.get("time", 0.0))
	if target_t < sim_t - 0.0001:
		_restore_or_reset(sim, cfg, parent_node.global_transform, target_t)
		sim_t = float(sim.get("time", 0.0))

	var colliders := _collect_colliders(id) if bool(cfg["collide_scene"]) else []
	var steps := clampi(int(floor((target_t - sim_t) / SIM_DT)), 0, 2400)
	for _s in range(steps):
		_step_cloth(sim, cfg, parent_node.global_transform, colliders)
		var nt := float(sim["time"])
		var bucket := int(floor(nt / SNAPSHOT_STEP))
		if bucket > int(sim.get("last_bucket", -1)):
			sim["last_bucket"] = bucket
			_save_snapshot(sim)
	_rebuild_mesh(mi, sim, cfg, parent_node.global_transform)


func vertex_positions(id: String) -> PackedVector3Array:
	if not _clothes.has(id):
		return PackedVector3Array()
	var sim: Dictionary = _clothes[id].get("sim", {})
	return (sim.get("pos", PackedVector3Array()) as PackedVector3Array).duplicate()


func _init_sim(cfg: Dictionary, world_xf: Transform3D) -> Dictionary:
	var cols := int(cfg["cols"])
	var rows := int(cfg["rows"])
	var w := float(cfg["width"])
	var h := float(cfg["height"])
	var pos := PackedVector3Array()
	var prev := PackedVector3Array()
	var pinned := PackedByteArray()
	var uvs := PackedVector2Array()
	var rest_pos := PackedVector3Array()
	var pin_preset := str(cfg["pin_preset"])

	for r in range(rows + 1):
		var v := float(r) / float(rows)
		for c in range(cols + 1):
			var u := float(c) / float(cols)
			var local := Vector3((u - 0.5) * w, (0.5 - v) * h, 0.0)
			var wp := world_xf * local
			rest_pos.append(local)
			pos.append(wp)
			prev.append(wp)
			uvs.append(Vector2(u, v))
			var is_pin := 0
			match pin_preset:
				"top_edge":
					if r == 0:
						is_pin = 1
				"top_corners":
					if r == 0 and (c == 0 or c == cols):
						is_pin = 1
				"left_edge":
					if c == 0:
						is_pin = 1
				"center":
					if r == rows / 2 and c == cols / 2:
						is_pin = 1
			pinned.append(is_pin)

	var stride := cols + 1
	var structural: Array = []
	var bend: Array = []
	for r in range(rows + 1):
		for c in range(cols + 1):
			var idx := r * stride + c
			if c < cols:
				structural.append([idx, idx + 1, pos[idx].distance_to(pos[idx + 1])])
			if r < rows:
				structural.append([idx, idx + stride, pos[idx].distance_to(pos[idx + stride])])
			if c < cols and r < rows:
				structural.append([idx, idx + stride + 1, pos[idx].distance_to(pos[idx + stride + 1])])
				structural.append([idx + 1, idx + stride, pos[idx + 1].distance_to(pos[idx + stride])])
			if c + 2 <= cols:
				bend.append([idx, idx + 2, pos[idx].distance_to(pos[idx + 2])])
			if r + 2 <= rows:
				bend.append([idx, idx + stride * 2, pos[idx].distance_to(pos[idx + stride * 2])])

	var indices := PackedInt32Array()
	for r in range(rows):
		for c in range(cols):
			var i0 := r * stride + c
			var i1 := i0 + 1
			var i2 := i0 + stride
			var i3 := i2 + 1
			indices.append(i0)
			indices.append(i1)
			indices.append(i2)
			indices.append(i1)
			indices.append(i3)
			indices.append(i2)

	return {
		"time": 0.0,
		"pos": pos,
		"prev": prev,
		"rest": rest_pos,
		"pinned": pinned,
		"uvs": uvs,
		"indices": indices,
		"structural": structural,
		"bend": bend,
		"snapshots": {},
		"last_bucket": -1,
	}


func _restore_or_reset(sim: Dictionary, cfg: Dictionary, world_xf: Transform3D, target_t: float) -> void:
	var snapshots: Dictionary = sim.get("snapshots", {})
	var best_t := -1.0
	for k in snapshots.keys():
		var st := float(k)
		if st <= target_t + 0.0001 and st > best_t:
			best_t = st
	if best_t >= 0.0:
		var snap: Dictionary = snapshots[best_t]
		sim["time"] = float(snap["time"])
		sim["pos"] = (snap["pos"] as PackedVector3Array).duplicate()
		sim["prev"] = (snap["prev"] as PackedVector3Array).duplicate()
		sim["last_bucket"] = int(floor(float(snap["time"]) / SNAPSHOT_STEP))
		return
	var fresh := _init_sim(cfg, world_xf)
	sim["time"] = 0.0
	sim["pos"] = fresh["pos"]
	sim["prev"] = fresh["prev"]
	sim["last_bucket"] = -1


func _save_snapshot(sim: Dictionary) -> void:
	var snapshots: Dictionary = sim["snapshots"]
	if snapshots.size() > 36:
		var keys := snapshots.keys()
		keys.sort()
		if keys.size() > 1:
			snapshots.erase(keys[1])
	snapshots[float(sim["time"])] = {
		"time": float(sim["time"]),
		"pos": (sim["pos"] as PackedVector3Array).duplicate(),
		"prev": (sim["prev"] as PackedVector3Array).duplicate(),
	}


func _step_cloth(sim: Dictionary, cfg: Dictionary, world_xf: Transform3D, colliders: Array) -> void:
	var pos: PackedVector3Array = sim["pos"]
	var prev: PackedVector3Array = sim["prev"]
	var rest: PackedVector3Array = sim["rest"]
	var pinned: PackedByteArray = sim["pinned"]
	var t := float(sim["time"])
	var damp := 1.0 - float(cfg["damping"])
	var grav: Vector3 = cfg["gravity"]
	var wind: Vector3 = cfg["wind"]
	var turb := float(cfg["wind_turbulence"])
	var use_fields := bool(cfg["use_force_fields"]) and _document != null and _document.physics_system != null
	var dt2 := SIM_DT * SIM_DT

	for i in range(pos.size()):
		if pinned[i] == 1:
			var anchored := world_xf * rest[i]
			pos[i] = anchored
			prev[i] = anchored
			continue
		var cur := pos[i]
		var vel := (cur - prev[i]) * damp
		var acc := grav + wind
		if turb > 0.001:
			var np := cur * 1.4 + Vector3(t * 2.2, t * 1.3, t * 1.7)
			acc += Vector3(sin(np.x + np.y), cos(np.y + np.z), sin(np.z - np.x)) * turb
		if use_fields:
			acc += _document.physics_system.sample_force(cur, vel / SIM_DT, t)
		prev[i] = cur
		pos[i] = cur + vel + acc * dt2

	var stiff := float(cfg["stiffness"])
	var bend_stiff := float(cfg["bend_stiffness"])
	var substeps := int(cfg["substeps"])
	var structural: Array = sim["structural"]
	var bend: Array = sim["bend"]
	var collide_g := bool(cfg["collide_ground"])
	var margin := float(cfg["collision_margin"])

	for _sub in range(substeps):
		for c in structural:
			_solve_constraint(pos, pinned, int(c[0]), int(c[1]), float(c[2]), stiff)
		if bend_stiff > 0.001:
			for c in bend:
				_solve_constraint(pos, pinned, int(c[0]), int(c[1]), float(c[2]), bend_stiff)
		if collide_g:
			for i in range(pos.size()):
				if pinned[i] == 0 and pos[i].y < margin:
					var p := pos[i]
					p.y = margin
					pos[i] = p
		if not colliders.is_empty():
			for i in range(pos.size()):
				if pinned[i] == 1:
					continue
				var wp := pos[i]
				for col in colliders:
					var cd := col as Dictionary
					if str(cd["kind"]) == "sphere":
						var center: Vector3 = cd["center"]
						var rad := float(cd["radius"]) + margin
						var dvec := wp - center
						var d := dvec.length()
						if d < rad and d > 0.0001:
							wp = center + (dvec / d) * rad
					else:
						var box: AABB = (cd["aabb"] as AABB).grow(margin)
						if box.has_point(wp):
							var cpos := box.get_center()
							var half := box.size * 0.5
							var lp := wp - cpos
							var dx := half.x - absf(lp.x)
							var dy := half.y - absf(lp.y)
							var dz := half.z - absf(lp.z)
							if dx < dy and dx < dz:
								wp.x = cpos.x + signf(lp.x) * half.x
							elif dy < dz:
								wp.y = cpos.y + signf(lp.y) * half.y
							else:
								wp.z = cpos.z + signf(lp.z) * half.z
				pos[i] = wp

	sim["pos"] = pos
	sim["prev"] = prev
	sim["time"] = t + SIM_DT


static func _solve_constraint(pos: PackedVector3Array, pinned: PackedByteArray,
		a: int, b: int, rest_len: float, stiffness: float) -> void:
	var pa := pos[a]
	var pb := pos[b]
	var delta := pb - pa
	var dist := delta.length()
	if dist < 0.000001:
		return
	var diff := ((dist - rest_len) / dist) * stiffness
	var corr := delta * diff
	var pa_pin := pinned[a] == 1
	var pb_pin := pinned[b] == 1
	if pa_pin and pb_pin:
		return
	if pa_pin:
		pos[b] = pb - corr
	elif pb_pin:
		pos[a] = pa + corr
	else:
		pos[a] = pa + corr * 0.5
		pos[b] = pb - corr * 0.5


func _rebuild_mesh(mi: MeshInstance3D, sim: Dictionary, _cfg: Dictionary, world_xf: Transform3D) -> void:
	var pos: PackedVector3Array = sim["pos"]
	var uvs: PackedVector2Array = sim["uvs"]
	var indices: PackedInt32Array = sim["indices"]
	if pos.is_empty() or indices.is_empty():
		return
	var inv_xf := world_xf.affine_inverse()
	var local_verts := PackedVector3Array()
	local_verts.resize(pos.size())
	var normals := PackedVector3Array()
	normals.resize(pos.size())
	for i in range(pos.size()):
		local_verts[i] = inv_xf * pos[i]
		normals[i] = Vector3.ZERO
	for ti in range(0, indices.size(), 3):
		var i0 := indices[ti]
		var i1 := indices[ti + 1]
		var i2 := indices[ti + 2]
		var n := (local_verts[i1] - local_verts[i0]).cross(local_verts[i2] - local_verts[i0])
		normals[i0] += n
		normals[i1] += n
		normals[i2] += n
	for i in range(normals.size()):
		var n := normals[i]
		normals[i] = n.normalized() if n.length_squared() > 0.000001 else Vector3.UP

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = local_verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mi.mesh = am


func _collect_colliders(ignore_id: String) -> Array:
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
