extends PanelContainer
## One floating workspace widget: a 44 dp header, an optional badge and a
## scrollable body that hosts an existing panel instance.
##
## The widget owns chrome and geometry only. The editor decides which panel is
## mounted, when the float opens, and how floats exclude each other.
##
## Geometry is persisted under a per-float preference namespace and sanitized
## against the current safe area on open and on every resize. `rect()` reports
## the live global rectangle.

signal geometry_changed(rect: Rect2)
signal expanded_changed(expanded: bool)
signal closed

const HEADER_H := 44.0
const MARGIN := 16.0
const SHEET_BREAK := 600.0
const MID_BREAK := 768.0
const WIDE_BREAK := 1024.0
const MAX_WIDTH := 480.0

var _open := false
var _expanded := true
var _title := ""
var _badge := ""
var _content: Control = null
var _saved_rect := Rect2()

var _column: VBoxContainer
var _header: HBoxContainer
var _title_label: Label
var _badge_label: Label
var _chevron: Button
var _close: Button
var _body: ScrollContainer


func _ready() -> void:
	visible = false
	z_index = 20
	_apply_style()
	_ensure_built()
	_bind()
	_expanded = bool(Prefs.get_value(_expanded_key(), true))
	_apply_expanded_state()
	var parent := get_parent() as Control
	if parent != null and not parent.resized.is_connected(_on_parent_resized):
		parent.resized.connect(_on_parent_resized)


## Overridden by the concrete Rig and Render scenes.
func _float_id() -> String:
	return "float"


func _float_title() -> String:
	return ""


func _expanded_key() -> String:
	return "ui.%s.expanded" % _float_id()


func _rect_key() -> String:
	return "ui.%s.rect" % _float_id()


func _apply_style() -> void:
	var style := Kit.flat_style(Kit.SURFACE_2, Kit.R_FLOAT, Kit.BORDER_SOFT, 1)
	style.content_margin_left = 0
	style.content_margin_right = 0
	style.content_margin_top = 0
	style.content_margin_bottom = 0
	add_theme_stylebox_override("panel", style)


func _ensure_built() -> void:
	_column = get_node_or_null("%Column") as VBoxContainer
	if _column == null:
		_column = VBoxContainer.new()
		_column.name = "Column"
		_column.unique_name_in_owner = true
		_column.add_theme_constant_override("separation", 0)
		add_child(_column)

	_header = get_node_or_null("%Header") as HBoxContainer
	if _header == null:
		_header = HBoxContainer.new()
		_header.name = "Header"
		_header.unique_name_in_owner = true
		_header.custom_minimum_size.y = HEADER_H
		_column.add_child(_header)

	_title_label = get_node_or_null("%Title") as Label
	if _title_label == null:
		_title_label = Kit.label("", 13, Kit.TEXT, 600)
		_title_label.name = "Title"
		_title_label.unique_name_in_owner = true
		_header.add_child(_title_label)

	_badge_label = get_node_or_null("%Badge") as Label
	if _badge_label == null:
		_badge_label = Kit.label("", 11, Kit.TEXT_MUTED)
		_badge_label.name = "Badge"
		_badge_label.unique_name_in_owner = true
		_header.add_child(_badge_label)

	_chevron = get_node_or_null("%Chevron") as Button
	if _chevron == null:
		_chevron = Kit.icon_button("chevron-down", "Collapse the panel", 44, 18)
		_chevron.name = "Chevron"
		_chevron.unique_name_in_owner = true
		_header.add_child(_chevron)

	_close = get_node_or_null("%Close") as Button
	if _close == null:
		_close = Kit.icon_button("x", "Close the panel", 44, 18)
		_close.name = "Close"
		_close.unique_name_in_owner = true
		_header.add_child(_close)

	_body = get_node_or_null("%Body") as ScrollContainer
	if _body == null:
		_body = ScrollContainer.new()
		_body.name = "Body"
		_body.unique_name_in_owner = true
		_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_body.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_column.add_child(_body)


func _bind() -> void:
	_title = _float_title()
	_title_label.text = _title
	_badge_label.visible = _badge != ""
	_badge_label.text = _badge
	if _close.icon == null:
		Kit.set_icon(_close, "x")
	_chevron.pressed.connect(_toggle_expanded)
	_close.pressed.connect(func() -> void: close())
	_saved_rect = _read_rect()


