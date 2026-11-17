import Link from "next/link";
import { getDictionary } from "@/lib/i18n";

export default async function OperatorRecoveryPage({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params, t = getDictionary(locale).operatorAuth;
  return <main className="px-4 pb-20 pt-12"><section className="mx-auto flex max-w-[480px] flex-col gap-5 rounded-[14px] border border-line bg-panel px-6 py-8">
    <h1 className="text-[22px] font-bold leading-[1.35] text-ink">{t.recoveryTitle}</h1>
    <p className="text-[13px] leading-[1.8] text-ink-2">{t.recoveryBody}</p>
    <a href="mailto:contact@object.so" className="inline-flex min-h-12 items-center justify-center rounded-[10px] border border-line px-4 font-semibold text-ink hover:border-line-strong">{t.contact}</a>
    <Link href={`/${locale}/operator-login`} className="inline-flex min-h-11 items-center justify-center text-[13px] font-semibold text-accent-ink hover:underline">{t.back}</Link>
  </section></main>;
}
