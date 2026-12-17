extends Control
## Basalt UI demo: a material inspector plus a component gallery. Pick any
## preset and density from the bar under the title and everything is rebuilt.
##
## This file builds its UI in code only so it can be rebuilt on demand. In your
## own project you would normally lay controls out in the editor and add a
## BSThemeApplier node instead; see demo/components.tscn for that approach.

const DENSITIES := [-2, 0, 1, 2]

var _root: Control
var _sheet: BSSheet
var _status: Label
var _preset_id: String = "basalt_dark"
var _density: int = -2


func _ready() -> void:
    _install()
    _build()


func _install() -> void:
    var p := BSPreset.builtin(_preset_id)
    p.apply()
    if _density != -2:
        BSTokens.density = BSTokens.resolve_density(_density as BSTokens.Density)
    theme = BSTheme.build()
    RenderingServer.set_default_clear_color(BSTokens.VOID)


func _rebuild() -> void:
    _install()
    if _root != null:
        remove_child(_root)
        _root.queue_free()
    if _sheet != null:
        remove_child(_sheet)
        _sheet.queue_free()
    _build()


func _build() -> void:
    _root = PanelContainer.new()
    _root.theme_type_variation = BSTheme.PANEL_BASE
    _root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    add_child(_root)

    var col := VBoxContainer.new()
    col.add_theme_constant_override("separation", 0)
    _root.add_child(col)
    col.add_child(_header_bar())
    col.add_child(_style_bar())

    var tabs := TabContainer.new()
    tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
    col.add_child(tabs)
    tabs.add_child(_tab_material())
    tabs.add_child(_tab_gallery())
    tabs.add_child(_tab_mobile())
    tabs.add_child(_tab_controls())
    tabs.add_child(_tab_scene())

    # The sheet goes last so it draws above everything else.
    _sheet = _make_sheet()
    add_child(_sheet)


# ── Header and style bar ────────────────────────────────────────────────────
func _header_bar() -> Control:
    var bar := PanelContainer.new()
    bar.theme_type_variation = BSTheme.PANEL_HEADER
    var row := HBoxContainer.new()
    bar.add_child(row)

    var title := _label("Rock_Basalt", BSTheme.LABEL_HEADER)
    title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    row.add_child(title)

    _status = _label("No changes", BSTheme.LABEL_FAINT)
    _status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _status.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    _status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
    _status.clip_text = true
    _status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    row.add_child(_status)

    var revert := _kind_button("Revert", BSButton.Kind.GHOST)
    revert.pressed.connect(_open_revert_dialog)
    row.add_child(revert)
    var save := _kind_button("Save", BSButton.Kind.PRIMARY)
    save.pressed.connect(func() -> void: _status.text = "Saved Rock_Basalt.tres")
    row.add_child(save)
    return bar


func _style_bar() -> Control:
    var bar := BSPanel.new()
    bar.kind = BSPanel.Kind.RAISED
    bar.padding = BSPanel.Pad.SMALL
    var flow := HFlowContainer.new()
    bar.add_child(flow)

    flow.add_child(_label("Preset", BSTheme.LABEL_DIM))
    var picker := OptionButton.new()
    for i in BSPreset.BUILTIN.size():
        var id: String = BSPreset.BUILTIN[i]
        picker.add_item(id.replace("_", " ").capitalize())
        if id == _preset_id:
            picker.select(i)
    picker.item_selected.connect(func(i: int) -> void:
        _preset_id = BSPreset.BUILTIN[i]
        _rebuild.call_deferred())
    flow.add_child(picker)

    flow.add_child(_label("Density", BSTheme.LABEL_DIM))
    var dens := OptionButton.new()
    for item in ["From preset", "Compact", "Comfortable", "Touch"]:
        dens.add_item(item)
    dens.select(DENSITIES.find(_density))
    dens.item_selected.connect(func(i: int) -> void:
        _density = DENSITIES[i]
        _rebuild.call_deferred())
    flow.add_child(dens)
    return bar


