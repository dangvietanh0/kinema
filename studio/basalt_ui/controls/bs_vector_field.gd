@tool
@icon("res://basalt_ui/icons/bs_vector_field.svg")
class_name BSVectorField
extends HBoxContainer
## A row of joined number fields (position, rotation, scale, colour...).
## The fields are internal children, so they are never written into a scene
## file. Neighbouring outlines overlap by one pixel instead of doubling up.
##
## Setting [member values] from code never emits a signal.

signal value_changed(index: int, value: float)
signal vector_changed(values: PackedFloat32Array)

@export var labels: PackedStringArray = PackedStringArray(["X", "Y", "Z"]):
    set(v):
        labels = v
        _mark_dirty()
@export var step: float = 0.01:
    set(v):
        step = v
        _mark_dirty()
@export var min_value: float = -1000000.0:
    set(v):
        min_value = v
        _mark_dirty()
@export var max_value: float = 1000000.0:
    set(v):
        max_value = v
        _mark_dirty()
@export var suffix: String = "":
    set(v):
        suffix = v
        _mark_dirty()
@export var decimals: int = -1:
    set(v):
        decimals = v
        _mark_dirty()
@export var values: PackedFloat32Array = PackedFloat32Array([0.0, 0.0, 0.0]):
    set = set_values

var _fields: Array[BSSlider] = []
var _dirty := false


func _init() -> void:
    add_theme_constant_override("separation", -1)


func _ready() -> void:
    _rebuild()


func set_values(v: PackedFloat32Array) -> void:
    values = v
    for i in _fields.size():
        _fields[i].set_value(values[i] if i < values.size() else 0.0)


func get_field(i: int) -> BSSlider:
    return _fields[i] if i >= 0 and i < _fields.size() else null


func _mark_dirty() -> void:
    if _dirty:
        return
    _dirty = true
    _rebuild.call_deferred()


func _rebuild() -> void:
    _dirty = false
    for old in _fields:
        remove_child(old)
        old.queue_free()
    _fields.clear()
    for i in labels.size():
        var f := BSSlider.new()
        f.mode = BSSlider.Mode.FIELD
        f.label = labels[i]
        f.step = step
        f.min_value = min_value
        f.max_value = max_value
        f.suffix = suffix
        f.decimals = decimals
        f.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        f.set_value(values[i] if i < values.size() else 0.0)
        f.value_changed.connect(_on_field_changed.bind(i))
        add_child(f, false, Node.INTERNAL_MODE_BACK)
        _fields.append(f)


func _on_field_changed(v: float, i: int) -> void:
    if i >= values.size():
        values.resize(i + 1)
    values[i] = v
    value_changed.emit(i, v)
    vector_changed.emit(values)
