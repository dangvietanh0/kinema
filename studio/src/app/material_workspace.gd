extends Control
## The Material workspace shell. The one Shading panel is mounted here by the
## editor; this scene only supplies the surface and its named mount.

var _mount: Control


func _ready() -> void:
	_bind()


func _bind() -> void:
	_mount = get_node_or_null("%Mount") as Control


func mount() -> Control:
	return _mount


func mount_content(content: Control) -> void:
	if content == null or _mount == null:
		return
	if content.get_parent() != _mount:
		if content.get_parent() != null:
			content.get_parent().remove_child(content)
		_mount.add_child(content)
	content.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
