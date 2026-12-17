# Kinema Studio 0.2.0 UI Rebuild Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rebuild Kinema Studio's editor as three scene-authored Basalt workspaces — Scene, Graph Editor, Material Editor — with floating Rig/Render panels, a real saved-graph library, and every 0.1.5 feature preserved.

**Architecture:** Vendor Basalt at `res://basalt_ui/` with a committed global class cache for the Android raw-asset build. Capture the existing panels into `.tscn` with a one-off converter plus validator, then author the new shell and workspaces in `.tscn`. The shell and workspaces are scene-only; migrated panels keep an idempotent build-if-absent fallback so direct `.new()` tests still work. One `Timeline` and one `SegmentGraph` instance are reparented between workspaces, never rebuilt.

**Tech Stack:** Godot 4.7.2 stable (arm64 Linux binary), GDScript, Basalt UI, Android Gradle `assembleStandardDebug`, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-11-10-kinema-ui-rebuild-design.md`

## Global Constraints

- Touch-first Android 15–17; landscape priority; 44 dp touch targets; desktop 28–36 dp via `Kit.exempt_from_hit_floor`.
- Pure black `#000000`; surfaces `#060606` / `#0C0C0C` / `#121212`; hairlines `#242424` / `#3C3C3C`; control border `#666666`; red `#E5706B` only for destructive/errors.
- IBM Plex Sans 400/500/600 and IBM Plex Mono for numerals. Square language: panel radius 0, control 2, float 4.
- Basalt lives exactly at `res://basalt_ui/`. One `BSThemeApplier` at the root of `main.tscn`.
- No new autoloads. `Kit`, `Store`, `Prefs`, `Gfx`, `Perf` keep their names.
- Project format becomes 5; loader accepts 1–5; format > 5 is refused with `This project was made with a newer version of Kinema.` and no partial load.
- Saved graphs are `cubic` or `preset` only; `baked` is refused with `Baked segments carry keys. Convert to cubic before saving.`
- Every mutation is one `begin_edit` / `end_edit` pair. Every signal connection is made in code and guarded with `is_connected`.
- No test assertion is deleted without an equal-or-stronger replacement in the same commit.
- Version `0.2.0`, CI `export_version_code=3`, artifact `Kinema-Studio-0.2.0-arm64-debug`; Gradle task, package `studio.kinema.app` and ABI `arm64-v8a` unchanged.
- Commit after every task. Keep the worktree at `/root/kinema/.worktrees/kinema-professional-rebuild`, branch `feat/professional-rebuild`.
- Top chrome is one 44 dp row: narrow workspace selector, 1 px divider,
  horizontally scrolling icon-only tools, then Undo/Redo/Save/Menu. No second
  context band. `Graph` and `Timeline` tool duplicates are removed.
- The Scene right column collapses completely (0 dp including width); the top
  strip toggles restore it and the hidden state persists.
- The Scene timeline is a shallow dope sheet: one transport row, one visible
  channel (Position default) with a fast P/R/S switcher, no `Cube · Position`
  or Ease/Value/Speed/Key rows. The shell `TransportBar` hides while expanded.
- Saved graphs are edited and managed in the Graph Editor and assigned from
  the Scene timeline Assign graph control; drag/drop stays an accelerator.

## Review Focus

These are the five input classes most likely to break a real user without a dedicated spec test. Each gets a test in the owning task.

1. **Rotate/resize while an overlay or float is open.** Panels must clamp into the safe area, the stage must keep its 480 × 160 dp floor, and no panel content may be orphaned. Test in Task 4 and Task 5.
2. **Android Back with nested surfaces.** Precedence is menu → overlay/float → camera → workspace/home. Test in Task 4 and Task 18.
3. **Saved graph applied to a mismatched or missing span.** No selection, a plain segment, a baked target, or a channel with no keys must fail with the stated reason and no document mutation; a valid apply must undo in one step and survive save/load. Test in Task 6 and Task 8.
4. **Opening a 0.1.5 project with legacy preferences.** Format 4 loads with an empty graph library; `shading`, `animate`, `rig`, `render` prefs map to the canonical workspaces; no data is lost. Test in Task 4 and Task 6.
5. **Stale/missing Basalt class cache in a fresh checkout or Android staging.** A missing cache must fail loudly before the APK build; a stale cache must fail the gate. Test in Task 1.

---

## Task 1: Vendor Basalt and make the Android class cache deterministic

**Files:**
- Create: `studio/basalt_ui/` (exact copy of `/root/basalt_ui`)
- Create: `scripts/class_cache.py`
- Create: `scripts/prepare-basalt.sh`
- Create: `studio/android/class_cache/global_script_class_cache.cfg`
- Modify: `scripts/stage-android.sh`
- Modify: `.github/workflows/build.yml`
- Create: `studio/tests/class_cache.gd`, `studio/tests/class_cache.tscn`

**Interfaces:**
- Consumes: Basalt's 22 `class_name` declarations under `res://basalt_ui/`.
- Produces: `scripts/prepare-basalt.sh [--check]`; `scripts/class_cache.py --root <dir> --out <cfg> [--check]`; a committed cache at `studio/android/class_cache/global_script_class_cache.cfg`; `stage-android.sh` writes `assets/basalt_ui/` and `assets/.godot/global_script_class_cache.cfg`.
- `class_cache.py` is plain Python so the CI freshness check runs before the Godot source is built; it does not depend on a Godot binary.

- [ ] **Step 1: Write the failing class-cache test**

Create `studio/tests/class_cache.gd` with this contract:

```gdscript
extends Control

const CACHE := "res://android/class_cache/global_script_class_cache.cfg"
const BASALT := "res://basalt_ui"

var _failures := 0

func _check(ok: bool, message: String) -> void:
	if not ok:
		_failures += 1
		printerr("CLASS CACHE FAIL: " + message)
	else:
		print("CLASS CACHE OK: " + message)

func _ready() -> void:
	_check(DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(BASALT)),
		"basalt_ui is vendored at res://basalt_ui")
	var cf := ConfigFile.new()
	_check(cf.load(CACHE) == OK, "the committed class cache loads")
	var entries: Array = cf.get_value("", "list", [])
	_check(entries.size() == 22, "the cache lists 22 Basalt classes")
	var names := {}
	for entry in entries:
		if entry is Dictionary:
			names[str(entry.get("class", ""))] = entry
	for required in ["BSPreset", "BSTokens", "BSTheme", "BSThemeApplier", "BSButton",
			"BSPanel", "BSIcon", "BSSegmented", "BSBadge", "BSSection", "BSListItem",
			"BSToggle", "BSSlider", "BSKnob", "BSVectorField", "BSFormField",
			"BSSpinner", "BSSheet", "BSToast", "BSPressable", "BSGlyphs", "BSIcons"]:
		_check(names.has(required), "cache contains %s" % required)
		if names.has(required):
			var entry: Dictionary = names[required]
			_check(str(entry.get("path", "")).begins_with("res://basalt_ui/"),
				"%s points into basalt_ui" % required)
			_check(str(entry.get("language", "")) == "GDScript", "%s is GDScript" % required)
			var path := str(entry.get("path", ""))
			var source := FileAccess.get_file_as_string(path)
			var base := str(entry.get("base", ""))
			_check(source != "", "%s source exists" % required)
			_check(base != "" and source.contains("extends " + base),
				"%s base matches its script" % required)
	print("CLASS CACHE RESULT: %d failures" % _failures)
	get_tree().quit(1 if _failures > 0 else 0)
```

Create `studio/tests/class_cache.tscn` using the same shape as `studio/tests/smoke.tscn` with script `res://tests/class_cache.gd`.

- [ ] **Step 2: Run it and verify it fails for the intended reason**

```bash
XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  --headless --path studio res://tests/class_cache.tscn
```

Expected: FAIL because `res://basalt_ui` is missing and the cache cannot load.

- [ ] **Step 3: Copy Basalt exactly**

```bash
cp -R /root/basalt_ui studio/basalt_ui
test -f studio/basalt_ui/README.md
test -f studio/basalt_ui/demo/demo.tscn
test -f studio/basalt_ui/presets/oled_black.tres
```

Do not rename the folder or delete `demo/`, `presets/`, `icons/`, `README.md`,
or any license/notice file present in the upstream tree. If upstream adds a
license later, keep it.

- [ ] **Step 4: Write the cache generator/checker**

Create `scripts/class_cache.py`:

```python
#!/usr/bin/env python3
"""Generate or check the Godot global class cache for Basalt.

Godot writes this file during an editor import pass. The Android build stages
raw files and never imports, so the cache is committed and checked here.
The script is plain Python so CI can check freshness before Godot is built.
"""
import argparse
import re
import sys
from pathlib import Path

CLASS_RE = re.compile(r"^class_name\s+([A-Za-z_][A-Za-z0-9_]*)", re.M)
EXTENDS_RE = re.compile(r'^extends\s+([A-Za-z_][A-Za-z0-9_]*|"[^"]+")', re.M)
ICON_RE = re.compile(r'@icon\("([^"]+)"\)')
TOOL_RE = re.compile(r"^@tool\s*$", re.M)


def scan(root: Path) -> list[dict]:
    entries = []
    for path in sorted(root.rglob("*.gd")):
        text = path.read_text(encoding="utf-8", errors="replace")
        match = CLASS_RE.search(text)
        if not match:
            continue
        extends = EXTENDS_RE.search(text)
        base = extends.group(1) if extends else "RefCounted"
        if base.startswith('"'):
            base = base.strip('"')
        icon = ICON_RE.search(text)
        entries.append({
            "base": base,
            "class": match.group(1),
            "icon": icon.group(1) if icon else "",
            "is_abstract": False,
            "is_tool": bool(TOOL_RE.search(text)),
            "language": "GDScript",
            "path": "res://" + str(path.relative_to(root.parent)).replace("\\", "/"),
        })
    return entries


def render(entries: list[dict]) -> str:
    def quoted(value: str) -> str:
        return f'&"{value}"' if value else '""'

    body = ",\n".join(
        "{\n"
        f'"base": {quoted(entry["base"])},\n'
        f'"class": {quoted(entry["class"])},\n'
        f'"icon": "{entry["icon"]}",\n'
        f'"is_abstract": {str(entry["is_abstract"]).lower()},\n'
        f'"is_tool": {str(entry["is_tool"]).lower()},\n'
        f'"language": {quoted(entry["language"])},\n'
        f'"path": "{entry["path"]}"\n'
        "}"
        for entry in entries
    )
    return "list=[\n" + body + "\n]\n"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    root = Path(args.root).resolve()
    out = Path(args.out).resolve()
    entries = scan(root)
    expected = render(entries)
    if args.check:
        if not out.exists():
            print(f"CLASS CACHE: missing {out}", file=sys.stderr)
            return 1
        actual = out.read_text(encoding="utf-8")
        if actual != expected:
            print(f"CLASS CACHE: {out} is stale; run scripts/prepare-basalt.sh", file=sys.stderr)
            return 1
        print(f"CLASS CACHE OK: {len(entries)} classes")
        return 0
    out.parent.mkdir(parents=True, exist_ok=True)
    with out.open("w", encoding="utf-8", newline="\n") as handle:
        handle.write(expected)
    print(f"CLASS CACHE: wrote {len(entries)} classes to {out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
```

The generated file must contain `&"..."` StringName values, exactly like Godot's cache.

- [ ] **Step 5: Write `scripts/prepare-basalt.sh`**

```bash
#!/usr/bin/env bash
# Generate the Basalt class cache and copy it into the local project cache.
# Usage: scripts/prepare-basalt.sh [--check]
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STUDIO="$ROOT/studio"
CACHE="$STUDIO/android/class_cache/global_script_class_cache.cfg"
MODE=""
[[ "${1:-}" == "--check" ]] && MODE="--check"
python3 "$ROOT/scripts/class_cache.py" \
    --root "$STUDIO/basalt_ui" \
    --out "$CACHE" \
    ${MODE:+"$MODE"}
if [[ "$MODE" != "--check" ]]; then
    mkdir -p "$STUDIO/.godot"
    cp "$CACHE" "$STUDIO/.godot/global_script_class_cache.cfg"
fi
```

Run `chmod +x scripts/prepare-basalt.sh scripts/class_cache.py`.

- [ ] **Step 6: Generate the cache and verify the Basalt demo parses**

```bash
scripts/prepare-basalt.sh
XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  --headless --path studio res://basalt_ui/demo/demo.tscn --quit-after 5
```

Expected: no `SCRIPT ERROR`, no `Could not find type`, and `CLASS CACHE: wrote 22 classes`.

- [ ] **Step 7: Update `stage-android.sh`**

After copying `assets` and `src`, add:

```bash
cp -R "$STUDIO/basalt_ui" "$APP/src/main/assets/basalt_ui"
mkdir -p "$APP/src/main/assets/.godot"
cp "$STUDIO/android/class_cache/global_script_class_cache.cfg" \
   "$APP/src/main/assets/.godot/global_script_class_cache.cfg"
```

Add required-file checks for `assets/basalt_ui/controls/bs_button.gd` and `assets/.godot/global_script_class_cache.cfg`.

- [ ] **Step 8: Add the CI freshness gate**

In `.github/workflows/build.yml`, before `Stage project and Android overlay`, add:

```yaml
      - name: Check Basalt class cache
        run: bash scripts/prepare-basalt.sh --check
```

- [ ] **Step 9: Run the test and the cache check**

```bash
scripts/prepare-basalt.sh --check
XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  --headless --path studio res://tests/class_cache.tscn
```

Expected: exit 0, `CLASS CACHE OK: 22 classes`, and `CLASS CACHE RESULT: 0 failures`.

- [ ] **Step 10: Commit**

```bash
git add studio/basalt_ui scripts/class_cache.py scripts/prepare-basalt.sh \
  studio/android/class_cache studio/tests/class_cache.gd studio/tests/class_cache.tscn \
  scripts/stage-android.sh .github/workflows/build.yml
git commit -m "build(basalt): vendor UI kit and commit the Android class cache"
```

---

## Task 2: Apply the Kinema preset and token parity

**Files:**
- Create: `studio/src/ui/basalt_kinema.tres`
- Modify: `studio/src/app/main.tscn`
- Create: `studio/tests/basalt.gd`, `studio/tests/basalt.tscn`
- Create: `studio/assets/fonts/IBMPlexSans-Regular.fontdata`,
  `studio/assets/fonts/IBMPlexSans-SemiBold.fontdata`
- Create: `studio/tools/make_fontdata.gd`

**Interfaces:**
- Consumes: `BSPreset`, `BSThemeApplier`, `BSTokens`, `Kit`.
- Produces: one applier at the `main.tscn` root; `basalt_kinema.tres` with the exact palette below.

**Font pipeline ruling:** raw `.ttf` ext_resources have no runtime loader in
an importless project, and `.ttf.import` remaps can be rewritten by an editor
import. Commit binary `FontFile` `.fontdata` resources instead, generated from
the TTFs by `studio/tools/make_fontdata.gd`; the preset references the
`.fontdata` files directly. This keeps the editor, headless tests and Android
raw assets on the same contract.

- [ ] **Step 1: Write the failing parity test**

Create `studio/tests/basalt.gd`:

```gdscript
extends Control

const PRESET := "res://src/ui/basalt_kinema.tres"

var _failures := 0

func _check(ok: bool, message: String) -> void:
	if not ok:
		_failures += 1
		printerr("BASALT FAIL: " + message)
	else:
		print("BASALT OK: " + message)

func _ready() -> void:
	var preset = load(PRESET)
	_check(preset is BSPreset, "basalt_kinema.tres is a BSPreset")
	if not preset is BSPreset:
		print("BASALT RESULT: %d failures" % _failures)
		get_tree().quit(1)
		return
	_check(preset.toggle_shape == 0, "toggle corners are square")
	_check(preset.density == -1, "density follows the device")
	_check(preset.danger.to_html(false) == "e5706b", "danger is the Kinema red")
	_check(preset.screen.to_html(false) == "000000", "screen is pure black")
	_check(preset.panel.to_html(false) == "060606", "panel matches Kit.SURFACE")
	_check(preset.field.to_html(false) == "0c0c0c", "field matches Kit.SURFACE_2")
	_check(preset.line.to_html(false) == "242424", "line matches Kit.BORDER_SOFT")
	_check(preset.line_strong.to_html(false) == "666666", "control border matches Kit.CONTROL_BORDER")
	_check(preset.text.to_html(false) == "ebebeb", "text matches Kit.TEXT")
	_check(preset.font_regular is FontFile, "regular font is an embedded FontFile")
	_check(preset.font_regular.get_font_name() == "IBM Plex Sans",
		"regular font family is IBM Plex Sans")
	_check(preset.font_regular.get_font_style_name() == "Regular",
		"regular font style is Regular")
	_check(preset.font_bold is FontFile, "bold font is an embedded FontFile")
	_check(preset.font_bold.get_font_name().contains("IBM Plex Sans"),
		"bold font family is IBM Plex Sans")
	_check(preset.font_bold.get_font_style_name() == "SemiBold",
		"bold font style is SemiBold")
	var packed: PackedScene = load("res://src/app/main.tscn")
	var main := packed.instantiate()
	add_child(main)
	await get_tree().process_frame
	var appliers := main.find_children("*", "BSThemeApplier", true, false)
	_check(appliers.size() == 1, "exactly one BSThemeApplier is mounted in main.tscn")
	if appliers.size() == 1:
		_check(main.get_child(0) == appliers[0], "the applier is the first child of Kinema")
		_check(appliers[0].preset != null and appliers[0].preset.resource_path == PRESET,
			"the applier uses basalt_kinema.tres")
		_check(appliers[0].apply_in_editor, "the applier runs in the editor")
		_check(appliers[0].density == -2, "the applier uses the preset density")
	var tokens_match := BSTokens.PANEL.to_html(false) == Kit.SURFACE.to_html(false) \
		and BSTokens.FIELD.to_html(false) == Kit.SURFACE_2.to_html(false) \
		and BSTokens.TEXT.to_html(false) == Kit.TEXT.to_html(false) \
		and BSTokens.TEXT_DIM.to_html(false) == Kit.TEXT_MUTED.to_html(false)
	_check(tokens_match, "Basalt tokens match the Kit palette")
	print("BASALT RESULT: %d failures" % _failures)
	get_tree().quit(1 if _failures > 0 else 0)
```

Create `studio/tests/basalt.tscn` with the script.

- [ ] **Step 2: Run it and verify it fails because the preset is missing**

```bash
scripts/prepare-basalt.sh
XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  --headless --path studio res://tests/basalt.tscn
```

Expected: `load(PRESET)` returns null; the test fails.

- [ ] **Step 3: Create the preset**

Create `studio/src/ui/basalt_kinema.tres` with `script_class="BSPreset"`, the Basalt script, and:

```ini
[resource]
script = ExtResource("1_bsp")
display_name = "Kinema"
density = -1
ui_scale = 1.0
toggle_shape = 0
accent = Color(0.92941, 0.92941, 0.92941, 1.0)
success = Color(0.69020, 0.69020, 0.69020, 1.0)
warning = Color(0.78431, 0.78431, 0.78431, 1.0)
danger = Color(0.89804, 0.43922, 0.41961, 1.0)
info = Color(0.69020, 0.69020, 0.69020, 1.0)
screen = Color(0.00000, 0.00000, 0.00000, 1.0)
field = Color(0.04706, 0.04706, 0.04706, 1.0)
base = Color(0.00000, 0.00000, 0.00000, 1.0)
panel = Color(0.02353, 0.02353, 0.02353, 1.0)
control_lo = Color(0.02353, 0.02353, 0.02353, 1.0)
control = Color(0.04706, 0.04706, 0.04706, 1.0)
control_hi = Color(0.11765, 0.11765, 0.11765, 1.0)
line = Color(0.14118, 0.14118, 0.14118, 1.0)
line_strong = Color(0.40000, 0.40000, 0.40000, 1.0)
line_hover = Color(0.92941, 0.92941, 0.92941, 1.0)
hover_tint = Color(1, 1, 1, 0.04)
text = Color(0.92157, 0.92157, 0.92157, 1.0)
text_hi = Color(1.00000, 1.00000, 1.00000, 1.0)
text_dim = Color(0.65098, 0.65098, 0.65098, 1.0)
text_faint = Color(0.52157, 0.52157, 0.52157, 1.0)
text_off = Color(0.29412, 0.29412, 0.29412, 1.0)
font_regular = ExtResource("2_regular")
font_bold = ExtResource("3_bold")
font_size_offset = 0
tabular_numbers = true
```

Add `ext_resource` entries for `res://basalt_ui/bs_preset.gd`,
`res://assets/fonts/IBMPlexSans-Regular.fontdata`, and
`res://assets/fonts/IBMPlexSans-SemiBold.fontdata`. Generate the two
`.fontdata` files before loading the preset:

```gdscript
# studio/tools/make_fontdata.gd
extends SceneTree

const FACES := [
	["IBMPlexSans-Regular.ttf", "IBMPlexSans-Regular.fontdata"],
	["IBMPlexSans-SemiBold.ttf", "IBMPlexSans-SemiBold.fontdata"],
]

func _initialize() -> void:
	for face in FACES:
		var font := FontFile.new()
		var err := font.load_dynamic_font("res://assets/fonts/" + face[0])
		if err != OK:
			printerr("FONTDATA FAIL: cannot load " + face[0])
			quit(1)
			return
		var save_err := ResourceSaver.save(font, "res://assets/fonts/" + face[1])
		if save_err != OK:
			printerr("FONTDATA FAIL: cannot save " + face[1])
			quit(1)
			return
	print("FONTDATA OK: 2 faces")
	quit(0)
```

Run it headless with `--headless --path studio --script res://tools/make_fontdata.gd`.

- [ ] **Step 4: Add the applier to `main.tscn`**

Add a `BSThemeApplier` node as the first child of `Kinema`, with `preset = ExtResource("basalt_kinema.tres")`, `apply_in_editor = true`, `density = -2`. Do not add a second applier anywhere under `src/`.

- [ ] **Step 5: Run the test**

```bash
scripts/prepare-basalt.sh
XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  --headless --path studio res://tests/basalt.tscn
```

Expected: `BASALT RESULT: 0 failures`.

- [ ] **Step 6: Commit**

