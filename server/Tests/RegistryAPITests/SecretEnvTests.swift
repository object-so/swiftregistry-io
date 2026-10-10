import Foundation
import Testing
@testable import RegistryAPI

/// #320 — `*_FILE` 규약. 시크릿을 컨테이너 environment 대신 **파일**에서 읽어
/// `docker inspect` 평문 노출을 줄인다.
///
/// 환경변수를 전역으로 바꾸지 않도록 `environment` 를 주입해 검사한다(테스트 병렬 안전).
@Suite("시크릿 파일 규약(*_FILE)")
struct SecretEnvTests {
    private func tempFile(_ contents: String) throws -> String {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("secret-\(UUID().uuidString)")
        try contents.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }

    @Test("_FILE 이 없으면 기존 환경변수로 폴백한다(무중단 전환)")
    func fallsBackToEnvironmentVariable() throws {
        #expect(try secretEnv("X", environment: ["X": "from-env"]) == "from-env")
        #expect(try secretEnv("X", environment: [:]) == nil)
        #expect(try secretEnv("X", environment: ["X": ""]) == nil, "빈 값은 nil — nonEmptyEnv 와 같은 의미")
    }

    @Test("_FILE 이 있으면 파일 내용을 쓰고 환경변수를 무시한다")
    func prefersFileOverEnvironment() throws {
        let path = try tempFile("from-file")
        // 환경변수도 함께 있는 상태로 검사한다 — 파일이 이기는지 확인해야 의미가 있다.
        #expect(try secretEnv("X", environment: ["X": "from-env", "X_FILE": path]) == "from-file")
    }

    @Test("끝 개행만 제거한다 — 공백은 시크릿의 일부일 수 있다")
    func trimsOnlyTrailingNewlines() throws {
        #expect(try secretEnv("X", environment: ["X_FILE": try tempFile("secret\n")]) == "secret")
        #expect(try secretEnv("X", environment: ["X_FILE": try tempFile("secret\r\n")]) == "secret")
        #expect(try secretEnv("X", environment: ["X_FILE": try tempFile("secret\n\n")]) == "secret")
        #expect(try secretEnv("X", environment: ["X_FILE": try tempFile(" sec ret ")]) == " sec ret ",
                "내부·앞뒤 공백을 지우면 실제 시크릿을 손상시킨다")
    }

    @Test("🔴 _FILE 이 지정됐는데 읽을 수 없으면 환경변수로 폴백하지 않고 중단한다")
    func failsClosedWhenFileUnreadable() throws {
        // 폴백하면 "파일로 전환했다고 믿는데 실제로는 옛 환경변수로 기동"하는 상태가 조용히 생긴다.
        #expect(throws: SecretFileError.self) {
            try secretEnv("X", environment: ["X": "from-env", "X_FILE": "/nonexistent/secret"])
        }
    }

    @Test("🔴 _FILE 이 가리키는 파일이 비어 있어도 중단한다")
    func failsClosedWhenFileEmpty() throws {
        // 빈 파일을 "값 없음"으로 흘리면, 필수 시크릿이 빠진 채 기동할 수 있다.
        #expect(throws: SecretFileError.self) {
            try secretEnv("X", environment: ["X": "from-env", "X_FILE": try tempFile("\n")])
        }
    }

    @Test("_FILE 이 빈 문자열이면 지정하지 않은 것으로 본다")
    func emptyFilePathMeansUnset() throws {
        // compose 가 `X_FILE: \"${X_FILE:-}\"` 형태로 빈 값을 주입하는 흔한 구성을 지원한다.
        #expect(try secretEnv("X", environment: ["X": "from-env", "X_FILE": ""]) == "from-env")
    }
}
