extends RefCounted
## Standard Material & Shader Import / Export.
##
## Supports Material interchange (.glb, .gltf, .mtlx, .kmat/.json),
## full Godot native shaders & materials (.gdshader, .gdshaderinc, .shader,
## .tres, .res — Shader, VisualShader, ShaderMaterial, StandardMaterial3D,
## ORMMaterial3D), GLSL/Shadertoy (.glsl, .frag), and Blender (.blend).

const BlendShaderReader = preload("res://src/core/blend_shader_reader.gd")
const FileSniff = preload("res://src/core/file_sniff.gd")

const MATERIAL_FORMATS := ["glb", "gltf", "mtlx", "kmat", "json", "gdshader"]
const IMPORT_FORMATS := [
	"glb", "gltf", "mtlx", "kmat", "json",
	"gdshader", "gdshaderinc", "shader", "tres", "res",
	"glsl", "frag", "blend",
]


static func export_material(ms, material_id: String, dest_path: String) -> Dictionary:
	if ms == null:
		return {"ok": false, "error": "No material library is active."}
	var record: Dictionary = ms.get_material(material_id)
	if record.is_empty():
		return {"ok": false, "error": "Choose a material to export."}
	var clean_path := dest_path.strip_edges()
	var resolved := ProjectSettings.globalize_path(clean_path) if (clean_path.begins_with("res://") or clean_path.begins_with("user://")) else clean_path
	var ext := resolved.get_extension().to_lower()
	if ext == "":
		ext = "glb"
		resolved += ".glb"
	if not (ext in MATERIAL_FORMATS):
		return {"ok": false, "error": "Supported export formats: .glb, .gltf, .mtlx, .kmat, .gdshader."}
	var dir := resolved.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		if DirAccess.make_dir_recursive_absolute(dir) != OK:
			return {"ok": false, "error": "Could not create the export folder."}

	match ext:
		"glb", "gltf":
			return _export_gltf_material(ms, record, resolved, ext)
		"mtlx":
			return _export_materialx(ms, record, resolved)
		"kmat", "json":
			return _export_kmat(ms, record, resolved)
		"gdshader":
			return _export_gdshader(ms, record, resolved)
	return {"ok": false, "error": "Unsupported material export format."}


static func import_material(ms, src_path: String, project_dir: String) -> Dictionary:
	if ms == null:
		return {"ok": false, "error": "No material library is active."}
	var clean_path := src_path.strip_edges()
	var resolved := ProjectSettings.globalize_path(clean_path) if (clean_path.begins_with("res://") or clean_path.begins_with("user://")) else clean_path
	if resolved == "" or not FileAccess.file_exists(resolved):
		return {"ok": false, "error": "Material or shader file not found."}
	var ext := resolved.get_extension().to_lower()
	if not (ext in IMPORT_FORMATS) or resolved.contains("://") and not resolved.begins_with("user://"):
		# Android picker URIs (content://…) usually carry no extension: detect
		# the format from the file itself and import a correctly named copy.
		var local: Dictionary = FileSniff.localize(resolved, IMPORT_FORMATS, "material")
		if not bool(local.get("ok", false)):
			return {"ok": false, "error": "Unsupported format. Supported: .gdshader, .tres, .res, .shader, .glsl, .blend, .glb, .gltf, .mtlx, .kmat."}
		if str(local["path"]) == resolved:
			return {"ok": false, "error": "Unsupported format. Supported: .gdshader, .tres, .res, .shader, .glsl, .blend, .glb, .gltf, .mtlx, .kmat."}
		var result: Dictionary = import_material(ms, str(local["path"]), project_dir)
		FileSniff.release(local)
		return result
	match ext:
		"glb", "gltf":
			return _import_gltf_material(ms, resolved, project_dir)
		"mtlx":
			return _import_materialx(ms, resolved, project_dir)
		"kmat", "json":
			return _import_kmat(ms, resolved, project_dir)
		"gdshader":
			return _import_gdshader_file(ms, resolved, project_dir, false)
		"gdshaderinc":
			return _import_gdshader_inc(ms, resolved, project_dir)
		"shader":
			return _import_gdshader_file(ms, resolved, project_dir, true)
		"tres", "res":
			return _import_godot_resource(ms, resolved, project_dir)
		"glsl", "frag":
			return _import_glsl_fragment(ms, resolved, project_dir)
		"blend":
			return _import_blend(ms, resolved, project_dir)
	return {"ok": false, "error": "Unsupported format. Supported: .gdshader, .tres, .res, .shader, .glsl, .blend, .glb, .gltf, .mtlx, .kmat."}


# -------------------------------------------------------------------------
# glTF / GLB Material Sphere Export & Import
# -------------------------------------------------------------------------

static func _export_gltf_material(ms, record: Dictionary, resolved: String, ext: String) -> Dictionary:
	var mat_id := str(record.get("id", ""))
	var base_mat: BaseMaterial3D = ms.resource_for(mat_id)
	if base_mat == null:
		return {"ok": false, "error": "The material could not be built."}
	var mat_copy := base_mat.duplicate() as BaseMaterial3D
	var mat_name := str(record.get("name", "Material")).strip_edges()
	if mat_name == "":
		mat_name = "Material"
	mat_copy.resource_name = mat_name

	var root := Node3D.new()
	root.name = "MaterialPreview"
	var sphere := MeshInstance3D.new()
	sphere.name = _safe_ident(mat_name, "Material")
	var mesh := SphereMesh.new()
	mesh.radius = 0.5
	mesh.height = 1.0
	mesh.radial_segments = 48
	mesh.rings = 24
	mesh.material = mat_copy
	sphere.mesh = mesh
	root.add_child(sphere)

	var state := GLTFState.new()
	var gltf := GLTFDocument.new()
	var err := gltf.append_from_scene(root, state)
	root.free()
	if err != OK:
		return {"ok": false, "error": "Could not prepare glTF material scene."}
	if FileAccess.file_exists(resolved):
		DirAccess.remove_absolute(resolved)
	err = gltf.write_to_filesystem(state, resolved)
	if err != OK or not FileAccess.file_exists(resolved):
		return {"ok": false, "error": "Could not write .%s material file." % ext}
	return {
		"ok": true,
		"path": resolved,
		"format": ext,
		"name": mat_name,
		"bytes": FileAccess.get_file_as_bytes(resolved).size(),
	}


static func _import_gltf_material(ms, resolved: String, project_dir: String) -> Dictionary:
	var state := GLTFState.new()
	var gltf := GLTFDocument.new()
	if gltf.append_from_file(resolved, state) != OK:
		return {"ok": false, "error": "Could not read glTF/GLB material file."}
	var generated := gltf.generate_scene(state)
	if generated == null:
		return {"ok": false, "error": "glTF file contains no scene data."}
	var found := _find_first_base_material(generated)
	if found == null:
		generated.free()
		return {"ok": false, "error": "No PBR material found inside this glTF/GLB file."}

	var raw_name := found.resource_name.strip_edges()
	if raw_name == "":
		raw_name = resolved.get_file().get_basename()
	var patch := _patch_from_base_material(found, raw_name, project_dir)
	generated.free()
	var mat_id: String = ms.create_material(raw_name, "matte")
	ms.update_material(mat_id, patch)
	return {"ok": true, "material_id": mat_id, "name": raw_name, "format": resolved.get_extension().to_lower()}


