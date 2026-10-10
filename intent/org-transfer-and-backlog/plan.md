# 조직 이전과 백로그 전체 해소 — plan

정본은 `spec.md`입니다. 이 문서는 순서, PR 분할, 검증 명령, 금지 목록, 소유자 게이트, 체크리스트를 적습니다.
**체크리스트가 완료 판정의 근거입니다.** 범위를 넓히려면 이 문서를 먼저 고치고 이유를 적습니다.

## 흐름

```mermaid
flowchart TD
    P0[P0 준비<br/>푸시 없음] --> T[T 전송<br/>소유자 실행]
    T --> C1[C-1 러너 라벨 전환<br/>전송 뒤 첫 푸시]
    C1 --> C2b[C-2b action·이미지 고정]
    C2b --> C2[C-2 Dependabot 가드 해제]
    C2 --> C3[C-3 옛 러너 자산 삭제]
    C1 --> G0[G-0 계획 문서 PR]
    C1 --> C4[C-4 소유자 문자열·웹 링크]
    C2 --> S1[S-1 Dependabot PR]
    S1 --> S2[S-2 잔여 보안 경고]
    S2 --> S3[S-3 프로덕션 재배포]
    C1 --> S4[S-4 시크릿 파일 서버 측]
    S4 --> S5[S-5 시크릿 파일 배포 측]
    S3 --> S5
    C1 --> G1[G-1 PR #327]
    G1 --> G2[G-2 AGENTS.md 교체]
    C3 --> G2
    C4 --> G2
    G2 --> G3[G-3 CHANGELOG·이슈 정리]
    S5 --> B[B 백업·런북]
    B --> F8[F8 JFrog] --> F9[F9 서명] --> F10[F10 CI 스니펫] --> F11[F11 MCP·스킬]
    F11 --> F14[F14 하드닝] --> F15[F15 엔터프라이즈] --> W[W 웹 백로그] --> F12[F12 결제]
    F12 --> Z[Z 마무리<br/>intent 완료 표시]
```

## PR 목록

### 이전·복구·정리

| PR | 내용 | 닫는 이슈 | 선행 | control-plane |
|---|---|---|---|---|
| C-1 | `ci.yml`·`release.yml`의 `runs-on`을 X64로 | — | T | 예 |
| C-2b | 서드파티 action SHA 고정, 컨테이너 이미지 다이제스트 고정, `ci-verify` 이미지 정리 | — | C-1 | 예 |
| C-2 | Dependabot 가드 해제(fork 가드는 유지) | #312 | C-2b | 예 |
| C-3 | 옛 러너 자산 삭제, `runner` 필터·빌드 스텝 제거 | #308, #310, #292 | C-2 | 예 |
| C-4 | 소유자 문자열 수정, 웹의 저장소 링크 3곳 제거 | — | C-1 | 아니오 |
| G-0 | `intent/org-transfer-and-backlog/` 문서, `.gitignore`에 `.agent/`·`.opencode/` | — | C-1 | 예 |
| S-1 | 열려 있는 Dependabot PR을 갱신·게이트·머지한다. 목록은 실행 시점에 다시 조회한다(전송 뒤 Dependabot이 PR을 다시 만들어 번호가 바뀌었다). 대체된 PR은 사유를 적고 닫는다 | — | C-2 | 아니오 |
| S-2 | 잔여 런타임 보안 경고(`next` 최신 16.3.x, `pnpm.overrides`) | #317 | S-1 | 아니오 |
| S-4 | 시크릿 `*_FILE` 서버 측(기존 브랜치) | — | C-1 | 아니오 |
| S-5 | 시크릿 `*_FILE` compose·배포 스크립트·문서, 미사용 시크릿 주입 제거 | #320 | S-4, S-3 | 예 |
| G-1 | PR #327 Codex 지적 반영 | — | C-1 | 예 |
| G-2 | `AGENTS.md` 교체, `CLAUDE.md`, `.serena/project.yml`, `docs/operations/pipeline-tiers.md` | #309, #311, #302 | G-1, C-3, C-4 | 예 |
| G-3 | `CHANGELOG.md` 백필 | — | G-2 | 아니오 |
| B-2 | 백업·복구 스크립트와 타이머 | #116 | S-5 | 배포 스크립트를 건드리면 예 |
| B-3 | 온프렘 운영 런북 | #117, #111 | B-2 | 아니오 |

