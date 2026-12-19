extends Node
## Internal project storage for Prodot Studio.
##
## A project is a directory under `user://projects/<id>/` containing a
## `project.json` document and, optionally, a `models/` folder. Nothing is
## written to shared storage unless the user explicitly exports something.
## The store is autoloaded as `Store`.

signal recents_changed

const ROOT := "user://projects"
const RECENT_FILE := "user://recent_projects.json"
const PROJECT_FILE := "project.json"
const MAX_RECENTS := 12
const GLTF_MISSING := "This .gltf references files that are not next to it. Move the .gltf, its .bin and its textures into one folder, or export a .glb."
const GLTF_ESCAPE := "This .gltf references a file outside its folder. Export it as a .glb or keep every file in one folder."
const SKY_HDRI_EXTENSIONS := ["hdr", "exr", "png", "jpg", "jpeg", "webp"]
const TEXTURE_EXTENSIONS := ["png", "jpg", "jpeg", "webp"]
const FileSniff = preload("res://src/core/file_sniff.gd")
const ObjImporterScript = preload("res://src/core/obj_importer.gd")
## Copy granularity for imports: big enough that a 50 MB file is a dozen
## writes, small enough that progress moves and memory stays flat.
const COPY_CHUNK := 4 * 1024 * 1024
## Bytes read up front to recognise a model; the rest is streamed.
const SNIFF_BYTES := 4096
## Rough parse throughput used only to pace the progress bar (MB/s).
const PARSE_MB_PER_SECOND := 12.0
const MAX_STASHED := 4
## Meshes above this many triangles get automatic LODs on import, so a dense
## model far from the camera or small on screen draws a fraction of them.
const LOD_MIN_TRIANGLES := 20000

var _recents: Array = []
## Scenes parsed during import (or a parallel pre-parse on project open),
## keyed by the absolute model path, waiting for the document to claim them so
## a model is parsed once instead of twice.
var _parsed_lock := Mutex.new()
var _parsed: Dictionary = {}
var _parsed_order: Array[String] = []

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ROOT)
	_migrate_legacy_user_dir()
	_load_recents()


func _migrate_legacy_user_dir() -> void:
	# Desktop custom user dir changed from KinemaStudio -> ProdotStudio.
	# If ProdotStudio has no projects yet and sibling KinemaStudio does,
	# copy projects and recents over non-destructively once.
	var user_dir := ProjectSettings.globalize_path("user://").simplify_path()
	if user_dir.get_file() != "ProdotStudio":
		return
	var legacy_dir := user_dir.get_base_dir().path_join("KinemaStudio")
	var legacy_projects := legacy_dir.path_join("projects")
	if not DirAccess.dir_exists_absolute(legacy_projects):
		return
	var current_projects := ProjectSettings.globalize_path(ROOT)
	var cur_d := DirAccess.open(current_projects)
	if cur_d != null:
		cur_d.list_dir_begin()
		var first_entry := cur_d.get_next()
		while first_entry.begins_with("."):
			first_entry = cur_d.get_next()
		cur_d.list_dir_end()
		if first_entry != "":
			return
	_copy_dir_recursive(legacy_projects, current_projects)
	var legacy_recents := legacy_dir.path_join("recent_projects.json")
	var cur_recents := ProjectSettings.globalize_path(RECENT_FILE)
	if FileAccess.file_exists(legacy_recents) and not FileAccess.file_exists(cur_recents):
		var bytes := FileAccess.get_file_as_bytes(legacy_recents)
		if not bytes.is_empty():
			var f := FileAccess.open(cur_recents, FileAccess.WRITE)
			if f != null:
				f.store_buffer(bytes)
				f.close()


func _copy_dir_recursive(src: String, dst: String) -> void:
	DirAccess.make_dir_recursive_absolute(dst)
	var d := DirAccess.open(src)
	if d == null:
		return
	d.list_dir_begin()
	var name := d.get_next()
	while name != "":
		if not name.begins_with("."):
			var s_path := src.path_join(name)
			var d_path := dst.path_join(name)
			if d.current_is_dir():
				_copy_dir_recursive(s_path, d_path)
			else:
				var data := FileAccess.get_file_as_bytes(s_path)
				var out := FileAccess.open(d_path, FileAccess.WRITE)
				if out != null:
					out.store_buffer(data)
					out.close()
		name = d.get_next()
	d.list_dir_end()

# -------------------------------------------------------------------------
# Project records
# -------------------------------------------------------------------------

func create_record(title: String) -> Dictionary:
	var clean := title.strip_edges()
	if clean == "":
		clean = "Untitled Project"
	var id := _unique_id(clean)
	var path := ROOT.path_join(id)
	var err := DirAccess.make_dir_recursive_absolute(path)
	if err != OK:
		push_error("Prodot Studio: could not create project directory at %s (error %d)." % [path, err])
		return {}
	return {
		"id": id,
		"title": clean,
		"path": path,
		"modified": Time.get_unix_time_from_system(),
	}

func save_project(doc) -> bool:
	if doc == null or not is_instance_valid(doc):
		return false
	if doc.project_id == "":
		doc.project_id = _unique_id(doc.title)
	if doc.project_dir == "":
		doc.project_dir = ROOT.path_join(doc.project_id)
	DirAccess.make_dir_recursive_absolute(doc.project_dir)

	var data: Dictionary = doc.to_data()
	var path: String = doc.project_dir.path_join(PROJECT_FILE)
	var err := _write_json(path, data)
	if err != OK:
		push_error("Prodot Studio: failed to save project (error %d)." % err)
		return false

	doc.mark_saved()
	_touch_recent(doc)
	return true

func load_project(id: String) -> Dictionary:
	var meta := find_meta(id)
	if meta.is_empty():
		return {}
	var path: String = str(meta.get("path", ""))
	var project_path := path.path_join(PROJECT_FILE)
	if not FileAccess.file_exists(project_path):
		# An interrupted save can leave only the moved-aside copy or the fully
		# written temp file. Recover whichever exists instead of losing the
		# project.
		for candidate in [project_path + ".bak", project_path + ".tmp"]:
			if FileAccess.file_exists(candidate) and JSON.parse_string(FileAccess.get_file_as_string(candidate)) is Dictionary:
				DirAccess.rename_absolute(candidate, project_path)
				break
	var f := FileAccess.open(project_path, FileAccess.READ)
	if f == null:
		return {}
	var text := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(text)
	if not parsed is Dictionary:
		push_warning("Prodot Studio: project file is not valid JSON: %s" % project_path)
		return {}
	meta["title"] = str(parsed.get("title", meta.get("title", "Untitled")))
	return {"meta": meta, "data": parsed}

