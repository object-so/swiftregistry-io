import Crypto
import FluentKit
import NIOCore
import RegistryCore
import SotoCore
import SotoS3
import Vapor

/// #26 read-path 아티팩트 시드: 데모 릴리스(`demo/example/1.0.0`)에 **결정론적** 소스 아카이브를 MinIO/S3에
/// 업로드하고 `Artifact` 행을 **멱등** 시드한다. CI/로컬에서 read 다운로드(§4.4) 시나리오를 재현한다.
///
/// `SEED_ARTIFACTS=1` + S3_* env가 있을 때만 동작한다(없으면 skip — DemoSeed의 "placeholder 금지" 불변
/// 유지). 멱등: source_archive Artifact가 이미 있으면 업로드/삽입을 건너뛴다. checksum은 업로드 바이트의
/// SHA-256(재해시 없음 — Digest/resources[].checksum이 동일 바이트로 일치).
public enum ArtifactSeed {
    /// 빈 zip(End Of Central Directory 레코드만) = 22바이트. 유효하면서 결정론적인 최소 아카이브.
    static let emptyZip: [UInt8] = [0x50, 0x4B, 0x05, 0x06] + [UInt8](repeating: 0, count: 18)

    public static func runIfEnabled(on app: Application) async throws {
        guard Environment.get("SEED_ARTIFACTS") == "1" else {
            app.logger.notice("ArtifactSeed 건너뜀(SEED_ARTIFACTS != 1).")
            return
        }
        guard let accessKey = Environment.get("S3_ACCESS_KEY_ID"), !accessKey.isEmpty,
              let secretKey = Environment.get("S3_SECRET_ACCESS_KEY"), !secretKey.isEmpty,
              let bucket = Environment.get("S3_BUCKET_ARTIFACTS"), !bucket.isEmpty else {
            app.logger.warning("ArtifactSeed 건너뜀(S3_* env 부재).")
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

        // 멱등: 이미 source_archive가 있으면 skip(불변 Artifact는 교체 불가).
        if try await Artifact.query(on: db).filter(\.$release.$id == releaseID).filter(\.$kind == .sourceArchive).first() != nil {
            app.logger.notice("ArtifactSeed 멱등 skip(source_archive 이미 존재).")
            return
        }

        let storageKey = "demo/example/1.0.0/source-archive.zip"
        let checksum = SHA256.hash(data: Data(emptyZip)).map { String(format: "%02x", $0) }.joined()

        // 객체 업로드(자체 AWSClient — deinit 전 shutdown).
        let endpoint = Environment.get("S3_ENDPOINT").flatMap { $0.isEmpty ? nil : $0 }
        let region = Region(rawValue: Environment.get("S3_REGION") ?? "us-east-1")
        let client = AWSClient(credentialProvider: .static(accessKeyId: accessKey, secretAccessKey: secretKey))
        do {
            let s3 = S3(client: client, region: region, endpoint: endpoint)
            var buffer = ByteBuffer(); buffer.writeBytes(emptyZip)
            _ = try await s3.putObject(.init(body: .init(buffer: buffer), bucket: bucket, key: storageKey))
        } catch {
            try? await client.shutdown()
            throw error
        }
        try await client.shutdown()

        // Artifact 행 삽입(throwing init이 checksum/byteSize/storageKey 검증, 불변 미들웨어가 create 허용).
        let artifact = try Artifact(releaseID: releaseID, kind: .sourceArchive, checksum: checksum, byteSize: emptyZip.count, storageKey: storageKey)
        try await artifact.create(on: db)
        app.logger.notice("ArtifactSeed: \(storageKey) 업로드 + Artifact 시드(checksum=\(checksum.prefix(12))…).")
    }
}
