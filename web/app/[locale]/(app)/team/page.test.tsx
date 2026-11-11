import { renderToStaticMarkup } from "react-dom/server";
import { beforeEach, expect, it, vi } from "vitest";

const rendered = vi.hoisted(() => vi.fn());
vi.mock("next/navigation", () => ({
  redirect: (path: string) => { throw Object.assign(new Error(path), { digest: "NEXT_REDIRECT" }); },
  notFound: () => { throw Object.assign(new Error("not-found"), { digest: "NEXT_HTTP_ERROR_FALLBACK;404" }); },
}));
vi.mock("@/lib/auth/session", () => ({ getSessionUser: vi.fn(), authenticatedGet: vi.fn() }));
vi.mock("@/lib/api/orgs", () => ({ getMyOrgs: vi.fn(), getMembersForOrg: vi.fn(), getTeamsForOrg: vi.fn() }));
vi.mock("@/components/TeamManager", () => ({ TeamManager: (props: unknown) => { rendered(props); return null; } }));
vi.mock("@/components/TeamInvitations", () => ({ TeamInvitations: () => null }));

import { getMyOrgs, getMembersForOrg, getTeamsForOrg } from "@/lib/api/orgs";
import { authenticatedGet, getSessionUser } from "@/lib/auth/session";
import TeamPage from "./page";

const alpha = { id: "00000000-0000-0000-0000-0000000000a1", name: "Alpha", slug: "alpha", role: "owner" as const };
const beta = { id: "00000000-0000-0000-0000-0000000000b1", name: "Beta", slug: "beta", role: "owner" as const };
const params = (locale = "en") => Promise.resolve({ locale });
beforeEach(() => {
  vi.clearAllMocks();
  vi.mocked(getSessionUser).mockResolvedValue({ user: { id: "fixture-user", email: "fixture@example.invalid", name: "Fixture" }, memberships: [] });
  vi.mocked(getMyOrgs).mockResolvedValue([alpha, beta]);
  vi.mocked(getMembersForOrg).mockResolvedValue([]);
  vi.mocked(getTeamsForOrg).mockResolvedValue([{ id: "beta-team", name: "Beta SDK" }]);
  vi.mocked(authenticatedGet).mockImplementation(async () => new Response("[]"));
});

it("passes only the selected organization to Team management and retains section jump links", async () => {
  const html = renderToStaticMarkup(await TeamPage({ params: params(), searchParams: Promise.resolve({ org: beta.id }) }));
  expect(getTeamsForOrg).toHaveBeenCalledExactlyOnceWith(beta.id, "en");
  expect(getMembersForOrg).toHaveBeenCalledExactlyOnceWith(beta.id, "en");
  expect(authenticatedGet).toHaveBeenCalledExactlyOnceWith(`/api/orgs/${beta.id}/invitations`);
  expect(rendered).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({ orgID: beta.id, initial: [{ id: "beta-team", name: "Beta SDK" }], headingID: "organization-teams" }));
  expect(html).toContain('href="#organization-members"');
  expect(html).toContain('href="#organization-teams"');
});

it.each(["member", "admin"] as const)("rejects a selected %s without falling back to another owned organization", async role => {
  vi.mocked(getMyOrgs).mockResolvedValue([{ ...alpha, role }, beta]);
  await expect(TeamPage({ params: params(), searchParams: Promise.resolve({ org: alpha.id }) })).rejects.toMatchObject({ digest: "NEXT_HTTP_ERROR_FALLBACK;404" });
  expect(getTeamsForOrg).not.toHaveBeenCalled();
  expect(getMembersForOrg).not.toHaveBeenCalled();
  expect(rendered).not.toHaveBeenCalled();
});

it("does not query or render Team data for an account without organizations", async () => {
  vi.mocked(getMyOrgs).mockResolvedValue([]);
  renderToStaticMarkup(await TeamPage({ params: params(), searchParams: Promise.resolve({}) }));
  expect(getTeamsForOrg).not.toHaveBeenCalled();
  expect(authenticatedGet).not.toHaveBeenCalled();
  expect(rendered).not.toHaveBeenCalled();
});

it.each(["ko", "en", "ja"])("redirects an expired invitation read to the same %s login without rendering Team data", async locale => {
  vi.mocked(authenticatedGet).mockImplementation(async () => new Response("{}", { status: 401 }));
  await expect(TeamPage({ params: params(locale), searchParams: Promise.resolve({ org: beta.id }) })).rejects.toThrow(`/${locale}/login`);
  expect(rendered).not.toHaveBeenCalled();
});