# ── Tab: Material ───────────────────────────────────────────────────────────
func _tab_material() -> Control:
    var scroll := _scroll("Material")
    var col := _column(scroll)

    var surface := _section("Surface")
    var blend := BSSegmented.new()
    blend.items = PackedStringArray(["Opaque", "Alpha", "Additive"])
    blend.selected.connect(func(i: int) -> void: _status.text = "Blend mode set to %s" % blend.items[i])
    var albedo := ColorPickerButton.new()
    albedo.color = Color("#6b6a68")
    albedo.custom_minimum_size.y = BSTokens.row_h()
    albedo.color_changed.connect(func(c: Color) -> void: _status.text = "Albedo set to #%s" % c.to_html(false))
    surface.add_child(_body([
        _row("Blend mode", blend),
        _row("Albedo", albedo),
        _slider("Roughness", 0.62, 0.0, 1.0, 0.01),
        _slider("Metallic", 0.1, 0.0, 1.0, 0.01),
        _bipolar("Normal depth", 0.35),
        _slider("Emission energy", 0.0, 0.0, 16.0, 0.1),
    ]))
    col.add_child(surface)

    var xform := _section("Transform")
    xform.add_child(_body([
        _row("Position", _vector(["X", "Y", "Z"], [0.0, 0.5, 0.0], 0.05, "")),
        _row("Rotation", _vector(["X", "Y", "Z"], [0.0, 90.0, 0.0], 0.5, "°")),
        _row("Scale", _vector(["X", "Y", "Z"], [1.0, 1.0, 1.0], 0.01, "")),
    ]))
    col.add_child(xform)

    var rendering := _section("Rendering")
    var cull := OptionButton.new()
    for item in ["Back", "Front", "Disabled"]:
        cull.add_item(item)
    var cast := CheckButton.new()
    cast.text = "Cast shadows"
    cast.button_pressed = true
    var recv := CheckButton.new()
    recv.text = "Receive shadows"
    recv.button_pressed = true
    var cb := CheckBox.new()
    cb.text = "Double sided"
    rendering.add_child(_body([_row("Cull mode", cull), cast, recv, cb]))
    col.add_child(rendering)

    var notes := _section("Notes", false)
    var te := TextEdit.new()
    te.placeholder_text = "Where this material is used, texture sources, known issues"
    te.custom_minimum_size.y = BSTokens.s(110)
    te.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
    notes.add_child(_body([te]))
    col.add_child(notes)
    return scroll


