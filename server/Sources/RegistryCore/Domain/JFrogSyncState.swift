/// 실제 동기화 로직은 후속 페이즈로 이월한 placeholder. 상태는 영속화하지 않는다.
public enum JFrogSyncState: String, Codable, Sendable, CaseIterable {
    case idle, queued, running
    case stubComplete = "stub-complete"

    public func transitioning(to next: Self) throws -> Self {
        switch (self, next) {
        case (.idle, .queued), (.queued, .running), (.running, .stubComplete): return next
        default: throw JFrogSyncTransitionError.invalidTransition
        }
    }
}

public enum JFrogSyncTransitionError: Error, Sendable {
    case invalidTransition
}
