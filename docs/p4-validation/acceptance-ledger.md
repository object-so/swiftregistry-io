# 수용 원장

P2~P4 이슈의 시험 ID, 입력, 예상 결과와 근거를 한곳에서 찾기 위한 원장이다. 2026-12-25에 `d23ce86`과 이슈 코멘트를 읽고 만들었다. 이미 표가 있는 항목은 다시 옮기지 않고 링크한다. 처음 만들 때는 제품 시험을 실행하지 않았고 수치는 모두 링크한 기록에서 옮겼다. 같은 날 `bb11091` 위의 커밋 전 작업 트리에서 실행한 시험은 [작업 트리 실행](#bb11091-작업-트리-실행)에 조건과 함께 적었다. 이 시험의 CI 결과는 미확인이다.

## 읽는 방법

- **실행**: "자동"은 저장소에 있는 시험이 판정한 결과다. "수동"은 저장소에 없는 일회성 명령이나 스크립트로 실행한 결과다.
- **구분**: "모의 API"는 응답을 시험용 서버가 만든다. "격리 통합"은 실제 프로그램을 일회용 환경에서 실행한다. "외부"는 운영 서비스를 대상으로 하며, 읽기만 했으면 "외부 읽기"로 적는다.
- 모의 API와 격리 통합의 통과를 운영 결과로 세지 않는다. 시험 0건, 전체 skip, 확보하지 못한 외부 자격도 통과로 세지 않는다.
- 근거에 적혀 있지 않은 버전, 플래그, 시험 ID, SHA는 "미확인"으로 둔다.
- 운영 registry의 `/healthz`는 2026-12-25 00:33(UTC)에 0.19.8을 반환했다. 이 버전의 배포 시각과 배포 기록은 미확인이다. 각 행의 결과는 그 행에 적은 SHA와 버전에만 적용한다.
- 2026-12-08과 12-09의 운영 수동 확인 행에서 SHA가 "미확인"이면 그 행의 근거에 운영 버전이 적혀 있지 않다는 뜻이다. 12-08의 [배포 사전 대조](https://github.com/object-so/swiftregistry-io/issues/1#issuecomment-7510754953)는 운영을 v0.19.1(`7b29bcf`)로 기록했지만, 시점으로 추정하지 않고 행을 비워 둔다.
- SHA가 "`bb11091` 위의 작업 트리"인 행은 커밋하지 않은 변경을 포함한 로컬 실행이다. 같은 내용을 담은 커밋의 CI 결과는 미확인이다. 시험 이름 뒤의 "(작업 트리)"도 같은 뜻이다.

## 다른 문서에 있는 ID

| ID | 위치 |
|---|---|
| `P2-A-*` | [호스트 계약의 관측·검증 ID](../p2-host-org/host-contract.md#관측검증-id와-증거-경계) |
| `P2-A-ROUTE-R01`~`R65` | [routes.csv](../p2-host-org/routes.csv). 확인 범위는 [아래 표](#화면-경로별-적용과-확인-범위)에 있다. |
| A, B, N, O로 시작하는 조합 | [조합표](../p2-host-org/host-auth-org-role-matrix.md) |
| 운영자 역할 × 동작 | [역할·동작 표](../p3-auth/operator-role-action-menu-api.md) |
| Team 권한 F01~F14 | [권한 계약](../p2-host-org/team-rbac-contract.md) |
| 규격, CLI, MCP, 스킬 | [규격 원장](swift-registry-standards.md) |
| 발행 신뢰 | [발행 신뢰와 정책 판정](publishing-trust-policy.md) |
| 운영 기능별 근거와 재확인 조건 | [운영 기능별 검증 근거](operations-evidence.md) |
| 디자인 원본과 화면 74개 대조 | [디자인 산출물과 이슈 감사](design-and-closeout-evidence.md) |
| `SR-SUPPLY-602-*`, `SR-DR-124-*`, `SR-DEPLOY-627-*` | [#602](https://github.com/object-so/swiftregistry-io/issues/602), [#124](https://github.com/object-so/swiftregistry-io/issues/124), [#627](https://github.com/object-so/swiftregistry-io/issues/627) |
| `SR-CI-606-*` | [#606](https://github.com/object-so/swiftregistry-io/issues/606). CI 소요 시간을 조사한 기록이며 제품 시험이 아니다. |

## d23ce86 CI 환경과 정리

[CI 실행 51640846650](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650)의 job 로그에서 옮겼다. SHA는 `d23ce869d52f16785dd71b4734a628b3702833cf`이다. 아래 표들에서 이 실행을 근거로 든 행은 이 도구 버전과 정리 방식을 따른다.

| job | 도구 버전 | 플래그 | 기록된 결과 | 정리 |
|---|---|---|---|---|
| [server](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156) | Swift 6.1.3(Linux x86_64), PostgreSQL 16.15(`postgres:16-alpine`), Redis 7.4.11(`redis:7-alpine`), MinIO `RELEASE.2025-09-07T16-13-09Z.swiftregistry.1`, SwiftFormat 0.62.1 | `RUN_DB_INTEGRATION_TESTS=1`, `RUN_REDIS_INTEGRATION_TESTS=1`, `RUN_S3_INTEGRATION_TESTS=1` | XCTest 1,117건 실행, 실패 0, skip 10. Swift Testing 807건 실행, 806건 통과, skip 1 | DB 시험은 끝날 때 스키마를 되돌리거나 자기 DB를 `dropdb`로 지운다. 러너가 job 컨테이너와 서비스 컨테이너 3개, 네트워크를 제거했다. |
| [web](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675324) | Node 24.22.3, pnpm 9.15.9, vitest 4.1.12, Playwright 1.66.0, Chrome Headless Shell 160.0.8195.19 | 재시도 1회, 작업자 1개 | 단위 시험 1,352건(파일 130개), E2E 651건 통과. 단위 시험은 로그에 대부분 파일 단위로만 남는다. | `scripts/ci-cleanup-workspace.sh`가 작업 경로를 비운 뒤 러너가 컨테이너와 네트워크를 제거했다. |
| [lint](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675240) | Python 3.12.15(`python:3.12-slim`), Git 2.47.3 | 없음 | `scripts/tests`의 파일 31개에서 340건 통과. 실패와 skip 없음 | 시험은 임시 디렉터리를 쓴다. job이 끝나면 작업 경로를 비우고 러너가 컨테이너를 제거한다. |
| [mcp](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675210) | Node 20.20.2, TypeScript 7.1.2, MCP SDK 1.32.3 | 없음 | 26건 통과. 실패와 skip 없음 | 러너가 컨테이너와 네트워크를 제거했다. |
| [caddy](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675148) | 시험 스크립트가 `docker-compose.prod.yml`에 고정한 Caddy 이미지를 읽어 쓴다. 로그에 Caddy와 Python 버전은 없어 미확인이다. | `PYTHONOPTIMIZE=1`(경로 확인만) | fixture 수명주기 3건, 호스트·경로·메서드 확인 39건 통과. upstream은 합성 서버이며 전체 API나 TLS의 근거가 아니다. | `scripts/ci-cleanup-workspace.sh`가 작업 경로를 비웠다. |

server job에서 skip된 시험은 통과로 세지 않는다. 메일 2건(`testMailpitReceivesPersistedActionLinksThatHTTPConsumesOnlyOnce`, `testTLSMailpitIntegration`), 호스트 전환(`testHostMigrationBrowserPhase`), 계정 복구(`testLiveRecoveryConfirmationWithBrowser`), 검색 성능(`testSearchPerformanceExplainAndP95`), 오프라인 OSV, 실제 GitHub OIDC 발행과 공급망 재확인이 여기에 속한다. Swift Testing에서도 `PublicIncidentSnapshotTests`의 `absentEntireBundleIsUnavailable` 1건이 skip됐다. 이 1건은 XCTest의 skip 10건과 별개다. SwiftPM 일반 발행과 서명 발행 2건은 전체 실행에서는 skip되고 이어진 TLS fixture 단계에서 각각 통과했다. server job은 `scripts/server-signed-tls.py`로 시험을 실행한다. 이 스크립트는 표의 플래그에 더해 서명 URL 시험에 `RUN_S3_SIGNED_URL_INTEGRATION_TESTS=1`을, SwiftPM 발행 2건에 `RUN_SWIFTPM_LIVE_TESTS=1`을 직접 설정한다.

## bb11091 작업 트리 실행

2026-12-25에 `bb11091` 위의 커밋 전 작업 트리에서 실행했다. 이 시험들은 뒤이어 `b49be34`, `02b4e4c`, `0b208ee`, `d4b3647`로 커밋했다. 결과는 실행 로그에서 확인했고, 로그는 저장소에 없다. 커밋한 시험의 CI 결과는 미확인이다.

| 범위 | 도구 버전과 플래그 | 기록된 결과 | 회수 |
|---|---|---|---|
| 결제 서버 시험(E01~E07) | Swift 6.1.3(`swift:6.1@sha256:6e43114610e1…`), Linux ARM64, PostgreSQL 16.15, `RUN_DB_INTEGRATION_TESTS=1` | `TossBillingDBTests` 118건을 포함한 XCTest 131건 통과, 실패 0. Swift Testing 7건 통과. 새 시험 7건은 제품 코드 사본에 결함 13종을 하나씩 넣었을 때 모두 실패했다. | 라벨 `swiftregistry.owner=s18-e585`의 컨테이너, 볼륨, 네트워크 0건. 라벨 없이 만든 빌드 캐시 볼륨 `sr-s18-build`는 남아 있다. |
| 화면 시험(N10, R08, R10, R20, R50, R56, R57) | Node 24.14.1, Playwright 1.65.1, 작업자 1개. 응답은 모의 API | 마지막 실행 95건, 이어서 35건, 반복 36건, 회귀 실행 680건 통과. 뒤로 가기와 404 화면을 고친 뒤 작업자 4개로 전체 775건을 다시 실행해 모두 통과했다. no-store를 없애거나 모의 자료와 강등 처리를 깨뜨린 실행은 의도한 대로 실패했다. 화면 배치 단언은 결함을 넣어 확인하지 않았다. | 로컬 웹 서버와 모의 API의 프로세스가 남아 있지 않다. Docker를 썼는지는 미확인이다. |
| 릴리스 격리와 복원 | 서버 0.19.8, Swift 6.4.4, macOS ARM64, PostgreSQL 16.15, `valkey/valkey:8-alpine`(스크립트 기본값인 `redis:7-alpine` 대신 지정) | 판정 47건 통과, 종료 0. 실패를 일부러 만든 실행은 종료 1, SIGTERM을 보낸 실행 2건은 종료 143이다. | 네 경우 모두 컨테이너, 볼륨, 네트워크 0건, 실행 디렉터리 없음, 서버 종료 |
| 격리 스크립트 단위 시험 | Python 3.12.15 이미지 | 3건 통과. 스크립트에 결함 8종을 하나씩 넣었을 때 모두 실패했다. | Docker 명령을 대역으로 바꾼 시험이다. |
| 이전 호스트 종료와 되돌림(H14) | 위 격리 실행과 같은 서버와 이미지 | 판정이 모두 통과하고 종료 0. 세션을 되살리거나 토큰 소비 기록을 지운 두 실행은 의도한 대로 실패했다. | 컨테이너, 볼륨, 네트워크 0건, 실행 디렉터리 없음, 서버 종료 |

2026-12-25에 라벨 `swiftregistry.owner`가 붙은 컨테이너, 볼륨, 네트워크를 다시 조회했고 모두 0건이었다.

## 2026-12-25 운영 공개 읽기 재확인

작업 트리 시험과 별개로 한 번 실행한 조회다. 출력을 남기지 않아 이 표가 유일한 기록이므로 수용 근거로 쓰지 않는다. 운영 registry가 `/healthz`에서 0.19.8을 반환하는 상태에서 00:33:15부터 00:34:15(UTC)까지 익명 HTTPS로 다시 읽었다. 도구는 curl 8.14.1(LibreSSL 3.3.6), OpenSSL 4.1.1, DiG 9.10.6이다. 새 관측이므로 처음 기록한 행의 버전과 SHA를 이 값으로 채우지 않는다.

| 처음 기록한 ID | 다시 읽은 결과 | 처음 기록과의 관계 |
|---|---|---|
| `P2-587-*` | 응답 8건의 상태 코드가 같고 `Set-Cookie`가 없다. | 일치 |
| `SR-HOST-587-DNS-TLS-02` | 7개 호스트가 TLS 1.3이고 인증서 검증을 통과했다. 만료는 artifacts가 2027-01-29, 나머지가 2027-02-21~22다. console과 admin은 해석기 두 곳에서 NXDOMAIN이다. | 일치 |
| `SR-HOST-587-PUBLIC-03` | 공개 샘플의 메타데이터, ZIP, 화면은 200이다. 공개 호스트와 app의 ZIP 경로, registry의 대시보드와 `/api/auth/me`는 404다. 별칭 3개는 같은 경로와 query로 301이다. CSRF 쿠키는 app만 `__Host-` 이름, Secure, SameSite=Lax, Path=/, Domain 없음으로 발급하고 나머지 세 호스트는 404다. | 처음 기록한 경로 11개의 목록과 하나씩 맞추지 않았다. |
| `SR-HOST-587-APP-GUARD-04` | 한국어 경로 27개와 영어, 일본어 대시보드의 29건이 해당 언어 로그인으로 307, no-store이고 `Set-Cookie`가 없다. | 72건 전체를 다시 실행하지 않았다. |
| `SR-HTTP-598-BASELINE-03` | 미지원 Accept 415, 음수 offset 400, 없는 ZIP은 GET, Range GET, `HEAD` 모두 404다. | 카탈로그가 7건이어서 빈 카탈로그는 재현하지 못했다. |
| `SR-HTTP-598-RANGE-02` | Range GET 9건은 206 5건, 416 2건, 전체 200 2건이다. 불성립 범위의 `HEAD` 2건은 200, 본문 0바이트다. ZIP SHA-256은 `22ed2679…7e48`이다. | 일치 |
| `SR-MIRROR-606-UPSTREAM-01` | 메타데이터의 체크섬, `Digest`, 받은 ZIP의 SHA-256이 같고 없는 1.0.1은 404다. | 상류 읽기만 확인했다. 아카이브 검증기는 실행하지 않았다. |
| `SR-DESIGN-607-*`의 익명 화면 | 한국어 주소 24개가 모두 200이다. | 상태 코드만 확인했다. 폭, 테마, 모션은 확인하지 않았다. |

## #587 호스트 시험 ID

| ID | 입력·fixture | 예상 결과와 기록된 결과 | 도구 버전 | 플래그 | 시험 ID | SHA | 실행 | 구분 | 근거 |
|---|---|---|---|---|---|---|---|---|---|
| `P2-587-ALIAS-PATH` | www의 `/ko/docs?ref=host-contract` 익명 GET | 같은 경로와 query로 301 | 미확인 | 없음 | 해당 없음 | 운영 v0.19.1 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7478345844) |
| `P2-587-APP-ME`, `P2-587-APP-DASH` | app 호스트의 `/api/auth/me`와 대시보드 익명 GET | 401 no-store, 로그인으로 307 no-store | 미확인 | 없음 | 해당 없음 | 운영 v0.19.1 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7478345844) |
| `P2-587-PUBLIC-ME` | 공개 호스트의 `/api/auth/me` 익명 GET | 404 no-store | 미확인 | 없음 | 해당 없음 | 운영 v0.19.1 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7478345844) |
| `P2-587-REGISTRY-ME`, `P2-587-REGISTRY-READY` | registry 호스트의 `/api/auth/me`와 `/readyz` 익명 GET | 404, 200 | 미확인 | 없음 | 해당 없음 | 운영 v0.19.1 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7478345844) |
| `P2-587-ARTIFACT-ROOT`, `P2-587-ARTIFACT-ME` | artifact 호스트의 `/`와 `/api/auth/me` 익명 GET | 404. 이 표의 P2-587 응답 8건에 `Set-Cookie` 없음 | 미확인 | 없음 | 해당 없음 | 운영 v0.19.1 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7478345844) |
| `SR-HOST-587-DNS-TLS-02` | 운영 호스트의 DNS와 TLS 조회 | 7개 호스트 TLS 1.3, 별칭 301, console과 admin은 NXDOMAIN | 미확인 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7506859420) |
| `SR-HOST-587-RP-03` | app에서 console로 바꾸는 합성 전환. 일회용 PostgreSQL과 Redis, 로컬 Caddy TLS, 가상 인증기 | 이전 세션은 조회 200, 쓰기 409. 새 키 등록 뒤 이전 세션 401. 서버 시험 전·후 각 1건, 브라우저 7건 통과 | Swift 6.1.3, Linux ARM64, Chromium 158.0.8127.108 | [fixture 표](#fixture-준비-실행-정리)의 호스트 전환 | `HostMigrationBrowserFixtureTests.testHostMigrationBrowserPhase` | `f5cbc33` | 자동 | 격리 통합 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7505041978) |
| `SR-HOST-587-RECOVERY-04` | 합성 계정, 일회용 PostgreSQL과 Mailpit | 비밀번호 변경 뒤 이전 비밀번호와 세션 거부, 링크 재사용 거부. 서버 시험 1건 통과 | Swift 버전 미확인, Playwright 1.65.1, Chromium Headless Shell 159.0.8154.6 | [fixture 표](#fixture-준비-실행-정리)의 계정 복구 | `RecoveryBrowserFixtureTests.testLiveRecoveryConfirmationWithBrowser` | `f5cbc33` | 자동 | 격리 통합 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7505238898) |
| `SR-HOST-587-PUBLIC-03` | 공개 샘플 1.0.0과 CSRF 쿠키 경계, HTTPS 경로 11개 | 기록한 11개 경로가 호스트 계약과 일치 | 미확인 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7514595849) |
| `SR-HOST-587-MAILPIT-05` | 합성 계정의 재설정·확인 메일 | 첫 확인 204, 재사용 422, 오류에 토큰 없음. 1건 통과 | Swift 6.1.3, Linux ARM64, PostgreSQL 16 | `RUN_MAILPIT_INTEGRATION_TESTS` | `AccountActionTokenDBTests.testMailpitReceivesPersistedActionLinksThatHTTPConsumesOnlyOnce` | `eb97024` | 자동 | 격리 통합 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7517367997) |
| `SR-HOST-587-MAILPIT-06` | 같은 메일 시험과 인증을 요구하는 Mailpit의 STARTTLS·TLS | 실행 3건, 실패와 skip 0 | Swift 6.1.3, Linux ARM64, PostgreSQL 16 | `RUN_MAILPIT_INTEGRATION_TESTS`, `RUN_SMTP_INTEGRATION_TESTS` | 위 시험, `SMTPMailSenderTests.testTLSMailpitIntegration` | `c529aac` | 자동 | 격리 통합 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7526269939) |
| `SR-HOST-587-ROLLBACK-06` | 새 기동·스모크 실패, 이전 환경 파일 분실과 변조 | 이전 커밋과 시크릿 복원 또는 중단. 배포 계약 시험 6건 통과 | 미확인 | 없음 | 미확인 | `c529aac` | 자동 | 격리 통합(Compose와 스모크는 대역) | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7523457223)<br>별도 근거: 같은 `c529aac`의 [lint job](https://github.com/object-so/swiftregistry-io/actions/runs/48099431883/job/147594965041)에서 `test_deploy_transaction.py`의 복원·중단 시험이 통과했다. 원래 6건과 같은 시험인지는 미확인이다. |
| `SR-HOST-587-APP-GUARD-04` | 사용자 콘솔 경로 24개 × 3언어 익명 GET | 72건 모두 해당 언어 로그인으로 307, `Set-Cookie` 없음 | 미확인 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7524784340) |
| `SR-HOST-587-WT-01` | 같은 브라우저 세션에서 owner를 admin 또는 member로 강등, 최고운영자를 support로 강등(N10) | 강등 뒤 결제, 토큰, 감사 문서는 404, no-store이고 owner 자료가 없다. 메뉴로 결제에 다시 들어가면 404다. 운영자 콘솔은 개요 메뉴만 남긴다. 3건 통과. 뒤로 가기로 이전 화면을 열면 세션 확인 창이 화면을 덮고 새로고침을 요구한다([조합표](../p2-host-org/host-auth-org-role-matrix.md) N10). | [작업 트리 실행](#bb11091-작업-트리-실행) | 없음 | `organization-roles.spec.ts`의 `an owner demoted to {역할} gets no owner content from documents, navigation or the session recheck`, `operator.spec.ts`의 `a superadmin demoted to support loses the privileged sections on recheck and reload` | `bb11091` 위의 작업 트리 | 자동 | 모의 API | [작업 트리 실행](#bb11091-작업-트리-실행) |
| `SR-HOST-587-WT-02` | `LEGACY_APP_ORIGIN_UNTIL`만 미래, 과거, 미래로 바꿔 같은 바이너리를 세 번 기동 | 닫으면 이전 호스트의 로그인과 세션은 409, 새 호스트의 로그인은 200이다. 되돌린 뒤 폐기한 세션 3개는 두 호스트에서 401, 소비한 재설정 토큰은 422, 이전 비밀번호는 401이다. 유효한 세션은 200이고 감사 기록은 남는다. | [작업 트리 실행](#bb11091-작업-트리-실행) | 없음 | 저장소에 없는 임시 스크립트 | `bb11091` 위의 작업 트리 | 수동 | 격리 통합(재설정 토큰은 SQL로 넣음) | [작업 트리 실행](#bb11091-작업-트리-실행) |

ID에 `-WT-`가 있는 행은 작업 트리 실행에 이 원장이 붙인 이름이며 이슈 코멘트에는 없다.

## #587 고위험 사례

2026-11-13 초기 감사의 14건이다. 원본은 커밋되지 않은 로컬 파일(`587-initial-audit.json`)이고 요약은 [#587 코멘트](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-6859992375)에 있다. "조합"은 [조합표](../p2-host-org/host-auth-org-role-matrix.md)의 행 번호다. 쿠키, 캐시, 감사, 결제의 세부 기대값은 그 행과 [호스트 계약](../p2-host-org/host-contract.md)을 따르고, 시험이 실제로 판정한 결과는 아래 두 번째 표에 적는다. 어느 행도 운영 전환의 완료 근거가 아니다.

| ID | 입력 | 예상 결과 | 조합 | 근거와 남은 확인 |
|---|---|---|---|---|
| P2G-H01 | 호스트 전용 세션과 CSRF | 부모 도메인으로 쿠키를 공유하지 않는다 | A3, A4, A10 | `SR-HOST-587-RP-03`(격리) |
| P2G-H02 | 새 RP와 이전 RP의 등록, 인증, 복구 | 이전 키를 보존하고 새 호스트에서 새로 등록한다 | A3, A7 | `SR-HOST-587-RP-03`, [앞선 격리 실증](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7192128024). 실제 기기 미확인 |
| P2G-H03 | OIDC·SAML의 이전·새 origin, 600초 만료, 재사용 | 다른 origin과 재사용을 거부한다 | A7, A8, A18 | 저장소 시험만 있음. 실제 IdP 미확인 |
| P2G-H04 | 초대·재설정·확인 링크의 fragment, 지연되거나 만료된 메일 | 토큰을 query와 오류에 남기지 않고 한 번만 소비한다 | B6 | `SR-HOST-587-RECOVERY-04`, `SR-HOST-587-MAILPIT-05`, `SR-HOST-587-MAILPIT-06`(격리). 외부 메일과 지연 전달 미확인 |
| P2G-H05 | 조직 0개·1개·여러 개, URL, 새로고침, 여러 탭, 늦은 응답 | 선택 전에는 조직 자료를 보여 주지 않고 전환하면 이전 자료를 버린다 | O1~O7, N4 | `web/e2e/organization-roles.spec.ts`(모의 API, 강등 시험 2건은 작업 트리), [앞선 브라우저 시험](https://github.com/object-so/swiftregistry-io/issues/584#issuecomment-6764521090). 여러 탭의 현재 실행 미확인 |
| P2G-H06 | 역할, Team, 상한, 회수, 다른 조직의 owner | 다음 요청부터 현재 역할로 판정하고 다른 조직은 404다 | B1~B14, N5, N9, N10 | 저장소 시험, `SR-HOST-587-WT-01`(모의 API). 뒤로 가기에서도 권한을 다시 확인한다(N10). |
| P2G-H07 | 이전 호스트로 돌아온 결제창 | 이전 호스트에서 과금하지 않고 새 호스트에서 다시 준비한다 | A8 | 저장소 시험. 브라우저 결과 미확인 |
| P2G-H08 | 결제사 응답 유실, 중복·역순 이벤트 | 같은 주문을 유지하고 이벤트를 한 번만 반영한다 | B4, B14, N6 | [격리 혼합 실증](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7206204574), E04, E05, E06, [사건 통제 표](#사건-순서와-지연의-통제). 실제 Toss 시험 상점 미확인 |
| P2G-H09 | 일부만 바뀐 DNS·TLS, 섞인 이미지와 설정 | 두 경로가 같은 공개 응답을 준다. 섞인 이미지와 환경은 404로 닫힌다 | A17, N7 | [부분 해석 실증](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7206105794), [이미지·환경 조합](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7265150220)(격리). 실제 DNS와 TTL 미확인 |
| P2G-H10 | 새 RP, 권한, 결제 자료와 이전 바이너리 | 자료가 바뀐 뒤에는 이전 버전 복귀보다 전진 수정을 먼저 판단한다 | 해당 행 없음. [전환 계획](../p2-host-org/infra-transition.md) | `SR-HOST-587-ROLLBACK-06`(대역 포함). 운영 복귀 미확인 |
| P2G-H11 | registry의 `api` scope, 발행·로그인, 서명 URL Range | 등록 경로만 통과하고 서명 URL은 권한 판정 뒤에만 발급한다 | A13~A16, N1, N8 | `SR-HTTP-598-RANGE-02`(외부), 엣지 fixture(대역) |
| P2G-H12 | 운영자 영역과 별도 MFA | 고객 owner의 세션으로 운영자 기능을 쓸 수 없다 | A9~A12, N2, N3 | 저장소 시험. 운영자 호스트를 열지 않아 운영 결과 미확인 |
| P2G-H13 | 캐시 지시와 토큰·Location 가림 | 인증 응답은 no-store이고 오류에 토큰을 넣지 않는다 | A2, A17, N10 | `P2-587-*`와 `SR-HOST-587-APP-GUARD-04`(익명 외부). 로그인 뒤 실패 응답의 외부 결과 미확인 |
| P2G-H14 | 이전 호스트를 닫은 뒤의 되돌림 | 회수와 소비 기록을 보존하고 폐기한 자격을 되살리지 않는다 | 해당 행 없음. [호스트 계약](../p2-host-org/host-contract.md#전환중단되돌림) | `SR-HOST-587-WT-02`(격리). 부분 확인이다. 엣지, 웹, 이전 바이너리, 패스키, 결제, 권한 철회를 포함한 되돌림은 미확인이다. 고객 로그아웃은 세션 행을 지우고 감사를 남기지 않으므로 로그아웃의 회수 기록은 보존되지 않는다. 의도한 동작인지는 미확인이다. |

다음 표는 시험 본문의 판정문에서 옮긴 결과다. "(작업 트리)"로 표시한 시험은 [작업 트리 실행](#bb11091-작업-트리-실행)의 결과이고 CI 결과는 미확인이다. 그 밖의 시험은 모두 `d23ce86`의 [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156), [웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675324), [lint job](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675240) 가운데 해당 job에서 통과했고, 도구 버전과 정리는 [CI 환경표](#d23ce86-ci-환경과-정리)에 있다. 이름에 `DBTests`가 있는 시험과 `SAMLTests.testRequestIDSingleUseAndExpiry`, `FluentOrgStoreTests`, `FluentAuditLogTests`는 일회용 PostgreSQL을, `S3SignedDownloadIntegrationTests`는 TLS를 켠 일회용 MinIO를 쓴다. 나머지 서버 시험은 프로세스 안의 앱과 시험용 대역을 쓴다. "미확인"은 그 결과를 판정하는 시험을 찾지 못했다는 뜻이고, "해당 없음"은 그 사례에 적용되지 않는다는 뜻이며 이유를 함께 적는다.

| ID | 시험 | 쿠키 | 캐시 | 감사 | 결제 |
|---|---|---|---|---|---|
| P2G-H01 | `CSRFGuardTests.testCSRFEndpointIssuesSecureBoundCookie`, `AccountCredentialContractTests.testActionCookiesAreHostOnlyHttpOnlyAndBounded`, `AuthUnitTests.testSessionCookieAttributes` | CSRF 쿠키는 `__Host-` 이름, Secure, SameSite=Lax, Path=/이고 Domain이 없다. 계정 작업 쿠키도 Domain이 없고 HttpOnly다. 세션 쿠키는 HttpOnly, Secure, SameSite=Lax까지 판정하며 Domain 부재는 미확인이다. | CSRF 응답은 `private, no-store`다. | 해당 없음. 쿠키 속성을 정하는 사례이며 감사를 남기는 업무 동작이 없다. | 해당 없음. 로그인 전후의 쿠키만 다루며 결제 경로를 호출하지 않는다. |
| P2G-H02 | `AccountTeamSecurityDBTests.testPasskeyMigrationRequiresExplicitOriginalRPAndPreservesLegacyWriters`, `DashboardHostMigrationTests.testLegacyBoundaryDoesNotGrantBusinessWritesOrNewPasskeys` | 이전 호스트의 패스키 등록 요청은 409이고 `Set-Cookie`가 없다. | 같은 409 응답은 `no-store`다. | 미확인 | 해당 없음. 패스키 등록과 인증 단계이며 결제 경로를 호출하지 않는다. |
| P2G-H03 | `SSODBTests.testNewSSOContextRejectsAnotherHostButPreservesAnOldHostCallback`, `SSODBTests.testJITSessionAndStateReplay`, `SSODBTests.testExistingNonMemberAndExpiredAttemptDenied`, `SAMLTests.testRequestIDSingleUseAndExpiry` | 다른 호스트의 콜백은 401이고 세션 쿠키가 없다. 원래 호스트의 콜백은 303이고 세션이 1건 생긴다. | 미확인 | 첫 로그인으로 계정을 만들 때 `sso.jit.created`가 1건 남는다. 거부의 감사는 미확인이다. | 해당 없음. 외부 로그인 단계이며 결제 경로를 호출하지 않는다. |
| P2G-H04 | `AccountActionTokenDBTests.testRecoveryHTTPResetRevokesSessionsAndRequiresNewPasswordLogin`, `AccountRecoveryRouteTests.testServiceErrorsHaveNoSensitiveDetailOrCookies` | 재설정에 성공하면 세션 쿠키를 만료시킨다. 오류 응답에는 `Set-Cookie`가 없다. | 오류 응답은 `private, no-store`이고 본문에 토큰이 없다. | 같은 링크를 다시 내도 `auth.password.reset`은 1건이다. | 해당 없음. 계정 메일 링크를 소비하는 단계이며 결제 경로를 호출하지 않는다. |
| P2G-H05 | `web/e2e/organization-roles.spec.ts`의 조직 수와 역할 시험 7건, 강등 시험 2건(작업 트리) | 해당 없음. 조직 선택은 주소의 `org`로 전하며 이 사례가 새 쿠키를 만들지 않는다. | 조직을 지정한 결제, 토큰, 감사 문서는 no-store다(작업 트리, 모의 API). 조직 전환 뒤 이전 조직의 패키지와 검색어는 남지 않는다. | 미확인 | 결제 화면은 owner에게 200, admin과 member에게 404다. 응답은 모의 API가 만든다. |
| P2G-H06 | `DemotedOwnerWebhookDBTests.testDelayedWebhookSettlesOnceWithoutRestoringDemotedOwnerAccess`, `FluentOrgStoreTests.testStaleOwnerCannotMutateAfterDemotion`, `TossBillingDBTests.testNonOwnerTeamServiceAndOperatorCallersNeverReachTheProvider`(작업 트리), `SR-HOST-587-WT-01`(작업 트리) | 강등 뒤에도 같은 세션으로 요청하며 결제, 토큰, 감사 문서는 404다(작업 트리, 모의 API). | 강등 전후의 결제, 토큰, 감사 문서는 no-store다(작업 트리, 모의 API). 뒤로 가기는 브라우저 안의 이전 화면을 세션 확인 창으로 덮고 권한을 다시 확인한다. | 미확인 | 강등된 owner의 결제 조회와 해지는 404다. 늦게 온 웹훅은 한 번만 반영되어 결제 1건이 `paid`로 남는다. admin, member, Team 구성원, 회수된 owner, 조직에 속하지 않은 사용자는 결제 경로 11개에서 404이고 결제사 호출은 0건이다(작업 트리). |
| P2G-H07 | `DashboardHostMigrationTests.testLegacyHostRejectsOrganizationResourceReads`, `DashboardHostMigrationTests.testLegacyOriginCannotUseThePrimaryHostToBypassRecoveryRestrictions` | 이전 origin에서 새 호스트로 보낸 로그인과 조직 생성 요청은 409이고 `Set-Cookie`가 없다. | 이전 호스트의 `billing/authorize` 요청은 409, `no-store`, `Vary: Cookie`다. | 미확인 | 이전 호스트에서는 `billing/authorize` 처리기를 호출하지 않는다. 처리기는 시험용 대역이며 실제 청구 0건과 새 호스트의 재준비는 미확인이다. |
| P2G-H08 | `TossBillingDBTests.testReconcileResponseLossReadsPaidOrderWithoutChargingAgain`, `TossBillingDBTests.testWebhookDuplicateIsProcessedOnceAndBadSignatureCannotInsert`, `TossBillingDBTests.testWebhookPartialFullCancellationDuplicateReverseAndMismatches`, E04~E07의 작업 트리 시험 | 해당 없음. 웹훅은 서명으로 인증하는 서버 사이의 요청이며 세션 쿠키를 쓰지 않는다. | 해당 없음. 결제사와 서버 사이의 요청이며 브라우저 캐시를 거치지 않는다. | 미확인 | 응답을 잃어도 주문은 1건이고 조회로 `paid`가 된다. 같은 이벤트는 1건만 저장한다. 늦게 온 과거 상태는 취소 결과를 바꾸지 않는다. 다른 조직의 주문을 가리키는 웹훅은 그 주문의 조직만 바꾸고, 이전 키의 삭제 이벤트는 새 키와 구독을 바꾸지 않는다(작업 트리). |
| P2G-H09 | [caddy job](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675148)의 경로 확인 39건(합성 upstream). 실제 Next와 Vapor를 결합한 시험은 CI에서 skip된다. | 미확인 | 미확인 | 미확인 | 구·신 버전을 섞은 [격리 실증](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7206204574)에서 부분 취소, 중복, 이전 이벤트 뒤에도 잔액 5,000원과 고유 이벤트 2건이 유지됐다. DNS가 일부만 바뀐 상태의 결제는 미확인이다. |
| P2G-H10 | `test_deploy_transaction.py`의 `test_up_or_smoke_failure_restores_recorded_commit_and_secrets`, `test_versioned_env_rollback_restores_exact_file_and_redirects`(Docker와 스모크는 대역), `OperatorPersistenceDBTests.testOperatorMigrationRevertPreservesCustomers` | 미확인 | 해당 없음. 자료 보존과 배포 복귀를 다루며 응답의 캐시 지시를 바꾸지 않는다. | 미확인 | 미확인 |
| P2G-H11 | `SourceArchiveRouteTests.testByteRange`, `SourceArchiveRouteTests.testUnsatisfiableRangeReturns416`, `ReadDenyAuditRouteTests.testProductionPrivateArchiveValidatesRangeBeforeSigning`, `S3SignedDownloadIntegrationTests.testSignedDownloadAndExpiryWithTLS` | 해당 없음. registry 경로는 쿠키로 신원을 얻지 않는다([조합표](../p2-host-org/host-auth-org-role-matrix.md) 2.3절 C12). | 서명 URL의 응답은 `private, no-store`다. 서명이 없거나 바뀌었거나 만료된 URL은 403이다. | 미확인 | 해당 없음. 내려받기는 결제사를 호출하지 않는다. 전송량 계량은 `SR-OPS-606-QUOTA-CI-04`에 있다. |
| P2G-H12 | `OperatorSessionGuardTests.testCustomerCookieAndForwardedHostCannotEnterOperatorHandler`, `OperatorHostBoundaryTests.testAdminHostCannotReachCustomerAndCustomerPreflightCannotOpenOperatorAPI`, `OperatorRealmSeparationDBTests.testBothRealmCookiesResolveOnlyTheOperatorSessionOnOperatorRoutes` | 고객 세션 쿠키로 운영자 경로를 열면 401이다. 운영자 호스트의 고객 CSRF 경로는 404이고 `Set-Cookie`가 없다. | 미확인 | 두 쿠키를 함께 보낸 시험에서 `operator.context.denied`는 0건이다. 고객 쿠키만 보낸 거부의 감사는 미확인이다. | 고객 쿠키로 운영자 결제 경로를 부른 결과는 미확인이다. 반대 방향으로 운영자 쿠키를 고객 결제 경로 11개에 보내면 401이고 결제사 호출은 0건이다(`TossBillingDBTests.testNonOwnerTeamServiceAndOperatorCallersNeverReachTheProvider`, 작업 트리). |
| P2G-H13 | `DashboardCachePolicyTests.testManagementErrorsAndRouterMissesArePrivate`, `DashboardCachePolicyTests.testManagementSuccessIsPrivateForAnonymousCookieAndBearerRequests`, `ReadAuthorizationRouteTests.testCredentialedErrorResponseIsNotSharedCacheable`, `FluentAuditLogTests.testAuditPayloadRedactsSecretsBeforePersistence`, `SR-HOST-587-WT-01`(작업 트리) | 익명 외부 응답 8건에 `Set-Cookie`가 없다(`P2-587-*`). 로그인 뒤 실패 응답은 미확인이다. | 관리 API의 성공과 404는 `private, no-store`이고 `Vary`에 Cookie와 Authorization이 있다. 다른 조직 토큰의 패키지 404도 `private, no-store`다. 로그인 뒤 앱 화면 HTML은 결제, 토큰, 감사, 패키지 준비 문서와 운영자 콘솔 문서가 no-store다(작업 트리, 모의 API). 다른 화면의 HTML은 미확인이다. | 감사 행의 여섯 필드에서 토큰과 비밀번호를 가린 뒤 저장한다. | 해당 없음. 캐시 지시와 비밀값 가림을 다루며 결제 상태를 바꾸지 않는다. |
| P2G-H14 | `SR-HOST-587-WT-02`(작업 트리, 임시 스크립트). 저장소 시험 `DashboardHostMigrationTests.testExpiredLegacyLoginFailsWithoutBlockingPrimaryLogin`은 기한이 지난 이전 호스트의 로그인 409와 새 호스트의 통과만 판정한다. | 되돌린 뒤 폐기한 세션 쿠키 3개는 두 호스트에서 401이고 유효한 세션은 200이다. 쿠키 속성은 미확인이다. | 미확인 | 되돌린 뒤에도 `auth.login.failed` 1건, `auth.login.succeeded` 6건, `auth.password.reset` 1건이 남는다. 고객 로그아웃의 감사는 없다. | 미확인 |

## fixture 준비, 실행, 정리

명령은 저장소 루트에서 실행한다. 모두 격리 환경 전용이며 운영 주소와 운영 자격을 넣지 않는다.

| 범위 | 준비와 플래그 | 실행 | 정리와 끝난 뒤 확인 |
|---|---|---|---|
| 호스트 엣지(#587) | Caddy 바이너리와 시험용 인증서. 루프백의 합성 upstream을 쓴다. `python3 -O`에서는 실행을 거부한다. | `python3 scripts/test-host-migration-edge.py --caddy <바이너리> --cert <pem> --key <pem> --ca <pem>` | 스크립트가 끝날 때 Caddy와 합성 upstream을 종료하고 결과에 `ownedChildrenStopped`를 남긴다. 스크립트에는 입력으로 준 인증서를 지우는 명령이 없으므로 인증서를 만든 쪽이 지운다. |
| Caddy 정책 | CI의 caddy job과 같은 도구 | `python3 -m unittest discover -s infra/caddy/tests -p 'test_*.py'` | CI는 작업 경로를 비우고 부재를 확인한다. |
| 호스트 전환(#587) | `RUN_HOST_MIGRATION_LIVE_TESTS=1`, `HOST_MIGRATION_LIVE_RUN_ID`(소문자 16진수 12~24자), `HOST_MIGRATION_LIVE_PHASE=before` 또는 `after`. DB 이름은 `swiftregistry_test_host_live_<실행 ID>`이고 `before`는 빈 스키마를 요구한다. | `swift test --package-path server --filter HostMigrationBrowserFixtureTests` | `after`가 통과하면 시험이 스키마를 되돌린다. `before`는 다음 단계를 위해 스키마를 남긴다. 서버는 `POST /api/__host_fixture/complete`에 `X-Host-Fixture: <실행 ID>`를 보내면 끝난다. 컨테이너와 인증서를 지우는 명령은 시험에 없다. 실행 기록([#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7505041978))에는 컨테이너와 인증서의 부재를 확인했다고 적혀 있다. |
| 계정 복구(#587) | `RUN_RECOVERY_LIVE_TESTS=1`, `RECOVERY_LIVE_RUN_ID`(16진수 12~32자), `RECOVERY_LIVE_APP_URL`, `MAILPIT_TEST_URL`. DB 이름은 `swiftregistry_test_recovery_live_<실행 ID>`이다. | `swift test --package-path server --filter RecoveryBrowserFixtureTests`와 `pnpm --dir web run e2e:recovery-live` | [복구 시험 절차](../../web/e2e/RECOVERY-LIVE.md)에 따라 종료 요청을 보내고 Swift 시험의 최종 결과를 기다린다. 시험이 자기 스키마를 되돌린다. |
| 메일 | `RUN_MAILPIT_INTEGRATION_TESTS`, `RUN_SMTP_INTEGRATION_TESTS`, `RUN_OPERATOR_SMTP_INTEGRATION_TESTS` | `swift test --package-path server --filter <시험 이름>` | 링크 소비 시험(`AccountActionTokenDBTests`)은 끝날 때 스키마를 되돌린다. 메일 컨테이너만 지우는 명령은 저장소에서 확인하지 못했다. `make dev-down`은 개발용 Compose 전체를 내리는 명령이라 격리 실행의 정리 명령으로 쓰지 않는다. 실행 기록([#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7526269939))에는 컨테이너와 임시 CA를 제거했다고 적혀 있다. |
| 서버 통합 | `RUN_DB_INTEGRATION_TESTS=1`, `RUN_REDIS_INTEGRATION_TESTS=1`, `RUN_S3_INTEGRATION_TESTS=1` | `swift test --package-path server` | 시험이 스키마를 되돌리고 러너가 서비스 컨테이너를 제거한다. 결제 시험(`TossBillingDBTests`), 운영자 초기 설정 시험(`OperatorBootstrapDBTests`), CLI 시험(`CLIBoundaryTests`)은 별도 이름의 DB를 만들고 끝나면 지운다. CI가 공유하는 기본 DB `swiftregistry`와 버킷 이름은 고정값이라 실행별 소유 표식이 없다. |
| 선택 시험 | `RUN_SEARCH_PERF`, `RUN_SWIFTPM_LIVE_TESTS`, `RUN_SWIFTPM_TRUSTED_OIDC_LIVE_TESTS`, `RUN_CANDIDATE_OSV_OFFLINE_LIVE_TESTS` | 위와 같다. | 플래그가 없으면 skip되며 통과로 세지 않는다. 서명 발행 시험은 CI server job에서 `scripts/server-signed-tls.py`가 플래그를 켠다. |
| 웹 E2E | `pnpm --dir web run e2e:install`. 응답은 `web/e2e/mock-api-server.mjs`가 만든다. | `pnpm --dir web run e2e` | CI는 재시도 1회, 작업자 1개다. 끝나면 작업 경로를 비우고 러너가 컨테이너를 제거한다. |
| 릴리스 격리와 복원(#595, #606) | 빌드한 서버 바이너리와 Docker. PostgreSQL과 Redis 이미지의 기본값은 digest로 고정되어 있다. 객체 저장소는 서명과 만료를 검사하는 대역이다. | `python3 scripts/test-release-quarantine.py --server-binary <바이너리>` | 라벨 `swiftregistry.run=<실행 ID>`가 붙은 컨테이너, 볼륨, 네트워크만 지우고 0건인지 다시 조회한다. 남으면 실패로 끝난다. SIGKILL 뒤의 회수는 미확인이다. |

근거 코멘트가 소유 자원의 회수를 적은 격리 실행은 다음과 같다. 괄호는 코멘트가 적은 자원이다. `SR-HOST-587-RP-03`(컨테이너, 인증서, 소스), `SR-HOST-587-RECOVERY-04`(컨테이너, 시험 브라우저, 캡처, 소스), `SR-HOST-587-MAILPIT-05`(수신함, DB, 컨테이너, 네트워크, 이미지, 소스), `SR-HOST-587-MAILPIT-06`(컨테이너, 네트워크, 소스, CA, 자격, 이미지 참조), `SR-HOST-587-ROLLBACK-06`(임시 파일), `SR-BILLING-585-EDGE-03`(컨테이너, 네트워크, 스풀, 인증서, 소스), `SR-BILLING-585-EDGE-04`(Caddy 프로세스, upstream, 인증서, 스풀), `SR-BILLING-585-EDGE-05`(프로세스, 컨테이너, 네트워크, 소스, 이미지), `SR-PUBLIC-598-PAGINATION-01`과 `SR-MIRROR-606-ROUNDTRIP-02`(컨테이너, 네트워크, 이미지, 소스), `SR-OPS-606-SEARCH-03`(컨테이너, 네트워크, 소스), `SR-SEARCH-606-PERF-0193`(컨테이너, 네트워크, 소스, 이미지 참조), `SR-OPS-606-SEARCH-04`(컨테이너, 볼륨, 네트워크, 임시 파일, 이미지), `SR-MIRROR-606-RETRY-04`와 `SR-MIRROR-606-RETRY-05`(임시 Registry, CA 신뢰, 소비 프로젝트, 컨테이너, 이미지), `SR-MIRROR-606-UPSTREAM-01`(임시 파일), `SR-MIRROR-606-LIVE-CLI-03`(컨테이너, 이미지, 소스, 소비 프로젝트), `SR-SKILL-605-LOAD-01`과 첫 번째 `SR-SKILL-605-LOAD-02`(임시 프로젝트), `SR-SKILL-605-EVIDENCE-01`(컨테이너, 이미지, 소스), `SR-OPERATOR-594-AUDIT-03`(브라우저, 컨테이너, TLS 파일, 빌드 경로). `SR-OPS-606-RESTORE-01`과 `SR-OPS-606-ENTERPRISE-01`은 각 행에 적었다. 여기에 없는 행의 회수 여부는 이 목록으로 판단하지 않는다.

시각과 사건 순서는 다음처럼 통제한다.

- `DemotedOwnerWebhookDBTests`와 `OperatorTargetLockDBTests`는 정해진 시간을 기다리지 않고 PostgreSQL에서 막힌 질의를 관찰해 순서를 맞춘다.
- 강등 뒤 웹훅 시험의 최종 DB 상태는 이벤트 1건, 결제 완료, 잔액 유지, 역할 member다.
- TLS 시험 자원은 `scripts/server-signed-tls.py`가 `owner.json`에 저장소, 실행, 시도, job을 적는다. CI가 소유를 확인한 뒤 지운다. 작업 경로는 `scripts/ci-cleanup-workspace.sh`가 비우고 부재를 확인한다.

### 사건 순서와 지연의 통제

아래 결과는 모두 시험용 결제사 대역이나 격리 환경의 값이다. 실제 결제사의 재전송과 실제 DNS의 전파는 미확인이다. 결제 시험의 회수 조건은 [fixture 표](#fixture-준비-실행-정리)의 서버 통합 행을 따른다.

| 사건 | 통제하는 방법 | 최종 상태 | 회수 조건 | 근거 |
|---|---|---|---|---|
| 결제 응답 유실 | 결제사 대역이 청구를 기록한 뒤 응답을 버린다(`setLoseResponse(true)`). | 확인 요청은 502다. 대사 뒤 주문 1건, 조회 1건, 결제 `paid`, 확인 `completed`, Pro다. | 시험이 만든 DB를 끝날 때 지운다. | `TossBillingDBTests.testReconcileResponseLossReadsPaidOrderWithoutChargingAgain` |
| 결제 응답 지연 | 청구 응답을 돌려주기 전의 콜백에서 61초 뒤의 시각으로 대사를 시도한다. | 대사는 조회하지 않고 lease를 유지한다. 청구는 1건이고 끝난 뒤 lease가 풀린다. | 위와 같다. | `TossBillingDBTests.testReconciliationCannotTakeOverWhileAutomaticChargeMayStillSucceed` |
| 결제 조회 지연 | 조회 콜백 안에서 다른 연결로 커밋 상태와 잠금을 확인한다. | 조회 예약이 이미 커밋되어 있고 조직, 예약 작업, 결제 행의 잠금을 얻을 수 있다. 조회와 청구는 각 1건이다. | 위와 같다. | `TossBillingDBTests.testPaymentLookupRunsAfterReservationCommitsWithoutHoldingLocks`(작업 트리) |
| 지연되고 중복된 웹훅 | 강등을 커밋한 뒤 보낸다. 결제 advisory lock을 잡고 막힌 질의를 관찰해 순서를 맞춘다. | 이벤트 1건, 결제 `paid`, 잔액 유지, Pro 유지, 역할 member다. | 시험이 성공하거나 실패해도 토큰을 지우고 마이그레이션을 모두 되돌린다. | `DemotedOwnerWebhookDBTests.testDelayedWebhookSettlesOnceWithoutRestoringDemotedOwnerAccess` |
| 역전된 웹훅 | 본문의 `createdAt`을 01:00~04:00(UTC)으로 정하고 도착 순서를 바꾼다. | 부분 취소 뒤에 온 과거 취소와 전액 취소 뒤에 온 `DONE`을 무시한다. 결제 `canceled`, 잔액 0, Free다. | 시험이 만든 DB를 끝날 때 지운다. | `TossBillingDBTests.testWebhookPartialFullCancellationDuplicateReverseAndMismatches` |
| DNS 일부 반영 | 두 버전의 API를 같은 PostgreSQL에 붙이고, 같은 이름을 쓰는 Caddy 두 개로 클라이언트마다 연결 주소를 나눈다(`--connect-to`). | 두 경로가 각 버전으로 응답하고 공개 목록의 바이트가 같다. v0.18.0 경로에서 강등된 owner의 결제 조회가 200에서 404로 바뀌었다. | 컨테이너 5개와 네트워크를 회수했다. 부재 확인은 기록에 없다. | [부분 해석 실증](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7206105794), [혼합 버전 실증](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7206204574) |
| 이미지와 환경의 불일치 | 기존·신규 이미지와 환경 파일을 네 가지로 조합한다. | 맞는 조합만 200이다. 이전 이미지만 되돌리면 app과 console이 모두 404다. | 컨테이너, 네트워크, 이미지, 빌더, 인증서를 지운다. | [이미지·환경 조합](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7265150220) |
| 이전 호스트의 기한 만료 | 단위 시험은 시계를 주입하고, 격리 실행은 `LEGACY_APP_ORIGIN_UNTIL`만 바꿔 다시 기동한다. | 기한 뒤 이전 호스트는 409, 새 호스트는 200이다. | 라벨 `swiftregistry.run`의 자원이 0건이고 실행 디렉터리가 없다. | `DashboardHostMigrationTests.testExpiredLegacyLoginFailsWithoutBlockingPrimaryLogin`, `SR-HOST-587-WT-02` |

## #585 결제 수용 E01~E10

원본은 커밋되지 않은 로컬 파일(`585-ready-acceptance-map.json`, 기준 `5c3725e`)이고 [#585 코멘트](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-6819397642)가 이를 언급한다. 저장소에 표가 없어 원본의 예상 결과를 빠짐없이 여기로 옮겼다. "시험 ID" 칸에는 `d23ce86`의 본문에서 해당 결과를 판정하는 것을 확인한 시험과, "(작업 트리)"로 표시한 새 시험만 적고, 판정하는 시험을 확인하지 못한 결과는 같은 칸에 "미확인"으로 적는다. "미확인"이 남은 행은 수용 완료가 아니다. 파일을 적지 않은 서버 시험은 `server/Tests/RegistryWorkerTests/TossBillingDBTests.swift`에 있고 `TossPaymentReceiptTests`는 `server/Tests/RegistryAPITests`에 있다. "(작업 트리)" 시험은 [작업 트리 실행](#bb11091-작업-트리-실행)에서 통과했고 CI 결과는 미확인이다. E01~E08에 적은 나머지 서버 시험은 `d23ce86`의 [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156)에서 이름별로 모두 통과했다. 웹 단위 시험은 [웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675324) 로그에 파일 단위 통과로 남아 있다. 두 job의 도구 버전과 정리는 [CI 환경표](#d23ce86-ci-환경과-정리)에 있다.

| ID | 입력·fixture | 예상 결과와 기록된 결과 | 도구 버전 | 플래그 | 시험 ID | SHA | 실행 | 구분 | 근거 |
|---|---|---|---|---|---|---|---|---|---|
| E01 | 조직 A와 B의 키, 구독, 주문, 사용량 | 다른 조직의 고객 키, 확인, 주문을 제출하면 거부한다. 두 조직의 구독, 거래, 사용량은 그대로다. | Swift 6.1.3, Linux x86_64, PostgreSQL 16.15<br>작업 트리 시험은 Linux ARM64 | `RUN_DB_INTEGRATION_TESTS=1` | 고객 키 분리와 거부: `testCustomerKeyIsStablePerOrganizationAndDifferentAcrossOrganizations`, `testOtherCustomerKeyRejectedAndIssueFailureLeavesSubscriptionUnchanged`<br>확인 거부: `testConfirmationCannotBeSubmittedToAnotherOwnedOrganization`<br>주문의 조직 변경과 다른 조직 청구서 거부: `testLegacyPaymentOrderCannotMoveToAnotherOrganization`, `testManualInvoicePrepareRejectsForeignEnvironmentAndRevokedOwner`<br>거부 전후 두 조직의 결제 표 6개가 그대로이고 결제사 호출이 늘지 않음: `testRejectedCrossOrganizationRequestsPreserveBothOrganizationsPaymentsAndUsage`(작업 트리)<br>**미확인**: 실제로 조직을 선택한 브라우저 | `d23ce86`<br>작업 트리 시험은 `bb11091` 위의 작업 트리 | 자동 | 격리 통합(결제사 대역) | [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156), [작업 트리 실행](#bb11091-작업-트리-실행), 아래 실행 기록 |
| E02 | owner가 아닌 호출자, 회수된 owner의 조회·확인·해지 | admin, member, Team, service, operator와 회수된 owner를 거부한다. 결제사 호출은 0건이다. | Swift 6.1.3, Linux x86_64, PostgreSQL 16.15<br>작업 트리 시험은 Linux ARM64 | `RUN_DB_INTEGRATION_TESTS=1` | member 조회 거부: `testPaymentsMemberGets404`, `testOwnerSessionAndCSRFRequiredAndCancellationRemovesKey`<br>admin과 member의 청구서 조회 거부, 청구 0건: `testUsageInvoiceAPIIsOwnerBoundAndExcludesOtherEnvironment`<br>admin 확인 거부, 청구 0건: `testExpiredConfirmationAndCurrentAdminCannotCharge`<br>해지를 기다리던 중 회수된 owner 거부, 키 삭제 0건: `testCancellationWaitingForBillingLockObservesOwnerRevocation`<br>결제 경로 11개에서 admin, member, Team 구성원, 회수된 owner, 조직에 속하지 않은 사용자는 404, 운영자 쿠키와 서비스 Bearer는 401이고 결제사 호출 0건: `testNonOwnerTeamServiceAndOperatorCallersNeverReachTheProvider`(작업 트리)<br>**미확인**: 실제 API를 쓰는 브라우저에서의 거부 화면 | `d23ce86`<br>작업 트리 시험은 `bb11091` 위의 작업 트리 | 자동 | 격리 통합(결제사 대역) | [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156), [작업 트리 실행](#bb11091-작업-트리-실행), 아래 실행 기록 |
| E03 | 서버가 확정한 결제 확인 | 확인하기 전에 조직명, Pro, 부가세를 포함한 9,900원, UTC 적용 기간, 마스킹한 카드를 보여 준다. 명시적으로 승인하기 전에는 청구가 0건이다. 전환, 만료, 재사용, 다른 계정의 제출을 막는다. | Swift 6.1.3, Linux x86_64, PostgreSQL 16.15. 웹은 Node 24.22.3, vitest 4.1.12<br>작업 트리 시험은 Linux ARM64 | `RUN_DB_INTEGRATION_TESTS=1`(서버 시험만) | 서버 확정 값과 승인 전 청구 0건: `testRegistrationReturnsServerConfirmationWithoutChargingOrActivatingPro`, `testPreparationEndpointReturnsConfirmationWithoutAutomaticCharge`<br>화면의 조직명, 금액, 기간, 카드와 명시 승인: `web/components/BillingAuthorization.test.tsx`의 `requires explicit confirmation of the server quote in %s`<br>조직 전환: 같은 파일의 `ignores a late registration result after the selected organization changes`<br>구독 상태 변경: `testReadyConfirmationRejectsChangedSubscriptionWithoutIssuingAnotherKey`<br>만료: `testExpiredConfirmationAndCurrentAdminCannotCharge`<br>같은 확인을 다시 내도 주문과 청구는 1건: `testRepeatedConfirmationUsesOneFrozenOrderAndPeriod`<br>다른 조직: `testConfirmationCannotBeSubmittedToAnotherOwnedOrganization`<br>같은 조직의 다른 owner가 낸 조회와 제출은 404이고 기록과 호출이 그대로: `testConfirmationCannotBeSubmittedByAnotherOwnerOfTheSameOrganization`(작업 트리)<br>**미확인**: 확인 화면의 부가세 표시, 실제 API를 쓰는 브라우저 | `d23ce86`<br>작업 트리 시험은 `bb11091` 위의 작업 트리 | 자동 | 격리 통합(결제사 대역), 웹 단위 시험 | [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156), [웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675324), [작업 트리 실행](#bb11091-작업-트리-실행), 아래 실행 기록 |
| E04 | 두 조직의 해지, 실패, 정지, 삭제 | 조직 A의 변경은 조직 B에 영향을 주지 않는다. 새 키는 이전 키의 삭제 이벤트로 무효가 되지 않는다. | Swift 6.1.3, Linux x86_64, PostgreSQL 16.15<br>작업 트리 시험은 Linux ARM64 | `RUN_DB_INTEGRATION_TESTS=1` | A의 해지와 삭제 뒤 B의 구독 보존과 갱신: `testCancellationAndDeletionPreserveAnotherOrganizationsSubscription`<br>A의 결제 실패 뒤 B의 갱신: `testOneOrganizationFailureDoesNotStopNextOrganization`<br>정지 뒤 등록한 새 키가 이전 키의 삭제 이벤트를 받은 뒤에도 유지되고 조직 B는 그대로: `testNewBillingKeySurvivesSuspensionAndLateDeletionOfThePreviousKey`(작업 트리)<br>**미확인**: 실제 결제사가 보내는 키 삭제 이벤트 | `d23ce86`<br>작업 트리 시험은 `bb11091` 위의 작업 트리 | 자동 | 격리 통합(결제사 대역) | [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156), [작업 트리 실행](#bb11091-작업-트리-실행), 아래 실행 기록 |
| E05 | 결제 성공, 응답 유실, DB 실패 | 결제사 성공, 응답 유실, DB 실패 뒤에도 같은 주문과 고정된 요청 내용을 쓴다. 영수증의 주문, 환경, 고객, 금액, 통화, 상태를 대조한다. 다시 청구하지 않고 같은 결과로 수렴한다. | Swift 6.1.3, Linux x86_64, PostgreSQL 16.15<br>작업 트리 시험은 Linux ARM64 | `RUN_DB_INTEGRATION_TESTS=1`(격리 통합 시험만) | 성공 뒤 DB 실패: `testSuccessfulChargeThenCommitFailureRetainsOrderAndDailyLease`, `testReconcileProviderSuccessAfterCompletionTransactionRollsBack`<br>응답 유실: `testReconcileResponseLossReadsPaidOrderWithoutChargingAgain`<br>실패 뒤 같은 주문으로 재시도: `testRenewalRetrySucceedsWithSameDurableOrder`<br>영수증의 주문, 금액, 통화: `TossPaymentReceiptTests.otherOrganizationOrderOrAmountCannotConfirmPayment`<br>영수증의 상태: `TossPaymentReceiptTests.unsettledCanceledOrNonBillingReceiptCannotConfirmPayment`<br>저장된 결제 요청의 환경과 고객 키를 결제사 클라이언트, 현재 구독과 대조한다. 결제사 영수증에는 두 값이 없다. 다른 환경이면 조회하지 않고, 고객 키가 다르면 Pro를 주지 않음: `testPaidReceiptGrantsProOnlyInItsEnvironmentAndToItsCustomer`(작업 트리)<br>**알려진 한계**: 결제 뒤 구독의 고객 키가 달라져 있으면 결제는 완료로 닫히지만 Pro도 환불도 생기지 않는다. 제품에서 고객 키가 바뀌는 경로는 찾지 못했다<br>**미확인**: 재시도 때 주문 번호 외 요청 내용의 동일성, 결제사 시험 환경 | `d23ce86`<br>작업 트리 시험은 `bb11091` 위의 작업 트리 | 자동 | 격리 통합(결제사 대역), 서버 단위 시험 | [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156), [작업 트리 실행](#bb11091-작업-트리-실행), 아래 실행 기록 |
| E06 | 위조, 중복, 역순, 누락된 웹훅 | 전송 ID를 논리 중복 키로 쓰지 않는다. 위조, 교차 주문, 과거 상태는 혜택을 바꾸지 못한다. 자동결제 성공 웹훅이 없어도 복구한다. | Swift 6.1.3, Linux x86_64, PostgreSQL 16.15<br>작업 트리 시험은 Linux ARM64 | `RUN_DB_INTEGRATION_TESTS=1` | 전송 ID가 달라도 한 번만 처리: `testWebhookWithoutEventIDUsesTransmissionIDAndRejectsMissingIdentity`<br>위조 서명과 같은 이벤트 ID: `testWebhookDuplicateIsProcessedOnceAndBadSignatureCannotInsert`<br>없는 주문, 다른 금액, 과거 상태: `testWebhookPartialFullCancellationDuplicateReverseAndMismatches`<br>웹훅 없이 조회로 복구: `testReconcileResponseLossReadsPaidOrderWithoutChargingAgain`, `testSuccessfulChargeThenCommitFailureRetainsOrderAndDailyLease`<br>다른 조직의 주문을 가리키는 웹훅은 그 조직의 구독만 바꿈: `testWebhookForAnotherOrganizationsOrderChangesOnlyThatOrganization`(작업 트리)<br>**미확인**: 실제 결제사의 전송 범위 | `d23ce86`<br>작업 트리 시험은 `bb11091` 위의 작업 트리 | 자동 | 격리 통합(결제사 대역) | [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156), [작업 트리 실행](#bb11091-작업-트리-실행), 아래 실행 기록 |
| E07 | 키 발급, 청구, 조회, 삭제의 외부 호출 | 키 발급, 청구, 조회, 삭제는 DB 트랜잭션을 커밋한 뒤에 호출한다. 예약 작업의 `run`은 대상만 고른다. | Swift 6.1.3, Linux x86_64, PostgreSQL 16.15<br>작업 트리 시험은 Linux ARM64 | `RUN_DB_INTEGRATION_TESTS=1` | 발급: `testBillingKeyIssuanceRunsAfterOrganizationTransactionCommits`<br>대상 선택이 커밋되지 않으면 청구 0건: `testRenewalSelectionTransactionFailureCannotCharge`, `testUsageCollectionSelectionMustCommitBeforeContactingProvider`<br>청구 시점에 커밋된 결제 시도: `testReconciliationCannotTakeOverWhileAutomaticChargeMayStillSucceed`<br>삭제: `testCancelDeletesProviderKeyAfterCommitAndFailureKeepsCancellation`, `testCleanupExpiredReadyKeyCommitsIntentBeforeProviderDeletion`<br>결제 조회 시점에 예약이 커밋되어 있고 잠금을 잡지 않음: `testPaymentLookupRunsAfterReservationCommitsWithoutHoldingLocks`(작업 트리)<br>**미확인**: 운영자 결제 취소가 조회를 호출하는 시점의 커밋과 잠금 상태 | `d23ce86`<br>작업 트리 시험은 `bb11091` 위의 작업 트리 | 자동 | 격리 통합(결제사 대역) | [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156), [작업 트리 실행](#bb11091-작업-트리-실행), 아래 실행 기록 |
| E08 | 요금 정책, 환불 문서, 결제 상태 5개, 3언어 | 월 9,900원, UTC 월말 기간, 3일 유예, 하루 한 번 재시도를 지킨다. 이미 낸 기간 안에 재개하면 청구 없이 기간을 보존한다. 한국어·영어·일본어 환불 문서를 제공하고 `paid`, `pending`, `failed`, `canceled`, `partial_canceled`를 표시한다. | Swift 6.1.3, Linux x86_64, PostgreSQL 16.15. 웹은 Node 24.22.3, vitest 4.1.12 | `RUN_DB_INTEGRATION_TESTS=1`(서버 시험만) | UTC 월말: `testRenewalMonthEndSuccessAndRepeatedTickDoesNotCharge`<br>유예와 재시도: `testRenewalFailureDailyLimitAndGraceExpiry`<br>무청구 재개: `testResubscribeWithinPaidPeriodIssuesNewKeyWithoutCharge`<br>3언어의 9,900원과 환불 문서 링크: `web/components/BillingCheckout.test.tsx`의 `shows the shared Pro price and working refund URL in %s`<br>상태 5개 × 3언어: `web/app/[locale]/(app)/billing/payment-statuses.test.tsx`의 `P2-E-PAYMENT-STATUS`<br>**미확인**: 세 언어 환불 문서의 본문과 정책의 일치, 상태 5개의 테마별 화면 | `d23ce86` | 자동 | 격리 통합(결제사 대역), 웹 단위 시험 | [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156), [웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675324), 아래 실행 기록 |
| E09 | 결제 화면의 시안, 반응형, 위험 상태 | 현행 디자인 시스템과 승인된 5필드 확인 구조를 유지한다. 390과 1280 폭, 두 테마, 3언어에서 표 간격을 직접 연다. 오류, 취소, 뒤로가기, 응답 유실을 점검한다. | [화면 시험의 실행 조건](#화면-시험의-실행-조건) | 없음 | 3언어 × 2테마 × 390×844·1280×900의 사용량과 결제 이력, 해지 확인, 해지됨, 결제 진입, 재개와 유료 시작의 확인·완료, 인증 값이 없는 복귀, 결제 실패: `web/e2e/billing.spec.ts`의 `{언어} billing {테마} {크기}: usage, cancellation confirmation, checkout disclosures`<br>같은 12조합의 사용량 청구서 확인과 결과(정산 완료, 결과 확인 중): 같은 파일의 `{언어} invoice explicit confirmation {테마} {크기} {상태}`<br>표 열 간격 8px 이상: 같은 시험의 `expectScreen`(자동 측정)<br>응답 유실(한국어): `web/components/BillingAuthorization.test.tsx`의 `uses payment history instead of retrying an ambiguous confirmation`<br>**미확인**: 승인된 시안과의 대조, 사람이 직접 연 표 간격, 뒤로가기, 결제사 키가 있는 결제 진입 화면 | E2E는 `70b56d7` 위의 커밋 전 작업 트리, 단위 시험은 `d23ce86` | 자동 | 모의 API, 웹 단위 시험 | `web/e2e/billing.spec.ts`. E2E는 [bb11091 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51693741993/job/159798406729) 통과. 단위 시험은 [웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675324) |
| E10 | SHA를 고정한 Linux CI, 결제사 시험 환경, 자원 정리 | 서버, 웹, MCP, 운영 영향표를 만들고 필수 검사를 실제로 실행한다. 전용 시험 결제 환경과 격리 DB만 쓰며 실제 과금과 운영 고객 변경은 없다. 코드를 되돌려도 거래는 취소되지 않는다. | 기록마다 다르다. `d23ce86`은 [CI 환경표](#d23ce86-ci-환경과-정리) | 기록마다 다르다. `d23ce86`은 [CI 환경표](#d23ce86-ci-환경과-정리) | 시험 이름 해당 없음. [서버 CI](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7411056837), [웹 CI](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7409659882)와 아래 `SR-BILLING-585-EDGE-*` 행을 본다.<br>**미확인**: MCP와 운영 영향표, 결제사 시험 환경, 실제 과금과 운영 고객 변경이 없었다는 확인, 되돌린 뒤의 거래 상태, 소유 자원의 부재 | 기록마다 다르다 | 해당 없음 | CI와 격리 통합 | 아래 실행 기록 |

실행 기록은 다음과 같다. 실제 Toss 시험 상점의 결제, 취소, 대사는 미확인이다.

- [462c402 격리 시험](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7468105064): PostgreSQL 17과 결제사 대역에서 기존 시험 10건이 통과했다. 코멘트는 시험을 주제로만 적어 E 행과 하나씩 맞추지 않았다.
- [09518b0 서버 CI](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7411056837): XCTest 1,248건 가운데 1,241건이 통과하고 7건이 skip됐다.
- [09518b0 웹 CI](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7409659882): 단위 시험 1,299건과 E2E 614건이 통과했다.
- [운영 설정 기록](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7598701378): 운영의 `REGISTRY_TRANSFER_CAPTURE`는 `false`다.

| ID | 입력·fixture | 예상 결과와 기록된 결과 | 도구 버전 | 플래그 | 시험 ID | SHA | 실행 | 구분 | 근거 |
|---|---|---|---|---|---|---|---|---|---|
| `SR-BILLING-585-EDGE-03` | 24바이트 객체의 Range 4바이트와 6바이트, 같은 로그 두 번 수집 | 이벤트 2건 10바이트, 재실행 신규 0건 | Swift 6.1.3, Linux ARM64, PostgreSQL 16.15, Caddy 버전 미확인 | 미확인 | 미확인. 코멘트는 DB 시험 3건을 주제로만 적었다. 같은 커밋의 후보는 `BillingDBTests`의 `testDownloadSpoolResumesAfterRotationAndRejectsMissingUnconsumedFile`, `testMeasuredBillingCutoverRequiresFreshSpoolAndBothDeliveryPaths`, `testMeasuredUsageCutoverPreservesLegacyAndChargesOnlyObservedBytes`다. | `f5cbc33` | 수동 | 격리 통합(upstream은 대역) | [#585](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7506041554) |
| `SR-BILLING-585-EDGE-04` | 1MiB 응답을 65,536바이트에서 중단, `HEAD` | 스풀에 실제 전송 65,536바이트 기록, `HEAD`는 기록 없음 | Caddy 2.11.7, macOS ARM64 | 없음 | 해당 없음 | `a607165` | 수동 | 격리 통합(upstream은 대역) | [#585](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7520886812) |
| `SR-BILLING-585-EDGE-05` | 중단된 요청 두 건의 스풀을 두 번 수집 | 이벤트 2건, 과금 항목 2건, 총 131,072바이트. XCTest 1건 통과 | Caddy 2.11.7, Swift 6.1.3, Linux ARM64, PostgreSQL 16 | 미확인 | 미확인 | `c529aac` | 수동 | 격리 통합(전환 시각은 합성) | [#585](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7523162743) |

## #598, #605, #606, #607 시험 ID

| ID | 입력·fixture | 예상 결과와 기록된 결과 | 도구 버전 | 플래그 | 시험 ID | SHA | 실행 | 구분 | 근거 |
|---|---|---|---|---|---|---|---|---|---|
| `SR-HTTP-598-BASELINE-03` | 운영 익명 요청 8건, 빈 카탈로그와 없는 ZIP | 미지원 Accept 415, 음수 offset 400, 없는 ZIP 404 | 미확인 | 없음 | 해당 없음 | 운영 SHA 미확인, 비교 CI는 `f5cbc33` | 수동 | 외부 읽기 | [#598](https://github.com/object-so/swiftregistry-io/issues/598#issuecomment-7505508194) |
| `SR-PUBLIC-SMOKE-01`, `SR-HTTP-598-RANGE-02` | 운영에 발행한 공개 샘플 1.0.0, ZIP 1,866바이트 | 발행 201. Range 206과 416, `HEAD` 200 본문 0바이트. ZIP 해시 일치 | 미확인 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 | [#598](https://github.com/object-so/swiftregistry-io/issues/598#issuecomment-7512880008) |
| `SR-PUBLIC-598-PAGINATION-01` | 공개 7건과 비공개 1건, limit 6 | 다음 페이지 링크가 맞고 비공개는 빠진다. XCTest 2건 통과 | Swift 6.1.3, Linux ARM64, PostgreSQL 16 | 미확인 | 미확인. 후보는 `SearchDBTests.testDeterministicPaginationHasNoGapsOrOverlaps`이며 같은 커밋의 [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/48035787040/job/147417196385)에서 통과했다. 임시 시험의 이름은 미확인이다. | `eb97024` | 자동 1건, 임시 시험 1건 | 격리 통합 | [#598](https://github.com/object-so/swiftregistry-io/issues/598#issuecomment-7513790313) |
| `SR-PUBLIC-598-600-PROD-NEXTPAGE-01` | 운영 공개 예제 7건 | `offset=6`이 남은 1건만 반환하고 Link가 없다 | SwiftPM 6.4.4 | 없음 | 해당 없음 | 운영 v0.19.3 | 수동 | 외부 | [#598](https://github.com/object-so/swiftregistry-io/issues/598#issuecomment-7799633498) |
| `SR-SKILL-605-LOAD-01`, `SR-SKILL-605-REMOVE-01` | 임시 프로젝트에 스킬 6개 설치 뒤 제거 | 6개 활성, 제거 뒤 0개, 탐색 오류 0 | Codex CLI 0.174.0 | `skills/list`, `forceReload: true` | 해당 없음 | `9edaf8d` | 수동 | 격리 통합 | [#605](https://github.com/object-so/swiftregistry-io/issues/605#issuecomment-7474268623) |
| `SR-SKILL-605-LOAD-02`(2026-12-08 첫 기록) | 두 커밋의 스킬 6개 | 각각 6개 활성, 제거 뒤 0개 | Codex CLI 0.174.0 | `skills/list` 강제 새로고침 | 해당 없음 | `f5cbc33`, `6297614` | 수동 | 격리 통합 | [#605](https://github.com/object-so/swiftregistry-io/issues/605#issuecomment-7506413568) |
| `SR-SKILL-605-LOAD-02`(v0.19.3 후보, 같은 ID 재사용) | 후보의 스킬 6개 | 6개 활성, 제거 뒤 0개, 탐색 오류 0 | Codex CLI 0.174.0 | `skills/list`, `forceReload: true` | 해당 없음 | `c7a46d3` | 수동 | 격리 통합 | [#605](https://github.com/object-so/swiftregistry-io/issues/605#issuecomment-7518810687) |
| `SR-SKILL-605-RELEASE`, `SR-SKILL-605-RELEASE-03` | 서명 태그 v0.19.2의 스킬 6개 | 태그 서명 유효, 6개 활성, 제거 뒤 0개 | Codex CLI 0.174.0 | `skills/list` | 해당 없음 | `f5cbc33` | 수동 | 공개 릴리스를 받아 로컬 설치 | [설치](https://github.com/object-so/swiftregistry-io/issues/605#issuecomment-7512582686), [재확인](https://github.com/object-so/swiftregistry-io/issues/605#issuecomment-7520633138) |
| `SR-SKILL-605-EVIDENCE-01` | 공개 샘플에 `signing evidence` 명령을 토큰 없이 실행 | 종료 0. 미서명 샘플은 `cmsRecorded: false` | Swift 6.1.3, Linux ARM64 | `--registry-url`, `--json` | 해당 없음 | `eb97024` | 수동 | 외부 읽기 | [#605](https://github.com/object-so/swiftregistry-io/issues/605#issuecomment-7513989963) |
| `SR-OPS-606-SEARCH-03` | 합성 패키지 10,000개, 버전 100,000개, 순차 30회 | 임계값 없음. p95 931.638ms, 1건 통과 | Swift 6.1.3, Linux ARM64, PostgreSQL 16.15 | `RUN_DB_INTEGRATION_TESTS=1`, `RUN_SEARCH_PERF=1` | `SearchDBTests.testSearchPerformanceExplainAndP95` | `f5cbc33` | 자동 | 격리 통합 | [#606](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7504160241) |
| `SR-OPS-606-SEARCH-04` | 같은 자료, PostgreSQL 재시작 3회 | 임계값 없음. 첫 검색 858.1~906.6ms, 이후 p95 949.1ms | Swift 6.1.3, Linux ARM64, PostgreSQL 16 | 미확인 | 미확인 | `eb97024` | 수동 | 격리 통합 | [#606](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7516434894) |
| `SR-SEARCH-606-PERF-0193` | 같은 자료, 순차 30회 | 임계값 없음. p95 893.314ms, 1건 통과 | Swift 6.1.3, Linux ARM64, PostgreSQL 16.15 | `RUN_DB_INTEGRATION_TESTS=1`, `RUN_SEARCH_PERF=1` | `SearchDBTests.testSearchPerformanceExplainAndP95` | `c529aac` | 자동 | 격리 통합 | [#606](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7525978631) |
| `SR-OPS-606-BACKUP-ALERT-01` | 운영 백업 감시 구성 조회와 로컬 대역 9건 | 일정과 경보 3개 활성, 48시간 호출 8회 오류 0. 실제 수신 미확인 | 미확인 | 없음 | 미확인 | `f5cbc33`(대역 시험) | 수동 | 외부 읽기, 로컬 대역 | [#606](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7506521639) |
| `SR-OPS-606-WORKER-01` | 운영 `job_runs` 읽기 | 결제와 계량 작업은 커밋 기록 있음. 웹훅과 알림 메일 작업은 없음 | 미확인 | 읽기 전용 트랜잭션 | 해당 없음 | 운영 v0.19.1 | 수동 | 외부 읽기 | [#606](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7506757834) |
| `SR-OPS-606-DELIVERY-02` | 운영 전달 대기열의 존재 여부 읽기 | 다섯 범위 모두 0건 | 미확인 | 읽기 전용 트랜잭션 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#606](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7506808527) |
| `SR-MIRROR-606-UPSTREAM-01` | 공개 샘플 ZIP, 빈 입력, 잘린 ZIP | 원본은 통과하고 나머지는 거부 | 미확인 | 없음 | 임시 검증기 | `eb97024` | 수동 | 외부 읽기, 로컬 검증 | [#606](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7514516936) |
| `SR-MIRROR-606-ROUNDTRIP-02` | 같은 ZIP의 재발행, 중복, 잘린 ZIP | 201, 409, 422. 내려받은 바이트 일치. 1건 통과 | Swift 6.1.3, Linux ARM64, PostgreSQL 16, MinIO 버전 미확인 | 미확인 | 미확인 | `eb97024` | 수동 | 외부 읽기, 격리 통합 | [#606](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7516129328) |
| `SR-MIRROR-606-LIVE-CLI-03` | 공개 샘플 소비와 `mirror check` | registry pin 1개. 매핑 없는 Git pin은 종료 1 | CLI 0.19.3, Swift 6.1.3, Linux ARM64 | `--deny-public-host` | 해당 없음 | `c529aac` | 수동 | 외부 읽기 | [#606](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7523635890) |
| `SR-MIRROR-606-RETRY-04` | 512바이트에서 끊긴 뒤 정상 응답 | 첫 빌드 실패, 재시도 성공 | Swift 6.1.3, Linux ARM64 | 없음 | 해당 없음 | 미확인 | 수동 | 격리 통합(ZIP은 공개 샘플) | [#606](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7523842321) |
| `SR-MIRROR-606-RETRY-05` | 크기가 같고 해시가 다른 ZIP | 체크섬 오류로 거부, 원본으로 다시 받아 성공 | Swift 6.1.3, Linux ARM64 | 없음 | 해당 없음 | 미확인 | 수동 | 격리 통합(ZIP은 공개 샘플) | [#606](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7524028764) |
| `SR-OPS-606-QUOTA-CI-01` | 요금제가 허용하지 않는 비공개 패키지, 다른 조직의 이름, 예약된 이름, 중복 이름, 감사 저장 실패 | 한도와 이름 충돌을 거부하고 이름을 남기지 않는다. 생성 감사는 1건이고 감사가 실패하면 생성도 되돌린다. 1건 통과 | Swift 6.1.3, Linux x86_64, PostgreSQL 16.15 | `RUN_DB_INTEGRATION_TESTS=1` | `PackageAccessDBTests.testPackageBootstrapEnforcesNamespaceQuotaDuplicateAndAtomicAudit` | `d23ce86` | 자동 | 격리 통합 | [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156) |
| `SR-OPS-606-QUOTA-CI-02` | 저장량이 10,000,000,000바이트이거나 1바이트 넘은 조직의 공개 발행 | 한도 초과로 거부하고 아티팩트는 1건 그대로다. 1건 통과 | Swift 6.1.3, Linux x86_64, PostgreSQL 16.15 | `RUN_DB_INTEGRATION_TESTS=1` | `BillingDBTests.testStorageAtOrAboveLimitRejectsNewPublicPublish` | `d23ce86` | 자동 | 격리 통합 | [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156) |
| `SR-OPS-606-QUOTA-CI-03` | 저장소 대역이 한도 초과를 돌려주는 발행 요청 | 403과 `package.publish.denied` 감사. 1건 통과 | Swift 6.1.3, Linux x86_64 | 없음 | `PublishAuditTests.testPlanLimitReturns403ProblemAndDeniedAudit` | `d23ce86` | 자동 | 서버 단위 시험(저장소 대역) | [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156) |
| `SR-OPS-606-QUOTA-CI-04` | 같은 요청자의 10분 안 재다운로드, 다음 구간, 다른 요청자. 전월과 당월의 전송 기록 | 같은 구간은 1건만 세고 패키지 소유 조직에 귀속한다. 월별 집계를 다시 실행해도 중복되지 않는다. 2건 통과 | Swift 6.1.3, Linux x86_64, PostgreSQL 16.15 | `RUN_DB_INTEGRATION_TESTS=1` | `BillingDBTests.testTransferBucketsAreIdempotentAndResolvePackageOwner`, `BillingDBTests.testUsageRollupCatchesPreviousUTCMonthAndRefreshesWithoutDuplicates` | `d23ce86` | 자동 | 격리 통합 | [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156) |
| `SR-OPS-606-JOBS-CI-01` | 같은 작업을 동시에 실행한 스케줄러 두 개. 완료 기록을 실패시킨 사용량 집계 | 하나만 잠금을 얻고 실행 기록은 1건이다. 완료 기록이 실패하면 집계도 되돌리고 다음 실행이 성공한다. 2건 통과 | Swift 6.1.3, Linux x86_64, PostgreSQL 16.15 | `RUN_DB_INTEGRATION_TESTS=1` | `BillingDBTests.testConcurrentSchedulersOnlyOneAcquiresLock`, `BillingDBTests.testUsageFailureRollsBackRollupsAndCheckpointsThenRetries` | `d23ce86` | 자동 | 격리 통합 | [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156) |
| `SR-OPS-606-JOBS-CI-02` | 웹훅과 알림 메일의 전송 대역. 500 응답, 메일 전송 실패 | 전송 시점에 작업 기록이 이미 커밋되어 있다. 웹훅은 전달마다 최대 6회 시도하고 실패가 10회 쌓이면 비활성화된다. 메일은 60초, 이어서 120초 뒤에 다시 시도해 전달된다. 3건 통과 | Swift 6.1.3, Linux x86_64, PostgreSQL 16.15 | `RUN_DB_INTEGRATION_TESTS=1` | `ObservationDBTests.testWebhookAndMailSendAfterSchedulerCommit`, `ObservationDBTests.testWebhookSecretOnceQueueSignatureRetriesAndDisable`, `ObservationDBTests.testNotificationMailRetryRespectsBackoffAndPersistsAttempt` | `d23ce86` | 자동 | 격리 통합(수신처는 대역) | [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156) |
| `SR-OPS-606-RESTORE-CI-01` | 실제 `restore-drill.sh`와 Docker 명령 대역. 복원 실패, 정리 실패, SIGTERM, 아티팩트 2개 | 정상이면 내용 불일치 0건이다. 복원이나 정리가 실패하면 0이 아닌 값으로 끝난다. 자기 자원만 지우고 다른 자원은 남긴다. 9건 통과 | Python 3.12.15 | 없음 | `test_restore_drill_lifecycle.py`의 8건, `test_restore_drill.py`의 `test_readiness_does_not_accept_initialization_only_unix_server` | `d23ce86` | 자동 | 스크립트 시험(Docker와 저장소는 대역). 실제 데이터 복원의 근거가 아니다. | [lint job](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675240) |
| `SR-OPS-606-RESTORE-01` | 합성 DB 행 1개와 S3 객체 1개, 첫 바이트를 바꾼 백업 | 정상은 불일치 0건, 종료 0. 손상은 불일치 1건, 종료 1. 컨테이너, 네트워크, 이미지, 임시 경로의 부재를 확인했다. | PostgreSQL 16(ARM64), MC `sha256:eb4ea9884b77704230e2423e9004d2fa738dc272876b9cc41a297d29443b8780`(설치 프로파일의 고정값). MC 릴리스 이름과 MinIO 버전 미확인 | 미확인 | 해당 없음 | `a4a1288` | 수동 | 격리 통합 | [#124](https://github.com/object-so/swiftregistry-io/issues/124#issuecomment-7401924200) |
| `SR-OPS-606-ENTERPRISE-CI-01` | Compose와 Helm 설정 파일, 설치 템플릿, 릴리스 workflow | 외부 요청 차단 설정이 API와 워커의 설정 파일에 있고 Enterprise 설정의 결제는 꺼져 있다. 템플릿이 정본과 같고 릴리스 스크립트에서 서명 확인이 업로드보다 앞선다. 9건 통과 | Python 3.12.15 | 없음 | `test_enterprise_configuration.py`의 4건, `test_enterprise_release.py`의 4건, `test_enterprise_template.py`의 1건 | `d23ce86` | 자동 | 설정 검사. 게이트웨이 동작의 근거가 아니다. | [lint job](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675240) |
| `SR-OPS-606-ENTERPRISE-01` | 일회용 Ubuntu 24.04 가상 머신의 빈 Docker, 합성 TLS 인증서 | v0.19.1의 `config`, `pull`, `up --no-build`, `smoke` 실행. 스모크 26건 통과, 실패 0. 가상 머신 프로세스와 실행별 파일의 부재를 확인했다. | Docker 29.1.3, Compose 2.40.3 | `--no-build` | 해당 없음 | v0.19.1(`7b29bcf`) | 수동 | 격리 통합 | [#125](https://github.com/object-so/swiftregistry-io/issues/125#issuecomment-7482474604) |
| `SR-OPS-606-QUARANTINE-WT-01` | 공개·비공개 패키지의 1.1.0과 1.2.0 가운데 1.2.0을 격리한 뒤 복원 | 격리 중 1.2.0은 목록과 검색에서 빠지고 메타데이터, 매니페스트, ZIP, 이전 ETag 요청이 404다. 1.1.0은 200이다. 격리 전에 받은 서명 URL은 60초 뒤 403이다. 새 SwiftPM 캐시는 1.1.0을, 복원 뒤에는 1.2.0을 고른다. 이미 받은 사본은 남는다. | [작업 트리 실행](#bb11091-작업-트리-실행) | 없음 | `scripts/test-release-quarantine.py` | `bb11091` 위의 작업 트리 | 자동 | 격리 통합(객체 저장소는 대역, 격리 행은 SQL로 넣음) | [작업 트리 실행](#bb11091-작업-트리-실행) |
| `SR-OPS-606-QUARANTINE-WT-02` | 성공, 실패, 취소로 끝난 실행과 지워지지 않는 자원, 서명 URL의 서명과 기한 | 자기 실행의 자원만 지우고, 남은 자원이 있으면 실패한다. 3건 통과 | Python 3.12.15 | 없음 | `test_release_quarantine.py`의 `test_every_exit_reclaims_only_this_run`, `test_a_resource_that_stays_fails_the_run`, `test_signed_url_needs_its_signature_and_lifetime` | `bb11091` 위의 작업 트리 | 자동 | 스크립트 시험(Docker는 대역) | [작업 트리 실행](#bb11091-작업-트리-실행) |
| `SR-DESIGN-607-ARCHIVE-01` | 최종 시안 ZIP | 항목 28개와 SHA-256 일치 | 미확인 | 없음 | 해당 없음 | 해당 없음 | 수동 | 로컬 파일 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7474359827) |
| `SR-DESIGN-607-PUBLIC-02` | 운영 익명 화면: 홈, 문서 목록, 패키지 목록 | 3언어 × 2폭 × 2테마 × 2모션, 72건. 가로 넘침과 페이지 오류 0건 | Playwright 1.64.1, Chromium 158.0.8127.108 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7503983126) |
| `SR-DESIGN-607-LIVE-SAMPLE-01` | 운영 익명 화면: 공개 샘플의 목록, 상세, 버전 | 3언어 × 2폭 × 2테마 × 2모션, 72건. 가로 넘침과 페이지 오류 0건 | 미확인 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7513864189) |
| `SR-DESIGN-607-PUBLIC-04` | 운영 익명 화면: Enterprise, 신뢰, 배포 | 3언어 × 2폭 × 2테마 × 2모션, 72건. 가로 넘침과 페이지 오류 0건 | Playwright 1.64.1, Chromium 156.0.8078.4 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7519844342) |
| `SR-DESIGN-607-PUBLIC-05` | 운영 익명 화면: 제품, 설치, FAQ, 가격, 상태, 후원, 활용, 문의, JFrog | 3언어 × 2폭 × 2테마 × 2모션, 216건. 가로 넘침과 페이지 오류 0건 | Playwright 1.64.1, Chromium 156.0.8078.4 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7520698604) |
| `SR-DESIGN-607-AUTH-01` | 운영 익명 화면: 로그인, 가입, 비밀번호 찾기 | 3언어 × 2폭 × 2테마 × 2모션, 72건. 가로 넘침과 페이지 오류 0건 | Playwright 1.64.1, Chromium 156.0.8078.4 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7524631786) |
| `SR-DESIGN-607-LEGAL-01` | 운영 익명 화면: 약관, 개인정보, 환불 | 3언어 × 2폭 × 2테마 × 2모션, 72건. 가로 넘침과 페이지 오류 0건 | Playwright 1.64.1, Chromium 156.0.8078.4 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7526682974) |
| `SR-DESIGN-607-QUICKSTART-01` | 운영 익명 화면: 빠른 시작 | 3언어 × 2폭 × 2테마 × 2모션, 24건. 가로 넘침과 페이지 오류 0건 | Playwright 1.64.1, Chromium 156.0.8078.4 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7540371501) |
| `SR-OPERATOR-594-AUDIT-03` | 합성 감사 응답, 로컬 TLS 운영자 호스트 | 감사 표 12조합의 셀이 겹치지 않고 거부 화면이 이전 표를 보여 주지 않는다 | Node 24.22.3, pnpm 9.15.4, Chromium 158.0.8127.108 | 없음 | 해당 없음 | `f5cbc33` | 수동 | 모의 API | [#594](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7506312439) |

ID에 `-CI-`가 있는 행은 저장소 시험에 이 원장이 붙인 이름이며 이슈 코멘트에는 없다. `-WT-`가 있는 행도 작업 트리 실행에 같은 방식으로 붙인 이름이다. `SR-OPS-606-RESTORE-01`과 `SR-OPS-606-ENTERPRISE-01`도 링크한 코멘트의 실행에 이 원장이 붙인 이름이다. `d23ce86` 실행의 도구 버전과 정리는 [CI 환경표](#d23ce86-ci-환경과-정리)에 있다.

디자인 대조 `SR-DESIGN-607-MATRIX-01`은 시안 화면 74개를 12조합으로 연 기록이며 [디자인 산출물](design-and-closeout-evidence.md)에 있다.

## #606 기능별 근거

기능마다 소스, 설정, 시험, CI, 운영을 따로 적는다. 한 칸의 근거로 다른 칸을 채우지 않는다. [기능별 판정 기록](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7455510541)과 [운영 기능별 검증 근거](operations-evidence.md)를 함께 본다.

| 기능 | 소스 | 설정 | 시험 | CI | 운영 |
|---|---|---|---|---|---|
| 조직 한도 | `RegistryCore/Billing/Plan.swift`, `RegistryAPI/Billing/` | `REGISTRY_TRANSFER_CAPTURE` | `testPackageBootstrapEnforcesNamespaceQuotaDuplicateAndAtomicAudit`, `testTransferBucketsAreIdempotentAndResolvePackageOwner` | [`575803e` 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/47613223090/job/145990241070) 통과, [`d23ce86` 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156) 통과 | 계량 비활성. 과금 전환은 하지 않았다. |
| 예약 작업 | `RegistryWorker/`, `RegistryAPI/Observation/WebhookDeliveryJob.swift` | 워커의 해시 키 파일과 메일 설정 | `testConcurrentSchedulersOnlyOneAcquiresLock`, `testWebhookAndMailSendAfterSchedulerCommit` | [`575803e` 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/47613223090/job/145990241070) 통과, [`d23ce86` 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156) 통과 | `SR-OPS-606-WORKER-01`은 v0.19.1의 기록이다. 설정 전달은 v0.19.4에서 고쳤다([s18 계획](../s18-closeout/plan.md)). |
| 미러 | `RegistryAPI/Mirrors/`, `RegistryCore/Entities/MirrorProfile.swift` | 해당 없음 | `MirrorRouteTests`, `MirrorStoreDBTests` | [`575803e` 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/47613223090/job/145990241070) 통과, [`d23ce86` 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675156) 통과 | 자동 수집은 채택하지 않았다. 운영 조직의 프로필 진단은 미확인이다. |
| 백업·복원 | `scripts/restore-drill.sh` | [백업 문서](../operations/backup.md) | [격리 복원](https://github.com/object-so/swiftregistry-io/issues/124#issuecomment-7401924200), `SR-OPS-606-RESTORE-CI-01` | [`d23ce86` lint job](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675240)에서 대역 시험만 통과 | 감시 구성만 확인했다. 분리된 운영 환경의 복원은 미확인이다. |
| 검색 성능 | `RegistryAPI/Read/SearchController.swift` | 임계값 미정 | `SR-OPS-606-SEARCH-03`, `SR-OPS-606-SEARCH-04`, `SR-SEARCH-606-PERF-0193` | 기본 CI에서는 선택 성능 시험이 skip된다. | 운영 부하 측정은 미확인이다. |
| Enterprise | `infra/enterprise/`, `infra/helm/swift-registry` | 배포별 설정 파일 | [독립 Compose 설치](https://github.com/object-so/swiftregistry-io/issues/125#issuecomment-7482474604), `SR-OPS-606-ENTERPRISE-CI-01` | [`d23ce86` lint job](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675240)에서 설정 검사만 통과 | 고객 환경 결과는 미확인이다. |
| SCIM | 서버와 웹에 구현이 없다. | 해당 없음 | 해당 없음 | 해당 없음 | 해당 없음 |

예약 작업, 한도, 미러 시험의 최신 CI 결과는 `d23ce86`의 서버 job이다. 이 세 행에 이름을 적은 시험은 skip 없이 모두 통과했다. 검색 성능 시험은 같은 job에서 skip됐다. `d23ce86` 뒤의 커밋에서 실행한 결과는 여기에 적지 않았다.

## 화면 경로별 적용과 확인 범위

[routes.csv](../p2-host-org/routes.csv)의 65행과 같은 순서다. 모든 화면에 한국어, 영어, 일본어와 두 테마를 적용한다. "확인"에 없는 조합은 미확인이다.

| 코드 | 확인한 내용 | 실행 | 구분 | 근거 |
|---|---|---|---|---|
| P02, P04, P05, LS, AU, LG, QS | 3언어 × 390×844·1280×900 × 2테마 × 2모션. 순서대로 `SR-DESIGN-607-`의 PUBLIC-02, PUBLIC-04, PUBLIC-05, LIVE-SAMPLE-01, AUTH-01, LEGAL-01, QUICKSTART-01이다. | 수동 | 외부 읽기 | [위 표](#598-605-606-607-시험-id) |
| M1 | 3언어 × 2테마 × 390·1440 폭, `92f8310`. "일부"는 자료가 있는 상태를 채우지 못한 화면이다. | 수동 | 모의 API | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7825482223) |
| M2 | 3언어 × 2테마 × 1280 폭, 감소 모션과 상호작용 상태. 넘침, 잘림, 초점 누락 0건 | 수동 | 모의 API | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-8015558566) |
| RO1, RO2 | 조직 수와 역할. RO1은 대시보드, RO2는 패키지 목록과 결제 접근이다. 영어 화면만 연다. 7건 통과 | 자동 | 모의 API | `web/e2e/organization-roles.spec.ts`, [d23ce86 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675324) |
| BL | 12조합(3언어 × 2테마 × 390×844·1280×900). R06은 사용량과 결제 이력, 해지 확인, 해지됨. R04는 결제가 비활성인 진입 화면. R05는 재개와 유료 시작의 확인·완료, 인증 값이 없는 복귀, 사용량 청구서 확인과 결과. R03은 실패 안내 | 자동 | 모의 API | `web/e2e/billing.spec.ts`의 `{언어} billing {테마} {크기}`, `{언어} invoice explicit confirmation {테마} {크기} {상태}`. [bb11091 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51693741993/job/159798406729) 통과 |
| LI | 12조합. 공급자 조회 실패, 기본 로그인, 시작 실패, 취소와 실패 복귀, 추가 인증 코드, 틀린 코드, 복구 코드. 상태별 행은 [소셜 로그인 문서](../p3-auth/social-login.md#화면-조합-검증-기록)에 있다. | 자동 | 모의 API | `web/e2e/social-login.spec.ts`의 `mock login screens`. [bb11091 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51693741993/job/159798406729) 통과 |
| RV | 12조합. R29는 이메일 인증 필요, 수락, 이미 쓴 초대. R32는 잘못된 링크, 입력, 완료. R28은 입력과 접수. R34는 인증 요청 전, 링크 확인, 완료. R32의 입력·완료와 R28, R34는 새 시험의 6조합과 기존 시험의 6조합(다크 1280, 라이트 390)을 합친 것이다. | 자동 | 모의 API | `web/e2e/recovery.spec.ts`의 `mock recovery screens`. [bb11091 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51693741993/job/159798406729) 통과. 기존 시험은 같은 파일의 `reset requires explicit submit`, `forgot request stays generic`, `verification link is not consumed`, `verification request uses only` |
| AM | 12조합. 로그인 수단의 정상, 재인증, 제거 확인, 마지막 수단 거부, SSO 제한, 추가 인증, 복구 불가 상태와 거부 상태. 상태별 행은 [계정 연결 문서](../p3-auth/account-connections.md#화면-조합-검증-기록)에 있다. | 자동 | 모의 API | `web/e2e/account-methods.spec.ts`의 `mock sign-in method screens`. [bb11091 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51693741993/job/159798406729) 통과. 거부 상태는 같은 파일의 `account proof failures`, [d23ce86 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675324) |
| OP | 운영자 로그인, 초대, 복구, 역할별 메뉴, 만료, 로그아웃. 언어마다 한 폭만 열며 복구만 두 폭이다. `d23ce86`에서 12건 통과 | 자동 | 모의 API | `web/e2e/operator.spec.ts`, [d23ce86 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675324) |
| OS | 운영자 복구, 초대, 로그인, 개요, 감사, 결제 취소 종결, 릴리스 격리, 역할 변경 화면과 결제 취소의 404·409 안내. 3언어 × 2테마 × 390×844·1280×900의 12조합. 행별 기록은 [운영자 콘솔 화면 계약](../p3-auth/operator-console.md)에 있다. | 자동 | 모의 API | `web/e2e/operator.spec.ts`의 `mock operator screens` |
| OA | 감사 표 3언어 × 2테마 × 2폭 | 수동 | 모의 API | [#594](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7506312439) |
| PS | 12조합. 상태 화면과 인시던트 상세(R57, R56), 체크섬·매니페스트·ZIP이 있는 공개 릴리스(R50), 설정·동기화·연결 결과가 있는 JFrog(R08), 프로필 2개와 실패 보고가 있는 미러(R10). 48건 통과 | 자동 | 모의 API | `web/e2e/populated-screens.spec.ts`(작업 트리). 로컬 통과, CI 미확인 |
| SD | 12조합. 서명된 릴리스와 서명 없는 릴리스 상세. 게시 인증, 정책 판정, 증명, SBOM 링크. 12건 통과 | 자동 | 모의 API | `web/e2e/console-details.spec.ts`(작업 트리). 로컬 통과, CI 미확인 |
| DM | 같은 세션의 강등 전후. 고객 화면은 owner에서 admin과 member로, 운영자 콘솔은 최고운영자에서 support로 바꾼다. 영어 화면만 연다. 3건 통과 | 자동 | 모의 API | `SR-HOST-587-WT-01` |

### 화면 시험의 실행 조건

BL, LI, RV, AM의 새 시험과 이 시험들이 함께 쓰는 `web/e2e/screen.ts`는 2026-12-25에 `70b56d7` 위의 커밋 전 작업 트리에서 실행했다. macOS ARM64, Node 24.14.1, Playwright 1.65.1, 작업자 1개로 `billing`, `recovery`, `social-login`, `account-methods`, `operator` 다섯 파일의 132건이 마지막 실행에서 모두 통과했다. 바로 앞의 전체 실행에서는 131건이 통과하고 기존 시험 `ko account proof failures dark 390` 1건이 상태 새로고침 뒤의 안내 문구가 5초 안에 나타나지 않아 실패했다. 같은 시험 12건을 8번씩 되풀이한 96건은 모두 통과했고 원인은 미확인이다. 저장소가 고정한 Playwright는 1.66.0이고 CI의 Node는 24.22.3이다. 이 변경을 담은 커밋의 CI는 대기 중이며 결과는 미확인이다.

새 시험은 조합마다 언어와 테마, 가로 넘침, 잘린 조작 요소, 빈 문구, 표 열 간격과 나란한 버튼 간격(8px 이상)을 자동으로 확인한다. 기존 복구 시험에도 같은 확인을 넣었다. 기존 거부 상태 시험(`account proof failures`)은 이 가운데 테마와 가로 넘침만 확인한다. 응답은 `web/e2e/mock-api-server.mjs`와 시험 안의 `page.route`가 만든다. 실제 공급자 로그인, 메일, 결제의 근거가 아니다. 가입을 닫은 `/signup` 화면에는 저장소 시험이 없다.

PS, SD, DM은 [작업 트리 실행](#bb11091-작업-트리-실행)의 조건으로 실행했다. PS와 SD도 위와 같은 항목을 자동으로 확인한다. 인시던트 화면은 시험이 번들의 상태 API 주소를 https 예시 주소로 바꿔 모의 응답에 연결하므로 운영 빌드가 상태를 조회하는 경로의 근거가 아니다. 상태 화면은 영어 390 폭에서 인시던트 제목과 시각이 좁은 열 안에서 여러 줄로 꺾인다. 자동 판정은 통과하며 고칠지는 정하지 않았다.

### 경로별 표

M1과 M2의 화면별 대응은 커밋되지 않은 로컬 측정 파일의 요청 주소에서 옮겼다. 두 기록의 수치는 링크한 코멘트에 있다. 익명 접근의 307 확인은 `SR-HOST-587-APP-GUARD-04`이며 코멘트에 경로 24개의 목록이 없어 행별로 적지 않았다.

| ID | 경로 | 적용 | 담당 이슈 | 확인 |
|---|---|---|---|---|
| R01 | `/:locale/account` | 본인 로그인. 조직 수와 역할 비적용 | #582, #584, #587 | M1, M2, AM |
| R02 | `/:locale/audit` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2, DM |
| R03 | `/:locale/billing/checkout/fail` | 로그인, 조직 수, 역할 적용 | #582, #584, #585, #587 | M1, BL |
| R04 | `/:locale/billing/checkout` | 로그인, 조직 수, 역할 적용 | #582, #584, #585, #587 | M1, BL |
| R05 | `/:locale/billing/checkout/success` | 로그인, 조직 수, 역할 적용 | #582, #584, #585, #587 | M1 일부, BL |
| R06 | `/:locale/billing` | 로그인, 조직 수, 역할 적용 | #582, #584, #585, #587 | M1, M2, BL, RO2, DM |
| R07 | `/:locale/dashboard/analytics` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R08 | `/:locale/dashboard/integrations/jfrog` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1 일부, M2, PS |
| R09 | `/:locale/dashboard/integrations/snippets` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R10 | `/:locale/dashboard/mirrors` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1 일부, M2, PS |
| R11 | `/:locale/dashboard/new` | 로그인. 조직 0개에서도 적용 | #582, #584, #587 | M1, M2 |
| R12 | `/:locale/dashboard/notifications` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R13 | `/:locale/dashboard/packages/[scope]/[name]` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R14 | `/:locale/dashboard/packages` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2, RO2, DM |
| R15 | `/:locale/dashboard` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2, RO1 |
| R16 | `/:locale/dashboard/security` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R17 | `/:locale/dashboard/signing/certificates/[id]` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R18 | `/:locale/dashboard/signing/certificates` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R19 | `/:locale/dashboard/signing` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R20 | `/:locale/dashboard/signing/releases/[org]/[scope]/[name]` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1 일부, M2, SD |
| R21 | `/:locale/dashboard/signing/trust-roots` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R22 | `/:locale/dashboard/webhooks` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R23 | `/:locale/scopes` | 로그인, 조직 수, 역할 적용 | #584, #586, #587 | M1, M2 |
| R24 | `/:locale/settings` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R25 | `/:locale/sso` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R26 | `/:locale/team` | 로그인, 조직 수, 역할 적용 | #584, #586, #587 | M1, M2 |
| R27 | `/:locale/tokens` | 로그인, 조직 수, 역할 적용 | #584, #586, #587 | M1, M2, DM |
| R28 | `/:locale/forgot-password` | 계정 흐름. 조직 수와 역할 비적용 | #582, #583, #587 | AU, M1, RV |
| R29 | `/:locale/invite` | 계정 흐름. 조직 수와 역할 비적용 | #582, #583, #587 | M1, RV |
| R30 | `/:locale/login` | 계정 흐름. 조직 수와 역할 비적용 | #582, #583, #587 | AU, M1, M2, LI |
| R31 | `/:locale/onboarding` | 로그인 필요. 조직 역할 비적용 | #582, #583, #587 | M1 |
| R32 | `/:locale/reset-password` | 계정 흐름. 조직 수와 역할 비적용 | #582, #583, #587 | M1, RV |
| R33 | `/:locale/signup` | 계정 흐름. 조직 수와 역할 비적용 | #582, #583, #587 | AU, M1, M2 |
| R34 | `/:locale/verify-email` | 계정 흐름. 조직 수와 역할 비적용 | #582, #583, #587 | M1, RV |
| R35 | `/:locale/contact-sales` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P05, M1 |
| R36 | `/:locale/deployment` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P04, M1 |
| R37 | `/:locale/docs/api` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | M1 |
| R38 | `/:locale/docs/basics` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | M1 |
| R39 | `/:locale/docs/ci` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | M1 |
| R40 | `/:locale/docs/migration` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | M1 |
| R41 | `/:locale/docs` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P02, M1, M2 |
| R42 | `/:locale/docs/quickstart` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | QS, M1 |
| R43 | `/:locale/docs/setup` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P05, M1 |
| R44 | `/:locale/docs/troubleshooting` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | M1 |
| R45 | `/:locale/docs/xcode` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | M1 |
| R46 | `/:locale/enterprise` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P04, M1 |
| R47 | `/:locale/faq` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P05, M1 |
| R48 | `/:locale/jfrog` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P05, M1 |
| R49 | `/:locale/legal/[doc]` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | LG, M1 |
| R50 | `/:locale/packages/[scope]/[name]/[version]` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | LS, M1 일부, PS |
| R51 | `/:locale/packages/[scope]/[name]` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | LS, M1 |
| R52 | `/:locale/packages` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P02, LS, M1, M2 |
| R53 | `/:locale` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P02, M1, M2 |
| R54 | `/:locale/pricing` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P05, M1, M2 |
| R55 | `/:locale/product` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P05, M1, M2 |
| R56 | `/:locale/status/incidents/[id]` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | M1 일부, PS |
| R57 | `/:locale/status` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P05, M1 일부, PS |
| R58 | `/:locale/trust` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P04, M1 |
| R59 | `/:locale/use-cases` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P05, M1, M2 |
| R60 | `/:locale/sponsor` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P05, M1 |
| R61 | `/:locale/dashboard/packages/new` | 로그인, 조직 수, 역할 적용 | #586, #587 | M1, M2, DM |
| R62 | `/:locale/operator-invitation` | 운영자 로그인 전 화면. 고객 조직 수와 역할은 비적용 | #591, #592, #594, #587 | OP, OS |
| R63 | `/:locale/operator-login` | 운영자 로그인 전 화면. 고객 조직 수와 역할은 비적용 | #591, #594, #587 | OP, OS |
| R64 | `/:locale/operator-recovery` | 운영자 로그인 전 화면. 고객 조직 수와 역할은 비적용 | #592, #594, #587 | OP, OS |
| R65 | `/:locale/operator` | 운영자 역할. 고객 조직 수와 역할은 비적용 | #593, #594, #595, #587 | OP, OS, OA, DM |

운영에서 로그인한 뒤의 화면과 운영자 호스트의 화면은 모두 미확인이다.

### 대표 화면과 위험 화면

화면 74개와 경로 65개 가운데 먼저 확인할 화면의 후보다. 위험 화면은 결제, 로그인, 권한, 자격 증명을 다루는 화면이고 대표 화면은 방문이 시작되거나 자료가 많은 화면이다. 소유자가 확정한 목록이 아니다. "자동 12조합"은 3언어 × 2테마 × 390×844·1280×900을 여는 저장소 시험이 있는지를 뜻한다. "없음"인 화면도 위 표의 M1, M2와 운영 익명 읽기 기록은 있을 수 있다.

| 분류 | 화면 | 자동 12조합 | 남은 확인 |
|---|---|---|---|
| 위험: 결제 | R03, R04, R05, R06 | 있음(BL) | 실제 결제사 시험 상점과 승인된 시안 대조 |
| 위험: 로그인과 복구 | R28, R29, R30, R32, R34 | 있음(LI, RV) | 실제 공급자와 외부 메일 |
| 위험: 계정 수단 | R01 | 있음(AM) | 실제 인증기 |
| 위험: 운영자 | R62, R63, R64, R65 | 있음(OS) | 운영자 호스트를 연 뒤의 화면 |
| 위험: 서명 상세 | R20 | 있음(SD, 작업 트리) | CI 결과 |
| 위험: 조직과 자격 증명 | R26, R27, R25, R24, R02, R61 | 없음 | 적은 순서대로 12조합 시험을 더한다. |
| 대표: 공개 | R50, R56, R57 | 있음(PS, 작업 트리) | CI 결과 |
| 대표: 공개 첫 화면 | R53 | 없음 | 운영 익명 읽기(P02)는 두 폭을 모두 확인했다. 저장소 시험이 필요한지 정한다. |
| 대표: 콘솔 연동 | R08, R10 | 있음(PS, 작업 트리) | CI 결과 |
| 대표: 콘솔 첫 화면 | R15, R14 | 없음 | 영어 화면의 조직 수와 역할만 확인했다(RO1, RO2). 위험 화면 다음에 더한다. |

## 회귀 신호와 중단 역할

[#598](https://github.com/object-so/swiftregistry-io/issues/598)과 [#605](https://github.com/object-so/swiftregistry-io/issues/605)의 계약 회귀를 알아차리는 방법이다. 인가 책임은 [#593](https://github.com/object-so/swiftregistry-io/issues/593)이, 실행과 경보는 [#606](https://github.com/object-so/swiftregistry-io/issues/606)이 맡는다. 경보 수신처와 실제 담당자는 정하지 않았으며 소유자가 결정한다([재개 조건](../s18-closeout/plan.md#외부-대기-재개-조건)).

| 회귀 | 신호 | 중단과 되돌리기 | 담당 역할 |
|---|---|---|---|
| Registry HTTP 계약(#598) | `scripts/smoke-prod.sh`의 실패 종료, `/readyz` 실패, CI server job 실패 | 승급을 멈추고 [되돌리기](../operations/pipeline-tiers.md#되돌리기)와 [장애 대응](../operations/maintenance.md#장애-대응)을 따른다. | 미정(소유자 결정) |
| SwiftPM 발행·소비(#598) | CI server job에서 `scripts/server-signed-tls.py`가 실행하는 `SwiftPMPublishLiveTests` 실패. 플래그 없이 따로 실행하면 skip되어 신호가 없다. | [발행·소비 실패 시 복구](operations-evidence.md#swiftpm-발행소비-실패-시-복구) | 발행 신뢰는 보안·릴리스 운영([기존 배정](operations-evidence.md#검증-근거를-다시-확인하는-조건)) |
| 인증·권한 경계(#598, #593) | 스모크의 관리 경로 404 확인, `test_registry_management_matches_server_routes` 실패 | 승급을 멈춘다. 배포했다면 [되돌리기](../operations/pipeline-tiers.md#되돌리기)를 따른다. | 전환 중에는 배포 담당이 멈추고 인증 담당과 운영 보안 담당이 확인([전환 계획](../p2-host-org/infra-transition.md)). 평시는 미정(소유자 결정) |
| 검색 성능(#598, #606) | 선택 성능 시험의 p95. 임계값은 미정이다. | 같은 조건으로 다시 측정한다. | 레지스트리 운영([기존 배정](operations-evidence.md#검증-근거를-다시-확인하는-조건)) |
| MCP·CLI 도구 계약(#605) | CI mcp job과 server job 실패, 공개 샘플에 대한 `signing evidence` 조회 실패 | 저장소가 정한 일반 절차는 [장애 대응](../operations/maintenance.md#장애-대응)이다. 안내 중단 절차는 미정(소유자 결정) | 미정(소유자 결정) |
| 스킬과 문서 안내(#605) | 스킬 설치·제거를 수동으로 다시 확인했을 때의 실패. 저장소 CI에는 스킬 전용 검사가 없다. | 정정과 재배포 절차는 미정(소유자 결정) | 미정(소유자 결정) |
| 릴리스 격리와 복원(#595, #606) | `scripts/test-release-quarantine.py`의 0이 아닌 종료. CI job에는 연결되어 있지 않아 직접 실행해야 한다. | 격리를 모르는 이전 API로 되돌리지 않는다([런북](../operations/runbook.md#릴리스-격리와-복구)). | 보안 담당자 또는 최고운영자([되돌림 단계](../p3-auth/impact-and-rollback.md#595-되돌림-단계)) |

인증, 권한, 과금, 보안, 접근성, 데이터 손실의 새 회귀를 후속 이슈로 분류했다고 해서 원래 항목을 완료로 처리하지 않는다.
