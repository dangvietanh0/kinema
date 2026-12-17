class_name BSTheme
extends RefCounted
## Builds the Basalt [Theme] from the current [BSTokens].
##
## Normal use needs no code: add a BSThemeApplier node, or bake a Theme from a
## BSPreset and assign it in the Inspector. From code:
##
##     BSTheme.install(self, BSPreset.builtin("oled_black"))
##
## Deep customisation goes through theme type variations (set
## [code]theme_type_variation[/code] on any control), and the BSButton and
## BSPanel nodes pick them for you from a dropdown.

const KINDS := ["Default", "Primary", "Soft", "Outline", "Ghost", "Danger", "Success", "Warning", "Tool", "Chip", "Link"]
const SIZES := ["S", "M", "L"]
const PANELS := ["Base", "Default", "Raised", "Well", "Card", "Outline", "Toolbar", "Floating", "Transparent", "Info", "Success", "Warning", "Danger"]

# Medium-size shortcuts for the most common button kinds.
const BUTTON_PRIMARY := &"BtnPrimaryM"
const BUTTON_GHOST := &"BtnGhostM"
const BUTTON_DANGER := &"BtnDangerM"
const BUTTON_TOOL := &"BtnToolM"
const BUTTON_SECTION := &"ButtonSection"
const PANEL_BASE := &"PnlBase"
const PANEL_RAISED := &"PnlRaised"
const PANEL_WELL := &"PnlWell"
const PANEL_HEADER := &"PnlToolbar"
const LABEL_DIM := &"LabelDim"
const LABEL_FAINT := &"LabelFaint"
const LABEL_HEADER := &"LabelHeader"
const LABEL_TITLE := &"LabelTitle"
const LABEL_NUM := &"LabelNum"
const LABEL_ACCENT := &"LabelAccent"
const LABEL_SUCCESS := &"LabelSuccess"
const LABEL_WARNING := &"LabelWarning"
const LABEL_DANGER := &"LabelDanger"
const LINE_EDIT_NUM := &"LineEditNum"
const LINE_EDIT_ERROR := &"LineEditError"
const TEXT_EDIT_ERROR := &"TextEditError"
const PROGRESS_SUCCESS := &"ProgressSuccess"
const PROGRESS_WARNING := &"ProgressWarning"
const PROGRESS_DANGER := &"ProgressDanger"


## Name of the button variation for a BSButton.Kind and BSButton.ButtonSize index.
static func button_variation(kind: int, size_index: int) -> StringName:
    return StringName("Btn%s%s" % [KINDS[clampi(kind, 0, KINDS.size() - 1)], SIZES[clampi(size_index, 0, SIZES.size() - 1)]])


## Name of the panel variation for a BSPanel.Kind index.
static func panel_variation(kind: int) -> StringName:
    return StringName("Pnl%s" % PANELS[clampi(kind, 0, PANELS.size() - 1)])


## Applies [param preset] (any BSPreset) if given, builds the theme and sets it
## on [param root]. Every descendant inherits it.
static func install(root: Control, preset: Resource = null) -> Theme:
    if preset != null:
        preset.call("apply")
    elif not BSTokens.configured:
        BSTokens.density = BSTokens.resolve_density(BSTokens.Density.AUTO)
    var t := build()
    root.theme = t
    RenderingServer.set_default_clear_color(BSTokens.VOID)
    return t


static func build() -> Theme:
    var t := Theme.new()
    t.default_font = BSTokens.font_ui()
    t.default_font_size = BSTokens.font_size()
    _labels(t)
    _buttons(t)
    _toggles(t)
    _inputs(t)
    _sliders(t)
    _scrollbars(t)
    _panels(t)
    _tabs(t)
    _menus(t)
    _lists(t)
    _windows(t)
    _misc(t)
    return t


# ── Helpers ─────────────────────────────────────────────────────────────────
## Flat, square, un-antialiased box with explicit content margins so row
## heights are predictable.
static func box(bg: Color, border: Color = Color(0, 0, 0, 0), bw: int = 0, mx: int = 0, my: int = 0) -> StyleBoxFlat:
    var b := StyleBoxFlat.new()
    b.bg_color = bg
    b.border_color = border
    b.set_border_width_all(bw)
    b.set_corner_radius_all(0)
    b.anti_aliasing = false
    b.content_margin_left = mx
    b.content_margin_right = mx
    b.content_margin_top = my
    b.content_margin_bottom = my
    return b


static func _fill(c: Color, mx: int, my: int) -> StyleBoxFlat:
    return box(c, c, 1, mx, my)


static func _clear() -> Color:
    return Color(0, 0, 0, 0)


static func _focus_box() -> StyleBoxFlat:
    var b := box(_clear(), BSTokens.accent_hi(), 1)
    b.draw_center = false
    return b


static func _line(vertical: bool, c: Color) -> StyleBoxLine:
    var l := StyleBoxLine.new()
    l.color = c
    l.thickness = 1
    l.vertical = vertical
    return l


## Vertical padding that makes one line of text fill a row of height [param h].
static func _my(h: float = -1.0, fs: int = -1) -> int:
    var size_px := fs if fs > 0 else BSTokens.font_size()
    var row := h if h > 0.0 else float(BSTokens.row_h())
    var fh := BSTokens.font_ui().get_height(size_px)
    return clampi(int((row - fh) * 0.5), 2, int(row / 3.0))


