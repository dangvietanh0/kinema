# Kinema Studio — Viewport-First Minimalist UI Design

**Date:** 2026-12-08  
**Backup Reference:** `/root/kinema/.backups/kinema-feedback-integration-v2-pre-ui`  
**Target:** Android Mobile & Tablet Touch (`44–48 dp` hit targets), Prisma3D / Reconn 4D–style viewport-first ergonomics  

---

## 1. Intent & Why

Kinema Studio currently packs too much persistent chrome around its 3D stage:
- A 21-button horizontally scrolling Scene action strip inside the top bar (`WorkspaceBar` + `ContextBar`), forcing horizontal swiping to reach core tools.
- A permanently docked `240 dp` right column + `44 dp` splitter on `>= 1024 dp` screens (`SceneWorkspace`) that consumes ~284 dp of stage width on boot.
- A permanently opaque `44 dp` bottom bar + `116×116 dp` `NavGizmo`.

This redesign restores the **3D viewport as the hero surface (85–95% of screen area by default)** while keeping every capability (Object transforms, Modeling, Rigging, Physics/Particles/Cloth, Keyframes/Curves, Materials, Compositing, Render/Export) fast and 1–2 taps away through three rules:
1. **Left Core Rail + Horizontal Contextual Strip:** Core gizmo tools (`Select`, `Move`, `Rotate`, `Scale`, `Snap`) stay pinned on the left rail in consistent muscle-memory slots, while task-specific tools (`Object`, `Multi`, `Model`, `Rig`, `Camera`, `Light`, `Physics`) appear in a compact horizontal contextual strip (scrollable if needed) without vertically overflowing short landscape phones.
2. **Toggleable drawers & menus:** Everything that does not need to stay side-by-side with continuous 3D manipulation (`Outliner`, `Inspector`, `Modeling Tools`, `Rig`, `Render`, `Add`, `Physics`, `View`) sits behind explicit open/close toggle buttons and defaults to **closed** on launch.
3. **Workflow-scoped controls:** Timeline configuration (`Clip`, `Loop`, `Fit`, `FPS`, `Duration`) lives inside the expanded Timeline header; Live Render Preview lives inside the Render float header and Project Menu.

---

## 2. Goals, Non-Goals, Anti-Goals

### Goals
- **Viewport >= 85% on boot** across phone portrait (`360×640`), phone landscape (`915×412`), and tablet/desktop (`1280×800`).
- **Zero 21-item horizontal tool scroll** in Scene mode and **zero horizontal overflow** down to `360×640`.
- **Contextual Tooling (`ToolRail` + `ContextualStrip`):** Shared transform core stays fixed on the left rail; contextual actions switch dynamically per task (`object`, `multi`, `group`, `model`, `rig`, `camera`, `light`, `physics`) and remain reachable on `360 dp` tall landscape phones without clipping.
- **Explicit open/close toggles** for `Outliner`, `Inspector`, `Add`, `Physics`, `Render`, `Modeling Tools`, `Rig`, and `Timeline`.
- **Optional wide-screen Pin/Dock** inside the right drawer header on `>= 1024 dp` screens so power users can pin the split column if desired, while defaulting to closed/floating overlay.
- **Keep pure-black OLED visual language** (`tokens.gd`: `#000000` stage, `#060606`–`#121212` surface ladder, IBM Plex Sans/Mono, Lucide vector SVG icons, desaturated axis colors).
- **Update UI contract test suites** (`shell`, `layout`, `feedback_chrome`, `feedback_timeline`, `feedback_graph`) so all 29 headless suites pass against the new architecture.

### Non-Goals
- Changing Document project format v5 or core simulation/export engines (`document.gd`, `physics_system.gd`, `particle_system.gd`, `cloth_system.gd`, `editable_mesh.gd`, `video_compositor.gd`, `glb_export.gd`).
- Adding new 3D modeling algorithms, radial pie menus, or custom icon packs.

### Anti-Goals
- Hiding `Select / Move / Rotate / Scale` inside multi-tap submenus.
- Leaving invisible full-width HUD containers with `MOUSE_FILTER_STOP` that block viewport orbit/pinch gestures.
- Dropping touch targets below `44 dp` in `compact` or `studio` layout modes.

---

## 3. Architecture & Layout Topology

### 3.1 Top Chrome (`WorkspaceBar`, `44 dp` single row, breakpoint `NARROW_BAR = 600 dp`)
The top bar stays a single `44 dp` strip anchored across the top edge (`SURFACE_2` with `1 px BORDER_SOFT` bottom hairline).

