# mcp — MCP 서버 (TypeScript)

AI 에이전트가 Swift Registry 를 다룰 수 있도록 도구를 노출하는 Model Context Protocol(MCP) 서버입니다. 에이전트는 이 서버로 SwiftPM 레지스트리 설정을 만들고, 의존성과 서명 인증서를 진단하고, CI 스니펫을 만들고, 레지스트리의 패키지를 조회합니다. 패키지를 발행하는 도구는 없습니다.

## 현재 상태

이른 단계(pre-1.0)입니다. 도구 9종을 구현합니다. `import-request`는 조직의 `mirror:admin` 토큰으로 미러 프로필을 만듭니다(#392). 프로필만 저장합니다. 패키지 가져오기나 발행은 별도 절차에서 수행합니다. 관리 API 주소는 `APP_BASE_URL`을 우선하고, 없으면 `REGISTRY_BASE_URL`을 사용합니다.

## 동작 모드

- **오프라인(7종)** — 네트워크와 토큰을 쓰지 않습니다. 받은 입력만으로 설정 파일·절차·진단 결과를 만듭니다. 에어갭/제한 네트워크 환경에서도 동작합니다.
- **온라인(2종)** — `package-info`는 레지스트리의 패키지 정보를 조회하고, `import-request`는 관리 API에서 미러 프로필을 생성합니다. 두 도구 모두 각 작업에 필요한 토큰을 사용합니다.

모드를 고르는 설정은 없습니다. 도구마다 모드가 정해져 있고, 온라인 도구는 주소와 토큰이 없으면 무엇을 설정해야 하는지 알리는 오류를 돌려줍니다.

## 인증

`package-info` 는 읽기 토큰을 `SWIFTREGISTRY_TOKEN` 환경 변수에서 읽습니다. 토큰은 `Authorization` 헤더로만 보내고, 결과·오류 문구·로그에 넣지 않습니다. 토큰을 설정 파일이나 저장소에 적지 마십시오.

## 도구 9종

이름·모드·토큰 필요 여부·입력과 출력의 스키마는 `contracts/mcp/<이름>.json` 이 정본입니다. 서버는 입력을 부르기 전에, 출력을 돌려주기 전에 그 스키마로 검증합니다.

| 도구 | 모드 | 토큰 | 하는 일 | 입력 | 출력 |
|---|---|---|---|---|---|
| `setup-instructions` | 오프라인 | 불필요 | SwiftPM 패키지·Xcode 프로젝트를 레지스트리에 연결하는 절차를 안내합니다 | `registryURL`, `projectKind`, `scope` | `steps` |
| `generate-registries` | 오프라인 | 불필요 | `registries.json` 을 만듭니다(토큰은 넣지 않습니다) | `registryURL`, `scopes`, `declareTokenAuthentication` | `fileName`, `path`, `content` |
| `generate-mirrors` | 오프라인 | 불필요 | `mirrors.json` 을 만듭니다 | `mappings` | `fileName`, `path`, `content` |
| `analyze-graph` | 오프라인 | 불필요 | 해석된 의존성에서 Git URL 과 레지스트리 식별자의 충돌, 레지스트리가 맡지 않는 스코프를 찾습니다 | `packageResolved`, `registries` | `passed`, `pinCount`, `findings`, `notices` |
| `no-github-check` | 오프라인 | 불필요 | 해석된 의존성이 공개 호스트를 직접 가리키는지 검사합니다 | `packageResolved`, `policy`, `mirrorMap` | `passed`, `violationCount`, `items` |
| `signing-doctor` | 오프라인 | 불필요 | 서명 인증서와 신뢰 루트까지의 체인을 진단합니다 | `certificates`, `intermediates`, `trustRoots` | `certificates`, `notice` |
| `ci-snippet` | 오프라인 | 불필요 | CI 설정 스니펫을 만듭니다(시크릿은 변수 참조로만) | `platform`, `registryURL`, `scope`, `authMode`, `signing`, `tenant`, `packagePath`, `xcodeProjectPath` | `snippets` |
| `package-info` | 온라인 | 필요 | 패키지의 받을 수 있는 버전 목록이나 릴리스 하나의 메타데이터를 조회합니다 | `scope`, `name`, `version`, `includeSupplyChain`(버전 지정 시) | `scope`, `name` 과 함께 `versions` 또는 `release` |
| `import-request` | 온라인 | 필요 | 상류 Git 저장소나 레지스트리의 미러 프로필을 생성합니다(`mirror:admin`) | `organizationID`, `name`, `kind`, `upstreamURL` | 생성한 미러 메타데이터 |

필수 여부와 값의 형식은 계약 파일을 보십시오.

### 어떤 도구가 CLI 를 부르는가

- `setup-instructions`, `generate-registries`, `generate-mirrors` 는 이 패키지만으로 동작합니다. `generate-mirrors` 는 자격 증명이 낄 수 없는 두 형태(https URL, `scope.name` 식별자)만 받습니다 — 로컬 경로나 다른 URL 형태는 CLI 의 `mirror add` 를 쓰십시오.
- `ci-snippet`, `no-github-check`, `analyze-graph`, `signing-doctor` 는 **설치된 `swiftregistry` CLI 를 불러** 그 결과를 돌려줍니다(CLI·서버와 항상 같은 답을 내기 위해서입니다). CLI 는 `PATH` 에서 찾고, 다른 위치면 `SWIFTREGISTRY_CLI` 에 경로를 적습니다. CLI 가 없으면 설치를 안내하는 오류를 돌려줍니다. 네트워크와 토큰은 쓰지 않습니다.
- 이 도구들은 **받은 내용만** 봅니다. 받은 텍스트를 임시 디렉터리에 두고 CLI 를 부른 뒤 지우며, 그동안 CLI 의 `HOME` 을 따로 만든 빈 디렉터리로 돌립니다 — 이 컴퓨터의 사용자 수준 `registries.json` 이나 설치된 신뢰 루트가 답에 섞이지 않습니다. `signing-doctor` 는 넘겨준 신뢰 루트만 씁니다.
- `package-info` 는 레지스트리의 읽기 API 를 부릅니다. 주소는 `REGISTRY_BASE_URL`, 토큰은 `SWIFTREGISTRY_TOKEN` 에서 읽습니다. 토큰은 `Authorization` 헤더로만 보내고 결과나 오류 문구에 넣지 않으며, 리다이렉트를 따라가지 않습니다. 응답은 읽기 API 명세(`contracts/openapi/registry-read-v1.yaml`)의 모양과 맞는지 통째로 검증하고, 맞지 않거나 물은 패키지·버전과 다른 응답이 오면 실패로 돌려줍니다. 요청에는 30초의 기한과 4MiB 의 본문 상한이 있습니다.

`mcp/schemas` 는 `contracts/mcp` 의 사본입니다(`pnpm sync-schemas` 가 복사하고, `pnpm lint` 가 두 곳이 같은지 확인합니다). 계약을 고치면 사본을 함께 커밋합니다.

## 구조

```
mcp/
  package.json
  .env.example    서버가 읽는 환경 변수의 예시
  src/
    index.ts      진입점(stdio 서버를 띄우고 도구를 등록한다)
    server.ts     계약으로 입력·출력을 검증하는 서버
    contracts.ts  계약 읽기
    tools/        도구 구현(config: 설정 생성, cli: CLI 호출, api: 레지스트리 조회, upstream: 받은 문서의 스키마)
  schemas/        도구 입력/출력 스키마 (contracts/mcp 의 사본)
  test/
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

### 에이전트에 연결하기

MCP 클라이언트의 설정에 서버를 등록합니다. 클라이언트마다 파일의 위치와 이름은 다르지만 모양은 대체로 다음과 같습니다.

```json
{
  "mcpServers": {
    "swiftregistry": {
      "command": "node",
      "args": ["/absolute/path/to/swiftregistry-io/mcp/dist/src/index.js"],
      "env": {
        "REGISTRY_BASE_URL": "https://registry.swiftregistry.io"
      }
    }
  }
}
```

`SWIFTREGISTRY_TOKEN` 은 이 파일에 값으로 적지 마십시오. 클라이언트가 지원하는 환경 변수 참조나 시크릿 저장소로 넘기거나, 클라이언트를 띄우는 셸의 환경에 두십시오(클라이언트가 자식 프로세스에 환경을 물려주는지는 클라이언트마다 다릅니다). 오프라인 도구만 쓴다면 `env` 는 필요 없습니다.

### 환경 변수

서버는 `.env` 파일을 스스로 읽지 않습니다. 클라이언트의 설정이나 실행하는 셸이 넘겨준 환경만 봅니다. 예시는 [`.env.example`](./.env.example)에 있습니다.

| 변수 | 용도 |
|---|---|
| `REGISTRY_BASE_URL` | `package-info` 가 조회할 레지스트리의 주소. `https` 만 받습니다(루트 `.env` 의 `http://localhost:8080` 은 서버 개발용이라 쓸 수 없습니다) |
| `APP_BASE_URL` | `import-request` 가 호출할 앱 주소(생략하면 `REGISTRY_BASE_URL` 사용) |
| `SWIFTREGISTRY_TOKEN` | `package-info` 용 읽기 토큰 또는 `import-request` 용 `mirror:admin` 조직 토큰(커밋 금지) |
| `SWIFTREGISTRY_CLI` | `swiftregistry` CLI 의 경로(`PATH` 에 없을 때) |

루트에서는 `make build-mcp`(설치와 빌드), `make test`, `make lint` 가 이 패키지의 같은 스크립트를 실행합니다. CI 의 `mcp` job 도 같은 순서(설치 → lint → build → test)로 돕니다.

`import-request`용 조직 토큰은 owner 세션으로 `POST /api/orgs/:id/tokens`에 `scopes: ["mirror:admin"]`을 명시해 발급할 수 있습니다. 토큰 평문은 생성 응답에서 한 번만 보관하고 `SWIFTREGISTRY_TOKEN` 환경변수로 전달합니다.
