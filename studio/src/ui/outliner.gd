extends VBoxContainer
## Flat scene outliner with search, visibility toggles and animation markers.
##
## Imported glTF/GLB objects can be expanded into the Node3D tree of their
## generated model. The tree is derived from the live document on every
## rebuild; only the expansion state lives here, and it is never serialised.

signal add_requested
signal collapse_toggled(collapsed: bool)
## The persistent scene column collapses to its rail rather than folding the
## list inside a dock page.
signal panel_collapse_requested
signal multi_select_toggled(enabled: bool)

const DocumentScript = preload("res://src/core/document.gd")
var doc: DocumentScript = null

const ROW_HEIGHT := 44.0
const ROW_GAP := 1.0
const LIST_TOP := 6.0
const LIST_BOTTOM := 10.0
## Import children indent by 12 dp per level. Deeper levels keep the indent;
## the name label truncates instead of pushing the eye control out.
const PART_INDENT := 12.0
const KEY_SEP := "\u001f"

var _list: VBoxContainer
var _scroll: ScrollContainer
var _bottom_guard: Control
var _count: Label
var _search: LineEdit
var _search_margin: MarginContainer
var _rule: ColorRect
var _header_margin: MarginContainer
var _collapse_button: Button
var _add_button: Button
var _multi_button: Button
var _multi_bar: HBoxContainer
var _group_button: Button
var _ungroup_button: Button
var _multi_select := false
var _empty: VBoxContainer
var _empty_title: Label
var _scene_authored := false
var _bound := false
## Root rows by object id. Part rows use a root-id + path key so the same path
## on two imports cannot collide.
var _rows: Dictionary = {}
var _part_rows: Dictionary = {}
## One derived part list per import root for the current rebuild. Part rows and
## row refreshes read this instead of re-walking the live model per row.
var _parts_by_root: Dictionary = {}
## UI-only expansion state: object ids for roots, root id + path for parts.
var _expanded: Dictionary = {}
var _identity := ""
var _filter := ""
## Collapsing keeps the section header and its controls, and gives the rest of
## the dock back to the other panel. The editor owns persistence.
var collapsed := false
## True while the outliner is mounted in the persistent scene column. The
## header chevron then collapses the whole column to its rail; the dock keeps
## the old list-fold behaviour.
var persistent_panel := false
## Rebuild counter for diagnostics and the smoke suite.
var rebuild_count := 0

## Drag to parent. Touch picks a row up with a long press, so a quick swipe
## still scrolls the list; a mouse picks it up after a short drag. Dropping on
## the middle of another row makes the object its child; dropping on a row's
## top or bottom edge makes it that row's sibling, which drags a child out of
## its parent one level at a time; the "top level" strip or the empty list
## area below the rows clears the parent. The world transform is kept and
## every move is one undo step.
const DRAG_HOLD_SECONDS := 0.38
const DRAG_HOLD_SLOP := 10.0
const DRAG_MOUSE_START := 8.0
const DRAG_EDGE_SCROLL := 32.0
const DROP_ROOT := ""
const DROP_NONE := "::prodot-no-drop::"
## Share of a row's height, at its top and bottom, that drops beside the row
## (same parent) instead of into it.
const DROP_EDGE_FRACTION := 0.28
var _press_id := ""
var _press_panel: Control = null
var _press_index := -1
var _press_global := Vector2.ZERO
var _press_token := 0
var _drag_id := ""
var _drag_target := DROP_NONE
var _drag_mode := "none"
var _drag_highlight: Control = null
var _drag_ghost: PanelContainer = null
var _drop_root_zone: PanelContainer = null
var _drop_root_wrap: MarginContainer = null

func _ready() -> void:
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 0)
	_ensure_built()
	_bind()
	_refresh()

func setup(document: Node3D) -> void:
	doc = document
	if not doc.scene_changed.is_connected(_on_scene_changed):
		doc.scene_changed.connect(_on_scene_changed)
	if not doc.selection_changed.is_connected(_on_selection_changed):
		doc.selection_changed.connect(_on_selection_changed)
	if doc.has_signal("multi_selection_changed") and not doc.multi_selection_changed.is_connected(_on_multi_selection_changed):
		doc.multi_selection_changed.connect(_on_multi_selection_changed)
	if not doc.object_changed.is_connected(_on_object_changed):
		doc.object_changed.connect(_on_object_changed)
	if not doc.part_selection_changed.is_connected(_on_part_selection_changed):
		doc.part_selection_changed.connect(_on_part_selection_changed)
	# New imports reveal one level of their hierarchy. Unlike a project load
	# (which uses object_spawned), this signal fires exactly once per import and
	# carries the id before the rest of the import transaction settles.
	if not doc.imported_scene_ready.is_connected(_on_imported_scene_ready):
		doc.imported_scene_ready.connect(_on_imported_scene_ready)
	# Transform edits change values, not rows: the outliner ignores them.
	if not doc.keyframes_changed.is_connected(_on_keyframes_changed):
		doc.keyframes_changed.connect(_on_keyframes_changed)
	_refresh()

## The authored scene is the source of truth; the fallback exists only for
## direct Script.new() tests and for hosts that have not mounted the scene yet.
func _ensure_built() -> void:
	if _list != null:
		return
	if has_node("TreeScroll"):
		_scene_authored = true
		return
	_build_fallback()


func _bind() -> void:
	if _bound:
		return
	_bound = true
	if _scene_authored:
		_header_margin = get_node("%HeaderMargin")
		_count = get_node("%Count")
		_add_button = get_node("%AddButton")
		_collapse_button = get_node("%CollapseButton")
		_search_margin = get_node("%SearchRow")
		_search = get_node("%Search")
		_rule = get_node("%Rule")
		_scroll = get_node("%TreeScroll")
		_bottom_guard = get_node("%BottomGuard")
		_list = get_node("%List")
		_empty = get_node("%Empty")
		_empty_title = get_node("%EmptyTitle")
		Kit.configure_scroll(_scroll, "vertical")
	if not _add_button.pressed.is_connected(_on_add_pressed):
		_add_button.pressed.connect(_on_add_pressed)
	if not _collapse_button.pressed.is_connected(_on_collapse_pressed):
		_collapse_button.pressed.connect(_on_collapse_pressed)
	if not _search.text_changed.is_connected(_on_search_changed):
		_search.text_changed.connect(_on_search_changed)
	if not _scroll.resized.is_connected(_schedule_fit_rows):
		_scroll.resized.connect(_schedule_fit_rows)
	_ensure_multi_controls()


