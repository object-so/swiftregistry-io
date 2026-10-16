import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { getPublicReleaseList } from "@/lib/api/public-release";
import { checkPackageDocument } from "@/lib/api/release-document";
import PackageDetailPage, { dynamic, runtime, generateMetadata } from "./page";
vi.mock("next/headers", () => ({ headers: async () => new Headers({ "X-Forwarded-For": "203.0.113.1" }) }));
vi.mock("@/lib/api/release-document", () => ({ checkPackageDocument: vi.fn() }));
beforeEach(() => vi.mocked(checkPackageDocument).mockReset().mockResolvedValue({ kind: "present" }));
vi.mock("@/lib/api/public-release", () => ({ getPublicReleaseList: vi.fn(async () => ({ kind: "found", id: "acme.widgets", releases: [{ version: "1.2.0", withdrawn: false }] })) }));
vi.mock("next/navigation", () => ({ usePathname: () => "/en/packages/acme/widgets", notFound: () => { throw new Error("NEXT_NOT_FOUND"); } }));
afterEach(cleanup);
it.each(locales)("renders real canonical releases and installation in %s", async locale => {
  const t = getDictionary(locale);
  render(await PackageDetailPage({ params: Promise.resolve({ locale, scope: "ACME", name: "Widgets" }) }));
  await screen.findByRole("link", { name: "1.2.0" });
  expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent("acme.widgets");
  expect(screen.getByRole("heading", { level: 2, name: t.package.install })).toBeVisible();
  expect(screen.queryByText(t.packages.mockNotice)).not.toBeInTheDocument();
  expect(screen.queryByText(t.package.verified)).not.toBeInTheDocument();
  expect(getPublicReleaseList).toHaveBeenCalledWith("ACME", "Widgets", locale, expect.any(AbortSignal));
});

it("uses a dynamic Node existence check but never probes from metadata", async () => {
  expect(dynamic).toBe("force-dynamic");expect(runtime).toBe("nodejs");
  await generateMetadata({ params: Promise.resolve({ locale: "en", scope: "acme", name: "widgets" }) });
  expect(checkPackageDocument).not.toHaveBeenCalled();
  vi.mocked(checkPackageDocument).mockResolvedValue({ kind: "notFound" });
  await expect(PackageDetailPage({ params: Promise.resolve({ locale: "en", scope: "acme", name: "missing" }) })).rejects.toThrow("NEXT_NOT_FOUND");
  expect(checkPackageDocument).toHaveBeenCalledWith("acme", "missing", "en", "203.0.113.1");
});
