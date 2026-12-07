import Foundation
import RegistryCore
import Vapor

struct ReleaseProvenanceConfiguration: Sendable {
    private struct Target: Hashable {
        let package: UUID
        let version: String
    }

    enum Failure: Error { case invalidTrustFile }

    private let profiles: [Target: BuildProvenance]

    init(document: Data) throws {
        guard document.count <= BuildProvenance.maximumEnvelopeBytes,
              let entries = try JSONValue.parse(document, rejectDuplicateKeys: true).arrayValue,
              entries.count <= 128 else { throw Failure.invalidTrustFile }
        var values: [Target: BuildProvenance] = [:]
        for entry in entries {
            guard let packageID = entry["packageID"]?.stringValue, let package = UUID(uuidString: packageID),
                  let rawVersion = entry["version"]?.stringValue, let version = try? SemanticVersion(rawVersion),
                  version.precedenceDescription == rawVersion,
                  let publicKey = entry["publicKey"]?.stringValue, let key = Data(base64Encoded: publicKey),
                  let builder = entry["builderID"]?.stringValue, let build = entry["buildType"]?.stringValue,
                  let source = entry["sourceURI"]?.stringValue, let commit = entry["sourceCommit"]?.stringValue,
                  let parameters = entry["externalParameters"]?.objectValue else { throw Failure.invalidTrustFile }
            let target = Target(package: package, version: rawVersion)
            guard values[target] == nil else { throw Failure.invalidTrustFile }
            values[target] = try BuildProvenance(publicKey: key, builderID: builder, buildType: build, sourceURI: source,
                sourceCommit: commit, externalParameters: parameters)
        }
        profiles = values
    }

    func profile(package: UUID, version: String) -> BuildProvenance? {
        profiles[Target(package: package, version: version)]
    }
}

func configureReleaseProvenance(_ app: Application, trustFile: String?) throws {
    guard let trustFile, !trustFile.isEmpty else { return }
    try CycloneDXSchema.requireAvailable()
    let url = URL(fileURLWithPath: trustFile)
    guard trustFile.hasPrefix("/"),
          try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
        throw ReleaseProvenanceConfiguration.Failure.invalidTrustFile
    }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    let document = try handle.read(upToCount: BuildProvenance.maximumEnvelopeBytes + 1) ?? Data()
    app.releaseProvenance = try ReleaseProvenanceConfiguration(document: document)
}

private struct ReleaseProvenanceKey: StorageKey { typealias Value = ReleaseProvenanceConfiguration }

extension Application {
    var releaseProvenance: ReleaseProvenanceConfiguration? {
        get { storage[ReleaseProvenanceKey.self] }
        set { storage[ReleaseProvenanceKey.self] = newValue }
    }
}
