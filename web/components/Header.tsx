import Link from "next/link";
import type { Dictionary } from "@/lib/i18n";
import { appHref } from "@/lib/urls";
import { Logo } from "./Logo";
import { ThemeToggle } from "./ThemeToggle";
import { LangToggle } from "./LangToggle";
import { ConsoleMenu } from "./ConsoleMenu";

const NAV_KEYS = [
  "products",
  "enterprise",
  "packages",
  "docs",
  "pricing",
] as const;

/// 모든 페이지에 노출되는 글로벌 크롬 헤더.
/// 로고 · 제품/엔터프라이즈/패키지/문서/가격 · 언어/테마 · 콘솔 진입과 가입.
export function Header({ locale, dict }: { locale: string; dict: Dictionary }) {
  const navHref: Record<(typeof NAV_KEYS)[number], string> = {
    products: `/${locale}/product`,
    packages: `/${locale}/packages`,
    enterprise: `/${locale}/enterprise`,
    docs: `/${locale}/docs`,
    pricing: `/${locale}/pricing`,
  };

  return (
    <header className="sticky top-0 z-50 border-b border-line bg-canvas/80 backdrop-blur">
      <div className="mx-auto flex min-h-16 max-w-6xl flex-wrap items-center gap-x-2 gap-y-3 px-4 py-3 sm:gap-x-4 sm:px-6 lg:h-16 lg:flex-nowrap lg:gap-6 lg:py-0">
        <Link href={`/${locale}`} aria-label={dict.wordmark} className="shrink-0">
          <span aria-hidden="true" className="sm:hidden"><Logo iconOnly /></span>
          <span aria-hidden="true" className="hidden sm:inline"><Logo /></span>
        </Link>

        <nav aria-label={dict.nav.primaryNavigation} className="hidden items-center gap-4 text-sm text-ink-2 md:flex lg:gap-6">
          {NAV_KEYS.map((key) => (
            <Link
              key={key}
              href={navHref[key]}
              className="sr-control transition-colors hover:text-ink"
            >
              {dict.nav[key]}
            </Link>
          ))}
        </nav>

        <div className="ml-auto flex shrink-0 items-center gap-1.5 sm:gap-2">
          <LangToggle locale={locale} label={dict.actions.language} />
          <ThemeToggle label={dict.actions.theme} />
          {/* 인증/대시보드는 app 호스트(app.swiftregistry.io)로 — 공개 오리진에서 서빙하지 않도록 절대 URL. */}
          <ConsoleMenu href={appHref(`/${locale}/dashboard`)} labels={dict.nav} />
          <a
            href={appHref(`/${locale}/signup`)}
            className="sr-control hidden whitespace-nowrap rounded-lg bg-accent px-3 py-2 sm:inline-flex sm:px-4 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
          >
            {dict.cta.start}
          </a>
        </div>
      </div>
    </header>
  );
}
