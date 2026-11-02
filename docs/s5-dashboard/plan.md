# 대시보드 잔여 화면: plan

**다음 한 단계:** s5b pkgManage와 visibility PATCH, CA 발급과 certDetail.

## 체크리스트

- [x] s5a 초대(`OrgController`, `FluentOrgStore.authorizeOwnerLocked` 재사용)
- [x] s5a account와 settings, TOTP, 패스키
- [ ] s5b pkgManage와 visibility PATCH
- [ ] s5b CA 발급과 certDetail
- [ ] s5c analytics, security, OSV 스캔 job
- [ ] s5c notifications와 조직 웹훅
- [ ] s5c #392 import 스코프와 MCP `importRequest` 연결

## 대기 항목

없음

## 진행 기록

- 2026-11-03 문서 작성. 구현 전.
- 2026-11-03 s5a(Codex 위임, Claude 검토): `AccountTeamSecurityDBTests`, `TOTPTests`(RFC 6238 벡터), rate limit 공유 예산 테스트, web `account-team.spec.ts` 7건. Linux swift:6.1 전체: XCTest 754(skip 13: MinIO·Mailpit·실 SwiftPM 환경), Swift Testing 534, 실패 0. 마이그레이션 순서 테스트 갱신. 모바일 초대 폼 폭 수정 후 스크린샷 확인. 인계 메모 `docs/s5-dashboard/s5a-implementation.md`.
- 2026-11-03 보안 리뷰 반영(Codex 위임, Claude 검토): TOTP 사용자 단위 잠금, 등록 재인증, 초대 이메일 인증 필수. Linux XCTest 757(skip 13), Swift Testing 534, web unit 536, e2e 66 모두 실패 0.
