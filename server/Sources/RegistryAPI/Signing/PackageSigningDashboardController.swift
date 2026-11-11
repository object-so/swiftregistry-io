import Fluent
import Foundation
import RegistryCore
import SQLKit
import Vapor

/// s5b 관리 경로. 세션과 CSRF는 기존 관리 API 미들웨어를 공유한다.
struct PackageSigningDashboardController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let org = routes.grouped(SessionGuard()).grouped("api", "orgs", ":id")
        org.on(.PATCH, "packages", ":scope", ":name", "visibility", body: .stream, use: visibility)
        org.get("packages", ":scope", ":name", use: packageDetail)
        org.on(.POST, "signing", "csr", body: .stream, use: issue)
        org.on(.POST, "signing", "trust-roots", "registry-ca", body: .stream, use: approveCA)
        org.on(.POST, "signing", "certificates", ":certificateId", "revoke", body: .stream, use: revoke)
        routes.get("api", "signing", "crl", use: crl)
    }

    private func perform(_ req: Request, owner: Bool = true,
        operation: (FluentSigningStore, UUID, UUID) async throws -> Response) async throws -> Response {
        let org = try OrgController.uuidParam(req, "id")
        let caller = try OrgController.actor(req).userID
        let store = FluentSigningStore(database: req.db, clientIP: AuthGuard.clientIP(req))
        do {
            try await store.requireAccess(org: org, caller: caller, write: owner)
            return try await operation(store, org, caller)
        } catch let error as SigningStoreError {
            switch error {
            case .notFound: throw RegistryAbort(.notFound(instance: req.url.path))
            case .conflict: throw RegistryAbort(.conflict(detail: "현재 상태와 요청이 충돌합니다.", instance: req.url.path))
            case .invalidInput, .limitExceeded: throw RegistryAbort(.unprocessableEntity(detail: "입력이 유효하지 않거나 한도를 초과했습니다.", instance: req.url.path))
            }
        } catch PublishStoreError.planLimitExceeded {
            throw RegistryAbort(.forbidden(detail: "요금제 한도", instance: req.url.path))
        } catch RegistryCA.Failure.unavailable {
            throw RegistryAbort(.serviceUnavailable(detail: "서명 CA 발급 기능을 사용할 수 없습니다.", instance: req.url.path))
        } catch RegistryCA.Failure.invalidConfiguration {
            throw RegistryAbort(.serviceUnavailable(detail: "서명 CA 발급 기능을 사용할 수 없습니다.", instance: req.url.path))
        } catch is RegistryCA.Failure {
            throw RegistryAbort(.unprocessableEntity(detail: "CSR 서명 또는 키가 유효하지 않습니다. P-256 키를 사용하세요.", instance: req.url.path))
        }
    }

    func visibility(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let input = try await SigningController.decode(PackageVisibilityInput.self, req, maxBytes: 1024)
            let result = try await store.changeVisibility(org: org, caller: caller,
                scope: req.parameters.require("scope"), name: req.parameters.require("name"), input: input)
            return try SigningController.response(result)
        }
    }
    func packageDetail(_ req: Request) async throws -> Response {
        try await perform(req, owner: false) { store, org, caller in
            try await SigningController.response(store.packageDetail(org: org, caller: caller,
                scope: req.parameters.require("scope"), name: req.parameters.require("name")))
        }
    }
    func issue(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let input = try await SigningController.decode(CSRInput.self, req)
            let ca = try Self.ca(req)
            return try await SigningController.response(store.issue(org: org, caller: caller, csrPEM: input.csrPEM, ca: ca), status: .created)
        }
    }
    func approveCA(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let ca = try Self.ca(req)
            return try await SigningController.response(store.approveCA(org: org, caller: caller, ca: ca), status: .created)
        }
    }
    func revoke(_ req: Request) async throws -> Response {
        try await perform(req) { store, org, caller in
            let input = try await SigningController.decode(RevocationInput.self, req, maxBytes: 2048)
            try await store.revoke(org: org, caller: caller, id: OrgController.uuidParam(req, "certificateId"), reason: input.reason)
            let response = Response(status: .noContent)
            response.headers.replaceOrAdd(name: .cacheControl, value: "private, no-store")
            return response
        }
    }
    func crl(_ req: Request) async throws -> Response {
        let rows = try await SigningCertificateRevocation.query(on: req.db).with(\.$certificate).sort(\.$revokedAt).all()
        // 공개 CRL에는 레지스트리 CA가 발급한 인증서만 싣는다. 해석할 수 없는 행은 건너뛴다.
        let issuers = Set(((try? Self.ca(req)).map { [$0.certificate] + $0.previousCertificates } ?? []).map { String(describing: $0.subject) })
        let values = rows.compactMap { row -> CRLEntry? in
            guard let metadata = try? CertificateMetadata(pem: row.certificate.pem), issuers.contains(metadata.issuer),
                  let revokedAt = TokenController.iso8601(row.revokedAt) else { return nil }
            return CRLEntry(serial: metadata.serial, issuer: metadata.issuer, revokedAt: revokedAt, reason: row.reason)
        }
        let response = Response(status: .ok)
        try response.content.encode(values)
        response.headers.replaceOrAdd(name: .cacheControl, value: "no-store")
        return response
    }
    static func ca(_ req: Request) throws -> RegistryCA {
        do { return try req.application.registryCAProvider() }
        catch { throw RegistryAbort(.serviceUnavailable(detail: "서명 CA 발급 기능을 사용할 수 없습니다.", instance: req.url.path)) }
    }
}