```bash
git add studio/src/ui/basalt_kinema.tres studio/src/app/main.tscn \
  studio/tests/basalt.gd studio/tests/basalt.tscn \
  studio/assets/fonts/IBMPlexSans-Regular.fontdata \
  studio/assets/fonts/IBMPlexSans-SemiBold.fontdata \
  studio/tools/make_fontdata.gd
git commit -m "feat(theme): add the Kinema Basalt preset"
```

---

## Task 3: Capture pilot panels and prove scene ownership

**Files:**
- Create: `studio/tools/capture_scene.gd`
- Create: `studio/tools/scene_checks.gd`
- Create: `studio/tools/validate_scenes.gd`
- Create: `studio/src/ui/scenes/outliner_panel.tscn`
- Create: `studio/src/ui/scenes/inspector_panel.tscn`
- Create: `studio/src/ui/scenes/settings_panel.tscn`
- Create: `studio/src/ui/scenes/interface_sheet.tscn`
- Modify: `studio/src/ui/outliner.gd`, `studio/src/ui/inspector.gd`,
  `studio/src/ui/settings_panel.gd`, `studio/src/ui/interface_sheet.gd`
- Create: `studio/tests/ui_scenes.gd`, `studio/tests/ui_scenes.tscn`

**Interfaces:**
- Consumes: the existing panel scripts and their `setup(doc)` contracts.
- Produces: `capture_scene.gd --target=<id> --out=<res://...>`; `scene_checks.check_all() -> Array[String]`; `validate_scenes.gd` exits 1 on errors.

- [ ] **Step 1: Write the failing scene validator test**

Create `studio/tests/ui_scenes.gd`:

```gdscript
extends Control

const SceneChecks = preload("res://tools/scene_checks.gd")

func _ready() -> void:
	var errors: Array[String] = SceneChecks.check_all()
	for error in errors:
		printerr("UI SCENE FAIL: " + error)
	if errors.is_empty():
		print("UI SCENE OK: all scenes valid")
	else:
		print("UI SCENE RESULT: %d failures" % errors.size())
	get_tree().quit(1 if not errors.is_empty() else 0)
```

Create the `.tscn` with the script.

- [ ] **Step 2: Run it and verify it fails because the pilot scenes are missing**

```bash
scripts/prepare-basalt.sh
XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  --headless --path studio res://tests/ui_scenes.tscn
```

Expected: failures naming `outliner_panel.tscn`, `inspector_panel.tscn`, `settings_panel.tscn`, `interface_sheet.tscn`.

- [ ] **Step 3: Write the scene checks**

Create `studio/tools/scene_checks.gd` as a `RefCounted` with:

```gdscript
static func check_all() -> Array[String]
static func check_scene(path: String) -> Array[String]
static func check_manifest(scene: Node, manifest: Dictionary) -> Array[String]
```

`check_all()` covers every `.tscn` under `src/app` and `src/ui/scenes`; it skips the workspace-switch runtime test (Task 7 owns that). For each scene it checks:

- the scene loads and instantiates;
- every non-root node has an owner;
- every `%Name` referenced by the attached script resolves;
- no saved `SubViewport`, `Timer`, `PopupMenu`, `Window`, or node in the `runtime_only` group;
- no duplicate sibling names;
- every interactive `Control` is at least 44 dp tall in touch scenes, unless it has meta `desktop_small` and is inside a node with meta `desktop_only`;
- the scene matches its manifest entry.

Use this manifest shape:

```gdscript
const MANIFESTS := {
	"res://src/ui/scenes/outliner_panel.tscn": {
		"root_type": "VBoxContainer",
		"required": {
			"Header": "HBoxContainer",
			"SearchRow": "HBoxContainer",
			"TreeScroll": "ScrollContainer",
			"Footer": "HBoxContainer",
		},
	},
	"res://src/ui/scenes/inspector_panel.tscn": {
		"root_type": "VBoxContainer",
		"required": {
			"Header": "HBoxContainer",
			"Sections": "VBoxContainer",
			"Footer": "HBoxContainer",
		},
	},
	"res://src/ui/scenes/settings_panel.tscn": {
		"root_type": "VBoxContainer",
		"required": {"Body": "VBoxContainer"},
	},
	"res://src/ui/scenes/interface_sheet.tscn": {
		"root_type": "VBoxContainer",
		"required": {"Body": "VBoxContainer"},
	},
}
```

Adjust the manifest to the actual static roots after inspecting each panel; keep the names stable.

- [ ] **Step 4: Write the converter**

Create `studio/tools/capture_scene.gd` extending `SceneTree`. It must:

1. Read `--target` and `--out` from `OS.get_cmdline_user_args()`.
2. Build a deterministic fixture: `Document.new()`, `new_project("Capture", "blank")`, await, add one empty object and one material. Use fixed 24 fps and 8 s.
3. Instantiate the target panel with `load(script_path).new()`, add it to a `Control` root sized 1280 × 800, call `setup(doc)` when the panel has it, and await two frames.
4. Strip nodes marked `runtime_only` and any `SubViewport`, `Timer`, `PopupMenu`, `Window`, preview, or dynamic list row marked by the target's strip list.
5. Recursively set `owner = root` for every remaining non-root node.
6. `PackedScene.pack(root)` and `ResourceSaver.save(path)`.
7. Print `CAPTURE <path> nodes=<n> stripped=<n> bytes=<n>`.

Support targets in this order: `outliner`, `inspector`, `settings`, `interface`.
The per-target script and strip map live in `capture_scene.gd`; no panel knows about the tool.

- [ ] **Step 5: Refactor the four pilot panels to build-if-absent / bind-only**

For each panel:

- `_ready()` calls `_ensure_built()`, `_bind()`, `_refresh()`.
- `_ensure_built()` returns immediately if the scene structure is already present; otherwise creates exactly the same nodes in the same order.
- `_bind()` resolves `%UniqueName` nodes and connects signals with `is_connected` guards.
- `setup(doc)` may arrive before or after `_ready()`; it stores the document and refreshes only when bound.
- Dynamic rows/containers get `add_to_group("runtime_only")` and are not saved.

Keep every public method the existing suites use.

- [ ] **Step 6: Capture the four scenes**

```bash
for target in outliner inspector settings interface; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio --script res://tools/capture_scene.gd -- \
    --target="$target" --out="res://src/ui/scenes/${target}_panel.tscn"
done
```

The loop already writes `settings_panel.tscn`; rename only the interface output
from `interface_panel.tscn` to `interface_sheet.tscn`.

- [ ] **Step 7: Run the validator and the test**

```bash
XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  --headless --path studio --script res://tools/validate_scenes.gd
XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  --headless --path studio res://tests/ui_scenes.tscn
```

Expected: both exit 0, `UI SCENE RESULT: 0 failures`.

- [ ] **Step 8: Commit**

```bash
git add studio/tools/capture_scene.gd studio/tools/scene_checks.gd \
  studio/tools/validate_scenes.gd studio/src/ui/scenes \
  studio/src/ui/outliner.gd studio/src/ui/inspector.gd \
  studio/src/ui/settings_panel.gd studio/src/ui/interface_sheet.gd \
  studio/tests/ui_scenes.gd studio/tests/ui_scenes.tscn
git commit -m "refactor(ui): capture pilot panels as editable scenes"
```

---

## Task 4: Build the scene shell, three workspaces, and the float layer

**Files:**
- Create: `studio/src/app/editor.tscn`
- Create: `studio/src/app/scene_workspace.tscn`, `studio/src/app/scene_workspace.gd`
- Create: `studio/src/app/graph_workspace.tscn`, `studio/src/app/graph_workspace.gd`
- Create: `studio/src/app/material_workspace.tscn`, `studio/src/app/material_workspace.gd`
- Create: `studio/src/app/rig_float.tscn`, `studio/src/app/rig_float.gd`
- Create: `studio/src/app/render_float.tscn`, `studio/src/app/render_float.gd`
- Create: `studio/src/ui/scenes/workspace_bar.tscn`, `context_bar.tscn`, `overlay.tscn`
- Modify: `studio/src/app/editor.gd` (controller-only refactor)
- Modify: `studio/tools/scene_checks.gd` (manifest entries)
- Modify: `studio/src/app/main.gd` (load `editor.tscn` per project)
- Modify: `studio/src/ui/components/workspace_bar.gd` (three segments, no More)
- Modify: `studio/tests/shell.gd`, `studio/tests/object_visuals.gd`,
  `studio/tests/media.gd`, `studio/tests/rig.gd`, `studio/tests/graphics.gd`,
  `studio/tests/smoke.gd`

**Interfaces:**
- Consumes: hand-authored `workspace_bar.tscn`, `context_bar.tscn`, `overlay.tscn`; existing `RigPanel`, `RenderPanel` scripts; `main.gd`'s per-project editor lifecycle.
- Produces:
  - `Editor` scene root with `%WorkspaceBar`, `%ContextBar`, `%WorkspaceHost`, `%FloatingLayer`, `%Overlay`.
  - `Editor.set_workspace(id: String, persist := true)` accepts `scene`, `graph`, `material` and the legacy ids `shading`, `animate`, `rig`, `render`.
  - `Editor._workspace_panel` remains the narrow-screen Outliner/Inspector overlay host.
  - `Editor._rig_float` and `Editor._render_float` are real float widgets with `open()`, `close()`, `expanded()`, `set_expanded()`, `rect()`, and `content()`.
  - `Editor.open_rig_float()`, `Editor.close_rig_float()`, `Editor.open_render_float()`, `Editor.close_render_float()`; the `rig`/`render` context actions and legacy IDs call these.
  - `Main._editor` is an instance of `editor.tscn`.

- [ ] **Step 1: Update the shell test first**

In `studio/tests/shell.gd`, keep the existing boot helper (`main.tscn` + `_on_new_project_requested`) and update the workspace assertions:

```gdscript
var bar = editor._workspace_bar
var segments: BSSegmented = bar.segments()
_check(segments != null and segments.visible, "the workspace switch is a visible segmented control")
_check(segments.items.size() == 3, "the switch has exactly three segments")
var labels := {"scene": "Scene", "graph": "Graph", "material": "Material"}
for id in ["scene", "graph", "material"]:
	var index: int = bar.workspace_index(id)
	_check(index >= 0, "the %s segment exists" % id)
	if index >= 0:
		_check(bar.workspace_label(id) == labels[id], "the %s segment is labelled" % id)
		_check(segments.items[index] == labels[id], "the %s segment shows its label" % id)
_check(bar.workspace_index("shading") == -1, "Shading is no longer a workspace segment")
_check(bar.workspace_index("animate") == -1, "Animate is no longer a workspace segment")
_check(not bar.has_method("more_button"), "the More workspace control is gone")
_check(not bar.has_signal("more_workspaces_requested"), "the More workspace signal is gone")

editor.set_workspace("graph")
await get_tree().process_frame
_check(segments.current == bar.workspace_index("graph"), "the segment follows the workspace")
_check(editor.theme == Kit.theme, "the Editor subtree keeps the Kit theme")
_check(editor.scene_file_path == "res://src/app/editor.tscn",
	"the editor was instantiated from editor.tscn")

editor.set_workspace("shading")
_check(editor.workspace() == "material", "legacy shading maps to material")
editor.set_workspace("animate")
_check(editor.workspace() == "scene", "legacy animate maps to scene")
editor.set_workspace("rig")
_check(editor.workspace() == "scene" and editor._rig_float.visible,
	"legacy rig maps to the Scene workspace with the Rig float open")
editor.set_workspace("render")
_check(editor.workspace() == "scene" and editor._render_float.visible,
	"legacy render maps to the Scene workspace with the Render float open")
```

Add a legacy-preference test before the boot helper runs: set
`Prefs.set_value("editor.workspace", "shading")`, boot `main.tscn` with a new
project, and assert `editor.workspace() == "material"`. Reset the preference to
`scene` afterwards so later cases stay deterministic.

Add a resize test: open the Rig float, resize from 915 × 412 to 360 × 640 and
back, assert the float stays inside the safe area and the stage keeps ≥160 dp
height. At 360 dp assert `segments.items == ["Scene", "Graph", "Mat"]`.

Migrate the old shell assertions in the same step, keeping the coverage:

- `_animate_pane` becomes `_timeline_panel`; assertions that only opened the
  Animate workspace become Scene timeline-band assertions (mounted, visible,
  collapsed on a short screen). `_animate_pane.timeline()` becomes
  `_scene_workspace.timeline()`.
