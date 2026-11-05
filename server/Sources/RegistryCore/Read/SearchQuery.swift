import Foundation

public struct SearchQueryError: Error, Equatable, Sendable, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// SE-0536's deliberately small AIP-160 subset: NOT > OR > AND.
public indirect enum SearchQuery: Equatable, Sendable {
    public enum Field: String, Sendable { case scope, name, description, author, pkg }
    case term(Field?, String)
    case and(SearchQuery, SearchQuery)
    case or(SearchQuery, SearchQuery)
    case not(SearchQuery)

    public static func parse(_ text: String) throws -> SearchQuery? {
        guard text.utf8.count <= 256 else { throw SearchQueryError("search query exceeds 256 bytes") }
        var parser = try Parser(text)
        return try parser.parse()
    }

    /// Escape SQL LIKE metacharacters before adding the substring wildcards.
    public static func substringPattern(_ value: String) -> String {
        "%" + value.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_") + "%"
    }

    public static func purl(_ value: String) throws -> (scope: String, name: String, version: String?) {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "swift" else { throw SearchQueryError("pkg requires swift/scope/name[@version]") }
        let tail = parts[2].split(separator: "@", omittingEmptySubsequences: false)
        guard (1...2).contains(tail.count) else { throw SearchQueryError("invalid pkg version") }
        do {
            let scope = try Scope(String(parts[1])).value
            let name = try PackageName(String(tail[0])).value
            let version = tail.count == 2 ? try SemanticVersion(String(tail[1])).precedenceDescription : nil
            return (scope, name, version)
        } catch { throw SearchQueryError("invalid pkg scope, name or version") }
    }
}

private struct Parser {
    private enum Token: Equatable { case term(SearchQuery.Field?, String), and, or, not }
    private var tokens: [Token] = []
    private var cursor = 0
    private var operators = 0

    init(_ text: String) throws {
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            if chars[i].isWhitespace { i += 1; continue }
            if chars[i] == "-" { tokens.append(.not); i += 1; continue }
            var value = ""
            var quoted = false
            var sawQuote = false
            var qualifierColon: String.Index?
            while i < chars.count, quoted || !chars[i].isWhitespace {
                let char = chars[i]
                if quoted, char == "\\", i + 1 < chars.count,
                   chars[i + 1] == "\"" || chars[i + 1] == "\\" {
                    value.append(chars[i + 1]); i += 2; continue
                }
                if char == "\"" { quoted.toggle(); sawQuote = true }
                else {
                    if char == ":", !quoted, qualifierColon == nil { qualifierColon = value.endIndex }
                    value.append(char)
                }
                i += 1
            }
            guard !quoted else { throw SearchQueryError("unclosed quote") }
            guard !value.isEmpty else { throw SearchQueryError("empty search term") }
            if !sawQuote, ["AND", "OR", "NOT"].contains(value) {
                tokens.append(value == "AND" ? .and : value == "OR" ? .or : .not)
            } else if let colon = qualifierColon {
                guard let field = SearchQuery.Field(rawValue: String(value[..<colon])) else {
                    throw SearchQueryError("unknown search qualifier")
                }
                let literal = String(value[value.index(after: colon)...])
                guard !literal.isEmpty else { throw SearchQueryError("empty qualifier value") }
                if field == .pkg { _ = try SearchQuery.purl(literal) }
                tokens.append(.term(field, literal))
            } else { tokens.append(.term(nil, value)) }
            guard tokens.count <= 32 else { throw SearchQueryError("search query exceeds 32 tokens") }
        }
        guard tokens.count <= 32 else { throw SearchQueryError("search query exceeds 32 tokens") }
    }

    mutating func parse() throws -> SearchQuery? {
        guard !tokens.isEmpty else { return nil }
        var result = try disjunction()
        while cursor < tokens.count {
            if tokens[cursor] == .and { cursor += 1 }
            try countOperator()
            result = .and(result, try disjunction())
        }
        return result
    }

    private mutating func countOperator() throws {
        operators += 1
        guard operators <= 16 else { throw SearchQueryError("search query exceeds 16 operators") }
    }

    private mutating func disjunction() throws -> SearchQuery {
        var result = try unary()
        while cursor < tokens.count, tokens[cursor] == .or {
            cursor += 1
            try countOperator()
            result = .or(result, try unary())
        }
        return result
    }

    private mutating func unary() throws -> SearchQuery {
        guard cursor < tokens.count else { throw SearchQueryError("missing search operand") }
        let token = tokens[cursor]
        cursor += 1
        switch token {
        case .term(let field, let value): return .term(field, value)
        case .not:
            try countOperator()
            return .not(try unary())
        case .and, .or: throw SearchQueryError("empty logical operand")
        }
    }
}
