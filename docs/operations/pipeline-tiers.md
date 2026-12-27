# 배포 티어 계약

이 문서는 «무엇이 어디서 검증되고, 무엇이 언제 프로덕션에 나가는가»를 정합니다. 에이전트와 사람이 같은 규칙을
따릅니다. 이 문서는 control-plane에 속합니다. 변경과 배포에는 [실행 런북](../../AGENTS.md)의 해당 절을 적용합니다.

호스트 주소, 내부 경로, 시크릿 값은 이 문서에 적지 않습니다.

## 티어

| 티어 | 어디서 | 무엇을 | 통과 조건 |
|---|---|---|---|
| 1. `develop` | CI(push 실행) | 변경 필터가 요구한 lint, 서버 빌드·테스트, 웹 lint·build·test·e2e, 이미지 빌드 | 요구 job이 모두 success이고 `ci-success` 성공. 승급은 `scripts/promote-develop.sh`(`AGENTS.md` §6) |
| 2. `main` | CI(push 실행) | 1과 같은 검사를 승급한 SHA에 다시 | `ci-success` 성공 |
| 3. 릴리스 | `release.yml`(태그 push, 조직 공용 ARM64 러너) | SemVer 검증, 태그 SHA가 `origin/main` 최신 커밋과 같은지, 그 SHA의 main push 실행에서 `ci-success`가 성공했는지, changelog 절 추출, GitHub Release 생성 | **태그를 푸시하기 전에** 같은 조건을 직접 확인(`AGENTS.md`의 «Releases») + 워크플로 성공 |
| 4. 프로덕션 | 온프렘 호스트, `scripts/deploy-prod.sh` | 이미지 빌드, 스택 기동, 스모크 | `deploy <tag|origin/main>` 성공 |

개발·스테이징 서버는 없습니다. 3과 4 사이의 검증은 스모크 테스트가 전부이므로, 프로덕션에만 있는 조건(실제 데이터,
인증서, DNS)에 기대는 변경은 PR에서 격리 환경으로 먼저 확인하고 그 사실을 PR에 적습니다.

## 러너

조직 공용 러너 관리는 [AGENTS.md](../../AGENTS.md)에 따라 에이전트 읽기 전용으로 유지한다. 운영 Docker 격리 작업은 배포 준비 범위에서 제외한다. 배포 도구의 공유 데몬 검사 결과는 실제 실행 기록으로 남긴다.

- CI·릴리스의 실행 job에는 `runs-on.group: Default`와 job별 기존 라벨을 함께 지정한다. `object-so` 조직 공용 그룹의 러너만 배정된다.
  전용 그룹 배정·신규 러너·그룹 이동은 승급 조건에서 제외한다. GitHub 호스팅 fallback은 금지한다.
- 변경 감지와 server/web/docker-build, 릴리스 이미지 빌드는 X64 `pr-ci`, 제한된 lint/mcp는 X64 `light-ci`,
  `ci-success`와 릴리스 메타데이터는 기존 ARM64 러너인 shamshel(Linux) 또는 Mac mini(macOS)에서 실행한다. 대상 job의 `runner_group_name`과 `runner_name`으로 배정을 확인한다.
- 대기 중인 job은 GitHub Actions API의 `labels`와 조직 공용 `Default` 러너의 현재 라벨·상태·작업 여부를 대조한다.
  모든 라벨이 일치하는 온라인 러너가 해당 작업을 받을 수 있으며, 유휴 상태에서 배정된다. 공용 러너 설정은 바꾸지 않는다.
- 2026-10-27 측정에서 shamshel은 RAM1GB 미만, lilith는 디스크 여유약8GB여서 무거운 빌드를 배정하지 않았다.
  실행 전 재측정하며 lilith에서는 운영 데이터·시크릿을 테스트에 전달하지 않는다.
- Actions 원격 캐시·아티팩트는 사용하지 않는다. Docker 검증은 실행별 builder·이미지를 만들고 종료 시 삭제한다.
  checkout·의존성·테스트 산출물도 job 종료 시 회수하며 기존 운영·다른 프로젝트 리소스는 삭제하지 않는다.
- 서버 CI의 Redis `/data`는 64MiB, PostgreSQL `/var/lib/postgresql/data`는 512MiB 상한의
  `rw,nosuid,nodev,noexec` tmpfs를 사용한다. 테스트 데이터는 컨테이너 종료 시 제거되며 운영 데이터 마운트는
  바꾸지 않는다. tmpfs 사용량은 컨테이너 메모리에 포함되므로 실제 DB·Redis 통합 실행도 확인한다.