# ── Tab: Gallery (buttons, badges, panels) ──────────────────────────────────
func _tab_gallery() -> Control:
    var scroll := _scroll("Gallery")
    var col := _column(scroll)

    # Every button kind
    var kinds := HFlowContainer.new()
    var names := ["Default", "Primary", "Soft", "Outline", "Ghost", "Danger", "Success", "Warning", "Chip", "Link"]
    var kind_ids := [BSButton.Kind.DEFAULT, BSButton.Kind.PRIMARY, BSButton.Kind.SOFT, BSButton.Kind.OUTLINE, BSButton.Kind.GHOST, BSButton.Kind.DANGER, BSButton.Kind.SUCCESS, BSButton.Kind.WARNING, BSButton.Kind.CHIP, BSButton.Kind.LINK]
    for i in names.size():
        var b := _kind_button(names[i], kind_ids[i])
        if names[i] == "Chip":
            b.toggle_mode = true
        kinds.add_child(b)
    var off := _kind_button("Disabled", BSButton.Kind.DEFAULT)
    off.disabled = true
    kinds.add_child(off)
    var prev := _kind_button("", BSButton.Kind.TOOL)
    prev.icon = BSIcons.chevron(BSTokens.icon_px(), 3, Color.WHITE)
    var next := _kind_button("", BSButton.Kind.TOOL)
    next.icon = BSIcons.chevron(BSTokens.icon_px(), 1, Color.WHITE)
    kinds.add_child(prev)
    kinds.add_child(next)
    col.add_child(_group("Button kinds", kinds))

    # Sizes and edges
    var sizes := HFlowContainer.new()
    for z in [BSButton.ButtonSize.SMALL, BSButton.ButtonSize.MEDIUM, BSButton.ButtonSize.LARGE]:
        var b := _kind_button(["Small", "Medium", "Large"][z], BSButton.Kind.PRIMARY)
        b.button_size = z
        sizes.add_child(b)
    var flagged := _kind_button("Needs review", BSButton.Kind.DEFAULT)
    flagged.edge = BSButton.Edge.LEFT
    flagged.edge_color = BSTokens.WARNING
    sizes.add_child(flagged)
    var mine := _kind_button("Custom colours", BSButton.Kind.DEFAULT)
    mine.custom_colors = true
    mine.fill = Color("#7a3d8f")
    mine.border = Color("#a468bd")
    sizes.add_child(mine)
    col.add_child(_group("Sizes, edge, custom colours", sizes))

    # Shapes and built-in icons
    var shaped := HFlowContainer.new()
    var pill := _kind_button("Pill", BSButton.Kind.PRIMARY)
    pill.shape = BSButton.Shape.PILL
    shaped.add_child(pill)
    var soft := _kind_button("Soft corners", BSButton.Kind.DEFAULT)
    soft.shape = BSButton.Shape.SOFT
    shaped.add_child(soft)
    var circle := _kind_button("", BSButton.Kind.TOOL)
    circle.glyph = "plus"
    circle.shape = BSButton.Shape.PILL
    shaped.add_child(circle)
    var find := _kind_button("Search", BSButton.Kind.OUTLINE)
    find.glyph = "search"
    shaped.add_child(find)
    var share := _kind_button("Share", BSButton.Kind.SOFT)
    share.glyph = "share"
    share.shape = BSButton.Shape.PILL
    shaped.add_child(share)
    var del := _kind_button("Delete", BSButton.Kind.DANGER)
    del.glyph = "trash"
    shaped.add_child(del)
    col.add_child(_group("Shapes and icons", shaped))

    # Badges
    var badges := HFlowContainer.new()
    var badge_names := ["Neutral", "Accent", "Success", "Warning", "Danger", "Info"]
    for i in badge_names.size():
        var bd := BSBadge.new()
        bd.text = badge_names[i]
        bd.kind = i
        badges.add_child(bd)
    for i in [1, 3, 4]:
        var ol := BSBadge.new()
        ol.text = badge_names[i].to_lower()
        ol.kind = i
        ol.outlined = true
        badges.add_child(ol)
    var live := BSBadge.new()
    live.text = "Live"
    live.kind = BSBadge.Kind.SUCCESS
    live.shape = BSBadge.Shape.PILL
    live.glyph = "play"
    badges.add_child(live)
    var locked := BSBadge.new()
    locked.text = "Locked"
    locked.shape = BSBadge.Shape.SOFT
    locked.glyph = "lock"
    badges.add_child(locked)
    col.add_child(_group("Badges", badges))

    # Panels
    var callouts := VBoxContainer.new()
    var texts := {
        BSPanel.Kind.INFO: "Textures are streamed; the first frame may look soft.",
        BSPanel.Kind.SUCCESS: "Imported 4 maps. Mipmaps generated.",
        BSPanel.Kind.WARNING: "Normal map is not in tangent space.",
        BSPanel.Kind.DANGER: "Albedo texture could not be found.",
    }
    var tones := {
        BSPanel.Kind.INFO: BSTokens.INFO,
        BSPanel.Kind.SUCCESS: BSTokens.SUCCESS,
        BSPanel.Kind.WARNING: BSTokens.WARNING,
        BSPanel.Kind.DANGER: BSTokens.DANGER,
    }
    for k in texts:
        var pn := BSPanel.new()
        pn.kind = k
        pn.edge = BSPanel.Edge.LEFT
        pn.edge_color = tones[k]
        var l := _label(texts[k])
        l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        pn.add_child(l)
        callouts.add_child(pn)
    var card := BSPanel.new()
    card.kind = BSPanel.Kind.CARD
    card.title = "Card with a title"
    var cl := _label("Panels reserve a header band when a title is set.", BSTheme.LABEL_DIM)
    cl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    card.add_child(cl)
    callouts.add_child(card)
    col.add_child(_group("Panels", callouts))

    # Progress
    var bars := VBoxContainer.new()
    for v in [[BSTheme.PROGRESS_SUCCESS, 82.0], [BSTheme.PROGRESS_WARNING, 55.0], [BSTheme.PROGRESS_DANGER, 18.0]]:
        var pb := ProgressBar.new()
        pb.theme_type_variation = v[0]
        pb.value = v[1]
        pb.show_percentage = false
        pb.custom_minimum_size.y = BSTokens.s(10)
        bars.add_child(pb)
    col.add_child(_group("Progress", bars))
    return scroll


