import Foundation

/// 대상 경로의 프로젝트 종류(#57). doctor/setup이 설정을 어디에 적용할지 결정하는 데 쓴다.
public enum ProjectKind: Equatable, Sendable {
    /// 루트에 `Package.swift`가 있는 SwiftPM 패키지.
    case swiftPackage
    /// `*.xcworkspace`가 있는 Xcode workspace(내부에 여러 project를 포함할 수 있다).
    case xcodeWorkspace
    /// workspace 없이 `*.xcodeproj`만 있는 프로젝트.
    case xcodeProjectOnly
    /// 셋 중 어느 것도 발견되지 않음(빈 디렉터리 등).
    case unknown
}

/// 탐지 결과: 종류 + 설정 적용의 기준이 되는 정규화 경로. doctor/setup이 소비한다.
public struct ProjectDetection: Equatable, Sendable {
    public let kind: ProjectKind
    /// 종류를 결정한 주요 경로(`<root>/Package.swift`·`<root>/App.xcworkspace`·`<root>/App.xcodeproj`).
    /// `unknown`이면 nil.
    public let primaryPath: String?
    /// 탐지 기준 디렉터리(설정 파일·하위 탐색의 기준). 입력이 파일/번들을 직접 가리켜도 그 부모 디렉터리로 정규화된다.
    public let root: String

    public init(kind: ProjectKind, primaryPath: String?, root: String) {
        self.kind = kind
        self.primaryPath = primaryPath
        self.root = root
    }
}

/// 경로 자체가 잘못되어 탐지를 시작할 수 없는 경우의 구조화된 진단(doctor가 사용자에게 설명한다).
public enum ProjectDetectionError: Error, Equatable, CustomStringConvertible {
    /// 경로가 존재하지 않는다.
    case pathNotFound(String)
    /// 경로가 디렉터리도, 인식 가능한 프로젝트 산출물(Package.swift·*.xcworkspace·*.xcodeproj)도 아닌 일반 파일이다.
    case notAProject(String)

    public var description: String {
        switch self {
        case .pathNotFound(let path):
            return "경로가 존재하지 않습니다: '\(path)'."
        case .notAProject(let path):
            return "디렉터리도, 프로젝트 산출물(Package.swift·*.xcworkspace·*.xcodeproj)도 아닙니다: '\(path)'."
        }
    }
}

/// 파일시스템 접근을 주입 가능하게 추상화한다 — 탐지 로직을 실제 FS 없이 단위 테스트할 수 있도록(#57).
public protocol ProjectFileSystem: Sendable {
    /// 경로가 디렉터리(또는 `.xcworkspace`/`.xcodeproj` 같은 디렉터리 번들)인가.
    func isDirectory(_ path: String) -> Bool
    /// 경로가 일반 파일(디렉터리 아님)로 존재하는가.
    func isFile(_ path: String) -> Bool
    /// 디렉터리의 바로 아래 항목 이름 목록(순서 무관; 없으면 빈 배열).
    func entries(of directory: String) -> [String]
}

/// `FileManager` 기반 실제 파일시스템(`.xcworkspace`/`.xcodeproj`는 디렉터리 번들이라 `isDirectory`가 참).
/// 주입 seam은 ``ProjectFileSystem`` 프로토콜이므로 여기서는 `FileManager.default`만 쓴다(Sendable 유지를
/// 위해 non-Sendable한 `FileManager`를 저장하지 않는다).
public struct FileManagerProjectFileSystem: ProjectFileSystem {
    public init() {}

    public func isDirectory(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }
    public func isFile(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
    }
    public func entries(of directory: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
    }
}

