# 공통 커스텀 드롭다운

## 범위

#573은 기본 select 14곳(9개 컴포넌트)을 `web/components/Select.tsx`로 교체한다. 모두 검색 입력 없는 단일 선택이다. API·서버 권한·옵션 값은 변경하지 않는다.

| 컴포넌트 | 선택 대상 | 초기값과 제출 계약 |
|---|---|---|
| LangToggle | 언어 | 현재 locale, 경로·query·hash 보존 |
| PublicPackageReleases | 릴리스 | 현재 버전, 빈 값 placeholder, 철회 버전 제외 |
| PackagesManager | 조직 | controlled orgID, Workspace 재생성 |
| CertificateDetail | 조직 | controlled orgID, pending 비활성 |
| ObservationDashboard | 조직 | controlled orgID, 기존 권한 경계 유지 |
| SigningManager | 조직·서명 종류·정책 | orgID / publisherSignature / 기존 정책 또는 warn; kind·enforcement FormData 유지 |
| JFrogManager | 조직·저장소 종류·자격 증명 종류 | orgID / virtual / environmentVariable; 기존 FormData 유지 |
| IntegrationSnippetManager | 플랫폼·인증 방식 | 기존 controlled 값; 선택 변경 시 이전 결과 제거 |
| TeamInvitations | 초대 역할 | member; role FormData, form.reset 시 초기값 복귀 |

비동기 옵션은 controlled 값을 유지한다. uncontrolled 값이 아직 옵션에 없으면 첫 활성 옵션을 표시·제출한다. 빈 목록은 제출 필드를 비활성화한다. 실제 빈 문자열 옵션은 유효한 값이다. 기존 fieldset 비활성화를 유지하고 열려 있는 동안에도 상태 변경을 감지한다. 오류 설명은 aria-describedby, 오류 상태는 aria-invalid로 연결한다.

## 상호작용

데스크톱은 버튼 combobox와 listbox 패턴이다. 포커스는 버튼에 남고 aria-activedescendant로 탐색 항목을 전달한다. 방향키·Home/End·PageUp/Down·접두 문자 탐색을 지원한다. 반복 문자는 같은 첫 글자 항목을 순환한다. Enter/Space 또는 Tab은 탐색 값을 확정하고 Escape·외부 클릭은 취소한다. 비활성 옵션은 건너뛴다.

640px 이하 또는 공간이 부족한 화면은 커스텀 dialog 시트를 사용한다. listbox에 초점을 두고 Tab/Shift+Tab은 모달 안에 머문다. 선택·닫기·Escape 후 트리거로 돌아간다. native select는 사용하지 않는다. 데스크톱 Popover API와 모바일 dialog는 상위 레이어의 잘림과 포커스 경계를 처리한다. 상위 dialog 안에서도 동작한다.

긴 옵션은 목록에서 줄바꿈하고 트리거에서는 말줄임한다. 목록의 내부 여백과 scroll-margin은 소수점 글자 높이에서도 마지막 옵션이 잘리지 않도록 한다. 셀렉터 변경은 상위 form change 이벤트 대신 필요한 결과 초기화 콜백을 명시적으로 호출한다.

## 검증과 한계

공통 단위 테스트는 값·폼 초기화·키보드·외부 클릭·비활성·비동기 옵션을 검증한다. 실제 React 컴포넌트를 사용하는 테스트 전용 Vite fixture는 제품 라우트에 포함되지 않는다. Playwright 29개 사례는 ko/en/ja, dark/light, 390/768/1280 및 640×450 DPR2의 리플로 조건, 긴 옵션·터치·키보드·중첩 레이어·빈 목록·오류를 검증한다. 리플로 조건은 브라우저의 실제 200% 확대 실행과 구분한다.

접근 가능한 이름·역할·상태·초점은 자동 검증하며 실제 스크린리더 음성 출력은 별도 확인 대상이다. P2에서 조직 전환 또는 URL 정책이 바뀌면 조직 선택 호출부와 언어 이동을 다시 검증해야 한다. 성능 향상은 주장하지 않으며 새 의존성은 추가하지 않는다.
