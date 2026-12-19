extends Node
## Import hierarchy suite (Task U2).
##
## Builds a real GLB fixture at runtime, imports it into a document and checks
## the derived part tree, part visibility/selection persistence and the
## outliner's disclosure, selection, visibility and search behaviour. Every
## assertion prints OK/FAIL and the run ends with HIERARCHY RESULT.

const DocumentScript = preload("res://src/core/document.gd")
const OutlinerScript = preload("res://src/ui/outliner.gd")
const EditorViewScript = preload("res://src/viewport/editor_view.gd")
const InspectorScript = preload("res://src/ui/inspector.gd")

const EPS := 0.01
const ROW_HEIGHT := 44.0

const BODY := "Model/Body"
const HEAD := "Model/Body/Head"
const EMPTY := "Model/Empty"
const CHILD_MESH := "Model/Empty/ChildMesh"
const LIGHT := "Model/KeyLight"
const CAMERA := "Model/Cam"
const SKELETON := "Model/Skeleton"

var _failures: Array[String] = []
var _checks := 0
var _tmp_dir := ""
var _fixture := ""
var _flat_fixture := ""
var _part_signal_count := 0
var _part_signal_log: Array = []


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("HIERARCHY OK: " + message)
	else:
		_failures.append(message)
		printerr("HIERARCHY FAIL: " + message)


func _ready() -> void:
	_tmp_dir = ProjectSettings.globalize_path("user://hierarchy_tests")
	_rmrf(_tmp_dir)
	DirAccess.make_dir_recursive_absolute(_tmp_dir)
	await get_tree().process_frame
	await get_tree().process_frame
	var exported: bool = await _export_fixture()
	_check(exported, "the hierarchy fixture GLB is written to user://")
	var flat_exported: bool = await _export_flat_fixture()
	_check(flat_exported, "the flat hierarchy fixture GLB is written to user://")
	if not exported or not flat_exported:
		_finish()
		return
	await _test_parts()
	await _test_lookup_and_bounds()
	await _test_part_selection()
	await _test_visibility()
	await _test_selection_roundtrip()
	await _test_obj_import_gate()
	await _test_outliner_tree()
	await _test_outliner_import_discovery()
	await _test_outliner_selection()
	await _test_outliner_visibility()
	await _test_outliner_search()
	await _test_outliner_identity()
	await _test_outliner_targets()
	await _test_outliner_drag_parent()
	await _test_stage_feedback()
	await _test_empty_part_gizmo()
	await _test_flat_part_gizmo()
	await _test_part_transform_inspector()
	_finish()


func _finish() -> void:
	if _failures.is_empty():
		print("HIERARCHY RESULT: PASS (%d checks)" % _checks)
		get_tree().quit(0)
	else:
		print("HIERARCHY RESULT: FAIL (%d checks, %d failures)" % [_checks, _failures.size()])
		for failure in _failures:
			printerr("  - " + failure)
		get_tree().quit(1)


# -------------------------------------------------------------------------
# Fixture
# -------------------------------------------------------------------------

func _rmrf(path: String) -> void:
	if path == "" or not DirAccess.dir_exists_absolute(path):
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for name in dir.get_files():
		dir.remove(name)
	for name in dir.get_directories():
		_rmrf(path.path_join(name))
	DirAccess.remove_absolute(path)


func _export_fixture() -> bool:
	var root := Node3D.new()
	root.name = "StudioModel"
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = BoxMesh.new()
	body.position = Vector3(0.5, 1.0, 0.0)
	root.add_child(body)
	var head := MeshInstance3D.new()
	head.name = "Head"
	var head_mesh := BoxMesh.new()
	head_mesh.size = Vector3(0.4, 0.4, 0.4)
	head.mesh = head_mesh
	head.position = Vector3(0.0, 0.8, 0.0)
	body.add_child(head)
	var empty := Node3D.new()
	empty.name = "Empty"
	empty.position = Vector3(1.5, 0.0, 0.0)
	root.add_child(empty)
	var child_mesh := MeshInstance3D.new()
	child_mesh.name = "ChildMesh"
	var child_box := BoxMesh.new()
	child_box.size = Vector3(0.3, 0.3, 0.3)
	child_mesh.mesh = child_box
	empty.add_child(child_mesh)
	var light := OmniLight3D.new()
	light.name = "KeyLight"
	light.position = Vector3(0.0, 2.0, 0.5)
	root.add_child(light)
	var camera := Camera3D.new()
	camera.name = "Cam"
	camera.position = Vector3(2.0, 1.5, 3.0)
	root.add_child(camera)
	add_child(root)
	await get_tree().process_frame
	_fixture = _tmp_dir.path_join("hierarchy_fixture.glb")
	var gltf := GLTFDocument.new()
	var state := GLTFState.new()
	var err := gltf.append_from_scene(root, state)
	if err == OK:
		err = gltf.write_to_filesystem(state, _fixture)
	root.queue_free()
	await get_tree().process_frame
	return err == OK


## A flat glTF hierarchy: two depth-1 Node3D children. The empty is a plain
## transform node, not a joint-proxy bone, so it exercises the direct part
## transform path instead of the imported-rig path.
func _export_flat_fixture() -> bool:
	var root := Node3D.new()
	root.name = "FlatModel"
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = BoxMesh.new()
	body.position = Vector3(0.5, 0.5, 0.0)
	root.add_child(body)
	var empty := Node3D.new()
	empty.name = "Empty"
	empty.position = Vector3(1.5, 0.0, 0.0)
	root.add_child(empty)
	add_child(root)
	await get_tree().process_frame
	_flat_fixture = _tmp_dir.path_join("flat_fixture.glb")
	var gltf := GLTFDocument.new()
	var state := GLTFState.new()
	var err := gltf.append_from_scene(root, state)
	if err == OK:
		err = gltf.write_to_filesystem(state, _flat_fixture)
	root.queue_free()
	await get_tree().process_frame
	return err == OK


func _new_doc(title: String) -> Variant:
	var doc: Variant = DocumentScript.new()
	add_child(doc)
	await get_tree().process_frame
	doc.new_project(title, "blank")
	doc.project_dir = _tmp_dir.path_join("project_" + title.validate_node_name())
	DirAccess.make_dir_recursive_absolute(doc.project_dir)
	_part_signal_count = 0
	_part_signal_log.clear()
	doc.part_selection_changed.connect(_on_part_signal)
	return doc


func _on_part_signal(object_id: String, part_path: String) -> void:
	_part_signal_count += 1
	_part_signal_log.append([object_id, part_path])


func _free_doc(doc: Variant) -> void:
	if doc != null and is_instance_valid(doc):
		doc.queue_free()
		await get_tree().process_frame


## Imports the fixture and appends the Skeleton3D that glTF skin export would
## otherwise be needed to provide.
func _import(doc: Variant, display_name: String = "Rig") -> String:
	var imported: Dictionary = Store.import_model(_fixture, str(doc.project_dir), "Rig")
	if not bool(imported.get("ok", false)):
		_check(false, "ProjectStore imports the hierarchy fixture (%s)" % str(imported.get("error", "")))
		return ""
	var id: String = doc.add_imported(str(imported.get("rel_path", "")), display_name)
	var object_node: Node3D = doc.nodes.get(id)
	if object_node != null:
		var model := object_node.get_node_or_null("Model")
		if model != null:
			var skeleton := Skeleton3D.new()
			skeleton.name = "Skeleton"
			model.add_child(skeleton)
	await get_tree().process_frame
	return id


func _entry(parts: Array, path: String) -> Dictionary:
	for part in parts:
		if str(part.get("path", "")) == path:
			return part
	return {}


func _paths(parts: Array) -> Array:
	var result: Array = []
	for part in parts:
		result.append(str(part.get("path", "")))
	return result


func _aabb_close(a: AABB, b: AABB) -> bool:
	if a.position.distance_to(b.position) > EPS:
		return false
	if a.size.distance_to(b.size) > EPS:
		return false
	return true


# -------------------------------------------------------------------------
# Document: parts, lookup, bounds
# -------------------------------------------------------------------------

