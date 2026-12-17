extends Node
## Shared visual language for Prodot Studio.
## Autoloaded as `Kit`. Owns the UI theme, fonts and the small SVG icon set.
## Everything here is deliberately conservative: a pure black stage, near-black
## elevation surfaces and luminance-only state. No gradients, no hue in the
## chrome, and no panel outlines by default (the 2026-11-01 black-chrome
## override). Borders that remain are semantic: fields, focus rings, the one
## destructive red.

const Tokens = preload("res://src/ui/tokens.gd")

const BG := Tokens.BG
const SURFACE := Tokens.SURFACE
const SURFACE_2 := Tokens.SURFACE_2
const SURFACE_3 := Tokens.SURFACE_3
const SURFACE_HOVER := Tokens.SURFACE_HOVER
const SURFACE_ACTIVE := Tokens.SURFACE_ACTIVE
const BORDER := Tokens.BORDER
const BORDER_SOFT := Tokens.BORDER_SOFT
const CONTROL_BORDER := Tokens.CONTROL_BORDER
const TEXT := Tokens.TEXT
const TEXT_MUTED := Tokens.TEXT_MUTED
const TEXT_DIM := Tokens.TEXT_DIM

# Time and focus are separate luminance roles: keys, the playhead and the 3D
# selection are TIME; panels, tools and primary actions are FOCUS.
const TIME := Tokens.TIME
const TIME_BRIGHT := Tokens.TIME_BRIGHT
const TIME_DARK := Tokens.TIME_DARK
# Legacy aliases. Prefer the TIME names in new code.
const ACCENT := Tokens.TIME
const ACCENT_BRIGHT := Tokens.TIME_BRIGHT
const ACCENT_DARK := Tokens.TIME_DARK
const FOCUS := Tokens.FOCUS
const FOCUS_BRIGHT := Tokens.FOCUS_BRIGHT
const FOCUS_DARK := Tokens.FOCUS_DARK
const DANGER := Tokens.DANGER
const SUCCESS := Tokens.SUCCESS
const WARNING := Tokens.WARNING
const SCRIM := Tokens.SCRIM
const GRID := Tokens.GRID
const GRID_MAJOR := Tokens.GRID_MAJOR

const AXIS_X := Tokens.AXIS_X
const AXIS_Y := Tokens.AXIS_Y
const AXIS_Z := Tokens.AXIS_Z

# Type roles are re-exported so call sites never hand-pick a size.
const TYPE_CAPTION := Tokens.TYPE_CAPTION
const TYPE_BODY := Tokens.TYPE_BODY
const TYPE_EMPHASIS := Tokens.TYPE_EMPHASIS
const TYPE_TITLE := Tokens.TYPE_TITLE
const TYPE_PAGE := Tokens.TYPE_PAGE
const TYPE_MONO := Tokens.TYPE_MONO
const TYPE_MONO_LARGE := Tokens.TYPE_MONO_LARGE
const TYPE_RULER := Tokens.TYPE_RULER
const FIELD := Tokens.FIELD
const R_PANEL := Tokens.R_PANEL
const R_CONTROL := Tokens.R_CONTROL
const R_FLOAT := Tokens.R_FLOAT
const GUTTER := Tokens.GUTTER
const MOTION_FAST := Tokens.MOTION_FAST
const MOTION_BASE := Tokens.MOTION_BASE

# Action geometry: primary actions are landscape rectangles, never squares.
# Footer secondaries still clear the 44 dp touch floor with room for a label.
const ACTION_MIN_WIDTH := 96.0
const FOOTER_MIN_WIDTH := 80.0
## Scroll surfaces show an 8 dp track but keep a 44 dp grab target.
const SCROLL_TRACK := 8.0
const SCROLL_GRAB := 44.0

const FONT_UI := "res://assets/fonts/IBMPlexSans-Regular.ttf"
const FONT_UI_MEDIUM := "res://assets/fonts/IBMPlexSans-Medium.ttf"
const FONT_UI_SEMIBOLD := "res://assets/fonts/IBMPlexSans-SemiBold.ttf"
const FONT_MONO := "res://assets/fonts/IBMPlexMono-Regular.ttf"
const ICON_DIR := "res://assets/icons/"

var theme: Theme
var font_regular: Font
var font_medium: Font
var font_semibold: Font
var font_mono: Font

var _fonts: Dictionary = {}
var _icons: Dictionary = {}
var _icon_cache: Dictionary = {}

func _ready() -> void:
	_load_fonts()
	_build_theme()
	# Autoloads are ready before the main scene, so the root window is the only
	# reliable place to install the theme for every screen and modal.
	if get_tree() != null:
		get_tree().root.theme = theme

func _load_fonts() -> void:
	font_regular = _load_face(FONT_UI)
	font_medium = _load_face(FONT_UI_MEDIUM)
	font_semibold = _load_face(FONT_UI_SEMIBOLD)
	font_mono = _load_face(FONT_MONO)
	if font_regular == ThemeDB.fallback_font:
		push_warning("Prodot Studio: IBM Plex Sans could not be loaded, using the engine UI font.")
	_fonts = {
		400: font_regular,
		500: font_medium,
		600: font_semibold,
	}

func _load_face(path: String) -> Font:
	var file := FontFile.new()
	var err := file.load_dynamic_font(path)
	if err != OK:
		return ThemeDB.fallback_font
	return file

