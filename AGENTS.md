# AGENTS.md — Swift Registry 실행 런북

작업 방식의 정본이다. 새 세션은 이 문서와 `CLAUDE.md`, 활성 `intent/` 문서, GitHub 트래킹 이슈
#1(Roadmap & Tracking), 현재 마일스톤·열린 PR을 읽는다. 진행 원장 `.agent/progress.md`는 캐시이며
GitHub와 머지 기록이 우선한다. 과거 `.agents/`는 읽기 전용이다.

## Product

Swift Registry는 SwiftPM 호환 레지스트리와 엔터프라이즈 패키지 공급망 플랫폼이다.
약속: “Build Swift packages without slow Git clones or direct GitHub access.”

| 호스트 | 용도 |
|---|---|
| `swiftregistry.io` | 정본 공개 마케팅·문서·상태 사이트 |
| `app.swiftregistry.io` | 인증된 SaaS 대시보드 |
| `registry.swiftregistry.io` | SwiftPM 레지스트리 API. 대시보드 라우트 금지 |
| `www.swiftregistry.io`, `swiftregistry.net`, `www.swiftregistry.net` | 정본으로 301 redirect |

Cloud, Enterprise Cloud, Enterprise Server를 지원한다. 현재 배포·DNS·인증·브랜치 보호 상태는
기억이나 이 문서의 과거 수치로 추정하지 않고 작업 시 조회한다.

## 패키지와 도구

- `server/`: Swift 6. `RegistryCore`는 도메인·검증·설정·아카이브, `RegistryAPI`는 Vapor HTTP,
  `RegistryWorker`는 비동기 작업, `RegistryCLI`는 `swiftregistry` CLI다.
- `web/`: Next.js App Router·TypeScript·Tailwind UI. 도메인 로직을 복제하지 않고 API를 호출한다.
- `mcp/`: TypeScript 에이전트 도구. API 호출 또는 CLI 로직을 공유한다.
- `agent-skills/`, `contracts/`, `infra/`, `docs/`, `scripts/`: 스킬·계약·배포·문서·운영 스크립트.
- Serena 매뉴얼을 확인하고 프로젝트를 활성화한다. 코드 탐색·편집은 심볼 도구를 우선한다.
- `.codegraph/`가 있으면 코드 위치·호출·영향 탐색에 CodeGraph를 먼저 사용한다. stale 경고를 확인한다.
- `graphify-out/graph.json`이 있으면 코드 질문의 첫 검색·소스 읽기 전에 `graphify query`를 사용한다.
  관계는 `path`·`explain`으로 좁힌다. 그래프는 실행 검증을 대신하지 않는다.
- 변경 후 `graphify update .`로 로컬 인덱스를 갱신한다. `.codegraph/`, `graphify-out/`,
  `.design-reference/`, `.agent/`, 시크릿·인증서·`.env`는 커밋하지 않는다.
- 설치·인증을 가정하지 않는다. 실제 사용 도구와 버전을 확인한다. 전역 도구 설정은 바꾸지 않는다.
- 필요한 object-harness 플러그인이 있으면 사용한다. 없으면 이 런북과 활성 명세로 진행하며 없는 스킬을
  필수 실행 단계로 배정하지 않는다.

## 1. 착수와 자율 판단

- 2026-12-17 사용자 결정으로 Codex gpt-6.3-astra/medium은 구현, Claude Opus는 오케스트레이션·검증·git, Claude Fable은 문서·대조를 맡는다.
- 실행 전에 `get_goal`을 호출한다. 같은 활성 goal은 재사용하고, 없으면 사용자 확정 목표로
  `create_goal`을 호출한다. 요청하지 않은 token budget이나 다른 goal을 임의 설정하지 않는다.
  2026-12-17 s17과 2026-12-23 s18 실행은 사용자 결정으로 goal 없이 진행한다.
- 2026-10-27 채팅 위임의 현재 goal 범위에서는 필요한 구현·문구·CI·추가 감사·control-plane·머지·릴리스·
  배포 결정을 에이전트가 내리고 종료 시 보고한다. 사용자 질문·12시간 대기·추가 승인 대기를 두지 않는다(그 goal에 한정하며 2026-11-01에 해제됨).
  이 위임은 현재 goal에 한정하며 전역 지침이나 다른 프로젝트의 권한으로 확대하지 않는다.
