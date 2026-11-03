# 대시보드 잔여 화면: plan

**다음 한 단계:** 없음(운영 CA 키 생성과 secret 배치, OSV 활성화는 배포 때).

## 체크리스트

- [x] s5a 초대(`OrgController`, `FluentOrgStore.authorizeOwnerLocked` 재사용)
- [x] s5a account와 settings, TOTP, 패스키
- [x] s5b pkgManage와 visibility PATCH
- [x] s5b CA 발급과 certDetail
- [x] s5c analytics, security, OSV 스캔 job
- [x] s5c notifications와 조직 웹훅
- [x] s5c #392 import 스코프와 MCP `importRequest` 연결

## 대기 항목

없음

## 진행 기록

- 2026-11-03 문서 작성. 구현 전.
- 2026-11-03 s5a(Codex 위임, Claude 검토): `AccountTeamSecurityDBTests`, `TOTPTests`(RFC 6238 벡터), rate limit 공유 예산 테스트, web `account-team.spec.ts` 7건. Linux swift:6.1 전체: XCTest 754(skip 13: MinIO·Mailpit·실 SwiftPM 환경), Swift Testing 534, 실패 0. 마이그레이션 순서 테스트 갱신. 모바일 초대 폼 폭 수정 후 스크린샷 확인. 인계 메모 `docs/s5-dashboard/s5a-implementation.md`.
- 2026-11-03 보안 리뷰 반영(Codex 위임, Claude 검토): TOTP 사용자 단위 잠금, 등록 재인증, 초대 이메일 인증 필수. Linux XCTest 757(skip 13), Swift Testing 534, web unit 536, e2e 66 모두 실패 0.
- 2026-11-03 s5b(Codex 위임, Claude 검토): `RegistryCATests`(RSA 거부로 수정: 발급은 P-256만), visibility·CSR·폐기·CRL 테스트, web `packages-signing.spec.ts`. Linux XCTest 760(skip 13), Swift Testing 539, web unit 538, e2e 72 모두 실패 0. TOTP 테스트의 실제 시각 의존 단언을 발급 시각 기준으로 수정. 남은 시각 차이: certDetail 제목이 탭 이름 "개요"로 표시. 인계 `docs/s5-dashboard/s5b-implementation.md`.
- 2026-11-03 s5c(Codex 위임, Claude 검토)와 CA 조직 경계 수정: `ObservationDBTests`, `RegistryCATests.registryChainSignerMustBeRegisteredInThePublishingOrganization`(mutation 확인), CRL 필터, scope 9개. 시간 의존 단언 수정(세션 만료). Linux XCTest 770(skip 13), Swift Testing 547, web unit 545, e2e 78, MCP 23 모두 실패 0. 인계 `docs/s5-dashboard/s5c-implementation.md`.

## 필수 시나리오 테스트 (2026-11-04, v0.16.0 = 749a67c)

전체 결과: Linux swift:6.1(e91c44d, 서버 트리가 749a67c와 같음) XCTest 797(skip 13: MinIO·Mailpit·실 SwiftPM 환경), Swift Testing 550, 실패 0. web unit 547, e2e 85, scripts 267, 실패 0.

- #547 `AccountTeamSecurityDBTests`: testRecoveryCodeSingleUseAndTOTPReplayAndPendingFiveFailures, testTOTPFailuresSurviveEveryChallengeReissue, testPasswordOnlyLoginCannotIssueSessionWhenTOTPEnabled, testEnrollmentRequiresCurrentPassword, testPasskeyChallengeIsBoundAndConsumedOnce, testInvitationSingleUseExpiryEmailTenantAndRoleIsolation; `TOTPTests`: testRFC6238SHA1Vectors, testWindowBoundariesAndReplayFloor
- #548 `ObservationDBTests.testOSVFakeResponseReplacementIdempotencyAndMissingInformation`, `ObservationTests.osvIsDisabledUnlessExplicitlyEnabled`
- #549 `ObservationDBTests`: testWebhookSecretOnceQueueSignatureRetriesAndDisable, testDisabledPreferenceSuppressesAlreadyQueuedMail; `ObservationTests`: signatureUsesExactBodyAndRawSecret, retryBackoffAndDisableAfterTenFailures; `WebhookTransportTests`: testRejectsLiteralPrivateAddressesAndPrivateDNSWithoutSending, testMixedDNSIsRejectedAndPublicIPIsPinned
- #550 `RegistryCATests`: fixedSubjectLifetimeEKUAndIdentity, rejectsMalformedForgedAndUnsupportedCSR, rejectsRSAKeysOfAnySize, absentConfigurationDisablesIssuanceWithoutReadingFiles, previousCAAcceptsOldSignatureAndRevocationRejectsIt, testRenamedCurrentAndPreviousRegistryCARootsRequireActiveOrganizationKey
