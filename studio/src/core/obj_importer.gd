extends RefCounted
## Runtime Wavefront OBJ loader.
##
## Godot only ships an OBJ importer inside the editor, so a shipped app cannot
## import OBJ through ResourceLoader. This parser builds a real ArrayMesh at
## runtime: positions, UVs, normals, material groups, MTL base colours and
## diffuse textures. Unsupported MTL features fall back to a plain PBR material
## instead of failing the import.

class Surface:
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()

var _positions := PackedVector3Array()
## Raw OBJ texture coordinates (v not yet flipped).
var _uvs := PackedVector2Array()
var _normals := PackedVector3Array()
var _surfaces: Dictionary = {}
var _materials: Dictionary = {}
var _current_material := ""
var _base_dir := ""
## Lines between progress reports while parsing.
const REPORT_EVERY := 20000

## `job` (optional ImportJob) receives parse progress between 0.3 and 0.95.
func build(path: String, job = null) -> Node3D:
	return _parse(path, job)

## Parses in runs: consecutive `v`, `vn`, `vt` and `f` records are joined and
## their numbers parsed by one native split_floats call per run, then turned
## into vectors natively. GDScript only loops over face corners. Duplicate
## corners are merged afterwards by SurfaceTool.index() (native hashing), so
## a smooth mesh uploads each shared vertex once.
func _parse(path: String, job = null) -> Node3D:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null
	_base_dir = path.get_base_dir()
	var text := file.get_as_text()
	file.close()
	if text.is_empty():
		return null
	if text.contains("\r"):
		text = text.replace("\r", "")
	if text.contains("\t"):
		text = text.replace("\t", " ")

	var lines := text.split("\n")
	text = ""

	var total := lines.size()
	var i := 0
	var next_report := REPORT_EVERY
	while i < total:
		if i >= next_report:
			next_report = i + REPORT_EVERY
			if job != null:
				if job.is_cancelled():
					return null
				job.report("Parsing model", 0.3 + 0.55 * float(i) / float(maxi(total, 1)), 0.0, 1.0)
		var line := lines[i].strip_edges()
		if line.length() < 2 or line.unicode_at(0) == 35:  # '#'
			i += 1
			continue
		var c0 := line.unicode_at(0)
		var c1 := line.unicode_at(1)
		if c0 == 118 and c1 == 32:  # v
			i = _read_vector_run(lines, i, "v ", 0)
			continue
		if c0 == 118 and line.begins_with("vn "):
			i = _read_vector_run(lines, i, "vn ", 1)
			continue
		if c0 == 118 and line.begins_with("vt "):
			i = _read_vector_run(lines, i, "vt ", 2)
			continue
		if c0 == 102 and c1 == 32:  # f
			i = _read_face_run(lines, i)
			continue
		var parts := line.split(" ", false)
		if not parts.is_empty():
			match parts[0]:
				"usemtl":
					_current_material = line.substr(7).strip_edges() if line.length() > 7 else ""
				"mtllib":
					_load_mtl_line(line.substr(6).strip_edges())
		i += 1
	lines = PackedStringArray()

	if _positions.is_empty():
		return null
	if job != null:
		job.report("Building mesh", 0.86, 0.97, 1.5)

	var mesh := ArrayMesh.new()
	var materials := {}
	for key in _surfaces.keys():
		var surface: Surface = _surfaces[key]
		if surface.positions.is_empty():
			continue
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = surface.positions
		arrays[Mesh.ARRAY_NORMAL] = surface.normals
		arrays[Mesh.ARRAY_TEX_UV] = surface.uvs
		var st := SurfaceTool.new()
		st.create_from_arrays(arrays, Mesh.PRIMITIVE_TRIANGLES)
		st.index()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, st.commit_to_arrays())
		var index := mesh.get_surface_count() - 1
		materials[index] = _material_for(str(key))
	for index in materials.keys():
		mesh.surface_set_material(int(index), materials[index])

	if mesh.get_surface_count() == 0:
		return null
	var instance := MeshInstance3D.new()
	instance.name = "Model"
	instance.mesh = mesh
	var root := Node3D.new()
	root.name = "ImportedModel"
	root.add_child(instance)
	return root

