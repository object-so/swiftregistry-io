import Fluent
import Foundation
import RegistryCore
import SQLKit

/// ``PublishStore``의 운영 구현(Fluent/Postgres). ``reserve(_:identity:)``는 부수효과 없는 **인가 + 중복**
/// 사전 점검(put 이전), ``publish(_:)``는 **한 트랜잭션**으로 scope→package→release→artifact+manifests+audit를
/// 원자적으로 영속한다. org-for-scope 정책(새 scope는 토큰의 조직 필요, 기존 scope는 소유 조직 일치 필요)을
/// 강제하고, (package, version) UNIQUE 위반(23505)을 ``PublishStoreError/duplicateVersion``으로 매핑한다.
///
/// `any Database`는 요청 스코프로 비-Sendable일 수 있으나 이 스토어는 불변 구조체이고 DB 접근은 async 호출로만
/// 일어나므로 `@unchecked Sendable`로 단언한다(`FluentPackageQuery`와 동일 사용 패턴).
struct FluentPublishStore: PublishStore, @unchecked Sendable {
    let database: any Database
    let clientIP: String?
    let jobID: UUID?
    let jobLease: UUID?

    init(database: any Database, clientIP: String? = nil, jobID: UUID? = nil, jobLease: UUID? = nil) {
        self.database = database
        self.clientIP = clientIP
        self.jobID = jobID; self.jobLease = jobLease
    }

    func reserve(_ coordinates: PublishCoordinates, identity: PublishIdentity) async throws {
        _ = try await reservedPackage(coordinates, identity: identity)
    }

    private func reservedPackage(_ coordinates: PublishCoordinates, identity: PublishIdentity) async throws -> Package {
        let package = try await PublishAuthorization.package(coordinates, identity: identity, on: database)
        let packageID = try package.requireID()
        let active = PublishJob.query(on: database).filter(\.$scope == coordinates.scope.value)
            .filter(\.$name == coordinates.name.value).filter(\.$version == coordinates.version.precedenceDescription)
            .filter(\.$state ~~ ["queued", "processing"])
        if let jobID { active.filter(\.$id != jobID) }
        if try await active.first() != nil { throw PublishStoreError.duplicateVersion }
        let existing = try await Release.query(on: database)
            .filter(\.$package.$id == packageID)
            .filter(\.$version == coordinates.version.precedenceDescription)
            .first()
        if existing != nil { throw PublishStoreError.duplicateVersion }
        return package
    }

    func checkSigningPolicy(_ coordinates: PublishCoordinates, identity: PublishIdentity, signer: SigningCertificate?) async throws -> SigningPolicyEvaluation {
        let package = try await reservedPackage(coordinates, identity: identity)
        let policy = try await PackageSigningPolicyRecord.query(on: database).filter(\.$package.$id == package.requireID()).first()?.policy()
        let result = AllowedSignerPolicyEvaluator.evaluate(policy, signer: signer)
        if case let .reject(reason) = result { throw PublishStoreError.signingPolicyRejected(reason) }
        return result
    }

    func signingMaterial(_ coordinates: PublishCoordinates, identity: PublishIdentity) async throws -> PublishSigningMaterial {
        _ = try await PublishAuthorization.package(coordinates, identity: identity, on: database)
        guard let org = identity.organizationID else { throw PublishStoreError.organizationRequired }
        let certificates = try await SigningCertificateRecord.query(on: database).filter(\.$organization.$id == org).all()
        let roots = try await SigningTrustRootRecord.query(on: database).filter(\.$organization.$id == org).all()
        let material = try SigningValidation.Material(certificates: certificates, roots: roots)
        return PublishSigningMaterial(trustRoots: material.anchors, keyStatuses: material.keyStatuses)
    }

    @discardableResult
    func publish(_ input: PublishInput, storingArchive: @Sendable () async throws -> Void) async throws -> SigningPolicyEvaluation {
        _ = try await checkSigningPolicy(input.coordinates, identity: input.identity, signer: input.signature?.signer)
        let claims = try ArtifactStorageClaims(database: database)
        guard let claim = try await claims.beginPublishing(storageKey: input.storageKey) else { throw PublishStoreError.artifactBusy }
        // Upload errors/cancellation can hide a late PUT; retain the lease until its DB-clock expiry.
        try await storingArchive()
        do {
            return try await persist(input, claim: claim)
        } catch {
            do { try await claims.releasePublishing(claim) }
            catch { database.logger.error("아티팩트 발행 claim 정리 실패; lease 만료까지 보존합니다.") }
            if case .staleClaim? = error as? ArtifactStorageClaims.ClaimError { throw PublishStoreError.artifactBusy }
            throw error
        }
    }

