# Prodot Studio Upgrades Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver Android shared render output (`Prodot Studio/rendered`), hamburger menu icon fix, Blender/Prisma3D 3-tier looping with working Motion Graph easing across loops, lightweight Preview vs interactive Real-Time Render shading, Forward+ & render-time optimizations, full Prodot Studio rebrand, and new SVG launcher/splash artwork while preserving the existing viewport-first UI layout.

**Architecture:** All viewport preview/render shading overrides live inside `EditorView` + `Gfx` without mutating document object properties or user preferences. Animation looping separates transport loop (`doc.loop`), per-clip/strip repeat (`AnimationSystem` + `ClipMixer`), and per-object cycles (`anim_loop`), all routed through a shared time-wrapping Motion Graph evaluator. Android exports stage locally then publish to shared `Prodot Studio/rendered` storage via `ProdotStorage.java` (`MediaStore` on API 29+).

**Tech Stack:** Godot 4.7.2-stable GDScript, Vulkan Forward+ / Mobile, Android Java (`MediaCodec`, `MediaStore`), `SceneTree` headless test runner.

**Spec:** `docs/superpowers/specs/2026-12-10-prodot-studio-design.md`

## Global Constraints
- Preserve the existing viewport-first UI layout (`WorkspaceBar`, `ToolRail`, `ContextualStrip`, `WorkspacePanel`, `TransportBar`, `NavGizmo`).
- Never call `JavaClassWrapper` on desktop/headless or inside Godot Android Editor (`OS.has_feature("editor")`).
- Keep `user://` and format v1–v5 compatibility intact; new object/strip fields (`anim_loop`, `repeat`) must default cleanly for older saves.
- Pass all 29 headless test suites (`failures=0`), `./scripts/prepare-basalt.sh --check`, and `git diff --check`.

## Review Focus
1. **Looped Motion Graph evaluation outside `[start, end]`:** An object with keys at `[0.0s .. 1.5s]` and a `cubic` or `preset` Motion Graph curve, set to `anim_loop = "repeat"` or `"ping_pong"`, evaluated at `t = 2.0s` or `3.5s` in `Document._process()`, `seek()`, `ClipMixer`, and `SequenceRenderer` must follow the Motion Graph easing curve on every cycle instead of clamping or falling back to linear.
2. **Preview vs Capture Isolation:** While `Preview` mode (`render_mode == false`) disables scene `Light3D` nodes, shadows, and GI/post-processing, invoking `capture_still()` or `capture_with_camera()` must temporarily restore full/optimized lights, shadows, and effects for the exported image and cleanly restore `Preview` mode afterward.
3. **Interactive Real-Time Render:** Toggling `render_preview` (`render_mode = true`) must enable full scene lighting/shadows/Gfx while keeping `WorkspaceBar`, `ToolRail`, `ContextualStrip`, `WorkspacePanel`, orbit, picking, and transform gizmos completely functional.
4. **Android Scoped Storage Safety:** `RenderExport.default_output_root()` and `ProdotStorage` must never break headless/desktop tests that pass `"user://..."` paths, and must return clean fallback paths when `Android` `JavaClassWrapper` is absent.
5. **Rebrand vs Internal Plumbing:** Renaming user-facing strings, package `studio.prodot.app`, `ProdotStudio`, and `ProdotVideoEncoder` must not break `basalt_kinema.tres` or internal `KinemaScrollDrive` / `.kmat` expectations.

---

### Task 1: Rebrand to Prodot Studio, Icon Fix & New SVG Icon/Splash

**Files:**
- Modify: `studio/src/app/editor.gd` (`_open_project_menu`, `_show_about`, `_default_glb_path`, `_still_base_name`, toasts/titles)
- Modify: `studio/src/app/home.gd`
- Modify: `studio/src/core/project_store.gd`
- Modify: `studio/src/core/android_video.gd`
- Modify: `studio/project.godot`
- Modify: `studio/android/app/res/values/strings.xml`
- Modify: `studio/android/app/res/values/themes.xml`
- Modify: `studio/android/app/AndroidManifest.xml`
- Create: `studio/android/app/java/studio/prodot/media/ProdotVideoEncoder.java`
- Create: `studio/android/app/java/studio/prodot/media/ProdotVideoFrames.java`
- Delete: `studio/android/app/java/studio/kinema/media/KinemaVideoEncoder.java`, `KinemaVideoFrames.java`
- Modify: `studio/android/icon/icon.svg`, `foreground.svg`, `monochrome.svg`, `splash.svg`
- Modify: `studio/tools/render_android_icons.gd`
- Modify: `scripts/stage-android.sh`, `BUILD.md`, `README.md`, `LICENSE`, `.github/workflows/build.yml`
- Test: `studio/tests/shell.gd`, `studio/tests/smoke.gd`, `studio/tests/media.gd`, `studio/tests/export.gd`

