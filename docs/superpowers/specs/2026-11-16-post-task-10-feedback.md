# Post-Task-10 UI feedback — 2026-11-16

**Date:** 2026-11-16
**Base commit:** `4013eb5` (`fix(timeline): sync the delete action with the sheet selection`)
**Status:** binding after user approval 2026-11-16
**Source:** `/storage/emulated/0/kinema-version/feedbackT10.txt`
**Screenshots:** `/storage/emulated/0/kinema-version/images/`
**Applies to:** `docs/superpowers/plans/2026-11-10-kinema-ui-rebuild.md`

This file is the durable record of the feedback after reviewing the Task 10
build. It is a decision document, not a menu of options. The implementation
plan Tasks 11–19 must follow it; a later change to a ruling needs a new dated
spec, not a silent reinterpretation.

## Verbatim feedback

The source file has four physical lines. They are reproduced exactly, including
the blank second line and the original spelling. The source's single terminal
space at the end of line 1 is omitted because it is invisible and would trip
whitespace checks; no word or punctuation is changed.

```text
tôi đã kiểm tra phiên bản sau task 10 implement. có khá nhiều vấn đề mới xuất hiện và một số vấn đề cũ. đầu tiên, ở thanh có nút play, nút assign graph, nút thêm keyframes: vấn đề: chiếm không gian cho một số thông tin và công cụ nhỏ. (khắc phục: thêm một số công cụ cần thiết lại thanh panel đó, như dùng một option box chuyển đổi giữa position, rotation và scale, nút xoá keyframes, nút tua trước và sau. ở phần timeline, chỗ hiện thị keyframes đã đặt và chỗ hiện thị transform (như position trong ảnh), chiếm khá nhiều chiều cao UI không cần thiết, cuộn timeline ngang chưa rõ ràng và một số vấn đề về kéo dài độ dài video. timeline lại nằm đè lên scene (không thể thao tác scene và timeline cùng lúc). thanh công cụ phía trên chưa thể cuộn ngang, một số cái bị che lấp và một số nút bị vừa trắng vừa đen như trong một số ảnh (lưu ý khác: UI hiện tại có rất nhiều vấn đề về cuộn màn hình, panels). đã lưu graph trong graph editor mà chưa thể gán trong timeline. một số nút bấm ở thanh công cụ ấn một lần (để tắt) nhưng vẫn sáng (sáng dạng xám, khá xâu) cho đến khi bấm vào một khu vực khác. nút expand và collapse timeline cần để ở phía bên trái. xoá 2 nút nổi ở scene (realtime render và fps), đặt realtime render lên thanh công cụ, fps chỉ là text nhỏ ở góc hay ở đâu đó không chiếm diện tích. cần có thể điều chỉnh, edit graph trong graph editor chuyên sâu hơn, cũng cho phép điều chỉnh lại các graph mẫu, lên và xuống độ cao graph. thu hẹp lại chiều dài của scene tree (hoặc cho phép tự điều chỉnh). các đường kẻ biểu thị hướng đèn, vùng ánh sáng và hướng chiếu của camera trông khá 2.5D, thiếu chuyên nghiệp. hãy làm giống blender.

đừng bỏ sót vấn đề nào tôi đã nêu.
ảnh tại '/storage/emulated/0/kinema-version/images/'
```

## English gloss

The gloss is for execution clarity only. The Vietnamese block above is the
authoritative wording.