func _ensure_multi_controls() -> void:
	if _header_margin != null and _multi_button == null:
		var header := _header_margin.get_child(0) as HBoxContainer
		if header != null:
			_multi_button = Kit.icon_button("list", "Toggle multi-object selection", 26, 14)
			_multi_button.toggle_mode = true
			_multi_button.name = "MultiSelectButton"
			_multi_button.pressed.connect(func() -> void:
				set_multi_select(_multi_button.button_pressed)
			)
			header.add_child(_multi_button)
			if _add_button != null:
				header.move_child(_multi_button, _add_button.get_index())
	if _multi_bar == null and _scroll != null:
		_multi_bar = HBoxContainer.new()
		_multi_bar.name = "MultiActionsBar"
		_multi_bar.visible = false
		_multi_bar.add_theme_constant_override("separation", 4)
		_group_button = Kit.text_button("Group", "folder", false, true)
		_group_button.custom_minimum_size = Vector2(0, 44)
		_group_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_group_button.pressed.connect(_on_group_pressed)
		_multi_bar.add_child(_group_button)
		_ungroup_button = Kit.text_button("Ungroup", "layers", false, true)
		_ungroup_button.custom_minimum_size = Vector2(0, 44)
		_ungroup_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_ungroup_button.pressed.connect(_on_ungroup_pressed)
		_multi_bar.add_child(_ungroup_button)
		add_child(_multi_bar)
		move_child(_multi_bar, _scroll.get_index())


func set_multi_select(enabled: bool) -> void:
	_multi_select = enabled
	if _multi_button != null:
		_multi_button.set_pressed_no_signal(enabled)
	_sync_multi_bar()
	multi_select_toggled.emit(enabled)


func multi_select_enabled() -> bool:
	return _multi_select


func _on_group_pressed() -> void:
	if doc == null:
		return
	var ids: Array = Array(doc.get_selected_ids()) if doc.has_method("get_selected_ids") else []
	if ids.is_empty() and doc.selected_id != "":
		ids = [doc.selected_id]
	if not ids.is_empty():
		var gid: String = doc.group_objects(ids, "Group")
		if gid != "":
			_expanded[gid] = true
			_rebuild()


func _on_ungroup_pressed() -> void:
	if doc == null or doc.selected_id == "":
		return
	doc.ungroup_object(doc.selected_id)


func _sync_multi_bar() -> void:
	if _multi_bar == null:
		return
	if collapsed or doc == null:
		_multi_bar.visible = false
		return
	var sel_count := doc.selected_ids.size() if doc.get("selected_ids") != null else (1 if doc.selected_id != "" else 0)
	var sel_obj := doc.get_selected_object()
	var is_group := str(sel_obj.get("kind", "")) == "group"
	_multi_bar.visible = _multi_select or sel_count > 1 or is_group
	if _group_button != null:
		_group_button.disabled = sel_count < 1
	if _ungroup_button != null:
		_ungroup_button.disabled = not is_group


func _refresh() -> void:
	_rebuild()


func _on_add_pressed() -> void:
	add_requested.emit()


func _build_fallback() -> void:
	var header_margin := MarginContainer.new()
	header_margin.name = "HeaderMargin"
	header_margin.unique_name_in_owner = true
	_header_margin = header_margin
	header_margin.add_theme_constant_override("margin_left", 12)
	header_margin.add_theme_constant_override("margin_right", 8)
	header_margin.add_theme_constant_override("margin_top", 10)
	header_margin.add_theme_constant_override("margin_bottom", 6)
	add_child(header_margin)

	var header := HBoxContainer.new()
	header.name = "Header"
	header.add_theme_constant_override("separation", 6)
	header_margin.add_child(header)
	var title := Kit.section_label("Scene")
	title.name = "Title"
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(title)
	_count = Kit.label("0", 10, Kit.TEXT_DIM, 500)
	_count.name = "Count"
	_count.unique_name_in_owner = true
	_count.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	header.add_child(_count)
	var spacer := Control.new()
	spacer.name = "Spacer"
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)
	_add_button = Kit.icon_button("plus", "Add object", 26, 14)
	_add_button.name = "AddButton"
	_add_button.unique_name_in_owner = true
	header.add_child(_add_button)
	_collapse_button = Kit.icon_button("chevron-up", "Collapse the scene list", 44, 18)
	_collapse_button.name = "CollapseButton"
	_collapse_button.unique_name_in_owner = true
	header.add_child(_collapse_button)

	var search_margin := MarginContainer.new()
	search_margin.name = "SearchRow"
	search_margin.unique_name_in_owner = true
	_search_margin = search_margin
	search_margin.add_theme_constant_override("margin_left", 10)
	search_margin.add_theme_constant_override("margin_right", 10)
	search_margin.add_theme_constant_override("margin_bottom", 8)
	add_child(search_margin)
	_search = Kit.line_edit("Search scene", Kit.TYPE_EMPHASIS)
	_search.name = "Search"
	_search.unique_name_in_owner = true
	_search.clear_button_enabled = true
	search_margin.add_child(_search)

	var rule := Kit.vsep()
	rule.name = "Rule"
	rule.unique_name_in_owner = true
	_rule = rule
	add_child(rule)

	_scroll = Kit.make_scroll("vertical")
	_scroll.name = "TreeScroll"
	_scroll.unique_name_in_owner = true
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_scroll)

	# The list clips at the viewport edge. Rounding the viewport down to whole
	# rows keeps the last visible row intact instead of showing a sliver of the
	# next one against the panel hairline.
	_bottom_guard = Control.new()
	_bottom_guard.name = "BottomGuard"
	_bottom_guard.unique_name_in_owner = true
	_bottom_guard.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_bottom_guard)

	var list_margin := MarginContainer.new()
	list_margin.name = "ListMargin"
	list_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_margin.add_theme_constant_override("margin_left", 6)
	list_margin.add_theme_constant_override("margin_right", 6)
	list_margin.add_theme_constant_override("margin_top", int(LIST_TOP))
	list_margin.add_theme_constant_override("margin_bottom", int(LIST_BOTTOM))
	list_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.add_child(list_margin)

	_list = VBoxContainer.new()
	_list.name = "List"
	_list.unique_name_in_owner = true
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 1)
	list_margin.add_child(_list)

	_empty = VBoxContainer.new()
	_empty.name = "Empty"
	_empty.unique_name_in_owner = true
	_empty.alignment = BoxContainer.ALIGNMENT_CENTER
	_empty.add_theme_constant_override("separation", 4)
	_empty.visible = false
	list_margin.add_child(_empty)
	var empty_icon := Kit.icon("layers", Kit.TEXT_DIM, 22)
	empty_icon.name = "EmptyIcon"
	empty_icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_empty.add_child(empty_icon)
	_empty_title = Kit.label("The scene is empty", 12, Kit.TEXT_MUTED, 500)
	_empty_title.name = "EmptyTitle"
	_empty_title.unique_name_in_owner = true
	_empty_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.add_child(_empty_title)
	var empty_sub := Kit.label("Use the + button to add an object.", 10, Kit.TEXT_DIM)
	empty_sub.name = "EmptySub"
	empty_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.add_child(empty_sub)

