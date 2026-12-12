# Kinema Studio 0.2.0 — Professional UI rebuild

**Date:** 2026-11-10
**Status:** Design, awaiting approval
**Supersedes:** the shell contract in
`docs/superpowers/specs/2026-11-04-kinema-0.1.5-design.md` §5 (W1) wherever the
two disagree. Every other 0.1.5 contract — document format 4 semantics, rig
behavior, render behavior, media, undo, tests — remains binding.
**Freeze point:** `e06a994` (0.1.5). Backup tag
`backup-pre-ui-rebuild-0.1.5`, branch `backup/pre-ui-rebuild-0.1.5`, archive
`/tmp/opencode/kinema-backups/kinema-0.1.5-pre-ui-rebuild.tar.gz`.

---

## 1. Intent

Kinema Studio's interface is almost entirely generated at runtime. That made
0.1.5 fast to ship, but it has three costs the owner now wants removed:

1. **The editor cannot be edited.** Nothing in the UI exists in a `.tscn`, so
   moving a panel or changing a margin means editing a 4,500-line script.
2. **The workspace model no longer matches the work.** Modeling and animation
   are one activity in practice, yet they live in two full-screen workspaces.
   Rigging and rendering are occasional overlays, yet they also own full
   workspaces and steal the viewport.
3. **Chrome is heavier than the work.** Five equal tabs, always-visible panels
   and a permanent transport compete with the viewport on a phone.

The rebuild replaces the shell with three scene-authored, drag-and-drop editable
workspaces — **Scene**, **Graph Editor**, **Material Editor** — uses the Basalt
UI kit for chrome, and turns Rig and Render into floating panels. Every feature
and every verified 0.1.5 behavior is preserved; none is faked.

The reference images in `/root/bocucgiaodien.zip` are layout simulations, not a
pixel spec. Their binding notes:

- keep the viewport large;
- separate editors that do not need the viewport in parallel (the graph editor);
- the Material Editor owns the saved-material library;
- add space-saving panels if useful, but never cram everything onto one screen;
- every panel can expand and collapse.

## 2. Goals

- Three workspaces, switched from one control: **Scene** (modeling + animation),
  **Graph Editor** (curves and saved graphs), **Material Editor** (saved-material
  library + material editing).
- **Rig** and **Render** are floating, collapsible panels over the Scene
  viewport — not workspaces.
- The UI is authored in `.tscn` files and remains editable by drag and drop in
  the Godot editor.
- Basalt UI is the chrome kit: panels, buttons, segmented controls, list rows,
  sections, toggles, fields, badges. Domain canvases (viewport, timeline, curve
  graph, color picker) stay custom-drawn with Basalt tokens.
- Every panel has an explicit expanded/collapsed state; state and geometry
  survive workspace switches and app restarts.
- The timeline accepts graphs saved in the Graph Editor through real drag/drop
  targets. The primary assignment path is the Scene timeline's Assign graph
  control + saved-graph picker; drag from a card to a Graph strip row is the
  accelerator. Graph selection is disabled with a reason when no valid drop
  target exists.
- No feature, test, or completed behavior from 0.1.5 is removed. Legacy
  workspace IDs keep working through a mapping layer.
- All 16 suites plus parse stay green; new suites cover scenes, Basalt tokens,
  saved graphs, and panel behavior.
- CI still builds `assembleStandardDebug`, `arm64-v8a`, package
  `studio.kinema.app`.

## 3. Non-goals

- Rewriting the document, rig, media, render or material engines.
- Replacing custom canvases with Basalt widgets. Basalt has no timeline, curve
  editor or viewport; inventing Basalt versions would be fake UI.
- Adding new modeling, animation, material or render capabilities beyond the
  saved-graph library needed by the timeline requirement.
- A light theme. Pure black remains the only theme.
- Changing the GDScript style, project structure, or the Android build beyond
  the version bump.
- Mounting the orphaned-but-tested sheets (`clip_sheet`, `layer_sheet`,
  `strip_sheet`, `media_lanes`, `audio_sheet`, `video_reference_panel`,
  `clip_lane`). They remain in the tree with their tests, exactly as in 0.1.5.

## 4. Anti-goals

The rebuild fails if any of these is true:

- a 0.1.5 feature becomes unreachable, or a control exists but does nothing;
- the UI is still code-built at runtime, so the editor cannot drag it;
- the viewport is buried under permanent panels;
- fake skeleton, fake saved graphs, fake materials, or placeholder panels;
- a test is deleted or weakened to make the rebuild pass;
- the Android build stops producing the same package/ABI.

## 5. Binding constraints

### 5.1 Product and platform

- Touch-first Android 15–17, landscape priority, 44 dp touch targets.
- Also usable with a mouse/keyboard on desktop; desktop controls stay 28–36 dp
  and are exempt from the touch floor through the existing
  `Kit.exempt_from_hit_floor` convention.
- Pure black `#000000` window and stage. Elevation ladder `#060606` /
  `#0C0C0C` / `#121212`; hairlines `#242424` / `#3C3C3C`; control borders
  `#666666` only where a control boundary must clear 3:1.
- IBM Plex Sans (400/500/600) and IBM Plex Mono for numerals.
- Red (`#E5706B`) only for destructive actions and errors. Everything else is
  luminance. No blue accent, no coloured chrome.
- Imported GLB/OBJ skeletons are whatever Godot's runtime `Skeleton3D`
  exposes. The UI never fabricates a skeleton or bones; when an import produces
  none, the existing reason is shown and rig Edit stays disabled.
- Square language: radii 0 (panels), 2 (controls), 4 (floating panels). One
  pixel lines. No shadows, gradients, or glass.
- Font scale: 11 caption, 12 body, 13 emphasis, 15 title, 18 page; mono 11/12;
  ruler ticks 10 only on canvases.
- Motion: 0.10 fast / 0.16 base; collapse 0.12; no bounce.

### 5.2 Technical

- Godot 4.7.2 stable, arm64 Linux binary at
  `/tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64`.
- Basalt must live at exactly `res://basalt_ui/`: its icons and
  `BSPreset.builtin()` hard-code that path.
- Basalt declares 22 `class_name`s. The project has none today because the
  Android build stages raw files with **no editor import pass**. Without
  `res://.godot/global_script_class_cache.cfg`, every Basalt cross-reference
  fails to parse (verified: `Could not find type "BSSheet"`). The cache is
  therefore generated from the vendored sources, committed at
  `studio/android/class_cache/global_script_class_cache.cfg`, copied into
  `studio/.godot/` for local tests by `scripts/prepare-basalt.sh`, and staged
  into `assets/.godot/` by `scripts/stage-android.sh`. A test fails if the
  cache does not list exactly the current Basalt classes. This changes staged
  content, not the engine build.
- `BSThemeApplier` is a runtime theme; it is not saved into `.tscn`. Exactly one
  applier exists, at the root of `main.tscn`.
- No new autoloads. `Kit`, `Prefs`, `Store`, `Gfx`, `Perf` and the existing
  globals keep their names.
- Project format: additive graph library; `FORMAT_VERSION` becomes 5 with a
  backward-compatible loader. A file with a higher format is refused with a
  clear message rather than half-loaded.
- Every signal connection is made in code (`_bind()`), guarded with
  `is_connected`. Scenes are structure and style; behavior stays testable.
- Tests may instantiate panel scripts directly (`.new()`), as several suites do
  today. Every **migrated panel** therefore keeps a code fallback that builds
  the same structure when the scene is absent. The shell and workspace scenes
  are scene-only: `editor.gd`, `scene_workspace.gd`, `graph_workspace.gd` and
  `material_workspace.gd` require their `.tscn`. Tests that boot the whole
  editor load `res://src/app/editor.tscn` (or `main.tscn`) instead of calling
  `editor.gd.new()`; their assertions do not change.

