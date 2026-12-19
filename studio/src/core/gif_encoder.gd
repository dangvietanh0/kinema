extends RefCounted
## GIF89a encoder written in GDScript.
##
## The palette is a 256-colour median-cut table shared by every frame, alpha
## composites over black, and delays use the centisecond
## accumulator from §17.11 so 24/30 fps stay correct on average even though a
## GIF delay is an integer number of hundredths of a second.

const MIN_DELAY := 1
const MAX_COLORS := 256
const SUPPORTED_FPS := [12, 24, 30]
const WIDTHS := [320, 480, 640, 720]
const FPS_60_REASON := "GIF timing is centisecond-based; 60 fps cannot be represented"


static func can_encode(fps: int) -> bool:
	return fps in SUPPORTED_FPS


static func unsupported_reason(fps: int) -> String:
	if fps == 60:
		return FPS_60_REASON
	return "GIF export supports 12, 24 and 30 fps."


static func widths() -> Array:
	return WIDTHS.duplicate()


## 16:9 height with an even pixel count, as required for the video presets.
static func height_for_width(width: int) -> int:
	var height := int(round(float(width) * 9.0 / 16.0))
	if height % 2 != 0:
		height += 1
	return maxi(2, height)


static func delay_for(index: int, fps: int) -> int:
	var next := int(round(float(index + 1) * 100.0 / float(fps)))
	var current := int(round(float(index) * 100.0 / float(fps)))
	return maxi(MIN_DELAY, next - current)


## Encode frames as a looping (or once-through) GIF. Returns an empty array for
## an unsupported fps, mismatched frame sizes or no frames: callers must treat
## that as a real failure, never as an empty success.
static func encode(frames: Array, fps: int, loop: bool = true) -> PackedByteArray:
	if not can_encode(fps) or frames.is_empty():
		return PackedByteArray()
	var width := 0
	var height := 0
	for raw in frames:
		if not raw is Image:
			return PackedByteArray()
		var image: Image = raw
		if width == 0:
			width = image.get_width()
			height = image.get_height()
		elif image.get_width() != width or image.get_height() != height:
			return PackedByteArray()
	if width < 1 or height < 1:
		return PackedByteArray()
	# Every frame is flattened over black (GIF has no partial alpha) and
	# reduced to RGB565 natively. A 565 key is then one array read per pixel,
	# which is what makes the palette and the index mapping fast.
	var keyed: Array = []
	for raw in frames:
		keyed.append(_rgb565_words(raw as Image))
	var palette := _build_palette_565(keyed, width * height)
	var background := _nearest_index(palette, 0, 0, 0)
	var palette_bytes := PackedByteArray()
	for color in palette:
		palette_bytes.append((color as Color).r8)
		palette_bytes.append((color as Color).g8)
		palette_bytes.append((color as Color).b8)
	# Index mapping and LZW are independent per frame: run them on workers.
	var encoded: Array = []
	encoded.resize(frames.size())
	var job := {"keyed": keyed, "palette": palette_bytes, "pixels": width * height, "out": encoded}
	if frames.size() > 1 and OS.get_processor_count() > 1:
		var group := WorkerThreadPool.add_group_task(_encode_frame_task.bind(job), frames.size(), -1, true, "GIF frames")
		WorkerThreadPool.wait_for_group_task_completion(group)
	else:
		for index in range(frames.size()):
			_encode_frame_task(index, job)
	var out := PackedByteArray()
	out.append_array("GIF89a".to_ascii_buffer())
	_append_u16(out, width)
	_append_u16(out, height)
	out.append(0xF7) # global colour table, 8-bit resolution, 256 entries
	out.append(background)
	out.append(0)
	out.append_array(palette_bytes)
	if loop:
		out.append(0x21)
		out.append(0xFF)
		out.append(0x0B)
		out.append_array("NETSCAPE2.0".to_ascii_buffer())
		out.append(0x03)
		out.append(0x01)
		_append_u16(out, 0)
		out.append(0x00)
	for index in range(frames.size()):
		var delay := delay_for(index, fps)
		out.append(0x21)
		out.append(0xF9)
		out.append(0x04)
		out.append(0x04) # disposal 1, no transparency (alpha is composited)
		_append_u16(out, delay)
		out.append(background)
		out.append(0x00)
		out.append(0x2C)
		_append_u16(out, 0)
		_append_u16(out, 0)
		_append_u16(out, width)
		_append_u16(out, height)
		out.append(0x00)
		out.append(0x08)
		_write_sub_blocks(out, encoded[index] as PackedByteArray)
	out.append(0x3B)
	return out


