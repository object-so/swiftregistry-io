import { redirect } from "next/navigation";
import { authenticatedGet } from "@/lib/auth/session";
import type { components } from "./management";

export type TokenMetadata = components["schemas"]["TokenMetadata"];

export async function getTokensForOrg(orgId: string, locale: string): Promise<TokenMetadata[]> {
  const response = await authenticatedGet(`/api/orgs/${orgId}/tokens`);
  if (!response || response.status === 401) redirect(`/${locale}/login`);
  if (!response.ok) {
    throw new Error(`토큰 목록 조회 실패(GET /api/orgs/${orgId}/tokens → ${response.status})`);
  }
  return (await response.json()) as TokenMetadata[];
}
