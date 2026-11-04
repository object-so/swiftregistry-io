import { afterEach, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { generateMetadata } from "./page";

afterEach(() => vi.unstubAllEnvs());
it.each(locales)("uses localized legal titles in %s", async locale => {
  vi.stubEnv("LEGAL_PUBLISHED", undefined);
  for (const doc of ["terms", "privacy", "refund"] as const) {
    expect(await generateMetadata({ params: Promise.resolve({ locale, doc }) })).toEqual({
      title: `${getDictionary(locale).legal[doc]} — Swift Registry`, robots: undefined,
    });
  }
});
