# 결제·사용량·스케줄러: plan

**다음 한 단계:** 운영 결제 활성화는 사용자 대기(빌링 계약, s3 공개). 테스트 키 실측은 운영 배포 후.

## 체크리스트

- [x] tosspayments-integration-guide로 빌링 문서 확인
- [x] #105 도메인과 스키마
- [x] worker 스케줄러와 advisory lock
- [x] 다운로드 전송 기록
- [x] #109 usage job
- [x] #108 entitlement 게이팅
- [x] #106 빌링키, #107 웹훅
- [x] #110, #283 billing 화면, #451 checkout
- [ ] 운영 결제 활성화(사용자 대기)

## 대기 항목

- 빌링 계약과 운영 결제 활성화: 사용자 대기. 운영에서는 결제를 비활성 상태로 배포할 수 있다.

## 진행 기록

- 2026-11-03 문서 작성.
- 2026-11-03 핵심 서버(Codex 위임, Claude 검토): 테스트 `PlanTests`(4), `BillingDBTests`(7: 전송 멱등, 스케줄러 경쟁, 집계 따라잡기·멱등·롤백, Free private 거부, Pro 10/11, 저장 초과), 기록 실패 시 URL 미반환(`ReadDenyAuditRouteTests`). mutation: Pro 한도 11로 바꾸면 `testLimits`, `testProAllowsTenthPrivatePackageAndRejectsEleventh` 실패.
- 2026-11-03 토스 연동(Codex 위임, Claude 검토): `TossSignatureTests`, `TossBillingDBTests`(웹훅 서명 성공·실패·다중 서명·1바이트 변조, eventId 중복, 다른 조직 customerKey 거부, 발급 실패 불변, 같은 기간 orderId 재사용, live 키 거부, 응답에 billing_key 없음), `PlanTests.testIncomingArtifactCountsTowardStorageLimit`, web `billing.spec.ts` 6건(ko/en/ja × 다크 1280×900, 라이트 390×844), 스크린샷 직접 확인. 남은 시각 차이: 초과(101%) 막대가 경고색이 아님.
- 남은 위험(사용자 결정 필요): 공개 패키지 익명 다운로드도 소유 조직 전송량에 들어가 제3자가 요금을 늘릴 수 있다(10분 버킷 상한).
- 2026-11-03 보안 리뷰 반영: `OrganizationSubscription.effectiveTier(now:)`(기간 만료·해지 → Free), `PlanTests.testEntitlementEndsWithThePaidPeriodOrCancellation`. 남은 작업: 저장된 빌링키로 다음 기간을 결제하는 자동 갱신 job(없어도 기간 만료 시 Free로 떨어져 권한 초과는 없다).

## 필수 시나리오 테스트 (2026-11-04, v0.16.0 = 749a67c)

전체 결과: Linux swift:6.1(e91c44d, 서버 트리가 749a67c와 같음) XCTest 797(skip 13: MinIO·Mailpit·실 SwiftPM 환경), Swift Testing 550, 실패 0. web unit 547, e2e 85, scripts 267, 실패 0.

- #551 `BillingDBTests`: testConcurrentSchedulersOnlyOneAcquiresLock, testUsageRollupCatchesPreviousUTCMonthAndRefreshesWithoutDuplicates, testUsageFailureRollsBackRollupsAndCheckpointsThenRetries
- #552 `BillingDBTests.testTransferBucketsAreIdempotentAndResolvePackageOwner`, `ReadDenyAuditRouteTests.testLedgerFailureNeverReturnsSignedURL`
- entitlement `BillingDBTests`: testFreePrivatePublishRollsBack, testProAllowsTenthPrivatePackageAndRejectsEleventh, testStorageAtOrAboveLimitRejectsNewPublicPublish
