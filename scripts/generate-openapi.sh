#!/usr/bin/env bash
# Swift Registry — OpenAPI 검증/생성.
#
# read API의 OpenAPI 스펙은 contracts/openapi/registry-read-v1.yaml에 **손으로 유지**한다(정본 와이어
# 계약). 이 스크립트는 그 스펙이 존재하고 5종 read 경로·problem+json·Content-Version을 누락 없이 포함
# 하는지 검증한다(make openapi). 외부 의존성 없이 동작하며(grep), PyYAML이 있으면 YAML 파싱까지 추가
# 검증한다. 코드-우선 생성기가 추가되면 이 스크립트가 산출 단계로 확장된다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SPEC="$ROOT/contracts/openapi/registry-read-v1.yaml"

if [ ! -f "$SPEC" ]; then
  echo "✗ OpenAPI 스펙이 없습니다: $SPEC" >&2
  exit 1
fi

# 의존성 없는 1차 검증(grep): 필수 경로·스키마·헤더 토큰 존재 확인.
fail=0
check() {
  if grep -qF "$1" "$SPEC"; then :; else echo "✗ 누락: $2" >&2; fail=1; fi
}
check "openapi: 3." "openapi 3.x 선언"
check "/{scope}/{name}:" "§4.1 목록 경로"
check "/{scope}/{name}/{version}:" "§4.2 메타데이터 경로"
check "/{scope}/{name}/{version}/Package.swift:" "§4.3 매니페스트 경로"
check "/{scope}/{name}/{version}.zip:" "§4.4 아카이브 경로"
check "/identifiers:" "§4.5 식별자 경로"
check "Problem:" "Problem 스키마"
check "ContentVersion:" "Content-Version 헤더"
[ "$fail" = 0 ] || { echo "✗ OpenAPI 검증 실패" >&2; exit 1; }

# PyYAML이 있으면 YAML 파싱까지 추가 검증(없으면 건너뛴다 — 1차 검증으로 충분).
PYTHON="${PYTHON:-python3}"
if "$PYTHON" -c "import yaml" >/dev/null 2>&1; then
  "$PYTHON" -c "import sys, yaml; yaml.safe_load(open(sys.argv[1], encoding='utf-8'))" "$SPEC" \
    && echo "✓ OpenAPI 검증 통과(grep + YAML 파싱)" \
    || { echo "✗ YAML 파싱 실패" >&2; exit 1; }
else
  echo "✓ OpenAPI 검증 통과(grep; PyYAML 미설치 — 파싱 검증 생략)"
fi

echo "→ contracts/openapi/registry-read-v1.yaml (read API v1)"
