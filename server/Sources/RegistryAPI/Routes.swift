import Vapor
import Fluent
import SQLKit
import Redis
import RegistryCore

extension HealthResponse: Content {}
extension ReadyResponse: Content {}

func routes(_ app: Application) throws {
    // Liveness: 프로세스가 살아 있는지. 의존성 점검 없이 항상 200.
    app.get("healthz") { _ async -> HealthResponse in
        HealthResponse()
    }

    // Readiness: 의존성(DB·Redis·S3) 점검. 모두 정상이면 200, 하나라도 실패면 503.
    app.get("readyz") { req async throws -> Response in
        var checks: [String: String] = [:]
        var ready = true

        // PostgreSQL: SELECT 1.
        do {
            if let sql = req.db as? any SQLDatabase {
                try await sql.raw("SELECT 1").run()
                checks["database"] = "ok"
            } else {
                checks["database"] = "unavailable"
                ready = false
            }
        } catch {
            checks["database"] = "down"
            ready = false
        }

        // Redis: PING(설정된 경우만). 미설정은 준비에 영향 없다(fail-open 유지, 의도적) —
        // 세션은 FluentSessionStore(DB 기반)라 Redis 무관이다. 운영 요청 제한은 Redis를 필수로
        // 구성하고, 로컬에서 Redis를 쓰지 않으면 메모리 카운터를 쓰므로 준비 점검을 건너뛴다.
        if req.application.redis.configuration != nil {
            do {
                _ = try await req.redis.ping().get()
                checks["redis"] = "ok"
            } catch {
                checks["redis"] = "down"
                ready = false
            }
        } else {
            checks["redis"] = "skipped"
        }

        // S3: **구성된 아티팩트 스토어**가 있으면 실제 준비 점검(object-level headObject — 자격증명/엔드포인트/
        // 리전 검증, 최소권한 IAM 호환). S3_ENDPOINT 유무가 아니라 스토어 구성 여부로 게이트한다(네이티브 AWS는
        // endpoint가 비어 있음). 미설정도 준비 실패로 본다 — publish가 아티팩트 스토어에 의존한다.
        if let store = req.artifactStore {
            do {
                try await store.checkReady()
                checks["s3"] = "ok"
            } catch {
                checks["s3"] = "down"
                ready = false
            }
        } else {
            checks["s3"] = "unconfigured"
            ready = false
        }

        let report = ReadyResponse(status: ready ? "ready" : "not_ready", checks: checks)
        let response = Response(status: ready ? .ok : .serviceUnavailable)
        try response.content.encode(report)
        return response
    }

    // SE-0292 읽기 라우트(§4.1 목록 / §4.2 메타데이터 / §4.3 매니페스트)는 협상 그룹에 등록한다 —
    // 그래야 ContentNegotiationMiddleware가 API 버전을 검증하고 성공에 Content-Version을 스탬프한다.
    // healthz/readyz는 협상 밖(무의존) 라우트로 남긴다.
    let registry = RegistryRouting.group(app)
    // (#50) 읽기 라우트는 ReadIdentityMiddleware(요청 신원→private read 인가)와 ReadCachePolicyMiddleware
    // (자격증명 제시 시 no-store)로 감싼다. 둘 다 **비-거부**라 public read는 그대로 익명 200을 받는다.
    // 발행 라우트는 자체 AuthGuard(write)를 가지며 read 신원이 무관하므로 이 그룹 밖에 둔다.
    let readRoutes = registry.grouped(ReadCachePolicyMiddleware(), ReadIdentityMiddleware())
    try readRoutes.register(collection: AvailabilityController())
    try readRoutes.register(collection: SearchController())
    try readRoutes.register(collection: PackageController())
    try readRoutes.register(collection: ManifestController())
    try readRoutes.register(collection: IdentifiersController())
    // SE-0391 발행: PUT /{scope}/{name}/{version}. 협상 그룹에 등록해 성공에 Content-Version을 스탬프하고,
    // GET(메타데이터)과 같은 경로지만 메서드로 구분된다. AuthGuard(write)는 컬렉션 boot에서 라우트별 적용.
    // 발행 스토어는 configurePublishStore(app)가 이미 설치했다(FluentPublishStore).
    try registry.register(collection: PublishController())
    if let keys = app.trustedPublishingKeys {
        try app.register(collection: TrustedPublishingController(keys: keys))
        try app.register(collection: TrustedPublisherRegistrationController())
    }

    // 토큰 관리 API(`/api/tokens`)는 SwiftPM 레지스트리(SE-0292) 엔드포인트가 아니라 관리 API이므로 협상 그룹
    // 밖(앱 루트)에 등록한다(healthz/readyz와 동일). 인증·scope는 컬렉션 boot의 AuthGuard(org:admin)가 적용.
    try app.register(collection: TokenController())

    // 인증 API(`/api/auth/*`: signup/login/logout/me)도 관리 API이므로 앱 루트에 등록한다(협상 그룹 밖).
    try app.register(collection: AuthController())

    // 조직·멤버십 관리 API(`/api/orgs/*`)도 세션 인증 관리 API이므로 앱 루트에 등록한다(협상 그룹 밖).
    try app.register(collection: OrgController())
    try app.register(collection: TeamController())
    try app.register(collection: PackageGrantController())
    try app.register(collection: ServiceAccountController())
    try app.register(collection: BillingController())
    try app.register(collection: ObservationController())

    // 미러 프로필 CRUD(`/api/orgs/:id/mirrors`, #74) — org 하위 세션 인증 관리 API.
    try app.register(collection: MirrorController())
    try app.register(collection: JFrogController())
    try app.register(collection: SigningController())
    try app.register(collection: PackageSigningDashboardController())
    try app.register(collection: ReleaseLifecycleController())
    try app.register(collection: SnippetController())

    // 공개 장애 이력은 인증 없는 관리 API다. IP 제한, CORS, 호스트 격리는 앞단에 이미 설치되어 있다(#237).
    try app.register(collection: PublicIncidentController(snapshot: .bundled))

    // SE-0378 `POST /login` — stock `swift package-registry login`이 자격증명을 검증하는 레지스트리
    // 프로토콜 엔드포인트(#224). SE-0292 read/publish 전용 규약(Content-Version 등)을 요구하지 않으므로
    // 협상 그룹 밖(앱 루트)에 둔다. 발행 인증 경로(PublishTokenAuthenticator)를 그대로 재사용.
    try app.register(collection: LoginController())
}
