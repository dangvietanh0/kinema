extends RefCounted
## Curve-family math shared by the compact sheet, saved graphs and the speed graph.
##
## Every family maps t in [0,1] to a finite scalar with f(0) = 0 and
## f(1) = 1. Bounce, elastic, back and spring intentionally leave [0,1] in the
## middle of the curve and accept editable parameters.

const FAMILY_LABELS := {
	"bounce_out": "Bounce",
	"bounce_in": "Bounce",
	"bounce_in_out": "Bounce",
	"elastic_out": "Elastic",
	"elastic_in": "Elastic",
	"elastic_in_out": "Elastic",
	"back_out": "Back",
	"back_in": "Back",
	"back_in_out": "Back",
	"spring": "Spring",
	"sine_in": "Sine",
	"sine_out": "Sine",
	"sine_in_out": "Sine",
	"expo_in": "Expo",
	"expo_out": "Expo",
	"expo_in_out": "Expo",
}

const PARAM_DEFS := {
	"bounce": [
		{"key": "bounces", "axis": "B", "label": "Bounces", "default": 4.0, "min": 1.0, "max": 8.0, "step": 1.0, "integer": true},
		{"key": "bounciness", "axis": "R", "label": "Bounce", "default": 0.5, "min": 0.15, "max": 0.92, "step": 0.05},
	],
	"elastic": [
		{"key": "amplitude", "axis": "A", "label": "Amp", "default": 1.0, "min": 1.0, "max": 3.0, "step": 0.05},
		{"key": "period", "axis": "P", "label": "Period", "default": 0.3, "min": 0.1, "max": 1.0, "step": 0.02},
		{"key": "damping", "axis": "D", "label": "Decay", "default": 10.0, "min": 2.0, "max": 20.0, "step": 0.5},
	],
	"spring": [
		{"key": "damping", "axis": "D", "label": "Damp", "default": 6.0, "min": 1.0, "max": 16.0, "step": 0.25},
		{"key": "frequency", "axis": "F", "label": "Freq", "default": 5.0, "min": 1.0, "max": 12.0, "step": 0.25},
		{"key": "velocity", "axis": "V", "label": "Kick", "default": 0.0, "min": -2.0, "max": 2.0, "step": 0.1},
	],
	"back": [
		{"key": "overshoot", "axis": "O", "label": "Overshoot", "default": 1.70158, "min": 0.0, "max": 4.0, "step": 0.05},
	],
	"expo": [
		{"key": "power", "axis": "P", "label": "Power", "default": 10.0, "min": 4.0, "max": 16.0, "step": 0.5},
	],
}

const DIRECTION_BASES := ["bounce", "elastic", "back", "sine", "expo"]
const DIRECTION_IDS := ["out", "in", "in_out"]
const DIRECTION_LABELS := {"out": "Out", "in": "In", "in_out": "In-Out"}

static var SPEED_CURVES: Dictionary = {}


static func _static_init() -> void:
	SPEED_CURVES = {
		"bounce_out": func(t: float) -> float: return _bounce_out(t),
		"bounce_in": func(t: float) -> float: return _bounce_in(t),
		"bounce_in_out": func(t: float) -> float: return _bounce_in_out(t),
		"elastic_out": func(t: float) -> float: return _elastic_out(t),
		"elastic_in": func(t: float) -> float: return _elastic_in(t),
		"elastic_in_out": func(t: float) -> float: return _elastic_in_out(t),
		"back_out": func(t: float) -> float: return _back_out(t),
		"back_in": func(t: float) -> float: return _back_in(t),
		"back_in_out": func(t: float) -> float: return _back_in_out(t),
		"spring": func(t: float) -> float: return _spring(t),
		"sine_in": func(t: float) -> float: return _sine_in(t),
		"sine_out": func(t: float) -> float: return _sine_out(t),
		"sine_in_out": func(t: float) -> float: return _sine_in_out(t),
		"expo_in": func(t: float) -> float: return _expo_in(t),
		"expo_out": func(t: float) -> float: return _expo_out(t),
		"expo_in_out": func(t: float) -> float: return _expo_in_out(t),
	}


static func family_ids() -> PackedStringArray:
	return PackedStringArray(SPEED_CURVES.keys())


static func family_label(id: String) -> String:
	return str(FAMILY_LABELS.get(id, ""))


static func base_family(id: String) -> String:
	if id == "spring":
		return "spring"
	for base in DIRECTION_BASES:
		if id == base or id.begins_with(base + "_"):
			return base
	return ""


