import FluentKit
import Foundation

/// Registry read context. Production principals are reauthorized against the current package in the DB.
/// The pure predicate initializer supports internal tools and in-memory fixtures.
public struct ReadAuthorization: Sendable {
    public let principal: PackagePrincipal?
    /// Principal private reads fail closed here; DB callers use `allows` with the package UUID.
    public let isAllowed: @Sendable (PackageVisibility, UUID) -> Bool

    public init(isAllowed: @escaping @Sendable (PackageVisibility, UUID) -> Bool) {
        principal = nil
        self.isAllowed = isAllowed
    }

    public init(principal: PackagePrincipal) {
        self.principal = principal
        isAllowed = { visibility, _ in visibility == .public }
    }

    public func allows(visibility: PackageVisibility, ownerOrgID: UUID, packageID: UUID, on database: any Database) async throws -> Bool {
        if visibility == .public { return true }
        if let principal {
            return try await PackageAuthorization(database: database).allows(principal, packageID: packageID, required: .packageRead)
        }
        return isAllowed(visibility, ownerOrgID)
    }

    /// 익명(무인증): public만 허용.
    public static let anonymous = ReadAuthorization { visibility, _ in visibility == .public }

    /// 전체 허용(예: 내부 도구·테스트). **요청 경로에는 쓰지 말 것** — 익명/멤버십 판정을 우회한다.
    public static let unrestricted = ReadAuthorization { _, _ in true }
}
