# Prodot Studio

**Prodot Studio** (launcher display name: **`ProdotST`**) is a touch-first 3D creation, animation, simulation, and rendering workspace for Android, built on **Godot Engine 4.7.2-stable**.

The 3D viewport stays front and center while workspaces, tools, and drawers adapt across phone, tablet, and desktop layouts (`compact`, `studio`, `desktop`). All projects stay local on-device, and exports publish directly into shared Android storage (`Prodot Studio/rendered`) via `MediaStore`.

> **Status: 0.4.2** (`studio.prodot.app`, `arm64-v8a` debug APK built via GitHub Actions).
> See **[CHANGELOG.md](CHANGELOG.md)** for the Forward+ work on Mali (0.1.6–0.2.0): Godot 4.7.2 engine patches applied in CI (VoxelGI sampler, SSAO storage format, bounds-checked buffer access on Android, Forward+ GPU breadcrumbs, no single-frame ubershader renders), a leaner Android Forward+ profile, a guard that turns high-end effects off after a render that crashed, and imports that recognise files by content (Android picker addresses carry no extension).

---

## Features

- **Project browser** — create a blank stage or a primitive study, reopen recent projects, rename or delete them, with non-destructive migration from legacy `KinemaStudio` local projects if present.
- **Scene authoring & modeling** — primitives (cube, sphere, cylinder, cone, torus, plane), empty nodes, cameras, directional/omni lights, and editable polygon mesh modeling (`editable_mesh.gd`).
- **Import** — glTF / GLB (`GLTFDocument`), Wavefront OBJ (`obj_importer.gd`), FBX (`ufbx` where supported by the runtime), Godot scenes (`.tscn`/`.scn`), textures, sky HDRIs, and materials (`.glb`, `.gltf`, `.mtlx`, `.kmat`, `.gdshader`, `.glsl`, `.blend`).
- **Animation, NLA & Motion Graph** — keyframe dope sheet, multi-clip NLA strips (`animation_system.gd`, `clip_mixer.gd`), cubic/preset Motion Graph easing (`speed_curve.gd`), and 3-tier looping:
  - Transport loop (`doc.loop`)
  - Per-clip loop & NLA strip repeat
  - Per-object cycle (`Off`, `Repeat`, `Ping-Pong`) evaluated consistently through Motion Graph curves.
- **Skeletal rigging** — skeleton creation, skinning, two-bone IK, and pose library (`rig_system.gd`, `skinning.gd`, `ik_solver.gd`, `pose_library.gd`). Rig *building* is locked in 0.4.2 (`src/core/features.gd`); skeletons from imported models can still be posed and keyed.
- **Physics, particles & cloth** — 3D physics (`physics_system.gd`), deterministic particles (`particle_system.gd`), and Verlet cloth simulation (`cloth_system.gd`).
- **Material editor & compositor** — PBR / procedural node-graph & shader materials (`material_system.gd`, `material_exchange.gd`) and multi-layer compositing (`video_compositor.gd`).
- **Motion tracking (beta)** — Blender-style camera tracking from a video reference or image sequence: markers, detection, six motion models, validated tracking, camera solve with lens refinement, tripod mode, orientation and a tracked-camera scene (`src/core/tracking/`, `src/ui/tracking/`). Turn it on in **Settings → Beta features**.
- **Audio & video reference** — WAV/OGG/MP3 audio tracks with fade/trim/mute (`audio_library.gd`, `media_system.gd`) and video reference frame proxies (`video_reference.gd`, `ProdotVideoFrames.java`).
- **Preview vs. interactive Real-Time Render** — lightweight viewport **Preview** mode for responsive editing without heavy lights/shadows/GI, plus an interactive **Real-Time Render** toggle (`RENDER` HUD badge, full scene lights, shadows, GI, live `ReflectionProbe`, and post-processing while keeping gizmos, selection, and timeline editing live).
- **Rendering & export** — PNG stills, PNG frame sequence ZIPs (`zip_directory_ex`), GIFs (`gif_encoder.gd`), Camera track JSON (`camera_export.gd`), 3D export (`GLB`, `glTF`, `TSCN` via `glb_export.gd` with `ProdotScene` root), and **Android H.264 + AAC MP4** (`ProdotVideoEncoder.java` with `SemiPlanar`/`Planar`/`YUV420Flexible` codec support and multi-stage fallback) with multi-track audio decoding/mixing (`WAV`/`MP3`/`OGG`) and render optimization presets (`Fast`, `Balanced`, `Full`, persistent `SubViewport` probe reuse). MP4 frames stream to the encoder as raw RGBA while rendering; cameras carry thin-lens depth of field (`camera_dof.gd`).