### 5.3 Ownership and workflow

- Work happens in the `feat/professional-rebuild` worktree only.
- TDD: failing test first for every behavior change; watch it fail for the
  intended reason.
- The 0.1.5 tag/branch/PR stay untouched.
- The 0.1.5 design doc remains the feature authority. Where this document
  changes a shell rule, it says so.

## 6. Approaches considered

### A. One-off converter + new scene shell (chosen)

Build a headless capture tool that instantiates the existing panels, strips
runtime-only children, assigns `owner` recursively and saves a `PackedScene`.
Add a validator that refuses scenes with missing owners, unresolved `%Names`,
runtime nodes, or structure that disagrees with the code fallback. Refactor each
panel to build-if-absent / bind-only, then capture it. Author the new shell and
the two new workspaces fresh in `.tscn`.

Why it wins: it preserves the exact existing panel structure (fidelity) without
a manual rewrite, keeps all behavior in scripts, and produces genuinely editable
scenes. The fallback keeps direct-instantiation tests working. The converter is
throwaway; after capture, scenes are the source of truth and are edited by hand.

Cost: every panel needs a `_ready()` split, and the converter needs a validator
strong enough to catch silent omissions. Bounded and testable.

### B. Manual authoring of every scene from scratch

Highest cleanliness, but it re-implements hundreds of controls by hand while
16 suites assert their exact structure. The behavior-drift and regression risk is
far larger than the converter risk. Rejected.

### C. Basalt reskin only, keep the code-built shell

Fastest visual change, but it fails the primary requirement: the UI must remain
editable in the Godot editor. Rejected.

## 7. Target layout

### 7.1 Shell bands

```
┌────────────────────────────────────────────────────────────────────┐
│ ‹ │ Scene Graph Material ││ icon tools (horizontal scroll) │ ↶ ↷ 💾 ☰ │ 44
├────────────────────────────────────────────────────────────────────┤
│                                                                    │
│                          workspace body                            │
│                                                                    │
├────────────────────────────────────────────────────────────────────┤
│ transport + timeline header (Scene); graph strip (Graph)           │ 44 collapsed
└────────────────────────────────────────────────────────────────────┘
```

- Top bar: 44 dp touch / 32 dp desktop, one row. Back 44, three narrow
  workspace segments, a 1 px divider, a horizontally scrolling icon-only tool
  area, a flexible spacer, Undo/Redo/Save/Menu. At <600 dp the three segments
  are `Scene`, `Graph`, `Mat`; Undo/Redo collapse into the project menu (0.1.5
  behavior). The former More/workspace menu is deleted because Rig and Render
  are no longer workspaces.
- The old separate context bar is merged into this row
  (`2026-11-14-scene-timeline-feedback.md`). Tools are icon-only with
  accessible names and tooltips; the tool area scrolls horizontally instead of
  wrapping or growing a second band. The Scene tool set does not repeat
  `Graph` (workspace segment) or `Timeline` (transport chevron). Graph keeps
  its authored `More` only for secondary graph actions that are not tools.
- Bottom band in Scene is the timeline panel. Collapsed it is the existing
  `TransportBar` (Play/Pause, skip to start, timecode, assign graph,
  expand/collapse) at 44 dp. Expanded it is a single timeline transport row
  plus a ruler and one channel row; the shell `TransportBar` hides while the
  timeline is expanded, so play/timecode/fit are never rendered twice.
  Loop/snap/delete/FPS/fit, clip selection and segment navigation live in the
  Scene top tool area, not in the timeline (`2026-11-14` feedback).
- Graph Editor's bottom band is a 44 dp timeline strip header using the
  timeline's own transport row (Play/Pause, time, fit). The shell
  `TransportBar` lives in Scene only and is hidden in Graph; both drive the
  same `Document`, so playback and timecode stay in sync. Collapsed the strip
  is 44 dp; expanded it is 132 dp with the dope rows that act as drag targets.
- Material Editor has no bottom band; it has a 56 dp assignment bar.
- Instrumentation strip remains desktop-only and off by default.
- Gutters are 1 dp and are elevation gaps, not outlines.

### 7.2 Workspace switching

One segmented control in the top bar. Selecting a segment switches immediately,
persists `ui.workspace`, and closes any open menu. Android Back closes an open
menu or collapsed overlay before it changes workspace.

Canonical IDs: `scene`, `graph`, `material`.

Legacy mapping (kept forever as a compatibility shim, tested):

| legacy | result |
|---|---|
| `scene` | `scene`, panels unchanged |
| `shading` | `material` |
| `animate` | `scene`, timeline expanded |
| `rig` | `scene`, Rig float opened |
| `render` | `scene`, Render float opened |

`workspace()` returns the canonical ID. `workspace_changed` emits the canonical
ID. `Prefs` values from 0.1.5 migrate on first read.

### 7.3 Scene workspace

Modeling and animation in one surface.

```
┌────────────────────────────────────────────────────────┐
│ Scene Graph Material ││ tools (icon-only, scroll) │ ☰  │ 44
├────────────────────────────────────────────────────────┤
│                                        ┌─────────────┐ │
│                                        │ OUTLINER  ▲ │ │
│                STAGE                   ├─────────────┤ │
│             (fills width)              │ INSPECTOR ▲ │ │
│                                        └─────────────┘ │
├────────────────────────────────────────────────────────┤
│ ▶ ⏮ 00:02:05 │ P R S │ Assign graph │ 8 s │ Timeline ▲ │ 44
└────────────────────────────────────────────────────────┘
```

- **Stage** fills the body. The viewport is never narrower than 480 dp when a
  docked panel is open, and never shorter than 160 dp.
- **Right column**: Outliner over Inspector. At ≥1024 dp the column docks and
  reserves 300 dp only while a panel is visible; at 600–1023 dp it floats as an
  overlay of up to 320 dp; below 600 dp the overlay is width−16. A transparent
  non-blocking scrim is used only when a single panel is opened on a narrow
  screen. Only one overlay is open at a time below 1024 dp; opening one closes
  the other.
- Collapsing a Scene right-column panel hides it **completely**, including
  its width; it does not leave a 300 dp empty column. The top tool area's
  Outliner and Inspector toggles restore each panel. When both are hidden the
  dock is 0 dp and the stage gets the full width. The hidden state persists
  (`ui.scene.outliner_hidden`, `ui.scene.inspector_hidden`). The 0.1.5
  behavior is preserved: the scene-tree and inspector actions toggle their
  panel, opening one closes the other on narrow layouts, and the panel starts
  below the top bar.
- **Timeline panel**:
  - collapsed (default on first run at heights < 520): the `TransportBar` only,
    with Play/Pause, skip to start, timecode, assign graph and expand;
  - expanded at ≥520 dp height: a shallow dock of
    `clamp(body_height * 0.30, 120, 180)` dp; the stage keeps at least 160 dp;
  - expanded at <520 dp height: bottom overlay drawer over 70 % of the body
    with a scrim and a 44 dp close row; Android Back closes it first.
  - The expanded timeline has exactly one transport row, a ruler and **one
    channel row**. The shell `TransportBar` hides while the timeline is
    expanded, so play/timecode/fit never render twice.
  - The visible channel is one of Position, Rotation, Scale (default Position).
    A compact P/R/S switcher in the top tool area changes it quickly; the
    choice persists (`ui.timeline.channel`).
  - The `Cube · Position` information row and the Ease/Value/Speed/Key row are
    removed from Scene. They duplicate the Graph Editor and waste height.
  - The **Assign graph** control lives in the timeline transport row. It opens
    the saved-graph picker for the currently selected segment/frame; with no
    selection it is disabled with `Select a segment first`.
  - Scene is a **dope sheet**: the curve canvas does not live here. There is no
    `Graph` action in the Scene tool row; the Graph workspace segment opens the
    Graph Editor at the same clip/segment. `Timeline.set_mode("graph")` remains
    as an API for compatibility but is not surfaced in Scene.
  - The old `stage_toggle` is mapped to the timeline's expand/collapse: the
    stage is always visible in Scene, and the toggle now gives it more room.
    No control is dead and no behavior is lost.
  - Expanded state and height persist per device size class.
