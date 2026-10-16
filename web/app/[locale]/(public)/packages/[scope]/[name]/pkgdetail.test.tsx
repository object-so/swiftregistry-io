import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { getPublicReleaseList } from "@/lib/api/public-release";
import PackageDetailPage from "./page";
vi.mock("@/lib/api/public-release", () => ({ getPublicReleaseList: vi.fn(async () => ({ kind: "found", id: "acme.widgets", releases: [{ version: "1.2.0", withdrawn: false }] })) }));
vi.mock("next/navigation", () => ({ usePathname: () => "/en/packages/acme/widgets" }));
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
