extends Control
## Task 6 graph library suite: saved cubic/preset graphs, project format 5,
## round-trip, id stability, undo ownership and refusal reasons.
##
## One assertion per line, real document state only. The suite ends with
## `SUITE RESULT: PASS` and quits 0; any failure prints `GRAPH LIBRARY FAIL`
## and quits 1.

const DocumentScript = preload("res://src/core/document.gd")
const MainScript = preload("res://src/app/main.gd")

const NEWER_FORMAT := "This project was made with a newer version of Prodot Studio."
const BAKED_SAVE_REASON := "Baked segments carry keys. Convert to cubic before saving."
const BAKED_APPLY_REASON := "Baked segments carry keys. Convert to cubic before applying."
const PLAIN_APPLY_REASON := "Only cubic or preset segments can take a saved graph."
const NO_RECORD_REASON := "Only cubic or preset segments can be saved as graphs."
const NO_KEYS_REASON := "The channel has no keys."
const MISSING_GRAPH_REASON := "The saved graph no longer exists."
const EMPTY_NAME_REASON := "Enter a graph name."
const LONG_NAME_REASON := "Graph names are limited to 48 characters."

var _failures: Array[String] = []
var _checks := 0
var _library_signals := 0


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("GRAPH LIBRARY OK: " + message)
	else:
		_failures.append(message)
		printerr("GRAPH LIBRARY FAIL: " + message)


func _ready() -> void:
	await get_tree().process_frame
	await _test_brief_contract()
	await _test_save_refusals()
	await _test_load_hygiene()
	await _test_rename_and_delete()
	await _test_serialization_round_trip()
	await _test_ids_unique_and_stable()
	await _test_id_floor_survives_delete_round_trip()
	await _test_apply()
	await _test_apply_refusals()
	await _test_graph_accessors()
	await _test_library_only_panel()
	await _test_noop_apply_is_one_step()
	await _test_shell_refuses_newer_project()
	_finish()


func _finish() -> void:
	if _failures.is_empty():
		print("SUITE RESULT: PASS (%d checks)" % _checks)
		get_tree().quit(0)
	else:
		printerr("SUITE RESULT: FAIL (%d failures of %d checks)" % [_failures.size(), _checks])
		get_tree().quit(1)


func _new_doc(title := "Graph Library") -> Node:
	var doc = DocumentScript.new()
	add_child(doc)
	doc.new_project(title, "blank")
	doc.set_fps(30)
	doc.set_duration(2.0)
	return doc


func _seed(doc, id: String, channel := "position") -> String:
	doc.apply_key_edits(id, channel, [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
	], "Seed keys")
	return id


func _on_library_changed() -> void:
	_library_signals += 1


func _count_library_signals(doc) -> void:
	_library_signals = 0
	if not doc.graph_library_changed.is_connected(_on_library_changed):
		doc.graph_library_changed.connect(_on_library_changed)


# -------------------------------------------------------------------------
# Step 1 fixture, verbatim
# -------------------------------------------------------------------------

