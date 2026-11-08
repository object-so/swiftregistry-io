import Link from "next/link";
import type { Dictionary } from "@/lib/i18n";
import { Logo } from "./Logo";
import { appHref } from "@/lib/urls";

const LEGAL_DOCS = ["terms", "privacy", "refund"] as const;

/// 공개 푸터 — 법무 링크와 사업자 정보.
export function Footer({ dict, locale }: { dict: Dictionary; locale: string }) {
  const groups = [
    { title: dict.footer.productGroup, links: [
      { label: dict.nav.products, href: `/${locale}/product` },
      { label: dict.nav.packages, href: `/${locale}/packages` },
      { label: dict.nav.docs, href: `/${locale}/docs` },
      { label: dict.nav.pricing, href: `/${locale}/pricing` },
      { label: dict.nav.faq, href: `/${locale}/faq` },
      { label: dict.sponsorship.title, href: `/${locale}/sponsor` },
    ] },
    { title: dict.nav.enterprise, links: [
      { label: dict.nav.enterprise, href: `/${locale}/enterprise` },
      { label: dict.footer.deploymentLink, href: `/${locale}/deployment` },
      { label: "JFrog", href: `/${locale}/jfrog` },
      { label: dict.footer.useCasesLink, href: `/${locale}/use-cases` },
    ] },
    { title: dict.footer.supportGroup, links: [
      { label: dict.nav.status, href: `/${locale}/status` },
      { label: dict.footer.trustLink, href: `/${locale}/trust` },
      { label: dict.footer.contactLink, href: `/${locale}/contact-sales` },
      { label: dict.nav.userConsole, href: appHref(`/${locale}/dashboard`) },
    ] },
  ];
  return (
    <footer className="border-t border-line">
      <div className="mx-auto max-w-6xl px-4 py-12 text-sm text-ink-3 sm:px-6">
        <div className="grid gap-8 md:grid-cols-[minmax(0,1fr)_minmax(0,1.3fr)]">
        <div className="flex flex-col gap-2">
          <Logo />
          <p>{dict.footer.tagline}</p>
        </div>
        <div className="grid min-w-0 grid-cols-3 gap-4 sm:gap-8">
          {groups.map(group => <nav key={group.title} aria-label={group.title} className="min-w-0">
            <h2 className="mb-2 text-xs font-semibold text-ink-2">{group.title}</h2>
            <ul className="space-y-1">{group.links.map(link => <li key={link.href}><Link href={link.href} className="block break-words py-1.5 text-xs leading-relaxed hover:text-ink">{link.label}</Link></li>)}</ul>
          </nav>)}
        </div>
        </div>
        <div className="mt-8 grid gap-4 border-t border-line pt-6 text-xs md:grid-cols-2">
          <nav aria-label={`${dict.legal.terms} · ${dict.legal.privacy} · ${dict.legal.refund}`} className="flex flex-wrap gap-x-5 gap-y-2">
            {LEGAL_DOCS.map(doc => <Link key={doc} href={`/${locale}/legal/${doc}`} className="underline">{dict.legal[doc]}</Link>)}
          </nav>
          <div aria-label={dict.footer.businessLabel} className="space-y-1 break-words">
            <p>{dict.footer.merchant}</p><p>{dict.footer.registration}</p><p>{dict.footer.address}</p>
            <a href="mailto:contact@object.so" className="underline">contact@object.so</a>
          </div>
          <p className="md:col-span-2">{dict.footer.copyright}</p>
        </div>
      </div>
    </footer>
  );
}