- **Wide / Landscape (`width >= 600 dp`):**
  - Left: `Back` (`44`), `Undo` (`44`), `Redo` (`44`), `Workspace Switch` (`Scene | Graph | Material`, `~186 dp`).
  - Center/Right (Scene):
    - Compact context pill (`Scene`, `Model · Face`, `Rig · Pose`, etc.)
    - `+ Add` (`plus`, `44`), `Outliner` (`layers`, `44`), `Inspector` (`sliders-horizontal`, `44`), `Render` (`clapperboard`, `44`), `Save` (`save`, `44`), `Menu` (`menu`, `44`).
    - Total minimum width `~580 dp` — fits `>= 600 dp` cleanly with zero scrolling.
  - Center/Right (Graph / Material): `ContextBar` mounts here with their concise action sets (`<= 8` items).
- **Narrow Phone (`width < 600 dp`, e.g. `360×640`, `412×915`) [Builder call]:**
  - Left: `Back` (`44`), compact `Workspace Switch` (`Scene | Graph | Mat`, `~132 dp`).
  - Right (Scene): `+ Add` (`plus`, `44`), single unified `Panel` drawer toggle (`layers`, `44` — opens the drawer with `Tree | Props` tabs inside its header!), `Save` (`save`, `44`), `Menu` (`menu`, `44`).
  - Total width = `44 + 132 + 44 + 44 + 44 + 44 + gaps (~16) = ~368 dp` -> tighten switch padding slightly (`~124 dp`) so `360 dp` fits with zero overflow (`<= 358 dp`) while keeping every button `>= 44×44 dp`.
  - `Undo`, `Redo`, and `Render` remain 1 tap inside `Menu` (`ProjectMenu`) on `< 600 dp` (matching the existing `WorkspaceBar` narrow contract).

### 3.2 Left Core `ToolRail` + Horizontal `ContextualStrip`
To eliminate vertical overflow on `800×360` and `915×412` landscape phones while keeping core gizmos and contextual tools 1 tap away:

#### A. Left `ToolRail` (`studio/src/ui/components/tool_rail.gd`)
- Floating vertical capsule anchored on the left of the stage (`left: 8 dp`, `top: 8 dp`, `44 dp` wide, `4 dp` gaps, `SURFACE_2` at ~92% alpha, `1 px BORDER_SOFT`, `R_FLOAT`).
- Contains **5 pinned core tools** (`236 dp` tall) + **1 collapse toggle** (`44 dp`, total `~284 dp`, wrapped in a touch-friendly vertical `ScrollContainer` if stage height `< 290 dp` such as `800×360` with an open timeline):
  1. `select` (`tool-select`)
  2. `move` (`tool-move`)
  3. `rotate` (`tool-rotate`)
  4. `scale` (`tool-scale`)
  5. `snap` (`magnet`, toggle)
  6. Collapse button (`panel-left`, collapses the rail to a single `44×44 dp` button in the top-left corner).
- Empty space around the rail uses `MOUSE_FILTER_IGNORE` so viewport orbit gestures pass through.

#### B. Horizontal `ContextualStrip` (`studio/src/ui/components/contextual_strip.gd`)
- Compact floating horizontal bar (`44 dp` tall, `SURFACE_2` at ~92% alpha, `1 px BORDER_SOFT`, `R_FLOAT`) anchored cleanly in the stage:
  - Positioned top-center (or bottom-center above the transport pill when visible) without colliding with `ToolRail` (`left >= 60 dp`) or `NavGizmo` (`right >= 100 dp`), and **horizontally touch-scrollable** (`ScrollContainer` + drag pass-through) whenever tools exceed the center width (such as `model` mode on narrow phones).
