# MinIO 이미지 게시

`minio-artifact.yml`은 고정 producer·consumer의 TLS 테스트 1건과 실제 이미지 OS25/Go252의
HIGH/CRITICAL 0건을 확인합니다. 일반 PR·main push 검증에는 패키지 쓰기 권한이 없습니다.

게시 기능이 main에 통합되고 그 SHA의 main push `ci-success`가 성공한 뒤에만 수동 실행합니다.

```bash
gh workflow run minio-artifact.yml --ref main -F publish=true
```

ARM64 사전 검사는 현재 main SHA와 정확한 `ci-success`·전체 CI job 완료를 확인합니다.
잘못된 ref나 미완료 CI는 실패하며, 무거운 게시 job에 러너를 배정하지 않습니다. 게시 job은
조직의 Linux X64 `pr-ci` 풀만 사용하고 macmini·호스팅 러너·Actions 아티팩트·원격 캐시는 사용하지 않습니다.
기존 검증 step을 그대로 다시 실행하며, 모든 검사가 통과한 같은 candidate를 게시합니다.

대상은 이 저장소와 연결되는 `swiftregistry-io-minio` 패키지의 `producer-<전체 producer SHA>` 태그입니다.
기존 원격 태그·로컬 게시 태그는 덮어쓰지 않습니다. 기존 패키지가 다른 저장소 소유이거나 비공개가 아니면
게시하지 않으며, 기존 운영 미러·버전·visibility는 바꾸거나 삭제하지 않습니다.

새 개인 토큰을 저장하지 않습니다. main 수동 게시 job만 `packages: write`인 `GITHUB_TOKEN`을 사용합니다.
토큰은 dependency 컨테이너에 넘기지 않고 Docker 로그인에는 표준 입력으로만 전달합니다.
인증 설정은 실행별 0700 임시 디렉터리에 두고 성공·실패에 모두 지웁니다. job 중단 잔여 디렉터리는
run/attempt 상태를 대조하는 기존 회수 단계가 처리합니다. Docker 정리 오류가 있어도 현재 인증 파일 정리를 먼저 시도합니다.

게시 helper는 source/license 일반 파일의 SHA-256과 검증한 recipe·패치의 일치를 확인합니다.
이는 추적 근거이며 별도 법적 배포 의무의 충족 판정을 대신하지 않습니다. push가 반환한 digest와
인증된 registry HEAD의 digest가 일치해야 결과를 냅니다. 이미지 ID와 registry manifest digest를 같은 값으로 가정하지 않습니다.
반환된 digest를 확인한 뒤 운영·CI image pin은 별도 검토·기술 게이트를 거쳐 변경합니다. 이 job은 배포하지 않습니다.

취소·push 오류·digest 불일치는 게시 성공으로 세지 않습니다. push 중 연결이 끊기면 원격 결과가 불명확할 수 있으므로
같은 태그를 무조건 다시 push하거나 지우지 말고 기존 digest·source를 조사합니다. 정리 실패도 완료가 아닙니다.
게시된 결과물은 보존하고, 이번 실행의 추가 로컬 태그·컨테이너·볼륨·네트워크·캐시·인증 파일만 회수합니다.
외부의 수동 태그 변경까지 막는 서버 측 불변성을 주장하지 않습니다. workflow 내 게시 직렬화와 기존 태그 검사,
최종 digest pin을 함께 사용합니다.

2026-10-28 확인 시 GHCR 컨테이너 이미지 저장·전송은 무료입니다. 게시 전에 현재 정책을 재확인하고
유료 기능을 켜지 않습니다. [공식 비용 정책](https://docs.github.com/en/billing/concepts/product-billing/github-packages),
[workflow 인증·저장소 연결](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry)을 따릅니다.
