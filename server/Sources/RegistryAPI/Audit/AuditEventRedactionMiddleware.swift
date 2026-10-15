import Fluent
import RegistryCore

/// Sanitize all Fluent inserts, including publish's transaction, before the append-only row is written.
struct AuditEventRedactionMiddleware: AsyncModelMiddleware {
    let redactor: LogRedactor

    func create(model: AuditEvent, on db: any Database, next: any AnyAsyncModelResponder) async throws {
        model.action = redactor.redactAuditPayload(model.action)
        model.subject = redactor.redactAuditPayload(model.subject)
        model.detail = model.detail.map(redactor.redactAuditPayload)
        model.actorLabel = model.actorLabel.map(redactor.redactAuditPayload)
        model.organizationLabel = model.organizationLabel.map(redactor.redactAuditPayload)
        model.ip = model.ip.map(redactor.redactAuditPayload)
        try await next.create(model, on: db)
    }
}
