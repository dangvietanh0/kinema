@tool
@icon("res://basalt_ui/icons/bs_icon.svg")
class_name BSIcon
extends Control
## One glyph from the built-in set (BSGlyphs). Pick it from the dropdown in the
## Inspector; there is nothing to import.

@export var glyph: String = "star":
    set(v):
        glyph = v
        update_minimum_size()
        queue_redraw()
## 0 uses the theme's icon size for the current density.
@export var pixel_size: int = 0:
    set(v):
        pixel_size = v
        update_minimum_size()
        queue_redraw()
## Stroke width in grid units: 1.5 light, 2 regular, 2.5 bold.
@export_range(1.0, 3.0, 0.25) var weight: float = 2.0:
    set(v):
        weight = v
        queue_redraw()
## Fully transparent means "dim text colour".
@export var tint: Color = Color(0.0, 0.0, 0.0, 0.0):
    set(v):
        tint = v
        queue_redraw()


func _init() -> void:
    mouse_filter = Control.MOUSE_FILTER_IGNORE


func _validate_property(property: Dictionary) -> void:
    if property.name == "glyph":
        property.hint = PROPERTY_HINT_ENUM
        property.hint_string = BSGlyphs.names_hint()


func _px() -> int:
    return pixel_size if pixel_size > 0 else BSTokens.icon_px()


func _get_minimum_size() -> Vector2:
    var p := float(_px())
    return Vector2(p, p)


func _draw() -> void:
    var px := _px()
    var tex := BSGlyphs.texture(glyph, px, weight)
    if tex == null:
        return
    var c := tint if tint.a > 0.0 else BSTokens.TEXT_DIM
    var pos := Vector2(roundf((size.x - px) * 0.5), roundf((size.y - px) * 0.5))
    draw_texture(tex, pos, c)


func _notification(what: int) -> void:
    if what == NOTIFICATION_THEME_CHANGED:
        update_minimum_size()
        queue_redraw()
    elif what == NOTIFICATION_RESIZED:
        queue_redraw()
