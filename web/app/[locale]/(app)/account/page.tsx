import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { authenticatedGet, getSessionUser } from "@/lib/auth/session";
import type { AccountStatus } from "@/lib/api/account";
import { AccountSettings } from "@/components/AccountSettings";

export default async function AccountPage({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  const me = await getSessionUser();
  if (!me) redirect(`/${locale}/login`);
  const response = await authenticatedGet("/api/account");
  if (!response?.ok) throw new Error("Account status unavailable");
  const status = await response.json() as AccountStatus;
  const dictionary = getDictionary(locale), t = dictionary.account;
  return <><h1 className="text-2xl font-extrabold tracking-tight text-ink">{t.title}</h1><p className="mt-2 text-sm text-ink-2">{t.sub}</p><AccountSettings locale={locale} user={me.user} initial={status} labels={t} methodLabels={dictionary.accountMethods} /></>;
}
