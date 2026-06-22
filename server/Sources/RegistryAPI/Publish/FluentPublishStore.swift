import Fluent
import Foundation
import RegistryCore

/// ``PublishStore``의 운영 구현(Fluent/Postgres). ``reserve(_:)``는 **부수효과 없는** 중복 사전 점검이고,
/// ``publish(_:)``는 **한 트랜잭션**으로 scope→package→release→artifact+manifests+audit를 원자적으로 영속한다.
/// org-for-scope 정책(새 scope는 토큰의 조직 필요, 기존 scope는 소유 조직 일치 필요)을 강제하며,
/// (package, version) UNIQUE 위반(23505)을 ``PublishStoreError/duplicateVersion``으로 매핑한다.
///
/// `any Database`는 요청 스코프로 비-Sendable일 수 있으나 이 스토어는 불변 구조체이고 DB 접근은 async 호출로만
/// 일어나므로 `@unchecked Sendable`로 단언한다(`FluentPackageQuery`와 동일 사용 패턴).
struct FluentPublishStore: PublishStore, @unchecked Sendable {
    let database: any Database

    init(database: any Database) {
        self.database = database
    }

    func reserve(_ coordinates: PublishCoordinates) async throws {
        // 읽기 전용: scope→package→release 체인을 이름으로 따라가, 릴리스가 이미 있으면 409. 없으면 통과
        // (org 정책은 부수효과 없는 사전 점검에서 평가하지 않는다 — publish()가 강제). put 이전 호출이라
        // 중복을 미리 걸러 고아 객체 생성을 막는다.
        guard let scope = try await PackageScope.query(on: database)
            .filter(\.$name == coordinates.scope.value).first(),
              let scopeID = try? scope.requireID(),
              let package = try await Package.query(on: database)
                .filter(\.$scope.$id == scopeID)
                .filter(\.$name == coordinates.name.value).first(),
              let packageID = try? package.requireID()
        else { return }

        let existing = try await Release.query(on: database)
            .filter(\.$package.$id == packageID)
            .filter(\.$version == coordinates.version.precedenceDescription)
            .first()
        if existing != nil { throw PublishStoreError.duplicateVersion }
    }

    func publish(_ input: PublishInput) async throws {
        // @Sendable 트랜잭션 클로저가 캡처할 불변 값(모두 Sendable).
        let coordinates = input.coordinates
        let identity = input.identity
        let checksum = input.checksum
        let byteSize = input.byteSize
        let storageKey = input.storageKey
        let manifests = input.manifests

        try await database.transaction { tx in
            // 1. find-or-create PackageScope + org-for-scope 정책.
            let scope: PackageScope
            if let existing = try await PackageScope.query(on: tx)
                .filter(\.$name == coordinates.scope.value).first() {
                // 기존 scope: 토큰의 조직이 scope 소유 조직과 일치해야 한다(교차 테넌트 쓰기 거부, fail-closed).
                guard let organizationID = identity.organizationID,
                      existing.$organization.id == organizationID else {
                    throw PublishStoreError.scopeForbidden
                }
                scope = existing
            } else {
                // 새 scope: 소유 조직이 있어야 생성 가능.
                guard let organizationID = identity.organizationID else {
                    throw PublishStoreError.organizationRequired
                }
                // 방어: 조직 row 실재 확인(위조/오래된 id는 fail-closed — 댕글링 FK 방지).
                guard try await Organization.find(organizationID, on: tx) != nil else {
                    throw PublishStoreError.organizationRequired
                }
                let created = PackageScope(organizationID: organizationID, scope: coordinates.scope)
                try await created.create(on: tx)
                scope = created
            }
            let scopeID = try scope.requireID()

            // 2. find-or-create Package.
            let package: Package
            if let existing = try await Package.query(on: tx)
                .filter(\.$scope.$id == scopeID)
                .filter(\.$name == coordinates.name.value).first() {
                package = existing
            } else {
                let created = Package(scopeID: scopeID, name: coordinates.name)
                try await created.create(on: tx)
                package = created
            }
            let packageID = try package.requireID()

            // 3. Release — 중복 게이트(in-tx 사전 점검 + 23505 백스톱).
            if try await Release.query(on: tx)
                .filter(\.$package.$id == packageID)
                .filter(\.$version == coordinates.version.precedenceDescription).first() != nil {
                throw PublishStoreError.duplicateVersion
            }
            let release = Release(packageID: packageID, version: coordinates.version)
            do {
                try await release.create(on: tx)
            } catch {
                if Self.isUniqueViolation(error) { throw PublishStoreError.duplicateVersion }
                throw error
            }
            let releaseID = try release.requireID()

            // 4. Artifact(불변, throwing init이 SHA-256/크기/키 재검증).
            let artifact = try Artifact(releaseID: releaseID, kind: .sourceArchive,
                                        checksum: checksum, byteSize: byteSize, storageKey: storageKey)
            do {
                try await artifact.create(on: tx)
            } catch {
                if Self.isUniqueViolation(error) { throw PublishStoreError.duplicateVersion }
                throw error
            }

            // 5. ManifestDocuments(기본 1개 + 버전별). 미들웨어가 create마다 불변식 재검증.
            let defaultDoc = try ManifestDocument(
                releaseID: releaseID, swiftToolsVersion: nil,
                filename: manifests.defaultManifest.filename, content: manifests.defaultManifest.content,
                isDefault: true)
            try await defaultDoc.create(on: tx)
            for manifest in manifests.versionedManifests {
                let doc = try ManifestDocument(
                    releaseID: releaseID, swiftToolsVersion: manifest.swiftToolsVersion,
                    filename: manifest.filename, content: manifest.content, isDefault: false)
                try await doc.create(on: tx)
            }

            // 6. AuditEvent(append-only). label-with-FK 불변식: FK는 비-blank label과 함께만 단다
            //    (FK-without-label은 throw; label-without-FK는 허용). 시크릿/평문 토큰은 담지 않는다.
            let orgLabel = Self.nonBlank(identity.organizationLabel)
            let actorLabel = Self.nonBlank(identity.actorLabel)
            let audit = try AuditEvent(
                organizationID: orgLabel == nil ? nil : scope.$organization.id,
                organizationLabel: orgLabel,
                actorID: actorLabel == nil ? nil : identity.userID,
                actorLabel: actorLabel,
                action: "package.publish",
                subject: "\(coordinates.scope.value)/\(coordinates.name.value)@\(coordinates.version.precedenceDescription)"
            )
            try await audit.create(on: tx)
        }
    }

    /// Postgres UNIQUE 위반(SQLSTATE 23505)을 **드라이버 버전에 무관하게** 문자열로 감지한다(fail-closed
    /// 백스톱 — 1차 게이트는 in-transaction 사전 점검). PSQLError 내부 타입에 의존하지 않는다.
    static func isUniqueViolation(_ error: any Error) -> Bool {
        let text = String(reflecting: error).lowercased()
        return text.contains("23505") || text.contains("duplicate key") || text.contains("unique constraint")
    }

    /// 공백만 있거나 nil이면 nil(감사 label-with-FK 판정용).
    static func nonBlank(_ value: String?) -> String? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }
}
