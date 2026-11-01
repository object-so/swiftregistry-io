# 이전 문서 이관표

2026-11-01 사용자 결정으로 이전 feature 문서 8개를 지웠다. 원문은 git 이력의 `b16a961`에 있다.

| 이전 문서 | 요구사항, 결정 | 새 위치 |
|---|---|---|
| `p14-resume-baseline` | main CI 복구, #527, Helm proof | 완료(#1 기록) |
| `p14-resume-baseline` | preload P1, P2 | r5-enterprise spec |
| `p14-image-hardening` | #123 수용, 운영 전환 | 완료(#123 종료) |
| `p14-image-hardening` | web UID, 상류 스캔, 읽기 전용 루트FS, enterprise 하드닝 | #539, #537, #538 |
| `p14-artifact-recovery` | #377, #417 | 완료(이슈 종료), SwiftPM 실측은 #535 |
| `p14-artifact-recovery` | RPO/RTO, 체크리스트 증거 규칙 | r3-gc-and-security, #124 |
| `p14-artifact-recovery` | GC 드라이런, 펜싱, 활성화 | r3-gc-and-security, #163 |
| `p14-edge-and-deploy` | #122, proxy 외부 차단 규칙, 헤더 확인 | r3-gc-and-security |
| `p14-edge-and-deploy` | 태그 조건, 배포, #354 | r2-release-and-runner, #533 |
| `p14-edge-and-deploy` | #118 종료 | r3-gc-and-security |
| `p14-edge-and-deploy` | favicon.ico 404 확인 | r4-web 화면 확인(웹 검증), 필요 시 이슈 분리 |
| `p15-enterprise` | #125~#131, kind와 Compose 검증, OIDC 정책, FULL profile 조건 | r5-enterprise |
| `web-backlog` | #223, #233, #235, #237, #289, #319, #392, 디자인 정본, 검증 세트 | r4-web |
| `p12-billing` | TossPayments 결정, 시크릿 규칙, 사람 입력 조건, 검증 세트 | r6-billing |
| `final-reconciliation` | 전수 대조, 보존 대상, 차단 보고 규칙 | r7-reconciliation |

미이관 항목: 0건.
