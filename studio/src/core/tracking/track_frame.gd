extends RefCounted
## One clip frame prepared for tracking: an 8-bit luma image pyramid.
##
## Level 0 is the frame at clip resolution; each next level halves both
## sides with a 2x2 box filter (Godot's bilinear resize at an exact half
## averages each 2x2 block). Pixel centres follow the usual convention:
## pixel (i, j) covers [i, i + 1) and its centre is (i + 0.5, j + 0.5) in
## marker coordinates. Sampling functions take positions in pixel-centre
## units (x - 0.5) of the requested level.

const MIN_LEVEL_SIDE := 12

var width := 0
var height := 0
## Each level: {"w": int, "h": int, "d": PackedByteArray, "level": int}
var levels: Array = []


static func from_image(source: Image, max_levels: int = 6) -> RefCounted:
	var frame = load("res://src/core/tracking/track_frame.gd").new()
	if source == null or source.is_empty():
		return frame
	var image := source.duplicate() as Image
	if image.is_compressed():
		image.decompress()
	if image.get_format() != Image.FORMAT_L8:
		image.convert(Image.FORMAT_L8)
	frame.width = image.get_width()
	frame.height = image.get_height()
	frame.levels.append({"w": image.get_width(), "h": image.get_height(), "d": image.get_data(), "level": 0})
	var level_image := image
	while frame.levels.size() < max_levels:
		var w := level_image.get_width() / 2
		var h := level_image.get_height() / 2
		if w < MIN_LEVEL_SIDE or h < MIN_LEVEL_SIDE:
			break
		level_image = level_image.duplicate() as Image
		level_image.resize(w, h, Image.INTERPOLATE_BILINEAR)
		frame.levels.append({"w": w, "h": h, "d": level_image.get_data(), "level": frame.levels.size()})
	return frame


func is_valid() -> bool:
	return not levels.is_empty()


func level_count() -> int:
	return levels.size()


## Bilinear luma (0..1) at marker coordinates of level 0.
func value_at(x: float, y: float, level: int = 0) -> float:
	var l: Dictionary = levels[clampi(level, 0, levels.size() - 1)]
	var s := float(1 << clampi(level, 0, levels.size() - 1))
	return bilinear(l, x / s - 0.5, y / s - 0.5)


## Bilinear sample in pixel-centre units of one level, clamped to the edge.
static func bilinear(level: Dictionary, x: float, y: float) -> float:
	var w: int = level["w"]
	var h: int = level["h"]
	var d: PackedByteArray = level["d"]
	if x < 0.0:
		x = 0.0
	elif x > w - 1.001:
		x = w - 1.001
	if y < 0.0:
		y = 0.0
	elif y > h - 1.001:
		y = h - 1.001
	var x0 := int(x)
	var y0 := int(y)
	var fx := x - x0
	var fy := y - y0
	var i := y0 * w + x0
	var a := float(d[i])
	var b := float(d[i + 1])
	var c := float(d[i + w])
	var e := float(d[i + w + 1])
	return ((a + (b - a) * fx) * (1.0 - fy) + (c + (e - c) * fx) * fy) * (1.0 / 255.0)


## Samples many points at once. Positions are pixel-centre units of the
## level. Fills `values` and, when `gx` is not empty-sized, central-difference
## gradients. Returns how many points fell outside the image.
static func sample_many(level: Dictionary, xs: PackedFloat64Array, ys: PackedFloat64Array,
		values: PackedFloat64Array, gx: PackedFloat64Array, gy: PackedFloat64Array, with_gradient: bool) -> int:
	var w: int = level["w"]
	var h: int = level["h"]
	var d: PackedByteArray = level["d"]
	var n := xs.size()
	var outside := 0
	var max_x := w - 1.001
	var max_y := h - 1.001
	var inv := 1.0 / 255.0
	for k in range(n):
		var px := xs[k]
		var py := ys[k]
		if px < 0.0 or py < 0.0 or px > w - 1.0 or py > h - 1.0:
			outside += 1
		# value
		var x := clampf(px, 0.0, max_x)
		var y := clampf(py, 0.0, max_y)
		var x0 := int(x)
		var y0 := int(y)
		var fx := x - x0
		var fy := y - y0
		var i := y0 * w + x0
		var a := float(d[i])
		var b := float(d[i + 1])
		var c := float(d[i + w])
		var e := float(d[i + w + 1])
		values[k] = ((a + (b - a) * fx) * (1.0 - fy) + (c + (e - c) * fx) * fy) * inv
		if not with_gradient:
			continue
		# d/dx: central difference of the interpolant one pixel apart.
		var xl := clampf(px - 1.0, 0.0, max_x)
		var xr := clampf(px + 1.0, 0.0, max_x)
		var xl0 := int(xl)
		var xr0 := int(xr)
		var fxl := xl - xl0
		var fxr := xr - xr0
		var il := y0 * w + xl0
		var ir := y0 * w + xr0
		var vl := ((float(d[il]) + (float(d[il + 1]) - float(d[il])) * fxl) * (1.0 - fy) \
			+ (float(d[il + w]) + (float(d[il + w + 1]) - float(d[il + w])) * fxl) * fy)
		var vr := ((float(d[ir]) + (float(d[ir + 1]) - float(d[ir])) * fxr) * (1.0 - fy) \
			+ (float(d[ir + w]) + (float(d[ir + w + 1]) - float(d[ir + w])) * fxr) * fy)
		gx[k] = (vr - vl) * 0.5 * inv * (2.0 / maxf(xr - xl, 1e-6))
		var yt := clampf(py - 1.0, 0.0, max_y)
		var yb := clampf(py + 1.0, 0.0, max_y)
		var yt0 := int(yt)
		var yb0 := int(yb)
		var fyt := yt - yt0
		var fyb := yb - yb0
		var it := yt0 * w + x0
		var ib := yb0 * w + x0
		var vt := ((float(d[it]) + (float(d[it + 1]) - float(d[it])) * fx) * (1.0 - fyt) \
			+ (float(d[it + w]) + (float(d[it + w + 1]) - float(d[it + w])) * fx) * fyt)
		var vb := ((float(d[ib]) + (float(d[ib + 1]) - float(d[ib])) * fx) * (1.0 - fyb) \
			+ (float(d[ib + w]) + (float(d[ib + w + 1]) - float(d[ib + w])) * fx) * fyb)
		gy[k] = (vb - vt) * 0.5 * inv * (2.0 / maxf(yb - yt, 1e-6))
	return outside
