extends RefCounted
## Planar region tracker, following Blender's (libmv) marker tracker.
##
## A marker is a pattern quad (4 corners) inside a search area. Tracking one
## frame finds the warp of the reference pattern that best matches the
## current frame:
##
## 1. Prepass (optional, Blender's "Prepass"): brute-force translation search
##    by normalised cross-correlation over the search area on a coarse
##    pyramid level.
## 2. Coarse-to-fine Levenberg-Marquardt refinement of the motion model
##    (Loc, LocScale, LocRot, LocRotScale, Affine, Perspective), minimising
##    the sum of squared intensity differences over the pattern samples.
##    With "Normalize" a gain and bias are estimated with the warp, so the
##    match survives lighting changes.
## 3. Acceptance: the normalised correlation of the final match must reach
##    the minimum correlation, the pattern must stay inside the frame margin
##    and the marker inside its search area.
##
## Positions are in level-0 pixels with (0, 0) at the top-left corner of the
## first pixel. Corners are PackedFloat64Array [x0, y0, x1, y1, x2, y2, x3, y3]
## in the order top-left, top-right, bottom-right, bottom-left.

const TrackFrameScript = preload("res://src/core/tracking/track_frame.gd")

const MODELS := ["loc", "loc_scale", "loc_rot", "loc_rot_scale", "affine", "perspective"]
const MODEL_LABELS := {
	"loc": "Loc",
	"loc_scale": "LocScale",
	"loc_rot": "LocRot",
	"loc_rot_scale": "LocRotScale",
	"affine": "Affine",
	"perspective": "Perspective",
}
const MAX_SAMPLES := 31
const MIN_SAMPLES := 5
const BRUTE_MAX_RADIUS := 12
const LM_MAX_ITERATIONS := 20
const LM_STEP_TOLERANCE := 0.005
const FD_STEP := 1e-4
## Samples across the pattern needed to fit more than a translation.
const FULL_MODEL_MIN_SAMPLES := 12.0
## A quadrant counts for the occlusion check when its own variance is at
## least this share of the whole pattern's.
const QUADRANT_MIN_TEXTURE := 0.15
## Largest change of pattern area in one frame step.
const MAX_AREA_STEP := 1.6


## True when `after` is a convex quad of similar size and orientation to
## `before` (the pattern one frame earlier). Rejects collapsed, flipped or
## exploded patterns before they can be accepted.
static func shape_is_plausible(before: PackedFloat64Array, after: PackedFloat64Array) -> bool:
	var a0 := _signed_area(before)
	var a1 := _signed_area(after)
	if absf(a0) < 1e-9 or a1 * a0 <= 0.0:
		return false
	var ratio := absf(a1 / a0)
	if ratio > MAX_AREA_STEP or ratio < 1.0 / MAX_AREA_STEP:
		return false
	# Convex with the same winding: every corner turns the same way.
	var sign := signf(a0)
	for k in range(4):
		var i := k * 2
		var j := ((k + 1) % 4) * 2
		var l := ((k + 2) % 4) * 2
		var cross := (after[j] - after[i]) * (after[l + 1] - after[j + 1]) - (after[j + 1] - after[i + 1]) * (after[l] - after[j])
		if cross * sign <= 0.0:
			return false
	# No corner moved, relative to the centre, by more than half the size.
	var cb := Vector2((before[0] + before[2] + before[4] + before[6]) * 0.25, (before[1] + before[3] + before[5] + before[7]) * 0.25)
	var ca := Vector2((after[0] + after[2] + after[4] + after[6]) * 0.25, (after[1] + after[3] + after[5] + after[7]) * 0.25)
	var size := sqrt(absf(a0))
	for k in range(4):
		var ob := Vector2(before[k * 2], before[k * 2 + 1]) - cb
		var oa := Vector2(after[k * 2], after[k * 2 + 1]) - ca
		if ob.distance_to(oa) > 0.5 * size:
			return false
	return true


static func _signed_area(c: PackedFloat64Array) -> float:
	var s := 0.0
	for k in range(4):
		var j := (k + 1) % 4
		s += c[k * 2] * c[j * 2 + 1] - c[j * 2] * c[k * 2 + 1]
	return s * 0.5