**Interfaces:**
- Produces: `Prodot Studio` app identity (`ProdotStudio` user dir, `studio.prodot.app` Android package, `studio.prodot.media.ProdotVideoEncoder` & `ProdotVideoFrames`, `prodot_splash.png`, regenerated `mipmap-*/icon*.png`), and non-duplicate `"orbit"` icon on `ProjectMenu` `"physics"`.

- [ ] **Step 1: Add failing assertions in `studio/tests/shell.gd` and `studio/tests/smoke.gd`**
  - Verify `ProjectMenu` `"physics"` row uses `"orbit"` (distinct from `"graphics"` `"gauge"`), `ProjectSettings.get_setting("application/config/name") == "Prodot Studio"`, and `About` / export prefixes use `Prodot`.
- [ ] **Step 2: Run `shell` and `smoke` tests to verify RED**
  - Run: `timeout 180 /tmp/opencode/godot/Godot_v4.7.2-stable_linux.arm64 --headless --path studio res://tests/shell.tscn`
- [ ] **Step 3: Fix `ProjectMenu` icon & rebrand app/Java/Android/build metadata**
  - Update `_open_project_menu()` (`"physics"` -> `"orbit"`), `About Prodot Studio`, `Prodot_*` / `prodot_export.*` filenames, `project.godot` (`Prodot Studio`, `ProdotStudio`), `Store` legacy `KinemaStudio` fallback check, `ProdotVideoEncoder.java` / `ProdotVideoFrames.java`, `android_video.gd`, `strings.xml`, `themes.xml`, `stage-android.sh`, `BUILD.md`, `README.md`, `LICENSE`, `.github/workflows/build.yml`.
- [ ] **Step 4: Redraw `studio/android/icon/{icon,foreground,monochrome,splash}.svg` and regenerate PNGs**
  - Author clean geometric Prodot Studio 3D prism + amber Prodot core SVG icons, update `render_android_icons.gd` to emit `drawable-nodpi/prodot_splash.png`, and execute `Godot --headless --path studio --script res://tools/render_android_icons.gd`.
- [ ] **Step 5: Run `shell`, `smoke`, `media`, `export`, `ui_scenes` tests to verify GREEN**

---

### Task 2: Android Shared Render Output (`ProdotStorage.java`, `RenderExport`, `Editor`, `MediaExportSheet`)

**Files:**
- Create: `studio/android/app/java/studio/prodot/media/ProdotStorage.java`
- Modify: `studio/android/app/AndroidManifest.xml`
- Modify: `studio/src/core/android_video.gd`
- Modify: `studio/src/core/render_export.gd`
- Modify: `studio/src/core/prefs.gd`
- Modify: `studio/src/app/editor.gd`
- Modify: `studio/src/ui/media_export_sheet.gd`
- Modify: `studio/src/ui/settings_panel.gd`
- Test: `studio/tests/export.gd`, `studio/tests/media.gd`

**Interfaces:**
- Produces:
  - `RenderExport.default_output_root(platform: String = OS.get_name()) -> String`
  - `RenderExport.publish_file(local_path: String, kind: String = "") -> Dictionary`
  - `AndroidVideo.publish_storage(source_path: String, display_name: String, mime_type: String, kind: String) -> Dictionary`

- [ ] **Step 1: Write failing tests in `studio/tests/export.gd` and `studio/tests/media.gd`**
  - Assert `RenderExport.default_output_root("Android")` targets `.../Prodot Studio/rendered` (not `"user://renders"`), `RenderExport.default_output_root("Linux")` returns `"user://renders"`, `MediaExportSheet._default_output_path()` uses `prodot_export.*` under `RenderExport.default_output_root()`, and `RenderExport.publish_file` safely returns `{"ok": true, "path": local_path, "published": false}` when non-Android.
- [ ] **Step 2: Run `export` and `media` tests to verify RED**
- [ ] **Step 3: Implement `ProdotStorage.java`, manifest permissions, `RenderExport` helpers, and wire `Editor`/`MediaExportSheet`**
  - `ProdotStorage.publishMedia(sourcePath, subdir, mimeType, displayName)` uses `ActivityThread.currentApplication().getApplicationContext()` and `MediaStore` on API 29+ (`Pictures/Prodot Studio/rendered` for PNG/GIF, `Movies/Prodot Studio/rendered` for MP4, `Documents/Prodot Studio/rendered` via `MediaStore.Files` for ZIP/GLB/glTF/TSCN/JSON) and `Environment.getExternalStoragePublicDirectory(DIRECTORY_DOCUMENTS)/Prodot Studio/rendered` + `MediaScannerConnection` on API ≤ 28.
  - Keep `Editor._save_still_internal`, `_render_sequence`, `_export_png_sequence`, `_export_gif`, `_export_mp4`, `_export_camera`, `_default_glb_path`, `_pick_export_material` writing to `RenderExport.default_output_root()` and invoking `RenderExport.publish_file(...)`.
