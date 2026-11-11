import Fluent
import Foundation
import RegistryCore

struct FluentSigningStore: SigningManaging {
    let database: any Database
    var validation = SigningValidation()
    var clientIP: String? = nil

    func requireAccess(org: UUID, caller: UUID, write: Bool) async throws {
        try await database.transaction { tx in try await Self.authorize(tx, org: org, caller: caller, write: write) }
    }

    func createCertificate(org: UUID, caller: UUID, input: SigningCertificateInput) async throws -> (response: SigningCertificateResponse, replaced: Bool) {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, write: true)
            let (certificates, roots) = try await Self.material(tx, org: org)
            let (signer, result) = try await validation.verify(pem: input.pem, kind: input.kind,
                                                               material: .init(certificates: certificates, roots: roots))
            if let existing = certificates.first(where: { $0.fingerprint == signer.fingerprint }) {
                // 같은 서명자: 묶음(중간 인증서)만 바꾼다. 종류를 바꾸거나 같은 묶음을 다시 올리는 것은 충돌이다.
                guard existing.kind == input.kind, existing.pem != input.pem else { throw SigningStoreError.conflict }
                existing.pem = input.pem
                try await existing.update(on: tx)
                try await recordAudit(on: tx, org: org, caller: caller, subject: existing.fingerprint, action: "signing.certificate.bundle_replaced")
                return (try SigningCertificateResponse(existing, signer: signer, result: result), true)
            }
            guard certificates.count < validation.maxCertificatesPerOrganization else { throw SigningStoreError.limitExceeded }
            let model = SigningCertificateRecord(organizationID: org, signer: signer, pem: input.pem)
            do { try await model.create(on: tx) }
            catch {
                if FluentTokenStore.isUniqueViolation(error) { throw SigningStoreError.conflict }
                throw error
            }
            if model.status == "revoked" {
                let siblings = certificates.filter { $0.publicKeyFingerprint == model.publicKeyFingerprint }.compactMap(\.id)
                let revocation = try await SigningCertificateRevocation.query(on: tx).filter(\.$certificate.$id ~~ siblings).first()
                try await SigningCertificateRevocation(certificateID: model.requireID(), reason: revocation?.reason ?? "inherited key revocation",
                    revokedAt: revocation?.revokedAt ?? Date()).create(on: tx)
            }
            try await recordAudit(on: tx, org: org, caller: caller, subject: model.fingerprint, action: "signing.certificate.created")
            return (try SigningCertificateResponse(model, signer: signer, result: result), false)
        }
    }

    func certificates(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningCertificateResponse] {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller)
            let (certificates, roots) = try await Self.material(tx, org: org)
            let selected = certificates.filter { id == nil || $0.id == id }
            if id != nil, selected.isEmpty { throw SigningStoreError.notFound }
            // 키별 상태와 신뢰 루트는 요청 한 번에 한 번만 만든다(행마다 전체를 다시 훑지 않는다).
            let material = try SigningValidation.Material(certificates: certificates, roots: roots)
            var responses: [SigningCertificateResponse] = []
            for model in selected {
                let (signer, result) = try await validation.verify(pem: model.pem, kind: model.kind, material: material)
                var response = try SigningCertificateResponse(model, signer: signer, result: result)
                let pending = try await SigningCertificateRequest.query(on: tx).filter(\.$certificate.$id == model.requireID()).filter(\.$status == .pending).first()
                if pending != nil, model.status != "revoked" { response.approvalStatus = "pending" }
                if id != nil {
                    let signatures = try await ReleaseSignatureRecord.query(on: tx).filter(\.$signerFingerprint == model.fingerprint).with(\.$release).all()
                    for signature in signatures {
                        guard let package = try await RegistryCore.Package.find(signature.release.$package.id, on: tx),
                              let scope = try await PackageScope.find(package.$scope.id, on: tx), scope.$organization.id == org,
                              try await Self.canReadPackage(tx, org: org, caller: caller, package: package) else { continue }
                        response.signedReleases.append(.init(scope: scope.name, name: package.name, version: signature.release.version))
                    }
                }
                responses.append(response)
            }
            return responses
        }
    }

    func updateCertificate(org: UUID, caller: UUID, id: UUID, status: String) async throws -> SigningCertificateResponse {
        if status == "revoked" {
            try await revoke(org: org, caller: caller, id: id, reason: "owner revocation")
            guard let response = try await certificates(org: org, caller: caller, id: id).first else { throw SigningStoreError.notFound }
            return response
        }
        return try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, write: true)
            guard SigningCertificateStatus(rawValue: status) != nil else { throw SigningStoreError.invalidInput }
            let (certificates, roots) = try await Self.material(tx, org: org)
            guard let model = certificates.first(where: { $0.id == id }) else { throw SigningStoreError.notFound }
            guard !certificates.contains(where: { $0.publicKeyFingerprint == model.publicKeyFingerprint && $0.status == "revoked" }) else { throw SigningStoreError.conflict }
            if status == SigningCertificateStatus.active.rawValue {
                let siblingIDs = certificates.filter { $0.publicKeyFingerprint == model.publicKeyFingerprint }.compactMap(\.id)
                let pending = try await SigningCertificateRequest.query(on: tx)
                    .filter(\.$certificate.$id ~~ siblingIDs).filter(\.$status == .pending).first()
                guard pending == nil else { throw SigningStoreError.conflict }
            }
            // 상태는 키 단위다: 같은 키의 모든 행을 함께 바꾼다. 한 행만 바꾸면 다른 행에 남은 제한이 조회에서 계속
            // 이기므로 `active` 로 되돌릴 수 없고, 어느 행이 제한을 쥐고 있는지도 알 수 없다.
            for sibling in certificates where sibling.publicKeyFingerprint == model.publicKeyFingerprint {
                sibling.status = status
                try await sibling.update(on: tx)
            }
            let (signer, result) = try await validation.verify(pem: model.pem, kind: model.kind,
                                                               material: .init(certificates: certificates, roots: roots))
            try await recordAudit(on: tx, org: org, caller: caller, subject: model.fingerprint, action: "signing.certificate.status_changed", detail: status)
            return try SigningCertificateResponse(model, signer: signer, result: result)
        }
    }

    func createCertificateRequest(org: UUID, caller: UUID, input: SigningCertificateInput) async throws -> SigningCertificateRequestResponse {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, write: true)
            guard input.pem.utf8.count <= SigningValidation.maxCertificateBytes, !input.pem.contains("PRIVATE KEY") else {
                throw SigningStoreError.invalidInput
            }
            let (certificates, roots) = try await Self.material(tx, org: org)
            guard certificates.count < validation.maxCertificatesPerOrganization else { throw SigningStoreError.limitExceeded }
            let (signer, _) = try await validation.verify(pem: input.pem, kind: input.kind,
                material: .init(certificates: certificates, roots: roots))
            guard PackageSignatureVerifier.supportsSigningKey(signer.certificate) else { throw SigningStoreError.invalidInput }
            guard !certificates.contains(where: { $0.publicKeyFingerprint == signer.publicKeyFingerprint }) else { throw SigningStoreError.conflict }
            // Persist certificate blocks only, without any surrounding input text.
            let pem = try CertificateVerifier.certificates(pemBundle: input.pem).map { try $0.serializeAsPEM().pemString }.joined(separator: "\n")
            let certificate = SigningCertificateRecord(organizationID: org, signer: signer, pem: pem)
            certificate.status = SigningCertificateStatus.blocked.rawValue
            try await certificate.create(on: tx)
            let request = SigningCertificateRequest(certificateID: try certificate.requireID())
            try await request.create(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, subject: request.requireID().uuidString,
                action: "signing.certificate_request.created", detail: certificate.publicKeyFingerprint)
            return try SigningCertificateRequestResponse(request, certificate: certificate)
        }
    }

    func certificateRequests(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningCertificateRequestResponse] {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, write: true)
            let certificates = try await SigningCertificateRecord.query(on: tx).filter(\.$organization.$id == org).all()
            let byID = Dictionary(uniqueKeysWithValues: try certificates.map { (try $0.requireID(), $0) })
            let query = SigningCertificateRequest.query(on: tx).filter(\.$certificate.$id ~~ Array(byID.keys))
            if let id { query.filter(\.$id == id) }
            let requests = try await query.sort(\.$createdAt, .descending).sort(\.$id).all()
            if id != nil, requests.isEmpty { throw SigningStoreError.notFound }
            return try requests.map { request in
                guard let certificate = byID[request.$certificate.id] else { throw SigningStoreError.notFound }
                return try SigningCertificateRequestResponse(request, certificate: certificate)
            }
        }
    }

    func decideCertificateRequest(org: UUID, caller: UUID, id: UUID, decision: SigningApprovalStatus) async throws -> SigningCertificateRequestResponse {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, write: true)
            let (certificates, roots) = try await Self.material(tx, org: org)
            let certificateIDs = certificates.compactMap(\.id)
            guard let request = try await SigningCertificateRequest.query(on: tx).filter(\.$id == id)
                .filter(\.$certificate.$id ~~ certificateIDs).first(),
                let certificate = certificates.first(where: { $0.id == request.$certificate.id }) else { throw SigningStoreError.notFound }
            guard decision != .pending else { throw SigningStoreError.invalidInput }
            if request.status != .pending {
                guard request.status == decision else { throw SigningStoreError.conflict }
                return try SigningCertificateRequestResponse(request, certificate: certificate)
            }
            let siblings = certificates.filter { $0.publicKeyFingerprint == certificate.publicKeyFingerprint }
            if decision == .approved {
                guard !siblings.contains(where: { $0.status == SigningCertificateStatus.revoked.rawValue }) else { throw SigningStoreError.conflict }
                let otherKeys = certificates.filter { $0.publicKeyFingerprint != certificate.publicKeyFingerprint }
                let (signer, result) = try await validation.verify(pem: certificate.pem, kind: certificate.kind,
                    material: .init(certificates: otherKeys, roots: roots))
                guard result.isAccepted, RegistryCA.supportsSigningKey(signer.certificate),
                      signer.fingerprint == certificate.fingerprint, signer.publicKeyFingerprint == certificate.publicKeyFingerprint else {
                    throw SigningStoreError.invalidInput
                }
            }
            for sibling in siblings {
                if decision == .approved { sibling.status = SigningCertificateStatus.active.rawValue }
                else if sibling.status != SigningCertificateStatus.revoked.rawValue { sibling.status = SigningCertificateStatus.blocked.rawValue }
                try await sibling.update(on: tx)
            }
            request.status = decision
            request.decidedAt = Date()
            try await request.update(on: tx)
            let action = decision == .approved ? "signing.certificate_request.approved" : "signing.certificate_request.rejected"
            try await recordAudit(on: tx, org: org, caller: caller, subject: request.requireID().uuidString,
                action: action, detail: certificate.publicKeyFingerprint)
            return try SigningCertificateRequestResponse(request, certificate: certificate)
        }
    }

    func createTrustRoot(org: UUID, caller: UUID, input: SigningTrustRootInput) async throws -> SigningTrustRootResponse {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, write: true)
            let model = try SigningTrustRootRecord(organizationID: org, root: input.root())
            guard try await SigningTrustRootRecord.query(on: tx).filter(\.$organization.$id == org).count()
                < validation.maxTrustRootsPerOrganization else { throw SigningStoreError.limitExceeded }
            do { try await model.create(on: tx) }
            catch {
                if FluentTokenStore.isUniqueViolation(error) { throw SigningStoreError.conflict }
                throw error
            }
            try await recordAudit(on: tx, org: org, caller: caller, subject: model.fingerprint, action: "signing.trust_root.created", detail: model.name)
            return try SigningTrustRootResponse(model)
        }
    }

    func trustRoots(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningTrustRootResponse] {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller)
            let query = SigningTrustRootRecord.query(on: tx).filter(\.$organization.$id == org).sort(\.$name)
            if let id { query.filter(\.$id == id) }
            let roots = try await query.all()
            if id != nil, roots.isEmpty { throw SigningStoreError.notFound }
            return try roots.map(SigningTrustRootResponse.init)
        }
    }

    func deleteTrustRoot(org: UUID, caller: UUID, id: UUID) async throws -> SigningTrustRootResponse {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, write: true)
            guard let model = try await SigningTrustRootRecord.query(on: tx).filter(\.$organization.$id == org)
                .filter(\.$id == id).first() else { throw SigningStoreError.notFound }
            let response = try SigningTrustRootResponse(model)
            try await model.delete(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, subject: response.fingerprint, action: "signing.trust_root.deleted", detail: response.name)
            return response
        }
    }

    func signingPolicy(org: UUID, caller: UUID, scope: String, name: String) async throws -> AllowedSignerPolicy? {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller)
            let package = try await Self.package(tx, org: org, caller: caller, scope: scope, name: name)
            return try await PackageSigningPolicyRecord.query(on: tx).filter(\.$package.$id == package.requireID()).first()?.policy()
        }
    }

    func updateSigningPolicy(org: UUID, caller: UUID, scope: String, name: String, input: SigningPolicyInput) async throws -> AllowedSignerPolicy {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, write: true)
            let package = try await Self.package(tx, org: org, caller: caller, scope: scope, name: name)
            let policy = try input.policy()
            let packageID = try package.requireID()
            if let model = try await PackageSigningPolicyRecord.query(on: tx).filter(\.$package.$id == packageID).first() {
                try model.replace(with: policy)
                try await model.update(on: tx)
            } else {
                try await PackageSigningPolicyRecord(packageID: packageID, policy: policy).create(on: tx)
            }
            try await recordAudit(on: tx, org: org, caller: caller, subject: "\(try Scope(scope).value)/\(try PackageName(name).value)",
                                  action: "signing.policy.updated", detail: SigningPolicyInput(policy).auditDetail)
            return policy
        }
    }

    func deleteSigningPolicy(org: UUID, caller: UUID, scope: String, name: String) async throws -> AllowedSignerPolicy? {
        try await database.transaction { tx in
            try await Self.authorize(tx, org: org, caller: caller, write: true)
            let package = try await Self.package(tx, org: org, caller: caller, scope: scope, name: name)
            guard let model = try await PackageSigningPolicyRecord.query(on: tx).filter(\.$package.$id == package.requireID()).first() else { return nil }
            let policy = try model.policy()
            try await model.delete(on: tx)
            try await recordAudit(on: tx, org: org, caller: caller, subject: "\(try Scope(scope).value)/\(try PackageName(name).value)",
                                  action: "signing.policy.deleted", detail: SigningPolicyInput(policy).auditDetail)
            return policy
        }
    }

    func recordAudit(on tx: any Database, org: UUID, caller: UUID, subject: String,
                             action: String, detail: String? = nil) async throws {
        guard let organization = try await Organization.find(org, on: tx),
              let actor = try await User.find(caller, on: tx) else { throw SigningStoreError.notFound }
        let event = try AuditEvent(organizationID: org, organizationLabel: organization.slug,
                                   actorID: caller, actorLabel: actor.email, action: action,
                                   subject: subject, detail: detail, outcome: .success)
        event.ip = clientIP
        try await event.create(on: tx)
    }

    static func canReadPackage(_ tx: any Database, org: UUID, caller: UUID, package: RegistryCore.Package) async throws -> Bool {
        if package.visibility == .public { return true }
        return try await PackageAuthorization(database: tx).allows(.user(userID: caller, organizationID: org),
                                                                   packageID: package.requireID(), required: .packageRead)
    }

    static func package(_ tx: any Database, org: UUID, caller: UUID, scope: String, name: String) async throws -> RegistryCore.Package {
        let identifier: PackageIdentifier
        do { identifier = try PackageIdentifier(scope: Scope(scope), name: PackageName(name)) }
        catch { throw SigningStoreError.invalidInput }
        guard let scope = try await PackageScope.query(on: tx).filter(\.$organization.$id == org)
            .filter(\.$name == identifier.scope.value).first(),
              let package = try await RegistryCore.Package.query(on: tx).filter(\.$scope.$id == scope.requireID())
            .filter(\.$name == identifier.name.value).first(),
              try await canReadPackage(tx, org: org, caller: caller, package: package) else { throw SigningStoreError.notFound }
        return package
    }

    func releaseSignature(org: UUID, caller: UUID, scope: String, name: String, version: String) async throws -> ReleaseSignatureResponse {
        try await database.transaction { tx in
            // 권한 확인이 먼저다. 좌표를 먼저 해석하면 멤버가 아닌 호출자에게 404 대신 422 가 나가, 조직의 존재와
            // 입력 형식에 대한 응답이 권한 없이 갈린다.
            try await Self.authorize(tx, org: org, caller: caller)
            let identifier: PackageIdentifier
            let releaseVersion: SemanticVersion
            do {
                identifier = try PackageIdentifier(scope: Scope(scope), name: PackageName(name))
                releaseVersion = try SemanticVersion(version)
            } catch { throw SigningStoreError.invalidInput }
            let package = try await Self.package(tx, org: org, caller: caller,
                                                 scope: identifier.scope.value, name: identifier.name.value)
            guard let release = try await Release.query(on: tx).filter(\.$package.$id == package.requireID())
                .filter(\.$version == releaseVersion.precedenceDescription).first() else { throw SigningStoreError.notFound }
            let signature = try await ReleaseSignatureRecord.query(on: tx).filter(\.$release.$id == release.requireID()).first()
            return ReleaseSignatureResponse(signature)
        }
    }

    static func material(_ tx: any Database, org: UUID) async throws -> ([SigningCertificateRecord], [SigningTrustRootRecord]) {
        let certificates = try await SigningCertificateRecord.query(on: tx).filter(\.$organization.$id == org).sort(\.$createdAt).all()
        let roots = try await SigningTrustRootRecord.query(on: tx).filter(\.$organization.$id == org).sort(\.$name).all()
        return (certificates, roots)
    }

    static func authorize(_ tx: any Database, org: UUID, caller: UUID, write: Bool = false) async throws {
        if write {
            // owner 집합 잠금은 인증서 업로드·키 상태·루트 변경도 서로 직렬화한다.
            do { _ = try await FluentOrgStore.authorizeOwnerLocked(tx, org: org, caller: caller) }
            catch OrgStoreError.notFound { throw SigningStoreError.notFound }
        } else {
            guard try await Membership.query(on: tx).filter(\.$organization.$id == org)
                .filter(\.$user.$id == caller).first() != nil else { throw SigningStoreError.notFound }
        }
    }
}
