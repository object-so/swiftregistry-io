import type { Metadata } from "next";
import Link from "next/link";
import { Card } from "@/components/Card";
import { getDictionary } from "@/lib/i18n";
import { publicMetadata } from "@/lib/seo";

export async function generateMetadata({ params }: { params: Promise<{ locale: string }> }): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale).sponsorship;
  return publicMetadata(locale, "/sponsor", {
    title: `${t.title} — Swift Registry`, description: t.body,
    robots: { index: false, follow: true },
  });
}

export default async function SponsorshipPage({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  const t = getDictionary(locale).sponsorship;
  return <main className="mx-auto flex w-full max-w-[720px] flex-col gap-6 px-6 pb-[88px] pt-14 text-ink">
    <div className="flex flex-col items-start gap-3">
      <span className="rounded-full border border-line-strong px-2.5 py-[3px] text-xs font-bold text-ink-2">{t.status}</span>
      <h1 className="font-extrabold" style={{ fontSize: "clamp(28px, 5vw, 40px)", letterSpacing: "-0.03em", lineHeight: 1.2, wordBreak: "keep-all" }}>{t.title}</h1>
    </div>
    <Card role="note" className="flex flex-col gap-3 p-6">
      <p className="text-ink" style={{ fontSize: "15.5px", lineHeight: 1.7, wordBreak: "keep-all", textWrap: "pretty" }}>{t.body}</p>
      <p className="text-sm text-ink-2" style={{ lineHeight: 1.7, wordBreak: "keep-all", textWrap: "pretty" }}>{t.help}</p>
      <Link href={`/${locale}/contact-sales`} className="inline-flex min-h-6 self-start items-center text-sm font-semibold text-accent-ink hover:underline">{t.contact}</Link>
    </Card>
  </main>;
}