- **Rig** and **Render** open from tool-strip buttons and replace the top
  tool strip with their own action set while open (see §7.6).

### 7.4 Graph Editor

No viewport. The graph gets the whole body.

```
┌──────────────────────────────────────────────────────────┐
│ Scene Graph Material ││ Channel Component Ease Value … │ │ 44
├──────────┬──────────────────────────────┬────────────────┤
│ tracks   │        curve canvas          │ saved graphs   │
│ 220      │           fills              │ 280            │
│ collapse │                              │ collapse       │
├──────────┴──────────────────────────────┴────────────────┤
│ clip · ◀ ▶ · ▶ ⏮ time ◆ │ dope rows = drop targets      │ 44/132
└──────────────────────────────────────────────────────────┘
```

- Left **Tracks** panel: objects with transform channels, key counts and the
  selected channel. Collapsible. Selecting a channel sets the graph context
  and the timeline selection. No span is needed to browse, edit or manage the
  library.
- Centre **curve canvas**: the existing `SegmentGraph` instance, reparented here
  from the timeline. Ease/Value/Speed tabs, preset rail, handles, key drag,
  bake/convert/clear, engine ease, speed summary — all unchanged.
- Right **Saved Graphs** panel: the project's named curve library (new, §8).
  Collapsible. Cards show name + a real mini curve drawn from the record, and
  offer select, Rename, Delete and drag. This panel is library management, not
  the assignment surface: assignment happens in the Scene timeline through the
  **Assign graph** control (`2026-11-14` feedback). Saving a graph still needs
  a real cubic/preset source segment; browsing and managing do not.
- Bottom **timeline strip**: the same `Timeline` instance in strip mode; dope
  rows are drop targets for saved graphs. Collapsed to 44 dp, expanded to
  132 dp; persisted.
- Transport: the strip uses the timeline's own transport row. Scene's
  `TransportBar` is hidden while Graph is active; document playback is shared,
  so switching workspaces never desyncs time.
- Switching away and back preserves the graph context, selected span, tab and
  view window because the nodes are reparented, not rebuilt.

### 7.5 Material Editor

No viewport. The saved-material library is here, as the reference notes require.

```
┌──────────────────────────────────────────────────────────┐
│ context: New Duplicate Delete │ Search │ Assign · more    │
├───────────────┬──────────────────────────────────────────┤
│ MATERIALS     │ material editor                          │
│ library 300   │ fields, swatches, maps                   │
│ collapse      │                                          │
├───────────────┴──────────────────────────────────────────┤
│ Target: <object / part>                          Assign  │ 56
└──────────────────────────────────────────────────────────┘
```

- Library: the existing `MaterialSheet` (searchable rows, new/duplicate/delete,
  assignment state), mounted inside the `ShadingPanel` coordinator.
  Collapsible; 300 dp docked at ≥768, full-width overlay below.
- Editor: the existing `MaterialEditorSheet` fields, swatches, numeric fields
  and texture controls, inside the same coordinator, in a scroll.
- `ShadingPanel` remains the coordinator/facade: it owns the library, the
  editor, the selection and the assign path, exactly as in 0.1.5. The workspace
  mounts it; the workspace does not duplicate its logic.
- Target bar: shows the current object/part. Because there is no viewport,
  `Pick` opens a real object list from the document. Assign uses the existing
  `MaterialSystem` path. With no target, Assign is disabled with the existing
  reason.
- The old Shading workspace's light actions move to the Scene context overflow
  (`Add light`, light menu); lighting remains a scene activity.

### 7.6 Floating Rig and Render

Both are floating panels in a `FloatingLayer` above the workspace, never
workspaces.

- Header 44 dp: title, optional badge, collapse chevron, close X. Drag by the
  header; resize from the bottom-left corner handle on desktop and from a
  44 dp corner grip on touch.
- Default 360 × 420 dp; minimum 320 × 280; maximum `min(560, 70 % height)`.
  If 70 % of the body height is below 280 dp, the float uses the full safe
  body height instead of violating its minimum. Clamped into the safe area on
  open and on screen resize. Geometry persists per panel in `Prefs`, sanitized
  against the current screen.
- Mutually exclusive: opening Rig closes Render and vice versa. This protects
  the viewport; both remain one tap away.
- While a float is open, the top tool strip shows that panel's action set:
  - **Rig**: Pose/Edit, Rotate/Move, axis, Add bone, Reset, Done, frame, panel.
    Done closes the panel. Imported skeletons keep Edit disabled with the
    existing reason. Rig overlay, gizmo and pose/IK behavior are untouched.
  - **Render**: Render, Select/Move/Rotate/Scale, Preview, Still, camera,
    frame, grid, view. Closing returns to Scene actions.
- Look-through camera, render-mode HUD, render transport, media export and GLB
  export are unchanged. The Render float hosts the existing `RenderPanel`
  content; the render-mode HUD stays a full-frame overlay.
- Collapsed state keeps the header and hides the body; the top tool strip stays
  with the panel's actions until it is closed.

### 7.7 Collapse, expand, persistence

Every panel (Outliner, Inspector, Scene timeline, Graph tracks, Saved Graphs,
Graph strip, Material library, Rig float, Render float) has:

- a 44 dp header with a chevron and an accessible name;
- `expanded` / `collapsed` state;
- a persisted preference;
- a double-tap/click on the header toggles; the chevron is a 44 dp target;
- no animation longer than 0.12 s, and none when reduced motion is on
  (Godot's `display/window/size` accessibility is not available; a
  `editor.reduce_motion` preference is honored).

The Scene right-column panels are the exception to the 44 dp header rule:
their restore control is the Outliner/Inspector toggle in the top tool area,
so collapsing them hides the panel completely (0 dp, including width). This is
what lets the viewport reclaim the dock's 300 dp (`2026-11-14` feedback).

The project menu gains `Reset layout`, which clears panel geometry and expanded
states and returns to the defaults. It is not destructive to the document.

### 7.8 Responsive rules

| width | Scene right column | Graph columns | Material columns | floats |
|---|---|---|---|---|
| <600 | single overlay, width−16, scrim | tracks/library overlays | library overlay | full-width sheet-like float |
| 600–767 | overlay ≤320 | tracks 200 / library 240 | library 240 | 360 wide |
| 768–1023 | overlay ≤320 | tracks 220 / library 260 | library 280 | 360–420 |
| ≥1024 | docked 300, viewport ≥480 | tracks 220 / library 280 | library 300 | up to 480 |

Heights: at <520 dp the Scene timeline expands as an overlay drawer; at ≥520 it
docks. Floats never exceed 70 % of body height. The merged top bar and the
collapsed bottom band always total 88 dp on touch (44 + 44; the old second
context band is gone).

### 7.9 Camera view

All 0.1.5 camera rules stand: the top bar keeps Back, a `Camera: <name>` chip
and Exit; context and bottom bands hide; the stage takes their height; the view
X, Android Back and the menu exit restore the exact previous layout, including
which float was open.

## 8. Saved graph library

This is the only new data feature. It exists because the timeline must accept
graphs saved in the Graph Editor.

### 8.1 Model

A saved graph is a channel-agnostic curve shape:

```gdscript
{
    "id": "graph_3",
    "name": "Soft overshoot",
    "family": "cubic",          # "cubic" | "preset"
    "preset": "ease_out",       # non-empty label/id for both families
    "x1": 0.2, "y1": 0.0, "x2": 0.4, "y2": 1.2,   # cubic only
    "samples": 0,               # 0 for authored curves
    "restore_transition": 1.0
}
```

