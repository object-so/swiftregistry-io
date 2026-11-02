# 가입 차단과 미승인 계정 정리: plan

**다음 한 단계:** 최근 운영 dump와 restore-drill을 확인한다.

## 체크리스트

- [ ] 최근 운영 dump와 restore-drill 확인
- [ ] 서버 `AuthController.signup`과 웹 signup에 `SIGNUP_ENABLED` 설정 추가, 테스트 작성
- [ ] develop 머지, 사용자 확인 후 승급, main ci-success 후 배포
- [ ] 대상 ID 목록 보존 뒤 gmail.com 22계정 삭제(트랜잭션), count 재확인
- [ ] #1과 신규 이슈에 결과와 되돌릴 방법(백업 복원) 기록

## 대기 항목

없음

## 진행 기록

- 2026-11-03 문서 작성. 구현 전.