func set_persistent_panel(value: bool) -> void:
	if persistent_panel == value:
		return
	persistent_panel = value
	if persistent_panel:
		# The column has its own rail; the list inside an expanded column is
		# always expanded.
		set_collapsed(false)
		# The column hangs off the right edge, so the collapse chevron points
		# toward the rail on its right.
		Kit.set_icon(_collapse_button, "chevron-right")
		_collapse_button.tooltip_text = "Collapse the scene panel"
	else:
		set_collapsed(collapsed)
		_collapse_button.tooltip_text = "Expand the scene list" if collapsed else "Collapse the scene list"


func _on_collapse_pressed() -> void:
	if persistent_panel:
		panel_collapse_requested.emit()
		return
	set_collapsed(not collapsed, true)


func set_collapsed(value: bool, emit_signal: bool = false) -> void:
	collapsed = value
	if _search_margin != null:
		_search_margin.visible = not value
	if _rule != null:
		_rule.visible = not value
	if _scroll != null:
		_scroll.visible = not value
	if _bottom_guard != null:
		_bottom_guard.visible = not value
	if _header_margin != null:
		_header_margin.add_theme_constant_override("margin_top", 0 if value else 10)
		_header_margin.add_theme_constant_override("margin_bottom", 0 if value else 6)
	if _collapse_button != null and not persistent_panel:
		Kit.set_icon(_collapse_button, "chevron-down" if value else "chevron-up")
		_collapse_button.tooltip_text = "Expand the scene list" if value else "Collapse the scene list"
	if emit_signal:
		collapse_toggled.emit(collapsed)


func _on_search_changed(text_value: String) -> void:
	_filter = text_value.strip_edges().to_lower()
	_rebuild()

func _on_scene_changed() -> void:
	_rebuild()

## Auto-expand one level for a fresh glTF/GLB import, but only when it really
## has listed parts. Deferred: the import's generated model may still be
## finishing its own setup, and the scene_changed rebuild that follows runs
## synchronously. Project load never emits this signal, so it stays collapsed.
func _on_imported_scene_ready(id: String, _node: Node) -> void:
	if doc == null or id == "":
		return
	if doc.import_parts(id).is_empty():
		return
	_expanded[id] = true
	_rebuild.call_deferred()

func _on_selection_changed(_id: String) -> void:
	_refresh_selection()
	_sync_multi_bar()


func _on_multi_selection_changed(_ids: PackedStringArray) -> void:
	_refresh_selection()
	_sync_multi_bar()

func _on_object_changed(id: String) -> void:
	# Material, visibility and camera edits only change a row's badges, but the
	# derived list also carries visibility, so refresh that root's snapshot.
	if _parts_by_root.has(id):
		_parts_by_root[id] = doc.import_parts(id)
	_update_row(id)
	for panel in _part_rows.values():
		if is_instance_valid(panel) and str(panel.get_meta("object_id", "")) == id:
			_update_part_row(panel)
	_refresh_selection()

func _on_part_selection_changed(object_id: String, _part_path: String) -> void:
	# A part switch with the same root emits no selection_changed, so refresh
	# only the rows this root owns. Never rebuild: the tree stays put.
	if doc == null:
		return
	if object_id == "":
		_refresh_selection()
		return
	_update_row(object_id)
	var root_row: Control = _rows.get(object_id)
	if root_row != null:
		_apply_panel_style(root_row)
	for panel in _part_rows.values():
		if not is_instance_valid(panel) or str(panel.get_meta("object_id", "")) != object_id:
			continue
		_update_part_row(panel)
		_apply_panel_style(panel)

func _on_keyframes_changed(id: String) -> void:
	if doc != null and id != "" and _rows.has(id):
		_update_row(id)
	else:
		_refresh_animation_markers()

func _refresh_animation_markers() -> void:
	# Key changes only affect the animated dot on each row.
	for id in _rows.keys():
		_update_row(str(id))

func _rebuild() -> void:
	if doc == null or _list == null:
		return
	_track_identity()
	rebuild_count += 1
	# A rebuild frees the row that owns the touch, so a drag cannot survive it.
	if _drag_id != "" or _press_id != "":
		_end_drag()
	var scroll_pos := _scroll.scroll_vertical
	for child in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	_rows.clear()
	_part_rows.clear()
	_parts_by_root.clear()
	var visible_count := 0
	if _filter != "":
		for obj in doc.objects:
			var id := str(obj.get("id", ""))
			var name := str(obj.get("name", "Object"))
			var parts: Array = _parts_for(id)
			var root_match := name.to_lower().contains(_filter)
			var matched: Array = []
			for part in parts:
				if str(part.get("name", "")).to_lower().contains(_filter):
					matched.append(part)
			if not root_match and matched.is_empty():
				continue
			visible_count += 1
			var forced := not matched.is_empty()
			var root_expanded := _is_root_expanded(id) or forced
			var has_parts := not parts.is_empty()
			var root := _make_root_row(obj, has_parts, root_expanded, not forced, parts.size(), 0)
			_list.add_child(root)
			root.add_to_group("runtime_only")
			_rows[id] = root
			if root_expanded:
				var display_parts: Array = _matched_parts(parts, matched) if forced else _browsing_parts(id, parts)
				_add_part_rows(id, display_parts, not forced)
	else:
		visible_count = _append_hierarchy_rows("", 0)
	_count.text = str(doc.objects.size())
	_empty.visible = visible_count == 0
	if not _empty.visible:
		for child in _list.get_children():
			child.visible = true
	# Keep the search / empty messaging honest.
	if _empty_title != null:
		_empty_title.text = "No matching objects" if _filter != "" and not doc.objects.is_empty() else "The scene is empty"
	_refresh_selection()
	_sync_multi_bar()
	Kit.set_scroll_offset(_scroll, scroll_pos)
	_schedule_fit_rows()


func _append_hierarchy_rows(parent_id: String, depth: int) -> int:
	var count := 0
	for obj in doc.objects:
		if str(obj.get("parent_id", "")) != parent_id:
			continue
		var id := str(obj.get("id", ""))
		var children: Array = doc.child_ids(id) if doc.has_method("child_ids") else []
		var parts: Array = _parts_for(id)
		var has_children := not children.is_empty() or not parts.is_empty()
		var is_group := str(obj.get("kind", "")) == "group"
		var root_expanded := _is_root_expanded(id) if not is_group else (not _expanded.has(id) or bool(_expanded.get(id, true)))
		if is_group and not _expanded.has(id):
			_expanded[id] = true
			root_expanded = true
		var child_count := children.size() if not children.is_empty() else parts.size()
		var root := _make_root_row(obj, has_children, root_expanded, true, child_count, depth)
		_list.add_child(root)
		root.add_to_group("runtime_only")
		_rows[id] = root
		count += 1
		if root_expanded:
			if not children.is_empty():
				count += _append_hierarchy_rows(id, depth + 1)
			if not parts.is_empty():
				_add_part_rows(id, _browsing_parts(id, parts), true)
	return count


