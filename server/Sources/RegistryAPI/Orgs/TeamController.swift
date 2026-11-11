import Fluent
import Foundation
import RegistryCore
import Vapor

extension TeamSummary: Content {}
extension TeamMemberSummary: Content {}

struct TeamController: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let teams = routes.grouped(SessionGuard()).grouped("api", "orgs", ":id", "teams")
        teams.get(use: list)
        teams.post(use: create)
        teams.patch(":teamId", use: rename)
        teams.delete(":teamId", use: delete)
        teams.get(":teamId", "members", use: members)
        teams.post(":teamId", "members", use: addMember)
        teams.delete(":teamId", "members", ":membershipId", use: removeMember)
    }

    private struct TeamInput: Content { let name: String }
    private struct MemberInput: Content { let userID: UUID }

    func list(_ req: Request) async throws -> [TeamSummary] {
        let actor = try OrgController.actor(req), org = try OrgController.uuidParam(req, "id")
        do { return try await store(req).listTeams(org: org, caller: actor.userID) }
        catch { throw problem(error, req) }
    }

    func create(_ req: Request) async throws -> Response {
        let body = try decode(TeamInput.self, req)
        let actor = try OrgController.actor(req), org = try OrgController.uuidParam(req, "id")
        do {
            let team = try await store(req).createTeam(org: org, caller: actor.userID, name: body.name)
            let response = Response(status: .created)
            try response.content.encode(team)
            return response
        } catch { throw problem(error, req) }
    }

    func rename(_ req: Request) async throws -> TeamSummary {
        let body = try decode(TeamInput.self, req)
        let actor = try OrgController.actor(req), org = try OrgController.uuidParam(req, "id")
        let team = try OrgController.uuidParam(req, "teamId")
        do { return try await store(req).renameTeam(org: org, caller: actor.userID, teamID: team, name: body.name) }
        catch { throw problem(error, req) }
    }

    func delete(_ req: Request) async throws -> HTTPStatus {
        let actor = try OrgController.actor(req), org = try OrgController.uuidParam(req, "id")
        let team = try OrgController.uuidParam(req, "teamId")
        do { try await store(req).deleteTeam(org: org, caller: actor.userID, teamID: team) }
        catch { throw problem(error, req) }
        return .noContent
    }

    func members(_ req: Request) async throws -> [TeamMemberSummary] {
        let actor = try OrgController.actor(req), org = try OrgController.uuidParam(req, "id")
        let team = try OrgController.uuidParam(req, "teamId")
        do { return try await store(req).listTeamMembers(org: org, caller: actor.userID, teamID: team) }
        catch { throw problem(error, req) }
    }

    func addMember(_ req: Request) async throws -> HTTPStatus {
        let body = try decode(MemberInput.self, req)
        let actor = try OrgController.actor(req), org = try OrgController.uuidParam(req, "id")
        let team = try OrgController.uuidParam(req, "teamId")
        do { try await store(req).addTeamMember(org: org, caller: actor.userID, teamID: team, userID: body.userID) }
        catch { throw problem(error, req) }
        return .noContent
    }

    func removeMember(_ req: Request) async throws -> HTTPStatus {
        let actor = try OrgController.actor(req), org = try OrgController.uuidParam(req, "id")
        let team = try OrgController.uuidParam(req, "teamId"), member = try OrgController.uuidParam(req, "membershipId")
        do { try await store(req).removeTeamMember(org: org, caller: actor.userID, teamID: team, membershipID: member) }
        catch { throw problem(error, req) }
        return .noContent
    }

    private func store(_ req: Request) -> FluentOrgStore {
        FluentOrgStore(database: req.db, clientIP: AuthGuard.clientIP(req))
    }

    private func decode<T: Content>(_ type: T.Type, _ req: Request) throws -> T {
        try AuthController.requireJSON(req)
        do { return try req.content.decode(type) }
        catch { throw RegistryAbort(.badRequest(detail: "요청 본문을 디코드할 수 없습니다.", instance: req.url.path)) }
    }

    private func problem(_ error: any Error, _ req: Request) -> any Error {
        switch error {
        case let error as OrgStoreError: return RegistryAbort(OrgController.problem(for: error, instance: req.url.path))
        case TeamError.invalidName:
            return RegistryAbort(.unprocessableEntity(detail: "팀 이름은 앞뒤 공백과 제어문자 없이 1~100자여야 합니다.", instance: req.url.path))
        case TeamStoreError.nameTaken:
            return RegistryAbort(.conflict(detail: "같은 조직에 이미 사용 중인 팀 이름입니다.", instance: req.url.path))
        default: return error
        }
    }
}
