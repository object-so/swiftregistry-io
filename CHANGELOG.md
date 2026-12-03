# Changelog

이 프로젝트의 주목할 만한 모든 변경 사항을 여기에 기록합니다. 형식은
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/)를 따르며, 이 프로젝트는
[Semantic Versioning](https://semver.org/spec/v2.0.0.html)을 준수합니다. 1.0 이전(`0.x`) 버전은 초기
구축 단계의 페이즈 경계에서 태깅합니다(`AGENTS.md` → Releases 참고).

## [Unreleased]

## [0.19.2] - 2026-12-04

### Fixed

- OSV 조회, 웹훅, 알림 메일은 작업 선점을 DB에 커밋한 뒤 외부 서비스에 요청합니다. 만료된 선점의 실행자는 결과를 저장할 수 없습니다(#606).
- 작업 임대가 새로 도입된 배포를 되돌릴 때 새 워커를 먼저 멈춥니다. 미완료 임대를 확인할 수 없거나 임대가 남아 있으면 이전 워커의 재시작을 차단하고 복구 기록을 보존합니다. 이 기능을 도입하기 전 두 버전 간 롤백은 그대로 지원합니다(#606).
- MCP에서 미러 프로필 생성 응답의 업스트림 URL이 요청과 일치하는지 확인합니다(#604).
- 공개 헤더, 홈, 로그인 화면의 가입 링크를 가입 안내로 통일했습니다. 가입을 닫은 환경에서는 기존 가입 페이지에서 문의 방법을 안내합니다(#607).
- 취소된 서버 CI에서 남은 컴파일러 프로세스가 종료된 뒤 작업 경로를 정리합니다(#606).

### Changed

- CI 취약점 검사 로그에 Trivy DB의 갱신·다운로드 시각과 다음 갱신 예정 시각을 기록합니다(#602).

### Documentation

- Swift Registry 규격, CLI 설치, MCP와 스킬의 지원 범위를 실제 시험과 연결했습니다(#597, #603, #604, #605).
- 사설 서명 CA를 사용하는 경우 SwiftPM이 읽는 설정에 신뢰 루트 디렉터리를 지정하는 절차를 보완했습니다(#605).
- 루프백 HTTP 검색 성능, 두 버전 워커의 롤백, Enterprise 프록시 시험 근거를 기록했습니다(#606, #124).
- GitHub Actions의 OIDC 발행자 식별과 provenance·SBOM 검증 입력을 설계 문서에 정리했습니다(#602).

## [0.19.1] - 2026-12-03

### Fixed

- ZIP 다운로드의 HEAD 요청에서는 Range를 무시합니다. GET의 부분 응답과 범위 오류 계약을 검증했습니다(#598).

### Changed

- 웹 의존성과 시험 도구 5종을 갱신했습니다(#622~#626).

### Documentation

- SwiftPM 발행·소비의 한도, 서명 신뢰, 자격 및 다운로드 복구와 공통 온라인 픽스처 검증을 기록했습니다(#597, #599, #600).
- 최종 시안 74개의 다국어·테마·화면 크기 조합 888건을 검증 기록에 추가했습니다(#607).

## [0.19.0] - 2026-12-01

### Security
- 웹 개발 의존성 minimatch를 11.0.8로 업데이트합니다(GHSA-cf2h-pxjq-68xw).
- MCP의 전이 의존성 cross-spawn을 Windows 명령 주입 수정판 7.1.0으로 업데이트합니다(GHSA-ghv9-86vm-4v8m).

### Added
- 공개 패키지 목록과 검색을 레지스트리 API에 연결합니다(#600).
- 한국어·영어·일본어 공개 문서의 본문과 명령을 검색하고 관련 섹션으로 이동할 수 있습니다(#620).
- 사용자 콘솔에서 선택한 조직의 미러 프로필과 진단을 조회할 수 있습니다(#77).

### Fixed
- CI 예시가 러너의 기존 자격 파일을 보존합니다. 작업 전용 자격 파일을 쓰고, Xcode Cloud에서는 기존 파일이 있으면 중단합니다(#603).
- 다운로드 범위 오류에 문제 상세 응답을 제공하고 검색의 후속 페이지 링크를 추가합니다(#598).
- MCP가 요청한 패키지의 릴리스만 반환하고, 오프라인 CLI에 온라인 자격 증명을 전달하지 않습니다(#604).

### Documentation
- Swift Registry 규격별 구현과 검증 근거, 미러 요청에 필요한 권한을 정리합니다(#597, #605).

## [0.18.2] - 2026-11-30

### Fixed
- GitHub Actions 릴리스 호출에 지원되는 브랜치 참조 문법을 사용합니다(#609).

## [0.18.1] - 2026-11-29

### Security
- 웹 빌드 도구 Vite를 GHSA-p4f5-76q4-ffq7 수정 버전으로 업데이트합니다(#618).

### Fixed
- JFrog TLS 통합 테스트가 포트 파일을 쓰는 도중 읽는 경쟁 조건을 수정합니다(#608).

### Changed
- 비활성 콘솔 호스트에 TLS와 고정 404를 제공하는 준비 설정을 추가합니다(#587).
- 릴리스 태그 진입점에서 `main`의 재사용 워크플로를 호출하고 태그 커밋, `main` CI, 서명 신원을 검증합니다(#609).
- Tailwind, Playwright, jsdom과 CI 액션을 업데이트하고 웹 CI의 Node 버전을 운영 이미지와 맞춥니다(#608, #609, #610, #613, #616, #617).

## [0.18.0] - 2026-11-25

### Fixed
- SMTP 서버를 IP 주소로 지정했을 때 SNI 이름을 생략하고 인증서의 IP 검증은 유지해 TLS 연결 실패를 수정합니다(#591).
- 운영자·구 복구 호스트의 `no-referrer`가 공통 프록시 헤더로 덮어써지지 않도록 사이트별 정책을 명시합니다(#591). 호스트 전환의 비활성 기본값과 배포 게이트는 유지합니다.
- 계정 프로필·MFA 카드의 요약·입력 영역과 간격을 시안에 맞추고 계정 화면 버튼의 최소 높이를 44px로 정리합니다(#590). 기존 이름 저장·인증 앱 설정·해제와 소유자 긴급 수단 보호는 유지합니다.
- 로그인·MFA의 여백·아이콘·카드 표면과 처리/재시도 안내를 시안에 맞춥니다(#589). 구 호스트 MFA의 다른 로그인 방법 복귀를 유지하고, 패스키 실패를 비밀번호 오류와 구분하며 복구 코드 입력의 자동 완성·자동 수정을 방지합니다.
- SSO와 비밀번호·소셜·패스키 로그인 대기 상태를 연결해 서로 다른 로그인 요청의 중복 시작을 차단하고, 떠난 화면의 늦은 SSO 응답으로 이동하지 않도록 합니다(#589). 실패한 요청은 다시 시도할 수 있습니다.
- 결제사 조회로 거절·만료가 확정되면 결제 확인의 처리 중 상태를 종료하고 키 정리를 진행합니다(#585). 거절된 기본료 확인으로 추가 자동 주문을 만들지 않으며, 사용료 미정산액과 기존 해지 상태는 보존합니다.
- 결과 불명 기본료가 있으면 수동 확인과 자동 갱신 모두 다른 기본료 주문을 만들지 않도록 공통 차단 조건을 적용합니다(#585). 기존 주문의 조회·멱등 재시도와 별도 사용량 정산은 유지합니다.

### Changed
- **운영자 전용 인증 준비** (#591): 고객과 분리된 계정·쿠키·CSRF·세션에 UV 필수 패스키 등록·로그인과 재인증 기반 초대 발급/취소를 연결합니다. 위험 정보·역할·패스키가 바뀌면 기존 세션과 재인증 challenge를 원자적으로 폐기하고 감사를 남깁니다. `ADMIN_ORIGIN` 기본값은 비활성이며 최초 최고 운영자 생성·접근 복구와 운영 배포는 후속 게이트를 따릅니다.
- **조직별 결제 확인과 이용 재개** (#585): 카드 등록 뒤 조직·금액·기간을 확인해야 구독을 시작하거나 재개합니다. 해지 시 결제 키를 삭제하고 남은 유료기간을 유지하며, 재개 전 미정산액은 새 자동결제 동의에 포함하지 않습니다. 결과 미확정 요청은 기존 주문 조회로 복구하고 조직 소유자·CSRF·결제 환경 경계를 유지합니다.
- **첫 패키지 준비 경로** (#586): 조직 생성과 패키지 생성을 분리하고 패키지 목록·토큰 빈 상태·온보딩을 준비 폼으로 연결합니다. 생성 결과 미확정 시 조회로 확인하고, 실제 패키지를 선택한 뒤 명시적으로 토큰을 발급하도록 안내합니다. 생성 후 토큰 링크를 실제 경로로 연결하고 공개 범위 라벨과 44px 최소 버튼 높이를 적용합니다.
- **명시적 패키지 발행 권한** (#586): 관리 API로 패키지를 먼저 만들고 토큰에 대상 패키지와 읽기·발행 상한을 선택합니다. 기존 토큰의 migration은 현재 존재하는 패키지로 제한하며 이후 패키지의 권한을 자동으로 추가하지 않습니다.
- **조직 작업 공간 분리** (#584): URL의 조직 ID로 콘솔 조회·이동·폼을 묶고, 전환 시 미저장 입력을 확인합니다. 세션·역할 변경을 재검증하며 인증 만료를 빈 목록과 구분합니다. 관리 API 성공·오류 응답에 private/no-store 캐시 정책을 적용하고 기존 owner 권한 경계를 유지합니다.
- **사용자 인증 호스트 이관 준비** (#583): console 재로그인·패스키 재등록 안내와 제한된 app 복구 경로를 추가합니다. SSO 초대 복귀와 언어를 보존하고, 실제 호스트 전환은 후속 검증·배포 게이트를 따릅니다.
- **호스트 인프라 전환 준비** (#582): 비활성 기본 프로필과 제한된 app 복구·admin 차단 설정을 추가하고, 전환 게이트 전 활성화를 거부합니다. 공개 별칭의 GET/HEAD 301은 유지하며 관리 API·인증 쿼리·쓰기 요청을 전달하지 않습니다. 실제 DNS·TLS 전환은 후속 검증을 따릅니다.
- **호스트 이관 계약** (#581): 공개·사용자·운영자 표면, www의 301 유지, console 패스키 재등록과 app 호환 경로, 조직 권한·결제 callback의 전환 원칙을 문서화했습니다. 60개 라우트의 목표 호스트와 출처 해시를 기록했습니다. 실제 이관은 후속 검증을 따릅니다.
- **후원 안내 페이지** (#223, #231): 결제·금액·등급·후원자 데이터 없이 준비 중 안내와 기존 문의 페이지 링크를 제공합니다. 3개 언어의 푸터 진입점을 추가하고, 준비 중 페이지는 검색 색인·사이트맵에서 제외합니다.
- **디자인 총괄 감사 보완** (#223): 인증서 상세의 제목을 실제 인증서 주체로 표시하고, 로딩·오류에는 3개 언어의 상세 제목을 유지합니다. 공개 내비게이션의 접근성 이름을 보완합니다.
- **SSO 초기 클릭 보존** (#237): 로그인 화면의 SSO 펼침 버튼을 이벤트 처리 준비 후 활성화해 화면 전환 직후 클릭이 유실되는 경합을 방지합니다. 조직 식별자 검증과 로그인 경로는 유지합니다.
- **법무 문서 탐색** (#237): 공개된 약관·개인정보처리방침·환불 정책 간 이동 링크를 시안에 맞추고 현재 문서를 표시합니다. 정본 본문과 비공개 문서의 404 동작은 유지합니다.
- **macOS 상태 이력 리소스 로딩 수정** (#237): SwiftPM 번들의 실제 리소스 디렉터리에서 공개 상태 이력을 읽어, 정상적인 빈 이력이 503으로 응답하던 문제를 수정합니다. 리소스 누락·검증 실패와 정상 빈 이력의 구분은 유지합니다.
- **조직 멤버 제목 정렬** (#571): 조직 멤버 화면과 브라우저 제목을 승인 시안의 한국어·영어·일본어 명칭으로 맞춥니다. 기존 조직 조회·초대·권한과 URL은 유지합니다.
- **검색·상태·시각 회귀** (#578): 공개 카탈로그의 제목·검색 영역·카드 여백과 빈 상태를 시안에 맞추고, GET 검색의 쿼리·페이지·직접 URL·뒤로가기 및 상세의 빈 목록·철회·요청 제한·재시도 검증을 추가합니다. 예시 목록과 실제 Registry 상세의 데이터 경계를 유지합니다.
- **컴포넌트 모션** (#579): 버튼·메뉴·선택 시트와 실제 복사 결과에 짧은 피드백을 추가합니다. 히어로 도입은 탭당 한 번·최대 1.2초로 제한하고 입력·모션 감소 설정에 즉시 정지합니다. 선택·닫기·초점 복귀를 지연하지 않으며 JS 없는 모바일 콘솔 탐색을 제공합니다.
- **문서 탐색·예제 검증** (#577): 문서 허브와 모바일 목차, 8개 문서의 고정 앵커를 추가하고 3개 언어의 패키지 식별자·CI 인증·CLI 설치 조건을 정정합니다. 격리 환경에서 실제 게시·다운로드·SwiftPM 의존성 해결과 CLI 설정·진단을 검증하며 macOS의 FoundationXML import를 플랫폼별로 처리합니다.
- **텍스트 CTA 대비** (#576): 제품 소개 hover와 보안 대시보드 링크를 기존 텍스트용 accent-ink 색으로 맞추고 밑줄 피드백을 적용합니다.
- **콘솔 초기 키 입력 보존** (#576): 모바일 메뉴는 이벤트 처리 준비 후 활성화해 느린 초기 로딩 중 키 입력이 유실되는 경합을 방지합니다.
- **문구·다국어·SEO 정렬** (#576): 근거 없는 도입 시간·캐시 적중률·절약 수치와 미구현 기능 표현을 바로잡습니다. 공개 페이지의 canonical·언어 alternate·공유 메타데이터·사이트맵을 추가하고 인증 콘솔과 예시 카탈로그의 색인을 제외합니다.
- **사용자 콘솔 메뉴·반응형 정렬** (#575): 기존 20개 메뉴를 6개 섹션으로 묶고, 좁은 화면의 아이콘 레일을 실제 링크가 있는 메뉴 시트로 바꿉니다. 활성 상세 경로·초점·작성 중 폼·세션 가드와 기존 조직 선택 의미를 보존하며 입력 폭·여백과 테마 상태를 정렬합니다.
- **공개·인증 화면 시안 정렬** (#574): 콘솔 진입 메뉴, 홈 터미널과 명령 복사·제품/측정/보안 구간, 가격 표시·공개 페이지 프레임·하단 링크 그룹, 로그인/가입 심볼·입력 간격·온보딩 진행 표시와 SSO 펼침을 적용합니다. 미구현 운영자·소셜 로그인은 활성화하지 않고 기존 인증·복구·온보딩 동작을 유지합니다.
- **공통 커스텀 드롭다운** (#573): 언어·조직·릴리스·서명·통합·초대 역할의 기본 select를 교체합니다. 키보드 탐색, 모바일 선택 시트, 긴 옵션 줄바꿈과 초점 복귀를 제공하며 기존 제출값·폼 초기화·권한 경계를 유지합니다.
- **웹 공통 디자인 기반 정렬** (#572): 승인된 Swift·Registry 심볼의 정적 배포 사본, 모바일/데스크톱 카드 여백, 공통 본문 폭과 행간을 적용합니다. 링크 색상 레이어와 CTA 대비를 바로잡고 가입 화면의 코드 블록이 좁은 화면을 밀어내지 않도록 합니다. 로고는 런타임 이미지 캐시 쓰기를 요구하지 않습니다.

### Security
- 계정 쓰기 요청에 화면의 사용자 UUID와 현재 세션의 일치를 요구합니다(#590). 다른 로그인 응답이 늦게 도착해 저장 대상이 바뀌는 상황을 차단하고, 계정 불일치 시 초안·비밀 입력을 폐기합니다. 오래된 클라이언트의 ID 없는 쓰기는 새 화면을 불러올 때까지 거부합니다.
- MCP의 전이 의존성 Hono를 4.13.18, Node adapter를 2.1.8로 갱신해 공개된 보안 수정을 반영합니다(#615). 기존 stdio 전송과 직접 의존성은 유지합니다.
- Next.js를 16.4.5로 갱신해 공식 캐시·응답 전달·이미지 판별·HttpOnly 관련 보안 수정 7건을 반영합니다(#612). 위장 이미지 타입 판별과 로그인 쿠키 경계의 회귀 검사를 추가하며 기존 디자인·권한·결제 동작은 유지합니다.
- 패키지 조회·검색·서명 상세와 발행을 현재 조직 역할·직접/Team grant·credential cap의 교집합으로 제한합니다(#586). 권한 회수·정지·만료를 재검증하고 대기 발행을 취소하며, 서비스 인증 상실 뒤 늦게 도착한 토큰 원문을 표시하지 않습니다. 게시 claim 만료는 기존 409 응답으로 유지합니다.
- 패스키에 등록 RP ID를 저장해 호스트 간 자격 재사용을 거부하고 기존 키를 보존합니다. SSO 시도의 프로토콜·시작 origin·복귀 경로를 암호문에 바인딩하며, 이관 호스트와 로그의 인증 정보 노출을 제한합니다(#583).
- 웹 distroless 런타임을 같은 Debian 13의 nossl 기반과 필요한 C++ 패키지로 구성해 불필요한 OS SSL·zlib 패키지를 제외합니다(#572). 패키지 정보·라이선스와 기존 취약점 게이트는 유지하고 Node TLS·압축·Sharp 실행을 검사합니다.

### Added
- GitHub OAuth·Google OIDC 로그인과 3개 언어의 실패·취소·추가 인증 안내를 추가합니다(#589). 공급자별 명시적 활성화가 필요하며 기존 계정을 이메일만으로 자동 연결하지 않습니다. 일회성 state·브라우저 결합·PKCE와 기존 조직 SSO·MFA 경계를 유지합니다. 실제 공급자 설정·로그인 및 운영 배포는 별도 검증이 필요합니다.
- UTC 달력 월의 조직별 사용량 청구서와 별도 확인·결제 경로를 추가합니다(#585). 재개 전후 구간은 월 100GB 포함량과 GB 올림을 공유하며, 발행액·수금액·취소액·미정산액과 실제 사용 기록 구간을 구분합니다. 해지된 유료 구독의 재개 링크와 3개 언어의 동의·환불 안내를 제공합니다.
- 조직 안의 독립 Team·멤버십, 패키지 grant와 조직 소유 서비스 계정의 API·감사·웹 관리 화면을 추가합니다(#586). 서비스 credential은 명시적 만료·회전 겹침·폐기와 원문 1회 표시를 지원하며 플랫폼 운영자 권한과 분리합니다.

## [0.17.2] - 2026-11-25

### Changed
- **로컬 빠른 시작 문서 보강** (#562, s16): metadata 작성·발행, 릴리스 metadata 확인, 검색 API, availability 확인과 Free 요금제의 비공개 발행 한도를 추가하고 macOS·Swift 6.4.2로 처음부터 끝까지 다시 실행했습니다. Swift 6.4.2에는 `swift package-registry search`가 없어 검색은 API로 안내합니다.

### Security
- Next.js 16.4.5와 Hono 4.13.18 및 @hono/node-server 2.1.8로 보안 업데이트했습니다 (#619).
- 웹 런타임에서 사용하지 않는 시스템 OpenSSL·zlib을 제거하고 TLS·압축·Sharp 검사를 추가했습니다 (#619).
- distroless cc-debian13의 zlib1g CVE-2026-76844 한 건에 2026-12-06 만료 예외를 적용하고, 읽기 전용 예외 파일과 기존 취약점·coverage 차단을 유지합니다.
- 저장소 canonical Link를 서버 관리 RepositoryMapping으로 제한하고 게시자 metadata URL은 alternate로만 출력해 저장소 신원 사칭을 방지합니다.
- 비동기 게시 처리 시 현재 인증서·신뢰 루트·서명자 정책과 토큰·조직 권한을 재검증하고 토큰 폐기 시 대기 게시를 취소합니다(#560).
- Basic 토큰 인증을 SwiftPM 프로토콜 경로로 제한하고 관리 API는 Bearer만 허용해 브라우저 자동 자격증명에 의한 CSRF를 차단합니다.
- metadata의 모든 객체에서 중복 키를 거부하고, 서명된 아카이브에 첨부하는 metadata의 서명 누락을 차단합니다(#556).

### Added
- 패키지 목록 응답에 등록 저장소와 최신 비-yank metadata 기반 canonical·alternate Link를 추가합니다(#561).
- `Prefer: respond-async` 게시에 영속 큐·상태 조회·취소와 worker 재개·재시도·스테이징 정리를 추가합니다(#560).
- 게시와 AuthGuard 보호 경로에 Basic password의 publish 토큰 인증을 추가합니다(#559).
- 권한을 반영한 패키지 검색 `GET /search`와 쿼리 파서·pg_trgm 유사 검색·페이지네이션을 추가합니다(#558).
- 레지스트리 가용성과 지원 기능(현재 빈 객체)을 알리는 `GET /availability`를 추가합니다(#557).
- 게시 metadata의 스키마 검증·JSONB 저장과 원문 릴리스 메타데이터 반환을 추가합니다(#556).

## [0.17.1] - 2026-11-05

### Fixed
- Toss 결제 상태 웹훅 본문에 eventId가 없어 400으로 거부되던 문제를 수정하고, eventId가 없으면 전송 ID 헤더로 중복을 제거합니다.

## [0.17.0] - 2026-11-05

### Added
- 가입이 닫힌 운영에서 이메일 인증된 심사 계정과 조직 owner를 멱등 생성하는 `swiftregistry admin create-owner`를 추가했습니다.
- **결제 내역 표시** (#283, s13): 조직 owner에게 최신 결제 시도 최대 24건의 기간·금액·상태를 표시하고, 빈 내역·조회 오류·결제 비활성 상태를 ko/en/ja로 제공합니다. 응답에 결제 키와 orderId를 포함하지 않습니다. 서버·웹 unit·E2E 회귀 테스트를 추가했으며 실행 검증과 캡처 확인은 대기 중입니다.
- **정기결제 자동 갱신** (#106, s12): worker가 만료된 Pro 구독을 저장된 빌링키로 다음 기간 결제합니다. 대상 선별과 외부 청구를 트랜잭션으로 분리하고, 조직 잠금 아래에서 상태를 다시 확인한 뒤 결과를 기록합니다. 실패하면 같은 orderId로 하루 한 번 재시도하고 만료 후 3일 동안 등급을 유지합니다. 해지한 구독은 결제 기간 끝까지 유지되고, 기간 안에 다시 구독하면 추가로 청구하지 않습니다. `BILLING_ENABLED=true`일 때만 job을 등록합니다. Linux swift:6.1에서 결제 테스트 27개가 통과했습니다.

### Changed
- **server 런타임 이미지에서 apt 제거** (s15): 수정판이 없는 CVE-2026-109518(HIGH)이 `apt`·`libapt-pkg6.0t64`에서 검출되어, 런타임 패키지 설치 뒤 두 패키지를 제거합니다. curl healthcheck와 사용자 생성은 그대로 동작합니다.
- **결제 운영 배선** (s15 F5): 서버 세 역할에 파일 시크릿을 전달하고 웹 공개 클라이언트 키를 빌드에 반영합니다. 배포 컨트롤러는 기존 일곱 시크릿 기록과 확장 기록을 지원합니다.
- **빌링키 암호화와 결제 정합** (#106, #107, s15): 빌링키를 AES-256-GCM(`v1:<keyId>:<base64>`)으로 저장하고 기존 평문 행은 마이그레이션 `EncryptBillingKeys`가 한 번만 암호화합니다. `BILLING_KEY_ENCRYPTION_KEY_FILE`(32바이트 키의 base64 텍스트)이 없으면 결제 기동이 실패합니다. 구독에 test/live 환경을 저장하고 갱신 job은 환경이 다른 구독을 청구하지 않습니다. 해지 커밋 뒤 Toss 빌링키 삭제를 요청하고, 웹훅 CANCELED·PARTIAL_CANCELED를 반영하며 중복·역순·불일치 이벤트는 무시합니다. 웹훅 경로에 rate limit을 적용했습니다. **롤백 주의:** 마이그레이션 적용 뒤 평문만 읽는 구버전으로 되돌리면 빌링키를 읽지 못합니다.
- **법무 문서 공개와 가격 정합** (#454, #237, s15): 약관·개인정보 처리방침·환불정책을 ko/en/ja로 공개합니다(시행일 2026-11-05, `LEGAL_PUBLISHED=false`일 때만 비공개). 요청 로케일 파일이 없을 때만 한국어로 폴백합니다. 공개 footer에 법무 링크와 사업자 정보를 넣고, 가격 페이지를 Free / Pro 월 9,900원(VAT 포함) / Enterprise(문의)로 바꿨습니다. 웹 금액은 `web/lib/pricing.ts` 한 곳에서 관리합니다.
- **온보딩 테스트 키 입력 지연 제거** (#553, s15): 키 입력 지연을 없애고(`delay: null`) `user.type`을 `click`+`paste`로 바꿔 입력당 재렌더를 한 번으로 줄였습니다. CI 부하 때 첫 테스트가 5초 제한을 넘던 문제를 다룹니다. CI web 단위 테스트는 `--maxWorkers=2`로 병렬도를 낮춰 러너 CPU 경합을 줄였습니다(timeout은 그대로).
- **법무 초안 확정값** (#454, s11): 약관·개인정보 처리방침·환불 정책의 `[확인 필요]` 7곳을 2026-11-04 결정값으로 채웠습니다(시행일 2026-12-01, 접속 기록 3개월, 국외 이전 없음, 중도 해지 시 기간 끝까지 이용·환불 없음, 결제 실패 3일 유예, 기간 내 재구독 무청구, 계정 삭제 시 공개 패키지 보존). 공개(`LEGAL_PUBLISHED`)와 en/ja 번역은 승인 대기입니다.

## [0.16.0] - 2026-11-04

0.15.0(2026-11-03, e55ad95)은 별도 섹션 없이 릴리스되어 이 섹션에 함께 적는다. 아래 항목의 "미검증" 표기는 작성 당시 기준이며, 749a67c에서 Linux XCTest 797(skip 13)·Swift Testing 550·web unit 547·e2e 85가 실패 0으로 통과했다. SAML의 실제 IdP 상호운용과 kind 실측은 여전히 미검증이다.

### Added
- **Enterprise SAML SSO** (#546): 고정 RSA 인증서 기반 SP-initiated Redirect/POST 로그인, 제한된 exclusive C14N/XML-DSig 검증, 단일 사용 10분 요청 상태와 OIDC 공통 JIT·세션 처리를 추가했습니다. 회귀 테스트를 작성했으며 빌드·테스트·IdP 상호운용은 미검증입니다. 설정은 API로 제공하며 웹 SAML 폼은 추가하지 않았습니다.
- **Enterprise 자체 설치** (#125, #129, #545): Compose 결제 비활성 고정·설정 전달, 메일 없는 관리자 1회 복구 링크, Helm web workload와 폐기형 kind publish/resolve 스크립트, 태그 릴리스 이미지 OIDC 서명·검증·SPDX SBOM 단계를 추가했습니다. SMTP 제공자에 STARTTLS/implicit TLS, 인증서·호스트 검증, TLS 이후 PLAIN/LOGIN 인증과 MIME 인코딩을 추가했습니다. 빌드·테스트·배포 실측은 실행하지 않았습니다.

- **조직 OIDC SSO** (#546): Enterprise owner 설정, RS256/ES256·PKCE·state·nonce 검증, 조직 JIT 가입, SSO 강제와 owner 비밀번호+TOTP 비상 접근, SSO 화면과 로컬 Keycloak 재현 스크립트를 추가했습니다. SAML의 제한된 프로파일 구현은 위 항목을 참고하세요. 빌드·테스트·실측·스크린샷은 실행하지 않았습니다.

- **관측·알림·연동** (#289, #548, #549, #392): UTC 일별 다운로드 링크 집계·보안 현황과 4개 대시보드 화면, 저장된 Package.resolved 기반 OSV 예약 검사(기본 비활성), 서명 웹훅·재시도·이메일 알림 설정, 조직 `mirror:admin` Bearer 인증과 MCP 미러 생성을 추가했습니다. 빌드·테스트·스크린샷 검증은 아직 실행하지 않았습니다.

- **패키지·서명 관리** (#233, #550): 조직 패키지 목록·버전·이름 확인 visibility 변경, 로컬 CSR 기반 365일 인증서 발급과 별도 CA 신뢰 승인, 인증서 상세·공개 JSON CRL·공개키 단위 영구 폐기를 추가했습니다. CA 파일 구성·교체 운영 문서를 포함하며 빌드·테스트·스크린샷 검증은 아직 실행하지 않았습니다.

- **계정·팀 관리** (#289, #547): 7일 1회 초대, 프로필·비밀번호·조직 설정·삭제 보호, TOTP와 복구 코드, WebAuthn 패스키 API 및 계정·팀 화면을 추가했습니다. TOTP 확정 시 기존 세션을 폐기하며 비밀번호 로그인은 코드 검증 전 세션을 발급하지 않습니다. 이 변경의 빌드·테스트·스크린샷 검증은 아직 실행하지 않았습니다.

- **계정 메일 제공자** (#545): `MAIL_PROVIDER=ses|smtp|mailpit|disabled`(기본 disabled). SES를 고르면 비밀번호 재설정과 이메일 인증 메일이 실제로 발송됩니다. 같은 사용자와 용도로는 10분에 한 번, 1시간에 5번까지만 보냅니다(익명 재요청으로 기존 링크를 계속 무효화하지 못하게 함). 검사와 발급은 advisory lock으로 직렬화합니다. `smtp`는 STARTTLS/implicit TLS와 TLS 이후 PLAIN/LOGIN 인증을 지원합니다(실행 검증 대기).

- **법무 문서 초안** (#454, #237): 이용약관, 개인정보처리방침, 환불 정책 초안을 `/legal/{terms,privacy,refund}`에 두었습니다. `LEGAL_PUBLISHED=true`가 아니면 404이며 운영자 승인 전까지 공개하지 않습니다.

- **요금제와 사용량 기반** (#105, #108, #109, #551, #552): Free, Pro, Enterprise 한도와 구독 스키마를 추가했습니다. 다운로드 링크를 발급할 때 전송량을 10분 단위 멱등 키로 기록하고, 기록이 실패하면 링크를 주지 않습니다. 게시할 때 private 패키지 수와 저장 한도를 검사하고, 해지한 구독은 Free 한도로 돌아갑니다. worker가 advisory lock과 체크포인트로 월별 사용량을 집계합니다.

- **토스 자동결제(테스트 키)** (#106, #107, #110, #283, #451): 빌링키 발급, 결정적 주문 ID 첫 결제, 웹훅 HMAC 검증과 eventId 중복 처리, 실데이터 결제 화면과 checkout 고지를 추가했습니다. `BILLING_ENABLED=true`가 아니면 결제 라우트는 503이고, live 키는 `BILLING_ALLOW_LIVE` 없이 기동을 거부합니다.

- **팀 초대, 계정 설정, TOTP, 패스키** (#289, #547): 7일 1회 초대 링크, 조직과 계정 설정, 비밀번호 변경 시 다른 세션 폐기, TOTP 2단계 인증(복구 코드 10개, 같은 step 재사용 거부, 5회 실패 시 대기 로그인 폐기), WebAuthn 패스키 등록과 로그인을 추가했습니다.

- **패키지 관리와 서명 CA** (#233, #550): 패키지 목록과 관리 화면, 이름 재입력으로 확인하는 visibility 변경(요금제 한도 검사), CSR 업로드로 레지스트리 CA가 1년 코드 서명 인증서를 발급(P-256, subject 고정), owner 명시 승인으로 CA를 신뢰 루트에 추가, 인증서 폐기와 CRL, 이전 CA로 발급한 인증서 검증을 추가했습니다. 운영 절차는 `docs/operations/signing-ca.md`.

- **분석, 보안 대시보드, 알림과 조직 웹훅, MCP 미러 요청** (#289, #548, #549, #392): 다운로드 링크 발급 기준 일별 분석, 감사·세션·토큰·미서명 비율·OSV 취약점(기본 꺼짐)을 보는 보안 화면, HMAC 서명·SSRF 차단·지수 백오프 웹훅, 이메일 알림 설정, `mirror:admin` 토큰으로 MCP `import-request`를 추가했습니다.

- **조직 SSO(OIDC)** (#546): Enterprise 조직은 OIDC(authorization code + PKCE, RS256/ES256 id_token, email_verified 필수)로 로그인할 수 있습니다. 처음 로그인한 사용자는 조직 멤버로 생성되고 `(조직, issuer, sub)`로 연결됩니다. SSO 강제와 owner 비상 경로(비밀번호+TOTP)를 지원합니다. SAML의 제한된 프로파일 구현은 위 항목을 참고하세요. 로컬 Keycloak 실측 스크립트 `scripts/sso-keycloak-proof.sh`.

- **Enterprise 자체 설치** (#125, #129): Compose 프로파일과 설치 문서, 메일이 없을 때 쓰는 `swiftregistry admin reset-password --email` 관리자 복구, Helm web 워크로드, 태그 릴리스에서 이미지 cosign 서명·검증과 SPDX SBOM 첨부, kind 실측 스크립트 `scripts/enterprise-kind-proof.sh`를 추가했습니다. SMTP 제공자는 TLS 전용으로 추가했으며 실행 검증 대기입니다.

### Security
- **SSO JIT와 신뢰 설정 강화**: SSO로 만든 계정에 IdP 주장만으로 이메일 인증을 부여하지 않고, SSO를 강제하는 다른 조직의 멤버는 이 조직 IdP로 로그인하지 못하며, IdP 신뢰 설정이 바뀌면 기존 SSO 연결을 지웁니다. 메일이 꺼져 있고 DB가 없는 구성에서 복구 확인 경로는 닫힙니다.
- **SSO 계정 탈취 방지와 미러 권한 축소**: SSO는 같은 이메일의 기존 로컬 계정에 자동 연결하지 않습니다. 레거시 `admin` 토큰과 기본 조직 토큰은 `mirror:admin`을 포함하지 않습니다.
- **레지스트리 CA 체인의 조직 경계**: 레지스트리 CA로 이어지는 서명은 게시 조직에 등록·승인된 인증서일 때만 받아들입니다. 공개 CRL에는 레지스트리 CA가 발급한 인증서만 싣고 해석할 수 없는 행은 건너뜁니다.
- **2단계 인증과 초대 강화** (#547, #289): TOTP 실패 횟수를 사용자 단위로 누적해 5회면 15분 잠그고(대기 로그인을 다시 받아도 유지), 패스키 등록과 TOTP 설정은 현재 비밀번호를 다시 확인하며 추가 시 안내 메일을 보냅니다. 초대 수락은 이메일 인증을 마친 계정만 할 수 있습니다.
- **결제 기간 기반 등급 판정**: 결제한 기간이 끝났거나 해지한 구독은 상태와 관계없이 Free 한도로 판정합니다. 미납 구독은 이미 결제한 기간 안에서만 등급을 유지합니다. 서명 URL을 주는 HEAD 요청도 전송량에 집계합니다.
- **게시 크기를 포함한 저장 한도, HEAD 다운로드 미집계**: 저장 한도는 기존 합계에 이번 아티팩트 크기를 더해(오버플로 거부) 검사하고, HEAD 요청은 전송량에 넣지 않습니다.
- **운영 가입 기본 차단** (#544): 운영 환경은 `SIGNUP_ENABLED=true`일 때만 가입 API와 가입 화면을 엽니다. 설정이 없으면 API는 403을, 화면은 안내 문구를 반환합니다. 개발과 테스트 환경은 `false`가 아니면 열려 있습니다.

## [0.14.2] - 2026-11-02

### Fixed
- **SwiftPM 아카이브 다운로드 실패** (#535): SwiftPM이 303을 따라가며 레지스트리 토큰을 서명 URL 요청에 함께 보내면 MinIO가 400을 반환했습니다. 아티팩트 호스트가 `Authorization`을 제거하므로 토큰이 스토리지까지 전달되지도 않습니다.
- **미러 쓰기와 소유자 변경의 경합** (#536): 미러 쓰기가 조직 소유자 잠금을 잡고 권한을 확인합니다.

### Security
- 웹 개발 도구의 `minimatch`를 11.0.1로 고정했습니다 (#542).

## [0.14.1] - 2026-11-02

### Fixed
- **SwiftPM 해소 실패** (#535): 릴리스 메타데이터의 `publishedAt`에 소수 초가 있으면 SwiftPM 6.1이 응답을 거부해 패키지를 해소하지 못했습니다. 초 단위로 보냅니다.

## [0.14.0] - 2026-11-01

`v0.13.0` 이후 `main`에 머지된 변경입니다. 운영 하드닝(Phase 14)을 담습니다. 근거는 머지된 PR의 제목과 본문입니다.

### Added
- **요청 제한** (#397): Redis 원자 카운터로 레지스트리 요청 한도를 적용합니다.
- **대시보드 CSRF와 CORS** (#403): 상태 변경 요청에 CSRF 토큰을 요구하고 CORS 출처를 명시 목록으로 제한합니다.
- **비공개 아카이브 서명 URL** (#418): 운영의 비공개 아카이브를 서명된 S3 URL로 리다이렉트합니다. 별도 호스트 `ARTIFACT_HOST`가 필요합니다.
- **아티팩트 GC 준비** (#438): 게시를 펜싱하고 삭제 claim을 기록합니다. 운영 활성화는 별도 절차입니다.
- **감사 결과 기록** (#483): 감사 이벤트에 불변 결과를 남깁니다.
- **릴리스 철회·복원과 서명자 승인** (#494): 소유자의 철회·복원 경로와 서명자 승인 요청을 추가합니다. 차단된 서명자의 등록 요청을 소유자가 승인하면 해당 키의 CMS 게시가 허용되고, 반려하면 차단이 유지됩니다.
- **통합 배포** (#443, #527): 기록, 확인, 기동, 스모크, 되돌리기를 한 잠금 안에서 수행하고 이미지 ID와 볼륨 이름을 고정해 복구합니다.
- **non-root 전환** (#529): 배포 잠금 안에서 MinIO와 Caddy 볼륨을 UID 10001로 전환합니다.

### Changed
- JFrog 점검이 검증된 HTTP 프록시를 거치고 no-outbound 모드에서 차단됩니다 (#401, #410).
- 로그 출력 경계에서 자격 증명을 가립니다 (#400).
- CI에 잠금 파일과 이미지 취약점 스캔을 연결했습니다.

### Fixed
- 고정한 MinIO의 중복 인가 오류 응답을 패치하고 curl, Go, go-jose, compress를 올렸습니다 (#419, #493, #417).

### 업그레이드 주의
- 운영 환경에 `ARTIFACT_HOST`가 필요합니다. DNS 레코드를 먼저 준비합니다.
- 이 버전의 첫 배포는 `NONROOT_TRANSITION_SNAPSHOT_DIR`를 지정한 전환 배포여야 합니다. 전환 뒤 이전 버전으로 되돌리는 배포는 금지합니다.

## [0.13.0] - 2026-10-14

`v0.12.0` 이후 `main`에 머지된 변경입니다. MCP 서버와 에이전트 스킬(Phase 11)을 담습니다. 근거는 머지된 PR의 제목과 본문입니다.

### Added
- **MCP 서버 `mcp/`** (#388, #99): AI 에이전트가 쓰는 Model Context Protocol 서버(TypeScript, stdio)입니다. 도구 9종의 이름·모드·입력과
  출력의 스키마는 `contracts/mcp/<이름>.json` 이 정본이고, 서버는 입력을 부르기 전에, 출력을 돌려주기 전에 그 스키마로 검증합니다.
- **오프라인 도구 7종** (#391, #394, #100, #101): 네트워크와 토큰을 쓰지 않습니다.
  - `setup-instructions`, `generate-registries`, `generate-mirrors` 는 서버만으로 동작합니다. 생성물에 토큰을 넣지 않습니다.
  - `ci-snippet`, `no-github-check`, `analyze-graph`, `signing-doctor` 는 설치된 `swiftregistry` CLI 를 불러 그 결과를 돌려줍니다
    (CLI 가 없으면 설치를 안내하는 오류를 냅니다). `analyze-graph`·`signing-doctor` 는 받은 텍스트를 임시 프로젝트에 두고
    별도의 빈 `HOME` 으로 실행합니다. `no-github-check` 도 임시 패키지를 검사하지만, `ci-snippet` 과 함께 서버의 `HOME` 을
    상속합니다. `signing-doctor` 는 넘겨준 신뢰 루트만 씁니다.
- **온라인 도구 `package-info`** (#394, #101): 레지스트리의 읽기 API 로 패키지의 받을 수 있는 버전 목록이나 릴리스 하나의 메타데이터를
  조회합니다. 주소는 `REGISTRY_BASE_URL`(`https` 만), 토큰은 `SWIFTREGISTRY_TOKEN` 에서 읽습니다. 토큰은 `Authorization` 헤더로만
  보내고 결과·오류 문구에 넣지 않으며, 리다이렉트를 따라가지 않습니다. 응답은 읽기 API 명세의 모양과 맞는지 통째로 검증하고,
  요청에는 30초의 기한과 4MiB 의 본문 상한이 있습니다. 격리된 실제 Registry API의 비공개 시험 패키지에 stdio로 접속해 버전 목록·릴리스 조회와 잘못된 토큰 거부를 확인했습니다.
  **운영 레지스트리·외부 서비스 호출은 미검증입니다.**
- **CLI 의 기계 판독용 출력**: `swiftregistry ci generate --json`(#390), `swiftregistry analyze --json`(#393). MCP 도구가 CLI 의 결과를
  그대로 돌려주는 데 씁니다.
- **에이전트 스킬 6종 `agent-skills/`** (#396, #103): Xcode 설정, 레지스트리 이전, JFrog 연결, 서명 인증서, CI 진단, 공개 호스트
  검증의 절차를 실제 CLI 의 명령·옵션과 MCP 도구에 맞춰 적었습니다. 종료 코드 0 이 성공을 뜻하지 않는 경우(`resolve-test` 의 건너뜀,
  `jfrog test-auth` 의 2, `mirror check` 의 정책별 통과)와 CLI 가 지원하지 않는 구성을 함께 적었습니다.
- **MCP 문서** (#395, #102): `mcp/README.md`(도구 표, 에이전트 연결 예시), `mcp/.env.example`.

### Known limitations
- **`import-request` 는 아직 지원하지 않습니다.** 관리 API 가 대시보드 세션으로만 인증하기 때문이며(#392), 도구를 부르면 대시보드에서
  요청하라는 안내를 돌려줍니다.
- MCP 서버는 패키지로 배포하지 않습니다. 저장소에서 빌드해 `node mcp/dist/src/index.js` 로 연결합니다.

### Changed
- CI 의 `mcp` job 은 `corepack` 으로 pnpm 을 준비합니다(#389).

### Fixed
- **배포가 바뀐 Caddyfile 을 반영하지 못하던 문제**: `scripts/deploy-prod.sh up` 은 Caddy 를 reload 만 했는데,
  `git checkout` 이 파일을 새로 만들면 컨테이너는 옛 파일을 계속 봅니다. `v0.12.0` 배포에서 레지스트리 호스트의
  `/api/integrations` 차단이 이렇게 빠졌고(Caddy 를 재시작해 반영했습니다), 이제 Compose 가 파일 하나가 아니라 `infra/caddy`
  디렉터리를 마운트해, 교체된 파일이 컨테이너에 그대로 보입니다. **다음 배포에서 Caddy 컨테이너가 한 번 다시
  만들어집니다**(인증서는 볼륨에 남습니다).
- **스모크의 «통합 API 차단» 항목**: POST 만 받는 경로를 GET 으로 확인해, 차단이 빠져도 통과했습니다. POST 로 확인하고
  같은 요청이 app 호스트에서는 401 인지도 함께 봅니다.

## [0.12.0] - 2026-10-13

`v0.11.0` 이후 `main`에 머지된 변경입니다. CI·CD 통합(Phase 10)을 담습니다. 근거는 머지된 PR의 제목과 본문입니다.

### Added
- **CI 스니펫 생성기** (#378, #379, #92, #93): 레지스트리 설정·인증·서명 점검·의존성 해석·공개 호스트 검사를 한 번에 하는
  CI 설정을 만듭니다(Xcode Cloud 의 스크립트는 의존성을 해석하지 않고 커밋된 `Package.resolved` 를 진단합니다). GitHub Actions, GitHub Enterprise Server, Jenkins, GitLab CI, Bitrise, fastlane, Xcode Cloud 를
  지원하고, 인증은 토큰(`SWIFTPM_REGISTRY_TOKEN`)과 netrc(`SWIFTPM_NETRC_DATA`) 가운데 고릅니다. 시크릿 값은
  생성물에 들어가지 않고 변수 참조로만 나타납니다(생성기는 시크릿 값을 입력으로 받지 않습니다). 레지스트리 URL·스코프·경로
  같은 입력은 생성물에 그대로 적힙니다. 생성물마다 «주의 사항»이 함께 나옵니다. Xcode Cloud 의 스크립트는 Xcode 프로젝트
  디렉터리(`xcodeProjectPath`, `--xcode-project-path`)의 `ci_scripts/` 에 놓이고, 생략하면 저장소 루트입니다.
- **스니펫 API `POST /api/integrations/snippets`** (#380, #94): 세션 인증. 요청 본문은 4 KiB 까지입니다. 본문을 디코드할 수
  없으면(JSON 이 아님, 필수 필드 누락, 모르는 플랫폼·인증 방식) 400 입니다. 디코드된 값이 검증에서 걸리면 422 이고, 어느 입력인지는 problem 의 `type`(`urn:swiftregistry:problem:ci-snippet:<식별자>`)으로 알립니다(#382).
  주의 사항에는 바뀌지 않는 `code` 와 `parameters` 가 함께 옵니다(#382).
- **CLI `swiftregistry ci generate`** (#381, #95): 네트워크 없이 같은 생성기를 부릅니다. 본문은 표준 출력, 주의 사항은
  표준 오류로 냅니다. `-o <디렉터리>` 를 주면 파일로 쓰며, 이미 있는 파일은 `--force` 없이는 덮어쓰지 않습니다. 출력 디렉터리 자체와 그
  아래에 만드는 디렉터리·파일이 심볼릭 링크이면 따라가지 않고 거부합니다(출력 디렉터리 경로의 앞쪽 구성 요소는 따라갑니다).
- **대시보드 스니펫 화면** (#382, #96): `/dashboard/integrations/snippets`. 플랫폼과 옵션을 고르고 미리보기를 파일별로
  복사합니다. 주의 사항과 입력 오류를 ko·en·ja 로 보여 줍니다.
- **CI·통합 가이드** (#384, #97): `docs/ci-integration.md`.

### Changed
- **레지스트리 호스트의 관리 경로 차단** (#380): `infra/caddy/Caddyfile` 이 레지스트리 호스트에서 `/api/integrations` 를
  차단합니다(관리 API 는 `app` 호스트에서만). 배포 스모크가 이것을 확인합니다.
- **CI 러너** (#383): CI 의 모든 job 이 self-hosted `pr-ci` 러너에서 돕니다(Dependabot PR 과 의존성이 바뀐 실행 포함).
  GitHub 호스팅 러너에 남는 것은 릴리스 워크플로와, fork PR 을 실패시키는 `ci-success` job 뿐입니다(fork PR 의 코드가
  self-hosted 러너에 배정되지 않게 하려는 예외). 리뷰 전의 의존성 코드가 공유 러너에서 실행되는 위험을 받아들인
  결정이며 `AGENTS.md` 에 적혀 있습니다.

### Fixed
- **README 의 공개 호스트 검사 명령** (#378): 존재하지 않는 `doctor --deny-public-host` 를
  `mirror check --deny-public-host` 로 고쳤습니다.

## [0.11.0] - 2026-10-12

`v0.10.0` 이후 `main`에 머지된 변경입니다. 패키지 서명과 인증서 거버넌스(Phase 9)를 담습니다. 근거는 머지된 PR의
제목과 본문입니다.

### Added
- **서명 도메인과 검증기** (#368, #86): `SigningCertificate`·`TrustRoot`·`CertificateVerifier`. 폐기·차단, 유효기간,
  코드 서명 용도, 신뢰 루트까지의 체인, 만료 임박을 판정합니다. 폐기·차단은 공개키 지문(`publicKeyFingerprint` —
  키 비트열의 SHA-256)으로 조회합니다.
- **인증서·신뢰 루트 관리 API** (#370, #87): `/api/orgs/{id}/signing/certificates`(등록·조회·상태 변경),
  `/api/orgs/{id}/signing/trust-roots`(등록·조회·삭제). 쓰기는 owner 전용이고 조직당 인증서 200개·신뢰 루트 50개까지입니다.
- **publish 의 서명 수용과 검증** (#371, #88): SE-0391 의 `cms-1.0.0` 서명(ECDSA P-256, SHA-256)을 받아 조직의 신뢰
  루트로 검증하고 릴리스와 함께 저장합니다. 서명 상태는
  `GET /api/orgs/{id}/packages/{scope}/{name}/releases/{version}/signature` 로 조회합니다. 서명은 8 KiB 까지입니다.
- **패키지별 허용 서명자 정책** (#372, #88): `GET`·`PUT`·`DELETE /api/orgs/{id}/packages/{scope}/{name}/signing-policy`.
  서명 필수 여부(`requireSignature`), 허용 서명자(`allowedSigners` — 인증서 응답의 `publicKeyFingerprint`), 위반 시
  `warn`(게시하고 감사에 기록) 또는 `reject`(403). 정책이 없는 패키지의 게시는 이전과 같습니다.
- **CLI `swiftregistry signing doctor`·`trust install`** (#373, #89): `signing doctor` 는 인증서·체인을 서버와 같은
  검증기로 진단합니다(`--intermediate`, `--trust-root`, `--trust-directory`, `--json`. 거부면 실패 종료, 만료 임박은 경고).
  `trust install` 은 CA 인증서를 SwiftPM 신뢰 루트 디렉터리에 DER 로 설치합니다(`--directory`).
- **대시보드 서명 화면** (#374, #90): `/dashboard/signing`(요약, 만료 경고, 패키지 서명 정책),
  `/dashboard/signing/certificates`, `/dashboard/signing/trust-roots`, 릴리스 서명 상태. ko·en·ja.

### Changed
- **프로덕션의 MinIO·mc 이미지 출처** (#369): Docker Hub 의 `minio/minio`·`minio/mc` 가 사라져, 이 저장소의 GHCR
  미러에서 받습니다. 고정한 다이제스트는 **상류와 다릅니다**(미러는 단일 플랫폼 매니페스트라 값이 달라집니다) —
  같은 이미지임은 레이어 목록의 일치로 확인했습니다(`docker-compose.prod.yml` 의 주석). 배포할 때 MinIO 컨테이너가
  다시 만들어집니다(데이터 볼륨은 그대로).
- **발행할 수 있는 버전 문자열의 길이** (#371): 256자까지입니다(다운로드 응답 헤더의 크기를 묶기 위함).

### Security
- 서명 검증과 릴리스 저장 사이에 서명 키가 폐기·차단되거나 신뢰 루트가 바뀌면 저장하지 않습니다(409). 패키지 서명
  정책은 저장 트랜잭션 안에서 **다시 평가**합니다 — 바뀐 정책이 그 게시를 거부하면 저장하지 않고(403), 여전히
  허용하거나 `warn` 이면 저장합니다(정책이 바뀌었다는 사실만으로 중단하지는 않습니다). 저장 트랜잭션은 서명 관리의
  쓰기와 같은 잠금으로 직렬화됩니다(#371, #372).
- 서명 관리의 쓰기 경로는 권한을 확인한 뒤에 본문을 읽습니다 — 권한이 없으면 입력과 무관하게 404 입니다(#372).

### Known limitations
- registry attestation(레지스트리의 증명)은 아직 만들지 않습니다. 화면과 API 는 «제공되지 않음»으로 구분만 합니다.
- `trust install` 은 로컬 파일만 받습니다(레지스트리에서 신뢰 루트를 가져오지 않습니다).
- `signing doctor` 는 폐기·차단 상태와 플랫폼 기본 신뢰 루트를 보지 않습니다.

## [0.10.0] - 2026-10-12

`v0.9.0` 이후 `main`에 머지된 변경입니다. JFrog Artifactory 연동(Phase 8)과 호스트 밖 백업·운영 런북을 담습니다.
근거는 머지된 PR의 제목과 본문입니다.

### Added
- **JFrog 설정 생성기** (#358, #80): 저장된 연결에서 `registries.json`·`mirrors.json`을 만듭니다. 기존 구성의 다른 scope·
  매핑·미지 키는 보존하고 JFrog 항목만 갱신합니다. 출력에 토큰은 없습니다.
- **JFrog 통합 API** (#359, #81): `/api/orgs/{id}/integrations/jfrog`의 생성·조회·수정·삭제, 연결 점검(`test-connection`),
  동기화 자리(`sync`). 연결 점검은 이름이
  가리키는 주소를 전부 검증하고 검증한 주소에만 연결합니다. 판정은 2xx(도달), 401(인증 실패), 403(권한 없음)을 구분합니다.
- **CLI `swiftregistry jfrog`** (#362, #82): `generate-config`(설정 파일을 백업하고 병합, 실패하면 되돌림. `--mirror`,
  `--xcode`), `test-auth`(종료 코드 0·1·2), `sync`(자리만 둔 명령).
- **`doctor`의 JFrog 식별** (#364, #83): 레지스트리 URL로 JFrog 백엔드를 식별하고, `--check-connection`으로 연결을
  점검합니다. 토큰은 `--token-env`와 `--token-host`(호스트[:포트])를 함께 줬을 때 호스트와 포트가 일치하는 레지스트리에만
  보냅니다. `mirrors.json`이 깨졌거나 매핑이 비어 있으면 보고합니다.
- **대시보드 JFrog 통합 화면** (#365, #84): `/dashboard/integrations/jfrog` — 폼, 연결 점검, 생성된 설정 미리보기
  (`GET …/integrations/jfrog/{integrationId}/config`), 동기화 자리 섹션. ko·en·ja.
- **호스트 밖 백업** (#360, #116): `scripts/backup-prod.sh`(PostgreSQL 덤프와 아티팩트를 S3로), `scripts/restore-drill.sh`
  (빈 환경에 복원해 대조), systemd 타이머, 버킷·IAM·감시(최신 성공 백업이 오래되면 알림)를 만드는 CloudFormation 템플릿.
- **운영 런북과 DDNS** (#363, #117): `docs/operations/runbook.md`, Route 53 레코드를 갱신하는 타이머 유닛과 그 전용
  IAM 사용자 템플릿(지정한 이름의 A 레코드 갱신만 허용).

### Changed
- **`doctor`가 한 디렉터리의 Xcode 워크스페이스·프로젝트를 전부 진단합니다** (#364). 이전에는 첫 번째 하나만 보았습니다.
  산출물 열거는 `analyze`·`mirror check`와 같은 규칙을 씁니다.
- **워크스페이스 멤버 해석** (#364): 프로젝트 참조를 감싸는 그룹 기준으로 해석하고, Xcode가 쓰는 형태가 아닌
  워크스페이스데이터는 해석하지 않습니다(그 경우 어떤 프로젝트도 검사에서 제외하지 않습니다). `analyze`·`mirror check`에도
  적용됩니다.
- **공개 소스 호스트 판정** (#364): 끝에 점이 붙은 호스트 표기(`github.com.`)를 같은 호스트로 봅니다.

### Fixed
- **아티팩트가 0개일 때 백업이 실패하던 문제**와 버전이 켜진 버킷에서 필요한 읽기 권한 누락 (#361).

## [0.9.0] - 2026-10-11

`v0.8.0` 이후 `main`에 머지된 변경입니다. 저장소를 조직으로 옮긴 뒤의 복구(CI, 보안 갱신, 시크릿 전달 방식,
작업 지침)와 그 전에 머지된 공개 웹·대시보드 작업을 담습니다. 근거는 머지된 PR의 제목과 본문입니다.

### Added
- **공개 웹 — 마케팅 페이지** (#231): 제품(#241), 유스케이스(#242), 보안·신뢰(#243), 문의(#244), 배포 모델 비교(#245),
  JFrog 연동(#246) 페이지. 아직 없는 기능은 로드맵으로 구분해 적었습니다.
- **공개 웹 — 문서** (#236): 레지스트리 개념과 `/docs` 진입점(#256), 마이그레이션(#254), Xcode 설정(#255), CI 설정(#258),
  문제 해결(#259), 레지스트리 HTTP API(#260), 설정 도우미(#261), 문서 사이드바(#257).
- **공개 웹 — 상태 화면** (#237): 커스텀 404(#253)와 런타임 에러 바운더리(#262).
- **SE-0378 `POST /login`** (#276): 기본 `swift package-registry login`과 호환됩니다.
- **대시보드 실데이터 연동** (#222): 로그인·로그아웃 세션(#278), 조직(#279), 조직 소유 패키지 목록 API와 화면(#280),
  API 토큰 목록·폐기(#285), 스코프·감사 로그(#288).
- **세션으로 인증한 owner의 최초 API 토큰 발급 경로** (#281, #277).
- **JFrog 연결 도메인 모델과 URL 검증** (#291, #79).
- **온프레미스 프로덕션 스택** (#315): compose, Caddy(자동 TLS), 스모크 테스트, DDNS 스크립트, 배포 래퍼 `scripts/deploy-prod.sh`.
- **시크릿 `*_FILE` 규약** (#350, #320): 서버가 `DATABASE_URL`·`TOKEN_HASH_PEPPER`·S3 자격증명을 파일에서 읽을 수 있습니다.
  `<이름>_FILE`이 지정됐는데 읽을 수 없으면 환경변수로 넘어가지 않고 기동을 멈춥니다.
- **로컬 publish/resolve 빠른 시작 문서** (#284, #225), 레지스트리 계약에 publish 경로 추가(#274).
- **배포 티어 계약** `docs/operations/pipeline-tiers.md` (#353)와 조직 이전·백로그 해소 계획 문서(#338).

### Changed
- **공개 웹 디자인 리프레시** (#234): FAQ(#247), 상태(#248), 요금(#249), 랜딩(#250), 패키지 카탈로그(#251),
  패키지 상세(#252). 인증·온보딩 셸 분리와 로그인·가입 화면(#286, #235), 인증 앱 셸의 사이드바(#287, #230).
- **저장소 위치**: `object-so/swiftregistry-io`로 옮겼습니다(#302). 저장소 주소 문자열을 고치고 공개 웹의 저장소 링크를
  제거했습니다(#337).
- **CI 러너**: 개인 장비의 전용 러너(#294)를 거쳐 조직 러너로 옮겼습니다(#332). PR CI는 프로덕션 호스트가 아닌 러너에서만
  돌고 릴리스는 GitHub 호스팅 러너에서 돕니다(#340). Dependabot PR과 의존성·이미지·워크플로 파일이 바뀐 실행은 GitHub
  호스팅 러너에서 돕니다(#336, #341). 옛 러너 자산은 삭제했습니다(#341).
- **CI 검증 범위**: Dockerfile 빌드 검증(#272), DB 통합 테스트용 postgres 서비스(#269), S3 통합 테스트용 MinIO(#275),
  `swiftformat --lint`(#290)와 규칙 시간 초과 시의 제한적 재시도(#316).
- **서버 런타임 이미지**를 `swift:6.1-slim`으로 바꿨습니다(#314, 4.87GB → 806MB).
- **작업 지침**: `AGENTS.md`를 현재 작업 방식으로 교체했습니다(#353). 그 전의 갱신은 #295, #321, #327.
- **변경 기록**: `v0.8.0` 이후 비어 있던 이 문서를 채웠습니다(#355).
- **의존성**: next 16.4.0(#333), react·react-dom 19.3.0을 같은 버전으로 고정(#342), Playwright 1.63.0과 CI 브라우저
  이미지(#349), vitest(#263, #328), tailwindcss(#300, #347), `@vitejs/plugin-react`(#335), testing-library(#344, #348),
  `actions/setup-node`(#282), `pnpm/action-setup`(#343).

### Fixed
- **공개 페이지의 사실 관계** (#265): 상태 페이지의 가공된 가동률을 없애고, 패키지 카탈로그의 예시 데이터를 예시라고
  밝혔습니다.
- **스코프 예약어** (#325, #322): 루트 라우트와 겹치는 스코프 이름을 거부합니다.
- **프로덕션 compose** (#323): 이미지 다이제스트를 멀티아치 인덱스로 고정하고, 배포에 `sudo`가 필요 없게 했습니다.
- **MinIO 부트스트랩** (#324): 사람용 출력을 파싱하다 현재 자격증명을 끊으려던 문제를 고쳤습니다.
- 죽은 설정과 오래된 문서 정리(#267).

### Security
- **fail-closed 게이트** (#266): 앱 호스트 미들웨어, 그리고 `readyz`가 Redis·S3 상태를 반영합니다.
- **아티팩트 저장을 조건부 PUT(write-once)으로** (#326, #318): 같은 키에 다시 쓰는 것을 막습니다.
- **프로덕션 시크릿을 컨테이너 environment 대신 파일로 전달** (#351, #320): `docker inspect`에 평문이 남지 않습니다.
  시크릿은 내용별 개정판 파일로 공개되고, 바뀐 시크릿을 쓰는 서비스만 다시 만들어집니다. 배포는 한 번에 하나만 돕니다.
- **서드파티 action과 컨테이너 이미지를 커밋 SHA·다이제스트로 고정** (#339).
- **리뷰 전의 의존성 코드를 공유 self-hosted 러너에서 실행하지 않음** (#336, #341).
- postcss 취약점 수정(#267, #226). 런타임 범위의 Dependabot 경고는 0건입니다(2026-10-10 기준).

## [0.8.0] - 2026-07-04

### Added
- **CLI `swiftregistry mirror check` — no-github-required CI 게이트** (#76): 해석된 의존성(`Package.resolved`)이 공개
  소스 호스트(github.com 등)에 의존하는지 **읽기 전용**으로 진단합니다. `--deny-public-host`는 공개 호스트 의존을
  (미러 해소 여부와 무관하게) 전부 위반으로, `--fail-on-registry-miss`는 미러로 해소되지 않는 공개 호스트 의존만
  위반으로 봅니다. 미러 매핑은 `--mirror-map <json>`(오프라인 파일; API는 DB에서 같은 `MirrorMap`을 구성)으로 주입하고,
  위반이 있으면 종료 코드 1로 파이프라인을 실패시킵니다. 사람이 읽는 리포트 기본, `--json`으로 기계 판독 출력. 판정은
  #72 위반 엔진(`MirrorDiagnostics`)을 재사용하고 CLI는 종료 코드·출력 포맷만 정합니다. **fail-closed** 게이트 —
  발견된 모든 `Package.resolved` 위치(mixed root의 SwiftPM+Xcode)를 필수 검증하고, lockfile이 없거나 `pins` 섹션이 없거나
  (`{"version":3}`) 원격 pin URL이 파싱 불가·자격증명 포함(`ghp_…@github` 등 http userinfo)이면 통과시키지 않습니다(자격증명
  값은 미노출). 동일 의존은 정규 URL 기준 1회만 계수합니다. 새 `MirrorMapFile` 파서로 매핑 파일을 읽습니다(`analyze`와 위치
  탐지 헬퍼 공유).
- **미러 프로필 CRUD·no-github-required 진단 리포트 API** (#74): 조직 미러 프로필을 테넌트 스코프 리소스로
  노출합니다 — `POST/GET /api/orgs/:id/mirrors`, `PATCH/DELETE /api/orgs/:id/mirrors/:mirrorId`(쓰기 owner·
  읽기 멤버, 인가는 스토어가 권위적 DB 읽기로 강제·비인가/cross-tenant는 `404`, 이름 중복 `409`, upstream URL
  검증 실패 `422`, 생성/수정/삭제 감사). 그리고 `POST /api/orgs/:id/mirror-report` — 제출된 의존성 URL 그래프를
  레지스트리 미러(`RepositoryMapping`)로 해소해 #72 엔진으로 위반/pass 리포트를 반환합니다(무효 URL은 별도 보고·
  pass를 막음). OpenAPI 계약(`management-v1.yaml`)과 생성 클라이언트(`management.ts`)에 반영했습니다.
- **CLI `swiftregistry mirror` 명령군** (#75): 프로젝트의 `.swiftpm/configuration/mirrors.json`을 **do-no-harm**으로
  구성·점검합니다 — `mirror add --original --mirror`(원격→레지스트리/내부 미러 매핑 비파괴 upsert), `mirror import --from`
  (소스 mirrors.json의 매핑을 대상으로 병합, 다른 매핑·미지 키 보존; SwiftPM 스키마가 아닌 소스는 거부하고, 중복 `original`은
  SwiftPM처럼 first-wins로 병합, 형식 불량 항목은 건너뛰며 경고), `mirror doctor`(읽기 전용 점검 — 유효 UTF-8·JSON 객체·
  최상위 스키마(`object` 배열·`version`)·엔드포인트 형식/자격증명·중복 원격·형식 불량 항목을 검사, 문제 시 종료 코드 1로 CI
  게이트 가능; **SwiftPM이 실제로 거부하는 형태**(비-배열 `object`·`version` 누락·잘못된 UTF-8 바이트·문자열 누락 매핑)에
  false-green을 내지 않으며, SwiftPM이 허용하는 정수형·Int 범위 `version`(`1.0`·`1e0`)만 통과시키고 범위 밖(`1e20`)은 위반으로
  본다). `add`/`import`는 기존 대상이 SwiftPM이 로드할 수 없는 형태(잘못된 UTF-8·스키마 위반·형식 불량 항목)이면 거부하고
  (정규화·덮어쓰기 방지), 유효 매핑이 없는 `import`는 빈 파일을 만들지 않으며, 잘못된 UTF-8 소스는 거부한다. 상대 경로를
  포함해 `Package.swift`를 상향 탐색해 패키지 루트의 mirrors.json을 대상으로 삼는다(중첩 `.swiftpm`에 쓰지 않음).
  엔드포인트 검증은 scheme-relative userinfo(`//token@host`)를 거부하고(토큰 기록 방지), `doctor`는 앞뒤 공백이 낀
  저장 엔드포인트(SwiftPM literal 매칭 실패)를 문제로 보고한다. `add`/`import`는 대상을 `doctor`와 **동일 기준**으로
  검증(엔드포인트 형식/자격증명/공백·중복 원격 포함)해 unhealthy 대상에 성공을 보고하지 않으며, 소스의 공백 변형 중복
  `original`도 정규화 first-wins로 병합한다. **Xcode 프로젝트**(`.xcworkspace`/`.xcodeproj`)는 Xcode가 읽는
  `xcshareddata/swiftpm/configuration/mirrors.json`에 쓰며, Package.swift가 함께 있는 mixed root는 `--xcode` 플래그로
  Xcode 경로를 명시한다(`setup`/`setup xcode` 규약). 잘못된 `--path`(존재하지 않음·프로젝트 아님)는 조용히 fallback하지
  않고 오류를 표면화한다. 모든 쓰기는 백업+원자적 쓰기(`FileSafety`)이며
  `--dry-run`으로 diff만 미리봅니다. 엔드포인트의 자격증명(userinfo)은 거부하고, 진단·오류 출력에 엔드포인트 값을 담지
  않아 토큰이 로그로 새지 않습니다. 계획·병합·점검 로직은 `RegistryCore`의 `MirrorSetup`에 두고 CLI는 배선만 합니다.
- **미러 진단 도메인(Phase 7 토대)** (#72): `RegistryCore`에 "Mirror & no-GitHub-required" 순수 도메인을
  도입합니다 — 공개 소스 호스트 판정(`PublicSourceHosts`; `github.com` 핵심 + gitlab/bitbucket/codeberg/
  sourceforge, 서브도메인 포함), 외부 URL→레지스트리 scope·name 미러 매핑 규칙(`MirrorMapping`/`MirrorMap`,
  우선순위·활성 플래그), 그리고 의존성별 상태(`DependencyMirrorStatus` = `not_public`/`resolved`/
  `registry_miss`)를 결정론적으로 산출하는 위반 판정 엔진(`MirrorDiagnostics`). 기존 `RepositoryURL`
  정규화·`Scope`/`PackageName` canonicalization을 재사용하며 HTTP/IO는 없습니다(상위 API·CLI·web 계층의 입력).
- **CLI login/logout이 SwiftPM registries.json 인증도 관리** (#181): `swiftregistry login`이 netrc에 더해
  `~/.swiftpm/configuration/registries.json`의 `authentication.<host>.type = "token"`(SE-0378)을 **do-no-harm**으로
  upsert하고, `logout`이 해당 host 항목을 제거합니다(다른 host·미지 키 보존; 표준 JSON 객체가 아니면 거부·미덮어쓰기;
  logout은 파일 없으면 no-op). `--swiftpm-config` 경로 옵션을 추가했습니다. 이로써 `swift package-registry set`으로만
  구성한 레지스트리도 SwiftPM이 Bearer 토큰을 전송해 401 없이 resolve됩니다(기존 안내 경고 대체). 토큰 평문은 여전히
  registries.json에 쓰지 않습니다(netrc/keychain 전담) — `type`은 비밀이 아닌 인증방식 선언일 뿐입니다.
- **조직 감사 조회 엔드포인트** (#183): `GET /api/orgs/:id/audit` — 조직 owner가 자기 조직의 감사 이벤트를
  최신순으로 조회합니다(세션 인증). **owner 전용**이며 비-owner·비-멤버·cross-tenant·미지 org는 모두 `404`로
  흡수합니다(존재/역할 oracle 방지, `403` 미사용 — 기존 org 라우트와 동일 규약). 페이지네이션(`page` 1-base·
  `perPage` 1…100 클램프)과 선택 `action` 필터를 지원하고, 응답은 비밀을 담지 않습니다(`AuditEvent` 기록
  단계 보장). owner 인가는 스토어가 권위적 DB 읽기로 강제합니다.
- **private read 거부 감사** (#183): 인증된 요청이 존재하는 private 패키지를 미인가로 거부당하면
  `package.read.denied` 감사 이벤트를 **소유 조직에 귀속**해 남깁니다(그 조직의 `GET /api/orgs/:id/audit`
  피드에 노출). read 경로는 anti-enumeration으로 미인가 private을 **부재와 동일한 `404`로 유지**하되(와이어 응답
  무변경), `packageOwner` 존재 프로브로 "존재하나 미인가"를 감사 전용으로 구분합니다. 릴리스 목록·메타데이터·
  소스 아카이브·매니페스트(SwiftPM resolve가 fetch) read 경로가 공유합니다. **익명·무효 토큰 요청과 실제 부재는
  감사하지 않습니다**(스캔/프로브 노이즈·허위 deny 배제). 감사 actor·조직 라벨은 비밀이 아니며 평문 토큰은
  남기지 않습니다. (private read **허용** 감사는 볼륨을 고려해 이 릴리스 범위 밖입니다.)
- **웹 엔터프라이즈 페이지·미러 대시보드** (#77): 제한된 엔터프라이즈 네트워크를 위한 `/[locale]/enterprise`
  페이지(no-GitHub 가치 제안·before/after 빌드·배포 모델 4종·네트워크 토폴로지·`swiftregistry mirror check`
  검증)와 대시보드 `/[locale]/dashboard/mirrors`(no-github-required pass/fail 리포트·의존성별 상태(#72
  `not_public`/`resolved`/`registry_miss`)·MirrorProfile 엔드포인트 목록·`mirrors.json`)를 추가합니다.
  Object DS 토큰, i18n ko/en/ja, 접근성(상태를 색+텍스트로 병행·WCAG 1.4.1). 데이터는 OpenAPI 생성 타입
  fixture이며 라이브 API 배선은 후속(#222)입니다.

### Changed
- **프로덕션 web 이미지 슬리밍** (#201): Next `output: "standalone"`로 전환해 런타임 이미지에서
  devDependencies를 배제합니다. `web.Dockerfile` runtime 스테이지가 전체 `node_modules`(~1.1GB) 대신 추적된
  standalone 런타임(~35MB)·정적 자산(`.next/static`)·`public/`만 복사합니다. 빌드 이미지 396MB, `/api/healthz`
  200 확인, vitest·typescript·playwright 등 devDependencies 미포함.

## [0.7.0] - 2026-07-02

**Phase 6 — Web public site & dashboard MVP.** swiftregistry.io 공개 사이트와 대시보드의 UI MVP를
Next.js(App Router)+TypeScript+Tailwind v4 위에 Object DS(다크 기본·Swift 오렌지)로 구축합니다. 공개
마케팅·패키지 탐색·시스템 상태·인증 대시보드(조직/토큰/결제/조직 생성)를 `ko`/`en`/`ja` 3로케일로 제공하고,
공개 호스트와 앱(인증) 호스트를 분리합니다. 카탈로그·status·대시보드 데이터는 registry-read(SE-0292)에 해당
API가 없어 모킹 경계(`lib/api`)로 제공하며 실연동 지점을 명시합니다. Playwright E2E가 수용 플로우와
테마·로케일·a11y 회귀를 CI에서 검증합니다.

### Added
- **웹 토대** (#65): 공개 사이트/대시보드용 Next.js(App Router)+TypeScript+Tailwind v4 스캐폴드 위에 Object DS
  디자인 토큰을 **다크 기본 + Swift 오렌지(#F05138)**로 이식(타입 스케일·gray 중립·status·라운드/보더), Pretendard
  Std 9웨이트 self-host(woff2), 다크/라이트 테마 토글(시스템 감지·FOUC 방지), i18n `ko`/`en`/`ja` 라우팅·언어 토글,
  그리고 모든 페이지 공통 크롬(헤더: 로고·네비·언어/테마 토글·로그인/시작하기, 푸터)을 추가합니다.
- **웹 API 클라이언트·재사용 컴포넌트** (#66): `contracts/openapi`에서 생성한 OpenAPI 타입 클라이언트
  (`openapi-typescript`/`openapi-fetch` — management=app 호스트, registry=registry 호스트, 로케일 헤더·에러 래퍼)와
  교체 가능한 모킹 경계, 그리고 핵심 재사용 컴포넌트(클립보드 복사 코드블록·메트릭 카드·status 배지·버튼·카드)를
  Object DS 토큰으로 추가합니다. vitest+Testing Library 컴포넌트 테스트가 CI `web` 잡에서 실행됩니다.
- **공개 마케팅 페이지** (#67): 랜딩(오렌지 라디얼 히어로·가치 제안 카드), pricing(Cloud/Enterprise Cloud/
  Enterprise Server 플랜 카드), FAQ(네이티브 접이식 Q&A), docs quickstart(SwiftPM 표준 명령 + 복사 버튼)를
  `ko`/`en`/`ja` 3로케일로 추가합니다. `/docs`는 quickstart로 리다이렉트합니다.
- **패키지 탐색·상태 페이지** (#68): packages 카탈로그(검색·페이지네이션, SSR GET 폼), 패키지 상세
  (`[scope]/[name]` — 릴리스 목록·SwiftPM 설정 명령 복사), status(종합 배너·90일 가동률 바·구성요소 상태,
  home.png 재현)를 추가합니다. registry-read(SE-0292)에 목록/status API가 없어 카탈로그·status는 모킹
  어댑터(`lib/api/mock.ts`)로 제공하며 실연동 경계를 명시합니다.
- **인증 대시보드 MVP** (#69): 로그인/가입 진입(가입은 enumeration-safe 안내), 대시보드 홈(메트릭·조직/패키지
  개요), 토큰 관리(발급 시 원본 1회 표시·복사·폐기), 결제 placeholder, 조직 생성 폼(계약 기반 slug 검증 →
  scope 점유 → CLI 발행 안내)을 `ko`/`en`/`ja`로 추가합니다. UI 전용이며 인증/도메인 데이터는 모킹
  어댑터로 제공(목업 배너 명시), 실연동은 `lib/api` 경계에서 교체합니다. 모든 라우트가 실재하게 되어 임시
  "준비 중" catch-all은 제거했습니다.
- **E2E 수용 검증** (#70): Playwright로 Phase 6 수용 플로우(가입→로그인→조직·scope 생성→릴리스 확인→설정 명령
  복사→대시보드 메트릭)와 테마 토글·로케일 전환·기본 a11y 스모크를 결정적(mock)으로 검증하고, CI `web` 잡에
  연계합니다.

## [0.6.0] - 2026-06-29

**Phase 5 — CLI MVP.** 개발자용 `swiftregistry` CLI를 도입해 SwiftPM/Xcode 프로젝트의 레지스트리 설정을 안전하게
**생성·진단·검증**합니다. 자격증명(토큰)은 **netrc로만** 다뤄 커밋 대상 파일에 쓰지 않으며(macOS Keychain 항목은
SwiftPM·사용자 소관 — `login`/`logout`은 netrc만 관리), 모든 명령 출력에서 토큰·Authorization·URL userinfo·민감
query를 마스킹합니다. 순수 로직은 `RegistryCore`에 두고 CLI는 thin wrapper로 분리해 결정적으로 테스트합니다(주입 가능한 파일/프로세스 추상화).

### Added
- **`swiftregistry setup [package|xcode]`** (#59·#60): 프로젝트 종류를 자동 탐지해 `registries.json`을 안전하게
  생성/갱신합니다 — 원자적 쓰기·백업·diff·`--dry-run`, 비파괴 머지(다른 scope·미지 키 보존). SwiftPM은
  `<root>/.swiftpm/configuration/`, Xcode는 산출물의 `xcshareddata/swiftpm/configuration/`(workspace·xcodeproj
  위치)에 씁니다. 토큰은 파일에 기록하지 않습니다.
- **`swiftregistry doctor`** (#61): 경로·`registries.json`의 건강 상태를 진단합니다 — SwiftPM `RegistryConfiguration`
  스키마(version·registries·authentication·security·replaceScmWithRegistry)와 scope 문법·URL·인증을 검사해
  SwiftPM이 로드할 수 없는 설정을 오류로 게이트합니다(오류 시 종료 코드 1, CI 게이트). 자격증명 값은 노출하지 않습니다.
- **`swiftregistry analyze`** (#62): 해석된 의존성(`Package.resolved` v1/v2/v3)을 읽어 **Git URL ↔ registry 식별자
  충돌**과 **scope 매핑 누락/fallback 위험**을 진단하는 **읽기 전용** 명령(충돌 시 종료 코드 1). Git clone URL에서
  registry 관례 식별자(`owner.repo`)를 유도해 registry pin과 대조하고, 프로젝트-로컬+사용자-레벨 `registries.json`을
  병합(로컬 우선)해 scope 매핑을 교차 점검합니다.
- **`swiftregistry resolve-test`** (#63): 생성한 레지스트리 설정으로 의존성 resolve가 성공하는지 실제로 실행해
  검증합니다 — `swift package resolve`(SwiftPM) 또는 `xcodebuild -resolvePackageDependencies`(Xcode)를 **격리
  캐시(clean resolve)**로 돌려 기존 `.build`·공유 캐시가 결과를 가리지 않게 하고, 성공/실패/건너뜀(도구 미설치)을 종료
  코드·요약으로 보고합니다(타임아웃 지원). 단 공개 호스트 차단이나 네트워크 egress 검사는 하지 않으므로, SCM 의존성·
  fallback이 있으면 GitHub에 접촉할 수 있습니다(설정한 레지스트리로의 resolve 가능성 검증이지 GitHub 무접속 보장은 아님).
- **RegistryCore 토대** (#56·#57·#58): 비파괴 `registries.json`/`mirrors.json` 도메인 모델(임의 정밀도 수치
  round-trip·미지 키 보존), 프로젝트 종류 탐지(SwiftPM/Xcode workspace/xcodeproj, mixed root), 원자적 파일 안전
  쓰기(백업 보존·CAS·`flock`·심볼릭 링크 거부·자격증명 redaction).

## [0.5.0] - 2026-06-27

**Phase 4 — Auth, tokens & permissions.** 세션·토큰 기반 인증, 권한·조직 모델, 비공개 패키지 읽기 인가, 감사 로깅을
도입해 발행·읽기 경로를 프로덕션 수준으로 강화합니다. 자격증명은 해시만 저장하고 평문 토큰은 보관하지 않습니다.

### Added
- **인증·세션** (#46·#49): 회원가입·로그인·대시보드 세션 쿠키 + **세션/Bearer 인증 미들웨어**(토큰 last-used 추적).
- **API 토큰** (#48): 토큰 발급·목록·폐기. **peppered 토큰 해싱**(#44)으로 서버는 해시만 저장합니다.
- **권한 모델** (#45): scope 기반 권한(read/write/admin·package/org) 및 토큰 scope 검사.
- **조직·멤버십** (#47): 조직 생성·멤버십 관리, scope는 조직 소유(org-for-scope) 정책.
- **비공개 읽기 인가** (#50): 비공개 패키지 read/publish 인증을 미들웨어·발행 visibility·캐시 전 구간에서 강제(익명 read는 public만).
- **감사 로깅** (#39·#51): 발행(시도·성공·실패)과 인증·토큰·조직 이벤트(로그인 시도/실패·토큰 발급/폐기·역할 변경)를 감사 이벤트로 기록.
- **CLI `login`/`logout`** (#52): 레지스트리 자격증명을 **netrc**에 안전하게 저장/제거(do-no-harm 보존; macOS Keychain은 별도).
- **OpenAPI 계약** (#53): 인증 security scheme·엔드포인트를 포함한 API 계약 문서.
- **데이터 모델·마이그레이션** (#43): auth/org/token/audit Fluent 모델 및 마이그레이션.

### Security
- 비공개 패키지 read 인가 강제, 토큰은 **peppered 해시만 저장**(평문 미보관), 실패한 로그인도 감사 보존.
- 토큰 발급 시 `Token.name` 검증(#158)으로 비밀이 actorLabel·감사 로그에 새지 않게 차단.

## [0.4.0] - 2026-06-22

**Phase 3 — Publish pipeline MVP.** SE-0391 `PUT /{scope}/{name}/{version}` 발행 엔드포인트 전체를
구현했습니다. 인증된 클라이언트가 소스 아카이브를 업로드하면, 신뢰할 수 없는 ZIP을 **압축 해제 없이**
구조 검증하고, 매니페스트를 추출하며, SHA-256으로 무결성을 계산하고, 불변 콘텐츠 주소 스토리지에 저장한
뒤, scope→package→release→artifact+manifests를 **한 트랜잭션**으로 영속하고 감사 이벤트를 남깁니다. 모든
실패는 RFC 9457 `problem+json`으로 응답합니다. 발행된 아티팩트는 Phase 2 읽기 API로 즉시 조회됩니다.

### Added
- **발행 엔드포인트** `PUT /{scope}/{name}/{version}` (`multipart/form-data`): `source-archive` 파트
  수신(filename 선택, `Content-Transfer-Encoding: base64` 디코드), 인증·검증·추출·체크섬·저장·영속을 거쳐
  **201 Created + Location**. 본문 수집 상한 초과는 **413**.
- **소스 아카이브 검증기**(`ArchiveValidator`): EOCD/중앙 디렉터리만 읽는 무압축해제 파싱(zip64/multi-disk
  fail-closed, 전수 bounds-check), Zip Slip·심볼릭 링크/특수 파일·암호화·data-descriptor·중복/대소문자·경로
  충돌·LFH↔CD 정합·stored CRC·per-entry/aggregate 압축비·엔트리 범위 타일링을 강제. 한도 초과 **413**,
  구조 무효 **422**.
- **실 zlib raw-inflate 시임**(`CZlib` + `ZlibInflate`): deflate 엔트리를 스트리밍 상한(zip-bomb hard cap)으로
  풀어 선언 크기/CRC와 대조. trailing 바이트·빈 페이로드·미지원 CTE는 거부.
- **매니페스트 추출 + SHA-256**(`ManifestExtractor`, `SourceArchiveChecksum`): 패키지 루트의 `Package.swift`와
  버전별 `Package@swift-N.swift`를 추출하고 영속 불변식(파일명↔tools-version↔본문)을 **저장 전** 검증.
- **불변 아티팩트 저장 + 영속**(`ArtifactStore.put`/S3, `FluentPublishStore`): 콘텐츠 주소 키로 멱등·불변
  저장. find-or-create scope/package + release(중복 **409**) + artifact + manifests를 한 트랜잭션으로,
  생성 경쟁은 유한 재시도로 수렴. put 이전 `reserve`로 인가·중복을 선검사(미참조 객체 방지).
- **발행 인증 가드**(`AuthGuard`, `PublishAuthenticator`): `Authorization: Bearer` → 신원, write scope 강제,
  미인증 **401**(`WWW-Authenticate: Bearer`)·권한 없음 **403**. 평문 토큰은 로그/저장 안 함.
- **org-for-scope 정책**: 새 scope는 토큰의 조직 필요(없으면 403), 기존 scope는 소유 조직 일치 필요(403).
- **감사 이벤트**: 성공 발행을 `package.publish`로 append-only 기록(테넌트 org FK+label, actor, subject).
- **problem+json 오류 매핑**(`PublishErrorMapper`): 401/403/409/413/422.
- **환경변수 한도**: `PUBLISH_MAX_*`로 아카이브 한도 구성(무효/비유한 값은 기본값 유지 — fail-safe),
  `.env.example`/compose 배선.
- **E2E**: 발행→메타데이터/다운로드/매니페스트 라운드트립 통합 테스트(실 Postgres 게이트).

### Notes
- 발행 인증은 최소 가드(Bearer + write scope)이며, 본격 토큰/권한/멤버십 모델은 Phase 4가 교체합니다.
  시도/실패 감사 이벤트, 미참조 아티팩트 GC도 Phase 4/하드닝으로 이연합니다.

## [0.3.0] - 2026-06-19

**Phase 2 — SwiftPM registry read API.** SE-0292 읽기 엔드포인트 전체(§4.1~§4.5)를 `RegistryAPI`(Vapor)에
구현했습니다. SwiftPM이 레지스트리에서 패키지를 resolve·다운로드하는 데 필요한 목록·메타데이터·매니페스트·
소스 아카이브·식별자 역조회를 제공하며, 콘텐츠 협상·문제(problem+json) 모델·객체 스토리지(S3/MinIO)를
포함합니다. 모든 라우트는 `RegistryCore`(Phase 1)의 도메인 검증·정규화 위에 쌓입니다.

### Added
- **콘텐츠 협상 + 오류 모델**: `Accept` 미디어레인지 specificity 해석(RFC 7231 §5.3.2, `q=0` 제외·
  `Vary: Accept`), 성공 응답 `Content-Version: 1` 스탬프, 미지원 API 버전 `415`·비호환 `406`, 라우터
  미스(404/405) 포함 모든 오류를 `application/problem+json`(RFC 9457)으로 렌더.
- **§4.1 릴리스 목록** `GET /{scope}/{name}`: version-keyed releases 객체(동적 키 순서 보존), `latest`
  우선순위(prerelease 포함 최고 precedence), `Link` 페이지네이션, yanked 게이팅.
- **§4.2 릴리스 메타데이터** `GET /{scope}/{name}/{version}`: `resources[]`(checksum/id), `metadata`,
  top-level `publishedAt`, alternate 표현 `Link`.
- **§4.3 매니페스트 서빙** `GET /{scope}/{name}/{version}/Package.swift`: `text/x-swift`, `swift-version`
  쿼리의 정확 파일명 매칭, 미존재 시 `303 See Other` → `Package.swift` 폴백. 저장 경계에서 매니페스트
  불변식(tools-version↔파일명↔본문 일치) 강제.
- **§4.4 소스 아카이브 다운로드** `GET /{scope}/{name}/{version}.zip`: `application/zip`,
  `Digest: sha-256=<base64>`(200에만), `ETag`, `Accept-Ranges: bytes`, `Range`→`206`/`416`. 스토리지를
  구조적 async 스트리밍으로 프록시(버퍼링 없는 자연 백프레셔, 취소 전파), descriptor 기대치와 본문 길이
  불일치 시 단락(500).
- **§4.5 식별자 역조회** `GET /identifiers?url=`: repo URL → 패키지 식별자(대소문자 무시 정규화).
- **객체 스토리지(S3/MinIO, Soto)**: `ArtifactStore` 추상화 + `S3ArtifactStore`. env 구성(엔드포인트·
  리전 폴백 `S3_REGION`→`AWS_REGION`→`AWS_DEFAULT_REGION`, path-style, 부분 정적 자격증명 startup 거부).
  `/readyz`는 object-level `headObject` 준비 점검(404=ready, 403/장애=down). 런타임 역할은
  `s3:GetObject`+`s3:ListBucket` 필요(부재 객체를 404로 식별).
- **읽기 경로 시드**: `SEED_ARTIFACTS=1` 시 데모 릴리스에 **결정론적·빌드 가능한** 소스 아카이브를
  content-addressed 키로 업로드(자기복구·멱등, 실제 publish 비파괴). `ArtifactStoreFactory` DI seam으로
  테스트는 DB·S3 없이 스텁 검증.
- **계약 문서**: `contracts/openapi/registry-read-v1.yaml` + spec-notes, `scripts/generate-openapi.sh`.

## [0.2.0] - 2026-06-19

**Phase 1 — Core 도메인 & 데이터베이스.** `RegistryCore`에 SwiftPM 레지스트리 규약과 정합하는 도메인
값 타입·영속 계층을 세웠습니다. 이후 모든 페이즈가 여기서 정의한 엔티티·검증·정규화 위에 쌓입니다.

### Added
- **도메인 값 타입** (`RegistryCore`, Vapor/Fluent 비의존): `Scope`·`PackageName`·`PackageIdentifier`
  (SE-0292 식별자 규칙, 소문자 정규형), `SemanticVersion`(SemVer 2.0.0 파싱·우선순위 비교·정렬,
  임의정밀도 수치 식별자), `RepositoryURL`(`.git`/userinfo/포트 정규화, ssh·scp·git→https 수렴,
  IPv6 검증, 정규형 충돌 감지).
- **Fluent 엔티티 11종**: Organization·User·Membership·PackageScope·Package·Release·Artifact·
  RepositoryMapping·MirrorProfile·Token·AuditEvent. 값 타입 검증 init으로 정규형 저장.
- **PostgreSQL 마이그레이션**: 테이블·FK·유니크(scope 전역, packageID, release, 저장소 정규형,
  token_hash, slug, email) + 도메인 CHECK(식별자 문법·SemVer precedence·SHA-256 체크섬·포트 범위·
  자격증명 차단 등). 불변식을 Swift(검증 init + ModelMiddleware)·DB 양층에서 강제.
- **보안 불변식**: Token 평문 미저장(SHA-256 해시) + 소유자 필수, Artifact 불변(수정 금지),
  AuditEvent append-only + 비정규화 귀속, MirrorProfile 자격증명/query 차단, Release version 불변.
- **데모 시드**: `swiftregistry seed`(+ compose `seed` 프로파일, `make seed`)가 데모 org/scope/
  package/release를 **멱등** 생성. production 환경에서는 거부.

## [0.1.0] - 2026-06-18

**Phase 0 — 저장소·개발 환경 토대.** `make dev` 한 명령으로 전체 로컬 스택(인프라 + api + worker + web)이
기동되고, 다음 페이즈(Core 도메인·DB)를 바로 시작할 수 있습니다.

### Added
- **저장소/워크플로우**: 모노레포 스켈레톤, GitHub 거버넌스 문서(README/LICENSE/CONTRIBUTING/
  SECURITY/CODE_OF_CONDUCT/AGENTS, 한국어 + Mermaid), GitHub Flow + Conventional Commits,
  CI(`ci-success` 게이트, swift:6.1 / Next.js 빌드·테스트), PR/issue 템플릿, CODEOWNERS,
  Dependabot, direnv, Serena 언어 설정(`swift`, `typescript`).
- **로컬 인프라**: `docker-compose.yml`(PostgreSQL/Redis/MinIO/Mailpit) + MinIO 버킷 자동 초기화,
  127.0.0.1 루프백 바인딩, `*_PORT` override, 체크아웃별 프로젝트 격리.
- **서버 (Swift 6)**: `RegistryCore` · `RegistryAPI`(Vapor) · `RegistryWorker` · `swiftregistry` CLI 패키지.
  `/healthz`(liveness) · `/readyz`(DB·Redis·S3 점검), Fluent/PostgreSQL 마이그레이션 +
  `swiftregistry migrate`, `serve`/`migrate`/`--env`.
- **웹 (Next.js)**: App Router + TypeScript + Tailwind v4, i18n ko/en/ja(미들웨어 redirect·무효 locale 404),
  로드 가능한 랜딩 페이지, `/api/healthz`.
- **컨테이너 배선**: api/worker/web Dockerfile + docker-compose 앱 서비스(migrate 게이팅, `/readyz`
  헬스체크). `make dev`로 전체 스택 기동.
- **스크립트**: `scripts/dev-up.sh` · `dev-down.sh` · `seed.sh` 와 Makefile 타깃.

[Unreleased]: https://github.com/object-so/swiftregistry-io/compare/v0.19.2...HEAD
[0.19.2]: https://github.com/object-so/swiftregistry-io/compare/v0.19.1...v0.19.2
[0.19.1]: https://github.com/object-so/swiftregistry-io/compare/v0.19.0...v0.19.1
[0.14.0]: https://github.com/object-so/swiftregistry-io/compare/v0.13.0...v0.14.0
[0.13.0]: https://github.com/object-so/swiftregistry-io/compare/v0.12.0...v0.13.0
[0.12.0]: https://github.com/object-so/swiftregistry-io/compare/v0.11.0...v0.12.0
[0.11.0]: https://github.com/object-so/swiftregistry-io/compare/v0.10.0...v0.11.0
[0.10.0]: https://github.com/object-so/swiftregistry-io/compare/v0.9.0...v0.10.0
[0.9.0]: https://github.com/object-so/swiftregistry-io/compare/v0.8.0...v0.9.0
[0.8.0]: https://github.com/object-so/swiftregistry-io/compare/v0.7.0...v0.8.0
[0.7.0]: https://github.com/object-so/swiftregistry-io/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/object-so/swiftregistry-io/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/object-so/swiftregistry-io/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/object-so/swiftregistry-io/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/object-so/swiftregistry-io/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/object-so/swiftregistry-io/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/object-so/swiftregistry-io/releases/tag/v0.1.0
