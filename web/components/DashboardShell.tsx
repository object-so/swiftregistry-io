import type { ReactNode } from "react";
import Link from "next/link";
import type { Dictionary } from "@/lib/i18n";
import { LogoutButton } from "./LogoutButton";

type Tab = "home" | "tokens" | "billing" | "mirrors";

const TAB_PATH: Record<Tab, string> = {
  home: "dashboard",
  tokens: "tokens",
  billing: "billing",
  mirrors: "dashboard/mirrors",
};

/// 대시보드 공통 셸 — 서브내비(대시보드/토큰/결제/미러) + 로그아웃 + 목업 데이터 안내 배너 + 콘텐츠.
/// 인증 가드는 세그먼트별 layout.tsx가 각자 담당한다 — /dashboard(#222)와 /tokens(#222, #277
/// 완결 후 실데이터 연동과 함께 추가)는 가드됨. /billing은 아직 실데이터 연동 전(#283)이라 미가드.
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
        {dict.dash.preview}
      </p>

      <nav
        aria-label={dict.dash.nav.home}
        className="flex items-center justify-between gap-1 overflow-x-auto border-b border-line"
      >
        <div className="flex gap-1">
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
        </div>
        <LogoutButton locale={locale} label={dict.dash.logout} errorLabel={dict.dash.logoutError} />
      </nav>

      <div className="mt-8">{children}</div>
    </main>
  );
}
