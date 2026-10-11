import Foundation

/// JFrog 연결(#79)을 입력받아 SwiftPM `registries.json`·`mirrors.json`을 만드는 생성기(#80).
///
/// **머지-우선**: 기존 구성을 `into`로 받으면 다른 scope·host·매핑과 미지 키를 보존하고 JFrog 항목만
/// upsert한다. 디스크는 건드리지 않는다 — 백업·쓰기 여부는 호출자(CLI)가 ``FileSafety``로 결정한다.
/// **토큰은 출력에 없다**: 구성 모델에 자격증명 필드가 없고, 인증은 "이 host는 토큰 인증"이라는 선언과
/// ``credentialHint(for:)``의 안내 문구로만 표현한다. 직렬화는 정렬 키라 결정적이다.
public enum JFrogConfigGenerator {
    /// 생성기 입력. ``JFrogIntegration``에서 만들거나(서버), 값으로 직접 만든다(CLI·테스트).
    public struct Connection: Sendable, Equatable {
        /// JFrog Swift 저장소 base URL(예: `https://acme.jfrog.io/artifactory/api/swift/swift-virtual`).
        public let baseURL: String
        public let authReference: JFrogAuthReference

        /// - Throws: base URL이 연결 모델의 정책(HTTPS·자격증명 금지·사설 호스트 거부)을 어기거나 인증 참조의
        ///   이름이 비어 있으면 ``JFrogIntegrationError``.
        public init(baseURL: String, authReference: JFrogAuthReference) throws {
            let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            try JFrogIntegration.validateBaseURL(trimmed)
            self.baseURL = JFrogIntegration.normalizeBaseURL(trimmed)
            self.authReference = try Self.normalized(authReference)
        }

        /// 저장 경로(``JFrogIntegration``의 init)와 같은 불변식을 직접 생성 경로에도 적용한다: 이름을 trim하고,
        /// 비어 있으면 거부한다. 그러지 않으면 찾을 수 없는 자격증명을 가리키는 연결이 만들어지고
        /// ``JFrogConfigGenerator/credentialHint(for:)``가 이름 없는 안내를 낸다.
        private static func normalized(_ reference: JFrogAuthReference) throws -> JFrogAuthReference {
            func name(_ raw: String) throws -> String {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                try JFrogIntegration.validateAuthReferenceValue(trimmed)
                return trimmed
            }
            switch reference {
            case .environmentVariable(let raw): return .environmentVariable(try name(raw))
            case .keychainReference(let raw): return .keychainReference(try name(raw))
            case .serverSecretID(let raw): return .serverSecretID(try name(raw))
            }
        }

        /// 저장된 연결에서 만든다. 인증 참조 종류를 해석할 수 없으면 ``JFrogIntegrationError/emptyAuthReference``.
        public init(_ integration: JFrogIntegration) throws {
            guard let reference = integration.authReference else { throw JFrogIntegrationError.emptyAuthReference }
            try self.init(baseURL: integration.baseURL, authReference: reference)
        }
    }

    /// 원격 저장소(`original`) → JFrog 쪽 미러(`mirror`, URL 또는 패키지 식별자) 매핑 한 건.
    public struct Mirror: Sendable, Equatable {
        public let original: String
        public let mirror: String

        public init(original: String, mirror: String) {
            self.original = original
            self.mirror = mirror
        }
    }

    /// `registries.json`: `scopes`(비면 기본 scope)를 JFrog 저장소로 지정하고 그 host를 토큰 인증으로 선언한다.
    public static func registries(
        for connection: Connection,
        scopes: [String] = [],
        into existing: RegistriesConfiguration = RegistriesConfiguration()
    ) throws -> RegistriesConfiguration {
        var config = existing
        if scopes.isEmpty {
            try config.setRegistry(scope: nil, url: connection.baseURL)
        } else {
            for scope in scopes { try config.setRegistry(scope: scope, url: connection.baseURL) }
        }
        // 인증 키는 SwiftPM이 조회하는 키(소문자 host + URL에 명시된 포트)와 같아야 한다. host만 쓰면
        // `https://acme.jfrog.io:8443/...`의 토큰 선언이 `acme.jfrog.io` 아래에 적혀 조회되지 않는다.
        let authKey = SwiftPMRegistryAuth.authKey(fromRegistry: connection.baseURL)
        guard !authKey.isEmpty else { throw ConfigurationError.invalidRegistryURL(connection.baseURL) }
        try config.setAuthentication(host: authKey)
        return config
    }

    /// `mirrors.json`: 매핑을 upsert한다. 같은 `original`이 입력에 두 번 나오면 뒤의 것이 이긴다.
    public static func mirrors(
        _ mappings: [Mirror],
        into existing: MirrorsConfiguration = MirrorsConfiguration()
    ) throws -> MirrorsConfiguration {
        var config = existing
        for mapping in mappings { try config.setMirror(original: mapping.original, mirror: mapping.mirror) }
        return config
    }

    /// 토큰을 어디에 두는지 알려 주는 안내 문구(토큰 값은 담지 않는다 — 참조의 이름만).
    public static func credentialHint(for connection: Connection) -> String {
        switch connection.authReference {
        case .environmentVariable(let name):
            return "토큰은 환경변수 \(name)에 두고 `swift package-registry login`에 전달하세요."
        case .keychainReference(let name):
            return "토큰은 keychain 항목 \(name)에 두세요."
        case .serverSecretID(let id):
            return "토큰은 서버 시크릿 \(id)로 관리됩니다(클라이언트 설정에 넣지 않습니다)."
        }
    }
}