static func param_count(model: String) -> int:
	match model:
		"loc": return 2
		"loc_scale": return 3
		"loc_rot": return 3
		"loc_rot_scale": return 4
		"affine": return 6
		"perspective": return 8
	return 2


static func center_of(corners: PackedFloat64Array) -> Vector2:
	# Blender's marker position is the pattern's bilinear centre: the image of
	# the unit square's centre, which is the intersection of the diagonals.
	var h := homography(corners)
	if h.is_empty():
		return Vector2((corners[0] + corners[2] + corners[4] + corners[6]) * 0.25,
			(corners[1] + corners[3] + corners[5] + corners[7]) * 0.25)
	var p := apply_h(h, 0.5, 0.5)
	return Vector2(p[0], p[1])


## Moves every corner by `delta`.
static func translate_corners(corners: PackedFloat64Array, delta: Vector2) -> PackedFloat64Array:
	var out := corners.duplicate()
	for k in range(4):
		out[k * 2] += delta.x
		out[k * 2 + 1] += delta.y
	return out


## Axis-aligned square pattern of `size` pixels around `center`.
static func square_corners(center: Vector2, size: float) -> PackedFloat64Array:
	var h := size * 0.5
	return PackedFloat64Array([
		center.x - h, center.y - h, center.x + h, center.y - h,
		center.x + h, center.y + h, center.x - h, center.y + h,
	])


## Projective map of the unit square onto the quad (Heckbert). Returns
## [a, b, c, d, e, f, g, h]: x = (a u + b v + c) / (g u + h v + 1), etc.
static func homography(corners: PackedFloat64Array) -> PackedFloat64Array:
	var x0 := corners[0]
	var y0 := corners[1]
	var x1 := corners[2]
	var y1 := corners[3]
	var x2 := corners[4]
	var y2 := corners[5]
	var x3 := corners[6]
	var y3 := corners[7]
	var dx1 := x1 - x2
	var dx2 := x3 - x2
	var dx3 := x0 - x1 + x2 - x3
	var dy1 := y1 - y2
	var dy2 := y3 - y2
	var dy3 := y0 - y1 + y2 - y3
	var den := dx1 * dy2 - dx2 * dy1
	if absf(den) < 1e-12:
		return PackedFloat64Array()
	var g := (dx3 * dy2 - dx2 * dy3) / den
	var hh := (dx1 * dy3 - dx3 * dy1) / den
	return PackedFloat64Array([
		x1 - x0 + g * x1, x3 - x0 + hh * x3, x0,
		y1 - y0 + g * y1, y3 - y0 + hh * y3, y0,
		g, hh,
	])


static func apply_h(h: PackedFloat64Array, u: float, v: float) -> PackedFloat64Array:
	var w := h[6] * u + h[7] * v + 1.0
	return PackedFloat64Array([(h[0] * u + h[1] * v + h[2]) / w, (h[3] * u + h[4] * v + h[5]) / w])


## Corners of the model with parameters `p` applied to `base`.
static func warp_corners(model: String, base: PackedFloat64Array, p: PackedFloat64Array) -> PackedFloat64Array:
	var out := base.duplicate()
	if model == "perspective":
		for k in range(8):
			out[k] += p[k]
		return out
	var cx := (base[0] + base[2] + base[4] + base[6]) * 0.25
	var cy := (base[1] + base[3] + base[5] + base[7]) * 0.25
	var a00 := 1.0
	var a01 := 0.0
	var a10 := 0.0
	var a11 := 1.0
	match model:
		"loc_scale":
			a00 = 1.0 + p[2]
			a11 = 1.0 + p[2]
		"loc_rot":
			a00 = cos(p[2])
			a01 = -sin(p[2])
			a10 = sin(p[2])
			a11 = cos(p[2])
		"loc_rot_scale":
			var s := 1.0 + p[3]
			a00 = s * cos(p[2])
			a01 = -s * sin(p[2])
			a10 = s * sin(p[2])
			a11 = s * cos(p[2])
		"affine":
			a00 = 1.0 + p[2]
			a01 = p[3]
			a10 = p[4]
			a11 = 1.0 + p[5]
	for k in range(4):
		var dx := base[k * 2] - cx
		var dy := base[k * 2 + 1] - cy
		out[k * 2] = cx + a00 * dx + a01 * dy + p[0]
		out[k * 2 + 1] = cy + a10 * dx + a11 * dy + p[1]
	return out


