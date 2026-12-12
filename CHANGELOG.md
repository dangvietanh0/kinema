# Changelog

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
