# 청구 내역 표시: spec

수용 기준의 정본은 #283 본문이다. 작업 방식과 승급 조건은 [AGENTS.md](../../AGENTS.md)를 따른다.

## 설계

- 서버: `BillingController`에 `GET /api/orgs/:id/billing/payments`를 추가한다. `owner`(`BillingController.swift:69`) 검사를 그대로 쓰고, `BillingPaymentAttempt`의 기간, 금액(₩9,900), 완료 여부를 최신순 최대 24건으로 돌려준다. 키와 orderId는 응답에 넣지 않는다.
- 계약: `gen:api` 산출물을 갱신한다.
- 웹: `billing/page.tsx`에 내역 표를 추가한다. 상태별 문구는 `getDictionary(locale).billing`에 ko/en/ja로 추가한다.

## 필수 시나리오

- 서버: owner 조회 성공, member 404, 결제 비활성 503, 응답에 billing 키 없음
- 웹 unit: 정상, 빈 값, 오류, 503
- 화면: 1280×900 다크, 390×844 라이트 캡처를 직접 열어 확인

## 검증 명령

- `swift build --package-path server --build-tests`
- `pnpm --dir web run gen:api`, `lint`, `build`

## 범위 밖

대시보드 `mockMetrics`(#222 계열), 영수증 발급, 결제사 청구 포털.
