# Changelog

## 0.4.2 (versionCode 21)

### Camera and light helpers are fixed in the world

In 0.4.0 the camera frustum, the sun ring and arrow, the area arrow and the
camera and light markers kept a fixed size in screen pixels. Relative to the
scene they therefore still changed with the zoom: zoomed out, the objects
shrank while the markers and the frustum kept their size, piled up and
covered them.

They are now fixed objects in the world, like the scene's geometry:

- markers have one world scale (0.55);
- the frustum is 0.9 m deep, with the camera's real FOV and stage aspect;
- the sun ring has a 0.15 m radius, the sun arrow is 1 m long, the area
  arrow 0.75 m and the arrowheads 0.14 m.

Zoom, field of view and projection change them exactly as they change the
objects around them. The sizes equal the 0.4.0 look at the default view
distance. Tap targets stay in pixels (26 px around the origin), so a small,
far helper is still easy to select. Range helpers (omni sphere, spot cone,
area panel) were already drawn at their real size.

### Rig building is locked for now

`Features.rig_authoring` (src/core/features.gd) is off in this build. Adding
a rig, adding or removing bones, binding a mesh, Edit mode and "Import model"
from the Rig panel are hidden or refused with one message. Skeletons that
come with an imported model can still be posed, keyed and animated.

### Bones from imported models

- When a model has several skeletons, the one that skins the most meshes is
  used (then the one with the most bones), not simply the first found.
- Bone rests are cleaned up on import: NaN or infinite values are repaired,
  and a degenerate basis is replaced by an orthonormal one.
- Bone lengths (for drawing and picking) point at the child that lies along
  the bone's +Y axis, or at the only child, or at the centre of the children.
  A leaf bone gets 0.45 of its parent's length, clamped between 8 % and 100 %
  of the skeleton's median bone length. Centimetre-scale rigs no longer get
  huge or zero-length leaves.
- Imported position and scale bone tracks now play, blend and stay on export.
  Before, only rotation was kept. Tracks of a skeleton that is not named
  "Skeleton3D" are found by type.
- Joint-node hierarchies with more than 256 nodes are not turned into a
  proxy skeleton.
- The bone list has a search field once there are more than 12 bones, and
  shows names without their "namespace:" or "namespace|" prefix. The tooltip
  keeps the full name.

### Faster model import, with a progress bar

- Imports run on a worker thread behind a progress sheet that shows the
  stage, the percentage and a Cancel button. The UI keeps drawing. A
  cancelled import leaves nothing behind. Textures, HDRIs, audio and video
  imports show progress too.
- GLB and FBX are copied in 4 MB chunks and parsed once. The parsed scene is
  handed straight to the document, which no longer parses the file a second
  time. 81 MB GLB: 1013 ms before, 489 ms now.
- The OBJ reader was rewritten around packed arrays, run-based parsing and an
  indexed SurfaceTool merge. 56 MB OBJ: 7.1 s before, 3.6 s now, and 2.1 M
  vertices become 354 k shared vertices.
- Meshes with 20 000 or more triangles get automatic LODs, built on several
  cores. The viewport uses them in the preview.

### Lighter viewport preview

- The editing preview is matte: no sky reflections and no specular highlight
  from the headlight, so glossy materials no longer shine while editing.
- The preview picks mesh LODs more aggressively: a 4 px error budget, 8 px
  while moving. Real-time render and exports keep full detail.

### Depth of field

Cameras have Depth of field: an on/off switch, a focus distance or an object
to focus on, and an aperture (f/0.95 to f/22). The lens follows the
thin-lens model:

- The focal length comes from the field of view on a 24 mm-tall frame.
- The near and far limits of sharpness use a 0.03 mm circle of confusion:
  50 mm at f/2.8 focused at 3 m is sharp from 2.73 m to 3.33 m.
- The blur size is a fraction of the frame, so a 720p preview and a 4K export
  show the same picture.

The inspector shows the lens and the sharp range. DOF shows when you look
through the camera and in every render: still, PNG sequence, GIF and MP4.
Exports use the highest bokeh quality. The orbit preview never blurs.

### Motion graph math

- The cubic ease solver is a safeguarded Newton solve. Newton steps are kept
  inside a bracket that always contains the root, and bisection is used
  otherwise. The worst error is under 1e-12, also for handles lying on the
  time axis, where the old solver stalled. CSS `ease` at 0.5 returns
  0.8024033877 exactly.
- The handle curve is drawn by curve parameter, so it is the exact Bézier.
  Steep and overshooting handles no longer look clipped.
- Elastic, spring and expo presets start at exactly 0 and end at exactly 1,
  so there is no jump on the first or last frame. The leftover offset is
  removed with a smoothstep weight, which keeps each curve's own slopes at
  both ends.
- Rotation segments interpolate along the shortest arc. Overshoot continues
  past the key at the same angular rate. The angle is measured with atan2,
  so tiny rotations no longer snap and half turns stay accurate.
- The speed graph uses a central difference over a quarter frame. Average
  speed is the real path length over time, and rotation speed is the true
  rotation angle.

### Scene tree: drag in and out of parents

- Long-press a row and drag it. Dropping on the middle of a row puts the
  object inside that row. Dropping on a row's top or bottom edge puts it next
  to that row, at the same level, so a child is dragged out of its parent by
  dropping it on the edge of the parent's row. The top-level strip and the
  empty space below the rows still clear the parent.
- An edge drop draws an insertion line. The dragged label says where the
  object will go ("Cube → into Group", "→ out to top level").
- Fixed: on touch screens the list scrolled under the finger while dragging,
  so the drop landed on the wrong row.

### Faster renders and encoding

- Exports turn off the frame cap and V-Sync while they render, then put them
  back. Each captured frame takes a few engine frames, so the 60 fps cap
  limited exports to about 20 frames per second, whatever the GPU could do.
- PNG frames are compressed on worker threads while the next frame renders.
  24 frames at 1080p: 1.63 s before, 0.46 s now on 4 cores. ZIP archives
  store PNGs instead of compressing them a second time.
- The Render panel's PNG sequence reuses one capture probe instead of
  building a new one for every frame.
- MP4: the encoder now starts before rendering and takes raw RGBA frames
  while the next frame renders. Each frame is deleted once it is encoded, and
  the renderer waits if it gets more than 6 frames ahead. No PNG is
  compressed or decoded. RGB to YUV conversion runs on up to 4 cores. Older
  backends still use the PNG path.
- GIF: frames stay in memory, are reduced to RGB565 natively, and are mapped
  to the palette through a lookup table. Mapping and LZW run in parallel for
  each frame. 24 frames at 320 px: 62.7 s before, 1.9 s now.
- Fixed: the GIF LZW encoder grew its code width one code too early. GIFs
  larger than a few hundred codes did not decode in other programs. The
  stream now follows the GIF decoder's order, and a reference decoder in the
  tests checks it.

### Undo froze the app on projects with large models

- Undo and redo rebuild the scene from a snapshot. Each rebuild parsed every
  imported model file again, built its LODs again and decoded all of its
  textures again. With an 81 MB GLB that took 1.4 s on a desktop and much
  longer on a phone, long enough for Android to kill the app.
- The first build of each model now keeps a clean copy of the parsed model.
  Later rebuilds copy it, sharing its meshes and textures. The material
  library also keeps its decoded textures across a rebuild. Undo and redo with
  that model now take about 4 ms.
- A model or texture file that changes on disk is read again (checked by
  modified time and size). Opening another project or starting a new one
  clears both caches.
- The "Not a PNG file" errors in the log during model loading are harmless.
  Some GLB files label their JPEG textures as PNG. Godot tries PNG first,
  then loads the texture as JPEG.

### Motion tracking (beta)

Camera tracking from a clip, following Blender's Movie Clip Editor. It is a
beta feature: turn it on in **Settings → Beta features → Motion tracking**,
then open **Project menu → Motion tracking (beta)**. Off by default.

- **Clip**: an imported video reference (MP4/MOV, extracted to frames on
  Android) or an image sequence (PNG, JPG, WebP, sorted by name; new
  `MediaSystem.import_image_sequence`). Choose the clip in the workspace.
- **Markers**: tap in Add mode to place one, drag a marker to move and key
  it, or Detect features (Harris corners with threshold, minimum distance,
  margin and count). Select, multi-select, delete, clear path before/after/
  all, enable/disable at a frame, join, rename, hide and lock.
