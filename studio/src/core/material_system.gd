extends RefCounted
## Project material library: records, resources, texture cache and assignments.
##
## Document owns one instance. The library is serialized with the document, so
## undo snapshots carry it too. Texture files are never versioned or deleted by
## undo; only the record paths are.

signal materials_changed

const SHADING_MODELS := ["pbr", "unlit", "toon", "rim"]
const PRESETS := ["matte", "satin", "metal", "chrome", "plastic", "glass", "water", "emissive", "toon", "unlit"]
const TEXTURE_KEYS := [
	"albedo_texture", "normal_texture", "orm_texture", "roughness_texture",
	"metallic_texture", "ao_texture", "emission_texture",
]
const PATH_ERROR := "Texture paths must stay inside the project."

var last_error := ""
var _document = null
var _materials: Array[Dictionary] = []
var _next_material_id := 1
var _resources: Dictionary = {}
var _shader_resources: Dictionary = {}
var _textures: Dictionary = {}
## Per texture path: the file's modified time and size when it was decoded,
## and the project it came from, so a reload of the same project (undo, redo)
## reuses the decoded image while a changed or foreign file is read again.
var _texture_stamps: Dictionary = {}
var _texture_dir := ""
var _missing_textures: Array[String] = []
var _missing_set: Dictionary = {}


func setup(document) -> void:
	_document = document


func reset() -> void:
	last_error = ""
	_materials.clear()
	_next_material_id = 1
	# Decoded textures stay: every rebuild (undo, redo) resets first, and
	# _load_texture re-reads any file that changed or belongs elsewhere.
	# Opening another project calls clear_texture_cache() itself.
	_clear_material_cache(false)


# -------------------------------------------------------------------------
# Serialization
# -------------------------------------------------------------------------

func to_data() -> Dictionary:
	var out: Array = []
	for record in _materials:
		out.append(record.duplicate(true))
	return {"materials": out}


func load_data(raw: Dictionary) -> void:
	_materials.clear()
	_next_material_id = 1
	# Undo and redo reload the whole library: rebuilding a material is cheap,
	# decoding its textures again is not (a large model's 4K maps took most
	# of an undo), so decoded textures survive and are checked on use.
	_clear_material_cache(false)
	if raw == null:
		return
	var records: Variant = raw.get("materials", [])
	if not (records is Array):
		return
	for raw_record in records:
		if not (raw_record is Dictionary):
			continue
		var record := _record_from_json(raw_record)
		if record.is_empty():
			continue
		_materials.append(record)
		_next_material_id = maxi(_next_material_id, _id_number(str(record.get("id", ""))) + 1)


func _record_from_json(raw: Dictionary) -> Dictionary:
	var record := _default_record(str(raw.get("id", "")), str(raw.get("name", "Material")))
	for key in record.keys():
		if key == "id":
			continue
		if raw.has(key):
			record[key] = _coerce_value(key, raw[key])
	record["id"] = str(raw.get("id", ""))
	record["name"] = str(raw.get("name", "Material"))
	if str(record["id"]) == "":
		record["id"] = _next_id()
	return record


func _id_number(id: String) -> int:
	if not id.begins_with("mat_"):
		return 0
	return int(id.substr(4))


func _next_id() -> String:
	var id := "mat_%d" % _next_material_id
	_next_material_id += 1
	return id


# -------------------------------------------------------------------------
# Records and CRUD
# -------------------------------------------------------------------------

func _default_record(id: String, p_name: String) -> Dictionary:
	return {
		"id": id,
		"name": p_name,
		"shading": "pbr",
		"albedo_color": "#B8BCC2",
		"albedo_texture": "",
		"normal_texture": "",
		"normal_scale": 1.0,
		"orm_texture": "",
		"roughness_texture": "",
		"roughness_texture_channel": 1,
		"metallic_texture": "",
		"metallic_texture_channel": 2,
		"ao_texture": "",
		"ao_texture_channel": 0,
		"emission_color": "#000000",
		"emission_energy": 0.0,
		"emission_texture": "",
		"roughness": 0.42,
		"metallic": 0.0,
		"metallic_specular": 0.5,
		"alpha": 1.0,
		"clearcoat": 0.0,
		"clearcoat_roughness": 0.15,
		"refraction_enabled": false,
		"refraction_scale": 0.05,
		"rim": 1.0,
		"rim_tint": 0.5,
		"uv1_scale": [1.0, 1.0],
		"uv1_offset": [0.0, 0.0],
		"texture_filter": 3,
		"texture_repeat": true,
		"node_graph": {},
		"custom_shader_code": "",
		"custom_shader_res": "",
		"custom_shader_params": {},
		"custom_shader_meta": [],
		"notes": [],
	}


func material_ids() -> PackedStringArray:
	var ids := PackedStringArray()
	for record in _materials:
		ids.append(str(record.get("id", "")))
	return ids


func get_material(id: String) -> Dictionary:
	var record := _find(id)
	return record.duplicate(true) if not record.is_empty() else {}


func _find(id: String) -> Dictionary:
	for record in _materials:
		if str(record.get("id", "")) == id:
			return record
	return {}


func has_material(id: String) -> bool:
	return not _find(id).is_empty()


func create_material(p_name := "Material", preset := "matte") -> String:
	last_error = ""
	var clean := p_name.strip_edges()
	if clean == "":
		clean = "Material"
	var id := _next_id()
	var record := _default_record(id, clean)
	_apply_preset(record, preset)
	_materials.append(record)
	materials_changed.emit()
	return id


func _apply_preset(record: Dictionary, preset: String) -> void:
	match preset:
		"satin":
			record["roughness"] = 0.4
			record["metallic_specular"] = 0.55
		"metal":
			record["roughness"] = 0.26
			record["metallic"] = 1.0
			record["metallic_specular"] = 0.6
			record["albedo_color"] = "#C8CCD2"
		"chrome":
			record["roughness"] = 0.06
			record["metallic"] = 1.0
			record["metallic_specular"] = 0.95
			record["clearcoat"] = 0.5
			record["clearcoat_roughness"] = 0.05
			record["albedo_color"] = "#E6E9ED"
		"plastic":
			record["roughness"] = 0.3
			record["metallic_specular"] = 0.72
			record["clearcoat"] = 0.25
			record["clearcoat_roughness"] = 0.15
		"glass":
			record["albedo_color"] = "#DCE8F2"
			record["alpha"] = 0.18
			record["roughness"] = 0.05
			record["metallic"] = 0.0
			record["metallic_specular"] = 0.9
			record["clearcoat"] = 0.9
			record["clearcoat_roughness"] = 0.04
			record["refraction_enabled"] = true
			record["refraction_scale"] = 0.08
		"water":
			record["albedo_color"] = "#6FA8C8"
			record["alpha"] = 0.35
			record["roughness"] = 0.08
			record["metallic"] = 0.05
			record["metallic_specular"] = 0.85
			record["clearcoat"] = 0.85
			record["clearcoat_roughness"] = 0.06
			record["refraction_enabled"] = true
			record["refraction_scale"] = 0.12
		"emissive":
			record["emission_color"] = "#FFFFFF"
			record["emission_energy"] = 2.0
		"toon":
			record["shading"] = "toon"
			record["roughness"] = 0.5
		"unlit":
			record["shading"] = "unlit"
		_:
			record["roughness"] = 0.72
			record["metallic_specular"] = 0.35


func duplicate_material(id: String) -> String:
	last_error = ""
	var source := _find(id)
	if source.is_empty():
		last_error = "Choose a material first."
		return ""
	var copy: Dictionary = source.duplicate(true)
	copy["id"] = _next_id()
	copy["name"] = str(source.get("name", "Material")) + " Copy"
	_materials.append(copy)
	materials_changed.emit()
	return str(copy["id"])


func delete_material(id: String) -> bool:
	last_error = ""
	var record := _find(id)
	if record.is_empty():
		last_error = "Choose a material first."
		return false
	_materials.erase(record)
	_resources.erase(id)
	_shader_resources.erase(id)
	if _document != null and _document.has_method("get_object"):
		for obj in _document.objects:
			var changed := false
			if str(obj.get("material_id", "")) == id:
				obj["material_id"] = ""
				changed = true
			for map_key in ["part_materials", "part_surface_materials"]:
				var assignments: Dictionary = obj.get(map_key, {})
				if not (assignments is Dictionary):
					continue
				for path in assignments.keys():
					if str(assignments[path]) == id:
						assignments.erase(path)
						changed = true
			if changed:
				apply_object(str(obj.get("id", "")))
	materials_changed.emit()
	return true


