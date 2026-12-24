import Testing
@testable import RegistryCore

struct SearchQueryTests {
    @Test func orPrecedesExplicitAndImplicitAND() throws {
        let scopes: SearchQuery = .or(.term(.scope, "apple"), .term(.scope, "vapor"))
        let expected: SearchQuery = .and(.term(nil, "networking"), scopes)
        #expect(try SearchQuery.parse("networking scope:apple OR scope:vapor") == expected)
        #expect(try SearchQuery.parse("networking AND scope:apple OR scope:vapor") == expected)
    }
    @Test func quotesNOTAndQualifiers() throws {
        let excludedScope: SearchQuery = .not(.term(.scope, "example"))
        let authorQuery: SearchQuery = .and(.term(.author, "Mona Lisa"), excludedScope)
        #expect(try SearchQuery.parse("author:\"Mona Lisa\" NOT scope:example") == authorQuery)
        let excludedName: SearchQuery = .not(.term(.name, "old"))
        let phraseQuery: SearchQuery = .and(.term(nil, "openapi generator"), excludedName)
        #expect(try SearchQuery.parse("\"openapi generator\" -name:old") == phraseQuery)
        #expect(try SearchQuery.parse("\"https://example.com\"") == .term(nil, "https://example.com"))
        let fields: [String] = ["scope", "name", "description", "author"]
        for field in fields {
            let query: String = field + ":value"
            let parsedField: SearchQuery.Field? = SearchQuery.Field(rawValue: field)
            let expected: SearchQuery = .term(parsedField, "value")
            #expect(try SearchQuery.parse(query) == expected)
        }
        #expect(try SearchQuery.parse(#"author:"Mona \"Lisa\"""#) == .term(.author, #"Mona "Lisa""#))
        let purl = try SearchQuery.purl("swift/Mona/LinkedList@1.1.1")
        #expect(purl.scope == "mona"); #expect(purl.name == "linkedlist"); #expect(purl.version == "1.1.1")
    }
    @Test func invalidSyntaxHasUsefulErrors() throws {
        let invalidInputs: [String] = [
            "tag:value", "author:", "\"unterminated", "x OR", "OR x", "x OR OR y",
            "x AND", "NOT", "\"\"", "pkg:npm/a/b", "pkg:swift/a/b@bad",
        ]
        for input in invalidInputs {
            let error = #expect(throws: (any Error).self) { try SearchQuery.parse(input) }
            let queryError: SearchQueryError? = error as? SearchQueryError
            let descriptionIsEmpty: Bool = queryError?.description.isEmpty ?? true
            #expect(!descriptionIsEmpty, "\(input)")
        }
    }
    @Test func byteTokenAndOperatorLimits() throws {
        #expect(try SearchQuery.parse(String(repeating: "a", count: 256)) != nil)
        #expect(throws: (any Error).self) { try SearchQuery.parse(String(repeating: "가", count: 86)) }
        let tokens: [String] = Array(repeating: "x", count: 33)
        let allowedOperators: [String] = Array(repeating: "NOT", count: 16)
        let excessOperators: [String] = Array(repeating: "NOT", count: 17)
        let implicitOperators: [String] = Array(repeating: "x", count: 18)
        let tokenQuery: String = tokens.joined(separator: " ")
        let allowedOperatorQuery: String = allowedOperators.joined(separator: " ") + " x"
        let excessOperatorQuery: String = excessOperators.joined(separator: " ") + " x"
        let implicitOperatorQuery: String = implicitOperators.joined(separator: " ")
        #expect(throws: (any Error).self) { try SearchQuery.parse(tokenQuery) }
        #expect(try SearchQuery.parse(allowedOperatorQuery) != nil)
        #expect(throws: (any Error).self) { try SearchQuery.parse(excessOperatorQuery) }
        #expect(throws: (any Error).self) { try SearchQuery.parse(implicitOperatorQuery) }
        #expect(try SearchQuery.parse(" \t\n") == nil)
    }
    @Test func likeEscapesLiteralMetacharacters() {
        #expect(SearchQuery.substringPattern("a%_\\b") == "%a\\%\\_\\\\b%")
    }
}
