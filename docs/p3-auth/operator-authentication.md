# 운영자 인증 경계 (#591)

## 구현 범위와 활성화

운영자 계정은 고객 사용자·조직 owner/admin과 다른 신원이다. 고객 계정과 UUID·이메일이 같아도
권한·패스키·세션을 합치지 않는다. 운영자 이메일에는 도메인 제한을 두지 않으며,
명시적 초대·대상 이메일 소유 확인·사용자 확인(UV)이 필수인 패스키 등록 후 활성화한다.
비밀번호·TOTP·소셜 로그인을 운영자 로그인 대체 수단으로 제공하지 않는다.

`ADMIN_ORIGIN`이 없거나 빈 값이면 운영자 인증 라우트를 등록하지 않는다. 운영 환경에서 설정할
때는 별도 HTTPS origin을 사용한다. `APP_ORIGIN`, `LEGACY_APP_ORIGIN`, `REGISTRY_BASE_URL`,
`PUBLIC_HOST`와 동일한 호스트를 사용하면 시작을 거부한다. 포트만 달라도 같은 패스키 RP·쿠키
호스트이므로 분리된 것으로 보지 않는다. Compose의 기본값도 비활성이다.

서버 설정 추가만으로 DNS·TLS·Caddy 관리자 호스트가 활성화되지는 않는다. 기존 호스트 전환
게이트와 별도 프록시/브라우저 검증을 거친다. 운영자 인증 API는 원본 Host를 검사하므로
Host를 API 내부 주소로 바꾸는 프록시를 사용하지 않는다. 임의 `X-Forwarded-Host`는 신뢰하지 않는다.

준비된 split 엣지는 `ADMIN_ORIGIN=https://ADMIN_HOST`가 정확히 일치할 때만 운영자 API 15개
경로와 3언어의 운영자 화면·정적 자산을 전달한다. 두 단건 조회는 식별자 한 조각만 허용한다. 일반 사용자 API·공개 페이지·미등록 경로는
전달하지 않는다. 기본값·잘못된 origin은 계속 차단한다. 루트는 `/ko/operator`로 이동하며,
언어를 지정한 링크는 해당 언어 경로를 사용한다. 배포 래퍼의 split 전환 금지는 해제하지 않았다.
운영자·구 호스트의 Referrer-Policy는 공통 헤더 스니펫에 `no-referrer`를 명시해 설정하고,
다른 사이트는 기존 `strict-origin-when-cross-origin`을 유지한다.

| 경계 | #591 영향 |
|---|---|
| API·DTO·웹 호출부 | 운영자 전용 9개 경로, 별도 CSRF·쿠키·표시 신원 헤더, 로그인·등록·초대 발급/취소 연결 |
| OpenAPI·생성 타입 | `management-v1.yaml`과 웹 관리 타입에 반영. Registry 프로토콜 타입은 변경하지 않음 |
| DB·권한·감사 | 운영자 전용 7개 테이블, 일회성 challenge, 현재 역할 재검사, 원자 세션 폐기·추가 전용 감사 |
| 메일 | 초대 링크의 fragment 토큰, 커밋 후 전송과 전송 확인. IP SMTP SNI 처리 수정 |
| CLI·MCP·agent skills | 대화형 운영자 로그인·초대를 노출하지 않음. 고객 토큰·서비스 계정을 운영자 인증으로 재사용하지 않음 |
| 설정·운영 | API/web의 `ADMIN_ORIGIN` 빈 기본값 유지. DNS·TLS·Caddy 활성화와 최초 운영자 생성은 별도 게이트 |
| 검증·fixture | 소프트웨어 WebAuthn·격리 DB/메일, 웹 API 계약·JSDOM·strict 타입. 전체 검사와 실제 브라우저/인증기 수용은 별도 |

## API

