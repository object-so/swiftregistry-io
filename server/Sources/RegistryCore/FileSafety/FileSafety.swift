import Foundation

/// 설정 파일을 디스크에 쓰기 전 변경을 안전하게 다루는 공통 primitives(#58). setup 계열 명령이 이 유틸을 통해서만
/// 디스크에 쓴다: 계획(plan) 산출 → `--dry-run`이면 출력만, 아니면 적용(apply: 백업 + 원자적 쓰기).
///
/// 순수 로직이라 ``RegistryCore``에 둔다(파일 I/O는 ``FileSafetyIO``로 주입받아 결정적 단위 테스트가 가능; #56·#57과
/// 동일 패턴). `--dry-run` ArgumentParser 옵션·명령 출력 배선은 이 primitives를 쓰는 setup 명령(#59/#60)에서 추가한다.
///
/// **데이터 보존 불변식**: 기존 사용자 설정은 절대 잃지 않는다 — `update`는 항상 **기존 파일을 덮어쓰지 않는 새 백업**으로
/// 보존한 뒤에야 원본을 원자적으로 갱신한다. 백업 경로가 이미 있으면(같은 초 재적용 등) 덮어쓰지 않고 유니크 슬롯을 쓴다.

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
    /// 기존→신규 라인 단위 diff(`- ` 제거/`+ ` 추가; `unchanged`면 빈 문자열).
    public let diff: String
    /// 적용 시 기록할 신규 내용(plan/apply 발산 방지를 위해 plan에 바인딩).
    public let newContents: String

    public init(path: String, action: FileChangeAction, backupPath: String?, diff: String, newContents: String) {
        self.path = path
        self.action = action
        self.backupPath = backupPath
        self.diff = diff
        self.newContents = newContents
    }
}

/// 파일 안전 쓰기 중 발생할 수 있는 오류.
public enum FileSafetyError: Error, Equatable, CustomStringConvertible {
    /// 백업 경로가 이미 존재해 덮어쓰기를 거부했다(기존 백업/데이터 보호).
    case backupWouldOverwrite(String)
    /// `update` 계획인데 백업 경로가 없다(백업 없는 덮어쓰기 거부).
    case missingBackupForUpdate(String)

    public var description: String {
        switch self {
        case .backupWouldOverwrite(let path):
            return "백업 경로가 이미 존재해 덮어쓸 수 없습니다(데이터 보호): '\(path)'."
        case .missingBackupForUpdate(let path):
            return "기존 파일을 갱신하려면 백업이 필요합니다(백업 없는 덮어쓰기 거부): '\(path)'."
        }
    }
}

/// 파일 I/O를 주입 가능하게 추상화한다 — file-safety 로직을 실제 디스크 없이 단위 테스트할 수 있도록(#58).
public protocol FileSafetyIO: Sendable {
    /// 경로의 텍스트(없으면 nil).
    func readIfExists(_ path: String) -> String?
    /// 경로(파일/디렉터리)가 존재하는가 — 백업 경로 충돌 회피에 쓴다.
    func exists(_ path: String) -> Bool
    /// **원자적 쓰기**(임시 파일 → rename): 부분 기록을 방지한다.
    func writeAtomically(_ contents: String, to path: String) throws
    /// 기존 파일을 백업 경로로 복사한다(원본 보존). **목적지가 이미 있으면 덮어쓰지 않고 throw**(데이터 보호).
    func copy(from source: String, to destination: String) throws
}

/// `FileManager` 기반 실제 파일 I/O.
public struct FileManagerFileSafetyIO: FileSafetyIO {
    public init() {}

    public func readIfExists(_ path: String) -> String? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
    public func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }
    public func writeAtomically(_ contents: String, to path: String) throws {
        // Foundation의 `.atomic`은 임시 파일에 쓴 뒤 rename으로 교체한다(부분 기록 방지).
        try Data(contents.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
    public func copy(from source: String, to destination: String) throws {
        // 백업은 **절대 기존 파일을 덮어쓰지 않는다**(데이터 보호) — 목적지가 있으면 손실 대신 실패시킨다.
        guard !FileManager.default.fileExists(atPath: destination) else {
            throw FileSafetyError.backupWouldOverwrite(destination)
        }
        try FileManager.default.copyItem(atPath: source, toPath: destination)
    }
}

/// 설정 파일 변경의 계획·적용을 담당하는 순수 로직(#58).
public enum FileSafety {
    /// 신규 내용을 쓸 **계획**을 만든다(디스크 미변경). dry-run은 이 계획을 출력만 하고 ``apply(_:io:)``를 호출하지 않는
    /// 것으로 구현된다. `update`면 기존 백업과 충돌하지 않는 유니크 백업 경로를 `io.exists`로 탐색해 잡는다.
    public static func plan(path: String, newContents: String, now: Date, io: FileSafetyIO) -> FileWritePlan {
        guard let existing = io.readIfExists(path) else {
            return FileWritePlan(path: path, action: .create, backupPath: nil,
                                 diff: lineDiff(old: "", new: newContents), newContents: newContents)
        }
        if existing == newContents {
            return FileWritePlan(path: path, action: .unchanged, backupPath: nil, diff: "", newContents: newContents)
        }
        return FileWritePlan(path: path, action: .update,
                             backupPath: backupPath(for: path, now: now, io: io),
                             diff: lineDiff(old: existing, new: newContents), newContents: newContents)
    }

    /// 계획을 적용한다(백업 + 원자적 쓰기). `unchanged`면 no-op. dry-run에서는 호출하지 않는다.
    /// `update`인데 백업 경로가 없으면 백업 없는 덮어쓰기를 거부한다(throw).
    public static func apply(_ plan: FileWritePlan, io: FileSafetyIO) throws {
        switch plan.action {
        case .unchanged:
            return
        case .create:
            // ponytail: plan(readIfExists nil)과 apply 사이에 외부가 같은 경로를 만들면 백업 없이 덮어쓴다(plan/apply
            // 분리에 내재한 TOCTOU). setup은 단일 라이터라 현실 위험 낮음. 동시 라이터를 허용하려면 배타적 생성(O_EXCL)로 격상.
            try io.writeAtomically(plan.newContents, to: plan.path)
        case .update:
            guard let backup = plan.backupPath else {
                throw FileSafetyError.missingBackupForUpdate(plan.path)
            }
            try io.copy(from: plan.path, to: backup)   // 원본을 (충돌하지 않는) 백업으로 보존
            try io.writeAtomically(plan.newContents, to: plan.path)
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
    /// 각각 라인 오프셋 오름차순으로 출력한다. 변경이 없으면 빈 문자열.
    static func lineDiff(old: String, new: String) -> String {
        let oldLines = old.isEmpty ? [] : old.components(separatedBy: "\n")
        let newLines = new.isEmpty ? [] : new.components(separatedBy: "\n")
        let difference = newLines.difference(from: oldLines)
        if difference.isEmpty { return "" }
        var rendered: [String] = []
        for case let .remove(_, line, _) in difference.removals.reversed() {   // removals는 내림차순 → 오름차순으로
            rendered.append("- \(line)")
        }
        for case let .insert(_, line, _) in difference.insertions {            // insertions는 이미 오름차순
            rendered.append("+ \(line)")
        }
        return rendered.joined(separator: "\n")
    }
}
