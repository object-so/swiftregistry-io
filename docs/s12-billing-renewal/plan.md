# 정기결제 자동 갱신: plan

**다음 한 단계:** 없음. 운영 결제 활성화는 사용자 대기.

## 체크리스트

- [x] 공용 청구 함수 추출(authorize 동작 유지, 기존 `TossBillingDBTests` 통과)
- [x] `effectiveTier` 변경과 `PlanTests` 갱신
- [x] 재구독 경로(`authorize` 409 수정)
- [x] `BillingRenewalJob`과 워커 등록, 결제 설정 연결
- [x] 필수 시나리오 테스트
- [x] 무력화 검사 2건
- [x] 운영 runbook의 live 전환 인계 항목
- [x] CHANGELOG, #106 코멘트

## 대기 항목

- 운영 결제 활성화와 live 키: 사용자 대기.

## 진행 기록

- 2026-11-04 문서 작성.
- 2026-11-04 구현(Codex 위임, Claude 검토). Linux swift:6.1 + 일회용 Postgres 16에서 `TossBillingDBTests|PlanTests|BillingDBTests` 27개 통과, 실패 0, skip 0. swiftformat 0.62.1 변경 파일 11개 lint 0건(전체 트리 실행은 #313 규칙 타임아웃 exit 70으로 승급 전 재실행).
- 시나리오와 테스트: 갱신 성공·월말·반복 tick 무청구 `testRenewalMonthEndSuccessAndRepeatedTickDoesNotCharge`, 실패 유예·재시도 상한 `testRenewalFailureDailyLimitAndGraceExpiry`, 같은 orderId 재시도 `testRenewalRetrySucceedsWithSameDurableOrder`, 청구 후 커밋 실패 `testSuccessfulChargeThenCommitFailureRetainsOrderAndDailyLease`, 해지 경합 `testCancellationDuringRenewalCannotBeOverwritten`, 재구독 `testResubscribeWithinPaidPeriodIssuesNewKeyWithoutCharge`, 조직 격리 `testOneOrganizationFailureDoesNotStopNextOrganization`, 대상 제외 `testRenewalExcludesCanceledMissingKeyFutureAndExpiredGrace`, 선별 실패 `testRenewalSelectionTransactionFailureCannotCharge`, 비활성 미등록 `testBillingJobNotRegisteredWithoutConfiguredClient`, 등급 `PlanTests.testEntitlementEndsWithPaidPeriodOrPastDueGrace`.
- 무력화: ① 재잠금 후 상태 재확인 제거 → `testCancellationDuringRenewalCannotBeOverwritten` 실패. ② 미완료 attempt의 orderId 재사용 제거 → `testChargeRetryUsesDurableOrderAndSnapshotNeverContainsBillingKey`, `testRenewalFailureDailyLimitAndGraceExpiry`, `testRenewalRetrySucceedsWithSameDurableOrder` 실패. 두 경우 모두 백업에서 원복하고 `cmp` 일치, 재실행 27개 통과.
- 남은 위험: 청구 성공 뒤 해지 경합이나 커밋 실패가 나면 결제사 내역과 미완료 attempt를 사람이 대조해야 한다(runbook "결제 live 전환 인계").
