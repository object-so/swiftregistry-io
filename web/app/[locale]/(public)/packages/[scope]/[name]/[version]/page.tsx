import { publicMetadata } from "@/lib/seo";
import type { Metadata } from "next";
import { headers } from "next/headers";
import { publicDocumentMiss } from "@/lib/public-document-miss";
import { defaultLocale, getDictionary, isLocale } from "@/lib/i18n";
import { PublicReleaseDetail } from "@/components/PublicReleaseDetail";
import { checkReleaseDocument, readReleaseForHTML } from "@/lib/api/release-document";

export const dynamic = "force-dynamic";
export const runtime = "nodejs";
type Params = { params: Promise<{ locale: string; scope: string; name: string; version: string }> };
export async function generateMetadata({ params }: Params): Promise<Metadata> {
  const { locale, scope, name, version } = await params;
  return publicMetadata(locale, `/packages/${encodeURIComponent(scope)}/${encodeURIComponent(name)}/${encodeURIComponent(version)}`, { title: `${scope}.${name} ${version} — Swift Registry`, description: getDictionary(locale).package.releases });
}
export default async function ReleasePage({ params }: Params) {
  const { locale, scope, name, version } = await params;
  const requestHeaders = await headers();
  const selectedLocale = isLocale(locale) ? locale : defaultLocale;
  const clientIP = requestHeaders.get("x-forwarded-for");
  const outcome = await checkReleaseDocument(scope, name, version, selectedLocale, clientIP);
  if (outcome.kind === "notFound") return publicDocumentMiss(selectedLocale, requestHeaders);
  const initial = outcome.kind === "present" && outcome.metadata
    ? await readReleaseForHTML(outcome.metadata, selectedLocale, clientIP) : undefined;
  return <PublicReleaseDetail locale={selectedLocale} scope={scope} name={name} version={version} initial={initial} initialOutcome={initial ? undefined : outcome} />;
}