func _add_part_rows(id: String, display_parts: Array, disclosure_enabled: bool) -> void:
	var child_parents := {}
	for part in display_parts:
		var parent := str(part.get("parent", ""))
		if parent != "":
			child_parents[parent] = true
	for part in display_parts:
		var row := _make_part_row(id, part, child_parents.has(str(part.get("path", ""))), disclosure_enabled)
		_list.add_child(row)
		row.add_to_group("runtime_only")
		_part_rows[_part_key(id, str(part.get("path", "")))] = row

## Expansion is UI state, not document data. A project identity change
## (different id or title) starts every import root collapsed again.
func _track_identity() -> void:
	var next := str(doc.project_id) + KEY_SEP + str(doc.title)
	if next != _identity:
		_identity = next
		_expanded.clear()


func _part_key(id: String, path: String) -> String:
	return id + KEY_SEP + path


func _is_root_expanded(id: String) -> bool:
	return _expanded.has(id)


func _is_part_expanded(id: String, path: String) -> bool:
	return _expanded.has(_part_key(id, path))


func _toggle_root(id: String) -> void:
	if _expanded.has(id):
		_expanded.erase(id)
	else:
		_expanded[id] = true
	_rebuild()


func _toggle_part(id: String, path: String) -> void:
	var key := _part_key(id, path)
	if _expanded.has(key):
		_expanded.erase(key)
	else:
		_expanded[key] = true
	_rebuild()


## Parts visible while browsing: direct children of the expanded root, plus
## the children of every expanded part.
func _browsing_parts(id: String, parts: Array) -> Array:
	var result: Array = []
	var shown := {}
	for part in parts:
		var path := str(part.get("path", ""))
		var parent := str(part.get("parent", ""))
		var show := parent == "" or (shown.has(parent) and _is_part_expanded(id, parent))
		if show:
			shown[path] = true
			result.append(part)
	return result


## Parts visible while searching: every match plus its listed ancestors, with
## siblings hidden so the path stays readable.
func _matched_parts(parts: Array, matched: Array) -> Array:
	var keep := {}
	for part in matched:
		var path := str(part.get("path", ""))
		keep[path] = true
		var parent := str(part.get("parent", ""))
		while parent != "":
			keep[parent] = true
			var entry: Dictionary = {}
			for candidate in parts:
				if str(candidate.get("path", "")) == parent:
					entry = candidate
					break
			parent = str(entry.get("parent", ""))
	var result: Array = []
	for part in parts:
		if keep.has(str(part.get("path", ""))):
			result.append(part)
	return result


func _make_root_row(obj: Dictionary, has_parts: bool, expanded: bool, disclosure_enabled: bool = true, part_count: int = 0, depth: int = 0) -> Control:
	var id := str(obj.get("id", ""))
	var selected := (doc.is_selected(id) if doc.has_method("is_selected") else id == doc.selected_id) and not _root_has_selected_part(id)
	var panel := _make_panel(selected, _root_has_selected_part(id))
	panel.set_meta("object_id", id)
	var row := panel.get_child(0) as HBoxContainer
	if depth > 0:
		var indent := Control.new()
		indent.custom_minimum_size = Vector2(PART_INDENT * float(depth), 0.0)
		indent.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(indent)
	if has_parts and disclosure_enabled:
		var disclosure := _hierarchy_disclosure(expanded, part_count, _toggle_root.bind(id))
		row.add_child(disclosure)
	elif has_parts:
		# A forced part-name filter ignores expansion, so the chevron there
		# would be a fake affordance. Keep the slot for alignment only.
		row.add_child(_disclosure_spacer())
	var icon := Kit.icon(_icon_for(obj), Kit.TEXT_DIM, 14)
	icon.set_meta("role", "icon")
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(icon)
	var full_name := str(obj.get("name", "Object"))
	var name := Kit.label(full_name, 12, Kit.TEXT_MUTED, 400)
	name.set_meta("role", "name")
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# clip_text is what lets the label shrink below its natural text width;
	# overrun alone still reserves the full string and pushes the eye off the
	# row at the 196 dp landscape panel.
	name.clip_text = true
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name.tooltip_text = full_name
	row.add_child(name)
	if has_parts and part_count > 0:
		var badge := Kit.label(str(part_count), 10, Kit.TEXT_DIM, 500)
		# Kit.label floors product text at 11; the count is a meta glyph and
		# explicitly keeps the 10 px size.
		badge.add_theme_font_size_override("font_size", 10)
		badge.set_meta("role", "part-count")
		badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(badge)
	var key_marker := Kit.icon("diamond", Kit.ACCENT, 8)
	key_marker.set_meta("role", "key")
	key_marker.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	key_marker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(key_marker)
	key_marker.visible = _has_keys(id)
	var hidden := not bool(obj.get("visible", true))
	var eye := _eye_button(hidden)
	eye.set_meta("role", "eye")
	eye.pressed.connect(func() -> void:
		if doc == null:
			return
		var current: Dictionary = doc.get_object(id)
		if not current.is_empty():
			doc.set_object_visible(id, not bool(current.get("visible", true)))
	)
	row.add_child(eye)
	Kit.bind_tap(panel, _on_root_tapped.bind(id))
	panel.gui_input.connect(_row_drag_input.bind(panel, id))
	_update_row(id)
	return panel


