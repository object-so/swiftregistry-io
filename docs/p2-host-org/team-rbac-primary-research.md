# #586 Team·RBAC·서비스 계정 1차 자료 조사

확인일: 2026-11-11. 범위: 외부 공식 문서·명세. 저장소 구현과 현재 권한은 별도 코드 감사 대상이다. 아래 **제안**은 Swift Registry의 설계 선택이며 외부 서비스의 의무 규칙을 뜻하지 않는다.

## 공식 자료 비교

| 대상 | 공식 자료에서 확인한 사실 | #586에 적용할 때의 경계 |
| --- | --- | --- |
| npm 조직 역할 | owner는 구성원·결제, admin은 팀 구성원·패키지 접근, member는 조직 scope의 생성·게시 역할이다. 마지막 owner는 제거할 수 없다. [조직 역할](https://docs.npmjs.com/organization-roles-and-permissions/) | 같은 이름이어도 기존 Swift Registry 역할 의미를 이 표로 교체하지 않는다. 마지막 owner 보호는 참고 가능한 명시적 선례다. |
| npm 패키지 권한 | 팀에 read-only 또는 read-write를 부여·회수한다. private 조직 패키지는 접근을 부여받은 팀 구성원이 읽고, read-write 팀 구성원이 게시한다. [팀 접근 관리](https://docs.npmjs.com/managing-team-access-to-organization-packages/), [접근 행렬](https://docs.npmjs.com/package-scope-access-level-and-visibility/) | 확인한 문서는 여러 팀 간 deny 우선순위나 사용자별 차단 규칙을 명시하지 않는다. |
| npm 기본 팀 | 자동 생성 developers 팀은 새 조직 패키지에 기본 read-write 접근을 갖고, 새 조직 구성원도 자동 가입한다. owner/admin이 패키지 접근을 제거할 수 있다. [developers 팀](https://docs.npmjs.com/about-developers-team/) | 이 기본값을 이식하면 기존 사용자 권한을 넓힐 수 있다. 마이그레이션의 기본 팀 자동 grant 근거로 쓰지 않는다. |
| npm granular token | 사용자 권한을 초과하지 못하며, 사용자의 조직·패키지 접근 회수는 토큰에도 적용된다. 조직 관리 접근과 패키지 게시 접근은 별도다. [토큰 모델](https://docs.npmjs.com/about-access-tokens/) | 조직 소유 서비스 계정의 수명주기를 보장하는 모델은 아니다. 기존 token scope cap 보존의 선례다. |
| npm 토큰 설정 | 패키지·scope와 조직 접근을 선택하고 만료를 설정한다. 전체 secret은 생성 직후에만 볼 수 있다. [생성·조회](https://docs.npmjs.com/creating-and-viewing-access-tokens/) | 문서에서 최소 만료는 1일 이후로 확인했지만 모든 종류의 최대 수명은 확정하지 않았다. 특정 최대 일수를 npm 규칙으로 인용하지 않는다. |
| GitHub Packages | granular 패키지 권한은 연결 repository와 별도로 관리할 수 있다. repository-scoped 패키지는 repository 권한·visibility를 상속한다. 연결 패키지는 기본 상속을 해제해야 granular 설정을 사용한다. [Packages 권한](https://docs.github.com/en/packages/learn-github-packages/about-permissions-for-github-packages) | 패키지 권한과 repository 상속은 서로 다른 모델이다. #586에서 암묵적인 repository·팀 계층 상속을 새로 만들 근거가 아니다. |
| GitHub Packages owner | 조직 owner는 조직 패키지 admin 권한을 갖는다. read/write/admin은 다운로드·게시·삭제/권한 관리 범위를 구별한다. [Packages 권한](https://docs.github.com/en/packages/learn-github-packages/about-permissions-for-github-packages) | GitHub의 명시적 owner 예외다. Swift Registry owner 예외의 존재·범위는 기존 계약과 제품 결정으로 정해야 한다. |
| GitHub machine user | machine user는 자동화에 사용하는 personal account이며 PAT/OAuth token을 사용한다. GitHub App bot과 다르다. [계정 구분](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/differences-between-github-apps-and-oauth-apps) | 조직 리소스라는 이유만으로 machine user credential이 조직 소유가 되지는 않는다. |
| GitHub App | 설치한 사람이 조직을 떠나도 App 설치는 유지된다. installation token은 설치 허용 repository·권한보다 넓게 발급할 수 없고 1시간 후 만료한다. [App 선택](https://docs.github.com/en/apps/creating-github-apps/about-creating-github-apps/deciding-when-to-build-a-github-app), [설치 토큰 발급](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-an-installation-access-token-for-a-github-app) | 독립 자동화 주체·발급 범위 제한의 선례다. Packages 문서의 PAT classic·GITHUB_TOKEN 인증 설명을 App token 지원으로 확대 해석하지 않는다. [Packages 인증](https://docs.github.com/en/packages/learn-github-packages/about-permissions-for-github-packages#about-scopes-and-permissions-for-package-registries) |
| SwiftPM SE-0378 | login 검증과 credential 저장, HTTPS, Basic 및 Bearer Authorization을 정의한다. [SE-0378](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0378-package-registry-auth.md) | 조직·팀·owner/admin/member·서비스 계정 grant 조합은 이 명세가 정의하지 않는다. 인증 프로토콜 호환성이 SaaS 인가 계약의 근거를 대신하지 않는다. |

npm 토큰 문서에는 2026년 8월부터 bypass-2FA 토큰의 계정·조직 관리 작업 제한과 2027년 1월 direct publish 변경 예고가 있다. 현재 규칙과 미래 예고를 구별해야 하며 #586의 자체 토큰 정책으로 복사하지 않는다. [npm 토큰 변경 설명](https://docs.npmjs.com/about-access-tokens/)

## 인가·감사 불변식

OWASP는 최소 권한, 기본 거부, **모든 요청에서** 인가 확인, 추측 가능한 ID에 의존하지 않는 객체 접근 통제, 서버 측 검사와 인가 테스트를 권고한다. 이는 보안 지침이며 특정 역할명이나 여러 팀 권한의 정확한 결합식을 강제하지 않는다. 특히 **기본 거부는 명시적 deny grant 모델이나 deny-overrides 알고리즘과 같은 뜻이 아니다**. [OWASP Authorization](https://cheatsheetseries.owasp.org/cheatsheets/Authorization_Cheat_Sheet.html)

#586에 대한 제안 불변식:

- 매 요청에서 `현재 주체 상태 ∩ 현재 조직 관계 ∩ 현재 자원 권한 ∩ credential scope/자원 제한`을 확인한다. 토큰 발급 시점의 role·team snapshot만으로 허용하지 않는다.
- path/body의 organization·team·package·service-account ID를 동일 조직에 묶어서 확인한다. 잘못된 외부 조직 ID를 소유 조직으로 보정하거나 global lookup 후 역할만 확인하지 않는다.
- 조직 관리 권한과 package read/publish/delete/grant 권한은 별도로 판단한다. platform operator는 tenant owner의 별칭이 아니다. 기존 operator 경계와 owner/admin/member 의미·token scope cap을 보존한다.
- 관계 삭제·비활성화는 이후 요청의 인가 근거에서 즉시 제외한다. 진행 중 요청·비동기 job·다운로드 URL의 회수 시점은 별도 계약으로 정한다.
- 마이그레이션은 모든 기존 주체·자원·행동에 대해 `이후 허용 ⊆ 이전 허용`을 만족시킨다. 빈 grant를 전체 허용으로 해석하거나 기본 팀에 일괄 write를 부여하지 않는다.

OWASP 로깅은 사람·기계 주체를 포함한 시각·주체·대상·행동·결과를 남기고 access token·password 등 secret을 직접 기록하지 않도록 권고한다. **제안:** actor type/ID, organization ID, credential ID, 발급자 ID, 대상 ID, 변경 전후 권한, 결과·사유·request ID를 구별해 보존한다. 서비스 계정 실행을 발급자의 현재 사용자 행동으로 오인하지 않도록 한다. [OWASP Logging](https://cheatsheetseries.owasp.org/cheatsheets/Logging_Cheat_Sheet.html#event-attributes), [비밀정보 제외](https://cheatsheetseries.owasp.org/cheatsheets/Logging_Cheat_Sheet.html#data-to-exclude)

## 제품 결정 선택지와 권고안

| 결정 | 선택지·비용 | #586 제안 |
| --- | --- | --- |
| 여러 팀 grant | allow 합집합은 설명이 쉽지만 다른 팀 경로가 남으면 회수가 아니다. allow+explicit deny는 차단을 표현하지만 충돌·운영 설명 비용이 크다. | 새 explicit deny는 넣지 않고 allow 합집합을 사용한다. 남은 허용 경로를 표시한다. 단, 기존 명시적 deny가 있다면 이를 제거하거나 무력화하지 않는다. |
| 상속 | 조직 기본 권한·중첩 팀·repository 상속은 운영이 편하지만 예상 밖 확대 경로가 생긴다. | 기존 조직 role 의미만 유지하고 새 팀 계층·repository 상속은 만들지 않는다. 권한의 출처를 구별한다. |
| owner 예외 | 모든 패키지 우회는 복구가 쉽지만 최소 권한을 약화한다. grant-only는 더 제한적이나 복구 절차가 필요하다. | 코드 감사로 확인한 기존 owner 권한을 보존한다. 새 owner 우회는 이 조사만으로 추가하지 않는다. 어떤 owner 예외도 credential scope cap·조직 경계를 우회하지 못한다. |
| 마지막 owner | count-then-update는 동시 요청에 취약하다. 직렬화된 변경은 복구 주체를 보존한다. | 활성 인간 owner 최소 1명을 같은 트랜잭션에서 보호한다. 제거·탈퇴·강등·사용자 삭제 모두 포함한다. 서비스 계정은 owner 수를 채우지 않는다. npm의 마지막 owner 보호는 선례이며 인간 한정·동시성 방식은 자체 제안이다. |
| 서비스 계정 소유 | 개인 종속은 퇴사 시 중단된다. 조직 소유는 연속성이 좋지만 탈취 credential을 별도 회수해야 한다. | 영구 `organizationID`를 둔 독립 주체로 관리한다. 발급자는 감사 메타데이터이며 소유자가 아니다. 발급자 퇴사만으로 계정 소유권을 바꾸거나 권한을 늘리지 않는다. |
| credential 상한 | 넓은 단일 토큰은 편하지만 피해 범위가 크다. package/action 제한은 관리량이 늘어난다. | 발급자의 허용 범위·서비스 계정 grant·요청 scope의 교집합만 발급한다. 이후에도 현재 서비스 계정 grant와 token cap을 교차 검사한다. 서비스 계정 credential로 자기 grant·다른 credential을 확대하지 못한다. |
| 수명·회전 | 무기한은 운영이 쉽지만 노출 기간이 길다. 짧은 수명은 자동화가 필요하다. | 새 credential에 필수 만료와 서버 측 최대 수명을 둔다. 후보는 기본 30일/최대 90일이며 제품 선택이다. 기존 token 수명을 조용히 연장하지 않는다. |
| 회전 중첩 | 즉시 교체는 중단 위험, 무제한 중첩은 오래된 secret 잔존 위험이 있다. | 최대 2개 credential, 구 credential에 `min(기존 만료, 회전 시각+24시간)`을 적용하는 안을 제안한다. 24시간·개수는 외부 의무가 아니다. 침해 시에는 중첩 없이 즉시 폐기한다. |
| 삭제·회수 | hard delete만 하면 감사 주체를 잃는다. 무효화와 감사 참조 보존은 상태 관리가 필요하다. | 서비스 계정 비활성화·삭제와 조직 삭제는 credential을 함께 무효화한다. 감사에 secret 없이 과거 actor 식별을 보존한다. 팀 삭제는 해당 grant만 제거하고 다른 유효 경로는 재평가한다. |

GitHub는 불필요한 토큰 회수와 침해 시 즉시 폐기, 새 key/secret 적용 후 구 key/secret 삭제를 권고한다. 이 근거가 위의 24시간 중첩이나 credential 2개 제한을 요구하는 것은 아니다. [GitHub App 보안 지침](https://docs.github.com/en/apps/creating-github-apps/about-creating-github-apps/best-practices-for-creating-a-github-app)

## 수용 전에 고정할 경계 사례

| 입력·상태 | 제안 기대 결과 |
| --- | --- |
| 같은 사람이 A팀 read, B팀 write; B팀 탈퇴 | A팀 read만 남는다. 토큰에 write scope가 남아 있어도 write를 허용하지 않는다. |
| read 팀 grant 삭제, 다른 write 팀 유지 | write 경로가 유효하면 계속 허용한다. grant 한 개 회수를 전체 차단으로 설명하지 않는다. |
| owner가 read-only token으로 publish | role 예외와 관계없이 token cap으로 거부한다. |
| org A 관리자가 org B team/package/credential ID를 path·body에 혼합 | 동일 조직 관계 검증으로 거부한다. 목록·상세·변경·삭제·회전 모두 검사한다. |
| 마지막 owner 2명이 동시에 탈퇴·강등 | 둘 다 성공해 owner가 0명이 되는 상태를 허용하지 않는다. |
| 서비스 계정 발급자 퇴사 | 조직 소유 계정은 유지하되 새 관리 작업은 현재 권한으로 판단한다. 발급자가 보유했을 수 있는 secret은 별도 보안 절차로 회수·회전한다. |
| 회전 중 구 token 수동 폐기, 계정 정지 또는 조직 삭제 | 중첩 종료 전이어도 다음 인증·인가에서 거부한다. rotation endpoint가 범위·만료를 확대하지 않는다. |
| org 탈퇴 후 같은 ID로 재가입 | 과거 팀 관계·package grant·토큰 권한이 자동 부활하지 않는다. |
| 팀·패키지 삭제 후 같은 표시 이름으로 재생성 | 과거 grant가 이름 일치만으로 재연결되지 않는다. |
| 발급과 동시에 grant 회수, 인가 후 비동기 실행 | 발급·변경의 원자성과 job 실행 시 재인가 기준을 명시하고 경쟁 상태를 테스트한다. |

## SwiftPM credential 선택 단위와 조직 소유 계정

**프로토콜·설정 사실:** SE-0378은 Basic/Bearer 인증과 login URL을 정의하지만 조직별 credential 선택을 정의하지 않는다. scope별 registry URL 매핑은 가능하나 credential 매핑과는 별개다. 현재 공식 사용 문서는 registry 요청에 저장된 credential을 자동 적용한다고 설명한다. [SE-0378](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0378-package-registry-auth.md), [SwiftPM 사용법](https://github.com/swiftlang/swift-package-manager/blob/main/Documentation/PackageRegistry/PackageRegistryUsage.md#registry-to-scope-mappings)

**현재 upstream `main` 소스의 조회 단위:** authentication 설정 키는 소문자 host와 명시적 port이며 URL path·package scope를 포함하지 않는다. Keychain provider는 protocol·host·명시적 port로 조회하고 path·조직을 조건에 넣지 않는다. 여러 결과가 있으면 가장 최근 수정 항목을 선택하며, 저장된 account 이름으로 package scope별 토큰을 고르는 동작은 없다. 파일 netrc provider는 소문자 host만 사용한다(port·path 제외). 따라서 Keychain과 netrc의 조회 단위가 같다고 가정하면 안 된다. [RegistryConfiguration.swift](https://github.com/swiftlang/swift-package-manager/blob/main/Sources/PackageRegistry/RegistryConfiguration.swift), [AuthorizationProvider.swift](https://github.com/swiftlang/swift-package-manager/blob/main/Sources/Basics/AuthorizationProvider.swift)

**#586 설계 영향(소스에서 도출한 판단):** 여러 조직 scope를 같은 registry base URL에 매핑해도 위 기본 provider가 조직마다 다른 서비스 계정 토큰을 자동 선택하지는 않는다. 같은 host의 path만 나누는 방식도 위 조회 키를 분리하지 못한다. `main` 문서의 `SWIFTPM_REGISTRY_TOKEN` 역시 조직별 선택기가 아닌 공통 토큰이며, 이 기능이 모든 배포된 Swift/Xcode 버전에 있다는 뜻은 아니다. [공식 credential 사용법](https://github.com/swiftlang/swift-package-manager/blob/main/Documentation/PackageRegistry/PackageRegistryUsage.md#registry-authentication), [provider 소스](https://github.com/swiftlang/swift-package-manager/blob/main/Sources/Basics/AuthorizationProvider.swift)

**제안·미검증 경계:** 한 의존성 그래프에 여러 조직의 private 패키지가 필요하다는 이유로 조직 소유 서비스 계정의 권한을 다른 조직까지 넓히지 않는다. 해당 사용 사례는 지원 클라이언트 버전·credential 선택 경로를 별도로 설계하고 검증할 과제로 남긴다. 별도 host 등 주소 분리도 제품·배포 결정과 클라이언트 검증 없이 해결책으로 확정하지 않는다. 위 내용은 공식 문서와 upstream 소스의 정적 확인이며 로컬 Keychain·netrc·SwiftPM 실행 결과가 아니다.

## 미검증·후속 경계

- 이 문서는 공식 문서의 현재 설명을 조사한 결과다. npm/GitHub 계정 생성·API 실험·실제 회수 지연 측정은 하지 않았다.
- Swift Registry의 기존 role 행렬, scope·패키지 모델, DB 제약, 모든 endpoint·job·캐시의 회수 동작은 부모 작업의 코드 감사에서 확인해야 한다. 구현 완료나 테스트 통과를 주장하지 않는다.
- 공개 패키지 익명 읽기와 private 패키지 인가, metadata/archive 경로 및 이미 발급된 서명 URL의 유효기간은 별도 정책을 명시해야 한다.
- 조사한 공식 자료는 #586의 팀 합집합·owner 예외 범위·기존 권한 보존 migration·서비스 계정 수명 수치·중첩 시간·감사 보존 기간을 결정하지 않는다. 해당 값은 명세에서 확정하고 거부·동시성 테스트로 검증해야 한다.
