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

## 브랜치 전략 — GitHub Flow

`main`은 항상 릴리스 가능한 상태를 유지합니다. 작업은 수명이 짧은 브랜치에서 진행하세요:

```
<type>/p<phase>-<slug>     e.g. feat/p3-publish-pipeline, fix/p2-manifest-fallback
```

`<type>`는 `feat | fix | chore | docs | refactor | test | ci | build | perf` 중 하나입니다.

## 커밋 — Conventional Commits

```
<type>(<scope>): <subject>

<body>

Refs #<issue>      # or "Closes #<issue>"
```

스코프: `registry, core, api, worker, cli, web, mcp, skills, infra, ci, docs, deps, release`.
커밋은 작고 논리적인 단위로 유지하세요. 커밋/PR **제목이 릴리스 노트를 만들어 내므로**, 사람이
읽는다는 점을 염두에 두고 작성하세요.

## 풀 리퀘스트

1. `main`을 대상으로 PR을 열고, PR 템플릿을 채웁니다(무엇을/왜, 연결된 이슈, 수용 기준
   체크리스트, 테스트 증거). **PR 제목은 반드시 Conventional Commit 형식**이어야 합니다.
2. **Codex 코드리뷰 GitHub 앱**이 자동으로 적대적 리뷰를 남깁니다 — 조치가 필요한 모든 코멘트는
   후속 커밋으로 반영하고 스레드를 해결(resolve)하세요. (CodeRabbit은 사용량 한도 문제로 의도적으로
   무시합니다.)
3. CI(`ci-success`)가 통과(green)해야 합니다.
4. 머지는 **머지 커밋**으로 진행합니다(squash/rebase는 비활성화). 헤드 브랜치는 자동으로 삭제됩니다.

## 테스트

손대는 모든 계층에 테스트를 추가하세요 — 단위(검증, semver, URL 정규화, 정책 결정),
통합(레지스트리 엔드포인트, publish, auth), CLI(setup/doctor/analyze), web(렌더링 + 상호작용),
그리고 가능한 경우 E2E까지. 테스트 없이 동작을 바꾸는 PR은 리뷰에서 반려됩니다.

## 이슈 추적

모든 작업 단위는 페이즈 마일스톤 아래의 GitHub Issue로 관리됩니다. 핀 고정된 **Roadmap &
Tracking** 에픽이 전체를 연결합니다. 작업을 시작하거나 멈추거나 막혔다면 이슈에 그 상태를 남겨
주세요 — 다음 세션이 그것을 보고 작업을 이어 갑니다.

## 보안

이 제품은 보안에 민감한 공급망(supply-chain) 제품입니다. 시크릿, 인증서, 개인 키는 절대
커밋하지 마세요. 취약점은 [`SECURITY.md`](./SECURITY.md)에 따라 보고해 주세요.
