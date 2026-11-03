import Testing
@testable import RegistryCore

/// ``Permission`` 인가 판정. 핵심 규칙(#45): **read 스코프로 publish는 거부, publish 스코프는 허용** —
/// 그리고 최종 인가는 토큰 스코프 ∩ 역할 권한이라 둘 중 하나라도 막으면 거부한다.
@Suite("Permission 인가")
struct PermissionTests {
    // MARK: 핵심 규칙 — read는 publish 불가, publish는 가능

    @Test("read 스코프 토큰은 publish할 수 없다")
    func readScopeCannotPublish() {
        #expect(Permission.tokenGrants([.packageRead], .packagePublish) == false)
        #expect(Permission.tokenGrants([.read], .packagePublish) == false)
        // 역할이 owner라도 토큰이 read뿐이면 publish 거부(교집합).
        #expect(Permission.authorize(scopes: [.packageRead], role: .owner, required: .packagePublish) == false)
        #expect(Permission.authorize(scopes: [.read], role: .owner, required: .packagePublish) == false)
    }

    @Test("publish 스코프 토큰은 publish할 수 있다(read도 함의)")
    func publishScopeCanPublishAndRead() {
        #expect(Permission.tokenGrants([.packagePublish], .packagePublish))
        #expect(Permission.tokenGrants([.packagePublish], .packageRead))   // publish ⊃ read
        #expect(Permission.authorize(scopes: [.packagePublish], role: .member, required: .packagePublish))
    }

    // MARK: 토큰 스코프 계층

    @Test("admin/packageAdmin 스코프는 하위 동작을 모두 함의한다")
    func adminScopeImpliesLower() {
        for required in [TokenScope.packageAdmin, .packagePublish, .packageRead, .orgAdmin, .orgRead] {
            #expect(Permission.tokenGrants([.admin], required))
        }
        for required in [TokenScope.packageAdmin, .packagePublish, .packageRead] {
            #expect(Permission.tokenGrants([.packageAdmin], required))
        }
        // packageAdmin은 org 동작을 함의하지 않는다(스코프 경계).
        #expect(Permission.tokenGrants([.packageAdmin], .orgRead) == false)
        #expect(Permission.tokenGrants([.packageAdmin], .orgAdmin) == false)
    }

    @Test("orgAdmin은 org:read만 함의하고 패키지 동작은 함의하지 않는다")
    func orgAdminScopeBoundary() {
        #expect(Permission.tokenGrants([.orgAdmin], .orgAdmin))
        #expect(Permission.tokenGrants([.orgAdmin], .orgRead))
        #expect(Permission.tokenGrants([.orgAdmin], .packageRead) == false)
        #expect(Permission.tokenGrants([.orgAdmin], .packagePublish) == false)
    }

    @Test("좁은 스코프(packageRead/orgRead)는 자기 자신만 함의한다")
    func narrowScopesGrantOnlySelf() {
        #expect(Permission.tokenGrants([.packageRead], .packageRead))
        #expect(Permission.tokenGrants([.packageRead], .orgRead) == false)
        #expect(Permission.tokenGrants([.orgRead], .orgRead))
        #expect(Permission.tokenGrants([.orgRead], .packageRead) == false)
    }

    @Test("여러 스코프는 합집합으로 평가한다")
    func multipleScopesUnion() {
        let scopes: [TokenScope] = [.packageRead, .orgRead]
        #expect(Permission.tokenGrants(scopes, .packageRead))
        #expect(Permission.tokenGrants(scopes, .orgRead))
        #expect(Permission.tokenGrants(scopes, .packagePublish) == false)
        #expect(Permission.tokenGrants([], .packageRead) == false)   // 빈 스코프는 아무 것도 부여하지 않음
    }

    // MARK: 레거시 스코프 매핑(전환기 호환)

    @Test("레거시 스코프는 세분 동작으로 매핑된다")
    func legacyScopeBridge() {
        // legacy write → package:publish(+read), 단 org/admin 동작은 불가.
        #expect(Permission.tokenGrants([.write], .packagePublish))
        #expect(Permission.tokenGrants([.write], .packageRead))
        #expect(Permission.tokenGrants([.write], .packageAdmin) == false)
        #expect(Permission.tokenGrants([.write], .orgRead) == false)
        // legacy read → package:read + org:read.
        #expect(Permission.tokenGrants([.read], .packageRead))
        #expect(Permission.tokenGrants([.read], .orgRead))
        #expect(Permission.tokenGrants([.read], .packagePublish) == false)
        // legacy admin → 전부.
        #expect(Permission.tokenGrants([.admin], .orgAdmin))
        #expect(Permission.tokenGrants([.admin], .packageAdmin))
    }

    // MARK: 역할 매트릭스

    @Test("owner·admin 역할은 모든 동작을 허용한다")
    func ownerAdminRoleAllowsAll() {
        for role in [MembershipRole.owner, .admin] {
            for required in TokenScope.allCases where required.rawValue.contains(":") {
                #expect(Permission.roleGrants(role, required))
            }
        }
    }

    @Test("member 역할은 publish·read만 허용하고 admin 동작은 거부한다")
    func memberRoleLimited() {
        #expect(Permission.roleGrants(.member, .packagePublish))
        #expect(Permission.roleGrants(.member, .packageRead))
        #expect(Permission.roleGrants(.member, .orgRead))
        #expect(Permission.roleGrants(.member, .packageAdmin) == false)
        #expect(Permission.roleGrants(.member, .orgAdmin) == false)
    }

    // MARK: 교집합(토큰 ∩ 역할)

    @Test("authorize는 토큰과 역할 모두 허용할 때만 통과한다")
    func authorizeIsIntersection() {
        // 넓은 토큰 + 좁은 역할 → 역할이 막음.
        #expect(Permission.authorize(scopes: [.admin], role: .member, required: .packageAdmin) == false)
        // 좁은 토큰 + 넓은 역할 → 토큰이 막음.
        #expect(Permission.authorize(scopes: [.packageRead], role: .owner, required: .packagePublish) == false)
        // 둘 다 허용 → 통과.
        #expect(Permission.authorize(scopes: [.packagePublish], role: .member, required: .packagePublish))
        #expect(Permission.authorize(scopes: [.admin], role: .owner, required: .orgAdmin))
        // member가 admin 토큰을 들어도 admin 동작은 역할에서 막힌다.
        #expect(Permission.authorize(scopes: [.admin], role: .member, required: .orgAdmin) == false)
    }

    // MARK: 익명 read 모델(강제는 #50)

    @Test("public 패키지는 익명 read를 허용하고 private는 허용하지 않는다")
    func anonymousReadModel() {
        #expect(Permission.allowsAnonymousRead(isPublic: true))
        #expect(Permission.allowsAnonymousRead(isPublic: false) == false)
    }

    @Test("레거시 admin 토큰은 mirror:admin을 부여하지 않는다")
    func legacyAdminDoesNotWidenToMirrorAdmin() {
        #expect(Permission.tokenGrants([.admin], .mirrorAdmin) == false)
        #expect(Permission.tokenGrants([.mirrorAdmin], .mirrorAdmin))
    }
}
