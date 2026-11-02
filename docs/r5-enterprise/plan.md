# Enterprise 배포: plan

**다음 한 단계:** 없음. 남은 실기동 수용(#129, 공개 다운로드 경로와 SwiftPM 해석)은 실제 DNS와 TLS가 있는 호스트를 사용자가 정할 때 진행한다.

## 체크리스트

- [x] #423, #424를 적용한다
- [x] #449를 적용한다
- [x] #447을 적용한다. 실기동 수용은 실제 DNS와 TLS가 있는 호스트가 필요해 사용자 대기다
- [x] preload 지적: 대상 스크립트는 저장소 밖의 폐기된 `.agent` 하네스이므로 고치지 않는다. kind 검증은 클러스터 삭제로 회수한다
- [x] #450을 적용하고 kind로 검증한다. API는 공개 HTTPS 다운로드 경로가 없어 Ready가 되지 않았고 SwiftPM 해석은 실행하지 못했다
- [x] #448을 대조해 적용한다
- [x] #538을 처리한다

## PR 재적용 원장

| PR | head | 이슈 | 남은 지적 | 재적용 커밋 | 검증 |
|---|---|---|---|---|---|
| #423 | `88882fa` | #126 | 0 | `345d228` | blob 일치. terraform이 없어 validate 미실행 |
| #424 | `d8471e7` | #127 | 0 | `6780efc` | blob 일치 |
| #447 | `047df24` | #129 | 0 | e6e2b35 | 템플릿 테스트 통과. 합성 호스트 기동은 #129 코멘트 참조 |
| #448 | `39bd7b4` | #130 | 0 | `f640818` | 내용 일치 |
| #449 | `fcd66d3` | #131 | 0 | `fb5e0d2` | blob 일치 |
| #450 | `f508985` | #128 | 0 | `f640818` | helm lint와 template 4종 통과. 이미지 pin을 Compose에 맞춤. kind 결과는 아래 절 참조 |

## kind 검증 (2026-11-02, develop `9e95052`, 합성 입력)

kind v0.33.0, Kubernetes v1.37.0, Helm v4.3.1, 로컬 arm64 이미지를 썼다. 사설 GHCR 이미지는 같은 digest로 로컬 레지스트리에 옮겼다.

| 항목 | 결과 |
|---|---|
| PostgreSQL, Redis, MinIO, Gateway, Worker Pod | Running, Ready |
| migrate, minio-init Job | Complete |
| 전체 8개 Pod | `runAsNonRoot: true`, 이미지 digest 고정. API, MinIO, Redis는 `id`로 uid 10001 확인 |
| API `/healthz` | 200 |
| API `/readyz` | 503. database와 redis는 ok, s3는 down. 공개 HTTPS 다운로드 호스트가 없어 설계대로 실패한 것으로 판단했다 |
| Gateway | ready 200, HTTPS 표식 없음 400, 다른 호스트 404, 미서명 artifact 404 |
| Gateway에서 API로 전달 | 502. API가 Ready가 아니라 Service endpoint가 없다. 관리 경로 404 차단은 이 때문에 확인하지 못했다 |
| SwiftPM 해석 | 미실행. 실제 DNS와 TLS가 필요해 #129 사용자 대기에 포함한다 |

부수 관찰: 사설 이미지 pull에 실패한 뒤 `helm upgrade`로 이미지를 고쳐도 StatefulSet Pod는 이전 리비전에 남아, Pod를 직접 지워야 했다. 실패한 Job은 새 runID로 다시 실행했다. Worker는 로그에 `RegistryWorker started (stub)`를 남기므로 Ready는 업무 처리 증거가 아니다. 클러스터와 레지스트리는 삭제했다.

합성 입력 결과이므로 운영 증거로 세지 않는다.

## 완료 판정

[spec](spec.md)의 검증을 실제로 실행하고, 실행 수와 실패 수, SHA를 이슈에 기록한다.
