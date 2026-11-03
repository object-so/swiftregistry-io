# Enterprise 자체 설치: plan

**다음 한 단계:** kind publish/resolve를 Linux 환경에서 실측, SMTP TLS 통합 검증, 태그 릴리스에서 서명·SBOM job 실측.

## 체크리스트

- [x] cosign과 syft 설치 확인
- [x] CI에 서명과 SBOM job
- [ ] kind 설치 스크립트와 실측: 스크립트 완료. 실측은 클러스터·이미지 로드·Helm 설치·마이그레이션·api/worker/web/gateway Ready까지 통과, publish/resolve는 macOS SwiftPM이 자체 서명 인증서를 키체인 밖에서 신뢰하지 않아 차단(Linux 러너 실행 필요)
- [x] Enterprise 문서
- [ ] #124, #118 정리

## 대기 항목

없음

## 진행 기록

- 2026-11-03 문서 작성. 구현 전.

- 2026-11-03 `feature/s7-enterprise` 쓰기 위임: Compose 설정·결제 비활성 고정, 관리자 복구 CLI와 확인 경로,
  Helm web·no-outbound 전달, kind publish/resolve 스크립트, 태그 이미지 서명·SBOM workflow와 단위 테스트를 작성했다.
  SMTP는 기존 전이 패키지의 NIOCore/NIOPosix/NIOSSL 제품으로 구현했다. STARTTLS/implicit TLS와 인증서·호스트 검증을 강제하며, 빌드·테스트 실행은 Claude 검증 대기다.
  사용자 지시로 commit/push·빌드·테스트·Docker·kind 실행과 키 파일 접근은 하지 않았다.
  체크박스는 실행 근거가 없어 변경하지 않는다. 고객 gateway TLS·no-outbound·CA 보존·복구 실측도 미완료다.
- 2026-11-03 s7(Codex 위임, Claude 검토): 당시 SMTP 미구현 상태는 후속 SMTP 구현으로 해소(새 구현의 빌드·테스트는 미실행). kind 실측 스크립트 수정 5회(buildx 플러그인 경로, 단일 플랫폼 로드, 삭제한 고정 이미지 복구, Helm 4 post-renderer 플러그인, 실패 로그). Linux XCTest 783(skip 13), Swift Testing 551, scripts 테스트 통과. no-outbound·프록시 체크리스트 2항목은 고객 환경 대기로 보강.
