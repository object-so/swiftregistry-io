import Foundation
import XCTVapor
@testable import RegistryAPI

/// fail-closed 회귀 방지: Redis/S3 미설정을 "skipped"(준비도 무영향)로 처리하면 세션·rate
/// limit(Redis)·publish(S3)가 실제로는 동작 불가한데도 /readyz가 200을 반환할 수 있다.
final class ReadyTests: XCTestCase {
    /// .testing 환경은 기본적으로 REDIS_URL/S3를 설정하지 않는다 — 이 상태에서 /readyz는
    /// 준비 실패(503)를 반환하고, redis/s3 체크는 "unconfigured"로 명시되어야 한다.
    func testReadyzFailsClosedWhenRedisAndS3Unconfigured() async throws {
        // 로컬 개발 환경은 .env(direnv)에 REDIS_URL이 설정돼 있을 수 있어 "down"(연결
        // 실패)으로 갈릴 수 있다 — configure(app)가 부팅 시 1회만 읽으므로(사후
        // app.redis.configuration 재설정은 미지원, "Modifying configuration is not
        // supported") 환경 무관하게 "unconfigured" 경로를 결정적으로 재현하려면
        // configure 호출 전 프로세스 환경변수 자체를 임시 제거해야 한다.
        let savedRedisURL = ProcessInfo.processInfo.environment["REDIS_URL"]
        unsetenv("REDIS_URL")
        defer {
            if let savedRedisURL { setenv("REDIS_URL", savedRedisURL, 1) }
        }
        let app = try await Application.make(.testing)
        do {
            try await configure(app)
            try await app.test(.GET, "readyz") { res async in
                XCTAssertEqual(res.status, .serviceUnavailable)
                XCTAssertContains(res.body.string, "\"redis\":\"unconfigured\"")
                XCTAssertContains(res.body.string, "\"s3\":\"unconfigured\"")
                XCTAssertContains(res.body.string, "\"status\":\"not_ready\"")
            }
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }
}
