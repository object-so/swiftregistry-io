# 디자인 동기화 마감: plan

**다음 한 단계:** #223은 2026-11-09 수용을 완료했다. 다음은 #581의 호스트·경로 계약이며, 실제 운영 배포까지 전체 실행 목표를 유지한다.

## 체크리스트

- [x] 1단계: 내보내기 허락 받기(2026-11-04 "새로 내보내기 허락")
- [x] 1단계: `Project archive` 내보내기, `design/claude-design/2026-11-04/Swift-Registry.zip`(gitignore) 보존, sha256 원장 기록
- [x] 1단계: 남은 항목 확정, #223에 목록 코멘트
- [x] 2단계(s13 뒤): 차이가 있는 화면만 수정(깨진 레이아웃 0건, 수정 없음)
- [x] 2단계: 같은 해상도 캡처 대조, 원장에 경로 기록
- [x] #223 수용 기준 증거 대조 후 종료: [최종 수용 근거](https://github.com/object-so/swiftregistry-io/issues/223#issuecomment-6723791578), 2026-11-09.

## 2단계 대조 목록

기준 캡처는 `.design-reference/screens-2026-11-03/{화면}-{dark-1280x900|light-390x844}.png`(46장)이다. 2026-11-04 기준 23개 화면 모두 route가 있다. 화면마다 같은 크기로 구현을 캡처해 대조한다.

| 디자인 화면 | route |
|---|---|
| dashboard | `/dashboard` |
| billing | `/billing` |
| scopes | `/scopes` |
| analytics | `/dashboard/analytics` |
| security | `/dashboard/security` |
| audit | `/audit` |
| team | `/team` |
| tokens | `/tokens` |
| integrations | `/dashboard/integrations/jfrog` |
| settings | `/settings` |
| dashPackages | `/dashboard/packages` |
| pkgManage | `/dashboard/packages/[scope]/[name]` |
| publishRelease | `/dashboard/new` |
| releaseManage | `/dashboard/signing/releases/[org]/[scope]/[name]` |
| sso | `/sso` |
| webhooks | `/dashboard/webhooks` |
| notifications | `/dashboard/notifications` |
| account | `/account` |
| mirrors | `/dashboard/mirrors` |
| signing | `/dashboard/signing` |
| certificates | `/dashboard/signing/certificates` |
| certDetail | `/dashboard/signing/certificates/[id]` |
| trustRoots | `/dashboard/signing/trust-roots` |

## 2단계 대조 결과 (2026-11-04)

46장(23화면 × 다크 1280×900·라이트 390×844)을 e2e mock 서버로 캡처해 기준 캡처와 나란히 열어 확인했다. 모두 HTTP 200이고 레이아웃이 깨진 화면은 없다. 협의 범위(깨진 레이아웃만 수정)에 따라 아래 차이는 기록만 한다.

| 구분 | 화면 | 차이 |
|---|---|---|
| 의도된 차이 | dashboard, analytics, security, billing, pkgManage, webhooks 등 | 시안의 예시 수치와 기능(보안 등급 B+, 시크릿 스캔, CI 절약 시간, 인보이스 USD)은 API가 없어 구현하지 않음(AGENTS.md "지원 없는 수치·기능을 꾸미지 않는다") |
| 공통 | 23화면 | 구현에는 상단 "실제 데이터 연동" 안내 띠와 조직 선택이 있고, 시안의 상단 알림·상태 배지는 없다 |
| 공통 | 390 라이트 | 시안은 사이드바를 숨기고, 구현은 아이콘 막대로 접는다 |
| 후속 후보 | certDetail | 페이지 제목이 탭 이름 "개요"로 표시되고 인증서 이름이 그 아래에 온다. 시안은 인증서 이름이 제목이다 |

캡처 하네스 보강: mock 서버에 scopes·audit·tokens·invitations·account fixture가 없어 5개 화면이 500이었다. `web/e2e/mock-api-server.mjs`에 합성 fixture를 추가했다.

## 대기 항목

- 없음(내보내기 완료 2026-11-04).

## 진행 기록