static func direction_of(id: String) -> String:
	if id.ends_with("_in_out"):
		return "in_out"
	if id.ends_with("_in"):
		return "in"
	if id.ends_with("_out"):
		return "out"
	return ""


static func supports_directions(id: String) -> bool:
	return base_family(id) in DIRECTION_BASES


static func variant_id(base: String, direction: String) -> String:
	if base == "spring":
		return "spring"
	if base in DIRECTION_BASES and direction in DIRECTION_IDS:
		return "%s_%s" % [base, direction]
	return base


static func param_defs(id: String) -> Array:
	var base := base_family(id)
	if base == "" or not PARAM_DEFS.has(base):
		return []
	return (PARAM_DEFS[base] as Array).duplicate(true)


static func default_params(id: String) -> Dictionary:
	var out := {}
	for def in param_defs(id):
		out[str(def["key"])] = float(def["default"])
	return out


static func sanitize_params(id: String, raw: Variant) -> Dictionary:
	var defs := param_defs(id)
	if defs.is_empty() or not (raw is Dictionary):
		return {}
	var src := raw as Dictionary
	var out := {}
	for def in defs:
		var key := str(def["key"])
		var fallback := float(def["default"])
		var value := fallback
		if src.has(key):
			var candidate: Variant = src[key]
			if candidate is float or candidate is int:
				var num := float(candidate)
				if is_finite(num):
					value = num
		value = clampf(value, float(def["min"]), float(def["max"]))
		if bool(def.get("integer", false)):
			value = float(roundi(value))
		out[key] = value
	return out


static func has_custom_params(id: String, params: Variant) -> bool:
	if not (params is Dictionary):
		return false
	var clean := sanitize_params(id, params)
	var defaults := default_params(id)
	for key in defaults.keys():
		if absf(float(clean.get(key, defaults[key])) - float(defaults[key])) > 0.0001:
			return true
	return false


static func evaluate(id: String, t: float, params: Variant = {}) -> float:
	## Clamp the input, keep exact endpoints and return 0 for an unknown id.
	var clamped := clampf(t, 0.0, 1.0)
	if clamped <= 0.0:
		return 0.0
	if clamped >= 1.0:
		return 1.0
	var value := 0.0
	if params is Dictionary and not (params as Dictionary).is_empty():
		var clean := sanitize_params(id, params)
		if not clean.is_empty():
			value = _evaluate_parametric(id, clamped, clean)
			if is_nan(value) or is_inf(value):
				return 0.0
			return value
	var curve: Callable = SPEED_CURVES.get(id, Callable())
	if not curve.is_valid():
		return 0.0
	value = curve.call(clamped)
	if is_nan(value) or is_inf(value):
		return 0.0
	return value


static func _evaluate_parametric(id: String, t: float, params: Dictionary) -> float:
	var base := base_family(id)
	var dir := direction_of(id)
	match base:
		"bounce":
			var bounces := int(roundi(float(params.get("bounces", 4.0))))
			var bounciness := float(params.get("bounciness", 0.5))
			match dir:
				"in":
					return 1.0 - _bounce_out_param(1.0 - t, bounces, bounciness)
				"in_out":
					if t < 0.5:
						return (1.0 - _bounce_out_param(1.0 - 2.0 * t, bounces, bounciness)) * 0.5
					return (1.0 + _bounce_out_param(2.0 * t - 1.0, bounces, bounciness)) * 0.5
				_:
					return _bounce_out_param(t, bounces, bounciness)
		"elastic":
			var amp := float(params.get("amplitude", 1.0))
			var period := float(params.get("period", 0.3))
			var damping := float(params.get("damping", 10.0))
			match dir:
				"in":
					return 1.0 - _elastic_out_param(1.0 - t, amp, period, damping)
				"in_out":
					if t < 0.5:
						return (1.0 - _elastic_out_param(1.0 - 2.0 * t, amp, period, damping)) * 0.5
					return (1.0 + _elastic_out_param(2.0 * t - 1.0, amp, period, damping)) * 0.5
				_:
					return _elastic_out_param(t, amp, period, damping)
		"spring":
			return _spring_param(
				t,
				float(params.get("damping", 6.0)),
				float(params.get("frequency", 5.0)),
				float(params.get("velocity", 0.0))
			)
		"back":
			var c1 := float(params.get("overshoot", 1.70158))
			match dir:
				"in":
					return _back_in_param(t, c1)
				"in_out":
					return _back_in_out_param(t, c1)
				_:
					return _back_out_param(t, c1)
		"expo":
			var power := float(params.get("power", 10.0))
			match dir:
				"in":
					return _expo_in_param(t, power)
				"in_out":
					return _expo_in_out_param(t, power)
				_:
					return _expo_out_param(t, power)
	var curve: Callable = SPEED_CURVES.get(id, Callable())
	return float(curve.call(t)) if curve.is_valid() else 0.0