/// 대상 경로의 프로젝트 종류를 탐지하는 순수 로직(#57). 파일 I/O는 ``ProjectFileSystem``으로 위임받는다.
public enum ProjectDetector {
    /// 경로(디렉터리 또는 프로젝트 산출물 파일/번들)를 탐지한다. 경로 자체가 잘못되면 ``ProjectDetectionError``를 throw.
    ///
    /// 우선순위(같은 디렉터리에 여럿 있을 때): `Package.swift`(swiftPackage) → `*.xcworkspace`(xcodeWorkspace)
    /// → `*.xcodeproj`(xcodeProjectOnly). SwiftPM 패키지는 registries.json으로 설정하므로 `Package.swift`를
    /// 가장 먼저 본다. workspace는 포함 project보다 우선하므로(workspace가 있으면 xcodeProjectOnly가 아니다)
    /// `*.xcworkspace`를 `*.xcodeproj`보다 먼저 본다.
    public static func detect(at path: String, fileSystem: ProjectFileSystem) throws -> ProjectDetection {
        let name = (path as NSString).lastPathComponent

        // 경로가 프로젝트 산출물을 직접 가리키는 경우(파일/번들). 그 부모를 root로 정규화한다.
        if name == "Package.swift", fileSystem.isFile(path) {
            return ProjectDetection(kind: .swiftPackage, primaryPath: path, root: Self.parent(of: path))
        }
        if name.hasSuffix(".xcworkspace"), fileSystem.isDirectory(path) {
            return ProjectDetection(kind: .xcodeWorkspace, primaryPath: path, root: Self.parent(of: path))
        }
        if name.hasSuffix(".xcodeproj"), fileSystem.isDirectory(path) {
            return ProjectDetection(kind: .xcodeProjectOnly, primaryPath: path, root: Self.parent(of: path))
        }

        // 디렉터리면 내용으로 탐지한다.
        guard fileSystem.isDirectory(path) else {
            throw fileSystem.isFile(path) ? ProjectDetectionError.notAProject(path)
                                          : ProjectDetectionError.pathNotFound(path)
        }
        // 결정적 선택: 같은 종류가 여럿이면 정렬상 첫 번째를 주요 경로로 삼는다. 산출물은 **실제 타입**까지
        // 확인한다 — `Package.swift`는 일반 파일이어야 하고(디렉터리/깨진 이름 방지), `.xcworkspace`/`.xcodeproj`는
        // 디렉터리 번들이어야 한다(같은 이름의 stale 일반 파일을 프로젝트로 오인하지 않도록).
        let entries = fileSystem.entries(of: path).sorted()
        if fileSystem.isFile(Self.join(path, "Package.swift")) {
            return ProjectDetection(kind: .swiftPackage, primaryPath: Self.join(path, "Package.swift"), root: path)
        }
        if let workspace = entries.first(where: { $0.hasSuffix(".xcworkspace") && fileSystem.isDirectory(Self.join(path, $0)) }) {
            return ProjectDetection(kind: .xcodeWorkspace, primaryPath: Self.join(path, workspace), root: path)
        }
        if let project = entries.first(where: { $0.hasSuffix(".xcodeproj") && fileSystem.isDirectory(Self.join(path, $0)) }) {
            return ProjectDetection(kind: .xcodeProjectOnly, primaryPath: Self.join(path, project), root: path)
        }
        return ProjectDetection(kind: .unknown, primaryPath: nil, root: path)
    }

    /// `setup xcode` 전용: 경로(또는 그 디렉터리 내)에서 **Xcode 산출물**(`.xcworkspace` 우선, 없으면 `.xcodeproj`)을
    /// 찾는다. ``detect(at:fileSystem:)``의 `Package.swift` 우선순위를 무시하므로, app+package가 공존하는 mixed root에서도
    /// Xcode 산출물을 잡는다(사용자가 번들 경로를 직접 지정하지 않아도 됨). 못 찾으면 nil.
    /// **설정 대상 하나를 고르는 선택용**이다 — 검증 누락이 문제되는 곳(mirror check 등)은
    /// ``findXcodeArtifacts(at:fileSystem:)``의 전수 열거를 쓴다.
    public static func findXcodeArtifact(at path: String, fileSystem: ProjectFileSystem) -> ProjectDetection? {
        findXcodeArtifacts(at: path, fileSystem: fileSystem).first
    }

    /// 검증용 **전수 열거**: 경로 자체가 산출물이면 그것 하나, 디렉터리면 그 안의 **모든** Xcode 산출물을
    /// 워크스페이스(정렬)→프로젝트(정렬) 순으로 반환한다 — 첫 원소는 ``findXcodeArtifact(at:fileSystem:)``의
    /// 선택(워크스페이스 우선)과 동일하다. 첫 매치 하나만 보면 mixed root의 두 번째 산출물 의존성 그래프가
    /// 검사에서 빠져 no-GitHub 게이트가 우회된다(#76 리뷰 R3-2).
    public static func findXcodeArtifacts(at path: String, fileSystem: ProjectFileSystem) -> [ProjectDetection] {
        let name = (path as NSString).lastPathComponent
        if name.hasSuffix(".xcworkspace"), fileSystem.isDirectory(path) {
            return [ProjectDetection(kind: .xcodeWorkspace, primaryPath: path, root: parent(of: path))]
        }
        if name.hasSuffix(".xcodeproj"), fileSystem.isDirectory(path) {
            return [ProjectDetection(kind: .xcodeProjectOnly, primaryPath: path, root: parent(of: path))]
        }
        guard fileSystem.isDirectory(path) else { return [] }
        let entries = fileSystem.entries(of: path).sorted()
        let workspaces = entries.filter { $0.hasSuffix(".xcworkspace") && fileSystem.isDirectory(join(path, $0)) }
            .map { ProjectDetection(kind: .xcodeWorkspace, primaryPath: join(path, $0), root: path) }
        let projects = entries.filter { $0.hasSuffix(".xcodeproj") && fileSystem.isDirectory(join(path, $0)) }
            .map { ProjectDetection(kind: .xcodeProjectOnly, primaryPath: join(path, $0), root: path) }
        return workspaces + projects
    }

    private static func parent(of path: String) -> String {
        // bare 산출물(`Package.swift`·`App.xcworkspace`처럼 cwd의 이름만)의 부모는 빈 문자열이 된다 — root는
        // setup/doctor가 쓰는 디렉터리이므로 빈 값 대신 현재 디렉터리(`.`)로 정규화한다.
        let parent = (path as NSString).deletingLastPathComponent
        return parent.isEmpty ? "." : parent
    }
    private static func join(_ directory: String, _ component: String) -> String {
        (directory as NSString).appendingPathComponent(component)
    }
}
