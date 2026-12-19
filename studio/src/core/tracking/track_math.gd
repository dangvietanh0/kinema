extends RefCounted
## Double-precision linear algebra for the motion tracker and camera solver.
##
## Godot's Vector3/Basis are single precision, which is not enough for
## epipolar geometry or bundle adjustment. Everything here works on GDScript
## floats (64-bit) stored row-major in PackedFloat64Array.
##
## 3-vectors are PackedFloat64Array of size 3, 3x3 matrices size 9.


# -------------------------------------------------------------------------
# General small matrices
# -------------------------------------------------------------------------

## One-sided Jacobi (Hestenes) SVD of an m x n matrix, any m and n.
## Returns {"u": m x n, "s": n singular values, "v": n x n}, sorted by
## decreasing singular value. A = U diag(s) V^T. For m < n the trailing
## singular values are zero and their V columns span the null space.
static func svd(a: PackedFloat64Array, m: int, n: int) -> Dictionary:
	var w := a.duplicate()
	var v := PackedFloat64Array()
	v.resize(n * n)
	for i in range(n):
		v[i * n + i] = 1.0
	var sweep := 0
	while sweep < 60:
		var rotated := false
		for p in range(n - 1):
			for q in range(p + 1, n):
				var alpha := 0.0
				var beta := 0.0
				var gamma := 0.0
				for r in range(m):
					var wp := w[r * n + p]
					var wq := w[r * n + q]
					alpha += wp * wp
					beta += wq * wq
					gamma += wp * wq
				if absf(gamma) <= 1e-15 * sqrt(alpha * beta) or gamma == 0.0:
					continue
				rotated = true
				var zeta := (beta - alpha) / (2.0 * gamma)
				var t := signf(zeta) / (absf(zeta) + sqrt(1.0 + zeta * zeta))
				if zeta == 0.0:
					t = 1.0
				var c := 1.0 / sqrt(1.0 + t * t)
				var s := c * t
				for r in range(m):
					var wp2 := w[r * n + p]
					var wq2 := w[r * n + q]
					w[r * n + p] = c * wp2 - s * wq2
					w[r * n + q] = s * wp2 + c * wq2
				for r in range(n):
					var vp := v[r * n + p]
					var vq := v[r * n + q]
					v[r * n + p] = c * vp - s * vq
					v[r * n + q] = s * vp + c * vq
		sweep += 1
		if not rotated:
			break
	var sv := PackedFloat64Array()
	sv.resize(n)
	for j in range(n):
		var norm := 0.0
		for r in range(m):
			norm += w[r * n + j] * w[r * n + j]
		sv[j] = sqrt(norm)
	# Sort by decreasing singular value.
	var order: Array = range(n)
	order.sort_custom(func(i: int, j: int) -> bool: return sv[i] > sv[j])
	var u_out := PackedFloat64Array()
	u_out.resize(m * n)
	var v_out := PackedFloat64Array()
	v_out.resize(n * n)
	var s_out := PackedFloat64Array()
	s_out.resize(n)
	for k in range(n):
		var j: int = order[k]
		s_out[k] = sv[j]
		for r in range(n):
			v_out[r * n + k] = v[r * n + j]
		if sv[j] > 1e-300:
			for r in range(m):
				u_out[r * n + k] = w[r * n + j] / sv[j]
	return {"u": u_out, "s": s_out, "v": v_out}


## Right singular vector of the smallest singular value: the least-squares
## solution of A x = 0 with |x| = 1.
static func null_vector(a: PackedFloat64Array, m: int, n: int) -> PackedFloat64Array:
	var d := svd(a, m, n)
	var v: PackedFloat64Array = d["v"]
	var out := PackedFloat64Array()
	out.resize(n)
	for r in range(n):
		out[r] = v[r * n + n - 1]
	return out


## Solves the symmetric positive definite system A x = b (A is n x n).
## Returns an empty array when A is not positive definite.
static func cholesky_solve(a: PackedFloat64Array, b: PackedFloat64Array, n: int) -> PackedFloat64Array:
	var l := PackedFloat64Array()
	l.resize(n * n)
	for i in range(n):
		for j in range(i + 1):
			var sum := a[i * n + j]
			for k in range(j):
				sum -= l[i * n + k] * l[j * n + k]
			if i == j:
				if sum <= 0.0 or is_nan(sum):
					return PackedFloat64Array()
				l[i * n + i] = sqrt(sum)
			else:
				l[i * n + j] = sum / l[j * n + j]
	var y := PackedFloat64Array()
	y.resize(n)
	for i in range(n):
		var sum2 := b[i]
		for k in range(i):
			sum2 -= l[i * n + k] * y[k]
		y[i] = sum2 / l[i * n + i]
	var x := PackedFloat64Array()
	x.resize(n)
	for i in range(n - 1, -1, -1):
		var sum3 := y[i]
		for k in range(i + 1, n):
			sum3 -= l[k * n + i] * x[k]
		x[i] = sum3 / l[i * n + i]
	return x


