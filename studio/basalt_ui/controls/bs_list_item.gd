@tool
@icon("res://basalt_ui/icons/bs_list_item.svg")
class_name BSListItem
extends BSPressable
## One tappable row of a list or settings screen: optional leading icon, a
## title with an optional second line, a value on the right and a chevron.
## Stack several in a VBoxContainer with separation 0 and they read as one
## grouped list, separated by hairlines.
##
## Connect to [signal pressed] like any button.

enum Tone { DEFAULT, ACCENT, DANGER }

@export var title: String = "List item":
    set(v):
        title = v
        update_minimum_size()
        queue_redraw()
@export var subtitle: String = "":
    set(v):
        subtitle = v
        update_minimum_size()
        queue_redraw()
## Quiet text on the right, e.g. the current setting.
@export var value_text: String = "":
    set(v):
        value_text = v
        queue_redraw()
## A built-in icon before the title. "none" for no icon.
@export var glyph: String = "none":
    set(v):
        glyph = v
        update_minimum_size()
        queue_redraw()
@export var chevron: bool = true:
    set(v):
        chevron = v
        queue_redraw()
## Hairline along the bottom edge.
@export var divider: bool = true:
    set(v):
        divider = v
        queue_redraw()
## Danger turns the title and icon red, for rows like "Delete project".
@export var tone: Tone = Tone.DEFAULT:
    set(v):
        tone = v
        queue_redraw()

var _kbd := false


func _validate_property(property: Dictionary) -> void:
    if property.name == "glyph":
        property.hint = PROPERTY_HINT_ENUM
        property.hint_string = BSGlyphs.names_hint_optional()


func _has_glyph() -> bool:
    return glyph != "none" and not glyph.is_empty()


func _get_minimum_size() -> Vector2:
    var fs := BSTokens.font_size()
    var font := BSTokens.font_ui()
    var block := font.get_height(fs)
    if not subtitle.is_empty():
        block += font.get_height(BSTokens.caption_size()) + 2.0
    var h := maxf(float(BSTokens.row_h()) * 1.15, block + BSTokens.pad() * 2.0)
    var w := BSTokens.text_width(font, title, fs) + BSTokens.pad() * 3.0 + BSTokens.icon_px() * 2.0
    return Vector2(ceilf(w), ceilf(h))


func _draw() -> void:
    var w := size.x
    var h := size.y
    var pad := float(BSTokens.pad() + 2)
    var ip := float(BSTokens.icon_px())

    if not disabled:
        if is_down():
            draw_rect(Rect2(0.0, 0.0, w, h), BSTokens.CONTROL_HI)
        elif is_hovered():
            draw_rect(Rect2(0.0, 0.0, w, h), BSTokens.HOVER_TINT)

    var title_col := BSTokens.TEXT
    var icon_col := BSTokens.TEXT_DIM
    if tone == Tone.DANGER:
        title_col = BSTokens.DANGER
        icon_col = BSTokens.DANGER
    elif tone == Tone.ACCENT:
        title_col = BSTokens.accent_hi()
        icon_col = BSTokens.accent_hi()
    if disabled:
        title_col = BSTokens.TEXT_OFF
        icon_col = BSTokens.TEXT_OFF

    var x := pad
    var left_edge := 0.0
    if _has_glyph():
        var tex := BSGlyphs.texture(glyph, BSTokens.icon_px())
        if tex != null:
            draw_texture(tex, Vector2(x, roundf((h - ip) * 0.5)), icon_col)
        x += ip + pad * 0.9
        left_edge = x

    var right := w - pad
    if chevron:
        var ctex := BSGlyphs.texture("chevron_right", BSTokens.icon_px())
        if ctex != null:
            draw_texture(ctex, Vector2(right - ip, roundf((h - ip) * 0.5)), BSTokens.TEXT_FAINT)
        right -= ip + BSTokens.gap()
    var fs := BSTokens.font_size()
    var font := BSTokens.font_ui()
    if not value_text.is_empty():
        var vw := minf(BSTokens.text_width(BSTokens.font_num(), value_text, fs), (right - x) * 0.5)
        BSTokens.draw_text(self, value_text, BSTokens.font_num(), fs, Rect2(right - vw, 0.0, vw + 1.0, h), BSTokens.TEXT_DIM, HORIZONTAL_ALIGNMENT_RIGHT)
        right -= vw + BSTokens.gap() * 2.0

    var tw := maxf(right - x, 0.0)
    if subtitle.is_empty():
        BSTokens.draw_text(self, title, font, fs, Rect2(x, 0.0, tw, h), title_col)
    else:
        var cs := BSTokens.caption_size()
        var th := font.get_height(fs)
        var sh := font.get_height(cs)
        var top := roundf((h - th - sh - 2.0) * 0.5)
        BSTokens.draw_text(self, title, font, fs, Rect2(x, top, tw, th), title_col)
        BSTokens.draw_text(self, subtitle, font, cs, Rect2(x, top + th + 2.0, tw, sh), BSTokens.TEXT_FAINT)

    if divider:
        draw_rect(Rect2(left_edge if left_edge > 0.0 else pad, h - 1.0, w - (left_edge if left_edge > 0.0 else pad), 1.0), BSTokens.LINE)
    if has_focus() and _kbd:
        draw_rect(Rect2(0.0, 0.0, 2.0, h), BSTokens.accent_hi())


func _notification(what: int) -> void:
    match what:
        NOTIFICATION_THEME_CHANGED:
            update_minimum_size()
            queue_redraw()
        NOTIFICATION_RESIZED, NOTIFICATION_MOUSE_ENTER, NOTIFICATION_MOUSE_EXIT:
            queue_redraw()
        NOTIFICATION_FOCUS_ENTER:
            _kbd = not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
            queue_redraw()
        NOTIFICATION_FOCUS_EXIT:
            _kbd = false
            queue_redraw()
