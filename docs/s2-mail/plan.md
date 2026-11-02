# 운영 메일(SES·SMTP): plan

**다음 한 단계:** AWS 계정과 리전을 확인하고 SES 도메인 인증을 시작한다.

## 체크리스트

- [ ] SES 도메인 인증과 샌드박스 해제 요청 제출(s1a와 병행)
- [ ] `MailSending` 프로토콜, SES sender, SMTP sender, disabled 구현
- [ ] factory 연결과 설정 키, compose·Helm·`.env.prod.example` 반영
- [ ] 운영 실측: 복구 메일 수신 확인

## 대기 항목

- SES 샌드박스 해제: 외부 대기. 해제 전에는 검증된 수신 주소로만 실측한다.

## 진행 기록

- 2026-11-03 문서 작성. 구현 전.
