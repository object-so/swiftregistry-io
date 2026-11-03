# 청구 내역 표시: plan

**다음 한 단계:** API 타입 생성과 빌드·테스트 실행, 화면 캡처를 검증한다.

## 체크리스트

- [x] #283에 범위 정정 코멘트(mockMetrics는 #222 계열)
- [x] 서버 조회 API와 테스트 작성(실행 미검증)
- [x] `gen:api` 계약 원본 갱신(생성 명령 미실행)
- [x] 결제 화면 내역 표와 상태 문구(ko/en/ja)
- [x] web unit·E2E 테스트 작성(실행 미검증)
- [x] 캡처 확인
- [x] CHANGELOG, 로컬 spec 기준 #283 수용 기준 대조(화면 검증 제외)

## 진행 기록

- 2026-11-04 문서 작성. 구현 전.

- 2026-11-04 조회 API·계약 원본·3개 로케일 표·unit/DB/E2E 테스트 작성. 사용자 지시로 빌드·테스트·타입 생성·캡처·graphify update·GitHub 변경은 실행하지 않음. #283 범위 정정 코멘트는 미작성.
- 2026-11-04 검증: Linux swift:6.1 `TossBillingDBTests` 21개 통과(`testPaymentsOwnerGetsNewest24RowsWithoutKeysOrOrderIDs`, `testPaymentsMemberGets404`, `testPaymentsDisabledGets503` 포함), web `billing.test.ts` 7개, lint·build·`gen:api` 0, `billing.spec.ts` 6개. ko 1280×900 다크·390×844 라이트 캡처를 직접 열어 확인했고, 390에서 금액과 상태 열이 붙어 있어 열 간격을 추가했다.
