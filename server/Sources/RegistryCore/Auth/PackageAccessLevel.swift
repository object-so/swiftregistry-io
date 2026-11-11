public enum PackageAccessLevel: String, Codable, CaseIterable, Sendable {
    case read, publish, admin

    public var scope: TokenScope {
        switch self {
        case .read: return .packageRead
        case .publish: return .packagePublish
        case .admin: return .packageAdmin
        }
    }

    public func allows(_ action: TokenScope) -> Bool {
        guard [.packageRead, .packagePublish, .packageAdmin].contains(action) else { return false }
        return Permission.tokenGrants([scope], action)
    }

    public func includes(_ other: PackageAccessLevel) -> Bool { allows(other.scope) }
}
