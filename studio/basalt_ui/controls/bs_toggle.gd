@tool
@icon("res://basalt_ui/icons/bs_toggle.svg")
class_name BSToggle
extends BSPressable
## A whole-row toggle: a switch, check box or radio mark with a label and an
## optional description. Tap anywhere on the row.
##
## [member shape] chooses Square, Soft (small corner radius) or Round (pill
## switch, circular check). "Theme" follows the preset's toggle shape. The knob
## slides, and the colours cross-fade, in about 140 ms.
##
## It builds on BSPressable, so [code]button_pressed[/code], [code]disabled[/code]
## and the [signal toggled] signal work as they do on a CheckBox. For radios,
## give several toggles the same [code]radio_group[/code] name.

enum Kind { SWITCH, CHECK, RADIO }
enum Shape { THEME, SQUARE, SOFT, ROUND }
enum IndicatorSide { AUTO, LEFT, RIGHT }

@export var text: String = "Toggle":
    set(v):
        text = v
        update_minimum_size()
        queue_redraw()
## Second line in a quieter colour.
@export var description: String = "":
    set(v):
        description = v
        update_minimum_size()
        queue_redraw()
@export var kind: Kind = Kind.SWITCH:
    set(v):
        kind = v
        update_minimum_size()
        queue_redraw()
@export var shape: Shape = Shape.THEME:
    set(v):
        shape = v
        queue_redraw()
## Auto puts switches on the right and check boxes and radios on the left.
@export var indicator_side: IndicatorSide = IndicatorSide.AUTO:
    set(v):
        indicator_side = v
        queue_redraw()
@export var animate: bool = true

var _t: float = 0.0:
    set(v):
        _t = v
        queue_redraw()
var _tween: Tween = null
var _kbd := false


func _init() -> void:
    toggle_mode = true
    toggled.connect(_on_toggled)
    _t = 1.0 if button_pressed else 0.0


func _on_toggled(on: bool) -> void:
    var target := 1.0 if on else 0.0
    if _tween != null:
        _tween.kill()
        _tween = null
    if animate and is_inside_tree() and not Engine.is_editor_hint():
        _tween = create_tween()
        _tween.tween_property(self, "_t", target, 0.14).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
    else:
        _t = target


# ── Metrics ─────────────────────────────────────────────────────────────────
func _shape_index() -> int:
    match shape:
        Shape.SQUARE:
            return 0
        Shape.SOFT:
            return 1
        Shape.ROUND:
            return 2
    return BSTokens.toggle_shape


func _ind_size() -> Vector2:
    var h := float(BSTokens.check_px())
    if kind == Kind.SWITCH:
        h += 2.0
        return Vector2(h * 2.0, h)
    return Vector2(h, h)


func _side_right() -> bool:
    if indicator_side == IndicatorSide.AUTO:
        return kind == Kind.SWITCH
    return indicator_side == IndicatorSide.RIGHT


func _get_minimum_size() -> Vector2:
    var fs := BSTokens.font_size()
    var font := BSTokens.font_ui()
    var tw := BSTokens.text_width(font, text, fs)
    var block_h := font.get_height(fs)
    if not description.is_empty():
        var cs := BSTokens.caption_size()
        tw = maxf(tw, BSTokens.text_width(font, description, cs))
        block_h += font.get_height(cs) + 2.0
    var ind := _ind_size()
    var w := tw + ind.x + BSTokens.s(12) + 4.0
    var h := maxf(float(BSTokens.row_h()), block_h + BSTokens.gap() * 2.0)
    return Vector2(ceilf(w), ceilf(h))


# ── Drawing ─────────────────────────────────────────────────────────────────
func _dim(c: Color) -> Color:
    return c.lerp(BSTokens.PANEL, 0.6)


func _sb(bg: Color, border: Color, bw: int, radius: float) -> StyleBoxFlat:
    var b := BSTheme.box(bg, border, bw)
    b.set_corner_radius_all(roundi(radius))
    b.anti_aliasing = radius > 0.5
    return b


