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

## 게시 Python runtime

setup-python의 OS별 Python3.12.16 배포가 tabris에서 CPU ISA 오류로 실행되지 않은 실제 실패를 보존합니다.
호스트의 설치 상태를 가정하거나 공용 tool cache를 덮어쓰지 않습니다. 공식
[python-build-standalone release20261026](https://github.com/astral-sh/python-build-standalone/releases/tag/20261026)의
`cpython-3.12.16+20261026-x86_64-unknown-linux-gnu-install_only.tar.gz`를
67,921,566bytes 및 SHA-256 `6a79e922e50006b601f29e688407659da1c2b86ebcd4e9c7254cf234be8b89de`로 고정합니다.
[v2/v3/v4와 구분되는 GNU x86_64 target](https://gregoryszorc.com/docs/python-build-standalone/main/running.html)을 선택하되,
호환성을 이름만으로 추정하지 않고 실제 실행으로 확인합니다.

`publisher-python`은 packages 쓰기 권한 없이 sachiel·tabris 각각에서 private 실행 디렉터리에만 추출하고
Python exact version·격리 모드·SSL/registry TLS를 검사합니다. 출력 경로가 없으면 실패하므로 SDK step skip을
runtime 검증으로 세지 않습니다. 외부 fork와 잘못된 게시 ref에는 이 X64 probe도 배정하지 않습니다.
실제 게시 job은 두 probe와 main metadata preflight가 성공한 뒤 같은 SDK를 새로 검증해 사용합니다.
producer의 Go build context에는 고정 recipe·patch·회귀 파일만 복사하므로 이 SDK나 인증 파일을 넣지 않습니다.

다운로드 크기·checksum 확인 전에는 추출/실행하지 않습니다. 같은 디렉터리의 파일을 덮어쓰지 않고,
기존 producer 경로의 성공·실패·취소 회수가 SDK도 제거합니다. 전역 PATH·호스트 Python·공용 SDK는 변경하지 않습니다.
이 검증은 실제 패키지 게시 권한·private visibility·digest 증거를 대신하지 않습니다.
