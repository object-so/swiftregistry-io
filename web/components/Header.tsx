import Link from "next/link";
import type { Dictionary } from "@/lib/i18n";
import { appHref } from "@/lib/urls";
import { Logo } from "./Logo";
import { ThemeToggle } from "./ThemeToggle";
import { LangToggle } from "./LangToggle";

const NAV_KEYS = [
  "products",
  "packages",
  "enterprise",
  "faq",
  "pricing",
  "status",
] as const;

/// 모든 페이지에 노출되는 글로벌 크롬 헤더.
/// 로고 · 네비(제품/패키지/엔터프라이즈/FAQ/가격/상태) · 언어/테마 토글 · 로그인/시작하기 CTA.
export function Header({ locale, dict }: { locale: string; dict: Dictionary }) {
  const navHref: Record<(typeof NAV_KEYS)[number], string> = {
    products: `/${locale}/product`,
    packages: `/${locale}/packages`,
    enterprise: `/${locale}/enterprise`,
    faq: `/${locale}/faq`,
    pricing: `/${locale}/pricing`,
    status: `/${locale}/status`,
  };

  return (
    <header className="sticky top-0 z-50 border-b border-line bg-canvas/80 backdrop-blur">
      <div className="mx-auto flex h-16 max-w-6xl items-center gap-4 px-6 lg:gap-6">
        <Link href={`/${locale}`} aria-label={dict.wordmark}>
          <Logo />
        </Link>

        <nav className="hidden items-center gap-4 text-sm text-ink-2 md:flex lg:gap-6">
          {NAV_KEYS.map((key) => (
            <Link
              key={key}
              href={navHref[key]}
              className="transition-colors hover:text-ink"
            >
              {dict.nav[key]}
            </Link>
          ))}
        </nav>

        <div className="ml-auto flex items-center gap-2">
          <LangToggle locale={locale} label={dict.actions.language} />
          <ThemeToggle label={dict.actions.theme} />
          {/* 인증/대시보드는 app 호스트(app.swiftregistry.io)로 — 공개 오리진에서 서빙하지 않도록 절대 URL. */}
          <a
            href={appHref(`/${locale}/login`)}
            className="hidden rounded-lg border border-line px-4 py-2 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink sm:inline-flex"
          >
            {dict.cta.login}
          </a>
          <a
            href={appHref(`/${locale}/signup`)}
            className="inline-flex rounded-lg bg-accent px-4 py-2 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
          >
            {dict.cta.start}
          </a>
        </div>
      </div>
    </header>
  );
}
