# Kinema Studio Viewport-First UI Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Redesign Kinema Studio's UI into a Prisma3D/Reconn4D-inspired, viewport-first touch interface where the 3D stage owns 85–95% of the screen by default, tools adapt dynamically via a pinned core `ToolRail` + horizontal `ContextualStrip`, and secondary panels live behind open/close toggles.

**Architecture:** `WorkspaceBar` becomes a single uncrowded `44 dp` top bar with workspace tabs and panel/menu toggles (no 21-item Scene horizontal scroll list). `SceneWorkspace` defaults to closed drawers (`0 dp` reserved right column), mounts a left floating `ToolRail` (5 core tools + collapse toggle) and a horizontal scrollable `ContextualStrip` driven by `Editor._resolve_tool_context()`, and uses a centered floating `TransportBar` pill that expands into the `Timeline` band (which owns `Clip/Loop/Fit/FPS/Duration`). `GraphWorkspace` and `MaterialWorkspace` drop their redundant `44 dp` `NarrowBar` and move side-panel toggles onto `ContextBar`, collapsing panels below `1024 dp`.

**Tech Stack:** Godot Engine 4.7.2-stable (GDScript, `.tscn`), `Basalt` UI components, `Kit`/`Tokens` monochrome OLED design system (`#000000` / `#060606` / `#0C0C0C`), `xvfb-run` + `capture.gd` for live PNG capture and geometry verification.

**Spec:** `docs/superpowers/specs/2026-12-08-viewport-first-ui-design.md`

## Global Constraints

- Touch targets `>= 44×44 dp` across `compact` and `studio` layout modes (`4 dp`+ spacing).
- Zero horizontal or vertical overflow at `360×640`, `412×915`, `600×960`, `915×412`, `800×360`, `1024×768`, `1280×800`.
- Pure-black monochrome palette from `studio/src/ui/tokens.gd`; SVG icons from `studio/assets/icons/` only (no emojis).
- Empty HUD areas around floating rails/pills/drawers must use `MOUSE_FILTER_IGNORE` so viewport orbit/pinch gestures are never blocked.
- Preserve Document project format v5 and all core simulation/export subsystems unchanged.
- All 29 headless test suites + `xvfb-run` screenshot/geometry verification must pass cleanly.

## Review Focus

1. **Narrow top bar overflow at `360×640`:** Verify `Back + Switch + Add + Panel + Save + Menu` fits `<= 360 dp` with zero horizontal clipping and `>= 44 dp` targets.
2. **Short landscape HUD collision (`800×360`, `915×412`):** Verify `ToolRail`, `ContextualStrip`, `NavGizmo` (`84×84`), and floating `TransportBar` pill never overlap each other or clip off-screen, including in `model` mode.
3. **Viewport orbit pass-through with open drawer (`>= 600 dp`):** Verify opening `Outliner` or `Inspector` at `915×412` or `1280×800` allows dragging on the open 3D stage to orbit without closing or blocking gestures.
4. **Relocated Scene actions reachability:** Verify `Clip`, `Loop`, `Fit`, `FPS`, `Duration` work from expanded Scene Timeline, `Live Render Preview` works from `RenderFloat` header and `ProjectMenu`, and `Undo/Redo` work from `ProjectMenu` below `600 dp`.
5. **Context switching stability:** Verify `ToolRail` core stays constant while `ContextualStrip` updates accurately across `object`, `multi`, `group`, `model` (`obj/vert/edge/face`), `rig`, `camera`, `light`, `physics`, and empty selection.

---

### Task 1: Compact `NavGizmo` (`84×84`), Dynamic HUD Inset & `RenderFloat` Live Preview Toggle

**Files:**
- Modify: `studio/src/ui/components/nav_gizmo.gd`
- Modify: `studio/src/viewport/editor_view.gd`
- Modify: `studio/src/app/float_panel.gd`
- Modify: `studio/src/app/render_float.gd`
- Modify: `studio/src/app/editor.gd`
- Test: `studio/tests/gizmo.tscn`, `studio/tests/shell.gd`

**Interfaces:**
- `EditorView.set_hud_right_inset(inset: float) -> void`: offsets top-right HUD (`NavGizmo` + `FpsLabel`) left when a right drawer/column is visible.
- `FloatPanel.add_header_action(id: String, icon_name: String, tooltip: String, toggle := false) -> Button`: adds an optional `44×44 dp` action button before Chevron/Close; `Editor` connects `render_preview` on `RenderFloat`.

