extends RefCounted
## Multi-clip animation subsystem.
##
## Clips own Animation resources. Layers own strips that reference clips. The
## document keeps `doc.duration`/`doc.current_time` clip-local and the system
## owns the global sequence clock. Only one of the two clocks runs at a time.
##
## Ownership: `Document` creates one instance in `_init()` and never frees it
## during `_clear_runtime()`; `reset()` clears subsystem state instead.

const ClipMixerScript = preload("res://src/core/clip_mixer.gd")
const SpeedCurveScript = preload("res://src/core/speed_curve.gd")
const POSITION := Animation.TYPE_POSITION_3D
const ROTATION := Animation.TYPE_ROTATION_3D
const SCALE := Animation.TYPE_SCALE_3D
const SUPPORTED_TYPES := [POSITION, ROTATION, SCALE]
const MIN_DURATION := 0.04
const IMPORTED_LAYER := "Imported"
const CHANNELS := ["position", "rotation", "scale"]
const CURVE_GRAPH_FAMILIES := ["cubic", "preset"]
const GRAPH_NAME_LIMIT := 48
const BAKED_SAVE_REASON := "Baked segments carry keys. Convert to cubic before saving."
const BAKED_APPLY_REASON := "Baked segments carry keys. Convert to cubic before applying."
const GRAPH_MISSING_REASON := "The saved graph no longer exists."
const GRAPH_NAME_EMPTY_REASON := "Enter a graph name."
const GRAPH_NAME_LONG_REASON := "Graph names are limited to 48 characters."
const GRAPH_SAVE_MISSING_REASON := "Only cubic or preset segments can be saved as graphs."
const GRAPH_SAVE_INVALID_REASON := "The curve record is not a valid graph."
const GRAPH_APPLY_PLAIN_REASON := "Only cubic or preset segments can take a saved graph."
const GRAPH_APPLY_SPAN_REASON := "The target span is invalid."

var _document = null
var _clips: Dictionary = {}
var _layers: Array = []
var _active_clip := ""
var _active_layer := ""
var _sequence_time := 0.0
var _sequence_playing := false
var _next_clip := 1
var _next_layer := 1
var _next_strip := 1
var _silent := false
## Saved curve graphs are project data, not clip data: one channel-agnostic
## library per project, owned here and serialized by `to_data()`.
var _graphs: Array = []
var _next_graph_id := 1

## Last concrete reason a destructive operation was refused.
var last_error := ""


func setup(document) -> void:
	_document = document


func reset() -> void:
	_clear_model()
	_sequence_time = 0.0
	_sequence_playing = false
	_silent = false
	last_error = ""


func _clear_model() -> void:
	_clips.clear()
	_layers.clear()
	_graphs.clear()
	_active_clip = ""
	_active_layer = ""
	_next_clip = 1
	_next_layer = 1
	_next_strip = 1
	_next_graph_id = 1


# -------------------------------------------------------------------------
# Clip model
# -------------------------------------------------------------------------

func ensure_default_clip() -> void:
	if not _clips.is_empty():
		_ensure_active()
		return
	var anim: Animation = null
	if _document != null and _document.animation != null:
		anim = _document.animation
	if anim == null:
		anim = Animation.new()
		anim.length = _document_duration()
		anim.loop_mode = Animation.LOOP_LINEAR if _document_loop() else Animation.LOOP_NONE
	var clip_id := _new_clip_id()
	_clips[clip_id] = {"id": clip_id, "name": "Take 01", "animation": anim, "curve_segments": []}
	_active_clip = clip_id
	_ensure_default_layer(anim.length)


func _ensure_default_layer(duration: float) -> void:
	if not _layers.is_empty():
		return
	var layer_id := "layer_base"
	if _layer_exists(layer_id):
		layer_id = _new_layer_id()
	var clip_id := _active_clip if _clips.has(_active_clip) else _first_clip_id()
	if clip_id == "":
		return
	var strip := {
		"id": _new_strip_id(),
		"clip": clip_id,
		"start": 0.0,
		"trim_start": 0.0,
		"trim_end": maxf(MIN_DURATION, duration),
		"speed": 1.0,
		"repeat": 1.0,
		"weight": 1.0,
		"fade_in": 0.0,
		"fade_out": 0.0,
		"ease": 1.0,
	}
	_layers.append({
		"id": layer_id,
		"name": "Base",
		"weight": 1.0,
		"blend": "override",
		"muted": false,
		"solo": false,
		"strips": [strip],
	})
	_active_layer = layer_id


func _ensure_active() -> void:
	if _clips.is_empty():
		var anim := Animation.new()
		anim.length = _document_duration()
		anim.loop_mode = Animation.LOOP_LINEAR if _document_loop() else Animation.LOOP_NONE
		var clip_id := _new_clip_id()
		_clips[clip_id] = {"id": clip_id, "name": "Take 01", "animation": anim, "curve_segments": []}
	if not _clips.has(_active_clip):
		_active_clip = _first_clip_id()
	if _layers.is_empty():
		_ensure_default_layer(_clip_length(_active_clip))
	else:
		if not _layer_exists(_active_layer):
			_active_layer = str(_layers[0].get("id", ""))
		for layer in _layers:
			if not layer.get("strips", []) is Array:
				layer["strips"] = []
			var valid: Array = []
			for strip in layer.get("strips", []):
				if not strip is Dictionary:
					continue
				if _clips.has(str(strip.get("clip", ""))):
					valid.append(strip)
				else:
					push_warning("Prodot Studio: dropped a strip that referenced a missing clip.")
			layer["strips"] = valid


func create_clip(name: String, duration: float) -> String:
	var clip_id := _new_clip_id()
	var anim := Animation.new()
	anim.length = maxf(MIN_DURATION, duration)
	anim.loop_mode = Animation.LOOP_LINEAR if _document_loop() else Animation.LOOP_NONE
	_clips[clip_id] = {
		"id": clip_id,
		"name": _unique_clip_name(name if name.strip_edges() != "" else "Clip"),
		"animation": anim,
		"curve_segments": [],
	}
	if _active_clip == "":
		_active_clip = clip_id
	_notify_clips()
	return clip_id


func duplicate_clip(id: String) -> String:
	if not _clips.has(id):
		last_error = "The clip no longer exists."
		return ""
	var source: Dictionary = _clips[id]
	var source_anim: Animation = source.get("animation")
	if source_anim == null:
		return ""
	var copy: Animation = source_anim.duplicate(true)
	if copy == null:
		copy = Animation.new()
		copy.length = source_anim.length
		copy.loop_mode = source_anim.loop_mode
	var clip_id := _new_clip_id()
	_clips[clip_id] = {
		"id": clip_id,
		"name": _unique_clip_name(str(source.get("name", "Clip")) + " Copy"),
		"animation": copy,
		"curve_segments": (source.get("curve_segments", []) as Array).duplicate(true),
	}
	_notify_clips()
	return clip_id


func delete_clip(id: String) -> bool:
	last_error = ""
	if not _clips.has(id):
		last_error = "The clip no longer exists."
		return false
	if _clips.size() <= 1:
		last_error = "A project needs at least one clip."
		return false
	for layer in _layers:
		for strip in layer.get("strips", []):
			if str(strip.get("clip", "")) == id:
				last_error = "Clip '%s' is used by a strip. Delete the strip first." % str(_clips[id].get("name", id))
				return false
	_clips.erase(id)
	if _active_clip == id:
		_active_clip = _first_clip_id()
	_notify_clips()
	return true


func rename_clip(id: String, name: String) -> void:
	if not _clips.has(id):
		return
	var clean := name.strip_edges()
	if clean == "":
		return
	_clips[id]["name"] = clean
	_notify_clips()


func clip_ids() -> PackedStringArray:
	return PackedStringArray(_clips.keys())


