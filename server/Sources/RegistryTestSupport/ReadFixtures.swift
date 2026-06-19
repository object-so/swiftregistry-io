import Foundation
import RegistryCore

/// 결정적 read 픽스처(고정 UUID/timestamp). 정렬·latest 선정·303 alternate·역방향 조회를 모두
/// 재현 가능하게 구성한다. RegistryCore에만 의존하므로 RegistryCoreTests와 (이후) RegistryAPITests
/// 라우트 테스트가 동일 데이터로 DB 없이 검증한다.
public enum ReadFixtures {
    /// 고정 epoch 기준 timestamp(정렬 tie-break 결정성).
    public static func timestamp(_ offset: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + offset) }

    /// scope=demo / name=example. 릴리스: 1.0.0, 1.0.1(yanked), 1.1.0, 2.0.0-rc.1(prerelease).
    /// 기대 정렬(내림차순): [2.0.0-rc.1, 1.1.0, 1.0.1(yanked), 1.0.0].
    /// 기대 latest: 1.1.0(stable 최고 — yanked·prerelease 제외; 2.0.0-rc.1은 stable 존재로 제외).
    /// 1.0.0에는 alternates(5.9, 5.10)가 있어 303 fallback/alternate Link 경로를 검증한다.
    public static let demoExample = InMemoryPackageQuery.PackageFixture(
        scope: "demo", name: "example",
        canonicalURL: "https://github.com/demo/example",
        releases: [
            .init(version: "1.0.0", isYanked: false, createdAt: timestamp(0),
                  sourceArchive: ArtifactDigest(sha256Hex: String(repeating: "a", count: 64), byteSize: 2048),
                  manifests: [
                    .init(swiftToolsVersion: nil, content: "// swift-tools-version:5.7\nimport PackageDescription\n"),
                    .init(swiftToolsVersion: "5.9", content: "// swift-tools-version:5.9\nimport PackageDescription\n"),
                    .init(swiftToolsVersion: "5.10", content: "// swift-tools-version:5.10\nimport PackageDescription\n"),
                  ]),
            .init(version: "1.0.1", isYanked: true, createdAt: timestamp(100),
                  sourceArchive: nil,
                  manifests: [.init(swiftToolsVersion: nil, content: "// swift-tools-version:5.7\n")]),
            .init(version: "1.1.0", isYanked: false, createdAt: timestamp(200),
                  sourceArchive: ArtifactDigest(sha256Hex: String(repeating: "b", count: 64), byteSize: 4096),
                  manifests: [.init(swiftToolsVersion: nil, content: "// swift-tools-version:5.9\n")]),
            .init(version: "2.0.0-rc.1", isYanked: false, createdAt: timestamp(300),
                  sourceArchive: nil,
                  manifests: [.init(swiftToolsVersion: nil, content: "// swift-tools-version:6.0\n")]),
        ])

    /// scope=demo / name=preview. 전부 prerelease → latest는 prerelease 최고(0.1.0-beta.2).
    public static let demoPreview = InMemoryPackageQuery.PackageFixture(
        scope: "demo", name: "preview",
        canonicalURL: "https://github.com/demo/preview",
        releases: [
            .init(version: "0.1.0-beta.1", isYanked: false, createdAt: timestamp(0), sourceArchive: nil,
                  manifests: [.init(swiftToolsVersion: nil, content: "// swift-tools-version:5.9\n")]),
            .init(version: "0.1.0-beta.2", isYanked: false, createdAt: timestamp(10), sourceArchive: nil,
                  manifests: [.init(swiftToolsVersion: nil, content: "// swift-tools-version:5.9\n")]),
        ])

    /// 모든 픽스처를 담은 조회기.
    public static var query: InMemoryPackageQuery { InMemoryPackageQuery(packages: [demoExample, demoPreview]) }
}
