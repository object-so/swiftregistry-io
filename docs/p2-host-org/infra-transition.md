# P2-B 호스트 인프라 전환 준비

상위 계약은 [host-contract.md](host-contract.md), 공식 자료는
[infra-primary-research.md](infra-primary-research.md)다. 이 단계는 전환을 준비하며 운영 DNS를 변경하지 않는다.

## 현재 확인한 경계

2026-11-09 Route53 읽기 전용 조회에서 기존 공개·app·registry·artifacts·별칭 A 레코드가
같은 대상으로 설정되어 있고 TTL은 60초였다. console·admin 레코드는 없다. 조회 가능한
AWS 주체를 확인했지만 변경 권한을 실행으로 시험하지 않았다. 주소·계정 식별자는 기록하지 않는다.
기존 키로 공개 호스트에 SSH 접속했고 Docker 조회 권한을 확인했다. 운영 Docker 29.9.2,
Compose 5.6.1, Caddy 2.11.7이며 공개·app·registry·artifacts 및 www의 TLS 검증이 성공했다.
공개·app·registry·www 인증서는 2026년 12월, artifacts 인증서는 2027년 1월 만료다.
운영 체크아웃은 `6e5ac8aaf8dee6a936b5f387e2d0b8cfd40242ef`이며 API·web·Caddy의
Docker read-only root filesystem 설정은 꺼져 있다. 현재 소스와 운영 실행 상태를 같다고
가정하지 않는다. sudo 비대화형 권한은 없다. 별도 배포 컨트롤러의 `source-commit`도
같은 운영 체크아웃 SHA를 가리킨다. 컨트롤러 실행·환경 변경·서비스 재시작은 하지 않았다.

| 대상 | 준비할 변경 | 실행·검증 경계 |
|---|---|---|
| 공개·www·net 별칭 | 정본 및 GET/HEAD 301 유지, 관리 API·인증 쿼리·쓰기 요청은 전달하지 않음 | Caddy 라우팅과 공개 스모크 |
| console | APP_HOST 및 공개 빌드 입력을 함께 변경 | #583 인증·복귀·패스키, #585 조직 결제, #587 전환 게이트 |
| app | 제한된 복구·기존 콜백만 허용, 일반 화면은 console로 이동 | 실제 세션·초대·복구·SSO 검증은 #583 |
| admin | 준비 프로필에서 모든 요청 404 | 운영자 인증 구현은 P3, 일반 사용자 로그인 재사용 금지 |
| registry·artifacts | 주소·서명 다운로드 Host/URI 계약 유지 | 실제 SwiftPM·서명 다운로드 회귀 |
| 환경 | 명시적 dashboard CORS, 독립 호스트 쿠키 유지 | 부모 도메인 공유 쿠키 추가 금지 |
| 빌드 | Next 공개 URL·rewrite 입력은 빌드 시 고정 | 런타임 환경만 바꿔 전환하지 않음 |
| 상태 확인 | Caddy admin 준비와 외부 TLS/인증을 별도 확인 | localhost:2019 성공은 DNS·인증서 증거가 아님 |

## DNS·TLS 준비 및 복원

`prepare`는 기존 `APP_HOST`와 upstream을 유지하면서 별도의
`CONSOLE_PREPARE_HOST`와 `ADMIN_HOST`에 캐시 금지 404만 제공하는 Caddy 설정이다.
두 준비 대상이 기존 서비스나 서로의 호스트와 겹치지 않아야 한다. 현재 배포 래퍼는
여전히 `disabled`만 허용한다. 격리 TLS 검사는 `prepare` 다음 `disabled`를 기동해
준비 경로가 사라지고 기존 경로는 같은 upstream으로 전달되는지 확인한다.

운영에서 사용하려면 별도 승인된 변경으로 원본 DNS 레코드·TTL, Caddy 설정 및
이미지 식별자를 먼저 기록한다. 변경 후 Route 53 INSYNC, 외부 재귀 DNS, 각 호스트의
TLS 체인과 404, 기존 경로 스모크를 확인한다. 실패하면 새 DNS 레코드와 준비 설정만
원래 값으로 복원하고 기존 경로를 다시 스모크한다. 인증서 저장 볼륨은 보존한다.

## 전환 순서와 중단

1. 기존 배포 컨트롤러·환경 키의 비밀값 없는 목록, 이미지 digest, Caddy/Compose 실행 버전,
   인증서 SAN/만료와 현재 복구 경로를 기록한다. 기존 인증서 저장 볼륨은 보존한다.
2. `HOST_MIGRATION_PROFILE=disabled` 기본값으로 준비 설정을 배포한다. 래퍼는 다른 값을 거부한다.
   `split.caddy`는 격리 fixture 전용이며 현재 운영 활성화 승인이 아니다.
3. #583·#585에서 인증·초대·복구·패스키 재등록·결제 콜백을 실제 테스트한다. 새 RP ID는
   console이며 기존 app 키를 삭제하지 않는다. callback의 성공을 edge 응답만으로 판정하지 않는다.
4. #587에서 검증된 이미지·설정·빌드 입력을 한 묶음으로 되돌리는 절차를 구현·실증한다.
   현재 runtime baseline의 이미지·볼륨·시크릿 참조 복원만으로 호스트 환경 복원이 증명되지 않는다.
5. 검증된 기존 자원만 사용해 DNS와 TLS를 전환한다. ACME staging도 실제 외부 발급 요청이다.
   Route53 INSYNC 이후에도 재귀 DNS·TLS·인증·패키지 다운로드를 별도로 확인한다.
6. 세션/복구 실패, 잘못된 redirect, 결제 콜백 실패·중복 청구, 서명 다운로드 실패,
   인증정보 로그 노출 시 전환을 중단하고 검증한 이전 묶음으로 되돌린다.

역할은 배포 담당(설정·이미지·DNS), 인증 담당(#583), 결제 담당(#585), 운영 담당(#587)으로
분리해 후속 이슈에 연결한다. 실제 담당자 계정이나 경보 수신자를 만들어내지 않는다.
인증서 만료·5xx·로그인/복구·결제 콜백·다운로드 실패 경보의 현행 수신 경로는 운영 접속 후 확인한다.
새 유료 자원·macmini·공유 서비스 변경은 포함하지 않는다.

## 증거의 의미

격리 Caddy fixture는 실제 TLS와 합성 upstream으로 Host·method·URI·로그 경계를 검증한다.
고정 Caddy 2.11.4로 47개 검사가 통과했고 비루트·읽기 전용·네트워크 없는 Linux 컨테이너와
임시 키 파일의 회수를 확인했다. 운영 Caddy 2.11.7과 동일 버전 검증을 의미하지 않는다.
운영 DNS/TLS, 실제 API 인가·Next 화면·사용자 세션·청구·패스키 이관을 증명하지 않는다.
운영 전환과 롤백 실증 전에는 P2 전체 또는 배포 목표를 완료로 표시하지 않는다.
