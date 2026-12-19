extends RefCounted
## Motion tracking (beta): the project's tracking data and every operation
## on it, following Blender's Movie Clip Editor workflow.
##
## Clip -> markers (place or Detect Features) -> Track (forward/backward,
## one frame or the sequence) -> Clean Up -> Solve Camera -> Orientation
## (floor, wall, origin, axes, scale) -> Set Up Tracking Scene.
##
## Data lives in the document (`to_data()["tracking"]`), so undo, save and
## load cover it. Long work (tracking, detection, solving) runs in an
## ImportJob off the main thread on a copy of the data; the result is applied
## back on the main thread as one undo step.
##
## Marker coordinates are normalised to the clip frame: x / width, y /
## height, origin top-left. Each track stores its markers as one flat
## PackedFloat64Array with MARKER_STRIDE values per marker, sorted by frame:
## [frame, x, y, flags, c0x, c0y, c1x, c1y, c2x, c2y, c3x, c3y]
## where c* are the pattern corners relative to the marker position
## (top-left, top-right, bottom-right, bottom-left) and flags is a bit set of
## FLAG_KEYED (placed or edited by hand), FLAG_DISABLED (no position at
## this frame: the track stopped or was switched off) and FLAG_ANCHOR (a
## tracked marker the tracker promoted to reference: in Keyframe match mode,
## when the pattern no longer matched its keyframe but still matched the
## previous frame, tracking re-keys there instead of stopping).

const RegionTracker = preload("res://src/core/tracking/region_tracker.gd")
const TrackFrameScript = preload("res://src/core/tracking/track_frame.gd")
const FeatureDetector = preload("res://src/core/tracking/feature_detector.gd")
const CameraSolverScript = preload("res://src/core/tracking/camera_solver.gd")
const M = preload("res://src/core/tracking/track_math.gd")
const ImportJobScript = preload("res://src/core/import_job.gd")
const VideoReference = preload("res://src/core/video_reference.gd")

const MARKER_STRIDE := 12
const FLAG_KEYED := 1
const FLAG_DISABLED := 2
const FLAG_ANCHOR := 4
## A previous-frame match accepted by adaptive re-keying may fall at most
## this much below the minimum correlation against the current reference.
const ADAPT_CORRELATION_SLACK := 0.2
## With validation on, a marker whose worst textured quadrant correlates
## this far below the minimum correlation ends the track.
const SPLIT_CORRELATION_SLACK := 0.3
const FRAME_CACHE := 6
const MAX_SCENE_BUNDLES := 400

var _document = null

var clip_id := ""
var current_frame := 0
## Blender camera data: sensor width and focal length in mm, optical centre
## in normalised frame units, pixel aspect, polynomial radial distortion.
var camera := {}
## Defaults for new tracks (Blender's tracking settings) plus detection,
## solver and clean-up options.
var settings := {}
var tracks: Array[Dictionary] = []
var selected: Array[String] = []
var active := ""
var next_track := 1
## Raw solve: cameras in solver coordinates, stats.
var reconstruction := {}
## Similarity from the solver's frame to the scene (Godot world).
var orientation := Transform3D.IDENTITY
var scene_camera_id := ""
var scene_group_id := ""

var _image_cache: Dictionary = {}
var _image_order: Array = []


func setup(document) -> void:
	_document = document
	reset()


func reset() -> void:
	clip_id = ""
	current_frame = 0
	camera = default_camera()
	settings = default_settings()
	tracks.clear()
	selected.clear()
	active = ""
	next_track = 1
	reconstruction = {}
	orientation = Transform3D.IDENTITY
	scene_camera_id = ""
	scene_group_id = ""
	_image_cache.clear()
	_image_order.clear()


static func default_camera() -> Dictionary:
	return {
		"sensor_width": 36.0,
		"focal_mm": 24.0,
		"cx": 0.5,
		"cy": 0.5,
		"aspect": 1.0,
		"k1": 0.0,
		"k2": 0.0,
		"k3": 0.0,
	}


static func default_settings() -> Dictionary:
	return {
		"track": RegionTracker.default_settings(),
		"detect": {"margin": 16, "threshold": 0.5, "min_distance": 120, "max_count": 40},
		"solver": {
			"keyframe_a": 0,
			"keyframe_b": 24,
			"auto_keyframes": true,
			"tripod": false,
			"refine": {"focal": false, "principal": false, "k1": false, "k2": false, "k3": false},
		},
		"clean": {"frames": 10, "error": 3.0, "action": "select"},
		"scene": {"bundles": true},
	}


# -------------------------------------------------------------------------
# Serialization
# -------------------------------------------------------------------------

func to_data() -> Dictionary:
	var out_tracks: Array = []
	for track in tracks:
		var copy := track.duplicate(true)
		copy["markers"] = Array(track["markers"] as PackedFloat64Array)
		if track.has("bundle"):
			copy["bundle"] = Array(track["bundle"] as PackedFloat64Array)
		out_tracks.append(copy)
	var recon := reconstruction.duplicate(true)
	if recon.has("cameras"):
		recon["cameras"] = Array(reconstruction["cameras"] as PackedFloat64Array)
	return {
		"clip": clip_id,
		"frame": current_frame,
		"camera": camera.duplicate(true),
		"settings": settings.duplicate(true),
		"tracks": out_tracks,
		"selected": selected.duplicate(),
		"active": active,
		"next_track": next_track,
		"reconstruction": recon,
		"orientation": _transform_to_array(orientation),
		"scene_camera": scene_camera_id,
		"scene_group": scene_group_id,
	}


func load_data(raw: Dictionary) -> void:
	reset()
	if raw == null or raw.is_empty():
		return
	clip_id = str(raw.get("clip", ""))
	current_frame = maxi(0, int(raw.get("frame", 0)))
	var cam: Dictionary = raw.get("camera", {})
	for key in camera.keys():
		if cam.has(key):
			camera[key] = float(cam[key])
	_merge_settings(settings, raw.get("settings", {}))
	settings["track"] = RegionTracker.normalize_settings(settings["track"])
	for raw_track in raw.get("tracks", []):
		if not raw_track is Dictionary:
			continue
		var t: Dictionary = (raw_track as Dictionary).duplicate(true)
		t["id"] = str(t.get("id", ""))
		if t["id"] == "":
			continue
		t["name"] = str(t.get("name", t["id"]))
		t["settings"] = RegionTracker.normalize_settings(t.get("settings", settings["track"]))
		t["markers"] = PackedFloat64Array(t.get("markers", []))
		if (t["markers"] as PackedFloat64Array).size() % MARKER_STRIDE != 0:
			t["markers"] = PackedFloat64Array()
		t["hidden"] = bool(t.get("hidden", false))
		t["locked"] = bool(t.get("locked", false))
		if t.has("bundle"):
			var b := PackedFloat64Array(t["bundle"])
			if b.size() == 3:
				t["bundle"] = b
			else:
				t.erase("bundle")
		t["error"] = float(t.get("error", -1.0))
		tracks.append(t)
	for s in raw.get("selected", []):
		if has_track(str(s)):
			selected.append(str(s))
	active = str(raw.get("active", ""))
	if not has_track(active):
		active = ""
	next_track = maxi(int(raw.get("next_track", 1)), tracks.size() + 1)
	var recon: Dictionary = raw.get("reconstruction", {})
	reconstruction = recon.duplicate(true)
	if reconstruction.has("cameras"):
		reconstruction["cameras"] = PackedFloat64Array(reconstruction["cameras"])
	orientation = _transform_from_array(raw.get("orientation", []))
	scene_camera_id = str(raw.get("scene_camera", ""))
	scene_group_id = str(raw.get("scene_group", ""))


static func _merge_settings(target: Dictionary, source: Variant) -> void:
	if not source is Dictionary:
		return
	for key in (source as Dictionary).keys():
		if not target.has(key):
			continue
		if target[key] is Dictionary and source[key] is Dictionary:
			_merge_settings(target[key], source[key])
		else:
			target[key] = source[key]


