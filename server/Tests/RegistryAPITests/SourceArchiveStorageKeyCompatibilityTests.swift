import RegistryCore
import Testing
@testable import RegistryAPI

@Suite("GC 후보와 실제 발행 키 계약")
struct SourceArchiveStorageKeyCompatibilityTests {
    @Test(arguments: ["1.2.3", "1.2.3-RC.1", "1.2.3+build"])
    func acceptsKeysGeneratedByPublishController(_ version: String) throws {
        let coordinates = try PublishCoordinates(
            scope: Scope("Acme"), name: PackageName("Widget_Core"), version: SemanticVersion(version)
        )
        let key = PublishController.storageKey(coordinates, checksum: String(repeating: "a", count: 64))
        #expect(SourceArchiveStorageKey.isCanonical(key))
    }
}
