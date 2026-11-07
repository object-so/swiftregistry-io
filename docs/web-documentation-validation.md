# 웹 문서 검증 계약 (#577)

문서 허브 `/[locale]/docs`는 실제 문서 목록을 제공한다. 상세 문서 8개의 경로와
절 식별자는 `web/lib/docs.ts`가 정한다. 번역된 제목이 바뀌어도 fragment는 유지한다.
모바일 목차는 JavaScript가 없어도 열리는 disclosure이며, 페이지 이동 뒤 닫힌다.
시안의 `/docs/tools`는 존재하지 않는 경로이므로 `/docs/setup#developer-tools`로 연결한다.

## 명령의 책임과 검증 경계

| 문서 | 소유 도구 | 예제 ID | 확인할 결과 |
|---|---|---|---|
| 빠른 시작·이전 | SwiftPM | DOC-SWIFTPM-SET-001 | 프로젝트 registries.json의 기본 URL |
| 빠른 시작·이전 | PackageDescription / SwiftPM | DOC-SWIFTPM-RESOLVE-001 | 실제 게시 버전 다운로드·Package.resolved·checksum |
| 설정 | SwiftRegistry CLI | DOC-CLI-SETUP-PREVIEW-001 | dry-run에서 설정 파일 미생성 |
| 설정 | SwiftRegistry CLI | DOC-CLI-SETUP-PACKAGE-001 | 패키지 설정 파일 생성 |
| Xcode·설정 | SwiftRegistry CLI | DOC-CLI-SETUP-XCODE-001 | workspace 공유 설정 파일 생성 |
| 설정 | SwiftRegistry CLI | DOC-CLI-DOCTOR-001 | 설정을 변경하지 않는 진단 |
| CI | SwiftRegistry CLI | DOC-CLI-LOGIN-001 | stdin 토큰·netrc 0600·자체 경로에만 기록 |
| CI | SwiftPM | DOC-SWIFTPM-NETRC-001 | --netrc를 선택한 실제 의존성 해결 |
| HTTP API | SwiftRegistry 서버 | DOC-API-PUBLISH-001 | multipart source-archive 게시·201 |
| HTTP API | SwiftRegistry 서버 | DOC-API-READ-001 | 목록·메타데이터·manifest·ZIP·식별자 응답 |

ID는 후속 P4 호환성 검사에서도 재사용한다. 표는 검증 계약이며 실행 성공 선언이 아니다.
실행한 SHA·도구 버전·입력·기대 결과·실제 결과·환경·정리 증거를 #577 수용 기록에 연결한다.

- `.package(id:from:)`는 Swift tools 5.7 이상이 필요하다. product 이름과 package identity는 다르다.
- 문서의 패키지 이름·버전은 자리표시자다. 공개 서비스에 해당 패키지가 있다고 가정하지 않는다.
- Git URL에서 scope.name이 자동으로 정해지는 것은 아니다. 발행자가 등록한 식별자를 사용한다.
- `swiftregistry login`의 로컬 파일 기록과 `swift package-registry login`의 서버 인증을 구분한다.
- macOS에서 netrc를 사용하려면 SwiftPM에 `--netrc`를 명시한다. 검사에서는 소유한
  `--netrc-file`, `--config-path`, scratch/cache/security 경로를 사용한다.
- Xcode workspace 설정 생성은 Xcode GUI·빌드·인증 성공의 증거가 아니다.
- 별도 CLI·MCP·skills의 공개 배포 경로가 확인되지 않으면 설치 명령을 만들지 않는다.
  SwiftPM 빠른 시작을 대안으로 안내한다.
- SwiftPM main 브랜치의 기능을 정식 릴리스 기능으로 안내하지 않는다. Swift 6.4.2의
  `package-registry` 도움말에는 search가 없다. HTTP 검색 지원과 CLI 지원은 별도 검증한다.
- 일회용 로컬 HTTP fixture는 HTTPS 운영 안내를 대체하지 않는다. 서명·checksum 검사를 끄지 않는다.

