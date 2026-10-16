import type { Metadata } from "next";
import { getDictionary } from "@/lib/i18n";
import { AccountRecovery } from "@/components/AccountRecovery";

export const dynamic = "force-dynamic";

export async function generateMetadata({ params }: { params: Promise<{ locale: string }> }): Promise<Metadata> {
  const { locale } = await params;
  return { title: `${getDictionary(locale).recovery.verifyTitle} — Swift Registry`,
    referrer: "no-referrer", robots: { index: false, follow: false } };
}

export default async function Page({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params, t = getDictionary(locale);
  return <AccountRecovery locale={locale} mode="verify" labels={{ ...t.recovery, email: t.auth.email, serverError: t.auth.serverError }} />;
}
