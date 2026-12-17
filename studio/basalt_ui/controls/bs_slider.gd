@tool
@icon("res://basalt_ui/icons/bs_slider.svg")
class_name BSSlider
extends Control
## Field slider, in the manner of Blender's number fields, rebuilt for fingers.
##
## SLIDER mode  a well with a fill that shows where the value sits in its
##              range, closed by a 2 px marker at the exact value.
## FIELD mode   no fill; stepper zones at both ends, for unbounded numbers.
##
## Touch behaviour
##  - Drag sideways to scrub. A bubble above the field shows the value, since
##    your finger is covering the field itself.
##  - While scrubbing, slide your finger further up or down than 1.6 rows from
##    where you started and sensitivity drops to 10%.
##  - A tap (no drag) opens the field for typing. Maths works: "1.5*2".
##  - Dragging mostly up or down is handed back to a parent ScrollContainer.
##
## Setting [member value] from code never emits [signal value_changed]; only
## the user does.

signal value_changed(value: float)
signal drag_started
signal drag_ended

enum Mode { SLIDER, FIELD }
enum _State { IDLE, PENDING, SCRUB, CANCELLED }

@export var label: String = "":
    set(v):
        label = v
        queue_redraw()
@export var mode: Mode = Mode.SLIDER:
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
        mouse_default_cursor_shape = Control.CURSOR_HSIZE if v else Control.CURSOR_ARROW
        queue_redraw()

@export_group("Range")
@export var min_value: float = 0.0:
    set(v):
        min_value = v
        _range_changed()
@export var max_value: float = 1.0:
    set(v):
        max_value = v
        _range_changed()
## Snap increment. 0 means continuous.
@export var step: float = 0.01:
    set(v):
        step = v
        _range_changed()
## Digits after the point. -1 derives it from [member step].
@export var decimals: int = -1:
    set(v):
        decimals = v
        queue_redraw()
@export var value: float = 0.0:
    set = set_value
## In SLIDER mode, fill outward from zero when the range spans it.
@export var fill_from_zero: bool = false:
    set(v):
        fill_from_zero = v
        queue_redraw()
## Multiplier on drag speed.
@export var drag_sensitivity: float = 1.0

var _state: _State = _State.IDLE
var _hover := false
var _zone := 0           # -1 left stepper, 0 body, 1 right stepper
var _hover_zone := 0
var _press_pos := Vector2.ZERO
var _last_x := 0.0
var _acc := 0.0
var _fine := false
var _editor: LineEdit = null
var _cancel_edit := false


func _init() -> void:
    focus_mode = Control.FOCUS_ALL
    mouse_default_cursor_shape = Control.CURSOR_HSIZE


func _get_minimum_size() -> Vector2:
    return Vector2(BSTokens.s(88), BSTokens.row_h())


# ── Value ───────────────────────────────────────────────────────────────────
func set_value(v: float) -> void:
    var nv := _sanitize(v)
    if not is_equal_approx(nv, value):
        value = nv
        queue_redraw()


func _range_changed() -> void:
    set_value(value)
    queue_redraw()


func _sanitize(v: float) -> float:
    if step > 0.0:
        v = snappedf(v - min_value, step) + min_value
    return clampf(v, minf(min_value, max_value), maxf(min_value, max_value))


func _commit(v: float) -> void:
    var nv := _sanitize(v)
    if is_equal_approx(nv, value):
        return
    set_value(nv)
    value_changed.emit(value)


func _ratio(v: float) -> float:
    var span := max_value - min_value
    if is_zero_approx(span):
        return 0.0
    return clampf((v - min_value) / span, 0.0, 1.0)


func _decimals() -> int:
    if decimals >= 0:
        return decimals
    return step_decimals(step) if step > 0.0 else 2


func _fmt(v: float) -> String:
    if is_zero_approx(v):
        v = 0.0
    return String.num(v, _decimals()) + suffix


func _step_by(dir: int) -> void:
    var s := step if step > 0.0 else (max_value - min_value) / 100.0
    _commit(value + dir * s)


