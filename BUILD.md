# Building Prodot Studio

Prodot Studio is packaged as a custom Godot 4.7.2 Android application. It does
**not** use a Godot export preset or a `.pck` file: the project is copied as raw
files into the APK's `assets/` directory and read directly by the template
runtime. The build is a normal Gradle build of Godot's Android app module with a
replacement manifest and resource overlay.

The guaranteed build path is GitHub Actions. Termux cannot build this APK.

---

## Pinned versions

| Component | Version |
| --- | --- |
| Godot source | `4.7.2-stable`, commit `ed1daf0bf001b61586d9930840f2f1394092c079` |
| JDK | 17 (Temurin) |
| Android compile/target SDK | 36 |
| Android build-tools | 36.1.0 |
| Android NDK | 29.0.14206865 |
| Gradle | 8.11.1 (wrapper in Godot source) |
| Android Gradle Plugin | 8.6.1 (from Godot source) |
| SCons | 4.8.1 |
| Python | 3.x |
| Package | `studio.prodot.app` |
| Version | `0.4.2` (code `21`) |
| ABI | `arm64-v8a` |

The workflow checks out the tag and then verifies the commit hash. If the tag is
moved or the clone is wrong, the build stops before compiling.

---

## CI build (recommended)

Workflow: [`.github/workflows/build.yml`](.github/workflows/build.yml)

Triggers:

- push to `main`;
- pull request;
- manual `workflow_dispatch`.

The job:

1. checks out this repository;
2. installs JDK 17;
3. installs Android SDK 36, build-tools 36.1.0, and NDK 29.0.14206865;
4. installs SCons 4.8.1 and ccache;
5. clones Godot at `4.7.2-stable` and verifies the pinned commit;
6. applies the Prodot engine fixes in `scripts/godot-patches/` with
   `scripts/apply-godot-patches.sh` (the build fails if one does not apply);
7. runs `scripts/stage-android.sh` against the Godot tree;
8. generates a throwaway debug keystore;
9. builds `:app:assembleStandardDebug` with native libraries;
10. copies, hashes, inspects, and uploads the APK.

Artifact name: `Prodot-Studio-0.4.2-arm64-debug`.

The artifact contains:

```
Prodot-Studio-0.4.2-arm64-debug.apk
Prodot-Studio-0.4.2-arm64-debug.apk.sha256
```

The workflow is a **debug** build. It is suitable for installation and testing,
not for Play Store submission.

---

## Local Linux build

You need a 64-bit Linux host, roughly 25 GB of free disk space, and enough RAM
for the native build. The Android native build is the slow part; the first run
can take tens of minutes.

### 1. Prerequisites

- Git
- JDK 17 (`JAVA_HOME` set, `java -version` reports 17)
- Android SDK with:
  - `platforms;android-36`
  - `build-tools;36.1.0`
  - `ndk;29.0.14206865`
- Python 3 with SCons 4.8.1 available as `scons`
- Optional but recommended: `ccache`
- `ANDROID_HOME` (or `ANDROID_SDK_ROOT`) pointing at the SDK

Example SDK installation:

```bash
yes | sdkmanager --licenses
sdkmanager --install \
  "platforms;android-36" \
  "build-tools;36.1.0" \
  "ndk;29.0.14206865"

# Use a venv on distributions with PEP 668 enabled.
python3 -m venv "$HOME/.local/scons-venv"
"$HOME/.local/scons-venv/bin/pip" install "scons==4.8.1"
export PATH="$HOME/.local/scons-venv/bin:$PATH"
```

### 2. Fetch the pinned engine

```bash
git clone --depth 1 --branch 4.7.2-stable \
  https://github.com/godotengine/godot.git godot
test "$(git -C godot rev-parse HEAD)" = \
  ed1daf0bf001b61586d9930840f2f1394092c079
```

Use a clean clone. The staging script replaces the app module's `assets/`
directory, so do not point it at a tree containing unrelated project assets.

### 3. Apply the engine fixes, then stage the project and Android overlay

From the Prodot Studio repository root:

```bash
bash scripts/apply-godot-patches.sh "$PWD/godot"
bash scripts/stage-android.sh "$PWD/godot"
```

`scripts/godot-patches/*.patch` are small, documented fixes to Godot 4.7.2
itself, found by running Prodot's Android code paths under the Vulkan
validation layer (including GPU-assisted validation):

- `0001`: Forward+ bound the R8G8_UINT VoxelGI buffer through a linear sampler
  (`VUID-vkCmdDispatch-magFilter-04553`), which is invalid Vulkan;
- `0002`: the SSAO interleave pass wrote its R8_UNORM result through an image
  declared `rgba8`, which the spec leaves undefined;
- `0003` (Android only): enables Vulkan `robustBufferAccess`, so an
  out-of-range uniform/storage/vertex buffer read returns in-range data or zero
  instead of faulting the GPU (Mali reports such reads as a TRANSLATION_FAULT
  and the device is lost);
- `0004`: tags every Forward+ geometry pass with a GPU breadcrumb (debug
  builds), so a device-lost log names the pass that was running. The
  breadcrumb's user data is the pass mode + 1 (1 color, 2 shadow, 3 omni
  shadow, 4 depth, 5 depth + normal/roughness, 6 the same + VoxelGI,
  7 depth + material, 8 SDF); `SKY_PASS | User data: 256` is the background
  sky draw, plain `SKY_PASS` the radiance update.
- `0005`: adds the project setting
  `rendering/shading/wait_for_specialized_pipelines` (Prodot turns it on).
  Forward+ normally draws with a generic "ubershader" while a material's
  specialized pipeline compiles in the background. A frame rendered once (a
  paused live render, every exported frame) then kept the ubershader result,
  and on Mali that result lost the directional (sun) light until more frames
  were rendered. With the setting on, a draw waits for its specialized
  pipeline; the ubershader is still used if that compile fails.
- `0006`: removes `continue` from inside `switch` statements in two compute
  shaders: the SDFGI light injection (`sdfgi_direct_light.glsl`) and GPU
  particle attractors/colliders (`particles.glsl`). The Mali shader compiler
  can turn that construct into a loop that never advances. In the SDFGI pass
  this hung the GPU (fence timeouts, then `RESOURCE_EVICTION_TIMEOUT` and
  device lost) as soon as a spot or area light was in a Forward+ scene with
  SDFGI on. The patch also bounds the SDFGI shadow march to 1024 steps. The
  output is unchanged: a desktop check gave the same image before and after.
- `0007`: removes unbounded GPU loops that a spot light reaches in Forward+.
  - Light clustering (`cluster_render.glsl`) no longer groups threads with a
    `while (true)` subgroup loop: each fragment ORs its own bits, which gives
    the same result.
  - On Android/iOS, spot lights are clustered with the omni sphere instead of
    the cone mesh (`cluster_builder_rd.h`). The scene shader still applies
    the cone.
  - The VoxelGI light march (`voxel_gi.glsl`) is capped at 2048 steps and
    skips zero-length light vectors.
  - The clustering draw list carries a breadcrumb (`DEBUG_PASS | User data:
    193`).
  - A desktop check gave pixel-identical images with VoxelGI and SDFGI.
- `0008`: GPU crash diagnostics.
  - Compute lists get breadcrumbs, which Godot only had for draw lists.
  - Every list's breadcrumb is replaced with an index into a table of
    readable texts: original marker, render pass label, shaders bound.
  - The device-lost log prints 24 reached lists plus the sent but unreached
    ones.
  - The project setting `debug/prodot/accurate_gpu_breadcrumbs`, read every
    frame, turns on accurate breadcrumbs (a full barrier before each list).
    The app sets it from *Settings → Graphics → GPU crash diagnostics*.
  - Only debug builds (the APK is a debug build) record breadcrumbs.
