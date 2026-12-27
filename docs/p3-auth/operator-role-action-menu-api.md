# 운영자 역할·동작 표와 콘솔 메뉴별 API 분류 (#593, #594)

최초 조사 기준 코드(아래 행 번호는 최초 조사 당시 기준): `23c27ff`(v0.19.5 태그). 서버 인가 소스와 운영자 화면 소스의 마지막 변경 커밋은 `96af531`(2026-12-08)이다. 담당은 [#593](https://github.com/object-so/swiftregistry-io/issues/593)과 [#594](https://github.com/object-so/swiftregistry-io/issues/594)이다. 동작별 허용 역할의 정본은 [운영자 인가](operator-authorization.md)이고, 화면 계약은 [운영자 콘솔 화면 계약](operator-console.md)이다. 호스트와 인증 수단의 조합은 [호스트·인증 수단·조직·역할 조합표](../p2-host-org/host-auth-org-role-matrix.md)가 다룬다.

이 문서는 2026-12-19에 소스와 이슈 코멘트를 읽어 작성했고, 4절의 결함은 같은 날 반증 관점에서 다시 검증한 결과이다. 최초 작성 때는 빌드, 테스트, 브라우저 실행을 하지 않았다. 1.2절의 마지막 열에는 2026-12-25의 시험 결과를 더했다. "이슈 본문의 상태"는 이슈의 체크 표시를 그대로 옮긴 값이다. 검토 주기, 담당자, 감사 보존 기간과 같은 정책 확정은 범위 밖이므로 5절에 결정 대기 항목으로만 적었다.

## 1. 수용 기준과 기존 근거

### 1.1 #593 (운영자 역할·서버 인가·거부 매트릭스, 열림, 코멘트 14건)

| 수용 기준 | 이슈 본문의 상태 | 이미 있는 근거 | 이 문서이 보태는 것 |
| --- | --- | --- | --- |
| 역할×동작×리소스×조직×민감도 표에 기본 deny, 역할 합성, 명시 deny, grant/revoke, 최종 superadmin 예외를 확정한다. | 미완료 | [인가 문서](operator-authorization.md)의 표, [직접 인가 88건 시험](https://github.com/object-so/swiftregistry-io/issues/593#issuecomment-7505268357) | 2절의 표 A와 표 B가 현재 코드의 역할×동작을 칸 단위로 고정한다. 확정 자체는 사람의 결정이다. |
| 권고안(auditor 읽기 전용, support 제한 조회, billing 청구 업무, security 보안·격리, operator 운영 업무, superadmin 권한 관리)의 세부 예외를 확정한다. | 미완료 | [인가 문서 19행](operator-authorization.md)이 운영·지원·청구 역할의 단독 권한이 자기 계정 조회와 로그아웃뿐이라고 명시한다. | 5절 P2에 권고안과 현재 코드의 차이를 정책 결정 항목으로 적었다. |
| 고객 조직 소유·멤버십으로 운영 권한을 유도하지 않는다. | 완료 | [경계 근거](https://github.com/object-so/swiftregistry-io/issues/593#issuecomment-7474805657) | 추가 사항이 없다. |
| 각 API에서 session audience, MFA, action, 대상 범위, freshness를 검사하고 우회·직접 요청·ID 변조·stale grant를 거부한다. | 미완료 | [f5cbc33 main 재검증](https://github.com/object-so/swiftregistry-io/issues/593#issuecomment-7505268357), [v0.19.2 후보 경계 재검증](https://github.com/object-so/swiftregistry-io/issues/593#issuecomment-7453403285) | 거부 테스트가 없던 경로(결제 조회·대사, 신뢰 발행 조회, 공급망 후보 조회)는 2026-12-23에 시험을 추가했다. 표 B에 시험 이름이 있다. |
| 역할 변경·폐기·퇴사·서비스 계정 자격 회전과 감사 actor를 정의한다. | 미완료 | [권한 재검토 및 퇴사 인계 계약](https://github.com/object-so/swiftregistry-io/issues/593#issuecomment-7056662881), [회수와 서비스 계정 인계의 격리 검증](https://github.com/object-so/swiftregistry-io/issues/593#issuecomment-7457303127) | 추가 사항이 없다. |
| 사람과 자동화 identity의 인가·자격 수명주기를 분리한다. | 완료 | [현재 인가 계약과 실행 근거](https://github.com/object-so/swiftregistry-io/issues/593#issuecomment-7505268357) | 추가 사항이 없다. |
| 정기 권한 재검토의 책임 역할, 검토 근거, 효력 시점과 회수 실패 경보를 정한다. | 미완료 | [런북 초안](operator-access-review-runbook.md), [런북 초안 코멘트](https://github.com/object-so/swiftregistry-io/issues/593#issuecomment-7277782826) | 범위 밖이다. 다만 이슈 본문의 "런북 초안은 후보 트리에 포함되지 않았다"는 문장은 현재 트리와 다르다. 런북은 `docs/p3-auth/operator-access-review-runbook.md`로 트리에 있다. |

### 1.2 #594 (운영자 콘솔 메뉴와 상태별 예시 화면 설계, 열림, 코멘트 41건)

| 수용 기준 | 이슈 본문의 상태 | 이미 있는 근거 | 이 문서이 보태는 것 |
| --- | --- | --- | --- |
| 화면별 목적, 데이터 출처, API logical ID, 필요 role/action, 상태, 직접 URL을 표로 만든다. | 완료 | [메뉴별 대응표](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7455220883) | 3절에서 같은 표를 현재 코드의 파일:줄로 다시 대조했다. |
| 10개 메뉴 각 예시 화면의 표, 필터, 상세, 빈 상태를 제공한다. | 미완료 | [시안·제품 대응 및 감소 모션](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7268080653) | 3절은 제품의 구현 범위다. 2026-12-27 [최종 시안 240조합](operator-console.md#최종-관리자-시안의-동작-범위)에서 9개 표, 7개 필터 메뉴, 6개 상세 경로를 확인했다. 빈 결과를 표시한 메뉴는 5개다. |
| 미구현 서버 작업은 버튼을 활성화하지 않으며 시안 예시 데이터임을 명시한다. | 충족(확인한 범위) | [메뉴별 대응표](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7455220883) | 3절 (c)열에 코드 근거를 붙였다. 제품에는 미구현 동작을 비활성 상태로 보여 주는 버튼이 없고, 미구현 메뉴는 렌더링 자체가 없다. 구현된 동작도 입력이 유효하지 않거나 처리 중이면 제출을 제한한다. 결과가 불확실할 때의 재시도는 동작별로 다르다. 2026-12-25에 최종 시안의 미연결 버튼 네 개를 60건으로 눌렀을 때 네트워크 요청은 0건이고 열린 대화 상자마다 예시 자료 표시가 있었다([수용 원장](../p4-validation/acceptance-ledger.md#598-605-606-607-시험-id)의 `SR-OPERATOR-594-WT-DEMO-01`). 확인한 범위에서는 기준을 충족한다. |
| Object DS, 커스텀 드롭다운, 감소 모션, 3언어, 390 폭 표 간격을 검증한다. | 미완료 | [main 감사 표·모바일 메뉴 검증](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7506312439), `web/e2e/operator.spec.ts`의 `mock operator screens {언어} {테마} {크기}` | 3언어, 2테마, 390과 1280 폭의 12건이 감소 모션 설정으로 [`c452590` 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51705469165/job/159836975400)에서 통과했다. 제목, 가로 넘침, 역할 드롭다운의 키보드와 포커스를 판정한다. 응답은 모의 API다. 운영자 호스트의 실제 화면은 미확인이다. |
| 메뉴 숨김·disabled 이유와 직접 API deny를 별도로 검증한다. | 완료 | [UI·서버 독립 검증](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7457733522) | 추가 사항이 없다. |
| 각 메뉴의 API/action과 담당 이슈를 P3 신규, P2 재사용, P4 선행, 읽기 전용, 미구현으로 분류한다. | 미완료 | [메뉴별 대응표](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7455220883)의 "허용 및 담당" 열 | 3절의 "분류" 열이 이 기준의 초안이다. 결제 업무의 수용은 [#585](https://github.com/object-so/swiftregistry-io/issues/585), 격리 업무의 수용은 [#606](https://github.com/object-so/swiftregistry-io/issues/606)에 남아 있다. |
| 감사 보존, 접근, 검색, export, 폐기 정책과 결정 책임을 정한다. | 미완료 | [런북 초안 14행](operator-access-review-runbook.md) | 5절 P1에 현재 접근 범위와 미결 정책을 구분했다. |
| 민감 작업 결과는 처리 중, 완료, 거부, 확인 필요를 구분하고 상태 조회, 상관 ID, 재시도, 담당 역할 안내를 제공한다. | 미완료 | [결제·감사·격리 화면 근거의 교차 연결](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7268039109) | 3절 (d)열과 4절 C1, C2에 조사 당시 코드의 상태 표시와 빈틈을 적었다. `f298af3`의 `mock operator screens` 시험이 완료, 거부(404, 409), 결과 미확정(503) 문구와 취소 작업 ID를 판정하고 [`c452590` 웹 CI](https://github.com/object-so/swiftregistry-io/actions/runs/51705469165/job/159836975400)에서 통과했다. 운영자 호스트의 실제 화면은 미확인이다. |

## 2. #593 역할×동작 표

### 2.1 판정 구조

운영자 역할은 여섯 개이다(`server/Sources/RegistryCore/Entities/OperatorAccount.swift:10-17`). 동작 키 `OperatorActionKey`는 열두 개이다(`server/Sources/RegistryAPI/Auth/OperatorActionContext.swift:4-15`).

판정 위치는 다음과 같다. 아래 표의 칸에는 이 약어를 붙였다.

| 약어 | 위치 | 내용 |
| --- | --- | --- |
| J-a | `server/Sources/RegistryAPI/Auth/OperatorActionContext.swift:19-20` | 열 개 키의 필요 역할을 `superadmin`으로 정한다. |
| J-b | `server/Sources/RegistryAPI/Auth/OperatorActionContext.swift:21` | 격리와 복원 두 키의 필요 역할을 `security`로 정한다. |
| J-c | `server/Sources/RegistryAPI/Auth/OperatorActionContext.swift:25-27` | 허용 역할 목록에 `superadmin`을 항상 포함한다. |

집행 위치는 다음과 같다. 열두 개 키 전부가 같은 경로를 지난다.

| 약어 | 위치 | 내용 |
| --- | --- | --- |
| E1 | `server/Sources/RegistryAPI/Auth/OperatorActionController.swift:142-144` | 현재 역할 중 하나라도 허용 역할에 있어야 하며, 없으면 403을 반환한다. |
| E2 | `server/Sources/RegistryAPI/Auth/OperatorActionController.swift:126` | 재인증 챌린지 발급(`POST /action/options`) 전에 E1을 호출한다. |
| E3 | `server/Sources/RegistryAPI/Auth/OperatorActionController.swift:153` | 완료 요청(`POST /action`)에서 E1을 다시 호출한다. |
| E4 | `server/Sources/RegistryAPI/Auth/OperatorActionController.swift:182-190` | 완료 트랜잭션 안에서 계정 상태, 세션 기한, 미회수 grant, 현재 RP의 패스키를 다시 확인한다. |
| E5 | `server/Sources/RegistryAPI/Auth/OperatorAuthController.swift:45-47` | 화면에 내려주는 `allowedActions`를 같은 허용 역할 규칙으로 계산한다. |

거부 검증 테스트는 다음과 같다.

| 약어 | 테스트 | 검증 범위 |
| --- | --- | --- |
| T1 | `testSensitiveActionOptionsRequireAnAllowedActiveOperatorRole` (`server/Tests/RegistryAPITests/OperatorPersistenceDBTests.swift:782`) | 단일 역할 6종과 역할 조합 2종이 열두 개 동작의 `POST /action/options`를 직접 호출한다. 허용이면 200과 UV 필수, 거부이면 403이며, 거부된 요청이 챌린지를 남기지 않는지 계정별 발급 수로 확인한다. `POST /action` 완료 경로는 호출하지 않는다. |
| T2 | `availableActionsDenyEmptyAndNonAdministrativeRoleCombinations` (`server/Tests/RegistryAPITests/OperatorActionContextTests.swift:125`) | 빈 역할, 비관리 단일 역할, 비관리 역할 전체 조합의 `allowedActions` 계산을 확인한다. DB와 HTTP를 사용하지 않는다. |
| T3 | `testSupportOperatorCannotListTargetsOrRequestPrivilegedActionChallenges` (`server/Tests/RegistryAPITests/OperatorPersistenceDBTests.swift:706`) | 지원 역할의 `allowedActions`가 비어 있고 역할 변경 대상 목록이 없으며, 릴리스 조회와 초대·역할 변경 챌린지 요청이 403인지 확인한다. |
| T4 | `testSensitiveActionsRejectMissingBindingAndInvalidRequestBoundaries` (`server/Tests/RegistryAPITests/OperatorPersistenceDBTests.swift:744`) | 최고운영자라도 CSRF 누락, 다른 Host, 다른 Origin이면 두 경로 모두 403이고, 챌린지 결합이 없는 완료 요청은 401인지 열두 개 동작 전부로 확인한다. |

### 2.2 표 A: 동작 키 12개 × 역할 6개

각 칸은 "판정 (판정 위치, 거부 검증 테스트)" 형식이다. 모든 칸의 집행 위치는 E1~E4로 같다.

| 동작 키 | superadmin | security | operator | auditor | billing | support | 재인증 | 사유 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `invite` | 허용 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1·T3) | 필요 | 없음 |
| `cancelInvitation` | 허용 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1·T3) | 필요 | 없음 |
| `grantRole` | 허용 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1·T3) | 필요 | 필요 |
| `revokeRole` | 허용 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1·T3) | 필요 | 필요 |
| `exportAudit` | 허용 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 필요 | 필요 |
| `quarantineRelease` | 허용 (J-b·J-c, T1) | 허용 (J-b, T1) | 거부 (J-b, T1) | 거부 (J-b, T1) | 거부 (J-b, T1) | 거부 (J-b, T1) | 필요 | 필요 |
| `restoreRelease` | 허용 (J-b·J-c, T1) | 허용 (J-b, T1) | 거부 (J-b, T1) | 거부 (J-b, T1) | 거부 (J-b, T1) | 거부 (J-b, T1) | 필요 | 필요 |
| `cancelPayment` | 허용 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 필요 | 필요 |
| `closePaymentCancellation` | 허용 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 필요 | 필요 |
| `activateTrustedPublisher` | 조건부 허용 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 필요 | 필요 |
| `approveSupplyChainException` | 허용 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 필요 | 필요 |
| `revokeSupplyChainException` | 허용 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 거부 (J-a, T1) | 필요 | 필요 |

표 A를 읽을 때 필요한 사항은 다음과 같다.

- **재인증**: 열두 개 동작 모두 UV 패스키 재인증이 필요하다. 챌린지 발급 응답이 `userVerification: "required"`를 지정하고(`OperatorActionController.swift:134-135`), 완료 시 `requireUserVerification: true`로 검증한다(`OperatorActionController.swift:193-195`). 챌린지는 운영자, 세션 해시, origin, 동작 내용에 결합되며 5분 뒤 만료된다(`OperatorActionContext.swift:165-184`).
- **사유**: 열 개 동작은 사유가 필수이다. 사유는 비어 있지 않아야 하고 500바이트 이하이며 앞뒤 공백, 제어 문자, 자격 증명으로 보이는 문자열을 포함할 수 없다(`OperatorActionContext.swift:126-131`). `invite`와 `cancelInvitation`에는 사유 필드가 없다(`OperatorActionContext.swift:35-36`). 따라서 이 두 동작의 감사 이벤트에는 사유가 기록되지 않는다(`OperatorActionController.swift:282-283`).
- **역할 합성**: 허용은 보유 역할의 합집합으로 계산한다. T1의 조합 시나리오에서 operator·auditor·support·billing 조합은 허용 동작이 0개이고, security·auditor·billing 조합은 격리와 복원만 허용된다(`OperatorPersistenceDBTests.swift:800-801`). 명시적 deny 규칙은 코드에 없다.
- **`activateTrustedPublisher`의 조건**: 신뢰 발행 키가 설정되지 않은 환경에서는 최고운영자에게도 404를 반환하고(`OperatorActionController.swift:127`, `:154`), `allowedActions`에서도 제외한다(`OperatorAuthController.swift:47`).
- **`closePaymentCancellation`의 추가 조건**: 대기 작업 접수 30분 뒤부터 작업 ID와 사유를 새 증명에 결합한다. 결제사 조회 결과별 처리는 4절 C2를 따른다.
- **`cancelPayment`의 추가 조건**: 결제사 환경이 live이면 별도 활성화 환경 변수가 켜져 있어야 한다(`OperatorActionController.swift:221-222`). 결제사에 전송하기 직전에 세션, superadmin 역할, 증명 만료를 다시 확인한다(`OperatorActionController.swift:314-319`).
- **`grantRole`·`revokeRole`의 추가 조건**: 완료 트랜잭션이 부트스트랩 상태 행을 먼저 잠근다(`OperatorActionController.swift:173-175`). 마지막 활성 최고운영자 보호는 DB 규칙이 담당하며 `testConcurrentAuthorityRemovalsPreserveOneSuperadmin`(`server/Tests/RegistryAPITests/OperatorBootstrapDBTests.swift:153`)이 검증한다. 이번 조사에서 DB 규칙의 정의 위치는 읽지 않았다.

### 2.3 표 B: 동작 키 없이 역할을 직접 검사하는 API

아래 API는 `OperatorActionKey`를 쓰지 않거나, 조회인데 쓰기 키를 빌려 검사한다. 재인증과 사유는 요구하지 않는다.

| API | superadmin | security | auditor | operator·billing·support | 판정 위치 | 거부 검증 테스트 | 읽기 감사 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `GET /me` | 허용 | 허용 | 허용 | 허용 | 활성 grant가 하나 이상이어야 세션이 해석된다(`OperatorSessionStore.swift:38-42`). | 회수·만료 세션 거부는 `testOperatorSessionRejectsRevokedAuthorityAndExpiredCredentials`(`OperatorPersistenceDBTests.swift:1145`)가 검증한다. | 기록하지 않는다. |
| `GET /me`의 역할 변경 대상 목록 | 허용 | 미제공 | 미제공 | 미제공 | `OperatorAuthController.swift:193-200` | T3이 지원 역할에서 목록이 없음을 확인한다. 다른 비관리 역할은 테스트를 찾지 못했다. | 기록하지 않는다. |
| `POST /logout` | 허용 | 허용 | 허용 | 허용 | `OperatorAuthController.swift:203-215` | `testDisplayedOperatorCannotActThroughAnotherOperatorsCurrentSession`(`OperatorPersistenceDBTests.swift:589`) | 로그아웃 성공을 기록한다(`:209`). |
| `GET /audit` | 허용 | 거부 | 허용 | 거부 | `OperatorAuditController.swift:34`. 같은 트랜잭션에서 세션을 다시 해석한다(`:31`). | `testOperatorAuditRequiresAllowedRoleAndCommittedReadAudit`(`OperatorPersistenceDBTests.swift:832`). 이 테스트의 거부는 지원 역할만 확인한다(`:857`). security·operator·billing 단독 계정과 security·operator·billing·support를 함께 가진 계정의 403은 `testOperatorAuditDeniesSecurityOperatorAndBillingRoles`(`OperatorRoleDenialDBTests.swift`, 2026-12-23 추가)가 확인한다. | 같은 트랜잭션에 기록한다(`OperatorAuditController.swift:45`). 기록에 실패하면 결과를 반환하지 않는다. |
| `POST /release` (릴리스 조회) | 허용 | 허용 | 거부 | 거부 | `quarantineRelease` 키로 E1을 호출한다(`OperatorActionController.swift:44`). | T3이 지원 역할의 403을 확인한다(`OperatorPersistenceDBTests.swift:723-726`). auditor·operator·billing의 403은 `testTargetLookupsRequireTheActionRole`(`OperatorRoleDenialDBTests.swift`, 2026-12-23 추가)이 확인한다. | 기록하지 않는다. |
| `GET /trusted-publishers/{registrationID}` | 조건부 허용 | 거부 | 거부 | 거부 | `activateTrustedPublisher` 키로 E1을 호출한다(`OperatorActionController.swift:75`). 신뢰 발행이 꺼져 있으면 404이다(`:76`). | 다섯 역할의 403은 `testTargetLookupsRequireTheActionRole`(`OperatorRoleDenialDBTests.swift`, 2026-12-23 추가)이 확인한다. 최고운영자의 비활성 환경 404(`OperatorPersistenceDBTests.swift:367`)와 활성 환경 200(`:374-381`)은 확인된다. | 기록하지 않는다. |
| `GET /supply-chain/candidates/{candidateID}` | 허용 | 거부 | 거부 | 거부 | `approveSupplyChainException` 키로 E1을 호출한다(`OperatorActionController.swift:112`). | 다섯 역할의 403은 `testTargetLookupsRequireTheActionRole`(`OperatorRoleDenialDBTests.swift`, 2026-12-23 추가)이 확인한다. 최고운영자의 200(`OperatorPersistenceDBTests.swift:498-506`)은 확인된다. | 기록하지 않는다. |
| `POST /payment` (결제 요약) | 허용 | 거부 | 거부 | 거부 | `OperatorPaymentController.swift:23` | `testOperatorPaymentLookupRequiresSuperadminAndRecordsTheRead`(`OperatorPaymentRouteDBTests.swift`, 2026-12-23 추가). 다섯 역할의 403, 없는 대상의 404, 최고운영자의 200과 읽기 감사를 확인한다. | 대상 ID와 함께 기록한다(`OperatorPaymentController.swift:29-35`). |
| `POST /payment/reconcile` (취소 대사) | 허용 | 거부 | 거부 | 거부 | `OperatorPaymentController.reconcileOperatorPayment` | `testOperatorPaymentReconcileRequiresSuperadminAndNeverResubmits`(`OperatorPaymentRouteDBTests.swift`, 2026-12-23 추가). 다섯 역할의 403과, 대사가 취소를 다시 전송하지 않음을 확인한다. `OperatorCancellationDBTests.swift`의 도우미 `verifyCancellationOutcomes`는 최고운영자의 대사와 감사를 검사한다. | 작업 ID로 기록한다. |

모든 인증 경로에 공통으로 적용되는 경계는 `OperatorSessionGuard`가 담당한다. Host와 Origin 검사(`OperatorSessionGuard.swift:22-25`), 운영자 전용 CSRF(`:26`), 세션 해석(`:28-32`), 화면에 표시한 운영자 ID와 세션 운영자의 일치 검사(`:33-37`, `:46-53`) 순서이다. 이 경계의 거부는 `OperatorSessionGuardTests`의 세 테스트와 T4가 검증한다.

### 2.4 거부 검증의 빈틈

- 회수된 권한(stale grant)의 거부는 세션 저장소 수준에서 검증된다. `testOperatorSessionRejectsRevokedAuthorityAndExpiredCredentials`(`OperatorPersistenceDBTests.swift:1145`)는 계정 정지, grant 회수, 패스키 삭제, RP 불일치, 절대·유휴 만료, 세션 폐기의 일곱 경우에 세션이 해석되지 않음을 확인한다. `testRiskChangesCannotReviveOldSessionsWhenAuthorityIsRestored`(`:1167`)는 역할이나 grant가 바뀌면 그 운영자의 모든 세션이 영구 폐기되고 대기 중인 재인증 챌린지가 삭제되며, 권한을 되돌려도 이전 세션이 살아나지 않음을 확인한다(`:1202-1211`).
- `POST /action` 완료 경로의 거부 시험은 세션 폐기, 증명 재사용, 대상 부재와 상태 충돌을 포함한다. 로그아웃 뒤에 미리 발급받은 증명으로 완료를 요청하면 401이고 내보내기 감사가 늘지 않는다(`:426-433`). 세션은 유효한데 트랜잭션 안의 grant 재확인(E4)만으로 거부되는 경우를 호출하는 테스트는 없다. 운영 코드에 그 지점만 지나게 할 주입 지점이 없어 2026-12-23 시험 명세에서 뺐다. 위의 DB 규칙이 세션과 챌린지를 먼저 폐기하므로 E4의 grant 재확인은 이중 방어에 해당한다.
- 신뢰 발행 등록 조회는 최고운영자의 비활성 환경 404(`:367`), 활성 환경 200(`:374-381`), 활성화 뒤 404(`:417-419`)가 확인된다. 공급망 후보 조회는 최고운영자의 200(`:498-506`)이 확인된다.

2026-12-23에 아래 빈틈을 시험으로 채웠다(커밋 `8db5c54`, develop 병합 `6790470`). 파일은 모두 `server/Tests/RegistryAPITests/` 아래다. 운영 코드를 일부러 틀리게 바꾼 37건을 이 시험들이 모두 잡았다. 실행 기록은 [s18 계획](../s18-closeout/plan.md) 3단계에 있다.

| 빈틈 | 채운 시험 |
| --- | --- |
| 역할이 부족한 운영자가 완료 경로를 직접 호출하는 경우(E3) | `OperatorRoleDenialDBTests.swift`의 `testActionCompletionRejectsRolesThatLackTheAction` |
| 완료 경로의 UV 미충족 거부 | `OperatorPersistenceDBTests.swift`의 도우미 `verifyCompletionRequiresUserVerification`. 기존 `testSoftwareAuthenticatorEnrollsLogsInAndLogsOutOnlyOperatorSession`이 부른다 |
| 증명 발급 뒤 grant가 회수된 완료 요청 | `OperatorRealmSeparationDBTests.swift`의 `testActionCompletionAfterGrantRevocationIsRejectedAtTheGuard`. 세션 가드 단계의 거부를 고정한다 |
| 결제 요약의 HTTP 허용·거부 | `OperatorPaymentRouteDBTests.swift`의 `testOperatorPaymentLookupRequiresSuperadminAndRecordsTheRead` |
| 대사의 역할별 거부 | 같은 파일의 `testOperatorPaymentReconcileRequiresSuperadminAndNeverResubmits` |
| 신뢰 발행 등록 조회, 공급망 후보 조회, 릴리스 조회의 역할별 403 | `OperatorRoleDenialDBTests.swift`의 `testTargetLookupsRequireTheActionRole` |
| 감사 조회의 security·operator·billing 거부 | 같은 파일의 `testOperatorAuditDeniesSecurityOperatorAndBillingRoles` |
| 고객 세션 쿠키와 운영자 쿠키를 함께 보낸 요청 | `OperatorRealmSeparationDBTests.swift`의 `testBothRealmCookiesResolveOnlyTheOperatorSessionOnOperatorRoutes` |

## 3. #594 콘솔 메뉴별 API 분류표

### 3.1 행 기준

이슈 본문의 "범위와 API·타입 영향"이 나열한 10개 메뉴(overview, org, users, packages, jobs, security, billing, incidents, audit, operator policy)를 행 기준으로 삼았다. 이 나열은 다른 기록과 다르다. [화면 계약](operator-console.md)의 표는 조직과 사용자를 한 행으로 묶고 최초 설정·비상 복구를 넣으며, [575803e 대응표](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7455220883)는 9행이고 상태·공지가 없다. 어느 나열을 기준으로 삼을지는 정해지지 않았다. 본문은 영문 키만 적고 있으므로, `security`를 보안 사건에, `incidents`를 상태·공지에 대응시킨 것은 이 문서의 해석이다. 시안 키 `incidentDetail`의 귀속도 기록마다 다르다. [첫 대응 코멘트](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7056668900)는 상태·공지에, `operator-console.md`의 표는 보안 사건에 붙였다. 시안 원본을 열지 않았으므로 어느 쪽이 맞는지는 미확인이다. 두 행은 어느 쪽으로 대응시켜도 제품에서 미구현이다.

제품의 운영자 화면은 언어별 경로 네 개뿐이다. `web/app/[locale]/(operator)/` 아래에 `operator`, `operator-login`, `operator-invitation`, `operator-recovery`가 있다. 메뉴는 별도 경로가 아니라 `/{locale}/operator` 한 화면의 해시 섹션이며, 섹션 목록은 다섯 개로 고정돼 있다(`web/components/OperatorIdentity.tsx:84-90`). 운영자 화면 전체는 Host가 운영자 origin과 일치할 때만 열린다(`web/app/[locale]/(operator)/layout.tsx:15`).

split 엣지는 운영자 호스트 활성 조건이 맞으면 서버에 등록된 15개 API 경로를 전달한다. 두 동적 조회 경로는 식별자 한 조각만 허용한다.

### 3.2 분류표

"분류" 열은 이슈의 수용 기준이 요구하는 P3 신규, P2 재사용, P4 선행, 읽기 전용, 미구현 구분이다. 담당 이슈는 [메뉴별 대응표](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7455220883)에서 가져왔다.

| 메뉴 | (a) 구현 여부와 웹 파일 | (b) 서버 API와 인가 조건 | (c) 미구현 동작의 표시 | (d) 민감 작업의 결과 상태 표시 | 분류 |
| --- | --- | --- | --- | --- | --- |
| overview (개요) | 구현됐다. `web/app/[locale]/(operator)/operator/page.tsx:6`이 `OperatorIdentity`를 렌더링하고, 섹션은 `web/components/OperatorIdentity.tsx:111-123`이다. | `operatorMe`(`GET /me`)와 `operatorLogout`(`POST /logout`)을 호출한다. 활성 역할을 가진 운영자이면 허용된다. | 시안의 운영 집계 카드와 활동 목록은 렌더링되지 않는다. 화면에는 본인 이름, 역할, 로그아웃 버튼만 있다. | 민감 작업이 없다. 로그아웃은 진행 중 문구(`:121`)와 실패 시 재확인 버튼(`:116`)을 표시한다. | P3 신규, 읽기 전용 |
| org (조직) | 미구현이다. 웹 경로와 섹션이 없다. | 운영자용 API가 없다. 서버 경로 15개에 조직 조회가 없다. | 메뉴 항목과 버튼이 렌더링되지 않는다. 비활성 상태로 보이는 요소도 없다. | 해당 없음 | 미구현 (P2 조직 개체 재사용 예정) |
| users (사용자) | 미구현이다. 웹 경로와 섹션이 없다. | 운영자용 API가 없다. | 메뉴 항목과 버튼이 렌더링되지 않는다. | 해당 없음 | 미구현 (P2 계정 개체 재사용 예정) |
| packages (패키지·릴리스) | 격리·복원만 구현됐다. `web/components/OperatorReleaseQuarantine.tsx`가 `#operator-quarantine` 섹션이다. 목록, 필터, 일반 상세는 없다. | `lookupOperatorRelease`(`POST /release`)는 security와 superadmin에게 허용된다. 격리와 복원은 `completeOperatorAction`의 `quarantineRelease`·`restoreRelease`이며 같은 역할과 UV 재인증, 사유가 필요하다. | 메뉴는 두 키가 모두 허용될 때만 나타난다(`OperatorIdentity.tsx:82`, `:88`, `:130`). 실행 버튼은 대상 조회와 유효한 사유가 없으면 비활성이다(`OperatorReleaseQuarantine.tsx:118`). 목록·필터 관련 요소는 렌더링되지 않는다. | 처리 중(`:109`, `:119`), 저장 완료(`:88`), 실패와 결과 미확정(`:91-96`), 대상 없음(`:62`)을 구분한다. 결과 미확정이면 대상을 지우고 재조회를 안내한다(`web/messages/ko.json:37`). 상관 ID는 표시하지 않는다. | P3 신규(#595 인가·감사), P4 선행(#599·#600 가시성) |
| jobs (가져오기·미러·작업) | 미구현이다. 웹 경로와 섹션이 없다. | 운영자용 API가 없다. | 메뉴 항목과 버튼이 렌더링되지 않는다. | 해당 없음 | 미구현, P4 선행(#606) |
| security (보안 사건) | 미구현이다. 사건 목록과 상세가 없다. 릴리스 격리는 packages 행에 있다. | 운영자용 사건 API가 없다. | 메뉴 항목과 버튼이 렌더링되지 않는다. | 해당 없음 | 미구현 |
| billing (구독·결제) | 결제 시도 단건 조회, 취소, 대사, 미적용 종결을 제공한다. 주문 목록은 없다. | 최고운영자가 `lookupOperatorPayment`와 `reconcileOperatorPayment`를 사용한다. `cancelPayment`는 시도 ID·금액·예상 잔액·사유, `closePaymentCancellation`은 작업 ID·사유에 UV 재인증을 요구한다. | 취소는 `cancellationEnabled`, 대사는 대기 작업 ID, 종결은 대기 작업 ID와 종결 권한이 필요하다. | 작업 ID와 대기·거부·확인을 표시한다. 완료 요청 404·409는 거부 사유를 표시한다. 응답이 유실되면 결제를 다시 조회한다. | P3 신규(#595 인가·감사), P2 재사용(#585 결제 효과) |
| incidents (상태·공지) | 운영자 화면에는 구현이 없다. | 운영자용 쓰기 API가 없다. 공개 상태 조회 계약은 [화면 계약 13행](operator-console.md)이 언급하지만 이번 조사에서 해당 API를 확인하지 않았다. | 메뉴 항목과 버튼이 렌더링되지 않는다. | 해당 없음 | 미구현 (공개 조회 계약은 미확인) |
| audit (감사 로그) | 구현됐다. `web/components/OperatorAudit.tsx`가 `#operator-audit` 섹션이다. | `listOperatorAudit`(`GET /audit`)은 superadmin과 auditor에게 허용된다. 내보내기는 `exportAudit` 키이며 superadmin, UV 재인증, 사유가 필요하다. | 메뉴는 화면이 역할 이름을 직접 보고 판단한다(`OperatorIdentity.tsx:80`, `:86`, `:124`). 내보내기 폼은 `exportAudit` 키가 있고 목록 조회가 성공했을 때만 렌더링된다(`OperatorAudit.tsx:108`). 기간별 내보내기와 폐기 관련 요소는 렌더링되지 않는다. | 내보내기는 처리 중, 파일 준비, 거부, 실패, 결과 미확정을 구분한다. 검증한 작업 ID를 준비 문구와 파일 이름에 넣는다. 미확정이면 같은 화면에서 다시 제출할 수 없다. 조회는 로딩, 빈 목록, 검색 결과 없음, 접근 거부, 실패와 재시도를 구분한다. | P3 신규(#595) |
| operator policy (운영자 정책) | 구현됐다. 섹션은 `web/components/OperatorIdentity.tsx:133-137`이고 본문은 `web/components/OperatorInvitations.tsx`이다. | `operatorActionOptions`와 `completeOperatorAction`의 `invite`, `cancelInvitation`, `grantRole`, `revokeRole`을 사용한다. 대상 목록은 `operatorMe`의 `roleTargets`이다. 모두 superadmin만 허용된다. | 섹션은 `invite` 키가 있을 때만 나타난다(`OperatorIdentity.tsx:83`, `:133`). 역할 변경 영역은 `grantRole` 또는 `revokeRole` 키가 있을 때만 나타난다(`OperatorInvitations.tsx:105`). 버튼은 입력이 유효하지 않으면 비활성이다(`:102`, `:122-123`). 시안의 운영자 목록 표는 렌더링되지 않는다. | 처리 중(`:102`), 역할 변경 완료(`:125`), 초대 전송·취소 완료(`:132`), 패스키 확인 중단과 결과 미확인(`:84`, `:93`)을 구분한다. 결과 미확인 문구는 자동 재요청을 하지 않으며 초대 메일과 감사 기록을 확인하라고 안내한다(`web/messages/ko.json:60`). 401과 403은 로그인 화면으로 이동시킨다(`:83`). 초대 ID는 표시하지만(`:131`) 역할 변경에는 상관 ID가 없다. | P3 신규(#593) |

### 3.3 메뉴 밖에 있는 동작

| 동작 | 웹 화면 | 서버 API와 인가 조건 | 엣지 전달 | 비고 |
| --- | --- | --- | --- | --- |
| 신뢰 발행 등록 활성화 (`activateTrustedPublisher`) | 없다. `web/lib/api/operator.ts:9`, `:18`에 조회 경로 정의만 있고 이를 사용하는 컴포넌트가 없다. | `lookupTrustedPublisher`와 `completeOperatorAction`이며 superadmin만 허용된다. 신뢰 발행이 활성화된 환경에서만 동작한다. | 식별자 한 조각까지 전달한다. | 4절 C3 |
| 공급망 예외 승인·회수 (`approveSupplyChainException`, `revokeSupplyChainException`) | 없다. `web/lib/api/operator.ts:10`, `:19`에 조회 경로 정의만 있다. | `lookupSupplyChainCandidate`와 `completeOperatorAction`이며 superadmin만 허용된다. | 식별자 한 조각까지 전달한다. | 4절 C3 |
| 최초 설정·비상 복구 | `web/app/[locale]/(operator)/operator-recovery/page.tsx`가 안내 화면이다. | 화면에서 호출하는 복구 API는 이번 조사에서 확인하지 않았다. 절차는 [로컬 운영 절차](operator-bootstrap-contract.md)를 따른다고 문서가 적고 있다. | 페이지 경로는 전달된다(`split.caddy:88`). | 이슈 본문의 10개 메뉴에는 없고 화면 계약 문서의 열 번째 행이다. |

권한이 없는 섹션의 해시를 직접 열면 본문을 렌더링하지 않고 접근 거부 안내만 표시한다(`web/components/OperatorIdentity.tsx:109-110`, `web/messages/ko.json:98`).

## 4. C1~C4 수정 상태 (#595)

네 결함은 2026-12-23에 고쳤다. 커밋은 `7ab85a8`(C3), `926a91d`(C1, C2, C4), `8631b8a`(검토 반영)이고 develop 병합은 `877dd9d`다. v0.19.6으로 2026-12-24에 운영에 배포했다. 운영자 호스트의 DNS가 열려 있지 않아 운영 화면에서는 확인하지 못했다. 병합본 `5acc084`의 Linux(swift:6.1) 전체 실행은 XCTest 1317건 실패 0(skip 21)이었다. skip 21건의 이름은 미확인이다. Toss 시험 상점을 쓰는 실제 취소와 대사는 하지 않았다. 실행 기록은 [s18 계획](../s18-closeout/plan.md)에 있다.

| 항목 | 수정 결과 | 시험 |
| --- | --- | --- |
| C1 | 서명 검증 뒤 업무 처리에서 발생한 대상 부재는 404, 상태 충돌은 409다. 거부 감사와 증명 소비는 유지한다. 화면은 두 경우 모두 신원을 유지하고 거부 사유를 표시한다. | `OperatorCancellationDBTests.swift`의 도우미 `verifyCancellationOutcomes`가 없는 작업의 404와 중복 대기 취소의 409를 확인한다. 웹은 `web/components/OperatorPayment.test.tsx`가 다룬다(`926a91d`). 이때 빠졌던 역할 변경은 2026-12-25에 고쳤고(`b663980`, `f298af3`) 아직 배포하지 않았다. 대상 없음·비활성은 404, 마지막 최고운영자 회수는 409이며 `testRoleChangeReportsMissingTargetAndLastSuperadmin`이 확인한다. |
| C2 | 최고운영자가 접수 30분 뒤 패스키로 종결을 요청한다. 커밋 뒤 결제사에서 적용된 취소는 대사한다. 참조가 없으면 [종결 트랜잭션에서 다시 인가](impact-and-rollback.md#미적용-취소의-종결과-대사)한 뒤 거부로 종결한다. 권한을 잃으면 대기로 남긴다. 검증 실패나 같은 참조의 미완료 기록은 대기로 남긴다. 재전송하지 않는다. 다른 결제사 자격으로 만든 작업의 종결은 409로 거부한다. 결제사 잔액이 내부 잔액과 달라 취소를 거부하면 결제 재대사를 예약한다(`8631b8a`). | 같은 도우미가 30분 전 종결의 409와 자격이 바뀐 뒤 종결의 409를 확인한다. `OperatorActionContextTests.swift`의 `closureProofBindsOperationAndReason`이 증명 결합을, `OperatorPaymentRouteDBTests.swift`의 `testUnappliedCancellationStaysPendingAndBlocksASecondOperation`이 미적용 취소의 대기 유지를 확인한다. 같은 파일의 도우미 `verifySubmissionReauthorization`은 결제사 호출을 기다리는 도중 세션이 폐기된 경우를 다룬다 |
| C3 | split 엣지가 신뢰 발행 등록과 공급망 후보의 단건 조회를 전달한다. 식별자 한 조각만 허용한다. | `scripts/tests/test_host_migration_configuration.py`와 엣지 fixture `scripts/test-host-migration-edge.py`(`7ab85a8`) |
| C4 | 대사 요청은 작업 ID를, 민감 작업 거부는 요청 대상 ID가 있으면 그 ID를 기록한다. | `OperatorPaymentRouteDBTests.swift`의 `testOperatorPaymentReconcileRequiresSuperadminAndNeverResubmits`가 대사 요청 감사와 대사 확인 감사의 대상 ID를 확인한다. `OperatorCancellationDBTests.swift`의 도우미 `verifyCancellationOutcomes`는 작업 ID로 찾은 감사 기록에 민감 작업 거부가 들어 있는지 확인한다 |

<details>
<summary>수정 전 조사 기록 (v0.19.5)</summary>


아래 네 항목은 소스, 호출자, 테스트 본문을 반증 관점에서 다시 읽어 판정했다. 실행으로 재현하지는 않았다. 네 항목 모두 거부 쪽으로 실패하므로 보안 영향은 없거나 낮고, 영향은 운영과 감사 추적에 있다. 이 문서를 쓴 시점에 코드는 고치지 않았다.

| 번호 | 판정 | 요지 | 운영 영향 |
| --- | --- | --- | --- |
| C1 | 확인됨(결함), 범위 한정 | 패스키 검증 뒤에 발생한 404와 409까지 401로 바뀐다. 증명과 신원 실패의 401은 설계 의도이다. | 중간 |
| C2 | 확인됨(결함) | 결제사에 적용되지 않은 취소 작업을 종결하는 경로가 없다. | 높음에 가깝다 |
| C3 | 확인됨(결함) | 계약이 admin 호스트의 API로 정의한 조회 두 개가 엣지 허용 목록에 없다. | split 프로필을 켠 뒤에 나타난다 |
| C4 | 확인됨(결함), 경미 | 감사 이벤트 두 종류에 대상 ID가 없다. | 감사 조회의 대상 ID 검색에 잡히지 않는다 |

### C1. 민감 작업 완료의 업무 오류가 401로 합쳐진다

**판정: 확인됨(결함), 범위 한정.**

- 근거: `completeAction`의 `do` 블록(`server/Sources/RegistryAPI/Auth/OperatorActionController.swift:164-292`)에서 발생한 모든 오류를 `catch` 절(`:293-296`)이 401로 바꾸고, 대상 없는 거부 감사를 남긴다. 블록 안의 업무 오류는 서로 다른 상태로 던져진다. 릴리스 없음은 404(`:209-210`), 결제 상태 충돌은 409(`:228`, `:232`)이다. 이 오류들은 패스키 서명 검증(`:193-195`) 뒤에 실행되는 `switch`(`:199-259`) 안에서만 발생하므로, 상태를 구분해도 검증되지 않은 호출자에게 대상의 존재를 알려 주지 않는다. 트랜잭션의 일시적 DB 오류도 같은 `catch` 절을 지나 401과 `operator.action.denied` 감사로 기록된다.
- 설계 의도인 부분: 재사용된 증명과 폐기된 세션의 401은 테스트가 고정한다(`server/Tests/RegistryAPITests/OperatorPersistenceDBTests.swift:303-305`, `:428-431`). 화면이 401에서 신원을 폐기하는 동작은 [운영자 인증](operator-authentication.md)의 41-45행과 웹 테스트(`web/components/OperatorInvitations.test.tsx:92-96`)가 고정한다. 그 문서의 401은 표시 운영자와 세션 운영자가 다른 경우를 가리킨다.
- 결함인 부분: 업무 충돌이 HTTP 401로 나오는 동작을 기대값으로 고정한 테스트는 찾지 못했다. 서버가 사유를 구분하지 않으므로 화면은 거부의 사유와 해결 경로를 표시할 수 없다(`operator-console.md:33`).
- 화면별 결과: 운영자 정책 화면은 표시 중인 신원을 지우고 로그인 화면으로 이동한다(`web/components/OperatorInvitations.tsx:83`, `web/components/OperatorIdentity.tsx:136`). 로그인 화면은 진입할 때 기존 세션을 조회하지 않으므로(`web/components/OperatorLogin.tsx:25-29`), 세션이 유효한 운영자도 패스키 로그인을 다시 해야 한다. 감사 내보내기 화면은 표를 지우고 접근 거부를 표시한다(`web/components/OperatorAudit.tsx:61-64`). 결제 화면은 상태 코드를 보지 않고(`web/components/OperatorPayment.tsx:44-57`) 제출 뒤의 모든 실패를 결과 미확정으로 표시하므로(`:122`), 서버가 커밋 전에 확정적으로 거부한 요청도 결과 미확정으로 보인다. 격리 화면은 401을 실패로 표시한다(`web/components/OperatorReleaseQuarantine.tsx:91-96`).
- 가장 작은 수정 방향: 서명 검증 뒤의 `switch`에서 던진 업무 오류만 전용 오류 형식으로 감싸 404와 409로 내보내고, 그 밖의 오류는 지금처럼 401로 둔다. 초대 상태 불일치(`:255`)는 409로 바꾼다. 결제 화면의 실패 문구는 상태 코드를 보고 고르도록 고친다. 서버를 바꾸지 않기로 결정한다면 `operator-console.md:33`의 문장을 현재 동작에 맞게 고친다.
- 미확인: `OperatorChallengeStore.consume`이 던지는 상태 코드는 읽지 않았다. 404나 409를 그대로 통과시키는 방식으로 고치면 검증 전 오류가 노출될 수 있으므로 전용 오류 형식을 제안했다.

### C2. 결제사에 적용되지 않은 취소 작업이 대기 상태에서 끝나지 않는다

**판정: 확인됨(결함).** 대사가 재전송하지 않는다는 점 자체는 설계 의도이다. 결함은 적용되지 않은 작업을 종결하는 경로가 어디에도 없다는 점이다. 담당 이슈는 #595이다.

- 근거: 취소 완료 요청이 트랜잭션 안에서 대기 행을 만들고(`OperatorActionController.swift:234-242`), 커밋 뒤에 `resolve`를 한 번 호출하며 이때만 전송 재인가 함수를 넘긴다(`:314-319`). 이 호출의 오류는 경고 로그만 남긴다(`:320-322`). 대사 요청은 재인가 함수 없이 `resolve`를 호출한다(`server/Sources/RegistryAPI/Auth/OperatorPaymentController.swift:55`). `resolve`는 결제사 조회 결과에 이 작업의 취소 참조가 없고 재인가 함수도 없으면 대기 상태를 반환한다(`server/Sources/RegistryAPI/Billing/OperatorPaymentCancellationService.swift:27-30`). 이 반환은 잔액 불일치 검사(`:31-33`)보다 앞에 있으므로, 대사 경로는 거부로 종결하는 분기에도 도달하지 못한다. 행을 종결하는 코드는 `record`(`:47-72`) 한 곳이고, 호출 위치는 32행, 35행, 44행이다.
- 대기 행이 남는 경우: 첫 호출에서 결제사 조회가 실패하거나 검증을 통과하지 못한 경우(`:20-24`), 취소 요청이 예외로 끝났고 결제사에는 적용되지 않은 경우(`:37-38`), 커밋과 `resolve` 호출 사이에 프로세스가 종료된 경우이다.
- 대기 행이 남았을 때의 결과: 같은 결제 시도에는 미완료 작업을 하나만 둘 수 있다(`server/Sources/RegistryCore/Migrations/CreateOperatorPaymentCancellation.swift:42-45`). 새 취소를 시도하면 행 생성이 고유 제약을 위반하고 C1의 `catch` 절이 이를 401로 바꾼다. 조회 응답은 미완료 작업이 있으면 취소를 비활성으로 내려준다(`OperatorPaymentController.swift:27-28`, `:44-45`). 따라서 그 결제 시도는 운영자 화면에서 다시 취소할 수 없다.
- 종결 경로 전수 확인: API 핸들러, 예약 작업, 워커, 관리 명령, 마이그레이션, 스크립트와 인프라에서 이 테이블과 모델의 이름을 검색했다. 대기 행을 종결하는 경로는 `record` 외에 없다.
- 테스트: `testOperatorCancellationReconcilesLostFullAndPartialResponsesWithoutResubmitting`(`server/Tests/RegistryWorkerTests/TossBillingDBTests.swift:141-246`)은 재인가 함수 없이 호출하면 대기 상태임을 단언한다(`:208-209`). 기존 작업 ID에 재인가 함수를 넘겨 다시 호출하면 결제사에 전송한다(`:210-215`). 서비스 함수는 같은 작업 ID의 재전송을 이미 지원하지만, HTTP 호출자 가운데 기존 작업 ID로 재인가 함수를 넘기는 곳은 없다. 결제사에 적용되지 않은 채 실패하는 경우를 다루는 테스트는 찾지 못했다.
- 문서와의 차이: `docs/operations/runbook.md`의 "운영자 결제 취소와 결과 확인" 절(237-239행)과 [권한 검토 런북](operator-access-review-runbook.md) 42행이 대사 뒤의 새 취소와 재전송을 전제로 적고 있었다. 두 문서에는 현재 구현의 동작을 사실로 적어 두었다.
- 영향: 금전 피해는 없다. 대사가 전송하지 않으므로 이중 취소가 일어나지 않는다. 대기 행과 `operator.payment.cancellation-requested` 감사 이벤트가 미결로 남고, 해당 결제 시도는 콘솔에서 다시 취소할 수 없다. 실결제 취소는 별도 환경 변수가 켜져 있어야 동작하며(`OperatorActionController.swift:221-222`), 운영 환경의 현재 값은 미확인이다.
- 가장 작은 수정 방향은 두 가지이며, 어느 쪽을 택할지는 5절 P6의 결정에 달려 있다.
  - 종결 방식: 대사 경로에서 결제사 조회가 유효하고 해당 참조의 취소가 없을 때, 재인증을 거친 최고운영자가 그 작업을 거부 상태로 종결할 수 있게 한다. `record(rejected: true)`를 그대로 쓸 수 있다. 전달 중인 요청이 뒤늦게 적용될 가능성을 막을 시간 기준이 필요하다.
  - 재전송 방식: 기존 작업 ID로 재인가 함수를 넘기는 경로를 추가한다. 전송은 작업 ID에서 만든 참조를 멱등 키로 쓴다(`server/Sources/RegistryAPI/Billing/TossClient.swift:184-189`). 결제사가 멱등 키를 보존하는 기간은 미확인이다.

### C3. 엣지 허용 목록에 조회 경로 두 개가 없다

**판정: 확인됨(결함).** 의도적으로 닫았다는 근거는 찾지 못했다.

- 근거: 서버는 운영자 경로 15개를 등록한다(`server/Sources/RegistryAPI/Auth/OperatorAuthController.swift:14-29`). 신뢰 발행 등록 조회는 23행, 공급망 후보 조회는 24행이다. 엣지의 `@operator_api`는 13개 경로만 나열하고(`infra/caddy/hosts/split.caddy:85`), 나머지 요청은 404로 응답한다(`:108`). OpenAPI는 신뢰 발행 등록 조회의 서버를 admin 호스트로 지정하고(`contracts/openapi/management-v1.yaml:193-194`), 반환된 등록 ID와 epoch을 패스키 챌린지와 완료에 쓰라고 적는다(`:197`). 서버 소스에서 epoch을 응답으로 내보내는 곳은 이 조회뿐이다(`OperatorActionController.swift:63-71`, `:88-90`). 동작 경로(`/action/options`, `/action`)는 엣지가 전달하므로, split 구성에서는 동작은 열려 있고 동작에 필요한 값을 얻는 조회만 닫혀 있다.
- 누락으로 판정한 근거: 허용 목록의 85행은 #595에서 세 차례 확장되었다. 커밋 `8bcc060`(2026-11-22, 감사 경로), `cc3abe5`(2026-11-22, 릴리스 조회), `83acc76`(2026-11-24, 결제 취소)이다. 두 조회 경로는 그 뒤인 2026-12-07에 추가되었고(`a967b0e`, `ae0fa60`), 두 커밋의 본문에는 엣지에서 닫아 둔다는 설명이 없다. 85행은 그 뒤로 바뀌지 않았다. 엣지 fixture는 13개 가운데 9개 경로만 호출하므로(`scripts/test-host-migration-edge.py:278-283`) 허용 목록의 내용을 고정하지 않는다.
- 설계 의도일 가능성: 웹에는 두 조회를 쓰는 화면이 없다(`web/lib/api/operator.ts:9-10`, `:18-19`에 경로 정의만 있다). 화면이 없으므로 엣지를 열지 않았다는 해석이 가능하지만, 계약이 admin 호스트의 API로 정의한 이상 계약과 구성의 불일치는 남는다.
- 영향: split 프로필을 켠 뒤에 나타난다. 최고운영자가 admin 호스트에서 신뢰 발행 활성화와 공급망 예외 승인을 계약대로 수행할 수 없다. 공급망 예외 회수는 예외 ID와 사유만 필요하므로 영향을 받지 않는다.
- 가장 작은 수정 방향: `split.caddy:85`에 두 경로의 패턴을 추가하고, 엣지 fixture의 경로 목록에 같은 경로를 추가한다. 화면을 만들지 않기로 결정한다면 OpenAPI와 [운영자 인증](operator-authentication.md)에 "엣지 미전달"을 적어 계약을 구성에 맞춘다. 어느 쪽인지는 5절 P4의 결정이다.

### C4. 감사 이벤트 두 종류에 대상 ID가 없다(경미)

**판정: 확인됨(결함), 경미.** 세 부분으로 나누어 판정했다.

- 대사 요청의 감사 이벤트에 대상 ID가 없다(결함). 감사 헬퍼는 대상 ID 인자를 선택 인자로 받는다(`OperatorAuthController.swift:282`). 대사 핸들러는 작업 ID를 53행에서 해석하고도 54행에서 넘기지 않는다(`OperatorPaymentController.swift:53-54`). 같은 작업의 요청 이벤트와 종결 이벤트는 작업 ID를 대상으로 기록한다.
- 민감 작업 거부의 감사 이벤트에 대상과 동작 종류가 없다(결함). 이벤트 이름이 `operator.action.denied` 하나이고 대상 ID가 없으므로(`OperatorActionController.swift:294`), 어떤 동작이 어떤 대상에 대해 거부되었는지 감사 기록으로 알 수 없다. 사유가 없는 것은 설계 의도이다. [운영자 인가](operator-authorization.md) 21행이 실패 원문을 감사 사유에 넣지 않는다고 적는다.
- 격리·복원과 역할 변경에 상관 ID가 없다(설계 의도, 문서 불일치였음). 격리·복원 응답은 릴리스 ID와 상태를 돌려주고(`OperatorActionController.swift:300-302`), 화면은 결과 미확정일 때 대상을 지우고 재조회를 유도한다(`web/components/OperatorReleaseQuarantine.tsx:91-96`). 대상 상태를 다시 조회해 결과를 확인하는 구조이므로 `operator-console.md:33`의 문장을 그 구조에 맞게 고쳤다.
- 테스트: 두 감사 이벤트의 형태를 단언하는 테스트는 찾지 못했다.
- 영향: 감사 조회의 대상 ID 검색(`server/Sources/RegistryAPI/Auth/OperatorAuditController.swift:54-56`)으로 특정 작업의 대사 요청 이력과 거부 이력을 찾을 수 없다.
- 가장 작은 수정 방향: `OperatorPaymentController.swift:54`에 `subjectID: input.operationID`를 넘긴다. `OperatorActionController.swift:294`에는 요청 본문의 동작에서 얻은 대상 ID를 넘긴다. 두 변경 모두 인자 하나의 추가이다.

</details>

## 5. 결정 사항과 남은 정책

| 번호 | 내용 | 근거 |
| --- | --- | --- |
| P1 | 현재 감사 담당자와 최고운영자는 조회할 수 있고, 최고운영자는 재인증하면 내보낼 수 있다. 화면 계약도 이 동작을 명시한다. 보존 기간과 폐기 절차를 확정할 때까지 자동 폐기를 보류한다. 운영의 실제 열람·내보내기 감사는 별도로 확인한다. | `docs/p3-auth/operator-console.md:35`, `web/components/OperatorIdentity.tsx:124-126`, `docs/p3-auth/operator-access-review-runbook.md:14-16` |
| P2 | operator, billing, support 역할에는 허용 동작이 하나도 없다. #593의 권고안은 billing에 청구 업무, operator에 운영 업무, support에 제한 조회를 둔다. 결제 요약 조회도 현재는 billing에게 거부된다. 권고안을 구현할지, 현재 상태를 확정할지 결정이 필요하다. | `OperatorActionContext.swift:17-23`, `OperatorPaymentController.swift:23`, `docs/p3-auth/operator-authorization.md:19` |
| P3 | 조회 권한이 동작 키로 표현되지 않는다. #593 본문은 UI 메뉴 권한과 API 권한을 동일 action key에 연결한다고 적고, #594의 첫 대응 코멘트는 역할 키를 메뉴 표시 권한으로 해석하지 않는다고 적는다. 그러나 감사 조회는 서버와 화면이 각각 역할 이름을 직접 검사한다. 조회용 키를 추가할지, 계약 문구를 고칠지 결정이 필요하다. | `OperatorAuditController.swift:34`, `web/components/OperatorIdentity.tsx:80`, 2.3절 표 B |
| P4 | 두 단건 조회를 엣지에서 허용하기로 확정했다. 현재 최고운영자 권한은 유지한다. 메뉴 배치와 역할 확대는 미정이다. | 3.3절, C3 |
| P5 | 조회의 읽기 감사 기준이 일정하지 않다. 감사 조회와 결제 요약 조회는 읽기 감사를 남기고, 릴리스 조회, 신뢰 발행 등록 조회, 공급망 후보 조회는 남기지 않는다. 어떤 조회를 감사 대상으로 삼을지 기준이 필요하다. | 2.3절 표 B의 "읽기 감사" 열 |
| P6 | 접수 30분 뒤 최고운영자가 사유와 새 패스키 증명으로 미적용 취소를 거부 종결한다. 자동 재전송은 없다. | C2, [운영 런북](../operations/runbook.md) |
| P7 | 초대 발급과 초대 취소에는 사유 입력이 없다. 다른 열 개 민감 작업과 같은 기준으로 사유를 요구할지 결정이 필요하다. | `OperatorActionContext.swift:35-36`, `OperatorActionController.swift:282-283` |

검토 주기, 담당자와 대리자, 경보 수신처, 감사 보존 기간은 이 문서의 범위 밖이며 런북 초안의 "승인에 필요한 결정" 표가 이미 다루고 있다.

## 6. 최초 조사 당시 미확인 항목

- 최초 조사에서는 시안 메뉴 수와 예시 표시를 이슈 코멘트에서 인용했다. 2026-12-27에 원본 ZIP과 [메뉴별 동작](operator-console.md#최종-관리자-시안의-동작-범위)을 다시 확인했다.
- 마지막 최고운영자 보호와 세션 폐기를 담당하는 DB 규칙의 정의 위치는 읽지 않았다.
- 공개 상태 조회 API와 복구 화면이 호출하는 API는 확인하지 않았다.
- 2.4절과 4절의 테스트 부재는 `server/Tests` 문자열 검색 결과에 근거한다. 검색에 잡히지 않는 방식으로 작성된 테스트가 있을 수 있다.
- 4절의 결함은 실행으로 재현하지 않았다. 어떤 테스트도 실행하지 않았다.
- 운영 환경의 설정 값(실결제 취소 활성화 여부, admin 호스트의 활성 여부, 신뢰 발행 활성 여부)은 조회하지 않았다.
- 결제사의 멱등 키 보존 기간과, 응답 없이 끝난 취소 요청이 뒤늦게 적용될 수 있는지는 확인하지 않았다.
- `OperatorChallengeStore.consume`과 `OperatorSupplyChainExceptions.approve`, `revoke`가 던지는 상태 코드는 읽지 않았다.
- #595와 #602의 이슈 코멘트에 C2나 C3의 의도를 적은 기록이 있는지는 미확인이다.
- v0.19.5 릴리스의 진행 상태와 운영 호스트의 현재 동작은 조회하지 않았다. 이 문서의 모든 근거는 기준 커밋의 소스이다.
