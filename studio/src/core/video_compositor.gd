extends RefCounted
## Multi-layer Video & Image Compositor for Kinema Studio.
##
## Composites ordered layers ("solid", "video", "image", "scene_3d") with
## opacity, blend modes (normal/add/multiply/screen/overlay), 2D offset/scale,
## Chroma Key (green/blue-screen matte), and brightness/contrast/saturation.
## Used by SequenceRenderer and still capture when compositor layers are active.

const LAYER_TYPES := ["scene_3d", "video", "image", "solid"]
const BLEND_MODES := ["normal", "add", "multiply", "screen", "overlay"]

var _layers: Array[Dictionary] = []
var _next_id := 1
var _image_cache: Dictionary = {}


func reset() -> void:
	_layers.clear()
	_next_id = 1
	_image_cache.clear()


func layers() -> Array:
	return _layers.duplicate(true)


func is_active() -> bool:
	if _layers.is_empty():
		return false
	for l in _layers:
		if bool(l.get("visible", true)) and str(l.get("type", "")) != "scene_3d":
			return true
	# Also active if scene_3d has non-default opacity/grade/chroma
	for l in _layers:
		if str(l.get("type", "")) == "scene_3d" and (
			absf(float(l.get("opacity", 1.0)) - 1.0) > 0.001
			or bool(l.get("chroma_enabled", false))
			or absf(float(l.get("brightness", 0.0))) > 0.001
			or absf(float(l.get("contrast", 1.0)) - 1.0) > 0.001
			or absf(float(l.get("saturation", 1.0)) - 1.0) > 0.001
		):
			return true
	return false


func add_layer(layer_type: String, name := "", source := "") -> String:
	var lt := layer_type if layer_type in LAYER_TYPES else "solid"
	var id := "comp_%d" % _next_id
	_next_id += 1
	var label := name if name != "" else lt.replace("_", " ").capitalize()
	_layers.append(_normalize_layer({
		"id": id,
		"name": label,
		"type": lt,
		"source": source,
		"visible": true,
		"opacity": 1.0,
		"blend_mode": "normal",
		"color": "#10141AFF" if lt == "solid" else "#FFFFFFFF",
		"start_time": 0.0,
		"speed": 1.0,
		"loop": true,
		"offset": [0.0, 0.0],
		"scale": [1.0, 1.0],
		"chroma_enabled": false,
		"chroma_color": "#00FF00",
		"chroma_similarity": 0.25,
		"chroma_smoothness": 0.10,
		"brightness": 0.0,
		"contrast": 1.0,
		"saturation": 1.0,
	}))
	return id


func get_layer(id: String) -> Dictionary:
	for l in _layers:
		if str(l.get("id", "")) == id:
			return (l as Dictionary).duplicate(true)
	return {}


func update_layer(id: String, patch: Dictionary) -> bool:
	for i in range(_layers.size()):
		if str(_layers[i].get("id", "")) != id:
			continue
		var merged: Dictionary = (_layers[i] as Dictionary).duplicate(true)
		for k in patch.keys():
			merged[k] = patch[k]
		_layers[i] = _normalize_layer(merged)
		return true
	return false


func move_layer(id: String, delta: int) -> bool:
	for i in range(_layers.size()):
		if str(_layers[i].get("id", "")) != id:
			continue
		var target := clampi(i + delta, 0, _layers.size() - 1)
		if target == i:
			return false
		var item := _layers[i]
		_layers.remove_at(i)
		_layers.insert(target, item)
		return true
	return false


func delete_layer(id: String) -> bool:
	for i in range(_layers.size() - 1, -1, -1):
		if str(_layers[i].get("id", "")) == id:
			_layers.remove_at(i)
			return true
	return false


func ensure_default_stack() -> void:
	if _layers.is_empty():
		add_layer("scene_3d", "3D Scene")


func composite_frame(scene_image: Image, time: float, media_system, width: int, height: int, project_dir: String = "") -> Image:
	var w := maxi(2, width)
	var h := maxi(2, height)
	var canvas := Image.create(w, h, false, Image.FORMAT_RGBA8)
	canvas.fill(Color(0.0, 0.0, 0.0, 0.0))
	if _layers.is_empty():
		if scene_image != null and not scene_image.is_empty():
			var copy := scene_image.duplicate() as Image
			copy.convert(Image.FORMAT_RGBA8)
			if copy.get_width() != w or copy.get_height() != h:
				copy.resize(w, h, Image.INTERPOLATE_BILINEAR)
			return copy
		return canvas

	for raw in _layers:
		var layer := raw as Dictionary
		if not bool(layer.get("visible", true)):
			continue
		var opacity := clampf(float(layer.get("opacity", 1.0)), 0.0, 1.0)
		if opacity <= 0.0001:
			continue
		var src_img := _resolve_layer_image(layer, scene_image, time, media_system, w, h, project_dir)
		if src_img == null or src_img.is_empty():
			continue
		_blend_layer_into(canvas, src_img, layer)
	return canvas


