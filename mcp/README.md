# mcp — MCP 서버 (TypeScript)

AI 에이전트가 Swift Registry를 다룰 수 있도록 도구를 노출하는 Model Context Protocol(MCP) 서버입니다. 에이전트는 이 서버를 통해 패키지를 조회·발행하고, SwiftPM 레지스트리 설정을 생성하며, Xcode/CI 빌드 문제를 진단할 수 있습니다.

## 현재 상태

이른 단계(early phased build, pre-1.0)이며 `src/`·`schemas/`는 아직 비어 있습니다. MCP 서버는 **Phase 11**에서 구현됩니다. `package.json`이 없는 동안 `make build-mcp`는 자동으로 건너뜁니다.

## 동작 모드

- **온라인 모드** — Registry API를 호출해 조회·발행·진단을 수행합니다. 토큰 인증을 사용합니다.
- **오프라인 설정 생성 모드(offline config-generation)** — 네트워크 없이 SwiftPM 레지스트리 설정 파일을 생성합니다. 에어갭/제한 네트워크 환경에서 유용합니다.

## 인증

토큰 기반 인증을 사용합니다. 토큰은 환경변수로 주입하며 로그에 남기지 않습니다. 토큰은 백엔드에서 저장 시 해시됩니다(`TOKEN_HASH_PEPPER`).

## 도구 9종(계획)

Phase 11 에픽에서 정확한 입력/출력 스키마가 확정됩니다. 계획된 도구 묶음은 다음과 같습니다.

1. 패키지 검색 — scope/name 기준 조회
2. 릴리스 목록 — 특정 패키지의 버전 나열
3. 릴리스 메타데이터 조회 — manifest·체크섬·서명 정보
4. 패키지 발행(publish) — 아카이브 업로드/등록
5. SwiftPM 레지스트리 설정 생성 — `registries.json` 등 (오프라인 모드 지원)
6. Xcode/프로젝트 설정 진단(doctor)
7. 레지스트리/Git 충돌 분석(analyze)
8. no-GitHub 빌드 검증 — 공개 호스트 차단 검사
9. 미러/마이그레이션 보조 — Git→레지스트리 전환 지원

도구 계약(JSON Schema)은 `contracts/mcp`에 정본으로 두고, 런타임 스키마는 `mcp/schemas`에서 참조합니다.

## 계획된 구조

```
mcp/
  package.json
  src/            서버 진입점, 도구 핸들러, API 클라이언트, 인증
  schemas/        도구 입력/출력 스키마 (contracts/mcp 기준)
```

## 로컬 개발 메모

```bash
cd mcp
pnpm install
pnpm build
pnpm dev          # 또는 MCP 클라이언트(에이전트)에 stdio로 연결
```

런타임에 필요한 주요 환경변수입니다(루트 `.env`에서 로드).

| 변수 | 용도 |
|---|---|
| `REGISTRY_BASE_URL` | 온라인 모드에서 호출할 Registry API 주소 |
| (토큰) | 토큰 인증 값 (환경변수로 주입, 커밋 금지) |

빌드는 루트 `make build-mcp` / `make build`로도 실행됩니다.