- 판단과 근거·영향·되돌릴 방법을 해당 GitHub 이슈·PR에 기록한다. 채팅 위임을 대신 기록한 경우
  “에이전트가 채팅 위임을 대신 기록함(미인증)”이라고 명시한다. 에이전트 기록을 사람의 formal approval로
  가장하거나 원문에 섞인 자격 증명을 복사하지 않는다.
- 실제 권한·자격 증명·사업자 정보·사람만 가능한 확인은 만들어내지 않는다. 가용한 해결 경로를 조사하고
  독립 작업을 끝낸 뒤 실제 차단 조건을 보고한다. 미검증을 완료로 표시하지 않는다.
- 비용 금지·러너 배정 범위·모델·사용자 변경 보존·자원 회수는 자율 판단으로 완화하지 않는다.
- 명시적인 작업 중지 지시가 있으면 재개 지시 전까지 읽기·보고만 한다.

## 2. 작업 선택과 보존

- 활성 계획 체크리스트의 첫 실행 가능한 항목을 선택한다. 현재 우선순위는 `docs/s18-closeout/plan.md`의
  1~7단계다(2026-12-23 결정). s15 계획은 s17로 대체됐다. s0~s14는 완료.
  r1~r7은 완료 또는 s 문서로 이관됐다. 코드 리뷰 게이트는 생략하고 6절 승급 조건은 그대로 지킨다.
- 체크리스트가 GitHub보다 오래됐으면 실제 머지·수용 근거로 정정한다. 막힌 선행 작업은 해결을 시도하면서
  독립적인 다음 작업을 진행한다. 기준 삭제나 이연으로 완료를 만들지 않는다.
- 먼저 `git status --short --branch`, `git branch -vv`, `git worktree list`, `git stash list`를 확인한다.
  기존 사용자 변경과 로컬 전용 커밋을 보존하고 별도 작업에 섞지 않는다. 미병합 브랜치를 삭제하지 않는다. 예외: patch-id나 내용 대조로
  develop에 대체되었음을 확인하고 `브랜치 | SHA | 근거`를 원장에 기록한 브랜치는 삭제할 수 있다(2026-11-04 결정).
- 단일 프로젝트 루트를 사용한다. 강제 전환·stash·reset·restore·추가 체크아웃으로 충돌을 우회하지 않는다.
- 기존 열린 PR의 내용은 `docs/r4-web`, `docs/r5-enterprise`의 원장에 따라 develop에 다시 적용한다. 다른 세션의 최근 작업을 덮어쓰지 않는다.

## 3. 브랜치·구현

- 검증한 최신 `origin/develop`에서 `feature/<slug>` 브랜치를 만든다. dirty 상태에서 무조건 pull하지 않는다.
- 의미 있는 변경은 실패 검증 → 최소 수정 → 관련 검증 순서로 진행한다. 테스트 0건·설정 조회만으로
  실행 성공을 주장하지 않는다. 불필요한 추상화·의존성·기능을 추가하지 않는다.
- 필요한 hunk만 stage하고 사용자 변경·시크릿·로컬 도구 파일 혼입을 확인한다.
- Conventional Commit `type(scope): subject`와 이슈 참조를 사용한다. control-plane 변경은 제품 코드와 다른 커밋으로 분리한다.

## 4. 검증

모든 명령은 저장소 루트 기준이다. `make build/test/lint`의 설치 fallback·검사 skip은 검증으로 세지 않는다.

| 영역 | 필수 명령 |
|---|---|
| 서버 | `swift build --package-path server --build-tests` → `swift test --package-path server` → `swiftformat --lint server` |
| 웹 | `pnpm --dir web install --frozen-lockfile --ignore-scripts` → `pnpm --dir web run lint` → `pnpm --dir web run test` → `pnpm --dir web run build` |
| 웹 E2E | `pnpm --dir web run e2e:install` → `pnpm --dir web run e2e` |
| OpenAPI | `pnpm --dir web run gen:api` 후 생성 타입의 변경·계약 일치 확인 |
| MCP | frozen install → `pnpm --dir mcp run build` → `pnpm --dir mcp run test` |
| CI·운영 | `PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s scripts/tests -v` (PyYAML 필요) |

- 실행·발견·실패·skip 수와 종료 코드를 기록한다. 필수 테스트 0건, 예상 밖 전체 skip은 미검증이다.
- DB·S3·Redis 관련 변경은 테스트 전용 환경에서 해당 통합 플래그를 켜고 실제 실행을 확인한다.
  DB 통합 테스트는 스키마를 지우거나 되돌릴 수 있다. 운영·보존할 로컬 DB를 대상으로 실행하지 않는다.