static func _find_first_base_material(node: Node) -> BaseMaterial3D:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.material_override is BaseMaterial3D:
			return mi.material_override as BaseMaterial3D
		if mi.mesh != null:
			for s in range(mi.mesh.get_surface_count()):
				var sm := mi.get_active_material(s)
				if sm is BaseMaterial3D:
					return sm as BaseMaterial3D
				var mm := mi.mesh.surface_get_material(s)
				if mm is BaseMaterial3D:
					return mm as BaseMaterial3D
	for child in node.get_children():
		var hit := _find_first_base_material(child)
		if hit != null:
			return hit
	return null


static func _patch_from_base_material(source: BaseMaterial3D, mat_slug: String, project_dir: String) -> Dictionary:
	var shading := "pbr"
	if source.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
		shading = "unlit"
	elif source.diffuse_mode == BaseMaterial3D.DIFFUSE_TOON or source.specular_mode == BaseMaterial3D.SPECULAR_TOON:
		shading = "toon"
	elif source.rim_enabled:
		shading = "rim"
	var patch := {
		"shading": shading,
		"albedo_color": "#" + source.albedo_color.to_html(false).to_upper(),
		"alpha": clampf(source.albedo_color.a, 0.0, 1.0),
		"roughness": clampf(source.roughness, 0.0, 1.0),
		"metallic": clampf(source.metallic, 0.0, 1.0),
		"metallic_specular": clampf(source.metallic_specular, 0.0, 1.0),
		"clearcoat": clampf(source.clearcoat, 0.0, 1.0) if source.clearcoat_enabled else 0.0,
		"clearcoat_roughness": clampf(source.clearcoat_roughness, 0.0, 1.0),
		"refraction_enabled": source.refraction_enabled,
		"refraction_scale": clampf(source.refraction_scale, -1.0, 1.0),
		"emission_color": "#" + source.emission.to_html(false).to_upper() if source.emission_enabled else "#000000",
		"emission_energy": clampf(source.emission_energy_multiplier, 0.0, 10.0) if source.emission_enabled else 0.0,
		"normal_scale": maxf(0.0, source.normal_scale),
	}
	if project_dir != "":
		var slug := _safe_ident(mat_slug, "mat").to_lower()
		var tex_map := {
			"albedo_texture": source.albedo_texture,
			"normal_texture": source.normal_texture,
			"roughness_texture": source.roughness_texture,
			"metallic_texture": source.metallic_texture,
			"ao_texture": source.ao_texture,
			"emission_texture": source.emission_texture,
		}
		if source is ORMMaterial3D and (source as ORMMaterial3D).orm_texture != null:
			tex_map["orm_texture"] = (source as ORMMaterial3D).orm_texture
		for key in tex_map.keys():
			var tex: Texture2D = tex_map[key]
			if tex == null:
				continue
			var rel := _save_texture_to_project(tex, project_dir, "%s_%s" % [slug, key.trim_suffix("_texture")])
			if rel != "":
				patch[key] = rel
	return patch


# -------------------------------------------------------------------------
# MaterialX 1.38 (.mtlx) Export & Import
# -------------------------------------------------------------------------

