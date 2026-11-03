# 정기결제 자동 갱신: plan

**다음 한 단계:** `authorize`의 2단계 청구를 공용 함수로 뽑는다.

## 체크리스트

- [ ] 공용 청구 함수 추출(authorize 동작 유지, 기존 `TossBillingDBTests` 통과)
- [ ] `effectiveTier` 변경과 `PlanTests` 갱신
- [ ] 재구독 경로(`authorize` 409 수정)
- [ ] `BillingRenewalJob`과 워커 등록, 결제 설정 연결
- [ ] 필수 시나리오 테스트
- [ ] 무력화 검사 2건
- [ ] 운영 runbook의 live 전환 인계 항목
- [ ] CHANGELOG, #106 코멘트

## 대기 항목

- 운영 결제 활성화와 live 키: 사용자 대기.

## 진행 기록

- 2026-11-04 문서 작성. 구현 전.