    private func persist(_ input: PublishInput, claim: ArtifactStorageClaims.Claim) async throws -> SigningPolicyEvaluation {
        // @Sendable 트랜잭션 클로저가 캡처할 불변 값(모두 Sendable).
        let coordinates = input.coordinates
        let identity = input.identity
        let checksum = input.checksum
        let byteSize = input.byteSize
        let storageKey = input.storageKey
        let manifests = input.manifests

        let claims = try ArtifactStorageClaims(database: database)
        let persisted: Result<SigningPolicyEvaluation, PublishStoreError> = try await claims.withPublishingClaim(claim) { tx in
            try await PublishJobs.lock(tx)
            if let jobID {
                try await PublishJobs.sql(tx).raw("SELECT id FROM publish_jobs WHERE id = \(bind: jobID) FOR UPDATE").run()
                guard let job = try await PublishJob.find(jobID, on: tx), job.state == "processing", job.lease == jobLease else {
                    throw PublishStoreError.artifactBusy
                }
                let queued = try JSONDecoder().decode(QueuedPublishInput.self, from: Data(job.inputJSON.utf8))
                guard job.organizationID == queued.organizationID, job.actorID == queued.actorID,
                      queued.identity == identity, job.scope == coordinates.scope.value, job.name == coordinates.name.value,
                      job.version == coordinates.version.precedenceDescription, queued.archiveChecksum == checksum else {
                    throw PublishStoreError.scopeForbidden
                }
            } else {
                let active = try await PublishJob.query(on: tx).filter(\.$scope == coordinates.scope.value)
                    .filter(\.$name == coordinates.name.value).filter(\.$version == coordinates.version.precedenceDescription)
                    .filter(\.$state ~~ ["queued", "processing"]).first()
                if active != nil { throw PublishStoreError.duplicateVersion }
            }
            let package = try await PublishAuthorization.package(coordinates, identity: identity, on: tx, locking: true)
            let scope = try await PackageScope.find(package.$scope.id, on: tx)
            guard let scope else { throw PublishStoreError.scopeForbidden }
            let org = scope.$organization.id
            guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            try await sql.raw("SELECT id FROM organizations WHERE id = \(bind: org) FOR UPDATE").run()
            try await Self.checkEntitlement(on: tx, organizationID: org, isPrivate: package.visibility == .private,
                                           isNewPackage: false, incomingBytes: Int64(byteSize))
            let packageID = try package.requireID()

            // 3. Release — 중복 게이트(in-tx 사전 점검 + 23505 백스톱).
            if try await Release.query(on: tx)
                .filter(\.$package.$id == packageID)
                .filter(\.$version == coordinates.version.precedenceDescription).first() != nil {
                throw PublishStoreError.duplicateVersion
            }
            let supplyChain = try await PublishSupplyChainGate.evaluate(package: packageID,
                version: coordinates.version.precedenceDescription, archive: checksum, on: sql)
            var evaluationID: UUID?
            if let supplyChain {
                let outcome: AuditOutcome
                switch supplyChain.decision {
                case .hold, .reject: outcome = .denied
                case .warn: outcome = .warning
                default: outcome = .success
                }
                let organizationLabel = try await Organization.find(org, on: tx)?.slug
                let actorLabel = Self.nonBlank(identity.actorLabel)
                let evaluation = try AuditEvent(organizationID: organizationLabel == nil ? nil : org,
                    organizationLabel: organizationLabel, actorID: actorLabel == nil ? nil : identity.userID,
                    actorLabel: actorLabel, action: "publish.supply_chain_policy.evaluated",
                    subject: "\(coordinates.scope.value)/\(coordinates.name.value)@\(coordinates.version.precedenceDescription)",
                    detail: String(decoding: JSONEncoder().encode(supplyChain), as: UTF8.self), outcome: outcome)
                evaluation.ip = clientIP
                try await evaluation.create(on: tx)
                try await PublishSupplyChainGate.enqueueAlert(supplyChain, organization: org, package: packageID,
                    version: coordinates.version.precedenceDescription, on: tx)
                if supplyChain.decision == .hold { return .failure(.supplyChainEvidencePending) }
                if supplyChain.decision == .reject { return .failure(.supplyChainPolicyRejected) }
                evaluationID = try evaluation.requireID()
            }
            let release = Release(packageID: packageID, version: coordinates.version)
            do {
                try await release.create(on: tx)
            } catch {
                if Self.isUniqueViolation(error) { throw PublishStoreError.duplicateVersion }
                throw error
            }
            let releaseID = try release.requireID()
            let authorization: ReleasePublishAuthorization = if identity.trustedPublishingCredentialID != nil {
                .trustedPublisher
            } else if identity.serviceCredentialID != nil {
                .serviceAccount
            } else {
                .registryToken
            }
            try await sql.raw("""
                UPDATE releases SET publish_authorization_kind = \(bind: authorization.rawValue),
                    supply_chain_policy_audit_id = \(bind: evaluationID) WHERE id = \(bind: releaseID)
                """).run()
            if let supplyChain {
                try await PublishSupplyChainGate.attachEvidence(supplyChain, releaseID: releaseID, package: packageID,
                    version: coordinates.version.precedenceDescription, on: sql)
            }
            if let metadata = input.metadata {
                try await sql.raw("""
                    UPDATE releases SET metadata = CAST(\(bind: metadata.rawJSON) AS jsonb),
                        metadata_raw = \(bind: metadata.rawJSON) WHERE id = \(bind: releaseID)
                    """).run()
            }
            // PublishAuthorization holds the ordered owner locks through this policy recheck and commit.
            let policy = try await PackageSigningPolicyRecord.query(on: tx).filter(\.$package.$id == packageID).first()?.policy()
            let policyResult = AllowedSignerPolicyEvaluator.evaluate(policy, signer: input.signature?.signer)
            if case let .reject(reason) = policyResult { throw PublishStoreError.signingPolicyRejected(reason) }
            if let signature = input.signature {
                let organizationID = scope.$organization.id
                let statuses = try await SigningCertificateRecord.query(on: tx).filter(\.$organization.$id == organizationID)
                    .filter(\.$publicKeyFingerprint == signature.signer.publicKeyFingerprint).all().map(\.status)
                let roots = try await SigningTrustRootRecord.query(on: tx).filter(\.$organization.$id == organizationID).all()
                guard SigningValidation.keyStatus(statuses) == .active,
                      Set(roots.map(\.fingerprint)) == signature.verifiedAgainstRoots else {
                    throw PublishStoreError.signingPolicyChanged
                }
                try await ReleaseSignatureRecord(releaseID: releaseID, format: signature.format,
                    archiveSignature: signature.archive, metadataSignature: signature.metadata, signer: signature.signer).create(on: tx)
            }

            // 4. Artifact(불변, throwing init이 SHA-256/크기/키 재검증).
            let artifact = try Artifact(releaseID: releaseID, kind: .sourceArchive,
                                        checksum: checksum, byteSize: byteSize, storageKey: storageKey)
            do {
                try await artifact.create(on: tx)
            } catch {
                if Self.isUniqueViolation(error) { throw PublishStoreError.duplicateVersion }
                throw error
            }

            // 5. ManifestDocuments(기본 1개 + 버전별). 미들웨어가 create마다 불변식 재검증(추출기가 이미 검증).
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

            if let content = manifests.resolvedDocument {
                let document = ReleaseDependencyDocument()
                document.$release.id = releaseID; document.content = content
                try await document.create(on: tx)
            }

            // 6. AuditEvent(append-only). 조직 FK는 **해석된 Organization의 slug**(항상 non-blank)를 라벨로
            //    함께 단다 — 토큰의 organizationLabel은 비어 있을 수 있어 그것만 믿으면 테넌트 귀속이 끊긴다.
            //    actor는 identity의 (userID, actorLabel)을 라벨이 있을 때만 함께 단다(label-with-FK 불변식).
            //    시크릿/평문 토큰은 담지 않는다.
            let organizationID = scope.$organization.id
            let organizationLabel = try await Organization.find(organizationID, on: tx)?.slug
            let actorLabel = Self.nonBlank(identity.actorLabel)
            let audit = try AuditEvent(
                organizationID: organizationLabel == nil ? nil : organizationID,
                organizationLabel: organizationLabel,
                actorID: actorLabel == nil ? nil : identity.userID,
                actorLabel: actorLabel,
                action: "package.publish",
                subject: "\(coordinates.scope.value)/\(coordinates.name.value)@\(coordinates.version.precedenceDescription)",
                detail: input.signature.map { "signature=\($0.format);signer=\($0.signer.fingerprint)" },
                outcome: .success
            )
            audit.ip = clientIP
            try await audit.create(on: tx)
            struct PublishedEvent: Encodable { let event: String; let releaseID: UUID; let scope: String; let name: String; let version: String }
            let published = PublishedEvent(event: ObservationEvent.releasePublished.rawValue, releaseID: releaseID,
                scope: coordinates.scope.value, name: coordinates.name.value, version: coordinates.version.precedenceDescription)
            try await ObservationEvents.enqueue(org: organizationID, event: .releasePublished, key: releaseID.uuidString,
                payload: String(decoding: JSONEncoder().encode(published), as: UTF8.self), on: tx)
            if case let .warn(reason) = policyResult {
                let warning = try AuditEvent(
                    organizationID: audit.$organization.id, organizationLabel: audit.organizationLabel,
                    actorID: audit.$actor.id, actorLabel: audit.actorLabel,
                    action: "publish.signing_policy.warned", subject: audit.subject,
                    detail: "reason=\(reason.rawValue)" + (input.signature.map { ";signer=\($0.signer.fingerprint)" } ?? ""),
                    outcome: .warning)
                warning.ip = clientIP
                try await warning.create(on: tx)
            }
            if let jobID {
                try await PublishJobs.sql(tx).raw("UPDATE publish_jobs SET state = 'succeeded', lease = NULL, updated_at = now() WHERE id = \(bind: jobID)").run()
            }
            if identity.trustedPublishingCredentialID != nil {
                _ = try await PublishAuthorization.package(coordinates, identity: identity, on: tx, locking: true)
            }
            return .success(policyResult)
        }
        return try persisted.get()
    }

