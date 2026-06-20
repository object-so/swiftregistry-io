import Foundation
import Crypto

/// 소스 아카이브 전체 바이트의 SHA-256 체크섬. read-path `Digest`/`ETag`·`Artifact.checksum`과 **동일
/// 형식**(소문자 hex 64자)을 생성하므로 발행한 체크섬이 다운로드 응답과 항상 일치한다.
public enum SourceArchiveChecksum {
    /// 전체 아카이브 바이트의 소문자 SHA-256 hex. `Checksum.isSHA256Hex`를 통과하고
    /// `Checksum.sha256HexToBase64`의 입력으로 쓸 수 있다.
    public static func sha256Hex(_ bytes: [UInt8]) -> String {
        SHA256.hash(data: Data(bytes)).map { String(format: "%02x", $0) }.joined()
    }
}
