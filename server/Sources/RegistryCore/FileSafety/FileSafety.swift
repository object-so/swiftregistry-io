import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// 설정 파일을 디스크에 쓰기 전 변경을 안전하게 다루는 공통 primitives(#58). setup 계열 명령이 이 유틸을 통해서만
/// 디스크에 쓴다: 계획(plan) 산출 → `--dry-run`이면 출력만, 아니면 적용(apply: 백업 + 원자적 쓰기).
///
/// 순수 로직이라 ``RegistryCore``에 둔다(파일 I/O는 ``FileSafetyIO``로 주입받아 결정적 단위 테스트가 가능; #56·#57과
/// 동일 패턴). `--dry-run` ArgumentParser 옵션·명령 출력 배선은 이 primitives를 쓰는 setup 명령(#59/#60)에서 추가한다.
///
/// **데이터 보존 불변식**: 기존 사용자 설정은 절대 잃지 않는다 — `update`는 항상 **기존 파일을 덮어쓰지 않는 새 백업**으로
/// 보존한 뒤에야 원본을 원자적으로 갱신한다. 못 읽는 파일·심볼릭 링크는 오분류/silent 파괴를 막기 위해 거부한다.

/// 대상 파일에 일어날 변경의 종류.
public enum FileChangeAction: Equatable, Sendable {
    /// 대상 파일이 없어 새로 생성한다(백업 없음).
    case create
    /// 대상 파일이 있고 내용이 달라 **백업 후 덮어쓴다**.
    case update
    /// 신규 내용이 기존과 동일해 쓸 필요가 없다(no-op).
    case unchanged
}

/// 한 파일에 대한 **변경 계획**: 무엇을 어떻게 바꿀지 + 백업 경로 + 미리보기 diff + 적용할 신규 내용.
/// 신규 내용을 plan에 바인딩해 dry-run에서 본 계획과 실제 적용이 어긋나지 않게 한다.
public struct FileWritePlan: Equatable, Sendable {
    public let path: String
    public let action: FileChangeAction
    /// `update`일 때 기존 파일을 보존하는 (기존 백업과 충돌하지 않는) 타임스탬프 백업 경로(그 외 nil).
    public let backupPath: String?
    /// 기존→신규 라인 단위 diff(`- ` 제거/`+ ` 추가; `unchanged`면 빈 문자열). 민감 값은 redactor로 가려진다.
    public let diff: String
    /// 적용 시 기록할 신규 내용(plan/apply 발산 방지를 위해 plan에 바인딩).
    public let newContents: String
    /// plan 시점에 읽은 기존 내용(update의 CAS용; create면 nil). apply가 직전에 재읽기해 이 값과 다르면 동시 수정으로
    /// 보고 중단한다(다른 라이터의 변경을 백업·디스크 어디에도 없이 잃지 않도록).
    public let expectedExisting: String?

    public init(path: String, action: FileChangeAction, backupPath: String?, diff: String,
                newContents: String, expectedExisting: String? = nil) {
        self.path = path
        self.action = action
        self.backupPath = backupPath
        self.diff = diff
        self.newContents = newContents
        self.expectedExisting = expectedExisting
    }
}

/// 파일 안전 쓰기 중 발생할 수 있는 오류.
public enum FileSafetyError: Error, Equatable, CustomStringConvertible {
    /// 백업 경로가 이미 존재해 덮어쓰기를 거부했다(기존 백업/데이터 보호).
    case backupWouldOverwrite(String)
    /// `update` 계획인데 백업 경로가 없다(백업 없는 덮어쓰기 거부).
    case missingBackupForUpdate(String)
    /// 파일이 존재하지만 읽을 수 없다(권한/ACL) — create로 오분류해 백업 없이 덮어쓰는 것을 거부.
    case unreadable(String)
    /// 대상이 심볼릭 링크다 — 원자적 쓰기가 링크를 일반 파일로 대체해 사용자 dotfile 구성을 망가뜨리므로 거부.
    case symlinkNotSupported(String)
    /// 원자적 쓰기(임시 파일 생성 또는 rename)에 실패했다.
    case writeFailed(String)
    /// plan 이후 다른 라이터가 파일을 바꿨다(CAS 불일치) — 그 변경을 잃지 않도록 덮어쓰지 않고 중단.
    case concurrentModification(String)
    /// 여러 파일을 함께 적용하다 실패했고, 이미 쓴 파일 중 **되돌리지 못한 것**이 있다(경로 목록).
    case partiallyApplied([String])

