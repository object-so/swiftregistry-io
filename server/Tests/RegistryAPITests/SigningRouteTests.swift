import XCTVapor
import RegistryCore
@testable import RegistryAPI

final class SigningRouteTests: XCTestCase {
    static let org = UUID()
    static var root: String { "api/orgs/\(org)/signing" }

    actor Store: SigningManaging {
        var records: [SigningCertificateRecord] = []
        var roots: [SigningTrustRootRecord] = []
        let owner: Bool
        let validation: SigningValidation
        init(owner: Bool = true, validation: SigningValidation = .init(now: { SigningTestCertificates.time })) {
            self.owner = owner; self.validation = validation
        }
        func authorize(_ org: UUID, _ caller: UUID, write: Bool = false) throws {
            guard org == SigningRouteTests.org, caller == MirrorRouteTests.actorUserID, !write || owner else { throw SigningStoreError.notFound }
        }
        func requireAccess(org: UUID, caller: UUID, write: Bool) async throws { try authorize(org, caller, write: write) }
        func response(_ model: SigningCertificateRecord) async throws -> SigningCertificateResponse {
            let (signer, result) = try await validation.verify(pem: model.pem, kind: model.kind, material: .init(certificates: records, roots: roots))
            return try SigningCertificateResponse(model, signer: signer, result: result)
        }
        func createCertificate(org: UUID, caller: UUID, input: SigningCertificateInput) async throws -> (response: SigningCertificateResponse, replaced: Bool) {
            try authorize(org, caller, write: true)
            let (signer, _) = try await validation.verify(pem: input.pem, kind: input.kind, material: .init(certificates: records, roots: roots))
            if let existing = records.first(where: { $0.fingerprint == signer.fingerprint }) {
                guard existing.kind == input.kind, existing.pem != input.pem else { throw SigningStoreError.conflict }
                existing.pem = input.pem
                return (try await response(existing), true)
            }
            guard records.count < validation.maxCertificatesPerOrganization else { throw SigningStoreError.limitExceeded }
            let model = SigningCertificateRecord(organizationID: org, signer: signer, pem: input.pem)
            model.id = UUID(); records.append(model)
            return (try await response(model), false)
        }
        func certificates(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningCertificateResponse] {
            try authorize(org, caller)
            let selected = records.filter { id == nil || $0.id == id }
            if id != nil, selected.isEmpty { throw SigningStoreError.notFound }
            var values: [SigningCertificateResponse] = []
            for model in selected { values.append(try await response(model)) }
            return values
        }
        func updateCertificate(org: UUID, caller: UUID, id: UUID, status: String) async throws -> SigningCertificateResponse {
            try authorize(org, caller, write: true)
            guard SigningCertificateStatus(rawValue: status) != nil else { throw SigningStoreError.invalidInput }
            guard let model = records.first(where: { $0.id == id }) else { throw SigningStoreError.notFound }
            for sibling in records where sibling.publicKeyFingerprint == model.publicKeyFingerprint { sibling.status = status }
            return try await response(model)
        }
        func createTrustRoot(org: UUID, caller: UUID, input: SigningTrustRootInput) async throws -> SigningTrustRootResponse {
            try authorize(org, caller, write: true)
            let root = try input.root()
            guard !roots.contains(where: { $0.name == root.name || $0.fingerprint == root.fingerprint }) else { throw SigningStoreError.conflict }
            let model = SigningTrustRootRecord(organizationID: org, root: root); model.id = UUID(); roots.append(model)
            return try SigningTrustRootResponse(model)
        }
        func trustRoots(org: UUID, caller: UUID, id: UUID?) async throws -> [SigningTrustRootResponse] {
            try authorize(org, caller)
            let selected = roots.filter { id == nil || $0.id == id }
            if id != nil, selected.isEmpty { throw SigningStoreError.notFound }
            return try selected.map(SigningTrustRootResponse.init)
        }
        func deleteTrustRoot(org: UUID, caller: UUID, id: UUID) async throws -> SigningTrustRootResponse {
            try authorize(org, caller, write: true)
            guard let model = roots.first(where: { $0.id == id }) else { throw SigningStoreError.notFound }
            roots.removeAll { $0.id == id }
            return try SigningTrustRootResponse(model)
        }
        var policy: AllowedSignerPolicy?
        func policyPackage(org: UUID, caller: UUID, scope: String, name: String, write: Bool = false) throws {
            try authorize(org, caller, write: write)
            guard scope.lowercased() == "acme", name.lowercased() == "lib" else { throw SigningStoreError.notFound }
        }
        func signingPolicy(org: UUID, caller: UUID, scope: String, name: String) async throws -> AllowedSignerPolicy? {
            try policyPackage(org: org, caller: caller, scope: scope, name: name)
            return policy
        }
        func updateSigningPolicy(org: UUID, caller: UUID, scope: String, name: String, input: SigningPolicyInput) async throws -> AllowedSignerPolicy {
            try policyPackage(org: org, caller: caller, scope: scope, name: name, write: true)
            let value = try input.policy(); policy = value; return value
        }
        func deleteSigningPolicy(org: UUID, caller: UUID, scope: String, name: String) async throws -> AllowedSignerPolicy? {
            try policyPackage(org: org, caller: caller, scope: scope, name: name, write: true)
            let previous = policy; policy = nil; return previous
        }
        func releaseSignature(org: UUID, caller: UUID, scope: String, name: String, version: String) async throws -> ReleaseSignatureResponse {
            try authorize(org, caller)
            guard scope == "acme", name == "lib", version == "1.0.0" else { throw SigningStoreError.notFound }
            return ReleaseSignatureResponse()
        }
    }

