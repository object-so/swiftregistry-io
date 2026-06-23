import Vapor
import RegistryCore

// MARK: - PasswordHashing 주입(StorageKey — 테스트가 낮은 cost를 주입할 수 있도록)

struct PasswordHasherKey: StorageKey {
    typealias Value = any PasswordHashing
}

extension Application {
    /// 비밀번호 해셔(운영 기본 bcrypt cost 12). 테스트는 속도를 위해 낮은 cost를 주입한다.
    var passwordHasher: (any PasswordHashing)? {
        get { storage[PasswordHasherKey.self] }
        set { storage[PasswordHasherKey.self] = newValue }
    }
}

extension Request {
    /// 이 요청에 사용할 비밀번호 해셔(미구성이면 nil — 컨트롤러가 fail-closed 500).
    var passwordHasher: (any PasswordHashing)? {
        application.passwordHasher
    }
}

/// 비밀번호 해셔를 구성한다(`app.passwordHasher` 등록) — 운영은 bcrypt(cost 12).
func configurePasswordHasher(_ app: Application) {
    app.passwordHasher = BcryptPasswordHasher()
}
