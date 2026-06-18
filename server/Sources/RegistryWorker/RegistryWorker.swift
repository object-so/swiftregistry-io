import Vapor
import RegistryAPI
import RegistryCore

/// 비동기 작업 워커. Phase 0은 부팅·로그·정상 종료만 하는 스텁이다.
/// Phase 3+ 에서 publish 검증/import/scan/indexing 작업 처리를 배선한다.
@main
struct RegistryWorkerMain {
    static func main() async throws {
        let env = try makeEnvironment(commandName: "registry-worker")
        let app = try await Application.make(env)
        app.logger.notice("RegistryWorker started (stub) — version \(SwiftRegistry.version)")
        // TODO(Phase 3): 큐(Redis/DB) 구독 및 작업 루프.
        try await app.asyncShutdown()
    }
}
