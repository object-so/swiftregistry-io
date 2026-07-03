import Foundation

/// `swiftregistry mirror` 명령군(#75)이 쓰는 SwiftPM `mirrors.json` 쓰기 **계획** 로직(순수·do-no-harm).
/// 파일 I/O는 ``FileSafetyIO``로 주입받아 결정적 단위 테스트가 가능하다(#56~#58·#181과 동일 패턴). CLI(``RegistryCLI``)는
/// ArgumentParser 배선과 dry-run/diff 출력만 담당하고, merge·backup·원자적 쓰기·정규화는 여기(+``FileSafety``)에 둔다.
///
/// **do-no-harm 불변식**: 기존 파일이 JSON 객체로 파싱되지 않으면 거부하고 덮어쓰지 않는다. 실제 쓰기는 ``FileSafety``
/// (백업 + 원자적 쓰기 + CAS)를 통해서만 하며, 다른 매핑·미지 키를 보존한다(``MirrorsConfiguration``의 비파괴 upsert).
public enum MirrorSetup {
    /// SwiftPM `mirrors.json`의 **프로젝트-로컬** 기본 경로(`<root>/.swiftpm/configuration/mirrors.json`).
    /// registries.json과 같은 디렉터리에 둔다(SwiftPM 규약).
    public static func defaultPath(projectRoot: String) -> String {
        let trimmed = projectRoot.hasSuffix("/") ? String(projectRoot.dropLast()) : projectRoot
        return trimmed + "/.swiftpm/configuration/mirrors.json"
    }

    /// **Xcode 프로젝트**가 읽는 mirrors.json 경로(`<sharedDataRoot>/xcshareddata/swiftpm/configuration/mirrors.json`).
    /// workspace는 아티팩트 경로 자체, xcodeproj-only는 그 안의 `project.xcworkspace`를 sharedData 루트로 쓴다 —
    /// Xcode는 SwiftPM 패키지의 `.swiftpm/configuration`을 읽지 않으므로(``RegistrySetup/xcodeConfigurationPath``와 동일
    /// 규약) 별도 위치가 필요하다(#75 Codex 리뷰 R5).
    public static func xcodeMirrorsPath(artifactPath: String, kind: ProjectKind) -> String {
        let sharedDataRoot: String
        switch kind {
        case .xcodeWorkspace: sharedDataRoot = artifactPath                                                   // <App.xcworkspace>
        case .xcodeProjectOnly: sharedDataRoot = (artifactPath as NSString).appendingPathComponent("project.xcworkspace")
        case .swiftPackage, .unknown: sharedDataRoot = artifactPath                                           // 방어(여기로 오지 않음)
        }
        return (sharedDataRoot as NSString).appendingPathComponent("xcshareddata/swiftpm/configuration/mirrors.json")
    }

    /// 공통 do-no-harm 쓰기 파이프라인: 대상을 읽어(없으면 빈 설정) `mutate`한 뒤 ``FileSafety`` 계획을 만든다(디스크
    /// 미변경). 존재하나 읽기 불가면 거부(create로 오분류해 백업 없이 덮어쓰는 것 방지). 실제 쓰기는 ``FileSafety/plan``
    /// (백업 + 원자적 쓰기 + CAS)가 처리하고, 다른 매핑·미지 키는 ``MirrorsConfiguration``이 보존한다.
    private static func plan(path: String, now: Date, io: FileSafetyIO,
                             mutate: (inout MirrorsConfiguration) throws -> Void) throws -> FileWritePlan {
        // 대상이 심볼릭 링크면 링크 대상을 읽기 전에 거부한다 — FileSafety.plan이 어차피 거부하지만, 그 전에 링크 대상을
        // 파싱·전량 로드해 엉뚱한 오류/메모리 소비가 나는 것을 막는다(#75 Codex 리뷰 R11).
        if io.isSymlink(path) { throw FileSafetyError.symlinkNotSupported(path) }
        // 기존 대상은 **SwiftPM이 로드할 수 있는 형태**여야 한다 — 아니면 거부해 SwiftPM/doctor가 거부할 파일을
        // 정규화·덮어쓰거나 '성공'을 보고하는 것을 막는다. 신규(대상 없음)는 빈 유효 설정에서 시작한다.
        var config = try loadValidTarget(path: path, io: io) ?? MirrorsConfiguration()
        try mutate(&config)
        let newContents = String(decoding: try config.serialized(), as: UTF8.self)
        return try FileSafety.plan(path: path, newContents: newContents, now: now, io: io)
    }

