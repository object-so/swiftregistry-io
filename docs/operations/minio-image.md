# MinIO 이미지 게시

`minio-artifact.yml`은 고정 producer·consumer의 TLS 테스트 1건과 실제 이미지 OS25/Go253의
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

## 기존 package identity 확인

저장소 `object-so/swiftregistry-io`(ID `1272325479`)의 `main`에서 패키지 메타데이터만 조회할 수 있습니다.
조회는 `packages: read`를 사용합니다.

```bash
gh workflow run minio-artifact.yml --ref main -F inspect_package=true
```

게시 대상은 기존 복구 의존성 `object-so/swiftregistry-io-minio`의 package ID `16339864`로 고정한다.
고정 org API 경로의 HTTP200, 정확한 ID·이름·`container` 타입·owner `object-so`·private visibility를
모두 요구한다. 404는 새 package 생성 허가가 아니며 삭제·재생성으로 ID가 달라지면 게시를 거부한다.
새 ID의 등록은 별도 근거·독립 보안 검토가 필요하고 기존 운영 미러를 삭제하지 않는다.

2026-10-30 같은 REST API2022-11-28의 실제 CI `GITHUB_TOKEN` 응답은 private package의
ID·이름·타입·owner를 제공했지만 repository 객체를 생략했다. 같은 시점 운영자가 기존 인증으로
조회한 응답은 repository `object-so/swiftregistry-io`, ID `1272325479` 연결을 제공했다.
이 차이는 CI가 현재 repository 연결을 직접 확인했다는 증거가 아니다. repository 객체가 제공되면
ID와 full_name이 둘 다 정확해야 하고, 모순되거나 불완전한 객체는 거부한다. null/생략인 경우에만
나머지 고정 리소스 조건 전체 일치로 동일 기존 package의 신원을 검증한다. 새 PAT·시크릿·권한은 추가하지 않는다.
운영자는 게시·설정 변경 전에 현재 연결을 가용한 권한으로 대조하고, 연결 변경 시 재검토한다.

수동 main 게시 job은 검증된 Python SDK 준비 뒤 `--check-destination`으로 이 읽기 전용 검사를
먼저 실행하며, 실패하면 무거운 native build를 시작하지 않는다. 게시 helper의 게시 직전 같은 검사도
유지한다. 초기 출력의 `publication_gate_passed:false`는 대상 식별만 했음을 뜻하며 source/TLS/SCA,
현재 main CI, 라이선스·동일 이미지·태그 무덮어쓰기·push digest·회수 등 나머지 게이트를 대신하지 않는다.
초기 확인과 게시 사이의 외부 package 변경을 서버에서 원자적으로 잠근다는 보장도 하지 않는다.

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
이미지 검증과 Python probe는 발행 없는 실행에서 각각 배정됩니다. 실제 게시 job은 두 probe와
main metadata preflight가 성공한 뒤 같은 SDK를 새로 검증해 사용합니다.
producer의 Go build context에는 고정 recipe·patch·회귀 파일만 복사하므로 이 SDK나 인증 파일을 넣지 않습니다.

다운로드 크기·checksum 확인 전에는 추출/실행하지 않습니다. 같은 디렉터리의 파일을 덮어쓰지 않고,
기존 producer 경로의 성공·실패·취소 회수가 SDK도 제거합니다. 전역 PATH·호스트 Python·공용 SDK는 변경하지 않습니다.
이 검증은 실제 패키지 게시 권한·private visibility·digest 증거를 대신하지 않습니다.

## non-root producer

운영 Compose는 UID/GID 10001 digest `105460c9…c1f6`(producer `58c3ab0b…`)을 사용한다. CI와 개발 Compose는 아직 digest7142다.
기존 root 볼륨의 운영 전환은 `pipeline-tiers.md`의 «MinIO·Caddy non-root 전환»을 따르며, pin 변경만으로 전환 완료로 세지 않는다.
새 recipe는 UID/GID10001의 계정과 home을 만들고 `/data`를 해당 계정 소유·0700으로 준비한다.
Go 원본·패치·의존성·컴파일 조건은 유지한다. producer SHA와 recipe checksum은 후보 commit을
확정한 뒤 함께 고정하며 기존 published tag를 덮어쓰지 않는다.

