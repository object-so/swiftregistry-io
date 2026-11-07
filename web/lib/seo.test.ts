import { describe, expect, it } from "vitest";
import { publicMetadata } from "./seo";
import { defaultLocale, locales } from "./i18n";

describe("public metadata", () => {
  it.each(locales)("uses canonical public URLs and reciprocal alternates for %s", (locale) => {
    const meta = publicMetadata(locale, "/product", { title: "Product", description: "Description" });
    expect(meta.alternates).toEqual({
      canonical: `https://swiftregistry.io/${locale}/product`,
      languages: {
        ko: "https://swiftregistry.io/ko/product",
        en: "https://swiftregistry.io/en/product",
        ja: "https://swiftregistry.io/ja/product",
        "x-default": `https://swiftregistry.io/${defaultLocale}/product`,
      },
    });
    expect(meta.openGraph).toMatchObject({ title: "Product", description: "Description", url: `https://swiftregistry.io/${locale}/product` });
    expect(meta.twitter).toMatchObject({ card: "summary", title: "Product" });
  });
  it("does not add a trailing slash to the locale homepage", () => {
    expect(publicMetadata("ko", "", { title: "Home" }).alternates?.canonical).toBe("https://swiftregistry.io/ko");
  });
});


describe("translated dictionary contract", () => {
  function leaves(value: unknown, path = ""): Record<string, string> {
    if (typeof value === "string") return { [path]: value };
    return Object.fromEntries(Object.entries(value as Record<string, unknown>).flatMap(([key, child]) => Object.entries(leaves(child, `${path}.${key}`))));
  }
  it("keeps identical keys and replacement variables in all three languages", async () => {
    const { getDictionary } = await import("./i18n");
    const base = leaves(getDictionary("ko"));
    for (const locale of locales) {
      const translated = leaves(getDictionary(locale));
      expect(Object.keys(translated).sort()).toEqual(Object.keys(base).sort());
      for (const [key, value] of Object.entries(translated)) {
        // Free and Enterprise have no recurring-price suffix. These are intentional empty labels.
        if (![".pricing.plans.0.period", ".pricing.plans.2.period"].includes(key)) expect(value.trim(), `${locale}${key}`).not.toBe("");
        expect(value.match(/\{\w+\}/g)?.sort() ?? [], `${locale}${key}`).toEqual(base[key].match(/\{\w+\}/g)?.sort() ?? []);
      }
    }
  });
});
