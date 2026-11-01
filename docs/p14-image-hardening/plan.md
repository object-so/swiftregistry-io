# 이미지 하드닝과 non-root 전환: plan

**다음 한 단계:** 없음. #123을 닫았다. 후속 위험은 #530이다.

선행: [p14-resume-baseline](../p14-resume-baseline/plan.md) 완료

## 체크리스트

- [x] #123의 남은 체크 항목을 현재 main과 대조한다
- [x] consumer digest pin과 전환 절차를 구현한다 (`feat/p14-nonroot-transition`)
- [x] 스냅샷 복원 절차와 전환 후 쓰기 처리 기준을 작성한다 (`docs/operations/pipeline-tiers.md`)
- [x] 복제본 리허설을 합성 데이터로 실행한다(sachiel, 운영 데이터 복제본은 아니다)
- [x] 운영 전환을 실행한다(자동 복구는 발동하지 않아 운영에서 미검증)
- [x] 증거를 #123에 기록하고 수용 시 닫는다

## 완료 판정

[spec](spec.md)의 검증을 실제로 실행하고, 실행 수와 실패 수, SHA를 이슈에 기록한다.