- `family: "baked"` cannot be saved: baked segments carry keys, and copying the
  record without the keys would be fake. Save is disabled with the reason
  “Baked segments carry keys. Convert to cubic before saving.”
- Unknown families, missing handle values, non-finite numbers, empty names and
  names over 48 characters are rejected by `_sanitize_curve_graph`.
- Graph IDs are generated by `AnimationSystem`, never reused within a project.
- The library is project data, saved with the project and undoable.

### 8.2 API

`AnimationSystem`:

```gdscript
func graphs() -> Array                     # deep copy, sorted by name
func graph(id: String) -> Dictionary
func save_graph(name: String, object_id: String, channel: String,
        start: float, end: float) -> Dictionary
func rename_graph(id: String, name: String) -> Dictionary
func delete_graph(id: String) -> Dictionary
func apply_graph(id: String, object_id: String, channel: String,
        start: float, end: float) -> Dictionary
```

`Document` wrappers own undo/dirty/notification and take the same explicit
span, so nothing reads hidden UI selection state:

```gdscript
func save_curve_graph(name: String, object_id: String, channel: String,
        start: float, end: float) -> Dictionary
func rename_curve_graph(id: String, name: String) -> Dictionary
func delete_curve_graph(id: String) -> Dictionary
func apply_curve_graph(graph_id: String, object_id: String, channel: String,
        start: float, end: float) -> Dictionary
```

- Save reads the segment record for the explicit object/channel/span. Only
  cubic/preset records are accepted.
- Apply merges the library record with the explicit object/channel/start/end,
  then calls the existing real bake paths: `bake_cubic_segment` for cubic,
  `bake_curve_family_segment` for preset. The result is a normal baked/cubic
  segment, visible in the graph and keys.
- The editor/timeline supplies the span; `Document` gains no selection state.
- Every mutation is one `begin_edit` / `end_edit` pair, so one Undo reverses it.
- Signals: `Document.graph_library_changed` (new). No polling.

### 8.3 Serialization

Project data gains a top-level `"graphs"` array produced by
`AnimationSystem.to_data()`. `Document.to_data()` copies it to the project root
and `Document.load_data()` hands it back to `AnimationSystem`; it is not nested
inside a clip. `Document.FORMAT_VERSION` becomes 5. The loader accepts 1–5; a
format > 5 is refused with `This project was made with a newer version of
Kinema.` and no partial load. 0.1.5 projects load with an empty library.

### 8.4 Assignment and drag/drop

- Saved graphs are assigned from the **Scene timeline**, not from the Graph
  Editor. The timeline transport row carries an **Assign graph** control; it
  resolves the currently selected segment/frame, opens a picker of the saved
  graphs (name + real mini curve) and applies the chosen record through
  `Editor._apply_saved_graph` → `Document.apply_curve_graph` once. With no
  selection the control is disabled with `Select a segment first`
  (`2026-11-14` feedback).
- The Graph Editor's Saved Graphs panel is library management: tap selects,
  the 44 dp overflow offers Rename/Delete. Cards do not require a timeline
  span, and tap does not apply. Browsing, editing and managing the library are
  decoupled from assignment.
- Source: a Saved Graphs card. `_get_drag_data` returns
  `{"type": "kinema_curve_graph", "id": id}` plus a small preview panel showing
  the name and mini curve.
- Target: the Graph Editor timeline strip's dope segment rows. Each row hit
  resolves to a real span; `_can_drop_data` accepts only the matching type and
  only inside a row; `_drop_data` calls the same apply path.
- Availability: drag is enabled when `Timeline.has_drop_target()` is true —
  the strip is expanded, a clip is active and the selected channel has at least
  one segment. A selected span is not required to start a drag; the drop
  resolves its own row. With no drop target at all, cards are muted and drag is
  not started, with the reason
  `Expand the timeline and select a clip segment to apply a graph.`
- Hover highlight: a 1 px `FOCUS` border around the row and a 12 % white fill;
  no red. Invalid hover shows the forbidden cursor and no highlight.
- Rename and Delete live in each card's 44 dp overflow menu and are never
  gated by drop availability.
- Accessibility: the Assign graph button + picker is the primary path and
  works with touch or keyboard; drag is an accelerator, not the only way. Both
  call the same `Document` path, so one apply is one undo.
- The library is not duplicated in Scene; the picker is a read-only view of
  the same records. The Scene timeline has no `Graph` action — the workspace
  segment opens the Graph Editor.

## 9. Architecture

### 9.1 Scene tree

```
main.tscn
  Kinema (main.gd)
    BSThemeApplier (preset = basalt_kinema.tres, single instance)
    (runtime) SafeMargin / Host
      Home     (existing, code-built — unchanged)
      Editor   (editor.tscn — loaded per project, freed on exit)
```

```
editor.tscn
  Editor (Control) [editor.gd — controller only]
    Layout (VBoxContainer)
      TopBar            (workspace_bar.tscn)
      ContextBar        (context_bar.tscn)
      WorkspaceHost     (Control, expand)
        SceneWorkspace  (scene_workspace.tscn)
          StageMount    (Control — StageHost + EditorView added at runtime)
          RightColumn   (Control — docked at ≥1024; both panels stacked)
            OutlinerPanel   (PanelContainer wrapper — hosts outliner_panel.tscn)
            InspectorPanel  (PanelContainer wrapper — hosts inspector_panel.tscn)
          WorkspaceOverlay (workspace_panel.tscn — narrow-screen host for the
                            same Outliner/Inspector wrapper instances)
          BottomBand    (Panel)
            TimelineMount  (Timeline instance — Scene dope mode, above the bar)
            TransportMount (TransportBar instance — 44 dp collapsed header)
        GraphWorkspace  (graph_workspace.tscn)
          TracksPanel   (graph_tracks_panel.tscn)
          CanvasMount   (Control — SegmentGraph reparented here)
          LibraryPanel  (saved_graphs_panel.tscn)
          StripMount    (Control — Timeline reparented here in strip mode)
        MaterialWorkspace (material_workspace.tscn)
          ShadingPanel  (shading_panel.tscn — existing coordinator/facade)
            LibraryPanel (material_library_panel.tscn — MaterialSheet)
            EditorPanel  (material_editor_panel.tscn — MaterialEditorSheet)
            AssignBar    (material_assign_bar.tscn)
      Instrumentation
    FloatingLayer (Control)
      RigFloat     (rig_float.tscn — hosts the existing RigPanel)
      RenderFloat  (render_float.tscn — hosts the existing RenderPanel)
    Overlay        (overlay.tscn — existing modal/toast system)
    Menus          (ProjectMenu, ViewMenu, RigAxisMenu, LightMenu, CameraMenu)
```

Rules:

- `main.gd` loads `res://src/app/editor.tscn` per project, hands it the
  document, and frees it on exit, exactly as it does with
  `EditorShellScript.new()` today. `Editor` is never a static child of
  `main.tscn`; the applier and the home screen are. This preserves per-project
  lifetime and Back routing in `main.gd`.
- Every node the script touches has `unique_name_in_owner = true` and is read
  with `%Name`.
- Runtime-only nodes (SubViewport, EditorView children, popups, timers, dynamic
  list rows, canvas internals) are created in code and are not saved.
- The `Timeline` and `SegmentGraph` are single instances. Switching workspaces
  reparents them between mounts; it does not rebuild them. State (clip, playhead,
  selected span, tab, view window) survives.
- `RigPanel` and `RenderPanel` are single instances, reparented into their floats
  on first open. Their `setup(doc)` runs once with the live document.
- Floats live over Scene. Leaving Scene closes any open float; returning does
  not silently reopen it. Geometry and collapsed state persist per panel.
