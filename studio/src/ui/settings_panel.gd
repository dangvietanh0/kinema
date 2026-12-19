extends VBoxContainer
## Device and application settings.
##
## One screen, ten categories. Wide workbenches get a fixed navigation column;
## compact screens get a category list followed by a detail page with Back.
## Every control maps to a real Prefs key or a real Godot API. Options the
## current platform or renderer cannot honour are disabled with a reason rather
## than pretending to work.

signal renderer_restart_requested(preference: String)
## Boot-time isolation switches changed: relaunch on the running renderer.
signal isolation_restart_requested
signal orientation_requested(value: String)
signal risk_change_requested(enabled: bool)
signal open_import_requested

const CATEGORIES := ["general", "editor", "display", "graphics", "performance", "render", "import", "media", "rig", "beta", "diagnostics", "about"]
const RenderExport = preload("res://src/core/render_export.gd")
const Features = preload("res://src/core/features.gd")
const StorageAccess = preload("res://src/core/storage_access.gd")
const LABELS := {
	"general": "General",
	"editor": "Editor",
	"display": "Display",
	"graphics": "Graphics",
	"performance": "Performance",
	"render": "Render",
	"import": "Import",
	"media": "Media",
	"rig": "Rig",
	"beta": "Beta features",
	"diagnostics": "Diagnostics",
	"about": "About",
}
const ICONS := {
	"general": "settings",
	"editor": "sliders-horizontal",
	"display": "monitor",
	"graphics": "gauge",
	"performance": "timer",
	"render": "clapperboard",
	"import": "upload",
	"media": "video",
	"rig": "bone",
	"beta": "sparkles",
	"diagnostics": "scan",
	"about": "info",
}
const PACKAGE_NAME := "studio.prodot.app"
const APP_VERSION := "0.4.2"
const DiagUi = preload("res://src/ui/diag_ui.gd")
const IsolationTestScript = preload("res://src/ui/gpu_isolation_test.gd")
const ISO_PIPELINE_OPTIONS := [
	{"label": "Wait", "value": "wait"},
	{"label": "Godot", "value": "godot"},
	{"label": "Uber", "value": "uber"},
]
const ISO_SUBGROUP_OPTIONS := [
	{"label": "Auto", "value": "auto"},
	{"label": "On", "value": "on"},
	{"label": "Off", "value": "off"},
]
const ISO_CLUSTER_OPTIONS := [
	{"label": "CPU", "value": "cpu"},
	{"label": "MSAA", "value": "msaa"},
	{"label": "1x", "value": "single"},
	{"label": "Attach", "value": "attachment"},
]
const ISO_REFRESH_OPTIONS := [
	{"label": "Settle", "value": "settle"},
	{"label": "Once", "value": "once"},
	{"label": "Always", "value": "continuous"},
]
const LOG_FILTERS := [
	{"label": "All", "value": "D"},
	{"label": "Events", "value": "N"},
	{"label": "Warnings", "value": "W"},
	{"label": "Errors", "value": "E"},
]
const ScaleSliderScript = preload("res://src/ui/components/scale_slider.gd")

# Graphics risk copy. The panel emits the request; the editor owns the
# confirmation sheet and the actual enable/disable calls.
const RISK_TOGGLE_TITLE := "High-end Forward+ effects"
const RISK_TOGGLE_CAPTION := "Accept the risk of disabling the mobile-safe clamp"
const RISK_CLAMP_HINT := "Clamped on Android Forward+ for stability."
const RISK_ACCEPTED_HINT := "High-end · risk accepted"
const RISK_ACTIVE_WARNING := "High-end effects are on. Stability is not guaranteed."
const RISK_MOBILE_WARNING := "High-end effects apply when Forward+ is running."
const RISK_RENDERER_NOTE := "Experimental on %s: high-end effects follow your risk setting."
const RISK_CLAMPED_RENDERER_NOTE := "Experimental on %s: high-end Forward+ effects are clamped for stability."
const RISK_RESTORE_LABEL := "Restore mobile-safe"

var editor: Node = null
var active := "general"
var _wide := false
var _short := false
var _compact_detail := false
var _nav_buttons: Dictionary = {}
var _ui_scale_control: ScaleSliderScript
var _fit_label: Label
var _stats_labels: Dictionary = {}
var _renderer_choice := ""
var _renderer_restart: Button
var _body: VBoxContainer
var _scene_authored := false
var _bound := false


func _ready() -> void:
	if not Perf.sample_updated.is_connected(_refresh_stats):
		Perf.sample_updated.connect(_refresh_stats)
	_ensure_built()
	_bind()
	_refresh()
	_refresh_stats(Perf.sample())


func setup(editor_ref: Node) -> void:
	editor = editor_ref
	_wide = editor != null and editor.size.x >= 700.0
	# A short landscape window cannot show eight 44 dp navigation rows beside
	# the page without scrolling the navigation itself. Use a two-column grid
	# there so every category stays on screen and keeps its touch target.
	_short = editor != null and editor.size.y < 560.0
	if _bound:
		_refresh()


func categories() -> Array[String]:
	var out: Array[String] = []
	for category in CATEGORIES:
		out.append(category)
	return out


func active_category() -> String:
	return active


func open(category: String = "general") -> void:
	active = category if category in CATEGORIES else "general"
	_compact_detail = active != "general"
	_rebuild()


func close() -> void:
	if editor != null and editor.get("_overlay") != null:
		editor.get("_overlay").close_modal()


func set_option(key: String, value: Variant) -> void:
	Prefs.set_value(key, value)
	_after_pref_change(key)


func sync_preset_buttons() -> void:
	if editor != null and editor.has_method("_sync_preset_buttons"):
		editor.call("_sync_preset_buttons")


## A live fit change (rotation, window resize, Desktop scale) must reach the
## open sheet immediately. Without this the UI-scale row kept saying 100% while
## the workbench was already scaled down. The slider stays live under fit: the
## fit is a density baseline, so the user scale still has a real effect.
func refresh_fit() -> void:
	if _ui_scale_control == null or _fit_label == null:
		return
	var fit := 100.0
	if editor != null and editor.has_method("fit_percent"):
		fit = float(editor.call("fit_percent"))
	_ui_scale_control.slider.editable = true
	if fit < 99.9:
		_fit_label.text = "Fit %d%% · UI scale still applies" % int(round(fit))
		_fit_label.visible = true
	else:
		_fit_label.visible = false


# -------------------------------------------------------------------------
# Layout
# -------------------------------------------------------------------------

func _ensure_built() -> void:
	if _body != null:
		return
	if has_node("Body"):
		_scene_authored = true
		return
	_body = VBoxContainer.new()
	_body.name = "Body"
	_body.unique_name_in_owner = true
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 0)
	add_child(_body)


func _bind() -> void:
	if _bound:
		return
	_bound = true
	if _scene_authored:
		_body = get_node("%Body")


func _refresh() -> void:
	_rebuild()


func _rebuild() -> void:
	_ensure_built()
	_bind()
	_clear()
	add_theme_constant_override("separation", 0)
	_body.add_theme_constant_override("separation", 0)
	if _wide:
		_build_wide()
	else:
		_build_compact()
	for child in _body.get_children():
		child.add_to_group("runtime_only")


func _clear() -> void:
	if _body == null:
		return
	for child in _body.get_children():
		_body.remove_child(child)
		child.queue_free()
	_nav_buttons.clear()
	_stats_labels.clear()
	_ui_scale_control = null
	_fit_label = null
	_renderer_restart = null