func update_material(id: String, patch: Dictionary) -> bool:
	last_error = ""
	var record := _find(id)
	if record.is_empty():
		last_error = "Choose a material first."
		return false
	if not (patch is Dictionary):
		last_error = "The material change is invalid."
		return false
	# Validate the whole patch before writing anything.
	for key in patch.keys():
		if key == "shading" and not SHADING_MODELS.has(str(patch[key])):
			last_error = "Choose PBR, Unlit, Toon or Rim."
			return false
		if key in TEXTURE_KEYS or key == "custom_shader_res":
			var path := str(patch[key])
			if path != "" and not _valid_texture_path(path):
				last_error = PATH_ERROR
				return false
	for key in patch.keys():
		if key == "id":
			continue
		if key == "notes":
			var notes: Variant = patch[key]
			record["notes"] = (notes as Array).duplicate() if notes is Array else []
			continue
		if key == "node_graph":
			if patch[key] is Dictionary:
				record["node_graph"] = (patch[key] as Dictionary).duplicate(true)
				_sync_record_fields_from_graph(record)
			continue
		if key == "custom_shader_params":
			if patch[key] is Dictionary:
				record["custom_shader_params"] = (patch[key] as Dictionary).duplicate(true)
			continue
		if key == "custom_shader_meta":
			if patch[key] is Array:
				record["custom_shader_meta"] = (patch[key] as Array).duplicate(true)
			continue
		if record.has(key):
			record[key] = _coerce_value(key, patch[key])
	if not patch.has("node_graph"):
		_sync_graph_from_record_fields(record)
	_resources.erase(id)
	_shader_resources.erase(id)
	if _document != null:
		apply_all()
	materials_changed.emit()
	return true


func _valid_texture_path(path: String) -> bool:
	if path.is_absolute_path():
		return false
	if path.begins_with("/") or path.begins_with("\\"):
		return false
	if path.contains("\\"):
		return false
	if path.contains("://"):
		return false
	for part in path.split("/", false):
		if part == "..":
			return false
	return true


func _coerce_value(key: String, value: Variant) -> Variant:	match key:
		"name":
			return str(value)
		"shading":
			return str(value) if SHADING_MODELS.has(str(value)) else "pbr"
		"albedo_color", "emission_color":
			return str(value)
		"roughness", "metallic", "metallic_specular", "alpha", "clearcoat", "clearcoat_roughness", "rim", "rim_tint":
			return clampf(float(value), 0.0, 1.0)
		"refraction_enabled":
			return bool(value)
		"refraction_scale":
			return clampf(float(value), -1.0, 1.0)
		"normal_scale":
			return maxf(0.0, float(value))
		"emission_energy":
			return clampf(float(value), 0.0, 10.0)
		"roughness_texture_channel", "metallic_texture_channel", "ao_texture_channel":
			return clampi(int(value), 0, 2)
		"texture_filter":
			return clampi(int(value), 0, 5)
		"texture_repeat":
			return bool(value)
		"uv1_scale", "uv1_offset":
			if value is Array and (value as Array).size() >= 2:
				return [float(value[0]), float(value[1])]
			if value is Vector2:
				return [value.x, value.y]
			return [1.0, 1.0] if key == "uv1_scale" else [0.0, 0.0]
		"node_graph":
			return (value as Dictionary).duplicate(true) if value is Dictionary else {}
		"custom_shader_code", "custom_shader_res":
			return str(value)
		"custom_shader_params":
			return (value as Dictionary).duplicate(true) if value is Dictionary else {}
		"custom_shader_meta":
			return (value as Array).duplicate(true) if value is Array else []
		_:
			return value


# -------------------------------------------------------------------------
# Construction and texture cache
# -------------------------------------------------------------------------

func missing_textures() -> Array[String]:
	var out: Array[String] = []
	out.assign(_missing_textures)
	return out


func clear_texture_cache() -> void:
	_clear_material_cache(true)


func _clear_material_cache(textures: bool) -> void:
	if textures:
		_textures.clear()
		_texture_stamps.clear()
	_resources.clear()
	_shader_resources.clear()
	_missing_textures.clear()
	_missing_set.clear()


func cached_texture_count() -> int:
	return _textures.size()


func _texture_stamp(absolute: String) -> Array:
	return [int(FileAccess.get_modified_time(absolute)), int(FileAccess.get_size(absolute))]


func viewport_material_for(material_id: String) -> Material:
	if _shader_resources.has(material_id) and is_instance_valid(_shader_resources[material_id]):
		return _shader_resources[material_id]
	var record := _find(material_id)
	if record.is_empty():
		return null
	var custom_smat := _build_custom_shader_material(record)
	if custom_smat != null:
		_shader_resources[material_id] = custom_smat
		return custom_smat
	var compiled := _maybe_compile_node_shader(record)
	if compiled != null:
		_shader_resources[material_id] = compiled
		return compiled
	return resource_for(material_id)


func compiled_shader_code_for(material_id: String) -> String:
	var record := _find(material_id)
	if record.is_empty():
		return ""
	var custom_code := str(record.get("custom_shader_code", ""))
	if custom_code.strip_edges() != "":
		return custom_code
	var compiled := _maybe_compile_node_shader(record)
	if compiled != null and compiled.shader != null:
		return compiled.shader.code
	# Synthesize clean Godot 4 spatial .gdshader from PBR record.
	var c := Color.from_string(str(record.get("albedo_color", "#B8BCC2")), Color(0.72, 0.74, 0.76))
	var em := Color.from_string(str(record.get("emission_color", "#000000")), Color.BLACK)
	return """shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform vec4 albedo_color : source_color = vec4(%.4f, %.4f, %.4f, %.4f);
uniform float metallic : hint_range(0.0, 1.0) = %.4f;
uniform float roughness : hint_range(0.0, 1.0) = %.4f;
uniform float specular : hint_range(0.0, 1.0) = %.4f;
uniform float clearcoat : hint_range(0.0, 1.0) = %.4f;
uniform vec3 emission_color : source_color = vec3(%.4f, %.4f, %.4f);
uniform float emission_energy : hint_range(0.0, 10.0) = %.4f;

void fragment() {
	ALBEDO = albedo_color.rgb;
	METALLIC = metallic;
	ROUGHNESS = roughness;
	SPECULAR = specular;
	CLEARCOAT = clearcoat;
	EMISSION = emission_color * emission_energy;
	ALPHA = albedo_color.a;
}
""" % [
		c.r, c.g, c.b, float(record.get("alpha", 1.0)),
		float(record.get("metallic", 0.0)),
		float(record.get("roughness", 0.42)),
		float(record.get("metallic_specular", 0.5)),
		float(record.get("clearcoat", 0.0)),
		em.r, em.g, em.b,
		float(record.get("emission_energy", 0.0)),
	]


func resource_for(material_id: String) -> BaseMaterial3D:
	if _resources.has(material_id) and is_instance_valid(_resources[material_id]):
		return _resources[material_id]
	var record := _find(material_id)
	if record.is_empty():
		return null
	var resource := build_material(record)
	_resources[material_id] = resource
	return resource


