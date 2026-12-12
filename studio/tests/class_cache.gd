extends Control

const CACHE := "res://android/class_cache/global_script_class_cache.cfg"
const BASALT := "res://basalt_ui"

var _failures := 0

func _check(ok: bool, message: String) -> void:
	if not ok:
		_failures += 1
		printerr("CLASS CACHE FAIL: " + message)
	else:
		print("CLASS CACHE OK: " + message)

func _ready() -> void:
	_check(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(BASALT)),
		"basalt_ui is vendored at res://basalt_ui")
	var cf := ConfigFile.new()
	_check(cf.load(CACHE) == OK, "the committed class cache loads")
	var entries: Array = cf.get_value("", "list", [])
	_check(entries.size() == 22, "the cache lists 22 Basalt classes")
	var names := {}
	for entry in entries:
		if entry is Dictionary:
			names[str(entry.get("class", ""))] = entry
	for required in ["BSPreset", "BSTokens", "BSTheme", "BSThemeApplier", "BSButton",
			"BSPanel", "BSIcon", "BSSegmented", "BSBadge", "BSSection", "BSListItem",
			"BSToggle", "BSSlider", "BSKnob", "BSVectorField", "BSFormField",
			"BSSpinner", "BSSheet", "BSToast", "BSPressable", "BSGlyphs", "BSIcons"]:
		_check(names.has(required), "cache contains %s" % required)
		if names.has(required):
			var entry: Dictionary = names[required]
			_check(str(entry.get("path", "")).begins_with("res://basalt_ui/"),
				"%s points into basalt_ui" % required)
			_check(str(entry.get("language", "")) == "GDScript", "%s is GDScript" % required)
			var path := str(entry.get("path", ""))
			var source := FileAccess.get_file_as_string(path)
			var base := str(entry.get("base", ""))
			_check(source != "", "%s source exists" % required)
			_check(base != "" and source.contains("extends " + base),
				"%s base matches its script" % required)
	print("CLASS CACHE RESULT: %d failures" % _failures)
	get_tree().quit(1 if _failures > 0 else 0)
