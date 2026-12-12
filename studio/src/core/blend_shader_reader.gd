extends RefCounted
## Pure-GDScript Blender (.blend) SDNA Material & Shader Node Tree reader.
##
## Reads uncompressed, GZIP-compressed, or ZSTD-compressed .blend files
## directly via SDNA structure definitions so Blender materials and shader node
## graphs (Principled BSDF, Noise/Voronoi/Checker/Image textures, ColorRamp,
## Mix, Math, Fresnel, UV/Mapping, Normal Map) import on Android and Desktop
## without requiring a Blender installation.

const MAX_BLEND_DECOMPRESSED := 67108864 # 64 MB safety bound


static func read_materials(blend_path: String, project_dir: String) -> Dictionary:
	var raw := FileAccess.get_file_as_bytes(blend_path)
	if raw.is_empty():
		return {"ok": false, "error": "Could not read .blend file."}

	var bytes := _maybe_decompress(raw)
	if bytes.is_empty():
		return {
			"ok": false,
			"error": "Could not decompress this .blend file. Save without compression in Blender or export as .mtlx / .glb.",
		}
	if bytes.size() < 12 or bytes.slice(0, 7).get_string_from_ascii() != "BLENDER":
		return {"ok": false, "error": "Not a valid Blender (.blend) binary file."}

	var ptr_size := 4 if bytes[7] == 95 else 8 # '_' = 95 (32-bit), '-' = 45 (64-bit)
	var big_endian := bytes[8] == 86 # 'V' = big-endian, 'v' = little-endian

	var blocks: Array = []
	var by_old: Dictionary = {}
	var dna_block: Dictionary = {}

	var spb := StreamPeerBuffer.new()
	spb.data_array = bytes
	spb.big_endian = big_endian
	var pos := 12
	while pos + (16 + ptr_size) <= bytes.size():
		var code := _trim_code(bytes.slice(pos, pos + 4).get_string_from_ascii())
		if code == "ENDB":
			break
		spb.seek(pos + 4)
		var blen := spb.get_32()
		var old_ptr: int = spb.get_u32() if ptr_size == 4 else spb.get_u64()
		var sdna_nr := spb.get_32()
		var nr := spb.get_32()
		var data_off := pos + 16 + ptr_size
		if blen < 0 or data_off + blen > bytes.size():
			break
		var blk := {
			"code": code,
			"len": blen,
			"old": old_ptr,
			"sdna_nr": sdna_nr,
			"nr": nr,
			"offset": data_off,
		}
		blocks.append(blk)
		if old_ptr != 0:
			by_old[old_ptr] = blk
		if code == "DNA1":
			dna_block = blk
		pos = data_off + blen

	if dna_block.is_empty():
		return {"ok": false, "error": "Missing SDNA schema inside .blend file."}

	var dna := _parse_sdna(spb, bytes, int(dna_block["offset"]), int(dna_block["len"]), ptr_size)
	if dna.is_empty():
		return {"ok": false, "error": "Could not decode .blend SDNA schema."}

	var ctx := {
		"bytes": bytes,
		"spb": spb,
		"ptr_size": ptr_size,
		"big_endian": big_endian,
		"by_old": by_old,
		"dna": dna,
		"blend_dir": blend_path.get_base_dir(),
		"project_dir": project_dir,
		"saved_images": {},
	}

	var materials: Array = []
	for blk_var in blocks:
		var blk := blk_var as Dictionary
		if str(blk.get("code", "")) != "MA":
			continue
		var mat_patch := _extract_material(ctx, blk)
		if not mat_patch.is_empty():
			materials.append(mat_patch)

	if materials.is_empty():
		return {"ok": false, "error": "No material datablocks were found in this .blend file."}
	return {"ok": true, "materials": materials}


static func _maybe_decompress(raw: PackedByteArray) -> PackedByteArray:
	if raw.size() >= 7 and raw.slice(0, 7).get_string_from_ascii() == "BLENDER":
		return raw
	if raw.size() >= 2 and raw[0] == 0x1F and raw[1] == 0x8B:
		return raw.decompress_dynamic(MAX_BLEND_DECOMPRESSED, FileAccess.COMPRESSION_GZIP)
	if raw.size() >= 4 and raw[0] == 0x28 and raw[1] == 0xB5 and raw[2] == 0x2F and raw[3] == 0xFD:
		return raw.decompress_dynamic(MAX_BLEND_DECOMPRESSED, FileAccess.COMPRESSION_ZSTD)
	return PackedByteArray()


static func _trim_code(raw: String) -> String:
	var out := ""
	for i in range(raw.length()):
		var ch := raw.unicode_at(i)
		if ch == 0:
			break
		out += raw[i]
	return out


# -------------------------------------------------------------------------
# SDNA Schema Parser
# -------------------------------------------------------------------------