static func _export_materialx(ms, record: Dictionary, resolved: String) -> Dictionary:
	var mat_name := str(record.get("name", "Material")).strip_edges()
	var safe := _safe_ident(mat_name, "Material")
	var base := Color.from_string(str(record.get("albedo_color", "#B8BCC2")), Color(0.72, 0.74, 0.76))
	var em := Color.from_string(str(record.get("emission_color", "#000000")), Color.BLACK)
	var rough := clampf(float(record.get("roughness", 0.42)), 0.0, 1.0)
	var metal := clampf(float(record.get("metallic", 0.0)), 0.0, 1.0)
	var spec := clampf(float(record.get("metallic_specular", 0.5)), 0.0, 1.0)
	var alpha := clampf(float(record.get("alpha", 1.0)), 0.0, 1.0)
	var coat := clampf(float(record.get("clearcoat", 0.0)), 0.0, 1.0)
	var coat_r := clampf(float(record.get("clearcoat_roughness", 0.15)), 0.0, 1.0)
	var em_e := clampf(float(record.get("emission_energy", 0.0)), 0.0, 10.0)
	var trans := clampf(1.0 - alpha, 0.0, 1.0) if (alpha < 0.999 or bool(record.get("refraction_enabled", false))) else 0.0

	var proj_dir := str(ms._document.project_dir) if ms._document != null else ""
	var out_dir := resolved.get_base_dir()
	var tex_nodes := ""
	var shader_inputs := ""
	var albedo_tex := _copy_project_texture(proj_dir, str(record.get("albedo_texture", "")), out_dir, safe + "_albedo.png")
	if albedo_tex != "":
		tex_nodes += '  <image name="img_albedo" type="color3">\n    <input name="file" type="filename" value="%s" />\n  </image>\n' % _xml_escape(albedo_tex)
		shader_inputs += '    <input name="base_color" type="color3" nodename="img_albedo" />\n'
	else:
		shader_inputs += '    <input name="base_color" type="color3" value="%.4f, %.4f, %.4f" />\n' % [base.r, base.g, base.b]
	var normal_tex := _copy_project_texture(proj_dir, str(record.get("normal_texture", "")), out_dir, safe + "_normal.png")
	if normal_tex != "":
		tex_nodes += '  <image name="img_normal" type="vector3">\n    <input name="file" type="filename" value="%s" />\n  </image>\n' % _xml_escape(normal_tex)
		tex_nodes += '  <normalmap name="nm_node" type="vector3">\n    <input name="in" type="vector3" nodename="img_normal" />\n    <input name="scale" type="float" value="%.4f" />\n  </normalmap>\n' % maxf(0.0, float(record.get("normal_scale", 1.0)))
		shader_inputs += '    <input name="normal" type="vector3" nodename="nm_node" />\n'

	var xml := '<?xml version="1.0"?>\n<materialx version="1.38">\n'
	xml += tex_nodes
	xml += '  <standard_surface name="SR_%s" type="surfaceshader">\n' % safe
	xml += '    <input name="base" type="float" value="1.0" />\n'
	xml += shader_inputs
	xml += '    <input name="metalness" type="float" value="%.4f" />\n' % metal
	xml += '    <input name="specular" type="float" value="%.4f" />\n' % spec
	xml += '    <input name="specular_roughness" type="float" value="%.4f" />\n' % rough
	xml += '    <input name="coat" type="float" value="%.4f" />\n' % coat
	xml += '    <input name="coat_roughness" type="float" value="%.4f" />\n' % coat_r
	xml += '    <input name="transmission" type="float" value="%.4f" />\n' % trans
	xml += '    <input name="opacity" type="color3" value="%.4f, %.4f, %.4f" />\n' % [alpha, alpha, alpha]
	xml += '    <input name="emission" type="float" value="%.4f" />\n' % em_e
	xml += '    <input name="emission_color" type="color3" value="%.4f, %.4f, %.4f" />\n' % [em.r, em.g, em.b]
	xml += '  </standard_surface>\n'
	xml += '  <surfacematerial name="%s" type="material">\n' % safe
	xml += '    <input name="surfaceshader" type="surfaceshader" nodename="SR_%s" />\n' % safe
	xml += '  </surfacematerial>\n'
	xml += '</materialx>\n'

	var f := FileAccess.open(resolved, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": "Could not write MaterialX file."}
	f.store_string(xml)
	f.close()
	return {"ok": true, "path": resolved, "format": "mtlx", "name": mat_name, "bytes": xml.to_utf8_buffer().size()}


static func _import_materialx(ms, resolved: String, project_dir: String) -> Dictionary:
	var parser := XMLParser.new()
	if parser.open(resolved) != OK:
		return {"ok": false, "error": "Could not open MaterialX XML."}
	var mat_name := resolved.get_file().get_basename()
	var patch: Dictionary = {}
	var images: Dictionary = {}
	var cur_image := ""
	var in_surface := false
	var base_dir := resolved.get_base_dir()

	while parser.read() == OK:
		if parser.get_node_type() == XMLParser.NODE_ELEMENT:
			var tag := parser.get_node_name()
			if tag == "surfacematerial":
				var n := parser.get_named_attribute_value_safe("name")
				if n != "":
					mat_name = n
			elif tag == "image":
				cur_image = parser.get_named_attribute_value_safe("name")
				in_surface = false
			elif tag == "standard_surface":
				in_surface = true
				cur_image = ""
			elif tag == "input":
				var in_name := parser.get_named_attribute_value_safe("name")
				var val := parser.get_named_attribute_value_safe("value")
				var nodename := parser.get_named_attribute_value_safe("nodename")
				if cur_image != "" and in_name == "file" and val != "":
					images[cur_image] = val
				elif in_surface:
					match in_name:
						"base_color":
							if nodename != "" and images.has(nodename) and project_dir != "":
								var rel := _import_file_texture(base_dir.path_join(str(images[nodename])), project_dir, mat_name + "_albedo")
								if rel != "":
									patch["albedo_texture"] = rel
							elif val != "":
								patch["albedo_color"] = _parse_mtlx_color(val)
						"metalness":
							patch["metallic"] = clampf(float(val), 0.0, 1.0)
						"specular_roughness":
							patch["roughness"] = clampf(float(val), 0.0, 1.0)
						"specular":
							patch["metallic_specular"] = clampf(float(val), 0.0, 1.0)
						"coat":
							patch["clearcoat"] = clampf(float(val), 0.0, 1.0)
						"coat_roughness":
							patch["clearcoat_roughness"] = clampf(float(val), 0.0, 1.0)
						"transmission":
							var trans := clampf(float(val), 0.0, 1.0)
							if trans > 0.02:
								patch["refraction_enabled"] = true
								patch["alpha"] = clampf(1.0 - trans * 0.85, 0.05, 1.0)
						"emission":
							patch["emission_energy"] = clampf(float(val), 0.0, 10.0)
						"emission_color":
							if val != "":
								patch["emission_color"] = _parse_mtlx_color(val)
		elif parser.get_node_type() == XMLParser.NODE_ELEMENT_END:
			var end_tag := parser.get_node_name()
			if end_tag == "image":
				cur_image = ""
			elif end_tag == "standard_surface":
				in_surface = false

	var mat_id: String = ms.create_material(mat_name, "matte")
	if not patch.is_empty():
		ms.update_material(mat_id, patch)
	return {"ok": true, "material_id": mat_id, "name": mat_name, "format": "mtlx"}


# -------------------------------------------------------------------------
# Prodot Studio JSON Material Bundle (.kmat / .json)
# -------------------------------------------------------------------------

static func _export_kmat(ms, record: Dictionary, resolved: String) -> Dictionary:
	var copy := record.duplicate(true)
	copy.erase("id")
	var proj_dir := str(ms._document.project_dir) if ms._document != null else ""
	var out_dir := resolved.get_base_dir()
	var tex_dir := out_dir.path_join(resolved.get_file().get_basename() + "_textures")
	for key in ms.TEXTURE_KEYS:
		var rel := str(copy.get(key, ""))
		if rel != "" and proj_dir != "":
			var src := proj_dir.path_join(rel)
			if FileAccess.file_exists(src):
				DirAccess.make_dir_recursive_absolute(tex_dir)
				var dst := tex_dir.path_join(rel.get_file())
				var bytes := FileAccess.get_file_as_bytes(src)
				var wf := FileAccess.open(dst, FileAccess.WRITE)
				if wf != null:
					wf.store_buffer(bytes)
					wf.close()
					copy[key] = resolved.get_file().get_basename() + "_textures/" + rel.get_file()
	var payload := {"kinema_material": 1, "material": copy}
	var text := JSON.stringify(payload, "  ")
	var f := FileAccess.open(resolved, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": "Could not write material file."}
	f.store_string(text)
	f.close()
	return {"ok": true, "path": resolved, "format": resolved.get_extension().to_lower(), "name": str(record.get("name", "Material")), "bytes": text.to_utf8_buffer().size()}


static func _import_kmat(ms, resolved: String, project_dir: String) -> Dictionary:
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(resolved))
	if not (parsed is Dictionary):
		return {"ok": false, "error": "Invalid JSON material file."}
	var raw_dict := parsed as Dictionary
	var mat_data: Dictionary = raw_dict.get("material", raw_dict) if raw_dict.get("material", raw_dict) is Dictionary else {}
	if mat_data.is_empty():
		return {"ok": false, "error": "No material payload inside file."}
	var name := str(mat_data.get("name", resolved.get_file().get_basename())).strip_edges()
	var base_dir := resolved.get_base_dir()
	var patch: Dictionary = {}
	for key in mat_data.keys():
		if key == "id" or key == "name":
			continue
		if key in ms.TEXTURE_KEYS:
			var rel_tex := str(mat_data[key])
			if rel_tex != "" and project_dir != "":
				var abs_src := rel_tex if rel_tex.is_absolute_path() else base_dir.path_join(rel_tex)
				var imported_rel := _import_file_texture(abs_src, project_dir, _safe_ident(name, "mat") + "_" + key)
				if imported_rel != "":
					patch[key] = imported_rel
		else:
			patch[key] = mat_data[key]
	var mat_id: String = ms.create_material(name, "matte")
	ms.update_material(mat_id, patch)
	return {"ok": true, "material_id": mat_id, "name": name, "format": resolved.get_extension().to_lower()}


# -------------------------------------------------------------------------
# Helpers
# -------------------------------------------------------------------------

static func _save_texture_to_project(tex: Texture2D, project_dir: String, base_name: String) -> String:
	var img := tex.get_image()
	if img == null or img.is_empty():
		return ""
	var mat_tex_dir := project_dir.path_join("textures/materials")
	DirAccess.make_dir_recursive_absolute(mat_tex_dir)
	var file_name := _unique_png_name(mat_tex_dir, _safe_ident(base_name, "tex") + ".png")
	if img.save_png(mat_tex_dir.path_join(file_name)) != OK:
		return ""
	return "textures/materials/" + file_name


static func _import_file_texture(src_abs: String, project_dir: String, base_name: String) -> String:
	if not FileAccess.file_exists(src_abs):
		return ""
	var img := Image.load_from_file(src_abs)
	if img == null or img.is_empty():
		return ""
	var mat_tex_dir := project_dir.path_join("textures/materials")
	DirAccess.make_dir_recursive_absolute(mat_tex_dir)
	var file_name := _unique_png_name(mat_tex_dir, _safe_ident(base_name, "tex") + ".png")
	if img.save_png(mat_tex_dir.path_join(file_name)) != OK:
		return ""
	return "textures/materials/" + file_name


static func _copy_project_texture(proj_dir: String, rel: String, out_dir: String, file_name: String) -> String:
	if proj_dir == "" or rel == "":
		return ""
	var src := proj_dir.path_join(rel)
	if not FileAccess.file_exists(src):
		return ""
	var dst := out_dir.path_join(file_name)
	var wf := FileAccess.open(dst, FileAccess.WRITE)
	if wf == null:
		return ""
	wf.store_buffer(FileAccess.get_file_as_bytes(src))
	wf.close()
	return file_name


static func _unique_png_name(dir: String, desired: String) -> String:
	var stem := desired.get_basename()
	var candidate := stem + ".png"
	var n := 2
	while FileAccess.file_exists(dir.path_join(candidate)):
		candidate = "%s_%d.png" % [stem, n]
		n += 1
	return candidate


static func _parse_mtlx_color(raw: String) -> String:
	var parts := raw.split(",", false)
	if parts.size() >= 3:
		var c := Color(clampf(float(parts[0]), 0.0, 1.0), clampf(float(parts[1]), 0.0, 1.0), clampf(float(parts[2]), 0.0, 1.0))
		return "#" + c.to_html(false).to_upper()
	return "#B8BCC2"


static func _safe_ident(raw: String, fallback: String) -> String:
	var out := ""
	for i in range(raw.length()):
		var ch := raw[i]
		if (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch == "_":
			out += ch
		elif ch == " " or ch == "-":
			out += "_"
	return out if out != "" else fallback


static func _xml_escape(raw: String) -> String:
	return raw.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace('"', "&quot;")


# -------------------------------------------------------------------------
# Godot Native Shaders (.gdshader, .gdshaderinc, .shader, .tres, .res)
# -------------------------------------------------------------------------

static func _export_gdshader(ms, record: Dictionary, resolved: String) -> Dictionary:
	var mat_id := str(record.get("id", ""))
	var code: String = ms.compiled_shader_code_for(mat_id)
	if code.strip_edges() == "":
		return {"ok": false, "error": "This material produced empty shader code."}
	var f := FileAccess.open(resolved, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": "Could not write .gdshader file."}
	f.store_string(code)
	f.close()
	return {
		"ok": true,
		"path": resolved,
		"format": "gdshader",
		"name": str(record.get("name", "Shader")),
		"bytes": code.to_utf8_buffer().size(),
	}


static func _import_gdshader_file(ms, resolved: String, project_dir: String, legacy_godot3: bool) -> Dictionary:
	var raw := FileAccess.get_file_as_string(resolved)
	if raw.strip_edges() == "":
		return {"ok": false, "error": "Shader file is empty."}
	var base_dir := resolved.get_base_dir()
	var visited: Dictionary = {resolved: true}
	var code := _resolve_shader_includes(raw, base_dir, project_dir, visited, 0)
	if legacy_godot3:
		code = _migrate_legacy_godot3_shader(code)
	if not code.contains("shader_type"):
		code = "shader_type spatial;\n" + code
	var st_type := _extract_shader_type(code)
	if st_type != "" and st_type != "spatial":
		return {"ok": false, "error": "Prodot Studio 3D materials require `shader_type spatial;` (got `%s`)." % st_type}

	var mat_name := resolved.get_file().get_basename()
	var meta: Array = ms.parse_gdshader_uniforms(code)
	var params: Dictionary = ms.default_shader_params(meta)
	_store_project_shader_copy(code, project_dir, mat_name + ".gdshader")

	var mat_id: String = ms.create_material(mat_name, "matte")
	ms.update_material(mat_id, {
		"custom_shader_code": code,
		"custom_shader_res": "",
		"custom_shader_meta": meta,
		"custom_shader_params": params,
	})
	return {"ok": true, "material_id": mat_id, "name": mat_name, "format": resolved.get_extension().to_lower()}


static func _import_gdshader_inc(ms, resolved: String, project_dir: String) -> Dictionary:
	var raw := FileAccess.get_file_as_string(resolved)
	if raw.strip_edges() == "":
		return {"ok": false, "error": "Shader include file is empty."}
	var name := resolved.get_file().get_basename()
	if project_dir != "":
		var inc_dir := project_dir.path_join("shaders/includes")
		DirAccess.make_dir_recursive_absolute(inc_dir)
		var f := FileAccess.open(inc_dir.path_join(_safe_ident(name, "include") + ".gdshaderinc"), FileAccess.WRITE)
		if f != null:
			f.store_string(raw)
			f.close()
	var code := "shader_type spatial;\n// Imported from %s\n%s\nvoid fragment() {\n\tALBEDO = vec3(0.72, 0.74, 0.76);\n}\n" % [resolved.get_file(), raw]
	if raw.contains("void fragment"):
		code = "shader_type spatial;\n" + raw
	var meta: Array = ms.parse_gdshader_uniforms(code)
	var params: Dictionary = ms.default_shader_params(meta)
	var mat_id: String = ms.create_material(name, "matte")
	ms.update_material(mat_id, {
		"custom_shader_code": code,
		"custom_shader_res": "",
		"custom_shader_meta": meta,
		"custom_shader_params": params,
	})
	return {"ok": true, "material_id": mat_id, "name": name, "format": "gdshaderinc"}


static func _resolve_shader_includes(code: String, base_dir: String, project_dir: String, visited: Dictionary, depth: int) -> String:
	if depth > 8:
		return code
	var out_lines: PackedStringArray = []
	var inc_re := RegEx.new()
	inc_re.compile("^\\s*#include\\s+\"([^\"]+)\"\\s*$")
	for line in code.split("\n"):
		var m := inc_re.search(line)
		if m != null:
			var inc_rel := m.get_string(1).strip_edges()
			var cand := inc_rel
			if inc_rel.begins_with("res://") or inc_rel.begins_with("user://"):
				cand = ProjectSettings.globalize_path(inc_rel)
			elif not inc_rel.is_absolute_path():
				cand = base_dir.path_join(inc_rel)
			if not FileAccess.file_exists(cand) and project_dir != "":
				var proj_cand := project_dir.path_join("shaders/includes").path_join(inc_rel.get_file())
				if FileAccess.file_exists(proj_cand):
					cand = proj_cand
			if FileAccess.file_exists(cand) and not visited.has(cand):
				visited[cand] = true
				var inc_src := FileAccess.get_file_as_string(cand)
				out_lines.append("// --- begin include: %s ---" % inc_rel)
				out_lines.append(_resolve_shader_includes(inc_src, cand.get_base_dir(), project_dir, visited, depth + 1))
				out_lines.append("// --- end include: %s ---" % inc_rel)
				continue
		out_lines.append(line)
	return "\n".join(out_lines)


static func _migrate_legacy_godot3_shader(code: String) -> String:
	var out := code
	var swaps := {
		": hint_albedo": ": source_color",
		":hint_albedo": ": source_color",
		": hint_color": ": source_color",
		":hint_color": ": source_color",
		": hint_black_albedo": ": source_color",
		": hint_white": ": hint_default_white",
		": hint_black": ": hint_default_black",
		": hint_aniso": ": hint_anisotropy",
	}
	for k in swaps.keys():
		out = out.replace(k, str(swaps[k]))
	if out.contains("SCREEN_TEXTURE") and not out.contains("hint_screen_texture"):
		out = out.replace("shader_type spatial;", "shader_type spatial;\nuniform sampler2D kinema_screen_tex : hint_screen_texture, filter_linear_mipmap;")
		out = out.replace("SCREEN_TEXTURE", "kinema_screen_tex")
	if out.contains("DEPTH_TEXTURE") and not out.contains("hint_depth_texture"):
		out = out.replace("shader_type spatial;", "shader_type spatial;\nuniform sampler2D kinema_depth_tex : hint_depth_texture, filter_linear_mipmap;")
		out = out.replace("DEPTH_TEXTURE", "kinema_depth_tex")
	return out


static func _extract_shader_type(code: String) -> String:
	var re := RegEx.new()
	re.compile("shader_type\\s+([a-zA-Z_]+)\\s*;")
	var m := re.search(code)
	return m.get_string(1).to_lower() if m != null else ""


static func _store_project_shader_copy(code: String, project_dir: String, file_name: String) -> String:
	if project_dir == "":
		return ""
	var sdir := project_dir.path_join("shaders")
	DirAccess.make_dir_recursive_absolute(sdir)
	var clean := _safe_ident(file_name.get_basename(), "shader") + "." + file_name.get_extension().to_lower()
	var f := FileAccess.open(sdir.path_join(clean), FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(code)
	f.close()
	return "shaders/" + clean


static func _import_godot_resource(ms, resolved: String, project_dir: String) -> Dictionary:
	var mat_name := resolved.get_file().get_basename()
	var ext := resolved.get_extension().to_lower()
	var loaded := ResourceLoader.load(resolved, "", ResourceLoader.CACHE_MODE_IGNORE)
	if loaded != null:
		if loaded is BaseMaterial3D:
			var bm := loaded as BaseMaterial3D
			var title := bm.resource_name.strip_edges() if bm.resource_name.strip_edges() != "" else mat_name
			var patch := _patch_from_base_material(bm, title, project_dir)
			var mat_id: String = ms.create_material(title, "matte")
			ms.update_material(mat_id, patch)
			return {"ok": true, "material_id": mat_id, "name": title, "format": ext}
		if loaded is VisualShader:
			return _adopt_visual_shader(ms, loaded as VisualShader, {}, mat_name, project_dir, ext)
		if loaded is ShaderMaterial:
			var sm := loaded as ShaderMaterial
			var title := sm.resource_name.strip_edges() if sm.resource_name.strip_edges() != "" else mat_name
			var sh: Shader = sm.shader
			if sh is VisualShader:
				var overrides := _extract_shadermaterial_params(sm, sh.get_shader_uniform_list(), title, project_dir)
				return _adopt_visual_shader(ms, sh as VisualShader, overrides, title, project_dir, ext)
			elif sh != null and sh.code.strip_edges() != "":
				var code := sh.code
				var meta: Array = ms.parse_gdshader_uniforms(code)
				var params: Dictionary = ms.default_shader_params(meta)
				var overrides := _extract_shadermaterial_params(sm, sh.get_shader_uniform_list(), title, project_dir)
				for k in overrides.keys():
					params[k] = overrides[k]
				var mat_id: String = ms.create_material(title, "matte")
				ms.update_material(mat_id, {
					"custom_shader_code": code,
					"custom_shader_res": "",
					"custom_shader_meta": meta,
					"custom_shader_params": params,
				})
				return {"ok": true, "material_id": mat_id, "name": title, "format": ext}
		if loaded is Shader:
			var sh := loaded as Shader
			var title := sh.resource_name.strip_edges() if sh.resource_name.strip_edges() != "" else mat_name
			var code := sh.code
			var meta: Array = ms.parse_gdshader_uniforms(code)
			var params: Dictionary = ms.default_shader_params(meta)
			var mat_id: String = ms.create_material(title, "matte")
			ms.update_material(mat_id, {
				"custom_shader_code": code,
				"custom_shader_res": "",
				"custom_shader_meta": meta,
				"custom_shader_params": params,
			})
			return {"ok": true, "material_id": mat_id, "name": title, "format": ext}

	if ext == "tres":
		return _import_tres_text_fallback(ms, resolved, project_dir)
	return {"ok": false, "error": "Could not load Godot resource (.%s). Ensure it is a Shader, VisualShader, ShaderMaterial, or StandardMaterial3D." % ext}


static func _adopt_visual_shader(ms, vs: VisualShader, overrides: Dictionary, title: String, project_dir: String, ext: String) -> Dictionary:
	if vs.get_mode() != Shader.MODE_SPATIAL:
		return {"ok": false, "error": "VisualShader must use Spatial mode for 3D objects."}
	var res_rel := ""
	if project_dir != "":
		var sdir := project_dir.path_join("shaders")
		DirAccess.make_dir_recursive_absolute(sdir)
		var fname := _safe_ident(title, "visual_shader") + ".tres"
		var n := 2
		while FileAccess.file_exists(sdir.path_join(fname)):
			fname = "%s_%d.tres" % [_safe_ident(title, "visual_shader"), n]
			n += 1
		if ResourceSaver.save(vs, sdir.path_join(fname)) == OK:
			res_rel = "shaders/" + fname

	var vs_info := _inspect_visual_shader(vs)
	var meta: Array = vs_info["meta"]
	var params: Dictionary = ms.default_shader_params(meta)
	for k in overrides.keys():
		params[k] = overrides[k]

	var patch: Dictionary = {
		"custom_shader_res": res_rel,
		"custom_shader_code": "",
		"custom_shader_meta": meta,
		"custom_shader_params": params,
	}
	var graph: Dictionary = vs_info.get("node_graph", {})
	if not graph.is_empty():
		patch["node_graph"] = graph
	var mat_id: String = ms.create_material(title, "matte")
	ms.update_material(mat_id, patch)
	return {"ok": true, "material_id": mat_id, "name": title, "format": ext}


static func _inspect_visual_shader(vs: VisualShader) -> Dictionary:
	var meta: Array = []
	var seen: Dictionary = {}
	var nodes: Array = []
	var links: Array = []
	var id_map: Dictionary = {}

	for shader_stage in [VisualShader.TYPE_FRAGMENT, VisualShader.TYPE_VERTEX, VisualShader.TYPE_LIGHT]:
		for nid in vs.get_node_list(shader_stage):
			var node := vs.get_node(shader_stage, nid)
			if node == null:
				continue
			if node is VisualShaderNodeParameter:
				var pnode := node as VisualShaderNodeParameter
				var pname := pnode.parameter_name
				if pname != "" and not seen.has(pname):
					seen[pname] = true
					if node is VisualShaderNodeFloatParameter:
						var fp := node as VisualShaderNodeFloatParameter
						meta.append({
							"name": pname, "type": "float",
							"hint": "hint_range" if fp.hint != VisualShaderNodeFloatParameter.HINT_NONE else "",
							"min": fp.min, "max": fp.max,
							"default": fp.default_value if fp.default_value_enabled else 0.0,
						})
					elif node is VisualShaderNodeIntParameter:
						var ip := node as VisualShaderNodeIntParameter
						meta.append({"name": pname, "type": "int", "hint": "", "default": ip.default_value if ip.default_value_enabled else 0})
					elif node is VisualShaderNodeBooleanParameter:
						var bp := node as VisualShaderNodeBooleanParameter
						meta.append({"name": pname, "type": "bool", "hint": "", "default": bp.default_value if bp.default_value_enabled else false})
					elif node is VisualShaderNodeColorParameter:
						var cp := node as VisualShaderNodeColorParameter
						var col := cp.default_value if cp.default_value_enabled else Color.WHITE
						meta.append({"name": pname, "type": "vec4", "hint": "source_color", "is_color": true, "default": "#" + col.to_html(true).to_upper()})
					elif node is VisualShaderNodeVec2Parameter:
						var v2 := node as VisualShaderNodeVec2Parameter
						var dv2 := v2.default_value if v2.default_value_enabled else Vector2.ZERO
						meta.append({"name": pname, "type": "vec2", "hint": "", "default": [dv2.x, dv2.y]})
					elif node is VisualShaderNodeVec3Parameter:
						var v3 := node as VisualShaderNodeVec3Parameter
						var dv3 := v3.default_value if v3.default_value_enabled else Vector3.ZERO
						meta.append({"name": pname, "type": "vec3", "hint": "", "default": [dv3.x, dv3.y, dv3.z]})
					elif node is VisualShaderNodeTexture2DParameter:
						var tp := node as VisualShaderNodeTexture2DParameter
						meta.append({"name": pname, "type": "sampler2D", "hint": "hint_normal" if tp.texture_type == VisualShaderNodeTexture2DParameter.TYPE_NORMAL_MAP else "source_color", "default": ""})

	# Best-effort VisualShader fragment -> Prodot Studio node_graph preview mapping
	for nid in vs.get_node_list(VisualShader.TYPE_FRAGMENT):
		var node := vs.get_node(VisualShader.TYPE_FRAGMENT, nid)
		var pos := vs.get_node_position(VisualShader.TYPE_FRAGMENT, nid)
		var kid := "vs_%d" % nid
		if node is VisualShaderNodeOutput:
			id_map[nid] = kid
			nodes.append({"id": kid, "type": "principled_bsdf", "title": "Principled BSDF", "pos": [maxf(20.0, pos.x), maxf(20.0, pos.y)], "params": {}})
			nodes.append({"id": "out_1", "type": "material_output", "title": "Material Output", "pos": [maxf(20.0, pos.x) + 270.0, maxf(20.0, pos.y) + 40.0], "params": {}})
			links.append({"from": kid, "from_port": "BSDF", "to": "out_1", "to_port": "Surface"})
		elif node is VisualShaderNodeColorConstant or node is VisualShaderNodeColorParameter:
			id_map[nid] = kid
			var c := Color(0.72, 0.74, 0.76)
			if node is VisualShaderNodeColorConstant:
				c = (node as VisualShaderNodeColorConstant).constant
			elif node is VisualShaderNodeColorParameter and (node as VisualShaderNodeColorParameter).default_value_enabled:
				c = (node as VisualShaderNodeColorParameter).default_value
			nodes.append({"id": kid, "type": "rgb", "title": "RGB Color", "pos": [maxf(20.0, pos.x), maxf(20.0, pos.y)], "params": {"color": "#" + c.to_html(false).to_upper()}})
		elif node is VisualShaderNodeFloatConstant or node is VisualShaderNodeFloatParameter:
			id_map[nid] = kid
			var v := 0.5
			if node is VisualShaderNodeFloatConstant:
				v = (node as VisualShaderNodeFloatConstant).constant
			elif node is VisualShaderNodeFloatParameter and (node as VisualShaderNodeFloatParameter).default_value_enabled:
				v = (node as VisualShaderNodeFloatParameter).default_value
			nodes.append({"id": kid, "type": "value", "title": "Value", "pos": [maxf(20.0, pos.x), maxf(20.0, pos.y)], "params": {"value": v}})
		elif node is VisualShaderNodeFresnel:
			id_map[nid] = kid
			nodes.append({"id": kid, "type": "fresnel", "title": "Fresnel", "pos": [maxf(20.0, pos.x), maxf(20.0, pos.y)], "params": {"power": 3.0}})
		elif node is VisualShaderNodeMix:
			id_map[nid] = kid
			nodes.append({"id": kid, "type": "mix_color", "title": "Mix Color", "pos": [maxf(20.0, pos.x), maxf(20.0, pos.y)], "params": {"mode": "mix", "fac": 0.5, "color_a": "#808080", "color_b": "#FFFFFF"}})

	for conn in vs.get_node_connections(VisualShader.TYPE_FRAGMENT):
		var fn := int(conn.get("from_node", -1))
		var tn := int(conn.get("to_node", -1))
		if not id_map.has(fn) or not id_map.has(tn):
			continue
		var dst_node := vs.get_node(VisualShader.TYPE_FRAGMENT, tn)
		if dst_node is VisualShaderNodeOutput:
			var tp := int(conn.get("to_port", -1))
			var port_map := {0: "Base Color", 1: "Alpha", 2: "Metallic", 3: "Roughness", 4: "Specular", 5: "Emission", 6: "AO", 9: "Normal"}
			if port_map.has(tp):
				var src_node := vs.get_node(VisualShader.TYPE_FRAGMENT, fn)
				var fp_name := "Value" if (src_node is VisualShaderNodeFloatConstant or src_node is VisualShaderNodeFloatParameter) else ("Fac" if src_node is VisualShaderNodeFresnel else ("Result" if src_node is VisualShaderNodeMix else "Color"))
				links.append({"from": str(id_map[fn]), "from_port": fp_name, "to": str(id_map[tn]), "to_port": str(port_map[tp])})

	return {"meta": meta, "node_graph": {"nodes": nodes, "links": links} if nodes.size() >= 2 else {}}


static func _extract_shadermaterial_params(sm: ShaderMaterial, uniform_list: Array, slug: String, project_dir: String) -> Dictionary:
	var out: Dictionary = {}
	for u_var in uniform_list:
		if not (u_var is Dictionary):
			continue
		var u := u_var as Dictionary
		var uname := str(u.get("name", ""))
		if uname == "":
			continue
		var val: Variant = sm.get_shader_parameter(uname)
		if val == null:
			continue
		if val is Texture2D and project_dir != "":
			var rel := _save_texture_to_project(val as Texture2D, project_dir, "%s_%s" % [slug, uname])
			if rel != "":
				out[uname] = rel
		elif val is Color:
			out[uname] = "#" + (val as Color).to_html(true).to_upper()
		elif val is Vector2:
			var v2 := val as Vector2
			out[uname] = [v2.x, v2.y]
		elif val is Vector3:
			var v3 := val as Vector3
			out[uname] = [v3.x, v3.y, v3.z]
		elif val is Vector4:
			var v4 := val as Vector4
			out[uname] = [v4.x, v4.y, v4.z, v4.w]
		elif val is bool or val is int or val is float or val is String:
			out[uname] = val
	return out


static func _import_tres_text_fallback(ms, resolved: String, project_dir: String) -> Dictionary:
	var txt := FileAccess.get_file_as_string(resolved)
	if txt.strip_edges() == "":
		return {"ok": false, "error": "Could not read .tres resource."}
	var base_dir := resolved.get_base_dir()
	var name := resolved.get_file().get_basename()

	var hdr_re := RegEx.new()
	hdr_re.compile("\\[gd_resource\\s+[^\\]]*type=\"([^\"]+)\"")
	var hm := hdr_re.search(txt)
	var res_type := hm.get_string(1) if hm != null else ""

	# Map ext_resource id -> disk path
	var ext_paths: Dictionary = {}
	var ext_re := RegEx.new()
	ext_re.compile("\\[ext_resource\\s+[^\\]]*path=\"([^\"]+)\"[^\\]]*id=\"([^\"]+)\"")
	for em in ext_re.search_all(txt):
		ext_paths[em.get_string(2)] = _resolve_external_res_path(em.get_string(1), base_dir)
	var ext_re_alt := RegEx.new()
	ext_re_alt.compile("\\[ext_resource\\s+[^\\]]*id=\"([^\"]+)\"[^\\]]*path=\"([^\"]+)\"")
	for em in ext_re_alt.search_all(txt):
		if not ext_paths.has(em.get_string(1)):
			ext_paths[em.get_string(1)] = _resolve_external_res_path(em.get_string(2), base_dir)

	if res_type == "Shader":
		var code := _extract_tres_code(txt)
		if code == "":
			return {"ok": false, "error": "No shader code found in .tres file."}
		var meta: Array = ms.parse_gdshader_uniforms(code)
		var params: Dictionary = ms.default_shader_params(meta)
		var mat_id: String = ms.create_material(name, "matte")
		ms.update_material(mat_id, {"custom_shader_code": code, "custom_shader_meta": meta, "custom_shader_params": params})
		return {"ok": true, "material_id": mat_id, "name": name, "format": "tres"}

	if res_type == "ShaderMaterial":
		var sh_re := RegEx.new()
		sh_re.compile("(?m)^shader\\s*=\\s*ExtResource\\(\"([^\"]+)\"\\)")
		var sm := sh_re.search(txt)
		var code := ""
		if sm != null and ext_paths.has(sm.get_string(1)):
			var sh_path := str(ext_paths[sm.get_string(1)])
			if sh_path.ends_with(".gdshader") or sh_path.ends_with(".shader"):
				var raw_sh := FileAccess.get_file_as_string(sh_path)
				code = _resolve_shader_includes(raw_sh, sh_path.get_base_dir(), project_dir, {sh_path: true}, 0)
			elif sh_path.ends_with(".tres"):
				code = _extract_tres_code(FileAccess.get_file_as_string(sh_path))
		if code == "":
			code = "shader_type spatial;\nuniform vec4 albedo_color : source_color = vec4(0.72, 0.74, 0.76, 1.0);\nvoid fragment() {\n\tALBEDO = albedo_color.rgb;\n}\n"
		var meta: Array = ms.parse_gdshader_uniforms(code)
		var params: Dictionary = ms.default_shader_params(meta)
		var sp_re := RegEx.new()
		sp_re.compile("(?m)^shader_parameter/([A-Za-z_][A-Za-z0-9_]*)\\s*=\\s*(.+)$")
		for pm in sp_re.search_all(txt):
			var pkey := pm.get_string(1)
			var pval_str := pm.get_string(2).strip_edges()
			var parsed_p: Variant = _parse_tres_param_value(pval_str, ext_paths, project_dir, name + "_" + pkey)
			if parsed_p != null:
				params[pkey] = parsed_p
		var mat_id: String = ms.create_material(name, "matte")
		ms.update_material(mat_id, {"custom_shader_code": code, "custom_shader_meta": meta, "custom_shader_params": params})
		return {"ok": true, "material_id": mat_id, "name": name, "format": "tres"}

	if res_type == "StandardMaterial3D" or res_type == "ORMMaterial3D":
		var patch: Dictionary = {}
		var kv_re := RegEx.new()
		kv_re.compile("(?m)^([a-zA-Z0-9_]+)\\s*=\\s*(.+)$")
		for km in kv_re.search_all(txt):
			var k := km.get_string(1)
			var v := km.get_string(2).strip_edges()
			match k:
				"albedo_color":
					var col: Variant = _parse_tres_color(v)
					if col != null:
						patch["albedo_color"] = "#" + (col as Color).to_html(false).to_upper()
						patch["alpha"] = clampf((col as Color).a, 0.0, 1.0)
				"roughness":
					patch["roughness"] = clampf(float(v), 0.0, 1.0)
				"metallic":
					patch["metallic"] = clampf(float(v), 0.0, 1.0)
				"metallic_specular":
					patch["metallic_specular"] = clampf(float(v), 0.0, 1.0)
				"emission":
					var ecol: Variant = _parse_tres_color(v)
					if ecol != null:
						patch["emission_color"] = "#" + (ecol as Color).to_html(false).to_upper()
				"emission_energy_multiplier":
					patch["emission_energy"] = clampf(float(v), 0.0, 10.0)
				"albedo_texture", "normal_texture", "orm_texture", "roughness_texture", "metallic_texture", "ao_texture", "emission_texture":
					var tex_rel: Variant = _parse_tres_param_value(v, ext_paths, project_dir, name + "_" + k)
					if tex_rel is String and str(tex_rel) != "":
						patch[k] = str(tex_rel)
		var mat_id: String = ms.create_material(name, "matte")
		if not patch.is_empty():
			ms.update_material(mat_id, patch)
		return {"ok": true, "material_id": mat_id, "name": name, "format": "tres"}

	if res_type == "VisualShader":
		var res_rel := ""
		if project_dir != "":
			var sdir := project_dir.path_join("shaders")
			DirAccess.make_dir_recursive_absolute(sdir)
			var clean_name := _safe_ident(name, "visual_shader") + ".tres"
			var dst := sdir.path_join(clean_name)
			var f := FileAccess.open(dst, FileAccess.WRITE)
			if f != null:
				f.store_string(txt)
				f.close()
				res_rel = "shaders/" + clean_name
		var mat_id: String = ms.create_material(name, "matte")
		ms.update_material(mat_id, {"custom_shader_res": res_rel})
		return {"ok": true, "material_id": mat_id, "name": name, "format": "tres"}

	return {"ok": false, "error": "Unsupported .tres resource type (%s)." % (res_type if res_type != "" else "unknown")}


static func _resolve_external_res_path(raw_path: String, tres_dir: String) -> String:
	if not raw_path.begins_with("res://"):
		return raw_path if raw_path.is_absolute_path() else tres_dir.path_join(raw_path)
	var rel := raw_path.substr(6)
	var cur := tres_dir
	for _depth in range(6):
		var cand := cur.path_join(rel)
		if FileAccess.file_exists(cand):
			return cand
		if FileAccess.file_exists(cur.path_join("project.godot")):
			break
		var parent := cur.get_base_dir()
		if parent == "" or parent == cur:
			break
		cur = parent
	return tres_dir.path_join(rel.get_file())


static func _extract_tres_code(txt: String) -> String:
	var idx := txt.find("code = \"")
	if idx < 0:
		return ""
	var i := idx + 8
	var out := ""
	var esc := false
	while i < txt.length():
		var ch := txt[i]
		if esc:
			match ch:
				"n": out += "\n"
				"t": out += "\t"
				"r": out += "\r"
				"\"": out += "\""
				"\\": out += "\\"
				_: out += ch
			esc = false
		elif ch == "\\":
			esc = true
		elif ch == "\"":
			break
		else:
			out += ch
		i += 1
	return out


static func _parse_tres_color(raw: String) -> Variant:
	var re := RegEx.new()
	re.compile("Color\\s*\\(([^\\)]+)\\)")
	var m := re.search(raw)
	if m == null:
		return null
	var parts := m.get_string(1).split(",", false)
	if parts.size() >= 3:
		return Color(
			clampf(float(parts[0]), 0.0, 1.0),
			clampf(float(parts[1]), 0.0, 1.0),
			clampf(float(parts[2]), 0.0, 1.0),
			clampf(float(parts[3]) if parts.size() >= 4 else 1.0, 0.0, 1.0)
		)
	return null


static func _parse_tres_param_value(raw: String, ext_paths: Dictionary, project_dir: String, tex_name: String) -> Variant:
	if raw.begins_with("ExtResource("):
		var re := RegEx.new()
		re.compile("ExtResource\\(\"([^\"]+)\"\\)")
		var m := re.search(raw)
		if m != null and ext_paths.has(m.get_string(1)) and project_dir != "":
			return _import_file_texture(str(ext_paths[m.get_string(1)]), project_dir, tex_name)
		return null
	var col: Variant = _parse_tres_color(raw)
	if col != null:
		return "#" + (col as Color).to_html(true).to_upper()
	if raw.begins_with("Vector2("):
		var nums := _extract_floats_simple(raw)
		return [nums[0], nums[1]] if nums.size() >= 2 else [0.0, 0.0]
	if raw.begins_with("Vector3("):
		var nums := _extract_floats_simple(raw)
		return [nums[0], nums[1], nums[2]] if nums.size() >= 3 else [0.0, 0.0, 0.0]
	if raw.begins_with("Vector4("):
		var nums := _extract_floats_simple(raw)
		return [nums[0], nums[1], nums[2], nums[3]] if nums.size() >= 4 else [0.0, 0.0, 0.0, 1.0]
	if raw == "true" or raw == "false":
		return raw == "true"
	if raw.is_valid_int():
		return int(raw)
	if raw.is_valid_float():
		return float(raw)
	return null


static func _extract_floats_simple(raw: String) -> Array[float]:
	var out: Array[float] = []
	var re := RegEx.new()
	re.compile("[-+]?(?:\\d+\\.?\\d*|\\.\\d+)")
	for m in re.search_all(raw):
		out.append(float(m.get_string()))
	return out


# -------------------------------------------------------------------------
# GLSL / Shadertoy Fragment Adapter & Blender (.blend) Import
# -------------------------------------------------------------------------

static func _import_glsl_fragment(ms, resolved: String, project_dir: String) -> Dictionary:
	var raw := FileAccess.get_file_as_string(resolved)
	if raw.strip_edges() == "":
		return {"ok": false, "error": "GLSL file is empty."}
	var name := resolved.get_file().get_basename()
	var code := raw
	if not raw.contains("shader_type"):
		if raw.contains("mainImage"):
			var body := raw.replace("iTime", "TIME").replace("iResolution.xy", "vec2(1024.0)").replace("iResolution", "vec3(1024.0, 1024.0, 1.0)")
			code = """shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, unshaded;

%s

void fragment() {
	vec4 out_col = vec4(1.0);
	mainImage(out_col, UV * 1024.0);
	ALBEDO = clamp(out_col.rgb, vec3(0.0), vec3(1.0));
	ALPHA = clamp(out_col.a, 0.0, 1.0);
}
""" % body
		else:
			var cleaned := raw
			var v_re := RegEx.new()
			v_re.compile("(?m)^\\s*#version.*$")
			cleaned = v_re.sub(cleaned, "", true)
			cleaned = cleaned.replace("gl_FragColor", "_kinema_frag")
			code = """shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;

uniform vec4 tint : source_color = vec4(1.0);

void fragment() {
	vec4 _kinema_frag = tint;
	ALBEDO = _kinema_frag.rgb;
}
/* Original GLSL source imported for reference:
%s
*/
""" % cleaned.replace("*/", "* /")
			if raw.contains("void main(") and raw.contains("gl_FragColor"):
				var inner := cleaned.replace("void main()", "void _kinema_glsl_main(inout vec4 _kinema_frag)")
				code = """shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back;

%s

void fragment() {
	vec4 frag = vec4(0.72, 0.74, 0.76, 1.0);
	_kinema_glsl_main(frag);
	ALBEDO = clamp(frag.rgb, vec3(0.0), vec3(1.0));
	ALPHA = clamp(frag.a, 0.0, 1.0);
}
""" % inner

	var meta: Array = ms.parse_gdshader_uniforms(code)
	var params: Dictionary = ms.default_shader_params(meta)
	_store_project_shader_copy(code, project_dir, name + ".gdshader")
	var mat_id: String = ms.create_material(name, "matte")
	ms.update_material(mat_id, {
		"custom_shader_code": code,
		"custom_shader_res": "",
		"custom_shader_meta": meta,
		"custom_shader_params": params,
	})
	return {"ok": true, "material_id": mat_id, "name": name, "format": resolved.get_extension().to_lower()}


static func _import_blend(ms, resolved: String, project_dir: String) -> Dictionary:
	var res: Dictionary = BlendShaderReader.read_materials(resolved, project_dir)
	if not bool(res.get("ok", false)):
		return res
	var mats: Array = res.get("materials", [])
	var imported_ids: Array[String] = []
	var first_name := ""
	for entry_var in mats:
		var entry := entry_var as Dictionary
		var mname := str(entry.get("name", "Blender Material"))
		if first_name == "":
			first_name = mname
		var patch: Dictionary = entry.get("patch", {})
		var mat_id: String = ms.create_material(mname, "matte")
		ms.update_material(mat_id, patch)
		imported_ids.append(mat_id)
	if imported_ids.is_empty():
		return {"ok": false, "error": "No materials could be created from this .blend file."}
	var label := first_name if imported_ids.size() == 1 else "%s (+%d more)" % [first_name, imported_ids.size() - 1]
	return {
		"ok": true,
		"material_id": imported_ids[0],
		"imported_ids": imported_ids,
		"count": imported_ids.size(),
		"name": label,
		"format": "blend",
	}
