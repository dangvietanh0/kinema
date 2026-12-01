class_name BSTokens
extends RefCounted
## Basalt UI design tokens.
##
## Every colour, size and font in the library is read from here. The values are
## filled in by a [BSPreset] (see [method BSPreset.apply]); the DEF_ constants
## are the built-in "Basalt dark" defaults that a new preset starts from.
##
## Rules baked into the look:
##  - Zero corner radius, 1 px hairlines, no shadows, no gradients.
##  - Depth comes from value (a stepped neutral ramp), never from effects.
##  - One accent colour, meaning "active, selected or a value".
##  - Numbers use tabular figures so a value never shifts while it is scrubbed.
##  - In TOUCH density every interactive row is at least 44 px tall.

enum Density { AUTO = -1, COMPACT = 0, COMFORTABLE = 1, TOUCH = 2 }

# ── Defaults (Basalt dark) ──────────────────────────────────────────────────
const DEF_SCREEN := Color("#050505")
const DEF_FIELD := Color("#0b0b0b")
const DEF_BASE := Color("#111111")
const DEF_PANEL := Color("#171717")
const DEF_CONTROL_LO := Color("#1d1d1d")
const DEF_CONTROL := Color("#252525")
const DEF_CONTROL_HI := Color("#2f2f2f")
const DEF_LINE := Color("#2a2a2a")
const DEF_LINE_STRONG := Color("#3c3c3c")
const DEF_LINE_HOVER := Color("#585858")
const DEF_TEXT := Color("#dedede")
const DEF_TEXT_HI := Color("#ffffff")
const DEF_TEXT_DIM := Color("#9b9b9b")
const DEF_TEXT_FAINT := Color("#686868")
const DEF_TEXT_OFF := Color("#4b4b4b")
const DEF_HOVER_TINT := Color(1.0, 1.0, 1.0, 0.04)
const DEF_ACCENT := Color("#3b7cc4")
const DEF_SUCCESS := Color("#3f9d6b")
const DEF_WARNING := Color("#d49a2a")
const DEF_DANGER := Color("#d4574f")
const DEF_INFO := Color("#3f93b8")

# ── Accent presets, for convenience ─────────────────────────────────────────
const ACCENT_BLUE := Color("#3b7cc4")
const ACCENT_GODOT := Color("#478cbf")
const ACCENT_BLENDER := Color("#e87d0d")

# ── Live values ─────────────────────────────────────────────────────────────
static var VOID: Color = DEF_SCREEN         # screen clear colour
static var FIELD: Color = DEF_FIELD         # inset wells: inputs, slider tracks
static var BASE: Color = DEF_BASE           # application background
static var PANEL: Color = DEF_PANEL         # panels, dialogs
static var CONTROL_LO: Color = DEF_CONTROL_LO  # headers, quiet surfaces
static var CONTROL: Color = DEF_CONTROL     # buttons at rest
static var CONTROL_HI: Color = DEF_CONTROL_HI  # hover and touch feedback
static var LINE: Color = DEF_LINE           # separators
static var LINE_STRONG: Color = DEF_LINE_STRONG  # control outlines
static var LINE_HOVER: Color = DEF_LINE_HOVER    # outline under pointer
static var TEXT: Color = DEF_TEXT
static var TEXT_HI: Color = DEF_TEXT_HI     # hovered / pressed text
static var TEXT_DIM: Color = DEF_TEXT_DIM
static var TEXT_FAINT: Color = DEF_TEXT_FAINT
static var TEXT_OFF: Color = DEF_TEXT_OFF
static var HOVER_TINT: Color = DEF_HOVER_TINT   # translucent wash for hovered rows
static var accent: Color = DEF_ACCENT
static var SUCCESS: Color = DEF_SUCCESS
static var WARNING: Color = DEF_WARNING
static var DANGER: Color = DEF_DANGER
static var INFO: Color = DEF_INFO

## Shape of check boxes and switches: 0 square, 1 soft, 2 round.
static var toggle_shape: int = 0
static var density: Density = Density.COMFORTABLE
## True once a BSPreset has been applied.
static var configured: bool = false
## Extra multiplier on every metric (very high or low DPI screens).
static var ui_scale: float = 1.0

# ── Typography ──────────────────────────────────────────────────────────────
const _UI_FONTS := ["Inter", "SF Pro Text", "Roboto", "Segoe UI", "Noto Sans", "Helvetica Neue", "Arial"]

static var font_names: PackedStringArray = PackedStringArray(_UI_FONTS)
static var font_regular_override: Font = null
static var font_bold_override: Font = null
static var font_size_offset: int = 0
static var tabular_numbers: bool = true

static var _f_ui: Font
static var _f_bold: Font
static var _f_num: Font