static func _transform_to_array(t: Transform3D) -> Array:
	return [t.basis.x.x, t.basis.x.y, t.basis.x.z, t.basis.y.x, t.basis.y.y, t.basis.y.z,
		t.basis.z.x, t.basis.z.y, t.basis.z.z, t.origin.x, t.origin.y, t.origin.z]


static func _transform_from_array(a: Variant) -> Transform3D:
	if not (a is Array) or (a as Array).size() != 12:
		return Transform3D.IDENTITY
	var v: Array = a
	return Transform3D(Basis(Vector3(v[0], v[1], v[2]), Vector3(v[3], v[4], v[5]), Vector3(v[6], v[7], v[8])),
		Vector3(v[9], v[10], v[11]))


# -------------------------------------------------------------------------
# Clip
# -------------------------------------------------------------------------

## Video references that have frame proxies (MP4/MOV extractions and image
## sequences); OGV plays only and cannot be tracked.
func clip_candidates() -> Array:
	var out: Array = []
	if _document == null or _document.media_system == null:
		return out
	for ref in _document.media_system.video_references():
		if str(ref.get("kind", "video")) == "ogv":
			continue
		out.append(ref)
	return out


func clip_info() -> Dictionary:
	var info := {"ok": false, "id": clip_id, "name": "", "fps": 24.0, "frames": 0, "width": 0, "height": 0, "error": ""}
	if clip_id == "" or _document == null or _document.media_system == null:
		info["error"] = "Choose a clip."
		return info
	var ref: Dictionary = _document.media_system.video_reference(clip_id)
	if ref.is_empty():
		info["error"] = "The clip was removed from the project."
		return info
	var loaded := VideoReference.manifest_for(_project_dir(), ref)
	if not bool(loaded.get("ok", false)):
		info["error"] = str(loaded.get("error", "The clip has no frames."))
		return info
	var manifest: Dictionary = loaded["manifest"]
	info["name"] = str(ref.get("name", clip_id))
	info["fps"] = maxf(1.0, float(ref.get("fps", manifest.get("fps", 24.0))))
	info["frames"] = Array(manifest.get("frames", [])).size()
	info["width"] = int(ref.get("width", manifest.get("width", 0)))
	info["height"] = int(ref.get("height", manifest.get("height", 0)))
	if (int(info["width"]) <= 0 or int(info["height"]) <= 0) and int(info["frames"]) > 0:
		var first := frame_image(0)
		if first != null:
			info["width"] = first.get_width()
			info["height"] = first.get_height()
	info["ref"] = ref
	info["manifest"] = manifest
	info["ok"] = int(info["frames"]) > 0 and int(info["width"]) > 0
	if not bool(info["ok"]):
		info["error"] = "The clip has no frames."
	return info


func set_clip(id: String) -> void:
	if id == clip_id:
		return
	_edit("Set tracking clip")
	clip_id = id
	current_frame = 0
	_image_cache.clear()
	_image_order.clear()
	_commit()


func _project_dir() -> String:
	if _document == null:
		return ""
	return str(_document.project_dir)


## Frame image for display (small LRU cache, main thread).
func frame_image(index: int) -> Image:
	var key := "%s:%d" % [clip_id, index]
	if _image_cache.has(key):
		_image_order.erase(key)
		_image_order.append(key)
		return _image_cache[key]
	if clip_id == "" or _document == null:
		return null
	var ref: Dictionary = _document.media_system.video_reference(clip_id)
	if ref.is_empty():
		return null
	var image := VideoReference.frame_image(_project_dir(), ref, index)
	if image == null:
		return null
	_image_cache[key] = image
	_image_order.append(key)
	while _image_order.size() > FRAME_CACHE:
		_image_cache.erase(_image_order.pop_front())
	return image


func set_frame(frame: int) -> void:
	var info := clip_info()
	var count := int(info.get("frames", 0))
	current_frame = clampi(frame, 0, maxi(0, count - 1))


## Focal length in clip pixels.
func focal_px(width: int) -> float:
	return float(camera.get("focal_mm", 24.0)) / maxf(0.01, float(camera.get("sensor_width", 36.0))) * float(width)


func intrinsics_px(width: int, height: int) -> Dictionary:
	return {
		"focal": focal_px(width),
		"cx": float(camera.get("cx", 0.5)) * width,
		"cy": float(camera.get("cy", 0.5)) * height,
		"k1": float(camera.get("k1", 0.0)),
		"k2": float(camera.get("k2", 0.0)),
		"k3": float(camera.get("k3", 0.0)),
		"aspect": float(camera.get("aspect", 1.0)),
	}


func set_camera_value(key: String, value: float) -> void:
	if not camera.has(key):
		return
	_edit("Camera " + key)
	match key:
		"sensor_width", "focal_mm":
			value = clampf(value, 0.1, 5000.0)
		"aspect":
			value = clampf(value, 0.1, 10.0)
		"cx", "cy":
			value = clampf(value, -1.0, 2.0)
	camera[key] = value
	_commit()


func set_setting(group: String, key: String, value: Variant) -> void:
	if not settings.has(group):
		return
	_edit("Tracking settings")
	var g: Dictionary = settings[group]
	if key.contains("/"):
		var parts := key.split("/")
		var sub: Dictionary = g.get(parts[0], {})
		sub[parts[1]] = value
		g[parts[0]] = sub
	else:
		g[key] = value
	if group == "track":
		settings["track"] = RegionTracker.normalize_settings(g)
	_commit()


# -------------------------------------------------------------------------
# Tracks and markers
# -------------------------------------------------------------------------

func has_track(id: String) -> bool:
	return _track_index(id) >= 0


func _track_index(id: String) -> int:
	for i in range(tracks.size()):
		if str(tracks[i]["id"]) == id:
			return i
	return -1


func track(id: String) -> Dictionary:
	var i := _track_index(id)
	return tracks[i] if i >= 0 else {}


func track_ids() -> Array[String]:
	var out: Array[String] = []
	for t in tracks:
		out.append(str(t["id"]))
	return out


static func _find_marker(markers: PackedFloat64Array, frame: int) -> int:
	var lo := 0
	var hi := markers.size() / MARKER_STRIDE - 1
	while lo <= hi:
		var mid := (lo + hi) >> 1
		var f := int(markers[mid * MARKER_STRIDE])
		if f == frame:
			return mid
		if f < frame:
			lo = mid + 1
		else:
			hi = mid - 1
	return -1


## Index where a marker of `frame` goes (first marker with a larger frame).
static func _insert_position(markers: PackedFloat64Array, frame: int) -> int:
	var lo := 0
	var hi := markers.size() / MARKER_STRIDE
	while lo < hi:
		var mid := (lo + hi) >> 1
		if int(markers[mid * MARKER_STRIDE]) < frame:
			lo = mid + 1
		else:
			hi = mid
	return lo


## Writes a marker into a packed marker array (replacing one at the same
## frame) and returns the new array.
static func put_marker(markers: PackedFloat64Array, frame: int, pos: Vector2, flags: int, corners: PackedFloat64Array) -> PackedFloat64Array:
	var entry := PackedFloat64Array([frame, pos.x, pos.y, flags])
	entry.append_array(corners)
	var at := _find_marker(markers, frame)
	if at >= 0:
		for k in range(MARKER_STRIDE):
			markers[at * MARKER_STRIDE + k] = entry[k]
		return markers
	var pos_i := _insert_position(markers, frame)
	var out := markers.slice(0, pos_i * MARKER_STRIDE)
	out.append_array(entry)
	out.append_array(markers.slice(pos_i * MARKER_STRIDE))
	return out


static func marker_from(markers: PackedFloat64Array, index: int) -> Dictionary:
	var b := index * MARKER_STRIDE
	return {
		"frame": int(markers[b]),
		"position": Vector2(markers[b + 1], markers[b + 2]),
		"keyed": (int(markers[b + 3]) & FLAG_KEYED) != 0,
		"disabled": (int(markers[b + 3]) & FLAG_DISABLED) != 0,
		"corners": markers.slice(b + 4, b + MARKER_STRIDE),
	}