func _test_parts() -> void:
	print("HIERARCHY STEP: document part tree")
	var doc: Variant = await _new_doc("Parts")
	var id: String = await _import(doc)
	_check(id != "", "the import object spawns")
	if id == "":
		await _free_doc(doc)
		return
	_check(str(doc.get_object(id).get("kind", "")) == "import", "the object is an import root")
	var parts: Array = doc.import_parts(id)
	_check(parts.size() == 7, "import_parts lists the seven Node3D parts (got %d)" % parts.size())
	var expected := [
		[BODY, "Body", "mesh", 1, "", true],
		[HEAD, "Head", "mesh", 2, BODY, false],
		[EMPTY, "Empty", "empty", 1, "", true],
		[CHILD_MESH, "ChildMesh", "mesh", 2, EMPTY, false],
		[LIGHT, "KeyLight", "light", 1, "", false],
		[CAMERA, "Cam", "camera", 1, "", false],
		[SKELETON, "Skeleton", "skeleton", 1, "", false],
	]
	var order_ok := _paths(parts) == _paths(_expected_entries(expected))
	_check(order_ok, "import_parts walks the tree deterministically in pre-order")
	for row in expected:
		var entry: Dictionary = _entry(parts, str(row[0]))
		_check(not entry.is_empty(), "part %s is listed" % str(row[0]))
		if entry.is_empty():
			continue
		_check(str(entry.get("name", "")) == str(row[1]), "%s keeps its node name" % str(row[0]))
		_check(str(entry.get("kind", "")) == str(row[2]), "%s maps to kind %s" % [str(row[0]), str(row[2])])
		_check(int(entry.get("depth", -1)) == int(row[3]), "%s sits at depth %d" % [str(row[0]), int(row[3])])
		_check(str(entry.get("parent", "?")) == str(row[4]), "%s reports its listed parent" % str(row[0]))
		_check(bool(entry.get("has_children", true)) == bool(row[5]), "%s has_children is %s" % [str(row[0]), str(row[5])])
		_check(bool(entry.get("visible", false)), "%s reports its local visibility" % str(row[0]))
		_check(bool(entry.get("effective_visible", false)), "%s is effectively visible" % str(row[0]))
	var again: Array = doc.import_parts(id)
	_check(_paths(again) == _paths(parts), "import_parts is stable across calls")
	var non_import: String = str(doc.objects[0].get("id", ""))
	_check(doc.import_parts(non_import).is_empty(), "a non-import object has no parts")
	_check(doc.import_parts("missing").is_empty(), "a missing object has no parts")
	var model_part: Array = doc.import_parts(id)
	_check(_entry(model_part, "Model").is_empty(), "the generated Model wrapper is not a part")
	await _free_doc(doc)


func _expected_entries(rows: Array) -> Array:
	var result: Array = []
	for row in rows:
		result.append({"path": str(row[0])})
	return result


func _test_lookup_and_bounds() -> void:
	print("HIERARCHY STEP: part lookup and world bounds")
	var doc: Variant = await _new_doc("Bounds")
	var id: String = await _import(doc)
	if id == "":
		await _free_doc(doc)
		return
	var head: Node3D = doc.get_import_part_node(id, HEAD)
	_check(head != null and head.name == "Head", "get_import_part_node resolves a nested part")
	_check(doc.get_import_part_node(id, "Model/Nope") == null, "a bad part path resolves to null")
	_check(doc.get_import_part_node(id, "Model") == null, "the Model wrapper resolves to null")
	_check(doc.get_import_part_node("missing", HEAD) == null, "a missing import resolves to null")
	head.position = Vector3(0.35, 0.55, -0.45)
	await get_tree().process_frame
	var measured: AABB = doc.get_import_part_aabb(id, HEAD)
	var expected: AABB = head.global_transform * head.get_aabb()
	_check(_aabb_close(measured, expected), "get_import_part_aabb matches the node's world AABB")
	# Hidden suppression belongs to the selection query, not the explicit part
	# bounds query: callers asking for a valid part always get its world AABB.
	doc.set_selected_part(id, HEAD)
	doc.set_import_part_visible(id, HEAD, false)
	await get_tree().process_frame
	var hidden_measured: AABB = doc.get_import_part_aabb(id, HEAD)
	_check(_aabb_close(hidden_measured, expected),
		"a hidden valid part still reports its world AABB")
	_check(doc.get_selected_part_aabb() == AABB(),
		"a hidden part selected via the root still has no stage highlight AABB")
	doc.set_import_part_visible(id, HEAD, true)
	await get_tree().process_frame
	_check(_aabb_close(doc.get_import_part_aabb(id, HEAD), expected),
		"the part bounds return to normal after unhiding")
	_check(doc.get_import_part_aabb(id, "Model/Nope") == AABB(), "a bad path returns an empty AABB")
	_check(doc.get_import_part_aabb("missing", HEAD) == AABB(), "a missing import returns an empty AABB")
	await _free_doc(doc)


func _test_part_selection() -> void:
	print("HIERARCHY STEP: part selection")
	var doc: Variant = await _new_doc("Selection")
	var id: String = await _import(doc)
	if id == "":
		await _free_doc(doc)
		return
	var other: String = doc.add_primitive("cube")
	doc.set_selection(id)
	_part_signal_count = 0
	_part_signal_log.clear()
	doc.set_selected_part(id, HEAD)
	_check(doc.selected_id == id, "selecting a part keeps the import root selected")
	_check(doc.selected_part_object_id == id, "the selected part object id is stored")
	_check(doc.selected_part_path == HEAD, "the selected part path is stored")
	_check(_part_signal_count == 1 and _part_signal_log[0] == [id, HEAD],
		"part_selection_changed fires once with the part")
	var head: Node3D = doc.get_import_part_node(id, HEAD)
	var expected: AABB = head.global_transform * head.get_aabb()
	_check(_aabb_close(doc.get_selected_part_aabb(), expected),
		"get_selected_part_aabb returns the selected part's world AABB")
	doc.set_selection(id)
	_check(doc.selected_part_path == HEAD, "selecting the same root again keeps the part")
	_check(_part_signal_count == 1, "selecting the same root does not re-emit part_selection_changed")
	doc.set_selected_part(id, "Model/Nope")
	_check(doc.selected_part_path == HEAD and _part_signal_count == 1,
		"an unresolvable part path is ignored")
	doc.set_selection(other)
	_check(doc.selected_part_path == "" and doc.selected_part_object_id == "",
		"selecting another root clears the part selection")
	_check(_part_signal_count == 2 and _part_signal_log[1] == ["", ""],
		"clearing the part selection emits the empty part once")
	doc.set_selected_part(id, HEAD)
	_check(doc.selected_part_path == HEAD, "the part can be selected again")
	doc.clear_selected_part()
	_check(doc.selected_part_path == "" and doc.selected_part_object_id == "",
		"clear_selected_part clears the fields")
	_check(_part_signal_count == 4, "clear_selected_part emits once")
	await _free_doc(doc)


func _test_visibility() -> void:
	print("HIERARCHY STEP: part visibility")
	var doc: Variant = await _new_doc("Visibility")
	var id: String = await _import(doc)
	if id == "":
		await _free_doc(doc)
		return
	var body: Node3D = doc.get_import_part_node(id, BODY)
	_check(body != null and body.visible, "the part starts visible")
	doc.set_import_part_visible(id, BODY, false)
	body = doc.get_import_part_node(id, BODY)
	_check(body != null and not body.visible, "set_import_part_visible hides the live part node")
	var obj: Dictionary = doc.get_object(id)
	_check(obj.has("part_visibility") and bool(obj["part_visibility"].get(BODY, true)) == false,
		"the visibility override is stored on the import object")
	var parts: Array = doc.import_parts(id)
	_check(bool(_entry(parts, BODY).get("effective_visible", true)) == false,
		"a hidden part reports effective_visible false")
	_check(bool(_entry(parts, HEAD).get("effective_visible", true)) == false,
		"a hidden ancestor hides its descendants")
	_check(bool(_entry(parts, EMPTY).get("effective_visible", false)) == true,
		"siblings stay visible")
	doc.undo()
	body = doc.get_import_part_node(id, BODY)
	_check(body != null and body.visible, "undo restores part visibility")
	obj = doc.get_object(id)
	_check(obj.get("part_visibility", {"x": true}).is_empty(), "undo restores the override dictionary")
	doc.set_selected_part(id, HEAD)
	doc.set_import_part_visible(id, BODY, false)
	_check(doc.get_selected_part_aabb() == AABB(),
		"a hidden selected part has no stage highlight AABB")
	var data: Dictionary = doc.to_data()
	_check(data.has("selected_part_object_id") and data.has("selected_part_path"),
		"to_data carries the part selection fields")
	var fresh: Variant = await _new_doc("VisibilityReload")
	fresh.load_project(data, str(doc.project_dir))
	body = fresh.get_import_part_node(id, BODY)
	_check(body != null and not body.visible, "a saved visibility override reapplies on load")
	var fresh_parts: Array = fresh.import_parts(id)
	_check(bool(_entry(fresh_parts, HEAD).get("effective_visible", true)) == false,
		"the loaded override still hides descendants")
	await _free_doc(doc)
	await _free_doc(fresh)