func find_meta(id: String) -> Dictionary:
	for entry in _recents:
		if str(entry.get("id", "")) == id:
			var meta: Dictionary = entry.duplicate(true)
			if meta.get("path", "") == "":
				meta["path"] = ROOT.path_join(id)
			return meta
	var path := ROOT.path_join(id)
	if not FileAccess.file_exists(path.path_join(PROJECT_FILE)):
		return {}
	return {
		"id": id,
		"title": "Untitled",
		"path": path,
		"modified": 0.0,
	}

func recent_projects() -> Array:
	return _recents.duplicate(true)

func rename_project(id: String, new_title: String) -> bool:
	var clean := new_title.strip_edges()
	if clean == "":
		return false
	var meta := find_meta(id)
	if meta.is_empty():
		return false
	var loaded := load_project(id)
	if loaded.is_empty():
		return false
	var data: Dictionary = loaded["data"]
	data["title"] = clean
	var err := _write_json(str(meta["path"]).path_join(PROJECT_FILE), data)
	if err != OK:
		return false
	for entry in _recents:
		if str(entry.get("id", "")) == id:
			entry["title"] = clean
			entry["modified"] = Time.get_unix_time_from_system()
	_save_recents()
	recents_changed.emit()
	return true

func delete_project(id: String) -> bool:
	var meta := find_meta(id)
	if meta.is_empty():
		return false
	var path := str(meta.get("path", ""))
	if not path.begins_with(ROOT + "/"):
		return false
	_remove_dir_recursive(path)
	var before := _recents.size()
	for i in range(_recents.size() - 1, -1, -1):
		if str(_recents[i].get("id", "")) == id:
			_recents.remove_at(i)
	_save_recents()
	if _recents.size() != before:
		recents_changed.emit()
	return true

# -------------------------------------------------------------------------
# Imported models
# -------------------------------------------------------------------------

## Imports a model into `project_dir/models`. Safe to run on a worker thread
## (see ImportJob): it only touches files and detached nodes. `job` (optional)
## receives progress reports and can cancel during the copy.
##
## GLB and FBX are streamed into the project in COPY_CHUNK pieces (no whole
## file in memory, no temp copy) and parsed exactly once, from the project
## copy; the parsed scene is stashed for `Document._build_import_visual`.
func import_model(uri: String, project_dir: String, fallback_name: String = "Model", job = null) -> Dictionary:
	if OS.get_thread_caller_id() == OS.get_main_thread_id():
		Diag.event("import", "model", {"uri": uri.get_file().substr(0, 80)})
	if uri == "" or project_dir == "":
		return {"ok": false, "error": "No destination project is open."}
	var source := FileAccess.open(uri, FileAccess.READ)
	if source == null:
		return {"ok": false, "error": "This file could not be read. Try selecting it again."}
	var length := source.get_length()
	var head := source.get_buffer(mini(length, SNIFF_BYTES))
	source.close()
	if length <= 0 or head.is_empty():
		return {"ok": false, "error": "The selected file is empty."}
	_job_report(job, "Reading file", 0.02)

	var kind := _detect_model_kind(uri, head)
	if kind == "glb" or kind == "fbx":
		return _import_streamed(uri, length, kind, project_dir, fallback_name, job)
	if kind == "":
		return {"ok": false, "error": "Prodot Studio imports glTF (.glb/.gltf), FBX (.fbx), Godot Scene (.tscn/.scn) and Wavefront OBJ (.obj) models."}
	# Text formats need their whole body (references are rewritten).
	_job_report(job, "Reading file", 0.05, 0.2, maxf(0.5, float(length) / 1048576.0 / 60.0))
	var bytes := _read_uri_bytes(uri)
	if bytes.is_empty():
		return {"ok": false, "error": "This file could not be read. Try selecting it again."}
	if _job_cancelled(job):
		return _cancelled_result()
	var result: Dictionary
	if kind == "tscn" or kind == "scn":
		result = _import_tscn(uri, bytes, project_dir, fallback_name, kind)
	elif kind == "obj":
		result = _import_obj(uri, bytes, project_dir, fallback_name, job)
	else:
		result = _import_gltf(uri, bytes, project_dir, fallback_name, job)
	_job_report(job, "Done", 1.0)
	return result


func _import_streamed(uri: String, length: int, kind: String, project_dir: String, fallback_name: String, job) -> Dictionary:
	if kind == "fbx" and (not ClassDB.class_exists(&"FBXDocument") or not ClassDB.class_exists(&"FBXState")):
		return {"ok": false, "error": "FBX runtime support (ufbx) is not available in this Godot build."}
	var base_name := _display_name_for(uri, fallback_name)
	var models_dir := project_dir.path_join("models")
	DirAccess.make_dir_recursive_absolute(models_dir)
	var safe_base := _safe_slug(base_name, "model")
	var file_name := safe_base + "." + kind
	var counter := 2
	while FileAccess.file_exists(models_dir.path_join(file_name)):
		file_name = "%s-%d.%s" % [safe_base, counter, kind]
		counter += 1
	var dest_path := models_dir.path_join(file_name)
	var copy_error := _stream_copy(uri, dest_path, length, job, 0.05, 0.35)
	if copy_error == ERR_SKIP:
		DirAccess.remove_absolute(dest_path)
		return _cancelled_result()
	if copy_error != OK:
		DirAccess.remove_absolute(dest_path)
		return {"ok": false, "error": "Prodot Studio could not copy the model into this project." if kind == "glb" \
			else "Prodot Studio could not copy the FBX model into this project."}

	# One parse, from the project copy. FBX resolves external textures from
	# the folder the user picked.
	var mb := float(length) / 1048576.0
	_job_report(job, "Parsing model", 0.36, 0.92, maxf(0.6, mb / PARSE_MB_PER_SECOND))
	var node := parse_model_file(dest_path, uri.get_base_dir() if kind == "fbx" else "")
	if node == null:
		DirAccess.remove_absolute(dest_path)
		if kind == "fbx":
			return {"ok": false, "error": "The FBX model could not be parsed. Verify that it is a valid binary or ASCII FBX file."}
		return {
			"ok": false,
			"error": "The model could not be parsed. If this is a .gltf with external buffers or textures, export it as a .glb and try again.",
		}
	if _job_cancelled(job):
		node.free()
		DirAccess.remove_absolute(dest_path)
		return _cancelled_result()
	_job_report(job, "Preparing scene", 0.93, 0.99, 0.5)
	stash_parsed(dest_path, node)
	return {
		"ok": true,
		"rel_path": "models".path_join(file_name),
		"name": base_name,
		"extension": kind,
		"bytes": length,
	}


