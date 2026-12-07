import ArgumentParser
import Foundation
import RegistryCore

struct SigningCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "signing", abstract: "서명 인증서와 릴리스 증명 정보를 확인한다.",
        subcommands: [SigningDoctor.self, SigningEvidence.self])
}

struct SigningDoctor: AsyncParsableCommand {
    static let configuration = CommandConfiguration(commandName: "doctor", abstract: "서명 인증서의 용도·유효기간·체인을 진단한다.")
    @Argument(help: "서명 인증서 파일(PEM 묶음 또는 DER).") var files: [String]
    @Option(name: .customLong("intermediate"), help: "중간 인증서 파일(반복 가능, leaf 에서 루트 방향 순서). DER 처럼 묶음이 아닌 입력에 쓴다.")
    var intermediates: [String] = []
    @Option(name: .customLong("trust-root"), help: "신뢰 루트 파일(반복 가능). 생략하면 --trust-directory 의 인증서를 쓴다.") var trustRoots: [String] = []
    @Option(name: .customLong("trust-directory"), help: "신뢰 루트 디렉터리(기본: ~/.swiftpm/security/trusted-root-certs).")
    var trustDirectory: String = defaultTrustDirectory
    @Flag(help: "JSON으로 출력한다.") var json = false

    func validate() throws {
        guard !files.isEmpty else { throw ValidationError("인증서 파일이 필요합니다.") }
    }

    struct Result: Encodable {
        struct Diagnostic: Encodable {
            let severity: String
            let title: String
            let detail: String?
        }
        let file: String
        let subject: String?
        let issuer: String?
        let notBefore: String?
        let notAfter: String?
        let fingerprint: String?
        let decision: String
        let diagnostic: Diagnostic
    }

    func run() async throws { try await execute(now: Date(), output: { print($0) }) }

