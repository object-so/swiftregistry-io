import Foundation
import Testing
@testable import RegistryCore

struct TeamTests {
    @Test("team migration is appended to the canonical lifecycle")
    func migrationRegistered() {
        #expect(RegistryPersistence.migrations().contains { $0 is CreateTeams })
    }

    @Test("team names retain Unicode display text and reject malformed boundaries")
    func names() throws {
        let org = UUID()
        for name in ["Platform", "개발 팀", "開発", String(repeating: "a", count: 100)] {
            let team = try Team(organizationID: org, name: name)
            #expect(team.name == name)
            #expect(team.$organization.id == org)
        }
        for name in ["", " ", " Platform", "Platform ", "\tPlatform", "Team\nName", "Team\u{0085}Name", String(repeating: "a", count: 101)] {
            #expect(throws: TeamError.invalidName) { try Team(organizationID: org, name: name) }
        }
    }

    @Test("team membership points to the organization membership rather than a global user")
    func membership() {
        let org = UUID(), team = UUID(), member = UUID()
        let relation = TeamMembership(organizationID: org, teamID: team, membershipID: member)
        #expect(relation.$organization.id == org)
        #expect(relation.$team.id == team)
        #expect(relation.$membership.id == member)
    }
}
