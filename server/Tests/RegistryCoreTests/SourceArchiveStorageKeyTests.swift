import RegistryCore
import Testing

private let archiveKeyChecksum = String(repeating: "a", count: 64)

@Suite("GC 소스 아카이브 키 범위")
struct SourceArchiveStorageKeyTests {
    @Test(arguments: [
        "acme/widget/1.2.3/source-archive-\(archiveKeyChecksum).zip",
        "acme-tools/widget_core/0.0.0/source-archive-\(archiveKeyChecksum).zip",
        "acme/widget/1.2.3-RC.1/source-archive-\(archiveKeyChecksum).zip",
    ])
    func acceptsCanonicalPublishKeys(_ key: String) {
        #expect(SourceArchiveStorageKey.isCanonical(key))
    }

    @Test(arguments: [
        "demo/example/1.0.0/source-archive-\(String(archiveKeyChecksum.prefix(16))).zip",
        "demo/example/1.0.0/source-archive.zip",
        "acme/widget/1.2.3/manifest-\(archiveKeyChecksum).zip",
        "acme/widget/1.2.3/source-archive-\(archiveKeyChecksum).tar",
        "acme/widget/1.2.3/source-archive-\(archiveKeyChecksum.uppercased()).zip",
        "acme/widget/1.2.3/source-archive-\(String(repeating: "g", count: 64)).zip",
        "acme/widget/1.2.3/source-archive-.zip",
        "acme/widget/1.2.3/source-archive-\(archiveKeyChecksum.dropLast()).zip",
        "acme/widget/1.2.3/source-archive-\(archiveKeyChecksum)0.zip",
        "Acme/widget/1.2.3/source-archive-\(archiveKeyChecksum).zip",
        "acme/Widget/1.2.3/source-archive-\(archiveKeyChecksum).zip",
        "Kelvin/widget/1.2.3/source-archive-\(archiveKeyChecksum).zip",
        "acme/widget/01.2.3/source-archive-\(archiveKeyChecksum).zip",
        "acme/widget/1.2.3+build/source-archive-\(archiveKeyChecksum).zip",
        "acme/widget/1.2.3-01/source-archive-\(archiveKeyChecksum).zip",
        "../widget/1.2.3/source-archive-\(archiveKeyChecksum).zip",
        "acme/../1.2.3/source-archive-\(archiveKeyChecksum).zip",
        "acme%2Fother/widget/1.2.3/source-archive-\(archiveKeyChecksum).zip",
        "/acme/widget/1.2.3/source-archive-\(archiveKeyChecksum).zip",
        "acme//widget/1.2.3/source-archive-\(archiveKeyChecksum).zip",
        "acme/widget/1.2.3/source-archive-\(archiveKeyChecksum).zip/extra",
        "acme/widget/1.2.3/source-archive-\(archiveKeyChecksum).zip\n",
        "",
    ])
    func excludesSeedLegacyAndNoncanonicalObjects(_ key: String) {
        #expect(!SourceArchiveStorageKey.isCanonical(key))
    }
}
