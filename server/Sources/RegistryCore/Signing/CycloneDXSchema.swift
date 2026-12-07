import Foundation
import JSONSchema

private final class CycloneDXResourceAnchor {}

/// Bundles the fixed Draft 7 schema and resolves all schema references from that bundle.
public enum CycloneDXSchema {
    public enum Failure: Error { case unavailable, invalidInstance }

    private static let root = "bom-1.7.schema.json"
    private static let linkedSchemas = ["cryptography-defs.schema.json", "jsf-0.82.schema.json", "spdx.schema.json"]

    private static let bundled: Data? = try? bundle()

    private static let licenseIDs: Set<String>? = {
        guard let bundled, let object = try? JSONSerialization.jsonObject(with: bundled) as? [String: Any],
              let definitions = object["definitions"] as? [String: Any],
              let spdx = definitions["registry-spdx.schema.json"] as? [String: Any],
              let identifiers = spdx["enum"] as? [String] else { return nil }
        return Set(identifiers)
    }()

    public static func recognizesLicenses(_ licenses: Set<String>) throws -> Bool {
        guard let licenseIDs else { throw Failure.unavailable }
        return licenses.isSubset(of: licenseIDs)
    }

    public static func requireAvailable() throws {
        guard bundled != nil else { throw Failure.unavailable }
    }

    static func validate(_ document: Data) throws {
        guard let bundled,
              let schema = try? JSONSerialization.jsonObject(with: bundled) as? [String: Any]
        else { throw Failure.unavailable }
        guard let instance = try? JSONSerialization.jsonObject(with: document),
              let result: ValidationResult = try? JSONSchema.validate(instance, schema: schema),
              result.valid else { throw Failure.invalidInstance }
    }

    private static func bundle() throws -> Data {
        #if os(Linux)
        let directory = Bundle.main.bundleURL.appendingPathComponent("swiftregistry_RegistryCore.resources", isDirectory: true)
        #else
        let paths = [Bundle.main.resourceURL, Bundle(for: CycloneDXResourceAnchor.self).resourceURL, Bundle.main.bundleURL]
        guard let directory = paths.compactMap({ $0?.appendingPathComponent("swiftregistry_RegistryCore.bundle", isDirectory: true) })
            .compactMap({ Bundle(url: $0)?.resourceURL }).first else { throw Failure.unavailable }
        #endif
        let source = directory.appendingPathComponent("CycloneDX-1.7", isDirectory: true)
        func load(_ filename: String) throws -> [String: Any] {
            let raw = try Data(contentsOf: source.appendingPathComponent(filename))
            guard let resource = try JSONSerialization.jsonObject(with: raw) as? [String: Any] else { throw Failure.unavailable }
            return resource
        }

        let prefix = "#/definitions/"
        var document = try rewrite(load(root), localRoot: "#")
        guard document["$schema"] as? String == "http://json-schema.org/draft-07/schema#",
              var definitions = document["definitions"] as? [String: Any] else { throw Failure.unavailable }
        for name in linkedSchemas {
            let key = "registry-" + name
            guard definitions[key] == nil else { throw Failure.unavailable }
            var item = try rewrite(load(name), localRoot: prefix + key)
            item.removeValue(forKey: "$id")
            definitions[key] = item
        }
        document["definitions"] = definitions
        return try JSONSerialization.data(withJSONObject: document)
    }

    private static func rewrite(_ document: [String: Any], localRoot: String) throws -> [String: Any] {
        var result = document
        if let reference = result["$ref"] as? String {
            let pieces = reference.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(pieces[0])
            let fragment = pieces.count == 2 ? String(pieces[1]) : ""
            guard fragment.isEmpty || fragment.hasPrefix("/") else { throw Failure.unavailable }
            if name.isEmpty && pieces.count == 2 {
                return ["$ref": localRoot + fragment]
            }
            guard linkedSchemas.contains(name) else { throw Failure.unavailable }
            return ["$ref": "#/definitions/registry-" + name + fragment]
        }
        // Draft 7 permits the built-in formats to remain annotations.
        result.removeValue(forKey: "format")

        // Recurse through schema-valued keywords only; arbitrary instance examples and property names are data.
        for keyword in ["properties", "patternProperties", "definitions", "dependencies"] {
            guard let schemas = result[keyword] as? [String: Any] else { continue }
            result[keyword] = try schemas.mapValues { try rewriteValue($0, localRoot: localRoot) }
        }
        for keyword in ["allOf", "anyOf", "oneOf", "not", "if", "then", "else", "items", "additionalItems",
                        "additionalProperties", "propertyNames", "contains"] {
            guard let schema = result[keyword] else { continue }
            result[keyword] = try rewriteValue(schema, localRoot: localRoot)
        }
        return result
    }

    private static func rewriteValue(_ value: Any, localRoot: String) throws -> Any {
        if let schema = value as? [String: Any] { return try rewrite(schema, localRoot: localRoot) }
        if let schemas = value as? [Any] { return try schemas.map { try rewriteValue($0, localRoot: localRoot) } }
        return value
    }
}
