import { afterEach, expect, it, vi } from "vitest";
import sitemap from "./sitemap";
import { locales } from "@/lib/i18n";

afterEach(() => vi.unstubAllEnvs());
it("lists translated public pages without inventing dynamic resources", () => {
  vi.stubEnv("LEGAL_PUBLISHED", "true");
  const entries = sitemap();
  expect(entries).toHaveLength(22 * locales.length);
  expect(new Set(entries.map(entry => entry.url)).size).toBe(entries.length);
  for (const entry of entries) {
    expect(entry.url).toMatch(/^https:\/\/swiftregistry\.io\/(ko|en|ja)(\/|$)/);
    expect(entry.alternates?.languages).toHaveProperty("x-default");
    expect(entry.url).not.toMatch(/\/packages|\/dashboard|\/login|\/incidents/);
  }
});
it("omits unpublished legal documents", () => {
  vi.stubEnv("LEGAL_PUBLISHED", "false");
  const entries = sitemap();
  expect(entries).toHaveLength(19 * locales.length);
  expect(entries.every(entry => !entry.url.includes("/legal/"))).toBe(true);
});
