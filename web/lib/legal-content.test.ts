import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "./i18n";
import { LEGAL_DOCS, loadLegal } from "./legal";

// Real filesystem checks distinguish translated documents from Korean fallback.
describe("published legal documents", () => {
  for (const locale of locales) {
    it.each(LEGAL_DOCS)(`${locale}/%s has translated content and the effective date`, async doc => {
      const blocks = await loadLegal(doc, locale);
      const title = blocks.find(block => block.kind === "h1");
      expect(title).toEqual({ kind: "h1", text: `Swift Registry ${getDictionary(locale).legal[doc]}` });
      expect(JSON.stringify(blocks)).toContain("2026-11-05");
      expect(JSON.stringify(blocks)).not.toMatch(/초안|승인 전|2026-12-01/);
    });
  }
});
