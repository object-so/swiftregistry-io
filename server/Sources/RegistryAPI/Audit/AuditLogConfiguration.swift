import Foundation
import Fluent
import RegistryCore
import Vapor

// MARK: - AuditLogging 주입(StorageKey 팩토리 — publishStoreFactory와 동형)

struct AuditLogFactoryKey: StorageKey {
    typealias Value = @Sendable (Request) -> any AuditLogging
}

extension Application {
    /// 요청 → `any AuditLogging` 팩토리. 미설정이면 실패 감사를 건너뛴다(감사는 best-effort).
    var auditLogFactory: (@Sendable (Request) -> any AuditLogging)? {
        get { storage[AuditLogFactoryKey.self] }
        set { storage[AuditLogFactoryKey.self] = newValue }
    }
}

extension Request {
    /// 이 요청에 사용할 감사 기록기(미구성이면 nil — 호출부가 건너뜀).
    var auditLog: (any AuditLogging)? {
        application.auditLogFactory?(self)
    }
}

/// 감사 기록기를 구성한다(`req.auditLog` 팩토리 등록) — 운영은 요청 DB에 바인딩된 ``FluentAuditLog``.
func configureAuditLog(_ app: Application, redactor: LogRedactor = RegistryLogging.redactor(environment: ProcessInfo.processInfo.environment)) {
    app.databases.middleware.use(AuditEventRedactionMiddleware(redactor: redactor), on: .psql)
    app.auditLogFactory = { request in
        FluentAuditLog(database: request.db)
    }
}
