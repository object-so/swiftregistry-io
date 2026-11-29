# Enterprise Server 설치와 운영

전체 저장소의 검증된 릴리스를 전용 Linux 호스트에 설치한다.
[Compose 설치 절차](install/README.md)의 환경 격리·파일 시크릿·TLS·기동 순서를 따른다.
프로파일은 루트 Compose를 포함하고 `enterprise.override.yml`에서 API·worker·migration의
`BILLING_ENABLED=false`를 고정한다. 운영 스택과 같은 데몬·볼륨을 공유하지 않는다.

## 설정

[환경 예제](install/.env.prod.example)를 저장소 밖 0600 파일에 복사한다.
`SIGNUP_ENABLED=false`가 기본이며, 가입 허용은 설치 운영자가 명시한다.
`MAIL_PROVIDER=disabled`는 메일 발송·자가 복구 요청·이메일 인증을 비활성화한다.
SMTP 설정 계약은 `MAIL_PROVIDER=smtp`, `MAIL_FROM`, `APP_ORIGIN`, `SMTP_HOST`,
`SMTP_PORT`(587 또는 465), `SMTP_TLS=starttls|tls`,
`SMTP_USERNAME` 또는 `SMTP_USERNAME_FILE`, `SMTP_PASSWORD_FILE`이다.
파일 경로는 `MAIL_SECRETS_DIR`를 `/run/mail`에 읽기 전용 마운트한 컨테이너 내부 경로다.

SMTP는 STARTTLS 또는 implicit TLS(`SMTP_TLS=tls`)만 허용하며 시스템 신뢰 루트와 호스트 이름을
검증한다. 인증은 TLS 완료 후 PLAIN/LOGIN으로 수행한다. 연결·응답 제한은 각각 10초다.
기본값은 `disabled`이며 SMTP 빌드·통합 검증은 별도로 수행해야 한다.
`SMTP_PASSWORD` 파일 값도 로깅 redactor 목록에 포함한다.

`SIGNING_CA_DIR`를 `/run/signing-ca`에 읽기 전용 마운트하고 `SIGNING_CA_KEY_FILE`,
`SIGNING_CA_CERT_FILE`, `SIGNING_CA_PREVIOUS_CERTS_FILE`에 컨테이너 경로를 지정한다.
기존 CA·pepper를 업그레이드 때 새로 생성하지 않는다. 키는 이미지·Git·로그에 넣지 않는다.
`OSV_SCAN_ENABLED=false`가 기본이다. `REGISTRY_NO_OUTBOUND=true`는 구현된 JFrog·webhook·OSV
경로를 차단하지만 일반 네트워크 격리를 대신하지 않는다. 고객 gateway에서 DNS·HTTP·CONNECT 이전
차단과 목적지 TLS·SNI·인증서 실패를 실측하기 전 보안 체크리스트를 완료하지 않는다.

## 메일 disabled 상태의 관리자 복구

서버 DB·pepper에 접근할 수 있는 설치 관리자만 서버 CLI를 실행한다.
API 컨테이너와 동일한 환경·마운트를 사용하는 배포 래퍼의 exec 경로에서 다음 명령을 실행한다.
`APP_ORIGIN`은 고객 앱 HTTPS 오리진이어야 한다.

```bash
swiftregistry admin reset-password --email user@example.com
```

명령은 기존 계정에 대한 1회용 링크를 표준출력에 한 번 출력한다. 새 계정을 만들거나 기존 비밀번호를
직접 덮어쓰지 않는다. DB에는 토큰 해시·만료와 발급 감사 기록만 저장하며 이전 미사용 재설정 토큰을
무효화한다. 링크를 대상 사용자에게 안전한 별도 경로로 전달한다. 터미널 녹화·공유 로그에 남기지 않는다.
사용자는 링크의 비밀번호 재설정 화면에서 새 비밀번호를 입력한다. 메일 발송이 꺼져 있어도
확인 API는 토큰·만료·1회 사용 검증을 수행하며 성공 시 기존 세션을 폐기한다.
이메일 인증·자가 메일 요청은 계속 비활성이다.