    /// 기존 대상을 읽어 SwiftPM이 로드할 수 있는 형태인지 검증해 반환한다(대상 없음=nil, 존재하나 읽기 불가/불량이면
    /// throw). add/import의 모든 쓰기·no-op 경로가 공유해 "대상은 SwiftPM-로드 가능해야 한다"는 불변식을 일원화한다.
    private static func loadValidTarget(path: String, io: FileSafetyIO) throws -> MirrorsConfiguration? {
        guard let bytes = io.readBytesIfExists(path) else {
            if io.exists(path) { throw FileSafetyError.unreadable(path) }   // 존재하나 못 읽음 → 거부
            return nil
        }
        return try validateLoadableTarget(bytes: bytes)
    }

    /// 대상 콘텐츠가 SwiftPM이 로드할 수 있는 형태인지 검증하고 파싱해 돌려준다(아니면 throw). 검사(SwiftPM이
    /// 실제로 거부하는 것과 일치): 유효 UTF-8(원본 바이트 — 손실 디코딩으로 정규화하지 않음)·JSON 객체·최상위 스키마
    /// (`object` 배열·정수형 `version`)·형식 불량 항목 없음(모든 항목의 original/mirror가 문자열). doctor와 같은 기준이라
    /// add/import가 doctor가 unhealthy로 보는 파일에 '성공'을 보고하지 않는다(#75 Codex 리뷰 R3).
    private static func validateLoadableTarget(bytes: Data) throws -> MirrorsConfiguration {
        guard let contents = String(bytes: bytes, encoding: .utf8) else { throw ConfigurationError.notAnObject }
        let config = try MirrorsConfiguration.parse(Data(contents.utf8))
        // doctor와 같은 기준(스키마·형식 불량·엔드포인트 형식/자격증명/공백·중복)으로 검증 — 하나라도 걸리면 거부해
        // add/import가 doctor는 unhealthy로 보는 대상에 '성공'을 보고하지 않게 한다(#75 Codex 리뷰 R5).
        guard contentIssues(config).isEmpty else { throw ConfigurationError.notAnObject }
        return config
    }

    /// 아무 변경도 하지 않는 no-op 계획(디스크 미변경). 병합할 유효 매핑이 없을 때 빈 파일을 새로 만들지 않도록 쓴다.
    private static func noOpPlan(path: String, io: FileSafetyIO) -> FileWritePlan {
        let existing = io.readIfExists(path)
        return FileWritePlan(path: path, action: .unchanged, backupPath: nil, diff: "",
                             newContents: existing ?? "", expectedExisting: existing)
    }

    /// `original`(원격 URL/식별자) → `mirror`(레지스트리/내부 미러) 매핑을 upsert하는 파일 쓰기 계획을 만든다(디스크 미변경).
    /// 같은 `original`이면 그 항목의 미지 키를 보존하고 `mirror`만 갱신한다(멱등). 두 엔드포인트는 형식·자격증명
    /// 검증(userinfo/query/fragment 거부)을 거친다. 기존 파일이 JSON 객체가 아니면 거부(throw)한다.
    public static func planAdd(original: String, mirror: String, path: String, now: Date, io: FileSafetyIO) throws -> FileWritePlan {
        try plan(path: path, now: now, io: io) { try $0.setMirror(original: original, mirror: mirror) }
    }

