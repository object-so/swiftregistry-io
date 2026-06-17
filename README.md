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
| `infra/` | Terraform, Helm, Compose | `aws/{cheap-seoul,growth,enterprise-cloud}`, Helm 차트, 엔터프라이즈 설치 |
| `contracts/` | OpenAPI, JSON Schema | API + MCP 계약, 레지스트리 사양 노트 |
| `docs/`, `scripts/` | — | 문서 소스, 개발/운영 스크립트 |

## Quickstart (local)

> **⚠️ Phase 0 진행 중:** 아직 `docker-compose.yml`과 `scripts/seed.sh`가 없어, 현재 `make dev`·`make seed`는
> 실제 스택을 띄우지 않고 안내 메시지만 출력합니다(Makefile의 self-guard). 아래 흐름과 서비스 URL은
> Phase 0의 Compose/seed 자산이 머지되면 동작합니다. 진행 상황은 마일스톤 *Phase 0* 와 epic #3 참고.

```bash
cp .env.example .env       # fill values
direnv allow               # loads env via .envrc
make dev                   # postgres + redis + minio + mailpit + api + worker + web
make seed                  # demo org, scopes, packages, releases
```

이후 접속 주소: web은 `http://localhost:3000`, registry API는 `http://localhost:8080`,
MinIO 콘솔은 `http://localhost:9001`, Mailpit은 `http://localhost:8025`. 전체 작업 목록은
`make help`에서 확인할 수 있습니다.

## CLI (preview)

```bash
swiftregistry setup                       # auto-detect xcworkspace / xcodeproj / Package.swift
swiftregistry doctor --path MyApp.xcworkspace
swiftregistry analyze --path MyApp.xcworkspace        # registry/Git conflict report
swiftregistry doctor --deny-public-host github.com --fail-on-registry-miss   # no-GitHub validation
```

## Development workflow

GitHub Flow · Conventional Commits · 머지 커밋 방식 PR · 자동 **Codex** 적대적 PR
리뷰 · GitHub Actions CI(`ci-success` 게이트) · GitHub Releases · 이슈 기반 추적.
자세한 내용은 [`AGENTS.md`](./AGENTS.md)에 있습니다.

## License

[MIT](./LICENSE) © 2026 Object &lt;root@object.so&gt;