func _test_brief_contract() -> void:
	print("GRAPH LIBRARY STEP: brief fixture")
	var doc = DocumentScript.new()
	add_child(doc)
	doc.new_project("Graph library", "blank")
	var obj = doc.add_primitive("box", Vector3.ZERO)
	doc.set_fps(30)
	doc.set_duration(2.0)
	doc.apply_key_edits(obj, "position", [
		{"index": -1, "time": 0.0, "value": Vector3.ZERO},
		{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
	], "Seed keys")
	var baked = doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	_check(baked["ok"], "the fixture bakes a cubic segment")
	var start := 0.0
	var end := 1.0
	var saved = doc.save_curve_graph("Soft overshoot", obj, "position", start, end)
	_check(saved["ok"], "save a cubic graph")
	_check(doc.animation_system.graphs().size() == 1, "one saved graph")
	_check(doc.animation_system.graphs()[0]["name"] == "Soft overshoot", "name round-trips")
	_check(not doc.animation_system.graphs()[0].has("object"), "saved graph is channel-agnostic")
	var applied = doc.apply_curve_graph(saved["id"], obj, "position", start, end)
	_check(applied["ok"], "apply the saved graph")
	doc.undo()
	_check(doc.animation_system.graphs().size() == 1, "apply undo does not remove the library")
	doc.redo()
	_check(doc.animation_system.graphs().size() == 1, "redo restores the applied segment")
	doc.queue_free()


# -------------------------------------------------------------------------
# Refusal reasons and failure purity
# -------------------------------------------------------------------------

func _test_save_refusals() -> void:
	print("GRAPH LIBRARY STEP: save refusals")
	var doc = _new_doc()
	_count_library_signals(doc)
	var obj := _seed(doc, doc.add_primitive("box", Vector3.ZERO))
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var accepted = doc.save_curve_graph("Soft overshoot", obj, "position", 0.0, 1.0)
	_check(accepted["ok"] and _library_signals == 1, "a saved graph emits graph_library_changed")
	_check(str(accepted["id"]) == "graph_1", "the first graph id is graph_1")
	_check(doc.last_error == "", "a successful save clears the document error")

	var empty_name = doc.save_curve_graph("   ", obj, "position", 0.0, 1.0)
	_check(not empty_name["ok"], "save refuses an empty name")
	_check(str(empty_name["reason"]) == EMPTY_NAME_REASON, "the empty-name reason is exact")
	_check(doc.last_error == EMPTY_NAME_REASON, "the empty-name reason reaches the document")
	_check(doc.animation_system.last_error == EMPTY_NAME_REASON,
		"the empty-name reason reaches the animation system")

	var long_name = doc.save_curve_graph("x".repeat(49), obj, "position", 0.0, 1.0)
	_check(not long_name["ok"] and str(long_name["reason"]) == LONG_NAME_REASON,
		"save refuses a name over 48 characters")
	var boundary = doc.save_curve_graph("y".repeat(48), obj, "position", 0.0, 1.0)
	_check(boundary["ok"], "a 48-character name is accepted")
	_check(doc.curve_segments().size() == 1, "boundary saves leave the curve metadata untouched")
	_check(doc.delete_curve_graph(str(boundary["id"]))["ok"], "the boundary graph is removed again")

	var baked_obj := _seed(doc, doc.add_primitive("sphere", Vector3.ZERO))
	var engine = doc.bake_engine_ease(baked_obj, "position", 0)
	_check(bool(engine["ok"]), "the fixture bakes an engine-ease segment")

	var depth: int = doc._undo_stack.size()
	var library_size: int = doc.animation_system.graphs().size()
	var signals: int = _library_signals

	var no_record = doc.save_curve_graph("No record", obj, "position", 0.0, 0.5)
	_check(not no_record["ok"] and str(no_record["reason"]) == NO_RECORD_REASON,
		"save refuses a span with no curve record")

	var unknown_channel = doc.save_curve_graph("Channel", obj, "color", 0.0, 1.0)
	_check(not unknown_channel["ok"], "save refuses an unknown channel")

	var baked = doc.save_curve_graph("Baked", baked_obj, "position", 0.0, 1.0)
	_check(not baked["ok"], "save refuses a baked segment")
	_check(str(baked["reason"]) == BAKED_SAVE_REASON, "the baked reason is exact")
	_check(doc.last_error == BAKED_SAVE_REASON, "the baked reason reaches the document")

	_check(doc._undo_stack.size() == depth,
		"refused saves write no history")
	_check(doc.animation_system.graphs().size() == library_size,
		"refused saves never grow the library")
	_check(_library_signals == signals, "refused saves never emit graph_library_changed")
	doc.queue_free()


# -------------------------------------------------------------------------
# Loading a hostile or foreign library
# -------------------------------------------------------------------------

func _test_load_hygiene() -> void:
	print("GRAPH LIBRARY STEP: load hygiene")
	var doc = _new_doc("Hygiene")
	var obj := _seed(doc, doc.add_primitive("box", Vector3.ZERO))
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var data: Dictionary = doc.to_data()
	var keep := {
		"id": "graph_1", "name": "Keep", "family": "preset", "preset": "bounce_out",
		"samples": 0, "restore_transition": 1.0,
	}
	data["graphs"] = [
		keep,
		{"id": "graph_2", "name": "", "family": "preset", "preset": "sine_out",
			"samples": 0, "restore_transition": 1.0},
		{"id": "graph_3", "name": "x".repeat(49), "family": "preset", "preset": "sine_out",
			"samples": 0, "restore_transition": 1.0},
		{"id": "graph_4", "name": "Baked", "family": "baked", "preset": "engine",
			"samples": 3, "restore_transition": 1.0},
		{"id": "graph_5", "name": "No handles", "family": "cubic", "preset": "custom",
			"samples": 0, "restore_transition": 1.0},
		{"id": "graph_6", "name": "Infinite", "family": "cubic", "preset": "custom",
			"x1": INF, "y1": 0.0, "x2": 1.0, "y2": 1.0,
			"samples": 0, "restore_transition": 1.0},
		{"id": "graph_7", "name": "Not finite", "family": "preset", "preset": "sine_out",
			"samples": 0, "restore_transition": NAN},
		{"id": "graph_1", "name": "Duplicate", "family": "preset", "preset": "sine_in",
			"samples": 0, "restore_transition": 1.0},
		{"id": "nonsense", "name": "Bad id", "family": "preset", "preset": "sine_in_out",
			"samples": 0, "restore_transition": 1.0},
		{"id": "graph_9", "name": "Cubic", "family": "cubic", "preset": "custom",
			"x1": 0.2, "y1": 0.8, "x2": 0.8, "y2": 0.2,
			"samples": 0, "restore_transition": 1.0},
	]
	var loaded = DocumentScript.new()
	add_child(loaded)
	_check(loaded.load_project(data), "a project with a messy library still loads")
	var graphs: Array = loaded.animation_system.graphs()
	var names: Array[String] = []
	var ids: Array[String] = []
	for graph in graphs:
		names.append(str(graph.get("name", "")))
		ids.append(str(graph.get("id", "")))
	_check(names == ["Bad id", "Cubic", "Duplicate", "Keep"],
		"only valid library records survive the load")
	_check(not names.has("Baked"), "a baked record is dropped from the library")
	_check(not names.has("No handles"), "a cubic record without handles is dropped")
	_check(not names.has("Infinite") and not names.has("Not finite"),
		"non-finite numbers are dropped")
	_check(ids.size() == 4 and not ids.has("nonsense"), "an invalid id is replaced")
	_check(ids[0] == "graph_3" and ids[1] == "graph_9",
		"a duplicate id gets a fresh unique id while a valid id is kept")
	_check(ids[2] == "graph_2" and ids[3] == "graph_1",
		"the duplicate was renumbered and the original kept its id")
	_check(ids.duplicate().size() == _unique_count(ids), "loaded ids stay unique")
	_check(loaded.animation_system.graph("graph_9").get("family", "") == "cubic",
		"the surviving cubic record keeps its family")
	loaded.queue_free()
	doc.queue_free()


func _unique_count(values: Array) -> int:
	var seen: Dictionary = {}
	for value in values:
		seen[value] = true
	return seen.size()


# -------------------------------------------------------------------------
# Rename and delete ownership
# -------------------------------------------------------------------------

func _test_rename_and_delete() -> void:
	print("GRAPH LIBRARY STEP: rename and delete")
	var doc = _new_doc()
	_count_library_signals(doc)
	var obj := _seed(doc, doc.add_primitive("box", Vector3.ZERO))
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var saved = doc.save_curve_graph("Soft overshoot", obj, "position", 0.0, 1.0)
	var depth: int = doc._undo_stack.size()

	var renamed = doc.rename_curve_graph(str(saved["id"]), "  Settle  ")
	_check(renamed["ok"], "rename accepts a stripped name")
	_check(str(doc.animation_system.graph(str(saved["id"]))["name"]) == "Settle",
		"rename stores the stripped name")
	_check(doc._undo_stack.size() == depth + 1, "rename is one undo entry")
	_check(_library_signals == 2, "rename emits graph_library_changed")
	doc.undo()
	_check(str(doc.animation_system.graph(str(saved["id"]))["name"]) == "Soft overshoot",
		"undo restores the previous name")
	doc.redo()
	_check(str(doc.animation_system.graph(str(saved["id"]))["name"]) == "Settle",
		"redo restores the new name")

	depth = doc._undo_stack.size()
	var signals: int = _library_signals
	var empty = doc.rename_curve_graph(str(saved["id"]), "   ")
	_check(not empty["ok"] and str(empty["reason"]) == EMPTY_NAME_REASON,
		"rename refuses an empty name")
	var long = doc.rename_curve_graph(str(saved["id"]), "z".repeat(49))
	_check(not long["ok"] and str(long["reason"]) == LONG_NAME_REASON,
		"rename refuses a name over 48 characters")
	var missing = doc.rename_curve_graph("graph_99", "Ghost")
	_check(not missing["ok"] and str(missing["reason"]) == MISSING_GRAPH_REASON,
		"rename refuses a missing graph")
	_check(doc._undo_stack.size() == depth and _library_signals == signals,
		"refused renames write no history and emit no signal")
	_check(str(doc.animation_system.graph(str(saved["id"]))["name"]) == "Settle",
		"a refused rename never touches the library")

	depth = doc._undo_stack.size()
	var deleted = doc.delete_curve_graph(str(saved["id"]))
	_check(deleted["ok"], "delete removes a saved graph")
	_check(doc.animation_system.graphs().is_empty(), "the library is empty after delete")
	_check(doc._undo_stack.size() == depth + 1, "delete is one undo entry")
	_check(_library_signals == signals + 1, "delete emits graph_library_changed")
	doc.undo()
	_check(doc.animation_system.graphs().size() == 1, "undo restores a deleted graph")
	_check(str(doc.animation_system.graphs()[0]["name"]) == "Settle", "the restored graph keeps its name")
	doc.redo()
	_check(doc.animation_system.graphs().is_empty(), "redo removes the graph again")

	depth = doc._undo_stack.size()
	var missing_delete = doc.delete_curve_graph(str(saved["id"]))
	_check(not missing_delete["ok"] and str(missing_delete["reason"]) == MISSING_GRAPH_REASON,
		"delete refuses a missing graph")
	_check(doc._undo_stack.size() == depth, "a refused delete writes no history")
	doc.queue_free()


# -------------------------------------------------------------------------
# Project format 5 and round-trip
# -------------------------------------------------------------------------

func _test_serialization_round_trip() -> void:
	print("GRAPH LIBRARY STEP: format 5 round trip")
	_check(int(DocumentScript.FORMAT_VERSION) == 5, "the project format constant is 5")
	var doc = _new_doc("Round Trip")
	var obj := _seed(doc, doc.add_primitive("box", Vector3.ZERO))
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var cubic = doc.save_curve_graph("Soft overshoot", obj, "position", 0.0, 1.0)
	var preset_obj := _seed(doc, doc.add_primitive("sphere", Vector3.ZERO), "scale")
	doc.bake_curve_family_segment(preset_obj, "scale", 0.0, 1.0, "bounce_out")
	var preset = doc.save_curve_graph("Bounce in", preset_obj, "scale", 0.0, 1.0)
	var data: Dictionary = doc.to_data()
	_check(int(data.get("format", 0)) == 5, "a save writes format 5")
	_check(data.has("graphs") and (data["graphs"] as Array).size() == 2,
		"the project root carries the graph library")
	var clips: Array = data.get("clips", [])
	_check(not clips.is_empty() and not (clips[0] as Dictionary).has("graphs"),
		"the library is not nested inside a clip")

	var loaded = DocumentScript.new()
	add_child(loaded)
	_check(loaded.load_project(data), "the format-5 project loads")
	_check(loaded.last_load_error == "", "a successful load clears the load error")
	var graphs: Array = loaded.animation_system.graphs()
	_check(graphs.size() == 2, "both saved graphs survive the round trip")
	_check(str(graphs[0].get("name", "")) == "Bounce in"
		and str(graphs[1].get("name", "")) == "Soft overshoot",
		"graphs() sorts the loaded library by name")
	var loaded_cubic: Dictionary = loaded.animation_system.graph(str(cubic["id"]))
	_check(str(loaded_cubic.get("family", "")) == "cubic", "the cubic family round-trips")
	_check(absf(float(loaded_cubic.get("x1", -1.0)) - 0.2) < 0.000001
		and absf(float(loaded_cubic.get("y2", -1.0)) - 0.2) < 0.000001,
		"the cubic handles round-trip")
	var loaded_preset: Dictionary = loaded.animation_system.graph(str(preset["id"]))
	_check(str(loaded_preset.get("family", "")) == "preset"
		and str(loaded_preset.get("preset", "")) == "bounce_out",
		"the preset family and id round-trip")
	_check(loaded.to_data()["graphs"] == data["graphs"],
		"serializing the loaded library reproduces the saved bytes")

	# 0.1.5 projects: format 4, no library key.
	var legacy: Dictionary = data.duplicate(true)
	legacy["format"] = 4
	legacy.erase("graphs")
	var old = DocumentScript.new()
	add_child(old)
	_check(old.load_project(legacy), "a format-4 project loads")
	_check(old.animation_system.graphs().is_empty(), "a format-4 project opens with an empty library")
	_check(int(old.to_data().get("format", 0)) == 5, "a loaded format-4 project saves as format 5")
	_check(old.curve_segments().size() == 2,
		"the format-4 curve metadata still loads")

	# A file from the future is refused before any state is touched.
	var future: Dictionary = data.duplicate(true)
	future["format"] = 6
	var guarded = _new_doc("Keep me")
	var before_objects: int = guarded.objects.size()
	var before_depth: int = guarded._undo_stack.size()
	_check(not guarded.load_project(future), "a format-6 project is refused")
	_check(str(guarded.last_load_error) == NEWER_FORMAT,
		"the refusal uses the exact newer-version message")
	_check(str(guarded.title) == "Keep me" and guarded.objects.size() == before_objects,
		"a refused load changes nothing")
	_check(guarded._undo_stack.size() == before_depth, "a refused load leaves history untouched")
	_check(guarded.animation_system.graphs().is_empty(), "a refused load publishes no library")
	_check(int(guarded.to_data().get("format", 0)) == 5, "a refused load keeps the document on format 5")
	_check(guarded.load_project(data), "a valid project still loads after a refusal")
	_check(guarded.last_load_error == "", "a later success clears the refusal message")

	# A project without a format key is the oldest supported file.
	var ancient: Dictionary = data.duplicate(true)
	ancient.erase("format")
	ancient.erase("graphs")
	_check(old.load_project(ancient), "a project with no format key loads as v1")
	_check(old.animation_system.graphs().is_empty(), "an unversioned project has an empty library")
	doc.queue_free()
	loaded.queue_free()
	old.queue_free()
	guarded.queue_free()


# -------------------------------------------------------------------------
# Graph ids
# -------------------------------------------------------------------------

func _test_ids_unique_and_stable() -> void:
	print("GRAPH LIBRARY STEP: graph ids")
	var doc = _new_doc()
	var obj := _seed(doc, doc.add_primitive("box", Vector3.ZERO))
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var first = doc.save_curve_graph("First", obj, "position", 0.0, 1.0)
	var second = doc.save_curve_graph("Second", obj, "position", 0.0, 1.0)
	_check(str(first["id"]) == "graph_1" and str(second["id"]) == "graph_2",
		"graph ids count up from graph_1")
	_check(str(first["id"]) != str(second["id"]), "graph ids are unique")

	var loaded = DocumentScript.new()
	add_child(loaded)
	loaded.load_project(doc.to_data())
	_check(str(loaded.animation_system.graph("graph_1").get("name", "")) == "First"
		and str(loaded.animation_system.graph("graph_2").get("name", "")) == "Second",
		"graph ids are stable across save and load")
	var third = loaded.save_curve_graph("Third", obj, "position", 0.0, 1.0)
	_check(str(third["id"]) == "graph_3",
		"saving after a load continues the id sequence instead of reusing one")
	loaded.delete_curve_graph(str(third["id"]))
	var fourth = loaded.save_curve_graph("Fourth", obj, "position", 0.0, 1.0)
	_check(str(fourth["id"]) == "graph_4", "a deleted graph id is never reused")
	var reloaded = DocumentScript.new()
	add_child(reloaded)
	reloaded.load_project(loaded.to_data())
	var fifth = reloaded.save_curve_graph("Fifth", obj, "position", 0.0, 1.0)
	_check(str(fifth["id"]) == "graph_5", "the id floor survives a second load")
	doc.queue_free()
	loaded.queue_free()
	reloaded.queue_free()


## Deleting the highest id must not lower the id floor, even across a save and
## load where only surviving records are present to recompute it from.
func _test_id_floor_survives_delete_round_trip() -> void:
	print("GRAPH LIBRARY STEP: id floor round trip")
	var doc = _new_doc()
	var obj := _seed(doc, doc.add_primitive("box", Vector3.ZERO))
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var first = doc.save_curve_graph("First", obj, "position", 0.0, 1.0)
	var second = doc.save_curve_graph("Second", obj, "position", 0.0, 1.0)
	_check(str(first["id"]) == "graph_1" and str(second["id"]) == "graph_2",
		"the id fixture saves graph_1 and graph_2")
	var deleted_id := str(second["id"])
	var removed = doc.delete_curve_graph(deleted_id)
	_check(removed["ok"], "the highest id can be deleted")
	var saved: Dictionary = doc.to_data()
	_check(int(saved.get("next_graph_id", 0)) == 3,
		"the next graph id is persisted with the project data")

	var loaded = DocumentScript.new()
	add_child(loaded)
	_check(loaded.load_project(saved), "the project with the deleted graph reloads")
	var surviving: Array = []
	for record in loaded.animation_system.graphs():
		surviving.append(str(record.get("id", "")))
	_check(not surviving.has(deleted_id),
		"the deleted graph stays gone after a round trip")
	var replacement = loaded.save_curve_graph("Replacement", obj, "position", 0.0, 1.0)
	_check(replacement["ok"], "a graph can be saved after the round trip")
	_check(str(replacement["id"]) != deleted_id,
		"a deleted id is not reused after a round trip")
	_check(str(replacement["id"]) == "graph_3",
		"the persisted id floor continues the sequence instead of restarting")
	var all_ids: Array = []
	for record in loaded.animation_system.graphs():
		all_ids.append(str(record.get("id", "")))
	_check(all_ids.size() == 2 and all_ids[0] != all_ids[1],
		"all ids in the reloaded library remain unique")
	doc.queue_free()
	loaded.queue_free()


# -------------------------------------------------------------------------
# Applying a saved graph
# -------------------------------------------------------------------------

func _test_apply() -> void:
	print("GRAPH LIBRARY STEP: apply")
	var doc = _new_doc()
	_count_library_signals(doc)
	var obj := _seed(doc, doc.add_primitive("box", Vector3.ZERO))
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var saved = doc.save_curve_graph("Soft overshoot", obj, "position", 0.0, 1.0)
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.42, 0.0, 0.58, 1.0)
	var signals: int = _library_signals
	var depth: int = doc._undo_stack.size()

	var applied = doc.apply_curve_graph(str(saved["id"]), obj, "position", 0.0, 1.0)
	_check(applied["ok"], "apply rewrites a matching cubic span")
	_check(doc.get_channel_keys(obj, "position").size() == 2, "apply keeps only 2 endpoint keys")
	_check(str(applied.get("id", "")) == str(saved["id"]), "apply returns the saved graph id")
	_check(applied.has("reason") and applied.has("message"), "apply keeps the bake result shape")
	_check(doc.last_error == "", "a successful apply clears the document error")
	_check(doc._undo_stack.size() == depth + 1, "apply is one undo entry")
	_check(_library_signals == signals, "apply never emits graph_library_changed")
	var record: Dictionary = doc.curve_segment_at(obj, "position", 0.5)
	_check(absf(float(record.get("x1", -1.0)) - 0.2) < 0.000001
		and absf(float(record.get("y2", -1.0)) - 0.2) < 0.000001,
		"apply writes the saved cubic handles")
	_check(doc.animation_system.graphs().size() == 1, "applying keeps the library")
	doc.undo()
	record = doc.curve_segment_at(obj, "position", 0.5)
	_check(absf(float(record.get("x1", -1.0)) - 0.42) < 0.000001,
		"undo restores the curve that was there before the apply")
	doc.redo()
	record = doc.curve_segment_at(obj, "position", 0.5)
	_check(absf(float(record.get("x1", -1.0)) - 0.2) < 0.000001,
		"redo restores the applied curve")

	var preset_obj := _seed(doc, doc.add_primitive("sphere", Vector3.ZERO), "scale")
	doc.bake_curve_family_segment(preset_obj, "scale", 0.0, 1.0, "bounce_out")
	var preset = doc.save_curve_graph("Bounce", preset_obj, "scale", 0.0, 1.0)
	depth = doc._undo_stack.size()
	var preset_applied = doc.apply_curve_graph(str(preset["id"]), obj, "position", 0.0, 1.0)
	_check(preset_applied["ok"], "a preset graph applies to a cubic span")
	_check(doc._undo_stack.size() == depth + 1, "a preset apply is one undo entry")
	record = doc.curve_segment_at(obj, "position", 0.5)
	_check(str(record.get("family", "")) == "preset"
		and str(record.get("preset", "")) == "bounce_out",
		"a preset apply replaces the record with the preset family")
	doc.undo()
	record = doc.curve_segment_at(obj, "position", 0.5)
	_check(str(record.get("family", "")) == "cubic", "undo restores the cubic record")
	doc.queue_free()