- `0009`: per-pass GPU timing in the log.
  - The project setting `debug/prodot/gpu_pass_timing`, read every frame,
    turns on Godot's GPU timestamps. The app sets it from the same *GPU
    crash diagnostics* toggle.
  - The first three frames, then slow frames (150 ms or more, at most about
    one a second), are logged as `Prodot GPU frame N: T ms;` with the twelve
    slowest passes. Pass names are prefixed with their viewport (`vp0:`).
  - Every 5 s, `Prodot GPU 5s:` gives the frame count, the average and
    maximum frame time, and the eight passes with the highest average.
  - `report.txt` keeps the last 24 of these lines in the GPU / crash
    section.
- `0010`: fixes a use-after-free in Godot's `_err_print_error_asap`, which
  prints the device-lost breadcrumbs. The function kept a pointer into a
  temporary UTF-8 copy of the message. After the first logger had run, later
  loggers (the app's diagnostics log) and error handlers could read freed
  memory, which showed up as garbled or missing breadcrumb lines.
- `0011`: bounds the SDFGI ray marches.
  - The specular reflection march in `gi.glsl` (surfaces with roughness
    below 0.2) was a `while (true)` loop that ended only on distance or
    opacity. A NaN ray position never ends it; on the Pixel 9 the GI compute
    dispatch then held every shader core until the Mali driver killed the
    context (`RESOURCE_EVICTION_TIMEOUT`, then device lost). It now stops
    after 2048 iterations or on a NaN/Inf position.
  - `process_gi` tested `normal.length() > 0.5`, which in GLSL is the
    component count (always 3); it now uses `length(normal)`, so a NaN normal
    is skipped.
  - The probe ray march in `sdfgi_integrate.glsl` is capped at 1024 steps.
  - A desktop check with a glossy floor gave pixel-identical images before
    and after (apart from the GPU particles, which differ between any two
    runs).
- `0012`: Forward+ isolation switches (diagnostic, default = stock).
  - `debug/prodot/pipeline_mode`, read every frame: `-1` follows Godot's own
    setting, `0` waits for specialized pipelines, `1` uses Godot's default,
    `2` draws with the ubershader only.
  - `user://prodot_boot.cfg` `[gpu] no_subgroups=true`, read when the
    renderer starts, compiles the Forward+ scene shader without the subgroup
    operations in its clustered light, decal and probe loops.
  - The app sets both from *Settings → Diagnostics → Forward+ isolation*.
- `0013`: light cluster bounds checks and cluster pass modes.
  - `cluster_render.glsl`, `cluster_store.glsl` and the Forward+ scene shader
    check every cluster-buffer index against the grid and the buffer length.
    Writes and reads outside the buffers are skipped.
  - `user://prodot_boot.cfg` `[gpu] cluster_pass`, read when the renderer
    starts: `0` = Godot's pass (4x MSAA, no attachments), `1` = single
    sample, no attachments, `2` = single sample with a real colour target.
    `no_cluster_guards=true` removes the bounds checks.
  - On desktop (lavapipe), all modes give pixel-identical images with a spot
    and an omni light, and the Vulkan validation layer reports no errors.
- `0014`: light clusters built on the CPU (`cluster_mode=3`, default on
  Android).
  - Replaces Godot's GPU light-cluster pass: the light-volume draw into a 4x
    MSAA pass without attachments (fragment-shader storage atomics) and the
    `cluster_store` compute pass. That pair runs only while an omni light,
    spot light, area light, decal or reflection probe is in view. It is the
    Forward+ work that matches the Mali hangs and godot#126079.
  - Each element's light-volume mesh bounds are moved to view space,
    clipped at the near plane and projected. Every cluster tile under that
    rectangle gets the element's bit and the depth slices it spans, in the
    layout `cluster_store` writes. The result reaches the GPU as a buffer
    upload. The scene shader is unchanged.
  - `user://prodot_boot.cfg` `[gpu] cluster_mode`: `3` = CPU, `0`/`1`/`2` =
    the GPU modes from `0013`. The old `cluster_pass` key is ignored. A
    missing key means CPU on Android and the stock pass elsewhere.
  - Checked on desktop (lavapipe) against the GPU pass, over every frame of
    scenes with spot (cone and wide) and omni lights, a light around the
    camera, a decal, a reflection probe, and a perspective and an orthogonal
    camera:
    - The CPU bits are always a superset of the GPU bits.
    - The final images are pixel-identical.
    - Hiding the lights mid-run leaves no stale entries.
    - The Vulkan validation layer reports no errors.
    - The only depth slices the CPU build leaves out are ones the GPU pass
      fills from MSAA attribute extrapolation, 100+ m past the light volume.
- `0015`: Forward+ scene-shader subgroups off on Mali and PowerVR.
  - The clustered decal, reflection-probe, omni, spot and area loops use
    `subgroupBroadcastFirst/Min/Max/Or` in the fragment shader. On a
    Mali-G715 these fault the GPU (Vulkan device lost) once a positional
    light is visible. A Godot 4.8 Forward+ build with them removed for Mali
    ran 56 lights (spot 5–89°, area, decals, probes) on that phone without
    a crash.
  - `user://prodot_boot.cfg` `[gpu] fragment_subgroups`: `0` = auto (off
    when the device or vendor name contains Mali, PowerVR or ImgTec), `1` =
    on, `2` = off. The older `no_subgroups` key is ignored.
  - When they are off, the shader does not enable the subgroup extensions.
  - Checked on desktop (lavapipe): pixel-identical images with subgroups on
    and off, and no validation errors.
  - The depth pre-pass stays as is. In 4.7.2 Forward+ the screen-space
    effects (SSAO and others) need it, so dropping it on tile-based GPUs, as
    the 4.8 build does, would cost picture quality here.
- `0016`: NaN/Inf guards in the Forward+ HDR path.
  - A highlight above the half-float range is stored as +Inf on GPUs that
    round to nearest (Mali). SSR (last-frame sample), the glow first pass
    and TAA history turn it into NaN and spread it frame after frame: black
    blots with white halos.
  - The scene shader outputs (both separate-specular targets), the SSR trace
    and resolve, TAA history and output, the glow first pass, the tonemap
    input and the sky output pass through `prodot_finite()`. NaN becomes 0,
    and the value is clamped to [0, 65000].
  - NaN is detected from `floatBitsToUint`, which survives no-NaN fast math.
  - Checked on lavapipe:
    - A forced +Inf emitter reproduced the device artefact without the
      patch. With the patch it renders like a GPU that rounds to 65504.
    - A forced NaN emitter stays a single black object and does not spread.
- `0017`: sized lights widen the specular lobe instead of flattening N.H.
  - Omni, spot and sun lights with a size pushed N.H to 1 inside the
    light's angular radius, which painted the GGX peak (up to 1e7 on a
    roughness 0.015 mirror) over the whole light disc. Highlights flared
    and the reflection probe blurred them over rough floors (white half
    floor with a cubemap-face edge).
  - Now alpha' = min(alpha + sin(theta)/2, 1) with N.H unclamped
    (Karis 2013 sphere lights), for the base layer and the clear coat. GGX
    only; diffuse wrap unchanged. Shared by Forward+ and Mobile; both
    checked on lavapipe.
