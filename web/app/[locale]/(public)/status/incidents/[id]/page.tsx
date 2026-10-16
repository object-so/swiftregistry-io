import type { Metadata } from "next";
import { PublicIncidentDetail } from "@/components/PublicIncidents";
import { defaultLocale, getDictionary, isLocale } from "@/lib/i18n";

export const dynamic = "force-dynamic";
type Params = { params: Promise<{ locale: string; id: string }> };
export async function generateMetadata({ params }: Params): Promise<Metadata> {
  const { locale } = await params; const t = getDictionary(locale);
  return { title: `${t.status.pastIncidents} — Swift Registry`, description: t.status.monitoringPending };
}
export default async function IncidentPage({ params }: Params) {
  const { locale, id } = await params;
  return <PublicIncidentDetail locale={isLocale(locale) ? locale : defaultLocale} id={id} />;
}
