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
- **Serena** (`.serena/project.yml`): languages = `swift`, `typescript`. 코드가 생긴 뒤에는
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
  | `.claude/**` 전체 — `settings*.json` · `hooks/**` · **`skills/**` · `agents/**` · `commands/**`** | 강제 정책·훅(실행 코드)이거나 **에이전트 행동을 바꾸는 지침**. skill pack·서브에이전트 정의·슬래시 커맨드는 파일 하나로 워크플로 전체를 바꿀 수 있어 지침과 같은 등급이다. 개별 경로를 열거하면 새로운 종류가 생길 때마다 빠지므로 **접두사로** 못박는다 |
  | `.serena/project.yml` | `read_only`·`excluded_tools` 로 **편집 도구 자체를 바꾼다** |
  | `.envrc` | 셸 진입 시 실행되는 코드 |
  | `.github/CODEOWNERS` · `.github/dependabot.yml` | 리뷰·의존성 자동화 경계 |
  | `infra/docker/runner-*.sh` · `infra/docker/runner.Dockerfile` | CI 러너의 실행 환경·권한 |
  | `scripts/deploy-*.sh` · `docker-compose.prod.yml` · `infra/caddy/**` | 프로덕션 배포 경로 |

  경로는 **실제 저장소와 대조해 유지하세요** — `CODEOWNERS` 는 루트가 아니라 `.github/` 아래에
  있습니다. 목록에 없는 파일이 에이전트 동작·권한·실행 환경을 바꾼다면 그것도 control-plane이며,
  발견 즉시 이 표에 추가합니다.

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
- **PR 생성 직후 `@codex review` 코멘트로 리뷰를 명시 트리거합니다.** PR open 시 자동 리뷰는
  지연·누락이 잦으므로 자동 발동을 기다리지 않습니다.
  ```bash
  gh api repos/{owner}/{repo}/issues/<n>/comments -f body="@codex review"
  ```
- **유한한 grace window(예: 최대 ~15분)만** Codex 리뷰를 기다립니다. 그 안에 actionable 코멘트가 오면
  fix 커밋을 push하고 스레드에 답/`resolve` 한 뒤 `@codex review`로 재트리거합니다(역시 유한 대기).
  피드백은 판단을 가지고 적용합니다(따르기 전에 검증, 틀린 제안은 스레드에서 반론).
  ```bash
  gh pr view <n> --json reviews,statusCheckRollup
  gh api repos/{owner}/{repo}/pulls/<n>/comments        # 인라인 코멘트
  ```
- Codex는 resolve된 스레드를 새 커밋에 **재앵커링**하므로, 진짜 신규 지적은 **새 코멘트 id**로 판별합니다.
- **CodeRabbit은 의도적으로 무시합니다**(사용량 한도). 여기서 블로킹되지 마세요.

### 6. 머지 (merge commit) — 게이트 충족 시
- **머지 게이트 = 세 조건 모두 충족**:
  1. `ci-success` 가 green,
  2. **Codex가 이 PR을 실제로 리뷰했고, 최신 변경에 대해 기회를 가짐** — Codex 리뷰 객체가 PR에 1개
     이상 존재하고(리뷰가 실제로 발생), 마지막 push/`@codex review` 이후 **settle window(~10–15분+)** 동안
     새 actionable 코멘트가 오지 않음. (Codex의 재리뷰 신호 — 최신 head 리뷰 객체 / 👍 / 재앵커링 — 는
     불안정하므로 "정확히 최신 head SHA의 리뷰 객체"를 요구하지 않는다. 그 요구는 무한 대기를 유발한다.
     대신 "리뷰가 발생했다 + settle window 동안 무지적"으로 판정하고, head 리뷰/👍가 잡히면 더 빨리 통과한다.)
  3. 미해결(actionable) Codex 스레드가 0(settle window 동안 새로 오면 반영하고 window를 리셋).
- 핵심: **"미해결 0"이 단지 Codex가 아직 안 본 것이어서는 안 됩니다** — 조건 (2)가 이를 보장하여 리뷰를
  건너뛰지 않게 합니다. **"무한 대기 금지"는 (2)+(3)이 충족된 뒤에도 별도의 👍/재리뷰를 기다리는 경우에만**
  적용합니다(이미 리뷰됐고 actionable 0이면 즉시 머지, 추가 👍를 무한정 기다리지 않음).
- Codex가 안전한 cap(~20분) 내에 리뷰하지 않으면(앱 지연/장애 의심) **무리뷰 머지 대신 보고하거나 로컬
  codex로 교차 리뷰**합니다 — 품질 게이트를 침묵으로 건너뛰지 않습니다.
  ```bash
  # (1) ci-success가 'pass'인지 — 이름 존재가 아니라 상태(bucket)를 확인한다.
  gh pr checks <n> --json name,bucket --jq '.[]|select(.name=="ci-success")|.bucket'   # → "pass" 여야 함

  # (2) Codex가 이 PR을 리뷰했는지 — 리뷰 객체가 1개 이상이면 리뷰가 발생한 것이다(--paginate는 --slurp로 합침).
  gh api --paginate --slurp repos/{owner}/{repo}/pulls/<n>/reviews \
    --jq '[.[][]|select(.user.login=="chatgpt-codex-connector[bot]")]|length'   # >=1 이면 리뷰됨
  # 더 강한(즉시 통과) 신호 — 있으면 settle 안 기다리고 통과: head 리뷰 객체(commit_id==HEAD) 또는
  # 최신 트리거(id=$CID)에 Codex 👍(작성자 chatgpt-codex-connector[bot] 확인).
  #   HEAD=$(gh pr view <n> --json headRefOid --jq .headRefOid)
  #   gh api --paginate --slurp .../pulls/<n>/reviews --jq "[.[][]|select(.commit_id==\"$HEAD\" and (.user.login|test(\"codex\";\"i\")))]|length"
  #   gh api .../issues/comments/$CID/reactions --jq '[.[]|select(.content=="+1" and (.user.login|test("codex";"i")))]|length'
  # settle window: 위 즉시신호가 없으면, 마지막 push/@codex review 이후 ~10–15분+ 동안 새 actionable 코멘트가
  # 없을 때 (2) 충족으로 본다. window 동안 actionable이 오면 (3)에서 반영하고 window를 리셋한다.

  # (3) reviewThreads GraphQL로 미해결(actionable) Codex 스레드 == 0 확인 후:
  gh pr merge <n> --merge --delete-branch
  ```
- **항상 머지 커밋**(squash/rebase 금지) — 저장소 설정이 이를 강제합니다.