- The `Editor` root sets `theme = Kit.theme` so the Basalt applier remains the
  app default while 0.1.5 standard controls keep their Kit styling.

### 9.2 Controller and view split

`editor.gd` keeps everything that is behavior: document adoption, commands,
undo, autosave, menus, look-through, render mode, pref persistence, workspace
routing. It loses construction.

- `_ready()` binds the scene, creates runtime children, connects signals.
- Workspace-specific state moves into small view scripts:
  `scene_workspace.gd`, `graph_workspace.gd`, `material_workspace.gd`,
  `rig_float.gd`, `render_float.gd`.
- View scripts emit intent signals (`action_requested`, `panel_toggled`,
  `graph_dropped`); the editor executes. Views never touch the document except
  through their existing `setup(doc)` contract.
- Public test hooks stay on the editor: `_timeline`, `_rig_panel`,
  `_render_panel`, `_shading_panel` (the mounted `ShadingPanel` coordinator),
  `_outliner`, `_inspector`, `_overlay`, `_workspace_bar`, `_context_bar`,
  `_transport_bar`.

### 9.3 Build-if-absent / bind contract

Every migrated panel follows one pattern:

```gdscript
func _ready() -> void:
    _ensure_built()
    _bind()
    _refresh()

func _ensure_built() -> void:
    # Idempotent. Creates any missing node in the same parent/order as the
    # .tscn, so direct instantiation (.new()) still works.
    if _built: return
    _built = true

func _bind() -> void:
    # Resolve %UniqueNames, connect signals with is_connected guards.
```

- `setup(doc)` may arrive before or after `_ready()`; it stores the document and
  calls `_refresh()` only when bound.
- No lambdas that capture document state are connected to nodes; named methods
  are used so behavior is inspectable and testable.
- Scenes may declare static layout only. No signal connections are stored in
  `.tscn`; this keeps capture fidelity and one wiring path.
- `_ensure_built()` and the scene must produce the same node-name/type tree.
  The validator proves it.
- The split applies to **migrated panels only**. `editor.gd`,
  `scene_workspace.gd`, `graph_workspace.gd`, `material_workspace.gd`,
  `rig_float.gd` and `render_float.gd` are scene-only; they have no code
  fallback. Tests that boot the editor load `editor.tscn` or `main.tscn`
  (§5.2).

### 9.4 Dynamic content boundaries

Static (scene-authored): panels, headers, toolbars, labels, separators, empty
states, fixed rows, section containers, footers, assign bars, float chrome.

Dynamic (code-filled inside a scene container): object lists, material rows,
bone trees, key rows, clip/layer/strip rows, curve canvas, viewport, color
picker internals, popups, toasts, progress, preview images.

This is not a compromise: drag-and-drop editing works on the static structure,
and the dynamic rows are data, not layout. Every dynamic container has a stable
name and a documented row contract.

### 9.5 Compatibility surface

- `set_workspace()` accepts canonical and legacy IDs (§7.2).
- `PRIMARY_TABS` becomes `["scene", "graph", "material"]`; the old
  `WORKSPACES` const remains for legacy validation.
- `WorkspaceBar.segments()` returns the `BSSegmented` workspace switch;
  `workspace_index(id)` and `workspace_label(id)` expose the three canonical
  IDs. The old `workspace_tab(id) -> Button` is removed; its shell assertions
  are replaced by segment assertions in the same commit.
  `more_button()` and `more_workspaces_requested` are removed; their tests are
  replaced by Rig/Render float tests.
- `WorkspacePanel` is not deleted. It remains the mounted narrow-screen overlay
  host for Outliner/Inspector (`_workspace_panel`), so 0.1.5 overlay behavior
  and its tests survive. At ≥1024 dp it is hidden and the Scene right column
  docks both panel instances instead.
- `_toggle_workspace_panel` and `_close_workspace_panel` remain for the overlay
  path. `_toggle_scene_panel(kind)` routes to the docked column or the overlay
  by width.
- `_panel_spacer` is removed; the docked `RightColumn` owns its 300 dp width.
- `ShadingPanel` stays the Material Editor coordinator/facade.
  `_shading_panel` is that mounted instance, not a new wrapper. Its public
  methods — `material_sheet()`, `material_editor()`, `assign_button()`,
  `select_material()`, `selected_material_id()`, `assign_selected()`,
  `new_material()`, `refresh()` — keep their names and behavior.
- Panel classes keep their public methods used by suites (`row_count()`,
  `preset_chip()`, `segment_graph()`, `mode()`, etc.). No method is renamed
  without a compatibility alias.

## 10. Converter and validator

### 10.1 Converter

`studio/tools/capture_scene.gd` (throwaway, committed for provenance):

1. Boot a deterministic document fixture (no user prefs, fixed 24 fps, 8 s,
   two objects, one material, one rig) under `--headless`.
2. Instantiate the requested scene/panel, add it to the tree, await two process
   frames.
3. Apply the per-target strip list: remove SubViewports, popups, timers,
   previews, fixture list rows, transient HUD, and any node marked
   `capture_exclude`.
4. Set `owner = root` recursively for every remaining non-root node.
5. `PackedScene.pack(root)` → `ResourceSaver.save(path)`.
6. Print a manifest: path, node count, stripped nodes, file bytes.

Targets, in order:

1. `outliner_panel.tscn`, `inspector_panel.tscn` (empty states only)
2. `settings_panel.tscn`, `interface_sheet.tscn`
3. existing `RigPanel` static chrome (bone list stripped), wrapped in a
   hand-authored `rig_float.tscn`
4. existing `RenderPanel` static chrome (values reset), wrapped in a
   hand-authored `render_float.tscn`
5. `shading_panel.tscn` coordinator chrome with `material_library_panel.tscn`,
   `material_editor_panel.tscn` and `material_assign_bar.tscn` instanced inside
6. `timeline` header chrome only (canvas and rows stripped); the Scene
   collapsed transport is authored separately as `transport_bar.tscn`

The new shell, merged top bar with its tool strip, Graph workspace, Material
workspace, Saved Graphs panel, float chrome, overlay root and menu roots are
authored by hand in `.tscn`; they have no legacy markup worth capturing. Their
dynamic children (modals, toasts, menu items, rows) stay in code.

If a target fails fidelity twice (structure mismatch or lost static node), it
falls back to hand authoring from its existing script structure. The decision is
recorded in the task report; it is not silently skipped.

### 10.2 Validator

`studio/tools/validate_scenes.gd`, runnable headless, and mirrored by
`tests/ui_scenes.gd` in the gate:

- every `.tscn` under `src/app` and `src/ui/scenes` loads and instantiates;
- every non-root node has an owner;
- every `%Name` referenced by an attached script resolves;
- no `SubViewport`, `Timer`, `PopupMenu`, `Window`, or node under a
  `runtime_only` group is saved;
- for migrated panels, the bare-script tree and the scene tree have the same
  node names and types (structure parity); scene-only shell/workspace scenes are
  exempt because they have no code fallback;
- every interactive control is ≥44 dp in touch scenes, or carries
  `desktop_small` meta and is inside a desktop-only branch;
- no panel scene contains duplicate sibling names;
- the three workspace scenes can be switched in any order without orphaning the
  timeline, graph or floats (runtime test).

## 11. Basalt integration

### 11.1 Install

Copy `/root/basalt_ui` to `studio/basalt_ui` exactly, including `README.md`,
`presets/`, `icons/` and `demo/`, plus any license or notice file present in
the upstream tree. Do not rename the folder. Add the copy to the project and
confirm every script parses in Godot 4.7.2 before any other work.

### 11.2 Preset

`studio/src/ui/basalt_kinema.tres` (`BSPreset`):