## Applies five states (normal, hover, pressed, hover_pressed, disabled) to a
## button-like type. sb = 5 style boxes, fc = 5 colours.
static func _btn(t: Theme, type: String, sb: Array, fc: Array) -> void:
    var states := ["normal", "hover", "pressed", "hover_pressed", "disabled"]
    var fcols := ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_disabled_color"]
    var icols := ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_disabled_color"]
    for i in 5:
        t.set_stylebox(states[i], type, sb[i])
        t.set_color(fcols[i], type, fc[i])
        t.set_color(icols[i], type, fc[i])
    t.set_stylebox("focus", type, _focus_box())
    t.set_color("font_focus_color", type, fc[0])
    t.set_color("icon_focus_color", type, fc[0])
    t.set_color("font_outline_color", type, _clear())
    t.set_constant("outline_size", type, 0)
    t.set_constant("h_separation", type, BSTokens.s(8))


# ── Labels ──────────────────────────────────────────────────────────────────
static func _labels(t: Theme) -> void:
    t.set_color("font_color", "Label", BSTokens.TEXT)
    t.set_color("font_shadow_color", "Label", _clear())
    t.set_color("font_outline_color", "Label", _clear())
    t.set_constant("line_spacing", "Label", BSTokens.s(3))
    t.set_constant("outline_size", "Label", 0)

    t.set_color("default_color", "RichTextLabel", BSTokens.TEXT)
    t.set_color("selection_color", "RichTextLabel", Color(BSTokens.accent, 0.4))
    t.set_constant("line_separation", "RichTextLabel", BSTokens.s(3))

    _label_variation(t, LABEL_DIM, BSTokens.TEXT_DIM)
    _label_variation(t, LABEL_ACCENT, BSTokens.accent_hi())
    _label_variation(t, LABEL_SUCCESS, BSTokens.SUCCESS)
    _label_variation(t, LABEL_WARNING, BSTokens.WARNING)
    _label_variation(t, LABEL_DANGER, BSTokens.DANGER)

    _label_variation(t, LABEL_FAINT, BSTokens.TEXT_FAINT)
    t.set_font_size("font_size", LABEL_FAINT, BSTokens.caption_size())

    _label_variation(t, LABEL_HEADER, BSTokens.TEXT)
    t.set_font("font", LABEL_HEADER, BSTokens.font_bold())
    t.set_font_size("font_size", LABEL_HEADER, BSTokens.font_size() + 2)

    _label_variation(t, LABEL_TITLE, BSTokens.TEXT_HI)
    t.set_font("font", LABEL_TITLE, BSTokens.font_bold())
    t.set_font_size("font_size", LABEL_TITLE, BSTokens.font_size() + 7)

    _label_variation(t, LABEL_NUM, BSTokens.TEXT)
    t.set_font("font", LABEL_NUM, BSTokens.font_num())


static func _label_variation(t: Theme, vn: StringName, c: Color) -> void:
    t.set_type_variation(vn, "Label")
    t.set_color("font_color", vn, c)


# ── Buttons ─────────────────────────────────────────────────────────────────
static func _buttons(t: Theme) -> void:
    var mx := BSTokens.pad() + 2
    var my := _my()
    var acc := BSTokens.accent
    var hi := BSTokens.TEXT_HI

    # The plain Button type uses the Default kind at medium size.
    _apply_kind(t, "Button", "Default", 1)

    # OptionButton: "pressed" means the popup is open, so it keeps the dark
    # body and only borrows the accent outline.
    var open_box := box(BSTokens.CONTROL_HI, acc, 1, mx, my)
    _btn(t, "OptionButton", [
        box(BSTokens.CONTROL, BSTokens.LINE_STRONG, 1, mx, my),
        box(BSTokens.CONTROL_HI, BSTokens.LINE_HOVER, 1, mx, my),
        open_box,
        open_box,
        box(BSTokens.CONTROL_LO, BSTokens.LINE, 1, mx, my),
    ], [BSTokens.TEXT, hi, hi, hi, BSTokens.TEXT_OFF])
    t.set_icon("arrow", "OptionButton", BSIcons.chevron(BSTokens.icon_px(), 0, BSTokens.TEXT_DIM))
    t.set_constant("arrow_margin", "OptionButton", BSTokens.s(8))
    t.set_constant("modulate_arrow", "OptionButton", 0)

    # Menu buttons sit in bars, so they are borderless until touched.
    var bar_hi := box(BSTokens.CONTROL_HI, _clear(), 1, mx, my)
    for type in ["MenuButton", "MenuBar"]:
        _btn(t, type, [
            box(_clear(), _clear(), 1, mx, my),
            bar_hi,
            bar_hi,
            bar_hi,
            box(_clear(), _clear(), 1, mx, my),
        ], [BSTokens.TEXT_DIM, BSTokens.TEXT, BSTokens.TEXT, BSTokens.TEXT, BSTokens.TEXT_OFF])

    t.set_color("font_color", "LinkButton", acc)
    t.set_color("font_hover_color", "LinkButton", hi)
    t.set_color("font_pressed_color", "LinkButton", BSTokens.accent_lo())

    # Every kind at every size: BtnPrimaryM, BtnGhostS, BtnDangerL ...
    for k in KINDS.size():
        for z in SIZES.size():
            var vn := String(button_variation(k, z))
            t.set_type_variation(vn, "Button")
            _apply_kind(t, vn, KINDS[k], z)

    # Section header (used by BSSection). Toggling does not recolour it; the
    # chevron already says whether it is open.
    var head := box(BSTokens.CONTROL_LO, BSTokens.LINE, 0, BSTokens.pad(), my)
    head.border_width_bottom = 1
    var head_hi := box(BSTokens.CONTROL, BSTokens.LINE, 0, BSTokens.pad(), my)
    head_hi.border_width_bottom = 1
    t.set_type_variation(BUTTON_SECTION, "Button")
    _btn(t, "ButtonSection", [head, head_hi, head, head_hi, head], [BSTokens.TEXT, hi, BSTokens.TEXT, hi, BSTokens.TEXT_OFF])
    t.set_font("font", BUTTON_SECTION, BSTokens.font_bold())
    t.set_color("icon_normal_color", BUTTON_SECTION, BSTokens.TEXT_DIM)
    t.set_color("icon_pressed_color", BUTTON_SECTION, BSTokens.TEXT_DIM)
    t.set_color("icon_hover_color", BUTTON_SECTION, BSTokens.TEXT)
    t.set_color("icon_hover_pressed_color", BUTTON_SECTION, BSTokens.TEXT)


