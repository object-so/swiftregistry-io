import { renderToStaticMarkup } from "react-dom/server";
import { beforeEach, expect, it, vi } from "vitest";

const requests = vi.hoisted(() => vi.fn());
vi.mock("next/navigation", () => ({
  redirect: (path: string) => { throw Object.assign(new Error(path), { digest: "NEXT_REDIRECT" }); },
  notFound: () => { throw Object.assign(new Error("not-found"), { digest: "NEXT_HTTP_ERROR_FALLBACK;404" }); },
}));
vi.mock("@/lib/auth/session", () => ({
  getSessionUser: vi.fn(),
  authenticatedGet: async (path: string) => {
    requests(path);
    return new Response(path.endsWith("/billing") ? "{}" : path.endsWith("/invitations") ? "[]" : "{}", { status: path.endsWith("/billing") ? 503 : 200 });
  },
}));
vi.mock("@/lib/api/orgs", () => ({
  getMyOrgs: vi.fn(),
  getMembersForOrg: async (id: string) => { requests(`/api/orgs/${id}/members`); return []; },
  getTeamsForOrg: async (id: string) => { requests(`/api/orgs/${id}/teams`); return []; },
}));
vi.mock("@/lib/api/audit", () => ({
  AUDIT_PER_PAGE: 50,
  getAuditEventsForOrg: async (id: string) => { requests(`/api/orgs/${id}/audit`); return []; },
}));
vi.mock("@/components/AccountSettings", () => ({
  OrganizationSettings: ({ org }: { org: { id: string } }) => { requests(`/api/orgs/${org.id}/settings`); return null; },
}));
vi.mock("@/components/TeamInvitations", () => ({ TeamInvitations: () => null }));
vi.mock("@/components/TeamManager", () => ({ TeamManager: () => null }));
vi.mock("@/components/SSOSettings", () => ({ SSOSettings: () => null }));

import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import BillingPage from "./billing/page";
import TeamPage from "./team/page";
import AuditPage from "./audit/page";
import SettingsPage from "./settings/page";
import SSOPage from "./sso/page";

const alpha = { id: "00000000-0000-0000-0000-0000000000a1", name: "Alpha", slug: "alpha", role: "owner" as const };
const beta = { id: "00000000-0000-0000-0000-0000000000b1", name: "Beta", slug: "beta", role: "owner" as const };
const pages = [
  { name: "billing", page: BillingPage }, { name: "team", page: TeamPage },
  { name: "audit", page: AuditPage }, { name: "settings", page: SettingsPage }, { name: "sso", page: SSOPage },
];

beforeEach(() => {
  vi.clearAllMocks();
  vi.mocked(getSessionUser).mockResolvedValue({
    user: { id: "00000000-0000-0000-0000-000000000001", name: "Fixture", email: "fixture@example.invalid" }, memberships: [],
  });
});

it.each(pages)("P2-D-OWNER-PAGES $name uses the explicit organization", async ({ name, page }) => {
  vi.mocked(getMyOrgs).mockResolvedValue([alpha, beta]);
  const props = { params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve({ org: beta.id }) };
  renderToStaticMarkup(await page(props));
  expect(requests).toHaveBeenCalledWith(`/api/orgs/${beta.id}/${name === "team" ? "members" : name}`);
  expect(requests.mock.calls.flat().some(path => path.includes(alpha.id))).toBe(false);
});

it.each(pages)("P2-D-OWNER-PAGES $name never substitutes an owned organization for a selected member", async ({ page }) => {
  vi.mocked(getMyOrgs).mockResolvedValue([{ ...alpha, role: "member" }, beta]);
  const props = { params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve({ org: alpha.id }) };
  try { renderToStaticMarkup(await page(props)); }
  catch (error) { expect(error).toMatchObject({ digest: expect.stringMatching(/NEXT_REDIRECT|NEXT_HTTP_ERROR_FALLBACK/) }); }
  expect(requests).not.toHaveBeenCalled();
});