- 서비스의 실제 mount 유형과 소유 식별자를 실행 중 기록하고 종료 후 소유 자원 부재를 확인한다.
  `Stop containers` 성공이나 이름 필터 0건만으로 익명 볼륨 삭제를 추정하지 않는다. 과거 볼륨은 원래
  컨테이너와의 소유 근거 및 미연결 상태가 확인된 ID만 회수하고, 소유 미확인 볼륨은 보존·기록한다.
- 공유 러너·컨테이너는 완전 격리 경계가 아니다. 최소 권한·현재 head 리뷰·자격 증명 비지속을 유지한다.
- 외부 fork PR의 워크플로 실행을 승인하지 않고 자체 러너를 배정하지 않는다. `ci-success`는 실행 후 success여야 한다.

현재 작업·검증·승급 권한과 복구 조건은 [AGENTS.md](../../AGENTS.md)를 따른다. 승급·태그·배포는 각 단계에 해당하는 검증과 확정된 승인 범위를 적용한다.

## 프로덕션에 나가는 시점

| 경우 | 배포 | 승인 |
|---|---|---|
| 보안 갱신(의존성, 시크릿 처리) | 머지와 `main` CI 통과 뒤 **미완료 묶음의 변경이 섞여 있지 않을 때만** 배포한다(`git log <배포된 커밋>..origin/main`으로 확인). 섞여 있으면 `main`을 배포하지 않고 에이전트가 검증 가능한 별도 릴리스 경로를 판단해 기록한다: 보안 수정만 따로 내보내려면 배포된 커밋에서 갈라낸 브랜치와 그 커밋 자체를 검사하는 CI가 필요한데, 그 절차는 이 계약에 정해져 있지 않다 | 해당 릴리스의 승인 범위 확인. 미완성 main 그대로 배포 금지 |
| 묶음(페이즈)의 종료 | `CHANGELOG.md` 갱신 → 프리릴리스 태그 → 재배포 | 해당 릴리스의 승인 범위를 확인한다. 호스트 밖 백업이 가동되기 전에는 기능 묶음을 배포하지 않고 태그만 만든다 |
| 묶음 중간의 `main` | 배포하지 않는다 | — |
| 보류했던 배포를 푸는 경우 | 가장 최근에 끝난 묶음의 태그를 지정해 배포 | 보류 해제와 배포 범위 확인 |
| 현재 goal 밖의 기존 볼륨·데이터 삭제 | 하지 않는다 | 임시 리소스 회수와 구분 |

진행 중인 계획이 더 구체적인 규칙을 두면 그 계획의 `spec.md`가 이 표보다 우선합니다.

## 배포 규칙

현재 `AGENTS.md`의 위임 범위·기술 게이트와 아래 복구 선행 조건을 모두 충족한 후에만 운영에서 사용합니다. 문서·로컬 fixture 통과만으로 운영 복구 완료를 선언하지 않습니다.

이 계약은 검증된 이전 성공 배포가 있는 기존 설치의 정규 배포에 한정합니다. 구현·운영 런북·이 계약·활성 계획/명세가 main에서 정합되어야 합니다.
최초 설치·새 호스트 복구에는 정규 deploy를 사용하지 않습니다. 초기화·복구 절차와 실제 대상을 별도로 확정하지 않았다면 보류하며, 최초 성공을 가장해 checkpoint를 만들지 않습니다.

배포 호스트의 저장소에서 설치된 controller의 `deploy deploy <tag|origin/main>`을 사용합니다. 명시한 대상만
배포하며 `--no-build`·부분 서비스 인자는 받지 않습니다. 배포 권한과 승인된 태그 범위는 기존 규칙을 그대로 따릅니다.

공유 Docker 데몬에서 배포하기로 승인했다면 설치된 컨트롤러를 실행할 때
ACK_SHARED_DOCKER_DAEMON=1을 지정합니다. 배포 시 Docker 인벤토리와 데몬 ID를 확인합니다.
Docker 데몬에 접근할 수 있는 CI 작업은 운영 컨테이너와 시크릿에도 접근할 수 있습니다.
`docker compose`를 직접 부르거나 `up`·`smoke`를 따로 호출하는 것으로 정규 배포를 대신하지 않습니다.

`deploy`는 같은 Docker 배포 잠금을 쥔 채 다음을 수행합니다.

1. 추적·미추적 변경과 Git 상태 조회 실패를 거부합니다.
2. `secrets/.deployment`에서 마지막 성공 커밋과 일곱(기존) 또는 열 개의 시크릿 개정판 경로를 읽습니다. `HEAD`를 복구 지점으로
   추정하지 않습니다. 기록·커밋·개정판을 확인할 수 없으면 스택을 변경하기 전에 멈춥니다.
