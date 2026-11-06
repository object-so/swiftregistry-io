"use client";

import type { ReactNode } from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import type { Me } from "@/lib/auth/session";
import { Logo } from "./Logo";
import { LangToggle } from "./LangToggle";
import { ThemeToggle } from "./ThemeToggle";
import { LogoutButton } from "./LogoutButton";

type NavKey = "sso" | "analytics" | "security" | "webhooks" | "notifications" | "packages" | "signing" | "certificates" | "trustRoots" | "home" | "scopes" | "mirrors" | "jfrog" | "snippets" | "audit" | "team" | "tokens" | "billing" | "settings" | "account";

// 클라이언트 컴포넌트라 여기 담기는 필드는 그대로 JS 번들에 직렬화된다 — Dictionary 전체(로케일당
// ~34-40KB)를 넘기지 않고 실제로 쓰는 라벨만 서버(layout.tsx)에서 추려 전달한다(#236 PR #257과
// 동일 교훈, Codex #287 지적).
export interface AppShellLabels {
  wordmark: string;
  nav: Record<NavKey, string>;
  logout: string;
  logoutError: string;
  preview: string;
  theme: string;
  language: string;
}

// 디자인 사이드바(sideItems, 15항목)의 상대 순서 중 실제로 존재하는 라우트만 노출한다.
// 관측·알림·웹훅 화면도 같은 조직 관리 셸을 사용한다.
const NAV_ORDER: NavKey[] = ["home", "packages", "scopes", "mirrors", "signing", "certificates", "trustRoots", "analytics", "security", "notifications", "webhooks", "audit", "team", "tokens", "billing", "jfrog", "snippets", "sso", "settings", "account"];

const NAV_PATH: Record<NavKey, string> = {
  sso: "sso",
  analytics: "dashboard/analytics", security: "dashboard/security", webhooks: "dashboard/webhooks", notifications: "dashboard/notifications",
  packages: "dashboard/packages",
  signing: "dashboard/signing",
  certificates: "dashboard/signing/certificates",
  trustRoots: "dashboard/signing/trust-roots",
  home: "dashboard",
  scopes: "scopes",
  mirrors: "dashboard/mirrors",
  jfrog: "dashboard/integrations/jfrog",
  snippets: "dashboard/integrations/snippets",
  audit: "audit",
  team: "team",
  tokens: "tokens",
  billing: "billing",
  settings: "settings",
  account: "account",
};

const NAV_ICON: Record<NavKey, ReactNode> = {
  sso: <KeyIcon />,
  analytics: <GridIcon />, security: <KeyIcon />, webhooks: <PlugIcon />, notifications: <ListIcon />,
  packages: <LayersIcon />,
  signing: <KeyIcon />,
  certificates: <KeyIcon />,
  trustRoots: <LayersIcon />,
  home: <GridIcon />,
  scopes: <LayersIcon />,
  mirrors: <PlugIcon />,
  jfrog: <PlugIcon />,
  snippets: <PlugIcon />,
  audit: <ListIcon />,
  team: <ListIcon />,
  tokens: <KeyIcon />,
  billing: <CardIcon />,
  settings: <GridIcon />,
  account: <ListIcon />,
};

function activeKeyFor(pathname: string, locale: string): NavKey {
  const rest = pathname.replace(new RegExp(`^/${locale}/?`), "");
  for (const key of ["analytics", "security", "webhooks", "notifications"] as const) if (rest.startsWith(`dashboard/${key}`)) return key;
  if (rest.startsWith("dashboard/integrations/jfrog")) return "jfrog";
  if (rest.startsWith("dashboard/integrations/snippets")) return "snippets";
  if (rest.startsWith("dashboard/packages")) return "packages";
  if (rest.startsWith("dashboard/signing/certificates")) return "certificates";
  if (rest.startsWith("dashboard/signing/trust-roots")) return "trustRoots";
  if (rest.startsWith("dashboard/signing")) return "signing";
  if (rest.startsWith("sso")) return "sso";
  if (rest.startsWith("settings")) return "settings";
  if (rest.startsWith("account")) return "account";
  if (rest.startsWith("tokens")) return "tokens";
  if (rest.startsWith("team")) return "team";
  if (rest.startsWith("billing")) return "billing";
  if (rest.startsWith("dashboard/mirrors")) return "mirrors";
  if (rest.startsWith("scopes")) return "scopes";
  if (rest.startsWith("audit")) return "audit";
  return "home";
}

