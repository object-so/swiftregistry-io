"use client";

import { useCallback, useEffect, useId, useLayoutEffect, useRef, useState, type ReactNode } from "react";
import Link from "next/link";
import { usePathname, useSearchParams } from "next/navigation";
import type { Me } from "@/lib/auth/session";
import { Logo } from "./Logo";
import { LangToggle } from "./LangToggle";
import { ThemeToggle } from "./ThemeToggle";
import { LogoutButton } from "./LogoutButton";
import { Select } from "./Select";
import { organizationSwitchHref } from "@/lib/organization-navigation";
import { OrganizationDraftContext } from "./OrganizationDraft";
import { OrganizationSwitchDialog } from "./OrganizationSwitchDialog";
import { SessionVerification } from "./SessionVerification";

type NavKey = "sso" | "analytics" | "security" | "webhooks" | "notifications" | "packages" | "signing" | "certificates" | "trustRoots" | "home" | "scopes" | "mirrors" | "jfrog" | "snippets" | "audit" | "team" | "tokens" | "billing" | "settings" | "account";
type NavSection = "overview" | "delivery" | "observation" | "integrations" | "organization" | "personal";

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
  consoleName: string;
  navigation: string;
  closeMenu: string;
  memberships: string;
  noMemberships: string;
  createOrg: string;
  sections: Record<NavSection, string>;
}