static func _parse_sdna(spb: StreamPeerBuffer, bytes: PackedByteArray, off: int, blen: int, ptr_size: int) -> Dictionary:
	var end := off + blen
	if off + 8 > end or bytes.slice(off, off + 4).get_string_from_ascii() != "SDNA":
		return {}
	var p := off + 4
	if bytes.slice(p, p + 4).get_string_from_ascii() != "NAME":
		return {}
	p += 4
	spb.seek(p)
	var name_count := spb.get_32()
	p += 4
	var names: PackedStringArray = []
	for _i in range(name_count):
		var s := _read_cstr_advance(bytes, p, end)
		names.append(str(s[0]))
		p = int(s[1])
	p = _align4(p)

	if p + 8 > end or bytes.slice(p, p + 4).get_string_from_ascii() != "TYPE":
		return {}
	p += 4
	spb.seek(p)
	var type_count := spb.get_32()
	p += 4
	var types: PackedStringArray = []
	for _i in range(type_count):
		var s := _read_cstr_advance(bytes, p, end)
		types.append(str(s[0]))
		p = int(s[1])
	p = _align4(p)

	if p + 4 > end or bytes.slice(p, p + 4).get_string_from_ascii() != "TLEN":
		return {}
	p += 4
	var tlen: PackedInt32Array = []
	spb.seek(p)
	for _i in range(type_count):
		tlen.append(spb.get_u16())
	p += type_count * 2
	p = _align4(p)

	if p + 8 > end or bytes.slice(p, p + 4).get_string_from_ascii() != "STRC":
		return {}
	p += 4
	spb.seek(p)
	var strc_count := spb.get_32()
	var structs_by_nr: Array = []
	var structs_by_name: Dictionary = {}

	for _s in range(strc_count):
		var st_type_idx := spb.get_u16()
		var field_count := spb.get_u16()
		var st_name := types[st_type_idx] if st_type_idx < types.size() else ""
		var fields: Dictionary = {}
		var field_off := 0
		for _f in range(field_count):
			var ftype_idx := spb.get_u16()
			var fname_idx := spb.get_u16()
			var ftype := types[ftype_idx] if ftype_idx < types.size() else ""
			var fname := names[fname_idx] if fname_idx < names.size() else ""
			var is_ptr := fname.begins_with("*") or fname.contains("(*")
			var arr_len := _parse_array_mult(fname)
			var base_elem := ptr_size if is_ptr else (tlen[ftype_idx] if ftype_idx < tlen.size() else 0)
			var fsize := base_elem * arr_len
			var clean := _clean_field_name(fname)
			fields[clean] = {
				"offset": field_off,
				"type": ftype,
				"type_size": base_elem,
				"size": fsize,
				"is_ptr": is_ptr,
				"array_len": arr_len,
			}
			field_off += fsize
		var st_info := {"name": st_name, "size": field_off, "fields": fields}
		structs_by_nr.append(st_info)
		if st_name != "":
			structs_by_name[st_name] = st_info

	return {
		"types": types,
		"tlen": tlen,
		"structs_by_nr": structs_by_nr,
		"structs_by_name": structs_by_name,
	}


static func _read_cstr_advance(bytes: PackedByteArray, p: int, end: int) -> Array:
	var start := p
	while p < end and bytes[p] != 0:
		p += 1
	var text := bytes.slice(start, p).get_string_from_ascii()
	return [text, mini(end, p + 1)]


static func _align4(v: int) -> int:
	return (v + 3) & ~3


static func _parse_array_mult(fname: String) -> int:
	var mult := 1
	var i := 0
	while i < fname.length():
		if fname[i] == "[":
			var close := fname.find("]", i + 1)
			if close > i + 1:
				mult *= maxi(1, int(fname.substr(i + 1, close - i - 1)))
				i = close
		i += 1
	return mult


static func _clean_field_name(fname: String) -> String:
	var s := fname.strip_edges()
	while s.begins_with("*"):
		s = s.substr(1)
	if s.begins_with("("):
		s = s.trim_prefix("(*")
		var rp := s.find(")")
		if rp >= 0:
			s = s.substr(0, rp)
	var br := s.find("[")
	if br >= 0:
		s = s.substr(0, br)
	return s


# -------------------------------------------------------------------------
# SDNA Field Readers
# -------------------------------------------------------------------------

static func _struct_for_block(ctx: Dictionary, blk: Dictionary) -> Dictionary:
	var dna: Dictionary = ctx["dna"]
	var nr := int(blk.get("sdna_nr", -1))
	var by_nr: Array = dna.get("structs_by_nr", [])
	if nr >= 0 and nr < by_nr.size():
		return by_nr[nr]
	return {}


static func _struct_by_name(ctx: Dictionary, sname: String) -> Dictionary:
	var dna: Dictionary = ctx["dna"]
	return (dna.get("structs_by_name", {}) as Dictionary).get(sname, {})


static func _field(ctx: Dictionary, st: Dictionary, base_off: int, path: String) -> Dictionary:
	var parts := path.split(".", false)
	var cur_st := st
	var cur_off := base_off
	for i in range(parts.size()):
		var f: Dictionary = (cur_st.get("fields", {}) as Dictionary).get(parts[i], {})
		if f.is_empty():
			return {}
		cur_off += int(f.get("offset", 0))
		if i == parts.size() - 1:
			var out := f.duplicate()
			out["abs_off"] = cur_off
			return out
		cur_st = _struct_by_name(ctx, str(f.get("type", "")))
		if cur_st.is_empty():
			return {}
	return {}


static func _read_ptr(ctx: Dictionary, st: Dictionary, base_off: int, path: String) -> int:
	var f := _field(ctx, st, base_off, path)
	if f.is_empty():
		return 0
	var spb: StreamPeerBuffer = ctx["spb"]
	spb.seek(int(f["abs_off"]))
	return spb.get_u32() if int(ctx["ptr_size"]) == 4 else spb.get_u64()


