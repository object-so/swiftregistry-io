# 조직 컨텍스트 페이지 적용·검증표

기준은 `dfba9a389ee3ce38c2dffb78275573c8f286e2a6`의 60개 page 패턴이다. 현재 소스 해시를 대조하고 조직 컨텍스트가 적용되는 28개 경로를 ko/en/ja·dark/light·390/1280px에서 336건 실행했다. 경로·조직 쿼리·오류 바운더리·가로 넘침·이미지·스크립트 오류를 검사했고 모두 통과했다.

나머지 32개는 조직 작업 공간 UI 밖이며 페이지 소스가 기준 SHA와 같다. 기존 #583 수용과 현재 public/auth E2E를 재사용한다. 이 표의 제외 분류는 새로 해당 페이지를 화면 실행했다는 뜻이 아니다. 전체 저장소 E2E 462건, 실제 API 브라우저 26개, 시안 세션 72개는 서로 다른 검증 범위다.

| ID | 경로 패턴 | 이번 조직 화면 대조 | 근거·경계 |
| --- | --- | --- | --- |
| R01 | `/:locale/account` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R02 | `/:locale/audit` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R03 | `/:locale/billing/checkout/fail` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R04 | `/:locale/billing/checkout` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R05 | `/:locale/billing/checkout/success` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R06 | `/:locale/billing` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R07 | `/:locale/dashboard/analytics` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R08 | `/:locale/dashboard/integrations/jfrog` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R09 | `/:locale/dashboard/integrations/snippets` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R10 | `/:locale/dashboard/mirrors` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R11 | `/:locale/dashboard/new` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R12 | `/:locale/dashboard/notifications` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R13 | `/:locale/dashboard/packages/[scope]/[name]` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R14 | `/:locale/dashboard/packages` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R15 | `/:locale/dashboard` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R16 | `/:locale/dashboard/security` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R17 | `/:locale/dashboard/signing/certificates/[id]` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R18 | `/:locale/dashboard/signing/certificates` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R19 | `/:locale/dashboard/signing` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R20 | `/:locale/dashboard/signing/releases/[org]/[scope]/[name]` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R21 | `/:locale/dashboard/signing/trust-roots` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R22 | `/:locale/dashboard/webhooks` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R23 | `/:locale/scopes` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R24 | `/:locale/settings` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R25 | `/:locale/sso` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R26 | `/:locale/team` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R27 | `/:locale/tokens` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R28 | `/:locale/forgot-password` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R29 | `/:locale/invite` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R30 | `/:locale/login` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R31 | `/:locale/onboarding` | 12조합 통과 | 결정적 mock의 화면·URL 검사. 실제 인가·과금 증거 아님. |
| R32 | `/:locale/reset-password` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R33 | `/:locale/signup` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R34 | `/:locale/verify-email` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R35 | `/:locale/contact-sales` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R36 | `/:locale/deployment` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R37 | `/:locale/docs/api` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R38 | `/:locale/docs/basics` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R39 | `/:locale/docs/ci` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R40 | `/:locale/docs/migration` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R41 | `/:locale/docs` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R42 | `/:locale/docs/quickstart` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R43 | `/:locale/docs/setup` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R44 | `/:locale/docs/troubleshooting` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R45 | `/:locale/docs/xcode` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R46 | `/:locale/enterprise` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R47 | `/:locale/faq` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R48 | `/:locale/jfrog` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R49 | `/:locale/legal/[doc]` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R50 | `/:locale/packages/[scope]/[name]/[version]` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R51 | `/:locale/packages/[scope]/[name]` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R52 | `/:locale/packages` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R53 | `/:locale` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R54 | `/:locale/pricing` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R55 | `/:locale/product` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R56 | `/:locale/status/incidents/[id]` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R57 | `/:locale/status` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R58 | `/:locale/trust` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R59 | `/:locale/use-cases` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |
| R60 | `/:locale/sponsor` | 변경 없는 페이지 | 조직 작업 공간 밖. 기준 SHA와 페이지 동일; 기존 수용·회귀 근거 재사용. |

결제 callback 세 경로는 제공자 미설정/잘못된 반환의 안전한 오류 화면을 검증한 것이며 실제 결제를 수행하지 않았다. 조직별 과금 정합은 #585에서 별도로 검증한다.

336개 캡처와 각 그룹의 소스/입력 해시는 로컬 실행 원장에 보존한다. 모든 캡처를 사람이 개별 검토했다고 주장하지 않는다. 위험 화면의 직접 확인은 실행 원장에 따로 기록한다. 전체 raw ZIP·오프라인 시안은 `.design-reference/`에 두고 커밋하지 않는다.

- 전체 E2E: [#584 실행 근거](https://github.com/object-so/swiftregistry-io/issues/584#issuecomment-6763793305)
- 최신 단위·빌드: [966건 수용 근거](https://github.com/object-so/swiftregistry-io/issues/584#issuecomment-6763898727)
- 시안 세션·빌드: [72조합 실행 근거](https://github.com/object-so/swiftregistry-io/issues/584#issuecomment-6764123181)
- 실제 API·뒤로가기: [26개 실행 근거](https://github.com/object-so/swiftregistry-io/issues/584#issuecomment-6764521090)