func get_clip(id: String) -> Dictionary:
	if not _clips.has(id):
		return {}
	var clip: Dictionary = _clips[id]
	var anim: Animation = clip.get("animation")
	return {
		"id": id,
		"name": str(clip.get("name", "")),
		"duration": maxf(MIN_DURATION, anim.length) if anim != null else MIN_DURATION,
		"loop": anim != null and anim.loop_mode != Animation.LOOP_NONE,
		"track_count": anim.get_track_count() if anim != null else 0,
	}


func animation_for(id: String) -> Animation:
	if not _clips.has(id):
		return null
	return _clips[id].get("animation")


## Curve metadata belongs to the active clip. Callers always get a deep copy so
## a caller editing a returned record cannot mutate a clip without a save/edit.
func curve_segments() -> Array:
	var clip: Dictionary = _clips.get(_active_clip, {})
	return (clip.get("curve_segments", []) as Array).duplicate(true)


func set_curve_segments(segments: Array) -> void:
	if not _clips.has(_active_clip):
		return
	var clean: Array = []
	for raw in segments:
		if raw is Dictionary:
			var seg := _sanitize_curve_segment(raw)
			if not seg.is_empty():
				clean.append(seg)
	_clips[_active_clip]["curve_segments"] = clean


func _sanitize_curve_segment(raw: Dictionary) -> Dictionary:
	## Fixed-key record in the format-4 spec order. Unknown families, invalid
	## spans and non-finite numbers are dropped instead of corrupting the clip.
	var object_id := str(raw.get("object", ""))
	var channel := str(raw.get("channel", ""))
	if object_id == "" or not channel in ["position", "rotation", "scale"]:
		return {}
	var start_value: Variant = raw.get("start", null)
	var end_value: Variant = raw.get("end", null)
	if not (start_value is float or start_value is int) or not (end_value is float or end_value is int):
		return {}
	var start := float(start_value)
	var end := float(end_value)
	if not is_finite(start) or not is_finite(end) or end <= start:
		return {}
	var family := str(raw.get("family", ""))
	if not family in ["cubic", "preset", "baked"]:
		return {}
	var preset := str(raw.get("preset", ""))
	if preset == "":
		return {}
	var samples_value: Variant = raw.get("samples", null)
	if not (samples_value is float or samples_value is int):
		return {}
	var samples := int(samples_value)
	if samples < 0:
		return {}
	var restore_value: Variant = raw.get("restore_transition", null)
	if not (restore_value is float or restore_value is int):
		return {}
	var restore := float(restore_value)
	if not is_finite(restore):
		return {}
	restore = clampf(restore, 0.0, 4.0)
	var out := {
		"object": object_id,
		"channel": channel,
		"start": start,
		"end": end,
		"family": family,
	}
	if family == "cubic":
		var handles: Array = []
		for key in ["x1", "y1", "x2", "y2"]:
			var value: Variant = raw.get(key, null)
			if not (value is float or value is int):
				return {}
			var number := float(value)
			if not is_finite(number):
				return {}
			handles.append(number)
		out["x1"] = clampf(float(handles[0]), 0.0, 1.0)
		out["y1"] = clampf(float(handles[1]), -2.0, 3.0)
		out["x2"] = clampf(float(handles[2]), 0.0, 1.0)
		out["y2"] = clampf(float(handles[3]), -2.0, 3.0)
	out["preset"] = preset
	if family == "preset" and raw.has("params"):
		var clean_params: Dictionary = SpeedCurveScript.sanitize_params(preset, raw.get("params", {}))
		if not clean_params.is_empty():
			out["params"] = clean_params
	out["samples"] = samples
	out["restore_transition"] = restore
	return out


func active_animation() -> Animation:
	if _clips.has(_active_clip):
		return _clips[_active_clip].get("animation")
	if _document != null:
		return _document.animation
	return null


# -------------------------------------------------------------------------
# Saved graph library (project format 5)
# -------------------------------------------------------------------------

## A saved graph is one channel-agnostic curve shape. `graphs()` hands out a
## sorted deep copy so callers can never mutate the library in place.
func graphs() -> Array:
	var out: Array = _graphs.duplicate(true)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var a_name := str(a.get("name", ""))
		var b_name := str(b.get("name", ""))
		if a_name == b_name:
			return str(a.get("id", "")) < str(b.get("id", ""))
		return a_name < b_name
	)
	return out


func graph(id: String) -> Dictionary:
	for raw in _graphs:
		if raw is Dictionary and str(raw.get("id", "")) == id:
			return (raw as Dictionary).duplicate(true)
	return {}


## Save the authored record that owns exactly (object, channel, start, end).
## Baked records are refused because their keys cannot travel with the shape.
func save_graph(name: String, object_id: String, channel: String,
		start: float, end: float) -> Dictionary:
	last_error = ""
	var clean_name := name.strip_edges()
	if clean_name == "":
		return _graph_failure(GRAPH_NAME_EMPTY_REASON)
	if clean_name.length() > GRAPH_NAME_LIMIT:
		return _graph_failure(GRAPH_NAME_LONG_REASON)
	if not channel in CHANNELS:
		return _graph_failure("Unknown channel.")
	var record := _span_record(object_id, channel, start, end)
	if record.is_empty():
		return _graph_failure(GRAPH_SAVE_MISSING_REASON)
	if str(record.get("family", "")) == "baked":
		return _graph_failure(BAKED_SAVE_REASON)
	var raw: Dictionary = record.duplicate(true)
	raw["name"] = clean_name
	# A saved graph carries a shape, not keys, so the source segment's sample
	# count is not part of it (design §8.1: 0 for authored curves).
	raw["samples"] = 0
	var clean := _sanitize_curve_graph(raw)
	if clean.is_empty():
		return _graph_failure(GRAPH_SAVE_INVALID_REASON)
	var id := _new_graph_id()
	var stored := _graph_record(id, clean)
	_graphs.append(stored)
	return {"ok": true, "id": id, "reason": "", "graph": stored.duplicate(true)}


func rename_graph(id: String, name: String) -> Dictionary:
	last_error = ""
	var clean_name := name.strip_edges()
	if clean_name == "":
		return _graph_failure(GRAPH_NAME_EMPTY_REASON)
	if clean_name.length() > GRAPH_NAME_LIMIT:
		return _graph_failure(GRAPH_NAME_LONG_REASON)
	var index := _graph_index(id)
	if index < 0:
		return _graph_failure(GRAPH_MISSING_REASON)
	_graphs[index]["name"] = clean_name
	return {"ok": true, "id": id, "reason": ""}


func delete_graph(id: String) -> Dictionary:
	last_error = ""
	var index := _graph_index(id)
	if index < 0:
		return _graph_failure(GRAPH_MISSING_REASON)
	_graphs.remove_at(index)
	return {"ok": true, "id": id, "reason": ""}


## Apply a saved shape to an explicit object/channel/span. Supports plain
## two-keyframe spans as well as existing cubic/preset segments. The existing
## bake paths own the transaction, so this only validates and delegates.
func apply_graph(id: String, object_id: String, channel: String,
		start: float, end: float) -> Dictionary:
	last_error = ""
	var saved := graph(id)
	if saved.is_empty():
		return _graph_failure(GRAPH_MISSING_REASON)
	if not channel in CHANNELS:
		return _graph_failure("Unknown channel.")
	if not is_finite(start) or not is_finite(end) or end <= start:
		return _graph_failure(GRAPH_APPLY_SPAN_REASON)
	if _document == null:
		return _graph_failure("The document is not available.")
	var record := _span_record(object_id, channel, start, end)
	if record.is_empty():
		var keys: Array = []
		if _document.has_method("get_channel_keys"):
			keys = _document.get_channel_keys(object_id, channel)
		if keys.size() < 2:
			return _graph_failure("The channel has no keys.")
		var has_start := false
		var has_end := false
		for key in keys:
			var t := float(key.get("time", -1.0))
			if absf(t - start) <= 0.001:
				has_start = true
			if absf(t - end) <= 0.001:
				has_end = true
		if not has_start or not has_end:
			return _graph_failure(GRAPH_APPLY_SPAN_REASON)
	elif str(record.get("family", "")) == "baked":
		return _graph_failure(BAKED_APPLY_REASON)
	var result: Dictionary
	if str(saved.get("family", "")) == "cubic":
		result = _document.bake_cubic_segment(object_id, channel, start, end,
			float(saved.get("x1", 1.0 / 3.0)), float(saved.get("y1", 1.0 / 3.0)),
			float(saved.get("x2", 2.0 / 3.0)), float(saved.get("y2", 2.0 / 3.0)),
			str(saved.get("preset", "custom")))
	else:
		result = _document.bake_curve_family_segment(object_id, channel, start, end,
			str(saved.get("preset", "")), saved.get("params", {}))
	if not bool(result.get("ok", false)):
		return _graph_failure(str(result.get("reason", GRAPH_APPLY_SPAN_REASON)))
	last_error = ""
	var out: Dictionary = result.duplicate(true)
	out["id"] = id
	return out


