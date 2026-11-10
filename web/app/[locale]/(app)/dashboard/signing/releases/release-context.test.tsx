// @vitest-environment node
import { renderToStaticMarkup } from "react-dom/server";
import { beforeEach, expect, it, vi } from "vitest";
const rendered = vi.hoisted(() => vi.fn());
vi.mock("next/navigation", () => ({ redirect: (path: string) => { throw Object.assign(new Error(path), { digest: "NEXT_REDIRECT" }); }, notFound: () => { throw Object.assign(new Error("not-found"), { digest: "NEXT_HTTP_ERROR_FALLBACK;404" }); } }));
vi.mock("@/lib/auth/session", () => ({ getSessionUser: vi.fn() }));
vi.mock("@/lib/api/orgs", () => ({ getMyOrgs: vi.fn() }));
vi.mock("@/components/ReleaseSignature", () => ({ ReleaseSignature: (props: unknown) => { rendered(props); return null; } }));
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import Page from "./[org]/[scope]/[name]/page";
const alpha = { id: "00000000-0000-0000-0000-0000000000a1", name: "Alpha", slug: "alpha", role: "owner" as const };
const beta = { ...alpha, id: "00000000-0000-0000-0000-0000000000b1", name: "Beta" };
const params = (org = alpha.id) => Promise.resolve({ locale: "en", org, scope: "alpha", name: "kit" });
beforeEach(() => { vi.clearAllMocks(); vi.mocked(getSessionUser).mockResolvedValue({ user: { id: "fixture", name: "Fixture", email: "fixture@example.invalid" }, memberships: [] }); vi.mocked(getMyOrgs).mockResolvedValue([alpha, beta]); });
it("P2-D-RELEASE binds the release workspace to the matching page organization", async () => {
  renderToStaticMarkup(await Page({ params: params(beta.id), searchParams: Promise.resolve({ org: beta.id, version: "1.0.0" }) }));
  expect(rendered).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({ org: beta.id, version: "1.0.0" }));
});
it("P2-D-RELEASE rejects an organization path outside current memberships", async () => {
  await expect(Page({ params: params("00000000-0000-0000-0000-0000000000ff"), searchParams: Promise.resolve({ version: "1.0.0" }) })).rejects.toMatchObject({ digest: "NEXT_HTTP_ERROR_FALLBACK;404" });
  expect(rendered).not.toHaveBeenCalled();
});
it("P2-D-RELEASE rejects conflicting path and query organizations", async () => {
  await expect(Page({ params: params(), searchParams: Promise.resolve({ org: beta.id, version: "1.0.0" }) })).rejects.toMatchObject({ digest: "NEXT_HTTP_ERROR_FALLBACK;404" });
});
it("P2-D-RELEASE rejects repeated version parameters", async () => {
  await expect(Page({ params: params(), searchParams: Promise.resolve({ org: alpha.id, version: ["1.0.0", "2.0.0"] }) })).rejects.toMatchObject({ digest: "NEXT_HTTP_ERROR_FALLBACK;404" });
});
it("P2-D-RELEASE canonicalizes legacy links while retaining their release coordinates", async () => {
  await expect(Page({ params: params(), searchParams: Promise.resolve({ version: "1.0.0" }) })).rejects.toThrow(`/en/dashboard/signing/releases/${alpha.id}/alpha/kit?org=${alpha.id}&version=1.0.0`);
});
it("P2-D-RELEASE checks login before organization lookup", async () => {
  vi.mocked(getSessionUser).mockResolvedValue(null);
  await expect(Page({ params: params(), searchParams: Promise.resolve({ version: "1.0.0" }) })).rejects.toThrow("/en/login");
  expect(getMyOrgs).not.toHaveBeenCalled();
});