    public var description: String {
        switch self {
        case .backupWouldOverwrite(let path):
            return "백업 경로가 이미 존재해 덮어쓸 수 없습니다(데이터 보호): '\(path)'."
        case .missingBackupForUpdate(let path):
            return "기존 파일을 갱신하려면 백업이 필요합니다(백업 없는 덮어쓰기 거부): '\(path)'."
        case .unreadable(let path):
            return "파일이 존재하지만 읽을 수 없습니다(권한 확인 필요): '\(path)'."
        case .symlinkNotSupported(let path):
            return "심볼릭 링크는 지원하지 않습니다(링크 대상을 직접 지정하세요): '\(path)'."
        case .writeFailed(let path):
            return "파일을 원자적으로 쓰지 못했습니다: '\(path)'."
        case .concurrentModification(let path):
            return "다른 프로세스가 파일을 변경했습니다(동시 수정 — 다시 시도하세요): '\(path)'."
        case .partiallyApplied(let paths):
            return "일부 파일만 적용된 채 되돌리지 못했습니다(직접 확인이 필요합니다): \(paths.map { "'\($0)'" }.joined(separator: ", "))."
        }
    }
}

/// 파일 I/O를 주입 가능하게 추상화한다 — file-safety 로직을 실제 디스크 없이 단위 테스트할 수 있도록(#58).
public protocol FileSafetyIO: Sendable {
    /// 경로의 텍스트(없거나 못 읽으면 nil). 존재 여부는 ``exists(_:)``로 구분한다.
    func readIfExists(_ path: String) -> String?
    /// 경로의 **원본 바이트**(없거나 못 읽으면 nil). ``readIfExists(_:)``의 손실 UTF-8 디코딩(잘못된 바이트를 U+FFFD로
    /// 대체)이 검증을 우회하는 것을 막는다 — doctor가 유효 UTF-8 여부를 원본 바이트로 판별하는 데 쓴다.
    func readBytesIfExists(_ path: String) -> Data?
    /// 경로(파일/디렉터리)가 존재하는가 — 백업 경로 충돌 회피 + unreadable 판별에 쓴다.
    func exists(_ path: String) -> Bool
    /// 경로가 **일반 파일**로 존재하는가(디렉터리는 false). 디렉터리명 `Package.swift`를 패키지 루트로 오인하지 않도록
    /// 상향 탐색이 정규 파일만 인정하는 데 쓴다(``ProjectDetector``와 동일 기준).
    func isFile(_ path: String) -> Bool
    /// 경로 자체가 심볼릭 링크인가(링크를 따라가지 않고 판별).
    func isSymlink(_ path: String) -> Bool
    /// **원자적 쓰기**(유니크 임시 파일 → rename/link): 부분 기록 방지. 부모 디렉터리 생성·기존 파일 권한 보존·신규는
    /// 비공개 0600. `exclusive`(create용)면 대상이 이미 있을 때 **덮어쓰지 않고 실패**한다(늦게 생긴 파일 손실 방지).
    func writeAtomically(_ contents: String, to path: String, exclusive: Bool) throws
    /// 기존 파일을 백업 경로로 복사한다(원본 보존). **목적지가 이미 있으면 덮어쓰지 않고 throw**(데이터 보호).
    func copy(from source: String, to destination: String) throws
    /// `path`에 대한 **배타 락**을 잡고 `body`를 실행한다(update의 CAS+백업+쓰기를 직렬화 — 두 setup 라이터가
    /// CAS 통과 후 서로의 변경을 덮어쓰는 race 차단). 락은 `body` 동안만 유지된다.
    func withExclusiveLock<T>(_ path: String, _ body: () throws -> T) throws -> T
    /// 파일을 지운다. 여러 파일을 함께 적용하다 실패했을 때 **이번 실행이 새로 만든 파일**을 되돌리는 데만 쓴다
    /// (``FileSafety/applyAll(_:io:)``).
    func remove(_ path: String) throws
}

