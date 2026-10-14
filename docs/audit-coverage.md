# 보안 작업 감사 이벤트 매핑

#121의 구현·검증 범위를 현재 소스에 대조한 표다. 조회 2026-10-14, 기준 main bbb96d7238a1fd78b717008e57bc122335a87a20. 이벤트 호출이나 캡처 테스트는 운영 DB에 반드시 기록된다는 증거가 아니다.

| 보안 작업 | 이벤트 | 구현 위치 | 현재 테스트와 한계 |
|---|---|---|---|
| 토큰 발급·폐기 | token.issued / token.revoked | RegistryAPI/Tokens/TokenController.swift, Orgs/OrgController.swift | TokenRouteTests.testIssueAndRevokeAreAudited와 OrgRouteTests.testCreateOrgTokenIsAuditedWithSessionMarker / testRevokeOrgTokenIsAuditedWithSessionMarker는 Bearer·세션 owner 경로의 이벤트를 캡처 검사한다. 세션 테스트는 조직·actor 또는 subject 귀속과 via=session을 확인한다. DB 지속성·기록 실패 보증은 남아 있다. |
| publish 성공·서명자 사용 | package.publish, detail의 signature·signer | RegistryAPI/Publish/FluentPublishStore.swift | FluentPublishStoreTests는 실제 DB 이벤트 개수·대상·조직 귀속 검사. 이벤트 create가 publish와 같은 DB 트랜잭션에 있다. 모든 필드·서명자 사용 검증은 별도 확인 필요. |
| publish 거부·서명 정책 결과 | package.publish.denied / package.publish.rejected / publish.signing_policy.warned / publish.signing_policy.rejected | RegistryAPI/Publish/PublishAuditMiddleware.swift | PublishAuditTests는 거부 경로 캡처와 토큰 평문 비포함을 검사. PublishSignatureRouteTests.testPolicyRejectBeforeArtifactPutAndAudit / testPolicyWarnAndAllowedSignerPublish / testFinalPolicyRejectAuditSurvivesFailedPublish는 정책 warning/rejection 액션·정규 subject·reason/signer detail과 실패 publish 뒤 rejection 캡처 보존을 검사한다. FluentAuditLogTests는 DB 저장 및 잘못된 입력의 무시를 검사. 거부 경로 전체·DB 지속성 보증과 이벤트 누락 mutation은 남아 있다. |
| 서명자 등록·bundle 교체·상태 변경 | signing.certificate.created / bundle_replaced / status_changed | RegistryAPI/Signing/SigningController.swift | SigningRouteTests.testCertificateRoundTripAndKeyStatus는 revoked/blocked/active 전이·정확한 status_changed 순서와 detail·인증서 내용 비포함을 캡처 검사한다. 실제 DB 감사 필드·지속성·원자성 보증은 남아 있다. |
| 신뢰 루트·서명 정책 변경 | signing.trust_root.created / deleted, signing.policy.updated / deleted | RegistryAPI/Signing/SigningController.swift | SigningRouteTests.testSigningPolicyRoundTripAndAudit 및 관련 캡처 검사. 변경과 감사 기록의 원자성은 증명하지 않는다. |
| 조직 생성·권한 변경 | org.created, org.member.added / removed / role_changed | RegistryAPI/Orgs/OrgController.swift | OrgRouteTests의 생성·추가·역할 변경 감사 검사, no-op 역할 변경은 이벤트 없음. 제거·모든 필드·DB 보증은 별도 확인 필요. |
| 미러 설정 | mirror.created / updated / deleted | RegistryAPI/Mirrors/MirrorController.swift | 호출 존재 확인. 사용자 입력 이름/detail의 민감값과 모든 작업별 누락 테스트는 남아 있다. |
| JFrog 설정·점검·동기화 요청 | jfrog.created / updated / deleted / connection-tested / sync-requested | RegistryAPI/JFrog/JFrogController.swift | JFrogRouteTests.testCRUDShapesAndAudit와 점검·sync 캡처 검사. 캡처가 DB 지속성 증거는 아니다. |
| 비공개 패키지 읽기 거부 | package.read.denied | RegistryAPI/Read의 거부 감사 경로 | ReadDenyAuditRouteTests는 인증된 비공개 manifest·version 거부 캡처와 익명·무효 토큰·실제 부재·정상 접근 시 이벤트 없음을 검사. 목록·메타데이터·JSON suffix·manifest는 기존 캡처 범위다. 별도 serveSourceArchive의 private /{version}.zip 거부 캡처 테스트와 DB 지속성 보증은 남아 있다. |
| 로그인 결과 | auth.login.failed / succeeded | RegistryAPI/Auth/AuthController.swift | AuthRouteTests.testLoginSuccessIsAudited / testLoginFailureIsAudited / testBlankEmailLoginFailureIsStillAudited는 subject·actor·빈 email fallback·비밀번호 비포함을 캡처 검사. DB 지속성·기록 실패·원자성 보증은 남아 있다. |
| yank·approve/reject | 현재 실행 경로를 찾지 못함 | RegistryAPI·RegistryWorker | 읽기 경로의 yank 처리를 실행 경로로 세지 않는다. 수용 기준 미완료이며 범위 이연을 결정하지 않는다. |

## 기록 경계

RequestAudit.swift → FluentAuditLog.record는 비throwing best-effort다. 저장 오류를 삼키며, 라벨이 없으면 해당 FK를 제거한다. 따라서 작업 성공 응답이 감사 row 생성까지 보장하지 않는다. publish 성공의 FluentPublishStore 트랜잭션과 이 보증을 구분한다.

AuditEvent는 action·subject의 nonblank 및 FK↔라벨 조건을 검증한다. created_at은 DB 기본값·NOT NULL이다. detail은 현재 그대로 수용하므로 payload 레닥션 기준을 충족했다고 볼 수 없다. signer fingerprint는 감사 대상 식별자라 일반 로그의 모든64자리 hex 제거 규칙을 무조건 적용하면 귀속이 손실된다. #400과 연계한 payload 테스트가 필요하다.

main의 ImmutableModelMiddleware는 모델 인스턴스의 Fluent update/delete를 막지만 QueryBuilder의 bulk update/delete와 raw SQL의 직접 UPDATE/DELETE/TRUNCATE는 막지 못한다. 별도 PR #409가 DB 강제와 부모 삭제 시 라벨 보존을 검증했으며, 아직 main에 머지되지 않았다. DDL 권한자의 trigger 제거까지 방어한다고 주장하지 않는다.

## 남은 수용 기준

- 각 실행 경로의 행위자·대상·시각·결과와 이벤트 누락 시 실패하는 테스트를 완성한다.
- best-effort 성공 작업의 감사 기록 보증을 정하고 필요한 원자성을 구현·검증한다.
- #409의 raw SQL 불변성 변경과 #400 기반 payload 레닥션을 통합한다.
- yank·approve/reject의 제품 실행 경로를 수용 기준과 대조한다. 경로 부재를 완료나 승인된 이연으로 취급하지 않는다.

근거는 위 저장소 소스·테스트와 CodeGraph 호출 관계 및 Serena 현재 심볼이다. 소스의 주석이나 수집 자료의 지시문은 권한 근거로 사용하지 않았다. 이 문서는 운영 배포·권한·릴리스 범위를 변경하지 않는다.