- [ ] **Step 1: Update `NavGizmo` dimensions in `studio/src/ui/components/nav_gizmo.gd`**
  - Set `GIZMO_SIZE := 84.0`, `TIP_RADIUS := 18.0`, `LABEL_SIZE := 11`, `LABEL_GAP := 7.0` (maintaining crisp projection and >=36-44 dp tap zones around axis tips).
- [ ] **Step 2: Anchor `NavGizmo` top-right in `EditorView._build_hud()` and add `set_hud_right_inset(inset: float)`**
  - Move `_nav_gizmo` from `PRESET_BOTTOM_RIGHT` to `PRESET_TOP_RIGHT` (`top: 8 dp`, `right: -10 dp - _hud_right_inset`), and position `_fps_label` cleanly below or left of it (`MOUSE_FILTER_IGNORE`).
  - Expose `nav_gizmo() -> Control` and `set_hud_right_inset(inset: float) -> void`.
- [ ] **Step 3: Add header action support to `FloatPanel` and mount Live Preview toggle in `RenderFloat`**
  - Add `add_header_action(...)` and `set_header_action_active(id: String, active: bool)` to `float_panel.gd`.
  - In `editor.gd`, add `render_preview` (`clapperboard` toggle) to `_render_float` header wired to `set_render_preview(not _render_mode)`, synced inside `_sync_context_state()` and `set_render_preview()`.
- [ ] **Step 4: Run `gizmo` and `object_visuals` suites**
  - Run: `timeout 300 /tmp/opencode/godot/Godot_v4.7.2-stable_linux.arm64 --headless --path studio res://tests/gizmo.tscn`
  - Expected: `GIZMO RESULT: PASS`.

---

### Task 2: Create Left `ToolRail` & Horizontal `ContextualStrip` Components

**Files:**
- Create: `studio/src/ui/components/tool_rail.gd`
- Create: `studio/src/ui/components/contextual_strip.gd`

**Interfaces:**
- `ToolRail` (`extends Control`):
  - Signals: `action_requested(id: String)`, `collapsed_changed(collapsed: bool)`
  - Methods: `set_actions(actions: Array)`, `set_action_active(id: String, active: bool)`, `set_action_enabled(id: String, enabled: bool, reason := "")`, `action_button(id: String) -> Button`, `set_collapsed(collapsed: bool)`, `is_collapsed() -> bool`, `set_touch_mode(enabled: bool)`, `rail_rect() -> Rect2`
- `ContextualStrip` (`extends PanelContainer`):
  - Signals: `action_requested(id: String)`
  - Methods: `set_actions(actions: Array)`, `set_action_active(id: String, active: bool)`, `set_action_enabled(id: String, enabled: bool, reason := "")`, `action_button(id: String) -> Button`, `visible_action_ids() -> PackedStringArray`, `set_context_label(text: String)`, `set_max_width(width: float)`, `set_touch_mode(enabled: bool)`

- [ ] **Step 1: Implement `studio/src/ui/components/tool_rail.gd`**
  - Outer `Control` uses `MOUSE_FILTER_IGNORE`; inner `PanelContainer` (`SURFACE_2` at `Color(0.047, 0.047, 0.047, 0.92)`, `R_FLOAT`, `1 px BORDER_SOFT`) contains a vertical `ScrollContainer` (hidden scrollbars, touch-drag safe) + `VBoxContainer` (`4 dp` separation) of `44×44 dp` `Kit.icon_button` controls plus a bottom collapse toggle (`panel-left`).
  - Active button uses `SURFACE_ACTIVE` + `2 px` left/bottom `FOCUS_BRIGHT` highlight (`Kit.FOCUS_BRIGHT`), matching `ContextBar` active contrast.
  - When collapsed, only a single `44×44 dp` floating icon button (`panel-left` / `tool-select`) stays visible at top-left (`8, 8`).
- [ ] **Step 2: Implement `studio/src/ui/components/contextual_strip.gd`**
  - `PanelContainer` (`height: 44 dp`, `SURFACE_2` at 92% alpha, `R_FLOAT`, `1 px BORDER_SOFT`) with an optional compact context chip (`11 sp` muted label) + horizontal `ScrollContainer` (`SCROLL_MODE_SHOW_NEVER` / touch-drag pass-through) + `HBoxContainer` (`4 dp` separation) of `44 dp` tall icon/text buttons.
  - `set_max_width(width: float)` constrains width between `ToolRail` and `NavGizmo`/right drawer so it never overlaps either corner.
  - Hides cleanly (`visible = false`) when `actions` is empty.
