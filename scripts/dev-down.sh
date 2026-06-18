#!/usr/bin/env bash
# 로컬 개발 스택을 정리한다. `make dev-down` 이 호출한다.
# 볼륨(DB/MinIO 데이터)까지 지우려면 -v 를 전달한다: scripts/dev-down.sh -v
set -euo pipefail
cd "$(dirname "$0")/.."
echo "→ 개발 스택을 정리합니다…"
docker compose down "$@"
echo "✓ 정리 완료."