func _make_part_row(root_id: String, part: Dictionary, children_shown: bool, disclosure_enabled: bool = true) -> Control:
	var path := str(part.get("path", ""))
	var panel := _make_panel(_is_part_selected(root_id, path), false)
	panel.set_meta("object_id", root_id)
	panel.set_meta("part_path", path)
	var row := panel.get_child(0) as HBoxContainer
	var indent := Control.new()
	indent.set_meta("role", "indent")
	indent.custom_minimum_size = Vector2(PART_INDENT * float(maxi(1, int(part.get("depth", 1)))), 0.0)
	indent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(indent)
	var has_children := bool(part.get("has_children", false))
	if has_children and disclosure_enabled:
		var disclosure := _disclosure_button(children_shown, _toggle_part.bind(root_id, path))
		row.add_child(disclosure)
	else:
		row.add_child(_disclosure_spacer())
	var icon := Kit.icon(_icon_for_part(part), Kit.TEXT_DIM, 14)
	icon.set_meta("role", "icon")
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(icon)
	var full_name := str(part.get("name", "Part"))
	var name := Kit.label(full_name, 12, Kit.TEXT_MUTED, 400)
	name.set_meta("role", "name")
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name.clip_text = true
	name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name.tooltip_text = full_name
	row.add_child(name)
	# A root key does not key its parts: the marker keeps its slot but never
	# lights up in this wave.
	var key_marker := Kit.icon("diamond", Kit.ACCENT, 8)
	key_marker.set_meta("role", "key")
	key_marker.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	key_marker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	key_marker.visible = false
	row.add_child(key_marker)
	var eye := _eye_button(not bool(part.get("visible", true)))
	eye.set_meta("role", "eye")
	eye.pressed.connect(func() -> void:
		if doc == null:
			return
		var current: Dictionary = _find_part(root_id, path)
		if not current.is_empty():
			doc.set_import_part_visible(root_id, path, not bool(current.get("visible", true)))
	)
	row.add_child(eye)
	Kit.bind_tap(panel, _on_part_tapped.bind(root_id, path))
	_update_part_row(panel)
	return panel


func _make_panel(selected: bool, context: bool) -> Control:
	var panel := PanelContainer.new()
	panel.custom_minimum_size.y = ROW_HEIGHT
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.add_theme_stylebox_override("panel", _style_for(selected, context, false))
	panel.mouse_entered.connect(func() -> void:
		panel.add_theme_stylebox_override("panel", _style_for(_is_row_selected(panel), _is_context_row(panel), true))
	)
	panel.mouse_exited.connect(func() -> void:
		panel.add_theme_stylebox_override("panel", _style_for(_is_row_selected(panel), _is_context_row(panel), false))
	)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = 6
	row.offset_right = -4
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(row)
	return panel


func _disclosure_spacer() -> Control:
	var slot := Control.new()
	slot.set_meta("role", "disclosure-slot")
	slot.custom_minimum_size = Vector2(ROW_HEIGHT, ROW_HEIGHT)
	slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return slot


func _disclosure_button(expanded: bool, on_toggle: Callable) -> Button:
	var button := Kit.icon_button("chevron-down" if expanded else "chevron-right",
		"Collapse parts" if expanded else "Expand parts", int(ROW_HEIGHT), 16)
	button.set_meta("disclosure", true)
	button.set_meta("role", "disclosure")
	button.pressed.connect(on_toggle)
	return button


## The import root's disclosure is the discoverability affordance: a list glyph
## while collapsed, an explicit "Expand hierarchy · N nodes" tooltip, and the
## same 44 dp target as every other row control.
func _hierarchy_disclosure(expanded: bool, part_count: int, on_toggle: Callable) -> Button:
	var button := Kit.icon_button("chevron-down" if expanded else "list",
		("Collapse hierarchy · %d nodes" if expanded else "Expand hierarchy · %d nodes") % part_count,
		int(ROW_HEIGHT), 16)
	button.set_meta("disclosure", true)
	button.set_meta("role", "disclosure")
	button.pressed.connect(on_toggle)
	return button


func _eye_button(hidden: bool) -> Button:
	var eye := Kit.icon_button("eye-closed" if hidden else "eye", "Show" if hidden else "Hide", 24, 12)
	eye.add_theme_color_override("icon_normal_color", Kit.TEXT_DIM if hidden else Kit.TEXT_MUTED)
	eye.add_theme_color_override("icon_hover_color", Kit.TEXT)
	return eye


func _row_style(selected: bool, hover: bool = false) -> StyleBoxFlat:
	if selected:
		# The selected row is a full ACTIVE fill with a single bright edge. The
		# fill carries the selection; the 1 px edge keeps it findable when the
		# row is partly scrolled under the dock header.
		var sb := Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_PANEL, Color(0, 0, 0, 0), 0)
		sb.border_width_left = 1
		sb.border_color = Kit.FOCUS_BRIGHT
		sb.content_margin_left = 4
		sb.content_margin_right = 4
		return sb
	var bg := Kit.SURFACE_2 if hover else Color(0, 0, 0, 0)
	var plain := Kit.flat_style(bg, 0, Color(0, 0, 0, 0), 0)
	plain.content_margin_left = 4
	plain.content_margin_right = 4
	return plain


## The root of a selected part is context, not a second selection: a quiet
## surface fill with the same 1 px edge, never the bright active fill.
func _context_style(hover: bool = false) -> StyleBoxFlat:
	var bg := Kit.SURFACE_2 if hover else Kit.SURFACE
	var sb := Kit.flat_style(bg, Kit.R_PANEL, Color(0, 0, 0, 0), 0)
	sb.border_width_left = 1
	sb.border_color = Kit.BORDER_SOFT
	sb.content_margin_left = 4
	sb.content_margin_right = 4
	return sb


func _style_for(selected: bool, context: bool, hover: bool) -> StyleBoxFlat:
	if context:
		return _context_style(hover)
	return _row_style(selected, hover)


func _is_part_selected(root_id: String, path: String) -> bool:
	return doc != null and doc.selected_part_object_id == root_id and doc.selected_part_path == path


func _root_has_selected_part(id: String) -> bool:
	return doc != null and doc.selected_part_path != "" and doc.selected_part_object_id == id


func _is_row_selected(panel: Control) -> bool:
	if doc == null:
		return false
	if panel.has_meta("part_path"):
		return _is_part_selected(str(panel.get_meta("object_id", "")), str(panel.get_meta("part_path")))
	var id := str(panel.get_meta("object_id", ""))
	var sel := doc.is_selected(id) if doc.has_method("is_selected") else (id == doc.selected_id)
	return sel and not _root_has_selected_part(id)


func _is_context_row(panel: Control) -> bool:
	if doc == null or panel.has_meta("part_path"):
		return false
	return _root_has_selected_part(str(panel.get_meta("object_id", "")))


func _apply_panel_style(panel: Control, hover: bool = false) -> void:
	if panel == null:
		return
	panel.add_theme_stylebox_override("panel", _style_for(_is_row_selected(panel), _is_context_row(panel), hover))


func _on_root_tapped(id: String) -> void:
	if doc == null:
		return
	var toggle := _multi_select or Input.is_key_pressed(KEY_SHIFT) or Input.is_key_pressed(KEY_CTRL)
	doc.set_selection(id, false, toggle)
	# Selecting the already-selected root is a no-op in the document, so the
	# outliner owns clearing the part highlight for that case.
	doc.clear_selected_part()


func _on_part_tapped(root_id: String, path: String) -> void:
	if doc == null:
		return
	doc.set_selected_part(root_id, path)


