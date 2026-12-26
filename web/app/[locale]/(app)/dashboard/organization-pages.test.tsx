import { renderToStaticMarkup } from "react-dom/server";
import { beforeEach, expect, it, vi } from "vitest";

const read = vi.hoisted(() => vi.fn(async (_path: string) => Response.json([])));
const rendered = vi.hoisted(() => vi.fn());
vi.mock("next/navigation", () => ({
  redirect: (path: string) => { throw Object.assign(new Error(path), { digest: "NEXT_REDIRECT" }); },
  notFound: () => { throw Object.assign(new Error("not-found"), { digest: "NEXT_HTTP_ERROR_FALLBACK;404" }); },
}));
vi.mock("@/lib/auth/session", () => ({ authenticatedGet: read, getSessionUser: vi.fn(async () => ({ user: { id: "fixture-user" }, memberships: [] })) }));
vi.mock("@/lib/api/orgs", () => ({ getMyOrgs: vi.fn() }));
vi.mock("@/components/ObservationDashboard", () => ({ ObservationDashboard: (props: unknown) => { rendered(props); return null; } }));
vi.mock("@/components/PackagesManager", () => ({ PackagesManager: (props: unknown) => { rendered(props); return null; } }));
vi.mock("@/components/SigningManager", () => ({ SigningManager: (props: unknown) => { rendered(props); return null; } }));
vi.mock("@/components/CertificateDetail", () => ({ CertificateDetail: (props: unknown) => { rendered(props); return null; } }));
vi.mock("@/components/JFrogManager", () => ({ JFrogManager: (props: unknown) => { rendered(props); return null; } }));

import { getMyOrgs } from "@/lib/api/orgs";
import AnalyticsPage from "./analytics/page";
import NotificationsPage from "./notifications/page";
import SecurityPage from "./security/page";
import WebhooksPage from "./webhooks/page";
import PackagesPage from "./packages/page";
import PackagePage from "./packages/[scope]/[name]/page";
import SigningPage from "./signing/page";
import CertificatesPage from "./signing/certificates/page";
import TrustRootsPage from "./signing/trust-roots/page";
import CertificatePage from "./signing/certificates/[id]/page";
import JFrogPage from "./integrations/jfrog/page";

const alpha = { id: "00000000-0000-0000-0000-0000000000a1", name: "Alpha", slug: "alpha", role: "owner" as const };
const beta = { id: "00000000-0000-0000-0000-0000000000b1", name: "Beta", slug: "beta", role: "owner" as const };
const pages = [
  { name: "analytics", page: AnalyticsPage }, { name: "notifications", page: NotificationsPage },
  { name: "security", page: SecurityPage }, { name: "webhooks", page: WebhooksPage },
  { name: "packages", page: PackagesPage }, { name: "package detail", page: PackagePage },
  { name: "signing", page: SigningPage }, { name: "certificates", page: CertificatesPage },
  { name: "trust roots", page: TrustRootsPage }, { name: "certificate detail", page: CertificatePage }, { name: "jfrog", page: JFrogPage },
];
const params = () => Promise.resolve({ locale: "en", scope: "fixture-scope", name: "kit", id: "00000000-0000-0000-0000-0000000000c1" });

beforeEach(() => { vi.clearAllMocks(); vi.mocked(getMyOrgs).mockResolvedValue([alpha, beta]); });

it.each(pages)("P2-D-SCOPED $name passes only the selected organization to its workspace", async ({ name, page }) => {
  renderToStaticMarkup(await page({ params: params(), searchParams: Promise.resolve({ org: beta.id }) }));
  const selection = name === "certificate detail" ? { orgID: beta.id } : name === "jfrog" ? {} : { initialOrg: beta.id };
  expect(read).toHaveBeenCalled();
  for (const [path] of read.mock.calls) expect(path.startsWith(`/api/orgs/${beta.id}/`)).toBe(true);
  expect(rendered).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({ orgs: [beta], ...selection }));
});

for (const query of ["00000000-0000-0000-0000-0000000000ff", [alpha.id, beta.id]]) {
  it.each(pages)(`P2-D-SCOPED $name rejects an unavailable or repeated URL organization (${JSON.stringify(query)})`, async ({ page }) => {
    try { renderToStaticMarkup(await page({ params: params(), searchParams: Promise.resolve({ org: query }) })); }
    catch (error) { expect(error).toMatchObject({ digest: expect.stringMatching(/NEXT_REDIRECT|NEXT_HTTP_ERROR_FALLBACK/) }); }
    expect(rendered).not.toHaveBeenCalled();
    expect(read).not.toHaveBeenCalled();
  });
}

it.each(pages.filter(({ name }) => ["security", "webhooks"].includes(name)))("P2-D-SCOPED $name denies the selected member without substituting an owner", async ({ page }) => {
  vi.mocked(getMyOrgs).mockResolvedValue([{ ...alpha, role: "member" }, beta]);
  try { renderToStaticMarkup(await page({ params: params(), searchParams: Promise.resolve({ org: alpha.id }) })); }
  catch (error) { expect(error).toMatchObject({ digest: expect.stringMatching(/NEXT_REDIRECT|NEXT_HTTP_ERROR_FALLBACK/) }); }
  expect(rendered).not.toHaveBeenCalled();
  expect(read).not.toHaveBeenCalled();
});

it("links to organization creation without mounting certificate detail", async () => {
  vi.mocked(getMyOrgs).mockResolvedValue([]);
  const html = renderToStaticMarkup(await CertificatePage({ params: params(), searchParams: Promise.resolve({}) }));
  expect(rendered).not.toHaveBeenCalled();
  expect(read).not.toHaveBeenCalled();
  expect(html).toContain('href="/en/dashboard/new"');
});
