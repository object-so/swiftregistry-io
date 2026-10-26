#!/usr/bin/env bash
set -euo pipefail

# Only a completed Actions checkout proves ownership of this disposable directory.
[[ "${GITHUB_ACTIONS:-}" == true ]] || exit 64
workspace="${GITHUB_WORKSPACE:?}"
[[ "$workspace" == /* && "$workspace" != / && -d "$workspace/.git" ]] || exit 64
find "$workspace" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
[[ -z "$(find "$workspace" -mindepth 1 -maxdepth 1 -print -quit)" ]]
