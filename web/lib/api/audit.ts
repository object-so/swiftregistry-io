import { redirect } from "next/navigation";
import { authenticatedGet } from "@/lib/auth/session";
import type { components } from "./management";

export type AuditEvent = components["schemas"]["AuditEvent"];

export const AUDIT_PER_PAGE = 50;

/// 조직 감사 로그(owner 전용, #232) — getTokensForOrg와 동일 패턴. 서버는 page/perPage를
/// 지원하므로(`OrgController.listAudit`) 50건을 넘는 조직도 이전 이벤트를 조회할 수 있게
/// 명시적으로 전달한다(Codex #288 지적 — 파라미터 없이 호출하면 항상 최신 첫 페이지에 갇힘).
export async function getAuditEventsForOrg(
  orgId: string,
  locale: string,
  page = 1,
): Promise<AuditEvent[]> {
  const response = await authenticatedGet(
    `/api/orgs/${orgId}/audit?page=${page}&perPage=${AUDIT_PER_PAGE}`,
  );
  if (!response || response.status === 401) redirect(`/${locale}/login`);
  if (!response.ok) {
    throw new Error(`감사 로그 조회 실패(GET /api/orgs/${orgId}/audit → ${response.status})`);
  }
  return (await response.json()) as AuditEvent[];
}
