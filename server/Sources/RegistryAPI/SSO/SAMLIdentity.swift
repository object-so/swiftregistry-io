import Crypto
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import RegistryCore
import X509
import _CryptoExtras

/// Deliberately restricted XML-DSig profile. No metadata, XPath, inclusive C14N,
/// xml:* attributes, comments, processing instructions, DTDs or encrypted assertions.
enum SAMLIdentity {
    static let assertion = "urn:oasis:names:tc:SAML:2.0:assertion"
    static let protocolNS = "urn:oasis:names:tc:SAML:2.0:protocol"
    static let ds = "http://www.w3.org/2000/09/xmldsig#"
    static let c14n = "http://www.w3.org/2001/10/xml-exc-c14n#"
    static let enveloped = ds + "enveloped-signature"
    static let rsaSHA256 = "http://www.w3.org/2001/04/xmldsig-more#rsa-sha256"
    static let sha256 = "http://www.w3.org/2001/04/xmlenc#sha256"
    enum Invalid: Error { case response }
    /// Attribute prefix/local name from the qualified name. Linux FoundationXML crashes in
    /// `prefix`/`localName`/`uri` getters on attribute nodes, so never call them on attributes.
    static func split(_ qualified: String) -> (prefix: String, local: String) {
        let parts = qualified.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        return parts.count == 2 ? (String(parts[0]), String(parts[1])) : ("", qualified)
    }

