import Foundation

/// 프로젝트 경로의 분석 대상 위치(들)를 탐지한다 — mixed root(Package.swift + Xcode 산출물)면 SwiftPM·Xcode 둘 다.
/// Package.resolved가 `root/.swiftpm`과 Xcode `xcshareddata/swiftpm` 양쪽에 있을 수 있어 어느 쪽도 놓치지 않는다
/// (#62 F2). `analyze`(충돌 분석), `mirror check`(no-github-required 진단, #76), `doctor`(설정 진단, #83)가 공유한다 —
/// «어느 산출물을 볼 것인가»의 기준을 명령마다 따로 두지 않는다.
public func resolvedAnalysisLocations(at path: String, fileSystem: ProjectFileSystem,
                               io: FileSafetyIO) throws -> [(label: String, detection: ProjectDetection)] {
    let detection = try ProjectDetector.detect(at: path, fileSystem: fileSystem)
    // Xcode 산출물은 **전수 열거**한다 — 첫 매치 하나만 보면 같은 root의 두 번째 워크스페이스/프로젝트 그래프가
    // 분석·게이트에서 빠진다(#76 리뷰 R3-2). 산출물이 하나면 기존 라벨("Xcode")을 유지하고, 여럿이면 이름을 붙여
    // 어느 산출물이 실패했는지 출력에서 구분한다.
    func xcodeLocations(_ artifacts: [ProjectDetection]) -> [(label: String, detection: ProjectDetection)] {
        if artifacts.count == 1 { return [("Xcode", artifacts[0])] }
        return artifacts.map { ("Xcode(\((($0.primaryPath ?? $0.root) as NSString).lastPathComponent))", $0) }
    }
    // 워크스페이스가 멤버로 참조하는 프로젝트는 제외한다 — 표준 래퍼 레이아웃(App.xcworkspace + App.xcodeproj)에서
    // lockfile은 워크스페이스가 소유하므로 멤버 프로젝트에 별도 lockfile을 요구하면 영구 false-fail이 된다(#76 리뷰
    // R4-1). 비교는 **정규화한 전체 경로**로 한다 — 이름만 비교하면 중첩 멤버(`Sub/App.xcodeproj`)와 이름만 같은
    // 루트의 독립 프로젝트를 혼동해 독립 그래프가 검사에서 빠진다(R5-2). 멤버십을 읽지 못하면(워크스페이스데이터
    // 부재 등) 제외하지 않는다 — 더 많이 검사하는 방향이 안전.
    func excludingWorkspaceMembers(_ artifacts: [ProjectDetection]) -> [ProjectDetection] {
        func normalize(_ path: String) -> String { URL(fileURLWithPath: path).standardized.path }
        let memberPaths = Set(artifacts.filter { $0.kind == .xcodeWorkspace }.flatMap { workspace -> [String] in
            guard let wsPath = workspace.primaryPath,
                  let members = XcodeWorkspaceMembers.projectLocations(workspacePath: wsPath, io: io) else { return [] }
            return members.map(normalize)
        })
        guard !memberPaths.isEmpty else { return artifacts }
        return artifacts.filter {
            $0.kind != .xcodeProjectOnly || !memberPaths.contains(normalize($0.primaryPath ?? $0.root))
        }
    }
    if detection.kind == .swiftPackage {
        return [("SwiftPM", detection)]
            + xcodeLocations(excludingWorkspaceMembers(ProjectDetector.findXcodeArtifacts(at: detection.root, fileSystem: fileSystem)))
    }
    let artifacts = excludingWorkspaceMembers(ProjectDetector.findXcodeArtifacts(at: path, fileSystem: fileSystem))
    guard !artifacts.isEmpty else { return [("Xcode", detection)] }   // .unknown 등 — 기존 fail-closed 경로 유지.
    return xcodeLocations(artifacts)
}

