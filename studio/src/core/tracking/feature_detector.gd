extends RefCounted
## Corner detection for "Detect Features" (Harris, like Blender's default).
##
## The Harris response R = det(M) - k trace(M)^2 of the gradient structure
## tensor M (Sobel gradients, box-filtered over a 5x5 window) is computed
## on the pyramid level whose width is closest to 640 px, then kept above
## `threshold` x 10 % of the strongest response, non-maximum suppressed,
## kept `margin` px from the frame edges and at least `min_distance` px
## apart (strongest first). Positions are refined to sub-pixel accuracy by a
## quadratic fit of the response around the peak.

const HARRIS_K := 0.04
const TARGET_WIDTH := 640.0


static func detect(frame, options: Dictionary = {}) -> Array:
	var out: Array = []
	if frame == null or not frame.is_valid():
		return out
	var margin := float(options.get("margin", 16))
	var threshold := clampf(float(options.get("threshold", 0.5)), 0.0001, 1.0)
	var min_distance := maxf(1.0, float(options.get("min_distance", 120)))
	var max_count := int(options.get("max_count", 64))
	var region: Rect2 = options.get("region", Rect2())
	var level := 0
	while level + 1 < frame.level_count() and float(frame.levels[level]["w"]) > TARGET_WIDTH * 1.4:
		level += 1
	var lvl: Dictionary = frame.levels[level]
	var w: int = lvl["w"]
	var h: int = lvl["h"]
	var d: PackedByteArray = lvl["d"]
	var scale := float(1 << level)
	# Sobel gradients and their products.
	var n := w * h
	var ixx := PackedFloat32Array()
	ixx.resize(n)
	var iyy := PackedFloat32Array()
	iyy.resize(n)
	var ixy := PackedFloat32Array()
	ixy.resize(n)
	for y in range(1, h - 1):
		var row := y * w
		for x in range(1, w - 1):
			var i := row + x
			var tl := float(d[i - w - 1])
			var tr := float(d[i - w + 1])
			var bl := float(d[i + w - 1])
			var br := float(d[i + w + 1])
			var gx := (tr + 2.0 * float(d[i + 1]) + br) - (tl + 2.0 * float(d[i - 1]) + bl)
			var gy := (bl + 2.0 * float(d[i + w]) + br) - (tl + 2.0 * float(d[i - w]) + tr)
			ixx[i] = gx * gx
			iyy[i] = gy * gy
			ixy[i] = gx * gy
	var sxx := _box5(ixx, w, h)
	var syy := _box5(iyy, w, h)
	var sxy := _box5(ixy, w, h)
	var response := PackedFloat32Array()
	response.resize(n)
	var best := 0.0
	for i in range(n):
		var a := sxx[i]
		var b := syy[i]
		var c := sxy[i]
		var trace := a + b
		var r := a * b - c * c - HARRIS_K * trace * trace
		response[i] = r
		if r > best:
			best = r
	if best <= 0.0:
		return out
	var cut := best * threshold * 0.1
	var edge := int(ceil(margin / scale)) + 3
	var candidates: Array = []
	for y in range(maxi(edge, 2), h - maxi(edge, 2)):
		for x in range(maxi(edge, 2), w - maxi(edge, 2)):
			var i := y * w + x
			var r := response[i]
			if r < cut:
				continue
			# 3x3 non-maximum suppression.
			if r < response[i - 1] or r < response[i + 1] or r < response[i - w] or r < response[i + w] \
					or r < response[i - w - 1] or r < response[i - w + 1] or r < response[i + w - 1] or r < response[i + w + 1]:
				continue
			# Sub-pixel peak from a separable quadratic fit.
			var dx := _peak(response[i - 1], r, response[i + 1])
			var dy := _peak(response[i - w], r, response[i + w])
			var pos := Vector2((x + 0.5 + dx) * scale, (y + 0.5 + dy) * scale)
			if region.size.x > 0.0 and not region.has_point(pos):
				continue
			candidates.append([r, pos])
	candidates.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	var min_d2 := min_distance * min_distance
	for cand in candidates:
		var pos: Vector2 = cand[1]
		var ok := true
		for kept in out:
			if (kept["position"] as Vector2).distance_squared_to(pos) < min_d2:
				ok = false
				break
		if ok:
			out.append({"position": pos, "score": float(cand[0]) / best})
			if max_count > 0 and out.size() >= max_count:
				break
	return out


static func _peak(left: float, mid: float, right: float) -> float:
	var den := left - 2.0 * mid + right
	if absf(den) < 1e-12:
		return 0.0
	return clampf(0.5 * (left - right) / den, -0.5, 0.5)


## 5x5 box sum, separable, edges clamped by skipping.
static func _box5(src: PackedFloat32Array, w: int, h: int) -> PackedFloat32Array:
	var tmp := PackedFloat32Array()
	tmp.resize(w * h)
	for y in range(h):
		var row := y * w
		var acc := 0.0
		for x in range(mini(5, w)):
			acc += src[row + x]
		for x in range(2, w - 2):
			tmp[row + x] = acc
			if x + 3 < w:
				acc += src[row + x + 3] - src[row + x - 2]
	var out := PackedFloat32Array()
	out.resize(w * h)
	for x in range(w):
		var acc2 := 0.0
		for y in range(mini(5, h)):
			acc2 += tmp[y * w + x]
		for y in range(2, h - 2):
			out[y * w + x] = acc2
			if y + 3 < h:
				acc2 += tmp[(y + 3) * w + x] - tmp[(y - 2) * w + x]
	return out