## Marker exactly at `frame`, or {}.
func marker_at(track_id: String, frame: int) -> Dictionary:
	var t := track(track_id)
	if t.is_empty():
		return {}
	var markers: PackedFloat64Array = t["markers"]
	var i := _find_marker(markers, frame)
	return marker_from(markers, i) if i >= 0 else {}


## Blender's display rule: the marker at `frame`, else the last one before
## it (shown as an estimate), else {}. Adds "exact".
func marker_for_display(track_id: String, frame: int) -> Dictionary:
	var t := track(track_id)
	if t.is_empty():
		return {}
	var markers: PackedFloat64Array = t["markers"]
	var count := markers.size() / MARKER_STRIDE
	if count == 0:
		return {}
	var i := _find_marker(markers, frame)
	if i >= 0:
		var m := marker_from(markers, i)
		m["exact"] = true
		return m
	var before := _insert_position(markers, frame) - 1
	if before < 0:
		return {}
	var mb := marker_from(markers, before)
	mb["exact"] = false
	return mb


func marker_frames(track_id: String) -> PackedInt32Array:
	var out := PackedInt32Array()
	var t := track(track_id)
	if t.is_empty():
		return out
	var markers: PackedFloat64Array = t["markers"]
	for i in range(markers.size() / MARKER_STRIDE):
		out.append(int(markers[i * MARKER_STRIDE]))
	return out


## Pattern corners relative to the centre, normalised, for a square of
## `size` pixels.
func _square_offsets(size_px: float, width: int, height: int) -> PackedFloat64Array:
	var hx := size_px * 0.5 / maxf(1.0, width)
	var hy := size_px * 0.5 / maxf(1.0, height)
	return PackedFloat64Array([-hx, -hy, hx, -hy, hx, hy, -hx, hy])


## Adds a track with a keyed marker at `pos` (normalised) on the current
## frame. Returns the track id.
func add_track_at(pos: Vector2, frame: int = -1) -> String:
	var info := clip_info()
	if not bool(info["ok"]):
		return ""
	if frame < 0:
		frame = current_frame
	_edit("Add marker")
	var id := _add_track_raw(pos, frame, info)
	selected.clear()
	selected.append(id)
	active = id
	_commit()
	return id


func _add_track_raw(pos: Vector2, frame: int, info: Dictionary) -> String:
	var id := "trk_%d" % next_track
	var name := "Track.%03d" % next_track
	next_track += 1
	var s: Dictionary = (settings["track"] as Dictionary).duplicate(true)
	var offsets := _square_offsets(float(s["pattern_size"]), int(info["width"]), int(info["height"]))
	var markers := put_marker(PackedFloat64Array(), frame, pos.clamp(Vector2.ZERO, Vector2.ONE), FLAG_KEYED, offsets)
	tracks.append({
		"id": id,
		"name": name,
		"settings": s,
		"markers": markers,
		"hidden": false,
		"locked": false,
		"error": -1.0,
	})
	return id


## Moves (or creates) the marker of `track_id` at `frame` to `pos` and keys
## it, like dragging a marker in Blender. `begin` / `finish` group a drag
## into one undo step.
func move_marker(track_id: String, frame: int, pos: Vector2, begin: bool = true, finish: bool = true) -> void:
	var i := _track_index(track_id)
	if i < 0 or bool(tracks[i].get("locked", false)):
		return
	if begin:
		_edit("Move marker")
	var t: Dictionary = tracks[i]
	var markers: PackedFloat64Array = t["markers"]
	var shown := marker_for_display(track_id, frame)
	var corners: PackedFloat64Array
	if shown.is_empty():
		var info := clip_info()
		corners = _square_offsets(float(t["settings"]["pattern_size"]), int(info["width"]), int(info["height"]))
	else:
		corners = shown["corners"]
	t["markers"] = put_marker(markers, frame, pos.clamp(Vector2.ZERO, Vector2.ONE), FLAG_KEYED, corners)
	_invalidate_bundle(t)
	if finish:
		_commit()


func end_marker_drag() -> void:
	_commit()


## Re-shapes the pattern of the selected tracks' markers at the current
## frame to a square of the track's pattern size (after a size change).
func reset_pattern(track_id: String, frame: int) -> void:
	var i := _track_index(track_id)
	if i < 0:
		return
	var t: Dictionary = tracks[i]
	var markers: PackedFloat64Array = t["markers"]
	var mi := _find_marker(markers, frame)
	if mi < 0:
		return
	var info := clip_info()
	var m := marker_from(markers, mi)
	var offsets := _square_offsets(float(t["settings"]["pattern_size"]), int(info["width"]), int(info["height"]))
	var flags := FLAG_KEYED | (FLAG_DISABLED if bool(m["disabled"]) else 0)
	t["markers"] = put_marker(markers, frame, m["position"], flags, offsets)


func set_marker_disabled(track_id: String, frame: int, disabled: bool) -> void:
	var i := _track_index(track_id)
	if i < 0:
		return
	_edit("Disable marker" if disabled else "Enable marker")
	var t: Dictionary = tracks[i]
	var markers: PackedFloat64Array = t["markers"]
	var shown := marker_for_display(track_id, frame)
	if shown.is_empty():
		_cancel()
		return
	var flags := FLAG_KEYED | (FLAG_DISABLED if disabled else 0)
	t["markers"] = put_marker(markers, frame, shown["position"], flags, shown["corners"])
	_invalidate_bundle(t)
	_commit()


## Blender's Clear Path: "after" removes markers after the frame, "before"
## before it, "all" every marker except the one at the frame.
func clear_path(ids: Array, frame: int, mode: String) -> void:
	_edit("Clear path")
	for id in ids:
		var i := _track_index(str(id))
		if i < 0:
			continue
		var t: Dictionary = tracks[i]
		var markers: PackedFloat64Array = t["markers"]
		var out := PackedFloat64Array()
		for k in range(markers.size() / MARKER_STRIDE):
			var f := int(markers[k * MARKER_STRIDE])
			var keep := true
			match mode:
				"after":
					keep = f <= frame
				"before":
					keep = f >= frame
				_:
					keep = f == frame
			if keep:
				out.append_array(markers.slice(k * MARKER_STRIDE, (k + 1) * MARKER_STRIDE))
		t["markers"] = out
		_invalidate_bundle(t)
	_commit()


func delete_tracks(ids: Array) -> void:
	if ids.is_empty():
		return
	_edit("Delete tracks" if ids.size() > 1 else "Delete track")
	for id in ids:
		var i := _track_index(str(id))
		if i >= 0:
			tracks.remove_at(i)
		selected.erase(str(id))
		if active == str(id):
			active = ""
	_commit()


func rename_track(id: String, new_name: String) -> void:
	var i := _track_index(id)
	var clean := new_name.strip_edges()
	if i < 0 or clean == "":
		return
	_edit("Rename track")
	tracks[i]["name"] = clean
	_commit()


func set_track_flag(ids: Array, key: String, value: bool) -> void:
	if not key in ["hidden", "locked"]:
		return
	_edit("Hide tracks" if key == "hidden" else "Lock tracks")
	for id in ids:
		var i := _track_index(str(id))
		if i >= 0:
			tracks[i][key] = value
	_commit()


## Applies one tracking setting to the given tracks (and to the defaults for
## new tracks).
func set_track_setting(ids: Array, key: String, value: Variant) -> void:
	_edit("Track settings")
	var defaults: Dictionary = settings["track"]
	defaults[key] = value
	settings["track"] = RegionTracker.normalize_settings(defaults)
	for id in ids:
		var i := _track_index(str(id))
		if i < 0:
			continue
		var s: Dictionary = tracks[i]["settings"]
		s[key] = value
		tracks[i]["settings"] = RegionTracker.normalize_settings(s)
		if key == "pattern_size":
			reset_pattern(str(id), current_frame)
		if key == "weight":
			_invalidate_bundle(tracks[i])
	_commit()


