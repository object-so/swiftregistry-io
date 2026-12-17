# QUICKSTART — 로컬 publish/resolve 왕복

이 문서는 클린 체크아웃에서 Swift Registry를 로컬로 띄우고, 패키지를 발행(publish)한 뒤
소비 패키지에서 해소(resolve)하는 전 과정을 실제로 재현한 로그를 바탕으로 작성했습니다
(2026-07-16 실증, macOS·Swift 6.3.3. metadata·검색·availability는 2026-11-05 macOS·Swift 6.4.2로 재실증). 트러블슈팅 섹션에는 이 과정에서 실제로 부딪힌 마찰과
그 근본 원인을 그대로 남겼습니다. #586의 패키지 사전 준비·명시적 토큰 권한은 현행 API 계약에 맞춰 개정했으며, 이 문서 전체의 신규 왕복 실행 증거와 과거 실증은 구분합니다.

**필요 도구**: `docker`, `curl`, `jq`(§2 CSRF 토큰·조직 ID 추출과 §5-1 dry-run 인증 토글에 사용 — macOS는 기본 미설치,
`brew install jq`), Swift 6.3.3+.

## 0. 사전 준비

```bash
cp .env.example .env
```

`.env`에서 최소한 아래 값을 dev용 임의 문자열로 채웁니다(운영에는 절대 재사용하지 마세요).
**`$(openssl rand -hex 32)`를 `.env` 파일에 그대로 붙여넣지 마세요** — `.env`는 셸이 아니라 단순
`KEY=VALUE` 텍스트라 명령어가 치환되지 않고 리터럴 문자열로 저장됩니다. 대신 셸에서 먼저 값을
만들어 실제 값을 써 넣으세요:

```bash
sed -i.bak "s|^TOKEN_HASH_PEPPER=.*|TOKEN_HASH_PEPPER=$(openssl rand -hex 32)|" .env
sed -i.bak "s|^SESSION_SECRET=.*|SESSION_SECRET=$(openssl rand -hex 32)|" .env
sed -i.bak "s|^JWT_SIGNING_SECRET=.*|JWT_SIGNING_SECRET=$(openssl rand -hex 32)|" .env
rm -f .env.bak
```

`direnv`를 쓴다면 `direnv allow`로 `.env`를 셸에 로드합니다.

## 1. 스택 기동

```bash
docker compose up -d
```

**주의**: `docker compose up -d`는 이미 빌드된 이미지가 있으면 재사용하고 재빌드하지 않습니다.
최신 커밋을 반영하려면 반드시 먼저 재빌드하세요:

```bash
docker compose build api
docker compose up -d api worker
```

기동이 끝나면 확인:

```bash
curl -s http://localhost:8080/readyz
# {"status":"ready","checks":{"database":"ok","redis":"ok","s3":"ok"}}

# SE-0536 capability 확인. search가 보이면 §5-4의 검색 API를 쓸 수 있습니다.
curl -s http://localhost:8080/availability
# {"capabilities":{"search":{}}}
```

## 2. 가입 → 로그인 → 조직 생성(스코프 클레임)

이 문서 전체가 하나의 임시 작업 디렉터리(`$WORK`)를 공유합니다 — 세션 쿠키를 포함해 어떤
산출물도 저장소 체크아웃 안에 남기지 않기 위해서입니다(저장소 루트에 `cookies.txt`를 그대로
쓰면 `.gitignore`가 잡아주지 않아 실수로 커밋될 수 있습니다):