## Replace an existing saved graph's shape from the record that owns exactly
## (object, channel, start, end). The id and name survive; both authored cubic
## and parametric preset shapes are supported. Engine-baked records are refused.
func replace_graph(id: String, object_id: String, channel: String,
		start: float, end: float) -> Dictionary:
	last_error = ""
	var index := _graph_index(id)
	if index < 0:
		return _graph_failure(GRAPH_MISSING_REASON)
	if not channel in CHANNELS:
		return _graph_failure("Unknown channel.")
	if not is_finite(start) or not is_finite(end) or end <= start:
		return _graph_failure(GRAPH_APPLY_SPAN_REASON)
	var record := _span_record(object_id, channel, start, end)
	if record.is_empty():
		return _graph_failure(GRAPH_SAVE_MISSING_REASON)
	if not (str(record.get("family", "")) in CURVE_GRAPH_FAMILIES):
		return _graph_failure(BAKED_SAVE_REASON)
	var raw: Dictionary = record.duplicate(true)
	raw["name"] = str(_graphs[index].get("name", "Curve"))
	raw["samples"] = 0
	var clean := _sanitize_curve_graph(raw)
	if clean.is_empty():
		return _graph_failure(GRAPH_SAVE_INVALID_REASON)
	var stored := _graph_record(id, clean)
	_graphs[index] = stored
	return {"ok": true, "id": id, "reason": "", "graph": stored.duplicate(true)}


## Sanitizer for library records. Same finite/family rules as a curve segment,
## minus the object/channel/span identity a saved graph must not carry.
func _sanitize_curve_graph(raw: Dictionary) -> Dictionary:
	var name := str(raw.get("name", "")).strip_edges()
	if name == "" or name.length() > GRAPH_NAME_LIMIT:
		return {}
	var family := str(raw.get("family", ""))
	if not family in CURVE_GRAPH_FAMILIES:
		return {}
	var preset := str(raw.get("preset", ""))
	if preset == "":
		return {}
	var samples_value: Variant = raw.get("samples", 0)
	if not (samples_value is float or samples_value is int):
		return {}
	var samples := int(samples_value)
	if samples < 0:
		return {}
	var restore_value: Variant = raw.get("restore_transition", 1.0)
	if not (restore_value is float or restore_value is int):
		return {}
	var restore := float(restore_value)
	if not is_finite(restore):
		return {}
	var out := {
		"name": name,
		"family": family,
		"preset": preset,
	}
	if family == "cubic":
		var handles: Array = []
		for key in ["x1", "y1", "x2", "y2"]:
			var value: Variant = raw.get(key, null)
			if not (value is float or value is int):
				return {}
			var number := float(value)
			if not is_finite(number):
				return {}
			handles.append(number)
		out["x1"] = clampf(float(handles[0]), 0.0, 1.0)
		out["y1"] = clampf(float(handles[1]), -2.0, 3.0)
		out["x2"] = clampf(float(handles[2]), 0.0, 1.0)
		out["y2"] = clampf(float(handles[3]), -2.0, 3.0)
	elif family == "preset" and raw.has("params"):
		var clean_params: Dictionary = SpeedCurveScript.sanitize_params(preset, raw.get("params", {}))
		if not clean_params.is_empty():
			out["params"] = clean_params
	out["samples"] = samples
	out["restore_transition"] = clampf(restore, 0.0, 4.0)
	return out


## Fixed key order so a save/load/save round trip is byte-stable.
func _graph_record(id: String, clean: Dictionary) -> Dictionary:
	var record := {"id": id}
	for key in ["name", "family", "preset", "x1", "y1", "x2", "y2", "params",
			"samples", "restore_transition"]:
		if clean.has(key):
			record[key] = clean[key]
	return record


func _load_graphs(raw_graphs: Variant) -> void:
	if not raw_graphs is Array:
		return
	for raw in raw_graphs:
		if not raw is Dictionary:
			continue
		var clean := _sanitize_curve_graph(raw)
		if clean.is_empty():
			continue
		var id := str(raw.get("id", ""))
		if not _valid_graph_id(id) or _graph_id_exists(id):
			id = _new_graph_id()
		_graphs.append(_graph_record(id, clean))
	_recompute_graph_ids()


## Ids are never reused within a project: the next id is the highest numeric
## suffix already present plus one, recomputed on every load.
func _recompute_graph_ids() -> void:
	var next_id := 1
	for raw in _graphs:
		var suffix := str(raw.get("id", "")).substr(6)
		if suffix.is_valid_int():
			next_id = maxi(next_id, int(suffix) + 1)
	_next_graph_id = next_id


func _new_graph_id() -> String:
	while _graph_id_exists("graph_%d" % _next_graph_id):
		_next_graph_id += 1
	var id := "graph_%d" % _next_graph_id
	_next_graph_id += 1
	return id


func _graph_index(id: String) -> int:
	for index in range(_graphs.size()):
		if str(_graphs[index].get("id", "")) == id:
			return index
	return -1


func _graph_id_exists(id: String) -> bool:
	return _graph_index(id) >= 0


func _valid_graph_id(id: String) -> bool:
	if not id.begins_with("graph_"):
		return false
	var suffix := id.substr(6)
	return suffix.is_valid_int() and int(suffix) > 0


func _span_record(object_id: String, channel: String, start: float, end: float) -> Dictionary:
	for record in curve_segments():
		if str(record.get("object", "")) != object_id:
			continue
		if str(record.get("channel", "")) != channel:
			continue
		if absf(float(record.get("start", 0.0)) - start) > 0.000001:
			continue
		if absf(float(record.get("end", 0.0)) - end) > 0.000001:
			continue
		return record
	return {}


func _graph_failure(reason: String) -> Dictionary:
	last_error = reason
	return {"ok": false, "id": "", "reason": reason}


func set_active_clip(id: String) -> void:
	if _clips.has(id):
		_active_clip = id
		_sync_document_loop()


func active_clip_id() -> String:
	return _active_clip


func set_clip_duration(id: String, duration: float) -> void:
	if not _clips.has(id):
		return
	var anim: Animation = _clips[id].get("animation")
	if anim == null:
		return
	var next := maxf(MIN_DURATION, duration)
	anim.length = next
	for layer in _layers:
		for strip in layer.get("strips", []):
			if str(strip.get("clip", "")) != id:
				continue
			strip["trim_start"] = clampf(float(strip.get("trim_start", 0.0)), 0.0, next)
			strip["trim_end"] = clampf(float(strip.get("trim_end", next)), float(strip["trim_start"]) + 0.001, next)
	_notify_clips()


func set_clip_loop(id: String, enabled: bool) -> void:
	if not _clips.has(id):
		return
	var anim: Animation = _clips[id].get("animation")
	if anim == null:
		return
	anim.loop_mode = Animation.LOOP_LINEAR if enabled else Animation.LOOP_NONE
	_notify_clips()


# -------------------------------------------------------------------------
# Layers and strips
# -------------------------------------------------------------------------

