# 계정 연결·해제와 마지막 로그인 수단: #590 조사·실행 계약

기준: develop `0b1182888dfcb93ebf39e91295639ec6a73bc0ee`, 2026-11-15 KST.
server/contracts/mcp는 CI 수용된 d795657과 동일한 바이트임을 git diff로 확인했다.
조사와 단계별 구현 원장이다. 저장소 확장은 아래 검증 기록대로 구현했으며,
연결·해제 API/웹 완료·실제 IdP 등록·운영 변경·#590 수용 완료를 뜻하지 않는다.
#589 기반 d795657의 push CI 43643782640 필수 9개와 ci-success는 성공했다.
추가 UI 통합 0b11828의 CI 43660611461은 별도이며 실제 IdP/메일/운영 배포는 미완료다.

## 도구와 범위

사용자는 권장 구성을 선택했다. 에이전트가 채팅 위임을 대신 기록함(미인증).
12시간 무응답을 승인으로 처리하지 않았으며 뒤에 도착한 명시적 답변을 반영했다.
공용 8종(Serena, CodeGraph, Graphify, Context7, Sosumi, Xcode Documentation, Web Search,
Playwright)과 GitHub, 보안·도메인·디자인/웹 지침·React 성능·웹 테스트 스킬을 사용한다.
새 5인 모의 평가는 선택하지 않았다. 기존 이슈의 과거 평가를 새 평가로 표시하지 않는다.
비용·macmini·VoiceOver·Chrome DevTools·실계정 임의 변경 금지는 유지한다.

## 코드로 확인한 현재 상태

| 근거 | 확인한 동작 | #590 영향 |
|---|---|---|
| AccountSecurityStore.swift:12–26 | user 행 FOR UPDATE, 재인증은 currentPassword와 passwordHash 필수 | 공통 사용자 lock을 유지하되 비밀번호 없는 계정의 새 증명이 필요하다. |
| PasskeyController.swift:92–109,145–178 | 패스키 등록 시작/완료에서 비밀번호 재검증 | 소셜 전용 사용자가 현재 경로로 패스키를 추가할 수 없다. 기존 증명 수단으로 안전한 추가 경로를 설계한다. |
| AccountSecurityStore.swift:36–83 | TOTP setup/confirm도 같은 비밀번호 재검증 사용 | MFA 초기화에 세션 존재만으로 우회하는 경로를 만들지 않는다. |
| PasskeyController.swift:207–218 | 삭제는 user lock 아래 전체 패스키 개수와 passwordHash 유무만 판단 | 현재 RP ID·비활성 provider·SSO 정책·실제 남는 수단을 구분한 공통 판정이 필요하다. |
| AccountController.swift:18–47 | 프로필·비밀번호 변경·TOTP 라우트와 hasPassword/passkeys 상태 | provider 연결 상태 DTO/API가 없다. 비밀번호 삭제 라우트도 현재 없다. 이슈의 삭제 경합 요구를 생략하지 않는다. |
| AccountSecurityStore.swift:200–213 | 비밀번호 변경은 새 hash 설정, 다른 세션과 AuthenticationChallenge 삭제 | 진행 중 연결/재인증 증명이 변경 전 자격·세션으로 완료되지 않게 해야 한다. |
| Session.swift:8–43 | 사용자·토큰 hash·만료/폐기/생성 시각 | 생성 시각이나 세션 존재만을 동작에 묶인 새 재인증 증명으로 간주하지 않는다. |
| SocialIdentity.swift:41–68 | provider/issuer/subject unique, 정규 realm/subject와 hash 제약 | #589의 제약을 재사용하고 email 일치로 병합하지 않는다. |
| SSOLoginPolicy.swift:8–19 | 강제 SSO 멤버는 로컬 로그인 거부, owner는 긴급 경로 조건 적용 | passwordHash가 있다는 이유만으로 usable로 세지 않는다. |
| PasskeyController.swift:180–205 | RP ID로 키 조회, UV required 검증, 강제 SSO owner의 패스키 로그인도 거부 | 재인증에 공개 로그인 경로를 그대로 재사용해 새 세션으로 바꾸거나 정책을 우회하지 않는다. |
| SSOController.swift:253–303 | org/revision·identity·membership 검증, 다른 강제 SSO 조직이 있으면 로그인 거부 | SSOIdentity 행 하나만 보고 유효 로그인 수단으로 세면 안 된다. |

위 내용은 정적 소스 실측이다. #590 전용 동적 재현·경합 검증은 아직 수행하지 않았다.
공격 성공이나 실제 계정 잠금을 입증한 것으로 표현하지 않는다.

## 공식 근거와 적용 경계