## Reads consecutive records with `prefix` starting at `start` and returns the
## first line after the run. kind 0 = position, 1 = normal, 2 = uv.
func _read_vector_run(lines: PackedStringArray, start: int, prefix: String, kind: int) -> int:
	var end := start + 1
	var total := lines.size()
	while end < total and lines[end].begins_with(prefix):
		end += 1
	var count := end - start
	var block := " ".join(lines.slice(start, end)).replace(prefix, " ")
	var nums := block.split_floats(" ", false)
	var width := 2 if kind == 2 else 3
	var stride := nums.size() / count if count > 0 else 0
	if stride * count == nums.size() and stride >= width:
		if stride == width:
			var packed := PackedFloat32Array(Array(nums)).to_byte_array()
			if kind == 2:
				_uvs.append_array(packed.to_vector2_array())
			elif kind == 1:
				_normals.append_array(packed.to_vector3_array())
			else:
				_positions.append_array(packed.to_vector3_array())
			return end
		# Uniform but wider records (vertex colours, 3-component UVs).
		for r in range(count):
			var o := r * stride
			if kind == 2:
				_uvs.append(Vector2(nums[o], nums[o + 1]))
			elif kind == 1:
				_normals.append(Vector3(nums[o], nums[o + 1], nums[o + 2]))
			else:
				_positions.append(Vector3(nums[o], nums[o + 1], nums[o + 2]))
		return end
	# Ragged run: one line at a time.
	for r in range(start, end):
		var v := lines[r].substr(prefix.length()).split_floats(" ", false)
		if v.size() < width:
			# Keep indices aligned with the file even for a broken record.
			v = PackedFloat64Array([0.0, 0.0, 0.0])
		if kind == 2:
			_uvs.append(Vector2(v[0], v[1]))
		elif kind == 1:
			_normals.append(Vector3(v[0], v[1], v[2]))
		else:
			_positions.append(Vector3(v[0], v[1], v[2]))
	return end

## Reads consecutive `f` records. When every face in the run has the same
## corner count and corner layout the whole run is parsed in one native call;
## otherwise faces are read one by one.
func _read_face_run(lines: PackedStringArray, start: int) -> int:
	var end := start + 1
	var total := lines.size()
	while end < total and lines[end].begins_with("f "):
		end += 1
	var first := lines[start].substr(2).strip_edges()
	var first_corner := first.get_slice(" ", 0)
	var slashes := first_corner.count("/")
	var double := first_corner.contains("//")
	var corners := first.split(" ", false).size()
	var valid_layout := slashes <= 2 and (not double or slashes == 2) and corners >= 3
	if valid_layout:
		var block := " ".join(lines.slice(start, end)).replace("f ", " ")
		if double:
			block = block.replace("//", "/0/")
		if slashes > 0:
			block = block.replace("/", " ")
		var nums := block.split_floats(" ", false)
		var stride := slashes + 1
		var per_face := corners * stride
		if nums.size() == per_face * (end - start):
			_emit_face_run(_surface_for(_current_material), nums, end - start, corners, stride)
			return end
	for r in range(start, end):
		_add_face(lines[r].split(" ", false))
	return end