/// 인증된 앱 화면 공통 셸(#230) — 사이드바 네비 + 유저 정보 + 톱바.
///
/// 디자인 목업의 알림 벨과 "operational" 상태 필은 뺐다 — 알림 시스템(#232)도 헬스체크 연동도
/// 백엔드에 없어 항상 고정된 가짜 상태만 보여주게 된다(정직성 규율, #222/#235와 동일 원칙).
/// 계정 설정은 내비게이션에서 연다.
export function AppShell({
  locale,
  labels,
  me,
  children,
}: {
  locale: string;
  labels: AppShellLabels;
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
      {/* 좁은 화면(md 미만)에서는 아이콘 전용으로 축소한다 — 항상 248px를 예약하면 폰/좁은
          split-screen에서 본문이 찌부러진다(Codex #287 지적). */}
      <aside className="sticky top-0 flex h-screen w-16 shrink-0 flex-col border-r border-line bg-surface p-2.5 md:w-[248px] md:p-3.5">
        <Link
          href={`/${locale}/dashboard`}
          className="flex items-center justify-center px-1 pb-4 pt-1 md:justify-start md:px-2"
          aria-label={labels.wordmark}
        >
          {/* 좁은 사이드바(w-16)엔 풀 워드마크가 넘친다 — 타일만, md 이상에서 풀 로고로 전환. */}
          <span className="md:hidden">
            <Logo iconOnly />
          </span>
          <span className="hidden md:inline">
            <Logo />
          </span>
        </Link>

        <nav className="flex flex-1 flex-col gap-0.5 overflow-auto">
          {NAV_ORDER.map((key) => {
            const isActive = key === active;
            return (
              <Link
                key={key}
                href={`/${locale}/${NAV_PATH[key]}`}
                aria-current={isActive ? "page" : undefined}
                title={labels.nav[key]}
                className={`flex items-center justify-center gap-2.5 rounded-lg px-2.5 py-2 text-sm transition-colors md:justify-start ${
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
                <span className="hidden md:inline">{labels.nav[key]}</span>
              </Link>
            );
          })}
        </nav>

        <div className="mt-2 flex flex-col gap-2 border-t border-line pt-3">
          {/* md 미만(w-16 rail, 내부 폭 ~44px)에선 아바타+ThemeToggle을 한 줄에 못 담아
              넘친다 — 세로로 쌓아 각자 44px 안에 들어가게 한다(Codex #287 3라운드 지적). */}
          <div className="flex flex-col items-center gap-2 md:flex-row md:justify-start md:gap-2.5">
            <span
              aria-hidden="true"
              className="grid size-8 shrink-0 place-items-center rounded-full bg-accent text-sm font-bold text-on-accent"
            >
              {initial}
            </span>
            <div className="hidden min-w-0 flex-1 md:block">
              <div className="truncate text-sm font-semibold text-ink">
                {me.user.name}
              </div>
              {org ? (
                <div className="truncate font-mono text-2xs text-ink-3">
                  {org.slug}
                </div>
              ) : null}
            </div>
            <ThemeToggle label={labels.theme} />
          </div>
          <div className="flex justify-center md:justify-start">
            <LogoutButton
              locale={locale}
              label={labels.logout}
              errorLabel={labels.logoutError}
            />
          </div>
        </div>
      </aside>

      <div className="flex min-w-0 flex-1 flex-col">
        <div className="sticky top-0 z-20 flex h-[60px] items-center gap-4 border-b border-line bg-canvas/85 px-4 backdrop-blur md:px-7">
          <div className="text-[15px] font-bold text-ink">{labels.nav[active]}</div>
          <div className="ml-auto flex items-center gap-2">
            <LangToggle locale={locale} label={labels.language} />
          </div>
        </div>
        <main className="min-w-0 flex-1 px-4 py-8 md:px-8">
          {/* 로그인/로그아웃/조직/패키지/토큰은 실연동, 나머지(지표·미러·빌링 세부)는 여전히
              예시 데이터 — 예전 DashboardShell이 모든 앱 화면에 렌더하던 고지를 그대로 유지한다
              (셸 교체로 빠질 뻔했던 고지, Codex #287 지적). */}
          <p className="mb-6 rounded-lg border border-line bg-surface px-4 py-2 text-xs text-ink-2">
            {labels.preview}
          </p>
          {children}
        </main>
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

function LayersIcon() {
  return (
    <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" aria-hidden="true">
      <path d="M12 3l9 5-9 5-9-5 9-5z" />
      <path d="M3 13l9 5 9-5" />
    </svg>
  );
}

function ListIcon() {
  return (
    <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" aria-hidden="true">
      <path d="M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01" />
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