func _resolve_layer_image(layer: Dictionary, scene_image: Image, time: float,
		media_system, w: int, h: int, project_dir: String) -> Image:
	var lt := str(layer.get("type", "solid"))
	var img: Image = null
	match lt:
		"solid":
			img = Image.create(w, h, false, Image.FORMAT_RGBA8)
			img.fill(Color.from_string(str(layer.get("color", "#10141AFF")), Color.BLACK))
			return img
		"scene_3d":
			if scene_image == null or scene_image.is_empty():
				return null
			img = scene_image.duplicate() as Image
		"video":
			if media_system == null:
				return null
			var vid_id := str(layer.get("source", ""))
			var local_t := maxf(0.0, (time - float(layer.get("start_time", 0.0))) * float(layer.get("speed", 1.0)))
			var frame_tex: Texture2D = null
			if vid_id != "" and media_system.has_method("video_frame_texture"):
				frame_tex = media_system.video_frame_texture(vid_id, local_t)
			elif media_system.has_method("video_references"):
				var refs: Array = media_system.video_references()
				if not refs.is_empty():
					frame_tex = media_system.video_frame_texture(str((refs[0] as Dictionary).get("id", "")), local_t)
			if frame_tex == null:
				return null
			var raw_img := frame_tex.get_image()
			if raw_img == null or raw_img.is_empty():
				return null
			img = raw_img.duplicate() as Image
		"image":
			var src := str(layer.get("source", ""))
			if src == "":
				return null
			var resolved := src if src.is_absolute_path() or src.begins_with("user://") or src.begins_with("res://") \
				else (project_dir.path_join(src) if project_dir != "" else src)
			if _image_cache.has(resolved):
				var cached := _image_cache[resolved] as Image
				if cached != null and not cached.is_empty():
					img = cached.duplicate() as Image
			if img == null and FileAccess.file_exists(resolved):
				var loaded := Image.load_from_file(resolved)
				if loaded != null and not loaded.is_empty():
					_image_cache[resolved] = loaded
					img = loaded.duplicate() as Image
			if img == null:
				return null

	if img == null or img.is_empty():
		return null
	img.convert(Image.FORMAT_RGBA8)
	if img.get_width() != w or img.get_height() != h:
		img.resize(w, h, Image.INTERPOLATE_BILINEAR)
	return img


func _blend_layer_into(dst: Image, src: Image, layer: Dictionary) -> void:
	var w := dst.get_width()
	var h := dst.get_height()
	var opacity := clampf(float(layer.get("opacity", 1.0)), 0.0, 1.0)
	var blend := str(layer.get("blend_mode", "normal"))
	var off: Array = layer.get("offset", [0.0, 0.0])
	var ox := float(off[0]) * float(w)
	var oy := float(off[1]) * float(h)
	var sc: Array = layer.get("scale", [1.0, 1.0])
	var sx := maxf(0.05, float(sc[0]))
	var sy := maxf(0.05, float(sc[1]))
	var has_xf := absf(ox) > 0.5 or absf(oy) > 0.5 or absf(sx - 1.0) > 0.001 or absf(sy - 1.0) > 0.001

	var chroma_on := bool(layer.get("chroma_enabled", false))
	var chroma_col := Color.from_string(str(layer.get("chroma_color", "#00FF00")), Color.GREEN)
	var sim_thresh := clampf(float(layer.get("chroma_similarity", 0.25)), 0.01, 1.0)
	var smooth_thresh := clampf(float(layer.get("chroma_smoothness", 0.10)), 0.001, 1.0)

	var bright := float(layer.get("brightness", 0.0))
	var cont := float(layer.get("contrast", 1.0))
	var sat := float(layer.get("saturation", 1.0))
	var has_grade := absf(bright) > 0.001 or absf(cont - 1.0) > 0.001 or absf(sat - 1.0) > 0.001

	# The common full-frame opaque layer (scene_3d, solid, untransformed video)
	# needs no key, grade or placement maths. Let the engine's native blit do
	# the whole frame instead of walking every pixel in GDScript; this is the
	# difference between a usable and an unusable HD sequence export.
	if blend == "normal" and not has_xf and not chroma_on and not has_grade \
			and opacity >= 0.999:
		dst.blend_rect(src, Rect2i(0, 0, w, h), Vector2i.ZERO)
		return

	var half_w := float(w) * 0.5
	var half_h := float(h) * 0.5
	for y in range(h):
		for x in range(w):
			var sample_x := x
			var sample_y := y
			if has_xf:
				sample_x = int(round(((float(x) - ox - half_w) / sx) + half_w))
				sample_y = int(round(((float(y) - oy - half_h) / sy) + half_h))
				if sample_x < 0 or sample_x >= w or sample_y < 0 or sample_y >= h:
					continue
			var s := src.get_pixel(sample_x, sample_y)
			if chroma_on:
				var dr := s.r - chroma_col.r
				var dg := s.g - chroma_col.g
				var db := s.b - chroma_col.b
				var dist := sqrt(dr * dr + dg * dg + db * db)
				if dist < sim_thresh:
					s.a = 0.0
				elif dist < sim_thresh + smooth_thresh:
					s.a *= clampf((dist - sim_thresh) / smooth_thresh, 0.0, 1.0)
			if s.a <= 0.0001:
				continue
			if has_grade:
				s.r = clampf((s.r - 0.5) * cont + 0.5 + bright, 0.0, 1.0)
				s.g = clampf((s.g - 0.5) * cont + 0.5 + bright, 0.0, 1.0)
				s.b = clampf((s.b - 0.5) * cont + 0.5 + bright, 0.0, 1.0)
				if absf(sat - 1.0) > 0.001:
					var luma := s.r * 0.2126 + s.g * 0.7152 + s.b * 0.0722
					s.r = clampf(lerpf(luma, s.r, sat), 0.0, 1.0)
					s.g = clampf(lerpf(luma, s.g, sat), 0.0, 1.0)
					s.b = clampf(lerpf(luma, s.b, sat), 0.0, 1.0)

			var eff_a := s.a * opacity
			var d := dst.get_pixel(x, y)
			var blended := _blend_rgb(d, s, blend)
			var out_r := lerpf(d.r, blended.r, eff_a)
			var out_g := lerpf(d.g, blended.g, eff_a)
			var out_b := lerpf(d.b, blended.b, eff_a)
			var out_a := eff_a + d.a * (1.0 - eff_a)
			dst.set_pixel(x, y, Color(out_r, out_g, out_b, clampf(out_a, 0.0, 1.0)))