```bash
set -eu
umask 077
WORK="$(mktemp -d)"
EMAIL="demo@example.com"
PASSWORD="Correct-Horse-Battery-Staple-9"

CSRF_TOKEN="$(curl -fsS -c "$WORK/cookies.txt" http://localhost:8080/api/auth/csrf | jq -er '.token')"
curl -fsS -b "$WORK/cookies.txt" -c "$WORK/cookies.txt" -X POST http://localhost:8080/api/auth/signup \
  -H "x-csrf-token: $CSRF_TOKEN" -H "Content-Type: application/json" \
  -d "{\"email\":\"${EMAIL}\",\"password\":\"${PASSWORD}\"}"
# {"message":"가입 요청이 접수되었습니다."}  — 열거 방지를 위해 항상 202/이 메시지를 반환합니다.

curl -fsS -b "$WORK/cookies.txt" -c "$WORK/cookies.txt" -X POST http://localhost:8080/api/auth/login \
  -H "x-csrf-token: $CSRF_TOKEN" -H "Content-Type: application/json" \
  -d "{\"email\":\"${EMAIL}\",\"password\":\"${PASSWORD}\"}"
# {"user":{...},"memberships":[]}  — 세션 쿠키가 $WORK/cookies.txt에 저장됩니다.

# 로그인은 CSRF 쿠키를 회전합니다. 새 값과 세션 쿠키를 이후 POST에 함께 보냅니다.
CSRF_TOKEN="$(curl -fsS -b "$WORK/cookies.txt" -c "$WORK/cookies.txt" http://localhost:8080/api/auth/csrf | jq -er '.token')"
ORG_ID="$(curl -fsS -b "$WORK/cookies.txt" -c "$WORK/cookies.txt" -X POST http://localhost:8080/api/orgs \
  -H "x-csrf-token: $CSRF_TOKEN" -H "Content-Type: application/json" \
  -d '{"name":"Demo Org","slug":"demo-org","claimScope":true}' | jq -er '.id')"
# 조직 ID가 ORG_ID에 저장됩니다. 이 조직은 demo-org 패키지 scope를 소유합니다.
```

`claimScope: true`를 지정하면 조직 slug와 동일한 패키지 scope(`demo-org`)를 이 조직이
소유하게 됩니다 — 이 scope 아래로만 발행할 수 있습니다.

## 3. 패키지 준비와 최초 API 토큰 발급 (세션 기반)

게시 전에 owner/admin이 패키지 식별자를 준비하고, owner가 해당 패키지의 게시 권한을
명시해 토큰을 발급합니다. Free 요금제 예제이므로 준비할 때 `public`을 직접 선택합니다.
조직 생성이나 scope 점유만으로는 새 패키지를 게시할 수 없습니다.

```bash
# §2의 ORG_ID와 로그인 후 갱신한 CSRF_TOKEN을 사용합니다.
PACKAGE_ID="$(curl -fsS -b "$WORK/cookies.txt" -c "$WORK/cookies.txt" \
  -X POST "http://localhost:8080/api/orgs/${ORG_ID}/packages" \
  -H "x-csrf-token: $CSRF_TOKEN" -H "Content-Type: application/json" \
  -d '{"scope":"demo-org","name":"demo-package","visibility":"public"}' | jq -er '.id')"
# 패키지 식별자만 준비됐으며 릴리스는 아직 없습니다.

curl -fsS -b "$WORK/cookies.txt" -c "$WORK/cookies.txt" \
  -X POST "http://localhost:8080/api/orgs/${ORG_ID}/tokens" \
  -H "x-csrf-token: $CSRF_TOKEN" -H "Content-Type: application/json" \
  -d "$(jq -nc --arg packageID "$PACKAGE_ID" \
    '{name:"quickstart-publish",scopes:["package:read","package:publish"],packages:[{packageID:$packageID,permission:"publish"}]}')"
# {"token":"swr_...","scopes":["package:read","package:publish"],"packages":[...],...}
```

이 토큰은 선택한 패키지에만 접근하며 이후 만든 패키지의 권한은 자동으로 추가되지 않습니다.
`org:admin`·`package:admin`은 발급하지 않습니다. **`token` 필드는 이 응답에서만 평문으로
노출되고 이후 다시 조회할 수 없습니다.** 응답 유실·409가 발생하면 기존 패키지를 조회해
식별자와 공개 범위를 확인하고, 기존 객체를 다시 만들거나 공개 범위를 바꾸지 마세요.

