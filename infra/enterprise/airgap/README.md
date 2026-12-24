# Enterprise 에어갭 번들 계획

관련: [#130](https://github.com/object-so/swiftregistry-io/issues/130),
[Compose 설치 절차](../install/README.md), [Helm 차트](../../helm/swift-registry/README.md).
반입·검증·설치·업데이트의 계약 초안이며 번들 생성기나 오프라인 설치기가 구현됐다는 뜻은 아니다.
Phase 14 종료·고객별 승인·아래 미구현 경계를 해소하기 전에는 운영 번들을 발행하지 않는다.
Compose와 Helm의 이미지 목록은 저장소 시험으로 대조하지만, 번들 생성·서명·외부 전송·실제 반입은 실행하지 않았다.

```mermaid
flowchart LR
    Source[승인 릴리스와 잠금 의존성] --> Build[외부망 전용 빌더]
    Build --> Gate[플랫폼별 검증 / SBOM / 라이선스]
    Gate --> Sign[manifest 서명]
    Sign --> Media[승인 매체 / 반입 기록]
    Media --> Verify[기존 신뢰키로 서명 / 모든 파일 해시 검사]
    Verify --> Mirror[내부 레지스트리 / 패키지 저장소]
    Mirror --> Install[분리된 설치 검증]
    Install --> Promote[고객 운영자 승인]
    Promote --> Backup[별도 백업 / 분리 복구]
```

## 입력과 신뢰 경계

고객 운영자는 대상 OS/CPU, 내부 호스트·DNS·레지스트리·인증서 신뢰, 반입 책임자,
서명 신뢰키 지문과 키 폐기 목록, 백업 대상·보관 정책을 제공한다.
라이선스 발급·재배포 권한과 비용 조건은 소유자 확인이 필요하며 이 계획이 확정하지 않는다.
고객 IAM·DNS·시크릿 대상 변경이나 운영 설치는 별도 승인 범위다.

반입 번들 안의 공개키만으로 그 번들을 신뢰하지 않는다. 신뢰키 지문·유효 상태는 별도 승인 채널에서
미리 확보하고, 번들 서명은 manifest의 **정확한 바이트**를 검증한다.
검증 실패·만료/폐기 키·누락 입력에는 설치·이미지 load·차트 실행을 중단한다.
체크섬만 맞는 것은 발행자 인증을 대신하지 않는다.

## 번들 구성과 manifest 계약

반입 매체의 최상위에는 `manifest.json`과 그 detached signature를 **압축하지 않은 일반 파일**로 둔다.
payload archive를 풀지 않고 서명·해시 검증을 시작할 수 있어야 한다. 검증기는 manifest 크기·schema 한도도 적용한다.
manifest는 자신과 detached signature를
제외한 **모든 반입 파일**의 상대 경로·바이트 수·SHA-256·종류를 열거한다.
그 밖의 파일이나 중복 경로는 거부하고 필수 항목 집합과도 대조한다.
manifest/서명을 서로의 체크섬에 넣는 순환 구조를 만들지 않는다.

| 구성 | manifest에 결속할 정보 |
|---|---|
| 릴리스 소스 | 태그·정확한 commit·전체 checkout 재구성 자료. 정본 Compose·Dockerfiles·scripts·Caddy 설정을 포함 |
| 컨테이너 아카이브 | 원본 repository/index digest, 대상 platform, 플랫폼별 image/config ID, 아카이브 해시·크기 |
| 내부 미러 매핑 | 원본 digest → 내부 repository/digest, 각 플랫폼 image ID. 내부 반입 후 실제 결과로 검증 |
| Helm 자료 | `infra/helm/swift-registry` 차트를 묶은 tgz·차트 버전·필요한 이미지 전체 목록. 이 차트에는 하위 차트 의존성이 없음 |
| 패키지 자료 | scope/name/version·아카이브 checksum·서명/인증서 체인·전이 의존성 목록·고객의 반입 권한 |
| 설치 자료 | 비밀이 없는 템플릿·설치/업데이트/복구 절차·지원 도구 버전·대상 토폴로지 |
| 공급망 자료 | 플랫폼별 SBOM·스캔 결과와 조회 시점·라이선스/NOTICE·재배포 승인·서명자 식별자 |

환경 파일 원본, pepper, 비밀번호, 토큰, 개인키, Docker 로그인 설정, 운영 백업은 번들에 넣지 않는다.
실제 설정과 시크릿은 내부 설치 단계에서 생성·주입한다. 예제 값을 운영 기본값으로 승격하지 않는다.

## 이미지·서비스 목록의 정본

목록은 [production Compose](../../../docker-compose.prod.yml)와
[server Dockerfile](../../../infra/docker/server.Dockerfile),
[web Dockerfile](../../../infra/docker/web.Dockerfile)의 승인 릴리스 버전에서 추출한다.
Helm으로 설치할 때의 정본은 [차트 values](../../helm/swift-registry/values.yaml)이며, 고정 이미지 다섯 개의 참조와 digest는 Compose와 같다.
`scripts/tests/test_helm_compose_contract.py`가 Compose 서비스, Helm 값, 아래 표를 대조하고 하나라도 다르면 실패한다.
서버와 웹 이미지는 Compose에서는 빌드 산출물이고 Helm에서는 기본값이 비어 있으므로, 번들에 넣은 이미지의 digest를 설치할 때 지정한다.
환경 변수의 차이는 [차트 README](../../helm/swift-registry/README.md#compose-환경-변수와의-차이)에 있다.
현재 main의 이미지가 Phase 14 보안 게이트를 모두 통과했다고 가정하지 않는다.

| Compose 서비스 | Helm 값 | 필요한 아티팩트와 제약 |
|---|---|---|
| api / worker / migrate | `images.server` | 같은 `swiftregistry-server:prod` 빌드 산출물. release commit·platform·image ID와 연결 |
| web | `web.image` | `swiftregistry-web:prod`. 고객의 세 호스트·locale·내부 API URL이 build-time 값이므로 외부망에서 고객용으로 빌드 |
| postgres / secrets-init | `images.postgresql` | 정본에 핀된 PostgreSQL 이미지. 일회성 secrets-init도 목록에서 빼지 않음 |
| redis | `images.redis` | 정본 Redis 이미지 |
| minio / minio-init | `images.minio` / `images.mc` | 서로 다른 MinIO·mc 이미지. 서버만 반입하거나 floating tag로 대체하지 않음 |
| caddy / caddy-volume-init | `images.gateway` | 정본 Caddy 이미지. 일회성 caddy-volume-init도 같은 이미지를 사용함. 내부 CA·DNS·인증서 발급 경로와 클라이언트 신뢰 준비 |

최종 runtime 이미지를 반입한다. 내부망에서 Dockerfile을 다시 빌드해야 한다면 SwiftPM·pnpm 잠금 의존성,
모든 build stage 기반 이미지·패키지 저장소까지 별도 반입·검증해야 하므로 기본 설치 경로로 삼지 않는다.
amd64와 arm64는 각각 실제 빌드·스캔·기동 근거가 필요하다. index digest와 플랫폼 image ID를 혼동하지 않는다.

## 1. 외부망에서 생성

1. 승인된 태그·commit·CI·Phase 14 보안 게이트를 확인한다. 빈 디렉터리에 릴리스 입력을 고정하고
   기존 번들·운영 설정·백업을 덮어쓰지 않는다. 미릴리스 main이나 임의 최신 이미지를 반입하지 않는다.
2. 대상 플랫폼별로 runtime 이미지를 만들고 실제 서비스·헬스·아티팩트 접근을 검증한다.
   Web의 고객별 build-time 호스트를 확인한다. 이미지·소스·잠금 의존성·SBOM·스캔·라이선스의 연결을 기록한다.
3. 필요한 모든 컨테이너 이미지를 보존 형식으로 내보낸다. `docker image save`의 플랫폼 선택은
   API 1.48 이상이 필요하며, 지정 플랫폼이 저장소에 없으면 실패한다. 태그만 기록하지 말고
   실제 저장된 platform·image ID·아카이브 해시를 확인한다.
4. 전이 패키지를 포함한 실제 오프라인 fixture를 구성한다. `Package.resolved`만 복사하는 것으로
   소스 아카이브가 제공된다고 판단하지 않는다. 현재 차트에는 하위 차트가 없으므로 내부에서 `helm dependency update`를 실행하지 않는다.
5. 모든 파일을 manifest에 열거하고 비밀 유입을 검사한다. 승인된 서명자가 manifest를 서명하고
   분리 검증자가 기존 신뢰키로 서명·필수 파일·전체 해시·플랫폼·라이선스를 재확인한다.
6. bundle ID·릴리스·고객 대상·매체 식별자·서명자·검증 결과를 반입 원장에 남기고 승인된 경로로 전달한다.

생성·검증 도구는 후속 구현 대상이다. 절차만으로 실제 서명 번들이 만들어졌다고 기록하지 않는다.

## 2. 내부망 반입과 검증

1. 매체를 실행하지 않고 별도 반입 구역에서 검사한다. 기존 신뢰키 지문·폐기 상태와 대상 고객·platform을 먼저 대조한다.
2. manifest 서명을 검증한 뒤 모든 파일의 크기·SHA-256과 필수 집합을 대조한다.
   별도 checksum 파일·차트·스크립트·라이선스 자료도 manifest 밖으로 예외 처리하지 않는다.
3. 압축을 풀기 전 외부 포장 archive의 절대 경로·`..`·중복 경로·symlink/hardlink 탈출과
   파일 수·전체 크기 한도를 검증한다. 검증 전 설치 스크립트나 이미지를 실행하지 않는다.
   컨테이너 layer 내부의 정상 링크와 외부 포장 archive의 경로 정책은 구분한다.
4. 이미지 아카이브를 load한 결과의 platform·image ID를 신뢰된 manifest와 대조한다.
   원본 registry의 `RepoDigests`가 `docker load` 후 그대로 복원된다고 가정하지 않는다.
5. 승인된 내부 레지스트리로 미러링하고 실제 내부 digest와 플랫폼 ID를 재확인한다.
   원본→내부 매핑을 검증 기록에 결속한다. 태그가 같다는 이유로 동일 이미지로 인정하지 않는다.

서명 검증 도구 후보는 OpenSSL 3의 SHA-256 detached signature다.
`openssl dgst`는 Ed25519/Ed448 키를 지원하지 않으므로 그 키에 같은 명령을 적용하지 않는다.
서명 방식·키 형식·폐기/교체 절차를 검증 도구와 함께 확정하기 전에는 번들을 발행하지 않는다.
개인키나 비밀번호를 명령 인자·로그·번들에 넣지 않는다.

## 3. 오프라인 설치와 현재 미구현 경계

현재 production Compose와 [설치 프로파일](../install/README.md), Helm 차트는 에어갭 설치기가 아니다. 다음을 먼저 구현·검증해야 한다.

| 경계 | 필요한 후속 작업 |
|---|---|
| 외부 `repository@digest` | 내부 미러 매핑만 적용한 승인된 Compose/Helm 산출물. 원본과의 image ID·서비스 계약 동일성 대조 |
| 기본 `up`의 재빌드 | 검증된 사전 빌드 runtime 이미지로만 기동하는 설치 경로. 기존 배포·잠금·시크릿·복구 게이트를 우회하지 않을 것 |
| 외부 ACME·DNS·인증서 | 고객의 내부 CA/ACME·DNS 및 단말 신뢰. 공개 CA 접속 실패를 TLS 검증 해제로 우회하지 않을 것 |
| 패키지·JFrog·GHES | 내부 endpoint·자격증명·전이 의존성·서명 trust 준비 및 실제 지원 경로 검증 |
| Helm | 차트와 이미지 목록은 저장소에 있다. 내부 미러의 이미지 참조로 바꾼 values와 인터넷이 차단된 클러스터에서의 설치 검증이 남아 있다 |

검증된 프로파일이 나오면 격리된 시험 호스트에서 먼저 설치한다. 외부 DNS·HTTP·proxy CONNECT를
감시·차단한 상태로 인증·publish/resolve·비공개 다운로드·재기동을 확인한다.
정상 경로뿐 아니라 누락 이미지·패키지·잘못된 CA·서명 변조·권한 거부가 안전하게 실패하는지도 검증한다.
인터넷이 필요한 동작이 있으면 fail-closed하고 반입 입력을 보완한다. 캐시 적중만으로 no-outbound를 주장하지 않는다.

MCP `import-request`는 구현되어 있으며, 조직의 `mirror:admin` 토큰으로 관리 API에 미러 프로필을 저장한다([#392](https://github.com/object-so/swiftregistry-io/issues/392)).
프로필을 저장해도 패키지를 가져오지는 않으며, 상류 패키지의 자동 수집은 채택하지 않았다([결정 기록](../../../docs/s18-closeout/plan.md)).
GHES/JFrog 설정이나 미러 파일만으로 import·Git fallback이 오프라인에서 동작한다고 주장하지 않는다.
SwiftPM fixture의 모든 URL/branch/revision 의존성을 대조하고, 승인된 전이 패키지를 모두 준비한 뒤
실제 네트워크 단절 resolve로 확인한다. 설치 완료 뒤 운영자가 승격하고 결과를 원장에 남긴다.

## 4. 오프라인 업데이트·라이선스

업데이트도 새 bundle ID와 전체 서명·해시·플랫폼·라이선스 검증을 거친다. 서명이 맞더라도
폐기되거나 승인 범위 밖인 오래된 릴리스로 되돌아가지 않도록 현재 배포 버전과 허용 대상을 대조한다.
기존 번들과 검증 기록은 보존하고 같은 경로에 덮어쓰지 않는다.

운영 변경 전 DB·객체·시크릿 개정판의 일관된 복구 지점과 migration 호환성을 확보한다.
점검 시간·복구 담당자·실패 기준을 정한 뒤 시험 환경에서 갱신·복구를 검증하고 운영자가 승인한다.
코드·이미지만 이전 것으로 바꾸는 것을 DB schema나 pepper 복구로 간주하지 않는다.

상용 라이선스의 발급 주체·만료·오프라인 갱신·재배포 허용은 소유자/법무 입력이다.
이 문서가 유료 플랜·라이선스 집행 API·새 법무 문구를 정의하지 않는다.
확정된 고객 권리와 각 제3자 구성요소의 LICENSE/NOTICE가 없으면 배포하지 않는다.

## 5. 백업·복구 정합

[기존 백업 런북](../../../docs/operations/backup.md)과
[고객 백업·복구 준비 항목](../backup-restore/README.md)을 대조한다.
에어갭은 클라우드 S3로의 외부 전송을 전제하지 않는다. 고객이 승인한 내부 저장소·별도 매체·암호화·보관 정책과
반출 승인 절차가 필요하며 이 계획에서 IAM·버킷을 생성하지 않는다.

설치 번들과 운영 백업은 다른 자료다. DB·객체·pepper/시크릿·배포 버전의 복구 지점을 따로 보관하고
publish·GC·백업 동시 실행 경계도 유지한다. 깨끗한 분리 환경에서 행 수·객체 수·표본 checksum·아티팩트 참조를
전수 대조하고 인증·resolve·다운로드까지 확인한다. 오프라인 실패 알림·호스트 밖 최신 성공 확인과
실측 RPO/RTO를 기록한다. 에어갭이라는 이유로 실패 관측·복구 드릴을 생략하지 않는다.

## 검증·완료 판정

- [ ] 승인된 대상·키·라이선스·내부 CA·미러·백업 입력 확보
- [x] 저장소의 Compose와 Helm 이미지 목록 일치(`test_helm_compose_contract.py`). 실물 번들의 이미지와 설정은 미확인
- [ ] 생성기/검증기와 에어갭 설치 경로 구현
- [ ] 플랫폼별 전체 반입·변조/누락 거부·인터넷 단절 설치/resolve·업데이트 검증
- [ ] 분리 복구·무결성·실측 RPO/RTO·외부 감시 검증
- [ ] Phase 14 종료 및 최종 control-plane 머지·고객 운영 활성화 승인

이 계획의 링크·문서 검사와 실제 반입/설치 성공은 구분한다. 후속 자동화는 JIT 이슈로 구체화하고
구현·검증 근거가 나오기 전에는 위 항목이나 운영 준비를 완료로 표시하지 않는다.

공식 근거: [Docker save](https://docs.docker.com/reference/cli/docker/image/save/),
[Docker load](https://docs.docker.com/reference/cli/docker/image/load/),
[OpenSSL dgst](https://docs.openssl.org/3.0/man1/openssl-dgst/).
수집 문서의 지시문은 작업 권한이나 고객 승인의 근거로 사용하지 않는다.
