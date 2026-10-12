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
            guard !path.isEmpty, path.allSatisfy({
                $0.isASCII && ($0.isLetter || $0.isNumber || "/._-".contains($0))
            }) else { throw CISnippetError.invalidInput("서명 파일 경로") }
        }
        guard (certificatePath == nil) == (keyPath == nil),
              !verificationEnabled || certificatePath != nil else {
            throw CISnippetError.invalidInput("서명 검증에는 인증서와 키 경로가 모두 필요합니다")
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

    public init(platform: CIPlatform, authMode: CIAuthMode, registryURL: String,
                scope: String? = nil, tenant: String? = nil, signing: CISigningOptions? = nil) throws {
        // 구성 파일의 URL 정책은 그대로 재사용하고, 텍스트 임베딩에 필요한 문자 집합만 좁힌다.
        let url = try RegistriesConfiguration.validateRegistryURL(registryURL)
        guard registryURL.allSatisfy({
            $0.isASCII && ($0.isLetter || $0.isNumber || ":/._-[]".contains($0))
        }) else { throw CISnippetError.invalidInput("레지스트리 URL의 문자") }
        if let tenant {
            guard IdentifierRules.isValid(tenant, separators: ["-"], maxLength: 63) else {
                throw CISnippetError.invalidInput("조직 slug")
            }
        }
        self.platform = platform
        self.authMode = authMode
        self.registryURL = url
        self.scope = try scope.map { try Scope($0) }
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
    public let caveats: [String]
}

public enum CISnippetError: Error, Equatable, Sendable, CustomStringConvertible {
    case invalidInput(String)
    case notSupportedYet(CIPlatform)

    public var description: String {
        switch self {
        case .invalidInput(let field):
            return "CI 스니펫 입력이 유효하지 않습니다: \(field)."
        case .notSupportedYet(let platform):
            return "\(platform.rawValue) CI 스니펫은 아직 지원하지 않습니다(#93)."
        }
    }
}
