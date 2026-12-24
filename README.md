<div align="center">

# Swift Registry<span style="color:#F05138">.</span>

**Build Swift packages without slow Git clones or direct GitHub access.**

SwiftPM 호환 패키지 레지스트리이자 엔터프라이즈 Swift 패키지 공급망 플랫폼입니다.
로컬 개발이나 CI 빌드에서 GitHub에 직접 접근하지 않고도 SwiftPM 의존성을
resolve, publish, sign, mirror, approve, audit 할 수 있습니다.

[swiftregistry.io](https://swiftregistry.io) · [Dashboard](https://app.swiftregistry.io) · [Registry API](https://registry.swiftregistry.io)

</div>

---

> **Status: early phased build (pre-1.0).** 개발은 전적으로 GitHub Issues와
> Milestones로 추적합니다. 핀 고정된 **Roadmap & Tracking** 이슈에서 시작하세요.
> 기여자와 에이전트는 [`AGENTS.md`](./AGENTS.md)와 [`CONTRIBUTING.md`](./CONTRIBUTING.md)를
> 먼저 읽어 주세요.

## What it is

Swift Registry는 **단순한 공개 SwiftPM 레지스트리 SaaS가 아닙니다.** 보안 네트워크에서
Xcode와 CI 빌드가 안정적으로 동작하도록 만드는 엔터프라이즈 Swift 패키지 공급망
플랫폼입니다. 레지스트리 전송, Git 미러, JFrog 연동, 패키지 서명 인증서, 신뢰 루트
자동화, 그리고 *no-public-GitHub* 빌드 검증을 제공합니다.

### 아키텍처 개요

다음 다이어그램은 4개 제품 표면과 3개 배포 모델, 그리고 공통 백엔드의 관계를 보여줍니다.

```mermaid
flowchart TB
    subgraph Surfaces["네 가지 제품 표면 (Four surfaces)"]
        direction LR
        S1["공개 웹사이트<br/>swiftregistry.io"]
        S2["대시보드<br/>app.swiftregistry.io"]
        S3["Registry API<br/>registry.swiftregistry.io"]
        S4["개발자 도구<br/>swiftregistry CLI · Xcode · Skills · MCP"]
    end

    subgraph Backend["공통 백엔드 (server/)"]
        direction LR
        Core["RegistryCore<br/>도메인·검증·semver"]
        API["RegistryAPI<br/>Vapor HTTP"]
        Worker["RegistryWorker<br/>비동기 작업"]
        Store[("PostgreSQL · Redis<br/>S3/MinIO")]
    end

    subgraph Deploy["세 가지 배포 모델 (Deployment models)"]
        direction LR
        D1["Cloud<br/>멀티테넌트 SaaS"]
        D2["Enterprise Cloud<br/>전용 테넌트 · SSO/SCIM · SLA"]
        D3["Enterprise Server<br/>고객 관리형 · 에어갭<br/>JFrog · GHES"]
    end

    SwiftPM["SwiftPM / Xcode / CI"]

    SwiftPM --> S3
    S1 --> API
    S2 --> API
    S3 --> API
    S4 --> API
    API --> Core
    API --> Worker
    Worker --> Core
    API --> Store
    Worker --> Store

    Backend --> D1
    Backend --> D2
    Backend --> D3
```

### Four surfaces
1. **Public website** — 마케팅, 문서, 상태 페이지 (`swiftregistry.io`).
2. **Dashboard** — 인증된 SaaS 앱 (`app.swiftregistry.io`).
3. **Registry API** — SwiftPM 레지스트리 호환 서버 (`registry.swiftregistry.io`).
4. **Developer tooling** — `swiftregistry` CLI, Xcode 설정 동작, AI 에이전트 스킬, MCP 서버.

### Deployment models
- **Cloud** — 우리가 호스팅하는 멀티테넌트 SaaS(공개 캐시 + 프라이빗 레지스트리).
- **Enterprise Cloud** — 전용 테넌트, 프라이빗 엔드포인트, 고객 도메인, SSO/SCIM, 감사 로그, SLA.
- **Enterprise Server** — 고객 관리형(Docker Compose → Helm/Terraform), 에어갭 지원, JFrog Artifactory · GitHub Enterprise Server · 내부 미러 · S3/MinIO · SAML/OIDC · SIEM 연동.

## Domains

`swiftregistry.io`가 정본(canonical)입니다. `www.swiftregistry.io`, `swiftregistry.net`,
`www.swiftregistry.net`은 이 주소로 **301-redirect** 됩니다(두 호스팅 영역 모두 Route 53,
`ap-northeast-2`에 존재).

## Monorepo layout

| Path | Tech | Purpose |
|---|---|---|
| `web/` | Next.js (App Router), TypeScript, Tailwind | 공개 사이트 + 대시보드 (i18n: `ko`/`en`/`ja`) |
| `server/` | Swift 6, Vapor, Fluent/SQLKit, PostgreSQL | `RegistryCore` · `RegistryAPI` · `RegistryWorker` · `RegistryCLI` (`swiftregistry`) |
| `mcp/` | TypeScript | Swift Registry 도구를 AI 에이전트에 노출하는 MCP 서버 |
| `agent-skills/` | Markdown | 6개 에이전트 스킬 팩 (Xcode setup, migration, JFrog, signing, CI, no-GitHub) |
| `infra/` | Terraform, Helm, Compose | `aws/terraform/{cheap-seoul,growth,enterprise-cloud}`, Helm 차트, 엔터프라이즈 설치 |
| `contracts/` | OpenAPI, JSON Schema | API + MCP 계약, 레지스트리 사양 노트 |
| `docs/`, `scripts/` | — | 문서 소스, 개발/운영 스크립트 |

## Quickstart (local)

> Docker가 실행 중이어야 합니다. `make dev`가 전체 스택을 빌드·기동하고 준비될 때까지 기다립니다
> (첫 실행은 Swift 이미지 빌드로 수 분 소요). 포트가 다른 로컬 스택과 충돌하면 `.env`의 `*_PORT`로 회피하세요.
> MinIO·mc는 저장소 접근이 허용된 비공개 GHCR 이미지입니다. 먼저
> [실행별 pull 인증](docs/operations/minio-image.md#소비자-pull-인증)을 준비하세요. ARM 호스트는 amd64 실행 지원이 필요합니다.

```bash
cp .env.example .env       # 값 채우기
direnv allow               # .envrc로 env 로드
make dev                   # postgres + redis + minio + mailpit + api + worker + web (준비될 때까지 대기)
make seed                  # DB 마이그레이션 적용 + 데모 org/scope/package/release 시드 (멱등)
```

이후 접속 주소: web은 `http://localhost:3000`, registry API는 `http://localhost:8080`(`/healthz`·`/readyz`),
MinIO 콘솔은 `http://localhost:9001`, Mailpit은 `http://localhost:8025`. 정리는 `make dev-down`(볼륨까지
지우려면 `make dev-down ARGS=-v`). 전체 작업 목록은 `make help`에서 확인할 수 있습니다.

가입부터 패키지 발행·해소(resolve)까지 실제 명령으로 재현하려면
[`docs/QUICKSTART-local.md`](docs/QUICKSTART-local.md)를 참고하세요.
CI 에서 레지스트리를 쓰는 설정(7개 플랫폼의 스니펫, 인증 방식, 서명, 공개 호스트 검사)은
[`docs/ci-integration.md`](docs/ci-integration.md)에 있습니다.

## CLI (preview)

```bash
swiftregistry setup                       # auto-detect xcworkspace / xcodeproj / Package.swift
swiftregistry doctor --path MyApp.xcworkspace
swiftregistry signing doctor signer.pem --json     # roots: --trust-root, or the installed trust directory
swiftregistry trust install root.pem
swiftregistry analyze --path MyApp.xcworkspace        # registry/Git conflict report
swiftregistry mirror check --deny-public-host        # no-GitHub validation (exit 1 on any public-host dependency)
```

`trust install`로 설치한 사설 CA 디렉터리의 절대 경로를 SwiftPM의 `trustedRootCertificatesPath`에 지정합니다. [서명 설정 예제](docs/ci-integration.md#서명)를 참고하세요.

## Authentication

두 가지 인증 방식이 있습니다(OpenAPI: [`contracts/openapi/management-v1.yaml`](./contracts/openapi/management-v1.yaml)).

- **세션 쿠키 (대시보드)** — `POST /api/auth/signup`(이메일·비밀번호; 신규/중복 무관 동일 202) →
  `POST /api/auth/login`(성공 시 `swr_session` 쿠키: `HttpOnly; SameSite=Lax`, 운영은 `Secure`) →
  `GET /api/auth/me`(현재 사용자·멤버십) → `POST /api/auth/logout`. 로그인 실패는 계정 열거 방지를 위해
  미존재/오류 모두 동일 401. 조직·멤버십(`/api/orgs/*`)은 세션으로 인증하며 멤버 변경은 **owner 전용**입니다.
- **API 토큰 (Bearer)** — `POST /api/tokens`로 발급하면 **평문 토큰(`swr_…`)이 응답에 1회만** 노출됩니다
  (저장은 해시만 — 분실 시 재발급). 이후 `Authorization: Bearer swr_…`로 사용하며, **동작별로 요구 스코프가
  다릅니다**: 발행(PUT publish)은 `package:publish`, 토큰 관리(`/api/tokens` 발급·조회·폐기)는 `org:admin`.
  따라서 CI용 `package:publish` 토큰으로는 토큰을 관리할 수 없습니다(403). 사용자와 연결된 토큰으로 조직 토큰을
  발급·조회·폐기하려면 연결된 사용자가 현재 조직 owner여야 합니다. 또한 **발급 가능한 스코프는 발급자
  권한 이내**라, `org:admin`만 가진 토큰은 토큰을 관리할 수 있어도 `package:publish`를 부여하지는 못합니다 —
  `package:publish` 토큰을 발급하려면 발급자가 `org:admin`과 `package:publish`(또는 `package:admin`)를 함께
  가지거나 레거시 `admin` 토큰이어야 합니다.

```bash
# 로컬 예제(curl·jq 필요). 쿠키는 저장소 밖 임시 디렉터리에 저장합니다.
set -eu
umask 077
WORK="$(mktemp -d)"
CSRF_TOKEN="$(curl -fsS localhost:8080/api/auth/csrf -c "$WORK/cookies.txt" | jq -er '.token')"
curl -fsS -X POST localhost:8080/api/auth/signup -b "$WORK/cookies.txt" -c "$WORK/cookies.txt" \
  -H "x-csrf-token: $CSRF_TOKEN" -H 'content-type: application/json' \
  -d '{"email":"me@example.com","password":"a-strong-password-123"}'
curl -fsS -X POST localhost:8080/api/auth/login -b "$WORK/cookies.txt" -c "$WORK/cookies.txt" \
  -H "x-csrf-token: $CSRF_TOKEN" -H 'content-type: application/json' \
  -d '{"email":"me@example.com","password":"a-strong-password-123"}'
# 로그인 시 CSRF도 회전하므로 이후 세션 POST에는 새 값을 사용합니다.
CSRF_TOKEN="$(curl -fsS localhost:8080/api/auth/csrf -b "$WORK/cookies.txt" -c "$WORK/cookies.txt" | jq -er '.token')"
curl -fsS localhost:8080/api/auth/me -b "$WORK/cookies.txt"
```

가입·로그인을 포함한 세션 기반 POST에는 CSRF 쿠키와 같은 `x-csrf-token` 헤더가 필요합니다.
로그인하면 토큰이 회전하므로 이후 조직 생성·토큰 발급·로그아웃 전에는 위처럼 다시 받습니다.
Bearer 인증 요청에는 이 CSRF 쿠키·헤더가 필요하지 않습니다.

```bash
# 첫 게시: 콘솔에서 owner/admin이 패키지 식별자를 먼저 만든다.
# owner가 해당 패키지의 publish 권한을 선택해 토큰을 발급한다.
# 평문 토큰은 발급 응답에서 한 번만 확인할 수 있다.
# CLI 게시에는 package:publish 스코프와 해당 packageID의 publish 상한이 모두 필요하다.
```

> 운영에서는 `TOKEN_HASH_PEPPER`를 반드시 설정해야 합니다(토큰·세션 해시 pepper — 없으면 부팅이 fail-closed).

## Development workflow

`develop`에서 분기한 feature 브랜치 · Conventional Commits · GitHub Actions CI(`ci-success` 게이트) ·
`develop`에서 `main`으로 fast-forward 승급 · 태그 기반 GitHub Releases · 이슈 기반 추적.
자세한 내용은 [`AGENTS.md`](./AGENTS.md)와 [`CONTRIBUTING.md`](./CONTRIBUTING.md)에 있습니다.

## License

[MIT](./LICENSE) © 2026 Object &lt;root@object.so&gt;
