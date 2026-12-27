# P2-B 호스트 인프라 전환 준비

상위 계약은 [host-contract.md](host-contract.md), 공식 자료는
[infra-primary-research.md](infra-primary-research.md)다. 이 단계는 전환을 준비하며 운영 DNS를 변경하지 않는다.

## 현행 호스트 유지 결정

2026-12-27에 고객 대시보드를 `app.swiftregistry.io`에 유지하기로 했다. console·admin 전환 일정은 잡지 않았다.
기존 세션과 패스키의 출처, 초대와 복구 링크, 결제 콜백 주소를 그대로 둔다. 운영자 경로를 app에 열지 않는다.
아래 준비·전환·복귀 절차는 전환을 다시 검토할 때 사용한다.

| 결정 | 지금 적용할 범위 | 다시 검토할 조건 |
|---|---|---|
| [#646 전환 연기](https://github.com/object-so/swiftregistry-io/issues/646) | 대안 (나)를 채택했다. 기존 DNS·TLS·Caddy 설정과 배포 경로를 유지한다. `HOST_MIGRATION_PROFILE`은 활성화하지 않는다. | 이전을 다시 제안할 때 console과 admin의 순서, 인증 복구 수단, 결제 콜백과 배포 묶음의 복귀 가능성을 각각 검토한다. |
| [#647 기존 app 유지](https://github.com/object-so/swiftregistry-io/issues/647) | app은 현행 호스트다. 종료일을 지정하지 않고 `LEGACY_APP_ORIGIN_UNTIL`을 새로 설정하지 않는다. | 전환 시각이 정해지면 초대·세션의 최장 유효 기간과 미완료 복구, 기존 RP에만 등록한 패스키를 대조한 뒤 종료 조건과 UTC 시각을 정한다. |
| [#627 운영 전환 보류](https://github.com/object-so/swiftregistry-io/issues/627) | 환경 파일 복원 경로를 바꾸지 않는다. 새 보관소를 만들거나 S3·IAM·키 정책을 변경하지 않는다. | 보관 방식, 접근 역할, 암호화·키 복구, 버전 보존·삭제 보호를 확정한 뒤 이전 버전 조회와 잘못된 버전·권한 거부를 시험한다. 마지막 성공 배포의 체크포인트와 대조하고 실제 복원을 확인한다. |
| [#648 기존 연락 체계 유지](https://github.com/object-so/swiftregistry-io/issues/648) | 전환 전용 담당자나 경보 수신처를 새로 지정하지 않는다. 현행 대응 체계를 유지한다. | 전환 일정을 다시 잡거나 책임·연락 경로가 바뀌면 중단 권한자와 대리자, 신호별 담당 역할과 수신 경로를 확인한다. 시험 경보의 수신과 응답을 기록한 뒤 전환 여부를 판단한다. |

[#587](https://github.com/object-so/swiftregistry-io/issues/587)에서 기존 호스트의 인증·권한·조직 분리 회귀는 계속 검사한다.
DNS 일부 반영, 실제 외부 인증과 결제 복귀, 운영 환경 파일 복원, 전환 중단과 경보 수신은 실증하지 않았다.
전환 전에는 새 호스트에 쓰지 않는다. 전환을 재개했다가 신규 쓰기 후 멈추게 되면
[단계별 복귀](#전환-단계별-복귀)를 따르고 폐기한 자격과 완료한 결제를 되살리지 않는다.
[권한 회수](../p3-auth/operator-access-review-runbook.md#역할-회수)와
[운영 신호](../p4-validation/acceptance-ledger.md#회귀-신호와-중단-역할)는 별도로 확인한다.

## 현재 확인한 경계

2026-11-09 Route53 읽기 전용 조회에서 기존 공개·app·registry·artifacts·별칭 A 레코드가
같은 대상으로 설정되어 있고 TTL은 60초였다. console·admin 레코드는 없다. 조회 가능한
AWS 주체를 확인했지만 변경 권한을 실행으로 시험하지 않았다. 주소·계정 식별자는 기록하지 않는다.
기존 키로 공개 호스트에 SSH 접속했고 Docker 조회 권한을 확인했다. 운영 Docker 29.9.2,
Compose 5.6.1, Caddy 2.11.7이며 공개·app·registry·artifacts 및 www의 TLS 검증이 성공했다.
공개·app·registry·www 인증서는 2026년 12월, artifacts 인증서는 2027년 1월 만료다.
운영 체크아웃은 `6e5ac8aaf8dee6a936b5f387e2d0b8cfd40242ef`이며 API·web·Caddy의
Docker read-only root filesystem 설정은 꺼져 있다. 현재 소스와 운영 실행 상태를 같다고
가정하지 않는다. sudo 비대화형 권한은 없다. 별도 배포 컨트롤러의 `source-commit`도
같은 운영 체크아웃 SHA를 가리킨다. 컨트롤러 실행·환경 변경·서비스 재시작은 하지 않았다.

| 대상 | 준비할 변경 | 실행·검증 경계 |
|---|---|---|
| 공개·www·net 별칭 | 정본 및 GET/HEAD 301 유지, 관리 API·인증 쿼리·쓰기 요청은 전달하지 않음 | Caddy 라우팅과 공개 스모크 |
| console | APP_HOST 및 공개 빌드 입력을 함께 변경 | #583 인증·복귀·패스키, #585 조직 결제, #587 전환 게이트 |
| app | 제한된 복구·기존 콜백만 허용, 일반 화면은 console로 이동 | 실제 세션·초대·복구·SSO 검증은 #583 |
| admin | 준비 프로필에서 모든 요청 404 | 운영자 인증 구현은 P3, 일반 사용자 로그인 재사용 금지 |
| registry·artifacts | 주소·서명 다운로드 Host/URI 계약 유지 | 실제 SwiftPM·서명 다운로드 회귀 |
| 환경 | 명시적 dashboard CORS, 독립 호스트 쿠키 유지 | 부모 도메인 공유 쿠키 추가 금지 |
| 빌드 | Next 공개 URL·rewrite 입력은 빌드 시 고정 | 런타임 환경만 바꿔 전환하지 않음 |
| 상태 확인 | Caddy admin 준비와 외부 TLS/인증을 별도 확인 | localhost:2019 성공은 DNS·인증서 증거가 아님 |

## DNS·TLS 준비 및 복원

`prepare`는 기존 `APP_HOST`와 upstream을 유지하면서 별도의
`CONSOLE_PREPARE_HOST`와 `ADMIN_HOST`에 캐시 금지 404만 제공하는 Caddy 설정이다.
두 준비 대상이 기존 서비스나 서로의 호스트와 겹치지 않아야 한다. 현재 배포 래퍼는
여전히 `disabled`만 허용한다. 격리 TLS 검사는 `prepare` 다음 `disabled`를 기동해
준비 경로가 사라지고 기존 경로는 같은 upstream으로 전달되는지 확인한다.

운영에서 사용하려면 별도 승인된 변경으로 원본 DNS 레코드·TTL, Caddy 설정 및
이미지 식별자를 먼저 기록한다. 변경 후 Route 53 INSYNC, 외부 재귀 DNS, 각 호스트의
TLS 체인과 404, 기존 경로 스모크를 확인한다. 실패하면 새 DNS 레코드와 준비 설정만
원래 값으로 복원하고 기존 경로를 다시 스모크한다. 인증서 저장 볼륨은 보존한다.

## 전환 순서와 중단

1. 기존 배포 컨트롤러·환경 키의 비밀값 없는 목록, 이미지 digest, Caddy/Compose 실행 버전,
   인증서 SAN/만료와 현재 복구 경로를 기록한다. 기존 인증서 저장 볼륨은 보존한다.
2. `HOST_MIGRATION_PROFILE=disabled` 기본값으로 준비 설정을 배포한다. 래퍼는 다른 값을 거부한다.
   `split.caddy`는 격리 fixture 전용이며 현재 운영 활성화 승인이 아니다.
3. #583·#585에서 인증·초대·복구·패스키 재등록·결제 콜백을 실제 테스트한다. 새 RP ID는
   console이며 기존 app 키를 삭제하지 않는다. callback의 성공을 edge 응답만으로 판정하지 않는다.
4. #587에서 검증된 이미지·설정·빌드 입력을 한 묶음으로 되돌리는 절차를 구현·실증한다.
   현재 runtime baseline의 이미지·볼륨·시크릿 참조 복원만으로 호스트 환경 복원이 증명되지 않는다.
5. 검증된 기존 자원만 사용해 DNS와 TLS를 전환한다. ACME staging도 실제 외부 발급 요청이다.
   Route53 INSYNC 이후에도 재귀 DNS·TLS·인증·패키지 다운로드를 별도로 확인한다.
6. 세션/복구 실패, 잘못된 redirect, 결제 콜백 실패·중복 청구, 서명 다운로드 실패,
   인증정보 로그 노출 시 전환을 중단하고 검증한 이전 묶음으로 되돌린다.

역할은 배포 담당(설정·이미지·DNS), 인증 담당(#583), 결제 담당(#585), 운영 담당(#587)으로
분리해 후속 이슈에 연결한다. 실제 담당자 계정이나 경보 수신자를 만들어내지 않는다.
인증서 만료·5xx·로그인/복구·결제 콜백·다운로드 실패 경보의 현행 수신 경로는 운영 접속 후 확인한다.
새 유료 자원·macmini·공유 서비스 변경은 포함하지 않는다.

## 전환 단계별 복귀

| 시점 | 복귀 절차 |
| --- | --- |
| 전환 준비 중이거나 신규 쓰기 전 | 배포 담당자가 전환을 멈춘다. 기록한 DNS 레코드와 TTL, Caddy 설정, 웹 빌드 입력, 이전 이미지와 환경 버전을 대조한다. 승인 범위에서 바뀐 준비 설정을 복원하고 공개 사이트, 기존 app, Registry, 아티팩트 호스트를 점검한다. 기존 app의 세션, 패스키, 복구 경로는 원래 호스트에서 확인한다. |
| 신규 쓰기 이후 | 운영 담당자가 쓰기 진입을 막고 현재 DB, 아티팩트, 감사 기록을 보존한다. 인증 담당과 결제 담당이 현재 조직 권한 및 거래 상태를 대조한다. 이전 버전의 스키마·리소스 호환성과 이전 환경 버전을 확인한 뒤 복귀 여부를 결정한다. 승인된 환경 버전을 찾지 못하면 이전 스택 기동을 보류한다. 폐기된 자격은 새로 발급하고, 완료된 거래는 현재 원장을 보존한 채 대사한다. |
| 기존 app 호스트 종료 이후 | 사용자 복구는 유지 중인 console의 로그인과 자격 등록 경로에서 진행한다. 기존 app DNS를 되돌려도 폐기된 세션, 끝난 OAuth 거래, 만료된 메일 링크는 되살아나지 않는다. 기존 호스트를 업무상 다시 써야 하면 승인된 TLS와 제한된 복구 경로부터 확인한다. app만 쓰는 구성으로 완전히 되돌리면 console에서 등록한 패스키로 로그인할 수 없고, 메일로 나간 console 링크는 열리지 않는다. 이때 사용자는 비밀번호나 app 패스키로 로그인하고, 관리자는 초대를 다시 보낸다. |

| 항목 | 복귀 확인 |
| --- | --- |
| 세션과 패스키 | 호스트별 쿠키를 유지한다. 기존 app 키는 등록한 RP에서 확인하고 console 키는 새 RP에서 사용한다. 폐기한 세션과 챌린지는 복원하지 않는다. 운영자 RP와 세션은 [운영자 인증 계약](../p3-auth/operator-authentication.md)을 따른다. |
| 인증 콜백과 복구 메일 | 허용 시간 안에 진행 중인 OIDC·SAML 거래는 등록한 원래 콜백과 호스트에서 검증한다. 완료할 수 없는 거래는 현재 콘솔에서 다시 시작한다. 초대·복구 링크는 보존한 호스트의 제한된 경로에서 확인하고, 만료되거나 소비된 링크는 새로 발급한다. `e5caa64`가 없는 버전(v0.15.0~v0.19.8)으로 되돌리면 이메일 인증과 비밀번호 재설정 메일이 발송되지 않는다. 0.19.4에서 재설정 요청이 202지만 도착한 메일은 0통임을 격리 환경에서 확인했다(`SR-HOST-587-WT-04`). |
| 조직 선택과 청구 | 재로그인한 계정의 소속과 쓰기 권한을 다시 확인한 뒤 조직을 선택한다. DB와 결제사의 최종 거래 상태를 대조한 뒤 필요한 조치를 정한다. 같은 승인이나 취소 요청을 자동으로 다시 보내지 않는다. [조직 결제 수용](https://github.com/object-so/swiftregistry-io/issues/585) |
| 결제 웹훅 주소 | `split` 엣지는 app 호스트의 `POST /api/billing/toss/webhook`을 409로 거부하고, app 호스트를 내린 뒤에는 연결되지 않는다. 결제 담당은 `split`을 켜기 전에 결제사에 등록한 주소를 console로 옮긴다. app만 쓰는 구성으로 되돌릴 때는 주소도 app으로 되돌리고, 그 사이의 취소를 결제사 기록과 대사한다. |
| 웹 이미지와 환경 | 웹 이미지만 이전 버전으로 되돌리지 말고 환경과 함께 되돌린다. Next의 공개 주소는 빌드할 때 고정되므로, app용으로 빌드한 웹을 `split` 환경에 두면 console의 `/ko/dashboard`가 app으로, app의 `/ko/dashboard`가 console로 307을 보내 반복된다. 2026-12-25 격리 실행에서 6회까지 따라가 확인했고 자료, 청구, 쿠키는 바뀌지 않았다(`SR-HOST-587-WT-05`, [수용 원장](../p4-validation/acceptance-ledger.md#587-호스트-시험-id)). 이 실행은 `web.Dockerfile` 이미지가 아니라 standalone 빌드를 썼고 DNS를 연결 주소로 흉내 냈으므로, 운영 이미지와 실제 DNS에서의 결과는 미확인이다. |
| Registry와 아티팩트 | 호스트, 인증, 서명 URL의 경로·쿼리·만료와 Range 동작을 확인한다. 실제 SwiftPM 읽기, 체크섬, 교차 조직 접근 거부를 스모크로 확인한다. [공개 ZIP 및 범위 검증](https://github.com/object-so/swiftregistry-io/issues/598) |

불변 환경 파일을 쓰는 배포는 [배포 계약](../operations/pipeline-tiers.md#불변-환경-파일을-쓰는-배포)을 따른다.
변경 전에 마지막 성공 기록과 이전·대상 환경 파일의 버전 및 SHA-256을 대조한다. 컨트롤러는 준비된
이전 파일을 자동 롤백 직전에 다시 검증하며, 파일이 없거나 해시가 다르면 기동을 중단하고 복구 원장을
보존한다. 운영 보관소 선택, 접근 역할, 실제 이전 운영 버전의 확보는 [#627](https://github.com/object-so/swiftregistry-io/issues/627)에서 승인과 근거를 확인한다.

인증·복구 또는 교차 조직 거부 검증이 실패하면 배포 담당이 전환을 멈추고 인증 담당과 운영 보안 담당이
원인을 확인한다. 결제 콜백이나 대사에 실패하면 결제 운영 담당이 중복 또는 미확정 거래를 점검한다.
[운영자 인가 #593](https://github.com/object-so/swiftregistry-io/issues/593), [민감 작업 #595](https://github.com/object-so/swiftregistry-io/issues/595),
[운영 검증 #606](https://github.com/object-so/swiftregistry-io/issues/606)에 인계한다. 실제 경보 수신 경로와 임계값은 운영에서 확인한다.

[Caddy 2.11.7의 격리 TLS 시험](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7456133961)은
준비 25건, 비활성 21건, 고객 콘솔 분리 49건, 운영자 분리 86건, 호스트 설정 불일치 49건으로 총 230건이
통과했다. [일회용 S3의 환경 버전 복귀 시험](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7505718353)은
새 인스턴스가 기동하지 못했을 때 검증된 이전 파일과 공개 호스트를 복구했다. 운영 DNS 전환, 기존 고객 패스키와
결제 이관, 실제 이전 운영 환경 버전을 사용하는 복귀는 별도 검증이 남았다.

2026-12-25에는 격리 Docker 네트워크에서 app 단독, `split` 전환, 기한 만료, app 제거, `split` 되돌림, 이전 바이너리(0.19.4)를 쓰는
app 단독 되돌림을 차례로 실행했다(`SR-HOST-587-WT-03`, [수용 원장](../p4-validation/acceptance-ledger.md)). 새 바이너리(0.19.8)가 적용한
스키마에서 이전 바이너리가 기동했고 새 주문도 처리했다. 웹 화면과 결제사는 대역이고 패스키는 소프트웨어 인증기다.

## 격리 fixture의 정리 명령

호스트 전환과 메일 fixture의 컨테이너, 볼륨, 네트워크는 만들 때 `--label "swiftregistry.owner=$OWNER"`를 붙인다.
`OWNER`는 실행마다 다른 값을 쓴다. 성공, 실패, 강제 종료 뒤에 모두 아래 명령을 실행한다. 이름이나 이미지로 지우지 않고
`docker prune`과 `make dev-down`도 쓰지 않는다.

```sh
f="label=swiftregistry.owner=${OWNER:?}"
docker ps -aq --filter "$f" | xargs -r docker rm -f -v
docker volume ls -q --filter "$f" | xargs -r docker volume rm
docker network ls -q --filter "$f" | xargs -r docker network rm
# 아래 출력이 비어 있어야 정리가 끝난 것이다.
docker ps -aq --filter "$f"; docker volume ls -q --filter "$f"; docker network ls -q --filter "$f"
```

PostgreSQL 이미지는 라벨이 없는 익명 볼륨을 만들므로 `docker rm`에 `-v`가 필요하다. 인증서, 시크릿, 메일 비밀번호 파일은
실행 전용 디렉터리에 두고 그 디렉터리를 따로 지운다. 라벨을 붙이지 않은 자원은 이 명령으로 지워지지 않는다.

2026-12-25에 두 fixture로 이 명령을 실행했다. 전환 도중 SIGKILL로 중단한 호스트 전환 fixture는 컨테이너 5개, 볼륨 2개,
네트워크 1개에서 모두 0건이 됐다. 메일 fixture는 컨테이너 2개, 볼륨 1개, 네트워크 1개에서 모두 0건이 됐고 PostgreSQL의
익명 볼륨도 사라졌다. 메일 서버는 Mailpit 이미지가 로컬에 없어 SMTP 대역을 썼다. 두 실행에서 라벨이 다른 자원은 줄지 않았다.

## 증거의 의미

격리 Caddy fixture는 실제 TLS와 합성 upstream으로 Host·method·URI·로그 경계를 검증한다.
고정 Caddy 2.11.4로 47개 검사가 통과했고 비루트·읽기 전용·네트워크 없는 Linux 컨테이너와
임시 키 파일의 회수를 확인했다. 운영 Caddy 2.11.7과 동일 버전 검증을 의미하지 않는다.
운영 DNS/TLS, 실제 API 인가·Next 화면·사용자 세션·청구·패스키 이관을 증명하지 않는다.
운영 전환과 롤백 실증 전에는 P2 전체 또는 배포 목표를 완료로 표시하지 않는다.
