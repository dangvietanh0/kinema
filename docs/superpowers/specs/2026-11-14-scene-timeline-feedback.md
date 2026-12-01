# Scene chrome and timeline feedback — 2026-11-14

User feedback after reviewing the Task 7 build. This file is the durable record;
the design and plan must follow it. Screenshots:

- Timeline hidden: `/storage/emulated/0/kinema-version/kinemaT7_screenshot.jpg`
- Timeline expanded: `/storage/emulated/0/kinema-version/kinemaT7timeline_screenshot.jpg`

## Verbatim feedback

### Message 1

> tôi đã check qua bản mới nhất (từ task 7 implementer), graph editor khá ổn nhưng
> chưa đúng cơ chế tôi nói hoặc trong kế hoạch, cụ thể là trong graph editor, chỉ
> cần edit graph, làm mọi công việc liên quan đến graph (chưa cần chọn đoạn gán
> graph vào khung hình), rồi trở lại timeline, sẽ có nút cho phép gán các graph đã
> lưu. cơ chế ấy rõ ràng hơn hiện tại. và còn vấn đề về workspace scene, thanh công
> cụ ở phía trên đang bị lãng phí và kém thống nhất, một số công cụ chỉ có icon và
> một số công cụ có cả icon lẫn text nghĩa (như + add, graph, timeline). scene tree
> thì chưa thể thu gọn lại hẳn và timeline thì có vẻ thiết kế sai hoàn toàn ý tưởng
> ban đầu. về timeline cụ thể hơn thì tôi cần timeline có thể thu gọn và mở rộng
> (đã có), mỗi lần chỉ hiện position trong 3 cái position, rotation, scale. muốn đổi
> thì có thể đổi qua lại nhanh và dễ (mục đích: thu gọn timeline), một option box
> hay gì đó cho phép gán graph cho một khung hình đang chỉ định. còn lại thì đẩy lên
> thanh công cụ phía trên chứ không nhét xuống timeline (như đã nói: thanh công cụ
> phía trên đang bị lãng phí, lặp lại một số công cụ đã có trong menu hay panel khác,
> vd: graph editor). cũng thu hẹp lại chiều rộng của khu vực chọn 3 workspaces
> (scene, graph, material) và dồn thanh công cụ lên phía trên (cùng hàng với chọn 3
> workspaces) + một vạch kẻ tách cho rõ ràng và thanh cuộn ngang ở đó để chọn công
> cụ. mục đích cuối vẫn chỉ là ưu tiên viewport và đơn giản hoá UI. (một số phần tôi
> nêu có thể chưa đến task đó hoặc chưa làm tới). (ảnh tại
> '/storage/emulated/0/kinema-version/kinemaT7_screenshot.jpg'.)

### Message 2

> tôi nói thêm, ảnh đầu tiên tôi chụp là ảnh đang ẩn timeline, ảnh này mới có
> timeline '/storage/emulated/0/kinema-version/kinemaT7timeline_screenshot.jpg'.
> timeline cũng lãng phí không gian khá nhiều khi khá nhiều hàng chỉ để chứa một vài
> thông tin hay công cụ, như thông tin 'cube • position' trong timeline. (một số
> công cụ có ở panel khá bị lặp lại, chiếm không gian). (và vấn đề tôi nêu ở tin nhắn
> trước rồi, chép nó lại vào file markdown để tránh quên).

## What the screenshots show

Timeline hidden:

- Two stacked chrome rows: workspace selector row (Scene/Graph/Material plus
  Undo/Redo/Save/Menu) and a separate context-tool row.
- The workspace selector takes roughly 430 px of a 2000 px-wide capture.
- The context row mixes icon-only buttons with icon+text buttons (`+ Add`,
  `Graph`, `Timeline`).
- `Graph` duplicates the workspace tab; `Timeline` duplicates the bottom
  transport chevron.
- The Outliner/Inspector column stays 300 dp wide; collapsing a panel only
  reduces its height, not the column width, so the viewport never gets that
  space back.

Timeline expanded:

- A duplicate transport row appears above the dope sheet while the shell
  `TransportBar` still sits at the bottom: play/timecode/fit are rendered
  twice.
- A whole row is spent on `Cube · Position` plus `Ease / Value / Speed / Key`,
  duplicating Graph Editor controls inside Scene.
- A whole channels row lists Position, Rotation, Scale even though only one
  channel is being edited.
- An instruction/scroll bar row consumes more height.
- Net result: the timeline body is 4–5 rows deep and the viewport loses most
  of the benefit of the collapsed state.

## Required behavior

### Graph Editor vs assignment