func _build_theme() -> void:
	theme = Theme.new()
	theme.default_font = font_regular
	theme.default_font_size = TYPE_BODY

	# ---- Core controls ------------------------------------------------
	# Controls carry the 2 px radius; only panel bodies are cut square. The
	# fill alone carries hover and press: a hairline around every button turned
	# the workbench into a wireframe.
	var clear := Color(0, 0, 0, 0)
	var base_button := flat_style(clear, R_CONTROL, clear, 0)
	var hover_button := flat_style(SURFACE_HOVER, R_CONTROL, clear, 0)
	var pressed_button := flat_style(SURFACE_ACTIVE, R_CONTROL, clear, 0)
	var disabled_button := flat_style(clear, R_CONTROL, clear, 0)

	theme.set_stylebox("normal", "Button", base_button)
	theme.set_stylebox("hover", "Button", hover_button)
	theme.set_stylebox("pressed", "Button", pressed_button)
	theme.set_stylebox("hover_pressed", "Button", flat_style(SURFACE_ACTIVE.lightened(0.04), R_CONTROL, clear, 0))
	theme.set_stylebox("disabled", "Button", disabled_button)
	theme.set_stylebox("focus", "Button", flat_style(clear, R_CONTROL, FOCUS * Color(1, 1, 1, 0.5), 1))
	theme.set_color("font_color", "Button", TEXT)
	theme.set_color("font_hover_color", "Button", TEXT)
	theme.set_color("font_pressed_color", "Button", FOCUS_BRIGHT)
	theme.set_color("font_hover_pressed_color", "Button", FOCUS_BRIGHT)
	theme.set_color("font_focus_color", "Button", TEXT)
	theme.set_color("font_disabled_color", "Button", TEXT_DIM)
	theme.set_color("icon_normal_color", "Button", TEXT_MUTED)
	theme.set_color("icon_hover_color", "Button", TEXT)
	theme.set_color("icon_pressed_color", "Button", FOCUS_BRIGHT)
	theme.set_color("icon_hover_pressed_color", "Button", FOCUS_BRIGHT)
	theme.set_color("icon_focus_color", "Button", TEXT)
	theme.set_color("icon_disabled_color", "Button", TEXT_DIM * Color(1, 1, 1, 0.45))
	theme.set_font("font", "Button", font_medium)
	theme.set_font_size("font_size", "Button", TYPE_BODY)
	theme.set_constant("h_separation", "Button", 7)

	# Primary action: the one white fill in the interface. Black type on white
	# keeps the workbench monochrome and makes the intended action obvious.
	theme.set_type_variation("PrimaryButton", "Button")
	theme.set_stylebox("normal", "PrimaryButton", flat_style(FOCUS, R_CONTROL, FOCUS))
	theme.set_stylebox("hover", "PrimaryButton", flat_style(FOCUS_BRIGHT, R_CONTROL, FOCUS_BRIGHT))
	theme.set_stylebox("pressed", "PrimaryButton", flat_style(FOCUS.darkened(0.14), R_CONTROL, FOCUS.darkened(0.14)))
	theme.set_stylebox("hover_pressed", "PrimaryButton", flat_style(FOCUS.darkened(0.14), R_CONTROL, FOCUS.darkened(0.14)))
	theme.set_stylebox("focus", "PrimaryButton", flat_style(clear, R_CONTROL, FOCUS_BRIGHT))
	theme.set_color("font_color", "PrimaryButton", BG)
	theme.set_color("font_hover_color", "PrimaryButton", BG)
	theme.set_color("font_pressed_color", "PrimaryButton", BG)
	theme.set_color("font_hover_pressed_color", "PrimaryButton", BG)
	theme.set_color("icon_normal_color", "PrimaryButton", BG)
	theme.set_color("icon_hover_color", "PrimaryButton", BG)
	theme.set_color("icon_pressed_color", "PrimaryButton", BG)
	theme.set_color("icon_hover_pressed_color", "PrimaryButton", BG)
	theme.set_font("font", "PrimaryButton", font_semibold)

	# Quiet action: no frame, only a surface on hover.
	theme.set_type_variation("QuietButton", "Button")
	theme.set_stylebox("normal", "QuietButton", flat_style(clear, R_CONTROL, clear, 0))
	theme.set_stylebox("hover", "QuietButton", flat_style(SURFACE_HOVER, R_CONTROL, clear, 0))
	theme.set_stylebox("pressed", "QuietButton", flat_style(SURFACE_ACTIVE, R_CONTROL, clear, 0))
	theme.set_stylebox("hover_pressed", "QuietButton", flat_style(SURFACE_ACTIVE, R_CONTROL, clear, 0))
	theme.set_color("font_color", "QuietButton", TEXT)
	theme.set_color("icon_normal_color", "QuietButton", TEXT_MUTED)

	# Small action: a compact chip. The fill separates it from the panel; a
	# hairline around every chip made the workbench look like a wireframe.
	theme.set_type_variation("SmallButton", "Button")
	theme.set_font("font", "SmallButton", font_medium)
	theme.set_font_size("font_size", "SmallButton", TYPE_CAPTION)
	theme.set_stylebox("normal", "SmallButton", flat_style(SURFACE_2, R_CONTROL, clear, 0))
	theme.set_stylebox("hover", "SmallButton", flat_style(SURFACE_HOVER, R_CONTROL, clear, 0))
	theme.set_stylebox("pressed", "SmallButton", flat_style(SURFACE_ACTIVE, R_CONTROL, clear, 0))
	theme.set_stylebox("hover_pressed", "SmallButton", flat_style(SURFACE_ACTIVE, R_CONTROL, clear, 0))
	theme.set_constant("h_separation", "SmallButton", 5)

	# Label.
	theme.set_color("font_color", "Label", TEXT)
	theme.set_font("font", "Label", font_regular)
	theme.set_font_size("font_size", "Label", TYPE_BODY)

	# Panels carry no outline (2026-11-01 black-chrome override): the fill
	# elevation alone separates a panel from the black stage. Separators and
	# hairlines are added explicitly where dense rows need them.
	theme.set_stylebox("panel", "PanelContainer", flat_style(SURFACE, 0, clear, 0))
	theme.set_stylebox("panel", "Panel", flat_style(SURFACE, 0, clear, 0))

	# LineEdit. Fields are 44 dp tall everywhere: a comfortable touch target
	# with 12 dp of horizontal breathing room and a 13 sp value. The edge is
	# a control boundary, so it uses CONTROL_BORDER (>= 3:1 on the fill), not
	# the quiet separator hairline.
	var field := flat_style(SURFACE_2, R_CONTROL, CONTROL_BORDER)
	field.content_margin_left = 12
	field.content_margin_right = 12
	field.content_margin_top = 10
	field.content_margin_bottom = 10
	var field_focus := flat_style(SURFACE_2, R_CONTROL, FOCUS * Color(1, 1, 1, 0.65))
	field_focus.content_margin_left = 12
	field_focus.content_margin_right = 12
	field_focus.content_margin_top = 10
	field_focus.content_margin_bottom = 10
	theme.set_stylebox("normal", "LineEdit", field)
	theme.set_stylebox("focus", "LineEdit", field_focus)
	theme.set_stylebox("read_only", "LineEdit", field)
	theme.set_color("font_color", "LineEdit", TEXT)
	theme.set_color("font_placeholder_color", "LineEdit", TEXT_MUTED)
	theme.set_color("caret_color", "LineEdit", FOCUS_BRIGHT)
	theme.set_color("selection_color", "LineEdit", FOCUS * Color(1, 1, 1, 0.24))
	theme.set_font("font", "LineEdit", font_regular)
	theme.set_font_size("font_size", "LineEdit", TYPE_EMPHASIS)

	# Scrollbars: thin, almost invisible until hovered.
	theme.set_stylebox("scroll", "VScrollBar", flat_style(Color(0, 0, 0, 0), 0, Color(0, 0, 0, 0)))
	theme.set_stylebox("grabber", "VScrollBar", flat_style(BORDER, 0, Color(0, 0, 0, 0)))
	theme.set_stylebox("grabber_highlight", "VScrollBar", flat_style(TEXT_DIM, 0, Color(0, 0, 0, 0)))
	theme.set_stylebox("grabber_pressed", "VScrollBar", flat_style(TEXT_MUTED, 0, Color(0, 0, 0, 0)))
	theme.set_stylebox("scroll", "HScrollBar", flat_style(Color(0, 0, 0, 0), 0, Color(0, 0, 0, 0)))
	theme.set_stylebox("grabber", "HScrollBar", flat_style(BORDER, 0, Color(0, 0, 0, 0)))
	theme.set_stylebox("grabber_highlight", "HScrollBar", flat_style(TEXT_DIM, 0, Color(0, 0, 0, 0)))
	theme.set_stylebox("grabber_pressed", "HScrollBar", flat_style(TEXT_MUTED, 0, Color(0, 0, 0, 0)))

	# Popup menus (only used where a native dropdown is genuinely useful).
	# Floating surfaces take the 4 px radius; they are detached from the
	# square panel grid underneath them.
	theme.set_stylebox("panel", "PopupMenu", flat_style(SURFACE_2, R_FLOAT, BORDER))
	theme.set_stylebox("hover", "PopupMenu", flat_style(SURFACE_ACTIVE, R_CONTROL, Color(0, 0, 0, 0)))
	theme.set_color("font_color", "PopupMenu", TEXT)
	theme.set_color("font_hover_color", "PopupMenu", TEXT)
	theme.set_color("font_accelerator_color", "PopupMenu", TEXT_DIM)
	theme.set_font("font", "PopupMenu", font_regular)
	theme.set_font_size("font_size", "PopupMenu", 12)
	# Native menu rows still have to clear the 44 dp touch floor. Godot builds
	# a row as max(font_height, icon_height) + v_separation; IBM Plex Sans at
	# 12 sp is 17 px, so 28 gives a 45 dp row.
	theme.set_constant("v_separation", "PopupMenu", 28)
	theme.set_constant("item_start_padding", "PopupMenu", 12)
	theme.set_constant("item_end_padding", "PopupMenu", 12)

	# Tooltip.
	theme.set_stylebox("panel", "TooltipPanel", flat_style(SURFACE_2, R_FLOAT, BORDER))
	theme.set_color("font_color", "TooltipLabel", TEXT)
	theme.set_font("font", "TooltipLabel", font_regular)
	theme.set_font_size("font_size", "TooltipLabel", 11)

	# Progress, mostly for render operations.
	theme.set_stylebox("background", "ProgressBar", flat_style(SURFACE_2, R_CONTROL, BORDER_SOFT))
	theme.set_stylebox("fill", "ProgressBar", flat_style(FOCUS, R_CONTROL, FOCUS))
	theme.set_color("font_color", "ProgressBar", TEXT_MUTED)
	theme.set_font_size("font_size", "ProgressBar", TYPE_CAPTION)