- `_center` becomes `_scene_workspace.body()`; parent/order assertions compare
  the mounts, and "timeline below stage" becomes a global-rect check
  (`_timeline_panel` starts at or below `_stage_host`'s bottom edge).
- `_panel_spacer` width assertions become `_scene_workspace.right_column()`
  width assertions; `_panel_spacer` itself is gone.
- `_workspace_menu` and `_toggle_workspace_menu()` assertions are removed with
  the More control; the three-segment test above and the four legacy-ID cases
  are the replacements. Name this removal in the task report.
- `_workspace_panel` keeps only the outliner/inspector overlay coverage.
  Shading becomes `editor._shading_panel` mounted in the Material workspace;
  Rig/Render become `_rig_float`/`_render_float`, not reserved panel modes.

Update `studio/tests/capture.gd` in Task 18, where the visual actions are
rewritten for the three workspaces.

- [ ] **Step 2: Run the shell test and verify it fails**

```bash
scripts/prepare-basalt.sh
XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  --headless --path studio res://tests/shell.tscn
```

Expected: failures for the missing `graph`/`material` tabs, the legacy mapping, the floats, and the editor scene boot.

- [ ] **Step 3: Author `editor.tscn` and the three workspace scenes**

Use this static tree (every script-touched node gets `unique_name_in_owner = true`):

```
Editor (Control) [editor.gd]
  Layout (VBoxContainer)
    WorkspaceBar (workspace_bar.tscn)
    ContextBar (context_bar.tscn)
    WorkspaceHost (Control, expand)
      SceneWorkspace (scene_workspace.tscn)
      GraphWorkspace (graph_workspace.tscn)
      MaterialWorkspace (material_workspace.tscn)
    Instrumentation (PanelContainer, hidden)
  FloatingLayer (Control)
    RigFloat (rig_float.tscn)
    RenderFloat (render_float.tscn)
  Overlay (overlay.tscn)
  Menus (Control)
```

The autosave `Timer` is created in code (runtime-only); it is not saved in
`editor.tscn`. `scene_workspace.tscn` initially mounts the existing stage +
timeline build path through `scene_workspace.gd`; Task 5 replaces the internals
with the final authored layout. `graph_workspace.tscn` and
`material_workspace.tscn` are static shells with their named mounts. Do not
connect signals in `.tscn`.

Author the static children that `workspace_bar.gd` and `context_bar.gd`
currently create: the bar row and switch host, the action row and its
overflow/more host. Modals, toasts, progress entries, and menu items remain
runtime-only under their hosts. The scene files use the existing scripts, and
every script-touched node is `unique_name_in_owner = true`. `overlay.tscn` is a
thin authored root for the existing `overlay.gd`; its modal/toast/progress
children stay in code.

- [ ] **Step 4: Refactor `editor.gd` to bind instead of build**

- `_ready()` resolves the `%` nodes, calls `_bind_shell()`, creates runtime children (SubViewport, EditorView, menus, autosave Timer, dynamic overlays), and connects signals.
- Set `theme = Kit.theme` on the `Editor` root so the Basalt applier stays the app default while standard controls keep the 0.1.5 Kit styling. Basalt controls self-draw from `BSTokens`.
- Delete the code construction of the top bar, context bar, and workspace bar;
  bind `%WorkspaceBar`, `%ContextBar`, and `%WorkspaceHost` from `editor.tscn`.
- Keep `_workspace_panel` as the runtime `workspace_panel.gd` overlay host
  until Task 5 mounts the authored `workspace_panel.tscn`. At ≥1024 dp use the
  docked `RightColumn`; below that use the overlay.
- Keep `_timeline`, `_view`, `_stage_host`, `_outliner`, `_inspector`, `_shading_panel`, `_rig_panel`, `_render_panel`, `_overlay` as live references.
- Register the floats and overlay with the existing Back router.
- Opening a float closes the other and closes any open menu. Leaving Scene closes both floats; their geometry and collapsed state persist.

- [ ] **Step 5: Implement the three-segment workspace bar and legacy mapping**

Refactor `workspace_bar.gd` and `context_bar.gd` to the same
build-if-absent / bind-only shape as the captured panels: `_ready()` calls
`_ensure_built()`, `_bind()`, then `_refresh()`. `_ensure_built()` returns
immediately when the authored children exist, so direct `.new()` tests still
build the same structure. Resolve authored nodes by unique name; do not add a
second switch, row, chip, or overflow control on top of the scene.

`workspace_bar.gd`:

```gdscript
const WORKSPACES := ["scene", "graph", "material"]
const TAB_LABELS := {"scene": "Scene", "graph": "Graph", "material": "Material"}
const COMPACT_LABELS := {"scene": "Scene", "graph": "Graph", "material": "Mat"}

func segments() -> BSSegmented
func workspace_index(id: String) -> int
func workspace_label(id: String) -> String
```

The bar instances one `BSSegmented` and keeps a 44 dp row height. Connect
`segments.selected(index)` to `workspace_tab_requested.emit(WORKSPACES[index])`
and set `segments.current` in `set_workspace(id)` because setting `current` from
code does not emit `selected`. At <600 dp swap `segments.items` to
`COMPACT_LABELS` and restore `TAB_LABELS` above it. Remove `workspace_tab(id)`,
`more_button()`, `more_workspaces_requested`, and the More menu. Keep
`visible_action_ids()` and the camera chip behavior.

`editor.gd`:

```gdscript
const CANONICAL_WORKSPACES := ["scene", "graph", "material"]
const LEGACY_WORKSPACES := {
	"shading": "material",
	"animate": "scene",
	"rig": "scene",
	"render": "scene",
}

func set_workspace(id: String, persist := true) -> void:
	var next := id if id in CANONICAL_WORKSPACES else str(LEGACY_WORKSPACES.get(id, "scene"))
	if persist:
		Prefs.set_value("ui.workspace", next)
		Prefs.set_value("editor.workspace", next)
	...
```

`workspace()` returns the canonical id. `workspace_changed` emits the canonical
id. On first read, migrate `editor.workspace` through `LEGACY_WORKSPACES`;
`ui.workspace` is the new key. `set_workspace("animate")` expands the Scene
timeline; `set_workspace("rig")`/`("render")` open the matching float after the
Scene workspace is live.

- [ ] **Step 6: Implement the float widgets**

`rig_float.gd` and `render_float.gd` own chrome only:

- 44 dp header with title, optional badge, chevron, close.
- Body hosts the existing `RigPanel` / `RenderPanel` instance via `set_content(control)`.
- Responsive width: `<600` full-width sheet-like, `600–767` 360, `768–1023`
  360–420, `≥1024` up to 480; never exceed 70 % of body height.
- `open()`, `close()`, `expanded()`, `set_expanded(bool)`, `rect()`, `set_geometry(rect)`, `content()`.
- `geometry_changed(rect)` and `expanded_changed(expanded)` signals.
- Mutual exclusion is enforced by `editor.gd`: opening one closes the other.
- While open, `editor.gd` gives the context bar that panel's existing action set.

Persist geometry under `ui.rig_float.rect` and `ui.render_float.rect`; sanitize against the current safe area on open and resize.

- [ ] **Step 7: Load `editor.tscn` per project in `main.gd`**

Replace `EditorShellScript.new()` with:

```gdscript
const EditorScene = preload("res://src/app/editor.tscn")
...
var editor := EditorScene.instantiate()
```

Keep `_host.add_child(editor)`, `_editor = editor`, the exit signal, the first-frame await, and the free-on-exit path unchanged.

- [ ] **Step 8: Update the direct-boot tests**

In `object_visuals.gd`, `media.gd`, `rig.gd`, and `graphics.gd`, replace `EditorAppScript.new()` / `EditorShellScript.new()` with an `editor.tscn` instance. Keep the same `_adopt_document(_doc)` call and assertions. In `smoke.gd`, the `_animate_pane` hook becomes `_timeline_panel`; every other hook stays. Apply the same mechanical rename across `studio/tests` in this task; do not keep an `_animate_pane` alias.

In `object_visuals.gd`, update the look-through Rig block: `set_workspace("rig")`
still maps to Scene with the Rig float open; `_workspace_panel` no longer hosts
the Rig panel. Assert `_rig_float.visible`, `_rig_float.content() ==
_rig_panel`, and that look-through hides the float while keeping its content,
then restores it on exit. Keep every reachability and protoscope assertion.

- [ ] **Step 9: Run the shell, smoke, and direct-boot suites**

```bash
for suite in shell smoke object_visuals media rig graphics; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio "res://tests/$suite.tscn" || exit 1
done
```

Expected: all exit 0 with no `FAIL`. `layout.gd` gets its new Scene assertions
in Task 5; it is not required to pass the new layout test yet.

- [ ] **Step 10: Commit**

```bash
git add studio/src/app studio/src/ui/components/workspace_bar.gd \
  studio/src/app/*.tscn studio/src/app/*.gd studio/tests
git commit -m "feat(shell): scene-authored three-workspace shell with floating Rig and Render"
```

---

## Task 5: Author the Scene workspace

**Files:**
- Modify: `studio/src/app/scene_workspace.tscn`, `studio/src/app/scene_workspace.gd`
- Create: `studio/src/ui/scenes/workspace_panel.tscn`, `transport_bar.tscn`
- Modify: `studio/src/ui/components/workspace_panel.gd`, `transport_bar.gd`
- Modify: `studio/tools/scene_checks.gd` (manifest entries)
- Modify: `studio/src/app/editor.gd`
- Modify: `studio/tests/layout.gd`, `studio/tests/shell.gd`,
  `studio/tests/timeline_workspace.gd`, `studio/tests/smoke.gd`

**Interfaces:**
- Consumes: `StageHost`, `EditorView`, `Outliner`, `Inspector`, `Timeline`, `TransportBar`, `WorkspacePanel`.
- Produces:
  - `SceneWorkspace.stage_mount() -> Control`
  - `SceneWorkspace.timeline_mount() -> Control`
  - `SceneWorkspace.timeline() -> Control`
  - `SceneWorkspace.body() -> Control`
  - `SceneWorkspace.right_column() -> Control` with `right_column_docked() -> bool`
  - `SceneWorkspace.overlay_host() -> Control`
  - `SceneWorkspace.set_timeline_expanded(expanded: bool) -> void`
  - `SceneWorkspace.timeline_expanded() -> bool`
  - `SceneWorkspace.set_right_column_docked(docked: bool) -> void`
  - `SceneWorkspace.toggle_panel(id: String) -> void` with `id` in `outliner`, `inspector`.
  - `Timeline.set_dope_only(enabled: bool) -> void` and `Timeline.mode_switch_visible() -> bool`.
  - `Timeline.transport_panel()` remains the Graph strip header; Scene uses the shell `TransportBar` for its collapsed row.

- [ ] **Step 1: Add the failing layout test**

In `studio/tests/layout.gd`, boot at 915 × 412 and assert:

```gdscript
var scene = editor._scene_workspace
_check(scene != null, "the Scene workspace scene is mounted")
_check(editor._timeline.get_parent() == scene.timeline_mount(), "the timeline is mounted in Scene")
_check(scene.stage_mount().size.y >= 160.0, "the stage keeps its 160 dp floor")
_check(not scene.timeline_expanded(), "the timeline starts collapsed on a short screen")
_check(editor._timeline.mode() == "dope", "Scene is a dope sheet")
_check(not editor._timeline.mode_switch_visible(), "Scene hides the Dope/Graph switch")
_check(editor._context_bar.action_button("graph") != null, "Scene offers the Graph action")
_check(editor._context_bar.action_button("stage_toggle") != null,
	"Scene offers the Timeline expand action")
_check(editor._transport_bar.animate_button().text == "Timeline",
	"the transport expand control names the timeline")
scene.set_timeline_expanded(true)
await get_tree().process_frame
_check(scene.timeline_expanded(), "the timeline expands")
_check(scene.timeline_mount().size.y <= 240.5, "the docked timeline respects its 240 dp cap")
```

Add the panel-host assertions in the same step:

```gdscript
_check(editor._outliner_panel.get_parent() == scene.right_column(),
	"the outliner wrapper docks in the Scene right column")
_check(editor._inspector_panel.get_parent() == scene.right_column(),
	"the inspector wrapper docks in the Scene right column")
_check(editor._outliner.get_parent() == editor._outliner_panel,
	"the captured Outliner lives inside its authored wrapper")
_check(editor._workspace_panel.get_parent() == scene.overlay_host(),
	"the narrow overlay host is mounted in Scene")
```

At 915 × 412 assert `_workspace_panel` opens as `OVERLAY` and hosts
`_outliner_panel`; at 1280 × 800 assert it is `HIDDEN`, the wrappers are docked,
and the stage is ≥480 dp wide. Reparenting must not reparent `_outliner` out of
its wrapper.

Update the old Scene-layout assertions while doing this: replace every
`_animate_pane` with `_timeline_panel`, replace `_center` parent checks with a
`_scene_workspace` ancestor/mount check (`_timeline_panel` and `_stage_host`
are in different containers), and replace every `_panel_spacer` width check
with `scene.right_column()`.

Add a 1280 × 800 case: `scene.right_column_docked()` is true, the right column reserves 300 dp, and `stage_mount().size.x >= 480`.

- [ ] **Step 2: Run the layout test and verify it fails**

Expected: failures because the Scene workspace has no timeline mount, dock, or expansion API.

- [ ] **Step 3: Author the Scene workspace tree**

```
SceneWorkspace (Control / VBoxContainer) [scene_workspace.gd]
  Body (HBoxContainer, expand)
    StageMount (Control, expand)
    RightColumn (VBoxContainer, 300 dp at ≥1024, hidden below)
      OutlinerPanel (PanelContainer — `_outliner_panel`, hosts `_outliner`)
      InspectorPanel (PanelContainer — `_inspector_panel`, hosts `_inspector`)
  WorkspaceOverlay (workspace_panel.tscn — `_workspace_panel`, hidden at ≥1024)
  BottomBand (PanelContainer — `_timeline_panel`)
    TimelineMount (Control — timeline body, above the bar)
    TransportMount (transport_bar.tscn — 44 dp collapsed header)
```

The wrappers are authored `PanelContainer`s; `_outliner` and `_inspector` are
instances of the captured `outliner_panel.tscn` / `inspector_panel.tscn`, added
inside them at runtime. The `RightColumn` and the narrow `WorkspaceOverlay` host
the same two wrapper instances. Reparent, do not duplicate. The overlay scene is
authored chrome (`Scrim`, `Panel`, `Column`, `HeaderMargin`, `Header`, `Title`,
`Badge`, `Close`, `ContentHost`); `workspace_panel.gd` gains
`_ensure_built()`/`_bind()` and keeps its current public API. Add both scenes to
`scene_checks.gd`'s manifest with their root types and required named nodes.

- [ ] **Step 4: Move the Scene behavior into `scene_workspace.gd`**

- Bind `%StageMount`, `%RightColumn`, `%WorkspaceOverlay`, `%BottomBand`,
  `%TimelineMount`, and `%TransportMount`; bind `_outliner_panel` /
  `_inspector_panel` to the authored wrappers. `_timeline_panel` is
  `%BottomBand`; `_workspace_panel` is `%WorkspaceOverlay`; free the Task 4
  code-built host when the authored one binds. Call
  `_workspace_panel.set_top_bar_height(0.0)` because SceneWorkspace already
  starts below the top bar.
- Refactor `workspace_panel.gd` and `transport_bar.gd` to
  build-if-absent / bind-only, like the Task 3 panels. The existing `.new()`
  path and public methods stay valid.
- Dock/overlay routing by width: `≥1024` docked; `600–1023` overlay ≤320; `<600` overlay width−16.
- Panel collapse state persists (`ui.scene.outliner_expanded`,
  `ui.scene.inspector_expanded`) and is restored on entry; opening one panel
  below 1024 dp closes the other.
- Timeline collapsed/expanded. `≥520` height docks `clamp(body_height * 0.38, 140, 240)`; `<520` uses a bottom drawer over 70 % of the body with a scrim and a 44 dp close row.
- Add `graph` and `stage_toggle` to the Scene context actions. `stage_toggle` maps to timeline expand/collapse; the stage is always visible. Repoint `TransportBar.animate_requested` and relabel its button `Timeline` to the same toggle.
- `Timeline.set_dope_only(true)` and `set_mode("dope")` run on Scene entry; the Dope/Graph switch and graph header are hidden. `set_mode("graph")` stays available as a compatibility API but Scene never calls it.
- The `Graph` context action switches to the Graph Editor at the current clip/segment (Task 7 wires the context; Task 5 only adds the action and test hook).
- Android Back closes the drawer, then the overlay, then the workspace.

- [ ] **Step 5: Keep the test hooks and update `_apply_shell`**

`_timeline`, `_timeline_panel`, `_scene_workspace`, `_stage_host`,
`_outliner`, `_inspector`, `_outliner_panel`, `_inspector_panel`, and
`_workspace_panel` stay. `_panel_spacer` is removed; the docked column owns its
width. `_workspace_panel` is now the authored `workspace_panel.tscn` instance,
not a second code-built host.

- [ ] **Step 6: Run the layout, shell, timeline, and smoke suites**

```bash
for suite in layout shell timeline_workspace smoke; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio "res://tests/$suite.tscn" || exit 1
done
```

- [ ] **Step 7: Commit**

```bash
git add studio/src/app/scene_workspace.tscn studio/src/app/scene_workspace.gd \
  studio/src/app/editor.gd studio/tests
git commit -m "feat(scene): author the Scene workspace layout"
```

---

## Task 6: Add the saved-graph library and project format 5

**Files:**
- Modify: `studio/src/core/animation_system.gd`
- Modify: `studio/src/core/document.gd`
- Modify: `studio/src/app/main.gd` (surface a refused format)
- Create: `studio/tests/graph_library.gd`, `studio/tests/graph_library.tscn`
- Modify: `studio/tests/graph.gd`, `studio/tests/animation.gd`, `studio/tests/capture.gd`

**Interfaces:**
- Consumes: existing `bake_cubic_segment`, `bake_curve_family_segment`, `segments_for`, `curve_segment_at`, `begin_edit`, `end_edit`.
- Produces:

```gdscript
# animation_system.gd
func graphs() -> Array
func graph(id: String) -> Dictionary
func save_graph(name: String, object_id: String, channel: String,
		start: float, end: float) -> Dictionary
func rename_graph(id: String, name: String) -> Dictionary
func delete_graph(id: String) -> Dictionary
func apply_graph(id: String, object_id: String, channel: String,
		start: float, end: float) -> Dictionary
var last_error: String

# document.gd
signal graph_library_changed
const FORMAT_VERSION := 5
func save_curve_graph(name: String, object_id: String, channel: String,
		start: float, end: float) -> Dictionary
func rename_curve_graph(id: String, name: String) -> Dictionary
func delete_curve_graph(id: String) -> Dictionary
func apply_curve_graph(graph_id: String, object_id: String, channel: String,
		start: float, end: float) -> Dictionary
var last_load_error: String
```

All mutating methods return `{"ok": bool, "id": String, "reason": String}` and set `last_error` on failure.

- [ ] **Step 1: Write the failing library test**

Create `studio/tests/graph_library.gd` covering:

```gdscript
var doc := DocumentScript.new()
doc.new_project("Graph library", "blank")
var obj := doc.add_primitive("box", Vector3.ZERO)
doc.set_fps(30)
doc.set_duration(2.0)
doc.apply_key_edits(obj, "position", [
	{"index": -1, "time": 0.0, "value": Vector3.ZERO},
	{"index": -1, "time": 1.0, "value": Vector3(10, 0, 0)},
], "Seed keys")
var baked := doc.bake_cubic_segment(obj, "position", 0.0, 1.0, 0.2, 0.8, 0.8, 0.2)
_check(baked["ok"], "the fixture bakes a cubic segment")
var start := 0.0
var end := 1.0
var saved := doc.save_curve_graph("Soft overshoot", obj, "position", start, end)
_check(saved["ok"], "save a cubic graph")
_check(doc.animation_system.graphs().size() == 1, "one saved graph")
_check(doc.animation_system.graphs()[0]["name"] == "Soft overshoot", "name round-trips")
_check(not doc.animation_system.graphs()[0].has("object"), "saved graph is channel-agnostic")
var applied := doc.apply_curve_graph(saved["id"], obj, "position", start, end)
_check(applied["ok"], "apply the saved graph")
doc.undo()
_check(doc.animation_system.graphs().size() == 1, "apply undo does not remove the library")
doc.redo()
_check(doc.animation_system.graphs().size() == 1, "redo restores the applied segment")
```

Add cases for:

- `save_curve_graph` on a baked segment returns `ok=false` and the exact baked reason;
- empty/over-48-character names are rejected;
- unknown family, missing handles, and non-finite numbers are rejected;
- rename/delete/undo;
- graph ids are unique and stable across save/load;
- `to_data()["format"] == 5` and `to_data()["graphs"]` round-trips through `load_project`;
- a format-4 project loads with an empty library;
- a format-6 project returns false from `load_project` and sets `last_load_error` to the exact newer-version message.

- [ ] **Step 2: Run it and verify it fails**

Expected: missing `save_curve_graph`/`apply_curve_graph` and no `graphs` key.

- [ ] **Step 3: Implement the library in `animation_system.gd`**

- `_graphs: Array` and `_next_graph_id: int`.
- `_sanitize_curve_graph(raw)` reuses the allowed family/preset/finite checks; strips `object`, `channel`, `start`, `end`; requires cubic handles for cubic; caps names at 48 characters.
- `save_graph` scans the active clip's `curve_segments` for the record that
  owns `(object_id, channel, start)`; refuses `baked`, missing records and
  plain spans; returns the stored record.
- `apply_graph` refuses if the graph id is missing or the target span is invalid; calls the real bake path; for cubic uses `bake_cubic_segment`, for preset uses `bake_curve_family_segment`; returns the bake result.
- `to_data()` adds `"graphs"` and `load_data()` reads it; `_clear_model()` clears it.
- `last_error` carries the concrete reason.

- [ ] **Step 4: Implement the Document wrappers and format gate**

- `Document.to_data()` copies `anim_data["graphs"]` to the project root.
- `Document._apply_data()` passes the root `"graphs"` back to `AnimationSystem`.
- `Document.load_project(data)` checks `int(data.get("format", 1)) > FORMAT_VERSION`; on refusal sets `last_load_error` and returns false before `_apply_data`.
- Each wrapper wraps the system call in `begin_edit` / `end_edit`, emits `graph_library_changed`, and returns the result.
- `main.gd` preloads `DocumentScript`, and in `_on_open_project_requested`
  checks `int(loaded.get("data", {}).get("format", 1)) > DocumentScript.FORMAT_VERSION`
  before opening the editor. On refusal it calls `_show_home_error` with
  `This project was made with a newer version of Kinema.` and returns without
  creating an editor. `editor.open_loaded` also refuses a false
  `Document.load_project` result and keeps the previous state.

- [ ] **Step 5: Run the graph library, graph, animation, and capture suites**

```bash
for suite in graph_library graph animation capture; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio "res://tests/$suite.tscn" || exit 1
done
```

- [ ] **Step 6: Commit**

```bash
git add studio/src/core/animation_system.gd studio/src/core/document.gd studio/src/app/main.gd \
  studio/tests/graph_library.gd studio/tests/graph_library.tscn studio/tests
git commit -m "feat(animation): add saved curve graphs and project format 5"
```

---

## Task 7: Build the Graph Editor workspace

**Files:**
- Create: `studio/src/ui/scenes/graph_tracks_panel.tscn`, `graph_tracks_panel.gd`
- Create: `studio/src/ui/scenes/saved_graphs_panel.tscn`, `saved_graphs_panel.gd`
- Modify: `studio/src/app/graph_workspace.tscn`, `graph_workspace.gd`
- Modify: `studio/tools/scene_checks.gd` (manifest entries)
- Modify: `studio/src/app/editor.gd`
- Modify: `studio/src/ui/timeline.gd` (strip mode, reparenting hooks)
- Modify: `studio/tests/graph.gd`, `studio/tests/timeline_workspace.gd`,
  `studio/tests/ui_scenes.gd`

**Interfaces:**
- Consumes: `SegmentGraph`, `Timeline`, `AnimationSystem.graphs()`.
- Produces:
  - `GraphWorkspace.set_context(object_id: String, channel: String, span: Dictionary) -> void`
  - `GraphWorkspace.context_span() -> Dictionary`
  - `GraphWorkspace.canvas_mount() -> Control`
  - `GraphWorkspace.timeline_mount() -> Control`
  - `GraphWorkspace.tracks_panel() -> Control`
  - `GraphWorkspace.saved_graphs_panel() -> Control`
  - `Editor.select_graph_context(object_id: String, channel: String, span: Dictionary = {}) -> void`
  - `Timeline.set_strip_mode(enabled: bool) -> void`
  - `Timeline.detach_segment_graph() -> Control`
  - `Timeline.attach_segment_graph() -> void`
  - `Timeline.strip_expanded() -> bool`
  - `Timeline.set_strip_expanded(expanded: bool) -> void`

- [ ] **Step 1: Write the failing Graph Editor test**

In `studio/tests/graph.gd`, after booting the editor:

```gdscript
editor.set_workspace("graph")
await get_tree().process_frame
var graph = editor._graph_workspace
_check(graph != null, "the Graph workspace is mounted")
_check(editor._viewport_host == null or not editor._viewport_host.visible,
	"the Graph workspace has no visible viewport")
_check(graph.canvas_mount().get_child_count() == 1, "the SegmentGraph is reparented into the canvas")
_check(graph.timeline_mount().get_child_count() == 1, "the Timeline is reparented into the strip")
_check(editor._timeline.get_parent() == graph.timeline_mount(), "there is one timeline instance")
_check(editor._timeline.strip_expanded() == false, "the strip starts collapsed")
_check(graph.tracks_panel().channel_count() >= 0, "the tracks panel reads the document")
```

Add the Scene `Graph` action test:

```gdscript
editor.set_workspace("scene")
await get_tree().process_frame
var graph_action = editor._context_bar.action_button("graph")
_check(graph_action != null, "Scene still offers the Graph action")
graph_action.pressed.emit()
await get_tree().process_frame
_check(editor.workspace() == "graph", "Graph opens the Graph Editor")
_check(editor._timeline.get_parent() == graph.timeline_mount(), "Graph mounts the one timeline")
```

Add the state-preservation test across every workspace order. Select a span in
Graph, record `editor._timeline.selected_span()`, `editor._timeline.viewport_span()`,
`editor._timeline.mode()`, and the instance IDs of `editor._timeline` and
`editor._timeline.segment_graph()`. Then walk all six orders of `scene`, `graph`, `material`
(`scene→graph→material`, `scene→material→graph`, `graph→scene→material`,
`graph→material→scene`, `material→scene→graph`, `material→graph→scene`), and
after each step assert both instances are still valid, the timeline has exactly
one parent mount, and the selected span, view window and mode are unchanged.

- [ ] **Step 2: Run it and verify it fails**

Expected: missing `_graph_workspace`, strip mode, and mounts.

- [ ] **Step 3: Author the Graph workspace tree**

```
GraphWorkspace (HBox/VBox) [graph_workspace.gd]
  Body (HBoxContainer, expand)
    TracksPanel (graph_tracks_panel.tscn, 220 dp, collapsible)
    CanvasMount (Control, expand)
    LibraryPanel (saved_graphs_panel.tscn, 280 dp, collapsible)
  StripMount (Control, 44/132 dp)
```

The context bar actions stay in `editor.gd`: channel, component, Ease/Value/Speed, add key, save graph, fit, more.

Responsive columns: at `<600` dp the tracks and library panels become
single-at-a-time overlays with a scrim; at `600–767` use 200/240 dp, at
`768–1023` 220/260, and at `≥1024` 220/280. Both collapse to their 44 dp header
and persist `ui.graph_tracks_expanded` / `ui.graph_library_expanded`.

- [ ] **Step 4: Add strip mode to `Timeline`**

- `set_strip_mode(true)` keeps the clip selector and transport row, hides Scene-only controls, and sets the body to the dope rows.
- `detach_segment_graph()` removes the `SegmentGraph` from the timeline without freeing it; `attach_segment_graph()` restores it.
- `set_strip_expanded()` changes the strip height 44 ↔ 132 and persists `ui.graph_strip_expanded`.
- The strip exposes real row hit tests for Task 8.

- [ ] **Step 5: Implement the Tracks panel**

Read `doc.objects` and `doc.get_channel_keys(id, channel)`; one row per object with its position/rotation/scale key counts. Selecting a row calls `editor._select_graph_context(object_id, channel)`. No new document data.

- [ ] **Step 6: Implement the Saved Graphs panel**

Read `doc.animation_system.graphs()`; one card per graph with name and a mini curve drawn from the record. Cards expose `graph_id()`, `set_apply_enabled(enabled, reason)`, and the Task 8 drag payload. Rename/Delete live in a 44 dp overflow menu.

- [ ] **Step 7: Reparent, do not rebuild**

`editor.gd` keeps one `_timeline` and one `_segment_graph`. On workspace switch:

- Scene: attach `SegmentGraph` back to `Timeline`, mount `Timeline` in `SceneWorkspace.timeline_mount()`.
- Graph: detach `SegmentGraph` into `GraphWorkspace.canvas_mount()`, mount `Timeline` in `GraphWorkspace.timeline_mount()`.
- Material: hide both; keep them alive under the previous mount.

- [ ] **Step 8: Run the graph, timeline, shell, and ui-scenes suites**

```bash
for suite in graph timeline_workspace shell ui_scenes; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio "res://tests/$suite.tscn" || exit 1
done
```

- [ ] **Step 9: Commit**

```bash
git add studio/src/ui/scenes/graph_tracks_panel.* studio/src/ui/scenes/saved_graphs_panel.* \
  studio/src/app/graph_workspace.* studio/src/app/editor.gd studio/src/ui/timeline.gd \
  studio/tests
git commit -m "feat(graph): add the scene-authored Graph Editor workspace"
```

---

## Task 8: Assign saved graphs from the Scene timeline

**Files:**
- Modify: `studio/src/ui/components/transport_bar.gd`,
  `studio/src/ui/scenes/transport_bar.tscn`
- Modify: `studio/src/ui/scenes/saved_graphs_panel.gd`
- Modify: `studio/src/ui/timeline.gd`
- Modify: `studio/src/app/graph_workspace.gd`
- Modify: `studio/src/app/editor.gd`
- Modify: `studio/tests/graph.gd`, `studio/tests/graph_library.gd`,
  `studio/tests/shell.gd`, `studio/tests/ui_scenes.gd`

**Interfaces:**
- Consumes: `Document.apply_curve_graph`, `Timeline.selected_span()`,
  `Timeline.span_at_row()`, `Editor._save_graph_with_name`, the Task 7
  `GraphWorkspace.saved_graphs_panel()` and `Timeline` strip seams.
- Produces:
  - `TransportBar.assign_graph_requested` signal,
    `TransportBar.set_assign_enabled(enabled, reason)`,
    `TransportBar.assign_button() -> Button`.
  - `Timeline.has_drop_target() -> bool`
  - `Timeline.drop_reason() -> String`
  - `Timeline.drop_availability_changed(available: bool, reason: String)`
  - `SavedGraphsPanel.set_drop_available(available: bool, reason: String) -> void`
  - `SavedGraphsPanel.card(id: String) -> Control`
  - `SavedGraphsPanel.set_picker_mode(enabled: bool) -> void`
  - `Editor._apply_saved_graph(id: String, span := {}) -> Dictionary`
  - `Editor.open_graph_picker() -> void`, `Editor.close_graph_picker() -> void`
  - drag payload `{"type": "kinema_curve_graph", "id": String}`

- [ ] **Step 1: Write the failing assignment and drag test**

In `studio/tests/graph.gd`, seed a real cubic source segment and save it as
the graph, then re-bake that span into a differently-shaped cubic target and
select it (assignment needs a live segment; an empty span must refuse):

```gdscript
editor.set_workspace("scene")
editor._set_timeline_expanded(true)
editor.select_graph_context(obj, "position", {"start": start, "end": end})
await get_tree().process_frame
_check(editor._transport_bar.assign_button() != null,
	"the Scene transport exposes the Assign graph control")
_check(not editor._transport_bar.assign_button().disabled,
	"a selected segment enables Assign graph")
editor.open_graph_picker()
await get_tree().process_frame
_check(editor._workspace_panel.visible,
	"the saved-graph picker opens in the Scene overlay host")
var picker := editor._workspace_panel.content() as Control
_check(picker != null and picker.card(saved_id) != null,
	"the picker lists the real saved graph cards")
picker.card(saved_id).emit_signal("selected", saved_id)
await get_tree().process_frame
var applied := doc.curve_segment_at(obj, "position", start)
_check(applied.get("family", "") == "cubic" \
		and absf(float(applied.get("x1", -1.0)) - 0.2) < 0.000001,
	"the picked graph writes its saved cubic shape onto the selected segment")
_check(not editor._workspace_panel.visible, "picking closes the picker")
doc.undo()
var restored := doc.curve_segment_at(obj, "position", start)
_check(restored.get("family", "") == "cubic" \
		and absf(float(restored.get("x1", -1.0)) - 0.42) < 0.000001,
	"one undo restores the prior cubic segment")
```

Applying a saved cubic graph keeps the target `family` `cubic` and writes the
saved handles; applying a saved preset graph writes `family` `preset`. Only an
engine-ease bake writes `baked`. Assert those real contracts.

Add the separate states:

- no selected span: `assign_button().disabled` is true and the tooltip is
  exactly `Select a segment first`; pressing it does not open the picker and
  does not mutate the document.
- picker cancel/scrim: closes without mutation.
- picker over an open Scene tree overlay: closing the picker restores that
  overlay's content and `OVERLAY` mode; the close handler must not hide the
  restored overlay. The same holds for Android Back.
- Graph Editor library with no span: the saved card exists, is selectable,
  Rename/Delete are available, and the card has no tap-apply behavior.
- collapsed Graph strip: `Timeline.has_drop_target()` is false and
  `drop_reason()` is exactly
  `Expand the timeline and select a clip segment to apply a graph.`
- expanded Graph strip with a channel that has segments: `has_drop_target()`
  is true; `card._get_drag_data(Vector2.ZERO)` returns the payload; a real
  `span_at_row()` drop resolves the row and calls the same apply path.
- invalid payload type or a drop outside a dope row is refused without a
  document mutation.

- [ ] **Step 2: Run it and verify it fails**

- [ ] **Step 3: Implement drop availability in `Timeline`**

`has_drop_target()` is true only when strip mode is expanded, a clip is active,
and the selected channel has at least one segment. `drop_reason()` returns, in
order:

- `Expand the timeline and select a clip segment to apply a graph.` when the
  strip is collapsed or not in strip mode;
- `No clip` when no clip is active;
- `The channel has no keys.` when the selected channel has no segments;
- `Unknown channel.` for an invalid channel.

Emit `drop_availability_changed(available, reason)` when any input changes and
only when the pair changes. The selected span is not part of drag availability;
a drop resolves its own row through `span_at_row()`.

- [ ] **Step 4: Add the Scene assign control and picker**

- Authored `transport_bar.tscn` gains a 44 dp Assign graph button (icon plus
  accessible name); `TransportBar` exposes the signal, enable state, reason and
  `assign_button()`. Keep Play/Pause, skip, timecode, assign and expand in that
  row.
- `Editor.open_graph_picker()` mounts a `saved_graphs_panel.tscn` instance in
  the existing Scene `_workspace_panel` overlay host with title `Assign graph`,
  sets `doc`, `set_picker_mode(true)`, connects `graph_selected` guarded, and
  opens the overlay. The picker is a read-only view; Rename/Delete are hidden
  in picker mode.
- The picker always opens in overlay mode, even when the Scene right column is
  docked. Save the host's previous content and mode before mounting; restore
  them on close so an open Scene tree/Inspector overlay is not lost. A
  `_graph_picker_open` flag keeps `_apply_shell()` from hiding the picker on a
  resize.
- Every close path runs the same cleanup: the panel header close, the scrim,
  Android Back, and a successful apply. `_close_workspace_panel` and
  `_on_workspace_panel_closed` call `close_graph_picker()` before the normal
  panel close so the transient picker signal is disconnected exactly once.
- `close_graph_picker()` closes the overlay, disconnects the transient picker
  signal, restores the previous content/mode, and leaves the Scene selection
  untouched. Back precedence: picker overlay closes before any workspace
  change.
- The picker card tap calls `Editor._apply_saved_graph(id, _timeline.selected_span())`.
  With no span the picker cannot open; the button reason is
  `Select a segment first`.

- [ ] **Step 5: Route apply through `Document` once**

`Editor._apply_saved_graph(id, span := {})`:

- resolves an empty `span` from `_timeline.selected_span()`; returns
  `{"ok": false, "reason": "Select a segment first"}` when it is still empty;
- calls `doc.apply_curve_graph(id, object_id, channel, start, end)` exactly
  once; the Document wrapper owns the single `begin_edit`/`end_edit` pair;
- on failure shows the existing overlay toast with the document reason and
  returns the document result;
- on success lets the existing document signals refresh the timeline, graph
  and library, closes the picker, and returns the result.

No second edit wrapper, no manual history snapshot, no duplicate undo entry.

- [ ] **Step 6: Make the Saved Graphs panel library-only**

- Remove span-based tap-to-apply gating from cards. Tap selects/highlights and
  emits `graph_selected`; it does not apply.
- `set_drop_available(available, reason)` mutes drag only, stores the reason,
  and leaves Rename/Delete always available. Repeated calls with identical
  values are idempotent.
- `_get_drag_data` returns the payload plus the existing name/mini-curve
  preview when `has_drop_target()` is true; empty otherwise.
- `set_picker_mode(true)` hides the panel header/chevron, disables drag and
  overflow, and keeps the real cards and empty state.
- `GraphWorkspace` connects `Timeline.drop_availability_changed` guarded to
  `SavedGraphsPanel.set_drop_available` and pushes the current availability
  after every re-bind/reparent. It still never references `Editor` or
  `Document`.

- [ ] **Step 7: Run the graph and graph-library suites**

```bash
for suite in graph graph_library shell ui_scenes; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio "res://tests/$suite.tscn" || exit 1
done
```

Also run `timeline_workspace` and `smoke`; record the results.

- [ ] **Step 8: Commit**

```bash
git add studio/src/ui/components/transport_bar.gd \
  studio/src/ui/scenes/transport_bar.tscn \
  studio/src/ui/scenes/saved_graphs_panel.gd studio/src/ui/timeline.gd \
  studio/src/app/graph_workspace.gd studio/src/app/editor.gd studio/tests
git commit -m "feat(graph): assign saved graphs from the timeline"
```

---

## Task 9: Compact the Scene chrome into one top row

**Files:**
- Modify: `studio/src/app/editor.tscn`, `studio/src/app/editor.gd`
- Modify: `studio/src/ui/components/workspace_bar.gd`,
  `studio/src/ui/scenes/workspace_bar.tscn`
- Modify: `studio/src/ui/components/context_bar.gd`,
  `studio/src/ui/scenes/context_bar.tscn`
- Modify: `studio/src/app/scene_workspace.gd`,
  `studio/src/app/scene_workspace.tscn`
- Modify: `studio/tools/scene_checks.gd`
- Modify: `studio/tests/shell.gd`, `studio/tests/layout.gd`,
  `studio/tests/graph.gd`, `studio/tests/timeline_workspace.gd`,
  `studio/tests/ui_scenes.gd`, `studio/tests/smoke.gd`

**Interfaces:**
- Consumes: the Task 4 `WorkspaceBar`/`ContextBar`, the Task 5 Scene
  workspace panel toggles, the `2026-11-14` feedback rulings.
- Produces:
  - `WorkspaceBar.tool_host() -> ScrollContainer` and an authored `%ToolHost`
    between the workspace switch and the project cluster.
  - One top row: the same authored `ContextBar` instance is reparented from
    `editor.tscn`'s `Layout` into `%ToolHost` after ready.
  - `SceneWorkspace.set_panel_hidden(id: String, hidden: bool) -> void`,
    `SceneWorkspace.panel_hidden(id: String) -> bool`,
    `SceneWorkspace.right_column_visible() -> bool`.
  - Prefs `ui.scene.outliner_hidden = false`,
    `ui.scene.inspector_hidden = false`.

- [ ] **Step 1: Write the failing one-row chrome test**

In `studio/tests/shell.gd`:

```gdscript
var row := editor._workspace_bar
_check(row.size.y <= 44.5, "the top bar is one 44 dp row")
_check(editor._context_bar.get_parent() == row.tool_host(),
	"the tool strip lives inside the top bar")
_check(row.tool_host().horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED,
	"the tool strip scrolls horizontally")
_check(row.divider().visible and row.divider().size.x <= 1.5,
	"a 1 px divider separates workspaces from tools")
_check(row.workspace_switch_width() <= 260.0,
	"the workspace selector stays narrow")
_check(not editor._context_bar.visible_action_ids().has("graph"),
	"the Scene tool strip does not duplicate the Graph workspace")
_check(not editor._context_bar.visible_action_ids().has("stage_toggle"),
	"the Scene tool strip does not duplicate the timeline chevron")
_check(editor._context_bar.action_button("add").text.is_empty(),
	"the Add tool is icon-only like the rest")
```

Add: at 915×412 the viewport body is taller than the pre-merge baseline by
one 44 dp band; at 360 dp the tool strip still has a positive scroll width,
`editor._context_bar.overflow_visible()` is false (tools scroll, they do not
collapse into More), and the workspace switch is `Scene/Graph/Mat`; icon-only
buttons keep accessible names/tooltips.

Add the right-column hide test at 1280×800 so the column is docked:

```gdscript
editor.set_workspace("scene")
await get_tree().process_frame
var before := editor._stage_host.size.x
editor._scene_workspace.set_panel_hidden("outliner", true)
editor._scene_workspace.set_panel_hidden("inspector", true)
await get_tree().process_frame
_check(not editor._scene_workspace.right_column_visible(),
	"hiding both Scene panels releases the dock")
_check(editor._stage_host.size.x > before,
	"the viewport reclaims the dock width")
_check(not editor._context_bar.action_button("scene_tree").button_pressed,
	"the top tool strip reflects the hidden outliner")
```

- [ ] **Step 2: Run it and verify it fails**

- [ ] **Step 3: Merge the two rows**

- Author `%ToolHost` inside `workspace_bar.tscn`'s `Row`, after `%SwitchHost`
  and before the project cluster. It is a `ScrollContainer` with horizontal
  scrolling only, 44 dp high. `ContextBar` is reparented directly under it as
  its single child; no intermediate row is needed.
- Add the 1 px `%Divider` (`ColorRect`, `Kit.BORDER`) between the switch and
  `%ToolHost`.
- Remove the `Spacer` node and its expansion from the merged layout (the
  scroll area takes the flexible space). The project cluster stays
  right-aligned. Keep the direct `.new()` fallback building the same nodes.
- Keep the authored `ContextBar` instance in `editor.tscn`; in `Editor._ready`
  reparent that single `_context_bar` instance into
  `_workspace_bar.tool_host()` with a parent check so it is idempotent across
  tests that call `_ready` twice. Do not rebuild it in code; it must stay
  editable in the Godot editor.
- Keep the 44 dp touch / 32 dp desktop heights and the existing safe-area
  behavior. The merged strip is the only tool presentation: call
  `_context_bar.set_available_width(-1)` (or equivalent) so its own overflow
  menu never hides tools into `More`; the horizontal scroll owns overflow.

- [ ] **Step 4: Narrow the workspace selector and unify the tools**

- Keep the selector at its natural minimum width and never let it expand to
  fill the row. `BSSegmented` distributes its segments equally, so target a
  total of at most 260 dp touch (the compact `Scene/Graph/Mat` labels below
  600 dp make it smaller); do not patch the Basalt control for unequal widths.
- All Scene tool actions are icon-only with accessible names/tooltips. Remove
  the text from `Add`; remove the `graph` action and the `stage_toggle`
  (Timeline) action from the Scene action set. They duplicate the workspace
  segment and the transport chevron. Graph keeps its own workspace-specific
  actions.
- Keep the Outliner (`scene_tree`) and Inspector toggles in the Scene tool
  strip and rewire them to `SceneWorkspace.set_panel_hidden`; persist the new
  prefs. A hidden panel releases its width; when both are hidden the right
  column is 0 dp and the stage expands. Restore from the same toggles.
- Update every test that asserted the removed `graph`/`stage_toggle` actions to
  assert the workspace segment/transport chevron instead; no assertion is
  deleted without an equal-or-stronger replacement.

- [ ] **Step 5: Update the scene contract**

Add `%Divider` and `%ToolHost` to the `workspace_bar.tscn` manifest in
`scene_checks.gd`; remove the retired `Spacer` entry. The authored
`ContextBar` remains an `editor.tscn` child in the scene file and is hosted
by code after ready. Add the full-hide states to the Scene workspace
manifest.

- [ ] **Step 6: Run the shell, layout, graph and ui-scenes suites**

```bash
for suite in shell layout graph timeline_workspace ui_scenes smoke; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio "res://tests/$suite.tscn" || exit 1
done
```

The layout suite must show the viewport gaining one 44 dp band; capture the
before/after body height in the report.

- [ ] **Step 7: Commit**

```bash
git add studio/src/app/editor.tscn studio/src/app/editor.gd \
  studio/src/app/scene_workspace.gd studio/src/app/scene_workspace.tscn \
  studio/src/ui/components/workspace_bar.gd \
  studio/src/ui/scenes/workspace_bar.tscn \
  studio/src/ui/components/context_bar.gd \
  studio/src/tools/scene_checks.gd studio/tests
git commit -m "feat(shell): merge the workspace selector and tools into one row"
```

---

## Task 10: Rebuild the Scene timeline shallow and single-channel

**Files:**
- Modify: `studio/src/ui/timeline.gd`
- Modify: `studio/src/ui/components/transport_bar.gd`,
  `studio/src/ui/scenes/transport_bar.tscn`
- Modify: `studio/src/app/scene_workspace.gd`
- Modify: `studio/src/app/editor.gd`
- Modify: `studio/src/core/prefs.gd`
- Modify: `studio/tools/scene_checks.gd`
- Modify: `studio/tests/timeline_workspace.gd`, `studio/tests/shell.gd`,
  `studio/tests/graph.gd`, `studio/tests/layout.gd`,
  `studio/tests/ui_scenes.gd`, `studio/tests/smoke.gd`

**Binding rulings from the current code (not optional):**

- The expanded Scene band is `clamp(workspace_height * 0.30, 120, 180)` dp;
  collapsed is the 44 dp shell transport row. Delete `TIMELINE_FLOOR`,
  `TIMELINE_CEIL` and `DRAWER_FRACTION`, and stop adding the 44 dp transport
  row to an expanded height. The short-window drawer stays a drawer, but its
  band uses the same shallow formula.
- `SceneWorkspace` owns the band height and the shell transport visibility.
  `set_timeline_expanded(true)` shows the Timeline mount and hides
  `%TransportMount`; collapsing reverses both. `Editor._apply_shell()` must
  write `_transport_bar.visible = scene and not _timeline_expanded`, never a
  bare `scene`, so leaving camera look-through does not resurrect a second
  transport row.
- In Scene the Timeline chevron (`close_requested`) collapses the whole band
  through `Editor._set_timeline_expanded(false)`. It must not call
  `set_sheet_visible()` and leave a half-open band.
- Expanded Scene has exactly one transport row: the Timeline's own row with
  Play/Pause, Skip, timecode, AddKey, Assign graph and collapse. The shell
  `TransportBar` is hidden. Collapsed Scene has exactly one transport row: the
  shell `TransportBar` with Play, Skip, timecode, AddKey, Assign graph and the
  icon-only expand chevron; the Timeline node itself is hidden.
- The Timeline transport loses loop, snap, delete key, fit, FPS and the
  duration chip entirely. Those controls move to the Scene top strip and call
  the same `Timeline`/`Document` operations. The pane-header clip/previous/
  next controls stay for the Graph strip; Scene hides the whole pane header,
  so they cannot duplicate the top strip there.
- `set_dope_only(true)` forces `_mode = "dope"` and refuses
  `set_mode("graph")` while enabled. It hides the whole pane header
  (`_pane_header_panel`/`_merged_header_panel`), the graph header, the
  Dope/Graph tabs, the channel/component controls and `_segment_label`, so no
  `Cube · Position` or `Ease/Value/Speed/Key` row can appear in Scene.
- `_visible_channel` is restored from `ui.timeline.channel` and validated
  against `doc.CHANNELS`. `set_visible_channel()` persists the value with a
  change guard and calls `set_channel()` in Scene/strip mode; `set_channel()`
  always keeps `_visible_channel` in sync. Only Scene and the Graph strip are
  single-channel; a standalone non-strip Timeline keeps its three rows.
- One visible channel row in Scene/strip. `_row_h` fills the real sheet height
  with no old 20 dp floor, 34 dp cap or 60 dp minimum; `span_at_row()` and
  `_press_sheet()` iterate `_visible_channels()`. In dope-only the ruler is at
  most 32 dp, so the 120 dp band floor still leaves a useful row.
- `Timeline._sheet.custom_minimum_size.y` must be 0 in dope-only, and
  `set_strip_mode(false)` must restore 0 while `_dope_only` is true (today it
  restores 96). `set_dope_only(false)` restores the full-view 96 dp.
- The Graph strip keeps its own 44 dp transport row while collapsed
  (`transport_row_visible() == true`). "Hide the row when collapsed" is
  Scene-only because Scene hides the whole Timeline node.
- The shell Animate action becomes a 44 dp icon-only control (`chevron-up`,
  tooltip/accessible name "Expand the Scene timeline") with no `Timeline`
  text and no 96 dp width, in both the authored scene and the `.new()`
  fallback. It exists only while the band is collapsed.
- Tests that assert the old 0.38/140/240 heights, the 70 % drawer, a visible
  expanded shell transport, a 44 dp Scene pane header, transport-owned
  FPS/delete/fit, or Scene `set_mode("graph")` must be replaced by
  equal-or-stronger assertions in the same commit, not deleted.

**Interfaces:**
- Consumes: the Task 8 `TransportBar.assign_graph_requested`, the Task 9
  merged tool strip, `Timeline.selected_span()`/`span_at_row()`.
- Produces:
  - `Timeline.set_visible_channel(channel: String) -> void`
  - `Timeline.visible_channel() -> String`
  - `Timeline.visible_channel_count() -> int` (1 in Scene and Graph strip,
    3 in a standalone non-strip Timeline)
  - `Timeline.graph_header_visible() -> bool`
  - `Timeline.transport_row_visible() -> bool`
  - `Timeline.skip_requested` and `Timeline.assign_graph_requested` signals,
    plus `Timeline.set_assign_enabled(enabled, reason)` and
    `skip_button()`/`assign_button()` getters.
  - `Timeline.duration_changed(value)` and the existing `fps_changed(value)`
    so the top-strip labels stay current.
  - `Timeline.toggle_loop()/loop_enabled()`,
    `toggle_snap()/snap_enabled()`,
    `delete_selected_key()/can_delete_key()`,
    `open_clip_menu(anchor)`, `step_segment(direction)`,
    `open_fps_menu(anchor)/fps_text()`,
    `open_duration_row()/duration_text()`.
  - Prefs `ui.timeline.channel = "position"` with enum
    `["position", "rotation", "scale"]`.
  - Scene top-strip actions: `channel_position`, `channel_rotation`,
    `channel_scale`, `loop`, `snap`, `delete_key`, `fit`, `clip`,
    `prev_segment`, `next_segment`, `fps`, `duration`. All are icon-only
    except the FPS and duration text values.

- [ ] **Step 1: Write the failing shallow-timeline tests**

Pin `Prefs.set_value("ui.timeline.channel", "position")` before the editor or
Timeline is constructed; a later boot proves the restore path.

In `studio/tests/timeline_workspace.gd`:

```gdscript
editor.set_workspace("scene")
editor._set_timeline_expanded(true)
await get_tree().process_frame
var timeline := editor._timeline
var expected_band := clampf(editor._scene_workspace.size.y * 0.30, 120.0, 180.0)
_check(absf(editor._scene_workspace.timeline_mount().size.y
	- expected_band) <= 1.0,
	"the expanded Scene band is the shallow 30% clamp")
_check(timeline.visible_channel_count() == 1,
	"Scene shows exactly one channel row")
_check(timeline.visible_channel() == "position",
	"Position is the default visible channel")
_check(not timeline.graph_header_visible(),
	"the Cube · Position / Ease/Value/Speed/Key header is gone in Scene")
_check(absf(timeline.size.y - expected_band) <= 1.0,
	"the expanded timeline stays shallow")
_check(not editor._transport_bar.visible,
	"the shell transport bar hides while the timeline is expanded")
_check(timeline.transport_row_visible(),
	"the timeline's own transport row is the only transport")
_check(timeline.skip_button() != null and timeline.assign_button() != null,
	"the one transport keeps skip and Assign graph")
var transport_actions: Array[String] = []
for node in timeline.transport_panel().find_children(
		"*", "BaseButton", true, false):
	transport_actions.append(str(node.get_meta("action_id", "")))
_check(not ("fps" in transport_actions)
	and not ("trash-2" in transport_actions),
	"FPS and delete moved out of the timeline transport")
_check(not ("repeat" in transport_actions)
	and not ("magnet" in transport_actions),
	"loop and snap moved to the top strip")
_check(editor._context_bar.action_button("channel_rotation") != null,
	"the tool strip exposes the channel switcher")
editor._context_bar.action_button("channel_rotation").pressed.emit()
await get_tree().process_frame
_check(timeline.visible_channel() == "rotation",
	"the channel switches quickly")
_check(Prefs.get_value("ui.timeline.channel") == "rotation",
	"the channel choice persists")
timeline.set_dope_only(true)
timeline.set_mode("graph")
_check(timeline.mode() == "dope" and not timeline.graph_header_visible(),
	"dope-only Scene refuses graph mode and keeps its header hidden")
editor._set_timeline_expanded(false)
await get_tree().process_frame
_check(editor._transport_bar.visible
	and editor._transport_bar.size.y <= 44.5,
	"collapsing returns the one 44 dp shell transport row")
_check(not timeline.visible, "the Timeline node is hidden when collapsed")
```

Add: `span_at_row()` resolves only the visible channel row; the row label and
key hit rects use `visible_channel()`; the channel pref restores on a fresh
boot; `ui.timeline.channel` rejects an invalid value; the Graph strip also
shows one channel and keeps its own 44 dp transport while collapsed; a
standalone non-strip Timeline still shows three channels. Assert every moved
control in the Scene tool strip and exercise it: loop/snap toggle the
document, delete removes a selected key, fit restores the whole view, clip
opens the clip/layer menu, prev/next step segments, FPS opens the rate menu and
updates the label, duration expands the band and opens the duration row. Assert no `Cube ·
Position` or `Ease/Value/Speed/Key` control is visible in Scene at 915×412 or
360 dp, and no pane header or segment label is visible.

- [ ] **Step 2: Run the tests and verify they fail**

- [ ] **Step 3: Make the timeline single-channel and shallow**

- Add `_visible_channel` (default `"position"`, restored from
  `ui.timeline.channel` and validated against `doc.CHANNELS`). Replace every
  `doc.CHANNELS` iteration in drawing, geometry, hit tests, label rows and
  `span_at_row()` with `_visible_channels()`, which returns exactly one
  channel in Scene and strip mode and `doc.CHANNELS` in a standalone non-strip
  Timeline.
- One channel row: remove the Scene `CHANNELS` caption and the 3-row list;
  draw the compact ruler plus one row. `_row_h` fills the available body
  height with no old floors/caps. `set_visible_channel()` persists
  `ui.timeline.channel` with a change guard, calls `set_channel()` in
  Scene/strip, and refreshes the sheet.
- In `set_dope_only(true)` force `_mode = "dope"`, refuse graph mode, hide the
  pane header, graph header, merged header, tabs, channel/component controls
  and `_segment_label`, and set `_sheet.custom_minimum_size.y = 0`.
  `set_dope_only(false)` restores the full-view header and 96 dp sheet.
  `set_strip_mode(false)` must not restore 96 while dope-only.
- Keep `open_duration_row()` usable from the top strip. If the band is
  collapsed, the duration action expands it first; the duration row replaces
  the sheet body and must fit inside the shallow band.
- Expanded dock height becomes `clamp(workspace_height * 0.30, 120, 180)`;
  stage keeps its 160 dp floor. Collapsed stays 44 dp. Persist expansion as
  today. Short windows keep the drawer scrim, tall windows dock the band.

- [ ] **Step 4: One transport and the moved controls**

- The Timeline transport keeps only Play/Pause, Skip, timecode, AddKey,
  Assign graph and expand/collapse. Add `skip`, `assign_graph_requested`,
  `set_assign_enabled()` and the matching buttons; the Assign button starts
  disabled with the real "Select a segment first" reason. Remove loop, snap,
  delete key, fit, FPS and the duration chip from the transport and remove
  their obsolete getters, flags and responsive hiding.
- `SceneWorkspace.set_timeline_expanded` hides the shell `TransportBar` while
  expanded and restores it when collapsed; `Editor._apply_shell` respects the
  expansion flag. No timecode, play or fit is rendered twice. In Scene the
  chevron calls `_set_timeline_expanded(false)`.
- Add the remaining Scene actions to the Task 9 tool strip: loop, snap,
  delete key, fit, clip selector, previous/next segment, FPS and duration,
  plus the P/R/S channel switcher. Tool actions are icon-only; FPS/duration
  are text values. They call the same `Timeline`/`Document` operations as the
  old header controls. Channel actions mark the active one; loop/snap toggles
  mark their document state; delete is enabled only for a selected key; the
  FPS and duration labels refresh when the document changes (connect
  `fps_changed` and the new `duration_changed` to the strip-state refresh).
- Update the shell transport: Animate is a 44 dp icon-only `chevron-up`
  control with the accessible "Expand the Scene timeline" name, no text and
  no 96 dp width, in the authored scene and the fallback.
- Remove the old in-timeline buttons/handlers for the moved controls only
  after the tool-strip actions pass the same assertions. No behavior is lost.

- [ ] **Step 5: Update authored manifests and tests**

Update `scene_checks.gd` for the authored transport's Assign/Animate
contract. Update every test that asserted the old 3-channel rows,
`Cube · Position`, `Ease/Value/Speed/Key` in Scene, the visible expanded shell
transport, a Scene pane header, transport-owned FPS/delete/fit, Scene
`set_mode("graph")`, or the old 0.38/140/240 heights/70 % drawer. This includes
`smoke`'s direct `duration_chip()` press path: drive `open_duration_row()` or
the top-strip duration action instead. Keep
equal-or-stronger replacements, including the new band height and
drawer/dock behavior at 915×412, 800×360 and 1280×800. The 360×640 transport
overflow failures recorded for Task 9 are expected to clear once the transport
drops six controls; if any remain, report them instead of weakening the
assertion.

- [ ] **Step 6: Run the timeline, shell, graph, layout and ui-scenes suites**

```bash
for suite in timeline_workspace shell graph layout ui_scenes smoke; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio "res://tests/$suite.tscn" || exit 1
done
```

Record the expanded-timeline height before/after, the visible row count, the
one-row transport contents and the top-strip actions in the report.

- [ ] **Step 7: Commit**

```bash
git add studio/src/ui/timeline.gd \
  studio/src/ui/components/transport_bar.gd \
  studio/src/ui/scenes/transport_bar.tscn \
  studio/src/app/scene_workspace.gd studio/src/app/editor.gd \
  studio/src/core/prefs.gd studio/tools/scene_checks.gd studio/tests
git commit -m "feat(timeline): show one channel in a shallow timeline"
```

---

## Parallel execution after Task 10

Tasks 11–16 are six workstreams built against the binding feedback spec
`docs/superpowers/specs/2026-11-16-post-task-10-feedback.md`. They branch from
the same base, `4013eb5`, and merge serially into `feedback/integration`. The
merge order is **C → A → B → D → E → F**; it is not interchangeable, because
each later workstream lays its geometry inside the earlier workstream's shell.

| WS | Task | Branch | Worktree | Owns | Depends on | Merge |
|---|---|---|---|---|---|---|
| C | 11 — Assign saved graphs to the resolved target | `feedback/assign` | `/root/kinema/.worktrees/kinema-feedback-assign` | `editor.gd` (assign/picker sections), `saved_graphs_panel.gd` (empty state, card Apply label), `timeline.gd` (assign resolver hook), `tests/feedback_assign.*` | base | 1 |
| A | 12 — Dock and compact the timeline and transport | `feedback/timeline` | `/root/kinema/.worktrees/kinema-feedback-timeline` | `scene_workspace.gd/.tscn` (dock/band/scrim removal), `timeline.gd` (transport/metrics/duration/scrollbar/tab style), `transport_bar.gd`, `scenes/transport_bar.tscn` (left chevron), `editor.gd` (timeline mount/context removal), `tests/feedback_timeline.*`, `tests/shell.gd` (SCENE_TOOLS), band assertions in `tests/graph.gd`, `tests/timeline_workspace.gd`, `tests/layout.gd`, `tests/smoke.gd` | C merged | 2 |
| B | 13 — Scroll the toolbar, restyle states, move HUD, resize the tree | `feedback/chrome` | `/root/kinema/.worktrees/kinema-feedback-chrome` | `workspace_bar.gd`, `scenes/workspace_bar.tscn`, `context_bar.gd`, `scenes/context_bar.tscn`, `basalt_ui/controls/bs_segmented.gd` (selected/hover only), `kit.gd` (scrollbar style only), `viewport/editor_view.gd` (HUD/FPS only), `editor.gd` (render action/FPS/tree wiring), `scene_workspace.gd/.tscn` (right-column splitter only), `tests/feedback_chrome.*`, tree/HUD assertions in `tests/shell.gd`, `tests/layout.gd`, `tests/smoke.gd`, `tests/capture.gd` | A merged | 3 |
| D | 14 — Deepen the Graph Editor | `feedback/graph` | `/root/kinema/.worktrees/kinema-feedback-graph` | `segment_graph.gd`, `graph_workspace.gd/.tscn`, `saved_graphs_panel.gd` (cards/edit bar), `editor.gd` (edit/update flow), `document.gd` (update API), `animation_system.gd` (replace API), `tests/feedback_graph.*`, card/action assertions in `tests/graph_library.gd`, `tests/graph.gd` | A + C merged | 4 |
| E | 15 — Blender-style camera and light helpers | `feedback/gizmos` | `/root/kinema/.worktrees/kinema-feedback-gizmos` | `editor_view.gd` (helper geometry/drawing only), `tests/feedback_gizmos.*`, `tests/object_visuals.gd` | B merged | 5 |
| F | 16 — One scroll implementation across the UI | `feedback/scroll` | `/root/kinema/.worktrees/kinema-feedback-scroll` | `kit.gd` (scroll helper), every scroll call site named in Task 16, `tests/feedback_scroll.*`, `tests/smoke.gd` | A + B + D merged | 6 |

### Merge protocol

1. Do not share a worktree between agents. Each branch starts from `4013eb5`
   and reads the binding spec from the `feedback/spec` worktree.
2. Run the workstream's new suite and the listed regression suites on its own
   branch. RED evidence is the first failing run; GREEN evidence is the final
   passing run. Record both in the workstream report.
3. Rebase the branch onto the current `feedback/integration` head, rerun the
   workstream suites, then merge with `--no-ff` in the table's order.
4. After every merge run the full gate. A red gate blocks the next merge.
5. Do not merge `feedback/integration` to `feat/professional-rebuild` or `main`
   before Task 19 passes.

### Conflict policy

- Shared integration files are `editor.gd`, `scene_workspace.gd/.tscn`,
  `saved_graphs_panel.gd`, `editor_view.gd`, `timeline.gd`, and `kit.gd`
  (Task 13 owns its scrollbar style; Task 16 owns its scroll helper). A
  workstream edits only the named section; no drive-by renames or formatting.
- The earlier merge owns the shared section's shape. A later branch preserves
  that shape and adapts its own code. Never revert another workstream to make a
  test pass.
- Each branch owns its `feedback_*.gd/.tscn` suite. Existing suites are
  integration-owned; a branch may update an assertion its own change
  invalidates, but may not delete one.
- If a conflict needs another workstream's contract changed, stop and report
  the file, hunk, and failing test. The integrator fixes it on
  `feedback/integration` with a test and a separate commit.
- Cross-workstream fixes live only on `feedback/integration`.

### Feedback coverage

| Finding | Closed by | Test evidence |
|---|---|---|
| F1 transport tools and order | Task 12 | `feedback_timeline` control order, channel, delete, prev/next |
| F2 timeline height | Task 12 | exact band/ruler/row/scrollbar metrics |
| F3 horizontal scroll | Task 12 | drag thumb, track/hit, ruler-vs-body drag |
| F4 duration | Task 12 | scrub/typed one-undo, shrink confirmation |
| F5 dock and left chevron | Task 12 | no scrim, stage tap, band drag/clamp, first child |
| F6 toolbar scroll | Task 13 | touch drag, arrows, scrollbar, every action reachable |
| F7 active/touch states | Task 13 (chrome), Task 12 (timeline tabs) | active fill/underline, no black glyphs, no gray hover |
| F8 panel scrolling | Task 16 | every `ScrollContainer` configured and draggable |
| F8 scene tree width | Task 13 | 240 default, 180–40%, persist, release |
| F9 saved-graph assign | Task 11 | playhead/nearest fallback, picker list, one undo |
| F10 HUD and FPS | Task 13 | no HUD buttons, toolbar toggle, 11 sp 4 Hz label |
| F11 graph depth/resize | Task 14 | splitter, pinch/pan, handles, Edit/Update/Save As |
| F12 Blender helpers | Task 15 | camera/sun/omni segment geometry and visibility |

---

## Task 11: Assign saved graphs to the resolved target

**Workstream:** C. **Branch:** `feedback/assign`. **Worktree:**
`/root/kinema/.worktrees/kinema-feedback-assign`. **Depends on:** base
`4013eb5`; merge first.

**Files:**
- Modify: `studio/src/app/editor.gd` (assign resolver, picker target, picker
  open/apply/close)
- Modify: `studio/src/ui/scenes/saved_graphs_panel.gd` (empty state, card Apply
  label; no card `Edit` work yet)
- Modify: `studio/src/ui/timeline.gd` (assign-state resolver hook only)
- Modify: `studio/src/core/document.gd` (read-only history-size accessor only)
- Create: `studio/tests/feedback_assign.gd`, `studio/tests/feedback_assign.tscn`
- Modify: `studio/tests/graph.gd` — replace the Task 8
  "a missing segment disables Assign graph / Select a segment first" block with
  the resolver contract; replace the assertion, never delete the scenario.
- Modify: `studio/tests/graph_library.gd` only if the picker header/empty
  contract invalidates an existing assertion; replace, never delete.

**Interfaces:**
- Produces: `Editor.resolve_assign_target() -> Dictionary`, returning
  `{"ok": bool, "object": String, "channel": String, "start": float,
  "end": float, "source": "selection"|"playhead"|"nearest"|"", "reason":
  String}`. The keys are span-compatible so `_apply_saved_graph()` accepts the
  result without translation.
- Produces: `Editor._graph_picker_target` (captured at open) and
  `Editor.open_graph_picker() -> bool`; false means the button stays disabled
  and no overlay opens.
- Produces: `Timeline.set_assign_state_resolver(resolver: Callable) -> void`;
  the resolver returns the same dictionary and `_sync_assign_state()` uses it.
  With no resolver the old selected-span fallback stays for standalone tests.
- Produces: `Document.history_size() -> int`, returning
  `_undo_stack.size()`. It is a read-only accessor: it never pushes, pops,
  clears, trims, or opens an edit, and it exposes no array. It is used to
  assert exactly one history entry per committed apply / duration edit.
- Produces: `SavedGraphsPanel.card(id)` returning the live `GraphCard`;
  `GraphCard.apply_button() -> Button` returns the existing transparent select
  target (`select_button()` aliasing it is fine), relabeled `Apply` in picker
  mode, keeping its 44 dp height. It is disabled when no target was captured.
  `SavedGraphsPanel.set_apply_enabled(enabled: bool, reason := "") -> void`
  forwards that state to every card.
- Produces: `SavedGraphsPanel.set_picker_mode(enabled: bool)`,
  `SavedGraphsPanel.set_empty_text(title: String, sub: String)`,
  `SavedGraphsPanel.empty_sub_text() -> String`.
- Consumes: `Document.animation_system.graphs()`,
  `Document.apply_curve_graph`,
  `Document.segment_span_at`, `Document.segments_for`,
  `Document.current_time`, `Timeline.selected_span()`, `Timeline.channel()`.

- [ ] **Step 1: Write the failing assignment-target suite**

Create `studio/tests/feedback_assign.gd` with the project's `_check` /
`SUITE RESULT` convention. Boot `res://src/app/main.tscn`, start a blank project,
seed one object with two real keys (`0.0` and `1.0`) on Position, and save a real
cubic graph through `editor._save_graph_with_name("Assign target")`. Then cover
all of these, one assertion per line:

```gdscript
var editor = main._editor
var doc = editor.doc
editor.set_workspace("scene")
editor._set_timeline_expanded(true)
await get_tree().process_frame

# No selected span, but the playhead is inside the real segment.
doc.set_selection(obj)
editor._timeline.set_channel("position")
doc.seek(0.5)
_check(editor.resolve_assign_target().get("source", "") == "playhead",
	"the playhead segment is the second fallback")
_check(not editor._timeline.assign_button().disabled,
	"a saved library plus a resolved target enables Assign")
_check(editor.open_graph_picker(), "the picker opens for the playhead target")
await get_tree().process_frame
var picker = editor._workspace_panel.content()
_check(picker.card_count() == doc.animation_system.graphs().size(),
	"the picker lists every saved graph")
_check(editor._workspace_panel.state_title() == "Assign graph",
	"the picker host shows the Assign graph header")
var apply_card = picker.card(saved_id)
var apply: Button = apply_card.apply_button()
_check(apply.text == "Apply", "the picker card action is labelled Apply")
_check(apply.custom_minimum_size.y >= 44.0,
	"the picker Apply action keeps a 44 dp target")
_check(not apply.disabled, "a captured target enables the card Apply action")
var history_before_apply: int = doc.history_size()
picker.emit_signal("graph_selected", saved_id)
await get_tree().process_frame
_check(not editor._workspace_panel.visible, "a successful apply closes the picker")
_check(doc.history_size() == history_before_apply + 1,
	"one committed apply writes exactly one history entry")
_check(absf(float(doc.curve_segment_at(obj, "position", 0.0).get("x1", -1.0)) - expected) < 0.000001,
	"the graph was applied to the playhead segment")
doc.undo()
_check(editor._timeline.selected_span().is_empty() \
		and absf(float(doc.curve_segment_at(obj, "position", 0.0).get("x1", -1.0)) - before) < 0.000001,
	"one undo restores the target and clears the transient picker state")
```

Add the separate states:

- selected span wins over the playhead: select `[0.0, 0.5]`, put the playhead in
  `[0.5, 1.0]`, resolve, assert `source == "selection"` and the returned start.
- playhead outside every segment: move it beyond the last key; resolve returns
  the segment with the smallest interval distance; equal distances choose the
  earlier `start`. No `segment_span_at()` fabricated span.
- no saved graphs: Assign disabled with exactly
  `No saved graphs. Save one in the Graph Editor.`; pressing does not open the
  picker.
- saved graphs but no object: disabled with exactly `Select an object first.`
- object but no segments: disabled with exactly `The channel has no segments.`
- picker empty state: instantiate `saved_graphs_panel.tscn` on a document with
  zero graphs, call `set_picker_mode(true)`, assert `is_picker_mode()`,
  `empty_visible()`, `empty_text() == "No saved graphs"`, and the sub-label
  (`empty_sub_text()`) says
  `Save a curve in the Graph Editor, then assign it here.`
- picker card without a captured target: instantiate
  `saved_graphs_panel.tscn` on a document with one graph, call
  `set_picker_mode(true)`, and assert the card's `apply_button()` is labelled
  `Apply`, keeps a `custom_minimum_size.y` of at least 44 dp, and is disabled;
  `card.set_apply_enabled(true, "")` then enables it.
- picker cancel (panel close / scrim) closes without a document mutation.
- Android Back closes the picker before any workspace change.
- applying a graph saved from a different object/channel works; saved graphs are
  channel-agnostic.
- a failed apply leaves the picker open, shows the document reason, and writes
  no history.
- save/reload retains the assignment and one undo still reverses it.
- `doc.history_size()` changes by exactly one on a successful apply.

- [ ] **Step 2: Run it and verify it fails**

```bash
XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  --headless --path studio "res://tests/feedback_assign.tscn"
```

Expected RED: the picker still refuses without `selected_span()`, the header is
hidden in picker mode, the card action still says `Select`, `Document` has no
`history_size()`, and the picker does not forward an apply-enabled state.

- [ ] **Step 3: Expose the read-only history size**

Add `Document.history_size() -> int` next to `can_undo()`/`can_redo()`:

```gdscript
func history_size() -> int:
	return _undo_stack.size()
```

This is an accessor only. It must not trim `HISTORY_LIMIT`, clear either stack,
push or pop an entry, open `begin_edit()`, or change `_history_marks`; do not
expose `_undo_stack` itself. The suite uses it to assert exactly one entry per
committed apply; the same accessor is the one-undo assertion for duration
edits.

- [ ] **Step 4: Implement the resolver once in `Editor`**

`resolve_assign_target()` resolves in this exact order and never mutates:

1. `_timeline.selected_span()` when its object/channel still resolve in the
   live document; return `source = "selection"`.
2. `doc.segment_span_at(doc.selected_id, _timeline.channel(), doc.current_time)`
   when the playhead is inside a real segment; `source = "playhead"`.
3. The nearest real segment on that channel to `doc.current_time`, measured as
   interval distance, earlier start winning ties; `source = "nearest"`.
4. Empty result with a reason: `Select an object first.`, then
   `The channel has no segments.` when applicable.

The resolver is read-only. It does not select, seek, bake, or push history.
`resolve_assign_target()` starts with the library guard so its dictionary is
self-contained: zero saved graphs returns `ok = false` with
`No saved graphs. Save one in the Graph Editor.`, then the object and segment
reasons follow. Reason precedence is `No saved graphs...`, then object, then
segments.

Install it once after the timeline mounts:
`_timeline.set_assign_state_resolver(Callable(self,
"resolve_assign_target"))`. `Timeline._sync_assign_state()` calls the installed
resolver and sets its Assign button from the returned `ok` and `reason`; with no
resolver installed it keeps the `_selected_span` fallback for standalone tests.
Add `Timeline.refresh_assign_state() -> void` that re-runs
`_sync_assign_state()`. `Editor._sync_assign_state()` resolves once, updates
`_transport_bar.set_assign_enabled(...)` from that result, and calls
`_timeline.refresh_assign_state()` whenever selection, channel, playhead,
library, or picker state changes. It must not call
`_timeline.set_assign_enabled()` with a selection-only boolean after the
resolver is installed, because that would overwrite the playhead/nearest
fallback.

The Task 8 fixture in `studio/tests/graph.gd` selects an object with real keys
at `0.0` and `1.0` and a saved graph, so the old assertion "a missing segment
disables Assign graph" is no longer true: the playhead at `0.0` resolves a real
segment. Replace that block so it asserts `resolve_assign_target().source ==
"playhead"`, that Assign is enabled, and that `open_graph_picker()` succeeds.
Keep the no-selection, no-segment, and one-undo assertions by driving them
through the new resolver reasons (`Select an object first.`,
`The channel has no segments.`); do not keep `Select a segment first` as the
timeline tooltip.

- [ ] **Step 5: Open the picker from the resolved target**

`open_graph_picker()`:

- resolves once, stores the dictionary in `_graph_picker_target`, and refuses
  (returns false, toast with the exact reason) when `ok` is false or the library
  is empty;
- mounts `saved_graphs_panel.tscn` in the existing Scene overlay host, calls
  `setup(doc)`, `set_picker_mode(true)`, connects `graph_selected` guarded, and
  opens the overlay in `OVERLAY` mode with the host title `Assign graph`;
- because it only continues with an `ok` target, calls
  `SavedGraphsPanel.set_apply_enabled(true, "")` on the mounted picker; the
  panel starts picker cards disabled, so a picker mounted without a captured
  target cannot apply;
- saves the previous content/mode/title/badge and restores them on close;
- keeps the `_graph_picker_open` flag so a resize does not hide it.

`_on_graph_picker_selected(id)` uses `_graph_picker_target`, never a fresh
`selected_span()`. It calls `_apply_saved_graph(id, target)` once. On success it
closes the picker; on failure it keeps the picker open and shows the document
reason. Every close path (header, scrim, Back, success) runs the same cleanup,
disconnects the transient signal exactly once, and clears
`_graph_picker_target`.

- [ ] **Step 6: Give the picker a real empty state**

In picker mode the workspace overlay's `Assign graph` title is the only header;
the panel's own `Saved Graphs` header stays hidden and its chevron is not shown.
The cards list every graph. `GraphCard.apply_button()` returns the existing
transparent select target (the `select_button()` node is fine), keeps its 44 dp
height, and is relabeled `Apply`, not `Select`. `set_picker_mode(true)` leaves
it disabled until `SavedGraphsPanel.set_apply_enabled(true, "")` runs for a
captured target; `set_apply_enabled(false, reason)` disables it and shows the
reason. The empty state uses the picker-specific sub-label above and the title
`No saved graphs`. The panel remains read-only: no drag, Rename, Delete, or
library mutation.

- [ ] **Step 7: Route apply through the existing Document path**

`_apply_saved_graph(id, span)` keeps its existing single call to
`doc.apply_curve_graph`. Do not add a `begin_edit`/`end_edit` pair around it,
do not snapshot history manually, and do not apply twice. The document owns the
single undo. `close_graph_picker()` clears `_graph_picker_target` on every close
path.

- [ ] **Step 8: Run the suite and the regressions**

```bash
for suite in feedback_assign graph graph_library shell timeline_workspace smoke; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio "res://tests/$suite.tscn" || exit 1
done
```

Record the exact RED and GREEN counts.

- [ ] **Step 9: Commit**

```bash
git add studio/src/app/editor.gd studio/src/ui/scenes/saved_graphs_panel.gd \
  studio/src/ui/timeline.gd studio/src/core/document.gd studio/tests
git commit -m "feat(assign): resolve timeline targets for saved graphs"
```

---

## Task 12: Dock the timeline and rebuild the transport

**Workstream:** A. **Branch:** `feedback/timeline`. **Worktree:**
`/root/kinema/.worktrees/kinema-feedback-timeline`. **Depends on:** Task 11
merged; merge second.

**Files:**
- Modify: `studio/src/app/scene_workspace.gd`,
  `studio/src/app/scene_workspace.tscn`
- Modify: `studio/src/ui/timeline.gd`
- Modify: `studio/src/ui/components/transport_bar.gd`,
  `studio/src/ui/scenes/transport_bar.tscn`
- Modify: `studio/src/app/editor.gd` (timeline mount, context action removal,
  duration/assign wiring)
- Create: `studio/tests/feedback_timeline.gd`,
  `studio/tests/feedback_timeline.tscn`
- Modify: `studio/tests/shell.gd` (`SCENE_TOOLS` list after removing actions),
  `studio/tests/graph.gd` (animate band/drawer assertions),
  `studio/tests/timeline_workspace.gd` (band formula), `studio/tests/layout.gd`
  (band prose and 120 dp default), `studio/tests/smoke.gd` (fit-mode
  scrollbar and 8 dp thumb assertions)

**Interfaces:**
- Produces: `SceneWorkspace.timeline_docked() -> bool` (always true in Scene),
  `SceneWorkspace.band_height() -> float`,
  `SceneWorkspace.set_band_height(value: float, persist := true) -> void`,
  `SceneWorkspace.band_drag_handle() -> Control`.
- Produces: `Timeline.TRANSPORT_H := 44.0`, `DOPE_RULER_H := 28.0`,
  `ROW_H := 32.0`, `ROW_HIT_H := 44.0`, `SCROLLBAR_TRACK_H := 8.0`,
  `SCROLLBAR_HIT := 44.0`.
- Produces: `Timeline.transport_action_ids() -> PackedStringArray`,
  `channel_option() -> OptionButton`, `delete_key_button() -> Button`,
  `assign_button() -> Button`, `scrollbar_track_rect() -> Rect2`,
  `scrollbar_hit_rect() -> Rect2`.
- Produces: `Timeline.begin_duration_scrub() -> void`,
  `update_duration_scrub(value: float) -> void`,
  `end_duration_scrub() -> bool`, `duration_preview() -> float`.
- Produces: `TransportBar.expand_button() -> Button`; it is the first child of
  the collapsed shell row. Rename the internal `_animate_button` to
  `_expand_button` and keep `TransportBar.animate_button()` as an alias to the
  same node so `layout.gd` and `shell.gd` keep passing.
- Consumes: Task 11's `Timeline.set_assign_state_resolver`.

- [ ] **Step 1: Write the failing dock, transport, and duration suite**

Create `studio/tests/feedback_timeline.gd`. Boot the real shell at 915 × 412 and
at 600 × 960. Assert all of these:

```gdscript
editor.set_workspace("scene")
editor._set_timeline_expanded(true)
await get_tree().process_frame
var scene = editor._scene_workspace
_check(not scene.has_node("%DrawerScrim"), "the Scene drawer scrim is gone")
_check(scene.timeline_docked(), "the Scene timeline is always docked")
_check(scene.band_height() >= 119.5 and scene.band_height() <= 120.5,
	"the expanded band defaults to 120 dp")
_check(editor._timeline.transport_action_ids() == PackedStringArray([
	"collapse", "play", "skip", "time", "channel", "add_key",
	"delete_key", "prev_segment", "next_segment", "assign",
]), "the transport has the exact ordered tools")
_check(editor._timeline.channel_option() != null,
	"the transport has a real P/R/S option box")
```

Add the states:

- At 360 × 640 and 1280 × 800: no scrim; the band is clamped to 120–35% of the
  body; the stage remains at least 480 × 160 when the window can provide it.
- Drag `band_drag_handle()` beyond both ends: `band_height()` clamps at 120 and
  35%. Release persists `ui.timeline.band_height`; a fresh Scene workspace
  restores it clamped.
- Collapse: band returns 44 dp, the shell's first child is
  `expand_button()`, and pressing it expands.
- Expanded: the first transport control is the collapse chevron; it requests
  collapse.
- The ruler is 28 dp; the single channel row's draw rect is 32 dp and its hit
  rect is 44 dp; no `Cube · Position` row and no per-channel control row exist.
- A pointer press on the stage above the band reaches the viewport; a press on
  the band does not leak into the viewport.
- P/R/S option: choose Rotation then Scale; `timeline.channel()` and the
  visible channel follow, object selection is unchanged, and
  `ui.timeline.channel` persists.
- Delete key: disabled with `Select a key to delete.`; enabled after selecting a
  real key; pressing it deletes one key in one undo.
- Previous/next: disabled at the ends with the real reasons; enabled with an
  adjacent segment; pressing selects the adjacent span.
- The Scene `ContextBar` has none of `channel`, `channel_position`,
  `channel_rotation`, `channel_scale`, `delete_key`, `prev_segment`,
  `next_segment`; their buttons are absent, not merely hidden. Update
  `SCENE_TOOLS` in `shell.gd` to the surviving set.
- Timeline mode tabs (`Dope`/`Graph` and the merged equivalents) use the same
  active language: `SURFACE_ACTIVE` fill, a 2 dp `FOCUS_BRIGHT` bottom border,
  light glyphs, and `FOCUS_NONE`; never a white fill with black text.
- Horizontal scroll: with a duration that overflows,
  `scrollbar_track_rect()` is visible with an 8 dp height and
  `scrollbar_hit_rect()` is 44 dp high; dragging the thumb changes
  `viewport_start()`; dragging the ruler changes the playhead but not
  `viewport_start()`; a two-finger horizontal drag pans without moving the
  playhead; at fit-to-duration no scrollbar is shown.
- Duration row: 44 dp; `begin_duration_scrub()` + three `update_duration_scrub`
  calls + `end_duration_scrub()` produce one history entry and the final value;
  the preview alone writes no history. A typed commit is one entry. Shrinking
  over keys emits `duration_confirmation_requested` and leaves the document
  unchanged; cancel restores the field; confirm changes duration and deletes
  keys in one undo. A no-change commit records nothing.
- No per-frame `set_duration()` call exists in a scrub path (grep the diff).

- [ ] **Step 2: Run it and verify it fails**

```bash
XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  --headless --path studio "res://tests/feedback_timeline.tscn"
```

Expected RED: the drawer still exists, metrics are 44/44, and the transport
lacks P/R/S, delete, prev, and next.

- [ ] **Step 3: Remove the drawer path and dock the band**

In `SceneWorkspace`:

- Delete `DrawerScrim` from `scene_workspace.tscn`; delete `_drawer_scrim`,
  `_on_scrim_input`, `drawer_open()`, `_is_short()`, `SHORT_MAX_HEIGHT`, and
  every drawer branch. No replacement overlay.
- Replace `BAND_MIN`, `BAND_MAX`, `BAND_FRACTION` with `BAND_MIN := 120.0`,
  `BAND_FRACTION := 0.35`, and `BAND_COLLAPSED := 44.0`. `_band_height()` returns
  44 collapsed, else `clampf(desired, 120, body_height * 0.35)`, capped so the
  stage floor is respected when possible.
- `_apply_geometry()` always reserves the band: set the band minimum/offsets and
  set `_body.offset_bottom = -(band + gutter)`. Never set a scrim visible.
- Add a 44 dp drag handle at the band's top edge. Drag updates a preview height,
  release persists `ui.timeline.band_height`; restore clamps. Double-tap resets
  to 120.
- `TransportBar` and `Timeline` still swap at 44 dp; collapsed is the shell, not
  a hidden band.
- Remove the `drawer_open()` branch from `Editor.handle_back()`: a docked
  timeline is not a Back target. Back still closes the picker, overlay, and
  float in the existing order.
- Replace the existing suite expectations that encode the drawer/180 dp band:
  `graph.gd` `_test_animate_sizes` uses 120 dp at 915×412, 800×360, and
  1280×800, asserts the stage shrinks instead of being covered, and no longer
  calls `drawer_open()`; `timeline_workspace.gd` uses the 120 dp default and
  the 35% ceiling; `layout.gd` uses 120 dp and the docked wording. Replace,
  never delete.

- [ ] **Step 4: Rebuild the transport row**

In `Timeline._build_transport()` remove the spacer-based layout and build the
exact order from `transport_action_ids()`. Keep every button 44 dp:

- `collapse` first: chevron-down when expanded, tooltip `Collapse timeline`.
- `play`, `skip`, `time`.
- `channel`: a real `OptionButton` with Position/Rotation/Scale, not a popup
  menu. Width 96–112 dp, text labels, 44 dp. Selecting calls
  `set_visible_channel()` and `set_channel()`; it never changes the object.
- `add_key`, `delete_key`.
- `prev_segment`, `next_segment`: reuse `_step_segment()` and the real
  `next_segment_span()` state.
- `assign`: Task 11's control.
- No other control is inserted into this row. The duration action stays in the
  Scene top strip and opens its transient row.

The chevron is the first child of both the expanded timeline transport and the
collapsed shell. `TransportBar` reorders `Animate`/expand to index 0 and keeps
the icon-only 44 dp affordance.

Apply the one active language to `_mode_tab()` and its merged copies: a
`SURFACE_ACTIVE` normal fill with a 2 dp `FOCUS_BRIGHT` bottom border, light
text in every state, `hover_pressed` equal to the active fill, and
`focus_mode = NONE`. Do not leave the old white fill/black glyph or a 1 px
left edge.

- [ ] **Step 5: Fix the timeline metrics and scrollbar**

- Set `TRANSPORT_H = 44`, `DOPE_RULER_H = 28`, `ROW_H = 32`,
  `ROW_HIT_H = 44`, `SCROLLBAR_TRACK_H = 8`, `SCROLLBAR_HIT = 44`.
- `_ruler_height()` returns 28 in dope-only mode. In the Scene path force
  `_row_h = ROW_H` instead of the 20–34 dp multi-channel calculation, draw one
  32 dp row, and expand its hit rect symmetrically to 44 dp. The Graph strip and
  standalone multi-row Timeline keep their dynamic row calculation.
- Remove any object/channel information row from the Scene path. The one
  visible channel is the whole sheet.
- Draw the horizontal scrollbar whenever the viewport span is smaller than the
  duration: 8 dp track, thumb at least 44 dp, 44 dp hit rect. Drag the thumb pans;
  drag blank body pans; drag ruler seeks. Do not auto-hide during touch. At
  fit-to-duration no bar is shown.
- Replace `smoke.gd`'s fit-mode "track is painted even when the whole duration
  fits" and full-width-thumb assertions with the no-bar contract, and replace
  its `thumb.size.y <= 6.5` with the 8 dp track (`<= 8.5`). Keep the 44 dp hit
  assertion.
- Keep the vertical domain auto-fit; no new vertical scrollbar in the Scene
  timeline.

- [ ] **Step 6: Make duration one transaction**

- Keep the 44 dp row but add a 44 dp scrub control beside `NumberField`.
- `begin_duration_scrub()` snapshots `doc.duration`, opens no history.
- `update_duration_scrub(value)` updates `_duration_preview` and the field
  silently; it never calls `doc.set_duration()`.
- `end_duration_scrub()` calls `request_duration(preview)` once. On confirmation
  it leaves the preview visible and waits; on apply it calls `apply_duration`.
- `apply_duration(value)` wraps exactly one `doc.begin_edit("Set duration")` /
  `doc.set_duration()` / `doc.end_edit()` pair. A no-change value returns before
  `begin_edit`.
- The typed field uses the same `request_duration()` path. Shrink confirmation
  is unchanged in wording and now applies in the same one undo.
- Cancel restores the last committed value and clears the preview.

- [ ] **Step 7: Remove the duplicated Scene top-strip actions**

In `Editor._context_actions("scene")`, remove `channel`, `channel_position`,
`channel_rotation`, `channel_scale`, `delete_key`, `prev_segment`, and
`next_segment`. Keep loop, snap, fit, clip, fps, duration, frame, grid, view, and
the Task 13 render action slot. Update `_sync_context_state()` to stop reading
the removed buttons. Update `SCENE_TOOLS` in `shell.gd` and replace any
assertion that expected the duplicates with one that asserts their absence.

- [ ] **Step 8: Run the suite and regressions**

```bash
for suite in feedback_timeline feedback_assign graph shell timeline_workspace layout smoke; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio "res://tests/$suite.tscn" || exit 1
done
```

- [ ] **Step 9: Commit**

```bash
git add studio/src/app/scene_workspace.gd studio/src/app/scene_workspace.tscn \
  studio/src/ui/timeline.gd studio/src/ui/components/transport_bar.gd \
  studio/src/ui/scenes/transport_bar.tscn studio/src/app/editor.gd studio/tests
git commit -m "feat(timeline): dock the timeline and rebuild the transport"
```

---

## Task 13: Scroll the toolbar, restyle states, move HUD, resize the tree

**Workstream:** B. **Branch:** `feedback/chrome`. **Worktree:**
`/root/kinema/.worktrees/kinema-feedback-chrome`. **Depends on:** Task 12
merged; merge third.

**Files:**
- Modify: `studio/src/ui/components/workspace_bar.gd`,
  `studio/src/ui/scenes/workspace_bar.tscn`
- Modify: `studio/src/ui/components/context_bar.gd`,
  `studio/src/ui/scenes/context_bar.tscn`
- Modify: `studio/basalt_ui/controls/bs_segmented.gd` (additive selected/hover
  properties only; default behavior stays the same for other call sites)
- Modify: `studio/src/ui/kit.gd` (scrollbar style only)
- Modify: `studio/src/viewport/editor_view.gd` (HUD/FPS only)
- Modify: `studio/src/app/editor.gd` (render action, FPS wiring, tree
  persistence)
- Modify: `studio/src/app/scene_workspace.gd`,
  `studio/src/app/scene_workspace.tscn` (right-column splitter only)
- Create: `studio/tests/feedback_chrome.gd`,
  `studio/tests/feedback_chrome.tscn`
- Modify: `studio/tests/shell.gd`, `studio/tests/capture.gd`,
  `studio/tests/smoke.gd`, and `studio/tests/layout.gd` only where the HUD or
  tree contracts changed; replace assertions, never delete them without a
  stronger replacement.

**Interfaces:**
- Produces: `WorkspaceBar.tool_host() -> ScrollContainer` (already exists; the
  strip it returns gains the real scroll behavior),
  `tool_scroll_left() -> Button`, `tool_scroll_right() -> Button`,
  `scroll_tools_by(delta: float) -> void`,
  `tool_scroll_at_end(side: String) -> bool`,
  `set_touch_mode(enabled: bool) -> void`.
- Produces: `BSSegmented.selected_fill`, `selected_text`, `selected_underline`,
  `hover_enabled` (additive exported properties; defaults keep the current
  accent/on-accent/zero-underline behavior).
- Produces: `ContextBar.set_touch_mode(enabled: bool) -> void`,
  `ContextBar.button_style(id: String, state: String) -> StyleBoxFlat`,
  `ContextBar.button_focus_mode(id: String) -> Control.FocusMode`.
- Produces: `EditorView.fps_label() -> Label`,
  `EditorView.FPS_SAMPLE_INTERVAL := 0.25`,
  `EditorView.set_fps_visible(on: bool) -> void`; removes
  `performance_requested`, `quick_render_requested`, `_fps_chip`, and
  `_quick_render_button`.
- Produces: `Editor.set_render_preview(enabled: bool) -> void`,
  `Editor.render_preview_active() -> bool`, and the Scene action
  `render_preview` (icon `clapperboard`, toggle).
- Produces: `SceneWorkspace.set_column_width(value: float, persist := true)`,
  `column_width() -> float`, `column_splitter() -> Control`,
  `COLUMN_DEFAULT := 240.0`, `COLUMN_MIN := 180.0`, `COLUMN_MAX_FRACTION := 0.40`.
- Consumes: Task 12's docked Scene geometry and surviving context actions.

- [ ] **Step 1: Write the failing chrome suite**

Create `studio/tests/feedback_chrome.gd`. Boot the real shell at 915 × 412,
1280 × 800, and 360 × 640. Assert:

```gdscript
var bar = editor._workspace_bar
var host: ScrollContainer = bar.tool_host()
_check(host != null and host.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_AUTO,
	"the top tools live in a real horizontal scroller")
_check(bar.tool_scroll_left() != null and bar.tool_scroll_right() != null,
	"the toolbar has both edge arrows")
var before := host.scroll_horizontal
bar.scroll_tools_by(160.0)
await get_tree().process_frame
_check(host.scroll_horizontal > before, "the toolbar scrolls by a real offset")
```

Add the states:

- With more actions than fit, the scrollbar is visible, its track is 8 dp and
  its hit rect 44 dp; the right arrow is visible at the start and the left arrow
  at the end; both hide at their boundary; `more` is not visible; the last
  action is reachable and its 44 dp rect is not clipped.
- Simulate a touch press/drag/release across the tool strip: the host scrolls
  by the drag delta and no tool fires from the drag. A clean tap still fires.
- Active style: `set_action_active("loop", true)` yields
  `SURFACE_ACTIVE` normal, a 2 dp `FOCUS_BRIGHT` bottom border, `TEXT` glyphs,
  and no `Color(0,0,0)` override. `hover_pressed` equals active. `focus_mode`
  is `NONE`. `set_action_active(false)` removes all overrides.
- Touch hover: call `editor._context_bar.set_touch_mode(true)` and
  `bar.set_touch_mode(true)` on the WorkspaceBar, press and release a toggle
  off;
  `button_style(id, "hover").bg_color == button_style(id, "normal").bg_color`
  and neither is `SURFACE_HOVER`. A desktop-mode bar still uses
  `SURFACE_HOVER` on hover. The workspace segments report
  `selected_fill == SURFACE_ACTIVE`, `selected_text == TEXT`,
  `selected_underline == FOCUS_BRIGHT`, `hover_enabled == false`, and
  `focus_mode == NONE`; their selected text is never black on white.
- No top-strip button has a pure black font/icon override or a pure white fill
  with black glyphs. Scan every `Button` in the workspace/context bars and the
  segment control's selected properties.
- HUD: `editor._view.get("_fps_chip") == null`,
  `editor._view.get("_quick_render_button") == null`; `fps_label()` exists, uses
  `Kit.font_mono`, 11 sp, no panel style, no `pressed` connection, and sits in
  the top-right 8 dp margin. `set_fps_value()` updates it; the sample interval
  is 0.25 s; it hides in render mode, look-through, and `show_fps=false`.
- Toolbar render: Scene actions contain `render_preview`; pressing it enters
  render mode; `render_preview_active()` and the action's active state are true;
  pressing again exits. The performance overlay action still exists in the
  project menu.
- Tree at 1280 × 800: default `column_width() == 240`; `set_column_width(120)`
  clamps to 180; `set_column_width(9999)` clamps to 40% of the body; a drag
  through the splitter persists `ui.scene.column_width`; a fresh Scene
  workspace restores it clamped. Hiding both panels sets the column width to 0;
  restoring uses the stored value. Splitter hit width is 44 dp.
- At 360 dp, the tree uses the existing overlay path and does not reserve a
  column; no clipped splitter remains.

- [ ] **Step 2: Run it and verify it fails**

```bash
XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  --headless --path studio "res://tests/feedback_chrome.tscn"
```

Expected RED: tools still clip, the active style is a white fill with black
glyphs, and the HUD still has both floating buttons.

- [ ] **Step 3: Make the toolbar a real scroller**

- Keep the one-row shape from Task 9: workspace selector, 1 px divider,
  `ToolHost`, Undo/Redo/Save/Menu.
- `ToolHost` is the existing horizontal `ScrollContainer` with vertical
  scrolling disabled; keep it and add `follow_focus = true`, a small deadzone,
  and the 8 dp track / 44 dp grab style. Update
  `Kit.style_scroll_container()` itself from 6 dp to 8 dp and add the 44 dp grab
  constant in this task; Task 16 reuses the same helper. `ContextBar` keeps its
  natural width; call `set_available_width(-1.0)` so it never collapses Scene
  actions into `More`.
- Add left/right 44 dp icon buttons (chevron-left/right) on the tool strip's
  outer edges, only when overflow exists on that side. `scroll_tools_by(delta)`
  is the single scroll path used by arrows, wheel, and touch drag.
- Add a 44 dp transparent touch capture over the tool viewport that converts a
  horizontal drag over threshold into `scroll_tools_by(-delta.x)` and suppresses
  the pending button press; a tap under threshold still reaches the button.
  Do not require a blank gutter to scroll.
- Keep the visible scrollbar: 8 dp track, 44 dp hit, thumb at least 44 dp.
- At 360 dp, the workspace selector stays narrow and the tool strip remains
  scrollable; no tool is clipped by the right cluster.

- [ ] **Step 4: Fix active, hover, and focus styles**

- In `ContextBar`, delete the `FOCUS` fill and all `Color(0,0,0)` font/icon
  overrides from `set_action_active()`. Use `SURFACE_ACTIVE` with a 2 dp
  `FOCUS_BRIGHT` bottom border (a `StyleBoxFlat` with `border_width_bottom = 2`).
  Text and icons stay `TEXT` (or `FOCUS_BRIGHT`) in normal/hover/pressed.
- `hover_pressed` uses the same active fill; `pressed` uses `SURFACE_ACTIVE`.
  `set_action_active(false)` removes every override so the theme state returns.
- Add `set_touch_mode(true/false)`. In touch mode every ContextBar/WorkspaceBar
  button's `hover` style equals its `normal`; `hover_pressed` equals `pressed`.
  Desktop keeps `SURFACE_HOVER`. Apply the mode from
  `DisplayServer.is_touchscreen_available()` at editor boot, while leaving the
  method public for tests.
- Set `focus_mode = Control.FOCUS_NONE` on every button built by `ContextBar`
  and `WorkspaceBar`, including text actions and `More`. In
  `Editor._build_shell`, call `_context_bar.set_touch_mode(touch)` and
  `_workspace_bar.set_touch_mode(touch)` with
  `DisplayServer.is_touchscreen_available()`.
- Workspace segments: add the four additive `BSSegmented` properties and set
  `selected_fill = SURFACE_ACTIVE`, `selected_text = TEXT`,
  `selected_underline = FOCUS_BRIGHT`, `hover_enabled = not touch`; also set the
  control's `focus_mode = NONE`. Defaults on other `BSSegmented` call sites stay
  untouched. Timeline mode tabs are Task 12's responsibility; do not edit
  `timeline.gd` here.

- [ ] **Step 5: Move render into the toolbar and FPS to a label**

- Delete `_fps_chip` and `_quick_render_button` from `EditorView`, their
  `_override_hud_button` calls, their `pressed` connections, and the
  `performance_requested` / `quick_render_requested` signals their buttons
  emitted. Keep `_toggle_performance_overlay()` and the project-menu action.
  Replace the smoke assertions at the old quick-render/FPS chip points with
  assertions that the nodes and signals are gone, that `fps_label()` samples
  live values, and that the toolbar `render_preview` toggle owns render mode.
- Add `_fps_label = Label.new()` under the existing top-right HUD host:
  `Kit.font_mono`, 11 sp, `TEXT` or `TEXT_MUTED`, no `PanelContainer`, no
  stylebox, `mouse_filter = IGNORE`, `focus_mode = NONE`, text `—` until the
  first sample. Position it with 8 dp top/right margin. It is not a Button and
  has no tooltip requirement.
- `set_fps_value(fps, frame_ms)` updates the label; ignore samples inside
  `FPS_SAMPLE_INTERVAL` unless forced by the editor's existing 0.25 s timer.
  `set_fps_visible(on)` is the one visibility switch; it also returns false in
  `render_mode` and `look_through`.
- Add `render_preview` to `_context_actions("scene")` as a toggle icon action
  with `clapperboard`. Route it to `set_render_preview()`; the active state is
  `_render_mode`. Entering render hides the FPS label and overlays; exiting
  restores the previous label visibility. Remove the old view signal
  connection in `Editor._build_shell`, and replace the existing
  `_view.set_fps_chip_visible(...)` call with `_view.set_fps_visible(...)`.

- [ ] **Step 6: Make the Scene tree column adjustable**

- Add a vertical splitter between the stage and `RightColumn`: 12 dp visual
  line, 44 dp hit width, cursor resize. It is hidden when the column is not
  docked.
- `COLUMN_DEFAULT = 240`, `COLUMN_MIN = 180`,
  `COLUMN_MAX_FRACTION = 0.40`; clamp to the body width at drag time and on
  resize. `set_column_width()` updates `custom_minimum_size.x` and persists
  `ui.scene.column_width` on drag release or explicit set.
- On ready, restore the stored width clamped to the current body. Hiding both
  panels still sets width 0 and releases the space; restoring uses the stored
  width. Double-tap the splitter resets to 240. Replace `Editor`'s
  `RIGHT_COLUMN_WIDTH` use in `_apply_shell()` with
  `_scene_workspace.column_width()` so the timeline budget follows the live
  column.
- Replace the `300 dp` right-column assertions in `layout.gd`, `shell.gd`, and
  `smoke.gd` with the 240 dp default plus the 180–40% clamp. Keep the
  collapse/release assertions.
- Keep the 360 dp overlay path untouched; do not reserve a column there.

- [ ] **Step 7: Run the suite and regressions**

```bash
for suite in feedback_chrome feedback_timeline feedback_assign shell layout ui_scenes capture smoke; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio "res://tests/$suite.tscn" || exit 1
done
```

- [ ] **Step 8: Commit**

```bash
git add studio/src/ui/components/workspace_bar.gd \
  studio/src/ui/scenes/workspace_bar.tscn \
  studio/src/ui/components/context_bar.gd \
  studio/src/ui/scenes/context_bar.tscn \
  studio/basalt_ui/controls/bs_segmented.gd studio/src/ui/kit.gd \
  studio/src/viewport/editor_view.gd \
  studio/src/app/editor.gd studio/src/app/scene_workspace.gd \
  studio/src/app/scene_workspace.tscn studio/tests
git commit -m "feat(chrome): scroll the toolbar and move render controls"
```

---

## Task 14: Deepen the Graph Editor

**Workstream:** D. **Branch:** `feedback/graph`. **Worktree:**
`/root/kinema/.worktrees/kinema-feedback-graph`. **Depends on:** Tasks 11 and 12
merged; merge fourth.

**Files:**
- Modify: `studio/src/ui/segment_graph.gd`
- Modify: `studio/src/app/graph_workspace.gd`,
  `studio/src/app/graph_workspace.tscn`
- Modify: `studio/src/ui/scenes/saved_graphs_panel.gd`
- Modify: `studio/src/app/editor.gd`
- Modify: `studio/src/core/document.gd`,
  `studio/src/core/animation_system.gd`
- Create: `studio/tests/feedback_graph.gd`,
  `studio/tests/feedback_graph.tscn`
- Modify: `studio/tests/graph_library.gd`, `studio/tests/graph.gd` for the
  card/action contract; replace assertions.

**Interfaces:**
- Produces: `GraphWorkspace.CANVAS_MIN := 160.0`,
  `GraphWorkspace.STRIP_MIN := 44.0`, `canvas_height() -> float`,
  `set_canvas_height(value: float, persist := true) -> void`,
  `splitter() -> Control`.
- Produces: `SegmentGraph.zoom_view(factor: float, focus: Vector2) -> void`,
  `pan_view(delta: Vector2) -> void`, `reset_view() -> void`,
  `view_scale() -> float`, `view_start() -> float`,
  `handle_hit_radius() -> float` (22), `handle_points() -> Dictionary`,
  `key_points() -> Array`, `handle_drag(out_position, in_position) -> bool`.
- Produces: `SavedGraphsPanel.card(id).edit_button() -> Button`,
  `SavedGraphsPanel.set_editing(graph_id: String, name: String) -> void`,
  `SavedGraphsPanel.clear_editing() -> void`.
- Produces: `Editor.edit_saved_graph(id: String) -> Dictionary`,
  `Editor.update_saved_graph() -> Dictionary`,
  `Editor.save_saved_graph_as(name: String) -> Dictionary`,
  `Editor.editing_graph_id() -> String`.
- Produces: `Document.update_curve_graph(id, object_id, channel, start, end) ->
  Dictionary`; `AnimationSystem.replace_graph(id, object_id, channel, start,
  end) -> Dictionary`. Both validate before mutating and preserve id/name.
- Consumes: Task 11's `resolve_assign_target()`, the existing
  `GraphWorkspace.saved_graphs_panel()`, and the real Document bake APIs. No
  synthetic graph records.

- [ ] **Step 1: Write the failing graph suite**

Create `studio/tests/feedback_graph.gd`. Boot the shell at 915 × 412, set the
Graph context to a seeded real segment, save a cubic graph from it, and assert:

```gdscript
editor.set_workspace("graph")
await get_tree().process_frame
var graph = editor._graph_workspace
_check(graph.splitter() != null, "the graph has a real height splitter")
graph.set_canvas_height(200.0)
await get_tree().process_frame
_check(is_equal_approx(graph.canvas_height(), 200.0),
	"the canvas height is settable")
_check(is_equal_approx(float(Prefs.get_value("ui.graph.canvas_height", 0.0)), 200.0),
	"the canvas height persists")
var card = graph.saved_graphs_panel().card(saved_id)
var edit_button: Button = card.call("edit_button")
_check(edit_button != null and edit_button.text == "Edit",
	"the saved card exposes Edit, not Select")
```

Add the states:

- Splitter: drag below 160 clamps at 160; drag until the strip would fall below
  44 clamps there; release persists; a fresh workspace restores clamped. The
  splitter hit is 44 dp and the visible line is 1 px.
- Zoom/pan: `zoom_view(2.0, focus)` doubles `view_scale()` while the time under
  `focus` stays put (within 1 px); clamp to 0.25–8.0. `pan_view()` shifts
  `view_start()` without document mutation. `reset_view()` restores the
  selected span. Pinch and two-finger drag on the canvas use these same paths.
  All three write no history.
- Handles: apply a cubic graph to a real segment; `handle_points()` returns two
  points; `handle_drag()` previews then commits one undo; cancel/no-op writes
  nothing. Hit radius is 22 dp (44 dp diameter). The Value tab's key drag
  still works and is one undo per release.
- `Edit`: disabled with no target and the resolver's exact reason
  (`Select an object first.` with no object, `The channel has no segments.`
  with an object but no keys); enabled when a segment resolves; pressing applies
  the saved graph to that segment (one undo), switches to Graph, selects the
  span, and sets `editing_graph_id()`. The card and panel header show the
  editing name.
- `Update`: enabled only while the edited span is still the resolved selection;
  copies the current segment shape into the same record, preserves id and name,
  pushes one undo, and updates the card. Moving away disables it with
  `The edited segment is no longer selected.`. A generated family is refused
  with the existing baked-save reason; its Value keys stay editable and no
  record changes.
- `Save As`: prompts a name, creates one new record, one undo, selects the new
  card, and keeps the original intact. Empty/long names use the existing
  Document reasons.
- Presets after apply: every preset chip remains enabled. Cubic presets show
  handles immediately. Bounce/Elastic/Spring apply as generated families, show
  their baked keys in Value, and do not silently become cubic. `Save As` is
  offered; for a generated family it reports the existing baked-save reason and
  creates no record.
- Save/reload preserves the updated record and the canvas height.
- The preset rail scrolls and every preset is reachable at 915 × 412 and
  600 × 960; no clipped chip.

- [ ] **Step 2: Run it and verify it fails**

```bash
XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  --headless --path studio "res://tests/feedback_graph.tscn"
```

Expected RED: no splitter, no zoom/pan, card says `Select`, and there is no
`Update`/`Save As` path.

- [ ] **Step 3: Add the graph splitter**

- In `GraphWorkspace`, place a 44 dp hit / 1 px visible splitter between `Body`
  (canvas) and `StripMount`. The splitter is a real control, not a drawn line.
- On drag, set a preview canvas height; release persists
  `ui.graph.canvas_height`. Restore on ready and clamp to 160 dp and to
  `body_height - 44`.
- `canvas_height()` returns the live canvas/body height. `set_canvas_height()`
  persists by default. A short window keeps the 160/44 floors and lets the
  workspace itself scroll only if the window cannot provide both; do not overlap
  the strip on the canvas.
- The Graph strip remains Task 12's timeline, so the splitter must not replace
  or rebuild it.

- [ ] **Step 4: Add graph viewport zoom and pan**

- Keep the selected span as the reset window. Add a view transform on top:
  `_view_scale` 0.25–8.0 and `_view_start`, both view-only.
- `zoom_view(factor, focus)` anchors the time under `focus`; `pan_view(delta)`
  converts pixel delta to time; `reset_view()` returns to the selected span.
- Touch: `InputEventMagnifyGesture` and two-finger distance change zoom;
  two-finger drag pans. Mouse: wheel pans, Ctrl+wheel zooms. Ignore single-finger
  drags that are already key/handle gestures.
- Clamp the window to the real clip range with a small margin; never fabricate
  keys. Zoom/pan write no history and do not move the playhead.
- Draw a 44 dp `Fit`/reset control in the graph rail; it calls `reset_view()`.

- [ ] **Step 5: Make handles and keys first-class**

- Keep `HIT_RADIUS = 22` for handles and keys; draw 8 dp visible knobs with a
  44 dp hit circle.
- A handle press previews both handles; release calls `_bake_handles()` once.
  A no-move release writes nothing. Key drag keeps its one-undo release path.
- Draw the out/in handles and their tangent lines for every cubic record,
  including one produced by a cubic preset or a saved graph. Do not hide them
  behind the Ease tab state.
- Value tab key editing remains available for generated families. No preset is
  disabled after application.

- [ ] **Step 6: Add Edit / Update / Save As**

- `GraphCard` in library mode changes its primary label from `Select` to `Edit`.
  In picker mode Task 11's `Apply` label stays. The card keeps emitting
  `graph_selected`.
- Connect the Graph workspace library's `graph_selected` to
  `_on_graph_library_edit_requested(id)` guarded; it calls
  `edit_saved_graph(id)`. The picker's separate transient connection stays
  Task 11's.
- `Editor.edit_saved_graph(id)` resolves a target through Task 11's resolver.
  It applies the graph to the target through `Document.apply_curve_graph`
  (one undo), selects the span, switches to Graph, stores `_editing_graph_id`,
  `_editing_name`, and the captured `_editing_target`, and refreshes the
  card/header. No target returns the reason and mutates nothing.
- Add `Document.update_curve_graph()` and
  `AnimationSystem.replace_graph()`: validate the edited span exactly like
  `save_graph`, replace the existing record's shape/family/preset, keep the id
  and name, and wrap one `begin_edit`/`end_edit` in Document. A refusal writes
  nothing. `save_graph`'s baked-record refusal applies here too: never rewrite
  a generated family as a cubic approximation.
- `Editor.update_saved_graph()` checks the edited target still resolves to the
  same object/channel/start/end; then calls the new document API once. On
  success it refreshes the library and keeps editing. On failure it shows the
  reason.
- `Editor.save_saved_graph_as(name)` uses the existing save path and name
  prompt; it creates a new id, one undo, and leaves the source record untouched.
- `SavedGraphsPanel` shows `Update` and `Save As` only while editing; the normal
  overflow keeps Rename/Delete. `Update` is disabled with the exact stale-span
  reason when the target moved.
- No direct library record editing. A saved graph is a shape; editing always
  starts from a real segment so handles and keys are real.

- [ ] **Step 7: Run the suite and regressions**

```bash
for suite in feedback_graph graph graph_library feedback_assign feedback_timeline shell smoke; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio "res://tests/$suite.tscn" || exit 1
done
```

- [ ] **Step 8: Commit**

```bash
git add studio/src/ui/segment_graph.gd studio/src/app/graph_workspace.gd \
  studio/src/app/graph_workspace.tscn \
  studio/src/ui/scenes/saved_graphs_panel.gd studio/src/app/editor.gd \
  studio/src/core/document.gd studio/src/core/animation_system.gd studio/tests
git commit -m "feat(graph): deepen graph editing and resizing"
```

---

## Task 15: Draw Blender-style camera and light helpers

**Workstream:** E. **Branch:** `feedback/gizmos`. **Worktree:**
`/root/kinema/.worktrees/kinema-feedback-gizmos`. **Depends on:** Task 13
merged; merge fifth.

**Files:**
- Modify: `studio/src/viewport/editor_view.gd` (helper geometry and drawing
  only; do not touch HUD/FPS sections)
- Create: `studio/tests/feedback_gizmos.gd`,
  `studio/tests/feedback_gizmos.tscn`
- Modify: `studio/tests/object_visuals.gd` where the old flat helper assertions
  are replaced by stronger 3D-contract assertions.

**Interfaces:**
- Produces: `EditorView.camera_helper_segments(id: String) -> Array`,
  `directional_helper_segments(id: String) -> Array`,
  `omni_helper_segments(id: String) -> Array`,
  `marker_helper_segments(id: String) -> Array`,
  `helper_color(id: String) -> Color`, `helpers_visible() -> bool`.
- Produces: `EditorView.LIGHT_HELPER_TYPES := ["directional", "omni"]`.
- Keeps: `camera_frustum_segments`, `light_arrow_segments`,
  `footprint_segments`, `_marker_overlay_segments` as compatibility wrappers or
  thin aliases; the hit test and drawing must use the new helpers so a visible
  line is a hittable line.
- Does not add: spot/area light types, light sheet entries, document fields, or
  fake geometry for unsupported data.

- [ ] **Step 1: Write the failing helper suite**

Create `studio/tests/feedback_gizmos.gd`. Boot the shell, add one camera, one
directional light, and one omni light through the real document API, and select
each in turn. Assert:

```gdscript
var view = editor._view
var camera_segments: Array = view.camera_helper_segments(camera_id)
_check(camera_segments.size() >= 13,
	"the camera helper has a body, frustum, near rectangle, axis, and target cross")
_check(view.helper_color(camera_id) == Kit.FOCUS_BRIGHT,
	"the selected helper uses the bright focus color")
```

Add the states:

- Camera: lens-to-far edges, far rectangle, near-plane rectangle, body/local
  axis, and target cross are all present. The near rectangle lies between the
  lens and the far plane; the target cross sits at the forward point on the
  camera's local `-Z` at the display depth (the document stores no separate look
  target). No segment is a flat screen-space constant. At a grazing angle every
  point is projected 3D and finite.