# ── Tab: Mobile (toggles, lists, forms, knobs, toast, sheet) ────────────────
func _tab_mobile() -> Control:
    var scroll := _scroll("Mobile")
    var col := _column(scroll)

    # Toggles in the three shapes
    var wifi := BSToggle.new()
    wifi.text = "Wi-Fi only"
    wifi.description = "Download assets on Wi-Fi networks only"
    wifi.button_pressed = true
    var shapes := HFlowContainer.new()
    for spec in [["Square", BSToggle.Shape.SQUARE], ["Soft", BSToggle.Shape.SOFT], ["Round", BSToggle.Shape.ROUND]]:
        var t := BSToggle.new()
        t.text = spec[0]
        t.shape = spec[1]
        t.indicator_side = BSToggle.IndicatorSide.LEFT
        t.button_pressed = true
        shapes.add_child(t)
    var checks := HFlowContainer.new()
    for spec in [["Square", BSToggle.Shape.SQUARE], ["Soft", BSToggle.Shape.SOFT], ["Round", BSToggle.Shape.ROUND]]:
        var c := BSToggle.new()
        c.text = spec[0]
        c.kind = BSToggle.Kind.CHECK
        c.shape = spec[1]
        c.button_pressed = true
        checks.add_child(c)
    var radios := HFlowContainer.new()
    for i in 3:
        var r := BSToggle.new()
        r.text = ["Orbit", "Pan", "Fly"][i]
        r.kind = BSToggle.Kind.RADIO
        r.radio_group = "camera_mode"
        r.button_pressed = i == 0
        radios.add_child(r)
    col.add_child(_group("Toggles", wifi, shapes, checks, radios))

    # Grouped list
    var card := BSPanel.new()
    card.kind = BSPanel.Kind.CARD
    card.padding = BSPanel.Pad.NONE
    var lv := VBoxContainer.new()
    lv.add_theme_constant_override("separation", 0)
    card.add_child(lv)
    lv.add_child(_item("Appearance", "sun", "Dark", ""))
    lv.add_child(_item("Notifications", "bell", "", "Build finished, import errors"))
    lv.add_child(_item("Storage", "folder", "1.2 GB", ""))
    var danger := _item("Delete project", "trash", "", "")
    danger.tone = BSListItem.Tone.DANGER
    danger.chevron = false
    danger.divider = false
    lv.add_child(danger)
    col.add_child(_group("List", card))

    # Form fields
    var name_field := BSFormField.new()
    name_field.label = "Material name"
    name_field.required = true
    name_field.helper = "Used as the resource file name"
    var name_edit := LineEdit.new()
    name_edit.text = "Rock_Basalt"
    name_field.add_child(name_edit)
    name_edit.text_changed.connect(func(t: String) -> void:
        name_field.error = ("A material named %s already exists." % t) if t == "Rock_Basalt" else "")
    name_field.error = "A material named Rock_Basalt already exists."
    col.add_child(_group("Form", name_field))

    # Knobs and gauge
    var knobs := HFlowContainer.new()
    var gain := BSKnob.new()
    gain.label = "Gain"
    gain.value = 0.7
    var pan := BSKnob.new()
    pan.label = "Pan"
    pan.min_value = -1.0
    pan.max_value = 1.0
    pan.default_value = 0.0
    pan.value = 0.25
    pan.bipolar = true
    var cpu := BSKnob.new()
    cpu.label = "CPU"
    cpu.mode = BSKnob.Mode.GAUGE
    cpu.max_value = 100.0
    cpu.step = 1.0
    cpu.value = 62.0
    cpu.suffix = "%"
    knobs.add_child(gain)
    knobs.add_child(pan)
    knobs.add_child(cpu)
    col.add_child(_group("Knobs and gauge", knobs))

    # Activity
    var busy := HBoxContainer.new()
    var spin := BSSpinner.new()
    spin.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    busy.add_child(spin)
    var busy_text := _label("Importing textures", BSTheme.LABEL_DIM)
    busy_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    busy_text.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    busy.add_child(busy_text)
    var pct := BSBadge.new()
    pct.text = "4 of 9"
    pct.kind = BSBadge.Kind.ACCENT
    pct.shape = BSBadge.Shape.PILL
    busy.add_child(pct)
    col.add_child(_group("Activity", busy))

    # Toast and sheet
    var acts := HFlowContainer.new()
    var saved := _kind_button("Show toast", BSButton.Kind.SOFT)
    saved.glyph = "check"
    saved.pressed.connect(func() -> void: BSToast.show_message(self, "Saved Rock_Basalt.tres", BSToast.Kind.SUCCESS))
    var undo := _kind_button("Toast with action", BSButton.Kind.DEFAULT)
    undo.pressed.connect(func() -> void:
        var t := BSToast.show_message(self, "Layer deleted", BSToast.Kind.NEUTRAL, 4.0, "Undo")
        t.action_pressed.connect(func() -> void: _status.text = "Undo pressed"))
    var warn := _kind_button("Warning toast", BSButton.Kind.OUTLINE)
    warn.pressed.connect(func() -> void: BSToast.show_message(self, "Normal map is not in tangent space", BSToast.Kind.WARNING))
    var sheet_btn := _kind_button("Open sheet", BSButton.Kind.PRIMARY)
    sheet_btn.glyph = "chevron_up"
    sheet_btn.pressed.connect(func() -> void: _sheet.open())
    acts.add_child(saved)
    acts.add_child(undo)
    acts.add_child(warn)
    acts.add_child(sheet_btn)
    col.add_child(_group("Toast and bottom sheet", acts))

    # Bottom navigation
    var nav := BSSegmented.new()
    nav.items = PackedStringArray(["Library", "Scene", "Assets", "Settings"])
    nav.glyphs = PackedStringArray(["layers", "cube", "image", "sliders"])
    nav.stacked = true
    col.add_child(_group("Bottom navigation", nav))
    return scroll


