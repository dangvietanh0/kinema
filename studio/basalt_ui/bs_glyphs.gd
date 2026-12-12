class_name BSGlyphs
extends RefCounted
## Built-in icon set: 64 line glyphs on a 24 unit grid, square caps and mitred joins to match
## the squared look. They are stored as SVG fragments and rasterised on demand at the
## exact pixel size needed, so they stay crisp at any density. Icons are white; tint them
## with a control's icon colour or [member BSIcon.tint].
##
##     var tex := BSGlyphs.texture("search", 20)


const NAMES := [
    "plus",
    "minus",
    "close",
    "check",
    "search",
    "menu",
    "more_horizontal",
    "more_vertical",
    "grip",
    "chevron_down",
    "chevron_up",
    "chevron_left",
    "chevron_right",
    "arrow_left",
    "arrow_right",
    "arrow_up",
    "arrow_down",
    "external",
    "home",
    "folder",
    "file",
    "image",
    "layers",
    "cube",
    "tag",
    "bookmark",
    "calendar",
    "clock",
    "user",
    "bell",
    "star",
    "heart",
    "grid",
    "list",
    "filter",
    "sliders",
    "trash",
    "edit",
    "copy",
    "save",
    "download",
    "upload",
    "link",
    "share",
    "send",
    "refresh",
    "undo",
    "redo",
    "move",
    "eye",
    "eye_off",
    "lock",
    "unlock",
    "info",
    "warning",
    "error",
    "help",
    "play",
    "pause",
    "stop",
    "volume",
    "mic",
    "sun",
    "moon",
]

const _HEAD := '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="%d" height="%d"><g fill="none" stroke="#ffffff" stroke-width="%.2f" stroke-linecap="square" stroke-linejoin="miter">%s</g></svg>'

