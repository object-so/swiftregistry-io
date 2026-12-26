import type { components } from "./management";
import { safeSegment } from "./public-release";
import { notFound, redirect } from "next/navigation";
import { authenticatedGet } from "@/lib/auth/session";
import type { OrgMembership } from "./orgs";
import type { ManagedPackage, PackageDetail } from "./dashboard-signing";
import type { AnalyticsData, SecurityData, Webhook, NotificationSetting } from "./observation";
import type { ObservationScreen } from "@/components/ObservationDashboard";

// The caller resolves membership from the current session, never from a posted org ID.
// Do not serialize the whole response: mutations can return one-time credentials.
async function read<T>(locale: string, org: OrgMembership, suffix: string, select: (value: T) => T, denyPage = false) {
  const response = await authenticatedGet(`/api/orgs/${encodeURIComponent(org.id)}/${suffix}`);
  if (!response || response.status === 401) redirect(`/${locale}/login`);
  if (denyPage && (response.status === 403 || response.status === 404)) notFound();
  if (!response.ok) return null;
  try { return select(await response.json()); }
  catch { return null; }
}

export function initialPackages(locale: string, org: OrgMembership) {
  return read<ManagedPackage[]>(locale, org, "packages", rows =>
    rows.map(({ id, scope, name, visibility, versionCount, latestVersion, signed }) =>
      ({ id, scope, name, visibility, versionCount, latestVersion, signed })));
}

export function initialPackage(locale: string, org: OrgMembership, scope: string, name: string) {
  if (![scope, name].every(safeSegment)) return null;
  return read<PackageDetail>(locale, org, `packages/${encodeURIComponent(scope)}/${encodeURIComponent(name)}`,
    ({ scope, name, visibility, versions }) => ({ scope, name, visibility,
      versions: versions.map(({ version, signed, isYanked }) => ({ version, signed, isYanked })) }));
}

export function initialObservation(locale: string, org: OrgMembership, screen: ObservationScreen) {
  if ((screen === "webhooks" || screen === "security") && org.role !== "owner") return null;
  switch (screen) {
    case "analytics":
      return read<AnalyticsData>(locale, org, "analytics?days=30", data => ({
        days: data.days.map(({ date, downloads, bytes }) => ({ date, downloads, bytes })),
        top: data.top.map(({ scope, name, version, downloads, bytes }) => ({ scope, name, version, downloads, bytes })),
      }));
    case "notifications":
      return read<NotificationSetting[]>(locale, org, screen, rows => rows.map(({ event, email }) => ({ event, email })));
    case "webhooks":
      return read<Webhook[]>(locale, org, screen, rows => rows.map(({ id, url, events, enabled, failureCount }) =>
        ({ id, url, events, enabled, failureCount })));
    case "security":
      return read<SecurityData>(locale, org, screen, data => ({
        activeSessions: data.activeSessions, releaseCount: data.releaseCount,
        unsignedReleaseCount: data.unsignedReleaseCount, unsignedReleaseRatio: data.unsignedReleaseRatio,
        audit: data.audit.map(({ id, action, subject, createdAt }) => ({ id, action, subject, createdAt })),
        tokens: data.tokens.map(({ id, name, scopes, expiresAt }) => ({ id, name, scopes, expiresAt })),
        scans: data.scans.map(({ releaseID, status, fetchedAt }) => ({ releaseID, status, fetchedAt })),
        vulnerabilities: data.vulnerabilities.map(({ releaseID, package: pkg, version, osvID, summary, severity, fetchedAt }) =>
          ({ releaseID, package: pkg, version, osvID, summary, severity, fetchedAt })),
      }));
  }
}

type Schema = components["schemas"];
export type Grants = { subjects: Schema["PackageGrantSubject"][]; grants: Schema["PackageGrant"][] };

export async function initialGrants(locale: string, org: OrgMembership, scope: string, name: string): Promise<Grants | null | undefined> {
  if (org.role !== "owner" && org.role !== "admin") return undefined;
  if (![scope, name].every(safeSegment)) return null;
  const [subjects, grants] = await Promise.all([
    read<Grants["subjects"]>(locale, org, "package-grant-subjects", rows =>
      rows.map(({ subjectType, subjectID, name, role, disabled }) => ({ subjectType, subjectID, name, role, disabled })), true),
    read<Grants["grants"]>(locale, org, `packages/${encodeURIComponent(scope)}/${encodeURIComponent(name)}/grants`, rows =>
      rows.map(({ id, subjectType, subjectID, permission }) => ({ id, subjectType, subjectID, permission })), true),
  ]);
  return subjects && grants ? { subjects, grants } : null;
}

export async function tokenChoices(locale: string, org: OrgMembership) {
  if (org.role !== "owner") notFound();
  const [packages, accounts] = await Promise.all([
    read<Pick<Schema["OrgPackage"], "id" | "scope" | "name">[]>(locale, org, "packages", rows =>
      rows.map(({ id, scope, name }) => {
        if (!id || typeof id !== "string" || typeof scope !== "string" || typeof name !== "string") throw Error("Invalid package");
        return { id, scope, name };
      }), true),
    read<Schema["ManagedServiceAccount"][]>(locale, org, "service-accounts", rows =>
      rows.map(({ id, name, disabled }) => {
        if (typeof id !== "string" || typeof name !== "string" || typeof disabled !== "boolean") throw Error("Invalid account");
        return { id, name, disabled };
      }), true),
  ]);
  return { packages, accounts };
}

export type IntegrationPreview = {
  item: Schema["JFrogIntegration"];
  config: Pick<Schema["JFrogConfig"], "registries"> | null;
  sync: Schema["JFrogSyncResult"]["state"] | null;
};

export async function initialIntegrations(locale: string, org: OrgMembership): Promise<IntegrationPreview[] | null> {
  const list = await read<Schema["JFrogIntegration"][]>(locale, org, "integrations/jfrog", rows =>
    rows.map(({ id, organizationID, name, baseURL, repositoryKey, storeType, authReference }) => {
      if (organizationID !== org.id || !safeSegment(id)) throw Error("Invalid integration identity");
      return { id, organizationID, name, baseURL, repositoryKey, storeType,
        authReference: { kind: authReference.kind, identifier: authReference.identifier } };
    }));
  if (!list) return null;
  // Bound concurrent internal requests. No external connection probe or token read on render.
  const previews: IntegrationPreview[] = [];
  for (const item of list) {
    const prefix = "integrations/jfrog/" + encodeURIComponent(item.id);
    const [config, sync] = await Promise.all([
      read<Pick<Schema["JFrogConfig"], "registries">>(locale, org, prefix + "/config", ({ registries }) => ({ registries }), true),
      read<Schema["JFrogSyncResult"]>(locale, org, prefix + "/sync", ({ state }) => ({ state }), true),
    ]);
    previews.push({ item, config, sync: sync?.state ?? null });
  }
  return previews;
}