    static func parse(_ bytes: Data) throws -> XMLDocument {
        // UTF-8 only prevents alternate encodings from bypassing the raw DTD check.
        guard bytes.count <= 262_144, let raw = String(data: bytes, encoding: .utf8),
              !raw.utf8.contains(0), !raw.uppercased().contains("<!DOCTYPE"),
              !raw.uppercased().contains("<!ENTITY") else { throw Invalid.response }
        let doc = try XMLDocument(data: bytes, options: [.nodePreserveWhitespace, .nodeLoadExternalEntitiesNever])
        // Not `doc.dtd`: Linux FoundationXML traps in that getter when no DTD exists; the raw DOCTYPE/ENTITY check above covers it.
        guard let root = doc.rootElement() else { throw Invalid.response }
        var count = 0
        func check(_ node: XMLNode, _ depth: Int) throws {
            count += 1
            guard depth <= 64, count <= 8192 else { throw Invalid.response }
            if let element = node as? XMLElement {
                // Keep XML names/namespace URIs ASCII so Swift's Unicode-equivalent
                // String keys cannot merge distinct XML namespace prefixes.
                func ascii(_ value: String) -> Bool { value.utf8.allSatisfy { $0 > 0 && $0 < 128 } }
                guard ascii(element.name ?? ""), (element.namespaces ?? []).allSatisfy({ ascii($0.name ?? "") && ascii($0.stringValue ?? "") }) else { throw Invalid.response }
                for attr in element.attributes ?? [] {
                    guard let name = attr.name, ascii(name), split(name).prefix != "xml", !name.hasPrefix("xmlns") else { throw Invalid.response }
                }
            } else if node.kind != .text { throw Invalid.response }
            for child in node.children ?? [] { try check(child, depth + 1) }
        }
        try check(root, 0)
        return doc
    }
    static func one(_ parent: XMLElement, _ name: String, _ uri: String) throws -> XMLElement {
        let elements = parent.xChildren(name, uri)
        guard elements.count == 1 else { throw Invalid.response }
        return elements[0]
    }
    static func attr(_ element: XMLElement, _ name: String) throws -> String {
        guard let value = try optionalAttr(element, name), !value.isEmpty else { throw Invalid.response }
        return value
    }
    static func optionalAttr(_ element: XMLElement, _ name: String) throws -> String? {
        // FoundationXML's lookup can miss unqualified attributes under a default namespace on Linux.
        let attributes = (element.attributes ?? []).filter { $0.name == name }
        guard attributes.count <= 1 else { throw Invalid.response }
        return attributes.first?.stringValue
    }
    static func text(_ element: XMLElement) throws -> String {
        guard !(element.children ?? []).contains(where: { $0.kind != .text }),
              let value = element.stringValue, !value.isEmpty else { throw Invalid.response }
        return value
    }
    static func escape(_ value: String, attribute: Bool = false) -> String {
        var value = value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: "\r", with: "&#xD;")
        if attribute {
            value = value.replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "\t", with: "&#x9;").replacingOccurrences(of: "\n", with: "&#xA;")
        } else { value = value.replacingOccurrences(of: ">", with: "&gt;") }
        return value
    }
    /// Exclusive C14N 1.0, without comments, with an empty inclusive prefix list.
    /// Render only visibly used namespaces, carrying the rendered context down the tree.
    /// Ancestor namespace context is resolved on the original node; never detach before hashing.
    static func canonicalize(_ element: XMLElement, excluding signature: XMLElement? = nil) throws -> Data {
        func namespace(_ prefix: String, at element: XMLElement) throws -> String {
            if prefix == "xml" { return "http://www.w3.org/XML/1998/namespace" }
            var current: XMLElement? = element
            while let node = current {
                if let binding = (node.namespaces ?? []).first(where: { ($0.name ?? "") == prefix }) { return binding.stringValue ?? "" }
                current = node.parent as? XMLElement
            }
            if prefix.isEmpty { return "" }
            throw Invalid.response
        }
        func render(_ node: XMLElement, _ inherited: [String: String]) throws -> String {
            if let signature, node === signature { return "" }
            guard let name = node.name else { throw Invalid.response }
            let prefix = node.prefix ?? ""
            var visible: [String: String] = [prefix: try namespace(prefix, at: node)]
            var attributes: [(String, String, String, String)] = []
            for attribute in node.attributes ?? [] {
                guard let name = attribute.name else { throw Invalid.response }
                let (prefix, local) = split(name)
                guard prefix != "xml" else { throw Invalid.response }
                let uri = prefix.isEmpty ? "" : try namespace(prefix, at: node)
                if !prefix.isEmpty { visible[prefix] = uri }
                attributes.append((uri, local, name, attribute.stringValue ?? ""))
            }
            var rendered = inherited, result = "<" + name
            for prefix in visible.keys.sorted() {
                let uri = visible[prefix]!
                if (rendered[prefix] ?? "") != uri {
                    // Relative namespace URIs are outside Canonical XML's supported input.
                    guard uri.isEmpty || URLComponents(string: uri)?.scheme != nil else { throw Invalid.response }
                    result += " xmlns" + (prefix.isEmpty ? "" : ":" + prefix) + "=\"" + escape(uri, attribute: true) + "\""
                    rendered[prefix] = uri
                }
            }
            attributes.sort { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
            for attribute in attributes { result += " " + attribute.2 + "=\"" + escape(attribute.3, attribute: true) + "\"" }
            result += ">"
            for child in node.children ?? [] {
                if let child = child as? XMLElement { result += try render(child, rendered) }
                else if child.kind == .text { result += escape(child.stringValue ?? "") }
                else { throw Invalid.response }
            }
            return result + "</" + name + ">"
        }
        return Data(try render(element, [:]).utf8)
    }
    static func pinnedKey(_ pem: String, now: Date) throws -> _RSA.Signing.PublicKey {
        guard pem.utf8.count <= 16_384,
              pem.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("-----BEGIN CERTIFICATE-----"),
              pem.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("-----END CERTIFICATE-----"), pem.components(separatedBy: "-----BEGIN CERTIFICATE-----").count == 2,
              pem.components(separatedBy: "-----END CERTIFICATE-----").count == 2 else { throw Invalid.response }
        let certificate = try Certificate(pemEncoded: pem)
        guard certificate.notValidBefore <= now, certificate.notValidAfter > now,
              let key = _RSA.Signing.PublicKey(certificate.publicKey), key.keySizeInBits >= 2048 else { throw Invalid.response }
        return key
    }
    static func algorithm(_ node: XMLElement, _ expected: String) throws {
        guard try attr(node, "Algorithm") == expected, (node.attributes ?? []).count == 1 else { throw Invalid.response }
        guard (node.children ?? []).allSatisfy({ $0 is XMLElement || ($0.kind == .text && ($0.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }) else { throw Invalid.response }
        // Empty InclusiveNamespaces is equivalent to no prefix list; nothing else is interpreted.
        let parameters = (node.children ?? []).compactMap { $0 as? XMLElement }
        guard parameters.count <= 1 else { throw Invalid.response }
        for child in parameters {
            guard expected == c14n, child.xLocal == "InclusiveNamespaces", child.xURI == c14n,
                  (child.attributes ?? []).allSatisfy({ $0.name == "PrefixList" }),
                  (try optionalAttr(child, "PrefixList") ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  (child.children ?? []).allSatisfy({ $0.kind == .text && ($0.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { throw Invalid.response }
        }
    }
    static func shape(_ node: XMLElement, names: [String]) throws {
        let children = (node.children ?? []).compactMap { $0 as? XMLElement }
        guard children.count == names.count, zip(children, names).allSatisfy({ $0.0.xURI == ds && $0.0.xLocal == $0.1 }) else { throw Invalid.response }
    }
    static func date(_ value: String) throws -> Date {
        let formatter = ISO8601DateFormatter()
        guard value.hasSuffix("Z") else { throw Invalid.response }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: value) else { throw Invalid.response }
        return date
    }
    static func interval(_ element: XMLElement, now: Date, requireStart: Bool) throws {
        let end = try date(attr(element, "NotOnOrAfter"))
        guard end > now.addingTimeInterval(-120) else { throw Invalid.response }
        if let start = try optionalAttr(element, "NotBefore") {
            let start = try date(start)
            guard start <= now.addingTimeInterval(120), start < end else { throw Invalid.response }
        } else if requireStart { throw Invalid.response }
    }
    static func verify(_ bytes: Data, certificatePEM: String, issuer: String, acs: String,
                       entityID: String, requestID: String, allowedDomains: [String], now: Date) throws -> (email: String, sub: String) {
        let doc = try parse(bytes)
        guard let root = doc.rootElement(), root.xLocal == "Response", root.xURI == protocolNS,
              try attr(root, "Version") == "2.0", try attr(root, "Destination") == acs,
              try attr(root, "InResponseTo") == requestID else { throw Invalid.response }
        var assertions: [XMLElement] = [], signatures: [XMLElement] = [], ids = Set<String>()
        func scan(_ element: XMLElement) throws {
            if element.xLocal == "EncryptedAssertion" { throw Invalid.response }
            if element.xLocal == "Assertion" { assertions.append(element) }
            if element.xLocal == "Signature" { signatures.append(element) }
            for attribute in element.attributes ?? [] where split(attribute.name ?? "").local.lowercased() == "id" {
                guard let id = attribute.stringValue, !id.isEmpty, ids.insert(id).inserted else { throw Invalid.response }
            }
            for child in (element.children ?? []).compactMap({ $0 as? XMLElement }) { try scan(child) }
        }
        try scan(root)
        guard assertions.count == 1, signatures.count == 1,
              let signed = assertions.first, signed.xURI == assertion, signed.parent === root,
              let signature = signatures.first, signature.xURI == ds, signature.parent === signed,
              try attr(signed, "Version") == "2.0" else { throw Invalid.response }
        // KeyInfo may accompany the signature but never supplies the verification key.
        let signatureChildren = (signature.children ?? []).compactMap { $0 as? XMLElement }
        guard signatureChildren.allSatisfy({ $0.xURI == ds && ["SignedInfo", "SignatureValue", "KeyInfo"].contains($0.xLocal ?? "") }),
              signature.xChildren("KeyInfo", ds).count <= 1 else { throw Invalid.response }
        let info = try one(signature, "SignedInfo", ds), reference = try one(info, "Reference", ds)
        guard try attr(reference, "URI") == "#" + attr(signed, "ID"),
              info.xChildren("Reference", ds).count == 1 else { throw Invalid.response }
        try shape(info, names: ["CanonicalizationMethod", "SignatureMethod", "Reference"])
        try shape(reference, names: ["Transforms", "DigestMethod", "DigestValue"])
        try algorithm(one(info, "CanonicalizationMethod", ds), c14n)
        try algorithm(one(info, "SignatureMethod", ds), rsaSHA256)
        try algorithm(one(reference, "DigestMethod", ds), sha256)
        let transforms = try one(reference, "Transforms", ds)
        let steps = (transforms.children ?? []).compactMap { $0 as? XMLElement }
        guard steps.count == 2, steps.allSatisfy({ $0.xLocal == "Transform" && $0.xURI == ds }) else { throw Invalid.response }
        try algorithm(steps[0], enveloped); try algorithm(steps[1], c14n)
        func base64(_ element: XMLElement) throws -> Data {
            let string = try text(element).filter { !$0.isWhitespace }
            guard let data = Data(base64Encoded: string) else { throw Invalid.response }
            return data
        }
        let digest = try base64(one(reference, "DigestValue", ds))
        guard digest == Data(SHA256.hash(data: try canonicalize(signed, excluding: signature))) else { throw Invalid.response }
        let key = try pinnedKey(certificatePEM, now: now)
        let signatureValue = try base64(one(signature, "SignatureValue", ds))
        guard key.isValidSignature(.init(rawRepresentation: signatureValue), for: SHA256.hash(data: try canonicalize(info)), padding: .insecurePKCS1v1_5) else { throw Invalid.response }
        // Read claims ONLY from the exact node whose digest was verified above.
        guard try text(one(signed, "Issuer", assertion)) == issuer,
              try text(one(root, "Issuer", assertion)) == issuer,
              try attr(one(one(root, "Status", protocolNS), "StatusCode", protocolNS), "Value") == "urn:oasis:names:tc:SAML:2.0:status:Success" else { throw Invalid.response }
        let conditions = try one(signed, "Conditions", assertion)
        try interval(conditions, now: now, requireStart: true)
        let restrictions = (conditions.children ?? []).compactMap { $0 as? XMLElement }
        guard !restrictions.isEmpty, restrictions.allSatisfy({ $0.xLocal == "AudienceRestriction" && $0.xURI == assertion }) else { throw Invalid.response }
        for restriction in restrictions {
            guard try text(one(restriction, "Audience", assertion)) == entityID else { throw Invalid.response }
        }
        let subject = try one(signed, "Subject", assertion), name = try one(subject, "NameID", assertion)
        let sub = try text(name)
        guard (1...255).contains(sub.count) else { throw Invalid.response }
        let confirmation = try one(subject, "SubjectConfirmation", assertion)
        guard try attr(confirmation, "Method") == "urn:oasis:names:tc:SAML:2.0:cm:bearer" else { throw Invalid.response }
        let data = try one(confirmation, "SubjectConfirmationData", assertion)
        guard try attr(data, "Recipient") == acs, try attr(data, "InResponseTo") == requestID else { throw Invalid.response }
        try interval(data, now: now, requireStart: false)
        let email: String
        if try optionalAttr(name, "Format") == "urn:oasis:names:tc:SAML:1.1:nameid-format:emailAddress" { email = EmailNormalization.normalize(sub) }
        else {
            let attributes = try signed.xChildren("AttributeStatement", assertion).flatMap { $0.xChildren("Attribute", assertion) }.filter { try optionalAttr($0, "Name") == "email" }
            guard attributes.count == 1 else { throw Invalid.response }
            email = try EmailNormalization.normalize(text(one(attributes[0], "AttributeValue", assertion)))
        }
        guard EmailNormalization.isValid(email), let domain = email.split(separator: "@").last, allowedDomains.contains(String(domain)) else { throw Invalid.response }
        return (email, sub)
    }

    static func verifyFresh(_ bytes: Data, certificatePEM: String, issuer: String, acs: String,
                            entityID: String, requestID: String, allowedDomains: [String], startedAt: Date,
                            now: Date) throws -> (email: String, sub: String, authenticatedAt: Date) {
        let identity = try verify(bytes, certificatePEM: certificatePEM, issuer: issuer, acs: acs,
            entityID: entityID, requestID: requestID, allowedDomains: allowedDomains, now: now)
        let doc = try parse(bytes)
        guard let root = doc.rootElement() else { throw Invalid.response }
        let signed = try one(root, "Assertion", assertion)
        let statement = try one(signed, "AuthnStatement", assertion)
        let authenticated = try date(attr(statement, "AuthnInstant"))
        guard let time = SSOAuthenticationTime.verified(authenticated.timeIntervalSince1970, startedAt: startedAt, now: now) else { throw Invalid.response }
        return (identity.email, identity.sub, time)
    }
}

/// Linux FoundationXML returns no matches from `elements(forLocalName:uri:)` for prefixed
/// elements and is unreliable in `localName`/`uri`, so names and namespaces are resolved here.
extension XMLElement {
    fileprivate var xLocal: String? { name.map { SAMLIdentity.split($0).local } }
    fileprivate var xURI: String? {
        guard let name else { return nil }
        let prefix = SAMLIdentity.split(name).prefix
        var current: XMLElement? = self
        while let node = current {
            if let binding = (node.namespaces ?? []).first(where: { ($0.name ?? "") == prefix }) { return binding.stringValue ?? "" }
            current = node.parent as? XMLElement
        }
        return prefix.isEmpty ? "" : nil
    }
    fileprivate func xChildren(_ local: String, _ uri: String) -> [XMLElement] {
        (children ?? []).compactMap { $0 as? XMLElement }.filter { $0.xLocal == local && $0.xURI == uri }
    }
}
