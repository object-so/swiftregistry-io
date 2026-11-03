# SSO(SAML·OIDC): plan

**다음 한 단계:** SAML은 사용자 결정 대기. OIDC는 완료.

## 체크리스트

- [x] 라이브러리 선택(Context7로 확인), 의존성 최소화
- [x] OIDC 로그인
- [ ] SAML 로그인: 사용자 대기(새 의존성 없이 안전한 XML-DSig 불가, XML 서명 라이브러리 도입 여부 결정 필요)
- [x] sso 화면
- [x] Keycloak 실측 스크립트

## 대기 항목

없음

## 진행 기록

- 2026-11-03 문서 작성. 구현 전.
- 2026-11-03 OIDC 구현(Codex 위임, Claude 검토): `OIDCIdentityTests`, `SSODBTests`(위조 서명·aud·만료·nonce·state·PKCE·미인증 이메일·도메인·Enterprise 아님·강제·owner 비상·기존 계정 자동 연결 거부·sub 연결). Keycloak 26.0.8 실측 PASS(`scripts/sso-keycloak-proof.sh`). macOS에서 파일 신뢰 루트가 Network.framework에서 실패해 NIOSSL 고정. Linux XCTest 777(skip 13), Swift Testing 551. 기존 로컬 계정의 명시적 SSO 연결은 미지원.