모든 경로는 `/api/operator/auth` 아래에 있다. 고객 CORS·Bearer 예산을 사용하지 않으며,
관리자 origin의 same-origin 호출만 지원한다. 쓰기는 JSON·정확한 Origin·운영자 전용 CSRF를 요구한다.
인증된 쓰기에는 화면에 표시한 운영자 UUID를 `X-Operator-Account-ID` 하나로 전달한다.
실제 세션의 운영자와 다르거나 누락·중복·형식 오류이면 401로 거부한다. 인증된 읽기도 이 헤더를
제시했다면 일치해야 한다. 헤더를 제시하지 않은 읽기는 현재 세션 조회에 사용할 수 있다.
익명 로그인·초대 확인/등록에는 이 헤더를 요구하지 않는다. 고객의 `X-Account-User-ID`로 대체하지 않는다.
클라이언트는 401에서 진행 중 입력·패스키 작업을 폐기하고 신원을 다시 확인해야 하며, 다른 계정으로
이전 작업을 자동 재시도하면 안 된다. 완료 요청의 404·409는 신원을 유지하고 거부 사유를 표시한다. 새 시도에는 새 증명이 필요하다.

| 메서드·하위 경로 | 동작 |
|---|---|
| `GET /csrf` | 현재 운영자 세션에 결합된 CSRF 쿠키/토큰 발급 |
| `POST /passkey/options` | UV 필수 로그인 challenge 발급 |
| `POST /passkey` | 서명 검증 후 운영자 전용 세션 발급 |
| `GET /me` | 현재 운영자 신원·유효 역할 조회 |
| `POST /logout` | 현재 운영자 세션만 폐기 |
| `POST /invitation/verify` | 초대 capability로 이메일 소유 확인, 권한 없는 pending 상태와 등록 challenge 생성 |
| `POST /invitation/complete` | UV 필수 등록 검증 후 초대 역할 활성화. 세션은 새 로그인으로 발급 |
| `GET /audit` | 최근 감사 기록 조회. 조회 감사를 같은 트랜잭션에 기록 |
| `POST /release` | scope·name·version으로 릴리스 한 건 조회 |
| `GET /trusted-publishers/{registrationID}` | 신뢰 발행 등록 조회 |
| `GET /supply-chain/candidates/{candidateID}` | 공급망 후보 조회 |
| `POST /payment` | 결제 시도 ID로 결제 요약 조회 |
| `POST /payment/reconcile` | 기존 취소 작업 ID의 결과를 결제사 조회로 대사 |
| `POST /action/options` | 열두 개 민감 동작의 대상·내용·현재 계정/세션에 결합된 재인증 challenge 발급 |
| `POST /action` | 새 패스키 서명을 검증한 트랜잭션에서 민감 동작 실행 |

서버 등록은 위 15개 경로이다. `/action`은 초대 발급·취소, 역할 부여·회수, 감사 내보내기, 릴리스 격리·복원, 결제 취소·미적용 종결, 신뢰 발행 등록 활성화, 공급망 예외 승인·회수의 열두 개 동작을 처리한다. 동작별 허용 역할은 [운영자 인가](operator-authorization.md)에, 역할별 칸 단위 판정과 엣지 전달 범위는 [역할·동작 표와 메뉴별 API 분류](operator-role-action-menu-api.md)에 있다.

초대 발급·취소는 현재 최고관리자 역할을 요구한다. 상세 운영 권한 매트릭스는 #593에서 관리한다.
작업 요청은 `{"kind":"invite","email":"target@example.net","role":"support"}` 또는
`{"kind":"cancelInvitation","invitationID":"UUID"}`다. 추가·혼합 필드와 잘못된 역할·이메일·UUID는
거부한다. 초대 이메일은 정규화된 소문자 주소를 전달한다. 완료 요청은 이 작업을 `action`에 넣고
`locale`·새 패스키 `credential`을 함께 보낸다. options에서 확인한 대상·역할을 완료 시 바꾸지 않는다.
초대 발급 API는 capability 원문을 응답하지 않고 설정된 메일 제공자로만 전달한다. 링크 토큰은
fragment에 넣고 쿼리 문자열로 전송하지 않는다. 초대·필수 감사 커밋 후 메일을 전송한다.
일반 운영자 초대는 제공자의 전송 성공을 DB와 필수 감사에 함께 기록한 뒤부터 사용할 수 있다.
전송 중이거나 확인 기록에 실패한 초대는 이메일 소유 확인·등록 challenge를 부여하지 않는다.
전송 실패 시 초대를 취소하며, 취소 저장까지 실패하더라도 미확인 초대는 계속 사용할 수 없다.
전송 성공 확인은 최종 수신함 도착을 보장하지 않는다. 전송 제공자의 내부 오류는 응답에 포함하지 않는다.