    /// ``planAdd(original:mirror:path:now:io:)``을 만들고 ``FileSafety/apply(_:io:)``로 적용한다(적용된 계획 반환).
    @discardableResult
    public static func runAdd(original: String, mirror: String, path: String, now: Date, io: FileSafetyIO) throws -> FileWritePlan {
        let plan = try planAdd(original: original, mirror: mirror, path: path, now: now, io: io)
        try FileSafety.apply(plan, io: io)
        return plan
    }

    // MARK: - import (소스 mirrors.json 병합)

    /// 소스 `mirrors.json` 문자열의 매핑을 대상 파일에 **비파괴 병합**하는 계획을 만든다(디스크 미변경). 각 매핑을
    /// upsert(같은 original이면 mirror만 갱신)하며 대상의 다른 매핑·미지 키를 보존한다. 소스/대상이 JSON 객체가
    /// 아니면 거부(throw). 엔드포인트는 ``MirrorsConfiguration``이 형식·자격증명 검증한다. **주의**: 소스의 형식 불량
    /// 항목(original/mirror 문자열 누락)은 ``MirrorsConfiguration/mappings``에서 드롭되므로 병합되지 않는다 — 호출부는
    /// ``droppedEntryCount(inSource:)``로 그 수를 확인해 사용자에게 알린다(조용한 누락 방지, #75 Codex 리뷰).
    public static func planImport(fromContents sourceJSON: String, path: String, now: Date, io: FileSafetyIO) throws -> FileWritePlan {
        let source = try MirrorsConfiguration.parse(Data(sourceJSON.utf8))
        // JSON 객체지만 SwiftPM 스키마(`object` 배열·`version`)가 아니면 거부한다 — 손상된 조직 표준 파일을 '성공'으로
        // 받아들여 의도한 매핑을 조용히 누락시키지 않는다(#75 Codex 리뷰).
        guard source.schemaProblems().isEmpty else { throw ConfigurationError.notAnObject }
        // SwiftPM은 소스의 중복 `original` 중 **첫 항목**을 쓴다(`swift package config get-mirror`) — 순서대로
        // dedupe(first-wins)해 그 의미를 보존한다(뒤 항목이 앞을 덮어써 효과적 미러가 바뀌는 것 방지, #75 Codex 리뷰).
        var seen = Set<String>()
        let toImport = source.mappings.filter { mapping in
            // setMirror가 적용할 정규화(trim)와 **같은 키**로 first-wins dedupe한다 — "X"와 " X "가 별개 키로 남아
            // 뒤 항목이 앞을 덮어써 효과적 미러가 바뀌는 것을 막는다(#75 Codex 리뷰 R5). 형식 오류는 setMirror가 throw.
            let key = (try? MirrorsConfiguration.validateEndpoint(mapping.original)) ?? mapping.original
            return seen.insert(key).inserted
        }
        // 병합할 유효 매핑이 하나도 없으면 대상을 새로 만들지 않는다(빈 mirrors.json 생성 방지 — #75 Codex 리뷰 R2).
        // 단 빈 import여도 기존 대상이 SwiftPM-로드 불가면 거부한다(비-빈 import와 동일 불변식 — #75 Codex 리뷰 R4).
        guard !toImport.isEmpty else {
            _ = try loadValidTarget(path: path, io: io)
            return noOpPlan(path: path, io: io)
        }
        return try plan(path: path, now: now, io: io) { config in
            for mapping in toImport { try config.setMirror(original: mapping.original, mirror: mapping.mirror) }
        }
    }

