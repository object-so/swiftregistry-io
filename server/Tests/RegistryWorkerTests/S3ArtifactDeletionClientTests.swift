import AsyncHTTPClient
import Foundation
import Logging
import NIOCore
import NIOHTTP1
import NIOPosix
import RegistryCore
import SotoCore
import XCTest
@testable import RegistryAPI
@testable import RegistryWorker

final class S3ArtifactDeletionClientTests: XCTestCase {
    private static let key = "acme/tool/1.0.0/source-archive-" + String(repeating: "a", count: 64) + ".zip"

    private enum Mode: Sendable { case success, unavailable, redirect, regionRedirect, connectionClose, hang }

    private final class Wire: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [HTTPRequestHead] = []
        let events: AsyncStream<Void>
        private let continuation: AsyncStream<Void>.Continuation

        init() { (events, continuation) = AsyncStream.makeStream() }
        func record(_ head: HTTPRequestHead) {
            lock.withLock { recorded.append(head) }
            continuation.yield(())
        }
        var requests: [HTTPRequestHead] { lock.withLock { recorded } }
    }

    private final class Handler: ChannelInboundHandler {
        typealias InboundIn = HTTPServerRequestPart
        typealias OutboundOut = HTTPServerResponsePart
        let mode: Mode
        let wire: Wire
        init(mode: Mode, wire: Wire) { self.mode = mode; self.wire = wire }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            switch unwrapInboundIn(data) {
            case let .head(head):
                wire.record(head)
                if mode == .connectionClose { context.close(promise: nil) }
            case .body: break
            case .end:
                guard mode != .hang, mode != .connectionClose else { return }
                let body: String
                switch mode {
                case .unavailable: body = "<Error><Code>SlowDown</Code><Message>fixture</Message></Error>"
                case .regionRedirect: body = "<Error><Code>PermanentRedirect</Code><Message>fixture</Message></Error>"
                default: body = ""
                }
                var headers = HTTPHeaders([("content-length", String(body.utf8.count)), ("content-type", "application/xml")])
                let status: HTTPResponseStatus
                switch mode {
                case .success: status = .noContent
                case .unavailable: status = .serviceUnavailable
                case .redirect, .regionRedirect:
                    status = mode == .redirect ? .temporaryRedirect : .movedPermanently
                    headers.add(name: "location", value: "http://127.0.0.1:\(context.localAddress!.port!)/redirected")
                    headers.add(name: "x-amz-bucket-region", value: "us-west-2")
                case .hang, .connectionClose: return
                }
                context.write(wrapOutboundOut(.head(.init(version: .http1_1, status: status, headers: headers))), promise: nil)
                if !body.isEmpty { context.write(wrapOutboundOut(.body(.byteBuffer(context.channel.allocator.buffer(string: body)))), promise: nil) }
                context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: nil)
            }
        }
    }

    private func withServer(_ mode: Mode, timeout: TimeAmount = .seconds(2),
                            _ body: (S3ArtifactDeletionClient, Wire) async throws -> Void) async throws {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let wire = Wire()
        let server: any Channel
        do {
            server = try await ServerBootstrap(group: group).childChannelInitializer { channel in
                channel.pipeline.configureHTTPServerPipeline().flatMap {
                    channel.pipeline.addHandler(Handler(mode: mode, wire: wire))
                }
            }.bind(host: "127.0.0.1", port: 0).get()
        } catch { try await group.shutdownGracefully(); throw error }
        let client = S3ArtifactDeletionClient(credentialProvider: .static(accessKeyId: "fixture", secretAccessKey: "fixture"),
                                              region: .useast1, endpoint: "http://127.0.0.1:\(server.localAddress!.port!)",
                                              bucket: "fixture", timeout: timeout)
        do {
            try await body(client, wire)
            try await client.shutdown()
            XCTAssertEqual(wire.requests.count, 1, "Transport shutdown must not reveal a late DELETE replay")
            try await server.close().get()
            try await group.shutdownGracefully()
        }
        catch {
            try? await client.shutdown(); try? await server.close().get(); try? await group.shutdownGracefully()
            throw error
        }
    }

    func testServiceUnavailableIsNotRetried() async throws {
        try await withServer(.unavailable) { client, wire in
            do { try await client.delete(storageKey: Self.key, versionID: "null"); XCTFail("503 must fail") } catch {}
            XCTAssertEqual(wire.requests.count, 1, "An ambiguous DELETE must never be replayed")
        }
    }

    func testOwnedMinIOObjectCanBeDeleted() async throws {
        guard ProcessInfo.processInfo.environment["RUN_S3_INTEGRATION_TESTS"] == "1" else {
            throw XCTSkip("S3 integration tests are not enabled")
        }
        let endpoint = try XCTUnwrap(ProcessInfo.processInfo.environment["S3_ENDPOINT"])
        let access = try XCTUnwrap(ProcessInfo.processInfo.environment["S3_ACCESS_KEY_ID"])
        let secret = try XCTUnwrap(ProcessInfo.processInfo.environment["S3_SECRET_ACCESS_KEY"])
        let settings = try XCTUnwrap(S3Settings.build())
        let deletion = S3ArtifactDeletionClient(credentialProvider: .static(accessKeyId: access, secretAccessKey: secret),
                                               region: .init(rawValue: ProcessInfo.processInfo.environment["S3_REGION"] ?? "us-east-1"),
                                               endpoint: endpoint, bucket: settings.bucket, timeout: .seconds(2))
        let bytes = Array(UUID().uuidString.utf8)
        let key = "gcfixture/tool/0.0.0/source-archive-" + SourceArchiveChecksum.sha256Hex(bytes) + ".zip"
        do {
            let store = S3ArtifactStore(s3: settings.s3, bucket: settings.bucket, logger: Logger(label: "test.gc-delete"))
            try await store.put(storageKey: key, bytes: bytes, contentType: "application/zip")
            _ = try await settings.s3.headObject(.init(bucket: settings.bucket, key: key))
            try await deletion.delete(storageKey: key, versionID: "null")
            do {
                _ = try await settings.s3.headObject(.init(bucket: settings.bucket, key: key))
                XCTFail("The fixture object must be absent after DELETE completes")
            } catch { XCTAssertTrue(S3ArtifactStore.isObjectAbsent(error)) }
            try await deletion.shutdown()
            try await settings.client.shutdown()
        } catch {
            try? await deletion.shutdown(); try? await settings.client.shutdown()
            throw error
        }
    }

    func testSuccessSendsOneCanonicalDeleteAndInvalidKeysSendNothing() async throws {
        try await withServer(.success) { client, wire in
            do { try await client.delete(storageKey: "legacy.zip", versionID: "null"); XCTFail("Noncanonical key must fail") } catch {}
            XCTAssertTrue(wire.requests.isEmpty)
            try await client.delete(storageKey: Self.key, versionID: "null")
            XCTAssertEqual(wire.requests.map(\.method), [.DELETE])
            let uri = try XCTUnwrap(wire.requests.first?.uri)
            let components = try XCTUnwrap(URLComponents(string: "http://fixture" + uri))
            XCTAssertEqual(components.percentEncodedPath, "/fixture/" + Self.key)
            XCTAssertEqual(components.queryItems?.filter { $0.name == "versionId" }.map(\.value), ["null"])
            XCTAssertEqual(components.queryItems?.filter { $0.name == "x-id" }.map(\.value), ["DeleteObject"])
        }
    }

    func testVersionIDIsEncodedAndEmptyVersionSendsNothing() async throws {
        try await withServer(.success) { client, wire in
            do { try await client.delete(storageKey: Self.key, versionID: ""); XCTFail("Empty version ID must fail") }
            catch S3ArtifactDeletionClient.ClientError.missingVersionID {}
            XCTAssertTrue(wire.requests.isEmpty)
            let version = "opaque+/=?version"
            try await client.delete(storageKey: Self.key, versionID: version)
            let uri = try XCTUnwrap(wire.requests.first?.uri)
            let components = try XCTUnwrap(URLComponents(string: "http://fixture" + uri))
            XCTAssertEqual(components.queryItems?.filter { $0.name == "versionId" }.map(\.value), [version])
            XCTAssertEqual(wire.requests.map(\.method), [.DELETE])
        }
    }

    func testConnectionCloseAndRedirectAreNotRetried() async throws {
        for mode: Mode in [.connectionClose, .redirect, .regionRedirect] {
            try await withServer(mode) { client, wire in
                do { try await client.delete(storageKey: Self.key, versionID: "null"); XCTFail("Unconfirmed deletion must fail") } catch {}
                XCTAssertEqual(wire.requests.count, 1)
            }
        }
    }

    func testTimeoutIsNotRetried() async throws {
        try await withServer(.hang, timeout: .milliseconds(100)) { client, wire in
            do { try await client.delete(storageKey: Self.key, versionID: "null"); XCTFail("Timeout must fail") }
            catch { XCTAssertEqual(error as? HTTPClientError, .deadlineExceeded) }
            XCTAssertEqual(wire.requests.count, 1)
        }
    }

    func testCancellationAfterTransmissionIsNotRetried() async throws {
        try await withServer(.hang) { client, wire in
            let operation = Task { try await client.delete(storageKey: Self.key, versionID: "null") }
            let received = await withTaskGroup(of: Bool.self) { group in
                group.addTask {
                    var events = wire.events.makeAsyncIterator()
                    return await events.next() != nil
                }
                group.addTask { try? await Task.sleep(for: .seconds(2)); return false }
                let first = await group.next() ?? false
                group.cancelAll()
                return first
            }
            operation.cancel()
            do { try await operation.value; XCTFail("Cancelled deletion must fail") }
            catch { XCTAssertTrue(error is CancellationError || (error as? HTTPClientError) == .cancelled) }
            XCTAssertTrue(received, "Cancellation must happen after the server receives DELETE")
            XCTAssertEqual(wire.requests.count, 1)
        }
    }
}
