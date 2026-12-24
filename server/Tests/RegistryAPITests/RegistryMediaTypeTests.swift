import Testing
@testable import RegistryAPI

struct RegistryMediaTypeTests {
    private func accept(_ suffixes: Set<RegistrySuffix>) -> RegistryNegotiation {
        .acceptable(RegistryAccept(suffixes: suffixes))
    }
    private let all = Set(RegistrySuffix.allCases)

    @Test func negotiatesV1Suffixes() {
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+json"]) == accept([.json]))
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+swift"]) == accept([.swift]))
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+zip"]) == accept([.zip]))
    }

    @Test func keepsAllOfferedSuffixesAsCandidates() {
        // 여러 suffix 제시 → 후보로 모두 보존(엔드포인트가 자신의 표현 선택).
        #expect(
            RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+json, application/vnd.swift.registry.v1+swift"])
            == accept([.json, .swift]))
    }

    @Test func bareRegistryDefaultsToJSON() {
        // SE-0292 ABNF: suffix 생략 → JSON 기본(모든 표현 허용 아님). manifest(+swift) 엔드포인트는 415.
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry"]) == accept([.json]))
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1"]) == accept([.json]))
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry+swift"]) == accept([.swift]))
    }

    @Test func concreteResponseMediaTypes() {
        // 각 표현의 실제 응답 Content-Type으로도 협상 가능(archive·manifest 라우트가 406이 아니어야).
        #expect(RegistryNegotiation.negotiate(accept: ["application/json"]) == accept([.json]))
        #expect(RegistryNegotiation.negotiate(accept: ["application/zip"]) == accept([.zip]))
        #expect(RegistryNegotiation.negotiate(accept: ["text/x-swift"]) == accept([.swift]))
    }

    @Test func typeWildcardsCoverMatchingResponseTypes() {
        // `*/*` → 전체. `application/*` → JSON·ZIP(application 응답)만, swift(text/x-swift)는 제외.
        // `text/*` → swift만.
        #expect(RegistryNegotiation.negotiate(accept: ["*/*"]) == accept(all))
        #expect(RegistryNegotiation.negotiate(accept: ["application/*"]) == accept([.json, .zip]))
        #expect(RegistryNegotiation.negotiate(accept: ["text/*"]) == accept([.swift]))
    }

    @Test func unknownSuffixNotAcceptable() {
        // v1+xml: 버전은 OK지만 정의된 표현이 아님 → 406(어떤 표현과도 호환 안 됨).
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+xml"]) == .notAcceptable)
        // 단, 호환 표현이 함께 제시되면 그 표현으로 협상.
        #expect(
            RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+xml, application/vnd.swift.registry.v1+json"])
            == accept([.json]))
    }

    @Test func testUnsupportedVersion() {
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v2+json"]) == .unsupportedVersion(2))
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v10+json"]) == .unsupportedVersion(10))
    }

    @Test func malformedVersion() {
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.vx+json"]) == .malformed)
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v+json"]) == .malformed)
        // 선행 0·음수 등 형식 위반은 415가 아니라 400(malformed).
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v01+json"]) == .malformed)
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v-1+json"]) == .malformed)
    }

    @Test func prefersAcceptableOverProblem() {
        #expect(
            RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v2+json, application/vnd.swift.registry.v1+json"])
            == accept([.json]))
    }

    @Test func qualityZeroNotAcceptable() {
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+json;q=0"]) == .notAcceptable)
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v2+json;q=0"]) == .notAcceptable)
    }

    @Test func wildcardQualityZeroNotAcceptable() {
        #expect(RegistryNegotiation.negotiate(accept: ["*/*;q=0"]) == .notAcceptable)
        #expect(RegistryNegotiation.negotiate(accept: ["application/*;q=0"]) == .notAcceptable)
    }

    @Test func specificExclusionBeatsWildcard() {
        // `application/json;q=0, */*`: 구체적 q=0 배제가 전체 와일드카드보다 우선(RFC 7231 §5.3.2).
        // JSON만 빠지고 나머지(swift·zip)는 `*/*`로 허용.
        #expect(RegistryNegotiation.negotiate(accept: ["application/json, */*;q=0"]) == accept([.json]))
        #expect(RegistryNegotiation.negotiate(accept: ["application/json;q=0, */*"]) == accept([.swift, .zip]))
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registry.v1+json;q=0, */*"]) == accept([.swift, .zip]))
    }

    @Test func typeWildcardExclusionBeatsFullWildcard() {
        // `*/*, application/*;q=0`: 더 구체적인 타입 와일드카드 q=0이 application 응답(JSON·ZIP)을
        // 배제하고, swift(text/x-swift)는 `*/*`로 여전히 허용.
        let result = RegistryNegotiation.negotiate(accept: ["*/*, application/*;q=0"])
        #expect(result == accept([.swift]))
        if case .acceptable(let a) = result {
            #expect(!a.accepts(.json)); #expect(!a.accepts(.zip)); #expect(a.accepts(.swift))
        }
        // 전체 와일드카드 q=0은 구체적 positive에 밀린다.
        #expect(RegistryNegotiation.negotiate(accept: ["*/*;q=0, application/vnd.swift.registry.v1+json"]) == accept([.json]))
    }

    @Test func trulyAbsentAcceptDefaults() {
        // Accept 헤더 부재(토큰 없음)만 기본 v1으로 서빙한다.
        #expect(RegistryNegotiation.negotiate(accept: []) == .absent)
        #expect(RegistryNegotiation.negotiate(accept: [""]) == .absent)
    }

    @Test func incompatibleExplicitAcceptNotAcceptable() {
        // 명시적이지만 어떤 표현과도 호환되지 않는 Accept → 406(기본 서빙 아님).
        #expect(RegistryNegotiation.negotiate(accept: ["text/html"]) == .notAcceptable)
        #expect(RegistryNegotiation.negotiate(accept: ["image/png"]) == .notAcceptable)
        #expect(RegistryNegotiation.negotiate(accept: ["application/vnd.swift.registryfoo"]) == .notAcceptable)
    }

    @Test func caseInsensitive() {
        #expect(RegistryNegotiation.negotiate(accept: ["APPLICATION/VND.SWIFT.REGISTRY.V1+JSON"]) == accept([.json]))
    }

    @Test func registryAcceptHelper() {
        #expect(RegistryAccept.any.accepts(.json))
        #expect(RegistryAccept.any.accepts(.swift))
        #expect(RegistryAccept(suffixes: [.json, .swift]).accepts(.swift))
        #expect(!RegistryAccept(suffixes: [.json]).accepts(.zip))
    }
}