## Blender's Join Tracks: merges the selected tracks into the active one.
## Where several have a marker on the same frame, positions are averaged.
func join_tracks(ids: Array) -> String:
	var keep := active if ids.has(active) else (str(ids[0]) if not ids.is_empty() else "")
	if keep == "" or ids.size() < 2:
		return ""
	_edit("Join tracks")
	var sums: Dictionary = {}
	for id in ids:
		var t := track(str(id))
		if t.is_empty():
			continue
		var markers: PackedFloat64Array = t["markers"]
		for k in range(markers.size() / MARKER_STRIDE):
			var m := marker_from(markers, k)
			if bool(m["disabled"]):
				continue
			var f: int = m["frame"]
			if not sums.has(f):
				sums[f] = [Vector2.ZERO, 0, m["corners"], 0]
			var entry: Array = sums[f]
			entry[0] = (entry[0] as Vector2) + (m["position"] as Vector2)
			entry[1] = int(entry[1]) + 1
			if bool(m["keyed"]):
				entry[3] = FLAG_KEYED
	var frames: Array = sums.keys()
	frames.sort()
	var out := PackedFloat64Array()
	for f in frames:
		var entry: Array = sums[f]
		out = put_marker(out, int(f), (entry[0] as Vector2) / float(entry[1]), int(entry[3]), entry[2])
	for id in ids:
		if str(id) == keep:
			continue
		var i := _track_index(str(id))
		if i >= 0:
			tracks.remove_at(i)
		selected.erase(str(id))
	var ki := _track_index(keep)
	tracks[ki]["markers"] = out
	_invalidate_bundle(tracks[ki])
	selected.clear()
	selected.append(keep)
	active = keep
	_commit()
	return keep


func select(ids: Array, extend: bool = false) -> void:
	if not extend:
		selected.clear()
	for id in ids:
		var sid := str(id)
		if has_track(sid) and not selected.has(sid):
			selected.append(sid)
	active = str(ids[ids.size() - 1]) if not ids.is_empty() else ("" if not extend else active)
	_notify()


func toggle_select(id: String) -> void:
	if selected.has(id):
		selected.erase(id)
		if active == id:
			active = selected[selected.size() - 1] if not selected.is_empty() else ""
	elif has_track(id):
		selected.append(id)
		active = id
	_notify()


func select_all(on: bool) -> void:
	selected.clear()
	if on:
		for t in tracks:
			if not bool(t.get("hidden", false)):
				selected.append(str(t["id"]))
	active = selected[selected.size() - 1] if not selected.is_empty() else ""
	_notify()


## Nearest visible marker centre to `pos` (normalised) within `radius`
## (normalised), or "".
func pick(pos: Vector2, frame: int, radius: Vector2) -> String:
	var best := ""
	var best_d := INF
	for t in tracks:
		if bool(t.get("hidden", false)):
			continue
		var m := marker_for_display(str(t["id"]), frame)
		if m.is_empty():
			continue
		var d := ((m["position"] as Vector2) - pos) / radius
		var dist := d.length()
		if dist <= 1.0 and dist < best_d:
			best_d = dist
			best = str(t["id"])
	return best


# -------------------------------------------------------------------------
# Clean Up (Blender: Clean Tracks)
# -------------------------------------------------------------------------

## Tracks whose longest run of enabled consecutive markers is shorter than
## `frames`, or whose reprojection error exceeds `error` (when solved).
## "select" selects them, "delete_track" removes them, "delete_segments"
## removes only the short segments.
func clean_tracks(frames: int, error: float, action: String) -> Array[String]:
	var bad: Array[String] = []
	var segment_cuts: Dictionary = {}
	for t in tracks:
		var id := str(t["id"])
		var markers: PackedFloat64Array = t["markers"]
		var segments := _segments(markers)
		var longest := 0
		var short: Array = []
		for seg in segments:
			var length := int(seg[1]) - int(seg[0]) + 1
			longest = maxi(longest, length)
			if frames > 0 and length < frames:
				short.append(seg)
		var too_short := frames > 0 and longest < frames
		var too_bad := error > 0.0 and float(t.get("error", -1.0)) > error
		if too_short or too_bad:
			bad.append(id)
		elif not short.is_empty():
			segment_cuts[id] = short
	match action:
		"delete_track":
			if not bad.is_empty():
				delete_tracks(bad)
		"delete_segments":
			_edit("Clean tracks")
			for id in bad:
				# A track with no good segment goes completely.
				var i := _track_index(id)
				if i >= 0 and float(tracks[i].get("error", -1.0)) > error and error > 0.0:
					tracks.remove_at(i)
					selected.erase(id)
					continue
				segment_cuts[id] = _segments(tracks[i]["markers"]) if i >= 0 else []
			for id in segment_cuts.keys():
				var i := _track_index(str(id))
				if i < 0:
					continue
				var markers: PackedFloat64Array = tracks[i]["markers"]
				var out := PackedFloat64Array()
				for k in range(markers.size() / MARKER_STRIDE):
					var f := int(markers[k * MARKER_STRIDE])
					var drop := false
					for seg in segment_cuts[id]:
						if f >= int(seg[0]) and f <= int(seg[1]):
							drop = true
							break
					if not drop:
						out.append_array(markers.slice(k * MARKER_STRIDE, (k + 1) * MARKER_STRIDE))
				tracks[i]["markers"] = out
				_invalidate_bundle(tracks[i])
			_commit()
		_:
			select(bad)
	return bad


## Runs of consecutive enabled frames: [[first, last], ...].
static func _segments(markers: PackedFloat64Array) -> Array:
	var out: Array = []
	var start := -1
	var last := -10
	for k in range(markers.size() / MARKER_STRIDE):
		var f := int(markers[k * MARKER_STRIDE])
		var disabled := (int(markers[k * MARKER_STRIDE + 3]) & FLAG_DISABLED) != 0
		if disabled:
			if start >= 0:
				out.append([start, last])
			start = -1
			continue
		if start >= 0 and f == last + 1:
			last = f
			continue
		if start >= 0:
			out.append([start, last])
		start = f
		last = f
	if start >= 0:
		out.append([start, last])
	return out


# -------------------------------------------------------------------------
# Tracking job
# -------------------------------------------------------------------------

## Starts tracking the selected (unlocked, visible) tracks from the current
## frame. direction: 1 forward, -1 backward. sequence: until every track
## stops, otherwise one frame. Returns the job, or null with `last_error`.
var last_error := ""


func start_tracking(direction: int, sequence: bool, threaded: bool = true) -> RefCounted:
	last_error = ""
	var info := clip_info()
	if not bool(info["ok"]):
		last_error = str(info["error"])
		return null
	var ctx_tracks: Array = []
	for id in selected:
		var t := track(id)
		if t.is_empty() or bool(t.get("hidden", false)) or bool(t.get("locked", false)):
			continue
		var m := marker_at(id, current_frame)
		if m.is_empty() or bool(m["disabled"]):
			continue
		ctx_tracks.append({"id": id, "settings": (t["settings"] as Dictionary).duplicate(true),
			"markers": (t["markers"] as PackedFloat64Array).duplicate()})
	if ctx_tracks.is_empty():
		last_error = "Select tracks that have a marker on this frame."
		return null
	var ctx := {
		"project_dir": _project_dir(),
		"ref": info["ref"],
		"manifest": info["manifest"],
		"frames": int(info["frames"]),
		"width": int(info["width"]),
		"height": int(info["height"]),
		"start": current_frame,
		"direction": 1 if direction >= 0 else -1,
		"sequence": sequence,
		"tracks": ctx_tracks,
	}
	var job = ImportJobScript.new()
	job.start(func(j) -> Dictionary: return _track_work(j, ctx), threaded)
	return job


## Applies a finished tracking job as one undo step.
func apply_tracking(result: Dictionary) -> void:
	if not bool(result.get("ok", false)):
		return
	var changed: Dictionary = result.get("tracks", {})
	if changed.is_empty():
		return
	_edit("Track markers")
	for id in changed.keys():
		var i := _track_index(str(id))
		if i < 0:
			continue
		tracks[i]["markers"] = changed[id]
		_invalidate_bundle(tracks[i])
	current_frame = int(result.get("frame", current_frame))
	_commit()