static func cubic_ease(t: float, x1: float, y1: float, x2: float, y2: float) -> float:
	## The cubic Bézier through (0,0), (x1,y1), (x2,y2), (1,1) read as y(x):
	## solve x(s) = t for the curve parameter, then evaluate y(s). x handles
	## are clamped to [0,1], which makes x(s) monotone non-decreasing, so the
	## curve is a function of time and the solution is unique. y handles keep
	## real overshoot.
	var target := clampf(t, 0.0, 1.0)
	if target <= 0.0:
		return 0.0
	if target >= 1.0:
		return 1.0
	x1 = clampf(x1, 0.0, 1.0)
	x2 = clampf(x2, 0.0, 1.0)
	y1 = clampf(y1, -2.0, 3.0)
	y2 = clampf(y2, -2.0, 3.0)
	return _cubic_bezier(cubic_solve_x(target, x1, x2), y1, y2)


static func cubic_solve_x(x: float, x1: float, x2: float) -> float:
	## Curve parameter s in [0,1] with x(s) = x, for x control points in [0,1].
	## Safeguarded Newton: each Newton step is kept only if it stays inside
	## the current bracket [lo, hi] (which always contains the root, because
	## x(s) is monotone); otherwise the step bisects. Converges quadratically
	## near the root, never diverges, and reaches 1e-12 in a handful of steps.
	var target := clampf(x, 0.0, 1.0)
	if target <= 0.0:
		return 0.0
	if target >= 1.0:
		return 1.0
	# Power basis: x(s) = ((a s + b) s + c) s.
	var c := 3.0 * x1
	var b := 3.0 * (x2 - x1) - c
	var a := 1.0 - c - b
	var lo := 0.0
	var hi := 1.0
	var s := target
	for _i in range(48):
		var fx := ((a * s + b) * s + c) * s - target
		if absf(fx) <= 1e-12:
			return s
		if fx < 0.0:
			lo = s
		else:
			hi = s
		var d := (3.0 * a * s + 2.0 * b) * s + c
		var next := -1.0
		if absf(d) > 1e-12:
			next = s - fx / d
		if not (next > lo and next < hi):
			next = 0.5 * (lo + hi)
		s = next
		if hi - lo <= 1e-14:
			break
	return s


static func cubic_ease_slope(t: float, x1: float, y1: float, x2: float, y2: float) -> float:
	## dy/dx of the eased curve at t, analytically: y'(s) / x'(s). Where x'(s)
	## vanishes (a handle lying on the time axis at an endpoint) the slope is
	## the limit of the derivative ratio, taken one step inside the segment.
	x1 = clampf(x1, 0.0, 1.0)
	x2 = clampf(x2, 0.0, 1.0)
	y1 = clampf(y1, -2.0, 3.0)
	y2 = clampf(y2, -2.0, 3.0)
	var s := cubic_solve_x(clampf(t, 0.0, 1.0), x1, x2)
	var dx := _cubic_bezier_derivative(s, x1, x2)
	if absf(dx) < 1e-9:
		s = clampf(s, 1e-4, 1.0 - 1e-4)
		dx = _cubic_bezier_derivative(s, x1, x2)
		if absf(dx) < 1e-12:
			return 0.0
	return _cubic_bezier_derivative(s, y1, y2) / dx


static func cubic_points(x1: float, y1: float, x2: float, y2: float, count: int = 64) -> PackedVector2Array:
	## The exact Bézier, sampled by curve parameter: points (x(s), y(s)). Steep
	## parts get as many points as flat ones, unlike sampling y at even x.
	x1 = clampf(x1, 0.0, 1.0)
	x2 = clampf(x2, 0.0, 1.0)
	y1 = clampf(y1, -2.0, 3.0)
	y2 = clampf(y2, -2.0, 3.0)
	var n := maxi(count, 2)
	var out := PackedVector2Array()
	out.resize(n)
	for i in range(n):
		var u := float(i) / float(n - 1)
		out[i] = Vector2(_cubic_bezier(u, x1, x2), _cubic_bezier(u, y1, y2))
	return out