static func _read_int(ctx: Dictionary, st: Dictionary, base_off: int, path: String, fallback: int = 0) -> int:
	var f := _field(ctx, st, base_off, path)
	if f.is_empty():
		return fallback
	var spb: StreamPeerBuffer = ctx["spb"]
	spb.seek(int(f["abs_off"]))
	var t := str(f.get("type", ""))
	if t == "char" or t == "int8_t" or t == "uchar" or t == "uint8_t":
		return spb.get_8() if (t == "char" or t == "int8_t") else spb.get_u8()
	if t == "short":
		return spb.get_16()
	if t == "ushort":
		return spb.get_u16()
	return spb.get_32()


static func _read_float(ctx: Dictionary, st: Dictionary, base_off: int, path: String, fallback: float = 0.0) -> float:
	var f := _field(ctx, st, base_off, path)
	if f.is_empty():
		return fallback
	var spb: StreamPeerBuffer = ctx["spb"]
	spb.seek(int(f["abs_off"]))
	var t := str(f.get("type", ""))
	if t == "double":
		return spb.get_double()
	return spb.get_float()


static func _read_float_array(ctx: Dictionary, st: Dictionary, base_off: int, path: String, count: int) -> Array[float]:
	var out: Array[float] = []
	var f := _field(ctx, st, base_off, path)
	if f.is_empty():
		return out
	var spb: StreamPeerBuffer = ctx["spb"]
	spb.seek(int(f["abs_off"]))
	var limit := mini(count, int(f.get("array_len", count)))
	for _i in range(limit):
		out.append(spb.get_float())
	return out


static func _read_str(ctx: Dictionary, st: Dictionary, base_off: int, path: String) -> String:
	var f := _field(ctx, st, base_off, path)
	if f.is_empty():
		return ""
	var bytes: PackedByteArray = ctx["bytes"]
	var abs_off := int(f["abs_off"])
	var max_len := int(f.get("size", 0))
	var res := _read_cstr_advance(bytes, abs_off, mini(bytes.size(), abs_off + max_len))
	return str(res[0])


static func _read_listbase_ptrs(ctx: Dictionary, st: Dictionary, base_off: int, list_path: String) -> Array[int]:
	var ptrs: Array[int] = []
	var cur := _read_ptr(ctx, st, base_off, list_path + ".first")
	var by_old: Dictionary = ctx["by_old"]
	var seen: Dictionary = {}
	var guard := 0
	while cur != 0 and not seen.has(cur) and guard < 2048:
		seen[cur] = true
		guard += 1
		ptrs.append(cur)
		var blk: Dictionary = by_old.get(cur, {})
		if blk.is_empty():
			break
		var bst := _struct_for_block(ctx, blk)
		cur = _read_ptr(ctx, bst, int(blk["offset"]), "next")
	return ptrs


# -------------------------------------------------------------------------
# Material & bNodeTree Translation
# -------------------------------------------------------------------------

static func _extract_material(ctx: Dictionary, mat_blk: Dictionary) -> Dictionary:
	var st := _struct_for_block(ctx, mat_blk)
	if st.is_empty():
		return {}
	var off := int(mat_blk["offset"])
	var raw_name := _read_str(ctx, st, off, "id.name")
	if raw_name.begins_with("MA"):
		raw_name = raw_name.substr(2)
	raw_name = raw_name.strip_edges()
	if raw_name == "":
		raw_name = "Blender Material"

	var col := Color(
		clampf(_read_float(ctx, st, off, "r", 0.72), 0.0, 1.0),
		clampf(_read_float(ctx, st, off, "g", 0.74), 0.0, 1.0),
		clampf(_read_float(ctx, st, off, "b", 0.76), 0.0, 1.0),
		clampf(_read_float(ctx, st, off, "a", 1.0), 0.0, 1.0)
	)
	var patch: Dictionary = {
		"albedo_color": "#" + col.to_html(false).to_upper(),
		"alpha": col.a,
		"roughness": clampf(_read_float(ctx, st, off, "roughness", 0.42), 0.0, 1.0),
		"metallic": clampf(_read_float(ctx, st, off, "metallic", 0.0), 0.0, 1.0),
		"metallic_specular": clampf(_read_float(ctx, st, off, "spec", 0.5), 0.0, 1.0),
	}

	var use_nodes := _read_int(ctx, st, off, "use_nodes", 0)
	var ntree_ptr := _read_ptr(ctx, st, off, "nodetree")
	var by_old: Dictionary = ctx["by_old"]
	var node_graph: Dictionary = {}
	if use_nodes != 0 and ntree_ptr != 0 and by_old.has(ntree_ptr):
		node_graph = _convert_nodetree(ctx, by_old[ntree_ptr], patch)

	var out: Dictionary = {"name": raw_name, "patch": patch}
	if not node_graph.is_empty():
		patch["node_graph"] = node_graph
	return out