func flat_style(color: Color, radius: int = 0, border: Color = BORDER, border_width: int = 1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.border_color = border
	sb.set_border_width_all(border_width if border.a > 0.0 else 0)
	sb.set_corner_radius_all(radius)
	sb.anti_aliasing = true
	return sb

func style_with_margins(color: Color, radius: int, border: Color, border_width: int, margins: Vector4) -> StyleBoxFlat:
	var sb := flat_style(color, radius, border, border_width)
	sb.content_margin_left = margins.x
	sb.content_margin_top = margins.y
	sb.content_margin_right = margins.z
	sb.content_margin_bottom = margins.w
	return sb

## Panel bodies are square. Controls carry a 2 px radius; floating surfaces
## (menus, dialogs, toasts) carry 4 px. Keeping these three helpers separate
## stops a control radius from leaking onto a panel.
## Panel helpers default to a transparent border: panels separate by elevation,
## not by an outline. Call sites that genuinely need a frame (fields, the
## destructive red, a floating popup) ask for one explicitly.
func panel_style(color: Color = SURFACE, border: Color = Color(0, 0, 0, 0)) -> StyleBoxFlat:
	return flat_style(color, R_PANEL, border)

func control_style(color: Color = SURFACE_3, border: Color = Color(0, 0, 0, 0)) -> StyleBoxFlat:
	return flat_style(color, R_CONTROL, border)

func float_style(color: Color = SURFACE_2, border: Color = Color(0, 0, 0, 0)) -> StyleBoxFlat:
	return flat_style(color, R_FLOAT, border)

# ---- Small constructors -------------------------------------------------

func label(text_value: String, size: int = TYPE_BODY, color: Color = TEXT, weight: int = 400) -> Label:
	var l := Label.new()
	l.text = text_value
	l.add_theme_color_override("font_color", color)
	l.add_theme_font_override("font", font_for(weight))
	# 11 sp is the readable floor for product UI. Ten sp survives only on the
	# timeline ruler, where the glyphs are ticks rather than prose.
	l.add_theme_font_size_override("font_size", maxi(size, TYPE_CAPTION))
	return l

func section_label(text_value: String) -> Label:
	# Section eyebrows are the one place the UI uses the mono face at label
	# scale. It reads as instrumentation rather than prose and gives the
	# workbench a voice distinct from the previous sans-only pass.
	var l := mono_label(text_value.to_upper(), TYPE_CAPTION, TEXT_DIM)
	return l

func mono_label(text_value: String, size: int = TYPE_MONO, color: Color = TEXT) -> Label:
	var l := Label.new()
	l.text = text_value
	l.add_theme_color_override("font_color", color)
	l.add_theme_font_override("font", font_mono)
	l.add_theme_font_size_override("font_size", maxi(size, TYPE_MONO))
	return l

func font_for(weight: int) -> Font:
	var key := 400
	if weight >= 600:
		key = 600
	elif weight >= 500:
		key = 500
	return _fonts.get(key, font_regular)

## Touch input is translated to mouse events for standard Godot controls.
## Custom controls handle the original touch event, so they ignore the
## synthesized mouse copy to avoid acting twice on one finger.
func is_emulated_mouse(event: InputEvent) -> bool:
	return event is InputEventMouse and event.device == InputEvent.DEVICE_ID_EMULATION

## Makes a Control activate on a clean tap or click rather than on press.
## This lets a ScrollContainer start a drag when the same gesture begins on
## the control, and prevents a scroll flick from opening an item.
func bind_tap(control: Control, on_tap: Callable, touch_threshold: float = 12.0, mouse_threshold: float = 6.0) -> void:
	control.gui_input.connect(_tap_input.bind(control, on_tap, touch_threshold, mouse_threshold))

func _tap_input(event: InputEvent, control: Control, on_tap: Callable, touch_threshold: float, mouse_threshold: float) -> void:
	if is_emulated_mouse(event):
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			control.set_meta("_kinema_tap_active", true)
			control.set_meta("_kinema_tap_start", touch.position)
			control.set_meta("_kinema_tap_travel", 0.0)
			return
		var travel := float(control.get_meta("_kinema_tap_travel", 0.0))
		var active := bool(control.get_meta("_kinema_tap_active", false))
		control.set_meta("_kinema_tap_active", false)
		if active and travel <= touch_threshold:
			on_tap.call()
	elif event is InputEventScreenDrag:
		if bool(control.get_meta("_kinema_tap_active", false)):
			control.set_meta("_kinema_tap_travel", float(control.get_meta("_kinema_tap_travel", 0.0)) + (event as InputEventScreenDrag).relative.length())
	elif event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index != MOUSE_BUTTON_LEFT:
			return
		if button.pressed:
			control.set_meta("_kinema_tap_active", true)
			control.set_meta("_kinema_tap_start", button.position)
			control.set_meta("_kinema_tap_travel", 0.0)
			return
		var travel := float(control.get_meta("_kinema_tap_travel", 0.0))
		var start := Vector2(control.get_meta("_kinema_tap_start", button.position))
		var active := bool(control.get_meta("_kinema_tap_active", false))
		control.set_meta("_kinema_tap_active", false)
		if active and maxf(travel, button.position.distance_to(start)) <= mouse_threshold:
			on_tap.call()
	elif event is InputEventMouseMotion:
		if bool(control.get_meta("_kinema_tap_active", false)):
			var motion := event as InputEventMouseMotion
			var start := Vector2(control.get_meta("_kinema_tap_start", motion.position))
			control.set_meta("_kinema_tap_travel", motion.position.distance_to(start))

func icon_texture(icon_name: String) -> Texture2D:
	if _icons.has(icon_name):
		return _icons[icon_name]
	var path := ICON_DIR + icon_name + ".svg"
	if not FileAccess.file_exists(path):
		path = ICON_DIR + "circle-dot.svg"
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	var svg := f.get_as_text()
	var image := Image.new()
	if image.load_svg_from_string(svg, 2.5) != OK:
		return null
	var texture := ImageTexture.create_from_image(image)
	_icons[icon_name] = texture
	return texture


## One texture for a leading glyph plus a trailing menu affordance, so a text
## button can advertise a menu without a second child icon or a wider row.
func combined_icon_texture(icon_names: Array, gap: int = 3) -> Texture2D:
	var key := "__combined__" + "|".join(PackedStringArray(icon_names))
	if _icons.has(key):
		return _icons[key]
	var images: Array[Image] = []
	var total_width := 0
	var height := 0
	for icon_name in icon_names:
		var texture := icon_texture(str(icon_name))
		if texture == null:
			continue
		var image := texture.get_image()
		if image == null:
			continue
		images.append(image)
		total_width += image.get_width()
		height = maxi(height, image.get_height())
	if images.is_empty():
		return null
	total_width += gap * maxi(0, images.size() - 1)
	var combined := Image.create(total_width, height, false, Image.FORMAT_RGBA8)
	combined.fill(Color(0, 0, 0, 0))
	var x := 0
	for image in images:
		var y := int((height - image.get_height()) / 2.0)
		combined.blit_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), Vector2i(x, y))
		x += image.get_width() + gap
	var result := ImageTexture.create_from_image(combined)
	_icons[key] = result
	return result