func _test_apply_refusals() -> void:
	print("GRAPH LIBRARY STEP: apply refusals")
	var doc = _new_doc()
	var obj := _seed(doc, doc.add_primitive("box", Vector3.ZERO))
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var saved = doc.save_curve_graph("Soft overshoot", obj, "position", 0.0, 1.0)
	var plain_obj := _seed(doc, doc.add_primitive("sphere", Vector3.ZERO))
	var baked_obj := _seed(doc, doc.add_primitive("cone", Vector3.ZERO))
	doc.bake_engine_ease(baked_obj, "position", 0)
	var before: Array = doc.curve_segments()
	var depth: int = doc._undo_stack.size()

	var missing = doc.apply_curve_graph("graph_99", obj, "position", 0.0, 1.0)
	_check(not missing["ok"], "apply refuses a missing graph")
	_check(str(missing["reason"]) == MISSING_GRAPH_REASON, "the missing-graph reason is exact")
	_check(doc.last_error == MISSING_GRAPH_REASON, "the missing-graph reason reaches the document")
	_check(doc.curve_segments() == before and doc._undo_stack.size() == depth,
		"a refused missing-id apply changes nothing")

	var plain = doc.apply_curve_graph(str(saved["id"]), plain_obj, "position", 0.0, 1.0)
	_check(plain["ok"], "apply succeeds on a plain two-keyframe span")
	_check(doc.get_channel_keys(plain_obj, "position").size() == 2,
		"plain-span apply keeps only the 2 endpoint keys")
	doc.undo()
	_check(doc.curve_segments() == before, "undo restores the plain span cleanly")
	depth = doc._undo_stack.size()

	var bad_span = doc.apply_curve_graph(str(saved["id"]), plain_obj, "position", 0.0, 0.5)
	_check(not bad_span["ok"], "apply refuses a non-existent endpoint span")
	_check(doc.curve_segments() == before and doc._undo_stack.size() == depth,
		"a refused bad-span apply changes nothing")

	var no_keys = doc.apply_curve_graph(str(saved["id"]), plain_obj, "scale", 0.0, 1.0)
	_check(not no_keys["ok"], "apply refuses a channel with no keys")
	_check(str(no_keys["reason"]) == NO_KEYS_REASON, "the no-keys reason is exact")
	_check(doc.curve_segments() == before and doc._undo_stack.size() == depth,
		"a refused no-keys apply changes nothing")

	var baked = doc.apply_curve_graph(str(saved["id"]), baked_obj, "position", 0.0, 1.0)
	_check(not baked["ok"], "apply refuses a baked target")
	_check(str(baked["reason"]) == BAKED_APPLY_REASON, "the baked-target reason is exact")
	_check(doc.last_error == BAKED_APPLY_REASON, "the baked-target reason reaches the document")
	_check(doc.curve_segments() == before and doc._undo_stack.size() == depth,
		"a refused baked-target apply changes nothing")

	var accepted = doc.apply_curve_graph(str(saved["id"]), obj, "position", 0.0, 1.0)
	_check(accepted["ok"] and doc.last_error == "",
		"a real apply after refusals succeeds and clears the error")
	doc.queue_free()


