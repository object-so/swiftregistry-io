#!/usr/bin/env bash
# 데모 데이터 시드. `make seed` 가 호출하며 COMPOSE/COMPOSE_FILE 를 전달한다.
#
# `swiftregistry seed`(seed 서비스)가 마이그레이션을 적용하고 데모 org/scope/package/
# release(+artifact/repositoryMapping)를 **멱등**하게 생성한다(반복 실행해도 안전).
set -euo pipefail
cd "$(dirname "$0")/.."

COMPOSE="${COMPOSE:-docker compose}"
COMPOSE_FILE="${COMPOSE_FILE:-docker-compose.yml}"

if [ "$COMPOSE" = "docker compose" ] && ! docker info >/dev/null 2>&1; then
  echo "✗ Docker 데몬이 실행 중이 아닙니다." >&2
  exit 1
fi

echo "→ PostgreSQL 준비를 기다리고 마이그레이션 적용 + 데모 데이터를 시드합니다 (멱등)…"
$COMPOSE -f "$COMPOSE_FILE" up -d --wait --wait-timeout 180 postgres
# --build: 마이그레이션/시드를 변경한 뒤 stale 이미지로 거짓 성공하지 않도록 실행 전에 재빌드한다.
$COMPOSE -f "$COMPOSE_FILE" run --rm --build seed

echo ""
echo "✓ 마이그레이션 적용 + 데모 데이터 시드 완료(org=demo, scope=demo, package=demo.example, release=1.0.0)."
