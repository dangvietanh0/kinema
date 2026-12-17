# Basalt UI

UI kit cho Godot 4.x: phẳng, tối, theo ngôn ngữ của editor Godot và Blender, chỉnh lại cho cảm ứng (điện thoại và tablet). Làm được gần như toàn bộ bằng kéo thả và Inspector, không cần viết code.

Chưa chạy thử trong engine (môi trường tạo ra bộ này không có Godot và không có mạng). Nếu mở lên gặp lỗi parse, gửi lại dòng lỗi để sửa.

## Bắt đầu trong 60 giây, không code

1. Chép thư mục `basalt_ui/` vào `res://basalt_ui/`. Đợi Godot quét xong.
2. Mở scene giao diện của bạn. Chọn Control gốc, **Add Child Node**, gõ `BSThemeApplier`.
3. Trong Inspector của node đó, chọn **Builtin** (7 preset). Cả cây giao diện đổi theo ngay trong editor.
4. Thêm các node `BSButton`, `BSPanel`, `BSToggle`... bằng **Add Child Node** (gõ `BS`). Chọn kiểu, hình dạng và icon bằng dropdown.

Xem mẫu: mở `demo/components.tscn`, chọn từng node và chỉnh thử. Chạy `demo/demo.tscn` để xem một ứng dụng mẫu, có đổi preset và density ngay trong app.

Theme không bị lưu vào file scene, nên scene luôn gọn. Muốn một file Theme thật, xem mục "Bake".

## Các node

**Điều khiển cơ bản**

| Node | Chỉnh gì trong Inspector |
|---|---|
| `BSThemeApplier` | Builtin preset, Preset riêng, Target, Density |
| `BSButton` | Kind (11), Button size (3), Shape (vuông, bo nhẹ, pill), Glyph (icon), Edge, Custom colours |
| `BSPanel` | Kind (13), Shape, Padding, Title, Edge |
| `BSBadge` | Text, Kind (6 màu), Outlined, Shape, Glyph |
| `BSToggle` | Switch, Check hoặc Radio; Shape (vuông, bo nhẹ, tròn); mô tả; animation |
| `BSIcon` | Glyph (64 icon), Pixel size, Weight, Tint |
| `BSSlider` | Mode (Slider, Field), min, max, step, suffix, fill from zero |
| `BSSegmented` | Items, Glyphs, Stacked (icon trên chữ, như thanh điều hướng dưới) |
| `BSSection` | Title, Expanded |
| `BSVectorField` | Labels, Step, Values, Suffix |

**Thành phần cho mobile và tablet**

| Node | Dùng để |
|---|---|
| `BSListItem` | Dòng danh sách hoặc cài đặt: icon, tiêu đề, phụ đề, giá trị, chevron |
| `BSFormField` | Nhãn, ô nhập, dòng gợi ý và thông báo lỗi (tự đổi viền ô nhập sang đỏ) |
| `BSKnob` | Núm xoay (kéo ngang, chạm đúp để reset) hoặc đồng hồ vòng chỉ-đọc (Gauge) |
| `BSSpinner` | Chỉ báo đang tải |
| `BSSheet` | Bottom sheet: trượt từ dưới lên, kéo tay cầm để đóng, nút Back của Android |
| `BSToast` | Thông báo ngắn, gọi bằng một dòng code |

```gdscript
BSToast.show_message(self, "Saved", BSToast.Kind.SUCCESS)
BSToast.show_message(self, "Layer deleted", BSToast.Kind.NEUTRAL, 4.0, "Undo")
$Sheet.open()
```

Mọi Control chuẩn của Godot (Button, LineEdit, Tab, Tree, PopupMenu, Window...) cũng được style bởi theme, nên dùng lẫn được.

## Hình dạng toggle

Giao diện mặc định giữ nét vuông, nhưng toggle có thể đổi:

- **Cả project:** trong preset, đặt **Toggle shape** = Square, Soft hoặc Round. Áp dụng cho CheckBox, CheckButton (switch), menu và Tree.
- **Từng cái:** `BSToggle` có **Shape** riêng (Theme, Square, Soft, Round). Round cho ra switch dạng viên thuốc với núm tròn.
- **Nút, panel, badge:** `BSButton`, `BSPanel` và `BSBadge` đều có **Shape** riêng. Nút Tool với Pill là một nút tròn.

Preset kèm sẵn: `oled_black` dùng Round, `blender`, `godot` và `paper_light` dùng Soft, còn lại Square.

## Icon

Bộ icon 64 cái nằm trong `bs_glyphs.gd`, xem trước ở `docs/icons.png`. Nét kẻ vuông đầu, góc nhọn, hợp với phong cách tổng thể. Icon dạng SVG, được vẽ lại đúng kích thước pixel khi cần nên luôn sắc nét.

- Trong Inspector: `BSIcon`, `BSButton`, `BSBadge`, `BSListItem` đều có dropdown **Glyph**.
- Từ code: `BSGlyphs.texture("search", 20)` trả về `Texture2D` màu trắng; tint bằng màu icon của control.

## Preset

Có sẵn 7 preset trong `presets/`: `basalt_dark`, `oled_black`, `blender`, `godot`, `graphite_amber`, `paper_light`, `high_contrast`.

Tự làm preset không cần code:

1. Trong FileSystem, chuột phải một preset sẵn có, **Duplicate**. Hoặc **New Resource**, chọn `BSPreset`.
2. Mở nó. Inspector chia nhóm: Layout, Accent and status, Surfaces, Text, Typography.
3. Kéo file preset vào ô **Preset** của `BSThemeApplier`. Thấy thay đổi ngay.