native 검증은 먼저 별도 인증서나 명령 override 없이 이미지의 기본 HTTP 기동을 확인한다.
이후 TLS fixture에서는 인증서를 `/certs`에 read-only로 전달하고 `--certs-dir /certs`를 명시한다.
private key는10001 소유·0600을 유지하고 public CA만0644로 둔다. 이미지의 기본 User뿐 아니라
실제 PID1의 real/effective/saved/filesystem UID가 모두10001인지 확인하고 기존 signed TLS·SCA를 실행한다.
기본 기동의 readiness 대기는30초 상한이며 실제 회귀 요청을 재시도하거나 job 상한을 늘리지 않는다.

기존 root 소유 운영 볼륨의 권한은 이 producer 작업에서 자동 변경하지 않는다.
소유 전환 뒤 객체 수·체크섬·참조와 새 UID의 읽기/쓰기, smoke 및 이전 이미지 rollback을 검증한다.
운영 데이터·TLS 키·백업은 임시 리소스가 아니며 검증 전에는 배포 완료를 선언하지 않는다.

## 소비자 pull 인증

CI와 개발 Compose의 서버 이미지는 `ghcr.io/object-so/swiftregistry-io-minio@sha256:7142ee987d77ee8eb48ef15567e7a1bd37fdaec160559ba46725cb6865335b27`이다.
운영 Compose는 위 non-root digest를 사용한다. 개발용 mc도 운영과 같은 기존 미러 digest를 사용한다.
두 이미지는 linux/amd64이며 ARM 개발 호스트는 amd64 실행 지원이 필요하다. 기존 운영 미러는 삭제하지 않는다.

CI server job의 `packages: read`와 서비스 `credentials`를 유지한다. 새 이미지도 이 저장소에 연결된 private 패키지다.
실제 해당 head CI의 pull·S3 테스트 성공을 확인하기 전에는 권한이 있다는 설정만으로 수용하지 않는다.
개발·새 운영 호스트에서는 두 패키지 읽기가 허용된 기존 인증 세션으로 먼저 이미지를 받는다.
이 준비와 애플리케이션 시작·운영 배포는 별도 단계이며, 에어갭 소비자는 검증한 이미지 bundle을 사용한다.

