import { expect, it } from "vitest";
import { DOC_SECTION_IDS, DOC_TOPICS, searchDocs } from "./docs";
import { getDictionary, locales } from "./i18n";

it("keeps unique stable fragment IDs for every translated section", () => {
  expect(DOC_TOPICS).toHaveLength(8);
  for (const locale of locales) for (const key of DOC_TOPICS) {
    const content = getDictionary(locale)[key];
    const sections = "steps" in content ? content.steps : content.sections;
    expect(DOC_SECTION_IDS[key], `${locale}/${key}`).toHaveLength(sections.length);
    expect(new Set(DOC_SECTION_IDS[key]).size).toBe(sections.length);
  }
});

it("searches translated body text and the actual command examples", () => {
  for (const locale of locales) {
    const docs = getDictionary(locale);
    const first = docs.quickstart.steps[0];
    expect(searchDocs(docs, first.body)).toContainEqual(expect.objectContaining({
      topic: "quickstart", fragment: "configure-registry",
    }));
    expect(searchDocs(docs, "SWIFT PACKAGE-REGISTRY")).toContainEqual(expect.objectContaining({
      topic: "quickstart", fragment: "configure-registry",
    }));
    expect(searchDocs(docs, "   ")).toEqual([]);
    expect(searchDocs(docs, "unmatched-registry-doc-query")).toEqual([]);
  }
});
