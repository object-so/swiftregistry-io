# 정기결제 자동 갱신: spec

수용 기준의 정본은 #106 본문이다. 작업 방식과 승급 조건은 [AGENTS.md](../../AGENTS.md)를 따른다.

## 설계

- **트랜잭션 경계:** `JobScheduler.run`은 job 전체를 한 트랜잭션으로 실행한다(`server/Sources/RegistryCore/Billing/ScheduledJob.swift:17`). 그래서 `BillingRenewalJob.run`은 대상 선별만 하고, 조직별 청구는 별도 트랜잭션으로 실행한다. 순서는 ① `BillingController.lock`(조직 잠금)으로 attempt를 커밋, ② `TossClient.charge`(orderId가 Idempotency-Key), ③ 다시 잠금을 잡고 상태·키·기간을 재확인한 뒤 결과 커밋이다. `authorize`의 2단계(`BillingController.swift:127,158`)를 공용 함수로 뽑아 함께 쓴다.
- **대상:** billingKey가 있고 status가 canceled가 아닌 구독에서 모든 status에 `currentPeriodEnd <= now && now < currentPeriodEnd + 3일`을 적용한다. tier는 pro여야 한다. 만료 시각·ID 순 100건이며, 장기 워커 중단으로 이 창을 지난 구독은 소급 청구하지 않고 사용자가 authorize로 재승인한다.
- **기간:** 다음 기간 시작은 기존 `currentPeriodEnd`, 끝은 그 날짜에 1개월을 더한 값(`BillingController.calendar`, UTC). orderId는 `orderID(org:start:)`에 다음 기간 시작을 넣는다. 미완료 attempt가 있으면 그 orderId를 재사용한다.
- **재시도:** 실패 시 `pastDue`. 같은 orderId로 하루 1회, 유예 3일이 지나면 멈춘다.
- **등급:** `OrganizationSubscription.effectiveTier(now:)`를 바꾼다. canceled는 `currentPeriodEnd`까지, pastDue는 `currentPeriodEnd + 3일`까지 기존 tier, 그 뒤 Free.
- **재구독:** `authorize`에서 canceled이고 기간이 남았으면 청구 없이 billingKey만 발급·저장하고 active로 되돌린다(`:131-133` 409 경로 수정).
- **연결:** 워커가 `configureBilling`을 호출하고 `tossClient`가 있을 때만 job을 등록한다. 운영 워커 환경변수(compose, 배포 설정)에 결제 변수를 연결한다.
- **관측:** 처리·성공·실패 건수와 가장 오래 밀린 만료 시각을 로그로 남긴다. 키와 결제사 응답 본문은 남기지 않는다.
- **live 전환 인계:** 테스트 attempt 격리 확인과 승인 전 자동 갱신 차단을 운영 runbook(`docs/operations/`)에 적는다.

## 필수 시나리오 (FakeToss, 시각 주입, 일회용 DB)

갱신 성공, 월말 경계(1/31→2/28), 같은 시각 반복 실행 시 무청구, 실패 후 유예와 재시도 상한, 청구 성공 직후 커밋 실패 뒤 같은 orderId 재사용, 해지와 갱신 경합, 기간 내 재구독 무청구, 한 조직 실패가 다음 조직을 막지 않음, 결제 비활성 시 job 미등록, 해지 후 기간 내 Pro와 기간 후 Free.

## 검증 명령

- 서버 컴파일: `swift build --package-path server --build-tests`
- Linux: docker volume의 swift:6.1로 같은 빌드와 대상 테스트
- `swiftformat --lint` 0.62.1 결과 0건
- 무력화 검사: 조직 잠금 재확인 제거, orderId 재사용 제거 각각에서 대상 테스트 실패 확인 후 원복(`cmp`)