func build_material(record: Dictionary) -> BaseMaterial3D:
	var orm_path := str(record.get("orm_texture", ""))
	var material: BaseMaterial3D
	if orm_path != "":
		material = ORMMaterial3D.new()
	else:
		material = StandardMaterial3D.new()
	material.resource_name = str(record.get("name", "Material"))

	match str(record.get("shading", "pbr")):
		"unlit":
			material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		"toon":
			material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			material.diffuse_mode = BaseMaterial3D.DIFFUSE_TOON
			material.specular_mode = BaseMaterial3D.SPECULAR_TOON
		"rim":
			material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
			material.rim_enabled = true
			material.rim = clampf(float(record.get("rim", 1.0)), 0.0, 1.0)
			material.rim_tint = clampf(float(record.get("rim_tint", 0.5)), 0.0, 1.0)
		_:
			material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL

	var base_color := Color.from_string(str(record.get("albedo_color", "#B8BCC2")), Color(0.72, 0.74, 0.76))
	var alpha := clampf(float(record.get("alpha", 1.0)), 0.0, 1.0)
	base_color.a = alpha
	material.albedo_color = base_color
	var albedo := _load_texture(str(record.get("albedo_texture", "")))
	if albedo != null:
		material.albedo_texture = albedo

	var normal := _load_texture(str(record.get("normal_texture", "")), true)
	material.normal_enabled = normal != null
	if normal != null:
		material.normal_texture = normal
		material.normal_scale = maxf(0.0, float(record.get("normal_scale", 1.0)))
	else:
		material.normal_texture = null

	if orm_path != "":
		var packed := _load_texture(orm_path)
		if packed != null and material is ORMMaterial3D:
			(material as ORMMaterial3D).orm_texture = packed
	else:
		var roughness_texture := _load_texture(str(record.get("roughness_texture", "")))
		material.roughness_texture = roughness_texture
		material.roughness_texture_channel = clampi(int(record.get("roughness_texture_channel", 1)), 0, 2)
		var metallic_texture := _load_texture(str(record.get("metallic_texture", "")))
		material.metallic_texture = metallic_texture
		material.metallic_texture_channel = clampi(int(record.get("metallic_texture_channel", 2)), 0, 2)
		var ao := _load_texture(str(record.get("ao_texture", "")))
		material.ao_enabled = ao != null
		if ao != null:
			material.ao_texture = ao
			material.ao_texture_channel = clampi(int(record.get("ao_texture_channel", 0)), 0, 2)
		else:
			material.ao_texture = null

	var emission_energy := clampf(float(record.get("emission_energy", 0.0)), 0.0, 10.0)
	material.emission_enabled = emission_energy > 0.0
	material.emission = Color.from_string(str(record.get("emission_color", "#000000")), Color.BLACK)
	material.emission_energy_multiplier = emission_energy
	var emission_texture := _load_texture(str(record.get("emission_texture", "")))
	material.emission_texture = emission_texture

	material.roughness = clampf(float(record.get("roughness", 0.42)), 0.0, 1.0)
	material.metallic = clampf(float(record.get("metallic", 0.0)), 0.0, 1.0)
	material.metallic_specular = clampf(float(record.get("metallic_specular", 0.5)), 0.0, 1.0)
	var clearcoat := clampf(float(record.get("clearcoat", 0.0)), 0.0, 1.0)
	material.clearcoat_enabled = clearcoat > 0.001
	material.clearcoat = clearcoat
	material.clearcoat_roughness = clampf(float(record.get("clearcoat_roughness", 0.15)), 0.0, 1.0)
	var refraction_on := bool(record.get("refraction_enabled", false))
	material.refraction_enabled = refraction_on
	material.refraction_scale = clampf(float(record.get("refraction_scale", 0.05)), -1.0, 1.0)
	if refraction_on and normal != null:
		material.refraction_texture = normal
	if refraction_on or alpha < 0.999:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA

	var scale_pair: Array = record.get("uv1_scale", [1.0, 1.0])
	var offset_pair: Array = record.get("uv1_offset", [0.0, 0.0])
	material.uv1_scale = Vector3(float(scale_pair[0]), float(scale_pair[1]), 1.0)
	material.uv1_offset = Vector3(float(offset_pair[0]), float(offset_pair[1]), 0.0)
	material.texture_filter = clampi(int(record.get("texture_filter", 3)), 0, 5)
	material.texture_repeat = bool(record.get("texture_repeat", true))
	return material


func _load_texture(rel_path: String, normal_map: bool = false) -> Texture2D:
	if rel_path == "":
		return null
	if _document == null or str(_document.project_dir) == "":
		_track_missing(rel_path)
		return null
	if _texture_dir != str(_document.project_dir):
		_texture_dir = str(_document.project_dir)
		_textures.clear()
		_texture_stamps.clear()
	var absolute := str(_document.project_dir).path_join(rel_path)
	if _textures.has(rel_path) and is_instance_valid(_textures[rel_path]):
		if _texture_stamps.get(rel_path, []) == _texture_stamp(absolute):
			return _textures[rel_path]
		_textures.erase(rel_path)
		_texture_stamps.erase(rel_path)
	var bytes := FileAccess.get_file_as_bytes(absolute)
	if bytes.is_empty():
		_track_missing(rel_path)
		return null
	var image := Image.new()
	var error := ERR_FILE_UNRECOGNIZED
	match rel_path.get_extension().to_lower():
		"png":
			error = image.load_png_from_buffer(bytes)
		"jpg", "jpeg":
			error = image.load_jpg_from_buffer(bytes)
		"webp":
			error = image.load_webp_from_buffer(bytes)
		"tga":
			error = image.load_tga_from_buffer(bytes)
		"bmp":
			error = image.load_bmp_from_buffer(bytes)
		"svg":
			error = image.load_svg_from_buffer(bytes)
		_:
			error = image.load(absolute)
	if error != OK or image.is_empty():
		_track_missing(rel_path)
		return null
	if normal_map:
		image.generate_mipmaps()
	var texture := ImageTexture.create_from_image(image)
	_textures[rel_path] = texture
	_texture_stamps[rel_path] = _texture_stamp(absolute)
	return texture


func _track_missing(rel_path: String) -> void:
	if _missing_set.has(rel_path):
		return
	_missing_set[rel_path] = true
	_missing_textures.append(rel_path)


# -------------------------------------------------------------------------
# Imported material adoption
# -------------------------------------------------------------------------

const MAX_ADOPTED_MATERIALS := 32
const MAX_ADOPTED_TEXTURES := 64

var _adopt_texture_count := 0
var _adopt_texture_capped := false


func adopt_import(object_id: String, generated: Node, model_name: String) -> Dictionary:
	last_error = ""
	if _document == null or generated == null:
		last_error = "Choose a model first."
		return {"ok": false, "error": "Choose a model first."}
	var obj: Dictionary = _document.get_object(object_id)
	if obj.is_empty():
		last_error = "Choose an object first."
		return {"ok": false, "error": "Choose an object first."}

	var groups: Array = []
	var index_by_instance: Dictionary = {}
	var meshes: Array[Node] = []
	var stack: Array[Node] = [generated]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
			meshes.append(node)
	for node in meshes:
		var mesh_instance := node as MeshInstance3D
		var part_path := str(generated.get_path_to(mesh_instance))
		for surface in range(mesh_instance.mesh.get_surface_count()):
			var material := _surface_material(mesh_instance, surface)
			if material == null:
				continue
			var key := material.get_instance_id()
			if not index_by_instance.has(key):
				index_by_instance[key] = groups.size()
				groups.append({"material": material, "surfaces": []})
			var entry: Dictionary = groups[int(index_by_instance[key])]
			(entry["surfaces"] as Array).append({
				"part": part_path,
				"surface": surface,
			})

	var total := groups.size()
	if total == 0:
		return {"ok": true, "adopted": 0, "capped": false, "notice": "", "materials": 0, "textures": 0}

	_adopt_texture_count = 0
	_adopt_texture_capped = false
	var adopt_count := mini(total, MAX_ADOPTED_MATERIALS)
	var model_slug := _model_slug(model_name)
	var surface_map: Dictionary = obj.get("part_surface_materials", {})
	var adopted := 0
	for index in range(adopt_count):
		var group: Dictionary = groups[index]
		var source: BaseMaterial3D = group["material"]
		var display_name := source.resource_name.strip_edges()
		if display_name == "":
			display_name = "Material %d" % (index + 1)
		var material_id := create_material("%s · %s" % [model_name, display_name], "matte")
		var notes: Array = []
		var patch := _adoption_patch(source, model_slug, index + 1, notes)
		if not notes.is_empty():
			patch["notes"] = notes
		update_material(material_id, patch)
		adopted += 1
		for surface_entry in group["surfaces"]:
			var key := "%s#%d" % [str(surface_entry["part"]), int(surface_entry["surface"])]
			surface_map[key] = material_id
	obj["part_surface_materials"] = surface_map
	apply_object(object_id)

	var capped := total > MAX_ADOPTED_MATERIALS or _adopt_texture_capped
	var notice := ""
	if total > MAX_ADOPTED_MATERIALS:
		notice = "Adopted %d of %d materials; the rest keep their embedded materials." % [
			MAX_ADOPTED_MATERIALS, total,
		]
	return {
		"ok": true,
		"adopted": adopted,
		"capped": capped,
		"notice": notice,
		"materials": adopted,
		"textures": _adopt_texture_count,
	}


func _surface_material(mesh_instance: MeshInstance3D, surface: int) -> BaseMaterial3D:
	var material := mesh_instance.get_surface_override_material(surface)
	if not (material is BaseMaterial3D):
		material = mesh_instance.get_active_material(surface)
	if not (material is BaseMaterial3D):
		material = mesh_instance.mesh.surface_get_material(surface)
	if material is BaseMaterial3D:
		return material as BaseMaterial3D
	return null