## 세션·재인증

운영 쿠키는 `__Host-swr_operator_session`, `__Host-swr_operator_csrf`,
`__Host-swr_operator_challenge`를 사용한다. Domain 없이 Path `/`, Secure, SameSite Strict를
사용하며 세션·challenge는 HttpOnly다. 개발 환경 이름은 `__Host-` 접두사만 제외한다.
CSRF audience와 challenge 암호화 키도 고객 인증과 분리한다.

현재 구현 기본값은 세션 절대 1시간·유휴 15분, challenge 5분, 초대 30분이다. 서버는 요청 시
활성 계정·이메일 확인·유효 역할·현재 RP 패스키·세션 기한을 DB에서 확인한다. 민감 작업은
트랜잭션에서 다시 확인하며, 로그인 시각만으로 재인증을 대신하지 않는다. Challenge는 서명 검증
전에 한 번 소비하므로 실패한 서명도 재사용할 수 없다. 등록을 시작한 뒤 초대가 취소되어도
등록 완료 시 현재 초대를 다시 확인해 패스키·역할 부여를 거부한다. 감사 기록은 변경/삭제할 수 없다.

## 위험 변경과 세션 폐기

계정의 상태·이메일·이메일 확인 상태, 역할 부여/회수, 패스키 추가/제거·공개키·RP·소유자 변경은
해당 운영자의 기존 세션과 진행 중인 재인증 challenge를 같은 DB 트랜잭션에서 폐기한다.
권한이나 키 정보를 되돌려도 폐기된 세션을 다시 사용할 수 없다. 로그인 서명 카운터·최근 사용 시각·
표시 이름 변경은 세션을 폐기하지 않는다. 고객 사용자와 다른 운영자의 세션에는 적용하지 않는다.

DB trigger가 남기는 `operator.sessions.revoked`는 시스템의 원자 폐기 기록이다. 호출한 사람의
서명이나 formal approval을 나타내지 않으며, 실제 관리 작업의 행위자 감사는 별도로 남겨야 한다.
필수 폐기 감사 저장이 실패하면 위험 상태 변경도 함께 롤백한다. 후속 관리 API는 현재 인증 작업과
같이 계정 → 세션 순으로 잠근 뒤 변경해야 하며, 회수된 세션을 복구/rollback으로 되살리지 않는다.

격리 PostgreSQL의 수정 전 테스트는 여섯 상태 복원 사례에서 30개 assertion 실패로 재현했다.
수정 후 선택 검증 51건(XCTest 49·Swift Testing 2)은 실패·skip 없이 통과했다. 권한 복원 뒤의
기존 두 세션·진행 중 challenge 폐기, 다른 운영자 보존, 패스키 추가/제거, 감사 실패 롤백,
비위험 이름·서명 카운터 변경을 포함한다. 전체 서버·CI 검증을 대신하지 않는다.

