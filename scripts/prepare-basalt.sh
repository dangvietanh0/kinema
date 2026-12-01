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