- Directional: sun disk ring, at least four spokes, a direction shaft along the
  real `-Z` light direction, an arrowhead, and a dashed axis/ground line. If the
  light points away from the ground, no fake ground hit/ring appears. The arrow
  stays finite for upward lights.
- Omni: three orthogonal great circles at the real `light_range`, plus a center
  dot and radius spokes. The sphere is drawn even when the light is below the
  ground plane; no fake ground intersection. The displayed radius equals
  `footprint_radius()`.
- Selected helper color is `FOCUS_BRIGHT`; unselected is `TIME`; every helper
  has a dark underlay at least 3 dp wide and a bright line 1.2 dp wide.
- `helpers_visible()` is false in render mode and look-through; `_draw()` then
  skips all helpers. It is true in normal editing.
- The light add sheet still exposes exactly `Key light` (directional) and
  `Omni light`; `EditorView.LIGHT_HELPER_TYPES` equals `["directional",
  "omni"]`. No spot/area helper, sheet row, or document type is added.
- The old `camera_frustum_segments()` / `light_arrow_segments()` wrappers return
  the new geometry or a strict subset, so hit testing and existing callers stay
  coherent.
- The helper hit test still picks the visible line at its midpoint and does not
  pick an empty area inside the sun disk.

- [ ] **Step 2: Run it and verify it fails**

