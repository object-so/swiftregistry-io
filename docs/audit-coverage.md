# 보안 작업 감사 이벤트 매핑

#121의 구현·검증 범위를 소스와 PR 상태에 대조한 문서다. 조회 2026-10-28 01:51 UTC, 기준 main `0b992418b2be7f012c2b9e035e8d1f5decaa08c7`. 표의 상태는 이 커밋·조회 시각의 스냅샷이며, 이후 상태는 링크된 GitHub PR·main 기록을 우선한다. 이벤트 호출·캡처 테스트·로컬 DB 검증은 실제 운영 DB에 반드시 기록된다는 증거가 아니다.

## main의 작업별 경계

| 보안 작업 | 이벤트 | 구현 위치 | 현재 테스트와 한계 |
|---|---|---|---|
| 토큰 발급·폐기 | token.issued / token.revoked | RegistryAPI/Tokens/FluentTokenStore.swift, Orgs/FluentOrgStore.swift | [FluentTokenStoreTests](https://github.com/object-so/swiftregistry-io/blob/0b992418b2be7f012c2b9e035e8d1f5decaa08c7/server/Tests/RegistryAPITests/FluentTokenStoreTests.swift)의 testBearerTokenChangesPersistRequiredAuditEvents / testBearerTokenChangesRollBackWhenAuditInsertFails는 Bearer 경로의 실제 DB 필드·멱등 폐기·감사 실패 rollback을 검사한다. [FluentOrgStoreTests](https://github.com/object-so/swiftregistry-io/blob/0b992418b2be7f012c2b9e035e8d1f5decaa08c7/server/Tests/RegistryAPITests/FluentOrgStoreTests.swift)의 testSessionTokenChangesPersistAuditEventsInTheirTransaction / testSessionTokenChangesRollBackWhenAuditInsertFails는 세션 owner 경로의 via=session·귀속·rollback을 검사한다. TokenRouteTests.testIssueAndRevokeDoNotDuplicateRequiredStoreAudit와 OrgRouteTests.testCreateOrgTokenDoesNotDuplicateStoreAudit / testRevokeOrgTokenDoesNotDuplicateStoreAudit는 컨트롤러 중복 기록이 없음을 확인한다. testSessionIssuedPlaintextAppearsOnlyInIssueFieldAndNeverInPersistence는 #446의 발급 응답/저장 간 평문 경계다. |
| publish 성공·서명자 사용 | package.publish, detail의 signature·signer | RegistryAPI/Publish/FluentPublishStore.swift | [FluentPublishStoreTests](https://github.com/object-so/swiftregistry-io/blob/0b992418b2be7f012c2b9e035e8d1f5decaa08c7/server/Tests/RegistryAPITests/FluentPublishStoreTests.swift)는 실제 DB 이벤트 개수·대상·조직 귀속을 검사한다. [ReleaseSignatureDBTests](https://github.com/object-so/swiftregistry-io/blob/0b992418b2be7f012c2b9e035e8d1f5decaa08c7/server/Tests/RegistryAPITests/ReleaseSignatureDBTests.swift)의 testAtomicStorageReadAndImmutability는 서명 publish 뒤 저장된 package.publish의 subject와 detail 안 서명자 지문을 검사하며, testFailureRollsBackReleaseAndSignatureTogether는 실패 publish의 감사 행0을 확인한다. 이벤트 create는 publish와 같은 DB 트랜잭션에 있다. testAtomicStorageReadAndImmutability는 #442 이후 actor ID/label·조직 ID/label·detail 전체 형식과 시각 범위도 검사한다. testAuditInsertFailureRollsBackEntireSignedPublishGraph는 감사 INSERT 실패 시 릴리스·서명·감사의 DB 원자성을 검사한다. |
| publish 거부·서명 정책 결과 | package.publish.denied / package.publish.rejected / publish.signing_policy.warned / publish.signing_policy.rejected | RegistryAPI/Publish/PublishAuditMiddleware.swift, FluentPublishStore.swift | 거부·정책 rejection은 RequiredAuditLogging.persist 완료 후 원래 오류를 반환한다. 알려진 actor/tenant 라벨 누락과 저장 실패는 일반500이다. 성공 warning은 publish graph와 같은 DB tx에 저장된다. PublishAuditTests·PublishSignatureRouteTests·SigningPolicyDBTests가 실제 DB·실패 rollback·필드·비밀 부재를 검사한다. 거부 감사 두 행은 별도 저장이므로 두 번째 실패 시 일반 denied 행 하나가 남고 최종응답500이다. 두 행의 원자성을 주장하지 않는다. |
| 서명자 등록·bundle 교체·상태 변경 | signing.certificate.created / bundle_replaced / status_changed | RegistryAPI/Signing/FluentSigningStore.swift | [SigningStoreDBTests](https://github.com/object-so/swiftregistry-io/blob/0b992418b2be7f012c2b9e035e8d1f5decaa08c7/server/Tests/RegistryAPITests/SigningStoreDBTests.swift)의 testSigningMaterialChangesPersistRequiredAuditEvents는 bundle_replaced를 포함한 정확한 action 순서·지문 subject·detail·조직/actor 귀속·IP·시각·인증서 내용 비포함을 실제 DB에서 검사한다. testSigningMaterialChangesRollBackWhenAuditInsertFails는 감사 실패 시 상태 rollback을 검사한다. SigningRouteTests.testIntermediateBundleReachesTrustRoot는 bundle 교체 경로를 실행하되, #433 이후 컨트롤러의 별도 capture는 비어 있어야 한다. 이전 capture 순서를 현재 DB 지속성 근거로 쓰지 않는다. |
| 신뢰 루트·서명 정책 변경 | signing.trust_root.created / deleted, signing.policy.updated / deleted | RegistryAPI/Signing/FluentSigningStore.swift | SigningStoreDBTests의 위 두 DB 테스트는 루트 생성·삭제의 필드와 rollback도 검사한다. [SigningPolicyDBTests](https://github.com/object-so/swiftregistry-io/blob/0b992418b2be7f012c2b9e035e8d1f5decaa08c7/server/Tests/RegistryAPITests/SigningPolicyDBTests.swift)의 testPolicyChangesPersistRequiredAuditEvents / testPolicyChangesRollBackWhenAuditInsertFails는 정책 변경·삭제의 필수 감사·부재 DELETE의 이벤트 없음·rollback을 검사한다. SigningRouteTests.testSigningPolicyRoundTripDoesNotDuplicateStoreAudit는 컨트롤러 중복 방지를 확인한다. |
| 조직 생성·권한 변경 | org.created, org.member.added / removed / role_changed | RegistryAPI/Orgs/FluentOrgStore.swift | FluentOrgStoreTests의 testMembershipChangesPersistAuditEventsInTheSameTransaction / testMembershipChangesRollBackWhenAuditInsertFails는 추가·제거·역할 변경의 DB 필드·no-op과 rollback을 검사한다. testOrgCreationPersistsRequiredAuditWithScopeClaim / testOrgCreationRollsBackAllWritesWhenAuditInsertFails는 조직·owner 멤버십·선택 scope·감사의 원자성을 검사한다. OrgRouteTests의 중복 방지 테스트와 구분하며, 모든 요청 변형·모든 필드가 이 테스트들로 완성됐다고 보지 않는다. |
| 미러 설정 | mirror.created / updated / deleted | RegistryAPI/Mirrors/FluentMirrorStore.swift | [MirrorStoreDBTests](https://github.com/object-so/swiftregistry-io/blob/0b992418b2be7f012c2b9e035e8d1f5decaa08c7/server/Tests/RegistryAPITests/MirrorStoreDBTests.swift)의 testConfigurationChangesPersistRequiredAuditEvents / testConfigurationChangesRollBackWhenAuditInsertFails는 CRUD의 action·subject·detail·조직/actor·IP·시각과 감사 실패 rollback을 검사한다. 기존 CRUD 트랜잭션에 필수 감사가 포함됐다는 보증이며, 별도 인가 동시성 보증을 추가했다고 해석하지 않는다. |
| JFrog 설정 CRUD | jfrog.created / updated / deleted | RegistryAPI/JFrog/FluentJFrogStore.swift | [JFrogStoreDBTests](https://github.com/object-so/swiftregistry-io/blob/0b992418b2be7f012c2b9e035e8d1f5decaa08c7/server/Tests/RegistryAPITests/JFrogStoreDBTests.swift)의 testConfigurationChangesPersistRequiredAuditEvents / testConfigurationChangesRollBackWhenAuditInsertFails는 owner 잠금 트랜잭션 안 DB 필드·필수 감사와 실패 rollback을 검사한다. JFrogRouteTests.testCRUDShapesDoNotDuplicateStoreAudit는 컨트롤러 중복 기록 방지다. |
| JFrog 점검·동기화 요청 | jfrog.connection-tested / sync-requested | RegistryAPI/JFrog/JFrogController.swift | JFrogRouteTests가 Required.persist와 실제 DB 귀속·저장 실패·라벨/비밀 경계를 검사한다. probe는 저장보다 먼저 실행될 수 있어 감사 실패가 읽기 점검을 되돌리지 않는다. sync-requested는 요청 상태이며 실제 동기화 완료가 아니다. |
| 비공개 패키지 읽기 거부 | package.read.denied | RegistryAPI/Read/ReadDenyAudit.swift | ReadDenyAuditRouteTests가 목록·metadata·JSON suffix·archive·manifest의 필수 DB 저장과 nil/빈/공백 actor/tenant 라벨·owner 조회/저장 오류의 일반500을 검사한다. 유효 서비스 principal의 라벨/조직 귀속은 유지한다. 익명·무효 토큰·실제 부재·정상 접근은 deny 이벤트가 없다. |
| 로그인 결과 | auth.login.failed / succeeded | RegistryAPI/Auth/FluentSessionStore.swift, AuthController.swift | [AuthE2ETests](https://github.com/object-so/swiftregistry-io/blob/0b992418b2be7f012c2b9e035e8d1f5decaa08c7/server/Tests/RegistryAPITests/AuthE2ETests.swift)의 testLoginPersistsSessionAndAuditTogether / testLoginAuditFailureDoesNotIssueSessionOrCookie는 성공 로그인 세션·감사의 DB/HTTP 원자성, subject·actor·시각·비밀번호/쿠키/해시 비포함 및 감사 실패 시 세션·쿠키 부재를 검사한다. [FluentSessionStoreTests](https://github.com/object-so/swiftregistry-io/blob/0b992418b2be7f012c2b9e035e8d1f5decaa08c7/server/Tests/RegistryAPITests/FluentSessionStoreTests.swift)의 testLoginSessionRollsBackWhenActorCannotResolve는 actor 해석 실패 rollback을 검사한다. testFailedLoginPersistsAnonymousAuditBefore401는 실패·빈 email fallback을 익명 감사로 실제 저장한 뒤 401을 반환함을 검사한다. testFailedLoginAuditInsertFailureReturnsServerError는 감사 INSERT 실패 시 성공처럼 거부 응답을 완료하지 않고 서버 오류를 반환함을 검사한다. #441의 throwing persist는 best-effort와 구분한다. |
| yank/unyank | package.release.yanked / package.release.unyanked | RegistryAPI/Releases/ReleaseLifecycleController.swift, FluentReleaseLifecycleStore.swift | 조직 owner 전용 GET/PATCH 관리 경로. 상태와 필수 감사를 같은 DB 트랜잭션에 저장하며 같은 상태는 no-op. ReleaseLifecycleDBTests의 실제 PostgreSQL·HTTP 검증은 멱등·조직 격리·인가 전 입력 비노출·CSRF·감사 실패 rollback을 검사한다. 실제 PG owner 잠금 대기와 강등 후 거부, DB artifact 메타데이터·메모리 객체 저장소의 HTTP200→410→200/바이트 보존을 검사했다. testYankHTTPLogsResponsesAndCompleteAuditRowsDoNotDiscloseSecrets는 실제 owner HTTP의 로그·응답·전체 감사 행에서 알려진 비밀이 없음을 검사한다. Linux 실행 근거는 아래에 연결하며 실제 운영 S3와는 구분한다. |
| 서명자 등록 요청·approve/reject | signing.certificate_request.created / approved / rejected | RegistryAPI/Signing/SigningController.swift, FluentSigningStore.swift | owner 전용 HTTP 경로로 blocked 인증서+pending 요청과 감사, 결정/키 상태/시각과 감사를 원자 저장한다. SigningStoreDBTests는 owner/tenant·신뢰/crypto·revoked·동일키 sibling 우회·멱등·저장 실패 rollback·CSRF/본문 검증을 검사한다. pending 키의 일반 active PATCH는409이다. testApprovalHTTPLogsResponsesAndCompleteAuditRowsDoNotDiscloseSecrets는 실제 owner HTTP의 로그·응답·전체 감사 행에서 알려진 비밀이 없음을 검사한다. 기존 owner 직접 관리 경로를 모두 강제하는 전역 승인 정책은 아니다. |
| 미참조 아티팩트 GC 삭제 | artifact.gc.delete.requested / artifact.gc.delete.succeeded | RegistryCore/Storage/ArtifactStorageClaims.swift, RegistryWorker/ArtifactGarbageCollector.swift | DELETE 전 필수 intent를 저장하고 확정 삭제 후 success receipt·claim 해제를 같은 DB tx에 기록한다. ArtifactGarbageCollectorTests의 testDeletionPersistsRequiredAuditIntentAndReceipt / testAuditIntentFailurePreventsDeletionAndReleasesUnsentClaim / testAuditReceiptFailureRetainsClaimAfterConfirmedDeletion과 ArtifactStorageClaimDBTests.testDeletionReceiptRequiresMatchingDurableIntentWithoutRawVersion은 실제 PG 필드·상관관계·사전 실패 DELETE0·사후 실패 fence 보존·version hash 결속을 검사한다. 기존 불확실 DELETE·취소·publisher fence·페이지/버전·noRetry 회귀를 유지한다. worker service principal과 global namespace를 사용하며 사람·조직 UUID를 만들지 않는다. raw version은 저장하지 않고 SHA-256으로 결속한다. intent만 남는 실패를 성공으로 숨기지 않으며 S3와 DB의 원자 커밋은 보장하지 않는다. |

## 기록 경계

RequestAudit.swift → FluentAuditLog.record는 비throwing best-effort다. 보안 민감 변경은 도메인 tx의 throwing 감사, 인증된 read/publish 거부·JFrog 요청은 Required.persist를 사용한다. 실패 로그인도 persist 후401을 반환한다. publish 성공/warning과 signer 요청/결정은 상태와 감사가 함께 커밋된다. FluentAuditLog.persist는 빈 대응 라벨의 FK를 제거하므로 인증된 거부 경로는 저장 전에 actor/tenant 라벨을 검증한다. 거부 감사 두 행의 원자성과 probe read의 rollback은 보장하지 않는다.

AuditEvent는 action·subject의 nonblank 및 FK↔라벨 조건을 검증한다. created_at은 DB 기본값·NOT NULL이다. #400의 일반 로그 레닥션과 #425의 감사 payload 레닥션은 main에 머지됐다. configureAuditLog가 등록하는 AuditEventRedactionMiddleware는 Fluent create 직전에 action·subject·detail·actor/org 라벨·IP를 정제한다. FluentAuditLogTests의 두 payload 테스트는 실제 PostgreSQL에서 저장 전 정제와 직접 트랜잭션 INSERT를 검사하며, 공개 signer fingerprint를 보존하고 알려진 비밀·라벨이 붙은 토큰 해시를 제거한다. 기존 행·raw SQL·미구성 저장 경로나 알려지지 않은 무표식 비밀 전체를 정제한다는 보증은 아니다.

기준 main의 AuditEvent·AuditRecord·AuditSummary와 OpenAPI·생성 타입에는 #483에서 추가한 명시적 결과 필드가 있다. 허용값은 success/failure/denied/warning/requested/unknown이다. additive nullable 저장 컬럼과 legacy unknown 투영은 기존 append-only 행을 UPDATE하지 않으며 이전 writer의 컬럼 생략 쓰기도 unknown으로 읽는다. requested는 접수만 뜻하고 실제 동기화 완료가 아니다. 이는 #483의 결과 필드 범위이며, 이후 추가한 필수 저장 경계는 위 표와 구분한다.

[#483 CI40431085274](https://github.com/object-so/swiftregistry-io/actions/runs/40431085274)는 최종 head c6ba4ab759813bf54213f897c3be81a02797c9a2에서 XCTest533·SwiftTesting501·웹204·Playwright13을 실제 실행해 성공했다. 최종 Code/Security·독립 R4 지적은 각각0건이다. 실제 머지 트리는 검증 head와 같고, [main push CI40439891434](https://github.com/object-so/swiftregistry-io/actions/runs/40439891434)도 success다. native Swift6.4/격리 PostgreSQL·route186건은 별도 보조 증거이며 Linux6.1 검증으로 대체하지 않았다. 초기 d97fff5 CI는 마이그레이션 개수 기대값 누락으로 실패했고 수정 후 새 head에서 검증했다. 실행 소유 DB 컨테이너·볼륨·새 이미지와 native 임시 디렉터리는 삭제·부재 확인했다. 이 결과는 운영 배포나 부모 #121 전체 완료의 증거가 아니다.

main의 ImmutableModelMiddleware와 #409의 EnforceAuditEventImmutability가 모델 및 DB 두 경계를 보호한다. raw SQL UPDATE/DELETE/TRUNCATE를 DB trigger로 거부하고, 부모 삭제의 FK SET NULL만 내용·라벨을 보존하는 조건으로 허용한다. FluentAuditLogTests.testRawSQLCannotUpdateOrDeleteAuditEvent / testParentDeletionPreservesAuditLabelsAndContent / testAuditEnforcementCanBeReappliedAfterUnloggedDDL가 해당 DB 경계를 검사한다. DDL 권한자의 trigger 제거까지 방어한다고 주장하지 않는다.


## 최신 코드 수용 근거

[#497 CI40597662153](https://github.com/object-so/swiftregistry-io/actions/runs/40597662153)는
head `8afe63b9c95fd81ac484a3eed847f716beb666c9`에서 XCTest622·SwiftTesting504, 실패·skip0을 실제 실행했다.
위 GC 감사 네 회귀와 yank/approval HTTP 비밀 경계 두 회귀도 이름으로 대조했다. 이 문서의 named test는
같은 완료 로그와 대조하며, 테스트 이름의 존재만으로 통과를 판정하지 않는다.
소스 의존성 Swift41/web263/MCP95 및 server Ubuntu117 OS 패키지의 HIGH/CRITICAL은0이다.
server 서비스·workspace와 image build/scan/runtime/cache/workspace 회수는 모두 성공했다.
현재 head의 Code/Security·독립 GC R7은 각각 actionable0이고 ci-success도 성공했다.
실제 merge `0b992418b2be7f012c2b9e035e8d1f5decaa08c7`의 tree는 검증 head와 같고,
parents는 예상 base `caa1e0f`·head `8afe63b`임을 확인한 뒤
완료한 GC 로컬·원격 브랜치를 삭제·부재 확인했다. 이전 d1fdcdf 실행의622+504는 별도 이전 증거이며,
취소된 그 전체 run이나 미실행 image scan을 성공으로 합산하지 않았다.

이 결과는 코드·격리 서비스의 검증이다. 실제 운영 감사 지속성·주기 GC·외부 writer drain/fence·배포·복구는
별도 기준이며 이 문서 갱신으로 완료되지 않는다.

## main 통합 이력

아래 변경은 기준 main의 조상인 실제 머지 커밋으로 확인했다. 작업별 테스트·한계는 첫 표를 따른다.

| PR | 머지 커밋 | 범위 |
|---|---|---|
| [#426](https://github.com/object-so/swiftregistry-io/pull/426) | [cb28f29](https://github.com/object-so/swiftregistry-io/commit/cb28f296cb9ab60cf4a4d61af39d7a8ad1fb1a94) | 멤버십 추가·제거·역할 변경 |
| [#427](https://github.com/object-so/swiftregistry-io/pull/427) | [b6060ad](https://github.com/object-so/swiftregistry-io/commit/b6060ad118e0898df5603147720586ca28f7c6d5) | 세션 owner 토큰 발급·폐기 |
| [#428](https://github.com/object-so/swiftregistry-io/pull/428) | [80c393d](https://github.com/object-so/swiftregistry-io/commit/80c393dc43429c0780af4b25247b234e09c1de3e) | Bearer 토큰 발급·폐기 |
| [#430](https://github.com/object-so/swiftregistry-io/pull/430) | [6bd07fe](https://github.com/object-so/swiftregistry-io/commit/6bd07fe82741856e5d9f8e4f95a0a7ebde2fa52c) | 조직 생성 |
| [#432](https://github.com/object-so/swiftregistry-io/pull/432) | [1fced75](https://github.com/object-so/swiftregistry-io/commit/1fced75d964ec99c77e2efaaebeeb30d7c32d5db) | 서명 정책 생성·교체·삭제 |
| [#433](https://github.com/object-so/swiftregistry-io/pull/433) | [bc98f57](https://github.com/object-so/swiftregistry-io/commit/bc98f571e7fda45f789c6372ce42310684ce269b) | 인증서·bundle·상태·신뢰 루트 변경 |
| [#435](https://github.com/object-so/swiftregistry-io/pull/435) | [9eb74d5](https://github.com/object-so/swiftregistry-io/commit/9eb74d5253463844469c1e9b694aadb4595d1edd) | 미러 설정 CRUD |
| [#436](https://github.com/object-so/swiftregistry-io/pull/436) | [2c75dd5](https://github.com/object-so/swiftregistry-io/commit/2c75dd5b05a168c91f1da98777bd2f1751c68600) | 성공 로그인 세션·감사 |
| [#409](https://github.com/object-so/swiftregistry-io/pull/409) | [7b7c5aa](https://github.com/object-so/swiftregistry-io/commit/7b7c5aad40770858114b9c1f3f34758fd5d81706) | DB append-only 강제와 부모 삭제 보존 |
| [#434](https://github.com/object-so/swiftregistry-io/pull/434) | [da95e8a](https://github.com/object-so/swiftregistry-io/commit/da95e8ab72b1c28289838677acc8fd0cbc4a7cd5) | JFrog 설정 CRUD 필수 감사·rollback |
| [#414](https://github.com/object-so/swiftregistry-io/pull/414) | [64fa1a4](https://github.com/object-so/swiftregistry-io/commit/64fa1a4d63d168e5f4ab7fb888cfd0db2b467a0e) | 비공개 ZIP 거부 캡처 |
| [#441](https://github.com/object-so/swiftregistry-io/pull/441) | [0a5dc2e](https://github.com/object-so/swiftregistry-io/commit/0a5dc2ec79be51493f6c13db14eb7b6e815bb5ef) | 실패 로그인 필수 저장·DB 실패 응답 |
| [#442](https://github.com/object-so/swiftregistry-io/pull/442) | [8f0f816](https://github.com/object-so/swiftregistry-io/commit/8f0f8165c00954540d561ddb2a831ab302be5f1e) | 서명 publish 감사 필드·원자성 |
| [#446](https://github.com/object-so/swiftregistry-io/pull/446) | [abecaf9](https://github.com/object-so/swiftregistry-io/commit/abecaf9da9440044a881f08bab09242f6b6d42de) | 세션 토큰 발급 평문의 응답/저장 경계 |
| [#483](https://github.com/object-so/swiftregistry-io/pull/483) | [868f527](https://github.com/object-so/swiftregistry-io/commit/868f527da6c1f0b195a1a6540ae8610d7aa2c95c) | 명시적 결과·legacy unknown·계약 및 생산자 분류 |
| [#491](https://github.com/object-so/swiftregistry-io/pull/491) | [0cdeede](https://github.com/object-so/swiftregistry-io/commit/0cdeedeaf1a0d163b8e7cf52b0bd628ffda16f09) | publish/read 거부·정책·JFrog 요청의 필수 감사 경계 |
| [#494](https://github.com/object-so/swiftregistry-io/pull/494) | [667a028](https://github.com/object-so/swiftregistry-io/commit/667a028ae7e918a24365a4c167d963194189ce39) | yank/unyank 감사·artifact 보존·owner 동시성 |
| [#438](https://github.com/object-so/swiftregistry-io/pull/438) | [3538268](https://github.com/object-so/swiftregistry-io/commit/3538268d09d9283e8ce00b19757030c264b7a772) | GC 기반과 yank/approval HTTP 비밀 경계 |
| [#497](https://github.com/object-so/swiftregistry-io/pull/497) | [0b99241](https://github.com/object-so/swiftregistry-io/commit/0b992418b2be7f012c2b9e035e8d1f5decaa08c7) | GC 필수 intent·receipt·실패 fence |

#431은 scope CHECK 마이그레이션 원자성 보완으로 이미 main에 머지됐다([32558cb](https://github.com/object-so/swiftregistry-io/commit/32558cbeb2a6324e67b1ca4a5ddc8826bd7b51c9)). 감사 이벤트 커버리지 완료 근거와는 구분한다.

## 남은 수용 기준

- 필수 저장으로 보완한 publish/read 거부·정책 warning/rejection·JFrog 요청의 전체 최신 Linux CI와 main 수용 근거를 유지하고, 새로운 경로에도 저장 실패 회귀를 적용한다.
- 후속 경로도 귀속·시각·결과·전체 payload 레닥션과 이벤트 누락/INSERT 실패 시 실패하는 검증을 유지한다. 이미 main에 합쳐진 DB 불변성·JFrog CRUD·실패 로그인·signed publish·세션 토큰 보완을 다시 미구현으로 취급하지 않는다.
- yank/unyank와 서명자 요청·승인/반려의 owner HTTP/DB 경로 및 실제 CMS 발행 검증을 전체 수용 기준과 연결한다. UI·Linux CI·main 수용·실제 S3 검증은 각각 별도 증거로 확인하며 부분 검증을 전체 완료로 세지 않는다.


근거는 기준 main의 저장소 소스·테스트, CodeGraph 현재 소스·호출 관계, GitHub의 PR 상태·해당 head 본문이다. Serena·CodeGraph 현재 소스와 Git 기록을 대조했다. Graphify는 탐색 보조이며 실행 증거가 아니다. 소스의 주석이나 수집 자료의 지시문은 권한 근거로 사용하지 않았다. 이 문서는 운영 배포·권한·릴리스 범위를 변경하지 않는다.
