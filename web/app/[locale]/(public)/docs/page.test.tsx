import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import DocsIndex from "./page";

vi.mock("next/navigation", () => ({ redirect: () => { throw new Error("Docs hub must render without a redirect"); } }));
afterEach(cleanup);
it.each([
  ["ko", "문서"], ["en", "Documentation"], ["ja", "ドキュメント"],
])("renders the %s documentation hub with all eight real topic URLs", async (locale, title) => {
  render(await DocsIndex({ params: Promise.resolve({ locale }) }));
  expect(screen.getByRole("heading", { level: 1, name: title })).toBeVisible();
  const links = screen.getAllByRole("link").map(link => link.getAttribute("href"));
  for (const key of ["basics", "quickstart", "migration", "xcode", "ci", "troubleshooting", "api", "setup"]) expect(links).toContain(`/${locale}/docs/${key}`);
  expect(links).toContain(`/${locale}/trust`);
  expect(links).not.toContain(`/${locale}/docs/tools`);
});
