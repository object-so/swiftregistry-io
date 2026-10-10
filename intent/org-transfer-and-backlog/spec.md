# 조직 이전과 백로그 전체 해소 — spec

이후 모든 단계에서 이 문서가 정본입니다. 계약서·계획·리뷰 의견이 이 문서와 어긋나면 이 문서가 이깁니다.
이 문서가 틀렸다고 판단되면 고치지 말고 기록한 뒤 소유자에게 묻습니다.

## 1. 결정 (2026-10-09, 소유자)

| # | 결정 | 근거·비고 |
|---|---|---|
| D1 | 저장소를 `object-so` 조직으로 전송한다. 이것이 최우선이다. 전송은 소유자가 직접 실행한다 | 2026-07-26 결정의 재확인 |
| D2 | 로컬(개인 Mac)에 러너를 만들지 않는다 | 개인 장비 의존 제거 |
| D3 | 작업 방식은 research → sdlc → autopilot → goal 이다 | `AGENTS.md`의 크론 2개 방식을 대체 |
| D4 | ~~CI는 X64 조직 러너 전체에 배정한다(lilith 포함). `runs-on: [self-hosted, Linux, X64]`~~ **D21로 대체(2026-10-10)** | 러너 설정 변경 없음. 위험은 §4.4 |
| D5 | 2026-10-09 기준 열린 이슈 75건과 PR 10건 전부를 하나의 목표로 진행한다 | 사람 입력이 필요한 항목은 «사용자 조치 대기»로 남긴다 |
| D6 | CI의 Dependabot 가드를 풀어 Dependabot PR도 CI를 실행한다 | #312의 정책 결정. 위험은 §4.4 |
| D7 | `AGENTS.md`의 작업 절차 부분을 최신 지침으로 교체한다 | §6 |
| D8 | CI 복구 뒤 첫 작업은 보안 갱신과 프로덕션 재배포다 | |
| D9 | 자율 진행은 CI 복구 뒤에 재개한다 | autopilot → `/goal` |
| D10 | PR #327은 Codex 지적을 반영한 뒤 승인을 요청한다 | |
| D11 | Phase 13은 백업(#116, 사본은 S3)과 런북(#117)만 남기고 닫는다 | 온프렘 단독 배포가 실증됨. S3 버킷 생성은 실행 시 따로 승인 |
| D12 | 기능 순서: 백업 → Phase 8 → 9 → 10 → 11 → 14 → 15 → 웹 백로그 → 12 | 결제사 키가 필요한 12를 마지막에 |
| D13 | 백엔드가 정의되지 않은 화면(#233, #289, #237 일부)은 에이전트가 설계를 정해 구현한다 | 가격·법무 문구는 여전히 사람 입력 |
| D14 | 공개 웹의 GitHub 저장소 링크 3곳을 제거한다 | 비공개 저장소라 방문자에게 404 |
| D15 | 게이트를 통과한 PR은 전부 자율 머지한다(control-plane PR과 Dependabot PR 포함) | 게이트 조건은 §2의 3번 그대로. 게이트를 면제하는 것이 아니다 |
| D16 | Claude 주간 사용량 상한은 100%다 | |
| D17 | 프로덕션 재배포는 보안 갱신 뒤, 시크릿 파일 전환 뒤, 그리고 묶음이 끝날 때마다 자율로 한다 | 매번 스모크. 실패하면 이전 커밋으로 되돌리고 보고. 볼륨은 건드리지 않는다 |
| D18 | `plan.md`에 적힌 저장소 설정 변경·러너 등록 해제·브랜치와 stash 삭제·미커밋 변경 폐기·이슈 닫기는 일괄 승인한다 | S3 버킷과 IAM 생성은 이 범위 밖이며 실행 직전에 따로 승인받는다. 계획에 없는 설정 변경·삭제는 그때 묻는다 |
| D19 | 묶음이 끝날 때마다 자율로 프리릴리스한다 | 이전·복구 묶음 뒤 v0.9.0, 이후 페이즈마다 다음 0.x. `CHANGELOG.md`를 함께 갱신한다 |
| D20 | (2026-10-10) MinIO·mc의 고정 이미지를 조직의 GHCR 비공개 패키지로 미러하고 CI가 그 미러를 쓴다 | 상류가 배포를 중단했다. 프로덕션 호스트에 남아 있던 이미지를 올렸다 |
| D21 | (2026-10-10) **CI를 프로덕션 호스트에서 돌리지 않는다.** CI는 `pr-ci` 라벨의 러너(sachiel, tabris)에서만 돌고, 릴리스는 PR 코드가 돌지 않는 러너에 고정한다. tabris의 러너 그룹에 이 저장소를 추가한다 | **D4를 대체한다.** D4의 전제(tabris 사용 가능)가 틀렸고, 보안 리뷰가 같은 위험을 세 번 지적했다. D6(Dependabot PR도 CI 실행)은 유지한다 |

이전 결정 가운데 유지되는 것: 조직 요금제는 Free 유지(2026-07-26), 결제사는 TossPayments(2026-07-16),
`main` → PR 브랜치 최신화는 merge(rebase 금지), 러너를 조직 수준으로 새로 등록하지 않음.

**소유자에게 묻지 않고 기본값으로 정한 것**(검토 때 바꿀 수 있습니다):

- 배포 티어는 `main` 단일(GitHub Flow)로 유지하고 `develop`을 만들지 않습니다. 프로덕션이 하나이고 배포가
  온프렘 수동 실행이기 때문입니다. `docs/operations/pipeline-tiers.md`에 이 계약을 적습니다.
- 서버 코드가 읽지 않는 `JWT_SIGNING_SECRET`·`SESSION_SECRET`은 compose 주입을 제거합니다(#320). 쓰이지
  않는 시크릿을 컨테이너에 노출할 이유가 없고, 필요해지면 그때 `*_FILE` 규약으로 다시 넣습니다.
- `.gitattributes`의 미커밋 한 줄(`graphify-out/graph.json merge=graphify`)은 버립니다. 대상 파일이
  git-ignored라 효력이 없습니다. `.opencode/`는 `.gitignore`에 넣습니다.

## 2. 공통 원칙

개별 절에 적히지 않은 경로도 이 원칙으로 판정합니다.

1. **푸시 순서**: 전송 완료 전에는 어떤 브랜치도 푸시하지 않는다. 전송 뒤 첫 푸시는 C-1(라벨 전환)이다.
   C-1이 `main`에 들어가기 전에는 다른 브랜치를 푸시하지 않는다.
2. **PR 하나에 검증 가능한 변화 하나.** control-plane 파일(§7)을 건드리는 변경은 코드 PR과 섞지 않는다.
3. **머지**: `gh pr merge <번호> --merge --delete-branch`. 게이트는 `object-harness:pr-gate` 판정
   (체크 실패 0·진행 0, 미해결 스레드 0, Codex가 읽은 커밋이 현재 head, 지적 0건).
   브랜치 보호가 없으므로 이 판정이 유일한 방어선이다. `--admin` 우회를 쓰지 않는다.
4. **CodeRabbit·Copilot 등 다른 봇의 리뷰는 게이트 조건이 아니다.**
5. **설정을 바꾸는 `gh api` 쓰기, 러너 변경, 클라우드 리소스 생성, 배포, 태그는 소유자 승인 범위 안에서만 한다.**
   읽기는 자율이다.
6. **검증은 실행이다.** 설정값을 읽은 것은 검증이 아니다. 판정은 종료 코드가 아니라 기대한 출력의 출현으로 한다.
   필터 결과가 0건이면 필터 없이 센 값과 대조한다.
7. **시크릿을 로그·이슈·PR·문서에 적지 않는다.** 호스트 주소와 내부 경로도 이슈·PR에 적지 않는다.
8. **이슈를 닫을 때는 근거를 코멘트로 남긴다**: 닫는 PR 번호, 또는 «계획 없음»의 사유와 이 문서의 결정 번호.
9. **사람 입력이 없어 못 끝내는 항목은 멈추지 않고 건너뛴다.** 원장 `waiting`과 해당 이슈 코멘트에 무엇이
   필요한지 적는다.

## 3. 저장소 전송 (#302, #306, #307)

### 3.1 사실

- 규칙(GitHub 문서, 2026-10-09 확인): "…had more than 100 clones or more than 100 uses of GitHub Actions in the
  week prior to the transfer, GitHub permanently retires the owner name and repository name combination".
  출처: https://docs.github.com/en/repositories/creating-and-managing-repositories/transferring-a-repository
- 실측(2026-10-09): 최근 7일 Actions 실행 9건, 최근 14일 클론 13건. «uses»를 실행 횟수로 해석했다.
- 함께 옮겨진다: 이슈, PR, 위키, 스타, 릴리스, 웹훅, 시크릿, 배포 키. 옛 주소는 새 주소로 리다이렉트된다.
- 옮길 자산(실측): 시크릿 0, 변수 0, Dependabot 시크릿 0, 웹훅 0, 배포 키 0, 포크 0, Pages 없음,
  environment 1개(`copilot`).
- 무료 조직의 비공개 저장소는 브랜치 보호를 쓸 수 없다(같은 문서: "will lose access to features like protected
  branches"). 전송 뒤에는 보호 설정 조회도 403이므로 백업은 이미 받아 두었다
  (`.agents/migration-protection-main.json`, git-ignored).
- 조직 기본값(실측): `default_workflow_permissions=write`, `can_approve_pull_request_reviews=true`.
  현재 저장소는 `read`/`false`.
- 조직에 전체 저장소 대상으로 설치된 앱(실측): chatgpt-codex-connector, coderabbitai, claude,
  claude-design-import, sentry, linear, gitinerary, xcode-cloud.
- `object-so/swiftregistry-io`는 404다(이름 충돌 없음).

### 3.2 절차

1. **직전 재측정**: Actions 실행 수(전송 시각 −7일 이후)와 클론 수를 다시 잰다. 둘 중 하나라도 100 이상이면
   전송하지 않고 보고한다. 이름 충돌(404)과 열린 PR의 번호·head SHA를 #302에 코멘트로 남긴다.
2. **전송(소유자)**: Settings → Danger Zone → Transfer ownership → `object-so`.
   완료 판정은 `gh api repos/object-so/swiftregistry-io`가 200.
3. **원격 갱신**: `git remote set-url origin https://github.com/object-so/swiftregistry-io.git`.
   프로덕션 호스트의 체크아웃도 같은 주소로 바꾼다(재배포 단계에서).
4. **저장소 설정 확인·복원**(쓰기는 승인 범위 안에서):
   - 워크플로 권한이 `read`/`false`인지 조회하고, 조직 기본값으로 바뀌었으면 되돌린다.
   - `allow_forking=false`로 설정한다(조직 소유 비공개 저장소에서만 가능).
   - 비공개 저장소의 fork PR 워크플로 설정 4개 값이 모두 false인지 확인한다.
5. **옛 러너 등록 해제**: 저장소 수준 러너 목록을 조회해 `swiftregistry-runner-1`이 남아 있으면 삭제한다.
   판정은 `runners`가 빈 배열.
6. **앱 확인**: 첫 PR(C-1)에서 Codex 자동 리뷰가 붙는지 본다. 붙지 않으면 `pr-gate`의 저장소 접근 확인 절차를 따른다.

### 3.3 경계 조건

- 전송 요청이 조직 정책으로 거부되면 중단하고 보고한다. 옛 위치에 새 저장소나 포크를 만들지 않는다
  (리다이렉트가 영구히 깨진다).
- 전송 뒤 워크플로 권한 조회가 실패하면 «유지됨»으로 읽지 않는다. 조회가 성공할 때까지 C-1을 푸시하지 않는다.
- 러너 삭제가 `422 currently running a job`이면 idle을 기다린다. 오프라인 러너라 발생 가능성은 낮다.

## 4. CI를 조직 러너로 (#308, #309, #310, #311, #312, #313, #292)

### 4.1 러너 사실 (2026-10-09 실측)

| 러너 | 라벨 | 사양 | Docker | 비고 |
|---|---|---|---|---|
| lilith | self-hosted, Linux, X64, lilith, ci, docker | X64 | 사용 가능 | 프로덕션 호스트 |
| sachiel | self-hosted, Linux, X64, sachiel | 4코어, 15GB | 사용 가능 | 다른 프로젝트의 컨테이너 6개 실행 중 |
| tabris | self-hosted, Linux, X64, tabris, ci | 8코어, 15GB | 사용 가능 | 실행 중인 컨테이너 없음. **정정(2026-10-09 실측)**: 다른 저장소 전용 러너 그룹이라 이 저장소에 배정되지 않는다 — `plan.md` «실행 중 드러난 사실» |
| shamshel | self-hosted, ARM64, Linux, shamshel | Raspberry Pi 3B+, 894MB | 러너 사용자가 docker 그룹 밖 | **현재 `runs-on`과 일치하지만 쓸 수 없다** |

러너 그룹 `Default`는 전체 저장소에 열려 있어 전송 즉시 위 러너를 쓸 수 있다. **정정(2026-10-09 실측)**: `Default` 그룹의 X64 러너는 sachiel과 lilith 두 대다.

### 4.2 PR C-1 — 라벨 전환

- `ci.yml`의 7개 job과 `release.yml`의 1개 job에서 `runs-on: [self-hosted, Linux, ARM64]`를
  `[self-hosted, Linux, X64]`로 바꾼다. 치환 건수는 8이어야 한다(다르면 실패로 본다).
- 머리말 주석의 러너 서술을 사실에 맞게 고친다.
- `ci.yml`이 바뀌면 paths-filter가 `server`·`web`·`mcp`·`docker-build`를 강제로 실행한다. 따라서 이 PR의 CI가
  #304의 잔여 검증이다. 합격 조건: `server` job이 success(`container: swift:6.1`과 `services: postgres` 기동),
  `web` job이 success(Playwright), 각 job의 `runner_name`이 X64 러너.
- `web` job이 러너에 없는 시스템 라이브러리 때문에 실패하면, 러너에 설치(소유자 승인 필요)하는 대신
  job을 Playwright 공식 컨테이너에서 돌리도록 바꾸는 쪽을 먼저 시도한다.

### 4.3 PR C-2 — Dependabot 가드 해제 (D6)

- 모든 job의 `if:`에서 `&& github.event.pull_request.user.login != 'dependabot[bot]'`를 뺀다.
- `ci-success`의 명시적 차단 스텝 조건에서 `|| github.event.pull_request.user.login == 'dependabot[bot]'`를 뺀다.
- **fork 가드는 유지한다**(`head.repo.full_name == github.repository`). fork PR은 계속 실행하지 않고
  `ci-success`가 명시적으로 실패한다.
- 머리말 주석을 새 정책으로 고친다.
- Dependabot이 일으킨 `pull_request` 실행은 시크릿을 받지 못하고 토큰이 읽기 전용이다. 이 저장소에는 시크릿이
  0개이고 권한이 `contents: read`라 CI 동작에는 영향이 없을 것으로 추정한다. 첫 Dependabot 재실행에서 확인한다.

### 4.4 받아들인 위험 (D4 + D6)

**2026-10-10 변경(D21)**: 아래의 «프로덕션 호스트의 Docker 데몬에 접근할 수 있는 러너에서 실행»은 더 이상 받아들인
위험이 아니다. CI는 프로덕션 호스트가 아닌 러너에서만 돈다. 남은 위험은 «리뷰 전의 의존성 코드가 CI 러너에서
실행되고, 그 러너들이 ephemeral이 아니다»이다. 아래 원문은 결정의 경위로 남긴다.

두 결정이 겹치면 **리뷰를 거치지 않은 의존성 코드가 프로덕션 호스트의 Docker 데몬에 접근할 수 있는 러너에서
실행**될 수 있다. 소유자가 받아들인 위험이다. 결정 범위 안에서 다음만 한다.

- **PR C-2b**: 서드파티 action을 커밋 SHA로 고정한다(#311 3번). 대상: `dorny/paths-filter`, `pnpm/action-setup`,
  `softprops/action-gh-release`와 `actions/*`. 같은 PR에서 `docker-build`가 만든 `*:ci-verify` 이미지를 job 끝에서
  지운다(#310 MINOR 4번, `if: always()`). 프로덕션 이미지 태그 `*:prod`와 이름이 겹치지 않는지 확인하고,
  빌드 캐시 전체를 비우는 명령(`docker builder prune` 등)은 쓰지 않는다(프로덕션 빌드와 캐시를 공유한다).
- Dependabot PR도 다른 PR과 같은 게이트(Codex 리뷰 포함)를 거친 뒤에만 머지한다.
- #311 2번(작성자 허용 목록으로 좁히기)은 D6과 반대 방향이므로 하지 않는다.
- #311 4번(워크플로 파일의 CODEOWNERS): `* @jaemyeong`이 이미 덮는다. 다만 CODEOWNERS 강제는 브랜치 보호가
  있어야 동작하므로 이 저장소에서는 표시 용도다. 그 사실을 `AGENTS.md`에 적는다.
- #311 5번(릴리스 전용 격리 러너): 조직 러너를 PR CI와 릴리스가 함께 쓴다. 전용 러너를 두지 않으며
  받아들인 위험으로 기록한다.
- #311을 닫을 때 위 처분을 항목별로 코멘트에 적는다.

### 4.5 PR C-3 — 옛 러너 자산 삭제 (#308, #310, #292)

- 삭제: `infra/docker/runner.Dockerfile`, `runner-entrypoint.sh`, `runner-start.sh`.
- `ci.yml`: `changes`의 `runner` 필터와 출력, `docker-build`의 러너 이미지 빌드 스텝과 `if` 조건의 `runner` 항을 제거.
- 이 Mac의 잔여물은 이미 없다(컨테이너 0, 이미지 0, `~/.swiftregistry-runner-home` 없음, 2026-10-09 실측).
- `AGENTS.md`의 러너 절과 control-plane 표의 러너 행은 G-2에서 고친다.

### 4.6 PR C-4 — 소유자 문자열과 웹 링크 (#309, D14)

- `CHANGELOG.md`의 비교 링크 9줄, `CONTRIBUTING.md`, `.github/ISSUE_TEMPLATE/config.yml`을 새 주소로 고친다.
- 웹 3곳(`pricing`, `status`, `billing` 페이지)의 저장소 링크와 그 링크에만 쓰이던 문구·상수를 제거한다.
  세 로케일(`ko`, `en`, `ja`) 메시지에서 고아가 된 키도 함께 지운다. 렌더 테스트를 고친다.
- `.github/CODEOWNERS`의 `@jaemyeong`은 사용자 계정이므로 그대로 둔다.

### 4.7 #313 판정

조직 러너에서 `swiftformat --lint` 스텝이 타임아웃 없이 통과하는지 서로 다른 PR의 실행 5회로 본다.
5회 모두 통과하면 근거를 적고 닫는다. 한 번이라도 exit 70이면 이슈를 열어 두고 원인을 다시 본다.

## 5. 보안 갱신과 재배포 (#317, #320, Dependabot PR 9건)

### 5.1 사실

- 열린 경고 42건: 치명 3, 높음 18, 중간 18, 낮음 3. 런타임 범위 19건. `next` 12건, `undici` 15건.
- 치명 3건의 현재 노출: `next/og` 미사용(검색 0건, 대조군 39건), 호스트가 Linux, `/_next/image`는
  로컬·원격 URL 요청을 400으로 거부. **«안전하다»가 아니라 «확인한 경로에서 재현되지 않는다»이다.**
- `next`: Dependabot의 목표는 16.3.6이고 npm에는 16.3.8이 있다(2026-10-09 검색). 최신 16.3.x로 올린다.
- Next.js 16에서 `middleware`는 폐기 예고이고 계속 동작한다(Context7, 2026-10-09). 이름 변경은 이번 범위가 아니다.
- `sharp`는 `next`의 전이 의존이고 잠금 파일은 0.34.5다. 패치 버전은 0.35.4 이상.

### 5.2 절차

1. **Dependabot PR**: C-2가 머지된 뒤 각 PR을 `main` 기준으로 갱신해 CI를 돌리고 게이트를 통과한 것만 머지한다.
   #301(`next` 16.2.11)은 #330(16.3.6)에 대체되므로 사유를 적고 닫는다. #297(`jest-dom` 6→7)은 메이저 변경이라
   테스트 실패 시 직접 고친다.
   목표 진행 중에 Dependabot이 새로 여는 PR도 같은 절차로 처리한다(머지는 소유자 승인 범위 안에서).
2. **잔여 경고 PR**: Dependabot PR로 해소되지 않는 런타임 경고를 직접 만든 브랜치에서 고친다. 직접 의존은 버전을
   올리고, 전이 의존은 `pnpm.overrides`로 패치 버전을 강제한다. 합격 조건: 런타임 범위의 치명·높음 경고 0건.
   패치 버전이 아직 없는 경고는 이 배포본에 해당하는지 실측하고, 사유를 그 경고와 #317에 적어 예외로 둔다.
   개발 범위 경고는 같은 PR에서 가능한 만큼 줄이고 남은 것은 사유를 적는다.
3. **Next.js 16.3 확인**: 올린 뒤 정적 파일 제공과 `/_next/image` 동작을 로컬 프로덕션 빌드에서 직접 확인한다
   (16.3에서 정적 파일 기본 동작이 바뀌었다는 2차 자료가 있으나 원문 미확인).
4. **재배포**(소유자 승인 범위): 호스트에서 원격 주소 갱신 → `git pull --ff-only` → `./scripts/deploy-prod.sh up`
   → `./scripts/deploy-prod.sh smoke` 전부 통과(래퍼가 프로덕션 환경 파일의 설정을 읽어 스모크를 돌린다) → 외부에서 세 호스트 응답 확인. 실패하면 이전 커밋으로 되돌려 재배포한다.

### 5.3 #320 시크릿 파일 전환

- **S-4**: 기존 브랜치 `fix/320-secret-files`(`f27e01a`, 서버 측 `secretEnv`, env 폴백이라 동작 불변)를
  `main` 위로 올려 PR로 연다.
- **S-5**(control-plane): compose에 시크릿 파일 마운트와 `*_FILE` 배선, `deploy-prod.sh`에서 파일 생성과 0600 권한,
  postgres·MinIO의 네이티브 `*_FILE` 전환, `.env.prod.example` 갱신, 미사용 `JWT_SIGNING_SECRET`·`SESSION_SECRET`
  주입 제거.
- 이미 실측된 전제(다시 조사하지 않는다): 핀된 postgres는 `POSTGRES_PASSWORD_FILE`을, 핀된 MinIO는
  `MINIO_ROOT_USER_FILE`·`MINIO_ROOT_PASSWORD_FILE`을 지원한다. MinIO 자격 검증은 `mc admin info`로 한다
  (`mc mb`는 틀린 자격으로도 성공한다).
- 합격 조건: 재배포 뒤 `docker inspect`의 환경 변수에 시크릿 평문이 0건이고 스모크가 전부 통과한다.

## 6. 작업 지침 정합화 (#327, D7)

### 6.1 PR #327

Codex 2차 지적(P1)을 반영한다: 쓰기 금지 대상을 «저장소 밖의 에이전트 지침»에서 **저장소 밖의 모든 에이전트
control-plane 파일**(전역 설정 `~/.claude/settings.json`, 전역 훅, 전역 스킬·플러그인 설정 포함)로 넓힌다.
같은 축의 다른 서술 지점을 먼저 전수한 뒤 고친다. 게이트 통과 후 승인을 받아 머지한다.

### 6.2 `AGENTS.md` 교체 (G-2)

**걷어내는 것**: 「8. 정기 폴러 (2-Cron)」, 「9. 진행 원장의 AGENT_STATE 블록」, 「If interrupted」의 크론·원장
절차, 「5. 리뷰」·「6. 머지」의 settle window 판정과 예시 명령.

**새로 적는 것**(짧게, 절차의 세부는 스킬을 가리킨다):

이 문서는 Codex 위임 작업자와 플러그인이 없는 세션도 읽는다. 그래서 빌드·테스트 명령, 금지 사항, **머지 게이트의
조건 자체**는 본문에 남기고, 폴링·재요청 같은 절차의 세부만 스킬로 넘긴다.

- 작업 흐름: `object-harness:research-plan` → `sdlc`(`intent/<슬러그>/`) → `autopilot` → `/goal`.
- 머지 게이트 조건을 한 문단으로 적는다: 체크 실패 0·진행 0, 미해결 리뷰 스레드 0, Codex가 읽은 커밋이 현재 head,
  지적 0건. 판정 절차와 명령 형식은 `object-harness:pr-gate`를 따른다. 머지 방식은 `--merge` 고정.
- 원장은 `.agent/progress.md`(git-ignored). 옛 `.agents/`는 읽기 전용 기록으로 남긴다.
- 작업 선택 규칙: «가장 낮은 번호의 열린 페이즈»가 아니라 **진행 중인 계획(`intent/<슬러그>/plan.md`)의 체크리스트
  순서**를 따른다. 이 계획의 순서는 번호순이 아니므로(D12), 옛 규칙을 남기면 새 세션이 순서를 어긴다. 같은 순서를
  트래킹 이슈 #1에도 적는다.
- 저장소 위치 `object-so/swiftregistry-io`, CI는 조직 X64 러너, **`main`에 서버 측 브랜치 보호가 없다**는 사실.
- 다른 봇(CodeRabbit 등) 리뷰는 게이트 조건이 아니다.
- 저장소를 공개로 바꾸거나 협업자를 추가하기 전에 fork PR 워크플로 설정을 재확인한다(#311 1번).
- 배포: 온프렘 호스트에서 `scripts/deploy-prod.sh`. 티어 계약은 `docs/operations/pipeline-tiers.md`.

**유지하는 것**: Product, Monorepo layout, Toolchain, 신원 분리가 없다는 절과 승인 증거 표, control-plane 표
(러너 행은 삭제), 시크릿·저장소 설정·클라우드 변경의 승인 규칙, CI·Releases·Design·Conventions 절.

**함께 고치는 것**: `CLAUDE.md`의 요약(크론·원장 서술), `.gitignore`(`.agent/`, `.opencode/` 추가),
`.serena/project.yml`(Serena 스키마 이전분 커밋 — 언어 목록 보존, `activation_command`는 빈 값 확인),
`docs/operations/pipeline-tiers.md` 신설.

합격 조건: 문서에 `RETRY`, `PR_GATE`, `.agents/progress.md`를 현재 절차로 서술하는 문장이 0건이고(이력 언급 제외),
문서가 가리키는 스킬 이름·경로가 실제로 존재한다.

## 7. control-plane 파일 (소유자 승인 범위 안에서만 머지)

`.github/workflows/**`, `AGENTS.md`, `CLAUDE.md`, `.claude/**`, `agent-skills/**`, `.serena/project.yml`, `.envrc`,
`.github/CODEOWNERS`, `.github/dependabot.yml`, `.github/PULL_REQUEST_TEMPLATE.md`, `scripts/deploy-*.sh`,
`docker-compose.prod.yml`, `infra/caddy/**`. 이 계획에서 해당하는 PR: C-1, C-2, C-2b, C-3, S-5, G-1, G-2, B-2(배포
스크립트를 건드리는 경우), Phase 11의 `agent-skills/**` PR(#103), Phase 14의 CI PR(#123).

## 8. 백업과 Phase 13 축소 (#111~#117, D11)

- **닫는다(계획 없음)**: #112(Terraform), #113(ACM), #114(S3+CloudFront), #115(EC2). 에픽 #111은 #116·#117이
  끝나면 닫는다. 마일스톤 14의 제목과 설명을 «온프렘 운영: 백업과 런북»으로 고친다.
- **#116 백업**(본문을 온프렘 기준으로 다시 쓴다):
  - 대상: PostgreSQL 논리 덤프(`pg_dump`, 컨테이너 안에서 실행)와 MinIO 버킷 내용.
  - 주기: 하루 한 번. 호스트의 systemd 사용자 타이머로 실행한다(호스트에 같은 방식의 타이머가 이미 있다).
  - 보관: S3 버킷 하나(`ap-northeast-2`, 서버 측 암호화, 퍼블릭 차단, 수명 주기 30일, 프로젝트·비용 태그).
    쓰기 전용에 가까운 최소 권한 IAM 주체를 새로 만든다. 자격 증명은 프로덕션 환경 파일에만 둔다.
  - 버킷·IAM 생성과 새 시크릿 추가는 **실행 시 소유자 승인**을 받는다.
  - 복구 스크립트를 함께 만들고, 빈 데이터베이스에 덤프를 복원해 행 수를 대조하는 실증을 한 번 한다.
    MinIO도 같은 실증에 넣는다: 빈 저장소에 객체를 복원해 객체 수와 표본 체크섬을 대조한다(데이터베이스만 복원되면
    아티팩트가 없는 레코드가 남는다).
  - 실패는 조용히 지나가지 않게 한다: 덤프 크기 0이나 업로드 실패는 0이 아닌 종료 코드와 로그로 남긴다.
  - **데이터만으로는 복구되지 않는다.** 프로덕션 환경 파일에는 다른 값에서 만들 수 없는 시크릿이 있다. 특히
    `TOKEN_HASH_PEPPER`는 잃거나 바뀌면 발급된 API 토큰과 세션이 전부 무효가 된다(`.env.prod.example`의 경고).
    이런 시크릿을 호스트 밖에 암호화해 보관하고, 복구 실증에서 «보관본으로 환경 파일을 되살릴 수 있다»까지
    확인한다. 보관 방법(비밀번호 관리자, 암호화한 뒤 별도 저장소 등)은 소유자가 정하고, 에이전트는 시크릿 값을
    읽거나 옮기지 않는다.
- **#117 런북**: 온프렘 배포·롤백·백업 복구·인증서 확인 절차. `route53-ddns.sh`를 주기 실행하는 설정이 호스트에서
  발견되지 않았으므로(2026-10-09 실측), 공인 주소가 고정인지 확인한다. 고정이 아니면 타이머가 필요한데, 이 타이머는
  DNS 레코드를 주기적으로 바꾸는 쓰기 작업이므로 **설치 전에 소유자 승인을 받는다**.

## 9. 기능 묶음 (D12, D13)

### 9.1 공통

- **이슈 하나가 PR 하나의 계약이다.** 합격 조건은 이슈 본문의 수용 기준이다. 본문이 낡았으면(예: Stripe 전제)
  구현 전에 본문을 고치고 고친 사실을 코멘트로 남긴다.
- 모든 계층에 테스트를 쓴다. 새 API는 OpenAPI 계약과 생성 클라이언트를 함께 갱신한다.
- 웹 화면은 `ko`·`en`·`ja` 세 로케일, 다크 기본과 라이트 토글, 접근성 기본을 지킨다.
- 묶음이 끝나면 에픽에 근거를 코멘트하고 에픽과 마일스톤을 닫는다. 릴리스 태그는 소유자 승인 범위 안에서 한다.
- 순서: B(백업) → F8 → F9 → F10 → F11 → F14 → F15 → W(웹 백로그) → F12.

### 9.2 묶음별 범위

| 묶음 | 이슈 | 비고 |
|---|---|---|
| F8 JFrog | #80, #81, #82, #83, #84 → 에픽 #78 | #79(연결 모델)는 머지됨. `JFrogIntegration` 엔티티와 미들웨어가 있다. DNS가 사설 주소로 풀리는 경우의 방어는 #81의 몫이다 |
| F9 서명 | #86~#90 → 에픽 #85 | SwiftPM 서명 규칙의 정본은 https://docs.swift.org/swiftpm/documentation/packagemanagerdocs/packagesecurity (2026-10-09 확인): 신뢰 루트는 DER, 서명 인증서는 code signing EKU 필요, 응답 헤더 `X-Swift-Package-Signature-Format`·`X-Swift-Package-Signature` |
| F10 CI 스니펫 | #92~#97 → 에픽 #91 | |
| F11 MCP·스킬 | #99~#103 → 에픽 #98 | #103은 `agent-skills/**`(control-plane) |
| F14 하드닝 | #119~#124, #163 → 에픽 #118 | #124의 복구 드릴은 B 묶음의 복구 스크립트를 쓴다 |
| F15 엔터프라이즈 | #126~#131 → 에픽 #125 | 대부분 문서와 스켈레톤. 실제 클라우드 리소스는 만들지 않는다 |
| W 웹 백로그 | #235, #237, #233, #289, #319, #223 | §9.3 |
| F12 결제 | #105~#110, #283 → 에픽 #104 | §9.4 |

### 9.3 웹 백로그 — 에이전트가 설계를 정하는 범위 (D13)

정의되지 않은 영역은 **구현 PR보다 먼저 설계 문서를 `intent/org-transfer-and-backlog/design/<영역>.md`로 커밋**한다
(승인을 기다리지 않는다. 결정의 기록을 남기는 것이 목적이다). 설계의 기준은 디자인 원본의 화면이 요구하는
데이터이고, 원본에 없는 기능은 만들지 않는다.

- **#235**: 온보딩 5개 화면 가운데 백엔드가 있는 4개를 구현한다. `forgotPw`·`verifyEmail`은 메일 발송 추상화
  (개발 환경은 로컬 스택의 Mailpit으로 전송. **재설정·인증 토큰과 메일 본문은 로그에 남기지 않고**, 로그에는 수신자를
  가린 메타데이터만 남긴다)까지 구현하고, 실제 발송 자격 증명은 «사용자 조치 대기»로 남긴다. `checkout`은 F12로 넘긴다.
  #235는 `checkout`까지 끝나야 닫는다. 그 전에는 남은 범위를 코멘트로 적어 둔다.
- **#237**: `releaseDetail` 구현, `error`/empty 상태의 디자인 대조, `incidentDetail`은 데이터 소스를 설계해 구현한다.
  `legal`은 문구가 사람 입력이라 화면 틀만 두지 않고 «사용자 조치 대기»로 남긴다(빈 법무 페이지를 공개하지 않는다).
- **#233**: 패키지 관리 쓰기 API(공개 범위 변경, 릴리스 yank·삭제 정책 등)를 설계해 구현하고 화면을 붙인다.
  서명·인증서 화면은 F9의 API를 쓴다. `sso`·`webhooks`·`notifications`는 디자인 원본이 요구하는 최소 모델로 설계한다.
  **불변 아티팩트 원칙을 깨는 삭제는 설계하지 않는다**(yank는 메타데이터 표시이지 바이트 삭제가 아니다).
- **#289**: `team`(멤버 목록 API와 초대), `analytics`·`security`(노출할 지표를 설계), `integrations`·`settings`·`account`.
  초대 메일은 #235의 발송 추상화를 쓴다.
- **#319**: 위 항목으로 갭이 해소되면 대조표를 갱신하고 닫는다.
- **#223**: 하위 이슈가 닫히면 디자인 원본과의 대조 결과를 적고 닫는다. 디자인 프로젝트 재동기화가 필요하면
  `object-harness:claude-design`으로 읽고, 로그인이 풀려 있으면 «사용자 조치 대기»로 남긴다.

### 9.4 F12 결제

- 먼저 #104·#106·#107·#283의 본문을 Stripe에서 TossPayments 기준으로 다시 쓴다. API 계약은
  `tosspayments-integration-guide` 도구로 조사한다. 시크릿 키는 서버에서만 읽고, 결제 승인 API는 서버가 호출한다.
- 키 없이 가능한 것(#105 도메인 모델, #108 entitlement 게이팅, #109 사용량 집계, #110 화면)은 구현한다.
- 실제 결제 연동(#106, #107, #283, `checkout`)은 테스트 키와 가격 정책이 필요하다. 받지 못했으면
  «사용자 조치 대기»로 남긴다. 가격표와 플랜 구성은 에이전트가 정하지 않는다.

## 10. 정리 (G 묶음)

- **CHANGELOG**: v0.8.0 이후 머지 55건을 `[Unreleased]`에 Keep a Changelog 형식으로 채운다. 근거는 머지된 PR 제목.
- **트래킹 이슈 #1**: 본문의 «현재 상태»를 사실에 맞게 다시 쓰고, 재개 절차를 새 작업 방식으로 바꾼다. #1은 닫지 않는다.
- **#225**: PR #284가 2026-07-16에 머지되었으므로 근거를 적고 닫는다.
- **로컬 브랜치**: `main`에 병합되었고 원격에서 삭제된 18개를 지운다. 삭제 전에 각 브랜치가 `origin/main`의
  조상인지 다시 확인한다(이 저장소는 머지 커밋만 쓰므로 조상 검사가 성립한다).
- **stash**: `stash@{0}`(Serena가 언어 목록을 지우던 옛 변경)을 버린다. 내용이 현재 작업 트리의 변경과 다른
  옛 판임을 `git stash show -p`로 확인한 뒤에 버린다.
- **미커밋 변경**: `.serena/project.yml`은 G-2에서 커밋, `.gitattributes`는 폐기, `.opencode/`는 무시 목록에.
- 브랜치·stash 삭제와 미커밋 변경 폐기는 **소유자 승인 범위 안에서** 한다.

## 11. 미검증 (첫 실행에서 확인한다)

| 항목 | 확인 시점 |
|---|---|
| 조직 러너에서 `server` job의 `container:`·`services:`가 기동해 통과하는가 | C-1의 CI |
| 러너에 Playwright 실행에 필요한 라이브러리가 있는가 | C-1의 CI |
| 전송 뒤 저장소 수준 워크플로 권한이 유지되는가 | 전송 직후 |
| 전송 뒤 Codex 자동 리뷰가 이어지는가 | C-1 |
| 게이트 훅이 `--merge` 형태의 머지 명령을 통과시키는가(코드상으로는 방식을 판정에 쓰지 않는다) | C-1 머지 |
| Dependabot이 일으킨 실행이 읽기 전용 토큰으로 이 CI를 통과하는가 | C-2 뒤 첫 재실행 |
| Codex가 Dependabot이 연 PR을 자동으로 리뷰하는가(아니면 수동 요청이 필요하다) | S-1의 첫 PR |
| `next` 16.3.x에서 정적 파일과 이미지 엔드포인트 동작이 바뀌는가 | S-2 |
| `sharp`가 `next` 갱신으로 패치 버전까지 올라가는가 | S-1·S-2 |
| 프로덕션 호스트의 공인 주소가 고정인가 | B-3 |
| 기능 묶음의 규모(110~180시간은 2026-07-16 추정) | 묶음마다 재추정 |