func _adoption_patch(source: BaseMaterial3D, model_slug: String, number: int, notes: Array) -> Dictionary:
	var shading := "pbr"
	if source.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
		shading = "unlit"
	elif source.diffuse_mode == BaseMaterial3D.DIFFUSE_TOON or source.specular_mode == BaseMaterial3D.SPECULAR_TOON:
		shading = "toon"
	elif source.rim_enabled:
		shading = "rim"
	var patch := {
		"shading": shading,
		"albedo_color": "#" + source.albedo_color.to_html(false),
		"roughness": clampf(source.roughness, 0.0, 1.0),
		"metallic": clampf(source.metallic, 0.0, 1.0),
		"metallic_specular": clampf(source.metallic_specular, 0.0, 1.0),
		"alpha": clampf(source.albedo_color.a, 0.0, 1.0),
		"clearcoat": clampf(source.clearcoat, 0.0, 1.0) if source.clearcoat_enabled else 0.0,
		"clearcoat_roughness": clampf(source.clearcoat_roughness, 0.0, 1.0),
		"refraction_enabled": source.refraction_enabled,
		"refraction_scale": clampf(source.refraction_scale, -1.0, 1.0),
		"normal_scale": maxf(0.0, source.normal_scale),
		"uv1_scale": [source.uv1_scale.x, source.uv1_scale.y],
		"uv1_offset": [source.uv1_offset.x, source.uv1_offset.y],
		"texture_filter": int(source.texture_filter),
		"texture_repeat": source.texture_repeat,
		"emission_color": "#" + source.emission.to_html(false),
		"emission_energy": clampf(source.emission_energy_multiplier, 0.0, 10.0) if source.emission_enabled else 0.0,
		"rim": clampf(source.rim, 0.0, 1.0),
		"rim_tint": clampf(source.rim_tint, 0.0, 1.0),
	}
	var albedo := _adopt_texture(source.albedo_texture, model_slug, number, "albedo", notes)
	if albedo != "":
		patch["albedo_texture"] = albedo
	var normal := _adopt_texture(source.normal_texture, model_slug, number, "normal", notes)
	if normal != "":
		patch["normal_texture"] = normal
	var emission := _adopt_texture(source.emission_texture, model_slug, number, "emission", notes)
	if emission != "":
		patch["emission_texture"] = emission
	if source is ORMMaterial3D:
		var packed := _adopt_texture((source as ORMMaterial3D).orm_texture, model_slug, number, "orm", notes)
		if packed != "":
			patch["orm_texture"] = packed
	else:
		var roughness := _adopt_texture(source.roughness_texture, model_slug, number, "roughness", notes)
		if roughness != "":
			patch["roughness_texture"] = roughness
			patch["roughness_texture_channel"] = int(source.roughness_texture_channel)
		var metallic := _adopt_texture(source.metallic_texture, model_slug, number, "metallic", notes)
		if metallic != "":
			patch["metallic_texture"] = metallic
			patch["metallic_texture_channel"] = int(source.metallic_texture_channel)
		var ao := _adopt_texture(source.ao_texture, model_slug, number, "ao", notes)
		if ao != "":
			patch["ao_texture"] = ao
			patch["ao_texture_channel"] = int(source.ao_texture_channel)
	return patch


func _adopt_texture(texture: Texture2D, model_slug: String, number: int, slot: String, notes: Array) -> String:
	if texture == null:
		return ""
	if _adopt_texture_count >= MAX_ADOPTED_TEXTURES:
		_adopt_texture_capped = true
		return ""
	var image := texture.get_image()
	if image == null or image.is_empty():
		notes.append("%s texture could not be extracted from the model." % slot.capitalize())
		return ""
	if _document == null or str(_document.project_dir) == "":
		notes.append("%s texture needs a saved project folder." % slot.capitalize())
		return ""
	var folder := str(_document.project_dir).path_join("textures/imported")
	DirAccess.make_dir_recursive_absolute(folder)
	var rel_path := "textures/imported/%s-%d-%s.png" % [model_slug, number, slot]
	var absolute := str(_document.project_dir).path_join(rel_path)
	if image.save_png(absolute) != OK:
		notes.append("%s texture could not be written." % slot.capitalize())
		return ""
	_adopt_texture_count += 1
	return rel_path


func _model_slug(value: String) -> String:
	var out := ""
	for index in range(value.length()):
		var ch := value.substr(index, 1).to_lower()
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9"):
			out += ch
		elif ch == "-" or ch == "_" or ch == " " or ch == ".":
			out += "-"
	while out.begins_with("-"):
		out = out.substr(1)
	while out.ends_with("-"):
		out = out.substr(0, out.length() - 1)
	return out if out != "" else "model"


# -------------------------------------------------------------------------
# Assignment and rendering
# -------------------------------------------------------------------------

func can_assign_part(object_id: String, part_path: String) -> bool:
	last_error = ""
	if _document == null:
		return false
	var root: Node3D = _document.nodes.get(object_id)
	if root == null:
		return false
	if part_path == "":
		return true
	var node := root.get_node_or_null(NodePath(part_path))
	return node is MeshInstance3D and (node as MeshInstance3D).mesh != null


func assign_material(object_id: String, material_id: String, part_path := "", surface := -1) -> bool:
	last_error = ""
	if _document == null:
		return false
	if not has_material(material_id):
		last_error = "Choose a material first."
		return false
	var target := _validated_target(object_id, part_path, surface)
	if target.is_empty():
		return false
	var obj: Dictionary = target["obj"]
	if surface < 0:
		if part_path == "":
			obj["material_id"] = material_id
		else:
			var part_map: Dictionary = obj.get("part_materials", {})
			part_map[part_path] = material_id
			obj["part_materials"] = part_map
	else:
		var key := "%s#%d" % [part_path, surface]
		var surface_map: Dictionary = obj.get("part_surface_materials", {})
		surface_map[key] = material_id
		obj["part_surface_materials"] = surface_map
	apply_object(object_id)
	return true


func clear_material(object_id: String, part_path := "", surface := -1) -> bool:
	last_error = ""
	if _document == null:
		return false
	var target := _validated_target(object_id, part_path, surface)
	if target.is_empty():
		return false
	var obj: Dictionary = target["obj"]
	if surface < 0:
		if part_path == "":
			obj["material_id"] = ""
		else:
			var part_map: Dictionary = obj.get("part_materials", {})
			part_map.erase(part_path)
			obj["part_materials"] = part_map
	else:
		var key := "%s#%d" % [part_path, surface]
		var surface_map: Dictionary = obj.get("part_surface_materials", {})
		surface_map.erase(key)
		obj["part_surface_materials"] = surface_map
	apply_object(object_id)
	return true


func resolve_assignment(object_id: String, part_path := "", surface := -1) -> String:
	if _document == null:
		return ""
	var obj: Dictionary = _document.get_object(object_id)
	if obj.is_empty():
		return ""
	if surface >= 0:
		var surface_map: Dictionary = obj.get("part_surface_materials", {})
		var surface_id := str(surface_map.get("%s#%d" % [part_path, surface], ""))
		if surface_id != "" and has_material(surface_id):
			return surface_id
	if part_path != "":
		var part_map: Dictionary = obj.get("part_materials", {})
		var part_id := str(part_map.get(part_path, ""))
		if part_id != "" and has_material(part_id):
			return part_id
		var object_surface: Dictionary = obj.get("part_surface_materials", {})
		var object_surface_id := str(object_surface.get("#%d" % surface, "")) if surface >= 0 else ""
		if object_surface_id != "" and has_material(object_surface_id):
			return object_surface_id
	var object_id_value := str(obj.get("material_id", ""))
	if object_id_value != "" and has_material(object_id_value):
		return object_id_value
	return ""


func _validated_target(object_id: String, part_path: String, surface: int) -> Dictionary:
	if _document == null:
		last_error = "Choose an object first."
		return {}
	var obj: Dictionary = _document.get_object(object_id)
	var root: Node3D = _document.nodes.get(object_id)
	if obj.is_empty() or root == null:
		last_error = "Choose an object first."
		return {}
	var mesh: Mesh = null
	if part_path != "":
		var node := root.get_node_or_null(NodePath(part_path))
		if node == null or not (node is MeshInstance3D) or (node as MeshInstance3D).mesh == null:
			last_error = "This part has no mesh to shade."
			return {}
		mesh = (node as MeshInstance3D).mesh
	elif surface >= 0:
		var first := _first_mesh(root)
		if first != null:
			mesh = first.mesh
	if surface >= 0:
		if mesh == null or surface >= mesh.get_surface_count():
			last_error = "Surface %d is out of range." % surface
			return {}
	return {"obj": obj}


func _first_mesh(root: Node) -> MeshInstance3D:
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
			return node as MeshInstance3D
	return null


func apply_object(object_id: String) -> void:
	if _document == null:
		return
	var obj: Dictionary = _document.get_object(object_id)
	if obj.is_empty():
		return
	var root: Node3D = _document.nodes.get(object_id)
	if root == null:
		return
	var kind := str(obj.get("kind", "mesh"))
	var meshes: Array[MeshInstance3D] = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
			meshes.append(node as MeshInstance3D)
	for mesh_instance in meshes:
		var part_path := str(root.get_path_to(mesh_instance))
		var surface_count := mesh_instance.mesh.get_surface_count()
		var assigned: Array = []
		var is_plane := kind == "mesh" and str(obj.get("primitive", "")) == "plane"
		for surface in range(surface_count):
			var material_id := resolve_assignment(object_id, part_path, surface)
			if material_id != "":
				var mat: Material = viewport_material_for(material_id)
				if is_plane:
					mat = _double_sided_variant(mat)
				mesh_instance.set_surface_override_material(surface, mat)
				assigned.append(surface)
			else:
				mesh_instance.set_surface_override_material(surface, null)
		if (kind == "mesh" or kind == "text3d") and part_path == "Mesh":
			if assigned.is_empty():
				if mesh_instance.material_override == null:
					mesh_instance.material_override = _legacy_material(obj)
			else:
				mesh_instance.material_override = null
				# A partially assigned primitive keeps its legacy look on the
				# surfaces that have no library material.
				if assigned.size() < surface_count:
					var legacy := _legacy_material(obj)
					for surface in range(surface_count):
						if not assigned.has(surface):
							mesh_instance.set_surface_override_material(surface, legacy)