## 공식 근거

- [Package Registry Usage — Swift 6.4.2](https://github.com/swiftlang/swift-package-manager/blob/swift-6.4.2-RELEASE/Documentation/PackageRegistry/PackageRegistryUsage.md)
- [Registry Service Specification — Swift 6.4.2](https://github.com/swiftlang/swift-package-manager/blob/swift-6.4.2-RELEASE/Documentation/PackageRegistry/Registry.md)
- [SE-0292](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0292-package-registry-service.md)
- [SE-0378](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0378-package-registry-auth.md)
- [SE-0391](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0391-package-registry-publish.md)
- [Xcode 16 release notes — packageAuthorizationProvider](https://developer.apple.com/documentation/xcode-release-notes/xcode-16-release-notes)

## 후속 확인

- DOC-DIST-CLI-001: CLI 공개 설치 경로와 보고 버전의 릴리스 정합성.
- DOC-DIST-AGENT-001: MCP·skills 설치·인증·API/CLI 계약의 호환성.
- DOC-XCODE-AUTH-001: Xcode의 인증 공급자 및 GUI 지원 범위. CLI 설정 생성과 구분한다.
- DOC-SEARCH-RELEASE-001: SE-0536·SwiftPM 정식 릴리스·서버 capability의 실제 정합성.

위 항목은 제품 기능 또는 배포 계약 검증이다. 잘못된 웹 문서 명령을 유지하기 위한 이연 사유로 쓰지 않는다.

## 실행 버전과 현재 결과

2026-11-07 기준 Swift 6.4.2, Xcode 27.2 (27B52), 현재 소스에서 빌드한
SwiftRegistry CLI 0.17.1로 검사했다. 초기 로컬 CLI 0.14.2의 결과는 최신 구현
판정에서 제외했다. 문서의 도메인·패키지 이름·버전은 운영 데이터가 아닌 예시다.

실제 fixture에서는 합성 토큰으로 `demo.example` 1.1.0을 게시(201)하고,
목록·메타데이터·manifest·ZIP·저장소 식별자·availability·검색의 200 응답을 확인했다.
내려받은 ZIP의 SHA-256이 업로드한 바이트와 같음을 확인했다. 비공개 전환 후 익명404·유효 토큰200도 확인했다. 별도 소비자 패키지에서
SwiftPM의 실제 비공개 다운로드·Package.resolved 생성과 CLI analyze를 실행했다.
설정·dry-run·Xcode 설정 생성·doctor·로그인·로그아웃은 파일 단위 결과와 회수를 확인했다.
Xcode GUI의 패키지 추가·검색·인증·빌드 성공으로 확대 해석하지 않는다.

fixture의 URL·토큰·DB·S3·설정·캐시·보안 경로는 모두 일회용이다. macOS에서는
외부 보호 샌드박스를 유지한 상태에서 SwiftPM manifest의 중복 샌드박스만 생략했다.
이는 신뢰한 fixture의 실행 조건이며 사용자 명령이나 운영 설정에 적용하는 안내가 아니다.
서명·checksum 검증을 비활성화하지 않았다.

서버와 SAML 테스트의 플랫폼 import를 모두 정리한 뒤 기본 Xcode 백엔드의
`swift build --package-path server --build-tests`가 성공했다. 초기 dependency scan 실패와
후속 성공을 구분한다. 기본·native 테스트 번들의 공개 상태 리소스 탐색 실패는 성공으로 기록하지 않는다. 정리된 환경의 XCTest 899개는 340개
조건부 skip, 실패 0개이며 Swift Testing 555개에는 번들 리소스 실패 1개가 있다.
DOC-DARWIN-BUNDLE-001로 운영/도구 호환성 후속 검증에 연결한다.
로컬 SwiftFormat 0.64.5의 repeatedGuard 지적 9개 파일은 기준 SHA에도 존재한다.
저장소 Linux CI의 고정 버전은 0.62.1이며 해당 SHA의 필수 게이트 결과를 별도로 기록한다.
