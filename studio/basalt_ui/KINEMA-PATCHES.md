# Kinema patches to vendored Basalt

`res://basalt_ui/` is a vendored copy of Basalt and is treated as read-only. This
file is the only place where a local patch is allowed, and every patch is listed
here so a re-vendor is mechanical.

## Patched files

### `controls/bs_segmented.gd` — additive selected-state colours

Kinema's active state is a filled surface plus a bright underline, never the
Basalt accent with dark glyphs. Rather than fork the control, three optional
colours and one hover switch were added. Every property is defaulted to a
sentinel that reproduces Basalt's original behaviour exactly, so existing call
sites are untouched.

| Property | Type | Default | Meaning |
|---|---|---|---|
| `selected_fill` | `Color` | `Color(-1, -1, -1, -1)` | Selected background. Alpha < 0 keeps `BSTokens.accent`. |
| `selected_text` | `Color` | `Color(-1, -1, -1, -1)` | Selected glyph colour. Alpha < 0 keeps `BSTokens.on_accent()`. |
| `selected_underline` | `Color` | `Color(0, 0, 0, 0)` | 2 px bar on the bottom edge of the selected cell. Drawn only when alpha > 0. |
| `hover_enabled` | `bool` | `true` | When false, hover and press never paint the `CONTROL_HI` cell and `_hover` resets to -1. |

Sentinel rules: `selected_fill`/`selected_text` fall back when alpha is
negative (so `Color(-1,-1,-1,-1)` is "unset"), and `selected_underline` is
unset at alpha 0. The defaults therefore render byte-identical to unpatched
Basalt for every call site that does not opt in.

Only `WorkspaceBar._segments` opts in (`studio/src/ui/components/workspace_bar.gd`,
`_bind()`): `SURFACE_ACTIVE` fill, `TEXT` glyphs, `FOCUS_BRIGHT` underline, and
`hover_enabled = not touch_mode`.

## Re-vendor procedure

1. Copy the upstream Basalt tree into `res://basalt_ui/` **without** deleting
   this manifest, for example:

   ```sh
   rsync -a --exclude KINEMA-PATCHES.md <upstream>/basalt_ui/ studio/basalt_ui/
   ```

   A wholesale directory replace must move this file aside first and put it
   back afterwards. Losing the manifest silently turns a documented patch into
   an unexplained fork, so restore it before the first commit of the re-vendor.
2. Reapply the patch to `controls/bs_segmented.gd`:
   - Re-add the four exported properties (`selected_fill`, `selected_text`,
     `selected_underline`, `hover_enabled`) with the sentinel defaults in the
     table above; each setter only assigns and calls `queue_redraw()`, and the
     `hover_enabled` setter also clears `_hover`.
   - In `_draw()`, the selected branch becomes
     `bg = selected_fill if selected_fill.a >= 0.0 else BSTokens.accent` and
     `fg = selected_text if selected_text.a >= 0.0 else BSTokens.on_accent()`;
     the hover/press branch becomes
     `elif hover_enabled and (_pressed == i or _hover == i):`.
   - After `_draw_content(...)`, draw the underline for a selected cell when
     `selected_underline.a > 0.0`:
     `draw_rect(Rect2(r.position.x, r.end.y - 2.0, r.size.x, 2.0), selected_underline)`.
   - In `_gui_input()`, the `InputEventMouseMotion` hover index becomes
     `_index_at(...) if hover_enabled else -1`.
3. Run `scripts/prepare-basalt.sh --check` (expect `CLASS CACHE OK: 22 classes`)
   and the `feedback_chrome`, `shell`, `smoke` and `layout` suites.

If upstream ever grows an equivalent selected-fill / underline API, delete the
patch and point `WorkspaceBar._bind()` at the new properties instead.
