# 이미지 하드닝과 non-root 전환: plan

**다음 한 단계:** #123 체크 항목과 현재 compose 이미지 pin을 대조한다.

선행: [p14-resume-baseline](../p14-resume-baseline/plan.md) 완료

## 체크리스트

- [ ] #123의 남은 체크 항목을 현재 main과 대조한다
- [x] consumer digest pin과 전환 절차를 구현한다 (`feat/p14-nonroot-transition`)
- [x] 스냅샷 복원 절차와 전환 후 쓰기 처리 기준을 작성한다 (`docs/operations/pipeline-tiers.md`)
- [ ] 운영 복제본으로 전환과 복원 리허설을 실행한다
- [ ] 운영 전환과 rollback 경로를 실행한다
- [ ] 증거를 #123에 기록하고 수용 시 닫는다

## 완료 판정

[spec](spec.md)의 검증을 실제로 실행하고, 실행 수와 실패 수, SHA를 이슈에 기록한다.
