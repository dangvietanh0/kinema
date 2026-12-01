@tool
@icon("res://basalt_ui/icons/bs_segmented.svg")
class_name BSSegmented
extends Control
## One-of-many selector: square segments sharing one outline, the chosen one
## filled with the accent. The choice is made on release, and only if the
## finger is still on the segment it started on, so scrolling past never
## changes it by accident.
##
## Setting [member current] from code never emits [signal selected].

signal selected(index: int)

@export var items: PackedStringArray = PackedStringArray(["Opaque", "Alpha"]):
    set(v):
        items = v
        update_minimum_size()
        queue_redraw()
@export var current: int = 0:
    set(v):
        current = v
        queue_redraw()
@export var editable: bool = true:
    set(v):
        editable = v
        queue_redraw()

## Built-in icon names, parallel to [member items] (see BSGlyphs.NAMES). Leave
## an entry empty or "none" for text only. Leave [member items] entries empty
## for icon-only segments.
@export var glyphs: PackedStringArray = PackedStringArray():
    set(v):
        glyphs = v
        update_minimum_size()
        queue_redraw()
## Icon above the label, like a bottom navigation bar.
@export var stacked: bool = false:
    set(v):
        stacked = v
        update_minimum_size()
        queue_redraw()
## Explicit row height. Zero keeps the density-derived row; a positive value
## lets a shell fit the switch into a shorter authored bar without scaling it.
@export var row_height: float = 0.0:
    set(v):
        row_height = maxf(0.0, v)
        update_minimum_size()
        queue_redraw()

## Optional selected-state colours. The sentinels keep every existing call site
## on the Basalt accent palette; a shell that wants the Kinema active surface
## sets them explicitly. `selected_underline` is drawn only when its alpha is
## positive.
@export var selected_fill: Color = Color(-1, -1, -1, -1):
    set(v):
        selected_fill = v
        queue_redraw()
@export var selected_text: Color = Color(-1, -1, -1, -1):
    set(v):
        selected_text = v
        queue_redraw()
@export var selected_underline: Color = Color(0, 0, 0, 0):
    set(v):
        selected_underline = v
        queue_redraw()
## Desktop shells may hover; touch shells keep the resting fill so a released
## segment never carries a stuck gray cell.
@export var hover_enabled: bool = true:
    set(v):
        hover_enabled = v
        if not hover_enabled:
            _hover = -1
        queue_redraw()

## Optional custom icons, parallel to [member items]. A null entry means none.
var icons: Array[Texture2D] = []

var _pressed := -1
var _hover := -1
var _press_pos := Vector2.ZERO


func _init() -> void:
    focus_mode = Control.FOCUS_ALL


func add_item(text: String, icon: Texture2D = null) -> void:
    items.append(text)
    while icons.size() < items.size() - 1:
        icons.append(null)
    icons.append(icon)
    update_minimum_size()
    queue_redraw()


func _get_minimum_size() -> Vector2:
    var row := row_height if row_height > 0.0 else float(BSTokens.row_h())
    if stacked:
        var cs := BSTokens.caption_size()
        var hh := BSTokens.icon_px() + BSTokens.font_ui().get_height(cs) + BSTokens.gap() * 3.0
        var wmax := 0.0
        for i in items.size():
            wmax = maxf(wmax, BSTokens.text_width(BSTokens.font_bold(), items[i], cs))
        return Vector2((maxf(wmax, float(BSTokens.icon_px())) + BSTokens.pad() * 2.0) * maxi(items.size(), 1), maxf(hh, row))
    var widest := 0.0
    for i in items.size():
        var wi := BSTokens.text_width(BSTokens.font_bold(), items[i], BSTokens.font_size())
        if _icon_at(i) != null:
            wi += BSTokens.icon_px() + BSTokens.gap()
        widest = maxf(widest, wi)
    return Vector2((widest + BSTokens.pad() * 2.0) * maxi(items.size(), 1), row)


func _icon_at(i: int) -> Texture2D:
    if i < icons.size() and icons[i] != null:
        return icons[i]
    if i < glyphs.size() and glyphs[i] != "" and glyphs[i] != "none":
        return BSGlyphs.texture(glyphs[i], BSTokens.icon_px())
    return null


func _seg_rect(i: int) -> Rect2:
    var n := items.size()
    var x0 := roundf(size.x * i / n)
    var x1 := roundf(size.x * (i + 1) / n)
    return Rect2(x0, 0.0, x1 - x0, size.y)


func _index_at(x: float) -> int:
    var n := items.size()
    if n == 0:
        return -1
    return clampi(int(x / maxf(size.x, 1.0) * n), 0, n - 1)


