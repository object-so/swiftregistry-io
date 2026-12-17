# CI·통합 가이드

CI 에서 Swift Registry 를 쓰도록 설정하는 방법을 설명합니다. 설정 파일은 직접 쓰지 않고 **생성기**로 만듭니다. 생성기는 일곱 플랫폼을 지원하며, 어느 플랫폼이든 같은 세 가지를 설정에 넣습니다.

1. **토큰**: 레지스트리 자격 증명을 플랫폼의 시크릿 저장소에서 받습니다. 설정 파일에는 시크릿의 이름만 있고 값은 없습니다.
2. **서명**: 게시용 서명 파일이 제자리에 있는지 확인하고, 내려받은 패키지의 서명 검증을 유지합니다.
3. **공개 호스트 검사**: 의존성이 공개 호스트(예: `github.com`)를 직접 가리키지 않는지 확인합니다.

## 흐름

```mermaid
flowchart TD
    Start["CI 작업 시작"] --> Set["레지스트리 설정<br/>swift package-registry set"]
    Set --> Auth{"인증 방식"}
    Auth -->|SWIFTPM_REGISTRY_TOKEN| Token["swiftregistry login --token-stdin<br/>(netrc 0600 + 인증 선언)"]
    Auth -->|SWIFTPM_NETRC_DATA| Netrc["netrc 기록(0600)<br/>registries.json 에 인증 선언"]
    Token --> Sign["서명 파일 확인(지정한 경우)"]
    Netrc --> Sign
    Sign --> Resolve["의존성 해석<br/>swift package --netrc resolve"]
    Resolve --> Doctor["swiftregistry doctor"]
    Doctor --> Check["swiftregistry mirror check --deny-public-host"]
    Check -->|공개 호스트 의존 없음| Pass["통과"]
    Check -->|공개 호스트 의존 있음| Fail["실패(종료 코드 1)"]
```

