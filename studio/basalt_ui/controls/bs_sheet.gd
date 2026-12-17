@tool
@icon("res://basalt_ui/icons/bs_sheet.svg")
class_name BSSheet
extends Container
## Bottom sheet: a panel that slides up from the bottom edge over a dimmed
## screen. Drag its handle down to dismiss, tap outside it, or press Back on
## Android.
##
## Set it up as a full-screen overlay (Layout > Full Rect) near the end of your
## scene tree so it draws on top, and put ONE child inside, usually a
## VBoxContainer. The sheet sizes itself to that child, up to
## [member max_height] of the screen.
##
##     $Sheet.open()
##     $Sheet.close()

signal opened
signal closed

@export var title: String = "":
    set(v):
        title = v
        queue_sort()
        queue_redraw()
@export var show_handle: bool = true:
    set(v):
        show_handle = v
        queue_sort()
        queue_redraw()
@export var dismiss_on_scrim: bool = true
@export var open_on_ready: bool = false
## Largest share of the screen height the sheet may take.
@export_range(0.2, 1.0, 0.05) var max_height: float = 0.85:
    set(v):
        max_height = v
        queue_sort()
## Widest the sheet gets, in pixels. 0 means full width. On a tablet this keeps
## the sheet from stretching across the whole screen.
@export var max_width: int = 640:
    set(v):
        max_width = v
        queue_sort()

var _t: float = 0.0:
    set(v):
        _t = v
        queue_sort()
        queue_redraw()
var _drag_dy: float = 0.0:
    set(v):
        _drag_dy = v
        queue_sort()
        queue_redraw()
var _dragging := false
var _press_y := 0.0
var _scrim_press := false
var _tween: Tween = null


func _init() -> void:
    mouse_filter = Control.MOUSE_FILTER_STOP


func _ready() -> void:
    if Engine.is_editor_hint():
        _t = 1.0
        return
    _t = 1.0 if open_on_ready else 0.0
    visible = open_on_ready


func _get_minimum_size() -> Vector2:
    return Vector2.ZERO


# ── Open and close ──────────────────────────────────────────────────────────
func is_open() -> bool:
    return visible and _t > 0.5


func open() -> void:
    _kill_tween()
    visible = true
    _drag_dy = 0.0
    _tween = create_tween()
    _tween.tween_property(self, "_t", 1.0, 0.24).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
    _tween.tween_callback(opened.emit)


func close() -> void:
    if not visible:
        return
    _kill_tween()
    _tween = create_tween()
    _tween.tween_property(self, "_t", 0.0, 0.2).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN)
    _tween.tween_callback(_finish_close)


func _finish_close() -> void:
    visible = false
    _drag_dy = 0.0
    _dragging = false
    closed.emit()


func _kill_tween() -> void:
    if _tween != null:
        _tween.kill()
        _tween = null


# ── Geometry ────────────────────────────────────────────────────────────────
func _pad() -> float:
    return float(BSTokens.pad() + 4)


func _head_h() -> float:
    var hh := 0.0
    if show_handle:
        hh += float(BSTokens.gap()) * 3.0 + 4.0
    if not title.is_empty():
        hh += float(BSTokens.row_h()) * 0.9
    elif not show_handle:
        hh += _pad() * 0.5
    return hh


func _content_min_h() -> float:
    var m := 0.0
    for c in get_children():
        if c is Control and (c as Control).visible:
            m = maxf(m, (c as Control).get_combined_minimum_size().y)
    return m


## Where the sheet sits when fully open.
func _open_rect() -> Rect2:
    var w := size.x
    if max_width > 0:
        w = minf(w, float(BSTokens.s(max_width)))
    var h := minf(_content_min_h() + _head_h() + _pad(), size.y * max_height)
    if Engine.is_editor_hint():
        h = maxf(h, float(BSTokens.row_h()) * 3.0)
    return Rect2(roundf((size.x - w) * 0.5), size.y - h, w, h)


## Where it is now, given the slide animation and any finger drag.
func _current_rect() -> Rect2:
    var r := _open_rect()
    r.position.y += r.size.y * (1.0 - _t) + maxf(_drag_dy, 0.0)
    return r