func _item(title: String, glyph: String, value: String, subtitle: String) -> BSListItem:
    var it := BSListItem.new()
    it.title = title
    it.glyph = glyph
    it.value_text = value
    it.subtitle = subtitle
    it.pressed.connect(func() -> void: _status.text = "Opened %s" % title)
    return it


func _make_sheet() -> BSSheet:
    var sh := BSSheet.new()
    sh.title = "Sort by"
    sh.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    var body := VBoxContainer.new()
    body.add_theme_constant_override("separation", BSTokens.gap())
    for option in ["Name", "Date modified", "Size"]:
        var row := BSListItem.new()
        row.title = option
        row.chevron = false
        row.pressed.connect(func() -> void: _status.text = "Sorted by %s" % option)
        body.add_child(row)
    var apply := _kind_button("Done", BSButton.Kind.PRIMARY)
    apply.pressed.connect(sh.close)
    body.add_child(apply)
    sh.add_child(body)
    return sh


# ── Tab: Controls ───────────────────────────────────────────────────────────
func _tab_controls() -> Control:
    var scroll := _scroll("Controls")
    var col := _column(scroll)

    var tool_mode := BSSegmented.new()
    tool_mode.items = PackedStringArray(["Move", "Rotate", "Scale"])
    var snap := BSSegmented.new()
    snap.items = PackedStringArray(["Off", "0.1", "0.5", "1", "Grid"])
    snap.current = 2
    col.add_child(_group("Selection", tool_mode, snap))

    var radios := VBoxContainer.new()
    var grp := ButtonGroup.new()
    for i in 3:
        var r := CheckBox.new()
        r.text = ["Orbit", "Pan", "Fly"][i]
        r.button_group = grp
        r.button_pressed = i == 0
        radios.add_child(r)
    var snapcb := CheckBox.new()
    snapcb.text = "Snap to grid"
    snapcb.button_pressed = true
    var sw := CheckButton.new()
    sw.text = "Show gizmos"
    sw.button_pressed = true
    col.add_child(_group("Toggles", snapcb, sw, radios))

    var search := LineEdit.new()
    search.placeholder_text = "Search nodes"
    search.clear_button_enabled = true
    var num := LineEdit.new()
    num.theme_type_variation = BSTheme.LINE_EDIT_NUM
    num.text = "0.620"
    num.alignment = HORIZONTAL_ALIGNMENT_RIGHT
    var spin := SpinBox.new()
    spin.min_value = 0
    spin.max_value = 100
    spin.value = 24
    spin.suffix = "px"
    var mb := MenuButton.new()
    mb.text = "Add node"
    mb.get_popup().add_item("Mesh instance")
    mb.get_popup().add_item("Light")
    mb.get_popup().add_check_item("Collision shape")
    mb.get_popup().add_separator()
    mb.get_popup().add_item("Import scene")
    col.add_child(_group("Fields", search, num, spin, mb))

    var hs := HSlider.new()
    hs.value = 40
    var bar := ProgressBar.new()
    bar.value = 62
    bar.show_percentage = false
    bar.custom_minimum_size.y = BSTokens.s(10)
    var dis := _slider("Locked", 0.3, 0.0, 1.0, 0.01)
    dis.editable = false
    var fld := BSSlider.new()
    fld.mode = BSSlider.Mode.FIELD
    fld.label = "Light energy"
    fld.min_value = 0.0
    fld.max_value = 64.0
    fld.step = 0.25
    fld.value = 1.5
    col.add_child(_group("Sliders", hs, bar, _slider("Opacity", 0.8, 0.0, 1.0, 0.01), fld, dis))
    return scroll


