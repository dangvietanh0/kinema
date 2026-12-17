@tool
@icon("res://basalt_ui/icons/bs_spinner.svg")
class_name BSSpinner
extends Control
## Indeterminate activity indicator: a short accent arc travelling round a
## hairline ring. Stops drawing and stops processing when [member active] is
## off or the node is hidden.

@export var active: bool = true:
    set(v):
        active = v
        _update_processing()
        queue_redraw()
## Ring size in pixels. 0 uses a size for the current density.
@export var diameter: int = 0:
    set(v):
        diameter = v
        update_minimum_size()
        queue_redraw()
@export_range(0.2, 3.0, 0.1) var turns_per_second: float = 0.9
## Fully transparent means "accent colour".
@export var tint: Color = Color(0.0, 0.0, 0.0, 0.0):
    set(v):
        tint = v
        queue_redraw()

var _angle: float = 0.0


func _init() -> void:
    mouse_filter = Control.MOUSE_FILTER_IGNORE
    _update_processing()


func _dia() -> float:
    return float(diameter) if diameter > 0 else float(BSTokens.pick(18, 22, 28))


func _get_minimum_size() -> Vector2:
    var d := _dia() + 2.0
    return Vector2(d, d)


func _update_processing() -> void:
    set_process(active and not Engine.is_editor_hint() and is_visible_in_tree())


func _process(delta: float) -> void:
    _angle = fmod(_angle + delta * TAU * turns_per_second, TAU)
    queue_redraw()


func _draw() -> void:
    var d := _dia()
    var thick := maxf(2.0, d * 0.11)
    var r := d * 0.5 - thick * 0.5
    var c := size * 0.5
    draw_arc(c, r, 0.0, TAU, 48, BSTokens.LINE_STRONG, 1.0, true)
    if active:
        var col := tint if tint.a > 0.0 else BSTokens.accent
        draw_arc(c, r, _angle, _angle + 1.5, 20, col, thick, true)


func _notification(what: int) -> void:
    match what:
        NOTIFICATION_THEME_CHANGED:
            update_minimum_size()
            queue_redraw()
        NOTIFICATION_VISIBILITY_CHANGED, NOTIFICATION_ENTER_TREE, NOTIFICATION_EXIT_TREE:
            _update_processing()
        NOTIFICATION_RESIZED:
            queue_redraw()
