import Foundation
import Testing
@testable import RegistryCore

/// SwiftPM 구성 모델(#56) — `registries.json`·`mirrors.json`의 비파괴 round-trip·검증·upsert를 검증한다.
@Suite("SwiftPM 구성 모델")
struct ConfigurationTests {
    @Test("registries.json round-trip이 미지 키를 보존한다")
    func registriesRoundTripPreservesUnknownKeys() throws {
        let json = Data("""
        {
          "registries": {
            "[default]": { "url": "https://packages.example.com", "supportsAvailability": false, "futureKey": 42 }
          },
          "authentication": { "packages.example.com": { "type": "token" } },
          "version": 1,
          "unknownTopLevel": ["x", true, null]
        }
        """.utf8)
        let config = try RegistriesConfiguration.parse(json)
        let reparsed = try RegistriesConfiguration.parse(config.serialized())
        #expect(reparsed == config, "디코딩→인코딩→디코딩 round-trip 동치")
        #expect(reparsed.root["unknownTopLevel"] != nil, "미지 최상위 키 보존")
        #expect(reparsed.root["registries"]?["[default]"]?["futureKey"]?.intValue == 42, "항목 내 미지 키 보존")
        #expect(reparsed.root["authentication"]?["packages.example.com"]?["type"]?.stringValue == "token")
        #expect(config.registryURL(scope: nil) == "https://packages.example.com")
    }

    @Test("setRegistry는 url을 갱신하고 다른 scope·항목 미지 키를 보존한다")
    func setRegistryPreservesOthers() throws {
        var config = RegistriesConfiguration()
        try config.setRegistry(scope: nil, url: "https://reg.example.com")
        try config.setRegistry(scope: "Acme", url: "https://acme.example.com/swift")
        #expect(config.registryURL(scope: nil) == "https://reg.example.com")
        #expect(config.registryURL(scope: "acme") == "https://acme.example.com/swift", "scope 조회는 대소문자 무시")
        #expect(config.root["registries"]?.objectValue?.keys.contains("Acme") == true, "scope 키는 원래 표기 보존")

        // 기존 항목의 미지 키(supportsAvailability)를 보존하며 url만 갱신.
        var seeded = try RegistriesConfiguration.parse(Data("""
        {"registries":{"[default]":{"url":"https://old","supportsAvailability":true}},"version":1}
        """.utf8))
        try seeded.setRegistry(scope: nil, url: "https://new.example.com")
        #expect(seeded.registryURL(scope: nil) == "https://new.example.com")
        #expect(seeded.root["registries"]?["[default]"]?["supportsAvailability"] == .bool(true), "미지 키 보존")
    }

    @Test("잘못된 레지스트리 URL/scope는 검증 오류로 거부된다")
    func rejectsInvalidURLAndScope() {
        var config = RegistriesConfiguration()
        #expect(throws: ConfigurationError.self) { try config.setRegistry(scope: nil, url: "http://insecure.example.com") }
        #expect(throws: ConfigurationError.self) { try config.setRegistry(scope: nil, url: "https://user:pw@host") }
        #expect(throws: ConfigurationError.self) { try config.setRegistry(scope: nil, url: "not a url") }
        #expect(throws: ConfigurationError.self) { try config.setRegistry(scope: nil, url: "") }
        #expect(throws: ConfigurationError.self) { try config.setRegistry(scope: "Bad Scope!", url: "https://ok.example.com") }
        // query/fragment(토큰 벡터) 거부.
        #expect(throws: ConfigurationError.self) { try config.setRegistry(scope: nil, url: "https://reg.example.com/swift?token=x") }
        #expect(throws: ConfigurationError.self) { try config.setRegistry(scope: nil, url: "https://reg.example.com/p#frag") }
        // path가 있는 base URL은 허용(Artifactory 등 실제 레지스트리는 경로 포함).
        #expect(throws: Never.self) { try config.setRegistry(scope: nil, url: "https://reg.example.com/artifactory/api/swift/") }
    }

    @Test("setRegistry는 자격증명 키를 만들지 않는다(url만)")
    func setRegistryDoesNotInjectCredentials() throws {
        var config = RegistriesConfiguration()
        try config.setRegistry(scope: nil, url: "https://reg.example.com")
        let text = String(decoding: try config.serialized(), as: UTF8.self).lowercased()
        #expect(!text.contains("token"))
        #expect(!text.contains("password"))
        #expect(!text.contains("secret"))
    }

    @Test("removeRegistry는 대상 scope만 제거하고 나머지를 보존한다")
    func removeRegistryPreservesOthers() throws {
        var config = RegistriesConfiguration()
        try config.setRegistry(scope: nil, url: "https://reg.example.com")
        try config.setRegistry(scope: "acme", url: "https://acme.example.com")
        config.removeRegistry(scope: "acme")
        #expect(config.registryURL(scope: "acme") == nil)
        #expect(config.registryURL(scope: nil) == "https://reg.example.com")
    }

