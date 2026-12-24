#!/usr/bin/env bash
# Headless Godot. Usage: tools/godot.sh [godot args...]
cd "$(dirname "$0")/.." || exit 1
exec timeout "${GODOT_TIMEOUT:-170}" godot --headless --path . "$@"
