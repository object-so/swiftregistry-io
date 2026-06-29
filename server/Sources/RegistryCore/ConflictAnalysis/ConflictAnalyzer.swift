import Foundation

/// `swiftregistry analyze`의 **순수 로직**(#62). 해석된 의존성(``ResolvedPin``)과 registries.json(``RegistriesConfiguration``)
/// 을 대조해 **Git URL ↔ registry 식별자 충돌**과 **scope 매핑 누락/fallback 위험**을 진단한다. 파일 I/O·네트워크 없음.
///
/// 충돌 판단의 핵심: Git clone URL(`host/owner/repo`)에서 registry 관례인 **`owner.repo` 식별자**를 유도해(소문자,
/// `.git` 제거) registry pin 식별자와 비교한다. 같은 패키지가 Git과 registry 양쪽으로 들어오면 SwiftPM 식별자
/// 충돌/소스 모호로 이어질 수 있으므로 오류로 본다.

/// 충돌 진단 한 건. 심각도는 ``DiagnosticSeverity``를 재사용한다(ok/warning/error).
public struct ConflictFinding: Equatable, Sendable {
    public let severity: DiagnosticSeverity
    /// 대상 패키지 식별자(`owner.repo` 또는 scope.name).
    public let package: String
    public let summary: String
    public let recommendation: String?

    public init(severity: DiagnosticSeverity, package: String, summary: String, recommendation: String? = nil) {
        self.severity = severity
        self.package = package
        self.summary = summary
        self.recommendation = recommendation
    }
}

/// 충돌 분석 결과. 종료 코드는 ``hasConflict``로 정한다(충돌 있으면 실패).
public struct ConflictReport: Equatable, Sendable {
    public let findings: [ConflictFinding]
    public init(findings: [ConflictFinding]) { self.findings = findings }

    /// 오류(충돌) 항목이 하나라도 있으면 true(CLI 종료 코드 1).
    public var hasConflict: Bool { findings.contains { $0.severity == .error } }
    /// 경고 항목이 하나라도 있으면 true.
    public var hasWarning: Bool { findings.contains { $0.severity == .warning } }
}

/// Git↔registry 의존성 충돌·scope 매핑 위험을 진단하는 순수 로직(#62).
public enum ConflictAnalyzer {
    /// 해석된 pin과 registries.json(없으면 nil)을 대조해 충돌·위험을 진단한다.
    /// - 규칙 1(오류): Git pin의 `owner.repo` 식별자가 registry pin 식별자와 일치 = 동일 패키지가 양쪽으로 선언됨.
    /// - 규칙 2(경고): registry pin의 scope가 registries.json에 미매핑(기본 레지스트리도 없음) = 해석 실패/fallback 위험.
    /// - 규칙 3(경고): Git pin의 scope가 registries.json에 매핑됨 = registry로도 해석될 수 있음(replaceScmWithRegistry 전환 위험).
    public static func analyze(pins: [ResolvedPin], registries: RegistriesConfiguration?) -> ConflictReport {
        var findings: [ConflictFinding] = []
        let registryIdentities = Set(pins.filter { $0.kind == .registry }.map { $0.identity })
        // 원격 Git pin만 레지스트리 충돌 분석 대상 — 로컬(localSourceControl) 의존성은 원격 URL이 아니므로 제외(거짓 충돌 방지).
        let scmPins = pins.filter { $0.kind == .remoteSourceControl }

        // 규칙 1: Git pin이 registry 식별자와 동일 패키지 → 충돌(오류).
        for pin in scmPins {
            guard let candidate = gitRegistryIdentity(for: pin.location) else { continue }
            if registryIdentities.contains(candidate) {
                findings.append(ConflictFinding(
                    severity: .error, package: candidate,
                    summary: "동일 패키지가 Git URL(\(redactedLocation(pin.location)))과 registry 식별자('\(candidate)') 양쪽으로 선언되었습니다.",
                    recommendation: "하나의 소스로 통일하세요 — registry를 쓰려면 `.package(id: \"\(candidate)\")`만 남기고 Git 의존성을 제거(또는 반대로)."))
            }
        }

        // 규칙 2: registry pin의 scope가 매핑 안 됨 → 경고(기본 레지스트리도 없으면). registries.json 자체가 없으면
        // "설정 부재"는 CLI가 한 번 안내하므로 여기선 per-scope 경고를 내지 않는다(= 설정은 있는데 이 scope만 누락한 경우만).
        for pin in pins where pin.kind == .registry {
            guard let registries else { continue }
            let scope = scopePart(of: pin.identity)
            guard !scope.isEmpty else { continue }
            if registries.registryURL(scope: scope) == nil, registries.registryURL(scope: nil) == nil {
                findings.append(ConflictFinding(
                    severity: .warning, package: pin.identity,
                    summary: "registry 의존성 '\(pin.identity)'의 scope '\(scope)'가 registries.json에 매핑되지 않았습니다.",
                    recommendation: "`swiftregistry setup --scope \(scope) --url <registry>`로 매핑하세요 — 미매핑이면 새 체크아웃에서 해석에 실패하거나 소스 컨트롤로 fallback합니다."))
            }
        }

        // 규칙 3: Git pin의 scope가 매핑됐거나 **기본 레지스트리**가 있으면 registry로도 해석될 수 있음(경고). 규칙 1(충돌)과
        // 중복 제외. 기본 레지스트리는 scope 무관하게 SCM→registry 변환의 fallback이 되므로 규칙 2와 동일하게 함께 본다(R2-3).
        for pin in scmPins {
            guard let candidate = gitRegistryIdentity(for: pin.location), !registryIdentities.contains(candidate) else { continue }
            let scope = scopePart(of: candidate)
            guard !scope.isEmpty,
                  registries?.registryURL(scope: scope) != nil || registries?.registryURL(scope: nil) != nil else { continue }
            findings.append(ConflictFinding(
                severity: .warning, package: candidate,
                summary: "Git 의존성 '\(redactedLocation(pin.location))'(scope '\(scope)')가 registries.json의 레지스트리로도 해석될 수 있습니다.",
                recommendation: "의도한 소스를 확인하세요 — replaceScmWithRegistry가 활성화되면 이 의존성이 registry로 전환될 수 있습니다."))
        }

        return ConflictReport(findings: findings.sorted {
            ($0.severity == $1.severity) ? ($0.package < $1.package) : (severityRank($0.severity) < severityRank($1.severity))
        })
    }

