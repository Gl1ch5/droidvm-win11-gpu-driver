#!/usr/bin/env bash
# Network smoke test: apply the actual KMD series without installing a compiler.
set -euo pipefail
cd "$(dirname "$0")/.."
test -f scripts/local-build.sh || { echo 'Missing local build entry point'; exit 1; }
log=$(bash scripts/local-build.sh --fetch-only)
grep -F 'virtio-drivers-windows-rs @ ' <<<"$log"
if bash scripts/local-build.sh --invalid >/dev/null 2>&1; then exit 1; fi
