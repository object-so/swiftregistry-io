import Foundation
import Testing
@testable import RegistryCore

@Suite struct DownloadDeliveryEventTests {
    private let id = "bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb"
    private let reference = "aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa"

    private func log(source: String = "signed", method: String = "GET", status: Int = 206, bytes: Int = 12,
                     reference: String? = nil, epoch: Double = 1_798_761_600) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "transfer_event": id, "transfer_reference": reference ?? self.reference, "transfer_source": source,
            "status": status, "size": bytes, "request": ["method": method], "ts": epoch,
        ])
    }

    @Test func acceptsOnlyActualArchiveDeliveryBytes() throws {
        let decoded = try DownloadDeliveryEvent.decodeAccessLog(log())
        let event = try #require(decoded)
        #expect(event.id.uuidString.lowercased() == id)
        #expect(event.referenceID.uuidString.lowercased() == reference)
        #expect(event.source == .signed)
        #expect(event.bytes == 12)
        #expect(event.observedAt == Date(timeIntervalSince1970: 1_798_761_600))
        #expect(try DownloadDeliveryEvent.decodeAccessLog(log(method: "HEAD", status: 200)) == nil)
        #expect(try DownloadDeliveryEvent.decodeAccessLog(log(status: 403)) == nil)
        #expect(try DownloadDeliveryEvent.decodeAccessLog(log(status: 303)) == nil)
        #expect(try DownloadDeliveryEvent.decodeAccessLog(log(bytes: 0)) == nil)
        #expect(try DownloadDeliveryEvent.decodeAccessLog(Data(#"{"msg":"ordinary access log"}"#.utf8)) == nil)
    }

    @Test func rejectsInvalidIdentityAndObservedValues() throws {
        #expect(throws: DownloadDeliveryEvent.InvalidLog.self) { try DownloadDeliveryEvent.decodeAccessLog(log(source: "registry")) }
        #expect(throws: DownloadDeliveryEvent.InvalidLog.self) { try DownloadDeliveryEvent.decodeAccessLog(log(bytes: -1)) }
        #expect(throws: DownloadDeliveryEvent.InvalidLog.self) { try DownloadDeliveryEvent.decodeAccessLog(log(reference: "invalid")) }
        #expect(throws: DownloadDeliveryEvent.InvalidLog.self) { try DownloadDeliveryEvent.decodeAccessLog(log(epoch: 1e20)) }
        #expect(try DownloadDeliveryEvent.decodeAccessLog(log(source: "registry", reference: id))?.referenceID.uuidString.lowercased() == id)
    }
}
