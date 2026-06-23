import Vapor
import RegistryCore

// MARK: - 발급용 TokenHasher 주입(StorageKey)

struct TokenHasherKey: StorageKey {
    typealias Value = TokenHasher
}

extension Application {
    /// 부팅 시 `TOKEN_HASH_PEPPER`로 만든 **발급용** 해셔. 인증기와 **동일 인스턴스**라 발급 토큰의 해시가
    /// 인증 시점 해시와 일치한다. nil(pepper 없음, dev/test) → 토큰 발급 비활성(503, fail-closed).
    /// 설정은 ``configurePublishAuth(_:pepper:envToken:)``가 pepper 해석 시점에 함께 한다.
    var tokenHasher: TokenHasher? {
        get { storage[TokenHasherKey.self] }
        set { storage[TokenHasherKey.self] = newValue }
    }
}