- `0018`: SSR/SSIL source frame copied before the transparent pass.
  - Godot copied the previous frame for SSR/SSIL after the transparent
    pass, so gizmos, markers and no-depth-test overlays were reflected as
    if painted on the surface behind them.
  - The copy is now taken from the opaque image (sky included) right before
    the transparent pass, after an MSAA resolve; the later copy is skipped.
    Test: a no-depth-test red quad in front of a wall left 339 red pixels
    in a mirror floor's reflection on stock 4.7.2 and 0 with the patch.

Desktop drivers tolerate `0001`/`0002`; mobile drivers are not required to. The script is
idempotent and refuses to continue if a patch neither applies nor is already
present, so an APK is never built from an unpatched engine by accident.

The script verifies that the target looks like Godot 4.7.2-stable and writes
only inside `godot/platform/android/java/app`:

- replaces `src/main/assets/` with `project.godot`, `assets/`, and `src/`;
- copies `studio/android/app/res/` over the app's resource directory;
- replaces `src/main/AndroidManifest.xml` with the Prodot Studio manifest;
- verifies the staged entry scene, Inter font, themes, adaptive icon, and splash
  icon exist.

No C++ engine source is modified.

### 4. Create a debug keystore

The build uses Godot's custom debug-keystore properties. The key password must
match the store password because Godot's Gradle config supplies the store
password for both.

