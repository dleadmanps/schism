#!/usr/bin/env bash
# Headless Blender. Usage: tools/blender/world_blender.sh script.py [-- args]
cd "$(dirname "$0")/../.." || exit 1
exec timeout "${BLENDER_TIMEOUT:-900}" blender -b --python-exit-code 1 --python "$@"
