import { renderToStaticMarkup } from "react-dom/server";
import { beforeEach, expect, it, vi } from "vitest";

vi.mock("next/navigation", () => ({
  redirect: (path: string) => { throw Object.assign(new Error(path), { digest: "NEXT_REDIRECT" }); },
  notFound: () => { throw Object.assign(new Error("not-found"), { digest: "NEXT_HTTP_ERROR_FALLBACK;404" }); },
}));
vi.mock("@/lib/auth/session", () => ({
  getSessionUser: vi.fn(async () => ({ user: { id: "fixture-user", name: "Fixture", email: "fixture@example.invalid" }, memberships: [] })),
  authenticatedGet: vi.fn(),
}));
vi.mock("@/lib/api/orgs", () => ({ getMyOrgs: vi.fn(), getPackagesForOrgs: vi.fn(), getScopesForOrgs: vi.fn() }));
vi.mock("@/components/AccountRecovery", () => ({ RecoveryLink: () => null }));

import { getMyOrgs, getPackagesForOrgs, getScopesForOrgs } from "@/lib/api/orgs";
import { authenticatedGet } from "@/lib/auth/session";
import DashboardPage from "./dashboard/page";
import ScopesPage from "./scopes/page";
import MirrorsPage from "./dashboard/mirrors/page";

const alpha = { id: "00000000-0000-0000-0000-0000000000a1", name: "Alpha", slug: "alpha", role: "owner" as const };
const beta = { id: "00000000-0000-0000-0000-0000000000b1", name: "Beta", slug: "beta", role: "member" as const };
const params = () => Promise.resolve({ locale: "en" });

beforeEach(() => {
  vi.clearAllMocks();
  vi.mocked(getMyOrgs).mockResolvedValue([alpha, beta]);
  vi.mocked(getPackagesForOrgs).mockResolvedValue([]);
  vi.mocked(getScopesForOrgs).mockResolvedValue([]);
  vi.mocked(authenticatedGet).mockResolvedValue(null);
});

it("P2-D-OVERVIEW dashboard loads packages only for the URL organization", async () => {
  const props = { params: params(), searchParams: Promise.resolve({ org: beta.id }) };
  await DashboardPage(props);
  expect(getPackagesForOrgs).toHaveBeenCalledExactlyOnceWith([beta], "en");
});

it("P2-D-OVERVIEW scopes and counts are bound to the same selected organization", async () => {
  const props = { params: params(), searchParams: Promise.resolve({ org: beta.id }) };
  await ScopesPage(props);
  expect(getScopesForOrgs).toHaveBeenCalledExactlyOnceWith([beta], "en");
  expect(getPackagesForOrgs).toHaveBeenCalledExactlyOnceWith([beta], "en");
});

it("P2-D-OVERVIEW mirrors fetch profiles only for the validated URL organization", async () => {
  const props = { params: params(), searchParams: Promise.resolve({ org: beta.id }) };
  vi.mocked(authenticatedGet).mockResolvedValueOnce(Response.json([]));
  const html = renderToStaticMarkup(await MirrorsPage(props));
  expect(getMyOrgs).toHaveBeenCalledTimes(1);
  expect(authenticatedGet).toHaveBeenCalledExactlyOnceWith(`/api/orgs/${beta.id}/mirrors`);
  expect(html).toContain(beta.name);
});

it("P2-D-OVERVIEW multiple memberships without a selection do not aggregate private data", async () => {
  const props = { params: params(), searchParams: Promise.resolve({}) };
  const html = renderToStaticMarkup(await DashboardPage(props));
  expect(getPackagesForOrgs).not.toHaveBeenCalled();
  expect(html).toContain(`/en/dashboard?org=${alpha.id}`);
  expect(html).toContain(`/en/dashboard?org=${beta.id}`);
});

it("P2-D-OVERVIEW zero memberships keeps creation available without data queries", async () => {
  vi.mocked(getMyOrgs).mockResolvedValue([]);
  const props = { params: params(), searchParams: Promise.resolve({}) };
  const html = renderToStaticMarkup(await DashboardPage(props));
  expect(html).toContain('/en/dashboard/new');
  expect(getPackagesForOrgs).not.toHaveBeenCalled();
});

it("P2-D-OVERVIEW one membership canonicalizes its explicit URL before loading data", async () => {
  vi.mocked(getMyOrgs).mockResolvedValue([alpha]);
  const props = { params: params(), searchParams: Promise.resolve({}) };
  await expect(DashboardPage(props)).rejects.toMatchObject({ message: `/en/dashboard?org=${alpha.id}`, digest: "NEXT_REDIRECT" });
  expect(getPackagesForOrgs).not.toHaveBeenCalled();
});

for (const query of ["00000000-0000-0000-0000-0000000000ff", [alpha.id, beta.id]]) {
  it.each([{ name: "dashboard", page: DashboardPage }, { name: "scopes", page: ScopesPage }, { name: "mirrors", page: MirrorsPage }])(
    `P2-D-OVERVIEW $name rejects an unavailable or repeated organization (${JSON.stringify(query)})`, async ({ page }) => {
      const props = { params: params(), searchParams: Promise.resolve({ org: query }) };
      await expect(page(props)).rejects.toMatchObject({ digest: "NEXT_HTTP_ERROR_FALLBACK;404" });
      expect(getPackagesForOrgs).not.toHaveBeenCalled();
      expect(getScopesForOrgs).not.toHaveBeenCalled();
    },
  );
}
