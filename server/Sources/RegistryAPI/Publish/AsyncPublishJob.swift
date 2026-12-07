import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

private struct PublishLeasePending: Error {
    let until: Date
}

/// run only claims rows. Storage and publishStore's independent transactions run after that commit.
struct AsyncPublishJob: ScheduledJob, @unchecked Sendable {
    let name = "async-publish"
    let interval: TimeInterval = 60
    let database: any Database
    let store: any ArtifactStore
    let limits: PublishQueueLimits
    let archiveLimits: ArchiveLimits
    let signingValidation: SigningValidation
    let registryCAProvider: @Sendable () throws -> RegistryCA
    let allowTrustedPublishing: Bool
    let workerID = UUID()
    var now: @Sendable () -> Date = { Date() }

    init(database: any Database, store: any ArtifactStore, limits: PublishQueueLimits = .init(),
         archiveLimits: ArchiveLimits = .resolved { Environment.get($0) },
         signingValidation: SigningValidation = .init(), allowTrustedPublishing: Bool = false,
         registryCAProvider: @escaping @Sendable () throws -> RegistryCA = { throw RegistryCA.Failure.unavailable }) {
        self.signingValidation = signingValidation; self.registryCAProvider = registryCAProvider
        self.allowTrustedPublishing = allowTrustedPublishing
        self.database = database; self.store = store; self.limits = limits; self.archiveLimits = archiveLimits
    }
    func run(_ db: any Database) async throws {
        try await PublishJobs.lock(db)
        let sql = try PublishJobs.sql(db)
        let time = now(), cutoff = time.addingTimeInterval(-limits.staleAfter)
        // Lost upload/worker owners are bounded too. Completed jobs retain their cleanup ownership.
        let stale = try await PublishJob.query(on: db).filter(\.$state ~~ ["queued", "processing"])
            .filter(\.$updatedAt < cutoff).all()
        for job in stale where !job.ready || job.attempts >= limits.attempts {
            job.state = "failed"; job.lease = nil; job.updatedAt = time
            job.problemJSON = String(decoding: try JSONEncoder().encode(RegistryProblem.internalServerError(instance: "/\(job.scope)/\(job.name)/\(job.version)")), as: UTF8.self)
            try await job.update(on: db)
        }
        let running = try await PublishJob.query(on: db).filter(\.$state == "processing").filter(\.$updatedAt >= cutoff).count()
        let capacity = max(0, limits.concurrency - running)
        guard capacity > 0 else { return }
        // SKIP LOCKED also permits independent workers without blocking cancellation/status requests.
        let rows = try await sql.raw("""
            SELECT id FROM publish_jobs WHERE ready = true AND attempts < \(bind: limits.attempts)
            AND ((state = 'queued' AND available_at <= \(bind: time)) OR (state = 'processing' AND updated_at < \(bind: cutoff)))
            ORDER BY created_at, id LIMIT \(bind: capacity) FOR UPDATE SKIP LOCKED
            """).all()
        for row in rows {
            let id = try row.decode(column: "id", as: UUID.self)
            try await sql.raw("UPDATE publish_jobs SET state = 'processing', lease = \(bind: workerID), attempts = attempts + 1, updated_at = \(bind: time) WHERE id = \(bind: id)").run()
        }
    }
    func afterRun() async throws {
        let jobs = try await PublishJob.query(on: database).filter(\.$state == "processing").filter(\.$lease == workerID).all()
        for job in jobs { try await process(job) }
        // Cleanup is repeatable: a failed DELETE leaves staging_key intact and prevents row expiration.
        let terminal = try await PublishJob.query(on: database).filter(\.$state ~~ ["succeeded", "failed", "canceled"])
            .filter(\.$updatedAt < now().addingTimeInterval(-limits.staleAfter)).limit(100).all()
        for job in terminal {
            try await PublishJobs.cleanup(try job.requireID(), database: database, store: store)
        }
        try await PublishJob.query(on: database).filter(\.$state ~~ ["succeeded", "failed", "canceled"])
            .filter(\.$stagingKey == nil).filter(\.$expiresAt < now()).delete()
    }
    private func process(_ job: PublishJob) async throws {
        let id = try job.requireID()
        let path = "/\(job.scope)/\(job.name)/\(job.version)"
        var actorBindingMatches = false
        do {
            let input = try JSONDecoder().decode(QueuedPublishInput.self, from: Data(job.inputJSON.utf8))
            guard input.organizationID == job.organizationID, input.actorID == job.actorID,
                  input.trustedPublishingCredentialID == nil || allowTrustedPublishing else {
                throw RegistryAbort(.forbidden(instance: path))
            }
            actorBindingMatches = true
            let coordinates = PublishCoordinates(scope: try Scope(job.scope), name: try PackageName(job.name), version: try SemanticVersion(job.version))
            do { _ = try await PublishAuthorization.package(coordinates, identity: input.identity, on: database) }
            catch let error as PublishStoreError { throw RegistryAbort(PublishController.problem(for: error, instance: path)) }
            guard let key = job.stagingKey else { throw ArtifactStoreError.objectNotFound }
            let object = try await store.open(storageKey: key, range: nil)
            guard object.byteCount >= 0, object.byteCount <= Int64(archiveLimits.maxArchiveBytes) else {
                throw RegistryAbort(PublishErrorMapper.problem(for: ArchiveValidationError.archiveTooLarge(Int(object.byteCount)), instance: path))
            }
            var bytes: [UInt8] = []
            for try await chunk in object.stream {
                guard chunk.readableBytes <= archiveLimits.maxArchiveBytes - bytes.count else {
                    throw RegistryAbort(PublishErrorMapper.problem(for: ArchiveValidationError.archiveTooLarge(bytes.count + chunk.readableBytes), instance: path))
                }
                bytes.append(contentsOf: chunk.readableBytesView)
            }
            guard SourceArchiveChecksum.sha256Hex(bytes) == input.archiveChecksum else {
                throw RegistryAbort(.internalServerError(instance: path))
            }
            let metadata: ReleaseMetadata?
            do { metadata = try input.metadata.map { try ReleaseMetadata.validate(Array($0.utf8)) } }
            catch let error as ReleaseMetadata.ValidationError {
                throw RegistryAbort(.unprocessableEntity(detail: error.detail, instance: path))
            }
            // A crashed worker may have created its artifact claim after taking the queue lease.
            // Wait for that DB-clock lease rather than turning restart recovery into a terminal 409.
            let targetKey = PublishController.storageKey(coordinates, checksum: input.archiveChecksum)
            if let row = try await PublishJobs.sql(database).raw("""
                SELECT lease_expires_at FROM artifact_storage_claims
                WHERE storage_key = \(bind: targetKey) AND phase = 'publishing'
                  AND lease_expires_at > clock_timestamp()
                """).first() {
                throw PublishLeasePending(until: try row.decode(column: "lease_expires_at", as: Date.self))
            }
            let publish = FluentPublishStore(database: database, clientIP: input.clientIP, jobID: id, jobLease: workerID)
            let signature = try await PublishController.verifySignature(
                formats: input.signatureFormat.map { [$0] } ?? [],
                archiveSignature: input.archiveSignature.map { Array($0) },
                metadataSignature: input.metadataSignature.map { Array($0) }, archive: bytes,
                metadata: input.metadata.map { Array($0.utf8) }, coordinates: coordinates,
                identity: input.identity, store: publish, path: path, signingValidation: signingValidation,
                registryCAProvider: registryCAProvider)
            try await PublishController.complete(coordinates: coordinates, identity: input.identity, archiveBytes: bytes,
                metadata: metadata, signature: signature, visibility: PackageVisibility(rawValue: input.visibility) ?? .private,
                limits: archiveLimits, publishStore: publish, artifactStore: store, path: path, logger: database.logger)
            // Success was committed atomically with the release by FluentPublishStore.
        } catch let pending as PublishLeasePending {
            try await database.transaction { tx in
                let sql = try PublishJobs.sql(tx)
                try await sql.raw("SELECT id FROM publish_jobs WHERE id = \(bind: id) FOR UPDATE").run()
                guard let current = try await PublishJob.find(id, on: tx), current.state == "processing", current.lease == workerID else { return }
                current.state = "queued"; current.lease = nil; current.updatedAt = now()
                current.availableAt = pending.until.addingTimeInterval(1)
                current.attempts -= 1 // Waiting for a previous owner is not another publish attempt.
                try await current.update(on: tx)
            }
        } catch is CancellationError {
            // Leave processing durable; another worker resumes after the lease expires.
            throw CancellationError()
        } catch {
            let problem = ProblemErrorMiddleware.problem(for: error, path: path)
            // Only explicit temporary storage errors are retried. Domain/client failures are terminal.
            let transient = (error as? ArtifactStoreError) == .storageUnavailable ||
                error is TemporaryPublishFailure
            let retry = transient && job.attempts < limits.attempts
            let useSnapshotActor = actorBindingMatches
            try await database.transaction { tx in
                let sql = try PublishJobs.sql(tx)
                // Lock surviving FK parents before the job row, matching account/org cascade deletion.
                let actorID: UUID?
                if useSnapshotActor, let id = job.actorID {
                    let row = try await sql.raw("SELECT id FROM users WHERE id = \(bind: id) FOR KEY SHARE").first()
                    actorID = try row?.decode(column: "id", as: UUID.self)
                } else { actorID = nil }
                guard try await sql.raw("SELECT id FROM organizations WHERE id = \(bind: job.organizationID) FOR KEY SHARE").first() != nil else { return }
                try await sql.raw("SELECT id FROM publish_jobs WHERE id = \(bind: id) FOR UPDATE").run()
                guard let current = try await PublishJob.find(id, on: tx), current.state == "processing",
                      current.lease == workerID, current.actorID == job.actorID,
                      current.organizationID == job.organizationID, current.inputJSON == job.inputJSON else { return }
                current.state = retry ? "queued" : "failed"; current.lease = nil; current.updatedAt = now()
                // An ambiguous final PUT retains its artifact claim for 15 minutes. Do not retry into its live lease.
                current.availableAt = now().addingTimeInterval(error is TemporaryPublishFailure ? 900 : 60)
                current.problemJSON = retry ? nil : String(decoding: try JSONEncoder().encode(problem), as: UTF8.self)
                if !retry, (400..<500).contains(problem.status) {
                    let input = try JSONDecoder().decode(QueuedPublishInput.self, from: Data(current.inputJSON.utf8))
                    let actorLabel = useSnapshotActor ? input.actorLabel : "queued-job:\(id.uuidString)"
                    let audit = try AuditEvent(organizationID: current.organizationID, organizationLabel: try await Organization.find(current.organizationID, on: tx)?.slug,
                        actorID: actorLabel == nil ? nil : actorID, actorLabel: actorLabel,
                        action: problem.status == 403 ? "package.publish.denied" : "package.publish.rejected",
                        subject: "\(current.scope)/\(current.name)@\(current.version)", detail: "http=\(problem.status)",
                        outcome: problem.status == 403 ? .denied : .failure)
                    audit.ip = input.clientIP
                    try await audit.create(on: tx)
                }
                try await current.update(on: tx)
            }
        }
        try await PublishJobs.cleanup(id, database: database, store: store)
    }
}

/// Uses the same S3 configuration and lifecycle as HTTP publication; no new credentials.
public func asyncPublishJobs(_ app: Application) throws -> [any ScheduledJob] {
    try configureArtifactStorage(app)
    guard let store = app.artifactStoreFactory?(Request(application: app, method: .GET, url: "/", on: app.eventLoopGroup.next())) else { return [] }
    let trustedPublishing = Environment.get("TRUSTED_PUBLISHING_ENABLED") == "true" &&
        !OutboundPolicy.noOutbound(Environment.get("REGISTRY_NO_OUTBOUND"))
    return [AsyncPublishJob(database: app.db, store: store, limits: app.publishQueueLimits,
                            allowTrustedPublishing: trustedPublishing, registryCAProvider: app.registryCAProvider)]
}