func _draw() -> void:
    var n := items.size()
    if n == 0:
        return
    var fs := BSTokens.font_size()
    draw_rect(Rect2(Vector2.ZERO, size), BSTokens.FIELD)

    for i in n:
        var r := _seg_rect(i)
        var is_sel := i == current
        var bg := BSTokens.CONTROL
        var fg := BSTokens.TEXT_DIM
        if not editable:
            bg = BSTokens.CONTROL_LO
            fg = BSTokens.TEXT_OFF
        elif is_sel:
            bg = selected_fill if selected_fill.a >= 0.0 else BSTokens.accent
            fg = selected_text if selected_text.a >= 0.0 else BSTokens.on_accent()
        elif hover_enabled and (_pressed == i or _hover == i):
            bg = BSTokens.CONTROL_HI
            fg = BSTokens.TEXT
        draw_rect(r, bg)
        _draw_content(i, r, fs, fg, is_sel)
        if is_sel and selected_underline.a > 0.0:
            draw_rect(Rect2(r.position.x, r.end.y - 2.0, r.size.x, 2.0),
                selected_underline)

    # Dividers, except where they would touch the accent block.
    for i in range(1, n):
        if i == current or i - 1 == current:
            continue
        draw_rect(Rect2(_seg_rect(i).position.x, 0.0, 1.0, size.y), BSTokens.LINE_STRONG)

    var edge := BSTokens.accent if has_focus() else BSTokens.LINE_STRONG
    BSTokens.draw_border(self, Rect2(Vector2.ZERO, size), edge)


func _draw_content(i: int, r: Rect2, fs: int, fg: Color, is_sel: bool) -> void:
    var font := BSTokens.font_bold() if is_sel else BSTokens.font_ui()
    var icon := _icon_at(i)
    if stacked:
        var cs := BSTokens.caption_size()
        var ip := float(BSTokens.icon_px())
        var ch := font.get_height(cs)
        var has_text := not items[i].is_empty()
        var total := ip + (BSTokens.gap() + ch if has_text else 0.0)
        var y := roundf((r.size.y - total) * 0.5)
        if icon != null:
            draw_texture_rect(icon, Rect2(roundf(r.position.x + (r.size.x - ip) * 0.5), y, ip, ip), false, fg)
        if has_text:
            BSTokens.draw_text(self, items[i], font, cs, Rect2(r.position.x, y + ip + BSTokens.gap(), r.size.x, ch), fg, HORIZONTAL_ALIGNMENT_CENTER)
        return
    var text := items[i]
    var tw := BSTokens.text_width(font, text, fs) if not text.is_empty() else 0.0
    var iw := float(BSTokens.icon_px()) if icon != null else 0.0
    var gap := float(BSTokens.gap()) if (icon != null and tw > 0.0) else 0.0
    var total := iw + gap + tw
    var x := r.position.x + roundf((r.size.x - total) * 0.5)
    if icon != null:
        var iy := roundf((r.size.y - iw) * 0.5)
        draw_texture_rect(icon, Rect2(x, iy, iw, iw), false, fg)
        x += iw + gap
    if tw > 0.0:
        BSTokens.draw_text(self, text, font, fs, Rect2(x, 0.0, minf(tw + 1.0, r.end.x - x), size.y), fg)


func _gui_input(event: InputEvent) -> void:
    if not editable or items.is_empty():
        return
    if event is InputEventMouseButton:
        var mb := event as InputEventMouseButton
        if mb.button_index != MOUSE_BUTTON_LEFT:
            return
        if mb.pressed:
            get_viewport().gui_release_focus()
            _pressed = _index_at(mb.position.x)
            _press_pos = mb.position
        else:
            var inside := Rect2(Vector2.ZERO, size).has_point(mb.position)
            var moved := mb.position.distance_to(_press_pos) > float(BSTokens.s(10))
            if _pressed >= 0 and inside and not moved and _index_at(mb.position.x) == _pressed:
                _select(_pressed)
            _pressed = -1
            if mb.device == InputEvent.DEVICE_ID_EMULATION:
                _hover = -1
        queue_redraw()
        accept_event()
    elif event is InputEventMouseMotion:
        var h := _index_at((event as InputEventMouseMotion).position.x) \
            if hover_enabled else -1
        if h != _hover:
            _hover = h
            queue_redraw()
    elif event.is_action_pressed(&"ui_left", true):
        _select(maxi(current - 1, 0))
        accept_event()
    elif event.is_action_pressed(&"ui_right", true):
        _select(mini(current + 1, items.size() - 1))
        accept_event()


func _select(i: int) -> void:
    if i == current:
        return
    current = i
    selected.emit(i)


func _notification(what: int) -> void:
    match what:
        NOTIFICATION_THEME_CHANGED:
            update_minimum_size()
            queue_redraw()
        NOTIFICATION_RESIZED, NOTIFICATION_FOCUS_ENTER, NOTIFICATION_FOCUS_EXIT:
            queue_redraw()
        NOTIFICATION_MOUSE_EXIT:
            _hover = -1
            queue_redraw()
