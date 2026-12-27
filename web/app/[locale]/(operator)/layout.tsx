import type { Metadata } from "next";
import { headers } from "next/headers";
import { notFound } from "next/navigation";
import Link from "next/link";
import { getDictionary } from "@/lib/i18n";
import { operatorWebOrigin } from "@/lib/operator-host";
import { Logo } from "@/components/Logo";
import { LangToggle } from "@/components/LangToggle";
import { ThemeToggle } from "@/components/ThemeToggle";

export const metadata: Metadata = { robots: { index: false, follow: false }, referrer: "no-referrer" };
export const dynamic = "force-dynamic";

export default async function OperatorLayout({ children, params }: { children: React.ReactNode; params: Promise<{ locale: string }> }) {
  if (!operatorWebOrigin((await headers()).get("host"))) notFound();
  const { locale } = await params, dict = getDictionary(locale);
  const site = (process.env.NEXT_PUBLIC_SITE_URL ?? "https://swiftregistry.io").replace(/\/+$/, "");
  return <>
    <header className="border-b border-line">
      <div className="flex min-h-16 flex-wrap items-center gap-3 px-4 py-3 sm:px-6">
        <div className="flex flex-1 flex-wrap items-center gap-2">
          <Link href={`${site}/${locale}`} aria-label={dict.wordmark} className="inline-flex min-h-9 items-center"><Logo /></Link>
          <span className="text-[12px] font-semibold text-accent-ink">{dict.operatorAuth.eyebrow}</span>
        </div>
        <div className="ml-auto flex shrink-0 items-center gap-2"><LangToggle locale={locale} label={dict.actions.language} /><ThemeToggle label={dict.actions.theme} /></div>
      </div>
    </header>
    <div className="flex-1">{children}</div>
  </>;
}