    private func withApp(store: Store = Store(), authenticated: Bool = true,
                         _ body: (Application, CapturingAuditLog) async throws -> Void) async throws {
        let app = try await Application.make(.testing)
        let audit = CapturingAuditLog()
        RegistryRouting.installProblemRenderer(app)
        app.tokenHasher = MirrorRouteTests.testHasher()
        app.sessionStoreFactory = { _ in MirrorRouteTests.StubSession(actor: authenticated ? MirrorRouteTests.actor() : nil) }
        app.signingStoreFactory = { _ in store }; app.auditLogFactory = { _ in audit }
        do {
            try app.register(collection: SigningController())
            try await body(app, audit)
        } catch { try? await app.asyncShutdown(); throw error }
        try await app.asyncShutdown()
    }
    static func session(_ req: inout XCTHTTPRequest) {
        req.headers.cookie = HTTPCookies(dictionaryLiteral: (SessionCookie.name, .init(string: "swr_valid")))
        req.addCSRF(hasher: MirrorRouteTests.testHasher())
        req.headers.contentType = .json
    }
    @discardableResult
    private func upload(_ app: Application, pem: String, expected: String = "invalidChain") async throws -> UUID {
        var id: UUID?
        try await app.test(.POST, Self.root + "/certificates", beforeRequest: { req in
            Self.session(&req); try req.content.encode(SigningCertificateInput(pem: pem, kind: "publisherSignature"))
        }, afterResponse: { res async throws in
            XCTAssertEqual(res.status, .created)
            let result = try res.content.decode(SigningCertificateResponse.self)
            id = result.id; XCTAssertEqual(result.decision, expected)
            XCTAssertEqual(result.pem, pem); XCTAssertEqual(result.organizationID, Self.org)
            XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
        })
        return try XCTUnwrap(id)
    }
    private func patch(_ app: Application, id: UUID, status: String, expected: String) async throws {
        try await app.test(.PATCH, Self.root + "/certificates/\(id)", beforeRequest: { req in
            Self.session(&req); try req.content.encode(SigningCertificatePatch(status: status))
        }, afterResponse: { res async throws in
            XCTAssertEqual(res.status, .ok)
            XCTAssertEqual(try res.content.decode(SigningCertificateResponse.self).decision, expected)
        })
    }

    private static var policyPath: String { "api/orgs/\(org)/packages/acme/lib/signing-policy" }

