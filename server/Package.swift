// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "swiftregistry",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(name: "RegistryCore", targets: ["RegistryCore"]),
        .library(name: "RegistryAPI", targets: ["RegistryAPI"]),
        .executable(name: "swiftregistry", targets: ["RegistryCLI"]),
        .executable(name: "RegistryWorker", targets: ["RegistryWorker"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swift-server/webauthn-swift.git", from: "1.0.0-alpha"),
        .package(url: "https://github.com/vapor/vapor.git", from: "4.99.0"),
        .package(url: "https://github.com/vapor/fluent.git", from: "4.9.0"),
        // FluentKit(ORM)을 RegistryCore에 직접 의존시킨다 — 엔티티/마이그레이션 정의에 필요하되
        // Vapor(웹 프레임워크)에는 의존하지 않기 위함. fluent를 통해 이미 의존 그래프에 있다.
        .package(url: "https://github.com/vapor/fluent-kit.git", from: "1.56.0"),
        // SQLKit: 마이그레이션에서 FluentKit 스키마 빌더가 표현하지 못하는 CHECK 제약 등 raw SQL용.
        .package(url: "https://github.com/vapor/sql-kit.git", from: "3.36.0"),
        .package(url: "https://github.com/vapor/fluent-postgres-driver.git", from: "2.8.0"),
        .package(url: "https://github.com/vapor/redis.git", from: "4.10.0"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
        // Soto S3: HTTP 객체 저장소와 GC worker가 사용한다.
        .package(url: "https://github.com/soto-project/soto.git", from: "7.0.0"),
        // swift-crypto: 소스 아카이브 SHA-256 체크섬(RegistryCore, 순수). Vapor 경유로 이미 그래프에 있다.
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"5.0.0"),
        // swift-certificates: X.509 인증서 파싱·체인 검증(RegistryCore 의 서명 도메인, 순수 Swift — Linux 에서도 같다).
        // 최소 1.21.0: 이 검증기가 서명의 신뢰 경계이므로 RFC5280 이름 제약의 수정(1.19.4 의 directoryName 제약을
        // 닫힌 쪽으로 처리, 1.21.0 의 `/0` IP 제약)이 들어간 버전부터 쓴다.
        .package(url: "https://github.com/apple/swift-certificates.git", from: "1.21.0"),
        // swift-asn1: DER 직렬화(지문 계산). swift-certificates 경유로 이미 그래프에 있지만, RegistryCore 가 직접
        // import 하므로 직접 선언한다(전이 의존성에 기대지 않는다).
        .package(url: "https://github.com/apple/swift-asn1.git", from: "1.1.0"),
        .package(url: "https://github.com/kylef/JSONSchema.swift.git", exact: "0.6.0"),
    ],
    targets: [
        // 시스템 zlib(<zlib.h>)을 Swift로 노출하는 얇은 C 셈. ZIP deflate(method 8) 엔트리의 raw-inflate에
        // 쓴다(매크로 inflateInit2를 함수로 감쌈). 런타임 라이브러리(-lz)에 링크. RegistryAPI만 의존.
        .target(
            name: "CZlib",
            linkerSettings: [.linkedLibrary("z")]
        ),
        // 도메인 + 영속 계층. Vapor(웹 프레임워크) 비의존이되, 엔티티/마이그레이션 정의를 위해
        // FluentKit(ORM)에는 의존한다.
        .target(
            name: "RegistryCore",
            dependencies: [
                .product(name: "FluentKit", package: "fluent-kit"),
                .product(name: "SQLKit", package: "sql-kit"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "_CryptoExtras", package: "swift-crypto"),
                .product(name: "X509", package: "swift-certificates"),
                .product(name: "SwiftASN1", package: "swift-asn1"),
                .product(name: "JSONSchema", package: "JSONSchema.swift"),
            ],
            resources: [.copy("Resources/CycloneDX-1.7")]
        ),
        // Vapor API 모듈: configure / routes / migrations.
        .target(
            name: "RegistryAPI",
            dependencies: [
                "RegistryCore",
                "CZlib",
                .product(name: "WebAuthn", package: "webauthn-swift"),
                .product(name: "Vapor", package: "vapor"),
                .product(name: "Fluent", package: "fluent"),
                .product(name: "FluentPostgresDriver", package: "fluent-postgres-driver"),
                .product(name: "Redis", package: "redis"),
                .product(name: "SotoS3", package: "soto"),
                .product(name: "SotoSESv2", package: "soto"),
            ],
            resources: [.copy("Resources/public-incidents.json")]
        ),
        // swiftregistry CLI 실행 바이너리: serve / migrate / version.
        .executableTarget(
            name: "RegistryCLI",
            dependencies: [
                "RegistryCore",
                "RegistryAPI",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "Vapor", package: "vapor"),
            ]
        ),
        // 비동기 작업 워커 및 명시적 GC 실행.
        .executableTarget(
            name: "RegistryWorker",
            dependencies: [
                "RegistryCore",
                "RegistryAPI",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "Vapor", package: "vapor"),
                .product(name: "FluentPostgresDriver", package: "fluent-postgres-driver"),
                .product(name: "SotoS3", package: "soto"),
            ]
        ),
        // 테스트 전용 공유 지원(read 픽스처·생성 서명). Vapor 비의존으로 두 테스트 타깃이 재사용한다.
        .target(
            name: "RegistryTestSupport",
            dependencies: [
                "RegistryCore",
                .product(name: "X509", package: "swift-certificates"),
                .product(name: "Crypto", package: "swift-crypto"),
            ]
        ),
        .testTarget(
            name: "RegistryCoreTests",
            dependencies: [
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "_CryptoExtras", package: "swift-crypto"),
                "RegistryCore",
                "RegistryTestSupport",
                .product(name: "FluentKit", package: "fluent-kit"),
            ],
            // 스냅샷 파일은 테스트가 소스 위치에서 직접 읽는다(번들 리소스가 아니다).
            exclude: ["Fixtures"]
        ),
        .testTarget(
            name: "RegistryAPITests",
            dependencies: [
                "RegistryAPI",
                "RegistryCore",
                "RegistryTestSupport",
                .product(name: "WebAuthn", package: "webauthn-swift"),
                .product(name: "XCTVapor", package: "vapor"),
                .product(name: "VaporTesting", package: "vapor"),
                .product(name: "SotoS3", package: "soto"),
                // 서명 API 테스트가 테스트용 인증서를 직접 만든다(전이 의존성에 기대지 않는다).
                .product(name: "X509", package: "swift-certificates"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "_CryptoExtras", package: "swift-crypto"),
            ]
        ),
        .testTarget(
            name: "RegistryCLITests",
            dependencies: ["RegistryCore", "RegistryCLI", "RegistryTestSupport"]
        ),
        .testTarget(
            name: "RegistryWorkerTests",
            dependencies: [
                "RegistryWorker", "RegistryAPI", "RegistryCore", "RegistryTestSupport",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "XCTVapor", package: "vapor"),
                .product(name: "FluentPostgresDriver", package: "fluent-postgres-driver"),
                .product(name: "SotoS3", package: "soto"),
            ]
        ),
    ]
)