func icon(icon_name: String, color: Color = TEXT_MUTED, size: int = 18) -> TextureRect:
	var t := TextureRect.new()
	t.texture = icon_texture(icon_name)
	t.custom_minimum_size = Vector2(size, size)
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.modulate = color
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return t

func icon_button(icon_name: String, tooltip: String = "", size: int = 44, icon_size: int = 20) -> Button:
	var b := Button.new()
	b.tooltip_text = tooltip
	style_icon_button(b, icon_name, size, icon_size)
	return b

## Applies the shared icon-button icon, target, and colors to an existing
## button. Authored scenes bind a bare node; this keeps it visually identical to
## the `icon_button()` construction path.
func style_icon_button(button: Button, icon_name: String, size: int = 44, icon_size: int = 20) -> void:
	button.icon = icon_texture(icon_name)
	button.expand_icon = false
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	# Call sites sometimes ask for a visually small glyph. The target still has
	# to be a full 44 dp; only the icon inside it shrinks.
	var target := maxi(size, int(Tokens.HIT))
	button.custom_minimum_size = Vector2(target, target)
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_constant_override("icon_max_width", icon_size)
	button.add_theme_constant_override("h_separation", 0)
	button.add_theme_color_override("icon_normal_color", TEXT_MUTED)
	button.add_theme_color_override("icon_hover_color", TEXT)
	button.add_theme_color_override("icon_pressed_color", FOCUS_BRIGHT)
	button.add_theme_stylebox_override("normal", flat_style(Color(0, 0, 0, 0), R_CONTROL, Color(0, 0, 0, 0), 0))
	button.add_theme_stylebox_override("hover", flat_style(SURFACE_HOVER, R_CONTROL, Color(0, 0, 0, 0), 0))
	button.add_theme_stylebox_override("pressed", flat_style(SURFACE_ACTIVE, R_CONTROL, Color(0, 0, 0, 0), 0))
	button.add_theme_stylebox_override("hover_pressed", flat_style(SURFACE_ACTIVE, R_CONTROL, Color(0, 0, 0, 0), 0))
	button.add_theme_stylebox_override("focus", flat_style(Color(0, 0, 0, 0), R_CONTROL, Color(0, 0, 0, 0), 0))

