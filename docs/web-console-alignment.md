# 사용자 콘솔 정렬

#575는 P0 수용 ZIP `f27be341971ee13055e93777ba6fff1fae2ce8a078928de81230235d5d6b98a1`과 #568 내비게이션 계약을 기준으로 한다. 27개 app 라우트의 API·인증 가드·폼 값·실제 기능은 유지한다. 데이터 예시는 실제 운영 상태의 증거로 사용하지 않는다.

## 실제 메뉴 대응

| 섹션 | 항목 → locale 뒤의 실제 경로 |
|---|---|
| 개요 | 대시보드 → `/dashboard` |
| 패키지 · 배포 | 패키지 → `/dashboard/packages`, 스코프 → `/scopes`, 미러 → `/dashboard/mirrors`, 서명 → `/dashboard/signing`, 인증서 → `/dashboard/signing/certificates`, 신뢰 루트 → `/dashboard/signing/trust-roots` |
| 관측 · 보안 | 분석 → `/dashboard/analytics`, 보안 → `/dashboard/security`, 감사 로그 → `/audit` |
| 연동 | JFrog → `/dashboard/integrations/jfrog`, CI 스니펫 → `/dashboard/integrations/snippets`, 토큰 → `/tokens`, 웹훅 → `/dashboard/webhooks` |
| 조직 관리 | 멤버 → `/team`, SSO → `/sso`, 결제 → `/billing`, 조직 설정 → `/settings` |
| 개인 계정 | 내 계정 → `/account`, 알림 → `/dashboard/notifications` |

기존 20개 경로를 보존한다. 별도 팀 계층·연동 허브·운영자·설계 노트 등 미구현 목적지를 추가하지 않는다. `/team`은 현재 조직 멤버 관리이며 별도 팀 모델 구현을 뜻하지 않는다. 고객 조직 Owner를 서비스 Operator로 해석하지 않는다.

27개 패턴과 3언어의 활성 항목은 AppShell 단위 테스트의 독립 경로 계약으로 검증한다. 패키지 상세는 패키지, 인증서 상세는 인증서, 릴리스 서명 상세는 서명이 활성화된다. `/dashboard/new`는 기존 조직 생성이며 패키지 게시 화면으로 바꾸지 않는다. 결제 checkout/fail/success는 결제 메뉴에 속한다.

## 반응형과 상호작용

데스크톱 사이드바는 승인된 264px 프레임과 섹션 간격을 사용한다. 메뉴는 내부에서 스크롤하며 직접 URL 진입 시 활성 링크를 보이도록 한다. 본문 입력 초점은 옮기지 않는다. 개인 프로필에는 실제 사용자 이름·이메일을 사용한다.

1024px 미만은 본문 폭을 확보하기 위해 아이콘 레일 대신 메뉴 선택 영역과 커스텀 시트를 제공한다. 실제 a/Next Link를 사용해 선택된 부모 메뉴로 이동하거나 새 탭을 여는 의미를 보존한다. Native select로 대체하지 않는다. 시트 내부의 역할은 명령 menuitem이 아닌 탐색 링크다. Enter/Space와 방향키로 열고, 활성 링크로 초점을 이동한다. Tab/Shift+Tab은 시트 안에서 순환하며 Escape·닫기·배경 선택 후 트리거로 돌아간다. 데스크톱 폭으로 바꾸면 시트를 닫고 활성 링크로 초점을 옮긴다. body 스크롤 잠금은 닫힘·이동·언마운트 시 복구한다.

태블릿도 전체 20개 링크와 긴 번역을 읽을 수 있도록 모바일 메뉴 방식으로 표시한다. 이는 실제 필드가 많은 27개 제품 화면의 폭을 확보하기 위한 반응형 기준이며 시안의 좁은 화면 접힘 의도를 유지한다.

로그아웃 라벨과 터치 영역을 모바일 메뉴에서도 유지한다. POST 성공 때만 로그인으로 이동하는 기존 처리를 보존한다. 두 위치의 테마 컨트롤은 같은 html data-theme를 관찰해 화면 폭 변경 후에도 상태·아이콘이 일치한다.