func _double_sided_variant(mat: Material) -> Material:
	if mat is StandardMaterial3D:
		var std := (mat as StandardMaterial3D).duplicate() as StandardMaterial3D
		std.cull_mode = BaseMaterial3D.CULL_DISABLED
		return std
	if mat is ShaderMaterial:
		var sm := (mat as ShaderMaterial).duplicate() as ShaderMaterial
		if sm.shader != null:
			var sh := Shader.new()
			sh.code = sm.shader.code.replace("cull_back", "cull_disabled")
			sm.shader = sh
		return sm
	return mat


func _legacy_material(obj: Dictionary) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = Color.from_string(str(obj.get("color", "#AAB2BF")), Color(0.66, 0.66, 0.66))
	material.roughness = clampf(float(obj.get("roughness", 0.48)), 0.0, 1.0)
	material.metallic = clampf(float(obj.get("metallic", 0.0)), 0.0, 1.0)
	material.metallic_specular = 0.5
	material.rim_enabled = false
	if str(obj.get("primitive", "")) == "plane":
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return material


func apply_all() -> void:
	if _document == null:
		return
	for obj in _document.objects:
		apply_object(str(obj.get("id", "")))


# -------------------------------------------------------------------------
# Shader node graph (Blender-style procedural + PBR node compiler)
# -------------------------------------------------------------------------

const GRAPH_PROCEDURAL_TYPES := [
	"noise_texture", "checker_texture", "voronoi_texture",
	"fresnel", "color_ramp", "mix_color", "math", "value", "rgb",
]


func default_node_graph(record: Dictionary) -> Dictionary:
	var nodes: Array = []
	var links: Array = []
	var uv_scale: Array = record.get("uv1_scale", [1.0, 1.0])
	var uv_offset: Array = record.get("uv1_offset", [0.0, 0.0])
	nodes.append({
		"id": "uv_1",
		"type": "uv_mapping",
		"title": "Texture Coordinate",
		"pos": [20.0, 70.0],
		"params": {
			"scale_x": float(uv_scale[0]) if uv_scale.size() >= 1 else 1.0,
			"scale_y": float(uv_scale[1]) if uv_scale.size() >= 2 else 1.0,
			"offset_x": float(uv_offset[0]) if uv_offset.size() >= 1 else 0.0,
			"offset_y": float(uv_offset[1]) if uv_offset.size() >= 2 else 0.0,
			"space": "uv",
		},
	})
	var albedo_tex := str(record.get("albedo_texture", ""))
	if albedo_tex != "":
		nodes.append({
			"id": "tex_albedo",
			"type": "image_texture",
			"title": "Image Texture",
			"pos": [240.0, 30.0],
			"params": {"slot": "albedo_texture", "path": albedo_tex},
		})
		links.append({"from": "uv_1", "from_port": "Vector", "to": "tex_albedo", "to_port": "Vector"})
		links.append({"from": "tex_albedo", "from_port": "Color", "to": "bsdf_1", "to_port": "Base Color"})

	nodes.append({
		"id": "bsdf_1",
		"type": "principled_bsdf",
		"title": "Principled BSDF",
		"pos": [480.0, 30.0],
		"params": {
			"albedo_color": str(record.get("albedo_color", "#B8BCC2")),
			"metallic": float(record.get("metallic", 0.0)),
			"roughness": float(record.get("roughness", 0.42)),
			"metallic_specular": float(record.get("metallic_specular", 0.5)),
			"alpha": float(record.get("alpha", 1.0)),
			"clearcoat": float(record.get("clearcoat", 0.0)),
			"clearcoat_roughness": float(record.get("clearcoat_roughness", 0.15)),
			"refraction_enabled": bool(record.get("refraction_enabled", false)),
			"refraction_scale": float(record.get("refraction_scale", 0.05)),
			"emission_color": str(record.get("emission_color", "#000000")),
			"emission_energy": float(record.get("emission_energy", 0.0)),
			"shading": str(record.get("shading", "pbr")),
		},
	})
	nodes.append({
		"id": "out_1",
		"type": "material_output",
		"title": "Material Output",
		"pos": [770.0, 110.0],
		"params": {},
	})
	links.append({"from": "bsdf_1", "from_port": "BSDF", "to": "out_1", "to_port": "Surface"})
	return {"nodes": nodes, "links": links}


func ensure_node_graph(record: Dictionary) -> Dictionary:
	var raw: Variant = record.get("node_graph", {})
	if raw is Dictionary:
		var g := raw as Dictionary
		var nodes: Variant = g.get("nodes", [])
		if nodes is Array and not (nodes as Array).is_empty():
			return g.duplicate(true)
	return default_node_graph(record)


func _sync_graph_from_record_fields(record: Dictionary) -> void:
	var raw: Variant = record.get("node_graph", {})
	if not (raw is Dictionary) or (raw as Dictionary).is_empty():
		return
	var graph := raw as Dictionary
	var nodes: Variant = graph.get("nodes", [])
	if not (nodes is Array):
		return
	for node_var in nodes:
		if not (node_var is Dictionary):
			continue
		var n := node_var as Dictionary
		var t := str(n.get("type", ""))
		var p: Dictionary = n.get("params", {})
		if t == "principled_bsdf":
			for k in [
				"albedo_color", "metallic", "roughness", "metallic_specular",
				"alpha", "clearcoat", "clearcoat_roughness", "refraction_enabled",
				"refraction_scale", "emission_color", "emission_energy", "shading",
			]:
				p[k] = record.get(k, p.get(k))
			n["params"] = p
		elif t == "uv_mapping":
			var sc: Array = record.get("uv1_scale", [1.0, 1.0])
			var off: Array = record.get("uv1_offset", [0.0, 0.0])
			p["scale_x"] = float(sc[0]) if sc.size() >= 1 else 1.0
			p["scale_y"] = float(sc[1]) if sc.size() >= 2 else 1.0
			p["offset_x"] = float(off[0]) if off.size() >= 1 else 0.0
			p["offset_y"] = float(off[1]) if off.size() >= 2 else 0.0
			n["params"] = p


func _sync_record_fields_from_graph(record: Dictionary) -> void:
	var raw: Variant = record.get("node_graph", {})
	if not (raw is Dictionary):
		return
	var nodes: Variant = (raw as Dictionary).get("nodes", [])
	if not (nodes is Array):
		return
	for node_var in nodes:
		if not (node_var is Dictionary):
			continue
		var n := node_var as Dictionary
		var t := str(n.get("type", ""))
		var p: Dictionary = n.get("params", {})
		if t == "principled_bsdf":
			for k in [
				"albedo_color", "metallic", "roughness", "metallic_specular",
				"alpha", "clearcoat", "clearcoat_roughness", "refraction_enabled",
				"refraction_scale", "emission_color", "emission_energy", "shading",
			]:
				if p.has(k) and record.has(k):
					record[k] = _coerce_value(k, p[k])
		elif t == "uv_mapping":
			record["uv1_scale"] = [float(p.get("scale_x", 1.0)), float(p.get("scale_y", 1.0))]
			record["uv1_offset"] = [float(p.get("offset_x", 0.0)), float(p.get("offset_y", 0.0))]
		elif t == "image_texture":
			var slot := str(p.get("slot", ""))
			var path := str(p.get("path", ""))
			if slot in TEXTURE_KEYS and (path == "" or _valid_texture_path(path)):
				record[slot] = path


func _graph_needs_shader(graph: Dictionary) -> bool:
	var nodes: Variant = graph.get("nodes", [])
	var links: Variant = graph.get("links", [])
	if not (nodes is Array) or not (links is Array):
		return false
	var by_id: Dictionary = {}
	for n in nodes:
		if n is Dictionary:
			by_id[str((n as Dictionary).get("id", ""))] = n
	var active_inputs: Array = []
	for l in links:
		if l is Dictionary:
			var from_id := str((l as Dictionary).get("from", ""))
			var from_node: Dictionary = by_id.get(from_id, {})
			if str(from_node.get("type", "")) in GRAPH_PROCEDURAL_TYPES:
				return true
			if str((l as Dictionary).get("to_port", "")) != "Surface" and str((l as Dictionary).get("to_port", "")) != "Vector":
				active_inputs.append(l)
	for l in active_inputs:
		var from_node: Dictionary = by_id.get(str((l as Dictionary).get("from", "")), {})
		var from_type := str(from_node.get("type", ""))
		if from_type == "normal_map":
			return true
		if from_type == "image_texture":
			var to_port := str((l as Dictionary).get("to_port", ""))
			if to_port in ["Specular", "Clearcoat", "Alpha", "Emission Strength"]:
				return true
	return false