## size_index: 0 small, 1 medium, 2 large.
static func _apply_kind(t: Theme, type: String, kind: String, size_index: int) -> void:
    var font_deltas: Array[int] = [-1, 0, 2]
    var height_scale: Array[float] = [0.78, 1.0, 1.22]
    var pad_scale: Array[float] = [0.8, 1.0, 1.3]
    var fs: int = BSTokens.font_size() + font_deltas[size_index]
    var h: float = BSTokens.row_h() * height_scale[size_index]
    var mx: int = int(BSTokens.pad() * pad_scale[size_index]) + 2
    if kind == "Chip":
        h *= 0.82
        fs -= 1
    var my := _my(h, fs)
    var spec: Array
    match kind:
        "Tool":
            var tx := maxi(2, int((h - BSTokens.icon_px()) * 0.5))
            spec = _spec("Default", tx, tx)
        "Link":
            spec = _spec("Link", 2, my)
        _:
            spec = _spec(kind, mx, my)
    _btn(t, type, spec[0], spec[1])
    var fonts_bold: bool = spec[2]
    if kind == "Tool":
        t.set_color("font_color", type, BSTokens.TEXT_DIM)
        t.set_color("icon_normal_color", type, BSTokens.TEXT_DIM)
    t.set_font_size("font_size", type, fs)
    if fonts_bold:
        t.set_font("font", type, BSTokens.font_bold())


## Returns [five style boxes, five colours, bold]. Order: normal, hover,
## pressed, hover_pressed, disabled.
static func _spec(kind: String, mx: int, my: int) -> Array:
    var acc := BSTokens.accent
    var hi := BSTokens.TEXT_HI
    var off := BSTokens.TEXT_OFF
    var clear := _clear()
    var dis := box(BSTokens.CONTROL_LO, BSTokens.LINE, 1, mx, my)
    match kind:
        "Primary":
            var on := BSTokens.on_accent()
            return [[_fill(acc, mx, my), _fill(BSTokens.accent_hi(), mx, my), _fill(BSTokens.accent_lo(), mx, my), _fill(BSTokens.accent_lo(), mx, my), dis], [on, on, on, on, off], true]
        "Soft":
            var soft := BSTokens.CONTROL.lerp(acc, 0.26)
            var soft_hi := BSTokens.CONTROL.lerp(acc, 0.4)
            var edge := soft.lerp(acc, 0.45)
            return [[box(soft, edge, 1, mx, my), box(soft_hi, acc, 1, mx, my), _fill(acc, mx, my), _fill(BSTokens.accent_hi(), mx, my), dis], [hi, hi, BSTokens.on_accent(), BSTokens.on_accent(), off], false]
        "Outline":
            var txt := acc.lerp(hi, 0.25)
            return [[box(clear, acc, 1, mx, my), box(Color(acc, 0.14), BSTokens.accent_hi(), 1, mx, my), _fill(acc, mx, my), _fill(BSTokens.accent_hi(), mx, my), box(clear, BSTokens.LINE, 1, mx, my)], [txt, hi, BSTokens.on_accent(), BSTokens.on_accent(), off], false]
        "Ghost":
            var on_box := box(BSTokens.accent_dim(), acc, 1, mx, my)
            return [[box(clear, clear, 1, mx, my), box(BSTokens.CONTROL, clear, 1, mx, my), on_box, on_box, box(clear, clear, 1, mx, my)], [BSTokens.TEXT_DIM, BSTokens.TEXT, hi, hi, off], false]
        "Danger":
            var d := BSTokens.DANGER
            return [[box(BSTokens.CONTROL, Color(d, 0.6), 1, mx, my), box(BSTokens.CONTROL.lerp(d, 0.2), d, 1, mx, my), _fill(d, mx, my), _fill(d, mx, my), dis], [d.lerp(BSTokens.TEXT, 0.25), hi, BSTokens.on(d), BSTokens.on(d), off], false]
        "Success", "Warning":
            var c := BSTokens.SUCCESS if kind == "Success" else BSTokens.WARNING
            var on_c := BSTokens.on(c)
            return [[_fill(c, mx, my), _fill(c.lightened(0.14), mx, my), _fill(c.darkened(0.2), mx, my), _fill(c.darkened(0.2), mx, my), dis], [on_c, on_c, on_c, on_c, off], true]
        "Chip":
            var chip_on := box(BSTokens.accent_dim(), acc, 1, mx, my)
            return [[box(clear, BSTokens.LINE_STRONG, 1, mx, my), box(BSTokens.CONTROL, BSTokens.LINE_HOVER, 1, mx, my), chip_on, chip_on, box(clear, BSTokens.LINE, 1, mx, my)], [BSTokens.TEXT_DIM, BSTokens.TEXT, hi, hi, off], false]
        "Link":
            var plain := box(clear, clear, 0, mx, my)
            return [[plain, plain, plain, plain, plain], [acc.lerp(hi, 0.2), hi, BSTokens.accent_lo(), BSTokens.accent_lo(), off], false]
    # Default: raised square. Pressed (momentary or toggled) turns accent.
    var on_a := BSTokens.on_accent()
    return [[box(BSTokens.CONTROL, BSTokens.LINE_STRONG, 1, mx, my), box(BSTokens.CONTROL_HI, BSTokens.LINE_HOVER, 1, mx, my), _fill(acc, mx, my), _fill(BSTokens.accent_hi(), mx, my), dis], [BSTokens.TEXT, hi, on_a, on_a, off], false]