# ── Drawing ─────────────────────────────────────────────────────────────────
func _draw() -> void:
    var w := size.x
    var h := size.y
    var scrubbing := _state == _State.SCRUB
    var active := scrubbing or _editor != null
    var inner := Rect2(1.0, 1.0, w - 2.0, h - 2.0)

    draw_rect(Rect2(0.0, 0.0, w, h), BSTokens.FIELD)
    if mode == Mode.SLIDER:
        _draw_fill(inner, active)

    var edge := BSTokens.LINE_STRONG
    if not editable:
        edge = BSTokens.LINE
    elif active or has_focus():
        edge = BSTokens.accent
    elif _hover:
        edge = BSTokens.LINE_HOVER
    BSTokens.draw_border(self, Rect2(0.0, 0.0, w, h), edge)

    var pad := float(BSTokens.pad())
    var left := pad
    var right := w - pad
    if mode == Mode.FIELD:
        var aw := _arrow_w()
        _draw_stepper(Rect2(1.0, 1.0, aw - 1.0, h - 2.0), -1)
        _draw_stepper(Rect2(w - aw, 1.0, aw - 1.0, h - 2.0), 1)
        draw_rect(Rect2(aw, 1.0, 1.0, h - 2.0), BSTokens.LINE)
        draw_rect(Rect2(w - aw - 1.0, 1.0, 1.0, h - 2.0), BSTokens.LINE)
        left = aw + pad * 0.6
        right = w - aw - pad * 0.6

    var fs := BSTokens.font_size()
    var col_label := BSTokens.TEXT_DIM
    var col_value := BSTokens.TEXT
    if not editable:
        col_label = BSTokens.TEXT_OFF
        col_value = BSTokens.TEXT_OFF
    elif active:
        col_label = BSTokens.TEXT

    var vtxt := _fmt(value)
    var num := BSTokens.font_num()
    var vw := minf(BSTokens.text_width(num, vtxt, fs), maxf(right - left, 0.0))
    BSTokens.draw_text(self, vtxt, num, fs, Rect2(right - vw, 0.0, vw + 1.0, h), col_value, HORIZONTAL_ALIGNMENT_RIGHT)
    if not label.is_empty():
        var lw := maxf(0.0, right - vw - BSTokens.gap() * 2.0 - left)
        BSTokens.draw_text(self, label, BSTokens.font_ui(), fs, Rect2(left, 0.0, lw, h), col_label)

    if scrubbing:
        _draw_bubble()


func _draw_fill(inner: Rect2, active: bool) -> void:
    if max_value <= min_value:
        return
    var origin := min_value
    if fill_from_zero and min_value < 0.0 and max_value > 0.0:
        origin = 0.0
    var xa := inner.position.x + roundf(inner.size.x * _ratio(origin))
    var xb := inner.position.x + roundf(inner.size.x * _ratio(value))
    var x0 := minf(xa, xb)
    var x1 := maxf(xa, xb)

    var fill := BSTokens.accent_dim()
    var cap := BSTokens.accent
    if not editable:
        fill = BSTokens.CONTROL
        cap = BSTokens.TEXT_FAINT
    elif active:
        fill = fill.lerp(BSTokens.accent, 0.25)
        cap = BSTokens.accent_hi()
    elif _hover:
        cap = BSTokens.accent_hi()

    if x1 > x0:
        draw_rect(Rect2(x0, inner.position.y, x1 - x0, inner.size.y), fill)
    var mx := xb - 2.0 if xb >= xa else xb
    mx = clampf(mx, inner.position.x, inner.end.x - 2.0)
    draw_rect(Rect2(mx, inner.position.y, 2.0, inner.size.y), cap)


func _arrow_w() -> float:
    return minf(float(BSTokens.row_h()), size.x * 0.28)


func _draw_stepper(r: Rect2, dir: int) -> void:
    var pressed := _state == _State.PENDING and _zone == dir
    var bg := BSTokens.CONTROL_LO
    var fg := BSTokens.TEXT_DIM
    if not editable:
        fg = BSTokens.TEXT_OFF
    elif pressed:
        bg = BSTokens.accent
        fg = BSTokens.on_accent()
    elif _hover and _hover_zone == dir:
        bg = BSTokens.CONTROL_HI
        fg = BSTokens.TEXT
    draw_rect(r, bg)
    var c := r.get_center()
    var a := float(BSTokens.icon_px()) * 0.24
    var d := float(-dir)
    var pts := PackedVector2Array([
        Vector2(c.x + d * a * 0.5, c.y - a),
        Vector2(c.x - d * a * 0.5, c.y),
        Vector2(c.x + d * a * 0.5, c.y + a),
    ])
    draw_polyline(pts, fg, maxf(1.5, BSTokens.s(1.6)), true)