## 업그레이드와 복구

[운영 배포 계약](../../docs/operations/pipeline-tiers.md)의 trusted controller 절차를 따른다.
업그레이드 전에 DB·객체·환경·pepper·CA와 이전 이미지 digest를 함께 보관하고 migration 호환성을
확인한다. 코드 rollback은 DB rollback이 아니다.
[백업·복원](backup-restore/README.md), [운영 백업](../../docs/operations/backup.md),
[에어갭 반입 계획](airgap/README.md)을 함께 대조한다. CA 보존·실제 복구 실증은 별도 검증이다.

## 로컬 kind 실측

Linux, Docker/buildx, kind, kubectl, Helm, Python 3, OpenSSL, Swift 6 도구가 필요하다.
차트의 digest 고정 postgres·redis·minio·mc·gateway 이미지를 로컬 Docker에 먼저 준비한다.
사설 미러 인증은 운영자가 별도 절차로 수행하며 스크립트는 사용자 Docker 자격 증명을 읽지 않는다.

```bash
bash scripts/enterprise-kind-proof.sh
```

스크립트는 고유 클러스터·kubeconfig·빌더를 만들고 API·worker·web 이미지를 로컬 빌드/적재한다.
합성 인증서의 신뢰를 시험 서버 이미지와 SwiftPM 프로세스에만 추가하며 시스템 trust store를 바꾸지 않는다.
차트로 postgres·minio를 설치하고 migration·bootstrap 완료, API·worker·web Ready를 확인한다.
포트포워드한 TLS endpoint에 비공개 패키지를 publish하고 임시 소비 패키지에서
`swift package resolve` 후 lockfile의 `kind=registry`와 버전을 검증한다.
실패·취소 시 제한된 로그를 출력하고 소유 클러스터·빌더·이미지·임시 파일을 회수한다.
공용 이미지·캐시·기존 클러스터를 prune하지 않는다. Worker Ready는 업무 처리 증거가 아니다.
이번 수정에서는 스크립트를 실행하지 않았다. macOS SwiftPM의 인증서 신뢰 동작은 확인하지 않았다.

## 이미지 서명과 SBOM

태그 릴리스의 `enterprise-images` job은 기존 X64 self-hosted 풀에서 서버·웹 이미지를 GHCR에
push하고 digest별 SPDX JSON SBOM을 syft로 생성한다. runner에 `syft`, `cosign`이 있어야 하며
전역 도구를 자동 설치하지 않는다. OIDC keyless 서명 뒤 동일 digest·정확한 workflow identity로
검증하고 SBOM과 검증 JSON을 GitHub Release 자산으로 첨부한다. 현재 산출물은 linux/amd64다.
웹 이미지는 공개 SaaS 호스트를 빌드 인자로 사용하므로 자체 설치 호스트에서는 설치 절차에 따라 재빌드한다.
그 재빌드 이미지는 upstream 서명의 대상이 아니며 고객 공급망에서 별도 서명·검증해야 한다.

```bash
cosign verify \
  --certificate-identity 'https://github.com/object-so/swiftregistry-io/.github/workflows/release-jobs.yml@refs/heads/main' \
  --certificate-github-workflow-ref 'refs/tags/vVERSION' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  ghcr.io/object-so/swiftregistry-io-server@sha256:DIGEST
```

태그와 digest를 실제 릴리스 값으로 바꾼다. 이전 직접 실행 워크플로에서 발행한 이미지는 당시 identity인 `release.yml@refs/tags/vVERSION`을 사용한다. 서명 없는 digest는 이 명령에서 실패해야 한다.
이번 작업에서 릴리스 발행·실제 서명·unsigned 거부·클러스터 admission 강제는 검증하지 않았다.
