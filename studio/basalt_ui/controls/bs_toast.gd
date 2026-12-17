class_name BSToast
extends Control
## A short message that slides up from the bottom edge and goes away by itself.
##
##     BSToast.show_message(self, "Saved Rock_Basalt.tres", BSToast.Kind.SUCCESS)
##     BSToast.show_message(self, "Layer deleted", BSToast.Kind.NEUTRAL, 4.0, "Undo")
##
## It lives on its own top-level layer, so it sits above dialogs and sheets and
## ignores whichever theme the calling screen uses; it is drawn from the
## current preset. Tap it to dismiss. If an action label is given, tapping that
## part emits [signal action_pressed].

signal action_pressed

enum Kind { NEUTRAL, SUCCESS, WARNING, DANGER, INFO }

var text: String = ""
var kind: Kind = Kind.NEUTRAL
var action_text: String = ""
var seconds: float = 2.6

var _tween: Tween = null
var _action_rect := Rect2()


## Shows a toast and returns it. Any toast already on screen is replaced.
static func show_message(context: Node, message: String, p_kind: Kind = Kind.NEUTRAL, p_seconds: float = 2.6, p_action: String = "") -> BSToast:
    var root := context.get_tree().root
    var layer := root.get_node_or_null("BSToastLayer") as CanvasLayer
    if layer == null:
        layer = CanvasLayer.new()
        layer.name = "BSToastLayer"
        layer.layer = 128
        root.add_child(layer)
    for old in layer.get_children():
        old.queue_free()
    var t := BSToast.new()
    t.text = message
    t.kind = p_kind
    t.seconds = p_seconds
    t.action_text = p_action
    layer.add_child(t)
    return t


func _init() -> void:
    mouse_filter = Control.MOUSE_FILTER_STOP
    modulate.a = 0.0


func _colour() -> Color:
    match kind:
        Kind.SUCCESS:
            return BSTokens.SUCCESS
        Kind.WARNING:
            return BSTokens.WARNING
        Kind.DANGER:
            return BSTokens.DANGER
        Kind.INFO:
            return BSTokens.INFO
    return BSTokens.accent


func _glyph() -> String:
    match kind:
        Kind.SUCCESS:
            return "check"
        Kind.WARNING:
            return "warning"
        Kind.DANGER:
            return "error"
        Kind.INFO:
            return "info"
    return "none"


func _ready() -> void:
    var vp := get_viewport_rect().size
    var pad := float(BSTokens.pad() + 4)
    var fs := BSTokens.font_size()
    var font := BSTokens.font_ui()
    var ip := float(BSTokens.icon_px())
    var w := pad * 2.0 + BSTokens.s(3) + BSTokens.text_width(font, text, fs)
    if _glyph() != "none":
        w += ip + BSTokens.gap() * 1.5
    if not action_text.is_empty():
        w += BSTokens.text_width(BSTokens.font_bold(), action_text, fs) + pad * 1.5
    w = minf(w, minf(vp.x - pad * 2.0, float(BSTokens.s(560))))
    var h := float(BSTokens.row_h()) * 1.1
    size = Vector2(ceilf(w), ceilf(h))

    var inset := _bottom_inset(vp)
    var y_final := vp.y - h - float(BSTokens.s(24)) - inset
    position = Vector2(roundf((vp.x - size.x) * 0.5), y_final + float(BSTokens.s(20)))

    _tween = create_tween()
    _tween.set_parallel(true)
    _tween.tween_property(self, "position:y", y_final, 0.2).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
    _tween.tween_property(self, "modulate:a", 1.0, 0.16)
    _tween.chain().tween_interval(maxf(seconds, 0.5))
    _tween.chain().tween_property(self, "modulate:a", 0.0, 0.2)
    _tween.chain().tween_callback(queue_free)


## Pixels of the viewport covered by the system gesture bar or navigation bar.
func _bottom_inset(vp: Vector2) -> float:
    var win := DisplayServer.window_get_size()
    if win.y <= 0:
        return 0.0
    var safe := DisplayServer.get_display_safe_area()
    var below := float(win.y) - float(safe.position.y + safe.size.y)
    return maxf(below, 0.0) * vp.y / float(win.y)


func _draw() -> void:
    var c := _colour()
    var r := Rect2(Vector2.ZERO, size)
    draw_rect(r, BSTokens.CONTROL_HI)
    BSTokens.draw_border(self, r, BSTokens.LINE_HOVER)
    var stripe := float(BSTokens.s(3))
    draw_rect(Rect2(0.0, 0.0, stripe, size.y), c)

    var pad := float(BSTokens.pad() + 4)
    var fs := BSTokens.font_size()
    var x := stripe + pad
    var ip := float(BSTokens.icon_px())
    var g := _glyph()
    if g != "none":
        var tex := BSGlyphs.texture(g, BSTokens.icon_px())
        if tex != null:
            draw_texture(tex, Vector2(x, roundf((size.y - ip) * 0.5)), c)
        x += ip + BSTokens.gap() * 1.5

    var right := size.x - pad
    _action_rect = Rect2()
    if not action_text.is_empty():
        var aw := BSTokens.text_width(BSTokens.font_bold(), action_text, fs)
        _action_rect = Rect2(right - aw - pad * 0.5, 0.0, aw + pad, size.y)
        BSTokens.draw_text(self, action_text, BSTokens.font_bold(), fs, Rect2(right - aw, 0.0, aw + 1.0, size.y), BSTokens.accent_hi(), HORIZONTAL_ALIGNMENT_RIGHT)
        right -= aw + pad
    BSTokens.draw_text(self, text, BSTokens.font_ui(), fs, Rect2(x, 0.0, maxf(right - x, 0.0), size.y), BSTokens.TEXT_HI)


func _gui_input(event: InputEvent) -> void:
    if event is InputEventMouseButton:
        var mb := event as InputEventMouseButton
        if mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
            if _action_rect.size.x > 0.0 and _action_rect.has_point(mb.position):
                action_pressed.emit()
            dismiss()
        accept_event()


func dismiss() -> void:
    if _tween != null:
        _tween.kill()
    _tween = create_tween()
    _tween.tween_property(self, "modulate:a", 0.0, 0.14)
    _tween.tween_callback(queue_free)
