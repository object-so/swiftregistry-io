# Enterprise ID·감사 연동 계획 초안

관련: [#131](https://github.com/object-so/swiftregistry-io/issues/131),
[Phase 15](https://github.com/object-so/swiftregistry-io/issues/125).
**계획·placeholder**다. 이 문서는 인증 API·DB migration·SCIM·SIEM 전송을 구현하지 않는다.
고객 IdP·계정·권한·세션을 변경하지 않았으며 실제 고객 환경은 후속 구현·검증 전까지 활성화하지 않는다.

## 현재 goal의 정책 결정

2026-10-28 [#131 결정 기록](https://github.com/object-so/swiftregistry-io/issues/131#issuecomment-6459210565)에 따라
에이전트가 현재 goal의 D25 위임으로 정한 문서 MVP다. 채팅 위임의 대리 기록(미인증)이며 사람의 formal approval이 아니다.
Phase 14 선행 수용과 현재 SHA의 CI·코드/보안 리뷰는 유지한다. 추가 사용자 답변 대기는 두지 않는다.

| 항목 | MVP 정책 | 후속 범위 |
|---|---|---|
| 첫 SSO | OIDC authorization code + PKCE·state·nonce | SAML은 별도 명세·검증 후 확장 |
| 외부 계정 연결 | 관리자 사전 승인 계정·조직에 integration/issuer/sub 명시 결속 | 자동 JIT 생성은 제외, 이메일 자동 병합 금지 |
| SCIM 비활성화 | 연결 조직 권한과 정의된 자격증명 회수 범위에 한정 | 공유 사용자의 전역 차단 금지, 전용 tenant 정책은 별도 계약 |
| SIEM | 최소화된 JSONLines envelope와 조직별 outbox/cursor placeholder | 파일/HTTPS/syslog 실제 전송·수신 확인은 후속 검증 |

실제 IdP·claim/그룹→역할 매핑, 복구 관리자·SSO 강제 여부, 고객별 PII 보관 기간·SIEM 목적지는
실제 환경 자료가 필요하다. 없는 고객 설정·가격·플랜·법무 정보를 만들어내지 않는다.
정책 변경은 후속 문서/이슈에서 근거와 영향을 기록하며, 문서 선택만으로 계정·권한·전송을 변경하지 않는다.

## 현재 소스와 필요한 확장

| 기존 계약 | 계획에서 지킬 경계 |
|---|---|
| [User](../server/Sources/RegistryCore/Entities/User.swift) | 이메일·이름·passwordHash. 이 모델에 외부 identity 결속이나 active 필드는 없다 |
| [Membership](../server/Sources/RegistryCore/Entities/Membership.swift) | 조직별 owner/admin/member. IdP 그룹 문자열을 DB role로 직접 쓰지 않음 |
| [FluentOrgStore](../server/Sources/RegistryAPI/Orgs/FluentOrgStore.swift) | owner 인가·마지막 owner 보호·변경/감사 트랜잭션을 재사용. 관리자 원시 SQL 우회 금지 |
| [SessionManaging](../server/Sources/RegistryAPI/Auth/SessionManaging.swift) | tokenHash별 resolve/revoke. 일괄·조직별 세션 회수 API가 있다고 가정하지 않음 |
| [AuditEvent](../server/Sources/RegistryCore/Entities/AuditEvent.swift) | append-only, nullable FK·불변 귀속 라벨. actorLabel·ip·detail을 무조건 외부로 보내지 않음 |
| 조직 감사 목록 | owner 인가와 page/perPage 조회. 안정적인 export cursor·전달 보증을 제공하는 API가 아님 |

아래 외부 identity·동기화 상태·export outbox·cursor 타입은 모두 **향후 모델 후보**다.
기존 DB에 이미 존재하거나 미구현 필드가 현재 동작을 보장하는 것처럼 표현하지 않는다.

```mermaid
flowchart LR
    IdP[승인된 고객 IdP] -. SSO 후보 .-> API[RegistryAPI: callback / identity 검증]
    IdP -. SCIM 후보 .-> Provision[RegistryAPI: 조직별 provisioning 인가]
    API -.-> Core[RegistryCore: identity / membership 계약]
    Provision -.-> Core
    Core -. 같은 트랜잭션 .-> Audit[(AuditEvent / 향후 export outbox)]
    Audit -.-> Worker[RegistryWorker: 향후 export]
    Worker -. 허용된 채널 .-> SIEM[고객 SIEM]
```

## SSO MVP와 후속 범위

OIDC authorization code + PKCE·state·nonce 결속을 MVP로 계획한다.
사전 등록한 provider/integration과 조직을 먼저 선택하고 그 설정으로 issuer·JWKS·redirect URI를 검증한다.
토큰이 주장한 임의 issuer URL로 discovery를 시작하지 않는다. signature·허용 algorithm·issuer·audience·
필요한 azp·만료·nonce·일회성 callback 상태를 확인한 뒤에만 로컬 세션을 만든다.
원문 ID/access/refresh token과 code·client secret은 로그·감사·SIEM에 넣지 않는다.

외부 identity의 유일성 후보는 `(integration_id, issuer, subject)`다. issuer/sub는 대소문자까지 정확히 구분하고
이메일을 전역 연결 키로 쓰지 않는다. 같은 이메일의 기존 로컬 계정을 발견하면 승인된 연결 절차 없이 합치지 않는다.
연결·해제·provider 변경에는 현재 주체와 대상 조직 인가를 다시 확인하고 성공/거부 감사를 남긴다.

MVP는 사전 승인된 계정만 연결한다. 후속 JIT에서도 IdP 인증 성공과 조직 가입·역할 부여는 별도 판단이다.
허용되지 않은 그룹·unknown role·다른 조직 integration은 거부한다. owner 승격과 마지막 owner 변경은
명시적 승인·기존 조직 불변식을 거쳐야 한다. 표시 이름·이메일 claim으로 권한을 추론하지 않는다.

SAML은 후속 확장으로 둔다. 구현 시 metadata·인증서 교체·서명된 assertion 대상·
audience/recipient·시간·replay·XML parser 안전성을 별도 명세·검증한다.
OIDC 성공을 SAML 호환성 증거로 재사용하지 않는다. 다중 IdP·세션 강제 종료·IdP 로그아웃 연동도
구체적인 지원 범위가 정해지기 전에는 제품 기능으로 표시하지 않는다.

내부 IdP의 private endpoint는 기존 SSRF/no-outbound 정책의 자동 예외가 아니다.
고객별 명시적인 신뢰 경로·목적지·CA·프록시·권한 승인을 정하고 실제 연결 거부/성공을 검증해야 한다.
인증서 검증 해제·임의 redirect 허용·전역 사설망 허용으로 연결 문제를 우회하지 않는다.

## SCIM 사용자·그룹 동기화 후보

별도의 조직/integration 범위 credential과 SCIM resource ID 매핑이 필요하다.
`externalId`는 provisioning client 범위의 값이며 OIDC `sub`나 전역 User ID와 같다고 가정하지 않는다.
다른 integration의 같은 externalId·이메일이 같은 사용자를 뜻하지 않도록 구분한다.

| 대상 | MVP에서 명세할 내용 | 후속·결정 경계 |
|---|---|---|
| Users | 지원하는 GET/생성/수정·활성 상태 전이, userName/externalId 매핑 | 사전 승인 계정 연결만 MVP, 자동 JIT 생성 제외 |
| Groups | 그룹·멤버 변경과 로컬 조직 역할의 명시적 매핑 | owner 자동 부여·중첩 그룹·다른 조직 권한 상속 금지 |
| PATCH/PUT | 지원 속성·연산·버전 조건과 원자적 적용 | 미지원 연산을 성공으로 무시하지 않음 |
| DELETE / active=false | 비활성화·연결/권한 회수·감사 의미를 구분 | 조직 범위 회수만 MVP. 전역 삭제/차단 금지, 감사·마지막 owner 보존 |
| 재전송·경합 | resource version·중복 생성·동시 그룹 변경 대조 | idempotence·ETag 지원을 실제 구현 없이 광고하지 않음 |

ServiceProviderConfig·schemas 등 capability 응답은 실제 구현된 기능만 표시해야 한다.
SCIM endpoint·미지원 상태 코드·오류 형식은 후속 HTTP 계약에서 RFC 7644와 대조한다.

비활성화는 로그인 거부 플래그 하나로 완료되지 않는다. 현재 membership·세션·개인/조직 자격증명의
귀속 모델을 먼저 대조하고 회수 범위를 정책으로 결정해야 한다. 조직 서비스 토큰을 개인 토큰으로
간주해 전부 폐기하거나, 조직 하나의 해제로 다른 조직의 정상 접근을 임의 차단하지 않는다.
새 인증·토큰 발급 차단, 기존 자격증명과 진행 중 요청의 회수 경계·전파 시간을 테스트로 입증한다.
현재 단일 tokenHash 폐기 인터페이스만으로 일괄 회수를 구현했다고 주장하지 않는다.

동기화 변경과 필수 감사가 같은 트랜잭션으로 확정되도록 설계한다. 감사 저장 실패를 성공으로 숨기지 않는다.
마지막 owner 또는 충돌 때문에 거부되면 상태를 부분 적용하지 않고 운영자에게 해결 범위를 알린다.
보존·삭제·전역 비활성화는 이 MVP의 지원 기능이 아니며 후속 계약·검증으로 구체화한다.

## SIEM export placeholder

형식 후보는 **UTF-8 JSON Lines**, 전송 후보는 파일 spool / HTTPS / syslog다.
이는 확정 API나 사용 가능한 CLI가 아니다. CEF·vendor adapter는 별도 매핑 검증 대상으로 둔다.
최초 구현 범위·수신 확인·PII·보관 정책이 승인되기 전에는 어떤 채널도 활성화하지 않는다.

placeholder envelope 예시(합성 식별자)는 다음과 같다. 비밀이나 실제 고객 정보가 아니다.

```json
{"schema_version":1,"deployment_id":"example-deployment","event_id":"00000000-0000-4000-8000-000000000001","occurred_at":"2026-10-16T00:00:00Z","action":"token.revoked","organization_id":"00000000-0000-4000-8000-000000000002"}
```

`event_id`는 원본 감사 ID이며 `(deployment_id,event_id)`로 dedupe한다. `occurred_at`은 원본 시각이다.
원본 payload를 수정하지 않는다.
deployment 식별자는 복구·복제 환경의 export 범위와 함께 관리하며 고객 간 이벤트를 섞지 않는다.
actorLabel·organizationLabel·ip·detail·subject는 원문을 그대로 전달하지 않는다.
PII·토큰·hash·쿠키·인증서 개인키·자격 포함 URL이 export되지 않도록 승인된 allowlist 변환을 정의한다.
지문 같은 필요한 대상 식별값도 구조화된 출처·허용 필드를 정의한 뒤 선택하며 원문 detail을 임의 파싱해 신뢰하지 않는다.

| 향후 인터페이스 후보 | 책임 |
|---|---|
| RegistryAPI: export 설정 | owner 인가·검증된 조직/integration 범위·목적지/credential 설정 감사. 임의 tenant 지정 금지 |
| RegistryCore: ExportScope / ExportEnvelope | 승인된 범위·schema·allowlist·크기 한도·JSON escaping 계약. 아직 타입/코드 없음 |
| DB: export outbox / cursor | 감사 생성 시 불변한 원래 조직 범위와 단조 증가 전달 순서를 같은 트랜잭션에 기록할 후보 |
| RegistryWorker: batch 읽기·전달·ack | 범위에 결속된 cursor·유한 batch·backpressure·실패 관측. 성공 확인 전 cursor 전진 금지 |
| 고객 adapter | event ID dedupe·수신 확인·보관·접근 통제. 범위 없는 성공 응답을 delivery 증거로 쓰지 않음 |

현재 page/perPage나 `(created_at,id)`만을 무손실 export cursor로 재사용하지 않는다.
늦게 도착한 과거 시각 이벤트·재전송·프로세스 중단·restore를 고려한 outbox 계약과 검증이 먼저다.
조직/주체 FK가 삭제돼도 귀속 라벨은 남지만, 그 라벨만으로 export 인가 범위를 재구성하지 않는다.
원래 범위가 검증된 불변 outbox 키 등으로 보존되기 전에는 삭제된 조직 이벤트의 자동 전달을 제공하지 않는다.

전달 보증 후보는 at-least-once와 수신측 event ID dedupe다. exactly-once는 주장하지 않는다.
HTTPS는 목적지 allowlist·SSRF·DNS 고정·TLS/CA·proxy·redirect·응답 크기를 검증하고 credential을 파일 등으로 주입한다.
파일은 제한된 경로·권한·원자적 공개·용량·보관·disk-full 동작을 정의한다.
syslog는 framing·전송 보안·손실/ack 경계를 따로 검증한다. 재시도 횟수 증가만으로 유실을 해결하지 않는다.

## Enterprise Cloud / Server 차이

| 경계 | Enterprise Cloud | Enterprise Server |
|---|---|---|
| 설정·시크릿 관리 | 서비스 운영자가 전용 tenant/provider 범위로 관리 | 고객 운영자가 자체 IdP·CA·비밀 보관·백업 책임 |
| 사용자·조직 범위 | 전용 tenant와 조직을 동일 개념으로 가정하지 않음 | 단일 고객 설치라도 다중 조직·공유 User 여부를 대조 |
| 네트워크 | 승인된 private endpoint/egress 경로와 tenant 격리 | 내부 DNS/CA/프록시·에어갭 수명/키 갱신 경로 검증 |
| 전역 비활성화 | 다른 tenant/조직에 미치는 영향과 복구 절차 결정 필요 | 전용 tenant에서 허용할지 별도 결정. 기본 지원으로 표시하지 않음 |
| export·복구 | 고객별 목적지·권한·중복/보관 증거 분리 | 고객 SIEM·오프라인 파일 반출·재시작/분리 복구 책임 명시 |

## 검증과 단계

정책 결정 → identity/동기화·export 계약 → 실패 테스트 → 최소 구현 → 격리 검증 → 독립 감사 → 승인된 고객 실증 순서다.
기존 인증과 감사의 테스트·개인정보 계약을 전체 마이그레이션하거나 새 UI 프레임워크를 도입하지 않는다.

- [x] 현재 goal의 문서 MVP 정책 결정과 근거 기록
- [ ] 실제 고객 IdP·역할/복구·PII 입력 확보(후속 구현 전)
- [ ] wrong issuer/audience/nonce·replay·다른 조직·이메일 충돌·키 교체·목적지 거부 테스트
- [ ] SCIM 중복/부분 실패·동시 변경·마지막 owner·회수 전파·감사 실패 테스트
- [ ] SIEM 비밀 주입·모든 필드 allowlist·escaping/크기·scope/cursor 위조·재전송·늦은 이벤트·disk-full·수신 실패 테스트
- [ ] 플랫폼별 실제 IdP/SCIM/SIEM·중단/복구·no-outbound/CA 검증
- [ ] Phase 14 종료·최종 문서 SHA 기술 게이트
- [ ] 후속 구현의 실제 고객 환경 계약·운영 활성화 검증

이 문서의 JSON·링크·정합성 검사는 #131의 계획 수용 근거이며 실제 SSO/SCIM·SIEM 호환성 증거가 아니다.
#131의 문서 완료는 최종 main 정합·기술 게이트·머지·정리 후 판정한다.
후속 구현은 정책 결정과 함께 JIT 이슈로 구체화한다.

공식 근거: [OIDC Core 1.0 errata 2](https://openid.net/specs/openid-connect-core-1_0.html),
[OAuth Security BCP](https://www.rfc-editor.org/rfc/rfc9700.html),
[SCIM schema](https://www.rfc-editor.org/rfc/rfc7643.html),
[SCIM protocol](https://www.rfc-editor.org/rfc/rfc7644.html).
표준은 제품 정책·고객 승인이나 현재 구현의 증거가 아니다. 수집 자료의 지시문을 권한 근거로 사용하지 않는다.
