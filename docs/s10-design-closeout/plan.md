# 디자인 동기화 마감: plan

**다음 한 단계:** s13 머지 뒤 2단계 캡처 대조를 시작한다.

## 체크리스트

- [x] 1단계: 내보내기 허락 받기(2026-11-04 "새로 내보내기 허락")
- [x] 1단계: `Project archive` 내보내기, `design/claude-design/2026-11-04/Swift-Registry.zip`(gitignore) 보존, sha256 원장 기록
- [x] 1단계: 남은 항목 확정, #223에 목록 코멘트
- [x] 2단계(s13 뒤): 차이가 있는 화면만 수정(깨진 레이아웃 0건, 수정 없음)
- [x] 2단계: 같은 해상도 캡처 대조, 원장에 경로 기록
- [ ] #223 수용 기준 증거 대조 후 종료 여부 결정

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