# ── Check box, switch ───────────────────────────────────────────────────────
static func _toggles(t: Theme) -> void:
    var my := _my()
    var n := box(_clear(), _clear(), 0, 2, my)
    var h := box(BSTokens.HOVER_TINT, _clear(), 0, 2, my)
    var cols := [BSTokens.TEXT, BSTokens.TEXT_HI, BSTokens.TEXT, BSTokens.TEXT_HI, BSTokens.TEXT_OFF]
    for type in ["CheckBox", "CheckButton"]:
        _btn(t, type, [n, h, n, h, n], cols)
        t.set_constant("h_separation", type, BSTokens.s(10))
        t.set_constant("check_v_offset", type, 0)

    var cb := BSTokens.check_px()
    t.set_icon("checked", "CheckBox", BSIcons.checkbox(cb, true))
    t.set_icon("unchecked", "CheckBox", BSIcons.checkbox(cb, false))
    t.set_icon("checked_disabled", "CheckBox", BSIcons.checkbox(cb, true, true))
    t.set_icon("unchecked_disabled", "CheckBox", BSIcons.checkbox(cb, false, true))
    t.set_icon("radio_checked", "CheckBox", BSIcons.radio(cb, true))
    t.set_icon("radio_unchecked", "CheckBox", BSIcons.radio(cb, false))
    t.set_icon("radio_checked_disabled", "CheckBox", BSIcons.radio(cb, true, true))
    t.set_icon("radio_unchecked_disabled", "CheckBox", BSIcons.radio(cb, false, true))

    for suffix in ["", "_mirrored"]:
        t.set_icon("checked" + suffix, "CheckButton", BSIcons.switch_icon(cb, true))
        t.set_icon("unchecked" + suffix, "CheckButton", BSIcons.switch_icon(cb, false))
        t.set_icon("checked_disabled" + suffix, "CheckButton", BSIcons.switch_icon(cb, true, true))
        t.set_icon("unchecked_disabled" + suffix, "CheckButton", BSIcons.switch_icon(cb, false, true))


# ── Text inputs ─────────────────────────────────────────────────────────────
static func _inputs(t: Theme) -> void:
    var mx := BSTokens.pad() + 2
    var my := _my()
    var sel := Color(BSTokens.accent, 0.45)

    t.set_stylebox("normal", "LineEdit", box(BSTokens.FIELD, BSTokens.LINE_STRONG, 1, mx, my))
    t.set_stylebox("focus", "LineEdit", box(BSTokens.FIELD, BSTokens.accent, 1, mx, my))
    t.set_stylebox("read_only", "LineEdit", box(BSTokens.CONTROL_LO, BSTokens.LINE, 1, mx, my))
    t.set_color("font_color", "LineEdit", BSTokens.TEXT)
    t.set_color("font_selected_color", "LineEdit", BSTokens.TEXT_HI)
    t.set_color("font_uneditable_color", "LineEdit", BSTokens.TEXT_DIM)
    t.set_color("font_placeholder_color", "LineEdit", BSTokens.TEXT_FAINT)
    t.set_color("caret_color", "LineEdit", BSTokens.accent_hi())
    t.set_color("selection_color", "LineEdit", sel)
    t.set_color("clear_button_color", "LineEdit", BSTokens.TEXT_DIM)
    t.set_color("clear_button_color_pressed", "LineEdit", BSTokens.TEXT)
    t.set_constant("caret_width", "LineEdit", maxi(1, BSTokens.s(2)))
    t.set_constant("minimum_character_width", "LineEdit", 2)
    t.set_constant("outline_size", "LineEdit", 0)
    t.set_icon("clear", "LineEdit", BSIcons.close(BSTokens.icon_px(), BSTokens.TEXT_DIM))

    t.set_type_variation(LINE_EDIT_NUM, "LineEdit")
    t.set_font("font", LINE_EDIT_NUM, BSTokens.font_num())

    # Error state: same field, red outline (BSFormField applies it for you).
    var bad := BSTokens.DANGER
    t.set_type_variation(LINE_EDIT_ERROR, "LineEdit")
    t.set_stylebox("normal", LINE_EDIT_ERROR, box(BSTokens.FIELD, bad, 1, mx, my))
    t.set_stylebox("focus", LINE_EDIT_ERROR, box(BSTokens.FIELD, bad.lightened(0.12), 1, mx, my))
    t.set_color("caret_color", LINE_EDIT_ERROR, bad.lightened(0.2))

    var tm := BSTokens.pad() + 2
    t.set_type_variation(TEXT_EDIT_ERROR, "TextEdit")
    t.set_stylebox("normal", TEXT_EDIT_ERROR, box(BSTokens.FIELD, bad, 1, tm, tm))
    t.set_stylebox("focus", TEXT_EDIT_ERROR, box(BSTokens.FIELD, bad.lightened(0.12), 1, tm, tm))
    for type in ["TextEdit", "CodeEdit"]:
        t.set_stylebox("normal", type, box(BSTokens.FIELD, BSTokens.LINE_STRONG, 1, tm, tm))
        t.set_stylebox("focus", type, box(BSTokens.FIELD, BSTokens.accent, 1, tm, tm))
        t.set_stylebox("read_only", type, box(BSTokens.CONTROL_LO, BSTokens.LINE, 1, tm, tm))
        t.set_color("font_color", type, BSTokens.TEXT)
        t.set_color("font_selected_color", type, BSTokens.TEXT_HI)
        t.set_color("font_readonly_color", type, BSTokens.TEXT_DIM)
        t.set_color("font_placeholder_color", type, BSTokens.TEXT_FAINT)
        t.set_color("caret_color", type, BSTokens.accent_hi())
        t.set_color("selection_color", type, sel)
        t.set_color("current_line_color", type, BSTokens.HOVER_TINT)
        t.set_constant("caret_width", type, maxi(1, BSTokens.s(2)))
        t.set_constant("line_spacing", type, BSTokens.s(4))

    t.set_icon("updown", "SpinBox", BSIcons.updown(BSTokens.icon_px(), BSTokens.TEXT_DIM))