static func _track_work(job, ctx: Dictionary) -> Dictionary:
	var w: int = ctx["width"]
	var h: int = ctx["height"]
	var count: int = ctx["frames"]
	var dir: int = ctx["direction"]
	var start: int = ctx["start"]
	var tracks_ctx: Array = ctx["tracks"]
	var active := PackedByteArray()
	active.resize(tracks_ctx.size())
	active.fill(1)
	var tracked := PackedInt32Array()
	tracked.resize(tracks_ctx.size())
	var cache: Dictionary = {}
	var order: Array = []
	var frame := start
	var last_frame := start
	var total := count - 1 - start if dir > 0 else start
	if not bool(ctx["sequence"]):
		total = 1
	var steps := 0
	var stop_reason := ""
	while true:
		var next := frame + dir
		if next < 0 or next >= count:
			stop_reason = "end"
			break
		if job != null and job.is_cancelled():
			stop_reason = "cancelled"
			break
		var any := false
		for k in range(tracks_ctx.size()):
			if active[k] != 0:
				any = true
		if not any:
			stop_reason = "lost"
			break
		var cur = _cached_frame(ctx, cache, order, next, w, h)
		if cur == null:
			stop_reason = "frame"
			break
		var jobs: Array = []
		for k in range(tracks_ctx.size()):
			if active[k] == 0:
				continue
			var t: Dictionary = tracks_ctx[k]
			var limit := int(t["settings"].get("frames_limit", 0))
			if limit > 0 and tracked[k] >= limit:
				active[k] = 0
				continue
			var prep := _prepare_step(ctx, cache, order, t, frame, next, dir)
			if prep.is_empty():
				active[k] = 0
				continue
			prep["k"] = k
			prep["cur"] = cur
			jobs.append(prep)
		if jobs.is_empty():
			stop_reason = "lost"
			break
		var results: Array = []
		for item in jobs:
			results.append({})
		var run := func(index: int) -> void:
			var it: Dictionary = jobs[index]
			var out: Dictionary = results[index]
			out.merge(_track_one(it), true)
		if jobs.size() > 1 and OS.get_processor_count() > 1:
			var gid := WorkerThreadPool.add_group_task(run, jobs.size(), -1, true, "Track markers")
			WorkerThreadPool.wait_for_group_task_completion(gid)
		else:
			for index in range(jobs.size()):
				run.call(index)
		for index in range(jobs.size()):
			var it: Dictionary = jobs[index]
			var r: Dictionary = results[index]
			var k: int = it["k"]
			var t: Dictionary = tracks_ctx[k]
			var markers: PackedFloat64Array = t["markers"]
			var existing := _find_marker(markers, next)
			if existing >= 0 and (int(markers[existing * MARKER_STRIDE + 3]) & FLAG_KEYED) != 0 \
					and (int(markers[existing * MARKER_STRIDE + 3]) & FLAG_DISABLED) == 0:
				# A hand-placed marker ahead wins; tracking continues from it.
				tracked[k] += 1
				continue
			if bool(r.get("ok", false)):
				var corners_px: PackedFloat64Array = r["corners"]
				var center := RegionTracker.center_of(corners_px)
				var offsets := PackedFloat64Array()
				for c in range(4):
					offsets.append((corners_px[c * 2] - center.x) / w)
					offsets.append((corners_px[c * 2 + 1] - center.y) / h)
				t["markers"] = put_marker(markers, next, Vector2(center.x / w, center.y / h), FLAG_ANCHOR if bool(r.get("anchor", false)) else 0, offsets)
				tracked[k] += 1
			else:
				# Blender ends the track with a disabled marker.
				var prev := _find_marker(markers, frame)
				var pos := Vector2(markers[prev * MARKER_STRIDE + 1], markers[prev * MARKER_STRIDE + 2])
				t["markers"] = put_marker(markers, next, pos, FLAG_DISABLED, markers.slice(prev * MARKER_STRIDE + 4, prev * MARKER_STRIDE + MARKER_STRIDE))
				t["failure"] = str(r.get("error", ""))
				active[k] = 0
		frame = next
		last_frame = frame
		steps += 1
		if job != null:
			job.report("Tracking frame %d" % frame, float(steps) / maxf(1.0, total), float(steps + 1) / maxf(1.0, total), 0.5)
		if not bool(ctx["sequence"]):
			stop_reason = "step"
			break
	var out_tracks: Dictionary = {}
	var failures: Dictionary = {}
	for t in tracks_ctx:
		out_tracks[str(t["id"])] = t["markers"]
		if t.has("failure"):
			failures[str(t["id"])] = t["failure"]
	return {"ok": true, "tracks": out_tracks, "frame": last_frame, "steps": steps, "stop": stop_reason, "failures": failures}


## Tracks one prepared marker step. Beyond Blender's tracker:
## - Adaptive keyframe: in Keyframe match mode, a marker whose correlation
##   with its reference falls below rekey_level() (still a sound match)
##   becomes the new reference (FLAG_ANCHOR), so slow changes of view, scale
##   or lighting do not end the track the way they end a Blender track. If
##   the reference stops matching altogether, a confident match with the
##   previous frame that still resembles the reference is accepted.
## - Split check: when one textured quadrant of the pattern stops matching
##   while the whole still passes, the pattern straddles an occluder or two
##   surfaces and its position is about to slide; the track ends there.
## - Forward-backward check: the new marker is tracked back to the previous
##   frame and must land where it came from; a pattern that slid onto an
##   occluding edge or jumped to a look-alike fails this and the track stops
##   there instead of feeding a wrong path to the solver.
static func _track_one(it: Dictionary) -> Dictionary:
	var s: Dictionary = it["settings"]
	var r: Dictionary = RegionTracker.track(it["ref"], it["ref_corners"], it["cur"], it["guess"],
		it["search_center"], it["search_half"], s)
	if not bool(r["ok"]) and it.has("fallback"):
		r = RegionTracker.track(it["ref"], it["ref_corners"], it["cur"], it["fallback"],
			it["search_center"], it["search_half"], s)
	var adapt: bool = bool(s.get("adapt", false)) and str(s.get("match", "keyframe")) == "keyframe"
	var min_corr := float(s.get("min_correlation", 0.75))
	if adapt and bool(r["ok"]) and float(r["correlation"]) < rekey_level(min_corr):
		# Still a sound match, but the view is drifting away from the
		# reference: re-key here while the match can be trusted - unless one
		# side of the pattern no longer matches, which is an occluder or
		# another surface coming in, not a change of view. Then the track
		# keeps its reference and stops when the match fails, as in Blender.
		if float(r.get("quadrant_min", -1.0)) >= min_corr - ADAPT_CORRELATION_SLACK:
			r["anchor"] = true
	elif adapt and not bool(r["ok"]) and bool(it.get("keyframe_ref", false)) and it.get("prev") != null:
		# The reference no longer matches (the view changed faster than the
		# re-keying): accept a confident match with the previous frame that
		# still resembles the reference.
		var again := RegionTracker.track(it["prev"], it["prev_corners"], it["cur"], it["guess"],
			it["search_center"], it["search_half"], s)
		if bool(again["ok"]) and float(again["correlation"]) < rekey_level(min_corr):
			again["ok"] = false
		if bool(again["ok"]):
			var resemblance := RegionTracker.correlation_detail(it["ref"], it["ref_corners"], it["cur"], again["corners"])
			if float(resemblance["corr"]) < min_corr - ADAPT_CORRELATION_SLACK \
					or float(resemblance["quadrant_min"]) < min_corr - ADAPT_CORRELATION_SLACK:
				again["ok"] = false
		if bool(again["ok"]):
			r = again
			r["anchor"] = true
	if bool(r["ok"]) and bool(s.get("validate", true)) \
			and float(r.get("quadrant_min", 1.0)) < min_corr - SPLIT_CORRELATION_SLACK:
		# One side of the pattern stopped matching while the whole still
		# passes: an occluder or a second surface. Positions from here on
		# would slide, so the track ends.
		r["ok"] = false
		r["error"] = "Part of the pattern stopped matching (occlusion or an edge between surfaces)."
	if bool(r["ok"]) and bool(s.get("validate", true)) and it.get("prev") != null:
		var cur = it["cur"]
		var prev_corners: PackedFloat64Array = it["prev_corners"]
		var tolerance := backward_tolerance(cur.width, cur.height)
		# Track back with the same tracker, from where the marker landed (no
		# hint of where it came from), over the same search area.
		var corners: PackedFloat64Array = r["corners"]
		var from := RegionTracker.center_of(corners)
		var back_settings := s.duplicate()
		back_settings["min_correlation"] = -1.0
		# One frame of deformation is tiny: a translation is enough to find
		# where the pattern came from, at a fraction of the cost.
		back_settings["motion_model"] = "loc"
		var back := RegionTracker.track(cur, corners, it["prev"], corners, from, it["search_half"], back_settings)
		var miss := RegionTracker.center_of(back["corners"]).distance_to(RegionTracker.center_of(prev_corners))
		if not bool(back["ok"]) or miss > tolerance:
			r["ok"] = false
			r["error"] = "Forward-backward check failed (%.2f px)." % miss
	return r


