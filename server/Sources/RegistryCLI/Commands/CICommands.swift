import ArgumentParser
import Foundation
import RegistryCore

struct CICommand: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "ci", abstract: "CI·통합 설정 스니펫을 만든다.",
                                                    subcommands: [CIGenerate.self])
}

extension CIPlatform: ExpressibleByArgument {}

/// 명령줄의 짧은 이름. Core 의 ``CIAuthMode`` 로 옮긴다.
enum CIAuthArgument: String, ExpressibleByArgument, CaseIterable {
    case token, netrc

    var mode: CIAuthMode { self == .token ? .registryToken : .netrcData }
}

/// 네트워크 없이 Core 의 생성기를 직접 부른다(에어갭 환경에서도 동작한다). 시크릿 값은 받지 않는다 —
/// 생성물은 플랫폼의 시크릿 저장소를 가리키는 참조만 쓴다.
struct CIGenerate: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "generate",
        abstract: "플랫폼의 CI 설정 파일을 만든다(레지스트리 설정, 인증, 서명 확인, 공개 호스트 검사).")

    @ArgumentParser.Option(name: .customLong("platform"), help: "대상 플랫폼.")
    var platform: CIPlatform
    @ArgumentParser.Option(name: .customLong("auth"), help: "인증 방식: token(SWIFTPM_REGISTRY_TOKEN) 또는 netrc(SWIFTPM_NETRC_DATA).")
    var auth: CIAuthArgument = .token
    @ArgumentParser.Option(name: .customLong("registry-url"), help: "레지스트리 URL(https).")
    var registryURL: String
    @ArgumentParser.Option(name: .customLong("scope"), help: "패키지 스코프.")
    var scope: String?
    @ArgumentParser.Option(name: .customLong("tenant"), help: "조직 slug(메타데이터).")
    var tenant: String?
    @ArgumentParser.Option(name: .customLong("package-path"), help: "저장소 루트 기준의 Swift 패키지 상대 경로(Xcode Cloud 는 쓰지 않는다).")
    var packagePath: String?
    @ArgumentParser.Option(name: .customLong("xcode-project-path"),
                           help: "Xcode 프로젝트·워크스페이스의 디렉터리(상대 경로, Xcode Cloud 만 쓴다. 생략하면 저장소 루트).")
    var xcodeProjectPath: String?
    @ArgumentParser.Option(name: .customLong("signing-certificate"), help: "게시용 서명 인증서 경로(--signing-key 와 함께).")
    var signingCertificate: String?
    @ArgumentParser.Option(name: .customLong("signing-key"), help: "게시용 서명 키 경로(--signing-certificate 와 함께).")
    var signingKey: String?
    @ArgumentParser.Flag(name: .customLong("verify-signatures"), help: "내려받은 패키지의 서명 주체 변경까지 오류로 본다.")
    var verifySignatures = false
    @ArgumentParser.Option(name: [.short, .customLong("output")],
                           help: "파일을 쓸 디렉터리(보통 저장소 루트). 생략하면 표준 출력으로 낸다.")
    var output: String?
    @ArgumentParser.Flag(name: .customLong("force"), help: "이미 있는 파일을 덮어쓴다.")
    var force = false
    @ArgumentParser.Flag(name: .customLong("json"),
                         help: "파일 이름·형식·본문·주의 사항을 JSON 으로 표준 출력에 낸다(POST /api/integrations/snippets 의 응답과 같은 형태).")
    var json = false

    func validate() throws {
        // 빈 값은 «현재 디렉터리»도 «루트»도 아니다 — 설정되지 않은 변수(`-o "$OUT"`)가 파일 시스템 루트를 가리키게 두지 않는다.
        if let output, output.trimmingCharacters(in: .whitespaces).isEmpty {
            throw ValidationError("--output 에 빈 값이 왔습니다. 디렉터리를 지정하거나 옵션을 빼세요.")
        }
        if json, output != nil { throw ValidationError("--json 은 표준 출력으로만 냅니다. --output 과 함께 쓸 수 없습니다.") }
    }

    func run() throws {
        try execute(output: { print($0) }, note: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) })
    }

    func execute(output print: (String) -> Void, note: (String) -> Void) throws {
        let snippets: [CISnippet]
        do {
            let signing = try CISigningOptions(certificatePath: signingCertificate, keyPath: signingKey,
                                               verificationEnabled: verifySignatures)
            snippets = try CISnippetGenerator.generate(CISnippetInput(
                platform: platform, authMode: auth.mode, registryURL: registryURL, scope: scope, tenant: tenant,
                packagePath: packagePath, xcodeProjectPath: xcodeProjectPath, signing: signing))
        } catch {
            // 입력 값을 되비추지 않는다 — 어느 입력이 틀렸는지만 Core 의 문구로 알린다.
            note((error as? CISnippetError)?.description ?? "CI 스니펫 입력이 유효하지 않습니다.")
            throw ExitCode.failure
        }

        if json {
            // 기계가 읽는 출력: 본문과 주의 사항을 한 문서로 표준 출력에만 낸다(표준 오류로 나누지 않는다).
            struct Report: Encodable {
                struct Caveat: Encodable { let code: String; let message: String; let parameters: [String: String] }
                struct Snippet: Encodable { let fileName: String; let format: String; let body: String; let caveats: [Caveat] }
                let snippets: [Snippet]
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let report = Report(snippets: snippets.map { snippet in
                .init(fileName: snippet.fileName, format: snippet.format.rawValue, body: snippet.body,
                      caveats: snippet.caveats.map { .init(code: $0.code, message: $0.message, parameters: $0.parameters) })
            })
            print(String(decoding: try encoder.encode(report), as: UTF8.self))
            return
        }

        if let output {
            let root = (output as NSString).expandingTildeInPath
            do {
                // 먼저 전부 확인하고(--force 가 아니면 하나라도 있으면 아무것도 쓰지 않는다), 그다음에 쓴다.
                if !force {
                    for snippet in snippets where try SafeWriter.exists(root: root, relativePath: snippet.fileName) {
                        note("이미 있는 파일은 덮어쓰지 않습니다: \(snippet.fileName) (--force 로 덮어씁니다)")
                        throw ExitCode.failure
                    }
                }
                for snippet in snippets {
                    try SafeWriter.write(Data(snippet.body.utf8), root: root, relativePath: snippet.fileName,
                                         mode: snippet.format == .sh ? 0o755 : 0o644, replacing: force)
                    note("작성: \(snippet.fileName)")
                }
            } catch let error as SafeWriter.Failure {
                note(error.message)
                throw ExitCode.failure
            }
        } else {
            for snippet in snippets {
                // 여러 파일이면 어느 파일의 내용인지 알 수 있게 경로를 알린다(본문은 표준 출력에만 낸다).
                if snippets.count > 1 { note("# \(snippet.fileName)") }
                print(snippet.body)
            }
        }
        for caveat in snippets.first?.caveats ?? [] { note("주의: \(caveat.message)") }
    }
}

