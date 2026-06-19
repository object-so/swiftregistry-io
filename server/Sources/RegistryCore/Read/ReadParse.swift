import Foundation

/// URL 경로 세그먼트(scope/name/version)를 도메인 값 타입으로 파싱하고, 실패를 read-path 도메인
/// 오류(``RegistryReadError``)로 매핑하는 공유 헬퍼. ``FluentPackageQuery``와 ``InMemoryPackageQuery``가
/// 동일하게 사용해 두 구현이 같은 오류 의미(`.invalidScope`/`.invalidName`/`.invalidVersion`)를 낸다.
enum ReadParse {
    static func scope(_ raw: String) throws -> Scope {
        do { return try Scope(raw) } catch { throw RegistryReadError.invalidScope }
    }
    static func name(_ raw: String) throws -> PackageName {
        do { return try PackageName(raw) } catch { throw RegistryReadError.invalidName }
    }
    static func version(_ raw: String) throws -> SemanticVersion {
        do { return try SemanticVersion(raw) } catch { throw RegistryReadError.invalidVersion }
    }
}