`ci.yml`을 건드리는 C-1 → C-2b → C-2 → C-3은 충돌을 피하려고 한 줄로 냅니다. C-2b(고정)를 C-2(Dependabot
가드 해제)보다 먼저 머지합니다 — Dependabot PR이 CI를 돌리기 전에 서드파티 action이 고정되어 있어야 합니다.

`intent/**`는 control-plane입니다. 이 문서들이 에이전트의 머지·배포·이슈 닫기·승인 범위를 정하기 때문입니다.
`intent/`를 고치는 PR(G-0, 설계 문서 PR, Z-2)은 코드 PR과 섞지 않고, G-2에서 `AGENTS.md`의 control-plane
표에 `intent/**`를 추가합니다.

### 기능

이슈 하나가 PR 하나입니다(spec §9.1). 묶음 안에서는 번호순이 의존 순서입니다.

| 묶음 | PR(이슈) | 묶음 종료 시 |
|---|---|---|
| F8 | #80 → #81 → #82 → #83 → #84 | 에픽 #78, 마일스톤 9 닫기 |
| F9 | #86 → #87 → #88 → #89 → #90 | 에픽 #85, 마일스톤 10 닫기 |
| F10 | #92 → #93 → #94 → #95 → #96 → #97 | 에픽 #91, 마일스톤 11 닫기 |
| F11 | #99 → #100 → #101 → #102 → #103 | 에픽 #98, 마일스톤 12 닫기 |
| F14 | #119 → #120 → #121 → #122 → #123 → #124 → #163 | 에픽 #118, 마일스톤 15 닫기 |
| F15 | #126 → #127 → #128 → #129 → #130 → #131 | 에픽 #125, 마일스톤 16 닫기 |
| W | #235 → #237 → #233(설계 → API → 화면) → #289(설계 → API → 화면) → #319 → #223 | — |
| F12 | 이슈 본문 재작성 → #105 → #108 → #109 → #110 → #106 → #107 → #283 → `checkout`(#235) | 에픽 #104, 마일스톤 13 닫기 |