func _maybe_compile_node_shader(record: Dictionary) -> ShaderMaterial:
	var raw: Variant = record.get("node_graph", {})
	if not (raw is Dictionary) or (raw as Dictionary).is_empty():
		return null
	var graph := raw as Dictionary
	if not _graph_needs_shader(graph):
		return null
	var nodes: Array = graph.get("nodes", [])
	var links: Array = graph.get("links", [])
	var by_id: Dictionary = {}
	var bsdf_id := ""
	var out_id := ""
	for n_var in nodes:
		if not (n_var is Dictionary):
			continue
		var n := n_var as Dictionary
		var nid := str(n.get("id", ""))
		by_id[nid] = n
		var nt := str(n.get("type", ""))
		if nt == "material_output":
			out_id = nid
		elif nt == "principled_bsdf":
			bsdf_id = nid
	if out_id == "":
		return null

	var incoming: Dictionary = {}
	for l_var in links:
		if not (l_var is Dictionary):
			continue
		var l := l_var as Dictionary
		var key := "%s:%s" % [str(l.get("to", "")), str(l.get("to_port", ""))]
		incoming[key] = {"from": str(l.get("from", "")), "from_port": str(l.get("from_port", ""))}

	var surface_link: Dictionary = incoming.get("%s:Surface" % out_id, {})
	if not surface_link.is_empty():
		bsdf_id = str(surface_link.get("from", bsdf_id))
	var bsdf_node: Dictionary = by_id.get(bsdf_id, {})
	if bsdf_node.is_empty():
		return null
	var bsdf_params: Dictionary = bsdf_node.get("params", {})

	var uniforms: Array[String] = []
	var texture_bindings: Dictionary = {}
	var visited: Dictionary = {}
	var body_lines: Array[String] = []
	var ctx := {
		"by_id": by_id,
		"incoming": incoming,
		"uniforms": uniforms,
		"textures": texture_bindings,
		"visited": visited,
		"lines": body_lines,
		"seq": 0,
	}

	var alpha_linked := incoming.has("%s:Alpha" % bsdf_id)
	var static_alpha := clampf(float(bsdf_params.get("alpha", record.get("alpha", 1.0))), 0.0, 1.0)
	var transparent_shader := alpha_linked or static_alpha < 0.999
	var shading := str(bsdf_params.get("shading", record.get("shading", "pbr")))
	var render_modes := PackedStringArray(["blend_mix", "cull_back", "diffuse_burley", "specular_schlick_ggx"])
	if not transparent_shader:
		render_modes.append("depth_draw_opaque")
	if shading == "unlit":
		render_modes = PackedStringArray(["blend_mix", "cull_back", "unshaded"])
		if not transparent_shader:
			render_modes.append("depth_draw_opaque")
	elif shading == "toon":
		render_modes = PackedStringArray(["blend_mix", "cull_back", "diffuse_toon", "specular_toon"])
		if not transparent_shader:
			render_modes.append("depth_draw_opaque")

	var default_col := _color_glsl(str(bsdf_params.get("albedo_color", record.get("albedo_color", "#B8BCC2"))))
	var default_em := _color_glsl(str(bsdf_params.get("emission_color", record.get("emission_color", "#000000"))))
	var albedo_expr := _eval_graph_input(ctx, bsdf_id, "Base Color", "vec3", default_col)
	var metallic_expr := _eval_graph_input(ctx, bsdf_id, "Metallic", "float", "%.4f" % clampf(float(bsdf_params.get("metallic", record.get("metallic", 0.0))), 0.0, 1.0))
	var rough_expr := _eval_graph_input(ctx, bsdf_id, "Roughness", "float", "%.4f" % clampf(float(bsdf_params.get("roughness", record.get("roughness", 0.42))), 0.0, 1.0))
	var spec_expr := _eval_graph_input(ctx, bsdf_id, "Specular", "float", "%.4f" % clampf(float(bsdf_params.get("metallic_specular", record.get("metallic_specular", 0.5))), 0.0, 1.0))
	var alpha_expr := _eval_graph_input(ctx, bsdf_id, "Alpha", "float", "%.4f" % clampf(float(bsdf_params.get("alpha", record.get("alpha", 1.0))), 0.0, 1.0))
	var cc_expr := _eval_graph_input(ctx, bsdf_id, "Clearcoat", "float", "%.4f" % clampf(float(bsdf_params.get("clearcoat", record.get("clearcoat", 0.0))), 0.0, 1.0))
	var em_col_expr := _eval_graph_input(ctx, bsdf_id, "Emission", "vec3", default_em)
	var em_str_expr := _eval_graph_input(ctx, bsdf_id, "Emission Strength", "float", "%.4f" % clampf(float(bsdf_params.get("emission_energy", record.get("emission_energy", 0.0))), 0.0, 10.0))
	var ao_expr := _eval_graph_input(ctx, bsdf_id, "AO", "float", "1.0")
	var normal_link: Dictionary = incoming.get("%s:Normal" % bsdf_id, {})

	var code := "shader_type spatial;\nrender_mode %s;\n" % ", ".join(render_modes)
	for u in uniforms:
		code += u + "\n"
	code += """
varying vec3 kinema_obj_pos;
void vertex() {
	kinema_obj_pos = VERTEX;
}
float kinema_hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}
float kinema_noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(kinema_hash21(i), kinema_hash21(i + vec2(1.0, 0.0)), u.x),
		mix(kinema_hash21(i + vec2(0.0, 1.0)), kinema_hash21(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}
float kinema_fbm(vec2 p, int detail) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 6; i++) {
		if (i >= detail) break;
		v += a * kinema_noise2(p);
		p *= 2.04;
		a *= 0.5;
	}
	return clamp(v, 0.0, 1.0);
}
vec2 kinema_voronoi(vec2 x) {
	vec2 n = floor(x);
	vec2 f = fract(x);
	float md = 8.0;
	float id_val = 0.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 o = vec2(kinema_hash21(n + g), kinema_hash21(n + g + vec2(17.3, 9.2)));
			vec2 r = g + o - f;
			float d = dot(r, r);
			if (d < md) {
				md = d;
				id_val = o.x;
			}
		}
	}
	return vec2(clamp(sqrt(md), 0.0, 1.0), id_val);
}
void fragment() {
"""
	for line in body_lines:
		code += "\t" + line + "\n"
	code += "\tALBEDO = %s;\n" % albedo_expr
	code += "\tMETALLIC = clamp(%s, 0.0, 1.0);\n" % metallic_expr
	code += "\tROUGHNESS = clamp(%s, 0.0, 1.0);\n" % rough_expr
	code += "\tSPECULAR = clamp(%s, 0.0, 1.0);\n" % spec_expr
	code += "\tCLEARCOAT = clamp(%s, 0.0, 1.0);\n" % cc_expr
	code += "\tCLEARCOAT_ROUGHNESS = %.4f;\n" % clampf(float(bsdf_params.get("clearcoat_roughness", record.get("clearcoat_roughness", 0.15))), 0.0, 1.0)
	code += "\tEMISSION = %s * max(0.0, %s);\n" % [em_col_expr, em_str_expr]
	code += "\tAO = clamp(%s, 0.0, 1.0);\n" % ao_expr
	if not normal_link.is_empty():
		var norm_expr := _eval_graph_input(ctx, bsdf_id, "Normal", "vec3", "vec3(0.5, 0.5, 1.0)")
		code += "\tNORMAL_MAP = %s;\n" % norm_expr
	if transparent_shader:
		code += "\tALPHA = clamp(%s, 0.0, 1.0);\n" % alpha_expr
	code += "}\n"

	var shader := Shader.new()
	shader.code = code
	var smat := ShaderMaterial.new()
	smat.shader = shader
	for u_name in texture_bindings.keys():
		var tex: Texture2D = texture_bindings[u_name]
		if tex != null:
			smat.set_shader_parameter(u_name, tex)
	return smat


