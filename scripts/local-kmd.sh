#!/usr/bin/env bash
# Compatibility wrapper: builds KMD in an ephemeral WSL workspace copied from
# the Windows canonical repo, copies artifacts back, and deletes the temp dir.
set -euo pipefail
exec "$(dirname "$0")/local-build.sh" --target kmd "$@"
