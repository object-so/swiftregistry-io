import Foundation
import RegistryCore

/// 발행 좌표 — 라우트 경로 `{scope}/{name}/{version}`를 검증한 값 타입(정규형).
public struct PublishCoordinates: Sendable, Equatable {
    public let scope: Scope
    public let name: PackageName
    public let version: SemanticVersion

    public init(scope: Scope, name: PackageName, version: SemanticVersion) {
        self.scope = scope
        self.name = name
        self.version = version
    }
}

/// 검증을 마친 발행 입력. 바이트 업로드는 PublishStore가 claim을 얻은 뒤 callback으로 실행한다.
public struct PublishInput: Sendable {
    public let coordinates: PublishCoordinates
    /// 발행 주체(감사 actor·조직 소유 판정용). 시크릿/평문 토큰을 담지 않는다.
    public let identity: PublishIdentity
    /// 소스 아카이브 SHA-256(소문자 hex).
    public let checksum: String
    public let byteSize: Int
    /// 객체 스토리지에 저장할 콘텐츠 주소 키.
    public let storageKey: String
    /// 추출된 패키지 매니페스트(기본 Package.swift + 버전별).
    public let manifests: ExtractedPackage
    /// **신규** 패키지 생성 시 공개 범위(`X-Swift-Registry-Visibility` 헤더에서 해석). 기존 패키지에 새 버전을
    /// 발행할 때는 영속 계층이 이 값을 무시하고 기존 패키지의 visibility를 보존한다. 기본 ``.private``(fail-safe).
    public let visibility: PackageVisibility
    public let metadata: ReleaseMetadata?
    public let signature: PublishSignature?

    public init(coordinates: PublishCoordinates, identity: PublishIdentity, checksum: String,
                byteSize: Int, storageKey: String, manifests: ExtractedPackage,
                visibility: PackageVisibility = .private, signature: PublishSignature? = nil, metadata: ReleaseMetadata? = nil) {
        self.coordinates = coordinates
        self.identity = identity
        self.checksum = checksum
        self.byteSize = byteSize
        self.storageKey = storageKey
        self.manifests = manifests
        self.visibility = visibility
        self.metadata = metadata
        self.signature = signature
    }
}

/// 발행 영속 실패 사유(API 엣지가 problem+json으로 매핑한다).
public enum PublishStoreError: Error, Sendable, Equatable {
    /// 같은 (scope, name, version)이 이미 존재한다(불변 — 재발행 금지) → 409.
    case duplicateVersion
    /// 토큰이 조직에 속하지 않아 새 scope/package를 만들 수 없다 → 403.
    case organizationRequired
    /// 이 스코프에 발행할 권한이 없다(다른 조직 소유) → 403.
    case scopeForbidden
    case planLimitExceeded
    /// 패키지별 허용 서명자 정책의 reject 위반 → 403.
    case signingPolicyRejected(SigningPolicyReason)
    /// 서명을 검증한 뒤 저장하기 전에 조직의 서명 정책(키 상태·신뢰 루트)이 바뀌었다 → 409. 다시 발행하면 새 정책으로
    /// 검증한다.
    case signingPolicyChanged
    /// 다른 발행/GC가 아티팩트 키를 소유하거나 업로드 도중 lease를 잃었다 → 409.
    case artifactBusy
}

/// 검증된 발행의 claim·업로드를 조정하고 **한 DB 트랜잭션**으로 영속하는 추상화(scope→package→release→
/// artifact+manifests + 감사). 운영 구현은 `FluentPublishStore`, 라우트 테스트는 스텁을 주입한다
/// (`app.publishStoreFactory`로 주입, `artifactStoreFactory`와 동형). 중복 버전은
/// ``PublishStoreError/duplicateVersion``으로 던진다.
public protocol PublishStore: Sendable {
    /// 발행 가능 여부를 **부수효과 없이** 사전 점검한다(컨트롤러가 아티팩트 put **이전에** 호출). 두 가지를
    /// 본다: (1) **인가** — `identity`가 대상 scope에 발행할 권한이 있는가(미소유 scope/조직 부재면
    /// ``PublishStoreError/scopeForbidden``/``organizationRequired``); (2) **중복** — 이미 존재하는
    /// (scope, name, version)이면 ``PublishStoreError/duplicateVersion``. put 이전에 인가·중복을 거르면
    /// 미인가/중복 발행이 미참조 객체를 남기지 않는다. 통과해도 ``publish(_:storingArchive:)``가 트랜잭션에서 권위 있게
    /// 재검사한다(경쟁 조건 대비).
    func reserve(_ coordinates: PublishCoordinates, identity: PublishIdentity) async throws

    func signingMaterial(_ coordinates: PublishCoordinates, identity: PublishIdentity) async throws -> PublishSigningMaterial

    /// 검증된 서명자로 put 전 정책을 점검한다. 저장 트랜잭션에서 다시 평가한다.
    func checkSigningPolicy(_ coordinates: PublishCoordinates, identity: PublishIdentity, signer: SigningCertificate?) async throws -> SigningPolicyEvaluation

    /// claim → callback(DB 트랜잭션 밖의 immutable PUT) → claim을 재검증하는 영속 트랜잭션.
    /// 성공 감사와 최종 정책 warning은 발행 데이터와 같은 트랜잭션에 저장한다.
    @discardableResult
    func publish(_ input: PublishInput, storingArchive: @Sendable () async throws -> Void) async throws -> SigningPolicyEvaluation
}

/// 서명 검증 재료는 인가된 조직에서만 조회한다.
public struct PublishSigningMaterial: Sendable {
    public let trustRoots: [TrustRoot]
    public let keyStatuses: [String: SigningCertificateStatus]
    public init(trustRoots: [TrustRoot], keyStatuses: [String: SigningCertificateStatus]) {
        self.trustRoots = trustRoots; self.keyStatuses = keyStatuses
    }
}

/// 검증된 서명만 발행 입력에 담는다.
public struct PublishSignature: Sendable {
    public let format: String
    public let archive: Data
    public let metadata: Data?
    public let signer: SigningCertificate
    /// 검증에 쓴 신뢰 루트의 지문 집합. 저장하는 트랜잭션이 «검증한 뒤로 정책이 바뀌지 않았는가»를 이것으로 다시 확인한다.
    public let verifiedAgainstRoots: Set<String>
    init(format: String, archive: Data, metadata: Data?, signer: SigningCertificate, verifiedAgainstRoots: Set<String>) {
        self.format = format; self.archive = archive; self.metadata = metadata; self.signer = signer
        self.verifiedAgainstRoots = verifiedAgainstRoots
    }
}

extension PublishStore {
    public func checkSigningPolicy(_ coordinates: PublishCoordinates, identity: PublishIdentity, signer: SigningCertificate?) async throws -> SigningPolicyEvaluation {
        try await reserve(coordinates, identity: identity)
        return .allow
    }

    /// 미서명 전용 스토어도 기존 발행을 유지한다. 서명을 받으면 빈 신뢰 루트로 안전하게 거부한다.
    public func signingMaterial(_ coordinates: PublishCoordinates, identity: PublishIdentity) async throws -> PublishSigningMaterial {
        try await reserve(coordinates, identity: identity)
        return PublishSigningMaterial(trustRoots: [], keyStatuses: [:])
    }
}
