import type { Metadata } from "next";
import { headers } from "next/headers";
import { notFound } from "next/navigation";
import { checkPackageDocument } from "@/lib/api/release-document";
import { getDictionary, isLocale, defaultLocale } from "@/lib/i18n";
import { PublicPackageReleases } from "@/components/PublicPackageReleases";

export const dynamic = "force-dynamic";
export const runtime = "nodejs";
type Props = { params: Promise<{ locale: string; scope: string; name: string }> };
export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { locale } = await params;
  return { title: `${getDictionary(locale).package.releases} — Swift Registry` };
}
export default async function PackageDetailPage({ params }: Props) {
  const { locale, scope, name } = await params;
  const selectedLocale = isLocale(locale) ? locale : defaultLocale;
  const outcome = await checkPackageDocument(scope, name, selectedLocale, (await headers()).get("x-forwarded-for"));
  if (outcome.kind === "notFound") notFound();
  return <PublicPackageReleases locale={selectedLocale} scope={scope} name={name} initialOutcome={outcome} />;
}
