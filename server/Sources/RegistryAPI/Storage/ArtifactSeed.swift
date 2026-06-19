import Crypto
import FluentKit
import NIOCore
import RegistryCore
import SotoCore
import SotoS3
import Vapor

/// #26 read-path 아티팩트 시드: 데모 릴리스(`demo/example/1.0.0`)에 **결정론적이고 빌드 가능한** 소스
/// 아카이브(Package.swift + Sources)를 MinIO/S3에 업로드하고 `Artifact` 행을 시드한다. read 다운로드
/// (§4.4) 시나리오를 재현하며, SwiftPM이 데모 릴리스를 실제로 resolve·build할 수 있다.
///
/// `SEED_ARTIFACTS=1` + S3 구성 시에만 동작한다(없으면 skip — DemoSeed의 "placeholder 금지" 불변 유지).
/// **자기복구**: 객체는 매 실행 멱등 업로드(스토리지에서 유실됐어도 복구), `Artifact` 행은 부재 시에만
/// 삽입한다. 다른 checksum의 source_archive(실제 publish 등)가 이미 있으면 건드리지 않는다.
public enum ArtifactSeed {
    private static let storageKey = "demo/example/1.0.0/source-archive.zip"

    /// 결정론적·빌드 가능한 데모 패키지 아카이브(고정 콘텐츠 → 동일 바이트·동일 checksum).
    static let demoArchive: [UInt8] = ZipArchive.make(files: [
        ("Package.swift", Array("""
        // swift-tools-version:5.9
        import PackageDescription

        let package = Package(
            name: "example",
            products: [.library(name: "example", targets: ["example"])],
            targets: [.target(name: "example")]
        )

        """.utf8)),
        ("Sources/example/Example.swift", Array("public struct Example {\n    public init() {}\n}\n".utf8)),
    ])

    public static func runIfEnabled(on app: Application) async throws {
        guard Environment.get("SEED_ARTIFACTS") == "1" else {
            app.logger.notice("ArtifactSeed 건너뜀(SEED_ARTIFACTS != 1).")
            return
        }

        // 데모 릴리스(demo/example/1.0.0) 조회 — DemoSeed가 먼저 생성한다.
        let db = app.db
        guard let scope = try await PackageScope.query(on: db).filter(\.$name == "demo").first(),
              let package = try await Package.query(on: db).filter(\.$scope.$id == scope.requireID()).filter(\.$name == "example").first(),
              let release = try await Release.query(on: db).filter(\.$package.$id == package.requireID()).filter(\.$version == "1.0.0").first() else {
            app.logger.warning("ArtifactSeed 건너뜀(데모 릴리스 없음 — DemoSeed 먼저 실행).")
            return
        }
        let releaseID = try release.requireID()

        let checksum = SHA256.hash(data: Data(demoArchive)).map { String(format: "%02x", $0) }.joined()

        // 다른 checksum의 아티팩트가 이미 있으면(실제 publish 등) 시드가 건드리지 않는다.
        let existing = try await Artifact.query(on: db).filter(\.$release.$id == releaseID).filter(\.$kind == .sourceArchive).first()
        if let existing, existing.checksum != checksum {
            app.logger.notice("ArtifactSeed skip(다른 checksum의 source_archive 존재).")
            return
        }

        guard let (client, s3, bucket) = S3Settings.build() else {
            app.logger.warning("ArtifactSeed 건너뜀(S3_BUCKET_ARTIFACTS 부재).")
            return
        }

        // 객체는 매번 멱등 업로드(유실 시 복구 — 같은 키/바이트). 공유 빌더의 AWSClient는 shutdown 책임.
        do {
            var buffer = ByteBuffer(); buffer.writeBytes(demoArchive)
            _ = try await s3.putObject(.init(body: .init(buffer: buffer), bucket: bucket, key: storageKey))
        } catch {
            try? await client.shutdown()
            throw error
        }
        try await client.shutdown()

        // Artifact 행은 부재 시에만 삽입(불변 — 존재하면 객체만 복구하고 행은 유지).
        if existing == nil {
            let artifact = try Artifact(releaseID: releaseID, kind: .sourceArchive, checksum: checksum, byteSize: demoArchive.count, storageKey: storageKey)
            try await artifact.create(on: db)
            app.logger.notice("ArtifactSeed: \(storageKey) 업로드 + Artifact 시드(checksum=\(checksum.prefix(12))…).")
        } else {
            app.logger.notice("ArtifactSeed: \(storageKey) 객체 멱등 복구(Artifact 행 유지).")
        }
    }
}
