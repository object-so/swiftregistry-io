# Swift Package Registry 규격 원장

2026-11-30에 조회했다. 제품 기준은 v0.18.2 커밋 `2902b0751f281eaa3ecb6ab6651a068f35bf3153`이다. 제안서의 상태 표기는 아래 고정 커밋을 따르며, 설치된 도구에서 실행할 수 있는지는 별도로 기록한다.

| 제안 | 원문 상태 | 적용 책임 |
| --- | --- | --- |
| [SE-0292](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0292-package-registry-service.md) | Implemented (Swift 5.7) | 서버 읽기·호출 규약 |
| [SE-0321](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0321-package-registry-publish.md) | Implemented (Swift 5.6) | 서버 선택 발행 엔드포인트 |
| [SE-0378](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0378-package-registry-auth.md) | Implemented (Swift 5.8) | 서버 인증과 SwiftPM 자격 저장 |
| [SE-0391](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0391-package-registry-publish.md) | Implemented (Swift 5.9) | 발행 CLI·서명과 서버 연동 |
| [SE-0536](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0536-registry-search.md) | Implemented (Swift 6.5) | 선택 검색 API와 SwiftPM 검색 CLI |
| [SE-0226](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0226-package-manager-target-based-dep-resolution.md) | Partially implemented (Swift 5.2) | SwiftPM 의존성 해석 |
| [SE-0291](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0291-package-collections.md) | Implemented (Swift 5.5) | SwiftPM 컬렉션 |
| [SE-0325](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0325-swiftpm-additional-plugin-apis.md) | Implemented (Swift 5.6) | SwiftPM 플러그인 API |
| [SE-0387](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0387-cross-compilation-destinations.md) | Implemented (Swift 6.1) | Swift SDK. 레지스트리 호스팅은 향후 방향 |
| [SE-0450](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0450-swiftpm-package-traits.md) | Implemented (Swift 6.1) | SwiftPM 특성 설정 |
| [SE-0500](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0500-package-manager-templates.md) | Accepted | SwiftPM 템플릿 |
| [SE-0534](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0534-swiftpm-exact-literal-version-matching.md) | Rejected | 서버 적용 제외. 거절 |
| [SE-0535](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0535-global-mirrors-configuration-cli.md) | Implemented (Swift 6.5) | SwiftPM 미러 CLI |
| [SE-0549](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0549-swiftpm-proxy-configuration.md) | Returned for revision | 서버 적용 제외. 수정 요청 |
| [SE-0219](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0219-package-manager-dependency-mirroring.md) | Implemented (Swift 5.0) | SwiftPM 미러 |
| [SE-0272](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0272-swiftpm-binary-dependencies.md) | Implemented (Swift 5.3) | SwiftPM 바이너리 대상 |
| [SE-0301](https://github.com/swiftlang/swift-evolution/blob/58a97fabc7233f58af6b8a1e8d3d5a25fb4f7060/proposals/0301-package-editing-commands.md) | Implemented (Swift 6.0) | SwiftPM 편집 명령 |

## 서버 규약의 첫 대조

| 제안 | 적용 조건과 코드 근거 | 실행 근거와 남은 검증 |
| --- | --- | --- |
| SE-0292 | 릴리스 목록, 메타데이터, manifest, ZIP, 식별자 API는 `PackageController.swift:28,80,175`, `ManifestController.swift:18`, `IdentifiersController.swift:31`에서 제공한다. | 416 응답과 메타데이터 URI 차이는 [#598](https://github.com/object-so/swiftregistry-io/issues/598). |
| SE-0321 | 발행을 제공하는 서버의 PUT 계약은 `PublishController.swift:23,53`에서 시작한다. | 응답과 상태 전이의 필수·권고 조항 및 실제 SwiftPM 발행은 [#599](https://github.com/object-so/swiftregistry-io/issues/599). |
| SE-0378 | `LoginController.swift:9,15`의 서버 로그인과 SwiftPM의 자격 증명 저장은 별도 구현이다. | Linux SwiftPM 6.1의 토큰 로그인과 비공개 resolve가 통과했다. 토큰 만료·회수와 캐시 조합은 추가 검증 대상이다. [#599](https://github.com/object-so/swiftregistry-io/issues/599) |
| SE-0391 | SwiftPM이 아카이브와 서명을 만들고, 발행 서버가 multipart 입력과 검증을 처리한다. | 기준 CI에서 `SwiftPMPublishLiveTests.testRealSwiftPMPublishesPrivatePackage`는 skip. 후속 Linux TLS 실행에서 서명 발행과 소비 빌드가 통과했다. 비동기 상태 조합별 증거는 [#599](https://github.com/object-so/swiftregistry-io/issues/599). |
| SE-0536 | 검색은 선택 기능이다. 검색을 제공하면 availability에 capability를 알린다. 결과 내 중복 배제와 결정적 페이지 순서는 필수이며, 후속 결과가 있을 때 pagination Link는 권고다. 구현 진입점은 `SearchController.swift:6,8`이다. | 서버 CI에서 페이지 순서, 중복과 가시성은 통과했다. pagination Link는 [#598](https://github.com/object-so/swiftregistry-io/issues/598), 웹 실API 연결은 [#600](https://github.com/object-so/swiftregistry-io/issues/600), 성능은 [#606](https://github.com/object-so/swiftregistry-io/issues/606). |

[SwiftPM 레지스트리 명세 고정본](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Documentation/PackageRegistry/Registry.md) · [v0.18.2 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/46305098773/job/141478615176)

## 주요 조항과 검증 근거

아래 시험 수는 v0.18.2 서버 CI 로그에서 해당 XCTest 클래스의 실제 결과를 집계했다. 클래스 통과 수는 각 조항의 완전한 준수를 뜻하지 않는다.

| 조항 | 강도와 적용 조건 | 구현과 실행 근거 |
| --- | --- | --- |
| SE-0292 §§3.1–3.3 | 레지스트리 클라이언트·서버에는 HTTPS가 필수다. 오류는 problem details로 응답해야 한다. 제공 범위에 따라 접근 인증을 요구할 수 있다. | [실제 HTTPS 발행·소비](https://github.com/object-so/swiftregistry-io/issues/599#issuecomment-7374447022), [Range 오류와 운영 표본](https://github.com/object-so/swiftregistry-io/issues/598#issuecomment-7368237781), [TLS 운영 스모크](https://github.com/object-so/swiftregistry-io/issues/1#issuecomment-7368170840). |
| SE-0292 §§4.1–4.3 | 릴리스 버전 순서와 응답 상태는 권고다. 적용되는 대체 manifest 링크는 필수다. | `PackageController.swift:28,80`, `ManifestController.swift:18,64`. `ManifestRouteTests` 8건 통과. |
| SE-0292 §§4.4–4.5 | ZIP 응답의 길이와 서명된 릴리스의 서명 헤더, 식별자 응답 배열은 필수다. 다운로드한 아카이브의 무결성과 서명 검사는 클라이언트 책임이다. | `PackageController.swift:175`, `IdentifiersController.swift:31`. `SourceArchiveRouteTests` 14건 통과. 범위 오류 계약은 #598에 남아 있다. |
| SE-0321 §§4.6, 4.6.3 | 발행 지원은 선택이다. 동기 성공은 201, 비동기 접수는 202와 Location이 필수다. Retry-After는 권고다. 발행된 릴리스 콘텐츠는 불변이다. | `PublishController.swift:53,118`. `PublishRouteTests` 17건 통과. 실제 SwiftPM 비동기 발행은 #599에 남아 있다. |
| SE-0378 | SwiftPM은 기본 POST /login으로 자격을 검증하며 경로를 지정할 수 있다. 서버는 Basic과 Bearer를 처리한다. Keychain·netrc의 선택과 저장·삭제는 SwiftPM 클라이언트가 담당한다. | `LoginController.swift:9,15,40`. `LoginRouteTests` 5건 통과. Linux SwiftPM 토큰 로그인과 private resolve의 후속 실행은 아래 #599 기록에 있다. |
| SE-0391 §§4.4.3, 4.6.1–4.6.2 | 소스 아카이브는 필수다. 메타데이터와 발행 서명은 선택이며, 제공한 메타데이터와 서명에는 각 형식 계약을 적용한다. | `PublishController.swift:53`, `PublishSignatureRouteTests` 18건 통과. `SwiftPMPublishLiveTests` 1건 skip. |
| SE-0536 Search Packages 및 Capability Advertisement | 검색은 선택이다. 지원할 때 결과에 중복을 허용하지 않으며 데이터가 같으면 페이지 크기와 offset에 관계없이 순서가 결정적이어야 한다. 후속 페이지 Link는 권고다. | `SearchController.swift:6,8`. `SearchRouteTests` 4건, `SearchDBTests` 7건 통과, 성능 1건 skip. Link 결정은 #598, 공개 웹 연동은 #600에 남아 있다. |

### SE-0292 수정안

[2021년 수정안](https://github.com/swiftlang/swift-evolution/pull/1410)은 저장소 이름을 통한 패키지 이전, Git 기반 아카이브, 표준 HTTP 리다이렉트, 도구 버전별 manifest 링크와 `.swiftpm/configuration` 경로를 명세에 반영했다. 클라이언트 아카이브와 서버 응답을 각각 검증했다.

- Apple Swift 6.4.2의 `archive-source`를 로컬 Git fixture에서 실행했다. `git archive`와 ZIP 항목 경로·내용이 일치했고 커밋 이후 수정, 추적하지 않는 파일, export-ignore 파일이 제외됐다.
- X64 서버 시험에서 식별자 조회, 도구 버전별 manifest의 `filename`·`swift-tools-version`을 확인했다. 자체 CLI의 SwiftPM 및 Xcode 설정 경로는 별도 CLI 시험에 있다.
- [현행 서비스 명세 §4](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Documentation/PackageRegistry/Registry.md#4-endpoints)는 `OPTIONS *` 요청과 서비스 문서 링크를 선택 사항으로 둔다. 운영에서 `OPTIONS *`는 HTTP 200을 반환했고 서비스 문서 링크는 관측되지 않았다. [검증 기록](https://github.com/object-so/swiftregistry-io/issues/597#issuecomment-7375573043)

### 발행 상태와 서명 시험

[v0.18.2 기준 원장의 시험과 별도로, 수정 후보 c96ff95의 Linux 서버 시험](https://github.com/object-so/swiftregistry-io/actions/runs/46432902090/job/141925689821)에서 아래 시험이 모두 실행되어 통과했다. 구현과 테스트 위치는 해당 후보를 기준으로 한다.

| 규격과 적용 조건 | 서버 동작과 시험 |
| --- | --- |
| SE-0321 · §4.6.3.1. 동기 성공의 201은 필수이며 릴리스 Location은 권고다. | `PublishController.swift:124`에서 성공 응답을 만들고 `PublishRouteTests.swift:146`에서 상태와 URL을 확인한다. |
| SE-0321 · §4.6.3.2. 비동기 접수의 202와 상태 Location은 필수이며 Retry-After는 권고다. | `PublishJobs.swift:82,97,152`의 접수·상태 응답을 `PublishE2ETests.swift:558`에서 확인한다. 대기 시 202와 Retry-After를, 완료 시 301과 릴리스 Location을 단언한다. |
| SE-0321 · §4.6. 기존 버전에 409 응답을 권고한다. | `PublishRouteTests.swift:240`에서 중복 버전 등록이 409를 돌려주는 것을 확인한다. |
| SE-0391 · §§4.4.3, 4.6.1–4.6.2. 발행자가 서명을 제공하면 아카이브와 메타데이터에 각각 해당 형식과 서명 검증을 적용한다. | `PublishController.swift:176,190`의 검증을 비동기 작업에도 적용한다. `PublishE2ETests.swift:399,543`에서 유효한 두 서명의 발행 성공 및 큐 등록 후 메타데이터 변경 거부를 확인한다. |

### Linux SwiftPM 6.1 서명 발행과 소비

2026-12-03 Linux x64에서 SwiftPM이 TLS로 비공개 패키지 `fixture.mypackage` 1.0.0을 발행했다. 격리된 Vapor 서버는 PostgreSQL에 CMS 서명을 저장했고 MinIO가 ZIP을 제공했다. 테스트는 저장된 체크섬 및 HTTP Digest를 ZIP 응답 바이트의 SHA-256과 대조했다. 이 바이트 대조는 Vapor 라우트 테스트 호출에서 수행했다.

별도 소비자는 외부 연결이 없는 Docker 내부 네트워크에서 같은 릴리스를 해석했다. 시험용 루트 인증서를 제거하자 미신뢰 서명자 오류가 발생했다. 루트를 복원한 뒤 `Package.resolved`의 registry 식별자와 버전이 일치했고 소비 프로그램이 라이브러리 반환값 42를 확인했다. [실행 결과](https://github.com/object-so/swiftregistry-io/issues/599#issuecomment-7356937597) · [검증 코드](https://github.com/object-so/swiftregistry-io/blob/abae9ce8c6e04eb5ba2256b162fd5e4519fe8d98/server/Tests/RegistryAPITests/SwiftPMPublishLiveTests.swift#L151)

이 실행은 테스트 1건, 실패 0건, 건너뜀 0건이다. 후속 [소비자 체크섬 시험](https://github.com/object-so/swiftregistry-io/blob/74dfecaa4959811048ffd6e461d6fe60bf4f6f14/server/Tests/RegistryAPITests/SwiftPMPublishLiveTests.swift)에서는 SwiftPM 6.1이 TLS로 받은 ZIP을 추출하기 전에 계산한 SHA-256을 PostgreSQL의 릴리스 체크섬과 대조했다. 서명 및 미서명 릴리스 각각 1건이 통과했다. 비동기 상태 조회 실패·시간 초과, 캐시 유무별 복구는 [#599](https://github.com/object-so/swiftregistry-io/issues/599)에서 추적한다.

### Linux ARM64의 호환성과 복구 시험

Swift 6.1.3, PostgreSQL 16, Vapor HTTPS와 MinIO를 사용해 `fixture.mypackage@1.0.0`의 서명·미서명 발행 및 소비를 각각 실행했다.

- ZIP의 `GET`은 한 바이트 범위에 206, 만족할 수 없는 범위에 416과 문제 상세를 반환했다. `HEAD`의 `Range`는 무시하고 200과 빈 본문을 반환한다. 검색 첫·중간 페이지의 링크는 쿼리를 보존했고 마지막 페이지에는 링크가 없었다. [#598 실행 기록](https://github.com/object-so/swiftregistry-io/issues/598#issuecomment-7368828805)
- 조직 저장 한도 초과는 비동기 접수 뒤 상태 URL에서 403으로 확인했다. `1.0.1`은 생성되지 않았고 기존 `1.0.0`은 유지됐다. 다운로드 중단 뒤 새 작업공간은 해석에 실패했다. 스트림 복구 뒤 같은 작업공간의 해석·빌드 및 ZIP 체크섬 대조가 통과했다. [#599 실행 기록](https://github.com/object-so/swiftregistry-io/issues/599#issuecomment-7374447022)
- 토큰 만료·회수 시 비공개 검색 결과와 신규 resolve를 차단했다. 이미 소스까지 해석한 작업공간은 잠금 버전으로 다시 빌드했다. [자격 시험](https://github.com/object-so/swiftregistry-io/issues/599#issuecomment-7368668163)

### 공통 패키지의 웹·MCP·CLI 확인

서명 후보 `ac2ecf7`의 격리 HTTPS에서 `fixture.mypackage@1.0.0`을 발행하고 같은 패키지를 Next.js 화면, 실제 MCP stdio `package-info`, 자체 CLI `mirror check`, SwiftPM 소비 빌드에 사용했다. 비공개 상태에서 익명 웹은 검색 결과를 숨겼고 직접 상세는 404였다. 조직 토큰을 가진 MCP는 버전·서명 표시·체크섬을 반환했다. 공개 전환 뒤 기존 토큰을 회수했고 새 설정과 캐시의 익명 소비 빌드가 통과했다. 웹 링크와 MCP가 같은 릴리스를 가리켰다.

레지스트리 응답의 `Vary: Authorization`과 자격을 제시한 응답의 `private, no-store`도 확인했다. 웹 검증 범위는 390px 한국어 SSR과 공개 전환이다. [검증과 자원 회수](https://github.com/object-so/swiftregistry-io/issues/600#issuecomment-7375219364)

후보 `7b29bcf`에서 서로 다른 두 조직의 세션과 익명 요청을 같은 Next.js 서버에 번갈아 보냈다. 직접 API 24건과 SSR 24건을 비공개, 토큰 회수 뒤 비공개 유지, 공개 전환 순서로 확인했다. 자격을 제시한 API 성공·거부 응답은 `private, no-store`였고 모든 API 시험 응답에 `Vary: Authorization`이 있었다. 공개 SSR 상세는 `no-store`였고 비공개 상태에서는 두 세션과 익명 모두 404를 받았다. 토큰 회수 직후 이전 토큰도 404를 받았다. 공개 전환 후 응답의 패키지 ID·버전·체크섬은 같은 릴리스와 일치했다. 시험 클라이언트가 루프백 IP를 공유해 격리 설정에서만 검색 한도를 조정했다. 운영 CDN과 공개 패키지 검증은 남아 있다. [교차 조직 시험](https://github.com/object-so/swiftregistry-io/issues/600#issuecomment-7377688660)

### SwiftPM 6.1 비동기 발행 응답

Linux x64에서 네이티브 `swift package-registry publish`를 격리된 HTTPS 응답 서버에 실행했다. 네 번의 PUT 요청에서 다음 결과를 관측했다.

| 서버 응답 | CLI 종료 코드 | 관측 결과 |
| --- | --- | --- |
| 201 | 0 | 발행 완료 메시지 |
| 202, Location과 Retry-After 제공 | 0 | 처리 중 메시지와 상태 URL 출력 후 종료 |
| 202, Location 누락 | 1 | 접수 응답 처리 실패 |
| 503 | 1 | 발행 요청 실패 |

상태 URL에 대한 후속 GET은 0건이었다. 따라서 이 버전에서 종료 코드 0은 접수까지 의미할 수 있다. 비동기 발행을 자동화하는 호출자는 상태 URL을 조회해 완료 여부를 판정해야 한다. 폴링 실패와 대기 기한 처리는 해당 호출자의 검증 범위다. [SwiftPM 6.1 응답 해석](https://github.com/swiftlang/swift-package-manager/blob/1fc90e29029bfeafe3550ccf08f74a86a11baa23/Sources/PackageRegistry/RegistryClient.swift#L1727) · [CLI 처리 분기](https://github.com/swiftlang/swift-package-manager/blob/1fc90e29029bfeafe3550ccf08f74a86a11baa23/Sources/PackageRegistryCommand/PackageRegistryCommand%2BPublish.swift#L235)

#### Swift Registry 상태 조회 예제

발행 자동화에서는 `202`의 Location에서 받은 작업 UUID를 `PUBLISH_JOB_ID`로 설정한다. `REGISTRY_BASE_URL`은 해당 작업을 제출할 때 사용한 신뢰된 레지스트리 주소이며, `SWIFTREGISTRY_TOKEN`에는 해당 패키지의 발행 자격을 전달한다. Bash, curl 7.84 이상, GNU timeout이 있는 환경에서 저장소 루트 기준으로 실행한다.

```sh
timeout 5m bash docs/p4-validation/examples/wait-for-publish.sh
```

[조회 스크립트](examples/wait-for-publish.sh)는 상태 조회에 GET만 사용한다. Swift Registry의 대기 응답(202)에서는 Retry-After 초만큼 기다리고, 완료 응답(301)에서는 같은 레지스트리의 릴리스 URL을 출력한다. 410은 취소, 422는 거부로 보고 종료한다. 조회 오류나 제한 시간 만료(124)만으로 같은 버전을 재발행하면 중복 제출이 될 수 있다. 같은 작업 ID로 상태를 다시 확인한다.

격리 HTTPS 응답 시험에서 202→301, 422, 410, 전체 기한 만료, 외부 호스트를 가리키는 301의 다섯 경우를 검증했다. 기한 만료 시 접수된 작업은 서버에 남으므로 취소 또는 성공을 별도로 확인해야 한다.

## 설치 도구와 후속 제안

### 서버 판정에서 제외하는 제안

아래 항목은 표의 고정 원문에서 적용 계층을 확인했다. SwiftPM 또는 SDK가 담당하는 기능은 서버 준수 건수에 포함하지 않는다. 거절, 개정 요청, 향후 방향도 필수 구현 항목에서 제외한다.

| 제안 | 근거 절 | 설치 및 제품 경계 | 확인 근거 |
| --- | --- | --- | --- |
| SE-0226 | Detailed design | 대상 기반 의존성 해석은 SwiftPM에서 수행한다. 레지스트리 서버는 버전·manifest를 제공한다. | [미사용 의존성 정리](https://github.com/swiftlang/swift-package-manager/blob/9997f60c212707745c3e1c6fcbb8089a76042bb6/Tests/PackageGraphTests/ModulesGraphTests.swift#L2007)의 SwiftPM 시험 소스를 확인했다. 제안의 5.2 구현 표기는 해당 부분 구현에 적용한다. |
| SE-0291 | Detailed design | 패키지 컬렉션의 등록과 조회는 SwiftPM 컬렉션 계약이다. Registry 검색 API와 별도다. | 설치된 6.4.2의 `package-collection --help`에서 add·list·search를 확인했다. [컬렉션 검색 시험](https://github.com/swiftlang/swift-package-manager/blob/9997f60c212707745c3e1c6fcbb8089a76042bb6/Tests/PackageCollectionsTests/PackageCollectionsTests.swift#L653). |
| SE-0325 | Additional APIs | 플러그인과 빌드 도구의 SwiftPM API다. 호스팅 API를 추가하지 않는다. | [PackageOrigin의 registry 값](https://github.com/swiftlang/swift-package-manager/blob/9997f60c212707745c3e1c6fcbb8089a76042bb6/Sources/Runtimes/PackagePlugin/PackageModel.swift#L87)과 [레지스트리 플러그인 보존 시험](https://github.com/swiftlang/swift-package-manager/blob/9997f60c212707745c3e1c6fcbb8089a76042bb6/Tests/WorkspaceTests/RegistryPluginTests.swift#L20)을 확인했다. |
| SE-0387 | Detailed Design 및 Future Directions | Swift SDK를 찾고 설치하는 명령은 SwiftPM에 있다. Registry 호스팅 가능성은 향후 방향이다. | 설치된 6.4.2의 `swift sdk --help`에서 install·configure·list를 확인했다. [SDK 설치 시험](https://github.com/swiftlang/swift-package-manager/blob/9997f60c212707745c3e1c6fcbb8089a76042bb6/Tests/CommandsTests/SwiftSDKCommandTests.swift#L79). |
| SE-0450 | Detailed design | manifest의 trait와 의존성 feature 선택은 SwiftPM이 처리한다. 서버는 제공하는 manifest를 바탕으로 버전 콘텐츠를 전송한다. | 6.4.2에서 `.package(id: …, traits: ["Logging"])`을 파싱해 ID와 trait를 확인했다. [조건부 의존성 시험](https://github.com/swiftlang/swift-package-manager/blob/9997f60c212707745c3e1c6fcbb8089a76042bb6/Tests/WorkspaceTests/WorkspaceTests%2BTraits.swift#L584). |
| SE-0500 | Detailed design | 패키지 템플릿을 사용하는 SwiftPM 기능이다. 설치된 Swift 6.4.2의 `package init` 도움말에서는 `--package-id`를 확인하지 못했다. | [SwiftPM 구현 PR #9211](https://github.com/swiftlang/swift-package-manager/pull/9211)이 열려 있다. 설치된 6.4.2에 템플릿 레지스트리 실행 증거가 없다. |
| SE-0534 | Detailed design 및 원문 상태 | 버전 식별자에 대한 거절 제안이다. 서버의 현재 SemVer 계약을 이 제안으로 바꾸지 않는다. | [공식 거절 결정](https://forums.swift.org/t/rejected-se-0534-opt-in-exact-matching-for-version-identifiers/88571)에 따라 `.exactLiteral`은 판정에서 제외했다. 기존 `.exact`의 후속 동작은 별도 변경에서 확인한다. |
| SE-0535 | Detailed design | SwiftPM 전역 미러 CLI다. 자체 CLI가 관리하는 프로젝트 미러와 구분한다. | [SwiftPM 전역 설정](https://github.com/swiftlang/swift-package-manager/blob/9997f60c212707745c3e1c6fcbb8089a76042bb6/Sources/Commands/PackageCommands/Config.swift#L41)과 [전역 미러 생성 시험](https://github.com/swiftlang/swift-package-manager/blob/9997f60c212707745c3e1c6fcbb8089a76042bb6/Tests/CommandsTests/PackageCommandTests.swift#L4353)을 확인했다. 설치된 6.4.2의 set-mirror에는 `--global` 표기가 없었다. |
| SE-0549 | Detailed design 및 원문 상태 | SwiftPM HTTP 프록시 제안은 개정 요청 상태다. 제품의 Enterprise 프록시 판정 근거로 사용하지 않는다. | [수정 요청이 공지됐고](https://forums.swift.org/t/returned-for-revision-se-0549-package-manager-http-proxy-configuration/90905) [SwiftPM 구현 PR #10274](https://github.com/swiftlang/swift-package-manager/pull/10274)는 열려 있다. 제품의 Enterprise TLS 실증은 [#124](https://github.com/object-so/swiftregistry-io/issues/124)에 있다. |
| SE-0219 | Detailed design | 저장소·패키지 미러 선택은 SwiftPM 설정이다. 자체 CLI는 설정 파일 생성을 지원한다. [#603](https://github.com/object-so/swiftregistry-io/issues/603) | 6.4.2에서 Git URL을 `fixture.mypackage`로 매핑한 뒤 로컬 미러 설정을 조회했다. [로컬·공유 설정 시험](https://github.com/swiftlang/swift-package-manager/blob/9997f60c212707745c3e1c6fcbb8089a76042bb6/Tests/WorkspaceTests/MirrorsConfigurationTests.swift#L130). |
| SE-0272 | New PackageDescription API 및 Checksum computation | 바이너리 타깃과 그 체크섬은 SwiftPM의 아티팩트 다운로드 계약이다. Registry 소스 ZIP과 검증 대상이 다르다. | [다운로드 바이너리 체크섬 변경 시험](https://github.com/swiftlang/swift-package-manager/blob/9997f60c212707745c3e1c6fcbb8089a76042bb6/Tests/WorkspaceTests/WorkspaceTests.swift#L8555)은 SwiftPM의 바이너리 아티팩트 검증을 다룬다. 서버 소스 ZIP은 [#599](https://github.com/object-so/swiftregistry-io/issues/599)에서 실제 검증했다. |
| SE-0301 | Detailed design | 패키지 구성 파일 편집 명령은 SwiftPM 기능이다. 발행된 레지스트리 버전을 변경하지 않는다. | 6.4.2의 `add-dependency --type registry`로 임시 manifest에 ID와 버전 조건을 추가했다. [레지스트리 의존성 편집 시험](https://github.com/swiftlang/swift-package-manager/blob/9997f60c212707745c3e1c6fcbb8089a76042bb6/Tests/CommandsTests/PackageCommandTests.swift#L2872). |

### 조회 기준과 후속 변경

2026-12-03에 17개 제안의 상태를 [Swift Evolution `78667c8`](https://github.com/swiftlang/swift-evolution/tree/78667c8f4a86c4a1b3bdf9046bcc374bd25adbb5/proposals)에서 확인했다. 서버의 규범 강도는 위 제품 표가 사용한 [SwiftPM Registry 명세 고정본](https://github.com/swiftlang/swift-package-manager/blob/60ee711f97839792b7d3d695e32e09af24b23699/Documentation/PackageRegistry/Registry.md)을 기준으로 판정한다. 설치 도구는 Xcode 27.2의 Apple Swift 6.4.2다. 표의 SwiftPM `9997f60` 링크는 공개 소스와 시험 위치를 가리킨다. 설치본에서 실제 실행한 항목은 따로 명시했다.

운영 v0.19.0의 익명 `GET /availability`는 `capabilities.search`와 API 버전 1을 반환했다. 쿼리 없는 `GET /search`는 200과 빈 결과를 반환했다. 이 API에 대한 근거와 별도로, 설치본의 `package-registry --help`에서 SwiftPM 검색 명령을 확인하지 못했다. [#600 웹 실행](https://github.com/object-so/swiftregistry-io/issues/600#issuecomment-7375219364)

| 후속 변경 | 책임과 적용 범위 | 확인과 후속 |
| --- | --- | --- |
| SE-0292 수정안 | 2021-09-14 채택. 저장소 이름 기반으로 패키지를 이전하고, manifest 링크와 HTTP 리다이렉트 규약을 보완했다. | [수정안과 실행](https://github.com/object-so/swiftregistry-io/issues/597#issuecomment-7375573043). CLI의 아카이브 출력과 서버의 버전별 manifest를 각각 검증했다. |
| SwiftPM 환경변수 인증 | [SwiftPM main 변경](https://github.com/swiftlang/swift-package-manager/pull/9925), [6.3 반영](https://github.com/swiftlang/swift-package-manager/pull/9941). 클라이언트의 자격 선택 방식이다. | 시험에 사용한 Linux SwiftPM 6.1에서는 토큰 파일과 netrc를 사용했다. 환경변수 우선순위의 설치본 실행은 후속 확인으로 남긴다. [#599](https://github.com/object-so/swiftregistry-io/issues/599) |
| mTLS | Evolution 제안과 구현 PR이 열려 있다. TLS 클라이언트 인증에 관한 초안이다. | [제안 #3530](https://github.com/swiftlang/swift-evolution/pull/3530), [SwiftPM #10578](https://github.com/swiftlang/swift-package-manager/pull/10578). 서버 의무 범위는 채택 시 재대조한다. |
| SE-0570 | 2026-12-14까지 리뷰 중이다. 로컬·전역 미러 설정을 병합하는 클라이언트 제안이다. | [고정 원문](https://github.com/swiftlang/swift-evolution/blob/78667c8f4a86c4a1b3bdf9046bcc374bd25adbb5/proposals/0570-merge-local-and-global-mirror-configuration.md). 채택 뒤 설치본 도움말과 실제 설정을 확인한다. [#603](https://github.com/object-so/swiftregistry-io/issues/603) |
| Source archive dependencies 및 slim source distributions | 별도 정식 규범으로 채택되지 않은 선행 논의와 사용 사례다. 현재 서버 의무에서 제외한다. | [소스 아카이브 논의](https://forums.swift.org/t/38626), [경량 아카이브 논의](https://forums.swift.org/t/90155). 실제 Registry ZIP 발행·소비는 [#599](https://github.com/object-so/swiftregistry-io/issues/599)에서 확인했다. |

### API와 도구의 경계

| 작업 | API와 권한 | CLI·MCP·스킬·웹 | 검증 근거 |
| --- | --- | --- | --- |
| 패키지·릴리스 조회 | 목록·상세·manifest·ZIP. 비공개 패키지는 해당 패키지의 읽기 권한이 필요하다. | SwiftPM resolve가 조회와 다운로드를 수행한다. MCP `package-info`는 정확한 scope와 name, 읽기 토큰으로 버전 목록을 조회한다. version을 지정하면 해당 릴리스의 메타데이터를 반환한다. 공개 상세는 웹의 익명 읽기 API를 사용한다. | 서버 `ManifestRouteTests`, `SourceArchiveRouteTests`. 실제 CLI는 #599, MCP는 #604. |
| 인증 | `POST /login`으로 자격을 검증한다. 발행과 비공개 조회에는 각각 필요한 권한을 부여한다. | SwiftPM `package-registry login`과 자체 CLI `swiftregistry login`을 구분한다. 자체 CLI는 토큰을 netrc에 쓰고 SwiftPM 인증 설정을 갱신한다. Xcode 설정 스킬과 웹 설치 안내는 같은 권한을 사용한다. MCP에는 로그인 도구가 없다. | 서버 `LoginRouteTests`, 자체 CLI `Commands/Login.swift:24`. 설치 도구 동작은 #599와 #603. |
| 발행과 서명 | 릴리스 PUT에 발행 권한과 소스 ZIP이 필요하다. 서명을 제공하면 서버가 형식을 검증한다. | SwiftPM `package-registry publish`가 발행한다. 자체 CLI의 서명 진단과 MCP `signing-doctor`는 점검에 쓰인다. MCP는 직접 발행을 지원하지 않는다. `import-request`는 조직의 `mirror:admin` 토큰으로 관리 API에 미러 프로필을 생성한다. 서명 인증서 및 CI 진단 스킬도 발행과 진단을 구분한다. | 서버 `PublishRouteTests`, `PublishSignatureRouteTests`. 네이티브 발행과 서명은 #599. |
| 패키지 검색 | `GET /search`는 공개 결과와 인증자의 읽기 범위 내 결과를 반환한다. | SwiftPM 6.4.2 사용자는 `GET /search?q=검색어`를 HTTP 클라이언트로 호출할 수 있다. MCP에는 검색 도구가 없으며 `package-info`에는 정확한 ID가 필요하다. 공개 웹 목록의 실API 연결은 #600에서 검증한다. | `SearchRouteTests`, `SearchDBTests`. 설치 버전 확인은 아래 도움말 기록 참조. |

도구 목록은 `mcp/src/contracts.ts`에서 확인했다. 웹 안내는 `web/app/[locale]/(public)/docs`의 API, 설치, Xcode, CI 페이지에 있다. 테스트 실행과 문구의 전수 대조는 [#603](https://github.com/object-so/swiftregistry-io/issues/603), [#604](https://github.com/object-so/swiftregistry-io/issues/604), [#605](https://github.com/object-so/swiftregistry-io/issues/605)에 연결한다.

공통 테스트 릴리스는 `fixture.mypackage@1.0.0`이다. Linux SwiftPM 6.1.3, 자체 CLI 0.19.1, MCP 0.14.2, Next.js 16.4.6을 사용한 실행을 아래와 같이 연결한다.

| 경로 | 권한·도구 안내 | 실행 근거 |
| --- | --- | --- |
| 인증 → 발행 → 해석·다운로드 | SwiftPM 로그인에는 조직 토큰, 게시에는 해당 패키지 발행 권한이 필요하다. MCP 발행은 지원하지 않는다. | `SwiftPMPublishLiveTests.testRealSwiftPMPublishesSignedPrivatePackage`의 발행·소비. [#599](https://github.com/object-so/swiftregistry-io/issues/599#issuecomment-7375778103) |
| 검색·상세 → 같은 버전 확인 | HTTP 검색은 익명 공개 범위 또는 토큰의 읽기 범위를 사용한다. 공개 웹은 익명 범위다. MCP는 정확한 ID와 버전으로 조회하며, 설치된 SwiftPM 6.4.2에서 native 검색 명령은 관측되지 않았다. | 격리 검색·상세·실제 stdio 체크섬 대조, 자체 CLI `mirror check` 및 SwiftPM 소비. [공통 실행](https://github.com/object-so/swiftregistry-io/issues/600#issuecomment-7375219364), [교차 조직 재시험](https://github.com/object-so/swiftregistry-io/issues/600#issuecomment-7377688660) |
| 서명 스킬과 웹 CI 문서 → 신뢰 설정 | 자체 CLI `trust install`은 DER 파일을 설치한다. SwiftPM 설정에서 `trustedRootCertificatesPath`를 지정해야 한다. 읽기 토큰과 신뢰 루트는 각각 조회 인가와 배포물 검증에 쓰인다. | 같은 서명 픽스처를 루트 미설정·설정으로 소비하고 세 언어의 CI 웹 문서를 확인했다. [#605](https://github.com/object-so/swiftregistry-io/issues/605#issuecomment-7376670238) |

### #603 CLI 설치와 실제 명령

| 설치 경로 | 실행 환경 | 확인한 결과 |
| --- | --- | --- |
| v0.19.0 서명 태그에서 소스 빌드 | macOS ARM64 | 임시 PATH에서 버전과 실행을 확인했다. GitHub Release 첨부 파일은 서버·웹 서명과 SBOM이다. [설치 기록](https://github.com/object-so/swiftregistry-io/issues/603#issuecomment-7368468554) |
| v0.19.0 서명 태그에서 소스 빌드 | Linux X64 · Swift 6.1.3 · ARM64 호스트 에뮬레이션 | 실행 권한, PATH, 버전, 도움말 15개, SHA-256, 제거·재설치를 확인했다. 실행 중 네트워크는 격리했다. [설치 기록](https://github.com/object-so/swiftregistry-io/issues/603#issuecomment-7382451996) |
| v0.19.1 후보 `7b29bcf`에서 소스 빌드 | macOS ARM64 · Swift 6.4.2 release | 빌드와 설치 사본의 SHA-256 일치, 버전, 제거, 재설치를 확인했다. 임시 소스 사본의 추가 의존성 핀과 해시는 실행 기록에 있다. [설치 기록](https://github.com/object-so/swiftregistry-io/issues/603#issuecomment-7376211397) |
| 같은 후보에서 소스 빌드 | Linux ARM64 · Swift 6.1.3 debug | 빌드와 설치 사본의 SHA-256 일치, 버전, 제거, 재설치를 확인했다. 명령 실행 중 네트워크 연결은 0개였다. [설치 기록](https://github.com/object-so/swiftregistry-io/issues/603#issuecomment-7376906052) |
| v0.19.1 GitHub Release의 소스 아카이브 | Linux ARM64 · Swift 6.1.3 debug | 시험 `CLI-RELEASE-0191-LINUX-ARM64`에서 서명 태그와 파일 577개가 일치했고, PATH·제거·재설치와 도움말 15개를 확인했다. [릴리스 설치 기록](https://github.com/object-so/swiftregistry-io/issues/603#issuecomment-7384168667) |
| v0.19.1 GitHub Release의 소스 아카이브 | Linux X64 · Swift 6.1.3 · ARM64 호스트 에뮬레이션 | 시험 `CLI-RELEASE-0191-LINUX-X64`에서 버전·PATH·제거·재설치, 명령 도움말 15개와 설정 보존을 확인했다. [릴리스 설치 기록](https://github.com/object-so/swiftregistry-io/issues/603#issuecomment-7384863209) |
| v0.19.1 GitHub Release의 소스 아카이브 | macOS ARM64 · Swift 6.4.2 release | 시험 `CLI-RELEASE-0191-MACOS-ARM64`에서 공개 소스와 설치 사본의 출처, 기존 의존성 핀, PATH·제거·재설치를 검증했다. 임시 해석에 swift-configuration 1.5.2가 추가됐다. [릴리스 설치 기록](https://github.com/object-so/swiftregistry-io/issues/603#issuecomment-7384781295) |
| 직전 통합 SHA `d5001ae`의 서버 CI | Linux X64 | 패키지·Xcode 설정, CI 생성, 설정 동시 변경 거부와 원본 백업을 검증했다. 후보 CLI 설치 검증은 남아 있다. [서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/47073925602/job/144140300219) |

Linux ARM64에서 README·CI·빠른 시작·웹 문서·스킬의 명령 경로 15개와 긴 옵션 53개를 실제 도움말과 대조했다. #577의 실행 ID를 재사용했고 8건 모두 종료 코드 0이었다. [#577 기준 실행](https://github.com/object-so/swiftregistry-io/issues/577#issuecomment-6708143977), [#603 재실행](https://github.com/object-so/swiftregistry-io/issues/603#issuecomment-7376906052)

| 검증 | #577 시험 ID |
| --- | --- |
| 미리보기와 패키지 설정 | `DOC-CLI-SETUP-PREVIEW-001`, `DOC-CLI-SETUP-PACKAGE-001` |
| Xcode 설정 경로와 자동 탐지 | `DOC-CLI-SETUP-XCODE-001`, `DOC-CLI-SETUP-XCODE-FLAGORDER-001`, `DOC-CLI-SETUP-XCODE-AUTO-001` |
| 진단과 자격 증명 | `DOC-CLI-DOCTOR-001`, `DOC-CLI-LOGIN-001`, `DOC-CLI-LOGOUT-001` |

설정 미리보기, 기존 스코프·정책 유지, 백업 일치, 심볼릭 링크 거부, stdin 토큰 교체와 다른 netrc 호스트 보존을 확인했다. 공개 소스 경로는 Linux X64·ARM64와 macOS ARM64에서 확인했다. GHCR 서버 이미지의 실행은 남아 있다. Xcode 27.2는 의존성 해결 및 인증 공급자 플래그를 도움말에서 확인했으며 GUI와 빌드는 미검증이다.

로그인 중 손상된 `registries.json`에 쓰지 못하면 기존 파일을 보존하고 stderr로 경고한다. 새 자격은 이미 `netrc`에 저장됐고 종료 코드는 0이다. 정상 설정 경로로 다시 실행해 Bearer 설정을 적용했다. `netrc` 쓰기 자체가 실패하면 명령은 실패로 종료하며 기존 SwiftPM 설정이 유지된다. 기존 [인증 설정 계약](https://github.com/object-so/swiftregistry-io/pull/213)에 따라 두 파일은 각자의 쓰기 결과를 보존한다. 설정 파일 쌍을 함께 적용하는 JFrog 경로는 별도로 `FileSafety.applyAll`을 호출해 먼저 반영한 설정을 되돌린다. [격리 실패 복구 시험](https://github.com/object-so/swiftregistry-io/issues/603#issuecomment-7377176954)

`CLI-PUBLISH-OUTPUT-LOOPBACK-0191`에서는 외부 연결을 차단한 Linux ARM64 Swift 6.1.3에서 합성 Bearer 자격으로 로컬 TLS의 로그인·서명 발행을 실행했다. 두 명령과 서명 발행 dry-run이 성공했고 출력에 합성 토큰·개인키는 없었다. 같은 릴리스의 서명 진단 정상·오류 출력과 일반 진단도 비밀 비출력을 확인했다. [출력 검증](https://github.com/object-so/swiftregistry-io/issues/603#issuecomment-7384907505), [실제 서버 HTTPS 발행 시험](https://github.com/object-so/swiftregistry-io/issues/599#issuecomment-7381476141)

### MCP 0.14.2 도구 계약

아래는 필수 필드다. 각 도구 이름의 링크에서 선택 필드와 전체 입출력 스키마를 확인할 수 있다. stdio 진입점의 핸들러 9개와 계약 원본·런타임 사본 9쌍을 대조했다. 서버는 잘못된 입력과 계약에 맞지 않는 출력을 도구 오류로 반환한다.

| 도구와 계약 | 모드·인증 | 핸들러·호출 경로 | 필수 입력 | 필수 출력 | 오류 예와 대표 테스트 |
| --- | --- | --- | --- | --- | --- |
| [`setup-instructions`](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/contracts/mcp/setup-instructions.json) | 오프라인 · 토큰 불필요 | `setupInstructions` · 설정 절차 생성 | `projectKind`, `registryURL` | `steps` | 잘못된 레지스트리 URL · [테스트](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/mcp/test/tools.test.ts#L97) |
| [`generate-registries`](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/contracts/mcp/generate-registries.json) | 오프라인 · 토큰 불필요 | `generateRegistries` · registries.json 생성 | `registryURL` | `fileName`, `path`, `content` | 잘못된 스코프 · [테스트](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/mcp/test/tools.test.ts#L68) |
| [`generate-mirrors`](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/contracts/mcp/generate-mirrors.json) | 오프라인 · 토큰 불필요 | `generateMirrors` · mirrors.json 생성 | `mappings` | `fileName`, `path`, `content` | 지원하지 않는 미러 주소 · [테스트](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/mcp/test/tools.test.ts#L80) |
| [`ci-snippet`](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/contracts/mcp/ci-snippet.json) | 오프라인 · 토큰 불필요 | `ciSnippet` · CLI ci generate | `platform`, `authMode`, `registryURL` | `snippets` | CLI 실패 또는 출력 계약 불일치 · [테스트](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/mcp/test/tools.test.ts#L131) |
| [`no-github-check`](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/contracts/mcp/no-github-check.json) | 오프라인 · 토큰 불필요 | `noGithubCheck` · CLI mirror check | `packageResolved` | `passed`, `violationCount`, `items` | 위반 수와 통과 여부 불일치 · [테스트](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/mcp/test/tools.test.ts#L148) |
| [`analyze-graph`](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/contracts/mcp/analyze-graph.json) | 오프라인 · 토큰 불필요 | `analyzeGraph` · CLI analyze | `packageResolved` | `passed`, `pinCount`, `findings`, `notices` | 종료 코드와 충돌 판정 불일치 · [테스트](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/mcp/test/online.test.ts#L192) |
| [`signing-doctor`](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/contracts/mcp/signing-doctor.json) | 오프라인 · 토큰 불필요 | `signingDoctor` · CLI signing doctor | `certificates` | `certificates`, `notice` | 인증서 순서 또는 진단과 종료 코드 불일치 · [테스트](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/mcp/test/online.test.ts#L236) |
| [`package-info`](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/contracts/mcp/package-info.json) | 온라인 · 읽기 토큰 | `packageInfo` · Registry GET /{scope}/{name} 또는 /{version} 하위 리소스 | `scope`, `name` | `scope`, `name`, `versions` 또는 `scope`, `name`, `release` | 401·403·404 또는 요청과 다른 ID · [테스트](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/mcp/test/online.test.ts#L76) |
| [`import-request`](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/contracts/mcp/import-request.json) | 온라인 · 조직 mirror:admin | `importRequest` · 관리 POST /api/orgs/{organizationID}/mirrors | `organizationID`, `name`, `kind`, `upstreamURL` | `id`, `organizationID`, `name`, `kind`, `upstreamURL` | 조직 권한 거부 또는 다른 조직의 응답 · [테스트](https://github.com/object-so/swiftregistry-io/blob/854e01d0ad91f05bdfabed38365d490adc814040/mcp/test/online.test.ts#L171) |

[실제 stdio·설치 CLI 호출](https://github.com/object-so/swiftregistry-io/issues/604#issuecomment-7281626313) 및 [웹 검색→MCP 조회](https://github.com/object-so/swiftregistry-io/issues/604#issuecomment-7359155814)는 링크된 단위 테스트와 별도로 실행했다. 온라인 두 도구의 HTTPS 시험 서버는 합성 응답을 제공했다.

### 에이전트 스킬별 실행 경로

제품 후보 `3814fad`의 스킬 6개와 MCP 패키지 `@swiftregistry/mcp 0.14.2`가 기준이다. 다음 표의 테스트 이름은 소스 위치를 찾기 위한 식별자다. [#605 실행 기록](https://github.com/object-so/swiftregistry-io/issues/605)은 Codex CLI 0.172.0의 스킬 로딩과 자체 CLI 0.17.1 스모크의 범위를 각각 밝힌다.

| 스킬 (공통 접두어 swiftregistry-) | 작업·권한 | CLI 및 MCP 경로와 제약 | 관련 웹 문서 | 대표 테스트 |
| --- | --- | --- | --- | --- |
| xcode-setup | 작업 공간의 레지스트리 설정을 쓴다. 비공개 소비 시 읽기 자격이 필요하다. | CLI `setup`·`login`·`resolve-test`. MCP `generate-registries`는 토큰 없이 설정 내용을 반환한다. 실제 resolve는 Xcode 또는 SwiftPM에서 실행한다. | /docs/xcode | RegistrySetupTests.planXcodeTargetsXcodeConfigDirectory |
| registry-migration | 프로젝트 미러 파일 쓰기. 비공개 패키지 조회에는 읽기 토큰이 필요하다. | CLI `mirror add`, MCP `generate-mirrors`. 정확한 ID의 버전은 `package-info`로 조회하고 검색은 HTTP GET /search를 사용한다. | /docs/migration | AnalyzeCommandTests.testJSONReportsFindingsAndFailsOnConflict |
| enterprise-jfrog | 로컬 설정 계획은 오프라인이다. Artifactory 저장소의 인증 검사는 해당 저장소 자격을 사용한다. | CLI `jfrog generate-config`·`jfrog test-auth`. 전용 MCP 도구는 없다. | /docs/setup · /docs/troubleshooting | JFrogCommandTests.testJFrogGenerateSnapshotAndDryRun |
| signing-certificates | 인증서와 신뢰 루트 조회. 신뢰 루트 설치는 대상 디렉터리 쓰기 권한이 필요하다. | MCP `signing-doctor`는 제공한 인증서를 진단한다. 설치는 CLI `trust install`, 서명 발행은 SwiftPM `package-registry publish`와 발행 자격을 사용한다. | /docs/ci · /docs/api | SigningCommandTests.testDoctorDecisionsAndJSON |
| ci-diagnostics | CI 설정 예시 생성은 오프라인이다. 실제 비공개 빌드에는 CI의 읽기 자격이 필요하다. | CLI `ci generate`, MCP `ci-snippet`. 스니펫 실행은 CI 플랫폼에서 검증한다. | /docs/ci | CICommandTests.testEveryPlatformAndAuthModePrintsTheCoreOutput |
| no-github-required | 로컬 의존성 검사. 관리 API에서 미러 프로필을 만들려면 조직 mirror:admin 권한이 필요하다. | CLI `mirror check`, MCP `no-github-check`·`import-request`. 실제 다운로드와 소비 빌드는 `resolve-test`와 빌드로 별도 확인한다. | /docs/migration · /docs/ci | MirrorDiagnosticsTests.publicHostDetection |

### #598 호환성 결정

| 차이 | 기준과 처리 |
| --- | --- |
| ZIP 416 오류 본문 | 레지스트리 명세 §3.3은 모든 오류에 problem details를 요구한다. §4.4의 Range 지원은 권고다. 후보는 416과 Content-Range를 유지하고 공통 오류 렌더러를 사용한다. |
| SSH 저장소 메타데이터 | 명세 부록 B의 repositoryURLs 항목은 문자열이며 HTTP 스킴을 지정하지 않는다. §4.5.1은 저장소 소유권 검증을 권고한다. 발행 입력의 HTTP(S) 제한을 유지한다. SSH만 갖고 있는 발행자는 같은 저장소의 HTTPS 표기를 사용할 수 있다. 읽기 응답에서 이미 허용하는 alternate 표기와 서버 관리 매핑의 canonical 규칙도 유지한다. |
| 검색 페이지 링크 | SE-0536의 페이지 링크는 다음 결과가 있을 때 권고한다. 후보는 기존 JSON limit·offset을 유지하고 첫 페이지, 다음 페이지, 마지막 페이지의 상대 URL을 제공한다. |

근거는 위 SwiftPM 레지스트리 명세 고정본과 제안 표의 SE-0536 고정 원문에 있다. [#598](https://github.com/object-so/swiftregistry-io/issues/598)

- Xcode 27.2(27B52)의 Apple Swift 6.4.2에서 `swift package-registry --help`에 login, logout, publish가 있었고 search는 없었다. `swift package init --help`에는 `--package-id`가 없었다. 도움말로 발행이나 검색을 실행했다고 판단하지 않는다.
- mTLS는 원문 제안 PR과 SwiftPM 구현 PR이 모두 열려 있다. [Evolution #3530](https://github.com/swiftlang/swift-evolution/pull/3530) · [SwiftPM #10578](https://github.com/swiftlang/swift-package-manager/pull/10578)
- 환경변수 인증은 별도 SwiftPM 변경이다. 설치 버전별 자격 선택 동작은 [#599](https://github.com/object-so/swiftregistry-io/issues/599)에서 확인한다. [SwiftPM #9925](https://github.com/swiftlang/swift-package-manager/pull/9925) · [#9941](https://github.com/swiftlang/swift-package-manager/pull/9941)
- 기준 CI에서 건너뛴 검색 성능 시험은 이후 격리 환경에서 별도로 실행했다. [#606 결과](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7280670779)
- 이 원장의 상태표는 17개 제안을 포함한다. 세부 규범과 실제 SwiftPM 호환성의 전수 실행, 운영 배포는 별도 수용 근거가 필요하다. [#597](https://github.com/object-so/swiftregistry-io/issues/597) · [#607](https://github.com/object-so/swiftregistry-io/issues/607)