func _draw_bubble() -> void:
    var txt := _fmt(value)
    var fs := BSTokens.font_size() + 4
    var num := BSTokens.font_num()
    var tw := BSTokens.text_width(num, txt, fs)
    var tag := "x0.1"
    var tag_w := 0.0
    if _fine:
        tag_w = BSTokens.text_width(BSTokens.font_bold(), tag, BSTokens.caption_size())
    var padx := float(BSTokens.pad()) * 1.5
    var bw := maxf(tw + padx * 2.0 + (tag_w + padx if _fine else 0.0), float(BSTokens.s(84)))
    var bh := float(BSTokens.row_h())
    var by := -bh - float(BSTokens.s(12))
    if get_global_rect().position.y + by < 4.0:
        by = size.y + float(BSTokens.s(12))
    var r := Rect2(roundf((size.x - bw) * 0.5), by, bw, bh)
    draw_rect(r, BSTokens.CONTROL_HI)
    BSTokens.draw_border(self, r, BSTokens.accent)
    var body_w := r.size.x - (tag_w + padx if _fine else 0.0)
    BSTokens.draw_text(self, txt, num, fs, Rect2(r.position.x, r.position.y, body_w, bh), BSTokens.TEXT, HORIZONTAL_ALIGNMENT_CENTER)
    if _fine:
        BSTokens.draw_text(self, tag, BSTokens.font_bold(), BSTokens.caption_size(), Rect2(r.end.x - padx - tag_w, r.position.y, tag_w + 2.0, bh), BSTokens.accent_hi(), HORIZONTAL_ALIGNMENT_RIGHT)


# ── Input ───────────────────────────────────────────────────────────────────
func _gui_input(event: InputEvent) -> void:
    if not editable:
        return
    if event is InputEventMouseButton:
        var mb := event as InputEventMouseButton
        if mb.button_index != MOUSE_BUTTON_LEFT:
            return
        if mb.pressed:
            _on_press(mb.position)
        else:
            _on_release(mb.device == InputEvent.DEVICE_ID_EMULATION)
        accept_event()
    elif event is InputEventMouseMotion:
        var mm := event as InputEventMouseMotion
        if _state == _State.PENDING or _state == _State.SCRUB:
            _on_drag(mm.position)
            accept_event()
        else:
            var z := _zone_at(mm.position)
            if z != _hover_zone:
                _hover_zone = z
                queue_redraw()
    elif event is InputEventScreenDrag:
        # Keep a parent ScrollContainer from also scrolling while we scrub.
        if _state == _State.SCRUB:
            accept_event()
    elif event.is_action_pressed(&"ui_left", true):
        _step_by(-1)
        accept_event()
    elif event.is_action_pressed(&"ui_right", true):
        _step_by(1)
        accept_event()
    elif event.is_action_pressed(&"ui_accept"):
        _begin_edit()
        accept_event()


func _zone_at(p: Vector2) -> int:
    if mode != Mode.FIELD:
        return 0
    var aw := _arrow_w()
    if p.x < aw:
        return -1
    if p.x > size.x - aw:
        return 1
    return 0


func _on_press(p: Vector2) -> void:
    if _editor != null:
        return
    # Releasing focus elsewhere commits any text field that is still open.
    get_viewport().gui_release_focus()
    _press_pos = p
    _last_x = p.x
    _zone = _zone_at(p)
    _acc = value
    _fine = false
    _state = _State.PENDING
    queue_redraw()


func _on_drag(p: Vector2) -> void:
    var d := p - _press_pos
    if _state == _State.PENDING:
        if d.length() < float(BSTokens.s(8)):
            return
        if _zone != 0 or absf(d.y) > absf(d.x):
            _state = _State.CANCELLED
            queue_redraw()
            return
        _state = _State.SCRUB
        _last_x = p.x
        _update_z()
        drag_started.emit()
    var dx := p.x - _last_x
    _last_x = p.x
    _fine = absf(p.y - _press_pos.y) > float(BSTokens.row_h()) * 1.6
    _acc = clampf(_acc + dx * _per_pixel() * (0.1 if _fine else 1.0), minf(min_value, max_value), maxf(min_value, max_value))
    _commit(_acc)
    queue_redraw()


