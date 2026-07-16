"use client";

import type { ReactNode } from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import type { Dictionary } from "@/lib/i18n";
import type { Me } from "@/lib/auth/session";
import { Logo } from "./Logo";
import { LangToggle } from "./LangToggle";
import { ThemeToggle } from "./ThemeToggle";
import { LogoutButton } from "./LogoutButton";

type NavKey = "home" | "mirrors" | "tokens" | "billing";

// 디자인 사이드바(sideItems, 15항목)의 상대 순서 중 실제로 존재하는 4개 라우트만 노출한다.
// 나머지(scopes/signing/certificates/analytics/security/audit/team/integrations/settings 등)는
// #232/#233 미착수라 dead link가 되므로 뺀다 — 완료되면 그 자리에 순서대로 끼워 넣는다.
const NAV_ORDER: NavKey[] = ["home", "mirrors", "tokens", "billing"];

const NAV_PATH: Record<NavKey, string> = {
  home: "dashboard",
  mirrors: "dashboard/mirrors",
  tokens: "tokens",
  billing: "billing",
};

const NAV_ICON: Record<NavKey, ReactNode> = {
  home: <GridIcon />,
  mirrors: <PlugIcon />,
  tokens: <KeyIcon />,
  billing: <CardIcon />,
};

function activeKeyFor(pathname: string, locale: string): NavKey {
  const rest = pathname.replace(new RegExp(`^/${locale}/?`), "");
  if (rest.startsWith("tokens")) return "tokens";
  if (rest.startsWith("billing")) return "billing";
  if (rest.startsWith("dashboard/mirrors")) return "mirrors";
  return "home";
}

/// 인증된 앱 화면 공통 셸(#230) — 사이드바 네비 + 유저 정보 + 톱바.
///
/// 디자인 목업의 알림 벨과 "operational" 상태 필은 뺐다 — 알림 시스템(#232)도 헬스체크 연동도
/// 백엔드에 없어 항상 고정된 가짜 상태만 보여주게 된다(정직성 규율, #222/#235와 동일 원칙).
/// "계정" 화면(#232)도 아직 없어 아바타/이름은 클릭 불가능한 순수 표시로 둔다.
export function AppShell({
  locale,
  dict,
  me,
  children,
}: {
  locale: string;
  dict: Dictionary;
  me: Me;
  children: ReactNode;
}) {
  const pathname = usePathname();
  const active = activeKeyFor(pathname, locale);
  // 여러 조직 소속이어도 매 렌더 같은 조직이 뜨도록 slug 정렬로 결정적 선택한다
  // (getMyOrgs가 순서를 보장하지 않는 것과 동일 이유로 membership도 정렬 필요, #285 패턴).
  const org = [...me.memberships].sort((a, b) => a.slug.localeCompare(b.slug))[0] ?? null;
  const initial = me.user.name.trim().charAt(0).toUpperCase() || "?";

  return (
    <div className="flex min-h-screen">
      <aside className="sticky top-0 flex h-screen w-[248px] shrink-0 flex-col border-r border-line bg-surface p-3.5">
        <Link
          href={`/${locale}/dashboard`}
          className="flex items-center px-2 pb-4 pt-1"
          aria-label={dict.wordmark}
        >
          <Logo />
        </Link>

        <nav className="flex flex-1 flex-col gap-0.5 overflow-auto">
          {NAV_ORDER.map((key) => {
            const isActive = key === active;
            return (
              <Link
                key={key}
                href={`/${locale}/${NAV_PATH[key]}`}
                aria-current={isActive ? "page" : undefined}
                className={`flex items-center gap-2.5 rounded-lg px-2.5 py-2 text-sm transition-colors ${
                  isActive
                    ? "bg-elevated font-semibold text-ink"
                    : "font-medium text-ink-2 hover:bg-elevated hover:text-ink"
                }`}
              >
                <span
                  aria-hidden="true"
                  className={isActive ? "text-accent" : "text-ink-3"}
                >
                  {NAV_ICON[key]}
                </span>
                {dict.dash.nav[key]}
              </Link>
            );
          })}
        </nav>

        <div className="mt-2 flex flex-col gap-2 border-t border-line pt-3">
          <div className="flex items-center gap-2.5">
            <span
              aria-hidden="true"
              className="grid size-8 shrink-0 place-items-center rounded-full bg-accent text-sm font-bold text-on-accent"
            >
              {initial}
            </span>
            <div className="min-w-0 flex-1">
              <div className="truncate text-sm font-semibold text-ink">
                {me.user.name}
              </div>
              {org ? (
                <div className="truncate font-mono text-2xs text-ink-3">
                  {org.slug}
                </div>
              ) : null}
            </div>
            <ThemeToggle label={dict.actions.theme} />
          </div>
          <LogoutButton
            locale={locale}
            label={dict.dash.logout}
            errorLabel={dict.dash.logoutError}
          />
        </div>
      </aside>

      <div className="flex min-w-0 flex-1 flex-col">
        <div className="sticky top-0 z-20 flex h-[60px] items-center gap-4 border-b border-line bg-canvas/85 px-7 backdrop-blur">
          <div className="text-[15px] font-bold text-ink">{dict.dash.nav[active]}</div>
          <div className="ml-auto flex items-center gap-2">
            <LangToggle locale={locale} label={dict.actions.language} />
          </div>
        </div>
        <main className="flex-1 px-7 py-8">{children}</main>
      </div>
    </div>
  );
}

function GridIcon() {
  return (
    <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" aria-hidden="true">
      <rect x="3" y="3" width="7" height="7" rx="1" />
      <rect x="14" y="3" width="7" height="7" rx="1" />
      <rect x="3" y="14" width="7" height="7" rx="1" />
      <rect x="14" y="14" width="7" height="7" rx="1" />
    </svg>
  );
}

function PlugIcon() {
  return (
    <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" aria-hidden="true">
      <path d="M9 2v6M15 2v6M6 8h12v3a6 6 0 0 1-12 0zM12 17v5" />
    </svg>
  );
}

function KeyIcon() {
  return (
    <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" aria-hidden="true">
      <circle cx="7.5" cy="15.5" r="4.5" />
      <path d="M10.5 12.5L20 3M16 7l3 3M14 9l3 3" />
    </svg>
  );
}

function CardIcon() {
  return (
    <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" aria-hidden="true">
      <rect x="2" y="5" width="20" height="14" rx="2" />
      <path d="M2 10h20" />
    </svg>
  );
}