## Inverse of a symmetric positive definite matrix, or empty.
static func spd_inverse(a: PackedFloat64Array, n: int) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(n * n)
	var e := PackedFloat64Array()
	e.resize(n)
	for col in range(n):
		e.fill(0.0)
		e[col] = 1.0
		var x := cholesky_solve(a, e, n)
		if x.is_empty():
			return PackedFloat64Array()
		for row in range(n):
			out[row * n + col] = x[row]
	return out


# -------------------------------------------------------------------------
# 3-vectors and 3x3 matrices
# -------------------------------------------------------------------------

static func v3(x: float, y: float, z: float) -> PackedFloat64Array:
	return PackedFloat64Array([x, y, z])


static func v3_add(a: PackedFloat64Array, b: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array([a[0] + b[0], a[1] + b[1], a[2] + b[2]])


static func v3_sub(a: PackedFloat64Array, b: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array([a[0] - b[0], a[1] - b[1], a[2] - b[2]])


static func v3_scale(a: PackedFloat64Array, s: float) -> PackedFloat64Array:
	return PackedFloat64Array([a[0] * s, a[1] * s, a[2] * s])


static func v3_dot(a: PackedFloat64Array, b: PackedFloat64Array) -> float:
	return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]


static func v3_cross(a: PackedFloat64Array, b: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array([
		a[1] * b[2] - a[2] * b[1],
		a[2] * b[0] - a[0] * b[2],
		a[0] * b[1] - a[1] * b[0],
	])


static func v3_len(a: PackedFloat64Array) -> float:
	return sqrt(a[0] * a[0] + a[1] * a[1] + a[2] * a[2])


static func v3_norm(a: PackedFloat64Array) -> PackedFloat64Array:
	var l := v3_len(a)
	if l < 1e-300:
		return PackedFloat64Array([0.0, 0.0, 0.0])
	return v3_scale(a, 1.0 / l)


static func m3_identity() -> PackedFloat64Array:
	return PackedFloat64Array([1, 0, 0, 0, 1, 0, 0, 0, 1])


static func m3_mul(a: PackedFloat64Array, b: PackedFloat64Array) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	out.resize(9)
	for i in range(3):
		for j in range(3):
			out[i * 3 + j] = a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j]
	return out


static func m3_t(a: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array([a[0], a[3], a[6], a[1], a[4], a[7], a[2], a[5], a[8]])


static func m3_vec(a: PackedFloat64Array, v: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array([
		a[0] * v[0] + a[1] * v[1] + a[2] * v[2],
		a[3] * v[0] + a[4] * v[1] + a[5] * v[2],
		a[6] * v[0] + a[7] * v[1] + a[8] * v[2],
	])


static func m3_det(a: PackedFloat64Array) -> float:
	return a[0] * (a[4] * a[8] - a[5] * a[7]) - a[1] * (a[3] * a[8] - a[5] * a[6]) + a[2] * (a[3] * a[7] - a[4] * a[6])


static func m3_scale(a: PackedFloat64Array, s: float) -> PackedFloat64Array:
	var out := a.duplicate()
	for i in range(9):
		out[i] *= s
	return out


static func m3_inverse(a: PackedFloat64Array) -> PackedFloat64Array:
	var det := m3_det(a)
	if absf(det) < 1e-300:
		return PackedFloat64Array()
	var inv := 1.0 / det
	return PackedFloat64Array([
		(a[4] * a[8] - a[5] * a[7]) * inv, (a[2] * a[7] - a[1] * a[8]) * inv, (a[1] * a[5] - a[2] * a[4]) * inv,
		(a[5] * a[6] - a[3] * a[8]) * inv, (a[0] * a[8] - a[2] * a[6]) * inv, (a[2] * a[3] - a[0] * a[5]) * inv,
		(a[3] * a[7] - a[4] * a[6]) * inv, (a[1] * a[6] - a[0] * a[7]) * inv, (a[0] * a[4] - a[1] * a[3]) * inv,
	])


static func skew(v: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array([0.0, -v[2], v[1], v[2], 0.0, -v[0], -v[1], v[0], 0.0])


## Rotation matrix of an angle-axis vector (Rodrigues).
static func rotation_exp(w: PackedFloat64Array) -> PackedFloat64Array:
	var theta := v3_len(w)
	if theta < 1e-12:
		var k0 := skew(w)
		var out0 := m3_identity()
		for i in range(9):
			out0[i] += k0[i]
		return orthonormalize(out0)
	var k := skew(v3_scale(w, 1.0 / theta))
	var k2 := m3_mul(k, k)
	var s := sin(theta)
	var c := 1.0 - cos(theta)
	var out := m3_identity()
	for i in range(9):
		out[i] += s * k[i] + c * k2[i]
	return out


## Angle-axis vector of a rotation matrix.
static func rotation_log(r: PackedFloat64Array) -> PackedFloat64Array:
	var q := quat_from_matrix(r)
	var vlen := sqrt(q[0] * q[0] + q[1] * q[1] + q[2] * q[2])
	if vlen < 1e-15:
		return PackedFloat64Array([0.0, 0.0, 0.0])
	var angle := 2.0 * atan2(vlen, q[3])
	if angle > PI:
		angle -= TAU
	return PackedFloat64Array([q[0] / vlen * angle, q[1] / vlen * angle, q[2] / vlen * angle])


## Nearest rotation (in the Frobenius sense) to a 3x3 matrix.
static func orthonormalize(m: PackedFloat64Array) -> PackedFloat64Array:
	var d := svd(m, 3, 3)
	var u: PackedFloat64Array = d["u"]
	var v: PackedFloat64Array = d["v"]
	var r := m3_mul(u, m3_t(v))
	if m3_det(r) < 0.0:
		for i in range(3):
			u[i * 3 + 2] = -u[i * 3 + 2]
		r = m3_mul(u, m3_t(v))
	return r


## Quaternion [x, y, z, w] of a rotation matrix (Shepperd's method).
static func quat_from_matrix(m: PackedFloat64Array) -> PackedFloat64Array:
	var trace := m[0] + m[4] + m[8]
	var x: float
	var y: float
	var z: float
	var w: float
	if trace > 0.0:
		var s := sqrt(trace + 1.0) * 2.0
		w = 0.25 * s
		x = (m[7] - m[5]) / s
		y = (m[2] - m[6]) / s
		z = (m[3] - m[1]) / s
	elif m[0] > m[4] and m[0] > m[8]:
		var s1 := sqrt(1.0 + m[0] - m[4] - m[8]) * 2.0
		w = (m[7] - m[5]) / s1
		x = 0.25 * s1
		y = (m[1] + m[3]) / s1
		z = (m[2] + m[6]) / s1
	elif m[4] > m[8]:
		var s2 := sqrt(1.0 + m[4] - m[0] - m[8]) * 2.0
		w = (m[2] - m[6]) / s2
		x = (m[1] + m[3]) / s2
		y = 0.25 * s2
		z = (m[5] + m[7]) / s2
	else:
		var s3 := sqrt(1.0 + m[8] - m[0] - m[4]) * 2.0
		w = (m[3] - m[1]) / s3
		x = (m[2] + m[6]) / s3
		y = (m[5] + m[7]) / s3
		z = 0.25 * s3
	var n := sqrt(x * x + y * y + z * z + w * w)
	if w < 0.0:
		n = -n
	return PackedFloat64Array([x / n, y / n, z / n, w / n])


static func matrix_from_quat(q: PackedFloat64Array) -> PackedFloat64Array:
	var x := q[0]
	var y := q[1]
	var z := q[2]
	var w := q[3]
	return PackedFloat64Array([
		1.0 - 2.0 * (y * y + z * z), 2.0 * (x * y - z * w), 2.0 * (x * z + y * w),
		2.0 * (x * y + z * w), 1.0 - 2.0 * (x * x + z * z), 2.0 * (y * z - x * w),
		2.0 * (x * z - y * w), 2.0 * (y * z + x * w), 1.0 - 2.0 * (x * x + y * y),
	])


static func basis_from_m3(m: PackedFloat64Array) -> Basis:
	# Basis columns are the matrix columns.
	return Basis(Vector3(m[0], m[3], m[6]), Vector3(m[1], m[4], m[7]), Vector3(m[2], m[5], m[8]))


static func m3_from_basis(b: Basis) -> PackedFloat64Array:
	return PackedFloat64Array([b.x.x, b.y.x, b.z.x, b.x.y, b.y.y, b.z.y, b.x.z, b.y.z, b.z.z])


static func to_vector3(v: PackedFloat64Array) -> Vector3:
	return Vector3(v[0], v[1], v[2])


static func from_vector3(v: Vector3) -> PackedFloat64Array:
	return PackedFloat64Array([v.x, v.y, v.z])


# -------------------------------------------------------------------------
# Robust statistics and helpers
# -------------------------------------------------------------------------

static func median(values: PackedFloat64Array) -> float:
	if values.is_empty():
		return 0.0
	var sorted := values.duplicate()
	sorted.sort()
	var mid := sorted.size() / 2
	if sorted.size() % 2 == 1:
		return sorted[mid]
	return 0.5 * (sorted[mid - 1] + sorted[mid])


## Deterministic xorshift generator so RANSAC results reproduce exactly
## between runs (and between the phone and the test suite).
class Rng:
	var state := 0x2545F491

	func _init(seed_value: int = 0x2545F491) -> void:
		state = seed_value if seed_value != 0 else 0x2545F491

	func next_int() -> int:
		var x := state
		x ^= (x << 13) & 0xFFFFFFFF
		x ^= x >> 17
		x ^= (x << 5) & 0xFFFFFFFF
		state = x & 0xFFFFFFFF
		return state

	func below(n: int) -> int:
		return next_int() % maxi(1, n)

	## k distinct indices in [0, n).
	func sample(n: int, k: int) -> PackedInt32Array:
		var out := PackedInt32Array()
		while out.size() < k and out.size() < n:
			var i := below(n)
			if not out.has(i):
				out.append(i)
		return out