# ── Sliders and progress ────────────────────────────────────────────────────
static func _sliders(t: Theme) -> void:
    var gw := BSTokens.pick(10, 12, 14)
    var gh := BSTokens.pick(20, 24, 30)

    var track := box(BSTokens.FIELD, BSTokens.LINE_STRONG, 1)
    track.content_margin_top = 3
    track.content_margin_bottom = 3
    t.set_stylebox("slider", "HSlider", track)
    t.set_stylebox("grabber_area", "HSlider", _slider_fill(BSTokens.accent, false))
    t.set_stylebox("grabber_area_highlight", "HSlider", _slider_fill(BSTokens.accent_hi(), false))
    t.set_icon("grabber", "HSlider", BSIcons.grabber(gw, gh, BSTokens.TEXT))
    t.set_icon("grabber_highlight", "HSlider", BSIcons.grabber(gw, gh, BSTokens.accent_hi()))
    t.set_icon("grabber_disabled", "HSlider", BSIcons.grabber(gw, gh, BSTokens.TEXT_OFF))
    t.set_icon("tick", "HSlider", BSIcons.tick(1, 6, BSTokens.LINE_STRONG))
    t.set_constant("center_grabber", "HSlider", 0)
    t.set_constant("grabber_offset", "HSlider", 0)

    var vtrack := box(BSTokens.FIELD, BSTokens.LINE_STRONG, 1)
    vtrack.content_margin_left = 3
    vtrack.content_margin_right = 3
    t.set_stylebox("slider", "VSlider", vtrack)
    t.set_stylebox("grabber_area", "VSlider", _slider_fill(BSTokens.accent, true))
    t.set_stylebox("grabber_area_highlight", "VSlider", _slider_fill(BSTokens.accent_hi(), true))
    t.set_icon("grabber", "VSlider", BSIcons.grabber(gh, gw, BSTokens.TEXT))
    t.set_icon("grabber_highlight", "VSlider", BSIcons.grabber(gh, gw, BSTokens.accent_hi()))
    t.set_icon("grabber_disabled", "VSlider", BSIcons.grabber(gh, gw, BSTokens.TEXT_OFF))
    t.set_icon("tick", "VSlider", BSIcons.tick(6, 1, BSTokens.LINE_STRONG))

    # ProgressBar: inset well, flat fill. Set custom_minimum_size.y for height.
    t.set_stylebox("background", "ProgressBar", box(BSTokens.FIELD, BSTokens.LINE_STRONG, 1, 1, 1))
    t.set_stylebox("fill", "ProgressBar", box(BSTokens.accent))
    t.set_color("font_color", "ProgressBar", BSTokens.TEXT)
    t.set_color("font_outline_color", "ProgressBar", _clear())
    t.set_constant("outline_size", "ProgressBar", 0)
    for pair in [[PROGRESS_SUCCESS, BSTokens.SUCCESS], [PROGRESS_WARNING, BSTokens.WARNING], [PROGRESS_DANGER, BSTokens.DANGER]]:
        t.set_type_variation(pair[0], "ProgressBar")
        t.set_stylebox("fill", pair[0], box(pair[1]))


static func _slider_fill(c: Color, vertical: bool) -> StyleBoxFlat:
    var b := box(c)
    if vertical:
        b.content_margin_left = 3
        b.content_margin_right = 3
    else:
        b.content_margin_top = 3
        b.content_margin_bottom = 3
    return b


