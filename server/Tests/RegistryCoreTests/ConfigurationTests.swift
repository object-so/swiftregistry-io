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

    @Test("50자리 정수가 손실 없이 보존된다(Foundation Decimal 38자리 반올림을 우회)")
    func fiftyDigitIntegerRoundTrip() throws {
        let big = String(repeating: "1234567890", count: 5)   // 50자리 — Decimal은 38 유효자리에서 조용히 반올림한다.
        let json = Data("{\"version\":1,\"big\":\(big)}".utf8)
        let config = try RegistriesConfiguration.parse(json)
        let out = String(decoding: try config.serialized(), as: UTF8.self)
        #expect(out.contains(big), "50자리 정수가 verbatim 보존되어야 한다. out=\(out)")
        #expect(try RegistriesConfiguration.parse(config.serialized()) == config, "50자리 수 포함 round-trip 동치")
    }

    @Test("문자열 이스케이프·유니코드·서러게이트 페어 round-trip")
    func stringEscapesAndUnicodeRoundTrip() throws {
        // 따옴표·백슬래시·제어문자(\n \t)·BMP 문자(é)·BMP 외 서러게이트 페어(🚀 = 🚀)·슬래시.
        let json = Data(#"{"version":1,"s":"a\"b\\c\n\té🚀/x"}"#.utf8)
        let config = try RegistriesConfiguration.parse(json)
        #expect(config.root["s"]?.stringValue == "a\"b\\c\n\té🚀/x", "이스케이프·서러게이트 디코딩")
        let reparsed = try RegistriesConfiguration.parse(config.serialized())
        #expect(reparsed == config, "이스케이프 포함 round-trip 동치")
        let out = String(decoding: try config.serialized(), as: UTF8.self)
        #expect(!out.contains("\\/"), "슬래시는 이스케이프하지 않아야 한다(.withoutEscapingSlashes 동작 유지). out=\(out)")
    }

    @Test("malformed JSON을 거부한다(선행 0·미종결 문자열·미이스케이프 제어문자·후행 데이터·불완전 소수)")
    func rejectsMalformedJSON() {
        #expect(throws: (any Error).self) { _ = try JSONValue.parse(Data("{\"v\":01}".utf8)) }    // 선행 0
        #expect(throws: (any Error).self) { _ = try JSONValue.parse(Data("{\"v\":\"x".utf8)) }     // 미종결 문자열
        #expect(throws: (any Error).self) { _ = try JSONValue.parse(Data("{}trailing".utf8)) }     // 후행 데이터
        #expect(throws: (any Error).self) { _ = try JSONValue.parse(Data("{\"v\":1.}".utf8)) }      // 소수점 뒤 자릿수 없음
        // 미이스케이프 제어문자(리터럴 탭 0x09)를 문자열 안에서 거부: {"v":"<tab>"}
        #expect(throws: (any Error).self) { _ = try JSONValue.parse(Data([0x7B, 0x22, 0x76, 0x22, 0x3A, 0x22, 0x09, 0x22, 0x7D])) }
        // 무효 UTF-8 바이트(외톨이 0xFF)를 문자열 안에서 거부(FFFD 무성 치환·비파괴 위반 금지): {"v":"<0xFF>"}
        #expect(throws: (any Error).self) { _ = try JSONValue.parse(Data([0x7B, 0x22, 0x76, 0x22, 0x3A, 0x22, 0xFF, 0x22, 0x7D])) }
    }

    @Test("비결합 서러게이트는 단위별 1:1 U+FFFD로 보존하고 뒤따르는 이스케이프를 삼키지 않는다")
    func unpairedSurrogatesPreserveEachUnit() throws {
        // 상위 서러게이트 2개 연속(둘째가 하위 서러게이트가 아님) → FFFD 2개여야 한다(둘째 \uXXXX의 유효 문자 손실 금지).
        let config = try RegistriesConfiguration.parse(Data(#"{"version":1,"s":"\uD83D\uD83D"}"#.utf8))
        #expect(config.root["s"]?.stringValue == "\u{FFFD}\u{FFFD}", "비결합 상위 서러게이트 2개 → FFFD 2개")
        // round-trip 안정(FFFD의 UTF-8 바이트는 유효).
        #expect(try RegistriesConfiguration.parse(config.serialized()) == config, "FFFD 포함 round-trip 동치")
    }

    @Test("ssh percent-encoded 비밀번호 밀반입과 git:// userinfo를 거부한다")
    func mirrorRejectsEncodedCredentialSmuggling() throws {
        var config = MirrorsConfiguration()
        // ssh://git%3Asecret@host — url.password는 nil이지만 percentEncodedUser에 `%`(인코딩된 `:`)가 있어 거부.
        #expect(throws: ConfigurationError.self) { try config.setMirror(original: "ssh://git%3Asecret@github.com/r.git", mirror: "https://x") }
        // git:// 은 익명 프로토콜 — userinfo 자체를 금지.
        #expect(throws: ConfigurationError.self) { try config.setMirror(original: "git://ghp_token@github.com/r.git", mirror: "https://x") }
        // 평문 ssh 사용자명(git@)은 여전히 허용.
        #expect(throws: Never.self) { try config.setMirror(original: "ssh://git@github.com/apple/swift-nio.git", mirror: "https://mirror/nio.git") }
    }

    @Test("기존 중복 original 항목을 upsert가 하나로 collapse한다")
    func mirrorCollapsesDuplicateOriginals() throws {
        // 이전 도구·수동 편집이 같은 original을 두 번 남긴 mirrors.json.
        var config = try MirrorsConfiguration.parse(Data("""
        {"object":[{"original":"https://github.com/apple/swift-nio.git","mirror":"https://m1/nio"},{"original":"https://github.com/apple/swift-nio.git","mirror":"https://m2/nio"}],"version":1}
        """.utf8))
        #expect(config.mappings.count == 2, "초기엔 중복 2건")
        try config.setMirror(original: "https://github.com/apple/swift-nio.git", mirror: "https://m3/nio")
        #expect(config.mappings.count == 1, "중복이 하나로 collapse되어야 한다")
        #expect(config.mappings.first?.mirror == "https://m3/nio")
    }

    @Test("에러 메시지가 거부된 값의 자격증명(userinfo·query 토큰)을 노출하지 않고 host만 남긴다")
    func errorDescriptionRedactsCredentials() {
        // userinfo password가 description(로그에 찍히는 문자열)에 새지 않고, host만 진단용으로 남아야 한다.
        let urlErr = ConfigurationError.invalidRegistryURL("https://user:s3cr3t@host/path")
        #expect(!urlErr.description.contains("s3cr3t"), "비밀번호 노출 금지: \(urlErr.description)")
        #expect(urlErr.description.contains("host"), "host는 진단용으로 남는다: \(urlErr.description)")
        #expect(!urlErr.description.contains("/path"), "path는 노출하지 않는다: \(urlErr.description)")
        // query 토큰이 새지 않고 host는 남아야 한다.
        let qErr = ConfigurationError.invalidMirror("https://reg.example/swift?token=abc123")
        #expect(!qErr.description.contains("abc123"), "토큰 노출 금지: \(qErr.description)")
        #expect(!qErr.description.contains("token="), "query 제거: \(qErr.description)")
        #expect(qErr.description.contains("reg.example"), "host는 진단용으로 남는다: \(qErr.description)")
        // 자격증명 없는 평문 host는 진단성 유지.
        #expect(ConfigurationError.invalidRegistryURL("http://insecure.example.com").description.contains("insecure.example.com"))
        // 적대적 엣지케이스(휴리스틱 누출 P0들): 비밀번호 속 `@`, `://`없는 단일슬래시, `?`/`#`가 `@` 앞, **query 속 `@`**.
        let leaky = [
            "https://admin:p@sSw0rd@registry.example.com/",   // 비밀번호 속 '@'
            "https:/admin:t0pS3cret@host",                    // '://' 없는 malformed
            "https://user:p0undTok#x@host",                   // '#'가 '@' 앞
            "https://h?access=Qwerty123@cdn",                 // query 토큰 + '@'
            "https://h/p?email=a@b.com&token=ghpLEAK",         // query 속 '@'(마지막 '@'가 '?' 뒤) — 회의론자 Repro A
            "https://h?password=p@sSecret",                   // query 속 '@' — 회의론자 Repro C
        ]
        for input in leaky {
            let d = ConfigurationError.invalidRegistryURL(input).description
            for secret in ["sSw0rd", "t0pS3cret", "p0undTok", "Qwerty123", "ghpLEAK", "sSecret"] {
                #expect(!d.contains(secret), "비밀 '\(secret)' 누출됨(입력 \(input)): \(d)")
            }
        }
        // host의 퍼센트 디코딩이 CRLF 로그 인젝션이 되지 않도록 제어문자를 제거한다(로그 위생).
        let injected = ConfigurationError.invalidRegistryURL("https://h%0d%0aINJECTED-LOG-LINE").description
        #expect(!injected.contains("\r") && !injected.contains("\n"), "host 제어문자(CRLF) 제거: \(injected)")
    }

    @Test("로컬 파일시스템 경로 미러(절대·상대·홈·공백)를 허용하고 제어문자는 거부한다")
    func mirrorAllowsLocalPaths() throws {
        var config = MirrorsConfiguration()
        try config.setMirror(original: "https://github.com/apple/swift-nio.git", mirror: "/tmp/mirror")
        try config.setMirror(original: "https://github.com/apple/swift-log.git", mirror: "../mirrors/log")
        try config.setMirror(original: "https://github.com/apple/swift-metrics.git", mirror: "~/mirrors/metrics")
        try config.setMirror(original: "https://github.com/apple/swift-syntax.git", mirror: "/Volumes/My Mirror/swift-syntax")
        #expect(config.mappings.count == 4)
        #expect(config.mappings.contains { $0.mirror == "/Volumes/My Mirror/swift-syntax" }, "공백 포함 경로 보존")
        // 제어문자(C0 줄바꿈·유니코드 줄바꿈 U+2028·DEL)가 든 경로는 거부.
        #expect(throws: ConfigurationError.self) { try config.setMirror(original: "/tmp/x", mirror: "/tmp/\u{0A}evil") }
        #expect(throws: ConfigurationError.self) { try config.setMirror(original: "/tmp/x", mirror: "/tmp/\u{2028}evil") }
        #expect(throws: ConfigurationError.self) { try config.setMirror(original: "/tmp/x", mirror: "/tmp/\u{7F}evil") }
        // **scheme-relative `//user:pw@host`는 로컬 경로가 아니다** — 로컬 분기로 자격증명 가드를 우회하면 안 된다(P0).
        #expect(throws: ConfigurationError.self) { try config.setMirror(original: "/tmp/x", mirror: "//ghp_token:x@evil.com/r.git") }
        #expect(throws: ConfigurationError.self) { try config.setMirror(original: "/tmp/x", mirror: "//user:pass@evil.com/r?token=x") }
    }

    @Test("선행 UTF-8 BOM이 있어도 파싱한다(BOM 유무 결과 동일)")
    func parsesWithUTF8BOM() throws {
        let bom = Data([0xEF, 0xBB, 0xBF])
        let body = Data(#"{"version":1,"registries":{}}"#.utf8)
        let config = try RegistriesConfiguration.parse(bom + body)
        #expect(config.version == 1)
        #expect(config == (try RegistriesConfiguration.parse(body)), "BOM 유무가 파싱 결과에 영향 없어야")
        #expect(try JSONValue.parse(bom + body) == (try JSONValue.parse(body)), "JSONValue 레벨 동치")
    }

    @Test("merged는 로컬을 사용자-레벨에 덮어쓴다(로컬 우선; 한쪽 nil이면 다른 쪽)")
    func mergesLocalOverUser() throws {
        var user = RegistriesConfiguration()
        try user.setRegistry(scope: "mona", url: "https://user.example.com")   // 사용자-레벨에만 있는 scope
        try user.setRegistry(scope: "acme", url: "https://user.example.com")   // 양쪽에 있는 scope
        var local = RegistriesConfiguration()
        try local.setRegistry(scope: "acme", url: "https://local.example.com")  // 로컬이 acme를 덮어씀

        let merged = RegistriesConfiguration.merged(local, over: user)
        #expect(merged?.registryURL(scope: "mona") == "https://user.example.com", "사용자-레벨 전용 scope 보존")
        #expect(merged?.registryURL(scope: "acme") == "https://local.example.com", "로컬이 우선")
        // 한쪽이 nil이면 다른 쪽 그대로.
        #expect(RegistriesConfiguration.merged(nil, over: user)?.registryURL(scope: "mona") == "https://user.example.com")
        #expect(RegistriesConfiguration.merged(local, over: nil)?.registryURL(scope: "acme") == "https://local.example.com")
        #expect(RegistriesConfiguration.merged(nil, over: nil) == nil)

        // 대소문자만 다른 키(전역 `Acme` vs 로컬 `acme`)도 로컬이 우선해야 한다(case-insensitive dedup) — R5-2.
        let userCased = RegistriesConfiguration(root: ["registries": .object(["Acme": .object(["url": .string("https://user.example.com")])]), "version": .int(1)])
        let localCased = RegistriesConfiguration(root: ["registries": .object(["acme": .object(["url": .string("https://local.example.com")])]), "version": .int(1)])
        let mergedCased = RegistriesConfiguration.merged(localCased, over: userCased)
        #expect(mergedCased?.registryURL(scope: "acme") == "https://local.example.com", "대소문자 무시 조회에서도 로컬 우선")
        #expect(mergedCased?.root["registries"]?.objectValue?.count == 1, "케이스 중복 키가 collapse돼야")
    }
}
