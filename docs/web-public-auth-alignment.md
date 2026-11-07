# 공개·인증·온보딩 화면 정렬

#574의 시안 정본은 P0 수용 ZIP(`f27be341971ee13055e93777ba6fff1fae2ce8a078928de81230235d5d6b98a1`)이다. 공개 25개·인증 7개 라우트 패턴을 #564의 R ID와 연결한다. 원본·오프라인 번들과 캡처는 gitignore 영역에 보존하며 제품 저장소에 내보내기 원본을 커밋하지 않는다.

## 적용

- 공개 헤더는 제품·엔터프라이즈·패키지·문서·가격의 다섯 진입과 커스텀 콘솔 메뉴를 제공한다. FAQ·상태 목적지는 하단 링크를 유지한다. 사용자 콘솔은 기존 appHref를 사용한다. 운영자 콘솔은 비활성이며 새 호스트나 권한을 제공하지 않는다.
- 홈의 1200px 프레임, 두 열 비율·간격·제목 크기와 터미널 제목줄·구문 색상·독립 복사 막대를 정렬한다. 명령과 출력은 예시로 구분하며 성능 수치나 성공 실행을 꾸미지 않는다. 제품·직접 측정·공급망 검증 구간을 시안 순서로 배치한다.
- 복사 막대는 기존 CodeBlock의 성공·실패 처리와 타이머 회수를 재사용한다. 홈은 Server Component를 유지한다. benchmark 안내는 별도 복사본에서 측정하도록 안내하며 전역 cache나 고정 임시 폴더를 삭제하는 명령을 제공하지 않는다.
- 로그인은 52px 브랜드 심볼·420px 프레임·44px 입력·48px 기본 제출 버튼을 사용한다. 패스키는 보조 버튼으로 배치하고 SSO 조직 입력은 명시적으로 펼친다. 접힘 상태는 입력값을 지우거나 인증 요청을 보내지 않는다.
- 가격·제품·패키지·신뢰 페이지의 프레임·카드·검색창 폭과 제목 간격도 정렬한다. Pro 금액은 기존 proPrice/월 9,900원·VAT 포함을 유지하며 금액과 설명만 분리한다. 문의 목적지와 결제 동작은 바꾸지 않는다.
- 신뢰 페이지는 승인된 네 가지 정책 카드와 서명 한계·사고 참고자료를 사용한다. Aqua·Red Hat·싱가포르 CSA의 공식 원문을 재확인했다. 다른 생태계의 사건을 Swift 패키지 피해나 이 서비스가 차단한 사건으로 설명하지 않는다. 발행 정책 설정 주체는 실제 API에 맞춰 조직 소유자(Owner)로 구분한다.
- Footer는 제품·엔터프라이즈·지원 세 그룹으로 구성하고 법무 링크·사업자 정보·저작권을 별도 행에 보존한다.
- 가입의 지원하지 않는 역할·회사명·소셜 로그인은 추가하지 않는다. 고정 패키지 수·소요 시간 예시는 제거한다. 기존 오류·TOTP·패스키·SSO·복구 capability와 안전한 복귀 처리는 유지한다.

## 시안과 제품의 경계

| 구간 | 적용·차이 | 책임 |
|---|---|---|
| 공통 공개 셸 | 승인 내비게이션·콘솔 메뉴·공통 심볼/여백 | #572~#574 |
| 홈 | 터미널·제품/측정/보안 구조와 승인 3언어 문구. 가져오기는 계획 표시 | #574, 전체 용어 감사 #576 |
| 공개 개별 페이지 | 가격·제품·패키지·신뢰의 개별 프레임과 공통 셸을 정렬한다. 플랫폼 필터·북마크 등 미구현 기능은 추가하지 않는다. 실제 API·예외 상태를 유지하며 라우트별 대응은 인벤토리에 둔다 | #574, 문서·검색 #577 |
| 로그인·가입 | 실제 지원 수단만 유지. 미지원 소셜·가입 회사/역할은 생략 | #574, 소셜 #589/#590 |
| 복구·초대 | 토큰 제거·capability·상태 의미를 보존. 시안 예시 결과를 서버 성공으로 대체하지 않음 | #574 회귀 |
| 온보딩 | 기존 네 단계·실제 조직 생성/읽기·명시적 토큰 발급을 보존하고 짧은 진행 라벨·연결선·선택 카드 간격을 적용한다. 시안의 요약 단계 수와 구분 | #574 회귀 |
| console/admin 호스트 | 기존 app 진입 유지, 운영자 비활성. 새 호스트 표시로 연결 완료를 가장하지 않음 | #581~#583, #591~#595 |

