extends RefCounted
## Validated GLB and glTF 2.0 scene exporter.
##
## Builds a copy of the live document scene, strips editor-only markers and
## hidden objects/parts, preserves real cameras, lights, skeletons/skins,
## remaps Skeleton3D references across clones, and attaches the active
## animation. Writes either a single binary GLB or a JSON glTF + binary `.bin`
## bundle, then re-imports the output for verification before accepting it.
## The live document is never mutated.

const EDITOR_ONLY_GROUP := "kinema_editor_only"
const MARKER_META := "kinema_marker_colors"
const ROOT_NAME := "ProdotScene"
const CLIP_NAME := "Clip"
const RigSystemScript = preload("res://src/core/rig_system.gd")
const SkinningScript = preload("res://src/core/skinning.gd")


func export_scene(doc, path: String, options: Dictionary = {}) -> Dictionary:
	var result := {
		"ok": false,
		"error": "",
		"path": "",
		"format": "",
		"bytes": 0,
		"nodes": 0,
		"meshes": 0,
		"animations": 0,
	}
	if doc == null:
		return _fail(result, null, "There is no document to export.")
	var ext := path.strip_edges().get_extension().to_lower()
	var fmt := str(options.get("format", "")).to_lower()
	if ext == "" and fmt in ["glb", "gltf", "tscn"]:
		ext = fmt
		path = path.strip_edges() + "." + ext
	if path.strip_edges() == "" or ext not in ["glb", "gltf", "tscn"]:
		return _fail(result, null, "Choose a .glb, .gltf, or .tscn destination.")
	result["format"] = ext

	var live_objects: Array = doc.objects if doc.get("objects") != null else []
	if live_objects.is_empty():
		return _fail(result, null, "The scene is empty.")
	var selection_only := bool(options.get("selection_only", false))
	var selected_id := str(doc.selected_id) if doc.get("selected_id") != null else ""
	if selection_only and (selected_id == "" or doc.get_object(selected_id).is_empty()):
		return _fail(result, null, "Select one object to export.")

	var include_ids: Dictionary = {}
	if selection_only:
		include_ids[selected_id] = true
		var rig_sys = doc.get("rig_system") if doc.get("rig_system") != null else null
		if rig_sys != null and rig_sys.has_method("paired_object_ids_for_export"):
			for paired_id in rig_sys.paired_object_ids_for_export(selected_id):
				include_ids[str(paired_id)] = true

	var resolved := _resolve_path(path)
	result["path"] = resolved
	var root := Node3D.new()
	root.name = ROOT_NAME

	var live_to_clone: Dictionary = {}
	var name_remap: Dictionary = {}
	var used_names: Dictionary = {}
	var skipped_all := true
	for obj in live_objects:
		if not (obj is Dictionary):
			continue
		var obj_dict := obj as Dictionary
		if not bool(obj_dict.get("visible", true)):
			continue
		var id := str(obj_dict.get("id", ""))
		if selection_only and not include_ids.has(id):
			continue
		if not selection_only and str(obj_dict.get("parent_id", "")) != "":
			continue
		var live_node: Node3D = doc.nodes.get(id) as Node3D if doc.get("nodes") != null else null
		var clone := _clone_object(doc, obj_dict, ext != "tscn")
		if clone == null:
			continue
		var original_name := str(clone.name)
		var unique_name := _unique_child_name(_export_node_name(obj_dict, original_name), used_names)
		clone.name = unique_name
		if unique_name != original_name:
			name_remap[original_name] = unique_name
		root.add_child(clone)
		_strip_clone(clone)
		if live_node != null:
			_map_live_subtree(live_node, clone, live_to_clone)
		skipped_all = false
	if skipped_all:
		return _fail(result, root, "The scene has no visible objects to export.")

	_prepare_rigs_and_skins_for_export(root, live_to_clone)

	var animations_requested := bool(options.get("animations", true))
	var animation_count := _attach_animation(doc, root, animations_requested, name_remap)

	var destination_dir := resolved.get_base_dir()
	if destination_dir != "" and not DirAccess.dir_exists_absolute(destination_dir):
		if DirAccess.make_dir_recursive_absolute(destination_dir) != OK:
			return _fail(result, root, "The export folder could not be created.")

	var total_bytes := 0
	if ext == "tscn":
		var tscn_err := _write_and_validate_tscn(root, resolved, animation_count)
		if tscn_err != "":
			return _fail(result, root, tscn_err)
		total_bytes = FileAccess.get_file_as_bytes(resolved).size()
	else:
		var state := GLTFState.new()
		var gltf := GLTFDocument.new()
		var err: int = gltf.append_from_scene(root, state)
		if err != OK:
			return _fail(result, root, "The scene could not be prepared for %s export." % ext.to_upper())

		if ext == "glb":
			var temp := resolved + ".tmp.glb"
			_remove_if_exists(temp)
			err = gltf.write_to_filesystem(state, temp)
			if err != OK:
				_remove_if_exists(temp)
				return _fail(result, root, "The GLB file could not be written.")
			var validation := _validate_glb(temp, animation_count)
			if validation != "":
				_remove_if_exists(temp)
				return _fail(result, root, validation)
			if DirAccess.rename_absolute(temp, resolved) != OK:
				var data := FileAccess.get_file_as_bytes(temp)
				var out := FileAccess.open(resolved, FileAccess.WRITE)
				if out == null or data.is_empty():
					if out != null:
						out.close()
					_remove_if_exists(temp)
					_remove_if_exists(resolved)
					return _fail(result, root, "The GLB file could not be moved into place.")
				var stored := out.store_buffer(data)
				out.close()
				if not stored:
					_remove_if_exists(temp)
					_remove_if_exists(resolved)
					return _fail(result, root, "The GLB file could not be moved into place.")
				_remove_if_exists(temp)
			total_bytes = FileAccess.get_file_as_bytes(resolved).size()
		else:
			# glTF writes companion buffer (.bin) referencing the exact stem URI in
			# the target directory, so write to `resolved` directly and roll back on error.
			_remove_gltf_files(resolved)
			err = gltf.write_to_filesystem(state, resolved)
			if err != OK:
				_remove_gltf_files(resolved)
				return _fail(result, root, "The glTF file could not be written.")
			var normalize_err := _normalize_gltf_buffers(resolved)
			if normalize_err != "":
				_remove_gltf_files(resolved)
				return _fail(result, root, normalize_err)
			var validation_gltf := _validate_gltf(resolved, animation_count)
			if validation_gltf != "":
				_remove_gltf_files(resolved)
				return _fail(result, root, validation_gltf)
			total_bytes = _gltf_bundle_bytes(resolved)

	result["ok"] = true
	result["error"] = ""
	result["bytes"] = total_bytes
	result["nodes"] = _count_nodes(root)
	result["meshes"] = _count_meshes(root)
	result["animations"] = animation_count
	root.free()
	return result


