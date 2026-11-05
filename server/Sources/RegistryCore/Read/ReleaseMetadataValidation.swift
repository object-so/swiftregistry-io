import Foundation

extension ReleaseMetadata {
    public static let maxBytes = 65_536
    public static let maxDepth = 16
    public static let maxNodes = 2048

    public struct ValidationError: Error, Sendable, Equatable {
        public let detail: String
    }

    /// 디코드된 multipart 바이트를 받는다. 서명 검증과 저장은 이 바이트를 공유한다.
    public static func validate(_ bytes: [UInt8]) throws -> ReleaseMetadata {
        func invalid(_ detail: String) -> ValidationError { ValidationError(detail: "metadata: " + detail) }
        guard bytes.count <= maxBytes else { throw invalid("64 KiB 크기 상한을 초과했습니다.") }
        guard let raw = String(bytes: bytes, encoding: .utf8) else { throw invalid("UTF-8 JSON 객체여야 합니다.") }
        // Foundation 파서에 넘기기 전에 중첩을 제한한다(문자열 내부 괄호는 제외).
        let whitespace: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D]
        guard bytes.first(where: { !whitespace.contains($0) }) == 0x7B else {
            throw invalid("최상위 값은 JSON 객체여야 합니다.")
        }
        var depth = 0, quoted = false, escaped = false
        var lastSignificant: UInt8?
        for byte in bytes {
            if quoted {
                if escaped { escaped = false }
                else if byte == 0x5C { escaped = true }
                else if byte == 0x22 { quoted = false }
            } else if byte == 0x22 { quoted = true }
            else if byte == 0x7B || byte == 0x5B {
                depth += 1
                guard depth <= maxDepth else { throw invalid("중첩 깊이 상한 16을 초과했습니다.") }
            } else if byte == 0x7D || byte == 0x5D {
                guard lastSignificant != 0x2C else { throw invalid("JSON의 마지막 쉼표는 허용하지 않습니다.") }
                depth -= 1
            }
            if !quoted, !whitespace.contains(byte) { lastSignificant = byte }
        }
        let parsed: Any
        do { parsed = try JSONSerialization.jsonObject(with: Data(bytes), options: [.fragmentsAllowed]) }
        catch { throw invalid("유효한 JSON 객체여야 합니다.") }
        guard let object = parsed as? [String: Any] else { throw invalid("최상위 값은 JSON 객체여야 합니다.") }
        // 문법·깊이 검증 뒤 문자열 토큰을 읽어 객체별 중복 키를 검사한다.
        // String의 정규화 동등성 대신 디코드된 Unicode scalar를 그대로 비교한다.
        var objectKeys: [Set<[UInt32]>?] = []
        var index = 0
        while index < bytes.count {
            switch bytes[index] {
            case 0x7B: objectKeys.append([])
            case 0x5B: objectKeys.append(nil)
            case 0x7D, 0x5D: objectKeys.removeLast()
            case 0x22:
                let start = index
                index += 1
                while index < bytes.count {
                    if bytes[index] == 0x5C { index += 2; continue }
                    if bytes[index] == 0x22 { break }
                    index += 1
                }
                var next = index + 1
                while next < bytes.count, whitespace.contains(bytes[next]) { next += 1 }
                if next < bytes.count, bytes[next] == 0x3A {
                    let key: String
                    do { key = try JSONDecoder().decode(String.self, from: Data(bytes[start...index])) }
                    catch { throw invalid("유효한 JSON 키여야 합니다.") }
                    let scalars = key.unicodeScalars.map(\.value)
                    let container = objectKeys.count - 1
                    guard objectKeys[container]!.insert(scalars).inserted else {
                        throw invalid("같은 객체의 중복 키는 허용하지 않습니다.")
                    }
                }
            default: break
            }
            index += 1
        }
        var nodes = 0
        func walk(_ value: Any) throws {
            nodes += 1
            guard nodes <= maxNodes else { throw invalid("값 개수 상한 2048을 초과했습니다.") }
            if let dict = value as? [String: Any] {
                for (key, child) in dict {
                    guard !key.contains("\0") else { throw invalid("JSONB는 NUL 문자를 지원하지 않습니다.") }
                    try walk(child)
                }
            } else if let array = value as? [Any] {
                for child in array { try walk(child) }
            } else if let string = value as? String, string.contains("\0") {
                throw invalid("JSONB는 NUL 문자를 지원하지 않습니다.")
            }
        }
        try walk(object)
        func string(_ dict: [String: Any], _ key: String, _ path: String) throws -> String? {
            guard let value = dict[key] else { return nil }
            guard let text = value as? String else { throw invalid("\(path).\(key)는 문자열이어야 합니다.") }
            return text
        }
        func url(_ value: String, _ path: String) throws {
            guard !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                  !value.contains(where: { $0.isWhitespace || $0.isNewline }),
                  value.range(of: #"%(?![0-9A-Fa-f]{2})"#, options: .regularExpression) == nil,
                  let components = URLComponents(string: value),
                  let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = components.host, !host.isEmpty, components.url != nil else {
                throw invalid("\(path)는 http/https 절대 URL이어야 합니다.")
            }
        }
        func person(_ value: Any, _ path: String, organization: Bool) throws {
            guard let dict = value as? [String: Any] else { throw invalid("\(path)는 객체여야 합니다.") }
            guard try string(dict, "name", path) != nil else { throw invalid("\(path).name은 필수입니다.") }
            _ = try string(dict, "description", path)
            if let email = try string(dict, "email", path) {
                guard email.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil else {
                    throw invalid("\(path).email 형식이 잘못되었습니다.")
                }
            }
            if let text = try string(dict, "url", path) { try url(text, path + ".url") }
            if !organization, let child = dict["organization"] { try person(child, path + ".organization", organization: true) }
        }
        if let author = object["author"] { try person(author, "author", organization: false) }
        _ = try string(object, "description", "metadata")
        for key in ["licenseURL", "readmeURL"] {
            if let text = try string(object, key, "metadata") { try url(text, key) }
        }
        if let repositories = object["repositoryURLs"] {
            guard let array = repositories as? [String] else { throw invalid("repositoryURLs는 문자열 배열이어야 합니다.") }
            for (index, text) in array.enumerated() { try url(text, "repositoryURLs[\(index)]") }
        }
        if let time = try string(object, "originalPublicationTime", "metadata") {
            // RFC 3339: 날짜와 시각 및 명시적인 UTC/offset이 모두 필요하다.
            let pattern = #"^\d{4}-\d{2}-\d{2}[Tt]\d{2}:\d{2}:\d{2}(\.\d+)?([Zz]|[+-]\d{2}:\d{2})$"#
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let fields = time.prefix(19).split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            guard fields.count == 6,
                  let date = calendar.date(from: DateComponents(year: fields[0], month: fields[1], day: fields[2])),
                  calendar.component(.year, from: date) == fields[0],
                  calendar.component(.month, from: date) == fields[1],
                  calendar.component(.day, from: date) == fields[2],
                  fields[3] < 24, fields[4] < 60, fields[5] < 60,
                  time.range(of: pattern, options: .regularExpression) != nil,
                  formatter.date(from: time.uppercased()) != nil || fractional.date(from: time.uppercased()) != nil else {
                throw invalid("originalPublicationTime은 RFC 3339 date-time이어야 합니다.")
            }
        }
        return ReleaseMetadata(rawJSON: raw)
    }
}
