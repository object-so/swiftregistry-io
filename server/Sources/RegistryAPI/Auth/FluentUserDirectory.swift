import Fluent
import Foundation
import RegistryCore

/// ``UserDirectory``의 운영 구현(요청 DB 바인딩). 이메일은 호출부가 정규화해 넘긴다(DB는 lower(email) CHECK·UNIQUE).
struct FluentUserDirectory: UserDirectory {
    let database: any Database

    func findByEmail(_ email: String) async throws -> StoredUser? {
        guard let user = try await User.query(on: database).filter(\.$email == email).first() else { return nil }
        return StoredUser(id: try user.requireID(), email: user.email, name: user.name, passwordHash: user.passwordHash)
    }

    func create(email: String, name: String, passwordHash: String) async throws -> Bool {
        let user = User(email: email, name: name, passwordHash: passwordHash)
        do {
            try await user.create(on: database)
            return true
        } catch {
            // 이메일 중복(UNIQUE 위반)은 열거 방지를 위해 false로 흡수한다. 그 외 오류는 전파(500).
            if FluentTokenStore.isUniqueViolation(error) { return false }
            throw error
        }
    }
}
