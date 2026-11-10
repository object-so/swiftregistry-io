import { notFound, redirect } from "next/navigation";
import type { OrgMembership } from "@/lib/api/orgs";

export type OrganizationQuery = string | string[] | undefined;

// URL selection never grants membership or falls back to a different tenant.
export function selectedOrganization(orgs: OrgMembership[], query: OrganizationQuery): OrgMembership | null {
  if (query === undefined) return null;
  if (typeof query !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(query)) notFound();
  const org = orgs.find(candidate => candidate.id.toLowerCase() === query.toLowerCase());
  if (!org) notFound();
  return org;
}

export function organizationForPage(orgs: OrgMembership[], query: OrganizationQuery, locale: string, path: string): OrgMembership | null {
  const org = selectedOrganization(orgs, query);
  if (!org && orgs.length === 1) redirect(`/${locale}/${path}?org=${orgs[0].id}`);
  if (!org && orgs.length > 1) redirect(`/${locale}/dashboard`);
  return org;
}

export function ownerOrganizationForPage(orgs: OrgMembership[], query: OrganizationQuery, locale: string, path: string): OrgMembership | null {
  const org = organizationForPage(orgs, query, locale, path);
  if (org && org.role !== "owner") notFound();
  return org;
}
