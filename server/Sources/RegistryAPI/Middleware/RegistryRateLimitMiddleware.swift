import Foundation
import RegistryCore
import Redis
import Vapor

actor MemoryRateLimitCounter {
    private var buckets: [String: (count: Int, expires: TimeInterval)] = [:]
    private var nextExpiry = TimeInterval.infinity
    private let capacity: Int

    init(capacity: Int = 10_000) {
        precondition(capacity > 0)
        self.capacity = capacity
    }

    func retryAfter(key: String, limit: Int, window: Int, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Int {
        if let bucket = buckets[key], bucket.expires > now {
            guard bucket.count < limit else { return max(1, Int(ceil(bucket.expires - now))) }
            buckets[key] = (bucket.count + 1, bucket.expires)
            return 0
        }
        buckets.removeValue(forKey: key)
        if buckets.count >= capacity {
            if now >= nextExpiry {
                buckets = buckets.filter { $0.value.expires > now }
                nextExpiry = buckets.values.map(\.expires).min() ?? .infinity
            }
            guard buckets.count < capacity else { return max(1, Int(ceil(nextExpiry - now))) }
        }
        let expires = now + Double(window)
        buckets[key] = (1, expires)
        nextExpiry = min(nextExpiry, expires)
        return 0
    }
}

struct RegistryRateLimitMiddleware: AsyncMiddleware {
    let settings: RegistryRateLimitSettings
    let consume: @Sendable (Request, String, Int, Int) async throws -> Int

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        // Vapor가 매칭한 실제 라우트를 보고, 본문 수집·인증 DB 조회보다 먼저 제한한다.
        let path = request.route?.path ?? []
        let operatorAuthentication = path.starts(with: [.constant("api"), .constant("operator"), .constant("auth")])
        let recovery = path.count >= 3 && path[0] == .constant("api") && path[1] == .constant("auth")
            && [PathComponent.constant("password-reset"), .constant("email-verification")].contains(path[2])
        let dashboardAuthentication = path.count >= 3 && path[0] == .constant("api") && (
            (path[1] == .constant("auth") && [PathComponent.constant("login"), .constant("passkey"), .constant("social")].contains(path[2])) ||
            (path[1] == .constant("account") && path[2] == .constant("totp")))
        let publicStatus = (request.method == .GET || request.method == .HEAD) && (
            path == [.constant("api"), .constant("status"), .constant("incidents")] ||
                path == [.constant("api"), .constant("status"), .constant("incidents"), .parameter("id")])
        let billingWebhook = path == [.constant("api"), .constant("billing"), .constant("toss"), .constant("webhook")]
        let trustedExchange = path == [.constant("api"), .constant("publish"), .constant("trusted"), .parameter("registrationID"), .constant("exchange")]
        let registryProtocol: Bool
        switch path.first {
        case .parameter("scope"), .constant("identifiers"), .constant("login"), .constant("search"), .constant("publish-jobs"):
            registryProtocol = true
        default: registryProtocol = false
        }
        switch path.first {
        case .parameter("scope"), .constant("identifiers"), .constant("login"), .constant("search"), .constant("publish-jobs"): break
        case .constant("api") where recovery || publicStatus || dashboardAuthentication || operatorAuthentication || billingWebhook || trustedExchange: break
        default: return try await next.respond(to: request)
        }
        let ip = AuthGuard.clientIP(request) ?? "unknown"
        let ipKey = SourceArchiveChecksum.sha256Hex(Array(ip.utf8))
        if trustedExchange {
            try await enforce(request, key: "trusted-publish-exchange:\(ipKey)", limit: settings.anonymous)
            return try await next.respond(to: request)
        }
        if operatorAuthentication {
            try await enforce(request, key: "operator-auth:\(ipKey)", limit: settings.anonymous)
            return try await next.respond(to: request)
        }
        if path == [.constant("search")] || path == [.constant("search"), .constant("catalog")] {
            // A separate, lower IP budget bounds search work before authentication/DB queries.
            try await enforce(request, key: "search:\(ipKey)", limit: max(1, min(settings.anonymous, settings.authenticated) / 5))
            return try await next.respond(to: request)
        }
        if billingWebhook {
            try await enforce(request, key: "billing-webhook:\(ipKey)", limit: settings.anonymous)
            return try await next.respond(to: request)
        }
        if dashboardAuthentication {
            try await enforce(request, key: "dashboard-auth:\(ipKey)", limit: settings.anonymous)
            return try await next.respond(to: request)
        }
        if publicStatus {
            // Public history never borrows a bearer budget or consumes registry/recovery attempts.
            try await enforce(request, key: "public-status:\(ipKey)", limit: settings.anonymous)
            return try await next.respond(to: request)
        }
        if recovery {
            // Registry traffic and bearer identities cannot consume or evade this recovery budget.
            try await enforce(request, key: "recovery:\(ipKey)", limit: settings.anonymous)
            return try await next.respond(to: request)
        }
        // 인증 전 IP 상한은 토큰을 바꿔가며 인증 DB를 공격하는 경우도 묶는다.
        try await enforce(request, key: "attempt:\(ipKey)", limit: max(settings.anonymous, settings.authenticated))
        // 관리 경로에서는 브라우저가 자동 첨부한 Basic 자격증명을 신원으로 사용하지 않는다.
        let token = registryProtocol ? ReadIdentityMiddleware.bearerToken(request.headers) : request.headers.bearerAuthorization?.token
        var identity: PublishIdentity?
        if let token, !token.isEmpty, let authenticator = request.publishAuthenticator {
            let result: Result<PublishIdentity, any Error>
            do { result = .success(try await authenticator.authenticate(bearer: token, clientIP: ip)) }
            catch { result = .failure(error) }
            request.storage[RateLimitIdentityKey.self] = (SourceArchiveChecksum.sha256Hex(Array(token.utf8)), result)
            identity = try? result.get()
        }
        if let identity {
            // 운영 토큰은 불변 UUID로 묶고, 로컬 정적 토큰은 하나의 버킷을 공유한다. 평문 토큰은 저장하지 않는다.
            let key = identity.serviceCredentialID.map { "service-credential:\($0.uuidString)" }
                ?? identity.trustedPublishingCredentialID.map { "trusted-publish:\($0.uuidString)" }
                ?? identity.tokenID.map { "token:\($0.uuidString)" } ?? "local-token"
            try await enforce(request, key: key, limit: settings.authenticated)
        } else {
            try await enforce(request, key: "anonymous:\(ipKey)", limit: settings.anonymous)
        }
        return try await next.respond(to: request)
    }

    private func enforce(_ request: Request, key: String, limit: Int) async throws {
        let retry: Int
        do { retry = try await consume(request, "swr:rate-limit:\(key)", limit, settings.windowSeconds) }
        catch {
            // Redis 장애 때 프로세스별 메모리로 바꾸면 분산 상한이 풀리므로 fail closed.
            throw RegistryAbort(.serviceUnavailable(instance: request.url.path), headers: ["Cache-Control": "no-store", "Vary": "Authorization"])
        }
        if retry > 0 {
            throw RegistryAbort(.init(title: "Too Many Requests", status: 429, instance: request.url.path),
                                headers: ["Retry-After": String(retry), "Cache-Control": "no-store", "Vary": "Authorization"])
        }
    }

    // INCR와 만료를 원자적으로 적용한다. 거부된 요청은 카운터를 늘리거나 만료를 연장하지 않는다.
    static let redisScript = """
    local count = tonumber(redis.call('GET', KEYS[1]) or '0')
    if count < tonumber(ARGV[1]) then
        local current = redis.call('INCR', KEYS[1])
        if current == 1 then redis.call('EXPIRE', KEYS[1], ARGV[2]) end
        return 0
    end
    return math.max(1, redis.call('TTL', KEYS[1]))
    """

    static func redisRetryAfter(_ client: any RedisClient, key: String, limit: Int, window: Int) -> EventLoopFuture<Int> {
        client.send(command: "EVAL", with: [
            .init(from: redisScript), .init(from: 1), .init(from: key), .init(from: limit), .init(from: window),
        ]).flatMapThrowing { value in
            guard let retry = value.int, retry >= 0 else { throw Abort(.serviceUnavailable) }
            return retry
        }
    }
}

