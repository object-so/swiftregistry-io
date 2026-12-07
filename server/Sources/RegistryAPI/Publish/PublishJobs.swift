import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

/// Snapshot of already authorized inputs, never credentials. Final publication rechecks ownership and signing policy.
struct QueuedPublishInput: Codable, Sendable {
    let organizationID: UUID
    let tokenID: UUID?
    let serviceAccountID: UUID?
    let serviceCredentialID: UUID?
    let trustedPublishingCredentialID: UUID?
    let actorID: UUID?
    let actorLabel: String?
    let organizationLabel: String?
    let metadata: String?
    let visibility: String
    let signatureFormat: String?
    let archiveSignature: Data?
    let metadataSignature: Data?
    let clientIP: String?
    let archiveChecksum: String

    init(identity: PublishIdentity, metadata: ReleaseMetadata?, visibility: PackageVisibility,
         signature: PublishSignature?, archive: [UInt8], clientIP: String?) throws {
        guard let org = identity.organizationID else { throw PublishStoreError.organizationRequired }
        tokenID = identity.tokenID
        serviceAccountID = identity.serviceAccountID; serviceCredentialID = identity.serviceCredentialID
        trustedPublishingCredentialID = identity.trustedPublishingCredentialID
        organizationID = org; actorID = identity.userID; actorLabel = identity.actorLabel
        organizationLabel = identity.organizationLabel; self.metadata = metadata?.rawJSON
        self.visibility = visibility.rawValue; signatureFormat = signature?.format
        archiveSignature = signature?.archive; metadataSignature = signature?.metadata
        self.clientIP = clientIP; archiveChecksum = SourceArchiveChecksum.sha256Hex(archive)
    }
    var identity: PublishIdentity {
        PublishIdentity(tokenID: tokenID, userID: actorID, organizationID: organizationID,
                        serviceAccountID: serviceAccountID, serviceCredentialID: serviceCredentialID,
                        trustedPublishingCredentialID: trustedPublishingCredentialID, actorLabel: actorLabel,
                        organizationLabel: organizationLabel, scopes: trustedPublishingCredentialID == nil ? [.packagePublish] : [])
    }
}

struct PublishQueueLimits: Sendable {
    var organization = 20
    var total = 200
    var concurrency = 2
    var attempts = 3
    var staleAfter: TimeInterval = 900
    var retention: TimeInterval = 86_400
    static let retryAfter = "60"
}
private struct PublishQueueLimitsKey: StorageKey { typealias Value = PublishQueueLimits }
extension Application {
    var publishQueueLimits: PublishQueueLimits {
        get { storage[PublishQueueLimitsKey.self] ?? .init() }
        set { storage[PublishQueueLimitsKey.self] = newValue }
    }
}

enum PublishJobs {
    static func sql(_ db: any Database) throws -> any SQLDatabase {
        guard let sql = db as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
        return sql
    }
    /// Shared with synchronous final persistence: active queue admission and synchronous commits cannot race.
    static func lock(_ db: any Database) async throws {
        try await sql(db).raw("SELECT pg_advisory_xact_lock(hashtext('publish-queue'))").run()
    }
    /// Retaining staging_key schedules repeatable cleanup by AsyncPublishJob's terminal-row reaper.
    static func cancelQueued(tokenID: UUID, organizationID: UUID, on db: any Database) async throws {
        try await sql(db).raw("""
            UPDATE publish_jobs SET state = 'canceled', lease = NULL, updated_at = now()
            WHERE organization_id = \(bind: organizationID) AND state = 'queued'
              AND lower(CAST(input_json AS jsonb)->>'tokenID') = \(bind: tokenID.uuidString.lowercased())
            """).run()
    }

