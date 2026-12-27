import { getDictionary } from "@/lib/i18n";
import { NoScriptNotice } from "@/components/NoScriptNotice";
import { AcceptInvitation } from "@/components/AcceptInvitation";
export default async function InvitePage({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  const t = getDictionary(locale).team;
  return <main className="mx-auto min-h-[60vh] max-w-lg px-6 py-16"><h1 className="text-2xl font-bold text-ink">{t.inviteAcceptTitle}</h1><NoScriptNotice locale={locale} /><AcceptInvitation locale={locale} labels={t} /></main>;
}
