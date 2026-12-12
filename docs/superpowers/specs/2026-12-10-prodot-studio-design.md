# Prodot Studio — Loop, Preview/Render, Forward+ Optimization, Android Output & Rebrand Design

**Date:** 2026-12-10  
**Worktree:** `/root/kinema/.worktrees/kinema-feedback-integration-v2`  
**Scope:** Keep the existing viewport-first UI layout intact while delivering eight cohesive engine, rendering, animation, storage, and branding upgrades.

---

## 1. Intent & Goals

1. **Android Shared Render Output:** Export rendered images, PNG sequences, GIFs, MP4s, camera tracks, materials, and 3D exports (`GLB`/`glTF`/`TSCN`) into a user-accessible shared Android directory (`Prodot Studio/rendered` in external/shared storage + Android `MediaStore` visibility for Gallery/Files apps), falling back cleanly to `user://renders` on desktop/headless or restricted environments.
2. **Menu Icon De-duplication:** Fix the duplicate `"gauge"` icon shared by *Physics simulation* and *Graphics and performance* in `ProjectMenu`.
3. **Blender / Prisma3D 3-Tier Loop & Motion Graph Fix:** Replace the single global `doc.loop` override with independent **Transport**, **Clip/Strip**, and **Object Cycle** looping, and fix Motion Graph (`cubic` and `preset` `curve_segments`) evaluation so looped animations execute Motion Graph easing accurately on every cycle across live playback, scrubbing, `ClipMixer`, sequence capture, and 3D export.
4. **Lightweight Viewport Preview vs. Interactive Real-Time Render:**
   - **Preview mode (default working state):** Runs clean, responsive workbench/clay-style editing with **no scene shadows, no scene `Light3D` passes, and no heavy post-processing/GI effects** (`SSAO`, `SSIL`, `SSR`, `SDFGI`, `VoxelGI`, `Volumetric Fog`, `Glow`, `Depth Fog`).
   - **Real-Time Render mode:** Acts as an **interactive viewport shading toggle** (like Blender's *Rendered* viewport) — turns on full scene lights, shadows, GI, and post-processing in real time **without hiding UI chrome or locking camera orbit, selection, gizmos, or timeline editing**.
5. **Forward+ Performance Optimization & Render Optimization Options:** Optimize Forward+ defaults and runtime GPU cost (half-res GI/SSAO, 16-bit shadow atlas option, occlusion culling, LOD threshold, persistent capture `SubViewport` reuse) and add explicit **Render Optimization** controls for captures/exports (`Fast` / `Balanced` / `Full`, render scale, GI/shadow/effects toggles).
6. **Rebrand to Prodot Studio:** Rename app identity, user directory, Android manifest/strings/package (`studio.prodot.app`), Java media/storage classes, export prefixes, About dialog, and build/workflow references to **Prodot Studio** (preserving legacy project compatibility).
7. **New Prodot Studio SVG App Icon & Splash:** Author a bespoke geometric SVG icon set (`icon.svg`, `foreground.svg`, `monochrome.svg`, `splash.svg`) and regenerate all Android `mipmap-*` and splash PNG assets via `render_android_icons.gd`.

### Non-Goals
- Do not redesign or rearrange the current viewport-first UI layout (`WorkspaceBar`, `ToolRail`, `ContextualStrip`, `WorkspacePanel`, `TransportBar`, `NavGizmo`).
- Do not modify Empty Transform Node behavior (explicitly cancelled by the user).
- Do not break loading existing project format v1–v5 files.

---

## 2. Approaches Considered

### Approach A — Blender/Prisma3D Hybrid (Selected)
- **Looping:** 3 independent tiers (`doc.loop` transport repeat, NLA strip `repeat`/clip loop, per-object `anim_loop` `"none" | "repeat" | "ping_pong"`) sharing a single wrapped-time Motion Graph evaluator.
- **Viewport Shading:** Interactive `Preview` (unshadowed neutral studio fill, zero scene lights/shadows/heavy effects) vs interactive `Real-Time Render` (full `Gfx` + scene lights/shadows while all editing tools remain usable); still/sequence captures force full/optimized render state for the capture probe.
- **Android Output:** Android Java `MediaStore` + shared `Documents/Prodot Studio/rendered` resolver in `RenderExport` / `ProdotStorage.java` so renders appear immediately in Android Gallery and Files.
- **Why chosen:** Matches Blender/Prisma3D mental models, eliminates the hidden Motion Graph loop bug at its root, makes Android editing smooth on mid-range Vulkan GPUs, and makes rendered files genuinely accessible on Android 10–15.

### Approach B — Minimal Clip-Only Loop & Direct `DirAccess` Only (Rejected)
- Skip per-object cycling, skip Java `MediaStore` integration, and leave `Gfx` without render-time optimization overrides.
- *Rejected because:* Users cannot loop individual objects (e.g. a rotating wheel in a longer scene), Android 11+ scoped storage hides raw files from Gallery without `MediaStore`, and mobile sequences remain slow without render optimization presets.

---

## 3. Architecture & Module Design

### 3.1 Android Shared Render Output (`RenderExport`, `ProdotStorage.java`, `Editor`, `MediaExportSheet`)
- **Path Resolution (`studio/src/core/render_export.gd`):**
  - Add `RenderExport.default_output_root() -> String`:
    - On `OS.get_name() == "Android"`: resolve `OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join("Prodot Studio/rendered")` if writable (creating the directory if missing), otherwise fall back to `OS.get_user_data_dir().path_join("rendered")` (`user://rendered`).
    - On desktop / headless: keep `"user://renders"` (or `Prefs.get_value("render.output_dir", ...)` when customized) unless a native save dialog chooses an explicit destination.
  - Add `RenderExport.default_export_root() -> String` returning `default_output_root()` so stills, PNG sequence ZIPs, GIFs, MP4s, camera JSONs, materials, and GLB/glTF/TSCN exports land in one predictable `Prodot Studio/rendered` directory when no explicit dialog path is chosen.
- **Android Java MediaStore & Storage Helper (`studio/android/app/java/studio/prodot/media/ProdotStorage.java`):**
  - Add a lightweight static Java bridge (wrapped via `JavaClassWrapper` on Android APK builds, gated identically to `AndroidVideo` so desktop/headless never touches `JavaClassWrapper`):
    - `publishMedia(String sourcePath, String relativeSubdir, String mimeType, String displayName)`:
      - On Android 10+ (API 29+), inserts an entry into `MediaStore.Images.Media` (`Pictures/Prodot Studio/rendered`), `MediaStore.Video.Media` (`Movies/Prodot Studio/rendered`), or `MediaStore.Downloads` / `MediaStore.Files` (`Documents/Prodot Studio/rendered`) and copies bytes via `ContentResolver.openOutputStream`, returning the public URI/path.
      - On Android ≤ 9 (API ≤ 28), writes to `Environment.getExternalStoragePublicDirectory(DIRECTORY_DOCUMENTS)/Prodot Studio/rendered` and triggers `MediaScannerConnection.scanFile`.
  - Update `studio/android/app/AndroidManifest.xml` to include:
    - `<uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="28" />`
    - `<uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32" />`
  - Update `Editor` (`_save_still_internal`, `_render_sequence`, `_export_png_sequence`, `_export_gif`, `_export_mp4`, `_export_camera`, `_default_glb_path`, `_pick_export_material`) and `MediaExportSheet._default_output_path()` to write through `RenderExport.default_output_root()` and publish via `ProdotStorage` on Android, surfacing the real saved path/location in status text and toasts.
  - Note: Temporary intermediate sequence PNG frames (`SequenceRenderer` `tmp_*`) continue using `user://renders/tmp_*` and are cleaned immediately after packaging ZIP/GIF/MP4 so incomplete frames never clutter shared storage.

### 3.2 Hamburger Menu Icon Fix (`studio/src/app/editor.gd`)
- In `_open_project_menu()`:
  - `"physics"` (*Physics simulation*) uses `"orbit"` (`studio/assets/icons/orbit.svg`).
  - `"graphics"` (*Graphics and performance*) keeps `"gauge"`.
  - Verify no two sibling items in `ProjectMenu` share the same icon unless semantically identical.

### 3.3 Blender / Prisma3D 3-Tier Loop & Motion Graph Fix (`Document`, `AnimationSystem`, `ClipMixer`, `ClipSheet`, `Inspector`, `Timeline`)
- **Tier 1 — Transport Loop (`doc.loop`):**
  - `doc.loop` controls playback transport wrapping at the end of the active clip (`Document._on_animation_finished`) or sequence (`AnimationSystem.advance`).
  - `Timeline.toggle_loop()` toggles `doc.set_loop(not doc.loop)` without mutating unrelated clips or per-object cycles.
- **Tier 2 — Per-Clip & Per-Strip Repeat (`AnimationSystem`, `ClipMixer`, `ClipSheet`):**
  - `AnimationSystem.set_clip_loop(clip_id, enabled)` sets `anim.loop_mode` exclusively for that clip (`ClipSheet._on_loop_toggled` stops clobbering `doc.loop` across other clips, syncing `doc.loop` only if desired for active clip transport).
  - NLA strips support optional `"repeat": float` (default `1.0`, clamped `>= 1.0`, or `<= 64.0`) and `"loop_fill": bool` (optional):
    - `_strip_end(strip)` becomes `start + ((trim_end - trim_start) * repeat) / speed`.
    - `_local_time()` computes `local = trim_start + fposmod(u * (trim_end - trim_start) * repeat, trim_end - trim_start)` when `repeat > 1.0` or `clip.loop_mode != LOOP_NONE` (clamped at `trim_end` when `repeat == 1.0` and non-looping).
- **Tier 3 — Per-Object Cycle Loop (`Document`, `Inspector`, `ClipMixer`):**
  - Each object dictionary supports `"anim_loop": "none" | "repeat" | "ping_pong"` (default `"none"`).
  - `Document.set_object_anim_loop(id: String, mode: String)` is undoable (`begin_edit`/`end_edit`), saved/loaded cleanly in `project.json` v5 without breaking older files, and reflected in `Inspector` via a compact `Loop` segmented selector (`Off | Repeat | Ping-Pong`) inside the Transform section.
  - **Cycle Time Mapping (`Document.wrapped_object_time(id, channel, time)` / `ClipMixer` equivalent):**
    - Given the keys of `(id, channel)` in the active animation/clip: if there are at least 2 keys spanning `[first_t, last_t]` (`span = last_t - first_t > 0.0001`) and `anim_loop != "none"`:
      - If `time > last_t`:
        - `"repeat"`: `min_t + fposmod(time - min_t, span)`
        - `"ping_pong"`: `c = fposmod(time - min_t, span * 2.0)`; `min_t + (c if c <= span else span * 2.0 - c)`
      - Note: keys before `first_t` stay held at `first_t` (standard Blender Cycles `after` / forward cycle behavior), and `sample_channel(id, channel, time)` uses this wrapped time!
- **Motion Graph Fix Across Loops (`Document`, `ClipMixer`, `GlbExport`):**
  - Root cause today:
    1. `Document._apply_curve_overrides(time)` evaluates `curve_segments` ONLY when `time` literally falls inside `[record.start, record.end]`, and `Document` does not wrap per-object/clip cycle time before evaluating tracks or curves.
    2. `AnimationPlayer` plays native Godot `Animation` tracks using linear/cubic `track_interpolate`, which ignores `curve_segments` (`cubic` Bezier handles and `preset` spring/bounce/ease curves) whenever `time` wraps or exits `[start, end]`, or during `seek()`/`_process()` ordering edge cases.
    3. `ClipMixer._collect_layer()` looks up `node_to_id` and samples `_sample_curved_track` using raw `local` without wrapping per-object `anim_loop` or supporting repeated NLA strip spans (`trim_end` was clamped to `clip.length`).
  - **Unified Fix:**
    1. In `Document._apply_curve_overrides(time)`:
       - For every animated object in the active clip, compute the object/channel effective time (wrapping by `anim_loop` over `[first_key_t, last_key_t]` when `anim_loop != "none"`, and clamping `fposmod(time, duration)` when `loop` is active at `duration`).
       - If the effective time falls inside a `cubic` or `preset` `curve_segment`, evaluate `_evaluate_curve_record(...)` and write `node.position` / `node.quaternion` / `node.scale`.
       - If `anim_loop != "none"` and `time > last_key_t`, even when the wrapped time falls on a plain segment (no `curve_segment`), evaluate `sample_channel(obj_id, channel, wrapped_t)` and apply it to `node` so the looped object does not freeze at `last_key_t`!
    2. In `Document.sample_channel(id, channel, time)`: wrap `time` via `_wrapped_object_time(id, channel, time)` *before* checking `curve_segment_at(...)` and *before* falling back to `animation.*_track_interpolate`, ensuring scrubbing, keying probes, and curve previews match live playback 100%.
    3. In `ClipMixer._collect_layer()` (`clip_mixer.gd`): pass `object_loops: Dictionary` (`id -> anim_loop`) into `ClipMixer.evaluate()`, wrap `local` per `(obj_id, ch)` against the track's `[first_key_t, last_key_t]` before calling `_sample_curved_track(...)` and `_sample(...)`, and remove the 1-cycle restriction in `_local_time()` when `strip.repeat > 1.0`.
    4. In `Document.bake_curves_onto_animation()`: when baking for GLB/GLTF export, sample using `sample_channel` so baked export tracks match Motion Graph easing cleanly.

### 3.4 Lightweight Viewport Preview vs. Interactive Real-Time Render (`EditorView`, `Editor`)
- **Viewport Preview Mode (`render_mode == false`):**
  - Designed strictly for fast, distraction-free 3D modeling, rigging, and animation on mobile and desktop:
    - **No scene lights:** All document `Light3D` nodes (`kind == "light"`) are hidden in the live preview pass (`_sync_preview_lighting()`), avoiding clustered light shaders and per-pixel shadow passes.
    - **No shadows:** Viewport `positional_shadow_atlas_size = 0`, directional shadow atlas kept minimal (`256`), and runtime mesh/preview fill light casts no shadows (`shadow_enabled = false`).
    - **No heavy effects:** `ssao_enabled = false`, `ssil_enabled = false`, `ssr_enabled = false`, `sdfgi_enabled = false`, `glow_enabled = false`, `volumetric_fog_enabled = false`, `fog_enabled = false`; `_voxel_gi.visible = false`; `_reflection_probe.visible = false`; MSAA capped/disabled (`MSAA_DISABLED` or `FXAA` off in preview, keeping viewport snappy).
    - **Legible Workbench Fill:** Provide a lightweight, unshadowed preview environment (`AMBIENT_SOURCE_COLOR` / `AMBIENT_SOURCE_BG` or soft studio hemisphere + single unshadowed editor headlight `DirectionalLight3D` attached to `_camera` with `shadow_enabled = false` and moderate intensity ~0.85, visible ONLY when `not render_mode and not _capturing`), so 3D geometry shading and silhouettes read crisply with zero heavy lighting cost.
- **Interactive Real-Time Render Mode (`render_mode == true`):**
  - **Fully Interactive Editing:** Remove `_set_render_chrome_hidden()` and remove the input lock (`if render_mode: return` in `EditorView._gui_input`, `_pick`, `_hit_gizmo`, `_draw_gizmo`). Remove the forced `doc.seek(0); doc.play()` hijack on toggle — entering Real-Time Render preserves the user's current playhead, tool, selection, and open panels!
  - **Full Live Rendering:** Enables all document `Light3D` nodes, restores `Gfx.apply_globals()`, `Gfx.apply_viewport(_viewport)`, `Gfx.apply_environment(_env_node.environment)`, `_reflection_probe`, and `_voxel_gi`, turns off the preview headlight, and keeps `SubViewport` updating on edits/gestures/playback (`UPDATE_ALWAYS` while playing or interacting, `UPDATE_ONCE` when idle).
  - Note on existing `_render_hud` / `render_preview` controls: Keep `RenderFloat` header toggle, `ProjectMenu` `"Live render preview"` / `"Exit live preview"`, and optional `ContextualStrip`/shortcut access cleanly wired to `set_render_preview(not _render_mode)`, while editing chrome (`WorkspaceBar`, `ToolRail`, `ContextualStrip`, `WorkspacePanel`, `TransportBar`, `NavGizmo`) remains live and usable! (Update any `shell`/`smoke`/`object_visuals` tests that previously asserted `render_mode` hides HUD to match the new interactive contract!)
- **Still & Sequence Capture (`capture_still`, `capture_with_camera`):**
  - Always runs with full scene lights, shadows, and configured `Render Optimization` settings (even when invoked while the editor is in lightweight `Preview` mode), then restores `Preview` mode cleanly after capture finishes.

### 3.5 Forward+ Performance Optimization & Render Optimization Options (`Gfx`, `SettingsPanel`, `RenderPanel`, `SequenceRenderer`)
- **Forward+ Optimization Options in `Gfx` (`studio/src/core/gfx.gd`):**
  - Add persisted options in `user://graphics.json`:
    - `gi_half_res: bool = true` -> calls `RenderingServer.gi_set_use_half_resolution(gi_half_res)` in `apply_globals()`.
    - `ssao_half_res: bool = true` -> passes `ssao_half_res` to `RenderingServer.environment_set_ssao_quality(..., ssao_half_res, ...)`.
    - `shadow_16bit: bool = true` -> passes `not shadow_16bit` (`is_16bits = true`? Note Godot signature: `directional_shadow_atlas_set_size(size: int, is_16bits: bool)` — pass `shadow_16bit` directly so 16-bit uses half the shadow atlas VRAM/bandwidth!).
    - `occlusion_culling: bool = true` -> `viewport.use_occlusion_culling = occlusion_culling`.
    - `lod_bias: float = 1.2` -> `viewport.mesh_lod_threshold` scaled by `lod_bias` so distant meshes drop triangles aggressively on mobile.
  - Tighten `performance` and mobile-safe Forward+ defaults: enable `gi_half_res = true`, `ssao_half_res = true`, `shadow_16bit = true`, `occlusion_culling = true`, clamp `sdfgi_cascades <= 2` and `min_cell_size = 0.35` on Android Forward+ (when `risk_enabled == false`).
- **Render Optimization Options (`Gfx` / `RenderPanel` / `SequenceRenderer` / `EditorView`):**
  - Add persisted render optimization preferences (`render.opt_preset`: `"fast" | "balanced" | "full"`, `render.opt_gi`: `bool`, `render.opt_shadows`: `bool`, `render.opt_scale`: `float` `0.5..1.0`, `render.reuse_viewport`: `bool` default `true`):
    - Expose these cleanly inside `RenderPanel` (collapsible/compact **"Render Optimization"** block on the Render tab) and in `SettingsPanel` (`Graphics and performance`).
    - When `SequenceRenderer.render()` or `EditorView.capture_still()` / `capture_with_camera()` runs:
      - Respect `render.opt_preset` / overrides (`opt_shadows`, `opt_gi`, `opt_scale`, `opt_msaa`) during probe rendering.
      - When `render.reuse_viewport` is true, `SequenceRenderer` acquires and reuses a single persistent `SubViewport` + `Camera3D` across all frames via `EditorView.begin_capture_probe` / `capture_probe_frame` / `end_capture_probe`, eliminating per-frame Vulkan framebuffer allocation/teardown overhead!

### 3.6 Rebrand to Prodot Studio
- Update all user-facing branding, config, and packaging identifiers:
  - `studio/project.godot`: `config/name="Prodot Studio"`, `config/custom_user_dir_name="ProdotStudio"`.
  - `studio/android/app/res/values/strings.xml`: `<string name="app_name">Prodot Studio</string>`.
  - `studio/android/app/java/studio/prodot/media/`: rename/package `ProdotVideoEncoder.java`, `ProdotVideoFrames.java`, and add `ProdotStorage.java` (update `studio/src/core/android_video.gd` class constants to `studio.prodot.media.*`; remove old `studio/android/app/java/studio/kinema` directory cleanly).
  - `studio/src/core/project_store.gd`: migrate/copy or read legacy `KinemaStudio/projects` cleanly if `ProdotStudio/projects` is empty on startup (safe one-time non-destructive fallback), update error strings to `"Prodot Studio"`.
  - `studio/src/app/home.gd` & `studio/src/app/editor.gd`: window/title labels, `"About Prodot Studio"`, export prefixes (`Prodot_%s_%s.%s`, `prodot_export.*`), toast/dialog strings.
  - `scripts/stage-android.sh`, `BUILD.md`, `README.md`, `LICENSE`, `.github/workflows/build.yml`: update package ID to `studio.prodot.app`, splash PNG name `prodot_splash.png`, artifact `Prodot-Studio-0.2.0-arm64-debug`, keystore alias/dname references.
  - Update any existing tests that assert exact strings like `"Kinema"` in About/title/export prefix (`smoke.gd`, `shell.gd`, `media.gd`, `export.gd`, `ui_scenes.gd`) only where user-facing text changed.

### 3.7 New Prodot Studio SVG Icon & Splash (`studio/android/icon/*.svg` + `render_android_icons.gd`)
- Craft a crisp, layered geometric SVG emblem representing **Prodot Studio** (3D viewport + Prodot keyframe dot):
  - `icon.svg` (108×108 full launcher icon): dark obsidian-slate canvas (`#0B0F14` with subtle radial vignette `#131A24`), a precision geometric isometric hexagonal/cube wireframe prism in crisp ice-white/silver (`#E8ECF2` & `#9AA8BA`) enclosing a glowing warm amber-gold (`#D9A565` -> `#F2C58A`) central **"dot"** keyframe diamond/orb with clean orbital arc accent.
  - `foreground.svg` (108×108 adaptive foreground, centered inside the Android 66% safe zone `[18..90]`): same isometric prism + Prodot core emblem on transparent background.
  - `monochrome.svg` (108×108 Android 13+ themed icon): pure `#FFFFFF` single-weight silhouette of the prism + central Prodot dot.
  - `splash.svg` (108×108 splash artwork): transparent background with the Prodot emblem and sleek amber progress bar accent below.
- Update `studio/tools/render_android_icons.gd` to output `prodot_splash.png` (keeping `drawable-nodpi/prodot_splash.png` and updating `studio/android/app/res/values/themes.xml` / `scripts/stage-android.sh` to reference `@drawable/prodot_splash`), and run `render_android_icons.gd` via Godot headless to regenerate all `mipmap-*/icon*.png` and `drawable-nodpi/prodot_splash.png`.

---

## 4. Resolved Builder Calls & Edge-Case Rulings

1. **Android Shared Output (`ProdotStorage.java` + `RenderExport`):**
   - `RenderExport.default_output_root()` resolves `OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS).path_join("Prodot Studio/rendered")` on Android when writable, falling back to `user://renders` on desktop/headless or restricted sandboxes.
   - `studio.prodot.media.ProdotStorage` (static Java methods using `ActivityThread.currentApplication().getApplicationContext()`) publishes finished exports via `MediaStore` on API 29+ (`Pictures/Prodot Studio/rendered` for PNG/GIF, `Movies/Prodot Studio/rendered` for MP4, `Documents/Prodot Studio/rendered` via `MediaStore.Files`/`Downloads` for ZIP/GLB/glTF/TSCN/JSON) and `Environment.getExternalStoragePublicDirectory(DIRECTORY_DOCUMENTS)/Prodot Studio/rendered` + `MediaScannerConnection` on API ≤ 28.
   - Callers passing explicit `"user://..."` paths (including headless tests) continue writing directly to those paths without breaking test isolation.

2. **Preview Mode vs. Interactive Real-Time Render (`EditorView` + `Editor`):**
   - `Preview` (`render_mode == false`): Pure viewport-level override (never mutates `Gfx` prefs or `obj["visible"]`). Hides runtime `Light3D` nodes inside document objects, sets `positional_shadow_atlas_size = 0` & minimal directional shadow atlas `256`, disables `ssao`, `ssil`, `ssr`, `sdfgi`, `voxel_gi`, `reflection_probe`, `glow`, `volumetric_fog`, `fog`, and uses `AMBIENT_SOURCE_COLOR` / studio sky background + a lightweight unshadowed camera headlight (`DirectionalLight3D`, `shadow_enabled = false`) visible only in `Preview`.
   - `Real-Time Render` (`render_mode == true`): Interactive viewport shading mode. Enables document `Light3D` nodes, restores `Gfx.apply_globals()`, `Gfx.apply_viewport()`, `Gfx.apply_environment()`, `ReflectionProbe`, and `VoxelGI`, disables the preview headlight, and **keeps all UI chrome, orbit, gizmo, selection, picking, and timeline editing active** (no `_set_render_chrome_hidden()`, no forced `seek(0); play()`). `capture_still` / `capture_with_camera` temporarily forces full/optimized render lighting and suppresses gizmos/markers/grid for clean probe captures.

3. **3-Tier Loop & Motion Graph Consistency:**
   - `doc.loop` continues syncing with the active clip's `loop_mode` (`animation.gd` contract), while `ClipSheet` updates per-clip `loop_mode` (updating `doc.loop` only when editing the active clip), NLA strips support `repeat: float` (`1.0..64.0`) in `AnimationSystem`/`ClipMixer`, and objects support `"anim_loop": "none" | "repeat" | "ping_pong"` (`doc.set_object_anim_loop`).
   - `Document._apply_curve_overrides`, `Document.sample_channel`, `ClipMixer._collect_layer`, and `Document.bake_curves_onto_animation` all wrap time through the object/clip cycle span `[first_key_t, last_key_t]` *before* evaluating Motion Graph `curve_segments` (`cubic` / `preset`) or track interpolation.

4. **Rebrand Scope (`Prodot Studio`):**
   - Rename user-facing strings, `project.godot` (`Prodot Studio`, `ProdotStudio`), `strings.xml`, `AndroidManifest.xml`, Java package `studio.prodot.media.*` (`ProdotVideoEncoder`, `ProdotVideoFrames`, `ProdotStorage`), `stage-android.sh`, `BUILD.md`, `README.md`, `LICENSE`, `.github/workflows/build.yml` (`studio.prodot.app`), export filename prefixes (`Prodot_*`, `prodot_export.*`, `prodot_splash.png`), and add non-destructive legacy `KinemaStudio/projects` migration in `Store`.
   - Keep internal resource/plumbing identifiers (`basalt_kinema.tres`, `.kmat`, `kinema_*` internal group/meta keys) unchanged.

5. **Forward+ & Render Optimization Placement:**
   - `gi_half_res`, `ssao_half_res`, `shadow_16bit`, `occlusion_culling`, and `lod_bias` live on `Gfx` (defaulting to mobile-friendly values, independent of `PRESETS` equality checks) and apply in `Gfx.apply_globals()` / `Gfx.apply_viewport()` / `Gfx.apply_environment()`.
   - Render-time optimization (`render_opt_preset`: `"fast" | "balanced" | "full"`, `render_opt_shadows`, `render_opt_gi`, `render_opt_scale`, `render_reuse_probe`) applies exclusively inside `EditorView` probe captures (`capture_still`, `capture_with_camera`, `begin_capture_probe`/`capture_probe_frame`/`end_capture_probe`) and `SequenceRenderer`, with controls in `RenderPanel` and `SettingsPanel`.

---

## 5. What Is Left to the Builder
- Task breakdown, TDD test additions/updates, headless test verification across all 29 suites, and SVG -> PNG mipmap generation.

