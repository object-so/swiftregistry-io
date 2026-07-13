#!/usr/bin/env bash
# Swift Registry — OpenAPI 검증/생성.
#
# OpenAPI 스펙은 contracts/openapi/ 아래에 **손으로 유지**한다(정본 와이어 계약):
#   - registry-read-v1.yaml : SwiftPM SE-0292 read API(5종 경로·problem+json·Content-Version)
#   - management-v1.yaml     : 관리 API(auth/orgs/tokens·securitySchemes·problem+json)
# 이 스크립트는 두 스펙이 존재하고 필수 경로·스키마·헤더를 누락 없이 포함하는지 검증한다(make openapi).
# 외부 의존성 없이 동작하며(grep), PyYAML이 있으면 YAML 파싱까지 추가 검증한다. 코드-우선 생성기가
# 추가되면 이 스크립트가 산출 단계로 확장된다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
READ_SPEC="$ROOT/contracts/openapi/registry-read-v1.yaml"
MGMT_SPEC="$ROOT/contracts/openapi/management-v1.yaml"

# 의존성 없는 1차 검증(grep): 필수 경로·스키마·헤더 토큰 존재 확인.
fail=0
# check <spec-file> <needle> <label>
check() {
  if [ ! -f "$1" ]; then echo "✗ OpenAPI 스펙이 없습니다: $1" >&2; fail=1; return; fi
  if grep -qF "$2" "$1"; then :; else echo "✗ 누락($(basename "$1")): $3" >&2; fail=1; fi
}

# read API(SE-0292) — 5종 read 경로 + publish + problem+json + Content-Version.
check "$READ_SPEC" "openapi: 3." "openapi 3.x 선언"
check "$READ_SPEC" "/{scope}/{name}:" "§4.1 목록 경로"
check "$READ_SPEC" "/{scope}/{name}/{version}:" "§4.2 메타데이터 경로"
check "$READ_SPEC" "/{scope}/{name}/{version}/Package.swift:" "§4.3 매니페스트 경로"
check "$READ_SPEC" "/{scope}/{name}/{version}.zip:" "§4.4 아카이브 경로"
check "$READ_SPEC" "/identifiers:" "§4.5 식별자 경로"
# §4.6 발행은 §4.2와 같은 경로 키를 공유(get+put)라 경로 존재만으로는 put 누락을 못 잡는다 — put 오퍼레이션
# 자체를 검사한다(#273: PublishController에는 있는데 스펙에서 빠졌던 드리프트 재발 방지).
check "$READ_SPEC" "summary: 소스 아카이브 발행 (§4.6)" "§4.6 발행 PUT 오퍼레이션"
check "$READ_SPEC" "Problem:" "Problem 스키마"
check "$READ_SPEC" "ContentVersion:" "Content-Version 헤더"

# management API — auth/orgs/tokens 경로 + securitySchemes + problem+json.
check "$MGMT_SPEC" "openapi: 3." "openapi 3.x 선언"
check "$MGMT_SPEC" "/api/auth/login:" "auth 로그인 경로"
check "$MGMT_SPEC" "/api/orgs:" "조직 경로"
check "$MGMT_SPEC" "/api/tokens:" "토큰 경로"
check "$MGMT_SPEC" "securitySchemes:" "securitySchemes(cookieAuth/bearerAuth)"
check "$MGMT_SPEC" "Problem:" "Problem 스키마"

[ "$fail" = 0 ] || { echo "✗ OpenAPI 검증 실패" >&2; exit 1; }

# PyYAML이 있으면 두 스펙 모두 YAML 파싱까지 추가 검증(없으면 건너뛴다 — 1차 검증으로 충분).
PYTHON="${PYTHON:-python3}"
if "$PYTHON" -c "import yaml" >/dev/null 2>&1; then
  for spec in "$READ_SPEC" "$MGMT_SPEC"; do
    "$PYTHON" -c "import sys, yaml; yaml.safe_load(open(sys.argv[1], encoding='utf-8'))" "$spec" \
      || { echo "✗ YAML 파싱 실패: $(basename "$spec")" >&2; exit 1; }
  done
  # 33번째 줄의 summary grep은 텍스트가 엉뚱한 위치로 옮겨져도 통과한다 — put 노드 자체를 구조적으로
  # 검사한다(#274 Codex 지적: §4.2와 경로 키를 공유해 텍스트 검증만으론 실제 put 누락을 못 잡음).
  "$PYTHON" -c "
import sys, yaml
spec = yaml.safe_load(open('$READ_SPEC', encoding='utf-8'))
op = spec.get('paths', {}).get('/{scope}/{name}/{version}', {})
if 'put' not in op:
    print('✗ 구조 검증 실패: /{scope}/{name}/{version}에 §4.6 발행 put 오퍼레이션 없음', file=sys.stderr)
    sys.exit(1)
" || exit 1
  echo "✓ OpenAPI 검증 통과(grep + YAML 파싱 + 구조 검사)"
else
  echo "✓ OpenAPI 검증 통과(grep; PyYAML 미설치 — 파싱/구조 검증 생략)"
fi

echo "→ contracts/openapi/registry-read-v1.yaml (read API v1)"
echo "→ contracts/openapi/management-v1.yaml (management API v1)"
