import Foundation
import RegistryCore

public struct TokenPackageCapability: Codable, Sendable, Equatable {
    public let packageID: UUID
    public let permission: PackageAccessLevel

    public init(packageID: UUID, permission: PackageAccessLevel) {
        self.packageID = packageID; self.permission = permission
    }
}

/// 토큰 관리 영속 계층의 추상화(발급/조회/폐기). 운영은 요청 DB에 바인딩된 ``FluentTokenStore``를, 테스트는
/// 스텁을 주입한다(CI엔 DB 없음). 모든 질의는 **발급자 조직으로 스코프**되어 교차 테넌트 접근·열거를 구조적으로
/// 차단한다. ``PublishStore``와 동형의 seam.
public protocol TokenManaging: Sendable {
    /// 새 토큰과 필수 감사를 같은 트랜잭션으로 만든다(해시만 저장). 반환은 비밀 제외 메타데이터 요약.
    func create(_ record: NewTokenRecord) async throws -> TokenSummary
    /// 조직의 토큰 목록(메타데이터만, created_at 내림차순). 평문/해시는 절대 포함하지 않는다.
    func list(organizationID: UUID) async throws -> [TokenSummary]
    /// 토큰을 폐기한다(`revoked_at` 설정). **멱등** — 이미 폐기됐어도 성공. 타 조직/없음은 ``TokenStoreError/notFound``.
    /// 상태 전이와 필수 감사는 같은 트랜잭션으로 완료하며 두 폐기 경로가 같은 토큰 행 잠금을 사용한다.
    func revoke(id: UUID, organizationID: UUID) async throws
}

/// 토큰의 **비밀 제외** 메타데이터(목록·발급 응답 공용). `tokenHash`·평문은 절대 담지 않는다.
public struct TokenSummary: Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let scopes: [TokenScope]
    public let lastUsedAt: Date?
    public let lastUsedIP: String?
    public let expiresAt: Date?
    public let revokedAt: Date?
    public let createdAt: Date?
    public let packages: [TokenPackageCapability]

    public init(id: UUID, name: String, scopes: [TokenScope], lastUsedAt: Date?,
                lastUsedIP: String?, expiresAt: Date?, revokedAt: Date?, createdAt: Date?, packages: [TokenPackageCapability] = []) {
        self.id = id
        self.name = name
        self.scopes = scopes
        self.lastUsedAt = lastUsedAt
        self.lastUsedIP = lastUsedIP
        self.expiresAt = expiresAt
        self.revokedAt = revokedAt
        self.createdAt = createdAt
        self.packages = packages
    }
}

/// 새 토큰의 영속 입력. `tokenHash`는 소문자 SHA-256 hex(peppered) — 평문은 여기 담지 않는다.
public struct NewTokenRecord: Sendable {
    public let organizationID: UUID
    public let name: String
    public let tokenHash: String
    public let scopes: [TokenScope]
    public let expiresAt: Date?
    public let packages: [TokenPackageCapability]

    public init(organizationID: UUID, name: String, tokenHash: String,
                scopes: [TokenScope], expiresAt: Date?, packages: [TokenPackageCapability] = []) {
        self.organizationID = organizationID
        self.name = name
        self.tokenHash = tokenHash
        self.scopes = scopes
        self.expiresAt = expiresAt
        self.packages = packages
    }
}

/// 토큰 스토어 실패 사유. 컨트롤러가 problem+json으로 매핑한다(상세 노출 최소화).
public enum TokenStoreError: Error, Sendable, Equatable {
    /// 발급자가 조직에 속해 있지 않음 → 403.
    case organizationRequired
    /// 대상 토큰이 (이 조직에) 없음 → 404. 타 조직 id도 동일하게 매핑(존재 oracle 방지).
    case notFound
    /// token_hash UNIQUE 위반(사실상 불가능한 해시 충돌) → 500(중복 확인 oracle 없이 일반 메시지).
    case hashCollision
    case invalidCapabilities
}
