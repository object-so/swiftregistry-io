# contracts — 계약 (OpenAPI · MCP · 레지스트리 사양 노트)

서로 다른 패키지(`web` ↔ `server`, 에이전트 ↔ `mcp`)가 의존하는 인터페이스 계약을 모아 두는 곳입니다. 이 디렉터리는 단일 진실 공급원(single source of truth) 역할을 하며, 타입 생성과 검증의 기준이 됩니다.

## 현재 상태

이른 단계(early phased build, pre-1.0)이며 하위 디렉터리는 아직 비어 있습니다. 계약은 대응하는 구현 페이즈와 함께 채워집니다.

- `openapi/` — 백엔드 API가 만들어지는 Phase 2 전후로 생성됩니다.
- `mcp/` — mcp 서버가 구현되는 Phase 11에서 채워집니다.
- `registry-spec-notes/` — SwiftPM 레지스트리 프로토콜 구현 중(Phase 2~3) 누적됩니다.

## 디렉터리 구조

```
contracts/
  openapi/              OpenAPI 스펙(백엔드에서 생성). web 타입 클라이언트의 입력
  mcp/                  MCP 도구 입력/출력 JSON Schema. mcp 서버 도구 계약의 정본
  registry-spec-notes/  SwiftPM 레지스트리 프로토콜 해석·결정 노트
```

## OpenAPI는 백엔드에서 생성

`openapi/`의 스펙은 손으로 작성하지 않고 **백엔드(`server`)에서 생성**합니다. 흐름은 다음과 같습니다.

```mermaid
flowchart LR
    Server["server/ (RegistryAPI)"] -->|generate| OpenAPI["contracts/openapi"]
    OpenAPI -->|타입 생성| Web["web/ (타입 클라이언트)"]
```

```bash
make openapi          # scripts/generate-openapi.sh 실행 → contracts/openapi 갱신
```

스크립트가 아직 없으면(Phase 2 이전) `make openapi`는 안내 메시지만 출력합니다.

## MCP 계약

`mcp/`는 mcp 서버가 노출하는 도구의 입력/출력 스키마(JSON Schema)를 정본으로 둡니다. 런타임 스키마는 `mcp/schemas`에서 이를 참조합니다(Phase 11).

## 레지스트리 사양 노트

`registry-spec-notes/`는 SwiftPM 레지스트리 프로토콜을 구현하면서 내린 해석·결정·예외 처리 근거를 기록합니다. 산문은 한국어로 작성하되 식별자·경로·헤더·미디어 타입 등은 영문 원형을 유지합니다.

## 개발 메모

- 계약 변경은 소비자(`web` 타입, `mcp` 도구)에 파급되므로, 변경 시 관련 패키지 빌드를 함께 확인합니다.
- 생성물(OpenAPI)은 수동 편집하지 말고 백엔드 소스를 고쳐 재생성합니다.
