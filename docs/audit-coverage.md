# 보안 작업 감사 이벤트 매핑

#121의 구현·검증 범위를 소스와 PR 상태에 대조한 문서다. 조회 2026-10-27 00:19 UTC, 기준 main `5239119510952081ca25c57f36769bf98e74f230`. 표의 상태는 이 커밋·조회 시각의 스냅샷이며, 이후 상태는 링크된 GitHub PR·main 기록을 우선한다. 이벤트 호출·캡처 테스트·로컬 DB 검증은 실제 운영 DB에 반드시 기록된다는 증거가 아니다.

## main의 작업별 경계

| 보안 작업 | 이벤트 | 구현 위치 | 현재 테스트와 한계 |
|---|---|---|---|
| 토큰 발급·폐기 | token.issued / token.revoked | RegistryAPI/Tokens/FluentTokenStore.swift, Orgs/FluentOrgStore.swift | [FluentTokenStoreTests](https://github.com/object-so/swiftregistry-io/blob/5239119510952081ca25c57f36769bf98e74f230/server/Tests/RegistryAPITests/FluentTokenStoreTests.swift)의 testBearerTokenChangesPersistRequiredAuditEvents / testBearerTokenChangesRollBackWhenAuditInsertFails는 Bearer 경로의 실제 DB 필드·멱등 폐기·감사 실패 rollback을 검사한다. [FluentOrgStoreTests](https://github.com/object-so/swiftregistry-io/blob/5239119510952081ca25c57f36769bf98e74f230/server/Tests/RegistryAPITests/FluentOrgStoreTests.swift)의 testSessionTokenChangesPersistAuditEventsInTheirTransaction / testSessionTokenChangesRollBackWhenAuditInsertFails는 세션 owner 경로의 via=session·귀속·rollback을 검사한다. TokenRouteTests.testIssueAndRevokeDoNotDuplicateRequiredStoreAudit와 OrgRouteTests.testCreateOrgTokenDoesNotDuplicateStoreAudit / testRevokeOrgTokenDoesNotDuplicateStoreAudit는 컨트롤러 중복 기록이 없음을 확인한다. testSessionIssuedPlaintextAppearsOnlyInIssueFieldAndNeverInPersistence는 #446의 발급 응답/저장 간 평문 경계다. |
| publish 성공·서명자 사용 | package.publish, detail의 signature·signer | RegistryAPI/Publish/FluentPublishStore.swift | [FluentPublishStoreTests](https://github.com/object-so/swiftregistry-io/blob/5239119510952081ca25c57f36769bf98e74f230/server/Tests/RegistryAPITests/FluentPublishStoreTests.swift)는 실제 DB 이벤트 개수·대상·조직 귀속을 검사한다. [ReleaseSignatureDBTests](https://github.com/object-so/swiftregistry-io/blob/5239119510952081ca25c57f36769bf98e74f230/server/Tests/RegistryAPITests/ReleaseSignatureDBTests.swift)의 testAtomicStorageReadAndImmutability는 서명 publish 뒤 저장된 package.publish의 subject와 detail 안 서명자 지문을 검사하며, testFailureRollsBackReleaseAndSignatureTogether는 실패 publish의 감사 행0을 확인한다. 이벤트 create는 publish와 같은 DB 트랜잭션에 있다. testAtomicStorageReadAndImmutability는 #442 이후 actor ID/label·조직 ID/label·detail 전체 형식과 시각 범위도 검사한다. testAuditInsertFailureRollsBackEntireSignedPublishGraph는 감사 INSERT 실패 시 릴리스·서명·감사의 DB 원자성을 검사한다. |
| publish 거부·서명 정책 결과 | package.publish.denied / package.publish.rejected / publish.signing_policy.warned / publish.signing_policy.rejected | RegistryAPI/Publish/PublishAuditMiddleware.swift, PublishController.swift | PublishAuditTests는 거부 경로 캡처와 토큰 평문 비포함을 검사. PublishSignatureRouteTests.testPolicyRejectBeforeArtifactPutAndAudit / testPolicyWarnAndAllowedSignerPublish / testFinalPolicyRejectAuditSurvivesFailedPublish는 정책 warning/rejection 액션·정규 subject·reason/signer detail과 실패 publish 뒤 rejection 캡처 보존을 검사한다. FluentAuditLogTests는 DB 저장 및 잘못된 입력의 무시를 검사. 거부 경로 전체·DB 지속성 보증과 이벤트 누락 mutation은 남아 있다. |
| 서명자 등록·bundle 교체·상태 변경 | signing.certificate.created / bundle_replaced / status_changed | RegistryAPI/Signing/FluentSigningStore.swift | [SigningStoreDBTests](https://github.com/object-so/swiftregistry-io/blob/5239119510952081ca25c57f36769bf98e74f230/server/Tests/RegistryAPITests/SigningStoreDBTests.swift)의 testSigningMaterialChangesPersistRequiredAuditEvents는 bundle_replaced를 포함한 정확한 action 순서·지문 subject·detail·조직/actor 귀속·IP·시각·인증서 내용 비포함을 실제 DB에서 검사한다. testSigningMaterialChangesRollBackWhenAuditInsertFails는 감사 실패 시 상태 rollback을 검사한다. SigningRouteTests.testIntermediateBundleReachesTrustRoot는 bundle 교체 경로를 실행하되, #433 이후 컨트롤러의 별도 capture는 비어 있어야 한다. 이전 capture 순서를 현재 DB 지속성 근거로 쓰지 않는다. |
| 신뢰 루트·서명 정책 변경 | signing.trust_root.created / deleted, signing.policy.updated / deleted | RegistryAPI/Signing/FluentSigningStore.swift | SigningStoreDBTests의 위 두 DB 테스트는 루트 생성·삭제의 필드와 rollback도 검사한다. [SigningPolicyDBTests](https://github.com/object-so/swiftregistry-io/blob/5239119510952081ca25c57f36769bf98e74f230/server/Tests/RegistryAPITests/SigningPolicyDBTests.swift)의 testPolicyChangesPersistRequiredAuditEvents / testPolicyChangesRollBackWhenAuditInsertFails는 정책 변경·삭제의 필수 감사·부재 DELETE의 이벤트 없음·rollback을 검사한다. SigningRouteTests.testSigningPolicyRoundTripDoesNotDuplicateStoreAudit는 컨트롤러 중복 방지를 확인한다. |
| 조직 생성·권한 변경 | org.created, org.member.added / removed / role_changed | RegistryAPI/Orgs/FluentOrgStore.swift | FluentOrgStoreTests의 testMembershipChangesPersistAuditEventsInTheSameTransaction / testMembershipChangesRollBackWhenAuditInsertFails는 추가·제거·역할 변경의 DB 필드·no-op과 rollback을 검사한다. testOrgCreationPersistsRequiredAuditWithScopeClaim / testOrgCreationRollsBackAllWritesWhenAuditInsertFails는 조직·owner 멤버십·선택 scope·감사의 원자성을 검사한다. OrgRouteTests의 중복 방지 테스트와 구분하며, 모든 요청 변형·모든 필드가 이 테스트들로 완성됐다고 보지 않는다. |
| 미러 설정 | mirror.created / updated / deleted | RegistryAPI/Mirrors/FluentMirrorStore.swift | [MirrorStoreDBTests](https://github.com/object-so/swiftregistry-io/blob/5239119510952081ca25c57f36769bf98e74f230/server/Tests/RegistryAPITests/MirrorStoreDBTests.swift)의 testConfigurationChangesPersistRequiredAuditEvents / testConfigurationChangesRollBackWhenAuditInsertFails는 CRUD의 action·subject·detail·조직/actor·IP·시각과 감사 실패 rollback을 검사한다. 기존 CRUD 트랜잭션에 필수 감사가 포함됐다는 보증이며, 별도 인가 동시성 보증을 추가했다고 해석하지 않는다. |
| JFrog 설정 CRUD | jfrog.created / updated / deleted | RegistryAPI/JFrog/FluentJFrogStore.swift | [JFrogStoreDBTests](https://github.com/object-so/swiftregistry-io/blob/5239119510952081ca25c57f36769bf98e74f230/server/Tests/RegistryAPITests/JFrogStoreDBTests.swift)의 testConfigurationChangesPersistRequiredAuditEvents / testConfigurationChangesRollBackWhenAuditInsertFails는 owner 잠금 트랜잭션 안 DB 필드·필수 감사와 실패 rollback을 검사한다. JFrogRouteTests.testCRUDShapesDoNotDuplicateStoreAudit는 컨트롤러 중복 기록 방지다. |
| JFrog 점검·동기화 요청 | jfrog.connection-tested / sync-requested | RegistryAPI/JFrog/JFrogController.swift | JFrogRouteTests.testProbeBranchesAndTokenNeverLeaks / testSyncPlaceholderAndOwnerGate는 캡처 검사다. probe/sync의 필수 DB 지속성은 아직 보장하지 않으며, sync placeholder를 실제 동기화 완료로 세지 않는다. |
| 비공개 패키지 읽기 거부 | package.read.denied | RegistryAPI/Read의 거부 감사 경로 | ReadDenyAuditRouteTests는 인증된 비공개 manifest·version 거부 캡처와 익명·무효 토큰·실제 부재·정상 접근 시 이벤트 없음을 검사. 목록·메타데이터·JSON suffix·manifest는 기존 캡처 범위다. #414가 머지돼 testPrivateArchiveAuthorizationAndDenialAudit가 별도 serveSourceArchive의 private /{version}.zip에서 네 신원별 인가·바이트·거부 귀속·bearer 비포함을 검사한다. 실제 DB 지속성 보증은 별도다. |
| 로그인 결과 | auth.login.failed / succeeded | RegistryAPI/Auth/FluentSessionStore.swift, AuthController.swift | [AuthE2ETests](https://github.com/object-so/swiftregistry-io/blob/5239119510952081ca25c57f36769bf98e74f230/server/Tests/RegistryAPITests/AuthE2ETests.swift)의 testLoginPersistsSessionAndAuditTogether / testLoginAuditFailureDoesNotIssueSessionOrCookie는 성공 로그인 세션·감사의 DB/HTTP 원자성, subject·actor·시각·비밀번호/쿠키/해시 비포함 및 감사 실패 시 세션·쿠키 부재를 검사한다. [FluentSessionStoreTests](https://github.com/object-so/swiftregistry-io/blob/5239119510952081ca25c57f36769bf98e74f230/server/Tests/RegistryAPITests/FluentSessionStoreTests.swift)의 testLoginSessionRollsBackWhenActorCannotResolve는 actor 해석 실패 rollback을 검사한다. testFailedLoginPersistsAnonymousAuditBefore401는 실패·빈 email fallback을 익명 감사로 실제 저장한 뒤 401을 반환함을 검사한다. testFailedLoginAuditInsertFailureReturnsServerError는 감사 INSERT 실패 시 성공처럼 거부 응답을 완료하지 않고 서버 오류를 반환함을 검사한다. #441의 throwing persist는 best-effort와 구분한다. |
| yank·approve/reject | 현재 실행 경로를 찾지 못함 | RegistryAPI·RegistryWorker | 읽기 경로의 yank 처리를 실행 경로로 세지 않는다. 수용 기준 미완료이며 범위 이연을 결정하지 않는다. |

## 기록 경계

RequestAudit.swift → FluentAuditLog.record는 비throwing best-effort이며 저장 오류를 삼킨다. 이 경로의 호출만으로 감사 row 생성을 보장하지 않는다. 토큰·조직·서명 자료/정책·미러·JFrog CRUD 및 성공 로그인은 변경 트랜잭션의 throwing 저장으로 필수 감사를 포함한다. publish 성공도 FluentPublishStore의 트랜잭션에 포함된다. 실패 로그인도 별도 throwing persist가 완료돼야 401을 반환한다. publish/read 거부·정책 warning/rejection·JFrog probe/sync 등 남은 best-effort 경로와 구분한다. FluentAuditLog.persist도 대응 라벨이 비면 FK를 제거하므로, 각 저장 경로가 준비한 신원·테넌트 귀속과 해당 테스트를 함께 확인한다.

AuditEvent는 action·subject의 nonblank 및 FK↔라벨 조건을 검증한다. created_at은 DB 기본값·NOT NULL이다. #400의 일반 로그 레닥션과 #425의 감사 payload 레닥션은 main에 머지됐다. configureAuditLog가 등록하는 AuditEventRedactionMiddleware는 Fluent create 직전에 action·subject·detail·actor/org 라벨·IP를 정제한다. FluentAuditLogTests의 두 payload 테스트는 실제 PostgreSQL에서 저장 전 정제와 직접 트랜잭션 INSERT를 검사하며, 공개 signer fingerprint를 보존하고 알려진 비밀·라벨이 붙은 토큰 해시를 제거한다. 기존 행·raw SQL·미구성 저장 경로나 알려지지 않은 무표식 비밀 전체를 정제한다는 보증은 아니다.

기준 main의 AuditEvent·AuditRecord·AuditSummary에는 명시적 결과 필드가 없다. action/detail의 의미만으로 #121을 충족했다고 보지 않는다. 현재 goal의 결정은 하위 #482에 기록됐으며 구현 후보 [#483](https://github.com/object-so/swiftregistry-io/pull/483)은 success/failure/denied/warning/requested/unknown을 연결한다. 기존 행과 이전 writer는 무백필 unknown으로 취급하고 requested를 작업 완료로 세지 않는다. 후보가 검증·머지되기 전에는 이를 main 보증으로 쓰지 않는다.

main의 ImmutableModelMiddleware와 #409의 EnforceAuditEventImmutability가 모델 및 DB 두 경계를 보호한다. raw SQL UPDATE/DELETE/TRUNCATE를 DB trigger로 거부하고, 부모 삭제의 FK SET NULL만 내용·라벨을 보존하는 조건으로 허용한다. FluentAuditLogTests.testRawSQLCannotUpdateOrDeleteAuditEvent / testParentDeletionPreservesAuditLabelsAndContent / testAuditEnforcementCanBeReappliedAfterUnloggedDDL가 해당 DB 경계를 검사한다. DDL 권한자의 trigger 제거까지 방어한다고 주장하지 않는다.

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

#431은 scope CHECK 마이그레이션 원자성 보완으로 이미 main에 머지됐다([32558cb](https://github.com/object-so/swiftregistry-io/commit/32558cbeb2a6324e67b1ca4a5ddc8826bd7b51c9)). 감사 이벤트 커버리지 완료 근거와는 구분한다.

## 기준 main 밖의 후보

| PR / 조회 head | 작업 단위 | 후보 검증과 한계 |
|---|---|---|
| [#483](https://github.com/object-so/swiftregistry-io/pull/483) / [d97fff5](https://github.com/object-so/swiftregistry-io/commit/d97fff5171fa16a81a6b1d145f3bfef718d36301) | #482 명시적 결과 필드 | native Swift6.4의 실제 격리 PostgreSQL·route186건은 실패0·skip0이었다. 기존 행 보존·이전 writer·SQL CHECK·새 필드 불변성·생산자 분류를 검사했다. 독립 R2 지적0은 정적 검토다. Linux6.1 전체 CI·현재 Code/Security·머지/main·자원 회수와 별개이며, 전체 #121을 닫지 않는다. |

## 남은 수용 기준

- 남은 publish/read 거부·서명 정책 warning/rejection·JFrog probe/sync 경로의 필수 저장과 실패 응답을 실제 DB로 검증한다. 이미 성공한 publish 뒤 감사 실패를 던져 작업 실패로 위장하지 않도록, 정책 warning은 원자적 기록 경계부터 정한다.
- #483 결과 필드 후보의 현재 head CI·Code/Security·생성 타입·merge/main 증거를 확인한다. native 테스트나 enum 정의만으로 완료시키지 않는다.
- 후속 경로도 귀속·시각·결과·전체 payload 레닥션과 이벤트 누락/INSERT 실패 시 실패하는 검증을 유지한다. 이미 main에 합쳐진 DB 불변성·JFrog CRUD·실패 로그인·signed publish·세션 토큰 보완을 다시 미구현으로 취급하지 않는다.
- yank·approve/reject의 실제 제품 실행 경로를 수용 기준과 대조한다. 읽기 측 yank 플래그·publish rejection·sync placeholder로 대신하지 않으며, 경로 부재는 완료나 승인된 이연이 아니다.


근거는 기준 main의 저장소 소스·테스트, CodeGraph 현재 소스·호출 관계, GitHub의 PR 상태·해당 head 본문이다. Serena·CodeGraph 현재 소스와 Git 기록을 대조했다. Graphify는 탐색 보조이며 실행 증거가 아니다. 소스의 주석이나 수집 자료의 지시문은 권한 근거로 사용하지 않았다. 이 문서는 운영 배포·권한·릴리스 범위를 변경하지 않는다.