func _read_rect() -> Rect2:
	var raw = Prefs.get_value(_rect_key(), {})
	if raw is Dictionary and raw.has("w") and raw.has("h"):
		return Rect2(
			float(raw.get("x", 0.0)),
			float(raw.get("y", 0.0)),
			maxf(float(raw.get("w", 0.0)), 0.0),
			maxf(float(raw.get("h", 0.0)), 0.0)
		)
	return Rect2()


func _write_rect() -> void:
	var local := Rect2(position, size)
	Prefs.set_value(_rect_key(), {
		"x": local.position.x,
		"y": local.position.y,
		"w": local.size.x,
		"h": local.size.y,
	})


func open() -> void:
	_open = true
	visible = true
	_saved_rect = _read_rect()
	refresh_geometry()
	geometry_changed.emit(rect())


func close() -> void:
	_open = false
	visible = false
	_write_rect()
	closed.emit()


func is_open() -> bool:
	return _open


func expanded() -> bool:
	return _expanded


func set_expanded(value: bool) -> void:
	if _expanded == value:
		_apply_expanded_state()
		return
	_expanded = value
	_apply_expanded_state()
	Prefs.set_value(_expanded_key(), _expanded)
	refresh_geometry()
	expanded_changed.emit(_expanded)


func _toggle_expanded() -> void:
	set_expanded(not _expanded)


func _apply_expanded_state() -> void:
	if _body != null:
		_body.visible = _expanded
	if _chevron != null:
		Kit.set_icon(_chevron, "chevron-up" if _expanded else "chevron-down")
		_chevron.tooltip_text = "Collapse the panel" if _expanded else "Expand the panel"


func rect() -> Rect2:
	return get_global_rect()


func set_geometry(value: Rect2) -> void:
	_saved_rect = value
	refresh_geometry()
	geometry_changed.emit(rect())


func content() -> Control:
	return _content


func set_content(control: Control) -> void:
	if control == _content:
		return
	if _content != null and _content.get_parent() == _body:
		_body.remove_child(_content)
	_content = control
	if _content == null or _body == null:
		return
	if _content.get_parent() != null and _content.get_parent() != _body:
		_content.get_parent().remove_child(_content)
	if _content.get_parent() != _body:
		_body.add_child(_content)
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.size_flags_vertical = Control.SIZE_EXPAND_FILL


func set_badge(text: String) -> void:
	_badge = text
	if _badge_label != null:
		_badge_label.text = text
		_badge_label.visible = text != ""


func badge() -> String:
	return _badge


func refresh_geometry() -> void:
	if not _open:
		return
	_apply_geometry()


func _apply_geometry() -> void:
	var parent := get_parent() as Control
	var bounds := parent.size if parent != null else Vector2(915.0, 412.0)
	if bounds.x <= 0.0 or bounds.y <= 0.0:
		bounds = Vector2(915.0, 412.0)
	var width := _responsive_width(bounds.x)
	var height := HEADER_H if not _expanded else _responsive_height(bounds.y)
	var margin := minf(MARGIN, maxf(0.0, (bounds.x - 1.0) * 0.5))
	var position_guess := _saved_rect.position
	if position_guess == Vector2.ZERO or position_guess.x <= 0.0:
		position_guess = Vector2(bounds.x - width - margin, margin)
	var max_x := maxf(margin, bounds.x - width - margin)
	var max_y := maxf(margin, bounds.y - height - margin)
	var origin := Vector2(
		clampf(position_guess.x, margin, max_x),
		clampf(position_guess.y, margin, max_y)
	)
	position = origin
	size = Vector2(width, height)
	_saved_rect = Rect2(origin, size)


func _responsive_width(bounds_width: float) -> float:
	if bounds_width < SHEET_BREAK:
		return maxf(120.0, bounds_width - MARGIN * 2.0)
	if bounds_width < MID_BREAK:
		return minf(360.0, maxf(120.0, bounds_width - MARGIN * 2.0))
	if bounds_width < WIDE_BREAK:
		return minf(420.0, maxf(360.0, bounds_width * 0.44))
	return minf(MAX_WIDTH, maxf(360.0, bounds_width * 0.38))


func _responsive_height(bounds_height: float) -> float:
	return clampf(bounds_height * 0.56, HEADER_H, bounds_height * 0.7)


func _on_parent_resized() -> void:
	refresh_geometry()