func _per_pixel() -> float:
    if mode == Mode.FIELD:
        var per_step := step if step > 0.0 else 0.01
        return per_step / 6.0 * drag_sensitivity
    var span := absf(max_value - min_value)
    return span / maxf(size.x - 2.0, 1.0) * drag_sensitivity


func _on_release(from_touch: bool) -> void:
    var st := _state
    _state = _State.IDLE
    if from_touch:
        _hover = false
        _hover_zone = 0
    if st == _State.SCRUB:
        _fine = false
        drag_ended.emit()
    elif st == _State.PENDING:
        match _zone:
            -1:
                _step_by(-1)
            1:
                _step_by(1)
            _:
                _begin_edit()
    _update_z()
    queue_redraw()


# ── Typing a value ──────────────────────────────────────────────────────────
func _begin_edit() -> void:
    if _editor != null or not editable:
        return
    _cancel_edit = false
    var ed := LineEdit.new()
    ed.text = String.num(value, _decimals())
    ed.alignment = HORIZONTAL_ALIGNMENT_RIGHT
    ed.select_all_on_focus = true
    ed.context_menu_enabled = false
    ed.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER_DECIMAL if min_value >= 0.0 else LineEdit.KEYBOARD_TYPE_DEFAULT
    ed.add_theme_font_override("font", BSTokens.font_num())
    ed.add_theme_font_size_override("font_size", BSTokens.font_size())
    var mx := BSTokens.pad()
    var live := BSTheme.box(BSTokens.FIELD, BSTokens.accent, 1, mx, 0)
    ed.add_theme_stylebox_override("normal", live)
    ed.add_theme_stylebox_override("focus", live)
    ed.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    add_child(ed, false, Node.INTERNAL_MODE_BACK)
    ed.text_submitted.connect(_on_editor_submitted)
    ed.focus_exited.connect(_on_editor_focus_lost)
    ed.gui_input.connect(_on_editor_gui_input)
    _editor = ed
    ed.grab_focus()
    ed.select_all.call_deferred()
    _update_z()
    queue_redraw()


func _on_editor_submitted(_text: String) -> void:
    _finish_edit(true)


func _on_editor_focus_lost() -> void:
    _finish_edit(not _cancel_edit)


func _on_editor_gui_input(e: InputEvent) -> void:
    if e.is_action_pressed(&"ui_cancel"):
        _cancel_edit = true
        get_viewport().set_input_as_handled()
        _finish_edit(false)


func _finish_edit(apply: bool) -> void:
    if _editor == null:
        return
    var ed := _editor
    _editor = null
    var txt := ed.text
    ed.queue_free()
    if apply:
        _apply_text(txt)
    _update_z()
    queue_redraw()


func _apply_text(txt: String) -> void:
    txt = txt.strip_edges().replace(",", ".")
    var sfx := suffix.strip_edges()
    if not sfx.is_empty() and txt.ends_with(sfx):
        txt = txt.trim_suffix(sfx).strip_edges()
    if txt.is_empty():
        return
    var ex := Expression.new()
    if ex.parse(txt) != OK:
        return
    var r: Variant = ex.execute([], null, false)
    if ex.has_execute_failed():
        return
    if typeof(r) == TYPE_FLOAT or typeof(r) == TYPE_INT:
        _commit(float(r))


# ── Misc ────────────────────────────────────────────────────────────────────
## Raises the field above its neighbours while it is hovered, focused or being
## scrubbed, so its accent outline is never covered by an adjacent field.
func _update_z() -> void:
    if Engine.is_editor_hint():
        return
    if _state == _State.SCRUB or _editor != null:
        z_index = 100
    elif _hover or has_focus():
        z_index = 2
    else:
        z_index = 0


func _notification(what: int) -> void:
    match what:
        NOTIFICATION_THEME_CHANGED:
            update_minimum_size()
            queue_redraw()
        NOTIFICATION_RESIZED:
            queue_redraw()
        NOTIFICATION_MOUSE_ENTER:
            _hover = true
            _update_z()
            queue_redraw()
        NOTIFICATION_MOUSE_EXIT:
            _hover = false
            _hover_zone = 0
            _update_z()
            queue_redraw()
        NOTIFICATION_FOCUS_ENTER, NOTIFICATION_FOCUS_EXIT:
            _update_z()
            queue_redraw()