Xcode Cloud 의 스크립트에는 «의존성 해석» 단계가 없습니다. Xcode Cloud 는 새로 해석하지 않고 **커밋된 `Package.resolved`** 대로 뒤의 빌드 단계에서 의존성을 받으며, 공개 호스트 검사도 그 파일을 진단합니다([Xcode Cloud](#xcode-cloud) 참고).

## 생성기 사용법

세 생성기는 같은 엔진(`RegistryCore` 의 `CISnippetGenerator`)을 부르므로 같은 입력에 같은 결과를 냅니다.

| 생성기 | 사용법 | 쓰는 경우 |
|---|---|---|
| 대시보드 | `app` 호스트의 `/dashboard/integrations/snippets` 에서 플랫폼과 옵션을 고르고 미리보기를 복사합니다 | 처음 설정할 때, 주의 사항을 읽으며 고를 때 |
| CLI | `swiftregistry ci generate --platform <플랫폼> --registry-url <URL>` | 네트워크가 막힌 환경, 저장소에 바로 쓸 때(`-o <저장소 루트>`) |
| API | `POST /api/integrations/snippets`(세션 인증) | 대시보드가 쓰는 경로입니다. 계약은 `contracts/openapi/management-v1.yaml` 에 있습니다. 주의 사항과 입력 오류에는 바뀌지 않는 식별자가 함께 오고, 대시보드는 그것으로 한국어·영어·일본어 문구를 고릅니다(CLI 의 출력은 한국어입니다) |

CLI 예시:

```bash
# 표준 출력으로 본문을, 표준 오류로 주의 사항을 냅니다.
swiftregistry ci generate --platform gitHubActions --registry-url https://registry.example.com --scope acme

# 저장소 루트에 파일을 씁니다. 이미 있는 파일은 --force 없이는 덮어쓰지 않습니다.
swiftregistry ci generate --platform gitLabCI --auth netrc --registry-url https://registry.example.com -o .

# 파일 이름·형식·본문·주의 사항을 JSON 한 문서로 받습니다(API 의 응답과 같은 형태. 다른 도구가 읽을 때).
swiftregistry ci generate --platform jenkins --registry-url https://registry.example.com --json
```

입력은 다음과 같습니다.

| 입력 | CLI 옵션 | 설명 |
|---|---|---|
| 플랫폼 | `--platform` | `gitHubActions`, `ghes`, `jenkins`, `gitLabCI`, `bitrise`, `fastlane`, `xcodeCloud` |
| 인증 방식 | `--auth token\|netrc` | 아래 «인증 방식 고르기» |
| 레지스트리 URL | `--registry-url` | `https` 만 받습니다. 자격 증명·쿼리·프래그먼트가 든 URL 은 거부합니다 |
| 스코프 | `--scope` | 지정하면 그 스코프만 이 레지스트리로 보냅니다 |
| 패키지 경로 | `--package-path` | Swift 패키지가 저장소 루트에 없을 때의 상대 경로. Xcode Cloud 는 쓰지 않습니다 |
| Xcode 프로젝트 디렉터리 | `--xcode-project-path` | Xcode Cloud 만 씁니다. Xcode 프로젝트·워크스페이스가 있는 디렉터리이며 `ci_scripts` 가 그 안에 놓입니다. 생략하면 저장소 루트입니다(패키지 경로로 대신하지 않습니다) |
| 서명 인증서·키 경로 | `--signing-certificate`, `--signing-key` | 게시용. 둘을 함께 지정합니다 |
| 서명 주체 검사 | `--verify-signatures` | 서명자가 바뀐 것까지 오류로 봅니다 |

생성기는 **시크릿 값을 받지 않습니다.** 토큰이나 netrc 내용을 넣는 입력이 없습니다. 경로와 이름은 허용된 문자만 받으며, 따옴표·`$`·개행처럼 설정 파일의 구조를 바꿀 수 있는 문자가 들어 있으면 생성을 거부합니다.

## 인증 방식 고르기

| | `SWIFTPM_REGISTRY_TOKEN` | `SWIFTPM_NETRC_DATA` |
|---|---|---|
| 시크릿의 내용 | 레지스트리 API 토큰 하나 | netrc 파일의 내용 전체 |
| 스크립트가 하는 일 | `swiftregistry login --token-stdin` 이 netrc(권한 0600)와 `registries.json` 의 인증 선언을 함께 씁니다 | netrc 를 그대로 쓰고(0600), `registries.json` 에 토큰 인증을 선언합니다(`jq` 필요) |
| 고르는 경우 | 레지스트리가 하나일 때. **대부분 이것을 씁니다** | 한 작업이 여러 호스트의 자격 증명을 함께 써야 할 때 |

netrc 방식의 내용은 `machine <호스트> login token password <토큰>` 형식이어야 합니다.

토큰은 **읽기 전용의 최소 권한**으로 발급하십시오. 의존성 해석은 패키지 매니페스트(`Package.swift`)의 코드를 실행하고, 그 코드는 러너에 놓인 자격 증명을 읽을 수 있습니다.

## 서명

서명 관련 입력은 두 가지이고 서로 독립입니다.

- **게시용 서명 파일**(`--signing-certificate`, `--signing-key`): 지정하면 스크립트가 두 파일이 일반 파일이고 읽을 수 있는지 확인합니다. 하나라도 없으면 그 자리에서 실패합니다. 파일 자체는 러너에 안전하게 준비해야 하며 생성기가 다루지 않습니다.
- **서명 주체 검사**(`--verify-signatures`): SwiftPM 은 기본으로 내려받은 패키지의 서명을 검증합니다. 생성물은 이 기본값을 끄는 옵션을 내지 않습니다. 이 입력을 켜면 `--resolver-signing-entity-checking strict` 가 더해져, 같은 패키지의 서명자가 **이전에 기록된 서명자와 다르면** 오류가 됩니다. SwiftPM 은 처음 본 서명자를 `~/.swiftpm/security/signing-entities/` 에 기록해 두고 다음부터 그것과 비교합니다([Package Registry Usage — Publisher TOFU](https://github.com/swiftlang/swift-package-manager/blob/main/Documentation/PackageRegistry/PackageRegistryUsage.md#publisher-tofu)). 매번 새로 만들어지는 일회용 러너에는 그 기록이 없으므로, 작업과 작업 사이에 서명자가 바뀐 것은 «처음 본 서명자»로 받아들여집니다. 그 변화까지 잡으려면 신뢰하는 기준의 이 디렉터리를 작업 시작 때 복원해야 하며, 생성물은 그 복원을 하지 않습니다.

사설 서명 CA는 `swiftregistry trust install`로 DER 파일을 설치하고 `swiftregistry signing doctor`로 체인을 확인합니다. SwiftPM 6.4.2에서 해당 파일을 사용하려면 해석 명령이 읽는 `registries.json`에 디렉터리의 절대 경로를 설정합니다. CI가 작업별 설정을 사용하면 그 설정 파일에 반영합니다.

다음은 레지스트리 한 곳에 적용하는 `security` 설정 예제입니다. 기존 `registries.json`의 설정과 병합하고 실제 경로를 지정합니다.

```json
{
  "security": {
    "registryOverrides": {
      "registry.swiftregistry.io": {
        "signing": {
          "trustedRootCertificatesPath": "/absolute/path/to/trusted-root-certs"
        }
      }
    }
  }
}
```

서명된 릴리스만 허용하는 정책에서는 같은 `signing` 설정의 `onUnsigned`와 `onUntrustedCertificate`를 `error`로 지정합니다. [SwiftPM 6.4.2 서명 구성](https://github.com/swiftlang/swift-package-manager/blob/swift-6.4.2-RELEASE/Documentation/PackageRegistry/PackageRegistryUsage.md#security-configuration).

## 공개 호스트 검사

`swiftregistry mirror check --deny-public-host` 는 해석이 끝난 의존성(`Package.resolved`)을 읽어, 공개 호스트를 직접 가리키는 의존성이 하나라도 있으면 종료 코드 1 로 실패합니다. 사내 레지스트리와 미러만 쓰도록 강제하는 환경에서, 누군가 공개 저장소의 URL 을 의존성으로 추가한 변경을 CI 에서 막는 용도입니다.

이 검사는 **해석 결과를 진단**합니다. 해석 도중의 네트워크 접근을 막지는 않습니다. 네트워크 수준의 차단이 필요하면 러너의 방화벽에서 따로 구성하십시오.

미러로 해소되는 공개 호스트만 허용하려면 `--deny-public-host` 대신 `--fail-on-registry-miss --mirror-map <파일>` 을 씁니다(생성물은 더 엄격한 `--deny-public-host` 를 씁니다).

## 플랫폼별 안내

모든 플랫폼에 공통인 준비물은 **Swift 도구 체인과 `swiftregistry` CLI 가 있는 러너**입니다(netrc 방식은 `jq` 도 씁니다). 생성된 스크립트는 작업 전용 임시 디렉터리에 레지스트리 자격 증명을 쓰고 작업이 끝나면 그 디렉터리만 지웁니다. Xcode Cloud 만 예외로, 사용자 설정에 인증 정보를 선언하고 임시 디렉터리의 `netrc` 를 `~/.netrc` 로 하드 링크합니다. 기존 `~/.netrc` 가 있으면 중단하고, 새로 만든 링크는 지우지 않습니다. 그 파일이 뒤의 빌드 단계까지 남는지는 Xcode Cloud 가 정하며 보장되지 않습니다([Xcode Cloud](#xcode-cloud) 참고).

직접 운영하는 러너를 쓰는 플랫폼(GHES, GitLab CI, Jenkins)의 생성물은 `swift-registry` 라벨이 붙은 러너만 고릅니다. 스크립트가 POSIX sh 를 쓰므로 이 라벨은 Unix·macOS 러너에만 붙이십시오.

### GitHub Actions

- 파일: `.github/workflows/swift-registry.yml`
- 시크릿: 저장소 시크릿이 아니라 **`swift-registry` 환경의 시크릿**으로 등록하고, 그 환경의 배포 브랜치를 `main` 으로 제한하십시오. 저장소 시크릿은 쓰기 권한이 있는 누구나 자기 브랜치의 워크플로를 고쳐 읽을 수 있습니다.
- 트리거는 `main` 푸시뿐입니다. 액션은 커밋 SHA 로 고정되어 있고 `permissions` 는 `contents: read` 입니다.

### GitHub Enterprise Server

- GitHub Actions 와 같은 파일이며 `runs-on` 이 `[self-hosted, swift-registry]` 입니다.
- 고정한 `actions/checkout` 커밋을 서버에서 쓸 수 있어야 합니다(GitHub Connect 나 조직에 동기화한 액션).
- 그 커밋은 Node 24 런타임을 쓰므로 **Actions Runner v2.327.1 이상**이 필요합니다(그 커밋의 `action.yml` 과 README). 러너가 더 오래됐으면 체크아웃 단계에서 실패합니다.

### Jenkins

- 파일: `Jenkinsfile`
- 시크릿: Jenkins Credentials 의 Secret text 로 등록합니다(ID 는 시크릿 이름과 같습니다). 폴더나 파이프라인 범위로 좁히십시오.
- `when { branch 'main' }` 은 **멀티브랜치 파이프라인에서만** 동작합니다. 일반 Pipeline 잡에서는 이 단계가 오류 없이 건너뛰어지므로 그 줄을 지우십시오.
- 이 조건은 보안 경계가 아닙니다. Jenkins 는 Jenkinsfile 이 실행되는 사람을 범위 안의 자격 증명을 쓸 수 있는 사람으로 봅니다. Branch Source 의 신뢰 정책으로 신뢰하지 않는 브랜치의 Jenkinsfile 이 실행되지 않게 하거나, 이 단계를 컨트롤러에 정의한 파이프라인에 두십시오.

### GitLab CI

- 파일: `.gitlab-ci.yml`
- 시크릿: CI/CD 변수로 등록하고 **Protected** 와 **Masked** 를 켭니다. 작업은 보호된 기본 브랜치에서만 돕니다.
- netrc 방식은 내용을 Base64 한 줄로 등록합니다(`base64 < netrc | tr -d '\n'`). GitLab 은 공백이 있는 값을 Masked 로 저장할 수 없기 때문입니다. 이때 가려지는 것은 Base64 문자열뿐이고 디코드된 토큰은 가려지지 않으므로, 가능하면 토큰 방식을 쓰십시오.

### Bitrise

- 파일: `bitrise.yml`
- 시크릿: Bitrise 의 Secrets 에 등록하고 «Expose for Pull Requests» 를 끕니다.
- 트리거 맵은 생성하지 않습니다. 이 워크플로를 신뢰하는 브랜치의 트리거에만 연결하십시오. 스텝은 정확한 버전으로 고정되어 있습니다.

### Fastlane

- 파일: `fastlane/Fastfile`(lane `swift_registry`)
- 시크릿: 이 lane 을 부르는 CI 의 시크릿 저장소에서 환경 변수로 넣습니다. `Fastfile` 이나 `.env` 파일에 적지 마십시오.
- 생성된 lane 에는 브랜치 조건이 없습니다. **신뢰하는 브랜치의 빌드에서만** 이 lane 을 부르고, 시크릿도 그 빌드에만 노출하십시오. 풀 리퀘스트 빌드에 시크릿이 노출되면 `Fastfile` 을 고쳐 읽어 갈 수 있습니다.

### Xcode Cloud

- 파일: `ci_scripts/ci_post_clone.sh`(Xcode 프로젝트나 워크스페이스와 같은 디렉터리)
- 시크릿: 워크플로의 환경 변수로 등록하고 Secret 으로 표시합니다.
- **비공개 레지스트리의 인증은 보장되지 않습니다.** Apple 은 Xcode Cloud 에서 비공개 레지스트리의 자격 증명을 넣는 수단을 문서화하지 않았고, 스크립트가 만든 파일이 뒤 단계까지 남는다고 약속하지 않습니다([Writing custom build scripts](https://developer.apple.com/documentation/xcode/writing-custom-build-scripts)). 생성물의 인증 단계는 문서화되지 않은 동작에 기대므로, 실제 워크플로에서 의존성이 받아지는지 먼저 확인하십시오.
- Xcode Cloud 는 자동 해석을 하지 않고 **커밋된 `Package.resolved`** 로 의존성을 받습니다([Making dependencies available to Xcode Cloud](https://developer.apple.com/documentation/xcode/making-dependencies-available-to-xcode-cloud)). 공개 호스트 검사는 그 파일을 진단하므로 반드시 커밋하십시오.
- 서명 주체 검사(`--verify-signatures`)는 쓸 수 없습니다. 의존성 해석 명령에 옵션을 줄 수 없기 때문이며, 생성기가 그 조합을 거부합니다.
- `swiftregistry` CLI 는 Xcode Cloud 에 없습니다. 스크립트 안에서 먼저 설치하거나 `ci_scripts` 에 포함하십시오. 생성물은 `swiftregistry` 를 이름으로 부르므로, `ci_scripts` 에 넣었다면 그 디렉터리를 `PATH` 에 더하는 줄을 스크립트 앞에 넣어야 합니다(셸은 현재 디렉터리나 `ci_scripts` 에서 명령을 찾지 않습니다).

## 확인하지 않은 것

저장소의 테스트는 생성물의 본문을 스냅샷과 글자 단위로 비교합니다. 형식(YAML·Groovy·Ruby·셸 문법)을 파서로 검사하거나 스크립트를 실행하는 테스트는 없고, 각 플랫폼의 실제 러너에서 돌려 본 것도 아닙니다. 처음 적용할 때는 작은 저장소에서 먼저 확인하십시오.
