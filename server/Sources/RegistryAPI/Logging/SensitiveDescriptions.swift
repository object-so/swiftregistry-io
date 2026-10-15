import RegistryCore

extension SignupRequest: CustomStringConvertible, CustomDebugStringConvertible {
    var description: String { "SignupRequest([REDACTED])" }
    var debugDescription: String { description }
}

extension LoginRequest: CustomStringConvertible, CustomDebugStringConvertible {
    var description: String { "LoginRequest([REDACTED])" }
    var debugDescription: String { description }
}

extension JFrogProbeRequest: CustomStringConvertible, CustomDebugStringConvertible {
    var description: String { "JFrogProbeRequest([REDACTED])" }
    var debugDescription: String { description }
}

extension CreatedTokenResponse: CustomStringConvertible, CustomDebugStringConvertible {
    var description: String { "CreatedTokenResponse([REDACTED])" }
    var debugDescription: String { description }
}

extension StoredUser: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "StoredUser([REDACTED])" }
    public var debugDescription: String { description }
}

extension NewSessionRecord: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "NewSessionRecord([REDACTED])" }
    public var debugDescription: String { description }
}

extension NewTokenRecord: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "NewTokenRecord([REDACTED])" }
    public var debugDescription: String { description }
}