## Sample grid in the unit square, n x n points at cell centres.
static func _grid(n: int) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(n * n * 2)
	var k := 0
	for j in range(n):
		for i in range(n):
			out[k] = (i + 0.5) / n
			out[k + 1] = (j + 0.5) / n
			k += 2
	return out


## Positions of the grid under the quad, in pixel-centre units of `level`.
static func _positions(corners: PackedFloat64Array, grid: PackedFloat64Array, level: int,
		xs: PackedFloat64Array, ys: PackedFloat64Array) -> bool:
	var h := homography(corners)
	if h.is_empty():
		return false
	var s := 1.0 / float(1 << level)
	var n := xs.size()
	for k in range(n):
		var u := grid[k * 2]
		var v := grid[k * 2 + 1]
		var w := h[6] * u + h[7] * v + 1.0
		if absf(w) < 1e-9:
			return false
		xs[k] = (h[0] * u + h[1] * v + h[2]) / w * s - 0.5
		ys[k] = (h[3] * u + h[4] * v + h[5]) / w * s - 0.5
	return true


static func _max_side(corners: PackedFloat64Array) -> float:
	var best := 0.0
	for k in range(4):
		var j := (k + 1) % 4
		best = maxf(best, Vector2(corners[j * 2] - corners[k * 2], corners[j * 2 + 1] - corners[k * 2 + 1]).length())
	return best


## Normalised cross-correlation of two equally long sample vectors.
static func ncc(a: PackedFloat64Array, b: PackedFloat64Array) -> float:
	var n := a.size()
	if n == 0:
		return 0.0
	var ma := 0.0
	var mb := 0.0
	for k in range(n):
		ma += a[k]
		mb += b[k]
	ma /= n
	mb /= n
	var sab := 0.0
	var saa := 0.0
	var sbb := 0.0
	for k in range(n):
		var da := a[k] - ma
		var db := b[k] - mb
		sab += da * db
		saa += da * da
		sbb += db * db
	if saa < 1e-12 or sbb < 1e-12:
		return 0.0
	return sab / sqrt(saa * sbb)


## Default per-track settings, Blender's defaults.
static func default_settings() -> Dictionary:
	return {
		"pattern_size": 21,
		"search_size": 71,
		"motion_model": "loc",
		"match": "keyframe",
		"prepass": true,
		"normalize": false,
		"min_correlation": 0.75,
		"margin": 0,
		"frames_limit": 0,
		"weight": 1.0,
		# Beyond Blender: see TrackingSystem._track_one. Adaptive keyframing
		# trades drift for length, so it is opt-in.
		"adapt": false,
		"validate": true,
	}


static func normalize_settings(raw: Dictionary) -> Dictionary:
	var s := default_settings()
	for key in s.keys():
		if raw.has(key):
			s[key] = raw[key]
	s["pattern_size"] = clampi(int(s["pattern_size"]), 5, 1000)
	s["search_size"] = clampi(int(s["search_size"]), int(s["pattern_size"]) + 2, 2000)
	if not str(s["motion_model"]) in MODELS:
		s["motion_model"] = "loc"
	if not str(s["match"]) in ["keyframe", "previous"]:
		s["match"] = "keyframe"
	s["prepass"] = bool(s["prepass"])
	s["normalize"] = bool(s["normalize"])
	s["min_correlation"] = clampf(float(s["min_correlation"]), -1.0, 1.0)
	s["margin"] = clampi(int(s["margin"]), 0, 10000)
	s["frames_limit"] = clampi(int(s["frames_limit"]), 0, 100000)
	s["weight"] = clampf(float(s["weight"]), 0.0, 1.0)
	s["adapt"] = bool(s["adapt"])
	s["validate"] = bool(s["validate"])
	return s


