# 수용 원장

P2~P4 이슈의 시험 ID, 입력, 예상 결과와 근거를 한곳에서 찾기 위한 원장이다. 2026-12-25에 `d23ce86`과 이슈 코멘트를 읽고 만들었다. 이미 표가 있는 항목은 다시 옮기지 않고 링크한다. 이 문서를 만들면서 제품 시험은 실행하지 않았다. 수치는 모두 링크한 기록에서 옮겼다.

## 읽는 방법

- **실행**: "자동"은 저장소에 있는 시험이 판정한 결과다. "수동"은 저장소에 없는 일회성 명령이나 스크립트로 실행한 결과다.
- **구분**: "모의 API"는 응답을 시험용 서버가 만든다. "격리 통합"은 실제 프로그램을 일회용 환경에서 실행한다. "외부"는 운영 서비스를 대상으로 하며, 읽기만 했으면 "외부 읽기"로 적는다.
- 모의 API와 격리 통합의 통과를 운영 결과로 세지 않는다. 시험 0건, 전체 skip, 확보하지 못한 외부 자격도 통과로 세지 않는다.
- 근거에 적혀 있지 않은 버전, 플래그, 시험 ID, SHA는 "미확인"으로 둔다.
- 운영 배포는 2026-12-25 기준 v0.19.6이다. 각 행의 결과는 그 행에 적은 SHA와 버전에만 적용한다.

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

## #587 호스트 시험 ID

| ID | 입력·fixture | 예상 결과와 기록된 결과 | 도구 버전 | 플래그 | 시험 ID | SHA | 실행 | 구분 | 근거 |
|---|---|---|---|---|---|---|---|---|---|
| `P2-587-ALIAS-PATH` | www의 `/ko/docs?ref=host-contract` 익명 GET | 같은 경로와 query로 301 | 미확인 | 없음 | 미확인 | 운영 v0.19.1 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7478345844) |
| `P2-587-APP-ME`, `P2-587-APP-DASH` | app 호스트의 `/api/auth/me`와 대시보드 익명 GET | 401 no-store, 로그인으로 307 no-store | 미확인 | 없음 | 미확인 | 운영 v0.19.1 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7478345844) |
| `P2-587-PUBLIC-ME` | 공개 호스트의 `/api/auth/me` 익명 GET | 404 no-store | 미확인 | 없음 | 미확인 | 운영 v0.19.1 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7478345844) |
| `P2-587-REGISTRY-ME`, `P2-587-REGISTRY-READY` | registry 호스트의 `/api/auth/me`와 `/readyz` 익명 GET | 404, 200 | 미확인 | 없음 | 미확인 | 운영 v0.19.1 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7478345844) |
| `P2-587-ARTIFACT-ROOT`, `P2-587-ARTIFACT-ME` | artifact 호스트의 `/`와 `/api/auth/me` 익명 GET | 404. 이 표의 P2-587 응답 8건에 `Set-Cookie` 없음 | 미확인 | 없음 | 미확인 | 운영 v0.19.1 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7478345844) |
| `SR-HOST-587-DNS-TLS-02` | 운영 호스트의 DNS와 TLS 조회 | 7개 호스트 TLS 1.3, 별칭 301, console과 admin은 NXDOMAIN | 미확인 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7506859420) |
| `SR-HOST-587-RP-03` | app에서 console로 바꾸는 합성 전환. 일회용 PostgreSQL과 Redis, 로컬 Caddy TLS, 가상 인증기 | 이전 세션은 조회 200, 쓰기 409. 새 키 등록 뒤 이전 세션 401. 서버 시험 전·후 각 1건, 브라우저 7건 통과 | Swift 6.1.3, Linux ARM64, Chromium 158.0.8127.108 | [fixture 표](#fixture-준비-실행-정리)의 호스트 전환 | `HostMigrationBrowserFixtureTests.testHostMigrationBrowserPhase` | `f5cbc33` | 자동 | 격리 통합 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7505041978) |
| `SR-HOST-587-RECOVERY-04` | 합성 계정, 일회용 PostgreSQL과 Mailpit | 비밀번호 변경 뒤 이전 비밀번호와 세션 거부, 링크 재사용 거부. 서버 시험 1건 통과 | Swift 버전 미확인, Playwright 1.65.1, Chromium Headless Shell 159.0.8154.6 | [fixture 표](#fixture-준비-실행-정리)의 계정 복구 | `RecoveryBrowserFixtureTests.testLiveRecoveryConfirmationWithBrowser` | `f5cbc33` | 자동 | 격리 통합 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7505238898) |
| `SR-HOST-587-PUBLIC-03` | 공개 샘플 1.0.0과 CSRF 쿠키 경계, HTTPS 경로 11개 | 기록한 11개 경로가 호스트 계약과 일치 | 미확인 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7514595849) |
| `SR-HOST-587-MAILPIT-05` | 합성 계정의 재설정·확인 메일 | 첫 확인 204, 재사용 422, 오류에 토큰 없음. 1건 통과 | Swift 6.1.3, Linux ARM64, PostgreSQL 16 | `RUN_MAILPIT_INTEGRATION_TESTS` | `AccountActionTokenDBTests.testMailpitReceivesPersistedActionLinksThatHTTPConsumesOnlyOnce` | `eb97024` | 자동 | 격리 통합 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7517367997) |
| `SR-HOST-587-MAILPIT-06` | 같은 메일 시험과 인증을 요구하는 Mailpit의 STARTTLS·TLS | 실행 3건, 실패와 skip 0 | Swift 6.1.3, Linux ARM64, PostgreSQL 16 | `RUN_MAILPIT_INTEGRATION_TESTS`, `RUN_SMTP_INTEGRATION_TESTS` | 위 시험, `SMTPMailSenderTests.testTLSMailpitIntegration` | `c529aac` | 자동 | 격리 통합 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7526269939) |
| `SR-HOST-587-ROLLBACK-06` | 새 기동·스모크 실패, 이전 환경 파일 분실과 변조 | 이전 커밋과 시크릿 복원 또는 중단. 배포 계약 시험 6건 통과 | 미확인 | 없음 | 미확인 | `c529aac` | 자동 | 격리 통합(Compose와 스모크는 대역) | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7523457223) |
| `SR-HOST-587-APP-GUARD-04` | 사용자 콘솔 경로 24개 × 3언어 익명 GET | 72건 모두 해당 언어 로그인으로 307, `Set-Cookie` 없음 | 미확인 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7524784340) |