# ── Tab: Scene ──────────────────────────────────────────────────────────────
func _tab_scene() -> Control:
    var box := VBoxContainer.new()
    box.add_theme_constant_override("separation", BSTokens.pad())

    var tree := Tree.new()
    tree.hide_root = true
    tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
    var root := tree.create_item()
    var world := tree.create_item(root)
    world.set_text(0, "World")
    for n in ["Camera3D", "Sun", "Cliff"]:
        var it := tree.create_item(world)
        it.set_text(0, n)
        if n == "Cliff":
            for part in ["Basalt_column_01", "Basalt_column_02", "Ground"]:
                tree.create_item(it).set_text(0, part)
    world.get_child(2).select(0)

    var mats := ItemList.new()
    mats.size_flags_vertical = Control.SIZE_EXPAND_FILL
    for m in ["Rock_Basalt", "Rock_Basalt_wet", "Moss_thin", "Gravel"]:
        mats.add_item(m)
    mats.select(0)

    var wrap := MarginContainer.new()
    wrap.name = "Scene"
    for side in ["left", "right", "top", "bottom"]:
        wrap.add_theme_constant_override("margin_" + side, BSTokens.pad())
    box.add_child(_label("Nodes", BSTheme.LABEL_DIM))
    box.add_child(tree)
    box.add_child(_label("Materials", BSTheme.LABEL_DIM))
    box.add_child(mats)
    wrap.add_child(box)
    return wrap


