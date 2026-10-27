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
    typealias Status = JFrogAuthResult.Status
    let reachable: Bool
    let authenticated: Bool?
    let status: Status
    var detail: String {
        switch status {
        case .ok: return "JFrog 엔드포인트가 정상 응답했습니다."
        case .unauthorized: return "JFrog 엔드포인트가 인증을 거부했습니다."
        case .forbidden: return "JFrog 엔드포인트가 요청을 거부했습니다(권한이 부족하거나 이 경로를 허용하지 않을 수 있습니다)."
        case .unreachable: return "JFrog 엔드포인트에 연결할 수 없습니다."
        case .blocked: return "JFrog 엔드포인트가 아웃바운드 주소 정책으로 차단되었습니다."
        case .unexpected: return "JFrog 엔드포인트가 예상하지 못한 HTTP 상태를 돌려주었습니다."
        }
    }

    enum CodingKeys: String, CodingKey { case reachable, authenticated, status, detail }
    init(status: Status, authenticated: Bool? = nil) {
        self.status = status; self.authenticated = authenticated
        reachable = status == .ok || status == .unauthorized || status == .forbidden || status == .unexpected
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
    var noOutbound = false

    func probe(baseURL: String, token: String?) async -> JFrogProbeResult {
        guard !noOutbound else { return .init(status: .blocked) }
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
            // 상태 코드의 분류는 CLI `jfrog test-auth` 와 같은 규칙(``JFrogAuthResult/classify(statusCode:hasToken:)``)을 쓴다.
            let status = try await attempt(baseURL, host, addresses, token, deadline)
            let result = JFrogAuthResult.classify(statusCode: Int(status), hasToken: token != nil)
            return .init(status: result.status, authenticated: result.authenticated)
        } catch { return .init(status: .unreachable) }
    }

    /// 검증을 통과한 주소를 차례로 시도해 처음 응답한 상태 코드를 돌려준다. 여러 주소(A·AAAA)를 가진 호스트에서
    /// 첫 주소 하나가 닿지 않는다고 전체를 «연결 불가»로 보지 않기 위해서다. 모든 시도는 같은 마감 시각을 쓴다.
    /// 어느 주소도 응답하지 않으면 마지막 오류를 던진다. 주소는 호출 전에 이미 **전부** 공개 주소로 확인됐다.
    private func attempt(_ baseURL: String, _ host: String, _ addresses: [String], _ token: String?,
                         _ deadline: NIODeadline) async throws -> UInt {
        var last: any Error = HTTPClientError.deadlineExceeded
        for address in addresses {
            guard NIODeadline.now() < deadline else { break }
            do { return try await request(baseURL, host, address, token, deadline) }
            catch { last = error }
        }
        throw last
    }

    static func isPublicAddress(_ address: String) -> Bool {
        // Resolver 출력은 숫자 IP만 허용한다(이름으로 다시 DNS 조회하는 우회 금지).
        guard (try? SocketAddress(ipAddress: address, port: 443)) != nil else { return false }
        return JFrogIntegration.isPublicHost(address)
    }

    static func live(_ app: Application) -> Self {
        live(pool: app.threadPool, loop: app.eventLoopGroup.next())
    }

    static func connectionConfiguration(host: String, address: String, proxyURL: String? = Environment.get("HTTPS_PROXY")) throws -> HTTPClient.Configuration {
        var config = HTTPClient.Configuration()
        config.redirectConfiguration = .disallow
        config.timeout = .init(connect: .seconds(5), read: .seconds(5))
        config.dnsOverride = [host: address]
        if let proxyURL, !proxyURL.isEmpty {
            // URLComponents treats an empty port as absent; check both allowed path endings in the original URL.
            guard proxyURL.utf8.count <= 2048, proxyURL.utf8.allSatisfy({ $0 >= 33 && $0 < 127 }),
                  let components = URLComponents(string: proxyURL), components.scheme?.lowercased() == "http",
                  let proxyHost = components.host, !proxyHost.isEmpty,
                  proxyHost.utf8.allSatisfy({ $0 >= 33 && $0 < 127 }),
                  components.path.isEmpty || components.path == "/", components.query == nil, components.fragment == nil,
                  components.rangeOfPort == nil || components.port != nil,
                  !proxyURL.hasSuffix(":"), !proxyURL.hasSuffix(":/"),
                  (1 ... 65535).contains(components.port ?? 80)
            else { throw HTTPClientError.invalidURL }
            let authorization = components.user.map { HTTPClient.Authorization.basic(username: $0, password: components.password ?? "") }
            config.proxy = .server(host: proxyHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
                                   port: components.port ?? 80, authorization: authorization)
        }
        return config
    }

    /// 실제 DNS·HTTP 를 쓰는 점검. 서버(``live(_:)``)와 CLI(``JFrogConnectionCheck``)가 같은 것을 쓴다.
    static func live(pool: NIOThreadPool, loop: any EventLoop) -> Self {
        Self(resolve: { host, deadline in
            let promise = loop.makePromise(of: [String].self)
            // 🔴 promise 는 한 번만 완료할 수 있다(두 번 완료하면 프로세스가 죽는다). 마감이 먼저 와서 실패로 완료한 뒤
            // 느린 `getaddrinfo` 가 끝나 다시 완료하지 않도록, 먼저 온 쪽만 완료하게 한다.
            // 두 콜백(마감 타이머, 조회 완료)은 모두 `loop` 위에서 돈다 — 같은 스레드라 잠금 없이 표시 하나로 충분하다.
            let settled = Settled()
            let claim: @Sendable () -> Bool = {
                loop.preconditionInEventLoop()
                if settled.done { return false }
                settled.done = true
                return true
            }
            let timeout = loop.scheduleTask(deadline: deadline) {
                if claim() { promise.fail(HTTPClientError.deadlineExceeded) }
            }
            // shortcut: getaddrinfo는 취소 불가(응답 deadline은 강제), 워커 고갈이 관찰되면 취소 가능한 DNS resolver로 교체.
            pool.runIfActive(eventLoop: loop) { try resolveBlocking(host) }.whenComplete { result in
                timeout.cancel()
                if claim() { promise.completeWith(result) }
            }
            return try await promise.futureResult.get()
        }, request: { url, host, address, token, deadline in
            let config = try connectionConfiguration(host: host, address: address)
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
        }, noOutbound: OutboundPolicy.noOutbound(Environment.get("REGISTRY_NO_OUTBOUND")))
    }

    /// ``live(_:)`` 의 DNS 조회에서 «먼저 온 쪽만 완료» 표시. 한 이벤트 루프 위에서만 읽고 쓴다.
    private final class Settled: @unchecked Sendable { var done = false }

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
            // 소켓 종류를 지정하지 않은 조회는 주소 하나를 STREAM·DGRAM·RAW 로 여러 번 돌려줄 수 있다. 같은 주소를
            // 거듭 시도하면 닿지 않는 주소 하나가 마감 시간을 다 써 버려 다음 주소에 도달하지 못한다 — 한 번만 남긴다.
            let address = String(cString: buffer)
            if !addresses.contains(address) { addresses.append(address) }
            cursor = info.ai_next
        }
        return addresses
    }
}

/// CLI `swiftregistry jfrog test-auth` 가 쓰는 진입점. 서버의 연결 점검과 **같은 구현**이다 — 호스트 이름을 해석한
/// 주소를 전부 검사하고(사설·루프백·예약 대역이 하나라도 있으면 요청 전에 차단), 검사한 주소에 연결을 고정한다.
/// CLI 가 URL 문자열만 검사하고 따로 접속하면, 사설 주소로 해석되는 이름에 토큰을 보내게 된다.
public enum JFrogConnectionCheck {
    public static func run(baseURL: String, token: String?) async -> JFrogAuthResult {
        let probe = JFrogConnectionProbe.live(pool: .singleton, loop: MultiThreadedEventLoopGroup.singleton.any())
        let result = await probe.probe(baseURL: baseURL, token: token)
        return JFrogAuthResult(status: result.status, authenticated: result.authenticated)
    }
}
