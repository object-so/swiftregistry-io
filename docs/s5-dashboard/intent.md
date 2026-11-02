# 대시보드 잔여 화면: intent

- 작성: 2026-11-03
- 관련: #233, #289, #392, #547, #548, #549, #550
- 상위 플랜: [s8 대조](../s8-reconciliation/plan.md)

## 왜

디자인 화면 중 account, settings, analytics, security, notifications, webhooks, pkgManage, certDetail이 없다. 초대, visibility 변경, 2FA, 웹훅, CA 발급, 관리 API Bearer 인증도 없다.

## 사용자 결정

| 항목 | 결정 | 상태 |
|---|---|---|
| 초대 | owner가 이메일과 역할 입력, 7일 1회 링크 | 결정 완료 |
| account | 프로필, 이메일, 비밀번호, 계정 삭제, TOTP, 패스키 | 결정 완료 |
| visibility | owner만, 패키지 이름 재입력, 감사 로그 | 결정 완료 |
| analytics | 패키지·버전별 일 단위 다운로드 링크 발급 수 | 결정 완료 |
| security | 감사 로그, 세션·토큰 폐기, 미서명 릴리스 비율, OSV 취약점 스캔 | 결정 완료 |
| 알림 | 이메일+조직 웹훅, 항목별 끄기 | 결정 완료 |
| 서명 CA | 게시자 로컬 키+CSR, 레지스트리 루트 CA(운영 secret 파일)가 1년 인증서 발급, 발급과 조직 신뢰 루트 추가는 owner 명시 승인, CRL 폐기 | 결정 완료 |
| #392 | 기존 토큰에 import 관리 스코프 추가, mirrors API가 Bearer 허용 | 결정 완료 |

상태 값: 결정 완료, 구현 가능, 외부 대기(자동 재개), 사용자 대기(승인 주체, 증거, 중단 지점을 함께 적는다).

## 성공 조건

- s5a 계정·팀, s5b 패키지·서명, s5c 관측·연동을 독립 묶음으로 완료
- 디자인 대조표(s1)의 해당 화면 차이 0 또는 기록

## 범위 밖

- SSO(s6)
- 결제 화면(s4)
