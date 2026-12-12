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