## Resolves Density.AUTO (TOUCH on phones, tablets and any touchscreen).
static func resolve_density(p_density: Density) -> Density:
    if p_density != Density.AUTO:
        return p_density
    if OS.has_feature("mobile") or DisplayServer.is_touchscreen_available():
        return Density.TOUCH
    return Density.COMFORTABLE


# ── Accent derivatives ──────────────────────────────────────────────────────
static func accent_hi() -> Color:
    return accent.lightened(0.2)


static func accent_lo() -> Color:
    return accent.darkened(0.22)


## Accent laid over an inset well: slider fills, selected rows.
static func accent_dim() -> Color:
    return FIELD.lerp(accent, 0.4)


## Legible text colour on top of an arbitrary fill.
static func on(fill: Color) -> Color:
    return Color("#0a0a0a") if fill.get_luminance() > 0.52 else Color.WHITE


static func on_accent() -> Color:
    return on(accent)


# ── Metrics ─────────────────────────────────────────────────────────────────
static func s(v: float) -> int:
    return roundi(v * ui_scale)


static func pick(compact: float, comfortable: float, touch: float) -> int:
    var v := touch
    if density == Density.COMPACT:
        v = compact
    elif density == Density.COMFORTABLE:
        v = comfortable
    return roundi(v * ui_scale)


static func row_h() -> int:
    return pick(30, 36, 46)


static func font_size() -> int:
    return pick(13, 14, 16) + font_size_offset


static func caption_size() -> int:
    return pick(11, 12, 13) + font_size_offset


static func pad() -> int:
    return pick(8, 10, 12)


static func gap() -> int:
    return pick(4, 6, 8)


static func icon_px() -> int:
    return pick(14, 16, 20)


static func check_px() -> int:
    return pick(16, 18, 22)


static func bar_w() -> int:
    return pick(8, 10, 12)


# ── Fonts ───────────────────────────────────────────────────────────────────
static func font_ui() -> Font:
    if font_regular_override != null:
        return font_regular_override
    if _f_ui == null:
        _f_ui = _system_font(font_names, 400)
    return _f_ui


static func font_bold() -> Font:
    if font_bold_override != null:
        return font_bold_override
    if font_regular_override != null:
        return font_regular_override
    if _f_bold == null:
        _f_bold = _system_font(font_names, 600)
    return _f_bold


## The UI face with tabular figures. Used for every number.
static func font_num() -> Font:
    if not tabular_numbers:
        return font_ui()
    if _f_num == null:
        var v := FontVariation.new()
        v.base_font = font_ui()
        var ts := TextServerManager.get_primary_interface()
        if ts != null:
            v.opentype_features = {ts.name_to_tag("tnum"): 1}
        _f_num = v
    return _f_num


static func reset_fonts() -> void:
    _f_ui = null
    _f_bold = null
    _f_num = null


static func _system_font(names: PackedStringArray, weight: int) -> Font:
    var f := SystemFont.new()
    f.font_names = names
    f.font_weight = weight
    f.hinting = TextServer.HINTING_LIGHT
    f.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
    # If none of the names exist on this platform, Godot's bundled font is used.
    var fb: Array[Font] = [ThemeDB.fallback_font]
    f.fallbacks = fb
    return f


# ── Drawing helpers ─────────────────────────────────────────────────────────
## Pixel-exact outline: four filled strips instead of draw_rect(filled=false),
## so odd widths never land on a half pixel and blur.
static func draw_border(ci: CanvasItem, r: Rect2, c: Color, w: float = 1.0) -> void:
    ci.draw_rect(Rect2(r.position.x, r.position.y, r.size.x, w), c)
    ci.draw_rect(Rect2(r.position.x, r.end.y - w, r.size.x, w), c)
    ci.draw_rect(Rect2(r.position.x, r.position.y + w, w, r.size.y - 2.0 * w), c)
    ci.draw_rect(Rect2(r.end.x - w, r.position.y + w, w, r.size.y - 2.0 * w), c)


static func text_width(font: Font, text: String, fs: int) -> float:
    return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x


## Single line of text, vertically centred in [param rect], ellipsised when it
## does not fit.
static func draw_text(ci: CanvasItem, text: String, font: Font, fs: int, rect: Rect2, color: Color, align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT) -> void:
    if text.is_empty() or rect.size.x <= 0.0:
        return
    var tl := TextLine.new()
    tl.add_string(text, font, fs)
    tl.width = rect.size.x
    tl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    tl.alignment = align
    var th := tl.get_size().y
    var pos := Vector2(rect.position.x, rect.position.y + roundf((rect.size.y - th) * 0.5))
    tl.draw(ci.get_canvas_item(), pos, color)