func _draw() -> void:
    var w := size.x
    var h := size.y
    var ind := _ind_size()
    var right := _side_right()
    var gap := float(BSTokens.s(12))

    if is_hovered() and not disabled:
        draw_rect(Rect2(0.0, 0.0, w, h), BSTokens.HOVER_TINT)

    var ix := (w - ind.x - 2.0) if right else 2.0
    var iy := roundf((h - ind.y) * 0.5)
    _draw_indicator(Rect2(ix, iy, ind.x, ind.y))

    var tx := 2.0 if right else ind.x + gap + 2.0
    var tw := w - ind.x - gap - 4.0
    var fs := BSTokens.font_size()
    var font := BSTokens.font_ui()
    var col := BSTokens.TEXT_OFF if disabled else BSTokens.TEXT
    if description.is_empty():
        BSTokens.draw_text(self, text, font, fs, Rect2(tx, 0.0, tw, h), col)
    else:
        var cs := BSTokens.caption_size()
        var th := font.get_height(fs)
        var dh := font.get_height(cs)
        var top := roundf((h - th - dh - 2.0) * 0.5)
        BSTokens.draw_text(self, text, font, fs, Rect2(tx, top, tw, th), col)
        BSTokens.draw_text(self, description, font, cs, Rect2(tx, top + th + 2.0, tw, dh), BSTokens.TEXT_OFF if disabled else BSTokens.TEXT_FAINT)

    if has_focus() and _kbd:
        BSTokens.draw_border(self, Rect2(0.0, 0.0, w, h), BSTokens.accent_hi())


func _draw_indicator(r: Rect2) -> void:
    var acc := BSTokens.accent
    var edge := BSTokens.TEXT_FAINT.lerp(acc, _t)
    var fill := BSTokens.FIELD.lerp(acc, _t)
    var mark := BSTokens.TEXT_DIM.lerp(BSTokens.on_accent(), _t)
    if disabled:
        edge = _dim(edge)
        fill = _dim(fill)
        mark = _dim(mark)
    var sh := _shape_index()

    match kind:
        Kind.SWITCH:
            var rt := BSIcons.shape_radius(sh, r.size.x, r.size.y)
            draw_style_box(_sb(fill, edge, 1, rt), r)
            var m := float(maxi(3, roundi(r.size.y * 0.2)))
            var k := r.size.y - m * 2.0
            var kx := lerpf(r.position.x + m, r.end.x - m - k, _t)
            var kr := BSIcons.shape_radius(sh, k, k)
            draw_style_box(_sb(mark, Color(0, 0, 0, 0), 0, kr), Rect2(kx, r.position.y + m, k, k))
        Kind.CHECK:
            var rc := BSIcons.shape_radius(sh, r.size.x, r.size.y)
            draw_style_box(_sb(fill, edge, 1, rc), r)
            if _t > 0.02:
                var u := r.size.x
                var o := r.position
                var pts := PackedVector2Array([o + Vector2(u * 0.25, u * 0.52), o + Vector2(u * 0.43, u * 0.70), o + Vector2(u * 0.76, u * 0.30)])
                var ck := BSTokens.on_accent()
                if disabled:
                    ck = _dim(ck)
                draw_polyline(pts, Color(ck, _t), maxf(1.6, u * 0.11), true)
        Kind.RADIO:
            var rr := r.size.x * 0.5
            if shape != Shape.THEME:
                rr = BSIcons.shape_radius(sh, r.size.x, r.size.y)
            draw_style_box(_sb(fill, edge, 1, rr), r)
            var d := r.size.x * 0.38 * _t
            if d > 0.5:
                var dot := BSTokens.on_accent()
                if disabled:
                    dot = _dim(dot)
                var dr := Rect2(r.get_center() - Vector2(d, d) * 0.5, Vector2(d, d))
                draw_style_box(_sb(dot, Color(0, 0, 0, 0), 0, d * 0.5 if rr > r.size.x * 0.3 else rr * 0.4), dr)


func _notification(what: int) -> void:
    match what:
        NOTIFICATION_THEME_CHANGED:
            update_minimum_size()
            queue_redraw()
        NOTIFICATION_RESIZED, NOTIFICATION_MOUSE_ENTER, NOTIFICATION_MOUSE_EXIT, NOTIFICATION_FOCUS_EXIT:
            _kbd = _kbd and what != NOTIFICATION_FOCUS_EXIT
            queue_redraw()
        NOTIFICATION_FOCUS_ENTER:
            _kbd = not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
            queue_redraw()