화면 수가 많은 이슈(#233, #289)는 설계 문서 하나, API PR, 화면 PR로 나눕니다. «이슈 하나가 PR 하나»를
지키기 위해 **나누기 전에 하위 이슈(설계, API, 화면)를 먼저 만들고** 각 하위 이슈에 수용 기준을 적습니다.
원래 이슈는 하위 이슈가 모두 닫힌 뒤에 닫습니다. 리뷰가 수렴하지 않아 더 나눠야 하면 나누기 전에 소유자에게
묻습니다.

## 순서의 이유

- **T → C-1이 한 줄입니다.** 전송 전 푸시는 이름 은퇴 지표를 올리고, C-1 전 푸시는 shamshel에 배정됩니다.
- C-1 뒤의 C-4·G-0·G-1·S-4는 `ci.yml` 줄과 서로 기대지 않습니다.
- 보안(S-1 → S-2 → S-3)이 기능보다 먼저입니다(D8). 재배포는 S-2 뒤 한 번, S-5 뒤 한 번입니다.
- G-2는 C-3(러너 절 삭제의 근거), C-4(주소 변경), G-1(같은 문단을 고치는 PR) 뒤에 냅니다.
- 백업(B)이 기능 묶음보다 먼저입니다(D12).

## 검증 명령

```bash
# 모든 명령은 저장소 루트에서 실행한다. 디렉터리를 옮기는 명령은 괄호(서브셸)로 묶어 루트로 돌아온다.

# 서버
(cd server && swift build && swift test)
swiftformat --lint server

# 웹
(cd web && pnpm install --frozen-lockfile && pnpm lint && pnpm build && pnpm test && pnpm exec playwright test)

# MCP — 패키지가 생긴 뒤(F11)에만 실행한다. 그 전에는 성공(종료 코드 0)으로 건너뛴다.
if [ -f mcp/package.json ]; then (cd mcp && pnpm install --frozen-lockfile && pnpm build && pnpm test); fi

# 워크플로·compose YAML (그 파일의 파서로). PyYAML이 필요하다: python3 -m pip install pyyaml
python3 -c "import yaml,sys; [yaml.safe_load(open(f)) for f in sys.argv[1:]]" \
  .github/workflows/ci.yml .github/workflows/release.yml docker-compose.prod.yml

# 전송 직전 지표 (SINCE = 전송 시각 − 7일, UTC)
gh api "repos/jaemyeong/swiftregistry-io/actions/runs?created=%3E%3D${SINCE}&per_page=1" --jq .total_count
gh api repos/jaemyeong/swiftregistry-io/traffic/clones --jq '[.clones[].count] | add'

# 전송 뒤
gh repo view --json nameWithOwner --jq .nameWithOwner            # object-so/swiftregistry-io
gh api repos/object-so/swiftregistry-io/actions/permissions/workflow  # read / false
gh api repos/object-so/swiftregistry-io/actions/runners --jq '.runners | length'   # 0

# CI가 어느 러너에서 돌았는가
gh api repos/object-so/swiftregistry-io/actions/runs/<run>/jobs --jq '.jobs[] | "\(.name)\t\(.conclusion)\t\(.runner_name)"'

# 보안 경고 (런타임 범위의 치명·높음 = 0)
gh api 'repos/object-so/swiftregistry-io/dependabot/alerts?state=open&per_page=100' \
  --jq '[.[] | select(.dependency.scope=="runtime") | select(.security_advisory.severity=="critical" or .security_advisory.severity=="high")] | length'

# 프로덕션 (호스트에서)
./scripts/deploy-prod.sh up && ./scripts/smoke-prod.sh
```

게이트 판정과 머지는 `object-harness:pr-gate`를 따릅니다. 머지 명령은 `gh pr merge <번호> --merge --delete-branch`
한 줄로 따로 실행합니다.

## 금지 목록

- 전송 완료 전의 `git push`, 전송 뒤 C-1 머지 전의 다른 브랜치 푸시.
- 옛 위치 `jaemyeong/swiftregistry-io`에 저장소나 포크를 새로 만드는 일.
- 이 Mac에 러너를 만들거나 `runner-start.sh`를 실행하는 일. 러너를 조직 수준으로 새로 등록하는 일.
- `gh pr merge --admin`, squash·rebase 머지, 실패하거나 진행 중인 체크가 있는 PR의 머지.
- PR 본문·코멘트·보고에 Codex 리뷰 요청 멘션 문자열을 적는 일(실제 요청 코멘트 제외).
- 시크릿 값, 호스트 주소, 내부 경로를 이슈·PR·문서에 적는 일.
- 저장소 밖의 에이전트 설정·지침 파일(`~/.claude/**`)을 고치는 일.
- 프로덕션 볼륨 삭제, `docker compose down -v`, `docker builder prune`, 릴리스가 붙은 태그 삭제.
- 가격·플랜 구성·법무 문구를 에이전트가 정하는 일.
- `intent/` 문서를 코드 PR이나 PR #327 브랜치에 섞어 커밋하는 일. `intent/`는 전용 PR로만 고친다:
  G-0(최초 추가), 설계 문서 PR(spec §9.3의 `design/<영역>.md`), Z-2(완료 표시). `.agent/`는 어디에도 커밋하지 않는다.
- 다른 세션이 연 PR·브랜치를 건드리는 일.

## 소유자 게이트

2026-10-09에 소유자가 준 범위입니다(spec §1의 D15~D19). 범위 밖의 일은 그 자리에서 묻습니다.

| 지점 | 승인 상태 |
|---|---|
| T-2 전송 실행 | **소유자가 직접 실행한다** |
| T-4·T-5 저장소 설정 쓰기와 러너 등록 해제 | 일괄 승인(D18) |
| 게이트를 통과한 PR의 머지(control-plane PR, Dependabot PR 포함) | 자율(D15). 게이트 조건은 그대로 지킨다 |
| G-1(PR #327)의 머지 | **게이트 통과 뒤 소유자 승인을 받아 머지한다**(D10, spec §6.1). D15의 일괄 자율 머지보다 이 PR에 대한 구체적 지시를 우선한다 |
| 프로덕션 재배포(S-3, S-5, 묶음 종료 시) | 자율(D17). 스모크 실패 시 되돌리고 보고 |
| 릴리스 태그와 GitHub Release(묶음 종료 시) | 자율 프리릴리스(D19) |
| 로컬 브랜치 18개·stash 삭제, `.gitattributes` 변경 폐기, 이슈 닫기 | 일괄 승인(D18) |
| S3 버킷·IAM 주체 생성과 새 시크릿 추가(B-2) | **실행 직전에 따로 승인받는다** |
| 러너 호스트의 패키지 설치(필요한 경우) | **그때 묻는다** |
| DNS 레코드를 바꾸는 주기 작업의 설치(B-3에서 공인 주소가 고정이 아닐 때의 `route53-ddns.sh` 타이머) | **설치 직전에 따로 승인받는다** |
| 계획에 없는 설정 변경·삭제·클라우드 리소스 | **그때 묻는다** |

묶음 종료 항목(G-6과 각 묶음의 «에픽·마일스톤 닫기»)은 `CHANGELOG.md` 갱신, 프리릴리스, 프로덕션 재배포까지 포함합니다.

## 사용자 조치 대기로 끝날 수 있는 항목

목표가 끝날 때 아래가 남아 있으면 원장 `waiting`과 해당 이슈에 적혀 있어야 합니다.

- 법무 문구(#237의 `legal`)
- TossPayments 테스트 키와 가격 정책(#106, #107, #283, #235의 `checkout`)
- 메일 발송 자격 증명(#235의 실제 발송, #289의 초대 메일)
- Claude Design 프로젝트 로그인(#223, 필요한 경우)
- 결제 입력이 없어 `checkout`이 끝나지 않은 경우의 #235, #319, #223 닫기

## 실행 중 드러난 사실 (spec과 다른 점)

**정본 규칙**: 결정(spec §1)과 설계는 spec이 정본이고 소유자만 바꿉니다. 실측으로 얻은 **사실**은 다릅니다 —
spec의 사실 서술이 실행 중 실측과 어긋나면 실측이 맞습니다. 그런 경우 아래 표에 날짜와 측정 방법을 적고,
spec의 해당 자리에 «정정» 표시를 달아 이 표를 가리킵니다(spec의 결정이나 설계를 바꾸는 것이 아닙니다).
어긋난 사실이 결정의 전제였다면 소유자에게 알리고, 결정을 바꿀지는 소유자가 정합니다.

| 날짜 | 사실 | 영향 |
|---|---|---|
| 2026-10-09 | tabris는 다른 저장소 전용 러너 그룹에 있어 이 저장소에 배정되지 않는다. 이 저장소가 쓸 수 있는 X64 러너는 sachiel과 lilith 두 대다(spec §4.1의 표와 다름) | CI 한 바퀴에 40분 이상 걸린다. tabris를 쓸 수 있게 할지는 소유자 결정 |
| 2026-10-09 | 조직 러너는 root가 아니고 호스트 환경이 서로 다르다. `setup-python` 바이너리가 sachiel의 CPU에서 실행되지 않고, Playwright의 `--with-deps` 설치가 root 권한이 없어 실패한다 | `lint`·`web` job을 공식 컨테이너에서 돌린다. 호스트 job은 시작할 때 작업 디렉터리 소유권을 복구한다 |
| 2026-10-09 | MinIO가 공개 배포를 중단했다(dl.min.io 410 Gone, Docker Hub·quay.io pull 불가). 프로덕션은 호스트에 이미지가 남아 있어 정상이다 | 소유자 결정으로 고정 이미지를 GHCR에 미러했다. CI는 미러를 서비스 컨테이너로 쓴다. 프로덕션 compose를 미러로 바꾸는 일은 S-5에서 검토한다. MinIO의 보안 갱신 중단에 따른 저장소 교체 여부는 별도 결정 |
| 2026-10-09 | GitHub Actions 서비스 컨테이너가 `command` 키를 지원한다(워크플로의 옛 주석과 다름) | MinIO를 job 컨테이너 안의 프로세스가 아니라 서비스 컨테이너로 띄운다 |
| 2026-10-10 | C-1이 CI 과정에서 크게 바뀌어 로컬에 미리 쌓은 C-2b·C-3 브랜치를 폐기했다 | `main`에서 새로 만든다. C-2b에는 컨테이너 이미지 고정을 더하고 C-2보다 먼저 머지한다 |

## 체크리스트

### P0 준비 (푸시 없음)

- [x] P0-1 `.git/info/exclude`에 `.agent/`를 넣고 원장 `.agent/progress.md`를 골격대로 만든 뒤 spec §1의 결정을 `owner_decisions`에 옮긴다
- [x] P0-2 도구 준비: Serena 온보딩, `graphify update .`, CodeGraph 인덱스 상태 확인
- [x] P0-3 C-1 브랜치를 로컬에서 준비한다(`main` 기준, 치환 8건, YAML 파서 통과). 푸시하지 않는다

### T 전송

- [x] T-1 직전 재측정(둘 다 100 미만), 이름 충돌 404, 열린 PR 스냅샷을 #302에 코멘트
- [x] T-2 소유자가 전송을 실행한다 — `gh api repos/object-so/swiftregistry-io` 200
- [x] T-3 로컬 원격 주소 갱신 — `gh repo view`가 새 이름을 반환
- [x] T-4 워크플로 권한 `read`/`false` 확인·복원, `allow_forking=false`, fork PR 설정 확인
- [x] T-5 옛 러너 등록 해제 — 저장소 수준 러너 0대
- [x] T-6 #306, #307에 결과를 적고 닫는다

### C CI 복구

- [x] C-1 라벨 전환 PR 머지 — `server`·`web` job이 X64 러너에서 success, Codex 자동 리뷰 도착 확인
- [ ] C-2b action SHA·이미지 다이제스트 고정과 `ci-verify` 이미지 정리 PR 머지
- [ ] C-2 Dependabot 가드 해제 PR 머지(C-2b 뒤) — fork 가드가 유지됨을 diff로 확인, #312 닫기
- [ ] C-3 옛 러너 자산 삭제 PR 머지 — #308, #310, #292 닫기
- [ ] C-4 소유자 문자열·웹 링크 PR 머지
- [ ] C-5 #313 판정 — 조직 러너의 `swiftformat --lint` 5회 결과를 적고 닫거나 유지

### S 보안과 배포

- [ ] S-1 열려 있는 Dependabot PR을 게이트 통과 후 머지, 대체된 PR은 사유를 적고 닫는다
- [ ] S-2 잔여 경고 PR 머지 — 런타임 치명·높음 0건(예외는 사유 기록), #317 닫기
- [ ] S-3 프로덕션 재배포 — 호스트 커밋이 `main` 최신, 스모크 전부 통과, 세 호스트 응답 확인
- [ ] S-4 시크릿 파일 서버 측 PR 머지
- [ ] S-5 시크릿 파일 배포 측 PR 머지, 재배포, `docker inspect`에 시크릿 평문 0건 — #320 닫기

### G 지침과 정리

- [ ] G-0 계획 문서 PR 머지
- [ ] G-1 PR #327 지적 반영 후 머지
- [ ] G-2 `AGENTS.md` 교체 PR 머지(작업 선택 규칙을 «가장 낮은 번호의 페이즈»에서 «이 계획의 체크리스트 순서»로 바꾼다) — #309, #311, #302 닫기
- [ ] G-3 `CHANGELOG.md` 백필 PR 머지
- [ ] G-4 트래킹 이슈 #1 본문 갱신(페이즈 진행 순서 백업 → 8 → 9 → 10 → 11 → 14 → 15 → 웹 백로그 → 12를 적는다), #225 닫기
- [ ] G-5 로컬 브랜치 18개와 stash 삭제, `.gitattributes` 변경 폐기 — `git branch -vv`에 `gone` 0건
- [ ] G-6 이전·복구 묶음(T, C, S, G) 종료 — v0.9.0 프리릴리스

### B 백업과 런북

- [x] B-1 #112, #113, #114, #115를 사유와 함께 닫고 #116, #117 본문과 마일스톤 14를 다시 쓴다
- [ ] B-2 백업 PR 머지, S3 버킷·IAM 생성, 타이머 가동, 복구 실증(빈 데이터베이스에 복원해 행 수 대조 + 빈 저장소에 MinIO 객체를 복원해 객체 수와 표본 체크섬 대조) — #116 닫기
- [ ] B-3 런북 PR 머지, 공인 주소 고정 여부 확인(고정이 아니면 DDNS 타이머 설치 전에 소유자 승인) — #117, #111, 마일스톤 14 닫기

### F8 JFrog

- [ ] F8-1 #80 registries.json·mirrors.json 생성기
- [ ] F8-2 #81 통합 CRUD·연결 테스트 API
- [ ] F8-3 #82 CLI `jfrog` 명령
- [ ] F8-4 #83 `doctor`의 JFrog 식별
- [ ] F8-5 #84 통합 화면
- [ ] F8-6 에픽 #78과 마일스톤 9 닫기

### F9 서명

- [ ] F9-1 #86 인증서·신뢰 루트 모델
- [ ] F9-2 #87 인증서·신뢰 루트·서명 상태 API
- [ ] F9-3 #88 허용 서명자 정책
- [ ] F9-4 #89 CLI `signing doctor`·`trust install`
- [ ] F9-5 #90 서명 화면
- [ ] F9-6 에픽 #85와 마일스톤 10 닫기

### F10 CI 스니펫

- [ ] F10-1 #92 스니펫 모델과 렌더러
- [ ] F10-2 #93 플랫폼 템플릿 7종
- [ ] F10-3 #94 스니펫 생성 API
- [ ] F10-4 #95 CLI `ci generate`
- [ ] F10-5 #96 스니펫 생성 화면
- [ ] F10-6 #97 CI 연동 문서
- [ ] F10-7 에픽 #91과 마일스톤 11 닫기

### F11 MCP와 스킬

- [ ] F11-1 #99 MCP 서버 골격과 도구 계약
- [ ] F11-2 #100 오프라인 설정 생성 도구
- [ ] F11-3 #101 온라인 API 도구
- [ ] F11-4 #102 README·빌드 연결
- [ ] F11-5 #103 에이전트 스킬 6종
- [ ] F11-6 에픽 #98과 마일스톤 12 닫기

### F14 하드닝

- [ ] F14-1 #119 요청 제한과 아카이브 한도
- [ ] F14-2 #120 로그 가림
- [ ] F14-3 #121 감사 이벤트 검증
- [ ] F14-4 #122 쿠키·CSRF·CORS·SSRF
- [ ] F14-5 #123 취약점 스캔과 이미지 하드닝
- [ ] F14-6 #124 복구 드릴과 보안 체크리스트
- [ ] F14-7 #163 참조 없는 아티팩트 정리
- [ ] F14-8 에픽 #118과 마일스톤 15 닫기

### F15 엔터프라이즈

- [ ] F15-1 #126 growth 아키텍처 문서
- [ ] F15-2 #127 업그레이드 런북
- [ ] F15-3 #128 Helm 차트 골격
- [ ] F15-4 #129 Enterprise Server 문서
- [ ] F15-5 #130 에어갭 번들 계획
- [ ] F15-6 #131 SSO·SCIM 계획
- [ ] F15-7 에픽 #125와 마일스톤 16 닫기

### W 웹 백로그

- [ ] W-1 #235 온보딩 4개 화면과 메일 발송 추상화
- [ ] W-2 #237 `releaseDetail`, `incidentDetail`, error·empty 대조
- [ ] W-3 #233 설계 문서 → 패키지 관리 API → 화면
- [ ] W-4 #289 설계 문서 → API → 화면
- [ ] W-5 #319 대조표 갱신(닫기는 `checkout`까지 끝난 F12-9 뒤. 결제 입력이 없으면 «사용자 조치 대기»로 남긴다)
- [ ] W-6 #223 디자인 대조 결과를 적는다(닫기는 하위 이슈 #235가 닫히는 F12-9 뒤. 그 전에는 열어 둔다)

### F12 결제

- [x] F12-1 #104, #106, #107, #283 본문을 TossPayments 기준으로 재작성
- [ ] F12-2 #105 플랜·entitlement 모델
- [ ] F12-3 #108 entitlement 게이팅
- [ ] F12-4 #109 사용량 집계
- [ ] F12-5 #110 결제 화면
- [ ] F12-6 #106 결제 세션(테스트 키와 가격 정책이 있을 때)
- [ ] F12-7 #107 웹훅 수신(테스트 키가 있을 때)
- [ ] F12-8 #283 결제 실데이터 연동(테스트 키가 있을 때)
- [ ] F12-9 #235의 `checkout` 화면, #235 닫기, 이어서 #319와 #223 닫기(테스트 키가 있을 때)
- [ ] F12-10 에픽 #104와 마일스톤 13 닫기

### Z 마무리

- [ ] Z-1 열린 이슈·PR을 전수 조회해, #1을 뺀 나머지 가운데 닫히지 않은 것이 모두 «사용자 조치 대기» 목록에 있는지 대조한다
- [ ] Z-2 `intent.md`에 완료 표시와 실제 결과를 적는 PR을 머지한다
