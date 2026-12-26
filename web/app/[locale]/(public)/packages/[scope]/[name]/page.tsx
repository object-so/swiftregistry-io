import { publicMetadata } from "@/lib/seo";
import type { Metadata } from "next";
import { headers } from "next/headers";
import { publicDocumentMiss } from "@/lib/public-document-miss";
import { checkPackageDocument } from "@/lib/api/release-document";
import { getDictionary, isLocale, defaultLocale } from "@/lib/i18n";
import { PublicPackageReleases } from "@/components/PublicPackageReleases";

export const dynamic = "force-dynamic";
export const runtime = "nodejs";
type Props = { params: Promise<{ locale: string; scope: string; name: string }> };
export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { locale, scope, name } = await params;
  return publicMetadata(locale, `/packages/${encodeURIComponent(scope)}/${encodeURIComponent(name)}`, { title: `${scope}.${name} — Swift Registry`, description: getDictionary(locale).package.releases });
}
export default async function PackageDetailPage({ params }: Props) {
  const { locale, scope, name } = await params;
  const requestHeaders = await headers();
  const selectedLocale = isLocale(locale) ? locale : defaultLocale;
  const outcome = await checkPackageDocument(scope, name, selectedLocale, requestHeaders.get("x-forwarded-for"));
  if (outcome.kind === "notFound") return publicDocumentMiss(selectedLocale, requestHeaders);
  return <PublicPackageReleases locale={selectedLocale} scope={scope} name={name} initialOutcome={outcome} />;
}