- Dynamically swaps contents based on `_resolve_tool_context()`:
  1. **`model`** (`_studio_mode == "model"`):
     - Mode group: `Obj` (`model_obj`), `Vert` (`model_vert`), `Edge` (`model_edge`), `Face` (`model_face`)
     - Ops: `Extrude`, `Inset`, `Bevel`, `Subdiv`, `Tools` (toggle `ModelingPanel` drawer), `Done` (`animate_mode`)
  2. **`rig`** (`_rig_float.is_open()`):
     - `Pose` / `Edit` toggle, `Axis` (`Free/X/Y/Z`), `Add bone` (in Edit), `Reset`, `Tools` (`RigPanel`), `Done`
  3. **`multi`** (`selected_ids.size() > 1`):
     - `Group`, `Duplicate`, `Delete`, `Frame`
  4. **`group`** (group selected):
     - `Ungroup`, `Duplicate`, `Delete`, `Frame`
  5. **`camera`** (camera selected):
     - `Look through` (`camera_view`), `Duplicate`, `Delete`, `Frame`
  6. **`light`** (light selected):
     - `Props` (opens Inspector directly to Light section), `Duplicate`, `Delete`, `Frame`
  7. **`physics`** (`particle`, `cloth`, `force_field`, or `physics.enabled`):
     - `Simulate` / `Stop`, `Reset`, `Bake`, `Physics` (menu/Inspector), `Delete`
  8. **`object`** (default single mesh/object selected):
     - `Model` (enters Model mode; converts primitive to editable mesh if needed), `Rig` (opens Rig float when rigged or ready), `Duplicate`, `Delete`, `Frame`
  9. **Empty selection (`selected_id == ""`):**
     - Strip hides (`visible = false`) or shows only `Frame` + `+ Add`, maximizing open viewport!

### 3.3 Relocated Scene Actions & `ProjectMenu` [Workflow + Builder Calls]
- **Expanded Timeline Header (`timeline.gd`):**
  - When Timeline is collapsed (`TransportBar` pill), none of the clip-tuning clutter is shown.
  - When Timeline is expanded in Scene mode, the Timeline header exposes `Clip` selector, `Loop` toggle, `Fit` button, `FPS` chip, and `Duration` chip cleanly on the timeline pane itself (no longer crowding the 3D Scene top bar).
- **Render & Live Preview (`render_panel.gd` / `render_float.tscn`):**
  - `Live Render Preview` (`set_render_preview`) moves into the **`RenderFloat` header** (a direct toggle icon/button right next to Render/Export/Comp) and into **`ProjectMenu`**.
- **View / Grid / Camera (`ProjectMenu` + optional HUD toggle):**
  - `ProjectMenu` preserves **all existing menu rows** (`settings`, `import`, `graphics`, `interface`, `performance`, `instrumentation`, `reset_layout`, `shortcuts`, `about`, `close`) so no existing workflow or test regresses, and adds clean entries for `Physics`, `Rig`, `Live Render Preview`, `Grid` toggle, `Frame selection`, `Video Reference`, and `Audio`.

### 3.4 Toggleable Right Drawer (`SceneWorkspace`)
- **Default state on boot:** Closed (`0 dp` reserved width on all screen sizes, including `>= 1024 dp`).
- **Floating Drawer (`< 1024 dp`, and unpinned `>= 1024 dp`):**
  - Tapping `Outliner` or `Inspector` (or `Panel` on `< 600 dp`, or `Tools` in Modeling) opens a `280–320 dp` right-edge panel with a `44 dp` header containing:
    - Quick tab switch **`Tree | Props`** (so users flip between hierarchy and properties in 1 tap).
    - **`Pin` toggle (`panel-right`)** on `>= 1024 dp` screens.
    - **`Close` button (`x`)**.
  - **Gesture non-blocking on `>= 600 dp`:** Unpinned drawer keeps `MOUSE_FILTER_IGNORE` on the background outside the drawer panel so users can inspect/scrub properties while orbiting the 3D viewport directly. Below `600 dp` (narrow phone), a light scrim dismisses the drawer on outside tap.
- **Pinned Dock (`>= 1024 dp` when `Pin` is toggled on) [Builder call]:**
  - Restores `SceneWorkspace`'s existing docked `RightColumn` + `ColumnSplitter` (`set_right_column_docked(true)`), docking the vertically stacked `Outliner` + `Inspector` (or `ModelingPanel` in Model mode) beside the stage and persisting `ui.scene.column_width`. Default remains unpinned (`false`).

### 3.5 Viewport HUD (`EditorView` & `NavGizmo`)
- **`NavGizmo`:** Compact `84×84 dp` (`TIP_RADIUS = 18.0`, `LABEL_SIZE = 11`), anchored top-right (`right: 10 dp`, `top: 10 dp`, automatically inset left when a right drawer is open) so it stays completely clear of the bottom transport pill and `ContextualStrip`.
- **Passive Readouts:** `DRAFT` chip and 11 sp mono `FpsLabel` (`MOUSE_FILTER_IGNORE`) sit unobtrusively top-left (offset right of `ToolRail` when open).

