import ArgumentParser
import Foundation
import RegistryCore
import RegistryAPI
import Vapor

struct AdminCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "admin", abstract: "서버 로컬 관리자 도구(운영 DB 접근 권한 필요).",
        subcommands: [AdminResetPassword.self, AdminCreateOwner.self, AdminOperator.self, AdminCollectDownloadDeliveries.self, AdminDownloadBillingCutover.self])
}

struct AdminOperator: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "operator", abstract: "고객 계정과 분리된 운영자 최초 등록·사건 복구.",
        subcommands: [AdminOperatorBootstrap.self, AdminOperatorRecover.self, AdminOperatorStatus.self])
}

struct OperatorEnrollmentArguments: ParsableArguments {
    @ArgumentParser.Option(help: "감사 및 재발급에 사용할 요청 UUID.", transform: parseOperatorUUID) var requestID: UUID
    @ArgumentParser.Option(help: "대상 운영자 이메일.") var email: String
    @ArgumentParser.Option(help: "초기화 또는 복구 사건 식별자.") var incidentID: String
    @ArgumentParser.Option(help: "실행 사유. 자격 증명을 넣지 마세요.") var reason: String
    @ArgumentParser.Option(help: "로컬 실행 권한 근거. 인증된 사람 승인으로 기록하지 않습니다.") var authority: String
    @ArgumentParser.Option(help: "새 0600 등록 링크 파일. 부모 디렉터리는 실행자만 접근할 수 있어야 합니다.") var outputFile: String
    @ArgumentParser.Option(help: "실행 대상 관리자 콘솔 origin. ADMIN_ORIGIN과 일치해야 합니다.") var expectedOrigin: String
    @ArgumentParser.Flag(help: "같은 요청의 미완료 등록권을 명시적으로 폐기·재발급합니다.") var reissue = false
    @ArgumentParser.Flag(help: "계획 확인 후 실제 DB와 새 출력 파일을 변경합니다.") var execute = false
    @OptionGroup var env: EnvironmentOptions

    func run(targetID: UUID?) async throws {
        _ = try OperatorAccount(email: email, name: "Operator")
        guard execute else {
            print("Plan only. No database or output-file changes. Add --execute to issue a 30-minute one-use enrollment.")
            return
        }
        try await withApplication(environment: env.environment) { app in
            try await configure(app, servingHTTP: false)
            try await administratorOperatorEnrollment(app, requestID: requestID, email: email,
                targetID: targetID, incidentID: incidentID, reason: reason, authority: authority,
                reissue: reissue, outputFile: outputFile, expectedOrigin: expectedOrigin)
            print("Enrollment issued to a new private file. No operator session was created. Request: \(requestID)")
        }
    }
}

struct AdminOperatorBootstrap: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "bootstrap", abstract: "최초 운영자 등록. 초기화 이후 재개방하지 않습니다.")
    @OptionGroup var input: OperatorEnrollmentArguments
    func run() async throws { try await input.run(targetID: nil) }
}

struct AdminOperatorRecover: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "recover", abstract: "활성 superadmin의 사건별 일회용 UV 패스키 복구. 정지 해제 불가.")
    @ArgumentParser.Option(help: "기존 활성 superadmin UUID.", transform: parseOperatorUUID) var operatorID: UUID
    @OptionGroup var input: OperatorEnrollmentArguments
    func run() async throws { try await input.run(targetID: operatorID) }
}

struct AdminOperatorStatus: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "status", abstract: "등록 요청 상태만 조회합니다. 등록권 원문은 반환하지 않습니다.")
    @ArgumentParser.Option(help: "기존 요청 UUID.", transform: parseOperatorUUID) var requestID: UUID
    @OptionGroup var env: EnvironmentOptions
    func run() async throws {
        try await withApplication(environment: env.environment) { app in
            try await configure(app, servingHTTP: false)
            print(try await administratorOperatorEnrollmentStatus(app, requestID: requestID))
        }
    }
}

struct AdminResetPassword: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "reset-password", abstract: "메일 없이 1회용 비밀번호 재설정 링크를 표준출력에 출력한다.")
    @ArgumentParser.Option(help: "기존 계정 이메일.") var email: String
    @OptionGroup var env: EnvironmentOptions

    func run() async throws {
        guard let origin = Environment.get("APP_ORIGIN"), !origin.isEmpty else {
            throw ValidationError("APP_ORIGIN이 필요합니다.")
        }
        try await withApplication(environment: env.environment) { app in
            try await configure(app, servingHTTP: false)
            let link = try await administratorPasswordReset(app, email: email, appOrigin: origin)
            // Bearer capability: stdout only, never the application logger.
            print(link.absoluteString)
        }
    }
}

struct AdminCreateOwner: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "create-owner", abstract: "가입이 닫힌 환경에 이메일 인증된 조직 owner를 멱등 생성한다.")
    @ArgumentParser.Option(help: "계정 이메일.") var email: String
    @ArgumentParser.Option(help: "조직 표시 이름.") var orgName: String
    @ArgumentParser.Option(help: "조직 slug.") var orgSlug: String
    @OptionGroup var env: EnvironmentOptions

    func run() async throws {
        try await withApplication(environment: env.environment) { app in
            try await configure(app, servingHTTP: false)
            let created = try await AdminOwnerCreation.run(
                email: email, organizationName: orgName, organizationSlug: orgSlug, on: app.db)
            print(created ? "Owner account created." : "Owner account already existing.")
        }
    }
}

private func parseOperatorUUID(_ value: String) throws -> UUID {
    guard let id = UUID(uuidString: value) else { throw ValidationError("유효한 UUID가 필요합니다.") }
    return id
}