# ── Scroll bars and separators ──────────────────────────────────────────────
static func _scrollbars(t: Theme) -> void:
    var w := BSTokens.bar_w()
    var half := int(w * 0.5)
    for type in ["HScrollBar", "VScrollBar"]:
        var vertical: bool = type == "VScrollBar"
        var track := box(Color(BSTokens.FIELD, 0.6))
        if vertical:
            track.content_margin_left = half
            track.content_margin_right = w - half
        else:
            track.content_margin_top = half
            track.content_margin_bottom = w - half
        t.set_stylebox("scroll", type, track)
        t.set_stylebox("scroll_focus", type, track)
        t.set_stylebox("grabber", type, box(BSTokens.TEXT_FAINT))
        t.set_stylebox("grabber_highlight", type, box(BSTokens.TEXT_DIM))
        t.set_stylebox("grabber_pressed", type, box(BSTokens.accent))

    t.set_stylebox("separator", "HSeparator", _line(false, BSTokens.LINE_STRONG))
    t.set_stylebox("separator", "VSeparator", _line(true, BSTokens.LINE_STRONG))
    t.set_constant("separation", "HSeparator", BSTokens.s(9))
    t.set_constant("separation", "VSeparator", BSTokens.s(9))


# ── Panels ──────────────────────────────────────────────────────────────────
static func _panels(t: Theme) -> void:
    var m := BSTokens.pad() + 2
    t.set_stylebox("panel", "PanelContainer", _panel_box("Default", m))
    t.set_stylebox("panel", "Panel", box(BSTokens.PANEL, BSTokens.LINE, 1))
    for i in PANELS.size():
        var vn := String(panel_variation(i))
        t.set_type_variation(vn, "PanelContainer")
        t.set_stylebox("panel", vn, _panel_box(PANELS[i], m))

    t.set_stylebox("panel", "TooltipPanel", box(BSTokens.CONTROL, BSTokens.LINE_STRONG, 1, BSTokens.s(8), BSTokens.s(5)))
    t.set_color("font_color", "TooltipLabel", BSTokens.TEXT)
    t.set_color("font_shadow_color", "TooltipLabel", _clear())


static func _panel_box(kind: String, m: int) -> StyleBoxFlat:
    match kind:
        "Base":
            return box(BSTokens.BASE)
        "Raised":
            return box(BSTokens.CONTROL_LO, BSTokens.LINE, 1, m, m)
        "Well":
            return box(BSTokens.FIELD, BSTokens.LINE, 1, m, m)
        "Card":
            return box(BSTokens.PANEL, BSTokens.LINE_STRONG, 1, m, m)
        "Outline":
            return box(_clear(), BSTokens.LINE_STRONG, 1, m, m)
        "Toolbar":
            var b := box(BSTokens.CONTROL_LO, BSTokens.LINE, 0, BSTokens.pad() + 4, BSTokens.gap())
            b.border_width_bottom = 1
            return b
        "Floating":
            return box(BSTokens.CONTROL_LO, BSTokens.LINE_HOVER, 1, m, m)
        "Transparent":
            return box(_clear(), _clear(), 0, m, m)
        "Info", "Success", "Warning", "Danger":
            var c := BSTokens.INFO
            if kind == "Success":
                c = BSTokens.SUCCESS
            elif kind == "Warning":
                c = BSTokens.WARNING
            elif kind == "Danger":
                c = BSTokens.DANGER
            return box(BSTokens.PANEL.lerp(c, 0.13), Color(c, 0.55), 1, m, m)
    return box(BSTokens.PANEL, BSTokens.LINE, 1, m, m)


# ── Tabs ────────────────────────────────────────────────────────────────────
static func _tabs(t: Theme) -> void:
    var mx := BSTokens.pick(14, 18, 22)
    var my := _my()

    # The active tab takes the panel colour and a 2 px accent cap, and reaches
    # one pixel down so it hides the panel's top hairline underneath it.
    var sel := box(BSTokens.PANEL, BSTokens.accent, 0, mx, my)
    sel.border_width_top = 2
    sel.expand_margin_bottom = 1
    var idle := box(BSTokens.BASE, _clear(), 0, mx, my)
    var hov := box(BSTokens.CONTROL_LO, _clear(), 0, mx, my)

    for type in ["TabContainer", "TabBar"]:
        t.set_stylebox("tab_selected", type, sel)
        t.set_stylebox("tab_unselected", type, idle)
        t.set_stylebox("tab_hovered", type, hov)
        t.set_stylebox("tab_disabled", type, idle)
        t.set_stylebox("tab_focus", type, _focus_box())
        t.set_color("font_selected_color", type, BSTokens.TEXT_HI)
        t.set_color("font_unselected_color", type, BSTokens.TEXT_DIM)
        t.set_color("font_hovered_color", type, BSTokens.TEXT)
        t.set_color("font_disabled_color", type, BSTokens.TEXT_OFF)
        t.set_color("font_outline_color", type, _clear())
        t.set_constant("outline_size", type, 0)
        t.set_constant("icon_separation", type, BSTokens.s(6))

    t.set_constant("side_margin", "TabContainer", 0)
    t.set_constant("h_separation", "TabBar", 0)
    t.set_stylebox("panel", "TabContainer", box(BSTokens.PANEL, BSTokens.LINE, 1, 0, 0))
    t.set_stylebox("tabbar_background", "TabContainer", box(BSTokens.BASE))
    t.set_icon("close", "TabBar", BSIcons.close(BSTokens.icon_px(), BSTokens.TEXT_DIM))
    t.set_stylebox("button_pressed", "TabBar", box(BSTokens.CONTROL_HI))
    t.set_stylebox("button_highlight", "TabBar", box(BSTokens.CONTROL))