static func _convert_nodetree(ctx: Dictionary, ntree_blk: Dictionary, patch: Dictionary) -> Dictionary:
	var ntree_st := _struct_for_block(ctx, ntree_blk)
	var ntree_off := int(ntree_blk["offset"])
	var by_old: Dictionary = ctx["by_old"]

	var node_ptrs := _read_listbase_ptrs(ctx, ntree_st, ntree_off, "nodes")
	var link_ptrs := _read_listbase_ptrs(ctx, ntree_st, ntree_off, "links")
	if node_ptrs.is_empty():
		return {}

	var kinema_nodes: Array = []
	var kinema_links: Array = []
	var node_id_by_ptr: Dictionary = {}
	var node_type_by_ptr: Dictionary = {}
	var sock_info_by_ptr: Dictionary = {}
	var seq := 1

	var min_x := INF
	var min_y := INF
	var parsed_nodes: Array = []
	for np in node_ptrs:
		var blk: Dictionary = by_old.get(np, {})
		if blk.is_empty():
			continue
		var st := _struct_for_block(ctx, blk)
		var off := int(blk["offset"])
		var lx := _read_float(ctx, st, off, "locx", 0.0)
		var ly := _read_float(ctx, st, off, "locy", 0.0)
		min_x = minf(min_x, lx)
		min_y = minf(min_y, -ly)
		parsed_nodes.append({"ptr": np, "blk": blk, "st": st, "off": off, "lx": lx, "ly": -ly})

	for entry in parsed_nodes:
		var np := int(entry["ptr"])
		var st: Dictionary = entry["st"]
		var off := int(entry["off"])
		var idname := _read_str(ctx, st, off, "idname")
		var label := _read_str(ctx, st, off, "label")
		var name := _read_str(ctx, st, off, "name")
		var custom1 := _read_int(ctx, st, off, "custom1", 0)
		var storage_ptr := _read_ptr(ctx, st, off, "storage")
		var id_ptr := _read_ptr(ctx, st, off, "id")

		var inputs := _read_sockets(ctx, st, off, "inputs")
		var outputs := _read_sockets(ctx, st, off, "outputs")
		var kin_id := "bl_%d" % seq
		seq += 1

		var mapped := _map_blender_node(ctx, idname, custom1, storage_ptr, id_ptr, inputs, patch)
		if mapped.is_empty():
			continue
		var kin_type := str(mapped["type"])
		node_id_by_ptr[np] = kin_id
		node_type_by_ptr[np] = idname
		for s in inputs:
			sock_info_by_ptr[int(s["ptr"])] = {"node_ptr": np, "name": str(s["name"]), "is_input": true}
		for s in outputs:
			sock_info_by_ptr[int(s["ptr"])] = {"node_ptr": np, "name": str(s["name"]), "is_input": false}

		var px := clampf((float(entry["lx"]) - min_x) * 1.1 + 24.0, 16.0, 2200.0)
		var py := clampf((float(entry["ly"]) - min_y) * 1.1 + 24.0, 16.0, 1600.0)
		kinema_nodes.append({
			"id": kin_id,
			"type": kin_type,
			"title": label if label != "" else (str(mapped.get("title", name)) if mapped.has("title") else name),
			"pos": [px, py],
			"params": mapped.get("params", {}),
		})

	if kinema_nodes.is_empty():
		return {}

	for lp in link_ptrs:
		var lblk: Dictionary = by_old.get(lp, {})
		if lblk.is_empty():
			continue
		var lst := _struct_for_block(ctx, lblk)
		var loff := int(lblk["offset"])
		var from_sock := _read_ptr(ctx, lst, loff, "fromsock")
		var to_sock := _read_ptr(ctx, lst, loff, "tosock")
		if not sock_info_by_ptr.has(from_sock) or not sock_info_by_ptr.has(to_sock):
			continue
		var f_info: Dictionary = sock_info_by_ptr[from_sock]
		var t_info: Dictionary = sock_info_by_ptr[to_sock]
		var f_np := int(f_info["node_ptr"])
		var t_np := int(t_info["node_ptr"])
		if not node_id_by_ptr.has(f_np) or not node_id_by_ptr.has(t_np):
			continue
		var mapped_from := _map_output_port(str(node_type_by_ptr[f_np]), str(f_info["name"]))
		var mapped_to := _map_input_port(str(node_type_by_ptr[t_np]), str(t_info["name"]))
		if mapped_from == "" or mapped_to == "":
			continue
		kinema_links.append({
			"from": str(node_id_by_ptr[f_np]),
			"from_port": mapped_from,
			"to": str(node_id_by_ptr[t_np]),
			"to_port": mapped_to,
		})

	return {"nodes": kinema_nodes, "links": kinema_links}


static func _read_sockets(ctx: Dictionary, node_st: Dictionary, node_off: int, list_name: String) -> Array:
	var out: Array = []
	var by_old: Dictionary = ctx["by_old"]
	for sp in _read_listbase_ptrs(ctx, node_st, node_off, list_name):
		var sblk: Dictionary = by_old.get(sp, {})
		if sblk.is_empty():
			continue
		var sst := _struct_for_block(ctx, sblk)
		var soff := int(sblk["offset"])
		var sname := _read_str(ctx, sst, soff, "name")
		var val_ptr := _read_ptr(ctx, sst, soff, "default_value")
		var val: Variant = null
		if val_ptr != 0 and by_old.has(val_ptr):
			var vblk: Dictionary = by_old[val_ptr]
			var vst := _struct_for_block(ctx, vblk)
			var voff := int(vblk["offset"])
			var vtype := str(vst.get("name", ""))
			match vtype:
				"bNodeSocketValueRGBA":
					var arr := _read_float_array(ctx, vst, voff, "value", 4)
					if arr.size() >= 3:
						val = Color(clampf(arr[0], 0.0, 1.0), clampf(arr[1], 0.0, 1.0), clampf(arr[2], 0.0, 1.0), clampf(arr[3] if arr.size() >= 4 else 1.0, 0.0, 1.0))
				"bNodeSocketValueFloat":
					val = _read_float(ctx, vst, voff, "value", 0.0)
				"bNodeSocketValueInt":
					val = _read_int(ctx, vst, voff, "value", 0)
				"bNodeSocketValueBoolean":
					val = _read_int(ctx, vst, voff, "value", 0) != 0
				"bNodeSocketValueVector":
					val = _read_float_array(ctx, vst, voff, "value", 3)
		out.append({"ptr": sp, "name": sname, "default": val})
	return out


