# 디자인 산출물과 이슈 감사

2026-11-30에 [#607](https://github.com/object-so/swiftregistry-io/issues/607)의 증거를 대조했다. 디자인 원본, 오프라인 재현, GitHub 등록, 제품 배포를 각각 판정한다.

| 항목 | 현재 근거 | 후속 확인 |
| --- | --- | --- |
| 최신 보관 원본 | Claude Design Project archive의 SHA-256은 `cf572b03f4e4801302220fb23560ce9684461c43f7d48c97b5088e4999f07c5b`다. 원본 ZIP 28개 항목의 CRC를 확인했다. | 이번 새 내보내기에서는 브라우저 다운로드가 발생하지 않았다. 작업 중인 원본의 최종 export를 다시 확인해야 한다. |
| 공개 사이트와 사용자 콘솔 | 보관 원본의 `Swift Registry.dc.html`이 진입점이다. 언어, 테마와 홈 구성은 P0·P1 및 전체 정렬 [#223](https://github.com/object-so/swiftregistry-io/issues/223)의 증거를 따른다. | 이번 보관본에서 전체 화면과 상태, 히어로 모션 및 공급망 문구를 다시 전수 비교하는 검증은 남아 있다. |
| 운영자 콘솔 | 보관 원본의 `Swift Registry Admin.dc.html`이 진입점이다. 상세 6개의 새로고침 후 목록 초점 복귀와 URL 초기화를 확인했다. [#594](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7277687018) | 운영 권한·감사 정책, 실제 호스트와 운영 검증은 #587·#593·#595에 남아 있다. |
| 오프라인 런타임 | ZIP 밖에서 해시를 확인한 세 파일을 지정 URL에만 제공한다. 오프라인 런타임은 원본 ZIP의 일부가 아니다. | ZIP 교체 시 원본과 제공 파일의 해시를 다시 확인한다. |
| GitHub 추적 | 에픽 5개와 자식 40개를 API로 확인했다. 이 45개 노드를 기준으로 조회한 blocked-by 연결은 81개이며 범위 안에 순환은 없었다. #607의 선행은 #597부터 #606까지다. | 열린 이슈 26개와 열린 PR 0개를 확인했다. 제품 수용, 배포, 운영 승인 이후 다시 집계한다. |

외부 런타임은 로컬 manifest에 저장한 URL의 요청만 가로채고 나머지 외부 요청을 차단한다.

최신 보관본의 두 진입점을 Chromium에서 각각 18개 조합으로 실행했다. 너비 390, 475, 1280px와 한국어, 영어, 일본어 및 밝은·어두운 테마를 조합했다. 새 브라우저 컨텍스트와 감소 모션을 사용했다. 두 진입점에서 가로 넘침, 페이지 오류, 깨진 이미지는 0건이었다. 초기 시험에서 기준 너비 목록과 Admin 언어 선택 대상을 잘못 지정해 수정한 뒤 다시 실행했다. 이 시험의 대상은 두 진입점이며 내부 전체 화면과 상태까지 포함하지 않는다.

| 런타임과 배포원 | 버전과 라이선스 | SHA-256 |
| --- | --- | --- |
| UNPKG React UMD | 18.3.1, MIT [React 원문](https://github.com/react/react/blob/v18.3.1/LICENSE) | `d949f1c3687aedadcedac85261865f29b17cd273997e7f6b2bfc53b2f9d4c4dd` |
| UNPKG React DOM UMD | 18.3.1, MIT [React 원문](https://github.com/react/react/blob/v18.3.1/LICENSE) | `35f4f974f4b2bcd44da73963347f8952e341f83909e4498227d4e26b98f66f0d` |
| UNPKG Babel Standalone | 7.26.4, MIT [Babel 원문](https://github.com/babel/babel/blob/v7.26.4/LICENSE) | `a12872ea8da3d29b2a296c51bfac7c482e81419c755f2207a49ad9b77200f4ea` |

GitHub에서 #223과 #237은 닫혀 있고 #1, #124, #125는 열려 있다. develop에서 #598 HTTPS 보완 커밋의 자체 러너 CI가 대기 중이다. #599부터 이어지는 검증 후보는 로컬에 있다. 최종 디자인과 제품 검증은 미완료로 남긴다.