    func testSigningPolicyRoundTripAndAudit() async throws {
        try await withApp { app, audit in
            try await app.test(.GET, Self.policyPath, beforeRequest: Self.session) { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertTrue(res.body.string.contains("\"policy\":null"))
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            }
            let fingerprint = String(repeating: "a", count: 64)
            for enforcement in ["reject", "warn"] {
                try await app.test(.PUT, Self.policyPath, beforeRequest: { req in
                    Self.session(&req)
                    try req.content.encode(SigningPolicyInput(requireSignature: true, enforcement: enforcement, allowedSigners: [fingerprint.uppercased()]))
                }) { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    XCTAssertEqual(try res.content.decode(SigningPolicyResponse.self).policy?.allowedSigners, [fingerprint])
                }
                try await app.test(.GET, Self.policyPath, beforeRequest: Self.session) { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    let policy = try res.content.decode(SigningPolicyResponse.self).policy
                    XCTAssertEqual(policy?.enforcement, enforcement)
                    XCTAssertEqual(policy?.requireSignature, true)
                }
            }
            // 경로의 대소문자가 달라도 감사 주체는 정규형(`acme/lib`)으로 남는다.
            try await app.test(.DELETE, Self.policyPath.replacingOccurrences(of: "acme/lib", with: "ACME/Lib"), beforeRequest: Self.session) { res async in
                XCTAssertEqual(res.status, .noContent)
                XCTAssertEqual(res.headers.first(name: .cacheControl), "private, no-store")
            }
            try await app.test(.GET, Self.policyPath, beforeRequest: Self.session) { res async throws in
                XCTAssertNil(try res.content.decode(SigningPolicyResponse.self).policy)
            }
            let records = await audit.all()
            XCTAssertEqual(records.map(\.action), ["signing.policy.updated", "signing.policy.updated", "signing.policy.deleted"])
            XCTAssertTrue(records.allSatisfy { $0.subject == "acme/lib" && $0.detail?.contains("allowedSignersCount=1") == true })
            XCTAssertFalse(String(describing: records).contains(fingerprint))
        }
    }

    func testSigningPolicyValidationAndAccessBeforeDecode() async throws {
        try await withApp { app, _ in
            for input in [SigningPolicyInput(requireSignature: true, enforcement: "unknown", allowedSigners: []),
                          .init(requireSignature: false, enforcement: "reject", allowedSigners: ["bad"]),
                          .init(requireSignature: false, enforcement: "warn", allowedSigners: Array(repeating: String(repeating: "a", count: 64), count: 101))] {
                try await app.test(.PUT, Self.policyPath, beforeRequest: { req in
                    Self.session(&req); try req.content.encode(input)
                }) { res async in XCTAssertEqual(res.status, .unprocessableEntity) }
            }
            for method in [HTTPMethod.GET, .PUT, .DELETE] {
                for path in [Self.policyPath.replacingOccurrences(of: "acme/lib", with: "acme/missing"),
                             Self.policyPath.replacingOccurrences(of: Self.org.uuidString, with: UUID().uuidString)] {
                    try await app.test(method, path, beforeRequest: Self.session) { res async in XCTAssertEqual(res.status, .notFound) }
                }
            }
            try await app.test(.PUT, Self.policyPath, beforeRequest: { req in
                Self.session(&req); req.body = ByteBuffer(string: String(repeating: " ", count: 16 * 1024 + 1))
            }) { res async in XCTAssertEqual(res.status, .payloadTooLarge) }
        }
        try await withApp(store: Store(owner: false)) { app, _ in
            for method in [HTTPMethod.PUT, .DELETE] {
                try await app.test(method, Self.policyPath, beforeRequest: { req in
                    Self.session(&req); req.body = ByteBuffer(string: "invalid json")
                }) { res async in XCTAssertEqual(res.status, .notFound) }
            }
            // 상한을 넘는 본문도 owner 가 아니면 413 이 아니라 404 다 — 본문은 권한 확인 뒤에 수집한다.
            try await app.test(.PUT, Self.policyPath, beforeRequest: { req in
                Self.session(&req); req.body = ByteBuffer(string: String(repeating: " ", count: 16 * 1024 + 1))
            }) { res async in XCTAssertEqual(res.status, .notFound) }
            try await app.test(.GET, Self.policyPath, beforeRequest: Self.session) { res async in XCTAssertEqual(res.status, .ok) }
        }
    }