## Correlation with the reference below which an accepted marker becomes
## the new reference (adaptive keyframe): 0.8 for the default minimum 0.75.
static func rekey_level(min_corr: float) -> float:
	return min_corr + 0.2 * (1.0 - min_corr)


## Largest forward-backward miss, in pixels, for a frame size: 0.7 px at
## 320x240, 1.6 px at 1080p, 2.7 px at 4K.
static func backward_tolerance(w: int, h: int) -> float:
	return 0.5 + 0.0005 * sqrt(float(w * w + h * h))


## Frame `index` as a TrackFrame, from the job's small cache.
static func _cached_frame(ctx: Dictionary, cache: Dictionary, order: Array, index: int, w: int, h: int):
	if cache.has(index):
		order.erase(index)
		order.append(index)
		return cache[index]
	var path := VideoReference.frame_path_for_manifest(str(ctx["project_dir"]), ctx["ref"], ctx["manifest"], index)
	if path == "" or not FileAccess.file_exists(path):
		return null
	var image := Image.new()
	if image.load(path) != OK:
		return null
	if image.get_width() != w or image.get_height() != h:
		image.resize(w, h, Image.INTERPOLATE_BILINEAR)
	var frame = TrackFrameScript.from_image(image)
	cache[index] = frame
	order.append(index)
	while order.size() > FRAME_CACHE:
		cache.erase(order.pop_front())
	return frame


## Everything one marker needs to be tracked from `frame` to `next`.
static func _prepare_step(ctx: Dictionary, cache: Dictionary, order: Array, t: Dictionary, frame: int, next: int, dir: int) -> Dictionary:
	var w: int = ctx["width"]
	var h: int = ctx["height"]
	var markers: PackedFloat64Array = t["markers"]
	var mi := _find_marker(markers, frame)
	if mi < 0 or (int(markers[mi * MARKER_STRIDE + 3]) & FLAG_DISABLED) != 0:
		return {}
	var s: Dictionary = t["settings"]
	var prev_corners := _corners_px(markers, mi, w, h)
	var ref_index := mi
	if str(s.get("match", "keyframe")) == "keyframe":
		# The closest hand-placed (or re-keyed) marker at or behind the
		# current frame.
		var k := mi
		while k >= 0 and k < markers.size() / MARKER_STRIDE:
			var flags := int(markers[k * MARKER_STRIDE + 3])
			if (flags & (FLAG_KEYED | FLAG_ANCHOR)) != 0 and (flags & FLAG_DISABLED) == 0:
				break
			k -= dir
		if k >= 0 and k < markers.size() / MARKER_STRIDE:
			ref_index = k
	var ref_frame := int(markers[ref_index * MARKER_STRIDE])
	var ref = _cached_frame(ctx, cache, order, ref_frame, w, h)
	if ref == null:
		return {}
	var ref_corners := _corners_px(markers, ref_index, w, h)
	var center := RegionTracker.center_of(prev_corners)
	var guess := prev_corners
	var out := {}
	# Constant-velocity prediction from the previous tracked step.
	var back := _find_marker(markers, frame - dir)
	if back >= 0 and (int(markers[back * MARKER_STRIDE + 3]) & FLAG_DISABLED) == 0:
		var back_center := Vector2(markers[back * MARKER_STRIDE + 1] * w, markers[back * MARKER_STRIDE + 2] * h)
		var velocity := center - back_center
		if velocity.length() > 0.5:
			guess = RegionTracker.translate_corners(prev_corners, velocity)
			out["fallback"] = prev_corners
	var search := float(s.get("search_size", 71))
	if ref_frame != frame:
		# The previous frame, for adaptive re-keying and the backward check.
		out["prev"] = _cached_frame(ctx, cache, order, frame, w, h)
	else:
		out["prev"] = ref
	out["prev_corners"] = prev_corners
	out["keyframe_ref"] = ref_frame != frame
	out["ref"] = ref
	out["ref_corners"] = ref_corners
	out["guess"] = guess
	out["search_center"] = center
	out["search_half"] = Vector2(search * 0.5, search * 0.5)
	out["settings"] = s
	return out


static func _corners_px(markers: PackedFloat64Array, index: int, w: int, h: int) -> PackedFloat64Array:
	var b := index * MARKER_STRIDE
	var x := markers[b + 1] * w
	var y := markers[b + 2] * h
	var out := PackedFloat64Array()
	out.resize(8)
	for c in range(4):
		out[c * 2] = x + markers[b + 4 + c * 2] * w
		out[c * 2 + 1] = y + markers[b + 5 + c * 2] * h
	return out


# -------------------------------------------------------------------------
# Detect Features
# -------------------------------------------------------------------------

func start_detect(threaded: bool = true) -> RefCounted:
	last_error = ""
	var info := clip_info()
	if not bool(info["ok"]):
		last_error = str(info["error"])
		return null
	var image := frame_image(current_frame)
	if image == null:
		last_error = "This frame could not be read."
		return null
	var opts: Dictionary = (settings["detect"] as Dictionary).duplicate(true)
	var copy := image.duplicate() as Image
	var w: int = info["width"]
	var h: int = info["height"]
	var job = ImportJobScript.new()
	job.start(func(j) -> Dictionary:
		j.report("Detecting features", 0.1, 0.9, 1.5)
		if copy.get_width() != w or copy.get_height() != h:
			copy.resize(w, h, Image.INTERPOLATE_BILINEAR)
		var frame = TrackFrameScript.from_image(copy)
		var found := FeatureDetector.detect(frame, opts)
		return {"ok": true, "features": found, "width": w, "height": h}, threaded)
	return job


## Adds one track per detected feature, selected, as one undo step.
func apply_detect(result: Dictionary) -> int:
	var found: Array = result.get("features", [])
	if found.is_empty():
		return 0
	var info := clip_info()
	if not bool(info["ok"]):
		return 0
	_edit("Detect features")
	selected.clear()
	var w := float(result.get("width", info["width"]))
	var h := float(result.get("height", info["height"]))
	for f in found:
		var p: Vector2 = f["position"]
		var id := _add_track_raw(Vector2(p.x / w, p.y / h), current_frame, info)
		selected.append(id)
		active = id
	_commit()
	return found.size()


# -------------------------------------------------------------------------
# Camera solve
# -------------------------------------------------------------------------

