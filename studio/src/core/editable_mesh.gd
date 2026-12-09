extends RefCounted
## Simple polygon modeling mesh data and operations for Kinema Studio.
##
## Stores clean indexed vertices + n-gon faces so Box, Plane, Cylinder, Cone,
## Sphere, and Torus primitives can be converted to editable meshes and modified
## with Extrude, Inset, Bevel, Subdivide, Delete, Merge, Mirror, Normals, and
## Vertex/Edge/Face transforms.

const SELECT_MODES := ["object", "vertex", "edge", "face"]


static func empty_mesh() -> Dictionary:
	return {
		"vertices": [],
		"faces": [],
		"smooth": false,
	}


static func normalize(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return from_primitive("box")
	var d := raw as Dictionary
	var verts: Array = []
	for v in d.get("vertices", []):
		verts.append(_as_vec3(v))
	var faces: Array = []
	for f in d.get("faces", []):
		if not (f is Array):
			continue
		var poly: Array = []
		for idx in (f as Array):
			var vi := int(idx)
			if vi >= 0 and vi < verts.size() and not poly.has(vi):
				poly.append(vi)
		if poly.size() >= 3:
			faces.append(poly)
	if verts.is_empty() or faces.is_empty():
		return from_primitive("box")
	return {
		"vertices": verts,
		"faces": faces,
		"smooth": bool(d.get("smooth", false)),
	}


static func to_json(raw: Variant) -> Dictionary:
	var data := normalize(raw)
	var jverts: Array = []
	for v in data["vertices"]:
		var vec := v as Vector3
		jverts.append([vec.x, vec.y, vec.z])
	return {
		"vertices": jverts,
		"faces": (data["faces"] as Array).duplicate(true),
		"smooth": bool(data.get("smooth", false)),
	}


static func from_primitive(kind: String) -> Dictionary:
	match kind:
		"plane":
			return {
				"vertices": [
					Vector3(-1.0, 0.0, -1.0),
					Vector3(1.0, 0.0, -1.0),
					Vector3(1.0, 0.0, 1.0),
					Vector3(-1.0, 0.0, 1.0),
				],
				"faces": [[0, 1, 2, 3]],
				"smooth": false,
			}
		"cylinder":
			return _build_cylinder(16, 0.5, 0.5, 1.0, true)
		"cone":
			return _build_cone(16, 0.5, 1.0)
		"sphere":
			return _build_sphere(16, 10, 0.5)
		"torus":
			return _build_torus(16, 10, 0.42, 0.14)
		_:
			# Unit cube centered at origin with outward clockwise faces.
			return {
				"vertices": [
					Vector3(-0.5, -0.5, 0.5),   # 0 front-bottom-left
					Vector3(0.5, -0.5, 0.5),    # 1 front-bottom-right
					Vector3(0.5, 0.5, 0.5),     # 2 front-top-right
					Vector3(-0.5, 0.5, 0.5),    # 3 front-top-left
					Vector3(-0.5, -0.5, -0.5),  # 4 back-bottom-left
					Vector3(0.5, -0.5, -0.5),   # 5 back-bottom-right
					Vector3(0.5, 0.5, -0.5),    # 6 back-top-right
					Vector3(-0.5, 0.5, -0.5),   # 7 back-top-left
				],
				"faces": [
					[3, 2, 1, 0], # +Z front
					[6, 7, 4, 5], # -Z back
					[2, 6, 5, 1], # +X right
					[7, 3, 0, 4], # -X left
					[7, 6, 2, 3], # +Y top
					[0, 1, 5, 4], # -Y bottom
				],
				"smooth": false,
			}


static func _build_cylinder(segs: int, r_top: float, r_bot: float, height: float, cap_top: bool) -> Dictionary:
	var verts: Array = []
	var faces: Array = []
	var half_h := height * 0.5
	for i in range(segs):
		var a := TAU * float(i) / float(segs)
		verts.append(Vector3(cos(a) * r_top, half_h, sin(a) * r_top))
	for i in range(segs):
		var a := TAU * float(i) / float(segs)
		verts.append(Vector3(cos(a) * r_bot, -half_h, sin(a) * r_bot))
	for i in range(segs):
		var next := (i + 1) % segs
		faces.append([i, next, segs + next, segs + i])
	if cap_top:
		var top_face: Array = []
		for i in range(segs - 1, -1, -1):
			top_face.append(i)
		faces.append(top_face)
	var bot_face: Array = []
	for i in range(segs):
		bot_face.append(segs + i)
	faces.append(bot_face)
	return {"vertices": verts, "faces": faces, "smooth": true}


static func _build_cone(segs: int, radius: float, height: float) -> Dictionary:
	var verts: Array = [Vector3(0.0, height * 0.5, 0.0)]
	var faces: Array = []
	for i in range(segs):
		var a := TAU * float(i) / float(segs)
		verts.append(Vector3(cos(a) * radius, -height * 0.5, sin(a) * radius))
	for i in range(segs):
		var next := (i + 1) % segs
		faces.append([0, 1 + next, 1 + i])
	var bot: Array = []
	for i in range(segs):
		bot.append(1 + i)
	faces.append(bot)
	return {"vertices": verts, "faces": faces, "smooth": false}


static func _build_sphere(rings_h: int, rings_v: int, radius: float) -> Dictionary:
	var verts: Array = [Vector3(0.0, radius, 0.0)]
	var faces: Array = []
	for iv in range(1, rings_v):
		var phi := PI * float(iv) / float(rings_v)
		var y := cos(phi) * radius
		var r := sin(phi) * radius
		for ih in range(rings_h):
			var theta := TAU * float(ih) / float(rings_h)
			verts.append(Vector3(cos(theta) * r, y, sin(theta) * r))
	var south := verts.size()
	verts.append(Vector3(0.0, -radius, 0.0))

	for ih in range(rings_h):
		var next := (ih + 1) % rings_h
		faces.append([0, 1 + next, 1 + ih])
	for iv in range(rings_v - 2):
		var row0 := 1 + iv * rings_h
		var row1 := row0 + rings_h
		for ih in range(rings_h):
			var next := (ih + 1) % rings_h
			faces.append([row0 + ih, row0 + next, row1 + next, row1 + ih])
	var last_row := 1 + (rings_v - 2) * rings_h
	for ih in range(rings_h):
		var next := (ih + 1) % rings_h
		faces.append([last_row + ih, last_row + next, south])
	return {"vertices": verts, "faces": faces, "smooth": true}


static func _build_torus(major_segs: int, minor_segs: int, major_r: float, minor_r: float) -> Dictionary:
	var verts: Array = []
	var faces: Array = []
	for i in range(major_segs):
		var u := TAU * float(i) / float(major_segs)
		var cu := cos(u)
		var su := sin(u)
		for j in range(minor_segs):
			var v := TAU * float(j) / float(minor_segs)
			var r := major_r + cos(v) * minor_r
			verts.append(Vector3(cu * r, sin(v) * minor_r, su * r))
	for i in range(major_segs):
		var ni := (i + 1) % major_segs
		for j in range(minor_segs):
			var nj := (j + 1) % minor_segs
			var a := i * minor_segs + j
			var b := ni * minor_segs + j
			var c := ni * minor_segs + nj
			var d := i * minor_segs + nj
			faces.append([a, b, c, d])
	return {"vertices": verts, "faces": faces, "smooth": true}


# -------------------------------------------------------------------------
# Conversion to ArrayMesh & Topology Queries
# -------------------------------------------------------------------------

static func to_array_mesh(raw: Variant) -> ArrayMesh:
	var data := normalize(raw)
	var verts: Array = data["vertices"]
	var faces: Array = data["faces"]
	var smooth := bool(data.get("smooth", false))

	var pos_arr := PackedVector3Array()
	var norm_arr := PackedVector3Array()
	var uv_arr := PackedVector2Array()
	var idx_arr := PackedInt32Array()

	var smooth_normals: Array[Vector3] = []
	if smooth:
		smooth_normals.resize(verts.size())
		for i in range(verts.size()):
			smooth_normals[i] = Vector3.ZERO
		for f in faces:
			var fn := _face_normal(verts, f)
			for vi in f:
				smooth_normals[int(vi)] += fn
		for i in range(smooth_normals.size()):
			var n := smooth_normals[i]
			smooth_normals[i] = n.normalized() if n.length_squared() > 0.000001 else Vector3.UP

	for f in faces:
		var poly: Array = f
		if poly.size() < 3:
			continue
		var fn := _face_normal(verts, poly)
		for i in range(1, poly.size() - 1):
			var tri := [int(poly[0]), int(poly[i]), int(poly[i + 1])]
			for vi in tri:
				var p: Vector3 = verts[vi]
				idx_arr.append(pos_arr.size())
				pos_arr.append(p)
				norm_arr.append(smooth_normals[vi] if smooth else fn)
				uv_arr.append(Vector2(p.x + 0.5, p.z + 0.5))

	var am := ArrayMesh.new()
	if pos_arr.is_empty():
		return am
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = pos_arr
	arrays[Mesh.ARRAY_NORMAL] = norm_arr
	arrays[Mesh.ARRAY_TEX_UV] = uv_arr
	arrays[Mesh.ARRAY_INDEX] = idx_arr
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return am


static func edges(data: Dictionary) -> Array:
	var seen := {}
	var out: Array = []
	for f in data.get("faces", []):
		var poly: Array = f
		var count := poly.size()
		for i in range(count):
			var a := int(poly[i])
			var b := int(poly[(i + 1) % count])
			var lo := mini(a, b)
			var hi := maxi(a, b)
			var key := "%d_%d" % [lo, hi]
			if not seen.has(key):
				seen[key] = true
				out.append([lo, hi])
	return out


static func face_center(data: Dictionary, face_idx: int) -> Vector3:
	var verts: Array = data.get("vertices", [])
	var faces: Array = data.get("faces", [])
	if face_idx < 0 or face_idx >= faces.size():
		return Vector3.ZERO
	var poly: Array = faces[face_idx]
	var sum := Vector3.ZERO
	for vi in poly:
		sum += verts[int(vi)] as Vector3
	return sum / float(maxi(1, poly.size()))


static func _face_normal(verts: Array, poly: Array) -> Vector3:
	if poly.size() < 3:
		return Vector3.UP
	var a := verts[int(poly[0])] as Vector3
	var b := verts[int(poly[1])] as Vector3
	var c := verts[int(poly[2])] as Vector3
	# Clockwise in Godot right-handed coords: (c - a) x (b - a) points outward.
	var n := (c - a).cross(b - a)
	return n.normalized() if n.length_squared() > 0.0000001 else Vector3.UP


static func vertices_for_selection(data: Dictionary, mode: String, indices: Array) -> Array[int]:
	var verts: Array = data.get("vertices", [])
	var seen := {}
	var out: Array[int] = []
	match mode:
		"vertex":
			for idx in indices:
				var vi := int(idx)
				if vi >= 0 and vi < verts.size() and not seen.has(vi):
					seen[vi] = true
					out.append(vi)
		"edge":
			var edge_list := edges(data)
			for idx in indices:
				var ei := int(idx)
				if ei >= 0 and ei < edge_list.size():
					for vi in edge_list[ei]:
						if not seen.has(vi):
							seen[vi] = true
							out.append(int(vi))
		"face":
			var faces: Array = data.get("faces", [])
			for idx in indices:
				var fi := int(idx)
				if fi >= 0 and fi < faces.size():
					for vi in faces[fi]:
						if not seen.has(vi):
							seen[vi] = true
							out.append(int(vi))
	return out


static func selection_centroid(data: Dictionary, mode: String, indices: Array) -> Vector3:
	var verts: Array = data.get("vertices", [])
	var vis := vertices_for_selection(data, mode, indices)
	if vis.is_empty():
		return Vector3.ZERO
	var sum := Vector3.ZERO
	for vi in vis:
		sum += verts[vi] as Vector3
	return sum / float(vis.size())


# -------------------------------------------------------------------------
# Modeling Operations (pure transforms on normalized dict -> new dict)
# -------------------------------------------------------------------------

static func translate_selection(raw: Dictionary, mode: String, indices: Array, delta: Vector3) -> Dictionary:
	var data := normalize(raw)
	var verts: Array = data["vertices"]
	for vi in vertices_for_selection(data, mode, indices):
		verts[vi] = (verts[vi] as Vector3) + delta
	return data


static func scale_selection(raw: Dictionary, mode: String, indices: Array, factor: Vector3) -> Dictionary:
	var data := normalize(raw)
	var verts: Array = data["vertices"]
	var vis := vertices_for_selection(data, mode, indices)
	if vis.is_empty():
		return data
	var center := selection_centroid(data, mode, indices)
	for vi in vis:
		var rel := (verts[vi] as Vector3) - center
		verts[vi] = center + Vector3(rel.x * factor.x, rel.y * factor.y, rel.z * factor.z)
	return data


static func rotate_selection(raw: Dictionary, mode: String, indices: Array, rot: Quaternion) -> Dictionary:
	var data := normalize(raw)
	var verts: Array = data["vertices"]
	var vis := vertices_for_selection(data, mode, indices)
	if vis.is_empty():
		return data
	var center := selection_centroid(data, mode, indices)
	var q := rot.normalized()
	for vi in vis:
		verts[vi] = center + (q * ((verts[vi] as Vector3) - center))
	return data


static func extrude_faces(raw: Dictionary, face_indices: Array, distance: float = 0.25) -> Dictionary:
	var data := normalize(raw)
	var verts: Array = data["vertices"]
	var faces: Array = data["faces"]
	var target_faces := _valid_face_indices(faces.size(), face_indices)
	if target_faces.is_empty():
		return data
	var avg_n := Vector3.ZERO
	for fi in target_faces:
		avg_n += _face_normal(verts, faces[fi])
	avg_n = avg_n.normalized() if avg_n.length_squared() > 0.00001 else Vector3.UP

	var new_faces: Array = []
	for fi in target_faces:
		var old_poly: Array = faces[fi]
		var n := _face_normal(verts, old_poly)
		var offset := (n if target_faces.size() == 1 else avg_n) * distance
		var extruded_poly: Array = []
		for vi in old_poly:
			var new_vi := verts.size()
			verts.append((verts[int(vi)] as Vector3) + offset)
			extruded_poly.append(new_vi)
		var count := old_poly.size()
		for i in range(count):
			var next := (i + 1) % count
			faces.append([int(old_poly[i]), int(old_poly[next]), int(extruded_poly[next]), int(extruded_poly[i])])
		faces[fi] = extruded_poly
		new_faces.append(fi)
	return data


static func inset_faces(raw: Dictionary, face_indices: Array, amount: float = 0.2) -> Dictionary:
	var data := normalize(raw)
	var verts: Array = data["vertices"]
	var faces: Array = data["faces"]
	var target_faces := _valid_face_indices(faces.size(), face_indices)
	var frac := clampf(amount, 0.02, 0.9)
	for fi in target_faces:
		var old_poly: Array = faces[fi]
		var center := face_center(data, fi)
		var inner_poly: Array = []
		for vi in old_poly:
			var new_vi := verts.size()
			verts.append((verts[int(vi)] as Vector3).lerp(center, frac))
			inner_poly.append(new_vi)
		var count := old_poly.size()
		for i in range(count):
			var next := (i + 1) % count
			faces.append([int(old_poly[i]), int(old_poly[next]), int(inner_poly[next]), int(inner_poly[i])])
		faces[fi] = inner_poly
	return data


static func bevel_faces(raw: Dictionary, face_indices: Array, offset: float = 0.12) -> Dictionary:
	var data := inset_faces(raw, face_indices, clampf(offset * 1.5, 0.05, 0.45))
	var verts: Array = data["vertices"]
	var faces: Array = data["faces"]
	for fi in _valid_face_indices(faces.size(), face_indices):
		var poly: Array = faces[fi]
		var n := _face_normal(verts, poly)
		for vi in poly:
			verts[int(vi)] = (verts[int(vi)] as Vector3) + n * offset
	return data


static func subdivide(raw: Dictionary, face_indices: Array = []) -> Dictionary:
	var data := normalize(raw)
	var verts: Array = data["vertices"]
	var faces: Array = data["faces"]
	var targets := _valid_face_indices(faces.size(), face_indices)
	if targets.is_empty():
		for i in range(faces.size()):
			targets.append(i)
	var target_set := {}
	for fi in targets:
		target_set[fi] = true
	var edge_mid := {}
	var out_faces: Array = []
	for fi in range(faces.size()):
		var poly: Array = faces[fi]
		if not target_set.has(fi):
			out_faces.append(poly)
			continue
		var center := face_center(data, fi)
		var center_vi := verts.size()
		verts.append(center)
		var mids: Array[int] = []
		var count := poly.size()
		for i in range(count):
			var a := int(poly[i])
			var b := int(poly[(i + 1) % count])
			var key := "%d_%d" % [mini(a, b), maxi(a, b)]
			if not edge_mid.has(key):
				edge_mid[key] = verts.size()
				verts.append(((verts[a] as Vector3) + (verts[b] as Vector3)) * 0.5)
			mids.append(int(edge_mid[key]))
		for i in range(count):
			var prev_mid := mids[(i - 1 + count) % count]
			out_faces.append([int(poly[i]), mids[i], center_vi, prev_mid])
	data["faces"] = out_faces
	return data


static func delete_faces(raw: Dictionary, face_indices: Array) -> Dictionary:
	var data := normalize(raw)
	var faces: Array = data["faces"]
	var drop := {}
	for fi in _valid_face_indices(faces.size(), face_indices):
		drop[fi] = true
	if drop.size() >= faces.size():
		# Keep at least 1 face so the object stays valid.
		return data
	var kept: Array = []
	for i in range(faces.size()):
		if not drop.has(i):
			kept.append(faces[i])
	data["faces"] = kept
	return _prune_unused_vertices(data)


static func merge_by_distance(raw: Dictionary, threshold: float = 0.01) -> Dictionary:
	var data := normalize(raw)
	var verts: Array = data["vertices"]
	var faces: Array = data["faces"]
	var remap: Array[int] = []
	remap.resize(verts.size())
	var merged: Array = []
	var th := maxf(0.0001, threshold)
	for i in range(verts.size()):
		var v: Vector3 = verts[i]
		var found := -1
		for j in range(merged.size()):
			if (merged[j] as Vector3).distance_to(v) <= th:
				found = j
				break
		if found < 0:
			found = merged.size()
			merged.append(v)
		remap[i] = found
	var clean_faces: Array = []
	for f in faces:
		var poly: Array = []
		for vi in f:
			var nv := remap[int(vi)]
			if poly.is_empty() or int(poly[poly.size() - 1]) != nv:
				if not poly.has(nv):
					poly.append(nv)
		if poly.size() >= 3:
			clean_faces.append(poly)
	if clean_faces.is_empty():
		return data
	return {"vertices": merged, "faces": clean_faces, "smooth": bool(data.get("smooth", false))}


static func mirror(raw: Dictionary, axis: String) -> Dictionary:
	var data := normalize(raw)
	var verts: Array = data["vertices"]
	var faces: Array = data["faces"]
	for i in range(verts.size()):
		var v := verts[i] as Vector3
		match axis:
			"x":
				v.x = -v.x
			"y":
				v.y = -v.y
			"z":
				v.z = -v.z
		verts[i] = v
	for i in range(faces.size()):
		var f := (faces[i] as Array).duplicate()
		f.reverse()
		faces[i] = f
	return data


static func flip_normals(raw: Dictionary, face_indices: Array = []) -> Dictionary:
	var data := normalize(raw)
	var faces: Array = data["faces"]
	var targets := _valid_face_indices(faces.size(), face_indices)
	if targets.is_empty():
		for i in range(faces.size()):
			targets.append(i)
	for fi in targets:
		var f := (faces[fi] as Array).duplicate()
		f.reverse()
		faces[fi] = f
	return data


static func _prune_unused_vertices(data: Dictionary) -> Dictionary:
	var verts: Array = data["vertices"]
	var faces: Array = data["faces"]
	var used := {}
	for f in faces:
		for vi in f:
			used[int(vi)] = true
	var new_verts: Array = []
	var map := {}
	for i in range(verts.size()):
		if used.has(i):
			map[i] = new_verts.size()
			new_verts.append(verts[i])
	var new_faces: Array = []
	for f in faces:
		var poly: Array = []
		for vi in f:
			poly.append(int(map[int(vi)]))
		new_faces.append(poly)
	return {"vertices": new_verts, "faces": new_faces, "smooth": bool(data.get("smooth", false))}


static func _valid_face_indices(face_count: int, raw_indices: Array) -> Array[int]:
	var seen := {}
	var out: Array[int] = []
	for raw in raw_indices:
		var fi := int(raw)
		if fi >= 0 and fi < face_count and not seen.has(fi):
			seen[fi] = true
			out.append(fi)
	return out


static func _as_vec3(v: Variant) -> Vector3:
	if v is Vector3:
		return v as Vector3
	if v is Array and (v as Array).size() >= 3:
		var a := v as Array
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	return Vector3.ZERO
