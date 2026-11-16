import Crypto
import Fluent
import FluentPostgresDriver
import RegistryCore
import XCTVapor
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import X509
import _CryptoExtras
import XCTest
@testable import RegistryAPI

final class SAMLTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let issuer = "https://idp.example/entity", acs = "https://app.example/api/sso/saml/acs", sp = "https://registry.example"

    func fixture(audience: String? = nil, expiry: TimeInterval = 300, request: String = "_request", issuer: String? = nil, signatureOnResponse: Bool = false, authnStatements: [String] = [], defaultNamespaceConfirmationStart: TimeInterval? = nil) throws -> (String, String) {
        let key = try _RSA.Signing.PrivateKey(keySize: .bits2048)
        let name = try DistinguishedName { CommonName("SAML test") }
        let cert = try Certificate(version: .v3, serialNumber: .init(), publicKey: .init(key.publicKey),
            notValidBefore: now.addingTimeInterval(-600), notValidAfter: now.addingTimeInterval(3600),
            issuer: name, subject: name, signatureAlgorithm: .sha256WithRSAEncryption,
            extensions: Certificate.Extensions {}, issuerPrivateKey: .init(key))
        let date = ISO8601DateFormatter()
        let xml = """
        <p:Response xmlns:p="urn:oasis:names:tc:SAML:2.0:protocol" xmlns:a="urn:oasis:names:tc:SAML:2.0:assertion" ID="_response" Version="2.0" Destination="\(acs)" InResponseTo="\(request)"><a:Issuer>\(issuer ?? self.issuer)</a:Issuer><p:Status><p:StatusCode Value="urn:oasis:names:tc:SAML:2.0:status:Success"/></p:Status><a:Assertion ID="_assertion" Version="2.0"><a:Issuer>\(issuer ?? self.issuer)</a:Issuer><ds:Signature xmlns:ds="http://www.w3.org/2000/09/xmldsig#"><ds:SignedInfo><ds:CanonicalizationMethod Algorithm="\(SAMLIdentity.c14n)"/><ds:SignatureMethod Algorithm="\(SAMLIdentity.rsaSHA256)"/><ds:Reference URI="#_assertion"><ds:Transforms><ds:Transform Algorithm="\(SAMLIdentity.enveloped)"/><ds:Transform Algorithm="\(SAMLIdentity.c14n)"/></ds:Transforms><ds:DigestMethod Algorithm="\(SAMLIdentity.sha256)"/><ds:DigestValue/></ds:Reference></ds:SignedInfo><ds:SignatureValue/></ds:Signature><a:Subject><a:NameID Format="urn:oasis:names:tc:SAML:1.1:nameid-format:emailAddress">Alice@example.com</a:NameID><a:SubjectConfirmation Method="urn:oasis:names:tc:SAML:2.0:cm:bearer"><a:SubjectConfirmationData Recipient="\(acs)" InResponseTo="\(request)" NotOnOrAfter="\(date.string(from: now.addingTimeInterval(expiry)))"/></a:SubjectConfirmation></a:Subject><a:Conditions NotBefore="\(date.string(from: now.addingTimeInterval(-60)))" NotOnOrAfter="\(date.string(from: now.addingTimeInterval(expiry)))"><a:AudienceRestriction><a:Audience>\(audience ?? sp)</a:Audience></a:AudienceRestriction></a:Conditions></a:Assertion></p:Response>
        """
        let doc = try SAMLIdentity.parse(Data(xml.utf8))
        let assertion = try SAMLIdentity.one(XCTUnwrap(doc.rootElement()), "Assertion", SAMLIdentity.assertion)
        if let start = defaultNamespaceConfirmationStart {
            let subject = try SAMLIdentity.one(assertion, "Subject", SAMLIdentity.assertion)
            let confirmation = try SAMLIdentity.one(subject, "SubjectConfirmation", SAMLIdentity.assertion)
            let data = try SAMLIdentity.one(confirmation, "SubjectConfirmationData", SAMLIdentity.assertion)
            data.addNamespace(XMLNode.namespace(withName: "", stringValue: SAMLIdentity.assertion) as! XMLNode)
            data.addAttribute(XMLNode.attribute(withName: "NotBefore", stringValue: date.string(from: now.addingTimeInterval(start))) as! XMLNode)
        }
        for instant in authnStatements {
            let statement = XMLElement(name: "a:AuthnStatement", uri: SAMLIdentity.assertion)
            statement.addAttribute(XMLNode.attribute(withName: "AuthnInstant", stringValue: instant) as! XMLNode)
            assertion.addChild(statement)
        }
        let signature = try SAMLIdentity.one(assertion, "Signature", SAMLIdentity.ds)
        let info = try SAMLIdentity.one(signature, "SignedInfo", SAMLIdentity.ds)
        let reference = try SAMLIdentity.one(info, "Reference", SAMLIdentity.ds)
        let target: XMLElement
        if signatureOnResponse {
            target = try XCTUnwrap(doc.rootElement())
            signature.detach(); target.addChild(signature)
            reference.attribute(forName: "URI")?.stringValue = "#_response"
        } else { target = assertion }
        let digestValue = try SAMLIdentity.one(reference, "DigestValue", SAMLIdentity.ds)
        digestValue.stringValue = Data(SHA256.hash(data: try SAMLIdentity.canonicalize(target, excluding: signature))).base64EncodedString()
        let signatureValue = try SAMLIdentity.one(signature, "SignatureValue", SAMLIdentity.ds)
        signatureValue.stringValue = try key.signature(for: SHA256.hash(data: SAMLIdentity.canonicalize(info)), padding: .insecurePKCS1v1_5).rawRepresentation.base64EncodedString()
        return (doc.xmlString, try cert.serializeAsPEM().pemString)
    }
    func verify(_ xml: String, _ cert: String, request: String = "_request") throws -> (email: String, sub: String) {
        try SAMLIdentity.verify(Data(xml.utf8), certificatePEM: cert, issuer: issuer, acs: acs, entityID: sp, requestID: request, allowedDomains: ["example.com"], now: now)
    }

    func testFreshAuthenticationRequiresOneSignedAuthnStatement() throws {
        let date = ISO8601DateFormatter(), validInstant = ISO8601DateFormatter().string(from: now.addingTimeInterval(-5))
        func fresh(_ xml: String, _ cert: String) throws -> (email: String, sub: String, authenticatedAt: Date) {
            try SAMLIdentity.verifyFresh(Data(xml.utf8), certificatePEM: cert, issuer: issuer, acs: acs, entityID: sp,
                requestID: "_request", allowedDomains: ["example.com"], startedAt: now.addingTimeInterval(-10), now: now)
        }
        let (valid, cert) = try fixture(authnStatements: [validInstant])
        XCTAssertNoThrow(try verify(valid, cert), "Fresh SAML fixture must pass the unchanged signature verifier")
        XCTAssertEqual(try fresh(valid, cert).authenticatedAt, now.addingTimeInterval(-5))
        XCTAssertEqual(try fresh(valid, cert).email, "alice@example.com")
        let (legacy, legacyCert) = try fixture()
        XCTAssertEqual(try verify(legacy, legacyCert).email, "alice@example.com")
        XCTAssertThrowsError(try fresh(legacy, legacyCert))
        for statements in [[validInstant, validInstant], [date.string(from: now.addingTimeInterval(-301))],
                           [date.string(from: now.addingTimeInterval(-41))], [date.string(from: now.addingTimeInterval(31))], [""], ["invalid"]] {
            let (xml, pem) = try fixture(authnStatements: statements)
            XCTAssertThrowsError(try fresh(xml, pem))
        }
        let tampered = valid.replacingOccurrences(of: validInstant, with: date.string(from: now))
        XCTAssertThrowsError(try fresh(tampered, cert))
        let unsigned = try SAMLIdentity.parse(Data(legacy.utf8))
        let statement = XMLElement(name: "a:AuthnStatement", uri: SAMLIdentity.assertion)
        statement.addAttribute(XMLNode.attribute(withName: "AuthnInstant", stringValue: validInstant) as! XMLNode)
        unsigned.rootElement()?.addChild(statement)
        XCTAssertNoThrow(try verify(unsigned.xmlString, legacyCert))
        XCTAssertThrowsError(try fresh(unsigned.xmlString, legacyCert))
    }

    func testUnqualifiedAttributesWithDefaultNamespaceRejectQualifiedLookalikes() throws {
        let prefix = "<a:Node xmlns:a=\"\(SAMLIdentity.assertion)\" xmlns=\"\(SAMLIdentity.assertion)\" xmlns:other=\"urn:other\""
        let both = try SAMLIdentity.parse(Data((prefix + " AuthnInstant=\"expected\" other:AuthnInstant=\"wrong\"/>").utf8))
        XCTAssertEqual(try SAMLIdentity.attr(XCTUnwrap(both.rootElement()), "AuthnInstant"), "expected")
        let qualified = try SAMLIdentity.parse(Data((prefix + " other:AuthnInstant=\"wrong\"/>").utf8))
        XCTAssertNil(try SAMLIdentity.optionalAttr(XCTUnwrap(qualified.rootElement()), "AuthnInstant"))
        XCTAssertThrowsError(try SAMLIdentity.attr(XCTUnwrap(qualified.rootElement()), "AuthnInstant"))
    }

    func testDefaultNamespaceConfirmationStillHonorsNotBefore() throws {
        let (valid, cert) = try fixture(defaultNamespaceConfirmationStart: -5)
        XCTAssertNoThrow(try verify(valid, cert))
        let (future, futureCert) = try fixture(defaultNamespaceConfirmationStart: 121)
        XCTAssertThrowsError(try verify(future, futureCert))
    }

    func testDefaultNamespaceDoesNotHideNonemptyCanonicalPrefixList() throws {
        for value in ["", "a"] {
            let xml = "<ds:CanonicalizationMethod xmlns:ds=\"\(SAMLIdentity.ds)\" xmlns:ec=\"\(SAMLIdentity.c14n)\" Algorithm=\"\(SAMLIdentity.c14n)\"><ec:InclusiveNamespaces xmlns=\"\(SAMLIdentity.c14n)\" PrefixList=\"\(value)\"/></ds:CanonicalizationMethod>"
            let doc = try SAMLIdentity.parse(Data(xml.utf8))
            if value.isEmpty { XCTAssertNoThrow(try SAMLIdentity.algorithm(XCTUnwrap(doc.rootElement()), SAMLIdentity.c14n)) }
            else { XCTAssertThrowsError(try SAMLIdentity.algorithm(XCTUnwrap(doc.rootElement()), SAMLIdentity.c14n)) }
        }
    }
    func testValidAndTampering() throws {
        let (xml, cert) = try fixture()
        XCTAssertEqual(try verify(xml, cert).email, "alice@example.com")
        XCTAssertThrowsError(try verify(xml.replacingOccurrences(of: "Alice@", with: "Mallory@"), cert))
        XCTAssertThrowsError(try verify(xml.replacingOccurrences(of: SAMLIdentity.rsaSHA256, with: "http://www.w3.org/2000/09/xmldsig#rsa-sha1"), cert))
        XCTAssertThrowsError(try verify("<!DOCTYPE foo [<!ENTITY x 'x'>]>" + xml, cert))
        XCTAssertThrowsError(try verify(xml, cert, request: "_different"))
    }
    func testSignedInvalidClaims() throws {
        for options in [("https://wrong.example", 300.0, "_request", issuer), (sp, -121.0, "_request", issuer), (sp, 300.0, "_wrong", issuer), (sp, 300.0, "_request", "https://wrong.example")] {
            let (xml, cert) = try fixture(audience: options.0, expiry: options.1, request: options.2, issuer: options.3)
            XCTAssertThrowsError(try verify(xml, cert))
        }
    }
    func testWrappingAndResponseOnlySignature() throws {
        let (xml, cert) = try fixture()
        let doc = try SAMLIdentity.parse(Data(xml.utf8)), root = try XCTUnwrap(doc.rootElement())
        let assertion = try SAMLIdentity.one(root, "Assertion", SAMLIdentity.assertion)
        let (responseOnly, responseCert) = try fixture(signatureOnResponse: true)
        XCTAssertThrowsError(try verify(responseOnly, responseCert))
        let wrapper = XMLElement(name: "wrapper")
        assertion.detach(); wrapper.addChild(assertion); root.addChild(wrapper)
        let unsigned = XMLElement(name: "a:Assertion", uri: SAMLIdentity.assertion)
        unsigned.addAttribute(XMLNode.attribute(withName: "ID", stringValue: "_unsigned") as! XMLNode)
        root.addChild(unsigned)
        XCTAssertThrowsError(try verify(doc.xmlString, cert))
    }
    func testExclusiveCanonicalizationVectorAndLimits() throws {
        let xml = "<r xmlns=\"urn:root\" xmlns:a=\"urn:a\" xmlns:unused=\"urn:unused\"><a:x z=\"2\" a:b=\"1\">a&amp;b</a:x></r>"
        let doc = try SAMLIdentity.parse(Data(xml.utf8))
        let child = try XCTUnwrap(doc.rootElement()?.children?.first as? XMLElement)
        XCTAssertEqual(String(decoding: try SAMLIdentity.canonicalize(child), as: UTF8.self),
            "<a:x xmlns:a=\"urn:a\" z=\"2\" a:b=\"1\">a&amp;b</a:x>")
        XCTAssertThrowsError(try SAMLIdentity.parse(Data(repeating: 32, count: 262_145)))
        XCTAssertThrowsError(try SAMLIdentity.parse(Data("<r xml:base=\"https://evil.example\"/>".utf8)))
    }

    /// Opt-in disposable PostgreSQL only: verifies committed consumption, browser
    /// binding, expiry and replay using the same function the ACS invokes.
    func testRequestIDSingleUseAndExpiry() async throws {
        guard ProcessInfo.processInfo.environment["RUN_DB_INTEGRATION_TESTS"] == "1",
              let url = ProcessInfo.processInfo.environment["DATABASE_URL"] else { throw XCTSkip("Disposable SAML PostgreSQL tests are not enabled") }
        let app = try await Application.make(.testing)
        do {
            app.databases.use(.postgres(configuration: try SQLPostgresConfiguration(url: url), maxConnectionsPerEventLoop: 2), as: .psql)
            app.migrations.add(CreateBootstrap()); app.migrations.add(RegistryPersistence.migrations())
            try await app.autoMigrate()
            let tokens = try TokenHasher(pepper: "saml-test")
            app.tokenHasher = tokens
            let org = try Organization(name: "SAML", slug: "saml-test")
            try await org.create(on: app.db)
            let req = Request(application: app, on: app.eventLoopGroup.next())
            for expired in [false, true] {
                let state = tokens.generate(), attempt = SSOAttempt()
                attempt.$organization.id = try org.requireID(); attempt.revision = UUID()
                attempt.stateHash = state.hash; attempt.bindingHash = tokens.hash("browser")
                attempt.nonce = "_request"; attempt.verifier = Data()
                attempt.expiresAt = Date().addingTimeInterval(expired ? -1 : 600)
                try await attempt.create(on: app.db)
                let wrongBrowser = try await SSOController().consumeSAMLAttempt(req, state: state.plaintext, binding: "other")
                XCTAssertNil(wrongBrowser)
                let consumed = try await SSOController().consumeSAMLAttempt(req, state: state.plaintext, binding: "browser")
                XCTAssertEqual(consumed?.nonce, expired ? nil : "_request")
                let replay = try await SSOController().consumeSAMLAttempt(req, state: state.plaintext, binding: "browser")
                XCTAssertNil(replay)
                let saved = try await SSOAttempt.find(attempt.requireID(), on: app.db)
                XCTAssertNil(saved)
            }
            try await app.autoRevert(); try await app.asyncShutdown()
        } catch { try? await app.autoRevert(); try? await app.asyncShutdown(); throw error }
    }

}
