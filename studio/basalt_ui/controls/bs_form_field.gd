@tool
@icon("res://basalt_ui/icons/bs_form_field.svg")
class_name BSFormField
extends VBoxContainer
## A labelled form row: label above, your input in the middle, a helper line
## or an error below. Put a LineEdit, TextEdit, OptionButton or any control
## inside as a normal child.
##
## Filling in [member error] swaps the helper for the message in red and, if
## the child is a LineEdit or TextEdit, gives it a red outline.

@export var label: String = "Label":
    set(v):
        label = v
        _sync()
## Adds an asterisk after the label.
@export var required: bool = false:
    set(v):
        required = v
        _sync()
@export var helper: String = "":
    set(v):
        helper = v
        _sync()
## Any text here puts the field in its error state.
@export var error: String = "":
    set(v):
        error = v
        _sync()

var _label: Label
var _note: Label
var _tinted: Control = null


func _init() -> void:
    _label = Label.new()
    _label.theme_type_variation = BSTheme.LABEL_DIM
    add_child(_label, false, Node.INTERNAL_MODE_FRONT)
    _note = Label.new()
    _note.theme_type_variation = BSTheme.LABEL_FAINT
    _note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    add_child(_note, false, Node.INTERNAL_MODE_BACK)
    child_entered_tree.connect(_on_child_changed)
    _sync()


func _on_child_changed(_n: Node) -> void:
    _sync.call_deferred()


func _sync() -> void:
    if _label == null:
        return
    _label.text = label + (" *" if required else "")
    var has_error := not error.is_empty()
    var msg := error if has_error else helper
    _note.text = msg
    _note.visible = not msg.is_empty()
    if has_error:
        _note.add_theme_color_override("font_color", BSTokens.DANGER)
    else:
        _note.remove_theme_color_override("font_color")
    _tint_input(has_error)


func _tint_input(has_error: bool) -> void:
    if _tinted != null and is_instance_valid(_tinted) and not has_error:
        _tinted.theme_type_variation = &""
        _tinted = null
        return
    if not has_error:
        return
    for c in get_children():
        if c is LineEdit:
            c.theme_type_variation = BSTheme.LINE_EDIT_ERROR
            _tinted = c
            return
        if c is TextEdit:
            c.theme_type_variation = BSTheme.TEXT_EDIT_ERROR
            _tinted = c
            return
