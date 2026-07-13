import Foundation
import XCTVapor
@testable import RegistryAPI

/// fail-closed 회귀 방지: S3 미설정을 "skipped"(준비도 무영향)로 처리하면 publish(S3 의존)가
/// 실제로는 동작 불가한데도 /readyz가 200을 반환할 수 있다. Redis는 현재 세션(FluentSessionStore,
/// DB 기반)·rate limiting 어디에도 쓰이지 않으므로(#264 PR #266 Codex 지적) 미설정이 준비에
/// 영향을 주지 않아야 한다 — Redis가 실제 기능의 필수 의존성이 되면 그 기능과 함께 이 정책도 바꾼다.
final class ReadyTests: XCTestCase {
    /// S3_BUCKET_ARTIFACTS 미설정이면 /readyz는 준비 실패(503)를 반환하고 s3 체크는
    /// "unconfigured"로 명시되어야 한다. 로컬 .env(direnv)가 이 값을 채워둘 수 있으므로
    /// configure(app) 호출 전 프로세스 env를 임시 제거해 결정적으로 재현한다(S3Settings.build()가
    /// 오직 S3_BUCKET_ARTIFACTS 유무로만 게이트한다 — 다른 S3_* 값은 무관, S3Configuration.swift:46).
    func testReadyzFailsClosedWhenS3Unconfigured() async throws {
        let savedBucket = ProcessInfo.processInfo.environment["S3_BUCKET_ARTIFACTS"]
        unsetenv("S3_BUCKET_ARTIFACTS")
        defer {
            if let savedBucket { setenv("S3_BUCKET_ARTIFACTS", savedBucket, 1) }
        }
        let app = try await Application.make(.testing)
        do {
            try await configure(app)
            try await app.test(.GET, "readyz") { res async in
                XCTAssertEqual(res.status, .serviceUnavailable)
                XCTAssertContains(res.body.string, "\"s3\":\"unconfigured\"")
                XCTAssertContains(res.body.string, "\"status\":\"not_ready\"")
            }
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    /// Redis 미설정은 준비에 영향을 주지 않는다(fail-open 유지, 의도적) — "skipped"로 명시되고
    /// ready 여부는 다른 체크(DB/S3)에만 좌우된다. 로컬 REDIS_URL 오염을 피하기 위해 여기서도
    /// 명시적으로 unset한다.
    func testReadyzDoesNotFailOnUnconfiguredRedis() async throws {
        let savedRedisURL = ProcessInfo.processInfo.environment["REDIS_URL"]
        unsetenv("REDIS_URL")
        defer {
            if let savedRedisURL { setenv("REDIS_URL", savedRedisURL, 1) }
        }
        let app = try await Application.make(.testing)
        do {
            try await configure(app)
            try await app.test(.GET, "readyz") { res async in
                XCTAssertContains(res.body.string, "\"redis\":\"skipped\"")
            }
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }
}