- [ ] **Step 4: Run `export` and `media` tests to verify GREEN**

---

### Task 3: Blender/Prisma3D 3-Tier Loop & Motion Graph Fix

**Files:**
- Modify: `studio/src/core/document.gd`
- Modify: `studio/src/core/animation_system.gd`
- Modify: `studio/src/core/clip_mixer.gd`
- Modify: `studio/src/ui/clip_sheet.gd`
- Modify: `studio/src/ui/inspector.gd`
- Test: `studio/tests/animation.gd`, `studio/tests/graph.gd`

**Interfaces:**
- Produces:
  - `Document.set_object_anim_loop(id: String, mode: String) -> void` (`"none" | "repeat" | "ping_pong"`)
  - `Document.object_anim_loop(id: String) -> String`
  - `Document.wrapped_object_time(id: String, channel: String, time: float) -> float`
  - `AnimationSystem` strip `"repeat": float` (`1.0..64.0`) in `update_strip` / `_strip_end` / `local_time` / `ClipMixer`

- [ ] **Step 1: Write failing tests in `studio/tests/animation.gd` and `studio/tests/graph.gd`**
  - Test 1 (`graph.gd`): An object with keys at `0.0s` (`x=0`) and `1.0s` (`x=10`) + a cubic ease-in curve (`0.8, 0.0, 1.0, 0.2`), `anim_loop = "repeat"`, evaluated via `doc.seek(1.5)` and `doc.play()` at `t = 1.5s` and `ClipMixer` at `t = 1.5s`, MUST return the Motion Graph curved value (~`sample_channel(id, "position", 0.5)`) rather than clamping to `10` or linear `5`!
  - Test 2 (`animation.gd`): `anim_loop = "ping_pong"` reverses smoothly between `[first_t, last_t]` with Motion Graph easing preserved.
  - Test 3 (`animation.gd`): Strip `repeat = 2.0` doubles `_strip_end` span and wraps `_local_time` across cycle 2 while evaluating Motion Graph `curve_segments`.
  - Test 4 (`animation.gd`): `ClipSheet` toggling loop on a non-active or active clip persists per-clip `loop` independently, and `Inspector` displays/updates `anim_loop`.
- [ ] **Step 2: Run `animation` and `graph` tests to verify RED**
- [ ] **Step 3: Implement 3-tier looping & unified Motion Graph time-wrapping**
  - Add `"anim_loop"` to `Document` object data (`_new_object_data`, `to_data`, `from_data`), `set_object_anim_loop`, `wrapped_object_time`.
  - Update `Document.sample_channel`, `Document._apply_curve_overrides`, and `Document.bake_curves_onto_animation` so wrapped cycle times evaluate Motion Graph `cubic`/`preset` curves and plain interpolated tracks cleanly on every cycle.
  - Update `AnimationSystem` & `ClipMixer` (`repeat` strip support + `object_loops` evaluation).
  - Add `Loop` (`Off | Repeat | Ping-Pong`) segmented control in `Inspector`.
- [ ] **Step 4: Run `animation`, `graph`, `feedback_graph`, `timeline_workspace` tests to verify GREEN**

---

### Task 4: Lightweight Viewport Preview vs. Interactive Real-Time Render

**Files:**
- Modify: `studio/src/viewport/editor_view.gd`
- Modify: `studio/src/app/editor.gd`
- Test: `studio/tests/object_visuals.gd`, `studio/tests/environment.gd`, `studio/tests/shell.gd`, `studio/tests/smoke.gd`, `studio/tests/gizmo.gd`

**Interfaces:**
- Produces:
  - `EditorView.set_render_mode(enabled: bool)` (interactive live shading toggle: `false` = lightweight Preview without scene lights/shadows/heavy effects; `true` = real-time full lighting/shadows/effects with full editing enabled)
  - `EditorView.preview_lighting_active() -> bool`

