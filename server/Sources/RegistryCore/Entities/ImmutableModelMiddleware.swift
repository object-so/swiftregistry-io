import FluentKit

/// 지정한 모델의 **수정(update)** 을 모든 Fluent 경로에서 거부하는 미들웨어(불변 레코드용).
/// `allowDelete`가 false면 삭제(delete)도 거부한다(append-only). create는 허용한다.
///
/// 참고: DB FK의 `onDelete: .cascade`는 Fluent 미들웨어를 거치지 않으므로(부모 삭제 시 DB가 직접
/// 정리) 이 미들웨어가 cascade 정리를 막지는 않는다 — 직접적인 update/delete 호출만 차단한다.
public struct ImmutableModelMiddleware<M: Model>: AsyncModelMiddleware {
    private let allowDelete: Bool

    public init(allowDelete: Bool = false) {
        self.allowDelete = allowDelete
    }

    public func update(model: M, on db: any Database, next: any AnyAsyncModelResponder) async throws {
        throw ModelImmutabilityError.updateNotAllowed(M.schema)
    }

    public func delete(model: M, force: Bool, on db: any Database, next: any AnyAsyncModelResponder) async throws {
        guard allowDelete else { throw ModelImmutabilityError.deleteNotAllowed(M.schema) }
        try await next.delete(model, force: force, on: db)
    }
}

/// 불변 레코드 위반 사유.
public enum ModelImmutabilityError: Error, Equatable, Sendable, CustomStringConvertible {
    case updateNotAllowed(String)
    case deleteNotAllowed(String)

    public var description: String {
        switch self {
        case .updateNotAllowed(let schema):
            return "'\(schema)' 레코드는 수정할 수 없습니다(불변)."
        case .deleteNotAllowed(let schema):
            return "'\(schema)' 레코드는 삭제할 수 없습니다(append-only)."
        }
    }
}
