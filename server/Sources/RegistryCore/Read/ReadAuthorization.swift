import Foundation

/// 패키지 read 인가 **순수 predicate**(RegistryCore가 Vapor-free 유지). `(visibility, ownerOrgID) -> Bool`로
/// "이 요청자가 이 패키지를 읽을 수 있는가"만 판정한다. 라우트 계층(RegistryAPI)이 요청 신원에서 이 값을 만들어
/// ``PackageQuery``의 단일 chokepoint(`findPackage`/`findIdentifiers`)에 주입한다 — DAL은 요청·신원을 모른다.
///
/// **불변식**: public은 항상 허용, private는 predicate가 허용할 때만. 익명(``anonymous``)은 public만 — 따라서
/// 신원이 없거나 미구성이면 자동으로 public-only로 fail-safe하게 좁혀진다.
public struct ReadAuthorization: Sendable {
    /// `(패키지 visibility, 소유 organization id) -> 읽기 허용 여부`.
    public let isAllowed: @Sendable (PackageVisibility, UUID) -> Bool

    public init(isAllowed: @escaping @Sendable (PackageVisibility, UUID) -> Bool) {
        self.isAllowed = isAllowed
    }

    /// 익명(무인증): public만 허용.
    public static let anonymous = ReadAuthorization { visibility, _ in visibility == .public }

    /// 전체 허용(예: 내부 도구·테스트). **요청 경로에는 쓰지 말 것** — 익명/멤버십 판정을 우회한다.
    public static let unrestricted = ReadAuthorization { _, _ in true }
}
