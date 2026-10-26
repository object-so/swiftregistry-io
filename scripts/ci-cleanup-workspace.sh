#!/usr/bin/env bash
set -euo pipefail

# The workflow supplies this only after the pinned checkout step succeeds (Git or REST archive).
[[ "${GITHUB_ACTIONS:-}" == true ]] || exit 64
[[ "${CI_CHECKOUT_OWNED:-}" == true ]] || exit 64
workspace="${GITHUB_WORKSPACE:?}"
[[ "$workspace" == /* && "$workspace" != / && -d "$workspace" ]] || exit 64
find "$workspace" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
[[ -z "$(find "$workspace" -mindepth 1 -maxdepth 1 -print -quit)" ]]
