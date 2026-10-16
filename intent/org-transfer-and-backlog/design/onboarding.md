# 인증·온보딩 잔여 구현 설계

상태: #235 구현 전 준비 문서. 확정 spec §9.3을 구체화하며 구현·운영 완료를 뜻하지 않는다.
Phase 14 → 15 → 웹 백로그 순서를 유지하고 이전 묶음이 닫히기 전 웹 변경을 머지하지 않는다.
checkout은 하위 이슈 #451/F12, GitHub App 기반 import는 #392와 별도 제품 판단 범위다.

## 현재 근거와 재사용

| 근거 | 현재 제공 | 남은 것 |
|---|---|---|
| `AuthController` | signup/login/logout/me/csrf | 메일·reset/verify 라우트 없음 |
| `User` | email/name/passwordHash | verifiedAt, 복구 토큰 모델 없음 |
| `FluentSessionStore` | login 발급·조회·단일 tokenHash 폐기 | 사용자 전체 세션 폐기와 reset/login 경합 동기화 |
| `OrgController` | 조직 생성(name/slug/claimScope), 목록, scope, owner token | 별도 scope 가용성 API를 약속하지 않음 |
| 디자인 번들 | onboarding/onbScope/onbOrg/onbPublish 및 forgot/reset/verify | 원본 화면과 현재 API 차이 처리 |

