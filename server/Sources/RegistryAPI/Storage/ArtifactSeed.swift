import Crypto
import FluentKit
import NIOCore
import RegistryCore
import SotoCore
import SotoS3
import SQLKit
import Vapor

/// 시드 트랜잭션 내부 오류(사실상 도달 불가 — raw SQL 가용성은 트랜잭션 진입 전에 확인한다).
enum ArtifactSeedError: Error { case rawSQLUnavailable }

/// #26 read-path 아티팩트 시드: 데모 릴리스(`demo/example/1.0.0`)에 **결정론적이고 빌드 가능한** 소스
/// 아카이브(Package.swift + Sources)를 MinIO/S3에 업로드하고 `Artifact` 행을 시드한다. read 다운로드
/// (§4.4) 시나리오를 재현하며, SwiftPM이 데모 릴리스를 실제로 resolve·build할 수 있다.
///
/// `SEED_ARTIFACTS=1` + S3 구성 시에만 동작한다(없으면 skip — DemoSeed의 "placeholder 금지" 불변 유지).
/// **자기복구**: 객체는 매 실행 멱등 업로드(스토리지에서 유실됐어도 복구), `Artifact` 행은 부재 시에만
/// 삽입한다. 구 데모 빈 zip(빌드 불가 placeholder)이 남아 있으면 빌드 가능 아카이브로 교체하고, 그 외
/// 다른 checksum의 source_archive(실제 publish 등)가 이미 있으면 건드리지 않는다.
///
/// 스토리지 키는 **content-addressed**(checksum 접두 포함)다 — 구 데모(빈 zip)와 빌드 가능 아카이브는 서로
/// 다른 키를 쓰므로, 교체 시 구 객체를 **덮어쓰지 않는다**. row(메타데이터) 교체가 롤백되더라도 구 row는
/// 여전히 구 키의 구 객체를 가리켜 다운로드 일관성(byte/checksum 일치)이 깨지지 않는다.
public enum ArtifactSeed {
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

    /// 구 데모 시드가 업로드하던 **빈 zip**(EOCD-only, 22 bytes — 빌드 불가 placeholder)의 checksum.
    /// 이 checksum의 행은 시드 소유로 간주해 빌드 가능 아카이브로 교체한다(실제 publish와 구분).
    static let legacyEmptyArchive: [UInt8] = ZipArchive.make(files: [])

    /// 시드 분기 결정(순수 — DB/S3 비의존). `uploadKey`/`storageKey` 불변식: 신규·교체는 content-addressed
    /// `storageKey`에 쓰고 그 키로 행을 만든다(객체↔행 키 일치). 복구는 **기존 행 키**로만 객체를 다시 쓴다.
    enum Decision: Equatable {
        case insert(storageKey: String)                          // 행 없음 → content-addressed 키로 신규 삽입
        case recover(uploadKey: String)                          // 동일 checksum → 기존 행 키로 객체만 복구(행 유지)
        case replaceLegacy(legacyID: UUID, storageKey: String)   // 구 데모 빈 zip → content-addressed 키로 교체
        case skip                                                // 다른 checksum(실제 publish) → 건드리지 않음
    }

    /// 기존 행 정보와 checksum들로 분기를 결정한다. `existing`은 (checksum, storageKey, id).
    static func decide(existing: (checksum: String, storageKey: String, id: UUID)?,
                       checksum: String, legacyChecksum: String, storageKey: String) -> Decision {
        guard let existing else { return .insert(storageKey: storageKey) }
        if existing.checksum == checksum { return .recover(uploadKey: existing.storageKey) }
        if existing.checksum == legacyChecksum { return .replaceLegacy(legacyID: existing.id, storageKey: storageKey) }
        return .skip
    }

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
        let legacyChecksum = SHA256.hash(data: Data(legacyEmptyArchive)).map { String(format: "%02x", $0) }.joined()
        // content-addressed 키 — 콘텐츠가 다르면 키도 달라 구 객체(legacy `source-archive.zip`)를 덮어쓰지 않는다.
        let storageKey = "demo/example/1.0.0/source-archive-\(checksum.prefix(16)).zip"

