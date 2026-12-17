@tool
@icon("res://basalt_ui/icons/bs_badge.svg")
class_name BSBadge
extends Control
## Small status tag: "Beta", "Unsaved", "3 errors". Filled or outlined, square
## or pill, with an optional built-in icon.

enum Kind { NEUTRAL, ACCENT, SUCCESS, WARNING, DANGER, INFO }
enum Shape { SQUARE, SOFT, PILL }

@export var text: String = "Badge":
    set(v):
        text = v
        update_minimum_size()
        queue_redraw()
@export var kind: Kind = Kind.NEUTRAL:
    set(v):
        kind = v
        queue_redraw()
## Outlined badges are quieter: a hairline and coloured text, no fill.
@export var outlined: bool = false:
    set(v):
        outlined = v
        queue_redraw()
@export var shape: Shape = Shape.SQUARE:
    set(v):
        shape = v
        update_minimum_size()
        queue_redraw()
## A built-in icon shown before the text. "none" for no icon.
@export var glyph: String = "none":
    set(v):
        glyph = v
        update_minimum_size()
        queue_redraw()


func _init() -> void:
    mouse_filter = Control.MOUSE_FILTER_IGNORE
    size_flags_vertical = Control.SIZE_SHRINK_CENTER


func _validate_property(property: Dictionary) -> void:
    if property.name == "glyph":
        property.hint = PROPERTY_HINT_ENUM
        property.hint_string = BSGlyphs.names_hint_optional()


func _colour() -> Color:
    match kind:
        Kind.ACCENT:
            return BSTokens.accent
        Kind.SUCCESS:
            return BSTokens.SUCCESS
        Kind.WARNING:
            return BSTokens.WARNING
        Kind.DANGER:
            return BSTokens.DANGER
        Kind.INFO:
            return BSTokens.INFO
    return BSTokens.TEXT_DIM


func _has_glyph() -> bool:
    return glyph != "none" and not glyph.is_empty()


func _icon_px() -> int:
    return BSTokens.caption_size() + 2


func _get_minimum_size() -> Vector2:
    var fs := BSTokens.caption_size()
    var tw := BSTokens.text_width(BSTokens.font_bold(), text, fs)
    var th := BSTokens.font_bold().get_height(fs)
    var gap := float(BSTokens.gap())
    var w := ceilf(tw) + gap * 2.0 + 2.0
    if _has_glyph():
        w += _icon_px() + (gap * 0.5 if not text.is_empty() else 0.0)
    if shape == Shape.PILL:
        w += gap * 0.5
    return Vector2(w, ceilf(th) + gap * 0.5 + 2.0)


func _draw() -> void:
    var c := _colour()
    var r := Rect2(Vector2.ZERO, size)
    var fg: Color
    var sb := StyleBoxFlat.new()
    if outlined:
        sb.bg_color = Color(0, 0, 0, 0)
        sb.border_color = Color(c, 0.7)
        sb.set_border_width_all(1)
        fg = c.lerp(BSTokens.TEXT_HI, 0.2)
    elif kind == Kind.NEUTRAL:
        sb.bg_color = BSTokens.CONTROL
        sb.border_color = BSTokens.LINE_STRONG
        sb.set_border_width_all(1)
        fg = BSTokens.TEXT
    else:
        sb.bg_color = c
        fg = BSTokens.on(c)
    var rad := 0
    match shape:
        Shape.SOFT:
            rad = BSTokens.s(4)
        Shape.PILL:
            rad = roundi(size.y * 0.5)
    sb.set_corner_radius_all(rad)
    sb.anti_aliasing = rad > 0
    draw_style_box(sb, r)

    var fs := BSTokens.caption_size()
    var font := BSTokens.font_bold()
    var gap := float(BSTokens.gap())
    var tw := BSTokens.text_width(font, text, fs)
    var iw := float(_icon_px()) if _has_glyph() else 0.0
    var between := gap * 0.5 if (_has_glyph() and not text.is_empty()) else 0.0
    var x := roundf((size.x - (iw + between + tw)) * 0.5)
    if _has_glyph():
        var tex := BSGlyphs.texture(glyph, _icon_px(), 2.25)
        if tex != null:
            draw_texture(tex, Vector2(x, roundf((size.y - iw) * 0.5)), fg)
        x += iw + between
    BSTokens.draw_text(self, text, font, fs, Rect2(x, 0.0, tw + 2.0, size.y), fg)


func _notification(what: int) -> void:
    if what == NOTIFICATION_THEME_CHANGED:
        update_minimum_size()
        queue_redraw()
    elif what == NOTIFICATION_RESIZED:
        queue_redraw()