struct RegistryCAProviderKey: StorageKey { typealias Value = @Sendable () throws -> RegistryCA }
extension Application {
    var registryCAProvider: @Sendable () throws -> RegistryCA {
        get { storage[RegistryCAProviderKey.self] ?? { try RegistryCA.load(environment: ProcessInfo.processInfo.environment) } }
        set { storage[RegistryCAProviderKey.self] = newValue }
    }
}
struct CSRInput: Content { let csrPEM: String }
struct RevocationInput: Content { let reason: String }
struct CRLEntry: Content { let serial: String; let issuer: String; let revokedAt: String; let reason: String }
struct PackageVisibilityInput: Content { let visibility: PackageVisibility; let confirmName: String }
struct PackageReleaseItem: Content, Sendable { let version: String; let isYanked: Bool; let signed: Bool }
struct PackageDetailResponse: Content, Sendable {
    let scope: String; let name: String; let visibility: PackageVisibility; let versions: [PackageReleaseItem]
}

extension FluentSigningStore {
    func changeVisibility(org: UUID, caller: UUID, scope: String, name: String, input: PackageVisibilityInput) async throws -> PackageDetailResponse {
        try await database.transaction { tx in
            guard let sql = tx as? any SQLDatabase else { throw BillingPersistenceError.sqlRequired }
            guard try await sql.raw("SELECT id FROM users WHERE id = \(bind: caller) FOR KEY SHARE").first() != nil else {
                throw SigningStoreError.notFound
            }
            // Same parent/owner -> organization order as final publication; the reverse can deadlock.
            try await Self.authorize(tx, org: org, caller: caller, write: true)
            try await sql.raw("SELECT id FROM organizations WHERE id = \(bind: org) FOR UPDATE").run()
            let package = try await Self.package(tx, org: org, caller: caller, scope: scope, name: name)
            let canonicalScope = try Scope(scope).value
            let identity = "\(canonicalScope).\(package.name)"
            guard input.confirmName == identity else { throw SigningStoreError.invalidInput }
            if package.visibility != input.visibility {
                if input.visibility == .private {
                    try await FluentPublishStore.checkEntitlement(on: tx, organizationID: org,
                        isPrivate: true, isNewPackage: true, incomingBytes: 0)
                }
                package.visibility = input.visibility
                try await package.update(on: tx)
                try await recordAudit(on: tx, org: org, caller: caller, subject: identity,
                    action: "package.visibility.changed", detail: input.visibility.rawValue)
            }
            return try await Self.detail(tx, package: package, scope: canonicalScope)
        }
    }
    func packageDetail(org: UUID, caller: UUID, scope: String, name: String) async throws -> PackageDetailResponse {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller)
            let package = try await Self.package(tx, org: org, caller: caller, scope: scope, name: name)
            return try await Self.detail(tx, package: package, scope: scope)
        }
    }
    private static func detail(_ tx: any Database, package: RegistryCore.Package, scope: String) async throws -> PackageDetailResponse {
        let releases = try await Release.query(on: tx).filter(\.$package.$id == package.requireID()).all()
        let signatures = try await ReleaseSignatureRecord.query(on: tx).filter(\.$release.$id ~~ releases.compactMap(\.id)).all()
        let signed = Set(signatures.map { $0.$release.id })
        let versions = releases.sorted {
            guard let lhs = try? SemanticVersion($0.version), let rhs = try? SemanticVersion($1.version) else { return $0.version > $1.version }
            return lhs > rhs
        }
        return PackageDetailResponse(scope: scope, name: package.name, visibility: package.visibility,
            versions: versions.map { .init(version: $0.version, isYanked: $0.isYanked, signed: $0.id.map(signed.contains) ?? false) })
    }
    func issue(org: UUID, caller: UUID, csrPEM: String, ca: RegistryCA) async throws -> SigningCertificateRequestResponse {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, write: true)
            guard let organization = try await Organization.find(org, on: tx) else { throw SigningStoreError.notFound }
            let (certificates, _) = try await Self.material(tx, org: org)
            guard certificates.count < validation.maxCertificatesPerOrganization else { throw SigningStoreError.limitExceeded }
            let issued = try ca.issue(csrPEM: csrPEM, orgSlug: organization.slug, orgName: organization.name, now: validation.now())
            let signer = try SigningCertificate(certificate: issued, kind: .publisherSignature) { _ in .blocked }
            guard !certificates.contains(where: { $0.publicKeyFingerprint == signer.publicKeyFingerprint }) else { throw SigningStoreError.conflict }
            let pem = try [issued, ca.certificate].map { try $0.serializeAsPEM().pemString }.joined(separator: "\n")
            let model = SigningCertificateRecord(organizationID: org, signer: signer, pem: pem)
            try await model.create(on: tx)
            let request = SigningCertificateRequest(certificateID: try model.requireID())
            try await request.create(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, subject: request.requireID().uuidString,
                action: "signing.certificate_request.created", detail: "registry-ca:\(try ca.id):\(ca.version)")
            return try SigningCertificateRequestResponse(request, certificate: model)
        }
    }
    func approveCA(org: UUID, caller: UUID, ca: RegistryCA) async throws -> [SigningTrustRootResponse] {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, write: true)
            var roots = try await SigningTrustRootRecord.query(on: tx).filter(\.$organization.$id == org).all()
            var responses: [SigningTrustRootResponse] = []
            for certificate in [ca.certificate] + ca.previousCertificates {
                let fingerprint = try CertificateVerifier.fingerprint(certificate)
                if let existing = roots.first(where: { $0.fingerprint == fingerprint }) {
                    responses.append(try .init(existing)); continue
                }
                guard roots.count < validation.maxTrustRootsPerOrganization else { throw SigningStoreError.limitExceeded }
                let root = try TrustRoot(name: "Registry CA \(fingerprint)", certificate: certificate)
                let model = SigningTrustRootRecord(organizationID: org, root: root)
                try await model.create(on: tx)
                roots.append(model); responses.append(try .init(model))
                try await recordAudit(on: tx, org: org, caller: caller, subject: fingerprint, action: "signing.trust_root.created", detail: root.name)
            }
            return responses
        }
    }
    func revoke(org: UUID, caller: UUID, id: UUID, reason: String) async throws {
        guard !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, reason.utf8.count <= 512,
              reason.rangeOfCharacter(from: .controlCharacters) == nil else { throw SigningStoreError.invalidInput }
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, write: true)
            let certificates = try await SigningCertificateRecord.query(on: tx).filter(\.$organization.$id == org).all()
            guard let certificate = certificates.first(where: { $0.id == id }) else { throw SigningStoreError.notFound }
            for sibling in certificates where sibling.publicKeyFingerprint == certificate.publicKeyFingerprint {
                let siblingID = try sibling.requireID()
                if try await SigningCertificateRevocation.query(on: tx).filter(\.$certificate.$id == siblingID).first() == nil {
                    try await SigningCertificateRevocation(certificateID: siblingID, reason: reason).create(on: tx)
                }
                sibling.status = "revoked"
                try await sibling.update(on: tx)
            }
            try await recordAudit(on: tx, org: org, caller: caller, subject: certificate.fingerprint, action: "signing.certificate.revoked", detail: reason)
        }
    }
}