- 로컬 의존성 실행은 자격 증명이 없는 일회용 환경에서 수행한다. GitHub 공유 자체 러너 CI와 구분한다.
- Linux Swift 6.1과 package tools-version 호환성을 유지한다. macOS 결과로 Linux 검증을 대신하지 않는다.
- timeout·retry·기대값을 통과 목적으로 완화하지 않는다. CI 큐 30분 후 진단·수정, 추가 30분 후 독립 작업을
  진행한다. 동일 원인·입력의 무변경 재실행은 최대 1회다. 폴링은 한 번에 최대 60초다.

## 5. 통합

**전환 규칙:** 이 절과 6절은 #532의 발효 SHA가 #1에 기록된 때부터 적용한다. 발효 전 전환 작업의 게이트는 해당 SHA의 `ci-success` 성공이다(`docs/r1-develop-workflow/spec.md`). 2026-11-01 사용자 결정으로 PR, Codex 리뷰, 스레드 게이트를 쓰지 않는다. 리뷰 없이 운영에 갈 수 있다는 위험을 알고 내린 결정이다.

- feature 브랜치를 develop에 머지하고 push한다. 강제 push하지 않는다.
- 추가 리뷰는 필요할 때 SHA, 범위, 지적 수를 기록해 수행한다. 게이트는 아니다.

## 6. 승급

develop → main 승급 전에 사용자에게 묻고, 다음을 모두 확인한 뒤 승급 스크립트로 fast-forward한다.

1. 대상 SHA의 develop push에서 이름이 정확히 `ci-success`인 체크가 success다. 없음은 통과가 아니다.
2. 변경 필터가 요구한 job이 모두 실행되어 success다. 요구된 job의 skipped와 누락은 실패다.
3. 원격 develop과 main을 재조회해 검증한 SHA와 같다. 다르면 중단한다.

`--admin`, squash, rebase, 강제 push를 사용하지 않는다. GitHub 보호가 없어도 이 검사를 생략하지 않는다.
승급 뒤 그 SHA의 main push `ci-success`를 확인한다. 태그와 배포는 이 성공 뒤에만 한다.

## CI — 조직 공용 자체 러너만 사용