## Tracks one marker into `cur`.
##
## ref / ref_corners: frame and pattern the match is measured against
##   (the keyframe or the previous frame, depending on the match setting).
## guess: initial pattern corners in `cur` (previous corners, or a
##   prediction).
## search_center / search_half: the search area, centred on the marker's
##   previous position, half size in pixels per axis.
##
## Returns {"ok", "corners", "correlation", "error"}.
static func track(ref, ref_corners: PackedFloat64Array, cur, guess: PackedFloat64Array,
		search_center: Vector2, search_half: Vector2, settings: Dictionary) -> Dictionary:
	var result := {"ok": false, "corners": guess, "correlation": 0.0, "error": ""}
	if ref == null or cur == null or not ref.is_valid() or not cur.is_valid():
		result["error"] = "No image."
		return result
	var model := str(settings.get("motion_model", "loc"))
	var normalize := bool(settings.get("normalize", false))
	var min_corr := float(settings.get("min_correlation", 0.75))
	var margin := float(settings.get("margin", 0))
	var side := _max_side(ref_corners)
	if side < 2.0:
		result["error"] = "The pattern is too small."
		return result
	# The finest level keeps at most MAX_SAMPLES samples across the pattern
	# without skipping pixels.
	var fine_level := 0
	while side / float(1 << fine_level) > MAX_SAMPLES * 1.5 and fine_level + 1 < mini(ref.level_count(), cur.level_count()):
		fine_level += 1
	# The coarse level brings the search radius within reach of the prepass
	# (or of the gradient descent's basin) while the pattern keeps >= 4 px.
	var pattern_half := side * 0.5
	var radius := maxf(search_half.x, search_half.y) - pattern_half
	radius = maxf(radius, 2.0)
	var coarse_level := fine_level
	while coarse_level + 1 < mini(ref.level_count(), cur.level_count()) \
			and radius / float(1 << coarse_level) > BRUTE_MAX_RADIUS \
			and side / float(1 << (coarse_level + 1)) >= 4.0:
		coarse_level += 1

	# Two hypotheses: the prediction itself and the prepass's best
	# translation. Both are refined and the better final correlation wins, so
	# a prepass fooled by repeated texture or a deformed pattern cannot make
	# the marker jump, and a fast move the prediction missed is still found.
	var starts: Array = [guess]
	if bool(settings.get("prepass", true)):
		var brute := _brute(ref, ref_corners, cur, guess, search_center, search_half, coarse_level)
		if center_of(brute).distance_to(center_of(guess)) > 0.75 * float(1 << coarse_level):
			starts.append(brute)
		else:
			starts[0] = brute
	var best := {}
	var last_error := "The pattern left the frame."
	for si in range(starts.size()):
		var start: PackedFloat64Array = starts[si]
		var refined := _refine_pyramid(ref, ref_corners, cur, start, guess, model, normalize, coarse_level, fine_level, side)
		var leaving := refined.is_empty()
		if not leaving and not shape_is_plausible(guess, refined):
			last_error = "The pattern deformed too much."
			continue
		var score := {} if leaving else _score(ref, ref_corners, cur, refined, fine_level, side)
		if leaving or int(score["outside"]) > 0:
			# The predicted pattern runs off the frame: the feature is
			# leaving the shot. Blender stops here; looking elsewhere would
			# only find a look-alike.
			result["error"] = "The pattern left the frame."
			if si == 0:
				return result
			last_error = "The pattern left the frame."
			continue
		if best.is_empty() or float(score["corr"]) > float(best["corr"]):
			best = {"corners": refined, "corr": float(score["corr"]), "quadrant_min": float(score["quadrant_min"])}
	if best.is_empty():
		result["error"] = last_error
		return result
	var corners: PackedFloat64Array = best["corners"]
	var corr: float = best["corr"]
	result["correlation"] = corr
	result["quadrant_min"] = float(best["quadrant_min"])
	result["corners"] = corners
	for k in range(4):
		var cx := corners[k * 2]
		var cy := corners[k * 2 + 1]
		if cx < margin or cy < margin or cx > cur.width - margin or cy > cur.height - margin:
			result["error"] = "The marker reached the frame margin."
			return result
	var center := center_of(corners)
	if absf(center.x - search_center.x) > search_half.x or absf(center.y - search_center.y) > search_half.y:
		result["error"] = "The marker left its search area."
		return result
	if corr < min_corr:
		result["error"] = "Correlation %.3f is below the minimum %.3f." % [corr, min_corr]
		return result
	result["ok"] = true
	return result


