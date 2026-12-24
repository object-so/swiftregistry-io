#!/usr/bin/env bash
# Single-host isolated GC identity; no API-exec fallback. The systemd timer schedules it, not this script.
set -euo pipefail
exec python3 "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/gc-artifacts-prod.py" "$@"
