import Vapor
import AsyncHTTPClient
import NIOCore
import NIOPosix
import RegistryCore
#if os(Linux)
import Glibc
#else
import Darwin
#endif

protocol JFrogConnectionProbing: Sendable {
    func probe(baseURL: String, token: String?) async -> JFrogProbeResult
}

/// 고정된 메시지만 직렬화한다. 업스트림 본문·오류·토큰을 응답이나 로그에 넣지 않는다.
struct JFrogProbeResult: Content, Equatable {
    enum Status: String, Codable, Sendable { case ok, unauthorized, unreachable, blocked, unexpected }
    let reachable: Bool
    let authenticated: Bool?
    let status: Status
    var detail: String {
        switch status {
        case .ok: return "JFrog 엔드포인트가 정상 응답했습니다."
        case .unauthorized: return "JFrog 엔드포인트가 인증을 거부했습니다."
        case .unreachable: return "JFrog 엔드포인트에 연결할 수 없습니다."
        case .blocked: return "JFrog 엔드포인트가 아웃바운드 주소 정책으로 차단되었습니다."
        case .unexpected: return "JFrog 엔드포인트가 예상하지 못한 HTTP 상태를 돌려주었습니다."
        }
    }

    enum CodingKeys: String, CodingKey { case reachable, authenticated, status, detail }
    init(status: Status, authenticated: Bool? = nil) {
        self.status = status; self.authenticated = authenticated
        reachable = status == .ok || status == .unauthorized || status == .unexpected
    }
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        status = try values.decode(Status.self, forKey: .status)
        authenticated = try values.decodeIfPresent(Bool.self, forKey: .authenticated)
        reachable = try values.decode(Bool.self, forKey: .reachable)
    }
    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(reachable, forKey: .reachable)
        try values.encode(authenticated, forKey: .authenticated)
        try values.encode(status, forKey: .status)
        try values.encode(detail, forKey: .detail)
    }
}

struct JFrogConnectionProbe: JFrogConnectionProbing {
    /// 두 경계 모두 주입 가능 — 테스트는 DNS·HTTP 네트워크를 사용하지 않는다.
    let resolve: @Sendable (String, NIODeadline) async throws -> [String]
    let request: @Sendable (String, String, String, String?, NIODeadline) async throws -> UInt

    func probe(baseURL: String, token: String?) async -> JFrogProbeResult {
        let deadline = NIODeadline.now() + .seconds(10)
        do { try JFrogIntegration.validateBaseURL(baseURL) }
        catch { return .init(status: .blocked) }
        guard let rawHost = URL(string: baseURL)?.host else { return .init(status: .blocked) }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        // HTTP 헤더 삽입을 막는다. 어떤 실패 경로도 토큰을 메시지로 보간하지 않는다.
        if let token, token.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            return .init(status: .blocked)
        }
        do {
            let addresses = try await resolve(host, deadline)
            guard !addresses.isEmpty else { return .init(status: .unreachable) }
            guard addresses.allSatisfy(Self.isPublicAddress) else { return .init(status: .blocked) }
            let status = try await request(baseURL, host, addresses[0], token, deadline)
            switch status {
            case 200..<300: return .init(status: .ok, authenticated: token == nil ? nil : true)
            case 401, 403: return .init(status: .unauthorized, authenticated: token == nil ? nil : false)
            default: return .init(status: .unexpected)
            }
        } catch { return .init(status: .unreachable) }
    }

    static func isPublicAddress(_ address: String) -> Bool {
        // Resolver 출력은 숫자 IP만 허용한다(이름으로 다시 DNS 조회하는 우회 금지).
        guard (try? SocketAddress(ipAddress: address, port: 443)) != nil else { return false }
        return JFrogIntegration.isPublicHost(address)
    }

    static func live(_ app: Application) -> Self {
        let pool = app.threadPool
        let loop = app.eventLoopGroup.next()
        return Self(resolve: { host, deadline in
            let promise = loop.makePromise(of: [String].self)
            let timeout = loop.scheduleTask(deadline: deadline) { promise.fail(HTTPClientError.deadlineExceeded) }
            // shortcut: getaddrinfo는 취소 불가(응답 deadline은 강제), 워커 고갈이 관찰되면 취소 가능한 DNS resolver로 교체.
            pool.runIfActive(eventLoop: loop) { try resolveBlocking(host) }.whenComplete { result in
                promise.completeWith(result)
                timeout.cancel()
            }
            return try await promise.futureResult.get()
        }, request: { url, host, address, token, deadline in
            var config = HTTPClient.Configuration()
            config.redirectConfiguration = .disallow
            config.timeout = .init(connect: .seconds(5), read: .seconds(5))
            // 검증한 숫자 IP로만 연결한다. URL의 원래 호스트로 SNI·인증서 검증·Host를 유지한다.
            config.dnsOverride = [host: address]
            let client = HTTPClient(configuration: config)
            do {
                var request = HTTPClientRequest(url: url)
                request.method = .HEAD // 응답 본문을 읽지 않는다.
                if let token { request.headers.add(name: "Authorization", value: "Bearer " + token) }
                let response = try await client.execute(request, deadline: deadline)
                let status = response.status.code
                try await client.shutdown()
                return status
            } catch {
                try? await client.shutdown()
                throw error
            }
        })
    }

    private static func resolveBlocking(_ host: String) throws -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else {
            throw HTTPClientError.invalidURL
        }
        defer { freeaddrinfo(first) }
        var addresses: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let node = cursor {
            let info = node.pointee
            guard info.ai_family == AF_INET || info.ai_family == AF_INET6 else {
                throw HTTPClientError.invalidURL
            }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(info.ai_addr, info.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else {
                throw HTTPClientError.invalidURL
            }
            addresses.append(String(cString: buffer))
            cursor = info.ai_next
        }
        return addresses
    }
}