func add_layer(name: String) -> String:
	var layer_id := _new_layer_id()
	_layers.append({
		"id": layer_id,
		"name": _unique_layer_name(name if name.strip_edges() != "" else "Layer"),
		"weight": 1.0,
		"blend": "override",
		"muted": false,
		"solo": false,
		"strips": [],
	})
	if _active_layer == "":
		_active_layer = layer_id
	_notify_clips()
	return layer_id


func delete_layer(id: String) -> bool:
	last_error = ""
	if not _layer_exists(id):
		last_error = "The layer no longer exists."
		return false
	if _layers.size() <= 1:
		last_error = "A project needs at least one layer."
		return false
	for index in range(_layers.size()):
		if str(_layers[index].get("id", "")) == id:
			_layers.remove_at(index)
			break
	if _active_layer == id:
		_active_layer = str(_layers[0].get("id", ""))
	_notify_clips()
	return true


func layers() -> Array:
	return _layers.duplicate(true)


func get_layer(id: String) -> Dictionary:
	for layer in _layers:
		if str(layer.get("id", "")) == id:
			return layer.duplicate(true)
	return {}


func update_layer(id: String, patch: Dictionary) -> void:
	for layer in _layers:
		if str(layer.get("id", "")) != id:
			continue
		if patch.has("name"):
			var clean := str(patch["name"]).strip_edges()
			if clean != "":
				layer["name"] = clean
		if patch.has("weight"):
			layer["weight"] = clampf(float(patch["weight"]), 0.0, 1.0)
		if patch.has("blend"):
			var blend := str(patch["blend"])
			layer["blend"] = blend if blend in ["override", "additive"] else "override"
		if patch.has("muted"):
			layer["muted"] = bool(patch["muted"])
		if patch.has("solo"):
			layer["solo"] = bool(patch["solo"])
		_notify_clips()
		return


func active_layer_id() -> String:
	return _active_layer


func set_active_layer(id: String) -> void:
	if _layer_exists(id):
		_active_layer = id


func add_strip(layer_id: String, clip_id: String, start: float) -> String:
	if not _layer_exists(layer_id) or not _clips.has(clip_id):
		last_error = "The layer or clip no longer exists."
		return ""
	var strip_id := _new_strip_id()
	var length := _clip_length(clip_id)
	var strip := {
		"id": strip_id,
		"clip": clip_id,
		"start": maxf(0.0, start),
		"trim_start": 0.0,
		"trim_end": length,
		"speed": 1.0,
		"repeat": 1.0,
		"weight": 1.0,
		"fade_in": 0.0,
		"fade_out": 0.0,
		"ease": 1.0,
	}
	for layer in _layers:
		if str(layer.get("id", "")) == layer_id:
			layer["strips"].append(strip)
			break
	_notify_clips()
	return strip_id


func update_strip(strip_id: String, patch: Dictionary) -> void:
	var found := _find_strip(strip_id)
	if found.is_empty():
		return
	var strip: Dictionary = found["strip"]
	var clip: Animation = animation_for(str(strip.get("clip", "")))
	if clip == null:
		return
	var length := maxf(0.001, clip.length)
	if patch.has("start"):
		strip["start"] = maxf(0.0, float(patch["start"]))
	if patch.has("trim_start"):
		strip["trim_start"] = clampf(float(patch["trim_start"]), 0.0, length)
	if patch.has("trim_end"):
		strip["trim_end"] = clampf(float(patch["trim_end"]), float(strip.get("trim_start", 0.0)) + 0.001, length)
	if float(strip.get("trim_end", length)) <= float(strip.get("trim_start", 0.0)):
		strip["trim_end"] = minf(length, float(strip.get("trim_start", 0.0)) + 0.001)
	if patch.has("speed"):
		strip["speed"] = clampf(float(patch["speed"]), 0.05, 8.0)
	if patch.has("repeat"):
		strip["repeat"] = clampf(float(patch["repeat"]), 1.0, 64.0)
	if patch.has("weight"):
		strip["weight"] = clampf(float(patch["weight"]), 0.0, 1.0)
	if patch.has("ease"):
		strip["ease"] = clampf(float(patch["ease"]), 0.0, 4.0)
	if patch.has("fade_in"):
		strip["fade_in"] = maxf(0.0, float(patch["fade_in"]))
	if patch.has("fade_out"):
		strip["fade_out"] = maxf(0.0, float(patch["fade_out"]))
	_clamp_fades(strip, length)
	_notify_clips()


func delete_strip(strip_id: String) -> void:
	for layer in _layers:
		var strips: Array = layer.get("strips", [])
		for index in range(strips.size() - 1, -1, -1):
			if str(strips[index].get("id", "")) == strip_id:
				strips.remove_at(index)
				_notify_clips()
				return


func get_strip(strip_id: String) -> Dictionary:
	var found := _find_strip(strip_id)
	if found.is_empty():
		return {}
	var strip: Dictionary = found["strip"]
	var copy := strip.duplicate(true)
	copy["layer_id"] = str(found["layer"].get("id", ""))
	copy["layer_name"] = str(found["layer"].get("name", ""))
	return copy


func sequence_duration() -> float:
	var end := 0.0
	for layer in _layers:
		if bool(layer.get("muted", false)):
			continue
		for strip in layer.get("strips", []):
			end = maxf(end, _strip_end(strip))
	return maxf(MIN_DURATION, end)


func strip_at(time: float) -> Dictionary:
	var has_solo := false
	for layer in _layers:
		if bool(layer.get("solo", false)) and not bool(layer.get("muted", false)):
			has_solo = true
	for index in range(_layers.size() - 1, -1, -1):
		var layer: Dictionary = _layers[index]
		if bool(layer.get("muted", false)):
			continue
		if has_solo and not bool(layer.get("solo", false)):
			continue
		var best: Dictionary = {}
		var best_start := -INF
		for strip in layer.get("strips", []):
			if not _strip_covers(strip, time):
				continue
			var start := float(strip.get("start", 0.0))
			if start >= best_start:
				best_start = start
				best = strip.duplicate(true)
				best["layer_id"] = str(layer.get("id", ""))
				best["layer_name"] = str(layer.get("name", ""))
		if not best.is_empty():
			return best
	return {}


func local_time(strip: Dictionary, time: float) -> float:
	var clip: Animation = animation_for(str(strip.get("clip", "")))
	if clip == null:
		return 0.0
	var length := maxf(0.001, clip.length)
	var trim_start := clampf(float(strip.get("trim_start", 0.0)), 0.0, length)
	var trim_end := clampf(float(strip.get("trim_end", length)), trim_start + 0.001, length)
	var speed := maxf(0.05, float(strip.get("speed", 1.0)))
	var repeat := clampf(float(strip.get("repeat", 1.0)), 1.0, 64.0)
	var seg_len := maxf(0.001, trim_end - trim_start)
	var span := (seg_len * repeat) / speed
	var start := maxf(0.0, float(strip.get("start", 0.0)))
	var u := 0.0
	if span > 0.00001:
		u = clampf((time - start) / span, 0.0, 1.0)
	var ease := clampf(float(strip.get("ease", 1.0)), 0.0, 4.0)
	if ease <= 0.0001:
		u = 0.0
	elif not is_equal_approx(ease, 1.0):
		u = pow(u, ease)
	var local := trim_start + u * seg_len * repeat
	if repeat > 1.0001 or clip.loop_mode != Animation.LOOP_NONE:
		local = trim_start + fposmod(local - trim_start, seg_len)
		if trim_start <= 0.0001 and absf(trim_end - length) <= 0.0001:
			local = fposmod(local, length)
	else:
		local = clampf(local, trim_start, trim_end)
	return local


# -------------------------------------------------------------------------
# Evaluation and application
# -------------------------------------------------------------------------