    static func boot(routes: any RoutesBuilder) throws {
        let authenticated = routes.grouped(AuthGuard(require: .packagePublish, allowBasic: true, allowTrustedPublishing: true))
        authenticated.get("publish-jobs", ":jobID", use: status)
        authenticated.delete("publish-jobs", ":jobID", use: cancel)
    }
    static func accepted(location: String? = nil) -> Response {
        let response = Response(status: .accepted)
        response.headers.replaceOrAdd(name: .retryAfter, value: PublishQueueLimits.retryAfter)
        response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
        if let location { response.headers.replaceOrAdd(name: .location, value: location) }
        return response
    }
    static func enqueue(_ req: Request, coordinates: PublishCoordinates, identity: PublishIdentity,
                        archive: [UInt8], metadata: ReleaseMetadata?, signature: PublishSignature?,
                        visibility: PackageVisibility, base: String) async throws -> Response {
        guard let store = req.artifactStore else { throw RegistryAbort(.internalServerError(instance: req.url.path)) }
        let input = try QueuedPublishInput(identity: identity, metadata: metadata, visibility: visibility,
                                          signature: signature, archive: archive, clientIP: AuthGuard.clientIP(req))
        let id = UUID(), now = Date(), limits = req.application.publishQueueLimits
        let staging = "publish-staging/\(id.uuidString.lowercased()).zip"
        let location = base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/publish-jobs/\(id.uuidString.lowercased())"
        // Persist first (not ready): interrupted/late uploads always have a durable cleanup owner.
        try await req.db.transaction { tx in
            try await lock(tx)
            do {
                _ = try await PublishAuthorization.package(coordinates, identity: identity, on: tx, locking: true)
                try await FluentPublishStore(database: tx).reserve(coordinates, identity: identity)
            }
            catch let error as PublishStoreError { throw RegistryAbort(PublishController.problem(for: error, instance: req.url.path)) }
            let active = PublishJob.query(on: tx).filter(\.$state ~~ ["queued", "processing"])
            let total = try await active.count()
            let organization = try await PublishJob.query(on: tx).filter(\.$state ~~ ["queued", "processing"])
                .filter(\.$organizationID == input.organizationID).count()
            guard total < limits.total, organization < limits.organization else {
                throw Abort(.serviceUnavailable, headers: ["Retry-After": PublishQueueLimits.retryAfter])
            }
            let job = PublishJob()
            job.id = id; job.organizationID = input.organizationID; job.actorID = input.actorID
            job.scope = coordinates.scope.value; job.name = coordinates.name.value
            job.version = coordinates.version.precedenceDescription; job.state = "queued"
            job.inputJSON = String(decoding: try JSONEncoder().encode(input), as: UTF8.self)
            job.releaseURL = RegistryURLBuilder.releaseURL(base: base, scope: job.scope, name: job.name, version: job.version)
            job.stagingKey = staging; job.attempts = 0; job.ready = false
            job.availableAt = now; job.createdAt = now; job.updatedAt = now; job.expiresAt = now.addingTimeInterval(limits.retention)
            try await job.create(on: tx)
        }
        do {
            try await store.put(storageKey: staging, bytes: archive, contentType: "application/zip")
            try await sql(req.db).raw("UPDATE publish_jobs SET ready = true, updated_at = now() WHERE id = \(bind: id) AND state = 'queued'").run()
        } catch {
            // Retain the key for delayed PUT outcomes; the reaper waits staleAfter before cleanup.
            try await sql(req.db).raw("UPDATE publish_jobs SET state = 'failed', problem_json = \(bind: String(decoding: JSONEncoder().encode(RegistryProblem.internalServerError(instance: req.url.path)), as: UTF8.self)), updated_at = now() WHERE id = \(bind: id)").run()
            throw RegistryAbort(.internalServerError(instance: req.url.path))
        }
        return accepted(location: location)
    }
    static func owned(_ req: Request, on db: any Database, locking: Bool = false) async throws -> PublishJob {
        guard let identity = req.publishIdentity, let org = identity.organizationID,
              let id = req.parameters.get("jobID", as: UUID.self),
              let job = try await PublishJob.find(id, on: db), job.organizationID == org else {
            throw RegistryAbort(.notFound(instance: req.url.path))
        }
        if let credentialID = identity.trustedPublishingCredentialID,
           try JSONDecoder().decode(QueuedPublishInput.self, from: Data(job.inputJSON.utf8)).trustedPublishingCredentialID != credentialID {
            throw RegistryAbort(.notFound(instance: req.url.path))
        }
        let coordinates = PublishCoordinates(scope: try Scope(job.scope), name: try PackageName(job.name), version: try SemanticVersion(job.version))
        do { _ = try await PublishAuthorization.package(coordinates, identity: identity, on: db, locking: locking) }
        catch let error as RegistryAbort {
            guard [401, 403].contains(error.problem.status) else { throw error }
            throw RegistryAbort(.notFound(instance: req.url.path))
        } catch let error as PublishStoreError {
            switch error {
            case .scopeForbidden, .organizationRequired: throw RegistryAbort(.notFound(instance: req.url.path))
            default: throw error
            }
        }
        return job
    }
    static func status(_ req: Request) async throws -> Response {
        let job = try await owned(req, on: req.db)
        let response: Response
        switch job.state {
        case "queued", "processing": response = accepted()
        case "succeeded":
            response = Response(status: .movedPermanently)
            response.headers.replaceOrAdd(name: .location, value: job.releaseURL)
        case "failed":
            guard let json = job.problemJSON else { throw RegistryAbort(.internalServerError(instance: req.url.path)) }
            response = ProblemErrorMiddleware.makeResponse(try JSONDecoder().decode(RegistryProblem.self, from: Data(json.utf8)))
        default:
            // §4.6.3 permits cancellation without specifying its status representation. 410 distinguishes a retained tombstone.
            response = ProblemErrorMiddleware.makeResponse(.gone(detail: "게시가 취소되었습니다.", instance: req.url.path))
        }
        response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
        return response
    }
    static func cancel(_ req: Request) async throws -> Response {
        let id = try await req.db.transaction { tx in
            try await lock(tx)
            let candidate = try await owned(req, on: tx)
            let id = try candidate.requireID()
            try await sql(tx).raw("SELECT id FROM publish_jobs WHERE id = \(bind: id) FOR UPDATE").run()
            let job = try await owned(req, on: tx, locking: true)
            guard job.state == "queued", job.ready else { throw RegistryAbort(.conflict(instance: req.url.path)) }
            job.state = "canceled"; job.updatedAt = Date()
            try await job.update(on: tx)
            return id
        }
        guard let store = req.artifactStore else { throw RegistryAbort(.internalServerError(instance: req.url.path)) }
        try await cleanup(id, database: req.db, store: store)
        return Response(status: .noContent)
    }
    static func cleanup(_ id: UUID, database: any Database, store: any ArtifactStore) async throws {
        guard let job = try await PublishJob.find(id, on: database),
              !["queued", "processing"].contains(job.state), let key = job.stagingKey else { return }
        try await store.deleteStaging(storageKey: key)
        try await sql(database).raw("UPDATE publish_jobs SET staging_key = NULL WHERE id = \(bind: id) AND staging_key = \(bind: key)").run()
    }
}

/// Preserve temporary provenance without exposing storage errors to clients.
struct TemporaryPublishFailure: Error, Sendable {
    let problem: RegistryProblem
}