| field | value |
|---|---|
| `display_name` | Kinema |
| `density` | Auto |
| `ui_scale` | 1.0 |
| `toggle_shape` | Square (0) |
| `accent` | `#EDEDED` |
| `danger` | `#E5706B` |
| `success` / `warning` / `info` | `#B0B0B0` / `#C8C8C8` / `#B0B0B0` |
| `screen` / `base` | `#000000` |
| `panel` | `#060606` |
| `field` | `#0C0C0C` |
| `control_lo` | `#060606` |
| `control` | `#0C0C0C` |
| `control_hi` | `#1E1E1E` |
| `line` | `#242424` |
| `line_strong` | `#666666` |
| `line_hover` | `#EDEDED` |
| `hover_tint` | `#FFFFFF` at 4 % |
| `text` | `#EBEBEB` |
| `text_hi` | `#FFFFFF` |
| `text_dim` | `#A6A6A6` |
| `text_faint` | `#858585` |
| `text_off` | `#4B4B4B` |
| `font_regular` / `font_bold` | IBM Plex Sans Regular / SemiBold (committed `.fontdata`) |

Raw `.ttf` files have no runtime resource loader in an importless project, and
a `.ttf.import` remap can be rewritten by an editor import. The two fonts are
therefore committed as binary `FontFile` `.fontdata` resources, generated from
the TTFs by `studio/tools/make_fontdata.gd`; the preset references them
directly. This one contract serves the editor, headless tests and Android raw
assets.

One `BSThemeApplier` in `main.tscn` with `preset = basalt_kinema.tres`,
`apply_in_editor = true`, `density = From preset`. A test asserts its colors
match `Kit` for every shared role, that the fonts report the IBM Plex family
and Regular/SemiBold styles, that the applier is the first child and uses the
preset density, and that exactly one applier exists in the main scene.

Layering, in order:

1. The `BSThemeApplier` theme is the app-wide default.
2. The existing `Kit` theme is applied to the `Editor` subtree and wins for
   standard controls (`Button`, `LineEdit`, `Tree`, `PopupMenu`,
   `ScrollContainer`, `Label`) so 0.1.5 controls keep their exact styling.
3. Basalt controls self-draw from `BSTokens`; they do not read the Theme.
   `BSThemeApplier` refreshes `BSTokens` on preset change, so there is still
   exactly one source of truth per control family.

No second applier is added for a workspace or a float. If a Basalt control
needs a local override, it is set on the control itself, not by a new theme.

### 11.3 Coexistence with Kit

- Basalt controls are used for all new static chrome.
- Existing standard controls (LineEdit, Tree, PopupMenu, ScrollContainer) keep
  the `Kit` theme, whose colors already match the preset.
- Custom canvases (timeline, curve graph, viewport HUD, color picker, scrub bar,
  numeric drag fields) stay custom-drawn and read `Kit`/`BSTokens` values; they
  are not rewritten as Basalt widgets.
- `BSSheet` and `BSToast` are not used: the existing `Overlay` owns modals,
  back handling, scrims and toasts. Replacing it would be a behavior rewrite
  with no visual gain.
- Avoid `BSSegmented.icons` (not exported in the audited version). If the
  `BSToggle`/`BSListItem` hover-override bug reproduces, patch it in
  `basalt_ui/controls/` and record the patch in `basalt_ui/PATCHES.md`; do not
  fork the API.
- Android Back already uses `quit_on_go_back=false` and a single router in
  `main.gd`; the new overlays and floats register with that router.

### 11.4 Authoring pattern

Reference `basalt_ui/demo/components.tscn` for node setup. In our scenes:

- `BSPanel` for panel bodies; `BSButton` for actions; `BSSegmented` for the
  workspace switch; `BSIcon` inside icon-only buttons;
  `BSBadge` for state (bone count, render output); `BSSection` for collapsible
  groups; `BSListItem` for menu rows; `BSToggle` for panel/state toggles;
  `BSSlider`/`BSKnob`/`BSVectorField` for numeric inspector rows where the
  existing `NumField` is not required by behavior.
- Keep `custom_minimum_size` explicit. Basalt's touch density is a floor, not a
  guarantee for a 44 dp icon button.
- Every Basalt control that a script touches gets a stable node name and a
  `%UniqueName`.

## 12. Visual specification

- Background: pure black. Panels: `#060606`. Raised bars and headers:
  `#0C0C0C`. Inputs and wells: `#0C0C0C` with a `#666666` boundary when the
  field must read as a control. Hover `#1E1E1E`; active `#333333`.
- Separators: 1 px `#242424`. No outlines around panels. Floating panels get a
  1 px `#3C3C3C` edge to separate them from the stage.
- Type: IBM Plex Sans 12 for body, 11 caption, 13 emphasis, 15 panel title;
  mono 11/12 for timecode and numbers. Panel titles are sentence case, not
  uppercase eyebrows.
- Icons: existing 18 px line icons; Basalt glyphs only where an existing icon
  does not exist. One family per surface; no emoji.
- Empty states: one muted sentence and one primary action, never a fake list.
- Busy states: existing spinner/status text; no skeleton screens in the editor.
- Buttons: square 2 px radius, 44 dp touch; text actions only for the single
  primary action per workspace. Icon-only buttons always have tooltips and
  accessible names.
- Selection: white 1 px focus outline or active fill; never blue. Destructive:
  red text/icon and a confirmation sheet where the existing flow had one.
- The stage renders behind everything; panel scrims are `#000` at 68 % and are
  only used for modal overlays, not for ordinary docked panels.

## 13. Feature map

Every row is a 0.1.5 feature that must remain reachable.

| Feature | 0.1.5 home | 0.2.0 home |
|---|---|---|
| Viewport, gizmo, grid, frame, view menu | Scene/Shading/Animate/Render | Scene stage |
| Camera look-through, camera menu, exit | top bar + context | unchanged, Scene + Render float |
| Add object sheet, object spawn | Scene | Scene context |
| Outliner, search, visibility, add | Scene overlay | Scene right column |
| Inspector, transforms, materials, look-through | Scene overlay | Scene right column |
| Undo/redo/save/autosave/close project | top bar + menu | unchanged |
| Project settings, interface/scale, perf overlay, instrumentation, gesture guide, about | project menu | unchanged |
| Import GLB/OBJ, skeleton adoption | project menu / rig | unchanged |
| Material library, search, new/duplicate/delete, assign | Shading panel | Material Editor library + assign bar |
| Material editor fields, swatches, textures, color picker | Shading panel | Material Editor editor |
| Add light, light menu | Shading context | Scene context overflow |
| Rig panel (bone tree, pose fields, IK, bind, key rows) | Rig workspace | Rig float |
| Rig overlay, pose/edit, axis, add bone, reset, imported guard | Rig workspace | Rig float + context takeover |
| Timeline transport, play, skip, time entry, add key, animate | Scene/Render transport | Scene transport bar collapsed; expanded uses the single timeline transport row; Graph strip uses the timeline transport; both share `Document` |
| Clip selector, dope sheet, segment navigation | Animate | Scene top tool area + one-channel dope sheet; Graph strip in Graph Editor |
| Dope/Graph tab | Animate | workspace segment switches to Graph Editor at the same clip/segment; no separate Graph action |
| Duration, FPS, snap, loop, fit, delete keys | Timeline | Scene top tool area, not the timeline |
| Segment graph (Ease/Value/Speed, presets, handles, bake/convert/clear, engine ease, speed summary, key info) | Animate graph | Graph Editor canvas (same instance) |
| Stage preview toggle | Animate | mapped to timeline expand/collapse (stage always visible, toggle gives it more room) |
| Saved graph library (new) | — | Graph Editor Saved Graphs panel (manage); Scene timeline Assign graph picker (primary); Graph strip drag/drop (accelerator) |
| Clip/layer/strip/audio/media/video-reference components | not mounted | preserved in tree + tests, unchanged |
| Render panel (render, still, preview, export GLB, scope, toggles) | Render workspace | Render float |
| Media import/export sheets, MP4 encode, SAF | Render | unchanged via Render float/Overlay |
| Render mode HUD and render transport | Render | unchanged full-frame overlay |
| Video reference overlay | Scene | unchanged |
| Sheets/modals/toasts/back routing | Overlay | unchanged |
| Menus (workspace, project, view, rig axis, light, camera) | editor | workspace menu removed; the rest unchanged |
| Workspace switching | 3 tabs + More menu | 3 segments; legacy IDs mapped |
| Rig/render workspace panels | reserved/overlay panel | floating panels |