func _test_selection_roundtrip() -> void:
	print("HIERARCHY STEP: selection persistence")
	var doc: Variant = await _new_doc("Roundtrip")
	var id: String = await _import(doc)
	if id == "":
		await _free_doc(doc)
		return
	doc.set_selected_part(id, HEAD)
	var data: Dictionary = doc.to_data()
	_check(str(data.get("selected_part_object_id", "")) == id, "to_data persists the selected part root")
	_check(str(data.get("selected_part_path", "")) == HEAD, "to_data persists the selected part path")
	var fresh: Variant = await _new_doc("RoundtripLoad")
	fresh.load_project(data, str(doc.project_dir))
	_check(fresh.selected_part_object_id == id, "load_project restores the selected part root")
	_check(fresh.selected_part_path == HEAD, "load_project restores the selected part path")
	_check(fresh.selected_id == id, "load_project keeps the import root selected")
	var stale: Dictionary = data.duplicate(true)
	stale["selected_part_path"] = "Model/Body/Ghost"
	var fresh_two: Variant = await _new_doc("StaleLoad")
	fresh_two.load_project(stale, str(doc.project_dir))
	_check(fresh_two.selected_part_object_id == "" and fresh_two.selected_part_path == "",
		"a stale part path clears silently on load")
	await _free_doc(doc)
	await _free_doc(fresh)
	await _free_doc(fresh_two)


# -------------------------------------------------------------------------
# OBJ imports
# -------------------------------------------------------------------------

## Spec §8 keeps OBJ as a single mesh row. The runtime OBJ parser still builds
## an internal wrapper, so an ungated part list would grow a disclosure and a
## fake Model/Model child. Only glTF/GLB sources expose parts.
func _test_obj_import_gate() -> void:
	print("HIERARCHY STEP: OBJ imports stay a single mesh row")
	var doc: Variant = await _new_doc("ObjGate")
	var obj_path := _tmp_dir.path_join("obj_gate.obj")
	var file := FileAccess.open(obj_path, FileAccess.WRITE)
	var wrote := false
	if file != null:
		file.store_string("# flat triangle\nv 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n")
		file.close()
		wrote = true
	_check(wrote, "the OBJ fixture is written")
	var imported: Dictionary = Store.import_model(obj_path, str(doc.project_dir), "Flat")
	_check(bool(imported.get("ok", false)),
		"ProjectStore imports the OBJ fixture (%s)" % str(imported.get("error", "")))
	if not bool(imported.get("ok", false)):
		await _free_doc(doc)
		return
	var id: String = doc.add_imported(str(imported.get("rel_path", "")), "Flat")
	await get_tree().process_frame
	_check(id != "", "the OBJ import object spawns")
	_check(doc.import_parts(id).is_empty(), "an OBJ import exposes no parts")
	_check(doc.get_import_part_node(id, "Model/Model") == null,
		"the OBJ wrapper never resolves as a listed part")
	_check(doc.get_import_part_aabb(id, "Model/Model") == AABB(),
		"the OBJ wrapper never reports part bounds")
	if id == "":
		await _free_doc(doc)
		return
	doc.set_selection(id)
	var outliner: Variant = await _new_outliner(doc)
	var root: Control = _root_row(outliner, id)
	_check(root != null, "the OBJ import has a root row")
	if root != null:
		_check(_disclosure(root) == null, "the OBJ root has no disclosure chevron")
	_check(_part_rows(outliner).is_empty(), "the OBJ import renders no part rows")
	# Force the expansion state on: even an expanded OBJ root must stay flat.
	outliner._expanded[id] = true
	outliner._rebuild()
	await get_tree().process_frame
	_check(_root_row(outliner, id) != null, "the expanded OBJ import keeps its root row")
	_check(_disclosure(_root_row(outliner, id)) == null,
		"the expanded OBJ root still has no disclosure chevron")
	_check(_part_rows(outliner).is_empty(), "the expanded OBJ import never grows part rows")
	await _free_doc(doc)


# -------------------------------------------------------------------------
# Outliner
# -------------------------------------------------------------------------

func _new_outliner(doc: Variant, width: float = 280.0) -> Variant:
	var host := Control.new()
	host.size = Vector2(width, 760.0)
	add_child(host)
	var outliner: Variant = OutlinerScript.new()
	host.add_child(outliner)
	outliner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	outliner.setup(doc)
	await get_tree().process_frame
	await get_tree().process_frame
	return outliner


## Builds the real stage view and hands it the document the same way the app
## does, so the overlay feedback is tested at the control that draws it. The
## view adopts (re-parents) the document into its SubViewport.
func _new_view(doc: Variant) -> Variant:
	var host := Control.new()
	host.size = Vector2(800.0, 500.0)
	add_child(host)
	var view: Variant = EditorViewScript.new()
	view.name = "HierarchyView"
	host.add_child(view)
	view.size = host.size
	# set_document re-parents the document into the stage viewport; detach it
	# from the suite first so the override is a real move, not a failed add.
	if doc.get_parent() != null:
		doc.get_parent().remove_child(doc)
	view.set_document(doc)
	for _i in 3:
		await get_tree().process_frame
	return view


## Drag a row onto another row to parent it; drop on the top-level strip to
## clear the parent. Uses the real touch path (long press, drag, release).
func _test_outliner_drag_parent() -> void:
	var doc: Variant = await _new_doc("DragParent")
	var box: String = doc.add_primitive("box", Vector3(2.0, 0.5, 0.0))
	var empty: String = doc.add_empty(Vector3(-1.0, 1.0, 0.0))
	var lamp: String = doc.add_light("omni", Vector3(0.0, 3.0, 1.0))
	(doc.nodes[empty] as Node3D).rotation_degrees = Vector3(0.0, 35.0, 0.0)
	var outliner: Variant = await _new_outliner(doc)
	var box_row: Control = _root_row(outliner, box)
	var empty_row: Control = _root_row(outliner, empty)
	_check(box_row != null and empty_row != null, "drag fixture rows exist")
	if box_row == null or empty_row == null:
		await _free_doc(doc)
		return
	var box_world: Transform3D = (doc.nodes[box] as Node3D).global_transform
	var history_before: int = doc.history_size() if doc.has_method("history_size") else -1

	# A quick swipe is a scroll, not a drag.
	var press := InputEventScreenTouch.new()
	press.index = 0
	press.pressed = true
	press.position = box_row.size * 0.5
	box_row.gui_input.emit(press)
	var swipe := InputEventScreenDrag.new()
	swipe.index = 0
	swipe.position = press.position + Vector2(0.0, 40.0)
	swipe.relative = Vector2(0.0, 40.0)
	box_row.gui_input.emit(swipe)
	await get_tree().create_timer(0.5).timeout
	_check(not outliner.is_dragging(), "moving before the hold completes scrolls instead of dragging")
	var lift := InputEventScreenTouch.new()
	lift.index = 0
	lift.pressed = false
	lift.position = swipe.position
	box_row.gui_input.emit(lift)

	# Long press picks the row up.
	box_row.gui_input.emit(press)
	await get_tree().create_timer(0.5).timeout
	_check(outliner.is_dragging() and outliner.dragged_id() == box, "a long press picks the row up")
	_check(outliner.drop_root_zone() != null and outliner.drop_root_zone().visible,
		"the top-level drop strip appears while dragging")
	var over_empty: Vector2 = box_row.get_global_transform().affine_inverse() * empty_row.get_global_rect().get_center()
	var move := InputEventScreenDrag.new()
	move.index = 0
	move.position = over_empty
	move.relative = over_empty - press.position
	box_row.gui_input.emit(move)
	_check(outliner.drag_target() == empty and outliner.can_drop(empty), "dragging over another row targets it")
	var over_self := InputEventScreenDrag.new()
	over_self.index = 0
	over_self.position = press.position
	box_row.gui_input.emit(over_self)
	_check(not outliner.can_drop(outliner.drag_target()), "an object cannot be dropped on itself")
	box_row.gui_input.emit(move)
	var drop := InputEventScreenTouch.new()
	drop.index = 0
	drop.pressed = false
	drop.position = over_empty
	box_row.gui_input.emit(drop)
	await get_tree().process_frame
	await get_tree().process_frame
	_check(str(doc.get_object(box).get("parent_id", "")) == empty, "dropping on a row makes the object its child")
	_check((doc.nodes[box] as Node3D).get_parent() == doc.nodes[empty], "the child node moves under the parent node")
	_check(((doc.nodes[box] as Node3D).global_transform.origin - box_world.origin).length() < 0.001,
		"parenting keeps the object where it was in the world")
	_check(not outliner.is_dragging(), "the drop ends the drag")
	var child_row: Control = _root_row(outliner, box)
	var parent_row: Control = _root_row(outliner, empty)
	_check(child_row != null and parent_row != null and child_row.get_index() > parent_row.get_index(),
		"the outliner shows the child under its new parent")
	if history_before >= 0:
		_check(doc.history_size() == history_before + 1, "parenting is one undo step")

	# Cycles are refused: the parent cannot become a child of its own child.
	_check(outliner.start_drag(empty), "a parent row can be picked up")
	_check(not outliner.can_drop(box), "a parent cannot be dropped onto its own child")
	_check(not outliner.drop_on(box) and str(doc.get_object(empty).get("parent_id", "")) == "",
		"a refused drop changes nothing")

	# Drop on another row, then back to the top level.
	_check(outliner.start_drag(lamp) and outliner.drop_on(box), "a light can be parented to a mesh")
	_check(str(doc.get_object(lamp).get("parent_id", "")) == box, "the light is now the mesh's child")
	_check(outliner.start_drag(box) and outliner.drop_on(""), "dropping on the top-level strip clears the parent")
	_check(str(doc.get_object(box).get("parent_id", "")) == "" and str(doc.get_object(lamp).get("parent_id", "")) == box,
		"the unparented object keeps its own children")
	_check(((doc.nodes[box] as Node3D).global_transform.origin - box_world.origin).length() < 0.001,
		"unparenting keeps the world position")
	_check(not outliner.start_drag(box) or not outliner.can_drop(""), "the top level is not a target for an object already there")
	outliner.cancel_drag()

	# Undo restores the previous parent.
	doc.undo()
	await get_tree().process_frame
	_check(str(doc.get_object(box).get("parent_id", "")) == empty, "undo restores the previous parent")

	# 0.4.2: the edge of a row drops beside it (same parent), which drags a
	# child out of its parent one level; the middle still drops into it.
	await get_tree().process_frame
	var box_row2: Control = _root_row(outliner, box)
	var empty_row2: Control = _root_row(outliner, empty)
	_check(str(doc.get_object(lamp).get("parent_id", "")) == box, "the light starts inside the mesh")
	if box_row2 != null and empty_row2 != null:
		var box_rect := box_row2.get_global_rect()
		var top_edge := Vector2(box_rect.get_center().x, box_rect.position.y + 2.0)
		_check(outliner.start_drag(lamp), "the child row can be picked up")
		outliner.update_drag(top_edge)
		_check(outliner.drag_mode() == "beside" and outliner.drag_target() == empty,
			"the top edge of the parent's row targets the parent's parent")
		var ghost_text := ((outliner._drag_ghost.get_child(0)) as Label).text
		_check(ghost_text.contains("into " + str(doc.get_object(empty).get("name", ""))),
			"the drag ghost says where the drop goes (%s)" % ghost_text)
		outliner.update_drag(box_rect.get_center())
		_check(outliner.drag_mode() == "into" and outliner.drag_target() == box,
			"the middle of a row still targets the row itself")
		outliner.update_drag(top_edge)
		_check(outliner._finish_drag(top_edge), "dropping on the edge moves the child out one level")
		_check(str(doc.get_object(lamp).get("parent_id", "")) == empty, "the light is now beside the mesh, inside its parent")
		await get_tree().process_frame
		var empty_rect := _root_row(outliner, empty).get_global_rect()
		var bottom_edge := Vector2(empty_rect.get_center().x, empty_rect.end.y - 2.0)
		_check(outliner.start_drag(lamp), "the light can be picked up again")
		outliner.update_drag(bottom_edge)
		_check(outliner.drag_mode() == "beside" and outliner.drag_target() == "",
			"the edge of a top-level row targets the top level")
		_check(outliner._finish_drag(bottom_edge) and str(doc.get_object(lamp).get("parent_id", "")) == "",
			"dragging out of a top-level parent ungroups to the top level")
	outliner.get_parent().queue_free()
	await _free_doc(doc)


