#!/usr/bin/env bash
# Convenience shim so `bash run.sh <command>` keeps working from a checkout.
# The implementation lives in src/r2_sync_util/run.sh so that it ships inside
# the installed package (see README: "Install as a command").
set -euo pipefail
here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
export R2_SYNC_PROG="${R2_SYNC_PROG:-bash run.sh}"
exec bash "$here/src/r2_sync_util/run.sh" "$@"