/// 워크스페이스 `contents.xcworkspacedata`의 FileRef에서 참조된 `.xcodeproj` 위치를 추출한다. `group:` 참조는 **감싸는
/// Group 의 위치** 기준으로, `container:` 는 워크스페이스 부모 디렉터리 기준으로 해석한다(`absolute:` 는 그대로).
/// 그룹 중첩을 무시하고 전부 부모 기준으로 풀면 `Sub` 그룹 안의 `App.xcodeproj` 를 루트의 독립 `App.xcodeproj` 로
/// 오인해, 독립 프로젝트가 «멤버»로 제외되어 검사에서 빠진다. 위치 종류를 모르는 참조는 건너뛴다(제외하지 않는 쪽이 안전).
/// 워크스페이스데이터를 읽지 못하면 nil — 호출부가 fail-closed(멤버십 불명 = 제외/면제하지 않음)로 판단한다.
/// 🔴 이 결과는 «검사에서 **제외**할 프로젝트»를 정하므로, 해석이 Xcode 와 어긋나면 독립 프로젝트가 검사에서 빠진다
/// (저장소 내용은 신뢰할 수 없는 입력이다). 그래서 **허용 목록**으로 읽는다: Xcode 가 쓰는 형태(XML 선언, Workspace·Group·
/// FileRef 태그, 큰따옴표 속성, 공백)만으로 이뤄진 문서만 해석하고, 그 밖의 것(주석·CDATA·엔티티·작은따옴표·다른 태그·
/// 짝이 맞지 않는 Group)이 하나라도 있으면 nil 을 돌려준다 — 멤버십을 모르는 것으로 보고 아무것도 제외하지 않는다.
/// ponytail: XML 파서를 쓰지 않는다(Linux 는 FoundationXML·libxml2 의존이 생긴다). 손으로 고친 워크스페이스데이터까지
/// 해석해야 하면 그때 파서로 바꾼다 — 지금은 못 읽으면 더 많이 검사할 뿐이다.
public enum XcodeWorkspaceMembers {
    public static func projectLocations(workspacePath: String, io: FileSafetyIO) -> [String]? {
        let dataPath = (workspacePath as NSString).appendingPathComponent("contents.xcworkspacedata")
        guard let xml = io.readIfExists(dataPath),
              let tags = try? NSRegularExpression(
                  pattern: #"<(/?)(Workspace|Group|FileRef)((?:\s+[A-Za-z]+\s*=\s*"[^"<>&]*")*)\s*(/?)>"#),
              let locationPattern = try? NSRegularExpression(pattern: #"location\s*=\s*"([^"]*)""#) else { return nil }
        let parent = (workspacePath as NSString).deletingLastPathComponent
        // 참조 하나를 감싸는 그룹 디렉터리(`base`) 기준으로 푼다. 풀 수 없으면 nil.
        func resolve(_ attributes: String, base: String?) -> String? {
            guard let match = locationPattern.firstMatch(in: attributes, range: NSRange(attributes.startIndex..., in: attributes)),
                  let range = Range(match.range(at: 1), in: attributes),
                  let colon = attributes[range].firstIndex(of: ":") else { return nil }
            let kind = attributes[range][..<colon]
            let path = String(attributes[range][attributes.index(after: colon)...])
            switch kind {
            case "absolute": return path
            case "container": return (parent as NSString).appendingPathComponent(path)
            case "group": return base.map { path.isEmpty ? $0 : ($0 as NSString).appendingPathComponent(path) }
            default: return nil
            }
        }
        // 허용한 태그와 XML 선언을 지우고 남는 것이 공백뿐이어야 한다.
        let whole = NSRange(xml.startIndex..., in: xml)
        var rest = tags.stringByReplacingMatches(in: xml, range: whole, withTemplate: "")
        if let declaration = rest.range(of: #"^\s*<\?xml[^<>]*\?>"#, options: .regularExpression) { rest.removeSubrange(declaration) }
        guard rest.allSatisfy(\.isWhitespace) else { return nil }
        var root = Root.before
        var groups: [String?] = []   // 열린 Group 의 디렉터리(풀지 못한 그룹은 nil — 그 안의 group: 참조도 풀지 않는다).
        var projects: [String] = []
        for match in tags.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)) {
            func text(_ index: Int) -> String { Range(match.range(at: index), in: xml).map { String(xml[$0]) } ?? "" }
            let base = groups.isEmpty ? parent : groups[groups.count - 1]
            // 루트는 Workspace 하나뿐이고, 다른 태그는 전부 그 안에 있어야 한다(루트 밖의 참조를 멤버로 읽지 않는다).
            if text(2) == "Workspace" {
                if text(1).isEmpty, root == .before {
                    root = text(4).isEmpty ? .inside : .after
                } else if !text(1).isEmpty, root == .inside, groups.isEmpty {
                    root = .after
                } else {
                    return nil
                }
                continue
            }
            guard root == .inside else { return nil }
            if !text(1).isEmpty {
                if text(2) == "Group" {
                    guard !groups.isEmpty else { return nil }
                    groups.removeLast()
                }
            } else if text(2) == "Group" {
                if text(4).isEmpty { groups.append(resolve(text(3), base: base)) }
            } else if let location = resolve(text(3), base: base), location.hasSuffix(".xcodeproj") {
                projects.append(location)
            }
        }
        return root == .after ? projects : nil
    }

    private enum Root { case before, inside, after }
}