```bash
XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  --headless --path studio "res://tests/feedback_gizmos.tscn"
```

Expected RED: the camera has no near rectangle/body/axis/target cross, the sun
has no disk/spokes/dashes, and omni has only ground rings.

- [ ] **Step 3: Build the camera helper**

- Keep the real FOV/aspect/depth. Add the four near-plane corners at a near
  display depth (minimum 0.02 or a small fraction of the frustum) and connect
  them as a rectangle.
- Draw the camera body: a small rectangular back plate around the lens plus the
  four lens-to-far edges and the far rectangle.
- Draw the local `-Z` axis from the body to the far center, with a short
  target cross at the forward point on that axis.
- Project every point through `_camera.unproject_position`; cull segments with
  either endpoint behind the camera. Do not draw a fixed 2D glyph.
- Keep the helper depth clamped to the existing display scale so it stays
  legible without covering the stage.

- [ ] **Step 4: Build the sun helper**

- Replace the single arrow/ground ring with a Blender-like sun: a ring around
  the light origin, four to eight radial spokes, a direction shaft along
  `-_light_direction()`, an arrowhead, and a dashed line on the ground/axis when
  a real ground hit exists.
- The dashed line is a sequence of short projected segments with gaps; do not
  fake a ground hit for an upward/horizontal light.
