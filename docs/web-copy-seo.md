# 웹 문구와 검색 메타데이터

#576은 제품 기능을 추가하지 않고 ko/en/ja 문구와 공개 주소 선언을 맞춘다. 공개 정본은
`https://swiftregistry.io`다. app→console 및 운영자 호스트 전환은 P2/P3에서 수행한다.

## 문구 기준

- 조직 소유자 / organization owner / 組織の所有者를 고객 조직 역할로 사용한다. 플랫폼 운영자와 구분한다.
- 몇 분 안에 시작, 캐시 적중률 87%, 월 21.4시간 절약처럼 검증 없는 도입 시간·성과 수치는 사용하지 않는다.
- 제품 소개의 시크릿 스캔 제공 주장은 제거한다. 서명 정책·체크섬·감사 로그와 악성 코드 부재 보장의 한계를 설명한다.
- 사용 사례의 60% 단축·월 21시간 절약·규정 준수 보장을 실제 비교/검토 안내로 바꾸고, 없는 Team/Business 요금제 배지를 활용 예시로 표시한다.
- 별도 바이너리 호스팅, 자동 GitHub 가져오기·마이그레이션 PR은 계획으로 표시한다. 조직 구성원·역할·SSO와 SCIM/IP 요구사항을 구분한다.
- Free와 Enterprise 가격의 기간 접미사는 의도적으로 비어 있다. 나머지 사전 항목은 비어 있지 않아야 한다.
- 3언어 키와 `{name}` 형태의 치환 변수 집합을 검사한다. 코드 명령·role 식별자는 번역하지 않는다.
- 보안 문구는 서명된 릴리스의 무결성·신뢰 정책을 설명한다. warn은 허용하고 reject는 거부한다. 패키지 서명과 설치 시 SwiftPM 신뢰 설정을 같은 보장으로 표현하지 않는다.

## 주소와 색인 판정

| 대상 | canonical | 언어 alternate | 색인 정책 / 사이트맵 |
| --- | --- | --- | --- |
| 홈·제품·Enterprise·가격·신뢰·배포·사용 사례·JFrog·영업 문의·FAQ·상태 | 각 `/{locale}{path}` | ko/en/ja 자기 참조와 상호 참조, x-default는 설정된 기본 언어 | index 허용, 포함 |
| 문서 8개 본문 | 각 본문 주소 | 같은 언어 집합 | index 허용, 포함 |
| `/docs` | 각 locale의 문서 허브 주소 | ko/en/ja 자기·상호 참조와 x-default | #577에서 실제 허브로 반영하고 사이트맵 포함 |
| 이용약관·개인정보·환불 | 문서별 locale 주소 | 실제 9개 번역 파일에 대응 | 공개 시 포함, `LEGAL_PUBLISHED=false`이면 404/noindex·사이트맵 제외 |
| 패키지 카탈로그와 검색·페이지 쿼리 | 선언 없음 | 선언 없음 | 예시 데이터이므로 noindex, follow; 사이트맵 제외. 실제 검색 연결은 #577/P4 |
| 공개 패키지·릴리스·인시던트 상세 | 식별자를 URL 인코딩한 자기 주소 | 동일 리소스의 ko/en/ja UI 주소 | 동적 존재 판정 유지, 404는 Next noindex. 임의 ID를 사이트맵에 생성하지 않음 |
| 로그인·가입·복구·초대·온보딩·인증 콘솔 | 선언 없음 | 선언 없음 | 공통 레이아웃 noindex, nofollow; 사이트맵 제외 |
| 별칭 도메인 | 인프라의 정본 redirect | 해당 없음 | P2에서 실제 DNS/HTTP 이관 검증 |

`robots.txt`는 크롤링을 허용해 인증 화면의 noindex를 읽을 수 있게 한다. robots/noindex는 접근 제어가 아니며 기존 세션·호스트 가드를 대체하지 않는다. 사이트맵에는 수정 시각을 추정해서 넣지 않는다.
Open Graph의 언어는 규격에 맞는 `ko_KR/en_US/ja_JP`이며 검색용 hreflang `ko/en/ja`와 구분한다.
공유 메타데이터는 각 페이지의 실제 제목·설명·주소와 기존 심볼 PNG를 사용한다. 로컬 미리보기에서도 정본은 운영 공개 주소를 선언한다.

