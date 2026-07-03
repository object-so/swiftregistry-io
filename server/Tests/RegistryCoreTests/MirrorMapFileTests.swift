import Foundation
import Testing
@testable import RegistryCore

/// (#76) 미러 매핑 파일 파서 — CLI `--mirror-map` 주입 소스. 파싱된 MirrorMap이 evaluate에서 해소되는지 검증한다.
@Suite("mirror-map 파일 파서(#76)")
struct MirrorMapFileTests {
    @Test("mappings를 파싱해 MirrorMap을 만들고 URL을 scope/name으로 해소한다")
    func parsesAndResolves() throws {
        let json = #"""
        {"mappings":[
          {"repositoryURL":"https://github.com/apple/swift-nio","scope":"apple","name":"swift-nio"},
          {"repositoryURL":"https://github.com/vapor/vapor","scope":"vapor","name":"vapor","priority":1,"isActive":true}
        ]}
        """#
        let map = try MirrorMapFile.parse(Data(json.utf8))
        let nio = try RepositoryURL("https://github.com/apple/swift-nio")
        let mapping = map.mapping(for: nio)
        #expect(mapping?.scope == (try Scope("apple")))
        #expect(mapping?.name == (try PackageName("swift-nio")))
        // evaluate 통합: 매핑된 건 resolved.
        let diagnoses = MirrorDiagnostics.evaluate(dependencies: [nio], map: map)
        #expect(diagnoses.first?.status == .resolved)
    }

    @Test("isActive=false 매핑은 해소에 쓰이지 않는다")
    func inactiveNotResolved() throws {
        let json = #"""
        {"mappings":[{"repositoryURL":"https://github.com/apple/swift-nio","scope":"apple","name":"swift-nio","isActive":false}]}
        """#
        let map = try MirrorMapFile.parse(Data(json.utf8))
        #expect(map.mapping(for: try RepositoryURL("https://github.com/apple/swift-nio")) == nil)
    }

    @Test("빈 mappings·잘못된 필드")
    func emptyAndInvalid() throws {
        #expect(try MirrorMapFile.parse(Data(#"{"mappings":[]}"#.utf8)).mappings.isEmpty)
        // scope가 유효하지 않으면 throw(도메인 검증).
        #expect(throws: (any Error).self) {
            try MirrorMapFile.parse(Data(#"{"mappings":[{"repositoryURL":"https://github.com/a/b","scope":"","name":"b"}]}"#.utf8))
        }
        // JSON 오류.
        #expect(throws: (any Error).self) { try MirrorMapFile.parse(Data("not json".utf8)) }
    }
}