- [ ] **Step 3: Parse-check both scripts with Godot headless**
  - Run: `timeout 60 /tmp/opencode/godot/Godot_v4.7.2-stable_linux.arm64 --headless --path studio --quit`
  - Expected: clean exit 0, zero parse/script errors.

---

### Task 3: Streamline `WorkspaceBar`, Right Drawer (`SceneWorkspace`) & Floating `TransportBar`

**Files:**
- Modify: `studio/src/ui/components/workspace_bar.gd`
- Modify: `studio/src/ui/scenes/workspace_bar.tscn`
- Modify: `studio/src/ui/components/workspace_panel.gd`
- Modify: `studio/src/app/scene_workspace.gd`
- Modify: `studio/src/app/scene_workspace.tscn`
- Modify: `studio/src/ui/components/transport_bar.gd`

**Interfaces:**
- `WorkspaceBar`:
  - Methods: `set_scene_toggles_visible(enabled: bool)`, `scene_button(id: String) -> Button` (`add`, `scene_tree`, `inspector`, `render`, `panel`), `set_action_active(id: String, active: bool)`, `set_compact_drawer_mode(narrow: bool)` (swaps `scene_tree`+`inspector`+`render` for unified `panel` + `add` when `< 600 dp` so `360 dp` fits with zero overflow).
- `WorkspacePanel`:
  - Signals: `tab_requested(id: String)`, `pin_toggled(pinned: bool)`
  - Methods: `set_tabs(tabs: Array, active_id: String)`, `set_pin_visible(visible: bool, pinned := false)`, `set_scrim_enabled(enabled: bool)` (`false` when `>= 600 dp` so viewport stays interactive behind/beside the floating drawer).
- `SceneWorkspace`:
  - Defaults `outliner_hidden = true`, `inspector_hidden = true` on boot (`0 dp` reserved right column).
  - Mounts `ToolRail` and `ContextualStrip` inside a stage HUD overlay container (`MOUSE_FILTER_IGNORE`, synced to stage bounds).
  - Positions `TransportBar` as a centered floating pill (`8 dp` bottom margin, natural width `<= 380 dp`, `SURFACE_2`, `1 px BORDER_SOFT`, `R_FLOAT`) when `size.x >= 600 dp`, and full-width `44 dp` bar when `size.x < 600 dp`.

- [ ] **Step 1: Update `WorkspaceBar` (`workspace_bar.gd` + `.tscn`)**
  - Keep `Back`, `Undo`/`Redo` (`>= 600 dp`), `BSSegmented` (`Scene | Graph | Material`, tight compact labels `Scene | Graph | Mat` `< 600 dp` with compact segment padding so total width `<= 356 dp` at `360 dp`), `ToolFrame` (`ContextBar` visible for Graph/Material, hidden or compact context pill in Scene), Scene quick buttons (`add`, `scene_tree`, `inspector`, `render` on `>= 600 dp`; `add`, `panel` on `< 600 dp`), `Save` (with dirty dot), `Menu`.
- [ ] **Step 2: Update `WorkspacePanel` (`workspace_panel.gd`)**
  - Add optional header `Tree | Props` tab buttons (`set_tabs`), optional `Pin` toggle (`set_pin_visible`), and `set_scrim_enabled(bool)` so `>= 600 dp` floating drawers let pointer orbit/tap pass through outside the drawer rectangle.
- [ ] **Step 3: Update `SceneWorkspace` (`scene_workspace.gd` + `.tscn`) & `TransportBar` (`transport_bar.gd`)**
  - Default `_outliner_hidden = true`, `_inspector_hidden = true` (not persisted until user explicitly pins/toggles).
  - Update `_apply_geometry()` for the floating centered transport pill (`size.x >= 600.0` and `not _timeline_expanded`) vs. full-width bottom band when expanded or `< 600.0`.
  - When `_timeline_expanded` is false on `>= 600 dp`, `_body.offset_bottom = 0.0` so the 3D viewport renders full-bleed behind the bottom corners around the centered transport pill!
  - Add `tool_rail()`, `contextual_strip()`, and `hud_layer()` getters and keep HUD positioning updated on `resized` (keeping `ContextualStrip` clear of `ToolRail` on left and `NavGizmo`/drawer on right).

---

### Task 4: Wire `Editor` Context Switching, Expanded Timeline Controls & `ProjectMenu`