## Streams `uri` into `dest` in COPY_CHUNK pieces. Returns OK, ERR_SKIP when
## cancelled, or a file error. Progress maps bytes onto [from, to].
func _stream_copy(uri: String, dest: String, length: int, job, from: float, to: float) -> int:
	var src := FileAccess.open(uri, FileAccess.READ)
	if src == null:
		return ERR_FILE_CANT_OPEN
	var out := FileAccess.open(dest, FileAccess.WRITE)
	if out == null:
		src.close()
		return ERR_FILE_CANT_WRITE
	var copied := 0
	var total := maxi(length, 1)
	while copied < length:
		if _job_cancelled(job):
			src.close()
			out.close()
			return ERR_SKIP
		var chunk := src.get_buffer(mini(COPY_CHUNK, length - copied))
		if chunk.is_empty():
			break
		out.store_buffer(chunk)
		copied += chunk.size()
		_job_report(job, "Copying into project", lerpf(from, to, float(copied) / float(total)))
	var err := out.get_error()
	src.close()
	out.close()
	if copied < length:
		return ERR_FILE_CORRUPT
	return err


## Parses a model file into a detached scene, by extension. Thread-safe for
## glb/gltf/fbx/obj; `.tscn/.scn` go through ResourceLoader.
func parse_model_file(path: String, source_dir: String = "", parallel_lods: bool = true) -> Node:
	var node := _parse_model_raw(path, source_dir)
	var ext := path.get_extension().to_lower()
	if node != null and ext != "tscn" and ext != "scn":
		add_mesh_lods(node, parallel_lods)
	return node


## Builds automatic LOD chains (meshoptimizer, the same simplifier the Godot
## editor uses on import) for dense meshes in a parsed scene. Runtime glTF,
## FBX and OBJ loading never generates LODs, so without this a 2M-triangle
## model is drawn at full density even as a speck on screen. Returns the
## number of meshes given LODs. Thread-safe on a detached scene.
func add_mesh_lods(root: Node, parallel: bool = true) -> int:
	if root == null:
		return 0
	# Unique dense meshes first (instances can share one mesh).
	var sources: Array[ArrayMesh] = []
	var users: Dictionary = {}
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var instance := mi as MeshInstance3D
		var mesh := instance.mesh as ArrayMesh
		if mesh == null or mesh.get_blend_shape_count() > 0:
			continue
		var key := mesh.get_instance_id()
		if not users.has(key):
			if not _mesh_wants_lods(mesh):
				users[key] = null
				continue
			users[key] = []
			sources.append(mesh)
		if users[key] != null:
			(users[key] as Array).append(instance)
	if sources.is_empty():
		return 0
	var results: Array = []
	results.resize(sources.size())
	var work := func(i: int) -> void:
		results[i] = _lodded_copy(sources[i])
	if parallel and sources.size() > 1:
		var task := WorkerThreadPool.add_group_task(work, sources.size(), -1, true, "Prodot mesh LODs")
		wait_group_pumping(task)
	else:
		for i in range(sources.size()):
			work.call(i)
	var count := 0
	for i in range(sources.size()):
		var lodded: ArrayMesh = results[i]
		if lodded == null:
			continue
		for instance in users[sources[i].get_instance_id()]:
			(instance as MeshInstance3D).mesh = lodded
		count += 1
	return count


## A copy of `mesh` with an automatic LOD chain, or null when it cannot get
## one. Pure resource work: safe on any thread.
static func _lodded_copy(mesh: ArrayMesh) -> ArrayMesh:
	var importer := ImporterMesh.from_mesh(mesh)
	if importer == null:
		return null
	importer.generate_lods(25.0, 60.0, [])
	var lodded := importer.get_mesh()
	if lodded == null or lodded.get_surface_count() != mesh.get_surface_count():
		return null
	lodded.resource_name = mesh.resource_name
	for i in range(mesh.get_surface_count()):
		if lodded.surface_get_material(i) == null and mesh.surface_get_material(i) != null:
			lodded.surface_set_material(i, mesh.surface_get_material(i))
	return lodded


static func _mesh_wants_lods(mesh: ArrayMesh) -> bool:
	var triangles := 0
	for i in range(mesh.get_surface_count()):
		if mesh.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES:
			return false
		var index_len := mesh.surface_get_array_index_len(i)
		triangles += (index_len if index_len > 0 else mesh.surface_get_array_len(i)) / 3
	return triangles >= LOD_MIN_TRIANGLES


func _parse_model_raw(path: String, source_dir: String = "") -> Node:
	if path == "" or not FileAccess.file_exists(path):
		return null
	var ext := path.get_extension().to_lower()
	if ext == "obj":
		return ObjImporterScript.new().build(path)
	if ext == "fbx":
		if not ClassDB.class_exists(&"FBXDocument") or not ClassDB.class_exists(&"FBXState"):
			return null
		var fbx: Variant = ClassDB.instantiate(&"FBXDocument")
		var fstate: Variant = ClassDB.instantiate(&"FBXState")
		if fbx == null or fstate == null:
			return null
		var ferr: int = fbx.append_from_file(path, fstate, 0, source_dir) if source_dir != "" \
			else fbx.append_from_file(path, fstate)
		if ferr != OK:
			return null
		return fbx.generate_scene(fstate)
	if ext == "tscn" or ext == "scn":
		var res: Resource = ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
		if res is PackedScene:
			return (res as PackedScene).instantiate()
		return null
	var gltf := GLTFDocument.new()
	var state := GLTFState.new()
	if gltf.append_from_file(path, state) != OK:
		return null
	return gltf.generate_scene(state)


## Parses several project models at once on the worker pool (project open
## with many imports). Results are stashed for the document to claim.
func preparse_models(paths: PackedStringArray) -> void:
	var todo := PackedStringArray()
	for p in paths:
		var key := _stash_key(p)
		if p.get_extension().to_lower() in ["tscn", "scn"]:
			continue
		_parsed_lock.lock()
		var have := _parsed.has(key)
		_parsed_lock.unlock()
		if not have and FileAccess.file_exists(p) and not todo.has(p):
			todo.append(p)
	if todo.size() < 2:
		return
	var task := WorkerThreadPool.add_group_task(func(i: int) -> void:
		var node := parse_model_file(todo[i], "", false)
		if node != null:
			stash_parsed(todo[i], node, todo.size() + MAX_STASHED)
	, todo.size(), -1, true, "Prodot model pre-parse")
	wait_group_pumping(task)


## Waits for a WorkerThreadPool group. On the main thread it keeps flushing
## the RenderingServer command queue while it waits: workers that create or
## read meshes and textures block until the main thread services the queue,
## so a plain wait there would deadlock.
func wait_group_pumping(task: int) -> void:
	if OS.get_thread_caller_id() == OS.get_main_thread_id():
		while not WorkerThreadPool.is_group_task_completed(task):
			RenderingServer.force_sync()
			OS.delay_usec(250)
	WorkerThreadPool.wait_for_group_task_completion(task)


func _stash_key(path: String) -> String:
	return ProjectSettings.globalize_path(path).simplify_path()


