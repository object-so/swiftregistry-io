# mcp — MCP 서버 (TypeScript)

AI 에이전트가 Swift Registry를 다룰 수 있도록 도구를 노출하는 Model Context Protocol(MCP) 서버입니다. 에이전트는 이 서버를 통해 패키지를 조회·발행하고, SwiftPM 레지스트리 설정을 생성하며, Xcode/CI 빌드 문제를 진단할 수 있습니다.

## 현재 상태

이른 단계(early phased build, pre-1.0)입니다. 서버 골격과 도구 9종의 계약이 있고(#99), 도구 8종이 구현되어 있습니다(#100, #101). `import-request` 하나는 아직 지원하지 않습니다 — 관리 API 가 대시보드 세션으로만 인증하기 때문이며(#392), 부르면 대시보드에서 요청하라는 안내를 돌려줍니다.

## 동작 모드

- **온라인 모드** — Registry API를 호출해 조회·발행·진단을 수행합니다. 토큰 인증을 사용합니다.
- **오프라인 설정 생성 모드(offline config-generation)** — 네트워크 없이 SwiftPM 레지스트리 설정 파일을 생성합니다. 에어갭/제한 네트워크 환경에서 유용합니다.

## 인증

토큰 기반 인증을 사용합니다. 토큰은 환경변수로 주입하며 로그에 남기지 않습니다. 토큰은 백엔드에서 저장 시 해시됩니다(`TOKEN_HASH_PEPPER`).

## 도구 9종

이름·모드·토큰 필요 여부·입력과 출력의 스키마는 `contracts/mcp/<이름>.json` 이 정본입니다. 서버는 입력을 부르기 전에, 출력을 돌려주기 전에 그 스키마로 검증합니다.

| 도구 | 모드 | 토큰 | 하는 일 |
|---|---|---|---|
| `setup-instructions` | 오프라인 | 불필요 | SwiftPM 패키지·Xcode 프로젝트를 레지스트리에 연결하는 절차를 안내합니다 |
| `generate-registries` | 오프라인 | 불필요 | `registries.json` 을 만듭니다(토큰은 넣지 않습니다) |
| `generate-mirrors` | 오프라인 | 불필요 | `mirrors.json` 을 만듭니다 |
| `analyze-graph` | 오프라인 | 불필요 | 해석된 의존성에서 Git URL 과 레지스트리 식별자의 충돌, 레지스트리가 맡지 않는 스코프를 찾습니다 |
| `no-github-check` | 오프라인 | 불필요 | 해석된 의존성이 공개 호스트를 직접 가리키는지 검사합니다 |
| `signing-doctor` | 오프라인 | 불필요 | 서명 인증서와 신뢰 루트까지의 체인을 진단합니다 |
| `ci-snippet` | 오프라인 | 불필요 | CI 설정 스니펫을 만듭니다(시크릿은 변수 참조로만) |
| `package-info` | 온라인 | 필요 | 패키지의 릴리스 목록이나 릴리스 하나의 메타데이터를 조회합니다 |
| `import-request` | 온라인 | 필요 | 상류 Git 저장소나 레지스트리의 미러를 요청합니다 |

### 어떤 도구가 CLI 를 부르는가

- `setup-instructions`, `generate-registries`, `generate-mirrors` 는 이 패키지만으로 동작합니다. `generate-mirrors` 는 자격 증명이 낄 수 없는 두 형태(https URL, `scope.name` 식별자)만 받습니다 — 로컬 경로나 다른 URL 형태는 CLI 의 `mirror add` 를 쓰십시오.
- `ci-snippet`, `no-github-check`, `analyze-graph`, `signing-doctor` 는 **설치된 `swiftregistry` CLI 를 불러** 그 결과를 돌려줍니다(CLI·서버와 항상 같은 답을 내기 위해서입니다). CLI 는 `PATH` 에서 찾고, 다른 위치면 `SWIFTREGISTRY_CLI` 에 경로를 적습니다. CLI 가 없으면 설치를 안내하는 오류를 돌려줍니다. 네트워크와 토큰은 쓰지 않습니다.
- 이 도구들은 **받은 내용만** 봅니다. 받은 텍스트를 임시 디렉터리에 두고 CLI 를 부른 뒤 지우며, 그동안 CLI 의 `HOME` 도 그 디렉터리로 돌립니다 — 이 컴퓨터의 사용자 수준 `registries.json` 이나 설치된 신뢰 루트가 답에 섞이지 않습니다. `signing-doctor` 는 넘겨준 신뢰 루트만 씁니다.
- `package-info` 는 레지스트리의 읽기 API 를 부릅니다. 주소는 `REGISTRY_BASE_URL`, 토큰은 `SWIFTREGISTRY_TOKEN` 에서 읽습니다. 토큰은 `Authorization` 헤더로만 보내고 결과나 오류 문구에 넣지 않으며, 리다이렉트를 따라가지 않습니다. 물은 패키지·버전과 다른 응답이 오면 실패로 돌려줍니다.

`mcp/schemas` 는 `contracts/mcp` 의 사본입니다(`pnpm sync-schemas` 가 복사하고, `pnpm lint` 가 두 곳이 같은지 확인합니다). 계약을 고치면 사본을 함께 커밋합니다.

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
pnpm build        # contracts/mcp 를 schemas/ 로 복사하고 dist/ 로 컴파일
pnpm test
pnpm dev          # 소스를 지켜보며 다시 컴파일만 한다(서버를 띄우지 않는다)
```

MCP 클라이언트(에이전트)에는 빌드한 진입점을 **직접** 연결합니다. `mcp/` 안에서는 다음과 같이 띄웁니다.

```bash
node dist/src/index.js
```

클라이언트 설정에는 작업 디렉터리에 기대지 않도록 **절대 경로**를 적으십시오(`node /…/swiftregistry-io/mcp/dist/src/index.js`).

stdout 은 MCP 프로토콜 전용입니다. `pnpm start` 는 같은 파일을 실행하지만 pnpm 이 stdout 에 스크립트 안내를 먼저 찍으므로, 클라이언트 설정에는 `pnpm` 이 아니라 위의 `node` 명령을 쓰십시오(손으로 띄워 볼 때는 `pnpm --silent start`).

런타임에 필요한 주요 환경변수입니다(루트 `.env`에서 로드).

| 변수 | 용도 |
|---|---|
| `REGISTRY_BASE_URL` | 온라인 모드에서 호출할 Registry API 주소 |
| `SWIFTREGISTRY_TOKEN` | `package-info` 가 쓰는 읽기 토큰(환경변수로 주입, 커밋 금지) |
| `SWIFTREGISTRY_CLI` | `swiftregistry` CLI 의 경로(`PATH` 에 없을 때) |

빌드는 루트 `make build-mcp` / `make build`로도 실행됩니다.
