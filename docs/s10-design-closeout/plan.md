# 디자인 동기화 마감: plan

**다음 한 단계:** s13 머지 뒤 2단계 캡처 대조를 시작한다.

## 체크리스트

- [x] 1단계: 내보내기 허락 받기(2026-11-04 "새로 내보내기 허락")
- [x] 1단계: `Project archive` 내보내기, `design/claude-design/2026-11-04/Swift-Registry.zip`(gitignore) 보존, sha256 원장 기록
- [x] 1단계: 남은 항목 확정, #223에 목록 코멘트
- [ ] 2단계(s13 뒤): 차이가 있는 화면만 수정
- [ ] 2단계: 같은 해상도 캡처 대조, 원장에 경로 기록
- [ ] #223 수용 기준 증거 대조 후 종료 여부 결정

## 2단계 대조 목록

기준 캡처는 `.design-reference/screens-2026-11-03/{화면}-{dark-1280x900|light-390x844}.png`(46장)이다. 2026-11-04 기준 23개 화면 모두 route가 있다. 화면마다 같은 크기로 구현을 캡처해 대조한다.

| 디자인 화면 | route |
|---|---|
| dashboard | `/dashboard` |
| billing | `/billing` |
| scopes | `/scopes` |
| analytics | `/dashboard/analytics` |
| security | `/dashboard/security` |
| audit | `/audit` |
| team | `/team` |
| tokens | `/tokens` |
| integrations | `/dashboard/integrations/jfrog` |
| settings | `/settings` |
| dashPackages | `/dashboard/packages` |
| pkgManage | `/dashboard/packages/[scope]/[name]` |
| publishRelease | `/dashboard/new` |
| releaseManage | `/dashboard/signing/releases/[org]/[scope]/[name]` |
| sso | `/sso` |
| webhooks | `/dashboard/webhooks` |
| notifications | `/dashboard/notifications` |
| account | `/account` |
| mirrors | `/dashboard/mirrors` |
| signing | `/dashboard/signing` |
| certificates | `/dashboard/signing/certificates` |
| certDetail | `/dashboard/signing/certificates/[id]` |
| trustRoots | `/dashboard/signing/trust-roots` |

## 대기 항목

- 없음(내보내기 완료 2026-11-04).

## 진행 기록

- 2026-11-04 문서 작성.
- 2026-11-04 1단계 완료: Project archive 1,929,985바이트, 23개 파일, sha256 `344474a0692727fe29b4bc15d354dc462e04c16414d94ccee569a1d860cce598`. #223 본문에 따라 원본은 커밋하지 않는다.