# -------------------------------------------------------------------------
# Accessors
# -------------------------------------------------------------------------

func _test_graph_accessors() -> void:
	print("GRAPH LIBRARY STEP: accessors")
	var doc = _new_doc()
	var obj := _seed(doc, doc.add_primitive("box", Vector3.ZERO))
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var zeta = doc.save_curve_graph("Zeta", obj, "position", 0.0, 1.0)
	doc.save_curve_graph("Alpha", obj, "position", 0.0, 1.0)
	doc.save_curve_graph("Alpha", obj, "position", 0.0, 1.0)
	var graphs: Array = doc.animation_system.graphs()
	_check(graphs.size() == 3, "the whole library is listed")
	_check(str(graphs[0].get("id", "")) == "graph_2"
		and str(graphs[1].get("id", "")) == "graph_3"
		and str(graphs[2].get("name", "")) == "Zeta",
		"graphs() sorts by name and breaks ties by id")
	_check(doc.animation_system.graph("graph_99").is_empty(),
		"an unknown graph id returns an empty dictionary")
	var copy: Dictionary = doc.animation_system.graph(str(zeta["id"]))
	copy["name"] = "Mutated"
	_check(str(doc.animation_system.graph(str(zeta["id"])).get("name", "")) == "Zeta",
		"graph() returns a deep copy")
	graphs[2]["name"] = "Mutated"
	_check(str(doc.animation_system.graphs()[2].get("name", "")) == "Zeta",
		"graphs() returns deep copies")
	var agnostic := true
	for graph in doc.animation_system.graphs():
		for key in ["object", "channel", "start", "end"]:
			if (graph as Dictionary).has(key):
				agnostic = false
	_check(agnostic, "no saved graph carries object, channel or span keys")
	doc.queue_free()


