import XCTest
import Foundation
@testable import RegistryAPI

/// `ArtifactSeed.decide`(순수 분기 결정)의 **인프라 없는** 단위 테스트(CI-safe). 실제 S3/DB 라운드트립은
/// 수동 E2E가 다루지만, content-addressed 키 + recover 키 불변식은 여기서 회귀로부터 잠근다.
final class ArtifactSeedTests: XCTestCase {
    private let checksum = String(repeating: "c", count: 64)        // 빌드 가능 아카이브 checksum(대역)
    private let legacyChecksum = String(repeating: "8", count: 64)  // 구 데모 빈 zip checksum(대역)
    private let storageKey = "demo/example/1.0.0/source-archive-cccccccccccccccc.zip"  // content-addressed 키

    func testNoExistingRowInserts() {
        let decision = ArtifactSeed.decide(existing: nil, checksum: checksum, legacyChecksum: legacyChecksum, storageKey: storageKey)
        XCTAssertEqual(decision, .insert(storageKey: storageKey))   // 신규는 content-addressed 키로 삽입.
    }

    func testMatchingChecksumRecoversToExistingKey() {
        // 동일 checksum: 행 유지, **기존 행 키**로 객체만 복구(구 키 스킴 호환 — content-addressed 키로 쓰지 않음).
        let oldKey = "demo/example/1.0.0/source-archive.zip"
        let decision = ArtifactSeed.decide(
            existing: (checksum: checksum, storageKey: oldKey, id: UUID()),
            checksum: checksum, legacyChecksum: legacyChecksum, storageKey: storageKey)
        XCTAssertEqual(decision, .recover(uploadKey: oldKey))
    }

    func testLegacyChecksumReplacesWithContentAddressedKey() {
        // 구 데모 빈 zip: content-addressed `storageKey`로 교체(구 키가 아니라) — 구 객체 미덮어쓰기 불변식.
        let id = UUID()
        let decision = ArtifactSeed.decide(
            existing: (checksum: legacyChecksum, storageKey: "demo/example/1.0.0/source-archive.zip", id: id),
            checksum: checksum, legacyChecksum: legacyChecksum, storageKey: storageKey)
        XCTAssertEqual(decision, .replaceLegacy(legacyID: id, storageKey: storageKey))
    }

    func testOtherChecksumSkips() {
        // 실제 publish(시드 소유 아님) → 건드리지 않음.
        let decision = ArtifactSeed.decide(
            existing: (checksum: String(repeating: "d", count: 64), storageKey: "scope/pkg/2.0.0/x.zip", id: UUID()),
            checksum: checksum, legacyChecksum: legacyChecksum, storageKey: storageKey)
        XCTAssertEqual(decision, .skip)
    }

    func testContentAddressedKeyInvariantOnInsertAndReplace() {
        // 교차 불변식: insert/replaceLegacy가 쓰는 키 == content-addressed storageKey(객체↔행 키 일치).
        if case let .insert(key) = ArtifactSeed.decide(existing: nil, checksum: checksum, legacyChecksum: legacyChecksum, storageKey: storageKey) {
            XCTAssertEqual(key, storageKey)
        } else { XCTFail("expected .insert") }

        let replace = ArtifactSeed.decide(
            existing: (checksum: legacyChecksum, storageKey: "demo/example/1.0.0/source-archive.zip", id: UUID()),
            checksum: checksum, legacyChecksum: legacyChecksum, storageKey: storageKey)
        if case let .replaceLegacy(_, key) = replace {
            XCTAssertEqual(key, storageKey)
        } else { XCTFail("expected .replaceLegacy") }
    }
}