func stash_parsed(path: String, node: Node, keep: int = MAX_STASHED) -> void:
	if node == null:
		return
	var key := _stash_key(path)
	var evicted: Array = []
	_parsed_lock.lock()
	if _parsed.has(key):
		evicted.append(_parsed[key])
		_parsed_order.erase(key)
	_parsed[key] = node
	_parsed_order.append(key)
	while _parsed_order.size() > maxi(keep, 1):
		var old: String = _parsed_order.pop_front()
		evicted.append(_parsed[old])
		_parsed.erase(old)
	_parsed_lock.unlock()
	for n in evicted:
		if is_instance_valid(n):
			(n as Node).free()


## Hands over the scene parsed for `path`, or null. The caller owns it.
func take_parsed(path: String) -> Node:
	var key := _stash_key(path)
	_parsed_lock.lock()
	var node: Node = _parsed.get(key, null)
	if node != null:
		_parsed.erase(key)
		_parsed_order.erase(key)
	_parsed_lock.unlock()
	if node != null and not is_instance_valid(node):
		return null
	return node


func discard_parsed() -> void:
	_parsed_lock.lock()
	var nodes := _parsed.values()
	_parsed.clear()
	_parsed_order.clear()
	_parsed_lock.unlock()
	for n in nodes:
		if is_instance_valid(n):
			(n as Node).free()


func _job_report(job, stage: String, fraction: float, ceiling: float = -1.0, creep: float = 2.0) -> void:
	if job != null:
		job.report(stage, fraction, ceiling, creep)


func _job_cancelled(job) -> bool:
	return job != null and job.is_cancelled()


func _cancelled_result() -> Dictionary:
	return {"ok": false, "cancelled": true, "error": "Import cancelled."}

# -------------------------------------------------------------------------
# glTF with external buffers and textures
# -------------------------------------------------------------------------

func _import_gltf(uri: String, bytes: PackedByteArray, project_dir: String, fallback_name: String, job = null) -> Dictionary:
	var parse_error := {
		"ok": false,
		"error": "The model could not be parsed. If this is a .gltf with external buffers or textures, export it as a .glb and try again.",
	}
	var parsed: Variant = JSON.parse_string(bytes.get_string_from_utf8())
	if not parsed is Dictionary:
		return parse_error
	var references := _gltf_references(parsed as Dictionary, uri.get_base_dir())
	if str(references.get("error", "")) != "":
		return {"ok": false, "error": str(references["error"])}
	var external: Array = references.get("files", [])
	for reference in external:
		if not _file_readable(str(reference.get("source", ""))):
			return {"ok": false, "error": GLTF_MISSING}

	# Parse from the source folder so relative .bin and image URIs resolve.
	# This is the only parse: the scene is stashed for the document.
	_job_report(job, "Parsing model", 0.25, 0.8, maxf(0.6, float(bytes.size()) / 1048576.0 / PARSE_MB_PER_SECOND))
	var gltf := GLTFDocument.new()
	var state := GLTFState.new()
	var node: Node = null
	if gltf.append_from_buffer(bytes, uri, state) == OK:
		node = gltf.generate_scene(state)
	if node == null:
		return parse_error
	add_mesh_lods(node)
	_job_report(job, "Copying into project", 0.82, 0.98, 1.0)

	var models_dir := project_dir.path_join("models")
	DirAccess.make_dir_recursive_absolute(models_dir)
	var base_name := _display_name_for(uri, fallback_name)
	var folder_name := _unique_dir_name(models_dir, _safe_slug(base_name, "model"))
	var folder := models_dir.path_join(folder_name)
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		return {"ok": false, "error": "Prodot Studio could not create a folder for this model."}

	var file_name := _safe_file_name(_uri_file_name(uri), _safe_slug(base_name, "model") + ".gltf")
	if file_name.get_extension().to_lower() != "gltf":
		file_name += ".gltf"
	if not _write_bytes(folder.path_join(file_name), bytes):
		node.free()
		_remove_dir_recursive(folder)
		return {"ok": false, "error": "Prodot Studio could not copy the model into this project."}

	for reference in external:
		var relative := str(reference.get("relative", ""))
		var target := folder.path_join(relative).simplify_path()
		if target != folder.simplify_path() and not target.begins_with(folder.simplify_path() + "/"):
			node.free()
			_remove_dir_recursive(folder)
			return {"ok": false, "error": GLTF_ESCAPE}
		DirAccess.make_dir_recursive_absolute(target.get_base_dir())
		var source := str(reference.get("source", ""))
		if not _file_readable(source):
			node.free()
			_remove_dir_recursive(folder)
			return {"ok": false, "error": GLTF_MISSING}
		var src_len := _file_length(source)
		if _stream_copy(source, target, src_len, null, 0.0, 0.0) != OK:
			node.free()
			_remove_dir_recursive(folder)
			return {"ok": false, "error": "Prodot Studio could not copy the model into this project."}

	stash_parsed(folder.path_join(file_name), node)
	return {
		"ok": true,
		"rel_path": "models".path_join(folder_name).path_join(file_name),
		"name": base_name,
		"extension": "gltf",
	}


func _gltf_references(data: Dictionary, source_dir: String) -> Dictionary:
	var files: Array = []
	var seen: Dictionary = {}
	for group in ["buffers", "images"]:
		for entry in data.get(group, []):
			if not entry is Dictionary:
				continue
			var raw := str((entry as Dictionary).get("uri", "")).strip_edges()
			if raw == "" or raw.begins_with("data:"):
				continue
			var clean := raw.replace("\\", "/")
			if clean.contains("://") or clean.is_absolute_path() or clean.begins_with("/") \
					or (clean.length() > 1 and clean[1] == ":"):
				return {"error": GLTF_ESCAPE}
			var simplified := clean.uri_decode().simplify_path()
			if simplified == ".." or simplified.begins_with("../"):
				return {"error": GLTF_ESCAPE}
			if seen.has(simplified):
				continue
			seen[simplified] = true
			files.append({
				"relative": simplified,
				"source": source_dir.path_join(simplified),
			})
	return {"files": files}


