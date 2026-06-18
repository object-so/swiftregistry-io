#!/usr/bin/env bash
# 로컬 개발 스택을 기동한다(인프라 4종 + migrate + api + worker + web).
# `make dev` 가 이 스크립트를 호출하며 COMPOSE/COMPOSE_FILE 를 전달한다. 추가 인자는 compose 로 전달된다.
#
# 다중 로컬 스택과 포트가 충돌하면 .env 의 *_PORT(예: REDIS_PORT)로 회피한다.
set -euo pipefail
cd "$(dirname "$0")/.."

COMPOSE="${COMPOSE:-docker compose}"
COMPOSE_FILE="${COMPOSE_FILE:-docker-compose.yml}"

# 기본(docker compose) 사용 시에만 데몬 상태를 친절히 확인한다(커스텀 COMPOSE는 건너뜀).
if [ "$COMPOSE" = "docker compose" ] && ! docker info >/dev/null 2>&1; then
  echo "✗ Docker 데몬이 실행 중이 아닙니다. Docker Desktop을 켜고 다시 시도하세요." >&2
  exit 1
fi

echo "→ 개발 스택을 기동합니다 (build + wait)…"
$COMPOSE -f "$COMPOSE_FILE" up -d --build --wait --wait-timeout 300 "$@"

echo ""
echo "✓ 스택이 준비되었습니다:"
echo "    web          http://localhost:${WEB_PORT:-3000}"
echo "    registry API http://localhost:${API_PORT:-8080}  (/healthz, /readyz)"
echo "    MinIO 콘솔   http://localhost:${MINIO_CONSOLE_PORT:-9001}"
echo "    Mailpit      http://localhost:${MAILPIT_UI_PORT:-8025}"