- Keep the real arrow endpoint clamp so the shaft stays on-screen.
- The hit test uses the same ring/spokes/shaft segments.

- [ ] **Step 5: Build the omni helper**

- Replace the ground footprint-only display with a range sphere: three great
  circles in the XY, XZ, and YZ planes at `footprint_radius()`, plus a center dot
  and radius spokes. Project all points in 3D.
- Keep a subtle ground ellipse only when the sphere actually intersects the
  ground plane; it is an additional aid, not the whole helper.
- The radius is the real `light_range`; no arbitrary constant.
- Keep `footprint_segments()` as the ground-intersection subset for compatibility
  and hit testing.

- [ ] **Step 6: Apply the common visual contract**

- In `_draw_object_overlays()`, draw every helper twice: dark underlay
  `MARKER_OVERLAY_DARK` at width + 1.8 and the bright helper color at 1.2. The
  selected object uses `FOCUS_BRIGHT`; others use `TIME`.
- Do not draw helpers for hidden nodes, render mode, or look-through. The
  existing `_draw()` early return already covers render/look-through; add the
  `helpers_visible()` guard so tests and future callers share it.
- Keep the existing marker bodies and selection feedback untouched.
- Update `object_visuals.gd` assertions to the stronger geometry contract, never
  to a weaker "not empty".

