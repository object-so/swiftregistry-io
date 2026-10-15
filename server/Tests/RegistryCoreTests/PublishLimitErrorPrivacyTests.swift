import Foundation
import RegistryCore
import Testing

@Suite("발행 한도 오류의 엔트리 경로 비노출")
struct PublishLimitErrorPrivacyTests {
    private let entry = "PrivateTeam/Signing/Package.swift"

    @Test
    func archiveFileLimitOmitsEntryPath() throws {
        let problem = PublishErrorMapper.problem(for: ArchiveValidationError.fileTooLarge(entry: entry, size: 123))
        let data = try JSONEncoder().encode(problem)
        let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let detail = try #require(fields?["detail"] as? String)
        #expect(problem.status == 413)
        #expect(!detail.isEmpty)
        #expect(!detail.contains(entry))
    }

    @Test
    func manifestFileLimitOmitsEntryPath() throws {
        let problem = PublishErrorMapper.problem(for: ManifestExtractionError.manifestTooLarge(entry))
        let data = try JSONEncoder().encode(problem)
        let fields = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let detail = try #require(fields?["detail"] as? String)
        #expect(problem.status == 413)
        #expect(!detail.isEmpty)
        #expect(!detail.contains(entry))
    }
}
