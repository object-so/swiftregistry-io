import Foundation
import Testing
@testable import RegistryCore
import RegistryTestSupport

/// DB-free 스텁(``InMemoryPackageQuery``)의 동작을 결정적 픽스처로 검증한다. FluentPackageQuery와
/// 동일한 ``ReleaseOrdering`` 로직을 공유하므로 이 검증이 두 구현의 동작 동치 기준이 된다.
@Suite struct PackageQueryStubTests {
    let query = ReadFixtures.query

    // MARK: listReleases

    @Test func listsReleasesInPrecedenceDescendingOrder() async throws {
        let result = try await query.listReleases(scope: "demo", name: "example", authorization: .unrestricted)
        #expect(result.releases.map(\.version.precedenceDescription) == ["2.0.0-rc.1", "1.1.0", "1.0.1", "1.0.0"])
        // yanked 행은 목록에 포함되되 플래그된다.
        let yanked = result.releases.first { $0.version.precedenceDescription == "1.0.1" }
        #expect(yanked?.isYanked == true)
        #expect(result.releases.filter(\.isYanked).count == 1)
    }

    @Test func latestIsHighestPrecedenceNonYanked() async throws {
        // SE-0292 §4.1: latest = non-yanked 중 최고 precedence(더 높은 prerelease가 더 낮은 stable을 이긴다).
        let result = try await query.listReleases(scope: "demo", name: "example", authorization: .unrestricted)
        #expect(result.latestVersion?.precedenceDescription == "2.0.0-rc.1")
    }

    @Test func latestIsHighestPrereleaseWhenAllPrerelease() async throws {
        let result = try await query.listReleases(scope: "demo", name: "preview", authorization: .unrestricted)
        #expect(result.latestVersion?.precedenceDescription == "0.1.0-beta.2")
    }

