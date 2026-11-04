# s15 Toss 심사 준비와 v0.17.0 배포: spec

작업 방식, 검증 명령, 승급 조건, 러너 제한, 자원 회수는 [AGENTS.md](../../AGENTS.md)를 따른다. 결정 번호(D1~D15)는 [intent.md](./intent.md)에 있다.

## F0 사전 점검과 문서

- `~/.config/swiftregistry/secrets/`에 `toss-test-sk`, `toss-test-security`, `toss-test-ck`가 있는지 확인한다. `toss-test-ck`가 없으면 D12의 값으로 0600 파일을 만든다. 값은 출력하지 않는다.
- sk와 ck가 같은 테스트 상점인지 Toss 테스트 API 1회 호출로 확인한다.
- 운영 호스트에서 `secrets/.deployment`의 마지막 성공 commit, 실행 중 이미지, gh 조회 권한을 읽기 전용으로 확인한다. 실제 운영 SHA를 원장에 적는다.
- `https://app.swiftregistry.io/api/billing/toss/webhook`이 api로 프록시되는지 확인한다(잘못된 서명으로 POST해 api의 거부 응답을 받는다).

## F1 #553

- 테스트가 검증하는 것이 키 입력 과정인지 최종 값인지 먼저 읽는다. 최종 값이면 `userEvent.setup({ delay: null })`과 `paste`로 바꾼다. 같은 파일의 `user.type` 사용처도 같은 기준으로 본다.
- timeout 증가, skip, 단언 완화는 금지다.

## F2 법무·공개 페이지 (#454, #237)

- `web/content/legal/{terms,privacy,refund}.{ko,en,ja}.md`: 초안 표기와 승인 전 문구를 지우고 시행일을 배포일로 맞춘다. en/ja는 실제 번역이다.
- 본문 정합: 구독 해지와 계정 탈퇴를 구분한다. 환불 요청 접수 경로(contact@object.so)와 처리 기간을 적는다. 수탁사와 리전은 운영 설정과 맞춘다. 결제·해지 동작을 바꾸면 `refund.ko.md`도 같은 커밋에서 고친다.
- `web/lib/legal.ts`: 요청 로케일 파일을 읽고, 없을 때만 ko로 폴백한다. 폴백은 테스트로 구분한다. 게이트는 기본 공개로 바꾸거나 제거한다.
- 공개 footer: 약관, 개인정보처리방침, 환불정책 링크와 사업자 정보(상호 오브젝트, 대표 진재명, 사업자등록번호 113-59-00420, 통신판매업 2019-부산북구-0492, 부산광역시 북구 상리로 86, contact@object.so).
- 법무 페이지 title을 로케일 문구로 바꾼다.
- pricing: Free / Pro 월 9,900원(VAT 포함) / Enterprise(문의). 가입이 닫혀 있으므로 CTA는 문의로 연결한다. 금액은 서버 상수와 한 곳에서 맞춘다.

## F3 결제 서버 (#106)

- 빌링키 암호화: AES-256-GCM. 저장 형식은 `v1:<keyId>:<base64(nonce|ciphertext|tag)>`. 키는 파일 시크릿 `BILLING_KEY_ENCRYPTION_KEY_FILE`. BILLING_ENABLED인데 키가 없으면 기동 실패. 복호화 실패는 청구하지 않고 오류로 기록한다.
- 마이그레이션: `v1:` 접두가 없는 행만 암호화한다(재실행 안전). 구버전 코드는 암호문을 읽지 못한다는 것을 CHANGELOG와 롤백 절차에 적는다.
- 해지: 로컬 상태 변경 뒤 Toss 빌링키 삭제 API를 호출한다. 외부 호출은 트랜잭션 밖에서 한다.
- 오류 매핑: Toss `code`를 사용자 메시지 키로 바꾼다. 원문 message와 키 값은 응답·로그에 넣지 않는다.
- 환경 표식: 구독에 `environment`(test/live)를 저장한다. 시크릿 키 접두로 현재 환경을 정하고, `BillingRenewalJob`은 환경이 다른 구독을 건너뛴다.
- OpenAPI: `contracts/openapi/management-v1.yaml`에 customer-key, authorize, 구독 조회, cancel을 추가하고 `pnpm --dir web run gen:api`로 생성물을 갱신한다.

## F4 웹훅 (#107)