- [ ] **Step 7: Run the suite and regressions**

```bash
for suite in feedback_gizmos object_visuals graphics shell capture smoke; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio "res://tests/$suite.tscn" || exit 1
done
```

- [ ] **Step 8: Commit**

```bash
git add studio/src/viewport/editor_view.gd studio/tests
git commit -m "feat(viewport): draw Blender-style camera and light helpers"
```

---

## Task 16: Route every scroll surface through one Kit helper

**Workstream:** F. **Branch:** `feedback/scroll`. **Worktree:**
`/root/kinema/.worktrees/kinema-feedback-scroll`. **Depends on:** Tasks 12, 13,
and 14 merged; merge last.

**Files:**
- Modify: `studio/src/ui/kit.gd` (the one scroll helper)
- Modify every scroll call site in `studio/src/ui/` and `studio/src/app/`:
  `outliner.gd`, `inspector.gd`, `workspace_panel.gd`, `settings_panel.gd`,
  `saved_graphs_panel.gd`, `graph_tracks_panel.gd`, `material_library_panel.gd`,
  `material_editor_panel.gd`, `shading_panel.gd`, `rig_panel.gd`,
  `render_panel.gd`, `menu_panel.gd`, `media_lanes.gd`, `overlay.gd`,
  `segment_graph.gd`, `float_panel.gd`, `home.gd`, `timeline.gd`
  (rail/duration if any), `workspace_bar.gd` (tool host), and any other
  `ScrollContainer` found by the audit.
