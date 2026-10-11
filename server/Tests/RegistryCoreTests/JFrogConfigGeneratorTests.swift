import Foundation
import Testing
@testable import RegistryCore

/// JFrog 향 SwiftPM 구성 생성기(#80) — 결정적 출력·머지-우선·토큰 미포함을 검증한다.
@Suite("JFrog 구성 생성기")
struct JFrogConfigGeneratorTests {
    static let baseURL = "https://acme.jfrog.io/artifactory/api/swift/swift-virtual"

    func connection(_ reference: JFrogAuthReference = .environmentVariable("JFROG_TOKEN")) throws
        -> JFrogConfigGenerator.Connection {
        try JFrogConfigGenerator.Connection(baseURL: Self.baseURL + "/", authReference: reference)
    }

    func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    @Test("빈 구성에서 기본 scope registries.json을 고정된 형태로 만든다")
    func registriesSnapshotDefaultScope() throws {
        let config = try JFrogConfigGenerator.registries(for: connection())
        #expect(try text(config.serialized()) == """
        {
          "authentication": {
            "acme.jfrog.io": {
              "type": "token"
            }
          },
          "registries": {
            "[default]": {
              "url": "https://acme.jfrog.io/artifactory/api/swift/swift-virtual"
            }
          },
          "version": 1
        }
        """)
    }

    @Test("scope를 주면 scope별로 매핑하고 기본 scope는 건드리지 않는다")
    func registriesScopes() throws {
        let config = try JFrogConfigGenerator.registries(for: connection(), scopes: ["acme", "tools"])
        #expect(config.registryURL(scope: "acme") == Self.baseURL)
        #expect(config.registryURL(scope: "tools") == Self.baseURL)
        #expect(config.registryURL(scope: nil) == nil)
        #expect(config.authenticationType(host: "acme.jfrog.io") == "token")
    }

    @Test("기존 registries.json의 다른 scope·host·미지 키를 보존한다")
    func registriesMergePreservesExisting() throws {
        let existing = try RegistriesConfiguration.parse(Data("""
        {
          "registries": {
            "[default]": { "url": "https://packages.example.com", "futureKey": 1 },
            "acme": { "url": "https://old.example.com", "supportsAvailability": true }
          },
          "authentication": { "packages.example.com": { "type": "token" } },
          "version": 1,
          "unknownTopLevel": true
        }
        """.utf8))
        let merged = try JFrogConfigGenerator.registries(for: connection(), scopes: ["acme"], into: existing)
        #expect(merged.registryURL(scope: nil) == "https://packages.example.com")
        #expect(merged.root["registries"]?["[default]"]?["futureKey"]?.intValue == 1)
        #expect(merged.registryURL(scope: "acme") == Self.baseURL)
        #expect(merged.root["registries"]?["acme"]?["supportsAvailability"] == .bool(true), "항목 미지 키 보존")
        #expect(merged.authenticationType(host: "packages.example.com") == "token")
        #expect(merged.authenticationType(host: "acme.jfrog.io") == "token")
        #expect(merged.root["unknownTopLevel"] == .bool(true))
    }

    @Test("같은 입력은 같은 바이트를 만든다(멱등)")
    func deterministicAndIdempotent() throws {
        let once = try JFrogConfigGenerator.registries(for: connection(), scopes: ["tools", "acme"])
        let twice = try JFrogConfigGenerator.registries(for: connection(), scopes: ["acme", "tools"], into: once)
        #expect(try once.serialized() == twice.serialized())
    }

    @Test("토큰 값은 어떤 출력에도 없고 안내에는 참조 이름만 있다")
    func neverEmitsTokenValue() throws {
        let conn = try connection(.environmentVariable("JFROG_TOKEN"))
        let registries = try text(JFrogConfigGenerator.registries(for: conn).serialized())
        #expect(!registries.contains("JFROG_TOKEN"), "참조 이름조차 커밋 대상 파일에 쓰지 않는다")
        #expect(JFrogConfigGenerator.credentialHint(for: conn).contains("JFROG_TOKEN"))
        #expect(try JFrogConfigGenerator.credentialHint(for: connection(.keychainReference("kc"))).contains("kc"))
        #expect(try JFrogConfigGenerator.credentialHint(for: connection(.serverSecretID("sec-1"))).contains("sec-1"))
    }

    @Test("URL에 포트가 명시되면 인증 키에도 포트가 들어간다(SwiftPM 조회 키와 일치)")
    func authenticationKeyKeepsExplicitPort() throws {
        let url = "https://Acme.jfrog.io:8443/artifactory/api/swift/swift-virtual"
        let connection = try JFrogConfigGenerator.Connection(baseURL: url, authReference: .environmentVariable("T"))
        let config = try JFrogConfigGenerator.registries(for: connection)
        let key = SwiftPMRegistryAuth.authKey(fromRegistry: url)
        #expect(key == "acme.jfrog.io:8443")
        #expect(config.hasAuthentication(host: key))
        #expect(!config.hasAuthentication(host: "acme.jfrog.io"))
    }

    @Test("인증 참조의 이름이 비었거나 공백뿐이면 거부하고, 앞뒤 공백은 정리한다")
    func rejectsEmptyAuthReference() throws {
        for reference in [JFrogAuthReference.environmentVariable(""), .keychainReference("   "),
                          .serverSecretID("\n\t")] {
            #expect(throws: JFrogIntegrationError.emptyAuthReference) {
                _ = try JFrogConfigGenerator.Connection(baseURL: Self.baseURL, authReference: reference)
            }
        }
        let trimmed = try JFrogConfigGenerator.Connection(baseURL: Self.baseURL,
                                                          authReference: .environmentVariable("  JFROG_TOKEN "))
        #expect(trimmed.authReference == .environmentVariable("JFROG_TOKEN"))
    }

    @Test("자격증명이 든 URL·HTTP·사설 호스트는 연결 단계에서 거부한다")
    func rejectsUnsafeBaseURL() {
        for url in ["https://user:pw@acme.jfrog.io/artifactory/api/swift/k",
                    "http://acme.jfrog.io/artifactory/api/swift/k",
                    "https://169.254.169.254/artifactory/api/swift/k",
                    "https://acme.jfrog.io/artifactory/api/swift/k?token=x"] {
            #expect(throws: JFrogIntegrationError.self) {
                _ = try JFrogConfigGenerator.Connection(baseURL: url, authReference: .environmentVariable("T"))
            }
        }
    }

    @Test("빈 구성에서 mirrors.json을 고정된 형태로 만든다")
    func mirrorsSnapshot() throws {
        let config = try JFrogConfigGenerator.mirrors([
            .init(original: "https://github.com/apple/swift-log.git", mirror: "apple.swift-log"),
        ])
        #expect(try text(config.serialized()) == """
        {
          "object": [
            {
              "mirror": "apple.swift-log",
              "original": "https://github.com/apple/swift-log.git"
            }
          ],
          "version": 1
        }
        """)
    }

    @Test("기존 mirrors.json의 다른 매핑을 보존하고 같은 original은 갱신한다")
    func mirrorsMerge() throws {
        let existing = try MirrorsConfiguration.parse(Data("""
        { "object": [
            { "original": "https://github.com/a/keep.git", "mirror": "a.keep" },
            { "original": "https://github.com/apple/swift-log.git", "mirror": "old.mirror", "note": "x" }
          ], "version": 1 }
        """.utf8))
        let merged = try JFrogConfigGenerator.mirrors([
            .init(original: "https://github.com/apple/swift-log.git", mirror: "apple.swift-log"),
        ], into: existing)
        let list = merged.root["object"]?.arrayValue ?? []
        #expect(list.count == 2)
        #expect(list[0]["mirror"]?.stringValue == "a.keep")
        #expect(list[1]["mirror"]?.stringValue == "apple.swift-log")
        #expect(list[1]["note"]?.stringValue == "x", "항목 미지 키 보존")
    }

    @Test("자격증명이 든 미러 엔드포인트는 거부한다")
    func mirrorsRejectCredentials() {
        #expect(throws: ConfigurationError.self) {
            _ = try JFrogConfigGenerator.mirrors([
                .init(original: "https://github.com/a/b.git", mirror: "https://u:p@acme.jfrog.io/x"),
            ])
        }
    }
}