func build_problem() -> Dictionary:
	var info := clip_info()
	var w: int = info.get("width", 0)
	var h: int = info.get("height", 0)
	var out_tracks: Array = []
	for t in tracks:
		var markers: PackedFloat64Array = t["markers"]
		var dict: Dictionary = {}
		for k in range(markers.size() / MARKER_STRIDE):
			if (int(markers[k * MARKER_STRIDE + 3]) & FLAG_DISABLED) != 0:
				continue
			dict[int(markers[k * MARKER_STRIDE])] = Vector2(markers[k * MARKER_STRIDE + 1] * w, markers[k * MARKER_STRIDE + 2] * h)
		if dict.size() < 2:
			continue
		out_tracks.append({"id": str(t["id"]), "weight": float(t["settings"].get("weight", 1.0)), "markers": dict})
	var s: Dictionary = settings["solver"]
	return {
		"width": w,
		"height": h,
		"intrinsics": intrinsics_px(w, h),
		"tracks": out_tracks,
		"keyframe_a": int(s.get("keyframe_a", 0)),
		"keyframe_b": int(s.get("keyframe_b", 24)),
		"auto_keyframes": bool(s.get("auto_keyframes", true)),
		"tripod": bool(s.get("tripod", false)),
		"refine": (s.get("refine", {}) as Dictionary).duplicate(true),
	}


func start_solve(threaded: bool = true) -> RefCounted:
	last_error = ""
	var info := clip_info()
	if not bool(info["ok"]):
		last_error = str(info["error"])
		return null
	var problem := build_problem()
	if (problem["tracks"] as Array).size() < CameraSolverScript.MIN_INIT_TRACKS:
		last_error = "At least %d tracks with two or more markers are needed. Blender recommends 8 or more tracks spread over the frame on every solved frame." % CameraSolverScript.MIN_INIT_TRACKS
		return null
	var job = ImportJobScript.new()
	job.start(func(j) -> Dictionary:
		var solver = CameraSolverScript.new()
		return solver.solve(problem, j), threaded)
	return job


## Stores a finished solve as one undo step. Refined intrinsics are written
## back to the camera settings, as Blender does.
func apply_solve(result: Dictionary) -> bool:
	if not bool(result.get("ok", false)):
		return false
	var info := clip_info()
	var w := float(info.get("width", 1))
	var h := float(info.get("height", 1))
	_edit("Solve camera")
	var cams: Dictionary = result.get("cameras", {})
	var frames: Array = cams.keys()
	frames.sort()
	var flat := PackedFloat64Array()
	for f in frames:
		var c: Dictionary = cams[f]
		flat.append(float(f))
		flat.append_array(c["r"])
		flat.append_array(c["t"])
	var bundles: Dictionary = result.get("bundles", {})
	var errors: Dictionary = result.get("track_errors", {})
	for t in tracks:
		var id := str(t["id"])
		if bundles.has(id):
			t["bundle"] = (bundles[id] as PackedFloat64Array).duplicate()
			t["error"] = float(errors.get(id, -1.0))
		else:
			t.erase("bundle")
			t["error"] = -1.0
	var ki: Dictionary = result.get("intrinsics", {})
	if not ki.is_empty():
		camera["focal_mm"] = float(ki["focal"]) / w * float(camera["sensor_width"])
		camera["cx"] = float(ki["cx"]) / w
		camera["cy"] = float(ki["cy"]) / h
		camera["k1"] = float(ki["k1"])
		camera["k2"] = float(ki["k2"])
		camera["k3"] = float(ki["k3"])
	var frame_errors: Dictionary = result.get("frame_errors", {})
	var fe := PackedFloat64Array()
	var fe_keys: Array = frame_errors.keys()
	fe_keys.sort()
	for f in fe_keys:
		fe.append(float(f))
		fe.append(float(frame_errors[f]))
	reconstruction = {
		"ok": true,
		"cameras": flat,
		"average_error": float(result.get("average_error", 0.0)),
		"keyframe_a": int(result.get("keyframe_a", 0)),
		"keyframe_b": int(result.get("keyframe_b", 0)),
		"tripod": bool(result.get("tripod", false)),
		"solved_frames": int(result.get("solved_frames", 0)),
		"total_frames": int(result.get("total_frames", 0)),
		"frame_errors": Array(fe),
		"width": int(w),
		"height": int(h),
		"log": result.get("log", []),
	}
	if bool(settings["solver"].get("auto_keyframes", true)):
		settings["solver"]["keyframe_a"] = int(result.get("keyframe_a", 0))
		settings["solver"]["keyframe_b"] = int(result.get("keyframe_b", 0))
	_commit()
	return true


func has_solve() -> bool:
	return bool(reconstruction.get("ok", false))


func clear_solve() -> void:
	_edit("Clear solution")
	reconstruction = {}
	for t in tracks:
		t.erase("bundle")
		t["error"] = -1.0
	_commit()


func _invalidate_bundle(_t: Dictionary) -> void:
	# Markers changed after a solve: the bundle stays (Blender keeps it until
	# the next solve) but the reported error no longer describes the data.
	pass


## Raw solver camera (R world->camera, t) for a frame, or {}.
func _raw_camera(frame: int) -> Dictionary:
	if not has_solve():
		return {}
	var flat: PackedFloat64Array = reconstruction["cameras"]
	var lo := 0
	var hi := flat.size() / 13 - 1
	while lo <= hi:
		var mid := (lo + hi) >> 1
		var f := int(flat[mid * 13])
		if f == frame:
			return {"r": flat.slice(mid * 13 + 1, mid * 13 + 10), "t": flat.slice(mid * 13 + 10, mid * 13 + 13)}
		if f < frame:
			lo = mid + 1
		else:
			hi = mid - 1
	return {}


func solved_frames() -> PackedInt32Array:
	var out := PackedInt32Array()
	if not has_solve():
		return out
	var flat: PackedFloat64Array = reconstruction["cameras"]
	for i in range(flat.size() / 13):
		out.append(int(flat[i * 13]))
	return out


## Solver coordinates (x right, y down, z forward from keyframe A) to the
## Godot convention (y up, -z forward): flip y and z.
const CV_TO_GD := Basis(Vector3(1, 0, 0), Vector3(0, -1, 0), Vector3(0, 0, -1))


## Camera transform in the scene for a solved frame (orientation applied),
## or null.
func camera_transform(frame: int) -> Variant:
	var raw := _raw_camera(frame)
	if raw.is_empty():
		return null
	var r: PackedFloat64Array = raw["r"]
	var t: PackedFloat64Array = raw["t"]
	var rcw := M.m3_t(r)
	var center := M.v3_scale(M.m3_vec(rcw, t), -1.0)
	# Camera axes: Godot camera looks down -Z with +Y up.
	var basis := CV_TO_GD * M.basis_from_m3(rcw) * CV_TO_GD
	var local := Transform3D(basis.orthonormalized(), CV_TO_GD * M.to_vector3(center))
	var out := orientation * local
	# Keep the camera unscaled: orientation scale only moves positions.
	out.basis = out.basis.orthonormalized()
	return out


func bundle_position(track_id: String) -> Variant:
	var t := track(track_id)
	if t.is_empty() or not t.has("bundle"):
		return null
	var b: PackedFloat64Array = t["bundle"]
	return orientation * (CV_TO_GD * Vector3(b[0], b[1], b[2]))


## Pixel position of a track's bundle reprojected into a frame (for the
## clip view), normalised, or null.
func reprojected(track_id: String, frame: int) -> Variant:
	var t := track(track_id)
	var raw := _raw_camera(frame)
	if t.is_empty() or raw.is_empty() or not t.has("bundle"):
		return null
	var b: PackedFloat64Array = t["bundle"]
	var r: PackedFloat64Array = raw["r"]
	var tt: PackedFloat64Array = raw["t"]
	var c := M.v3_add(M.m3_vec(r, b), tt)
	if c[2] <= 1e-9:
		return null
	var info := clip_info()
	var w := float(info.get("width", 1))
	var h := float(info.get("height", 1))
	var k := intrinsics_px(int(w), int(h))
	var kp := PackedFloat64Array([k["focal"], k["cx"], k["cy"], k["k1"], k["k2"], k["k3"]])
	var p := CameraSolverScript.distort_with(kp, float(k["aspect"]), c[0] / c[2], c[1] / c[2])
	return Vector2(p.x / w, p.y / h)


func frame_error(frame: int) -> float:
	var fe: Array = reconstruction.get("frame_errors", [])
	for i in range(0, fe.size() - 1, 2):
		if int(fe[i]) == frame:
			return float(fe[i + 1])
	return -1.0


