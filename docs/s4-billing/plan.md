# 결제·사용량·스케줄러: plan

**다음 한 단계:** #106 빌링키 발급(`POST /v1/billing/authorizations/issue`, customerKey는 22~50자 무작위)과 #107 웹훅.

## 체크리스트

- [x] tosspayments-integration-guide로 빌링 문서 확인
- [x] #105 도메인과 스키마
- [x] worker 스케줄러와 advisory lock
- [x] 다운로드 전송 기록
- [x] #109 usage job
- [x] #108 entitlement 게이팅
- [ ] #106 빌링키, #107 웹훅
- [ ] #110, #283 billing 화면, #451 checkout
- [ ] 운영 결제 활성화(사용자 대기)

## 대기 항목

- 빌링 계약과 운영 결제 활성화: 사용자 대기. 운영에서는 결제를 비활성 상태로 배포할 수 있다.

## 진행 기록

- 2026-11-03 문서 작성.
- 2026-11-03 핵심 서버(Codex 위임, Claude 검토): 테스트 `PlanTests`(4), `BillingDBTests`(7: 전송 멱등, 스케줄러 경쟁, 집계 따라잡기·멱등·롤백, Free private 거부, Pro 10/11, 저장 초과), 기록 실패 시 URL 미반환(`ReadDenyAuditRouteTests`). mutation: Pro 한도 11로 바꾸면 `testLimits`, `testProAllowsTenthPrivatePackageAndRejectsEleventh` 실패.
