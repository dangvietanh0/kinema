extends Node
## Persistent, validated user settings.
##
## Every key has a typed default. Values are clamped on read, so a hand-edited
## or corrupted file can never push the editor into an unrenderable state.
## Writes are atomic: the new document is written to `<path>.tmp` and renamed
## over the old one, and a file that fails to parse is moved aside as `.bak`
## so the user's settings are never silently destroyed.

signal changed(key: String, value: Variant)

const DEFAULTS := {
	"display.layout": "auto",
	"display.orientation": "auto",
	"display.user_scale": 1.0,
	"display.safe_area_preview": false,
	"display.keep_screen_on": true,
	"display.fullscreen": false,
	"editor.autosave_seconds": 30,
	"editor.workspace": "scene",
	## The three canonical workspaces. `editor.workspace` remains the 0.1.5
	## compatibility key; `ui.workspace` is the canonical one.
	"ui.workspace": "scene",
	"ui.rig_float.rect": {},
	"ui.render_float.rect": {},
	"ui.rig_float.expanded": true,
	"ui.render_float.expanded": true,
	"ui.graph_tracks_expanded": true,
	"ui.graph_library_expanded": true,
	"ui.graph_strip_expanded": false,
	"ui.material_library_expanded": true,
	## 0 keeps the automatic canvas fill; a positive value is the explicit
	## canvas height in dp, restored by the Graph workspace and clamped there.
	"ui.graph.canvas_height": 0.0,
	"ui.timeline.channel": "position",
	## Expanded Scene band height. The workspace clamps it to 120 dp-35% of
	## the live surface, so this stays a plain desired value.
	"ui.timeline.band_height": 120.0,
	"editor.confirm_delete": true,
	"editor.gizmo_size": 1.25,
	"editor.translate_snap": 0.25,
	"editor.rotate_snap": 15.0,
	"editor.scale_snap": 0.25,
	"editor.default_interpolation": "cubic",
	"editor.timeline_default": "dope",
	"editor.show_fps": true,
	"editor.reduce_motion": false,
	## On-screen move/look joystick in the viewport and the camera view.
	"editor.joystick": false,
	"editor.haptics": false,
	"editor.graph_tab": "ease",
	"editor.collapsed_sections": [],
	"editor.scene_panel_expanded": true,
	## Scene panel collapse state. `editor.collapsed_sections` remains the
	## 0.1.5 compatibility key; these are the canonical per-panel switches.
	"ui.scene.outliner_expanded": true,
	"ui.scene.inspector_expanded": true,
	"ui.scene.outliner_hidden": false,
	"ui.scene.inspector_hidden": false,
	"ui.scene.column_width": 240.0,
	"editor.project_sort": "recent",
	"performance.overlay": "compact",
	"performance.frame_graph": false,
	"performance.adaptive_quality": true,
	"performance.target_fps": 60,
	"performance.min_preview_scale": 0.6,
	"performance.preview_update": "on_demand",
	"performance.preview_cap": 1920,
	"performance.max_fps": 60,
	"performance.vsync": true,
	"render.mode": "still",
	"render.resolution": 1920,
	"render.msaa": 2,
	"render.transparent": false,
	"render.start_frame": 0,
	"render.end_frame": -1,
	"render.output_dir": "user://renders",
	"render.opt_preset": "balanced",
	"render.opt_shadows": true,
	"render.opt_gi": false,
	"render.opt_scale": 1.0,
	"render.reuse_probe": true,
	"import.scale": 1.0,
	"import.materials": true,
	"import.textures": true,
	"media.proxy_fps": 12,
	"media.proxy_max_width": 1280,
	"rig.show_overlay": true,
	## Beta features (Settings > Beta features). Off until switched on.
	"beta.motion_tracking": false,
	## Customized defaults for the editable curve families, keyed by base
	## family. Empty means the factory parameters win.
	"curve_presets.bounce": {},
	"curve_presets.elastic": {},
	"curve_presets.back": {},
	"curve_presets.spring": {},
}

const ENUMS := {
	"display.layout": ["auto", "compact", "studio", "desktop"],
	"display.orientation": ["auto", "portrait", "landscape"],
	"editor.default_interpolation": ["linear", "cubic"],
	"editor.timeline_default": ["dope", "graph"],
	"editor.graph_tab": ["ease", "value", "speed"],
	"editor.workspace": ["scene", "graph", "material", "shading", "rig", "animate", "render"],
	"ui.workspace": ["scene", "graph", "material"],
	"editor.project_sort": ["recent", "name"],
	"performance.overlay": ["off", "compact", "full"],
	"performance.preview_update": ["on_demand", "always"],
	"render.mode": ["still", "sequence", "preview"],
	"render.opt_preset": ["fast", "balanced", "full"],
	"media.proxy_fps": [6, 12, 24],
	"media.proxy_max_width": [640, 960, 1280, 1920],
	"ui.timeline.channel": ["position", "rotation", "scale"],
}

const RANGES := {
	"display.user_scale": Vector2(0.50, 2.00),
	"editor.autosave_seconds": Vector2(0, 600),
	"editor.gizmo_size": Vector2(0.5, 2.0),
	"editor.translate_snap": Vector2(0.01, 10.0),
	"editor.rotate_snap": Vector2(1.0, 90.0),
	"editor.scale_snap": Vector2(0.01, 1.0),
	"performance.target_fps": Vector2(15, 240),
	"performance.min_preview_scale": Vector2(0.25, 1.0),
	"performance.preview_cap": Vector2(480, 7680),
	"performance.max_fps": Vector2(15, 240),
	"render.resolution": Vector2(480, 7680),
	"render.msaa": Vector2(0, 4),
	"render.start_frame": Vector2(0, 1000000),
	"render.end_frame": Vector2(-1, 1000000),
	"import.scale": Vector2(0.001, 1000.0),
	"media.proxy_fps": Vector2(6, 24),
	"media.proxy_max_width": Vector2(640, 1920),
}