func _eval_graph_input(ctx: Dictionary, node_id: String, port: String, want_type: String, fallback: String) -> String:
	var incoming: Dictionary = ctx["incoming"]
	var key := "%s:%s" % [node_id, port]
	if not incoming.has(key):
		return fallback
	var link: Dictionary = incoming[key]
	var from_id := str(link.get("from", ""))
	var from_port := str(link.get("from_port", ""))
	var expr_info := _eval_graph_output(ctx, from_id, from_port)
	var expr := str(expr_info.get("expr", fallback))
	var got_type := str(expr_info.get("type", want_type))
	return _coerce_glsl_expr(expr, got_type, want_type)


func _eval_graph_output(ctx: Dictionary, node_id: String, port: String) -> Dictionary:
	var by_id: Dictionary = ctx["by_id"]
	var node: Dictionary = by_id.get(node_id, {})
	if node.is_empty():
		return {"expr": "0.0", "type": "float"}
	var cache_key := "%s:%s" % [node_id, port]
	var visited: Dictionary = ctx["visited"]
	if visited.has(cache_key):
		return visited[cache_key]
	var nt := str(node.get("type", ""))
	var p: Dictionary = node.get("params", {})
	var lines: Array[String] = ctx["lines"]
	var out := {"expr": "0.0", "type": "float"}

	match nt:
		"uv_mapping":
			var sx := float(p.get("scale_x", 1.0))
			var sy := float(p.get("scale_y", 1.0))
			var ox := float(p.get("offset_x", 0.0))
			var oy := float(p.get("offset_y", 0.0))
			var base_vec := "kinema_obj_pos" if str(p.get("space", "uv")) == "object" else "vec3(UV, 0.0)"
			var vname := _next_glsl_var(ctx, "uv")
			lines.append("vec3 %s = %s * vec3(%.4f, %.4f, 1.0) + vec3(%.4f, %.4f, 0.0);" % [vname, base_vec, sx, sy, ox, oy])
			out = {"expr": vname, "type": "vec3"}
		"value":
			out = {"expr": "%.4f" % float(p.get("value", 0.5)), "type": "float"}
		"rgb":
			out = {"expr": _color_glsl(str(p.get("color", "#B8BCC2"))), "type": "vec3"}
		"fresnel":
			var power := clampf(float(p.get("power", 3.0)), 0.1, 16.0)
			var fname := _next_glsl_var(ctx, "fresnel")
			lines.append("float %s = pow(clamp(1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), 0.0, 1.0), %.4f);" % [fname, power])
			out = {"expr": fname, "type": "float"}
		"noise_texture":
			var vec_expr := _eval_graph_input(ctx, node_id, "Vector", "vec3", "vec3(UV, 0.0)")
			var scale_expr := _eval_graph_input(ctx, node_id, "Scale", "float", "%.4f" % maxf(0.1, float(p.get("scale", 6.0))))
			var detail := clampi(int(p.get("detail", 3)), 1, 6)
			var contrast := clampf(float(p.get("contrast", 1.0)), 0.1, 4.0)
			var nname := _next_glsl_var(ctx, "noise")
			lines.append("float %s = clamp((kinema_fbm((%s).xy * (%s), %d) - 0.5) * %.4f + 0.5, 0.0, 1.0);" % [nname, vec_expr, scale_expr, detail, contrast])
			if port == "Color":
				out = {"expr": "vec3(%s)" % nname, "type": "vec3"}
			else:
				out = {"expr": nname, "type": "float"}
		"checker_texture":
			var vec_expr := _eval_graph_input(ctx, node_id, "Vector", "vec3", "vec3(UV, 0.0)")
			var scale_expr := _eval_graph_input(ctx, node_id, "Scale", "float", "%.4f" % maxf(0.1, float(p.get("scale", 6.0))))
			var c1 := _eval_graph_input(ctx, node_id, "Color1", "vec3", _color_glsl(str(p.get("color1", "#E6E9ED"))))
			var c2 := _eval_graph_input(ctx, node_id, "Color2", "vec3", _color_glsl(str(p.get("color2", "#262930"))))
			var chk := _next_glsl_var(ctx, "chk")
			lines.append("vec2 %s_cell = floor((%s).xy * (%s));" % [chk, vec_expr, scale_expr])
			lines.append("float %s_fac = mod(%s_cell.x + %s_cell.y, 2.0);" % [chk, chk, chk])
			if port == "Fac":
				out = {"expr": "%s_fac" % chk, "type": "float"}
			else:
				var cname := _next_glsl_var(ctx, "chk_col")
				lines.append("vec3 %s = mix(%s, %s, %s_fac);" % [cname, c1, c2, chk])
				out = {"expr": cname, "type": "vec3"}
		"voronoi_texture":
			var vec_expr := _eval_graph_input(ctx, node_id, "Vector", "vec3", "vec3(UV, 0.0)")
			var scale_expr := _eval_graph_input(ctx, node_id, "Scale", "float", "%.4f" % maxf(0.1, float(p.get("scale", 5.0))))
			var vname := _next_glsl_var(ctx, "voro")
			lines.append("vec2 %s = kinema_voronoi((%s).xy * (%s));" % [vname, vec_expr, scale_expr])
			if port == "Color":
				out = {"expr": "vec3(%s.y)" % vname, "type": "vec3"}
			else:
				out = {"expr": "%s.x" % vname, "type": "float"}
		"color_ramp":
			var fac_expr := _eval_graph_input(ctx, node_id, "Fac", "float", "0.5")
			var ca := _color_glsl(str(p.get("color_a", "#141820")))
			var cb := _color_glsl(str(p.get("color_b", "#DCE8F2")))
			var pa := clampf(float(p.get("pos_a", 0.15)), 0.0, 0.99)
			var pb := clampf(float(p.get("pos_b", 0.85)), pa + 0.01, 1.0)
			var rname := _next_glsl_var(ctx, "ramp")
			lines.append("vec3 %s = mix(%s, %s, smoothstep(%.4f, %.4f, %s));" % [rname, ca, cb, pa, pb, fac_expr])
			out = {"expr": rname, "type": "vec3"}
		"mix_color":
			var fac_expr := _eval_graph_input(ctx, node_id, "Fac", "float", "%.4f" % clampf(float(p.get("fac", 0.5)), 0.0, 1.0))
			var a_expr := _eval_graph_input(ctx, node_id, "A", "vec3", _color_glsl(str(p.get("color_a", "#808080"))))
			var b_expr := _eval_graph_input(ctx, node_id, "B", "vec3", _color_glsl(str(p.get("color_b", "#FFFFFF"))))
			var mode := str(p.get("mode", "mix"))
			var mname := _next_glsl_var(ctx, "mixc")
			if mode == "multiply":
				lines.append("vec3 %s = mix(%s, (%s) * (%s), clamp(%s, 0.0, 1.0));" % [mname, a_expr, a_expr, b_expr, fac_expr])
			elif mode == "add":
				lines.append("vec3 %s = (%s) + (%s) * clamp(%s, 0.0, 1.0);" % [mname, a_expr, b_expr, fac_expr])
			else:
				lines.append("vec3 %s = mix(%s, %s, clamp(%s, 0.0, 1.0));" % [mname, a_expr, b_expr, fac_expr])
			out = {"expr": mname, "type": "vec3"}
		"math":
			var a_expr := _eval_graph_input(ctx, node_id, "Value A", "float", "%.4f" % float(p.get("a", 0.5)))
			var b_expr := _eval_graph_input(ctx, node_id, "Value B", "float", "%.4f" % float(p.get("b", 0.5)))
			var op := str(p.get("op", "multiply"))
			var mname := _next_glsl_var(ctx, "math")
			match op:
				"add":
					lines.append("float %s = (%s) + (%s);" % [mname, a_expr, b_expr])
				"subtract":
					lines.append("float %s = (%s) - (%s);" % [mname, a_expr, b_expr])
				"divide":
					lines.append("float %s = (%s) / max(0.0001, abs(%s));" % [mname, a_expr, b_expr])
				"power":
					lines.append("float %s = pow(max(0.0, %s), max(0.01, %s));" % [mname, a_expr, b_expr])
				"invert":
					lines.append("float %s = 1.0 - clamp(%s, 0.0, 1.0);" % [mname, a_expr])
				_:
					lines.append("float %s = (%s) * (%s);" % [mname, a_expr, b_expr])
			out = {"expr": mname, "type": "float"}
		"image_texture":
			var vec_expr := _eval_graph_input(ctx, node_id, "Vector", "vec3", "vec3(UV, 0.0)")
			var path := str(p.get("path", ""))
			var is_norm := str(p.get("slot", "")) == "normal_texture"
			var tex := _load_texture(path, is_norm)
			var sname := _next_glsl_var(ctx, "tex")
			if tex != null:
				var uname := "tex_u_%s" % _clean_ident(node_id)
				var uniforms: Array[String] = ctx["uniforms"]
				var tex_map: Dictionary = ctx["textures"]
				if not tex_map.has(uname):
					tex_map[uname] = tex
					var hint := "hint_normal" if is_norm else "source_color"
					uniforms.append("uniform sampler2D %s : %s;" % [uname, hint])
				lines.append("vec4 %s = texture(%s, (%s).xy);" % [sname, uname, vec_expr])
			else:
				lines.append("vec4 %s = vec4(1.0, 1.0, 1.0, 1.0);" % sname)
			match port:
				"Alpha":
					out = {"expr": "%s.a" % sname, "type": "float"}
				"R":
					out = {"expr": "%s.r" % sname, "type": "float"}
				"G":
					out = {"expr": "%s.g" % sname, "type": "float"}
				"B":
					out = {"expr": "%s.b" % sname, "type": "float"}
				_:
					out = {"expr": "%s.rgb" % sname, "type": "vec3"}
		"normal_map":
			var col_expr := _eval_graph_input(ctx, node_id, "Color", "vec3", "vec3(0.5, 0.5, 1.0)")
			var strength := clampf(float(p.get("strength", 1.0)), 0.0, 3.0)
			var nm_name := _next_glsl_var(ctx, "nmap")
			lines.append("vec3 %s = mix(vec3(0.5, 0.5, 1.0), %s, %.4f);" % [nm_name, col_expr, strength])
			out = {"expr": nm_name, "type": "vec3"}
	visited[cache_key] = out
	return out