func _root_row(outliner: Variant, id: String) -> Control:
	for row in outliner._list.get_children():
		if row.has_meta("object_id") and not row.has_meta("part_path") and str(row.get_meta("object_id")) == id:
			return row as Control
	return null


func _part_row(outliner: Variant, root_id: String, path: String) -> Control:
	for row in outliner._list.get_children():
		if row.has_meta("part_path") and str(row.get_meta("part_path")) == path and str(row.get_meta("object_id")) == root_id:
			return row as Control
	return null


func _part_rows(outliner: Variant) -> Array:
	var rows: Array = []
	for row in outliner._list.get_children():
		if row.has_meta("part_path"):
			rows.append(row)
	return rows


func _row_buttons(row: Control) -> Array:
	var result: Array = []
	var stack: Array[Node] = [row]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		if node is Button:
			result.append(node)
	return result


func _disclosure(row: Control) -> Button:
	for button in _row_buttons(row):
		if button.has_meta("disclosure"):
			return button
	return null


func _control_role(row: Control, role: String) -> Control:
	var stack: Array[Node] = [row]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		stack.append_array(node.get_children())
		if node is Control and str(node.get_meta("role", "")) == role:
			return node as Control
	return null


func _row_eye(row: Control) -> Button:
	for button in _row_buttons(row):
		if not button.has_meta("disclosure"):
			return button
	return null


func _tap(control: Control) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = Vector2(8.0, 8.0)
	press.device = 0
	control.gui_input.emit(press)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = Vector2(8.0, 8.0)
	release.device = 0
	control.gui_input.emit(release)


func _style_bg(row: Control) -> Color:
	var style := row.get_theme_stylebox("panel") as StyleBoxFlat
	return style.bg_color if style != null else Color(0, 0, 0, 0)


func _test_outliner_tree() -> void:
	print("HIERARCHY STEP: outliner disclosure tree")
	var doc: Variant = await _new_doc("Outliner")
	var id: String = await _import(doc)
	if id == "":
		await _free_doc(doc)
		return
	doc.set_selection(id)
	var outliner: Variant = await _new_outliner(doc)
	var root: Control = _root_row(outliner, id)
	_check(root != null, "the import root has an outliner row")
	if root == null:
		await _free_doc(doc)
		return
	var disclosure: Button = _disclosure(root)
	_check(disclosure != null, "an import root with parts has a disclosure control")
	if disclosure != null:
		_check(absf(disclosure.custom_minimum_size.x - ROW_HEIGHT) < 0.01
			and absf(disclosure.custom_minimum_size.y - ROW_HEIGHT) < 0.01,
			"the root disclosure is a 44x44 target")
	_check(_part_rows(outliner).is_empty(), "roots start collapsed")
	disclosure.pressed.emit()
	await get_tree().process_frame
	var rows: Array = _part_rows(outliner)
	_check(rows.size() == 5, "expanding the root lists its five direct parts (got %d)" % rows.size())
	var row_heights_ok := true
	for row in rows:
		if absf(row.custom_minimum_size.y - ROW_HEIGHT) > 0.01:
			row_heights_ok = false
		if not row.has_meta("object_id") or str(row.get_meta("object_id")) != id:
			row_heights_ok = false
	_check(row_heights_ok, "every part row is 44 dp and carries the root object id")
	_check(_part_row(outliner, id, BODY) != null and _part_row(outliner, id, HEAD) == null,
		"a collapsed part hides its children")
	var body_row: Control = _part_row(outliner, id, BODY)
	_check(body_row.has_meta("part_path"), "part rows carry part_path metadata")
	var body_disclosure: Button = _disclosure(body_row)
	_check(body_disclosure != null, "a part with children exposes a disclosure control")
	if body_disclosure != null:
		_check(absf(body_disclosure.custom_minimum_size.x - ROW_HEIGHT) < 0.01,
			"the part disclosure slot is 44 dp wide")
		body_disclosure.pressed.emit()
		await get_tree().process_frame
		_check(_part_row(outliner, id, HEAD) != null, "expanding a part lists its children")
		_check(_part_rows(outliner).size() == 6, "the nested part adds one row")
	var leaf: Control = _part_row(outliner, id, LIGHT)
	var leaf_disclosure: Button = _disclosure(leaf)
	_check(leaf_disclosure == null, "a childless part has no disclosure control")
	var slot: Control = _control_role(leaf, "disclosure-slot")
	_check(slot != null and absf(slot.custom_minimum_size.x - ROW_HEIGHT) < 0.01,
		"a childless part keeps the 44 dp disclosure slot as an inert spacer")
	var cube: String = doc.add_primitive("cube")
	await get_tree().process_frame
	var cube_row: Control = _root_row(outliner, cube)
	_check(cube_row != null and _disclosure(cube_row) == null,
		"a root without parts has no disclosure control")
	disclosure = _disclosure(_root_row(outliner, id))
	disclosure.pressed.emit()
	await get_tree().process_frame
	_check(_part_rows(outliner).is_empty(), "collapsing the root removes every part row")
	var max_height := 0.0
	for row in outliner._list.get_children():
		max_height = maxf(max_height, (row as Control).size.y)
	_check(max_height <= ROW_HEIGHT + 0.6, "expanded rows never grow taller than 44 dp")
	await _free_doc(doc)