func _build_wide() -> void:
	var root := HBoxContainer.new()
	root.name = "Wide"
	root.add_theme_constant_override("separation", 20)
	_body.add_child(root)

	var nav := VBoxContainer.new()
	nav.custom_minimum_size.x = 240.0 if _short else 200.0
	nav.add_theme_constant_override("separation", 2)
	root.add_child(nav)
	nav.add_child(Kit.section_label("Settings"))
	var nav_list: Container = GridContainer.new() if _short else VBoxContainer.new()
	if nav_list is GridContainer:
		(nav_list as GridContainer).columns = 2
	nav_list.add_theme_constant_override("h_separation", 2)
	nav_list.add_theme_constant_override("v_separation", 2)
	nav.add_child(nav_list)
	for category in CATEGORIES:
		nav_list.add_child(_nav_button(category))
	nav.add_child(Kit.gap(0, 8))
	var close_hint := Kit.label("Changes are stored on this device.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	close_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	nav.add_child(close_hint)

	var rule := Kit.hairline(true)
	root.add_child(rule)

	var content := VBoxContainer.new()
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.add_theme_constant_override("separation", 12)
	root.add_child(content)
	_build_category(content, active)


func _build_compact() -> void:
	if not _compact_detail:
		var list := VBoxContainer.new()
		list.name = "CompactList"
		list.add_theme_constant_override("separation", 2)
		_body.add_child(list)
		list.add_child(Kit.section_label("Settings"))
		for category in CATEGORIES:
			var row := _nav_button(category)
			row.custom_minimum_size.y = 48.0
			list.add_child(row)
		var hint := Kit.label("Changes are stored on this device.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		list.add_child(Kit.gap(0, 8))
		list.add_child(hint)
		return

	var back := Kit.text_button("All settings", "chevron-left", false, true)
	back.name = "Back"
	back.custom_minimum_size.y = 44.0
	back.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	back.pressed.connect(func() -> void:
		_compact_detail = false
		active = "general"
		_rebuild()
	)
	_body.add_child(back)
	var content := VBoxContainer.new()
	content.name = "CompactContent"
	content.add_theme_constant_override("separation", 12)
	_body.add_child(content)
	_build_category(content, active)


func _nav_button(category: String) -> Button:
	var button := Kit.text_button(LABELS[category], ICONS[category], false, true)
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.custom_minimum_size = Vector2(0, 44)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_constant_override("h_separation", 8)
	button.pressed.connect(func() -> void:
		active = category
		_compact_detail = true
		_rebuild()
	)
	var selected := category == active
	Kit.set_icon_active(button, selected, "left")
	button.add_theme_color_override("font_color", Kit.TEXT if selected else Kit.TEXT_MUTED)
	button.add_theme_color_override("font_hover_color", Kit.TEXT)
	button.add_theme_color_override("font_pressed_color", Kit.TEXT)
	_nav_buttons[category] = button
	return button


func _build_category(parent: Control, category: String) -> void:
	_page_header(parent, LABELS[category], _subtitle_for(category))
	match category:
		"general": _general(parent)
		"editor": _editor(parent)
		"display": _display(parent)
		"graphics": _graphics(parent)
		"performance": _performance(parent)
		"render": _render(parent)
		"import": _import(parent)
		"media": _media(parent)
		"rig": _rig(parent)
		"beta": _beta(parent)
		"diagnostics": _diagnostics(parent)
		"about": _about(parent)


func _subtitle_for(category: String) -> String:
	match category:
		"general": return "Application identity and a full preference reset."
		"editor": return "How the workbench behaves while you animate."
		"display": return "Arrangement, orientation and interface scale."
		"graphics": return "Real engine features, with unsupported options disabled."
		"performance": return "Preview policy and live engine monitors."
		"render": return "Real PNG stills and PNG sequences. No video encoder."
		"import": return "File access, glTF, GLB, FBX (ufbx), Godot Scene (.tscn) and OBJ."
		"media": return "Video reference proxies. MP4 needs the Android encoder."
		"rig": return "Skeleton overlay, bone handles and rig display."
		"beta": return "Early features that work but are still being refined."
		"diagnostics": return "Crash-safe logs, session history and shareable reports."
		"about": return "Build information and open-source licenses."
	return ""


func _page_header(parent: Control, title: String, subtitle: String) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 3)
	parent.add_child(box)
	box.add_child(Kit.label(title, Kit.TYPE_PAGE, Kit.TEXT, 600))
	var hint := Kit.label(subtitle, Kit.TYPE_CAPTION, Kit.TEXT_MUTED)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)
	parent.add_child(Kit.vsep())


# -------------------------------------------------------------------------
# General
# -------------------------------------------------------------------------

