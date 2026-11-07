import { publicMetadata } from "@/lib/seo";
import type { Metadata } from "next";
import { headers } from "next/headers";
import { notFound } from "next/navigation";
import { defaultLocale, getDictionary, isLocale } from "@/lib/i18n";
import { PublicReleaseDetail } from "@/components/PublicReleaseDetail";
import { checkReleaseDocument } from "@/lib/api/release-document";

export const dynamic = "force-dynamic";
export const runtime = "nodejs";
type Params = { params: Promise<{ locale: string; scope: string; name: string; version: string }> };
export async function generateMetadata({ params }: Params): Promise<Metadata> {
  const { locale, scope, name, version } = await params;
  return publicMetadata(locale, `/packages/${encodeURIComponent(scope)}/${encodeURIComponent(name)}/${encodeURIComponent(version)}`, { title: `${scope}.${name} ${version} — Swift Registry`, description: getDictionary(locale).package.releases });
}
export default async function ReleasePage({ params }: Params) {
  const { locale, scope, name, version } = await params;
  const selectedLocale = isLocale(locale) ? locale : defaultLocale;
  const outcome = await checkReleaseDocument(scope, name, version, selectedLocale, (await headers()).get("x-forwarded-for"));
  if (outcome.kind === "notFound") notFound();
  return <PublicReleaseDetail locale={selectedLocale} scope={scope} name={name} version={version} initialOutcome={outcome} />;
}