### 7. Track & release
- PR을 닫으면 (`Closes #` 를 통해) 그 이슈도 닫힙니다. 페이즈 epic 체크리스트를 갱신하세요.
  페이즈의 수용 기준이 모두 충족되면 페이즈 epic에 증거를 코멘트하고, 마일스톤을 닫고,
  **GitHub Release**를 만듭니다([Releases](#releases) 참고).

### 8. 정기 폴러 (2-Cron) — 세션 간 자율 유지

턴이 끊기는 경우(rate limit·컨텍스트 한도·세션 종료)를 대비해, 자율 루프 진입 시 두 개의
Cron을 자기 프로비저닝합니다(재사용 워크플로 문서 §6 기반, 이 프로젝트에서 실제 운용 중):

- **RETRY**(`[AUTONOMOUS_DEV_RETRY_V1]`, 10분 상시) — 상태 복원 + 사용량 스냅샷 + 정체
  재개 + main CI 건강성 + 60분 주기 전체 리포트 + 크론 자체 조정(열린 PR ↔ PR_GATE 존재
  대조). 게이트 판정·머지는 하지 않습니다(읽기·리포트만).
- **PR_GATE**(`[AUTONOMOUS_DEV_PR_GATE_V1]`, 열린 자기 PR이 있을 때만, 10분 주기·RETRY 대비
  **5분** 위상차) — 머지 게이트 폴링·판정·머지를 **독점**합니다. 열린 자기 PR이 0이 되면 자기 삭제.

**변경요청 처리는 RETRY 하나만 합니다.** 정본 프롬프트에서 PR_GATE 는 "같은 턴에서 수정 루프를
이어갈 수 **있음**"(허용)이고 RETRY 는 표식을 "**집행**"(책무)입니다 — 둘 다 실행하면 같은 findings 를
두 폴러가 5분 간격으로 중복 수정하거나 서로의 push 를 덮습니다. 이 저장소에서는 **PR_GATE 는
`수정-필요` 표식만 남기고, 실제 수정은 RETRY 가** 합니다. (사람 턴에서 발견하면 그 턴에서 바로
고쳐도 됩니다 — 이 배정은 두 Cron 사이의 충돌을 막기 위한 것입니다.)

🔴 **표식을 진행 원장에만 남기면 이 배정 자체가 무너집니다.** 배정의 근거가 "두 폴러가 **다른
세션·머신**에서 돌 수 있다"인데, 표식은 git-ignored 원장에 두면 정확히 그 경우에 **RETRY 가
보지 못합니다.** 근거로 든 상황에서만 작동하지 않는 handoff 입니다. 그래서:

1. **RETRY 는 표식에 의존하지 않고 GitHub 에서 직접 재구성합니다** — 전달이 아니라 **파생**이라
   원장이 없어도 세션이 갈려도 같은 결론이 나옵니다. 대상은 **Codex 가 작성**했고 **미해결**이며
   **현재 head 기준**인 리뷰 스레드입니다.

   "미해결이면 전부"로 잡으면 안 됩니다 — CodeRabbit 스레드는 이 저장소에서 **비게이팅**이라
   영원히 미해결로 남고, 옛 head 의 stale 스레드도 마찬가지여서 그 PR 이 **매 틱 수정 대상**이
   됩니다. 작성자는 스레드가 아니라 **첫 코멘트**에 있습니다(`PullRequestReviewThread` 에는
   `author` 가 없어 그쪽으로 짜면 `undefinedField` 로 실패합니다 — 실제로 여기서 막혔습니다):

   ```bash
   gh api graphql --paginate -f query='query($endCursor: String) {
     repository(owner:"<owner>", name:"<repo>") { pullRequest(number: <N>) {
       reviewThreads(first: 100, after: $endCursor) {
         pageInfo { hasNextPage endCursor }
         nodes { isResolved isOutdated path line comments(first:1){nodes{author{login}}} } } } } }' \
     --jq '.data.repository.pullRequest.reviewThreads.nodes[]
           | select(.isResolved==false) | select(.isOutdated==false)
           | select(.comments.nodes[0].author.login=="chatgpt-codex-connector")'
   ```

   변수 이름은 반드시 **`$endCursor`** 입니다 — `gh api --paginate` 가 그 이름을 찾아 다음 페이지
   커서를 넣어주므로, 다른 이름이면 **첫 페이지에서 멈춥니다**(스레드 100개가 넘는 PR 에서
   조용히 일부만 봅니다). `--paginate` 와 `isOutdated` 를 빼지 마세요. 그리고 봇 로그인은 **정확히 일치**로 봅니다 —
   부분 일치(`test("codex")`)는 `codex` 를 포함한 사람 계정까지 잡습니다.

   🔴 **로그인 문자열이 API 마다 다릅니다.** 실측:

   | API | 필드 | 값 |
   |---|---|---|
   | GraphQL | `author.login` | `chatgpt-codex-connector` |
   | REST | `user.login` | `chatgpt-codex-connector`**`[bot]`** |

   같은 봇인데(양쪽 다 `Bot` 타입) 접미사 유무가 다릅니다. 한쪽 값을 다른 쪽에 쓰면 **매칭이
   0건이 되고, 그 0 은 "할 일 없음"과 구별되지 않아 조용히 지나갑니다.** 실제로 이 문서가
   GraphQL 쿼리에 `[bot]` 을 붙여 모든 지적을 걸러내고 있었고, 미해결 스레드 수와 대조해보고서야
   드러났습니다. **필터 결과가 0 이면 필터 없이 센 값과 대조하세요.**
2. 원장의 `수정-필요` 는 그 파생 결과의 **캐시**입니다.
3. 스레드로 드러나지 않는 지적(코멘트 채널로만 온 것)은 **발견한 턴에서 바로 처리**합니다.
   폴러 사이로 넘기지 마세요 — 넘기려면 전달 매체가 필요하고, 매체를 두면 그 매체의 소비 표시·
   중복 방지 규약이 따라오며, 그 규약은 전부 제가 혼자 만족시킬 수 있어 강제되지 않습니다.
   **처리를 미루지 않는 것이 규약을 만들지 않는 방법입니다.**

**전달해야 하는 상태는 가능하면 파생 가능하게 만드세요.** 전달은 매체가 필요하고 매체는
유실되지만, 파생은 원천만 있으면 됩니다.

두 Cron은 같은 10분 주기를 **5분 어긋나게**(RETRY `3,13,23,33,43,53` / PR_GATE
`8,18,28,38,48,58`) 돌려 같은 틱 충돌을 피합니다. 10분 주기를 10분 밀면 같은 분에 겹치므로,
위상차는 반드시 주기의 절반입니다. 스케줄링 도구(`CronList`/`CronCreate`/`CronDelete` 등)를 **쓸 수 있는
환경이면** 먼저 목록을 조회해 중복을 피하고 없을 때만 생성하세요. 생성 직후 실제 등록된 표현식을
다시 조회해 오프셋이 의도대로 들어갔는지 확인합니다(과거 두 폴러를 같은 오프셋으로 잘못 만든
사고가 있었습니다).

**틱 프롬프트는 단일 정본이며 변형하지 않습니다.** 두 Cron에 넣는 프롬프트 문자열은 재사용
워크플로 문서 §6의 템플릿 리터럴을 **문자 그대로** 복사합니다. 임의 요약·확장, 그리고 특히
**세션 상황(PR 번호·예외·일시 정책)을 프롬프트에 하드코딩하는 것을 금지**합니다 — 그렇게 넣은
상태는 상황이 바뀌어도 갱신되지 않아 틱이 낡은 지시를 계속 실행하게 됩니다. 세션 상황은 전부
아래 **AGENT_STATE 블록**에 기록하고, 틱은 매번 원장에서 읽습니다.

**정본 프롬프트 전문** — 재사용 워크플로 문서는 이 저장소에 커밋돼 있지 않으므로, 대조 기준이
없으면 drift 검사가 불가능합니다. 그래서 두 프롬프트를 여기에 그대로 싣습니다. Cron 생성·재생성·
7일 만료 갱신 시 **이 블록에서 문자 그대로 복사**하세요.

```text
[AUTONOMOUS_DEV_RETRY_V1] 시스템 프롬프트 §6 RETRY 루틴을 실행하라: (0)paused 가드 (1)상태 복원+사용량 스냅샷 (2)정체 감지·재시도 (3)쓰기 프로필 있으면 작업 진행+수정-필요 마크 집행 (4)main CI 점검 (5)1시간 스로틀 리포트 (6)조정 루틴(CronList∩gh pr list). 게이트 판정·머지는 하지 말 것(PR_GATE 소관, 상태는 읽어 리포트만).
```

```text
[AUTONOMOUS_DEV_PR_GATE_V1] 시스템 프롬프트 §6 PR_GATE 루틴을 실행하라: (0)paused 가드 (1)`gh pr list --state open`의 자기 소유 PR을 순회 (2)§4-D-1 게이트 폴링·clean 판정 (3)쓰기 프로필+레포 정책 허용 시 통과 PR 머지(직렬화) (4)head 변경 시 @codex review 재트리거 (5)변경요청이면 원장에 '수정-필요' 표식 기록 후 같은 턴에서 §2 수정 루프를 이어갈 수 있음 (6)열린 자기 PR이 0이면 CronList로 자기 job을 찾아 CronDelete 후 종료. 정체 판정·전체 리포트·main CI 점검은 하지 말 것(RETRY 소관).
```

워크플로 문서가 개정되면 **이 블록을 먼저 갱신**하고 그다음 Cron을 재생성합니다(순서가 반대면
갱신된 Cron이 옛 블록과 불일치해 drift로 오판됩니다).

🔴 **에이전트가 발의한 변경이면 "갱신"은 PR 머지까지를 뜻합니다.** 이 파일은 control-plane 이라
사람 승인 대상인데, 에이전트가 스스로 블록을 고치고 그 즉시 라이브 Cron 을 바꾸면 **아직 승인되지
않은 자기 지침이 실행**됩니다 — 승인 게이트를 파일이 아니라 런타임에서 우회하는 셈입니다.
순서는 **블록 편집 → PR → 승인·머지 → Cron 재생성** 이고, 머지 전까지 drift 검사는 **머지된
main 의 블록**을 기준으로 판정합니다.

🔴 **단, 사용자 지시로 라이브를 먼저 바꾼 경우 이 기준이 그것을 되돌립니다.** main 의 블록은
아직 옛 것이므로, `main` 에서 도는 RETRY 가 사용자 승인 프롬프트를 **drift 로 판정해 옛 것으로
재생성**합니다 — 아래 "사용자 지시는 즉시 이행" 규칙과 정면으로 충돌합니다.
그래서 사용자 지시로 선적용했으면 **AGENT_STATE 에 그 사실을 기록**하고, drift 검사는 그
기록이 있는 동안 **main 블록과의 불일치를 drift 로 보지 않습니다**:

```markdown
- cron_pending_doc: PR #321 (사용자 지시로 v0.38 프롬프트 선적용 · main 블록은 아직 구버전)
```

🔴 **이 예외는 해당 PR 코멘트에도 남기고 원장은 캐시로 씁니다.** 원장은 git-ignored 라 새
체크아웃·다른 머신에서 사라지는데, 그러면 RETRY 가 옛 main 블록과 비교해 **사용자 승인 라이브
프롬프트를 되돌립니다** — 이 예외가 막으려던 바로 그 상황입니다. drift 검사 전에 **열린 PR 의
코멘트에서 이 예외를 먼저 복원**하세요(위 정본/캐시 표의 아래 행에 해당합니다).

문서 PR 이 머지되면 이 행을 지웁니다 — 그때부터는 main 블록이 정본이므로 통상 drift 검사로
돌아갑니다. 이 행이 있는데 PR 이 닫혔거나(머지 없이) 오래됐으면 사람에게 확인하세요.

**사용자가 직접 지시한 변경은 다릅니다.** 사용자가 새 워크플로 문서를 주며 "이걸로 갱신하라"고
하면 그 발화 자체가 권위이고, 라이브 Cron 을 바로 그 지침으로 맞추는 것이 지시의 이행입니다 —
AGENTS.md PR 은 그것을 *문서화*할 뿐이므로, 머지를 기다리느라 지시 이행을 미루지 않습니다.
다만 그 경우에도 **PR 본문·커밋에 "라이브에 이미 적용했고 근거는 사용자 지시"임을 명시**해
나중에 "누가 이 지침을 승인했나"를 추적할 수 있게 합니다.

구분 기준은 하나입니다 — **변경을 발의한 것이 에이전트인가, 사용자인가.** 애매하면 에이전트
발의로 보고 머지를 기다리세요.

🔴 **프롬프트 안의 `§` 번호는 재사용 워크플로 문서의 것이고 이 저장소에는 그런 절이 없습니다**
(이 문서의 §2는 브랜치 생성입니다). 워크플로 문서가 커밋돼 있지 않으므로 새 세션은 그 참조를
따라갈 수 없습니다 — 아래 대조표로 읽으세요.

| 프롬프트의 참조 | 이 저장소에서 읽을 곳 |
|---|---|
| §6 RETRY / PR_GATE 루틴 | [8. 정기 폴러 (2-Cron)](#8-정기-폴러-2-cron--세션-간-자율-유지) |
| §4-D-1 게이트 폴링·clean 판정 | [6. 머지 — 게이트 충족 시](#6-머지-merge-commit--게이트-충족-시) · [5. 리뷰](#5-리뷰--codex-적대적-리뷰-github-앱) |
| §2 수정 루프 | [3. Build, test-first](#3-build-test-first) → [4. Open the PR](#4-open-the-pr) → 5 → 6 |
| 원장 '수정-필요' 표식 | [9. AGENT_STATE 블록](#9-진행-원장의-agent_state-블록--기계-판독-상태의-정본) |
| paused 가드 | [사용자 명시 pause](#8-정기-폴러-2-cron--세션-간-자율-유지) |
| PR_GATE (5) "같은 턴에서 수정 루프" | **이 저장소에서는 금지** — 아래 우선순위 규칙 |

🔴 **정본 프롬프트가 "…할 수 있음"(허용)이라고 쓴 것은 저장소 정책이 좁힐 수 있습니다.**
프롬프트는 여러 저장소에 공통으로 쓰이는 상위 문서라 **허용의 최대치**를 적고, 그중 어디까지
쓸지는 저장소가 정합니다. 충돌하면 **좁은 쪽이 이깁니다.** 반대로 프롬프트가 "…하지 말 것"
(금지)이라고 쓴 것은 저장소가 넓힐 수 **없습니다**.

구체적으로 PR_GATE 단계 (5) — 프롬프트는 표식 기록 후 같은 턴에서 수정 루프를 이어가는 것을
**허용**하지만, 이 저장소는 [위 배정](#8-정기-폴러-2-cron--세션-간-자율-유지)에 따라 **표식만
남기고 종료**합니다. 실제 수정은 RETRY 가 합니다.

⚠️ 두 폴러가 **같은 세션**에 틱을 넣는 한 턴이 직렬화되어 동시 push 는 물리적으로 일어나지
않습니다. 그래도 이 배정을 두는 이유는 ① 세션이 분리되거나 다른 머신에서 폴러가 돌면 그
직렬화가 사라지고 ② 직렬화돼 있어도 **같은 findings 를 5분 간격으로 두 번 고쳐** 서로의 수정을
덮어쓰는 낭비가 남기 때문입니다. 폴러를 별도 세션·머신으로 나눌 계획이라면 이 규칙이
**충돌 방지의 유일한 수단**이 됩니다.

RETRY의 조정 루틴은 매 틱 **drift 검사**도 함께 수행합니다: `CronList`로 두 마커의 프롬프트가
위 정본과 일치하는지 확인하고, 불일치(변형·축약·상태 삽입)면 정본으로 재생성한 뒤 새 job id를
AGENT_STATE에 갱신합니다. **RETRY 자신을 교체할 때는 새 job 생성 성공을 확인한 뒤에 옛 job을
삭제**합니다(순서를 뒤집으면 재생성이 실패했을 때 루프를 되살릴 주체가 사라집니다).
프롬프트 전문을 조회할 수 없는 환경이면 drift 판정을 **보류**하고 추정 재생성을 하지 않습니다
(보류 사실만 리포트에 한 줄 남깁니다).

**스케줄링 도구가 없는 환경의 폴백** — 2-Cron은 턴이 끊겼을 때 루프를 되살리는 *편의 장치이지
전제 조건이 아닙니다*. 도구가 없으면 프로비저닝을 시도하며 막히지 말고, 위 두 루틴의 체크리스트를
**매 턴 시작 시 인라인으로** 수행한 뒤 평소대로 진행하세요. 자율성의 실제 근거는 Cron이 아니라
GitHub에 있는 영속 상태(트래킹 이슈·마일스톤·PR·Releases)와 진행 원장이며, 이는
[중단 시 재개](#if-interrupted--중단-시-재개)가 정의하는 그대로입니다. 폴링 주기가 사라지는 대신
사용자 턴이 재개 신호가 되므로, 리포트는 주기가 아니라 **의미 있는 진척이 생겼을 때** 올립니다.

**사용량 페이싱**: 5시간 세션 사용량(`Session`)으로 신규 작업 착수를 조절합니다
(🟢<70% 평소 진행 / 🟡70–85% 신규 대형 작업 착수 금지 / 🟠85–95% 다음 안전 지점에서 신규
sub-issue 착수 중단 / 🔴≥95% 즉시 클린 pause + 진행 원장에 **`paused: <UTC 타임스탬프>` 와**
`paused_reason: usage` **를 함께** 기록).

⚠️ **타임스탬프를 빼면 이 pause 는 아무 일도 하지 않습니다** — 상태 판정이 `paused` 값으로
이뤄지므로 `paused_reason` 만 있으면 미설정으로 읽혀 다음 틱이 그대로 작업을 계속합니다.
멈추려고 넣은 기록이 멈추지 못합니다.
7일 사용량(`max(Weekly, Fable)`)이 95% 이상이면 별도 하드플로어로 동일하게 클린 pause합니다.
pause 시 RETRY는 살려둬 임계 아래로 내려가거나 윈도우가 리셋되면 자동 재개합니다(사용자
개입 불필요).

**수치의 출처와, 없을 때의 폴백** — 이 백분율은 에이전트 런타임이 노출하는 사용량 스냅샷에서
읽습니다(예: Claude Code는 로컬 엔드포인트 `http://localhost:6736/v1/usage`로 `Session`·
`Weekly`·`Fable` 항목을 돌려줍니다). **런타임이 이런 카운터를 주지 않으면 수치를 추측하지도,
그렇다고 멈추지도 마세요** — 측정 불가를 이유로 중단하는 건 과잉 반응이고, 임의 가정은 페이싱
규칙을 무의미하게 만듭니다. 대신 페이싱의 *목적*("한도에 닿기 전에 클린 지점에 도달한다")을
다른 수단으로 달성하세요: 작업을 작고 재개 가능한 단위로 쪼개고, 커밋·push·원장 기록을 자주
해서 **모든 지점을 클린 지점으로** 만들며, 대형 병렬 fan-out을 피합니다. 그러면 세션이 예고
없이 끊겨도 손실이 한 단위를 넘지 않습니다.

**사용자 명시 pause(`paused_reason: user`)** — 위의 사용량 pause와 **다른 상태**입니다.
이 문서 첫머리의 원칙("지속 상태는 GitHub에 둔다")이 여기에도 그대로 적용됩니다. 진행 원장은
git-ignored라 새 체크아웃·다른 머신·`.agents/` 유실 시 사라지므로, **원장에만 적으면 다음
세션이 사용자의 중단 요청을 보지 못한 채 push·머지를 재개합니다.**

- **기록(정본 = GitHub)**: 사용자가 중단을 요청하면 **트래킹 이슈에 코멘트**로 중단 시각(UTC)·
  사유(`paused_reason: user`)·재개 지점(브랜치·PR·다음 한 걸음)을 남깁니다. 같은 내용을 진행
  원장에 `paused: <UTC 타임스탬프>` / `paused_reason: user`로 **캐시**합니다.
- **효과**: RETRY·PR_GATE를 포함한 모든 루틴은 매 틱 **가장 먼저** 이 상태를 확인하고, pause 중이면
  라이브니스 한 줄만 남기고 즉시 종료합니다 — 신규 착수·머지·push를 하지 않습니다.
- **확인은 매 틱, GitHub 기준**: 원장은 로컬 캐시일 뿐이므로 **매 틱 트래킹 이슈의 최신 pause/해제
  상태를 읽어 판단**하고, 원장은 그 결과와 일치시킵니다. "새 세션에서만 GitHub을 본다"로는
  부족합니다 — 이미 돌고 있는 폴러가 **다른 세션·다른 머신에서 기록된 pause를 영영 못 보고**
  push·머지를 계속하거나, 반대로 해제됐는데 계속 멈춰 있을 수 있습니다. 불일치 시 **GitHub이
  이깁니다**(조회는 이슈 코멘트 1회라 10분 주기에 부담이 되지 않습니다).
- **해제**: **사용자의 명시적 재개 요청만** 이 상태를 풉니다. 사용량 pause와 달리 시간이
  지난다고 자동 재개되지 않습니다. 해제할 때는 트래킹 이슈에 해제 코멘트를 남기고, 원장의
  기존 표식도 지우거나 무효화 표기로 덮어써 다음 틱이 남은 표식을 보고 "아직 정지 중"으로
  오판하지 않게 합니다.

### 9. 진행 원장의 AGENT_STATE 블록 — 기계 판독 상태의 정본

진행 원장 `.agents/progress.md`는 산문 로그가 계속 쌓이는 파일이라, 상태를 산문에서 읽으면
같은 키가 여러 시점에 등장해 어느 것이 현재인지 알 수 없습니다. 그래서 **틱·조정 루틴이 읽는
기계 판독 상태는 파일 머리의 `<!-- AGENT_STATE:BEGIN -->` ~ `<!-- AGENT_STATE:END -->` 블록
하나로 한정**합니다. 블록 밖 산문에 나타나는 상태 문자열(`paused` 등)은 **무시**합니다.

🔴 **다만 이 블록은 "정본"이 아니라 캐시입니다.** 원장은 git-ignored라 새 체크아웃·다른 머신·
`.agents/` 유실 시 통째로 사라집니다. 이 문서 첫머리의 원칙("지속 상태는 GitHub에 둔다")이
여기에도 그대로 적용됩니다 — 특히 **머지를 제한하는 값이 사라지면 제한이 조용히 풀립니다.**

| 성격 | 정본 | 블록의 역할 |
|---|---|---|
| 세션 안에서만 의미 있는 포인터(현재 브랜치·`last_report_at`·job id·`산출 상한`) | 블록 | 그 자체가 전부 |

⚠️ `last_report_at` 은 **인스턴스별**입니다. 폴러가 여러 세션·머신에서 돌면 각자 자기 스로틀을
가져 같은 시간대에 리포트가 여러 번 나올 수 있고, 새 체크아웃은 값이 없어 **첫 틱에 한 번
리포트합니다.** 결함이 아니라 의도입니다 — 재개한 세션은 상태를 한 번 알리는 편이 낫고,
스로틀은 *도배 방지*이지 *유일성 보장*이 아닙니다. 중복이 거슬릴 만큼 폴러를 늘릴 계획이면
그때 GitHub 정본으로 승격하세요(지금은 인스턴스가 하나입니다).
| **세션을 넘어 유효해야 하는 제한·결정** (어느 필드가 여기인지는 [아래 필드 표의 `정본` 열](#9-진행-원장의-agent_state-블록--기계-판독-상태의-정본)이 정본) | **GitHub**(트래킹 이슈) | 캐시 |

⚠️ 이 표에 필드 **이름을 나열하지 않는 이유**: 같은 분류를 두 곳에 적으면 한쪽만 갱신됩니다.
실제로 여기 나열이 아래 필드 표와 어긋나 `team_tiering` 이 누락돼 있었습니다.

🔴 **새 필드를 만들 때 반드시 이 표의 어느 행인지 정하세요.** 기준은 하나입니다 —
**이 값이 사라지면 무엇이 되돌아가는가.** 사라져도 다시 계산하면 그만이면 위 행(블록이 전부),
사라지면 **제한이 풀리거나 결정이 무효가 되면** 아래 행(GitHub 정본)입니다. 분류를 건너뛰면
새 필드가 조용히 원장 전용이 되고, 원장이 없는 체크아웃에서 그 값이 지키던 것이 무너집니다
(이 문서에서 `pr_exceptions`·`provided_assets`·`cron_pending_doc` 이 차례로 그렇게 걸렸습니다).

`provided_assets` 가 여기 포함되는 이유: 이 목록의 용도가 **재개 시 "이미 받은 자산을 다시 묻지
않기"** 인데, 원장에만 있으면 새 체크아웃·다른 머신에서 목록이 사라져 정확히 그 상황(재질문)이
발생합니다. 자산을 받으면 **트래킹 이슈에 이름과 받은 시각만** 코멘트하고 원장에 캐시하세요.

⚠️ 그러면 새 체크아웃에서는 **"받았다는 사실"만 남고 값도 위치도 없습니다** — 의도한 결과입니다
(위치는 인프라 구조라 기록하지 않습니다). 그 상태에서 할 일은 "묻지 않기"가 아니라
**"이미 준 것이므로 다시 달라고 요청하기"** 입니다. 목록의 용도는 *중복 수집을 막는 것*이 아니라
**사용자가 무엇을 이미 줬는지 알고 대화하는 것**입니다 — "X 를 주셨는데 이 체크아웃에는 없습니다,
다시 주시겠어요?" 는 "X 가 필요합니다" 보다 낫습니다.

🔴 **저장 위치는 쓰지 않습니다.** 값을 안 쓰는 것으로는 부족합니다 — 내부 URL·프라이빗 버킷
경로·시크릿 매니저 로케이터는 그 자체가 **인프라 구조를 드러내는 정보**이고, 이 문서의 정보 경계
규칙(호스트·경로·인벤토리를 이슈·PR 에 넣지 않는다)이 그대로 적용됩니다. 지금 이 저장소가
private 이라는 것은 근거가 되지 않습니다 — 가시성은 나중에 바뀌고, 바뀔 때 과거 코멘트를
훑어 지우는 일은 일어나지 않습니다. 위치는 **로컬 원장과 세션 컨텍스트에만** 둡니다.
필요하면 "위치는 원장 참조" 라고만 적으세요.

오른쪽 줄의 값은 **트래킹 이슈에 사람이 읽을 수 있는 문장으로** 남기고 블록에 캐시합니다.
해당 PR 코멘트에만 두면 그 PR 이 닫히는 순간 사라지므로, 색인은 **트래킹 이슈 한 곳**입니다.

🔴 **다만 이 기록은 "권한"이 아니라 "메모"입니다.** [이 저장소에는 에이전트와 사람의 신원
분리가 없어](#the-autonomous-workflow-github-flow) 제가 쓴 코멘트와 사용자가 쓴 코멘트를 GitHub 이
구별해 주지 않습니다. 그래서 **아무리 정교한 마커·인증 규약을 세워도 제가 스스로 만족시킬 수
있고**, 그런 규약은 강제 장치가 아니라 강제의 외양일 뿐입니다. 실제로 지키는 방법은 하나뿐입니다:

> **제 제약을 푸는 기록은 제가 쓰지 않습니다.** pause 해제·예외 해소·정책 완화는 **사용자가
> 이번 세션 채팅에서 그렇게 말했을 때만** 기록합니다. 추론·시간 경과·자기 판단으로는 쓰지
> 않습니다. 제약을 **거는** 기록은 언제든 써도 됩니다.
>
> **예외 — `paused_reason: usage`.** 사용량 pause 는 사용자가 건 제약이 아니라 제가 스스로 건
> 스로틀이고, 해제 조건이 **판단이 아니라 측정**(사용량이 임계 아래)입니다. 그래서 RETRY 가
> 자동으로 풉니다 — 이 예외가 없으면 자동 재개하라고 만든 상태가 영원히 안 풀립니다.
> `paused_reason: user` 에는 예외가 없습니다.
>
> 🔴 **발화 원문을 GitHub 에 옮기지 마세요.** 채팅에는 시크릿·경로·개인정보가 섞여 있을 수 있고,
> 그 원문을 이슈에 실으면 정보 경계를 제가 스스로 뚫는 것이 됩니다. **무엇을 허용받았는지만
> 한 줄로** 적습니다(예: "사용자가 #321 머지를 승인함 · 19:52Z"). 원문이 필요하면 세션 기록에
> 있습니다.
>
> 재개 시에는 기록을 **읽되**(다른 세션에서 사용자가 재개했을 수 있습니다) 애매하면
> **사람에게 묻습니다.** 애매한 것을 스스로 판정하지 않는 것이 이 규칙의 전부입니다.

- 원장당 블록은 **정확히 1개**입니다. 블록이 없는 원장이면 상태를 읽기 전에 산문의 상태 줄을
  블록으로 **이관해 생성**하고, 이관을 마친 산문 줄은 지웁니다(중복 잔존 금지).
- `paused`·`수정-필요`·`재개지점`은 **키 존재가 아니라 값으로** 판정합니다 — 값이 `아니오`/`없음`
  이면 미설정입니다. `paused` 값이 타임스탬프면 **중단 상태**이고, **어느 종류인지는
  `paused_reason`이 정합니다**:
  - `paused_reason: user` — 사용자 명시 중단. **명시적 재개 요청만** 풉니다(시간이 지나도 자동
    재개 안 됨). 정본은 트래킹 이슈.

    🔴 **`user` 분기도 반환 전에 트래킹 이슈를 먼저 읽습니다.** 정본이 트래킹 이슈인데 가드가
    로컬 블록만 보고 즉시 반환하면, **다른 세션·머신에서 기록된 재개를 영원히 보지 못해** 두
    폴러가 무기한 정지합니다. 블록은 캐시일 뿐이고 캐시가 stale 한 것이 정확히 이 상황입니다 —
    "정본은 트래킹 이슈"라고 적어놓고 그 정본을 읽지 않는 경로를 남긴 셈이었습니다.
    순서: **트래킹 이슈 조회 → 블록 동기화 → 여전히 pause 면 반환.**

    조회에 실패했을 때는 **캐시가 있으면 캐시를 믿고**(네트워크 장애로 pause 가 풀리면 안
    됩니다), 🔴 **캐시도 없으면 그 틱을 중단합니다.** 새 체크아웃이라 `.agents/` 가 없는데
    GitHub 도 못 읽으면 **pause 여부를 알 방법이 전혀 없는데**, 이때 "모르니까 진행"하면
    사용자의 명시 중단을 무시하고 push·머지를 재개하게 됩니다. **모르는 상태의 기본값은
    진행이 아니라 정지입니다.** 리포트에 "pause 상태 확인 불가 — 중단"을 남기고 다음 틱에
    다시 시도합니다.
  - `paused_reason: usage` — 사용량 pause. 임계 아래로 내려가거나 윈도우가 리셋되면 **자동 재개**
    합니다. RETRY Cron을 살려둬야 이 감지가 가능합니다.

    🔴 **그래서 pause 가드는 `paused_reason` 을 보고 갈라져야 합니다.** 프롬프트의 단계 순서는
    `(0) paused 가드 → (1) 사용량 스냅샷` 인데, 가드가 종류를 안 보고 그냥 반환하면 **사용량
    스냅샷에 영원히 도달하지 못해** 윈도우가 리셋돼도 자동 재개가 일어나지 않습니다. 자동
    재개하라고 만든 상태가 자동 재개를 막는 상태가 됩니다. 가드의 판정은 이렇습니다:

    | `paused_reason` | 가드 동작 |
    |---|---|
    | `user` (또는 판독 불가 → 보수적 폴백) | **즉시 반환.** 사용량 조회도 하지 않습니다 |
    | `usage` | **사용량을 먼저 조회**하고, 임계 아래면 pause 를 해제한 뒤 그 틱을 정상 진행합니다. 여전히 임계 이상이면 반환합니다 |

    PR_GATE 도 같은 가드를 쓰지만 해제 권한은 **RETRY 에만** 둡니다(해제도 쓰기이므로 한
    주체로 모읍니다). PR_GATE 는 `usage` 여도 그냥 반환하고, RETRY 가 다음 틱에 풉니다.
    ⚠️ 사용량 pause 에 들어갈 때도 **`paused` 에 타임스탬프를 반드시 함께 기록**하세요 —
    `paused_reason` 만 적으면 위 규칙상 `paused` 가 미설정이라 **pause 로 인식되지 않아**
    다음 틱이 그대로 작업을 계속합니다(멈추려고 넣은 기록이 아무 일도 하지 않습니다).
  - 타임스탬프는 있는데 `paused_reason`이 없거나 값을 읽을 수 없으면 **보수적으로 `user`로 읽습니다**
    (자동 재개하지 않음). 사용량 pause를 사용자 pause로 오인하면 손해는 지연뿐이지만, 반대는
    사용자의 중단 요청을 무시하고 push·머지를 재개하는 것이라 훨씬 비쌉니다.
- "진행 원장에 기록"이라고 적힌 모든 항목은 블록 안의 해당 행을 갱신하는 방식으로 씁니다
  (블록 밖 산문에 append 하지 않습니다).
- **형식은 마크다운 목록 한 줄에 `- <키>: <값>`** 입니다(YAML도 표도 아닙니다 — 파서 없이
  `grep`/정규식 한 줄로 읽히는 것이 목적입니다). 키는 이 문서에 나온 이름을 그대로 쓰고, 값이
  여러 항목이면 `[a / b]`처럼 한 줄에 담습니다. 주석은 **앞뒤를 공백으로 둘러싼 ` # ` 이후**만
  입니다 — `#115` 같은 이슈 번호는 주석이 아닙니다(그냥 `#` 이후를 버리면 값이 통째로 사라집니다).
  줄바꿈이 필요할 만큼 긴 값은 그 자체가 신호입니다 — 산문으로 옮기고 블록에는 요약만 둡니다.

  🔴 **한 줄에 두 키를 담지 마세요.** `- paused: 아니오 / paused_reason: 없음` 처럼 쓰면 줄 단위
  파서가 `paused_reason` 을 **없는 것으로** 읽고, 위의 보수적 폴백에 따라 사용량 pause 를
  사용자 pause 로 취급해 **자동 재개가 영영 일어나지 않습니다**. 키마다 한 줄입니다.

  ```markdown
  <!-- AGENT_STATE:BEGIN -->
  - 현재 sub-issue: #115 / 브랜치: feat/115-prod-compose-caddy / PR: #315 (게이트 대기)
  - paused: 아니오
  - paused_reason: 없음
  - merge_flags: --merge --delete-branch   # squash/rebase 불가
  <!-- AGENT_STATE:END -->
  ```

  (`현재 sub-issue` 줄처럼 **하나의 상태를 이루는 값**을 ` / ` 로 잇는 것은 괜찮습니다 — 금지되는
  것은 **서로 독립적으로 조회되는 키**를 한 줄에 묶는 것입니다.)

블록에 두는 필드(위의 현재 이슈/브랜치/PR·게이트 상태·`paused`·`last_report_at` 외에):

🔴 **규칙은 한 곳에만 적고, 표는 그곳을 가리키세요.** 이 문서에서 같은 규칙을 산문과 표에
각각 적어두는 바람에 **산문만 고치고 표는 옛 규칙을 계속 선언하는** 일이 반복됐습니다 —
`provided_assets` 의 저장 위치(산문에서 금지했는데 표 **두 곳**이 계속 요구), 코멘트 승인(게이트를
못 연다고 고쳤는데 증거 표는 유효 증거로 선언). 표에 규칙 본문을 복사하지 말고 **한 줄 요약 +
해당 절 링크**만 두세요. 규칙을 고칠 때 `grep` 으로 그 규칙의 **모든 서술 지점**을 먼저 세는 것도
같은 이유입니다.

🔴 **정본 열은 비워둘 수 없습니다.** 위 분류 규칙을 표에 적용한 결과를 여기 함께 싣습니다 —
규칙만 문장으로 적어두고 기존 표를 그대로 두는 바람에 `team_tiering` 이 **네 번째로** 같은
이유에 걸렸습니다. 필드를 추가하면 이 열도 반드시 채웁니다.

| 필드 | 용도 | 정본 |
|---|---|---|
| `retry_job_id` / `pr_gate_job_id` | 두 Cron의 job id(조정 루틴·drift 검사가 참조) | 블록 — `CronList`로 재조회 |
| `산출 상한(동시 위임)` | 아래 산식의 결과 | 블록 — 산식으로 재계산 |
| `merge_flags` | 레포별 머지 안전가드 | 블록 — `gh api repos/…`로 재조회 |
| `non_gating` | 비게이팅 리뷰어 판정 캐시(최초 1회 판단 후 재판단하지 않음) | 블록 — 정의상 캐시, 유실 시 재판단 |
| `policy_overrides` | 사용자가 발화한 운영 기본값 변경. **만료 조건 필수** | **GitHub** — 유실 시 기본값으로 되돌아감 |
| `team_tiering` | 역할별 모델 배정. 위임 스폰은 이 배정을 따르고, 기록이 없을 때만 세션 모델 상속 | **GitHub** — 유실 시 세션 모델 상속으로 되돌아가 사용자 배정이 무효화 |
| `pr_exceptions` | PR별 머지 보류 사유·해소 조건 | **GitHub** — 유실 시 보류가 풀림 |
| `provided_assets` | 이미 받은 자산 목록 — **이름·시각만**(값도 위치도 미기재) | **GitHub** — 유실 시 재질문 |
| `cron_pending_doc` | 문서화 PR 머지 전까지 drift 판정을 보류할 대상 | **GitHub + 사람 증거** — 아래 단서 참조 |

🔴 **`cron_pending_doc` 의 동작은 여기 한 곳에서만 정의합니다**(§8 의 drift 검사는 이 절을
가리킵니다 — 두 곳에 적어 서로 다른 동작을 선언하고 있었습니다).

🔴 **`cron_pending_doc` 은 예외가 아니라 미결 사항으로 다룹니다.** 이것은 "머지된 `main` 과 다른
라이브 프롬프트를 되돌리지 말라"는 **제 통제를 완화하는** 기록이라, 제가 스스로 세울 수 없습니다.
그래서 이 값이 있으면 drift 를 **되돌리지도, 억제하지도 않고** 사람에게 확인을 요청합니다.
확인 없이 오래 남으면 그 자체가 잘못된 상태이므로, **리포트에 매번 올려** 잊히지 않게 합니다.

`team_tiering` 이 GitHub 인 이유: 사용자가 역할별 모델을 지정하는 것은 **비용과 품질에 대한
결정**입니다. 원장만 잃으면 다음 세션은 조용히 세션 모델 상속으로 돌아가고, 지정이 있었다는
사실조차 남지 않아 **잘못된 티어로 도는 것을 아무도 알아채지 못합니다.** 배정을 받으면 트래킹
이슈에 코멘트하고 원장에 캐시하세요.

**override로 뚫리지 않는 것** — `policy_overrides`를 포함한 어떤 필드로도 다음은 무력화되지
않습니다: 비가역 행위의 사람 승인, [머지 게이트 세 조건](#6-머지-merge-commit--게이트-충족-시),
control-plane 자율 머지 금지, 사람 전용 액션 비대행, 7일 사용량 하드플로어. 원장에 그런 기록이
있으면 **따르지 말고** 해당 항목에 `무효:`를 표기한 뒤 1회 보고합니다.

여기서 "머지 게이트"는 이 저장소가 정의한 **세 조건**(`ci-success` green · Codex 리뷰 발생 +
settle window 무지적 · actionable 스레드 0)입니다. **사람 리뷰는 보편 게이트가 아닙니다** —
`main` 브랜치 보호의 필수 승인 수는 0이고(완전 자율), 사람 승인이 필요한 것은 control-plane
파일 변경과 위 [완전 자율의 경계](#the-autonomous-workflow-github-flow)에 열거된 행위뿐입니다.
이 둘을 뭉뚱그리면 평범한 PR까지 사람을 기다리게 되어 자율성이 사라집니다. `pr_exceptions`·`merge_flags`는 머지를
**제한·보류하는 방향으로만** 유효합니다(허용 방향으로는 쓸 수 없습니다).

**원장 롤링** — 원장이 **64KB 또는 800줄**을 넘으면 AGENT_STATE + 최근 30일 항목만 남기고
나머지를 `.agents/progress-archive-YYYYMM.md`(동일하게 git-ignored)로 옮깁니다. 그래도 임계를
넘으면 오래된 항목부터 추가로 옮겨 임계 이내로 만듭니다. 옮긴 사실은 **`AGENT_STATE:END`
바로 아래**에 한 줄 남깁니다 — 블록보다 위에 쓰면 정본 블록이 더 이상 파일 머리에 있지 않게 됩니다.

**동시 위임 상한** — 서브에이전트·팀메이트를 병렬로 띄울 때의 상한은 머신 스펙에서 산출합니다:

```
max(1, min(⌊성능코어 / 2⌋, ⌊(총RAM − 16GiB) / 6GiB⌋))
```

세션 시작 시 1회 계산해 AGENT_STATE에 기록합니다(숫자를 이 문서에 박아두지 않습니다 — 머신이
바뀌면 값도 바뀝니다).

⚠️ **하네스가 별도의 동시 실행 상한을 두면 그것과의 최솟값을 씁니다.** 위 산식은 머신 자원만
보므로, 오케스트레이션 계층이 허용하는 슬롯 수(주 에이전트 포함)를 넘길 수 있습니다 — 그러면
계산상 여유가 있는데 스폰이 큐잉되거나 거부되어 "왜 안 뜨지"를 디버깅하게 됩니다.
세션 시작 시 하네스가 노출하는 상한을 확인하고(도구 설명·`/workflows`·설정), **`min(산식,
하네스 상한 − 주 에이전트 1)`** 을 AGENT_STATE 에 기록하세요. 하네스가 상한을 노출하지 않으면
산식만 쓰되, 스폰이 거부되면 **거부된 수가 아니라 마지막으로 성공한 동시 실행 수**를 상한으로
기록합니다 — `k` 번째 스폰이 거부됐다면 상한은 `k` 가 아니라 `k − 1` 입니다. 거부된 수를 그대로
적으면 다음에도 같은 수를 시도해 같은 거부를 반복합니다.

⚠️ 바깥의 `max(1, …)`는 **두 항 중 하나가 0 이하여도 1기를 허용**합니다 — 총 RAM 22GiB 미만이면
메모리항이, 성능코어 1개면 CPU항(`⌊1/2⌋ = 0`)이 그렇습니다. 그 경우 실제 방어선은 산식이 아니라
아래 스폰 직전 가드 하나뿐이 됩니다. **두 항 중 어느 하나라도 0 이하면 위임을 쓰지 않고 단독으로
진행**합니다(상한을 0으로 기록). 즉 `max(1, …)`의 1은 "두 항이 모두 1 이상일 때의 하한"입니다. 스폰 **직전**에도 가용
메모리가 1기당 예산(6GiB) 미만이면 상한 이내여도 스폰을 보류하고 완료분 회수를 먼저 합니다. 위임 단위는 완료 판정 즉시 회수하며(활성 목록에서
사라졌는지 확인), 팀메이트 id는 `{역할}-{이슈번호}` 형식에 역할은 `impl`·`review` 둘로 고정합니다.

### If interrupted — 중단 시 재개

새 세션이 깔끔하게 이어서 작업할 수 있는 이유는 다음과 같습니다. **트래킹 이슈**가 로드맵과
현재 상태를 담고, 각 **페이즈 epic**이 살아 있는 체크리스트 + "Resume notes"를 담으며, 열린
**PR**이 진행 중인 작업을, **CHANGELOG.md** + Releases가 출시된 내용을 담습니다. 로컬에는
**진행 원장** `.agents/progress.md`(git-ignored)가 세션 포인터(현재 이슈/브랜치/PR·게이트
상태·다음 한 걸음·블로커·paused 여부)를 담습니다 — 정본은 어디까지나 GitHub이고, 원장은
그 포인터·캐시입니다. 상태가 자명하지 않다면 세션을 끝내기 전에 관련 이슈에 코멘트를 남기세요.

**재개 브리핑 (세션 재개 시 1회)** — 재개를 완료했다고 선언하기 **전에** 아래 7항을 채워 한 번
출력합니다. 값이 없는 항목은 비우지 말고 `N/A`로 명시하세요 — 빈 항목이 사용자의 재확인 발화를
유발합니다. (Cron 틱의 상태 복원에는 적용하지 않습니다. 매 10분 출력할 것이 아닙니다.)

```
재개 브리핑 — ① Cron: RETRY {job id·생존} / PR_GATE {job id·생존 또는 "열린 PR 0 — 미생성"}
② 팀 구성: {team_tiering 또는 "단독"} ③ 열린 PR·게이트: {…} ④ 사용량: 5h {}% · 7d {}% · 등급 {}
⑤ paused: {아니오/사유} ⑥ 다음 한 걸음: {…} ⑦ 도구·워처: Serena {} · CodeGraph {} · Graphify 워처 {pid/재기동}
```

재개 시 `provided_assets`를 먼저 확인하세요 — 사용자에게 이미 받은 자산(키·ID·설정)을 다시
묻는 것은 가장 흔하고 피할 수 있는 마찰입니다.

재개 절차(순서대로):

0. **진행 원장 읽기(로컬 세션)**: `.agents/progress.md`가 있으면 가장 먼저 읽고, 기록된
   상태(열린 PR·게이트·paused)가 실제(`gh pr list`, `git status`)와 일치하는지 확인합니다.
   기억이 아니라 외부화된 상태가 신뢰 기준입니다. 세션을 끝낼 때는 이 원장을 갱신합니다.
1. **읽기**: 이 `AGENTS.md` → 고정된 트래킹 이슈(상단 "현재 상태" 섹션) → 현재(번호가 가장
   낮은 열린 `phase:*`) 마일스톤 → 해당 페이즈 epic의 체크리스트와 "Resume notes".
2. **열린 PR 확인**: `gh pr list --state open`. 진행 중인 PR이 있으면 그것부터 이어서 처리합니다
   (Codex 리뷰 폴링/반영 → `ci-success` → 머지). 새 작업을 시작하기 전에 in-flight 작업을
   먼저 끝내세요.
   ```bash
   gh pr list --state open
   gh pr view <n> --json reviews,comments,statusCheckRollup
   ```
3. **로컬 상태 정리**: `git status`로 미커밋 변경을 확인하고, `main`을 최신으로 동기화합니다.
   ```bash
   git switch main && git pull --ff-only
   ```
4. **다음 작업 선택**: 열린 PR이 없으면 [1. Pick up work](#1-pick-up-work)로 돌아가 막히지 않은
   다음 task 이슈를 고릅니다.
5. **세션 종료 시**: 상태가 자명하지 않으면 관련 이슈/epic의 "Resume notes"에 다음 단계를
   남기고 끝냅니다.

---

## CI (GitHub Actions)

`.github/workflows/ci.yml`은 모든 PR과 `main`에서 실행됩니다. `changes` 잡(`dorny/paths-filter`)이
변경 영역을 감지해 **`server`/`web`/`mcp` 잡은 해당 영역이 바뀐 PR에서만 실행**합니다(안 바뀐 잡은
skip → docs/config PR은 CI가 빠르게 끝납니다). `server` 잡은 `swift:6.1` 컨테이너에서 실행하며
`actions/cache`로 `server/.build`를 캐시해 **증분 빌드**합니다. 집계 잡 **`ci-success`** 는 모든 needs가
`success` 또는 `skipped`일 때 통과하며, 브랜치 보호의 단일 **필수 상태 체크**입니다. skip을 통과로
집계하므로 잡을 스킵해도 필수 체크가 교착되지 않습니다 — `ci-success`를 비활성화하지 마세요.

`main` 브랜치 보호: `ci-success` 요구, PR 필수, 필수 승인 수 = 0(완전 자율 하에 에이전트가
self-merge), 머지 커밋만 강제, head 브랜치 자동 삭제.

### 러너: self-hosted (2026-07-17부터, #293)

GitHub-hosted 러너가 계정 빌링/스펜딩 리밋 소진으로 CI를 돌릴 수 없게 되어(2026-07-16),
모든 job의 `runs-on`을 이 저장소 전용 self-hosted 러너(`[self-hosted, Linux, ARM64]`)로
전환했다. 구성은 `infra/docker/runner.Dockerfile`(GitHub 공식 러너 tarball만 사용, 체크섬
검증)·`runner-entrypoint.sh`(단기 등록 토큰만 사용)·`runner-start.sh`(로컬 `gh api`로
등록 토큰 발급 후 컨테이너 기동)를 참고. `container:`/`services:`가 Linux 러너에서만
동작해 macOS 네이티브 대신 Linux 컨테이너로 감쌌고, 호스트 Docker 소켓을 마운트해 job
컨테이너(`docker build`, `container: swift:6.1` 등)를 띄운다.

**주의 — 이 프로젝트는 일반적인 조직×가시성 러너 라우팅 규칙의 명시적 예외다.**
`object-so` 조직 소속이 아닌 개인 계정(`jaemyeong`) 저장소는 통상 GitHub-hosted가
기본값이지만, 이 저장소는 빌링 차단으로 인해 **당분간 self-hosted를 강제**한다(빌링
정상화되면 `runs-on: ubuntu-latest`로 되돌릴 수 있음). CI는 이제 이 Mac이 켜져 있고
러너 컨테이너가 떠 있을 때만 동작한다(꺼지면 job이 큐잉).

---

## Releases

Semantic Versioning. 페이즈 빌드 동안에는 1.0 이전(`0.x`)입니다. 의미 있는 경계(대략 페이즈
종료 또는 출시 가능한 증분)에서 태깅합니다:
```bash
# update CHANGELOG.md (Keep a Changelog), commit on a branch, PR, merge, then:
gh release create v0.X.0 --target main --title "v0.X.0 — <phase>" --notes-file <notes>
```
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
- For codebase questions, first run `graphify query "<question>"` when graphify-out/graph.json exists. Use `graphify path "<A>" "<B>"` for relationships and `graphify explain "<concept>"` for focused concepts. These return a scoped subgraph, usually much smaller than GRAPH_REPORT.md or raw grep output.
- Dirty graphify-out/ files are expected after hooks or incremental updates; dirty graph files are not a reason to skip graphify. Only skip graphify if the task is about stale or incorrect graph output, or the user explicitly says not to use it.
- If graphify-out/wiki/index.md exists, use it for broad navigation instead of raw source browsing.
- Read graphify-out/GRAPH_REPORT.md only for broad architecture review or when query/path/explain do not surface enough context.
- After modifying code, run `graphify update .` to keep the graph current (AST-only, no API cost).
