# 패키지 레지스트리 기능 비교

[#601](https://github.com/object-so/swiftregistry-io/issues/601)의 판단 근거다. 2026-11-30 공식 문서와 v0.18.2 `2902b0751f281eaa3ecb6ab6651a068f35bf3153`의 코드 및 검증 기록을 대조했다. 비교 대상 중 GitHub Packages와 GitHub Enterprise Cloud의 기능은 각각의 제품 범위를 적용했다.

| 기능 | 비교 서비스의 제약 | Swift Registry의 대응과 결정 |
| --- | --- | --- |
| 조직과 Team ACL | npm 조직은 팀별 패키지 읽기 또는 읽기·쓰기 권한을 부여한다. [npm 팀 접근](https://docs.npmjs.com/managing-team-access-to-organization-packages/) | 기존 조직 멤버십, Team, PackageGrant를 유지한다. 조직 경계를 건너는 권한과 회수 후 접근은 #586에서 검증한다. |
| 세분 토큰과 자동화 | npm 토큰은 지정한 패키지나 조직으로 범위를 좁힐 수 있다. 지원되는 CI에서는 신뢰 발행자를 구성할 수 있다. [npm 토큰](https://docs.npmjs.com/about-access-tokens/) · [신뢰 발행](https://docs.npmjs.com/trusted-publishers/) | 기존 서비스 계정, 현재 grant, 자격 증명의 상한을 재사용한다. 사람과 자동화의 자격을 분리한다. OIDC 신뢰 발행과 출처 증명은 #602에서 검토한다. |
| 릴리스 채널 | npm dist-tag는 패키지 버전의 별칭이며 태그를 이동할 수 있다. [npm dist-tag](https://docs.npmjs.com/cli/v11/commands/npm-dist-tag/) | SwiftPM 의존성은 레지스트리 ID와 버전 조건으로 해석한다. 채널이 필요해지면 관리 UI의 별칭으로 설계한다. 기존 SemVer, 발행된 바이트, pin과 native resolve는 유지한다. 고객 요구가 확보될 때까지 보류한다. |
| 사용 중단 안내와 yank | npm deprecate는 설치 시 경고를 제공한다. unpublish는 시간과 영향에 따른 조건이 있다. [npm deprecate](https://docs.npmjs.com/cli/v11/commands/npm-deprecate/) · [npm unpublish 정책](https://docs.npmjs.com/policies/unpublish/) | 현재 yank는 신규 해석에서 버전을 제외하고 버전 데이터를 보존한다. 설치 경고와 영구 삭제의 새 계약은 보류한다. 기존 잠금 파일과 캐시의 효과는 #599에서 확인한다. |
| 격리와 복원 | GitHub Packages에는 버전 삭제·복원 API가 있으며 복원에는 기간과 이름 조건이 있다. [GitHub 패키지 API](https://docs.github.com/en/rest/packages/packages) | Swift Registry는 릴리스를 보존하면서 신규 조회·다운로드를 차단한다. 패스키 재인증, 사유, 복원 감사는 #595, 운영 캐시와 복구 시 차단 유지는 #606에서 확인한다. |
| 사용량과 한도 | GitHub Packages는 패키지 스토리지와 데이터 전송 사용량을 청구 범위에 둔다. [GitHub Packages 청구](https://docs.github.com/en/billing/concepts/product-billing/github-packages) | 조직별 사용량과 청구를 유지한다. 조회 수치와 실제 강제 한도, 경보·복구는 서로 다른 계약이다. #585와 #606에 연결한다. |
| SSO와 SCIM | GitHub Enterprise Cloud의 조직 SCIM은 지원되는 SAML SSO 구성과 IdP에 의존한다. [GitHub SCIM](https://docs.github.com/en/enterprise-cloud%40latest/organizations/managing-saml-single-sign-on-for-your-organization/about-scim-for-organizations) | 현재 조직 SSO와 긴급 로그인 기준을 유지한다. SCIM 프로비저닝·회수의 동등 지원은 확인되지 않았다. 고객 요구와 계정 회수 책임이 확정될 때까지 보류한다. [긴급 로그인 #590](https://github.com/object-so/swiftregistry-io/issues/590) · [Enterprise 배포 #125](https://github.com/object-so/swiftregistry-io/issues/125) |
| 감사와 복구 | GitHub Packages의 역할과 삭제 복원은 서비스별 관리 권한을 따른다. [GitHub 패키지 권한](https://docs.github.com/en/packages/learn-github-packages/about-permissions-for-github-packages) | 조직 변경 감사와 운영자 감사 권한을 구분한다. 보존·폐기 정책 결정까지 운영자 감사의 자동 폐기를 보류한다. 감사 조회와 내보내기는 [#595](https://github.com/object-so/swiftregistry-io/issues/595), 데이터 복구는 [#124](https://github.com/object-so/swiftregistry-io/issues/124)와 [#606](https://github.com/object-so/swiftregistry-io/issues/606)의 격리 복원 증거로 판정한다. |

기존 권한 기능의 소스는 `TeamController.swift`, `ServiceAccountController.swift`, `PackageAuthorization.swift`에 있고, 검증은 `TeamAccessDBTests`와 `PackageAccessDBTests`에서 확인한다. yank는 `FluentReleaseLifecycleStore.swift`, 운영자 격리·감사는 `OperatorActionController.swift`와 `OperatorAuditController.swift`에서 처리한다. 운영 적용은 [운영 런북](../operations/runbook.md)과 각 이슈의 결과로 판정한다.

이 비교에서는 신규 제품 기능을 채택하지 않았다. 기존 권한과 격리는 연결 이슈의 테스트와 운영 절차를 따른다. 채널이나 SCIM을 채택할 때는 API와 타입, 역할·감사, 마이그레이션, CLI·MCP 노출, 회수 실패와 native resolve 회귀 기준을 후속 이슈에 작성한다.