```bash
keytool -genkeypair \
  -keystore "$HOME/prodot-debug.keystore" \
  -storepass prodot-ci \
  -keypass prodot-ci \
  -alias prodot \
  -keyalg RSA \
  -keysize 2048 \
  -validity 10000 \
  -dname "CN=Prodot Studio CI, OU=Android, O=Prodot Studio, C=US"
```

### 5. Build

```bash
cd godot/platform/android/java

./gradlew --no-daemon :app:assembleStandardDebug \
  -PgenerateNativeLibs=true \
  -Pexport_package_name=studio.prodot.app \
  -Pexport_enabled_abis=arm64-v8a \
  -Pexport_version_code=21 \
  -Pexport_version_name=0.4.2 \
  -Pperform_signing=true \
  -Pperform_zipalign=true \
  -Pdebug_keystore_file="$HOME/prodot-debug.keystore" \
  -Pdebug_keystore_password=prodot-ci \
  -Pdebug_keystore_alias=prodot
```

Output:

```
godot/platform/android/java/app/build/outputs/apk/standard/debug/android_debug.apk
```

`-PgenerateNativeLibs=true` enables the SCons tasks; without it, Gradle expects
prebuilt native libraries. The upstream `selectedAbis` list is `arm64`, so the
native build produces arm64 only. `-Pexport_enabled_abis=arm64-v8a` keeps the
same ABI in the APK.

To use ccache, put it on `PATH` and pass the SCons launcher variables:

```bash
export CCACHE_DIR="$PWD/.ccache"
export CCACHE_MAXSIZE=2G
export SCONSFLAGS="c_compiler_launcher=ccache cpp_compiler_launcher=ccache"
```

The CI workflow sets these automatically and caches `.ccache`.

### 6. Verify the APK

```bash
"$ANDROID_HOME/build-tools/36.1.0/aapt" dump badging \
  android_debug.apk | head -20

"$ANDROID_HOME/build-tools/36.1.0/apksigner" verify --print-certs \
  android_debug.apk

unzip -l android_debug.apk | grep -E \
  'assets/project\.godot|assets/src/app/main\.tscn|assets/assets/fonts/Inter\.ttf|lib/arm64-v8a/libgodot_android\.so'
```

Expected package line:

```
package: name='studio.prodot.app' versionCode='21' versionName='0.4.2'
```

Install on a connected arm64 device:

```bash
adb install -r android_debug.apk
```

Grant no storage permission: imports and exports use the Android document
picker (SAF). The APK requests no internet permission.

---

## Headless project tests

A desktop Godot 4.7.2-stable build can run the project and the smoke test. An
ARM64 Linux build is used in the development environment; an x86_64 build works
the same way.

```bash
GODOT=/path/to/Godot_v4.7.2-stable_linux.x86_64

# Boot the app, then quit after a few frames.
"$GODOT" --headless --path studio --quit-after 3

# Run the regression test. It exits 0 on success.
"$GODOT" --headless --path studio res://tests/smoke.tscn
```

Successful output ends with:

```
SMOKE RESULT: PASS
```

The smoke test covers theme/font/icon loading, editor construction, primitives,
transform keys, key retiming, material color writes, gizmo accumulation,
undo/redo, save/load round trips, and project cleanup. It creates a temporary
project under `user://` and deletes it at the end.

Notes:

- Run the smoke test rather than per-script `--check-only`. Individual scripts
  reference the `Kit` and `Store` autoloads, which are not present under
  `--check-only`.
- The Android file picker, Vulkan/OpenGL fallback, safe-area insets, and touch
  gestures cannot be exercised headlessly. Those require device testing.
- The test writes to the Godot user directory. Ensure it is writable.

---

## Android overlay details

`studio/android/app` is a replacement overlay for Godot's template app:

