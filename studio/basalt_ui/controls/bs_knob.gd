@tool
@icon("res://basalt_ui/icons/bs_knob.svg")
class_name BSKnob
extends Control
## Rotary control for tools, audio and creative apps. Drag sideways to turn
## it; double-tap to reset to [member default_value]. Vertical drags are left
## to a parent ScrollContainer.
##
## GAUGE mode is the same ring made read-only, with the value in the middle:
## for progress, battery, load.
##
## Setting [member value] from code does not emit [signal value_changed].

signal value_changed(value: float)

enum Mode { KNOB, GAUGE }

@export var label: String = "Gain":
    set(v):
        label = v
        update_minimum_size()
        queue_redraw()
@export var mode: Mode = Mode.KNOB:
    set(v):
        mode = v
        queue_redraw()
@export var suffix: String = "":
    set(v):
        suffix = v
        queue_redraw()
@export var editable: bool = true:
    set(v):
        editable = v
        queue_redraw()
## Ring size in pixels. 0 picks a size for the current density.
@export var diameter: int = 0:
    set(v):
        diameter = v
        update_minimum_size()
        queue_redraw()
## Arc grows from the middle of the range, for values that go both ways.
@export var bipolar: bool = false:
    set(v):
        bipolar = v
        queue_redraw()

@export_group("Range")
@export var min_value: float = 0.0:
    set(v):
        min_value = v
        set_value(value)
        queue_redraw()
@export var max_value: float = 1.0:
    set(v):
        max_value = v
        set_value(value)
        queue_redraw()
@export var step: float = 0.01:
    set(v):
        step = v
        set_value(value)
@export var default_value: float = 0.5
@export var value: float = 0.5:
    set = set_value

const _A0 := 2.356194490192345   # 135 degrees
const _SWEEP := 4.71238898038469 # 270 degrees

var _drag := false
var _pending := false
var _press := Vector2.ZERO
var _last_x := 0.0
var _acc := 0.0
var _hover := false


func _init() -> void:
    focus_mode = Control.FOCUS_ALL
    mouse_default_cursor_shape = Control.CURSOR_HSIZE


func set_value(v: float) -> void:
    var nv := clampf(v, minf(min_value, max_value), maxf(min_value, max_value))
    if step > 0.0:
        nv = clampf(snappedf(nv - min_value, step) + min_value, minf(min_value, max_value), maxf(min_value, max_value))
    if not is_equal_approx(nv, value):
        value = nv
        queue_redraw()


func _commit(v: float) -> void:
    var before := value
    set_value(v)
    if not is_equal_approx(before, value):
        value_changed.emit(value)


func _ratio() -> float:
    var span := max_value - min_value
    return 0.0 if is_zero_approx(span) else clampf((value - min_value) / span, 0.0, 1.0)


func _dia() -> float:
    return float(diameter) if diameter > 0 else float(BSTokens.pick(52, 60, 76))


func _decimals() -> int:
    return step_decimals(step) if step > 0.0 else 2


func _fmt() -> String:
    var v := value
    if is_zero_approx(v):
        v = 0.0
    return String.num(v, _decimals()) + suffix


func _get_minimum_size() -> Vector2:
    var d := _dia()
    var lw := BSTokens.text_width(BSTokens.font_ui(), label, BSTokens.caption_size())
    var h := d + 4.0
    if mode == Mode.KNOB and not label.is_empty():
        h += BSTokens.gap() + BSTokens.font_ui().get_height(BSTokens.caption_size())
    return Vector2(maxf(d + 4.0, lw), ceilf(h))


