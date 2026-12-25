# 배포와 유지보수 계획

배포 호스트에서 반복하는 점검과 갱신, 릴리스, 복구의 순서를 모은 문서입니다. 규칙의 정본은
[AGENTS.md](../../AGENTS.md), [배포 티어 계약](./pipeline-tiers.md), [운영 런북](./runbook.md)이며, 이 문서와 다르면 정본을 따릅니다.
호스트 주소와 시크릿 값은 적지 않습니다.

## 주기별 점검표

### 매일 자동으로 도는 것

배포 호스트의 systemd **사용자** 타이머입니다. 정의는 [`infra/systemd/`](../../infra/systemd/)에 있습니다.
전체 예약은 `systemctl --user list-timers 'swiftregistry-*'`로 봅니다.

| 작업 | 시각 | 확인 명령 | 정상 기준 |
|---|---|---|---|
| 백업 | 19:30 UTC(최대 10분 지연). 놓친 실행은 부팅 뒤 실행 | `journalctl --user -u swiftregistry-backup` | 종료 코드 0, 성공 표지의 덤프가 26시간 이내 |
| 아티팩트 GC | 07:30 UTC(최대 10분 지연), 최소 나이 168시간 | `journalctl --user -u swiftregistry-artifact-gc` | 종료 코드 0, 남은 잠금 없음. [운영 상태](./artifact-gc.md#운영-상태) |
| DDNS | 부팅 2분 뒤부터 5분 간격 | `journalctl --user -u swiftregistry-ddns` | 영역이 전부 출력되고, 변경이 없으면 «모든 영역이 이미 최신». [확인](./runbook.md#확인) |
| 백업 감시(AWS) | 6시간 간격 | 알림 메일 | 메일 없음. [감시 방식](./backup.md#멈췄을-때-아는-방법) |

DDNS와 GC는 실패 알림이 따로 없으므로 로그를 직접 봅니다.

### 주간·월간·분기

저장소에 정해진 주기는 Dependabot의 주간 실행뿐입니다. 나머지 행의 주기는 이 계획의 **제안값**이며 확정된 규칙이 아닙니다.

| 주기 | 항목 | 확인 명령 | 정상 기준 |
|---|---|---|---|
| 주간 | 의존성 갱신 PR | `gh pr list --author 'app/dependabot'` | 처리하지 않고 남은 PR의 사유가 기록돼 있음 |
| 주간(제안) | 타이머와 지난 실행 | 위 «매일» 표 | 위 표의 기준 |
| 주간(제안) | 디스크 여유 | `df -Pk /` | 15GB(15728640 KB) 이상. [디스크 기준](./runbook.md#디스크-기준) |
| 월간(제안) | 인증서 | 설치된 컨트롤러의 `deploy smoke` | 호스트 이름 일치, 남은 날수가 기준(기본 30일) 이상. [인증서](./runbook.md#인증서) |
| 월간(제안) | Dependabot이 다루지 않는 고정값(SwiftPM 의존성, Compose와 Dockerfile의 이미지 digest) | `grep -rn '@sha256:' docker-compose.prod.yml infra/docker`, `server/Package.resolved` | 보안 수정이 나온 버전을 쓰고 있음. 갱신은 develop CI를 거쳐 릴리스로 배포 |
| 월간(제안) | 기한이 있는 항목 | 아래 «기한이 있는 항목» | 지난 기한이 없음 |
| 분기(제안) | 복구 실증 | 아래 «복구 실증» | 종료 코드 0 |

## 의존성 갱신

[`.github/dependabot.yml`](../../.github/dependabot.yml)의 설정입니다. 모두 주간 실행이고, 대상 브랜치는 `develop`, 커밋 접두어는 `chore(deps)`입니다.

| 생태계 | 위치 | 별도 설정 |
|---|---|---|
| github-actions | `/` | 없음 |
| npm | `/web` | `react`, `react-dom`, 두 타입 패키지를 한 PR로 묶음(버전·보안 갱신 각각). `@types/node` major 무시 |
| npm | `/mcp` | 없음 |
| terraform | `/infra/aws/terraform/*` | 없음 |

- `dependabot.yml`의 주간 갱신 대상에 SwiftPM(`server/`)은 없습니다. 다만 `/server`에 Dependabot PR이 열린 적이 있으므로(#628) 주간 점검에서 함께 확인합니다.
- 메이저 버전 전용 처리 규칙은 저장소에 없습니다. 선례는 두 가지입니다. MCP의 TypeScript 7은 빌드를 맞춰 받았고(`b4537c4`),
  `@types/node` 26은 지원하는 Node 하한과 맞지 않아 [받지 않았습니다](../s18-closeout/plan.md#원격-브랜치-판정).
- 머지와 리뷰 게이트는 [AGENTS.md 5절](../../AGENTS.md#5-통합), 사람만 할 수 있는 확인은 [1절](../../AGENTS.md#1-착수와-자율-판단)을 따릅니다.
- 검증 명령은 [AGENTS.md 4절](../../AGENTS.md#4-검증)의 영역별 표를 씁니다.
- Dependabot 설정은 control-plane이므로 제품 코드와 다른 커밋으로 바꿉니다.

## 정기 릴리스와 핫픽스

| 순서 | 할 일 | 정본 |
|---|---|---|
| 1 | `develop` push의 `ci-success` 성공 | [티어](./pipeline-tiers.md#티어) |
| 2 | 사용자에게 승급을 묻고 `scripts/promote-develop.sh`로 `main` 승급, `main` push의 `ci-success` 확인 | [AGENTS.md 6절](../../AGENTS.md#6-승급) |
| 3 | `CHANGELOG.md`와 `server/Sources/RegistryCore/Version.swift` 갱신은 승급 전에 끝내고(태그와의 일치를 검사하는 단계는 없음), `main`의 검증한 SHA에 서명 태그를 만들어 push | [Releases](../../AGENTS.md#releases배포종료) |
| 4 | `release.yml`의 GitHub Release 생성 성공 확인 | [티어](./pipeline-tiers.md#티어) |
| 5 | 아래 «끊김 없는 배포» | [배포 규칙](./pipeline-tiers.md#배포-규칙) |
| 6 | 스모크(`deploy`에 포함)와 checkpoint 확정 확인 | [배포](./runbook.md#배포) |
| 7 | 대상·직전 커밋, 종료 상태, 스모크, 복구와 잠금 상태 기록 | [기록](./pipeline-tiers.md#기록) |

핫픽스도 같은 순서입니다. `main`에 끝나지 않은 묶음이 섞여 있으면 [프로덕션에 나가는 시점](./pipeline-tiers.md#프로덕션에-나가는-시점)의 보안 갱신 규칙을 먼저 확인합니다.

## 끊김 없는 배포

SSH 연결이 끊겨도 배포가 중단되지 않도록 **배포 호스트의 tmux 안에서** 실행합니다. 서비스 무중단을 뜻하지 않습니다.
tmux 밖에서 실행하다가 연결이 끊기면 배포를 중단하고 이전 배포로 되돌립니다([되돌리기](./pipeline-tiers.md#되돌리기)).

시작 전에 모두 확인합니다. `SECRETS_DIR`은 셸에 자동으로 정해지지 않습니다. 프로덕션 환경 파일과 같은 디렉터리의 `secrets/` 경로를 직접 지정합니다.

| 항목 | 확인 명령 | 통과 기준 |
|---|---|---|
| 디스크 여유 | `df -Pk /` | 15GB 이상. 미만이면 [디스크 기준](./runbook.md#디스크-기준)에 따라 시작하지 않음 |
| 최근 백업 | `journalctl --user -u swiftregistry-backup` | 마지막 실행 성공, 덤프가 26시간 이내 |
| 남은 잠금 | `docker ps -a --filter name=swiftregistry-prod-deploy-lock --filter name=swiftregistry-prod-backup-lock` | 컨테이너 없음 |
| 미해결 원장 | `ls -A "${SECRETS_DIR:?}" \| grep rollback-baseline` | 출력과 `ls` 오류가 모두 없음 |

배포는 GC(07:30 UTC부터 최대 45분)와 백업(19:30 UTC부터 최대 2시간)을 피해 시작합니다. 배포 잠금과 백업·GC 잠금은 이름이 달라 서로를 막지 않습니다. 스모크는 인증서 잔여 일수가 30일 미만이면 실패해 자동 복구로 이어지므로, 31일 미만인 호스트가 있으면 Caddy의 갱신을 먼저 확인합니다.

잠금이 있으면 지우기 전에 [종료 불명 복구](./artifact-gc.md#종료-불명-복구)와 [되돌리기](./pipeline-tiers.md#되돌리기)를 확인합니다.

새 버전을 배포하는 순서입니다.

1. 배포 컨트롤러를 새 디렉터리에 설치합니다. [컨트롤러 설치](./pipeline-tiers.md#컨트롤러-설치)
2. 백업·DDNS·GC 스크립트나 유닛이 바뀐 릴리스에서만, 그 변경이 승인된 범위 안에서 `~/.local/share/swiftregistry/`의 사본을 갱신합니다. 꺼져 있던 타이머를 새로 켜는 일은 갱신에 포함되지 않습니다.
   DDNS와 백업은 [설치와 갱신](./runbook.md#설치와-갱신), GC의 두 파일은 [실행 경로와 백업 배제](./artifact-gc.md#실행-경로와-백업-배제)를 따릅니다.
3. tmux 안에서 설치한 컨트롤러의 `deploy deploy <tag|origin/main>`을 실행합니다. 공용 러너와 Docker 데몬을 함께 쓰는 호스트에서는 `ACK_SHARED_DOCKER_DAEMON=1`이 필요하며, 소유자 승인을 받은 뒤에만 지정합니다([배포 규칙](./pipeline-tiers.md#배포-규칙)).

## 이전 이미지가 사라진 경우의 복구

containerd 이미지 저장소에서는 같은 태그로 다시 빌드하면 실행 중이던 이전 이미지가 사라질 수 있고, 그러면 자동 롤백의
baseline 검사가 거부합니다. 아래는 2026-12-25에 소유자 승인을 받아 **웹만** 복구한 기록이며 정본 절차가 아닙니다.
[되돌리기](./pipeline-tiers.md#되돌리기)는 이미지가 사라지면 복구를 중단하라고 정하므로, 다시 쓰려면 소유자의 승인을 먼저 받습니다. 서버 이미지가 남아 있어야 합니다.

1. 배포가 진행 중이 아닌지 확인하고, `.rollback-baseline-<lock ID>` 원장의 commit, 컨테이너, 이미지, volume, 시크릿 참조를 실행 중인 스택과 대조합니다. 사라진 웹 이미지 말고 다른 차이가 있으면 멈춥니다([원장 대조 기준](./pipeline-tiers.md#되돌리기)).
2. 원장에 기록된 이전 커밋을 checkout합니다(`git checkout --detach <커밋>`).
3. 이전 커밋의 배포에 쓴 설치본 컨트롤러로 웹만 다시 빌드해 올립니다: `"$controller_dir/deploy" up --no-deps web`. 시크릿 조합이 마지막 전체 배포와 다르면 이 명령은 거부됩니다.
4. 컨트롤러의 `smoke`를 실행합니다.
5. 9개 서비스(`api`, `worker`, `migrate`, `web`, `minio-init`, `minio`, `postgres`, `redis`, `caddy`) 컨테이너의 이미지 ID가 모두 `docker image inspect`로 조회되는지 확인합니다.
6. 원장은 사본을 남기고, 소유자의 승인을 받은 뒤 **해당 lock ID의** 파일만 정확한 이름으로 회수합니다. 다른 원장은 남기고 와일드카드로 지우지 않습니다.

**서버 이미지까지 사라졌다면 이 부분 복구를 쓸 수 없습니다.** 원장을 보존하고 [재해 복구](./disaster-recovery.md)와 승인된 수동 절차를 확인합니다.

재발은 [`scripts/deploy-runtime-baseline.py`](../../scripts/deploy-runtime-baseline.py)가 막습니다. baseline을 기록할 때, 빌드 전에
이전 서버·웹 이미지에 `swiftregistry-server:rollback`, `swiftregistry-web:rollback` 태그를 붙입니다. 이 코드를 담은 컨트롤러를 설치해야 적용됩니다.

## 복구 실증

- 실행: [복구 실증과 재해 복구](./disaster-recovery.md)의 bounded `timeout` 호출로 `restore-drill.sh`를 씁니다. 객체 내용 대조는 기본 200개이며 `DRILL_CHECKSUM_LIMIT=0`이면 전부입니다.
- 주기: 저장소에 정해진 값이 없습니다. 이 계획은 분기 1회를 제안합니다.
- 기록: [시간 지표와 현재 증거](./disaster-recovery.md#시간-지표와-현재-증거)의 항목을 해당 이슈에 남깁니다. 실증 성공만으로 RPO/RTO 달성으로 세지 않습니다.

## 장애 대응

| 순서 | 할 일 | 볼 곳 |
|---|---|---|
| 1. 탐지 | 백업 알림 메일, 스모크 실패, 타이머 로그 | 위 «매일» 표 |
| 2. 영향 확인 | 컨트롤러의 `smoke`, `ps`, `logs <서비스>`, 남은 잠금과 원장 | [운영 런북](./runbook.md) |
| 3. 되돌리기 또는 전진 수정 | 스키마·시크릿·외부 설정이 바뀌었다면 코드 rollback만으로 복구되지 않을 수 있음 | [되돌리기](./pipeline-tiers.md#되돌리기), 위 «정기 릴리스와 핫픽스», [재해 복구](./disaster-recovery.md). non-root 전환 복원이 거부된 경우에만 [전진 복구](./pipeline-tiers.md#전진-복구-절차) |
| 4. 기록 | 원인, 영향, 조치, 결과, 남은 항목을 PR·이슈에 기록 | [기록](./pipeline-tiers.md#기록) |

DDNS 실패는 알림이 없어 서비스가 끊기는 것으로 드러납니다([공인 주소와 DNS](./runbook.md#공인-주소와-dns)).

## 기한이 있는 항목

| 항목 | 기한 | 할 일 |
|---|---|---|
| [`.trivyignore.yaml`](../../.trivyignore.yaml)의 CVE-2026-146838(`libc6`) 예외 | **2027-01-23**(UTC 00:00이 지나면 제거) | Debian 13 수정판이 나오면 `web.Dockerfile`의 `libc6` 하한을 올리고 예외 제거. 없으면 기한 뒤 취약점 검사가 다시 차단하며, 연장은 승인이 필요. [검사 문서](../vulnerability-scanning.md) |
| TLS 인증서 | Caddy가 자동 갱신. 남은 날수 30일 미만이면 스모크 실패 | [인증서](./runbook.md#인증서) |
| 서명 CA(사용하는 경우) | CA는 문서의 생성 명령이 3650일, 발급하는 리프 인증서는 365일. CA 잔여가 365일 미만이면 발급 API가 503 | 만료 1년보다 앞서 [순차 교체](./signing-ca.md#순차-교체) |
| 공급망 OSV 스냅샷(사용하는 경우) | 봉인할 때 지정한 `--expires-at` | 만료 전에 다시 봉인. [게시 신뢰 정책](../p4-validation/publishing-trust-policy.md) |
| `LEGACY_APP_ORIGIN_UNTIL`(호스트 전환 때만) | 전환 때 정하는 UTC 시각. 전환 전에는 비움 | [환경 예시](../../infra/enterprise/install/.env.prod.example) |
| DB 백업 덤프 | 30일 뒤 만료 | 더 오래 필요한 복구 지점은 만료 전에 판단. [백업 대상](./backup.md#무엇을-백업하나) |

`.trivyignore.yaml`, `docs/`, `infra/`, `contracts/`, `.github/`, `scripts/`를 검색해 찾은, 저장소에 날짜가 고정된 만료는 첫 행 하나입니다. 호스트와 외부 서비스에만 있는 자격 증명의 만료는 확인하지 않았습니다.