func text_button(text_value: String, icon_name: String = "", primary: bool = false, compact: bool = false) -> Button:
	var b := Button.new()
	b.text = text_value
	b.focus_mode = Control.FOCUS_NONE
	if icon_name != "":
		b.icon = icon_texture(icon_name)
		b.add_theme_constant_override("icon_max_width", 15)
	b.custom_minimum_size = Vector2(ACTION_MIN_WIDTH, Tokens.HIT) if primary else Vector2(Tokens.HIT, Tokens.HIT)
	if primary:
		# A primary action is a landscape 96x44 box, not a full-width banner.
		# Callers that put it in a VBox must not let FILL stretch it.
		b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.add_theme_constant_override("h_separation", 6)
	if primary:
		b.theme_type_variation = "PrimaryButton"
	elif compact:
		b.theme_type_variation = "SmallButton"
	else:
		b.theme_type_variation = "QuietButton"
	return b

func set_icon(button: Button, icon_name: String) -> void:
	button.icon = icon_texture(icon_name)

func set_icon_active(button: Button, active: bool, edge: String = "left") -> void:
	if active:
		button.add_theme_color_override("icon_normal_color", FOCUS_BRIGHT)
		button.add_theme_color_override("icon_hover_color", FOCUS_BRIGHT)
		button.add_theme_color_override("icon_pressed_color", FOCUS_BRIGHT)
		# Active tools read from a filled cell plus a single bright edge. A
		# full outline competed with the field frames in the inspector. The
		# edge follows the rail: left for a column, bottom for a strip.
		# Selected rows and toggles use the one ACTIVE fill from the token
		# table, so every "on" state in the workbench reads the same.
		button.add_theme_stylebox_override("normal", _active_edge_style(SURFACE_ACTIVE, edge))
		button.add_theme_stylebox_override("hover", _active_edge_style(SURFACE_ACTIVE.lightened(0.04), edge))
		button.add_theme_stylebox_override("pressed", _active_edge_style(SURFACE_ACTIVE.darkened(0.06), edge))
		button.add_theme_stylebox_override("hover_pressed", _active_edge_style(SURFACE_ACTIVE.lightened(0.04), edge))
	else:
		button.add_theme_color_override("icon_normal_color", TEXT_MUTED)
		button.add_theme_color_override("icon_hover_color", TEXT)
		button.add_theme_color_override("icon_pressed_color", FOCUS_BRIGHT)
		button.add_theme_stylebox_override("normal", flat_style(Color(0, 0, 0, 0), R_CONTROL, Color(0, 0, 0, 0), 0))
		button.add_theme_stylebox_override("hover", flat_style(SURFACE_HOVER, R_CONTROL, Color(0, 0, 0, 0), 0))
		button.add_theme_stylebox_override("pressed", flat_style(SURFACE_ACTIVE, R_CONTROL, Color(0, 0, 0, 0), 0))
		button.add_theme_stylebox_override("hover_pressed", flat_style(SURFACE_ACTIVE, R_CONTROL, Color(0, 0, 0, 0), 0))

func _active_edge_style(fill: Color, edge: String) -> StyleBoxFlat:
	var style := flat_style(fill, R_CONTROL, FOCUS_BRIGHT, 0)
	if edge == "bottom":
		style.border_width_bottom = 1
	else:
		style.border_width_left = 1
	return style

func text_toggle(text_value: String, icon_name: String = "", accent: bool = false) -> Button:
	var b := Button.new()
	b.text = text_value
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size.y = Tokens.HIT
	b.add_theme_font_override("font", font_medium)
	b.add_theme_font_size_override("font_size", TYPE_BODY)
	b.add_theme_color_override("font_color", TEXT_MUTED)
	b.add_theme_color_override("font_hover_color", TEXT)
	b.add_theme_color_override("font_pressed_color", TEXT)
	b.add_theme_color_override("font_hover_pressed_color", TEXT)
	b.add_theme_color_override("icon_normal_color", TEXT_MUTED)
	b.add_theme_color_override("icon_hover_color", TEXT)
	b.add_theme_color_override("icon_pressed_color", TEXT)
	b.add_theme_color_override("icon_hover_pressed_color", TEXT)
	b.add_theme_stylebox_override("normal", style_with_margins(Color(0, 0, 0, 0), R_CONTROL, Color(0, 0, 0, 0), 0, Vector4(9, 2, 9, 2)))
	b.add_theme_stylebox_override("hover", style_with_margins(SURFACE_HOVER, R_CONTROL, Color(0, 0, 0, 0), 0, Vector4(9, 2, 9, 2)))
	b.add_theme_stylebox_override("pressed", style_with_margins(SURFACE_ACTIVE, R_CONTROL, Color(0, 0, 0, 0), 0, Vector4(9, 2, 9, 2)))
	b.add_theme_stylebox_override("hover_pressed", style_with_margins(SURFACE_ACTIVE.lightened(0.04), R_CONTROL, Color(0, 0, 0, 0), 0, Vector4(9, 2, 9, 2)))
	b.add_theme_stylebox_override("focus", flat_style(Color(0, 0, 0, 0), R_CONTROL, Color(0, 0, 0, 0), 0))
	if icon_name != "":
		b.icon = icon_texture(icon_name)
		b.add_theme_constant_override("icon_max_width", 14)
		b.add_theme_constant_override("h_separation", 5)
	return b