# -------------------------------------------------------------------------
# Wavefront OBJ
# -------------------------------------------------------------------------
# OBJ is not importable through ResourceLoader in an exported build,
# because Godot's OBJ importer exists only in the editor. The runtime parser in
# obj_importer.gd reads the mesh; this function copies the OBJ, its MTL files
# and diffuse textures into the project and rewrites the relative references so
# the model keeps working after the source folder is gone.
func _import_obj(uri: String, bytes: PackedByteArray, project_dir: String, fallback_name: String, job = null) -> Dictionary:
	var text := bytes.get_string_from_utf8()
	if not _looks_like_obj(text):
		return {"ok": false, "error": "This does not look like a Wavefront OBJ file."}

	var models_dir := project_dir.path_join("models")
	DirAccess.make_dir_recursive_absolute(models_dir)
	var safe_base := _safe_slug(fallback_name, "model")
	var folder_name := _unique_dir_name(models_dir, safe_base)
	var folder := models_dir.path_join(folder_name)
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		return {"ok": false, "error": "Prodot Studio could not create a folder for this model."}

	var warnings := 0
	var libraries := _obj_mtl_libraries(text)
	if not libraries.is_empty():
		DirAccess.make_dir_recursive_absolute(folder.path_join("materials"))
		DirAccess.make_dir_recursive_absolute(folder.path_join("textures"))
		var mappings := {}
		for raw_library in libraries:
			var chosen := ""
			var source_uri := ""
			for candidate in _reference_candidates(raw_library):
				source_uri = _resolve_sibling_uri(uri, candidate)
				if source_uri != "":
					chosen = candidate
					break
			if source_uri == "":
				warnings += 1
				continue
			var library_bytes := _read_uri_bytes(source_uri)
			if library_bytes.is_empty():
				warnings += 1
				continue
			var library_name := _safe_file_name(chosen.get_file(), "material.mtl")
			if library_name.get_extension().to_lower() != "mtl":
				library_name += ".mtl"
			library_name = _unique_name_in(folder.path_join("materials"), library_name)
			var texture_memo := {}
			var material_text := _rewrite_mtl_textures(
				library_bytes.get_string_from_utf8(), source_uri, folder.path_join("textures"), texture_memo
			)
			var material_path := folder.path_join("materials").path_join(library_name)
			if not _write_text(material_path, material_text):
				warnings += 1
				continue
			warnings += int(texture_memo.get("__missing", 0))
			mappings[chosen] = "materials/" + library_name
		if not mappings.is_empty():
			text = _rewrite_obj_libraries(text, mappings)

	var obj_name := _safe_file_name(_uri_file_name(uri), safe_base + ".obj")
	if obj_name.get_extension().to_lower() != "obj":
		obj_name = safe_base + ".obj"
	if not _write_text(folder.path_join(obj_name), text):
		_remove_dir_recursive(folder)
		return {"ok": false, "error": "Prodot Studio could not write the OBJ into this project."}
	# Parse once here (with progress) so spawning the object reuses it.
	_job_report(job, "Parsing model", 0.3, 0.95, maxf(0.6, float(bytes.size()) / 1048576.0 / 3.0))
	var parsed := ObjImporterScript.new().build(folder.path_join(obj_name), job)
	if parsed != null:
		add_mesh_lods(parsed)
		stash_parsed(folder.path_join(obj_name), parsed)

	var result := {
		"ok": true,
		"rel_path": "models".path_join(folder_name).path_join(obj_name),
		"name": _display_name_for(uri, fallback_name),
		"extension": "obj",
	}
	if warnings > 0:
		result["warning"] = "Imported, but some MTL or texture files could not be read. Default materials were used."
	return result

func _detect_model_kind(uri: String, bytes: PackedByteArray) -> String:
	if bytes.size() >= 4 and bytes[0] == 0x67 and bytes[1] == 0x6C and bytes[2] == 0x54 and bytes[3] == 0x46:
		return "glb"
	var extension := _uri_file_name(uri).get_extension().to_lower()
	if extension == "fbx" or (bytes.size() >= 18 and bytes.slice(0, 18).get_string_from_ascii() == "Kaydara FBX Binary"):
		return "fbx"
	var head := bytes.slice(0, mini(bytes.size(), 512)).get_string_from_utf8().strip_edges()
	var text_head := bytes.slice(0, mini(bytes.size(), 4096)).get_string_from_utf8()
	if head.begins_with("; FBX ") or text_head.contains("FBXHeaderExtension:"):
		return "fbx"
	if extension == "tscn" or head.begins_with("[gd_scene"):
		return "tscn"
	if extension == "scn":
		return "scn"
	if extension == "obj":
		return "obj"
	if extension == "gltf" or head.begins_with("{"):
		return "gltf"
	if head.begins_with("v ") or head.begins_with("mtllib ") or head.begins_with("#"):
		return "obj"
	if text_head.contains("\nv ") or text_head.contains("\nf "):
		return "obj"
	return ""


# -------------------------------------------------------------------------
# Godot native scene (.tscn / .scn)
# -------------------------------------------------------------------------