3. origin의 ref를 갱신하고 대상 SHA를 해석합니다. 대상 SHA의 `.github/workflows/ci.yml` **main push 실행**과
   해당 시도의 `ci-success`가 모두 완료·성공해야 합니다. PR 실행·다른 커밋·과거 성공 시도로 대체하지 않습니다.
4. 대상 커밋을 detached checkout하고 `HEAD`를 대조한 뒤 전체 스택을 빌드·기동하고 Caddy를 리로드합니다.
5. 잠금과 이전 시크릿을 보존한 채 환경 파일의 호스트 설정으로 스모크를 실행합니다.
6. 스모크 성공 뒤에만 배포 커밋·시크릿 조합 기록을 교체하고 이전 개정판을 정리합니다.

Caddy 검증·시크릿 준비 등 기동 전 검사에서 실패하면 이전 커밋만 복원하고 실행 중인 스택은 재기동하지 않습니다.
스택 기동을 시도한 뒤의 실패부터 이전 커밋·시크릿으로 복구 기동과 스모크를 수행합니다.

`git`·GitHub CLI `gh`가 배포 호스트에 필요합니다. `gh`는 github.com에서 이 저장소의 Actions 실행·job을 읽을 수
있어야 합니다. 조회 실패·CI 대기·체크 부재는 모두 배포 거부입니다. 이 스크립트는 로그인이나 권한 신설을 하지 않습니다.

### 최초 기록과 기존 설치

기록이 없는 설치는 자동 진행하지 않습니다. 실행 중인 이미지의 revision 등 검증 가능한 자료로 실제 성공 배포 커밋과
시크릿 조합을 확인하는 운영 전환이 필요합니다. 체크아웃의 `HEAD`만 보고 기록을 만들어서는 안 됩니다.
`secrets/.deployment`는 첫 줄에 커밋 SHA, 다음 일곱 줄에 `postgres_password`, `minio_root_user`,
`minio_root_password`, `s3_access_key_id`, `s3_secret_access_key`, `token_hash_pepper`, `database_url` 순서의
개정판 절대 경로를 담습니다. 값 자체는 담지 않습니다. 파일은 root 또는 배포 사용자 소유의 0600(또는 0400),
개정판은 비root 컨테이너도 읽을 수 있도록 같은 소유자의 0444 일반 파일이어야 합니다. 환경 파일과 `secrets/`는 저장소 밖에 두고 보호·백업합니다.

F5부터 기존 일곱 경로 뒤에 `toss_secret_key`, `toss_webhook_security_key`, `billing_key_encryption_key`
경로를 순서대로 추가합니다(SHA 포함 11줄). 기존 SHA+7경로(8줄)도 읽습니다.
`BILLING_ENABLED`가 `true`가 아니고 키가 비어 있으면 `disabled`라는 비밀이 아닌 표식을 같은
0444 개정판 파일로 만듭니다. 서버는 결제 비활성 상태에서 이를 읽지 않습니다. 원본 값은 환경 파일의
`TOSS_SECRET_KEY`, `TOSS_WEBHOOK_SECURITY_KEY`, `BILLING_KEY_ENCRYPTION_KEY`에서 읽으며,
컨테이너에는 대응하는 `*_FILE` 경로만 전달합니다. 암호화 키 값은 32바이트의 base64 텍스트입니다.
결제 활성화 시 세 값 모두 필수이며 누락되면 스택 기동 전에 거부합니다.
기존 7경로가 모두 같고 결제가 꺼진 최초 10경로 확장만 코드 변경과 함께 허용합니다.
기존 기록으로 rollback하면 기존 7경로를 복구하고, 확장 기록에서는 10경로와 실제 읽기 전용 bind를 대조합니다.
확장 뒤 실제 키 설정은 마지막 성공 커밋에서 별도 시크릿 회전으로 수행한 뒤 결제를 활성화합니다.

설치기는 `deploy-prod.sh`와 `deploy-runtime-baseline.py`를 함께 보관하므로 F5 컨트롤러를 새로 설치해야 합니다.
`NEXT_PUBLIC_TOSS_CLIENT_KEY`는 공개 빌드 인자이며 변경 시 웹 이미지를 다시 빌드합니다.
`LEGAL_PUBLISHED`는 웹 런타임에 환경 파일에서 전달합니다.

