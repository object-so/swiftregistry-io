import { authenticatedGet } from "@/lib/auth/session";
import type { components } from "./management";

export type AuditEvent = components["schemas"]["AuditEvent"];

/// 조직 감사 로그(owner 전용, #232) — getTokensForOrg와 동일 패턴. 최신 50건만(서버 기본 perPage).
export async function getAuditEventsForOrg(orgId: string): Promise<AuditEvent[]> {
  const response = await authenticatedGet(`/api/orgs/${orgId}/audit`);
  if (!response || response.status === 401) return [];
  if (!response.ok) {
    throw new Error(`감사 로그 조회 실패(GET /api/orgs/${orgId}/audit → ${response.status})`);
  }
  return (await response.json()) as AuditEvent[];
}
