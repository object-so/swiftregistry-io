import Foundation

public enum CIPlatform: String, CaseIterable, Codable, Sendable {
    case gitHubActions, ghes, jenkins, gitLabCI, bitrise, fastlane, xcodeCloud
}

public enum CIAuthMode: String, Codable, Sendable {
    case registryToken, netrcData
}

/// 비밀 값은 받지 않는다. 경로는 러너에 별도로 준비한 서명 파일을 가리킨다.
public struct CISigningOptions: Equatable, Sendable {
    public let certificatePath: String?
    public let keyPath: String?
    public let verificationEnabled: Bool

    public init(certificatePath: String? = nil, keyPath: String? = nil,
                verificationEnabled: Bool = false) throws {
        for path in [certificatePath, keyPath].compactMap({ $0 }) {
            guard CISnippetInput.isSafePath(path) else { throw CISnippetError.invalidInput(.signingPath, "서명 파일 경로") }
        }
        // 인증서와 키는 게시용 한 쌍이다. 내려받은 패키지의 서명 검증은 이 파일을 쓰지 않으므로 따로 켤 수 있다.
        guard (certificatePath == nil) == (keyPath == nil) else {
            throw CISnippetError.invalidInput(.signingPair, "서명 인증서와 키 경로는 함께 지정해야 합니다")
        }
        self.certificatePath = certificatePath
        self.keyPath = keyPath
        self.verificationEnabled = verificationEnabled
    }
}

/// 검증된 불변 입력. 플랫폼과 인증 방식은 필수이며 비밀 값을 담을 필드는 없다.
public struct CISnippetInput: Equatable, Sendable {
    public let platform: CIPlatform
    public let authMode: CIAuthMode
    public let signing: CISigningOptions
    public let registryURL: String
    public let scope: Scope?
    public let tenant: String?
    /// 저장소 루트를 기준으로 한 Swift 패키지의 위치. nil 이면 루트다.
    public let packagePath: String?
    /// 저장소 루트를 기준으로 한 Xcode 프로젝트·워크스페이스의 디렉터리. Xcode Cloud 만 쓴다 — `ci_scripts` 는 그 옆에
    /// 있어야 하고, 패키지의 위치와 다를 수 있다. nil 이면 저장소 루트다(``packagePath`` 로 대신하지 않는다).
    public let xcodeProjectPath: String?

    /// 생성물의 YAML·셸에 들어갈 경로의 허용 목록. 구조 문자와 옵션처럼 읽히는 선행 `-` 를 받지 않는다.
    static func isSafePath(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("-") && path.allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || "/._-".contains($0))
        }
    }

    public init(platform: CIPlatform, authMode: CIAuthMode, registryURL: String,
                scope: String? = nil, tenant: String? = nil, packagePath: String? = nil,
                xcodeProjectPath: String? = nil, signing: CISigningOptions? = nil) throws {
        for (path, field, label) in [(packagePath, CISnippetError.Field.packagePath, "패키지 경로"),
                                     (xcodeProjectPath, .xcodeProjectPath, "Xcode 프로젝트 경로")] {
            guard let path else { continue }
            // 체크아웃 밖을 가리킬 수 없게 상대 경로만 받는다.
            guard Self.isSafePath(path), !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else {
                throw CISnippetError.invalidInput(field, label)
            }
        }
        self.packagePath = packagePath
        self.xcodeProjectPath = xcodeProjectPath
        // 구성 파일의 URL 정책은 그대로 재사용하고, 텍스트 임베딩에 필요한 문자 집합만 좁힌다.
        let url: String
        do { url = try RegistriesConfiguration.validateRegistryURL(registryURL) }
        catch { throw CISnippetError.invalidInput(.registryURL, "레지스트리 URL") }
        guard registryURL.allSatisfy({
            $0.isASCII && ($0.isLetter || $0.isNumber || ":/._-[]".contains($0))
        }) else { throw CISnippetError.invalidInput(.registryURL, "레지스트리 URL의 문자") }
        if let tenant {
            guard IdentifierRules.isValid(tenant, separators: ["-"], maxLength: 63) else {
                throw CISnippetError.invalidInput(.tenant, "조직 slug")
            }
        }
        self.platform = platform
        self.authMode = authMode
        self.registryURL = url
        do { self.scope = try scope.map { try Scope($0) } }
        catch { throw CISnippetError.invalidInput(.scope, "스코프") }
        self.tenant = tenant?.lowercased()
        self.signing = try signing ?? CISigningOptions()
    }
}

public struct CISnippet: Equatable, Sendable {
    public enum Format: String, Codable, Sendable {
        case yaml, groovy, sh, ruby
    }

    public let fileName: String
    public let format: Format
    public let body: String
    public let caveats: [CISnippetCaveat]
}

/// 생성물과 함께 읽어야 하는 주의 사항. `code` 는 바뀌지 않는 식별자다 — 화면은 이것으로 자기 로케일의 문구를 고르고,
/// `message` 는 번역이 없을 때 쓰는 한국어 원문이다. `parameters` 는 번역문의 `{이름}` 자리에 넣을 값이다.
public struct CISnippetCaveat: Equatable, Sendable {
    public let code: String
    public let message: String
    public let parameters: [String: String]

    init(_ code: String, _ message: String, _ parameters: [String: String] = [:]) {
        self.code = code
        self.message = message
        self.parameters = parameters
    }
}

public enum CISnippetError: Error, Equatable, Sendable, CustomStringConvertible {
    /// 틀린 입력을 가리키는 바뀌지 않는 식별자. 화면이 자기 로케일의 문구를 고르는 데 쓴다.
    public enum Field: String, CaseIterable, Sendable {
        case registryURL, scope, tenant, packagePath, xcodeProjectPath, signingPath, signingPair, xcodeSigningEntity
        /// 위에 해당하지 않는 입력 오류.
        case input
    }

    case invalidInput(Field, String)

    public var field: Field {
        switch self { case .invalidInput(let field, _): field }
    }

    public var description: String {
        switch self {
        case .invalidInput(_, let label):
            return "CI 스니펫 입력이 유효하지 않습니다: \(label)."
        }
    }
}
