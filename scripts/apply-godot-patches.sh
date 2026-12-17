#!/usr/bin/env bash
# Apply Prodot Studio's engine fixes to a pinned Godot 4.7.2-stable source tree
# before the Android template is compiled.
#
# Usage:
#   scripts/apply-godot-patches.sh /path/to/godot-4.7.2-stable
#
# Every file in scripts/godot-patches/*.patch is applied in name order with
# `git apply`. The script is idempotent: a patch that is already applied is
# skipped, and a patch that neither applies nor is already present fails the
# build instead of shipping an engine without the fix.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PATCH_DIR="$ROOT/scripts/godot-patches"

if [[ $# -lt 1 ]]; then
    echo "usage: $0 /path/to/godot-4.7.2-stable" >&2
    exit 2
fi

GODOT_SRC="$(cd "$1" && pwd)"
if [[ ! -f "$GODOT_SRC/version.py" ]]; then
    echo "error: '$GODOT_SRC' does not look like a Godot source tree" >&2
    exit 1
fi

shopt -s nullglob
patches=("$PATCH_DIR"/*.patch)
if [[ ${#patches[@]} -eq 0 ]]; then
    echo "No engine patches to apply."
    exit 0
fi

for patch in "${patches[@]}"; do
    name="$(basename "$patch")"
    if git -C "$GODOT_SRC" apply --check "$patch" 2>/dev/null; then
        git -C "$GODOT_SRC" apply "$patch"
        echo "Applied $name"
    elif git -C "$GODOT_SRC" apply --check --reverse "$patch" 2>/dev/null; then
        echo "Already applied $name"
    else
        echo "error: $name does not apply to $GODOT_SRC" >&2
        git -C "$GODOT_SRC" apply --check -v "$patch" || true
        exit 1
    fi
done
