extends Node
## Motion tracking (beta) suite.
##
## Math, the region tracker's motion models against known warps, feature
## detection, the camera solver against synthetic cameras (known focal,
## refined focal, distortion, tripod), the marker operations with undo, and
## an end-to-end run on a ray-traced image sequence: detect, track, solve,
## orientation and scene setup, compared with the ground truth.

const DocumentScript = preload("res://src/core/document.gd")
const M = preload("res://src/core/tracking/track_math.gd")
const TrackFrame = preload("res://src/core/tracking/track_frame.gd")
const RegionTracker = preload("res://src/core/tracking/region_tracker.gd")
const FeatureDetector = preload("res://src/core/tracking/feature_detector.gd")
const CameraSolver = preload("res://src/core/tracking/camera_solver.gd")
const TrackingSystem = preload("res://src/core/tracking/tracking_system.gd")

var _failures: Array[String] = []
var _checks := 0
var _root := ""


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if condition:
		print("TRACKING OK: " + message)
	else:
		_failures.append(message)
		printerr("TRACKING FAIL: " + message)


func _ready() -> void:
	_root = ProjectSettings.globalize_path("user://tracking_tests")
	_rmrf(_root)
	DirAccess.make_dir_recursive_absolute(_root)
	await get_tree().process_frame
	if OS.get_environment("TRK_ONLY") == "pipeline":
		await _test_pipeline()
		get_tree().quit(0)
		return
	_test_math()
	_test_tracker_models()
	_test_tracker_failures()
	_test_detector()
	_test_solver_known_focal()
	_test_solver_refine()
	_test_solver_tripod()
	_test_solver_robustness()
	await _test_marker_operations()
	await _test_adaptive_tracking()
	if OS.get_environment("TRK_ONLY") != "unit":
		await _test_pipeline()
	_rmrf(_root)
	print("TRACKING RESULT: %s (%d OK, %d FAIL)" % ["PASS" if _failures.is_empty() else "FAIL", _checks - _failures.size(), _failures.size()])
	get_tree().quit(0 if _failures.is_empty() else 1)


# -------------------------------------------------------------------------
# Math
# -------------------------------------------------------------------------

func _test_math() -> void:
	var a := PackedFloat64Array([4, 1, 2, 1, 3, 0, 2, 0, 5, 1, 2, 3])
	var d := M.svd(a, 4, 3)
	var u: PackedFloat64Array = d["u"]
	var s: PackedFloat64Array = d["s"]
	var v: PackedFloat64Array = d["v"]
	var worst := 0.0
	for r in range(4):
		for c in range(3):
			var sum := 0.0
			for k in range(3):
				sum += u[r * 3 + k] * s[k] * v[c * 3 + k]
			worst = maxf(worst, absf(sum - a[r * 3 + c]))
	_check(worst < 1e-10, "SVD reconstructs A = U S V^T (max error %s)" % str(worst))
	_check(s[0] >= s[1] and s[1] >= s[2], "singular values are sorted")
	var w := PackedFloat64Array([0.3, -0.7, 1.1])
	var r := M.rotation_exp(w)
	var back := M.rotation_log(r)
	_check(M.v3_len(M.v3_sub(w, back)) < 1e-12, "rotation exp/log round trip")
	_check(absf(M.m3_det(r) - 1.0) < 1e-12, "exp gives a proper rotation")
	var q := M.quat_from_matrix(r)
	var r2 := M.matrix_from_quat(q)
	var qd := 0.0
	for k in range(9):
		qd = maxf(qd, absf(r[k] - r2[k]))
	_check(qd < 1e-12, "matrix -> quaternion -> matrix round trip")
	var spd := PackedFloat64Array([4, 2, 0.6, 2, 5, 1, 0.6, 1, 3])
	var x := M.cholesky_solve(spd, PackedFloat64Array([1, 2, 3]), 3)
	var res := M.v3_sub(M.m3_vec(spd, x), PackedFloat64Array([1, 2, 3]))
	_check(M.v3_len(res) < 1e-12, "Cholesky solves an SPD system")


# -------------------------------------------------------------------------
# Region tracker
# -------------------------------------------------------------------------

## Smooth value-noise texture with sharp-ish features.
static func _noise(x: float, y: float, seed_value: int) -> float:
	var v := 0.0
	var amp := 1.0
	var cell := 9.0
	for octave in range(3):
		var gx := x / cell
		var gy := y / cell
		var ix := int(floor(gx))
		var iy := int(floor(gy))
		var fx := gx - ix
		var fy := gy - iy
		fx = fx * fx * (3.0 - 2.0 * fx)
		fy = fy * fy * (3.0 - 2.0 * fy)
		var a := _hash(ix, iy, seed_value + octave)
		var b := _hash(ix + 1, iy, seed_value + octave)
		var c := _hash(ix, iy + 1, seed_value + octave)
		var e := _hash(ix + 1, iy + 1, seed_value + octave)
		v += amp * lerpf(lerpf(a, b, fx), lerpf(c, e, fx), fy)
		amp *= 0.45
		cell *= 0.45
	return clampf(v / 1.6, 0.0, 1.0)


static func _hash(x: int, y: int, s: int) -> float:
	var h := (x * 374761393 + y * 668265263 + s * 1274126177) & 0x7FFFFFFF
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7FFFFFFF
	h = h ^ (h >> 16)
	return float(h & 0xFFFF) / 65535.0


## Image of the noise seen through `inv` (destination pixel -> source
## point), with gain and bias.
func _warped(w: int, h: int, inv: Callable, gain: float = 1.0, bias: float = 0.0) -> Image:
	var data := PackedByteArray()
	data.resize(w * h)
	for y in range(h):
		for x in range(w):
			var p: Vector2 = inv.call(Vector2(x + 0.5, y + 0.5))
			data[y * w + x] = clampi(int(round((_noise(p.x, p.y, 11) * gain + bias) * 255.0)), 0, 255)
	return Image.create_from_data(w, h, false, Image.FORMAT_L8, data)