# ── Drawing ─────────────────────────────────────────────────────────────────
func _draw() -> void:
    var d := _dia()
    var c := Vector2(size.x * 0.5, d * 0.5 + 2.0)
    var thick := maxf(3.0, d * 0.075)
    var r := d * 0.5 - thick * 0.5 - 1.0
    var live := editable and mode == Mode.KNOB
    var active := _drag or has_focus() or (_hover and live)

    var track := BSTokens.LINE_STRONG
    var arc := BSTokens.accent_hi() if active else BSTokens.accent
    if not editable:
        arc = BSTokens.TEXT_FAINT
    draw_arc(c, r, _A0, _A0 + _SWEEP, 64, track, thick, true)

    var t := _ratio()
    var a_from := _A0
    var a_to := _A0 + _SWEEP * t
    if bipolar:
        var mid := _A0 + _SWEEP * 0.5
        a_from = minf(mid, a_to)
        a_to = maxf(mid, a_to)
    if a_to - a_from > 0.001:
        draw_arc(c, r, a_from, a_to, maxi(8, int((a_to - a_from) * 14.0)), arc, thick, true)

    if mode == Mode.KNOB:
        # Body and a single pointer line. No bevel, no shading.
        var body_r := r - thick - 3.0
        var body := StyleBoxFlat.new()
        body.bg_color = BSTokens.CONTROL_HI if active else BSTokens.CONTROL
        body.border_color = BSTokens.LINE_HOVER if active else BSTokens.LINE_STRONG
        body.set_border_width_all(1)
        body.set_corner_radius_all(roundi(body_r))
        body.anti_aliasing = true
        draw_style_box(body, Rect2(c - Vector2(body_r, body_r), Vector2(body_r, body_r) * 2.0))
        var ang := _A0 + _SWEEP * t
        var dir := Vector2(cos(ang), sin(ang))
        draw_line(c + dir * body_r * 0.38, c + dir * (body_r - 3.0), BSTokens.TEXT_HI if editable else BSTokens.TEXT_FAINT, maxf(2.0, d * 0.045), true)
        var cap := label
        var col := BSTokens.TEXT_DIM
        if _drag:
            cap = _fmt()
            col = BSTokens.TEXT_HI
        if not editable:
            col = BSTokens.TEXT_OFF
        BSTokens.draw_text(self, cap, BSTokens.font_num() if _drag else BSTokens.font_ui(), BSTokens.caption_size(), Rect2(0.0, d + 4.0 + BSTokens.gap() * 0.5, size.x, size.y - d - 4.0), col, HORIZONTAL_ALIGNMENT_CENTER)
    else:
        var fs := BSTokens.font_size() + 2
        BSTokens.draw_text(self, _fmt(), BSTokens.font_num(), fs, Rect2(c.x - r, c.y - r, r * 2.0, r * 2.0), BSTokens.TEXT, HORIZONTAL_ALIGNMENT_CENTER)


# ── Input ───────────────────────────────────────────────────────────────────
func _gui_input(event: InputEvent) -> void:
    if not editable or mode == Mode.GAUGE:
        return
    if event is InputEventMouseButton:
        var mb := event as InputEventMouseButton
        if mb.button_index != MOUSE_BUTTON_LEFT:
            return
        if mb.pressed:
            if mb.double_click:
                _commit(default_value)
                return
            get_viewport().gui_release_focus()
            _pending = true
            _drag = false
            _press = mb.position
            _last_x = mb.position.x
            _acc = value
        else:
            _pending = false
            _drag = false
            if mb.device == InputEvent.DEVICE_ID_EMULATION:
                _hover = false
            queue_redraw()
        accept_event()
    elif event is InputEventMouseMotion:
        var mm := event as InputEventMouseMotion
        if _pending or _drag:
            _on_drag(mm.position)
            accept_event()
    elif event is InputEventScreenDrag:
        if _drag:
            accept_event()
    elif event.is_action_pressed(&"ui_left", true):
        _commit(value - _key_step())
        accept_event()
    elif event.is_action_pressed(&"ui_right", true):
        _commit(value + _key_step())
        accept_event()


func _key_step() -> float:
    return step if step > 0.0 else (max_value - min_value) / 100.0


func _on_drag(p: Vector2) -> void:
    if _pending:
        var d := p - _press
        if d.length() < float(BSTokens.s(8)):
            return
        _pending = false
        if absf(d.y) > absf(d.x):
            return
        _drag = true
        _last_x = p.x
    if not _drag:
        return
    var span := absf(max_value - min_value)
    var per_px := span / float(BSTokens.s(180))
    _acc = clampf(_acc + (p.x - _last_x) * per_px, minf(min_value, max_value), maxf(min_value, max_value))
    _last_x = p.x
    _commit(_acc)
    queue_redraw()


func _notification(what: int) -> void:
    match what:
        NOTIFICATION_THEME_CHANGED:
            update_minimum_size()
            queue_redraw()
        NOTIFICATION_RESIZED, NOTIFICATION_FOCUS_ENTER, NOTIFICATION_FOCUS_EXIT:
            queue_redraw()
        NOTIFICATION_MOUSE_ENTER:
            _hover = true
            queue_redraw()
        NOTIFICATION_MOUSE_EXIT:
            _hover = false
            queue_redraw()
