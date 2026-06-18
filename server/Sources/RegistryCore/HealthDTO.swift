/// `/healthz`(liveness) 응답.
public struct HealthResponse: Codable, Sendable, Equatable {
    public var status: String
    public var version: String

    public init(status: String = "ok", version: String = SwiftRegistry.version) {
        self.status = status
        self.version = version
    }
}

/// `/readyz`(readiness) 응답. 의존성별 점검 결과를 담는다.
public struct ReadyResponse: Codable, Sendable, Equatable {
    public var status: String
    public var checks: [String: String]

    public init(status: String, checks: [String: String]) {
        self.status = status
        self.checks = checks
    }
}
