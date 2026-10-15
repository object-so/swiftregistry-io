/// 발행 파이프라인의 도메인 오류(``ArchiveValidationError``/``ManifestExtractionError``)를 SE-0391
/// `application/problem+json`(``RegistryProblem``)으로 매핑한다. **한도 초과(크기/개수/압축비)는 413**,
/// 그 외 구조적 무효(손상/Zip Slip/심볼릭 링크/암호화/Package.swift 누락·형식오류 등)는 **422**.
/// 순수(Vapor 비의존)하게 RegistryCore에 두어 API 엣지가 `RegistryAbort`로 감싸 던지고, 단위 테스트는
/// DB/HTTP 없이 매핑만 검증한다. `detail`은 발행자(인증된 write 주체)가 자신의 아카이브를 고칠 수 있도록
/// 오류 설명을 담되, JSON 인코딩되므로 주입 위험은 없고 서버 내부/시크릿은 포함하지 않는다.
public enum PublishErrorMapper {
    public static func problem(for error: ArchiveValidationError, instance: String? = nil) -> RegistryProblem {
        switch error {
        case .archiveTooLarge, .tooManyFiles, .uncompressedTooLarge, .compressionRatioExceeded:
            return .payloadTooLarge(detail: error.description, instance: instance)
        case let .fileTooLarge(_, size):
            return .payloadTooLarge(detail: "엔트리가 너무 큽니다(\(size) bytes).", instance: instance)
        case .malformedZip, .pathTraversal, .symlinkEntry, .unsupportedCompressionMethod, .encryptedEntry,
             .duplicateEntry, .caseInsensitiveDuplicate, .storedSizeMismatch, .crcMismatch, .emptyDeflatePayload,
             .pathCollision, .overlappingEntries, .deflateVerificationFailed, .deflateInflateUnavailable,
             .fileTypeMismatch, .dataDescriptorUnsupported:
            return .unprocessableEntity(detail: error.description, instance: instance)
        }
    }

    public static func problem(for error: ManifestExtractionError, instance: String? = nil) -> RegistryProblem {
        switch error {
        case .manifestTooLarge:
            return .payloadTooLarge(detail: "매니페스트가 ceiling을 초과했습니다.", instance: instance)
        case .tooManyManifests, .manifestsTooLarge:
            return .payloadTooLarge(detail: error.description, instance: instance)
        case .missingManifest, .missingToolsDirective, .manifestNotUTF8, .emptyManifest, .manifestMetadataMismatch,
             .duplicateManifestVersion, .deflateNotSupported, .manifestInvariant:
            return .unprocessableEntity(detail: error.description, instance: instance)
        }
    }
}
