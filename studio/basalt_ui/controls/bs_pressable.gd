@tool
class_name BSPressable
extends Control
## Shared behaviour for tappable controls (BSToggle, BSListItem): hover, press,
## keyboard activation, an optional toggle state and radio groups. It mirrors
## the parts of BaseButton you would reach for, so the API will look familiar:
## [signal pressed], [signal toggled], [member button_pressed],
## [member disabled], [member toggle_mode].
##
## A press only counts when the finger or pointer is released over the control
## without having travelled far, so scrolling past a row never triggers it.

signal pressed
signal toggled(toggled_on: bool)

@export var disabled: bool = false:
    set(v):
        disabled = v
        mouse_default_cursor_shape = Control.CURSOR_ARROW if v else Control.CURSOR_POINTING_HAND
        queue_redraw()
@export var toggle_mode: bool = false
@export var button_pressed: bool:
    get:
        return _pressed
    set(v):
        set_pressed(v)
## Controls that share a name behave as a radio group: turning one on turns the
## others off, and a selected one cannot be turned off by tapping it.
@export var radio_group: String = "":
    set(v):
        _leave_group()
        radio_group = v
        _join_group()

var _pressed := false
var _hover := false
var _down := false
var _press_pos := Vector2.ZERO


func _init() -> void:
    focus_mode = Control.FOCUS_ALL
    mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


func _enter_tree() -> void:
    _join_group()


func _exit_tree() -> void:
    _leave_group()


func is_hovered() -> bool:
    return _hover and not disabled


func is_down() -> bool:
    return _down


func set_pressed(on: bool) -> void:
    if on == _pressed:
        return
    _pressed = on
    queue_redraw()
    toggled.emit(on)


func set_pressed_no_signal(on: bool) -> void:
    _pressed = on
    queue_redraw()


func _group_name() -> StringName:
    return StringName("bs_radio_" + radio_group)


func _join_group() -> void:
    if is_inside_tree() and not radio_group.is_empty():
        add_to_group(_group_name())


func _leave_group() -> void:
    if is_inside_tree() and not radio_group.is_empty():
        remove_from_group(_group_name())


func _activate() -> void:
    if disabled:
        return
    if not radio_group.is_empty():
        if _pressed:
            return
        set_pressed(true)
        for other in get_tree().get_nodes_in_group(_group_name()):
            if other != self and other is BSPressable:
                (other as BSPressable).set_pressed(false)
    elif toggle_mode:
        set_pressed(not _pressed)
    pressed.emit()


func _gui_input(event: InputEvent) -> void:
    if disabled:
        return
    if event is InputEventMouseButton:
        var mb := event as InputEventMouseButton
        if mb.button_index != MOUSE_BUTTON_LEFT:
            return
        if mb.pressed:
            _down = true
            _press_pos = mb.position
            grab_focus()
        else:
            var was_down := _down
            _down = false
            var inside := Rect2(Vector2.ZERO, size).has_point(mb.position)
            var moved := mb.position.distance_to(_press_pos) > float(BSTokens.s(10))
            if mb.device == InputEvent.DEVICE_ID_EMULATION:
                _hover = false
            if was_down and inside and not moved:
                _activate()
        queue_redraw()
        accept_event()
    elif event.is_action_pressed(&"ui_accept"):
        _activate()
        accept_event()


func _notification(what: int) -> void:
    match what:
        NOTIFICATION_MOUSE_ENTER:
            _hover = true
            queue_redraw()
        NOTIFICATION_MOUSE_EXIT:
            _hover = false
            _down = false
            queue_redraw()
