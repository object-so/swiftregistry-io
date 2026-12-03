# 디자인 산출물과 이슈 감사

2026-12-01에 [#607](https://github.com/object-so/swiftregistry-io/issues/607)의 증거를 대조했다. 디자인 원본, 오프라인 재현, GitHub 등록, 제품 배포를 각각 판정한다.

| 항목 | 현재 근거 | 후속 확인 |
| --- | --- | --- |
| 최종 내보내기 | 2026-12-01 Claude Design의 무료 Project archive에서 SHA-256 `9579436e8b087641cbe90799ef3fe2039b3e720565316e406caa1ebaf5cb5d9a`를 확보했다. 항목 28개와 CRC 오류 0건을 확인했다. | 이전 보관본 `cf572b03f4e4801302220fb23560ce9684461c43f7d48c97b5088e4999f07c5b`와 비교한 결과 내부 경로와 모든 파일의 바이트가 같았다. [내보내기 기록](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7295584980) · [비교 기록](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7295603875) |
| 공개 사이트와 사용자 콘솔 | `Swift Registry.dc.html`의 화면 인덱스 74개를 한국어·영어·일본어, 390×844·1280×900, 다크·라이트로 실행했다. 기존 444회와 후속 444회가 모두 통과했다. | 인덱스에 포함되지 않은 세부 상태와 운영 UI 수용을 확인해야 한다. [기존 화면 시험](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7295862308), [후속 시험](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7374396614) |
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