        // 기존 아티팩트 점검(파괴적 작업은 아직 하지 않는다 — 분기는 순수 ``decide``로 결정):
        // - 동일 checksum → 행 유지(객체만 기존 키로 멱등 복구).
        // - **구 데모 빈 zip**(legacy checksum, 빌드 불가) → 시드 소유로 간주, content-addressed 키로 교체
        //   (실제 DELETE는 업로드 성공 후 트랜잭션에서). ImmutableModelMiddleware가 Fluent 삭제를 막으므로 raw SQL.
        // - 그 외 다른 checksum → 실제 publish로 간주, 건드리지 않고 skip.
        let existing = try await Artifact.query(on: db).filter(\.$release.$id == releaseID).filter(\.$kind == .sourceArchive).first()
        let existingInfo: (checksum: String, storageKey: String, id: UUID)? =
            try existing.map { ($0.checksum, $0.storageKey, try $0.requireID()) }
        let decision = decide(existing: existingInfo, checksum: checksum, legacyChecksum: legacyChecksum, storageKey: storageKey)

        // 결정 → 명령형 변수. uploadKey: insert/replaceLegacy는 content-addressed `storageKey`, recover는 기존 키.
        let insertRow: Bool
        let legacyArtifactID: UUID?
        let uploadKey: String
        switch decision {
        case .insert(let key):
            insertRow = true; legacyArtifactID = nil; uploadKey = key
        case .recover(let key):
            insertRow = false; legacyArtifactID = nil; uploadKey = key
        case .replaceLegacy(let id, let key):
            // raw SQL 가용성(환경 관심사 — decide 밖에서 확인). 불가 시 구 행 보존하고 skip.
            guard db is any SQLDatabase else {
                app.logger.warning("ArtifactSeed: 구 데모 빈 zip 행 존재하나 raw SQL 불가 — DB 리셋 필요. skip.")
                return
            }
            insertRow = true; legacyArtifactID = id; uploadKey = key
        case .skip:
            app.logger.notice("ArtifactSeed skip(다른 checksum의 source_archive 존재 — 실제 publish로 간주).")
            return
        }

        guard let (client, s3, bucket) = try S3Settings.build() else {
            app.logger.warning("ArtifactSeed 건너뜀(S3_BUCKET_ARTIFACTS 부재).")
            return
        }
        // 객체는 매번 멱등 업로드(유실 시 복구 — 같은 키/바이트). 공유 빌더의 AWSClient는 shutdown 책임.
        // **업로드가 성공해야** 행을 교체/삽입한다(실패 시 구 행 그대로 — 다운로드는 계속 가능).
        do {
            var buffer = ByteBuffer(); buffer.writeBytes(demoArchive)
            _ = try await s3.putObject(.init(body: .init(buffer: buffer), bucket: bucket, key: uploadKey))
        } catch {
            try? await client.shutdown()
            throw error
        }
        try await client.shutdown()

        guard insertRow else {
            app.logger.notice("ArtifactSeed: \(uploadKey) 객체 멱등 복구(Artifact 행 유지).")
            return
        }

        // 업로드 성공 후에만 행을 쓴다. 구 데모 행 제거 + 새 행 삽입을 **하나의 트랜잭션**으로 묶어 원자성을
        // 보장한다(중간 실패 시 구 행 유지 — 릴리스가 source_archive 0행이 되는 일 없음).
        let legacyIDToDelete = legacyArtifactID   // @Sendable 클로저 캡처용 불변 복사.
        try await db.transaction { tx in
            if let legacyIDToDelete {
                guard let sql = tx as? any SQLDatabase else { throw ArtifactSeedError.rawSQLUnavailable }
                try await sql.raw("DELETE FROM artifacts WHERE id = \(bind: legacyIDToDelete)").run()
            }
            let artifact = try Artifact(releaseID: releaseID, kind: .sourceArchive, checksum: checksum, byteSize: demoArchive.count, storageKey: storageKey)
            try await artifact.create(on: tx)
        }
        app.logger.notice(legacyArtifactID == nil
            ? "ArtifactSeed: \(storageKey) 업로드 + Artifact 시드(checksum=\(checksum.prefix(12))…)."
            : "ArtifactSeed: \(storageKey) 업로드 + 구 데모 빈 zip 행 교체(checksum=\(checksum.prefix(12))…).")
    }
}
