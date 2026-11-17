import Foundation
import Fluent
import RegistryCore
import SQLKit
import Vapor
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Only the server-local CLI calls this function; there is no HTTP bootstrap endpoint.
public func administratorOperatorEnrollment(_ app: Application, requestID: UUID, email: String,
                                             targetID: UUID?, incidentID: String, reason: String,
                                             authority: String, reissue: Bool, outputFile: String, expectedOrigin: String) async throws {
    guard let origin = try OperatorOrigin.configured(production: app.environment == .production),
          origin.origin == expectedOrigin,
          let tokens = app.tokenHasher, let sql = app.db as? any SQLDatabase else {
        throw LocalOperatorAdministrationError.configuration
    }
    let url = URL(fileURLWithPath: outputFile).standardizedFileURL
    let parent = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard parent >= 0 else { throw LocalOperatorAdministrationError.privateOutputRequired }
    defer { close(parent) }
    var info = stat()
    guard fstat(parent, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else {
        throw LocalOperatorAdministrationError.privateOutputRequired
    }
    let fd = openat(parent, url.lastPathComponent, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw LocalOperatorAdministrationError.privateOutputRequired }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    var written = false
    defer {
        try? file.close()
        if !written { _ = unlinkat(parent, url.lastPathComponent, 0) }
    }
    guard let row = try await sql.raw("SELECT current_user AS authority").first(),
          let databaseRole = try? row.decode(column: "authority", as: String.self) else {
        throw LocalOperatorAdministrationError.configuration
    }
    let observed = "uid=\(getuid());euid=\(geteuid());db-role=\(databaseRole);caller-statement=\(authority)"
    let token: String
    do {
        token = try await OperatorBootstrapStore(database: app.db, tokens: tokens, origin: origin)
            .issue(requestID: requestID, email: email, targetID: targetID, incidentID: incidentID,
                   reason: reason, authority: observed, reissue: reissue)
    } catch {
        // Do not print database errors, capability values or caller-provided evidence.
        throw LocalOperatorAdministrationError.requestDenied
    }
    do {
        let link = origin.origin + "/ko/operator-invitation#token=" + token
        try file.write(contentsOf: Data((link + "\n").utf8))
        try file.synchronize()
        written = true
    } catch {
        // The DB claim remains permanent. Only explicit reissue may replace this unknown-delivery capability.
        throw LocalOperatorAdministrationError.outputFailedReissueRequired
    }
}

public enum LocalOperatorAdministrationError: Error {
    case configuration
    case privateOutputRequired
    case requestDenied
    case outputFailedReissueRequired
}

public func administratorOperatorEnrollmentStatus(_ app: Application, requestID: UUID) async throws -> String {
    guard let record = try await OperatorLocalEnrollment.find(requestID, on: app.db),
          let invitation = try await OperatorInvitation.find(record.$invitation.id, on: app.db) else {
        throw LocalOperatorAdministrationError.requestDenied
    }
    let status: String
    if record.completedAt != nil { status = "completed" }
    else if invitation.cancelledAt != nil { status = "cancelled" }
    else if invitation.expiresAt <= Date() { status = "expired; explicit reissue required" }
    else { status = "pending UV registration" }
    return "Request: \(requestID); kind: \(record.kind.rawValue); generation: \(record.generation); state: \(status). No capability is returned."
}