func _resolve_path(path: String) -> String:
	if path.begins_with("res://") or path.begins_with("user://"):
		return ProjectSettings.globalize_path(path)
	return path


func _fail(result: Dictionary, root: Node, message: String) -> Dictionary:
	result["ok"] = false
	result["error"] = message
	if root != null:
		if not root.is_queued_for_deletion():
			root.free()
	return result


func _remove_if_exists(path: String) -> void:
	if path != "" and FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


## Exports use the object's human-readable name (`Cube`, `Key Light`) rather
## than the document's internal `Object_<id>` node, so the baked animation
## tracks and the round-tripped scene stay readable.
func _export_node_name(obj: Dictionary, fallback: String) -> String:
	var display := str(obj.get("name", "")).strip_edges().validate_node_name()
	return display if display != "" else fallback


func _unique_child_name(desired: String, used: Dictionary) -> String:
	var base := desired.strip_edges()
	if base == "":
		base = "Object"
	var candidate := base
	var index := 2
	while used.has(candidate):
		candidate = "%s_%d" % [base, index]
		index += 1
	used[candidate] = true
	return candidate


func _map_live_subtree(live: Node, clone: Node, out: Dictionary) -> void:
	out[live] = clone
	for i in range(live.get_child_count()):
		var live_child := live.get_child(i)
		var clone_child := clone.get_node_or_null(NodePath(str(live_child.name)))
		if clone_child != null:
			_map_live_subtree(live_child, clone_child, out)