# -------------------------------------------------------------------------
# Library-only panel: cards select, the picker disables drag/overflow
# -------------------------------------------------------------------------

func _test_library_only_panel() -> void:
	print("GRAPH LIBRARY STEP: library-only panel")
	var doc = _new_doc()
	var obj := _seed(doc, doc.add_primitive("box", Vector3.ZERO))
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var saved = doc.save_curve_graph("Library card", obj, "position", 0.0, 1.0)
	var graph_id := str(saved.get("id", ""))
	var packed = load("res://src/ui/scenes/saved_graphs_panel.tscn")
	var library = packed.instantiate()
	add_child(library)
	await get_tree().process_frame
	library.setup(doc)
	await get_tree().process_frame
	var card = library.card(graph_id)
	_check(card != null and not card.select_button().disabled,
		"a library card exposes its Edit action with no panel-side gating")
	_check(card != null and card.edit_button().text == "Edit",
		"the library card action is named Edit")
	_check(card != null and card.overflow_button().visible,
		"a library card keeps its Rename/Delete overflow")
	_check(card != null and card._get_drag_data(Vector2.ZERO) == null,
		"drag starts muted until the timeline offers a target")
	library.set_drop_available(true, "")
	library.set_drop_available(true, "")
	_check(card._get_drag_data(Vector2.ZERO)
			== {"type": "kinema_curve_graph", "id": graph_id},
		"an available drop target enables the real payload")
	library.set_drop_available(false, "Select a clip segment first.")
	_check(card._get_drag_data(Vector2.ZERO) == null,
		"a muted drop target returns no drag data")

	var selected: Array = []
	library.graph_selected.connect(func(id: String) -> void: selected.append(id))
	card.select_button().pressed.emit()
	_check(selected == [graph_id], "a card tap emits the selection request")
	_check(doc.curve_segment_at(obj, "position", 0.5).get("family", "") == "cubic",
		"the panel alone never mutates the document")

	_check(not library.edit_bar_visible(),
		"the Update/Save As bar stays hidden until the editor starts editing")
	library.set_editing(graph_id, "Library card")
	_check(library.editing_graph_id() == graph_id,
		"the panel records the real editing graph")
	_check(library.title_text() == "Editing Library card",
		"the panel header names the editing graph")
	_check(library.edit_bar_visible(),
		"the Update/Save As bar is visible while editing")
	var update_button: Button = library.update_button()
	var save_as_button: Button = library.save_as_button()
	_check(update_button != null and update_button.text == "Update"
			and update_button.custom_minimum_size.y >= 43.5,
		"Update is a real 44 dp action")
	_check(save_as_button != null and save_as_button.text == "Save As"
			and save_as_button.custom_minimum_size.y >= 43.5,
		"Save As is a real 44 dp action")
	library.set_update_enabled(false, "The edited segment is no longer selected.")
	_check(update_button.disabled and save_as_button.disabled,
		"one gate disables both editing actions")
	library.clear_editing()
	_check(not library.edit_bar_visible() and library.editing_graph_id() == "",
		"leaving edit mode hides the bar and clears the graph id")

	library.set_picker_mode(true)
	_check(not (library.get_node("%Header") as Control).visible,
		"picker mode hides the panel header")
	_check(not card.overflow_button().visible,
		"picker mode hides the card overflow")
	_check(card._get_drag_data(Vector2.ZERO) == null,
		"picker mode disables drag")
	_check(library.card(graph_id) != null and not library.empty_visible(),
		"picker mode keeps the real cards")
	library.set_picker_mode(false)
	_check((library.get_node("%Header") as Control).visible
			and card.overflow_button().visible,
		"leaving picker mode restores the library header and overflow")
	library.queue_free()
	await get_tree().process_frame
	doc.queue_free()


