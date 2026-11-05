import XCTVapor
@testable import RegistryAPI

final class RegistryResponseDateTests: XCTestCase {
    func testPublishedAtDecodesWithSwiftPMISO8601Strategy() throws {
        struct Metadata: Decodable { let publishedAt: Date }
        let response = try RegistryResponseFactory.releaseMetadata(ReleaseMetadataBody(
            id: "fixture.mypackage", version: "1.0.0", resources: [], metadata: .empty,
            publishedAt: RegistryResponseFactory.iso8601String(Date(timeIntervalSince1970: 1_700_000_000.125))))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let metadata = try decoder.decode(Metadata.self, from: XCTUnwrap(response.body.data))
        XCTAssertEqual(metadata.publishedAt, Date(timeIntervalSince1970: 1_700_000_000))
    }
}
