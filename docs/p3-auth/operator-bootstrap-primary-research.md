# #592 플랫폼 운영자 최초 등록·복구: 1차 자료 조사

조사일: 2026-11-18. 범위는 설계 근거이며 구현 감사·실행 검증은 아니다. 사용자 확정 조건은 **UV 필수 passkey만 허용**, **이메일 도메인 제한 없음**이다. 전달받은 저장소 맥락에서 `create-owner`는 고객 조직 소유자 생성이며 플랫폼 운영자 부트스트랩과 별개다. 이 문서에서 그 명령의 코드는 재검증하지 않았다.

## 자료가 보장하는 것과 제품이 정할 것

| 쟁점 | 1차 자료의 근거 | #592 권고·추론 |
|---|---|---|
| 최초 등록의 권한 | Unix peer credential은 연결한 **프로세스**의 자격이다. PostgreSQL superuser는 일반 권한 검사를 우회한다. 어느 쪽도 특정 사람의 제품상 승인을 증명하지 않는다. [Unix](https://man7.org/linux/man-pages/man7/unix.7.html), [PostgreSQL](https://www.postgresql.org/docs/current/role-attributes.html) | 로컬 CLI 실행 권한과 DB 변경 권한을 명시적 신뢰 경계로 삼되, 감사에는 `authority=local-os/db`와 실행자 식별 근거를 기록한다. 이름·이메일 입력을 인증된 사람 승인으로 기록하지 않는다. |
| UV 등록·로그인 | WebAuthn `required`는 UV flag가 없으면 ceremony를 실패시킨다. challenge는 RP의 신뢰 환경에서 무작위 생성하고 응답과 대조한다. UV 자체는 자연인의 구체적 신원을 알려주지 않는다. [WebAuthn §5.8.6, §13.4.3, §4](https://www.w3.org/TR/webauthn-3/) | 등록·로그인·권한 변경 재인증 모두 서버에서 UV를 검증한다. 등록 URL 소지만으로 운영자 세션이나 역할을 주지 않는다. |
| 만료·재발급 | WebAuthn timeout은 클라이언트가 조정할 수 있는 ceremony 시간이다. 서버 pending 권한의 수명과 동일하지 않다. OWASP는 복구 토큰의 안전한 난수·안전한 저장·일회성·만료를 권고한다. [WebAuthn §15.1](https://www.w3.org/TR/webauthn-3/#sctn-timeout-recommendations), [OWASP](https://cheatsheetseries.owasp.org/cheatsheets/Forgot_Password_Cheat_Sheet.html) | pending 등록권과 WebAuthn challenge에 각각 서버 만료를 둔다. 재발급은 같은 대상의 이전 세대를 원자적으로 폐기한다. 구체 TTL은 제품 정책이다. |
| 동시성 | PostgreSQL 기본 Read Committed에서는 직렬화 이상이 가능하다. 행 잠금은 실제 존재하는 행을 대상으로 한다. [격리](https://www.postgresql.org/docs/current/transaction-iso.html), [잠금](https://www.postgresql.org/docs/current/explicit-locking.html) | 빈 운영자 목록에 대한 `count == 0` 검사나 각 대상 행 잠금만으로 최초 등록·마지막 운영자를 보호하지 않는다. 영구 singleton 상태 행을 모든 관련 쓰기의 공통 잠금으로 사용한다. |
| 복구 | OWASP는 복구가 MFA 우회가 되어서는 안 되며 단일한 최선책은 없다고 설명한다. NIST는 복구 방법·인증기 무효화·독립 알림을 규정한다. [OWASP MFA](https://cheatsheetseries.owasp.org/cheatsheets/Multifactor_Authentication_Cheat_Sheet.html#resetting-mfa), [NIST §4](https://pages.nist.gov/800-63-4/sp800-63b/events/) | 일반 로그인 우회 계정 대신, 사건별 일회성 복구 권한으로 새 UV passkey를 등록한다. NIST 준수나 AAL 등급을 이 설계만으로 주장하지 않는다. |

## 제안 불변식

아래는 표준의 직접 요구가 아니라 #592에 대한 설계 권고다.

1. **영구 초기화 기록:** migration이 고정 키 상태 행을 만들고, 최초 CLI 발급 트랜잭션이 이를 잠근 뒤 `uninitialized → initialized`와 첫 pending 대상을 함께 저장한다. pending 만료·운영자 전원 정지·삭제는 이 값을 되돌리지 않는다. 최초 발급 직후 CLI가 종료되어도 재부트스트랩 대신 명시적 재발급 경로를 쓴다. 최초 등록 완료 시점까지 초기화를 늦추는 방식보다 중복 발급 경계가 작다.
2. **최초 CLI의 좁은 결과:** CLI는 플랫폼 역할의 pending 등록권만 발급한다. passkey 비밀키·임의 암호·로그인 완료 세션을 만들지 않는다. 발급권 원문은 로그·인자·감사 이벤트에 넣지 않고 제한된 전달 경로로 한 번 제공하며, 서버에는 검증용 해시와 대상·용도·세대·만료·소비 상태를 저장한다. 고객 조직 owner 생성 경로와 공유하지 않는다.
3. **등록 완료의 원자성:** challenge/등록권 유효성, 대상 상태, 현재 세대를 재확인하고 credential 저장·pending 소비·역할 활성화·성공 감사 이벤트를 한 트랜잭션으로 커밋한다. 동시에 완료한 요청은 하나만 성공한다. 만료·재발급 이전 응답은 실패한다. pending은 운영 가능한 superadmin 수에 포함하지 않는다.
4. **마지막 운영자 보호:** 공통 상태 행 잠금을 먼저 획득하고 실행자 권한·최근 UV 증명·변경 후 `active superadmin + 유효 UV credential ≥ 1`을 같은 트랜잭션에서 검사한다. 역할 부여/회수, 정지/삭제, credential 제거/무효화, 등록 완료가 모두 같은 순서를 지킨다. 서로 다른 두 운영자의 동시 정지·passkey 제거, 마지막 운영자 회수와 신규 부여 경쟁도 포함한다. 세션의 오래된 role만 신뢰하지 않는다. 이 검사는 물리적 기기 분실까지 발견하지 못한다.
5. **정상 경로와 복구 분리:** 모든 기기를 잃은 상태는 DB상 활성 운영자가 있어도 발생한다. 복구는 일반 bootstrap을 다시 열거나 initialized를 지우지 않는다. 사건 ID에 묶인 pending 복구 한 건을 발급하고, 재발급 시 전건 폐기 대신 해당 사건의 이전 세대만 폐기한다. 완료 시 새 UV credential·복구권 소비·감사를 원자적으로 저장하고, 침해 의심 credential 및 세션 처리 결과를 기록한다. 복구권은 일반 API·SaaS 관리 세션으로 직접 교환할 수 없다.
6. **감사의 의미 보존:** 요청·실패·재발급·소비를 구분하고 대상, 이유, 사건 ID, 시각, 권한 근거, 이전/이후 상태를 남긴다. 성공 이벤트는 변경과 같은 DB 트랜잭션에 둔다. 실패는 롤백되는 성공 트랜잭션 밖에서 남긴다. OS/DB 관리자까지 변조할 수 있는 동일 DB 로그를 변조 불가능한 증거라고 부르지 않는다. 복구·인증기 변경 알림은 독립 통지 수단으로 보내며 이메일을 로그인 수단으로 승격하지 않는다.

## 동시성 구현 선택 비교

| 선택 | 보장·한계 | 권고 |
|---|---|---|
| 영구 singleton `SELECT … FOR UPDATE` | 상태와 직렬화 경계를 함께 볼 수 있다. 모든 관련 쓰기가 같은 행을 먼저 잠가야 한다. | 이 좁은 운영자 제어 흐름의 우선안. migration에서 행을 미리 생성하고 PK로 유일성을 보장한다. |
| transaction advisory lock | 트랜잭션 종료 시 자동 해제되지만 PostgreSQL은 애플리케이션의 사용을 강제하지 않는다. | 기존 프로젝트 패턴이 있으면 대안. 영구 initialized 데이터는 별도로 필요하다. 세션 잠금은 풀 연결에 남을 수 있으므로 피한다. |
| Serializable | 직렬 실행과 같은 결과를 보장하지만 serialization failure 시 전체 트랜잭션 재시도가 필요하다. | 명시적 재시도·외부 부작용 분리가 이미 있으면 대안. 단순 Fluent transaction만으로 이 격리가 설정되었다고 추정하지 않는다. |

근거: [PostgreSQL 행·advisory lock](https://www.postgresql.org/docs/current/explicit-locking.html), [Serializable](https://www.postgresql.org/docs/current/transaction-iso.html#XACT-SERIALIZABLE). Fluent는 closure에 전달된 DB를 모든 내부 쿼리에 사용해야 하며 오류 시 변경을 롤백한다. 원래 DB 핸들로 잠금·감사를 실행하면 같은 트랜잭션이라는 근거가 사라진다. [Fluent 공식 문서](https://docs.vapor.codes/fluent/transaction/). 사용 중 버전의 SQL API·잠금 지원은 구현 전에 설치 소스로 확인해야 한다.

## 아직 확정되지 않은 중대 정책

공식 자료는 다음 값을 대신 정하지 않는다. 구현에서 임의로 사람 승인 또는 자격 증명을 만들어 채우면 안 된다.

- **최초 수신자와 복구 수신자를 누가 어떤 근거로 지정하는가:** OS/DB 권한 보유만을 충분한 운영 권한으로 수용할지, 별도 인증된 사람의 승인 근거를 요구할지. 후자라면 전원 로그인 불가 시 실제로 작동하는 승인 수단과 보관 주체가 필요하다. UV는 최초 수신자의 조직상 자격을 증명하지 않는다.
- **일회성의 단위:** 제안은 사건별 한 번 소비이며 새 사건에는 새 감사 기록이 필요하다. 설치 전체에서 평생 한 번만 허용한다면 두 번째 전원 분실에 대한 별도 복구 정책이 필요하다.
- **TTL·재발급 주체·전달 및 통지 수단:** pending 등록권 TTL, challenge TTL, 시도 제한과 재발급 권한을 정해야 한다. WebAuthn의 권장 ceremony 시간은 이 운영 정책의 정답이 아니다.
- **복구 시 기존 자격 처리:** 분실과 침해를 구분할 근거, 기존 passkey·세션의 무효화 범위, 이미 정지된 운영자를 복구로 재활성화할 수 있는지. 정지 결정을 복구가 조용히 뒤집지 않도록 기본은 거부를 권고한다.

## 검증 경계

1차 문서와 Context7의 공식 Vapor 문서 포인터만 조사했다. 저장소 소스·배포 DB 버전·이슈 원문을 재감사하지 않았고 빌드·테스트·운영 서비스·실제 계정·복구 동작을 실행하지 않았다. 구현 시 필요한 증거는 동시 최초 발급 1건 성공, 만료/재발급 전 응답 거부, 동시 마지막 운영자 변경 1건 거부, 복구권 이중 소비 거부, 감사 저장 실패 시 상태 롤백이다.
