# 정기결제 자동 갱신: intent

- 작성: 2026-11-04
- 관련: #106, #104
- 상위 플랜: [s14 대조](../s14-reconciliation/plan.md)

## 왜

#106은 저장된 빌링키로 다음 기간을 결제하는 자동 갱신을 요구한다. 지금은 갱신 job이 없어서(`server/Sources/RegistryWorker/RegistryWorker.swift:20`에 사용량·관측 job만 등록) Pro 구독이 기간 만료와 함께 Free로 떨어진다. 해지하면 즉시 Free가 되는 동작도 2026-11-04 결정과 다르다.

## 사용자 결정

출처: 2026-11-04 AskUserQuestion. 에이전트가 채팅 결정을 대신 기록함(미인증).

| 항목 | 결정 | 상태 |
|---|---|---|
| 중도 해지 | 환불 없음, `currentPeriodEnd`까지 등급 유지 | 결정 완료 |
| 갱신 실패 | `pastDue`로 바꾸고 `currentPeriodEnd + 3일`까지 Pro 유지, 그 사이 하루 1회 같은 orderId로 재시도 | 결정 완료 |
| 기간 내 재구독 | 추가 청구 없이 새 billingKey 저장 후 active로 복귀 | 결정 완료 |
| 운영 활성화 | 테스트 키로만 검증. live 키와 `BILLING_ENABLED` 운영 전환은 사용자 대기 | 사용자 대기 |

## 성공 조건

- 만료된 active·pastDue 구독이 이중 청구 없이 갱신된다.
- 결제 실패, 응답 유실, 재시작, 해지 경합에서 상태가 일관된다.
- 결제가 비활성이면 job이 등록되지 않는다.
