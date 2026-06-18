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
        .package(url: "https://github.com/vapor/vapor.git", from: "4.99.0"),
        .package(url: "https://github.com/vapor/fluent.git", from: "4.9.0"),
        .package(url: "https://github.com/vapor/fluent-postgres-driver.git", from: "2.8.0"),
        .package(url: "https://github.com/vapor/redis.git", from: "4.10.0"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0"),
    ],
    targets: [
        // 순수 도메인. 프레임워크(Vapor) 비의존.
        .target(
            name: "RegistryCore"
        ),
        // Vapor API 모듈: configure / routes / migrations.
        .target(
            name: "RegistryAPI",
            dependencies: [
                "RegistryCore",
                .product(name: "Vapor", package: "vapor"),
                .product(name: "Fluent", package: "fluent"),
                .product(name: "FluentPostgresDriver", package: "fluent-postgres-driver"),
                .product(name: "Redis", package: "redis"),
            ]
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
        // 비동기 작업 워커(Phase 0은 스텁).
        .executableTarget(
            name: "RegistryWorker",
            dependencies: [
                "RegistryCore",
                "RegistryAPI",
                .product(name: "Vapor", package: "vapor"),
            ]
        ),
        .testTarget(
            name: "RegistryCoreTests",
            dependencies: ["RegistryCore"]
        ),
        .testTarget(
            name: "RegistryAPITests",
            dependencies: [
                "RegistryAPI",
                .product(name: "XCTVapor", package: "vapor"),
            ]
        ),
        .testTarget(
            name: "RegistryCLITests",
            dependencies: ["RegistryCore"]
        ),
    ]
)