func _test_tracker_models() -> void:
	var w := 200
	var h := 160
	var src := TrackFrame.from_image(_warped(w, h, func(p: Vector2) -> Vector2: return p))
	var center := Vector2(100, 80)
	var cases := [
		["loc", Transform2D(0.0, Vector2(6.3, -4.1))],
		["loc_scale", Transform2D(0.0, Vector2(1.07, 1.07), 0.0, Vector2(-3.0, 2.0))],
		["loc_rot", Transform2D(0.09, Vector2(2.4, 1.3))],
		["loc_rot_scale", Transform2D(-0.07, Vector2(0.95, 0.95), 0.0, Vector2(4.0, -2.5))],
		["affine", Transform2D(Vector2(1.05, 0.04), Vector2(-0.03, 0.96), Vector2(3.2, 2.1))],
	]
	for case in cases:
		var model: String = case[0]
		var m: Transform2D = case[1]
		# m acts around the pattern centre.
		var fwd := func(p: Vector2) -> Vector2: return m * (p - center) + center
		var inv_m := m.affine_inverse()
		var dst := TrackFrame.from_image(_warped(w, h, func(p: Vector2) -> Vector2: return inv_m * (p - center) + center))
		var corners := RegionTracker.square_corners(center, 25)
		var s := RegionTracker.default_settings()
		s["motion_model"] = model
		var r := RegionTracker.track(src, corners, dst, corners, center, Vector2(30, 30), s)
		var got: PackedFloat64Array = r["corners"]
		var worst := 0.0
		for k in range(4):
			var want: Vector2 = fwd.call(Vector2(corners[k * 2], corners[k * 2 + 1]))
			worst = maxf(worst, want.distance_to(Vector2(got[k * 2], got[k * 2 + 1])))
		var centre_err := RegionTracker.center_of(got).distance_to(fwd.call(center))
		_check(bool(r["ok"]), "%s: the match is accepted (correlation %.4f)" % [model, float(r["correlation"])])
		# Loc cannot follow rotation or scale at the corners; its centre must.
		if model == "loc":
			_check(centre_err < 0.08, "loc: centre within 0.08 px (%.4f)" % centre_err)
		else:
			_check(worst < 0.15, "%s: every pattern corner within 0.15 px (%.4f)" % [model, worst])
	# Perspective: a known homography.
	var hm := Projection(Vector4(1.02, 0.03, 0.0, 0.0006), Vector4(-0.02, 0.98, 0.0, 0.0004), Vector4(0, 0, 1, 0), Vector4(2.0, -1.5, 0.0, 1.0))
	var apply_h := func(p: Vector2) -> Vector2:
		var q := p - center
		var v := hm * Vector4(q.x, q.y, 0.0, 1.0)
		return Vector2(v.x, v.y) / v.w + center
	var hinv := hm.inverse()
	var dst_p := TrackFrame.from_image(_warped(w, h, func(p: Vector2) -> Vector2:
		var q := p - center
		var v := hinv * Vector4(q.x, q.y, 0.0, 1.0)
		return Vector2(v.x, v.y) / v.w + center))
	var corners_p := RegionTracker.square_corners(center, 31)
	var sp := RegionTracker.default_settings()
	sp["motion_model"] = "perspective"
	var rp := RegionTracker.track(src, corners_p, dst_p, corners_p, center, Vector2(30, 30), sp)
	var gp: PackedFloat64Array = rp["corners"]
	var worst_p := 0.0
	for k in range(4):
		var want_p: Vector2 = apply_h.call(Vector2(corners_p[k * 2], corners_p[k * 2 + 1]))
		worst_p = maxf(worst_p, want_p.distance_to(Vector2(gp[k * 2], gp[k * 2 + 1])))
	_check(bool(rp["ok"]) and worst_p < 0.25, "perspective: corners within 0.25 px (%.4f)" % worst_p)
	# Normalize follows a lighting change; without it the match degrades.
	var dark := TrackFrame.from_image(_warped(w, h, func(p: Vector2) -> Vector2: return p - Vector2(5.0, 3.0), 0.6, 0.25))
	var corners_n := RegionTracker.square_corners(center, 25)
	var sn := RegionTracker.default_settings()
	sn["normalize"] = true
	var rn := RegionTracker.track(src, corners_n, dark, corners_n, center, Vector2(30, 30), sn)
	var err_n := RegionTracker.center_of(rn["corners"]).distance_to(center + Vector2(5.0, 3.0))
	_check(bool(rn["ok"]) and err_n < 0.1, "normalize tracks through a gain/bias change (%.4f px)" % err_n)
	# Large motion needs the prepass / pyramid: 22 px in one frame.
	var far := TrackFrame.from_image(_warped(w, h, func(p: Vector2) -> Vector2: return p - Vector2(-22.0, 14.0)))
	var rf := RegionTracker.track(src, corners_n, far, corners_n, center, Vector2(40, 40), RegionTracker.default_settings())
	var err_f := RegionTracker.center_of(rf["corners"]).distance_to(center + Vector2(-22.0, 14.0))
	_check(bool(rf["ok"]) and err_f < 0.1, "prepass finds a 26 px jump (%.4f px)" % err_f)


func _test_tracker_failures() -> void:
	var w := 160
	var h := 120
	var src := TrackFrame.from_image(_warped(w, h, func(p: Vector2) -> Vector2: return p))
	var other := TrackFrame.from_image(_warped(w, h, func(p: Vector2) -> Vector2: return p * 1.7 + Vector2(300, 200)))
	var center := Vector2(80, 60)
	var corners := RegionTracker.square_corners(center, 21)
	var r := RegionTracker.track(src, corners, other, corners, center, Vector2(30, 30), RegionTracker.default_settings())
	_check(not bool(r["ok"]), "an unrelated frame fails the minimum correlation")
	var edge_corners := RegionTracker.square_corners(Vector2(12, 60), 21)
	var s := RegionTracker.default_settings()
	s["margin"] = 5
	var shifted := TrackFrame.from_image(_warped(w, h, func(p: Vector2) -> Vector2: return p + Vector2(4.0, 0.0)))
	var re := RegionTracker.track(src, edge_corners, shifted, edge_corners, Vector2(12, 60), Vector2(30, 30), s)
	_check(not bool(re["ok"]), "a marker leaving the frame margin stops")
	# Implausible warps are refused before they can be accepted.
	var quad := RegionTracker.square_corners(Vector2(50, 50), 20)
	var shrunk := RegionTracker.square_corners(Vector2(50, 50), 8)
	var flipped := PackedFloat64Array([quad[2], quad[3], quad[0], quad[1], quad[6], quad[7], quad[4], quad[5]])
	var bow := quad.duplicate()
	bow[0] += 25.0
	_check(not RegionTracker.shape_is_plausible(quad, shrunk), "a collapsing pattern is refused")
	_check(not RegionTracker.shape_is_plausible(quad, flipped), "a mirrored pattern is refused")
	_check(not RegionTracker.shape_is_plausible(quad, bow), "a non-convex pattern is refused")
	_check(RegionTracker.shape_is_plausible(quad, RegionTracker.square_corners(Vector2(53, 49), 21)), "a small move and scale is accepted")
	# A feature running off the frame stops instead of jumping to a
	# look-alike inside the search area.
	var exit_center := Vector2(w - 14.0, 60.0)
	var exit_corners := RegionTracker.square_corners(exit_center, 21)
	var moved := TrackFrame.from_image(_warped(w, h, func(p: Vector2) -> Vector2: return p - Vector2(9.0, 0.0)))
	var rx := RegionTracker.track(src, exit_corners, moved, RegionTracker.translate_corners(exit_corners, Vector2(9.0, 0.0)), exit_center, Vector2(35, 35), RegionTracker.default_settings())
	_check(not bool(rx["ok"]) and str(rx["error"]).contains("left the frame"), "a feature leaving the frame stops (%s)" % str(rx["error"]))
	_check(RegionTracker.param_count("perspective") == 8 and RegionTracker.param_count("loc") == 2, "parameter counts follow the models")
	var settings := RegionTracker.normalize_settings({"pattern_size": 1, "search_size": 3, "motion_model": "bogus", "min_correlation": 4})
	_check(int(settings["pattern_size"]) == 5 and int(settings["search_size"]) == 7 and str(settings["motion_model"]) == "loc" and float(settings["min_correlation"]) == 1.0,
		"settings are clamped to valid values")


