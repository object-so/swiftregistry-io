/// GC는 일반 발행의 전체 SHA 키만 다뤄 데모·legacy·기타 객체를 보존한다.
public enum SourceArchiveStorageKey {
    public static func isCanonical(_ key: String) -> Bool {
        let parts = key.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4,
              let scope = try? Scope(parts[0]), scope.value == parts[0],
              let name = try? PackageName(parts[1]), name.value == parts[1],
              let version = try? SemanticVersion(parts[2]), version.precedenceDescription == parts[2]
        else { return false }

        let prefix = "source-archive-"
        let suffix = ".zip"
        guard parts[3].hasPrefix(prefix), parts[3].hasSuffix(suffix) else { return false }
        return Checksum.isSHA256Hex(String(parts[3].dropFirst(prefix.count).dropLast(suffix.count)))
    }
}