func _prepare_rigs_and_skins_for_export(root: Node3D, live_to_clone: Dictionary) -> void:
	var cloned_skeletons: Array[Skeleton3D] = []
	_collect_skeletons(root, cloned_skeletons)
	for skel in cloned_skeletons:
		RigSystemScript.prepare_skeleton_for_export(skel)

	var clone_to_live: Dictionary = {}
	for live_node in live_to_clone.keys():
		clone_to_live[live_to_clone[live_node]] = live_node

	var meshes: Array[MeshInstance3D] = []
	_collect_mesh_instances(root, meshes)
	for mesh_inst in meshes:
		if mesh_inst.mesh == null:
			continue
		var target_skel := _resolve_target_skeleton(mesh_inst, clone_to_live, live_to_clone, cloned_skeletons)
		if target_skel != null:
			mesh_inst.skeleton = mesh_inst.get_path_to(target_skel)
			if mesh_inst.skin == null and target_skel.get_bone_count() > 0:
				mesh_inst.skin = target_skel.create_skin_from_rest_transforms()
			_sanitize_skinned_mesh(mesh_inst, target_skel.get_bone_count())


func _collect_skeletons(node: Node, out: Array[Skeleton3D]) -> void:
	if node is Skeleton3D:
		out.append(node as Skeleton3D)
	for child in node.get_children():
		_collect_skeletons(child, out)