    /// Git clone URL에서 registry 관례 식별자 `owner.repo`(소문자, `.git` 제거)를 유도한다. `https://`/`ssh://`와
    /// scp 형식(`git@host:owner/repo`)을 모두 지원한다. 경로 컴포넌트가 2개 미만이면 nil.
    static func gitRegistryIdentity(for location: String?) -> String? {
        guard var path = location, !path.isEmpty else { return nil }
        // 로컬 경로/파일 URL은 원격 Git이 아니므로 제외(레지스트리 식별자로 오인 금지) — file://·절대/상대 경로·홈(~).
        if path.lowercased().hasPrefix("file:") || path.hasPrefix("/") || path.hasPrefix(".") || path.hasPrefix("~") { return nil }
        if let range = path.range(of: "://") { path = String(path[range.upperBound...]) }  // scheme 제거
        // query·fragment를 userinfo(@)보다 **먼저** 제거 — query/fragment 안의 @(토큰·이메일 등)가 userinfo로 오인돼
        // 경로가 잘려나가지 않도록(userinfo @는 URL 구조상 경로/query보다 앞에 온다).
        if let cut = path.firstIndex(where: { $0 == "?" || $0 == "#" }) { path = String(path[..<cut]) }
        if let range = path.range(of: "@") { path = String(path[range.upperBound...]) }     // userinfo/scp 사용자 제거
        path = path.replacingOccurrences(of: ":", with: "/")                                // scp host:owner → host/owner
        let comps = path.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard comps.count >= 2 else { return nil }
        var repo = comps[comps.count - 1]
        if repo.lowercased().hasSuffix(".git") { repo.removeLast(4) }                        // `.git`/`.GIT` 대소문자 무시
        let owner = comps[comps.count - 2]
        guard !repo.isEmpty, !owner.isEmpty else { return nil }
        // registry 패키지명 문법(`[a-z0-9]([-_]?[a-z0-9])*`)은 점을 허용하지 않으므로, 점이 든 repo(예: `GRDB.swift`)는
        // registry에서 `grdb_swift`처럼 점이 `_`로 매핑된다. 후보 식별자도 동일하게 정규화해 매칭 누락을 막는다(.git 제거 후).
        let normalizedRepo = repo.replacingOccurrences(of: ".", with: "_")
        return "\(owner).\(normalizedRepo)".lowercased()
    }

    /// 식별자의 scope 부분(첫 `.` 앞). scope.name이 아니면 빈 문자열.
    private static func scopePart(of identity: String) -> String {
        guard let dot = identity.firstIndex(of: ".") else { return "" }
        return String(identity[..<dot])
    }

    /// 위치(Git URL)를 출력하기 전 userinfo(토큰 가능)를 제거한다(보안 제품 — 비밀 미노출). 파싱 실패 시 통째로 가린다.
    private static func redactedLocation(_ location: String?) -> String {
        guard let location, !location.isEmpty else { return "(알 수 없음)" }
        if var components = URLComponents(string: location), components.host != nil {
            // userinfo뿐 아니라 query·fragment도 자격증명 벡터이므로 모두 제거(CI 로그에 토큰 노출 금지 — §보안).
            components.user = nil
            components.password = nil
            components.query = nil
            components.fragment = nil
            if let string = components.string { return string }
        }
        // scp 형식 등 URLComponents로 안 풀리면 식별자만 노출(비밀 가능 부분 차단).
        return gitRegistryIdentity(for: location) ?? "(가려짐)"
    }

    private static func severityRank(_ severity: DiagnosticSeverity) -> Int {
        switch severity {
        case .error: return 0
        case .warning: return 1
        case .ok: return 2
        }
    }
}
