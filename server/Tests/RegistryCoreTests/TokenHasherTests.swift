import Foundation
import Testing
@testable import RegistryCore

/// ``TokenHasher`` — pepper 적용 토큰 해시·생성·상수시간 비교(순수, DB/HTTP 무관, CI에서 완전 실행).
@Suite struct TokenHasherTests {
    @Test func emptyPepperIsRejected() {
        #expect(throws: TokenHasherError.missingPepper) { _ = try TokenHasher(pepper: "") }
    }

    @Test func sameInputSameHashDifferentPepperDiffers() throws {
        let a = try TokenHasher(pepper: "pepper-one")
        let b = try TokenHasher(pepper: "pepper-two")
        #expect(a.hash("swr_token") == a.hash("swr_token"))          // 결정적
        #expect(a.hash("swr_token") != b.hash("swr_token"))          // pepper가 다르면 해시도 다름
        #expect(a.hash("swr_token") != a.hash("swr_other"))          // 입력이 다르면 해시도 다름
    }

    @Test func hashIsLowercaseHex64() throws {
        let hasher = try TokenHasher(pepper: "p")
        let hash = hasher.hash("swr_anything")
        #expect(hash.count == 64)
        #expect(hash.allSatisfy { $0.isHexDigit && ($0.isNumber || $0.isLowercase) })
        #expect(Integrity.isSHA256Hex(hash))   // Token.tokenHash CHECK 정규식과 동일 형식
    }

    @Test func generateProducesPrefixedVerifiableUniqueTokens() throws {
        let hasher = try TokenHasher(pepper: "secret-pepper")
        let first = hasher.generate()
        let second = hasher.generate()
        #expect(first.plaintext.hasPrefix(TokenHasher.plaintextPrefix))
        // 평문에 URL-unsafe 문자가 없다(netrc/헤더 안전).
        #expect(first.plaintext.dropFirst(TokenHasher.plaintextPrefix.count)
            .allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        // 반환 hash는 평문을 다시 해시한 값과 같다(검증 경로 동치).
        #expect(hasher.hash(first.plaintext) == first.hash)
        // 무작위라 매번 다르다(평문·해시 모두).
        #expect(first.plaintext != second.plaintext)
        #expect(first.hash != second.hash)
    }

    @Test func constantTimeEquals() {
        #expect(TokenHasher.constantTimeEquals("abc123", "abc123"))
        #expect(!TokenHasher.constantTimeEquals("abc123", "abc124"))
        #expect(!TokenHasher.constantTimeEquals("abc", "abcd"))
    }

    @Test func serviceCredentialsHaveADistinctRedactedFormat() throws {
        let hasher = try TokenHasher(pepper: "fixture-pepper")
        let first = hasher.generateServiceCredential(), second = hasher.generateServiceCredential()
        #expect(first.plaintext.hasPrefix(TokenHasher.serviceCredentialPrefix))
        #expect(first.plaintext.utf8.count == 50)
        #expect(hasher.generate().plaintext.utf8.count == 47)
        #expect(first.plaintext != second.plaintext)
        #expect(first.hash == hasher.hash(first.plaintext))
        #expect(Checksum.isSHA256Hex(first.hash))
        #expect(LogRedactor().redact(first.plaintext) == LogRedactor.replacement)
        #expect(LogRedactor().redactAuditPayload(first.plaintext) == LogRedactor.replacement)
    }
}
