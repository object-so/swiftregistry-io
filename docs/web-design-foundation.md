# 웹 공통 디자인 기반

#572는 P0 시안의 공통 기반을 적용한다. 개별 공개·인증 화면은 #574, 사용자 셸의 구조는 #575,
문구·SEO는 #576, 전체 상태와 시각 회귀는 #578, 모션은 #579에서 이어서 검증한다.

## 기준

Claude Design 프로젝트는 `47e0cba6-fcc4-4336-a601-efe4b49abe11`이다. 최종 원본 ZIP SHA-256은
`81e5ee1b36c0556d7896dbd2764be0f62e84ed2260f702fa59e37ea2cf8c4b5e`이며 P0 수용 근거는
[#563](https://github.com/object-so/swiftregistry-io/issues/563#issuecomment-6679775844)에 있다.
원본·비교 캡처·로컬 인계 번들은 gitignore 경로에 보존한다.

| Object DS·시안 규칙 | 제품 토큰·컴포넌트 | 사용처 |
|---|---|---|
| Pretendard Std·언어별 fallback | globals.css의 font-sans, 기존 self-host woff2 | 모든 locale 레이아웃 |
| 일반 본문 행간·수치 정렬 | base body의 1.6·tabular figures | 공통 본문, 개별 leading 유틸리티는 유지 |
| 오렌지·어두운 CTA 글자 | accent #F05138, on-accent #1A0B06 | Button·링크 CTA, 일반 글자 대비 5.43:1 |
| 공개 본문 최대 폭 | container-6xl 1200px | 공개 페이지와 공통 Header·Footer |
| 일반 카드 내부 여백 | Card·sr-card: 모바일 16px, 640px 이상 24px | 공개 카드·콘솔 패널 |
| v2 심볼·워드마크 간격 | Logo: 28px 예약 영역·object-contain·8px 간격 | 공개·인증 헤더, 공개 푸터, 앱 사이드바 |
| 좁은 화면 최소 폭 | Card·CodeBlock·가입 그리드의 min-width 제어 | 긴 코드와 번역을 가진 폼·패널 |
| 기본 규칙보다 개별 스타일 우선 | base/components/utilities 레이어 | 링크 색상, 폼·목록의 여백 예외 |

기존 다크·라이트 표면과 보조 글자색은 유지한다. 새 프레임워크·의존성·클라이언트 데이터 요청을
추가하지 않는다. 시안의 예시 수치·역할·조직·성공 상태를 실제 데이터나 기능으로 복제하지 않는다.

## 심볼 원본과 배포

Codex ImageGen의 채택된 v2 원본 SHA-256은
`c5fab980322c62fb3b8c4ce6d4aaac5f94431b8ace2b42e3f25634273d6bd96b`다.
사용자 결정에 따라 기존 Sharp로 가로 192px·비례 높이 189px의 배포 사본을 내보냈다.
원본은 유지하고 crop·팔레트 양자화 없이 RGBA PNG로 압축했다. 최대 승인 크기 52px의 DPR 3 표시를 지원한다.
`web/public/brand/swift-registry-symbol.png`는 23,701바이트이며 SHA-256은
`3187d9e5544dff85f16e43e4ca98cb91ec9aa26f3ff9716f0d828b07a66dcd7d`다.
공통 Logo는 이 정적 파일을 직접 제공한다. Next Image의 unoptimized는 이미 최적화한 사본에 대한
추가 런타임 변환을 생략해 읽기 전용 서버에서 이미지 캐시 쓰기가 필요 없게 한다.
28×28 영역을 예약하고 object-contain으로 원본 비율을 유지한다. 인접 워드마크가 있으면 이미지는
장식용 alt를 사용하고 iconOnly는 Swift Registry라는 이름을 제공한다.

## 화면별 예외와 후속

- 인증 폼은 기존 p-7, 좁은 목록 행은 py-3을 유지한다. 기본 카드 CSS보다 유틸리티가 우선한다.
- 공개 히어로·터미널·인증 구성의 세부 배치는 #574에서 시안과 맞춘다.
- 앱의 아이콘 레일·조직 표시·메뉴 순서와 데이터는 유지한다. 모바일 셸·섹션은 #575,
  실제 조직 전환과 권한은 #584 이후의 책임이다.
- CodeBlock은 지역 가로 스크롤과 키보드 접근·복사 원문을 유지한다. 텍스트를 잘라 페이지 넘침을
  감추지 않는다. 가입 화면은 한 열의 minmax 트랙과 min-width 제어로 코드의 최소 폭을 제한한다.
- 문서·패키지 상세·표의 화면별 배치는 #577/#578에서 별도로 검증한다.
- 결제 실패 경로는 기존 alert와 복귀 링크를 유지한다. 시안의 성공 상태를 결제 결과로 사용하지 않는다.

## 검증

필수 lint·단위 테스트·빌드·E2E를 실행한다. Logo 테스트는 워드마크 유무에 따른 접근성 이름을,
brand-foundation E2E는 ko/en/ja·두 테마·390/1280px에서 이미지 로드·예약 크기·CTA 대비·카드 여백과
인증 화면의 넘침을 검증한다. 실제 페이지·단계별 캡처 결과와 fixture·도구 버전은 #572에 기록한다.
정적 토큰·목업 API의 통과는 실제 서버 인증·결제·운영 배포의 성공이 아니다.