    static func checkEntitlement(on db: any Database, organizationID: UUID,
                                         isPrivate: Bool, isNewPackage: Bool, incomingBytes: Int64) async throws {
        guard let sql = db as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        let subscription = try await OrganizationSubscription.query(on: db)
            .filter(\.$organization.$id == organizationID).first()
        let limits = (subscription.map { $0.effectiveTier() } ?? .free).limits
        let row = try await sql.raw("""
            SELECT (SELECT COUNT(*) FROM packages p JOIN scopes s ON s.id = p.scope_id
                    WHERE s.organization_id = \(bind: organizationID) AND p.visibility = 'private') AS private_count,
                   (SELECT COALESCE(SUM(a.byte_size), 0)::bigint FROM artifacts a
                    JOIN releases r ON r.id = a.release_id JOIN packages p ON p.id = r.package_id
                    JOIN scopes s ON s.id = p.scope_id WHERE s.organization_id = \(bind: organizationID)) AS storage_bytes
            """).first()
        guard let row else { throw BillingPersistenceError.sqlRequired }
        let count = try row.decode(column: "private_count", as: Int.self)
        let bytes = try row.decode(column: "storage_bytes", as: Int64.self)
        guard EntitlementCheck.allowsPublish(limits: limits, isPrivate: isPrivate, isNewPackage: isNewPackage,
                                            privatePackageCount: count, storageBytes: bytes, incomingBytes: incomingBytes) else {
            throw PublishStoreError.planLimitExceeded
        }
    }

    /// org-for-scope 정책을 **읽기 전용**으로 평가한다(reserve의 사전 인가 + publish 트랜잭션 양쪽에서 공유).
    /// 기존 scope면 소유권 검증(토큰 조직 == scope 소유 조직, 불일치/조직부재 → ``scopeForbidden``) 후 반환,
    /// 없으면 생성 가능성 검증(토큰 조직 필요 + 그 Organization 실재 → 아니면 ``organizationRequired``) 후 nil.
    static func authorize(_ coordinates: PublishCoordinates, identity: PublishIdentity,
                          on db: any Database) async throws -> PackageScope? {
        if let existing = try await PackageScope.query(on: db)
            .filter(\.$name == coordinates.scope.value).first() {
            guard let organizationID = identity.organizationID,
                  existing.$organization.id == organizationID else {
                throw PublishStoreError.scopeForbidden
            }
            return existing
        }
        guard let organizationID = identity.organizationID else {
            throw PublishStoreError.organizationRequired
        }
        // 방어: 조직 row 실재 확인(위조/오래된 id는 fail-closed — 댕글링 FK 방지).
        guard try await Organization.find(organizationID, on: db) != nil else {
            throw PublishStoreError.organizationRequired
        }
        return nil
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