static func _cubic_bezier(s: float, a: float, b: float) -> float:
	var inv := 1.0 - s
	return 3.0 * inv * inv * s * a + 3.0 * inv * s * s * b + s * s * s


static func _cubic_bezier_derivative(s: float, a: float, b: float) -> float:
	var inv := 1.0 - s
	return 3.0 * inv * inv * a + 6.0 * inv * s * (b - a) + 3.0 * s * s * (1.0 - b)


## Rotation from q0 towards q1 by an eased fraction along the shortest arc.
## The fraction may leave [0,1] (back, elastic, overshooting handles): the
## rotation then continues past q1 or before q0 about the same axis, at the
## same angular rate, which plain slerp clamping cannot do. The angle comes
## from atan2, which stays accurate for tiny and near-half-turn rotations
## where acos(w) loses precision.
static func eased_rotation(q0: Quaternion, q1: Quaternion, fraction: float) -> Quaternion:
	var a := q0.normalized()
	var b := q1.normalized()
	var delta := (b * a.inverse()).normalized()
	if delta.w < 0.0:
		delta = -delta
	var v := Vector3(delta.x, delta.y, delta.z)
	var sin_half := v.length()
	if sin_half < 1e-9:
		return a.slerp(b, clampf(fraction, 0.0, 1.0)) if fraction != 0.0 else a
	var angle := 2.0 * atan2(sin_half, delta.w)
	return (Quaternion(v / sin_half, angle * fraction) * a).normalized()


## Damped oscillators (elastic, spring) do not land exactly on 1 at t = 1, so
## the value would jump on the last frame. Remove the residual with a
## smoothstep weight: w(0) = w'(0) = w'(1) = 0 and w(1) = 1, so the curve
## starts and ends exactly where it should and keeps its own slopes there.
static func _settle(value: float, t: float, residual: float) -> float:
	var w := t * t * (3.0 - 2.0 * t)
	return value - residual * w


static func _bounce_out(t: float) -> float:
	var x := t
	if x < 1.0 / 2.75:
		return 7.5625 * x * x
	if x < 2.0 / 2.75:
		x -= 1.5 / 2.75
		return 7.5625 * x * x + 0.75
	if x < 2.5 / 2.75:
		x -= 2.25 / 2.75
		return 7.5625 * x * x + 0.9375
	x -= 2.625 / 2.75
	return 7.5625 * x * x + 0.984375


static func _bounce_out_param(t: float, bounces: int, bounciness: float) -> float:
	var n := clampi(bounces, 1, 8)
	var e := clampf(bounciness, 0.15, 0.92)
	if n == 4 and absf(e - 0.5) < 0.0001:
		return _bounce_out(t)
	if n == 1:
		return t * t
	var total := 1.0
	for k in range(1, n):
		total += 2.0 * pow(e, float(k))
	var x := t * total
	if x < 1.0:
		return x * x
	var cursor := 1.0
	for k in range(1, n):
		var width := 2.0 * pow(e, float(k))
		var half := width * 0.5
		if x <= cursor + width or k == n - 1:
			var dx := (x - (cursor + half)) / maxf(0.000001, half)
			var height := pow(e, float(2 * k))
			return clampf(1.0 - height * (1.0 - dx * dx), 0.0, 1.0)
		cursor += width
	return 1.0


static func _bounce_in(t: float) -> float:
	return 1.0 - _bounce_out(1.0 - t)


static func _bounce_in_out(t: float) -> float:
	if t < 0.5:
		return (1.0 - _bounce_out(1.0 - 2.0 * t)) * 0.5
	return (1.0 + _bounce_out(2.0 * t - 1.0)) * 0.5


static func _elastic_out(t: float) -> float:
	if t <= 0.0:
		return 0.0
	if t >= 1.0:
		return 1.0
	var residual := pow(2.0, -10.0) * sin((1.0 - 0.075) * TAU / 0.3)
	return _settle(pow(2.0, -10.0 * t) * sin((t - 0.075) * TAU / 0.3) + 1.0, t, residual)