func _refresh_selection() -> void:
	if doc == null:
		return
	for id in _rows:
		var row: Control = _rows[id]
		if row == null or not is_instance_valid(row):
			continue
		_apply_panel_style(row)
		_update_row(str(id))
	for key in _part_rows:
		var row: Control = _part_rows[key]
		if row == null or not is_instance_valid(row):
			continue
		_apply_panel_style(row)
		_update_part_row(row)


func _child_role(panel: Control, role: String) -> Node:
	if panel == null:
		return null
	var row := panel.get_child(0) as HBoxContainer
	if row == null:
		return null
	for child in row.get_children():
		if str(child.get_meta("role", "")) == role:
			return child
	return null


func _update_row(id: String) -> void:
	if doc == null or not _rows.has(id):
		return
	var obj: Dictionary = doc.get_object(id)
	var panel: Control = _rows[id]
	if obj.is_empty() or panel == null:
		return
	var selected := _is_row_selected(panel)
	var icon := _child_role(panel, "icon") as TextureRect
	if icon != null:
		icon.texture = Kit.icon_texture(_icon_for(obj))
		icon.modulate = Kit.TEXT_MUTED if selected else Kit.TEXT_DIM
	var name := _child_role(panel, "name") as Label
	if name != null and not name.has_meta("editing"):
		name.text = str(obj.get("name", "Object"))
		name.add_theme_color_override("font_color", Kit.TEXT if selected else Kit.TEXT_MUTED)
		name.add_theme_font_override("font", Kit.font_for(500 if selected else 400))
	var key_marker := _child_role(panel, "key") as TextureRect
	if key_marker != null:
		key_marker.visible = _has_keys(id)
	var hidden := not bool(obj.get("visible", true))
	var eye := _child_role(panel, "eye") as Button
	if eye != null:
		eye.icon = Kit.icon_texture("eye-closed" if hidden else "eye")
		eye.tooltip_text = "Show" if hidden else "Hide"
		eye.add_theme_color_override("icon_normal_color", Kit.TEXT_DIM if hidden else Kit.TEXT_MUTED)


func _find_part(root_id: String, path: String) -> Dictionary:
	if doc == null:
		return {}
	for part in _parts_for(root_id):
		if str(part.get("path", "")) == path:
			return part
	return {}


## Derived parts for one import root. The rebuild fills this once per root and
## every row refresh reads the same snapshot instead of re-walking the model.
func _parts_for(root_id: String) -> Array:
	if _parts_by_root.has(root_id):
		return _parts_by_root[root_id]
	var parts: Array = doc.import_parts(root_id) if doc != null else []
	_parts_by_root[root_id] = parts
	return parts


func _update_part_row(panel: Control) -> void:
	if doc == null or panel == null:
		return
	var root_id := str(panel.get_meta("object_id", ""))
	var path := str(panel.get_meta("part_path", ""))
	var part := _find_part(root_id, path)
	if part.is_empty():
		return
	var selected := _is_part_selected(root_id, path)
	var icon := _child_role(panel, "icon") as TextureRect
	if icon != null:
		icon.texture = Kit.icon_texture(_icon_for_part(part))
		icon.modulate = Kit.TEXT_MUTED if selected else Kit.TEXT_DIM
	var name := _child_role(panel, "name") as Label
	if name != null:
		name.add_theme_color_override("font_color", Kit.TEXT if selected else Kit.TEXT_MUTED)
		name.add_theme_font_override("font", Kit.font_for(500 if selected else 400))
	var key_marker := _child_role(panel, "key") as TextureRect
	if key_marker != null:
		key_marker.visible = false
	var hidden := not bool(part.get("visible", true))
	var eye := _child_role(panel, "eye") as Button
	if eye != null:
		eye.icon = Kit.icon_texture("eye-closed" if hidden else "eye")
		eye.tooltip_text = "Show" if hidden else "Hide"
		eye.add_theme_color_override("icon_normal_color", Kit.TEXT_DIM if hidden else Kit.TEXT_MUTED)
	# Ancestor visibility dims the whole row, matching what the stage shows.
	panel.modulate = Color(1, 1, 1, 1) if bool(part.get("effective_visible", true)) else Color(1, 1, 1, 0.45)


func _has_keys(id: String) -> bool:
	if doc == null:
		return false
	for channel in doc.CHANNELS:
		if doc.get_channel_keys(id, channel).size() > 0:
			return true
	return false


func _icon_for_part(part: Dictionary) -> String:
	match str(part.get("kind", "empty")):
		"skeleton": return "bone"
		"light": return "lightbulb"
		"camera": return "camera"
		"mesh": return "box"
		_: return "circle-dot-dashed"


func _icon_for(obj: Dictionary) -> String:
	match str(obj.get("kind", "mesh")):
		"group": return "folder"
		"particle": return "sparkles"
		"cloth": return "layers"
		"force_field": return "gauge"
		"editable_mesh": return "box"
		"camera": return "camera"
		"text", "text3d": return "type"
		"light":
			match str(obj.get("light_type", "directional")):
				"omni": return "circle-dot"
				"spot": return "cone"
				"area": return "lightbulb"
				_: return "sun"
		"empty": return "circle-dot-dashed"
		"import": return "package-open"
		_:
			match str(obj.get("primitive", "box")):
				"sphere": return "circle"
				"cylinder": return "cylinder"
				"cone": return "cone"
				"torus": return "torus"
				"plane": return "square"
				_: return "box"

## The guard is derived from the total space the list owns, so shrinking the
## scroll viewport does not feed back into a new guard height. It only runs
## while the list is taller than the viewport; short lists keep every pixel.
func _schedule_fit_rows() -> void:
	_fit_rows.call_deferred()

func _fit_rows() -> void:
	if _scroll == null or _bottom_guard == null or _list == null:
		return
	var total := _scroll.size.y + _bottom_guard.size.y
	var pitch := ROW_HEIGHT + ROW_GAP
	var content := _list.get_combined_minimum_size().y + LIST_TOP + LIST_BOTTOM
	var guard := 0.0
	if total > pitch and content > total:
		var full_rows := floorf((total - LIST_TOP) / pitch)
		if full_rows >= 1.0:
			guard = total - (LIST_TOP + full_rows * pitch)
			guard = clampf(guard, 0.0, pitch - 1.0)
	if absf(_bottom_guard.custom_minimum_size.y - guard) > 0.5:
		_bottom_guard.custom_minimum_size.y = guard


# -------------------------------------------------------------------------
# Drag to parent
# -------------------------------------------------------------------------

func is_dragging() -> bool:
	return _drag_id != ""


func dragged_id() -> String:
	return _drag_id


