import Foundation
import Testing
@testable import RegistryCore

struct ReleaseMetadataValidationTests {
    @Test func validMetadataPreservesOriginalBytesAndUnknownFields() throws {
        let raw = #"{ "z":1.2300,"unknown":{"array":[true,null,1,"문자"]},"author":{"name":"A","email":"a@example.com","url":"https://example.com","organization":{"name":"Org","email":"org@example.com","description":"D","url":"http://example.com"}},"description":"D","licenseURL":"https://example.com/license","readmeURL":"http://example.com/readme","repositoryURLs":["https://example.com/repo"],"originalPublicationTime":"2024-02-29T23:59:59.123+09:00" }"#
        #expect(try ReleaseMetadata.validate(Array(raw.utf8)).rawJSON == raw)
        #expect(try ReleaseMetadata.validate(Array("{}".utf8)) == .empty)
    }

    @Test(arguments: [
        "[]", "null", "true", "\"text\"", "{", "", #"{"x":1,}"#, #"{"x":[1,]}"#,
        #"{"author":null}"#, #"{"author":"A"}"#, #"{"author":{}}"#,
        #"{"author":{"name":1}}"#, #"{"author":{"name":"A","organization":[]}}"#,
        #"{"author":{"name":"A","organization":{}}}"#,
        #"{"author":{"name":"A","email":42}}"#, #"{"author":{"name":"A","email":"wrong"}}"#,
        #"{"author":{"name":"A","description":false}}"#,
        #"{"author":{"name":"A","url":"/relative"}}"#,
        #"{"author":{"name":"A","organization":{"name":"Org","url":"ftp://example.com"}}}"#,
        #"{"description":false}"#, #"{"licenseURL":1}"#, #"{"licenseURL":"https:///"}"#,
        #"{"readmeURL":"file:///secret"}"#, #"{"readmeURL":"https://example.com/%XX"}"#, #"{"readmeURL":"https://example.com/a b"}"#,
        #"{"repositoryURLs":"https://example.com"}"#, #"{"repositoryURLs":[1]}"#,
        #"{"repositoryURLs":["git@example.com:repo"]}"#,
        #"{"originalPublicationTime":42}"#, #"{"originalPublicationTime":"yesterday"}"#,
        #"{"originalPublicationTime":"2024-01-01"}"#, #"{"originalPublicationTime":"2024-01-01T12:00:00"}"#,
        #"{"originalPublicationTime":"2023-02-29T12:00:00Z"}"#,
        #"{"originalPublicationTime":"2024-01-01T24:00:00Z"}"#,
        #"{"unknown":"\u0000"}"#
    ])
    func invalidKnownFieldsAreRejected(_ raw: String) {
        #expect(throws: ReleaseMetadata.ValidationError.self) { try ReleaseMetadata.validate(Array(raw.utf8)) }
    }

    @Test(arguments: [
        #"{"a":1,"a":2}"#, #"{"x":{"a":1,"a":2}}"#,
        #"{"x":[{"a":1,"\u0061":2}]}"#, #"{"a":1,"\u0061":2}"#,
        #"{"\uD83D\uDE00":1,"😀":2}"#
    ])
    func duplicateDecodedKeysAreRejected(_ raw: String) {
        #expect(throws: ReleaseMetadata.ValidationError.self) { try ReleaseMetadata.validate(Array(raw.utf8)) }
    }

    @Test func sameKeysInDifferentObjectsAndUnnormalizedKeysAreAllowed() throws {
        let raw = #"{"a":{"key":1},"b":[{"key":2}],"é":1,"e\u0301":2}"#
        #expect(try ReleaseMetadata.validate(Array(raw.utf8)).rawJSON == raw)
    }

    @Test func byteDepthAndNodeLimitsAreEnforced() throws {
        let prefix = "{\"extra\":\""
        let suffix = "\"}"
        let exact = prefix + String(repeating: "x", count: ReleaseMetadata.maxBytes - prefix.utf8.count - suffix.utf8.count) + suffix
        #expect(try ReleaseMetadata.validate(Array(exact.utf8)).rawJSON == exact)
        #expect(throws: ReleaseMetadata.ValidationError.self) { try ReleaseMetadata.validate(Array((exact + " ").utf8)) }
        let deep = "{\"x\":" + String(repeating: "[", count: 16) + "0" + String(repeating: "]", count: 16) + "}"
        #expect(throws: ReleaseMetadata.ValidationError.self) { try ReleaseMetadata.validate(Array(deep.utf8)) }
        let wide = "{\"x\":[" + Array(repeating: "0", count: 2048).joined(separator: ",") + "]}"
        #expect(throws: ReleaseMetadata.ValidationError.self) { try ReleaseMetadata.validate(Array(wide.utf8)) }
        #expect(try ReleaseMetadata.validate(Array(#"{"text":"[[[\\\"{{{"}"#.utf8)).rawJSON.contains("text"))
        #expect(throws: ReleaseMetadata.ValidationError.self) { try ReleaseMetadata.validate([0xFF]) }
    }
}
