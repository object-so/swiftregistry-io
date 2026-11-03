/// 인가 판정(순수, 부수효과 없음 — RegistryAPI 미들웨어가 재사용). 핵심 규칙: **read-only 토큰은 publish할 수
/// 없다.** 최종 인가는 두 조건을 **모두** 충족해야 한다: (1) 토큰의 scope가 요구 동작을 부여하고(계층·레거시
/// 포함), (2) 행위자의 조직 역할이 그 동작을 허용한다. 둘의 교집합이라, 넓은 역할이라도 좁은 토큰으로는 좁은
/// 동작만, 넓은 토큰이라도 좁은 역할로는 좁은 동작만 가능하다.
///
/// 정규 동작(`required`)은 Phase 4 세분 스코프(`package:*`/`org:*`)로 표현하고, 레거시 `read/write/admin`
/// 토큰은 여기서 그에 매핑한다(전환기 호환).
public enum Permission {
    /// 토큰 scope 하나가 부여하는 **정규 스코프 집합**(계층·레거시 매핑 포함).
    static func granted(by scope: TokenScope) -> Set<TokenScope> {
        switch scope {
        // 레거시 admin은 mirror:admin을 포함하지 않는다. 미러 관리는 토큰 발급 때 이름으로 골라야 한다.
        case .admin:          return [.packageAdmin, .packagePublish, .packageRead, .orgAdmin, .orgRead]
        case .write:          return [.packagePublish, .packageRead]
        case .read:           return [.packageRead, .orgRead]
        case .packageAdmin:   return [.packageAdmin, .packagePublish, .packageRead]
        case .packagePublish: return [.packagePublish, .packageRead]
        case .packageRead:    return [.packageRead]
        case .orgAdmin:       return [.orgAdmin, .orgRead]
        case .orgRead:        return [.orgRead]
        case .mirrorAdmin:    return [.mirrorAdmin]
        }
    }

    /// 토큰의 scope 목록이 요구 동작을 부여하는가(어느 scope든 `required`를 포함하면 true).
    public static func tokenGrants(_ scopes: [TokenScope], _ required: TokenScope) -> Bool {
        scopes.contains { granted(by: $0).contains(required) }
    }

    /// 조직 역할이 허용하는 **정규 동작 집합**. owner/admin은 전체, member는 read/publish(+org:read)만.
    static func actions(for role: MembershipRole) -> Set<TokenScope> {
        switch role {
        case .owner, .admin:
            return [.packageAdmin, .packagePublish, .packageRead, .orgAdmin, .orgRead, .mirrorAdmin]
        case .member:
            return [.packagePublish, .packageRead, .orgRead]
        }
    }

    /// 조직 역할이 요구 동작을 허용하는가.
    public static func roleGrants(_ role: MembershipRole, _ required: TokenScope) -> Bool {
        actions(for: role).contains(required)
    }

    /// 최종 인가: 토큰 scope **그리고** 역할이 모두 `required`를 허용해야 한다(교집합).
    /// `required`는 정규 동작(`package:*`/`org:*`)으로 전달한다(레거시 값은 토큰 쪽에서만 매핑).
    public static func authorize(scopes: [TokenScope], role: MembershipRole, required: TokenScope) -> Bool {
        tokenGrants(scopes, required) && roleGrants(role, required)
    }

    /// public 패키지의 read는 무인증(anonymous)으로 허용하고, private는 인증 + `package:read` + 멤버십을
    /// 요구한다(시각화는 모델만 — 실제 read 강제는 패키지 visibility 도입과 함께 #50이 수행).
    public static func allowsAnonymousRead(isPublic: Bool) -> Bool { isPublic }
}