## One frame as RGB565 keys packed two per int32 (little endian: the first
## pixel is the low half). An odd pixel count is padded with one black pixel.
static func _rgb565_words(image: Image) -> PackedInt32Array:
	var flat: Image = image
	if image.detect_alpha() != Image.ALPHA_NONE:
		flat = Image.create(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8)
		flat.fill(Color.BLACK)
		var source := image
		if source.get_format() != Image.FORMAT_RGBA8:
			source = image.duplicate() as Image
			source.convert(Image.FORMAT_RGBA8)
		flat.blend_rect(source, Rect2i(Vector2i.ZERO, image.get_size()), Vector2i.ZERO)
	else:
		flat = image.duplicate() as Image
	flat.convert(Image.FORMAT_RGB565)
	var data := flat.get_data()
	if data.size() % 4 != 0:
		data.append(0)
		data.append(0)
	return data.to_int32_array()


static func _key_rgb(key: int) -> Vector3i:
	var r5 := (key >> 11) & 0x1F
	var g6 := (key >> 5) & 0x3F
	var b5 := key & 0x1F
	return Vector3i((r5 << 3) | (r5 >> 2), (g6 << 2) | (g6 >> 4), (b5 << 3) | (b5 >> 2))


## Median-cut palette over RGB565 colours, weighted by how often each occurs.
## About 64k pixels are sampled across the whole clip, so long or large GIFs
## cost no more than short ones.
static func _build_palette_565(keyed: Array, pixels: int) -> Array:
	var counts: Dictionary = {}
	var words_per_frame := maxi(1, (pixels + 1) / 2)
	var budget := 32768
	var step := maxi(1, int(float(words_per_frame * keyed.size()) / float(budget)))
	var cursor := 0
	for words in keyed:
		var packed: PackedInt32Array = words
		var i := cursor
		while i < packed.size():
			var v := packed[i]
			var k0 := v & 0xFFFF
			var k1 := (v >> 16) & 0xFFFF
			counts[k0] = int(counts.get(k0, 0)) + 1
			counts[k1] = int(counts.get(k1, 0)) + 1
			i += step
		cursor = i - packed.size()
	if counts.is_empty():
		counts[0] = 1
	var entries: Array = []
	for key in counts.keys():
		var rgb := _key_rgb(int(key))
		entries.append({"r": rgb.x, "g": rgb.y, "b": rgb.z, "count": int(counts[key])})
	var boxes: Array = [entries]
	while boxes.size() < MAX_COLORS:
		var best := -1
		var best_score := 0.0
		for index in range(boxes.size()):
			var box: Array = boxes[index]
			if box.size() < 2:
				continue
			var score := _box_score(box)
			if score > best_score:
				best_score = score
				best = index
		if best < 0:
			break
		var split := _split_box(boxes[best])
		boxes.remove_at(best)
		boxes.append(split[0])
		boxes.append(split[1])
	var palette: Array = []
	for box in boxes:
		var sum_r := 0.0
		var sum_g := 0.0
		var sum_b := 0.0
		var weight := 0.0
		for entry in box:
			var count := float(entry.get("count", 1))
			sum_r += float(entry.get("r", 0)) * count
			sum_g += float(entry.get("g", 0)) * count
			sum_b += float(entry.get("b", 0)) * count
			weight += count
		weight = maxf(1.0, weight)
		palette.append(Color8(int(round(sum_r / weight)), int(round(sum_g / weight)), int(round(sum_b / weight))))
	while palette.size() < MAX_COLORS:
		palette.append(Color8(0, 0, 0))
	return palette


## Worker body: map one frame's 565 keys to palette indices through a lazily
## filled 65536-entry table (each distinct colour searches the palette once),
## then LZW-compress it. Every task owns its table, so no state is shared.
static func _encode_frame_task(index: int, job: Dictionary) -> void:
	var words: PackedInt32Array = (job["keyed"] as Array)[index]
	var palette: PackedByteArray = job["palette"]
	var pixels := int(job["pixels"])
	var table := PackedInt32Array()
	table.resize(65536)
	table.fill(-1)
	var indices := PackedByteArray()
	indices.resize(words.size() * 2)
	var o := 0
	for v in words:
		var k0 := v & 0xFFFF
		var i0 := table[k0]
		if i0 < 0:
			i0 = _nearest_in_bytes(palette, _key_rgb(k0))
			table[k0] = i0
		var k1 := (v >> 16) & 0xFFFF
		var i1 := table[k1]
		if i1 < 0:
			i1 = _nearest_in_bytes(palette, _key_rgb(k1))
			table[k1] = i1
		indices[o] = i0
		indices[o + 1] = i1
		o += 2
	if indices.size() > pixels:
		indices.resize(pixels)
	(job["out"] as Array)[index] = _lzw_encode(indices, 8)


static func _nearest_in_bytes(palette: PackedByteArray, rgb: Vector3i) -> int:
	var best := 0
	var best_distance := 1 << 30
	var count := palette.size() / 3
	for index in range(count):
		var dr := int(palette[index * 3]) - rgb.x
		var dg := int(palette[index * 3 + 1]) - rgb.y
		var db := int(palette[index * 3 + 2]) - rgb.z
		var distance := dr * dr + dg * dg + db * db
		if distance < best_distance:
			best_distance = distance
			best = index
			if distance == 0:
				break
	return best