# ── Menus ───────────────────────────────────────────────────────────────────
static func _menus(t: Theme) -> void:
    var fs := BSTokens.font_size()
    var fh := BSTokens.font_ui().get_height(fs)
    var vsep := maxi(4, int(BSTokens.row_h() - fh))
    var cb := BSTokens.check_px()

    t.set_stylebox("panel", "PopupMenu", box(BSTokens.CONTROL_LO, BSTokens.LINE_STRONG, 1, 2, 2))
    t.set_stylebox("hover", "PopupMenu", box(BSTokens.accent))
    t.set_stylebox("separator", "PopupMenu", _line(false, BSTokens.LINE))
    t.set_stylebox("labeled_separator_left", "PopupMenu", _line(false, BSTokens.LINE))
    t.set_stylebox("labeled_separator_right", "PopupMenu", _line(false, BSTokens.LINE))
    t.set_color("font_color", "PopupMenu", BSTokens.TEXT)
    t.set_color("font_hover_color", "PopupMenu", BSTokens.on_accent())
    t.set_color("font_disabled_color", "PopupMenu", BSTokens.TEXT_OFF)
    t.set_color("font_separator_color", "PopupMenu", BSTokens.TEXT_FAINT)
    t.set_color("font_accelerator_color", "PopupMenu", BSTokens.TEXT_FAINT)
    t.set_color("font_outline_color", "PopupMenu", _clear())
    t.set_constant("h_separation", "PopupMenu", BSTokens.s(10))
    t.set_constant("v_separation", "PopupMenu", vsep)
    t.set_constant("item_start_padding", "PopupMenu", BSTokens.s(8))
    t.set_constant("item_end_padding", "PopupMenu", BSTokens.s(8))
    t.set_constant("outline_size", "PopupMenu", 0)
    t.set_icon("checked", "PopupMenu", BSIcons.checkbox(cb, true))
    t.set_icon("unchecked", "PopupMenu", BSIcons.checkbox(cb, false))
    t.set_icon("checked_disabled", "PopupMenu", BSIcons.checkbox(cb, true, true))
    t.set_icon("unchecked_disabled", "PopupMenu", BSIcons.checkbox(cb, false, true))
    t.set_icon("radio_checked", "PopupMenu", BSIcons.radio(cb, true))
    t.set_icon("radio_unchecked", "PopupMenu", BSIcons.radio(cb, false))
    t.set_icon("radio_checked_disabled", "PopupMenu", BSIcons.radio(cb, true, true))
    t.set_icon("radio_unchecked_disabled", "PopupMenu", BSIcons.radio(cb, false, true))
    t.set_icon("submenu", "PopupMenu", BSIcons.chevron(BSTokens.icon_px(), 1, BSTokens.TEXT_DIM))
    t.set_icon("submenu_mirrored", "PopupMenu", BSIcons.chevron(BSTokens.icon_px(), 3, BSTokens.TEXT_DIM))

    t.set_stylebox("panel", "PopupPanel", box(BSTokens.CONTROL_LO, BSTokens.LINE_STRONG, 1, 2, 2))


