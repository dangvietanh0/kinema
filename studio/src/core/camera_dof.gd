extends RefCounted
## Depth of field for document cameras, from the thin-lens model.
##
## A camera stores whether DOF is on, the focus distance (or an object to
## focus on), and the aperture as an f-number. The lens focal length is not a
## separate setting: it follows from the camera's vertical field of view on a
## full-frame sensor (24 mm tall), so zooming changes depth of field the way a
## real lens does.
##
## Thin lens, all lengths in millimetres:
##   f  = 12 / tan(fov / 2)                       focal length
##   H  = f² / (N·c) + f                          hyperfocal distance
##   Dn = s (H − f) / (H + s − 2f)                near limit of acceptable focus
##   Df = s (H − f) / (H − s)       (s < H)       far limit (∞ when s ≥ H)
##   b(d) = f² / (N (s − f)) · |d − s| / d       blur-circle diameter at d
## with s the focus distance, N the f-number and c = 0.03 mm the full-frame
## circle of confusion.
##
## Godot's practical DOF blurs linearly between a begin and an end distance
## up to a maximum radius. The far ramp starts at Df and ends at 4s, where the
## real blur reaches 3/4 of its value at infinity; the near ramp starts at Dn
## and is full at s/2, where the real blur equals the far limit. The maximum
## radius is the blur at infinity, b∞ = f² / (N (s − f)), as a fraction of the
## frame height in pixels, so a 4K export and a 720p viewport show the same
## picture.

const SENSOR_HEIGHT_MM := 24.0
const COC_MM := 0.03
const MIN_FSTOP := 0.95
const MAX_FSTOP := 32.0
const MIN_FOCUS_M := 0.05
const MAX_FOCUS_M := 10000.0
## Godot's bokeh radius is dof_blur_amount × 64 px; keep the cost bounded.
const MAX_BLUR_AMOUNT := 1.0
const DEFAULTS := {
	"dof_enabled": false,
	"dof_focus_distance": 3.0,
	"dof_fstop": 2.8,
	"dof_focus_target": "",
}


static func focal_length_mm(fov_degrees: float) -> float:
	var half := deg_to_rad(clampf(fov_degrees, 1.0, 179.0)) * 0.5
	return (SENSOR_HEIGHT_MM * 0.5) / tan(half)


static func hyperfocal_mm(focal_mm: float, fstop: float, coc_mm: float = COC_MM) -> float:
	return focal_mm * focal_mm / (maxf(fstop, MIN_FSTOP) * coc_mm) + focal_mm


## Near and far limits of acceptable sharpness, in metres. `far` is INF when
## the focus distance is at or beyond the hyperfocal distance.
static func focus_limits(focus_m: float, fstop: float, fov_degrees: float, coc_mm: float = COC_MM) -> Dictionary:
	var f := focal_length_mm(fov_degrees)
	var s := maxf(focus_m, MIN_FOCUS_M) * 1000.0
	s = maxf(s, f * 1.001)
	var h := hyperfocal_mm(f, fstop, coc_mm)
	var near := s * (h - f) / (h + s - 2.0 * f)
	var far := INF
	if s < h:
		far = s * (h - f) / (h - s)
	return {
		"near": near / 1000.0,
		"far": far / 1000.0 if far != INF else INF,
		"hyperfocal": h / 1000.0,
		"focal_mm": f,
	}


## Blur-circle diameter on the sensor (mm) for a point at `distance_m`.
static func blur_mm(distance_m: float, focus_m: float, fstop: float, fov_degrees: float) -> float:
	var f := focal_length_mm(fov_degrees)
	var s := maxf(maxf(focus_m, MIN_FOCUS_M) * 1000.0, f * 1.001)
	var d := maxf(distance_m * 1000.0, 1.0)
	return f * f / (maxf(fstop, MIN_FSTOP) * (s - f)) * absf(d - s) / d


