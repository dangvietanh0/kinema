extends RefCounted
## Camera solver: reconstructs the camera motion and the 3D positions of the
## tracks ("bundles") from 2D marker tracks, following the libmv pipeline
## Blender uses.
##
## 1. Keyframes. Two frames with enough shared tracks and enough parallax:
##    given by the user, or chosen automatically (the pair whose motion a
##    homography explains worst, i.e. with real depth, among well-shared
##    pairs).
## 2. Two-view initialisation. Essential matrix by the normalised 8-point
##    algorithm inside RANSAC (Sampson error), decomposed into the four
##    (R, t) candidates, the one with most points in front of both cameras
##    kept, tracks triangulated, both views bundle-adjusted.
## 3. Incremental reconstruction. Alternates resection (camera pose from
##    known bundles: Levenberg-Marquardt from the nearest solved frame, with
##    a DLT + RANSAC fallback) and intersection (multi-view DLT triangulation
##    with depth, angle and reprojection checks), with bundle adjustment as
##    the reconstruction grows.
## 4. Final bundle adjustment, optionally refining the intrinsics (focal
##    length, optical centre, radial distortion K1-K3).
##
## Bundle adjustment is Levenberg-Marquardt with a Huber loss. The normal
## equations are reduced to the cameras (and intrinsics) by the Schur
## complement and solved by conjugate gradients preconditioned with the
## exact diagonal blocks of the reduced system, without forming it.
##
## Tripod mode solves a rotating camera with a fixed centre: rotations come
## from bearing correspondences (Wahba's problem by SVD) and the bundles are
## directions placed on a sphere.
##
## Conventions: camera coordinates x right, y down, z forward (computer
## vision). A world point X maps to Xc = R X + t. Pixels: u = f x_d + cx,
## v = f a y_d + cy, with (x_d, y_d) the radially distorted normalised
## coordinates, d = 1 + k1 r^2 + k2 r^4 + k3 r^6 (Blender's polynomial model).

const M = preload("res://src/core/tracking/track_math.gd")

const MIN_INIT_TRACKS := 8
const MIN_RESECT_POINTS := 6
const INIT_RANSAC_PX := 2.0
const RESECT_MAX_RMS_PX := 6.0
const TRIANGULATE_MAX_PX := 4.0
const TRIANGULATE_MIN_ANGLE_DEG := 1.0
const HUBER_PX := 3.0
## Outlier filter: a marker is left out when its reprojection error exceeds
## max(MIN_PX, FACTOR x median error).
const CAUCHY_PX := 1.0
## Keyframe pairs tried at most, and what counts as a sound solve.
const MAX_SOLVE_ATTEMPTS := 3
const SOUND_FRAME_SHARE := 0.9
const SOUND_ERROR_PX := 0.8
const OUTLIER_MIN_PX := 2.0
const OUTLIER_FACTOR := 6.0
const OUTLIER_GROW_MIN_PX := 4.0
const OUTLIER_GROW_FACTOR := 10.0
const TRIPOD_DEPTH := 10.0
const INTRINSIC_NAMES := ["focal", "cx", "cy", "k1", "k2", "k3"]

var width := 0
var height := 0
## [f, cx, cy, k1, k2, k3]
var intr := PackedFloat64Array([1000.0, 0.0, 0.0, 0.0, 0.0, 0.0])
var aspect := 1.0
var tripod := false

var track_ids: Array = []
var track_weight := PackedFloat64Array()
## Per observation.
var obs_track := PackedInt32Array()
var obs_frame := PackedInt32Array()
var obs_px := PackedFloat64Array()
var obs_norm := PackedFloat64Array()
## frame -> PackedInt32Array of observation indices
var frame_obs: Dictionary = {}
## track index -> PackedInt32Array of observation indices
var track_obs: Array = []
var frames := PackedInt32Array()

## frame -> PackedFloat64Array(9) / (3)
var cam_r: Dictionary = {}
var cam_t: Dictionary = {}
var pt_ok := PackedByteArray()
var pts := PackedFloat64Array()

var _job = null
var _rejected_markers := 0
## Bundle adjustment loss: Huber (HUBER_PX) while the reconstruction grows,
## Cauchy (CAUCHY_PX) for the final passes. Cauchy's influence fades for
## large residuals, so a track sliding along an edge cannot outweigh the
## many tracks that agree; Huber's grows without bound and lets a few bad
## tracks bend the whole camera path.
var _cauchy := false
var _loss_c2 := 1.0
## track index -> true for tracks dropped as a whole.
var _dropped_tracks: Dictionary = {}
## track index -> markers left out
var _rejected_per_track: Dictionary = {}
var _progress_base := 0.0
var _progress_span := 1.0
var log_lines: Array[String] = []


# -------------------------------------------------------------------------
# Public entry point
# -------------------------------------------------------------------------

## problem: {
##   width, height, intrinsics {focal, cx, cy, k1, k2, k3, aspect},
##   tracks [{id, weight, markers {frame: Vector2 px}}],
##   keyframe_a, keyframe_b, auto_keyframes, tripod,
##   refine {focal, principal, k1, k2, k3},
## }
## job: optional ImportJob-like object (report, is_cancelled).
func solve(problem: Dictionary, job = null) -> Dictionary:
	_job = job
	log_lines.clear()
	_loss_c2 = CAUCHY_PX * CAUCHY_PX
	_setup(problem)
	var result := {"ok": false, "error": ""}
	if track_ids.size() < MIN_INIT_TRACKS:
		result["error"] = "At least %d tracks are needed to solve the camera." % MIN_INIT_TRACKS
		return result
	if frames.size() < 2:
		result["error"] = "Tracks must cover at least two frames."
		return result
	tripod = bool(problem.get("tripod", false))
	var a := int(problem.get("keyframe_a", frames[0]))
	var b := int(problem.get("keyframe_b", frames[mini(frames.size() - 1, 29)]))
	var pairs: Array = []
	if bool(problem.get("auto_keyframes", false)) and not tripod:
		_report("Selecting keyframes", 0.02)
		pairs = select_keyframes()
		if pairs.is_empty():
			result["error"] = "No two frames share %d tracks with enough parallax. Track more features, or use Tripod for a camera that only rotates." % MIN_INIT_TRACKS
			return result
	else:
		pairs = [[a, b]]
	# Each candidate keyframe pair is solved in turn until one gives a sound
	# reconstruction; the best attempt is kept. One pair is usually enough:
	# the others are insurance against a pair whose tracks mislead.
	var saved := _save_state()
	var best: Dictionary = {}
	var init_error := ""
	var attempts := 0
	for pair in pairs:
		if _cancelled():
			return _cancel_result()
		_restore_state(saved)
		var res := _attempt(int(pair[0]), int(pair[1]), problem)
		if bool(res.get("cancelled", false)):
			return _cancel_result()
		if not bool(res.get("ok", false)):
			if not bool(res.get("initialised", false)):
				init_error = str(res.get("error", ""))
				continue
		attempts += 1
		if best.is_empty() or _better_result(res, best):
			best = res
		if _sound_result(best) or attempts >= MAX_SOLVE_ATTEMPTS:
			break
	if best.is_empty():
		result["error"] = init_error if init_error != "" else "The keyframes could not be initialised."
		return result
	if attempts > 1:
		(best["log"] as Array).append("Compared %d keyframe pairs; kept frames %d and %d." % [attempts, int(best["keyframe_a"]), int(best["keyframe_b"])])
	# The chosen attempt's refined intrinsics are in its result.
	return best


## One full solve from keyframes a and b.
func _attempt(a: int, b: int, problem: Dictionary) -> Dictionary:
	log_lines.clear()
	_cauchy = false
	_rejected_markers = 0
	_dropped_tracks.clear()
	_rejected_per_track.clear()
	_reset_reconstruction()
	var res := _initialise_tripod(a) if tripod else _initialise(a, b)
	if not bool(res.get("ok", false)):
		return {"ok": false, "initialised": false, "error": str(res.get("error", ""))}
	if tripod:
		a = int(res.get("keyframe", a))
	_progress_base = 0.15
	_progress_span = 0.6
	_cauchy = true
	if not _grow():
		return {"ok": false, "cancelled": true}
	_report("Refining", 0.78)
	var mask := _refine_mask(problem.get("refine", {}))
	_bundle(40, PackedInt32Array(), [a], tripod)
	# Markers that disagree with the reconstruction (a pattern sliding along
	# an occlusion edge, a reflection, a jump) are left out and the bundle
	# runs again, so a few bad tracks cannot bend the camera path.
	for round_i in range(3):
		if _reject_outliers(OUTLIER_MIN_PX, OUTLIER_FACTOR) == 0:
			break
		_bundle(20, PackedInt32Array(), [a], tripod)
	if not mask.is_empty():
		_report("Refining camera intrinsics", 0.85)
		_bundle(40, mask, [a], tripod)
		# Points whose rays moved get another chance with the new intrinsics.
		_update_normalized()
		_triangulate_all(true)
		_bundle(20, mask, [a], tripod)
		if _reject_outliers(OUTLIER_MIN_PX, OUTLIER_FACTOR) > 0:
			_bundle(20, mask, [a], tripod)
	if _rejected_markers > 0:
		log_lines.append("Left out %d outlying markers; %d tracks dropped as inconsistent." % [_rejected_markers, _dropped_tracks.size()])
	if _cancelled():
		return {"ok": false, "cancelled": true}
	_report("Measuring errors", 0.97)
	var out := _result(a, b)
	out["initialised"] = true
	return out


## A reconstruction good enough to stop trying other keyframes.
func _sound_result(r: Dictionary) -> bool:
	if not bool(r.get("ok", false)):
		return false
	return int(r["solved_frames"]) >= int(ceil(SOUND_FRAME_SHARE * int(r["total_frames"]))) \
		and float(r["average_error"]) <= SOUND_ERROR_PX


func _better_result(r: Dictionary, than: Dictionary) -> bool:
	if not bool(r.get("ok", false)):
		return false
	if not bool(than.get("ok", false)):
		return true
	var fr := int(r["solved_frames"])
	var ft := int(than["solved_frames"])
	if absi(fr - ft) > maxi(1, int(0.05 * float(r["total_frames"]))):
		return fr > ft
	var br := (r["bundles"] as Dictionary).size()
	var bt := (than["bundles"] as Dictionary).size()
	if absi(br - bt) > maxi(1, int(0.1 * track_ids.size())):
		return br > bt
	return float(r["average_error"]) < float(than["average_error"])


## Observation lists and intrinsics, which an attempt changes (outliers
## left out, intrinsics refined).
func _save_state() -> Dictionary:
	return {"track_obs": track_obs.duplicate(true), "frame_obs": frame_obs.duplicate(true), "intr": intr.duplicate(), "norm": obs_norm.duplicate()}


func _restore_state(state: Dictionary) -> void:
	track_obs = (state["track_obs"] as Array).duplicate(true)
	frame_obs = (state["frame_obs"] as Dictionary).duplicate(true)
	intr = (state["intr"] as PackedFloat64Array).duplicate()
	obs_norm = (state["norm"] as PackedFloat64Array).duplicate()


# -------------------------------------------------------------------------
# Setup
# -------------------------------------------------------------------------

