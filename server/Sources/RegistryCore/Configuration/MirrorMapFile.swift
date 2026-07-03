import Foundation

/// CLI(`swiftregistry mirror check` #76)가 `--fail-on-registry-miss` 판정에 쓰는 **미러 매핑 파일** 파서.
/// DB 없는 CLI 환경에서 미러 매핑(외부 저장소 URL→레지스트리 scope·name)을 주입하는 오프라인 소스다
/// (API 계층은 ``FluentMirrorStore``가 DB ``RepositoryMapping``에서 같은 ``MirrorMap``을 구성한다 — 개념 동일).
///
/// 포맷(JSON): `{"mappings":[{"repositoryURL":"https://…","scope":"apple","name":"swift-nio","priority":0,"isActive":true}]}`.
/// `priority`(기본 0)·`isActive`(기본 true)는 선택. `repositoryURL`/`scope`/`name`은 각 도메인 타입이 검증한다(잘못되면 throw).
public enum MirrorMapFile {
    private struct Document: Decodable {
        struct Entry: Decodable {
            let repositoryURL: RepositoryURL
            let scope: Scope
            let name: PackageName
            let priority: Int?
            let isActive: Bool?
        }
        let mappings: [Entry]
    }

    /// 미러 매핑 파일 바이트를 ``MirrorMap``으로 파싱한다.
    /// - Throws: JSON 형식·필드 오류(엔드포인트/scope/name 검증 실패 포함) 시 디코딩 오류.
    public static func parse(_ data: Data) throws -> MirrorMap {
        let document = try JSONDecoder().decode(Document.self, from: data)
        return MirrorMap(document.mappings.map { entry in
            MirrorMapping(repositoryURL: entry.repositoryURL, scope: entry.scope, name: entry.name,
                          priority: entry.priority ?? 0, isActive: entry.isActive ?? true)
        })
    }
}
