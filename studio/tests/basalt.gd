extends Control

const PRESET := "res://src/ui/basalt_kinema.tres"

var _failures := 0

func _check(ok: bool, message: String) -> void:
	if not ok:
		_failures += 1
		printerr("BASALT FAIL: " + message)
	else:
		print("BASALT OK: " + message)

func _ready() -> void:
	var preset = load(PRESET)
	_check(preset is BSPreset, "basalt_kinema.tres is a BSPreset")
	if not preset is BSPreset:
		print("BASALT RESULT: %d failures" % _failures)
		get_tree().quit(1)
		return
	_check(preset.toggle_shape == 0, "toggle corners are square")
	_check(preset.density == -1, "density follows the device")
	_check(preset.danger.to_html(false) == "e5706b", "danger is the Prodot Studio red")
	_check(preset.screen.to_html(false) == "000000", "screen is pure black")
	_check(preset.panel.to_html(false) == "060606", "panel matches Kit.SURFACE")
	_check(preset.field.to_html(false) == "0c0c0c", "field matches Kit.SURFACE_2")
	_check(preset.line.to_html(false) == "242424", "line matches Kit.BORDER_SOFT")
	_check(preset.line_strong.to_html(false) == "666666", "control border matches Kit.CONTROL_BORDER")
	_check(preset.text.to_html(false) == "ebebeb", "text matches Kit.TEXT")
	_check(preset.font_regular is FontFile, "regular font is an embedded FontFile")
	_check(preset.font_regular.get_font_name() == "IBM Plex Sans",
		"regular font family is IBM Plex Sans")
	_check(preset.font_regular.get_font_style_name() == "Regular",
		"regular font style is Regular")
	_check(preset.font_bold is FontFile, "bold font is an embedded FontFile")
	_check(preset.font_bold.get_font_name().contains("IBM Plex Sans"),
		"bold font family is IBM Plex Sans")
	_check(preset.font_bold.get_font_style_name() == "SemiBold",
		"bold font style is SemiBold")
	var packed: PackedScene = load("res://src/app/main.tscn")
	var main := packed.instantiate()
	add_child(main)
	await get_tree().process_frame
	var appliers := main.find_children("*", "BSThemeApplier", true, false)
	_check(appliers.size() == 1, "exactly one BSThemeApplier is mounted in main.tscn")
	if appliers.size() == 1:
		_check(appliers[0].preset != null and appliers[0].preset.resource_path == PRESET,
			"the applier uses basalt_kinema.tres")
		_check(appliers[0].apply_in_editor, "the applier runs in the editor")
		_check(main.get_child(0) == appliers[0], "the applier is the first child of ProdotStudio")
		_check(appliers[0].density == -2, "the applier uses the preset density")
	var tokens_match := BSTokens.PANEL.to_html(false) == Kit.SURFACE.to_html(false) \
		and BSTokens.FIELD.to_html(false) == Kit.SURFACE_2.to_html(false) \
		and BSTokens.TEXT.to_html(false) == Kit.TEXT.to_html(false) \
		and BSTokens.TEXT_DIM.to_html(false) == Kit.TEXT_MUTED.to_html(false)
	_check(tokens_match, "Basalt tokens match the Kit palette")
	print("BASALT RESULT: %d failures" % _failures)
	get_tree().quit(1 if _failures > 0 else 0)