static func _elastic_out_param(t: float, amplitude: float, period: float, damping: float) -> float:
	if t <= 0.0:
		return 0.0
	if t >= 1.0:
		return 1.0
	var a := clampf(amplitude, 1.0, 3.0)
	var p := clampf(period, 0.1, 1.0)
	var d := clampf(damping, 2.0, 20.0)
	var s := (p / TAU) * asin(1.0 / a)
	var residual := a * pow(2.0, -d) * sin((1.0 - s) * TAU / p)
	return _settle(a * pow(2.0, -d * t) * sin((t - s) * TAU / p) + 1.0, t, residual)


static func _elastic_in(t: float) -> float:
	return 1.0 - _elastic_out(1.0 - t)


static func _elastic_in_out(t: float) -> float:
	if t < 0.5:
		return (1.0 - _elastic_out(1.0 - 2.0 * t)) * 0.5
	return (1.0 + _elastic_out(2.0 * t - 1.0)) * 0.5


static func _back_out(t: float) -> float:
	return _back_out_param(t, 1.70158)


static func _back_out_param(t: float, overshoot: float) -> float:
	var c1 := clampf(overshoot, 0.0, 4.0)
	var c3 := c1 + 1.0
	var x := t - 1.0
	return 1.0 + c3 * x * x * x + c1 * x * x


static func _back_in(t: float) -> float:
	return _back_in_param(t, 1.70158)


static func _back_in_out(t: float) -> float:
	return _back_in_out_param(t, 1.70158)


static func _back_in_param(t: float, overshoot: float) -> float:
	var c1 := clampf(overshoot, 0.0, 4.0)
	var c3 := c1 + 1.0
	return c3 * t * t * t - c1 * t * t


static func _back_in_out_param(t: float, overshoot: float) -> float:
	var c2 := clampf(overshoot, 0.0, 4.0) * 1.525
	if t < 0.5:
		var x := 2.0 * t
		return (x * x * ((c2 + 1.0) * x - c2)) * 0.5
	var y := 2.0 * t - 2.0
	return (y * y * ((c2 + 1.0) * y + c2) + 2.0) * 0.5


static func _spring(t: float) -> float:
	## Normalized damped cosine: starts at 0, settles at 1, overshoots once.
	if t <= 0.0:
		return 0.0
	if t >= 1.0:
		return 1.0
	var residual := -exp(-6.0) * cos(10.0 * PI)
	return _settle(1.0 - exp(-6.0 * t) * cos(10.0 * PI * t), t, residual)


static func _spring_param(t: float, damping: float, frequency: float, velocity: float) -> float:
	if t <= 0.0:
		return 0.0
	if t >= 1.0:
		return 1.0
	var d := clampf(damping, 1.0, 16.0)
	var f := clampf(frequency, 1.0, 12.0)
	var v := clampf(velocity, -2.0, 2.0)
	var residual := -exp(-d) * (cos(TAU * f) - v * sin(TAU * f))
	return _settle(1.0 - exp(-d * t) * (cos(TAU * f * t) - v * sin(TAU * f * t)), t, residual)


static func _sine_in(t: float) -> float:
	return 1.0 - cos(t * PI * 0.5)


static func _sine_out(t: float) -> float:
	return sin(t * PI * 0.5)


static func _sine_in_out(t: float) -> float:
	return -(cos(PI * t) - 1.0) * 0.5


static func _expo_in(t: float) -> float:
	return _expo_in_param(t, 10.0)


static func _expo_out(t: float) -> float:
	return _expo_out_param(t, 10.0)


static func _expo_in_out(t: float) -> float:
	return _expo_in_out_param(t, 10.0)


static func _expo_in_param(t: float, power: float) -> float:
	if t <= 0.0:
		return 0.0
	var p := clampf(power, 4.0, 16.0)
	# 2^(p(t-1)) starts at 2^-p, not 0: rescale so both ends are exact.
	var floor_value := pow(2.0, -p)
	return (pow(2.0, p * t - p) - floor_value) / (1.0 - floor_value)


static func _expo_out_param(t: float, power: float) -> float:
	if t >= 1.0:
		return 1.0
	var p := clampf(power, 4.0, 16.0)
	var floor_value := pow(2.0, -p)
	return (1.0 - pow(2.0, -p * t)) / (1.0 - floor_value)


static func _expo_in_out_param(t: float, power: float) -> float:
	if t <= 0.0:
		return 0.0
	if t >= 1.0:
		return 1.0
	if t < 0.5:
		return _expo_in_param(2.0 * t, power) * 0.5
	return 0.5 + _expo_out_param(2.0 * t - 1.0, power) * 0.5