## Coarse-to-fine refinement from `start`. Coarse levels only move the
## pattern: a handful of samples cannot pin down scale, rotation or shear,
## and fitting them there is how a pattern collapses or flips. The full
## motion model is fitted where the pattern has enough samples (libmv also
## fits the full model at full resolution only, after a translation
## prepass). Returns the corners, or empty when the pattern left the frame.
static func _refine_pyramid(ref, ref_corners: PackedFloat64Array, cur, start: PackedFloat64Array, guess: PackedFloat64Array,
		model: String, normalize: bool, coarse_level: int, fine_level: int, side: float) -> PackedFloat64Array:
	var base := start
	var level := coarse_level
	while level >= fine_level:
		var level_side := side / float(1 << level)
		var level_model := model if (level == fine_level or level_side >= FULL_MODEL_MIN_SAMPLES) else "loc"
		var refined := _refine(ref, ref_corners, cur, base, level_model, normalize, level)
		if refined.is_empty():
			return PackedFloat64Array()
		if level_model != "loc" and not shape_is_plausible(guess, refined):
			# Keep the translation, drop the implausible deformation.
			refined = _refine(ref, ref_corners, cur, base, "loc", normalize, level)
			if refined.is_empty():
				return PackedFloat64Array()
		base = refined
		level -= 1
	return base


## Normalised correlation of a reference pattern with a quad in another
## frame, at the finest level that keeps the pattern within MAX_SAMPLES.
static func correlation(ref, ref_corners: PackedFloat64Array, cur, corners: PackedFloat64Array) -> float:
	return float(correlation_detail(ref, ref_corners, cur, corners)["corr"])


## correlation() with the quadrant minimum: {"corr", "quadrant_min"}.
static func correlation_detail(ref, ref_corners: PackedFloat64Array, cur, corners: PackedFloat64Array) -> Dictionary:
	if ref == null or cur == null:
		return {"corr": -1.0, "quadrant_min": -1.0}
	var side := _max_side(ref_corners)
	var fine_level := 0
	while side / float(1 << fine_level) > MAX_SAMPLES * 1.5 and fine_level + 1 < mini(ref.level_count(), cur.level_count()):
		fine_level += 1
	var sc := _score(ref, ref_corners, cur, corners, fine_level, side)
	if int(sc["outside"]) != 0:
		return {"corr": -1.0, "quadrant_min": -1.0}
	return sc


## Normalised correlation between the reference pattern and `corners` in
## `cur` at the finest level, and how many samples fell outside the frame.
static func _score(ref, ref_corners: PackedFloat64Array, cur, corners: PackedFloat64Array, fine_level: int, side: float) -> Dictionary:
	var n := clampi(int(round(side / float(1 << fine_level))), MIN_SAMPLES, MAX_SAMPLES)
	var grid := _grid(n)
	var count := n * n
	var xs := PackedFloat64Array()
	xs.resize(count)
	var ys := PackedFloat64Array()
	ys.resize(count)
	var tv := PackedFloat64Array()
	tv.resize(count)
	var cv := PackedFloat64Array()
	cv.resize(count)
	var none := PackedFloat64Array()
	_positions(ref_corners, grid, fine_level, xs, ys)
	TrackFrameScript.sample_many(ref.levels[fine_level], xs, ys, tv, none, none, false)
	if not _positions(corners, grid, fine_level, xs, ys):
		return {"corr": -1.0, "outside": count}
	var outside := TrackFrameScript.sample_many(cur.levels[fine_level], xs, ys, cv, none, none, false)
	return {"corr": ncc(tv, cv), "outside": outside, "quadrant_min": _quadrant_min(tv, cv, n)}