# ── Lists and trees ─────────────────────────────────────────────────────────
static func _lists(t: Theme) -> void:
    var sel := box(BSTokens.accent_dim(), BSTokens.accent, 0)
    sel.border_width_left = 2
    var hov := box(BSTokens.HOVER_TINT)
    var none := StyleBoxEmpty.new()
    var well := box(BSTokens.FIELD, BSTokens.LINE_STRONG, 1, 1, 1)
    var row_pad := maxi(2, int((BSTokens.row_h() - BSTokens.font_ui().get_height(BSTokens.font_size())) * 0.5))

    t.set_stylebox("panel", "ItemList", well)
    t.set_stylebox("focus", "ItemList", _focus_box())
    t.set_stylebox("selected", "ItemList", sel)
    t.set_stylebox("selected_focus", "ItemList", sel)
    t.set_stylebox("hovered", "ItemList", hov)
    t.set_stylebox("hovered_selected", "ItemList", sel)
    t.set_stylebox("hovered_selected_focus", "ItemList", sel)
    t.set_stylebox("cursor", "ItemList", none)
    t.set_stylebox("cursor_unfocused", "ItemList", none)
    t.set_color("font_color", "ItemList", BSTokens.TEXT_DIM)
    t.set_color("font_hovered_color", "ItemList", BSTokens.TEXT)
    t.set_color("font_selected_color", "ItemList", BSTokens.TEXT_HI)
    t.set_color("font_outline_color", "ItemList", _clear())
    t.set_color("guide_color", "ItemList", _clear())
    t.set_constant("v_separation", "ItemList", BSTokens.pick(0, 2, 8))
    t.set_constant("h_separation", "ItemList", BSTokens.s(8))
    t.set_constant("icon_margin", "ItemList", BSTokens.s(6))

    t.set_stylebox("panel", "Tree", well)
    t.set_stylebox("focus", "Tree", _focus_box())
    t.set_stylebox("selected", "Tree", sel)
    t.set_stylebox("selected_focus", "Tree", sel)
    t.set_stylebox("hovered", "Tree", hov)
    t.set_stylebox("cursor", "Tree", none)
    t.set_stylebox("cursor_unfocused", "Tree", none)
    t.set_stylebox("title_button_normal", "Tree", box(BSTokens.CONTROL_LO, BSTokens.LINE, 1, BSTokens.pad(), 4))
    t.set_stylebox("title_button_hover", "Tree", box(BSTokens.CONTROL, BSTokens.LINE, 1, BSTokens.pad(), 4))
    t.set_stylebox("title_button_pressed", "Tree", box(BSTokens.CONTROL_HI, BSTokens.LINE, 1, BSTokens.pad(), 4))
    t.set_color("font_color", "Tree", BSTokens.TEXT_DIM)
    t.set_color("font_hovered_color", "Tree", BSTokens.TEXT)
    t.set_color("font_selected_color", "Tree", BSTokens.TEXT_HI)
    t.set_color("font_disabled_color", "Tree", BSTokens.TEXT_OFF)
    t.set_color("font_outline_color", "Tree", _clear())
    t.set_color("guide_color", "Tree", BSTokens.LINE)
    t.set_color("relationship_line_color", "Tree", BSTokens.LINE)
    t.set_constant("v_separation", "Tree", 0)
    t.set_constant("h_separation", "Tree", BSTokens.s(8))
    t.set_constant("item_margin", "Tree", BSTokens.s(18))
    t.set_constant("inner_item_margin_top", "Tree", row_pad)
    t.set_constant("inner_item_margin_bottom", "Tree", row_pad)
    t.set_constant("inner_item_margin_left", "Tree", BSTokens.pad())
    t.set_constant("inner_item_margin_right", "Tree", BSTokens.pad())
    t.set_constant("draw_guides", "Tree", 0)
    t.set_constant("draw_relationship_lines", "Tree", 0)
    t.set_constant("outline_size", "Tree", 0)
    t.set_icon("arrow", "Tree", BSIcons.chevron(BSTokens.icon_px(), 0, BSTokens.TEXT_DIM))
    t.set_icon("arrow_collapsed", "Tree", BSIcons.chevron(BSTokens.icon_px(), 1, BSTokens.TEXT_DIM))
    t.set_icon("arrow_collapsed_mirrored", "Tree", BSIcons.chevron(BSTokens.icon_px(), 3, BSTokens.TEXT_DIM))
    t.set_icon("checked", "Tree", BSIcons.checkbox(BSTokens.check_px(), true))
    t.set_icon("unchecked", "Tree", BSIcons.checkbox(BSTokens.check_px(), false))
    t.set_icon("indeterminate", "Tree", BSIcons.checkbox(BSTokens.check_px(), false, false, true))


# ── Windows and dialogs ─────────────────────────────────────────────────────
# On Android and iOS every Window is embedded, so this is the dialog chrome
# people will actually see on a phone.
static func _windows(t: Theme) -> void:
    var th := BSTokens.pick(32, 38, 46)
    var icon := BSTokens.icon_px()

    var frame := box(BSTokens.CONTROL_LO, BSTokens.LINE_STRONG, 1, 1, 1)
    frame.content_margin_top = th
    var frame_off := box(BSTokens.CONTROL_LO, BSTokens.LINE, 1, 1, 1)
    frame_off.content_margin_top = th
    t.set_stylebox("embedded_border", "Window", frame)
    t.set_stylebox("embedded_unfocused_border", "Window", frame_off)
    t.set_color("title_color", "Window", BSTokens.TEXT)
    t.set_color("title_outline_modulate", "Window", _clear())
    t.set_constant("title_height", "Window", th)
    t.set_constant("title_outline_size", "Window", 0)
    t.set_constant("close_h_offset", "Window", icon + BSTokens.s(14))
    t.set_constant("close_v_offset", "Window", int((th + icon) * 0.5))
    t.set_constant("resize_margin", "Window", BSTokens.s(6))
    t.set_font("title_font", "Window", BSTokens.font_bold())
    t.set_icon("close", "Window", BSIcons.close(icon, BSTokens.TEXT_DIM))
    t.set_icon("close_pressed", "Window", BSIcons.close(icon, BSTokens.TEXT))

    t.set_stylebox("panel", "AcceptDialog", box(BSTokens.PANEL, _clear(), 0, 16, 16))
    t.set_constant("buttons_separation", "AcceptDialog", BSTokens.s(8))
    t.set_constant("buttons_min_width", "AcceptDialog", BSTokens.s(96))
    t.set_constant("buttons_min_height", "AcceptDialog", BSTokens.row_h())


# ── Containers ──────────────────────────────────────────────────────────────
static func _misc(t: Theme) -> void:
    var g := BSTokens.gap()
    t.set_constant("separation", "HBoxContainer", g)
    t.set_constant("separation", "VBoxContainer", g)
    t.set_constant("h_separation", "GridContainer", g)
    t.set_constant("v_separation", "GridContainer", g)
    for type in ["HFlowContainer", "VFlowContainer"]:
        t.set_constant("h_separation", type, g)
        t.set_constant("v_separation", type, g)
    for type in ["HSplitContainer", "VSplitContainer"]:
        t.set_constant("separation", type, BSTokens.s(6))
        t.set_constant("minimum_grab_thickness", type, BSTokens.s(12))
        t.set_constant("autohide", type, 0)