1. The Graph Editor is for editing graphs and doing graph work. Editing,
   saving, renaming, deleting and selecting library graphs must not require a
   timeline segment to be selected just so a graph can be assigned later.
2. Assignment is a timeline action. After returning to Scene, the timeline
   exposes an assign-graph control (option box / button) that opens the saved
   graphs and applies the chosen graph to the currently selected segment /
   frame.
3. The assign control is disabled with a real reason when no segment/frame is
   selected. Selecting a segment is required only for assignment, not for
   graph editing or library management.
4. Real drag/drop from a saved-graph card to a visible dope row remains an
   accelerator; it is not the only or primary assignment path.

### Scene top toolbar

5. Put the workspace selector and the context tools on ONE row.
6. Narrow the workspace selector; it no longer gets a dedicated row.
7. Separate the selector from the tools with a 1 px divider.
8. The tool area scrolls horizontally when it overflows.
9. Use one presentation style for tools: icon-only actions (with accessible
   names/tooltips), no mixed icon-only and icon+text buttons. `Add`, `Graph`,
   `Timeline` lose their text labels.
10. Remove duplicates: no `Graph` action in Scene tools (the workspace tab is
    the entry), no `Timeline` action (the timeline transport chevron is the
    entry).
11. Push timeline controls that are not timeline-specific up to the top
    toolbar: loop, snap, delete, FPS/duration, fit, clip selector and segment
    navigation. Do not stack them inside the timeline.
12. Goal: give the viewport the vertical and horizontal space; fewer bands,
    fewer duplicate controls.

### Scene tree / right column

13. The Outliner/Scene tree must collapse completely, including its width. A
    collapsed tree must not leave a 300 dp empty column.
14. Restoring it is possible from a visible control; persist the expanded /
    collapsed state.
15. Same rule applies to the Inspector where practical.

### Timeline

16. Collapse/expand is already there and stays.
17. Show only ONE channel at a time among Position, Rotation, Scale.
18. Provide a fast, easy way to switch the visible channel, so the timeline
    stays compact.
19. Remove the `Cube · Position` information row; the object/channel identity
    must be carried compactly, if at all.
20. Remove Ease/Value/Speed/Key (and other Graph-Editor-only controls) from
    Scene's dope sheet. They belong to the Graph Editor.
21. One transport row only. When the timeline is expanded, do not show the
    shell `TransportBar` and the timeline transport at the same time.
22. Provide the assign-graph option box/button for the selected frame.
23. Everything else that is not timeline-specific goes to the top toolbar.
24. The collapsed timeline remains one 44 dp row; the expanded timeline should
    be dramatically shallower than the current 4–5 rows.

## Rulings for execution

- **R1 — assignment moves to Scene.** `SavedGraphsPanel` in Graph is a library
  view: select, rename, delete, drag. Tap-to-apply from the Graph card is
  replaced by the Scene timeline assign control. `Editor._apply_saved_graph`
  remains the single apply path.
- **R2 — saving still needs a source segment.** A saved graph is a copy of a
  real cubic/preset segment. The Graph Editor may still require a segment to
  save (real data, no fabricated curves); the new rule only removes the
  requirement to select a segment in order to browse/manage the library.
- **R3 — drag stays, but is secondary.** Real drag/drop from a card to a
  visible dope row remains; card availability follows the drop target, not a
  selected span.
- **R4 — the top row is merged.** One 44 dp row: narrow workspace segments,
  1 px divider, horizontally scrollable icon-only tools, right-side
  Undo/Redo/Save/Menu. No second context row.
- **R5 — the timeline is rebuilt shallow.** One transport row, one visible
  channel row plus ruler, compact channel switcher, assign control. Graph-only
  controls removed. The shell `TransportBar` hides while the timeline is
  expanded; the timeline's own transport row is the single transport then.
- **R6 — the right column can disappear.** Collapsing both Outliner and
  Inspector releases the dock's width; a top-bar toggle restores them,
  persisted.

## Task mapping

- **Task 8** (next): assignment mechanics — Scene timeline assign control +
  picker, `Editor._apply_saved_graph`, drag/drop accelerator, Graph library
  decoupled from span gating.
- **New Task 9** (inserted before Material): Scene chrome compaction — merged
  top row, narrow workspace selector, divider + horizontal tool scroll,
  icon-only tools, remove Graph/Timeline duplicates, move non-timeline
  controls up, fully collapsing right column.
- **New Task 10**: timeline rebuild — one transport row, one visible channel
  with fast switching, remove the `Cube · Position` and Graph-control rows,
  compact expanded height.
- Material Editor, remaining panels/floats and the final gate shift to
  Tasks 11–13.