- `CANCELED`, `PARTIAL_CANCELED`를 구독·결제 상태에 반영한다.
- 중복 eventId, 역순 이벤트, 금액·주문 불일치는 상태를 바꾸지 않는다.
- 웹훅 경로에 rate limit을 건다(기존 RegistryRateLimit 재사용).
- 서명 검증 방식(2026-11-03 결정)을 유지하고 #107 본문의 재조회 문구를 정정한다.

## F5 운영 배선

- `docker-compose.prod.yml`: migrate, api, worker에 `TOSS_SECRET_KEY_FILE`, `TOSS_WEBHOOK_SECURITY_KEY_FILE`, `BILLING_KEY_ENCRYPTION_KEY_FILE`을 읽기 전용 파일로 전달한다. web build args에 `NEXT_PUBLIC_TOSS_CLIENT_KEY`, web 런타임에 `LEGAL_PUBLISHED`.
- `infra/docker/web.Dockerfile`: `ARG NEXT_PUBLIC_TOSS_CLIENT_KEY` → `ENV`. 클라이언트 키를 바꾸면 웹 이미지를 다시 빌드해야 한다는 주석을 남긴다.
- `scripts/deploy-prod.sh`와 deploy controller의 시크릿 목록에 새 파일 3개를 추가한다. `.env.prod.example`에 키 이름만 추가한다.
- `server/Sources/RegistryCore/Version.swift`를 0.17.0으로 올리고 CHANGELOG 0.17.0 절을 쓴다.

## F6 결제 E2E (#110, #283, #451, #104)

- 운영과 같은 compose 파일로 로컬 스택을 띄우고 테스트 키로 checkout → 빌링키 발급 → 첫 결제 → 결제 내역 → 해지를 실행한다. 로그와 캡처에서 빌링키, 시크릿 키, Authorization을 지운다.
- `plan_limit_exceeded` 응답이 업그레이드 안내로 이어지는지 확인하고 없으면 연결한다.
- #110, #451 본문의 Team/Business를 Free/Pro/Enterprise로 정정한다.

## F7 승급·태그·배포

- 승급: develop push `ci-success` 성공, 변경 필터가 요구한 job skip 0, 원격 develop·main 재조회 SHA 일치 → 승급 스크립트로 fast-forward → main push `ci-success` 확인.
- 태그: 태그 직전 `origin/main`을 다시 조회해 검증 SHA와 같을 때 `v0.17.0`을 push한다. `release.yml` 성공을 확인한다.
- 배포: 운영 `prod.env`에 `BILLING_ENABLED=true`, `LEGAL_PUBLISHED=true`, 새 시크릿 파일 경로를 넣고 `SIGNUP_ENABLED=false`를 유지한다. 깨끗한 checkout에서 `python3 scripts/install-deploy-controller.py <dir>` → `<dir>/deploy deploy v0.17.0`. 배포 전 별도 백업은 하지 않는다(D3).
- 심사 계정: 운영에서 CLI로 심사용 조직과 owner 계정을 만든다. 비밀번호는 사용자에게만 전달하고 기록하지 않는다.
- 심사 안내문 `docs/s15-release-catchup/review-guide.md`: 로그인 URL, 결제 진입 경로, 테스트 결제 안내(실제 청구 없음), 기대 화면, 해지 방법.

## F8 정합 (#124, #125, #118, #223)

- #124: 기존 코멘트 근거로 체크박스를 갱신하고, no-outbound 단위 테스트를 CI에 넣는다. 40·41행은 재개 조건만 적는다.
- #125: 산출 문서의 한국어 스타일과 Mermaid를 검토한다. Compose 실호스트는 재개 조건만 적는다.
- #223, #237: 수용 기준을 증거와 대조해 충족하면 닫는다.
- 외부 대기 항목마다 선행 조건, 담당, 필요한 설정, 재개 명령, 성공 증거를 표로 남긴다.

## 검증 명령

AGENTS.md 4절 표 그대로. pnpm은 9.15.4(`npx -y pnpm@9.15.4`). 서버는 Linux swift:6.1(docker volume 또는 CI). DB 통합 테스트는 일회용 DB에서만.

운영 스모크:

- `curl -s https://registry.swiftregistry.io/healthz` → `"version":"0.17.0"`
- 법무 9 URL과 pricing 3 로케일 200, 본문 언어 확인
- 심사 계정으로 테스트 결제 1건 성공, 해지 성공, 웹훅 수신 로그