## The camera's focus distance in metres: the focus object's depth along the
## view axis when one is set and still exists, else the stored distance.
static func focus_distance(obj: Dictionary, camera_xform: Transform3D, doc) -> float:
	var target := str(obj.get("dof_focus_target", ""))
	if target != "" and doc != null and doc.nodes.has(target):
		var node := doc.nodes.get(target) as Node3D
		if node != null and is_instance_valid(node) and node.is_inside_tree():
			var forward := -camera_xform.basis.z.normalized()
			var depth := (node.global_position - camera_xform.origin).dot(forward)
			if depth > MIN_FOCUS_M:
				return clampf(depth, MIN_FOCUS_M, MAX_FOCUS_M)
	return clampf(float(obj.get("dof_focus_distance", 3.0)), MIN_FOCUS_M, MAX_FOCUS_M)


## Practical camera attributes reproducing the thin-lens blur for a frame
## `frame_height_px` tall, or null when DOF is off for this camera.
static func attributes_for(obj: Dictionary, camera_xform: Transform3D, fov_degrees: float,
		frame_height_px: float, doc = null) -> CameraAttributesPractical:
	if obj.is_empty() or not bool(obj.get("dof_enabled", false)):
		return null
	var fstop := clampf(float(obj.get("dof_fstop", 2.8)), MIN_FSTOP, MAX_FSTOP)
	var s := focus_distance(obj, camera_xform, doc)
	var params := practical_params(s, fstop, fov_degrees, frame_height_px)
	var attrs := CameraAttributesPractical.new()
	attrs.dof_blur_far_enabled = bool(params["far_enabled"])
	attrs.dof_blur_far_distance = float(params["far_distance"])
	attrs.dof_blur_far_transition = float(params["far_transition"])
	attrs.dof_blur_near_enabled = bool(params["near_enabled"])
	attrs.dof_blur_near_distance = float(params["near_distance"])
	attrs.dof_blur_near_transition = float(params["near_transition"])
	attrs.dof_blur_amount = float(params["amount"])
	return attrs


## The numbers behind attributes_for(), exposed for tests and the inspector.
static func practical_params(focus_m: float, fstop: float, fov_degrees: float, frame_height_px: float) -> Dictionary:
	var limits := focus_limits(focus_m, fstop, fov_degrees)
	var f: float = limits["focal_mm"]
	var s_mm := maxf(maxf(focus_m, MIN_FOCUS_M) * 1000.0, f * 1.001)
	var b_inf := f * f / (maxf(fstop, MIN_FSTOP) * (s_mm - f))
	var radius_px := 0.5 * b_inf / SENSOR_HEIGHT_MM * maxf(frame_height_px, 1.0)
	var amount := clampf(radius_px / 64.0, 0.0, MAX_BLUR_AMOUNT)
	var far_m: float = limits["far"]
	var near_m: float = limits["near"]
	var far_enabled := far_m != INF and amount > 0.0005
	var far_end := 4.0 * focus_m
	var near_full := 0.5 * focus_m
	return {
		"far_enabled": far_enabled,
		"far_distance": far_m if far_enabled else 0.0,
		"far_transition": maxf(far_end - far_m, 0.01) if far_enabled else 0.0,
		"near_enabled": amount > 0.0005 and near_m > near_full + 0.001,
		"near_distance": near_m,
		"near_transition": maxf(near_m - near_full, 0.01),
		"amount": amount,
		"radius_px": radius_px,
		"near": near_m,
		"far": far_m,
		"focal_mm": f,
	}


## Normalised DOF fields for a camera record (load/defaults).
static func normalize(raw: Dictionary, obj: Dictionary) -> void:
	obj["dof_enabled"] = bool(raw.get("dof_enabled", DEFAULTS["dof_enabled"]))
	obj["dof_focus_distance"] = clampf(float(raw.get("dof_focus_distance", DEFAULTS["dof_focus_distance"])), MIN_FOCUS_M, MAX_FOCUS_M)
	obj["dof_fstop"] = clampf(float(raw.get("dof_fstop", DEFAULTS["dof_fstop"])), MIN_FSTOP, MAX_FSTOP)
	obj["dof_focus_target"] = str(raw.get("dof_focus_target", DEFAULTS["dof_focus_target"]))