static func _box_score(box: Array) -> float:
	var min_r := 255
	var max_r := 0
	var min_g := 255
	var max_g := 0
	var min_b := 255
	var max_b := 0
	for entry in box:
		min_r = mini(min_r, int(entry.get("r", 0)))
		max_r = maxi(max_r, int(entry.get("r", 0)))
		min_g = mini(min_g, int(entry.get("g", 0)))
		max_g = maxi(max_g, int(entry.get("g", 0)))
		min_b = mini(min_b, int(entry.get("b", 0)))
		max_b = maxi(max_b, int(entry.get("b", 0)))
	return float(maxi(max_r - min_r, maxi(max_g - min_g, max_b - min_b)))


static func _split_box(box: Array) -> Array:
	var min_r := 255
	var max_r := 0
	var min_g := 255
	var max_g := 0
	var min_b := 255
	var max_b := 0
	for entry in box:
		min_r = mini(min_r, int(entry.get("r", 0)))
		max_r = maxi(max_r, int(entry.get("r", 0)))
		min_g = mini(min_g, int(entry.get("g", 0)))
		max_g = maxi(max_g, int(entry.get("g", 0)))
		min_b = mini(min_b, int(entry.get("b", 0)))
		max_b = maxi(max_b, int(entry.get("b", 0)))
	var channel := "r"
	var range_value := max_r - min_r
	if max_g - min_g > range_value:
		channel = "g"
		range_value = max_g - min_g
	if max_b - min_b > range_value:
		channel = "b"
	var sorted := box.duplicate()
	sorted.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get(channel, 0)) < int(b.get(channel, 0))
	)
	var middle := int(sorted.size() / 2)
	middle = clampi(middle, 1, sorted.size() - 1)
	return [sorted.slice(0, middle), sorted.slice(middle)]


static func _nearest_index(palette: Array, r: int, g: int, b: int) -> int:
	var best := 0
	var best_distance := 1 << 30
	for index in range(palette.size()):
		var color: Color = palette[index]
		var dr := int(color.r8) - r
		var dg := int(color.g8) - g
		var db := int(color.b8) - b
		var distance := dr * dr + dg * dg + db * db
		if distance < best_distance:
			best_distance = distance
			best = index
			if distance == 0:
				break
	return best


class BitWriter:
	var bytes := PackedByteArray()
	var buffer := 0
	var count := 0

	func write(code: int, size: int) -> void:
		buffer |= (code & ((1 << size) - 1)) << count
		count += size
		while count >= 8:
			bytes.append(buffer & 0xFF)
			buffer >>= 8
			count -= 8

	func flush() -> void:
		if count > 0:
			bytes.append(buffer & 0xFF)
			buffer = 0
			count = 0


## Variable-width LZW as GIF decoders expect it. The decoder adds each
## dictionary entry one code later than the encoder, so the code width grows
## only once the newest entry's code no longer fits (code >= 2^width), and the
## table is cleared when it reaches entry 4095. Growing at 2^width - 1, as the
## pre-0.4.2 encoder did, desynchronises every decoder after ~250 entries.
static func _lzw_encode(indices: PackedByteArray, min_code_size: int) -> PackedByteArray:
	var writer := BitWriter.new()
	var clear_code := 1 << min_code_size
	var end_code := clear_code + 1
	var max_code := end_code
	var code_size := min_code_size + 1
	var dictionary: Dictionary = {}
	writer.write(clear_code, code_size)
	if indices.is_empty():
		writer.write(end_code, code_size)
		writer.flush()
		return writer.bytes
	var prefix := int(indices[0])
	for index in range(1, indices.size()):
		var next := int(indices[index])
		var key := (prefix << 8) | next
		var found: Variant = dictionary.get(key)
		if found != null:
			prefix = int(found)
			continue
		writer.write(prefix, code_size)
		max_code += 1
		dictionary[key] = max_code
		if max_code >= (1 << code_size):
			code_size += 1
		if max_code == 4095:
			writer.write(clear_code, code_size)
			dictionary.clear()
			code_size = min_code_size + 1
			max_code = end_code
		prefix = next
	writer.write(prefix, code_size)
	writer.write(end_code, code_size)
	writer.flush()
	return writer.bytes


# -------------------------------------------------------------------------
# Byte helpers
# -------------------------------------------------------------------------

static func _append_u16(out: PackedByteArray, value: int) -> void:
	out.append(value & 0xFF)
	out.append((value >> 8) & 0xFF)


static func _write_sub_blocks(out: PackedByteArray, data: PackedByteArray) -> void:
	var offset := 0
	while offset < data.size():
		var size := mini(255, data.size() - offset)
		out.append(size)
		out.append_array(data.slice(offset, offset + size))
		offset += size
	out.append(0)