## Lowest correlation over the pattern's four quadrants. A change of view
## lowers all four alike; an occluder creeping in, or a pattern spanning two
## surfaces that move apart, ruins one side first. Quadrants with little
## texture of their own (a flat side of a corner feature) say nothing and are
## skipped; 1.0 when no quadrant has texture.
static func _quadrant_min(tv: PackedFloat64Array, cv: PackedFloat64Array, n: int) -> float:
	var half := n / 2
	var total := tv.size()
	var mean := 0.0
	for v in tv:
		mean += v
	mean /= maxf(1.0, total)
	var var_all := 0.0
	for v in tv:
		var_all += (v - mean) * (v - mean)
	var_all /= maxf(1.0, total)
	var worst := 1.0
	for q in range(4):
		var a := PackedFloat64Array()
		var b := PackedFloat64Array()
		for j in range(n):
			if (j >= half) != (q >= 2):
				continue
			for i in range(n):
				if (i >= half) != (q % 2 == 1):
					continue
				a.append(tv[j * n + i])
				b.append(cv[j * n + i])
		if a.size() < 4:
			continue
		var qm := 0.0
		for v in a:
			qm += v
		qm /= a.size()
		var qv := 0.0
		for v in a:
			qv += (v - qm) * (v - qm)
		qv /= a.size()
		if qv < QUADRANT_MIN_TEXTURE * var_all:
			continue
		worst = minf(worst, ncc(a, b))
	return worst


## Brute-force translation search by NCC at `level`. Returns the best
## corners (level-0 pixels).
static func _brute(ref, ref_corners: PackedFloat64Array, cur, guess: PackedFloat64Array,
		search_center: Vector2, search_half: Vector2, level: int) -> PackedFloat64Array:
	var scale := float(1 << level)
	var side := _max_side(ref_corners) / scale
	var n := clampi(int(round(side)), 4, MAX_SAMPLES)
	var grid := _grid(n)
	var count := n * n
	var xs := PackedFloat64Array()
	xs.resize(count)
	var ys := PackedFloat64Array()
	ys.resize(count)
	var tv := PackedFloat64Array()
	tv.resize(count)
	var none := PackedFloat64Array()
	_positions(ref_corners, grid, level, xs, ys)
	TrackFrameScript.sample_many(ref.levels[level], xs, ys, tv, none, none, false)
	# Zero-mean, unit-norm template.
	var mean := 0.0
	for k in range(count):
		mean += tv[k]
	mean /= count
	var norm := 0.0
	for k in range(count):
		tv[k] -= mean
		norm += tv[k] * tv[k]
	if norm < 1e-10:
		return guess
	norm = sqrt(norm)
	if not _positions(guess, grid, level, xs, ys):
		return guess
	var guess_center := center_of(guess)
	var pattern_half := _max_side(guess) * 0.5
	# Offsets that keep the marker centre inside the search area.
	var min_dx := int(floor((search_center.x - search_half.x - guess_center.x) / scale))
	var max_dx := int(ceil((search_center.x + search_half.x - guess_center.x) / scale))
	var min_dy := int(floor((search_center.y - search_half.y - guess_center.y) / scale))
	var max_dy := int(ceil((search_center.y + search_half.y - guess_center.y) / scale))
	var lim := BRUTE_MAX_RADIUS * 2
	min_dx = maxi(min_dx, -lim)
	max_dx = mini(max_dx, lim)
	min_dy = maxi(min_dy, -lim)
	max_dy = mini(max_dy, lim)
	var lvl: Dictionary = cur.levels[level]
	var w: int = lvl["w"]
	var h: int = lvl["h"]
	var d: PackedByteArray = lvl["d"]
	# Integer offsets keep the fractional part of each sample fixed, so the
	# bilinear weights are computed once.
	var best_score := -2.0
	var best_dx := 0
	var best_dy := 0
	var vals := PackedFloat64Array()
	vals.resize(count)
	for dy in range(min_dy, max_dy + 1):
		for dx in range(min_dx, max_dx + 1):
			var sum := 0.0
			var inside := true
			for k in range(count):
				var x := xs[k] + dx
				var y := ys[k] + dy
				if x < 0.0 or y < 0.0 or x > w - 1.001 or y > h - 1.001:
					inside = false
					break
				var x0 := int(x)
				var y0 := int(y)
				var fx := x - x0
				var fy := y - y0
				var i := y0 * w + x0
				var a := float(d[i])
				var b := float(d[i + 1])
				var c := float(d[i + w])
				var e := float(d[i + w + 1])
				var v := (a + (b - a) * fx) * (1.0 - fy) + (c + (e - c) * fx) * fy
				vals[k] = v
				sum += v
			if not inside:
				continue
			var m := sum / count
			var sab := 0.0
			var sbb := 0.0
			for k in range(count):
				var dv := vals[k] - m
				sab += tv[k] * dv
				sbb += dv * dv
			if sbb < 1e-10:
				continue
			var score := sab / (norm * sqrt(sbb))
			# Prefer the smaller motion on ties.
			if score > best_score + 1e-9 or (absf(score - best_score) <= 1e-9 and dx * dx + dy * dy < best_dx * best_dx + best_dy * best_dy):
				best_score = score
				best_dx = dx
				best_dy = dy
	if best_score <= -2.0:
		return guess
	return translate_corners(guess, Vector2(best_dx * scale, best_dy * scale))


