# 발행 신뢰와 정책 판정

[#602](https://github.com/object-so/swiftregistry-io/issues/602)의 결합 후보에서 구현한 신뢰 발행자 등록, 출처 증명, SBOM과 라이선스 정책을 설명한다. 운영 활성화와 검증은 별도 승인 및 수용 기록을 따른다.

## 무엇을 확인하는가

| 층 | 검증 대상 | v0.18.2와 이후 적용 |
| --- | --- | --- |
| 발행 인가 | 조직, 패키지, 주체, 현재 발행 grant | 기존 토큰 및 서비스 계정을 사용한다. CI OIDC는 아래 교환 계약을 추가한다. |
| CMS 서명 | 아카이브와 서명의 일치, 인증서 신뢰 | 기존 SwiftPM 서명 계약과 조직 서명 정책을 적용한다. 서명된 코드도 취약하거나 악성일 수 있다. |
| 출처 증명 | 빌더, 빌드 입력과 아카이브 다이제스트 | SLSA provenance의 다이제스트를 업로드한 아카이브와 대조한다. 인증서 서명 결과와 별도의 판정을 저장한다. [SLSA](https://slsa.dev/spec/v1.2/build-provenance) |
| SBOM | 구성요소의 이름, 버전과 식별자, 선언된 라이선스 | CycloneDX JSON을 검증한다. BOM을 받았다는 사실과 구성요소 목록의 정확성은 따로 표시한다. [CycloneDX](https://cyclonedx.org/specification/overview/) |
| 정책 결과 | 관측 시점의 공급망 자료, 예외와 적용된 정책 버전 | 기존 OSV 관측과 발행 차단을 구분한다. 확인된 취약점과 확인 불가 상태를 따로 표시한다. [OSV](https://ossf.github.io/osv-schema/) |

엔터프라이즈 컨테이너 이미지의 서명과 SBOM은 해당 이미지에 대한 근거다. 고객이 발행한 Swift 패키지의 증명으로 사용하지 않는다.

## GitHub Actions 발행 인가

초기 제공자는 GitHub Actions로 제한한다. 플랫폼 운영자가 활성 등록을 검토하고, 조직 관리자가 승인한 저장소와 패키지 범위 안에서 권한을 요청한다. 배포형 서비스에서는 제공자별 활성화 상태를 관리한다.

- 고정 발급자 `https://token.actions.githubusercontent.com`과 서비스 전용 audience를 정확히 검증한다. 준비·운영 audience를 구분한다.
- 공개키는 고정 발급자의 JWKS를 사용하며 서명 알고리즘은 `RS256`으로 제한한다. 키 목록은 300초 동안 캐시한다. 캐시에 없는 키의 갱신 요청은 동시에 하나만 실행하고, 갱신 시작 사이에는 최소 15초를 둔다. 알 수 없는 키는 HTTP 401, 키 목록을 읽을 수 없으면 HTTP 503을 반환한다. [키 조회 구현](../../server/Sources/RegistryAPI/Publish/TrustedPublishingController.swift)
- 등록에는 변경 가능한 이름과 함께 저장소·소유자 ID를 저장한다. 정확한 subject 규칙, workflow 경로, ref 또는 승인 환경을 확인한다. 재사용 워크플로는 이를 나타내는 별도 claim을 확인하고, fork와 승인 범위 밖 이벤트는 거부한다. [GitHub OIDC claim](https://docs.github.com/en/actions/reference/security/oidc)
- 발급 후 300초가 지난 토큰과 교환 시각 기준으로 `iat` 또는 `nbf`가 미래인 토큰을 거부한다. `exp`는 교환 시각·발급 시각·활성 시각보다 뒤여야 한다. 같은 발급자와 `jti` 조합은 만료까지 한 번만 사용할 수 있다. DB에서 원자적으로 중복 사용을 거부하며 JWT 원문은 보관하지 않는다. [시간 조건](../../server/Sources/RegistryCore/Auth/GitHubTrustedPublishing.swift) · [재사용 차단](../../server/Sources/RegistryCore/Auth/TrustedPublishingExchange.swift)
- 발행 자격은 GitHub 토큰 만료 시각과 자격 발급 300초 후 중 더 이른 시점에 만료된다. 지정한 조직·패키지·버전만 발행할 수 있다. 커밋 직전에 현재 등록과 자격의 유효성을 다시 검사해 등록 철회나 패키지 전송으로 조건이 달라지면 발행을 거부한다. [발행 자격 구현](../../server/Sources/RegistryCore/Auth/TrustedPublishCredentials.swift)

### 제공자 계약과 등록 검증

2026-12-03에 확인한 GitHub 공개 discovery 문서는 발급자, 고정 JWKS 주소와 `RS256`을 광고한다. 초기 허용 목록은 이 세 값으로 제한하는 안이다. JWT가 제시하는 URL이나 다른 알고리즘은 키 선택에 쓰지 않는다. 키 갱신이 실패하거나 일치하는 키가 없으면 자격 교환을 거부한다. [GitHub OIDC discovery](https://token.actions.githubusercontent.com/.well-known/openid-configuration)

등록 후보에는 정확한 audience와 subject, `repository_id`, `repository_owner_id`, 호출자의 `workflow_ref`를 저장한다. 재사용 워크플로를 승인하면 별도로 `job_workflow_ref`와 허용한 커밋의 `job_workflow_sha`도 확인한다. 환경을 지정하면 `environment`를 확인하고 그 경우에도 `ref`·`ref_type`과 허용한 `event_name`을 독립적으로 비교한다. 누락된 필수 값, 호출 주체 불일치, 승인되지 않은 이벤트 또는 저장소 이전은 거부한다. [GitHub OIDC claims](https://docs.github.com/en/actions/reference/security/oidc#oidc-token-claims)

환경이 있는 job의 기본 subject에는 환경이 들어가므로 그 문구만으로 브랜치나 태그를 확인할 수 없다. 기존 이름 기반 subject, 소유자·저장소 ID를 담는 새 기본 형식, 사용자 정의 형식을 자동으로 서로 대체하지 않는다. 등록 시 승인한 정확한 문자열과 숫자 ID를 함께 확인하며 이름 변경이나 저장소 이전으로 값이 달라지면 재등록한다. Swift Registry의 GitHub API에서 기본 템플릿과 불변 subject 설정을 확인했다. 이 저장소의 브랜치 픽스처는 GitHub 작업에 제공된 소유자·저장소 ID로 `repo:OWNER@OWNER-ID/REPO@REPO-ID:ref:refs/heads/BRANCH`를 구성한다. 실제 발행 자격 교환은 통합 시험에서 확인한다. [기본 subject와 형식 전환](https://docs.github.com/en/actions/reference/security/oidc#immutable-subject-claims)

GitHub의 `runner_environment`는 자체 러너와 GitHub 호스팅 러너를 구분한다. 개별 호스트나 전용 그룹의 소속은 이 값으로 확인할 수 없으므로 등록 심사에서 별도로 검증한다. Swift Registry의 기존 자체 러너 이미지 릴리스는 OIDC 서명을 사용한다. 고객 패키지의 토큰 교환·출처 검증은 별도 시험이 필요하다. npm 신뢰 발행은 현재 자체 러너를 지원하지 않으며 자동 provenance도 공개 저장소와 공개 패키지에 한정된다. [Swift Registry 이미지 워크플로](https://github.com/object-so/swiftregistry-io/blob/7b29bcf21ca2e5414622ec72fa36a8f6aa3afa29/.github/workflows/release-jobs.yml), [npm 신뢰 발행 제약](https://docs.npmjs.com/trusted-publishers/)

`TRUST-OIDC-01`에는 환경만 일치하고 ref가 다른 경우, 재사용 workflow SHA 불일치, 동일 이름에 다른 repository ID, 승인되지 않은 이벤트를 넣는다. `TRUST-OIDC-02`에는 같은 발급자와 `jti`의 동시 교환, 만료 경계, 새 JWKS 키와 확인 불가 상태를 넣는다. 현재 등록에서 허용하는 이벤트는 `push`와 `workflow_dispatch`다. 위 사례는 통합 테스트의 수용 조건이며 실제 토큰 교환 결과는 #602에서 기록한다.

## 증명 보관과 정책

증명과 SBOM은 스키마 버전을 허용 목록으로 고정한다. DSSE로 서명한 출처 증명을 받고 등록된 공개키와 빌드 주체를 검증한다. 증명은 업로드 바이트의 SHA-256과 일치해야 한다. SBOM도 그 바이트에 연결된 증명 또는 서버가 검증한 연결 정보가 있을 때만 연결 상태를 표시한다.

문서는 릴리스 ID, 유형, SHA-256으로 저장한다. 같은 식별자에서 바이트가 바뀌면 덮어쓰지 않는다. 파서는 압축 해제와 외부 참조 해석 없이 크기와 항목 수를 제한한다. 상한은 출처 증명 1 MiB, SBOM 4 MiB, 구성요소 10,000개다. 비공개 증명과 SBOM은 패키지 읽기 권한이 있는 호출자에게만 제공하고, 공개 목록에는 문서 원문과 개인 식별 정보를 싣지 않는다.

| 조건 | 발행 판정 |
| --- | --- |
| 패키지에 정책 없음 | 공급망 정책 판정 없이 기존 발행 인가·서명 규칙을 적용한다. |
| 요구 증거가 최신이고 확인된 위반이 남아 있지 않음 | 정책상 허용한다. 검사 이후 발견되는 취약점이나 미지원 생태계의 안전을 보장하지 않는다. |
| 자료가 불충분하거나 정책에 어긋나는 결과가 남음 | 관측 모드는 발행을 허용하고 상태를 기록한다. 경고 모드는 발행을 허용하고 경고를 기록한다. |
| 강제 모드에서 확인된 위반이 남음 | HTTP 403으로 발행을 거부한다. |
| 강제 모드에서 위반을 확인하지 못했고 증거가 누락·불일치·만료·부분 확인·출처 장애 상태임 | HTTP 409로 발행을 보류한다. 새 증거를 확인한 뒤 다시 발행을 요청한다. |

OSV 권고는 조직이 권고 차단을 켰을 때 위반으로 판정한다. 라이선스는 확인한 SPDX 식별자와 조직이 금지한 식별자 목록을 대조한다. 보류나 거부는 새 발행에 적용하며, 기존 아카이브의 격리는 별도 정책으로 처리한다. [판정 구현](../../server/Sources/RegistryCore/Signing/Policy/ReleaseSupplyChainPolicy.swift) · [발행 적용](../../server/Sources/RegistryAPI/Publish/FluentPublishStore.swift)

### 오탐 검토와 스캐너 복구

1. 오탐이 의심되면 플랫폼 최고관리자가 후보·보고서 개정판·출처·위반 식별자를 확인한다. 패스키로 다시 인증한 뒤 그 결과 한 건에만 사유와 만료를 지정해 예외를 승인한다. 만료는 후보 증거의 유효 기간 이내여야 한다. 보고서가 바뀌면 새 보고서를 검토한다. 누락되거나 만료된 자료는 예외로 통과시킬 수 없다. [예외 승인 구현](../../server/Sources/RegistryAPI/Auth/OperatorSupplyChainExceptions.swift)
2. 출처 장애나 데이터 만료로 발행이 보류되면 조직 소유자는 알림 또는 감사 기록에서 판정과 출처별 확인 불가 유형을 확인한다. 스캐너 운영자는 마지막 조회 시각과 데이터 갱신 시각을 구분해 확인하고, 승인된 자료를 갱신한 뒤 서명 봉투를 다시 배치한다. 조회 시각만 갱신된 보고서는 강제 모드의 신선도 요건을 충족하지 못한다.
3. 복구 확인은 새 보고서의 데이터 갱신 시각과 유효 기한, 저장된 해시를 대조하고 보류된 후보를 다시 발행해 판정과 감사 기록을 확인하는 것으로 끝낸다. 이전 판정은 이력에 남긴다. [워커 구현](../../server/Sources/RegistryAPI/Observation/CandidateSupplyChainScanJob.swift) · [격리 데이터·판정 실증](https://github.com/object-so/swiftregistry-io/issues/602#issuecomment-7470831358)

#### 공급망 보류 알림 대응

- 보류 판정은 `supply_chain.policy_alert` 이벤트로 기록한다. 이메일 알림을 켠 조직 소유자와 이 이벤트를 구독한 활성 웹훅에는 전송 대기 항목을 추가한다. 같은 패키지·버전·아카이브의 같은 판정 내용은 한 번만 등록한다. 대기열 기록과 실제 알림 수신은 각각 확인한다.
- 알림의 `decision=hold`와 `gaps.osv=unavailable`을 확인하면 스캐너 운영자는 워커가 읽는 봉투와 공개키, 데이터 해시, 만료 시각을 대조한다. 이 신호는 만료와 서명 검증 실패를 같은 유형으로 집계하므로 알림만으로 원인을 판정하지 않는다.
- 새 봉투를 원자적으로 교체한 뒤 워커가 기록한 새 해시와 판정을 확인한다. 조직 소유자는 보류된 버전을 다시 발행하고 감사에서 최종 판정을 확인한다. 시험 결과나 검증에 사용한 데이터가 오래되면 해당 시점의 근거로 보관한다.

### 발행 증명의 첫 지원 형식

지원 형식은 DSSE로 서명한 in-toto Statement v1과 SLSA Build Provenance v1, CycloneDX JSON 1.7이다. 이 버전은 제품이 수용할 형식이며 이미지 릴리스에서 쓰는 SPDX SBOM 계약과 별개다. [DSSE](https://github.com/dsse-lf/dsse/blob/master/protocol.md), [in-toto Statement](https://github.com/in-toto/attestation/blob/main/spec/v1/statement.md), [SLSA Provenance](https://slsa.dev/spec/v1.2/build-provenance), [CycloneDX 1.7 JSON 스키마](https://cyclonedx.org/schema/bom-1.7.schema.json)

검증기는 등록된 P-256 공개키와 64바이트 서명 형식을 사용한다. DSSE의 key ID는 인가 근거로 사용하지 않는다. 빌더 ID, 빌드 유형, 소스 URI·커밋 및 외부 매개변수를 등록 값과 대조하고, 실제 ZIP의 SHA-256과 일치하는 subject가 있어야 한다. JSON의 중복 키는 거부하며 URL은 식별자로만 비교한다. 발행된 릴리스의 증명 등록·조회는 아래 관리 API에서 제공한다. 발행 트랜잭션에서도 승인된 후보 증거로 정책을 판정한다.

| 확인 단계 | 현재 판정 |
| --- | --- |
| 서명과 형식 | 요청 크기를 먼저 제한한다. DSSE에서 실제로 서명한 payload 바이트를 검증하고, 검증한 바이트만 Statement로 해석한다. 허용한 판본의 `_type`·`predicateType`을 확인한다. |
| 배포물과 발행자 | 발행한 ZIP의 실제 SHA-256을 `subject[].digest.sha256`과 대조한다. 신뢰 저장소에 등록한 서명 주체와 `builder.id`를 함께 확인하고, 등록된 소스 저장소·빌드 유형·입력을 대조한다. 서명·다이제스트 일치만으로 SLSA 등급을 표시하지 않는다. [SLSA 검증 단계](https://slsa.dev/spec/v1.2/verifying-artifacts) |
| SBOM | 통제된 로컬 스키마로 `bomFormat`과 `specVersion`을 검증한다. 외부 URL과 스키마 참조는 읽지 않는다. 배포물과 SBOM의 연결이 검증된 경우에만 연결 상태를 표시한다. |
| 저장과 조회 | 릴리스·증거 종류·증거 원문의 SHA-256을 불변 키로 쓴다. 동일 바이트의 재요청은 기존 증거를 가리킨다. 패키지 읽기 인가를 먼저 적용한다. 패키지 검색 응답은 기존 계약을 유지한다. 릴리스 메타데이터에 `include=supply-chain`을 지정하면 발행 자격 종류, 출처 증명·SBOM 연결 여부와 기록된 정책 판정·시각을 요약한다. 증거 원문은 인가된 관리 API에서 조회한다. |

`TRUST-DOC-01`의 비교 항목은 원문 바이트 변경, ZIP 이름만 일치하는 증명, 승인되지 않은 빌더, 무관한 SBOM, 크기 초과, 외부 참조다. 결합 후보의 [격리 서버 실행과 조건부 건너뜀](https://github.com/object-so/swiftregistry-io/issues/602#issuecomment-7475986797)을 검증 근거로 사용한다.

### 저장·조회 구성

API 프로세스에 `RELEASE_PROVENANCE_TRUST_FILE`로 읽기 전용 신뢰 설정 파일의 절대 경로를 지정한다. JSON 배열에 `packageID`, 정규 `version`, Base64로 인코딩한 X9.63 공개키 `publicKey`, `builderID`, `buildType`, `sourceURI`, `sourceCommit`, JSON 객체 `externalParameters`를 기록한다. 패키지와 버전 조합은 중복될 수 없다. Compose에서는 구성 파일을 읽기 전용 `SIGNING_CA_DIR`에 두고 컨테이너 경로 `/run/signing-ca/<file>`를 지정한다. 설정 파일을 갱신한 뒤 API를 다시 시작한다. 빈 배열을 사용하면 기존 증명 조회를 유지하면서 새 등록을 중단한다.

조직 소유자는 관리 API의 `POST /api/orgs/{id}/packages/{scope}/{name}/releases/{version}/provenance`로 DSSE 원문을 제출한다. 검증 결과와 감사 기록은 같은 트랜잭션에 저장된다. 이미 저장된 바이트는 기존 영수증을 반환한다. 릴리스당 문서 상한은 16개다. 패키지 읽기 권한이 있는 조직 멤버는 같은 경로의 GET으로 저장된 증명과 연결된 SBOM의 해시·기록 시각을 조회할 수 있다. 조회 가능한 릴리스에 증명이 없으면 빈 배열을 반환하고, 제거되거나 격리된 릴리스는 목록에서 숨긴다. 증명의 `documentSHA256`을 경로에 붙이면 원문을 내려받을 수 있다. 동일한 목록에서 릴리스에 연결된 발행 시 정책 판정과 시각을 확인할 수 있다. 기존 릴리스에 연결된 판정이 없으면 확인 가능한 기록이 없는 상태로 표시한다. 현재 정책을 적용해 과거 릴리스의 결과를 다시 계산하지 않는다. 발행 때 확인한 자격 종류는 레지스트리 토큰, 서비스 계정 또는 신뢰 발행자로 구분해 기록한다. 자격의 ID·주체·토큰 원문은 응답에 넣지 않는다. 기존 릴리스에 기록이 없으면 발행 자격 종류는 미기록으로 표시한다.

SBOM 원문은 같은 릴리스의 증명 경로에 증명 SHA-256과 `/sbom`을 붙여 PUT한다. 증명의 서명된 `subject`에 `sbom.cdx.json` 한 건과 해당 JSON 원문 SHA-256이 있어야 한다. ZIP은 별도의 subject에서 확인한다. 최대 4 MiB·구성요소 10,000개를 검사하고 외부 참조는 열지 않는다. 성공하면 원본 바이트와 연결 감사 기록을 함께 저장한다. 같은 경로의 GET은 읽기 권한이 있는 멤버에게 원문을 반환한다. 연결하기 전에 고정한 CycloneDX 1.7 Draft 7 스키마와 SPDX·서명·암호화 정의를 로컬에서 검증한다. 온전한 JSON을 검사하되 배열의 총 비교 횟수를 제한한다. Draft 7의 선택적 문자열 `format`은 주석으로 취급한다. 링크 상태는 취약점·라이선스 정책 통과를 뜻하지 않는다.

### 발행 후보와 정책 판정

조직 소유자는 미발행 버전의 `release-candidates/{version}/evidence` 관리 API에 아카이브 SHA-256과 Base64로 인코딩한 DSSE·CycloneDX 원문을 제출할 수 있다. 두 원문의 서명·스키마·해시를 검증하고 패키지·버전·아카이브 다이제스트에 묶어 보관한다. 같은 문서의 재제출은 기존 만료 시각을 유지한다. 패키지당 임시 증거는 최대 16건이며, 후속 제출 시 24시간이 지난 행을 정리한다.

정책 판정기는 준비된 자료의 패키지·버전·ZIP·SBOM·출처가 모두 일치하는지 확인한다. 정상 조회 시각과 데이터 갱신 시각을 별도로 요구한다. 출처 장애·누락·불일치·오래된 자료·부분 검증을 따로 기록한다. 예외는 승인 시각과 만료를 확인하고 같은 자료의 지정된 결과 한 건에 적용한다. 구성요소에서 명시한 SPDX ID를 추출하며, 표현식이나 이름만 있으면 구성요소 라이선스 확인을 끝낸 것으로 표시하지 않는다. 동기 발행과 큐 작업은 릴리스를 생성하기 직전에 동일한 판정을 사용한다. 강제 모드에서 증거가 미완료면 409, 확인된 위반이면 403을 반환한다. 경고 모드는 감사 기록을 남기고 발행한다. 허용된 후보의 증명과 SBOM은 릴리스와 같은 트랜잭션에서 원문 그대로 보관한다. 조직 소유자는 `/api/orgs/{id}/packages/{scope}/{name}/supply-chain-policy`에 PUT으로 모드·증거 최대 수명(초)·OSV 위반 여부·금지 SPDX ID를 설정하고 DELETE로 제거한다. 패키지 읽기 권한이 있는 조직 멤버의 GET은 현재 정책이나 null을 반환한다. 플랫폼 최고관리자는 후보 ID로 보고서 버전을 확인하고, 패스키 재인증으로 해당 후보·보고서·출처·위반 ID에 대한 만료형 예외를 승인 또는 철회할 수 있다. 승인과 철회에 사유가 필요하며 감사 기록을 남긴다. 후보 증거를 정리한 뒤에도 승인 대상과 보고서 버전을 감사 ID로 확인할 수 있다. 승인 전에 보고서가 바뀌면 재검토한다. 후보 증거보다 오래 지속되는 예외는 만들 수 없다. 워커는 임시 저장된 후보의 SBOM을 읽어 직접 기재된 SPDX ID와 작성 시각을 보고서에 남긴다. 메타데이터의 루트와 완전하다는 구성 선언이 없거나 일부 라이선스를 해석하지 못하면 부분 검증으로 남긴다. 공개 패키지에서 조직 소유자가 `allowExternalOSV`를 켜고 워커의 `SUPPLY_CHAIN_OSV_SCAN_ENABLED=true`를 설정했을 때만 버전이 있는 종속성 PURL을 OSV에 보낸다. `REGISTRY_NO_OUTBOUND`가 적용되면 호출하지 않는다.

OSV 응답에서 확인한 취약점 ID와 조회 시각을 기록한다. 응답은 데이터베이스 전체의 갱신 시각을 제공하지 않으므로 조회 시각을 대신 쓰지 않는다. 강제 모드에서는 확인된 위반을 거부하고, 알려진 위반이 없어도 데이터 신선도가 확인되기 전에는 보류한다. [OSV querybatch 계약](https://google.github.io/osv.dev/post-v1-querybatch/)

### 오프라인 스캔 데이터

운영자가 승인한 스캐너의 오프라인 내보내기는 비공개 후보에도 사용할 수 있다. 스캐너가 실제 검사한 각 버전의 PURL을 키로, 확인한 권고 ID 배열을 값으로 정규화한다. 검사 완료를 확인한 PURL에만 빈 배열을 기록한다. 미지원·누락 버전은 맵에서 제외한다. [OSV-Scanner 오프라인 모드](https://google.github.io/osv-scanner/usage/offline-mode/)

`python3 scripts/seal-osv-candidate-snapshot.py --results <results.json> --database <exact-export> --data-updated-at <UTC-generation> --expires-at <UTC-expiry> --key <P256-PEM> --output <snapshot.json>`으로 데이터베이스 해시, 데이터 갱신·만료 시각과 결과를 서명한다. 내보내기의 신뢰할 수 있는 생성 시각을 사용한다. 현재 조회 시각을 생성 시각으로 쓰지 않는다. PEM 개인키는 워커에 전달하지 않는다. 승인된 키의 X9.63 비압축 공개키를 Base64로 저장한 파일만 전달한다.

동일 생태계의 내보내기 한 건으로 실행한 `osv-scanner scan --offline --all-packages --format json`의 JSON은 서명 도구의 `--osv-json <scan.json> --ecosystem <name>`으로 바로 읽을 수 있다. 예를 들어 PyPI는 `--ecosystem PyPI`를 지정한다. 다른 생태계나 PURL이 없는 행은 거부된다. 같은 PURL의 결과가 여러 소스에 있으면 취약점 ID를 합친다. 스캔에 없던 PURL을 빈 결과로 채우지 않는다.

공식 데이터로 검증할 때는 공개 픽스처 `Jinja2==2.11.2`와 `itsdangerous==2.2.0`을 네트워크 없이 검사한다. 내보내기 세대의 갱신 시각과 정확한 데이터 파일 해시를 사용해 결과를 봉인한다. 전용 loopback PostgreSQL 데이터베이스 이름은 `swiftregistry_test_offline_live_`로 시작해야 한다. `RUN_DB_INTEGRATION_TESTS=1`, `RUN_CANDIDATE_OSV_OFFLINE_LIVE_TESTS=1`, `CANDIDATE_OSV_LIVE_SNAPSHOT`, `CANDIDATE_OSV_LIVE_PUBLIC_KEY` 및 `CANDIDATE_OSV_LIVE_DATABASE_SHA256`을 지정하고 `CandidateSupplyChainOfflineLiveTests`를 실행한다.

`SUPPLY_CHAIN_SNAPSHOT_DIR`에 서명 봉투와 공개키를 두고 워커 계정이 읽을 수 있게 설정한다. Compose는 이 디렉터리를 `/run/supply-chain`에 읽기 전용으로 마운트한다. `SUPPLY_CHAIN_OSV_SNAPSHOT_FILE` 및 `SUPPLY_CHAIN_OSV_SNAPSHOT_PUBLIC_KEY_FILE`에는 컨테이너 안의 두 경로를 지정한다. 워커는 한 봉투를 원자적으로 읽고, 검증에 실패하면 해당 후보를 외부 OSV로 전송하지 않는다. 발행 커밋에서 공유한 데이터베이스 해시를 감사 기록에 남기며, 만료된 자료나 누락 버전은 강제 모드를 통과하지 않는다.

### 공급망 알림

경고·보류·거부 판정은 `supply_chain.policy_alert` 이벤트를 기록한다. 조직 소유자가 직접 켠 이메일과 이 이벤트를 등록한 조직 웹훅에 전송한다. 이메일 발송 직전에 현재 소유자 권한을 확인한다. 알림에는 판정과 출처별 확인 불가 유형 및 위반 수만 담는다. 동일한 패키지·버전·ZIP에서 같은 판정이 반복되면 알림은 중복 전송하지 않는다. 발행 시점의 판정 근거는 해당 조직의 감사 기록에서 확인한다.

## 검증과 운영 연결

| 검증 ID | 기대 결과 |
| --- | --- |
| TRUST-OIDC-01 | 적용 가능한 제공자의 신뢰된 실제 워크플로만 자격을 교환한다. 저장소·환경·리비전 불일치, 만료, 권한 회수는 거부한다. |
| TRUST-OIDC-02 | 같은 제공자 증명의 동시 교환은 한 번만 커밋한다. JWKS 회전이나 일시 실패는 안전한 재시도 조건으로 구분한다. |
| TRUST-DOC-01 | 다이제스트 불일치, 스키마 오류, 크기 초과를 거부한다. 검증 후 증거 저장과 감사가 실패하면 성공으로 표시하지 않는다. |
| TRUST-POLICY-01 | 동일 fixture에서 관측·경고·거부, 예외 만료, 스캐너 지연과 갱신을 각각 확인한다. |
| TRUST-NATIVE-01 | #599의 실제 SwiftPM 기준 실행을 확보한 뒤 같은 패키지와 다른 릴리스 버전으로 정책 적용을 확인한다. 만료 또는 회수 자격, 한도 초과, 잘못된 서명, 중단 다운로드, 레지스트리 장애를 빈 캐시와 기존 캐시에서 나눠 검증한다. |

증거에는 실행 커밋과 날짜, 도구 버전, 스캐너 DB 갱신 시각, 정책 버전, 최종 상태를 남긴다. 제공자·도구가 바뀌거나 스캐너 데이터가 만료되면 재검증한다. 보류가 지속되면 운영 담당자는 사건 ID와 작업 ID를 묶어 보안 담당자에게 전달한다. 웹·CLI·MCP의 목표는 발행 승인, CMS 검증, 출처 검증, SBOM 제공 및 정책 평가를 각각 표시하는 것이다. 현재 관리 API의 출처 증명과 SBOM 원문 조회에는 패키지 읽기 권한과 증명 해시가 필요하다. MCP의 `package-info`는 버전과 `includeSupplyChain: true`를 함께 지정하면 레지스트리 메타데이터의 공급망 요약을 조회한다. 응답에는 출처 및 SBOM 연결 여부, 기록된 발행 시점의 정책 판정과 OSV 검사 범위가 들어간다. 검사 범위 요건 충족은 해당 시점의 자료 범위를 뜻한다. 권고 ID·원문은 패키지 요약에 싣지 않는다. 레지스트리가 요약을 반환하지 않으면 MCP는 확인할 수 없는 상태로 표시한다. CLI에서는 `swiftregistry signing evidence scope.name 1.2.3 --json`으로 같은 요약을 조회한다. HTTPS 레지스트리는 `--registry-url`이나 `REGISTRY_BASE_URL`로 지정하고, 비공개 릴리스에는 `SWIFTREGISTRY_TOKEN`으로 읽기 자격을 제공한다. CLI는 리다이렉트를 따르지 않으며 CMS 서명 기록의 존재와 공급망 판정을 따로 반환한다. [증명 조회](../../server/Sources/RegistryAPI/Signing/ReleaseProvenanceStore.swift), [CLI 서명 진단](../../server/Sources/RegistryCLI/Commands/SigningCommands.swift), [MCP 패키지 조회](../../mcp/src/tools/api.ts)