코드 변경과 시크릿 회전은 같은 배포에서 하지 않습니다. 회전은 마지막 성공 커밋을 대상으로 먼저 수행하고 확인한 뒤
새 코드 태그를 배포합니다. DB 역할 비밀번호처럼 서비스 내부에도 저장되는 값의 회전·복구는 별도 절차가 필요합니다.
`TOKEN_HASH_PEPPER` 회전은 기존 토큰·세션을 무효화하므로 단순 자동 되돌리기를 전제로 하지 않습니다.

파일 secret의 원본 경로만 바꾸면 Compose가 기존 마운트를 유지할 수 있습니다. 래퍼는 시크릿 개정판 경로가
바뀌는 전체 기동에 `--force-recreate`를 적용하고, 그 기동이 실패해 이전 개정판으로 복구할 때도 재생성합니다.
따라서 시크릿 회전은 전체 스택 재시작을 포함합니다. 코드만 바뀌고 시크릿 경로가 같으면 이 옵션을 추가하지 않습니다.

### 불변 환경 파일을 쓰는 배포

2026-12-27 [현행 호스트 유지 결정](../p2-host-org/infra-transition.md#현행-호스트-유지-결정)에 따라
운영 전환을 보류합니다. 아래 절차는 보관 방식과 접근 역할을 정하고 이전 버전의 조회·거부 및 복원을 검증한 뒤에만 적용합니다.
현재 app에 종료 시한을 지정하지 않고 새 보관소나 권한을 만들지 않습니다. 격리 시험만으로 운영 복구를 확인할 수 없습니다.

[#627](https://github.com/object-so/swiftregistry-io/issues/627)에서 운영 보관 방식이 승인되면, 실제 마지막 성공 배포에
사용했던 파일의 불변 버전 식별자와 SHA-256을 확인해 그 배포의 커밋·시크릿 개정판 기록 마지막에
`env-v1 <버전 식별자> <SHA-256>` 한 줄을 추가합니다. 기존 8·11줄 기록은 그대로 읽으며, 현재 환경 파일이나
Git HEAD로 이전 버전을 추정하지 않습니다. 승인된 보관 절차가 조회 응답의 버전과 배포 기록을 일치시킨 뒤
이전·대상 두 파일을 `secrets/.env-versions/<버전 식별자>`에 준비합니다. 식별자는 128자 이하의 영숫자·밑줄·하이픈을
사용합니다. `secrets/.env-versions`는 0700, 파일은 0400 또는 0600 일반 파일로 보호합니다. 실환경 파일은 배포 전용
비공개 경로에서만 다루고 승인된 절차로 회수합니다.

`deploy deploy`는 `PROD_ENV_VERSION`으로 대상 버전을 받아 기존 입력 파일과 준비된 대상 파일의 해시가 같은지
검증합니다. 대상 기동과 스모크에는 준비된 파일을 사용합니다. 이전 버전의 준비 여부와 해시는 변경 전에 확인하고,
자동 롤백 기동 직전에 다시 확인합니다. 파일이 없거나 해시가 다르면 이전 스택을 기동하지 않고 성공 기록과 복구 원장을
보존합니다. 롤백 스모크는 이전 환경 파일의 호스트를 사용합니다. 새 버전은 기존 커밋·시크릿 개정판과 함께
스모크가 끝난 뒤에만 기록합니다. `up`은 버전이 기록된 배포에서 사용할 수 없습니다.

보관소 승인, 접근 역할과 암호화 키 관리, 실제 스토리지에서 해당 버전을 조회하는 작업은 위 절차의 선행 조건입니다.
운영 파일을 기존 성공 기록에 연결할 근거가 없으면 호스트 전환을 보류합니다.

## 컨트롤러 설치

검증한 main 커밋의 깨끗한 checkout에서 설치합니다. destination의 부모는 미리 존재하는 root/실행자 소유의 안전한 디렉터리여야 하며,
새 destination은 checkout 밖이어야 합니다. 아래 경로와 `DEPLOY_TAG`는 실제 검증한 대상으로 지정합니다.

```bash
controller_dir="/absolute/private-parent/controller-<verified-full-SHA>"
python3 scripts/install-deploy-controller.py "$controller_dir"
: "${DEPLOY_TAG:?검증된 태그 또는 origin/main을 지정}"
"$controller_dir/deploy" deploy "$DEPLOY_TAG"
```

설치 성공은 배포 승인이 아니며 다음 절의 모든 선행 조건이 필요합니다. 이후 checkout에 installer가 없는 옛 버전으로
돌아가도 같은 launcher를 사용합니다. repository 내부 wrapper의 정규 `deploy` 직접 호출은 거부합니다.

## 배포 전 호환성과 컨트롤러 검증

스키마 변경 뒤 이전 바이너리를 다시 실행해도 되는지와, 대상 checkout·복구 뒤에도 배포 컨트롤러를 재호출할 수 있는지를 사전에 검증해야 합니다.
컨트롤러는 `scripts/install-deploy-controller.py`로 검증된 깨끗한 커밋에서 checkout 밖의 새 전용 디렉터리에 설치합니다.
설치기는 커밋의 배포·스모크·runtime baseline 검증·non-root 전환 스크립트와 source-commit 기록을 보관하고, 저장소 경로를 고정한 `deploy` launcher를 만듭니다.
기존 디렉터리·심볼릭 링크 경유·안전하지 않은 소유권/권한·dirty checkout은 거부하며 스택은 기동하지 않습니다.
대상·복구 checkout에 스크립트가 없어도 설치된 같은 컨트롤러와 스모크를 재호출합니다. 업그레이드는 새 디렉터리에 설치하며
진행 중인 배포가 사용하는 번들을 덮어쓰거나 삭제하지 않습니다. 설치된 번들은 일회용 테스트 자원이 아닌 운영 결과물입니다.

스키마 호환성은 아직 이 컨트롤러가 검증하지 않습니다. 대상 migration이 이전 바이너리와 호환되지 않거나 이를 입증할 수 없으면,
자동 코드 rollback을 전제로 호출하지 않고 기존 승인 범위의 스키마별 복구 절차를 먼저 확정합니다.
스키마 검증·이전 성공 checkpoint·격리 Compose/운영 실증을 충족하기 전에는 정규 배포를 활성화하지 않습니다.

## 되돌리기

새 작업 임대 스키마를 도입한 버전에서 임대 개념이 없는 이전 버전으로 돌아갈 때는, 실패한 스택의 워커를 잠금 안에서 먼저 중단합니다.
PostgreSQL을 읽기 전용으로 검사해 미완료 임대가 있거나 상태를 읽지 못하면 기존 워커를 다시 올리지 않고 baseline을 보존합니다.
만료된 임대도 미완료로 취급합니다. 공급사 호출 결과를 먼저 대사한 뒤 복구하십시오. 이전 버전은 nullable 열을 그대로 둔 채 실행할 수 있습니다.

기동을 시도한 뒤 기동·리로드·스모크가 실패하면 같은 잠금 안에서 기록된 이전 커밋을 checkout하고 이전 시크릿
개정판 경로로 전체 스택을 재기동·리로드·스모크합니다. 기동 전 같은 전역 잠금 아래 실제 9개 서비스 컨테이너에서
7개 이미지 역할의 로컬 image ID와 원본 named volume 5개(PG·Redis 포함)를 조회해 private baseline을 보존합니다.
종료된 migrate·minio-init도 정확히 한 개씩 존재하고 성공 종료했어야 하며, api·worker·migrate 이미지가 서로 다르면 거부합니다.
실제 시크릿 bind는 이전 checkpoint 경로와 일치해야 합니다. 최초 설치나 누락된 init을 태그에서 추정하지 않습니다.
containerd 이미지 저장소에서는 같은 태그로 다시 빌드하면 컨테이너가 실행 중이어도 태그가 없는 이전 이미지가 사라집니다.
그래서 빌드 전에 이전 서버·웹 이미지에 `:rollback` 태그를 붙입니다. 이 태그는 다음 배포 때 옮겨 가므로 따로 지우지 않습니다.
복구는 baseline image ID 및 원본 volume name을 Compose override로 고정하고 `--no-build --pull never`로 실행합니다.
secrets-init 도구 이미지만 정본 Compose 계약에 따라 기존 PostgreSQL 역할 image ID를 재사용합니다.
이미지·볼륨이 사라지거나 소유 메타데이터가 다르면 복구를 중단합니다. 대상 Compose의 PG·Redis·MinIO·Caddy volume 연결이 원본과 다르면 기동 전에 거부합니다.
baseline/override에는 시크릿 값이 없으며 성공 또는 확인된 복구 뒤 자기 파일만 지웁니다.
스택 변경 후 복구가 미확인인 경우에는 private baseline을 남겨 정확한 수동 복구 근거를 보존합니다.
대상 Compose `volumes` 항목 중 data mount의 subpath 및 그 데이터 경로를 가리는 상위·하위 추가 mount도 거부합니다. `tmpfs`, `volumes_from`, `PGDATA` 같은 환경 변수는 이 검사 범위가 아닙니다.
남은 원장이 있는 동안 `up`은 기동할 수 있지만 옛 시크릿 개정판을 지우지 않습니다.
원장 삭제 직전에도 같은 daemon과 실행 중인 exact lock 소유권 및 미해결 intent 부재를 확인하며, 확인 실패 시 원장을 보존합니다.
완료 hash는 자기 intent inode·권한·삭제 부재 확인 뒤에만 반환합니다. intent 회수 실패를 성공으로 삼키지 않습니다.
외부 조회 전 실행별 capture intent를 먼저 기록합니다. SIGINT·부분 기록 취소에는 intent/부분 원장을 남깁니다. baseline hash를 호출자가 받기 전에 취소되면 완료 미확정으로
기록하며, 남은 `.rollback-baseline-*` 원장이 있는 다음 deploy는 baseline을 위한 Docker 조회·대상 checkout·기동 전에 거부합니다.
재개하려면 이전 deployment/checkpoint hash, engine, 원본 CID/image/volume 및 secret ref 메타데이터를 원장과 대조하고,
해당 old lock이 종료됐으며 실제 스택이 변형되지 않았음을 확인한 뒤 그 exact lock ID의 intent/baseline/override 파일만
회수합니다. 다른 실행 원장은 보존합니다. 변형 또는 종료 여부가 미확인이면 원장을 지우지 않고 원본 baseline에 따른
복구·스모크와 잠금/daemon 상태 확인을 먼저 수행합니다. 이는 현재 위임 범위의 증거 기반 판단이며 추가 승인 대기를 뜻하지 않습니다.
 실패한 배포 명령은 복구가 성공해도 실패로 끝납니다.
배포 중 터미널이나 SSH 연결이 끊기면 배포를 중단하고 이전 배포로 되돌립니다. 정리와 롤백 출력은 연결 여부와
관계없이 `secrets/.deploy-finish.log`(0600, 다음 배포 때 덮어씀)에도 남습니다. 연결과 무관하게 끝까지 실행하려면 배포 호스트의 tmux 안에서 실행합니다.
이전 배포 기록은 성공으로 덮어쓰지 않습니다. 잠금을 잃었거나 복구 검증에 실패하면 자동 복구 성공을 주장하지 않고
수동 복구 필요 오류를 냅니다. 잠금 상실 뒤에는 다른 배포의 스택을 덮어쓰지 않습니다.
기록 확정 뒤 잠금 해제가 실패해도 명령은 오류로 끝납니다. 이미 확인된 배포는 되돌리지 않으며, 남은 잠금은
다른 배포가 실행 중이지 않은지 확인한 후 수동으로 처리합니다.

볼륨 삭제·prune·스키마 역마이그레이션·DB 역할 비밀번호 복구는 하지 않습니다. 스키마·외부 설정·서비스 내부 시크릿이
변경된 릴리스는 별도의 승인된 복구 절차가 필요합니다. 진단용 기존 `up`은 통합 배포의 기록·스모크 보증을 제공하지 않습니다.
되돌리기 결과와 미복구 항목은 해당 PR·이슈에 남깁니다.

이 baseline은 새 이미지의 인증·전송·load, 새 볼륨 전환, 업무 쓰기 이후 snapshot 복원 또는 checkpoint v2 전환을 구현하지 않습니다.
현재 #354의 격리 Compose·프로덕션 실증은 별도 수용 기준입니다. 계약 테스트의 성공을 운영 배포 성공으로 세지 않습니다.

## MinIO·Caddy non-root 전환

기존 root 소유 `miniodata`·`caddydata`·`caddyconfig`를 UID/GID 10001로 **제자리** 전환합니다. 볼륨 이름을 바꾸지 않으므로
target 검사와 baseline의 volume 대조를 그대로 통과합니다. baseline은 이미지와 볼륨 이름만 복구하므로, 데이터와 소유권은 이 절차의 스냅샷이 복구합니다.
H1 pin 이후의 compose는 전환되지 않은 볼륨을 entrypoint와 Caddy 사전 검증에서 거부하므로, 그 커밋의 첫 배포는 전환 배포여야 합니다.

```bash
snapshots="/absolute/private-parent/nonroot-snapshots"   # 저장소·SECRETS_DIR 밖, 0700
# 0. 정확한 H1 digest를 minio-image.md «소비자 pull 인증» 절차로 미리 받고 docker image inspect로 확인한다.
python3 -I scripts/deploy-nonroot-transition.py plan --snapshot-dir "$snapshots"   # 읽기 전용 드라이런
NONROOT_TRANSITION_SNAPSHOT_DIR="$snapshots" "$controller_dir/deploy" deploy "$DEPLOY_TAG"
```

H1을 쓰기 중단 구간 안에서 받지 않도록 0단계를 건너뛰지 않습니다. 전환 배포는 같은 잠금 안에서 baseline 기록과 target 검사, 이미지 빌드 뒤 다음을 수행합니다.

1. 볼륨 소유 상태와 여유 공간을 재조회합니다. `-backup-lock`이나 다른 컨테이너의 마운트가 있으면 아무것도 바꾸지 않고 거부합니다.
2. 쓰기 중단 경계: caddy → web → api → worker → minio 순으로 중지하고, 볼륨을 마운트한 실행 컨테이너가 0개임을 확인합니다. PostgreSQL·Redis는 유지합니다.
3. 볼륨별 tar와 내용 해시·숫자 UID/GID·mode·링크 manifest를 `<snapshots>/<lock ID>/`에 0400으로 저장하고, 볼륨을 다시 읽어 일치를 확인합니다.
4. 하위 항목을 먼저, 최상위를 마지막으로 소유권 전환하고 내용·mode 불변과 UID 10001의 쓰기를 확인합니다.
5. 일반 배포와 같이 기동·리로드·스모크·checkpoint를 수행합니다.

**실패 시 복원:** 전환이나 그 뒤 단계가 실패하면 이전 스택을 기동하기 전에 스택을 다시 멈추고 스냅샷을 복원해 manifest 일치를 확인합니다.
옛 root 이미지가 전환된 볼륨에 root 소유 파일을 만드는 혼합 상태를 막기 위한 순서입니다.
수정 시각은 manifest 대상이 아니며 복원 시 초 단위로만 보존합니다. xattr·ACL은 tar에 담지 않습니다.
복원은 첫 삭제 직전에 `restoring` 표지를 기록합니다. 표지가 있으면 스택을 멈춘 뒤 비교해, 현재 객체 파일이 스냅샷의 부분집합이고 다른 파일이 많아야 1개이며 그 파일이 스냅샷 내용의 앞부분일 때만 이어 갑니다. 나머지는 표지 뒤에 들어온 쓰기로 보고 거부합니다(종료 코드 3). 프로세스가 강제 종료되어 복원하지 못했다면 잠금을 확인하고, 볼륨을 잡고 있는 `*-nonroot-*` 헬퍼 컨테이너를 `docker ps -a`로 찾아 제거한 뒤
`python3 -I <controller>/scripts/deploy-nonroot-transition.py restore --execute --snapshot-dir "$snapshots" --secrets-dir <SECRETS_DIR> --run-id <lock ID>`로 복원합니다.

**전환 후 업무 쓰기 처리 기준:**

- 스냅샷과 기동 사이에는 2단계의 경계로 쓰기가 없습니다. 공개 경로는 5단계의 기동부터 열립니다.
- 복원 직전 `.minio.sys` 밖의 MinIO 항목이 스냅샷과 다르면 업무 쓰기로 판단하고 자동 복원을 거부합니다(종료 코드 3). 복원하면 그 객체를 가리키는 PostgreSQL 행이 고아가 되기 때문입니다.
  비교는 스택을 멈추기 전에 먼저 하므로 이미 쓰기가 있었다면 스택은 계속 서비스합니다. 이 경우 이전 스택을 기동하지 않고 볼륨과 baseline을 보존하며, 전환된 볼륨 위에서 원인을 고쳐 다시 배포하는 전진 복구만 합니다.
- `.minio.sys` 변경과 Caddy의 새 인증서는 버려도 복원을 막지 않습니다. 사용자 계정은 복구 기동의 minio-init이 다시 맞추고, 인증서는 재사용 또는 재발급됩니다(주당 발급 한도 소모 가능).
- checkpoint 확정 뒤에는 `committed` 표지를 기록하고 해당 스냅샷의 복원을 거부합니다. 이 시점 뒤의 쓰기가 사라지기 때문입니다. H1 pin 이전 커밋으로의 배포는 root 소유 파일을 만들므로 금지하며, 이후 배포는 해당 항목을 소유권 검사로 거부합니다.

### 전진 복구 절차

복원이 종료 코드 3으로 거부되면 helper가 수동 실행 때도 `--secrets-dir`의 `.nonroot-converted-unrestored` 표지를 남깁니다. 표지가 있는 동안 소유권 검사가 없는 H1 이전 compose의 기동과 이전 커밋으로의 자동 롤백을 거부합니다.
`secrets/.deployment`는 여전히 H1 이전 커밋을 가리키고 checkout도 그 커밋으로 돌아가 있으며, 원장 `.rollback-baseline-<lock ID>.*`가 남아 다음 `deploy`를 막습니다.

거부 메시지가 `stack still serving`이면 첫 번째 비교에서 멈춘 것이므로 스택은 그대로 서비스합니다. `stack stopped`이면 쓰기 중단 뒤의 두 번째 비교에서 멈춘 것이므로 caddy·web·api·worker·minio가 중지된 상태입니다.

1. 실패 원인을 고친 커밋(또는 실패한 대상 커밋)을 H1 이후 커밋 중에서 정하고 `git checkout --detach <커밋>`으로 옮깁니다. 스냅샷 복원은 하지 않습니다.
2. 환경 변수 없이 `"$controller_dir/deploy" up`으로 전체 스택을 기동하고 스모크를 확인합니다. 중지된 스택도 이 단계에서 H1으로 재기동됩니다.
3. 해당 잠금이 종료됐는지 확인하고 그 lock ID의 `.rollback-baseline-<lock ID>.*` 파일만 지웁니다.
4. main CI를 통과한 그 커밋을 환경 변수 없이 정규 `deploy`합니다. 성공하면 checkpoint가 확정되고 표지가 지워집니다. 이 배포가 실패해도 표지가 있어 롤백하지 않으므로 1단계부터 다시 합니다.
5. 원래 스냅샷을 다시 복원하지 못하도록 `python3 -I <controller>/scripts/deploy-nonroot-transition.py commit --execute --snapshot-dir "$snapshots" --run-id <원래 lock ID>`를 실행합니다.

### 재개 거부와 누락 파일 합치기

표지가 있는 재개가 거부되면 이전 복원이 이미 객체를 지웠을 수 있고 스택은 멈춰 있습니다. 메시지의 `missing`은 스냅샷에는 있지만 볼륨에 없는 객체 파일 수입니다. `restoring` 표지가 남아 있는 동안 `commit`은 거부되므로, **`missing` 값과 무관하게 전진 복구 전에 `merge`를 먼저 실행합니다.** 합치지 않고 H1을 올리면 지워진 객체를 잃은 채 서비스합니다.

1. 스택을 멈춘 채 두고 메시지의 `conflicting` 파일(표지 뒤의 쓰기)을 확인합니다. 이 파일들은 합치기에서 유지됩니다.
2. `python3 -I <controller>/scripts/deploy-nonroot-transition.py merge --execute --snapshot-dir "$snapshots" --run-id <lock ID>`를 실행합니다. 세 볼륨에서 없는 항목과 스냅샷의 앞부분뿐인 잘린 파일만 스냅샷에서 가져오고, 다른 파일은 덮어쓰지 않으며, 소유권을 10001로 맞춥니다. 가져온 항목이 스냅샷과 일치할 때만 `restoring` 표지를 지웁니다. `missing=0`이고 잘린 파일이 없으면 복사 없이 소유권만 맞추고 표지를 지웁니다.
3. 합친 볼륨은 스냅샷과 표지 뒤의 쓰기가 섞인 **혼합 상태**이며, helper는 이 정합성을 판단하지 않습니다. 위 전진 복구의 1~2단계로 기동합니다.
4. `commit` 전에 PostgreSQL의 아티팩트 행과 객체를 대조합니다. 불일치가 있으면 `commit`하지 않고 운영자가 판단합니다.
5. 일치하면 전진 복구의 3단계부터 진행하고 5단계의 `commit`으로 스냅샷을 닫습니다.

스냅샷에는 TLS 개인키와 MinIO IAM이 들어 있습니다. 자동 삭제하지 않으며, 배포를 수용한 뒤 운영자가 해당 lock ID 디렉터리만 지웁니다. 필요 공간은 세 볼륨 합의 110%와 1GiB 여유입니다.
MinIO·Caddy는 시작할 때마다 볼륨 전체의 소유권을 순회하므로 객체 수에 비례해 기동이 늦어집니다. 전환 뒤의 배포가 실패하면 baseline은 H1 이미지로 복구하며, root 이미지로 되돌아가지 않습니다.
새 볼륨이나 유실 후 다시 만든 Caddy 볼륨은 파일이 없을 때만 `caddy-volume-init`이 소유권을 준비합니다. 최초 설치 자체는 정규 deploy 범위가 아닙니다.

## 기록

배포할 때마다 다음을 PR이나 트래킹 이슈에 남깁니다: 배포한 커밋 또는 태그, 직전 성공 커밋, `deploy`의 종료 상태, 스모크 결과와 checkpoint 확정 여부,
실패 시 복구 결과와 잠금 상태. 호스트 주소와 시크릿 값은 적지 않습니다.