Font riêng: kéo file `.ttf` hoặc `.otf` vào **Font regular** và **Font bold**.

Density: Compact 30 px, Comfortable 36 px, Touch 46 px, hoặc Auto (Touch trên điện thoại, tablet và màn cảm ứng). `ui_scale` nhân thêm mọi kích thước. Trong `BSThemeApplier` có ô **Density** để xem thử bố cục điện thoại ngay trên editor desktop.

## Bake: ra file Theme thật

Trong Inspector của một preset, bấm **Bake theme (.tres)**. Godot ghi một file `<tên preset>_theme.tres` cạnh nó:

- Gán vào ô **Theme** của bất kỳ Control nào (kéo thả).
- Hoặc đặt làm theme cả project: Project Settings > GUI > Theme > Custom.
- Mở trong trình soạn Theme của Godot để chỉnh từng style bằng tay.

Theme đã bake cố định theo density lúc bake. Muốn tự thích nghi theo thiết bị thì dùng `BSThemeApplier`.

## Dùng từ code (tuỳ chọn)

```gdscript
BSTheme.install(self, BSPreset.builtin("oled_black"))    # đổi preset
var t: Theme = BSPreset.builtin("godot").build_theme()    # chỉ lấy Theme
```

## Tuỳ biến sâu

- **Một nút riêng lẻ:** `BSButton` > Custom colours, bật rồi chọn fill, border, text. Hover, pressed, disabled tự suy ra.
- **Vạch đánh dấu:** `Edge` trên `BSButton` hoặc `BSPanel` (3 px, màu mặc định là màu nhấn).
- **Theme type variation:** đặt thẳng `theme_type_variation` cho bất kỳ control nào. Tên theo mẫu `BtnPrimaryM`, `BtnGhostS`, `BtnDangerL` (kind + S/M/L) và `PnlCard`, `PnlWell`... Danh sách ở đầu `bs_theme.gd`. Label: `LabelDim`, `LabelFaint`, `LabelHeader`, `LabelTitle`, `LabelNum`, `LabelAccent`, `LabelSuccess`, `LabelWarning`, `LabelDanger`. ProgressBar: `ProgressSuccess`, `ProgressWarning`, `ProgressDanger`. LineEdit: `LineEditNum`, `LineEditError`.
- **Thêm kiểu mới:** sửa `bs_theme.gd`. `_spec()` quyết định màu và viền của từng kiểu nút ở năm trạng thái; `_panel_box()` làm tương tự cho panel; `box()` tạo mọi StyleBoxFlat.
- **Thêm icon:** thêm một dòng vào `_BODY` và `NAMES` trong `bs_glyphs.gd` (lưới 24 đơn vị, nét 2).
- **Giá trị gốc:** `bs_tokens.gd` giữ màu mặc định (hằng `DEF_*`), kích thước theo density và font.

## Quyết định thiết kế

- Mặc định vuông: góc 0, viền 1 px, không đổ bóng, không gradient. Chiều sâu chỉ đến từ chênh lệch độ sáng. Bo góc là lựa chọn có chủ ý, theo từng toggle, nút, panel, badge.
- Thang xám trung tính thuần cho preset mặc định; preset Godot-like ngả xanh có chủ ý.
- Một màu nhấn, nghĩa là "đang chọn, đang bật, hoặc là giá trị". Bốn màu trạng thái (success, warning, danger, info) chỉ dùng cho trạng thái.
- Mọi số dùng chữ số đều bề rộng nên giá trị không nhảy khi kéo.
- Vùng chạm 46 px ở Touch. Một lần chạm chỉ tính khi thả ngón trên đúng control và không kéo xa, nên cuộn qua danh sách không kích hoạt nhầm.
- `BSSlider` là điểm nhấn: kéo ngang để chỉnh, bong bóng hiện giá trị phía trên ngón tay, trượt ra xa theo chiều dọc để chỉnh tinh 10%, chạm để nhập số hoặc biểu thức (`1.5*2`), kéo dọc thì nhường cho `ScrollContainer`.
- Chuyển động ngắn và có mục đích: switch trượt trong 140 ms, sheet và toast trượt 200 ms. Không có hiệu ứng trang trí.

## Giới hạn đã biết

- Các node `BS*` cần một theme Basalt phía trên chúng (BSThemeApplier hoặc theme đã bake), trừ `BSToast`, `BSKnob`, `BSIcon`, `BSToggle`, `BSSpinner`, `BSSlider` tự vẽ từ preset hiện tại.
- `BSSheet` cần một node con duy nhất (thường là VBoxContainer) và nên là node cuối cùng trong cây để vẽ lên trên cùng.
- `BSSlider`, `BSSegmented` giữ góc vuông; chỉ toggle, nút, panel và badge có tuỳ chọn bo góc.
- `ProgressBar` cần `custom_minimum_size.y` (ví dụ 10) và `show_percentage = false` để ra thanh mảnh.
- Bong bóng giá trị của `BSSlider` vẽ ngoài khung nên bị cắt nếu `ScrollContainer` cha clip và ô nằm sát mép trên.
- `BSSection` đặt `visible` của con khi gập/mở, nên con bạn cố ý ẩn sẽ hiện lại khi mở.
- Icon cần module SVG của Godot (có sẵn trong bản chuẩn).
- SystemFont không dùng được trên Web; kéo font riêng vào preset nếu xuất Web.
- Chưa phủ: ColorPicker (popup), FileDialog, GraphEdit. Chúng dùng theme mặc định ở phần chưa định nghĩa.