func evaluate(time: float) -> Dictionary:
	if _document == null:
		return {"objects": {}, "bones": {}}
	var animations: Dictionary = {}
	var clip_curves: Dictionary = {}
	for id in _clips.keys():
		var anim: Animation = _clips[id].get("animation")
		if anim != null:
			animations[id] = anim
		var curves: Variant = _clips[id].get("curve_segments", [])
		if curves is Array and not (curves as Array).is_empty():
			clip_curves[id] = curves
	var node_to_id: Dictionary = {}
	for obj_id in _document.nodes.keys():
		var n: Node = _document.nodes[obj_id]
		if n != null:
			node_to_id[str(n.name)] = str(obj_id)
			if _document.is_inside_tree() and n.is_inside_tree() and _document.is_ancestor_of(n):
				node_to_id[str(_document.get_path_to(n))] = str(obj_id)
	var object_ids := PackedStringArray()
	var object_loops: Dictionary = {}
	for obj in _document.objects:
		var oid := str(obj.get("id", ""))
		object_ids.append(oid)
		var aloop := str(obj.get("anim_loop", "none"))
		if aloop != "none":
			object_loops[oid] = aloop
	var base_poses := _base_poses()
	var bones := _bone_paths()
	var result: Dictionary = ClipMixerScript.evaluate(
		animations, _layers, time, object_ids, base_poses, bones, clip_curves, node_to_id, object_loops)
	_merge_node_aliases(result)
	return result


func _base_poses() -> Dictionary:
	var poses: Dictionary = {}
	if _document == null:
		return poses
	for obj in _document.objects:
		var id := str(obj.get("id", ""))
		var node: Node = _document.nodes.get(id)
		var node_name := str(node.name) if node != null else ""
		var pose := {
			"position": _as_vec3(obj.get("position", Vector3.ZERO)),
			"rotation": _as_quat(obj.get("rotation", Quaternion.IDENTITY)),
			"scale": _as_vec3(obj.get("scale", Vector3.ONE)),
		}
		poses[id] = pose
		if node_name != "":
			poses[node_name] = pose
		if str(obj.get("kind", "")) == "import" and node != null:
			_collect_import_bases(node, node_name, poses)
	return poses


func _collect_import_bases(root: Node, root_name: String, poses: Dictionary) -> void:
	for child in root.get_children():
		var rel := str(root.get_path_to(child))
		var key := root_name + "/" + rel
		if child is Node3D:
			poses[key] = {
				"position": (child as Node3D).position,
				"rotation": (child as Node3D).quaternion,
				"scale": (child as Node3D).scale,
			}
		_collect_import_bases(child, root_name, poses)


func _bone_paths() -> Dictionary:
	var paths: Dictionary = {}
	for id in _clips.keys():
		var anim: Animation = _clips[id].get("animation")
		if anim == null:
			continue
		for track_index in range(anim.get_track_count()):
			var track_type := anim.track_get_type(track_index)
			if track_type not in [POSITION, ROTATION, SCALE]:
				continue
			var path := str(anim.track_get_path(track_index))
			var colon := path.find(":")
			if colon < 0:
				continue
			var node_path := path.substr(0, colon)
			var bone := path.substr(colon + 1)
			if bone in ["position", "rotation", "scale", ""]:
				continue
			# Bone tracks are recognised by their target, not by the node
			# name: imported skeletons are often "Armature" or
			# "GeneralSkeleton". The legacy "/Skeleton3D" prefix still works.
			var marker := node_path.find("/Skeleton3D")
			var rig_prefix := node_path.substr(0, marker) if marker >= 0 else node_path.get_slice("/", 0)
			var skeleton: Skeleton3D = _resolve_target_node(node_path) as Skeleton3D
			if skeleton == null:
				var rig_node := _resolve_target_node(rig_prefix)
				if rig_node is Skeleton3D:
					skeleton = rig_node
				elif rig_node != null:
					skeleton = _skeleton_under(rig_node, _object_id_for_prefix(rig_prefix))
			if skeleton == null and marker < 0:
				continue
			var entry: Dictionary = paths.get(path, {})
			var channels: Array = entry.get("channels", [])
			var channel := "rotation" if track_type == ROTATION else ("position" if track_type == POSITION else "scale")
			if not channels.has(channel):
				channels.append(channel)
			var base := Quaternion.IDENTITY
			var base_position := Vector3.ZERO
			var base_scale := Vector3.ONE
			if skeleton != null:
				var bone_index := skeleton.find_bone(bone)
				if bone_index >= 0:
					var rest := skeleton.get_bone_rest(bone_index)
					base = rest.basis.get_rotation_quaternion()
					base_position = rest.origin
					base_scale = rest.basis.get_scale()
			paths[path] = {
				"rig_id": _object_id_for_prefix(rig_prefix),
				"bone": bone,
				"base": base,
				"base_position": base_position,
				"base_scale": base_scale,
				"channels": channels,
			}
	# A bone animated on several channels shares one entry per path; spread
	# the merged channel list so every path of that bone sees all of them.
	var by_bone: Dictionary = {}
	for path in paths.keys():
		var key := "%s|%s" % [paths[path]["rig_id"], paths[path]["bone"]]
		var merged: Array = by_bone.get(key, [])
		for channel in paths[path]["channels"]:
			if not merged.has(channel):
				merged.append(channel)
		by_bone[key] = merged
	for path in paths.keys():
		paths[path]["channels"] = by_bone["%s|%s" % [paths[path]["rig_id"], paths[path]["bone"]]]
	return paths


## The skeleton a rig object drives: the rig system knows the stored path; a
## plain search by type is the fallback.
func _skeleton_under(rig_node: Node, object_id: String) -> Skeleton3D:
	if _document != null and _document.rig_system != null and _document.nodes.has(object_id):
		var known: Skeleton3D = _document.rig_system.skeleton_for_object(object_id)
		if known != null:
			return known
	var named := rig_node.find_child("Skeleton3D", true, false) as Skeleton3D
	if named != null:
		return named
	var found := rig_node.find_children("*", "Skeleton3D", true, false)
	return found[0] as Skeleton3D if not found.is_empty() else null


func _merge_node_aliases(result: Dictionary) -> void:
	if _document == null:
		return
	var objects: Dictionary = result.get("objects", {})
	for id in _document.nodes.keys():
		var node: Node = _document.nodes[id]
		if node == null:
			continue
		var aliases: Array[String] = [str(node.name)]
		if _document.is_inside_tree() and node.is_inside_tree() and _document.is_ancestor_of(node):
			var rel := str(_document.get_path_to(node))
			if rel != "" and not aliases.has(rel):
				aliases.append(rel)
		for alias in aliases:
			if alias == str(id) or not objects.has(alias):
				continue
			objects[id] = objects[alias]
			objects.erase(alias)
	result["objects"] = objects


func _apply_result(result: Dictionary) -> void:
	if _document == null:
		return
	for key in result.get("objects", {}).keys():
		var node := _resolve_target_node(str(key))
		if node is Node3D:
			var pose: Dictionary = result["objects"][key]
			(node as Node3D).position = _as_vec3(pose.get("position", Vector3.ZERO))
			(node as Node3D).quaternion = _as_quat(pose.get("rotation", Quaternion.IDENTITY))
			(node as Node3D).scale = _as_vec3(pose.get("scale", Vector3.ONE))
	var bones: Dictionary = result.get("bones", {})
	for rig_id in bones.keys():
		var rig_node: Node = _document.nodes.get(str(rig_id))
		if rig_node == null:
			rig_node = _resolve_target_node(str(rig_id))
		if rig_node == null:
			continue
		var skeleton: Skeleton3D = null
		if rig_node is Skeleton3D:
			skeleton = rig_node
		else:
			skeleton = _skeleton_under(rig_node, str(rig_id))
		if skeleton == null:
			continue
		var rig_bones: Dictionary = bones[rig_id]
		for bone in rig_bones.keys():
			var bone_index := skeleton.find_bone(str(bone))
			if bone_index < 0:
				continue
			var data: Dictionary = rig_bones[bone]
			skeleton.set_bone_pose_rotation(bone_index, _as_quat(data.get("rotation", Quaternion.IDENTITY)))
			if data.has("position"):
				skeleton.set_bone_pose_position(bone_index, _as_vec3(data["position"]))
			if data.has("scale"):
				skeleton.set_bone_pose_scale(bone_index, _as_vec3(data["scale"]))