# -------------------------------------------------------------------------
# Orientation (Blender: Set Floor, Set Wall, Set Origin, Set X/Y Axis,
# Set Scale). Blender is Z-up; here Y is up, so Blender's floor (XY plane)
# is the XZ plane and Blender's +Y (forward) axis is -Z.
# -------------------------------------------------------------------------

func _selected_bundles(ids: Array) -> Array:
	var out: Array = []
	for id in ids:
		var p: Variant = bundle_position(str(id))
		if p != null:
			out.append(p)
	return out


func _camera_mean() -> Vector3:
	var sum := Vector3.ZERO
	var n := 0
	for f in solved_frames():
		var t: Variant = camera_transform(f)
		if t != null:
			sum += (t as Transform3D).origin
			n += 1
	return sum / float(n) if n > 0 else Vector3.ZERO


func _apply_orientation(change: Transform3D, label: String) -> void:
	_edit(label)
	orientation = change * orientation
	_commit()


## Plane through the bundles of `ids` (>= 3) becomes the floor (y = 0),
## with the first bundle at the origin and the second on +X.
func set_floor(ids: Array) -> bool:
	return _set_plane(ids, false)


## Plane through the bundles becomes the wall (z = 0), facing the camera.
func set_wall(ids: Array) -> bool:
	return _set_plane(ids, true)


func _set_plane(ids: Array, wall: bool) -> bool:
	last_error = ""
	var points := _selected_bundles(ids)
	if points.size() < 3:
		last_error = "Select at least 3 solved tracks on the plane."
		return false
	var centroid := Vector3.ZERO
	for p in points:
		centroid += p
	centroid /= float(points.size())
	var cov := PackedFloat64Array()
	cov.resize(9)
	for p in points:
		var d: Vector3 = p - centroid
		var a := [d.x, d.y, d.z]
		for r in range(3):
			for c in range(3):
				cov[r * 3 + c] += a[r] * a[c]
	var svd := M.svd(cov, 3, 3)
	var u: PackedFloat64Array = svd["u"]
	var normal := Vector3(u[2], u[5], u[8]).normalized()
	if normal.length() < 0.5:
		last_error = "The selected tracks do not define a plane."
		return false
	if normal.dot(_camera_mean() - centroid) < 0.0:
		normal = -normal
	var origin: Vector3 = points[0]
	origin -= normal * normal.dot(origin - centroid)
	var second: Vector3 = points[1]
	var axis := second - origin
	axis -= normal * normal.dot(axis)
	if axis.length() < 1e-9:
		axis = normal.cross(Vector3.UP if absf(normal.dot(Vector3.UP)) < 0.9 else Vector3.RIGHT)
	axis = axis.normalized()
	var basis: Basis
	if wall:
		# Wall normal -> +Z, first-to-second -> +X, Y = Z x X.
		var z := normal
		var x := axis
		var y := z.cross(x).normalized()
		basis = Basis(x, y, z)
	else:
		var y2 := normal
		var x2 := axis
		var z2 := x2.cross(y2).normalized()
		basis = Basis(x2, y2, z2)
	# New coordinates: p' = B^T (p - origin).
	var inv := basis.transposed()
	_apply_orientation(Transform3D(inv, -(inv * origin)), "Set wall" if wall else "Set floor")
	return true


func set_origin(ids: Array) -> bool:
	last_error = ""
	var points := _selected_bundles(ids)
	if points.is_empty():
		last_error = "Select a solved track."
		return false
	var c := Vector3.ZERO
	for p in points:
		c += p
	c /= float(points.size())
	_apply_orientation(Transform3D(Basis.IDENTITY, -c), "Set origin")
	return true


## Rotates the scene about the up axis (keeping the floor) so the bundle of
## `id` lies on +X (axis "x") or on Blender's +Y, which is -Z here (axis "y").
func set_axis(id: String, axis: String) -> bool:
	last_error = ""
	var p: Variant = bundle_position(id)
	if p == null:
		last_error = "Select a solved track."
		return false
	var v := Vector3((p as Vector3).x, 0.0, (p as Vector3).z)
	if v.length() < 1e-9:
		last_error = "The track is on the vertical axis through the origin."
		return false
	v = v.normalized()
	var y := Vector3.UP
	var basis: Basis
	if axis == "y":
		var z := -v
		var x := y.cross(z).normalized()
		basis = Basis(x, y, z)
	else:
		var x2 := v
		var z2 := x2.cross(y).normalized()
		basis = Basis(x2, y, z2)
	_apply_orientation(Transform3D(basis.transposed(), Vector3.ZERO), "Set %s axis" % axis.to_upper())
	return true


## Scales the scene about the origin so the two bundles are `distance` apart.
func set_scale(ids: Array, distance: float) -> bool:
	last_error = ""
	var points := _selected_bundles(ids)
	if points.size() != 2:
		last_error = "Select exactly 2 solved tracks."
		return false
	var d := (points[0] as Vector3).distance_to(points[1])
	if d < 1e-9 or distance <= 0.0:
		last_error = "The tracks are at the same place."
		return false
	var s := distance / d
	_apply_orientation(Transform3D(Basis.IDENTITY.scaled(Vector3(s, s, s)), Vector3.ZERO), "Set scale")
	return true


func reset_orientation() -> void:
	_edit("Reset orientation")
	orientation = Transform3D.IDENTITY
	_commit()


# -------------------------------------------------------------------------
# Set Up Tracking Scene
# -------------------------------------------------------------------------

## Vertical field of view (degrees) of the solved camera.
func vertical_fov() -> float:
	var info := clip_info()
	var h := float(info.get("height", 1))
	var f := focal_px(int(info.get("width", 1))) * float(camera.get("aspect", 1.0))
	return rad_to_deg(2.0 * atan(h * 0.5 / maxf(f, 1e-6)))


## Creates (or refreshes) the tracked camera with one key per solved frame,
## the bundles as empties under a "Tracking" group, matches the scene fps
## and length to the clip and shows the clip as the viewport reference.
func setup_scene() -> Dictionary:
	last_error = ""
	if not has_solve():
		last_error = "Solve the camera first."
		return {"ok": false}
	var info := clip_info()
	if not bool(info["ok"]):
		last_error = str(info["error"])
		return {"ok": false}
	var fps := float(info["fps"])
	var keys: Array = []
	for f in solved_frames():
		var t: Variant = camera_transform(f)
		if t == null:
			continue
		var tr: Transform3D = t
		keys.append([float(f) / fps, tr.origin, tr.basis.get_rotation_quaternion()])
	var bundles: Array = []
	if bool(settings["scene"].get("bundles", true)):
		for t in tracks:
			if bundles.size() >= MAX_SCENE_BUNDLES:
				break
			var p: Variant = bundle_position(str(t["id"]))
			if p != null:
				bundles.append([str(t["name"]), p])
	var spec := {
		"camera_id": scene_camera_id,
		"group_id": scene_group_id,
		"fov": vertical_fov(),
		"keys": keys,
		"bundles": bundles,
		"fps": fps,
		"duration": float(info["frames"]) / fps,
		"clip_id": clip_id,
	}
	if _document == null or not _document.has_method("build_tracking_scene"):
		last_error = "No document."
		return {"ok": false}
	var made: Dictionary = _document.build_tracking_scene(spec)
	scene_camera_id = str(made.get("camera_id", ""))
	scene_group_id = str(made.get("group_id", ""))
	return made


# -------------------------------------------------------------------------
# History plumbing
# -------------------------------------------------------------------------

func _edit(label: String) -> void:
	if _document != null and _document.has_method("begin_edit"):
		_document.begin_edit(label)


func _commit() -> void:
	if _document != null and _document.has_method("end_edit"):
		_document.end_edit()
	_notify()


func _cancel() -> void:
	if _document != null and _document.has_method("end_edit"):
		_document.end_edit()


func _notify() -> void:
	if _document != null and is_instance_valid(_document) and _document.has_signal("tracking_changed"):
		_document.emit_signal("tracking_changed")