응답의 `token` 값을 아래 명령으로 셸에 저장하세요. 이 토큰은 패키지 게시에 쓰는
자격 증명이므로, 커맨드라인에 직접 타이핑하면 대부분의 인터랙티브 셸 히스토리(`~/.bash_history`
등)에 그대로 남습니다 — `read -rs`(에코 없음, 히스토리 미기록)로 붙여넣으세요:

```bash
read -rs TOKEN
# (프롬프트 없이 대기 — 위 응답의 token 값을 붙여넣고 Enter, 화면에 표시되지 않습니다)
```

## 4. 토큰을 netrc/registries.json에 저장

서버의 SE-0378 `POST /login` 엔드포인트(`LoginController`) 자체는 이미 열려 있습니다.
그런데도 stock `swift package-registry login`을 로컬에서 쓸 수 없는 이유는 서버가 아니라
**클라이언트 제약** 때문입니다 — 이 서브커맨드에는 `--allow-insecure-http`가 아예 없어서
`http://localhost:8080`을 항상 `invalid URL`로 거부합니다(`swift package-registry publish`와
달리 이 플래그 자체가 없습니다). 그래서 자체 CLI를 씁니다:

아래 단계들은 이 CLI를 반복 호출하고, §7에서 이 전역 SwiftPM 설정을 되돌립니다 —
`$WORK/demo-consumer`로 이동한 뒤에도 동작하도록 절대경로로, 되돌릴 수 있도록 변경 전
상태를 먼저 저장해 둡니다:

```bash
REGISTRIES_JSON="$HOME/.swiftpm/configuration/registries.json"
[ -f "$REGISTRIES_JSON" ] && cp "$REGISTRIES_JSON" "$WORK/registries.json.pre-demo.bak"

swift build --package-path server -c release --product swiftregistry
SWIFTREGISTRY_CLI="$(pwd)/server/.build/release/swiftregistry"
"$SWIFTREGISTRY_CLI" --version
echo -n "$TOKEN" | "$SWIFTREGISTRY_CLI" login --registry "http://localhost:8080" --token-stdin
```

### macOS에서 CLI를 빌드할 때