static func _sock_default(inputs: Array, names: PackedStringArray, fallback: Variant) -> Variant:
	for s_var in inputs:
		var s := s_var as Dictionary
		if str(s.get("name", "")) in names and s.get("default") != null:
			return s["default"]
	return fallback


static func _map_blender_node(ctx: Dictionary, idname: String, custom1: int, storage_ptr: int, id_ptr: int, inputs: Array, patch: Dictionary) -> Dictionary:
	var by_old: Dictionary = ctx["by_old"]
	match idname:
		"ShaderNodeOutputMaterial":
			return {"type": "material_output", "title": "Material Output", "params": {}}
		"ShaderNodeBsdfPrincipled":
			var bc: Variant = _sock_default(inputs, PackedStringArray(["Base Color"]), null)
			var met := float(_sock_default(inputs, PackedStringArray(["Metallic"]), patch.get("metallic", 0.0)))
			var rough := float(_sock_default(inputs, PackedStringArray(["Roughness"]), patch.get("roughness", 0.42)))
			var spec := float(_sock_default(inputs, PackedStringArray(["Specular IOR Level", "Specular"]), patch.get("metallic_specular", 0.5)))
			var alpha := float(_sock_default(inputs, PackedStringArray(["Alpha"]), patch.get("alpha", 1.0)))
			var coat := float(_sock_default(inputs, PackedStringArray(["Coat Weight", "Clearcoat"]), 0.0))
			var coat_r := float(_sock_default(inputs, PackedStringArray(["Coat Roughness", "Clearcoat Roughness"]), 0.15))
			var trans := float(_sock_default(inputs, PackedStringArray(["Transmission Weight", "Transmission"]), 0.0))
			var em_col_var: Variant = _sock_default(inputs, PackedStringArray(["Emission Color", "Emission"]), Color.BLACK)
			var em_str := float(_sock_default(inputs, PackedStringArray(["Emission Strength"]), 0.0))
			var bc_hex := "#" + (bc as Color).to_html(false).to_upper() if bc is Color else str(patch.get("albedo_color", "#B8BCC2"))
			var em_hex := "#" + (em_col_var as Color).to_html(false).to_upper() if em_col_var is Color else "#000000"
			var ref_on := trans > 0.05
			if ref_on and alpha >= 0.999:
				alpha = clampf(1.0 - trans * 0.78, 0.08, 1.0)
			var params := {
				"albedo_color": bc_hex,
				"metallic": clampf(met, 0.0, 1.0),
				"roughness": clampf(rough, 0.0, 1.0),
				"metallic_specular": clampf(spec, 0.0, 1.0),
				"alpha": clampf(alpha, 0.0, 1.0),
				"clearcoat": clampf(coat, 0.0, 1.0),
				"clearcoat_roughness": clampf(coat_r, 0.0, 1.0),
				"refraction_enabled": ref_on,
				"refraction_scale": 0.08 if ref_on else 0.05,
				"emission_color": em_hex,
				"emission_energy": clampf(em_str, 0.0, 10.0),
				"shading": "pbr",
			}
			for k in params.keys():
				patch[k] = params[k]
			return {"type": "principled_bsdf", "title": "Principled BSDF", "params": params}
		"ShaderNodeEmission":
			var ec: Variant = _sock_default(inputs, PackedStringArray(["Color"]), Color.WHITE)
			var es := float(_sock_default(inputs, PackedStringArray(["Strength"]), 1.0))
			var params := {
				"albedo_color": "#0A0A0A",
				"metallic": 0.0, "roughness": 0.5, "metallic_specular": 0.5, "alpha": 1.0,
				"clearcoat": 0.0, "clearcoat_roughness": 0.15, "refraction_enabled": false, "refraction_scale": 0.05,
				"emission_color": "#" + (ec as Color).to_html(false).to_upper() if ec is Color else "#FFFFFF",
				"emission_energy": clampf(es, 0.0, 10.0),
				"shading": "pbr",
			}
			for k in params.keys():
				patch[k] = params[k]
			return {"type": "principled_bsdf", "title": "Emission (Principled)", "params": params}
		"ShaderNodeBsdfGlass":
			var gc: Variant = _sock_default(inputs, PackedStringArray(["Color"]), Color(0.86, 0.91, 0.95))
			var gr := float(_sock_default(inputs, PackedStringArray(["Roughness"]), 0.05))
			var params := {
				"albedo_color": "#" + (gc as Color).to_html(false).to_upper() if gc is Color else "#DCE8F2",
				"metallic": 0.0, "roughness": clampf(gr, 0.0, 1.0), "metallic_specular": 0.9,
				"alpha": 0.18, "clearcoat": 0.9, "clearcoat_roughness": 0.04,
				"refraction_enabled": true, "refraction_scale": 0.08,
				"emission_color": "#000000", "emission_energy": 0.0, "shading": "pbr",
			}
			for k in params.keys():
				patch[k] = params[k]
			return {"type": "principled_bsdf", "title": "Glass BSDF (Principled)", "params": params}
		"ShaderNodeBsdfDiffuse", "ShaderNodeBsdfGlossy":
			var dc: Variant = _sock_default(inputs, PackedStringArray(["Color"]), Color(0.72, 0.74, 0.76))
			var dr := float(_sock_default(inputs, PackedStringArray(["Roughness"]), 0.5 if idname == "ShaderNodeBsdfDiffuse" else 0.18))
			var params := {
				"albedo_color": "#" + (dc as Color).to_html(false).to_upper() if dc is Color else "#B8BCC2",
				"metallic": 0.95 if idname == "ShaderNodeBsdfGlossy" else 0.0,
				"roughness": clampf(dr, 0.0, 1.0), "metallic_specular": 0.5, "alpha": 1.0,
				"clearcoat": 0.0, "clearcoat_roughness": 0.15, "refraction_enabled": false, "refraction_scale": 0.05,
				"emission_color": "#000000", "emission_energy": 0.0, "shading": "pbr",
			}
			for k in params.keys():
				patch[k] = params[k]
			return {"type": "principled_bsdf", "title": "Principled BSDF", "params": params}
		"ShaderNodeTexNoise":
			return {
				"type": "noise_texture", "title": "Noise Texture",
				"params": {
					"scale": clampf(float(_sock_default(inputs, PackedStringArray(["Scale"]), 5.0)), 0.1, 40.0),
					"detail": clampi(int(round(float(_sock_default(inputs, PackedStringArray(["Detail"]), 3.0)))), 1, 6),
					"contrast": 1.0,
				},
			}
		"ShaderNodeTexChecker":
			var c1: Variant = _sock_default(inputs, PackedStringArray(["Color1"]), Color(0.9, 0.91, 0.93))
			var c2: Variant = _sock_default(inputs, PackedStringArray(["Color2"]), Color(0.15, 0.16, 0.19))
			return {
				"type": "checker_texture", "title": "Checker Texture",
				"params": {
					"scale": clampf(float(_sock_default(inputs, PackedStringArray(["Scale"]), 5.0)), 0.5, 32.0),
					"color1": "#" + (c1 as Color).to_html(false).to_upper() if c1 is Color else "#E6E9ED",
					"color2": "#" + (c2 as Color).to_html(false).to_upper() if c2 is Color else "#262930",
				},
			}
		"ShaderNodeTexVoronoi":
			return {
				"type": "voronoi_texture", "title": "Voronoi Texture",
				"params": {"scale": clampf(float(_sock_default(inputs, PackedStringArray(["Scale"]), 5.0)), 0.5, 32.0)},
			}
		"ShaderNodeTexImage":
			var rel := _resolve_blend_image(ctx, id_ptr)
			if rel != "" and str(patch.get("albedo_texture", "")) == "":
				patch["albedo_texture"] = rel
			return {"type": "image_texture", "title": "Image Texture", "params": {"slot": "albedo_texture", "path": rel}}
		"ShaderNodeValToRGB":
			var ramp := {"color_a": "#141820", "color_b": "#DCE8F2", "pos_a": 0.15, "pos_b": 0.85}
			if storage_ptr != 0 and by_old.has(storage_ptr):
				var cb := _read_colorband(ctx, by_old[storage_ptr])
				if not cb.is_empty():
					ramp = cb
			return {"type": "color_ramp", "title": "Color Ramp", "params": ramp}
		"ShaderNodeMix", "ShaderNodeMixRGB":
			var blend_mode := _blender_mix_mode(ctx, custom1, storage_ptr)
			var fac := clampf(float(_sock_default(inputs, PackedStringArray(["Factor", "Fac"]), 0.5)), 0.0, 1.0)
			var ca: Variant = _sock_default(inputs, PackedStringArray(["A", "Color1"]), Color(0.5, 0.5, 0.5))
			var cb: Variant = _sock_default(inputs, PackedStringArray(["B", "Color2"]), Color.WHITE)
			return {
				"type": "mix_color", "title": "Mix Color",
				"params": {
					"mode": blend_mode, "fac": fac,
					"color_a": "#" + (ca as Color).to_html(false).to_upper() if ca is Color else "#808080",
					"color_b": "#" + (cb as Color).to_html(false).to_upper() if cb is Color else "#FFFFFF",
				},
			}
		"ShaderNodeMath":
			var op := _blender_math_op(custom1)
			var va := float(_sock_default(inputs, PackedStringArray(["Value"]), 0.5))
			return {"type": "math", "title": "Math", "params": {"op": op, "a": va, "b": 0.5}}
		"ShaderNodeFresnel":
			return {"type": "fresnel", "title": "Fresnel", "params": {"power": clampf(float(_sock_default(inputs, PackedStringArray(["IOR"]), 1.45)) * 2.0, 0.2, 12.0)}}
		"ShaderNodeValue":
			return {"type": "value", "title": "Value", "params": {"value": 0.5}}
		"ShaderNodeRGB":
			return {"type": "rgb", "title": "RGB Color", "params": {"color": "#B8BCC2"}}
		"ShaderNodeTexCoord":
			return {"type": "uv_mapping", "title": "Texture Coordinate", "params": {"scale_x": 1.0, "scale_y": 1.0, "offset_x": 0.0, "offset_y": 0.0, "space": "uv"}}
		"ShaderNodeMapping":
			var sc: Variant = _sock_default(inputs, PackedStringArray(["Scale"]), [1.0, 1.0, 1.0])
			var loc: Variant = _sock_default(inputs, PackedStringArray(["Location"]), [0.0, 0.0, 0.0])
			var sx := float((sc as Array)[0]) if sc is Array and (sc as Array).size() >= 1 else 1.0
			var sy := float((sc as Array)[1]) if sc is Array and (sc as Array).size() >= 2 else 1.0
			var ox := float((loc as Array)[0]) if loc is Array and (loc as Array).size() >= 1 else 0.0
			var oy := float((loc as Array)[1]) if loc is Array and (loc as Array).size() >= 2 else 0.0
			return {"type": "uv_mapping", "title": "Mapping", "params": {"scale_x": sx, "scale_y": sy, "offset_x": ox, "offset_y": oy, "space": "uv"}}
		"ShaderNodeNormalMap", "ShaderNodeBump":
			return {"type": "normal_map", "title": "Normal Map", "params": {"strength": clampf(float(_sock_default(inputs, PackedStringArray(["Strength"]), 1.0)), 0.0, 3.0)}}
	return {}


