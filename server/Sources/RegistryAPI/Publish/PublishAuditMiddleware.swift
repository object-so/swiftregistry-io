import Foundation
import Vapor
import RegistryCore

/// 발행(PUT publish) **시도의 실패 결과를 감사**하는 미들웨어. ``AuthGuard`` **바깥**에 둬 인증 실패(401)까지
/// 관찰한다. 성공 발행과 최종 정책 경고는 스토어가 같은 트랜잭션에서 원자적으로 감사한다.
/// 4xx(401/403/409/검증 4xx)만 감사한다 — 5xx 내부 오류는 보안 이벤트가 아니라 별도 로깅 대상이다.
/// 의도된4xx 완료 전에 필수 감사를 저장한다. 저장 실패는 일반500으로 전달하고 토큰/시크릿은 기록하지 않는다.
///
/// 범위 주: 본 미들웨어는 라우트 그룹의 ``ContentNegotiationMiddleware`` **안쪽**에 위치하므로 Accept 협상 실패
/// (400/406/415)는 감사하지 않는다 — 이는 **인증 도달 이전의 프로토콜 오류**라 토큰 검사 자체가 일어나지 않으며,
/// 5xx를 제외하는 것과 같은 이유로 보안 이벤트가 아니다(익명 프로브가 감사를 오염시키는 것도 방지). 보안 관련
/// 실패(401 인증·403 scope·409 중복·검증 4xx)는 모두 협상 이후 단계라 빠짐없이 감사된다.
struct PublishSignatureAuditKey: StorageKey { typealias Value = String }

struct PublishSigningPolicyAuditKey: StorageKey {
    struct Value: Sendable {
        let reason: SigningPolicyReason
        let signerFingerprint: String?
        var detail: String { "reason=\(reason.rawValue)" + (signerFingerprint.map { ";signer=\($0)" } ?? "") }
    }
}

struct PublishAuditMiddleware: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        do {
            return try await next.respond(to: request)
        } catch {
            try await Self.recordFailure(request, error)
            throw error
        }
    }

    static func recordFailure(_ request: Request, _ error: any Error) async throws {
        let status = Self.status(of: error)
        // 클라이언트 오류(401 포함 4xx)만 감사 — 5xx는 보안 이벤트가 아님.
        guard (400..<500).contains(status) else { return }
        guard let auditLog = request.auditLog as? any RequiredAuditLogging else {
            throw RegistryAbort(.internalServerError(instance: request.url.path))
        }

        // AuthGuard 통과 후면 신원이 있다(403/409/검증 4xx). 401은 신원 없음 → anonymous.
        let identity = request.publishIdentity
        if let identity {
            let actorBlank = identity.actorLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
            let orgBlank = identity.organizationLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
            guard ((identity.userID == nil && identity.tokenID == nil) || !actorBlank),
                  identity.organizationID == nil || !orgBlank else {
                throw RegistryAbort(.internalServerError(instance: request.url.path))
            }
        }
        // 401/403은 '거부', 그 외 4xx(409 중복·검증 실패)는 '반려'로 구분한다.
        let action = (status == 401 || status == 403) ? "package.publish.denied" : "package.publish.rejected"
        let record = AuditRecord(
            action: action,
            subject: Self.subject(request),
            detail: "http=\(status)" + (request.storage[PublishSignatureAuditKey.self].map { ";" + $0 } ?? ""),
            organizationID: identity?.organizationID,
            organizationLabel: identity?.organizationLabel,
            actorUserID: identity?.userID,
            // actorLabel은 발급 시 검증된 토큰 이름(시크릿 아님). 미인증이면 anonymous.
            actorLabel: identity?.actorLabel ?? "anonymous",
            ip: AuthGuard.clientIP(request), outcome: (status == 401 || status == 403) ? .denied : .failure)
        do {
            try await auditLog.persist(record)
            if status == 403, let rejection = request.storage[PublishSigningPolicyAuditKey.self] {
                try await Self.recordPolicy(request, action: "publish.signing_policy.rejected", value: rejection,
                                            outcome: .denied, auditLog: auditLog)
            }
        } catch {
            request.logger.error("필수 발행 거부 감사 저장 실패")
            throw RegistryAbort(.internalServerError(instance: request.url.path))
        }
    }

    /// 저장 트랜잭션 밖에서 기록하므로 정책 거부의 되돌림에도 감사가 남는다.
    private static func recordPolicy(_ request: Request, action: String, value: PublishSigningPolicyAuditKey.Value,
                                     outcome: AuditOutcome, auditLog: any RequiredAuditLogging) async throws {
        let identity = request.publishIdentity
        try await auditLog.persist(AuditRecord(action: action, subject: canonicalSubject(request), detail: value.detail,
            organizationID: identity?.organizationID, organizationLabel: identity?.organizationLabel,
            actorUserID: identity?.userID, actorLabel: identity?.actorLabel ?? "anonymous", ip: AuthGuard.clientIP(request), outcome: outcome))
    }

    /// 정책 감사는 좌표 검증을 통과한 발행에만 남으므로, 저장소의 `package.publish` 감사와 같은 정규형으로 적는다
    /// (대소문자 변형이 주체를 가르지 않게). 해석할 수 없으면 경로 값 그대로다.
    static func canonicalSubject(_ request: Request) -> String {
        guard let scope = try? Scope(request.parameters.get("scope") ?? ""),
              let name = try? PackageName(request.parameters.get("name") ?? ""),
              let version = try? SemanticVersion(request.parameters.get("version") ?? "") else { return subject(request) }
        return "\(scope.value)/\(name.value)@\(version.precedenceDescription)"
    }

    /// 던져진 오류에서 HTTP 상태를 추출한다(RegistryAbort/AbortError, 그 외는 500).
    static func status(of error: any Error) -> Int {
        if let abort = error as? RegistryAbort { return abort.problem.status }
        if let abort = error as? any AbortError { return Int(abort.status.code) }
        return 500
    }

    /// 감사 subject: 경로의 `{scope}/{name}@{version}`(파싱 가능하면), 아니면 raw 경로.
    static func subject(_ request: Request) -> String {
        if let scope = request.parameters.get("scope"),
           let name = request.parameters.get("name"),
           let version = request.parameters.get("version") {
            return "\(scope)/\(name)@\(version)"
        }
        return request.url.path
    }
}
