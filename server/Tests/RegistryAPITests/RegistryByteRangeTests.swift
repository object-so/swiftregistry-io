import Testing
@testable import RegistryAPI

/// RFC 7233 단일 바이트 구간 파서. 보안상 민감하므로 엣지를 망라한다.
struct RegistryByteRangeTests {
    private let total: Int64 = 1000

    @Test
    func noHeaderOrEmptyTotal() {
        #expect(RegistryByteRange.parse(nil, total: total) == RegistryByteRange.Outcome.none)
        #expect(RegistryByteRange.parse("bytes=0-99", total: 0) == RegistryByteRange.Outcome.none)   // 빈 객체.
    }

    @Test
    func closedRange() {
        #expect(RegistryByteRange.parse("bytes=0-99", total: total) == .satisfiable(ByteRange(start: 0, end: 99)))
        #expect(RegistryByteRange.parse("bytes=200-299", total: total) == .satisfiable(ByteRange(start: 200, end: 299)))
        // end가 EOF 초과 → total-1로 clamp.
        #expect(RegistryByteRange.parse("bytes=900-5000", total: total) == .satisfiable(ByteRange(start: 900, end: 999)))
    }

    @Test
    func openEndedRange() {
        #expect(RegistryByteRange.parse("bytes=500-", total: total) == .satisfiable(ByteRange(start: 500, end: 999)))
        #expect(RegistryByteRange.parse("bytes=0-", total: total) == .satisfiable(ByteRange(start: 0, end: 999)))
    }

    @Test
    func suffixRange() {
        #expect(RegistryByteRange.parse("bytes=-100", total: total) == .satisfiable(ByteRange(start: 900, end: 999)))
        // suffix가 전체보다 크면 0부터.
        #expect(RegistryByteRange.parse("bytes=-5000", total: total) == .satisfiable(ByteRange(start: 0, end: 999)))
        // suffix 0 → 만족 불가.
        #expect(RegistryByteRange.parse("bytes=-0", total: total) == .unsatisfiable)
    }

    @Test
    func testUnsatisfiable() {
        #expect(RegistryByteRange.parse("bytes=1000-1100", total: total) == .unsatisfiable)   // start ≥ total.
        #expect(RegistryByteRange.parse("bytes=2000-", total: total) == .unsatisfiable)
    }

    @Test
    func malformedIgnored() {
        for bad in ["bananas", "bytes=", "bytes=-", "bytes=abc-def", "bytes=10-5", "bytes=-x", "bytes=x-", "items=0-9", "bytes=0-9,20-29"] {
            #expect(RegistryByteRange.parse(bad, total: total) == RegistryByteRange.Outcome.none, "should ignore '\(bad)'")
        }
    }

    @Test
    func overflowDigitsIgnored() {
        // 19+ 자리(Int64 오버플로 위험)는 무시.
        #expect(RegistryByteRange.parse("bytes=99999999999999999999-0", total: total) == RegistryByteRange.Outcome.none)
    }
}