/// 출력 디렉터리 아래에만 파일을 만든다. 경로를 문자열로 확인한 뒤 여는 대신, 디렉터리를 한 단계씩 **연 채로** 내려가며
/// 각 단계에서 심볼릭 링크를 거부한다(`O_NOFOLLOW`) — 확인과 쓰기 사이에 디렉터리가 링크로 바뀌어도 따라가지 않는다.
enum SafeWriter {
    struct Failure: Error {
        let message: String
    }

    /// `relativePath` 의 마지막 요소가 있는 디렉터리를 연다. `create` 면 없는 디렉터리를 만든다.
    /// 디렉터리가 없고 만들지도 않으면 nil 이다.
    private static func openParent(root rawRoot: String, relativePath: String, create: Bool) throws -> Int32? {
        // 끝의 `/` 와 `/.` 를 떼어 낸다 — `link/` 나 `link/.` 로 쓰면 링크가 «중간 요소»가 되어 `O_NOFOLLOW` 를 지나간다.
        var root = rawRoot
        while root.count > 1, root.hasSuffix("/") || root.hasSuffix("/.") {
            root.removeLast(root.hasSuffix("/.") ? 2 : 1)
        }
        // 여기서 빈 문자열이 되는 것은 `/.` 같은 루트 표기를 정리한 경우뿐이다(빈 입력은 명령이 먼저 거부한다).
        guard !root.isEmpty || rawRoot.hasPrefix("/") else { throw Failure(message: "출력 디렉터리가 비어 있습니다.") }
        if root.isEmpty { root = "/" }
        if create { _ = mkdir(root, 0o755) }
        // 출력 디렉터리 자체가 심볼릭 링크여도 따라가지 않는다(그 앞의 경로 요소는 사용자가 준 위치라 그대로 따른다).
        var directory = open(root, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard directory >= 0 else {
            if !create, errno == ENOENT { return nil }
            throw Failure(message: "출력 디렉터리를 열 수 없습니다(없거나, 디렉터리가 아니거나, 심볼릭 링크입니다).")
        }
        for component in relativePath.split(separator: "/").dropLast() {
            let name = String(component)
            if create, mkdirat(directory, name, 0o755) != 0, errno != EEXIST {
                close(directory)
                throw Failure(message: "디렉터리를 만들 수 없습니다: \(name)")
            }
            let next = openat(directory, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            let failure = errno
            close(directory)
            guard next >= 0 else {
                if !create, failure == ENOENT { return nil }
                throw Failure(message: "출력 경로의 디렉터리가 심볼릭 링크이거나 디렉터리가 아니라 쓰지 않습니다: \(name)")
            }
            directory = next
        }
        return directory
    }

    private static func fileName(_ relativePath: String) -> String {
        relativePath.split(separator: "/").last.map(String.init) ?? relativePath
    }

    /// 그 자리에 무언가(파일·디렉터리·심볼릭 링크) 있는가. 링크를 따라가지 않는다.
    static func exists(root: String, relativePath: String) throws -> Bool {
        guard let directory = try openParent(root: root, relativePath: relativePath, create: false) else { return false }
        defer { close(directory) }
        var info = stat()
        return fstatat(directory, fileName(relativePath), &info, AT_SYMLINK_NOFOLLOW) == 0
    }

    /// 같은 디렉터리의 임시 파일에 전부 쓰고 권한까지 맞춘 뒤에 제자리에 놓는다 — 쓰다가 실패해도 기존 파일은 그대로다.
    /// `replacing` 이면 이름을 바꿔 덮고(`renameat`: 그 자리의 항목이 링크면 링크 자체가 바뀐다), 아니면 없을 때만
    /// 놓는다(`linkat`: 이미 있으면 실패한다).
    static func write(_ data: Data, root: String, relativePath: String, mode: mode_t, replacing: Bool) throws {
        guard let directory = try openParent(root: root, relativePath: relativePath, create: true) else {
            throw Failure(message: "출력 디렉터리를 열 수 없습니다.")
        }
        defer { close(directory) }
        let name = fileName(relativePath)
        let temporary = ".\(name).\(UUID().uuidString).tmp"
        let file = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode)
        guard file >= 0 else { throw Failure(message: "파일을 만들 수 없습니다: \(relativePath)") }
        var placed = false
        defer { if !placed { unlinkat(directory, temporary, 0) } }
        do {
            let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
            try handle.write(contentsOf: data)
            // umask 와 무관하게 요청한 권한으로 맞춘다(실행 스크립트).
            guard fchmod(file, mode) == 0 else { throw Failure(message: "권한을 설정할 수 없습니다: \(relativePath)") }
        } catch let error as Failure {
            throw error
        } catch {
            throw Failure(message: "파일을 쓸 수 없습니다: \(relativePath)")
        }
        if replacing {
            guard renameat(directory, temporary, directory, name) == 0 else {
                throw Failure(message: "기존 파일을 바꿀 수 없습니다: \(relativePath)")
            }
            placed = true
        } else {
            guard linkat(directory, temporary, directory, name, 0) == 0 else {
                throw Failure(message: "파일을 만들 수 없습니다(이미 있거나 권한이 없습니다): \(relativePath)")
            }
        }
    }
}