인증은 실행별 0700 디렉터리의 `DOCKER_CONFIG`에만 둔다. 원래 Docker daemon의 unix endpoint와 ID를 먼저 확인하고,
임시 설정에서도 같은 daemon인지 대조한다. 기존 context·전역 config·credential store를 복사하거나 변경하지 않는다.
`DOCKER_AUTH_CONFIG` 등 상속 인증 입력은 이 pull 세션에서 제외한다. 새 `config.json`은 0600으로 만들고
`{"auths":{"ghcr.io":{}}}`를 먼저 넣어 자동 native helper 탐색을 막는다. 검증한 Docker CLI29.9.2의
[config 로딩](https://github.com/docker/cli/blob/v29.9.2/cli/config/config.go#L155-L164)과
[ContainsAuth](https://github.com/docker/cli/blob/v29.9.2/cli/config/configfile/file.go#L136-L142) 동작에 결속한 절차다.
CLI 변경 시 다시 확인하며, helper가 선택되면 로그인하지 않는다.

토큰은 기존 인증 도구의 출력에서 Docker `login --password-stdin`으로만 전달하고 로그·인자·컨테이너에는 넣지 않는다.
호출자가 정한 상한 안에서 정확한 digest를 pull한 뒤 인증 디렉터리를 성공·실패·취소 경로 모두에서 지우고 부재를 확인한다.
강제 종료 잔여는 소유자·실행 상태를 대조한 해당 디렉터리만 회수한다. 전역 logout·prune이나 공용 인증 삭제는 하지 않는다.
개발은 준비된 로컬 이미지로 `make dev`를 실행하며, 운영은 배포 런북의 backup·고정 컨트롤러·smoke·rollback 게이트를 따른다.

## 현재 consumer의 TLS CI

CI server job은 먼저 기존 `swift build --package-path server --build-tests`를 실행하고,
`server-signed-tls.py`가 HTTPS fixture 안에서 기존 전체 `swift test --package-path server`를 실행한다.
공식 Caddy2.11.4 Linux amd64 archive를 크기17,238,873bytes와 SHA256
`527fbf917c39189a1e3b31d34fa955601680b2d5c8055d2a87b8b9588dec7bb9`로 검증한 뒤 regular binary만 읽는다.
호스트 도구를 설치하지 않고 job 안에서 Python3·OpenSSL과 Actions의 Node 실행 경로를 준비한다.

fixture는 현재 Caddy 정책의 역변환 일치를 확인하고, 일회용 CA/leaf와 fixture 주소만 사용한다.
인증서를 시스템 trust에 설치하거나 TLS 검증을 끄지 않는다. Node는 실제 GET/HEAD·바이트/no-store,
반복 익명 거부·서명 변조/만료·금지 경로·upstream failure 및 접근/오류 로그 정제를 검사한다.
upstream failure에는 소유한 non-listening loopback socket을 사용해 다른 프로세스로 연결되지 않게 한다.

S3ArtifactStore의 `signedDownloadURL` 구현과 S3SignedDownloadIntegrationTests 파일은 함께 있어야 한다.
기능 도입 전 revision은 HTTPS protocol fixture와 전체 기존 테스트의 근거만 남기며 signed consumer 통과로 표시하지 않는다.
기능이 있는 revision에서는 CA·public HTTPS/internal HTTP endpoint와 필수 flag를 테스트 프로세스에 전달한다.
전체 suite 이후 `--skip-build --filter S3SignedDownloadIntegrationTests.testSignedDownloadAndExpiryWithTLS`를
별도 실행해 정확한 XCTest1건·실패0·skip0을 요구한다. 0건·다른 클래스·중복 결과는 실패다.
전체 suite에 포함된 실행과 이 focused 실행은 별도 invocation으로 기록한다.

fixture는 전용 CI 서비스의 알려진 테스트 설정만 허용하고 실제 DB/S3 환경에서는 실행하지 않는다.
Caddy에는 fixture 설정만, Swift에는 CI 테스트 서비스 설정만 전달한다. 각 child와 다운로드·인증서·로그는
실행별 private 디렉터리에 두고 실패·취소에도 중지·회수한다. 삭제 실패는 job 실패이며,
운영 DNS/ACME·배포·private SwiftPM 검증은 별도다.

중단 잔여는 run/attempt가 들어간 디렉터리 이름과 owner.json을 대조한다. 이전 run 완료와 server job의
Stop containers 성공을 API로 확인한 뒤 로그 크기·SHA256을 step summary에 기록하고 회수한다.
진행 중인 실행은 보존하며, 소유권 불명·컨테이너 정리 미확인은 진단이 필요한 job 실패다.
Swift 출력은 실행 중 계속 전달해 강제 종료 전의 실패 근거를 CI 로그에 남긴다.

서명 테스트는 `SIGNED_URL_CA_FILE`을 자신의 명시적 TLS trustRoots에 사용한다.
고정 NIOSSL2.37.1의 [Linux 기본 CA 검색](https://github.com/apple/swift-nio-ssl/blob/407d82d5b6cc00e1c3fb83a81b1539b70c788c5e/Sources/NIOSSL/LinuxCABundle.swift)은
시스템 bundle 경로를 사용하므로 환경 변수로 기본 client의 신뢰 설정을 바꾼다고 가정하지 않는다.
시스템 trust와 실제 앱의 운영 S3_DOWNLOAD_ENDPOINT 설정은 이 fixture가 변경하지 않는다.

기존 전체 suite는 CI bucket `swiftregistry-ci-<실행 ID>-<시도 번호>`를 사용하고(`75d8502`부터이며 그 전에는
고정 이름 swiftregistry-artifacts였다), 서명 fixture는 signed-download-fixture를 사용해 객체 목록·GC·상태 검사의
데이터 간섭을 피한다. 새 bucket 이름을 쓴 CI 실행은 아직 없다.