struct RateLimitIdentityKey: StorageKey {
    typealias Value = (digest: String, result: Result<PublishIdentity, any Error>)
}

extension Request {
    func rateLimitedIdentity(for token: String) throws -> PublishIdentity? {
        guard let cached = storage[RateLimitIdentityKey.self], cached.digest == SourceArchiveChecksum.sha256Hex(Array(token.utf8)) else { return nil }
        return try cached.result.get()
    }
}

enum RegistryRateLimitConfigurationError: Error { case redisRequiredInProduction }

func configureRegistryRateLimiting(_ app: Application, settings: RegistryRateLimitSettings = .resolved { Environment.get($0) }) throws {
    let middleware: RegistryRateLimitMiddleware
    if app.redis.configuration != nil {
        middleware = RegistryRateLimitMiddleware(settings: settings) { request, key, limit, window in
            try await RegistryRateLimitMiddleware.redisRetryAfter(request.redis, key: key, limit: limit, window: window).get()
        }
    } else {
        guard app.environment != .production else { throw RegistryRateLimitConfigurationError.redisRequiredInProduction }
        let memory = MemoryRateLimitCounter()
        middleware = RegistryRateLimitMiddleware(settings: settings) { _, key, limit, window in
            await memory.retryAfter(key: key, limit: limit, window: window)
        }
    }
    app.middleware.use(middleware)
}
