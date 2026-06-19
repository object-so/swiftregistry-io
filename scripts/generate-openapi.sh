#!/usr/bin/env bash
# Swift Registry — OpenAPI 검증/생성.
#
# read API의 OpenAPI 스펙은 contracts/openapi/registry-read-v1.yaml에 **손으로 유지**한다(정본 와이어
# 계약). 이 스크립트는 그 스펙이 잘 형성됐고 5종 read 경로를 누락 없이 포함하는지 검증한다(make openapi).
# 코드-우선 생성기가 추가되면 이 스크립트가 산출 단계로 확장된다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SPEC="$ROOT/contracts/openapi/registry-read-v1.yaml"

if [ ! -f "$SPEC" ]; then
  echo "✗ OpenAPI 스펙이 없습니다: $SPEC" >&2
  exit 1
fi

# YAML 파싱 + 필수 경로/구성요소 존재 검증(파이썬 표준 라이브러리 yaml가 없으면 안내).
PYTHON="${PYTHON:-python3}"
"$PYTHON" - "$SPEC" <<'PY'
import sys
try:
    import yaml
except ImportError:
    print("✗ PyYAML이 필요합니다(pip install pyyaml). 검증을 건너뜁니다.", file=sys.stderr)
    sys.exit(2)

spec = yaml.safe_load(open(sys.argv[1], encoding="utf-8"))
assert spec.get("openapi", "").startswith("3."), "openapi 3.x가 아닙니다"
paths = spec.get("paths", {})
required = [
    "/{scope}/{name}",
    "/{scope}/{name}/{version}",
    "/{scope}/{name}/{version}/Package.swift",
    "/{scope}/{name}/{version}.zip",
    "/identifiers",
]
missing = [p for p in required if p not in paths]
assert not missing, f"누락된 read 경로: {missing}"

# problem+json 스키마 + Content-Version 헤더가 정의돼 있어야 한다.
comps = spec.get("components", {})
assert "Problem" in comps.get("schemas", {}), "Problem 스키마 누락"
assert "ContentVersion" in comps.get("headers", {}), "ContentVersion 헤더 누락"

print(f"✓ OpenAPI 검증 통과: {len(paths)}개 경로, problem+json·Content-Version 포함")
PY

echo "→ contracts/openapi/registry-read-v1.yaml (read API v1)"
