import Vapor
import RegistryAPI
import RegistryCore

/// 비동기 작업 워커. Phase 0은 부팅·로그 후 살아 있는 상태를 유지하는 스텁이다.
/// (즉시 종료하면 long-running 서비스를 기대하는 docker compose --wait 가 실패하므로 idle 한다.)
/// Phase 3+ 에서 Redis/DB 큐 구독 및 작업 루프(publish 검증/import/scan/indexing)로 대체한다.
@main
struct RegistryWorkerMain {
    static func main() async throws {
        let env = try makeEnvironment(commandName: "registry-worker")
        try await RegistryLogging.bootstrap(environment: env)
        let app = try await Application.make(env)
        app.logger.notice("RegistryWorker started (stub) — version \(SwiftRegistry.version)")
        // 컨테이너가 중지(SIGTERM/SIGKILL)될 때까지 살아 있는 상태를 유지한다.
        while true {
            try await Task.sleep(for: .seconds(3600))
        }
    }
}