const _BODY := {
    "plus": '<path d="M12 4v16M4 12h16"/>',
    "minus": '<path d="M4 12h16"/>',
    "close": '<path d="M5 5l14 14M19 5L5 19"/>',
    "check": '<path d="M4 12.5l5.5 5.5L20 7"/>',
    "search": '<circle cx="10" cy="10" r="6"/><path d="M14.5 14.5L20 20"/>',
    "menu": '<path d="M4 6h16M4 12h16M4 18h16"/>',
    "more_horizontal": '<rect x="3.5" y="10.5" width="3" height="3" fill="#ffffff" stroke="none"/><rect x="10.5" y="10.5" width="3" height="3" fill="#ffffff" stroke="none"/><rect x="17.5" y="10.5" width="3" height="3" fill="#ffffff" stroke="none"/>',
    "more_vertical": '<rect x="10.5" y="3.5" width="3" height="3" fill="#ffffff" stroke="none"/><rect x="10.5" y="10.5" width="3" height="3" fill="#ffffff" stroke="none"/><rect x="10.5" y="17.5" width="3" height="3" fill="#ffffff" stroke="none"/>',
    "grip": '<rect x="8" y="5" width="3" height="3" fill="#ffffff" stroke="none"/><rect x="13" y="5" width="3" height="3" fill="#ffffff" stroke="none"/><rect x="8" y="10.5" width="3" height="3" fill="#ffffff" stroke="none"/><rect x="13" y="10.5" width="3" height="3" fill="#ffffff" stroke="none"/><rect x="8" y="16" width="3" height="3" fill="#ffffff" stroke="none"/><rect x="13" y="16" width="3" height="3" fill="#ffffff" stroke="none"/>',
    "chevron_down": '<path d="M5 9l7 7 7-7"/>',
    "chevron_up": '<path d="M5 15l7-7 7 7"/>',
    "chevron_left": '<path d="M15 5l-7 7 7 7"/>',
    "chevron_right": '<path d="M9 5l7 7-7 7"/>',
    "arrow_left": '<path d="M20 12H4M11 5l-7 7 7 7"/>',
    "arrow_right": '<path d="M4 12h16M13 5l7 7-7 7"/>',
    "arrow_up": '<path d="M12 20V4M5 11l7-7 7 7"/>',
    "arrow_down": '<path d="M12 4v16M5 13l7 7 7-7"/>',
    "external": '<path d="M14 4h6v6M20 4l-9 9M18 14v6H4V6h6"/>',
    "home": '<path d="M3 11l9-8 9 8M5 10v11h5v-6h4v6h5V10"/>',
    "folder": '<path d="M3 6h6l2 2h10v12H3z"/>',
    "file": '<path d="M6 3h8l4 4v14H6zM14 3v4h4"/>',
    "image": '<path d="M3 5h18v14H3zM3 17l5-5 4 4 3-3 6 6"/><circle cx="16" cy="9.5" r="1.6" fill="#ffffff" stroke="none"/>',
    "layers": '<path d="M12 3l9 5-9 5-9-5zM3 12l9 5 9-5M3 16l9 5 9-5"/>',
    "cube": '<path d="M12 3l8 4.5v9L12 21l-8-4.5v-9zM12 12l8-4.5M12 12v9M12 12L4 7.5"/>',
    "tag": '<path d="M3 3h9l9 9-9 9-9-9z"/><rect x="7" y="7" width="3" height="3" fill="#ffffff" stroke="none"/>',
    "bookmark": '<path d="M6 3h12v18l-6-5-6 5z"/>',
    "calendar": '<path d="M3 5h18v16H3zM3 10h18M8 3v4M16 3v4"/>',
    "clock": '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 3"/>',
    "user": '<circle cx="12" cy="8" r="4"/><path d="M4 21v-2a5 5 0 0 1 5-5h6a5 5 0 0 1 5 5v2"/>',
    "bell": '<path d="M6 17v-6a6 6 0 0 1 12 0v6l2 2H4zM10 21h4"/>',
    "star": '<path d="M12 3l2.8 5.9 6.2.9-4.5 4.4 1 6.3-5.5-3-5.6 3 1.1-6.3L3 9.8l6.2-.9z"/>',
    "heart": '<path d="M12 20S3 14.5 3 8.5A4.5 4.5 0 0 1 12 6a4.5 4.5 0 0 1 9 2.5C21 14.5 12 20 12 20z"/>',
    "grid": '<path d="M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z"/>',
    "list": '<path d="M9 6h12M9 12h12M9 18h12"/><rect x="3" y="5" width="3" height="2" fill="#ffffff" stroke="none"/><rect x="3" y="11" width="3" height="2" fill="#ffffff" stroke="none"/><rect x="3" y="17" width="3" height="2" fill="#ffffff" stroke="none"/>',
    "filter": '<path d="M3 5h18l-7 8v6l-4 2v-8z"/>',
    "sliders": '<path d="M4 7h9M17 7h3M4 17h3M11 17h9"/><rect x="13" y="4.5" width="4" height="5"/><rect x="7" y="14.5" width="4" height="5"/>',
    "trash": '<path d="M4 6h16M9 6V3h6v3M6 6l1 15h10l1-15M10 10v7M14 10v7"/>',
    "edit": '<path d="M4 20l1.2-5L16.5 3.7l4 4L9.2 19zM14 6.2l3.8 3.8"/>',
    "copy": '<path d="M8 8h12v12H8zM16 8V4H4v12h4"/>',
    "save": '<path d="M4 4h13l3 3v13H4zM8 4v5h8V4M8 20v-6h8v6"/>',
    "download": '<path d="M12 4v11M7 11l5 5 5-5M4 20h16"/>',
    "upload": '<path d="M12 16V5M7 9l5-5 5 5M4 20h16"/>',
    "link": '<path d="M10 14l4-4M8 11l-3 3a3 3 0 0 0 4 4l3-3M16 13l3-3a3 3 0 0 0-4-4l-3 3"/>',
    "share": '<circle cx="6" cy="12" r="2.5"/><circle cx="18" cy="6" r="2.5"/><circle cx="18" cy="18" r="2.5"/><path d="M8.2 10.8l7.6-3.6M8.2 13.2l7.6 3.6"/>',
    "send": '<path d="M21 3L3 11l7 3 3 7zM10 14L21 3"/>',
    "refresh": '<path d="M20 12a8 8 0 1 1-2.5-5.8M20 4v5h-5"/>',
    "undo": '<path d="M9 14L4 9l5-5M4 9h10a6 6 0 0 1 0 12h-4"/>',
    "redo": '<path d="M15 14l5-5-5-5M20 9H10a6 6 0 0 0 0 12h4"/>',
    "move": '<path d="M12 3v18M3 12h18M9 6l3-3 3 3M9 18l3 3 3-3M6 9l-3 3 3 3M18 9l3 3-3 3"/>',
    "eye": '<path d="M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12z"/><circle cx="12" cy="12" r="3"/>',
    "eye_off": '<path d="M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12zM4 4l16 16"/>',
    "lock": '<path d="M5 11h14v10H5zM8 11V7a4 4 0 0 1 8 0v4"/>',
    "unlock": '<path d="M5 11h14v10H5zM8 11V7a4 4 0 0 1 7.5-2"/>',
    "info": '<circle cx="12" cy="12" r="9"/><path d="M12 11v6"/><rect x="11" y="7" width="2" height="2" fill="#ffffff" stroke="none"/>',
    "warning": '<path d="M12 3l10 18H2zM12 10v5"/><rect x="11" y="17.5" width="2" height="2" fill="#ffffff" stroke="none"/>',
    "error": '<circle cx="12" cy="12" r="9"/><path d="M9 9l6 6M15 9l-6 6"/>',
    "help": '<circle cx="12" cy="12" r="9"/><path d="M9.5 9.5a2.5 2.5 0 1 1 3.5 2.3c-.7.4-1 1-1 1.7v.5"/><rect x="11" y="16.5" width="2" height="2" fill="#ffffff" stroke="none"/>',
    "play": '<path d="M7 4l13 8-13 8z" fill="#ffffff" stroke="none"/>',
    "pause": '<rect x="6" y="4" width="4" height="16" fill="#ffffff" stroke="none"/><rect x="14" y="4" width="4" height="16" fill="#ffffff" stroke="none"/>',
    "stop": '<rect x="5" y="5" width="14" height="14" fill="#ffffff" stroke="none"/>',
    "volume": '<path d="M3 9h4l5-4v14l-5-4H3zM16 8a5 5 0 0 1 0 8M19 5a9 9 0 0 1 0 14"/>',
    "mic": '<path d="M9 3h6v10a3 3 0 0 1-6 0zM5 11a7 7 0 0 0 14 0M12 18v3"/>',
    "sun": '<circle cx="12" cy="12" r="4"/><path d="M12 2v3M12 19v3M2 12h3M19 12h3M5 5l2 2M17 17l2 2M19 5l-2 2M7 17l-2 2"/>',
    "moon": '<path d="M20 14.5A8.5 8.5 0 0 1 9.5 4 8.5 8.5 0 1 0 20 14.5z"/>',
}

static var _cache: Dictionary = {}


static func has(glyph: String) -> bool:
    return _BODY.has(glyph)


## Comma-separated list for property hints.
static func names_hint() -> String:
    return ",".join(NAMES)


## Same list with a leading "none", for properties where an icon is optional.
static func names_hint_optional() -> String:
    return "none," + ",".join(NAMES)


## White glyph rasterised at [param px] by [param px]. [param weight] is the stroke
## width in grid units (2 = regular, 1.5 = light, 2.5 = bold). Returns null for an
## unknown name.
static func texture(glyph: String, px: int, weight: float = 2.0) -> Texture2D:
    if not _BODY.has(glyph) or px <= 0:
        return null
    var key := "%s:%d:%.2f" % [glyph, px, weight]
    if _cache.has(key):
        return _cache[key]
    var svg: String = _HEAD % [px, px, weight, _BODY[glyph]]
    var img := Image.new()
    if img.load_svg_from_string(svg) != OK or img.is_empty():
        push_warning("Basalt: could not rasterise glyph '%s'" % glyph)
        return null
    var tex := ImageTexture.create_from_image(img)
    _cache[key] = tex
    return tex
