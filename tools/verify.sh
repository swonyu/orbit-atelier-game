#!/bin/zsh
# Compatibility entry point. Explicit phases and a current slot receipt are required.
set -eu
orbit_project_root="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
exec python3 "$orbit_project_root/tools/qa_matrix.py" "$@"
