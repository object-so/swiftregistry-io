import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { getPublicPackages } from "@/lib/api/release-document";
import { getDictionary } from "@/lib/i18n";
import PackagesPage from "./page";

vi.mock("next/headers", () => ({ headers: async () => new Headers({ "x-forwarded-for": "127.0.0.1" }) }));
vi.mock("@/lib/api/release-document", () => ({
  getPublicPackages: vi.fn(async (query: string, limit: number, offset: number) => {
    const packages = Array.from({ length: 13 }, (_, index) => ({
      scope: "fixture", name: `package-${String(index).padStart(2, "0")}`,
      summary: "Catalog fixture common A&B+C/?#한글", latestVersion: "1.0.0",
    })).filter(item => `${item.name} ${item.summary}`.includes(query));
    return { kind: "found", total: packages.length, packages: packages.slice(offset, offset + limit) };
  }),
}));
afterEach(() => {
  cleanup();
  vi.mocked(getPublicPackages).mockReset();
});
const firstPage = ["fixture.package-00", "fixture.package-01", "fixture.package-02", "fixture.package-03", "fixture.package-04", "fixture.package-05"];
const secondPage = ["fixture.package-06", "fixture.package-07", "fixture.package-08", "fixture.package-09", "fixture.package-10", "fixture.package-11"];
const t = getDictionary("en").packages;
async function show(searchParams: Record<string, string | string[] | undefined>) {
  render(await PackagesPage({ params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve(searchParams) }));
}
it.each([undefined, "", "0", "-10", "invalid"])("CAT-PAGE invalid/default %s shows the first page", async page => {
  await show({ page });
  expect(screen.getAllByRole("heading", { level: 2 }).map(node => node.textContent)).toEqual(firstPage);
  expect(screen.getByRole("link", { name: new RegExp(t.next) })).toHaveAttribute("href", "/en/packages?page=2");
  expect(screen.queryByRole("link", { name: new RegExp(t.prev) })).not.toBeInTheDocument();
});
it("CAT-PAGE second page neither drops nor repeats a package", async () => {
  await show({ page: "2" });
  expect(screen.getAllByRole("heading", { level: 2 }).map(node => node.textContent)).toEqual(secondPage);
  expect(screen.getByRole("link", { name: new RegExp(t.prev) })).toHaveAttribute("href", "/en/packages?page=1");
  expect(screen.getByRole("link", { name: new RegExp(t.next) })).toHaveAttribute("href", "/en/packages?page=3");
});
it("CAT-PAGE out-of-range clamps to the final package", async () => {
  await show({ page: "999999999999999999999999" });
  expect(screen.getAllByRole("heading", { level: 2 }).map(node => node.textContent)).toEqual(["fixture.package-12"]);
  expect(screen.queryByRole("link", { name: new RegExp(t.next) })).not.toBeInTheDocument();
});
it("CAT-PAGE repeated values use the first query and page", async () => {
  await show({ q: ["package-01", "package-12"], page: ["2", "1"] });
  expect(screen.getAllByRole("heading", { level: 2 }).map(node => node.textContent)).toEqual(["fixture.package-01"]);
  expect(screen.getByRole("searchbox")).toHaveValue("package-01");
});
it("CAT-PAGE links encode reserved characters and preserve the original query", async () => {
  await show({ q: " A&B+C/?#한글 " });
  expect(screen.getByRole("searchbox")).toHaveValue(" A&B+C/?#한글 ");
  expect(screen.getByRole("link", { name: new RegExp(t.next) })).toHaveAttribute("href", "/en/packages?q=+A%26B%2BC%2F%3F%23%ED%95%9C%EA%B8%80+&page=2");
});

it("CAT-PAGE uses the replacement response total when the last page grows", async () => {
  vi.mocked(getPublicPackages)
    .mockResolvedValueOnce({ kind: "found", total: 7, packages: [] })
    .mockResolvedValueOnce({ kind: "found", total: 13, packages: secondPage.map(identity => ({
      scope: "fixture", name: identity.slice("fixture.".length),
    })) });

  await show({ q: "  Catalog  ", page: "10" });

  expect(screen.getByText(`${t.page} 2 / 3`)).toBeInTheDocument();
  expect(screen.getByRole("link", { name: new RegExp(t.next) })).toHaveAttribute("href", "/en/packages?q=++Catalog++&page=3");
  expect(vi.mocked(getPublicPackages).mock.calls.map(args => args.slice(0, 3))).toEqual([
    ["Catalog", 6, 54], ["Catalog", 6, 6],
  ]);
});

it("CAT-PAGE returns to the first page if results shrink during the correction", async () => {
  vi.mocked(getPublicPackages)
    .mockResolvedValueOnce({ kind: "found", total: 13, packages: [] })
    .mockResolvedValueOnce({ kind: "found", total: 7, packages: [] })
    .mockResolvedValueOnce({ kind: "found", total: 7, packages: firstPage.map(identity => ({
      scope: "fixture", name: identity.slice("fixture.".length),
    })) });

  await show({ page: "10" });

  expect(screen.getAllByRole("heading", { level: 2 }).map(node => node.textContent)).toEqual(firstPage);
  expect(screen.getByText(`${t.page} 1 / 2`)).toBeInTheDocument();
  expect(screen.getByRole("link", { name: new RegExp(t.next) })).toHaveAttribute("href", "/en/packages?page=2");
  expect(screen.queryByRole("link", { name: new RegExp(t.prev) })).not.toBeInTheDocument();
  expect(vi.mocked(getPublicPackages).mock.calls.map(args => args[2])).toEqual([54, 12, 0]);
});

it("CAT-PAGE removes pagination when the correction returns an empty catalog", async () => {
  vi.mocked(getPublicPackages)
    .mockResolvedValueOnce({ kind: "found", total: 13, packages: [] })
    .mockResolvedValueOnce({ kind: "found", total: 0, packages: [] });

  await show({ page: "10" });

  expect(screen.getByText(t.empty)).toBeInTheDocument();
  expect(screen.queryByRole("navigation", { name: t.page })).not.toBeInTheDocument();
  expect(getPublicPackages).toHaveBeenCalledTimes(2);
});

it("CAT-PAGE preserves a service error from the correction without retrying", async () => {
  vi.mocked(getPublicPackages)
    .mockResolvedValueOnce({ kind: "found", total: 13, packages: [] })
    .mockResolvedValueOnce({ kind: "rateLimited" });

  await show({ page: "10" });

  expect(screen.getByRole("alert")).toHaveTextContent(t.searchErrors.rateLimited);
  expect(screen.queryByRole("navigation", { name: t.page })).not.toBeInTheDocument();
  expect(getPublicPackages).toHaveBeenCalledTimes(2);
});