공식 근거: [PostgreSQL 16 CREATE TRIGGER](https://www.postgresql.org/docs/16/sql-createtrigger.html),
[PL/pgSQL trigger functions](https://www.postgresql.org/docs/16/plpgsql-trigger.html).

## 남은 수용 경계

웹은 `/operator-login`·`/operator-invitation`·`/operator-recovery`·`/operator`에 언어 접두사를
붙인다. 운영자 화면도 명시적인 `ADMIN_ORIGIN`과 실제 Host가 일치해야 열리며 검색 색인을
허용하지 않는다. 초대 화면은 fragment 토큰을 즉시 주소에서 지워 메모리에만 보관하고,
사용자가 초대를 확인한 뒤 등록을 시작한다. 등록 완료는 세션 발급으로 간주하지 않는다.
화면 이탈·언어 변경·취소 시 진행 중 요청과 인증기 작업을 중단하며, 늦은 결과를 제출하지 않는다.
계정 화면은 실제 `/me` 응답만 표시하고 창 포커스·주기 조회로 세션 변경을 다시 확인한다.
로그아웃은 화면의 운영자 UUID에 결합하며 다른 계정으로 자동 재시도하지 않는다.

이 화면과 초대 발급/취소의 JSDOM 테스트 32건과 확장 strict 타입 검사를 통과했다. 테스트 수집 스크립트의
기존 예상 건수(17건) 불일치는 실행 로그와 별도로 기록했으며, 실제 테스트 종료 코드는 0이다.
브라우저·실제 인증기·전체 웹 검증을 대신하는 근거로 사용하지 않는다.

후속 전체 웹 단위 검사 124개 파일·1,252건과 Next 타입 생성·strict 타입·필수 lint를 통과했다.
동일 package/lock 해시의 고정 SDK를 재사용한 격리 Linux 실행이며, 새 frozen install·제품 빌드·
E2E·CI 결과와 구분한다. 고정 Caddy 2.11.4·합성 TLS/업스트림의 엣지 205건 및 설정 계약 5건도
통과했다. 엣지의 공통 Referrer-Policy가 전용 정책을 덮어쓰는 실패를 보존하고 수정 후 확인했다.
엣지 검증은 실제 운영자 인증·결제·DNS·운영 인증서 결과가 아니다.

별도 UI fixture 빌드는 고정 SDK 경로를 위한 Turbopack 추가 root만 적용해 통과했다. 실제 빌드한
Next·Caddy·서버 API·전용 PostgreSQL을 연결한 Chromium/Playwright 검증에서 가상 UV 패스키
등록 201 → 세션 없는 완료 화면 → 새 로그인 200 → 현재 역할·모바일 커스텀 역할 선택 → 표시
운영자에 결합된 로그아웃 204를 확인했다. 관리자 origin의 고객 API는 404로 차단했다.
초기 최고 운영자 초대는 격리 DB에 직접 넣은 명시적 fixture이며 #592 bootstrap 구현을 대신하지 않는다.
일회용 인증서를 해당 브라우저 context에서만 허용하고 물리 기기 인증기로 표현하지 않는다.

로그인·복구·초대 링크 누락 화면의 3언어 × 두 테마 × 390/1280 조합 36개와 등록·신원·모바일
드롭다운 4개를 캡처했다. 40개 모두 가로 넘침이 없고 보안 context에서 실행됐음을 자동 검사했다.
대표 다크 모바일 로그인·역할 sheet, 라이트 일본어 초대·한국어 데스크톱, 등록 완료 화면을 직접
열어 간격·심볼·문자 누락을 확인했다. 모든 40장을 수동 심사했다고 해석하지 않는다.

소프트웨어 P256/WebAuthn·격리 HTTP/DB와 격리 Mailpit의 인증된 STARTTLS/즉시 TLS 전송을 검증했다.
실제 초대 수신자·본문과 전송 확인 DB 상태, 잘못된 IP 인증서와 신뢰되지 않은 CA의 거부를
확인했다. 이를 외부 수신함 도착·운영 메일 제공자·실제 기기 인증기·Caddy/TLS·브라우저나
운영 배포 결과로 표현하지 않는다. 전용 9개 경로의 OpenAPI와 생성 타입은 반영했으며,
전체 서버·필수 설치/E2E·다중 탭 확장·CI·배포 수용은 아직 진행 중이다. 최초 최고관리자 생성은 #592,
분실·전체 잠금 복구는 #592/#595에서 다루며 이메일만으로 MFA를 초기화하지 않는다.

SMTP의 IP 연결에서는 SNI 이름을 생략하되 NIOSSL의 전체 인증서 검증과 상대 IP/SAN 비교를
유지한다. DNS 이름은 SNI와 이름 검증에 그대로 사용한다. Linux의 기본 CA 검색은 시스템
bundle 경로를 사용하므로, 격리 검증은 컨테이너에만 테스트 CA를 읽기 전용 마운트한다.
`SSL_CERT_FILE` 설정만으로 NIOSSL의 기본 신뢰가 바뀐다고 가정하지 않는다.