func _content_rect(r: Rect2) -> Rect2:
    var p := _pad()
    return Rect2(r.position.x + p, r.position.y + _head_h(), r.size.x - p * 2.0, maxf(r.size.y - _head_h() - p, 0.0))


func _notification(what: int) -> void:
    match what:
        NOTIFICATION_SORT_CHILDREN:
            var cr := _content_rect(_current_rect())
            for c in get_children():
                if c is Control:
                    fit_child_in_rect(c as Control, cr)
        NOTIFICATION_RESIZED:
            queue_sort()
            queue_redraw()
        NOTIFICATION_THEME_CHANGED:
            queue_sort()
            queue_redraw()
        NOTIFICATION_WM_GO_BACK_REQUEST:
            if not Engine.is_editor_hint() and is_open():
                close()


# ── Drawing ─────────────────────────────────────────────────────────────────
func _draw() -> void:
    if not Engine.is_editor_hint():
        var fade := 1.0 - clampf(_drag_dy / maxf(_open_rect().size.y, 1.0), 0.0, 1.0)
        draw_rect(Rect2(Vector2.ZERO, size), Color(0.0, 0.0, 0.0, 0.58 * _t * fade))
    var r := _current_rect()
    draw_rect(r, BSTokens.CONTROL_LO)
    # Top and side hairlines. The bottom runs off the screen.
    draw_rect(Rect2(r.position.x, r.position.y, r.size.x, 1.0), BSTokens.LINE_HOVER)
    if r.size.x < size.x - 1.0:
        draw_rect(Rect2(r.position.x, r.position.y, 1.0, r.size.y), BSTokens.LINE_HOVER)
        draw_rect(Rect2(r.end.x - 1.0, r.position.y, 1.0, r.size.y), BSTokens.LINE_HOVER)

    var y := r.position.y
    if show_handle:
        var hw := float(BSTokens.s(36))
        var hy := y + float(BSTokens.gap()) * 1.5
        draw_rect(Rect2(roundf(r.position.x + (r.size.x - hw) * 0.5), roundf(hy), hw, 4.0), BSTokens.TEXT_FAINT if _dragging else BSTokens.LINE_HOVER)
        y += float(BSTokens.gap()) * 3.0 + 4.0
    if not title.is_empty():
        var th := float(BSTokens.row_h()) * 0.9
        BSTokens.draw_text(self, title, BSTokens.font_bold(), BSTokens.font_size() + 1, Rect2(r.position.x + _pad(), y, r.size.x - _pad() * 2.0, th), BSTokens.TEXT)
        draw_rect(Rect2(r.position.x, y + th - 1.0, r.size.x, 1.0), BSTokens.LINE)


# ── Input ───────────────────────────────────────────────────────────────────
func _gui_input(event: InputEvent) -> void:
    if Engine.is_editor_hint():
        return
    if event is InputEventMouseButton:
        var mb := event as InputEventMouseButton
        if mb.button_index != MOUSE_BUTTON_LEFT:
            return
        var r := _current_rect()
        if mb.pressed:
            if r.has_point(mb.position):
                if mb.position.y < r.position.y + _head_h():
                    _dragging = true
                    _press_y = mb.position.y
                    _drag_dy = 0.0
            else:
                _scrim_press = true
        else:
            if _dragging:
                _dragging = false
                var limit := r.size.y * 0.3
                if _drag_dy > limit:
                    close()
                else:
                    _kill_tween()
                    _tween = create_tween()
                    _tween.tween_property(self, "_drag_dy", 0.0, 0.16).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
            elif _scrim_press:
                _scrim_press = false
                if dismiss_on_scrim and not r.has_point(mb.position):
                    close()
        accept_event()
    elif event is InputEventMouseMotion and _dragging:
        _drag_dy = maxf((event as InputEventMouseMotion).position.y - _press_y, 0.0)
        queue_sort()
        queue_redraw()
        accept_event()
    elif event is InputEventScreenDrag and _dragging:
        accept_event()