    @Test func listReleasesUnknownPackageThrows() async throws {
        await #expect(throws: RegistryReadError.packageNotFound) {
            try await query.listReleases(scope: "demo", name: "missing", authorization: .unrestricted)
        }
        await #expect(throws: RegistryReadError.invalidScope) {
            try await query.listReleases(scope: "Invalid_Scope!", name: "example", authorization: .unrestricted)
        }
    }

    // MARK: release

    @Test func releaseCarriesResourcesAndSiblings() async throws {
        let detail = try await query.release(scope: "demo", name: "example", version: "1.0.0", authorization: .unrestricted)
        #expect(detail.version.precedenceDescription == "1.0.0")
        #expect(detail.isYanked == false)
        #expect(detail.resources.count == 1)
        #expect(detail.resources.first?.type == "application/zip")
        #expect(detail.resources.first?.checksum == String(repeating: "a", count: 64))
        #expect(detail.sourceArchiveDigest?.byteSize == 2048)
        // Digest base64는 저장 hex에서 변환(재해시 없음).
        #expect(detail.sourceArchiveDigest?.sha256Base64 == Checksum.sha256HexToBase64(String(repeating: "a", count: 64)))
        #expect(detail.siblings.map(\.version.precedenceDescription) == ["2.0.0-rc.1", "1.1.0", "1.0.1", "1.0.0"])
        // yanked 형제(1.0.1)는 플래그를 보존해 라우트가 successor/predecessor에서 제외할 수 있어야 한다.
        #expect(detail.siblings.first { $0.version.precedenceDescription == "1.0.1" }?.isYanked == true)
        #expect(detail.latestVersion?.precedenceDescription == "2.0.0-rc.1")
        #expect(detail.metadata == .empty)
    }

    @Test func releaseReturnsYankedWithoutThrowing() async throws {
        // DAL은 yanked를 isYanked=true로 반환하고 410 매핑은 라우트가 한다(DAL은 throw 안 함).
        let detail = try await query.release(scope: "demo", name: "example", version: "1.0.1", authorization: .unrestricted)
        #expect(detail.isYanked == true)
        #expect(detail.resources.isEmpty)
        #expect(detail.sourceArchiveDigest == nil)
    }

    @Test func releaseUnknownVersionThrows() async throws {
        await #expect(throws: RegistryReadError.versionNotFound) {
            try await query.release(scope: "demo", name: "example", version: "9.9.9", authorization: .unrestricted)
        }
        await #expect(throws: RegistryReadError.invalidVersion) {
            try await query.release(scope: "demo", name: "example", version: "not-a-version", authorization: .unrestricted)
        }
    }

    // MARK: manifests

    @Test func manifestsReturnsDefaultAndSortedAlternates() async throws {
        let set = try await query.manifests(scope: "demo", name: "example", version: "1.0.0", authorization: .unrestricted)
        #expect(set.defaultManifest.filename == "Package.swift")
        #expect(set.defaultManifest.text.contains("swift-tools-version:5.7"))
        // alternates는 swift-tools-version 오름차순(4.0 < 5.9 < 5.10, 사전식 아님).
        #expect(set.alternates.map(\.swiftToolsVersion) == ["4.0", "5.9", "5.10"])
        // 파일명은 저장된 실제 파일명을 보존한다(합성 금지). 4.0은 토큰 "4"라 선언 버전과 다르다(§4.3).
        let byTools = Dictionary(uniqueKeysWithValues: set.alternates.map { ($0.swiftToolsVersion, $0) })
        #expect(byTools["4.0"]?.filename == "Package@swift-4.swift")
        #expect(byTools["5.9"]?.filename == "Package@swift-5.9.swift")
        // 단일 소스: alternate.filename == content.filename.
        for alt in set.alternates { #expect(alt.filename == alt.content.filename) }
    }

    @Test func manifestsWithoutAlternatesHasEmptyList() async throws {
        let set = try await query.manifests(scope: "demo", name: "example", version: "1.1.0", authorization: .unrestricted)
        #expect(set.alternates.isEmpty)
        #expect(set.isYanked == false)
        #expect(set.defaultManifest.byteCount == set.defaultManifest.text.utf8.count)
    }

    @Test func manifestsCarryYankedFlag() async throws {
        // yanked 릴리스의 매니페스트는 isYanked=true로 전달(라우트가 410 매핑).
        let set = try await query.manifests(scope: "demo", name: "example", version: "1.0.1", authorization: .unrestricted)
        #expect(set.isYanked == true)
    }

    // MARK: sourceArchive (§4.4 디스크립터)

    @Test func sourceArchiveReturnsDescriptorWhenStorageKeyPresent() async throws {
        let descriptor = try await query.sourceArchive(scope: "demo", name: "example", version: "1.0.0", authorization: .unrestricted)
        #expect(descriptor.storageKey == "demo/example/1.0.0/source-archive.zip")
        #expect(descriptor.checksum == String(repeating: "a", count: 64))
        #expect(descriptor.byteSize == 2048)
        #expect(descriptor.sha256Base64 == Checksum.sha256HexToBase64(String(repeating: "a", count: 64)))
    }

    @Test func sourceArchiveThrowsWhenNoArtifact() async throws {
        // 1.1.0은 sourceArchiveStorageKey 미설정 → artifactNotFound. 미존재 버전은 versionNotFound.
        await #expect(throws: RegistryReadError.artifactNotFound) {
            try await query.sourceArchive(scope: "demo", name: "example", version: "1.1.0", authorization: .unrestricted)
        }
        await #expect(throws: RegistryReadError.versionNotFound) {
            try await query.sourceArchive(scope: "demo", name: "example", version: "9.9.9", authorization: .unrestricted)
        }
    }

    // MARK: findIdentifiers (reverse lookup)

    @Test func findIdentifiersMatchesCanonicalURL() async throws {
        let result = try await query.findIdentifiers(url: "https://github.com/demo/example", authorization: .unrestricted)
        #expect(result.identifiers.count == 1)
        #expect(result.identifiers.first?.description == "demo.example")
    }

    @Test func findIdentifiersCanonicalizesEquivalentInput() async throws {
        // .git 접미사·대문자 호스트 등 비정규 입력도 동일 canonical로 수렴(2차 정규화기 없음).
        let viaGit = try await query.findIdentifiers(url: "https://github.com/demo/example.git", authorization: .unrestricted)
        let viaUpper = try await query.findIdentifiers(url: "HTTPS://GitHub.com/demo/example", authorization: .unrestricted)
        #expect(viaGit.identifiers.first?.description == "demo.example")
        #expect(viaUpper.identifiers.first?.description == "demo.example")
    }

    @Test func findIdentifiersMissThrows() async throws {
        await #expect(throws: RegistryReadError.identifierNotFound) {
            try await query.findIdentifiers(url: "https://github.com/demo/unmapped", authorization: .unrestricted)
        }
    }
}
