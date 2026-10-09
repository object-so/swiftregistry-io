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
                if parts[index + 1] == "artifactory", parts[index + 2] == "api", parts[index + 3] == "swift",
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

    public var description: String {
        guard kind == .jfrog else { return "네이티브 Swift Registry — " + baseURL }
        let layout = layoutHint.map { "\($0)(이름으로 추정)" } ?? "알 수 없음"
        return "JFrog — \(baseURL) — 저장소 키: \(repositoryKey ?? "") — 레이아웃: \(layout)"
    }
}

extension RegistryDoctor {
    /// 명시적 opt-in에서만 주입된 요청을 실행한다. 오류 원문과 토큰은 리포트에 포함하지 않는다.
    /// 토큰은 호스트가 `tokenHost`와 일치하는 URL에만 싣는다 — 설정 파일의 URL은 신뢰하지 않는다(나머지는 인증 없이 점검).
    public static func checkConnections(report: DiagnosticReport, enabled: Bool, token: String?, tokenHost: String?,
                                        request: (String, String?) async throws -> Int) async -> DiagnosticReport {
        guard enabled else { return report }
        var items = report.items
        let trustedHost = tokenHost?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for url in Set(report.jfrogURLs).sorted() {
            let status: JFrogAuthResult.Status
            let host = URLComponents(string: url)?.host?.lowercased()
            let token = (host != nil && host == trustedHost) ? token : nil
            let unsafeToken = token?.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F } ?? false
            if unsafeToken || (try? JFrogIntegration.validateBaseURL(url)) == nil {
                status = .blocked
            } else {
                let code = try? await request(url, token)
                status = JFrogAuthResult.classify(statusCode: code, hasToken: token != nil).status
            }
            items.append(DiagnosticItem(severity: status == .ok ? .ok : .error,
                title: "JFrog 연결·인증 점검: \(status.rawValue)", detail: RegistryBackend.identify(url).baseURL))
        }
        return DiagnosticReport(items: items, jfrogURLs: report.jfrogURLs)
    }
}