func _setup(problem: Dictionary) -> void:
	width = int(problem.get("width", 0))
	height = int(problem.get("height", 0))
	var ki: Dictionary = problem.get("intrinsics", {})
	intr = PackedFloat64Array([
		float(ki.get("focal", maxf(width, height) * 1.2)),
		float(ki.get("cx", width * 0.5)),
		float(ki.get("cy", height * 0.5)),
		float(ki.get("k1", 0.0)),
		float(ki.get("k2", 0.0)),
		float(ki.get("k3", 0.0)),
	])
	aspect = maxf(0.01, float(ki.get("aspect", 1.0)))
	track_ids.clear()
	track_weight = PackedFloat64Array()
	obs_track = PackedInt32Array()
	obs_frame = PackedInt32Array()
	obs_px = PackedFloat64Array()
	frame_obs.clear()
	track_obs.clear()
	var frame_set: Dictionary = {}
	for raw in problem.get("tracks", []):
		var markers: Dictionary = raw.get("markers", {})
		if markers.size() < 2:
			continue
		var weight := float(raw.get("weight", 1.0))
		if weight <= 0.0:
			continue
		var ti := track_ids.size()
		track_ids.append(str(raw.get("id", str(ti))))
		track_weight.append(weight)
		var list := PackedInt32Array()
		var keys: Array = markers.keys()
		keys.sort()
		for f in keys:
			var p: Vector2 = markers[f]
			var oi := obs_track.size()
			obs_track.append(ti)
			obs_frame.append(int(f))
			obs_px.append(p.x)
			obs_px.append(p.y)
			list.append(oi)
			if not frame_obs.has(int(f)):
				frame_obs[int(f)] = PackedInt32Array()
			var fl: PackedInt32Array = frame_obs[int(f)]
			fl.append(oi)
			frame_obs[int(f)] = fl
			frame_set[int(f)] = true
		track_obs.append(list)
	var fk: Array = frame_set.keys()
	fk.sort()
	frames = PackedInt32Array(fk)
	_update_normalized()
	_reset_reconstruction()


func _reset_reconstruction() -> void:
	cam_r.clear()
	cam_t.clear()
	pt_ok = PackedByteArray()
	pt_ok.resize(track_ids.size())
	pts = PackedFloat64Array()
	pts.resize(track_ids.size() * 3)


func _update_normalized() -> void:
	obs_norm = PackedFloat64Array()
	obs_norm.resize(obs_px.size())
	for i in range(obs_track.size()):
		var n := undistort(obs_px[i * 2], obs_px[i * 2 + 1])
		obs_norm[i * 2] = n.x
		obs_norm[i * 2 + 1] = n.y


## Pixel -> undistorted normalised camera coordinates.
func undistort(u: float, v: float) -> Vector2:
	return undistort_with(intr, aspect, u, v)


static func undistort_with(k: PackedFloat64Array, a: float, u: float, v: float) -> Vector2:
	var xd := (u - k[1]) / k[0]
	var yd := (v - k[2]) / (k[0] * a)
	var x := xd
	var y := yd
	if k[3] == 0.0 and k[4] == 0.0 and k[5] == 0.0:
		return Vector2(x, y)
	for i in range(25):
		var r2 := x * x + y * y
		var d := 1.0 + r2 * (k[3] + r2 * (k[4] + r2 * k[5]))
		if d <= 0.05:
			break
		var nx := xd / d
		var ny := yd / d
		if absf(nx - x) + absf(ny - y) < 1e-12:
			x = nx
			y = ny
			break
		x = nx
		y = ny
	return Vector2(x, y)


## Undistorted normalised -> pixels.
static func distort_with(k: PackedFloat64Array, a: float, x: float, y: float) -> Vector2:
	var r2 := x * x + y * y
	var d := 1.0 + r2 * (k[3] + r2 * (k[4] + r2 * k[5]))
	return Vector2(k[0] * x * d + k[1], k[0] * a * y * d + k[2])


func _refine_mask(refine: Dictionary) -> PackedInt32Array:
	var mask := PackedInt32Array()
	if bool(refine.get("focal", false)):
		mask.append(0)
	if bool(refine.get("principal", false)):
		mask.append(1)
		mask.append(2)
	if bool(refine.get("k1", false)):
		mask.append(3)
	if bool(refine.get("k2", false)):
		mask.append(4)
	if bool(refine.get("k3", false)):
		mask.append(5)
	return mask


func _report(stage: String, fraction: float) -> void:
	if _job != null and _job.has_method("report"):
		_job.report(stage, fraction, minf(fraction + 0.05, 0.99), 3.0)


func _cancelled() -> bool:
	return _job != null and _job.has_method("is_cancelled") and _job.is_cancelled()


func _cancel_result() -> Dictionary:
	return {"ok": false, "error": "The solve was cancelled.", "cancelled": true}


# -------------------------------------------------------------------------
# Projection
# -------------------------------------------------------------------------

## Pixel projection of world point X by camera (r, t). Returns Vector3(u, v,
## depth); depth <= 0 means behind the camera.
func project(r: PackedFloat64Array, t: PackedFloat64Array, x: float, y: float, z: float) -> Vector3:
	var cx := r[0] * x + r[1] * y + r[2] * z + t[0]
	var cy := r[3] * x + r[4] * y + r[5] * z + t[1]
	var cz := r[6] * x + r[7] * y + r[8] * z + t[2]
	if cz <= 1e-12:
		return Vector3(0, 0, cz)
	var p := distort_with(intr, aspect, cx / cz, cy / cz)
	return Vector3(p.x, p.y, cz)


func _obs_error(oi: int) -> float:
	var f := obs_frame[oi]
	var ti := obs_track[oi]
	if not cam_r.has(f) or pt_ok[ti] == 0:
		return -1.0
	var p := project(cam_r[f], cam_t[f], pts[ti * 3], pts[ti * 3 + 1], pts[ti * 3 + 2])
	if p.z <= 0.0:
		return 1e6
	return Vector2(p.x - obs_px[oi * 2], p.y - obs_px[oi * 2 + 1]).length()


## Leaves out markers whose reprojection error is far above the rest.
## A track wrong on most of its solved frames has slid off its feature and
## is dropped whole. Returns the number of markers left out.
func _reject_outliers(min_px: float, factor: float) -> int:
	var errs := PackedFloat64Array()
	for ti in range(track_ids.size()):
		if pt_ok[ti] == 0:
			continue
		for oi in (track_obs[ti] as PackedInt32Array):
			var e := _obs_error(oi)
			if e >= 0.0:
				errs.append(e)
	if errs.size() < 16:
		return 0
	var threshold := maxf(min_px, factor * M.median(errs))
	var removed: Dictionary = {}
	for ti in range(track_ids.size()):
		if pt_ok[ti] == 0:
			continue
		var keep := PackedInt32Array()
		var bad := PackedInt32Array()
		var seen := 0
		for oi in (track_obs[ti] as PackedInt32Array):
			var e := _obs_error(oi)
			if e < 0.0:
				keep.append(oi)
				continue
			seen += 1
			if e > threshold:
				bad.append(oi)
			else:
				keep.append(oi)
		if bad.is_empty():
			continue
		var on_solved := seen - bad.size()
		if bad.size() * 2 > seen or (on_solved < 2 and not tripod) or on_solved < 1:
			# Drop the whole track.
			for oi in (track_obs[ti] as PackedInt32Array):
				removed[oi] = true
			_rejected_per_track[ti] = int(_rejected_per_track.get(ti, 0)) + (track_obs[ti] as PackedInt32Array).size()
			track_obs[ti] = PackedInt32Array()
			pt_ok[ti] = 0
			_dropped_tracks[ti] = true
			continue
		for oi in bad:
			removed[oi] = true
		_rejected_per_track[ti] = int(_rejected_per_track.get(ti, 0)) + bad.size()
		track_obs[ti] = keep
	if removed.is_empty():
		return 0
	var frames_touched: Dictionary = {}
	for oi in removed.keys():
		frames_touched[obs_frame[int(oi)]] = true
	for f in frames_touched.keys():
		var fl := PackedInt32Array()
		for oi in (frame_obs[f] as PackedInt32Array):
			if not removed.has(oi):
				fl.append(oi)
		frame_obs[f] = fl
	_rejected_markers += removed.size()
	return removed.size()


# -------------------------------------------------------------------------
# Keyframe selection
# -------------------------------------------------------------------------

## Candidate keyframe pairs, best first.
func select_keyframes() -> Array:
	# Sample at most ~30 candidate frames evenly.
	var step := maxi(1, int(ceil(frames.size() / 30.0)))
	var cand := PackedInt32Array()
	for i in range(0, frames.size(), step):
		cand.append(frames[i])
	if cand[cand.size() - 1] != frames[frames.size() - 1]:
		cand.append(frames[frames.size() - 1])
	var scored: Array = []
	for i in range(cand.size()):
		for j in range(i + 1, cand.size()):
			var fa := cand[i]
			var fb := cand[j]
			var common := _common_tracks(fa, fb)
			if common.size() < MIN_INIT_TRACKS:
				continue
			var parallax := _homography_residual(fa, fb, common)
			if parallax <= 0.0:
				continue
			scored.append([parallax * sqrt(float(common.size())), fa, fb, parallax, common.size()])
	scored.sort_custom(func(p: Array, q: Array) -> bool: return p[0] > q[0])
	var out: Array = []
	for s in scored:
		# Below ~0.5 px the pair is a rotation as far as the data can tell.
		if float(s[3]) < 0.5:
			continue
		out.append([int(s[1]), int(s[2])])
		if out.size() >= 6:
			break
	return out