    /// SwiftPM은 `Package.swift`를 **상향 탐색**해 패키지 루트를 찾고 그 루트의 `.swiftpm/configuration/mirrors.json`만
    /// 읽는다. mirror도 같은 루트에 쓰도록, `start`에서 위로 올라가며 `Package.swift`가 있는 첫 디렉터리를 반환한다.
    /// 못 찾으면 `start` 그대로(하위호환 — 명시 경로나 비-패키지 디렉터리를 존중). 하위 디렉터리에서 실행해도 루트의
    /// mirrors.json을 대상으로 삼아, SwiftPM이 무시하는 중첩 `.swiftpm`에 쓰는 것을 막는다(#75 Codex 리뷰).
    public static func resolveProjectRoot(from start: String, io: FileSafetyIO) -> String? {
        var dir = (start.hasSuffix("/") && start.count > 1) ? String(start.dropLast()) : start
        while true {
            // `.`은 cwd다 — 빈 문자열(cwd)로 취급해 candidate를 만든다. (dir 자체는 아래 종료 판정에 쓴다.)
            let lookupDir = (dir == ".") ? "" : dir
            let candidate = lookupDir.isEmpty ? "Package.swift" : lookupDir + "/Package.swift"
            // 정규 파일만 인정한다 — 디렉터리명 `Package.swift`를 패키지 루트로 오인하지 않도록(ProjectDetector와 동일 기준, R10).
            if io.isFile(candidate) { return lookupDir.isEmpty ? "." : lookupDir }
            // 조상으로 이동. `.`·``(cwd)·`..`·슬래시 없는 단일 컴포넌트는 문자열로 조상을 구할 수 없다 — Linux Foundation은
            // `deletingLastPathComponent(".")`에서 **trap(크래시)** 한다. cwd 확인은 위에서 끝났으니 종료한다(#75 Codex 리뷰 R9).
            if dir.isEmpty || dir == "." || dir == ".." { return nil }
            guard dir.contains("/") else { dir = ""; continue }   // 상대 단일 컴포넌트("Sources")의 조상 = cwd(빈 문자열)
            let parent = (dir as NSString).deletingLastPathComponent
            if parent == dir { return nil }                        // 절대 경로 루트("/") 도달 — Package.swift 못 찾음
            dir = parent
        }
    }

    /// 소스 `mirrors.json` 문자열에서 형식 불량으로 **병합되지 않는** 항목 수(original/mirror 문자열 누락). 파싱 불가면 0.
    /// CLI가 `mirror import` 시 "N건 건너뜀"을 경고하는 데 쓴다(``planImport``가 조용히 드롭하는 항목을 드러냄).
    public static func droppedEntryCount(inSource sourceJSON: String) -> Int {
        guard let source = try? MirrorsConfiguration.parse(Data(sourceJSON.utf8)) else { return 0 }
        return source.rawEntryCount - source.mappings.count
    }

    // MARK: - doctor (읽기 전용 점검)

    /// 파싱된 config의 SwiftPM/doctor 건강성 문제 목록(값 미노출 — 인덱스·사유만). 최상위 스키마·형식 불량 항목·엔드포인트
    /// 형식/자격증명/앞뒤 공백·중복 원격을 검사한다. **doctor(보고)와 add/import 대상·소스 검증(throw)이 같은 기준을 쓰도록
    /// 일원화** — add/import가 doctor는 unhealthy로 보는 파일에 '성공'을 보고하지 않는다(#75 Codex 리뷰 R5).
    static func contentIssues(_ config: MirrorsConfiguration) -> [String] {
        var issues: [String] = []
        for problem in config.schemaProblems() {
            switch problem {
            case .objectNotArray: issues.append("최상위 `object`가 배열이 아니거나 없습니다(SwiftPM이 거부).")
            case .versionMissing: issues.append("최상위 `version`(정수)이 없습니다(SwiftPM이 거부).")
            }
        }
        let malformed = config.rawEntryCount - config.mappings.count
        if malformed > 0 {
            issues.append("형식 불량 매핑 \(malformed)건: original/mirror 문자열이 누락돼 SwiftPM이 무시합니다.")
        }
        for (i, mapping) in config.mappings.enumerated() {
            checkEndpoint(mapping.original, kind: "원격", index: i, into: &issues)
            checkEndpoint(mapping.mirror, kind: "미러", index: i, into: &issues)
        }
        let originals = config.mappings.map(\.original)
        let dupeCount = originals.count - Set(originals).count
        if dupeCount > 0 { issues.append("중복 원격 매핑 \(dupeCount)건(같은 original이 여러 번).") }
        return issues
    }

