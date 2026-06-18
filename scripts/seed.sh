#!/usr/bin/env bash
# 데모 데이터 시드. `make seed` 가 호출한다.
#
# Phase 0: 데이터베이스 마이그레이션을 멱등적으로 적용하는 것까지 보장한다.
# 데모 org/scope/package/release 시드는 도메인 모델이 생기는 Phase 1에서 이 스크립트에 추가한다.
set -euo pipefail
cd "$(dirname "$0")/.."

if ! docker info >/dev/null 2>&1; then
  echo "✗ Docker 데몬이 실행 중이 아닙니다." >&2
  exit 1
fi

echo "→ PostgreSQL 준비를 기다리고 마이그레이션을 적용합니다 (멱등)…"
docker compose up -d --wait --wait-timeout 180 postgres
docker compose run --rm migrate

echo ""
echo "✓ 마이그레이션 적용 완료."
echo "  데모 데이터(org/scope/package/release) 시드는 Phase 1(도메인 모델)에서 추가됩니다."