- [ ] **Step 1: Write failing tests in `studio/tests/object_visuals.gd` and `studio/tests/shell.gd`**
  - Assert that in `Preview` (`render_mode == false`): document `Light3D` nodes are hidden in the live viewport, shadows are off (`positional_shadow_atlas_size == 0`), heavy `Environment` effects (`ssao_enabled`, `ssil_enabled`, `ssr_enabled`, `sdfgi_enabled`, `glow_enabled`, `volumetric_fog_enabled`, `fog_enabled`) and `_voxel_gi`/`_reflection_probe` are off, and `_preview_headlight` is active.
  - Assert that toggling `set_render_preview(true)`: restores document `Light3D` nodes, `Gfx` shadow/environment/GI state, hides `_preview_headlight`, AND keeps `WorkspaceBar`, `ToolRail`, `ContextualStrip`, `NavGizmo`, picking, and transform gizmos enabled & interactive!
  - Assert that `capture_still()` while in `Preview` mode produces a properly lit capture and restores `Preview` mode afterward.
- [ ] **Step 2: Run `object_visuals` and `shell` tests to verify RED**
- [ ] **Step 3: Implement Preview vs Interactive Real-Time Render in `EditorView` and `Editor`**
  - Add `_preview_headlight: DirectionalLight3D` (unshadowed, attached to `_camera`, visible only when `not render_mode and not _capturing_probe`).
  - Add `_sync_viewport_shading()` in `EditorView` called on `set_render_mode`, `set_document`, `_apply_gfx`, `document.object_spawned`, and capture begin/end.
  - Remove `_set_render_chrome_hidden()` / input locks from `Editor._enter_render_mode` and `EditorView._gui_input` / `_hit_gizmo` / `_pick` / `_draw_gizmo` / `helpers_visible`.
  - Update existing `object_visuals.gd` / `smoke.gd` assertions that tested the old locked render-viewer mode.
- [ ] **Step 4: Run `object_visuals`, `environment`, `gizmo`, `shell`, `smoke` tests to verify GREEN**

---

### Task 5: Forward+ Performance Optimization & Render Optimization Options

**Files:**
- Modify: `studio/src/core/gfx.gd`
- Modify: `studio/src/core/prefs.gd`
- Modify: `studio/src/viewport/editor_view.gd`
- Modify: `studio/src/core/sequence_renderer.gd`
- Modify: `studio/src/ui/render_panel.gd`
- Modify: `studio/src/ui/settings_panel.gd`
- Test: `studio/tests/graphics.gd`, `studio/tests/export.gd`, `studio/tests/media.gd`

**Interfaces:**
- Produces:
  - `Gfx`: `gi_half_res: bool`, `ssao_half_res: bool`, `shadow_16bit: bool`, `occlusion_culling: bool`, `lod_bias: float`
  - `Prefs` / `Gfx`: `render_opt_preset` (`"fast" | "balanced" | "full"`), `render_opt_shadows: bool`, `render_opt_gi: bool`, `render_opt_scale: float`, `render_reuse_probe: bool`
  - `EditorView`: `begin_capture_probe(size: Vector2i, msaa: int, transparent_bg: bool)`, `capture_probe_frame(xform: Transform3D, fov: float) -> Image`, `end_capture_probe()`

- [ ] **Step 1: Write failing tests in `studio/tests/graphics.gd` and `studio/tests/media.gd`**
  - Assert new `Gfx` Forward+ optimization properties persist in `graphics.json`, apply to `RenderingServer`/`Viewport`, and do not break `PRESETS` contract tests.
  - Assert `RenderPanel` exposes `"Render Optimization"` controls (`render_opt_preset`, `render_opt_shadows`, `render_opt_gi`, `render_reuse_probe`) and `SequenceRenderer` reuses a single persistent `SubViewport` probe when `render_reuse_probe` is true.
- [ ] **Step 2: Run `graphics` and `media` tests to verify RED**
- [ ] **Step 3: Implement Forward+ optimizations in `Gfx` + probe reuse & render optimization in `EditorView`, `SequenceRenderer`, `RenderPanel`, `SettingsPanel`**
- [ ] **Step 4: Run `graphics`, `export`, `media`, `ui_scenes` tests to verify GREEN**

---

### Task 6: Full Regression Suite, PNG Visual Captures & Final Code Review

**Files:**
- Verify all 29 suites in `studio/tests/*.tscn`

- [ ] **Step 1: Run all 29 headless test suites (`failures=0`)**
- [ ] **Step 2: Run `./scripts/prepare-basalt.sh --check` and `git diff --check`**
- [ ] **Step 3: Capture `xvfb-run` PNG renders across `360x640`, `800x360`, `915x412`, `1280x800` (Preview + Real-Time Render) and verify geometry/pixels**
- [ ] **Step 4: Run final whole-branch code review via subagent and fix any Critical/Important findings**
