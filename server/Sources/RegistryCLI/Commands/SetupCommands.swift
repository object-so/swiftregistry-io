import ArgumentParser
import Foundation
import RegistryCore

/// `setup`·`setup package`·`setup xcode`가 공유하는 옵션(#59/#60). base URL은 필수, scope는 반복 가능,
/// `--dry-run`은 미적용 미리보기.
struct SetupOptions: ParsableArguments {
    @ArgumentParser.Option(name: [.customLong("path")], help: "대상 프로젝트 경로(기본: 현재 디렉터리).")
    var path: String = FileManager.default.currentDirectoryPath

    @ArgumentParser.Option(name: [.customLong("url"), .customShort("u")], help: "레지스트리 base URL(절대 https).")
    var url: String

    @ArgumentParser.Option(name: [.customLong("scope")],
                           help: "이 scope를 레지스트리에 매핑한다(반복 가능). 생략하면 기본 레지스트리로 설정.")
    var scopes: [String] = []

    @ArgumentParser.Flag(name: [.customLong("dry-run")], help: "변경을 적용하지 않고 계획만 출력한다.")
    var dryRun: Bool = false
}

/// `swiftregistry setup` — 프로젝트 종류를 탐지해 적절히 분기한다(SwiftPM·Xcode 자동). 명시적으로 `setup package`·
/// `setup xcode`(하위 명령)로도 구성할 수 있다.
struct Setup: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "setup",
        abstract: "프로젝트 종류를 탐지해 레지스트리를 구성한다(SwiftPM·Xcode 자동 분기).",
        subcommands: [SetupPackage.self, SetupXcode.self]
    )

    @OptionGroup var options: SetupOptions

    func run() throws {
        let io = FileManagerFileSafetyIO()
        let detection = try ProjectDetector.detect(at: options.path, fileSystem: FileManagerProjectFileSystem())
        switch detection.kind {
        case .swiftPackage:
            let plan = try RegistrySetup.planPackage(root: detection.root, registryURL: options.url,
                                                     scopes: options.scopes, now: Date(), io: io)
            try SetupRunner.apply(plan, options: options, kindLabel: "SwiftPM 패키지", io: io)
        case .xcodeWorkspace, .xcodeProjectOnly:
            let plan = try RegistrySetup.planXcode(artifactPath: detection.primaryPath ?? options.path,
                                                   kind: detection.kind, registryURL: options.url,
                                                   scopes: options.scopes, now: Date(), io: io)
            try SetupRunner.apply(plan, options: options, kindLabel: "Xcode 프로젝트",
                                  extraNotes: RegistrySetup.xcodeNotes(kind: detection.kind), io: io)
        case .unknown:
            FileHandle.standardError.write(Data(
                "SwiftPM(Package.swift)·Xcode 프로젝트를 찾지 못했습니다: '\(options.path)'.\n".utf8))
            throw ExitCode.failure
        }
    }
}

/// `swiftregistry setup package` — SwiftPM 패키지(Package.swift)에 레지스트리를 구성한다.
struct SetupPackage: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "package",
        abstract: "SwiftPM 패키지(Package.swift)에 레지스트리를 구성한다(registries.json)."
    )

    @OptionGroup var options: SetupOptions

    func run() throws {
        let io = FileManagerFileSafetyIO()
        let detection = try ProjectDetector.detect(at: options.path, fileSystem: FileManagerProjectFileSystem())
        guard detection.kind == .swiftPackage else {
            FileHandle.standardError.write(Data(
                "SwiftPM 패키지가 아닙니다(Package.swift 없음): '\(options.path)'.\n".utf8))
            throw ExitCode.failure
        }
        let plan = try RegistrySetup.planPackage(root: detection.root, registryURL: options.url,
                                                 scopes: options.scopes, now: Date(), io: io)
        try SetupRunner.apply(plan, options: options, kindLabel: "SwiftPM 패키지", io: io)
    }
}

/// `swiftregistry setup xcode` — Xcode workspace(`*.xcworkspace`)·xcodeproj-only(`*.xcodeproj`)에 레지스트리를 구성한다.
/// 설정 파일은 **Xcode가 읽는 위치**(`<…>.xcworkspace/xcshareddata/swiftpm/configuration/…`)에 둔다. Package.swift가
/// 함께 있는 mixed root에서도 Xcode 산출물을 찾아 구성한다(``ProjectDetector/findXcodeArtifact(at:fileSystem:)``).
struct SetupXcode: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "xcode",
        abstract: "Xcode workspace(*.xcworkspace)·xcodeproj-only(*.xcodeproj)에 레지스트리를 구성한다."
    )

    @OptionGroup var options: SetupOptions

    func run() throws {
        let io = FileManagerFileSafetyIO()
        guard let detection = ProjectDetector.findXcodeArtifact(at: options.path,
                                                                fileSystem: FileManagerProjectFileSystem()),
              let artifactPath = detection.primaryPath else {
            FileHandle.standardError.write(Data(
                "Xcode 프로젝트(*.xcworkspace·*.xcodeproj)를 찾지 못했습니다: '\(options.path)'.\n".utf8))
            throw ExitCode.failure
        }
        let plan = try RegistrySetup.planXcode(artifactPath: artifactPath, kind: detection.kind,
                                               registryURL: options.url, scopes: options.scopes, now: Date(), io: io)
        try SetupRunner.apply(plan, options: options, kindLabel: "Xcode 프로젝트",
                              extraNotes: RegistrySetup.xcodeNotes(kind: detection.kind), io: io)
    }
}

/// setup 계열의 공통 출력·적용: dry-run이면 요약·diff만 출력, 아니면 안전장치(#58)를 경유해 적용한다.
enum SetupRunner {
    static func apply(_ plan: RegistrySetup.Plan, options: SetupOptions, kindLabel: String,
                      extraNotes: [String] = [], io: FileSafetyIO) throws {
        print(options.dryRun ? "[dry-run] 적용하지 않고 계획만 출력합니다." : "\(kindLabel)에 레지스트리를 구성합니다.")
        for line in plan.summary { print("  - \(line)") }
        for note in extraNotes { print("  - \(note)") }
        if !plan.registries.diff.isEmpty {
            print("  변경 미리보기(registries.json):")
            for diffLine in plan.registries.diff.split(separator: "\n", omittingEmptySubsequences: false) {
                print("    \(diffLine)")
            }
        }

        if options.dryRun {
            print("[dry-run] 디스크를 변경하지 않았습니다.")
            return
        }
        try FileSafety.apply(plan.registries, io: io)
        print("완료: \(plan.registries.path)")
    }
}