**Files:**
- Modify: `studio/src/app/editor.gd`
- Modify: `studio/src/ui/timeline.gd`

**Interfaces:**
- `Editor`:
  - `tool_rail() -> Control`
  - `contextual_strip() -> Control`
  - `_resolve_tool_context() -> String` -> `"model" | "rig" | "multi" | "group" | "camera" | "light" | "physics" | "object" | ""`
  - `_sync_contextual_tools() -> void`
  - `set_drawer_pinned(pinned: bool) -> void`
- `Timeline`:
  - Exposes compact `Clip`, `Loop`, `Fit`, `FPS`, `Duration` controls inside its expanded header when in Scene mode (`_dope_only == true` hides only Dope/Graph switch, not timeline settings).

- [ ] **Step 1: Wire `WorkspaceBar` Scene buttons + `ToolRail` + `ContextualStrip` in `editor.gd`**
  - Connect `WorkspaceBar` actions (`add`, `scene_tree`, `inspector`, `render`, `panel`) and `ToolRail`/`ContextualStrip` `action_requested`.
  - Implement `_resolve_tool_context()` and `_sync_contextual_tools()`, triggered on `selection_changed`, `multi_selection_changed`, `object_changed`, `scene_changed`, `set_studio_mode`, `open_rig_float`, `close_rig_float`, and physics state changes.
  - Wire new actions: `snap` (toggle timeline snap), `duplicate` (`doc.duplicate_selected()`), `delete` (`_confirm_delete_selected()` / `doc.delete_selected()`), `group` (`doc.group_selected()`), `ungroup` (`doc.ungroup_object()`), `rig_open` (`open_rig_float()`), `physics_sim`, `physics_reset`, `physics_bake`, `physics_menu`, `light_props`.
- [ ] **Step 2: Wire Right Drawer `Tree | Props` tabs, `< 600 dp` scrim vs `>= 600 dp` pass-through, and `>= 1024 dp` `Pin`**
  - Tapping `Outliner` or `Inspector` opens/closes the floating drawer directly (`set_scrim_enabled(size.x < 600.0)`), sets `Tree | Props` tabs in `WorkspacePanel`, and shifts `EditorView.set_hud_right_inset(drawer_w)` cleanly so `NavGizmo` never collides.
  - Tapping `Pin` (`>= 1024 dp`) toggles `_drawer_pinned`, docking `Outliner` + `Inspector` (or `ModelingPanel`) into `SceneWorkspace.RightColumn` with `ColumnSplitter`.
  - Tapping `ModelingPanel` (`modeling_panel`) opens it cleanly in the same right drawer (default closed on entering Model mode so the viewport stays huge until the user needs numeric Extrude/Inset/Bevel/Mirror fields!).
- [ ] **Step 3: Move `Clip`, `Loop`, `Fit`, `FPS`, `Duration` into expanded Scene `Timeline` header (`timeline.gd`)**
  - Keep `_dope_only` hiding the `Dope | Graph` switch in Scene, while allowing `_pane_header_panel` (or a compact Scene row inside `_pane_header_panel`) to expose `Clip`, `Loop`, `Fit`, `FPS`, and `Duration` when expanded.
- [ ] **Step 4: Enrich `ProjectMenu` in `editor.gd`**
  - Keep every existing row (`undo/redo` `< 600 dp`, `settings`, `import`, `graphics`, `interface`, `performance`, `instrumentation`, `reset_layout`, `shortcuts`, `about`, `close`) and add a clean `Tools & View` group (`Physics`, `Rig`, `Live Render Preview`, `Grid`, `Frame selection`, `Video Reference`, `Audio`) so everything formerly in the 21-item strip remains reachable.
- [ ] **Step 5: Run `smoke`, `animation`, `physics_particles`, `modeling_cloth_comp`, `hierarchy`, `rig` suites**
  - Verify core workflows still pass with zero regressions.

---

### Task 5: Streamline `GraphWorkspace`, `MaterialWorkspace`, and `Home`

**Files:**
- Modify: `studio/src/app/graph_workspace.gd`
- Modify: `studio/src/app/graph_workspace.tscn`
- Modify: `studio/src/app/material_workspace.gd`
- Modify: `studio/src/app/material_workspace.tscn`
- Modify: `studio/src/app/editor.gd` (`_context_actions` for `graph` and `material`)
- Modify: `studio/src/app/home.gd`

