# AGENTS.md — Swift Registry 자율 개발 런북

> **새 세션인가요? 가장 먼저 이 문서를 처음부터 끝까지 정독한 뒤, 고정된 트래킹 이슈
> (`type:epic`, 제목 "Roadmap & Tracking")와 현재 페이즈에 해당하는 마일스톤을 여세요.**
> 이 파일은 우리가 *어떻게* 일하는지에 대한 단일 정본(source of truth)입니다. 제품 명세는
> 트래킹 이슈와 페이즈별 epic에 있고, 시각 디자인은 디자인 번들에 있습니다
> (자세한 내용은 [Design](#design) 참고).

이 저장소는 여러 세션에 걸쳐 **자율적으로, 사람의 개입을 최소화하며** 동작하는 AI 에이전트가
만들어 갑니다. 가장 중요한 단 하나의 규칙은 **새 세션이 이어서 작업할 수 있게 해 주는 모든
지속 상태(durable state)는 GitHub에 둔다**는 것입니다(Issues, Milestones, PRs, Releases) —
절대로 채팅에만 남기지 마세요. 무언가를 발견했거나, 결정했거나, 막혔다면 해당 이슈에 기록하세요.

---

## Product

**Swift Registry** — SwiftPM 호환 패키지 레지스트리이자 엔터프라이즈 Swift 패키지
공급망(supply-chain) 플랫폼입니다. Apple 플랫폼 팀이 로컬 또는 CI 빌드에서 GitHub에 직접
접근하지 않고도 SwiftPM 의존성을 resolve, publish, sign, mirror, approve, audit 할 수 있게
합니다. 약속: *"Build Swift packages without slow Git clones or direct GitHub access."*

### Hostnames

| Host | Purpose |
|---|---|
| `swiftregistry.io` | **Canonical**(정본) 공개 마케팅/문서/상태 웹사이트 |
| `app.swiftregistry.io` | 인증된 SaaS 대시보드 |
| `registry.swiftregistry.io` | SwiftPM 레지스트리 호환 API (대시보드 라우트는 두지 않음) |
| `www.swiftregistry.io`, `swiftregistry.net`, `www.swiftregistry.net` | **301-redirect → `swiftregistry.io`** |

`swiftregistry.io`와 `swiftregistry.net` 호스팅 영역은 모두 **Route 53**
(리전 `ap-northeast-2`)에 존재합니다. redirect와 canonical-host 처리는 CloudFront/Route 53
계층(infra)이 담당하며 웹 앱이 이를 보강합니다. 레지스트리 호스트는 대시보드 라우트로
**오염시키지 않습니다**. 대시보드/관리 화면은 `app.swiftregistry.io` 또는 `/api` 아래에 둡니다.

### Deployment models

1. **Cloud** (우리가 호스팅하는 멀티테넌트 SaaS) · 2. **Enterprise Cloud** (전용 테넌트,
프라이빗 엔드포인트, SSO/SCIM, SLA) · 3. **Enterprise Server** (고객 관리형, Docker
Compose → Helm/Terraform, 에어갭 지원, JFrog/GHES 연동).

---

## Monorepo layout

```
web/        Next.js (App Router) + TS + Tailwind — public site & dashboard
server/     Swift 6 package: RegistryCore, RegistryAPI (Vapor), RegistryWorker, RegistryCLI (`swiftregistry`)
mcp/        TypeScript MCP server (agent-facing tools)
agent-skills/   Markdown agent skill packs (6)
infra/      aws/terraform/{cheap-seoul,growth,enterprise-cloud}, helm/, enterprise/
contracts/  openapi/, mcp/, registry-spec-notes/
docs/       product & developer docs (if not in web)
scripts/    dev-up, dev-down, seed, backup/restore, generate-openapi, release
```

패키지 경계는 엄격합니다. `RegistryCore` = 도메인 모델/검증/semver/URL 정규화/설정 생성/아카이브
검사, `RegistryAPI` = HTTP, `RegistryWorker` = 비동기 작업, `RegistryCLI` = CLI, `web` = UI만
담당(API 호출), `mcp` = 에이전트 도구(API 호출 또는 CLI 로직 공유). 대시보드 라우트를 레지스트리
프로토콜에 섞지 마세요.

---

## Toolchain (installed & authenticated locally)

`swift` 6.x · `node`/`npm`/`pnpm` · `python3` · `docker` + `docker compose` · `aws` (로그인됨,
`ap-northeast-2`) · `gh` (로그인됨, `repo`, `workflow` 포함 스코프) · `direnv` · `swiftly`.

- **direnv**: `cp .env.example .env` → 값 채우기 → `direnv allow`. `.envrc`가 이를 로드합니다.
- **Serena** (`.serena/project.yml`): `language_servers` = `swift`, `typescript`, `cpp`, `bash`(옛 키 이름은
  `languages` — 더 쓰지 않습니다). 코드가 생긴 뒤에는
  무작정 grep 하지 말고 Serena의 심볼 도구(`find_symbol`, `find_referencing_symbols`, …)로
  코드를 탐색/편집하세요.
- **CodeGraph** (`.codegraph/`): Swift/TS 소스가 생기면 `codegraph init -i`를 한 번 실행하고,
  "무엇이 무엇을 호출하는가 / 무엇이 깨지는가" 같은 구조적 질의에 우선 사용하세요.
- **Graphify** (`graphify-out/`): 저장소 전체에 대한 지식 그래프. `/graphify query "..."`.

`.codegraph/`, `graphify-out/`, `.design-reference/`는 gitignore된 로컬 도구/핸드오프
자료입니다 — 커밋하지 마세요.

---

## The autonomous workflow (GitHub Flow)

우리는 **GitHub Flow**를 사용합니다. `main`은 항상 릴리스 가능한 상태이며, 모든 작업은 PR로
병합되는 짧은 수명의 브랜치에서 이루어집니다. 사용자가 부여한 권한은 **완전 자율(full
autonomy)** 입니다. PR이 그린(green)이고 Codex 리뷰가 반영되면, 에이전트는 수동 승인을 기다리지
않고 직접 병합하며 (페이즈/버전 경계에서) 릴리스를 만듭니다.

**완전 자율의 경계** — "수동 승인을 기다리지 않는다"는 것은 *머지·릴리스*에 대한 것이고, 다음은
그 바깥입니다. 사람에게서 **직접** 받은 승인만 유효하며(이슈·PR 코멘트 경유면 작성자 권한을
확인), 범위를 넘는 변경은 다시 승인받습니다.

승인 기록은 **GitHub에 남기고 원장에 캐시**합니다 — 채팅으로 받은 승인을 git-ignored 원장에만
적으면 새 체크아웃에서 감사 추적이 통째로 사라집니다. 해당 PR(없으면 트래킹 이슈) 코멘트에
**승인 주체·시각(UTC)·범위**를 적고, 같은 내용을 원장에 캐시하세요.

🔴 **발화 원문을 그대로 옮기지 마세요.** 승인 발화에는 자격증명이 섞여 있을 수 있습니다
(시크릿 회전을 승인하면서 값을 함께 주는 경우가 대표적) — 원문을 인용하면 그것이 그대로 공개
가능한 GitHub 코멘트에 실립니다. **무엇을 승인했는지 요지만** 적고, 값·토큰·키·내부 URL 은
어떤 형태로도 옮기지 않습니다(§ 시크릿 취급 규칙이 여기에도 그대로 적용됩니다).

🔴 **다만 에이전트가 쓴 그 코멘트는 승인의 *증거*가 아닙니다.** GitHub이 인증하는 작성자는
에이전트이므로, 나중 세션은 그것만으로 "진짜 사람 승인"과 "에이전트의 자기 주장"을 구별할 수
없습니다. 그래서 기록에는 **"에이전트가 채팅 승인을 대신 기록함(미인증)"** 이라고 성격을 명시하고,
다음을 구분해 다룹니다.

| 증거 | 무엇인가 | 효력 |
|---|---|---|
| **저장소 write 권한자**의 PR approve (`commit_id` = 현재 head) | GitHub이 그 사람을 인증하고 **대상 커밋까지 증명** | 승인의 증거 |
| write 권한자의 **승인 코멘트** | 사람은 인증되지만 **어느 diff 를 승인했는지 증명이 없다** | 의사 표시 — control-plane 게이트는 열지 못함 |
| 에이전트가 쓴 승인 기록 코멘트 | 에이전트의 진술 | **기록일 뿐, 증거 아님** |

🔴 **아래는 신원이 분리된 저장소를 전제한 규칙입니다.** 지금 이 저장소에서는 에이전트가
`jaemyeong` 자격으로 코멘트를 쓰므로 **write 권한 검사를 그대로 통과**하고 사람 코멘트와 구별되지
않습니다 — 즉 여기서 **코멘트는 어떤 검사를 붙여도 승인 증거가 될 수 없습니다.** 이 저장소의
승인은 [채팅](#the-autonomous-workflow-github-flow)뿐입니다.

증거로 인정하려면 **셋 다** 확인합니다: ① 작성자가 이 저장소에 **실제로 write 이상 권한**을
가질 것, ② 내용이 **명시적 승인**일 것, ③ 승인이 **마지막으로 diff 를 바꾼 push 이후**일 것.

🔴 **③ 이 없으면 승인은 "이 저장소를 승인함"이지 "이 변경을 승인함"이 아닙니다.** 이 저장소는
required approvals 가 **0** 이라 GitHub 이 stale review 를 자동 무효화해 주지 않습니다 — 사람이
승인한 뒤 제가 커밋을 하나 더 얹으면, 그 **리뷰되지 않은 control-plane 변경이 그대로 유일한
사람 게이트를 통과**합니다. 자율 머지를 막으려고 둔 장치가 정확히 그 지점에서 무력해집니다.

### 🔴 먼저 — 이 저장소에는 에이전트와 사람의 신원 분리가 **없습니다**

아래 규칙을 읽기 전에 이 사실을 확인하세요. 실측입니다(2026-07-26):

| 확인 | 값 |
|---|---|
| 에이전트의 `gh` 인증 사용자 | `jaemyeong` |
| 모든 PR 의 author | `jaemyeong` |
| 협업자 | `jaemyeong` **한 명** (admin) |
| 최근 머지 PR 25건의 APPROVED 리뷰 | **0건** |
| `main` 의 required approvals | **0** |

**따라서:**

1. **작성자 기반 인증은 이 저장소에서 작동하지 않습니다.** 에이전트가 쓴 코멘트와 사람이 쓴
   코멘트는 GitHub 상에서 **구별 불가능**합니다 — 둘 다 `jaemyeong` 입니다. "에이전트 자신의
   계정" 과 "write 권한자" 를 나누는 규칙은 여기서 **아무것도 나누지 못합니다.**
2. **formal approval 은 원리적으로 얻을 수 없습니다.** GitHub 은 자기 PR 자기 승인을 막는데,
   PR author 와 유일한 협업자가 같은 계정입니다. 그러므로 "formal approval 을 요구한다"는 게이트는
   **충족 불가능**이고, 그것을 요구하는 순간 해당 PR 은 영원히 머지되지 못합니다.
3. **에이전트가 만들 수 있는 GitHub 아티팩트는 에이전트에 대한 권한 근거가 될 수 없습니다.**
   토큰이 admin 이므로 코멘트·라벨·이슈·리뷰를 전부 만들 수 있습니다. 자기가 만들 수 있는 것으로
   자기를 승인하는 것은 승인이 아닙니다.

**그래서 실제 권한 채널은 GitHub 이 아니라 채팅입니다.** 사용자가 대화에서 한 지시가 승인이고,
GitHub 기록은 그 지시에 대한 **에이전트의 기록**입니다(위 표의 "기록일 뿐, 증거 아님"이 바로
이것입니다). 이 저장소에서 control-plane 보호는 **플랫폼이 강제하는 것이 아니라 에이전트가
지키는 것**입니다 — 그 사실을 흐리지 말고 그대로 다루세요.

> 💡 **강제 가능한 게이트를 원한다면 신원을 분리하세요.** 에이전트에 별도 GitHub 신원(GitHub App
> 또는 머신 유저 + 자체 토큰)을 주면 ①작성자 기반 규칙이 실제로 나뉘고 ②사람이 에이전트의 PR 을
> approve 할 수 있게 되어 formal approval 게이트가 성립합니다. 그 전까지 아래 규칙들은
> **behavioral** 이며, 이 문서는 그것을 강제로 위장하지 않습니다.

### 승인이 실제로 있을 때(신원이 분리된 경우) — head 결속

신원을 분리했거나 다른 협업자가 생겼다면 그때부터 유효한 규칙입니다.
🔴 **control-plane 게이트를 만족시키는 것은 `commit_id` 가 현재 head 인 formal approval
뿐입니다.** 코멘트 승인은 시각으로 결속하려 했지만 **결속할 신뢰 가능한 시각이 없습니다** —
`commit.committer.date` 는 커밋 객체에 적힌 시각이지 **push 시각이 아닙니다.** 10시에 만든 커밋을
11시에 승인받고 12시에 처음 push 하면, 승인 시각(11시)이 커밋 시각(10시)보다 뒤라서 검사를
통과하지만 **실제로는 승인 이후에 diff 가 올라온 것**입니다. committer date 는 임의로 설정할 수도
있어 더 약합니다.

```bash
head_sha=$(gh pr view <N> --json headRefOid --jq '.headRefOid')
# GitHub 이 리뷰 시점 커밋을 `commit_id` 로 박아주므로 이것만이 검증 가능한 결속이다.
gh api repos/<owner>/<repo>/pulls/<N>/reviews --paginate \
  --jq ".[] | select(.state==\"APPROVED\") | select(.commit_id==\"$head_sha\") | .user.login"
```

코멘트로 온 승인은 **의사 표시로 기록**하되 게이트를 열지 않습니다. 그 사람에게 **Approve 버튼을
눌러 달라고 요청**하세요(한 번의 클릭이고, 그래야 GitHub 이 대상 커밋을 증명해 줍니다).
승인 후 push 가 있었다면 **승인을 다시 받습니다.** 문서 오타 수정처럼 사소해 보여도 예외를 두지
않습니다 — 사소한지 판단하는 주체가 승인을 우회하려는 주체와 같아지기 때문입니다.

⚠️ `authorAssociation` 은 **관계이지 권한이 아닙니다** — 조직 `MEMBER` 나 초대된 `COLLABORATOR`
도 read/triage 만 가질 수 있어, 그 값만 보면 권한 없는 사람의 코멘트를 승인으로 받습니다.
권한은 직접 조회하세요:

```bash
gh api "repos/{owner}/{repo}/collaborators/{login}/permission" --jq .permission
# admin | maintain | write 중 하나여야 한다 (read·triage 는 거부)
```

`authorAssociation` 은 **1차 필터**로만 쓰고(명백한 외부인을 빨리 거르는 용도), 최종 판정은
위 권한 조회로 합니다.
👍 같은 **반응(reaction)은 증거로 쓰지 않습니다** — 무엇에 대한 동의인지 범위가 없고 👎·😕 와
구별하려면 종류까지 따져야 하는데, 그렇게까지 해서 얻는 것이 "코멘트 한 줄"보다 낫지 않습니다.

즉 원칙은 그대로입니다 — **승인은 사람에게서 직접 받고**, 에이전트의 기록은 그 사실을 남이 읽을
수 있게 남기는 용도입니다. 새 세션이 과거 승인에 기대어 control-plane 변경이나 클라우드 권한
변경을 진행하려 한다면, **인증된 흔적이 없는 한 다시 승인을 받으세요**(기록만 보고 진행하지 마세요).

- **control-plane 파일 변경** — 에이전트 자신의 동작·권한·실행 환경을 바꾸는 파일입니다.
  `main`의 필수 승인 수가 0이라 **이 분류가 사실상 유일한 사람 게이트**이므로, 목록을 여기에
  못박습니다. 아래 경로가 diff에 하나라도 있으면 게이트를 통과해도 자율 머지하지 않습니다.

  | 경로 | 왜 |
  |---|---|
  | `.github/workflows/**` | 권한 상승·시크릿 접근·러너 라우팅 |
  | `AGENTS.md` · `CLAUDE.md` · `.claude/rules/**` | 에이전트 지침(이 파일 포함) |
  | `.claude/**` 전체 · **`agent-skills/**`** | 강제 정책·훅(실행 코드)이거나 **에이전트 행동을 바꾸는 지침**. skill pack·서브에이전트 정의·슬래시 커맨드는 파일 하나로 워크플로 전체를 바꾼다. 이 저장소는 `agent-skills/*/SKILL.md` 로 **6개의 에이전트용 절차**를 두고 있는데 `.claude/**` 만 적었다가 통째로 빠져 있었다 — **경로 접두사를 쓰는 것만으로는 부족하고, 어떤 접두사들이 있는지 실제로 세어봐야 한다** |
  | `.serena/project.yml` | `read_only`·`excluded_tools` 로 **편집 도구 자체를 바꾼다** |
  | `.envrc` | 셸 진입 시 실행되는 코드 |
  | `.github/CODEOWNERS` · `.github/dependabot.yml` · **`.github/PULL_REQUEST_TEMPLATE.md`** | 리뷰·의존성 자동화 경계. **템플릿은 §4 가 "이대로 쓰라"고 요구하는 문서라, 바꾸면 이후 모든 PR 의 서술이 바뀐다** |
  | `scripts/deploy-*.sh` · `scripts/smoke-prod.sh` · `scripts/route53-ddns.sh` · 백업·복구 스크립트와 타이머 유닛 · `docker-compose.prod.yml` · `infra/caddy/**` | 프로덕션에서 실행되는 경로 |
  | `docs/operations/**` | 배포 티어 계약과 운영 런북 — 에이전트가 프로덕션에 무엇을 어떻게 배포·복구하는지 정한다 |
  | `intent/**` | 계획 문서 — 에이전트의 머지·배포·이슈 닫기·승인 범위를 정한다 |

  경로는 **실제 저장소와 대조해 유지하세요** — `CODEOWNERS` 는 루트가 아니라 `.github/` 아래에
  있습니다. 목록에 없는 파일이 에이전트 동작·권한·실행 환경을 바꾼다면 그것도 control-plane이며,
  발견 즉시 이 표에 추가합니다.

  🔴 **가장 위험한 control-plane 은 diff 에 잡히지 않습니다.** 위 표는 전부 저장소 안의 경로라
  PR·게이트·리뷰가 걸립니다. 그러나 **저장소 밖의 에이전트 control-plane 파일**은 diff 에
  나타나지 않아 위 규칙이 **아예 닿지 않습니다**. 지침 문서만이 아니라, 에이전트의 동작·권한·실행
  환경을 바꾸는 저장소 밖의 파일 전부가 여기에 해당합니다: 전역 지침(`~/.claude/CLAUDE.md` 등 홈
  디렉터리의 전역 CLAUDE.md), 전역 설정(`~/.claude/settings.json` — 권한 허용 목록·환경 변수·훅
  등록), 전역 훅 스크립트, 전역 스킬·플러그인·MCP 서버 설정, 그리고 다른 에이전트 도구의 같은
  역할을 하는 홈 디렉터리 설정. 고치면 이 저장소만이 아니라 **모든 프로젝트의 에이전트 동작**이
  바뀌는데, 걸리는 게이트는 0 입니다. 위 목록에 없더라도 판정 기준은 표와 같습니다(저장소 밖에
  있고 에이전트의 동작·권한·실행 환경을 바꾸는가).
  그래서 이것만 규칙의 모양이 다릅니다: "자율 머지 금지"가 아니라 **"쓰지 않는다"** 입니다.

  **교정을 어디에 남기는가는 스코프로 갈립니다.** 이 프로젝트에 한정되면 규칙성 교정은 AGENTS.md
  PR, 그 외는 트래킹 이슈 코멘트에 남깁니다. 도구·워크플로·작업 방식처럼 프로젝트를 넘어 유효하면
  트래킹 이슈에 **승격 제안**을 남기고 전역 파일은 사용자가 직접 고칩니다. 🔴 **로컬 메모리도
  리포트도 정본이 아닙니다** — 교정은 이후 세션의 에이전트 행동을 바꾸는 지속 상태인데, 로컬
  메모리는 저장소 디렉터리 **밖**이라 진행 원장보다도 휘발성이 크고(새 체크아웃·다른 머신에서 그냥
  없습니다) 리포트는 읽히고 흘러갑니다. [§8 의 «원장은 캐시, 정본은 GitHub» 구분](#8-작업-방식--object-harness)이
  그대로 적용됩니다.

  코드 PR 에 이 파일을 **섞지 마세요** — 섞는 순간 그 PR 전체가 사람 승인 대기가 되어 자율
  머지가 막힙니다. 지침·워크플로 변경은 **별도 PR** 로 분리합니다.
- 🔴 **저장소 설정·브랜치 보호 변경** — `gh api` 로 `ci-success` required check 를 지우거나,
  PR 필수를 끄거나, 허용 머지 방식·`delete_repo` 를 바꾸는 것은 **머지 게이트 자체를 무력화**하는
  경로입니다. 이 세션의 토큰에는 `repo`·`admin:org`·`delete_repo` 가 있어 실제로 가능하므로,
  **읽기·조회는 자율, 쓰기는 승인 대상**입니다. 게이트가 자기 자신을 끌 수 있으면 게이트가 아닙니다.
- **GitHub secret/variable 신설** — 위 분류에 준해 승인 대상입니다. 값 갱신은 **무엇이 바뀌는가**로
  갈립니다:
  - **자율** — 같은 주체·같은 대상의 회전(rotation). 예: 같은 IAM 사용자의 액세스 키 교체, 같은
    DB 계정의 비밀번호 교체. 결과만 보고합니다.
  - **승인 대상** — 값을 바꿔 **가리키는 대상이나 권한이 달라지는 경우**. 예: 다른 IAM 주체·role
    ARN·클라우드 계정으로 교체, 배포 엔드포인트·리전 변경, 스코프가 넓은 토큰으로 교체.
    이름이 그대로여도 **신설과 같은 크기의 변화**이므로 같은 게이트를 받습니다.

  판단이 애매하면 승인 쪽입니다 — "이 값을 바꾸면 어디에 무슨 권한으로 접근하게 되는가"가
  달라지는지만 보면 됩니다.
- **클라우드 콘솔 권한·정책 변경**(IAM·DNS 레코드·권한 부여) — 읽기·조회는 자율입니다. **변경**은
  승인을 받은 뒤 **CLI로 직접 실행**합니다. 승인이 났는데도 사용자에게 UI 클릭 절차를 안내하며
  실행을 미루지 마세요.
- **릴리즈 스코프 재분할** — 계획된 릴리즈 항목을 다음 릴리즈로 이연하는 등의 재분할은 현황을
  보고하고 승인을 받은 뒤에만 합니다.
- **사람 전용 액션 비대행** — 스토어 심사 제출, OAuth 동의 화면 확정, 실기기 검증처럼 계정
  소유자 본인만 할 수 있는 일은 승인 여부와 무관하게 대행하지 않습니다. 준비물을 갖춰 보고만
  합니다.

**질문은 줄이되, 줄이면 안 되는 질문이 있습니다.** 실질적 다음 작업이 하나뿐이고 위 승인
사유가 없으면 "진행할까요?" 류 재확인 질문 없이 착수합니다. 다만 다음은 조건이 충족돼도 반드시
묻습니다: **제품·가격 결정 / 사용자 대면 정책(개인정보·약관) / 릴리즈 스코프 판단 / 브랜드·카피
확정**. 무인 실행이라 질문할 수 없으면 가정으로 진행하지 말고 **보류·기록 후 보고**합니다.

### 자율 PR 워크플로우 (한눈에 보기)

```mermaid
flowchart TD
    A[새 세션 시작] --> B[트래킹 이슈 + 현재 마일스톤 읽기]
    B --> C[막히지 않은 다음 task 이슈 선택<br/>코멘트로 in-progress 표시]
    C --> D["main에서 브랜치 생성<br/>&lt;type&gt;/p&lt;N&gt;-&lt;slug&gt;"]
    D --> E[test-first로 구현<br/>Conventional Commits로 작게 커밋]
    E --> F[push 후 main 대상 PR 생성<br/>PR 제목 = Conventional Commit]
    F --> G[Codex 적대적 리뷰 폴링<br/>GitHub 앱, 자동]
    G --> H{actionable 코멘트<br/>남았는가?}
    H -- 예 --> I[fix 커밋 push<br/>스레드 답변/resolve]
    I --> G
    H -- 아니오 --> J{CI ci-success<br/>그린인가?}
    J -- 아니오 --> K[실패 수정 후 push]
    K --> G
    J -- 예 --> L["머지 커밋으로 병합<br/>gh pr merge --merge --delete-branch"]
    L --> M[연결된 이슈 종료<br/>페이즈 epic 체크리스트 갱신]
    M --> N{페이즈 수용 기준<br/>전부 충족?}
    N -- 아니오 --> C
    N -- 예 --> O[epic에 증거 코멘트<br/>마일스톤 종료 + GitHub Release 태깅]
    O --> C
```

### 1. Pick up work
- 🔴 **진행 중인 계획이 있으면 그 계획의 체크리스트 순서가 먼저입니다.** `intent/<슬러그>/plan.md`가 있고 그
  체크리스트에 끝나지 않은 항목이 있으면, 아래의 «번호가 가장 낮은 열린 페이즈» 규칙 대신 **체크리스트의 첫
  미완료 항목**을 고릅니다. 계획의 순서는 페이즈 번호순이 아닐 수 있습니다(현재 계획
  `intent/org-transfer-and-backlog/plan.md`는 CI 복구 → 보안 갱신 → 백업 → 8 → 9 → 10 → 11 → 14 → 15 → 웹
  백로그 → 12 순입니다). 어디까지 했는지는 트래킹 이슈의 «현재 상태»와 머지된 PR로 판정합니다.
  **«사용자 조치 대기»로 기록된 항목과, 계획이 스스로 미뤄도 된다고 적은 항목(«자료 수집 중», «진행 중인 묶음의
  종료 대기»처럼 계획의 그 항목에 명시된 상태)은 건너뜁니다**: 계획의 대기 목록이나 트래킹 이슈에 «무엇이 필요한지»와 함께
  적혀 있는 항목은 미완료여도 막힌 것으로 보고, 그다음의 실행할 수 있는 항목을 고릅니다. 대기 항목은 필요한 입력이
  왔는지만 확인하고, 왔으면 그 항목으로 돌아갑니다. **남은 미완료 항목이 전부 대기 항목이면 그 계획은 끝난 것으로
  봅니다**(계획의 마무리 항목이 체크되어 있거나 트래킹 이슈에 «계획 종료, 대기 항목만 남음»이 적혀 있는 경우). 이때는
  아래의 일반 규칙(트래킹 이슈와 현재 마일스톤)으로 돌아가 다음 작업을 고릅니다.
- 고정된 **트래킹 이슈**와 **현재 마일스톤**(번호가 가장 낮은 열린 `phase:*`)을 읽습니다. 막히지
  않은 다음 task 이슈를 고릅니다. 코멘트를 달아 자신에게 할당하거나 in-progress 로 표시합니다.
  `blocked-by` 링크를 존중하세요.

### 2. Branch
- 최신 `main`에서 브랜치를 만듭니다. 이름: `<type>/p<N>-<short-slug>` (`<type>` ∈
  `feat|fix|chore|docs|refactor|test|ci|build|perf`). 예: `feat/p2-registry-read-api`.
  ```bash
  git switch main && git pull --ff-only
  git switch -c feat/p2-registry-read-api
  ```

### 3. Build, test-first
- 이슈에 적힌 페이즈 수용 기준(acceptance criteria)을 따릅니다. 모든 계층에 테스트를 작성하세요
  (명세의 테스트 요구사항 참고). 시크릿을 코드와 로그에서 배제하세요.
- **Conventional Commits**(`type(scope): subject`)로, 작고 논리적인 단위로 커밋합니다:
  ```
  feat(registry): add GET /{scope}/{name} release listing
  test(core): cover scope/package id canonicalization
  ```
  커밋 푸터는 설정된 대로 `Co-Authored-By: …`로 끝맺습니다. 이슈를 참조하세요
  (`Refs #12`, `Closes #12`).

### 4. Open the PR
- push 후 PR 템플릿을 채워 `main` 대상 PR을 엽니다(what/why, 연결된 이슈, 수용 기준 체크리스트,
  테스트 증거).
  ```bash
  git push -u origin HEAD
  gh pr create --fill --base main
  ```
- PR **제목**은 Conventional Commit 형식이어야 합니다(릴리스 노트의 입력이 됩니다).

### 5. 리뷰 — Codex 적대적 리뷰 (GitHub 앱)
- PR을 열거나 push하면 Codex가 자동으로 코드 리뷰와 보안 리뷰를 답니다. PR의 요약 코멘트
  (`codex-pull-request-review-summary`)에 커밋별 진행 상태가 나옵니다.
- 몇 분이 지나도 현재 커밋의 행이 없으면 그때만 리뷰를 한 번 요청합니다(요청 코멘트의 형식은
  `object-harness:pr-gate`). **PR 본문·다른 코멘트·보고에는 리뷰 요청 멘션 문자열을 적지 않습니다** — 코드 스팬
  안이어도 Codex가 작업으로 실행합니다.
- 지적은 판단을 가지고 적용합니다(따르기 전에 검증하고, 틀린 제안은 스레드에서 근거를 적어 반론). 고친 뒤 스레드를
  resolve합니다. 같은 축의 다른 자리도 함께 찾아 고칩니다.
- **CodeRabbit 등 다른 봇의 리뷰는 게이트 조건이 아닙니다.** 여기서 막히지 마세요.

### 6. 머지 (merge commit) — 게이트 충족 시
🔴 **`main`에는 서버 측 브랜치 보호가 없습니다**(조직 요금제의 한계). 아래 게이트가 유일한 방어선입니다.

**머지 게이트 = 다음을 모두 충족**:
1. **`ci-success` 체크가 존재하고 success.** 이 체크를 지우거나 이름을 바꾸거나 건너뛰게 만든 PR이 «실패 0·진행
   0»으로 통과하지 못하게, 이름으로 확인합니다(체크 묶음의 요약 상태만 보지 않습니다).
2. 체크 실패 0, 진행 중 0.
3. **Codex가 남긴** 미해결 리뷰 스레드 0(다른 봇의 스레드는 세지 않습니다).
4. Codex가 읽은 커밋이 현재 head이고, 그 커밋에 대한 지적이 0건(요약 행이 Completed이고 👍 또는
   «Didn't find any major issues» 코멘트의 Reviewed commit이 head와 같음).

Codex가 수정 푸시 뒤 **현재 head에 묶인 판정을 남기지 않는 경우**가 있습니다. 그때는 리뷰를 한 번 다시 요청합니다.
그래도 15분 안에 판정이 없으면 **«조용했다»는 이유로 머지하지 않습니다** — 새 head를 아무도 읽지 않은 채 머지하게
됩니다. 대신 **정확히 현재 head에 대한 대체 리뷰**(Claude 적대적 리뷰, `object-harness:pr-gate`의 폴백 절차)를 하고,
그 리뷰가 본 커밋 SHA와 지적 0건이라는 결과를 PR에 적은 뒤에 4번을 충족한 것으로 봅니다. Codex가 사용량 한도에
닿았을 때도 같은 대체 리뷰를 씁니다. 무한히 기다리지도, 리뷰 없이 머지하지도 않습니다.

- 판정 절차, 폴링, 명령 형식의 세부는 `object-harness:pr-gate` 스킬을 따릅니다.
- 머지는 한 줄로 따로 실행합니다: `gh pr merge <번호> --merge --delete-branch`.
  **항상 머지 커밋**입니다. `--admin`, squash, rebase를 쓰지 않습니다.
- control-plane PR(아래 표)은 소유자가 승인한 범위 안에서만 머지합니다.

### 7. Track & release
- PR을 닫으면 (`Closes #` 를 통해) 그 이슈도 닫힙니다. 페이즈 epic 체크리스트를 갱신하세요.
  페이즈의 수용 기준이 모두 충족되면 페이즈 epic에 증거를 코멘트하고, 마일스톤을 닫고,
  **GitHub Release**를 만듭니다([Releases](#releases) 참고).

### 8. 작업 방식 — object-harness

계획이 있는 작업은 `object-harness` 플러그인의 흐름을 따릅니다. 절차의 세부는 각 스킬에 있고, 여기에는 순서와
규칙만 적습니다.

1. **조사**: `object-harness:research-plan` — 파일을 고치지 않고 사실을 실측하고 결정 항목을 받습니다.
2. **계획**: `object-harness:sdlc` — `intent/<슬러그>/`에 `intent.md`·`spec.md`·`plan.md`를 씁니다. 세 문서가
   어긋나면 `spec.md`가 이깁니다. `intent/**`는 control-plane입니다.
3. **착수 준비**: `object-harness:autopilot` — 필요한 결정을 한 번에 받고 `/goal` 문장을 넘깁니다. 구현은 소유자가
   `/goal`을 설정한 뒤에 시작합니다.
4. **진행**: 계획의 체크리스트 순서대로(§1). PR마다 `object-harness:pr-gate`로 게이트를 판정합니다.
   진행 상황 보고는 `object-harness:status-brief`.
5. **중단과 재개**: `object-harness:handoff-resume`.

- **원장**: `.agent/progress.md`(git-ignored). 세션 포인터, 열린 PR, 소유자 결정, 실측한 사실, 대기 항목을 적습니다.
  원장은 캐시이고 정본은 GitHub(이슈·PR·머지 기록)와 `intent/`의 문서입니다. 어긋나면 GitHub과 문서를 믿고 원장을
  고칩니다. 시크릿 값, 호스트 주소, 내부 경로는 원장에도 적지 않습니다.
- 옛 `.agents/` 디렉터리는 2026-10-09 이전 방식의 기록입니다. 읽기만 하고 갱신하지 않습니다.
- 플러그인이 없는 환경(Codex 위임 작업자 등)에서는 이 문서의 §1~§7, 아래 «검증 명령», 금지 사항만으로 작업합니다.
  위임받은 작업자는 git 쓰기 명령(브랜치 생성·커밋·푸시)을 실행하지 않고, 파일을 고치는 것까지만 합니다.

#### 검증 명령

고친 영역의 명령을 **실제로 실행하고** 결과를 보고에 붙입니다. 실행하지 못한 검증을 통과했다고 적지 않습니다.
모든 명령은 저장소 루트에서 실행합니다. CI(`.github/workflows/ci.yml`)가 같은 것을 돌립니다.
`make build`·`make test`·`make lint`는 편의용이며 **검증으로 쓰지 않습니다** — 잠금 파일이 어긋나면 일반 설치로
넘어가고 `swiftformat`이 없으면 건너뛰어, 실패해야 할 때 성공으로 끝납니다.

| 영역 | 명령 |
|---|---|
| 서버(`server/`) | `swift build --package-path server --build-tests` → `swift test --package-path server` → `swiftformat --lint server` |
| 웹(`web/`) | `pnpm --dir web install --frozen-lockfile --ignore-scripts` → `pnpm --dir web run lint` → `pnpm --dir web run test` → `pnpm --dir web run build` |
| 웹 E2E | `pnpm --dir web run e2e` (브라우저는 `pnpm --dir web run e2e:install`) |
| OpenAPI 계약을 바꿨을 때 | `pnpm --dir web run gen:api` 뒤 `git diff --exit-code -- web/lib/api/` (생성 타입과 어긋나면 실패) |
| MCP(`mcp/`, 패키지가 있을 때) | `pnpm --dir mcp install --frozen-lockfile --ignore-scripts` → `pnpm --dir mcp run build` → `pnpm --dir mcp run --if-present test` |

- CI의 서버 job은 Linux(`swift:6.1`)에서 돕니다. macOS에서만 되는 API를 쓰지 않습니다.
- 🔴 **위의 `swift test`만으로는 DB·S3 통합 테스트가 돌지 않습니다.** 그 테스트들은 환경 변수로 켜야 하고, 꺼져
  있으면 스택이 떠 있어도 건너뜁니다(`XCTSkip`). CI는 켜고 돌리므로, 저장소·DB 계층을 고쳤다면 로컬에서도 켭니다:
  ```bash
  docker compose up -d postgres minio minio-init   # 인프라 서비스만. `make dev` 로 API·worker·web 까지 띄우지 않는다
  RUN_DB_INTEGRATION_TESTS=1 DATABASE_URL=postgres://swiftregistry:swiftregistry@127.0.0.1:5432/swiftregistry \
  RUN_S3_INTEGRATION_TESTS=1 S3_ENDPOINT=http://127.0.0.1:9000 S3_ACCESS_KEY_ID=minioadmin \
  S3_SECRET_ACCESS_KEY=minioadmin S3_BUCKET_ARTIFACTS=swiftregistry-artifacts \
    swift test --package-path server
  ```
  값은 로컬 개발 스택의 기본값(`.env.example`)입니다. 🔴 **이 테스트는 가리킨 DB를 지우고 다시 만듭니다**(스키마를
  통째로 드롭하는 테스트와 마이그레이션을 되돌리는 테스트가 있습니다). 그 DB에 든 로컬 데이터는 사라지고, 같은 DB에
  붙어 도는 API·worker가 있으면 서로 충돌해 테스트도 불안정해집니다. 그래서 앱 서비스는 띄우지 않고 인프라만 띄우며,
  지키고 싶은 로컬 데이터가 있으면 `DATABASE_URL`의 DB 이름을 테스트 전용으로 바꿉니다. 로컬 개발 스택 말고 다른
  곳(특히 프로덕션)을 가리킨 채로는 절대 돌리지 않습니다. 통합 테스트를 켜지 않고 돌렸다면 보고에
  «통합 테스트 미실행»과 건너뛴 수를 적습니다.
- 🔴 **의존성 버전이나 잠금 파일이 바뀐 브랜치에서는 위의 웹·MCP 명령을 자격 증명이 있는 장비에서 직접 돌리지
  않습니다**(install뿐 아니라 lint·build·test도 의존성 코드를 실행합니다). CI 결과로 검증하거나, 자격 증명이 없는
  일회용 컨테이너에서만 돌립니다.

### If interrupted — 중단 시 재개
새 세션은 다음 순서로 상태를 복원합니다.

🔴 **일시 중지를 먼저 확인합니다.** 소유자가 작업을 멈추라고 했으면, 다시 시작하라는 명시적인 지시가 있기 전에는
새 작업 착수, push, 머지, 릴리스, 배포를 하지 않습니다(읽기와 보고만 합니다). 다음 중 하나라도 해당하면 중지 상태입니다:
원장 `.agent/progress.md`의 `paused`가 `true`, 또는 트래킹 이슈 #1의 본문·코멘트에 중지가 적혀 있고 그 **뒤에** 재개
지시가 없음. 둘이 어긋나면(원장은 사라졌을 수 있습니다) 중지 쪽을 따르고 소유자에게 확인합니다.

1. 이 문서와 `CLAUDE.md`를 읽습니다.
2. 진행 중인 계획이 있으면 `intent/<슬러그>/plan.md`의 체크리스트와 «사용자 조치 대기» 절을 읽습니다.
3. `.agent/progress.md`가 있으면 읽습니다(없으면 `object-harness:handoff-resume`으로 만듭니다).
4. **로컬에만 있는 작업이 없는지 먼저 봅니다.** 직전 세션이 커밋이나 PR을 만들기 전에 끊겼을 수 있습니다.
   ```bash
   git status --short --branch          # 미커밋 변경, 현재 브랜치
   git branch -vv                       # 원격에 없거나 앞서 있는 로컬 브랜치
   git worktree list && git stash list
   ```
   GitHub에 없는 작업(미커밋 변경, 푸시하지 않은 커밋)이 있으면 그대로 둔 채 `main`으로 옮기지 않습니다 — 옮기면
   그 변경이 다음 작업 브랜치에 섞입니다. 어느 계획 항목의 작업인지 판단해 이어서 커밋·푸시하거나, 판단이 서지
   않으면 브랜치에 그대로 보존하고 원장에 적은 뒤 소유자에게 묻습니다. 지우지 않습니다.
   (이 저장소의 `.serena/project.yml`은 도구가 키 순서를 바꿔 다시 쓰는 일이 있습니다. 파싱 결과가 같으면 되돌려도 됩니다.)
5. 트래킹 이슈 #1의 «현재 상태»와 열린 PR을 조회해 원장과 대조합니다. 어긋나면 GitHub을 믿습니다.
   ```bash
   gh issue view 1 --comments           # 트래킹 이슈의 본문(«현재 상태»)과 코멘트 — 목록 조회로는 내용이 나오지 않는다
   gh pr list --state open --limit 1000
   gh issue list --state open --limit 1000
   ```
6. **열린 작업 PR은 GitHub을 기준으로 이어받습니다.** 원장의 `open_prs`는 캐시일 뿐이라, PR을 연 직후 세션이
   끝났거나 원장이 사라졌으면 거기에 없을 수 있습니다. 진행 중인 계획의 항목에 해당하는 열린 PR은 원장에 없어도
   이어받습니다(방치하거나 같은 작업의 PR을 새로 만들지 않습니다).
   다만 **다른 세션이 지금 그 PR을 작업 중일 수 있으면 건드리지 않습니다**: 최근 30분 안에 그 PR에 커밋·코멘트·
   스레드 처리가 있었거나 트래킹 이슈에 «진행 중»으로 적혀 있으면 먼저 확인하고, 판단이 서지 않으면 소유자에게 묻습니다.
7. `/goal`이 설정되어 있는지 확인합니다. 설정되어 있지 않으면 구현을 시작하지 않고 소유자에게 알립니다.

## CI (GitHub Actions)

`.github/workflows/ci.yml`은 모든 PR과 `main`에서 실행됩니다. `changes` 잡(`dorny/paths-filter`)이
변경 영역을 감지해 **`server`/`web`/`mcp` 잡은 해당 영역이 바뀐 PR에서만 실행**합니다(안 바뀐 잡은
skip → docs/config PR은 CI가 빠르게 끝납니다). `server` 잡은 `swift:6.1` 컨테이너에서 실행하며
`actions/cache`로 `server/.build`를 캐시해 **증분 빌드**합니다. 집계 잡 **`ci-success`** 는 모든 needs가
`success` 또는 `skipped`일 때 통과하며, 머지 게이트가 이름으로 확인하는 **단일 판정 체크**입니다(§6). skip을
통과로 집계하므로 잡을 스킵해도 교착되지 않습니다 — `ci-success`를 지우거나 이름을 바꾸거나 비활성화하지 마세요.

🔴 **`main`에는 서버 측 브랜치 보호가 없습니다.** 저장소를 조직으로 옮기면서(2026-10-09, #302) 조직 요금제의
한계로 브랜치 보호와 «필수 상태 체크»가 사라졌습니다. GitHub은 실패한 CI의 PR도, 리뷰가 없는 PR도 머지를 막지
않습니다. 그래서 §6의 게이트를 에이전트가 직접 지키고, `object-harness:pr-gate`의 훅이 머지 명령을 검사합니다.
저장소 설정에서 유지되는 것은 «머지 커밋만 허용»과 «head 브랜치 자동 삭제», 워크플로 토큰의 기본 권한 `read`입니다.

🔴 **저장소를 공개로 바꾸거나 협업자를 추가하기 전에** fork PR 워크플로 설정(승인 요구, fork에 시크릿·쓰기 토큰을
주지 않음)을 다시 확인합니다. 지금의 러너 보호는 «비공개 저장소이고 쓰기 권한자가 소유자 한 명»이라는 설정에
기대고 있습니다(#311).

### 러너: 조직 수준 self-hosted X64 (2026-10-09부터, #302)

저장소는 `object-so/swiftregistry-io`에 있고, CI는 조직 수준 self-hosted 러너에서 돈다.

- **CI(`ci.yml`)의 모든 job은 `[self-hosted, Linux, X64, pr-ci]` 러너에서 돈다**(Dependabot PR, 의존성이 바뀐
  실행, `changes`·`ci-success` 포함. 2026-10-13 소유자 결정). 예외는 fork PR의 `ci-success` 하나다(가드 없이 도는
  job이라 fork PR일 때만 `ubuntu-latest`로 보내 거기서 실패시킨다). `pr-ci` 라벨은
  프로덕션 호스트가 아닌 러너에만 붙인다. PR이 올린 코드와 의존성 코드가 프로덕션 호스트의 Docker
  데몬에 닿지 않게 하려는 것이다(2026-10-10 소유자 결정). `pr-ci`를 빼고 `[self-hosted, Linux, X64]`만
  쓰면 프로덕션 호스트에도 배정되므로 그렇게 고치지 않는다. 프로덕션 호스트에 `pr-ci` 라벨을 붙이지도 않는다.
- **릴리스(`release.yml`)는 GitHub 호스팅 러너(`ubuntu-latest`)에서 돈다.** 쓰기 토큰을 쓰는 job을 PR CI
  러너에서도, 프로덕션 호스트에서도 돌리지 않는다. self-hosted 라벨로 되돌리지 않는다.
- **`pr-ci` 라벨은 약속이지 강제가 아니다.** pull_request 실행은 PR head의 워크플로 파일을 쓰므로 PR이
  `runs-on`을 고치면 다른 러너에 배정될 수 있다. `runs-on`을 바꾸는 PR은 그 이유를 본문에 적고, 리뷰에서
  프로덕션 호스트로 가는 변경이 아닌지 확인한다. 강제하려면 러너 그룹 설정이 필요하다(조직 설정, 소유자 결정).
- 이 라벨에 맞는 러너는 여러 대이고 호스트 환경(CPU 세대, 설치된 패키지, root 권한)이 서로 다르다. 그래서
  **job이 호스트 환경에 기대지 않게 한다**: `server`는 `swift:6.1`, `lint`는 `python:3.12-slim`, `web`은
  Playwright 공식 이미지, `mcp`는 `node:20-slim`에서 돈다. 러너에 패키지를 설치해 문제를 풀지 않는다.
- **fork PR은 실행하지 않고, Dependabot PR은 self-hosted 러너에서 실행한다.** fork PR은 하위 job이
  전부 skip되고 `ci-success`가 명시적으로 실패한다. 2026-10-09~10에는 Dependabot PR, 의존성·이미지·워크플로
  파일이 바뀐 실행, `changes`·`ci-success` job을 GitHub 호스팅 러너(`ubuntu-latest`)로 보냈으나(#312), 호스팅
  러너 사용 시간(과금 대상)을 줄이려고 2026-10-13 소유자 결정으로 전부 self-hosted로 되돌렸다. **받아들인 위험**:
  리뷰 전의 의존성 코드가 공유 러너에서 실행된다 — **컨테이너 job도 격리 경계가 아니다**(작업 디렉터리의
  `.git`, `_actions`, 도구 캐시를 러너와 공유하므로 이후의 호스트 job이 오염된 것을 실행할 수 있다). 방어는
  머지 게이트와 `pr-ci` 라벨이다. job을 추가할 때 같은 라벨을 쓰고 `ubuntu-latest`로 되돌리지 않는다.
- 러너는 job 사이에 격리된 ephemeral 환경이 아니다. PR CI 러너들끼리는 여전히 그 위험을 공유한다(#311).
- 이전 구성(2026-07-17~2026-10-09): 개인 장비에서 컨테이너로 띄운 저장소 전용 ARM64 러너.
  GitHub-hosted 러너가 계정 빌링 한도로 막혀(#293) 도입했고, 조직 이전과 함께 폐기했다.

워크플로가 실행하는 외부 코드는 **변하지 않는 값으로 고정한다**: 서드파티 action은 커밋 SHA로
(뒤에 `# v7` 같은 버전 주석), 컨테이너 이미지는 `@sha256:` 다이제스트로. action의 SHA는
Dependabot(github-actions)이 갱신 PR을 열지만, 워크플로의 컨테이너 이미지 다이제스트는 갱신해
주지 않으므로 사람이 올린다. 태그만 적은 action이나 이미지를 새로 추가하지 않는다.

### 배포

검증된 이전 성공 배포가 있는 기존 설치의 정규 배포는 온프렘 호스트에서 `scripts/deploy-prod.sh deploy <tag|origin/main>`으로 수행합니다.
`deploy` 구현과 `AGENTS.md`·운영 런북·배포 티어 계약·활성 계획/명세가 모두 승인되어 `main`에서 정합되기 전에는 운영 배포를 보류합니다.
최초 설치·새 호스트 복구에는 이 정규 배포 명령을 사용하지 않습니다. 해당 초기화·복구 절차가 별도로 승인·확정되지 않았다면 보류합니다.
`up`·`smoke`를 따로 호출하거나 `docker compose`를 직접 호출하여 정규 배포를 대신하지 않습니다.
마지막 성공 커밋·시크릿의 검증된 기록이 없으면 배포를 중단하며 `HEAD`를 복구 지점으로 추정하지 않습니다.
무엇을 언제 어디에 배포하는지(티어, 승인, 되돌리기)는 `docs/operations/pipeline-tiers.md`에 있습니다.
스키마 변경 뒤 이전 바이너리를 다시 실행해도 되는지와, 대상 checkout·복구 뒤에도 배포 컨트롤러를 재호출할 수 있는지를 사전에 검증해야 합니다.
현재 #443 구현에는 이 두 조건을 검증·보장하는 경로가 없으므로, 해당 구현과 회귀 검증이 끝나기 전에는 정규 배포를 활성화하지 않습니다.
호스트 주소와 시크릿 값은 어떤 문서·이슈·PR에도 적지 않습니다.

---

## Releases

Semantic Versioning. 페이즈 빌드 동안에는 1.0 이전(`0.x`)입니다. 의미 있는 경계(대략 페이즈
종료 또는 출시 가능한 증분)에서 태깅합니다:
```bash
# CHANGELOG.md를 갱신하고(Keep a Changelog) 브랜치에서 커밋 → PR → 머지한 뒤, main에서 태그를 만들어 푸시한다.
# GitHub Release는 릴리스 워크플로(.github/workflows/release.yml)가 태그 push를 받아 만든다.
git switch main && git pull --ff-only
# 🔴 태그를 푸시하기 전에 두 가지를 확인한다. 릴리스 워크플로는 SemVer·main 포함 여부·changelog 만 검사하므로,
#    확인 없이 태그를 푸시하면 CI 가 진행 중이거나 실패한 커밋에도 릴리스가 만들어지거나, 잘못된 태그가 남는다.
# (가) 태그할 커밋이 정확히 origin/main 이다. 로컬 main 이 머지되지 않은 커밋을 가리키고 있으면
#      `git pull --ff-only` 는 그대로 두고 넘어간다.
git fetch origin
sha="$(git rev-parse HEAD)"
[ "$sha" = "$(git rev-parse origin/main)" ] || { echo "HEAD 가 origin/main 과 다르다 — 태그를 만들지 않는다"; exit 1; }
#      (이미 있는 태그나 과거 커밋을 **배포**하려고 확인하는 경우에는 (가)를 건너뛰고, sha 에 배포할 커밋을
#       넣어 (나)만 실행한다 — docs/operations/pipeline-tiers.md 의 규칙 4.)
# (나) 그 커밋의 **main push 실행**에 이름이 `ci-success` 인 잡이 있고 성공했다. 같은 커밋에 대한 PR 실행의
#      체크는 인정하지 않는다. 실행 전체의 결론이 아니라 그 이름의 잡을 본다 — 이 잡이 지워지거나 건너뛰어진
#      실행도 전체 결론은 success 일 수 있다. 실행이 없거나, 잡이 없거나, success 가 아니면 멈춘다.
run="$(gh run list --branch main --event push --workflow CI --commit "$sha" --limit 1 --json databaseId --jq '.[0].databaseId // empty')"
[ -n "$run" ] || { echo "이 커밋의 main push CI 실행이 없다 — 태그를 만들지 않는다"; exit 1; }
ci="$(gh run view "$run" --json jobs --jq '[.jobs[] | select(.name == "ci-success") | .conclusion] | if length == 1 and .[0] == "success" then "ok" else "no: \(.)" end')"
[ "$ci" = "ok" ] || { echo "ci-success 가 main push 실행에서 성공하지 않았다: ${ci} — 태그를 만들지 않는다"; exit 1; }
git tag v0.X.0 && git push origin v0.X.0
# 프리릴리스는 SemVer 프리릴리스 표기(v0.X.0-rc.1 등)를 쓰면 워크플로가 prerelease로 표시한다.
```
`gh release create`로 직접 만들지 않습니다 — 그러면 릴리스 워크플로의 검증(SemVer, 태그가 `main`에 포함되는지,
changelog 절 추출)을 건너뜁니다.
`CHANGELOG.md`(Unreleased → versioned)를 정본으로 유지하세요. 릴리스 노트는 여기와 병합된 PR
제목에서 파생됩니다.

---

## Design

시각 디자인 = Claude Design 핸드오프 번들(Object Design System). 로컬에서는
`.design-reference/`(gitignore됨)에 있으며, 트래킹 이슈에 기록된 공유 URL에서 다시 가져올 수
있습니다. 핵심 사실:
- **Pretendard Std** 서체(9웨이트). 토큰은 Object DS의 `tokens/*.css`에 있습니다.
- Swift Registry 앱 테마: **다크 기본 + 라이트 토글**, accent **`#F05138`**(Swift
  오렌지) / `#FF6A4D`, status 컬러 blue/green/yellow/red, 1px 보더 카드, 약 8–14px 라운드.
- **i18n: `ko`, `en`, `ja`**(한국어 주도). 테마 + 언어 토글은 공통 크롬(chrome)입니다.
- 디자인을 Next.js/Tailwind로 충실히 재현하되, 프로토타입의 DSL을 그대로 복사하지 마세요.

---

## Conventions quick reference

- **Commits/PR titles**: Conventional Commits. 스코프: `registry, core, api, worker, cli,
  web, mcp, skills, infra, ci, docs, deps, release`.
- **Branches**: `<type>/p<N>-<slug>`.
- **Issues**: 모든 작업 단위는 이슈이고, 페이즈는 마일스톤이며, 고정된 `type:epic` 트래킹 이슈가
  하나 있습니다. 라벨: `phase:0`…`phase:15`, `area:*`, `type:*`, `blocked`, `good-first-step`.
- **Never commit**: 시크릿, `.env`, 인증서/키, 로컬 도구 디렉터리, 디자인 번들.
- **Security product mindset**: 로그에 시크릿 금지, 저장 시 토큰 해시, 불변(immutable)
  아티팩트, Zip Slip / zip-bomb / SSRF / path-traversal 방어 — SECURITY.md와 명세를 참고하세요.

## graphify

This project has a knowledge graph at graphify-out/ with god nodes, community structure, and cross-file relationships.

When the user types `/graphify`, use the installed graphify skill or instructions before doing anything else.

Rules:
- When graphify-out/graph.json exists, run `graphify query "<question>"` before your first grep, search or source-file read for a codebase question, and put this rule in every subagent prompt that explores code. Read raw files only for lines the graph or an earlier read already located. Use `graphify path "<A>" "<B>"` for relationships and `graphify explain "<concept>"` for focused concepts. These return a scoped subgraph, usually much smaller than GRAPH_REPORT.md or raw grep output.
- Dirty graphify-out/ files are expected after hooks or incremental updates; dirty graph files are not a reason to skip graphify. Only skip graphify if the task is about stale or incorrect graph output, or the user explicitly says not to use it.
- If graphify-out/wiki/index.md exists, use it for broad navigation instead of raw source browsing.
- Read graphify-out/GRAPH_REPORT.md only for broad architecture review or when query/path/explain do not surface enough context.
- After modifying code, run `graphify update .` to keep the graph current (AST-only, no API cost).
- A committed graphify-out/graph.json is rewritten whole on every build, so a large diff to it in a pull request is expected. Do not flag it as churn or suggest skipping the graph rebuild or its hooks.