static func _blend_rgb(d: Color, s: Color, mode: String) -> Color:
	match mode:
		"add":
			return Color(minf(1.0, d.r + s.r), minf(1.0, d.g + s.g), minf(1.0, d.b + s.b), 1.0)
		"multiply":
			return Color(d.r * s.r, d.g * s.g, d.b * s.b, 1.0)
		"screen":
			return Color(1.0 - (1.0 - d.r) * (1.0 - s.r), 1.0 - (1.0 - d.g) * (1.0 - s.g), 1.0 - (1.0 - d.b) * (1.0 - s.b), 1.0)
		"overlay":
			return Color(_ov(d.r, s.r), _ov(d.g, s.g), _ov(d.b, s.b), 1.0)
		_:
			return s


static func _ov(a: float, b: float) -> float:
	return (2.0 * a * b) if a < 0.5 else (1.0 - 2.0 * (1.0 - a) * (1.0 - b))


static func _normalize_layer(raw: Dictionary) -> Dictionary:
	var lt := str(raw.get("type", "solid"))
	if lt not in LAYER_TYPES:
		lt = "solid"
	var bm := str(raw.get("blend_mode", "normal"))
	if bm not in BLEND_MODES:
		bm = "normal"
	var off: Variant = raw.get("offset", [0.0, 0.0])
	var sc: Variant = raw.get("scale", [1.0, 1.0])
	var off_arr := [float(off[0]), float(off[1])] if off is Array and (off as Array).size() >= 2 else [0.0, 0.0]
	var sc_arr := [clampf(float(sc[0]), 0.05, 8.0), clampf(float(sc[1]), 0.05, 8.0)] if sc is Array and (sc as Array).size() >= 2 else [1.0, 1.0]
	return {
		"id": str(raw.get("id", "")),
		"name": str(raw.get("name", lt.capitalize())),
		"type": lt,
		"source": str(raw.get("source", "")),
		"visible": bool(raw.get("visible", true)),
		"opacity": clampf(float(raw.get("opacity", 1.0)), 0.0, 1.0),
		"blend_mode": bm,
		"color": str(raw.get("color", "#10141AFF")),
		"start_time": maxf(0.0, float(raw.get("start_time", 0.0))),
		"speed": clampf(float(raw.get("speed", 1.0)), 0.05, 8.0),
		"loop": bool(raw.get("loop", true)),
		"offset": off_arr,
		"scale": sc_arr,
		"chroma_enabled": bool(raw.get("chroma_enabled", false)),
		"chroma_color": str(raw.get("chroma_color", "#00FF00")),
		"chroma_similarity": clampf(float(raw.get("chroma_similarity", 0.25)), 0.01, 1.0),
		"chroma_smoothness": clampf(float(raw.get("chroma_smoothness", 0.10)), 0.001, 1.0),
		"brightness": clampf(float(raw.get("brightness", 0.0)), -1.0, 1.0),
		"contrast": clampf(float(raw.get("contrast", 1.0)), 0.1, 3.0),
		"saturation": clampf(float(raw.get("saturation", 1.0)), 0.0, 3.0),
	}


func to_data() -> Dictionary:
	return {
		"layers": _layers.duplicate(true),
		"next_id": _next_id,
	}


func load_data(raw: Variant) -> void:
	reset()
	if not (raw is Dictionary):
		return
	var d := raw as Dictionary
	var next := int(d.get("next_id", 1))
	for item in d.get("layers", []):
		if item is Dictionary:
			var clean := _normalize_layer(item as Dictionary)
			if str(clean["id"]) == "":
				clean["id"] = "comp_%d" % next
				next += 1
			elif str(clean["id"]).begins_with("comp_"):
				var suf := str(clean["id"]).substr(5)
				if suf.is_valid_int():
					next = maxi(next, int(suf) + 1)
			_layers.append(clean)
	_next_id = maxi(_next_id, next)