extension FileSafetyIO {
    /// 기본 구현: 텍스트를 UTF-8로 인코딩해 돌려준다(손실 없음 — 인메모리 테스트 IO처럼 String만 다루는 경우).
    /// 실제 파일 IO는 원본 바이트를 그대로 읽도록 override한다(잘못된 UTF-8 검출).
    public func readBytesIfExists(_ path: String) -> Data? {
        readIfExists(path).map { Data($0.utf8) }
    }
    /// 기본 구현: `exists`로 근사한다(파일/디렉터리 구분이 없는 인메모리 IO용). 실제 파일 IO는 정규 파일만 참으로
    /// override한다(디렉터리 제외).
    public func isFile(_ path: String) -> Bool { exists(path) }
    /// 기본 구현: 지원하지 않는다(되돌리기가 «되돌리지 못했다»고 보고하게 된다). 실제 파일 IO 가 override 한다.
    public func remove(_ path: String) throws { throw FileSafetyError.writeFailed(path) }
}

/// `FileManager` 기반 실제 파일 I/O.
public struct FileManagerFileSafetyIO: FileSafetyIO {
    public init() {}

    public func readIfExists(_ path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
    public func readBytesIfExists(_ path: String) -> Data? {
        FileManager.default.contents(atPath: path)   // 원본 바이트(손실 디코딩 없음)
    }
    public func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }
    public func isFile(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
    }
    public func isSymlink(_ path: String) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
    }
    public func writeAtomically(_ contents: String, to path: String, exclusive: Bool) throws {
        let fileManager = FileManager.default
        let url = URL(fileURLWithPath: path)
        let directory = url.deletingLastPathComponent()
        // fresh 머신/CI 이미지에서 `~/.swiftpm/configuration`가 없을 수 있다 — 부모를 먼저 생성한다(bootstrap 가능하게).
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        // 목표 권한: 기존 파일이 있으면 그 권한을 보존하고, 없으면 **비공개 기본(0600)** — 설정에 인증 토큰이 보존될 수
        // 있으므로(API가 dry-run diff에서 그런 라인을 가린다) 공유 머신의 다른 사용자가 읽지 못하게 한다.
        let mode = ((try? fileManager.attributesOfItem(atPath: path)[.posixPermissions]) as? NSNumber) ?? NSNumber(value: 0o600)
        // 같은 디렉터리에 **처음부터 목표 권한으로** **유니크**(pid+UUID) 임시 파일을 만든다 — 동시/stale 임시 파일 충돌
        // 방지. 임시 파일이 이미 목표 권한이라 rename/link 후 "권한이 느슨한 창(window)"이 없다.
        let tempPath = directory.appendingPathComponent(
            ".\(url.lastPathComponent).\(ProcessInfo.processInfo.processIdentifier).\(UUID().uuidString).tmp").path
        guard fileManager.createFile(atPath: tempPath, contents: Data(contents.utf8), attributes: [.posixPermissions: mode]) else {
            throw FileSafetyError.writeFailed(path)
        }
        defer { try? fileManager.removeItem(atPath: tempPath) }   // link 성공/실패 모두 임시 파일 정리
        if exclusive {
            // create: POSIX `link`는 대상이 이미 있으면 **atomically 실패**(EEXIST)한다 — plan(.create) 이후 다른
            // 프로세스가 파일을 만들었어도 백업 없이 덮어쓰지 않고 거부해 사용자 config를 보존한다.
            guard link(tempPath, path) == 0 else { throw FileSafetyError.writeFailed(path) }
        } else {
            // update: 백업이 선행됐으므로 `rename`으로 원자적 교체(대상 덮어쓰기 의도).
            guard rename(tempPath, path) == 0 else { throw FileSafetyError.writeFailed(path) }
        }
    }
    public func copy(from source: String, to destination: String) throws {
        // 백업은 **절대 기존 파일을 덮어쓰지 않는다**(데이터 보호) — 목적지가 있으면 손실 대신 실패시킨다.
        guard !FileManager.default.fileExists(atPath: destination) else {
            throw FileSafetyError.backupWouldOverwrite(destination)
        }
        try FileManager.default.copyItem(atPath: source, toPath: destination)
    }
    public func remove(_ path: String) throws {
        do { try FileManager.default.removeItem(atPath: path) }
        catch { throw FileSafetyError.writeFailed(path) }
    }

    public func withExclusiveLock<T>(_ path: String, _ body: () throws -> T) throws -> T {
        // 별도 잠금 파일(`<path>.lock`)에 advisory `flock(LOCK_EX)`을 걸어 다른 FileSafety 라이터를 직렬화한다 —
        // CAS 통과 후 backup/rename 사이에 끼어드는 동시 라이터 race를 차단한다. 잠금 파일은 0바이트로 남겨둔다
        // (보유 중 unlink는 또 다른 race를 만들기 때문). 부모 디렉터리는 writeAtomically가 보장하지 못할 수 있어 먼저 생성.
        let lockPath = path + ".lock"
        try? FileManager.default.createDirectory(
            at: URL(fileURLWithPath: lockPath).deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = open(lockPath, O_CREAT | O_RDWR, 0o600)
        guard descriptor >= 0 else { throw FileSafetyError.writeFailed(lockPath) }
        defer { flock(descriptor, LOCK_UN); close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else { throw FileSafetyError.writeFailed(lockPath) }
        return try body()
    }
}

/// 설정 파일 변경의 계획·적용을 담당하는 순수 로직(#58).
public enum FileSafety {
    /// 신규 내용을 쓸 **계획**을 만든다(디스크 미변경). dry-run은 이 계획을 출력만 하고 ``apply(_:io:)``를 호출하지 않는
    /// 것으로 구현된다. `update`면 기존 백업과 충돌하지 않는 유니크 백업 경로를 `io.exists`로 탐색해 잡는다.
    ///
    /// 거부(throw): 대상이 **심볼릭 링크**(원자적 쓰기가 링크를 대체해 dotfile 구성 파괴)이거나, **존재하지만 못 읽는**
    /// 파일(create로 오분류해 백업 없이 덮어쓰는 것 방지)인 경우. `diff`의 민감 값은 `redact`로 가린다(로그 노출 방지).
    public static func plan(
        path: String,
        newContents: String,
        now: Date,
        io: FileSafetyIO,
        redact: (String) -> String = FileSafety.redactDiffLine
    ) throws -> FileWritePlan {
        if io.isSymlink(path) {
            throw FileSafetyError.symlinkNotSupported(path)
        }
        guard let existing = io.readIfExists(path) else {
            // 못 읽는데 존재하면(권한/ACL) create로 오분류하지 말고 거부한다(데이터 보존).
            guard !io.exists(path) else { throw FileSafetyError.unreadable(path) }
            return FileWritePlan(path: path, action: .create, backupPath: nil,
                                 diff: lineDiff(old: "", new: newContents, redact: redact), newContents: newContents)
        }
        if existing == newContents {
            return FileWritePlan(path: path, action: .unchanged, backupPath: nil, diff: "", newContents: newContents)
        }
        return FileWritePlan(path: path, action: .update,
                             backupPath: backupPath(for: path, now: now, io: io),
                             diff: lineDiff(old: existing, new: newContents, redact: redact),
                             newContents: newContents, expectedExisting: existing)
    }

    /// 계획을 적용한다(백업 + 원자적 쓰기). `unchanged`면 no-op. dry-run에서는 호출하지 않는다.
    /// `update`인데 백업 경로가 없으면 백업 없는 덮어쓰기를 거부한다(throw).
    public static func apply(_ plan: FileWritePlan, io: FileSafetyIO) throws {
        switch plan.action {
        case .unchanged:
            return
        case .create:
            // 배타적 생성: plan(.create) 이후 다른 프로세스가 파일을 만들었으면 백업 없이 덮어쓰지 않고 실패한다(데이터 보존).
            try io.writeAtomically(plan.newContents, to: plan.path, exclusive: true)
        case .update:
            guard let backup = plan.backupPath else {
                throw FileSafetyError.missingBackupForUpdate(plan.path)
            }
            // 배타 락으로 CAS+백업+쓰기를 직렬화해 동시 라이터 race를 닫는다. 락 안에서 CAS: plan 이후 다른 라이터가
            // 파일을 바꿨으면(현재 != plan이 본 내용) 덮어쓰지 않고 중단한다(그 변경을 백업·디스크 어디에도 없이 잃지 않게).
            try io.withExclusiveLock(plan.path) {
                // 심볼릭 링크 재확인: plan 이후 대상이 (같은 내용의) 심볼릭 링크로 바뀌면 내용-CAS는 통과하지만 쓰기가
                // 링크를 일반 파일로 대체해 dotfile 구성을 깬다 — 락 안에서 다시 검사해 그 경우도 거부한다.
                guard !io.isSymlink(plan.path) else {
                    throw FileSafetyError.symlinkNotSupported(plan.path)
                }
                guard io.readIfExists(plan.path) == plan.expectedExisting else {
                    throw FileSafetyError.concurrentModification(plan.path)
                }
                try io.copy(from: plan.path, to: backup)   // 원본을 (충돌하지 않는) 백업으로 보존
                try io.writeAtomically(plan.newContents, to: plan.path, exclusive: false)
            }
        }
    }

    /// 여러 계획을 **함께** 적용한다: 하나라도 실패하면 이미 적용한 것을 되돌린 뒤 그 오류를 던진다. 서로 짝을 이루는
    /// 설정 파일(예: registries.json 과 mirrors.json)이 한쪽만 바뀐 채 남지 않게 한다. 두 파일을 한 번에 바꾸는 원자적
    /// 연산은 없으므로 «되돌리기»로 보장한다:
    ///  - 새로 만든 파일은 지운다(그 사이 다른 내용으로 바뀌었으면 건드리지 않는다).
    ///  - 고친 파일은 계획이 본 원래 내용으로 다시 쓴다(그 사이 다른 내용으로 바뀌었으면 건드리지 않는다). 백업 파일은 남는다.
    /// 되돌리기까지 실패하면 ``FileSafetyError/partiallyApplied(_:)``로 **남은 경로를 알린다** — 조용히 반쯤 적용된
    /// 상태로 끝나지 않는다.
    public static func applyAll(_ plans: [FileWritePlan], io: FileSafetyIO) throws {
        var applied: [FileWritePlan] = []
        do {
            for plan in plans {
                try apply(plan, io: io)
                applied.append(plan)
            }
        } catch {
            var stuck: [String] = []
            for plan in applied.reversed() {
                guard plan.action != .unchanged else { continue }
                // 🔴 «아직 우리가 쓴 내용인가»의 확인과 되돌리는 쓰기를 **같은 파일 잠금 안에서** 한다(적용할 때와 같은
                // 잠금). 잠금 밖에서 확인하면, 확인과 쓰기 사이에 다른 라이터가 끼어들어 커밋한 내용을 되돌리기가
                // 지우거나 덮어쓴다. 우리가 쓴 내용이 아니거나 그 사이 심볼릭 링크로 바뀌었으면 건드리지 않고 남긴다.
                do {
                    let reverted = try io.withExclusiveLock(plan.path) { () -> Bool in
                        guard !io.isSymlink(plan.path), io.readIfExists(plan.path) == plan.newContents else { return false }
                        switch plan.action {
                        case .create: try io.remove(plan.path)
                        case .update: try io.writeAtomically(plan.expectedExisting ?? "", to: plan.path, exclusive: false)
                        case .unchanged: break
                        }
                        return true
                    }
                    if !reverted { stuck.append(plan.path) }
                } catch { stuck.append(plan.path) }
            }
            if !stuck.isEmpty { throw FileSafetyError.partiallyApplied(stuck.sorted()) }
            throw error
        }
    }

    /// 기존 파일의 백업 경로(`<path>.<UTC yyyyMMdd'T'HHmmss'Z'>.bak`). 같은 초에 두 번 갱신해도 **기존 백업을 덮어쓰지
    /// 않도록**, 이미 존재하면 `-1`·`-2` 접미로 유니크 슬롯을 찾는다(원본 영구 손실 방지). 파일명 안전하도록 콜론 미사용.
    static func backupPath(for path: String, now: Date, io: FileSafetyIO) -> String {
        let base = "\(path).\(timestamp(now))"
        var candidate = "\(base).bak"
        var counter = 1
        while io.exists(candidate) {
            candidate = "\(base).bak-\(counter)"
            counter += 1
        }
        return candidate
    }

    static func timestamp(_ now: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: now)
    }

    /// 라인 단위 diff(stdlib ``CollectionDifference`` 사용 — 핸드롤 LCS 불필요). 제거는 `- `, 추가는 `+ ` 접두로,
    /// **파일 순서(오프셋 오름차순)** 로 출력한다(`removals`·`insertions` 모두 오프셋 오름차순 제공). 각 라인은 `redact`로
    /// 민감 값을 가린 뒤 출력한다(기존 config의 토큰/자격증명이 미리보기·로그로 새지 않도록). 변경이 없으면 빈 문자열.
    static func lineDiff(old: String, new: String, redact: (String) -> String = FileSafety.redactDiffLine) -> String {
        let oldLines = old.isEmpty ? [] : old.components(separatedBy: "\n")
        let newLines = new.isEmpty ? [] : new.components(separatedBy: "\n")
        let difference = newLines.difference(from: oldLines)
        if difference.isEmpty { return "" }
        var rendered: [String] = []
        for case let .remove(_, line, _) in difference.removals {     // removals는 오프셋 오름차순 → 파일 순서대로
            rendered.append("- \(redact(line))")
        }
        for case let .insert(_, line, _) in difference.insertions {   // insertions도 오프셋 오름차순
            rendered.append("+ \(redact(line))")
        }
        return rendered.joined(separator: "\n")
    }

    /// diff 미리보기에 넣기 전 라인의 **민감 값을 가린다**(기본 redactor). 민감 키(token·password·secret 등)가 있는
    /// 라인은 값 노출을 막기 위해 통째로 가리고, URL의 userinfo(`scheme://user:pw@host`)는 자격증명을 `***@`로 마스킹한다.
    /// 호출자(setup 명령)는 더 정밀한 의미 기반 redactor를 주입할 수 있다.
    public static func redactDiffLine(_ line: String) -> String {
        let lowercased = line.lowercased()
        // 키 매칭 전 구분자(`-`/`_`)를 제거해 `api-key`·`api_key`·`apikey`를 동일하게 잡는다(하이픈/언더스코어 변형).
        let normalized = lowercased.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: "_", with: "")
        let sensitiveKeys = ["token", "password", "secret", "credential", "authorization",
                             "apikey", "accesskey", "privatekey", "clientsecret", "accesstoken"]
        if sensitiveKeys.contains(where: normalized.contains) {
            return "<민감 설정값 가려짐>"
        }
        // userinfo 자격증명(`user:secret@`) 마스킹 — URL(`scheme://user:pw@host`)과 scp형(`user:pw@host:path`) 모두.
        // 각 `@`마다 직전 구분자(`"`·공백·`/`·줄 시작)부터 `@`까지를 userinfo로 보고, 그 안에 `:`가 있으면(비밀번호/토큰)
        // `***`로 가린다. `git@host`처럼 `:` 없는 사용자명은 비밀이 아니므로 유지한다.
        var result = ""
        var cursor = line.startIndex
        while let at = line[cursor...].firstIndex(of: "@") {
            // 값(value) 시작: 직전 `"` 또는 공백 다음(없으면 cursor). scheme의 `/`는 경계로 쓰지 않는다(URL 판별을 위해).
            let before = line[cursor..<at]
            var valueStart = before.startIndex
            for delimiter in ["\"", " "] {
                if let range = before.range(of: delimiter, options: .backwards) {
                    valueStart = Swift.max(valueStart, range.upperBound)
                }
            }
            let value = line[valueStart..<at]
            // URL(`scheme://...@`)이면 userinfo는 `://` 다음 — **콜론 유무와 무관하게 전부 마스킹**(URL userinfo는 모두
            // 자격증명 벡터; 토큰만 든 `https://ghp_x@host`도 가린다). scp형(scheme 없음)은 `user:pw@`처럼 `:`가 있을 때만
            // 마스킹하고 bare 사용자명(`git@host`)은 유지한다.
            let isURL = value.contains("://")
            let userinfoStart = (isURL ? value.range(of: "://", options: .backwards)?.upperBound : nil) ?? valueStart
            if isURL || line[userinfoStart..<at].contains(":") {
                result += line[cursor..<userinfoStart] + "***"
            } else {
                result += line[cursor..<at]                       // scp bare 사용자명(비밀 아님) → 유지
            }
            result += "@"
            cursor = line.index(after: at)
        }
        result += line[cursor...]
        return result
    }
}
