@tool
@icon("res://basalt_ui/icons/bs_section.svg")
class_name BSSection
extends VBoxContainer
## Collapsible group. Put the content in as ordinary children; the header is
## an internal Button using the BUTTON_SECTION variation, so it follows the
## theme like any other button.
##
## Collapsing hides the children by setting their [code]visible[/code], so a
## child you hid on purpose will be shown again when the section reopens.

signal toggled(expanded: bool)

@export var title: String = "Section":
    set(v):
        title = v
        _refresh()
@export var expanded: bool = true:
    set = set_expanded

var _header: Button


func _init() -> void:
    _header = Button.new()
    _header.theme_type_variation = BSTheme.BUTTON_SECTION
    _header.toggle_mode = true
    _header.button_pressed = true
    _header.alignment = HORIZONTAL_ALIGNMENT_LEFT
    _header.toggled.connect(_on_header_toggled)
    add_child(_header, false, Node.INTERNAL_MODE_FRONT)
    child_entered_tree.connect(_on_child_added)
    _refresh()


func set_expanded(v: bool) -> void:
    expanded = v
    if _header != null:
        _header.set_pressed_no_signal(v)
    _apply()
    _refresh()


func _on_header_toggled(on: bool) -> void:
    set_expanded(on)
    toggled.emit(on)


func _on_child_added(n: Node) -> void:
    if not expanded and n is CanvasItem:
        (n as CanvasItem).visible = false


func _apply() -> void:
    for c in get_children():
        if c is CanvasItem:
            (c as CanvasItem).visible = expanded


func _refresh() -> void:
    if _header == null:
        return
    _header.text = title
    # White on purpose: the Button tints it through its icon colour items.
    _header.icon = BSIcons.chevron(BSTokens.icon_px(), 0 if expanded else 1, Color.WHITE)


func _notification(what: int) -> void:
    if what == NOTIFICATION_THEME_CHANGED:
        _refresh()