func _resolve_target_node(key: String) -> Node:
	if _document == null or key == "":
		return null
	if _document.nodes.has(key):
		return _document.nodes[key]
	var direct: Node = _document.get_node_or_null(NodePath(key))
	if direct != null:
		return direct
	var slash := key.find("/")
	if slash >= 0:
		var root_name := key.substr(0, slash)
		var relative := key.substr(slash + 1)
		var root: Node = _document.get_node_or_null(NodePath(root_name))
		if root != null:
			var nested: Node = root.get_node_or_null(NodePath(relative))
			if nested != null:
				return nested
			return root.find_node(relative, true, false)
	return _document.find_node(key, true, false)


func _object_id_for_prefix(prefix: String) -> String:
	if _document == null:
		return prefix
	var first := prefix.get_slice("/", 0)
	for id in _document.nodes.keys():
		var node: Node = _document.nodes[id]
		if str(node.name) == first:
			return str(id)
	return prefix


# -------------------------------------------------------------------------
# Sequence transport
# -------------------------------------------------------------------------

func sequence_time() -> float:
	return _sequence_time


func active_local_time() -> float:
	var strip := strip_at(_sequence_time)
	if strip.is_empty():
		return 0.0
	return local_time(strip, _sequence_time)


func is_sequence_playing() -> bool:
	return _sequence_playing


func seek_sequence(time: float) -> void:
	_sequence_time = clampf(time, 0.0, sequence_duration())
	var strip := strip_at(_sequence_time)
	if not strip.is_empty():
		var clip_id := str(strip.get("clip", ""))
		if _clips.has(clip_id):
			_active_clip = clip_id
			_sync_document_loop()
	_apply_result(evaluate(_sequence_time))


func play_sequence() -> void:
	if sequence_duration() <= MIN_DURATION + 0.0001:
		return
	_sequence_playing = true
	if _sequence_time >= sequence_duration() - 0.0001:
		_sequence_time = 0.0
	_set_player_active(false)
	seek_sequence(_sequence_time)


func pause_sequence() -> void:
	_sequence_playing = false
	_set_player_active(true)


func stop_sequence() -> void:
	_sequence_playing = false
	_sequence_time = 0.0
	_set_player_active(true)
	seek_sequence(0.0)


func advance(delta: float) -> void:
	if not _sequence_playing:
		return
	var duration := sequence_duration()
	_sequence_time += maxf(0.0, delta)
	if _sequence_time >= duration:
		if _document != null and bool(_document.loop):
			_sequence_time = fposmod(_sequence_time, duration)
		else:
			_sequence_time = duration
			_sequence_playing = false
			_set_player_active(true)
	var strip := strip_at(_sequence_time)
	if not strip.is_empty():
		var clip_id := str(strip.get("clip", ""))
		if _clips.has(clip_id) and _active_clip != clip_id:
			_active_clip = clip_id
			_sync_document_clip()
	_apply_result(evaluate(_sequence_time))


func _set_player_active(active: bool) -> void:
	if _document != null and _document.anim_player != null:
		_document.anim_player.active = active


func _sync_document_clip() -> void:
	if _document == null:
		return
	if _document.has_method("set_active_clip"):
		_document.set_active_clip(_active_clip)
		return
	var anim: Animation = active_animation()
	if anim == null:
		return
	_document.animation = anim
	_document.duration = maxf(MIN_DURATION, anim.length)
	_sync_document_loop()


## `Document._refresh_animation()` takes the loop flag from `doc.loop`, so the
## active clip must publish its own loop mode before the document rebinds the
## AnimationPlayer. This keeps per-clip loop independent from the last clip.
func _sync_document_loop() -> void:
	if _document == null:
		return
	var anim: Animation = active_animation()
	if anim == null:
		return
	_document.loop = anim.loop_mode != Animation.LOOP_NONE


# -------------------------------------------------------------------------
# glTF/GLB embedded animation
# -------------------------------------------------------------------------

func import_gltf_animations(object_id: String, node: Node) -> PackedStringArray:
	var dropped := PackedStringArray()
	last_error = ""
	if _document == null or node == null:
		return dropped
	var object_name := str(node.name)
	var object: Dictionary = _document.get_object(object_id)
	if not object.is_empty():
		object_name = str(object.get("name", object_name))
	var players: Array = []
	_scan_players(node, players)
	var created: Array[String] = []
	for player in players:
		if not player is AnimationPlayer:
			continue
		var anim_player := player as AnimationPlayer
		for animation_name in anim_player.get_animation_list():
			var source: Animation = anim_player.get_animation(animation_name)
			if source == null:
				continue
			var copy := _copy_imported_animation(anim_player, source, node, dropped)
			# Every imported animation becomes a clip, even when all of its
			# tracks are unsupported. The dropped list explains what did not run.
			var clip_id := _new_clip_id()
			_clips[clip_id] = {
				"id": clip_id,
				"name": _unique_clip_name("%s · %s" % [object_name, str(animation_name)]),
				"animation": copy,
				"curve_segments": [],
			}
			created.append(clip_id)
		anim_player.active = false
		anim_player.stop()
	if created.is_empty():
		return dropped
	var layer_id := _layer_id_by_name(IMPORTED_LAYER)
	if layer_id == "":
		layer_id = add_layer(IMPORTED_LAYER)
	var strip_id := add_strip(layer_id, created[0], 0.0)
	if strip_id != "":
		update_strip(strip_id, {"fade_in": 0.0, "fade_out": 0.0, "weight": 1.0})
	_active_clip = created[0]
	if _document.has_method("set_active_clip"):
		_document.set_active_clip(created[0])
	if _document.has_method("play"):
		_document.play()
	_notify_clips()
	return dropped


func on_imported_scene(object_id: String, node: Node) -> void:
	var dropped := import_gltf_animations(object_id, node)
	if not dropped.is_empty():
		push_warning("Prodot Studio: dropped %d unsupported imported animation track(s): %s" % [dropped.size(), ", ".join(dropped)])


func _scan_players(node: Node, out: Array) -> void:
	if node is AnimationPlayer:
		out.append(node)
	for child in node.get_children():
		_scan_players(child, out)


func _copy_imported_animation(
	player: AnimationPlayer,
	source: Animation,
	object_node: Node,
	dropped: PackedStringArray
) -> Animation:
	var copy := Animation.new()
	copy.length = maxf(MIN_DURATION, source.length)
	copy.loop_mode = source.loop_mode
	for track_index in range(source.get_track_count()):
		var track_type := source.track_get_type(track_index)
		var path := str(source.track_get_path(track_index))
		if track_type not in SUPPORTED_TYPES:
			dropped.append("%s (unsupported track type %d)" % [path, track_type])
			continue
		var remap := _remap_imported_track(player, path, track_type, object_node)
		if not bool(remap.get("ok", false)):
			dropped.append("%s (%s)" % [path, str(remap.get("reason", "unsupported"))])
			continue
		var new_track := copy.add_track(track_type)
		copy.track_set_path(new_track, NodePath(str(remap["path"])))
		copy.track_set_interpolation_type(new_track, source.track_get_interpolation_type(track_index))
		for key_index in range(source.track_get_key_count(track_index)):
			var time := source.track_get_key_time(track_index, key_index)
			var value: Variant = source.track_get_key_value(track_index, key_index)
			var transition := source.track_get_key_transition(track_index, key_index)
			var inserted := -1
			match track_type:
				POSITION:
					inserted = copy.position_track_insert_key(new_track, time, value as Vector3)
				ROTATION:
					inserted = copy.rotation_track_insert_key(new_track, time, value as Quaternion)
				SCALE:
					inserted = copy.scale_track_insert_key(new_track, time, value as Vector3)
			if inserted >= 0:
				copy.track_set_key_transition(new_track, inserted, transition)
	return copy


