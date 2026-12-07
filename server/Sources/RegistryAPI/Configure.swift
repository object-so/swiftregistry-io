import Vapor
import Fluent
import FluentPostgresDriver
import Redis
import RegistryCore

/// Vapor 애플리케이션을 구성한다: HTTP 바인딩, PostgreSQL/Redis 등록, 마이그레이션 등록, 라우트 등록.
/// 데이터베이스 연결은 지연된다(마이그레이션 실행 또는 첫 쿼리 시점). 따라서 configure 자체는
/// 인프라가 떠 있지 않아도 성공하며, /healthz 같은 무의존 라우트는 DB 없이도 동작한다.
public func configure(_ app: Application, servingHTTP: Bool = true) async throws {
    // HTTP 서버 바인딩(컨테이너에서 0.0.0.0 노출 가능). 기본 127.0.0.1:8080.
    app.http.server.configuration.hostname = Environment.get("HTTP_HOST") ?? "127.0.0.1"
    if let port = Environment.get("HTTP_PORT").flatMap(Int.init) {
        app.http.server.configuration.port = port
    }

    // PostgreSQL (Fluent).
    // `DATABASE_URL` 은 userinfo 에 비밀번호를 포함하므로 `*_FILE` 규약을 지원한다(#320).
    if let dbURL = try secretEnv("DATABASE_URL") {
        let sqlConfig = try SQLPostgresConfiguration(url: dbURL)
        app.databases.use(.postgres(configuration: sqlConfig), as: .psql)
    } else {
        let sqlConfig = SQLPostgresConfiguration(
            hostname: "127.0.0.1",
            port: SQLPostgresConfiguration.ianaPortNumber,
            username: "swiftregistry",
            password: "swiftregistry",
            database: "swiftregistry",
            tls: .disable
        )
        app.databases.use(.postgres(configuration: sqlConfig), as: .psql)
    }

    // Redis(설정된 경우).
    if let redisURL = Environment.get("REDIS_URL"), !redisURL.isEmpty {
        app.redis.configuration = try RedisConfiguration(url: redisURL)
    }

    // 레지스트리 base URL(절대 URL 소유는 라우트). 미설정이면 요청 scheme+Host로 파생(운영은 fail-closed),
    // 캐시 오염/Host 스푸핑 방지를 위해 운영에서는 REGISTRY_BASE_URL을 명시한다. 설정 시 절대 http(s)
    // origin인지 startup에 검증한다(잘못된 값은 부팅 실패 — 요청 시점 노출 방지).
    if let rawBaseURL = Environment.get("REGISTRY_BASE_URL"), !rawBaseURL.isEmpty {
        app.registryBaseURL = try RegistryBaseURL.validated(rawBaseURL, requireHTTPS: app.environment == .production)
    }

    // 모델 미들웨어(모든 Fluent 저장 경로에서 불변식 강제):
    // - 미러 upstream URL 정책(자격증명/query 금지)
    // - JFrog base URL 정책(HTTPS·사설/루프백 IP 거부, SSRF 방어)
    // - 저장소 매핑 canonical_url 정규화(충돌 감지 보장)
    // - 감사 이벤트 append-only(수정/삭제 금지), 아티팩트 불변(수정 금지)
    app.databases.middleware.use(MirrorProfileMiddleware(), on: .psql)
    app.databases.middleware.use(JFrogIntegrationMiddleware(), on: .psql)
    app.databases.middleware.use(RepositoryMappingMiddleware(), on: .psql)
    app.databases.middleware.use(ReleaseMiddleware(), on: .psql)
    app.databases.middleware.use(ImmutableModelMiddleware<AuditEvent>(allowDelete: false), on: .psql)
    // 아티팩트 직접 삭제 금지(불변). release/package 삭제 시 DB FK cascade로만 정리된다.
    app.databases.middleware.use(ImmutableModelMiddleware<Artifact>(allowDelete: false), on: .psql)
    app.databases.middleware.use(ImmutableModelMiddleware<ReleaseSignatureRecord>(), on: .psql)
    // 매니페스트 문서: 저장 경계에서 불변식(파일명 형식·tools-version↔파일명↔본문 일치) 강제 +
    // 발행 후 불변(수정/삭제 금지). cascade는 release 삭제 시 DB가 직접 정리.
    app.databases.middleware.use(ManifestDocumentMiddleware(), on: .psql)
    app.databases.middleware.use(ImmutableModelMiddleware<ManifestDocument>(allowDelete: false), on: .psql)

    // 마이그레이션 등록(실행은 `swiftregistry migrate`). 부트스트랩 다음에 Phase 1 도메인 스키마를
    // 의존(FK) 순서대로 등록한다. 스키마/마이그레이션 정의는 RegistryCore가 소유한다.
    app.migrations.add(CreateBootstrap())
    app.migrations.add(RegistryPersistence.migrations(existingPasskeyRPID: Environment.get("PASSKEY_EXISTING_RP_ID")))

    // 소스 아카이브 스토리지(S3/MinIO) — env가 있으면 S3ArtifactStore 주입 + AWSClient lifecycle 등록.
    try configureArtifactStorage(app)

    // publish 인증기(Bearer 토큰 → 신원) 팩토리 등록. PUT 발행 라우트가 AuthGuard로 사용.
    // 운영에서 TOKEN_HASH_PEPPER가 없으면 여기서 fail-closed로 부팅이 중단된다(peppered 토큰 해시 강제).
    try configurePublishAuth(app)

    // publish 영속 스토어(요청 DB 바인딩 FluentPublishStore) 팩토리 등록 — 라우트 등록 전에 설치해
    // PublishController가 fail-closed 500이 아니라 실제 스토어로 동작하게 한다.
    configurePublishStore(app)
    configureTransferLedger(app)

    // 감사 기록기(요청 DB 바인딩 FluentAuditLog) 팩토리 등록 — 발행 실패(401/403/409/4xx) 감사용.
    configureAuditLog(app)

    // 토큰 관리 스토어(요청 DB 바인딩 FluentTokenStore) 팩토리 등록 — TokenController용.
    configureTokenStore(app)

    // 인증(가입/로그인/세션) 의존성 등록 — AuthController/SessionGuard용. 비밀번호 해셔(bcrypt),
    // 세션 스토어(FluentSessionStore), 사용자 디렉터리(FluentUserDirectory).
    configurePasswordHasher(app)
    configureSessionStore(app)
    configureUserDirectory(app)
    // 계정 복구·이메일 인증 메일(#545). MAIL_PROVIDER가 disabled(기본)면 기존처럼 503으로 남는다.
    try configureAccountRecovery(app)
    try configureBilling(app)

    // 조직·멤버십 관리 스토어(요청 DB 바인딩 FluentOrgStore) 팩토리 등록 — OrgController용.
    configureOrgStore(app)

    // 미러 프로필 스토어(요청 DB 바인딩 FluentMirrorStore) 팩토리 등록 — MirrorController용(#74).
    configureMirrorStore(app)
    configureJFrogStore(app)
    configureSigningStore(app)

    // migrate/seed는 HTTP 요청을 받지 않으므로 라우트·CORS·요청 제한 의존성이 필요 없다.
    if servingHTTP {
        let origins = try DashboardOrigins.configured(production: app.environment == .production)
        app.dashboardOrigins = origins
        try configureSocialLogin(app)
        try configureReleaseProvenance(app, trustFile: Environment.get("RELEASE_PROVENANCE_TRUST_FILE"))
        configureTrustedPublishing(app, enabled: Environment.get("TRUSTED_PUBLISHING_ENABLED") == "true",
                                   noOutbound: OutboundPolicy.noOutbound(Environment.get("REGISTRY_NO_OUTBOUND")))
        let rawDashboardCORS = Environment.get("DASHBOARD_ALLOWED_ORIGINS")
        let dashboardCORS = rawDashboardCORS?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? rawDashboardCORS : origins?.primary.absoluteString
        var allowedDashboardOrigins = try DashboardCORSMiddleware.origins(dashboardCORS, production: app.environment == .production)
        if let legacy = origins?.legacy {
            allowedDashboardOrigins += try DashboardCORSMiddleware.origins(legacy.absoluteString, production: app.environment == .production)
        }
        app.middleware.use(PublicReadCORSMiddleware(origins: try PublicReadCORSMiddleware.origins(
            Environment.get("PUBLIC_READ_ALLOWED_ORIGINS"), production: app.environment == .production)), at: .beginning)
        app.middleware.use(DashboardCORSMiddleware(origins: Array(Set(allowedDashboardOrigins)).sorted()), at: .beginning)
        if let origins, origins.legacy != nil {
            app.middleware.use(LegacyDashboardMiddleware(origins: origins), at: .beginning)
        }
        // Keep problem rendering inside Vapor's error handler and outside rate-limit throws.
        RegistryRouting.installProblemRenderer(app)
        try configureOperatorAuthentication(app)
        try configureRegistryRateLimiting(app)
        try routes(app)
    }
}
