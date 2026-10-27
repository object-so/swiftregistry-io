/// 레지스트리 요청 제한. 무효 설정으로 방어가 꺼지지 않도록 기본값으로 좁힌다.
public struct RegistryRateLimitSettings: Sendable, Equatable {
    public let anonymous: Int
    public let authenticated: Int
    public let windowSeconds: Int

    public init(anonymous: Int = 60, authenticated: Int = 600, windowSeconds: Int = 60) {
        precondition((1...1_000_000).contains(anonymous) && (1...1_000_000).contains(authenticated))
        precondition((1...86_400).contains(windowSeconds))
        self.anonymous = anonymous
        self.authenticated = authenticated
        self.windowSeconds = windowSeconds
    }

    public static func resolved(_ lookup: (String) -> String?) -> Self {
        func value(_ key: String, default fallback: Int, maximum: Int) -> Int {
            guard let raw = lookup(key), let number = Int(raw), (1...maximum).contains(number) else { return fallback }
            return number
        }
        return Self(
            anonymous: value("REGISTRY_RATE_LIMIT_ANONYMOUS", default: 60, maximum: 1_000_000),
            authenticated: value("REGISTRY_RATE_LIMIT_AUTHENTICATED", default: 600, maximum: 1_000_000),
            windowSeconds: value("REGISTRY_RATE_LIMIT_WINDOW_SECONDS", default: 60, maximum: 86_400)
        )
    }
}