    func testCertificateRoundTripAndKeyStatus() async throws {
        let chain = try SigningTestCertificates.chain()
        try await withApp { app, audit in
            let first = try await self.upload(app, pem: chain.first)
            try await app.test(.GET, Self.root + "/certificates", beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                XCTAssertEqual(try res.content.decode([SigningCertificateResponse].self).map(\.id), [first])
            })
            try await app.test(.GET, Self.root + "/certificates/\(first)", beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok); XCTAssertEqual(try res.content.decode(SigningCertificateResponse.self).id, first)
            })
            try await self.patch(app, id: first, status: "revoked", expected: "revoked")
            let second = try await self.upload(app, pem: chain.second, expected: "revoked")
            try await self.patch(app, id: second, status: "blocked", expected: "blocked")
            try await app.test(.GET, Self.root + "/certificates/\(first)", beforeRequest: Self.session, afterResponse: { res async throws in
                let result = try res.content.decode(SigningCertificateResponse.self)
                XCTAssertEqual(result.status, "blocked"); XCTAssertEqual(result.decision, "blocked")
            })
            // 상태는 키 단위로 바뀐다: 한 행을 active 로 되돌리면 같은 키의 다른 행도 함께 풀린다.
            try await self.patch(app, id: first, status: "active", expected: "invalidChain")
            try await app.test(.GET, Self.root + "/certificates/\(second)", beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(try res.content.decode(SigningCertificateResponse.self).status, "active")
            })
            let events = await audit.all()
            XCTAssertEqual(events.map(\.action), ["signing.certificate.created", "signing.certificate.status_changed", "signing.certificate.created",
                                                   "signing.certificate.status_changed", "signing.certificate.status_changed"])
            // 감사 기록에 바뀐 상태가 남는다.
            XCTAssertEqual(events.map(\.detail), [nil, "revoked", nil, "blocked", "active"])
            XCTAssertFalse(String(describing: events).contains("BEGIN CERTIFICATE"))
        }
    }

    func testTrustRootChangesDecisionAndDERroundTrip() async throws {
        let chain = try SigningTestCertificates.chain()
        try await withApp { app, audit in
            let id = try await self.upload(app, pem: chain.first)
            var createdRootID: UUID?
            try await app.test(.POST, Self.root + "/trust-roots", beforeRequest: { req in
                Self.session(&req); try req.content.encode(SigningTrustRootInput(name: "루트", pem: chain.root.pemEncoded, der: nil))
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .created)
                let result = try res.content.decode(SigningTrustRootResponse.self); createdRootID = result.id
                XCTAssertEqual(Data(base64Encoded: result.der), Data(chain.root.derEncoded))
                XCTAssertEqual(result.fingerprint, chain.root.fingerprint)
            })
            let rootID = try XCTUnwrap(createdRootID)
            for path in [Self.root + "/trust-roots", Self.root + "/trust-roots/\(rootID)"] {
                try await app.test(.GET, path, beforeRequest: Self.session, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    let result = path.hasSuffix(rootID.uuidString) ? try res.content.decode(SigningTrustRootResponse.self) : try res.content.decode([SigningTrustRootResponse].self)[0]
                    XCTAssertEqual(Data(base64Encoded: result.der), Data(chain.root.derEncoded))
                })
            }
            try await app.test(.GET, Self.root + "/certificates/\(id)", beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(try res.content.decode(SigningCertificateResponse.self).decision, "valid")
            })
            try await app.test(.DELETE, Self.root + "/trust-roots/\(rootID)", beforeRequest: Self.session, afterResponse: { res async in
                XCTAssertEqual(res.status, .noContent)
            })
            try await app.test(.GET, Self.root + "/certificates/\(id)", beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(try res.content.decode(SigningCertificateResponse.self).decision, "invalidChain")
            })
            try await app.test(.POST, Self.root + "/trust-roots", beforeRequest: { req in
                Self.session(&req); try req.content.encode(SigningTrustRootInput(name: "DER 루트", pem: nil, der: Data(chain.root.derEncoded).base64EncodedString()))
            }, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .created)
                XCTAssertEqual(Data(base64Encoded: try res.content.decode(SigningTrustRootResponse.self).der), Data(chain.root.derEncoded))
            })
            let actions = await audit.all().map(\.action)
            XCTAssertEqual(actions, ["signing.certificate.created", "signing.trust_root.created", "signing.trust_root.deleted", "signing.trust_root.created"])
        }
    }

    /// 중간 CA 를 거친 서명자는 중간 인증서를 묶음으로 함께 올려야 신뢰 루트까지 닿는다.
    func testIntermediateBundleReachesTrustRoot() async throws {
        let chain = try SigningTestCertificates.chain()
        let bundled = chain.bundled
        try await withApp { app, audit in
            try await app.test(.POST, Self.root + "/trust-roots", beforeRequest: { req in
                Self.session(&req); try req.content.encode(SigningTrustRootInput(name: "루트", pem: chain.root.pemEncoded, der: nil))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .created) })
            // 중간 인증서 없이 올리면 체인이 닿지 않는다.
            let id = try await self.upload(app, pem: bundled.leafOnly, expected: "invalidChain")
            // 같은 서명자를 중간 인증서와 함께 다시 올리면 저장된 묶음이 바뀐다(새 행이 아니다).
            for expected in [HTTPResponseStatus.ok, .conflict] {
                try await app.test(.POST, Self.root + "/certificates", beforeRequest: { req in
                    Self.session(&req); try req.content.encode(SigningCertificateInput(pem: bundled.withIntermediate, kind: "publisherSignature"))
                }, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, expected)
                    guard expected == .ok else { return }
                    let result = try res.content.decode(SigningCertificateResponse.self)
                    XCTAssertEqual(result.id, id); XCTAssertEqual(result.decision, "valid"); XCTAssertEqual(result.pem, bundled.withIntermediate)
                })
            }
            try await app.test(.GET, Self.root + "/certificates", beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(try res.content.decode([SigningCertificateResponse].self).count, 1)
            })
            let actions = await audit.all().map(\.action)
            XCTAssertEqual(actions, ["signing.trust_root.created", "signing.certificate.created", "signing.certificate.bundle_replaced"])
        }
        try await withApp { app, _ in
            try await app.test(.POST, Self.root + "/trust-roots", beforeRequest: { req in
                Self.session(&req); try req.content.encode(SigningTrustRootInput(name: "루트", pem: chain.root.pemEncoded, der: nil))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .created) })
            _ = try await self.upload(app, pem: bundled.withIntermediate, expected: "valid")
        }
    }

    /// 권한 확인이 입력 해석보다 먼저다: owner 가 아니면 본문이 깨져 있어도 404, owner 면 400·422.
    func testAuthorizationPrecedesInputValidation() async throws {
        for (owner, expected) in [(false, HTTPResponseStatus.notFound), (true, .badRequest)] {
            try await withApp(store: Store(owner: owner)) { app, _ in
                for (method, path) in [(HTTPMethod.POST, "/certificates"), (.POST, "/trust-roots"), (.PATCH, "/certificates/\(UUID())")] {
                    try await app.test(method, Self.root + path, beforeRequest: { req in
                        Self.session(&req); req.body = ByteBuffer(string: "{ not json")
                    }, afterResponse: { res async in XCTAssertEqual(res.status, expected, "\(method) \(path) owner=\(owner)") })
                }
            }
        }
    }

    /// 조직당 인증서 수에는 상한이 있다(목록 한 번의 검증 비용을 묶는다).
    func testCertificateLimitPerOrganization() async throws {
        let chain = try SigningTestCertificates.chain()
        var validation = SigningValidation(now: { SigningTestCertificates.time })
        validation.maxCertificatesPerOrganization = 1
        try await withApp(store: Store(validation: validation)) { app, _ in
            _ = try await self.upload(app, pem: chain.first)
            try await app.test(.POST, Self.root + "/certificates", beforeRequest: { req in
                Self.session(&req); try req.content.encode(SigningCertificateInput(pem: chain.bundled.leafOnly, kind: "publisherSignature"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
        }
    }

    func testInvalidInputsAndDuplicates() async throws {
        let chain = try SigningTestCertificates.chain()
        let nonSigner = try SigningTestCertificates.chain(codeSigning: false)
        try await withApp { app, _ in
            for input in [SigningCertificateInput(pem: "invalid", kind: "publisherSignature"),
                          .init(pem: nonSigner.first, kind: "publisherSignature"),
                          .init(pem: chain.first, kind: "unknown"),
                          .init(pem: String(repeating: "x", count: 65_537), kind: "publisherSignature")] {
                try await app.test(.POST, Self.root + "/certificates", beforeRequest: { req in
                    Self.session(&req); try req.content.encode(input)
                }, afterResponse: { res async in
                    XCTAssertEqual(res.status, .unprocessableEntity)
                    XCTAssertEqual(res.headers.contentType?.description, "application/problem+json")
                })
            }
            for input in [SigningTrustRootInput(name: "리프", pem: chain.first, der: nil),
                          .init(name: "루트", pem: chain.root.pemEncoded, der: "YQ=="),
                          .init(name: "루트", pem: nil, der: nil), .init(name: "루트", pem: nil, der: "invalid"),
                          .init(name: " ", pem: chain.root.pemEncoded, der: nil),
                          .init(name: String(repeating: "a", count: 101), pem: chain.root.pemEncoded, der: nil),
                          .init(name: "bad\nname", pem: chain.root.pemEncoded, der: nil),
                          // C0 밖의 줄 구분자도 거부한다(감사 기록에 줄을 주입하지 못하게).
                          .init(name: "bad\u{2028}name", pem: chain.root.pemEncoded, der: nil),
                          .init(name: "bad\u{0085}name", pem: chain.root.pemEncoded, der: nil)] {
                try await app.test(.POST, Self.root + "/trust-roots", beforeRequest: { req in
                    Self.session(&req); try req.content.encode(input)
                }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
            }
            let id = try await self.upload(app, pem: chain.first)
            try await app.test(.POST, Self.root + "/certificates", beforeRequest: { req in
                Self.session(&req); try req.content.encode(SigningCertificateInput(pem: chain.first, kind: "registryAttestation"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .conflict) })
            try await app.test(.PATCH, Self.root + "/certificates/\(id)", beforeRequest: { req in
                Self.session(&req); try req.content.encode(SigningCertificatePatch(status: "unknown"))
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unprocessableEntity) })
        }
    }

    func testAllRoutesRequireSessionAndHideUnauthorizedResources() async throws {
        let chain = try SigningTestCertificates.chain()
        let cert = Self.root + "/certificates"; let roots = Self.root + "/trust-roots"
        let release = "api/orgs/\(Self.org)/packages/acme/lib/releases/1.0.0/signature"
        let routes: [(HTTPMethod, String)] = [(.POST, cert), (.GET, cert), (.GET, cert + "/\(UUID())"), (.PATCH, cert + "/\(UUID())"),
                                             (.POST, roots), (.GET, roots), (.GET, roots + "/\(UUID())"), (.DELETE, roots + "/\(UUID())"), (.GET, release)]
        for authenticated in [false, true] {
            try await withApp(store: Store(owner: false), authenticated: authenticated) { app, _ in
                for (method, path) in routes {
                    try await app.test(method, path, beforeRequest: { req in
                        Self.session(&req)
                        if method == .POST, path == cert { try req.content.encode(SigningCertificateInput(pem: chain.first, kind: "publisherSignature")) }
                        if method == .POST, path == roots { try req.content.encode(SigningTrustRootInput(name: "루트", pem: chain.root.pemEncoded, der: nil)) }
                        if method == .PATCH { try req.content.encode(SigningCertificatePatch(status: "revoked")) }
                    }, afterResponse: { res async in
                        let expected: HTTPResponseStatus = !authenticated ? .unauthorized : method == .GET && [cert, roots, release].contains(path) ? .ok : .notFound
                        XCTAssertEqual(res.status, expected, "\(method) \(path)")
                    })
                    if authenticated {
                        try await app.test(method, path.replacingOccurrences(of: Self.org.uuidString, with: UUID().uuidString), beforeRequest: { req in
                            Self.session(&req)
                            if method == .POST, path == cert { try req.content.encode(SigningCertificateInput(pem: chain.first, kind: "publisherSignature")) }
                            if method == .POST, path == roots { try req.content.encode(SigningTrustRootInput(name: "루트", pem: chain.root.pemEncoded, der: nil)) }
                            if method == .PATCH { try req.content.encode(SigningCertificatePatch(status: "revoked")) }
                        }, afterResponse: { res async in XCTAssertEqual(res.status, .notFound) })
                    }
                }
            }
        }
    }

    func testReleaseSignatureFieldsAndUnknownRelease() async throws {
        try await withApp { app, _ in
            let path = "api/orgs/\(Self.org)/packages/acme/lib/releases/1.0.0/signature"
            try await app.test(.GET, path, beforeRequest: Self.session, afterResponse: { res async throws in
                XCTAssertEqual(res.status, .ok)
                let result = try res.content.decode(ReleaseSignatureResponse.self)
                XCTAssertFalse(result.publisherSignature.present); XCTAssertFalse(result.registryAttestation.present)
                XCTAssertNil(result.publisherSignature.format); XCTAssertNil(result.registryAttestation.format)
            })
            try await app.test(.GET, path.replacingOccurrences(of: "1.0.0", with: "2.0.0"), beforeRequest: Self.session, afterResponse: { res async in
                XCTAssertEqual(res.status, .notFound)
            })
        }
    }

    func testInjectedClockAndExpiryThreshold() async throws {
        let chain = try SigningTestCertificates.chain()
        for (offset, interval, expected) in [(91.0 * 86400, 30.0 * 86400, "expired"), (0.0, 91.0 * 86400, "expiringSoon")] {
            let store = Store(validation: .init(now: { SigningTestCertificates.time.addingTimeInterval(offset) }, expiryWarningInterval: interval))
            _ = try await store.createTrustRoot(org: Self.org, caller: MirrorRouteTests.actorUserID, input: .init(name: "루트", pem: chain.root.pemEncoded, der: nil))
            try await withApp(store: store) { app, _ in _ = try await self.upload(app, pem: chain.first, expected: expected) }
        }
    }

    /// 실제 소켓으로 보낸 본문은 스트림으로 들어온다(메모리 테스트는 이미 수집된 본문이라 그 경로를 지나지 않는다).
    func testStreamedBodyIsCollectedAfterAuthorization() async throws {
        let oversized = ByteBuffer(string: String(repeating: " ", count: 16 * 1024 + 1))
        for (owner, expected) in [(true, HTTPResponseStatus.payloadTooLarge), (false, .notFound)] {
            try await withApp(store: Store(owner: owner)) { app, _ in
                let live = try app.testable(method: .running(port: 0))
                try await live.test(.PUT, Self.policyPath, beforeRequest: { req in
                    Self.session(&req); req.headers.contentType = .json; req.body = oversized
                }, afterResponse: { res async in XCTAssertEqual(res.status, expected) })
                guard owner else { return }
                try await live.test(.PUT, Self.policyPath, beforeRequest: { req in
                    // 여러 청크로 나뉘어 들어오도록 상한에 가까운 크기로 채운다(JSON 은 앞뒤 공백을 허용한다).
                    Self.session(&req); req.headers.contentType = .json
                    req.body = ByteBuffer(string: #"{"requireSignature":true,"enforcement":"warn","allowedSigners":[]}"# + String(repeating: " ", count: 15 * 1024))
                }, afterResponse: { res async throws in
                    XCTAssertEqual(res.status, .ok)
                    XCTAssertEqual(try res.content.decode(SigningPolicyResponse.self).policy?.enforcement, "warn")
                })
            }
        }
    }

    func testBodyLimitsAndJSONRequirement() async throws {
        try await withApp { app, _ in
            for (method, path, size) in [(HTTPMethod.POST, Self.root + "/certificates", 131_073), (.POST, Self.root + "/trust-roots", 131_073), (.PATCH, Self.root + "/certificates/\(UUID())", 1025)] {
                try await app.test(method, path, beforeRequest: { req in
                    Self.session(&req); req.body = ByteBuffer(string: String(repeating: "x", count: size))
                }, afterResponse: { res async in XCTAssertEqual(res.status, .payloadTooLarge) })
            }
            try await app.test(.POST, Self.root + "/certificates", beforeRequest: { req in
                Self.session(&req); req.headers.contentType = .plainText; req.body = ByteBuffer(string: "{}")
            }, afterResponse: { res async in XCTAssertEqual(res.status, .unsupportedMediaType) })
        }
    }
}