## Levenberg-Marquardt refinement of the motion model at one level. Returns
## the refined corners or an empty array when the pattern left the frame.
static func _refine(ref, ref_corners: PackedFloat64Array, cur, base: PackedFloat64Array,
		model: String, normalize: bool, level: int) -> PackedFloat64Array:
	var scale := float(1 << level)
	var side := _max_side(ref_corners) / scale
	var n := clampi(int(round(side)), MIN_SAMPLES, MAX_SAMPLES)
	var grid := _grid(n)
	var count := n * n
	var none := PackedFloat64Array()
	var xs := PackedFloat64Array()
	xs.resize(count)
	var ys := PackedFloat64Array()
	ys.resize(count)
	var tv := PackedFloat64Array()
	tv.resize(count)
	if not _positions(ref_corners, grid, level, xs, ys):
		return PackedFloat64Array()
	TrackFrameScript.sample_many(ref.levels[level], xs, ys, tv, none, none, false)
	var lvl: Dictionary = cur.levels[level]
	var geo := param_count(model)
	var np := geo + (2 if normalize else 0)
	var p := PackedFloat64Array()
	p.resize(np)
	if normalize:
		p[geo] = 1.0 # gain
		p[geo + 1] = 0.0 # bias
	var vals := PackedFloat64Array()
	vals.resize(count)
	var gx := PackedFloat64Array()
	gx.resize(count)
	var gy := PackedFloat64Array()
	gy.resize(count)
	# Position derivatives per geometric parameter, flattened: [j * count + k].
	var dxs := PackedFloat64Array()
	dxs.resize(geo * count)
	var dys := PackedFloat64Array()
	dys.resize(geo * count)
	var px := PackedFloat64Array()
	px.resize(count)
	var py := PackedFloat64Array()
	py.resize(count)
	var lambda := 1e-3
	var cost := _cost(lvl, model, base, p, geo, normalize, grid, tv, xs, ys, vals)
	if cost < 0.0:
		return PackedFloat64Array()
	var jt := PackedFloat64Array()
	jt.resize(np)
	var hm := PackedFloat64Array()
	hm.resize(np * np)
	var g := PackedFloat64Array()
	g.resize(np)
	for iteration in range(LM_MAX_ITERATIONS):
		# Linearise at p.
		var corners := warp_corners(model, base, p)
		if not _positions(corners, grid, level, xs, ys):
			return PackedFloat64Array()
		TrackFrameScript.sample_many(lvl, xs, ys, vals, gx, gy, true)
		for j in range(geo):
			var pj := p.duplicate()
			pj[j] += FD_STEP
			_positions(warp_corners(model, base, pj), grid, level, px, py)
			var off := j * count
			for k in range(count):
				dxs[off + k] = (px[k] - xs[k]) / FD_STEP
				dys[off + k] = (py[k] - ys[k]) / FD_STEP
		hm.fill(0.0)
		g.fill(0.0)
		var gain := p[geo] if normalize else 1.0
		var bias := p[geo + 1] if normalize else 0.0
		for k in range(count):
			var r := vals[k] - (gain * tv[k] + bias)
			var gxk := gx[k]
			var gyk := gy[k]
			for j in range(geo):
				jt[j] = gxk * dxs[j * count + k] + gyk * dys[j * count + k]
			if normalize:
				jt[geo] = -tv[k]
				jt[geo + 1] = -1.0
			for a in range(np):
				var ja := jt[a]
				g[a] += ja * r
				var row := a * np
				for b in range(a + 1):
					hm[row + b] += ja * jt[b]
		for a in range(np):
			for b in range(a):
				hm[b * np + a] = hm[a * np + b]
		# Damped step; retry with more damping until the cost drops.
		var improved := false
		for attempt in range(8):
			var damped := hm.duplicate()
			for a in range(np):
				damped[a * np + a] += lambda * maxf(hm[a * np + a], 1e-9)
			var neg_g := PackedFloat64Array()
			neg_g.resize(np)
			for a in range(np):
				neg_g[a] = -g[a]
			var step := _solve_small(damped, neg_g, np)
			if step.is_empty():
				lambda *= 10.0
				continue
			var trial := p.duplicate()
			for a in range(np):
				trial[a] += step[a]
			var trial_cost := _cost(lvl, model, base, trial, geo, normalize, grid, tv, xs, ys, vals)
			if trial_cost >= 0.0 and trial_cost < cost:
				var moved := _corner_motion(warp_corners(model, base, p), warp_corners(model, base, trial)) / scale
				p = trial
				cost = trial_cost
				lambda = maxf(lambda * 0.1, 1e-9)
				improved = true
				if moved < LM_STEP_TOLERANCE:
					return warp_corners(model, base, p)
				break
			lambda *= 10.0
		if not improved:
			break
	return warp_corners(model, base, p)