## The current drop target: an object id, "" for the top level, or
## DROP_NONE when the pointer is outside the list.
func drag_target() -> String:
	return _drag_target


func drop_root_zone() -> Control:
	return _drop_root_zone


func _panel_global(panel: Control, local: Vector2) -> Vector2:
	return panel.get_global_transform() * local


func _row_drag_input(event: InputEvent, panel: Control, id: String) -> void:
	if doc == null:
		return
	if Kit.is_emulated_mouse(event):
		# On touch screens every finger move also arrives as an emulated mouse
		# motion, which bubbles to the ScrollContainer and scrolls the list
		# under the finger. Once a row is picked up the list must hold still,
		# so the row keeps those motions. The release still passes, so the
		# ScrollContainer ends its own (unmoved) touch cleanly.
		if _drag_id != "" and event is InputEventMouseMotion:
			panel.accept_event()
		return
	if event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed:
			if _press_id == "" and _drag_id == "":
				_begin_press(id, panel, touch.index, _panel_global(panel, touch.position), true)
		elif touch.index == _press_index:
			if _drag_id != "":
				panel.accept_event()
				_finish_drag(_panel_global(panel, touch.position))
			else:
				_end_drag()
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index != _press_index:
			return
		var point := _panel_global(panel, drag.position)
		if _drag_id != "":
			panel.accept_event()
			update_drag(point)
		elif point.distance_to(_press_global) > DRAG_HOLD_SLOP:
			# Moved before the hold completed: this is a scroll.
			_end_drag()
	elif event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index != MOUSE_BUTTON_LEFT:
			return
		if button.pressed:
			if _press_id == "" and _drag_id == "":
				_begin_press(id, panel, -2, _panel_global(panel, button.position), false)
		elif _press_index == -2:
			if _drag_id != "":
				panel.accept_event()
				_finish_drag(_panel_global(panel, button.position))
			else:
				_end_drag()
	elif event is InputEventMouseMotion and _press_index == -2:
		var point := _panel_global(panel, (event as InputEventMouseMotion).position)
		if _drag_id == "" and point.distance_to(_press_global) > DRAG_MOUSE_START:
			start_drag()
		if _drag_id != "":
			panel.accept_event()
			update_drag(point)


func _begin_press(id: String, panel: Control, index: int, point: Vector2, hold: bool) -> void:
	_press_id = id
	_press_panel = panel
	_press_index = index
	_press_global = point
	_press_token += 1
	if hold and is_inside_tree():
		var token := _press_token
		get_tree().create_timer(DRAG_HOLD_SECONDS).timeout.connect(func() -> void:
			if token == _press_token and _press_id != "" and _drag_id == "":
				start_drag()
		)


## Pick up the pressed row. Public so the shell and the tests can start a drag
## without waiting for the long-press timer.
func start_drag(id: String = "") -> bool:
	if doc == null:
		return false
	if id != "":
		_press_id = id
		_press_panel = _rows.get(id)
		if _press_panel != null and _press_global == Vector2.ZERO:
			_press_global = _press_panel.get_global_rect().get_center()
	if _press_id == "" or doc.get_object(_press_id).is_empty():
		return false
	_drag_id = _press_id
	if _press_panel != null and is_instance_valid(_press_panel):
		# The release after a pick-up is a drop, never a tap.
		_press_panel.set_meta("_kinema_tap_active", false)
		_press_panel.modulate = Color(1, 1, 1, 0.45)
	_ensure_drop_root_zone()
	_set_drop_zone_visible(true)
	_ensure_drag_ghost()
	var ghost_label := _drag_ghost.get_child(0) as Label
	ghost_label.text = str(doc.get_object(_drag_id).get("name", "Object"))
	_drag_ghost.visible = true
	if bool(Prefs.get_value("editor.haptics", false)):
		Input.vibrate_handheld(12)
	update_drag(_press_global)
	return true


func _ensure_drop_root_zone() -> void:
	if _drop_root_zone != null and is_instance_valid(_drop_root_zone):
		return
	_drop_root_zone = PanelContainer.new()
	_drop_root_zone.name = "DropTopLevel"
	_drop_root_zone.custom_minimum_size = Vector2(0.0, 36.0)
	_drop_root_zone.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drop_root_zone.add_theme_stylebox_override("panel", _drop_zone_style(false))
	var label := Kit.label("Drop here: top level (no parent)", 11, Kit.TEXT_MUTED, 500)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drop_root_zone.add_child(label)
	# Inset like the search row so the strip reads as part of the list.
	_drop_root_wrap = MarginContainer.new()
	_drop_root_wrap.name = "DropTopLevelRow"
	_drop_root_wrap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drop_root_wrap.add_theme_constant_override("margin_left", 10)
	_drop_root_wrap.add_theme_constant_override("margin_right", 10)
	_drop_root_wrap.add_theme_constant_override("margin_bottom", 6)
	_drop_root_wrap.add_child(_drop_root_zone)
	_set_drop_zone_visible(false)
	add_child(_drop_root_wrap)
	if _scroll != null:
		move_child(_drop_root_wrap, _scroll.get_index())


func _set_drop_zone_visible(shown: bool) -> void:
	if _drop_root_zone != null and is_instance_valid(_drop_root_zone):
		_drop_root_zone.visible = shown
	if _drop_root_wrap != null and is_instance_valid(_drop_root_wrap):
		_drop_root_wrap.visible = shown


func _ensure_drag_ghost() -> void:
	if _drag_ghost != null and is_instance_valid(_drag_ghost):
		return
	_drag_ghost = PanelContainer.new()
	_drag_ghost.name = "DragGhost"
	_drag_ghost.top_level = true
	_drag_ghost.z_index = 40
	_drag_ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_FLOAT, Kit.ACCENT, 1)
	style.content_margin_left = 10
	style.content_margin_right = 10
	style.content_margin_top = 6
	style.content_margin_bottom = 6
	_drag_ghost.add_theme_stylebox_override("panel", style)
	var label := Kit.label("", 12, Kit.TEXT, 500)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_drag_ghost.add_child(label)
	_drag_ghost.visible = false
	add_child(_drag_ghost)


func _drop_zone_style(active: bool) -> StyleBoxFlat:
	var style := Kit.flat_style(Kit.SURFACE_ACTIVE if active else Color(0, 0, 0, 0), Kit.R_FLOAT,
		Kit.ACCENT if active else Kit.TEXT_DIM, 1)
	style.content_margin_left = 8
	style.content_margin_right = 8
	return style


## Where a drop at `point` (global) would go: the new parent id, "" for the
## top level, or DROP_NONE.
func drop_target_at(point: Vector2) -> String:
	return str(drop_info_at(point)["parent"])