func panel(color: Color = SURFACE, border: Color = Color(0, 0, 0, 0), radius: int = 0) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", flat_style(color, radius, border))
	return p

func style_panel(p: Control, color: Color = SURFACE, border: Color = Color(0, 0, 0, 0), radius: int = 0, border_width: int = 1) -> void:
	p.add_theme_stylebox_override("panel", flat_style(color, radius, border, border_width))

func line_edit(placeholder: String = "", size: int = TYPE_EMPHASIS) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.add_theme_font_override("font", font_regular)
	e.add_theme_font_size_override("font_size", size)
	e.custom_minimum_size.y = Tokens.FIELD
	return e

## A thin graphite scrollbar that belongs to the workbench rather than to the
## platform theme. The theme already carries these styles, but ScrollContainer
## instances are occasionally built before the root theme is inherited; setting
## them on the instance makes the result deterministic.
##
## Task 16 owns the helper and the shared 8/44 metrics; Task 13 owns the
## toolbar's specialized arrows/thumb and may keep its own drawing on top.
const SCROLL_HIT := 44.0
const SCROLL_DEADZONE := 8.0
const SCROLL_PAD := 8.0
const SCROLL_META := "kinema_scroll"
const SCROLL_AXIS_META := "kinema_scroll_axis"
const SCROLL_BODY := "KinemaScrollBody"
const SCROLL_DRIVE := "KinemaScrollDrive"


## One touch gesture driver per configured viewport. It observes a press
## without consuming it, so a tap still reaches the child. Once the finger
## travels past the 8 dp deadzone it locks the dominant axis, cancels the
## pending child press with a synthetic far drag/release, and scrolls manually.
## Nested scrolls are resolved by letting only the innermost same-axis viewport
## become a candidate; a different axis can still take the gesture.
class ScrollDrive extends Node:
	var scroll: ScrollContainer
	var axis := "vertical"

	var _index := -1
	var _start := Vector2.ZERO
	var _start_scroll := 0.0
	var _locked := false
	var _gesture_axis := ""
	var _unsupported := false
	var _claimed := false
	var _cancelled := false

	func _ready() -> void:
		if scroll != null and not scroll.visibility_changed.is_connected(_on_scroll_visibility_changed):
			scroll.visibility_changed.connect(_on_scroll_visibility_changed)

	func _on_scroll_visibility_changed() -> void:
		if scroll == null or not is_instance_valid(scroll) or not scroll.is_visible_in_tree():
			_release_claim()
			_reset()

	func _input(event: InputEvent) -> void:
		if scroll == null or not is_instance_valid(scroll) or not scroll.is_visible_in_tree():
			if _index != -1:
				_release_claim()
				_reset()
			return
		var viewport := get_viewport()
		if viewport == null or viewport.has_meta("_kinema_scroll_synthetic"):
			return
		if event is InputEventScreenTouch:
			_handle_touch(event as InputEventScreenTouch)
		elif event is InputEventScreenDrag:
			_handle_drag(event as InputEventScreenDrag)

	func _exit_tree() -> void:
		_release_claim()
		_reset()

	func _top_key(index: int) -> String:
		return "_kinema_scroll_top_%d" % index

	func _claim_key(index: int) -> String:
		return "_kinema_scroll_claim_%s_%d" % [axis, index]

	func _release_claim() -> void:
		if _index == -1:
			return
		var viewport := get_viewport()
		if viewport == null:
			return
		var key := _claim_key(_index)
		if viewport.has_meta(key) and viewport.get_meta(key) == self:
			viewport.remove_meta(key)
		var tkey := _top_key(_index)
		if viewport.has_meta(tkey) and viewport.get_meta(tkey) == self:
			viewport.remove_meta(tkey)

	func _handle_touch(event: InputEventScreenTouch) -> void:
		var viewport := get_viewport()
		var claim_key := _claim_key(event.index)
		var top_key := _top_key(event.index)
		if event.pressed:
			if _index != -1 or not scroll.get_global_rect().has_point(event.position):
				return
			if viewport != null and viewport.has_meta(claim_key):
				var claimant = viewport.get_meta(claim_key)
				if is_instance_valid(claimant) and claimant != self:
					return
			if viewport != null and viewport.has_meta(top_key):
				var top_drv = viewport.get_meta(top_key)
				if is_instance_valid(top_drv) and top_drv != self:
					var top_scroll: ScrollContainer = top_drv.scroll
					var allow_nested := top_scroll != null and is_instance_valid(top_scroll) \
						and top_scroll.is_visible_in_tree() \
						and scroll.is_ancestor_of(top_scroll) and str(top_drv.axis) != axis
					if not allow_nested:
						return
			if _on_bar(event.position) or _has_nested_same_axis(event.position):
				return
			if viewport != null:
				viewport.set_meta(claim_key, self)
				if not viewport.has_meta(top_key):
					viewport.set_meta(top_key, self)
			_index = event.index
			_start = event.position
			_start_scroll = float(scroll.scroll_vertical if axis == "vertical"
				else scroll.scroll_horizontal)
			_locked = false
			_gesture_axis = ""
			_unsupported = false
			_claimed = false
			_cancelled = false
			return
		if event.index != _index:
			return
		_release_claim()
		if _claimed and viewport != null:
			viewport.set_input_as_handled()
		_reset()

	func _handle_drag(event: InputEventScreenDrag) -> void:
		if event.index != _index:
			return
		var delta := event.position - _start
		if not _locked:
			if delta.length() < 8.0:
				return
			_locked = true
			_gesture_axis = "horizontal" if absf(delta.x) > absf(delta.y) else "vertical"
			_cancel_pending_press(event.index)
			if _gesture_axis != axis:
				# A vertical panel ignores horizontal travel; an outer horizontal
				# strip may still claim the gesture on its own driver.
				_unsupported = true
				return
			_claimed = true
		if _unsupported:
			return
		get_viewport().set_input_as_handled()
		if axis == "vertical":
			scroll.scroll_vertical = int(round(_start_scroll - delta.y))
		else:
			scroll.scroll_horizontal = int(round(_start_scroll - delta.x))

	func _cancel_pending_press(index: int) -> void:
		if _cancelled:
			return
		_cancelled = true
		var viewport := get_viewport()
		if viewport == null:
			return
		# A far drag releases the child's visual pressed state, then a release
		# outside the child cannot fire it. Both are marked synthetic so no
		# scroll driver mistakes them for the user's gesture.
		viewport.set_meta("_kinema_scroll_synthetic", true)
		var far := _start + Vector2(4096.0, 4096.0)
		var drag := InputEventScreenDrag.new()
		drag.index = index
		drag.position = far
		drag.relative = Vector2(4096.0, 4096.0)
		viewport.push_input(drag)
		var release := InputEventScreenTouch.new()
		release.index = index
		release.position = far
		release.pressed = false
		viewport.push_input(release)
		viewport.remove_meta("_kinema_scroll_synthetic")

	func _on_bar(point: Vector2) -> bool:
		if axis == "vertical":
			var bar := scroll.get_v_scroll_bar()
			return bar != null and bar.visible and bar.get_global_rect().has_point(point)
		var bar := scroll.get_h_scroll_bar()
		return bar != null and bar.visible and bar.get_global_rect().has_point(point)

	func _has_nested_same_axis(point: Vector2) -> bool:
		return _nested_same_axis(scroll, point)

	func _nested_same_axis(node: Node, point: Vector2) -> bool:
		for child in node.get_children():
			if child is ScrollContainer and child != scroll:
				var inner := child as ScrollContainer
				if inner.is_visible_in_tree() \
						and str(inner.get_meta("kinema_scroll_axis", "")) == axis \
						and inner.get_global_rect().has_point(point):
					return true
			if child.get_child_count() > 0 and _nested_same_axis(child, point):
				return true
		return false

	func _reset() -> void:
		_index = -1
		_locked = false
		_gesture_axis = ""
		_unsupported = false
		_claimed = false


