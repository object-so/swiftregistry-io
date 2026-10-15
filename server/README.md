# server — 백엔드 (Swift 6 SwiftPM 패키지)

Swift Registry의 백엔드 전체를 담는 단일 Swift 6 패키지입니다. SwiftPM 레지스트리 프로토콜 구현, 비동기 작업 처리, 그리고 `swiftregistry` CLI가 모두 여기에 있습니다. 도메인 로직은 모듈 경계를 엄격히 지켜 분리합니다.

## 현재 상태

`RegistryCore`, `RegistryAPI`, `RegistryWorker`, `RegistryCLI`를 구성하는 SwiftPM 패키지입니다.
세부 진행 상태의 정본은 [Roadmap & Tracking](https://github.com/object-so/swiftregistry-io/issues/1)과 페이즈별 이슈입니다.

JFrog 연결 프로브는 `REGISTRY_NO_OUTBOUND=true` 또는 `1`일 때 DNS 조회 전에 `blocked`를 반환합니다.
서버와 `swiftregistry jfrog test-auth`가 같은 경계를 사용합니다. 미설정·빈 값·`false`·`0`은 기존 동작을
유지하고, 그 외 값은 차단합니다. 기존 SSRF 주소 검증·DNS IP 고정·redirect 거부는 유지합니다.
DB·Redis·설정된 아티팩트 스토리지 연결은 계속 사용합니다. import/sync worker의 실제 원격 fetch는 아직
구현되지 않아 해당 경로의 실행 증거는 없습니다. 운영 Compose 환경변수 연결은 별도 control-plane 변경입니다.

## 레지스트리 요청 제한

레지스트리 read·publish·login 요청은 본문 수집 전에 제한합니다. 기본값은 60초 창당 익명 IP 60회,
인증된 토큰 UUID 600회입니다. 인증 DB 조회 전에 IP별로 두 한도 중 큰 값을 상한으로 적용하므로,
같은 IP의 여러 토큰도 사전 IP 상한을 공유합니다. 무효 토큰을 바꿔 제시해도 익명 버킷을 벗어나지 못합니다.
초과 응답은 `429 application/problem+json`, 초 단위 `Retry-After`, `Cache-Control: no-store`를 담습니다.
`/api` 관리 라우트와 health/readiness는 이 제한 밖입니다.

| 환경변수 | 기본값 | 허용 범위 |
|---|---|---|
| `REGISTRY_RATE_LIMIT_ANONYMOUS` | 60 | 1–1,000,000 |
| `REGISTRY_RATE_LIMIT_AUTHENTICATED` | 600 | 1–1,000,000 |
| `REGISTRY_RATE_LIMIT_WINDOW_SECONDS` | 60 | 1–86,400초 |

빈 값·무효 값·0은 기본값을 유지하며 제한을 끄지 않습니다. 개발 Compose는 이 변수를 API에 전달합니다.
다른 배포 프로파일은 서버 프로세스에 환경변수를 직접 전달해야 합니다. 프로덕션 Compose의 전달 설정은
운영 파일 변경 PR로 별도 관리합니다.

운영은 `REDIS_URL`이 필수입니다. Redis의 원자 Lua 카운터로 여러 프로세스가 창을 공유하며,
거부된 요청은 카운터나 만료를 연장하지 않습니다. Redis 장애 때는 분산 상한을 우회하지 않고 안전한 503을 반환합니다.
Redis를 설정하지 않은 개발·테스트는 프로세스별 메모리를 사용합니다(10,000개 버킷 상한).
클라이언트 IP는 기본적으로 소켓 peer이며, 신뢰하는 edge가 헤더를 재작성하는 경우에만 기존
`TRUST_X_FORWARDED_FOR` 설정을 켭니다. 이 플래그를 임의 클라이언트 앞에서 켜면 IP 상한을 위조할 수 있습니다.

테스트용 Redis에서만 `RUN_REDIS_INTEGRATION_TESTS=1`과 `REDIS_TEST_URL`을 지정해 원자성 통합 테스트를 켭니다.
테스트는 무작위 전용 키를 만들고 제거합니다. 운영 Redis에 테스트를 실행하지 않습니다.

## 패키지 경계(엄수)

| 모듈 | 책임 | 비고 |
|---|---|---|
| `RegistryCore` | 도메인 모델 · 검증 · semver · URL 정규화 · 설정 파일 생성 · 아카이브 검사(Zip Slip/zip-bomb 방어) | 순수 도메인. HTTP·DB 프레임워크 의존 최소화 |
| `RegistryAPI` | HTTP 레이어 (Vapor). SwiftPM 레지스트리 프로토콜 + `/api` 대시보드 백엔드 | 레지스트리 호스트에 대시보드 라우트를 섞지 않음 |
| `RegistryWorker` | 비동기 작업 (미러, 서명, 백업, 알림 등) | Redis/DB 큐 소비 |
| `RegistryCLI` | `swiftregistry` 명령줄 도구 (ArgumentParser) | `setup`/`doctor`/`analyze` 등 |

원칙: `web`은 UI만 담당하고 API를 호출합니다. `mcp`는 API를 호출하거나 CLI 로직을 공유합니다. 레지스트리 프로토콜 라우트와 대시보드 라우트를 섞지 않습니다.

```mermaid
flowchart LR
    CLI["RegistryCLI<br/>(swiftregistry)"] --> Core["RegistryCore"]
    API["RegistryAPI<br/>(Vapor)"] --> Core
    Worker["RegistryWorker"] --> Core
    API --> Store[("PostgreSQL · Redis<br/>S3/MinIO")]
    Worker --> Store
```

## 스택

- Swift 6 · Vapor (HTTP) · Fluent/SQLKit + PostgreSQL
- AsyncHTTPClient · Soto (S3 호환 스토리지) · Redis · ZIPFoundation
- ArgumentParser (CLI) · 구조적 로깅 · OpenAPI (계약은 `contracts/openapi`로 생성)

## 계획된 구조

```
server/
  Package.swift
  Sources/
    RegistryCore/      도메인·검증·semver·URL정규화·설정생성·아카이브검사
    RegistryAPI/       Vapor 앱, 레지스트리 프로토콜, /api
    RegistryWorker/    비동기 작업 실행기
    RegistryCLI/       swiftregistry 명령
  Tests/
    RegistryCoreTests/
    RegistryAPITests/
    RegistryCLITests/
```

## 로컬 개발 메모

```bash
# 전체 스택(권장) — 루트에서
make dev          # postgres + redis + minio + mailpit + api + worker + web

# server 단독 작업(코드가 생긴 후)
cd server
swift build
swift test
swiftformat .     # 포맷
```

환경변수는 루트 `.env`에서 로드됩니다. 백엔드가 참조하는 주요 값입니다.

| 변수 | 용도 |
|---|---|
| `DATABASE_URL` | PostgreSQL 접속 (로컬: Docker Compose) |
| `REDIS_URL` / `QUEUE_BACKEND` | 캐시·큐 (`redis`/`database`/`sqs`) |
| `S3_ENDPOINT` 외 `S3_*` | 오브젝트 스토리지 (로컬 MinIO, 클라우드 S3; `S3_FORCE_PATH_STYLE`는 MinIO에서 `true`) |
| `SMTP_*` / `MAIL_FROM` | 메일 (로컬 Mailpit) |
| `JWT_SIGNING_SECRET` · `SESSION_SECRET` · `TOKEN_HASH_PEPPER` | 인증·토큰 (토큰은 저장 시 해시) |
| `HTTP_HOST` / `HTTP_PORT` | API 바인드 주소 (기본 `0.0.0.0:8080`) |

보안 원칙: 시크릿은 코드·로그에 남기지 않고, 토큰은 저장 시 해시하며, 아티팩트는 불변으로 다룹니다. Zip Slip·zip-bomb·SSRF·path-traversal 방어는 `RegistryCore`와 API 경계에서 수행합니다(루트 `SECURITY.md` 참고).
