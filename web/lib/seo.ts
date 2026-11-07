import type { Metadata } from "next";
import { defaultLocale, locales } from "./i18n";

// Canonical URLs describe the public service, including in local previews.
export const PUBLIC_ORIGIN = "https://swiftregistry.io";

export function publicMetadata(locale: string, path: string, metadata: Metadata): Metadata {
  const url = (language: string) => `${PUBLIC_ORIGIN}/${language}${path}`;
  return {
    ...metadata,
    alternates: {
      canonical: url(locale),
      languages: Object.fromEntries([
        ...locales.map((language) => [language, url(language)]),
        ["x-default", url(defaultLocale)],
      ]),
    },
    openGraph: {
      type: "website",
      siteName: "Swift Registry",
      title: metadata.title ?? undefined,
      description: metadata.description ?? undefined,
      url: url(locale),
      locale,
      alternateLocale: locales.filter((language) => language !== locale),
      images: [{ url: `${PUBLIC_ORIGIN}/brand/swift-registry-symbol.png`, width: 192, height: 189, alt: "Swift Registry" }],
    },
    twitter: {
      card: "summary",
      title: metadata.title ?? undefined,
      description: metadata.description ?? undefined,
      images: [`${PUBLIC_ORIGIN}/brand/swift-registry-symbol.png`],
    },
  };
}