# ── Dialog ──────────────────────────────────────────────────────────────────
func _open_revert_dialog() -> void:
    var d := ConfirmationDialog.new()
    d.title = "Revert material"
    d.dialog_text = "Discard unsaved changes to Rock_Basalt? This cannot be undone."
    d.ok_button_text = "Discard"
    d.cancel_button_text = "Keep editing"
    d.confirmed.connect(func() -> void: _status.text = "Changes discarded")
    d.confirmed.connect(d.queue_free)
    d.canceled.connect(d.queue_free)
    add_child(d)
    d.popup_centered(Vector2i(BSTokens.s(440), BSTokens.s(190)))


# ── Small builders ──────────────────────────────────────────────────────────
func _label(text: String, variation: StringName = &"") -> Label:
    var l := Label.new()
    l.text = text
    if variation != &"":
        l.theme_type_variation = variation
    return l


func _kind_button(text: String, kind: int) -> BSButton:
    var b := BSButton.new()
    b.text = text
    b.kind = kind
    return b


func _scroll(tab_name: String) -> ScrollContainer:
    var s := ScrollContainer.new()
    s.name = tab_name
    s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    return s


func _column(scroll: ScrollContainer) -> VBoxContainer:
    var c := VBoxContainer.new()
    c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    c.add_theme_constant_override("separation", 0)
    scroll.add_child(c)
    return c


func _section(title: String, expanded: bool = true) -> BSSection:
    var s := BSSection.new()
    s.title = title
    s.expanded = expanded
    return s


func _body(rows: Array) -> MarginContainer:
    var m := MarginContainer.new()
    var p := BSTokens.pad()
    m.add_theme_constant_override("margin_left", p)
    m.add_theme_constant_override("margin_right", p)
    m.add_theme_constant_override("margin_top", p)
    m.add_theme_constant_override("margin_bottom", p)
    var v := VBoxContainer.new()
    for r in rows:
        v.add_child(r)
    m.add_child(v)
    return m


## A group of loose controls with a quiet title above them.
func _group(title: String, a: Control, b: Control = null, c: Control = null, d: Control = null, e: Control = null) -> Control:
    var rows: Array = [_label(title, BSTheme.LABEL_DIM)]
    for ctl in [a, b, c, d, e]:
        if ctl != null:
            rows.append(ctl)
    return _body(rows)


func _row(text: String, ctl: Control) -> HBoxContainer:
    var r := HBoxContainer.new()
    var l := _label(text, BSTheme.LABEL_DIM)
    l.custom_minimum_size.x = BSTokens.s(104)
    l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    r.add_child(l)
    ctl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    r.add_child(ctl)
    return r


func _slider(text: String, v: float, lo: float, hi: float, st: float) -> BSSlider:
    var s := BSSlider.new()
    s.label = text
    s.min_value = lo
    s.max_value = hi
    s.step = st
    s.value = v
    s.value_changed.connect(_on_changed.bind(text))
    return s


func _bipolar(text: String, v: float) -> BSSlider:
    var s := _slider(text, v, -1.0, 1.0, 0.01)
    s.fill_from_zero = true
    return s


func _vector(labels: Array, vals: Array, st: float, sfx: String) -> BSVectorField:
    var f := BSVectorField.new()
    f.labels = PackedStringArray(labels)
    f.values = PackedFloat32Array(vals)
    f.step = st
    f.suffix = sfx
    f.vector_changed.connect(func(v: PackedFloat32Array) -> void: _status.text = "Vector set to %s" % str(v))
    return f


func _on_changed(v: float, what: String) -> void:
    _status.text = "%s set to %s" % [what, String.num(v, 2)]
