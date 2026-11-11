import { renderToStaticMarkup } from "react-dom/server";
import { beforeEach, expect, it, vi } from "vitest";
const mocks = vi.hoisted(() => ({ session: vi.fn(), orgs: vi.fn(), scopes: vi.fn(), render: vi.fn() }));
vi.mock("next/navigation", () => ({ redirect: (path: string) => { throw new Error(`redirect:${path}`); }, notFound: () => { throw new Error("not-found"); } }));
vi.mock("@/lib/auth/session", () => ({ getSessionUser: mocks.session }));
vi.mock("@/lib/api/orgs", () => ({ getMyOrgs: mocks.orgs, getScopesForOrgs: mocks.scopes }));
vi.mock("@/components/PackageBootstrapForm", () => ({ PackageBootstrapForm: (props: unknown) => { mocks.render(props); return null; } }));
import Page from "./page";
const org = { id: "00000000-0000-0000-0000-0000000000a1", name: "Fixture", slug: "fixture", role: "owner" };
const args = () => ({ params: Promise.resolve({ locale: "ja" }), searchParams: Promise.resolve({ org: org.id }) });
beforeEach(() => { vi.clearAllMocks(); mocks.session.mockResolvedValue({ id: "user" }); mocks.orgs.mockResolvedValue([org]); mocks.scopes.mockResolvedValue([{ name: "claimed" }]); });
it.each(["owner", "admin"])("allows selected %s to prepare a package using its actual scope", async role => {
  mocks.orgs.mockResolvedValue([{ ...org, role }]);
  renderToStaticMarkup(await Page(args()));
  expect(mocks.render).toHaveBeenCalledExactlyOnceWith(expect.objectContaining({ orgId: org.id, initialScope: "claimed", owner: role === "owner" }));
  expect(mocks.scopes).toHaveBeenCalledWith([{ ...org, role }], "ja");
});
it("denies members before reading scopes or rendering creation", async () => {
  mocks.orgs.mockResolvedValue([{ ...org, role: "member" }]);
  await expect(Page(args())).rejects.toThrow("not-found");
  expect(mocks.scopes).not.toHaveBeenCalled(); expect(mocks.render).not.toHaveBeenCalled();
});
it("preserves the locale on session loss", async () => {
  mocks.session.mockResolvedValue(null);
  await expect(Page(args())).rejects.toThrow("redirect:/ja/login");
  expect(mocks.orgs).not.toHaveBeenCalled();
});
it("rejects a foreign selected organization", async () => {
  await expect(Page({ ...args(), searchParams: Promise.resolve({ org: "00000000-0000-0000-0000-0000000000ff" }) })).rejects.toThrow("not-found");
  expect(mocks.scopes).not.toHaveBeenCalled(); expect(mocks.render).not.toHaveBeenCalled();
});