`v0.19.0`을 Apple Swift 6.4.2로 빌드하면 SwiftPM이 `server/Package.resolved`에
`swift-configuration`을 추가할 수 있습니다. `async-http-client` 1.34.0이 Swift 도구
버전에 따라 다른 manifest를 사용하기 때문입니다. 태그의 잠금 파일을 보존하려면 임시
소스 사본에서 위 명령을 실행하고 `server/Package.resolved`의 변경을 확인합니다.
macOS arm64 실증에서는 기존 핀을 모두 유지했고 새 핀 1개를 추가한 뒤
CLI `0.19.0`을 빌드했습니다. [빌드 기록](https://github.com/object-so/swiftregistry-io/issues/603#issuecomment-7368468554)

`--package-path`로 빌드하면 현재 디렉터리가 바뀌지 않습니다 — 아래 단계들은 저장소
바깥의 별도 작업 디렉터리를 쓰므로, `cd server`로 들어간 채 남아있으면 이후 `Package.swift`
생성이 저장소 자신의 `server/Package.swift`를 덮어씁니다.

`~/.netrc`(0600)와 `~/.swiftpm/configuration/registries.json`의 `authentication` 항목이
갱신됩니다. 토큰 자체는 출력되지 않습니다.

기본 레지스트리도 등록합니다(이미 다른 기본 레지스트리가 설정돼 있었다면 위에서 저장한
백업으로 §7이 정확히 복원합니다):

```bash
swift package-registry set http://localhost:8080 --global --allow-insecure-http
```

## 5. 패키지 발행 — `curl PUT`으로 직접 호출

**여기서부터 stock `swift package-registry publish` 대신 REST API를 직접 호출합니다.**
이유는 트러블슈팅 섹션 참고 — 요약하면 SwiftPM의 `publish` 서브커맨드는 *레지스트리에
인증이 설정돼 있으면 HTTP(비-HTTPS) publish 자체를 거부*하도록 설계돼 있어(업스트림 정책,
[swiftlang/swift-package-manager#7170](https://github.com/swiftlang/swift-package-manager/issues/7170)),
토큰이 필요한 로컬 swiftregistry에서는 `--allow-insecure-http`를 줘도 절대 통과하지 못합니다.

**5-1. 아카이브만 준비**(`--dry-run`은 네트워크를 안 쓰므로 이 검증에 안 걸립니다 — 단,
`registries.json`의 `authentication`이 **비어 있어야만** 통과합니다. §4의 `swiftregistry login`이
이미 `authentication.localhost:8080`을 채워놨으므로, 그대로 실행하면 `invalid URL`로 실패합니다.
아래처럼 그 항목만 잠시 비웠다가 복원하세요 — 실제 코드로, 텍스트 설명만이 아닙니다):

`$WORK`는 §2에서 만든 것을 그대로 씁니다(패키지 소스와 `--scratch-directory`를 그 안에 서로
다른 하위 경로로 둡니다 — `--scratch-directory`가 패키지 디렉터리 **안**에 있으면 SwiftPM이
그 디렉터리 자체를 소스 아카이브에 재귀적으로 포함시킵니다):

```bash
mkdir -p "$WORK/demo-package/Sources/DemoPackage" "$WORK/publish-out"
cd "$WORK/demo-package"
cat > Package.swift <<'PKG'
// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "demo-package",
    products: [.library(name: "demo-package", targets: ["DemoPackage"])],
    targets: [.target(name: "DemoPackage")]
)
PKG
echo 'public func greet() -> String { "Hello from Swift Registry!" }' > Sources/DemoPackage/DemoPackage.swift

# 패키지 릴리스 metadata(Registry 명세 Appendix B). 검색과 릴리스 정보 응답에 쓰입니다.
cat > package-metadata.json <<'JSON'
{"author":{"name":"Demo Org"},
 "description":"Networking greeter for the quickstart",
 "licenseURL":"https://example.com/LICENSE",
 "repositoryURLs":["https://github.com/demo-org/demo-package"]}
JSON

cp "$REGISTRIES_JSON" "$WORK/registries.json.bak"
jq 'del(.authentication["localhost:8080"])' "$REGISTRIES_JSON" > "$WORK/registries.json.tmp" && mv "$WORK/registries.json.tmp" "$REGISTRIES_JSON"

swift package-registry publish demo-org.demo-package 1.0.0 \
  --dry-run --url http://localhost:8080 --allow-insecure-http \
  --metadata-path package-metadata.json \
  --scratch-directory "$WORK/publish-out"
# demo-org.demo-package@1.0.0 was successfully prepared for publishing but was not
# published due to dry run flag. Artifacts available at '$WORK/publish-out'.

cp "$WORK/registries.json.bak" "$REGISTRIES_JSON"
```

**5-2. 실제 발행**(REST API PUT, SE-0391 §4.6):

```bash
curl -s -i -X PUT "http://localhost:8080/demo-org/demo-package/1.0.0" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Accept: application/vnd.swift.registry.v1+json" \
  -F "source-archive=@${WORK}/publish-out/demo-org.demo-package-1.0.0.zip;type=application/zip" \
  -F "metadata=@${WORK}/demo-package/package-metadata.json;type=application/json"
# HTTP/1.1 201 Created
# location: http://localhost:8080/demo-org/demo-package/1.0.0
```

새 조직은 Free 요금제라 비공개 패키지를 준비할 수 없습니다(`403 요금제 한도`). §3에서
패키지를 명시적으로 public으로 준비했습니다. 게시는 기존 패키지의 공개 범위를 유지하며
발행 헤더로 기존 패키지를 자동 공개 전환하지 않습니다.

`Authorization: Basic base64(<아무 이름>:<토큰>)`도 발행에 쓸 수 있습니다(비밀번호 칸에는 토큰만,
계정 비밀번호는 거부). `Prefer: respond-async`를 붙이면 `202 Accepted`와 상태 URL(`Location`)을 받고,
그 URL을 조회하면 처리 중 `202`, 완료 시 `301`(릴리스 URL)을 돌려줍니다.

`metadata` 파트는 Appendix B 스키마를 검사합니다. 잘못된 URL이나 형식, 중복 키는 `422`,
64 KiB 초과는 `413`입니다. 서명된 소스 아카이브에 metadata를 붙이려면 `metadata-signature`도 함께 보내야 합니다.

**5-3. 릴리스 metadata 확인**:

```bash
curl -s -H "Accept: application/vnd.swift.registry.v1+json" \
  http://localhost:8080/demo-org/demo-package/1.0.0 | jq -c '{id, metadata}'
# {"id":"demo-org.demo-package","metadata":{"author":{"name":"Demo Org"},...}}
```

**5-4. 검색**(SE-0536 `GET /search`). Swift 6.4.2에 이어 Swift 6.4.4에서도
`swift package-registry --help`의 하위 명령이 `set`·`unset`·`login`·`logout`·`publish`뿐임을
재확인했습니다(2026-12-17). `search`가 없어 API를 직접 호출합니다. 자유어·`name:`·`description:`은
오타를 허용하고, `scope:`·`author:`는 대소문자를 무시한 부분 일치, `pkg:`는 purl로 찾습니다.
`OR`는 `AND`보다 먼저 묶입니다.

```bash
curl -s -G http://localhost:8080/search --data-urlencode 'q=netwrking scope:demo-org' | jq -c '{total, ids: [.results[].identity]}'
# {"total":1,"ids":["demo-org.demo-package"]}
```

검색 결과는 읽기 권한을 따릅니다. 익명 요청은 공개 패키지만, 토큰을 보내면 그 조직의 비공개 패키지도 보입니다.

## 6. 소비 패키지에서 해소(resolve)

```bash
mkdir -p "$WORK/demo-consumer/Sources/demo-consumer" && cd "$WORK/demo-consumer"
cat > Package.swift <<'PKG'
// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "demo-consumer",
    dependencies: [.package(id: "demo-org.demo-package", from: "1.0.0")],
    targets: [.executableTarget(name: "demo-consumer",
        dependencies: [.product(name: "demo-package", package: "demo-org.demo-package")])]
)
PKG
echo 'import DemoPackage
print(greet())' > Sources/demo-consumer/main.swift

swift package resolve --netrc
swift build --netrc
.build/debug/demo-consumer
# Hello from Swift Registry!
```

**`--netrc` 플래그가 필수입니다** — macOS에서 SwiftPM은 기본적으로 netrc보다 Keychain을
우선 조회하는데, 로컬 Keychain에는 당연히 이 토큰이 없어 자격증명 없이 요청을 보내고
비공개 패키지가 조용히 "package not found"로 실패합니다. `--netrc`로 강제해야 실제로
netrc의 토큰을 사용합니다.

## 7. 정리(cleanup)

§4의 `swift package-registry set --global`은 **사용자 전역** SwiftPM 설정을 바꿉니다 — 이
데모 이후에도 `localhost:8080`이 다른 프로젝트의 기본 레지스트리로 계속 잡혀 있으면, 레지스트리
의존성이 있는 다른 패키지가 조용히 이 죽은 로컬 서버를 가리키게 됩니다. `$SWIFTREGISTRY_CLI`는
§4에서 저장소 루트 기준 절대경로로 저장해 두었으므로 §6에서 `$WORK/demo-consumer`로 이동한
뒤에도(그리고 `$WORK` 삭제 이후에도) 그대로 동작합니다. `~/.netrc`의 `localhost:8080` 항목은
`logout`으로 지우고(`--registry` 기본값은 프로덕션 호스트라 명시해야 합니다), 전역 SwiftPM
설정은 §4에서 저장한 백업으로 복원합니다(백업이 없었다면 이 데모가 파일을 새로 만든
것이므로 통째로 지웁니다):

```bash
"$SWIFTREGISTRY_CLI" logout --registry "http://localhost:8080"

if [ -f "$WORK/registries.json.pre-demo.bak" ]; then
  mv "$WORK/registries.json.pre-demo.bak" "$REGISTRIES_JSON"
else
  rm -f "$REGISTRIES_JSON"
fi

rm -rf "$WORK"
```

## 트러블슈팅

| 증상 | 원인 | 해결 |
|---|---|---|
| `swift package-registry set` → `invalid URL` | SwiftPM은 HTTPS가 기본, http는 명시적 허용 필요 | `--allow-insecure-http` 추가 |
| `swift package-registry login` → `invalid URL` | 서버의 `POST /login`은 이미 열려 있음 — `login` 서브커맨드에 `--allow-insecure-http` 옵션 자체가 없어 http를 항상 거부(클라이언트 제약) | 자체 `swiftregistry login`(netrc+registries.json) 사용 |
| `swift package-registry publish` → `invalid URL`(`--allow-insecure-http`를 줘도) | **결정적**(재현 100%): registries.json에 해당 호스트의 `authentication` 항목이 있으면 SwiftPM이 HTTP publish 자체를 거부(업스트림 보안 정책, [#7170](https://github.com/swiftlang/swift-package-manager/issues/7170)) — 자격증명 평문 유출 방지가 목적 | 로컬은 §5처럼 `curl PUT`으로 직접 발행. 프로덕션(HTTPS)은 이 제약이 없어 stock `publish`가 정상 동작 |
| `publish` → `401 유효한 레지스트리 토큰이 필요합니다` | `.env`에 `PUBLISH_TOKEN` 미설정(compose 기본 빈값=비활성) 또는 DB 토큰 미저장/불일치 | §3처럼 세션 기반 `POST /api/orgs/:id/tokens`로 실제 DB 토큰 발급 |
| `swift package resolve`가 발행된 비공개 패키지를 "not found"로 못 찾음 | macOS SwiftPM이 netrc보다 Keychain 우선 조회 — Keychain엔 토큰이 없어 무인증 요청 전송 | `--netrc` 플래그로 강제 |
| releases 응답의 `url`이 `https://`로 나와 후속 요청이 실패 | `REGISTRY_BASE_URL` 미설정 시 `X-Forwarded-Proto`가 정확히 `http`가 아니면 https로 파생(리버스 프록시 없이 직접 접속하면 이 헤더 자체가 없음) | `docker-compose.yml`의 `api` 서비스에 `REGISTRY_BASE_URL: http://localhost:8080`을 전달(이 저장소는 이미 반영됨) |
| 포트 충돌 회피로 `.env`의 `API_PORT`만 바꿨는데 여전히 `:8080`을 가리키는 URL이 응답에 나옴 | `.env.example`의 `REGISTRY_BASE_URL=http://localhost:8080`이 고정값이라 `API_PORT`를 따라가지 않음(다른 `*_URL` 값들도 동일 — §0 상단 주석 참고) | `.env`에서 `REGISTRY_BASE_URL`도 새 포트로 함께 수정 |
| `.env` 미작성 시 발행 계속 비활성 | compose의 `PUBLISH_TOKEN: ${PUBLISH_TOKEN:-}`가 빈 값으로 남음 | `.env` 작성은 §0에서 이미 처리 — 재확인 시 `docker compose config` |
| `docker compose up -d`가 최신 코드를 안 씀 | 기존 이미지 재사용, 자동 재빌드 안 함 | `docker compose build api && docker compose up -d api worker` |

## 참고

- `swift package-registry publish`가 로컬 HTTP+인증 조합에서 원천적으로 막히는 것은
  swiftregistry의 결함이 아니라 SwiftPM 클라이언트의 의도적 설계입니다. 프로덕션
  (`https://registry.swiftregistry.io`)에서는 이 문제가 아예 없으므로, §5의 `curl PUT`
  우회는 **로컬 개발 전용**입니다.
