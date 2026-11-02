# 운영 메일(SES·SMTP): intent

- 작성: 2026-11-03
- 관련: #235, #545
- 상위 플랜: [s8 대조](../s8-reconciliation/plan.md)

## 왜

운영 메일 경로가 없다. `MailpitSender`는 개발 전용이고 Sources에서 쓰이지 않는다. `app.accountRecoveryFactory`가 할당되지 않아 복구·이메일 인증 API가 운영에서 503이다.

## 사용자 결정

| 항목 | 결정 | 상태 |
|---|---|---|
| 제공자 | `MAIL_PROVIDER=ses|smtp|disabled` | 결정 완료 |
| SES | ap-northeast-2, swiftregistry.io 도메인, DKIM DNS, 발송 전용 IAM, 샌드박스 해제 요청을 에이전트가 수행(비용 승인됨) | 구현 가능 |
| 샌드박스 해제 | AWS 승인 | 외부 대기, 주 1회 확인 |
| 구현 | SESv2 API를 AsyncHTTPClient와 SigV4로 호출, 새 의존성 없음 | 결정 완료 |

상태 값: 결정 완료, 구현 가능, 외부 대기(자동 재개), 사용자 대기(승인 주체, 증거, 중단 지점을 함께 적는다).

## 성공 조건

- `MailSending` 프로토콜과 SES, SMTP, disabled 구현
- `accountRecoveryFactory` 연결로 복구와 인증 메일이 운영에서 동작
- secrets `SES_*`가 `secretEnv` 규약과 compose secrets-init, `RedactingLogHandler`에 반영

## 범위 밖

- 마케팅 메일
- 수신 메일 처리