static func _map_output_port(node_idname: String, sock_name: String) -> String:
	match node_idname:
		"ShaderNodeBsdfPrincipled", "ShaderNodeEmission", "ShaderNodeBsdfGlass", "ShaderNodeBsdfDiffuse", "ShaderNodeBsdfGlossy":
			return "BSDF"
		"ShaderNodeTexNoise":
			return "Color" if sock_name == "Color" else "Fac"
		"ShaderNodeTexChecker":
			return "Fac" if sock_name == "Fac" else "Color"
		"ShaderNodeTexVoronoi":
			return "Color" if sock_name == "Color" else "Distance"
		"ShaderNodeTexImage":
			if sock_name == "Alpha":
				return "Alpha"
			return "Color"
		"ShaderNodeValToRGB":
			return "Color"
		"ShaderNodeMix", "ShaderNodeMixRGB":
			return "Result"
		"ShaderNodeMath":
			return "Value"
		"ShaderNodeFresnel":
			return "Fac"
		"ShaderNodeValue":
			return "Value"
		"ShaderNodeRGB":
			return "Color"
		"ShaderNodeTexCoord", "ShaderNodeMapping":
			return "Vector"
		"ShaderNodeNormalMap", "ShaderNodeBump":
			return "Normal"
	return ""


static func _map_input_port(node_idname: String, sock_name: String) -> String:
	match node_idname:
		"ShaderNodeOutputMaterial":
			if sock_name == "Surface":
				return "Surface"
		"ShaderNodeBsdfPrincipled":
			match sock_name:
				"Base Color": return "Base Color"
				"Metallic": return "Metallic"
				"Roughness": return "Roughness"
				"Specular IOR Level", "Specular": return "Specular"
				"Alpha": return "Alpha"
				"Coat Weight", "Clearcoat": return "Clearcoat"
				"Emission Color", "Emission": return "Emission"
				"Emission Strength": return "Emission Strength"
				"Normal": return "Normal"
				"AO": return "AO"
		"ShaderNodeEmission":
			return "Emission" if sock_name == "Color" else ("Emission Strength" if sock_name == "Strength" else "")
		"ShaderNodeBsdfGlass", "ShaderNodeBsdfDiffuse", "ShaderNodeBsdfGlossy":
			return "Base Color" if sock_name == "Color" else ("Roughness" if sock_name == "Roughness" else "")
		"ShaderNodeTexNoise", "ShaderNodeTexVoronoi":
			return "Scale" if sock_name == "Scale" else ("Vector" if sock_name == "Vector" else "")
		"ShaderNodeTexChecker":
			if sock_name in ["Vector", "Color1", "Color2", "Scale"]:
				return sock_name
		"ShaderNodeTexImage":
			return "Vector" if sock_name == "Vector" else ""
		"ShaderNodeValToRGB":
			return "Fac" if sock_name == "Fac" else ""
		"ShaderNodeMix", "ShaderNodeMixRGB":
			if sock_name in ["Factor", "Fac"]: return "Fac"
			if sock_name in ["A", "Color1"]: return "A"
			if sock_name in ["B", "Color2"]: return "B"
		"ShaderNodeMath":
			return "Value B" if sock_name == "Value_001" else "Value A"
		"ShaderNodeNormalMap":
			return "Color" if sock_name == "Color" else ""
		"ShaderNodeBump":
			return "Color" if sock_name == "Height" else ""
	return ""


