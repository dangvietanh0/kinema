class_name BSIcons
extends RefCounted
## Procedural icons.
##
## Godot draws check boxes, switches and arrows from textures. Instead of
## shipping PNGs that blur at other densities, Basalt paints them into an
## Image at the exact pixel size the current density needs. Square edges are
## written as whole pixels; only diagonals are anti-aliased.


## Tiny software painter. Coordinates are in pixels.
class Painter:
    var img: Image
    var w: int
    var h: int

    func _init(p_w: int, p_h: int) -> void:
        w = p_w
        h = p_h
        img = Image.create_empty(p_w, p_h, false, Image.FORMAT_RGBA8)

    func rect(x: int, y: int, rw: int, rh: int, c: Color) -> void:
        img.fill_rect(Rect2i(x, y, rw, rh), c)

    func _blend(x: int, y: int, c: Color, coverage: float) -> void:
        if coverage <= 0.0 or x < 0 or y < 0 or x >= w or y >= h:
            return
        var src := Color(c.r, c.g, c.b, c.a * minf(coverage, 1.0))
        img.set_pixel(x, y, src.blend(img.get_pixel(x, y)))

    ## Anti-aliased line with round caps.
    func line(a: Vector2, b: Vector2, thickness: float, c: Color) -> void:
        var x0 := maxi(0, int(floorf(minf(a.x, b.x) - thickness - 1.0)))
        var x1 := mini(w - 1, int(ceilf(maxf(a.x, b.x) + thickness + 1.0)))
        var y0 := maxi(0, int(floorf(minf(a.y, b.y) - thickness - 1.0)))
        var y1 := mini(h - 1, int(ceilf(maxf(a.y, b.y) + thickness + 1.0)))
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                var p := Vector2(x + 0.5, y + 0.5)
                var q := Geometry2D.get_closest_point_to_segment(p, a, b)
                _blend(x, y, c, thickness * 0.5 + 0.5 - p.distance_to(q))

    func disc(center: Vector2, r: float, c: Color) -> void:
        for y in range(h):
            for x in range(w):
                var d := Vector2(x + 0.5, y + 0.5).distance_to(center)
                _blend(x, y, c, r + 0.5 - d)

    ## Anti-aliased rounded rectangle (signed-distance field).
    func rrect(x: float, y: float, rw: float, rh: float, r: float, c: Color) -> void:
        var cx := x + rw * 0.5
        var cy := y + rh * 0.5
        var hx := rw * 0.5 - r
        var hy := rh * 0.5 - r
        for py in range(maxi(0, int(floorf(y)) - 1), mini(h, int(ceilf(y + rh)) + 1)):
            for px in range(maxi(0, int(floorf(x)) - 1), mini(w, int(ceilf(x + rw)) + 1)):
                var qx := absf(px + 0.5 - cx) - hx
                var qy := absf(py + 0.5 - cy) - hy
                var d := Vector2(maxf(qx, 0.0), maxf(qy, 0.0)).length() + minf(maxf(qx, qy), 0.0) - r
                _blend(px, py, c, 0.5 - d)

    ## Rounded rectangle with a one pixel outline.
    func rbox(x: float, y: float, rw: float, rh: float, r: float, edge: Color, fill: Color) -> void:
        rrect(x, y, rw, rh, r, edge)
        rrect(x + 1.0, y + 1.0, rw - 2.0, rh - 2.0, maxf(r - 1.0, 0.0), fill)

    func texture() -> ImageTexture:
        return ImageTexture.create_from_image(img)


static func _dim(c: Color) -> Color:
    return c.lerp(BSTokens.PANEL, 0.6)


## Corner radius for a toggle shape: 0 square, 1 soft, 2 round.
static func shape_radius(shape: int, w: float, h: float) -> float:
    match shape:
        1:
            return minf(w, h) * 0.22
        2:
            return minf(w, h) * 0.5
    return 0.0


## Check box in the current [member BSTokens.toggle_shape]. Used by CheckBox,
## Tree and PopupMenu.
static func checkbox(px: int, checked: bool, disabled: bool = false, indeterminate: bool = false) -> Texture2D:
    var p := Painter.new(px, px)
    var on := checked or indeterminate
    var edge := BSTokens.accent if on else BSTokens.TEXT_FAINT
    var fill := BSTokens.accent if on else BSTokens.FIELD
    var mark := BSTokens.on_accent()
    if disabled:
        edge = _dim(edge)
        fill = _dim(fill)
        mark = _dim(mark)
    var r := shape_radius(BSTokens.toggle_shape, px, px)
    if r > 0.0:
        p.rbox(0.0, 0.0, px, px, r, edge, fill)
    else:
        p.rect(0, 0, px, px, edge)
        p.rect(1, 1, px - 2, px - 2, fill)
    var u := float(px)
    var th := maxf(1.6, u * 0.11)
    if indeterminate:
        var inset := roundi(u * 0.27)
        p.rect(inset, roundi(u * 0.5) - 1, px - inset * 2, 2, mark)
    elif checked:
        p.line(Vector2(u * 0.25, u * 0.52), Vector2(u * 0.43, u * 0.70), th, mark)
        p.line(Vector2(u * 0.43, u * 0.70), Vector2(u * 0.76, u * 0.30), th, mark)
    return p.texture()