---

### Diagnostics

- Every launch records a crash-safe session in `user://diagnostics/sessions/`:
  - `app.log` holds every print, warning and error from any thread, flushed
    line by line;
  - `state.json` is a heartbeat with the context, frame and memory data and
    the recent events;
  - `exit.json` marks a clean exit.
- A watchdog thread logs a `STALL` when the main loop stops for 4 s, which
  is what a GPU hang does on Android.
- On the next launch, a session that did not exit cleanly is classified as
  crash, hang, startup or background. On Android its post-mortem is
  attached from `ProdotDiagnostics.java`: the system exit reason, the decoded
  tombstone or ANR traces, and the app's logcat.
- **Settings → Diagnostics** shows the history and a live log, and exports
  a report ZIP to `Documents/Prodot Studio/diagnostics`. A notice offers the
  export after a crash.

### Motion tracking (beta)

Settings → **Beta features** → Motion tracking, then Project menu →
**Motion tracking (beta)**. The workspace follows Blender's Movie Clip
Editor:

1. **Clip** — choose a video reference or import an image sequence.
2. **Markers** — tap with **Add** on, or **Detect**. Drag a marker to move
   and key it. **Multi** makes taps add to the selection.
3. **Track** — the four buttons track backward to the start, one frame
   back, one frame forward and forward to the end (desktop: Ctrl+T,
   Shift+Ctrl+T, Alt+Left/Right).
4. **Solve** — set the focal length (35 mm equivalent with a 36 mm sensor
   on phones), then Solve camera motion. Under 0.3 px is excellent, under
   1 px usable. Clean up the worst tracks and solve again.
5. **Scene** — set the floor, origin, axis and scale from solved tracks,
   then **Set up tracking scene**.

Tips: spread 8 or more tracks over the frame and over depth; Affine or
Perspective for surfaces seen at an angle or under zoom; keep **Validate**
on.

## Interface & Controls

### Workspaces
- **Scene** — viewport stage, transform tool rail, contextual strip, outliner, inspector, and docked/expandable timeline.
- **Graph** — Motion Graph curve editor and saved curve graph library.
- **Mat** — material browser, PBR/shader node graph, and live material preview.
- **Rig** & **Render** — floating/expandable panels for rigging/poses and media/3D/compositor export.

### Touch & mouse gestures (Viewport)

| Gesture | Action |
| --- | --- |
| One-finger drag | Orbit |
| Two-finger drag | Pan |
| Pinch | Zoom |
| One-finger tap | Select object |
| Drag an axis handle | Move, rotate, or scale on that axis |
| Mouse wheel | Zoom |
| Right/middle mouse drag | Pan |
| Left stick (joystick on) | Walk the view; in the camera view, fly the camera |
| Right stick (joystick on) | Turn the view in place |
| ▲ / ▼ (joystick on) | Rise / sink |
| One-finger drag in the camera view (joystick on) | Look around: turns the document camera |

### Scene tree (outliner)

| Gesture | Action |
| --- | --- |
| Tap a row | Select |
| Long-press a row, then drag onto another row | Make it that object's child |
| Long-press a row, then drop on **Drop here: top level** (or below the last row) | Clear its parent |
| Mouse: drag a row | Same as long-press + drag |

Parenting keeps the object where it is in the world and is one undo step. An
object cannot be dropped onto itself or onto one of its own children.

The navigation joystick is off by default. Turn it on from the project menu
(**Show joystick**), from **Settings → Editor → Navigation joystick**, or with
the **Joystick** button next to **Exit camera** in the camera view. Flying a
document camera is one undo step per gesture.

### Keyboard shortcuts (optional)