func _next_glsl_var(ctx: Dictionary, prefix: String) -> String:
	var seq := int(ctx.get("seq", 0)) + 1
	ctx["seq"] = seq
	return "%s_%d" % [prefix, seq]


func _clean_ident(raw: String) -> String:
	var out := ""
	for i in range(raw.length()):
		var ch := raw[i]
		if (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch == "_":
			out += ch
		else:
			out += "_"
	return out if out != "" else "n"


func _color_glsl(hex: String) -> String:
	var c := Color.from_string(hex, Color(0.72, 0.74, 0.76))
	return "vec3(%.4f, %.4f, %.4f)" % [c.r, c.g, c.b]


func _coerce_glsl_expr(expr: String, got: String, want: String) -> String:
	if got == want:
		return expr
	if want == "vec3" and got == "float":
		return "vec3(%s)" % expr
	if want == "float" and got == "vec3":
		return "dot(%s, vec3(0.299, 0.587, 0.114))" % expr
	return expr


# -------------------------------------------------------------------------
# Custom Godot native shaders (.gdshader / .shader / .tres VisualShader)
# -------------------------------------------------------------------------

func _build_custom_shader_material(record: Dictionary) -> ShaderMaterial:
	var res_rel := str(record.get("custom_shader_res", ""))
	var code := str(record.get("custom_shader_code", ""))
	var shader: Shader = null
	if res_rel != "" and _document != null and str(_document.project_dir) != "":
		var abs_res := str(_document.project_dir).path_join(res_rel)
		if FileAccess.file_exists(abs_res):
			var loaded := ResourceLoader.load(abs_res, "Shader", ResourceLoader.CACHE_MODE_IGNORE)
			if loaded is Shader:
				shader = loaded as Shader
	if shader == null and code.strip_edges() != "":
		shader = Shader.new()
		shader.code = code
	if shader == null:
		return null

	var smat := ShaderMaterial.new()
	smat.resource_name = str(record.get("name", "Shader Material"))
	smat.shader = shader

	var meta_map: Dictionary = {}
	var meta: Variant = record.get("custom_shader_meta", [])
	if meta is Array:
		for m in meta:
			if m is Dictionary:
				meta_map[str((m as Dictionary).get("name", ""))] = m
	var params: Variant = record.get("custom_shader_params", {})
	if params is Dictionary:
		for key in (params as Dictionary).keys():
			var uname := str(key)
			var val: Variant = (params as Dictionary)[key]
			var info: Dictionary = meta_map.get(uname, {})
			var utype := str(info.get("type", ""))
			var hint := str(info.get("hint", ""))
			if utype == "sampler2D" or (val is String and (val as String).contains("/") and not (val as String).begins_with("#")):
				var rel := str(val)
				if rel != "" and _valid_texture_path(rel):
					var tex := _load_texture(rel, hint.contains("hint_normal"))
					if tex != null:
						smat.set_shader_parameter(uname, tex)
			elif val is String and (val as String).begins_with("#"):
				var c := Color.from_string(str(val), Color.WHITE)
				smat.set_shader_parameter(uname, Vector3(c.r, c.g, c.b) if utype == "vec3" else c)
			elif val is Array:
				var arr := val as Array
				if arr.size() == 2:
					smat.set_shader_parameter(uname, Vector2(float(arr[0]), float(arr[1])))
				elif arr.size() == 3:
					smat.set_shader_parameter(uname, Vector3(float(arr[0]), float(arr[1]), float(arr[2])))
				elif arr.size() >= 4:
					smat.set_shader_parameter(uname, Vector4(float(arr[0]), float(arr[1]), float(arr[2]), float(arr[3])))
			else:
				smat.set_shader_parameter(uname, val)
	return smat


static func parse_gdshader_uniforms(code: String) -> Array:
	var out: Array = []
	var seen: Dictionary = {}
	var re := RegEx.new()
	re.compile("(?m)^\\s*(?:global\\s+|instance\\s+)?uniform\\s+(bool|int|uint|float|vec2|vec3|vec4|sampler2D|sampler2DArray|samplerCube)\\s+([A-Za-z_][A-Za-z0-9_]*)\\s*(?::\\s*([^=;]+?))?\\s*(?:=\\s*([^;]+))?;")
	for m in re.search_all(code):
		var utype := m.get_string(1).strip_edges()
		var uname := m.get_string(2).strip_edges()
		if uname == "" or seen.has(uname):
			continue
		seen[uname] = true
		var hint := m.get_string(3).strip_edges()
		if hint.contains("hint_screen_texture") or hint.contains("hint_depth_texture") or hint.contains("hint_normal_roughness_texture"):
			continue
		var def_raw := m.get_string(4).strip_edges()
		var entry := {
			"name": uname,
			"type": utype,
			"hint": hint,
			"is_color": hint.contains("source_color"),
		}
		var range_re := RegEx.new()
		range_re.compile("hint_range\\s*\\(\\s*([^,\\)]+)\\s*,\\s*([^,\\)]+)")
		var rm := range_re.search(hint)
		if rm != null:
			entry["min"] = float(rm.get_string(1).strip_edges())
			entry["max"] = float(rm.get_string(2).strip_edges())
		entry["default"] = _parse_uniform_default(utype, hint.contains("source_color"), def_raw)
		out.append(entry)
	return out


static func default_shader_params(meta: Array) -> Dictionary:
	var out: Dictionary = {}
	for m in meta:
		if m is Dictionary:
			var d := m as Dictionary
			var uname := str(d.get("name", ""))
			if uname != "" and d.has("default"):
				out[uname] = d["default"]
	return out


static func _parse_uniform_default(utype: String, is_color: bool, raw: String) -> Variant:
	var nums := _extract_floats(raw)
	match utype:
		"bool":
			return raw.strip_edges().to_lower() == "true"
		"int", "uint":
			return int(nums[0]) if not nums.is_empty() else 0
		"float":
			return float(nums[0]) if not nums.is_empty() else 0.0
		"vec2":
			var x := float(nums[0]) if nums.size() >= 1 else 0.0
			var y := float(nums[1]) if nums.size() >= 2 else x
			return [x, y]
		"vec3":
			var x := float(nums[0]) if nums.size() >= 1 else (1.0 if is_color else 0.0)
			var y := float(nums[1]) if nums.size() >= 2 else x
			var z := float(nums[2]) if nums.size() >= 3 else x
			if is_color:
				return "#" + Color(clampf(x, 0.0, 1.0), clampf(y, 0.0, 1.0), clampf(z, 0.0, 1.0)).to_html(false).to_upper()
			return [x, y, z]
		"vec4":
			var x := float(nums[0]) if nums.size() >= 1 else (1.0 if is_color else 0.0)
			var y := float(nums[1]) if nums.size() >= 2 else x
			var z := float(nums[2]) if nums.size() >= 3 else x
			var w := float(nums[3]) if nums.size() >= 4 else 1.0
			if is_color:
				return "#" + Color(clampf(x, 0.0, 1.0), clampf(y, 0.0, 1.0), clampf(z, 0.0, 1.0), clampf(w, 0.0, 1.0)).to_html(true).to_upper()
			return [x, y, z, w]
		"sampler2D", "sampler2DArray", "samplerCube":
			return ""
	return 0.0


static func _extract_floats(raw: String) -> Array[float]:
	var vals: Array[float] = []
	var num_re := RegEx.new()
	num_re.compile("[-+]?(?:\\d+\\.?\\d*|\\.\\d+)")
	for m in num_re.search_all(raw):
		vals.append(float(m.get_string()))
	return vals