## 텍스트 CTA 대비

제품 소개 링크의 라이트 테마 hover와 보안 대시보드의 텍스트 링크 2개는 surface 배경에서 3.35:1로 미달했다. 실제 텍스트는 기존 accent-ink 토큰을 유지하고 hover 밑줄로 피드백을 준다. 장식 SVG·차트와 로고의 브랜드 색은 유지한다. 채운 버튼뿐 아니라 텍스트 링크도 기본/hover/focus를 구분해 계산하며 CSS 전환 완료 후 끝 상태를 검사한다.

## 초기 메뉴 상호작용

Linux E2E에서 초기 HTML의 메뉴 버튼이 활성화돼 있지만 아직 키보드 이벤트 처리가 연결되지 않은 경합을 재현했다. 모바일 메뉴는 초기 hydration과 최초 경로 정리가 끝난 뒤 활성화한다. E2E는 스크립트를 보류해 초기 비활성을 확인하고, 해제 후 첫 Enter로 메뉴가 열리는지 검사한다. 시간 제한·재시도·기대 동작은 완화하지 않는다.

## 검증과 한계

- 실제 HTML의 자기 canonical, 언어 집합, 상호 참조를 22경로×3언어로 검사한다. 합성 서비스의 결과는 운영 DNS나 검색엔진이 선택한 canonical의 증거가 아니다.
- Playwright는 인증 noindex, 사이트맵/robots, 데모 카탈로그 noindex, 390px 3언어·두 테마와 활성 CTA의 기본/hover/focus 대비 4.5:1 이상을 검사한다. 비활성 항목은 활성 CTA 대비 판정에서 제외하며 기존 키보드/disabled 테스트를 유지한다.
- Lighthouse CLI 13.4.0 / Chrome 156, 동일 `http://127.0.0.1:15720/ko`, 모바일 기본 simulated 조건으로 전후 측정한다. 공개 페이지 비교 기준은 변경 전 `f1de808e0321eb60186ebbe7b8823d5da419d1a1`, 변경 후 `9aad3eeea6db1a191485f41fb8467bf7c73d6842`이며 빌드 ID를 실행 근거에 보존한다. 최종 전후 성능은 69→69이며 중간 측정 70은 변동이다. 성능 개선을 주장하지 않는다. 접근성 100, 모범 사례 96→100, SEO 100은 자동 감사 범위이며 SEO 완전성·실사용 Core Web Vitals·검색 노출을 보장하지 않는다.
- VoiceOver 음성 검증은 사용자 결정으로 제외했다. 운영 배포 및 실제 검색 색인 확인은 최종 배포 단계에서 별도로 수행한다.
- Claude Design은 Opus 5.5 / Low를 확인하고 노력 변경 확인을 눌러 수정했다. Main 운영자 진입 안내와 홈/신뢰 카드의 소유자 문장을 3언어로 정렬하고, 텍스트 링크 hover를 accent-ink와 밑줄로 맞췄다. 원본 P0 ZIP을 덮어쓰지 않았다. 새 ZIP SHA256: `d80c22fdd7d52d1a529233daebdba324f6a80b958d12679e2266013b3bb4d9f9`.

## 근거

- [Next.js Metadata](https://nextjs.org/docs/app/api-reference/functions/generate-metadata)
- [Google 다국어 페이지](https://developers.google.com/search/docs/specialty/international/localized-versions)
- [Google noindex](https://developers.google.com/search/docs/crawling-indexing/block-indexing)
- [Open Graph protocol](https://ogp.me/)
- [Apple HIG Writing](https://developer.apple.com/design/human-interface-guidelines/writing)

변경은 문구·메타데이터·정적 검색 안내뿐이며 데이터 마이그레이션이 없다. 해당 커밋을 역변경하면 되돌릴 수 있다. 기존 인증·결제·서명 정책의 동작은 변경하지 않는다.