> I checked the build after the Task 10 implementation. Quite a few new problems
> have appeared and some old ones remain. First, in the bar with the play
> button, the assign graph button, and the add-keyframes button: the problem is
> that it takes space away from some small information and tools. (Fix: add
> some necessary tools back to that panel, such as an option box to switch
> between position, rotation, and scale, a delete-keyframes button, and previous
> and next scrub buttons. In the timeline, the place showing placed keyframes
> and the place showing the transform (like position in the image) take up a
> lot of unnecessary UI height; horizontal timeline scrolling is still unclear;
> and there are some problems with extending the video length. The timeline
> again sits on top of the scene (I cannot operate the scene and the timeline at
> the same time). The top toolbar still cannot scroll horizontally, some items
> are covered, and some buttons are both white and black as in some images
> (another note: the current UI has many problems with screen scrolling and
> panels). A graph saved in the graph editor still cannot be assigned in the
> timeline. Some buttons in the toolbar are tapped once (to turn them off) but
> stay lit (a gray glow, quite ugly) until I tap another area. The expand and
> collapse timeline buttons need to be on the left. Remove the two floating
> buttons in Scene (realtime render and FPS); put realtime render on the
> toolbar, and make FPS just small text in a corner or somewhere that takes no
> area. I need to be able to adjust and edit graphs more deeply in the graph
> editor, also allow the preset graphs to be adjusted again, and move the graph
> height up and down. Narrow the scene tree width (or allow it to be adjusted).
> The lines showing light direction, light area, and camera projection direction
> look quite 2.5D and unprofessional. Make them like Blender.
>
> Do not omit any issue I have raised.
> Images are at `/storage/emulated/0/kinema-version/images/`.

## What the screenshots show

- `scene-timelineT10.jpg`: the Scene timeline has a tall keyframe region, a
  separate `Cube · Position` transform row, and a transport whose controls are
  spread across the row; the light direction/area and camera frustum helpers are
  thin flat lines. The realtime-render and FPS controls float over the stage.
- `scene-workspaceT10.jpg`: the top tool strip is clipped at the right edge and
  cannot be reached by scrolling. Several active tabs/buttons paint a bright
  fill with black glyphs; the tool hover state leaves a gray cell.
- `assigngraphT10.jpg`: the Assign graph drawer opens empty even though a graph
  was saved in the Graph Editor.
- `grapheditorT10.jpg`: the Saved Graphs cards expose `Select` only, the graph
  canvas has no height splitter, and the preset rail is clipped with no visible
  way to reach the remaining presets.

## Findings F1–F12

These are the user's issues, numbered. A finding can contain more than one
sentence when the user stated them as one defect; no clause is dropped. The
`Owner` column names the workstream that closes it; `F8` has two independent
clauses because the scene tree is a different code seam from the scroll audit.

| ID | What the user saw | Binding ruling | Acceptance | Owner |
|---|---|---|---|---|
| F1 | The transport row wastes space on small tools and lacks the tools the user needs: a Position/Rotation/Scale option box, delete keyframes, and previous/next scrub. | Rebuild the Scene timeline transport as one 44 dp row in the exact order chevron, play/pause, skip-to-start, time, P/R/S option box, add key, delete key, previous segment, next segment, Assign. Remove channel switching, delete, and previous/next from the Scene top strip. | `Timeline.transport_action_ids()` equals the ordered list above; the option box changes the visible/edited channel without changing the object; delete is enabled only with a selected key; previous/next enable on real adjacent segments; no duplicate IDs in the Scene `ContextBar`. | A |
| F2 | The keyframe area and the transform display row (`Cube · Position`) consume too much UI height. | Expanded timeline default band is 120 dp. Ruler is 28 dp, the single channel row is 32 dp visual / 44 dp hit, transport is 44 dp, and the horizontal scrollbar is 8 dp track / 44 dp hit. There is no object/channel information row. The duration row is a transient 44 dp row, not permanent chrome. Collapsed timeline is a 44 dp shell. | At the default window the expanded band is 120 dp and contains transport 44 + ruler 28 + row 32 + scrollbar 8 + 8 dp separations without clipping; exactly one channel row renders; no `Cube · Position` row exists; opening duration adds one 44 dp row; collapsing returns 44 dp. | A |
| F3 | Horizontal timeline scrolling is unclear. | The timeline always shows a real horizontal scrollbar when content overflows: 8 dp visible track, 44 dp grab area, thumb at least 44 dp. Dragging blank timeline body pans; dragging the ruler scrubs; a two-finger horizontal drag pans without moving the playhead. No hidden or auto-vanishing scroll affordance. | With a duration wider than the viewport, the scrollbar is visible, its track is 8 dp and its hit rect 44 dp; dragging the thumb changes `viewport_start()`; dragging the ruler changes the playhead only; at full-duration fit no scrollbar is shown. | A |
| F4 | Extending the video length is unclear and unreliable. | The duration row is 44 dp with a real scrub control plus a typed field. Every committed change is exactly one undo entry. Scrub preview never writes history per frame. A shrink that would delete keys asks for confirmation; cancel leaves the document untouched; confirm applies duration and key deletion in the same undo entry. Range is 0.25–3600 s. | Three scrub updates followed by one release produce one history entry; typing a value and committing produces one; a shrink with keys emits the confirmation and does not mutate; cancel restores the prior field; confirm produces one undo that restores both duration and deleted keys; a no-change commit records nothing. | A |
| F5 | The timeline sits on top of the scene, so the scene and timeline cannot be used at the same time. The expand/collapse control belongs on the left. | The Scene timeline is always docked at every window height. The viewport body shrinks by the band height; no scrim, drawer, or overlay path survives. Expanded band drag range is 120 dp to 35% of the body height, persisted as `ui.timeline.band_height`; collapsed shell is 44 dp. The expand chevron is the leftmost control in both the collapsed shell and the expanded transport. | At 915 × 412, 600 × 960, and 360 × 640, no scrim exists and a stage tap above the band still selects; band height is clamped 120–35%; the band drag handle resizes and persists; collapsed returns 44 dp; the first child of the expanded transport and of the collapsed shell is the expand/collapse button. | A |
| F6 | The top toolbar cannot scroll horizontally and some tools are clipped. | The merged top row is a real horizontal touch scroller: drag anywhere on the strip, edge arrow buttons when overflow exists, and an 8 dp track / 44 dp hit scrollbar. Every action is reachable; `More` must not hide actions in the Scene row. No clipped 44 dp target at any width. | With more actions than fit, `tool_host.scroll_horizontal` changes on a simulated touch drag; left/right arrows appear only on the relevant side and page the strip; the scrollbar track/hit match 8/44; every action button's rect is reachable at some scroll offset; `more` is not visible; at 360 dp no target is clipped. | B |
| F7 | Some buttons are both white and black; a toolbar toggle tapped off stays gray-lit until another area is tapped. | Active is `SURFACE_ACTIVE` fill plus a 2 dp `FOCUS_BRIGHT` bottom underline; glyphs stay `TEXT`/`FOCUS_BRIGHT`, never black on white. `hover_pressed` equals the active fill. Touch devices do not keep hover after release; hover is desktop-only. Every button uses `focus_mode = NONE`. | `set_action_active(true)` produces `SURFACE_ACTIVE` + 2 dp `FOCUS_BRIGHT` underline and no `Color(0,0,0)` glyph override; `hover_pressed` equals active; in touch mode `hover` equals `normal`, and toggling off leaves no `SURFACE_HOVER` cell; desktop mode still has a hover fill; all ContextBar buttons report `FOCUS_NONE`; timeline mode tabs use the same fill/underline and never white-on-black. | A (timeline tabs), B (chrome) |
| F8 | The current UI has many screen-scrolling and panel problems; the Scene tree is too wide and cannot be adjusted. | **F8a:** every scroll surface goes through one `Kit` helper with touch drag, an 8 dp track and 44 dp grab, direction locking, and reachable last content. **F8b:** the Scene tree column defaults to 240 dp, drags between 180 dp and 40% of the body width, and persists as `ui.scene.column_width`; collapsing still releases the full width. | Recursive scan finds every `ScrollContainer` configured by the helper; a simulated drag scrolls each; the last child is fully reachable with 8 dp bottom padding. Tree: 240 default, 180 min, 40% max, drag + persist + restore; hidden tree width is 0. | F (F8a), B (F8b) |
| F9 | A graph saved in the Graph Editor cannot be assigned in the timeline; the Assign drawer is empty. | Assign resolves a target in this order: the current selected span, then the segment under the playhead, then the nearest segment to the playhead (earliest start wins ties). The picker always lists every saved graph, shows the `Assign graph` header and a real empty state, and applies to the captured resolved target. It is enabled only when at least one saved graph exists and a target resolves. One apply is one undo. | Save a graph, put the playhead inside a segment without selecting it: Assign is enabled, the picker card count equals the library count, tapping applies the real shape, and one undo restores it. Selected span wins over playhead; nearest fallback is deterministic; no graphs or no target gives the exact disabled reason; empty picker shows `Assign graph` + `No saved graphs`; save/load preserves the result; Back/scrim closes without mutation. | C |
| F10 | Two floating Scene buttons (realtime render and FPS) waste stage space; realtime render belongs on the toolbar and FPS should be tiny text. | Delete the HUD FPS button and quick-render button and their `performance_requested` / `quick_render_requested` signals. Add a realtime-render toggle to the Scene toolbar (`clapperboard`, active state tied to render mode). FPS is an 11 sp IBM Plex Mono label at the top-right with no background or hit target, updated at 4 Hz, hidden in render mode, look-through, and when `editor.show_fps`/overlay is off. The detailed performance overlay stays reachable from the project menu. | No `_fps_chip`/`_quick_render_button` nodes exist; the label has mono 11 sp, no panel style, no click handler, sits within the top-right 8 dp margin; it updates at most every 0.25 s; it hides for render, look-through, and `show_fps=false`; the toolbar toggle enters/exits render mode and reads active while rendering. | B |
| F11 | The Graph Editor is not deep enough: graphs and presets cannot really be adjusted, the graph height cannot be moved, and the preset rail is clipped. | Add a graph/strip splitter with a 44 dp hit line, canvas minimum 160 dp, strip minimum 44 dp, persisted as `ui.graph.canvas_height`. The canvas supports pinch zoom, two-finger pan, a visible reset, 22 dp handle/key hit radius, and real handle/key drags with one undo per release. Saved graph cards expose `Edit`; editing applies the graph to a resolved real segment, then offers `Update` (same record/id/name) and `Save As` (new record). Preset chips stay enabled after apply; cubic presets expose handles, generated families expose their baked keys in Value; nothing silently converts a family into a fake cubic. | Splitter drags and persists 160/44 boundaries; pinch/pan/reset change the view without document mutation; handle drag previews and commits one undo; `Edit` is disabled without a target with a real reason; `Update` preserves id/name and is one undo; `Save As` creates one new record in one undo; all presets remain reachable and editable after apply; save/load preserves the edited library. | D |
| F12 | The light-direction, light-area, and camera-projection lines look 2.5D and unprofessional; make them like Blender. | Replace the flat helpers with projected 3D helper geometry: camera body + complete frustum + near-plane rectangle + local axis + target cross; directional sun disk + spokes + direction shaft/arrow + dashed axis/ground line; omni range sphere from three great circles + center/radius spokes. Draw a 3 dp dark underlay and a 1.2 dp bright line; selected helpers use `FOCUS_BRIGHT`, others `TIME`. Hide all helpers in render mode and look-through. Do not add spot/area light types or fake helpers for data the document does not have. | Camera helper segment count/geometry proves near rectangle and target cross are present and between lens and far plane; sun helper has a disk, spokes, shaft, arrowhead, and dashed segments; omni helper has three orthogonal great circles at the real `light_range`; selected color differs; helpers are absent in render/look-through; the add-light sheet still offers only directional and omni. | E |

## Binding rulings

**R1 — The Scene timeline is docked, always.** The short-window drawer,
`DrawerScrim`, and scrim input path are removed. The viewport body is laid out
above the band at every height. The only two states are a 44 dp collapsed shell
and an expanded docked band. No workspace switch may turn the timeline into an
overlay.

**R2 — The timeline has one compact geometry.** Expanded default 120 dp; drag
range 120 dp to 35% of the body; persisted `ui.timeline.band_height`; collapsed
44 dp. Ruler 28 dp; one visible channel row 32 dp visual / 44 dp hit; transport
44 dp; horizontal scrollbar 8 dp track / 44 dp hit. The duration row is a
transient 44 dp row. The object/channel identity row and the per-channel control
rows are removed from Scene.

**R3 — The transport owns the missing tools.** Exact order: chevron, play/pause,
skip-to-start, time, P/R/S option box, add key, delete key, previous segment,
next segment, Assign. The chevron is first. The P/R/S box switches Position,
Rotation, Scale. The other controls keep their real enabled reasons. The Scene
top strip no longer carries channel switching, delete, previous, or next.

**R4 — Duration is transactional.** The 44 dp duration row has a scrub control
and a typed field. Scrub changes only a preview; release commits once. A typed
commit is once. `Document.begin_edit` / `end_edit` wraps exactly one commit.
A shrink that would delete keys asks first; cancel mutates nothing; confirm
deletes keys and changes duration in the same undo. A no-op records nothing.

**R5 — Toolbar overflow is a scroll, not a popup.** The merged top row uses a
real horizontal `ScrollContainer` with touch drag, edge arrows, and an 8 dp/44 dp
scrollbar. `ContextBar` never replaces Scene actions with `More`. Every action
is reachable by scrolling. The row keeps the 1 px workspace/tool divider.

**R6 — Active is a fill plus an underline, never an inverted button.** Active
buttons use `SURFACE_ACTIVE` and a 2 dp `FOCUS_BRIGHT` bottom border. Glyphs and
labels stay light. `hover_pressed` equals the active fill. Touch hover is
suppressed; desktop may hover. Every toolbar button is `FOCUS_NONE`. This one
style applies to workspace segments, context tools, and timeline mode tabs.

**R7 — Assignment resolves a real target.** `Editor.resolve_assign_target()`
returns the selected span, else the playhead segment, else the nearest segment,
else a reason. The picker captures that target when it opens. The picker lists
all saved graphs with an `Assign graph` header and an empty state, independent
of the selected span. Assign is enabled only when the library is non-empty and a
target resolves. Applying uses the existing `Document.apply_curve_graph` path
and one undo. No second history wrapper.

**R8 — Render and FPS leave the stage.** The HUD buttons and their signals are
deleted. The toolbar gets a realtime-render toggle. FPS is a passive 11 sp mono
label at the top-right, sampled at 4 Hz, with no background or hit target,
hidden in render/look-through and when the preference is off. The performance
overlay remains in the project menu.

**R9 — The Graph Editor becomes resizable and editable.** The splitter persists
`ui.graph.canvas_height`, with a 160 dp canvas floor and 44 dp strip floor. The
canvas supports pinch zoom, two-finger pan, reset, and 22 dp hit radii. Saved
cards use `Edit`, then `Update`/`Save As`; editing always starts from a real
segment so no curve is fabricated. Every preset remains usable after apply;
cubic presets expose handles, generated families expose their baked keys in
Value. A family is never silently rewritten as a cubic approximation:
`Update`/`Save As` refuse a generated family with the existing baked-save
reason while its baked keys remain editable.

**R10 — The Scene tree column is adjustable.** Default 240 dp; drag 180 dp to
40% of the body; persist `ui.scene.column_width`; a hidden tree releases the
whole width; restoring reuses the stored width clamped to the current body.

**R11 — Viewport helpers are 3D, not screen doodles.** Camera, sun, and omni
helpers are built from projected 3D points. Camera: body/frustum/near
rectangle/axis/target cross. Sun: disk/spokes/shaft/arrow/dashed line. Omni:
range sphere from three great circles plus center/radius spokes. Dark underlay,
bright line, selected highlight. Hidden in render and look-through. No new
light types and no fake spot/area geometry.

**R12 — Scrolling has one implementation.** Every scroll surface calls one Kit
helper. Touch drag, 8 dp track, 44 dp grab, direction locking, and reachable
content are the helper's contract. Panels may not hand-roll a second scroll
implementation.

## Cross-cutting constraints

- Touch-first Android 15–17; landscape priority. Every interactive target is at
  least 44 dp. Visual rows may be 32 dp when their hit rect is 44 dp.
- Use the existing tokens: pure black `#000000`, surfaces `#060606` / `#0C0C0C` /
  `#121212`, active `#333333`, hover `#1E1E1E`, text `#EBEBEB`, muted `#A6A6A6`,
  dim `#858585`, focus `#EDEDED`, bright `#FFFFFF`. No new palette, no colored
  chrome, no red outside destructive/error.
- IBM Plex Sans for labels, IBM Plex Mono for numerals. The FPS readout is the
  only new numeral label and stays 11 sp.
- Every document mutation is exactly one `begin_edit` / `end_edit` pair. Scrub,
  hover, drag preview, resize, and scroll never write history. A refused action
  writes nothing.
- One Timeline instance and one SegmentGraph instance keep being reparented;
  do not rebuild them per workspace.
- Persist only these new keys: `ui.timeline.band_height`,
  `ui.scene.column_width`, `ui.graph.canvas_height`. Existing keys keep their
  names (`ui.timeline.channel`, `ui.graph_library_expanded`,
  `editor.show_fps`, `performance.overlay`).
- No new autoloads. No new dependencies. No graph schema change. No new light
  types. No CI/version change before Task 19.
- Every signal connection stays code-side and guarded with `is_connected`.
- No existing assertion is deleted without an equal-or-stronger replacement in
  the same workstream. Existing behavior not named here is not up for
  reinterpretation.
- The Scene stage keeps its 480 × 160 dp floor whenever the window can provide
  it. Docking may reduce the stage to that floor but may never cover it.
- The only work allowed on the `feedback/spec` branch is this spec and the plan
  amendment. All code, tests, scenes, assets, and gate changes belong to the
  workstream branches.

## Workstreams

| WS | Task | Branch | Worktree | Owned files (sections named where shared) | Depends on | Merge |
|---|---|---|---|---|---|---|
| C | 11 — Assign saved graphs to the resolved target | `feedback/assign` | `/root/kinema/.worktrees/kinema-feedback-assign` | `studio/src/app/editor.gd` (assign resolver/picker only), `studio/src/ui/scenes/saved_graphs_panel.gd` (empty state, card Apply label), `studio/src/ui/timeline.gd` (assign resolver hook only), `studio/tests/feedback_assign.gd/.tscn`, and the assign-state assertions in `studio/tests/graph.gd` | base `4013eb5` | 1 |
| A | 12 — Dock and compact the timeline and transport | `feedback/timeline` | `/root/kinema/.worktrees/kinema-feedback-timeline` | `studio/src/app/scene_workspace.gd/.tscn` (dock/band/scrim removal), `studio/src/ui/timeline.gd` (transport/metrics/duration/scrollbar/tab style), `studio/src/ui/components/transport_bar.gd`, `studio/src/ui/scenes/transport_bar.tscn` (left chevron), `studio/src/app/editor.gd` (timeline mount and context-action removal), `studio/tests/feedback_timeline.gd/.tscn`, `studio/tests/shell.gd` (SCENE_TOOLS), and the band assertions in `graph.gd`/`timeline_workspace.gd`/`layout.gd`/`smoke.gd` | C merged | 2 |
| B | 13 — Scroll the toolbar, restyle states, move HUD, resize the tree | `feedback/chrome` | `/root/kinema/.worktrees/kinema-feedback-chrome` | `studio/src/ui/components/workspace_bar.gd`, `studio/src/ui/scenes/workspace_bar.tscn`, `studio/src/ui/components/context_bar.gd`, `studio/src/ui/scenes/context_bar.tscn`, `studio/basalt_ui/controls/bs_segmented.gd` (selected/hover properties only), `studio/src/ui/kit.gd` (scrollbar style only), `studio/src/viewport/editor_view.gd` (HUD/FPS only), `studio/src/app/editor.gd` (render action/FPS/tree wiring), `studio/src/app/scene_workspace.gd/.tscn` (right-column splitter only), `studio/tests/feedback_chrome.gd/.tscn`, and the tree/HUD assertions in `shell.gd`/`layout.gd`/`smoke.gd`/`capture.gd` | A merged | 3 |
| D | 14 — Deepen the Graph Editor | `feedback/graph` | `/root/kinema/.worktrees/kinema-feedback-graph` | `studio/src/ui/segment_graph.gd`, `studio/src/app/graph_workspace.gd/.tscn`, `studio/src/ui/scenes/saved_graphs_panel.gd` (cards and edit bar), `studio/src/app/editor.gd` (edit/update flow), `studio/src/core/document.gd` (update API), `studio/src/core/animation_system.gd` (replace API), `studio/tests/feedback_graph.gd/.tscn`, and the card/action assertions in `graph_library.gd`/`graph.gd` | A + C merged | 4 |
| E | 15 — Blender-style camera and light helpers | `feedback/gizmos` | `/root/kinema/.worktrees/kinema-feedback-gizmos` | `studio/src/viewport/editor_view.gd` (helper geometry/drawing only), `studio/tests/feedback_gizmos.gd/.tscn`, `studio/tests/object_visuals.gd` | B merged | 5 |
| F | 16 — One scroll implementation across the UI | `feedback/scroll` | `/root/kinema/.worktrees/kinema-feedback-scroll` | `studio/src/ui/kit.gd` (scroll helper), every scroll call site named in Task 16, `studio/tests/feedback_scroll.gd/.tscn`, `studio/tests/smoke.gd` | A + B + D merged | 6 |

Merge order is **C → A → B → D → E → F** into `feedback/integration`
(`/root/kinema/.worktrees/kinema-feedback-integration`). Do not merge to
`feat/professional-rebuild` or `main` before Task 19 passes.

### Conflict policy

1. Every branch starts at `4013eb5` plus the docs commit; the integration branch
   starts there too. Each merge is `--no-ff` and runs the full gate.
2. Shared integration files are `editor.gd`, `scene_workspace.gd/.tscn`,
   `saved_graphs_panel.gd`, `editor_view.gd`, `timeline.gd`, and `kit.gd`
   (Task 13 owns the scrollbar style section; Task 16 owns the scroll helper).
   A workstream edits only the section named in the workstream table. It does
   not move, rename, or reformat another section.
3. The earlier merge owns the shared section's shape. A later branch rebases
   onto the integration head, preserves the earlier edit, and adapts its own
   code. It never reverts another workstream to make a test pass.
4. Each workstream owns its new `feedback_*.gd/.tscn` suite. Existing suites are
   integration-owned; a branch may update an assertion its own change
   invalidates, but may not delete one.
5. If a conflict cannot be resolved without changing another workstream's
   contract, stop and report the exact file, hunk, and failing test. The
   integrator resolves it on `feedback/integration` with a test and a separate
   commit.
6. After each merge run the full gate, not just the merged workstream's suite. A
   red gate blocks the next merge.
7. The integration branch is the only place for cross-workstream fixes.

### Task mapping

| Task | Workstream | Findings closed |
|---|---|---|
| 11 | C | F9 |
| 12 | A | F1, F2, F3, F4, F5, F7 (timeline tabs) |
| 13 | B | F6, F7, F8b, F10 |
| 14 | D | F11 |
| 15 | E | F12 |
| 16 | F | F8a |
| 17 | Material Editor | unaffected; must stay green |
| 18 | panels/floats | affected by F8a; keep the scroll helper |
| 19 | gate/version/CI | verifies all F1–F12 |

## Device-only checks

These cannot be proven by the headless suite. Task 19 records the result in the
final report and does not claim them as passed from screenshots alone.

- Android 15, 16, and 17 on a touch phone and a tablet, landscape and portrait.
- Touch drag on the top toolbar, timeline, scene tree splitter, graph splitter,
  and each audited panel. No tap is swallowed by a scroll gesture; no scroll is
  swallowed by a button.
- Toolbar toggle off leaves no gray cell after the finger lifts.
- Timeline remains docked at every height; the stage is still selectable while
  the timeline is expanded.
- Duration scrub and typed commit each undo once; shrink confirmation survives
  Back/keyboard dismissal.
- Assign flow with a graph saved on the device: save, switch to Scene, leave the
  playhead inside a segment, open Assign, apply, undo, save/reload.
- Tree width drag 180–40%, timeline band drag 120–35%, graph splitter 160/44;
  each survives an app restart.
- FPS label is 11 sp mono, no background, updates at 4 Hz, hidden in render,
  look-through, and when FPS display is off.
- Blender-style helpers visible at grazing angles, behind-camera culling, and
  selected/unselected contrast; absent in render and look-through.
- No clipped 44 dp target at the largest Android font/display scale.

## Non-goals

- No spot or area light types, no fake helper geometry for light types the
  document does not store, and no change to the light add sheet beyond the
  existing directional/omni entries.
- No new graph schema, no new preset families, and no silent approximation of a
  generated family as a cubic.
- No new autoload, dependency, color token, or workspace.
- No version bump, CI change, or release artifact before Task 19.
- No redesign of Tasks 1–10 behavior outside the findings above.
- No code, tests, scenes, assets, or generated files on `feedback/spec`.
- No "temporary" duplicate scrollbars, hidden overflow menus, per-frame undo, or
  screen-space fake 3D helpers left behind.