## 14. Test strategy

### 14.1 TDD

Every task writes the failing test first and records the failing output in its
report. No implementation lands without a test that would fail without it. This
applies to scenes too: `tests/ui_scenes.gd` asserts scene structure before a
scene is authored, so an empty or missing scene fails for the right reason.

### 14.2 Suites

Existing 16 suites remain, updated only where this spec changes a contract:

- `shell.gd`: three segments, labels, legacy mapping, float open/close and
  context takeover, panel collapse persistence, timeline default state, saved
  graph drag availability.
- `layout.gd`: new breakpoints, viewport minimums, 44 dp targets, docked vs
  overlay columns, short-screen drawer.
- `timeline_workspace.gd`: timeline still one instance across workspace
  switches; strip mode preserves state.
- `graph.gd`: segment graph behavior unchanged; saved graph save/apply/undo;
  reject baked; sanitize; drag payload; disabled selection.
- `materials.gd`: library/editor behavior unchanged in the new workspace.
- `rig.gd`: Rig float hosts the same panel; context takeover; imported guard.
- `smoke.gd`: 794 checks; private hooks kept where the node survives, and
  `_animate_pane` renamed to `_timeline_panel`. No assertion deleted without a
  replacement.
- `capture.gd`, `export.gd`, `media.gd`, `animation.gd`, `hierarchy.gd`,
  `environment.gd`, `object_visuals.gd`, `graphics.gd`, `gizmo.gd`: logic-only;
  must stay green untouched unless a node path changed.
- Boot change: suites that today call `EditorShellScript.new()` directly
  (`object_visuals.gd`, `media.gd`, `rig.gd`, `graphics.gd`, `smoke.gd`) load
  `editor.tscn` instead. Their assertions stay the same; only the boot line
  changes. Suites that instantiate a single panel (`.new()`) keep doing so.

New suites:

- `tests/ui_scenes.gd`: the validator rules from §10.2, run in the gate.
- `tests/basalt.gd`: preset/token/font parity, one applier, square radii.
- `tests/graph_library.gd`: model, round-trip, format 5 migration, undo, drop
  availability. (May live inside `graph.gd`; a separate suite keeps the gate
  readable.)
- `tests/class_cache.gd`: the committed
  `studio/android/class_cache/global_script_class_cache.cfg` lists exactly the
  `class_name`s found under `studio/basalt_ui`, with matching base and path;
  `scripts/prepare-basalt.sh` refreshes it and fails when stale. This runs in
  the gate and in CI before the Android build.

### 14.3 Test-hook contract

Kept: `_workspace_bar`, `_context_bar`, `_transport_bar`, `_timeline`,
`_rig_panel`, `_render_panel`, `_shading_panel`, `_outliner`, `_inspector`,
`_outliner_panel`, `_inspector_panel`, `_workspace_panel`,
`_toggle_workspace_panel`, `_close_workspace_panel`, `_overlay`, `_view`,
`_stage_host`.

Added for the rebuilt shell: `_scene_workspace`, `_graph_workspace`,
`_material_workspace`, `_rig_float`, `_render_float`, `_timeline_panel`.
Each is the live instance mounted in the tree, never a duplicate. Float hooks
expose `open()`, `close()`, `expanded()`, `set_expanded()`, `rect()` and
`content()`; the segment graph stays reachable through
`_timeline.segment_graph()` rather than a new `Editor` hook.

Replaced, with the old name removed and every use updated in the same commit:

| old | new |
|---|---|
| `_animate_pane` | `_timeline_panel` |
| `_center` | `_scene_workspace` mounts (`body()`, `timeline_mount()`) |
| `_panel_spacer` | removed (the docked `RightColumn` owns its width) |
| `_workspace_menu`, `_workspace_menu_open` | removed with the More control; the three-segment switch and legacy-ID tests replace the menu assertions |

No test assertion is deleted without an equal-or-stronger replacement in the
same commit. A removal must be named in the task report.

### 14.4 Gate

`/tmp/opencode/kinema-gates.sh <worktree> <logdir> --with-xvfb` runs parse plus
16 suites. The rebuild adds `ui_scenes`, `basalt`, `graph_library` and
`class_cache` to the loop. Definition of green: every step exits 0, no `FAIL`
lines, no `SCRIPT ERROR`, and the xvfb layout run is included. Headless reruns
use an isolated `XDG_DATA_HOME` (shared prefs cause false rig size failures).

Visual verification: capture 360×640, 600×960, 915×412, 1280×800 in Scene,
Graph, Material, Rig float and Render float; inspect each; record paths in the
final report. Screenshots are evidence, not committed assets.

## 15. Rollout

Each milestone ends with the full gate and a task review.

1. **M0 — Basalt spike.** Vendor Basalt to `studio/basalt_ui`; add
   `scripts/prepare-basalt.sh` to generate
   `studio/android/class_cache/global_script_class_cache.cfg` and copy it to
   `studio/.godot/`; extend `scripts/stage-android.sh` to stage `basalt_ui` and
   `assets/.godot/global_script_class_cache.cfg`. Parse-check, apply the preset
   to a throwaway scene, verify fonts/colors/controls, decide any local patch.
   Add `tests/basalt.gd` and `tests/class_cache.gd`.
2. **M1 — Converter + validator.** Capture Outliner, Inspector, Settings.
   Prove owner/unique-name/structure parity. Fall back to manual if needed.
3. **M2 — Shell.** `editor.tscn`, merged top bar with workspace segments and
   the scrolling tool strip, workspace host, legacy mapping, floats layer,
   persistence. Shell tests updated here.
4. **M3 — Scene.** Stage mount, right column, timeline dock/transport, short
   drawer, panel toggles, all Scene actions.
5. **M4 — Graph Editor.** Tracks panel, graph canvas reparenting, saved graph
   library, strip mode, drag/drop accelerator + Scene assign picker.
6. **M5 — Material Editor.** Library, editor, target picker, assign bar, light
   actions moved to Scene.
7. **M6 — Floats.** Rig and Render floats, context takeover, geometry
   persistence, render HUD, look-through integration.
8. **M7 — Panels and sheets.** Migrate the remaining captured panels/sheets;
   ensure all build-if-absent fallbacks and parity.
9. **M8 — Tests, visual pass, CI.** Full gate, screenshots, version 0.2.0 /
   versionCode 3, workflow artifact update, APK build, final review.

Version: `APP_VERSION = "0.2.0"`, CI `export_version_name=0.2.0`,
`export_version_code=3`, artifact `Kinema-Studio-0.2.0-arm64-debug`. The Gradle
task remains `assembleStandardDebug`; package `studio.kinema.app` and ABI
`arm64-v8a` are unchanged.

## 16. Risks and mitigations

