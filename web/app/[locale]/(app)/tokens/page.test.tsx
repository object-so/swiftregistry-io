import { authenticatedGet } from "@/lib/auth/session";
import { beforeEach, expect, it, vi } from "vitest";

vi.mock("@/lib/auth/session", () => ({ getSessionUser: vi.fn(), authenticatedGet: vi.fn(async () => Response.json([])) }));
vi.mock("@/lib/api/orgs", () => ({ getMyOrgs: vi.fn() }));
vi.mock("@/lib/api/tokens", () => ({ getTokensForOrg: vi.fn() }));
vi.mock("@/components/TokenManager", () => ({ TokenManager: () => null }));
vi.mock("next/navigation", () => ({
  redirect: (path: string) => { throw Object.assign(new Error(`redirect:${path}`), { digest: "NEXT_REDIRECT" }); },
  notFound: () => { throw Object.assign(new Error("not-found"), { digest: "NEXT_HTTP_ERROR_FALLBACK;404" }); },
}));

import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs, type OrgMembership } from "@/lib/api/orgs";
import { getTokensForOrg } from "@/lib/api/tokens";
import TokensPage from "./page";

const alpha = { id: "00000000-0000-0000-0000-0000000000a1", name: "Alpha", slug: "alpha", role: "owner" as const };
const beta = { id: "00000000-0000-0000-0000-0000000000b1", name: "Beta", slug: "beta", role: "owner" as const };

function memberships(orgs: OrgMembership[]) {
  vi.mocked(getMyOrgs).mockResolvedValue(orgs);
  vi.mocked(getSessionUser).mockResolvedValue({
    user: { id: "00000000-0000-0000-0000-000000000001", name: "Fixture", email: "fixture@example.invalid" },
    memberships: orgs.map(org => ({ organizationID: org.id, name: org.name, slug: org.slug, role: org.role })),
  });
}

beforeEach(() => { vi.clearAllMocks(); vi.mocked(getTokensForOrg).mockResolvedValue([]); });

it("P2-D-URL-OWNER: loads the explicit URL organization instead of the first owner", async () => {
  memberships([alpha, beta]);
  const props = { params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve({ org: beta.id }) };
  await TokensPage(props);
  expect(getTokensForOrg).toHaveBeenCalledExactlyOnceWith(beta.id, "en");
  expect(vi.mocked(authenticatedGet).mock.calls).toEqual([
    [`/api/orgs/${beta.id}/packages`], [`/api/orgs/${beta.id}/service-accounts`],
  ]);
});

it("P2-D-URL-MEMBER: never substitutes another owner organization for the selected member organization", async () => {
  memberships([{ ...alpha, role: "member" }, beta]);
  const props = { params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve({ org: alpha.id }) };
  try { await TokensPage(props); }
  catch (error) { expect(error).toMatchObject({ digest: expect.stringMatching(/NEXT_REDIRECT|NEXT_HTTP_ERROR_FALLBACK/) }); }
  expect(getTokensForOrg).not.toHaveBeenCalled();
  expect(authenticatedGet).not.toHaveBeenCalled();
});
