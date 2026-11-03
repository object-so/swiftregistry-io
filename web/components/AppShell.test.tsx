import { render, screen } from "@testing-library/react";
import { it, expect, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { AppShell } from "./AppShell";

const { pathname } = vi.hoisted(() => ({ pathname: vi.fn() }));
vi.mock("next/navigation", () => ({ usePathname: pathname }));
vi.mock("./LangToggle", () => ({ LangToggle: () => null }));
vi.mock("./ThemeToggle", () => ({ ThemeToggle: () => null }));
vi.mock("./LogoutButton", () => ({ LogoutButton: () => null }));

it.each(locales)("%s JFrog 내비게이션의 경로와 활성 표시", (locale) => {
  const t = getDictionary(locale);
  const path = `/${locale}/dashboard/integrations/jfrog`;
  pathname.mockReturnValue(path);
  render(<AppShell locale={locale} me={{ user: { id: "u1", name: "Dev", email: "dev@example.com" }, memberships: [] }} labels={{
    wordmark: t.wordmark, nav: t.dash.nav, logout: t.dash.logout, logoutError: t.dash.logoutError,
    preview: t.dash.preview, theme: t.actions.theme, language: t.actions.language,
  }}>content</AppShell>);
  const link = screen.getByRole("link", { name: "JFrog" });
  expect(link).toHaveAttribute("href", path);
  expect(link).toHaveAttribute("aria-current", "page");
});

it.each(["analytics", "security", "webhooks", "notifications"] as const)("%s navigation links to its active screen", key => {
  const locale = "ko", t = getDictionary(locale);
  pathname.mockReturnValue(`/${locale}/dashboard/${key}`);
  render(<AppShell locale={locale} me={{ user: { id: "u1", name: "Dev", email: "dev@example.com" }, memberships: [] }} labels={{
    wordmark: t.wordmark, nav: t.dash.nav, logout: t.dash.logout, logoutError: t.dash.logoutError,
    preview: t.dash.preview, theme: t.actions.theme, language: t.actions.language,
  }}>content</AppShell>);
  const link = screen.getByRole("link", { name: t.dash.nav[key] });
  expect(link).toHaveAttribute("href", `/${locale}/dashboard/${key}`);
  expect(link).toHaveAttribute("aria-current", "page");
});