# -------------------------------------------------------------------------
# Detection
# -------------------------------------------------------------------------

func _test_detector() -> void:
	var img := Image.create(240, 180, false, Image.FORMAT_L8)
	img.fill(Color(0.2, 0.2, 0.2))
	var squares := [Vector2i(40, 40), Vector2i(150, 50), Vector2i(90, 120)]
	for sq in squares:
		img.fill_rect(Rect2i(sq, Vector2i(30, 30)), Color(0.9, 0.9, 0.9))
	var frame := TrackFrame.from_image(img)
	var found := FeatureDetector.detect(frame, {"margin": 8, "threshold": 0.3, "min_distance": 10, "max_count": 50})
	_check(found.size() >= 12, "Harris finds the square corners (%d)" % found.size())
	var hits := 0
	for sq in squares:
		for corner in [Vector2(sq), Vector2(sq) + Vector2(30, 0), Vector2(sq) + Vector2(0, 30), Vector2(sq) + Vector2(30, 30)]:
			for f in found:
				if (f["position"] as Vector2).distance_to(corner) < 2.5:
					hits += 1
					break
	_check(hits == 12, "every corner is found within 2.5 px (%d of 12)" % hits)
	var spaced := FeatureDetector.detect(frame, {"margin": 8, "threshold": 0.3, "min_distance": 60, "max_count": 50})
	var ok := true
	for i in range(spaced.size()):
		for j in range(i + 1, spaced.size()):
			if (spaced[i]["position"] as Vector2).distance_to(spaced[j]["position"]) < 60.0:
				ok = false
	_check(ok and spaced.size() < found.size(), "minimum distance thins the features")
	var limited := FeatureDetector.detect(frame, {"margin": 8, "threshold": 0.3, "min_distance": 10, "max_count": 4})
	_check(limited.size() == 4, "the feature count limit holds")


# -------------------------------------------------------------------------
# Solver on synthetic cameras
# -------------------------------------------------------------------------