func _general(parent: Control) -> void:
	parent.add_child(Kit.section_label("Application"))
	_info_line(parent, "Name", "Prodot Studio")
	_info_line(parent, "Version", APP_VERSION)
	_info_line(parent, "Engine", _engine_version())
	_info_line(parent, "Package", PACKAGE_NAME)
	_info_line(parent, "Build", "debug" if OS.is_debug_build() else "release")
	_info_line(parent, "Platform", OS.get_name())

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Reset"))
	var note := Kit.label("Resetting preferences restores every editor, display and performance value to its default. Project documents are not changed.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(note)
	var reset := Kit.text_button("Reset all preferences", "rotate-ccw", false, true)
	reset.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	reset.pressed.connect(_confirm_reset_all)
	parent.add_child(reset)


func _confirm_reset_all() -> void:
	if editor == null:
		return
	var overlay: Control = editor.get("_overlay")
	if overlay == null:
		return
	overlay.confirm(
		"Reset preferences",
		"Every preference returns to its default. Projects, renders and imported models are untouched.",
		"Reset",
		func() -> void:
			Prefs.reset_all()
			Gfx.apply_preset("balanced")
			editor.call("_apply_perf_preferences")
			editor.call("_on_settings_pref_changed", "display.user_scale")
			editor.call_deferred("_open_settings", "general"),
		true
	)


# -------------------------------------------------------------------------
# Editor
# -------------------------------------------------------------------------

func _editor(parent: Control) -> void:
	parent.add_child(Kit.section_label("Workflow"))
	_choice_row(parent, "Autosave", "seconds", [
		{"label": "Off", "value": 0},
		{"label": "15", "value": 15},
		{"label": "30", "value": 30},
		{"label": "60", "value": 60},
	], int(Prefs.get_value("editor.autosave_seconds", 30)), func(value: Variant) -> void:
		set_option("editor.autosave_seconds", value)
	)
	_toggle_row(parent, "Confirm delete", "Ask before removing an object", bool(Prefs.get_value("editor.confirm_delete", true)), func(value: bool) -> void:
		set_option("editor.confirm_delete", value)
	)
	_choice_row(parent, "Timeline opens as", "", [
		{"label": "Dope sheet", "value": "dope"},
		{"label": "Speed graph", "value": "graph"},
	], str(Prefs.get_value("editor.timeline_default", "dope")), func(value: Variant) -> void:
		set_option("editor.timeline_default", value)
	)
	_toggle_row(parent, "Show FPS chip", "Viewport monitor", bool(Prefs.get_value("editor.show_fps", true)), func(value: bool) -> void:
		set_option("editor.show_fps", value)
	)
	_toggle_row(parent, "Navigation joystick", "Move and look sticks in the viewport and camera view", bool(Prefs.get_value("editor.joystick", false)), func(value: bool) -> void:
		set_option("editor.joystick", value)
	)
	_toggle_row(parent, "Reduce motion", "Skip non-essential transitions", bool(Prefs.get_value("editor.reduce_motion", false)), func(value: bool) -> void:
		set_option("editor.reduce_motion", value)
	)
	var haptics_available := OS.get_name() == "Android" or OS.get_name() == "iOS"
	_toggle_row(parent, "Haptics", "" if haptics_available else "Not available on this platform", bool(Prefs.get_value("editor.haptics", false)), func(value: bool) -> void:
		set_option("editor.haptics", value)
		if value and haptics_available:
			Input.vibrate_handheld(12)
	, not haptics_available)

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Transform"))
	_number_row(parent, "Gizmo size", "scale", 0.5, 2.0, 0.05, float(Prefs.get_value("editor.gizmo_size", 1.25)), func(value: float) -> void:
		set_option("editor.gizmo_size", value)
	)
	_number_row(parent, "Translate snap", "units", 0.01, 10.0, 0.05, float(Prefs.get_value("editor.translate_snap", 0.25)), func(value: float) -> void:
		set_option("editor.translate_snap", value)
	)
	_number_row(parent, "Rotate snap", "degrees", 1.0, 90.0, 1.0, float(Prefs.get_value("editor.rotate_snap", 15.0)), func(value: float) -> void:
		set_option("editor.rotate_snap", value)
	)
	_number_row(parent, "Scale snap", "factor", 0.01, 1.0, 0.05, float(Prefs.get_value("editor.scale_snap", 0.25)), func(value: float) -> void:
		set_option("editor.scale_snap", value)
	)
	var interpolation := Kit.label("Default interpolation is set per project in Project settings so existing keys keep their authored curve.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	interpolation.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(interpolation)

	parent.add_child(Kit.vsep())
	_section_reset(parent, "editor", "Reset editor settings")


# -------------------------------------------------------------------------
# Display
# -------------------------------------------------------------------------

func _display(parent: Control) -> void:
	parent.add_child(Kit.section_label("Arrangement"))
	_choice_row(parent, "Layout", "Resolved: %s" % _resolved_mode(), [
		{"label": "Auto", "value": "auto"},
		{"label": "Compact", "value": "compact"},
		{"label": "Studio", "value": "studio"},
		{"label": "Desktop", "value": "desktop"},
	], str(Prefs.get_value("display.layout", "auto")), func(value: Variant) -> void:
		if editor != null and editor.has_method("set_layout_mode"):
			editor.call("set_layout_mode", str(value))
		else:
			Prefs.set_value("display.layout", value)
		_rebuild()
	)

	var orientation_supported := DisplayServer.has_feature(DisplayServer.FEATURE_ORIENTATION)
	_choice_row(parent, "Orientation", "" if orientation_supported else "Not supported on this platform", [
		{"label": "Auto", "value": "auto"},
		{"label": "Portrait", "value": "portrait"},
		{"label": "Landscape", "value": "landscape"},
	], str(Prefs.get_value("display.orientation", "auto")), func(value: Variant) -> void:
		set_option("display.orientation", value)
		if orientation_supported:
			orientation_requested.emit(str(value))
	, not orientation_supported)

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Interface"))
	var fit := 100.0 if editor == null else float(editor.call("fit_percent"))
	_fit_label = Kit.label("Fit %d%%" % int(round(fit)), Kit.TYPE_CAPTION, Kit.TEXT_MUTED)
	_fit_label.visible = fit < 99.9
	parent.add_child(_fit_label)

	_ui_scale_control = ScaleSliderScript.new()
	_ui_scale_control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ui_scale_control.set_percent_value(float(Prefs.get_value("display.user_scale", 1.0)) * 100.0)
	_ui_scale_control.value_changed.connect(func(value: float) -> void:
		set_option("display.user_scale", value)
	)
	var scale_row := _row(
		parent,
		"UI scale",
		"Applies to the whole workbench. Below 85% controls render under the 44 dp touch floor."
	)
	scale_row.add_child(_ui_scale_control)
	if fit < 99.9:
		_fit_label.text = "Fit %d%% · UI scale still applies" % int(round(fit))
		_fit_label.visible = true
	else:
		_fit_label.visible = false

	_toggle_row(parent, "Keep screen on", "Prevent sleep while editing", bool(Prefs.get_value("display.keep_screen_on", true)), func(value: bool) -> void:
		set_option("display.keep_screen_on", value)
		DisplayServer.screen_set_keep_on(value)
	)
	var desktop_os := OS.get_name() != "Android" and OS.get_name() != "iOS"
	_toggle_row(parent, "Fullscreen", "" if desktop_os else "Android manages the window", bool(Prefs.get_value("display.fullscreen", false)), func(value: bool) -> void:
		set_option("display.fullscreen", value)
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if value else DisplayServer.WINDOW_MODE_WINDOWED)
	, not desktop_os)

	parent.add_child(Kit.vsep())
	_section_reset(parent, "display", "Reset display settings")


func _resolved_mode() -> String:
	if editor != null and editor.has_method("layout_mode"):
		return str(editor.call("layout_mode")).capitalize()
	return "Studio"


# -------------------------------------------------------------------------
# Graphics
# -------------------------------------------------------------------------

## Single source for the risk card copy and visibility. Tests and `_graphics()`
## both read this, so the panel cannot drift from the stated behavior.
func risk_card_state(platform: String = OS.get_name(), method: String = Gfx.actual_method()) -> Dictionary:
	var resolved := platform if platform != "" else OS.get_name()
	var supported := Gfx.risk_supported(resolved)
	var enabled := Gfx.risk_enabled
	var forward := method == "forward_plus"
	var unlocked := supported and enabled and forward
	var warning := ""
	if supported and enabled:
		if Gfx.risk_last_error != "":
			warning = Gfx.risk_last_error
		elif forward:
			warning = RISK_ACTIVE_WARNING
		else:
			warning = RISK_MOBILE_WARNING
	var hint := "Requires Forward+"
	if unlocked:
		hint = RISK_ACCEPTED_HINT
	elif supported and forward:
		hint = RISK_CLAMP_HINT
	var renderer_note := ""
	if supported:
		if enabled:
			renderer_note = RISK_RENDERER_NOTE % resolved
		else:
			renderer_note = RISK_CLAMPED_RENDERER_NOTE % resolved
	return {
		"visible": supported,
		"toggle_on": enabled,
		"warning": warning,
		"restore_visible": supported and enabled,
		"hint": hint,
		"renderer_note": renderer_note,
	}


## A full-width 44 dp row. Toggling on only requests the editor's confirmation;
## the visual state stays put until the editor confirms the change.
func risk_toggle_button(state: Dictionary) -> Button:
	var button := Kit.text_toggle(RISK_TOGGLE_TITLE, "", true)
	button.name = "RiskToggle"
	button.custom_minimum_size.y = 44.0
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.button_pressed = bool(state.get("toggle_on", false))
	button.toggled.connect(func(on: bool) -> void:
		if on:
			risk_change_requested.emit(true)
		button.set_pressed_no_signal(bool(risk_card_state().get("toggle_on", false)))
	)
	return button


## A neutral 96x44 action: restoring the safe profile is not destructive.
func risk_restore_button() -> Button:
	var button := Kit.text_button(RISK_RESTORE_LABEL, "", false, false)
	button.custom_minimum_size = Vector2(96.0, 44.0)
	button.pressed.connect(func() -> void:
		risk_change_requested.emit(false)
	)
	return button


func _graphics(parent: Control) -> void:
	var risk_state := risk_card_state()
	parent.add_child(Kit.section_label("Renderer"))
	_info_line(parent, "In use", Gfx.display_name())
	_info_line(parent, "Project request", Gfx.renderer_label(Gfx.project_renderer_request()))
	_renderer_choice = Gfx.renderer_preference
	if _renderer_choice == "":
		_renderer_choice = Gfx.actual_method()
	var strip := _segment(parent)
	var group := ButtonGroup.new()
	group.allow_unpress = false
	var blocked_reasons: Array[String] = []
	var entry_notes: Array[String] = []
	for entry in Gfx.renderer_entries(OS.get_name()):
		var data: Dictionary = entry
		if not bool(data["supported"]):
			blocked_reasons.append(str(data["reason"]))
			continue
		var entry_note := str(data.get("note", ""))
		if entry_note != "":
			entry_notes.append(entry_note)
		var value := str(data["value"])
		var button := _segment_button(str(data["label"]))
		button.button_group = group
		button.button_pressed = value == _renderer_choice
		button.toggled.connect(func(on: bool) -> void:
			if on:
				_renderer_choice = value
				_update_renderer_restart()
		)
		strip.add_child(button)
	_renderer_restart = Kit.text_button("Restart", "restart", true, true)
	_renderer_restart.custom_minimum_size.y = 48.0
	_renderer_restart.pressed.connect(func() -> void:
		renderer_restart_requested.emit(_renderer_choice)
	)
	parent.add_child(_renderer_restart)
	_update_renderer_restart()
	if bool(risk_state.get("visible", false)):
		# The renderer entry note is the risk-aware mobile note, not the static
		# clamped note built by Gfx.renderer_entries().
		entry_notes.clear()
		var risk_note := str(risk_state.get("renderer_note", ""))
		if risk_note != "":
			entry_notes.append(risk_note)
	for note in entry_notes:
		var entry_note_label := Kit.label(note, Kit.TYPE_CAPTION, Kit.TEXT_MUTED)
		entry_note_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		parent.add_child(entry_note_label)
	if Gfx.last_renderer_error != "":
		var error_label := Kit.label(Gfx.last_renderer_error, Kit.TYPE_CAPTION, Kit.WARNING)
		error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		parent.add_child(error_label)
	var renderer_note := Kit.label("Godot chooses the renderer before the first frame. Restart applies the selected backend with a real engine flag and never launches a backend this platform cannot use; the row above keeps reporting the backend actually in use.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	renderer_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(renderer_note)
	for reason in blocked_reasons:
		var reason_label := Kit.label(reason, Kit.TYPE_CAPTION, Kit.TEXT_DIM)
		reason_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		parent.add_child(reason_label)

	if bool(risk_state.get("visible", false)):
		parent.add_child(Kit.vsep())
		parent.add_child(Kit.section_label("Forward+ risk"))
		parent.add_child(risk_toggle_button(risk_state))
		var risk_caption := Kit.label(RISK_TOGGLE_CAPTION, Kit.TYPE_CAPTION, Kit.TEXT_DIM)
		risk_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		parent.add_child(risk_caption)
		if bool(risk_state.get("restore_visible", false)):
			var card := PanelContainer.new()
			card.name = "RiskCard"
			card.add_theme_stylebox_override("panel", Kit.flat_style(Kit.SURFACE_2, Kit.R_CONTROL, Kit.BORDER_SOFT))
			var card_body := VBoxContainer.new()
			card_body.add_theme_constant_override("separation", 6)
			card.add_child(card_body)
			var warning_text := str(risk_state.get("warning", ""))
			if warning_text != "":
				var warning := Kit.label(warning_text, Kit.TYPE_CAPTION, Kit.WARNING)
				warning.name = "RiskWarning"
				warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				card_body.add_child(warning)
			card_body.add_child(risk_restore_button())
			parent.add_child(card)

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Quality preset"))
	if editor != null and editor.has_method("graphics_preset_row"):
		editor.call("graphics_preset_row", parent, false)
	else:
		parent.add_child(Kit.label("Preset controls are unavailable in this host.", Kit.TYPE_CAPTION, Kit.TEXT_DIM))

	# Capability gating uses the running platform and the persisted risk
	# switch. On Android/iOS Forward+ without risk the stored preference may
	# stay high, but the controls report the clamped values actually applied.
	var running_caps := Gfx.capabilities_for(Gfx.actual_method(), OS.get_name(), Gfx.risk_enabled)
	var risk_unlocked := bool(running_caps.get("risk_unlocked", false))
	var forward_clamped := Gfx.actual_method() == "forward_plus" and bool(running_caps.get("mobile_safe", false)) and not risk_unlocked
	var clamp_reason := RISK_CLAMP_HINT
	var msaa_cap := int(running_caps.get("msaa_cap", 3))
	var scale_cap := float(running_caps.get("scale_3d_cap", 1.0))
	var shadow_quality_cap := int(running_caps.get("shadow_quality_cap", 3))
	var shadow_splits_cap := 2 if forward_clamped else 4
	var shadow_distance_cap := 40.0 if forward_clamped else 100.0
	var taa_available := bool(running_caps.get("taa", false))
	var ssil_available := bool(running_caps.get("ssil", false))
	var ssr_available := bool(running_caps.get("ssr", false))
	var fog_available := bool(running_caps.get("volumetric_fog", false))
	var effects_hint := RISK_ACCEPTED_HINT if risk_unlocked else (clamp_reason if forward_clamped else "Requires Forward+")

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Anti-aliasing"))
	# Vulkan phones only guarantee 4× MSAA (Mali has no 2× target) and
	# Forward+ on a phone uses FXAA instead of MSAA targets, so every label
	# names what the live view really gets (Gfx.msaa_label()).
	_choice_row(parent, "Samples", RISK_ACCEPTED_HINT if risk_unlocked else (clamp_reason if msaa_cap < 2 else "MSAA"), [
		{"label": Gfx.msaa_label(0), "value": 0},
		{"label": Gfx.msaa_label(1), "value": 1},
		{"label": Gfx.msaa_label(2), "value": 2, "disabled": msaa_cap < 2},
		{"label": Gfx.msaa_label(3), "value": 3, "disabled": msaa_cap < 3},
	], Gfx.msaa, func(value: Variant) -> void: Gfx.set_option("msaa", value))
	_gfx_choice(parent, "Temporal", effects_hint, [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.taa, func(value: Variant) -> void: Gfx.set_option("taa", value), not taa_available)

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Lighting and surfaces"))
	_gfx_choice(parent, "Ambient occlusion", "Vulkan (Mobile & Forward+)", [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.ssao, func(value: Variant) -> void: Gfx.set_option("ssao", value), not bool(running_caps.get("ssao", false)))
	_gfx_choice(parent, "AO quality", "", [
		{"label": "Low", "value": 0},
		{"label": "Medium", "value": 1},
		{"label": "High", "value": 2},
		{"label": "Ultra", "value": 3},
	], Gfx.ssao_quality, func(value: Variant) -> void: Gfx.set_option("ssao_quality", value))
	_gfx_choice(parent, "Global illumination", "SDFGI / VoxelGI", [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.gi_enabled, func(value: Variant) -> void: Gfx.set_option("gi_enabled", value))
	_gfx_choice(parent, "GI mode", "Auto uses SDFGI (Fwd+) / VoxelGI (Mobile)", [
		{"label": "Auto", "value": "auto"},
		{"label": "SDFGI", "value": "sdfgi"},
		{"label": "VoxelGI", "value": "voxel"},
	], Gfx.gi_mode, func(value: Variant) -> void: Gfx.set_option("gi_mode", value))
	_gfx_choice(parent, "GI bounce", "indirect strength", [
		{"label": "Low", "value": 0.35},
		{"label": "Med", "value": 0.55},
		{"label": "Rich", "value": 0.90},
	], Gfx.gi_bounce, func(value: Variant) -> void: Gfx.set_option("gi_bounce", value))
	_gfx_choice(parent, "Indirect lighting", effects_hint, [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.ssil, func(value: Variant) -> void: Gfx.set_option("ssil", value), not ssil_available)
	_gfx_choice(parent, "Screen-space reflections", effects_hint, [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.ssr, func(value: Variant) -> void: Gfx.set_option("ssr", value), not ssr_available)
	_gfx_choice(parent, "SSR quality", effects_hint, [
		{"label": "Low", "value": 0},
		{"label": "Med", "value": 1},
		{"label": "High", "value": 2},
	], Gfx.ssr_quality, func(value: Variant) -> void: Gfx.set_option("ssr_quality", value), not ssr_available)
	_gfx_choice(parent, "Reflection probe", "Sky & scene reflections", [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.reflection_probe, func(value: Variant) -> void: Gfx.set_option("reflection_probe", value))
	_gfx_choice(parent, "Glow", "", [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.glow, func(value: Variant) -> void: Gfx.set_option("glow", value))
	_choice_row(parent, "Tone map", "Color response", [
		{"label": "Linear", "value": 0},
		{"label": "Reinhard", "value": 1},
		{"label": "Filmic", "value": 2},
		{"label": "ACES", "value": 3},
		{"label": "AgX", "value": 4},
	], Gfx.tonemap, func(value: Variant) -> void: Gfx.set_option("tonemap", value))
	_gfx_choice(parent, "Volumetric fog", effects_hint, [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.volumetric_fog, func(value: Variant) -> void: Gfx.set_option("volumetric_fog", value), not fog_available)
	_gfx_choice(parent, "Fog density", effects_hint, [
		{"label": "Light", "value": 0.008},
		{"label": "Med", "value": 0.015},
		{"label": "Dense", "value": 0.035},
		{"label": "Heavy", "value": 0.06},
	], Gfx.volumetric_fog_density, func(value: Variant) -> void: Gfx.set_option("volumetric_fog_density", value), not fog_available)
	_gfx_choice(parent, "Volumetric light shafts", effects_hint, [
		{"label": "Soft", "value": 0.35},
		{"label": "Beam", "value": 0.68},
		{"label": "Strong", "value": 0.88},
	], Gfx.volumetric_fog_anisotropy, func(value: Variant) -> void: Gfx.set_option("volumetric_fog_anisotropy", value), not fog_available)
	_gfx_choice(parent, "Depth fog", "All renderers", [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.depth_fog, func(value: Variant) -> void: Gfx.set_option("depth_fog", value))

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Sky & Atmosphere"))
	_gfx_choice(parent, "Volumetric clouds", "Sky shader", [
		{"label": "Off", "value": false},
		{"label": "On", "value": true},
	], Gfx.clouds_enabled, func(value: Variant) -> void: Gfx.set_option("clouds_enabled", value))
	_gfx_choice(parent, "Cloud coverage", "", [
		{"label": "Few", "value": 0.25},
		{"label": "Partly", "value": 0.48},
		{"label": "Overcast", "value": 0.72},
	], Gfx.cloud_coverage, func(value: Variant) -> void: Gfx.set_option("cloud_coverage", value))
	_gfx_choice(parent, "Cloud density", "", [
		{"label": "Wispy", "value": 0.40},
		{"label": "Normal", "value": 0.72},
		{"label": "Thick", "value": 1.15},
	], Gfx.cloud_density, func(value: Variant) -> void: Gfx.set_option("cloud_density", value))
	_build_sky_hdri_controls(parent)

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Shadows"))
	_choice_row(parent, "Filter quality", RISK_ACCEPTED_HINT if risk_unlocked else (clamp_reason if shadow_quality_cap < 3 else ""), [
		{"label": "Low", "value": 0},
		{"label": "Medium", "value": 1},
		{"label": "High", "value": 2},
		{"label": "Ultra", "value": 3, "disabled": shadow_quality_cap < 3},
	], Gfx.shadow_quality, func(value: Variant) -> void: Gfx.set_option("shadow_quality", value))
	_choice_row(parent, "Cascades", RISK_ACCEPTED_HINT if risk_unlocked else "%s · max %d" % ["sun", shadow_splits_cap], [
		{"label": "1", "value": 1},
		{"label": "2", "value": 2},
		{"label": "4", "value": 4, "disabled": shadow_splits_cap < 4},
	], Gfx.shadow_splits, func(value: Variant) -> void: Gfx.set_option("shadow_splits", value))
	_choice_row(parent, "Range", RISK_ACCEPTED_HINT if risk_unlocked else "meters · max %d" % int(round(shadow_distance_cap)), [
		{"label": "25", "value": 25.0},
		{"label": "40", "value": 40.0},
		{"label": "60", "value": 60.0, "disabled": forward_clamped},
		{"label": "100", "value": 100.0, "disabled": forward_clamped},
	], Gfx.shadow_distance, func(value: Variant) -> void: Gfx.set_option("shadow_distance", value))

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Performance"))
	_choice_row(parent, "3D resolution", RISK_ACCEPTED_HINT if risk_unlocked else "%% · max %d%%" % int(round(scale_cap * 100.0)), [
		{"label": "60", "value": 0.6},
		{"label": "80", "value": 0.8},
		{"label": "100", "value": 1.0, "disabled": scale_cap < 1.0},
	], Gfx.scale_3d, func(value: Variant) -> void: Gfx.set_option("scale_3d", value))
	_toggle_row(parent, "Draft while editing", "Lower quality during camera, gizmo, playback and inspector edits", Gfx.draft_editing, func(value: bool) -> void:
		Gfx.set_draft_editing(value)
		if editor != null and editor.get("_view") != null:
			editor.get("_view").call("set_draft_quality", value)
	)
	_toggle_row(parent, "Half-resolution GI", "Run Forward+ SDFGI / VoxelGI at half resolution for faster frame times", Gfx.gi_half_res, func(value: bool) -> void:
		Gfx.set_option("gi_half_res", value)
	)
	_toggle_row(parent, "Half-resolution SSAO", "Halve SSAO pass cost on mobile Vulkan", Gfx.ssao_half_res, func(value: bool) -> void:
		Gfx.set_option("ssao_half_res", value)
	)
	_toggle_row(parent, "GPU crash diagnostics", "Exact GPU breadcrumbs and per-pass GPU timing in the log: names the pass that hung or slowed down (slower)", Gfx.gpu_diagnostics, func(value: bool) -> void:
		Gfx.set_option("gpu_diagnostics", value)
	)
	_toggle_row(parent, "16-bit shadow atlas", "Cut directional shadow atlas bandwidth in half", Gfx.shadow_16bit, func(value: bool) -> void:
		Gfx.set_option("shadow_16bit", value)
	)
	_toggle_row(parent, "Occlusion culling", "Skip obscured meshes before shading", Gfx.occlusion_culling, func(value: bool) -> void:
		Gfx.set_option("occlusion_culling", value)
	)
	var draft_note := Kit.label("Full quality returns after 0.45 s idle and before every capture. The Draft tag only appears while the preview is actually reduced.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	draft_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(draft_note)

	parent.add_child(Kit.vsep())
	_section_reset(parent, "graphics", "Reset graphics to Balanced")


func _update_renderer_restart() -> void:
	if _renderer_restart == null:
		return
	var pending := _renderer_choice != Gfx.actual_method()
	_renderer_restart.disabled = not pending
	_renderer_restart.text = "Restart with %s" % Gfx.renderer_label(_renderer_choice) if pending else "Already using %s" % Gfx.renderer_label(_renderer_choice)


func _build_sky_hdri_controls(parent: Control) -> void:
	var doc_ref = editor.get("doc") if editor != null else null
	var hdri_name := "Studio sky (procedural)"
	var has_hdri := false
	if doc_ref != null and str(doc_ref.sky_mode) == "hdri" and str(doc_ref.sky_hdri_path) != "":
		hdri_name = str(doc_ref.sky_hdri_path).get_file()
		has_hdri = true
	if doc_ref != null and doc_ref.has_method("set_sky_mode"):
		var world_options: Array = [
			{"label": "Dark", "value": "none"},
			{"label": "Studio sky", "value": "studio"},
		]
		if str(doc_ref.sky_hdri_path) != "":
			world_options.append({"label": "HDRI", "value": "hdri"})
		var current_world := str(doc_ref.sky_mode)
		if current_world == "procedural":
			current_world = "studio"
		_choice_row(parent, "World", "Dark: only placed lights light the scene", world_options, current_world, func(value: Variant) -> void:
			doc_ref.set_sky_mode(str(value))
			_rebuild()
		)
	_info_line(parent, "Sky HDRI", hdri_name)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	parent.add_child(row)
	var import_btn := Kit.text_button("Import HDRI", "sun", false, true)
	import_btn.custom_minimum_size = Vector2(96.0, 44.0)
	import_btn.disabled = editor == null or not editor.has_method("_pick_sky_hdri")
	import_btn.pressed.connect(func() -> void:
		if editor != null and editor.has_method("_pick_sky_hdri"):
			editor.call("_pick_sky_hdri")
	)
	row.add_child(import_btn)
	var clear_btn := Kit.text_button("Clear", "x", false, true)
	clear_btn.custom_minimum_size = Vector2(80.0, 44.0)
	clear_btn.disabled = not has_hdri or doc_ref == null
	clear_btn.pressed.connect(func() -> void:
		if doc_ref != null and doc_ref.has_method("clear_sky_hdri"):
			doc_ref.clear_sky_hdri()
			_rebuild()
	)
	row.add_child(clear_btn)
	if has_hdri and doc_ref != null:
		_number_row(parent, "HDRI exposure", "EV", 0.05, 8.0, 0.05, float(doc_ref.sky_hdri_exposure), func(v: float) -> void:
			doc_ref.set_sky_properties(v, float(doc_ref.sky_hdri_rotation))
		)
		_number_row(parent, "HDRI rotation", "deg", -360.0, 360.0, 5.0, float(doc_ref.sky_hdri_rotation), func(v: float) -> void:
			doc_ref.set_sky_properties(float(doc_ref.sky_hdri_exposure), v)
		)
	var bake_btn := Kit.text_button("Bake VoxelGI", "sun", false, true)
	bake_btn.custom_minimum_size = Vector2(120.0, 44.0)
	bake_btn.tooltip_text = "Bake VoxelGI indirect lighting (Forward+; on Android/iOS only with high-end effects on)."
	bake_btn.disabled = editor == null or editor.get("_view") == null or not Gfx.uses_voxel_gi_for()
	bake_btn.pressed.connect(func() -> void:
		if editor != null:
			var view_ref = editor.get("_view")
			if view_ref != null and view_ref.has_method("bake_voxel_gi"):
				view_ref.call("bake_voxel_gi")
	)
	parent.add_child(bake_btn)


func _gfx_choice(parent: Control, title: String, hint: String, options: Array, current: Variant, on_change: Callable, disabled: bool = false) -> void:
	if editor != null and editor.has_method("_graphics_choice"):
		editor.call("_graphics_choice", parent, title, hint, options, current, on_change, disabled)
		return
	_choice_row(parent, title, hint, options, current, on_change, disabled)


# -------------------------------------------------------------------------
# Performance
# -------------------------------------------------------------------------

func _performance(parent: Control) -> void:
	parent.add_child(Kit.section_label("Live monitors"))
	var stats := VBoxContainer.new()
	stats.add_theme_constant_override("separation", 4)
	parent.add_child(stats)
	for key in ["fps", "frame", "draw", "preview", "renderer"]:
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 8)
		var label := Kit.label(_stat_label(key), Kit.TYPE_BODY, Kit.TEXT_MUTED)
		label.custom_minimum_size.x = 112
		line.add_child(label)
		var value := Kit.mono_label("—", Kit.TYPE_MONO_LARGE, Kit.TEXT)
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(value)
		stats.add_child(line)
		_stats_labels[key] = value
	_refresh_stats(Perf.sample())

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Preview policy"))
	_choice_row(parent, "Overlay", "", [
		{"label": "Off", "value": "off"},
		{"label": "Chip", "value": "compact"},
		{"label": "Full", "value": "full"},
	], str(Prefs.get_value("performance.overlay", "compact")), func(value: Variant) -> void:
		set_option("performance.overlay", value)
	)
	_toggle_row(parent, "Frame graph", "120 real frame-time samples", bool(Prefs.get_value("performance.frame_graph", false)), func(value: bool) -> void:
		set_option("performance.frame_graph", value)
	)
	_toggle_row(parent, "Adaptive quality", "Lower preview resolution when frame time rises", bool(Prefs.get_value("performance.adaptive_quality", true)), func(value: bool) -> void:
		set_option("performance.adaptive_quality", value)
	)
	_number_row(parent, "Target FPS", "fps", 15, 240, 1, float(Prefs.get_value("performance.target_fps", 60)), func(value: float) -> void:
		set_option("performance.target_fps", int(round(value)))
	)
	_number_row(parent, "Minimum preview", "percent", 25, 100, 5, float(Prefs.get_value("performance.min_preview_scale", 0.6)) * 100.0, func(value: float) -> void:
		set_option("performance.min_preview_scale", clampf(value / 100.0, 0.25, 1.0))
	)
	_choice_row(parent, "Preview update", "", [
		{"label": "On demand", "value": "on_demand"},
		{"label": "Always", "value": "always"},
	], str(Prefs.get_value("performance.preview_update", "on_demand")), func(value: Variant) -> void:
		set_option("performance.preview_update", value)
	)
	_number_row(parent, "Preview cap", "long edge", 480, 7680, 120, float(Prefs.get_value("performance.preview_cap", 1920)), func(value: float) -> void:
		set_option("performance.preview_cap", int(round(value)))
	)

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Frame pacing"))
	_choice_row(parent, "Max FPS", "", [
		{"label": "30", "value": 30},
		{"label": "60", "value": 60},
		{"label": "90", "value": 90},
		{"label": "120", "value": 120},
	], int(Prefs.get_value("performance.max_fps", 60)), func(value: Variant) -> void:
		set_option("performance.max_fps", value)
	)
	_toggle_row(parent, "V-Sync", "Window presentation", bool(Prefs.get_value("performance.vsync", true)), func(value: bool) -> void:
		set_option("performance.vsync", value)
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if value else DisplayServer.VSYNC_DISABLED)
	)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	parent.add_child(actions)
	var open_overlay := Kit.text_button("Open overlay", "gauge", false, true)
	open_overlay.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	open_overlay.pressed.connect(func() -> void:
		close()
		if editor != null and editor.has_method("_toggle_performance_overlay"):
			editor.call_deferred("_toggle_performance_overlay")
	)
	actions.add_child(open_overlay)
	var reset := Kit.text_button("Reset graph", "rotate-ccw", false, true)
	reset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reset.pressed.connect(func() -> void:
		Perf.reset_stats()
		_refresh_stats(Perf.sample())
	)
	actions.add_child(reset)

	parent.add_child(Kit.vsep())
	_section_reset(parent, "performance", "Reset performance settings")


func _stat_label(key: String) -> String:
	match key:
		"fps": return "Frames / second"
		"frame": return "Frame time"
		"draw": return "Draw calls"
		"preview": return "Preview"
		"renderer": return "Renderer"
	return key


func _refresh_stats(sample: Dictionary) -> void:
	if _stats_labels.is_empty():
		return
	var fps := float(sample.get("fps", -1.0))
	_set_stat("fps", "%d" % int(round(fps)) if fps > 0.0 else "—")
	var frame := float(sample.get("frame_ms", -1.0))
	_set_stat("frame", "%.1f ms" % frame if frame >= 0.0 else "—")
	var draw := int(sample.get("draw_calls", -1))
	_set_stat("draw", str(draw) if draw >= 0 else "—")
	var scale := float(sample.get("preview_scale", 1.0))
	var size := Vector2i.ZERO
	if editor != null and editor.get("_view") != null:
		size = editor.get("_view").call("preview_size")
	var resolution := "—" if size.x <= 0 else "%d×%d" % [int(round(size.x * scale)), int(round(size.y * scale))]
	_set_stat("preview", "%d%% · %s" % [int(round(scale * 100.0)), resolution])
	_set_stat("renderer", "%s · %s" % [Gfx.renderer_label(Gfx.actual_method()), Gfx.preset.capitalize()])


func _set_stat(key: String, text_value: String) -> void:
	var label: Label = _stats_labels.get(key)
	if label != null and is_instance_valid(label):
		label.text = text_value


# -------------------------------------------------------------------------
# Render
# -------------------------------------------------------------------------

func _render(parent: Control) -> void:
	parent.add_child(Kit.section_label("Still image"))
	_choice_row(parent, "Long edge", "px", [
		{"label": "1280", "value": 1280},
		{"label": "1920", "value": 1920},
		{"label": "2560", "value": 2560},
		{"label": "3840", "value": 3840},
	], int(Prefs.get_value("render.resolution", 1920)), func(value: Variant) -> void:
		set_option("render.resolution", value)
	)
	_choice_row(parent, "Anti-aliasing", "MSAA", [
		{"label": "Off", "value": 0},
		{"label": "2×", "value": 1},
		{"label": "4×", "value": 2},
		{"label": "8×", "value": 3},
	], int(Prefs.get_value("render.msaa", 1)), func(value: Variant) -> void:
		set_option("render.msaa", value)
	)
	_toggle_row(parent, "Transparent background", "PNG alpha", bool(Prefs.get_value("render.transparent", false)), func(value: bool) -> void:
		set_option("render.transparent", value)
	)

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Frame sequence"))
	var start := int(Prefs.get_value("render.start_frame", 0))
	var end := int(Prefs.get_value("render.end_frame", -1))
	var count := _sequence_count()
	_number_row(parent, "Start frame", "index", 0, 1000000, 1, float(start), func(value: float) -> void:
		set_option("render.start_frame", int(round(value)))
	)
	_number_row(parent, "End frame", "index", -1, 1000000, 1, float(end), func(value: float) -> void:
		set_option("render.end_frame", int(round(value)))
	)
	var estimate := Kit.mono_label("%d frames · PNG sequence · estimate %s" % [count, _estimate_size(count)], Kit.TYPE_MONO, Kit.TEXT_MUTED)
	parent.add_child(estimate)
	var output := Kit.label("Output: %s" % (RenderExport.default_output_root() if str(Prefs.get_value("render.output_dir", "user://renders")) == "user://renders" else str(Prefs.get_value("render.output_dir", "user://renders"))), Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	output.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(output)

	var note := Kit.label("MP4 is not encoded in this build. Render a PNG sequence and encode it externally. Every still and frame is a real engine capture.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(note)


func _sequence_count() -> int:
	var start := maxi(0, int(Prefs.get_value("render.start_frame", 0)))
	var end := int(Prefs.get_value("render.end_frame", -1))
	if editor == null:
		return maxi(1, end - start + 1) if end >= start else 1
	var doc: Object = editor.get("doc")
	if doc == null:
		return 1
	var last := int(round(float(doc.get("duration")) * float(maxi(1, int(doc.get("fps"))))))
	if end < 0:
		end = last
	return maxi(1, end - start + 1)


func _estimate_size(frames: int) -> String:
	var resolution := int(Prefs.get_value("render.resolution", 1920))
	var bytes := int(float(frames) * float(resolution) * float(resolution) * 0.35)
	if bytes >= 1024 * 1024:
		return "%.1f MB" % (float(bytes) / (1024.0 * 1024.0))
	return "%d KB" % maxi(1, bytes / 1024)


# -------------------------------------------------------------------------
# Import
# -------------------------------------------------------------------------

func _import(parent: Control) -> void:
	_file_access(parent)
	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Supported"))
	_info_line(parent, "glTF / GLB", "Supported")
	_info_line(parent, "FBX (ufbx)", "Supported (binary & ASCII runtime import)")
	_info_line(parent, "Godot Scene (.tscn)", "Supported (import & export)")
	_info_line(parent, "Wavefront OBJ", "Supported with MTL and textures")

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Options"))
	_choice_row(parent, "Scale", "model units", [
		{"label": "0.01", "value": 0.01},
		{"label": "0.1", "value": 0.1},
		{"label": "1", "value": 1.0},
		{"label": "10", "value": 10.0},
		{"label": "100", "value": 100.0},
	], float(Prefs.get_value("import.scale", 1.0)), func(value: Variant) -> void:
		set_option("import.scale", value)
	)
	_toggle_row(parent, "Materials", "Read MTL libraries for OBJ", bool(Prefs.get_value("import.materials", true)), func(value: bool) -> void:
		set_option("import.materials", value)
	)
	_toggle_row(parent, "Textures", "Copy diffuse textures next to the model", bool(Prefs.get_value("import.textures", true)), func(value: bool) -> void:
		set_option("import.textures", value)
	)

	var open := Kit.text_button("Import model", "upload", true)
	open.custom_minimum_size.y = 48.0
	open.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	open.pressed.connect(func() -> void:
		close()
		open_import_requested.emit()
	)
	parent.add_child(open)

	var fbx := Kit.label("FBX models are imported directly at runtime via Godot 4.7 ufbx. Godot .tscn scenes support both import and 3D export with embedded meshes, materials and animations.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	fbx.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(fbx)
	var saf := Kit.label("On Android, the system file picker may not grant access to an OBJ's sibling .mtl and texture files. Copy the whole model folder into app storage or select a GLB with embedded materials.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	saf.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(saf)


# -------------------------------------------------------------------------
# Media
# -------------------------------------------------------------------------

func _media(parent: Control) -> void:
	parent.add_child(Kit.section_label("Video reference proxy"))
	var note := Kit.label("Imported video becomes a frame proxy for rotoscoping. The proxy keeps the source aspect at the chosen width; scrubbing reads frames, it never plays video in the viewport.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(note)
	_choice_row(parent, "Proxy fps", "frames per second", [
		{"label": "6", "value": 6},
		{"label": "12", "value": 12},
		{"label": "24", "value": 24},
	], int(Prefs.get_value("media.proxy_fps", 12)), func(value: Variant) -> void:
		set_option("media.proxy_fps", value)
	)
	_choice_row(parent, "Proxy width", "max px", [
		{"label": "640", "value": 640},
		{"label": "960", "value": 960},
		{"label": "1280", "value": 1280},
		{"label": "1920", "value": 1920},
	], int(Prefs.get_value("media.proxy_max_width", 1280)), func(value: Variant) -> void:
		set_option("media.proxy_max_width", value)
	)

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Encoding"))
	_info_line(parent, "PNG still / sequence", "Every platform")
	_info_line(parent, "GIF", "Encoded in the app")
	_info_line(parent, "MP4", "Android encoder only")
	var mp4 := Kit.label("On this platform MP4 reports unavailable; Prodot Studio never fakes an encoder. Export PNG frames or a GIF instead.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	mp4.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(mp4)


# -------------------------------------------------------------------------
# Rig
# -------------------------------------------------------------------------

func _rig(parent: Control) -> void:
	parent.add_child(Kit.section_label("Viewport"))
	_toggle_row(parent, "Show overlay", "Bones and IK handles over the viewport", bool(Prefs.get_value("rig.show_overlay", true)), func(value: bool) -> void:
		set_option("rig.show_overlay", value)
	)
	var note := Kit.label("The rig tab always stays available. With no rig in the project it shows an empty state instead of placeholder bones.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(note)


## Shared storage: All files access lets imports read and exports write
## ordinary paths such as /sdcard/DCIM/Camera directly.
func _file_access(parent: Control) -> void:
	parent.add_child(Kit.section_label("File access"))
	if not StorageAccess.is_android():
		_info_line(parent, "Files", "Every path can be read and written on this platform")
		return
	var st := StorageAccess.status(true)
	var on := bool(st.get("allFiles", false))
	_info_line(parent, "All files access", "On" if on else "Off")
	var note := Kit.label("With All files access on, imports open typed paths such as /sdcard/DCIM/Camera/VID_0001.mp4 and folders, and exports save exactly where you type (for example /sdcard/Movies/shot.mp4). Without it, use the folder button (system picker) to import; exports go to Documents/Prodot Studio/rendered.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(note)
	var allow := Kit.text_button("All files access is on" if on else "Allow all files access", "check" if on else "unlock", not on, true)
	allow.name = "AllowAllFiles"
	allow.disabled = on
	allow.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	allow.pressed.connect(func() -> void:
		if editor != null and editor.has_method("request_storage_access"):
			editor.call("request_storage_access")
		else:
			StorageAccess.request_access()
	)
	parent.add_child(allow)


# -------------------------------------------------------------------------
# Beta features
# -------------------------------------------------------------------------

func _beta(parent: Control) -> void:
	parent.add_child(Kit.section_label("Motion tracking"))
	_toggle_row(parent, "Motion tracking", "Camera tracking from a clip, as in Blender's Movie Clip Editor", Features.motion_tracking_enabled(), func(value: bool) -> void:
		set_option(Features.PREF_MOTION_TRACKING, value)
	)
	var note := Kit.label("Opens from Project menu > Motion tracking. Place or detect markers, track them through a video reference or image sequence, solve the camera (with lens refinement, tripod mode and automatic keyframes), orient the scene and create a tracked camera. Tracking runs on the CPU: long clips with many affine or perspective tracks take a while on a phone. Tracking data is saved in the project even when this is off.", Kit.TYPE_CAPTION, Kit.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(note)


# -------------------------------------------------------------------------
# Diagnostics
# -------------------------------------------------------------------------

var _log_filter := "N"
var _log_view: Label = null


func _diagnostics(parent: Control) -> void:
	var stats: Dictionary = Diag.stats()
	var counts: Dictionary = stats.get("counts", {})
	parent.add_child(Kit.section_label("This session"))
	_info_line(parent, "Session", Diag.session_id if Diag.enabled else "not recording")
	var errors := int(counts.get("E", 0)) + int(counts.get("F", 0))
	var warnings := int(counts.get("W", 0))
	var stalls := int(counts.get("S", 0))
	_info_line(parent, "Problems", "%d error%s · %d warning%s · %d stall%s" % [errors, "" if errors == 1 else "s", warnings, "" if warnings == 1 else "s", stalls, "" if stalls == 1 else "s"])
	_info_line(parent, "Log", "%.1f KB%s" % [int(stats.get("bytes", 0)) / 1024.0, (" · %d info lines skipped (size cap)" % int(stats.get("dropped", 0))) if int(stats.get("dropped", 0)) > 0 else ""])
	_info_line(parent, "Watchdog", "logs a stall after %.0f s without a frame" % (Diag.stall_msec / 1000.0))
	_info_line(parent, "System records", "exit reasons, tombstones and logcat" if Diag.android_available() else "Android only")
	_info_line(parent, "Folder", ProjectSettings.globalize_path(Diag.session_path) if Diag.session_path != "" else "-")

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Previous session"))
	var previous_text := Kit.label(Diag.previous_summary().substr(0, 1).to_upper() + Diag.previous_summary().substr(1) + ".", Kit.TYPE_BODY, Kit.DANGER if Diag.previous_unclean() else Kit.TEXT)
	previous_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(previous_text)
	if Diag.previous_unclean():
		parent.add_child(DiagUi.crash_notice_body(Diag.previous))

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	parent.add_child(actions)
	var export_button := Kit.text_button("Export report", "download", true, true)
	export_button.pressed.connect(func() -> void:
		DiagUi.export_with_feedback(editor.get("_overlay") if editor != null else null)
	)
	actions.add_child(export_button)
	var copy_button := Kit.text_button("Copy summary", "copy", false, true)
	copy_button.pressed.connect(func() -> void:
		DisplayServer.clipboard_set(Diag.report_text())
		if editor != null and editor.get("_overlay") != null:
			editor.get("_overlay").toast("Diagnostics summary copied", "check", Kit.SUCCESS)
	)
	actions.add_child(copy_button)
	var clear_button := Kit.text_button("Clear history", "trash-2", false, true)
	clear_button.pressed.connect(func() -> void:
		var overlay: Variant = editor.get("_overlay") if editor != null else null
		if overlay == null:
			return
		overlay.confirm("Clear diagnostics history?", "Logs of earlier sessions and saved reports are deleted. This session keeps recording.", "Clear", func() -> void:
			var removed := Diag.clear_sessions()
			overlay.call_deferred("toast", "Removed %d sessions" % removed, "check", Kit.SUCCESS)
			_rebuild()
		)
	)
	actions.add_child(clear_button)
	_toggle_row(parent, "GPU crash diagnostics", "Exact GPU breadcrumbs and per-pass GPU timing in the log: names the pass that hung or slowed down (slower)", Gfx.gpu_diagnostics, func(value: bool) -> void:
		Gfx.set_option("gpu_diagnostics", value)
	)

	parent.add_child(Kit.vsep())
	_isolation_section(parent)

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("History"))
	var sessions := Diag.list_sessions()
	for info in sessions.slice(0, 12):
		var outcome := str(info.get("outcome", ""))
		var line := "%s  %-10s v%s  %4.0f s" % [str(info.get("id", "")).substr(0, 15), outcome, str(info.get("version", "")), float(info.get("uptime_sec", 0.0))]
		var tone := Kit.TEXT
		if outcome in ["crash", "hang", "startup"]:
			tone = Kit.DANGER
		elif outcome in ["background", "running"]:
			tone = Kit.TEXT_MUTED
		parent.add_child(Kit.mono_label(line, Kit.TYPE_MONO, tone))

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Live log"))
	_choice_row(parent, "Show", "minimum level", LOG_FILTERS, _log_filter, func(value: Variant) -> void:
		_log_filter = str(value)
		_refresh_log_view()
	)
	var refresh := Kit.text_button("Refresh", "restart", false, true)
	refresh.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	refresh.pressed.connect(_refresh_log_view)
	parent.add_child(refresh)
	_log_view = Kit.mono_label("", Kit.TYPE_MONO, Kit.TEXT_MUTED)
	_log_view.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	_log_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(_log_view)
	_refresh_log_view()


func _refresh_log_view() -> void:
	if _log_view == null or not is_instance_valid(_log_view):
		return
	var lines: PackedStringArray = []
	for entry in Diag.recent_lines(_log_filter, 150):
		lines.append(str(entry.get("line", "")).substr(0, 600))
	lines.reverse()
	_log_view.text = "\n".join(lines) if not lines.is_empty() else "Nothing at this level yet."


## Text of the live log as shown (newest first), for tests.
func log_view_text() -> String:
	return _log_view.text if _log_view != null and is_instance_valid(_log_view) else ""


# -------------------------------------------------------------------------
# About
# -------------------------------------------------------------------------

func _about(parent: Control) -> void:
	parent.add_child(Kit.section_label("Build"))
	_info_line(parent, "App", "Prodot Studio")
	_info_line(parent, "Version", APP_VERSION)
	_info_line(parent, "Engine", _engine_version())
	_info_line(parent, "Package", PACKAGE_NAME)
	_info_line(parent, "Build type", "debug" if OS.is_debug_build() else "release")
	_info_line(parent, "Renderer", Gfx.display_name())
	_info_line(parent, "Driver", RenderingServer.get_current_rendering_driver_name())
	_info_line(parent, "Adapter", RenderingServer.get_video_adapter_name())
	_info_line(parent, "Credit", "dangvietanh0")
	_info_line(parent, "Git", "https://github.com/dangvietanh0/")

	parent.add_child(Kit.vsep())
	parent.add_child(Kit.section_label("Licenses"))
	var licenses := Kit.label("IBM Plex Sans and IBM Plex Mono · SIL Open Font License 1.1\nLucide icons · ISC License\nGodot Engine · MIT License", Kit.TYPE_BODY, Kit.TEXT_MUTED)
	licenses.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(licenses)

	var copy := Kit.text_button("Copy build info", "copy", false, true)
	copy.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	copy.pressed.connect(func() -> void:
		DisplayServer.clipboard_set(_build_info())
		if editor != null and editor.get("_overlay") != null:
			editor.get("_overlay").toast("Build info copied", "check", Kit.SUCCESS)
	)
	parent.add_child(copy)


func _build_info() -> String:
	return "Prodot Studio %s · engine %s · package %s · %s · %s · %s" % [
		APP_VERSION,
		_engine_version(),
		PACKAGE_NAME,
		"debug" if OS.is_debug_build() else "release",
		Gfx.actual_method(),
		OS.get_name(),
	]


# -------------------------------------------------------------------------
# Controls
# -------------------------------------------------------------------------

func _row(parent: Control, title: String, hint: String = "") -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	parent.add_child(row)
	var labels := VBoxContainer.new()
	labels.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	labels.add_theme_constant_override("separation", 1)
	row.add_child(labels)
	labels.add_child(Kit.label(title, Kit.TYPE_BODY, Kit.TEXT))
	if hint != "":
		var hint_label := Kit.label(hint, Kit.TYPE_CAPTION, Kit.TEXT_DIM)
		hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		labels.add_child(hint_label)
	return row


func _info_line(parent: Control, key: String, value: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	parent.add_child(row)
	var key_label := Kit.label(key, Kit.TYPE_BODY, Kit.TEXT_MUTED)
	key_label.custom_minimum_size.x = 120
	row.add_child(key_label)
	var value_label := Kit.mono_label(value, Kit.TYPE_MONO_LARGE, Kit.TEXT)
	value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(value_label)


## Forward+ isolation switches (0.2.7): each one turns off or replaces one
## Forward+ stage at runtime so a GPU hang can be pinned to a stage without a
## new build. See CHANGELOG 0.2.7 for the test order.
func _isolation_section(parent: Control) -> void:
	parent.add_child(Kit.section_label("Forward+ isolation"))
	_info_line(parent, "Active", Gfx.isolation_summary())
	_toggle_row(parent, "Depth pre-pass", "Opaque depth drawn first (Godot default on). Off: one colour pass only", Gfx.iso_depth_prepass, func(value: bool) -> void:
		Gfx.set_isolation("iso_depth_prepass", value)
		_rebuild()
	)
	_choice_row(parent, "Pipelines", "Wait: draw only with specialized pipelines · Godot: stock behaviour · Uber: never specialize", ISO_PIPELINE_OPTIONS, Gfx.iso_pipeline_mode, func(value: Variant) -> void:
		Gfx.set_isolation("iso_pipeline_mode", str(value))
		_rebuild()
	)
	var subgroup_hint := "Subgroup operations in the clustered light loop. Auto: off on Mali and PowerVR, where they crash the GPU (0.3.1 fix), on elsewhere. Takes effect after restart"
	if Gfx.iso_fragment_subgroups != Gfx.iso_fragment_subgroups_active:
		subgroup_hint += " (restart pending: now %s)" % Gfx.iso_fragment_subgroups_active
	_choice_row(parent, "Subgroup light loop", subgroup_hint, ISO_SUBGROUP_OPTIONS, Gfx.iso_fragment_subgroups, func(value: Variant) -> void:
		Gfx.set_isolation("iso_fragment_subgroups", str(value))
		_rebuild()
	)
	_choice_row(parent, "Live render refresh", "Settle: re-render until pipelines are ready (default) · Once: one frame per change · Always: every frame", ISO_REFRESH_OPTIONS, Gfx.iso_refresh, func(value: Variant) -> void:
		Gfx.set_isolation("iso_refresh", str(value))
		_rebuild()
	)
	_choice_row(parent, "Light cluster build", "How omni/spot lights are sorted into screen clusters. CPU: built on the processor and uploaded, no GPU light-volume pass (0.3.0, default) · MSAA: Godot's GPU pass (4x without attachments) · 1x: single sample · Attach: with a real colour target. Takes effect after restart", ISO_CLUSTER_OPTIONS, Gfx.iso_cluster_mode, func(value: Variant) -> void:
		Gfx.set_isolation("iso_cluster_mode", str(value))
		_rebuild()
	)
	_toggle_row(parent, "Cluster bounds checks", "Stops light clustering from writing or reading outside its GPU buffers (0.2.7 fix). Off only to confirm it matters. Takes effect after restart", Gfx.iso_cluster_guards, func(value: bool) -> void:
		Gfx.set_isolation("iso_cluster_guards", value)
		_rebuild()
	)
	if Gfx.restart_pending():
		var pending := Kit.label("Restart needed: some switches are read only when the renderer starts.", Kit.TYPE_BODY, Kit.WARNING)
		pending.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		parent.add_child(pending)
		var restart := Kit.text_button("Restart now", "restart", true, true)
		restart.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		restart.pressed.connect(func() -> void: isolation_restart_requested.emit())
		parent.add_child(restart)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	parent.add_child(actions)
	var run := Kit.text_button("Run test scene (60 s)", "play", true, true)
	run.pressed.connect(run_isolation_test)
	actions.add_child(run)
	var reset := Kit.text_button("Reset switches", "restart", false, true)
	reset.pressed.connect(func() -> void:
		Gfx.reset_isolation()
		_rebuild()
	)
	actions.add_child(reset)


## Open the minimal Forward+ test scene over the whole app. The settings
## sheet closes so nothing else draws while the test runs.
func run_isolation_test() -> Node:
	var test: CanvasLayer = IsolationTestScript.new()
	test.editor_view = editor.get("_view") if editor != null else null
	var host := get_tree().root if is_inside_tree() else null
	if host == null:
		return null
	close()
	host.add_child(test)
	return test


func _toggle_row(parent: Control, title: String, hint: String, value: bool, on_change: Callable, disabled: bool = false) -> void:
	var row := _row(parent, title, hint)
	var strip := _segment(row)
	strip.custom_minimum_size.x = 132.0
	var group := ButtonGroup.new()
	group.allow_unpress = false
	var off := _segment_button("Off")
	off.button_group = group
	off.button_pressed = not value
	off.disabled = disabled
	off.toggled.connect(func(on: bool) -> void:
		if on:
			on_change.call(false)
	)
	strip.add_child(off)
	var on := _segment_button("On")
	on.button_group = group
	on.button_pressed = value
	on.disabled = disabled
	on.toggled.connect(func(selected: bool) -> void:
		if selected:
			on_change.call(true)
	)
	strip.add_child(on)


func _choice_row(parent: Control, title: String, hint: String, options: Array, current: Variant, on_change: Callable, disabled: bool = false) -> void:
	var row := _row(parent, title, hint)
	if options.size() > 4:
		var option := _option_control(options, current, on_change)
		option.disabled = disabled
		row.add_child(option)
		return
	var strip := _segment(row)
	strip.custom_minimum_size.x = 132.0
	var group := ButtonGroup.new()
	group.allow_unpress = false
	for entry in options:
		var data: Dictionary = entry
		var value: Variant = data.get("value")
		var button := _segment_button(str(data.get("label", "")))
		button.button_group = group
		button.button_pressed = value == current
		# A capability row can disable individual options (for example 4K shadows
		# on a mobile-safe profile) without disabling the whole row.
		button.disabled = disabled or bool(data.get("disabled", false))
		button.toggled.connect(func(selected: bool) -> void:
			if selected:
				on_change.call(value)
		)
		strip.add_child(button)


func _segment(parent: Control) -> HBoxContainer:
	var track := PanelContainer.new()
	track.add_theme_stylebox_override("panel", Kit.flat_style(Kit.SURFACE_2, Kit.R_CONTROL, Color(0, 0, 0, 0), 0))
	parent.add_child(track)
	var strip := HBoxContainer.new()
	strip.add_theme_constant_override("separation", 2)
	track.add_child(strip)
	return strip


func _segment_button(text_value: String) -> Button:
	var button := Kit.text_toggle(text_value, "", true)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.add_theme_stylebox_override("normal", Kit.flat_style(Color(0, 0, 0, 0), Kit.R_CONTROL, Color(0, 0, 0, 0), 0))
	button.add_theme_stylebox_override("hover", Kit.flat_style(Kit.SURFACE_HOVER, Kit.R_CONTROL, Color(0, 0, 0, 0), 0))
	button.add_theme_stylebox_override("pressed", Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_CONTROL, Color(0, 0, 0, 0), 0))
	button.add_theme_stylebox_override("hover_pressed", Kit.flat_style(Kit.SURFACE_ACTIVE.lightened(0.04), Kit.R_CONTROL, Color(0, 0, 0, 0), 0))
	button.add_theme_color_override("font_color", Kit.TEXT_MUTED)
	button.add_theme_color_override("font_hover_color", Kit.TEXT)
	button.add_theme_color_override("font_pressed_color", Kit.TEXT)
	return button


func _option_control(options: Array, current: Variant, on_change: Callable) -> OptionButton:
	var option := OptionButton.new()
	option.custom_minimum_size = Vector2(132, 44)
	option.focus_mode = Control.FOCUS_NONE
	option.add_theme_font_override("font", Kit.font_medium)
	option.add_theme_font_size_override("font_size", Kit.TYPE_BODY)
	option.add_theme_color_override("font_color", Kit.TEXT)
	option.add_theme_color_override("font_hover_color", Kit.TEXT)
	option.add_theme_color_override("font_pressed_color", Kit.TEXT)
	option.add_theme_color_override("font_disabled_color", Kit.TEXT_DIM)
	for state in ["normal", "hover", "pressed", "focus"]:
		var fill := Kit.SURFACE_2
		if state == "hover":
			fill = Kit.SURFACE_HOVER
		elif state == "pressed":
			fill = Kit.SURFACE_ACTIVE
		option.add_theme_stylebox_override(state, Kit.flat_style(fill, Kit.R_CONTROL, Color(0, 0, 0, 0), 0))
	option.add_theme_stylebox_override("disabled", Kit.flat_style(Kit.SURFACE, Kit.R_CONTROL, Color(0, 0, 0, 0), 0))
	var selected := 0
	for i in range(options.size()):
		var data: Dictionary = options[i]
		option.add_item(str(data.get("label", "")), i)
		option.set_item_metadata(i, data.get("value"))
		option.set_item_disabled(i, bool(data.get("disabled", false)))
		if data.get("value") == current:
			selected = i
	option.selected = selected
	var popup := option.get_popup()
	popup.add_theme_font_override("font", Kit.font_regular)
	popup.add_theme_font_size_override("font_size", Kit.TYPE_BODY)
	popup.add_theme_stylebox_override("panel", Kit.flat_style(Kit.SURFACE_2, Kit.R_FLOAT, Kit.BORDER, 1))
	popup.add_theme_color_override("font_color", Kit.TEXT)
	popup.add_theme_color_override("font_hover_color", Kit.TEXT)
	popup.add_theme_color_override("font_disabled_color", Kit.TEXT_DIM)
	option.item_selected.connect(func(index: int) -> void:
		on_change.call(option.get_item_metadata(index))
	)
	return option


func _number_row(parent: Control, title: String, unit: String, minimum: float, maximum: float, step: float, value: float, on_change: Callable) -> void:
	var row := _row(parent, title, "")
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	row.add_child(box)
	var field := Kit.line_edit()
	field.custom_minimum_size = Vector2(96, 44)
	field.text = _format_number(value, step)
	field.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER_DECIMAL
	box.add_child(field)
	if unit != "":
		var unit_label := Kit.mono_label(unit, Kit.TYPE_MONO, Kit.TEXT_DIM)
		unit_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		box.add_child(unit_label)
	var apply := func() -> void:
		var text := field.text.strip_edges()
		var parsed := value
		if text.is_valid_float():
			parsed = float(text)
		parsed = clampf(snappedf(parsed, step), minimum, maximum)
		field.text = _format_number(parsed, step)
		on_change.call(parsed)
	field.text_submitted.connect(func(_text: String) -> void: apply.call())
	field.focus_exited.connect(func() -> void: apply.call())


func _format_number(value: float, step: float) -> String:
	if step >= 1.0:
		return "%d" % int(round(value))
	if step >= 0.1:
		return "%.1f" % value
	return "%.2f" % value


func _section_reset(parent: Control, section: String, label_text: String) -> void:
	var button := Kit.text_button(label_text, "rotate-ccw", false, true)
	button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	button.pressed.connect(func() -> void:
		Prefs.reset_section(section)
		if section == "graphics":
			Gfx.apply_preset("balanced")
		if editor != null and editor.has_method("_on_settings_pref_changed"):
			editor.call("_on_settings_pref_changed", section + ".reset")
		_rebuild()
	)
	parent.add_child(button)


# -------------------------------------------------------------------------
# Runtime wiring
# -------------------------------------------------------------------------

func _exit_tree() -> void:
	if Perf.sample_updated.is_connected(_refresh_stats):
		Perf.sample_updated.disconnect(_refresh_stats)


func _after_pref_change(key: String) -> void:
	if editor != null and editor.has_method("_on_settings_pref_changed"):
		editor.call("_on_settings_pref_changed", key)
	if key.begins_with("performance.") or key == "editor.show_fps":
		_refresh_stats(Perf.sample())


func _engine_version() -> String:
	var info := Engine.get_version_info()
	return "%d.%d.%d-%s" % [
		int(info.get("major", 4)),
		int(info.get("minor", 0)),
		int(info.get("patch", 0)),
		str(info.get("status", "stable")),
	]
