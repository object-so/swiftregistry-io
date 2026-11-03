# SSO(SAML·OIDC): plan

**다음 한 단계:** Claude가 SAML 구현의 macOS/Linux 빌드·회귀 테스트와 폐기형 DB 통합 테스트를 실행한다. OIDC는 기존 수용 기록을 유지한다.

## 체크리스트

- [x] 라이브러리 선택(Context7로 확인), 의존성 최소화
- [x] OIDC 로그인
- [x] SAML 로그인: 제한된 XML-DSig 구현, Linux 테스트 통과(e91c44d). 실제 IdP 상호운용은 미실측
- [x] sso 화면
- [x] Keycloak 실측 스크립트

## 대기 항목

없음

## 진행 기록

- 2026-11-03 문서 작성. 구현 전.
- 2026-11-03 OIDC 구현(Codex 위임, Claude 검토): `OIDCIdentityTests`, `SSODBTests`(위조 서명·aud·만료·nonce·state·PKCE·미인증 이메일·도메인·Enterprise 아님·강제·owner 비상·기존 계정 자동 연결 거부·sub 연결). Keycloak 26.0.8 실측 PASS(`scripts/sso-keycloak-proof.sh`). macOS에서 파일 신뢰 루트가 Network.framework에서 실패해 NIOSSL 고정. Linux XCTest 777(skip 13), Swift Testing 551. 기존 로컬 계정의 명시적 SSO 연결은 미지원.

### 2026-11-03 SAML 제한 프로파일 구현 (실행 미검증)

- 기존 `GET /api/sso/:orgSlug/start`에서 프로토콜로 분기한다. HTTP-Redirect AuthnRequest와 HTTP-POST `/api/sso/saml/acs`를 추가했다. 상태/브라우저 바인딩은 기존 `SSOAttempt`를 사용하며 request ID는 nonce에 저장한다. 10분 만료, 행 잠금 후 별도 커밋으로 단 한 번 소진한다.
- owner 설정 API의 SAML 입력: `protocol: "saml"`, `enabled`, `enforced`, `issuer`(IdP entityID), `sso_url`(HTTPS), `idp_certificate_pem`(단일 RSA 2048+ PEM), `allowed_domains`. OIDC 전용 `client_id`, `discovery_url`은 생략 가능하다. 기존 DB 필드 `discovery_url`에 SAML SSO URL을 보관한다. 인증서 유효기간도 검사한다. 메타데이터 조회는 없다.
- SP entityID는 HTTPS `REGISTRY_BASE_URL`의 끝 슬래시를 제거한 값, ACS는 HTTPS `APP_ORIGIN` + `/api/sso/saml/acs`다. 교차 사이트 POST를 위해 별도 Secure/HttpOnly/SameSite=None 쿠키를 쓴다. HTTPS 브라우저 환경이 필요하다.
- XML은 UTF-8, 최대 256 KiB, DTD/ENTITY 원문 사전 거부, 외부 엔티티 로드 금지다. 깊이 64·노드 8192 제한. 단일 직계 Assertion의 단일 enveloped Signature만 허용하며 서명한 원본 노드에서만 클레임을 읽는다. 모든 ID 중복, EncryptedAssertion, Response-only 서명을 거부한다.
- RSA-SHA256/PKCS1v1.5, SHA256 digest, `[enveloped-signature, exclusive-c14n]`만 허용한다. C14N은 주석 없는 exclusive 1.0 및 빈 PrefixList만 지원한다. XML 이름·namespace URI는 ASCII, xml:* 속성·주석·PI는 거부한다. 일반 XML 서명 엔진이 아니다.
- Issuer, Destination/Recipient, Audience, InResponseTo, Success 상태, bearer confirmation, Conditions/confirmation 만료(2분 skew)를 확인한다. 이메일 NameID 또는 단일 `email` 속성을 정규화하며 도메인을 제한한다. Conditions의 NotBefore와 NotOnOrAfter를 모두 요구한다.
- OIDC와 SAML이 JIT·기존 이메일 계정 연결 거부·검증된 조직 도메인·조직별 subject 연결·다른 조직의 SSO 강제·감사·세션 발급을 공유한다. 프로토콜/인증서/신뢰 설정 변경은 기존 링크와 진행 중 요청을 폐기한다.
- `SAMLTests.swift`: 실행 시 RSA 키/자체 서명 인증서 생성, 정상 응답, NameID 변조, wrapping, Response-only 서명, SHA1, DOCTYPE, aud/만료/request ID/issuer 거부, C14N 고정 벡터 및 크기 제한. 폐기형 PostgreSQL 테스트는 `RUN_DB_INTEGRATION_TESTS=1`과 테스트 전용 `DATABASE_URL`에서 실제 상태 소진·바인딩·만료·replay를 확인한다.
- 사용자 지시로 빌드·테스트·커밋은 실행하지 않았다. macOS/Linux 컴파일, DB 테스트, 외부 IdP 상호운용과 브라우저 POST는 미검증이다. 웹 UI는 변경하지 않았다(현재 SAML 미지원 표시는 남아 있음). OpenAPI 설정/ACS 계약과 생성 관리 API 타입은 갱신했다. pnpm 11.5.1/지정 9.15.4 불일치로 `gen:api`가 실패해 설치된 openapi-typescript 7.13.0 CLI로 관리 타입만 생성했다. 서명된 AuthnRequest, IdP-initiated login, SLO, 암호화 Assertion, 다중 인증서 rollover는 지원하지 않는다.
- 되돌리기: 조직 SSO를 비활성화하거나 owner가 OIDC 설정으로 전환한다. 신뢰 설정 변경 시 연결·진행 요청이 폐기되므로 재로그인이 필요하다. 이 변경에 DB 스키마 변경은 없다.

## 필수 시나리오 테스트 (2026-11-04, v0.16.0 = 749a67c)

전체 결과: Linux swift:6.1(e91c44d, 서버 트리가 749a67c와 같음) XCTest 797(skip 13: MinIO·Mailpit·실 SwiftPM 환경), Swift Testing 550, 실패 0. web unit 547, e2e 85, scripts 267, 실패 0.

- #546 `SAMLTests`: testValidAndTampering, testSignedInvalidClaims, testWrappingAndResponseOnlySignature, testExclusiveCanonicalizationVectorAndLimits, testRequestIDSingleUseAndExpiry
- #546 `SSODBTests`: testStartBindsStateNonceAndPKCE, testJITSessionAndStateReplay, testJITRequiresVerifiedDomainAndPasswordResetRemovesLinkedIdentity, testExistingMemberEmailIsNeverLinked, testOtherOrganizationEnforcingSSOBlocksThisIdP, testChangingTrustConfigurationDropsIdentityLinks, testEnforcedMemberDeniedAndOwnerRequiresTOTP; `OIDCTransportSecurityTests.testOIDCRejectsAnyNonPublicResolvedAddressBeforeRequest`
- 남은 위험: 실제 IdP와 SAML 상호운용 미실측, 웹 SAML 설정 폼 없음(API만).