var settings_path := "user://settings.json"
var last_error := ""
var _values: Dictionary = {}
var _loaded := false
## Keys the user or a saved file made explicit. Only these are written back:
## materializing a default must never turn it into a remembered choice.
var _explicit_keys: Dictionary = {}


func _ready() -> void:
	load_settings()


func load_settings() -> void:
	_values = DEFAULTS.duplicate(true)
	_explicit_keys.clear()
	last_error = ""
	_loaded = true
	if not FileAccess.file_exists(settings_path):
		return
	var file := FileAccess.open(settings_path, FileAccess.READ)
	if file == null:
		last_error = "Settings could not be read. Defaults are in use."
		return
	var text := file.get_as_text()
	file.close()
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		last_error = "Settings were damaged and have been reset."
		_backup_bad_file()
		return
	for raw_key in parsed.keys():
		var key := str(raw_key)
		if DEFAULTS.has(key):
			_values[key] = _coerce(key, parsed[raw_key])
			_explicit_keys[key] = true


func save_settings() -> bool:
	last_error = ""
	var tmp := settings_path + ".tmp"
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		last_error = "Settings could not be saved."
		return false
	var out: Dictionary = {}
	for key in _explicit_keys.keys():
		if _values.has(key):
			out[key] = _values[key]
	file.store_string(JSON.stringify(out, "\t"))
	file.close()
	DirAccess.remove_absolute(settings_path)
	var err := DirAccess.rename_absolute(tmp, settings_path)
	if err != OK:
		last_error = "Settings could not be saved."
		return false
	return true


func get_value(key: String, default: Variant = null) -> Variant:
	if not _loaded:
		load_settings()
	var fallback: Variant = DEFAULTS[key] if DEFAULTS.has(key) else default
	if not _values.has(key):
		return _duplicate_default(fallback)
	return _values[key]


func set_value(key: String, value: Variant, save: bool = true) -> void:
	if not _loaded:
		load_settings()
	if not DEFAULTS.has(key):
		return
	var coerced: Variant = _coerce(key, value)
	# Mark before the equality early-return: choosing the default explicitly
	# must be remembered, not discarded as "already this value".
	_explicit_keys[key] = true
	if _values.has(key) and _values[key] == coerced and typeof(_values[key]) == typeof(coerced):
		if save:
			save_settings()
		return
	_values[key] = coerced
	if save:
		save_settings()
	changed.emit(key, coerced)


func has_explicit(key: String) -> bool:
	if not _loaded:
		load_settings()
	return _explicit_keys.has(key)


func clear_value(key: String, save := true) -> void:
	if not DEFAULTS.has(key):
		return
	_values[key] = _duplicate_default(DEFAULTS[key])
	_explicit_keys.erase(key)
	if save:
		save_settings()
	changed.emit(key, _values[key])


func reset_section(section: String) -> void:
	for key in DEFAULTS.keys():
		if not str(key).begins_with(section + "."):
			continue
		_values[key] = _duplicate_default(DEFAULTS[key])
		_explicit_keys.erase(key)
		changed.emit(key, _values[key])
	save_settings()


func reset_all() -> void:
	_values = DEFAULTS.duplicate(true)
	_explicit_keys.clear()
	for key in DEFAULTS.keys():
		changed.emit(key, _values[key])
	save_settings()


func keys() -> Array:
	return DEFAULTS.keys()


func defaults() -> Dictionary:
	return DEFAULTS.duplicate(true)


func _coerce(key: String, value: Variant) -> Variant:
	var default: Variant = DEFAULTS[key]
	match typeof(default):
		TYPE_BOOL:
			if value is bool:
				return value
			if value is float or value is int:
				return absf(float(value)) > 0.0001
			return default
		TYPE_INT:
			var number := 0
			if value is float or value is int:
				number = int(round(float(value)))
			elif value is String and (value as String).is_valid_int():
				number = (value as String).to_int()
			else:
				number = int(default)
			if RANGES.has(key):
				var range_value: Vector2 = RANGES[key]
				number = clampi(number, int(range_value.x), int(range_value.y))
			if ENUMS.has(key):
				return number
			return number
		TYPE_FLOAT:
			var number := 0.0
			if value is float or value is int:
				number = float(value)
			elif value is String and (value as String).is_valid_float():
				number = (value as String).to_float()
			else:
				number = float(default)
			if RANGES.has(key):
				var range_value: Vector2 = RANGES[key]
				number = clampf(number, range_value.x, range_value.y)
			return number
		TYPE_STRING:
			var text := str(value) if value != null else str(default)
			if ENUMS.has(key):
				var allowed: Array = ENUMS[key]
				return text if text in allowed else str(default)
			return text
		TYPE_ARRAY:
			if value is Array:
				var out: Array = []
				for item in value:
					out.append(str(item))
				return out
			return _duplicate_default(default)
		TYPE_DICTIONARY:
			if value is Dictionary:
				return value.duplicate(true)
			return _duplicate_default(default)
	return _duplicate_default(default)


func _duplicate_default(value: Variant) -> Variant:
	if value is Array or value is Dictionary:
		return value.duplicate(true)
	return value


func _backup_bad_file() -> void:
	if not FileAccess.file_exists(settings_path):
		return
	DirAccess.remove_absolute(settings_path + ".bak")
	DirAccess.rename_absolute(settings_path, settings_path + ".bak")
