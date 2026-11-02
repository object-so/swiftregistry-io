# Enterprise 자체 설치: intent

- 작성: 2026-11-03
- 관련: #125, #129, #124, #118
- 상위 플랜: [s8 대조](../s8-reconciliation/plan.md)

## 왜

Compose 프로덕션 프로파일과 Helm 차트는 있지만 kind 실측, cosign 서명, SBOM, 자체 설치 메일 경로가 없다. #124와 #118은 Enterprise 체크박스("Enterprise"를 포함한 체크리스트 항목) 때문에 열려 있다.

## 사용자 결정

| 항목 | 결정 | 상태 |
|---|---|---|
| 범위 | Compose 프로파일, 문서, kind 실측, cosign 서명, SBOM | 결정 완료 |
| 메일 | `MAIL_PROVIDER=smtp` 또는 `disabled` | 결정 완료 |

상태 값: 결정 완료, 구현 가능, 외부 대기(자동 재개), 사용자 대기(승인 주체, 증거, 중단 지점을 함께 적는다).

## 성공 조건

- 문서대로 Compose와 kind에 설치하고 SwiftPM 해석 성공
- 이미지 cosign 서명과 SBOM 생성이 CI에 있고 검증 명령 문서화
- #124 Enterprise 체크박스 근거 기록 후 #124, #118 닫기

## 범위 밖

- GitHub 호스팅 러너, 비용 발생 인프라