    func execute(now: Date, output: (String) -> Void) async throws {
        // --trust-root 가 없으면 `trust install` 이 설치하는(SwiftPM 이 읽는) 디렉터리의 CA 를 쓴다.
        let roots = try trustRoots.isEmpty ? installedTrustRoots(trustDirectory) : localTrustRoots(trustRoots)
        let extra = try intermediates.flatMap { try CertificateVerifier.certificates(encoded: Data(contentsOf: URL(fileURLWithPath: $0))) }
        var results: [Result] = []
        var rejected = false
        let formatter = ISO8601DateFormatter()
        for file in files {
            do {
                let certificates = try CertificateVerifier.certificates(encoded: Data(contentsOf: URL(fileURLWithPath: file)))
                let signer = try SigningCertificate(certificate: certificates[0], kind: .publisherSignature) { _ in .active }
                let result = await CertificateVerifier().verify(signer, trustRoots: roots, intermediates: Array(certificates.dropFirst()) + extra,
                                                               validationTime: now, expiryWarningInterval: 30 * 24 * 60 * 60)
                // 인증서가 유효해도 패키지 서명에 못 쓰는 키면 publish 가 거부된다 — 서버와 같은 순서로 키부터 본다.
                let usable = PackageSignatureVerifier.supportsSigningKey(certificates[0])
                rejected = rejected || !usable || !result.isAccepted
                results.append(Result(file: file, subject: signer.subject, issuer: signer.issuer,
                                      notBefore: formatter.string(from: signer.notBefore), notAfter: formatter.string(from: signer.notAfter),
                                      fingerprint: signer.fingerprint, decision: usable ? result.decision.rawValue : "unsupportedKey",
                                      diagnostic: usable
                                          ? .init(severity: result.diagnostic.severity.rawValue, title: result.diagnostic.title, detail: result.diagnostic.detail)
                                          : .init(severity: DiagnosticSeverity.error.rawValue, title: PackageSignatureVerifier.unsupportedKeyTitle, detail: nil)))
            } catch {
                rejected = true
                results.append(Result(file: file, subject: nil, issuer: nil, notBefore: nil, notAfter: nil, fingerprint: nil,
                                      decision: "invalidInput", diagnostic: .init(severity: DiagnosticSeverity.error.rawValue,
                                                                                title: "인증서 파일을 읽거나 해석할 수 없습니다", detail: nil)))
            }
        }
        let notice = "폐기·차단 상태는 레지스트리에서만 확인할 수 있습니다."
            + (trustRoots.isEmpty ? " 신뢰 루트는 \(trustDirectory) 의 \(roots.count)개를 썼으며, 플랫폼 기본 신뢰 루트는 포함하지 않습니다." : "")
        if json {
            struct Report: Encodable {
                let certificates: [Result]
                let notice: String
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            output(String(decoding: try encoder.encode(Report(certificates: results, notice: notice)), as: UTF8.self))
        } else {
            for result in results {
                output("[\(result.diagnostic.severity)] \(result.file): \(result.decision) — \(result.diagnostic.title)")
                if let subject = result.subject {
                    output("       subject: \(subject)")
                    output("       issuer: \(result.issuer ?? "")")
                    output("       validity: \(result.notBefore ?? "") — \(result.notAfter ?? "")")
                    output("       fingerprint: \(result.fingerprint ?? "")")
                }
            }
            output(notice)
        }
        if rejected { throw ExitCode.failure }
    }
}

private func localTrustRoots(_ files: [String]) throws -> [TrustRoot] {
    do {
        return try files.flatMap { file in
            try CertificateVerifier.certificates(encoded: Data(contentsOf: URL(fileURLWithPath: file))).map {
                try TrustRoot(name: "로컬 신뢰 루트", certificate: $0)
            }
        }
    } catch {
        // 실행 중 실패는 사용법 오류가 아니다 — 다른 명령처럼 stderr 한 줄과 실패 종료 코드로 알린다.
        FileHandle.standardError.write(Data("CA 인증서 파일을 읽거나 검증할 수 없습니다.\n".utf8))
        throw ExitCode.failure
    }
}

/// SwiftPM 이 패키지 서명 검증에 쓰는 사용자 신뢰 루트 디렉터리(`signing.trustedRootCertificatesPath` 의 기본값).
private let defaultTrustDirectory = ((ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()) as NSString)
    .appendingPathComponent(".swiftpm/security/trusted-root-certs")

/// 디렉터리의 CA 인증서를 읽는다. 디렉터리가 없으면 빈 목록이고, CA 가 아니거나 해석할 수 없는 파일은 건너뛴다
/// (SwiftPM 도 같은 디렉터리의 다른 파일을 무시한다).
private func installedTrustRoots(_ directory: String) -> [TrustRoot] {
    let url = URL(fileURLWithPath: (directory as NSString).expandingTildeInPath, isDirectory: true)
    guard let files = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else { return [] }
    return files.sorted { $0.path < $1.path }.flatMap { file -> [TrustRoot] in
        guard let data = try? Data(contentsOf: file), let certificates = try? CertificateVerifier.certificates(encoded: data) else { return [] }
        return certificates.compactMap { try? TrustRoot(name: "로컬 신뢰 루트", certificate: $0) }
    }
}

struct TrustCommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "trust", abstract: "SwiftPM 신뢰 루트를 관리한다.", subcommands: [TrustInstall.self])
}

struct TrustInstall: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "install", abstract: "CA 인증서를 SwiftPM 신뢰 루트 디렉터리에 DER로 설치한다.")
    @Argument(help: "CA 인증서 파일(PEM 또는 DER).") var files: [String]
    @Option(help: "설치 디렉터리(기본: ~/.swiftpm/security/trusted-root-certs/).")
    var directory: String = defaultTrustDirectory

    func validate() throws {
        guard !files.isEmpty else { throw ValidationError("인증서 파일이 필요합니다.") }
    }

    func run() throws { try execute(output: { print($0) }) }

    func execute(output: (String) -> Void) throws {
        let roots = try localTrustRoots(files)
        let destination = URL(fileURLWithPath: (directory as NSString).expandingTildeInPath, isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        for root in roots {
            let file = destination.appendingPathComponent(root.fingerprint + ".der")
            let bytes = Data(root.derEncoded)
            // 기존 파일은 덮어쓰지 않는다. 같은 이름의 다른 내용도 보존하고 오류로 보고한다.
            if FileManager.default.fileExists(atPath: file.path) {
                guard try Data(contentsOf: file) == bytes else {
                    FileHandle.standardError.write(Data("기존 신뢰 루트 파일의 내용이 다릅니다: \(file.lastPathComponent)\n".utf8))
                    throw ExitCode.failure
                }
            } else {
                try bytes.write(to: file, options: .withoutOverwriting)
            }
            output("[ok] 신뢰 루트 설치: \(root.fingerprint)")
        }
    }
}