func _import_tscn(uri: String, bytes: PackedByteArray, project_dir: String, fallback_name: String, ext: String = "tscn") -> Dictionary:
	var base_name := _display_name_for(uri, fallback_name)
	var models_dir := project_dir.path_join("models")
	DirAccess.make_dir_recursive_absolute(models_dir)
	var safe_base := _safe_slug(base_name, "scene")
	var folder_name := _unique_dir_name(models_dir, safe_base)
	var folder := models_dir.path_join(folder_name)
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		return {"ok": false, "error": "Prodot Studio could not create a folder for this scene."}

	var warnings := 0
	var file_name := _safe_file_name(_uri_file_name(uri), safe_base + "." + ext)
	if file_name.get_extension().to_lower() != ext:
		file_name += "." + ext
	var dest_path := folder.path_join(file_name)

	if ext == "tscn":
		var text := bytes.get_string_from_utf8()
		if not text.lstrip(" \t\r\n").begins_with("[gd_scene"):
			_remove_dir_recursive(folder)
			return {"ok": false, "error": "This does not look like a Godot .tscn scene file."}
		var rewritten := _rewrite_tscn_dependencies(text, uri, folder)
		warnings = int(rewritten.get("warnings", 0))
		if not _write_text(dest_path, str(rewritten.get("text", text))):
			_remove_dir_recursive(folder)
			return {"ok": false, "error": "Prodot Studio could not write the .tscn scene into this project."}
	else:
		if not _write_bytes(dest_path, bytes):
			_remove_dir_recursive(folder)
			return {"ok": false, "error": "Prodot Studio could not copy the .scn scene into this project."}

	var loaded: Resource = ResourceLoader.load(dest_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
	if not (loaded is PackedScene):
		_remove_dir_recursive(folder)
		return {"ok": false, "error": "The Godot scene could not be loaded. Check that any external resources are in the same folder or embedded."}
	var inst: Node = (loaded as PackedScene).instantiate()
	if inst == null:
		_remove_dir_recursive(folder)
		return {"ok": false, "error": "The Godot scene could not be instantiated."}
	var has_3d := _subtree_has_node3d(inst)
	inst.free()
	if not has_3d:
		_remove_dir_recursive(folder)
		return {"ok": false, "error": "This .tscn scene has no 3D nodes to import."}

	var result := {
		"ok": true,
		"rel_path": "models".path_join(folder_name).path_join(file_name),
		"name": base_name,
		"extension": ext,
	}
	if warnings > 0:
		result["warning"] = "Imported, but some external scripts or missing dependencies were stripped."
	return result


func _subtree_has_node3d(node: Node) -> bool:
	if node is Node3D:
		return true
	for child in node.get_children():
		if _subtree_has_node3d(child):
			return true
	return false


func _rewrite_tscn_dependencies(text: String, source_uri: String, dest_folder: String) -> Dictionary:
	var warnings := 0
	var stripped_ids: Dictionary = {}
	var copied_map: Dictionary = {}
	var out_lines := PackedStringArray()
	var lines := text.split("\n")
	for raw_line in lines:
		var line := raw_line.rstrip("\r")
		var trimmed := line.strip_edges()
		if trimmed.begins_with("[ext_resource "):
			var res_type := _tscn_attr(trimmed, "type")
			var res_path := _tscn_attr(trimmed, "path")
			var res_id := _tscn_attr(trimmed, "id")
			if res_type == "Script":
				if res_path.begins_with("res://") and ResourceLoader.exists(res_path):
					out_lines.append(line)
				else:
					stripped_ids[res_id] = true
					warnings += 1
				continue
			if res_path != "" and not (res_path.begins_with("res://") and ResourceLoader.exists(res_path)):
				var resolved_source := _resolve_tscn_sibling(source_uri, res_path)
				if resolved_source != "":
					var rel_dest := str(copied_map.get(resolved_source, ""))
					if rel_dest == "":
						var deps_dir := dest_folder.path_join("deps")
						DirAccess.make_dir_recursive_absolute(deps_dir)
						var dep_name := _unique_name_in(deps_dir, _safe_file_name(resolved_source.get_file(), "resource.bin"))
						var dep_bytes := _read_uri_bytes(resolved_source)
						if not dep_bytes.is_empty() and _write_bytes(deps_dir.path_join(dep_name), dep_bytes):
							rel_dest = "deps/" + dep_name
							copied_map[resolved_source] = rel_dest
					if rel_dest != "":
						line = line.replace('path="' + res_path + '"', 'path="' + rel_dest + '"')
						var res_uid := _tscn_attr(trimmed, "uid")
						if res_uid != "":
							line = line.replace(' uid="' + res_uid + '"', "")
						out_lines.append(line)
						continue
				warnings += 1
		if not stripped_ids.is_empty() and trimmed.begins_with("script = ExtResource("):
			var drop := false
			for sid in stripped_ids.keys():
				if trimmed.contains('"' + str(sid) + '"') or trimmed.contains("(" + str(sid) + ")"):
					drop = true
					break
			if drop:
				continue
		out_lines.append(line)
	return {"text": "\n".join(out_lines), "warnings": warnings}


func _tscn_attr(line: String, attr: String) -> String:
	var needle := attr + '="'
	var pos := line.find(needle)
	if pos < 0:
		return ""
	var start := pos + needle.length()
	var end := line.find('"', start)
	if end < 0:
		return ""
	return line.substr(start, end - start)


func _resolve_tscn_sibling(source_uri: String, res_path: String) -> String:
	var cleaned := res_path.strip_edges().replace("\\", "/")
	if cleaned == "":
		return ""
	var candidates := []
	if cleaned.begins_with("res://"):
		var rel := cleaned.substr(6)
		candidates.append(source_uri.get_base_dir().path_join(rel))
		candidates.append(source_uri.get_base_dir().path_join(rel.get_file()))
	else:
		candidates.append(source_uri.get_base_dir().path_join(cleaned))
		candidates.append(source_uri.get_base_dir().path_join(cleaned.get_file()))
	for candidate in candidates:
		if _file_readable(candidate):
			return candidate
	return ""

func _looks_like_obj(text: String) -> bool:
	# Require both geometry and at least one face. A file that only starts with
	# '#' or contains vertices but no faces cannot produce a renderable mesh, so
	# reject it now instead of importing a placeholder object.
	# Native searches for a vertex and a face record at a line start;
	# splitting a 50 MB file into a million strings is the slow way.
	return _has_record(text, "v") and _has_record(text, "f")


func _has_record(text: String, tag: String) -> bool:
	for sep in [" ", "\t"]:
		if text.begins_with(tag + sep):
			return true
		for lead in ["\n", "\n ", "\n\t"]:
			if text.find(lead + tag + sep) >= 0:
				return true
	return false

func _uri_file_name(uri: String) -> String:
	return FileSniff.uri_file_name(uri)

func _safe_file_name(value: String, fallback: String) -> String:
	var name := value.get_file().strip_edges()
	if name == "" or name.begins_with("."):
		name = fallback
	for ch in ["\\", "/", ":", "\"", "*", "?", "<", ">", "|"]:
		name = name.replace(ch, "_")
	return name

func _unique_dir_name(parent: String, base: String) -> String:
	var name := base
	var counter := 2
	while DirAccess.dir_exists_absolute(parent.path_join(name)):
		name = "%s-%d" % [base, counter]
		counter += 1
	return name

func _unique_name_in(dir: String, file_name: String) -> String:
	var stem := file_name.get_basename()
	var extension := file_name.get_extension()
	var name := file_name
	var counter := 2
	while FileAccess.file_exists(dir.path_join(name)):
		name = "%s-%d.%s" % [stem, counter, extension] if extension != "" else "%s-%d" % [stem, counter]
		counter += 1
	return name

func _obj_mtl_libraries(text: String) -> Array:
	# Native find() hops between `mtllib` occurrences; the file is never
	# split into per-line strings.
	var libraries := []
	var seen := {}
	var pos := text.find("mtllib")
	while pos >= 0:
		var line_start := text.rfind("\n", pos) + 1 if pos > 0 else 0
		var nl := text.find("\n", pos)
		var line := text.substr(line_start, (text.length() if nl < 0 else nl) - line_start).strip_edges()
		if line.begins_with("mtllib"):
			var rest := line.substr(6).strip_edges()
			if rest != "" and not seen.has(rest):
				seen[rest] = true
				libraries.append(rest)
		if nl < 0:
			break
		pos = text.find("mtllib", nl)
	return libraries

func _reference_candidates(reference: String) -> Array:
	var cleaned := reference.strip_edges().trim_prefix("\"").trim_suffix("\"")
	var candidates := [cleaned]
	for token in cleaned.split(" ", false):
		if not candidates.has(token):
			candidates.append(token)
	# Allow "folder with spaces/file.mtl" by retrying every suffix.
	var tokens := cleaned.split(" ", false)
	for i in range(1, tokens.size()):
		var suffix := " ".join(tokens.slice(i))
		if not candidates.has(suffix):
			candidates.append(suffix)
	return candidates

func _resolve_sibling_uri(base_uri: String, reference: String) -> String:
	var cleaned := reference.strip_edges().trim_prefix("\"").trim_suffix("\"").replace("\\", "/")
	if cleaned == "":
		return ""
	var candidates := []
	if cleaned.is_absolute_path():
		candidates.append(cleaned)
	candidates.append(base_uri.get_base_dir().path_join(cleaned))
	candidates.append(base_uri.get_base_dir().path_join(cleaned.get_file()))
	for candidate in candidates:
		if _file_readable(candidate):
			return candidate
	for candidate in candidates:
		if _file_readable(candidate.uri_decode()):
			return candidate.uri_decode()
	return ""

func _file_readable(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	file.close()
	return true

func _file_length(uri: String) -> int:
	var file := FileAccess.open(uri, FileAccess.READ)
	if file == null:
		return 0
	var length := file.get_length()
	file.close()
	return length

func _read_uri_bytes(uri: String) -> PackedByteArray:
	var file := FileAccess.open(uri, FileAccess.READ)
	if file == null:
		return PackedByteArray()
	var bytes := file.get_buffer(file.get_length())
	file.close()
	return bytes

func _write_text(path: String, text: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	var error := file.get_error()
	file.close()
	return error == OK

func _rewrite_obj_libraries(text: String, mappings: Dictionary) -> String:
	# Only `mtllib` lines change; everything between them is copied as one
	# slice instead of being split into per-line strings.
	var parts := PackedStringArray()
	var pos := 0
	var cursor := 0
	var size := text.length()
	while pos < size:
		var nl := text.find("\n", pos)
		var stop := size if nl < 0 else nl
		var raw_line := text.substr(pos, stop - pos)
		var stripped := raw_line.strip_edges()
		if stripped.begins_with("mtllib"):
			parts.append(text.substr(cursor, pos - cursor))
			var rest := stripped.substr(6).strip_edges()
			if mappings.has(rest):
				parts.append("mtllib " + str(mappings[rest]))
			else:
				var replaced := PackedStringArray()
				for token in rest.split(" ", false):
					replaced.append(str(mappings.get(token, token)))
				parts.append("mtllib " + " ".join(replaced))
			cursor = stop
		pos = stop + 1
	parts.append(text.substr(cursor))
	return "".join(parts)

func _rewrite_mtl_textures(mtl_text: String, mtl_uri: String, texture_dir: String, memo: Dictionary) -> String:
	var missing := 0
	var output := PackedStringArray()
	for raw_line in mtl_text.split("\n"):
		var stripped := raw_line.strip_edges()
		if not stripped.begins_with("map_Kd"):
			output.append(raw_line)
			continue
		var reference := stripped.substr(6).strip_edges()
		var resolved := ""
		for candidate in _reference_candidates(reference):
			resolved = _resolve_sibling_uri(mtl_uri, candidate)
			if resolved != "":
				break
		if resolved == "":
			missing += 1
			output.append(raw_line)
			continue
		var destination := str(memo.get(resolved, ""))
		if destination == "":
			var texture_name := _safe_file_name(_uri_file_name(resolved), "texture.png")
			texture_name = _unique_name_in(texture_dir, texture_name)
			var texture_bytes := _read_uri_bytes(resolved)
			if texture_bytes.is_empty() or not _write_bytes(texture_dir.path_join(texture_name), texture_bytes):
				missing += 1
				output.append(raw_line)
				continue
			destination = "../textures/" + texture_name
			memo[resolved] = destination
		output.append("map_Kd " + destination)
	memo["__missing"] = missing
	return "\n".join(output)

func _write_bytes(path: String, bytes: PackedByteArray) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_buffer(bytes)
	var error := file.get_error()
	file.close()
	return error == OK

# -------------------------------------------------------------------------
# Imported textures
# -------------------------------------------------------------------------

func import_texture(uri: String, project_dir: String, fallback_name: String = "Texture", job = null) -> Dictionary:
	if project_dir == "":
		return {"ok": false, "error": "No destination project is open."}
	_job_report(job, "Reading image", 0.05, 0.3, 0.6)
	# Android picker URIs often carry no extension: detect the format from the
	# file's bytes and load through a correctly named local copy.
	var info := FileSniff.localize(uri, TEXTURE_EXTENSIONS, _safe_slug(fallback_name, "texture"))
	if not bool(info.get("ok", false)):
		if str(info.get("error", "")) == "This file could not be read.":
			return {"ok": false, "error": "This image could not be read."}
		return {"ok": false, "error": "Prodot Studio imports PNG, JPEG and WebP textures."}
	var result := _import_texture_local(str(info["path"]), str(info["name"]), str(info["ext"]), project_dir, fallback_name, job)
	FileSniff.release(info)
	_job_report(job, "Done", 1.0)
	return result


func _import_texture_local(uri: String, display_name: String, extension: String, project_dir: String, fallback_name: String, job = null) -> Dictionary:
	_job_report(job, "Decoding image", 0.3, 0.6, 1.0)
	var image: Image = Image.load_from_file(uri)
	if image == null or image.is_empty():
		return {"ok": false, "error": "This image could not be read."}
	_job_report(job, "Copying into project", 0.6, 0.95, 1.0)

	var textures_dir := project_dir.path_join("textures")
	DirAccess.make_dir_recursive_absolute(textures_dir)
	var slug := _safe_slug(fallback_name, "texture")
	var folder_name := _unique_dir_name(textures_dir, slug)
	var folder := textures_dir.path_join(folder_name)
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		return {"ok": false, "error": "Prodot Studio could not create a folder for this texture."}

	var width := image.get_width()
	var height := image.get_height()
	var largest := maxi(width, height)
	var stored_width := width
	var stored_height := height
	var resized_from := ""
	var destination := ""

	if largest <= 4096:
		var original := _safe_file_name(display_name + "." + extension, folder_name + "." + extension)
		var bytes := _read_uri_bytes(uri)
		if bytes.is_empty():
			_remove_dir_recursive(folder)
			return {"ok": false, "error": "This image could not be read."}
		destination = folder.path_join(original)
		if not _write_bytes(destination, bytes):
			if FileAccess.file_exists(destination):
				DirAccess.remove_absolute(destination)
			_remove_dir_recursive(folder)
			return {"ok": false, "error": "Prodot Studio could not copy the texture into this project."}
	else:
		var factor := 4096.0 / float(largest)
		stored_width = maxi(1, int(round(float(width) * factor)))
		stored_height = maxi(1, int(round(float(height) * factor)))
		var stored: Image = image.duplicate()
		stored.resize(stored_width, stored_height, Image.INTERPOLATE_BILINEAR)
		destination = folder.path_join(folder_name + ".png")
		var save_error := stored.save_png(destination)
		if save_error != OK or not FileAccess.file_exists(destination):
			if FileAccess.file_exists(destination):
				DirAccess.remove_absolute(destination)
			_remove_dir_recursive(folder)
			return {"ok": false, "error": "Prodot Studio could not save the resized texture."}
		resized_from = "%dx%d" % [width, height]

	return {
		"ok": true,
		"rel_path": "textures/" + folder_name + "/" + destination.get_file(),
		"width": stored_width,
		"height": stored_height,
		"resized_from": resized_from,
	}

# -------------------------------------------------------------------------
# Imported Sky HDRI
# -------------------------------------------------------------------------

func import_sky_hdri(uri: String, project_dir: String, fallback_name: String = "Sky", job = null) -> Dictionary:
	if project_dir == "":
		return {"ok": false, "error": "No destination project is open."}
	var length := _file_length(uri)
	var probe := FileAccess.open(uri, FileAccess.READ)
	if probe == null or length <= 0:
		return {"ok": false, "error": "This sky file could not be read."}
	# The format comes from the file's signature, not the URI: Android picker
	# URIs (content://…/document/msf%3A123) usually have no extension.
	var head := probe.get_buffer(mini(length, FileSniff.HEAD_BYTES))
	probe.close()
	var extension := FileSniff.resolve_extension(uri, head, SKY_HDRI_EXTENSIONS)
	if extension == "":
		return {"ok": false, "error": "This file looks like %s. Prodot Studio imports .hdr, .exr, .png, .jpg and .webp sky panoramas." % FileSniff.describe(uri, head)}

	var sky_dir := project_dir.path_join("sky")
	DirAccess.make_dir_recursive_absolute(sky_dir)
	var slug := _safe_slug(fallback_name, "sky")
	var base := FileSniff.display_base_name(uri, slug)
	var file_name := _safe_file_name(base + "." + extension, slug + "." + extension)
	file_name = _unique_name_in(sky_dir, file_name)
	var destination := sky_dir.path_join(file_name)
	var copy_error := _stream_copy(uri, destination, length, job, 0.02, 0.5)
	if copy_error != OK:
		if FileAccess.file_exists(destination):
			DirAccess.remove_absolute(destination)
		if copy_error == ERR_SKIP:
			return _cancelled_result()
		return {"ok": false, "error": "Prodot Studio could not copy the sky HDRI into this project."}

	_job_report(job, "Decoding panorama", 0.5, 0.97, maxf(0.8, float(length) / 1048576.0 / 25.0))
	var image := Image.load_from_file(destination)
	if image == null or image.is_empty():
		DirAccess.remove_absolute(destination)
		return {"ok": false, "error": "This HDRI/panorama image could not be decoded."}

	return {
		"ok": true,
		"rel_path": "sky/" + file_name,
		"name": file_name,
		"width": image.get_width(),
		"height": image.get_height(),
		"is_hdr": extension == "hdr" or extension == "exr",
	}

# -------------------------------------------------------------------------
# Recent list and filesystem helpers
# -------------------------------------------------------------------------

func _touch_recent(doc) -> void:
	var id: String = doc.project_id
	var entry := {
		"id": id,
		"title": doc.title,
		"path": doc.project_dir,
		"modified": Time.get_unix_time_from_system(),
		"objects": doc.objects.size(),
		"duration": doc.duration,
		"fps": doc.fps,
	}
	for i in range(_recents.size() - 1, -1, -1):
		if str(_recents[i].get("id", "")) == id:
			_recents.remove_at(i)
	_recents.push_front(entry)
	while _recents.size() > MAX_RECENTS:
		_recents.pop_back()
	_save_recents()
	recents_changed.emit()

func _load_recents() -> void:
	_recents.clear()
	if not FileAccess.file_exists(RECENT_FILE):
		return
	var f := FileAccess.open(RECENT_FILE, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if not parsed is Array:
		return
	var changed := false
	for raw in parsed:
		if not raw is Dictionary:
			changed = true
			continue
		var meta := raw as Dictionary
		var id := str(meta.get("id", ""))
		var path := str(meta.get("path", ""))
		if id == "" or path == "":
			changed = true
			continue
		if not FileAccess.file_exists(path.path_join(PROJECT_FILE)):
			changed = true
			continue
		_recents.append(meta)
	if changed:
		_save_recents()

func _save_recents() -> void:
	_write_json(RECENT_FILE, _recents)

func _write_json(path: String, data: Variant) -> Error:
	var text := JSON.stringify(data, "\t")
	var temp := path + ".tmp"
	var f := FileAccess.open(temp, FileAccess.WRITE)
	if f == null:
		return ERR_CANT_CREATE
	f.store_string(text)
	var err := f.get_error()
	f.close()
	if err != OK:
		DirAccess.remove_absolute(temp)
		return err
	var rename_err := DirAccess.rename_absolute(temp, path)
	if rename_err != OK:
		# Some filesystem providers refuse to replace an existing file. Move the
		# old file aside instead of deleting it, so a second failure can never
		# leave the project with neither the old nor the new data.
		var backup := path + ".bak"
		var had_old := FileAccess.file_exists(path)
		if had_old:
			DirAccess.remove_absolute(backup)
			if DirAccess.rename_absolute(path, backup) != OK:
				DirAccess.remove_absolute(temp)
				return rename_err
		rename_err = DirAccess.rename_absolute(temp, path)
		if rename_err != OK:
			if had_old:
				DirAccess.rename_absolute(backup, path)
			DirAccess.remove_absolute(temp)
			return rename_err
		if had_old:
			DirAccess.remove_absolute(backup)
	return OK

func _unique_id(title: String) -> String:
	var stamp := str(int(Time.get_unix_time_from_system()))
	var slug := _safe_slug(title, "project")
	var base := "%s-%s" % [stamp, slug]
	var candidate := base
	var n := 2
	while DirAccess.dir_exists_absolute(ROOT.path_join(candidate)):
		candidate = "%s-%d" % [base, n]
		n += 1
	return candidate

func _safe_slug(value: String, fallback: String) -> String:
	var source := value.strip_edges().to_lower()
	var out := ""
	for i in range(source.length()):
		var ch := source.substr(i, 1)
		if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9"):
			out += ch
		elif ch == "-" or ch == "_":
			out += "-"
		elif ch == " " or ch == ".":
			out += "-"
	if out.length() > 40:
		out = out.substr(0, 40)
	while out.begins_with("-"):
		out = out.substr(1)
	while out.ends_with("-"):
		out = out.substr(0, out.length() - 1)
	if out == "":
		out = fallback
	return out

func _display_name_for(uri: String, fallback: String) -> String:
	# Opaque Android document ids (msf:1000012345) are not names.
	var base := FileSniff.display_base_name(uri, fallback).strip_edges()
	if base == "" or base == "." or base == "/" or base.to_lower() == "document":
		base = fallback
	return base

func _remove_dir_recursive(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if dir.current_is_dir():
				_remove_dir_recursive(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
