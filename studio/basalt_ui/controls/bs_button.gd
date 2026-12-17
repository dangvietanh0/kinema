@tool
@icon("res://basalt_ui/icons/bs_button.svg")
class_name BSButton
extends Button
## A Button whose look is picked from dropdowns in the Inspector.
##
## [member kind] and [member button_size] choose one of the 33 button
## variations in the theme, so the preset still controls the colours.
## [member shape] makes this one button square, soft or a pill; a Tool button
## with the Pill shape is a circle. [member glyph] puts a built-in icon on it.
## For a one-off colour, switch on [member custom_colors]; hover, pressed and
## disabled states are derived. [member edge] adds a 3 px stripe on one side.
##
## Needs a Basalt theme above it (BSThemeApplier or a baked theme).

enum Kind { DEFAULT, PRIMARY, SOFT, OUTLINE, GHOST, DANGER, SUCCESS, WARNING, TOOL, CHIP, LINK }
enum ButtonSize { SMALL, MEDIUM, LARGE }
enum Shape { SQUARE, SOFT, PILL }
enum Edge { NONE, LEFT, BOTTOM }

## Default: raised. Primary: accent fill. Soft: tinted. Outline: accent line.
## Ghost: no body. Danger: red outline. Success and Warning: filled.
## Tool: square, for icons. Chip: compact toggle. Link: text only.
@export var kind: Kind = Kind.DEFAULT:
    set(v):
        kind = v
        _refresh()
@export var button_size: ButtonSize = ButtonSize.MEDIUM:
    set(v):
        button_size = v
        _refresh()
@export var shape: Shape = Shape.SQUARE:
    set(v):
        shape = v
        _refresh()
## A built-in icon, tinted by the button's text colour. "none" for no icon.
@export var glyph: String = "none":
    set(v):
        glyph = v
        _refresh()

@export_group("Edge")
@export var edge: Edge = Edge.NONE:
    set(v):
        edge = v
        queue_redraw()
## Fully transparent means "use the accent colour".
@export var edge_color: Color = Color(0.0, 0.0, 0.0, 0.0):
    set(v):
        edge_color = v
        queue_redraw()

@export_group("Custom colours")
@export var custom_colors: bool = false:
    set(v):
        custom_colors = v
        _refresh()
@export var fill: Color = Color("#2f6fb8"):
    set(v):
        fill = v
        _refresh()
@export var border: Color = Color("#4f8fd8"):
    set(v):
        border = v
        _refresh()
@export var text_color: Color = Color("#ffffff"):
    set(v):
        text_color = v
        _refresh()

const _STATES := ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]
const _FONT_COLORS := ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_disabled_color"]

var _busy := false
var _glyph_icon: Texture2D = null


func _init() -> void:
    _refresh()


func _validate_property(property: Dictionary) -> void:
    if property.name == "glyph":
        property.hint = PROPERTY_HINT_ENUM
        property.hint_string = BSGlyphs.names_hint_optional()


func _radius() -> int:
    match shape:
        Shape.SOFT:
            return BSTokens.s(6)
        Shape.PILL:
            return 100
    return 0


func _refresh() -> void:
    if _busy:
        return
    _busy = true
    theme_type_variation = BSTheme.button_variation(kind, button_size)
    _clear_overrides()
    if custom_colors or shape != Shape.SQUARE:
        _apply_boxes()
    _apply_glyph()
    _busy = false
    queue_redraw()


func _clear_overrides() -> void:
    for i in 6:
        remove_theme_stylebox_override(_STATES[i])
    for i in 5:
        remove_theme_color_override(_FONT_COLORS[i])


func _apply_boxes() -> void:
    var base := get_theme_stylebox(&"normal") as StyleBoxFlat
    var mx := 10
    var my := 8
    if base != null:
        mx = int(maxf(base.content_margin_left, 0.0))
        my = int(maxf(base.content_margin_top, 0.0))
    var hov := fill.lightened(0.14)
    var prs := fill.darkened(0.2)
    var dis := fill.lerp(BSTokens.PANEL, 0.65)
    var custom := [
        BSTheme.box(fill, border, 1, mx, my),
        BSTheme.box(hov, border.lightened(0.14), 1, mx, my),
        BSTheme.box(prs, border.darkened(0.1), 1, mx, my),
        BSTheme.box(prs, border.darkened(0.1), 1, mx, my),
        BSTheme.box(dis, border.lerp(BSTokens.PANEL, 0.65), 1, mx, my),
    ]
    var r := _radius()
    for i in 6:
        var sb: StyleBoxFlat = null
        if custom_colors and i < 5:
            sb = custom[i]
        else:
            var src := get_theme_stylebox(_STATES[i]) as StyleBoxFlat
            if src != null:
                sb = src.duplicate() as StyleBoxFlat
        if sb == null:
            continue
        if r > 0:
            sb.set_corner_radius_all(r)
            sb.anti_aliasing = true
        add_theme_stylebox_override(_STATES[i], sb)
    if custom_colors:
        for i in 5:
            add_theme_color_override(_FONT_COLORS[i], text_color if i < 4 else text_color.lerp(dis, 0.6))


func _apply_glyph() -> void:
    if glyph == "none" or glyph.is_empty():
        if _glyph_icon != null and icon == _glyph_icon:
            icon = null
        _glyph_icon = null
        return
    var tex := BSGlyphs.texture(glyph, BSTokens.icon_px())
    if tex != null:
        _glyph_icon = tex
        icon = tex


func _draw() -> void:
    if edge == Edge.NONE:
        return
    var c := edge_color if edge_color.a > 0.0 else BSTokens.accent
    var t := float(BSTokens.s(3))
    if edge == Edge.LEFT:
        draw_rect(Rect2(0.0, 0.0, t, size.y), c)
    else:
        draw_rect(Rect2(0.0, size.y - t, size.x, t), c)


func _notification(what: int) -> void:
    if what == NOTIFICATION_THEME_CHANGED and not _busy:
        _refresh()
