import Foundation

/// URL 경로로만 백엔드를 식별한다. 저장소 레이아웃은 서버 조회 없이 확정할 수 없다.
public struct RegistryBackend: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case jfrog, native }
    public let kind: Kind
    public let repositoryKey: String?
    public let layoutHint: String?
    public let baseURL: String

    public static func identify(_ raw: String) -> Self {
        guard var components = URLComponents(string: raw), components.host != nil else {
            return Self(kind: .native, repositoryKey: nil, layoutHint: nil, baseURL: "(유효하지 않은 URL)")
        }
        components.user = nil
        components.password = nil
        components.query = nil
        components.fragment = nil
        let parts = components.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
        var key: String?
        if parts.count >= 5 {
            for index in 0...(parts.count - 5) {
                // `%61rtifactory` 는 `artifactory` 와 같은 경로다 — 고정 조각은 디코딩해 비교한다(키는 원문 그대로 둔다).
                func decoded(_ offset: Int) -> String { String(parts[index + offset]).removingPercentEncoding ?? String(parts[index + offset]) }
                if decoded(1) == "artifactory", decoded(2) == "api", decoded(3) == "swift",
                   !parts[index + 4].isEmpty, parts.dropFirst(index + 5).allSatisfy({ $0.isEmpty }) {
                    key = String(parts[index + 4])
                    break
                }
            }
        }
        let hint = ["virtual", "remote", "local"].first { key?.hasSuffix("-" + $0) == true }
        return Self(kind: key == nil ? .native : .jfrog, repositoryKey: key, layoutHint: hint,
                    baseURL: components.string ?? "(유효하지 않은 URL)")
    }

    /// 출력용 주소: 스킴과 호스트만 남긴다. 레지스트리 URL 의 경로에는 자격증명이 실릴 수 있어, 기존 진단이
    /// ``ConfigurationError/redact(_:)`` 로 가리는 것을 여기서 다시 드러내지 않는다. **저장소 키도 경로의 일부**이므로 출력하지
    /// 않는다(`…/api/swift/<값>` 자리에 토큰을 넣은 URL 도 형식상 유효하다). 보여 주는 것은 키의 접미사에서 추정한 레이아웃
    /// (`virtual`·`remote`·`local` 중 하나 — 고정된 세 낱말)뿐이다.
    public var displayOrigin: String { ConfigurationError.redact(baseURL) }

    public var description: String {
        guard kind == .jfrog else { return "네이티브 Swift Registry — " + displayOrigin }
        let layout = layoutHint.map { "\($0)(이름으로 추정)" } ?? "알 수 없음"
        return "JFrog — \(displayOrigin) — 레이아웃: \(layout)"
    }
}

extension RegistryDoctor {
    /// 명시적 opt-in에서만 주입된 점검을 실행한다. 오류 원문과 토큰은 리포트에 포함하지 않는다.
    /// 토큰은 호스트와 포트가 `tokenHost`(`호스트[:포트]`, 포트 생략 시 443)와 일치하는 URL에만 싣는다 — 설정 파일의 URL은 신뢰하지 않는다(나머지는 인증 없이 점검).
    ///
    /// 판정은 `jfrog test-auth` 와 같다(``JFrogAuthResult``):
    ///  - 차단·연결 불가는 오류.
    ///  - 토큰 없이 점검한 URL 은 HTTP 응답을 받았으면 정상이다(비공개 저장소의 401·403 은 «도달 가능»이라는 뜻).
    ///  - 토큰을 실은 URL 은 2xx 가 아니면 오류. 2xx 여도 토큰의 유효성이 확인되지 않았으면 **경고**다 —
    ///    2xx 는 «토큰이 거부되지 않음»일 뿐이므로 «인증 정상»으로 보고하지 않는다.
    /// - Parameter check: 실제 점검(주입 가능). 운영에서는 서버의 연결 점검과 같은 구현(주소 검증 + 연결 고정)이다.
    public static func checkConnections(report: DiagnosticReport, enabled: Bool, token: String?, tokenHost: String?,
                                        check: (String, String?) async -> JFrogAuthResult) async -> DiagnosticReport {
        guard enabled else { return report }
        var items = report.items
        // 토큰 동의는 **호스트와 포트**에 묶는다. 같은 이름의 다른 포트는 다른 서비스일 수 있으므로 포트를 떼고 비교하지
        // 않는다. 포트를 적지 않으면 https 기본 포트(443)다 — `--token-host host` 와 `host:443` 은 같고, `host:8443` 은 다르다.
        func authority(_ components: URLComponents?) -> String? {
            guard let components, var host = components.host?.lowercased(), !host.isEmpty else { return nil }
            while host.hasSuffix(".") { host.removeLast() }
            return "\(host):\(components.port ?? 443)"
        }
        let trustedHost = tokenHost.flatMap { raw -> String? in
            // 호스트[:포트] 만 받는다 — 경로·사용자 정보 등이 붙은 값은 일치시키지 않는다.
            guard let parsed = URLComponents(string: "https://" + raw.trimmingCharacters(in: .whitespacesAndNewlines)),
                  parsed.path.isEmpty, parsed.user == nil, parsed.password == nil, parsed.query == nil, parsed.fragment == nil
            else { return nil }
            return authority(parsed)
        }
        // 토큰을 줬는데 그 토큰을 받을 레지스트리가 하나도 없으면(호스트 오타 등) 모든 요청이 토큰 없이 나간다. 그러면
        // 401·403 이 «도달 가능»으로 통과해, 점검하라고 준 토큰은 한 번도 시험되지 않은 채 성공으로 끝난다.
        let hosts = Set(report.jfrogURLs.compactMap { authority(URLComponents(string: $0)) })
        if token != nil, !report.jfrogURLs.isEmpty, trustedHost.map({ !hosts.contains($0) }) ?? true {
            items.append(DiagnosticItem(severity: .error, title: "JFrog 연결·인증 점검: 토큰을 보낼 레지스트리가 없습니다",
                detail: "--token-host 와 호스트·포트가 일치하는 JFrog 레지스트리가 없어 토큰을 점검하지 못했습니다 — 호스트 이름과 포트를 확인하세요."))
        }
        for url in Set(report.jfrogURLs).sorted() {
            let result: JFrogAuthResult
            let host = authority(URLComponents(string: url))
            let token = (host != nil && host == trustedHost) ? token : nil
            let unsafeToken = token?.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F } ?? false
            if unsafeToken || (try? JFrogIntegration.validateBaseURL(url)) == nil {
                result = JFrogAuthResult(status: .blocked, authenticated: nil)
            } else {
                result = await check(url, token)
            }
            let severity: DiagnosticSeverity
            var note = ""
            switch result.status {
            case .blocked, .unreachable:
                severity = .error
            case .ok where token != nil && result.authenticated != true:
                severity = .warning
                note = " — 토큰은 거부되지 않았지만 유효한지는 확인하지 못했습니다"
            case .ok:
                severity = .ok
            case .unauthorized, .forbidden, .unexpected:
                // 토큰 없이 점검했다면 HTTP 응답 자체가 «도달 가능»의 증거다. 토큰을 실었다면 실패다.
                severity = token == nil ? .ok : .error
                if token == nil { note = " — 토큰 없이 점검(엔드포인트는 응답함)" }
            }
            items.append(DiagnosticItem(severity: severity,
                title: "JFrog 연결·인증 점검: \(result.status.rawValue)\(note)", detail: RegistryBackend.identify(url).displayOrigin))
        }
        return DiagnosticReport(items: items, jfrogURLs: report.jfrogURLs)
    }
}