    /// 저장된 엔드포인트 하나를 점검해 문제를 `issues`에 담는다(값은 노출하지 않음 — 인덱스·사유만). 형식 오류/자격증명은
    /// 물론, **앞뒤 공백**도 잡는다 — `validateEndpoint`는 trim 후 통과시키지만 SwiftPM은 저장된 문자열을 **그대로**
    /// 매칭하므로, 공백이 낀 값은 형식은 맞아도 미러가 실제로는 적용되지 않는다(false-green 방지, #75 Codex 리뷰 R4).
    private static func checkEndpoint(_ raw: String, kind: String, index: Int, into issues: inout [String]) {
        guard let validated = try? MirrorsConfiguration.validateEndpoint(raw) else {
            issues.append("매핑 #\(index + 1): \(kind) 엔드포인트 형식 오류(또는 자격증명 포함).")
            return
        }
        if validated != raw {
            issues.append("매핑 #\(index + 1): \(kind) 엔드포인트에 앞뒤 공백이 있어 SwiftPM이 매칭하지 못합니다.")
        }
    }

    /// mirrors.json 점검 결과(#75). **엔드포인트 값을 담지 않는다**(자격증명 누출 방지) — 매핑 인덱스와 사유만.
    public struct DoctorReport: Sendable, Equatable {
        public enum Status: String, Sendable, Equatable {
            case ok            // 정상(매핑 유효)
            case missing       // 파일 없음(설정 안 됨 — 오류 아님)
            case unreadable    // 존재하나 읽기 불가
            case invalidJSON   // 표준 JSON 객체 아님
            case hasIssues     // 파싱되나 매핑에 문제
        }
        public let status: Status
        public let mappingCount: Int
        public let issues: [String]
        /// 빌드·CI 게이트용: 건강(정상 또는 미설정)한가.
        public var isHealthy: Bool { status == .ok || status == .missing }
        public init(status: Status, mappingCount: Int, issues: [String]) {
            self.status = status; self.mappingCount = mappingCount; self.issues = issues
        }
    }

    /// mirrors.json을 **읽기 전용**으로 점검한다(디스크 미변경). SwiftPM이 실제로 거부하는 형태를 잡아 false-green을
    /// 막는다: 유효 UTF-8·JSON 객체·최상위 스키마(`object` 배열·`version`)·엔드포인트 형식/자격증명·형식 불량 항목·중복 원격.
    public static func doctor(path: String, io: FileSafetyIO) -> DoctorReport {
        guard let bytes = io.readBytesIfExists(path) else {
            if io.exists(path) { return DoctorReport(status: .unreadable, mappingCount: 0, issues: ["파일이 존재하나 읽을 수 없습니다."]) }
            return DoctorReport(status: .missing, mappingCount: 0, issues: [])
        }
        // 원본 바이트가 유효 UTF-8이 아니면 SwiftPM이 거부한다 — 손실 디코딩(U+FFFD 치환) 전에 바이트로 판별한다(#75 Codex 리뷰).
        guard let contents = String(bytes: bytes, encoding: .utf8) else {
            return DoctorReport(status: .invalidJSON, mappingCount: 0, issues: ["유효한 UTF-8 텍스트가 아닙니다(SwiftPM이 거부)."])
        }
        guard let config = try? MirrorsConfiguration.parse(Data(contents.utf8)) else {
            return DoctorReport(status: .invalidJSON, mappingCount: 0, issues: ["표준 JSON 객체가 아닙니다."])
        }
        let issues = contentIssues(config)
        return DoctorReport(status: issues.isEmpty ? .ok : .hasIssues, mappingCount: config.mappings.count, issues: issues)
    }
}