## 진입과 조직 여정

| 조건 | 현재 행동·도착·복귀 | 검증 연결 |
|---|---|---|
| 미인증 | 사용자 콘솔 링크 → 기존 대시보드 가드 → 해당 언어 로그인. 공개 로고로 공개 화면 복귀 | public-alignment·auth E2E, loginReturnPath 단위 테스트 |
| 조직 0 | 온보딩에서 로컬 목적·scope 단계 후 명시적 조직 생성. 건너뛰기는 대시보드 | OnboardingFlow 단위 테스트의 local steps/create, onboarding E2E |
| 조직 1 | owner 조직 이어가기 → 해당 ID의 scope/token/package 읽기. 자동 토큰 발급 없음 | resumes only an owner organization 단위 테스트 |
| 조직 다수 | 누른 owner 조직 ID로 읽기. 조직 컨텍스트의 탭별 전역 전환은 후속 P2 | chosen owner organization 단위 테스트, #584 |
| 권한 없음 | owner가 아닌 조직은 온보딩 이어가기에서 제외. 서버 인가를 UI로 대체하지 않음 | owner organization 단위 테스트, #584/#587 |
| 세션 만료 | 읽기 401 또는 온보딩 세션 가드 → locale 로그인. 실제 안전한 복귀 정책 유지 | expired resume 단위 테스트, onboarding·auth E2E, loginReturnPath 단위 테스트 |
| 뒤로가기 | 기존 URL 가드와 로그인 복귀 정규화를 유지. 온보딩 로컬 단계 이력을 새 URL 상태로 만들지 않음 | public-alignment E2E·loginReturnPath 단위 테스트, #583 결정 시 재검증 |

## 복구 상태

accepted는 요청 202의 열거 방지 안내, confirmed는 명시 제출 204 이후 결과다. invalid는 잘못된 링크/입력, unavailable은 capability가 꺼졌거나 503인 상태다. AccountRecovery 상태 로직은 변경하지 않는다. recovery E2E는 GET으로 토큰을 소비하지 않음·URL/DOM/storage 비노출·재로드 재사용 방지·현재 계정 이메일만 사용·비활성 capability를 검증한다. 실제 이메일 전달이나 외부 SSO/OAuth 성공을 mock 테스트로 증명하지 않는다.

## 조사 근거와 검증 경계

- Next.js Server/Client 조합 문서: https://nextjs.org/docs/app/getting-started/server-and-client-components
- W3C 폼 라벨과 피드백: https://www.w3.org/WAI/tutorials/forms/labels/ 와 https://www.w3.org/WAI/tutorials/forms/notifications/
- Apple HIG 온보딩·점진적 공개는 보조 설계 근거이며 웹 ARIA/API 계약의 대체 근거가 아니다: https://developer.apple.com/design/human-interface-guidelines/onboarding
- 공급망 사건의 공식 근거: https://www.aquasec.com/blog/trivy-supply-chain-attack-what-you-need-to-know/ , https://access.redhat.com/security/vulnerabilities/RHSB-2026-006 , https://www.csa.gov.sg/alerts-and-advisories/advisories/ad-2026-009/ (2026-11-07 재확인).
- 기존 디자인 시스템과 승인 시안을 유지한다. design-taste-frontend의 다른 방향 추첨·색상 변경 대신 현재 시안 비교를 적용한다. 실제 스크린리더 음성 점검은 사용자 결정으로 제외한다. 키보드·이름/역할·상태·초점·터치 검증은 유지한다.
- 시안 HTML 파싱 중 `{{ mmIcon }}` SVG 템플릿 경고와 favicon 404는 오프라인 시안 런타임의 관찰이다. 제품 렌더 오류나 외부 인증 검증으로 해석하지 않는다.
