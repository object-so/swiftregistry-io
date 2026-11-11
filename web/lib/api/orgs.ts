import { redirect } from "next/navigation";
import { cache } from "react";
import { authenticatedGet } from "@/lib/auth/session";
import type { components } from "./management";

export type OrgMembership = components["schemas"]["OrgMembership"];
export type OrgPackage = components["schemas"]["OrgPackage"];
export type Scope = components["schemas"]["Scope"];
export type MemberListing = components["schemas"]["MemberListing"];
export type Team = components["schemas"]["Team"];

/// scope 자체는 조직 소속 자원이지 서버가 개별 visibility/example을 붙여주지 않는다(#232 스코핑
/// 확인) — 화면에서 "어느 조직 소속인지" 보여주려면 이렇게 조직 컨텍스트를 붙여 반환해야 한다.
export interface OrgScope extends Scope {
  organizationID: string;
  organizationName: string;
}

// 렌더 도중 세션이 만료되면 정상적인 빈 조직 목록과 구분한다.
export const getMyOrgs = cache(async (locale: string): Promise<OrgMembership[]> => {
  const response = await authenticatedGet("/api/orgs");
  if (!response || response.status === 401) redirect(`/${locale}/login`);
  if (!response.ok) {
    throw new Error(`조직 목록 조회 실패(GET /api/orgs → ${response.status})`);
  }
  return (await response.json()) as OrgMembership[];
});

// 조직별 조회를 합치되 인증 실패와 서버 오류를 빈 목록으로 숨기지 않는다.
export async function getPackagesForOrgs(orgs: OrgMembership[], locale: string): Promise<OrgPackage[]> {
  const lists = await Promise.all(
    orgs.map(async (org): Promise<OrgPackage[]> => {
      const response = await authenticatedGet(`/api/orgs/${org.id}/packages`);
      if (!response || response.status === 401) redirect(`/${locale}/login`);
      if (!response.ok) {
        throw new Error(`조직 패키지 조회 실패(GET /api/orgs/${org.id}/packages → ${response.status})`);
      }
      return (await response.json()) as OrgPackage[];
    }),
  );
  return lists.flat();
}

export async function getScopesForOrgs(orgs: OrgMembership[], locale: string): Promise<OrgScope[]> {
  const lists = await Promise.all(
    orgs.map(async (org): Promise<OrgScope[]> => {
      const response = await authenticatedGet(`/api/orgs/${org.id}/scopes`);
      if (!response || response.status === 401) redirect(`/${locale}/login`);
      if (!response.ok) {
        throw new Error(`조직 scope 조회 실패(GET /api/orgs/${org.id}/scopes → ${response.status})`);
      }
      const scopes = (await response.json()) as Scope[];
      return scopes.map((s) => ({
        ...s,
        organizationID: org.id,
        organizationName: org.name,
      }));
    }),
  );
  return lists.flat();
}

export async function getMembersForOrg(orgId: string, locale: string): Promise<MemberListing[]> {
  const response = await authenticatedGet(`/api/orgs/${orgId}/members`);
  if (!response || response.status === 401) redirect(`/${locale}/login`);
  if (!response.ok) {
    throw new Error(`멤버 목록 조회 실패(GET /api/orgs/${orgId}/members → ${response.status})`);
  }
  return (await response.json()) as MemberListing[];
}

export async function getTeamsForOrg(orgId: string, locale: string): Promise<Team[]> {
  const response = await authenticatedGet(`/api/orgs/${orgId}/teams`);
  if (!response || response.status === 401) redirect(`/${locale}/login`);
  if (!response.ok) throw new Error(`팀 목록 조회 실패(GET /api/orgs/${orgId}/teams → ${response.status})`);
  return (await response.json()) as Team[];
}