static func _read_colorband(ctx: Dictionary, cb_blk: Dictionary) -> Dictionary:
	var st := _struct_for_block(ctx, cb_blk)
	var off := int(cb_blk["offset"])
	var tot := clampi(_read_int(ctx, st, off, "tot", 0), 0, 32)
	if tot < 2:
		return {}
	var data_f := _field(ctx, st, off, "data")
	var cbdata_st := _struct_by_name(ctx, "CBData")
	if data_f.is_empty() or cbdata_st.is_empty():
		return {}
	var elem_size := int(cbdata_st.get("size", 0))
	var base := int(data_f["abs_off"])
	var stops := [base, base + (tot - 1) * elem_size]
	var colors: Array[String] = []
	var poses: Array[float] = []
	for s_off in stops:
		var r := clampf(_read_float(ctx, cbdata_st, s_off, "r", 0.0), 0.0, 1.0)
		var g := clampf(_read_float(ctx, cbdata_st, s_off, "g", 0.0), 0.0, 1.0)
		var b := clampf(_read_float(ctx, cbdata_st, s_off, "b", 0.0), 0.0, 1.0)
		colors.append("#" + Color(r, g, b).to_html(false).to_upper())
		poses.append(clampf(_read_float(ctx, cbdata_st, s_off, "pos", 0.5), 0.0, 1.0))
	return {"color_a": colors[0], "color_b": colors[1], "pos_a": poses[0], "pos_b": maxf(poses[0] + 0.01, poses[1])}


