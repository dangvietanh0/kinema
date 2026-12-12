@tool
@icon("res://basalt_ui/icons/bs_panel.svg")
class_name BSPanel
extends PanelContainer
## A PanelContainer with its look chosen from the Inspector.
##
## [member kind] picks a surface; [member padding] overrides the inner margin;
## [member title] reserves and draws a header band; [member edge] draws a 3 px
## stripe, handy for callouts. Info, Success, Warning and Danger are
## ready-made callout surfaces.
##
## Needs a Basalt theme above it (BSThemeApplier or a baked theme).

enum Kind { BASE, DEFAULT, RAISED, WELL, CARD, OUTLINE, TOOLBAR, FLOATING, TRANSPARENT, INFO, SUCCESS, WARNING, DANGER }
enum Pad { THEME, NONE, SMALL, MEDIUM, LARGE }
enum Edge { NONE, LEFT, TOP, BOTTOM }
enum Shape { SQUARE, SOFT, ROUND }

## Base: app background. Default and Card: standard surfaces. Raised: one step
## lighter. Well: inset. Outline: no fill. Toolbar: a bar with a bottom line.
## Floating: a popover. Transparent: spacing only.
@export var kind: Kind = Kind.DEFAULT:
    set(v):
        kind = v
        _refresh()
## Theme keeps the margin that comes with the surface.
@export var padding: Pad = Pad.THEME:
    set(v):
        padding = v
        _refresh()
## Square keeps the squared identity; Soft and Round add corner radius to this
## panel only.
@export var shape: Shape = Shape.SQUARE:
    set(v):
        shape = v
        _refresh()
## Optional header band drawn along the top edge.
@export var title: String = "":
    set(v):
        title = v
        _refresh()
@export var edge: Edge = Edge.NONE:
    set(v):
        edge = v
        queue_redraw()
## Fully transparent means "use the accent colour".
@export var edge_color: Color = Color(0.0, 0.0, 0.0, 0.0):
    set(v):
        edge_color = v
        queue_redraw()

var _busy := false


func _init() -> void:
    _refresh()


func _header_h() -> float:
    return float(BSTokens.row_h()) * 0.82


func _radius() -> int:
    match shape:
        Shape.SOFT:
            return BSTokens.s(6)
        Shape.ROUND:
            return BSTokens.s(14)
    return 0


func _pad_px() -> int:
    match padding:
        Pad.NONE:
            return 0
        Pad.SMALL:
            return BSTokens.gap()
        Pad.MEDIUM:
            return BSTokens.pad() + 2
        Pad.LARGE:
            return BSTokens.pad() * 2 + 4
    return -1


func _refresh() -> void:
    if _busy:
        return
    _busy = true
    theme_type_variation = BSTheme.panel_variation(kind)
    remove_theme_stylebox_override(&"panel")
    var m := _pad_px()
    var r := _radius()
    if m >= 0 or r > 0 or not title.is_empty():
        var src := get_theme_stylebox(&"panel") as StyleBoxFlat
        if src != null:
            var sb := src.duplicate() as StyleBoxFlat
            if m >= 0:
                sb.content_margin_left = m
                sb.content_margin_right = m
                sb.content_margin_top = m
                sb.content_margin_bottom = m
            if not title.is_empty():
                sb.content_margin_top = maxf(sb.content_margin_top, 0.0) + _header_h()
            if r > 0:
                sb.set_corner_radius_all(r)
                sb.anti_aliasing = true
            add_theme_stylebox_override(&"panel", sb)
    _busy = false
    queue_redraw()


func _draw() -> void:
    var w := size.x
    if not title.is_empty():
        var hh := _header_h()
        var band := StyleBoxFlat.new()
        band.bg_color = BSTokens.HOVER_TINT
        var rr := maxi(_radius() - 1, 0)
        band.corner_radius_top_left = rr
        band.corner_radius_top_right = rr
        band.anti_aliasing = rr > 0
        draw_style_box(band, Rect2(1.0, 1.0, w - 2.0, hh))
        draw_rect(Rect2(1.0, hh, w - 2.0, 1.0), BSTokens.LINE)
        BSTokens.draw_text(self, title, BSTokens.font_bold(), BSTokens.font_size(), Rect2(float(BSTokens.pad()), 1.0, w - BSTokens.pad() * 2.0, hh), BSTokens.TEXT)
    if edge != Edge.NONE:
        var c := edge_color if edge_color.a > 0.0 else BSTokens.accent
        var t := float(BSTokens.s(3))
        match edge:
            Edge.LEFT:
                draw_rect(Rect2(0.0, 0.0, t, size.y), c)
            Edge.TOP:
                draw_rect(Rect2(0.0, 0.0, w, t), c)
            Edge.BOTTOM:
                draw_rect(Rect2(0.0, size.y - t, w, t), c)


func _notification(what: int) -> void:
    if what == NOTIFICATION_THEME_CHANGED and not _busy:
        _refresh()
    elif what == NOTIFICATION_RESIZED:
        queue_redraw()