## #587 고위험 사례

2026-11-13 초기 감사의 14건이다. 원본은 커밋되지 않은 로컬 파일(`587-initial-audit.json`)이고 요약은 [#587 코멘트](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-6859992375)에 있다. "조합"은 [조합표](../p2-host-org/host-auth-org-role-matrix.md)의 행 번호다. 쿠키, 캐시, 감사, 결제의 세부 기대값은 그 행과 [호스트 계약](../p2-host-org/host-contract.md)을 따른다. 어느 행도 운영 전환의 완료 근거가 아니다.

| ID | 입력 | 예상 결과 | 조합 | 근거와 남은 확인 |
|---|---|---|---|---|
| P2G-H01 | 호스트 전용 세션과 CSRF | 부모 도메인으로 쿠키를 공유하지 않는다 | A3, A4, A10 | `SR-HOST-587-RP-03`(격리) |
| P2G-H02 | 새 RP와 이전 RP의 등록, 인증, 복구 | 이전 키를 보존하고 새 호스트에서 새로 등록한다 | A3, A7 | `SR-HOST-587-RP-03`, [앞선 격리 실증](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7192128024). 실제 기기 미확인 |
| P2G-H03 | OIDC·SAML의 이전·새 origin, 600초 만료, 재사용 | 다른 origin과 재사용을 거부한다 | A7, A8, A18 | 저장소 시험만 있음. 실제 IdP 미확인 |
| P2G-H04 | 초대·재설정·확인 링크의 fragment, 지연되거나 만료된 메일 | 토큰을 query와 오류에 남기지 않고 한 번만 소비한다 | B6 | `SR-HOST-587-RECOVERY-04`, `SR-HOST-587-MAILPIT-05`, `SR-HOST-587-MAILPIT-06`(격리). 외부 메일과 지연 전달 미확인 |
| P2G-H05 | 조직 0개·1개·여러 개, URL, 새로고침, 여러 탭, 늦은 응답 | 선택 전에는 조직 자료를 보여 주지 않고 전환하면 이전 자료를 버린다 | O1~O7, N4 | `web/e2e/organization-roles.spec.ts`(모의 API), [앞선 브라우저 시험](https://github.com/object-so/swiftregistry-io/issues/584#issuecomment-6764521090). 여러 탭의 현재 실행 미확인 |
| P2G-H06 | 역할, Team, 상한, 회수, 다른 조직의 owner | 다음 요청부터 현재 역할로 판정하고 다른 조직은 404다 | B1~B14, N5, N9, N10 | 저장소 시험. 강등 직후 SSR 화면(N10) 미확인 |
| P2G-H07 | 이전 호스트로 돌아온 결제창 | 이전 호스트에서 과금하지 않고 새 호스트에서 다시 준비한다 | A8 | 저장소 시험. 브라우저 결과 미확인 |
| P2G-H08 | 결제사 응답 유실, 중복·역순 이벤트 | 같은 주문을 유지하고 이벤트를 한 번만 반영한다 | B4, B14, N6 | [격리 혼합 실증](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7206204574), E05, E06. 실제 Toss 시험 상점 미확인 |
| P2G-H09 | 일부만 바뀐 DNS·TLS, 섞인 이미지와 설정 | 두 경로가 같은 공개 응답을 준다. 섞인 이미지와 환경은 404로 닫힌다 | A17, N7 | [부분 해석 실증](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7206105794), [이미지·환경 조합](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7265150220)(격리). 실제 DNS와 TTL 미확인 |
| P2G-H10 | 새 RP, 권한, 결제 자료와 이전 바이너리 | 자료가 바뀐 뒤에는 이전 버전 복귀보다 전진 수정을 먼저 판단한다 | 해당 행 없음. [전환 계획](../p2-host-org/infra-transition.md) | `SR-HOST-587-ROLLBACK-06`(대역 포함). 운영 복귀 미확인 |
| P2G-H11 | registry의 `api` scope, 발행·로그인, 서명 URL Range | 등록 경로만 통과하고 서명 URL은 권한 판정 뒤에만 발급한다 | A13~A16, N1, N8 | `SR-HTTP-598-RANGE-02`(외부), 엣지 fixture(대역) |
| P2G-H12 | 운영자 영역과 별도 MFA | 고객 owner의 세션으로 운영자 기능을 쓸 수 없다 | A9~A12, N2, N3 | 저장소 시험. 운영자 호스트를 열지 않아 운영 결과 미확인 |
| P2G-H13 | 캐시 지시와 토큰·Location 가림 | 인증 응답은 no-store이고 오류에 토큰을 넣지 않는다 | A2, A17, N10 | `P2-587-*`와 `SR-HOST-587-APP-GUARD-04`(익명 외부). 로그인 뒤 실패 응답의 외부 결과 미확인 |
| P2G-H14 | 이전 호스트를 닫은 뒤의 되돌림 | 회수와 소비 기록을 보존하고 폐기한 자격을 되살리지 않는다 | 해당 행 없음. [호스트 계약](../p2-host-org/host-contract.md#전환중단되돌림) | 실행 기록 없음 |

## fixture 준비, 실행, 정리

명령은 저장소 루트에서 실행한다. 모두 격리 환경 전용이며 운영 주소와 운영 자격을 넣지 않는다.

| 범위 | 준비와 플래그 | 실행 | 정리와 끝난 뒤 확인 |
|---|---|---|---|
| 호스트 엣지(#587) | Caddy 바이너리와 시험용 인증서. 루프백의 합성 upstream을 쓴다. `python3 -O`에서는 실행을 거부한다. | `python3 scripts/test-host-migration-edge.py --caddy <바이너리> --cert <pem> --key <pem> --ca <pem>` | 정리 명령 미확인 |
| Caddy 정책 | CI의 caddy job과 같은 도구 | `python3 -m unittest discover -s infra/caddy/tests -p 'test_*.py'` | CI는 작업 경로를 비우고 부재를 확인한다. |
| 호스트 전환(#587) | `RUN_HOST_MIGRATION_LIVE_TESTS=1`, `HOST_MIGRATION_LIVE_RUN_ID`(소문자 16진수 12~24자), `HOST_MIGRATION_LIVE_PHASE=before` 또는 `after`. DB 이름은 `swiftregistry_test_host_live_<실행 ID>`이고 `before`는 빈 스키마를 요구한다. | `swift test --package-path server --filter HostMigrationBrowserFixtureTests` | 정리 명령 미확인. 실행 기록([#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7505041978))에는 컨테이너와 인증서의 부재를 확인했다고 적혀 있다. |
| 계정 복구(#587) | `RUN_RECOVERY_LIVE_TESTS=1`, `RECOVERY_LIVE_RUN_ID`(16진수 12~32자), `RECOVERY_LIVE_APP_URL`, `MAILPIT_TEST_URL`. DB 이름은 `swiftregistry_test_recovery_live_<실행 ID>`이다. | `swift test --package-path server --filter RecoveryBrowserFixtureTests`와 `pnpm --dir web run e2e:recovery-live` | [복구 시험 절차](../../web/e2e/RECOVERY-LIVE.md)에 따라 종료 요청을 보내고 Swift 시험의 최종 결과를 기다린다. 시험이 자기 스키마를 되돌린다. |
| 메일 | `RUN_MAILPIT_INTEGRATION_TESTS`, `RUN_SMTP_INTEGRATION_TESTS`, `RUN_OPERATOR_SMTP_INTEGRATION_TESTS` | `swift test --package-path server --filter <시험 이름>` | 정리 명령 미확인. 실행 기록([#587](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7526269939))에는 컨테이너와 임시 CA를 제거했다고 적혀 있다. |
| 서버 통합 | `RUN_DB_INTEGRATION_TESTS=1`, `RUN_REDIS_INTEGRATION_TESTS=1`, `RUN_S3_INTEGRATION_TESTS=1` | `swift test --package-path server` | CI의 DB와 버킷 이름은 고정값이라 실행별 소유 표식이 없다. |
| 선택 시험 | `RUN_SEARCH_PERF`, `RUN_SWIFTPM_LIVE_TESTS`, `RUN_SWIFTPM_TRUSTED_OIDC_LIVE_TESTS`, `RUN_CANDIDATE_OSV_OFFLINE_LIVE_TESTS` | 위와 같다. | 플래그가 없으면 skip되며 통과로 세지 않는다. 서명 발행 시험은 CI server job에서 `scripts/server-signed-tls.py`가 플래그를 켠다. |
| 웹 E2E | `pnpm --dir web run e2e:install`. 응답은 `web/e2e/mock-api-server.mjs`가 만든다. | `pnpm --dir web run e2e` | CI는 재시도 1회, 작업자 1개다. |

시각과 사건 순서는 다음처럼 통제한다.

- `DemotedOwnerWebhookDBTests`와 `OperatorTargetLockDBTests`는 정해진 시간을 기다리지 않고 PostgreSQL에서 막힌 질의를 관찰해 순서를 맞춘다.
- 강등 뒤 웹훅 시험의 최종 DB 상태는 이벤트 1건, 결제 완료, 잔액 유지, 역할 member다.
- TLS 시험 자원은 `scripts/server-signed-tls.py`가 `owner.json`에 저장소, 실행, 시도, job을 적는다. CI가 소유를 확인한 뒤 지운다. 작업 경로는 `scripts/ci-cleanup-workspace.sh`가 비우고 부재를 확인한다.

## #585 결제 수용 E01~E10

원본은 커밋되지 않은 로컬 파일(`585-ready-acceptance-map.json`, 기준 `5c3725e`)이고 [#585 코멘트](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-6819397642)가 이를 언급한다. 저장소에 표가 없어 원본의 예상 결과를 빠짐없이 여기로 옮겼다. "시험 ID" 칸에는 `d23ce86`의 본문에서 해당 결과를 판정하는 것을 확인한 시험만 적고, 판정하는 시험을 확인하지 못한 결과는 같은 칸에 "미확인"으로 적는다. "미확인"이 남은 행은 수용 완료가 아니다. 파일을 적지 않은 서버 시험은 `server/Tests/RegistryWorkerTests/TossBillingDBTests.swift`에 있고 `TossPaymentReceiptTests`는 `server/Tests/RegistryAPITests`에 있다. 시험별 개별 실행 결과는 미확인이다.

| ID | 입력·fixture | 예상 결과와 기록된 결과 | 도구 버전 | 플래그 | 시험 ID | SHA | 실행 | 구분 | 근거 |
|---|---|---|---|---|---|---|---|---|---|
| E01 | 조직 A와 B의 키, 구독, 주문, 사용량 | 다른 조직의 고객 키, 확인, 주문을 제출하면 거부한다. 두 조직의 구독, 거래, 사용량은 그대로다. | 미확인 | `RUN_DB_INTEGRATION_TESTS=1` | 고객 키 분리와 거부: `testCustomerKeyIsStablePerOrganizationAndDifferentAcrossOrganizations`, `testOtherCustomerKeyRejectedAndIssueFailureLeavesSubscriptionUnchanged`<br>확인 거부: `testConfirmationCannotBeSubmittedToAnotherOwnedOrganization`<br>주문의 조직 변경과 다른 조직 청구서 거부: `testLegacyPaymentOrderCannotMoveToAnotherOrganization`, `testManualInvoicePrepareRejectsForeignEnvironmentAndRevokedOwner`<br>**미확인**: 거부 전후 두 조직의 거래와 사용량 비교, 실제로 조직을 선택한 브라우저 | `d23ce86`(이름 확인) | 자동 | 격리 통합(결제사 대역) | 아래 실행 기록 |
| E02 | owner가 아닌 호출자, 회수된 owner의 조회·확인·해지 | admin, member, Team, service, operator와 회수된 owner를 거부한다. 결제사 호출은 0건이다. | 미확인 | `RUN_DB_INTEGRATION_TESTS=1` | member 조회 거부: `testPaymentsMemberGets404`, `testOwnerSessionAndCSRFRequiredAndCancellationRemovesKey`<br>admin과 member의 청구서 조회 거부, 청구 0건: `testUsageInvoiceAPIIsOwnerBoundAndExcludesOtherEnvironment`<br>admin 확인 거부, 청구 0건: `testExpiredConfirmationAndCurrentAdminCannotCharge`<br>해지를 기다리던 중 회수된 owner 거부, 키 삭제 0건: `testCancellationWaitingForBillingLockObservesOwnerRevocation`<br>**미확인**: Team, service, operator 호출자의 거부, 거부한 모든 요청의 결제사 호출 0건 | `d23ce86`(이름 확인) | 자동 | 격리 통합(결제사 대역) | 아래 실행 기록 |
| E03 | 서버가 확정한 결제 확인 | 확인하기 전에 조직명, Pro, 부가세를 포함한 9,900원, UTC 적용 기간, 마스킹한 카드를 보여 준다. 명시적으로 승인하기 전에는 청구가 0건이다. 전환, 만료, 재사용, 다른 계정의 제출을 막는다. | 미확인 | `RUN_DB_INTEGRATION_TESTS=1`(서버 시험만) | 서버 확정 값과 승인 전 청구 0건: `testRegistrationReturnsServerConfirmationWithoutChargingOrActivatingPro`, `testPreparationEndpointReturnsConfirmationWithoutAutomaticCharge`<br>화면의 조직명, 금액, 기간, 카드와 명시 승인: `web/components/BillingAuthorization.test.tsx`의 `requires explicit confirmation of the server quote in %s`<br>조직 전환: 같은 파일의 `ignores a late registration result after the selected organization changes`<br>구독 상태 변경: `testReadyConfirmationRejectsChangedSubscriptionWithoutIssuingAnotherKey`<br>만료: `testExpiredConfirmationAndCurrentAdminCannotCharge`<br>같은 확인을 다시 내도 주문과 청구는 1건: `testRepeatedConfirmationUsesOneFrozenOrderAndPeriod`<br>다른 조직: `testConfirmationCannotBeSubmittedToAnotherOwnedOrganization`<br>**미확인**: 같은 조직의 다른 계정이 낸 제출, 확인 화면의 부가세 표시, 실제 API를 쓰는 브라우저 | `d23ce86`(이름 확인) | 자동 | 격리 통합(결제사 대역), 웹 단위 시험 | 아래 실행 기록 |
| E04 | 두 조직의 해지, 실패, 정지, 삭제 | 조직 A의 변경은 조직 B에 영향을 주지 않는다. 새 키는 이전 키의 삭제 이벤트로 무효가 되지 않는다. | 미확인 | `RUN_DB_INTEGRATION_TESTS=1` | A의 해지와 삭제 뒤 B의 구독 보존과 갱신: `testCancellationAndDeletionPreserveAnotherOrganizationsSubscription`<br>A의 결제 실패 뒤 B의 갱신: `testOneOrganizationFailureDoesNotStopNextOrganization`<br>**미확인**: 정지, 이전 키의 삭제 이벤트를 받은 뒤 새 키의 유지 | `d23ce86`(이름 확인) | 자동 | 격리 통합(결제사 대역) | 아래 실행 기록 |
| E05 | 결제 성공, 응답 유실, DB 실패 | 결제사 성공, 응답 유실, DB 실패 뒤에도 같은 주문과 고정된 요청 내용을 쓴다. 영수증의 주문, 환경, 고객, 금액, 통화, 상태를 대조한다. 다시 청구하지 않고 같은 결과로 수렴한다. | 미확인 | `RUN_DB_INTEGRATION_TESTS=1`(격리 통합 시험만) | 성공 뒤 DB 실패: `testSuccessfulChargeThenCommitFailureRetainsOrderAndDailyLease`, `testReconcileProviderSuccessAfterCompletionTransactionRollsBack`<br>응답 유실: `testReconcileResponseLossReadsPaidOrderWithoutChargingAgain`<br>실패 뒤 같은 주문으로 재시도: `testRenewalRetrySucceedsWithSameDurableOrder`<br>영수증의 주문, 금액, 통화: `TossPaymentReceiptTests.otherOrganizationOrderOrAmountCannotConfirmPayment`<br>영수증의 상태: `TossPaymentReceiptTests.unsettledCanceledOrNonBillingReceiptCannotConfirmPayment`<br>**미확인**: 영수증의 환경과 고객 대조, 재시도 때 주문 번호 외 요청 내용의 동일성, 결제사 시험 환경 | `d23ce86`(이름 확인) | 자동 | 격리 통합(결제사 대역), 서버 단위 시험 | 아래 실행 기록 |
| E06 | 위조, 중복, 역순, 누락된 웹훅 | 전송 ID를 논리 중복 키로 쓰지 않는다. 위조, 교차 주문, 과거 상태는 혜택을 바꾸지 못한다. 자동결제 성공 웹훅이 없어도 복구한다. | 미확인 | `RUN_DB_INTEGRATION_TESTS=1` | 전송 ID가 달라도 한 번만 처리: `testWebhookWithoutEventIDUsesTransmissionIDAndRejectsMissingIdentity`<br>위조 서명과 같은 이벤트 ID: `testWebhookDuplicateIsProcessedOnceAndBadSignatureCannotInsert`<br>없는 주문, 다른 금액, 과거 상태: `testWebhookPartialFullCancellationDuplicateReverseAndMismatches`<br>웹훅 없이 조회로 복구: `testReconcileResponseLossReadsPaidOrderWithoutChargingAgain`, `testSuccessfulChargeThenCommitFailureRetainsOrderAndDailyLease`<br>**미확인**: 실제로 있는 다른 조직의 주문을 가리키는 웹훅, 실제 결제사의 전송 범위 | `d23ce86`(이름 확인) | 자동 | 격리 통합(결제사 대역) | 아래 실행 기록 |
| E07 | 키 발급, 청구, 조회, 삭제의 외부 호출 | 키 발급, 청구, 조회, 삭제는 DB 트랜잭션을 커밋한 뒤에 호출한다. 예약 작업의 `run`은 대상만 고른다. | 미확인 | `RUN_DB_INTEGRATION_TESTS=1` | 발급: `testBillingKeyIssuanceRunsAfterOrganizationTransactionCommits`<br>대상 선택이 커밋되지 않으면 청구 0건: `testRenewalSelectionTransactionFailureCannotCharge`, `testUsageCollectionSelectionMustCommitBeforeContactingProvider`<br>청구 시점에 커밋된 결제 시도: `testReconciliationCannotTakeOverWhileAutomaticChargeMayStillSucceed`<br>삭제: `testCancelDeletesProviderKeyAfterCommitAndFailureKeepsCancellation`, `testCleanupExpiredReadyKeyCommitsIntentBeforeProviderDeletion`<br>**미확인**: 결제 조회를 호출하는 시점의 커밋과 잠금 상태 | `d23ce86`(이름 확인) | 자동 | 격리 통합(결제사 대역) | 아래 실행 기록 |
| E08 | 요금 정책, 환불 문서, 결제 상태 5개, 3언어 | 월 9,900원, UTC 월말 기간, 3일 유예, 하루 한 번 재시도를 지킨다. 이미 낸 기간 안에 재개하면 청구 없이 기간을 보존한다. 한국어·영어·일본어 환불 문서를 제공하고 `paid`, `pending`, `failed`, `canceled`, `partial_canceled`를 표시한다. | 미확인 | `RUN_DB_INTEGRATION_TESTS=1`(서버 시험만) | UTC 월말: `testRenewalMonthEndSuccessAndRepeatedTickDoesNotCharge`<br>유예와 재시도: `testRenewalFailureDailyLimitAndGraceExpiry`<br>무청구 재개: `testResubscribeWithinPaidPeriodIssuesNewKeyWithoutCharge`<br>3언어의 9,900원과 환불 문서 링크: `web/components/BillingCheckout.test.tsx`의 `shows the shared Pro price and working refund URL in %s`<br>상태 5개 × 3언어: `web/app/[locale]/(app)/billing/payment-statuses.test.tsx`의 `P2-E-PAYMENT-STATUS`<br>**미확인**: 세 언어 환불 문서의 본문과 정책의 일치, 상태 5개의 테마별 화면 | `d23ce86`(이름 확인) | 자동 | 격리 통합(결제사 대역), 웹 단위 시험 | 아래 실행 기록 |
| E09 | 결제 화면의 시안, 반응형, 위험 상태 | 현행 디자인 시스템과 승인된 5필드 확인 구조를 유지한다. 390과 1280 폭, 두 테마, 3언어에서 표 간격을 직접 연다. 오류, 취소, 뒤로가기, 응답 유실을 점검한다. | 미확인 | 없음 | 3언어의 사용량, 해지 확인, 재개 확인(다크는 1280, 라이트는 390 폭): `web/e2e/billing.spec.ts`의 `billing {테마}: usage, cancellation confirmation, checkout disclosures`<br>오류 화면(한국어): `web/app/[locale]/(app)/billing/checkout/fail/page.test.tsx`의 `shows a generic failure and a clean billing link to a signed-in user`<br>응답 유실(한국어): `web/components/BillingAuthorization.test.tsx`의 `uses payment history instead of retrying an ambiguous confirmation`<br>**미확인**: 승인된 시안과의 대조, 다크 390과 라이트 1280, 직접 연 표 간격, 뒤로가기 | `d23ce86`(이름 확인) | 자동 | 모의 API, 웹 단위 시험 | 아래 실행 기록 |
| E10 | SHA를 고정한 Linux CI, 결제사 시험 환경, 자원 정리 | 서버, 웹, MCP, 운영 영향표를 만들고 필수 검사를 실제로 실행한다. 전용 시험 결제 환경과 격리 DB만 쓰며 실제 과금과 운영 고객 변경은 없다. 코드를 되돌려도 거래는 취소되지 않는다. | 미확인 | 미확인 | 시험 이름 해당 없음. [서버 CI](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7411056837), [웹 CI](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7409659882)와 아래 `SR-BILLING-585-EDGE-*` 행을 본다.<br>**미확인**: MCP와 운영 영향표, 결제사 시험 환경, 실제 과금과 운영 고객 변경이 없었다는 확인, 되돌린 뒤의 거래 상태, 소유 자원의 부재 | 기록마다 다르다 | 해당 없음 | CI와 격리 통합 | 아래 실행 기록 |

실행 기록은 다음과 같다. 실제 Toss 시험 상점의 결제, 취소, 대사는 미확인이다.

- [462c402 격리 시험](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7468105064): PostgreSQL 17과 결제사 대역에서 기존 시험 10건이 통과했다. 코멘트는 시험을 주제로만 적어 E 행과 하나씩 맞추지 않았다.
- [09518b0 서버 CI](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7411056837): XCTest 1,248건 가운데 1,241건이 통과하고 7건이 skip됐다.
- [09518b0 웹 CI](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7409659882): 단위 시험 1,299건과 E2E 614건이 통과했다.
- [운영 설정 기록](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7598701378): 운영의 `REGISTRY_TRANSFER_CAPTURE`는 `false`다.

| ID | 입력·fixture | 예상 결과와 기록된 결과 | 도구 버전 | 플래그 | 시험 ID | SHA | 실행 | 구분 | 근거 |
|---|---|---|---|---|---|---|---|---|---|
| `SR-BILLING-585-EDGE-03` | 24바이트 객체의 Range 4바이트와 6바이트, 같은 로그 두 번 수집 | 이벤트 2건 10바이트, 재실행 신규 0건 | Swift 6.1.3, Linux ARM64, PostgreSQL 16.15, Caddy 버전 미확인 | 미확인 | 미확인 | `f5cbc33` | 수동 | 격리 통합(upstream은 대역) | [#585](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7506041554) |
| `SR-BILLING-585-EDGE-04` | 1MiB 응답을 65,536바이트에서 중단, `HEAD` | 스풀에 실제 전송 65,536바이트 기록, `HEAD`는 기록 없음 | Caddy 2.11.7, macOS ARM64 | 없음 | 해당 없음 | `a607165` | 수동 | 격리 통합(upstream은 대역) | [#585](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7520886812) |
| `SR-BILLING-585-EDGE-05` | 중단된 요청 두 건의 스풀을 두 번 수집 | 이벤트 2건, 과금 항목 2건, 총 131,072바이트. XCTest 1건 통과 | Caddy 2.11.7, Swift 6.1.3, Linux ARM64, PostgreSQL 16 | 미확인 | 미확인 | `c529aac` | 수동 | 격리 통합(전환 시각은 합성) | [#585](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7523162743) |

## #598, #605, #606, #607 시험 ID

| ID | 입력·fixture | 예상 결과와 기록된 결과 | 도구 버전 | 플래그 | 시험 ID | SHA | 실행 | 구분 | 근거 |
|---|---|---|---|---|---|---|---|---|---|
| `SR-HTTP-598-BASELINE-03` | 운영 익명 요청 8건, 빈 카탈로그와 없는 ZIP | 미지원 Accept 415, 음수 offset 400, 없는 ZIP 404 | 미확인 | 없음 | 해당 없음 | 운영 SHA 미확인, 비교 CI는 `f5cbc33` | 수동 | 외부 읽기 | [#598](https://github.com/object-so/swiftregistry-io/issues/598#issuecomment-7505508194) |
| `SR-PUBLIC-SMOKE-01`, `SR-HTTP-598-RANGE-02` | 운영에 발행한 공개 샘플 1.0.0, ZIP 1,866바이트 | 발행 201. Range 206과 416, `HEAD` 200 본문 0바이트. ZIP 해시 일치 | 미확인 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 | [#598](https://github.com/object-so/swiftregistry-io/issues/598#issuecomment-7512880008) |
| `SR-PUBLIC-598-PAGINATION-01` | 공개 7건과 비공개 1건, limit 6 | 다음 페이지 링크가 맞고 비공개는 빠진다. XCTest 2건 통과 | Swift 6.1.3, Linux ARM64, PostgreSQL 16 | 미확인 | 미확인 | `eb97024` | 자동 1건, 임시 시험 1건 | 격리 통합 | [#598](https://github.com/object-so/swiftregistry-io/issues/598#issuecomment-7513790313) |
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
| `SR-DESIGN-607-ARCHIVE-01` | 최종 시안 ZIP | 항목 28개와 SHA-256 일치 | 미확인 | 없음 | 해당 없음 | 해당 없음 | 수동 | 로컬 파일 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7474359827) |
| `SR-DESIGN-607-PUBLIC-02` | 운영 익명 화면: 홈, 문서 목록, 패키지 목록 | 3언어 × 2폭 × 2테마 × 2모션, 72건. 가로 넘침과 페이지 오류 0건 | Playwright 1.64.1, Chromium 158.0.8127.108 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7503983126) |
| `SR-DESIGN-607-LIVE-SAMPLE-01` | 운영 익명 화면: 공개 샘플의 목록, 상세, 버전 | 3언어 × 2폭 × 2테마 × 2모션, 72건. 가로 넘침과 페이지 오류 0건 | 미확인 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7513864189) |
| `SR-DESIGN-607-PUBLIC-04` | 운영 익명 화면: Enterprise, 신뢰, 배포 | 3언어 × 2폭 × 2테마 × 2모션, 72건. 가로 넘침과 페이지 오류 0건 | Playwright 1.64.1, Chromium 156.0.8078.4 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7519844342) |
| `SR-DESIGN-607-PUBLIC-05` | 운영 익명 화면: 제품, 설치, FAQ, 가격, 상태, 후원, 활용, 문의, JFrog | 3언어 × 2폭 × 2테마 × 2모션, 216건. 가로 넘침과 페이지 오류 0건 | Playwright 1.64.1, Chromium 156.0.8078.4 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7520698604) |
| `SR-DESIGN-607-AUTH-01` | 운영 익명 화면: 로그인, 가입, 비밀번호 찾기 | 3언어 × 2폭 × 2테마 × 2모션, 72건. 가로 넘침과 페이지 오류 0건 | Playwright 1.64.1, Chromium 156.0.8078.4 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7524631786) |
| `SR-DESIGN-607-LEGAL-01` | 운영 익명 화면: 약관, 개인정보, 환불 | 3언어 × 2폭 × 2테마 × 2모션, 72건. 가로 넘침과 페이지 오류 0건 | Playwright 1.64.1, Chromium 156.0.8078.4 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7526682974) |
| `SR-DESIGN-607-QUICKSTART-01` | 운영 익명 화면: 빠른 시작 | 3언어 × 2폭 × 2테마 × 2모션, 24건. 가로 넘침과 페이지 오류 0건 | Playwright 1.64.1, Chromium 156.0.8078.4 | 없음 | 해당 없음 | 미확인 | 수동 | 외부 읽기 | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7540371501) |
| `SR-OPERATOR-594-AUDIT-03` | 합성 감사 응답, 로컬 TLS 운영자 호스트 | 감사 표 12조합의 셀이 겹치지 않고 거부 화면이 이전 표를 보여 주지 않는다 | Node 24.22.3, pnpm 9.15.4, Chromium 158.0.8127.108 | 없음 | 해당 없음 | `f5cbc33` | 수동 | 모의 API | [#594](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7506312439) |

디자인 대조 `SR-DESIGN-607-MATRIX-01`은 시안 화면 74개를 12조합으로 연 기록이며 [디자인 산출물](design-and-closeout-evidence.md)에 있다.

## #606 기능별 근거

기능마다 소스, 설정, 시험, CI, 운영을 따로 적는다. 한 칸의 근거로 다른 칸을 채우지 않는다. [기능별 판정 기록](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7455510541)과 [운영 기능별 검증 근거](operations-evidence.md)를 함께 본다.

| 기능 | 소스 | 설정 | 시험 | CI | 운영 |
|---|---|---|---|---|---|
| 조직 한도 | `RegistryCore/Billing/Plan.swift`, `RegistryAPI/Billing/` | `REGISTRY_TRANSFER_CAPTURE` | `testPackageBootstrapEnforcesNamespaceQuotaDuplicateAndAtomicAudit`, `testTransferBucketsAreIdempotentAndResolvePackageOwner` | [`575803e` 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/47613223090/job/145990241070) 통과 | 계량 비활성. 과금 전환은 하지 않았다. |
| 예약 작업 | `RegistryWorker/`, `RegistryAPI/Observation/WebhookDeliveryJob.swift` | 워커의 해시 키 파일과 메일 설정 | `testConcurrentSchedulersOnlyOneAcquiresLock`, `testWebhookAndMailSendAfterSchedulerCommit` | [`575803e` 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/47613223090/job/145990241070) 통과 | `SR-OPS-606-WORKER-01`은 v0.19.1의 기록이다. 설정 전달은 v0.19.4에서 고쳤다([s18 계획](../s18-closeout/plan.md)). |
| 미러 | `RegistryAPI/Mirrors/`, `RegistryCore/Entities/MirrorProfile.swift` | 해당 없음 | `MirrorRouteTests`, `MirrorStoreDBTests` | [`575803e` 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/47613223090/job/145990241070) 통과 | 자동 수집은 채택하지 않았다. 운영 조직의 프로필 진단은 미확인이다. |
| 백업·복원 | `scripts/restore-drill.sh` | [백업 문서](../operations/backup.md) | [격리 복원](https://github.com/object-so/swiftregistry-io/issues/124#issuecomment-7401924200) | 미확인 | 감시 구성만 확인했다. 분리된 운영 환경의 복원은 미확인이다. |
| 검색 성능 | `RegistryAPI/Read/SearchController.swift` | 임계값 미정 | `SR-OPS-606-SEARCH-03`, `SR-OPS-606-SEARCH-04`, `SR-SEARCH-606-PERF-0193` | 기본 CI에서는 선택 성능 시험이 skip된다. | 운영 부하 측정은 미확인이다. |
| Enterprise | `infra/enterprise/`, `infra/helm/swift-registry` | 배포별 설정 파일 | [독립 Compose 설치](https://github.com/object-so/swiftregistry-io/issues/125#issuecomment-7482474604) | 미확인 | 고객 환경 결과는 미확인이다. |
| SCIM | 서버와 웹에 구현이 없다. | 해당 없음 | 해당 없음 | 해당 없음 | 해당 없음 |

예약 작업, 한도, 미러 시험의 최신 CI 완료 결과는 `d23ce86`의 서버 job이 끝난 뒤 확인한다.

## 화면 경로별 적용과 확인 범위

[routes.csv](../p2-host-org/routes.csv)의 65행과 같은 순서다. 모든 화면에 한국어, 영어, 일본어와 두 테마를 적용한다. "확인"에 없는 조합은 미확인이다.

| 코드 | 확인한 내용 | 실행 | 구분 | 근거 |
|---|---|---|---|---|
| P02, P04, P05, LS, AU, LG, QS | 3언어 × 390×844·1280×900 × 2테마 × 2모션. 순서대로 `SR-DESIGN-607-`의 PUBLIC-02, PUBLIC-04, PUBLIC-05, LIVE-SAMPLE-01, AUTH-01, LEGAL-01, QUICKSTART-01이다. | 수동 | 외부 읽기 | [위 표](#598-605-606-607-시험-id) |
| M1 | 3언어 × 2테마 × 390·1440 폭, `92f8310`. "일부"는 자료가 있는 상태를 채우지 못한 화면이다. | 수동 | 모의 API | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7825482223) |
| M2 | 3언어 × 2테마 × 1280 폭, 감소 모션과 상호작용 상태. 넘침, 잘림, 초점 누락 0건 | 수동 | 모의 API | [#607](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-8015558566) |
| RO1, RO2 | 조직 수와 역할. RO1은 대시보드, RO2는 패키지 목록과 결제 접근이다. 영어 화면만 연다. 7건 통과 | 자동 | 모의 API | `web/e2e/organization-roles.spec.ts`, [d23ce86 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675324) |
| BL | 결제 상태 3언어. 다크는 1280×900, 라이트는 390×844로 묶여 전체 조합은 아니다. | 자동 | 모의 API | `web/e2e/billing.spec.ts` |
| OP | 운영자 로그인, 초대, 복구, 역할별 메뉴, 만료, 로그아웃. 언어마다 한 폭만 열며 복구만 두 폭이다. `d23ce86`에서 12건 통과 | 자동 | 모의 API | `web/e2e/operator.spec.ts`, [d23ce86 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675324) |
| OS | 운영자 결제 취소 종결, 릴리스 격리, 역할 변경 화면과 404·409 안내. 3언어 × 2테마 × 390×844·1280×900의 12조합. 행별 기록은 [운영자 콘솔 화면 계약](../p3-auth/operator-console.md)에 있다. | 자동 | 모의 API | `web/e2e/operator.spec.ts`의 `mock operator screens` |
| OA | 감사 표 3언어 × 2테마 × 2폭 | 수동 | 모의 API | [#594](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7506312439) |

M1과 M2의 화면별 대응은 커밋되지 않은 로컬 측정 파일의 요청 주소에서 옮겼다. 두 기록의 수치는 링크한 코멘트에 있다. 익명 접근의 307 확인은 `SR-HOST-587-APP-GUARD-04`이며 코멘트에 경로 24개의 목록이 없어 행별로 적지 않았다.

| ID | 경로 | 적용 | 담당 이슈 | 확인 |
|---|---|---|---|---|
| R01 | `/:locale/account` | 본인 로그인. 조직 수와 역할 비적용 | #582, #584, #587 | M1, M2 |
| R02 | `/:locale/audit` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R03 | `/:locale/billing/checkout/fail` | 로그인, 조직 수, 역할 적용 | #582, #584, #585, #587 | M1 |
| R04 | `/:locale/billing/checkout` | 로그인, 조직 수, 역할 적용 | #582, #584, #585, #587 | M1 |
| R05 | `/:locale/billing/checkout/success` | 로그인, 조직 수, 역할 적용 | #582, #584, #585, #587 | M1 일부 |
| R06 | `/:locale/billing` | 로그인, 조직 수, 역할 적용 | #582, #584, #585, #587 | M1, M2, BL, RO2 |
| R07 | `/:locale/dashboard/analytics` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R08 | `/:locale/dashboard/integrations/jfrog` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1 일부, M2 |
| R09 | `/:locale/dashboard/integrations/snippets` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R10 | `/:locale/dashboard/mirrors` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1 일부, M2 |
| R11 | `/:locale/dashboard/new` | 로그인. 조직 0개에서도 적용 | #582, #584, #587 | M1, M2 |
| R12 | `/:locale/dashboard/notifications` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R13 | `/:locale/dashboard/packages/[scope]/[name]` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R14 | `/:locale/dashboard/packages` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2, RO2 |
| R15 | `/:locale/dashboard` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2, RO1 |
| R16 | `/:locale/dashboard/security` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R17 | `/:locale/dashboard/signing/certificates/[id]` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R18 | `/:locale/dashboard/signing/certificates` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R19 | `/:locale/dashboard/signing` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R20 | `/:locale/dashboard/signing/releases/[org]/[scope]/[name]` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1 일부, M2 |
| R21 | `/:locale/dashboard/signing/trust-roots` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R22 | `/:locale/dashboard/webhooks` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R23 | `/:locale/scopes` | 로그인, 조직 수, 역할 적용 | #584, #586, #587 | M1, M2 |
| R24 | `/:locale/settings` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R25 | `/:locale/sso` | 로그인, 조직 수, 역할 적용 | #582, #584, #587 | M1, M2 |
| R26 | `/:locale/team` | 로그인, 조직 수, 역할 적용 | #584, #586, #587 | M1, M2 |
| R27 | `/:locale/tokens` | 로그인, 조직 수, 역할 적용 | #584, #586, #587 | M1, M2 |
| R28 | `/:locale/forgot-password` | 계정 흐름. 조직 수와 역할 비적용 | #582, #583, #587 | AU, M1 |
| R29 | `/:locale/invite` | 계정 흐름. 조직 수와 역할 비적용 | #582, #583, #587 | M1 |
| R30 | `/:locale/login` | 계정 흐름. 조직 수와 역할 비적용 | #582, #583, #587 | AU, M1, M2 |
| R31 | `/:locale/onboarding` | 로그인 필요. 조직 역할 비적용 | #582, #583, #587 | M1 |
| R32 | `/:locale/reset-password` | 계정 흐름. 조직 수와 역할 비적용 | #582, #583, #587 | M1 |
| R33 | `/:locale/signup` | 계정 흐름. 조직 수와 역할 비적용 | #582, #583, #587 | AU, M1, M2 |
| R34 | `/:locale/verify-email` | 계정 흐름. 조직 수와 역할 비적용 | #582, #583, #587 | M1 |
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
| R50 | `/:locale/packages/[scope]/[name]/[version]` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | LS, M1 일부 |
| R51 | `/:locale/packages/[scope]/[name]` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | LS, M1 |
| R52 | `/:locale/packages` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P02, LS, M1, M2 |
| R53 | `/:locale` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P02, M1, M2 |
| R54 | `/:locale/pricing` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P05, M1, M2 |
| R55 | `/:locale/product` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P05, M1, M2 |
| R56 | `/:locale/status/incidents/[id]` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | M1 일부 |
| R57 | `/:locale/status` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P05, M1 일부 |
| R58 | `/:locale/trust` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P04, M1 |
| R59 | `/:locale/use-cases` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P05, M1, M2 |
| R60 | `/:locale/sponsor` | 익명 공개. 조직 수와 역할 비적용 | #582, #587 | P05, M1 |
| R61 | `/:locale/dashboard/packages/new` | 로그인, 조직 수, 역할 적용 | #586, #587 | M1, M2 |
| R62 | `/:locale/operator-invitation` | 운영자 로그인 전 화면. 고객 조직 수와 역할은 비적용 | #591, #592, #594, #587 | OP |
| R63 | `/:locale/operator-login` | 운영자 로그인 전 화면. 고객 조직 수와 역할은 비적용 | #591, #594, #587 | OP |
| R64 | `/:locale/operator-recovery` | 운영자 로그인 전 화면. 고객 조직 수와 역할은 비적용 | #592, #594, #587 | OP |
| R65 | `/:locale/operator` | 운영자 역할. 고객 조직 수와 역할은 비적용 | #593, #594, #595, #587 | OP, OS, OA |

운영에서 로그인한 뒤의 화면과 운영자 호스트의 화면은 모두 미확인이다.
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

인증, 권한, 과금, 보안, 접근성, 데이터 손실의 새 회귀를 후속 이슈로 분류했다고 해서 원래 항목을 완료로 처리하지 않는다.