func _collect_mesh_instances(node: Node, out: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D:
		out.append(node as MeshInstance3D)
	for child in node.get_children():
		_collect_mesh_instances(child, out)


func _resolve_target_skeleton(
	cloned_mesh: MeshInstance3D,
	clone_to_live: Dictionary,
	live_to_clone: Dictionary,
	cloned_skeletons: Array[Skeleton3D]
) -> Skeleton3D:
	if cloned_mesh.skeleton != NodePath():
		var direct := cloned_mesh.get_node_or_null(cloned_mesh.skeleton) as Skeleton3D
		if direct != null:
			return direct
	var live_mesh: MeshInstance3D = clone_to_live.get(cloned_mesh) as MeshInstance3D
	if live_mesh != null and live_mesh.skeleton != NodePath():
		var live_skel := live_mesh.get_node_or_null(live_mesh.skeleton) as Skeleton3D
		if live_skel != null and live_to_clone.has(live_skel):
			return live_to_clone[live_skel] as Skeleton3D
	if cloned_mesh.skin != null and cloned_skeletons.size() == 1:
		return cloned_skeletons[0]
	return null


func _sanitize_skinned_mesh(mesh_inst: MeshInstance3D, bone_count: int) -> void:
	if bone_count <= 0 or not (mesh_inst.mesh is ArrayMesh):
		return
	var src := mesh_inst.mesh as ArrayMesh
	var has_skin_data := false
	for s in range(src.get_surface_count()):
		var arrays: Array = src.surface_get_arrays(s)
		if arrays.size() > Mesh.ARRAY_WEIGHTS and arrays[Mesh.ARRAY_BONES] != null and arrays[Mesh.ARRAY_WEIGHTS] != null:
			has_skin_data = true
			break
	if not has_skin_data:
		return
	var rebuilt := ArrayMesh.new()
	for s in range(src.get_surface_count()):
		var arrays: Array = src.surface_get_arrays(s).duplicate(true)
		if arrays.size() > Mesh.ARRAY_WEIGHTS and arrays[Mesh.ARRAY_BONES] != null and arrays[Mesh.ARRAY_WEIGHTS] != null:
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var normalized: Dictionary = SkinningScript.normalize_skin_arrays(bones, weights, bone_count, verts.size(), SkinningScript.MAX_INFLUENCES)
			arrays[Mesh.ARRAY_BONES] = normalized["bones"]
			arrays[Mesh.ARRAY_WEIGHTS] = normalized["weights"]
		var idx := rebuilt.get_surface_count()
		rebuilt.add_surface_from_arrays(src.surface_get_primitive_type(s), arrays)
		var mat := src.surface_get_material(s)
		if mat != null:
			rebuilt.surface_set_material(idx, mat)
	mesh_inst.mesh = rebuilt


func _clone_object(doc, obj: Dictionary, bake_pbr: bool = true) -> Node3D:
	var id := str(obj.get("id", ""))
	var live: Node3D = doc.nodes.get(id) as Node3D if doc.get("nodes") != null else null
	if live == null:
		return null
	var clone := live.duplicate() as Node3D
	if clone == null:
		return null
	clone.name = live.name
	if str(obj.get("kind", "")) == "import":
		var overrides: Variant = obj.get("part_visibility", {})
		if overrides is Dictionary:
			for part_path in (overrides as Dictionary).keys():
				if bool((overrides as Dictionary)[part_path]):
					continue
				var part := clone.get_node_or_null(NodePath(str(part_path)))
				if part != null:
					clone.remove_child(part)
					part.free()
	if bake_pbr:
		_export_bake_pbr_overrides(doc, id, clone)
	return clone


func _export_bake_pbr_overrides(doc, object_id: String, root: Node3D) -> void:
	var ms = doc.get("material_system") if doc.get("material_system") != null else null
	if ms == null:
		return
	var meshes: Array[MeshInstance3D] = []
	_collect_mesh_instances(root, meshes)
	for mi in meshes:
		if mi.mesh == null:
			continue
		var part_path := "Mesh" if mi == root else str(root.get_path_to(mi))
		for s in range(mi.mesh.get_surface_count()):
			var current := mi.get_surface_override_material(s)
			if current is ShaderMaterial:
				var mat_id := str(ms.resolve_assignment(object_id, part_path, s))
				if mat_id != "":
					var pbr_mat: BaseMaterial3D = ms.resource_for(mat_id)
					if pbr_mat != null:
						mi.set_surface_override_material(s, pbr_mat)


## Removes hidden subtrees and every editor-only marker from the copy.
func _strip_clone(node: Node) -> void:
	for child in node.get_children():
		if _is_editor_only(child) or (child is Node3D and not (child as Node3D).visible):
			node.remove_child(child)
			child.free()
			continue
		_strip_clone(child)


func _is_editor_only(node: Node) -> bool:
	if node.is_in_group(EDITOR_ONLY_GROUP):
		return true
	# Duplicate() carries groups and metadata, so this is only a defensive
	# guard for a marker built before the group was introduced.
	return node.name == "Marker" and node.has_meta(MARKER_META)


func _attach_animation(doc, root: Node3D, requested: bool, name_remap: Dictionary = {}) -> int:
	if not requested:
		return 0
	var source: Animation = doc.get("animation") as Animation if doc.get("animation") != null else null
	if source == null:
		return 0
	var anim := source.duplicate(true) as Animation
	if anim == null:
		return 0
	for ti in range(anim.get_track_count() - 1, -1, -1):
		var raw_path := str(anim.track_get_path(ti))
		var colon_pos := raw_path.find(":")
		var node_part := raw_path.substr(0, colon_pos) if colon_pos >= 0 else raw_path
		var sub_part := raw_path.substr(colon_pos + 1) if colon_pos >= 0 else ""
		var segments := node_part.split("/")
		if not segments.is_empty() and name_remap.has(segments[0]):
			segments[0] = str(name_remap[segments[0]])
			node_part = "/".join(segments)
			var remapped_path := "%s:%s" % [node_part, sub_part] if colon_pos >= 0 else node_part
			anim.track_set_path(ti, NodePath(remapped_path))
		var target_node: Node = root.get_node_or_null(NodePath(node_part)) if node_part != "" else null
		if target_node == null:
			anim.remove_track(ti)
			continue
		if target_node is Skeleton3D and sub_part != "" and sub_part not in ["position", "rotation", "scale"]:
			var skel := target_node as Skeleton3D
			if skel.find_bone(sub_part) < 0:
				anim.remove_track(ti)
	if anim.get_track_count() == 0:
		return 0
	if doc.has_method("bake_curves_onto_animation"):
		doc.bake_curves_onto_animation(anim, name_remap)
	var player := AnimationPlayer.new()
	player.name = "AnimationPlayer"
	player.root_node = NodePath("..")
	var library := AnimationLibrary.new()
	library.add_animation(CLIP_NAME, anim)
	player.add_animation_library("", library)
	root.add_child(player)
	return 1


func _write_and_validate_tscn(root: Node3D, resolved: String, animations: int) -> String:
	_set_owner_recursive(root, root)
	var seen_resources: Dictionary = {}
	_localize_scene_resources(root, seen_resources)
	var packed := PackedScene.new()
	if packed.pack(root) != OK:
		return "The scene could not be packed as a Godot .tscn scene."
	var temp := resolved.get_basename() + ".tmp.tscn"
	_remove_if_exists(temp)
	var save_err := ResourceSaver.save(packed, temp)
	if save_err != OK:
		_remove_if_exists(temp)
		return "The .tscn scene file could not be written."
	var validation := _validate_tscn(temp, animations)
	if validation != "":
		_remove_if_exists(temp)
		return validation
	if DirAccess.rename_absolute(temp, resolved) != OK:
		var text := FileAccess.get_file_as_string(temp)
		var out := FileAccess.open(resolved, FileAccess.WRITE)
		if out == null or text == "":
			if out != null:
				out.close()
			_remove_if_exists(temp)
			_remove_if_exists(resolved)
			return "The .tscn scene file could not be moved into place."
		out.store_string(text)
		var write_err := out.get_error()
		out.close()
		_remove_if_exists(temp)
		if write_err != OK:
			_remove_if_exists(resolved)
			return "The .tscn scene file could not be moved into place."
	return ""


func _set_owner_recursive(node: Node, owner_root: Node) -> void:
	for child in node.get_children():
		child.owner = owner_root
		_set_owner_recursive(child, owner_root)


func _localize_scene_resources(node: Node, seen: Dictionary) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			mi.mesh = _detach_resource(mi.mesh, seen) as Mesh
			if mi.mesh != null:
				for s in range(mi.mesh.get_surface_count()):
					var smat := mi.mesh.surface_get_material(s)
					if smat != null:
						mi.mesh.surface_set_material(s, _detach_resource(smat, seen) as Material)
		if mi.skin != null:
			mi.skin = _detach_resource(mi.skin, seen) as Skin
		if mi.material_override != null:
			mi.material_override = _detach_resource(mi.material_override, seen) as Material
		if mi.mesh != null:
			for s in range(mi.mesh.get_surface_count()):
				var omat := mi.get_surface_override_material(s)
				if omat != null:
					mi.set_surface_override_material(s, _detach_resource(omat, seen) as Material)
	elif node is AnimationPlayer:
		var ap := node as AnimationPlayer
		for lib_name in ap.get_animation_library_list():
			var lib := ap.get_animation_library(lib_name)
			if lib != null:
				lib.resource_path = ""
				for anim_name in lib.get_animation_list():
					var anim := lib.get_animation(anim_name)
					if anim != null:
						anim.resource_path = ""
	for child in node.get_children():
		_localize_scene_resources(child, seen)


func _detach_resource(res: Resource, seen: Dictionary) -> Resource:
	if res == null:
		return null
	var id := res.get_instance_id()
	if seen.has(id):
		return seen[id] as Resource
	var detached: Resource = res
	if res.resource_path != "":
		detached = res.duplicate(false)
		detached.resource_path = ""
	seen[id] = detached
	if detached is ShaderMaterial:
		var sm := detached as ShaderMaterial
		if sm.shader != null and sm.shader.resource_path != "":
			var sh := sm.shader.duplicate(false) as Shader
			sh.resource_path = ""
			sm.shader = sh
		for p in sm.get_property_list():
			var pname := str(p.get("name", ""))
			if pname.begins_with("shader_parameter/"):
				var val: Variant = sm.get(pname)
				if val is Texture2D:
					sm.set(pname, _detach_texture(val as Texture2D, seen))
	elif detached is StandardMaterial3D:
		var std := detached as StandardMaterial3D
		if std.albedo_texture != null:
			std.albedo_texture = _detach_texture(std.albedo_texture, seen)
		if std.normal_texture != null:
			std.normal_texture = _detach_texture(std.normal_texture, seen)
		if std.roughness_texture != null:
			std.roughness_texture = _detach_texture(std.roughness_texture, seen)
		if std.metallic_texture != null:
			std.metallic_texture = _detach_texture(std.metallic_texture, seen)
		if std.emission_texture != null:
			std.emission_texture = _detach_texture(std.emission_texture, seen)
	elif detached is ArrayMesh:
		var am := detached as ArrayMesh
		for s in range(am.get_surface_count()):
			var mat := am.surface_get_material(s)
			if mat != null:
				am.surface_set_material(s, _detach_resource(mat, seen) as Material)
	return detached


func _detach_texture(tex: Texture2D, seen: Dictionary) -> Texture2D:
	if tex == null:
		return null
	var id := tex.get_instance_id()
	if seen.has(id):
		return seen[id] as Texture2D
	if tex.resource_path == "":
		seen[id] = tex
		return tex
	var img := tex.get_image()
	if img != null and not img.is_empty():
		var embedded := ImageTexture.create_from_image(img)
		seen[id] = embedded
		return embedded
	var dup := tex.duplicate(false) as Texture2D
	dup.resource_path = ""
	seen[id] = dup
	return dup


func _validate_tscn(path: String, animations: int) -> String:
	var text := FileAccess.get_file_as_string(path)
	if not text.lstrip(" \t\r\n").begins_with("[gd_scene"):
		return "The exported .tscn file is not a valid Godot scene."
	var loaded: Resource = ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
	if not (loaded is PackedScene):
		return "The exported .tscn scene could not be read back."
	var generated: Node = (loaded as PackedScene).instantiate()
	if generated == null:
		return "The exported .tscn produced no scene."
	var nodes := _count_nodes(generated)
	var failure := ""
	if nodes <= 0:
		failure = "The exported .tscn produced an empty scene."
	elif animations > 0:
		var player := _find_animation_player(generated)
		if player == null or player.get_animation_list().is_empty():
			failure = "The exported .tscn animation could not be read back."
	generated.free()
	return failure


func _validate_glb(path: String, animations: int) -> String:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() < 12 or bytes.slice(0, 4).get_string_from_utf8() != "glTF":
		return "The exported file is not a GLB."
	if bytes.decode_u32(4) != 2:
		return "The exported GLB is not version 2."
	if bytes.decode_u32(8) != bytes.size():
		return "The exported GLB length does not match the declared length."
	return _round_trip_validate(path, animations, "GLB")


## Godot writes external glTF buffers as `<stem>0.bin`. Rename them to the
## document stem so a bundle is predictable (`scene.gltf` + `scene.bin`) and
## rewrite the buffer URIs in the JSON. Multiple buffers get `_1`, `_2` suffixes.
func _normalize_gltf_buffers(path: String) -> String:
	var text := FileAccess.get_file_as_string(path)
	if text.strip_edges() == "":
		return "The exported glTF file is empty."
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return "The exported glTF is not valid JSON."
	var root_json := parsed as Dictionary
	var buffers: Variant = root_json.get("buffers", [])
	if not (buffers is Array):
		return ""
	var base_dir := path.get_base_dir()
	var stem := path.get_file().get_basename()
	var external: Array[Dictionary] = []
	for buf in buffers:
		if not (buf is Dictionary):
			continue
		var entry := buf as Dictionary
		var uri := str(entry.get("uri", ""))
		if uri != "" and not uri.begins_with("data:"):
			external.append(entry)
	for index in range(external.size()):
		var entry := external[index]
		var uri := str(entry.get("uri", ""))
		var desired := stem + (".bin" if external.size() == 1 else "_%d.bin" % index)
		var source := base_dir.path_join(uri)
		var target := base_dir.path_join(desired)
		if uri != desired:
			if not FileAccess.file_exists(source):
				return "The exported glTF binary buffer is missing."
			_remove_if_exists(target)
			if DirAccess.rename_absolute(source, target) != OK:
				return "The glTF companion buffer could not be renamed."
		entry["uri"] = desired
	if external.is_empty():
		return ""
	var out := FileAccess.open(path, FileAccess.WRITE)
	if out == null:
		return "The exported glTF could not be updated."
	out.store_string(JSON.stringify(root_json, "  "))
	out.close()
	return ""


func _remove_gltf_files(path: String) -> void:
	var base_dir := path.get_base_dir()
	for uri in _gltf_external_buffers(path):
		_remove_if_exists(base_dir.path_join(uri))
	_remove_if_exists(path)
	_remove_if_exists(path.get_basename() + ".bin")


func _gltf_external_buffers(path: String) -> PackedStringArray:
	var result := PackedStringArray()
	if not FileAccess.file_exists(path):
		return result
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		return result
	var buffers: Variant = (parsed as Dictionary).get("buffers", [])
	if not (buffers is Array):
		return result
	for buf in buffers:
		if buf is Dictionary:
			var uri := str((buf as Dictionary).get("uri", ""))
			if uri != "" and not uri.begins_with("data:"):
				result.append(uri)
	return result


func _validate_gltf(path: String, animations: int) -> String:
	var text := FileAccess.get_file_as_string(path)
	if text.strip_edges() == "":
		return "The exported glTF file is empty."
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		return "The exported glTF is not valid JSON."
	var root_json := parsed as Dictionary
	var asset: Variant = root_json.get("asset", {})
	if not (asset is Dictionary) or str((asset as Dictionary).get("version", "")) != "2.0":
		return "The exported glTF asset header is not version 2.0."
	var base_dir := path.get_base_dir()
	var buffers: Variant = root_json.get("buffers", [])
	if buffers is Array:
		for buf in buffers:
			if not (buf is Dictionary):
				continue
			var uri := str((buf as Dictionary).get("uri", ""))
			if uri != "" and not uri.begins_with("data:"):
				var bin_path := base_dir.path_join(uri)
				if not FileAccess.file_exists(bin_path):
					return "The exported glTF binary buffer is missing."
	return _round_trip_validate(path, animations, "glTF")


func _round_trip_validate(path: String, animations: int, label: String) -> String:
	var state := GLTFState.new()
	var gltf := GLTFDocument.new()
	var err: int = gltf.append_from_file(path, state)
	if err != OK:
		return "The exported %s could not be read back." % label
	var generated: Node = gltf.generate_scene(state)
	if generated == null:
		return "The exported %s produced no scene." % label
	var nodes := _count_nodes(generated)
	var failure := ""
	if nodes <= 0:
		failure = "The exported %s produced an empty scene." % label
	elif animations > 0:
		var player := _find_animation_player(generated)
		if player == null or player.get_animation_list().is_empty():
			failure = "The exported animation could not be read back."
	generated.free()
	return failure


func _gltf_bundle_bytes(path: String) -> int:
	var total := FileAccess.get_file_as_bytes(path).size()
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary:
		var base_dir := path.get_base_dir()
		var buffers: Variant = (parsed as Dictionary).get("buffers", [])
		if buffers is Array:
			for buf in buffers:
				if buf is Dictionary:
					var uri := str((buf as Dictionary).get("uri", ""))
					if uri != "" and not uri.begins_with("data:"):
						var bin_path := base_dir.path_join(uri)
						if FileAccess.file_exists(bin_path):
							total += FileAccess.get_file_as_bytes(bin_path).size()
	return total


func _find_animation_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for child in node.get_children():
		var found := _find_animation_player(child)
		if found != null:
			return found
	return null


func _count_nodes(node: Node) -> int:
	var count := 1
	for child in node.get_children():
		count += _count_nodes(child)
	return count


func _count_meshes(node: Node) -> int:
	var count := 1 if node is MeshInstance3D and (node as MeshInstance3D).mesh != null else 0
	for child in node.get_children():
		count += _count_meshes(child)
	return count
