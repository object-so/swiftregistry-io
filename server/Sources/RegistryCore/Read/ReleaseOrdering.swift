import Foundation

/// 읽기 경로의 결정적 정렬·선정 로직. **Foundation-only**(Fluent/Vapor 비의존)이라 ``FluentPackageQuery``와
/// ``InMemoryPackageQuery``가 동일 로직을 공유해 두 구현의 동작 동치를 보장한다(라우트 테스트는 DB 없이
/// 스텁으로 검증 가능). `@testable` 노출 없이 public.
public enum ReleaseOrdering {
    /// SemVer precedence **내림차순**(newest-first) 비교 술어(`sorted(by:)`용).
    /// 동률 precedence면 createdAt 오름차순, 그것도 동률이면 precedence 정규형 문자열로 최종 tie-break해
    /// 전순서를 보장한다(같은 precedence는 (package, version) 유니크상 사실상 발생하지 않으나 스텁
    /// 픽스처의 결정성까지 고정).
    public static func precedenceDescending(
        _ a: SemanticVersion, _ b: SemanticVersion, _ ca: Date?, _ cb: Date?
    ) -> Bool {
        if a != b { return a > b }
        let (da, db) = (ca ?? .distantPast, cb ?? .distantPast)
        if da != db { return da < db }
        return a.precedenceDescription < b.precedenceDescription
    }

    /// `Link rel="latest-version"` 대상. non-yanked 중 최고 precedence이되, stable이 하나라도 있으면
    /// prerelease는 제외하고 stable 최고를, 전부 prerelease면 prerelease 최고를 고른다(SE-0292 규칙).
    /// 전부 yanked면 nil(라우트는 latest Link 생략).
    public static func selectLatest(_ items: [ReleaseListItem]) -> SemanticVersion? {
        let candidates = items.filter { !$0.isYanked }.map(\.version)
        guard !candidates.isEmpty else { return nil }
        let stable = candidates.filter { $0.prerelease.isEmpty }
        return (stable.isEmpty ? candidates : stable).max()
    }

    /// swift-tools-version **오름차순** 비교 술어. 정규형 문자열을 ``SwiftToolsVersion``으로 파싱해
    /// 수치 전순서로 비교한다(`"5.9" < "5.10"`). 동률이면 raw 문자열로 tie-break, 파싱 불가한 비정상
    /// 입력은 사전식으로 떨어뜨려(silent 0 강제 금지) 항상 결정적이다.
    public static func toolsVersionAscending(_ a: String, _ b: String) -> Bool {
        switch (try? SwiftToolsVersion(a), try? SwiftToolsVersion(b)) {
        case let (x?, y?):
            return x != y ? x < y : a < b
        default:
            return a < b
        }
    }
}