- Create: `studio/tests/feedback_scroll.gd`,
  `studio/tests/feedback_scroll.tscn`
- Modify: `studio/tests/smoke.gd` to assert the one-helper contract.

**Interfaces:**
- Produces: `Kit.make_scroll(axis := "vertical") -> ScrollContainer`,
  `Kit.configure_scroll(scroll: ScrollContainer, axis := "vertical") -> void`,
  `Kit.is_scroll_configured(scroll: ScrollContainer) -> bool`,
  `Kit.scroll_metrics(scroll: ScrollContainer) -> Dictionary` (at least
  `track` and `hit`), `Kit.scroll_track_width() -> float` (8),
  `Kit.scroll_hit_width() -> float` (44).
- Produces: meta `kinema_scroll = true` and `kinema_scroll_axis` on every
  configured scroll container.
- Produces: touch drag via a captured press/drag/release over the scroll
  viewport, with direction locking; taps under 8 dp still reach the child.
- Consumes: Task 13's toolbar scroll and Task 12's timeline scrollbar behavior;
  those may call the helper but keep their specialized arrows/thumb drawing.

- [ ] **Step 1: Write the failing audit suite**

Create `studio/tests/feedback_scroll.gd`. Boot the real shell, open Scene, Graph,
Material, the Rig float, the Render float, Settings, and the saved-graph
library, then recursively collect every `ScrollContainer` in the live tree:

```gdscript
var scrolls := _find_scrolls(main)
for scroll in scrolls:
	_check(Kit.is_scroll_configured(scroll),
		"every live ScrollContainer uses the Kit helper: " + str(scroll.get_path()))
	var metrics := Kit.scroll_metrics(scroll)
	_check(metrics.get("track", 0.0) >= 8.0,
		"the scroll track is at least 8 dp")
	_check(metrics.get("hit", 0.0) >= 44.0,
		"the scroll grab is at least 44 dp")
```

Add the states:

- A simulated touch drag on each vertical scroller changes
  `scroll_vertical`; a horizontal drag on a vertical-only scroller does not
  move it; the direction locks after the first 8 dp.
- A tap under 8 dp still activates the child button/row; a drag over 8 dp does
  not fire the child.
- For every scroller with overflow, scroll to max and assert the last child's
  bottom is inside the viewport and at least 8 dp above the edge; no row is
  hidden behind the scrollbar.
- Scene outliner and inspector scroll independently; opening the inspector does
  not reset the outliner's position.
- Saved Graphs (library and picker), Graph Tracks, Material library/editor,
  Settings, Rig/Render floats, the project menu, and the workspace panel all
  scroll to their last row.
- No horizontal overflow appears in a vertical-only panel; long labels wrap or
  ellipsize.
- Static audit: no file under `studio/src` except `kit.gd` calls
  `ScrollContainer.new()`. A `DirAccess` scan enforces that. A second scan
  rejects a local generic wheel/drag scroller; the only allowlisted
  `_gui_input` handlers are `timeline.gd` (ruler seek/body pan) and
  `workspace_bar.gd` (edge-arrow paging), and both must use the shared metrics
  and drag lock, not a private scrollbar or drag implementation.
- The toolbar and timeline still show their specialized 8/44 affordances after
  switching to the helper.

- [ ] **Step 2: Run it and verify it fails**

```bash
XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  --headless --path studio "res://tests/feedback_scroll.tscn"
```

Expected RED: raw `ScrollContainer.new()` nodes exist, several panels cannot be
dragged by touch, and some last rows are clipped.

- [ ] **Step 3: Write the one Kit helper**

- `make_scroll(axis)` creates the container, calls `configure_scroll()`, and
  returns it.
- `configure_scroll()`:
  - sets horizontal/vertical scroll modes by axis, `follow_focus = true`, a
    small `scroll_deadzone`, `mouse_filter = STOP`, and `clip_contents = true`;
  - applies `Kit.style_scroll_container()` so the track is 8 dp and the grab
    target 44 dp;
  - adds 8 dp bottom/right content padding so the last row is not under the
    bar;
  - installs the touch drag capture: press starts a candidate, drag over 8 dp
    chooses the dominant axis, locks it, and scrolls; release under threshold
    passes through;
  - sets `kinema_scroll`/`kinema_scroll_axis` meta and connects resize/content
    changes guarded.
- `is_scroll_configured()` checks the meta and the live bar metrics.
- The helper must not swallow wheel events, keyboard focus, or nested
  horizontal gestures. A vertical scroller ignores horizontal deltas; a
  horizontal scroller ignores vertical deltas.

- [ ] **Step 4: Replace every hand-rolled scroll**

- Replace each `ScrollContainer.new()` with `Kit.make_scroll("vertical")` or
  `Kit.make_scroll("horizontal")`.
- Replace each authored `ScrollContainer` node's ad-hoc setup with
  `Kit.configure_scroll(node, axis)` in `_bind()`/`_ready()`.
- Remove duplicated drag handlers and local scrollbar styling. If a panel needs
  a specialized bar (toolbar, timeline), it keeps the specialized drawing but
  uses the shared metrics and drag lock.
- Do not change panel content, ordering, persistence, or signals. This is a
  scroll implementation change only.
- Ensure containers that were previously non-scrolling but clipped (e.g. a
  fixed-height settings section, menu, or float body) now either scroll or are
  explicitly sized so nothing is clipped. Add the scroll, not a hidden overflow.

- [ ] **Step 5: Run the audit and regressions**

```bash
for suite in feedback_scroll smoke ui_scenes shell graph_library materials rig capture; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio "res://tests/$suite.tscn" || exit 1
done
```

- [ ] **Step 6: Commit**

```bash
git add studio/src/ui studio/src/app studio/tests
git commit -m "fix(panels): route every scroll through one Kit helper"
```

---

## Task 17: Author the Material Editor workspace

**Files:**
- Create: `studio/src/ui/scenes/shading_panel.tscn`
- Create: `studio/src/ui/scenes/material_library_panel.tscn`
- Create: `studio/src/ui/scenes/material_editor_panel.tscn`
- Create: `studio/src/ui/scenes/material_assign_bar.tscn`
- Modify: `studio/src/ui/shading_panel.gd` (build-if-absent / bind)
- Modify: `studio/src/app/material_workspace.tscn`, `material_workspace.gd`
- Modify: `studio/tools/scene_checks.gd` (manifest entries)
- Modify: `studio/src/app/editor.gd` (mount `ShadingPanel`, move light actions)
- Modify: `studio/tests/materials.gd`, `studio/tests/shell.gd`,
  `studio/tests/smoke.gd`

**Interfaces:**
- Consumes: existing `ShadingPanel`, `MaterialSheet`, `MaterialEditorSheet`, `MaterialSystem`.
- Produces:
  - `MaterialWorkspace.shading_panel() -> Control`
  - `MaterialWorkspace.set_target(object_id: String, part_path: String, surface: int) -> void`
  - `MaterialWorkspace.assign_bar() -> Control`
  - `ShadingPanel` stays the coordinator; `_shading_panel` is that instance.

- [ ] **Step 1: Write the failing Material Editor test**

In `studio/tests/materials.gd`:

```gdscript
editor.set_workspace("material")
await get_tree().process_frame
var material = editor._material_workspace
_check(material != null, "the Material workspace is mounted")
_check(editor._shading_panel == material.shading_panel(),
	"_shading_panel is the mounted ShadingPanel coordinator")
_check(material.shading_panel().material_sheet() != null, "the library is mounted")
_check(material.shading_panel().material_editor() != null, "the editor is mounted")
_check(material.assign_bar() != null, "the assignment bar is mounted")
_check(not editor._viewport_host.visible, "the Material workspace has no viewport")
```

Add a target-picker test: with no target, Assign is disabled with the existing reason; selecting a real object enables it; assigning uses `doc.material_system` and persists.

- [ ] **Step 2: Run it and verify it fails**

- [ ] **Step 3: Author the Material workspace tree**

```
MaterialWorkspace (VBoxContainer) [material_workspace.gd]
  ShadingPanel (shading_panel.tscn — coordinator/facade)
    Body (HBoxContainer, expand)
      LibraryPanel (material_library_panel.tscn, 300 dp, collapsible)
      EditorPanel (material_editor_panel.tscn, expand)
    AssignBar (material_assign_bar.tscn, 56 dp)
```

`ShadingPanel` is the coordinator inside `material_workspace.tscn`; it owns the
library, editor, selection and assign path. The workspace does not duplicate its
logic. `MaterialWorkspace.shading_panel()` returns the mounted coordinator.

Responsive library: `<600` dp becomes a single overlay with a scrim, `600–767`
240 dp, `768–1023` 280 dp, `≥1024` 300 dp. It collapses to its 44 dp header and
persists `ui.material_library_expanded`.

- [ ] **Step 4: Refactor `shading_panel.gd` to build-if-absent / bind**

Keep every public method: `material_sheet()`, `material_editor()`, `assign_button()`, `select_material()`, `selected_material_id()`, `assign_selected()`, `new_material()`, `refresh()`, `set_target()`, `target()`.

- [ ] **Step 5: Move light actions to the Scene context**

The old Shading workspace's `Add light` and light menu become Scene context overflow actions. They call the existing `_open_light_menu()` path. Lighting stays a scene activity.

- [ ] **Step 6: Run the materials, shell, and smoke suites**

```bash
for suite in materials shell smoke; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio "res://tests/$suite.tscn" || exit 1
done
```

- [ ] **Step 7: Commit**

```bash
git add studio/src/ui/scenes/shading_panel.tscn studio/src/ui/scenes/material_* \
  studio/src/ui/shading_panel.gd studio/src/app/material_workspace.* \
  studio/src/app/editor.gd studio/tests
git commit -m "feat(material): author the Material Editor workspace"
```

---

## Task 18: Migrate the remaining panels and finish float behavior

**Files:**
- Create: `studio/src/ui/scenes/rig_panel.tscn`, `render_panel.tscn`,
  `menu_panel.tscn`, `timeline_header.tscn`
- Modify: `studio/src/ui/rig_panel.gd`, `render_panel.gd`, `timeline.gd`
- Modify: `studio/src/app/rig_float.*`, `render_float.*`, `editor.gd`
- Modify: `studio/tools/scene_checks.gd` (manifest entries)
- Modify: `studio/tests/rig.gd`, `studio/tests/shell.gd`,
  `studio/tests/ui_scenes.gd`, `studio/tests/smoke.gd`,
  `studio/tests/object_visuals.gd`, `studio/tests/capture.gd`

**Interfaces:**
- Consumes: captured RigPanel/RenderPanel chrome; existing rig/render behavior.
- Produces: Rig/Render floats with context takeover, geometry persistence, Back precedence, and imported-skeleton guard.

- [ ] **Step 1: Add the failing float test**

In `studio/tests/rig.gd`:

```gdscript
editor.set_workspace("scene")
editor.open_rig_float()
await get_tree().process_frame
_check(editor._rig_float.visible, "the Rig float opens")
_check(editor._context_bar.visible_action_ids().has("pose"),
	"the context bar switches to Rig actions")
_check(not editor._render_float.visible, "opening Rig closes Render")
editor._rig_float.set_expanded(false)
await get_tree().process_frame
_check(not editor._rig_float.expanded() and editor._rig_float.size.y <= 44.5,
	"collapsing the float keeps its 44 dp header")
editor.close_rig_float()
_check(editor.workspace() == "scene", "closing the Rig float stays in Scene")
editor.open_rig_float()
editor.set_workspace("graph")
await get_tree().process_frame
_check(not editor._rig_float.visible, "leaving Scene closes the Rig float")
editor.set_workspace("scene")
_check(not editor._rig_float.visible, "returning to Scene does not silently reopen it")
```

Add: resize while open clamps inside the safe area; geometry survives a project close/open; Android Back closes the float before changing workspace; imported skeleton without a runtime `Skeleton3D` keeps Edit disabled with the existing reason.

- [ ] **Step 2: Run it and verify it fails**

- [ ] **Step 3: Capture/refactor RigPanel and RenderPanel**

Capture static chrome only; strip bone rows, preview images and live values. `_ensure_built()` must not duplicate when the scene is present. Imported-skeleton behavior is unchanged: use the runtime `Skeleton3D`; never fabricate bones.

Capture the timeline header chrome as `timeline_header.tscn` in the same pass
(clip selector, segment controls, presets, fit; canvas, dope rows, popups, and
dynamic labels stripped). The Scene collapsed transport is already
`transport_bar.tscn`; do not duplicate it. Refactor `timeline.gd` to bind the
authored header when present and keep its build fallback for direct `.new()`
tests. Add the scene to `scene_checks.gd`.

- [ ] **Step 4: Finish float behavior**

- Context takeover for Rig and Render action sets.
- Mutual exclusion.
- Geometry persistence and clamping.
- Collapse keeps the header; close returns to Scene actions.
- Render HUD, render transport, look-through, media export and GLB export stay unchanged.
- In look-through the active float hides and is restored on exit; the rig
  overlay and camera state follow the 0.1.5 rules. `object_visuals.gd` keeps
  the same reachability, protoscope, and exit-restore assertions against
  `_rig_float` instead of the old reserved `_workspace_panel`.
- Back precedence: menu → overlay/drawer → float → camera → workspace/home.
- The project menu gains `Reset layout`: clear panel geometry/expanded
  preferences (`ui.rig_float.*`, `ui.render_float.*`, `ui.scene.*`,
  `ui.timeline.band_height`, `ui.scene.column_width`,
  `ui.graph.canvas_height`, `ui.graph_strip_expanded`, material/graph panel
  widths) and restore defaults without touching the document. Test it from the
  project menu.

Rewrite the `capture.gd` actions for the new shells:

- `timeline` / `timeline-folded` → Scene, then `_timeline_panel` expanded or
  collapsed (`set_timeline_expanded`).
- `graph` → Graph Editor, select a channel that carries keys, select a segment.
- `render` → Scene with `open_render_float()`; `quick-render` stays render mode.
- `workspace` → capture the three-segment workspace bar (the More menu is gone).
- Geometry logging replaces `_center` with `_scene_workspace.body()`.

- [ ] **Step 5: Run the rig, shell, ui-scenes, and smoke suites**

```bash
for suite in rig shell ui_scenes smoke object_visuals capture; do
  XDG_DATA_HOME=$(mktemp -d) /tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
    --headless --path studio "res://tests/$suite.tscn" || exit 1
done
```

- [ ] **Step 6: Commit**

```bash
git add studio/src/ui/scenes/rig_panel.tscn studio/src/ui/scenes/render_panel.tscn \
  studio/src/ui/scenes/menu_panel.tscn studio/src/ui/scenes/timeline_header.tscn \
  studio/src/ui/rig_panel.gd studio/src/ui/render_panel.gd studio/src/ui/timeline.gd \
  studio/src/ui/components/transport_bar.gd studio/tools/scene_checks.gd \
  studio/src/app/rig_float.* studio/src/app/render_float.* studio/src/app/editor.gd studio/tests
git commit -m "feat(floats): finish Rig and Render floating panels"
```

---

## Task 19: Full gate, visual pass, version 0.2.0, CI

**Files:**
- Modify: `/tmp/opencode/kinema-gates.sh` (local gate runner; add new suites)
- Modify: `studio/src/ui/settings_panel.gd` (`APP_VERSION`)
- Modify: `.github/workflows/build.yml` (version name/code/artifact)
- Modify: `docs/superpowers/specs/2026-11-10-kinema-ui-rebuild-design.md` only if a verification fact changed
- Create: `/tmp/opencode/kinema-0.2.0-visual/*.png` (evidence, not committed)

- [ ] **Step 1: Add the new suites to the gate runner**

In `/tmp/opencode/kinema-gates.sh`, add `ui_scenes basalt graph_library class_cache
feedback_assign feedback_timeline feedback_chrome feedback_graph feedback_gizmos
feedback_scroll` to the suite loop. These six suites are the F1–F12 evidence; the
gate is not complete without them.

- [ ] **Step 2: Bump the version**

`studio/src/ui/settings_panel.gd`:

```gdscript
const APP_VERSION := "0.2.0"
```

`.github/workflows/build.yml`: `-Pexport_version_code=3`, `-Pexport_version_name=0.2.0`, every `0.1.5` artifact/name/assertion to `0.2.0`, versionCode assertion to `3`, artifact `Kinema-Studio-0.2.0-arm64-debug`.

- [ ] **Step 3: Run the full gate headless and with xvfb**

```bash
GODOT=/tmp/onyx-godot/Godot_v4.7.2-stable_linux.arm64 \
  /tmp/opencode/kinema-gates.sh /root/kinema/.worktrees/kinema-feedback-integration \
  /tmp/opencode/gates-0.2.0 --with-xvfb
```

Expected: every step exits 0, no `FAIL`, no `SCRIPT ERROR`.

Before accepting the gate, prove no removed hook survived in code or tests:

```bash
! git grep -nE "_animate_pane|_panel_spacer|_workspace_menu|workspace_tab\(|more_button\(|more_workspaces_requested" \
  -- studio/src studio/tests
! git grep -nE "(editor|_editor)\._center\b" -- studio/src studio/tests
! git grep -nE "_fps_chip|_quick_render_button|performance_requested|quick_render_requested" \
  -- studio/src studio/tests
```

The removed names must not appear in `studio/src` or `studio/tests`; docs may
mention them as history.

- [ ] **Step 4: Capture the visual evidence**

At 360 × 640, 600 × 960, 915 × 412 and 1280 × 800, capture Scene, Graph, Material, Rig float and Render float. Include the expanded Scene timeline with a saved graph in the Assign picker, the scrolled top toolbar at its right edge, the editing Graph canvas at the 160 dp floor, and selected camera/sun/omni helpers. Inspect each image for: no clipped 44 dp target, stage ≥480 × 160 dp, pure black background, no colored chrome, no panel covering the whole stage, no fake rows, no white/black toggle, no residual gray hover, docked timeline with a selectable stage, and 3D helper lines rather than flat 2.5D doodles. Record paths.

- [ ] **Step 5: Verify the class cache is fresh and the staging is correct**

```bash
scripts/prepare-basalt.sh --check
```

Expected: exit 0, `CLASS CACHE OK`.

- [ ] **Step 6: Build the APK in CI**

Push the branch, dispatch the workflow, wait for success, download `Kinema-Studio-0.2.0-arm64-debug.apk`, and verify:

- `versionCode='3'`, `versionName='0.2.0'`, package `studio.kinema.app`;
- `assets/basalt_ui/controls/bs_button.gd` and `assets/.godot/global_script_class_cache.cfg` are inside the APK;
- ABI `arm64-v8a`;
- SHA-256 recorded.

- [ ] **Step 7: Final review**

Run a fresh review of the whole branch against the spec's §13 feature map and
`docs/superpowers/specs/2026-11-16-post-task-10-feedback.md`. Confirm:

- F1–F12 each have a passing assertion in its `feedback_*` suite and a visual or
  device-only check where the finding is not headless-testable.
- Every row is reachable, every panel collapses, every float takes over the
  context, saved graphs apply/edit/update/save-as/undo/persist.
- The timeline is docked at 360/600/915/1280, the toolbar reaches its last tool,
  the tree and graph splitters persist, and the HUD has no FPS/render buttons.
- No 0.1.5 test assertion was deleted without a stronger replacement.
- The merge order C → A → B → D → E → F is recorded, and every merge gate ran.

List device-only unverified items in the report; do not claim them as passed.

- [ ] **Step 8: Commit**

```bash
git add studio/src/ui/settings_panel.gd .github/workflows/build.yml
git commit -m "chore(release): prepare Kinema Studio 0.2.0"
```

---

## Execution notes

- Before any suite, run `scripts/prepare-basalt.sh`.
- Use an isolated `XDG_DATA_HOME` for every headless run; shared prefs cause false rig size failures.
- The pinned Godot binary crashes in `--editor`/`--import` mode in this environment. Scene editing is validated headlessly; do not claim visual editor verification.
- If the converter loses a static node twice, fall back to hand-authoring that panel from its script structure and record the decision in the task report.
- If `BSSegmented.icons`, `BSToggle`/`BSListItem` hover, or `BSFormField` type variation break, patch `basalt_ui/` and record it in `basalt_ui/PATCHES.md`.
- Do not merge PR #1 or move the 0.1.5 tag/branch.