### 3.6 Compact Bottom Transport & Expandable Timeline
- **Collapsed state (default):**
  - On `width >= 600 dp`: centered floating compact transport pill anchored `8 dp` above bottom edge (`height: 44 dp`, natural width `~320–380 dp`, `SURFACE_2`, `1 px BORDER_SOFT`, `R_FLOAT`) containing `Expand ^`, `Skip`, `Play/Pause`, `Timecode`, `+ Key`, and `Assign Graph` (when enabled). Viewport renders full-bleed into the bottom-left and bottom-right corners.
  - On `width < 600 dp`: full-width `44 dp` bottom bar so every button clears `44 dp` cleanly.
- **Expanded state:** Docked `Timeline` band (`120 dp` to `35%` height, resizable drag handle, exposing `Clip`, `Loop`, `Fit`, `FPS`, `Duration`, Dope sheet, and collapse `v`).
- **Modeling mode:** Transport pill and timeline band hide (`visible = false`).

### 3.7 Graph, Material, and Home Refinements [Builder call]
- **GraphWorkspace (`graph_workspace.gd`):**
  - Add `Tracks` (`layers`) and `Graphs` (`chart-spline`) toggle buttons directly into Graph's `ContextBar` and remove the redundant `44 dp` `NarrowBar` row, saving `44 dp` vertically on narrow screens.
  - Below `1024 dp`, `TracksPanel` and `SavedGraphsPanel` default to collapsed behind those toggle overlays; on `>= 1024 dp`, both start open and can be toggled closed/open via the same buttons.
- **MaterialWorkspace (`material_workspace.gd`):**
  - Keep `Materials` toggle in Material's `ContextBar`, remove the redundant `44 dp` `NarrowBar`, and default `LibraryPanel` to collapsed below `1024 dp` (toggleable overlay), while `>= 1024 dp` starts open and remains toggleable.
- **Home (`home.gd`):**
  - Preserve pure-black list/table responsiveness with tightened header/card rhythm and clear `+ New Project` action.

---

## 4. Compatibility & State Preservation

- Core simulation/data modules (`document.gd`, `physics_system.gd`, `particle_system.gd`, `cloth_system.gd`, `editable_mesh.gd`, `rig_system.gd`, `animation_system.gd`, `material_system.gd`, `video_compositor.gd`, `glb_export.gd`) and project format v5 remain untouched in data schema and simulation math.
- Existing `Editor` and `SceneWorkspace` public methods (`set_workspace`, `set_studio_mode`, `apply_layout`, `open_rig_float`, `open_render_float`, `set_render_preview`, `select_graph_context`, `band_height`, `set_band_height`, `set_timeline_expanded`, `set_column_width`, `toggle_panel`, `close_panel`) remain intact, joined by `tool_rail()` and `contextual_strip()`.

---

## 5. Verification Plan

1. **Unchanged Core/Simulation Suites (must pass 100%):**
   `animation`, `basalt`, `capture`, `class_cache`, `environment`, `export`, `gizmo`, `graph_library`, `graphics`, `hierarchy`, `materials`, `media`, `modeling_cloth_comp`, `object_visuals`, `physics_particles`, `rig`, `scene_formats`, `smoke`, `ui_scenes`, `feedback_assign`, `feedback_gizmos`, `feedback_scroll`.
2. **Updated UI Contract Suites:**
   - `shell.gd`: verifies compact `WorkspaceBar` (zero 21-item scroll strip in Scene, `< 600 dp` unified drawer toggle), `ToolRail` + `ContextualStrip` context switching (`object`, `multi`, `group`, `model`, `rig`, `camera`, `light`, `physics`), toggleable drawers & menus, floating transport pill, `>= 85%` viewport area on boot, and preserved `ProjectMenu` rows.
   - `layout.gd`: verifies `360×640`, `412×915`, `600×960`, `915×412`, `800×360`, `1024×768`, `1280×800` across `compact`/`studio`/`desktop` with zero horizontal/vertical overflow, no HUD collisions between `ToolRail`/`ContextualStrip`/`NavGizmo`/`TransportBar`, and `>= 44 dp` touch hit targets.
   - `feedback_chrome.gd`, `feedback_timeline.gd`, `feedback_graph.gd`: updated for default-unpinned right drawer, `84×84` `NavGizmo`, expanded Timeline header actions, and `GraphWorkspace` ContextBar toggles while preserving all splitter, scrollbar, active-style, and drag contracts.
3. **Final Gate:** Full 29/29 headless test run + `./scripts/prepare-basalt.sh --check` + `git diff --check`.