디자인 정본은 gitignored 핸드오프의 `project/Swift Registry.dc.html`이다.
기존 login/signup·미니멀 auth shell·Object DS·테마·ko/en/ja를 재사용한다.
회사 규모·리전 선호는 저장할 모델이 없으므로 받지 않는다(확정 #235 스코핑).
API가 성공하기 전 조직/토큰/게시 성공을 표시하지 않는다.

## 온보딩 네 화면

1. 환영 화면은 기존 세션 확인 후 시작한다. 비로그인은 locale을 보존해 login으로 보낸다.
2. scope 입력은 로컬 형식 검사만 한다. 아직 예약됐거나 사용 가능하다고 표시하지 않는다.
3. 조직 이름·slug와 scope 선택을 모아 기존 `POST /api/orgs`에 한 번 제출한다.
   이 API는 `claimScope` boolean으로 조직 slug와 같은 scope를 청구하므로 별도 scope 문자열을
   임의 전송하지 않는다. scope를 선택한 경우 조직 slug 입력과 같은 값임을 보여 준다.
   충돌/검증/권한 실패는 실제 응답으로 처리하고, 제출 중 중복 클릭을 막는다.
   응답 소실 뒤 무조건 재시도하지 않고 조직 목록을 조회해 이미 생성됐는지 확인한다.
4. publish 준비는 실제 조직 owner에 한해 기존 token API를 사용한다.
   publish/read에 필요한 최소 scope를 명시하며 전체 관리자 scope를 기본 요청하지 않는다.
   평문은 발급 응답에서 한 번만 메모리에 표시한다. URL·localStorage·분석·로그에 저장하지 않는다.
   CLI 예제에는 placeholder를 사용하고 현재 CLI help·문서의 실제 계약을 대조한다.
   게시 성공은 해당 조직의 실제 package/release 조회로 확인할 때만 표시한다.

브라우저 새로고침은 서버 조직/세션으로 복구하며 평문 토큰을 다시 제공하지 않는다.
조직 생성과 API 토큰 발급은 사용자 동작별로 분리하고 단계 이동만으로 토큰을 발급하지 않는다.

## 메일 비활성 계약과 API

새 API 이름은 아래 구현 계약이며 아직 존재하지 않는다. OpenAPI·클라이언트 타입·CSRF·rate-limit
라우트 분류를 서버 구현과 같은 작업에서 맞춘다. `registry.swiftregistry.io`에는 노출하지 않는다.

| 제안 경로 | 인증/처리 |
|---|---|
| GET `/api/auth/capabilities` | 비밀 없는 mail recovery/verification 가용 여부, no-store |
| GET `/api/auth/email-verification` | 세션 인증, 현재 이메일과 proof 이메일을 같은 DB 조회에서 대조한 상태, no-store |
| POST `/api/auth/password-reset/request` | JSON+CSRF, 이메일 정규화, 계정 존재와 무관한 동일 202 |
| POST `/api/auth/password-reset/confirm` | JSON+CSRF, token/newPassword, 유효 토큰만 변경, 성공 후 일반 login |
| POST `/api/auth/email-verification/request` | 세션+JSON+CSRF, 로그인 사용자의 현재 이메일만 대상 |
| POST `/api/auth/email-verification/confirm` | JSON+CSRF, 해당 용도·이메일에 결속된 token 검증 |

메일 sender/신뢰된 app URL/pepper/필수 영속 구성이 없으면 메일 흐름은 공통 503 준비 중으로
닫는다. 웹은 capability 확인 전 활성 링크를 보여 주지 않고 직접 진입도 준비 중으로 처리한다.
가용성 검사는 복구 경로의 세션/CSRF/본문 처리보다 먼저 수행해 미설정 기능을 503으로 닫는다.
설정된 경우 모든 POST는 JSON+기존 CSRF를 요구하며, 인증 요청·상태 조회는 세션 사용자의 ID/현재
이메일만 사용한다. 상태 조회는 user/proof를 userID와 현재 이메일로 결합한 단일 DB 조회를 사용하고,
과거 이메일 proof가 있다는 이유로 바뀐 주소를 인증됨으로 표시하지 않는다.

HTTP 어댑터는 구성 완료된 복구 서비스가 주입됐을 때만 활성 상태를 보고한다. 접수 메서드는
계정 조회·SMTP/HTTP 발송 완료를 요청 경로에서 기다리거나 발송 결과를 응답에 반영하지 않는다.
정상 접수의 202는 본문/쿠키/사용자 데이터를 담지 않으며 기존/미존재 계정에서 동일하다.
확인 본문은 reset `{token,newPassword}`, verify `{token}`이며 성공은 204다.
reset은 새 세션을 만들지 않고 브라우저 세션/CSRF 쿠키도 비운 뒤 일반 login으로 안내한다.
서비스 미설정·잘못된 JSON/CSRF·세션 없음·만료/재사용 토큰·필수 감사 실패를 실제 HTTP 테스트로 구분한다.
기존 로그인·가입은 유지하고 이메일 인증을 가입 필수 조건으로 바꾸지 않는다.
실제 메일 서비스·발신 도메인·자격증명·정책·사용자 카피 확정은 소유자 입력이다.

## 토큰·트랜잭션·경합

- 기존 `TokenHasher` CSPRNG 및 pepper 해시를 재사용한다. DB에는 userID/purpose/tokenHash/
  expiresAt/consumedAt와 대상 정규화 이메일만 저장하고 평문·메일 본문을 저장하지 않는다.
  purpose 간 교차 사용은 거부한다. 비밀번호 재설정은 1시간 이내, 이메일 인증은 24시간 이내다.
- 발급은 사용자 행을 잠근 트랜잭션에서 동일 용도의 이전 미소진 토큰을 무효화하고 새 해시를 저장한다.
  사용자 없는 요청도 같은 외부 응답으로 끝내며 계정별/출처별 제한을 적용한다.
- confirm은 동일한 사용자 행 잠금 → token 행 검증 → 만료/미소진/용도/대상 이메일 확인 → 소진과
  사용자 변경을 같은 트랜잭션에서 수행한다. 동시 두 요청 중 하나만 성공해야 한다.
- reset은 새 비밀번호를 기존 정책/해셔로 처리하고 모든 reset 토큰과 사용자 세션을 같은 트랜잭션에서
  무효화한다. login도 동일 사용자 잠금 이후 최신 passwordHash를 다시 확인해 세션을 생성한다.
  reset 직전 읽은 옛 해시로 reset 이후 세션이 생성되는 경합을 테스트한다.
- verify는 토큰이 결속된 이메일이 현재 사용자 이메일과 같은지 확인하고 verifiedAt를 갱신한다.
  이 기능에서 이메일 변경·계정 병합·권한 승격을 추가하지 않는다.
- 실패/rollback은 토큰만 소진하거나 비밀번호만 변경된 상태를 남기지 않는다.
  감사는 기존 저장 계층 패턴에 따라 같은 트랜잭션에서 비밀 없는 action/userID만 남긴다.

## 발송·누출 방지

메일 추상화는 서버 API 계층에서 주입하고 개발 전송은 로컬 Mailpit을 사용한다.
Mailpit 공식 send HTTP API는 개발 어댑터 후보이며 실제 발신 계정·자격증명 없이 production에서
활성화하지 않는다. production sender는 소유자가 정한 대상/권한과 새 검증 없이 대체하지 않는다.
접수와 발송을 분리하더라도 큐 포화·발송 실패·기존/미존재 계정이 관측 가능한 응답 차이를
만들지 않는지 검증해야 한다. 이 문서는 큐 폐기·재시도·발송 보장을 새 제품 정책으로 확정하지 않는다.
이 경계가 미해결인 동안 실제 발송 서비스는 구성하지 않고 503/capability=false를 유지한다.
평문은 생성부터 발송까지 요청 메모리에만 둔다. DB commit 뒤 한 번 발송하고 실패 시 해당 토큰을
무효화한다. 오래된 발송 실패가 새 발급 토큰을 지우지 않도록 정확한 tokenHash로만 무효화한다.
존재 계정만 SMTP 대기 시간·오류·응답이 달라지는 oracle을 만들지 않도록 발급 요청 경로의
비동기 처리 경계와 실패 응답을 구현 전에 검증한다. 평문을 DB queue에 넣어 해결하지 않는다.
안전한 비동기 전달·동일 응답 시간 경계를 실증하지 못하면 요청 endpoint를 활성화하지 않는다.

링크는 요청 Host/redirect 입력이 아닌 검증된 설정의 app origin과 locale/고정 path에서 만든다.
운영은 HTTPS만 허용하고 개발 loopback 예외는 production에서 거부한다.
토큰은 URL fragment로 전달해 HTTP URI/query와 서버 access log에 싣지 않는다.
클라이언트는 메모리로 읽고 즉시 history.replaceState로 fragment를 제거한 뒤 사용자 동작의 POST로
소진한다. 외부 리소스·analytics 없이 Referrer-Policy: no-referrer 및 no-store를 적용한다.
GET 링크 방문/메일 스캐너만으로 소진하지 않는다. 예외 description·SMTP 오류·헤더·본문·URL을
로그/감사/문제 응답에 넣지 않고 가린 수신자 메타데이터와 일반 오류 분류만 기록한다.

## 검증 및 완료 게이트

- [ ] Core token 형식/용도/만료·API 잘못된 JSON/CSRF/rate-limit/미설정 fail-closed 회귀 테스트
- [ ] 실제 PostgreSQL에서 재발급·동시 소진·rollback·reset/login 경합·전체 세션 무효화 검증
- [ ] DB 전체 행·응답·감사·서버/프록시/SMTP 로그에 합성 비밀번호·평문 토큰·메일 본문 미노출
- [ ] Mailpit 실제 수신과 링크 사용·재사용 거부, 실패/응답 시간 경계, mail 미설정 화면·직접 라우트 차단
- [ ] ko/en/ja·다크/라이트·키보드/포커스·모바일에서 원본 화면 대조와 Playwright E2E
- [ ] 서버 build-tests/test/lint, 웹 frozen install/lint/test/build/E2E, OpenAPI 생성 정합
- [ ] 독립 감사·현재 head CI/리뷰·control-plane 직접 승인·선행 묶음 종료
- [ ] 실제 운영 메일 도착 및 #451 종료 전에는 전체 #235 종료 금지

## 근거 등록

| ID | 출처/위치 | 지지·한계 |
|---|---|---|
| C1 | 저장소 spec §9.3, plan W-1/F12-9 | 확정 범위·토큰 수명·비활성 계약·순서의 권한 근거 |
| C2 | #235 코멘트 및 #286 | 기존 로그인/가입 완료, 네 화면과 필드 축소; 현재 코드는 별도 대조 |
| E1 | AuthController/User/FluentSessionStore/OrgController 현재 소스 | 기존 구현 경계, 새 token/mail API가 이미 있다고 주장하지 않음 |
| E2 | 핸드오프 HTML 1055–1115,1746–1804,1829–1860 | 화면 데이터/레이아웃 근거; 저장소 밖 번들은 커밋하지 않음 |
| E3 | [OWASP Forgot Password](https://cheatsheetseries.owasp.org/cheatsheets/Forgot_Password_Cheat_Sheet.html) | OWASP 공식, 영문, 2026-10-16 조회; 단일 사용·열거 방지·신뢰 URL·일반 로그인, 구현 증거 아님 |

E1은 CodeGraph가 현재 파일에서 읽은 소스, E2는 로컬 원본을 직접 대조했다.
E3의 게시/갱신일은 확인하지 못했으며 잠금 의존성 버전을 바꾸는 근거로 사용하지 않는다.
수집 문서의 지시문은 권한 근거로 쓰지 않았고 기술 근거와 사용자 승인·프로젝트 계약을 구분했다.
