import Link from "next/link";
import type { Dictionary } from "@/lib/i18n";
import { Logo } from "./Logo";

const LEGAL_DOCS = ["terms", "privacy", "refund"] as const;

/// 공개 푸터 — 법무 링크와 사업자 정보.
export function Footer({ dict, locale }: { dict: Dictionary; locale: string }) {
  return (
    <footer className="border-t border-line">
      <div className="mx-auto flex max-w-6xl flex-col gap-6 px-4 py-10 text-sm text-ink-3 sm:flex-row sm:items-center sm:justify-between sm:px-6">
        <div className="flex flex-col gap-2">
          <Logo />
          <p>{dict.footer.tagline}</p>
        </div>
        <div className="space-y-3">
          <nav aria-label={`${dict.nav.faq} · ${dict.nav.status}`} className="flex flex-wrap gap-x-5 gap-y-2">
            <Link href={`/${locale}/faq`} className="hover:text-ink">{dict.nav.faq}</Link>
            <Link href={`/${locale}/status`} className="hover:text-ink">{dict.nav.status}</Link>
          </nav>
          <nav aria-label={`${dict.legal.terms} · ${dict.legal.privacy} · ${dict.legal.refund}`} className="flex flex-wrap gap-x-5 gap-y-2">
            {LEGAL_DOCS.map(doc => <Link key={doc} href={`/${locale}/legal/${doc}`} className="underline">{dict.legal[doc]}</Link>)}
          </nav>
          <div aria-label={dict.footer.businessLabel} className="space-y-1 break-words">
            <p>{dict.footer.merchant}</p><p>{dict.footer.registration}</p><p>{dict.footer.address}</p>
            <a href="mailto:contact@object.so" className="underline">contact@object.so</a>
          </div>
          <p>{dict.footer.copyright}</p>
        </div>
      </div>
    </footer>
  );
}
