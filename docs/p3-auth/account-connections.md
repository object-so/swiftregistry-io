# 계정 연결·해제와 마지막 로그인 수단 — #590 조사·실행 계약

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

## 인터페이스 영향표 초안

| 영역 | 필요한 대조 |
|---|---|
| RegistryCore/DB | 기존 identity 제약 재사용, 동작 증명/시도 persistence와 additive migration, 설정/RP 상태 판정 |
| RegistryAPI | 현재 계정 재인증, 연결 시작/callback/해제, 세션 회전, 기존 패스키·비밀번호·MFA 경합 경계 |
| OpenAPI/웹 | 상태·실패 DTO/생성 타입, 현재 계정 보안 UI와 fresh proof, 늦은 응답/actor 변경/미저장 입력 보호 |
| 메일/감사 | 연결/해제 알림과 실패/복구 감사, 전달 실패와 실제 SMTP/SES 증거 분리 |
| CLI/MCP/skills | 별도 소셜 CLI 로그인은 추가하지 않는다. API 영향과 설치 계약 비영향을 근거로 확인한다. |
| 운영 | 실제 전용 IdP 설정은 #589 외부 전제로 유지. 공급자 비활성화·RP 이관·혼합 버전/rollback이 자격 보호를 깨지 않는지 확인한다. |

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

## 계정 시안 후보 v2 — 2026-11-15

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