- [OWASP 계정 연결](https://cheatsheetseries.owasp.org/cheatsheets/Authentication_Cheat_Sheet.html#secure-federated-account-linking): 기존 서비스 계정 인증·재인증과 대상 IdP 신원 검증을 분리한다. email 등 프로필 일치로 자동 연결하지 않고 linking session에 응답을 묶는다. 해제 후 접근 차단과 알림도 구분한다.
- [OWASP OAuth2](https://cheatsheetseries.owasp.org/cheatsheets/OAuth2_Cheat_Sheet.html): 열린 redirect를 피하고 state/nonce/PKCE를 현재 브라우저의 시도에 묶는다. 사용자 계정·대상 동작 binding은 추가로 필요하다.
- [OWASP 세션](https://cheatsheetseries.owasp.org/cheatsheets/Session_Management_Cheat_Sheet.html): 위험한 변경과 복구 뒤 재인증·세션 회전을 설계한다. 오래된 서비스 세션을 재인증으로 대체하지 않는다.
- [GitHub OAuth](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/authorizing-oauth-apps), [Google OIDC](https://developers.google.com/identity/openid-connect/openid-connect): 양쪽 모두 prompt=select_account를 설명한다. 계정 선택 UI를 띄운 사실과 검증된 신원/새 재인증 증명을 동일시하지 않는다. 대상 proof의 issuer·subject와 현재 계정 연결을 서버에서 확인한다.
- [WebAuthn Level 3](https://www.w3.org/TR/webauthn-3/): credential ID에 연결된 등록 키와 사용자, challenge·origin·RP ID·서명·요구된 UV를 검증한다. displayName/email로 계정을 선택하지 않는다. 기존 서버 검증기를 유지하며 계정·동작에 묶인 별도 challenge를 조사한다.
- [Fluent transaction](https://github.com/vapor/docs/blob/main/docs/4.0/fluent/transaction.md): closure의 tx로 모든 쿼리를 수행하고 throw 시 rollback한다. 감사 실패·충돌과 시도 소비가 어떤 트랜잭션에 남는지 명시해야 한다.
- [Apple challenge](https://developer.apple.com/documentation/authenticationservices/asauthorizationpublickeycredentialassertionrequest/challenge), Xcode Documentation의 assertion/RP/UV 자료는 native 클라이언트 참고다. 브라우저 서버 재인증이나 실제 기기 검증의 증거로 확대하지 않는다.

## 구현 전에 확정할 계약

1. 현재 계정의 기존 수단을 새로 검증하고, 계정·현재 세션·브라우저·동작·대상·만료에 묶인 일회성 증명을 만든다. 단순 계정 선택이나 세션 생성 시각은 증명으로 쓰지 않는다.
2. 로그인·연결·재인증 시도를 서로 바꿔 쓸 수 없어야 한다. provider callback 전 시도 소비와 callback 후 최신 세션/자격/설정 재검증을 나눈다. 외부 token 요청 동안 DB lock을 잡지 않는다.
3. 동일 사용자 lock 아래 모든 자격 변경을 직렬화한다. unlink·패스키 삭제·비밀번호 삭제를 각각 독립적인 count 검사로 구현하지 않는다. identity unique 제약은 다른 사용자 간 경합의 최종 방어로 유지한다.
4. usable은 현재 콘솔 RP, provider 활성 상태, 적용 SSO 정책과 검증 완료 여부를 함께 반영한다. TOTP/복구 코드/메일 복구와 1차 로그인 수단을 혼동하지 않는다. 조직 관리 SSO와 owner 긴급 경로의 삭제·복구 조건은 코드와 기존 계약을 더 대조한다.
5. 새 자격 확인 전 기존 자격을 제거하지 않는다. 제거할 자격 자체의 증명만으로 다른 남은 자격의 실제 이용 가능성을 보장할 수 있는지도 검토한다.
6. 세션 회전·도전/재인증 증명 폐기·identity 변경·감사를 원자적으로 묶는다. 실패 기록을 throw로 함께 되돌리는 실수를 피한다. 외부 알림/동의 철회는 커밋 뒤의 별도 효과다.
7. 로컬 계정 연결 해제와 제공자의 OAuth 동의/토큰 철회를 분리해 안내한다. 보관하지 않은 토큰을 나중에 폐기했다고 주장하지 않는다. 외부 철회 API·안내 링크와 실패 의미는 추가 조사한다.
8. 토큰·code·verifier·nonce·비밀·raw subject를 URL·감사 detail·오류에 넣지 않는다. 만료·충돌·마지막 자격 거부는 안전한 3언어 안내와 로그인/재시도/다른 수단 등록 경로로 연결한다.

## 인터페이스 영향표

구현 전에 쓴 초안을 2026-12-25에 `d23ce86`의 코드와 대조해 확정했다. 시험은 이름과 본문만 확인했고 실행하지 않았다.

| 면 | 영향 | 근거와 이유 |
|---|---|---|
| DB migration | 있음 | `AddAuthenticationChallengeContext`가 인증 챌린지에 `context` 필드를 더한다. 소셜 신원은 #589의 `social_identities`와 고유 제약을 그대로 쓴다. |
| API·DTO | 있음 | 재인증 상태와 비밀번호 증명, 비밀번호 설정·제거, 패스키 제거, 연결 해제는 `AccountCredentialController`가 맡는다. 연결 시작은 `AccountSocialLinkController`, 패스키 등록은 `AccountPasskeyRegistrationController`, 증명 저장과 소비는 `AccountActionProofStore`가 맡는다. |
| OpenAPI | 있음 | `contracts/openapi/management-v1.yaml`의 `/api/account/reauth/*`, `/api/account/connections/*`, `/api/account/password`, `/api/account/passkeys*`다. Registry 읽기 계약은 계정 자격을 다루지 않아 영향이 없다. |
| 생성 타입 | 있음 | `web/lib/api/management.ts`를 `pnpm --dir web run gen:api`로 만든다. 읽기 계약 타입 `web/lib/api/registry.ts`에는 영향이 없다. |
| 웹 호출부 | 있음 | `AccountMethods.tsx`, `AccountActionProof.tsx`, `web/lib/auth/account-proofs.ts`다. |
| 권한 | 없음 | 본인 계정만 다루므로 조직 역할과 토큰 scope가 바뀌지 않는다. 대신 본인 세션, 화면 계정과 일치하는 `X-Account-User-ID`, 동작에 묶인 증명을 요구한다. |
| 감사 | 있음 | 연결과 해제는 `account.identity.linked`, `account.identity.unlinked`, 연결 실패는 `account.identity.link.*`로 남는다. 비밀번호, 패스키, 재인증, 자격 변경 거부는 각각 `account.password.*`, `account.passkey.*`, `account.reauthentication.*`, `account.credential.change.*`로 남는다. |
| 메일 | 일부 | 새 패스키를 등록하면 보안 알림을 보낸다. 전달에 실패하면 경고 로그만 남고 등록은 유지된다. 소셜 연결과 해제, 비밀번호 설정과 제거는 메일을 보내지 않는다. 초안은 연결·해제 알림을 대조 항목으로 적었으나 구현에는 없다. |
| CLI·MCP·skills | 없음 | `RegistryCLI`, `mcp/src`, `agent-skills`에 계정 연결 코드가 없다. 이 도구들은 레지스트리 토큰을 쓰고 계정 세션을 쓰지 않는다. |
| 테스트 | 있음 | 서버는 `AccountActionProofDBTests`, `AccountCredentialHTTPDBTests`, `AccountCredentialContractTests`, `AccountCredentialRoutingTests`, `AccountSocialLinkDBTests`, `AccountSocialProofDBTests`, `AccountSSOProofHTTPDBTests`, `AccountPasskeyProofDBTests`, `AccountPasskeyRegistrationContextTests`, `AccountTeamSecurityDBTests`다. 웹은 `web/e2e/account-methods.spec.ts`와 `web/e2e/account-team.spec.ts`다. |
| fixture | 있음 | 서버 시험은 합성 IdP와 격리 DB를, 웹 시험은 `web/e2e/mock-api-server.mjs`를 쓴다. `account-methods.spec.ts`는 거부 화면만 다루고 증명을 발급하지 않는다. |
| 운영 문서 | 일부 | 새 설정은 없다. 공급자 등록과 시크릿은 [#589 운영 연동 준비](social-login.md#운영-연동-준비)를 따른다. 실제 공급자를 연결한 운영 확인은 미확인이다. |

## 동적 검증 계획

- 두 사용자·동일 email/subject, 연결 경쟁·callback 재전송·타브라우저·잘못된 동작/대상·기한 만료.
- 연결 네트워크 대기 중 password reset/비밀번호 변경/세션 회수/현재 자격 제거/클라이언트 설정 교체.
- unlink/패스키 삭제/비밀번호 삭제 동시 실행, 동일 사용자와 다른 사용자의 lock 구분, 최종 usable 최소 1개.
- disabled provider, 이전 RP 전용 패스키, 강제 SSO member/owner, 여러 강제 조직, 미검증 새 수단·복구 불가.
- 감사 저장 실패·세션 회전 실패에서 부분 변경 없음, 실패/충돌 감사의 지속성.
- 3언어·두 테마·390/1280 위험 상태, 키보드/터치/늦은 응답·새로고침·직접 URL·뒤로가기.
- 격리 DB/IdP fixture와 실제 IdP·메일·복구 실증을 분리하고 실행·실패·skip·종료 코드·회수 부재를 기록한다.

## 남은 조사

재인증의 구체 persistence/API, SSO 재인증 경로와 인증 시간의 증명, 남은 수단을 검증하는 제거 UX,
owner 긴급 조건과 MFA 해제, 실제 provider 동의 철회 의미, 현재 계정/보안 시안 전체 흐름을 확정해야 한다.
현재 Playwright로 본 계정 설정 초기 화면과 전역 보안 대시보드 관찰을 전체 연결 UI 부재의 증거로
확대하지 않는다. 아직 이 조사만으로 #590 수용 기준을 체크하거나 이슈를 닫지 않는다.

## 추가 저장소·binding 실측

`AuthenticationChallenge.swift:5–15`에는 user, tokenHash, bindingHash, purpose,
passwordHash snapshot, expiresAt, attempts가 있으며 동작 대상·현재 세션·설정 revision 등을
담는 context 컬럼은 없다. 저장소 재사용을 선택해도 필요한 binding을 생략할 수 없다.

`PasskeyController.issueChallenge:80–90`과 `consume:125–143`은 purpose가 register일 때만
브라우저 binding에 현재 세션 쿠키를 더한다. 새 purpose 문자열만 전달해 재인증으로 사용하는
방법은 #590의 세션·동작 binding을 충족하지 않는다. 공개 authenticate는 userID=nil의 로그인
challenge를 소비하고 새 로그인 세션을 발급하므로 현재 계정의 일회성 민감 동작 증명과도 다르다.

현재 저장소에 additive context를 추가하는 방법과 새 전용 시도 테이블을 두는 방법을 비교한다.
선택 기준은 기존 로그인/등록/TOTP의 목적 분리, 사용자 lock 순서, 복구 시 일괄 증명 폐기,
동작/대상/세션/현재 자격 snapshot, 외부 provider 호출 전 소비와 이후 최신 상태 확인이다.
기존 passwordHash 필드에 임의 JSON을 넣거나, 기존 로그인 callback의 새 사용자 생성·signup 정책을
계정 연결 정책으로 재사용하지 않는다. 가입이 닫혀 있어도 기존 계정의 명시적 연결과 새 가입은 다르다.

## 저장소 선택과 다음 구현 순서

에이전트가 세션 위임 범위에서 다음 구현 방향을 선택했다. 사람의 formal approval을 뜻하지 않는다.
현재 데이터 구조와 기존 보안 수단의 폐기 경로를 재사용하고, 목적·권한 경계는 새로 검증한다.

| 선택지 | 장점 | 비용·주의 | 판단 |
|---|---|---|---|
| AuthenticationChallenge에 nullable 암호화 context 추가 | 기존 user FK cascade, token_hash unique, 만료 인덱스와 비밀번호 변경의 일괄 삭제 경로 재사용 | 복구 경로에는 별도 회수 추가가 필요하다. 기존 purpose의 소비 규칙을 범용으로 취급하면 안 된다. 새 목적과 actor/session/action binding이 필수다. | 우선 구현한다. 기존 행은 NULL을 유지하는 additive migration이다. |
| 전용 재인증/연결 시도 테이블 | 기존 로그인·TOTP 모델과 분리하기 쉽다. | 사용자·만료·회수·고유 토큰 구조와 복구 경로를 여러 곳에 다시 구현해야 한다. | 첫 선택이 필수 분리·동시성 검증을 충족하지 못할 때 재검토한다. |

`CreateAccountTeamSecurity.swift:42–56`에서 token_hash unique, attempts 0~5 제약과 만료 인덱스를
확인했다. context에는 원문 비밀번호·OTP·provider access/ID token을 넣지 않는다. action/target,
현재 계정·세션·브라우저, origin, 현재 자격 snapshot, 설정 revision, 기한과 흐름 단계를 암호화해 묶는다.
기존 purpose의 context 없는 행을 새 재인증으로 해석하는 fallback은 만들지 않는다.

구현은 (1) 용어/저장소·암호화 context와 제약 테스트, (2) 공통 usable 판정·일회성 동작 증명,
(3) 기존 수단별 새 재인증과 provider 연결/해제, (4) 기존 자격 변경의 공통 보호와 세션·감사,
(5) OpenAPI/생성 타입·웹·시안·알림, (6) 격리 통합·실제 외부 전제·운영 회수 순서다.

공통 user lock을 유지하되 provider 네트워크 호출은 밖에서 수행한다. callback 이후에는 현재
세션·자격·정책·설정과 대상 소유권을 다시 검사한다. 링크에서 #589의 proof 검증은 재사용하지만
새 사용자 생성·email 충돌·signup 판단을 하는 전체 로그인 callback은 재사용하지 않는다.
가입이 닫혀 있을 때 기존 계정의 명시적 연결을 신규 가입으로 취급하지 않는다.

현재 동작 대상에 묶인 증명을 우선하며, 제거 후 남는 수단으로 확인할 수 없는 상태를 단순 DB 개수로
덮지 않는다. 새 등록·제거 API를 열기 전 SSO member/owner와 긴급 경로, 복구와 설정 비활성화의
경합 표를 확정한다. 최신 별도 credential-policy 예외를 임의 만들어 기존 SSO를 우회하지 않는다.

## 제공자 권한 철회와 로컬 해제

[GitHub grant 삭제](https://docs.github.com/en/rest/apps/oauth-applications#delete-an-app-authorization)는
해당 사용자의 유효 access token과 앱 인증이 필요하고, 그 앱에 발급된 사용자 토큰 전체를 철회한다.
[Google token 철회](https://developers.google.com/identity/protocols/oauth2/web-server#tokenrevoke)도
토큰을 입력으로 받는다. 현재 서비스는 로그인 뒤 provider 토큰을 보관하지 않으므로, 로컬 identity
삭제만 수행하고 원격 grant까지 자동 철회했다고 표시하는 설계는 제외한다.

로컬 해제 완료 화면에는 서비스의 해당 로그인 연결이 제거됐음을 알리고, 별도로
[GitHub 애플리케이션 설정](https://github.com/settings/applications)과
[Google 연결 관리](https://support.google.com/accounts/answer/13533235)를 안내한다.
Google Account Linking 제품의 역방향 연동 규약을 현재 Google OIDC 로그인 계약으로 혼동하지 않는다.
외부 grant를 제거해도 서비스 데이터가 자동 삭제되는 것은 아니다. 원격 철회를 위해 불필요하게
장기 access/refresh token 저장을 새로 도입하지 않는다.

## 저장소 확장 진행 기록

`AddAuthenticationChallengeContext`는 55번째 additive migration이며 기존 54개 순서를 보존한다.
nullable binary context만 추가하고 기존 행의 목적·토큰·만료·사용자를 갱신하지 않는다.
컬럼과 모델, 기존 행 보존·바이너리 왕복·revert 회귀 테스트를 구현했다.
아래 실행 결과는 저장소 묶음의 검증이며 새 재인증 기능 전체의 완성을 뜻하지 않는다.

위 저장소 묶음은 이후 `2fac0a3`에 커밋했다. Linux Swift 6.1의 테스트 포함 전체 빌드와 선택 회귀
검사가 성공했다. XCTest 99개 중 Mailpit 미활성 전제 1개를 skip하고 실패 0개,
Swift Testing 39개를 통과했다. 새 PostgreSQL migration 보존/왕복/revert 테스트도 실제 실행했다.
SwiftFormat 0.62.1의 서버 전체 검사(기존 설정 제외 2개)와 변경 파일 5개 검사는 exit 0이다.
전체 서버 테스트 실행·Mailpit 전달·새 연결 기능 수용으로 확대하지 않는다.
동결한 소스 hash를 재대조하고 소유 컨테이너·원격 root·로컬 stage 회수 후 부재를 확인했다.
근거: `.agent/all-issues-execution/590-storage-acceptance.json`과 해당 빌드/테스트/포맷 원장.
아직 기능 브랜치에만 있으며 develop/main 통합·배포는 수행하지 않았다.

revert는 challenge 행을 보존하지만 context 값은 삭제한다. 새 목적을 실제 사용하게 되면 먼저
신규 동작을 중지하고 관련 미완료 증명을 회수한 뒤 구 버전 복귀/컬럼 제거를 수행해야 한다.
암호화 payload 없이 기존 purpose나 세션만으로 새 동작을 재개하는 rollback fallback은 금지한다.
새 모델을 구 스키마에 먼저 배포하지 않는다. 혼합 버전·순서 검증은 후속 동적 수용 항목이다.

복구 경로 추가 실측: `FluentAccountActionStore.resetPassword:59–89`는 user lock 아래 비밀번호 변경,
세션·SSOIdentity·SocialIdentity 폐기를 수행하지만 AuthenticationChallenge를 직접 삭제하지 않는다.
기존 pending TOTP는 passwordHash snapshot을 비교한다. 이 보호가 모든 새 동작 context를 자동으로
회수한다는 뜻은 아니다. #590 연결/재인증 API 도입 전 복구 시 일괄 폐기와 callback의 현재 세션·자격
재확인을 추가하고, 다른 사용자 challenge 보존과 감사 실패 rollback을 함께 테스트해야 한다.

## 계정 화면의 상태·행동 계약

다음은 구현 전 상태 계약이며, 시안이나 제품에서 이미 동작한다는 의미가 아니다.
현재 계정 화면과 Object DS 컴포넌트를 재사용하며 provider subject·원문 code·토큰을 표시하지 않는다.

| 상태 | 안내 의미 | 가능한 행동·복귀 |
|---|---|---|
| 연결 시작 | 현재 계정 확인 뒤 새 제공자 계정을 확인한다. | 기존 수단 재인증 선택. 취소는 계정 화면으로 복귀하고 기존 자격을 보존한다. |
| 제공자 확인 중 | 현재 연결 시도를 처리 중이다. | 중복 제출을 막는다. 돌아오거나 늦게 도착한 응답은 현재 actor·시도에 맞을 때만 반영한다. |
| 제공자 취소 | 연결을 완료하지 않았다. | 명시적 재시도 또는 계정으로 복귀. 자동 redirect·자동 재연결은 하지 않는다. |
| 다른 계정과 충돌 | 이 연결을 현재 계정에 추가할 수 없다. | 기존 계정으로 로그인하는 안전 경로. 상대 계정 식별자·email·소유자를 공개하지 않는다. |
| 재인증/시도 만료 | 확인 시간이 지나 다시 인증해야 한다. | 새 증명부터 재시작한다. 오래된 제거/연결 동작을 로그인 직후 자동 실행하지 않는다. |
| 마지막 사용 가능 수단 | 이 수단을 제거하면 현재 정책에서 로그인할 수 없다. | 다른 수단을 먼저 등록·검증한다. 아직 확인하지 않은 수단은 개수에 넣지 않는다. |
| SSO 정책 제한 | 조직 정책을 충족하는 인증이 필요하다. | 정책을 우회하는 로컬 증명을 제안하지 않는다. 실제 지원하는 SSO/긴급 경로와 별도 복구 안내를 구분한다. |
| 복구 경로 없음/제공자 비활성 | 지금 사용할 수 있는 확인 경로가 없다. | 제거를 거부하고 기존 자격을 유지한다. 실제 활성화된 복구·문의 경로만 제시한다. |
| 해제 완료 | 서비스의 해당 로그인 연결을 제거했다. | 남은 수단·세션 상태를 새로 조회한다. 제공자 권한 관리는 별도 링크이며 계정 삭제와 구분한다. |

세션/계정 변경·권한 회수·다중 탭·새로고침 때 오래된 성공/실패·재인증 증명을 재사용하지 않는다.
계정 화면 복귀 URL은 서버의 고정 allowlist로 추가하며 임의 returnTo나 외부 URL을 받지 않는다.
새 연결·제거·실패 안내는 ko/en/ja로 같은 의미를 유지하고, 상태 변경에 초점·라이브 안내를 맞춘다.

## 화면 조합 검증 기록

계정 화면의 로그인 수단 상태를 언어(ko·en·ja), 테마(dark·light), 크기(390×844·1280×900)의 12조합에서 연다. 응답은 시험 안의 `page.route`와 `web/e2e/mock-api-server.mjs`가 만든다. 실제 공급자, SSO, 인증기의 근거가 아니다.

| 상태 | 실행 | fixture | 확인한 화면 | 기록 경로 |
| --- | --- | --- | --- | --- |
| 정상 목록 | 자동 | `account` 200에 상태를 덧씌움: 비밀번호, GitHub 연결, 패스키 2개 | 추가·변경·제거·연결·해제 버튼 활성 | `web/e2e/account-methods.spec.ts`의 `mock sign-in method screens {언어} {테마} {크기}` |
| 기존 수단 확인 | 자동 | 위와 같음 | 남길 수단으로 확인하라는 안내와 비밀번호 입력 | `web/e2e/account-methods.spec.ts`의 `mock sign-in method screens {언어} {테마} {크기}` |
| 제거 확인 | 자동 | `reauth/password` 200 | 확인 문구. 누르기 전 제거 요청 0건 | `web/e2e/account-methods.spec.ts`의 `mock sign-in method screens {언어} {테마} {크기}` |
| 마지막 수단 보호 | 자동 | `passkeys/{id}` DELETE 409 | 거부 안내, 확인 버튼 비활성, 제거 요청 1건 | `web/e2e/account-methods.spec.ts`의 `mock sign-in method screens {언어} {테마} {크기}` |
| SSO 제한(구성원) | 자동 | `account` 200에 상태를 덧씌움: `ssoEnforced`, SSO 연결 1개 | 정책 안내와 SSO 확인만 제공 | `web/e2e/account-methods.spec.ts`의 `mock sign-in method screens {언어} {테마} {크기}` |
| SSO 제한(소유자) | 자동 | `account` 200에 상태를 덧씌움: `emergencyMethodsRequired` | 긴급 수단 안내, 비밀번호 제거 비활성 | `web/e2e/account-methods.spec.ts`의 `mock sign-in method screens {언어} {테마} {크기}` |
| 복구 불가 | 자동 | `account` 200에 상태를 덧씌움: 재인증할 수단 없음 | 안내와 로그인 링크, 변경 버튼 비활성 | `web/e2e/account-methods.spec.ts`의 `mock sign-in method screens {언어} {테마} {크기}` |
| 공급자 복귀 뒤 추가 인증 | 자동 | `sessionStorage`의 공개 작업 정보, `?reauth=mfa` | 코드 입력과 버튼 세 개 | `web/e2e/account-methods.spec.ts`의 `mock sign-in method screens {언어} {테마} {크기}` |
| 재인증 거부 | 자동 | `reauth/password` 401, 403 | 거부 안내, 변경 요청 0건 | `web/e2e/account-methods.spec.ts`의 `{언어} account proof failures {테마} {폭}` |
| 만료되거나 맞지 않는 복귀 | 자동 | 작업 정보 없는 `?reauth=ready` | 만료 안내 | `web/e2e/account-methods.spec.ts`의 `{언어} account proof failures {테마} {폭}` |
| 연결 충돌 | 자동 | `?connection=conflict` | 충돌 안내 | `web/e2e/account-methods.spec.ts`의 `{언어} account proof failures {테마} {폭}` |
| 세션 회수 | 자동 | `account` 401 | 계정 화면과 입력값 폐기 | `web/e2e/account-methods.spec.ts`의 `{언어} account proof failures {테마} {폭}` |

거부 상태 네 행은 `d23ce86`의 [웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51640846650/job/159623675324)에서도 12건이 통과했다. 나머지 행은 새 시험이다. 2026-12-25에 `70b56d7` 위의 커밋 전 작업 트리에서 실행했고 마지막 전체 실행에서 모두 통과했다. 이 시험은 `b5489cb`로 커밋했고 [`c452590` 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51705469165/job/159836975400)에서도 모두 통과했다. 도구 버전과 판정 항목은 [수용 원장](../p4-validation/acceptance-ledger.md#화면-시험의-실행-조건)에 있다. 수동 확인은 이 기록에 없다.

제거 거부 화면과 추가 인증 단계의 나란한 두 버튼은 `AccountMethods.tsx`에서 간격을 넣었다. 두 간격을 하나씩 빼고 실행하면 이 시험 12건이 모두 실패한다.

## 계정 시안 후보 v2: 2026-11-15

Playwright로 Claude Design을 직접 제어했다. Opus 5.5 Low를 확인하고 모델 변경 창의
Change effort를 눌렀다. 현재 계정 화면에 로그인 수단 카드와 확인·연결·해제·거부 상태를 추가했다.
기존 비밀번호에는 required만 적용하고, 새 비밀번호는 12~256자 입력 안내를 사용한다.
마지막 수단, 이미 연결됐지만 비활성인 provider, 이전 RP 패스키와 확인 수단 0개를 구분한다.
동작은 합성 데이터로만 수행하며 실제 IdP·인증기·계정 검증을 뜻하지 않는다.

원본 후보 ZIP은 `.design-reference/590-account-connections/claude-design-v2.zip`에 보존했다.
SHA-256: `512a6a9cb71e73056b748ff0c478f8baccc4bc8f6ade751d49ff891bc26d690f`.
#589 v2(`bfd28ecdaf6772e1ac502d4d62504fca9e25cc103ca6b7447f1733bcbf9845e6`)와 비교해
파일 추가·삭제는 없으며 thumbnail과 주 HTML만 바뀌었다. HTML diff는 계정 마크업·기존 계정 행
정리·계정 전용 상태의 3개 hunk다. 다른 화면의 실행 검증을 새로 완료했다는 의미는 아니다.

ko/en/ja × dark/light × 1280×900/390×844에서 정상 목록·기존 수단 확인·마지막 수단 거부·
복구 수단 없음·SSO 제한·제공자 대기 72개 조합을 검증하고 각각 캡처했다.
가로 넘침 없음, current-password의 임의 하한 제거, 확인 수단 선택, 마지막 수단/확인 수단 0개 거부,
SSO 로컬 행동 차단, 대기 중 4개 목록 행동 disabled를 확인했다.
별도로 Escape 뒤 원래 버튼 초점 복귀, pending 취소 가능과 44px 버튼 높이를 확인했다.
대표 한국어 다크·일본어 라이트 모바일 캡처를 직접 열어 확인했다.

일본어 1차 검사는 카드 밖 기존 계정 삭제의 같은 `削除` 라벨까지 집계해 실패했다.
DOM으로 카드 안 0개·카드 밖 1개임을 확인하고 로그인 수단 카드로 측정 범위를 수정한 뒤
3언어 72개 전체를 다시 통과했다. 제품 동작이나 기대 기준을 완화한 것이 아니다.

근거: `.agent/all-issues-execution/590-prototype-{ko,en,ja}-matrix-v2.json`,
`590-design-export-v2.json`과 `.design-reference/590-account-connections/captures/`.
ZIP·캡처·로컬 원장은 커밋하지 않는다. 이 후보의 오프라인 재현, 취소·충돌·만료 전체 여정,
제품 API/웹 적용·메일·실제 공급자 검증은 아직 미완료다. #590 수용 완료로 표시하지 않는다.
시안의 프로필·상대 시각·수단 목록은 예시이며 실제 제품에서는 API의 검증된 값만 표시한다.
확인 UI의 후속 경계: 비밀번호/기존 provider 증명에 현재 계정의 TOTP가 필요한 경우를 실제 서버
계약과 맞춰 추가해야 한다. UV 패스키·강제 SSO/owner 긴급 조건을 동일하게 취급하지 않는다.
현재 후보의 모의 확인 버튼을 기존 MFA를 생략해도 된다는 인증 정책으로 사용하지 않는다.

## 동작 증명 구현 초안과 SSO 후속 경계

저장소 확장 뒤 작업 중인 코드에는 별도 account-challenge HKDF/AES-GCM 영역,
사용자·challenge·목적 AAD, 4KB 이하 context, intent·동작·세션·브라우저·origin과
최대 300초 기한을 검증하는 codec을 추가했다. 현재 비밀번호/TOTP 증명과 공통 증명 소비·
수단 보호·세션 회전·감사 트랜잭션을 구현 중이며 아직 HTTP 진입점은 연결하지 않았다.
이 초안의 Linux 테스트 포함 빌드·선택 DB/인증 회귀는 별도로 실행 중이고,
SwiftFormat 0.62.1 서버 전체/변경 10개 파일 검사는 exit 0이다. 이 상태를 실행 수용으로 세지 않는다.

재인증·로그인·TOTP 비활성화는 실패 횟수·잠금을 공유하도록 수정 중이다.
일반 실패는 카운터와 거부 감사를 커밋한 뒤 응답한다. 강제 SSO owner의 긴급 로그인에
필요한 TOTP는 제거하지 않으며 정책 거부는 403으로 유효한 세션과 구분한다.
복구 시 user별 challenge도 삭제하도록 보완하고, 다른 사용자 및 소비 표시된 시도의
보존/회수 범위를 테스트에 추가했다. 경합·감사 실패·세션 생성 실패·동작 중 만료 테스트도 작성했다.

다음 항목은 같은 #590의 미완료 범위다. 수용 기준에서 빼거나 별도 완료로 이연하지 않는다.

- 구체 동작별 감사 이름과 안전한 대상 ID, 공개 API/생성 타입·쿠키·CSRF·메일·웹 호출부.
- 실제 UV 패스키 및 기존 provider 신원 검증을 통한 증명 발급, source와 새 연결 대상 증명 분리.
- provider callback 전에 삭제하는 대신 한 번만 claim한 행을 남기고, callback 최종 커밋 때
  아직 존재하는지 확인하는 흐름. 외부 요청 중 복구/자격 변경의 일괄 삭제가 이미 메모리에 읽은
  요청까지 무효화해야 하므로 이 생존 확인을 생략하지 않는다.
- 유효한 SSO 증명의 처리. SSOIdentity 행만 세거나 강제 SSO를 일률적으로 제외하는 방식으로
  마지막 수단 보호를 수용 완료하지 않는다. 기존 전체 조직 강제 정책과 owner 긴급 경로를 지킨다.

[OpenID Connect Core 1.0](https://openid.net/specs/openid-connect-core-1_0.html#AuthRequest)는
`max_age`와 `auth_time`을 연결한다. SSO 재인증에서는 새 토큰 발행 시각만으로 실제 인증 시각을
대체하지 않는다. [SAML 2.0 Core](https://docs.oasis-open.org/security/saml/v2.0/saml-core-2.0-os.pdf)의
ForceAuthn과 AuthnInstant도 함께 대조한다. 이는 #590 후속 적용 근거이며 현재 로그인 코드를
그대로 재인증으로 인정하거나, 정상 SSO 세션 재사용 자체를 취약점으로 판정하는 근거가 아니다.

현재 OIDC callback은 로그인 시도를 소비한 뒤 login finish로 진행한다.
SAML ACS는 전용 `swr_saml` 쿠키와 서명을 검증한 뒤 로그인하며, 이 쿠키는 SameSite=None이다.
계정 재인증에서 기존 host-only Lax 세션 쿠키까지 완화하지 않는다. SAML POST 검증 후 안전한
GET 완료 단계에서 현재 계정·세션·브라우저와 생존하는 claim을 확인하는 방법을 검증한다.
상대 IdP에서 돌아온 사실만으로 현재 브라우저의 계정 변경 여부를 추정하지 않는다.

## 증명 코드 첫 실행과 재검증

첫 실행 `sr590-proof-native-35133bb810f3`의 테스트 포함 빌드는 exit 0,
Swift Testing 48개는 통과했다. XCTest는 115개 중 1개 skip, 실패 19건(예상 밖 14건)으로
exit 1이므로 수용하지 않았다. 성공 근거인 저장소 확장 `2fac0a3`과 구분한다.

감사 실패 fixture는 시험할 Database context를 만든 뒤 middleware를 등록해 의도한 실패가
주입되지 않았다. 설치된 FluentKit의 Databases 구성/context 생성 코드를 확인하고 시험 저장소를
주입 뒤 생성하도록 수정했다. rollback 기대값은 유지한다. 성공 감사도 link/unlink·비밀번호·
패스키 동작별 이름과 안전 식별자로 구분하고, mutation 중 예외는 rollback 뒤 별도 거부 감사로 남긴다.

검토 중 proof보다 현재 세션이 먼저 만료되는 경계를 추가했다. mutation 뒤 세션도 다시 검사하고,
세션 50초·proof 300초·작업 중 clock 100초 전진의 결정적 회귀로 만료 세션 회전을 차단한다.
이 변경과 fixture 수정은 재검증 중이며 아직 통과했다고 표시하지 않는다.

마지막 14건은 PostgreSQL `57P03 / recovery mode`가 관찰됐다. 보조 DB 로그·메모리 상태를
삭제 전에 보존하지 못해 원인은 아직 확정하지 못했다. journal 조회는 timeout,
비대화형 dmesg는 권한 부족, 남은 Docker event에는 관련 항목이 없었다.
원인을 OOM이나 제품 오류로 단정하지 않는다. 다음 실행은 기존 PostgreSQL 384MiB 한도와
테스트 기준을 유지하며, 정리 전에 DB 로그·cgroup memory events/peak·파일시스템을 보존한다.
첫 실패 실행의 소유 컨테이너·임시 root/stage 부재는 확인했다.

## MFA 정렬 시안 후보 v3

원본: `.design-reference/590-account-connections/claude-design-v3.zip`.
SHA-256: `bfb3cf6734e460595b83594233f90ebb02f3aa19902844e94a38fd4d0a9c4f92`.
v2 대비 파일 추가·삭제는 없고 thumbnail과 주 HTML의 계정 영역만 변경했다.
기존 provider 확인 뒤 별도 계정 MFA, 비밀번호와 등록 MFA 조합, UV 패스키·MFA 미등록을 구분한다.
OTP는 required·숫자 6자리·one-time-code이고 잘못된 문자를 자동 삭제하지 않는다.
복구 코드에는 숫자 패턴을 적용하지 않으며 autocomplete off와 입력 정리를 확인했다.

[W3C radio 패턴](https://www.w3.org/WAI/ARIA/apg/patterns/radio/)을 대조해 방향키가 동작하지
않던 확인 수단 그룹을 교정했다. Home/End·4방향키의 선택/초점 이동, 한 개 tab stop,
source 변경 시 입력 정리를 실제 확인했다. 처음의 잘못된 XPath 및 초점 갱신 전 측정은
측정 코드 문제로 분리하고 선택과 초점이 모두 갱신된 뒤 확인했다.

3언어·2테마·1280×900/390×844의 6개 상태, 72개 조합을 다시 통과했고
v2 캡처를 덮지 않고 `captures-v3/`에 보존했다. 별도로 한국어 desktop에서
기존 GitHub 모의 확인→필수 MFA→새 Google 확인을 점검했으며 차단한 OAuth 경로 요청은 0개였다.
일본어 라이트 모바일 MFA 캡처를 직접 열어 확인했다. 근거는 `590-design-export-v3.json`과
`590-prototype-{ko,en,ja}-matrix-v3.json`이다. 실제 IdP·인증기·전체 여정·오프라인 재현 및
제품 API 적용 완료를 뜻하지 않는다. 계정 시안과 서버 모두 최종 #590 수용은 미완료다.

## 소유자 긴급 로그인 수단 보존 정책 확정

사용자는 비동기 질문에 ‘긴급 로그인 수단 유지’를 선택했다. SSO를 강제하는 조직의 소유자는
비밀번호와 인증 앱을 제거할 수 없다. 다른 로그인 수단이 있어도 이 정책을 우회하지 않는다.
기존 비밀번호 변경과 인증 앱 교체는 긴급 접근이 끊기지 않는 별도 검증 절차로 구분한다.
정책 거부를 마지막 수단 부족이나 세션 만료와 혼동하지 않도록 API와 화면에서 안내한다.
질문 직후 최대 12시간 sleep을 호출했고, 실제 답변으로 대기가 끝났다. 무응답 승인은 없었다.

두 번째 증명 실행은 빌드 exit 0, Swift Testing 48개 통과였지만 XCTest 116개 중
1개 skip, 예상 밖 실패 15건으로 exit 1이다. 수정한 감사 rollback 검사는 통과했다.
PostgreSQL 로그에서 `pg_wal/xlogtemp` 쓰기 중 `No space left on device`와 PANIC을 확인했다.
cgroup의 oom/oom_kill은 0이므로 OOM 종료로 기록하지 않는다. 일회용 tmpfs는 정리 전 96%였다.
테스트 기대값과 메모리 한도를 유지하고 WAL 보관 크기를 제한한 fixture로 재검증한다.
정리 명령 관찰 timeout 뒤 다시 조회해 남은 소유 자원을 회수한다. 확인 전 완료로 세지 않는다.

## 다섯 번째 격리 실행 중간 결과

Linux Swift 6.1의 고정 소스 테스트 빌드는 exit 0으로 끝났다. 이어 실행한 선택 XCTest는
123개, skip 1개, 실패 2건(예상 밖 1건)으로 exit 1이다. 두 실패는 같은 HTTP 테스트에서
`application/problem+json` 응답을 미등록 Content 디코더로 읽을 때 발생했다. 응답을 JSON으로
직접 읽도록 고쳤으며, 예상 상태 코드와 마지막 로그인 수단 문제 유형은 유지한다.
Swift Testing 48개는 통과했다. 전체 서버 스위트나 실메일 전달의 성공으로 확대하지 않는다.

증명 저장소 8개, 패스키 증명 2개, 강제 SSO 소유자의 비밀번호·인증 앱 유지와 긴급 로그인
검사는 통과했다. 소셜 재인증에는 사용자·브라우저·세션·공급자·설정 revision·동작·시도 바인딩,
현재 연결된 subject 확인, 일회용 claim과 MFA 단계를 추가했다. 기존 로그인과 공급자 토큰·서명
검증 코드를 공유한다. 계정 재인증 경로에서 신규 사용자 생성·이메일 병합·로그인 세션 발급은 하지 않는다.

새 소셜 테스트는 이메일만 같은 미연결 subject, 다른 브라우저·공급자, 재사용 콜백,
공급자 응답 중 시도 폐기, 필수 MFA와 기한 연장 금지를 포함한다. 이 추가분을 포함한 수정본의
Linux 테스트 빌드는 exit 0이다. 영향 범위 재검증은 XCTest 28개와 Swift Testing 11개 모두
실패·skip 없이 exit 0으로 끝났다. 앞선 실패 실행은 그대로 보존한다. 이를 전체 스위트 통과로
합산하지 않는다. 현재 수정본의 SwiftFormat 0.62.1 검사는 서버 501개 후보 중 설정상 제외 2개,
변경 파일 사본 21개에서 수정 필요 0개로 끝났다.

실행별 로그와 소스 해시를 보존한 뒤 소유 컨테이너 3개, 원격 실행 디렉터리와 로컬 준비 디렉터리를
회수하고 부재를 재조회했다. 기존 공용 SDK·pnpm 도구 자원은 보존했다. 근거는 로컬의
`590-proof-validation-acceptance.json`, `590-proof5-native-state.json`, `590-proof5-test4.log`다.

후속 수용에는 새 identity 연결, 기존 자격 변경 호출부와 화면, SSO 재인증, 정책 변경과 자격 삭제의
경합, 전체 계약·CI·실제 공급자·운영 검증이 남아 있다. 라우트는 아직 서비스 부팅에 등록하지 않았다.
SSO 로그인 성공이나 최신 `iat`만으로 새 인증을 증명하지 않는다. OIDC 재인증은
[OpenID Connect Core](https://openid.net/specs/openid-connect-core-1_0.html#AuthRequest)의
`max_age`와 서명된 `auth_time` 검증을 기준으로 구현한다.

## 신규 소셜 연결 구현과 커밋 경계

`AccountSocialLinkController`는 현재 계정 증명과 새 공급자 확인을 분리한다. 연결 시작은 증명을
소비하지 않으며, 기존 증명 기한 안에서만 새 PKCE 시도를 만든다. 콜백은 같은 계정·세션·브라우저·
작업·공급자 revision·증명을 다시 검사한다. `socialLink` 암호화 목적과 proof hash를 묶어
새 계정 확인을 현재 계정 재인증으로 재사용하지 못하게 한다.

사용자 잠금 아래 공급자당 한 연결을 확정하고, provider/issuer/subject 고유 제약과 기존
`ON CONFLICT ... DO NOTHING RETURNING` 패턴으로 두 사용자에게 같은 identity를 붙이는 경합을
거부한다. 이메일이 같거나 달라도 사용자 병합과 로컬 이메일 인증은 하지 않는다. 성공 시 identity·
감사·증명 폐기·세션 회전을 함께 커밋한다. 취소와 충돌은 기존 자격과 세션을 보존한다.

이 연결 범위의 첫 Linux 실행은 XCTest 137개 중 실메일 전제 skip 1개, 실패 0개와
Swift Testing 48개 통과였다. 이후 마지막 성공 감사 저장 중 시각을 전진시키는 검사에서
증명 만료와 기존 세션 만료가 커밋될 수 있는 두 경우를 재현했다. 이 실패는 미배포 작업 브랜치의
증명 처리부에 한정한다. 기존 세션 만료 시각을 보존하고, 모든 DB 기록 뒤 두 기한 중 이른 시각을
다시 검사하도록 수정했다. 수정본 Linux 테스트 빌드와 관련 회귀는 exit 0이다.
XCTest 139개 중 실메일 전제 skip 1개, 실패 0개와 Swift Testing 48개 통과를 확인했다.
추가한 CSRF·정확한 intent·기존 공급자 연결 거부와 마지막 감사 뒤 만료 검사도 통과했다.

계약에는 소셜 재인증 시작·MFA 완료·신규 연결 시작을 추가하고 라우트 등록 대기 표시를 유지했다.
고정 SDK의 생성 명령 두 개, 웹 영향 범위 69개 테스트, `next typegen`과 전체 TypeScript 검사,
전체 웹 lint가 통과했다. 웹 실행 자원과 서버 실행의 소유 컨테이너 3개·원격/로컬 준비 디렉터리를
회수하고 부재를 확인했다. 중간 실패와 최종 통과 로그, 소스 해시는 모두 보존했다.
이 결과는 frozen install·전체 웹 스위트·프로덕션 빌드·E2E·CI를 대신하지 않는다.
현재 계정 화면과 실제 서비스 부팅의 라우트 통합, SSO 증명과 실제 공급자 검증은 남아 있다.

승인 시안 v3 ZIP의 sha256을 다시 확인했다. Claude Design 재진입 시 모델이 Opus 5.5 Medium으로
표시되어 Low를 선택하고 `Change effort` 확인 창을 눌렀다. 최종 Low 표시를 확인했으며 새 프롬프트
전송과 시안 파일 개정은 하지 않았다. 다음 시안 개정 전에도 모델과 확인 창 적용 상태를 다시 확인한다.

## 비밀번호·패스키 변경 연결 작업

`AccountCredentialController`에 증명을 소비하는 비밀번호 설정·변경과 소유 패스키 삭제 처리를
추가했다. 현재 비밀번호를 다시 받는 방식으로 우회하지 않으며, 비밀번호 없는 계정도 기존 패스키로
현재 계정을 증명한 뒤 새 비밀번호를 설정할 수 있도록 구성했다. 비밀번호 정책은 기존 12~256자와
blocklist를 유지한다.

신규 키 등록은 `passkeyRegistration` 암호화 목적을 분리하고, 현재 증명의 hash·intent·세션·브라우저·
origin·RP·기한에 묶는다. 등록 시작에서 증명을 보존하고 사용자 확인(UV)을 요구한다. 등록 완료는
일회용 시도를 claim한 뒤 검증하고, 마지막 거래에서 증명을 다시 확인해 키·감사·세션 회전을 함께
반영한다. 기존 보안 수단 추가 알림은 커밋 뒤 전달하며 알림 실패로 이미 완료한 등록을 되돌리지 않는다.

해당 처리들은 아직 실제 부팅의 기존 경로와 교체하지 않았다. 기존 등록·비밀번호·삭제 호출부와
화면 전환을 함께 수행해야 한다. 임시로 비밀번호만 받는 fallback을 새 처리에 넣지 않는다.
웹에는 공유 인증기 생성 함수를 추출하고, 신규 호출은 intentID만 사용하도록 분리했다.
기존 등록 함수의 wire 동작은 실제 호출부를 교체할 때까지 보존한다.

소프트웨어 ES256 인증기의 등록→실제 서명 로그인, 다른 사용자 키 삭제 거부, 잘못된 intent·브라우저·
origin·UV, 증명 회수, 감사 실패의 보존 검사를 작성했다. 첫 Linux 빌드의 throws 표기 누락은
한 파일에서 수정했고 증분 테스트 빌드는 exit 0이다. 관련 DB 실행은 XCTest 146개 중
실메일 전제 skip 1개, 실패 0개와 Swift Testing 48개 통과로 exit 0이다. 신규 자격 처리의
핵심 검사 10개도 통과했다. 소프트웨어 인증기 결과를 실제 기기나 실제 공급자 검증으로 표시하지 않는다.
웹 영향 범위 73개 테스트와 타입·프로젝트 lint 명령, API 타입 생성 두 개는 통과했고 웹 실행 자원은
회수했다. 이 저장소의 `pnpm run lint`는 `next typegen && tsc --noEmit`이며 ESLint 실행으로
표시하지 않는다. 서버 소유 컨테이너 3개와 원격/로컬 준비 디렉터리도 회수하고 부재를 확인했다.
실제 공급자·인증기·화면·기존 경로 교체·SSO 통합·전체 CI·운영 검증은 남아 있다.

## SSO 소유자 긴급 수단과 신규 활성화 조건

사용자는 강제 SSO 소유자의 비밀번호·인증 앱 제거 금지를 선택했고, 이어 소유자 전원이 두 수단을
등록한 뒤 새 SSO 강제 활성화와 강제 조직의 새 소유자 지정을 허용하도록 결정했다.
에이전트가 채팅 결정을 대신 기록함(미인증). 기존 강제 조직은 자동 해제하지 않는다.
기존 설정 수정과 동일 소유자 역할 재저장은 유지하며, 신규 소유자 지정은 현 소유자와 대상자의
준비 상태를 함께 확인한다. 준비 부족은 409 `sso-emergency-preparation-required`, 검사 중 소유자
구성 변경은 409 `organization-owners-changed`로 구분한다. 비소유자의 설정 변경은 기존 403을 유지한다.

`SSOEmergencyPolicy`는 사용자 행을 UUID 순서의 `FOR NO KEY UPDATE`로 먼저 잠근다.
이후 기존 소유자 멤버십 잠금과 권위적 인가를 수행하고 소유자 구성을 다시 확인한다.
자격 변경의 사용자 `FOR UPDATE`와 직렬화하면서 감사 actor 외래키의 `KEY SHARE`는 허용하려는
순서다. 임의 대기·재시도로 경합을 숨기지 않는다. 동시성 검증은 아래 순차 검증과 별도다.

첫 정책 테스트에서 5개 중 4개 테스트가 실패했고, 17개 assertion으로 미준비 상태의 활성화·소유자
지정 허용을 재현했다. 수정 후 정책 5개와 관련 서버 회귀 85개가 실패 없이 통과했다.
비소유자 오류 응답을 보존하는 마지막 변경 뒤 Linux 테스트 빌드와 정책 6개도 실패 없이 통과했다.
SwiftFormat 0.62.1은 서버 507개 후보(설정상 제외 2개)와 변경 파일 4개에서 수정 필요 0개였다.
웹은 최종 안내 위치 기준 11개 파일·92개 테스트와 타입·프로젝트 lint 명령을 통과했다.
이 실행들의 소유 컨테이너·원격 및 로컬 임시 디렉터리는 회수하고 부재를 확인했다.
근거는 로컬 `590-admission8-progress.json`, `590-admission8-native-state.json`,
`590-admission9-web-state.json`이다. 전체 스위트·CI·운영 배포 결과로 확대하지 않는다.

Claude Design은 Opus 5.5 Low를 확인하고 SSO 폼과 준비 안내·거부 상태를 개정했다.
v5 ZIP sha256은 `27638343f42919970f671adefe09282def25f0a72fd0189a7400da2c6b652d59`다.
v3과 파일 목록은 같고 HTML과 thumbnail만 변경되었으며 다른 26개 파일은 동일하다.
기존 디자인 시스템은 유지했다. 실제 390/768/1280×844 iframe에서 3언어·2테마의 거부 상태
18개를 캡처했고, 가로 넘침 없이 입력값을 보존하는 것을 확인했다. 언어 변경 뒤 저장 버튼의
번역 완료를 확인한 캡처를 별도로 보존했다. 정상 저장 후 폼 종료와 비밀값 초기화도 확인했다.
이 결과는 제품 화면 비교·실제 API·최종 전체 ZIP 오프라인 수용을 대신하지 않는다.

추가 Linux 검증에서 준비 검사 동안 자격 변경의 사용자 잠금이 차단되고 감사 actor의 외래키 참조는
허용되는 것을 실제 PostgreSQL로 확인했다. 소유자 승격과 인증 앱 제거의 경쟁도 검사했다.
강제 조직 구성원의 인증 앱 제거는 기존 정책에서도 금지되므로, 이 테스트만으로 새 활성화 경합을
증명하지 않았다. 실제 SSO 활성화 HTTP 요청과 인증 앱 제거를 동시에 실행하는 검사를 추가했다.
이후 테스트 빌드와 정책·경합 검사 9개가 실패·skip 없이 통과했다. 중간 빌드의 XCTVapor 동기
오버로드 선택 오류는 closure에 `async`를 명시해 수정했으며 기대값·정책·시간 제한은 유지했다.

실제 Next 화면은 격리 mock API로 SSO E2E 27개를 통과했다. 새 18개는 3언어·2테마·
390/768/1280 폭에서 준비 부족 안내, 입력값 보존, 거부 뒤 미저장 상태, 강제 옵션 해제 후 저장과
비밀값 초기화를 확인한다. 첫 실행의 새 18개 실패는 Next route announcer와 SSO 오류를 함께
선택한 테스트 문제였다. `alert` 역할과 정확한 기대 문구를 유지하면서 SSO 안내로 대상을 좁혔다.
실제 390 캡처에서 새 안내 카드의 테두리 누락과 먼 오류 위치를 확인해 기존 카드 스타일과
저장 버튼 근처의 오류 배치로 정렬했다. 수정 후 27개 재검증도 실패·skip·flaky 없이 통과했다.

최종 제품 캡처는 전체 페이지 18개·위험 상태 viewport 18개·기존 화면 6개, 합계 42개다.
캡처 전송 한 건이 중단되어 같은 결과물을 원격 아카이브로 고정한 뒤 sha256과 42개 파일 수를
검증해 다시 가져왔다. 테스트를 재실행해 전송 실패를 숨기지 않았다. 제품 캡처와 시안은 별도
경로로 보존하며 실제 IdP 검증으로 표시하지 않는다. 웹 실행 컨테이너·공식 브라우저 설치 컨테이너·
원격/로컬 준비 디렉터리는 회수하고 부재를 확인했다. 서버 빌드 캐시는 다음 SSO 증명 구현에
재사용하려 했으나, 커밋 서명의 로컬 GPG 잠금 해제 대기가 발생해 서버 컨테이너 3개와 원격/로컬
준비 디렉터리도 회수하고 부재를 확인했다. `Operation cancelled`로 서명에 실패한 커밋을
생성 완료로 표시하지 않으며, 서명 설정을 임의로 끄지 않았다.

수용 근거는 로컬 `590-admission10-native-state.json`, `590-sso11-repo-e2e-sso-attempt4-result.json`,
`590-sso11-product-accepted-captures.json`, `590-sso11-view-runtime-state.json`이다.
계약에는 SSO 설정과 owner 승격의 409 조건을 명시했고, 고정 생성기 두 명령을 격리 실행해
API 타입을 갱신했다. 이 묶음도 #590 전체 수용·전체 CI·운영 배포 완료를 뜻하지 않는다.

사용자가 서명 재시도를 선택한 뒤 제품 파일 13개를 GPG 서명 커밋 `9cda6a0`으로 기록했고
서명을 검증했다. 생성 타입을 포함한 최종 웹 92개 테스트와 타입·프로젝트 lint 검사도 통과했다.
이 커밋은 아직 로컬에만 있으며 push·CI·배포로 표시하지 않는다.

## 남은 SSO 증명의 구현 경계

현재 `AccountCredentialSource`는 비밀번호·패스키·소셜만 지원하며 강제 SSO 구성원에게는
이 로컬 증명을 허용하지 않는다. 실제 계정 화면과 라우트 교체 전에 SSO 증명을 추가해야 한다.
기존 로그인 콜백의 JIT·새 세션 발급을 계정 변경 증명으로 재사용하지 않는다.

[OpenID Connect Core 1.0](https://openid.net/specs/openid-connect-core-1_0.html#AuthRequest)의
`max_age=0` 요청과 서명 검증된 `auth_time`을 사용한다. 토큰의 `iat`나 서비스 세션의 생성 시각은
사용자 재인증 시각을 대신하지 않는다. 누락·오래된 인증 시각은 거부한다.
[SAML Core 2.0 §3.4.1](https://docs.oasis-open.org/security/saml/v2.0/saml-core-2.0-os.pdf)의
`ForceAuthn=true`와 서명된 assertion의 인증 시각을 함께 검증한다. 기존 로그인에 새 필수 claim을
무조건 적용하지 않고, 계정 변경 재인증 흐름을 분리한다.

새 증명은 이미 연결된 SSO identity·조직·설정 revision·현재 세션·브라우저·동작·대상에 묶는다.
서명과 주체 일치 뒤에도 사용자 잠금 아래 멤버십·설정·identity와 만료를 다시 확인한다.
다른 조직의 강제 정책을 우회하거나, 이메일 일치로 새 identity를 연결하거나, 오래된 SSO 시도를
현재 계정의 새 증명으로 바꾸는 fallback은 만들지 않는다. 실제 IdP 검증은 여전히 별도 전제다.

## SSO 강제 중 추가 등록 정책 확정

사용자는 새로 재인증한 뒤 패스키·소셜 연결을 추가하는 안을 선택했다.
에이전트가 채팅 결정을 대신 기록함(미인증). 강제 조직 구성원은 새 SSO 재인증을 사용하고,
소유자는 허용된 SSO 또는 비밀번호와 인증 앱으로 다시 확인한다. 등록된 패스키·소셜 연결이
조직의 SSO 로그인 강제를 우회하는 수단이 되는 것은 아니다. 소유자의 비밀번호·인증 앱 유지와
신규 강제 활성화·소유자 지정 전 준비 조건은 그대로 유지한다.

이 결정은 초안과 시안의 일괄 추가 차단을 대체한다. 기존 패스키 등록 API가 허용하던 흐름을
제거하지 않으면서 새 동작 증명을 요구하는 방향이다. 먼저 소유자의 재인증 후 추가 허용과
일반 구성원의 로컬 비밀번호 증명 거부를 테스트로 고정한다. SSO 증명과 실제 화면 연결은
뒤이어 구현하며, 결정 기록만으로 해당 기능의 동적 검증 완료를 표시하지 않는다.

## 새 인증 시각 검증과 추가 허용 조건 검증

`OIDCIdentity.verifyFresh`와 `SAMLIdentity.verifyFresh`를 추가했다. 기존 서명·issuer·주체·nonce·
audience 검증 뒤에만 인증 시각을 사용한다. OIDC는 서명된 `auth_time`을 필수로 읽고, SAML은
서명된 assertion 안의 유일한 `AuthnStatement`에서 `AuthnInstant`를 읽는다. 기존 로그인 검증에
새 필드를 무조건 요구하지 않는다. 새 경로는 요청 시작부터 5분 이내와 30초 허용 오차를 검사하고,
미래 시각이 동작 증명의 수명을 늘리지 않도록 서버 현재 시각으로 상한을 둔다.

첫 선택 검증은 XCTest 44개 중 4개 assertion 실패, Swift Testing 13개 통과였다. 소유자 추가
허용의 2개 실패는 기존 일괄 차단 조건에서 재현했다. 나머지 2개는 SAML 정상 입력이었다.
기존 서명 검증은 통과하므로 단계별로 분리했고, Linux FoundationXML이 기본 네임스페이스 아래의
존재하는 속성을 `attribute(forName:)`으로 찾지 못하는 것을 같은 격리 SDK에서 재현했다.
속성 목록에는 `AuthnInstant`가 있으나 getter는 nil을 반환했다.

SAML 속성을 정확한 이름과 중복 여부로 읽는 공통 함수로 수정하고, 필수 속성과 선택 속성
`NotBefore`, `PrefixList`, `Format`, `Name`에 모두 적용했다. 이름이 비슷한 다른 네임스페이스의
속성을 대신 읽지 않는다. 유효한 기본 네임스페이스 입력을 받으면서 미래 `NotBefore`와 지원하지
않는 비어 있지 않은 `PrefixList`는 계속 거부한다. 서명 검증과 기존 파서 제한은 완화하지 않았다.

확정 정책에 따라 패스키·소셜 추가의 일괄 SSO 차단을 제거했다. 현재 사용할 수 있는 수단으로
새로 확인해야 하는 조건, 소유자의 비밀번호·인증 앱 보호, 비활성 제공자와 RP 조건은 유지한다.
소유자의 비밀번호·인증 앱 확인 후 추가 허용과 일반 구성원의 로컬 비밀번호 확인 거부를 검사했다.
수정본 Linux 테스트 포함 빌드와 XCTest 47개, Swift Testing 13개가 실패·skip 없이 통과했다.
SwiftFormat 0.62.1은 서버 509개 후보(설정상 제외 2개)와 해당 파일 8개에서 수정 필요 0개였다.
실패·진단·수정 실행은 `590-fresh13-evidence`, SDK 재현은 `590-fresh13-xml-attribute-diagnosis.log`에
보존한다. 새 SSO 계정 증명 프로토콜 처리부와 실제 계정 화면 연결은 아직 구현·검증 완료가 아니다.

## 계정 시안 v9의 범위

Claude Design은 Opus 5.5 Low를 매 전송 전에 확인했다. SSO 강제 중 새 재인증 후 추가 허용,
소유자 긴급 확인과 미등록 인증 앱의 제외, 키별 패스키 목록·대상 제거를 시안에 반영했다.
v9 ZIP sha256은 `3c01f944f372d81bcf7d37f0c099e1a13a9c947f5a32ff48309795871192dfad`이며,
HTML sha256은 `7f9c3924c84082705fb7c9a69b749a68c21131db3e0e317d79599e175ac2c335`다.
v5와 파일 목록은 같은 28개이고 HTML과 thumbnail 이외 26개는 동일하다. 원본은 커밋하지 않는다.

실제 큰 미리보기를 기준으로 키 목록, 강제 구성원, 준비된 소유자, 인증 앱 없는 소유자를
3언어·2테마·1280×900/390×844에서 확인했다. 키 목록 12개와 확인 패널 36개의 캡처를 남겼다.
처음 캡처에서 화면 아래로 벗어난 확인 패널은 중심을 맞춰 다시 캡처했으며, DOM 검사와 시각
프레이밍 결과를 구분한다. 준비된 소유자는 비밀번호 입력과 인증 앱 경로를 제공하고 복구 코드로
대체하지 않는다. 인증 앱 없는 소유자는 비밀번호 확인을 제공하지 않으며 유효 SSO도 없으면
작업을 시작하지 않는다. 새 비밀번호 입력은 취소 후 다시 열었을 때 비어 있음을 확인했다.

이 결과는 시안의 해당 상태 검증이다. 제품 계정 화면 적용, 전체 ZIP 오프라인 재현, 실제 IdP·
인증기·메일, 전체 필수 CI와 운영 배포를 대신하지 않는다. 다음 작업에서 현재 계정·세션·
브라우저·동작·대상에 묶인 SSO 증명과 실제 호출부를 연결한다.

## SSO 증명 처리부와 계정 상태 응답 검증

계정 SSO 재인증 처리부를 추가했다. OIDC는 PKCE·nonce·새 인증 시각과 이미 연결된 주체를
검사한다. SAML은 서명된 새 인증 결과를 먼저 보관하고 같은 사이트의 GET에서 원래 세션을
확인한다. 로그인·가입·이메일 병합이나 새 로그인 세션 발급으로 전환하지 않는다. 외부 IdP
호출 중 DB 잠금을 유지하지 않으며 설정·멤버십·주체가 바뀌면 동작 증명을 발급하지 않는다.

첫 빌드에서 SAML 공통 함수의 누락된 요청 매개변수를 수정했다. 선택 검증에서는 비활성화
준비 코드가 DB 제약을 위반한 원인을 확인하고 준비 코드만 수정했다. 별도 OIDC 회귀 테스트가
Unicode 정규화에 따른 issuer·audience·azp·kid 비교 차이 4개를 재현해 공유 함수를 정확한
UTF-8 비교로 바꿨다. 수정본 Linux 테스트 포함 빌드, XCTest 60개와 Swift Testing 10개가
실패·skip 없이 통과했다. 이 결과는 `590-sso14-verifier-acceptance.json`의 소스 상태에 한정한다.

그 뒤 계정 상태 응답에 사용자 ID, 수단별 재인증 가능 여부, SSO 강제와 소유자 긴급 수단
유지 조건을 추가했다. 기존 인가 함수를 사용하며 주체·issuer·인증서·토큰을 응답하지 않는다.
현재 멤버십으로 조직 이름을 조회하고, 제거된 구성원의 연결 기록이 남아 있어도 조직 이름과
재인증 가능 여부를 제공하지 않는다. 별도 DB 검증 1개와 해당 소스 빌드가 통과했다.

웹 본인 확인 패널과 공개 작업 정보의 저장·복원을 추가했다. 취소·사용자 변경·작업 변경 때
입력을 지우고 이전 요청을 취소하며 늦게 도착한 결과를 무시한다. 확인 패널은 계정 변경을
실행하지 않는다. Swift JSON UUID의 대문자 표기를 격리 SDK에서 확인했고, 브라우저 작업 ID와
비교가 어긋나는 실패 테스트 2개를 추가했다. UUID에만 대소문자 차이를 허용하도록 수정했으며
OIDC 주체나 토큰에는 적용하지 않는다. 수정본 웹 50개 테스트·타입 검사·lint가 통과했다.

복귀 시 기존 증명의 공개 메타데이터만 읽는 상태 조회를 추가했다. 계정·세션·브라우저·동작·
대상·출처를 다시 확인하며 증명을 소비하거나 만료를 연장하지 않는다. 이 경로를 포함한 최신
서버 선택 검증은 XCTest 62개·Swift Testing 10개가 실패·skip 없이 통과했다. 최종 계정 화면·전체 라우트 연결, 3언어 화면 대조, 전체 필수
검사·실제 IdP·인증기·CI·운영 배포는 아직 완료되지 않았다. 공개 계약은 핸들러 등록 전 상태를
유지한다. 이번 검증용 서버 컨테이너 3개와 로컬·원격 임시 자료는 회수하고 부재를 확인했다.

## 로그인 수단 화면 연결과 추가 API의 남은 조건

`AccountMethods`를 기존 계정 설정에 연결했다. 비밀번호 변경·제거, 키별 패스키 추가·제거,
소셜 연결·해제는 재인증 뒤 별도의 확인을 거친다. 외부 인증 복귀는 저장된 공개 작업 정보와
현재 계정을 확인하고 기존 증명 메타데이터만 읽으며, 복귀만으로 변경을 실행하지 않는다.
MFA 확인과 최종 변경도 분리했다. 같은 이름의 패스키는 실제 ID를 대상으로 처리한다.

계정 스냅샷이 다른 사용자에 속하면 화면을 숨기고 이전 입력·복구 정보·초안 보호 상태를
폐기한다. 요청 중 새로 편집한 비밀번호는 자동 재전송하지 않고 새 확인을 요구한다. 마지막
사용 가능 수단과 소유자의 비밀번호·인증 앱 제거는 UI에서도 제한하며 서버 거부가 최종 기준이다.
실패 시 목록을 먼저 지우지 않는다. 사용 가능한 확인 수단이 없으면 실제 로그인 페이지의
복구 진입점을 안내하며, 모든 계정에 조직 관리자가 있다고 가정하지 않는다.

초기 화면 검증에서는 기존 테스트가 재인증과 TOTP의 같은 이름 입력란을 함께 선택했다.
대화상자 안으로 조회 범위를 좁히고 nullable 타입 참조를 수정했다. 수정본은 격리 Linux 웹
검증 7개 파일·64개 테스트, 타입 검사·lint가 통과했다. 세 언어의 문구 42개를 맞췄고 추출한
문구 검사를 통과했다. JSON 직접 검사는 지원 확장자가 아니므로 검증으로 세지 않았다.
실제 브라우저 시각 대조·전체 웹 빌드/E2E의 완료를 뜻하지 않는다.

호출부 연결을 대조하며 소셜 연결 시작의 1곳과 패스키 등록의 2곳에 예전 SSO 일괄 차단이
남아 있음을 확인했다. 확정 정책대로 일반 구성원의 SSO, 소유자의 SSO 또는 비밀번호와
인증 앱 확인 뒤 추가를 허용하는 API 검증을 작성했다. 새 키를 등록해도 SSO 강제 로그인을
우회하지 못하는 로그인 요청도 검사한다. 현재는 차단 조건을 유지한 소스로 새 격리 빌드를
실행 중이며, 빌드 뒤 실패 재현과 수정을 진행한다.

글로벌 라우트 등록과 기존 비밀번호 전용 경로의 교체는 아직 완료하지 않았다. 이 상태로
웹만 따로 배포하지 않는다. 실제 IdP·인증기·시각 대조·전체 필수 CI와 운영 배포는 남아 있다.


## 실제 라우트 연결과 회귀 검증 후속

위의 미연결 기록 이후 `AuthController`에 계정 작업·패스키·소셜·SSO 재인증
컨트롤러를 등록했다. 비밀번호 변경과 패스키 제거의 기존 등록을 교체했으며,
17개 필수 경로가 각각 한 번 등록되는 검증은 연결 전 11개 누락으로 실패하고 수정 후 통과했다.
공개 계약의 해당 미등록 표기도 제거했다. 기존 내부 핸들러 일부는 RP 이관 테스트에서
직접 사용하므로 남아 있지만 제품 라우트에서는 노출하지 않는다.

SSO 강제 중 추가를 막던 중복 조건 3곳을 제거했다. 구성원 SSO·소유자 SSO 또는
비밀번호와 인증 앱 확인 후 추가하는 검증 2개는 수정 전 6개 assertion 실패를 재현하고
수정 후 통과했다. 새 패스키를 추가한 뒤에도 SSO 강제 로그인은 거부하는 검증을 포함한다.

실제 `AuthController`를 사용하는 DB 테스트로 전환하자 공유 소셜 콜백에서 계정 연결·재인증
콜백을 전달하지 않는 오류가 드러났다. 공급자 설정과 DB 확인 뒤 목적별 콜백을 먼저 처리하고,
일반 로그인으로 잘못 진행하지 않도록 수정했다. 기존 비밀번호만 보내는 패스키 등록 요청은
올바른 비밀번호라도 작업 증명을 대체하지 못한다. TOTP의 현재 비밀번호 검증은 유지했다.
수정 소스의 Linux 빌드와 관련 DB 통합 테스트 27개가 실패 없이 통과했다.

이전 광범위 인증 검증은 177개 중 1개 Mailpit 미설정 skip과 27개 assertion 실패를
기록했다. 위 수정 뒤 같은 범위의 재검증을 진행 중이다. Mailpit 미실행을 통과로 세지 않는다.
웹 mock은 계정 조회 DTO를 맞추고 작업 증명 없는 변경을 거부하며, 재인증 성공을 흉내 내지
않는다. 실제 계정 변경의 브라우저 검증은 네이티브 API로 수행해야 한다.
전체 필수 검사·실제 공급자·브라우저 대조·CI·운영 배포는 아직 완료되지 않았다.


후속 웹 전체 검증은 118개 파일·1,206개 테스트가 실패·skip 없이 통과했고,
타입 생성·타입 검사·lint도 exit 0으로 끝났다. 검증 소스 해시가 현재 웹 파일과 같은지
확인했으며 실행 컨테이너·로컬/원격 임시 자료 회수와 부재 확인을 마쳤다.
서버 SwiftFormat 0.62.1 검사는 전체 514개 중 수정 필요 0개·skip 2개,
이번 변경 Swift 파일 31개는 수정 필요 0개였다. 이는 빌드·브라우저·운영 증거를 대신하지 않는다.

후속 서버 인증 회귀는 XCTest 177개 실행(176개 통과·Mailpit skip 1개·실패 0개),
Swift Testing 10개 통과로 종료했다. 같은 범위에서 재현한 27개 assertion 실패는 해소됐다.
현재 소스 해시와 검증 입력이 일치한다. 전체 서버 무필터 실행의 증거는 아니며,
Mailpit·실제 IdP·인증기·웹 빌드/E2E·CI·운영 배포는 여전히 남아 있다.


## 실제 API와 브라우저의 계정 변경 검증

격리 PostgreSQL에 실제 CLI 마이그레이션을 적용하고 현재 서버 빌드 사본을 실행했다.
웹은 해당 API를 호출하며 계정 변경을 mock으로 응답하지 않는다. 실제 가입·로그인,
비밀번호 재인증과 별도 확인, 변경 저장, 기존 비밀번호 거부와 새 비밀번호 로그인까지 통과했다.
Chromium CDP 가상 WebAuthn 인증기로 패스키 등록·패스키 재인증·비밀번호 제거/복원·
특정 키 삭제도 실제 API로 통과했다. 마지막 비밀번호·마지막 패스키 제거 버튼의 비활성 상태를
확인했다. 이는 실물 인증기나 실제 외부 IdP를 검증한 결과는 아니다.

초기 브라우저 검사는 본인 확인 수단 선택 단계를 빠뜨려 수정했다. 이후 패스키 옵션 API는
200이었으나 IP 주소를 RP 도메인으로 사용한 브라우저가 SecurityError를 냈다.
테스트 원점을 localhost로 맞추고 웹과 API를 같은 원점 계약으로 재기동/재빌드한 뒤 통과했다.
인증기 검증이나 서버 거부 기준을 완화하지 않았다.

390px 캡처를 직접 열어 소셜 연결 버튼 문구가 두 줄로 갈라지는 문제를 발견했다.
버튼 축소와 줄바꿈을 막도록 수정했다. 수정 후 관련 단위 테스트 11개·타입 검사·lint와
격리 웹 재빌드가 통과했고, 실제 브라우저에서 연결 버튼 문구 한 줄과 가로 넘침 없음을 확인했다.
기존 웹 전체 1,206개 검사는 이 표시 수정 전 소스이며 현재 표시 수정은 위 관련 검증으로 구분한다.

Claude Design의 현재 계정 화면을 Playwright로 다시 열어 확인했다. 실제 변경 동작과 별도로
로그인 수단 목록의 내부 행·배지·구분선·프로필 카드 배치에 시안 차이가 남아 있어 정렬은 미완료다.
시안의 예시 수치·기능은 복제하지 않는다. 현재 모델 표시는 Opus 5.5 Medium이었으며 읽기만
수행하고 생성 프롬프트를 보내지 않았다. 시안을 개정할 때는 확정 지침대로 Low 선택과
변경 확인을 처리한다. 3언어·두 테마·위험 상태 시각 대조, 전체 필수 CI와 운영 배포는 남아 있다.


로그인 수단 목록은 시안에 맞춰 내부 행·구분선·상태 배지와 패스키별 내부 행을 적용했다.
조회된 SSO 연결이 없는 경우 빈 SSO 제목을 표시하지 않는다. 관련 7개 파일·64개 테스트와
타입 검사·lint·격리 웹 재빌드가 통과했다. 행 구조 수정본으로 실제 API 계정 변경 12단계를
다시 실행해 통과했다. 3언어·두 테마·390/1280px의 기본/확인 상태 24개 검사에서도
가로 넘침·연결 버튼 문구 줄바꿈·브라우저 오류가 없었다. 기본 화면과 확인 화면 캡처를
구분하며, 확인 화면은 현재 뷰포트를 캡처해 전체 페이지 캡처의 고정 헤더 위치 혼동을 피한다.

이 검증은 비밀번호가 있는 일반 계정의 기본/확인 상태다. 실제 SSO·소셜 공급자,
인증 앱 MFA·세션 만료·충돌·권한 회수의 모든 브라우저 상태를 검증한 것은 아니다.
기존 프로필 카드·MFA 카드와 시안의 배치 차이도 남아 있다. 전체 서버 무필터 검사,
Mailpit·필수 CI·실물 인증기·최종 시안 정렬·운영 배포의 완료 근거로 확대하지 않는다.


## 전체 CI에서 발견한 SAML 설정 의존성 수정

통합 SHA `d1adfb0dacc5ffec656d6b805589d6407bc7abb6`의 전체 CI는 웹/MCP/보안 스캔/lint/
Caddy/Docker 빌드가 성공했고 서버와 ci-success는 실패했다. 웹 E2E 594개는 통과했다.
서버 XCTest 1,182개 중 skip 6개와 assertion 실패 2개가 기록됐으며, 두 실패는
SAML 계정 재인증 테스트 하나의 시작 응답 401과 authorizationURL 누락이었다.

앞선 격리 실행에서 제공한 `REGISTRY_BASE_URL`을 제외하자 같은 401을 재현했다.
실패 시 세션·SSO 수단·인증서 유효 여부는 모두 true였다. 공통 `samlURLs`가 프로세스
환경변수만 읽는 의존성이 원인이었다. 이미 구성된 `Application.registryBaseURL`을
우선 사용하고, 기존 환경변수 fallback과 HTTPS/origin 검증을 유지하도록 수정했다.
재인증 테스트는 서명 assertion의 audience와 같은 주소를 앱에 명시적으로 주입한다.
일반 SAML 로그인과 계정 재인증의 시작·콜백 4곳을 회귀 범위에 포함한다.

설정된 registry entityID와 콘솔 ACS의 구분, HTTP·경로·쿼리 포함 주소와 다른 콘솔
호스트의 거부를 확인하는 회귀 테스트를 추가했다. 기존 실패 테스트와 기대 상태·만료·
서명·세션 검증은 유지한다. 임시 진단용 조건 분기는 제거하고 문제 응답 메시지만 남겼다.
수정본 SwiftFormat 0.62.1은 전체 515개 중 수정 필요 0개·skip 2개, 변경 3개 파일은
수정 필요 0개였다. 그 뒤 테스트의 Request 생성에서 필수 이벤트 루프 인자가 빠져
증분 빌드가 실패했다. 고정된 Vapor 소스의 선언을 확인하고 `on: app.eventLoopGroup.next()`를
추가했다. 이 최종 생성부 수정 뒤 전체 CI 검증은 아직 남아 있다.

중간에 작업 볼륨 연결이 사라져 검증을 중단했다. 원격 컨테이너 3개를 회수하고 고정 소스와
로그를 보존했으며, 볼륨 복구 뒤 브랜치·HEAD·수정 3개 파일과 사용자 변경의 해시를 확인했다.
3개 job의 로그·결과를 회수해 해시를 검증하고 로컬/원격 임시 root까지 회수했다.
현재 source 수정의 빌드·실행·전체 CI 통과와 운영 배포는 아직 완료되지 않았다.


후속 CI 43903066523에서 기존 SAML 재인증 시나리오는 통과했다. 전체 XCTest는 1,183개
실행·skip 6개·실패 1개였고 Swift Testing 581개는 통과했다. 남은 실패는 새로 추가한
SAMLConfigurationTests의 unknown Host 기대값이었다.

이 테스트는 URL 선택과 요청 인가 경계를 혼동했다. 기존 DashboardOrigins.select는
legacy가 없는 단일 Origin 구성에서 요청 Host로 주소를 만들지 않고 설정된 primary를
반환한다. 기존 configuredPrimaryDoesNotDeriveAnOriginFromRequestHeaders도
attacker.invalid와 Host 없음에서 primary를 반환하는 계약을 검증한다.
새 회귀 테스트는 다른 Host가 registry entityID와 콘솔 ACS를 바꾸지 못함을 확인하고,
legacy 구성을 명시한 경우 unknown Host가 거부되는지 별도로 확인하도록 수정했다.
HTTP 표면의 Host/Origin 인가 코드는 변경하지 않았다. 원래 실패한 SAML 시나리오와
HTTPS/경로/쿼리 거부 조건도 유지한다. 새 SHA의 전체 CI 수용은 아직 남아 있다.


## 프로필·MFA 카드의 시안 대조 보완

로그인 수단 목록과 별도로 남아 있던 프로필·MFA 카드의 간격을 보완했다. 실제 이름 수정 폼과 읽기 전용 이메일을 유지하며 계정 요약·입력 영역을 나눴다. 계정 화면의 최대 폭은 760px, 카드 간격은 24px로 맞췄다. 인증 앱 상태 배지와 내부 입력 영역을 묶었고 최소 44px 입력 높이를 공용 계정/조직 설정 필드에 적용했다. 계정 화면 내부 버튼에도 44px 최소 높이를 적용했으며, 비활성 제공자 안내는 한국어 단어가 한 글자만 다음 줄로 떨어지지 않도록 보완했다. API·요청 본문·인증·권한 동작은 바꾸지 않았다.

이름 저장과 인증 앱 설정이 각각의 필드를 기존 API로 전달하는 회귀 검사를 추가했다. 첫 실행에서 관련 65개 테스트는 통과했으나 새 테스트에 Playwright의 `exact` 옵션을 사용해 TypeScript 검사가 실패했다. Testing Library 호출에서 지원하지 않는 옵션을 제거한 뒤 관련 7개 파일·65개 검사, 타입 검사와 lint가 통과했다. 해당 실행 컨테이너·원격/로컬 임시 자료의 회수와 부재를 확인했다.

격리된 Linux UI fixture 빌드와 lint가 통과했다. 최초 카드 정렬본에서 mock API를 사용하는 3언어·두 테마·390/1280px의 기본·설정·복구 코드·활성 상태 48개 검사와 캡처가 통과했다. 이 결과는 native API·실물 인증기의 검증이 아니다. 캡처를 직접 열어 프로필 제목 위치와 작은 버튼을 추가 보완했고, 보완본의 재빌드와 lint도 통과했다. 보완본 브라우저 검사와 실행 자원 회수는 별도 원장에 기록한다.

Claude Design의 계정 화면도 실제 기능에 맞춰 개정했다. Opus 5.5 Low를 선택한 뒤 ‘Change effort’ 확인을 눌렀다. 프로필·로그인 수단·MFA·계정 삭제 순서를 맞추고, 실제 없는 이메일 변경 버튼과 예시 토큰 수치 행을 제거했다. 시나리오를 강제 SSO 소유자로 바꿨을 때 프로필 초안과 MFA 입력이 지워지고, 인증 앱 입력·해제 버튼이 비활성임을 직접 확인했다. 모든 동작은 합성 상태이며 실제 메일·인증기 요청은 하지 않았다. 관리자 시안 파일은 계정 화면 개정 전후 ZIP에서 동일했다.

진행 중인 develop CI `43921830498`은 앞선 SAML 수정 SHA `02d8809b5503e7d6109581ed3c173927c04e0e52`의 검사다. 이번 카드 보완본의 전체 CI로 대신하지 않는다. 실행 중인 서버 검증을 취소하지 않도록 카드 보완 브랜치의 통합은 해당 실행 결과를 확인한 뒤 진행한다. #590 수용·main 승급·운영 배포는 아직 완료되지 않았다.


카드 보완 최종 사본은 같은 48개 mock API 화면 검사를 다시 통과했고 브라우저 예외는 0개였다. 기본 계정 화면의 버튼과 프로필·MFA 입력 높이를 측정했다. 캡처의 실제 PNG 크기·해시를 보존한 뒤 한국어 다크 390px 전체 계정 화면과 영어 라이트 복구 코드 화면을 직접 열었다. 소유 컨테이너와 브라우저 캐시 사본·원격/로컬 임시 root를 삭제하고 부재를 재조회했다. 기존 공용 SDK·pnpm 도구 볼륨은 보존했다.

계정 시안 v11 ZIP SHA-256은 `f75932d1d53784f01a460f52141b4d53fa138c2f6a3948ab83a22b04129fc7c0`이며, 관리자 HTML은 계정 시안 개정 전과 동일하다. 프로필·MFA의 3언어·두 테마·390/1280px 24개 캡처에서도 실제 프레임 크기와 가로 넘침 없음을 확인했다. 한국어 다크 모바일 프로필과 일본어 라이트 모바일 MFA를 직접 열어 제품 캡처와 대조했다. 예시 계정·연결 상태·설명 문구에 따른 내용 높이를 픽셀 일치로 판정하지 않으며, 모든 위험 분기·native API·실물 인증기·배포 완료의 근거로 확대하지 않는다.


## 브라우저의 실패·복귀·세션 회수 상태 검증

`web/e2e/account-methods.spec.ts`에서 3언어·두 테마·390/1280px의 12개 검사를 추가했다. 비밀번호 재인증의 401/403 거부, 취소 후 입력 초기화와 새 intent, 일치하는 브라우저 intent가 없는 콜백의 거부·URL 정리, 새로고침/뒤로가기, 연결 충돌 안내, 현재 세션 거부 시 계정 초안·비밀 입력 폐기를 확인한다. 성공 proof를 만들어내지 않는 거부 전용 fixture이며 계정 변경 요청이 0개인지 검사한다.

격리 Linux의 fixture 빌드/lint와 12개 E2E가 통과했다. 예상 12·실패 0·skip 0·flaky 0이며 60개 위험 상태 PNG의 크기·해시를 보존했다. 모바일 재인증 만료와 세션 회수 화면도 직접 열었다. 실제 공급자·native 인증 및 최종 배포 통과로 확대하지 않는다.

추가로 다중 탭에서 계정이 바뀐 경우를 조사 중이다. 표시 중인 계정 ID가 요청에 포함되지 않고 서버는 현재 요청의 세션 actor를 선택하는 구간을 확인했다. 다른 계정에 동작이 적용되는지는 두 계정의 실제 DB/HTTP 재현으로 확인하며, 이 조사와 필요한 보완 전에는 #590을 완료하지 않는다.


## 늦은 로그인 응답에 대한 표시 계정 바인딩

실제 Next.js와 native API, 일회용 PostgreSQL로 재현했다. B의 정상 로그인 응답 전달을 지연한 동안 A 로그인과 SessionVerification의 A 확인을 마쳤다. B 응답을 전달한 뒤 A 화면의 이름 저장은 204였고, B의 DB 이름이 A용 초안으로 바뀌었다. A 이름은 그대로였다. 모달을 우회하지 않았으며 API 재조회와 read-only SQL이 같은 결과를 확인했다. 현재 세션의 정상 권한으로 표시 대상과 다른 계정에 적용되는 문제다.

계정 전용 경로에는 SessionGuard 뒤에 AccountContextGuard를 추가했다. 쓰기·재인증·등록 요청은 `X-Account-User-ID`에 화면을 표시할 때 선택한 사용자 UUID를 전달하며 서버의 현재 세션 actor와 일치해야 한다. 누락·중복·잘못된 UUID·다른 actor는 본문 처리나 계정 변경·proof 발급 전에 401로 거부한다. UUID 대소문자는 같은 식별자로 비교한다. 이 헤더는 공개 precondition이며 세션·CSRF·재인증 proof를 대신하지 않는다.

GET/HEAD/OPTIONS는 헤더를 생략할 수 있고, 제공했다면 같은 일치 검사를 적용한다. 브라우저 SSO 복귀 GET은 기존 저장 context와 쿠키 바인딩도 유지한다. 일반 탭 복귀의 SessionVerification을 유지하면서 재확인 뒤 쿠키가 바뀌는 간격을 서버 요청 경계에서 막는다.

웹은 accountRequest의 요청 options와 계정 전용 proof/패스키 helper에 표시 userID를 명시적으로 전달한다. CSRF를 await하기 전에 값을 캡처하며, 쓰기 직전에 새 세션에서 대상 ID를 다시 추정하지 않는다. 401로 계정 상태가 확인되지 않으면 계정 화면·초안·MFA 비밀 입력을 폐기하고 현재 화면을 다시 조회한다. 실패한 동작을 새 계정으로 자동 재개하지 않는다.

API 계약의 계정 쓰기 19개에 필수 헤더, 읽기 2개에 선택 헤더를 선언했다. OpenAPI의 다른 의미는 변경하지 않았고 실제 pnpm gen:api로 관리 타입을 재생성했다. registry 읽기 타입은 바이트 단위로 동일하다. 조직·패키지 API의 명시적 대상 URL과 registry CLI/Bearer 계약은 이번 계정 전용 헤더 요구의 범위가 아니다.

혼합 버전에서는 guard가 있는 서버를 먼저 적용하면 오래된 화면의 ID 없는 쓰기가 실패하도록 유지한다. 새 화면을 불러와 표시 계정과 묶은 뒤 다시 확인해야 한다. rollback 대상에도 guard가 있어야 하며, 이를 보장하지 못하면 계정 쓰기를 차단한 상태에서 검증된 forward fix를 준비한다. 이전 서버가 헤더를 무시하는 상태로 쓰기를 다시 열지 않는다. 실제 승급·배포·복구 절차의 완료 근거는 아직 없다.

보완 후 독립 native DB/HTTP 3개 검사는 실패·skip 없이 통과했다. 다른 계정의 이름이 바뀌지 않고, 정상 계정과 UUID 대소문자·선택 읽기가 동작하며, 계정 쓰기 19개가 본문 처리 전에 표시 주체를 요구함을 확인한다. 첫 보완 실행은 기존 외부 DashboardCachePolicyMiddleware의 `private, no-store`를 내부 `no-store`로 예상한 새 검사 때문에 실패했다. wire 정책을 확인하고 더 엄격한 기존 private/no-store 기대값으로 바로잡았으며 제품 캐시 정책은 바꾸지 않았다.

웹 전체 단위 118개 파일·1,211개 테스트와 타입 검사/lint도 통과했다. 이후 추가한 E2E의 계정 헤더 fixture와 거부 화면, 실제 Next/native 재현의 수정 후 검증, 기존 인증 전체 회귀와 필수 CI는 별도로 확인한다. 이번 보완은 아직 통합·릴리스·운영 배포하지 않았다.

수정 후 같은 늦은 로그인 응답을 실제 Next 웹·Swift API·일회용 PostgreSQL에서 다시 전달했다. A가 표시된 채 세션이 B로 바뀐 상태에서 저장 요청은 표시한 A UUID를 전달했고 401로 거부됐다. 독립 API 조회에서 A와 B의 이름 모두 원래 값으로 유지됐다. 결과 JSON과 전후 PNG 2개 및 SHA-256은 로컬 실행 근거에 보존했다. 원래 실패 재현 자료는 그대로 남겼다.

인증 회귀는 XCTest 183개 실행·1개 skip·0실패와 Swift Testing 10개 통과였다. skip된 Mailpit 전달 검사는 별도 활성화해 1개 실행·0실패로 확인했다. 메일의 저장된 링크 첫 소비와 재사용 거부를 검증했으며 외부 실제 메일 전달을 뜻하지 않는다. 이 검사는 발송 함수를 직접 호출하므로 메일 요청 접수부터 발송까지의 근거도 아니다. 이메일 인증 메일과 비밀번호 재설정 메일은 v0.15.0부터 v0.19.8까지 발송되지 않았다. 소스와 격리 실행으로 확인했으며 운영에서는 측정하지 않았다. `e5caa64`에서 고쳤지만 2026-12-25 현재 배포하지 않았다. Linux 제품 바이너리 빌드와 최신 웹 lint/build도 통과했다. 저장소 E2E와 최신 통합 SHA의 필수 CI, 운영 승급·배포는 별도 수용 조건으로 남는다.

최신 `account-methods.spec.ts`와 `account-team.spec.ts`의 저장소 Playwright E2E는 24개 통과·실패 0·skip 0·flaky 0이었다. 실제 API 경합 실증과 구분되는 mock API 회귀이며 전체 E2E를 대신하지 않는다. 최신 통합 SHA의 필수 CI와 운영 승급·배포는 아직 완료되지 않았다.
