대체됨(2026-12-17): docs/s17-closeout/plan.md

# s15 Toss 심사 준비와 v0.17.0 배포: plan

**다음 한 단계:** F7 승급·배포(진행 상태는 .agent/s15/ledger.md).

현재 운영 배포와 조직 공용 러너에 적용하는 최신 결정은 [조직 이전 및 백로그 계획](../../intent/org-transfer-and-backlog/plan.md)과 [트래킹 #1](https://github.com/object-so/swiftregistry-io/issues/1)을 따른다.

## 순서와 의존성

| 순서 | feature | 이슈 | 선행 |
|---|---|---|---|
| 0 | F0 사전 점검·문서 | #1 | 없음 |
| 1 | F1 테스트 시간 초과 | #553 | 없음 |
| 2 | F2 법무·공개 페이지 | #454, #237 | 없음 |
| 3 | F3 결제 서버 | #106 | 없음 |
| 4 | F4 웹훅 | #107 | F3 |
| 5 | F5 운영 배선 | #554 | F3 |
| 6 | F6 결제 E2E | #110, #283, #451, #104 | F2~F5 |
| 7 | F7 승급·태그·배포 | #555 | F1~F6 |
| 8 | F8 정합 | #124, #125, #118, #223 | F7 |

## 체크리스트

- [ ] F0 시크릿 3종, sk/ck 같은 상점, 운영 checkpoint·SHA, 웹훅 프록시
- [ ] F1 #553 수정, 해당 테스트 ms 기록
- [ ] F2 법무 3×3, footer, pricing, 390 폭 캡처
- [ ] F3 암호화·Toss 삭제·오류 매핑·환경 표식·OpenAPI, 일회용 DB 통합 테스트
- [ ] F4 웹훅 취소·중복·역순·불일치·rate limit
- [ ] F5 compose·Dockerfile·deploy 시크릿·Version 0.17.0·CHANGELOG
- [ ] F6 로컬 운영 compose E2E
- [ ] F7 승급, v0.17.0 태그, 운영 배포, 심사 계정, 운영 결제·해지·웹훅 수신, review-guide.md
- [ ] F8 이슈 정합, 외부 대기 재개 조건 표

## 대기 항목 (완료 조건 예외)

| 항목 | 이슈 | 선행 조건 | 담당 | 필요한 설정 | 재개 명령 | 성공 증거 |
|---|---|---|---|---|---|---|
| live 키·계약 | #104 | Toss 심사 통과, live 상점 계약 | 사용자 | live_sk·live_ck·웹훅 보안 키, `BILLING_ALLOW_LIVE=true` | 시크릿 회전 후 `deploy deploy <tag>`(웹 이미지 재빌드 포함) | live 결제 1건·해지, 웹훅 수신, 구독 environment=live |
| 가입 재개 | #544 후속 | 사용자 결정, 메일 발송 수정(`e5caa64`) 배포. v0.15.0~v0.19.8에서는 이메일 인증 메일이 발송되지 않는다. | 사용자 | `SIGNUP_ENABLED=true` | prod.env 수정 후 재배포 | 운영 가입→이메일 인증→로그인 |
| 고객 게이트웨이 2행 | #124 | 자체 설치 고객 또는 승인된 테스트 gateway | 사용자 | gateway 주소·CA, `REGISTRY_NO_OUTBOUND` | security-checklist 40·41행 절차 | no-outbound 차단 로그, CONNECT TLS 성공·인증 실패·인증서 실패 3건 |
| Compose 실호스트 | #125 | DNS·TLS가 있는 별도 호스트 | 사용자 | 호스트명, 인증서, `.env.prod` | infra/enterprise/install/README.md 절차 | 기동 후 healthz·readyz 200, 스모크 통과 |
| SAML 실제 IdP | #125 | IdP 테넌트 | 사용자 | IdP 메타데이터, ACS URL | 조직 SSO 설정 화면에서 연결 | 실제 IdP 로그인 1회와 감사 로그 |
| Linux kind | #125 | Linux 호스트(kind 실행 가능) | 에이전트 | kind, helm | `helm install`과 스모크 | 파드 Ready, healthz 200 |

## 진행 기록

- 2026-11-04 문서 작성. 구현 전. 플랜 평가 반영 내역은 `~/.claude/plans/calm-puzzling-wolf.md`.