## 본문·폼·표·상세

공통 카드의 #572 여백 규칙을 유지하고 콘솔 텍스트 입력 최소 44px, textarea 최소 112px, 컨테이너 내 폭과 제목 단어 경계를 적용한다. 체크박스·라디오·숨김/시각적 숨김 입력은 크기 규칙에서 제외한다. 필드 이름·값·초기값·required/disabled·제출 계약을 변경하지 않는다. 표는 기존 내부 스크롤 경계를 유지한다. 27개 본문을 캡처·직접 열어 확인하고 데이터 수·실제 API 필드 차이를 허위 정보로 채우지 않는다.

R04/R05는 org 쿼리, R20은 version 쿼리를 포함해 실제 경로를 확인한다. 서명 상세의 기본 fixture는 항목 없음 상태이며 별도 console-details E2E가 서명 있음·없음을 응답 계약에 맞춰 검증한다. registryAttestation은 실제 서버가 제공하지 않는 상태로 표시한다. 해당 fixture는 암호학적 검증이나 실제 배포·결제 성공의 증거가 아니다.

## 조직·권한·세션 경계

| 여정 ID | 현재 상태와 행동·도착·복귀 | 근거·후속 |
|---|---|---|
| CS0 | 조직 0개: 멤버십 없음과 기존 `/dashboard/new` 생성 진입. 내 계정은 `/account` | AppShell zero memberships 단위 테스트; 실제 생성 가드는 유지 |
| CS1 | 조직 1개: 기존 멤버십 미리보기 → 대시보드의 조직 목록. 페이지별 기존 선택 사용 | 27개 화면 fixture·메뉴/뒤로가기 E2E |
| CS2 | 조직 다수: 기존 slug 정렬의 첫 미리보기와 실제 개수 표시. 전역 선택기로 가장하지 않음 | AppShell several memberships 단위 테스트; 실제 선택/URL/cache 정합 #584 |
| CS3 | 권한 없음: 현재 로그인 사용자 메뉴 가시성은 보존. 업무 권한은 기존 페이지/API가 검사 | member+owner 미리보기와 Operator 메뉴 부재 단위 테스트; 실제 권한 회수·캐시 #587 |
| CS4 | 세션 없음/만료: 기존 app 서버 가드가 locale 로그인으로 보냄. 보호된 상세를 먼저 노출하지 않음 | console-shell localized session guard 및 auth E2E |
| CS5 | 메뉴 취소/이동/뒤로가기: 취소는 폼 값을 유지하고 새 토큰 발급 없음. 링크로 실제 경로 이동, 뒤로가기로 원래 페이지 복귀 | console-shell draft 보존·링크·뒤로가기·초점·resize E2E |

Me.memberships의 식별자는 organizationID이며 업무 OrgMembership의 id와 구분한다. 이 작업은 식별자·데이터 캐시·권한 정책을 새 전역 모델로 바꾸지 않는다. 서명 화면의 기존 `?org=` 정규화와 signing.org 탭 저장소도 유지한다. P2에서 컨텍스트가 바뀌면 이 대응과 테스트를 다시 검증해야 한다.

## 검증 근거

기본 인벤토리 R01~R27, 3언어·두 테마·390/1280의 324개 조합과 768px 메뉴 검증을 구분한다. fixture는 소유한 일회용 in-memory API와 합성 세션만 사용한다. API 반환·실제 가드 상태와 시안 예시를 구분하며, VoiceOver 음성 점검은 사용자 결정으로 제외한다. 키보드·역할·이름·선택/확장·초점·터치 에뮬레이션은 유지한다.

설계 근거: Next.js의 usePathname/Link와 Client 경계, Apple HIG Sidebars의 관련 항목 그룹화, W3C APG의 모달 초점·명명된 탐색 영역을 참고했다. https://www.w3.org/WAI/ARIA/apg/patterns/dialog-modal/ , https://www.w3.org/WAI/ARIA/apg/practices/landmark-regions/ , https://developer.apple.com/design/human-interface-guidelines/sidebars