## Hot loop for a uniform face run: emits the fan-triangulated corners in
## Godot winding straight from the parsed numbers, with index resolution
## inlined. A face with an out-of-range index is skipped whole.
func _emit_face_run(surface: Surface, nums: PackedFloat64Array, faces: int, corners: int, stride: int) -> void:
	var order := PackedInt32Array()
	for t in range(1, corners - 1):
		order.append(0)
		order.append(t + 1)
		order.append(t)
	var pc := _positions.size()
	var uc := _uvs.size()
	var nc := _normals.size()
	var per_face := corners * stride
	var has_uv := stride > 1
	var has_n := stride > 2
	var resolved := PackedInt32Array()
	resolved.resize(corners * 3)
	for f in range(faces):
		var base := f * per_face
		var ok := true
		for c in range(corners):
			var o := base + c * stride
			var v := int(nums[o])
			var vi := v - 1 if v > 0 else pc + v
			if v == 0 or vi < 0 or vi >= pc:
				ok = false
				break
			resolved[c * 3] = vi
			var ui := -1
			if has_uv:
				var u := int(nums[o + 1])
				ui = u - 1 if u > 0 else (uc + u if u < 0 else -1)
				if ui >= uc:
					ui = -1
			resolved[c * 3 + 1] = ui
			var ni := -1
			if has_n:
				var n := int(nums[o + 2])
				ni = n - 1 if n > 0 else (nc + n if n < 0 else -1)
				if ni >= nc:
					ni = -1
			resolved[c * 3 + 2] = ni
		if not ok:
			continue
		var flat := Vector3.ZERO
		if not has_n or resolved[2] < 0 or resolved[5] < 0 or resolved[8] < 0:
			var pa := _positions[resolved[0]]
			flat = (_positions[resolved[3]] - pa).cross(_positions[resolved[6]] - pa).normalized()
		for k in order:
			var r: int = k * 3
			surface.positions.append(_positions[resolved[r]])
			var ni2 := resolved[r + 2]
			surface.normals.append(_normals[ni2] if ni2 >= 0 else flat)
			var ui2 := resolved[r + 1]
			if ui2 >= 0:
				var uv := _uvs[ui2]
				surface.uvs.append(Vector2(uv.x, 1.0 - uv.y))
			else:
				surface.uvs.append(Vector2.ZERO)

func _index_int(value: int, count: int) -> int:
	if value == 0:
		return -1
	var index := value - 1 if value > 0 else count + value
	if index < 0 or index >= count:
		return -1
	return index

func _add_face(parts: PackedStringArray) -> void:
	var count := parts.size() - 1
	if count < 3:
		return
	var face := PackedInt32Array()
	face.resize(count * 3)
	for i in range(count):
		var bits := parts[i + 1].split("/", true)
		var vi := _index(bits[0], _positions.size())
		if vi < 0:
			return
		face[i * 3] = vi
		face[i * 3 + 1] = _index(bits[1], _uvs.size()) if bits.size() > 1 else -1
		face[i * 3 + 2] = _index(bits[2], _normals.size()) if bits.size() > 2 else -1
	_emit_face(_surface_for(_current_material), face, count)

## Fan-triangulates one face (corner triples of position/uv/normal index),
## reversed to Godot's clockwise front-face winding. A corner without a normal
## takes the flat face normal, computed from the original order so it points
## outward.
func _emit_face(surface: Surface, face: PackedInt32Array, corners: int) -> void:
	var flat := Vector3.ZERO
	var needs_flat := false
	for c in range(corners):
		if face[c * 3 + 2] < 0:
			needs_flat = true
			break
	if needs_flat:
		var a := _positions[face[0]]
		var b := _positions[face[3]]
		var d := _positions[face[6]]
		flat = (b - a).cross(d - a).normalized()
	for t in range(1, corners - 1):
		for c in [0, t + 1, t]:
			var o: int = c * 3
			surface.positions.append(_positions[face[o]])
			var ni := face[o + 2]
			surface.normals.append(_normals[ni] if ni >= 0 else flat)
			var ui := face[o + 1]
			if ui >= 0:
				var uv := _uvs[ui]
				surface.uvs.append(Vector2(uv.x, 1.0 - uv.y))
			else:
				surface.uvs.append(Vector2.ZERO)

func _index(token: String, count: int) -> int:
	if token == "":
		return -1
	return _index_int(int(token), count)

func _surface_for(material: String) -> Surface:
	if not _surfaces.has(material):
		_surfaces[material] = Surface.new()
	return _surfaces[material]

func _f(token: String) -> float:
	return float(token)

# -------------------------------------------------------------------------
# Materials
# -------------------------------------------------------------------------

func _load_mtl_line(relative: String) -> void:
	# A single mtllib line can name several files. A name containing spaces is
	# ambiguous, so try the whole line first and fall back to individual tokens.
	if _load_mtl(relative):
		return
	for token in relative.split(" ", false):
		_load_mtl(token)