## The full drop decision at `point` (global):
## - the middle of a row puts the object INTO that row (it becomes a child,
##   like grouping into a folder);
## - the top or bottom edge of a row puts it BESIDE that row, as a sibling
##   with the same parent, which is how a child is dragged OUT of its parent
##   (drop it on the edge of the parent's own row);
## - the "top level" strip or the empty list area clears the parent.
## Returns {parent, row, mode} with mode "into", "beside", "root" or "none".
func drop_info_at(point: Vector2) -> Dictionary:
	if _drop_root_zone != null and _drop_root_zone.is_visible_in_tree() and _drop_root_zone.get_global_rect().has_point(point):
		return {"parent": DROP_ROOT, "row": "", "mode": "root"}
	for id in _rows.keys():
		var panel: Control = _rows[id]
		if panel == null or not is_instance_valid(panel) or not panel.is_visible_in_tree():
			continue
		var rect := panel.get_global_rect()
		if not rect.has_point(point):
			continue
		var row_id := str(id)
		var edge := rect.size.y * DROP_EDGE_FRACTION
		var near_edge := point.y < rect.position.y + edge or point.y > rect.end.y - edge
		if near_edge and row_id != _drag_id:
			var sibling_parent := str(doc.get_object(row_id).get("parent_id", "")) if doc != null else ""
			return {"parent": sibling_parent, "row": row_id, "mode": "beside",
				"after": point.y > rect.get_center().y}
		return {"parent": row_id, "row": row_id, "mode": "into"}
	if _scroll != null and _scroll.get_global_rect().has_point(point):
		# Empty list area below the last row.
		return {"parent": DROP_ROOT, "row": "", "mode": "root"}
	return {"parent": DROP_NONE, "row": "", "mode": "none"}


## The drop mode of the current drag: "into", "beside", "root" or "none".
func drag_mode() -> String:
	return _drag_mode


func can_drop(target: String) -> bool:
	if doc == null or _drag_id == "" or target == DROP_NONE:
		return false
	return doc.can_set_parent(_drag_id, target)


func update_drag(point: Vector2) -> void:
	if _drag_id == "":
		return
	if _drag_ghost != null:
		_drag_ghost.global_position = point + Vector2(14.0, -_drag_ghost.size.y - 6.0)
	_auto_scroll(point)
	var info := drop_info_at(point)
	_drag_target = str(info["parent"])
	_drag_mode = str(info["mode"])
	_clear_drop_highlight()
	var valid := can_drop(_drag_target)
	if _drop_root_zone != null:
		_drop_root_zone.add_theme_stylebox_override("panel", _drop_zone_style(_drag_mode == "root" and valid))
	_update_ghost_hint(info, valid)
	var row := str(info["row"])
	if row == "" or row == _drag_id:
		return
	var panel: Control = _rows.get(row)
	if panel == null:
		return
	var colour := Kit.ACCENT if valid else Kit.DANGER
	var style: StyleBoxFlat
	if _drag_mode == "beside":
		# An insertion line on the edge the object will land next to.
		style = _row_style(_is_row_selected(panel)).duplicate() as StyleBoxFlat
		style.border_color = colour
		style.border_width_left = 0
		style.border_width_right = 0
		style.border_width_top = 3 if not bool(info.get("after", false)) else 0
		style.border_width_bottom = 3 if bool(info.get("after", false)) else 0
	else:
		style = Kit.flat_style(Kit.SURFACE_ACTIVE, Kit.R_CONTROL, colour, 2)
	panel.add_theme_stylebox_override("panel", style)
	_drag_highlight = panel


## The ghost says what the drop will do, so "into" and "out" are never a
## guess: "Into Group", "Beside Cube (inside Group)", "Top level".
func _update_ghost_hint(info: Dictionary, valid: bool) -> void:
	if _drag_ghost == null or _drag_ghost.get_child_count() < 1:
		return
	var label := _drag_ghost.get_child(0) as Label
	var name := str(doc.get_object(_drag_id).get("name", "Object"))
	var hint := ""
	match str(info["mode"]):
		"into":
			hint = "into " + str(doc.get_object(str(info["row"])).get("name", "object"))
		"beside":
			var parent := str(info["parent"])
			hint = "out to top level" if parent == "" else "into " + str(doc.get_object(parent).get("name", "object"))
		"root":
			hint = "out to top level"
	if hint == "" or not valid:
		label.text = name
	else:
		label.text = "%s → %s" % [name, hint]


func _auto_scroll(point: Vector2) -> void:
	if _scroll == null:
		return
	var rect := _scroll.get_global_rect()
	if point.x < rect.position.x or point.x > rect.end.x:
		return
	if point.y < rect.position.y + DRAG_EDGE_SCROLL and point.y >= rect.position.y - DRAG_EDGE_SCROLL:
		Kit.nudge_scroll(_scroll, -8)
	elif point.y > rect.end.y - DRAG_EDGE_SCROLL and point.y <= rect.end.y + DRAG_EDGE_SCROLL:
		Kit.nudge_scroll(_scroll, 8)


func _clear_drop_highlight() -> void:
	if _drag_highlight != null and is_instance_valid(_drag_highlight):
		_apply_panel_style(_drag_highlight)
	_drag_highlight = null


## Drop at `point` (global). Returns true when the hierarchy changed.
func _finish_drag(point: Vector2) -> bool:
	var child := _drag_id
	var info := drop_info_at(point)
	var target := str(info["parent"])
	var ok := can_drop(target)
	_end_drag()
	if not ok:
		return false
	if target != DROP_ROOT:
		_expanded[target] = true
	return bool(doc.set_object_parent(child, target))


## Drop the current drag on an object id ("" = top level), as a release over
## that row would. For the shell and the tests.
func drop_on(target: String) -> bool:
	if _drag_id == "":
		return false
	var point := Vector2.ZERO
	if target == DROP_ROOT:
		if _drop_root_zone == null:
			return false
		point = _drop_root_zone.get_global_rect().get_center()
	else:
		var panel: Control = _rows.get(target)
		if panel == null:
			_end_drag()
			return false
		point = panel.get_global_rect().get_center()
	return _finish_drag(point)


func cancel_drag() -> void:
	_end_drag()


func _end_drag() -> void:
	_clear_drop_highlight()
	if _press_panel != null and is_instance_valid(_press_panel):
		_press_panel.modulate = Color(1, 1, 1, 1)
	_set_drop_zone_visible(false)
	if _drag_ghost != null and is_instance_valid(_drag_ghost):
		_drag_ghost.visible = false
	_press_token += 1
	_press_id = ""
	_press_panel = null
	_press_index = -1
	_press_global = Vector2.ZERO
	_drag_id = ""
	_drag_target = DROP_NONE
	_drag_mode = "none"
