# web — 공개 사이트 & 대시보드 (Next.js)

Swift Registry의 모든 사용자 대면 UI를 담는 Next.js(App Router) 애플리케이션입니다. 두 가지 표면을 한 코드베이스에서 제공합니다.

- **공개 사이트(public)** — 마케팅·문서·상태 페이지. 정본 호스트 `swiftregistry.io`.
- **대시보드(dashboard)** — 인증된 SaaS 앱. 호스트 `app.swiftregistry.io`.

이 패키지는 **UI 전용**입니다. 모든 데이터는 백엔드 Registry API를 호출해 가져오며, 도메인 로직을 직접 구현하지 않습니다. SwiftPM 레지스트리 프로토콜(`registry.swiftregistry.io`) 라우트는 이 앱에 두지 않습니다.

## 현재 상태

이른 단계(early phased build, pre-1.0)이며 디렉터리는 아직 비어 있습니다. **Phase 6**에서 본격적으로 채워집니다. 그 전까지 `make dev`/`make build-web`는 `package.json`이 없으면 자동으로 건너뜁니다.

## 스택

- Next.js (App Router) · TypeScript · Tailwind CSS
- i18n: `ko` / `en` / `ja` (한국어 주도, 기본 로케일은 `NEXT_PUBLIC_DEFAULT_LOCALE`로 설정)
- OpenAPI에서 생성한 타입 클라이언트로 Registry API 호출 (`contracts/openapi`)

## 디자인

Object Design System 핸드오프를 Next.js/Tailwind로 충실히 재현합니다(프로토타입 DSL을 그대로 복사하지 않습니다).

- 타입페이스: **Pretendard Std** (9웨이트)
- 테마: **다크 기본 + 라이트 토글**, accent `#F05138`(Swift 오렌지) / `#FF6A4D`
- status 컬러: blue / green / yellow / red
- 카드 1px 보더, 약 8~14px 라운드
- 테마·언어 토글은 공통 크롬(global chrome)으로 모든 페이지에 노출

핸드오프 자료는 로컬 `.design-reference/`(gitignore)에 있으며 공유 URL에서 재취득할 수 있습니다.

## 계획된 구조(개략)

```
web/
  app/            App Router 라우트 (public + dashboard 세그먼트, 로케일 분기)
  components/     공통 UI 컴포넌트 (Object DS 기반)
  lib/            API 클라이언트, i18n, 테마 유틸
  messages/       ko/en/ja 번역 리소스
  public/         정적 자산
```

세부 구조는 Phase 6 에픽의 수용 기준을 따릅니다.

## 로컬 개발 메모

```bash
# 저장소 루트에서 전체 스택 기동(권장)
make dev          # postgres + redis + minio + mailpit + api + worker + web

# web 단독 작업 시(코드가 생긴 후)
cd web
pnpm install
pnpm dev          # http://localhost:3000
```

환경변수는 루트 `.env`에서 로드됩니다. 브라우저로 노출되는 값은 `NEXT_PUBLIC_*` 접두사를 사용합니다.

| 변수 | 용도 |
|---|---|
| `NEXT_PUBLIC_PUBLIC_BASE_URL` | 공개 사이트 기준 URL |
| `NEXT_PUBLIC_APP_BASE_URL` | 대시보드 기준 URL |
| `NEXT_PUBLIC_REGISTRY_BASE_URL` | Registry API 기준 URL |
| `NEXT_PUBLIC_DEFAULT_LOCALE` | 기본 로케일 (`ko` / `en` / `ja`) |

빌드·테스트·린트는 루트 `make build-web` / `make test` / `make lint`로도 실행됩니다.