func _remap_imported_track(
	player: AnimationPlayer,
	path: String,
	track_type: int,
	object_node: Node
) -> Dictionary:
	var np := NodePath(path)
	var names: Array[String] = []
	for index in range(np.get_name_count()):
		names.append(str(np.get_name(index)))
	var relative := "/".join(names)
	var subname := str(np.get_concatenated_subnames())
	if subname == "":
		# Godot's glTF importer writes transform tracks as "Node" and lets the
		# track type carry the channel. Derive the property from the type.
		match track_type:
			POSITION:
				subname = "position"
			ROTATION:
				subname = "rotation"
			SCALE:
				subname = "scale"
	var root: Node = player.get_node_or_null(player.root_node)
	if root == null:
		root = player.get_parent()
	var target: Node = null
	if relative == "":
		target = root
	elif root != null:
		target = root.get_node_or_null(NodePath(relative))
	if target == null and object_node != null:
		target = object_node.get_node_or_null(NodePath(relative))
	if target == null and object_node != null:
		target = object_node.find_node(relative, true, false)
	if target == null:
		return {"ok": false, "reason": "missing node"}
	if _document == null:
		return {"ok": false, "reason": "no document"}
	if not _document.is_ancestor_of(target) and target != _document:
		return {"ok": false, "reason": "node outside the document"}
	var document_path := str(_document.get_path_to(target))
	if target is Skeleton3D and subname not in ["position", "rotation", "scale"]:
		# Rotation, position (root motion, stretchy limbs) and scale bone
		# tracks all play back; nothing a walk cycle needs is dropped.
		var skeleton := target as Skeleton3D
		if skeleton.find_bone(subname) < 0:
			return {"ok": false, "reason": "missing bone"}
		return {"ok": true, "path": document_path + ":" + subname}
	if subname not in ["position", "rotation", "scale"]:
		return {"ok": false, "reason": "unsupported property '%s'" % subname}
	var expected := POSITION if subname == "position" else (ROTATION if subname == "rotation" else SCALE)
	if track_type != expected:
		return {"ok": false, "reason": "track type does not match property '%s'" % subname}
	return {"ok": true, "path": document_path + ":" + subname}


# -------------------------------------------------------------------------
# Load and serialize
# -------------------------------------------------------------------------

func load_data(data: Dictionary, _nodes: Dictionary) -> void:
	_silent = true
	_clear_model()
	last_error = ""
	var raw_clips: Array = data.get("clips", []) if data.get("clips", []) is Array else []
	if raw_clips.is_empty():
		_migrate_v1(data)
	else:
		for raw in raw_clips:
			if raw is Dictionary:
				_load_clip(raw)
		_load_layers(data.get("layers", []))
		_active_clip = str(data.get("active_clip", ""))
		_active_layer = str(data.get("active_layer", ""))
	# The library lives at the project root, never inside a clip. The persisted
	# counter keeps deleted ids retired across save/load and undo snapshots.
	_load_graphs(data.get("graphs", []))
	var persisted_id: Variant = data.get("next_graph_id", 1)
	if persisted_id is float or persisted_id is int:
		_next_graph_id = maxi(_next_graph_id, int(persisted_id))
	_ensure_active()
	_sync_document_loop()
	_sequence_time = clampf(float(data.get("current_time", 0.0)), 0.0, sequence_duration())
	_sequence_playing = false
	_silent = false


func _migrate_v1(data: Dictionary) -> void:
	var anim: Animation = null
	if _document != null:
		anim = _document.animation
	if anim == null:
		anim = Animation.new()
		anim.length = maxf(MIN_DURATION, float(data.get("duration", 8.0)))
		anim.loop_mode = Animation.LOOP_LINEAR if bool(data.get("loop", true)) else Animation.LOOP_NONE
	elif anim.length <= 0.0:
		anim.length = maxf(MIN_DURATION, float(data.get("duration", 8.0)))
	var clip_id := _new_clip_id()
	_clips[clip_id] = {"id": clip_id, "name": "Take 01", "animation": anim, "curve_segments": []}
	_active_clip = clip_id
	_ensure_default_layer(anim.length)


func _load_clip(raw: Dictionary) -> void:
	var id := str(raw.get("id", ""))
	if id == "" or _clips.has(id):
		id = _new_clip_id()
	var duration := maxf(MIN_DURATION, float(raw.get("duration", 1.0)))
	var anim := Animation.new()
	anim.length = duration
	anim.loop_mode = Animation.LOOP_LINEAR if bool(raw.get("loop", true)) else Animation.LOOP_NONE
	for raw_track in raw.get("tracks", []):
		if not raw_track is Dictionary:
			continue
		var track_type := int(raw_track.get("type", POSITION))
		if track_type not in SUPPORTED_TYPES:
			continue
		var track := anim.add_track(track_type)
		anim.track_set_path(track, NodePath(str(raw_track.get("path", ""))))
		anim.track_set_interpolation_type(track, int(raw_track.get("interpolation", Animation.INTERPOLATION_LINEAR)))
		for raw_key in raw_track.get("keys", []):
			if not raw_key is Dictionary:
				continue
			var time := float(raw_key.get("t", 0.0))
			var value: Variant = raw_key.get("v", null)
			var inserted := -1
			match track_type:
				POSITION:
					inserted = anim.position_track_insert_key(track, time, _json_to_vec3(value))
				ROTATION:
					inserted = anim.rotation_track_insert_key(track, time, _json_to_quat(value))
				SCALE:
					inserted = anim.scale_track_insert_key(track, time, _json_to_vec3(value))
			if inserted >= 0:
				anim.track_set_key_transition(track, inserted, clampf(float(raw_key.get("e", 1.0)), 0.0, 4.0))
	_clips[id] = {"id": id, "name": str(raw.get("name", "Clip")), "animation": anim, "curve_segments": []}
	var raw_segments: Variant = raw.get("curve_segments", [])
	if raw_segments is Array:
		for raw_segment in raw_segments:
			if not raw_segment is Dictionary:
				continue
			var segment := _sanitize_curve_segment(raw_segment)
			if not segment.is_empty():
				_clips[id]["curve_segments"].append(segment)


func _load_layers(raw_layers: Variant) -> void:
	if not raw_layers is Array:
		return
	for raw in raw_layers:
		if not raw is Dictionary:
			continue
		var layer_id := str(raw.get("id", ""))
		if layer_id == "" or _layer_exists(layer_id):
			layer_id = _new_layer_id()
		var layer := {
			"id": layer_id,
			"name": str(raw.get("name", "Layer")),
			"weight": clampf(float(raw.get("weight", 1.0)), 0.0, 1.0),
			"blend": str(raw.get("blend", "override")),
			"muted": bool(raw.get("muted", false)),
			"solo": bool(raw.get("solo", false)),
			"strips": [],
		}
		if str(layer["blend"]) not in ["override", "additive"]:
			layer["blend"] = "override"
		# Append before filling strips so generated ids can see ids that are
		# already present in this layer while loading.
		_layers.append(layer)
		for raw_strip in raw.get("strips", []):
			if not raw_strip is Dictionary:
				continue
			var clip_id := str(raw_strip.get("clip", ""))
			if not _clips.has(clip_id):
				push_warning("Prodot Studio: dropped a loaded strip that referenced a missing clip.")
				continue
			var strip_id := str(raw_strip.get("id", ""))
			if strip_id == "":
				strip_id = _new_strip_id()
			var length := _clip_length(clip_id)
			var strip := {
				"id": strip_id,
				"clip": clip_id,
				"start": maxf(0.0, float(raw_strip.get("start", 0.0))),
				"trim_start": clampf(float(raw_strip.get("trim_start", 0.0)), 0.0, length),
				"trim_end": clampf(float(raw_strip.get("trim_end", length)), 0.0, length),
				"speed": clampf(float(raw_strip.get("speed", 1.0)), 0.05, 8.0),
				"repeat": clampf(float(raw_strip.get("repeat", 1.0)), 1.0, 64.0),
				"weight": clampf(float(raw_strip.get("weight", 1.0)), 0.0, 1.0),
				"fade_in": maxf(0.0, float(raw_strip.get("fade_in", 0.0))),
				"fade_out": maxf(0.0, float(raw_strip.get("fade_out", 0.0))),
				"ease": clampf(float(raw_strip.get("ease", 1.0)), 0.0, 4.0),
			}
			if float(strip["trim_end"]) <= float(strip["trim_start"]):
				strip["trim_end"] = minf(length, float(strip["trim_start"]) + 0.001)
			_clamp_fades(strip, length)
			layer["strips"].append(strip)