func _load_mtl(relative: String) -> bool:
	var cleaned := relative.strip_edges().trim_prefix("\"").trim_suffix("\"")
	var mtl_path := _resolve(cleaned)
	if mtl_path == "":
		return false
	var file := FileAccess.open(mtl_path, FileAccess.READ)
	if file == null:
		return false
	var current := ""
	var pending := {}
	for raw_line in file.get_as_text().split("\n"):
		var line := raw_line.replace("\t", " ").strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		var parts := line.split(" ", false)
		if parts.is_empty():
			continue
		match parts[0]:
			"newmtl":
				if current != "":
					_materials[current] = pending
				current = line.substr(6).strip_edges()
				pending = {"albedo": Color(0.72, 0.72, 0.72), "roughness": 0.55, "alpha": 1.0}
			"Kd":
				if parts.size() >= 4:
					pending["albedo"] = Color(_f(parts[1]), _f(parts[2]), _f(parts[3]))
			"Ks":
				if parts.size() >= 4:
					var spec := (_f(parts[1]) + _f(parts[2]) + _f(parts[3])) / 3.0
					pending["specular"] = clampf(spec, 0.0, 1.0)
			"Ns":
				if parts.size() >= 2:
					# Blinn-Phong exponent -> perceptual roughness.
					var exponent := clampf(_f(parts[1]), 0.0, 1000.0)
					pending["roughness"] = clampf(1.0 - sqrt(exponent / 1000.0), 0.04, 1.0)
			"d":
				if parts.size() >= 2:
					pending["alpha"] = clampf(_f(parts[1]), 0.0, 1.0)
			"Tr":
				if parts.size() >= 2:
					pending["alpha"] = clampf(1.0 - _f(parts[1]), 0.0, 1.0)
			"map_Kd":
				var map_path := line.substr(6).strip_edges()
				pending["texture"] = _resolve_texture(map_path, mtl_path.get_base_dir())
	if current != "":
		_materials[current] = pending
	file.close()
	return true

func _resolve_texture(value: String, base_dir: String) -> String:
	var cleaned := value.strip_edges().trim_prefix("\"").trim_suffix("\"").replace("\\", "/")
	var direct := _resolve(cleaned, base_dir)
	if direct != "":
		return direct
	# Strip MTL map options such as `-s 1 1 1` and retry the remaining suffix,
	# so file names containing spaces still resolve.
	var tokens := cleaned.split(" ", false)
	for i in range(1, tokens.size()):
		var candidate := _resolve(" ".join(tokens.slice(i)), base_dir)
		if candidate != "":
			return candidate
	return ""

func _material_for(name: String) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	var data: Dictionary = _materials.get(name, {})
	material.albedo_color = data.get("albedo", Color(0.72, 0.72, 0.72))
	material.roughness = float(data.get("roughness", 0.55))
	material.metallic = 0.0
	material.metallic_specular = float(data.get("specular", 0.4))
	var alpha := float(data.get("alpha", 1.0))
	if alpha < 0.999:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.albedo_color.a = alpha
	var texture_path := str(data.get("texture", ""))
	if texture_path != "" and FileAccess.file_exists(texture_path):
		var image := Image.load_from_file(texture_path)
		if image != null and not image.is_empty():
			# The material samples with mipmaps; without them a distant
			# textured OBJ shimmers.
			if not image.has_mipmaps() and not image.is_compressed():
				image.generate_mipmaps()
			material.albedo_texture = ImageTexture.create_from_image(image)
			material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	return material

func _resolve(relative: String, base_dir: String = "") -> String:
	if relative == "":
		return ""
	var root := base_dir if base_dir != "" else _base_dir
	var cleaned := relative.replace("\\", "/").strip_edges()
	while cleaned.begins_with("./"):
		cleaned = cleaned.substr(2)
	if cleaned.is_absolute_path() and FileAccess.file_exists(cleaned):
		return cleaned
	var candidate := root.path_join(cleaned)
	candidate = candidate.simplify_path()
	if FileAccess.file_exists(candidate):
		return candidate
	candidate = root.path_join(cleaned.get_file()).simplify_path()
	if FileAccess.file_exists(candidate):
		return candidate
	return ""
