@tool
@icon("res://basalt_ui/icons/bs_preset.svg")
class_name BSPreset
extends Resource
## A complete look for Basalt: palette, accent, density and fonts.
##
## Make your own without code: FileSystem > right-click > New Resource >
## BSPreset (or duplicate one from presets/), then edit the colours in the
## Inspector. Drop it into [member BSThemeApplier.preset] to see it live.
## Press "Bake theme" below to write a plain Theme .tres you can assign to any
## Control, edit in Godot's Theme editor, or set as the project theme.

const BUILTIN := ["basalt_dark", "oled_black", "blender", "godot", "graphite_amber", "paper_light", "high_contrast"]

@export var display_name: String = "Basalt dark"

@export_group("Layout")
## Auto picks Touch on phones, tablets and touchscreens. Touch rows are 46 px.
@export_enum("Auto:-1", "Compact:0", "Comfortable:1", "Touch:2") var density: int = -1
@export_range(0.5, 3.0, 0.05) var ui_scale: float = 1.0
## Shape of check boxes, switches and BSToggle: square, soft corners, or round.
@export_enum("Square:0", "Soft:1", "Round:2") var toggle_shape: int = 0

@export_group("Accent and status")
@export var accent: Color = BSTokens.DEF_ACCENT
@export var success: Color = BSTokens.DEF_SUCCESS
@export var warning: Color = BSTokens.DEF_WARNING
@export var danger: Color = BSTokens.DEF_DANGER
@export var info: Color = BSTokens.DEF_INFO

@export_group("Surfaces")
## Window clear colour; the deepest layer.
@export var screen: Color = BSTokens.DEF_SCREEN
## Inset wells: text fields, slider tracks.
@export var field: Color = BSTokens.DEF_FIELD
@export var base: Color = BSTokens.DEF_BASE
@export var panel: Color = BSTokens.DEF_PANEL
@export var control_lo: Color = BSTokens.DEF_CONTROL_LO
## Buttons at rest.
@export var control: Color = BSTokens.DEF_CONTROL
@export var control_hi: Color = BSTokens.DEF_CONTROL_HI
@export var line: Color = BSTokens.DEF_LINE
@export var line_strong: Color = BSTokens.DEF_LINE_STRONG
@export var line_hover: Color = BSTokens.DEF_LINE_HOVER
## Translucent wash drawn over hovered rows.
@export var hover_tint: Color = BSTokens.DEF_HOVER_TINT

@export_group("Text")
@export var text: Color = BSTokens.DEF_TEXT
## Hovered and pressed text.
@export var text_hi: Color = BSTokens.DEF_TEXT_HI
@export var text_dim: Color = BSTokens.DEF_TEXT_DIM
@export var text_faint: Color = BSTokens.DEF_TEXT_FAINT
@export var text_off: Color = BSTokens.DEF_TEXT_OFF

@export_group("Typography")
## System fonts tried in order. Ignored when a font is assigned below.
@export var font_names: PackedStringArray = PackedStringArray(["Inter", "SF Pro Text", "Roboto", "Segoe UI", "Noto Sans", "Helvetica Neue", "Arial"])
## Drag a .ttf/.otf here to use your own font.
@export var font_regular: Font
@export var font_bold: Font
@export_range(-4, 8, 1) var font_size_offset: int = 0
## Equal-width digits, so values do not shift while being scrubbed.
@export var tabular_numbers: bool = true

@export_group("Tools")
@export_tool_button("Bake theme (.tres)", "Save") var bake_action = bake_theme


## Loads one of the presets shipped in presets/. Returns a default preset if
## the file cannot be found.
static func builtin(id: String) -> BSPreset:
    var base_dir := (BSPreset.new().get_script() as Script).resource_path.get_base_dir()
    var path := "%s/presets/%s.tres" % [base_dir, id]
    if ResourceLoader.exists(path):
        var r := load(path)
        if r is BSPreset:
            return r as BSPreset
    return BSPreset.new()


## Pushes this preset into [BSTokens]. Call it before building anything.
func apply() -> void:
    BSTokens.configured = true
    BSTokens.density = BSTokens.resolve_density(density as BSTokens.Density)
    BSTokens.ui_scale = ui_scale
    BSTokens.toggle_shape = toggle_shape
    BSTokens.accent = accent
    BSTokens.SUCCESS = success
    BSTokens.WARNING = warning
    BSTokens.DANGER = danger
    BSTokens.INFO = info
    BSTokens.VOID = screen
    BSTokens.FIELD = field
    BSTokens.BASE = base
    BSTokens.PANEL = panel
    BSTokens.CONTROL_LO = control_lo
    BSTokens.CONTROL = control
    BSTokens.CONTROL_HI = control_hi
    BSTokens.LINE = line
    BSTokens.LINE_STRONG = line_strong
    BSTokens.LINE_HOVER = line_hover
    BSTokens.HOVER_TINT = hover_tint
    BSTokens.TEXT = text
    BSTokens.TEXT_HI = text_hi
    BSTokens.TEXT_DIM = text_dim
    BSTokens.TEXT_FAINT = text_faint
    BSTokens.TEXT_OFF = text_off
    BSTokens.font_names = font_names
    BSTokens.font_regular_override = font_regular
    BSTokens.font_bold_override = font_bold
    BSTokens.font_size_offset = font_size_offset
    BSTokens.tabular_numbers = tabular_numbers
    BSTokens.reset_fonts()


## Applies this preset and returns a freshly built Theme.
func build_theme() -> Theme:
    apply()
    return BSTheme.build()


## Saves a plain Theme resource next to this preset (or into baked/).
func bake_theme() -> void:
    var t := build_theme()
    var path := "res://basalt_ui/baked/basalt_theme.tres"
    if not resource_path.is_empty() and not "::" in resource_path:
        path = resource_path.get_basename() + "_theme.tres"
    DirAccess.make_dir_recursive_absolute(path.get_base_dir())
    var err := ResourceSaver.save(t, path)
    if err != OK:
        push_error("Basalt: could not save theme to %s (error %d)" % [path, err])
        return
    print("Basalt: baked theme saved to ", path)
    # EditorInterface is looked up by name so exported games still parse.
    if Engine.is_editor_hint() and Engine.has_singleton("EditorInterface"):
        var ei: Object = Engine.get_singleton("EditorInterface")
        ei.call("get_resource_filesystem").call("scan")