## Create a ScrollContainer already owned by the one helper. Callers only
## choose the axis; geometry and content stay theirs.
func make_scroll(axis: String = "vertical", wrap_body := true) -> ScrollContainer:
	var scroll := ScrollContainer.new()
	scroll.set_meta("_kinema_scroll_no_wrap", not wrap_body)
	configure_scroll(scroll, axis, wrap_body)
	return scroll


## Apply the shared scroll contract. The visible track is 8 dp; the whole
## viewport (and a 44 dp outer grab band around every visible bar) is the touch
## target. The vertical body gets 8 dp right/bottom padding so the last row is
## never under the bar, and later direct content additions are adopted into the
## same body.
func configure_scroll(scroll: ScrollContainer, axis: String = "vertical",
		wrap_body := true) -> void:
	if scroll == null:
		return
	var resolved := "horizontal" if axis == "horizontal" else "vertical"
	var body_wrapped := wrap_body and resolved != "horizontal" \
		and not bool(scroll.get_meta("_kinema_scroll_no_wrap", false))
	if resolved == "horizontal":
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	else:
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		if body_wrapped:
			_ensure_scroll_body(scroll)
	scroll.follow_focus = true
	scroll.scroll_deadzone = int(SCROLL_DEADZONE)
	scroll.mouse_filter = Control.MOUSE_FILTER_STOP
	scroll.clip_contents = true
	scroll.set_meta(SCROLL_META, true)
	scroll.set_meta(SCROLL_AXIS_META, resolved)
	style_scroll_container(scroll)
	_install_drive(scroll, resolved)
	if body_wrapped and not bool(scroll.get_meta("_kinema_scroll_hook", false)):
		scroll.set_meta("_kinema_scroll_hook", true)
		scroll.child_entered_tree.connect(_on_scroll_child_entered.bind(scroll))


func is_scroll_configured(scroll: ScrollContainer) -> bool:
	if scroll == null or not is_instance_valid(scroll):
		return false
	if not bool(scroll.get_meta(SCROLL_META, false)):
		return false
	var axis := str(scroll.get_meta(SCROLL_AXIS_META, ""))
	if axis == "vertical":
		var vbar := scroll.get_v_scroll_bar()
		return vbar != null and vbar.custom_minimum_size.x >= SCROLL_TRACK
	if axis == "horizontal":
		var hbar := scroll.get_h_scroll_bar()
		return hbar != null and hbar.custom_minimum_size.y >= SCROLL_TRACK
	return false


func scroll_metrics(scroll: ScrollContainer) -> Dictionary:
	if scroll == null or not is_instance_valid(scroll):
		return {}
	var axis := str(scroll.get_meta(SCROLL_AXIS_META,
		"horizontal" if scroll.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED
		else "vertical"))
	var live_track := SCROLL_TRACK
	if axis == "vertical":
		var vbar := scroll.get_v_scroll_bar()
		if vbar != null:
			live_track = maxf(SCROLL_TRACK, vbar.custom_minimum_size.x)
	else:
		var hbar := scroll.get_h_scroll_bar()
		if hbar != null:
			live_track = maxf(SCROLL_TRACK, hbar.custom_minimum_size.y)
	return {
		"axis": axis,
		"track": live_track,
		"hit": SCROLL_HIT,
		"deadzone": SCROLL_DEADZONE,
	}