    @Test("mirrors.json round-trip + original 기준 upsert + 검증")
    func mirrorsRoundTripUpsertAndValidation() throws {
        var config = MirrorsConfiguration()
        try config.setMirror(original: "https://github.com/apple/swift-nio.git", mirror: "https://mirror.internal/nio.git")
        // 같은 original → upsert(중복 없이 mirror만 갱신).
        try config.setMirror(original: "https://github.com/apple/swift-nio.git", mirror: "https://mirror2.internal/nio.git")
        #expect(config.mappings.count == 1)
        #expect(config.mappings.first?.mirror == "https://mirror2.internal/nio.git")
        // scp 형태 original도 허용.
        try config.setMirror(original: "git@github.com:apple/swift-log.git", mirror: "https://mirror.internal/log.git")
        #expect(config.mappings.count == 2)
        // 식별자(identity) 매핑도 허용(SwiftPM set-mirror는 url 또는 identity).
        try config.setMirror(original: "apple.swift-metrics", mirror: "internal.swift-metrics")
        #expect(config.mappings.count == 3)

        let reparsed = try MirrorsConfiguration.parse(config.serialized())
        #expect(reparsed == config, "mirrors round-trip 동치")

        // 빈/공백·자격증명(userinfo)·query/fragment 엔드포인트 거부(커밋 파일로 토큰 유입 방지).
        #expect(throws: ConfigurationError.self) { try config.setMirror(original: "", mirror: "https://x") }
        #expect(throws: ConfigurationError.self) { try config.setMirror(original: "has space", mirror: "https://x") }
        #expect(throws: ConfigurationError.self) { try config.setMirror(original: "https://token@mirror.example/r.git", mirror: "https://x") }
        #expect(throws: ConfigurationError.self) { try config.setMirror(original: "https://mirror.example/r.git?access_token=t", mirror: "https://x") }

        config.removeMirror(original: "https://github.com/apple/swift-nio.git")
        #expect(config.mappings.count == 2)
    }

    @Test("기존 mixed-case scope 키를 보존하며 갱신한다(중복 키 없음)")
    func preservesMixedCaseScopeKey() throws {
        // SwiftPM이 `--scope Acme`로 쓴 mixed-case 키.
        var config = try RegistriesConfiguration.parse(Data("""
        {"registries":{"Acme":{"url":"https://old.example.com"}},"version":1}
        """.utf8))
        #expect(config.registryURL(scope: "Acme") == "https://old.example.com")
        #expect(config.registryURL(scope: "acme") == "https://old.example.com", "대소문자 무시 조회")
        // 소문자로 갱신해도 기존 'Acme' 키를 갱신(중복 'acme' 생성 안 함).
        try config.setRegistry(scope: "acme", url: "https://new.example.com")
        #expect(config.root["registries"]?.objectValue?.keys.sorted() == ["Acme"], "원래 키만 — 중복 없음")
        #expect(config.registryURL(scope: "Acme") == "https://new.example.com")
    }

    @Test("안전한 mirror URL 형식(ssh git@, file://)은 허용하고 비밀번호·http 토큰 userinfo는 거부한다")
    func mirrorAllowsSafeURLFormsRejectsSecrets() throws {
        var config = MirrorsConfiguration()
        try config.setMirror(original: "ssh://git@github.com/apple/swift-nio.git", mirror: "https://mirror/nio.git")
        try config.setMirror(original: "https://github.com/apple/swift-log.git", mirror: "file:///Users/me/mirrors/log")
        #expect(config.mappings.count == 2)
        // 비밀번호 userinfo(어떤 scheme도) + http(s) 토큰 userinfo 거부.
        #expect(throws: ConfigurationError.self) { try config.setMirror(original: "ssh://git:secret@host/r", mirror: "https://x") }
        #expect(throws: ConfigurationError.self) { try config.setMirror(original: "https://ghp_token@host/r", mirror: "https://x") }
    }

    @Test("케이스 변형 scope 중복(Acme+acme)을 upsert가 하나로 collapse한다")
    func collapsesCaseVariantScopeDuplicates() throws {
        var config = try RegistriesConfiguration.parse(Data("""
        {"registries":{"Acme":{"url":"https://a"},"acme":{"url":"https://b"}},"version":1}
        """.utf8))
        try config.setRegistry(scope: "ACME", url: "https://new.example.com")
        let keys = config.root["registries"]?.objectValue?.keys.sorted() ?? []
        #expect(keys == ["Acme"], "케이스 중복이 하나로 collapse되어야 한다: \(keys)")
        #expect(config.registryURL(scope: "acme") == "https://new.example.com")
    }

    @Test("큰 정수·소수 미지 필드의 round-trip이 손실 없이 보존된다")
    func largeNumbersRoundTripWithoutLoss() throws {
        // 9223372036854775808 = Int64.max+1 (Int 범위 초과) — Double로 디코딩하면 9.2e+18로 손상된다.
        let json = Data("""
        {"version":1,"big":9223372036854775808,"frac":1.5,"neg":-42}
        """.utf8)
        let config = try RegistriesConfiguration.parse(json)
        let out = String(decoding: try config.serialized(), as: UTF8.self)
        #expect(out.contains("9223372036854775808"), "큰 정수가 지수/반올림으로 손상되지 않아야 한다. out=\(out)")
        #expect(!out.lowercased().contains("e+"), "지수 표기 금지. out=\(out)")
        let reparsed = try RegistriesConfiguration.parse(config.serialized())
        #expect(reparsed == config, "큰 수 포함 round-trip 동치")
    }

    @Test("최상위가 객체가 아니면 파싱을 거부한다")
    func rejectsNonObjectRoot() {
        #expect(throws: ConfigurationError.self) { _ = try RegistriesConfiguration.parse(Data("[1,2,3]".utf8)) }
        #expect(throws: ConfigurationError.self) { _ = try MirrorsConfiguration.parse(Data("\"x\"".utf8)) }
    }
}
