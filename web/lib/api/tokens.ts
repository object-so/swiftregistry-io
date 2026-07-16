import { authenticatedGet } from "@/lib/auth/session";
import type { components } from "./management";

export type TokenMetadata = components["schemas"]["TokenMetadata"];

/// 조직의 토큰 목록(메타데이터만) — 서버 컴포넌트 전용(#222). getPackagesForOrgs와 동일하게 401(세션
/// 없음/만료)만 "표시할 게 없음"으로 흡수하고, 그 외 non-2xx는 throw(백엔드 장애를 빈 상태로 오인 방지).
export async function getTokensForOrg(orgId: string): Promise<TokenMetadata[]> {
  const response = await authenticatedGet(`/api/orgs/${orgId}/tokens`);
  if (!response || response.status === 401) return [];
  if (!response.ok) {
    throw new Error(`토큰 목록 조회 실패(GET /api/orgs/${orgId}/tokens → ${response.status})`);
  }
  return (await response.json()) as TokenMetadata[];
}
