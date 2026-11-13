import { render, screen, within } from "@testing-library/react";
import { it, expect, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { AppShell, type AppShellLabels } from "./AppShell";

const { pathname } = vi.hoisted(() => ({ pathname: vi.fn() }));
vi.mock("next/navigation", () => ({ usePathname: pathname, useSearchParams: () => new URLSearchParams() }));
vi.mock("./LangToggle", () => ({ LangToggle: () => null }));
vi.mock("./ThemeToggle", () => ({ ThemeToggle: () => null }));
vi.mock("./LogoutButton", () => ({ LogoutButton: () => null }));

function labelsFor(locale: string): AppShellLabels {
  const t = getDictionary(locale);
  return { wordmark: t.wordmark, nav: t.dash.nav, logout: t.dash.logout, logoutError: t.dash.logoutError,
    preview: t.dash.preview, theme: t.actions.theme, language: t.actions.language,
    consoleName: t.nav.userConsole, navigation: t.dash.navigation, closeMenu: t.dash.closeMenu,
    memberships: t.dash.memberships, noMemberships: t.dash.noMemberships, createOrg: t.dash.create.newTitle, sections: t.dash.sections };
}

it.each(locales)("%s JFrog 내비게이션의 경로와 활성 표시", (locale) => {
  const t = getDictionary(locale);
  const path = `/${locale}/dashboard/integrations/jfrog`;
  pathname.mockReturnValue(path);
  render(<AppShell locale={locale} me={{ user: { id: "u1", name: "Dev", email: "dev@example.com" }, memberships: [] }} labels={labelsFor(locale)}>content</AppShell>);
  const link = screen.getByRole("link", { name: "JFrog" });
  expect(link).toHaveAttribute("href", path);
  expect(link).toHaveAttribute("aria-current", "page");
  const section = { ko: "패키지 · 배포", en: "Packages & delivery", ja: "パッケージ・配信" }[locale];
  expect(screen.getByRole("heading", { name: section })).toBeInTheDocument();
});

it.each(["analytics", "security", "webhooks", "notifications"] as const)("%s navigation links to its active screen", key => {
  const locale = "ko", t = getDictionary(locale);
  pathname.mockReturnValue(`/${locale}/dashboard/${key}`);
  render(<AppShell locale={locale} me={{ user: { id: "u1", name: "Dev", email: "dev@example.com" }, memberships: [] }} labels={labelsFor(locale)}>content</AppShell>);
  const link = screen.getByRole("link", { name: t.dash.nav[key] });
  expect(link).toHaveAttribute("href", `/${locale}/dashboard/${key}`);
  expect(link).toHaveAttribute("aria-current", "page");
});

const routeCases = [
  ["account", "account"], ["audit", "audit"], ["billing", "billing"], ["billing/checkout", "billing"], ["billing/checkout/success", "billing"], ["billing/checkout/fail", "billing"],
  ["dashboard/analytics", "analytics"], ["dashboard/integrations/jfrog", "jfrog"], ["dashboard/integrations/snippets", "snippets"],
  ["dashboard/mirrors", "mirrors"], ["dashboard/new", "home"], ["dashboard/notifications", "notifications"],
  ["dashboard/packages/acme/kit", "packages"], ["dashboard/packages", "packages"], ["dashboard/security", "security"],
  ["dashboard/signing/certificates/fixture-cert", "certificates"], ["dashboard/signing/certificates", "certificates"],
  ["dashboard/signing/trust-roots", "trustRoots"], ["dashboard/signing/releases/org/acme/kit", "signing"], ["dashboard/signing", "signing"],
  ["dashboard/webhooks", "webhooks"], ["dashboard", "home"], ["scopes", "scopes"], ["settings", "settings"], ["sso", "sso"],
  ["team", "team"], ["tokens", "tokens"],
] as const;
for (const locale of locales) it.each(routeCases)(locale + " %s keeps exactly one active menu", (path, key) => {
  const t = getDictionary(locale); pathname.mockReturnValue("/" + locale + "/" + path);
  render(<AppShell locale={locale} me={{ user: { id: "u1", name: "Dev", email: "dev@example.com" }, memberships: [] }} labels={labelsFor(locale)}>content</AppShell>);
  const nav = screen.getByRole("navigation", { name: t.dash.navigation });
  expect(within(nav).getAllByRole("link")).toHaveLength(20);
  expect(nav.querySelectorAll('[aria-current="page"]')).toHaveLength(1);
  if (key === "billing") expect(screen.queryByText(t.dash.preview)).not.toBeInTheDocument();
  else expect(screen.getByText(t.dash.preview)).toBeInTheDocument();
  expect(within(nav).getByRole("link", { name: t.dash.nav[key] })).toHaveAttribute("aria-current", "page");
});

it("zero memberships points to organization creation without a fake selector", () => {
  const t = getDictionary("en"); pathname.mockReturnValue("/en/account");
  render(<AppShell locale="en" me={{ user: { id: "u1", name: "Dev", email: "dev@example.com" }, memberships: [] }} labels={labelsFor("en")}>content</AppShell>);
  const side = within(screen.getByRole("complementary"));
  expect(side.getByTitle(t.dash.create.newTitle)).toHaveAttribute("href", "/en/dashboard/new");
  expect(side.getByText(t.dash.noMemberships)).toBeInTheDocument();
  expect(side.queryByRole("combobox")).not.toBeInTheDocument();
});

it("several memberships require a selection and retain personal identity", () => {
  const t = getDictionary("en"); pathname.mockReturnValue("/en/account");
  render(<AppShell locale="en" me={{ user: { id: "u1", name: "Dev", email: "dev@example.com" }, memberships: [
    { organizationID: "org-z", name: "Vapor Labs", slug: "zeta-team", role: "owner" },
    { organizationID: "org-a", name: "Acme iOS", slug: "alpha-team", role: "member" },
  ] }} labels={labelsFor("en")}>content</AppShell>);
  const side = within(screen.getByRole("complementary"));
  const selector = side.getByRole("combobox", { name: t.dash.memberships });
  expect(selector).toHaveTextContent(t.dash.memberships);
  expect(selector).not.toHaveTextContent("Acme iOS");
  expect(selector).toHaveAttribute("aria-haspopup");
  expect(side.getByText("dev@example.com")).toBeInTheDocument();
  expect(side.queryByRole("link", { name: t.nav.operatorConsole })).not.toBeInTheDocument();
});
