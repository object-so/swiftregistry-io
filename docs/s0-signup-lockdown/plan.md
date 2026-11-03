# 가입 차단과 미승인 계정 정리: plan

**다음 한 단계:** 최근 운영 dump와 restore-drill을 확인한다.

## 체크리스트

- [x] 최근 운영 dump와 restore-drill 확인(#544 코멘트: `db/20261102T193145Z.dump`, restore-drill 객체 1/1·불일치 0)
- [x] 서버 `AuthController.signup`과 웹 signup에 `SIGNUP_ENABLED` 설정 추가, 테스트 작성(9a79b9d, #544, `AuthUnitTests.testSignupIsClosedInProductionUnlessExplicitlyEnabled`, `testSignupStaysOpenOutsideProductionUnlessDisabled`)
- [x] develop 머지, 사용자 확인 후 승급, main ci-success 후 배포(9cb343b 머지, s8 원장: v0.16.0·749a67c, main CI 41696772773 success, 운영 signup 403)
- [x] 대상 ID 목록 보존 뒤 gmail.com 22계정 삭제(트랜잭션), count 재확인(#544 코멘트: `DELETE 22`, 삭제 후 gmail 0·전체 2, ID 목록은 운영 호스트에 600 권한으로 보존)
- [x] #1과 신규 이슈에 결과와 되돌릴 방법(백업 복원) 기록(#544 코멘트에 dump 복원 방법, #1 코멘트에 gmail 0건)

## 대기 항목

없음

## 진행 기록

- 2026-11-03 문서 작성. 구현 전.
- 2026-11-04 #544 구현·테스트(9a79b9d), develop 머지(9cb343b), s8 원장의 승급·배포(v0.16.0·749a67c, main ci-success, smoke 26/0, signup 403) 근거로 해당 두 항목을 완료로 반영한다. 나머지 세 항목은 #544 코멘트(2026-11-03 운영 정리 1단계)와 #1 코멘트를 직접 읽어 근거를 확인한 뒤 완료로 반영한다.