| Shortcut | Action |
| --- | --- |
| `1` / `2` / `3` / `4` | Select / move / rotate / scale |
| `Space` | Play or pause |
| `F` | Frame selection |
| `Delete` | Delete selected object |
| `Ctrl+Z`, `Ctrl+Shift+Z` | Undo, redo (`Ctrl+Y` also redoes) |
| `Ctrl+S` | Save |
| `Esc` | Close the active drawer or modal |

---

## Storage & Export Output

- **Project storage (`user://`)**: Stored in app-private storage under custom user dir `ProdotStudio` (`user://projects/<id>/project.json`, `models/`, `audio/`, etc.).
- **Shared storage paths on Android**: Typed paths such as `/sdcard/DCIM/Camera` or `/storage/emulated/0/Movies/clip.mp4` work once **All files access** is allowed (the app asks when needed; also **Settings → Import → File access**). A folder path opens a built-in file browser; the folder button opens the system picker, which needs no permission. Exports to a typed `/sdcard/...` path are written there directly and media-scanned.
- **Shared render output on Android**: Exported stills, GIFs, MP4s, PNG sequence ZIPs, camera JSONs, and 3D exports publish via `ProdotStorage.java` (`MediaStore` on Android 10+ / public `Documents` + media scan on older versions) into `Prodot Studio/rendered` (`Pictures/`, `Movies/`, or `Documents/` by MIME type), falling back cleanly to `user://renders` on desktop/headless environments.

---

## Building & Testing

See **[BUILD.md](BUILD.md)** for full Android APK build instructions (GitHub Actions workflow [`.github/workflows/build.yml`](.github/workflows/build.yml) and local Linux staging).

Quick reference:
- **Launcher label:** `ProdotST`
- **Package:** `studio.prodot.app`
- **Version:** `0.4.2` (versionCode `21`)
- **ABI:** `arm64-v8a`
- **Android SDK:** min `24` / target & compile `36`
- **Renderer:** Forward+ / Vulkan (Mobile renderer default on Android, OpenGL 3 fallback)
- **Check Basalt class cache:**
  ```bash
  bash scripts/prepare-basalt.sh --check
  ```
- **Regenerate Android icons & splash from `studio/android/icon/*.svg`:**
  ```bash
  godot --headless --path studio --script res://tools/render_android_icons.gd
  ```
- **Run headless tests:**
  ```bash
  godot --headless --path studio res://tests/smoke.tscn
  ```

---

## Source Layout

```text
studio/
├── project.godot              app configuration and autoloads
├── assets/fonts/              IBM Plex Sans & IBM Plex Mono (SIL OFL 1.1)
├── assets/icons/              Lucide SVGs (ISC)
├── assets/licenses/           engine, font, and icon notices
├── basalt_ui/                 vendored Basalt UI controls & theme applier
├── src/app/                   shell, home browser, editor
├── src/core/                  document, animation, rigging, physics, materials, media & export
├── src/core/tracking/         motion tracking (beta): tracker, detector, camera solver, tracking data
├── src/ui/                    panels, sheets, timeline, graph editor, overlays
├── src/ui/tracking/           motion tracking workspace and clip view
├── src/viewport/              3D viewport, camera, gizmos, gestures, capture, sky
├── android/icon/              source SVGs (icon, foreground, monochrome, splash)
├── android/app/               AndroidManifest, resources overlay, Java media/storage bridge
├── tests/                     34 headless test suites
└── tools/                     fontdata & Android icon rasterizer scripts
scripts/
├── prepare-basalt.sh          generate/verify Basalt global script class cache
└── stage-android.sh           stage project, Java sources, and Android overlay into Godot source
.github/workflows/build.yml    pinned Android arm64 debug APK workflow
```

---

## Credits

- **Author / Maintainer:** `dangvietanh0`
- **GitHub:** https://github.com/dangvietanh0/

## License

Prodot Studio's original source code and assets are **temporarily closed-source / proprietary** (All Rights Reserved; see [LICENSE](LICENSE)). Godot Engine (MIT) and bundled fonts/icons (SIL OFL 1.1 / ISC) keep their respective licenses; see [THIRD_PARTY.md](THIRD_PARTY.md).
