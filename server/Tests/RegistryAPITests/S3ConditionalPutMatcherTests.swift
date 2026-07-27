import Testing
import NIOHTTP1
@testable import RegistryAPI

/// #318 — 조건부 PUT 오류 판정. **어떤 실패인지**를 구별하는 것이 이 규칙의 전부다.
///
/// 통합 테스트(실 MinIO)는 412 경로만 재현할 수 있다. 409 `ConditionalRequestConflict` 는 동시
/// 쓰기가 겹칠 때만 나므로 결정적 재현이 어렵다 — 그래서 **판정 규칙을 값 기반으로 분리해** 고정한다
/// (Soto 오류 타입은 이니셜라이저가 internal 이라 테스트에서 만들 수 없다).
@Suite("조건부 PUT 오류 판정")
struct S3ConditionalPutMatcherTests {
    @Test("412 는 사전조건 실패, 재시도 대상은 아니다")
    func recognizesPreconditionFailed() {
        #expect(S3ArtifactStore.isPreconditionFailed(code: "PreconditionFailed", status: nil))
        #expect(S3ArtifactStore.isPreconditionFailed(code: "", status: .preconditionFailed))
        #expect(!S3ArtifactStore.isConditionalConflict(code: "PreconditionFailed", status: .preconditionFailed))
    }

    @Test("409 ConditionalRequestConflict 는 재시도 대상")
    func recognizesConditionalConflict() {
        #expect(S3ArtifactStore.isConditionalConflict(code: "ConditionalRequestConflict", status: .conflict))
        #expect(S3ArtifactStore.isConditionalConflict(code: "ConditionalRequestConflict: retry the upload", status: .conflict))
        #expect(!S3ArtifactStore.isPreconditionFailed(code: "ConditionalRequestConflict", status: .conflict))
    }

    @Test("🔴 다른 409 는 재시도 대상이 아니다")
    func doesNotSwallowUnrelatedConflicts() {
        // bare 409 로 매칭했다면 무관한 충돌까지 재시도로 삼켜 되풀이한다. 코드 문자열로 좁힌 이유다.
        for code in ["OperationAborted", "BucketAlreadyExists", "InvalidBucketState", "BucketNotEmpty"] {
            #expect(!S3ArtifactStore.isConditionalConflict(code: code, status: .conflict),
                    "무관한 409(\(code))를 재시도 대상으로 삼았다")
        }
    }

    @Test("무관한 오류는 어느 쪽도 아니다")
    func ignoresUnrelated() {
        for (code, status) in [("NoSuchKey", HTTPResponseStatus.notFound),
                               ("AccessDenied", .forbidden),
                               ("InternalError", .internalServerError)] {
            #expect(!S3ArtifactStore.isPreconditionFailed(code: code, status: status))
            #expect(!S3ArtifactStore.isConditionalConflict(code: code, status: status))
        }
    }
}
