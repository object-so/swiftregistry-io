# 아티팩트 GC 운영 전제

이 문서는 단일 온프레미스 Docker 데몬을 쓰는 배치에 한정합니다. 구현은 [#438](https://github.com/object-so/swiftregistry-io/pull/438),
남은 수용 기준은 [#163](https://github.com/object-so/swiftregistry-io/issues/163)에 있습니다.
문서나 운영 wrapper의 머지 승인은 실제 GC 실행·배포·권한 변경 승인이 아닙니다.

## 운영 상태

2026-11-02에 v0.14.2 `d0fb72e`에서 활성화했습니다. 최소 나이는 168시간입니다(소유자 결정). 자격 증명은 lilith의 `~/.swiftregistry-gc/`(0700)에 있고, MinIO 사용자와 정책 이름은 `swiftregistry-gc`입니다. 스케줄은 `infra/systemd/swiftregistry-artifact-gc.{service,timer}`입니다. 끄려면 `systemctl --user disable --now swiftregistry-artifact-gc.timer`를 실행합니다. GC 전용 실패 알림은 없습니다. 실패로 잠금이 남으면 이후 백업이 실패해 [백업 감시](backup.md#멈췄을-때-아는-방법) 메일로 드러납니다. 잠금을 남기지 않은 실패(예: 잠금 획득 전 사전 점검 실패)는 `journalctl --user -u swiftregistry-artifact-gc`에서 확인합니다.

## 활성화 전에 남길 근거

- GC 구현과 이 운영 경로를 포함하는 **승인된 릴리스**가 배포돼 있어야 합니다. 진행 중인 Phase 14 main이나
  GC가 없는 v0.13.0을 대신 쓰지 않습니다. 배포 SHA·해당 커밋의 main push `ci-success`·서비스 이미지 ID와
  복구 지점을 [배포 계약](pipeline-tiers.md)에 따라 확인합니다. [#354](https://github.com/object-so/swiftregistry-io/issues/354)의
  trusted controller 구현·설치와 기존 운영 baseline checkpoint 전환은 수용됐지만, 이것으로 GC 포함 새 릴리스의
  정규 배포·smoke나 GC 운영 활성화를 대신하지 않습니다.
- 모든 publisher가 durable publishing/deleting claim을 사용해야 합니다. 구버전 API·진행 중인 publish·수동
  업로드·외부 writer를 배포 또는 차단·drain한 근거가 필요합니다. `--writers-fenced`는 확인 진술일 뿐 이를 증명하지 않습니다.
- 실제 백업 타이머가 실행하는 사본도 이 변경의 `backup-prod.sh`여야 합니다. 저장소 파일만 바꾸고
  호스트 사본을 그대로 두면 실패 후 잠금 보존 규칙이 적용되지 않습니다. [사본 배치](backup.md)를 확인합니다.
- 백업과 GC가 **같은 Docker 데몬·같은 `BACKUP_COMPOSE_PROJECT`·같은 아티팩트 버킷**을 사용해야 합니다.
  기본 프로젝트는 `swiftregistry-prod`입니다. 다른 호스트·클러스터·별도 스케줄러의 GC나 직접 worker 실행을 허용하지 않습니다.
- 소유자가 승인한 양수의 최소 객체 나이를 정합니다. 기본 보존 기간은 없습니다. grace만으로 진행 중인
  publisher나 백업을 보호할 수는 없습니다.
- 전용 GC 주체에 대상 아티팩트 버킷만의 `s3:ListBucketVersions`, `s3:GetObjectVersion`,
  `s3:DeleteObjectVersion` 권한을 준비하고 실제 버전별 요청을 확인합니다. MinIO는 versionId가 있는 단건 DELETE에도 `s3:DeleteObject`를 요구합니다(2026-11-02 실측: 없으면 403, 추가 후 204). API 주체의 삭제 권한은 넓히지 않습니다.
  IAM·시크릿 프로비저닝은 이 wrapper가 수행하지 않습니다. 현재 goal의 위임 범위와 기술 게이트를 따르며,
  실제 자격 증명·운영 대상·필요 권한을 추정하거나 만들어내지 않습니다.
- 호스트 밖 백업과 복구 실증·여유 공간을 확인하고, GC wrapper의 stdout/stderr 수집과 실패 알림을 준비합니다.
  용량이 부족하면 임의 prune·객체 삭제로 해결하지 않습니다.

이 전제의 근거가 없으면 실행하지 않습니다. 이 문서는 그 근거를 대신하지 않습니다.

## 실행 경로와 백업 배제

승인된 환경에서 운영 진입점은 `scripts/gc-artifacts-prod.sh --minimum-age-hours <승인된-양수-소수시간> --writers-fenced`입니다.
숫자는 양수의 십진 표기로 지정합니다. 명령의 실제 파싱·오류 처리는 wrapper와 worker 테스트에서 검사합니다.

wrapper는 Bash 진입점과 같은 디렉터리의 `gc-artifacts-prod.py`(Python 3 표준 라이브러리)를 사용합니다.
두 파일을 검증한 동일 커밋에서 checkout 밖의 소유·비공개 디렉터리에 함께 배치합니다. wrapper는 스스로 설치하거나 예약하지 않습니다.
예약 실행은 `infra/systemd/swiftregistry-artifact-gc.{service,timer}`가 맡으며, 유닛은 `~/.local/share/swiftregistry/`의 사본을 실행합니다.

전용 호스트 파일 `GC_ACCESS_KEY_ID_FILE`, `GC_SECRET_ACCESS_KEY_FILE`을 명시해야 합니다.
각 파일은 호출 사용자 소유의 hard link 없는 regular file이며 group/other 권한이 없어야 합니다(예: 0600).
경로 및 부모의 symlink, 다른 사용자 소유 부모, group/other 쓰기 가능 부모를 거부합니다.
root 소유 sticky 임시 디렉터리는 허용하되 그 아래는 private 디렉터리를 사용합니다.
내용은 UTF-8 1~2048바이트이고 CR/LF/NUL 등 제어 문자를 포함할 수 없습니다. 파일 끝 개행도 거부합니다.
공백·따옴표·backslash는 보존합니다. 두 파일이 없거나 API access-key ID와 같으면 잠금 전에 실패하며
기존 API 안에서 GC를 실행하는 fallback은 없습니다. API의 access-key ID만 비교하고 API secret은 읽지 않습니다.
API가 ID 파일을 쓰면 호스트 경로의 현재 값만 믿지 않습니다. 같은 FD에서 최대 2048바이트와
수정 중이 아닌 fstat revision을 함께 읽고, API 실제 마운트의 device/inode/nanosecond mtime과 대조합니다.
API 시작 뒤 수정됐거나 prepare 중 binding이 바뀌면 거부합니다. API의 root/실행자 소유 read-only revision
(예: 0444)은 허용하고 secretEnv와 같이 끝 CR/LF만 제거합니다. 이 검증도 아래 불변 revision 계약을 전제로 합니다.

wrapper는 백업과 같은 Docker CLI 우선순위(`DOCKER_CONTEXT` → `DOCKER_HOST` → 현재 CLI config context,
`DOCKER_CONFIG` 경로 유지)로 대상을 선택한 뒤 local Unix endpoint와 engine ID를 고정합니다.
명시한 TCP/SSH 대상은 default daemon으로 fallback하지 않고 잠금 전에 거부합니다. 이후 모든 명령은 정리한 환경과
명시적 `--host`를 사용하며 실행 중인 API가 정확히 하나인지 확인합니다.
API 안의 `/app/RegistryWorker gc --help`는 `/usr/bin/timeout`으로 5초(강제 종료 여유 1초)에 제한합니다.
같은 읽기 전용 probe로 확인한 실제 UID가 0이면 거부합니다. GC용 파일을 읽을 USER는 배포 API와 같습니다.
배포된 정확한 image ID(`--pull never`)로 **별도 collector 컨테이너**를 생성합니다.
API의 `DATABASE_URL_FILE`이 가리키는 단일 read-only host file bind만 같은 파일로 매핑하며 DB 값은 읽거나 복사하지 않습니다.
collector를 시작한 뒤 GC 호출 전에 API와 collector가 실제 마운트한 DB 파일의 device/inode와 nanosecond mtime을
고정 이미지의 bounded GNU `stat`으로 비교합니다. API `StartedAt`이 준비 중 바뀌거나, 파일이 API 시작 뒤
수정됐으면(초 이하 정밀도 포함) 거부합니다. host 경로의 atomic replace로 API와 다른 DB를 여는 것을 막으며
내용은 읽거나 출력하지 않습니다. 필요한 `stat`이 없거나 metadata/timestamp가 불명확하면 GC를 호출하지 않습니다.
이 검사는 URL 자체나 API가 캐시한 연결을 읽어 동일성을 증명하지 않습니다. secret revision은 API 시작 전 확정한
불변 파일이어야 하고 GC 동안 편집·backdating·교체·배포/재시작을 하지 않는 계약을 함께 지켜야 합니다.
검사 이후 같은 inode를 수정하거나 시각을 조작하는 운영 변경까지 탐지한다고 주장하지 않습니다.
S3 endpoint/region/artifact bucket/path-style 메타데이터만 whitelist로 전달합니다.
호스트 0700 임시 디렉터리의 0600 envfile에는 `S3_ACCESS_KEY_ID_FILE`/`S3_SECRET_ACCESS_KEY_FILE`의
컨테이너 내부 경로만 넣습니다. idle PID1으로 기동한 collector에 전용 GC 키를 `docker exec -i` stdin으로
전달하고, collector private tmpfs의 0700 디렉터리·0600 파일에 기록합니다. 값은 명령 인자·wrapper 로그·
Docker `Config.Env`에 넣지 않습니다. seeding이 실패하면 GC를 호출하지 않습니다. 이후 같은 격리 PID namespace에서
`RegistryWorker gc`를 직접 exec하며 출력을 전달합니다. Docker socket 권한자는 컨테이너 안의 파일을 읽을 수
있으므로 이 방식은 Docker 관리자에 대한 비밀 격리가 아닙니다.
API/worker/Redis/auth/pepper의 다른 환경·시크릿·볼륨은 복사하지 않습니다.

collector는 API의 network namespace만 공유하고 별도 PID namespace에서 실행합니다.
read-only root filesystem, cap-drop ALL, no-new-privileges, CPU 1개·RAM 512MiB·PID 64개,
64MiB `/tmp` tmpfs를 적용합니다. 이미지의 implicit volume은 거부합니다.
전체 준비·실행 한도는 30분입니다. 주기 실행이 아닌 한 번의 sweep이 무한히 백업을 막지 않도록 정한 운영 상한이며,
큰 버킷을 끝까지 처리했다는 보장은 아닙니다. Docker 개별 제어는 최대 20초이고 정리에는 별도 최대 90초 예산을 둡니다.
한도 초과·신호·attach 연결 실패에는 owned collector를 강제 제거하고 파일을 지우되 **실패와 잠금 보존**으로 끝냅니다.
컨테이너 제거는 늦은 S3 DELETE 종료나 DB claim 복구의 증거가 아닙니다.
create 응답 유실 시 소유 label/name의 재조회 판단 기한은 30초입니다. 개별 Docker 제어시간을 포함한
전체 정리는 기존 90초 상한을 따릅니다.
늦게 등록된 정확한 소유 ID/image를 회수하고 부재를 대조합니다. 끝까지 생성 결과를 확인하지 못하면
빈 목록만으로 회수 완료를 주장하지 않고 `cleanup indeterminate`와 run UUID/collector 이름을 남기며 잠금을 보존합니다.
잠금 획득 응답이 유실되고 소유 잠금을 관찰하지 못한 경우에도 `lock acquisition indeterminate`와 run/name을
남깁니다. 외부 잠금을 자기 것으로 출력·삭제하지 않으며 뒤늦게 생긴 잠금도 자동 해제하지 않습니다.
그 뒤 등록될 가능성도 있으므로 같은 run/name을 실행 전 재대조하고 자동 재시도·전역 prune으로 우회하지 않습니다.

백업과 GC는 모두 Docker 데몬에서 `${BACKUP_COMPOSE_PROJECT:-swiftregistry-prod}-backup-lock`이라는 이름을
원자적으로 확보합니다. GC는 배포된 이미지 ID로 네트워크 없는 작은 대기 컨테이너를 만들며, 잠금의 자동 만료는 없습니다.
다른 작업이 잠금을 가지고 있으면 새 실행은 실패하며 다른 소유자의 컨테이너를 지우지 않습니다.

백업은 **DB dump → 객체 복사 → 성공 표지 작성 전체**, GC는 **목록 조회부터 삭제·클라이언트 종료 전체** 동안
잠금을 보유합니다. DB dump 뒤 live DB에서 참조가 사라진 객체도 그 덤프에는 필요할 수 있습니다. 객체 복사 전에
GC가 이를 삭제하면 복구할 수 없는 덤프가 되므로 두 작업을 겹치지 않습니다. 복사 순서나 객체 나이만으로 대체하지 않습니다.

백업은 성공 표지까지 완료했을 때, GC는 worker exec exit 0·idle PID1의 running/OOM 없음과 owned collector/임시 파일 회수를
모두 확인했을 때에만 정확한 소유 label·이름·이미지·ID를 대조한 자기 잠금 ID를 해제합니다.
실패·신호·연결 단절·호스트 프로세스 강제 종료는 완료 증명이 아니므로 잠금을 남깁니다. 이때 다음 백업과 GC도
막힙니다. 자동 재시도나 잠금 강제 삭제로 우회하지 말고 실패 알림을 처리합니다. 관리자에 의한 잠금 컨테이너 삭제나
데몬 장애까지 배제 장치가 방어한다고 주장하지 않습니다. 그런 사건 뒤에는 활성화 전제를 다시 확인합니다.
백업이나 GC 자체가 끝나도 잠금 해제에 실패하면 오류와 0이 아닌 종료 코드를 남깁니다. 완료된 데이터 작업을
0건이나 롤백으로 해석하지 말고, 남은 잠금과 실제 완료 기록을 함께 확인합니다.

## 건수와 실패 판정

worker는 확인된 DELETE 성공마다 `metric=artifact_gc_orphans_swept value=1` 이벤트를 내보내고,
전체 실행이 성공하면 `orphans_swept=N`을 기록합니다. 뒤 페이지나 claim 정리에 실패해도 앞서 확인한 증가 이벤트는 남습니다.
실패 실행에는 성공한 총 건수 로그가 없을 수 있으므로 이를 0건으로 간주하지 않습니다.

wrapper는 실행 run UUID를 한 번 기록하고, 소유권을 대조한 잠금의 full container ID와 같은 run UUID를 기록합니다.
실패·신호·응답 유실 뒤 확인된 소유 잠금 보존 시에도 ID/run을 남기므로 복구 대상을 연관 지을 수 있습니다.
외부 기존 잠금 취득 실패는 그 ID를 자기 소유로 출력하지 않습니다. 자격 증명·설정값·시크릿 경로는 출력하지 않습니다.

이 출력은 **wrapper의 stdout/stderr**입니다. `docker exec` 출력이 API 컨테이너의 기본 Docker 로그에 자동으로
수집된다고 가정하지 않습니다. 스케줄러·로그 수집기가 이 출력을 저장하고 증가 이벤트를 집계하는지 테스트 환경에서
확인한 뒤 연결합니다. 별도 metrics exporter·backend 수집은 구현 테스트만으로 입증되지 않습니다.

건수는 명시적 versionID로 확인한 **데이터 버전 삭제 요청 성공 수**이며 이전 버전도 포함합니다.
참조된 key의 버전과 delete marker는 보존합니다. 물리 공간 회수량을 뜻하지 않습니다.
Object Lock·삭제 권한 오류·버전 관리·수명 주기 정책은 실제 저장소 설정과 대조합니다. 이 경로는 백업 버킷을 지우지 않습니다.

## 종료 불명 복구

운영 잠금 컨테이너와 DB의 `deleting` claim은 서로 다릅니다. 하나를 해제해도 다른 하나가 복구되는 것은 아닙니다.
DELETE 오류·취소 후 `deleting` claim은 만료 없이 유지돼 새 publisher와 재삭제를 막습니다.

잠금이 남으면 소유 작업·컨테이너·실행 기록을 먼저 확인합니다. 백업 복사 컨테이너나 GC 프로세스가 여전히
실행 중인지, 원격 DELETE가 늦게 완료될 가능성이 남았는지 판정할 수 없으면 잠금을 유지합니다.
관련 writer를 막고 저장소·DB·보존한 백업의 참조 무결성, 실제 작업 종료와 복구 지점을 확인한 뒤에만
소유자가 승인한 대상 ID의 복구 절차를 수행합니다. 이름만 보고 컨테이너나 claim을 자동 삭제하는 명령은 제공하지 않습니다.

GC를 끄는 것으로 새 삭제는 막을 수 있지만 이미 실행 중인 DELETE가 취소됐다는 증거는 아닙니다.
구버전의 claim 미지원 publisher로 되돌리는 것도 안전한 롤백으로 가정하지 않습니다.


## 이번 경로의 범위와 남은 운영 수용

같은 호스트의 local Unix Docker daemon, private bind-file 기반 DB 설정, GC를 지원하는 non-root API 이미지에 한정합니다.
별도 daemon·클러스터·root API나 DB directory/volume 마운트는 지원한다고 추정하지 않습니다.
테스트의 fake Docker/파일·신호 회귀는 실제 DB/S3 삭제·권한·복구 증거가 아닙니다.
전용 IAM/MinIO 계정 준비, 호스트 최신 백업 사본 대조, GC 포함 릴리스 배포와 writer drain/fence,
최소 age 결정, 단발 실제 실행·intent/receipt·metric 수집·실패 복구 검증 후에 스케줄을 연결합니다.
운영 활성화 기록은 [운영 상태](#운영-상태)에 있습니다. 위 항목의 수행 근거는 이 문서에 적혀 있지 않습니다.