- **Tracking** backward/forward, one frame or the whole sequence, off the
  main thread with progress and Cancel, one undo step. Per-track settings as
  in Blender: pattern and search size, motion model (Loc, LocScale, LocRot,
  LocRotScale, Affine, Perspective), keyframe or previous-frame match,
  prepass, normalize, minimum correlation, margin, frames limit and weight.
- **Tracker** (`region_tracker.gd`): image pyramids, a coarse brute-force
  prepass, then Levenberg–Marquardt on normalised cross-correlation for the
  chosen motion model. Beyond Blender, to keep tracks right rather than long:
  - two starting hypotheses (the motion prediction and the prepass match),
    the better one wins;
  - translation-only coarse levels and a shape check: a pattern that flips,
    folds, collapses or changes area by more than 1.6× in one frame is
    rejected instead of followed;
  - **Validate** (on by default): every new marker is tracked back to the
    previous frame and must land where it came from (0.5 px plus a share of
    the frame diagonal: 1.6 px at 1080p), and each textured
    quarter of the pattern must still match. A marker that slid onto an
    occluding edge or jumped to a look-alike stops there instead of feeding
    a wrong path to the solver;
  - **Adaptive keyframe** (opt-in): in Keyframe mode, a pattern that changes
    slowly (zoom, turn, light) is re-keyed instead of stopping.
- **Camera solve** (`camera_solver.gd`): focal length, sensor, optical
  centre, pixel aspect and K1–K3 radial distortion; automatic or manual
  keyframes; tripod mode; refine focal length, optical centre and K1–K3.
  - Initialisation from the essential matrix and from homography
    decomposition, so mostly planar scenes (a floor and a wall) start right.
  - Up to three keyframe pairs are tried; the best solve is kept.
  - Resection and triangulation add the remaining frames and tracks, and a
    sparse bundle adjustment with a robust Cauchy loss refines everything.
  - Outlying markers are left out and tracks that disagree with the solve
    on more than half their frames are dropped; the solve log says how many.
  - The result shows the average error, solved frames, keyframes and the
    tracks with the highest error. Bundles are reprojected in the clip view
    (green within 3 px, red beyond).
- **Clean up**: select or delete tracks shorter than N frames or above an
  error, or delete only their short segments.
- **Orientation**: set floor or wall (3+ tracks), origin, X or Y axis, and
  scale from two tracks a known distance apart.
- **Set up tracking scene**: a Tracked Camera with one key per solved frame
  and the solved field of view, the bundles as empties in a Tracking group,
  scene frame rate and length matched to the clip, and the clip shown as the
  viewport reference.
- All tracking data is saved in the project and covered by undo.
- Tests: `tests/tracking.tscn` (math, every motion model, failure cases,
  detector, solver with known and refined intrinsics, tripod, planar scenes,
  sliding tracks, adaptive and validated tracking, and a full pipeline on a
  rendered 3D shot that recovers the scene shape to within 10 cm and the
  floor to within 5 cm) and `tests/tracking_ui.tscn` (setting, menu entry,
  workspace, import, add/drag/detect, track, undo, solve, tabs, layouts).
- Limits: no 2D stabilisation, plane track or object tracking yet. Tracking
  runs in GDScript on the CPU: about 12 ms per affine marker per frame on a
  desktop, several times that on a phone, so long clips with many Affine or
  Perspective tracks take a while (Loc is the fastest).

### Typed storage paths and All files access

Importing a video by typing `/sdcard/DCIM/Camera/clip.mp4` or
`/storage/emulated/0/DCIM/...` failed with "Video file not found", even for a
file that was there. On Android 11 and later, Godot reads paths in shared
storage (outside Download and Documents) through MediaStore, and without a
storage grant MediaStore only returns the app's own files, so the file
looked missing.

- **All files access** (`MANAGE_EXTERNAL_STORAGE`, legacy READ/WRITE on
  Android 10 and older). When a typed path needs it, the app explains why
  and opens the system page; on return it checks again and retries the
  import. **Settings → Import → File access** shows the state and has the
  same button.
- **Paths are normalised** (`src/core/storage_access.gd`): `/sdcard`,
  `/mnt/sdcard`, `/storage/self/primary` and similar map to
  `/storage/emulated/0`; quotes, `file://`, double slashes and a trailing
  slash are removed.
- **Folders**: typing a folder (`/sdcard/DCIM/Camera`) opens a file browser
  (`src/ui/components/path_browser.gd`) with folders first and files newest
  first, size and date, Up, and quick places (Camera, Movies, Pictures,
  Download, Music). Audio has the same browser.
- **Browse** button next to the video and audio fields opens the system
  picker, which needs no permission.
- Clear errors: a missing file says so and suggests the folder or Browse; a
  folder path is no longer reported as "not found".
- **Exports to a typed shared path** (`/sdcard/Movies/shot.mp4`) are written
  there directly when All files access is on, then added to the gallery with
  a media scan. Without it they still go through `Prodot Studio/rendered`.
- Motion tracking: the clip sheet can import an image sequence from a typed
  or browsed folder.
- **Video import stopped at "Could not create the proxy folder:
  user://projects/…/frames"**: the frame extractor received Godot's
  `user://` path, which Java cannot open. Every path handed to the Java
  bridge (frame extraction, encode, probe, publish, media scan) is now
  converted to a real file path first (`AndroidVideo.native_path`). This bug
  was in earlier builds too; it only showed once typed paths got past "not
  found".
- Tests: `tests/storage_access.tscn` (normalising, access rules, imports,
  listing, browser, sheet, export paths, ask-and-retry flow).
- Note: Google Play restricts All files access to some app types. It is
  fine for APKs installed directly; a Play build would need the picker-only
  path.

## 0.4.1 (versionCode 20)

Fixes for the four problems found on the phone with 0.4.0. All four were
reproduced on desktop Vulkan (lavapipe) with the reported mirror-glass vase
before they were fixed. Three of them also happen in stock Godot 4.7.2.

### Half the floor turns white, and everything is too bright (engine patch 0017)

The cause is how Godot lights a surface with a light that has a size (omni
and spot lights here have a 0.12 to 0.14 m bulb). Godot pushes N.H to 1
everywhere inside the light's angular radius. On a near-mirror surface (the
vase has roughness 0.015) that paints the very top of the GGX highlight over
the whole bulb disc: up to 10 million times the light's energy.

- The highlight flared white with glow (the "quá chói" rims and halos).
- The reflection probe captured the vase with that highlight and blurred it
  over every rough surface, so half the floor turned white. The straight
  edge is the edge of a cubemap face.
- The closer the light, the larger the disc and the worse it got, which is
  why the effect seemed tied to the light's distance.

Patch 0017 widens the highlight by the light's angular size instead, the
standard "sphere light" approximation (Karis 2013). A sized light now
carries the same energy as a point light, and its highlight is a soft disc of
the right size. Diffuse lighting is unchanged. The patch is in the light
shader shared by Forward+ and Mobile.

### Objects reflect themselves

The studio reflection probe captured from the centre of the scene's objects.
A lone object therefore had the capture point inside it. With several
objects, the capture point stood right beside each of them, so each one
showed itself in its own reflection.

The probe now captures from open space 2 to 2.8 m above the tallest object
(at eye height for sets taller than 5 m). Sideways and upward reflections
see the horizon and the sky. Objects below fill only a narrow cone of the
capture, about 15 degrees for a 0.5 m wide vase. Screen-space reflections
still add the objects' real mutual reflections where they are on screen.

### Gizmo, light and camera markers in reflections (engine patch 0018)

0.4.0 kept the editor chrome out of the reflection probe and GI. SSR still
showed it. SSR traces this frame's depth but takes colour from a copy of the
previous frame, and Godot made that copy after the transparent pass. So the
gizmo, light and camera markers drawn on top of the scene were reflected as
if they were painted on the surface behind them. Stock Godot does the same:
a no-depth-test red square in front of a green wall shows as a red block in
a mirror floor's reflection of the wall.

Patch 0018 takes the copy from the finished opaque image just before the
transparent pass. In the same test that leaves 0 red pixels in the
reflection, against 339 before. Transparent scene objects are no longer in
SSR either, but the reflection probe still captures them.

## 0.4.0 (versionCode 19)

A pass over the whole Forward+ graphics path after the crash fix: reflections,
scattering, lights and volumetric fog now use Godot's standard values and
behave like a stock Godot scene. Each problem below was reproduced on desktop
Vulkan (lavapipe) with the patched engine before it was fixed.

### Black and white "ink" blots in reflections (engine patch 0016)

A mirror-like metal under a small bright light can produce a highlight
brighter than a 16-bit float holds. Mali rounds that to **+Inf**. Then:

- SSR reads the previous frame and computes `Inf / (1 + Inf)` = **NaN**.
- Glow does the same in its first pass, and TAA blends it into its history.
- Every frame reflects and blurs the NaN again, so black blots with white
  halos crawl over the floor and the spheres.

Forcing one Inf pixel into the scene reproduced the screenshots exactly.
Patch 0016 sanitises every Forward+ colour output and every pass that reads a
previous frame or blurs:

- The passes are SSR (trace and resolve), TAA, glow, tonemap and the sky.
- NaN becomes 0, and +Inf becomes the brightest finite value.
- NaN is tested from the float bits, so a fast-math driver cannot remove the
  test.

With the patch, the same Inf and NaN pixels stay where they are and nothing
spreads.

The screen-space roughness limiter is back on for Android (it is Godot's
default). It widens highlights on curved, very smooth surfaces, which removes
most of those extreme values at the source. 0.1.9 had turned it off only to
save one compute pass.

### Colours in reflections that are not in the scene

The transform gizmo (red/green/blue) and the object markers were ordinary 3D
meshes in the scene world. The reflection probe captured them, and SDFGI and
VoxelGI baked them. A red X handle therefore stayed in a vase's reflection
after the gizmo was hidden (reproduced, then fixed).

Editor-only geometry now:

- lives on its own render layer (20), which reflection probes do not see;
- has GI disabled and casts no shadow;
- draws markers in the transparent pass, which SSR does not read;
- is not lit by scene lights. A light's own marker no longer flares white;
  a dedicated headlight shades the markers.

### Reflections

- The studio reflection probe is now used on phones too. Before, nothing but
  the sky was reflected there, and objects never appeared in each other's
  reflections.
- The probe box is fitted to the scene every time it is captured, instead of
  a fixed 64 × 36 × 64 m box with box projection.
- Settings follow Godot's defaults for an open scene: no box projection, and
  shadows in the capture on desktop.
- SSR uses Godot's fade-in (0.15), fade-out (2.0) and depth tolerance (0.5).
  It is on in the Balanced preset (still off on phones unless High-end
  Forward+ effects is on).
- The sky radiance map is 256 px everywhere (128 px on phones made glossy
  reflections blocky).

### Shadows: acne stripes

Fine diagonal stripes covered every surface lit by the sun. The sun's shadow
bias was 0.012 with a normal bias of 0.42, a small fraction of Godot's
values. All lights now use Godot's per-type defaults:

| Light | Bias | Normal bias | Blur |
| --- | --- | --- | --- |
| Sun | 0.1 | 2.0 | 1.0 |
| Omni | 0.1 | 1.0 | 1.0 |
| Spot and area | 0.03 | 1.0 | 1.0 |

The sun also uses Godot's split fade (0.8) and pancake size (20). Specular is
1.0 for the sun and 0.5 for local lights.

### Volumetric fog: white glare and light through objects

The fog was set up to over-scatter, and glow added to it:

- Per-light fog energy was 1.5; it is now 1.0.
- Anisotropy was 0.68, a strong forward peak that whitens everything when
  looking toward a light; it is now Godot's 0.2.
- Albedo was 0.8 and is now white. Sky affect is 1.0, and density defaults
  to 0.02.
- Glow used a soft-light blend with bloom 0.06, which brightened every
  surface and every lit fog cell. It now uses Godot 4.7's defaults: screen
  blend, HDR threshold 1.0, no bloom, intensity 0.3.

Stored graphics settings from older versions get the new fog values once.

Light shafts are only cut by lights that cast shadows. A light without
shadows lights the fog on both sides of an object, which looks like light
passing through it. New lights cast shadows by default.

### Ambient, SSAO and grading

- Ambient and reflected light come only from the world, at Godot's standard
  strength (contribution 1, energy 1).
- SSAO uses Godot's defaults, including light affect 0, so AO no longer
  darkens directly lit faces.
- The extra contrast and saturation adjustment is removed.
- Depth fog takes its colour from the background. It no longer glows in a
  dark scene.

### Dark default scene

- A new blank project has no lights. Its world is **Dark**: black
  background, no ambient light, no sky reflections.
- Live render is completely black until a light is placed.
- *Project settings → World* and *Settings → Sky* choose **Dark**, **Studio
  sky** or **HDRI**.
- Older projects keep their studio sky.
- Preview mode keeps its editing headlight. It is a workbench view, not the
  render.

### Direction lines with a fixed screen size

Light and camera helpers used world sizes clamped by the zoom distance, so
they grew, shrank and jumped with zoom, field of view and orthographic views.
They are now scaled by the world size of one pixel at the object:
`2 · depth · tan(fov / 2) / view height`, or `size / view height` in
orthographic views.

Fixed on screen, in their true 3D direction:

| Helper | Screen size |
| --- | --- |
| Sun ring | 12 px |
| Sun direction arrow | 84 px, with a camera-facing arrowhead |
| Camera frustum | depth 72 px, with the camera's real FOV and aspect |
| Area-light direction arrow | 60 px |
| Camera and light marker meshes | fixed size |

Drawn at real world size:

- the omni range sphere;
- the spot cone, at its real range (it was clamped to 12 m);
- the area-light panel.

The sun arrow no longer pretends to end on a ground point: a sun has a
direction, not a position.

## 0.3.1 (versionCode 18)

### Forward+ crash on Mali: subgroup operations off (engine patch 0015)

0.3.0 still crashed. A separate Godot 4.8 Forward+ build then ran on the
same Mali-G715 without a crash: 56 lights, including 16 spot lights from 5°
to 89°, area lights, decals and reflection probes. Its history narrows the
cause:

- A compute-based cluster build plus tile-based optimizations alone still
  crashed.
- The crash stopped only when the subgroup operations in the scene shader's
  clustered light loops were turned off for Mali.

That matches 0.3.0, where the GPU cluster pass was gone and the crash was
not.

The reading of the kernel dump in 0.3.0 was wrong. It took "every compute
endpoint busy, fragment idle" to mean that no fragment shader was involved.
How the Mali driver maps its command-stream queues to shader work cannot be
read that directly, and the test on the device outweighs it.

**The fix**

- On Mali and PowerVR, Forward+ now compiles the clustered decal, probe,
  omni, spot and area loops without subgroup operations. Each pixel walks
  its own cluster list.
- The image is identical; only the work is shared less across pixels.
- The CPU cluster build from 0.3.0 stays. The other build used the same
  approach (bounds on the CPU, no light-volume draw).

The *Subgroup light loop* switch in *Diagnostics → Forward+ isolation* is
now **Auto** / On / Off:

- Auto turns the operations off on Mali and PowerVR and leaves them on
  elsewhere.
- The *Active* line shows the result, e.g. `subgroups=auto/off`.

An old boot file (`no_subgroups=false`, written by 0.2.7–0.3.0) is ignored,
so updating is enough.

The depth pre-pass is unchanged. The 4.8 build also turns it off on
tile-based GPUs, but in 4.7.2 Forward+ that would also turn off SSAO and the
other screen-space effects.

### Test plan on the Pixel 9

1. Install 0.3.1. The log shows
   `Prodot: Forward+ fragment subgroups OFF (mode=auto, GPU ARM Mali-G715)`.
   The *Active* line shows `subgroups=auto/off`.
2. Run live render on the project with two spot lights: default settings,
   then *Live render refresh = Always*.
3. To confirm the cause, set *Subgroup light loop: On* and restart. The
   crash should come back.

## 0.3.0 (versionCode 17)

### Forward+ light clustering moved off the GPU (engine patch 0014)

This version reads the Forward+ code and the hang data instead of adding
another test round.

**What the Mali kernel recorded during the hang**

The kernel dump from the Pixel 9 (`prodot-gpu-hang-20261213-143219`) shows
this state when the GPU stopped:

| Item | State during the hang |
| --- | --- |
| Compute endpoints | 7/7 held (compute and vertex shading) |
| Tiler | 1 endpoint held |
| Fragment endpoints | 0/7; the fragment queue is blocked waiting for resources |
| Kernel fault on every queue | `RESOURCE_EVICTION_TIMEOUT`: the job never yields, so the GPU cannot be shared and is reset |

Two conclusions follow:

- The stuck work is a vertex/tiler or compute job, not a fragment shader.
  The per-pixel light loops and PCSS shadow filters are therefore not the
  cause. Their loops are bounded in any case.
- The screen had already frozen about 4 s before the fault.

**Where that points**

In Forward+, one piece of work exists only while an omni or spot light is in
view: the light cluster build.