## Synthetic problem: Godot-world points and cameras, projected with CV
## intrinsics (+ optional distortion) and Gaussian pixel noise.
func _synthetic(frames: int, points: int, f: float, noise: float, k1: float, rotate_only: bool, seed_value: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var w := 1280
	var h := 720
	var pts: Array = []
	for i in range(points):
		pts.append(Vector3(rng.randf_range(-4, 4), rng.randf_range(-2, 2), rng.randf_range(6, 14)))
	var cams: Array = []
	for fr in range(frames):
		var t := float(fr) / frames
		var c := Vector3.ZERO if rotate_only else Vector3(-2.0 + 4.0 * t, 0.3 * sin(t * 3.0), 0.5 * t)
		var b := Basis(Vector3.UP, -0.15 + 0.3 * t) * Basis(Vector3.RIGHT, 0.05 * sin(t * 5.0))
		cams.append([c, b])
	var tracks: Array = []
	for i in range(points):
		var markers := {}
		var start := rng.randi_range(0, frames / 4)
		var end := rng.randi_range(frames * 3 / 4, frames)
		for fr in range(start, end):
			var c: Vector3 = cams[fr][0]
			var b: Basis = cams[fr][1]
			var pc: Vector3 = b.inverse() * ((pts[i] as Vector3) - c)
			if pc.z <= 0.1:
				continue
			var x := pc.x / pc.z
			var y := pc.y / pc.z
			var r2 := x * x + y * y
			var d := 1.0 + k1 * r2
			var u := f * x * d + w * 0.5 + rng.randfn(0, noise)
			var v := f * y * d + h * 0.5 + rng.randfn(0, noise)
			if u < 0 or v < 0 or u > w or v > h:
				continue
			markers[fr] = Vector2(u, v)
		tracks.append({"id": "t%d" % i, "markers": markers})
	return {"width": w, "height": h, "tracks": tracks, "cams": cams, "points": pts}


## Ratio spread of camera-centre distances, solved vs ground truth: 0 for a
## trajectory equal up to scale.
func _trajectory_error(result: Dictionary, cams: Array) -> float:
	var cs: Dictionary = result.get("cameras", {})
	var keys: Array = cs.keys()
	keys.sort()
	if keys.size() < 3:
		return INF
	var est: Array = []
	var gt: Array = []
	for k in keys:
		var r: PackedFloat64Array = cs[k]["r"]
		var t: PackedFloat64Array = cs[k]["t"]
		var c := M.v3_scale(M.m3_vec(M.m3_t(r), t), -1.0)
		est.append(Vector3(c[0], c[1], c[2]))
		gt.append(cams[k][0])
	var ratios := PackedFloat64Array()
	for i in range(1, est.size()):
		var de: float = ((est[i] as Vector3) - (est[0] as Vector3)).length()
		var dg: float = ((gt[i] as Vector3) - (gt[0] as Vector3)).length()
		if dg > 0.2:
			ratios.append(dg / de)
	if ratios.is_empty():
		return INF
	var med := M.median(ratios)
	var spread := 0.0
	for rr in ratios:
		spread = maxf(spread, absf(rr / med - 1.0))
	return spread


func _test_solver_known_focal() -> void:
	var syn := _synthetic(40, 40, 1100.0, 0.3, 0.0, false, 3)
	var solver := CameraSolver.new()
	var res := solver.solve({"width": syn["width"], "height": syn["height"],
		"intrinsics": {"focal": 1100.0, "cx": 640.0, "cy": 360.0}, "tracks": syn["tracks"], "auto_keyframes": true})
	_check(bool(res["ok"]), "the solver reconstructs a moving camera")
	var avg := float(res.get("average_error", 99.0))
	_check(avg < 0.5, "average reprojection error matches the 0.3 px noise (%.3f px)" % avg)
	_check(int(res.get("solved_frames", 0)) >= 34, "most frames are solved (%d of 40)" % int(res.get("solved_frames", 0)))
	var traj := _trajectory_error(res, syn["cams"])
	_check(traj < 0.03, "the camera path matches the truth up to scale (worst ratio %.4f)" % traj)
	# Manual keyframes give the same answer.
	var res2 := solver.solve({"width": syn["width"], "height": syn["height"],
		"intrinsics": {"focal": 1100.0, "cx": 640.0, "cy": 360.0}, "tracks": syn["tracks"],
		"keyframe_a": int(res["keyframe_a"]), "keyframe_b": int(res["keyframe_b"])})
	_check(bool(res2["ok"]) and absf(float(res2["average_error"]) - avg) < 0.05, "manual keyframes reproduce the auto solve")
	# Too few tracks is refused with a reason.
	var few: Array = (syn["tracks"] as Array).slice(0, 5)
	var res3 := solver.solve({"width": 1280, "height": 720, "intrinsics": {"focal": 1100.0}, "tracks": few})
	_check(not bool(res3["ok"]) and str(res3["error"]).contains("8"), "fewer than 8 tracks is refused with a reason")


func _test_solver_refine() -> void:
	var syn := _synthetic(40, 45, 1100.0, 0.2, 0.0, false, 5)
	var solver := CameraSolver.new()
	var res := solver.solve({"width": 1280, "height": 720, "intrinsics": {"focal": 900.0, "cx": 640.0, "cy": 360.0},
		"tracks": syn["tracks"], "auto_keyframes": true, "refine": {"focal": true}})
	var focal := float(res.get("intrinsics", {}).get("focal", 0.0))
	_check(bool(res["ok"]) and absf(focal - 1100.0) < 15.0, "focal refinement recovers 1100 px from a 900 px guess (%.1f)" % focal)
	_check(float(res.get("average_error", 99.0)) < 0.4, "refined solve error %.3f px" % float(res.get("average_error", 99.0)))
	var syn_d := _synthetic(40, 60, 1000.0, 0.2, -0.12, false, 9)
	var res_d := solver.solve({"width": 1280, "height": 720, "intrinsics": {"focal": 1000.0, "cx": 640.0, "cy": 360.0},
		"tracks": syn_d["tracks"], "auto_keyframes": true, "refine": {"k1": true}})
	var k1 := float(res_d.get("intrinsics", {}).get("k1", 0.0))
	_check(bool(res_d["ok"]) and absf(k1 + 0.12) < 0.02, "K1 refinement recovers -0.12 (%.4f)" % k1)
	_check(float(res_d.get("average_error", 99.0)) < 0.4, "distortion solve error %.3f px" % float(res_d.get("average_error", 99.0)))
	# Distortion round trip.
	var kp := PackedFloat64Array([1000.0, 640.0, 360.0, -0.12, 0.03, 0.0])
	var px := CameraSolver.distort_with(kp, 1.0, 0.31, -0.22)
	var back := CameraSolver.undistort_with(kp, 1.0, px.x, px.y)
	_check(back.distance_to(Vector2(0.31, -0.22)) < 1e-9, "undistort inverts distort")


func _test_solver_tripod() -> void:
	var syn := _synthetic(30, 30, 1100.0, 0.2, 0.0, true, 7)
	var solver := CameraSolver.new()
	var fails := solver.solve({"width": 1280, "height": 720, "intrinsics": {"focal": 1100.0}, "tracks": syn["tracks"], "auto_keyframes": true})
	_check(not bool(fails["ok"]) and str(fails["error"]).contains("Tripod"), "a rotating camera without Tripod reports too little parallax")
	var res := solver.solve({"width": 1280, "height": 720, "intrinsics": {"focal": 1100.0, "cx": 640.0, "cy": 360.0},
		"tracks": syn["tracks"], "tripod": true, "keyframe_a": 0})
	_check(bool(res["ok"]) and float(res["average_error"]) < 0.4, "tripod solve (%.3f px)" % float(res.get("average_error", 99.0)))
	# Relative rotation between frame 0 and 29 matches the truth.
	var cams: Dictionary = res.get("cameras", {})
	if cams.has(0) and cams.has(29):
		var r0: PackedFloat64Array = cams[0]["r"]
		var r1: PackedFloat64Array = cams[29]["r"]
		var rel := M.m3_mul(r1, M.m3_t(r0))
		var angle := M.v3_len(M.rotation_log(rel))
		var b0: Basis = syn["cams"][0][1]
		var b1: Basis = syn["cams"][29][1]
		var truth := (b1.inverse() * b0).get_rotation_quaternion().get_angle()
		_check(absf(angle - truth) < 0.002, "tripod rotation %.4f rad matches %.4f" % [angle, truth])
	else:
		_check(false, "tripod solve covers the first and last frames")


## A camera moving sideways while turning to look at a point, in front of a
## textured wall with a few floor points: the planar-dominated shot that
## breaks the 8-point essential matrix. `sliding` tracks drift by `slide`
## px per frame, like patterns caught on an occlusion edge; the drift runs
## diagonally, since a drift along the epipolar lines (x here) is just a
## different depth and no solver can tell.
func _planar_shot(sliding: int, slide: float, seed_value: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var n := 24
	var cams: Array = []
	for i in range(n):
		var t := float(i) / (n - 1)
		var eye := Vector3(-1.2 + 2.4 * t, 1.6 + 0.15 * t, 4.0 - 0.6 * t)
		var tr := Transform3D(Basis.IDENTITY, eye).looking_at(Vector3(0.0, 0.7, -5.0), Vector3.UP)
		# Solver convention (x right, y down, z forward): flip Godot's y, z.
		cams.append([tr.origin, tr.basis * Basis(Vector3(1, 0, 0), Vector3(0, -1, 0), Vector3(0, 0, -1))])
	var pts: Array = []
	for i in range(32):
		pts.append(Vector3(rng.randf_range(-5, 5), rng.randf_range(0, 5), -9.0))
	for i in range(6):
		pts.append(Vector3(rng.randf_range(-3, 3), 0.0, rng.randf_range(-8, -2)))
	var tracks: Array = []
	for i in range(pts.size()):
		var m := {}
		var drift := slide if i < sliding else 0.0
		for k in range(n):
			var c: Vector3 = cams[k][0]
			var b: Basis = cams[k][1]
			var pc: Vector3 = b.inverse() * ((pts[i] as Vector3) - c)
			if pc.z <= 0.1:
				continue
			var uv := Vector2(280.0 * pc.x / pc.z + 160.0 + rng.randfn(0, 0.2) + drift * k * 0.7, 280.0 * pc.y / pc.z + 120.0 + rng.randfn(0, 0.2) + drift * k * 0.7)
			if uv.x > 2 and uv.y > 2 and uv.x < 318 and uv.y < 238:
				m[k] = uv
		tracks.append({"id": "p%d" % i, "markers": m})
	return {"tracks": tracks, "cams": cams}


func _test_solver_robustness() -> void:
	var shot := _planar_shot(0, 0.0, 3)
	var solver := CameraSolver.new()
	var res := solver.solve({"width": 320, "height": 240, "intrinsics": {"focal": 280.0, "cx": 160.0, "cy": 120.0},
		"tracks": shot["tracks"], "auto_keyframes": true})
	var traj := _trajectory_error(res, shot["cams"])
	_check(bool(res["ok"]) and traj < 0.03, "a wall-dominated shot solves to the right path (spread %.4f)" % traj)
	# Five of 38 tracks slide 1 px per frame (24 px over the shot).
	var bad := _planar_shot(5, 1.0, 3)
	var rb := solver.solve({"width": 320, "height": 240, "intrinsics": {"focal": 280.0, "cx": 160.0, "cy": 120.0},
		"tracks": bad["tracks"], "auto_keyframes": true})
	var traj_b := _trajectory_error(rb, bad["cams"])
	_check(bool(rb["ok"]) and traj_b < 0.05, "sliding tracks do not bend the camera path (spread %.4f)" % traj_b)
	var flagged := 0
	var errs: Dictionary = rb.get("track_errors", {})
	var rejected: Dictionary = rb.get("rejected", {})
	for i in range(5):
		var id := "p%d" % i
		if rejected.has(id) or float(errs.get(id, 0.0)) > 1.0 or not errs.has(id):
			flagged += 1
	_check(flagged >= 4, "the sliding tracks are flagged or left out (%d of 5)" % flagged)
	var good_err := 0.0
	for i in range(5, 38):
		good_err = maxf(good_err, float(errs.get("p%d" % i, 0.0)))
	_check(good_err < 0.8, "the consistent tracks keep a low error (worst %.3f px)" % good_err)


# -------------------------------------------------------------------------
# Marker operations with a document
# -------------------------------------------------------------------------

func _new_doc(dir_name: String) -> Node3D:
	var doc = DocumentScript.new()
	add_child(doc)
	await get_tree().process_frame
	doc.new_project("Tracking", "blank")
	doc.project_dir = _root.path_join(dir_name)
	DirAccess.make_dir_recursive_absolute(doc.project_dir)
	return doc


func _write_sequence(dir: String, count: int, w: int, h: int, render: Callable) -> PackedStringArray:
	DirAccess.make_dir_recursive_absolute(dir)
	var paths := PackedStringArray()
	for i in range(count):
		var img: Image = render.call(i)
		var path := dir.path_join("shot_%d.png" % (i + 1))
		img.save_png(path)
		paths.append(path)
	return paths


func _test_marker_operations() -> void:
	var doc = await _new_doc("ops")
	var paths := _write_sequence(_root.path_join("ops_src"), 12, 160, 120, func(i: int) -> Image:
		return _warped(160, 120, func(p: Vector2) -> Vector2: return p - Vector2(1.5 * i, 0.7 * i)))
	# Natural order: shot_10 after shot_9.
	var shuffled := PackedStringArray([paths[10], paths[1], paths[9], paths[0]])
	for i in range(12):
		if not shuffled.has(paths[i]):
			shuffled.append(paths[i])
	var imported: Dictionary = doc.media_system.import_image_sequence(shuffled, 12.0)
	_check(bool(imported.get("ok", false)), "an image sequence imports as a clip")
	var ref: Dictionary = imported.get("ref", {})
	_check(str(ref.get("kind", "")) == "sequence" and int(ref.get("width", 0)) == 160, "the clip records its kind and size")
	var ts = doc.tracking_system
	ts.set_clip(str(ref.get("id", "")))
	var info: Dictionary = ts.clip_info()
	_check(bool(info["ok"]) and int(info["frames"]) == 12 and is_equal_approx(float(info["fps"]), 12.0), "clip info: 12 frames at 12 fps")
	var f9: Image = ts.frame_image(9)
	var expect9 := _warped(160, 120, func(p: Vector2) -> Vector2: return p - Vector2(1.5 * 9, 0.7 * 9))
	_check(f9 != null and absf(f9.get_pixel(50, 50).r - expect9.get_pixel(50, 50).r) < 0.02, "frames are in natural name order")
	var id: String = ts.add_track_at(Vector2(0.5, 0.5))
	_check(ts.has_track(id) and ts.selected == [id], "a tap adds a selected track")
	var m: Dictionary = ts.marker_at(id, 0)
	_check(bool(m.get("keyed", false)) and (m["position"] as Vector2).is_equal_approx(Vector2(0.5, 0.5)), "the first marker is keyed at the tap")
	ts.move_marker(id, 0, Vector2(0.45, 0.5))
	_check((ts.marker_at(id, 0)["position"] as Vector2).is_equal_approx(Vector2(0.45, 0.5)), "dragging moves the marker")
	doc.undo()
	_check((doc.tracking_system.marker_at(id, 0)["position"] as Vector2).is_equal_approx(Vector2(0.5, 0.5)), "undo restores the marker position")
	doc.redo()
	ts = doc.tracking_system
	# Track forward through the sequence.
	var job = ts.start_tracking(1, true, false)
	_check(job != null, "tracking starts for the selected track")
	var result: Dictionary = job.finish()
	ts.apply_tracking(result)
	var frames: PackedInt32Array = ts.marker_frames(id)
	_check(frames.size() == 12, "the track covers all 12 frames (%d)" % frames.size())
	var last: Dictionary = ts.marker_at(id, 11)
	var expect := Vector2(0.45 * 160 + 1.5 * 11, 0.5 * 120 + 0.7 * 11)
	var got := Vector2((last["position"] as Vector2).x * 160, (last["position"] as Vector2).y * 120)
	_check(got.distance_to(expect) < 0.15, "the last marker follows the motion (%.3f px)" % got.distance_to(expect))
	_check(not bool(last["keyed"]), "tracked markers are not keyed")
	_check(ts.current_frame == 11, "the clip frame follows the tracker")
	doc.undo()
	_check(doc.tracking_system.marker_frames(id).size() == 1, "undo removes the tracked markers")
	doc.redo()
	ts = doc.tracking_system
	# Backward one frame from the last keyed marker.
	ts.set_frame(11)
	var id2: String = ts.add_track_at(Vector2(0.3, 0.4))
	var job2 = ts.start_tracking(-1, false, false)
	ts.apply_tracking(job2.finish())
	_check(ts.marker_frames(id2) == PackedInt32Array([10, 11]), "one frame backward adds exactly frame 10")
	# Disable, clear path, join, clean, delete.
	ts.set_marker_disabled(id, 5, true)
	_check(bool(ts.marker_at(id, 5)["disabled"]), "a marker can be disabled")
	var segments := TrackingSystem._segments(ts.track(id)["markers"])
	_check(segments.size() == 2, "a disabled marker splits the track into two segments")
	ts.clear_path([id], 8, "after")
	_check(ts.marker_frames(id)[ts.marker_frames(id).size() - 1] == 8, "clear path after keeps frames up to 8")
	ts.select([id, id2])
	ts.active = id
	var joined: String = ts.join_tracks([id, id2])
	_check(joined == id and not ts.has_track(id2), "join merges the selection into the active track")
	_check(ts.marker_frames(id).has(10), "the joined track has the other track's markers")
	var bad: Array = ts.clean_tracks(20, 0.0, "select")
	_check(bad.has(id) and ts.selected.has(id), "clean selects tracks shorter than 20 frames")
	ts.clean_tracks(20, 0.0, "delete_track")
	_check(not ts.has_track(id), "clean deletes short tracks")
	doc.undo()
	_check(doc.tracking_system.has_track(id), "undo restores a cleaned track")
	# Save / load round trip.
	var data: Dictionary = doc.to_data()
	var json: Dictionary = JSON.parse_string(JSON.stringify(data))
	doc.load_project(json, doc.project_dir)
	_check(doc.tracking_system.has_track(id) and doc.tracking_system.marker_frames(id).size() == ts.marker_frames(id).size(),
		"tracking data survives save and load")
	doc.queue_free()
	await get_tree().process_frame


# -------------------------------------------------------------------------
# End-to-end on a ray-traced sequence
# -------------------------------------------------------------------------

const SCENE_W := 320
const SCENE_H := 240
const SCENE_F := 280.0
const SCENE_FRAMES := 24


func _scene_camera(i: int) -> Transform3D:
	var t := float(i) / (SCENE_FRAMES - 1)
	var eye := Vector3(-1.2 + 2.4 * t, 1.6 + 0.15 * t, 4.0 - 0.6 * t)
	return Transform3D(Basis.IDENTITY, eye).looking_at(Vector3(0.0, 0.7, -5.0), Vector3.UP)


## Ray cast against the floor (y = 0), a back wall (z = -9) and a box.
## Returns Vector4(hit point, texture value) or w < 0 for the sky.
static func _cast(origin: Vector3, dir: Vector3) -> Vector4:
	var best := INF
	var value := -1.0
	var hit := Vector3.ZERO
	if dir.y < -1e-6:
		var t := -origin.y / dir.y
		if t > 0.0 and t < best:
			var p := origin + dir * t
			if p.z > -9.0:
				best = t
				hit = p
				value = _noise(p.x * 9.0, p.z * 9.0, 21)
	if dir.z < -1e-6:
		var t2 := (-9.0 - origin.z) / dir.z
		if t2 > 0.0 and t2 < best:
			var p2 := origin + dir * t2
			if p2.y >= 0.0:
				best = t2
				hit = p2
				value = _noise(p2.x * 18.0, p2.y * 18.0, 33)
	# Box [-1, 1] x [0, 1.4] x [-4.5, -3].
	var bmin := Vector3(-1.0, 0.0, -4.5)
	var bmax := Vector3(1.0, 1.4, -3.0)
	var tmin := -INF
	var tmax := INF
	var axis_hit := -1
	for a in range(3):
		var o: float = origin[a]
		var d: float = dir[a]
		if absf(d) < 1e-9:
			if o < bmin[a] or o > bmax[a]:
				tmin = INF
			continue
		var t1 := (bmin[a] - o) / d
		var t3 := (bmax[a] - o) / d
		if t1 > t3:
			var tmp := t1
			t1 = t3
			t3 = tmp
		if t1 > tmin:
			tmin = t1
			axis_hit = a
		tmax = minf(tmax, t3)
	if tmin <= tmax and tmin > 0.0 and tmin < best:
		best = tmin
		hit = origin + dir * tmin
		match axis_hit:
			0:
				value = _noise(hit.z * 20.0, hit.y * 20.0, 45)
			1:
				value = _noise(hit.x * 20.0, hit.z * 20.0, 57)
			_:
				value = _noise(hit.x * 20.0, hit.y * 20.0, 69)
	return Vector4(hit.x, hit.y, hit.z, value)


func _render_scene(i: int) -> Image:
	var cam := _scene_camera(i)
	var data := PackedByteArray()
	data.resize(SCENE_W * SCENE_H)
	for y in range(SCENE_H):
		for x in range(SCENE_W):
			var local := Vector3((x + 0.5 - SCENE_W * 0.5) / SCENE_F, -(y + 0.5 - SCENE_H * 0.5) / SCENE_F, -1.0)
			var dir := (cam.basis * local).normalized()
			var hit := _cast(cam.origin, dir)
			var v := 0.85 if hit.w < 0.0 else hit.w
			data[y * SCENE_W + x] = clampi(int(round(v * 255.0)), 0, 255)
	return Image.create_from_data(SCENE_W, SCENE_H, false, Image.FORMAT_L8, data)


## The camera dollies in: the pattern grows 5% a frame around the marker
## (2.1x over the clip). Past ~1.7x the Loc model no longer matches the
## keyframe and the track stops, as in Blender. LocScale follows exactly.
## Adaptive keyframing keeps a Loc track alive, at the price of the drift
## Loc's own scale bias accumulates - which is why it is off by default.
func _test_adaptive_tracking() -> void:
	var doc = await _new_doc("adapt")
	var c := Vector2(80, 60)
	var paths := _write_sequence(_root.path_join("adapt_src"), 16, 160, 120, func(i: int) -> Image:
		var zoom := pow(1.05, i)
		return _warped(160, 120, func(p: Vector2) -> Vector2: return (p - c) / zoom + c))
	var imported: Dictionary = doc.media_system.import_image_sequence(paths, 24.0)
	var ts = doc.tracking_system
	ts.set_clip(str(imported["ref"]["id"]))
	_check(RegionTracker.default_settings()["adapt"] == false and RegionTracker.default_settings()["validate"] == true,
		"adaptive keyframing is off and validation on by default")
	var runs := {}
	for mode in ["loc", "loc_adaptive", "loc_scale"]:
		ts.set_frame(0)
		var id: String = ts.add_track_at(Vector2(0.5, 0.5))
		ts.select([id])
		# Track settings also become the defaults for new tracks, as in Blender.
		ts.set_track_setting([id], "motion_model", "loc_scale" if mode == "loc_scale" else "loc")
		ts.set_track_setting([id], "adapt", mode == "loc_adaptive")
		ts.apply_tracking(ts.start_tracking(1, true, false).finish())
		var reached := 0
		var anchors := 0
		var drift := 0.0
		var raw: PackedFloat64Array = ts.track(id)["markers"]
		for k in range(raw.size() / TrackingSystem.MARKER_STRIDE):
			var flags := int(raw[k * TrackingSystem.MARKER_STRIDE + 3])
			if (flags & TrackingSystem.FLAG_DISABLED) != 0:
				continue
			reached += 1
			if (flags & TrackingSystem.FLAG_ANCHOR) != 0:
				anchors += 1
			var pos := Vector2(raw[k * TrackingSystem.MARKER_STRIDE + 1] * 160, raw[k * TrackingSystem.MARKER_STRIDE + 2] * 120)
			drift = maxf(drift, pos.distance_to(c))
		runs[mode] = [reached, anchors, drift]
	_check(int(runs["loc"][0]) < 16, "a Loc track stops as the pattern grows (%d frames)" % int(runs["loc"][0]))
	_check(int(runs["loc_scale"][0]) == 16 and float(runs["loc_scale"][2]) < 0.1, "LocScale follows the dolly to the end (%.3f px)" % float(runs["loc_scale"][2]))
	_check(int(runs["loc_adaptive"][0]) == 16 and int(runs["loc_adaptive"][1]) >= 1 and float(runs["loc_adaptive"][2]) < 4.0,
		"adaptive keyframing carries Loc to the end (%d re-keys, %.2f px drift)" % [int(runs["loc_adaptive"][1]), float(runs["loc_adaptive"][2])])
	_check(is_equal_approx(TrackingSystem.backward_tolerance(1920, 1080), 0.5 + 0.0005 * sqrt(1920.0 * 1920.0 + 1080.0 * 1080.0)),
		"the forward-backward tolerance is 1.6 px at 1080p")
	doc.queue_free()
	await get_tree().process_frame


## Ground-truth 3D point under a frame-0 pixel.
func _truth_at(pos_norm: Vector2) -> Vector3:
	var cam := _scene_camera(0)
	var local := Vector3((pos_norm.x * SCENE_W - SCENE_W * 0.5) / SCENE_F, -(pos_norm.y * SCENE_H - SCENE_H * 0.5) / SCENE_F, -1.0)
	var hit := _cast(cam.origin, (cam.basis * local).normalized())
	return Vector3(hit.x, hit.y, hit.z)


## Largest distance (px) between the track's enabled markers and the true
## projection of `point`.
func _track_drift(ts, id: String, point: Vector3) -> float:
	var worst := 0.0
	for k in range(SCENE_FRAMES):
		var mk: Dictionary = ts.marker_at(id, k)
		if mk.is_empty() or bool(mk["disabled"]):
			continue
		var pk: Vector3 = _scene_camera(k).affine_inverse() * point
		var want := Vector2(SCENE_F * pk.x / -pk.z + SCENE_W * 0.5, -SCENE_F * pk.y / -pk.z + SCENE_H * 0.5)
		var got := Vector2((mk["position"] as Vector2).x * SCENE_W, (mk["position"] as Vector2).y * SCENE_H)
		worst = maxf(worst, want.distance_to(got))
	return worst


## Similarity transform (scale, rotation, translation) taking src to dst.
func _umeyama(src: Array, dst: Array) -> Transform3D:
	var n := src.size()
	if n < 3:
		return Transform3D.IDENTITY
	var ms := Vector3.ZERO
	var md := Vector3.ZERO
	for i in range(n):
		ms += src[i]
		md += dst[i]
	ms /= n
	md /= n
	var cov := PackedFloat64Array()
	cov.resize(9)
	var var_s := 0.0
	for i in range(n):
		var a: Vector3 = (src[i] as Vector3) - ms
		var b: Vector3 = (dst[i] as Vector3) - md
		var_s += a.length_squared()
		for r in range(3):
			for c in range(3):
				cov[r * 3 + c] += b[r] * a[c]
	var d := M.svd(cov, 3, 3)
	var u: PackedFloat64Array = d["u"]
	var v: PackedFloat64Array = d["v"]
	var sv: PackedFloat64Array = d["s"]
	var flip := 1.0 if M.m3_det(u) * M.m3_det(v) > 0.0 else -1.0
	var sdiag := PackedFloat64Array([1, 0, 0, 0, 1, 0, 0, 0, flip])
	var r := M.m3_mul(u, M.m3_mul(sdiag, M.m3_t(v)))
	var scale := (sv[0] + sv[1] + sv[2] * flip) / var_s
	var rb := M.basis_from_m3(r)
	var basis := Basis(rb.x * scale, rb.y * scale, rb.z * scale)
	return Transform3D(basis, md - basis * ms)


func _test_pipeline() -> void:
	var t0 := Time.get_ticks_msec()
	var paths := _write_sequence(_root.path_join("scene_src"), SCENE_FRAMES, SCENE_W, SCENE_H, _render_scene)
	print("TRACKING NOTE: rendered %d frames in %d ms" % [SCENE_FRAMES, Time.get_ticks_msec() - t0])
	var doc = await _new_doc("scene")
	var imported: Dictionary = doc.media_system.import_image_sequence(paths, 24.0, "Shot")
	var ts = doc.tracking_system
	ts.set_clip(str(imported["ref"]["id"]))
	ts.set_camera_value("sensor_width", 36.0)
	ts.set_camera_value("focal_mm", SCENE_F / SCENE_W * 36.0)
	ts.set_setting("detect", "min_distance", 22)
	ts.set_setting("detect", "margin", 14)
	ts.set_setting("detect", "threshold", 0.05)
	ts.set_setting("detect", "max_count", 40)
	# The shot looks at a floor at a grazing angle; as in Blender, Affine
	# follows such patterns where Loc slides.
	ts.set_setting("track", "motion_model", "affine")
	var detect_job = ts.start_detect(false)
	var added: int = ts.apply_detect(detect_job.finish())
	_check(added >= 20, "detect features places %d tracks on frame 0" % added)
	# Remember the truth for every track.
	var truth: Dictionary = {}
	for id in ts.track_ids():
		truth[id] = _truth_at(ts.marker_at(id, 0)["position"])
	t0 = Time.get_ticks_msec()
	var job = ts.start_tracking(1, true, false)
	ts.apply_tracking(job.finish())
	var track_ms := Time.get_ticks_msec() - t0
	print("TRACKING NOTE: tracked %d markers over %d frames in %d ms" % [added, SCENE_FRAMES, track_ms])
	# Tracks whose point stays in view (pattern inside the frame, not
	# occluded) should reach the last frame.
	var long_tracks := 0
	var visible_tracks := 0
	var cam_last := _scene_camera(SCENE_FRAMES - 1)
	for id in ts.track_ids():
		var tp: Vector3 = truth[id]
		var pc: Vector3 = cam_last.affine_inverse() * tp
		var want := Vector2(SCENE_F * pc.x / -pc.z + SCENE_W * 0.5, -SCENE_F * pc.y / -pc.z + SCENE_H * 0.5)
		var hit := _cast(cam_last.origin, (tp - cam_last.origin).normalized())
		var in_view := want.x > 12.0 and want.y > 12.0 and want.x < SCENE_W - 12.0 and want.y < SCENE_H - 12.0 \
			and Vector3(hit.x, hit.y, hit.z).distance_to(tp) < 0.01
		var m: Dictionary = ts.marker_at(id, SCENE_FRAMES - 1)
		var reached: bool = not m.is_empty() and not bool(m["disabled"])
		if in_view:
			visible_tracks += 1
			if reached:
				long_tracks += 1
	# Per track, the largest distance between a tracked marker and the true
	# projection of its frame-0 point: "clean" tracks stayed on their point.
	var clean: Dictionary = {}
	var steady: Dictionary = {}
	var sliding := 0
	for id in ts.track_ids():
		var drift := _track_drift(ts, id, truth[id])
		if drift < 1.0:
			clean[id] = true
		if drift < 3.0:
			steady[id] = true
		else:
			sliding += 1
	print("TRACKING NOTE: %d clean tracks, %d slid more than 3 px" % [clean.size(), sliding])
	_check(long_tracks >= visible_tracks * 0.7, "%d of %d tracks that stay in view reach the last frame" % [long_tracks, visible_tracks])
	# Patterns across an occlusion edge or a grazing floor slide in any
	# region tracker; most must stay on their point, and the solver must
	# cope with the rest.
	_check(clean.size() >= added * 0.7, "%d of %d tracks stay within 1 px of their point" % [clean.size(), added])
	_check(sliding <= added * 0.2, "at most 20%% of the tracks slide more than 3 px (%d)" % sliding)
	# Solve.
	t0 = Time.get_ticks_msec()
	var solve_job = ts.start_solve(false)
	_check(solve_job != null, "the solve starts")
	var result: Dictionary = solve_job.finish()
	print("TRACKING NOTE: solve in %d ms: %s" % [Time.get_ticks_msec() - t0, str(result.get("log", result.get("error", "")))])
	_check(bool(result.get("ok", false)), "the camera solves (%s)" % str(result.get("error", "")))
	ts.apply_solve(result)
	_check(ts.has_solve(), "the solution is stored")
	var avg := float(ts.reconstruction.get("average_error", 99.0))
	_check(avg < 0.5, "solve error %.3f px (< 0.5)" % avg)
	_check(int(ts.reconstruction.get("solved_frames", 0)) == SCENE_FRAMES, "every frame is solved")
	# Shape: the bundles of lasting tracks equal the truth up to a
	# similarity transform (Umeyama).
	var src: Array = []
	var dst: Array = []
	var ids_used: Array = []
	for id in ts.track_ids():
		var bp: Variant = ts.bundle_position(id)
		if bp != null and clean.has(id) and ts.marker_frames(id).size() >= 10:
			src.append(bp)
			dst.append(truth[id])
			ids_used.append(id)
	var sim := _umeyama(src, dst)
	var resid := PackedFloat64Array()
	for i in range(src.size()):
		var e := (sim * (src[i] as Vector3)).distance_to(dst[i] as Vector3)
		resid.append(e)
	_check(src.size() >= 12 and M.median(resid) < 0.1, "clean bundles match the scene up to similarity (median %.3f m over %d bundles, 320x240 frames)" % [M.median(resid), src.size()])
	# Orientation, as a user prepares it: a few hand-placed Perspective
	# tracks on the floor, tracked and solved with the rest. They become the
	# floor, two of them set the scale; then the heights must match.
	var floor_points := [Vector3(-2.5, 0.0, -2.0), Vector3(2.5, 0.0, -2.0), Vector3(-2.6, 0.0, -6.0),
		Vector3(2.4, 0.0, -6.5), Vector3(0.0, 0.0, -1.6), Vector3(1.6, 0.0, -7.5)]
	var cam0 := _scene_camera(0)
	var manual: Array = []
	ts.set_frame(0)
	for fp: Vector3 in floor_points:
		var pc0: Vector3 = cam0.affine_inverse() * fp
		var uv0 := Vector2(SCENE_F * pc0.x / -pc0.z + SCENE_W * 0.5, -SCENE_F * pc0.y / -pc0.z + SCENE_H * 0.5)
		var seen := _cast(cam0.origin, (fp - cam0.origin).normalized())
		if uv0.x < 16.0 or uv0.y < 16.0 or uv0.x > SCENE_W - 16.0 or uv0.y > SCENE_H - 16.0 or Vector3(seen.x, seen.y, seen.z).distance_to(fp) > 0.01:
			continue
		var mid: String = ts.add_track_at(Vector2(uv0.x / SCENE_W, uv0.y / SCENE_H))
		truth[mid] = fp
		manual.append(mid)
	ts.select(manual)
	ts.set_track_setting(manual, "motion_model", "perspective")
	ts.apply_tracking(ts.start_tracking(1, true, false).finish())
	ts.apply_solve(ts.start_solve(false).finish())
	_check(ts.has_solve(), "the solve with the floor tracks succeeds")
	var floor_ids: Array = manual.filter(func(id: String) -> bool:
		return ts.bundle_position(id) != null and _track_drift(ts, id, truth[id]) < 1.0 and ts.marker_frames(id).size() >= 10)
	for id in floor_ids:
		clean[id] = true
	_check(floor_ids.size() >= 3, "at least 3 hand-placed floor tracks stay on their point (%d of %d)" % [floor_ids.size(), manual.size()])
	if floor_ids.size() >= 3:
		_check(ts.set_floor(floor_ids), "set floor")
		var far_a: String = floor_ids[0]
		var far_b: String = floor_ids[0]
		var best_d := 0.0
		for a in floor_ids:
			for b in floor_ids:
				var dd := (truth[a] as Vector3).distance_to(truth[b])
				if dd > best_d:
					best_d = dd
					far_a = a
					far_b = b
		_check(ts.set_scale([far_a, far_b], best_d), "set scale from two floor tracks")
		# Tracks that slid off their frame-0 point have no ground truth, so
		# heights are checked on the clean ones.
		var height_err := 0.0
		var all_errs := PackedFloat64Array()
		for id in truth.keys():
			var p: Variant = ts.bundle_position(id)
			if p != null and clean.has(id):
				var e := absf((p as Vector3).y - (truth[id] as Vector3).y)
				all_errs.append(e)
				height_err = maxf(height_err, e)
		_check(M.median(all_errs) < 0.05, "clean bundle heights match the truth after floor + scale (median %.4f m)" % M.median(all_errs))
		_check(height_err < 0.15, "clean bundle heights are all close (worst %.4f m)" % height_err)
		var cam_err := absf((ts.camera_transform(0) as Transform3D).origin.y - _scene_camera(0).origin.y)
		_check(cam_err < 0.05, "the camera height matches the truth (%.4f m off)" % cam_err)
		ts.set_origin([far_a])
		_check(((ts.bundle_position(far_a)) as Vector3).length() < 1e-4, "set origin moves the track to the origin")
		ts.set_axis(far_b, "x")
		var pb: Vector3 = ts.bundle_position(far_b)
		_check(absf(pb.z) < 1e-4 and pb.x > 0.0 and absf(pb.y) < 0.05, "set X axis puts the track on +X")
		ts.set_axis(far_b, "y")
		pb = ts.bundle_position(far_b)
		_check(absf(pb.x) < 1e-4 and pb.z < 0.0, "set Y axis puts the track on Blender's +Y (-Z)")
	# Scene setup.
	var made: Dictionary = ts.setup_scene()
	_check(bool(made.get("ok", false)), "set up tracking scene")
	var cam_id := str(made.get("camera_id", ""))
	_check(doc.get_object(cam_id).get("kind", "") == "camera", "a tracked camera object exists")
	_check(doc.get_channel_keys(cam_id, "position").size() == SCENE_FRAMES, "the camera has one position key per frame")
	_check(doc.get_channel_keys(cam_id, "rotation").size() == SCENE_FRAMES, "the camera has one rotation key per frame")
	var want_fov := rad_to_deg(2.0 * atan(SCENE_H * 0.5 / SCENE_F))
	_check(absf(float(doc.get_object(cam_id).get("camera_fov", 0.0)) - want_fov) < 0.5, "the camera FOV matches the lens (%.2f vs %.2f)" % [float(doc.get_object(cam_id).get("camera_fov", 0.0)), want_fov])
	_check(doc.fps == 24 and absf(doc.duration - 1.0) < 0.01, "scene fps and length follow the clip")
	_check(doc.child_ids(str(made.get("group_id", ""))).size() == int(made.get("bundles", -1)), "every bundle has an empty under the Tracking group")
	var key0: Dictionary = doc.get_channel_keys(cam_id, "position")[5]
	var t5: Transform3D = ts.camera_transform(5)
	_check((key0["value"] as Vector3).distance_to(t5.origin) < 1e-4, "camera keys equal the solved poses")
	# Running setup again refreshes instead of duplicating.
	var objects_before: int = doc.objects.size()
	ts.setup_scene()
	_check(doc.objects.size() == objects_before, "setting up again refreshes the same objects")
	doc.undo()
	doc.undo()
	_check(doc.get_object(cam_id).is_empty(), "undo removes the tracked camera")
	doc.queue_free()
	await get_tree().process_frame


func _rmrf(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var entry := dir.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child := path.path_join(entry)
			if dir.current_is_dir():
				_rmrf(child)
			else:
				DirAccess.remove_absolute(child)
		entry = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)