static func _blender_mix_mode(ctx: Dictionary, custom1: int, storage_ptr: int) -> String:
	var mode_id := custom1
	var by_old: Dictionary = ctx["by_old"]
	if storage_ptr != 0 and by_old.has(storage_ptr):
		var blk: Dictionary = by_old[storage_ptr]
		var st := _struct_for_block(ctx, blk)
		mode_id = _read_int(ctx, st, int(blk["offset"]), "blend_type", custom1)
	if mode_id == 1:
		return "add"
	if mode_id == 3:
		return "multiply"
	return "mix"


static func _blender_math_op(op_id: int) -> String:
	match op_id:
		0: return "add"
		1: return "subtract"
		2: return "multiply"
		3: return "divide"
		10: return "power"
	return "multiply"


static func _resolve_blend_image(ctx: Dictionary, img_ptr: int) -> String:
	if img_ptr == 0:
		return ""
	var saved: Dictionary = ctx["saved_images"]
	if saved.has(img_ptr):
		return str(saved[img_ptr])
	var by_old: Dictionary = ctx["by_old"]
	var iblk: Dictionary = by_old.get(img_ptr, {})
	if iblk.is_empty():
		return ""
	var project_dir := str(ctx.get("project_dir", ""))
	if project_dir == "":
		return ""

	var ist := _struct_for_block(ctx, iblk)
	var ioff := int(iblk["offset"])
	var img_name := _read_str(ctx, ist, ioff, "id.name")
	if img_name.begins_with("IM"):
		img_name = img_name.substr(2)
	var filepath := _read_str(ctx, ist, ioff, "filepath")

	# 1) Try packed image bytes inside the .blend file.
	var pf_ptr := _read_ptr(ctx, ist, ioff, "packedfile")
	if pf_ptr == 0:
		var pf_ptrs := _read_listbase_ptrs(ctx, ist, ioff, "packedfiles")
		if not pf_ptrs.is_empty():
			var ipf_blk: Dictionary = by_old.get(pf_ptrs[0], {})
			if not ipf_blk.is_empty():
				var ipf_st := _struct_for_block(ctx, ipf_blk)
				pf_ptr = _read_ptr(ctx, ipf_st, int(ipf_blk["offset"]), "packedfile")
	if pf_ptr != 0 and by_old.has(pf_ptr):
		var pf_blk: Dictionary = by_old[pf_ptr]
		var pf_st := _struct_for_block(ctx, pf_blk)
		var pf_off := int(pf_blk["offset"])
		var size := _read_int(ctx, pf_st, pf_off, "size", 0)
		var data_ptr := _read_ptr(ctx, pf_st, pf_off, "data")
		if size > 0 and data_ptr != 0 and by_old.has(data_ptr):
			var dblk: Dictionary = by_old[data_ptr]
			var bytes: PackedByteArray = ctx["bytes"]
			var doff := int(dblk["offset"])
			var slice_len := mini(size, int(dblk["len"]))
			if slice_len > 0 and doff + slice_len <= bytes.size():
				var raw_img := bytes.slice(doff, doff + slice_len)
				var img := _load_image_from_unknown_bytes(raw_img)
				if img != null and not img.is_empty():
					var rel := _save_project_png(img, project_dir, "blend_" + img_name)
					saved[img_ptr] = rel
					return rel

	# 2) Fallback: resolve external image path relative to .blend file directory.
	if filepath != "":
		var clean := filepath.replace("\\", "/")
		if clean.begins_with("//"):
			clean = str(ctx["blend_dir"]).path_join(clean.substr(2))
		elif not clean.is_absolute_path():
			clean = str(ctx["blend_dir"]).path_join(clean)
		if FileAccess.file_exists(clean):
			var img := Image.load_from_file(clean)
			if img != null and not img.is_empty():
				var rel := _save_project_png(img, project_dir, "blend_" + img_name)
				saved[img_ptr] = rel
				return rel
	return ""


static func _load_image_from_unknown_bytes(raw: PackedByteArray) -> Image:
	var img := Image.new()
	if raw.size() >= 8 and raw[0] == 0x89 and raw[1] == 0x50 and raw[2] == 0x4E and raw[3] == 0x47:
		if img.load_png_from_buffer(raw) == OK:
			return img
	if raw.size() >= 3 and raw[0] == 0xFF and raw[1] == 0xD8 and raw[2] == 0xFF:
		if img.load_jpg_from_buffer(raw) == OK:
			return img
	if raw.size() >= 12 and raw.slice(0, 4).get_string_from_ascii() == "RIFF" and raw.slice(8, 12).get_string_from_ascii() == "WEBP":
		if img.load_webp_from_buffer(raw) == OK:
			return img
	if img.load_tga_from_buffer(raw) == OK:
		return img
	if img.load_bmp_from_buffer(raw) == OK:
		return img
	return null


static func _save_project_png(img: Image, project_dir: String, base_name: String) -> String:
	var dir := project_dir.path_join("textures/materials")
	DirAccess.make_dir_recursive_absolute(dir)
	var stem := ""
	for i in range(base_name.length()):
		var ch := base_name[i]
		if (ch >= "a" and ch <= "z") or (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9") or ch == "_":
			stem += ch
		elif ch == " " or ch == "-" or ch == ".":
			stem += "_"
	if stem == "":
		stem = "blend_tex"
	var fname := stem + ".png"
	var n := 2
	while FileAccess.file_exists(dir.path_join(fname)):
		fname = "%s_%d.png" % [stem, n]
		n += 1
	if img.save_png(dir.path_join(fname)) != OK:
		return ""
	return "textures/materials/" + fname