- Godot draws each light volume (sphere or cone) into a 4x MSAA pass with no
  attachments, using storage-buffer atomics in the fragment shader.
- It then runs the `cluster_store` compute pass over the result.

The Mobile renderer has neither pass, and Mobile never hangs. godot#126079
(Mali-G52, a single omni or spot light) disappears as soon as the light
leaves the frustum, which is exactly when that pass stops drawing. The
0.2.7 bounds checks did not help. That rules out out-of-range writes and
leaves the pass itself.

**The fix**

The cluster build now runs on the CPU:

- Each light, decal and probe is bounded on the processor.
- The cluster grid is filled in the same layout and uploaded as a plain
  buffer copy.
- The GPU draws no light volume and runs no cluster compute pass.
- The scene shader and the lighting are unchanged.

On desktop the images are pixel-identical to Godot's pass. Every light that
Godot's pass assigns to a cluster is also assigned by the CPU build, which
may add a few extra ones. The extras cost a little shader time and never
change the light a pixel receives.

The *Light cluster build* switch in *Settings → Diagnostics → Forward+
isolation* defaults to **CPU**. *MSAA*, *1x* and *Attach* bring back the GPU
passes for comparison (restart needed).

An existing install has a boot file from 0.2.7–0.2.9 that says
`cluster_pass=0`. It is ignored, so updating is enough.

### Test plan on the Pixel 9

1. Install 0.3.0 and open the project that crashed (two spot lights, live
   render, Forward+). Check that *Diagnostics → Forward+ isolation* shows
   *Light cluster build: CPU*. The log line `Prodot: light cluster mode=cpu`
   confirms it.
2. Run live render with the default settings, then with *Live render
   refresh = Always*, for a few minutes.
3. If it no longer hangs, set *Light cluster build: MSAA* and restart. If the
   hang comes back, the GPU light-cluster pass was the cause.
4. If it still hangs on CPU, export a report: the cluster pass is then ruled
   out, and the kernel dump will show which queue was busy.

## 0.2.9 (versionCode 16)

### Test scene: split the document's content

Result on the Pixel 9: *Live render refresh = Always* still hangs. The
draw-then-stop rhythm is not the trigger. The cause is in the content the
app draws: lights, soft shadows or geometry. The test scene can now take the
document apart while it runs:

- **Shadows**: *As is*, *Hard* (light size 0, so no PCSS soft shadows) or
  *Off*.
- **Local lights**: *All*, *One* (only the first omni or spot light) or
  *None*.
- **Geometry**: *Shown* or *Hidden* (meshes and other geometry).

With *Scene: Project* these switches act on the document's own nodes. The
original values come back when the scene changes or the test stops. They are
node values only; the project file is never changed. With *Scene: Built-in*
they act on the test lights and meshes.

*Lights: Soft* now uses the app's own shadow setup for the test lights
(`Document._configure_shadows`): the same bias, blur and sun cascades, not
only the same sizes.

### Test plan on the Pixel 9

Open *Settings → Diagnostics → Run test scene (60 s)* and set **Scene:
Project**. If it hangs, export a report. The log names the last switch.

1. Leave every switch as it is. Does the project scene hang in the test, as
   live render does?
2. If it hangs, try **Shadows: Hard**, then **Shadows: Off**, then
   **Local lights: One**, then **None**, then **Geometry: Hidden**. The first
   setting that no longer hangs names the cause.
3. If the project scene does not hang in the test, the cause is outside the
   3D scene, in the editor itself (gizmos, overlays, the navigation cube).

## 0.2.8 (versionCode 15)

### Test scene matrix: from the stable test scene to the crashing live render

Result of 0.2.7 on the Pixel 9: live render with a spot light still hangs
with the default switches, while the 0.2.7 test scene ran its 60 s without a
hang. Forward+, a shadowed spot light and the app's effects are therefore not
enough to hang the GPU. The difference is in what the app adds.

| | 0.2.7 test scene | App live render (device reports) |
|---|---|---|
| Spot lights | one, hard shadow (`size 0`) | two, soft PCSS shadow (`size 0.14`) |
| Sun | hard shadow | soft shadow (`size 0.55`) |
| Drawing | every frame | draw, settle, then stop; the hang came 1-2 s after the frame was done |
| Content | floor, box, sphere | the document's meshes, materials and environment |

The test scene now has these switches. Each one can be changed while the
test runs:

- **Lights**: *Simple* is the 0.2.7 set. *Soft* uses the lights from the
  device reports: two shadowed spots with `size 0.14`, angle 38°, range 12
  and energy 3.09, plus a sun with `size 0.55`. *Project* uses copies of the
  document's own lights.
- **Scene**: *Built-in* or *Project*. *Project* draws the document's own world
  (meshes, materials, environment, lights) with the test camera. The
  document is shown as in live render, and the editor's viewport stays
  paused.
- **Refresh**: *Always* draws every frame. *Live* copies live render: it draws
  for 1.5 s, stops for 3 s, moves the camera and starts again.
- **Effects** and **Spot shadow** work as before, for the built-in scene.

Every change, and every Live cycle (`live cycle N: render` / `idle`), is
logged as a `gpu` event. A report from a hang names the last state reached.

### Test plan on the Pixel 9

Open *Settings → Diagnostics → Run test scene (60 s)*. Change one switch,
wait, then change the next. If it hangs, export a report.

1. **Refresh: Live** (Simple lights, Built-in scene). This tests whether the
   stop after a frame is the trigger.
2. **Lights: Soft**, first with *Refresh: Always*, then with *Live*. This
   tests soft (PCSS) spot shadows.
3. **Lights: Project**, Always then Live.
4. **Scene: Project**, Always then Live. This tests the document's content.

You can also test without the test scene, in the app's live render, with
*Settings → Diagnostics → Live render refresh = Always*. If live render no
longer hangs while it draws every frame, the trigger is in the draw-then-stop
rhythm.

## 0.2.7 (versionCode 14)

### Forward+ GPU hang: light clustering, and switches to isolate it

The hang still happens with GI off and with every effect off. It never happens
with the Mobile renderer. Two public Godot reports show the same pattern:

- godotengine/godot#126079 (Mali-G52, Godot 4.7.2 and 4.8 rc1): Forward+
  shows corrupted pixel blocks, including the 2D UI, when one OmniLight3D or
  SpotLight3D is in view, even with shadows off. The light outside the view
  renders correctly. Unshaded materials and a smaller cluster element limit do
  not help. Mobile and Compatibility are fine.
- godotengine/godot#124406 (Adreno 740, Forward+): the driver fails to build
  some internal Forward+ pipelines.

Unshaded materials do not run the light loop, so in #126079 the failure is in
building the light clusters, not in shading. Forward+ builds them in two
steps:

1. `cluster_render`: each omni/spot/decal/probe volume is rasterized at a
   quarter of the render size into a 4x MSAA pass with no attachments. The
   fragment shader sets bits in a storage buffer with atomics. It has no
   bounds checks.
2. `cluster_store`: a compute pass packs those bits into the buffer the scene
   shader reads.

Mobile has no clustering, which matches "Mobile never hangs". The Prodot
build already turns on `robustBufferAccess` on Android (patch 0003), which
should drop writes outside a buffer. That makes stray writes a less likely
cause, and makes the attachment-free 4x MSAA pass the main suspect.

Engine patch `0013`:

- Bounds checks in `cluster_render`, `cluster_store` and the scene shader's
  cluster reads. They are on by default and can be turned off to prove
  whether they matter.
- A boot switch for the cluster pass: Godot's pass (4x MSAA, no
  attachments), single sample with no attachments, or single sample with a
  real colour target.
- On desktop all modes give pixel-identical images with a spot and an omni
  light, and the Vulkan validation layer reports no errors.

Engine patch `0012` adds more switches:

- The depth pre-pass.
- The pipeline mode: wait for specialized pipelines, Godot's default, or the
  ubershader only.
- The subgroup operations in the scene shader's light loop.

### Settings → Diagnostics → Forward+ isolation

- **Depth pre-pass** (on / off), **Pipelines** (Wait / Godot / Uber) and
  **Live render refresh** take effect at once.
- **Live render refresh** has three modes. *Settle* re-renders until
  pipelines are compiled; this is the default. *Once* draws one frame per
  change. *Always* draws every frame.
- **Subgroup light loop**, **Light cluster pass** (MSAA / 1x / Attach) and
  **Cluster bounds checks** need a restart. A **Restart now** button appears
  when one is pending.
