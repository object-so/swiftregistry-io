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