func _test_outliner_import_discovery() -> void:
	print("HIERARCHY STEP: new import auto-expands one level")
	var doc: Variant = await _new_doc("ImportDiscovery")
	# Mount the outliner before the import so the imported_scene_ready hook is
	# what reveals the hierarchy, not a later project load.
	var outliner: Variant = await _new_outliner(doc, 196.0)
	_check(outliner._expanded.is_empty(), "a mounted outliner starts with no expansion")
	var long_name := "An extremely long imported model name that must truncate"
	var id: String = await _import(doc, long_name)
	if id == "":
		await _free_doc(doc)
		return
	_check(outliner._expanded.has(id),
		"a new import with parts auto-expands its root")
	_check(_part_rows(outliner).size() == 5,
		"auto-expand reveals exactly one level (got %d rows)" % _part_rows(outliner).size())
	_check(_part_row(outliner, id, HEAD) == null,
		"auto-expand does not open nested parts")
	# Refresh the snapshot for the Skeleton the fixture adds after the signal.
	outliner._rebuild()
	await get_tree().process_frame
	var root: Control = _root_row(outliner, id)
	_check(root != null, "the auto-expanded import keeps its root row")
	var disclosure: Button = _disclosure(root)
	_check(disclosure != null, "the auto-expanded root keeps its disclosure")
	if disclosure != null:
		_check(disclosure.icon == Kit.icon_texture("chevron-down"),
			"an expanded root uses the chevron-down icon")
		_check(disclosure.tooltip_text == "Collapse hierarchy · 7 nodes",
			"the expanded tooltip names the exact part count")
		_check(absf(disclosure.custom_minimum_size.x - ROW_HEIGHT) < 0.01
			and absf(disclosure.custom_minimum_size.y - ROW_HEIGHT) < 0.01,
			"the hierarchy disclosure keeps a 44x44 target")
	var badge: Label = _control_role(root, "part-count") as Label
	_check(badge != null, "the import root carries a part-count badge")
	if badge != null:
		_check(badge.text == "7", "the badge shows the real part count")
		_check(badge.get_theme_font_size("font_size") == 10,
			"the badge uses the 10 px meta size")
		_check(badge.get_theme_color("font_color").is_equal_approx(Kit.TEXT_DIM),
			"the badge uses the dim text colour")
	var name_label := _control_role(root, "name") as Label
	_check(name_label != null, "the import root carries its name label")
	if name_label != null:
		_check(name_label.tooltip_text == long_name,
			"the root name keeps the full name in a tooltip")
		var natural_width: float = Kit.font_regular.get_string_size(
			name_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
		_check(name_label.size.x < natural_width,
			"a long import name truncates before the badge")
	_check(root.get_combined_minimum_size().x <= 196.0 + 0.5,
		"the 196 dp row does not overflow with a long name")
	_check(_control_role(root, "eye") != null,
		"the truncated row still keeps its eye control")
	# A manual collapse is UI state and must survive the next rebuild and a
	# selection change; only a new import or project identity resets it.
	_disclosure(root).pressed.emit()
	await get_tree().process_frame
	_check(_part_rows(outliner).is_empty(), "the user can collapse the auto-expanded root")
	doc.add_primitive("cube")
	await get_tree().process_frame
	outliner._rebuild()
	await get_tree().process_frame
	_check(_part_rows(outliner).is_empty(),
		"a manual collapse persists across rebuilds")
	doc.set_selection(id)
	await get_tree().process_frame
	_check(_part_rows(outliner).is_empty(),
		"selecting the root does not override the manual collapse")
	var collapsed: Button = _disclosure(_root_row(outliner, id))
	if collapsed != null:
		_check(collapsed.icon == Kit.icon_texture("list"),
			"a collapsed root uses the list icon")
		_check(collapsed.tooltip_text == "Expand hierarchy · 7 nodes",
			"the collapsed tooltip names the exact part count")
	# Part names also keep their full text in a tooltip.
	_disclosure(_root_row(outliner, id)).pressed.emit()
	await get_tree().process_frame
	var body_row: Control = _part_row(outliner, id, BODY)
	if body_row != null:
		var body_name := _control_role(body_row, "name") as Label
		_check(body_name != null and body_name.tooltip_text == "Body",
			"a part name carries its full text in a tooltip")
	await _free_doc(doc)


func _test_outliner_selection() -> void:
	print("HIERARCHY STEP: outliner selection")
	var doc: Variant = await _new_doc("OutlinerSelect")
	var id: String = await _import(doc)
	if id == "":
		await _free_doc(doc)
		return
	doc.set_selection(id)
	var outliner: Variant = await _new_outliner(doc)
	var disclosure: Button = _disclosure(_root_row(outliner, id))
	disclosure.pressed.emit()
	await get_tree().process_frame
	disclosure = _disclosure(_root_row(outliner, id))
	var body_row: Control = _part_row(outliner, id, BODY)
	var root_row: Control = _root_row(outliner, id)
	_tap(body_row)
	await get_tree().process_frame
	_check(doc.selected_part_path == BODY and doc.selected_part_object_id == id,
		"tapping a part row selects it in the document")
	_check(doc.selected_id == id, "selecting a part keeps the import root as the document selection")
	body_row = _part_row(outliner, id, BODY)
	root_row = _root_row(outliner, id)
	_check(_style_bg(body_row).is_equal_approx(Kit.SURFACE_ACTIVE),
		"the selected part row uses the bright selected fill")
	_check(not _style_bg(root_row).is_equal_approx(Kit.SURFACE_ACTIVE),
		"the selected part's root row switches to the quiet context style")
	_check(doc.selected_id == id and doc.selected_part_path == BODY,
		"tapping the disclosure or the eye never changes the selection")
	_disclosure(root_row).pressed.emit()
	await get_tree().process_frame
	_check(doc.selected_part_path == BODY, "the root disclosure does not clear the part selection")
	disclosure = _disclosure(_root_row(outliner, id))
	disclosure.pressed.emit()
	await get_tree().process_frame
	root_row = _root_row(outliner, id)
	_row_eye(root_row).pressed.emit()
	await get_tree().process_frame
	_check(doc.selected_part_path == BODY, "the root eye does not clear the part selection")
	_tap(_root_row(outliner, id))
	await get_tree().process_frame
	_check(doc.selected_part_path == "", "tapping the root clears the part highlight")
	_check(doc.selected_id == id, "the root stays selected")
	_check(_style_bg(_root_row(outliner, id)).is_equal_approx(Kit.SURFACE_ACTIVE),
		"the root returns to the bright selected fill")
	await _free_doc(doc)


func _test_outliner_visibility() -> void:
	print("HIERARCHY STEP: outliner visibility")
	var doc: Variant = await _new_doc("OutlinerVisibility")
	var id: String = await _import(doc)
	if id == "":
		await _free_doc(doc)
		return
	doc.set_selection(id)
	var outliner: Variant = await _new_outliner(doc)
	_disclosure(_root_row(outliner, id)).pressed.emit()
	await get_tree().process_frame
	var empty_row: Control = _part_row(outliner, id, EMPTY)
	_row_eye(empty_row).pressed.emit()
	await get_tree().process_frame
	var node: Node3D = doc.get_import_part_node(id, EMPTY)
	_check(node != null and not node.visible, "the part eye hides the live part")
	empty_row = _part_row(outliner, id, EMPTY)
	_check(empty_row.modulate.a < 0.99, "a hidden part row dims")
	_row_eye(empty_row).pressed.emit()
	await get_tree().process_frame
	node = doc.get_import_part_node(id, EMPTY)
	_check(node != null and node.visible, "the part eye restores visibility")
	_check(_part_row(outliner, id, EMPTY).modulate.a > 0.99, "a visible part row is not dimmed")
	# Expand Body so its child is on screen, then hide the parent.
	_disclosure(_part_row(outliner, id, BODY)).pressed.emit()
	await get_tree().process_frame
	var head_row: Control = _part_row(outliner, id, HEAD)
	_check(head_row != null, "the nested part row is visible")
	_row_eye(_part_row(outliner, id, BODY)).pressed.emit()
	await get_tree().process_frame
	head_row = _part_row(outliner, id, HEAD)
	_check(head_row != null and head_row.modulate.a < 0.99,
		"a hidden parent dims its descendants")
	var doc_node: Node3D = doc.get_import_part_node(id, HEAD)
	_check(doc_node != null and doc_node.is_visible_in_tree() == false,
		"the descendant is effectively hidden")
	# Hiding the import root dims every part.
	doc.set_object_visible(id, false)
	await get_tree().process_frame
	var all_dim := true
	for row in _part_rows(outliner):
		if row.modulate.a > 0.99:
			all_dim = false
	_check(all_dim and not _part_rows(outliner).is_empty(), "a hidden import root dims all its parts")
	await _free_doc(doc)


func _test_outliner_search() -> void:
	print("HIERARCHY STEP: outliner search")
	var doc: Variant = await _new_doc("OutlinerSearch")
	var id: String = await _import(doc)
	if id == "":
		await _free_doc(doc)
		return
	doc.set_selection(id)
	var outliner: Variant = await _new_outliner(doc)
	_disclosure(_root_row(outliner, id)).pressed.emit()
	await get_tree().process_frame
	outliner._search.text = "head"
	outliner._on_search_changed("head")
	await get_tree().process_frame
	var paths: Array = []
	for row in _part_rows(outliner):
		paths.append(str(row.get_meta("part_path")))
	_check(_root_row(outliner, id) != null, "a part match keeps the root visible")
	_check(paths.has(BODY) and paths.has(HEAD),
		"a part match shows the matching part and its listed ancestor")
	_check(not paths.has(EMPTY) and not paths.has(LIGHT) and not paths.has(CAMERA),
		"a part match hides siblings")
	_check(_part_rows(outliner).size() == 2, "a part match shows only the path rows (got %d)" % _part_rows(outliner).size())
	# A forced part search ignores the stored expansion state, so an
	# interactive chevron there would be a fake affordance. The rows keep the
	# 44 dp slot for alignment, but no disclosure control.
	_check(_disclosure(_root_row(outliner, id)) == null,
		"a forced part search hides the fake root disclosure")
	var forced_disclosures := 0
	for row in _part_rows(outliner):
		if _disclosure(row) != null:
			forced_disclosures += 1
	_check(forced_disclosures == 0,
		"a forced part search draws no disclosure chevrons (found %d)" % forced_disclosures)
	_check(_control_role(_root_row(outliner, id), "disclosure-slot") != null,
		"the forced root keeps the 44 dp disclosure slot")
	_check(_control_role(_part_row(outliner, id, BODY), "disclosure-slot") != null,
		"a forced part with children keeps the 44 dp disclosure slot")
	outliner._search.text = "rig"
	outliner._on_search_changed("rig")
	await get_tree().process_frame
	_check(_root_row(outliner, id) != null, "a root name match keeps the root visible")
	_check(_disclosure(_root_row(outliner, id)) != null,
		"a root name match keeps the real disclosure control")
	_check(_part_rows(outliner).size() == 5, "a root match honours the stored expansion state")
	_check(_part_row(outliner, id, BODY) != null, "the root match shows its first-level parts")
	outliner._search.text = ""
	outliner._on_search_changed("")
	await get_tree().process_frame
	_check(_part_rows(outliner).size() == 5, "clearing the search restores the expansion state")
	_check(_part_row(outliner, id, HEAD) == null, "clearing the search restores the collapsed part")
	outliner._search.text = "zzzz"
	outliner._on_search_changed("zzzz")
	await get_tree().process_frame
	_check(_root_row(outliner, id) == null and _part_rows(outliner).is_empty(),
		"a non-matching search hides every row")
	_check(outliner._empty.visible, "the empty state appears when nothing matches")
	var empty_title := outliner._empty.get_child(1) as Label
	_check(empty_title != null and empty_title.text == "No matching objects",
		"the empty state says no matching objects")
	outliner._search.text = ""
	outliner._on_search_changed("")
	await get_tree().process_frame
	await _free_doc(doc)


func _test_outliner_identity() -> void:
	print("HIERARCHY STEP: outliner project identity")
	var doc: Variant = await _new_doc("Identity")
	var id: String = await _import(doc)
	if id == "":
		await _free_doc(doc)
		return
	doc.set_selection(id)
	var outliner: Variant = await _new_outliner(doc)
	_disclosure(_root_row(outliner, id)).pressed.emit()
	await get_tree().process_frame
	_check(not outliner._expanded.is_empty(), "expansion state is remembered while the project is open")
	_check(_part_rows(outliner).size() == 5, "the expanded root is on screen before the load")
	var data: Dictionary = doc.to_data()
	data["title"] = "Another Take"
	doc.load_project(data, str(doc.project_dir))
	await get_tree().process_frame
	_check(outliner._expanded.is_empty(), "loading another project clears the UI expansion state")
	_check(_part_rows(outliner).is_empty(), "reopening a project shows roots collapsed")
	_check(_root_row(outliner, id) != null, "the import root itself is still listed")
	await _free_doc(doc)


func _test_outliner_targets() -> void:
	print("HIERARCHY STEP: outliner touch targets")
	var doc: Variant = await _new_doc("Targets")
	var id: String = await _import(doc)
	if id == "":
		await _free_doc(doc)
		return
	var outliner: Variant = await _new_outliner(doc)
	_disclosure(_root_row(outliner, id)).pressed.emit()
	await get_tree().process_frame
	var short := 0
	var buttons: Array = _row_buttons(outliner)
	var saw_add := false
	var saw_header_collapse := false
	for button in buttons:
		if button.tooltip_text == "Add object":
			saw_add = true
		if button == outliner._collapse_button:
			saw_header_collapse = true
		if not button.visible or button.has_meta("qa_hit_exempt"):
			continue
		if (button.get_combined_minimum_size().x < ROW_HEIGHT - 0.01
			or button.get_combined_minimum_size().y < ROW_HEIGHT - 0.01):
			short += 1
			print("HIERARCHY SHORT: '", button.tooltip_text, "' min=", button.get_combined_minimum_size())
	_check(saw_add and saw_header_collapse,
		"the target walker covers the outliner header controls")
	_check(short == 0, "every visible outliner button keeps a 44x44 target (short=%d)" % short)
	await _free_doc(doc)


## The stage has to point at the selected part even when that part draws no
## geometry. Only an effectively hidden part may suppress the feedback.
func _test_stage_feedback() -> void:
	print("HIERARCHY STEP: stage selection feedback")
	var doc: Variant = await _new_doc("Feedback")
	var id: String = await _import(doc)
	if id == "":
		await _free_doc(doc)
		return
	var view: Variant = await _new_view(doc)
	_check(view.has_method("selection_feedback"),
		"the stage exposes its selection feedback")
	if not view.has_method("selection_feedback"):
		view.get_parent().queue_free()
		await get_tree().process_frame
		return
	# A geometry part draws its AABB box.
	doc.set_selected_part(id, HEAD)
	var feedback: Dictionary = view.selection_feedback()
	var head: Node3D = doc.get_import_part_node(id, HEAD)
	var expected: AABB = head.global_transform * head.get_aabb()
	_check(feedback.has("aabb") and not feedback.has("dot"),
		"a selected mesh part reports its world AABB")
	_check(_aabb_close(feedback.get("aabb", AABB()), expected),
		"the mesh part feedback AABB matches the part")
	# KeyLight, Cam and the skeleton all select but draw nothing; the 15 px
	# dot must stay for each of them.
	for pair in [[LIGHT, "light"], [CAMERA, "camera"], [SKELETON, "skeleton"]]:
		doc.set_selected_part(id, str(pair[0]))
		var part: Node3D = doc.get_import_part_node(id, str(pair[0]))
		feedback = view.selection_feedback()
		_check(feedback.has("dot") and not feedback.has("aabb"),
			"a visible %s part falls back to the 15 px dot" % str(pair[1]))
		var dot: Vector3 = feedback.get("dot", Vector3.ZERO)
		_check(dot.distance_to(part.global_position) < EPS,
			"the %s dot sits on the part's world position" % str(pair[1]))
	# The fixture's Empty owns ChildMesh, so its subtree has geometry and draws
	# a box. Hide that only mesh: the still-visible Empty is now geometry-less
	# and must fall back to the dot rather than look unselected.
	doc.set_selected_part(id, EMPTY)
	_check(view.selection_feedback().has("aabb"),
		"an empty part with visible child geometry reports the subtree AABB")
	doc.set_import_part_visible(id, CHILD_MESH, false)
	doc.set_selected_part(id, EMPTY)
	feedback = view.selection_feedback()
	var empty_part: Node3D = doc.get_import_part_node(id, EMPTY)
	_check(feedback.has("dot") and not feedback.has("aabb"),
		"a visible geometry-less empty part falls back to the 15 px dot")
	var empty_dot: Vector3 = feedback.get("dot", Vector3.ZERO)
	_check(empty_dot.distance_to(empty_part.global_position) < EPS,
		"the empty part dot sits on its world position")
	doc.set_import_part_visible(id, CHILD_MESH, true)
	# A hidden part draws nothing.
	doc.set_import_part_visible(id, LIGHT, false)
	doc.set_selected_part(id, LIGHT)
	_check(view.selection_feedback().is_empty(),
		"a hidden selected part reports no stage feedback")
	# An ancestor hiding the part is the same as hiding the part itself.
	doc.set_import_part_visible(id, LIGHT, true)
	doc.set_import_part_visible(id, BODY, false)
	doc.set_selected_part(id, HEAD)
	_check(view.selection_feedback().is_empty(),
		"a part hidden by an ancestor draws nothing")
	doc.set_import_part_visible(id, BODY, true)
	# Root objects keep the existing zero-size fallback.
	var empty_id: String = doc.add_empty(Vector3(0.0, 0.4, 0.0))
	var empty_node: Node3D = doc.nodes.get(empty_id)
	var root_feedback: Dictionary = view.selection_feedback()
	_check(root_feedback.has("dot") and not root_feedback.has("aabb"),
		"a selected zero-size root keeps the dot fallback")
	var root_dot: Vector3 = root_feedback.get("dot", Vector3.ZERO)
	_check(root_dot.distance_to(empty_node.global_position) < EPS,
		"the root dot sits on the object's world position")
	doc.set_object_visible(empty_id, false)
	_check(view.selection_feedback().is_empty(),
		"a hidden root draws nothing")
	var cube_id: String = doc.add_primitive("cube")
	_check(cube_id != "", "the mesh root spawns")
	_check(view.selection_feedback().has("aabb"),
		"a selected mesh root keeps its AABB box")
	view.get_parent().queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# Imported empty transform nodes
# -------------------------------------------------------------------------

func _settle() -> void:
	await get_tree().process_frame
	await get_tree().process_frame


func _import_flat(doc: Variant) -> String:
	var imported: Dictionary = Store.import_model(_flat_fixture, str(doc.project_dir), "Flat")
	_check(bool(imported.get("ok", false)),
		"ProjectStore imports the flat hierarchy fixture (%s)" % str(imported.get("error", "")))
	if not bool(imported.get("ok", false)):
		return ""
	var id: String = doc.add_imported(str(imported.get("rel_path", "")), "Flat")
	await get_tree().process_frame
	return id


## The fixture has an articulated empty hierarchy, so the import is adopted as
## a joint-proxy rig. Dragging must move the empty's bone pose, survive the
## per-frame proxy sync, and undo/save through the rig pose.
func _test_empty_part_gizmo() -> void:
	print("HIERARCHY STEP: imported empty part gizmo (joint proxy)")
	var doc: Variant = await _new_doc("EmptyGizmo")
	var id: String = await _import(doc)
	if id == "":
		await _free_doc(doc)
		return
	var view: Variant = await _new_view(doc)
	view.set_tool("move")
	doc.set_selected_part(id, EMPTY)
	await _settle()
	var empty: Node3D = doc.get_import_part_node(id, EMPTY)
	var root: Node3D = doc.nodes.get(id)
	_check(empty != null, "the fixture empty part resolves")
	if empty == null:
		view.get_parent().queue_free()
		await _free_doc(doc)
		return
	var gizmo: Node3D = view.get("_gizmo")
	_check(view._gizmo_target_origin().distance_to(empty.global_position) < EPS,
		"the gizmo targets the selected empty, not the import root")
	_check(gizmo != null and gizmo.global_position.distance_to(empty.global_position) < EPS,
		"the 3D gizmo sits on the empty part")
	var rig: Dictionary = doc.rig_system.get_rig(id)
	_check(bool(rig.get("joint_proxy", false)),
		"the fixture empty is a joint-proxy bone")
	var before := empty.position
	var root_before: Vector3 = root.position
	var history_before: int = doc.history_size()
	var snap_was: bool = doc.snap
	doc.snap = false
	view._start_gizmo("x", view.world_to_screen(empty.global_position))
	view._apply_gizmo_drag(Vector2(30, 0))
	var moved := empty.position
	view._finish_gizmo()
	doc.snap = snap_was
	_check(absf(moved.x - before.x) > 0.0001, "an X drag moves the empty part")
	_check(absf(moved.y - before.y) < 0.0001 and absf(moved.z - before.z) < 0.0001,
		"an X drag leaves the empty's other axes untouched")
	_check(empty.position.distance_to(moved) < 0.0001,
		"the drag updates the empty immediately")
	await _settle()
	_check(empty.position.distance_to(moved) < 0.0001,
		"the moved empty survives the rig proxy frame sync")
	_check(doc.nodes[id].position.distance_to(root_before) < 0.0001,
		"the import root does not move when the empty is dragged")
	_check(doc.history_size() == history_before + 1,
		"one empty gizmo drag is one undo entry")
	doc.undo()
	await _settle()
	empty = doc.get_import_part_node(id, EMPTY)
	_check(empty != null and empty.position.distance_to(before) < 0.0001,
		"undo restores the empty's local transform")
	doc.redo()
	await _settle()
	empty = doc.get_import_part_node(id, EMPTY)
	_check(empty != null and empty.position.distance_to(moved) < 0.0001,
		"redo reapplies the empty's local transform")
	# Rotate around the free ring, then scale on X; each must survive a proxy
	# sync and undo back to the pose before that gesture.
	view.set_tool("rotate")
	doc.set_selected_part(id, EMPTY)
	await _settle()
	empty = doc.get_import_part_node(id, EMPTY)
	var before_rot := empty.quaternion
	view._start_gizmo("free", view.world_to_screen(empty.global_position))
	view._apply_gizmo_drag(Vector2(80, 0))
	var moved_rot := empty.quaternion
	view._finish_gizmo()
	_check(before_rot.angle_to(moved_rot) > 0.001, "the rotate gizmo turns the empty part")
	await _settle()
	_check(empty.quaternion.angle_to(moved_rot) < 0.001,
		"the empty rotation survives the rig proxy frame sync")
	doc.undo()
	await _settle()
	empty = doc.get_import_part_node(id, EMPTY)
	_check(empty != null and empty.quaternion.angle_to(before_rot) < 0.001,
		"undo restores the empty's rotation")
	doc.redo()
	await _settle()
	empty = doc.get_import_part_node(id, EMPTY)
	_check(empty != null and empty.quaternion.angle_to(moved_rot) < 0.001,
		"redo reapplies the empty's rotation")
	view.set_tool("scale")
	await _settle()
	empty = doc.get_import_part_node(id, EMPTY)
	var before_scale := empty.scale
	view._start_gizmo("x", view.world_to_screen(empty.global_position))
	view._apply_gizmo_drag(Vector2(60, 0))
	var moved_scale := empty.scale
	view._finish_gizmo()
	_check(absf(moved_scale.x - before_scale.x) > 0.0001, "an X scale drag scales the empty part")
	_check(absf(moved_scale.y - before_scale.y) < 0.0001
			and absf(moved_scale.z - before_scale.z) < 0.0001,
		"an X scale drag leaves the empty's other axes untouched")
	await _settle()
	_check(empty.scale.distance_to(moved_scale) < 0.0001,
		"the empty scale survives the rig proxy frame sync")
	doc.undo()
	await _settle()
	empty = doc.get_import_part_node(id, EMPTY)
	_check(empty != null and empty.scale.distance_to(before_scale) < 0.0001,
		"undo restores the empty's scale")
	doc.redo()
	await _settle()
	empty = doc.get_import_part_node(id, EMPTY)
	_check(empty != null and empty.scale.distance_to(moved_scale) < 0.0001,
		"redo reapplies the empty's scale")
	# Save/load carries the complete empty pose.
	var final_pos := empty.position
	var final_rot := empty.quaternion
	var final_scale := empty.scale
	var data: Dictionary = doc.to_data()
	var fresh: Variant = await _new_doc("EmptyGizmoLoad")
	fresh.load_project(data, str(doc.project_dir))
	await _settle()
	var fresh_empty: Node3D = fresh.get_import_part_node(id, EMPTY)
	_check(fresh_empty != null, "the empty part resolves after load")
	if fresh_empty != null:
		_check(fresh_empty.position.distance_to(final_pos) < EPS,
			"a saved empty position reapplies on load")
		_check(fresh_empty.quaternion.angle_to(final_rot) < 0.001,
			"a saved empty rotation reapplies on load")
		_check(fresh_empty.scale.distance_to(final_scale) < 0.01,
			"a saved empty scale reapplies on load")
	# Non-empty part rows keep no part gizmo, so a tap on a mesh row can never
	# silently drag the whole import root.
	view.set_tool("move")
	doc.set_selected_part(id, HEAD)
	await _settle()
	var head: Node3D = doc.get_import_part_node(id, HEAD)
	_check(gizmo != null and not gizmo.visible,
		"the gizmo stays hidden for a non-empty imported part")
	if head != null:
		_check(view._hit_gizmo(view.world_to_screen(head.global_position)) == "",
			"a non-empty imported part exposes no gizmo handle")
	view.get_parent().queue_free()
	await _free_doc(doc)
	await _free_doc(fresh)


## The inspector follows the part selection so exact empty transforms can be
## typed, and its fields edit the part rather than the import root.
func _test_part_transform_inspector() -> void:
	print("HIERARCHY STEP: inspector part transform")
	var doc: Variant = await _new_doc("PartInspector")
	var id: String = await _import(doc)
	if id == "":
		await _free_doc(doc)
		return
	var inspector: Variant = InspectorScript.new()
	add_child(inspector)
	inspector.setup(doc)
	await _settle()
	doc.set_selected_part(id, EMPTY)
	await _settle()
	var empty: Node3D = doc.get_import_part_node(id, EMPTY)
	var root: Node3D = doc.nodes.get(id)
	_check(empty != null, "the inspector test empty resolves")
	if empty == null:
		inspector.queue_free()
		await _free_doc(doc)
		return
	var fields: Array = inspector._fields.get("position", [])
	_check(fields.size() == 3, "the inspector builds three position fields")
	if fields.size() == 3:
		_check(absf(float(fields[0].value) - empty.position.x) < EPS
				and absf(float(fields[1].value) - empty.position.y) < EPS
				and absf(float(fields[2].value) - empty.position.z) < EPS,
			"the inspector fields read the empty part's local position")
	_check(inspector._key_buttons.is_empty(),
		"empty part transforms expose no keyframe buttons")
	_check(str(inspector._badge.text) == "EMPTY PART",
		"the inspector badges the selected empty part")
	# The import root stays selected across part taps, so switching rows only
	# emits part_selection_changed. The inspector must rebuild from that signal.
	doc.set_selected_part(id, BODY)
	await _settle()
	_check(inspector._selected_transform_part() == null,
		"a mesh part row leaves the inspector on the import root")
	var root_fields: Array = inspector._fields.get("position", [])
	_check(root_fields.size() == 3
			and absf(float(root_fields[1].value) - root.position.y) < EPS,
		"a mesh part row shows the import root transform")
	_check(str(inspector._badge.text) == "GLTF",
		"a mesh part row keeps the import badge")
	doc.set_selected_part(id, EMPTY)
	await _settle()
	fields = inspector._fields.get("position", [])
	_check(fields.size() == 3
			and absf(float(fields[1].value) - empty.position.y) < EPS,
		"re-selecting the empty part restores its transform fields")
	var before_y := empty.position.y
	var root_before: Vector3 = root.position
	var history_before: int = doc.history_size()
	if fields.size() == 3:
		inspector._on_field_drag_started("position")
		fields[1].value_changed.emit(before_y + 0.5)
		inspector._on_field_drag_ended()
		empty = doc.get_import_part_node(id, EMPTY)
		_check(empty != null and absf(empty.position.y - before_y - 0.5) < 0.01,
			"typing a Y value moves the empty part")
		_check(doc.nodes[id].position.distance_to(root_before) < EPS,
			"the inspector never moves the import root from a part field")
		_check(doc.history_size() == history_before + 1,
			"one part field edit is one undo entry")
		doc.undo()
		await _settle()
		empty = doc.get_import_part_node(id, EMPTY)
		_check(empty != null and absf(empty.position.y - before_y) < EPS,
			"undo restores the inspector-edited empty transform")
	inspector.queue_free()
	await get_tree().process_frame
	await _free_doc(doc)


## A flat import is not auto-adopted as a rig, so the empty transform is stored
## directly on the import object and reapplied on load/undo.
func _test_flat_part_gizmo() -> void:
	print("HIERARCHY STEP: imported empty part gizmo (direct transform)")
	var doc: Variant = await _new_doc("FlatGizmo")
	var id: String = await _import_flat(doc)
	if id == "":
		await _free_doc(doc)
		return
	_check(doc.rig_system.get_rig(id).is_empty(),
		"the flat import is not adopted as a rig")
	var view: Variant = await _new_view(doc)
	view.set_tool("move")
	doc.set_selected_part(id, EMPTY)
	await _settle()
	var empty: Node3D = doc.get_import_part_node(id, EMPTY)
	var root: Node3D = doc.nodes.get(id)
	_check(empty != null, "the flat fixture empty part resolves")
	if empty == null:
		view.get_parent().queue_free()
		await _free_doc(doc)
		return
	_check(view._gizmo_target_origin().distance_to(empty.global_position) < EPS,
		"the gizmo targets the flat import's empty")
	var before := empty.position
	var root_before: Vector3 = root.position
	var snap_was: bool = doc.snap
	doc.snap = false
	view._start_gizmo("x", view.world_to_screen(empty.global_position))
	view._apply_gizmo_drag(Vector2(30, 0))
	var moved := empty.position
	view._finish_gizmo()
	doc.snap = snap_was
	_check(absf(moved.x - before.x) > 0.0001, "an X drag moves the direct empty part")
	await _settle()
	_check(empty.position.distance_to(moved) < 0.0001,
		"the direct empty transform persists across frames")
	_check(doc.nodes[id].position.distance_to(root_before) < 0.0001,
		"the flat import root stays put")
	var obj: Dictionary = doc.get_object(id)
	var overrides: Dictionary = obj.get("part_transforms", {})
	_check(overrides is Dictionary and overrides.has(EMPTY),
		"the direct empty transform is stored on the import object")
	doc.undo()
	await _settle()
	empty = doc.get_import_part_node(id, EMPTY)
	_check(empty != null and empty.position.distance_to(before) < 0.0001,
		"undo restores the direct empty transform")
	doc.redo()
	await _settle()
	empty = doc.get_import_part_node(id, EMPTY)
	_check(empty != null and empty.position.distance_to(moved) < 0.0001,
		"redo reapplies the direct empty transform")
	# Rotation and scale ride the same per-part override record, so they must
	# survive the runtime <-> JSON array conversion too.
	view.set_tool("rotate")
	var before_rot: Quaternion = empty.quaternion
	view._start_gizmo("free", view.world_to_screen(empty.global_position))
	view._apply_gizmo_drag(Vector2(70, 0))
	var moved_rot: Quaternion = empty.quaternion
	view._finish_gizmo()
	_check(before_rot.angle_to(moved_rot) > 0.001,
		"the rotate gizmo turns the direct empty part")
	doc.undo()
	await _settle()
	empty = doc.get_import_part_node(id, EMPTY)
	_check(empty != null and empty.quaternion.angle_to(before_rot) < 0.001,
		"undo restores the direct empty rotation")
	doc.redo()
	await _settle()
	empty = doc.get_import_part_node(id, EMPTY)
	_check(empty != null and empty.quaternion.angle_to(moved_rot) < 0.001,
		"redo reapplies the direct empty rotation")
	view.set_tool("scale")
	var before_scale: Vector3 = empty.scale
	view._start_gizmo("x", view.world_to_screen(empty.global_position))
	view._apply_gizmo_drag(Vector2(60, 0))
	var moved_scale: Vector3 = empty.scale
	view._finish_gizmo()
	_check(absf(moved_scale.x - before_scale.x) > 0.0001,
		"an X scale drag scales the direct empty part")
	doc.undo()
	await _settle()
	empty = doc.get_import_part_node(id, EMPTY)
	_check(empty != null and empty.scale.distance_to(before_scale) < 0.0001,
		"undo restores the direct empty scale")
	doc.redo()
	await _settle()
	empty = doc.get_import_part_node(id, EMPTY)
	_check(empty != null and empty.scale.distance_to(moved_scale) < 0.0001,
		"redo reapplies the direct empty scale")
	var final_pos := empty.position
	var final_rot := empty.quaternion
	var final_scale := empty.scale
	var data: Dictionary = doc.to_data()
	var fresh: Variant = await _new_doc("FlatGizmoLoad")
	fresh.load_project(data, str(doc.project_dir))
	await _settle()
	var fresh_empty: Node3D = fresh.get_import_part_node(id, EMPTY)
	_check(fresh_empty != null, "the flat empty part resolves after load")
	if fresh_empty != null:
		_check(fresh_empty.position.distance_to(final_pos) < EPS,
			"the saved direct empty position reapplies on load")
		_check(fresh_empty.quaternion.angle_to(final_rot) < 0.001,
			"the saved direct empty rotation reapplies on load")
		_check(fresh_empty.scale.distance_to(final_scale) < 0.01,
			"the saved direct empty scale reapplies on load")
	view.get_parent().queue_free()
	await _free_doc(doc)
	await _free_doc(fresh)