func to_data() -> Dictionary:
	var clips: Array = []
	for id in _clips.keys():
		clips.append(_clip_to_json(_clips[id]))
	var data := {
		"clips": clips,
		"layers": _layers.duplicate(true),
		"graphs": _graphs.duplicate(true),
		"next_graph_id": _next_graph_id,
	}
	if _active_clip != "":
		data["active_clip"] = _active_clip
	if _active_layer != "":
		data["active_layer"] = _active_layer
	return data


func _clip_to_json(clip: Dictionary) -> Dictionary:
	var anim: Animation = clip.get("animation")
	var tracks: Array = []
	if anim != null:
		for track_index in range(anim.get_track_count()):
			var track := {
				"path": str(anim.track_get_path(track_index)),
				"type": anim.track_get_type(track_index),
				"interpolation": anim.track_get_interpolation_type(track_index),
				"keys": [],
			}
			for key_index in range(anim.track_get_key_count(track_index)):
				track["keys"].append({
					"t": float(anim.track_get_key_time(track_index, key_index)),
					"v": _value_to_json(anim.track_get_key_value(track_index, key_index)),
					"e": float(anim.track_get_key_transition(track_index, key_index)),
				})
			tracks.append(track)
	return {
		"id": str(clip.get("id", "")),
		"name": str(clip.get("name", "")),
		"duration": maxf(MIN_DURATION, anim.length) if anim != null else MIN_DURATION,
		"loop": anim != null and anim.loop_mode != Animation.LOOP_NONE,
		"tracks": tracks,
		"curve_segments": (clip.get("curve_segments", []) as Array).duplicate(true),
	}


# -------------------------------------------------------------------------
# Helpers
# -------------------------------------------------------------------------

func _find_strip(strip_id: String) -> Dictionary:
	for layer in _layers:
		var strips: Array = layer.get("strips", [])
		for index in range(strips.size()):
			if str(strips[index].get("id", "")) == strip_id:
				return {"layer": layer, "strip": strips[index], "index": index}
	return {}


func _strip_end(strip: Dictionary) -> float:
	var clip: Animation = animation_for(str(strip.get("clip", "")))
	if clip == null:
		return 0.0
	var length := maxf(0.001, clip.length)
	var trim_start := clampf(float(strip.get("trim_start", 0.0)), 0.0, length)
	var trim_end := clampf(float(strip.get("trim_end", length)), trim_start + 0.001, length)
	var speed := maxf(0.05, float(strip.get("speed", 1.0)))
	var repeat := clampf(float(strip.get("repeat", 1.0)), 1.0, 64.0)
	return maxf(0.0, float(strip.get("start", 0.0))) + ((trim_end - trim_start) * repeat) / speed


func _strip_covers(strip: Dictionary, time: float) -> bool:
	var clip: Animation = animation_for(str(strip.get("clip", "")))
	if clip == null:
		return false
	var end := _strip_end(strip)
	return time >= maxf(0.0, float(strip.get("start", 0.0))) - 0.000001 and time <= end + 0.000001


func _clamp_fades(strip: Dictionary, clip_length: float) -> void:
	var trim_start := clampf(float(strip.get("trim_start", 0.0)), 0.0, clip_length)
	var trim_end := clampf(float(strip.get("trim_end", clip_length)), trim_start + 0.001, clip_length)
	var speed := maxf(0.05, float(strip.get("speed", 1.0)))
	var span := (trim_end - trim_start) / speed
	var fade_in := clampf(float(strip.get("fade_in", 0.0)), 0.0, span)
	var fade_out := clampf(float(strip.get("fade_out", 0.0)), 0.0, span)
	if fade_in + fade_out > span and fade_in + fade_out > 0.0:
		var factor := span / (fade_in + fade_out)
		fade_in *= factor
		fade_out *= factor
		push_warning("Prodot Studio: clamped strip fades to the strip duration.")
	strip["fade_in"] = fade_in
	strip["fade_out"] = fade_out


func _new_clip_id() -> String:
	while _clips.has("clip_%d" % _next_clip):
		_next_clip += 1
	var id := "clip_%d" % _next_clip
	_next_clip += 1
	return id


func _new_layer_id() -> String:
	while _layer_exists("layer_%d" % _next_layer):
		_next_layer += 1
	var id := "layer_%d" % _next_layer
	_next_layer += 1
	return id


func _new_strip_id() -> String:
	while _strip_id_exists("strip_%d" % _next_strip):
		_next_strip += 1
	var id := "strip_%d" % _next_strip
	_next_strip += 1
	return id


func _strip_id_exists(id: String) -> bool:
	for layer in _layers:
		for strip in layer.get("strips", []):
			if str(strip.get("id", "")) == id:
				return true
	return false


func _first_clip_id() -> String:
	if _clips.is_empty():
		return ""
	return str(_clips.keys()[0])


func _layer_exists(id: String) -> bool:
	for layer in _layers:
		if str(layer.get("id", "")) == id:
			return true
	return false


func _layer_id_by_name(name: String) -> String:
	for layer in _layers:
		if str(layer.get("name", "")) == name:
			return str(layer.get("id", ""))
	return ""


func _unique_clip_name(base: String) -> String:
	var clean := base.strip_edges()
	if clean == "":
		clean = "Clip"
	var candidate := clean
	var counter := 2
	while _clip_name_exists(candidate):
		candidate = "%s %d" % [clean, counter]
		counter += 1
	return candidate


func _clip_name_exists(name: String) -> bool:
	for id in _clips.keys():
		if str(_clips[id].get("name", "")) == name:
			return true
	return false


func _unique_layer_name(base: String) -> String:
	var clean := base.strip_edges()
	if clean == "":
		clean = "Layer"
	var candidate := clean
	var counter := 2
	while _layer_name_exists(candidate):
		candidate = "%s %d" % [clean, counter]
		counter += 1
	return candidate


func _layer_name_exists(name: String) -> bool:
	for layer in _layers:
		if str(layer.get("name", "")) == name:
			return true
	return false


func _clip_length(id: String) -> float:
	var anim: Animation = animation_for(id)
	return maxf(MIN_DURATION, anim.length) if anim != null else MIN_DURATION


func _document_duration() -> float:
	if _document == null:
		return 8.0
	return maxf(MIN_DURATION, float(_document.duration))


func _document_loop() -> bool:
	if _document == null:
		return true
	return bool(_document.loop)


func _notify_clips() -> void:
	if _silent or _document == null:
		return
	if _document.has_signal("clips_changed"):
		_document.clips_changed.emit()


func _value_to_json(value: Variant) -> Variant:
	if value is Vector3:
		return [value.x, value.y, value.z]
	if value is Quaternion:
		return [value.x, value.y, value.z, value.w]
	return value


func _json_to_vec3(value: Variant) -> Vector3:
	if value is Vector3:
		return value
	if value is Array and value.size() >= 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	return Vector3.ZERO


func _json_to_quat(value: Variant) -> Quaternion:
	if value is Quaternion:
		return value.normalized()
	if value is Array and value.size() >= 4:
		return Quaternion(float(value[0]), float(value[1]), float(value[2]), float(value[3])).normalized()
	return Quaternion.IDENTITY


func _as_vec3(value: Variant) -> Vector3:
	return value if value is Vector3 else _json_to_vec3(value)


func _as_quat(value: Variant) -> Quaternion:
	return value if value is Quaternion else _json_to_quat(value)