## Set a helper scroll's offset on its axis (restoring a position after a
## rebuild). Drag scrolling itself stays in the helper's own drive.
func set_scroll_offset(scroll: ScrollContainer, offset: int) -> void:
	if scroll == null or not is_instance_valid(scroll):
		return
	if scroll.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED \
			and scroll.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED:
		scroll.scroll_horizontal = maxi(0, offset)
	else:
		scroll.scroll_vertical = maxi(0, offset)


## Move a helper scroll by `delta` px, for edge auto-scroll while a row is
## dragged for drag and drop (the list itself is not being drag-scrolled).
func nudge_scroll(scroll: ScrollContainer, delta: int) -> void:
	if scroll == null or not is_instance_valid(scroll):
		return
	if scroll.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED \
			and scroll.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED:
		set_scroll_offset(scroll, scroll.scroll_horizontal + delta)
	else:
		set_scroll_offset(scroll, scroll.scroll_vertical + delta)


func scroll_track_width() -> float:
	return SCROLL_TRACK


func scroll_hit_width() -> float:
	return SCROLL_HIT


func scroll_body(scroll: ScrollContainer) -> Control:
	if scroll == null:
		return null
	return scroll.get_node_or_null(SCROLL_BODY) as Control


func _ensure_scroll_body(scroll: ScrollContainer) -> void:
	var existing_body := scroll.get_node_or_null(SCROLL_BODY)
	if existing_body != null:
		return
	var existing: Array[Control] = []
	for child in scroll.get_children():
		if child is Control:
			existing.append(child)
	var body := MarginContainer.new()
	body.name = SCROLL_BODY
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("margin_right", int(SCROLL_PAD))
	body.add_theme_constant_override("margin_bottom", int(SCROLL_PAD))
	body.set_meta("kinema_scroll_body", true)
	scroll.add_child(body)
	scroll.move_child(body, 0)
	for child in existing:
		child.owner = null
		child.reparent(body, false)


func _install_drive(scroll: ScrollContainer, axis: String) -> void:
	var drive := scroll.get_node_or_null(SCROLL_DRIVE) as ScrollDrive
	if drive == null:
		drive = ScrollDrive.new()
		drive.name = SCROLL_DRIVE
		scroll.add_child(drive)
	drive.scroll = scroll
	drive.axis = axis
	drive.set_process_input(true)


func _on_scroll_child_entered(node: Node, scroll: ScrollContainer) -> void:
	if not is_instance_valid(scroll) or not is_instance_valid(node):
		return
	if node.name == SCROLL_BODY or not (node is Control):
		return
	# ScrollContainer creates its bars, focus frame and edge textures lazily as
	# internal children. `get_children()` omits them; only authored content is
	# adopted into the padded body.
	if not scroll.get_children().has(node):
		return
	var body := scroll.get_node_or_null(SCROLL_BODY) as Control
	if body == null or node.get_parent() != scroll:
		return
	_adopt_scroll_child.call_deferred(node, body)


func _adopt_scroll_child(node: Node, body: Control) -> void:
	if not is_instance_valid(node) or not is_instance_valid(body):
		return
	var scroll := body.get_parent()
	if scroll == null or not scroll.get_children().has(node):
		return
	if node.get_parent() == scroll and node != body:
		node.reparent(body, false)


func style_scroll_container(scroll: ScrollContainer) -> void:
	if scroll == null:
		return
	var v := scroll.get_v_scroll_bar()
	if v != null:
		v.custom_minimum_size = Vector2(SCROLL_TRACK, 0)
		_style_scroll_bar(v)
	var h := scroll.get_h_scroll_bar()
	if h != null:
		h.custom_minimum_size = Vector2(0, SCROLL_TRACK)
		_style_scroll_bar(h)

func _style_scroll_bar(bar: ScrollBar) -> void:
	bar.add_theme_stylebox_override("scroll", flat_style(Color(0, 0, 0, 0), 0, Color(0, 0, 0, 0), 0))
	bar.add_theme_stylebox_override("grabber", flat_style(BORDER, 0, Color(0, 0, 0, 0), 0))
	bar.add_theme_stylebox_override("grabber_highlight", flat_style(TEXT_DIM, 0, Color(0, 0, 0, 0), 0))
	bar.add_theme_stylebox_override("grabber_pressed", flat_style(TEXT_MUTED, 0, Color(0, 0, 0, 0), 0))

## A 1 px separator line. `vertical` swaps the axis.
func hairline(vertical: bool = false) -> ColorRect:
	var c := ColorRect.new()
	c.color = BORDER_SOFT
	c.custom_minimum_size = Vector2(1, 0) if vertical else Vector2(0, 1)
	if vertical:
		c.size_flags_vertical = Control.SIZE_FILL
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c

func hsep(color: Color = BORDER_SOFT) -> ColorRect:
	var c := ColorRect.new()
	c.color = color
	c.custom_minimum_size = Vector2(1, 0)
	c.size_flags_vertical = Control.SIZE_FILL
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c

func vsep(color: Color = BORDER_SOFT) -> ColorRect:
	var c := ColorRect.new()
	c.color = color
	c.custom_minimum_size = Vector2(0, 1)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c

func gap(width: float, height: float = 0) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(width, height)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c

func set_margins(container: Control, left: int, top: int, right: int, bottom: int) -> void:
	container.add_theme_constant_override("margin_left", left)
	container.add_theme_constant_override("margin_top", top)
	container.add_theme_constant_override("margin_right", right)
	container.add_theme_constant_override("margin_bottom", bottom)

func tooltip_icon(button: Control, text_value: String) -> void:
	button.tooltip_text = text_value

## Desktop menu-bar chrome is a pointer surface, so it is the only place the
## 44 dp touch floor may be waived. Marking the exemption explicitly keeps the
## layout matrix honest: every other visible control still has to clear HIT.
func exempt_from_hit_floor(control: Control) -> void:
	if control != null:
		control.set_meta("qa_hit_exempt", true)
