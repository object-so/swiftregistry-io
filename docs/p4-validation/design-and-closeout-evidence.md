# 디자인 산출물과 이슈 감사

2026-12-01에 [#607](https://github.com/object-so/swiftregistry-io/issues/607)의 증거를 대조했다. 디자인 원본, 오프라인 재현, GitHub 등록, 제품 배포를 각각 판정한다.

| 항목 | 현재 근거 | 후속 확인 |
| --- | --- | --- |
| 최종 내보내기 | 2026-12-01 Claude Design의 무료 Project archive에서 SHA-256 `9579436e8b087641cbe90799ef3fe2039b3e720565316e406caa1ebaf5cb5d9a`를 확보했다. 항목 28개와 CRC 오류 0건을 확인했다. | 이전 보관본 `cf572b03f4e4801302220fb23560ce9684461c43f7d48c97b5088e4999f07c5b`와 비교한 결과 내부 경로와 모든 파일의 바이트가 같았다. [내보내기 기록](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7295584980) · [비교 기록](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7295603875) |
| 공개 사이트와 사용자 콘솔 | `Swift Registry.dc.html`의 화면 인덱스 74개를 한국어·영어·일본어, 390×844·1280×900, 다크·라이트로 실행했다. 기존 444회와 후속 444회가 모두 통과했다. [수용 원장](acceptance-ledger.md)은 이 기록을 `SR-DESIGN-607-MATRIX-01`로 부른다. 시안만 연 기록이며 제품과 비교한 기록이 아니다. | 인덱스에 포함되지 않은 세부 상태와 운영 UI 수용을 확인해야 한다. [기존 화면 시험](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7295862308), [후속 시험](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7374396614) |
| 운영자 콘솔 | 새 ZIP의 `Swift Registry Admin.dc.html`에서 진입점 18조합, 내부 메뉴 11개, 상세 6개를 검증했다. 390px에서 상세 6개를 한국어·영어·일본어와 다크·라이트로 조합해 36회 통과했다. Enter·Space 열기, 목록 초점 복귀와 가로 넘침을 확인했다. | 운영 권한·감사 정책과 운영 호스트는 #587·#593·#595에서 검증한다. [운영자 키보드 시험](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7295886879) |
| 운영자 상세 주소 | 390px에서 6개 상세의 새 탭·새로고침·뒤로·앞으로 이동과 행 초점 복귀를 확인했다. 존재하지 않는 대상 여섯 건은 샘플을 노출하지 않았다. | [주소 시험](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7295963352) · [누락 시험](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7296021650) |
| 475px와 히어로 | 두 진입점의 475px 12조합에서 폰트 로드와 가로 넘침 부재를 확인했다. 공개 히어로는 390×844와 1280×900, 3언어와 두 테마의 12조합에서 문구·명령·감소 모션을 검증했다. 일반 모션의 커서 시작 및 종료도 확인했다. | [475px](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7296042976) · [히어로](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7296073259) · [일반 모션](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7296109108) |
| 제품 대응표 | 74개 시안 중 59개를 v0.19.0 후보의 제품 경로나 단계와 연결했다. 15개는 시안 전용, 비활성 흐름 또는 관련 제품 화면에서 추가 확인이 필요한 항목이다. | [화면 대응표 확인](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7297628770) · [공개 홈 운영 기준선](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7296132594) |
| 오프라인 런타임 | ZIP 밖에서 해시를 확인한 세 파일을 지정 URL에만 제공한다. 오프라인 런타임은 원본 ZIP의 일부가 아니다. | ZIP 교체 시 원본과 제공 파일의 해시를 다시 확인한다. |
| GitHub 추적 | P0~P4 에픽 5개, 하위 연결 41개, 노드 46개, 의존 연결 82개를 API로 확인했다. 해당 범위에서 순환은 0건이었다. #620은 #596의 하위 이슈이며 #607의 선행 조건이다. | 이슈 종료와 배포 후 열린 이슈 및 PR을 다시 집계한다. [관계 검사](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7295250598) |

외부 런타임은 로컬 manifest에 저장한 URL의 요청만 가로채고 나머지 외부 요청을 차단한다.

새 ZIP의 두 진입점에서 각각 브라우저 18조합을 통과했다. 너비 390·768·1280px, 한국어·영어·일본어, 다크·라이트를 조합했다. 새 컨텍스트에서 감소 모션을 적용하고 외부 연결을 차단했다. 두 진입점의 가로 넘침·페이지 오류·깨진 이미지는 0건이다. 매트릭스 캡처 72장과 운영자 보조 캡처 17장을 보존했다. [진입점 시험](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7295627831)

| 런타임과 배포원 | 버전과 라이선스 | SHA-256 |
| --- | --- | --- |
| UNPKG React UMD | 18.3.1, MIT [React 원문](https://github.com/react/react/blob/v18.3.1/LICENSE) | `d949f1c3687aedadcedac85261865f29b17cd273997e7f6b2bfc53b2f9d4c4dd` |
| UNPKG React DOM UMD | 18.3.1, MIT [React 원문](https://github.com/react/react/blob/v18.3.1/LICENSE) | `35f4f974f4b2bcd44da73963347f8952e341f83909e4498227d4e26b98f66f0d` |
| UNPKG Babel Standalone | 7.26.4, MIT [Babel 원문](https://github.com/babel/babel/blob/v7.26.4/LICENSE) | `a12872ea8da3d29b2a296c51bfac7c482e81419c755f2207a49ad9b77200f4ea` |

공개·사용자·운영자 시안의 세부 상태와 운영 UI 정합, 제품 배포 및 이슈 종료는 별도 근거가 필요하다. [v0.19.0 후보 CI](https://github.com/object-so/swiftregistry-io/actions/runs/46535433920)를 추적한다.

## 최종 시안과 제품의 대조(2026-12-25)

2026-12-25에 최종 시안 ZIP(SHA-256 `9579436e…`)과 `b77516f`의 로컬 production 빌드를 같은 브라우저(Playwright 1.66.0, Chromium 160.0.8195.19)로 열어 대조했다. 조합은 3언어 × 390×844·1280×900 × 2테마 × 2모션이다. 제품의 응답은 모의 API가 만들었고 운영 서버는 쓰지 않았다. 시안 원본과 캡처는 커밋하지 않는다. 최종 ZIP 파일은 보존본에 없지만, ZIP을 푼 시안 파일 28개(`design/`), 캡처 PNG 4,754장(`shots/`), 로그와 해시 목록은 Git이 무시하는 로컬 보존본 `.agent/reconcile-20261217/evidence-20261225/w12/matrix/`에 있다. 아래 수는 작업자 보고와 보존한 로그에서 옮겼다. 시험 ID와 도구, 로그 위치는 [수용 원장의 시험 ID 표](acceptance-ledger.md#598-605-606-607-시험-id)의 `SR-DESIGN-607-FINALZIP-01`, `SR-DESIGN-607-FINALZIP-HERO-01`, `SR-DESIGN-607-FINALZIP-OPERATOR-01`에 있다.

| 구분 | 쌍 | 직접 연 쌍 | 측정만 한 쌍 |
|---|---:|---:|---:|
| 같은 상태를 비교한 쌍 | 1,956 | 163 | 1,793 |
| 화면 형태가 다른 쌍(`empty-org-none`, `org-choose`, `error-503`) | 72 | 6 | 66 |
| 제품이 시안의 상태를 만들지 못한 쌍(`empty-tokens`, `billingCheckoutSuccess`, `inviteAccept`) | 72 | 6 | 66 |
| 공개·콘솔 합계 | 2,100 | 175 | 1,925 |
| 운영자(별도) | 192 | 16 | 176 |

- 쌍 2,100개 가운데 시안과 제품이 모두 캡처된 것은 2,076쌍이다(첫 실행에서 실패한 3쌍은 다시 캡처해 포함했다). 나머지 24쌍은 없는 주소 화면(`error`)이며, 제품이 언어와 테마가 없는 기본 404를 내서 제품 쪽 캡처가 실패로 남았다. 수정을 커밋한 뒤에는 다시 캡처하지 않았다.
- 같은 상태 1,956쌍에는 시안과 제품의 주소가 1대1이 아닌 대체 짝 72쌍(`docs`, `error`, `releaseManage`)이 들어 있다.
- 직접 연 것은 축소 시트다. 390 폭은 위쪽 약 1,500px, 1280 폭은 위쪽 900px까지 보았다. 1280 폭 화면의 아래쪽과 긴 화면 9종의 390 폭 아래쪽은 열지 않았다.
- 측정만 한 1,925쌍과 운영자 176쌍은 눈으로 보지 않았다. 캡처된 제품 기록에서 가로 넘침, 화면 밖 요소, 블록 글자 잘림, 대비 3 미만, 깨진 이미지, 언어와 테마 불일치는 0건이다. 인라인 글자의 잘림과 대비는 측정기가 검사하지 못한다. 시안 쪽 기록 1,116건은 측정 스크립트 오류(`check-error`)로 시안 쪽 측정값이 없다.
- 운영자 화면 8종은 로컬 `admin.localhost`와 가상 인증기로 열었다. 저장소 시험 `mock operator screens`에 캡처 코드를 넣은 복사본으로 감소 모션 12건과 일반 모션 12건이 통과했고, 일반 모션 실행은 감소 모션 전용 확인 1개를 건너뛰었다.

비교하지 못했거나 일부만 비교한 화면과 그 이유는 다음과 같다.

- 화면 형태가 달라 같은 화면으로 비교하지 못했다: `empty-org-none`과 `org-choose`는 시안에 독립 화면이 아니라 구성요소 견본으로만 있다. `error-503`은 시안이 전체 페이지이고 제품은 패키지 상세 안의 오류 카드다.
- 제품이 시안의 상태를 만들지 못했다: `empty-tokens`는 모의 API가 토큰을 폐기 상태로 남겨 빈 목록이 되지 않았다. `billingCheckoutSuccess`는 모의 환경에 유효한 카드 등록 결과가 없어 제품이 오류 문구를 보였다. `inviteAccept`는 제품이 바로 수락 완료 상태를 보였다.
- 일부 상태만 비교했다: `checkout`과 `login`은 제품의 결제 비활성 상태와 소셜 로그인 제공자 미설정 상태로만 비교했다.
- 짝을 만들지 못했다: 대응표에 제품 경로가 없는 시안 11개(`legalIndex`, `noGithub`, `setupAssistant`, `loginMigration`, `passkeyRecovery`, `appMigration`, `onbImport`, `setup`, `publishRelease`, `integrations`, `teamsPreview`)와, 제품에 없는 Admin 시안 화면(organizations, users, imports, incidents, status, bootstrap, design notes)이다.
- 시안에 없어 비교하지 않았다: 제품 문서 6개(`/docs/api`, `/docs/basics`, `/docs/ci`, `/docs/migration`, `/docs/troubleshooting`, `/docs/xcode`), 개인정보처리방침과 환불정책, 전역 오류 화면 `web/app/[locale]/error.tsx`.
- 실제 API, 배포된 사이트, 실제 운영자 호스트, Safari와 Firefox는 확인하지 않았다.

대조에서 찾은 제품 결함 2건의 수정과 시험은 `fa53dcf`에 있다. 2026-12-25에 로컬에서 웹 단위 시험 1,359건과 E2E 898건이 통과했다(macOS ARM64, 모의 API). 일치하는 경로가 없는 주소는 `web/app/[locale]/(public)/[...rest]/page.tsx`가 언어별 404로 보내고, `web/e2e/smoke.spec.ts`에 시험 3건(`일치하는 경로가 없는 주소도 언어별 404를 보여 준다({언어})`)이 있다. 패키지 권한 목록을 불러오지 못하면 `PackageGrantManager`가 불러오기 실패 문구를 보여 주고 `web/components/PackageGrantManager.test.tsx`의 단위 시험이 이를 판정한다. 같은 커밋이 Enterprise 기능 목록의 SCIM과 바이너리 아티팩트 프록시에 "계획" 표시를 붙였다. `fa53dcf`에는 CI 실행이 없고, 이 시험들을 실행한 로그는 보존본에서 찾지 못했다.

### 해결하지 않은 관측

해결하지 않은 관측은 다음과 같다. 시안의 예시 수치와 기능 차이는 결함으로 세지 않았다. 네 건 모두 글자 겹침이나 잘림은 아니며 고칠지는 정하지 않았다.

- 시각 결함 후보: 운영자 정책 화면의 "운영자 역할 변경" 제목이 구분선 위에 걸쳐 보인다(`web/components/OperatorInvitations.tsx`의 `<legend>`, 390과 1280 폭).
- 시각 결함 후보: 운영자 콘솔의 390 폭 헤더에서 로고가 위쪽 경계에 붙고 "운영자 콘솔" 표시가 다음 줄로 내려간다(`web/app/[locale]/(operator)/layout.tsx`).
- 확인 필요: 결제 실패 화면 `/ko/billing/checkout/fail`에 h1이 없다.
- 확인 필요: 초대 수락 화면 `/ko/invite#token=fixture-invitation`의 h1이 초대하는 쪽 문구("멤버 초대")다. 모의 API가 바로 수락 완료로 넘어간 상태에서 본 것이므로 실제 흐름에서 다시 확인해야 한다.