## Round radio mark. Only used when a CheckBox belongs to a ButtonGroup.
static func radio(px: int, checked: bool, disabled: bool = false) -> Texture2D:
    var p := Painter.new(px, px)
    var c := Vector2(px * 0.5, px * 0.5)
    var r := px * 0.5 - 0.5
    var edge := BSTokens.accent if checked else BSTokens.TEXT_FAINT
    var fill := BSTokens.accent if checked else BSTokens.FIELD
    var dot := BSTokens.on_accent()
    if disabled:
        edge = _dim(edge)
        fill = _dim(fill)
        dot = _dim(dot)
    p.disc(c, r, edge)
    p.disc(c, r - 1.0, fill)
    if checked:
        p.disc(c, r * 0.36, dot)
    return p.texture()


## Switch for CheckButton, in the current [member BSTokens.toggle_shape].
## [param px] is the height; the width is twice that.
static func switch_icon(px: int, on: bool, disabled: bool = false) -> Texture2D:
    var w := px * 2
    var p := Painter.new(w, px)
    var edge := BSTokens.accent if on else BSTokens.TEXT_FAINT
    var track := BSTokens.accent if on else BSTokens.FIELD
    var knob := BSTokens.on_accent() if on else BSTokens.TEXT_DIM
    if disabled:
        edge = _dim(edge)
        track = _dim(track)
        knob = _dim(knob)
    var shape := BSTokens.toggle_shape
    var m := maxi(3, roundi(px * 0.2))
    var k := px - m * 2
    var kx := (w - m - k) if on else m
    var r := shape_radius(shape, w, px)
    if r > 0.0:
        p.rbox(0.0, 0.0, w, px, r, edge, track)
    else:
        p.rect(0, 0, w, px, edge)
        p.rect(1, 1, w - 2, px - 2, track)
    if shape == 2:
        p.disc(Vector2(kx + k * 0.5, m + k * 0.5), k * 0.5, knob)
    elif shape == 1:
        p.rrect(kx, m, k, k, k * 0.22, knob)
    else:
        p.rect(kx, m, k, k, knob)
    return p.texture()


## Chevron. dir: 0 down, 1 right, 2 up, 3 left.
static func chevron(px: int, dir: int, c: Color = Color.WHITE) -> Texture2D:
    var u := float(px)
    var pts: Array[Vector2]
    match dir:
        0:
            pts = [Vector2(0.28, 0.38), Vector2(0.5, 0.62), Vector2(0.72, 0.38)]
        1:
            pts = [Vector2(0.38, 0.28), Vector2(0.62, 0.5), Vector2(0.38, 0.72)]
        2:
            pts = [Vector2(0.28, 0.62), Vector2(0.5, 0.38), Vector2(0.72, 0.62)]
        _:
            pts = [Vector2(0.62, 0.28), Vector2(0.38, 0.5), Vector2(0.62, 0.72)]
    var p := Painter.new(px, px)
    var th := maxf(1.5, u * 0.11)
    p.line(pts[0] * u, pts[1] * u, th, c)
    p.line(pts[1] * u, pts[2] * u, th, c)
    return p.texture()


## Stacked up/down chevrons for SpinBox.
static func updown(px: int, c: Color) -> Texture2D:
    var u := float(px)
    var p := Painter.new(px, px)
    var th := maxf(1.5, u * 0.11)
    p.line(Vector2(0.3, 0.40) * u, Vector2(0.5, 0.22) * u, th, c)
    p.line(Vector2(0.5, 0.22) * u, Vector2(0.7, 0.40) * u, th, c)
    p.line(Vector2(0.3, 0.60) * u, Vector2(0.5, 0.78) * u, th, c)
    p.line(Vector2(0.5, 0.78) * u, Vector2(0.7, 0.60) * u, th, c)
    return p.texture()


static func close(px: int, c: Color) -> Texture2D:
    var u := float(px)
    var p := Painter.new(px, px)
    var th := maxf(1.5, u * 0.11)
    p.line(Vector2(0.28, 0.28) * u, Vector2(0.72, 0.72) * u, th, c)
    p.line(Vector2(0.72, 0.28) * u, Vector2(0.28, 0.72) * u, th, c)
    return p.texture()


## Slider handle: a flat block with a one-pixel keyline so it still reads
## when it sits on top of the accent-coloured fill.
static func grabber(w: int, h: int, c: Color) -> Texture2D:
    var p := Painter.new(w, h)
    p.rect(0, 0, w, h, BSTokens.BASE)
    p.rect(1, 1, w - 2, h - 2, c)
    return p.texture()


static func tick(w: int, h: int, c: Color) -> Texture2D:
    var p := Painter.new(w, h)
    p.rect(0, 0, w, h, c)
    return p.texture()
