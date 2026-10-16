import type { Metadata } from "next";
import { getDictionary, isLocale, defaultLocale } from "@/lib/i18n";
import { PublicPackageReleases } from "@/components/PublicPackageReleases";

type Props = { params: Promise<{ locale: string; scope: string; name: string }> };
export async function generateMetadata({ params }: Props): Promise<Metadata> {
  const { locale } = await params;
  return { title: `${getDictionary(locale).package.releases} — Swift Registry` };
}
export default async function PackageDetailPage({ params }: Props) {
  const { locale, scope, name } = await params;
  return <PublicPackageReleases locale={isLocale(locale) ? locale : defaultLocale} scope={scope} name={name} />;
}