# -------------------------------------------------------------------------
# Recording guard: a no-op apply is still one undo step
# -------------------------------------------------------------------------

func _test_noop_apply_is_one_step() -> void:
	print("GRAPH LIBRARY STEP: no-op apply")
	var doc = _new_doc()
	var obj := _seed(doc, doc.add_primitive("box", Vector3.ZERO))
	doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
	var saved = doc.save_curve_graph("Soft overshoot", obj, "position", 0.0, 1.0)
	var depth: int = doc._undo_stack.size()
	var applied = doc.apply_curve_graph(str(saved["id"]), obj, "position", 0.0, 1.0)
	_check(applied["ok"], "re-applying the same shape succeeds")
	_check(doc._undo_stack.size() == depth + 1,
		"a successful apply is always one undo entry, even when the shape matches")
	doc.undo()
	_check(doc.animation_system.graphs().size() == 1,
		"undoing a no-op apply keeps the library")
	var record: Dictionary = doc.curve_segment_at(obj, "position", 0.5)
	_check(str(record.get("family", "")) == "cubic", "the segment survives the undo")
	doc.queue_free()


# -------------------------------------------------------------------------
# The shell refuses a project from the future without building an editor
# -------------------------------------------------------------------------

func _test_shell_refuses_newer_project() -> void:
	print("GRAPH LIBRARY STEP: shell format gate")
	var doc = _new_doc("Future Gate")
	var record: Dictionary = Store.create_record("Future Gate")
	var project_id := str(record.get("id", ""))
	_check(project_id != "", "the shell fixture gets a project record")
	doc.project_id = project_id
	doc.project_dir = str(record.get("path", ""))
	_check(Store.save_project(doc), "the shell fixture saves a project")
	var path := str(record.get("path", "")).path_join("project.json")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	_check(parsed is Dictionary, "the shell fixture is valid JSON")
	if parsed is Dictionary:
		(parsed as Dictionary)["format"] = 6
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file != null:
			file.store_string(JSON.stringify(parsed))
			file.close()

	var main = MainScript.new()
	add_child(main)
	await get_tree().process_frame
	main._on_open_project_requested(project_id)
	await get_tree().process_frame
	_check(main._editor == null, "the shell builds no editor for a newer project")
	_check(not main._opening, "the shell clears its opening latch after a refusal")
	_check(str(main._home._overlay.toast_text()).begins_with(NEWER_FORMAT),
		"the shell surfaces the exact newer-version message")
	main.queue_free()
	await get_tree().process_frame
	Store.delete_project(project_id)
	doc.queue_free()
