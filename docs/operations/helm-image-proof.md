# Helm 테스트 이미지 빌드 검증

`Helm image proof (IMAGEBUILD ONLY)`는 현재 main의 실제 API·Worker 소스를 Linux AMD64 OCI
이미지로 빌드하는 수동 검증이다. Helm 설치, Kubernetes 실행, 배포 또는 릴리스의 완료 증거는 아니다.
관련 작업은 #128과 #125, Helm 차트 PR #450에서 계속 추적한다.

workflow가 기본 브랜치에 반영된 뒤 해당 main push의 `ci-success` 성공을 확인하고 실행한다.

```sh
gh workflow run helm-image-proof.yml --ref main
```

메타데이터 작업은 조직 공용 `Default`의 `[self-hosted, Linux, X64, pr-ci]` 러너에서 GitHub API만 호출한다.
저장소 `object-so/swiftregistry-io`의 ID `1272325479`와 현재 `main`의 SHA 및 push CI를 검증한다.
ARM64 작업의 AGENTS 허용 범위를 넓히지 않는다. 빌드는 tabris 자체 러너에
배정하며, 다른 컨테이너를 보존하고 CPU·가용 RAM·디스크 조건을 확인한 뒤 시작한다.
조건이 부족하면 중단한다. 호스팅 러너, Actions 아티팩트·원격 캐시 또는 레지스트리 업로드를
대체 경로로 사용하지 않는다.

기존 production Dockerfile과 소스를 그대로 사용하고, 일회용 공개 테스트 CA의 시스템 신뢰만
추가한다. 개인키는 빌드 컨텍스트에 넣지 않는다. 따라서 결과는 production PKI 검증을 대신하지 않는다.
빌드 제한은 120분, helper 정리 제한은 별도 180초이며 job 제한은 140분이다. 자동 재시도는 없다.

성공 판정에는 OCI blob 해시·descriptor·AMD64 플랫폼·API entrypoint·사용자·소스 revision·
provenance 검증과 소유 BuildKit 컨테이너·state volume의 부재 확인이 필요하다. 출력에는 제한된
메타데이터만 남기며 OCI 파일과 테스트 인증서·개인키·작업 디렉터리는 단계 종료 시 삭제한다.

빌드 wrapper는 helper의 argv와 원래 종료 상태를 유지하고, helper가 `SystemExit`로 바꾼 예외의
context도 확인한다. main source의 정적 검증 메시지·함수명/행 번호만 허용한 bounded stack을
private600 `build.failure.json`에 기록한다. 알 수 없는 동적 예외 메시지·명령 인자·URL·파일 본문은 출력하지 않는다.
실패·취소 시에도 outer recovery 전에 별도 진단 단계가 stderr를 최대64KiB만 읽어 크기/잘림 여부/허용된
오류종류와 최대1MiB ledger의 boolean·고정형식 ID·회수상태 요약을 builtin job log에 남긴다.
raw stderr·키·토큰·쿠키·인증 URL은 job log나 Actions artifact로 올리지 않는다.
강제 종료 전에 wrapper가 원인을 기록하지 못했다면 없는 stack을 만들어내지 않고 가용한 metadata만 남긴다.
이 진단은 빌드·회수 성공 판정을 대신하지 않는다. 정상 outer recovery는 raw 파일과 OCI/PKI를 지우며,
checkout의 형제 경로라는 사실만으로 진단이 영구 보존된다고 주장하지 않는다.

Docker 생성 요청의 결과가 불명확하면 빈 조회 결과를 회수 성공으로 판단하지 않는다.
bounded 재조회 후에도 확인되지 않으면 작업을 실패 처리하고 state와 ledger를 보존한다.
보존 위치는 canonical `GITHUB_WORKSPACE`의 부모 아래 `.helm-image-proof-state/`에 둔 실행별 private 디렉터리다.
checkout의 형제 경로이며 `RUNNER_TEMP` 밖이므로 runner의 임시 폴더 자동 정리로 ledger를 잃지 않는다.
소유 UID·0700·symlink 없음·경계를 검증하고, 다른 실행·프로젝트·SDK 디렉터리는 사용하지 않는다.
성공하면 해당 실행 root를 삭제하고 불명확한 실행의 root는 남긴다. 호스트 관리자에 의한 workspace
전체 삭제나 디스크 장애까지 복구 원장이 보존된다고 보장하지 않는다.
이전 root나 알 수 없는 항목이 남아 있으면 새 PKI·외부 명령·builder 생성 전에 차단한다.
해당 실행의 종료 상태와 owner·ledger·daemon을 대조해 복구한 뒤 재개한다. 활성 실행이나 소유권이
불명확한 항목은 자동 삭제하지 않는다.
소유 root 검증 후 개인키는 이 경우에도 먼저 제거한다. 수동 복구 CLI는 계산된 `RECOVERY_BASE`, `GITHUB_WORKSPACE`, `RUNNER_TEMP` 경계와 원래 owner.json을
검증한다. `RUNNER_WORKSPACE`는 필수가 아니며, 제공된 경우에만 checkout 부모와 일치하는지 대조한다. 재실행 전에 기록된 daemon ID·원본 container ID·소유 label·
state 이름을 대조해 잔여 자원을 회수한다. 다른 실행의 자원이나 공용 이미지를 삭제하지 않는다.

Kubernetes 수용에는 별도로 실제 이미지 import와 CRI digest 확인, API·Worker 실행, 네트워크 정책,
정상 패키지 발행·해결, PVC 재시작·복원·업그레이드 검증이 필요하다. 이 workflow 성공만으로
관련 이슈나 PR #450을 완료 처리하지 않는다.

Buildx의 `ls --format`이 같은 builder를 완전히 동일한 JSON으로 중복 반환하는 경우에는 모든 필드를 포함한 canonical JSON이 일치할 때만 하나로 취급한다. 같은 이름이라도 driver·node·endpoint 등 어느 필드든 다르면 모호한 상태로 거부한다. 단일 docker-container driver와 정확한 node 이름·개수 검증은 유지한다.

OCI export에는 실행별 `swiftregistry-helm-test:<run>` 이름을 지정한다. 이름 없는 export에서 BuildKit이 빈 in-toto subject를 생성하는 경우를 방지하며 레지스트리 push나 Docker 로컬 이미지 load는 수행하지 않는다. statement의 subject digest와 실제 runtime manifest 일치 검증은 유지한다.

2026-10-30 재측정에서 tabris는 8 CPU·낮은 load·가용 RAM 8GiB 이상과 고정 BuildKit 캐시를 확인했다. sachiel의 load 기준 초과 및 빌드 중 Docker 서비스 재시작 관측에 따라 이미지 검증을 재배치했다. 이는 고정 가용량 보장이 아니며 각 실행의 기존 CPU/load·RAM·디스크 사전 조건은 그대로 적용한다.