| risk | likelihood | impact | mitigation |
|---|---|---|---|
| Basalt does not parse/run in Godot 4.7.2 | medium | high | M0 spike before any migration; fix locally with a documented patch or fall back to Kit-styled scenes |
| Android cannot resolve Basalt `class_name`s | high | high | commit the generated class cache; stage `basalt_ui` + `assets/.godot/`; freshness test in gate and CI; if the APK excludes dot-directories, remove `class_name` from vendored Basalt as the documented fallback |
| Multiple/global `BSTokens` appliers conflict | medium | medium | exactly one applier at `main.tscn`; validator + test |
| `pack()` silently drops nodes | high | high | owner recursion + validator + structure parity + manual fallback |
| Captured scenes duplicate children at runtime | high | high | build-if-absent refactor first; parity test instantiates both |
| Reparenting loses timeline/graph state | medium | high | one instance, state test across all switch orders |
| Shell tests are private-hook heavy | certain | medium | keep hooks, update deliberately, no silent deletions |
| Scene/code drift | medium | medium | parity validator in the gate |
| Touch targets shrink in dense panels | medium | high | 44 dp validator rule + layout tests |
| Saved graph data corrupts projects | medium | high | sanitizer, format 5 gate, round-trip tests, no baked saves |
| Scope creep into engine features | high | high | non-goals §3; feature map is the checklist |
| Device-only paths regress | medium | high | keep 0.1.5 behavior untouched; list as unverified (below) |

## 17. Unverified on device

No physical Android device is available. These remain unverified after this
rebuild and must be listed in the final report, not claimed:

- Forward+/Vulkan boot and revert;
- Android MP4 encode and share;
- SAF import;
- touch rig precision;
- timeline/workspace gestures on real touch hardware;
- on-GPU materials.

## 18. Calls made in this design

These are the builder’s calls; the owner can override any of them.

1. **One timeline, reparented**, instead of two instances. Preserves state and
   test hooks; costs careful mount code.
2. **Rig and Render floats are mutually exclusive.** Keeps the viewport usable;
   both are one tap away.
3. **Timeline collapsed by default.** At 915×412 the stage gets 84 % of the
   body; the owner can pin it expanded.
4. **Saved graphs are cubic/preset only.** Baked segments are refused with a
   reason rather than copied without their keys.
5. **Format 5 bump.** Required to avoid silent loss; old files still load.
6. **Basalt chrome + custom canvases**, not a wholesale widget rewrite. The
   canvas controls have no Basalt equivalent and their behavior is binding.
7. **All wiring in code, no connections in `.tscn`.** Keeps capture and tests
   deterministic; scenes remain structurally editable.
8. **Legacy workspace IDs map forever.** Prevents preference and deep-link
   breakage at no visible cost.
9. **Orphaned tested sheets stay unmounted.** Matches 0.1.5; mounting them is a
   separate feature request.
10. **Version 0.2.0 / code 3.** A UI rebuild is a feature release.
11. **The Basalt class cache is committed and staged**, not produced by adding
    an editor import pass to the Android build. Keeps the pinned engine build
    untouched; a test keeps the generated file honest.
12. **`editor.tscn` is per project.** `main.gd` instantiates and frees it as it
    does the code shell today; only the applier and home screen live in
    `main.tscn`.
13. **Scene is a dope sheet; the Graph workspace segment opens the Graph
    Editor.** The old `stage_toggle` maps to timeline expand/collapse instead
    of hiding the stage. This avoids two curve canvases and leaves no dead
    control.
14. **Saved-graph APIs take explicit object/channel/span.** `Document` gains no
    hidden selection state, so the library is testable without a UI.
15. **Build-if-absent fallbacks only for migrated panels.** The shell and
    workspaces are scene-only; tests boot the scene. This is the one place
    where “every panel builds itself in code” is deliberately not extended.
16. **Keep `WorkspacePanel` as the narrow-screen overlay host.** At ≥1024 the
    Scene right column docks both panels and the host is hidden. Preserves the
    exact 0.1.5 overlay behavior and tests instead of rewriting them.
17. **Floats close when leaving Scene.** Leaving Scene closes Rig and Render;
    returning does not silently reopen them. A float is Scene context, and
    keeping it alive over the Graph or Material editor would cover the canvas
    with controls that do not apply.
18. **Top bar, tool strip and overlay are hand-authored scenes.** They are new
    chrome with no 0.1.5 node to capture, and hand-authoring keeps them
    owner-correct and editable in the Godot editor. Captured panels keep their
    original structure.
19. **The tool strip merges into the top bar.** The owner's 2026-11-14
    feedback makes a second 44 dp context band waste; the workspace selector,
    divider, horizontally scrolling icon-only tools and the right-side project
    cluster share one row. Tools that duplicate a workspace segment or the
    timeline chevron are removed rather than duplicated.
20. **Assignment moves to Scene.** The Graph Editor is editing/library only;
    the Scene timeline's Assign graph control is the primary apply path. Drag
    from a card to a Graph strip row stays as an accelerator. This matches the
    owner's clearer mechanism and keeps one Document apply path.
21. **The Scene right column can disappear completely.** Collapsing Outliner or
    Inspector releases its width; restore toggles live in the top tool strip.
    This is the only way the viewport actually gets the 300 dp back.
22. **The expanded timeline is shallow and single-channel.** One transport
    row, one visible channel (Position default) with a fast P/R/S switcher, no
    `Cube · Position` or Ease/Value/Speed/Key rows. Non-timeline controls move
    to the top tool strip.

## 19. Definition of done

- Three workspaces reachable from the top bar; every legacy ID maps.
- Rig and Render open as floats, take over the tool strip, and close back to
  Scene without losing selection or playback.
- Every panel collapses and expands; the Scene right column hides completely
  and releases its width; state and geometry survive restarts.
- The Graph Editor saves, renames and deletes real graphs without requiring a
  span; the Scene timeline's Assign graph control applies a saved graph to the
  selected segment and is disabled with a reason when nothing is selected; the
  Graph strip drag accelerator uses the same path; apply is undoable and
  persists.
- The top bar is one row: narrow workspace segments, divider, horizontally
  scrolling icon-only tools, project cluster; no duplicate Graph/Timeline
  actions.
- The expanded Scene timeline has one transport row and one visible channel;
  switching P/R/S is quick and persisted; no Graph-only rows.
- The Material Editor owns the library and assigns to a real target.
- No feature in §13 is unreachable; no dead control.
- Every workspace and panel scene loads in the Godot editor with owners and
  unique names; the validator and parity tests pass.
- Full gate: parse + 16 existing + `ui_scenes` + `basalt` + `graph_library` +
  `class_cache`, headless and xvfb, all green with no `FAIL`/`SCRIPT ERROR`.
- `stage-android.sh` stages `basalt_ui` and `assets/.godot/global_script_class_cache.cfg`;
  CI checks the committed cache is fresh before building.
- Visual pass at four sizes, five surfaces, inspected.
- CI builds `Kinema-Studio-0.2.0-arm64-debug.apk` for `studio.kinema.app`,
  arm64-v8a, and the artifact is verified.
- Device-only checks are listed as unverified.

---

## Appendix A — Reference-image interpretation

The four images show a Blender-like workbench: a thin top bar, a left tool rail,
a large viewport, a right outliner/properties column, and a bottom timeline that
can expand into a graph. The second pair shows the graph editor separated from
the viewport, with a channel list and a properties/library column.

This design keeps the proportions and the separation, but not the exact widgets:

- no left rail: the four transform tools stay in the top tool strip because
  0.1.5 tests and muscle memory require them there, and the strip scrolls at
  360 dp once the More workspace control is removed;
- the outliner/inspector are a collapsible right column, not permanent;
- the timeline is one collapsible band, not a permanently open dope sheet;
- the graph editor is its own workspace with no viewport, as requested.

## Appendix B — Panel row contract

Dynamic rows inside static containers follow one shape so drag-and-drop editing
and tests stay predictable:

- row height 44 dp touch / 28 dp desktop;
- one leading 18 px icon or swatch;
- title 12 sp, secondary 11 sp muted, one trailing value/chevron;
- selection fill `#1E1E1E`, focus 1 px white inset;
- no per-row borders; separation by 1 px `#242424` or 4 dp gap;
- rows are built by named methods; a row is never built by a lambda that
  captures a document reference.
