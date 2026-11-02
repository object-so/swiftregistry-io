import Vapor
import Fluent
import RegistryCore

// MARK: - PackageQuery 주입(StorageKey 팩토리)

/// `any PackageQuery`를 요청 단위로 공급하는 팩토리. 운영은 요청 DB에 바인딩된
/// ``FluentPackageQuery``를, DB 없는 테스트는 ``InMemoryPackageQuery``(``ReadFixtures``)를
/// 반환한다. `RegistryCore`가 Vapor에 비의존하므로 `FluentPackageQuery`는 `req.db`(`any Database`)만
/// 받으며, 그 값은 요청 시점에만 존재하기에 인스턴스가 아니라 클로저를 저장한다.
struct PackageQueryFactoryKey: StorageKey {
    typealias Value = @Sendable (Request) -> any PackageQuery
}

extension Application {
    /// 요청 → `any PackageQuery` 팩토리. 운영에서는 미설정(기본 Fluent fallback) 또는 명시 설정,
    /// 테스트에서는 인메모리 스텁을 주입한다.
    var packageQueryFactory: (@Sendable (Request) -> any PackageQuery)? {
        get { storage[PackageQueryFactoryKey.self] }
        set { storage[PackageQueryFactoryKey.self] = newValue }
    }
}

extension Request {
    /// 이 요청에 사용할 읽기 조회기. 팩토리가 설정돼 있으면 그것을, 아니면 운영 기본값으로
    /// 이 요청의 DB에 바인딩된 ``FluentPackageQuery``를 만든다(테스트는 항상 팩토리를 주입한다).
    var packageQuery: any PackageQuery {
        application.packageQueryFactory?(self) ?? FluentPackageQuery(database: db)
    }
}

// MARK: - 레지스트리 base URL(절대 URL 소유는 라우트)

/// 레지스트리 base URL. SE-0292의 `releases[v].url`과 latest/successor/predecessor Link는 **절대**
/// URL이며, DAL은 base를 모른다(라우트 소유). 운영은 `REGISTRY_BASE_URL` 환경변수를 configure
/// 시점에 한 번 읽어 저장하고, 테스트는 결정적 값으로 덮어쓴다.
struct RegistryBaseURLKey: StorageKey {
    typealias Value = String
}

extension Application {
    /// 설정된 레지스트리 base URL(`REGISTRY_BASE_URL`). 미설정이면 요청에서 파생한다.
    var registryBaseURL: String? {
        get { storage[RegistryBaseURLKey.self] }
        set { storage[RegistryBaseURLKey.self] = newValue }
    }
}

/// 설정된 레지스트리 base URL 검증. 절대 `http`/`https` origin이어야 하며(스킴+호스트 필수), 잘못된
/// 값(스킴 누락 `registry.example.com`, 비http)은 **startup**에 거부한다(요청 시점에 잘못된 절대 URL을
/// 본문/Link에 내보내는 것을 방지). 끝 슬래시는 정규화한다.
enum RegistryBaseURL {
    /// - Parameter requireHTTPS: 운영 등에서 `https`만 허용(평문 origin 거부). 개발/테스트는 false.
    static func validated(_ raw: String, requireHTTPS: Bool = false) throws -> String {
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              // host는 Foundation이 percent-decode하므로(예: `%0d%0a` → CRLF) reg-name 안전성을 강제한다.
              let host = url.host.map({ $0.contains(":") && !$0.hasPrefix("[") ? "[\($0)]" : $0 }),
              RegistryURLBuilder.isSafeHost(host),
              // origin만 허용: userinfo(자격증명 누출)·query·fragment·경로 금지.
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/" else {
            throw RegistryBaseURLError.invalid
        }
        // 포트가 있으면 유효 TCP 범위여야 한다(예: `:99999`가 URL/Link에 그대로 붙는 것 방지).
        if let port = url.port, !(1...65535).contains(port) {
            throw RegistryBaseURLError.invalid
        }
        // 운영은 TLS 필수(SE-0292) — 평문 http origin은 fail-closed.
        if requireHTTPS, scheme != "https" {
            throw RegistryBaseURLError.insecureInProduction
        }
        // 검증된 컴포넌트로 origin을 재구성한다(끝 슬래시/경로 제거).
        var origin = "\(scheme)://\(host)"
        if let port = url.port { origin += ":\(port)" }
        return origin
    }
}

/// ``RegistryBaseURL`` 검증 실패 사유. **원시 값을 메시지에 담지 않는다** — 거부 사유에 userinfo/토큰이
/// 들어 있을 수 있고 startup 실패는 프로세스/CI 로그에 남으므로 자격증명 누출을 막는다.
enum RegistryBaseURLError: Error, CustomStringConvertible {
    case invalid
    case insecureInProduction
    var description: String {
        switch self {
        case .invalid:
            return "REGISTRY_BASE_URL은 절대 http(s) origin(예: https://registry.example.com — userinfo·경로·query·fragment 불가, 유효 포트)이어야 합니다."
        case .insecureInProduction:
            return "운영에서 REGISTRY_BASE_URL은 https origin이어야 합니다(평문 http 불가)."
        }
    }
}

extension Request {
    /// 절대 URL 구성의 기준(trailing slash 없는 origin). 설정된 `REGISTRY_BASE_URL`을 **우선**한다.
    ///
    /// 미설정 시:
    /// - **운영(.production)**: Host 헤더는 스푸핑 가능하고 응답 캐시를 오염시키므로 파생하지 않고
    ///   **fail-closed**(500) — `REGISTRY_BASE_URL` 설정을 강제한다.
    /// - **개발/테스트**: 요청에서 파생하되 scheme은 `http`/`https`로 제한하고 Host는 RFC 3986 reg-name
    ///   문자(+선택 포트)로 **검증**해 Link 헤더/JSON URL에 따옴표·CRLF·꺾쇠가 주입되는 것을 막는다.
    func registryBaseURL() throws -> String {
        if let configured = application.registryBaseURL, !configured.isEmpty {
            return RegistryURLBuilder.trimmingTrailingSlash(configured)
        }
        guard application.environment != .production else {
            // 운영 미설정은 구성 오류 — 스푸핑 가능한 Host로 절대 URL을 만들지 않는다.
            throw RegistryAbort(.internalServerError(instance: url.path))
        }
        // X-Forwarded-Proto는 임의값이 올 수 있으므로 정확히 "http"만 http, 그 외는 https로 제한.
        let scheme = headers.first(name: "X-Forwarded-Proto") == "http" ? "http" : "https"
        let rawHost = headers.first(name: .host) ?? "localhost"
        guard RegistryURLBuilder.isSafeHost(rawHost) else {
            throw RegistryAbort(.badRequest(detail: "유효하지 않은 Host 헤더입니다.", instance: url.path))
        }
        return "\(scheme)://\(rawHost)"
    }
}
