import XCTest
@testable import RegistryCore

final class SearchQueryTests: XCTestCase {
    func testORPrecedesExplicitAndImplicitAND() throws {
        let scopes: SearchQuery = .or(.term(.scope, "apple"), .term(.scope, "vapor"))
        let expected: SearchQuery = .and(.term(nil, "networking"), scopes)
        XCTAssertEqual(try SearchQuery.parse("networking scope:apple OR scope:vapor"), expected)
        XCTAssertEqual(try SearchQuery.parse("networking AND scope:apple OR scope:vapor"), expected)
    }
    func testQuotesNOTAndQualifiers() throws {
        let excludedScope: SearchQuery = .not(.term(.scope, "example"))
        let authorQuery: SearchQuery = .and(.term(.author, "Mona Lisa"), excludedScope)
        XCTAssertEqual(try SearchQuery.parse("author:\"Mona Lisa\" NOT scope:example"), authorQuery)
        let excludedName: SearchQuery = .not(.term(.name, "old"))
        let phraseQuery: SearchQuery = .and(.term(nil, "openapi generator"), excludedName)
        XCTAssertEqual(try SearchQuery.parse("\"openapi generator\" -name:old"), phraseQuery)
        XCTAssertEqual(try SearchQuery.parse("\"https://example.com\""), .term(nil, "https://example.com"))
        let fields: [String] = ["scope", "name", "description", "author"]
        for field in fields {
            let query: String = field + ":value"
            let parsedField: SearchQuery.Field? = SearchQuery.Field(rawValue: field)
            let expected: SearchQuery = .term(parsedField, "value")
            XCTAssertEqual(try SearchQuery.parse(query), expected)
        }
        XCTAssertEqual(try SearchQuery.parse(#"author:"Mona \"Lisa\"""#), .term(.author, #"Mona "Lisa""#))
        let purl = try SearchQuery.purl("swift/Mona/LinkedList@1.1.1")
        XCTAssertEqual(purl.scope, "mona"); XCTAssertEqual(purl.name, "linkedlist"); XCTAssertEqual(purl.version, "1.1.1")
    }
    func testInvalidSyntaxHasUsefulErrors() throws {
        let invalidInputs: [String] = [
            "tag:value", "author:", "\"unterminated", "x OR", "OR x", "x OR OR y",
            "x AND", "NOT", "\"\"", "pkg:npm/a/b", "pkg:swift/a/b@bad",
        ]
        for input in invalidInputs {
            XCTAssertThrowsError(try SearchQuery.parse(input)) { error in
                let queryError: SearchQueryError? = error as? SearchQueryError
                let descriptionIsEmpty: Bool = queryError?.description.isEmpty ?? true
                XCTAssertFalse(descriptionIsEmpty, input)
            }
        }
    }
    func testByteTokenAndOperatorLimits() throws {
        XCTAssertNotNil(try SearchQuery.parse(String(repeating: "a", count: 256)))
        XCTAssertThrowsError(try SearchQuery.parse(String(repeating: "가", count: 86)))
        let tokens: [String] = Array(repeating: "x", count: 33)
        let allowedOperators: [String] = Array(repeating: "NOT", count: 16)
        let excessOperators: [String] = Array(repeating: "NOT", count: 17)
        let implicitOperators: [String] = Array(repeating: "x", count: 18)
        let tokenQuery: String = tokens.joined(separator: " ")
        let allowedOperatorQuery: String = allowedOperators.joined(separator: " ") + " x"
        let excessOperatorQuery: String = excessOperators.joined(separator: " ") + " x"
        let implicitOperatorQuery: String = implicitOperators.joined(separator: " ")
        XCTAssertThrowsError(try SearchQuery.parse(tokenQuery))
        XCTAssertNotNil(try SearchQuery.parse(allowedOperatorQuery))
        XCTAssertThrowsError(try SearchQuery.parse(excessOperatorQuery))
        XCTAssertThrowsError(try SearchQuery.parse(implicitOperatorQuery))
        XCTAssertNil(try SearchQuery.parse(" \t\n"))
    }
    func testLIKEEscapesLiteralMetacharacters() {
        XCTAssertEqual(SearchQuery.substringPattern("a%_\\b"), "%a\\%\\_\\\\b%")
    }
}
