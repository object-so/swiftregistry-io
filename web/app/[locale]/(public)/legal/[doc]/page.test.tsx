import { afterEach, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { generateMetadata } from "./page";

afterEach(() => vi.unstubAllEnvs());
it.each(locales)("uses localized legal titles in %s", async locale => {
  vi.stubEnv("LEGAL_PUBLISHED", undefined);
  for (const doc of ["terms", "privacy", "refund"] as const) {
    expect(await generateMetadata({ params: Promise.resolve({ locale, doc }) })).toMatchObject({
      title: `${getDictionary(locale).legal[doc]} — Swift Registry`,
      alternates: { canonical: `https://swiftregistry.io/${locale}/legal/${doc}` },
    });
  }
});

it.each(["terms", "unknown"])("excludes unpublished or unknown legal metadata: %s", async doc => {
  vi.stubEnv("LEGAL_PUBLISHED", "false");
  expect(await generateMetadata({ params: Promise.resolve({ locale: "en", doc }) })).toEqual({ robots: { index: false } });
});
