# SSO(SAML·OIDC): intent

- 작성: 2026-11-03
- 관련: #546
- 상위 플랜: [s8 대조](../s8-reconciliation/plan.md)

## 왜

Enterprise 고객용 SSO가 없다. 디자인에는 sso 화면이 있다.

## 사용자 결정

| 항목 | 결정 | 상태 |
|---|---|---|
| 범위 | SAML 2.0과 OIDC | 결정 완료 |
| 검증 | 로컬 Keycloak 컨테이너 | 결정 완료 |
| 플랜 | Enterprise 전용, 다른 플랜은 업그레이드 안내 | 결정 완료 |

상태 값: 결정 완료, 구현 가능, 외부 대기(자동 재개), 사용자 대기(승인 주체, 증거, 중단 지점을 함께 적는다).

## 성공 조건

- 조직별 IdP 설정과 로그인
- Keycloak으로 SAML, OIDC 실측
- Enterprise entitlement 게이팅

## 범위 밖

- SCIM 프로비저닝
- 실제 고객 IdP 연동
