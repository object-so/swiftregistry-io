import Fluent
import Vapor
import XCTest
@testable import RegistryAPI
@testable import RegistryWorker

final class WorkerConfigurationTests: XCTestCase {
    func testProductionGCConfiguresOnlyItsDatabaseWithoutHTTPAuthentication() async throws {
        let app = try await Application.make(.production)
        do {
            try configureArtifactGC(app, databaseURL: "postgres://fixture:fixture@127.0.0.1:5432/fixture")
            XCTAssertNotNil(app.databases.configuration(for: .psql))
            XCTAssertNil(app.tokenHasher)
        } catch { try? await app.asyncShutdown(); throw error }
        try await app.asyncShutdown()
    }

    func testMissingDatabaseConfigurationFailsClosed() async throws {
        let app = try await Application.make(.production)
        do {
            for value in [nil, ""] as [String?] {
                XCTAssertThrowsError(try configureArtifactGC(app, databaseURL: value)) { error in
                    XCTAssertEqual(error as? ArtifactGarbageCollectionError, .databaseNotConfigured)
                }
            }
        }
        try await app.asyncShutdown()
    }
}