| File | Purpose |
| --- | --- |
| `AndroidManifest.xml` | app identity, launcher alias, orientation, resizeability, no network permission |
| `res/values/strings.xml` | `ProdotST` launcher app label |
| `res/values/colors.xml` | app background, icon background, amber accent |
| `res/values/themes.xml` | splash theme and transparent system bars |
| `res/mipmap-*` | legacy and adaptive launcher icons |
| `res/mipmap-anydpi-v33/icon.xml` | Android 13 monochrome icon |
| `res/drawable-nodpi/prodot_splash.png` | 1152×1152 splash artwork |
| `java/studio/prodot/media/*.java` | JavaClassWrapper helpers: storage publishing, MediaCodec video, frame reading, and `ProdotDiagnostics` (exit reasons, tombstone decoding, logcat, device state) |

Godot's template app supplies the `GodotApp` activity in `com.godot.game`; the
application ID remains `studio.prodot.app`. The manifest uses a launcher
`activity-alias`, so the launcher entry remains stable even if the activity
class changes.

The app is `fullSensor`, resizeable, and uses a custom-drawn responsive layout.
The manifest declares no `INTERNET` permission. It targets API 36 and supports
API 24 and newer.

The renderer is Forward+/Vulkan with an OpenGL 3 fallback. The app's boot splash
is disabled in `project.godot` because Android's native splash handles startup.

---

## Why there is no `export_presets.cfg`

The Android app is built directly from Godot's Gradle app module. There is no
Godot editor export step, no PCK generation, and no import pass. `project.godot`
and the runtime files are placed under the APK's `assets/` directory, where the
template build reads them. This is deliberate: it keeps the build scriptable and
avoids depending on editor state.

Do not run a normal Godot "Export Project" workflow against this repository and
expect the same APK. The supported path is `scripts/stage-android.sh` followed
by the Gradle command above.

---

## Troubleshooting

**Investigating a crash on a device** — open the app again after the crash.
It shows "Prodot Studio closed unexpectedly"; choose **Export report**, or
use **Settings → Diagnostics → Export report** at any time. The ZIP is saved
to `Documents/Prodot Studio/diagnostics`. Start with `report.txt`, then read
`sessions/<id>/app.log`, `state.json` (what was running when the heartbeat
stopped), and `postmortem/` (Android exit reason, decoded `tombstone_*.txt`,
`logcat.txt`). With adb, the raw folder is
`/data/data/studio.prodot.app/files/diagnostics/` (`run-as` works on the
debug APK).

**`scons` not found** — install SCons 4.8.1 and ensure `scons` resolves on
`PATH`; Gradle invokes it directly. Restart the shell after changing `PATH`.

**Wrong Java version** — use JDK 17. Godot's Gradle config validates the Java
version, and AGP 8.6.1 is configured for Java 17.

**NDK/SDK missing** — confirm `ANDROID_HOME`, `platforms;android-36`,
`build-tools;36.1.0`, and `ndk;29.0.14206865`. The versions are pinned in
Godot's `app/config.gradle`.

**Native build runs out of disk** — clean old Godot build directories, remove
unused NDKs/system images, and build only arm64. The CI workflow limits the job
to one ABI for this reason.

**APK installs but shows a Godot error** — inspect logcat:

```bash
adb logcat -s godot:V Godot:V AndroidRuntime:E
```

Check that `assets/project.godot` and `assets/src/app/main.tscn` are present in
the APK and that the app has not been built from a stale `assets/` directory.

**Staging says a file is missing** — confirm the splash icon is at
`studio/android/app/res/drawable-nodpi/prodot_splash.png` and the adaptive icon at
`studio/android/app/res/mipmap-anydpi-v26/icon.xml`. Re-run the script from the
repository root.

**Touch scrolling or text entry misbehaves** — keep
`input_devices/pointing/emulate_mouse_from_touch=true` in `project.godot`.
Standard `ScrollContainer` and `LineEdit` controls depend on the synthesized
mouse events; custom viewport gestures ignore those events explicitly.

---

## Release status

There is no release signing configuration, no Play Store bundle, and no AAB
workflow. The CI artifact is an internally signed debug APK. Before distributing
the app, add a private release keystore, build `assembleStandardRelease`, test on
target devices, and complete the store listing and policy work separately.
