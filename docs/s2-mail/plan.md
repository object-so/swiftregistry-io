# 운영 메일(SES·SMTP): plan

**다음 한 단계:** SES 도메인 인증과 샌드박스 해제 완료 기록(c6a4638, #545)을 바탕으로 운영 복구 메일 수신을 실측한다.

## 체크리스트

- [x] SES 도메인 인증(DKIM SUCCESS)과 샌드박스 해제(2026-11-04 기록: c6a4638, #545, ProductionAccessEnabled, review GRANTED)
- [x] `MailSending` 프로토콜, SES sender, SMTP sender, disabled 구현
- [x] factory 연결과 설정 키, compose·Helm·`.env.prod.example` 반영
- [ ] 운영 실측: 복구 메일 수신 확인

## 대기 항목

없음(샌드박스 해제됨)

## 진행 기록

- 2026-11-03 문서 작성. 구현 전.
- 2026-11-04 c6a4638의 SES production access 기록(#545, DKIM SUCCESS, ProductionAccessEnabled, review GRANTED)에 따라 도메인 인증·샌드박스 해제 완료를 유지하고 다음 단계를 운영 복구 메일 수신 실측으로 정정한다. s8 원장의 v0.16.0(749a67c) 배포·smoke 26/0은 메일 수신 증거가 아니므로 운영 실측 항목은 미체크로 둔다.

## 필수 시나리오 테스트 (2026-11-04, v0.16.0 = 749a67c)

전체 결과: Linux swift:6.1(e91c44d, 서버 트리가 749a67c와 같음) XCTest 797(skip 13: MinIO·Mailpit·실 SwiftPM 환경), Swift Testing 550, 실패 0. web unit 547, e2e 85, scripts 267, 실패 0.

- #545 `MailSendingTests`: testProviderDefaultsToDisabledAndRejectsUnknownValues, testEnabledProviderRequiresSenderAndLinkOrigin, testSMTPProviderUsesTheSharedSenderAndOriginRequirements, testMessageValidationRejectsHeaderInjectionAndOversizedBodies, testCopyCarriesOnlyTheLinkAndPurposeLifetime, testIssuanceIsLimitedByCooldownAndHourlyCap
- #545 `SMTPMailSenderTests`: testDATAEncodingDotStuffsAndUsesCRLFTerminator, testMessageEncodesUTF8HeadersAndBase64BodyWithCRLF, testSettingsRejectPlaintextTLSAndMissingHost, testSettingsReadSecretFilesAndDefaultPort, testTLSMailpitIntegration(Mailpit 없으면 skip)
