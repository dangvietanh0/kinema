# Product

<!-- impeccable:product-schema 1 -->

## Platform

android

## Users

Mobile and tablet 3D creators and animators using Android touchscreens (phones in landscape/portrait and tablets), who want a fast, uncluttered 3D studio like Prisma3D or Reconn 4D without desktop-style panel clutter or multi-step hotkey mazes.

## Product Purpose

Prodot Studio is a local, touch-first 3D creation, animation, physics simulation, and rendering studio built on Godot 4.7.2. Success means the 3D viewport commands 85–95% of the screen by default, tools adapt dynamically to the active task while keeping core gizmo/transform controls accessible, and secondary panels open and close cleanly on demand instead of crowding the canvas.

## Positioning

A pocket-sized 3D production studio combining Godot Forward+ rendering, keyframe + curve-graph animation, skeletal rigging, deterministic physics/particles/cloth, basic mesh modeling, and multi-layer compositing behind a calm, radically minimal touch interface.

## Operating Context

- Primary interaction is direct touch on Android phones and tablets (44–48 dp hit targets, 8 dp spacing, gesture-safe viewport), with responsive layout scaling (`compact`, `studio`, `desktop`) in `layout_math.gd`.
- Contextual workflows switch dynamically: Object/Scene manipulation, Modeling (Object/Vertex/Edge/Face), Rigging (Pose/Edit), Physics/Particles/Cloth, Graph/Ease editing, Materials, and Render/Compositing.
- Panels not needed continuously alongside the viewport (Outliner, Inspector, Add menu, Physics/Render/Settings sheets) act as toggleable drawers or menus rather than permanent screen-splitting columns.
- All projects and assets stay local on-device (JSON project format v5, GLB/glTF/OBJ/`models/`, PNG/ZIP/GIF/MP4 export).

## Capabilities and Constraints

- Built with Godot Engine 4.7.2-stable (GDScript + `.tscn` scenes + `Basalt` UI components + `Kit`/`Tokens` design tokens).
- Existing core subsystems (`document.gd`, `animation_system.gd`, `physics_system.gd`, `particle_system.gd`, `cloth_system.gd`, `editable_mesh.gd`, `rig_system.gd`, `material_system.gd`, `video_compositor.gd`, `glb_export.gd`) and project format v5 compatibility must be preserved.
- No network/cloud accounts, no telemetry, no emoji icons; vector SVG icons from `studio/assets/icons/` only.
- Existing UI contract tests (`shell`, `layout`, `feedback_chrome`, etc.) must be updated cleanly to verify the redesigned viewport-first interface alongside functional suites.

## Brand Commitments

- Name: Prodot Studio (launcher label: ProdotST).
- Visual tone: pure-black / near-black OLED-friendly monochrome chrome (`#000000` stage/BG, `#060606`–`#121212` surface ladder), restrained luminance hierarchy, semantic desaturated axis colors (`X/Y/Z`), single red `DANGER` token, IBM Plex Sans + IBM Plex Mono typography.

## Evidence on Hand

- Live codebase in `studio/` with 29 passing headless test suites prior to the UI redesign.
- Safe pre-redesign backup at `/root/kinema/.backups/kinema-feedback-integration-v2-pre-ui`.

## Product Principles

1. **Viewport first:** The 3D stage owns the screen; chrome recedes to slim floating edges and toggleable drawers.
2. **Contextual tools, shared core:** Keep core transform gizmos (Select, Move, Rotate, Scale) constant while swapping task-specific actions cleanly per mode/selection.
3. **Toggle, don't hoard:** Anything not needed in parallel with continuous viewport manipulation lives behind a clear open/close toggle button.
4. **Touch honesty:** Every interactive button keeps a >=44 dp hit target without overlapping safe areas or stealing viewport orbit gestures.
5. **Restrained precision:** Monochrome clarity and minimal text labels beat decorative chrome, gradients, or stacked borders.

## Accessibility & Inclusion

- 44–48 dp minimum touch targets across mobile/tablet layouts.
- 4.5:1+ text contrast and 3:1+ control boundary contrast on dark surfaces (`tokens.gd`).
- Reduced-motion compliance via `editor.reduce_motion` preference.
