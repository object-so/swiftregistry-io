import Vapor
import RegistryCore

extension Request {
    /// (#183 Part1) read가 **은닉된 private** 때문에 `.packageNotFound`로 404가 됐을 때, **인증된 요청**이면
    /// `package.read.denied`를 **소유 organization에 귀속**해 감사한다(와이어 404는 그대로 — anti-enumeration 유지).
    /// list/metadata/source-archive/manifest 등 read 경로가 공유한다(SwiftPM은 resolve 시 매니페스트도 fetch).
    ///
    /// - **오직 `.packageNotFound`**만 후보다: 인가 predicate가 **패키지 단위**로 은닉하므로 private 미인가는
    ///   부재와 같은 `.packageNotFound`가 된다. `.versionNotFound`/`.artifactNotFound`는 요청자가 이미 그 패키지를
    ///   볼 수 있다는 뜻이라 deny가 아니다.
    /// - **익명 요청(`actor == nil`)은 감사하지 않는다** — 공개 스캔/프로브의 노이즈·볼륨을 남기지 않기 위함.
    /// - `packageOwner` 프로브로 **인가를 무시하고 존재+소유 org**를 확인한다: 존재하면 존재하나 미인가(deny→감사),
    ///   부재면 실제 없음(감사 안 함). 감사는 소유 org에 귀속돼 그 org의 감사 피드(`GET /api/orgs/:id/audit`)에 노출된다.
    ///   프로브는 **인증된 404에서만** 돌아 비용이 제한된다. 필수 감사 저장 실패는 일반 500으로 전달한다.
    func auditDeniedReadIfHidden(error: RegistryReadError, scope: String, name: String, version: String?) async throws {
        guard error == .packageNotFound, let actor = readIdentity?.actor else { return }
        let resolvedOwner: PackageOwner?
        do { resolvedOwner = try await packageQuery.packageOwner(scope: scope, name: name) }
        catch { throw RegistryAbort(.internalServerError(instance: url.path)) }
        guard let owner = resolvedOwner else { return }
        guard let actorLabel = actor.label, !actorLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !owner.organizationSlug.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RegistryAbort(.internalServerError(instance: url.path))
        }
        let subject = version.map { "\(scope).\(name)@\($0)" } ?? "\(scope).\(name)"
        guard let audit = auditLog as? any RequiredAuditLogging else {
            throw RegistryAbort(.internalServerError(instance: url.path))
        }
        do {
            try await audit.persist(AuditRecord(
                action: "package.read.denied", subject: subject,
                organizationID: owner.organizationID, organizationLabel: owner.organizationSlug,
                actorUserID: actor.userID, actorLabel: actorLabel,
                ip: AuthGuard.clientIP(self), outcome: .denied))
        } catch {
            throw RegistryAbort(.internalServerError(instance: url.path))
        }
    }
}