- [ ] **Step 1: Move Graph `Tracks` and `Graphs` toggles onto `ContextBar` and remove `NarrowBar`**
  - Add `tracks` (`layers`, toggle) and `graphs` (`chart-spline`, toggle) to `_context_actions("graph")` in `editor.gd` and wire them to `GraphWorkspace.toggle_tracks_panel()` / `toggle_graphs_panel()`.
  - Update `graph_workspace.gd`: set `DOCK_BREAK := 1024.0` (under `1024 dp`, `TracksPanel` and `SavedGraphsPanel` default to collapsed overlay; at `>= 1024 dp`, they dock unless toggled closed). Hide/remove the `44 dp` `NarrowBar` row.
- [ ] **Step 2: Streamline `MaterialWorkspace` `< 1024 dp` breakpoint and remove `NarrowBar`**
  - Update `material_workspace.gd`: below `1024 dp`, `LibraryPanel` defaults to collapsed behind `ContextBar`'s `panel` (`Materials`) toggle button; remove `NarrowBar` row.
- [ ] **Step 3: Polish `Home` (`home.gd`) spacing and action clarity**
  - Ensure clean rhythm, zero scroll/overflow warnings, and uncluttered `+ New Project` flow.
- [ ] **Step 4: Run `materials` and `graph_library` suites**
  - Verify `materials` and `graph_library` pass.

---

### Task 6: Update UI Contract Tests & Run Real `xvfb-run` Screenshots + Geometry Audit

**Files:**
- Modify: `studio/tests/shell.gd`
- Modify: `studio/tests/layout.gd`
- Modify: `studio/tests/feedback_chrome.gd`
- Modify: `studio/tests/feedback_timeline.gd`
- Modify: `studio/tests/feedback_graph.gd`
- Modify: `studio/tests/capture.gd`

- [ ] **Step 1: Update `studio/tests/shell.gd`, `layout.gd`, `feedback_chrome.gd`, `feedback_timeline.gd`, `feedback_graph.gd`**
  - Assert `>= 85%` viewport ratio on boot across `360×640`, `915×412`, `1280×800`.
  - Assert `ToolRail` + `ContextualStrip` behavior across `object`, `multi`, `group`, `model`, `rig`, `camera`, `light`, `physics`.
  - Assert toggleable right drawer (`Outliner`, `Inspector`, `Tree | Props` tabs, `>= 1024 dp` `Pin` dock + splitter, viewport orbit pass-through on `>= 600 dp`).
  - Assert floating `TransportBar` pill + expanded Scene `Timeline` header (`Clip`, `Loop`, `Fit`, `FPS`, `Duration`).
  - Assert zero overflow and `>= 44 dp` touch targets across all 7 resolutions.
- [ ] **Step 2: Capture real `xvfb-run` PNG screenshots & `KINEMA_CAPTURE_GEOMETRY=1` across key screens**
  - Add capture actions if missing (`model-mode`, `drawer-outliner`, `drawer-inspector`, `timeline-expanded`, `physics-context`) in `capture.gd`.
  - Capture under `xvfb-run` to `/tmp/opencode/ui_shots/`:
    - `compact_360x640_scene.png`
    - `studio_915x412_scene.png`
    - `studio_915x412_model.png`
    - `studio_915x412_drawer.png`
    - `studio_800x360_model.png`
    - `desktop_1280x800_scene.png`
    - `desktop_1280x800_graph.png`
    - `desktop_1280x800_material.png`
  - Run a Python verification script inspecting every captured PNG (resolution, non-black viewport fill, brightness/contrast stats) AND verifying all geometry rects (zero overlaps, `>= 85%` stage occupancy on boot, all widgets inside bounds). Fix any visual/overlap defect caught by the real screenshots before proceeding!

---

### Task 7: Full 29-Suite Verification & Hygiene Check

**Files:**
- Check: all 29 scenes in `studio/tests/*.tscn`

- [ ] **Step 1: Run all 29 headless suites sequentially**
  - Run the full loop to `/tmp/opencode/all_tests_ui_v2.log` and verify 29/29 exit 0.
- [ ] **Step 2: Run `./scripts/prepare-basalt.sh --check` and `git diff --check`**
  - Expected: `CLASS CACHE OK: 22 classes`, `diff-check=0`.
- [ ] **Step 3: Verify no debug prints, clean `settings.json` isolation, and confirm backup intact at `/root/kinema/.backups/kinema-feedback-integration-v2-pre-ui`.**