- **Run test scene (60 s)** opens a minimal Forward+ scene over the app:
  - a floor, a box, a metal sphere, a sun with shadows and a spot light with
    shadows, and an orbiting camera;
  - the editor viewport is paused, so only this scene renders;
  - *Effects* and *Spot shadow* can be flipped while it runs.
- **Reset switches** restores the defaults. The defaults behave like 0.2.6
  plus the bounds checks.
- Every change is logged as a `gpu` event. The active switches are in the
  report context, in every `Prodot render [...]` line (`iso[...]`) and in
  the crash marker.

### Test plan on the Pixel 9

Use Forward+ and keep *GPU crash diagnostics* on. Export a report after each
crash. Change one switch at a time.

1. Defaults: live render with the spot light as before. This tests the bounds
   checks alone.
2. Run the test scene. A crash there means Forward+ itself is failing, not
   the app's scene.
3. **Light cluster pass = Attach**, then restart. If the hang stops, the
   attachment-free MSAA pass is the cause.
4. **Light cluster pass = 1x**, then restart.
5. **Pipelines = Uber**, then **Godot**.
6. **Depth pre-pass = off**.
7. **Subgroup light loop = off**, then restart.
8. **Live render refresh = Once**, then **Always**.

## 0.2.6 (versionCode 13)

### Fix for the Forward+ GPU hang: unbounded SDFGI reflection march

A kernel-side capture on the rooted Pixel 9 (`scripts/device/prodot-gpu-hang.sh`,
0.2.4, SDFGI + spot light, live render) showed how the GPU dies:

- The Mali driver reported `CS_FAULT 0x69 RESOURCE_EVICTION_TIMEOUT` on all
  five command streams of the app's queue group, then `CS_INHERIT_FAULT`. The
  app saw `VK_EXT_device_fault` "GPU fault" and device lost.
- The queue group state read during the hang had all 7 compute endpoints
  taken (`C_EP 7/7`) and none for fragment work (`F_EP 0/7`). The fragment
  stream was blocked on resources with jobs pending. A compute dispatch
  held every shader core and could not be evicted.
- Accurate breadcrumbs named the dispatch: the last list reached was
  `GI Render [GiShaderRD:7]`, which is the SDFGI (+VRS) variant of `gi.glsl`.
- The display's fences timed out about 4 s before the fault. This was a real
  GPU hang, not CPU work.

`gi.glsl` traces SDFGI specular reflections (surfaces with roughness below
0.2) in a `while (true)` loop. The loop ends only when the ray leaves the
cascades or becomes opaque. A NaN ray position satisfies neither test, so the
loop never ends. Engine patch `0011`:

- bounds the loop at 2048 iterations and leaves it on a NaN or Inf position;
- fixes the normal check before GI, which tested `normal.length() > 0.5`. In
  GLSL that is the component count (always 3), so invalid normals were never
  skipped. It now uses `length(normal)`.
- caps the SDFGI probe ray march (`sdfgi_integrate.glsl`) at 1024 steps.

On desktop, images with a glossy floor are pixel-identical before and after.

All three device reports so far had SDFGI on. In the first two, the last
list reached was the swapchain blit and the depth pre-pass, not GI. Those two
are not explained directly by this loop, so a new capture is needed to
confirm the fix.

### Logging

- The `Prodot render [...]` line now records SSIL, SSR, TAA, volumetric fog,
  the reflection probe and depth fog. With *High-end Forward+ effects* on,
  these were running on the phone but did not appear in the log.

## 0.2.5 (versionCode 12)

### Per-pass GPU timing

The second device report (0.2.4, Pixel 9, spot light + Forward+ live render)
showed the following:

- Accurate breadcrumbs: 11606 lists were sent and 11540 were reached.
- The last list reached was `#11540 OPAQUE_PASS|5 @ Render Depth Pre-Pass`.
  The shadow, light cluster, SDFGI, GI, volumetric fog and SSAO lists after
  it were sent but never started.
- The driver reported `VK_EXT_device_fault` "GPU fault", logcat showed the
  same EGL/kcpu fence timeouts as before, and the process ended with
  `CRASH_NATIVE`.

In the first report the last list reached was the swapchain blit. Two
different, simple raster passes at the point of failure point away from a
single shader that loops forever.

The 10-40 s freezes before the crash are the CPU waiting for pipeline
compilation (engine patch `0005`), not the GPU.

To see whether a GPU pass grows before the hang, this release adds engine
patch `0009`:

- *Settings → Graphics → GPU crash diagnostics* now also turns on Godot's
  per-pass GPU timestamps.
- The log records the first frames and then slow frames (150 ms or more, at
  most about one a second), each with its twelve slowest passes, prefixed by
  viewport.
- Every 5 s it records a summary: frame count, average and maximum frame
  time, and the passes with the highest average.
- `report.txt` keeps the last 24 timing lines in the GPU / crash section.

### Fixes

- Breadcrumb lines #11549 and #11550 of the second report were missing from
  `app.log`. Logcat had them, and two "Invalid UTF-8" errors appeared in
  their place. The cause was a Godot bug: `_err_print_error_asap`, which
  prints the device-lost report, kept a pointer into a temporary UTF-8
  string. Logcat got the text before the memory was reused; the app's log
  got freed memory. Engine patch `0010` keeps the string alive.
- A session that ended in the background with GPU diagnostics on no longer
  gets a GPU / crash section in `report.txt`. The section was triggered by
  the "accurate GPU breadcrumbs on" line. It is now added only for a
  device-lost report, a device fault, or driver fence and fatal-signal lines
  in logcat.

## 0.2.4 (versionCode 11)

### Diagnostics follow-up from the first device report

- `report.txt` now has a **GPU / crash details** section for every session
  that did not end cleanly. It collects:
  - the render profile and light list;
  - the watchdog lines;
  - the Vulkan device-lost breadcrumbs (the 0.2.2 GPU diagnostics) and the
    `VK_EXT_device_fault` description;
  - the dead process's driver-fence and fatal-signal lines from logcat;
  - the path of the decoded tombstone.

  In 0.2.3 the breadcrumbs were only in `sessions/<id>/app.log`.
- The watchdog no longer reports engine boot as a stall. The first frame
  routinely takes 10-20 s on Mali (pipeline compilation). Until three
  frames have run, the threshold is 60 s, and the time to the first frame
  is logged instead.
- A hang is now summarised as "froze ... and never recovered" instead of
  "was killed". The Android exit reason says how the process actually
  ended (for example `CRASH_NATIVE` after a device lost).
- The post-mortem saves only the tombstone of the session it belongs to;
  a tombstone was copied into the next session's folder too.

## 0.2.3 (versionCode 10)

### Crash-safe diagnostics

A logging and debugging system that keeps working when the app dies without
warning (native abort, GPU device lost, GPU hang, OS kill). It needs no PC,
adb or root.

- **Per-launch session folder**, `user://diagnostics/sessions/<time>-p<pid>/`:
  - `app.log` gets every engine print, `printerr`, warning, error and shader
    error, from any thread. Each line is flushed at once, so the last lines
    before an abort are on disk. Errors carry the GDScript backtrace;
    call-stack tracking is now on in release builds too.
  - `session.json`: app and engine version, device, renderer and adapter,
    and the effective graphics profile.
  - `state.json`: a heartbeat every 2 s, written atomically. It holds the
    context (screen, project, GPU work such as live render or export,
    running action), FPS and frame time, draw calls, VRAM, RSS, the last 40
    events and the latest errors.
  - `exit.json`: written only on a clean exit.
- **Event trail**: project new/open/close, every undoable edit, every
  sheet/modal opened, Graphics option changes, preference changes, GPU work
  begin/end, export start/finish/failure, model imports, renderer restarts,
  app background/foreground and memory warnings.
- **Stall watchdog**: a separate thread logs `STALL` with the context and
  the last events when the main loop stops for 4 s, and again at 15 s. On
  Android a GPU hang blocks the render thread, which is the main loop, so a
  hang now leaves a timestamped line saying what was running. Recovery is
  logged with the stall length; frames longer than 1.5 s are logged as
  hitches.
