# Swift Registry 기여 안내

기여해 주셔서 감사합니다. 이 저장소는 대부분 자율 AI 에이전트가 개발하지만, 사람에게도 동일한
규칙이 적용됩니다. 작업 흐름의 정본 런북은 [`AGENTS.md`](./AGENTS.md)이니 먼저 읽어 주세요.
이 문서는 사람이 읽기 쉽게 정리한 요약본입니다.

## 개발 환경 설정

```bash
git clone https://github.com/object-so/swiftregistry-io.git
cd swiftregistry-io
cp .env.example .env          # fill values
direnv allow                  # loads .env via .envrc
make dev                      # starts postgres, redis, minio, mailpit, api, worker, web
```

사전 준비물: Swift 6.x, Node 20+ (pnpm), Python 3.11+, Docker + Compose, 그리고 (인프라/배포용으로)
AWS CLI와 `gh`가 필요합니다. 사용 가능한 작업은 `make help`로 확인하세요.

## 브랜치 전략

`main`은 릴리스 가능한 상태를 유지합니다. 작업은 `develop`에서 분기한 `feature/<slug>` 브랜치에서 진행하고 `develop`에 머지합니다.

## 커밋 — Conventional Commits

```
<type>(<scope>): <subject>

<body>

Refs #<issue>      # or "Closes #<issue>"
```

스코프: `registry, core, api, worker, cli, web, mcp, skills, infra, ci, docs, deps, release`.
커밋은 작고 논리적인 단위로 유지하세요. GitHub Release 노트는 커밋/PR 제목이 아니라
[`CHANGELOG.md`](./CHANGELOG.md)의 해당 버전 절에서 만들어집니다.

## 통합과 승급

1. feature 브랜치를 `develop`에 머지하고 push합니다. PR은 Dependabot과 예외 상황에만 씁니다.
2. CI(`ci-success`)는 변경 필터가 요구한 job이 모두 success일 때만 통과합니다.
3. 승급은 사용자에게 확인한 뒤 `scripts/promote-develop.sh --execute <SHA>`로 fast-forward합니다.
   통과 조건은 [`AGENTS.md` 6절](./AGENTS.md#6-승급)에 있습니다.
4. 태그와 배포는 승급한 SHA의 `main` push `ci-success`가 성공한 뒤에만 합니다. 절차는
   [`AGENTS.md`의 Releases](./AGENTS.md#releases배포종료)와 [배포 티어 계약](./docs/operations/pipeline-tiers.md)을 따릅니다.

## 테스트

손대는 모든 계층에 테스트를 추가하세요 — 단위(검증, semver, URL 정규화, 정책 결정),
통합(레지스트리 엔드포인트, publish, auth), CLI(setup/doctor/analyze), web(렌더링 + 상호작용),
그리고 가능한 경우 E2E까지. 테스트 없이 동작을 바꾸지 마세요.
검증 명령은 [`AGENTS.md` 4절](./AGENTS.md#4-검증)에 있습니다.

## 이슈 추적

모든 작업 단위는 페이즈 마일스톤 아래의 GitHub Issue로 관리됩니다. 핀 고정된 **Roadmap &
Tracking** 에픽이 전체를 연결합니다. 작업을 시작하거나 멈추거나 막혔다면 이슈에 그 상태를 남겨
주세요 — 다음 세션이 그것을 보고 작업을 이어 갑니다.

## 보안

이 제품은 보안에 민감한 공급망(supply-chain) 제품입니다. 시크릿, 인증서, 개인 키는 절대
커밋하지 마세요. 취약점은 [`SECURITY.md`](./SECURITY.md)에 따라 보고해 주세요.
