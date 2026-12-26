import { publicMetadata } from "@/lib/seo";
import type { Metadata } from "next";
import { headers } from "next/headers";
import { publicDocumentMiss } from "@/lib/public-document-miss";
import { checkIncidentDocument } from "@/lib/api/incident-document";
import { PublicIncidentDetail } from "@/components/PublicIncidents";
import { defaultLocale, getDictionary, isLocale } from "@/lib/i18n";

export const dynamic = "force-dynamic";
type Params = { params: Promise<{ locale: string; id: string }> };
export async function generateMetadata({ params }: Params): Promise<Metadata> {
  const { locale, id } = await params; const t = getDictionary(locale);
  return publicMetadata(locale, `/status/incidents/${encodeURIComponent(id)}`, { title: `${t.status.pastIncidents}: ${id} — Swift Registry`, description: t.status.monitoringPending });
}
export default async function IncidentPage({ params }: Params) {
  const { locale, id } = await params;
  const requestHeaders = await headers();
  const selectedLocale = isLocale(locale) ? locale : defaultLocale;
  const outcome = await checkIncidentDocument(id, selectedLocale, requestHeaders.get("x-forwarded-for"));
  if (outcome.kind === "notFound") return publicDocumentMiss(selectedLocale, requestHeaders);
  return <PublicIncidentDetail locale={selectedLocale} id={id} initialIncident={outcome.kind === "present" ? outcome.incident : undefined} initialFailure={outcome.kind === "present" ? undefined : outcome} />;
}
