# server — 백엔드 (Swift 6 SwiftPM 패키지)

Swift Registry의 백엔드 전체를 담는 단일 Swift 6 패키지입니다. SwiftPM 레지스트리 프로토콜 구현, 비동기 작업 처리, 그리고 `swiftregistry` CLI가 모두 여기에 있습니다. 도메인 로직은 모듈 경계를 엄격히 지켜 분리합니다.

## 현재 상태

JFrog 연결 프로브는 `REGISTRY_NO_OUTBOUND=true` 또는 `1`일 때 DNS 조회 전에 `blocked`를 반환합니다.
서버와 `swiftregistry jfrog test-auth`가 같은 경계를 사용합니다. 미설정·빈 값·`false`·`0`은 기존 동작을
유지하고, 그 외 값은 차단합니다. 기존 SSRF 주소 검증·DNS IP 고정·redirect 거부는 유지합니다.
DB·Redis·설정된 아티팩트 스토리지 연결은 계속 사용합니다. import/sync worker의 실제 원격 fetch는 아직
구현되지 않아 해당 경로의 실행 증거는 없습니다. 운영 Compose 환경변수 연결은 별도 control-plane 변경입니다.

이른 단계(early phased build, pre-1.0)이며 `Sources/`·`Tests/`의 모듈 디렉터리는 아직 비어 있습니다(`Package.swift` 미생성). 백엔드는 **Phase 1~5**에 걸쳐 채워집니다.

- Phase 1: `RegistryCore` 도메인 모델·검증, 데이터 계층, seed
- Phase 2~3: `RegistryAPI`의 레지스트리 read/publish 프로토콜
- Phase 4: `RegistryWorker` 비동기 작업(미러·서명·아카이브 처리 등)
- Phase 5: `RegistryCLI`(`swiftregistry`) 사용자 명령

`Package.swift`가 없는 동안 `make build-server`/`make test`는 자동으로 건너뜁니다.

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
