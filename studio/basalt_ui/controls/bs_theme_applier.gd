@tool
@icon("res://basalt_ui/icons/bs_theme_applier.svg")
class_name BSThemeApplier
extends Node
## Zero-code theming. Add this node under any Control, pick a look from the
## [member builtin] dropdown, and the Control and everything under it is
## restyled, in the editor as well as at runtime.
##
## To use your own look, drop a BSPreset into [member preset]; it wins over the
## dropdown. Leave [member target] empty to style the parent. If the parent is
## not a Control, the whole window is styled instead.
##
## The theme is applied live and is not saved into the scene file, so scenes
## stay small. To get a plain Theme resource instead, press "Bake theme" on a
## BSPreset.

@export_enum("basalt_dark", "oled_black", "blender", "godot", "graphite_amber", "paper_light", "high_contrast") var builtin: String = "basalt_dark":
    set(v):
        builtin = v
        _apply()
## Overrides the dropdown above.
@export var preset: BSPreset:
    set(v):
        preset = v
        _apply()
@export var target: Control:
    set(v):
        target = v
        _apply()
## Use the density stored in the preset, or force one. Handy for checking a
## phone layout from a desktop editor.
@export_enum("From preset:-2", "Auto:-1", "Compact:0", "Comfortable:1", "Touch:2") var density: int = -2:
    set(v):
        density = v
        _apply()
@export var apply_in_editor: bool = true:
    set(v):
        apply_in_editor = v
        _apply()

var _applied: Theme = null
var _applied_to: Object = null


func _enter_tree() -> void:
    _apply()


func _exit_tree() -> void:
    _detach()


func _resolve_target() -> Object:
    if target != null:
        return target
    var p := get_parent()
    if p is Control:
        return p
    return get_window()


func _apply() -> void:
    if not is_inside_tree():
        return
    _detach()
    if Engine.is_editor_hint() and not apply_in_editor:
        return
    var p: BSPreset = preset if preset != null else BSPreset.builtin(builtin)
    p.apply()
    if density != -2:
        BSTokens.density = BSTokens.resolve_density(density as BSTokens.Density)
    var t := BSTheme.build()
    var tgt := _resolve_target()
    if tgt == null:
        return
    tgt.set("theme", t)
    _applied = t
    _applied_to = tgt
    # Changing the clear colour in the editor would recolour the editor itself.
    if not Engine.is_editor_hint():
        RenderingServer.set_default_clear_color(BSTokens.VOID)


func _detach() -> void:
    if _applied != null and is_instance_valid(_applied_to):
        if _applied_to.get("theme") == _applied:
            _applied_to.set("theme", null)
    _applied = null
    _applied_to = null


func _notification(what: int) -> void:
    if not Engine.is_editor_hint():
        return
    if what == NOTIFICATION_EDITOR_PRE_SAVE:
        _detach()
    elif what == NOTIFICATION_EDITOR_POST_SAVE:
        _apply()