- 2026-11-04 문서 작성.
- 2026-11-04 1단계 완료: Project archive 1,929,985바이트, 23개 파일, sha256 `344474a0692727fe29b4bc15d354dc462e04c16414d94ccee569a1d860cce598`. #223 본문에 따라 원본은 커밋하지 않는다.

## #223 재감사 (2026-11-08)

기존 23개 앱 화면은 현재 60개 라우트에 모두 대응한다. 현재 목록은 앱 27개·인증 7개·공개 26개이며, 시안의 화면 선택 항목 72개와 라우트 수는 서로 다른 집계다. #564~#570, #572~#579, #571 및 #237의 수용 자료를 기존 이력과 대조했다. 이슈 닫힘만으로 구현이나 배포를 추론하지 않는다.

- 인증서 상세 제목을 실제 API의 subject로 표시한다. 로딩·실패에는 3개 언어의 상세 제목을 유지한다. 공유 상세 탭의 번역은 바꾸지 않는다.
- 공개 내비게이션에 3개 언어의 접근성 이름을 추가했다. React key 누락 후보는 실제 소스에 이미 key가 있어 결함에서 제외했다.
- 사용자 결정에 따라 후원은 준비 중 안내와 기존 문의 페이지 링크만 제공한다. 결제·금액·등급·혜택·후원자 데이터는 제공하지 않으며, 검색 색인과 사이트맵에서 제외한다.
- Claude Design을 Playwright로 직접 제어했다. Opus 5.5·Low와 모델 변경 확인을 처리한 뒤 현행 디자인 시스템을 유지하며 후원 시안만 개정했다. Project archive 원본은 3,532,715바이트·28개 파일이며 SHA-256은 `083d8e4fe9f77cc046f149205b41322160779411f4f7befe3a86cfeba489f20c`이다. 기존 시안 대비 Main 디자인과 내보내기 썸네일만 변경됐고 DS·심볼·런타임은 동일하다. 원본은 커밋하지 않는다.
- 오프라인 시안 36개 캡처와 문의·후원 복귀 18개 흐름이 통과했다. 필수 로컬 검사 6종은 모두 종료 코드 0이며 단위 테스트 711개·E2E 460개가 통과했다.
- Korean Persona에서 전문 경력 서술을 기준으로 선정한 5개 프로필에 반대론자·원칙주의자·실행가·외부인·확장가 역할을 부여해 단일 에이전트 모의 평가를 수행했다. 실제 전문가 참여·독립 리뷰·대표 표본을 뜻하지 않는다.

60경로×3언어×2테마×3폭의 1,080개 실행이 모두 통과했다. 검증용 프로세스 2개와 포트 2개의 부재도 재조회했다. 수용 전 남은 확인은 통합 SHA의 정확한 `ci-success`와 해당 CI의 자원 회수다. 상세 실행 원장은 로컬 `.agent/all-issues-execution/223-*`와 GitHub #223에 기록한다. 조직 전환·도메인·운영자 인증 등 P2~P4와 운영 배포는 별도 수용이 필요하다.

## 최종 수용 기록 (2026-11-09)

통합 SHA `fe84e3baeda6640ab5ba6e1e67afd7f254985021`의 [develop push CI42491185111](https://github.com/object-so/swiftregistry-io/actions/runs/42491185111)에서 필수 9개 job과 정확한 `ci-success`가 성공했다. 현재 60개 라우트·1,080개 렌더, 단위 711개·E2E 460개(재시도 0)와 최종 시안 근거를 대조해 #223을 닫았다. 실행별 자원을 회수하고 완료 브랜치를 정리했다. 위 2026-11-08의 CI 대기 기록은 당시의 이력이다.

실제 미러 API 연동은 고정 fixture가 남아 #77을 재개했고 P4 #606과 연결했다. 이 기능과 P2~P4, 실제 DNS/TLS 전환·배포·복구를 디자인 수용으로 완료 처리하지 않는다. [호스트 이관 계약](../p2-host-org/host-contract.md)이 다음 작업의 경계를 정의한다.
