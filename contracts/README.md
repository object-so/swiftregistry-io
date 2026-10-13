# contracts — 계약 (OpenAPI · MCP · 레지스트리 사양 노트)

서로 다른 패키지(`web` ↔ `server`, 에이전트 ↔ `mcp`)가 의존하는 인터페이스 계약을 모아 두는 곳입니다. 이 디렉터리는 단일 진실 공급원(single source of truth) 역할을 하며, 타입 생성과 검증의 기준이 됩니다.

## 현재 상태

`openapi/`·`registry-spec-notes/`는 이미 채워져 있습니다(Phase 2~3 구현과 함께 누적). `mcp/`에는 도구 9종의 계약이 있습니다(Phase 11, #99). 파일 하나가 도구 하나이며 `name`·`title`·`description`·`mode`(`offline`/`online`)·`requiresToken`·`inputSchema`·`outputSchema`(JSON Schema 2020-12)를 담습니다. `mcp/schemas`는 이 디렉터리의 사본입니다.

## 디렉터리 구조

```
contracts/
  openapi/              OpenAPI 스펙(손으로 유지 — 정본 와이어 계약). web 타입 클라이언트의 입력
  mcp/                  MCP 도구 입력/출력 JSON Schema. mcp 서버 도구 계약의 정본
  registry-spec-notes/  SwiftPM 레지스트리 프로토콜 해석·결정 노트
```

## OpenAPI는 손으로 유지 + 검증

`openapi/`의 스펙(`registry-read-v1.yaml`·`management-v1.yaml`)은 **손으로 작성·수정**합니다. 백엔드가 스펙에서 코드를 생성하지도, 스펙이 백엔드에서 생성되지도 않습니다 — `scripts/generate-openapi.sh`는 두 스펙의 필수 경로·스키마·헤더 누락을 검증하는 스크립트입니다(생성기 아님). 흐름은 다음과 같습니다.

```mermaid
flowchart LR
    OpenAPI["contracts/openapi (손으로 유지)"] -->|validate| Script["scripts/generate-openapi.sh"]
    OpenAPI -->|타입 생성| Web["web/ (타입 클라이언트)"]
```

```bash
make openapi          # scripts/generate-openapi.sh 실행 → 두 스펙의 필수 경로·스키마 검증
```

코드-우선 생성기가 추가되면 이 스크립트가 산출 단계로 확장됩니다(현재는 검증 전용).

## MCP 계약

`mcp/`는 mcp 서버가 노출하는 도구의 입력/출력 스키마(JSON Schema)를 정본으로 둡니다. 런타임 스키마는 `mcp/schemas`에서 이를 참조합니다(Phase 11).

## 레지스트리 사양 노트

`registry-spec-notes/`는 SwiftPM 레지스트리 프로토콜을 구현하면서 내린 해석·결정·예외 처리 근거를 기록합니다. 산문은 한국어로 작성하되 식별자·경로·헤더·미디어 타입 등은 영문 원형을 유지합니다.

## 개발 메모

- 계약 변경은 소비자(`web` 타입, `mcp` 도구)에 파급되므로, 변경 시 관련 패키지 빌드를 함께 확인합니다.
- OpenAPI 스펙 변경 시 서버 라우트와 어긋나지 않는지 직접 대조하고, `make openapi`로 필수 경로·스키마 누락을 검증합니다.