func _common_tracks(fa: int, fb: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if not frame_obs.has(fa) or not frame_obs.has(fb):
		return out
	var in_a: Dictionary = {}
	for oi in (frame_obs[fa] as PackedInt32Array):
		in_a[obs_track[oi]] = oi
	for oi in (frame_obs[fb] as PackedInt32Array):
		var ti := obs_track[oi]
		if in_a.has(ti):
			out.append(ti)
	return out


func _obs_of(ti: int, f: int) -> int:
	for oi in (track_obs[ti] as PackedInt32Array):
		if obs_frame[oi] == f:
			return oi
	return -1


## Median residual (pixels) of the best homography between two frames:
## near zero for a pure rotation or a plane, large with real parallax.
func _homography_residual(fa: int, fb: int, common: PackedInt32Array) -> float:
	var n := common.size()
	var xa := PackedFloat64Array()
	var xb := PackedFloat64Array()
	for ti in common:
		var oa := _obs_of(ti, fa)
		var ob := _obs_of(ti, fb)
		xa.append(obs_norm[oa * 2])
		xa.append(obs_norm[oa * 2 + 1])
		xb.append(obs_norm[ob * 2])
		xb.append(obs_norm[ob * 2 + 1])
	var h := fit_homography(xa, xb)
	if h.is_empty():
		return -1.0
	var res := PackedFloat64Array()
	for i in range(n):
		var x := xa[i * 2]
		var y := xa[i * 2 + 1]
		var w := h[6] * x + h[7] * y + h[8]
		if absf(w) < 1e-12:
			res.append(1e3)
			continue
		var px := (h[0] * x + h[1] * y + h[2]) / w
		var py := (h[3] * x + h[4] * y + h[5]) / w
		res.append(Vector2(px - xb[i * 2], py - xb[i * 2 + 1]).length() * intr[0])
	return M.median(res)


## Least-squares homography (h33 = 1) mapping xa -> xb, normalised data.
static func fit_homography(xa: PackedFloat64Array, xb: PackedFloat64Array) -> PackedFloat64Array:
	var n := xa.size() / 2
	if n < 4:
		return PackedFloat64Array()
	var a := PackedFloat64Array()
	a.resize(64)
	var rhs := PackedFloat64Array()
	rhs.resize(8)
	var row := PackedFloat64Array()
	row.resize(8)
	for i in range(n):
		var x := xa[i * 2]
		var y := xa[i * 2 + 1]
		var u := xb[i * 2]
		var v := xb[i * 2 + 1]
		for pass_i in range(2):
			var target := u if pass_i == 0 else v
			row.fill(0.0)
			if pass_i == 0:
				row[0] = x
				row[1] = y
				row[2] = 1.0
			else:
				row[3] = x
				row[4] = y
				row[5] = 1.0
			row[6] = -target * x
			row[7] = -target * y
			for r in range(8):
				rhs[r] += row[r] * target
				for c in range(8):
					a[r * 8 + c] += row[r] * row[c]
	for d in range(8):
		a[d * 8 + d] += 1e-12
	var sol := M.cholesky_solve(a, rhs, 8)
	if sol.is_empty():
		return PackedFloat64Array()
	return PackedFloat64Array([sol[0], sol[1], sol[2], sol[3], sol[4], sol[5], sol[6], sol[7], 1.0])


# -------------------------------------------------------------------------
# Two-view initialisation
# -------------------------------------------------------------------------

func _initialise(fa: int, fb: int) -> Dictionary:
	if fa == fb:
		return {"ok": false, "error": "Keyframe A and B must be different frames."}
	var common := _common_tracks(fa, fb)
	if common.size() < MIN_INIT_TRACKS:
		return {"ok": false, "error": "Keyframes %d and %d share %d tracks; at least %d are needed." % [fa, fb, common.size(), MIN_INIT_TRACKS]}
	_report("Initialising from keyframes %d and %d" % [fa, fb], 0.05)
	var xa := PackedFloat64Array()
	var xb := PackedFloat64Array()
	for ti in common:
		var oa := _obs_of(ti, fa)
		var ob := _obs_of(ti, fb)
		xa.append(obs_norm[oa * 2])
		xa.append(obs_norm[oa * 2 + 1])
		xb.append(obs_norm[ob * 2])
		xb.append(obs_norm[ob * 2 + 1])
	# Candidate relative poses: the essential matrix, plus the homography
	# decomposition. On footage dominated by one plane (a wall, a floor)
	# the 8-point essential matrix is degenerate and can settle on a wrong
	# motion that still fits; the homography gives the right one there. Each
	# candidate is triangulated and bundled on its own, and the one that
	# explains the shared tracks best wins (libmv picks between H and F
	# the same way, by how well each model explains the data).
	var threshold := INIT_RANSAC_PX / intr[0]
	var candidates: Array = []
	var ransac := essential_ransac(xa, xb, threshold)
	if bool(ransac.get("ok", false)):
		var pose := pose_from_essential(ransac["e"], xa, xb, ransac["inliers"])
		if not pose.is_empty():
			pose["source"] = "essential"
			candidates.append(pose)
	for pose in homography_poses(xa, xb, threshold):
		candidates.append(pose)
	if candidates.is_empty():
		return {"ok": false, "error": "The keyframes have too little parallax for a camera solve. Pick frames further apart, or use Tripod for a camera that only rotates."}
	var best_score := INF
	var best_state: Dictionary = {}
	var best_made := 0
	var best_source := ""
	# An unplaced shared track costs as much as an observation at twice the
	# Huber width in both views.
	var miss_cost := 2.0 * (2.0 * HUBER_PX * (2.0 * HUBER_PX) - HUBER_PX * HUBER_PX)
	for cand: Dictionary in candidates:
		_reset_reconstruction()
		cam_r[fa] = M.m3_identity()
		cam_t[fa] = PackedFloat64Array([0.0, 0.0, 0.0])
		cam_r[fb] = cand["r"]
		cam_t[fb] = M.v3_norm(cand["t"])
		var made := 0
		for ti in common:
			if _triangulate(ti, false):
				made += 1
		if made < MIN_INIT_TRACKS - 2:
			continue
		var cost := _bundle(20, PackedInt32Array(), [fa], false)
		# Gauge: the bundle may have changed the baseline; it only matters
		# relative to the other candidates through the cost.
		var placed := _count_points()
		var score := cost + float(common.size() - placed) * miss_cost
		if score < best_score:
			best_score = score
			best_made = placed
			best_source = str(cand.get("source", ""))
			best_state = {"r": cam_r.duplicate(true), "t": cam_t.duplicate(true), "pts": pts.duplicate(), "ok": pt_ok.duplicate()}
	if best_state.is_empty():
		return {"ok": false, "error": "Too few tracks could be placed in 3D from keyframes %d and %d." % [fa, fb]}
	cam_r = best_state["r"]
	cam_t = best_state["t"]
	pts = best_state["pts"]
	pt_ok = best_state["ok"]
	log_lines.append("Initialised from frames %d and %d with %d of %d shared tracks (%s)." % [fa, fb, best_made, common.size(), best_source])
	return {"ok": true, "score": best_score / maxf(1.0, common.size())}


## Relative poses (R, t) from a RANSAC homography between two views,
## decomposed after Ma, Soatto, Kosecka and Sastry ("An Invitation to 3-D
## Vision", 5.3.3). Up to four candidates; cheirality decides later.
func homography_poses(xa: PackedFloat64Array, xb: PackedFloat64Array, threshold: float) -> Array:
	var n := xa.size() / 2
	if n < 4:
		return []
	var rng := M.Rng.new(0x4A11 + n)
	var t2 := threshold * threshold
	var best_inliers := PackedInt32Array()
	for it in range(300):
		var sample: PackedInt32Array = rng.sample(n, 4)
		var sa := PackedFloat64Array()
		var sb := PackedFloat64Array()
		for i in sample:
			sa.append(xa[i * 2])
			sa.append(xa[i * 2 + 1])
			sb.append(xb[i * 2])
			sb.append(xb[i * 2 + 1])
		var h := fit_homography(sa, sb)
		if h.is_empty():
			continue
		var inl := _homography_inliers(h, xa, xb, t2)
		if inl.size() > best_inliers.size():
			best_inliers = inl
	if best_inliers.size() < 4:
		return []
	var ia := PackedFloat64Array()
	var ib := PackedFloat64Array()
	for i in best_inliers:
		ia.append(xa[i * 2])
		ia.append(xa[i * 2 + 1])
		ib.append(xb[i * 2])
		ib.append(xb[i * 2 + 1])
	var hf := fit_homography(ia, ib)
	if hf.is_empty():
		return []
	# Sign: x_b^T H x_a > 0 for points in front of both cameras.
	var dot_sum := 0.0
	for i in best_inliers:
		var ha := M.m3_vec(hf, PackedFloat64Array([xa[i * 2], xa[i * 2 + 1], 1.0]))
		dot_sum += ha[0] * xb[i * 2] + ha[1] * xb[i * 2 + 1] + ha[2]
	if dot_sum < 0.0:
		hf = M.m3_scale(hf, -1.0)
	var out: Array = []
	for pose in decompose_homography(hf):
		pose["source"] = "homography"
		out.append(pose)
	return out


func _homography_inliers(h: PackedFloat64Array, xa: PackedFloat64Array, xb: PackedFloat64Array, t2: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in range(xa.size() / 2):
		var x := xa[i * 2]
		var y := xa[i * 2 + 1]
		var w := h[6] * x + h[7] * y + h[8]
		if absf(w) < 1e-12:
			continue
		var du := (h[0] * x + h[1] * y + h[2]) / w - xb[i * 2]
		var dv := (h[3] * x + h[4] * y + h[5]) / w - xb[i * 2 + 1]
		if du * du + dv * dv < t2:
			out.append(i)
	return out


## Decomposes a calibrated homography H ~ R + t n^T / d into its motions.
## Returns [{r, t, n}] (t up to the plane distance), empty for a pure
## rotation where the translation cannot be recovered.
static func decompose_homography(h_in: PackedFloat64Array) -> Array:
	var sv := M.svd(h_in, 3, 3)
	var s2: float = (sv["s"] as PackedFloat64Array)[1]
	if s2 < 1e-12:
		return []
	var h := M.m3_scale(h_in, 1.0 / s2)
	var hth := M.m3_mul(M.m3_t(h), h)
	var d := M.svd(hth, 3, 3)
	var ev: PackedFloat64Array = d["s"]
	var v: PackedFloat64Array = d["v"]
	if M.m3_det(v) < 0.0:
		v = M.m3_scale(v, -1.0)
	var e1 := ev[0]
	var e3 := ev[2]
	if e1 - e3 < 1e-9:
		return []
	var v1 := PackedFloat64Array([v[0], v[3], v[6]])
	var v2 := PackedFloat64Array([v[1], v[4], v[7]])
	var v3 := PackedFloat64Array([v[2], v[5], v[8]])
	var a := sqrt(maxf(0.0, 1.0 - e3))
	var b := sqrt(maxf(0.0, e1 - 1.0))
	var c := sqrt(e1 - e3)
	var out: Array = []
	for sign: float in [1.0, -1.0]:
		var u := M.v3_scale(M.v3_add(M.v3_scale(v1, a), M.v3_scale(v3, sign * b)), 1.0 / c)
		var u3 := M.v3_cross(v2, u)
		var hv2 := M.m3_vec(h, v2)
		var hu := M.m3_vec(h, u)
		var w3 := M.v3_cross(hv2, hu)
		var um := PackedFloat64Array([v2[0], u[0], u3[0], v2[1], u[1], u3[1], v2[2], u[2], u3[2]])
		var wm := PackedFloat64Array([hv2[0], hu[0], w3[0], hv2[1], hu[1], w3[1], hv2[2], hu[2], w3[2]])
		var r := M.orthonormalize(M.m3_mul(wm, M.m3_t(um)))
		var nrm := u3
		var t := M.m3_vec(_m3_diff(h, r), nrm)
		if M.v3_len(t) < 1e-9:
			continue
		out.append({"r": r, "t": t, "n": nrm})
		out.append({"r": r, "t": M.v3_scale(t, -1.0), "n": M.v3_scale(nrm, -1.0)})
	return out


static func _m3_diff(a: PackedFloat64Array, b: PackedFloat64Array) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(9)
	for i in range(9):
		out[i] = a[i] - b[i]
	return out


## RANSAC around the 8-point algorithm. Threshold in normalised units.
func essential_ransac(xa: PackedFloat64Array, xb: PackedFloat64Array, threshold: float) -> Dictionary:
	var n := xa.size() / 2
	var rng := M.Rng.new(0x5EED + n)
	var best_inliers := PackedInt32Array()
	var best_e := PackedFloat64Array()
	var t2 := threshold * threshold
	var iterations := 400
	var it := 0
	while it < iterations:
		it += 1
		var sample := rng.sample(n, 8)
		var e := eight_point(xa, xb, sample)
		if e.is_empty():
			continue
		var inl := _sampson_inliers(e, xa, xb, t2)
		if inl.size() > best_inliers.size():
			best_inliers = inl
			best_e = e
			# Adaptive stopping, 99 % confidence.
			var ratio := float(inl.size()) / n
			var denom := log(maxf(1e-12, 1.0 - pow(ratio, 8)))
			if denom < 0.0:
				iterations = mini(400, maxi(30, int(ceil(log(0.01) / denom))))
	if best_inliers.size() < MIN_INIT_TRACKS:
		return {"ok": false}
	# Refit on all inliers, then recompute the consensus once.
	var refit := eight_point(xa, xb, best_inliers)
	if not refit.is_empty():
		var inl2 := _sampson_inliers(refit, xa, xb, t2)
		if inl2.size() >= best_inliers.size():
			best_e = refit
			best_inliers = inl2
	return {"ok": true, "e": best_e, "inliers": best_inliers}


func _sampson_inliers(e: PackedFloat64Array, xa: PackedFloat64Array, xb: PackedFloat64Array, t2: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in range(xa.size() / 2):
		if sampson(e, xa[i * 2], xa[i * 2 + 1], xb[i * 2], xb[i * 2 + 1]) <= t2:
			out.append(i)
	return out


## Squared Sampson distance of x_b^T E x_a = 0.
static func sampson(e: PackedFloat64Array, x1: float, y1: float, x2: float, y2: float) -> float:
	var ex0 := e[0] * x1 + e[1] * y1 + e[2]
	var ex1 := e[3] * x1 + e[4] * y1 + e[5]
	var ex2 := e[6] * x1 + e[7] * y1 + e[8]
	var etx0 := e[0] * x2 + e[3] * y2 + e[6]
	var etx1 := e[1] * x2 + e[4] * y2 + e[7]
	var num := x2 * ex0 + y2 * ex1 + ex2
	var den := ex0 * ex0 + ex1 * ex1 + etx0 * etx0 + etx1 * etx1
	if den < 1e-300:
		return 1e300
	return num * num / den


## Normalised 8-point essential matrix from the chosen correspondences,
## projected onto the essential manifold (singular values 1, 1, 0).
static func eight_point(xa: PackedFloat64Array, xb: PackedFloat64Array, idx: PackedInt32Array) -> PackedFloat64Array:
	var n := idx.size()
	if n < 8:
		return PackedFloat64Array()
	# Hartley normalisation of each set.
	var na := _normalizer(xa, idx)
	var nb := _normalizer(xb, idx)
	var a := PackedFloat64Array()
	a.resize(n * 9)
	for r in range(n):
		var i: int = idx[r]
		var x1 := (xa[i * 2] - na[0]) * na[2]
		var y1 := (xa[i * 2 + 1] - na[1]) * na[2]
		var x2 := (xb[i * 2] - nb[0]) * nb[2]
		var y2 := (xb[i * 2 + 1] - nb[1]) * nb[2]
		var row := r * 9
		a[row] = x2 * x1
		a[row + 1] = x2 * y1
		a[row + 2] = x2
		a[row + 3] = y2 * x1
		a[row + 4] = y2 * y1
		a[row + 5] = y2
		a[row + 6] = x1
		a[row + 7] = y1
		a[row + 8] = 1.0
	var f := M.null_vector(a, n, 9)
	# Denormalise: E = Tb^T F Ta.
	var ta := PackedFloat64Array([na[2], 0.0, -na[0] * na[2], 0.0, na[2], -na[1] * na[2], 0.0, 0.0, 1.0])
	var tb := PackedFloat64Array([nb[2], 0.0, -nb[0] * nb[2], 0.0, nb[2], -nb[1] * nb[2], 0.0, 0.0, 1.0])
	var e := M.m3_mul(M.m3_t(tb), M.m3_mul(f, ta))
	var d := M.svd(e, 3, 3)
	var u: PackedFloat64Array = d["u"]
	var v: PackedFloat64Array = d["v"]
	var s := PackedFloat64Array([1.0, 0, 0, 0, 1.0, 0, 0, 0, 0.0])
	var out := M.m3_mul(u, M.m3_mul(s, M.m3_t(v)))
	var norm := 0.0
	for k in range(9):
		norm += out[k] * out[k]
	if norm < 1e-20 or is_nan(norm):
		return PackedFloat64Array()
	return out


static func _normalizer(x: PackedFloat64Array, idx: PackedInt32Array) -> PackedFloat64Array:
	var mx := 0.0
	var my := 0.0
	for i in idx:
		mx += x[i * 2]
		my += x[i * 2 + 1]
	mx /= idx.size()
	my /= idx.size()
	var md := 0.0
	for i in idx:
		md += Vector2(x[i * 2] - mx, x[i * 2 + 1] - my).length()
	md /= idx.size()
	var s := sqrt(2.0) / maxf(md, 1e-12)
	return PackedFloat64Array([mx, my, s])


## (R, t) of camera B relative to A from E, chosen by cheirality.
func pose_from_essential(e: PackedFloat64Array, xa: PackedFloat64Array, xb: PackedFloat64Array, inliers: PackedInt32Array) -> Dictionary:
	var d := M.svd(e, 3, 3)
	var u: PackedFloat64Array = d["u"]
	var v: PackedFloat64Array = d["v"]
	if M.m3_det(u) < 0.0:
		for i in range(3):
			u[i * 3 + 2] = -u[i * 3 + 2]
	if M.m3_det(v) < 0.0:
		for i in range(3):
			v[i * 3 + 2] = -v[i * 3 + 2]
	var w := PackedFloat64Array([0.0, -1.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0])
	var r1 := M.m3_mul(u, M.m3_mul(w, M.m3_t(v)))
	var r2 := M.m3_mul(u, M.m3_mul(M.m3_t(w), M.m3_t(v)))
	var t := PackedFloat64Array([u[2], u[5], u[8]])
	var best_count := -1
	var best := {}
	var second := -1
	for r: PackedFloat64Array in [r1, r2]:
		for sign: float in [1.0, -1.0]:
			var tt := M.v3_scale(t, sign)
			var count := 0
			for i in inliers:
				var x := triangulate_two(M.m3_identity(), PackedFloat64Array([0.0, 0.0, 0.0]), r, tt,
					xa[i * 2], xa[i * 2 + 1], xb[i * 2], xb[i * 2 + 1])
				if x.is_empty():
					continue
				var zb := r[6] * x[0] + r[7] * x[1] + r[8] * x[2] + tt[2]
				if x[2] > 0.0 and zb > 0.0:
					count += 1
			if count > best_count:
				second = best_count
				best_count = count
				best = {"r": r, "t": tt}
			elif count > second:
				second = count
	if best_count < MIN_INIT_TRACKS - 2:
		return {}
	return best


static func triangulate_two(ra: PackedFloat64Array, ta: PackedFloat64Array, rb: PackedFloat64Array, tb: PackedFloat64Array,
		x1: float, y1: float, x2: float, y2: float) -> PackedFloat64Array:
	var a := PackedFloat64Array()
	a.resize(16)
	_dlt_rows(a, 0, ra, ta, x1, y1)
	_dlt_rows(a, 2, rb, tb, x2, y2)
	var h := M.null_vector(a, 4, 4)
	if absf(h[3]) < 1e-12:
		return PackedFloat64Array()
	return PackedFloat64Array([h[0] / h[3], h[1] / h[3], h[2] / h[3]])


static func _dlt_rows(a: PackedFloat64Array, row: int, r: PackedFloat64Array, t: PackedFloat64Array, x: float, y: float) -> void:
	# x * P3 - P1, y * P3 - P2 with P = [R | t].
	for c in range(3):
		a[row * 4 + c] = x * r[6 + c] - r[c]
		a[(row + 1) * 4 + c] = y * r[6 + c] - r[3 + c]
	a[row * 4 + 3] = x * t[2] - t[0]
	a[(row + 1) * 4 + 3] = y * t[2] - t[1]


# -------------------------------------------------------------------------
# Tripod initialisation
# -------------------------------------------------------------------------

func _initialise_tripod(fa: int) -> Dictionary:
	_report("Initialising tripod solve", 0.05)
	# Start from the frame with the most tracks when the chosen one has too
	# few: a tripod solve has no parallax to choose by.
	if not frame_obs.has(fa) or (frame_obs[fa] as PackedInt32Array).size() < 3:
		var best := -1
		for f in frames:
			if best < 0 or (frame_obs[f] as PackedInt32Array).size() > (frame_obs[best] as PackedInt32Array).size():
				best = f
		fa = best
	cam_r[fa] = M.m3_identity()
	cam_t[fa] = PackedFloat64Array([0.0, 0.0, 0.0])
	var made := 0
	for oi in (frame_obs[fa] as PackedInt32Array):
		var ti := obs_track[oi]
		_set_direction(ti, M.m3_identity(), obs_norm[oi * 2], obs_norm[oi * 2 + 1])
		made += 1
	if made < 3:
		return {"ok": false, "error": "Tripod solving needs at least 3 tracks on the first keyframe."}
	log_lines.append("Tripod solve from frame %d." % fa)
	return {"ok": true, "keyframe": fa}


func _set_direction(ti: int, r: PackedFloat64Array, x: float, y: float) -> void:
	var b := M.v3_norm(PackedFloat64Array([x, y, 1.0]))
	var wd := M.m3_vec(M.m3_t(r), b)
	pts[ti * 3] = wd[0] * TRIPOD_DEPTH
	pts[ti * 3 + 1] = wd[1] * TRIPOD_DEPTH
	pts[ti * 3 + 2] = wd[2] * TRIPOD_DEPTH
	pt_ok[ti] = 1


## Rotation R minimising sum |R a_i - b_i|^2 (Wahba / Kabsch): world
## directions a_i to camera bearings b_i.
static func wahba(a: Array, b: Array) -> PackedFloat64Array:
	var h := PackedFloat64Array()
	h.resize(9)
	for i in range(a.size()):
		var av: PackedFloat64Array = a[i]
		var bv: PackedFloat64Array = b[i]
		for r in range(3):
			for c in range(3):
				h[r * 3 + c] += bv[r] * av[c]
	var d := M.svd(h, 3, 3)
	var u: PackedFloat64Array = d["u"]
	var v: PackedFloat64Array = d["v"]
	var r := M.m3_mul(u, M.m3_t(v))
	if M.m3_det(r) < 0.0:
		for i in range(3):
			u[i * 3 + 2] = -u[i * 3 + 2]
		r = M.m3_mul(u, M.m3_t(v))
	return r


# -------------------------------------------------------------------------
# Incremental growth
# -------------------------------------------------------------------------

func _grow() -> bool:
	var last_bundle_cams := cam_r.size()
	var rounds := 0
	while true:
		if _cancelled():
			return false
		rounds += 1
		var added := 0
		# Frames ordered by distance to the solved set, so each resection
		# starts from a close neighbour.
		var pending: Array = []
		for f in frames:
			if cam_r.has(f):
				continue
			var known := 0
			for oi in (frame_obs[f] as PackedInt32Array):
				if pt_ok[obs_track[oi]] != 0:
					known += 1
			# Two bearings fix a rotation; a free pose needs more.
			var need := 2 if tripod else MIN_RESECT_POINTS
			if known >= need:
				pending.append([_distance_to_solved(f), f])
		pending.sort_custom(func(p: Array, q: Array) -> bool: return p[0] < q[0])
		for item in pending:
			var f: int = item[1]
			if _resect(f):
				added += 1
			if _cancelled():
				return false
		var placed := 0
		if tripod:
			placed = _tripod_directions()
		else:
			placed = _triangulate_all(false)
		_report("Solved %d of %d frames" % [cam_r.size(), frames.size()],
			_progress_base + _progress_span * float(cam_r.size()) / maxf(1.0, frames.size()))
		if added == 0 and placed == 0:
			break
		if float(cam_r.size()) > last_bundle_cams * 1.25 or (added == 0 and placed > 0):
			_bundle(8, PackedInt32Array(), [_first_camera()], tripod)
			# Loose filter while growing: grossly wrong markers must not
			# steer the next resections.
			if _reject_outliers(OUTLIER_GROW_MIN_PX, OUTLIER_GROW_FACTOR) > 0:
				_bundle(5, PackedInt32Array(), [_first_camera()], tripod)
			last_bundle_cams = cam_r.size()
		if rounds > frames.size() + 5:
			break
	log_lines.append("Solved %d of %d frames, %d of %d tracks." % [cam_r.size(), frames.size(), _count_points(), track_ids.size()])
	return true


func _first_camera() -> int:
	for f in frames:
		if cam_r.has(f):
			return f
	return frames[0]


func _count_points() -> int:
	var n := 0
	for v in pt_ok:
		if v != 0:
			n += 1
	return n


func _distance_to_solved(f: int) -> int:
	var best := 1 << 30
	for g in cam_r.keys():
		best = mini(best, absi(int(g) - f))
	return best


func _nearest_solved(f: int) -> int:
	var best := -1
	var dist := 1 << 30
	for g in cam_r.keys():
		var d := absi(int(g) - f)
		if d < dist:
			dist = d
			best = int(g)
	return best


## Camera pose for frame f from its known bundles.
func _resect(f: int) -> bool:
	var ids := PackedInt32Array()
	for oi in (frame_obs[f] as PackedInt32Array):
		if pt_ok[obs_track[oi]] != 0:
			ids.append(oi)
	var near := _nearest_solved(f)
	var r0: PackedFloat64Array = cam_r[near]
	var t0: PackedFloat64Array = cam_t[near]
	if tripod:
		var a: Array = []
		var b: Array = []
		for oi in ids:
			var ti := obs_track[oi]
			a.append(M.v3_norm(PackedFloat64Array([pts[ti * 3], pts[ti * 3 + 1], pts[ti * 3 + 2]])))
			b.append(M.v3_norm(PackedFloat64Array([obs_norm[oi * 2], obs_norm[oi * 2 + 1], 1.0])))
		r0 = wahba(a, b)
		t0 = PackedFloat64Array([0.0, 0.0, 0.0])
	var pose := _refine_pose(ids, r0, t0, tripod)
	var rms := float(pose["rms"])
	if rms > RESECT_MAX_RMS_PX and not tripod and ids.size() >= 8:
		var dlt := _dlt_resection(ids)
		if not dlt.is_empty():
			var pose2 := _refine_pose(ids, dlt["r"], dlt["t"], false)
			if float(pose2["rms"]) < rms:
				pose = pose2
				rms = float(pose2["rms"])
	if rms > RESECT_MAX_RMS_PX or int(pose["inliers"]) < (2 if tripod else MIN_RESECT_POINTS):
		return false
	cam_r[f] = pose["r"]
	cam_t[f] = pose["t"]
	return true


## Pose-only Levenberg-Marquardt with a Huber loss. Returns {r, t, rms,
## inliers} where rms and inliers count observations within 3x Huber.
func _refine_pose(ids: PackedInt32Array, r0: PackedFloat64Array, t0: PackedFloat64Array, fixed_center: bool) -> Dictionary:
	var r := r0.duplicate()
	var t := t0.duplicate()
	var np := 3 if fixed_center else 6
	var lambda := 1e-3
	var cost := _pose_cost(ids, r, t)
	for it in range(25):
		var h := PackedFloat64Array()
		h.resize(np * np)
		var g := PackedFloat64Array()
		g.resize(np)
		for oi in ids:
			var ti := obs_track[oi]
			var jr := _obs_jacobian(r, t, pts[ti * 3], pts[ti * 3 + 1], pts[ti * 3 + 2], obs_px[oi * 2], obs_px[oi * 2 + 1])
			if jr.is_empty():
				continue
			# jr: [ru, rv, then 2x6 camera jacobian rows]
			var ru := jr[0]
			var rv := jr[1]
			var s := sqrt(ru * ru + rv * rv)
			var w := 1.0 if s <= HUBER_PX else HUBER_PX / s
			for a in range(np):
				var ja0 := jr[2 + a]
				var ja1 := jr[8 + a]
				g[a] += w * (ja0 * ru + ja1 * rv)
				for b in range(a + 1):
					h[a * np + b] += w * (ja0 * jr[2 + b] + ja1 * jr[8 + b])
		for a in range(np):
			for b in range(a):
				h[b * np + a] = h[a * np + b]
		var improved := false
		for attempt in range(6):
			var hd := h.duplicate()
			for a in range(np):
				hd[a * np + a] += lambda * maxf(h[a * np + a], 1e-9) + 1e-12
			var rhs := PackedFloat64Array()
			rhs.resize(np)
			for a in range(np):
				rhs[a] = -g[a]
			var step := M.cholesky_solve(hd, rhs, np)
			if step.is_empty():
				lambda *= 10.0
				continue
			var nr := M.m3_mul(M.rotation_exp(PackedFloat64Array([step[0], step[1], step[2]])), r)
			var nt := t.duplicate()
			if not fixed_center:
				nt[0] += step[3]
				nt[1] += step[4]
				nt[2] += step[5]
			var nc := _pose_cost(ids, nr, nt)
			if nc < cost:
				var rel := (cost - nc) / maxf(cost, 1e-12)
				r = nr
				t = nt
				cost = nc
				lambda = maxf(lambda * 0.3, 1e-9)
				improved = rel > 1e-9
				break
			lambda *= 10.0
		if not improved:
			break
	var sum := 0.0
	var count := 0
	for oi in ids:
		var ti := obs_track[oi]
		var p := project(r, t, pts[ti * 3], pts[ti * 3 + 1], pts[ti * 3 + 2])
		if p.z <= 0.0:
			continue
		var e := Vector2(p.x - obs_px[oi * 2], p.y - obs_px[oi * 2 + 1]).length()
		if e <= HUBER_PX * 3.0:
			sum += e * e
			count += 1
	var rms := sqrt(sum / count) if count > 0 else 1e9
	return {"r": r, "t": t, "rms": rms, "inliers": count}


func _pose_cost(ids: PackedInt32Array, r: PackedFloat64Array, t: PackedFloat64Array) -> float:
	var cost := 0.0
	for oi in ids:
		var ti := obs_track[oi]
		var p := project(r, t, pts[ti * 3], pts[ti * 3 + 1], pts[ti * 3 + 2])
		var s: float
		if p.z <= 0.0:
			s = 1e4
		else:
			s = Vector2(p.x - obs_px[oi * 2], p.y - obs_px[oi * 2 + 1]).length()
		cost += s * s if s <= HUBER_PX else 2.0 * HUBER_PX * s - HUBER_PX * HUBER_PX
	return cost


## Residual and camera Jacobian (rotation then translation) of one
## observation, pixel units: [ru, rv, du/dw0..du/dt2 (6), dv/dw0..dv/dt2 (6)].
func _obs_jacobian(r: PackedFloat64Array, t: PackedFloat64Array, x: float, y: float, z: float, mu: float, mv: float) -> PackedFloat64Array:
	var rx0 := r[0] * x + r[1] * y + r[2] * z
	var rx1 := r[3] * x + r[4] * y + r[5] * z
	var rx2 := r[6] * x + r[7] * y + r[8] * z
	var c0 := rx0 + t[0]
	var c1 := rx1 + t[1]
	var c2 := rx2 + t[2]
	if c2 <= 1e-9:
		return PackedFloat64Array()
	var iz := 1.0 / c2
	var nx := c0 * iz
	var ny := c1 * iz
	var r2 := nx * nx + ny * ny
	var k1 := intr[3]
	var k2 := intr[4]
	var k3 := intr[5]
	var d := 1.0 + r2 * (k1 + r2 * (k2 + r2 * k3))
	var dd := k1 + r2 * (2.0 * k2 + 3.0 * k3 * r2)
	var f := intr[0]
	var fa := f * aspect
	var ux := f * (d + 2.0 * nx * nx * dd)
	var uy := f * (2.0 * nx * ny * dd)
	var vx := fa * (2.0 * nx * ny * dd)
	var vy := fa * (d + 2.0 * ny * ny * dd)
	# J = A * P, P = [[iz, 0, -nx iz], [0, iz, -ny iz]]
	var j00 := ux * iz
	var j01 := uy * iz
	var j02 := -(ux * nx + uy * ny) * iz
	var j10 := vx * iz
	var j11 := vy * iz
	var j12 := -(vx * nx + vy * ny) * iz
	var out := PackedFloat64Array()
	out.resize(14)
	out[0] = f * nx * d + intr[1] - mu
	out[1] = fa * ny * d + intr[2] - mv
	# rotation: J * (-[RX]x) = J * [[0, rx2, -rx1], [-rx2, 0, rx0], [rx1, -rx0, 0]]
	out[2] = -j01 * rx2 + j02 * rx1
	out[3] = j00 * rx2 - j02 * rx0
	out[4] = -j00 * rx1 + j01 * rx0
	out[5] = j00
	out[6] = j01
	out[7] = j02
	out[8] = -j11 * rx2 + j12 * rx1
	out[9] = j10 * rx2 - j12 * rx0
	out[10] = -j10 * rx1 + j11 * rx0
	out[11] = j10
	out[12] = j11
	out[13] = j12
	return out


## Linear resection (DLT) with RANSAC on normalised coordinates.
func _dlt_resection(ids: PackedInt32Array) -> Dictionary:
	var n := ids.size()
	if n < 6:
		return {}
	var rng := M.Rng.new(0xD17 + n)
	var best := {}
	var best_count := 0
	var thr := RESECT_MAX_RMS_PX / intr[0]
	for it in range(120):
		var sample := rng.sample(n, 6)
		var cand := _dlt_pose(ids, sample)
		if cand.is_empty():
			continue
		var count := 0
		for k in range(n):
			var oi: int = ids[k]
			var ti := obs_track[oi]
			var p := M.v3_add(M.m3_vec(cand["r"], PackedFloat64Array([pts[ti * 3], pts[ti * 3 + 1], pts[ti * 3 + 2]])), cand["t"])
			if p[2] <= 0.0:
				continue
			if Vector2(p[0] / p[2] - obs_norm[oi * 2], p[1] / p[2] - obs_norm[oi * 2 + 1]).length() < thr:
				count += 1
		if count > best_count:
			best_count = count
			best = cand
	return best if best_count >= MIN_RESECT_POINTS else {}


func _dlt_pose(ids: PackedInt32Array, sample: PackedInt32Array) -> Dictionary:
	var m := sample.size()
	var a := PackedFloat64Array()
	a.resize(m * 2 * 12)
	for k in range(m):
		var oi: int = ids[sample[k]]
		var ti := obs_track[oi]
		var X := PackedFloat64Array([pts[ti * 3], pts[ti * 3 + 1], pts[ti * 3 + 2], 1.0])
		var x := obs_norm[oi * 2]
		var y := obs_norm[oi * 2 + 1]
		var r0 := k * 2 * 12
		var r1 := r0 + 12
		for c in range(4):
			a[r0 + c] = X[c]
			a[r0 + 8 + c] = -x * X[c]
			a[r1 + 4 + c] = X[c]
			a[r1 + 8 + c] = -y * X[c]
	var p := M.null_vector(a, m * 2, 12)
	var rm := PackedFloat64Array([p[0], p[1], p[2], p[4], p[5], p[6], p[8], p[9], p[10]])
	var det := M.m3_det(rm)
	if absf(det) < 1e-18:
		return {}
	var scale := pow(absf(det), 1.0 / 3.0) * signf(det)
	var rot := M.orthonormalize(M.m3_scale(rm, 1.0 / scale))
	var t := PackedFloat64Array([p[3] / scale, p[7] / scale, p[11] / scale])
	return {"r": rot, "t": t}


## Triangulates every unsolved track seen by >= 2 solved cameras. With
## `retry_all` also re-triangulates solved tracks (after intrinsics change).
func _triangulate_all(retry_all: bool) -> int:
	var made := 0
	for ti in range(track_ids.size()):
		if pt_ok[ti] != 0 and not retry_all:
			continue
		if _triangulate(ti, true):
			made += 1
	return made


func _triangulate(ti: int, check_angle: bool) -> bool:
	var ids := PackedInt32Array()
	for oi in (track_obs[ti] as PackedInt32Array):
		if cam_r.has(obs_frame[oi]):
			ids.append(oi)
	if ids.size() < 2:
		return false
	var a := PackedFloat64Array()
	a.resize(ids.size() * 2 * 4)
	for k in range(ids.size()):
		var oi: int = ids[k]
		var f := obs_frame[oi]
		_dlt_rows(a, k * 2, cam_r[f], cam_t[f], obs_norm[oi * 2], obs_norm[oi * 2 + 1])
	var h := M.null_vector(a, ids.size() * 2, 4)
	if absf(h[3]) < 1e-12:
		return false
	var x := PackedFloat64Array([h[0] / h[3], h[1] / h[3], h[2] / h[3]])
	# A few Gauss-Newton steps on the reprojection error.
	x = _refine_point(ids, x)
	# Depth, angle and error checks.
	var max_angle := 0.0
	var first_ray := PackedFloat64Array()
	var errs := 0
	var bad := 0
	for oi in ids:
		var f := obs_frame[oi]
		var r: PackedFloat64Array = cam_r[f]
		var t: PackedFloat64Array = cam_t[f]
		var p := project(r, t, x[0], x[1], x[2])
		if p.z <= 0.0:
			bad += 1
			continue
		if Vector2(p.x - obs_px[oi * 2], p.y - obs_px[oi * 2 + 1]).length() > TRIANGULATE_MAX_PX:
			bad += 1
		errs += 1
		# Ray direction in world space: X - C, C = -R^T t.
		var c := M.v3_scale(M.m3_vec(M.m3_t(r), t), -1.0)
		var ray := M.v3_norm(M.v3_sub(x, c))
		if first_ray.is_empty():
			first_ray = ray
		else:
			max_angle = maxf(max_angle, acos(clampf(M.v3_dot(first_ray, ray), -1.0, 1.0)))
	if bad > ids.size() / 4:
		return false
	if check_angle and rad_to_deg(max_angle) < TRIANGULATE_MIN_ANGLE_DEG:
		return false
	pts[ti * 3] = x[0]
	pts[ti * 3 + 1] = x[1]
	pts[ti * 3 + 2] = x[2]
	pt_ok[ti] = 1
	return true


func _refine_point(ids: PackedInt32Array, x0: PackedFloat64Array) -> PackedFloat64Array:
	var x := x0.duplicate()
	for it in range(5):
		var h := PackedFloat64Array()
		h.resize(9)
		var g := PackedFloat64Array()
		g.resize(3)
		for oi in ids:
			var f := obs_frame[oi]
			var r: PackedFloat64Array = cam_r[f]
			var jr := _obs_jacobian(r, cam_t[f], x[0], x[1], x[2], obs_px[oi * 2], obs_px[oi * 2 + 1])
			if jr.is_empty():
				continue
			# Point jacobian = (translation jacobian) * R.
			var ju := PackedFloat64Array([jr[5], jr[6], jr[7]])
			var jv := PackedFloat64Array([jr[11], jr[12], jr[13]])
			var pu := PackedFloat64Array([ju[0] * r[0] + ju[1] * r[3] + ju[2] * r[6], ju[0] * r[1] + ju[1] * r[4] + ju[2] * r[7], ju[0] * r[2] + ju[1] * r[5] + ju[2] * r[8]])
			var pv := PackedFloat64Array([jv[0] * r[0] + jv[1] * r[3] + jv[2] * r[6], jv[0] * r[1] + jv[1] * r[4] + jv[2] * r[7], jv[0] * r[2] + jv[1] * r[5] + jv[2] * r[8]])
			var s := sqrt(jr[0] * jr[0] + jr[1] * jr[1])
			var w := 1.0 if s <= HUBER_PX else HUBER_PX / s
			for a in range(3):
				g[a] += w * (pu[a] * jr[0] + pv[a] * jr[1])
				for b in range(3):
					h[a * 3 + b] += w * (pu[a] * pu[b] + pv[a] * pv[b])
		for a in range(3):
			h[a * 3 + a] += 1e-9 + h[a * 3 + a] * 1e-6
		var step := M.cholesky_solve(h, PackedFloat64Array([-g[0], -g[1], -g[2]]), 3)
		if step.is_empty():
			break
		x = M.v3_add(x, step)
		if M.v3_len(step) < 1e-10 * (1.0 + M.v3_len(x)):
			break
	return x


## Tripod: tracks seen by a solved camera get a direction from it.
func _tripod_directions() -> int:
	var made := 0
	for ti in range(track_ids.size()):
		if pt_ok[ti] != 0:
			continue
		var acc := PackedFloat64Array([0.0, 0.0, 0.0])
		var n := 0
		for oi in (track_obs[ti] as PackedInt32Array):
			var f := obs_frame[oi]
			if not cam_r.has(f):
				continue
			var b := M.v3_norm(PackedFloat64Array([obs_norm[oi * 2], obs_norm[oi * 2 + 1], 1.0]))
			acc = M.v3_add(acc, M.m3_vec(M.m3_t(cam_r[f]), b))
			n += 1
		if n == 0:
			continue
		var dir := M.v3_norm(acc)
		pts[ti * 3] = dir[0] * TRIPOD_DEPTH
		pts[ti * 3 + 1] = dir[1] * TRIPOD_DEPTH
		pts[ti * 3 + 2] = dir[2] * TRIPOD_DEPTH
		pt_ok[ti] = 1
		made += 1
	return made


# -------------------------------------------------------------------------
# Bundle adjustment
# -------------------------------------------------------------------------

## Levenberg-Marquardt over all solved cameras and bundles. `refine` lists
## intrinsic indices to optimise; `fixed` lists frames whose pose is held.
## Returns the final robust cost.
func _bundle(max_iterations: int, refine: PackedInt32Array, fixed: Array, fix_translation: bool) -> float:
	var cams: Array = cam_r.keys()
	cams.sort()
	var nc := cams.size()
	var cam_index: Dictionary = {}
	for i in range(nc):
		cam_index[cams[i]] = i
	var pt_index := PackedInt32Array()
	pt_index.resize(track_ids.size())
	pt_index.fill(-1)
	var np := 0
	var ob := PackedInt32Array()
	# Points need two observations in solved frames (one in tripod mode).
	for ti in range(track_ids.size()):
		if pt_ok[ti] == 0:
			continue
		var seen := 0
		for oi in (track_obs[ti] as PackedInt32Array):
			if cam_index.has(obs_frame[oi]):
				seen += 1
		if seen < (1 if fix_translation else 2):
			continue
		pt_index[ti] = np
		np += 1
		for oi in (track_obs[ti] as PackedInt32Array):
			if cam_index.has(obs_frame[oi]):
				ob.append(oi)
	var no := ob.size()
	if nc == 0 or np == 0 or no == 0:
		return 0.0
	var ni := refine.size()
	var ny := nc * 6 + ni
	# Free-variable mask over the reduced (camera + intrinsics) vector.
	var free := PackedByteArray()
	free.resize(ny)
	free.fill(1)
	for f in fixed:
		if cam_index.has(f):
			var ci: int = cam_index[f]
			for k in range(6):
				free[ci * 6 + k] = 0
	if fix_translation:
		for ci in range(nc):
			for k in range(3, 6):
				free[ci * 6 + k] = 0
	# Parameter state.
	var cr := PackedFloat64Array()
	cr.resize(nc * 9)
	var ct := PackedFloat64Array()
	ct.resize(nc * 3)
	for ci in range(nc):
		var r: PackedFloat64Array = cam_r[cams[ci]]
		var t: PackedFloat64Array = cam_t[cams[ci]]
		for k in range(9):
			cr[ci * 9 + k] = r[k]
		for k in range(3):
			ct[ci * 3 + k] = t[k]
	var px := PackedFloat64Array()
	px.resize(np * 3)
	for ti in range(track_ids.size()):
		var pi := pt_index[ti]
		if pi >= 0:
			px[pi * 3] = pts[ti * 3]
			px[pi * 3 + 1] = pts[ti * 3 + 1]
			px[pi * 3 + 2] = pts[ti * 3 + 2]
	var o_c := PackedInt32Array()
	o_c.resize(no)
	var o_p := PackedInt32Array()
	o_p.resize(no)
	var o_w := PackedFloat64Array()
	o_w.resize(no)
	for k in range(no):
		var oi: int = ob[k]
		o_c[k] = cam_index[obs_frame[oi]]
		o_p[k] = pt_index[obs_track[oi]]
		o_w[k] = track_weight[obs_track[oi]]
	var lambda := 1e-4
	var cost := _ba_cost(ob, o_c, o_p, o_w, cr, ct, px, intr)
	var ki := intr.duplicate()
	for iteration in range(max_iterations):
		if _cancelled():
			break
		var sys := _ba_linearize(ob, o_c, o_p, o_w, cr, ct, px, ki, nc, np, refine)
		var accepted := false
		for attempt in range(8):
			var step := _ba_solve(sys, lambda, nc, np, ni, free, o_c, o_p)
			if step.is_empty():
				lambda *= 10.0
				continue
			# Apply.
			var ncr := cr.duplicate()
			var nct := ct.duplicate()
			var npx := px.duplicate()
			var nki := ki.duplicate()
			var dy: PackedFloat64Array = step["y"]
			var dp: PackedFloat64Array = step["p"]
			for ci in range(nc):
				var w := PackedFloat64Array([dy[ci * 6], dy[ci * 6 + 1], dy[ci * 6 + 2]])
				var rot := M.rotation_exp(w)
				var old := PackedFloat64Array()
				old.resize(9)
				for k in range(9):
					old[k] = cr[ci * 9 + k]
				var nr := M.m3_mul(rot, old)
				for k in range(9):
					ncr[ci * 9 + k] = nr[k]
				nct[ci * 3] += dy[ci * 6 + 3]
				nct[ci * 3 + 1] += dy[ci * 6 + 4]
				nct[ci * 3 + 2] += dy[ci * 6 + 5]
			for k in range(np * 3):
				npx[k] += dp[k]
			for k in range(ni):
				nki[refine[k]] += dy[nc * 6 + k]
			nki[0] = maxf(nki[0], 1.0)
			var nc_cost := _ba_cost(ob, o_c, o_p, o_w, ncr, nct, npx, nki)
			if nc_cost < cost:
				var rel := (cost - nc_cost) / maxf(cost, 1e-12)
				cr = ncr
				ct = nct
				px = npx
				ki = nki
				cost = nc_cost
				lambda = maxf(lambda / 3.0, 1e-10)
				accepted = rel > 1e-7
				break
			lambda *= 6.0
		if not accepted:
			break
	# Write back.
	for ci in range(nc):
		var r := PackedFloat64Array()
		r.resize(9)
		for k in range(9):
			r[k] = cr[ci * 9 + k]
		cam_r[cams[ci]] = M.orthonormalize(r) if iteration_needs_orthonormal(r) else r
		cam_t[cams[ci]] = PackedFloat64Array([ct[ci * 3], ct[ci * 3 + 1], ct[ci * 3 + 2]])
	for ti in range(track_ids.size()):
		var pi := pt_index[ti]
		if pi >= 0:
			pts[ti * 3] = px[pi * 3]
			pts[ti * 3 + 1] = px[pi * 3 + 1]
			pts[ti * 3 + 2] = px[pi * 3 + 2]
	if ni > 0:
		intr = ki
		_update_normalized()
	return cost


static func iteration_needs_orthonormal(r: PackedFloat64Array) -> bool:
	var rt := M.m3_mul(r, M.m3_t(r))
	var err := absf(rt[0] - 1.0) + absf(rt[4] - 1.0) + absf(rt[8] - 1.0) + absf(rt[1]) + absf(rt[2]) + absf(rt[5])
	return err > 1e-9


func _ba_cost(ob: PackedInt32Array, o_c: PackedInt32Array, o_p: PackedInt32Array, o_w: PackedFloat64Array,
		cr: PackedFloat64Array, ct: PackedFloat64Array, px: PackedFloat64Array, ki: PackedFloat64Array) -> float:
	var cost := 0.0
	var f := ki[0]
	var fa := f * aspect
	for k in range(ob.size()):
		var oi: int = ob[k]
		var c := o_c[k] * 9
		var c3 := o_c[k] * 3
		var p := o_p[k] * 3
		var x := px[p]
		var y := px[p + 1]
		var z := px[p + 2]
		var cx := cr[c] * x + cr[c + 1] * y + cr[c + 2] * z + ct[c3]
		var cy := cr[c + 3] * x + cr[c + 4] * y + cr[c + 5] * z + ct[c3 + 1]
		var cz := cr[c + 6] * x + cr[c + 7] * y + cr[c + 8] * z + ct[c3 + 2]
		var s: float
		if cz <= 1e-9:
			s = 1e4
		else:
			var nx := cx / cz
			var ny := cy / cz
			var r2 := nx * nx + ny * ny
			var d := 1.0 + r2 * (ki[3] + r2 * (ki[4] + r2 * ki[5]))
			var du := f * nx * d + ki[1] - obs_px[oi * 2]
			var dv := fa * ny * d + ki[2] - obs_px[oi * 2 + 1]
			s = sqrt(du * du + dv * dv)
		if _cauchy:
			cost += o_w[k] * _loss_c2 * log(1.0 + s * s / _loss_c2)
		else:
			cost += o_w[k] * (s * s if s <= HUBER_PX else 2.0 * HUBER_PX * s - HUBER_PX * HUBER_PX)
	return cost


## Builds the normal-equation blocks at the current state.
func _ba_linearize(ob: PackedInt32Array, o_c: PackedInt32Array, o_p: PackedInt32Array, o_w: PackedFloat64Array,
		cr: PackedFloat64Array, ct: PackedFloat64Array, px: PackedFloat64Array, ki: PackedFloat64Array,
		nc: int, np: int, refine: PackedInt32Array) -> Dictionary:
	var ni := refine.size()
	var no := ob.size()
	var u := PackedFloat64Array()
	u.resize(nc * 36)
	var v := PackedFloat64Array()
	v.resize(np * 9)
	var w := PackedFloat64Array()
	w.resize(no * 18)
	var gc := PackedFloat64Array()
	gc.resize(nc * 6)
	var gp := PackedFloat64Array()
	gp.resize(np * 3)
	var ui := PackedFloat64Array()
	ui.resize(ni * ni)
	var wic := PackedFloat64Array()
	wic.resize(nc * ni * 6)
	var wip := PackedFloat64Array()
	wip.resize(np * ni * 3)
	var gi := PackedFloat64Array()
	gi.resize(ni)
	var jc := PackedFloat64Array()
	jc.resize(12)
	var jp := PackedFloat64Array()
	jp.resize(6)
	var jin := PackedFloat64Array()
	jin.resize(maxi(1, ni * 2))
	var f := ki[0]
	var fa := f * aspect
	var k1 := ki[3]
	var k2 := ki[4]
	var k3 := ki[5]
	for k in range(no):
		var oi: int = ob[k]
		var ci := o_c[k]
		var pi := o_p[k]
		var c := ci * 9
		var c3 := ci * 3
		var p := pi * 3
		var x := px[p]
		var y := px[p + 1]
		var z := px[p + 2]
		var rx0 := cr[c] * x + cr[c + 1] * y + cr[c + 2] * z
		var rx1 := cr[c + 3] * x + cr[c + 4] * y + cr[c + 5] * z
		var rx2 := cr[c + 6] * x + cr[c + 7] * y + cr[c + 8] * z
		var c0 := rx0 + ct[c3]
		var c1 := rx1 + ct[c3 + 1]
		var c2 := rx2 + ct[c3 + 2]
		if c2 <= 1e-9:
			continue
		var iz := 1.0 / c2
		var nx := c0 * iz
		var ny := c1 * iz
		var r2 := nx * nx + ny * ny
		var d := 1.0 + r2 * (k1 + r2 * (k2 + r2 * k3))
		var dd := k1 + r2 * (2.0 * k2 + 3.0 * k3 * r2)
		var ux := f * (d + 2.0 * nx * nx * dd)
		var uy := f * (2.0 * nx * ny * dd)
		var vx := fa * (2.0 * nx * ny * dd)
		var vy := fa * (d + 2.0 * ny * ny * dd)
		var j00 := ux * iz
		var j01 := uy * iz
		var j02 := -(ux * nx + uy * ny) * iz
		var j10 := vx * iz
		var j11 := vy * iz
		var j12 := -(vx * nx + vy * ny) * iz
		var ru := f * nx * d + ki[1] - obs_px[oi * 2]
		var rv := fa * ny * d + ki[2] - obs_px[oi * 2 + 1]
		var s := sqrt(ru * ru + rv * rv)
		var wt: float
		if _cauchy:
			wt = o_w[k] / (1.0 + s * s / _loss_c2)
		else:
			wt = o_w[k] * (1.0 if s <= HUBER_PX else HUBER_PX / s)
		# Camera block (rotation, translation).
		jc[0] = -j01 * rx2 + j02 * rx1
		jc[1] = j00 * rx2 - j02 * rx0
		jc[2] = -j00 * rx1 + j01 * rx0
		jc[3] = j00
		jc[4] = j01
		jc[5] = j02
		jc[6] = -j11 * rx2 + j12 * rx1
		jc[7] = j10 * rx2 - j12 * rx0
		jc[8] = -j10 * rx1 + j11 * rx0
		jc[9] = j10
		jc[10] = j11
		jc[11] = j12
		# Point block = translation block * R.
		jp[0] = j00 * cr[c] + j01 * cr[c + 3] + j02 * cr[c + 6]
		jp[1] = j00 * cr[c + 1] + j01 * cr[c + 4] + j02 * cr[c + 7]
		jp[2] = j00 * cr[c + 2] + j01 * cr[c + 5] + j02 * cr[c + 8]
		jp[3] = j10 * cr[c] + j11 * cr[c + 3] + j12 * cr[c + 6]
		jp[4] = j10 * cr[c + 1] + j11 * cr[c + 4] + j12 * cr[c + 7]
		jp[5] = j10 * cr[c + 2] + j11 * cr[c + 5] + j12 * cr[c + 8]
		var ub := ci * 36
		for a in range(6):
			var ja0 := jc[a]
			var ja1 := jc[6 + a]
			gc[ci * 6 + a] += wt * (ja0 * ru + ja1 * rv)
			for b in range(6):
				u[ub + a * 6 + b] += wt * (ja0 * jc[b] + ja1 * jc[6 + b])
			for b in range(3):
				w[k * 18 + a * 3 + b] = wt * (ja0 * jp[b] + ja1 * jp[3 + b])
		var vb := pi * 9
		for a in range(3):
			var pa0 := jp[a]
			var pa1 := jp[3 + a]
			gp[p + a] += wt * (pa0 * ru + pa1 * rv)
			for b in range(3):
				v[vb + a * 3 + b] += wt * (pa0 * jp[b] + pa1 * jp[3 + b])
		if ni > 0:
			for q in range(ni):
				var idx: int = refine[q]
				var du := 0.0
				var dv := 0.0
				match idx:
					0:
						du = nx * d
						dv = aspect * ny * d
					1:
						du = 1.0
					2:
						dv = 1.0
					3:
						du = f * nx * r2
						dv = fa * ny * r2
					4:
						du = f * nx * r2 * r2
						dv = fa * ny * r2 * r2
					5:
						du = f * nx * r2 * r2 * r2
						dv = fa * ny * r2 * r2 * r2
				jin[q * 2] = du
				jin[q * 2 + 1] = dv
			for q in range(ni):
				var iu := jin[q * 2]
				var iv := jin[q * 2 + 1]
				gi[q] += wt * (iu * ru + iv * rv)
				for q2 in range(ni):
					ui[q * ni + q2] += wt * (iu * jin[q2 * 2] + iv * jin[q2 * 2 + 1])
				for a in range(6):
					wic[(ci * ni + q) * 6 + a] += wt * (iu * jc[a] + iv * jc[6 + a])
				for b in range(3):
					wip[(pi * ni + q) * 3 + b] += wt * (iu * jp[b] + iv * jp[3 + b])
	return {"u": u, "v": v, "w": w, "gc": gc, "gp": gp, "ui": ui, "wic": wic, "wip": wip, "gi": gi}


## One damped Gauss-Newton step by the Schur complement and preconditioned
## conjugate gradients. Returns {"y": camera+intrinsic step, "p": point step}.
func _ba_solve(sys: Dictionary, lambda: float, nc: int, np: int, ni: int, free: PackedByteArray,
		o_c: PackedInt32Array, o_p: PackedInt32Array) -> Dictionary:
	var u: PackedFloat64Array = (sys["u"] as PackedFloat64Array).duplicate()
	var v: PackedFloat64Array = sys["v"]
	var w: PackedFloat64Array = sys["w"]
	var gc: PackedFloat64Array = sys["gc"]
	var gp: PackedFloat64Array = sys["gp"]
	var ui: PackedFloat64Array = (sys["ui"] as PackedFloat64Array).duplicate()
	var wic: PackedFloat64Array = sys["wic"]
	var wip: PackedFloat64Array = sys["wip"]
	var gi: PackedFloat64Array = sys["gi"]
	var no := o_c.size()
	var ny := nc * 6 + ni
	# Damping.
	for ci in range(nc):
		for a in range(6):
			var i := ci * 36 + a * 6 + a
			u[i] += lambda * maxf(u[i], 1e-6) + 1e-12
	for q in range(ni):
		ui[q * ni + q] += lambda * maxf(ui[q * ni + q], 1e-6) + 1e-12
	# Inverse point blocks.
	var vinv := PackedFloat64Array()
	vinv.resize(np * 9)
	for pi in range(np):
		var blk := PackedFloat64Array()
		blk.resize(9)
		for k in range(9):
			blk[k] = v[pi * 9 + k]
		for a in range(3):
			blk[a * 3 + a] += lambda * maxf(blk[a * 3 + a], 1e-6) + 1e-9
		var inv := M.m3_inverse(blk)
		if inv.is_empty():
			return {}
		for k in range(9):
			vinv[pi * 9 + k] = inv[k]
	# Reduced right-hand side: b_y - B V^-1 b_p with b = -g.
	var vbp := PackedFloat64Array()
	vbp.resize(np * 3)
	for pi in range(np):
		for a in range(3):
			var s := 0.0
			for b in range(3):
				s += vinv[pi * 9 + a * 3 + b] * (-gp[pi * 3 + b])
			vbp[pi * 3 + a] = s
	var rhs := PackedFloat64Array()
	rhs.resize(ny)
	for ci in range(nc):
		for a in range(6):
			rhs[ci * 6 + a] = -gc[ci * 6 + a]
	for q in range(ni):
		rhs[nc * 6 + q] = -gi[q]
	for k in range(no):
		var ci := o_c[k]
		var pi := o_p[k]
		for a in range(6):
			var s := 0.0
			for b in range(3):
				s += w[k * 18 + a * 3 + b] * vbp[pi * 3 + b]
			rhs[ci * 6 + a] -= s
	for pi in range(np):
		for q in range(ni):
			var s := 0.0
			for b in range(3):
				s += wip[(pi * ni + q) * 3 + b] * vbp[pi * 3 + b]
			rhs[nc * 6 + q] -= s
	for i in range(ny):
		if free[i] == 0:
			rhs[i] = 0.0
	# Block-Jacobi preconditioner from the exact diagonal blocks of S.
	var sdiag := u.duplicate()
	for k in range(no):
		var ci := o_c[k]
		var pi := o_p[k]
		# S_cc -= W V^-1 W^T
		var wv := PackedFloat64Array()
		wv.resize(18)
		for a in range(6):
			for b in range(3):
				var s := 0.0
				for e in range(3):
					s += w[k * 18 + a * 3 + e] * vinv[pi * 9 + e * 3 + b]
				wv[a * 3 + b] = s
		for a in range(6):
			for b in range(6):
				var s2 := 0.0
				for e in range(3):
					s2 += wv[a * 3 + e] * w[k * 18 + b * 3 + e]
				sdiag[ci * 36 + a * 6 + b] -= s2
	var pinv := PackedFloat64Array()
	pinv.resize(nc * 36)
	for ci in range(nc):
		var blk := PackedFloat64Array()
		blk.resize(36)
		for k in range(36):
			blk[k] = sdiag[ci * 36 + k]
		for a in range(6):
			if free[ci * 6 + a] == 0:
				for b in range(6):
					blk[a * 6 + b] = 0.0
					blk[b * 6 + a] = 0.0
				blk[a * 6 + a] = 1.0
			blk[a * 6 + a] += 1e-12
		var inv := M.spd_inverse(blk, 6)
		if inv.is_empty():
			# Fall back to the undamped diagonal.
			inv.resize(36)
			for a in range(6):
				inv[a * 6 + a] = 1.0 / maxf(blk[a * 6 + a], 1e-12)
		for k in range(36):
			pinv[ci * 36 + k] = inv[k]
	var piinv := PackedFloat64Array()
	if ni > 0:
		var sii := ui.duplicate()
		for pi in range(np):
			for q in range(ni):
				for q2 in range(ni):
					var s := 0.0
					for a in range(3):
						for b in range(3):
							s += wip[(pi * ni + q) * 3 + a] * vinv[pi * 9 + a * 3 + b] * wip[(pi * ni + q2) * 3 + b]
					sii[q * ni + q2] -= s
		piinv = M.spd_inverse(sii, ni)
		if piinv.is_empty():
			piinv.resize(ni * ni)
			for q in range(ni):
				piinv[q * ni + q] = 1.0 / maxf(ui[q * ni + q], 1e-12)
	# PCG.
	var x := PackedFloat64Array()
	x.resize(ny)
	var r := rhs.duplicate()
	var z := _precondition(r, pinv, piinv, nc, ni, free)
	var pvec := z.duplicate()
	var rz := _dot(r, z)
	var bnorm := sqrt(_dot(rhs, rhs))
	if bnorm < 1e-300:
		return {"y": x, "p": _back_substitute(x, vinv, vbp, w, wip, o_c, o_p, np, ni, nc)}
	var max_iter := mini(200, maxi(25, ny))
	for it in range(max_iter):
		var ap := _schur_mul(pvec, u, ui, vinv, w, wic, wip, o_c, o_p, nc, np, ni, free)
		var pap := _dot(pvec, ap)
		if pap <= 0.0 or is_nan(pap):
			break
		var alpha := rz / pap
		for i in range(ny):
			x[i] += alpha * pvec[i]
			r[i] -= alpha * ap[i]
		if sqrt(_dot(r, r)) < 1e-4 * bnorm:
			break
		z = _precondition(r, pinv, piinv, nc, ni, free)
		var rz_new := _dot(r, z)
		var beta := rz_new / rz
		rz = rz_new
		for i in range(ny):
			pvec[i] = z[i] + beta * pvec[i]
	for i in range(ny):
		if free[i] == 0:
			x[i] = 0.0
	return {"y": x, "p": _back_substitute(x, vinv, vbp, w, wip, o_c, o_p, np, ni, nc)}


func _back_substitute(y: PackedFloat64Array, vinv: PackedFloat64Array, vbp: PackedFloat64Array, w: PackedFloat64Array,
		wip: PackedFloat64Array, o_c: PackedInt32Array, o_p: PackedInt32Array, np: int, ni: int, nc: int) -> PackedFloat64Array:
	# dp = V^-1 (b_p - W^T dy_c - W_ip^T dy_i) = vbp - V^-1 (W^T dy_c + W_ip^T dy_i)
	var acc := PackedFloat64Array()
	acc.resize(np * 3)
	for k in range(o_c.size()):
		var ci := o_c[k]
		var pi := o_p[k]
		for b in range(3):
			var s := 0.0
			for a in range(6):
				s += w[k * 18 + a * 3 + b] * y[ci * 6 + a]
			acc[pi * 3 + b] += s
	if ni > 0:
		for pi in range(np):
			for b in range(3):
				var s2 := 0.0
				for q in range(ni):
					s2 += wip[(pi * ni + q) * 3 + b] * y[nc * 6 + q]
				acc[pi * 3 + b] += s2
	var out := PackedFloat64Array()
	out.resize(np * 3)
	for pi in range(np):
		for a in range(3):
			var s3 := 0.0
			for b in range(3):
				s3 += vinv[pi * 9 + a * 3 + b] * acc[pi * 3 + b]
			out[pi * 3 + a] = vbp[pi * 3 + a] - s3
	return out


## S y without forming S.
func _schur_mul(y: PackedFloat64Array, u: PackedFloat64Array, ui: PackedFloat64Array, vinv: PackedFloat64Array,
		w: PackedFloat64Array, wic: PackedFloat64Array, wip: PackedFloat64Array,
		o_c: PackedInt32Array, o_p: PackedInt32Array, nc: int, np: int, ni: int, free: PackedByteArray) -> PackedFloat64Array:
	var ny := nc * 6 + ni
	var out := PackedFloat64Array()
	out.resize(ny)
	# A y
	for ci in range(nc):
		var b0 := ci * 36
		var y0 := ci * 6
		for a in range(6):
			var s := 0.0
			for b in range(6):
				s += u[b0 + a * 6 + b] * y[y0 + b]
			out[y0 + a] = s
	if ni > 0:
		for q in range(ni):
			var s2 := 0.0
			for q2 in range(ni):
				s2 += ui[q * ni + q2] * y[nc * 6 + q2]
			out[nc * 6 + q] = s2
		for ci in range(nc):
			for q in range(ni):
				var s3 := 0.0
				for a in range(6):
					s3 += wic[(ci * ni + q) * 6 + a] * y[ci * 6 + a]
				out[nc * 6 + q] += s3
				for a in range(6):
					out[ci * 6 + a] += wic[(ci * ni + q) * 6 + a] * y[nc * 6 + q]
	# - B V^-1 B^T y
	var z := PackedFloat64Array()
	z.resize(np * 3)
	for k in range(o_c.size()):
		var ci := o_c[k]
		var pi := o_p[k]
		var kb := k * 18
		var yb := ci * 6
		for b in range(3):
			z[pi * 3 + b] += w[kb + b] * y[yb] + w[kb + 3 + b] * y[yb + 1] + w[kb + 6 + b] * y[yb + 2] \
				+ w[kb + 9 + b] * y[yb + 3] + w[kb + 12 + b] * y[yb + 4] + w[kb + 15 + b] * y[yb + 5]
	if ni > 0:
		for pi in range(np):
			for b in range(3):
				var s4 := 0.0
				for q in range(ni):
					s4 += wip[(pi * ni + q) * 3 + b] * y[nc * 6 + q]
				z[pi * 3 + b] += s4
	var q3 := PackedFloat64Array()
	q3.resize(np * 3)
	for pi in range(np):
		var vb := pi * 9
		var zb := pi * 3
		q3[zb] = vinv[vb] * z[zb] + vinv[vb + 1] * z[zb + 1] + vinv[vb + 2] * z[zb + 2]
		q3[zb + 1] = vinv[vb + 3] * z[zb] + vinv[vb + 4] * z[zb + 1] + vinv[vb + 5] * z[zb + 2]
		q3[zb + 2] = vinv[vb + 6] * z[zb] + vinv[vb + 7] * z[zb + 1] + vinv[vb + 8] * z[zb + 2]
	for k in range(o_c.size()):
		var ci := o_c[k]
		var pi := o_p[k]
		var kb := k * 18
		var qb := pi * 3
		for a in range(6):
			out[ci * 6 + a] -= w[kb + a * 3] * q3[qb] + w[kb + a * 3 + 1] * q3[qb + 1] + w[kb + a * 3 + 2] * q3[qb + 2]
	if ni > 0:
		for pi in range(np):
			for q in range(ni):
				out[nc * 6 + q] -= wip[(pi * ni + q) * 3] * q3[pi * 3] + wip[(pi * ni + q) * 3 + 1] * q3[pi * 3 + 1] + wip[(pi * ni + q) * 3 + 2] * q3[pi * 3 + 2]
	for i in range(ny):
		if free[i] == 0:
			out[i] = y[i]
	return out


func _precondition(r: PackedFloat64Array, pinv: PackedFloat64Array, piinv: PackedFloat64Array, nc: int, ni: int, free: PackedByteArray) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(r.size())
	for ci in range(nc):
		for a in range(6):
			var s := 0.0
			for b in range(6):
				s += pinv[ci * 36 + a * 6 + b] * r[ci * 6 + b]
			out[ci * 6 + a] = s
	for q in range(ni):
		var s2 := 0.0
		for q2 in range(ni):
			s2 += piinv[q * ni + q2] * r[nc * 6 + q2]
		out[nc * 6 + q] = s2
	for i in range(r.size()):
		if free[i] == 0:
			out[i] = 0.0
	return out


static func _dot(a: PackedFloat64Array, b: PackedFloat64Array) -> float:
	var s := 0.0
	for i in range(a.size()):
		s += a[i] * b[i]
	return s


# -------------------------------------------------------------------------
# Result
# -------------------------------------------------------------------------

## track id -> markers the solve left out.
func _rejected_report() -> Dictionary:
	var out: Dictionary = {}
	for ti in _rejected_per_track.keys():
		out[track_ids[int(ti)]] = int(_rejected_per_track[ti])
	return out


func _result(a: int, b: int) -> Dictionary:
	var cameras: Dictionary = {}
	for f in cam_r.keys():
		cameras[int(f)] = {"r": cam_r[f], "t": cam_t[f]}
	var bundles: Dictionary = {}
	var track_errors: Dictionary = {}
	var frame_sum: Dictionary = {}
	var frame_count: Dictionary = {}
	var total := 0.0
	var count := 0
	for ti in range(track_ids.size()):
		if pt_ok[ti] == 0:
			continue
		var tsum := 0.0
		var tn := 0
		for oi in (track_obs[ti] as PackedInt32Array):
			var e := _obs_error(oi)
			if e < 0.0:
				continue
			tsum += e * e
			tn += 1
			var f := obs_frame[oi]
			frame_sum[f] = float(frame_sum.get(f, 0.0)) + e * e
			frame_count[f] = int(frame_count.get(f, 0)) + 1
		if tn == 0:
			continue
		bundles[track_ids[ti]] = PackedFloat64Array([pts[ti * 3], pts[ti * 3 + 1], pts[ti * 3 + 2]])
		track_errors[track_ids[ti]] = sqrt(tsum / tn)
		total += tsum
		count += tn
	var frame_errors: Dictionary = {}
	for f in frame_sum.keys():
		frame_errors[f] = sqrt(float(frame_sum[f]) / maxi(1, int(frame_count[f])))
	return {
		"ok": not cameras.is_empty() and not bundles.is_empty(),
		"error": "" if not bundles.is_empty() else "No track could be reconstructed.",
		"cameras": cameras,
		"bundles": bundles,
		"average_error": sqrt(total / count) if count > 0 else 0.0,
		"track_errors": track_errors,
		"frame_errors": frame_errors,
		"intrinsics": {"focal": intr[0], "cx": intr[1], "cy": intr[2], "k1": intr[3], "k2": intr[4], "k3": intr[5], "aspect": aspect},
		"keyframe_a": a,
		"keyframe_b": b,
		"tripod": tripod,
		"rejected": _rejected_report(),
		"solved_frames": cameras.size(),
		"total_frames": frames.size(),
		"log": log_lines.duplicate(),
	}