- **Next-launch post-mortem**: a session without `exit.json` is classified
  as `crash`, `hang` (the last heartbeat was a stall), `startup` (it died
  before the first heartbeat) or `background` (most likely closed by the OS
  or the user). On Android the new `ProdotDiagnostics.java` bridge adds:
  - `ApplicationExitInfo` for the dead pid (reason such as `CRASH_NATIVE`,
    `SIGNALED`, `LOW_MEMORY` or `ANR`, plus status, PSS and RSS);
  - the native-crash tombstone, saved raw and decoded to text (signal,
    abort message, crashing-thread backtrace with BuildIds, other threads,
    the process's last log lines);
  - ANR traces;
  - the app's own logcat (main, system and crash buffers), dumped off the
    main thread;
  - device info: SoC, RAM, Vulkan feature levels, thermal status and
    headroom, battery temperature. The thermal and memory state is also
    sampled every 10 s in the heartbeat.
- **Crash notice**: after a foreground crash or hang, the home screen says
  that the last session stopped unexpectedly and what was running. It
  offers **Export report**.
- **Settings → Diagnostics**: the running session, error, warning and stall
  counts, the previous session's outcome, a 12-session history, a live log
  with a level filter (All, Events, Warnings, Errors), and Export report /
  Copy summary / Clear history. The GPU crash diagnostics toggle is here
  too.
- **Report ZIP**: `report.txt` (build, profile, session history with
  outcomes, Android exit reasons, last lines, problems and events), the 5
  newest sessions with their post-mortems, the engine logs, a fresh logcat
  and device snapshot, and `graphics.json` / `settings.json`. On Android it
  is copied to `Documents/Prodot Studio/diagnostics`; on desktop the path is
  copied to the clipboard.
- **Safeguards**:
  - Consecutive identical lines collapse into a repeat count.
  - A warning or error repeated more than 200 times is counted, not
    written.
  - Info lines stop at 6 MB per session, warnings and errors at 12 MB.
  - Errors keep their own trail, so a warning flood cannot push them out of
    the report.
  - 12 sessions are kept. Diagnostics never throws, and re-entrant logging
    is dropped instead of recursing.
- Engine file logging (`user://logs/godot.log`) is now on for every
  platform as a second channel, and it also covers the lines printed before
  any script runs.

### Fixes

- The outliner's "no drop target" constant contained a NUL character, so
  every launch printed three `Unicode parsing error` lines.

## 0.2.2 (versionCode 9)

### Investigation: spot light crash in Forward+ live render (diagnostic build)

0.2.1 did not fix the crash. The new log (SDFGI, 0.2.1) shows what really
happens and why the earlier fixes missed:

- The Mali kernel driver reports `Iterator PROGRESS_TIMER timeout ...
  forward progress timeout (2621440000 cycles)`. A GPU job ran for about
  2.6 billion cycles without finishing: a shader that never ends or runs
  extremely long. Then Vulkan reports the device lost. It is not a memory
  fault and not a lack of RAM.
- GI is ruled out. In 0.2.0/0.2.1 the spot light is `BAKE_DISABLED`, and the
  engine only feeds `BAKE_DYNAMIC` lights to SDFGI. The SDFGI crash happened
  with the spot light already outside GI.
- The breadcrumbs that 0.2.0 and 0.2.1 relied on cannot name the hung pass.
  - Godot only writes them at the start of draw lists, never for compute.
  - Mali runs compute and graphics side by side, so later breadcrumbs are
    written while an earlier job is still running.
  - The 0.2.1 log never even shows the new light-cluster breadcrumb.
  - "Hung before the first shadow pass" was therefore a misreading.

This build adds exact GPU crash diagnostics instead of another guess.

- Engine patch `0008`:
  - Every compute list and every draw list now leaves a breadcrumb that
    reads like
    `COMPUTE @ SDFGI Update Dynamic Light [SdfgiDirectLightShaderRD:1]` or
    `OPAQUE_PASS|1 @ Render Opaque Pass [SceneForwardClusteredShaderRD:18]`:
    the original marker, the render pass label and the shaders bound in the
    list.
  - The device-lost log prints the last 24 lists the GPU reached and the
    lists that were sent but never reached.
  - Accurate breadcrumbs (a full GPU barrier before each list) can be turned
    on at run time, without a command-line flag. With them on, the last
    reached list is the one that hung.
- **Settings → Graphics → GPU crash diagnostics** (on by default) turns
  accurate breadcrumbs on. It costs some GPU speed; turn it off for normal
  use.
- When live render starts, the log now lists every scene light: type, shadow,
  GI bake mode, energy, size, range and spot angle/attenuation.
- If the crash no longer happens with diagnostics on, that is a result too.
  The barriers stop compute and graphics from overlapping, so the hang would
  depend on two jobs running at the same time.

## 0.2.1 (versionCode 8)

### Fixed (second attempt): crash with a spot light in a live Forward+ render

0.2.0 did not fix it. Two new device logs show the same GPU hang with SDFGI
**and** with VoxelGI. In the SDFGI run, 0.2.0 already kept the spot light out
of SDFGI and the SDFGI shader was patched, so GI was not the cause. In both
logs the GPU stopped after the previous frame had finished and before the
next frame's first shadow pass.

The editor's Preview mode draws no scene lights, so a spot light reaches the
GPU only in live render. One pass in that window runs for every light and
has a loop with no exit guarantee: Forward+ light clustering
(`cluster_render.glsl`). For each light it rasterizes a sphere (omni) or a
cone (spot) and groups the GPU threads of a cluster with a `while (true)` loop
around subgroup operations. On a driver that counts helper threads in that
loop it never ends. Cone triangles are long and thin, so they produce far
more helper threads than the sphere. This matches "only with a spot light"
and "never in the Mobile renderer", which has no light clustering.

- Engine patch `0007`:
  - Light clustering no longer uses the subgroup loop: each fragment writes
    its own bits. The result is the same, so the image does not change.
  - On Android/iOS a spot light is clustered with the same sphere as an omni
    light instead of the cone mesh. The scene shader still applies the exact
    cone, so the light looks the same.
  - The VoxelGI light march is capped at 2048 steps, and a light exactly on
    a voxel no longer produces a NaN direction.
  - The light clustering pass now leaves a GPU breadcrumb. If a hang still
    happens there, the log shows `DEBUG_PASS | User data: 193`.
  - Checked on a desktop Vulkan driver: the stock and patched engines render
    the same image pixel for pixel (spot, omni, both; VoxelGI and SDFGI), even
    with spheres forced on desktop. Vulkan validation reports nothing new.
- The app-side guard now covers VoxelGI as well: on Android/iOS Forward+, spot
  and area lights stay out of whichever GI is on (SDFGI or VoxelGI). With
  "Auto" GI, a phone uses VoxelGI, which 0.2.0 did not cover.

## 0.2.0 (versionCode 7)

### Fixed: crash with a spot light in a live Forward+ render

With the high-end switch on and a spot (or area) light in the scene, live
render froze and the app was closed. The device log showed a GPU hang, not a
memory fault: display fences timed out for about 4 seconds, the Mali driver
then reported `RESOURCE_EVICTION_TIMEOUT` and Vulkan reported the device lost.
The high-end profile ran SDFGI. Godot's SDFGI light pass skips a spot light
for voxels outside its cone with a `continue` inside a `switch`. Mali shader
compilers are known to mishandle that construct and can produce a loop that
never advances. Omni and directional lights never take that path, which
matches "no crash without a spot light".

- Engine patch `0006` rewrites the SDFGI light pass and the GPU-particle
  attractor/collider loops so that no `continue` sits inside a `switch`. It
  also caps the SDFGI shadow march at 1024 steps, so a bad ray can never spin
  forever. On a desktop Vulkan driver the patched engine renders the same
  image as before (spot, omni and both, with SDFGI on), and Vulkan validation
  reports nothing new.
- Second guard in the app: on Android/iOS Forward+ with SDFGI on, spot and
  area lights are kept out of SDFGI (`light_bake_mode = Disabled`). They still
  light the scene and cast shadows; only their indirect bounce in SDFGI is
  dropped. The cause could not be confirmed on the device itself, so this
  keeps the spot path out of SDFGI even if the shader fix is not enough.

### New: drag and drop in the scene tree to set parent and child

- Long-press an object in the scene tree and drag it onto another object to
  make it that object's child. With a mouse, just drag the row. A quick swipe
  still scrolls the list.
- While dragging, a **Drop here: top level (no parent)** strip appears above
  the list. Drop there, or on the empty area below the last row, to clear the
  parent.
- The object stays where it is in the world, its own children come with it,
  animation tracks follow the new path, and each drop is one undo step. The
  target row is outlined while you drag: accent when the drop is allowed, red
  when it is not (the object itself, or one of its own children). The list
  scrolls when you drag near its top or bottom edge, and the new parent opens
  so the child is visible.

### New: navigation joystick for the viewport and the camera view

- Off by default. Turn it on from the project menu (**Show joystick**), from
  **Settings → Editor → Navigation joystick**, or with the **Joystick** button
  next to **Exit camera** in the camera view. The choice is saved.
- In the editor view, the left stick walks the view on the ground plane
  (speed follows the zoom), the right stick turns the view in place, and the
  ▲/▼ buttons rise and sink. The sticks have a dead zone and a curve, so small
  movements are fine and the rim is full speed. Each stick tracks its own
  finger, so you can move and look at the same time.
- In the camera view the joystick flies the document camera itself, along its
  own view direction, and a one-finger drag looks around (turns the camera in
  place). Turning speed follows the lens, and roll is kept. Each flight is one
  undo step. Playback pauses while you fly, as it does for a gizmo drag. With
  the joystick off, the camera view stays exactly as before: drags do nothing.
- The joystick is drawn over the viewport, not into it, so stills, sequences
  and video exports never show it.

### Tests

- The overlapping-capture check in the gizmo suite assumed a capture takes a
  fixed number of frames. Since 0.1.9 a capture waits until pipeline compiles
  go quiet, so it failed with a real renderer (it passed headless). It now
  records the state at the moment the first capture reports done.
- New checks: engine patch 0006 and the spot/SDFGI guard (shell, graphics),
  the navigation joystick in the viewport and the camera view
  (object_visuals), and drag-to-parent in the outliner (hierarchy).

## 0.1.9 (versionCode 6)

0.1.8 stopped the Forward+ crash on the Pixel 9 (Mali-G715), including with
the high-end switch on. This release fixes the two problems found while
testing it.

### Fixed: the sun did not light the scene in Forward+ renders

Live render and every export frame showed the sky's sun disc but no direct
sunlight; in live render a single touch brought the light back.

Godot's Forward+ renderer draws a material with a generic "ubershader" while
the material's specialized pipeline compiles in the background, and switches
to the specialized pipeline on a later frame. A paused live render draws one
frame, and each export frame is a one-frame render, so those frames kept the
ubershader result. A touch makes the viewport render continuously, which is
why the light came back. On the Mali GPU the ubershader result had no
directional light. The same scene drawn with the ubershader forced on a
desktop Vulkan driver is lit correctly, so the Mali GPU driver is the likely
cause, but the exact driver behaviour could not be confirmed without the
device.

- Engine patch `0005` adds `rendering/shading/wait_for_specialized_pipelines`
  and the project turns it on: a Forward+ draw waits for its specialized
  pipeline instead of drawing with the ubershader (it still falls back to the
  ubershader if a compile fails). The first frame after a new material or
  setting can take longer while its pipeline compiles; Godot's pipeline cache
  keeps later launches fast.
- App-side safety net: after live render starts, and whenever the engine
  requests new pipelines, the viewport keeps re-rendering until no pipeline
  has been requested for 1.5 s (at most 8 s). Stills, camera captures and the
  first frame of every sequence or video export render the probe until the
  pipeline requests stop, then keep the next frame. This also lets effects
  that need a few frames to settle (VoxelGI) settle before the frame is kept;
  in the desktop check the first live-render frame and the settled frame
  differed by about 15% in mean brightness.

### Fixed: valid files rejected as the "wrong format" on Android

The Android file picker returns `content://` addresses. Many providers
(Downloads, Recent, Drive, Photos) name the file by an opaque id such as
`content://…/document/msf%3A1000012345`, with no extension, and every importer
checked the extension. The supplied `sky.hdr` (a valid Radiance RGBE file,
2048×1024) loads in Godot when it has a `.hdr` extension and fails without
one, which is exactly the reported error.

- New `src/core/file_sniff.gd` recognises files by their signature: HDR, EXR,
  PNG, JPEG, WebP, WAV, Ogg Vorbis/Theora, MP3, MP4/MOV, GLB, FBX, Blender,
  Godot resources, and text formats (Godot shader, glTF JSON, MaterialX,
  GLSL, OBJ). A binary signature beats a wrong extension (a PNG named `.jpg`
  imports as PNG); text formats still use the extension first.
- Sky HDRI, texture, audio, material/shader and video-reference imports use it.
  Files that a loader needs as a real path with the right extension
  (`Image.load_from_file`, audio streams, the MediaCodec frame extractor) are
  copied to `user://import_cache/` and the copy is removed afterwards. Audio no
  longer refuses `content://` addresses, and MP4/MOV references picked through
  the system picker reach the extractor as a real file.
- Imported files whose address is an opaque id are named after the import
  (a sky, a texture slot, "audio", "video") instead of `msf_1000012345`.

### Forward+ on Android

- `anti_aliasing/screen_space_roughness_limiter/enabled.mobile=false`: one
  less full-screen compute pass per frame on Android.

Verification: Godot 4.7.2 with all five engine patches was compiled and run
here (desktop Vulkan, software GPU) with the Android project settings, risk on,
GI on: live render, a sequence export and a still complete, with Vulkan
validation and GPU-assisted validation reporting only the barrier message the
official 4.7.2 binary also reports. A sun-light check renders the study scene
with the sun at its energy and at zero in live render, stills and sequence
frames and confirms the sun changes the image (settled live render: mean
brightness 0.184 with the sun, 0.081 without). All 29 test suites pass, run
one at a time; new checks cover file signatures, extensionless sky/texture/
audio imports, the patch, the project setting and the settle/warm-up code.
Nothing was run on a Mali device here, so the sun fix is confirmed only by
the mechanism and the desktop check; please report if a render still lacks
sunlight.

## 0.1.8 (versionCode 5)

### Forward+ on Mali: what the 0.1.7 crash log shows, and what changed

The 0.1.7 report included the kernel log of the GPU driver for four crashes.
Each one is the same fault:

```
mali: Unhandled Page fault in AS1 at VA 0x0000005FF54130C0
Reason: Memory is not mapped on the GPU
exception type 0xC3: TRANSLATION_FAULT at level 3
access type 0x2: READ
source id ... Shader core 2, Load/store cache
```

A shader *read* through the load/store unit (buffer, shared/local memory or
vertex data, not a filtered texture fetch) hit an address with no memory
behind it, at the same address in three separate launches. In the same report
the app ran with the high-end switch on (`risk=true voxel=true`, 1920x1080
export, 4096 shadow atlas), and Android's low-memory killer was again closing
other apps a moment before the fault. Validation on desktop (core, GPU-assisted
and synchronization) with the Android settings and the high-end profile finds
no out-of-bounds buffer access, so the faulting read only goes out of range
on Mali, or under Mali's memory conditions.

1. **Bounds-checked buffer access on Android (engine patch `0003`).** Godot
   leaves Vulkan `robustBufferAccess` off for speed. Without it an
   out-of-range uniform, storage, texel or vertex buffer read is undefined,
   and on Mali that is exactly this TRANSLATION_FAULT. Android builds now
   enable it, so such a read returns in-range data or zero instead of losing
   the device. Every Vulkan device supports the feature.
2. **Forward+ used far more GPU memory than needed.**
   - The reflection atlas kept room for Godot's default 64 reflection probes;
     the studio uses one. `reflection_count` is now 4: about 200 MB less in
     live render and in every export with the high-end switch on (the studio
     probe is only created with it).
   - Measured with the Android settings at 1920x1080, high-end on: live render
     406 MB → 205 MB, export 505 MB → 304 MB.
3. **Crash guard for rendering.** Live render and every capture/export now
   record that GPU work is running (persisted at once) and clear it when they
   finish, when the app is backgrounded or when it quits. If the next launch
   still finds it set, the previous launch died mid-render: on an Android/iOS
   Forward+ device with the high-end switch on, that switch is turned off
   (the same rule the switch already used for a launch that never reached the
   editor), and a notice says which render stopped.
4. **Better crash reports.**
   - Engine patch `0004` tags every Forward+ geometry pass (depth pre-pass,
     opaque, transparent, shadows, background sky) with a GPU breadcrumb, as
     the Mobile renderer already does. A device-lost log now names the pass;
     BUILD.md lists the codes.
   - The `Prodot render [...]` log line now also reports GPU memory in use.
5. **project.godot:** the 3D MSAA default was written under a misspelled key
   (`rendering/rendering/...`) and had no effect; fixed.

Verification: a Godot 4.7.2 build with all four engine patches was compiled
and run here (desktop Vulkan, software GPU) with the Android project settings,
risk switch on, GI on, full preset, 1920×1080: live render, a 3-frame
sequence export and a still all completed, with Vulkan core validation and
GPU-assisted validation enabled. The patched build no longer reports the
VoxelGI sampler error or the SSAO storage-format error; the only remaining
validation message (a read flag in a barrier's source access mask) is also
reported by the official 4.7.2 binary and has no effect on synchronization.
All 29 test suites pass. Nothing was run on a Mali device here.

## 0.1.7 (versionCode 4)

### Fixed: Forward+ still crashed on Mali (Pixel 9) in 0.1.6

0.1.6 removed two real problems (2× MSAA targets that Mali cannot allocate,
and the per-frame REALTIME sky), but the crash was reported again. A deeper
investigation ran the app's Android code paths (every `OS.get_name()` branch
forced to `"Android"`) on real Forward+/Vulkan with the Khronos validation
layer, then with GPU-assisted validation (out-of-bounds shader access) built
from the 1.4.321 SDK sources, and measured GPU memory per phase.

1. **Godot 4.7.2 engine bug, Forward+ only: VoxelGI read through a linear
   sampler.** With *Global illumination* on (the default *Balanced* preset),
   the app routed GI on Android Forward+ to VoxelGI (baked on project open).
   Godot's GI compute pass then binds the `R8G8_UINT` VoxelGI buffer with a
   **linear** sampler: the check that should pick the sampler-less shader
   variant is inverted (`gi.cpp`, `GI::process_gi`). Integer formats are never
   linear-filterable, so this is invalid Vulkan
   (`VUID-vkCmdDispatch-magFilter-04553`) on every frame of live render and of
   *Full* exports — 112 errors in one test run, 0 with GI off. Mali GPUs may
   fault on it; desktop GPUs tolerate it, which is why it went unnoticed.
   - Engine fix: `scripts/godot-patches/0001-voxelgi-uint-buffer-without-linear-sampler.patch`,
     applied by the new CI step `scripts/apply-godot-patches.sh` before the
     Android template is compiled (the build fails if it does not apply).
   - App fix (works even with an unpatched engine): on Android/iOS, Forward+
     uses VoxelGI only with the high-end switch on (`Gfx.uses_voxel_gi_for()`).
     The Mobile renderer never creates a VoxelGI node (it cannot render one).
2. **Godot 4.7.2 engine bug, Forward+ only: SSAO output written with the
   wrong storage format.** SSAO is on by default in Forward+. Its final
   interleave pass writes the `R8_UNORM` AO texture through an image declared
   `rgba8`; the Vulkan spec leaves such loads/stores undefined (reported by
   GPU-assisted validation on every SSAO frame).
   - Engine fix: `scripts/godot-patches/0002-ssao-interleave-r8-storage-format.patch`
     (declares the image `r8`; the output is identical).
3. **Forward+ MSAA in exports used hundreds of MB of unified memory.** Forward+
   has no on-tile MSAA: colour, depth, normal/roughness (and the VoxelGI
   buffer) are all stored per sample and resolved by compute. Measured on the
   test scene, a 1080p 4× still added ~180 MB of GPU memory; the device log
   shows Android's low-memory killer firing in the same 70 ms as the GPU
   fault. Forward+ on Android/iOS now never allocates MSAA targets: the live
   view and every capture use FXAA (`Gfx.msaa_mode_for()` / `uses_fxaa_for()`),
   and the Samples setting names what the backend really does
   (`Gfx.msaa_label()`). The Mobile renderer keeps real 4× in captures.
4. **Shadow-atlas churn.** Preview set the main viewport's positional shadow
   atlas to 0 and Real-Time Render/captures set it back, so every toggle (and
   every frame of an export without probe reuse) freed and reallocated shadow
   textures and framebuffers. The atlas now keeps its size; preview lights are
   still culled and cast no shadows.
5. **Sky radiance on phones** is 128 px instead of 256 px: a quarter of the
   work for every radiance update (sky draw + Forward+ compute filter chain).

Verification (desktop Vulkan, Android code paths forced, stock 4.7.2 engine):
with the 0.1.7 app changes the core validation layer reports no errors in live
render, fast / balanced / full sequence exports and a still capture;
synchronization validation reports no hazards; GPU-assisted validation finds
no out-of-bounds shader access. Its remaining reports are the SSAO format
issue fixed by patch `0002`, and one false positive on stride-0 default vertex
buffers, which Vulkan allows. The engine patches were checked to apply
cleanly to Godot 4.7.2 and are compiled by CI. They were not run on a Mali
device here.

Diagnostics: when live render or an export starts, the app now writes one line
to the device log with the effective profile (renderer, GPU, MSAA/FXAA, GI,
VoxelGI, shadows, viewport size). A future crash log shows exactly what ran.

Correction to the 0.1.6 notes: the REALTIME sky was expensive per-frame work,
not invalid Vulkan; it was not by itself a proven cause of the GPU fault.

## 0.1.6 (versionCode 3)

### Fixed: Forward+ crash (GPU fault / `VK_ERROR_DEVICE_LOST`) in live render and exports

Device log (Pixel 9, Mali-G715, Forward+): `Couldn't wait for Vulkan fence
(VkResult error -4)`, `VK_EXT_device_fault: GPU fault`, then `SIGTRAP` in the
render thread while `EditorView.capture_probe_frame()` was reading a frame.
It happened with every graphics option on Low/Off. Two independent invalid GPU
paths were found, both specific to Forward+ and present at every quality level:

1. **The studio sky ran in REALTIME mode.** The volumetric clouds added to
   `studio_sky.gdshader` read the `TIME` built-in. With a 256 px radiance map
   Godot then switches the sky to `PROCESS_MODE_REALTIME` (even with clouds
   off, because it checks whether the shader *uses* `TIME`, not whether the
   branch runs). On Forward+ that re-renders the radiance octmap and runs the
   compute octmap downsample/filter every frame (Mobile uses a raster path
   instead). The device log's breadcrumbs (`SKY_PASS` every frame) match it.
   - The shader no longer reads `TIME`; clouds use a `cloud_time` uniform that
     `EditorView` sets from the document clock. Cloud motion in renders is now
     deterministic and follows the timeline.
   - The sky's process mode is explicitly `PROCESS_MODE_INCREMENTAL`.
2. **MSAA 2× on GPUs without 2× support.** Vulkan only guarantees 1× and 4×
   samples; Mali exposes exactly 1×/4×. Godot silently creates a 2× target with
   one sample while Forward+ still records `vkCmdResolveImage` and runs the
   `sampler2DMS` resolve compute passes on it, which is invalid Vulkan
   (confirmed with the Vulkan validation layer: 102 invalid resolves + 306
   invalid multisample reads per 48-frame export, 0 after the fix). The app
   clamped Android MSAA to exactly 2× "for safety", so every export used it.
   - New `Gfx.msaa_mode_for()` is the only path to a viewport MSAA mode. On
     Android/iOS Vulkan backends 2× becomes FXAA in the live view and the
     guaranteed 4× in renders; 8× clamps to 4×. Settings label 2× as "FXAA"
     on those devices.

### Also fixed
- Preview/draft no longer flip the global soft-shadow quality, which is a
  scene-shader specialization constant: every preview ↔ render/capture switch
  used to invalidate every 3D pipeline and recompile them.
- SDFGI on phones is only used when the high-end risk switch is on (it was the
  known Mali clipmap crash path and a stored "SDFGI" choice could re-enable it).
- MP4 encoder (`ProdotVideoEncoder.java`):
  - streams encoded video straight into `MediaMuxer` instead of keeping every
    encoded frame in the Java heap (long or high-bitrate renders could run out
    of memory); audio is encoded first and interleaved by timestamp;
  - writes YUV through the codec's own `Image` planes (real row/pixel strides),
    so encoders with aligned strides no longer produce skewed/green video;
  - BT.709 limited-range conversion with 2×2 chroma averaging, and the stream is
    tagged BT.709 so players do not shift colours; no B-frames on API 29+;
  - resets the codec before each configure retry;
  - `isRunning()` lets GDScript refuse a second export while an earlier encode
    is still finishing instead of silently reporting the old run's result.
- Project saves: if replacing `project.json` fails, the old file is moved
  aside and restored instead of deleted; loading recovers a `.bak`/complete
  `.tmp` left by an interrupted save.
- Android 7–9: exports now request the shared-storage write permission when
  an export starts (MediaStore on Android 10+ never needs it). Before, files
  silently stayed in app-private storage.
- Android output-root fallback keeps the `Prodot Studio/rendered` layout.

### Tests
- `environment`: the sky shader may never read `TIME`/`POSITION`, uses
  `cloud_time`, and the sky process mode is incremental.
- `graphics`: MSAA mapping for Android/iOS × Forward+/Mobile, and no viewport
  assigns a raw `MSAA_MODES` entry.
