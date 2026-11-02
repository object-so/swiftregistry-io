import Foundation

public enum PlanTier: String, Codable, Sendable, CaseIterable {
    case free, pro, enterprise

    public var limits: PlanLimits {
        switch self {
        case .free:
            return PlanLimits(privatePackages: 0, storageBytes: 1_000_000_000, transferBytes: 10_000_000_000, overagePerGBWon: nil, sso: false)
        case .pro:
            return PlanLimits(privatePackages: 10, storageBytes: 10_000_000_000, transferBytes: 100_000_000_000, overagePerGBWon: 100, sso: false)
        case .enterprise:
            return PlanLimits(privatePackages: nil, storageBytes: nil, transferBytes: nil, overagePerGBWon: nil, sso: true)
        }
    }

    public static func overageWon(transferBytes: Int64, limits: PlanLimits) -> Int {
        guard let included = limits.transferBytes, let rate = limits.overagePerGBWon,
              transferBytes > included, rate > 0 else { return 0 }
        let excess = transferBytes - included
        let gigabytes = excess / 1_000_000_000 + (excess % 1_000_000_000 == 0 ? 0 : 1)
        let (won, overflow) = Int(gigabytes).multipliedReportingOverflow(by: rate)
        return overflow ? Int.max : won
    }
}

public struct PlanLimits: Sendable, Equatable {
    public let privatePackages: Int?
    public let storageBytes: Int64?
    public let transferBytes: Int64?
    public let overagePerGBWon: Int?
    public let sso: Bool

    public init(privatePackages: Int?, storageBytes: Int64?, transferBytes: Int64?, overagePerGBWon: Int?, sso: Bool) {
        self.privatePackages = privatePackages
        self.storageBytes = storageBytes
        self.transferBytes = transferBytes
        self.overagePerGBWon = overagePerGBWon
        self.sso = sso
    }
}

public enum EntitlementCheck {
    public static func allowsPublish(limits: PlanLimits, isPrivate: Bool, isNewPackage: Bool,
                                     privatePackageCount: Int, storageBytes: Int64, incomingBytes: Int64 = 0) -> Bool {
        // 이번 게시 크기까지 더해 한도를 넘으면 거부한다. 덧셈 오버플로도 거부로 본다.
        if let limit = limits.storageBytes {
            let (total, overflow) = storageBytes.addingReportingOverflow(max(incomingBytes, 0))
            if overflow || total > limit || storageBytes >= limit { return false }
        }
        if isPrivate, let limit = limits.privatePackages {
            // 기존 private의 버전 추가는 패키지 수를 늘리지 않는다.
            if limit == 0 || (isNewPackage && privatePackageCount >= limit) { return false }
        }
        return true
    }
}
