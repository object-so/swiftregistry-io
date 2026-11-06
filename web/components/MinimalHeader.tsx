import Link from "next/link";
import type { Dictionary } from "@/lib/i18n";
import { Logo } from "./Logo";
import { ThemeToggle } from "./ThemeToggle";
import { LangToggle } from "./LangToggle";

/// 인증/온보딩 전용 미니멀 톱바(#235, 디자인 `chromeMinimal`) — 공개 Header의 전체
/// 네비·로그인/시작하기 CTA 없이 로고 + 언어/테마 토글만 남긴다.
export function MinimalHeader({
  locale,
  dict,
}: {
  locale: string;
  dict: Dictionary;
}) {
  return (
    <header className="border-b border-line">
      <div className="mx-auto flex h-16 max-w-6xl items-center justify-between gap-2 px-4 sm:px-6">
        <Link href={`/${locale}`} aria-label={dict.wordmark}>
          <Logo />
        </Link>
        <div className="flex items-center gap-2">
          <LangToggle locale={locale} label={dict.actions.language} />
          <ThemeToggle label={dict.actions.theme} />
        </div>
      </div>
    </header>
  );
}