const NAV_SECTIONS: { key: NavSection; items: NavKey[] }[] = [
  { key: "overview", items: ["home"] },
  { key: "delivery", items: ["packages", "scopes", "mirrors", "signing", "certificates", "trustRoots"] },
  { key: "observation", items: ["analytics", "security", "audit"] },
  { key: "integrations", items: ["jfrog", "snippets", "tokens", "webhooks"] },
  { key: "organization", items: ["team", "sso", "billing", "settings"] },
  { key: "personal", items: ["account", "notifications"] },
];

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
/// 실제 상태를 확인하지 않은 알림 배지·"operational" 표시는 추가하지 않는다.
/// 계정 설정은 내비게이션에서 연다.
export function AppShell({ locale, labels, me: serverMe, children }: {
  locale: string; labels: AppShellLabels; me: Me; children: ReactNode;
}) {
  const [verified, setVerified] = useState<{ source: Me; value: Me } | null>(null);
  const me = verified?.source === serverMe ? verified.value : serverMe;
  const onVerified = useCallback((value: Me) => setVerified({ source: serverMe, value }), [serverMe]);
  const leaving = useRef(false);
  const reloadSession = useCallback(() => { leaving.current = true; window.location.reload(); }, []);
  const pathname = usePathname();
  const searchParams = useSearchParams();
  const active = activeKeyFor(pathname, locale);
  const [menuOpen, setMenuOpen] = useState(false);
  // The SSR trigger must stay disabled until its keyboard handlers are ready.
  const [interactive, setInteractive] = useState(false);
  const menuID = useId();
  const trigger = useRef<HTMLButtonElement>(null);
  const dialog = useRef<HTMLDialogElement>(null);
  const desktop = useRef<HTMLElement>(null);
  const drafts = useRef(new Set<string>());
  const unloadDrafts = useRef(new Set<string>());
  useEffect(() => {
    const guard = (event: BeforeUnloadEvent) => {
      if (!leaving.current && unloadDrafts.current.size) { event.preventDefault(); event.returnValue = ""; }
    };
    window.addEventListener("beforeunload", guard);
    return () => window.removeEventListener("beforeunload", guard);
  }, []);
  const registerDraft = useCallback((id: string, active: boolean, warnOnUnload = true) => {
    if (active) drafts.current.add(id); else drafts.current.delete(id);
    if (active && warnOnUnload) unloadDrafts.current.add(id); else unloadDrafts.current.delete(id);
  }, []);
  const [pendingOrganization, setPendingOrganization] = useState<string | null>(null);
  const pendingTarget = me.memberships.find(item => item.organizationID === pendingOrganization);
  const query = searchParams.getAll("org");
  const org = query.length === 1 ? me.memberships.find(item => item.organizationID.toLowerCase() === query[0].toLowerCase()) ?? null : null;
  const initial = me.user.name.trim().charAt(0).toUpperCase() || "?";
  const hrefFor = (path: string) => `/${locale}/${path}${org ? `?org=${encodeURIComponent(org.organizationID)}` : ""}`;

  function switchOrganization(id: string) {
    const target = me.memberships.find(item => item.organizationID === id);
    if (!target || target.organizationID === org?.organizationID) return;
    if (drafts.current.size) { setPendingOrganization(id); return; }
    navigateOrganization(id);
  }
  function navigateOrganization(id: string) {
    const target = me.memberships.find(item => item.organizationID === id);
    if (!target) return;
    // A document navigation discards the old Router Cache and mounted form state.
    leaving.current = true;
    window.location.assign(organizationSwitchHref(pathname, locale, target.organizationID, target.role));
  }

  function closeMenu(restore = true) {
    if (dialog.current?.open) dialog.current.close();
    setMenuOpen(false);
    if (restore) trigger.current?.focus({ preventScroll: true });
  }
  useEffect(() => { closeMenu(false); setInteractive(true); }, [pathname]);
  useEffect(() => {
    if (desktop.current?.getClientRects().length) {
      desktop.current.querySelector<HTMLElement>('a[aria-current="page"]')?.scrollIntoView({ block: "nearest" });
    }
  }, [active, locale]);
  useLayoutEffect(() => {
    if (!menuOpen) return;
    const panel = dialog.current;
    if (!panel) return;
    const overflow = document.body.style.overflow;
    document.body.style.overflow = "hidden";
    panel.showModal();
    const current = panel.querySelector<HTMLAnchorElement>('a[aria-current="page"]');
    current?.focus({ preventScroll: true });
    current?.scrollIntoView({ block: "nearest" });
    return () => { if (panel.open) panel.close(); document.body.style.overflow = overflow; };
  }, [menuOpen]);
  useEffect(() => {
    if (typeof matchMedia !== "function") return;
    const wide = matchMedia("(min-width: 1024px)");
    const resize = () => {
      if (wide.matches && dialog.current?.open) {
        closeMenu(false);
        requestAnimationFrame(() => desktop.current?.querySelector<HTMLAnchorElement>('a[aria-current="page"]')?.focus());
      }
    };
    wide.addEventListener("change", resize);
    return () => wide.removeEventListener("change", resize);
  }, []);

  function navigation(mobile: boolean) {
    const Heading = mobile ? "h3" : "h2";
    return <nav aria-label={labels.navigation} className="sr-console-navigation min-h-0 flex-1 space-y-4 overflow-y-auto overscroll-contain">
      {NAV_SECTIONS.map(group => <section key={group.key} aria-labelledby={menuID + (mobile ? "-m-" : "-d-") + group.key}>
        <Heading id={menuID + (mobile ? "-m-" : "-d-") + group.key}
          className={group.key === "overview" ? "sr-only" : "px-2.5 pb-1.5 text-[11.5px] font-bold tracking-wide text-ink-3"}>{labels.sections[group.key]}</Heading>
        <ul className="space-y-0.5">{group.items.map(key => <li key={key}>
          <Link href={hrefFor(NAV_PATH[key])} aria-current={key === active ? "page" : undefined}
            onClick={mobile ? () => closeMenu() : undefined}
            className={"flex items-center gap-2.5 rounded-lg px-2.5 text-sm transition-colors " + (mobile ? "min-h-11 " : "min-h-9 ") + (key === active ? "bg-elevated font-semibold text-ink" : "font-medium text-ink-2 hover:bg-elevated hover:text-ink")}>
            <span aria-hidden="true" className={"shrink-0 " + (key === active ? "text-accent-ink" : "text-ink-3")}>{NAV_ICON[key]}</span>
            <span className="min-w-0 flex-1 truncate">{labels.nav[key]}</span>
          </Link>
        </li>)}</ul>
      </section>)}
    </nav>;
  }
  function profile(withTheme: boolean) {
    return <div className="shrink-0 space-y-2 border-t border-line pt-3">
      <div className="flex items-center gap-2.5">
        <span aria-hidden="true" className="grid size-8 shrink-0 place-items-center rounded-full border border-line bg-elevated text-xs font-bold text-ink">{initial}</span>
        <Link href={hrefFor("account")} onClick={menuOpen ? () => closeMenu() : undefined} className="min-w-0 flex-1" title={me.user.email}>
          <span className="block truncate text-[13px] font-semibold text-ink">{me.user.name}</span>
          <span className="block truncate font-mono text-[11.5px] text-ink-3">{me.user.email}</span>
        </Link>
        {withTheme && <ThemeToggle label={labels.theme} />}
      </div>
      <LogoutButton locale={locale} label={labels.logout} errorLabel={labels.logoutError} />
    </div>;
  }
  const membership = me.memberships.length ? <div className="min-w-0 rounded-xl border border-line bg-canvas p-3">
    <p className="mb-2 flex items-center justify-between text-[11.5px] font-semibold text-ink-3"><span>{labels.memberships}</span><span>{me.memberships.length}</span></p>
    <Select locale={locale} label={labels.memberships} placeholder={labels.memberships} value={org?.organizationID ?? ""}
      options={[...me.memberships].sort((a, b) => a.slug.localeCompare(b.slug)).map(item => ({ value: item.organizationID, label: `${item.name} · ${item.slug}` }))}
      onValueChange={switchOrganization} className="w-full" />
  </div> : <Link href={`/${locale}/dashboard/new`} title={labels.createOrg}
    className="block min-w-0 rounded-xl border border-line bg-canvas px-3 py-1.5 transition-colors hover:border-line-strong lg:py-2.5">
    <span className="flex items-center justify-between gap-2 text-[11.5px] font-semibold leading-4 text-ink-3"><span>{labels.memberships}</span><span>{me.memberships.length}</span></span>
    <span className="mt-0.5 block truncate text-sm font-semibold leading-5 text-ink">{org?.name ?? labels.noMemberships}</span>
    {org ? <span className="hidden truncate font-mono text-xs text-ink-3 lg:block">{org.slug}</span> : <span className="mt-1 block text-xs font-semibold text-accent-ink">{labels.createOrg}</span>}
  </Link>;

  return <OrganizationDraftContext.Provider value={registerDraft}><div className="flex min-h-screen">
    <SessionVerification locale={locale} me={serverMe} organizationID={org?.organizationID} onVerified={onVerified} onReload={reloadSession} />
    <aside ref={desktop} className="sticky top-0 hidden h-dvh w-[264px] shrink-0 flex-col gap-4 border-r border-line bg-surface p-4 lg:flex">
      <Link href={hrefFor("dashboard")} aria-label={labels.wordmark} className="flex items-center gap-2 px-1">
        <Logo iconOnly /><span className="flex min-w-0 flex-col"><span className="text-base font-extrabold tracking-tight text-ink">{labels.wordmark}<span className="text-accent">.</span></span><span className="font-mono text-[11.5px] text-ink-3">{labels.consoleName}</span></span>
      </Link>
      {membership}
      {navigation(false)}
      {profile(true)}
    </aside>
    <div className="flex min-w-0 flex-1 flex-col">
      <div className="sticky top-0 z-20 flex h-[60px] shrink-0 items-center gap-3 border-b border-line bg-canvas/85 px-4 backdrop-blur lg:gap-4 lg:px-7">
        <Link href={hrefFor("dashboard")} aria-label={labels.wordmark} className="shrink-0 lg:hidden"><Logo iconOnly /></Link>
        <div className="min-w-0 truncate text-[15px] font-bold text-ink">{labels.nav[active]}</div>
        <div className="ml-auto flex shrink-0 items-center gap-2">
          <LangToggle locale={locale} label={labels.language} /><span className="lg:hidden"><ThemeToggle label={labels.theme} /></span>
        </div>
      </div>
      <div className="space-y-2 border-b border-line bg-surface px-4 py-3 lg:hidden">
        {membership}
        <button ref={trigger} type="button" disabled={!interactive} aria-haspopup="dialog" aria-expanded={menuOpen} aria-controls={menuOpen ? menuID : undefined}
          aria-label={labels.navigation + ": " + labels.nav[active]} onClick={() => setMenuOpen(true)}
          onKeyDown={event => { if (event.key === "ArrowDown" || event.key === "ArrowUp") { event.preventDefault(); setMenuOpen(true); } }}
          className="sr-control sr-console-menu-trigger flex min-h-11 w-full items-center justify-between gap-3 rounded-[10px] border border-line bg-canvas px-3 text-left text-sm font-semibold text-ink hover:border-line-strong">
          <span className="min-w-0 truncate">{labels.nav[active]}</span><svg aria-hidden="true" width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><path d="m6 9 6 6 6-6" /></svg>
        </button>
        <noscript>
          <style>{`.sr-console-menu-trigger { display: none; }`}</style>
          <details className="rounded-[10px] border border-line bg-canvas p-3">
            <summary className="min-h-11 cursor-pointer text-sm font-semibold text-ink">{labels.navigation}</summary>
            {navigation(true)}
          </details>
        </noscript>
      </div>
      <main className="sr-console-content min-w-0 flex-1 px-4 py-8 lg:px-8 lg:pb-20">
        {active !== "billing" && <p className="mb-6 rounded-lg border border-line bg-surface px-4 py-2 text-xs text-ink-2">{labels.preview}</p>}
        {children}
      </main>
    </div>
    {menuOpen && <dialog ref={dialog} id={menuID} aria-label={labels.navigation}
      onKeyDown={event => {
        if (event.key !== "Tab") return;
        const items = [...event.currentTarget.querySelectorAll<HTMLElement>('a[href], button:not(:disabled), [tabindex="0"]')].filter(item => item.getClientRects().length > 0);
        const target = event.shiftKey && document.activeElement === items[0] ? items.at(-1)
          : !event.shiftKey && document.activeElement === items.at(-1) ? items[0] : undefined;
        if (target) { event.preventDefault(); target.focus(); }
      }}
      onCancel={event => { event.preventDefault(); closeMenu(); }}
      onClick={event => { const box = event.currentTarget.getBoundingClientRect(); if (event.target === event.currentTarget && (event.clientX < box.left || event.clientX > box.right || event.clientY < box.top || event.clientY > box.bottom)) closeMenu(); }}
      className="sr-sheet-enter fixed inset-x-2 bottom-2 top-auto z-50 mx-auto my-0 flex max-h-[calc(100dvh-16px)] w-auto max-w-[440px] flex-col gap-4 overflow-hidden rounded-2xl border border-line bg-surface p-4 text-ink backdrop:bg-black/60">
      <div className="flex shrink-0 items-center justify-between gap-3"><h2 className="text-base font-bold">{labels.navigation}</h2><button type="button" onClick={() => closeMenu()} className="min-h-11 rounded-lg px-3 text-sm text-ink-2 hover:text-ink">{labels.closeMenu}</button></div>
      {navigation(true)}
      {profile(false)}
    </dialog>}
    {pendingTarget && <OrganizationSwitchDialog locale={locale} organizationName={pendingTarget.name}
      onCancel={() => setPendingOrganization(null)} onConfirm={() => navigateOrganization(pendingTarget.organizationID)} />}
  </div></OrganizationDraftContext.Provider>;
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