static func _corner_motion(a: PackedFloat64Array, b: PackedFloat64Array) -> float:
	var best := 0.0
	for k in range(4):
		best = maxf(best, Vector2(a[k * 2] - b[k * 2], a[k * 2 + 1] - b[k * 2 + 1]).length())
	return best


static func _cost(lvl: Dictionary, model: String, base: PackedFloat64Array, p: PackedFloat64Array,
		geo: int, normalize: bool, grid: PackedFloat64Array, tv: PackedFloat64Array,
		xs: PackedFloat64Array, ys: PackedFloat64Array, vals: PackedFloat64Array) -> float:
	var corners := warp_corners(model, base, p)
	var none := PackedFloat64Array()
	if not _positions(corners, grid, _level_of(lvl), xs, ys):
		return -1.0
	var outside := TrackFrameScript.sample_many(lvl, xs, ys, vals, none, none, false)
	if outside > xs.size() / 2:
		return -1.0
	var gain := p[geo] if normalize else 1.0
	var bias := p[geo + 1] if normalize else 0.0
	var sum := 0.0
	for k in range(xs.size()):
		var r := vals[k] - (gain * tv[k] + bias)
		sum += r * r
	return sum


static func _level_of(lvl: Dictionary) -> int:
	return int(lvl.get("level", 0))


## Gaussian elimination with partial pivoting for the tiny LM systems.
static func _solve_small(a: PackedFloat64Array, b: PackedFloat64Array, n: int) -> PackedFloat64Array:
	var m := a.duplicate()
	var x := b.duplicate()
	for col in range(n):
		var pivot := col
		for r in range(col + 1, n):
			if absf(m[r * n + col]) > absf(m[pivot * n + col]):
				pivot = r
		if absf(m[pivot * n + col]) < 1e-18:
			return PackedFloat64Array()
		if pivot != col:
			for c in range(n):
				var tmp := m[col * n + c]
				m[col * n + c] = m[pivot * n + c]
				m[pivot * n + c] = tmp
			var tb := x[col]
			x[col] = x[pivot]
			x[pivot] = tb
		for r in range(col + 1, n):
			var f := m[r * n + col] / m[col * n + col]
			if f == 0.0:
				continue
			for c in range(col, n):
				m[r * n + c] -= f * m[col * n + c]
			x[r] -= f * x[col]
	for r in range(n - 1, -1, -1):
		var s := x[r]
		for c in range(r + 1, n):
			s -= m[r * n + c] * x[c]
		x[r] = s / m[r * n + r]
	return x
