import type { ReactNode } from "react";
import Link from "next/link";
import type { Dictionary } from "@/lib/i18n";

type Tab = "home" | "tokens" | "billing" | "mirrors";

const TAB_PATH: Record<Tab, string> = {
  home: "dashboard",
  tokens: "tokens",
  billing: "billing",
  mirrors: "dashboard/mirrors",
};

/// 대시보드 공통 셸 — 서브내비(대시보드/토큰/결제/미러) + 목업 인증 안내 배너 + 콘텐츠.
/// 실제 인증 가드/세션은 선행 페이즈 API 연동 시 추가한다(현재는 mockMe 가정, preview 배너로 명시).
export function DashboardShell({
  locale,
  dict,
  active,
  children,
}: {
  locale: string;
  dict: Dictionary;
  active: Tab;
  children: ReactNode;
}) {
  const tabs: Tab[] = ["home", "tokens", "billing", "mirrors"];
  return (
    <main className="mx-auto max-w-5xl px-6 py-12 sm:py-16">
      <p className="mb-6 rounded-lg border border-line bg-surface px-4 py-2 text-xs text-ink-2">
        {dict.auth.preview}
      </p>

      <nav
        aria-label={dict.dash.nav.home}
        className="flex gap-1 overflow-x-auto border-b border-line"
      >
        {tabs.map((tab) => {
          const isActive = tab === active;
          return (
            <Link
              key={tab}
              href={`/${locale}/${TAB_PATH[tab]}`}
              aria-current={isActive ? "page" : undefined}
              className={`-mb-px shrink-0 whitespace-nowrap border-b-2 px-4 py-2.5 text-sm font-semibold transition-colors ${
                isActive
                  ? "border-accent text-ink"
                  : "border-transparent text-ink-2 hover:text-ink"
              }`}
            >
              {dict.dash.nav[tab]}
            </Link>
          );
        })}
      </nav>

      <div className="mt-8">{children}</div>
    </main>
  );
}
