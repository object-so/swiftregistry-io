import type { MetadataRoute } from "next";
import { defaultLocale, locales } from "@/lib/i18n";
import { legalPublished } from "@/lib/legal";
import { PUBLIC_ORIGIN } from "@/lib/seo";

export const dynamic = "force-dynamic";

export default function sitemap(): MetadataRoute.Sitemap {
  const paths = ["", "/product", "/enterprise", "/pricing", "/trust", "/deployment", "/use-cases", "/jfrog", "/contact-sales", "/faq", "/status",
    "/docs", "/docs/basics", "/docs/quickstart", "/docs/setup", "/docs/xcode", "/docs/ci", "/docs/migration", "/docs/api", "/docs/troubleshooting"];
  if (legalPublished(process.env)) paths.push("/legal/terms", "/legal/privacy", "/legal/refund");
  // Dynamic records require authoritative enumeration; never invent package or incident URLs.
  return paths.flatMap((path) => {
    const url = (locale: string) => `${PUBLIC_ORIGIN}/${locale}${path}`;
    const languages = Object.fromEntries([...locales.map((locale) => [locale, url(locale)]), ["x-default", url(defaultLocale)]]);
    return locales.map((locale) => ({ url: url(locale), alternates: { languages } }));
  });
}