CI·릴리스는 `runs-on.group: Default`와 job별 라벨을 함께 지정해 `object-so`의 기존 조직 공용 러너에서 실행한다.
Swift Registry 전용 그룹, 별도 러너 등록, 공용 러너 이동은 실행·승급 조건에 넣지 않는다.
대상 실행의 그룹과 러너는 GitHub Actions job 메타데이터로 확인한다. 대기 중이면 [러너 배정 진단](docs/operations/pipeline-tiers.md#러너)을 따른다.
재사용 릴리스 job은 이 저장소의 태그 호출에만 배정한다.
에이전트의 공용 러너 관리 범위는 읽기 전용이다. 그룹·등록·라벨·접근 정책·호스트·계정·서비스·Docker 실행 환경을 변경하지 않는다.
운영 Docker 격리 작업은 배포 계획에서 제외한다. 배포 도구의 공유 데몬 검사에서 중단되면 실제 결과를 #1에 기록한다.

| 풀 | job | 실제 러너 |
|---|---|---|
| `[self-hosted, Linux, X64, pr-ci]` | changes·server·web·Caddy·취약점 스캔·Docker 빌드·릴리스 이미지 빌드 | sachiel·tabris |
| `[self-hosted, Linux, X64, light-ci]` | 2 CPU·2GB 상한의 lint·mcp | sachiel·tabris |
| `[self-hosted, ARM64]` | ci-success·릴리스 메타데이터 | shamshel·Mac mini |

- Mac mini는 위 ARM64 메타데이터 작업에만 배정한다. GitHub 호스팅 러너·유료 fallback·Actions 원격 캐시·아티팩트는 사용하지 않는다.
- 2026-10-27 측정에서 shamshel RAM은 1GB 미만, lilith 디스크 여유는 약 8GB였다. 두 호스트에 무거운 빌드를
  배정하지 않는다. 이 수치는 고정 가용량이 아니므로 재측정한다. 변경 필터로 불필요한 job을 줄인다.
- 서버 테스트 빌드는 `scripts/server-signed-tls.py`의 `--jobs 2`를 유지한다. 테스트 타깃의 컴파일 프로세스 하나가 2GB를 넘게 써서,
  4개를 함께 돌리면 job 컨테이너의 6GB 한도를 넘어 signal 9로 끝난다(2026-12-23 두 러너의 커널 기록, #602).
- job마다 명시적 timeout을 둔다. 공유 호스트·컨테이너·작업 디렉터리·도구 캐시는 완전 격리 경계가 아니다.
  checkout 자격 증명을 남기지 않고 최소 권한을 사용한다. 의존성 검증에 운영 시크릿·볼륨을 주지 않는다.
- 공개 여부와 fork 설정은 GitHub에서 확인한다. 외부 fork PR의 워크플로 실행은 승인하지 않으며
  워크플로에서도 자체 러너 job 배정 전에 제외한다. 차단용 job에도 자체 러너를 할당하지 않는다.
  저장소 공개 범위·협업자·Actions 정책을 변경할 때는 공용 그룹의 실행 경계를 다시 확인한다.
- action은 commit SHA, 컨테이너는 digest로 고정한다. changes는 네이티브 Git이 있는 X64에서 고정 checkout·paths-filter를 수행한다.
  changes와 ARM64 메타데이터 job은 고정 action·인라인 단계만 사용하며 PR 저장소 스크립트·의존성·Docker를 실행하지 않는다. 릴리스 입력에 PR 산출물·공유
  캐시를 사용하지 않는다. 워크플로를 바꿀 수 있는 쓰기 주체를 제한한다. 외부 fork 승인 정책과 워크플로 조건은
  배정 통제이며, 공용 러너에서 실행된 코드를 격리하는 보안 경계는 별도로 확인한다.
- GHCR MinIO 미러는 운영 복구 의존성이다. 무료 정책을 재확인하며 임의 삭제하지 않는다. 다른 저장소는 건드리지 않는다.

## 실행 리소스 회수

- 단계 시작 전에 기존 리소스와 새 소유 식별자를 구분한다. 컨테이너·볼륨·네트워크·테스트 데이터·임시 인증서·
  파일·이미지·캐시를 실행별로 관리한다. 소스·PR·필수 근거·상시 CI 설정은 결과물이다.
- 실패·취소에도 정리하고 다음 실행에서 중단된 작업의 잔여 목록을 먼저 대조한다. 증거 기록 후 삭제하고
  재조회로 부재를 확인한다. 정리 실패가 남으면 단계를 완료로 표시하지 않는다.
- Simulator·AVD는 필요할 때 새로 생성하고 단계 종료 시 기기 자체·데이터·스냅샷을 삭제한다.
  기기 매트릭스는 재사용 가이드이며 모든 서버·웹 작업에서 기기 전체를 테스트하라는 뜻이 아니다.
- 기존 사용자·운영·다른 프로젝트 리소스, 공용 SDK·런타임은 삭제하지 않는다. 전역 prune을 사용하지 않는다.

## Releases·배포·종료

- 의미 있는 묶음 종료 시 `CHANGELOG.md`를 갱신한다. 1.0 전은 SemVer `0.x`, 버전은 실제 릴리스 순서로 정한다.
- 태그할 SHA가 최신 `origin/main`과 같고 그 SHA의 **main push** 실행에서 `ci-success`가 성공했는지 확인한다.
  PR 실행의 성공을 대신 쓰지 않는다. 태그 push가 자체 러너 `release.yml`을 실행해 GitHub Release를 만든다.
  `gh release create`로 검증을 우회하지 않는다.
- 배포·rollback은 `docs/operations/pipeline-tiers.md`와 `scripts/deploy-prod.sh`를 따른다. 태그·배포·스모크·
  복구 실증은 별도 증거다. 원래 운영 데이터·백업·개인키 삭제는 임시 리소스 회수가 아니다.
- 각 단계 종료 시 연결 이슈·PR·epic 체크리스트를 증거와 맞추고 불필요한 중복·대체된 항목은 사유를 적어 정리한다.
  수용 기준이 남은 이슈·미해결 PR은 닫지 않는다. 이슈 닫힘 자체를 수용 기준 충족으로 역추론하지 않는다.
- 각 단계 종료 시 로컬·원격 브랜치를 대조한다. head가 develop에 포함됐는지
  확인한 뒤 완료한 작업 브랜치만 삭제하고 원격 추적 ref를 prune한다. 먼저 안전한 기준 브랜치로 이동한다.
  dirty 변경·미푸시 커밋·다른 세션의 진행 중 브랜치·main은 보존하고 남기는 이유를 기록한다.
- 이슈·마일스톤은 수용 기준과 증거가 모두 있을 때 닫는다. 마지막에 열린 이슈·PR·보안 경고·미릴리스 변경·
  사용자 변경·미회수 자원을 전수 대조한다. 전체 기준을 충족했을 때만 goal을 완료한다.
- 결정·이유·영향·검증·되돌릴 방법과 실제 외부 차단을 종료 보고에 포함한다. 주소·시크릿은 기록하지 않는다.

## 보안·control-plane·디자인

- 입력·URL·아카이브 검증, SSRF·Zip Slip·zip-bomb·path traversal 방어, 불변 아티팩트와 토큰 해시를 유지한다.
  `SECURITY.md`를 따른다. 비밀번호·개인키·토큰은 코드·로그·이슈·명령 인자에 노출하지 않는다.
- control-plane은 `.github/workflows/**`, 지침·훅·스킬(`AGENTS.md`, `CLAUDE.md`, `.claude/**`, `agent-skills/**`),
  `.serena/project.yml`, `.envrc`, `.github/CODEOWNERS`, Dependabot·PR 템플릿, 운영 스크립트·compose·Caddy,
  `docs/operations/**`, `intent/**`와 같은 역할의 파일이다. 제품 코드와 다른 커밋으로 분리한다.
- 저장소 밖의 전역 에이전트 설정·지침·훅·스킬·MCP 설정은 쓰지 않는다. 프로젝트 밖 메모리를 정본으로 삼지 않는다.
- 디자인은 `.design-reference/`의 Claude Design/Object DS 핸드오프와 해당 이슈가 정본이다. 내보낸 원본(`design/claude-design/`)도
  gitignore이며 커밋하지 않고 sha256만 원장에 남긴다(#223).
- 결제·해지 동작을 바꾸면 `web/content/legal/refund.ko.md` 문구도 같은 작업에서 맞춘다(2026-11-04 s11).
- `JobScheduler.run`은 job의 `run` 전체를 한 트랜잭션으로 실행한다. 외부 호출은 `run`에서 하지 않고 커밋 뒤 `afterRun`에서
  별도 트랜잭션으로 한다(2026-11-04 s12, `BillingRenewalJob`).
- 웹에 표를 추가하면 390 폭 캡처를 직접 열어 열 간격을 확인한다(2026-11-04 s13, 열이 붙는 문제를 캡처로만 발견).
- 디자인 대조에서 시안의 예시 수치·기능(보안 등급 등) 차이는 결함으로 세지 않고, 레이아웃 파손만 결함으로 본다(2026-11-04 s10).
- Codex 샌드박스는 GitHub API에 닿지 못할 수 있다. 위임 결과에 "근거 없음"이 있으면 Claude가 이슈 코멘트를 직접 읽고 판정한다(2026-11-04 s14). Pretendard Std,
  다크 기본·라이트 토글, accent `#F05138`/`#FF6A4D`, ko/en/ja, 접근성을 유지한다. 지원 없는 수치·기능을 꾸미지 않는다.

## graphify

This project has a knowledge graph at graphify-out/ with god nodes, community structure, and cross-file relationships.

When the user types `/graphify`, use the installed graphify skill or instructions before doing anything else.

Rules:
- When graphify-out/graph.json exists, run `graphify query "<question>"` before your first grep, search or source-file read for a codebase question, and put this rule in every subagent prompt that explores code. Read raw files only for lines the graph or an earlier read already located. Use `graphify path "<A>" "<B>"` for relationships and `graphify explain "<concept>"` for focused concepts. When the answer is under a Markdown heading, `graphify section "<heading>"` prints that section's text, so the .md need not be opened. These return a scoped subgraph, usually much smaller than GRAPH_REPORT.md or raw grep output.
- Dirty graphify-out/ files are expected after hooks or incremental updates; dirty graph files are not a reason to skip graphify. Only skip graphify if the task is about stale or incorrect graph output, or the user explicitly says not to use it.
- If graphify-out/wiki/index.md exists, use it for broad navigation instead of raw source browsing.
- Read graphify-out/GRAPH_REPORT.md only for broad architecture review or when query/path/explain do not surface enough context.
- After modifying code, run `graphify update .` to keep the graph current (AST-only, no API cost).
- A committed graphify-out/graph.json is rewritten whole on every build, so a large diff to it in a pull request is expected. Do not flag it as churn or suggest skipping the graph rebuild or its hooks.
